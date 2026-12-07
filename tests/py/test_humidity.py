"""The humidity issue life cycle on the running application, through its REST API and SCO's.

    python3 -m unittest discover -s tests/py -v

1. At the start of the replay (Sunday 22:00 EST) the damp window is Ahead; the replay's weather came
   from the weather mock over HTTP.
2. SCO's per-minute task opens one issue for it; SCO's issue analysis runs the BPL, which finds the
   lots at risk (with their expiry on the day of the window), the supplier deliveries due in the
   window, the plan for the climate room, and creates the shift lead's workflow task.
3. The shift lead answers A through SCO's completeissueworkflow API (via this application); the lots
   move to zone C, the delivery lines at risk are marked to be received there, every change is in the
   field-level audit trail with who and why, and SCO closes the issue.
4. Monday 11:00: the damp air has passed; the lots go back to D1 from the page, with a reason.
5. A change made outside Humidity Guard (straight through SCO's Data API) is noticed by the audit scan.
6. The replay starts again, nobody answers, the damp air passes: SCO closes the issue by itself
   (noLongerValid).
Expected numbers come from tests/py/oracle_humidity.py, computed from the raw files.
"""
import unittest

import oracle_humidity as oracle
from client import API, SCO, USER, WEATHER_MOCK, call, kpi_value, wait_for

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


def history(**filters):
    query = '&'.join(f'{k}={v}' for k, v in filters.items())
    status, _, body = call('GET', f'{API}/audit/changes?{query}')
    assert status == 200, (status, body)
    return body['changes']


