"""The humidity issue life cycle on the running application, through its REST API and SCO's.

    python3 -m unittest discover -s tests/py -v

1. At the start of the replay (Sunday 22:00 EST) the damp window is Ahead.
2. SCO's per-minute task opens one issue for it; SCO's issue analysis runs the BPL, which finds the
   lots at risk and creates the shift lead's workflow task.
3. The shift lead answers A through SCO's completeissueworkflow API (via this application); the lots
   move to zone C and SCO closes the issue.
4. The replay starts again, nobody answers, the damp air passes: SCO closes the issue by itself
   (noLongerValid).
Expected numbers come from tests/py/oracle_humidity.py, computed from the raw files.
"""
import unittest

import oracle_humidity as oracle
from client import API, SCO, call, kpi_value, wait_for

H = API + '/humidity'
KPI = 'HGuardDampWindowAhead'
MONDAY_11 = '2026-12-14T16:00:00Z'


def state():
    status, _, body = call('GET', H + '/')
    assert status == 200, (status, body)
    return body


def issues_for(window_uid):
    status, _, body = call('GET', f'{SCO}/scdata/v1/issues?triggerObjectId={KPI}&impactedObjectId={window_uid}&pageSize=20')
    return body if (status == 200 and isinstance(body, list)) else []


def issue(uid):
    status, _, body = call('GET', f'{SCO}/scdata/v1/issues/{uid}')
    return body if status == 200 else {}


def replay(body):
    status, _, s = call('POST', H + '/replay', body)
    assert status == 200, (status, s)
    return s


class HumidityLifecycleTest(unittest.TestCase):

    def test_issue_life_cycle(self):
        start = oracle.replay_start()
        window = oracle.damp_window(oracle.storm_hours(), start)

        # 1. replay start: damp window ahead
        s = state()
        self.assertEqual(s['clock']['mode'], 'replay')
        if s['clock']['now'] != oracle.utc_text(start):
            s = replay({'reset': True})
        self.assertEqual(s['clock']['now'], oracle.utc_text(start))
        self.assertEqual(s['outlook']['level'], 'High')
        self.assertEqual(s['outlook']['window']['start'], oracle.utc_text(window[0]))
        self.assertEqual(s['outlook']['window']['end'], oracle.utc_text(window[1]))
        self.assertEqual(s['outlook']['window']['hours'], window[2])
        self.assertEqual(s['outlook']['window']['peak'], window[3])
        self.assertEqual(s['window']['status'], 'Ahead')
        self.assertEqual(sorted(l['uid'] for l in s['assessment']['lots']), oracle.lots_at_risk())
        self.assertEqual(kpi_value('HGuardDampHoursAhead'), window[2])
        window_uid = s['window']['uid']

        # 2. SCO opens the issue by itself and runs the BPL analysis up to the workflow step
        found = wait_for(lambda: issues_for(window_uid), 180, 'SCO opens an issue for ' + window_uid)
        self.assertEqual(len(found), 1, found)
        uid = found[0]['uid']
        self.assertEqual(found[0]['impactedObjectType'], 'HumidityWindow')
        self.assertEqual(found[0]['processName'], 'HGuard Humidity Analysis')
        detail = wait_for(lambda: (lambda i: i if (i.get('latestAnalysis') or {}).get('status') == 'workflow' else None)(issue(uid)),
                          240, 'the analysis reaches the workflow step')
        analysis = detail['latestAnalysis']
        self.assertEqual(analysis['severity'], 3)
        self.assertEqual(analysis['urgency'], 2)
        self.assertEqual([o['optionNumber'] for o in analysis['scenarios']], ['A', 'B', 'C'])
        self.assertEqual(analysis['scenarios'][0]['recommended'], 1)
        self.assertTrue(analysis.get('workflowId'))
        s = state()
        self.assertEqual(s['issue']['uid'], uid)
        self.assertEqual(sorted(l['uid'] for l in s['issue']['note']['analysis']['lots']), oracle.lots_at_risk())
        self.assertEqual(s['issue']['task']['role'], 'HGuard Shift Lead')
        self.assertFalse(s['issue']['task']['complete'])

        # 3. the shift lead answers A through SCO's workflow API; the lots move; SCO closes the issue
        status, _, body = call('POST', f'{H}/issues/{uid}/decision', {'option': 'A', 'comment': 'Moved to zone C by the CI shift lead'})
        self.assertEqual(status, 200, body)
        closed = wait_for(lambda: (lambda i: i if i.get('status') == 'closed' else None)(issue(uid)), 120, 'SCO closes the issue after the action')
        self.assertEqual(closed['resolutionType'], 'bpl')
        self.assertIn('CI shift lead', closed.get('resolutionNote', ''))
        self.assertEqual(closed['latestAnalysis']['actionTaken'], 'A')
        for lot in oracle.lots_at_risk():
            status, _, body = call('GET', f'{SCO}/scdata/v1/productinventories/{lot}')
            self.assertEqual((status, body.get('storageZone')), (200, 'C'), lot)
        self.assertEqual(state()['assessment']['lots'], [], 'no lot at risk once they are in zone C')

        # Monday 11:00: the damp air has passed
        s = replay({'to': MONDAY_11})
        self.assertNotEqual(s['outlook']['level'], 'High')
        status, _, record = call('GET', f'{SCO}/scdata/v1/humiditywindows/{window_uid}')
        self.assertEqual((status, record.get('status')), (200, 'Passed'))
        self.assertEqual(len(issues_for(window_uid)), 1, 'one issue per damp window')

        # 4. start again; nobody answers; SCO closes the new issue by itself when the damp air passes
        s = replay({'reset': True})
        self.assertEqual(s['outlook']['level'], 'High')
        second_uid = s['window']['uid']
        self.assertNotEqual(second_uid, window_uid)
        self.assertEqual(sorted(l['uid'] for l in s['assessment']['lots']), oracle.lots_at_risk(), 'lots are back in D1')
        second = wait_for(lambda: issues_for(second_uid), 180, 'SCO opens an issue for the new window')[0]['uid']
        replay({'to': MONDAY_11})
        closed = wait_for(lambda: (lambda i: i if i.get('status') == 'closed' else None)(issue(second)), 180, 'SCO closes the unanswered issue')
        self.assertEqual(closed['resolutionType'], 'noLongerValid')


