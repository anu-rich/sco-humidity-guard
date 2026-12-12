"""The humidity issue life cycle on the running application, through its REST API and SCO's.

    python3 -m unittest discover -s tests/py -v

1. At the start of the replay (Sunday 22:00 EST) the damp window is Ahead; the replay's weather came
   from the weather mock over HTTP.
2. SCO's per-minute task opens one issue for it; SCO's issue analysis runs the BPL, which finds the
   lots at risk (with their expiry on the day of the window), the supplier deliveries due in the
   window, the two places that would do, which one is right, what speaks for and against each, and
   creates the shift lead's workflow task.
3. The shift lead answers A through SCO's completeissueworkflow API (via this application); the lots
   move to the racks, the delivery lines at risk are marked to be received there, every change is in
   the field-level audit trail with who and why, and SCO closes the issue.
4. Monday 11:00: the damp air has passed; the lots go back to D1 from the page, with a reason.
5. A change made outside Humidity Guard (straight through SCO's Data API) is noticed by the audit scan.
6. The replay starts again and the shift lead answers B: the same goods go to the climate room.
7. The replay starts again, nobody answers, the damp air passes: SCO closes the issue by itself
   (noLongerValid).
SCO's KPI values are read before and after the decision and every change of the clock, twice each time.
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

    def check_kpis(self, now, windows_ahead):
        """SCO's KPI values agree with the clock at once. IRIS BI may answer from its result cache, which the first
        read fills, so a value that did not follow a change would show here."""
        for _ in range(2):
            self.assertEqual((kpi_value('HGuardDampHoursAhead'), kpi_value('HGuardDampWindowAhead')), (oracle.damp_hours_ahead(now), windows_ahead))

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
        self.assertEqual(oracle.damp_hours_ahead(start), window[2])
        self.check_kpis(start, 1)
        self.assertTrue(s['outlook']['endpoint'].startswith('http://weather-mock:8080/v1/archive?'), s['outlook']['endpoint'])
        window_uid = s['window']['uid']

        # the links to expiry and supplier deliveries, against the oracle
        a = s['assessment']
        self.assertEqual(a['windowDate'], oracle.window_date().isoformat())
        self.assertEqual({l['uid']: (l['daysLeft'], l['expiryStatus']) for l in a['lots']}, oracle.lots_at_risk_expiry())
        self.assertEqual({l['uid']: (l['quantity'], l['zoneId'], l['criticalRh']) for l in a['lots']}, oracle.lots_at_risk_figures())
        peaks = oracle.zone_peaks(oracle.storm_hours(), window)
        for zone, peak in a['zonePeaks'].items():
            # the application adds a variation to the door share (at most 0.05) and to the result (at most 0.8 points)
            self.assertAlmostEqual(peak['peak'], peaks[zone], delta=3, msg='modelled peak of zone ' + zone)
        self.assertEqual(a['limitReachedAt'], oracle.utc_text(oracle.first_limit()))
        due = oracle.deliveries_due()
        self.assertEqual([d['lineUid'] for d in a['deliveries']], [d['line'] for d in due])
        self.assertEqual([d['hoursLate'] for d in a['deliveries']], [d['hoursLate'] for d in due])
        self.assertEqual([(d['supplierName'], d['productId'], d['quantity'], d['eta']) for d in a['deliveries']],
                         [(d['supplier'], d['product'], d['quantity'], oracle.utc_text(d['eta'])) for d in due])
        self.assertEqual(sorted(d['lineUid'] for d in a['deliveries'] if d['atRisk']), oracle.deliveries_at_risk())
        self.assertEqual(a['goodsInZone'], oracle.goods_in_zone())
        self.assertEqual([i['uid'] for i in a['plan']['protect']], oracle.protection_order())
        self.assertEqual(a['plan']['freeBefore'], oracle.climate_room_free())
        # the options, the recommended one first: the racks, because the climate room has no place left for the lots that
        # arrive in the same hours and are kept there
        needed, room, more = len(oracle.protection_order()), oracle.climate_room_free(), len(oracle.also_for_the_climate_room())
        racks, racks_peak, racks_free = oracle.racks_instead()
        self.assertFalse(oracle.climate_room_is_right())
        self.assertEqual([(o['optionNumber'], o['action'], o.get('zone'), o.get('places'), o.get('free'), o['recommended']) for o in a['options']],
                         [('A', 'move', racks, needed, racks_free, 1), ('B', 'move', 'C', needed, room, 0), ('C', 'cover', None, None, None, 0)])
        self.assertAlmostEqual(a['options'][0]['peak'], racks_peak, delta=3)
        self.assertAlmostEqual(a['options'][1]['peak'], peaks['C'], delta=3)
        self.assertIn('the climate room keeps its %d free places for %d more lots arriving then' % (room, more), a['options'][0]['why'])
        self.assertIn('only %d place is left for %d more lots' % (room - needed, more), a['options'][1]['but'])
        self.assertIn('%d expired lots block places there.' % oracle.expired_in_the_climate_room()[0], a['options'][1]['but'])
        # the doors as a measure, what is at stake, and the hour of the trucks read the other way
        minutes, usual, first_hour, last_hour = oracle.door_minutes()
        self.assertEqual((a['doors']['minutes'], a['doors']['instead'], a['doors']['from'], a['doors']['to']),
                         (minutes, usual, oracle.utc_text(first_hour), oracle.utc_text(last_hour)))
        self.assertIn('open at most %d instead of %d minutes an hour' % (minutes, usual), a['options'][2]['facts'])
        self.assertEqual(a['atStake'], {'value': oracle.at_stake(), 'currency': 'USD'})
        self.assertEqual(a['deliveriesAtRiskIfLocal'], len(oracle.at_risk_if_local()))
        # what the data says against moving all of it: both deliveries at risk are early, and one lot can no longer ship
        promised = oracle.early_promises()
        self.assertEqual(len(promised), len({d['shipment'] for d in due if d['line'] in oracle.deliveries_at_risk()}))
        against = [c['text'] for c in a['caveats']]
        self.assertEqual(against[0], 'Both deliveries are early (promised for %s and %s): after the damp air they need no place.' %
                         (promised[0].strftime('%d'), promised[1].strftime('%d %b')))
        cannot = [l for l in a['lots'] if oracle.lots_at_risk_expiry()[l['uid']][1] == 'TooSoonToShip']
        self.assertEqual(against[1:], ['%d %s can no longer ship.' % (l['quantity'], l['productName']) for l in cannot])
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
        what = 'Move %d lots and %d deliveries to ' % (
            len(oracle.lots_at_risk()), len({d['shipment'] for d in due if d['line'] in oracle.deliveries_at_risk()}))
        self.assertEqual([o['optionName'] for o in analysis['scenarios']],
                         [what + 'racks ' + racks, what + 'climate room C', 'Cover them in place, open the doors less'])
        self.assertEqual([o['description'] for o in analysis['scenarios']], [o['description'] for o in a['options']], 'SCO keeps the whole texts')
        for sentence in against + [a['options'][0]['why'], a['options'][0]['but']]:
            self.assertIn(sentence, analysis['scenarios'][0]['description'], "SCO's scenario and the workflow task say so too")
        self.assertTrue(analysis.get('workflowId'))
        s = state()
        self.assertEqual(s['issue']['uid'], uid)
        self.assertEqual(sorted(l['uid'] for l in s['issue']['note']['analysis']['lots']), oracle.lots_at_risk())
        self.assertEqual(s['issue']['task']['role'], 'HGuard Shift Lead')
        self.assertFalse(s['issue']['task']['complete'])

        # an hour back the damp air is more than 3 hours away, but its record stays Ahead: SCO raises an issue only
        # once per record, so an issue that closed here would not come back an hour later
        s = replay({'hours': -1})
        self.assertEqual(s['outlook']['level'], 'Watch')
        self.assertEqual((s['window']['uid'], s['window']['status']), (window_uid, 'Ahead'))
        s = replay({'hours': 1})
        self.assertEqual((s['outlook']['level'], s['window']['uid'], s['window']['status']), ('High', window_uid, 'Ahead'))

        # 3. the shift lead answers A through SCO's workflow API; the lots move; SCO closes the issue
        status, _, body = call('POST', f'{H}/issues/{uid}/decision', {'option': 'A', 'comment': 'Moved to the racks by the CI shift lead'})
        self.assertEqual(status, 200, body)
        closed = wait_for(lambda: (lambda i: i if i.get('status') == 'closed' else None)(issue(uid)), 120, 'SCO closes the issue after the action')
        self.assertEqual(closed['resolutionType'], 'bpl')
        self.assertIn('CI shift lead', closed.get('resolutionNote', ''))
        self.assertEqual(closed['latestAnalysis']['actionTaken'], 'A')
        for lot in oracle.lots_at_risk():
            status, _, body = call('GET', f'{SCO}/scdata/v1/productinventories/{lot}')
            self.assertEqual((status, body.get('storageZone')), (200, racks), lot)
        for line in oracle.deliveries_at_risk():
            status, _, body = call('GET', f'{SCO}/scdata/v1/supplyshipmentlines/{line}')
            self.assertEqual((status, body.get('receivingZone')), (200, racks), line)
        s = state()
        self.assertEqual(s['assessment']['lots'], [], 'no lot at risk in the racks')
        self.assertEqual({z['zoneId']: z['free'] for z in s['zones'] if z['zoneId'] in ('C', racks)},
                         {'C': room, racks: racks_free - len(oracle.lots_at_risk())}, 'the climate room keeps its places')
        self.check_kpis(start, 1)

        # every change of the decision is in the field-level audit trail, with who decided and why
        changes = history(issue=uid)
        self.assertEqual(sorted(c['uid'] for c in changes), sorted(oracle.lots_at_risk() + oracle.deliveries_at_risk()))
        for c in changes:
            self.assertTrue(same_user(c['changedBy']), c)
            self.assertEqual(c['decision'], 'A', c)
            self.assertEqual(c['to'], racks, c)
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
        self.check_kpis(oracle.damp_window(oracle.storm_hours(), start)[1], 0)

        # 4. the lots can go back to the dock, but D1 is modelled to pass their limit again on Tuesday morning
        self.assertEqual(sorted(m['uid'] for m in s['movedForDamp']), oracle.lots_at_risk())
        now = oracle.damp_window(oracle.storm_hours(), start)[1]
        self.assertEqual(oracle.utc_text(now), MONDAY_11)
        for m in s['movedForDamp']:
            at, peak = oracle.limit_passed_again(m['uid'], now)
            self.assertEqual(m['again']['at'], oracle.utc_text(at), m)
            self.assertAlmostEqual(m['again']['peak'], peak, delta=3, msg=m)
            self.assertEqual(m['again']['dampHours'], oracle.damp_hours_in_a_row(at), m)
            self.assertLess(m['again']['dampHours'], 6, 'SCO will open no issue for it')
            self.assertEqual(m['again']['limit'], oracle.lots_at_risk_figures()[m['uid']][2], m)
            self.assertEqual(m['expiryStatus'], oracle.lots_at_risk_expiry()[m['uid']][1], m)
        # they go back from the page, with a reason
        back = oracle.lots_at_risk()[0]
        status, _, body = call('POST', f'{H}/lots/{back}/zone', {'zone': 'D1', 'reason': 'Damp air has passed: back to D1 for picking.'})
        self.assertEqual(status, 200, body)
        lot_history = history(object='ProductInventory', uid=back, field='storageZone')
        self.assertEqual([(c['from'], c['to']) for c in lot_history[:3]], [(racks, 'D1'), ('D1', racks), ('', 'D1')], lot_history)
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

        # 6. start again; the shift lead chooses B: the goods go to the climate room
        s = replay({'reset': True})
        self.assertEqual(s['outlook']['level'], 'High')
        self.check_kpis(start, 1)
        second_uid = s['window']['uid']
        self.assertNotEqual(second_uid, window_uid)
        self.assertEqual(sorted(l['uid'] for l in s['assessment']['lots']), oracle.lots_at_risk(), 'lots are back in D1')
        for line in oracle.deliveries_at_risk():
            status, _, body = call('GET', f'{SCO}/scdata/v1/supplyshipmentlines/{line}')
            self.assertFalse(body.get('receivingZone'), line)
        reset = history(object='ProductInventory', field='storageZone', limit=10)
        self.assertTrue(any(c['channel'] == 'Replay reset' for c in reset), reset)
        second = wait_for(lambda: issues_for(second_uid), 180, 'SCO opens an issue for the new window')[0]['uid']
        # like the page: answer once SCO has registered the workflow task
        wait_for(lambda: (lambda i: (i.get('latestAnalysis') or {}).get('status') == 'workflow' and (i.get('task') or {}).get('id'))(state()['issue']),
                 240, 'SCO asks the shift lead')
        status, _, body = call('POST', f'{H}/issues/{second}/decision', {'option': 'B'})
        self.assertEqual(status, 200, body)
        closed = wait_for(lambda: (lambda i: i if i.get('status') == 'closed' else None)(issue(second)), 120, 'SCO closes the issue after option B')
        self.assertEqual((closed['resolutionType'], closed['latestAnalysis']['actionTaken']), ('bpl', 'B'))
        changes = history(issue=second)
        self.assertEqual(sorted(c['uid'] for c in changes), sorted(oracle.lots_at_risk() + oracle.deliveries_at_risk()))
        self.assertEqual({(c['decision'], c['to']) for c in changes}, {('B', 'C')}, changes)
        s = state()
        self.assertEqual(s['assessment']['lots'], [], 'no lot at risk in the climate room')
        self.assertEqual({z['zoneId']: z['free'] for z in s['zones'] if z['zoneId'] in ('C', racks)},
                         {'C': room - len(oracle.lots_at_risk()), racks: racks_free})

        # 7. start again; nobody answers; SCO closes the new issue by itself when the damp air passes
        third_uid = replay({'reset': True})['window']['uid']
        third = wait_for(lambda: issues_for(third_uid), 180, 'SCO opens an issue for the new window')[0]['uid']
        replay({'to': MONDAY_11})
        closed = wait_for(lambda: (lambda i: i if i.get('status') == 'closed' else None)(issue(third)), 180, 'SCO closes the unanswered issue')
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