def same_user(name):
    return (name or '').lower() == USER.lower()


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
        self.assertTrue(s['outlook']['endpoint'].startswith('http://weather-mock:8080/v1/archive?'), s['outlook']['endpoint'])
        window_uid = s['window']['uid']

        # the links to expiry and supplier deliveries, against the oracle
        a = s['assessment']
        self.assertEqual(a['windowDate'], oracle.window_date().isoformat())
        self.assertEqual({l['uid']: (l['daysLeft'], l['expiryStatus']) for l in a['lots']}, oracle.lots_at_risk_expiry())
        due = oracle.deliveries_due()
        self.assertEqual([d['lineUid'] for d in a['deliveries']], [d['line'] for d in due])
        self.assertEqual([d['hoursLate'] for d in a['deliveries']], [d['hoursLate'] for d in due])
        self.assertEqual(sorted(d['lineUid'] for d in a['deliveries'] if d['atRisk']), oracle.deliveries_at_risk())
        self.assertEqual(a['goodsInZone'], oracle.goods_in_zone())
        self.assertEqual([i['uid'] for i in a['plan']['protect']], oracle.protection_order())
        self.assertEqual(a['deliveriesDue'], len({d['shipment'] for d in due}))
        self.assertEqual(a['lateDeliveries'], len({d['shipment'] for d in due if d['hoursLate'] > 0}))
        # SCO's Data API gives the dataset's times in UTC, which is how the application reads them
        first = due[0]
        status, _, shipment = call('GET', f"{SCO}/scdata/v1/supplyshipments/{first['shipment']}")
        self.assertEqual(status, 200, shipment)
        self.assertEqual(shipment['estimatedTimeOfArrival'][:19], first['eta'].strftime('%Y-%m-%dT%H:%M:%S'))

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
        for line in oracle.deliveries_at_risk():
            status, _, body = call('GET', f'{SCO}/scdata/v1/supplyshipmentlines/{line}')
            self.assertEqual((status, body.get('receivingZone')), (200, 'C'), line)
        self.assertEqual(state()['assessment']['lots'], [], 'no lot at risk once they are in zone C')

        # every change of the decision is in the field-level audit trail, with who decided and why
        changes = history(issue=uid)
        self.assertEqual(sorted(c['uid'] for c in changes), sorted(oracle.lots_at_risk() + oracle.deliveries_at_risk()))
        for c in changes:
            self.assertTrue(same_user(c['changedBy']), c)
            self.assertEqual(c['decision'], 'A', c)
            self.assertEqual(c['to'], 'C', c)
            self.assertEqual(c['channel'], 'Workflow decision on the Humidity Guard page', c)
            self.assertIn('Option A of SCO issue ' + uid, c['reason'])
            self.assertFalse(c['detected'], c)
        lot_moves = {c['uid']: c for c in changes if c['field'] == 'storageZone'}
        self.assertEqual({c['from'] for c in lot_moves.values()}, {'D1'})

        # Monday 11:00: the damp air has passed
        s = replay({'to': MONDAY_11})
        self.assertNotEqual(s['outlook']['level'], 'High')
        status, _, record = call('GET', f'{SCO}/scdata/v1/humiditywindows/{window_uid}')
        self.assertEqual((status, record.get('status')), (200, 'Passed'))
        self.assertEqual(len(issues_for(window_uid)), 1, 'one issue per damp window')

        # 4. the lots go back to the dock from the page, with a reason
        self.assertEqual(sorted(m['uid'] for m in s['movedForDamp']), oracle.lots_at_risk())
        back = oracle.lots_at_risk()[0]
        status, _, body = call('POST', f'{H}/lots/{back}/zone', {'zone': 'D1', 'reason': 'Damp air has passed: back to D1 for picking.'})
        self.assertEqual(status, 200, body)
        lot_history = history(object='ProductInventory', uid=back, field='storageZone')
        self.assertEqual([(c['from'], c['to']) for c in lot_history[:3]], [('C', 'D1'), ('D1', 'C'), ('', 'D1')], lot_history)
        self.assertEqual([c['channel'] for c in lot_history[:3]], ['Humidity Guard page', 'Workflow decision on the Humidity Guard page', 'Setup'])
        self.assertTrue(same_user(lot_history[0]['changedBy']))
        status, _, body = call('POST', f'{H}/lots/{back}/zone', {'zone': 'D1'})
        self.assertEqual(status, 400, 'a move needs a reason')

        # 5. a change made outside Humidity Guard, straight through SCO's Data API, is noticed without a user
        status, _, body = call('GET', f'{SCO}/scdata/v1/productinventories/{back}')
        quantity = body['quantity']
        status, _, body = call('PATCH', f'{SCO}/scdata/v1/productinventories/{back}', {'quantity': quantity + 1})
        self.assertEqual(status, 200, body)
        try:
            outside = history(object='ProductInventory', uid=back, field='quantity')[0]
            self.assertEqual((float(outside['from']), float(outside['to'])), (quantity, quantity + 1))
            self.assertTrue(outside['detected'])
            self.assertEqual(outside['changedBy'], '')
            self.assertEqual(outside['channel'], 'Outside Humidity Guard')
        finally:
            call('PATCH', f'{SCO}/scdata/v1/productinventories/{back}', {'quantity': quantity})
            call('POST', f'{API}/audit/scan', {})

        # 6. start again; nobody answers; SCO closes the new issue by itself when the damp air passes
        s = replay({'reset': True})
        self.assertEqual(s['outlook']['level'], 'High')
        second_uid = s['window']['uid']
        self.assertNotEqual(second_uid, window_uid)
        self.assertEqual(sorted(l['uid'] for l in s['assessment']['lots']), oracle.lots_at_risk(), 'lots are back in D1')
        for line in oracle.deliveries_at_risk():
            status, _, body = call('GET', f'{SCO}/scdata/v1/supplyshipmentlines/{line}')
            self.assertFalse(body.get('receivingZone'), line)
        reset = history(object='ProductInventory', field='storageZone', limit=10)
        self.assertTrue(any(c['channel'] == 'Replay reset' for c in reset), reset)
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
            self.assertTrue(s['outlook']['endpoint'].startswith('http://weather-mock:8080/v1/forecast?'), s['outlook']['endpoint'])
            self.assertEqual(s['outlook']['level'], 'Watch')
            status, _, series = call('GET', H + '/series')
            self.assertEqual(status, 200, series)
            self.assertTrue(series['compare'], 'NWS values are stored as the second source')
            self.assertEqual(sorted(series['zones']), ['A', 'B', 'C', 'D1', 'D2'])
        finally:
            status, _, s = call('PUT', H + '/mode', {'mode': 'replay'})
            self.assertEqual(status, 200, s)

    def test_the_weather_mock_was_called_over_http(self):
        status, _, recent = call('GET', WEATHER_MOCK + '/mock/requests', auth=False)
        self.assertEqual(status, 200, recent)
        # the application's own requests (the unit tests ask with another User-Agent)
        archive = [r for r in recent if r['path'].startswith('/v1/archive?') and r['userAgent'] == 'sco-humidity-guard/0.1']
        self.assertTrue(archive, 'the application asked the archive path of the weather mock: %s' % recent)
        self.assertTrue(all(r['status'] == 200 for r in archive), archive)

    def test_nws_answers_when_open_meteo_fails(self):
        # fault drill: the weather mock fails Open-Meteo calls; the router falls back to the NWS forecast
        status, _, body = call('POST', WEATHER_MOCK + '/mock/faults', {'service': 'open-meteo', 'status': 503, 'count': 20}, auth=False)
        self.assertEqual(status, 200, body)
        try:
            status, _, s = call('PUT', H + '/mode', {'mode': 'fixture'})
            self.assertEqual(status, 200, s)
            self.assertEqual(s['outlook']['source'], 'nws fixture')
            self.assertTrue(s['outlook']['endpoint'].startswith('http://weather-mock:8080/gridpoints/'), s['outlook']['endpoint'])
            self.assertIn('Open-Meteo did not answer', s['outlook']['note'])
            self.assertIn('503', s['outlook']['note'])
        finally:
            call('POST', WEATHER_MOCK + '/mock/faults', {'clear': True}, auth=False)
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