class ModesTest(unittest.TestCase):

    def test_fixture_mode_uses_both_recorded_forecasts(self):
        status, _, s = call('PUT', H + '/mode', {'mode': 'fixture'})
        try:
            self.assertEqual(status, 200, s)
            self.assertEqual(s['clock']['mode'], 'fixture')
            self.assertEqual(s['clock']['now'], '2026-12-01T10:00:00Z')
            self.assertEqual(s['outlook']['source'], 'open-meteo fixture')
            self.assertEqual(s['outlook']['level'], 'Watch')
            status, _, series = call('GET', H + '/series')
            self.assertEqual(status, 200, series)
            self.assertTrue(series['compare'], 'NWS values are stored as the second source')
            self.assertEqual(sorted(series['zones']), ['A', 'B', 'C', 'D1', 'D2'])
        finally:
            status, _, s = call('PUT', H + '/mode', {'mode': 'replay'})
            self.assertEqual(status, 200, s)

    def test_bad_requests(self):
        status, _, _ = call('POST', H + '/replay', {'hours': 'soon'})
        self.assertEqual(status, 400)
        status, _, _ = call('PUT', H + '/mode', {'mode': 'tomorrow'})
        self.assertEqual(status, 400)
        status, _, _ = call('POST', H + '/issues/NO-SUCH-ISSUE/decision', {'option': 'A'})
        self.assertEqual(status, 404)
        status, _, _ = call('POST', H + '/issues/NO-SUCH-ISSUE/decision', {'option': 'Z'})
        self.assertEqual(status, 400)


if __name__ == '__main__':
    unittest.main()
