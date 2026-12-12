"""Offline tests of the humidity code (python/hguard_*.py) and of the own dataset. No IRIS needed.

The generated files in data/own must be exactly what the generator writes, and the results must agree
with tests/py/oracle_humidity.py, which derives them from the raw files on its own.
"""
import csv
import datetime as dt
import filecmp
import os
import shutil
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..', '..')
sys.path.insert(0, os.path.join(ROOT, 'python'))

import hguard_indoor as indoor  # noqa: E402
import hguard_owndata as owndata  # noqa: E402
import hguard_plan as plan  # noqa: E402
import hguard_weather as weather  # noqa: E402
import oracle_humidity as oracle  # noqa: E402

WEATHER = os.path.join(ROOT, 'docker', 'weather-mock', 'recordings')


def read(name):
    with open(os.path.join(WEATHER, name), encoding='utf-8') as f:
        return f.read()


class GeneratorTest(unittest.TestCase):

    def test_generated_files_are_reproducible(self):
        with tempfile.TemporaryDirectory() as tmp:
            shutil.copytree(os.path.join(ROOT, 'data', 'own'), os.path.join(tmp, 'data', 'own'))
            for name in ('lot_zones.csv', 'door_activity.csv', 'indoor_model.csv'):
                os.remove(os.path.join(tmp, 'data', 'own', name))
            owndata.generate(tmp, contest_dir=oracle.contest_dataset.folder(), recordings=WEATHER)
            for name in ('lot_zones.csv', 'door_activity.csv', 'indoor_model.csv'):
                self.assertTrue(filecmp.cmp(os.path.join(tmp, 'data', 'own', name), os.path.join(ROOT, 'data', 'own', name), shallow=False), name)

    def test_lot_positions_follow_the_rules(self):
        expected = oracle.lot_zones()
        with open(os.path.join(ROOT, 'data', 'own', 'lot_zones.csv'), encoding='utf-8', newline='') as f:
            rows = list(csv.DictReader(f))
        self.assertEqual(len(rows), 120)
        self.assertEqual({r['uid']: r['storageZone'] for r in rows}, expected)
        staged = [r for r in rows if r['storageZone'] in ('D1', 'D2')]
        self.assertEqual(len(staged), 16, 'one staged lot per part')
        self.assertLessEqual(sum(1 for r in rows if r['storageZone'] == 'C'),
                             int(next(z for z in owndata.zones() if z['zoneId'] == 'C')['capacityLots']))

    def test_replay_night_is_the_weekend_after_the_snapshot(self):
        self.assertEqual(owndata.replay_sunday('2026-12-11').isoformat(), '2026-12-13')
        self.assertEqual(owndata.replay_shift_days('2026-12-11') % 7, 0)
        self.assertEqual(owndata.replay_timeline('2026-12-11')['start'], '2026-12-14T03:00:00Z')
        self.assertEqual(owndata.replay_sunday('2026-12-13').isoformat(), '2026-12-13')


class WeatherTest(unittest.TestCase):

    def test_open_meteo_fixture(self):
        points = weather.parse_open_meteo(read('open-meteo-forecast-2026-12-01T10Z.json'))
        self.assertEqual(len(points), 96)
        self.assertEqual(points[0]['time'], '2026-11-30T00:00:00Z')
        self.assertTrue(all(p['rh'] is not None for p in points))

    def test_nws_fixture_is_expanded_to_hours(self):
        points = weather.parse_nws(read('nws-gridpoint-CTP-109-38-2026-12-01T10Z.json'))
        times = [p['time'] for p in points]
        self.assertEqual(times, sorted(set(times)), 'one value per hour, in order')
        step = {weather.to_time(b) - weather.to_time(a) for a, b in zip(times, times[1:])}
        self.assertEqual(step, {dt.timedelta(hours=1)})

    def test_storm_outlook_agrees_with_the_oracle(self):
        points = owndata.replay_points(read(owndata.STORM_FILE))
        hours = oracle.storm_hours()
        start = oracle.replay_start()
        for offset in range(-4, 16):
            now = start + dt.timedelta(hours=offset)
            ours = weather.outlook(points, oracle.utc_text(now))
            self.assertEqual(ours['level'], oracle.level(hours, now), oracle.utc_text(now))
        window = oracle.damp_window(hours, start)
        ours = weather.outlook(points, oracle.utc_text(start))['window']
        self.assertEqual((ours['start'], ours['end'], ours['hours'], ours['peak']),
                         (oracle.utc_text(window[0]), oracle.utc_text(window[1]), window[2], window[3]))

    def test_storm_story(self):
        # the numbers the README tells: 10 damp hours from 01:00 EST, peak 100 percent, High from 22:00
        points = owndata.replay_points(read(owndata.STORM_FILE))
        outlook = weather.outlook(points, '2026-12-14T03:00:00Z')
        self.assertEqual(outlook['level'], 'High')
        self.assertEqual(outlook['window'], {'start': '2026-12-14T06:00:00Z', 'end': '2026-12-14T16:00:00Z', 'hours': 10, 'peak': 100.0})
        self.assertEqual(weather.outlook(points, '2026-12-14T02:00:00Z')['level'], 'Watch', '21:00 EST: not yet High')
        self.assertNotEqual(weather.outlook(points, '2026-12-14T16:00:00Z')['level'], 'High', '11:00 EST: the window has passed')


class ExposureTest(unittest.TestCase):

    def test_lots_at_risk_agree_with_the_oracle(self):
        points = owndata.replay_points(read(owndata.STORM_FILE))
        window = weather.outlook(points, '2026-12-14T03:00:00Z')['window']
        readings = indoor.indoor_series(points, owndata.zones())
        with open(os.path.join(ROOT, 'data', 'own', 'lot_zones.csv'), encoding='utf-8', newline='') as f:
            lots = [dict(r, quantity=float(r['quantity'])) for r in csv.DictReader(f)]
        risk = indoor.exposure(lots, owndata.products(), readings, window)
        self.assertEqual(sorted(r['uid'] for r in risk), oracle.lots_at_risk())
        self.assertEqual(sorted(r['productId'] for r in risk), ['PART003', 'PART004', 'PART005'])
        peaks = indoor.zone_peaks(readings, window['start'], window['end'])
        expected = oracle.zone_peaks(oracle.storm_hours(), oracle.damp_window(oracle.storm_hours(), oracle.replay_start()))
        for zone, value in expected.items():
            self.assertAlmostEqual(peaks[zone]['peak'], value, delta=2.0, msg=zone)

    def test_model_is_deterministic(self):
        points = owndata.replay_points(read(owndata.STORM_FILE))
        self.assertEqual(indoor.indoor_series(points, owndata.zones()), indoor.indoor_series(points, owndata.zones()))


def replay_night():
    """The recorded night moved to the replay night, the modelled indoor readings and the damp window."""
    points = owndata.replay_points(read(owndata.STORM_FILE))
    readings = indoor.indoor_series(points, owndata.zones())
    window = weather.outlook(points, '2026-12-14T03:00:00Z')['window']
    return points, readings, window


def contest_rows(name):
    with open(oracle.contest_dataset.csv_path(name), encoding='utf-8-sig', newline='') as f:
        return list(csv.DictReader(f))


def sco_time(text):
    """A dataset time the way SCO's Data API gives it: '2026-12-14 09:00:00' -> '2026-12-14T09:00:00Z'."""
    return text[:10] + 'T' + text[11:13] + ':00:00Z' if text else ''


def delivery_lines():
    """The supply shipment lines to the DC that are not delivered, in the shape HGuard.Humidity.Analysis
    reads them from SCO."""
    suppliers = {r['ID']: r['Name'] for r in contest_rows('suppliers.csv')}
    shipments = {r['ID']: r for r in contest_rows('supplyShipments.csv') if r['DestinationId'] == 'LOC-WARE-001' and not r['DeliveryDate']}
    out = []
    for line in contest_rows('supplyShipmentLines.csv'):
        s = shipments.get(line['ShipmentId'])
        if s:
            out.append({'shipmentUid': s['ID'], 'supplierId': s['SupplierId'], 'supplierName': suppliers[s['SupplierId']],
                        'eta': sco_time(s['ETA']), 'committed': sco_time(s['CommittedDeliveryDate']), 'requested': sco_time(s['RequestedDeliveryDate']),
                        'lineUid': line['ID'], 'productId': line['ProductId'], 'quantity': float(line['Quantity']), 'receivingZone': ''})
    return out


def lots_on(day):
    """The lots with their zone and their expiry on a day, as HGuard.Humidity.Analysis.Lots gives them."""
    with open(os.path.join(ROOT, 'data', 'own', 'lot_zones.csv'), encoding='utf-8', newline='') as f:
        zones = {r['uid']: r['storageZone'] for r in csv.DictReader(f)}
    out = []
    for r in contest_rows('productInventory.csv'):
        if float(r['Quantity'] or 0) <= 0:
            continue
        left, status = oracle.expiry_on(r['ExpirationDate'], day)
        out.append({'uid': r['id'], 'productId': r['ProductId'], 'quantity': float(r['Quantity']), 'storageZone': zones[r['id']],
                    'expirationDate': r['ExpirationDate'], 'daysLeft': left, 'expiryStatus': status})
    return out


def prices():
    """The average purchase price per product, as HGuard.Humidity.Analysis.Prices reads it from SCO."""
    paid, units = {}, {}
    for line in contest_rows('purchaseOrderLines.csv'):
        if float(line['Quantity'] or 0) > 0:
            paid[line['ProductId']] = paid.get(line['ProductId'], 0) + float(line['Value'])
            units[line['ProductId']] = units.get(line['ProductId'], 0) + float(line['Quantity'])
    return {p: {'price': round(paid[p] / units[p], 4), 'currency': 'USD'} for p in paid}


def advice(as_of='2026-12-11', racks=None):
    """What the shift lead is told on the replayed night of the week of as_of, put together as HGuard.Humidity.Analysis
    does it. racks sets another modelled peak for the racks."""
    points = owndata.replay_points(read(owndata.STORM_FILE), as_of)
    start = owndata.replay_timeline(as_of)['start']
    window = weather.outlook(points, start)['window']
    readings = indoor.indoor_series(points, owndata.zones())
    lots = lots_on(indoor.local_time(window['start']).date())
    at_risk = indoor.exposure(lots, owndata.products(), readings, window)
    due = plan.inbound(delivery_lines(), owndata.products(), readings, 'D2', window, start)
    peaks = indoor.zone_peaks(readings, window['start'], window['end'])
    for zone in 'AB' if racks else '':
        peaks[zone]['peak'] = racks
    return plan.advise({'plan': plan.protection_plan(at_risk, due, oracle.climate_room_free()), 'lots': lots, 'atRisk': at_risk, 'lines': due,
                        'products': owndata.products(), 'zones': owndata.zones(), 'peaks': peaks, 'outdoor': points, 'readings': readings,
                        'window': window, 'safeZone': 'C', 'limitAt': 'Mon 14 Dec 04:00', 'prices': prices()})


class AdviceTest(unittest.TestCase):

    def test_on_the_replayed_night_the_racks_are_right(self):
        """The climate room has places for the goods at risk, but not for the chocolate that arrives in the same hours."""
        self.assertFalse(oracle.climate_room_is_right())
        told = advice()
        racks, climate, cover = told['options']
        zone, peak, free = oracle.racks_instead()
        needed, more, room = len(oracle.protection_order()), len(oracle.also_for_the_climate_room()), oracle.climate_room_free()
        self.assertEqual([(o['optionNumber'], o['action'], o.get('zone'), o.get('places'), o.get('free'), o['recommended']) for o in told['options']],
                         [('A', 'move', zone, needed, free, 1), ('B', 'move', 'C', needed, room, 0), ('C', 'cover', None, None, None, 0)])
        self.assertAlmostEqual(racks['peak'], peak, delta=2)
        self.assertEqual(racks['facts'], f"Peaks at {racks['peak']} %, takes {needed} of {free} free places.")
        self.assertEqual(racks['why'], f"Better: {60 - racks['peak']:.1f} points below the limit, and the climate room keeps its {room} free places for {more} more lots arriving then.")
        self.assertEqual(racks['but'], f"Against it: {racks['peak'] - climate['peak']:.1f} points damper than the climate room.")
        expired, units = oracle.expired_in_the_climate_room()
        self.assertEqual((told['places']['expired'], expired), ({'lots': expired, 'units': units}, 3))
        self.assertEqual(climate['but'], f'Against it: only {room - needed} place is left for {more} more lots that arrive then and are kept there. '
                                         f'{expired} expired lots block places there.')
        self.assertEqual(climate['why'], '', 'only the recommended option says why it is better')
        self.assertEqual(told['recommendation'], f'Move 3 lots and 2 deliveries to racks {zone} before Mon 14 Dec 04:00 ({needed} of {free} free places).')
        self.assertTrue(all(len(o['description']) <= 512 for o in told['options']), 'SCO keeps 512 characters')

    def test_on_the_next_weekend_the_climate_room_is_right(self):
        """On the night of 20 December no truck arrives: three lots need a place, and the climate room has six."""
        told = advice('2026-12-18')
        climate, racks, cover = told['options']
        self.assertEqual([(o['optionNumber'], o.get('zone'), o.get('places'), o.get('free'), o['recommended']) for o in told['options']],
                         [('A', 'C', 3, oracle.climate_room_free(), 1), ('B', 'A', 3, 20, 0), ('C', None, None, None, 0)])
        self.assertEqual(climate['why'], 'Better: the driest place, and no other lot needs it in these hours.')
        self.assertTrue(climate['but'].startswith('Against it: '), climate['but'])

    def test_the_climate_room_is_right_when_the_racks_come_too_close_to_the_limit(self):
        for peak, zone, why in ((55, 'A', '5 points below the limit, and the climate room keeps its 6 free places for 2 more lots arriving then.'),
                                (55.1, 'C', 'racks A would stay only 4.9 points below the limit.'),
                                (61, 'C', 'no other zone below the limit has room for everything.')):
            best = advice(racks=peak)['options'][0]
            self.assertEqual((best['optionNumber'], best['zone'], best['recommended'], best['why']), ('A', zone, 1, 'Better: ' + why), peak)

    def test_the_rule(self):
        def told(protect, uncovered, left, kept, margin):
            other = None if margin is None else {'zoneId': 'A', 'margin': margin}
            return plan.recommend({'protect': ['item'] * protect, 'uncovered': ['item'] * uncovered, 'freeAfter': left}, {'other': other, 'alsoKept': ['lot'] * kept})
        self.assertEqual(told(3, 0, 3, 0, 9), 'climate', 'a place for everything, and nobody else needs the room')
        self.assertEqual(told(3, 0, 3, 3, 9), 'climate', 'places enough for the others too')
        self.assertEqual(told(3, 0, 2, 3, 9), 'other', 'one place short for the others')
        self.assertEqual(told(3, 0, 2, 3, 5), 'other', '5 points below the limit are enough')
        self.assertEqual(told(3, 0, 2, 3, 4.9), 'climate', 'less is not')
        self.assertEqual(told(3, 0, 2, 3, None), 'climate', 'no other zone would do')
        self.assertEqual(told(3, 2, 0, 0, 9), 'other', 'the climate room is too small')
        self.assertEqual(told(3, 2, 0, 0, 4.9), 'climate', 'too small, but the only safe place')
        self.assertEqual(told(0, 5, 0, 0, 4.9), 'other', 'the climate room is full')
        self.assertEqual(told(0, 5, 0, 0, None), 'cover', 'no place anywhere')

    def test_the_doors_as_a_measure_agree_with_the_oracle(self):
        told = advice()
        minutes, usual, first, last = oracle.door_minutes()
        self.assertEqual((told['doors']['minutes'], told['doors']['instead'], told['doors']['from'], told['doors']['to']),
                         (minutes, usual, oracle.utc_text(first), oracle.utc_text(last)))
        self.assertEqual((minutes, usual), (26, 39))
        self.assertLess(told['doors']['peak'], 60)
        self.assertEqual(told['options'][2]['facts'], f"With the dock doors open at most {minutes} instead of {usual} minutes an hour from 04:00 to 09:00, "
                                                      f"nothing has to move: by our example model, D1 then peaks at {told['doors']['peak']} %.")
        self.assertEqual(told['options'][2]['but'], 'Against it: 7 trucks want the doors then.')
        _, readings, window = replay_night()
        points = owndata.replay_points(read(owndata.STORM_FILE))
        self.assertIsNone(indoor.door_measure([], owndata.zones(), points, readings, window['start'], window['end']), 'nothing at risk')
        self.assertIsNone(indoor.door_measure([{'zoneId': 'D1', 'criticalRh': 45}], owndata.zones(), points, readings, window['start'], window['end']),
                          'shut doors would not be enough')

    def test_the_hour_of_the_trucks(self):
        """The dataset gives every truck the same hour, without a time zone. Read as local time, no delivery is at risk."""
        self.assertEqual(oracle.truck_hours(), {'09:00:00'})
        self.assertEqual(advice()['deliveriesAtRiskIfLocal'], len(oracle.at_risk_if_local()))
        self.assertEqual(oracle.at_risk_if_local(), [])

    def test_what_is_at_stake(self):
        self.assertEqual(advice()['atStake'], {'value': oracle.at_stake(), 'currency': 'USD'})
        self.assertEqual(oracle.at_stake(), 19751.5)
        item = {'productId': 'P', 'quantity': 3}
        self.assertEqual(plan.at_stake([item, item], {'P': {'price': 1.25, 'currency': 'USD'}}), {'value': 7.5, 'currency': 'USD'})
        self.assertIsNone(plan.at_stake([item], {}), 'no price')
        self.assertIsNone(plan.at_stake([], {}), 'nothing at risk')

    def test_damp_hours_in_a_row(self):
        points = owndata.replay_points(read(owndata.STORM_FILE))
        for time in ('2026-12-14T06:00:00Z', '2026-12-14T15:00:00Z', '2026-12-15T09:00:00Z', '2026-12-15T13:00:00Z'):
            self.assertEqual(weather.damp_hours_at(points, time), oracle.damp_hours_in_a_row(weather.to_time(time)), time)
        self.assertEqual([weather.damp_hours_at(points, f'2026-12-{t}:00:00Z') for t in ('14T06', '14T16', '15T09')], [10, 0, 4])


class PlanTest(unittest.TestCase):

    def test_deliveries_due_in_the_damp_window_agree_with_the_oracle(self):
        _, readings, window = replay_night()
        due = plan.inbound(delivery_lines(), owndata.products(), readings, 'D2', window, '2026-12-14T03:00:00Z')
        expected = oracle.deliveries_due()
        self.assertEqual([d['lineUid'] for d in due], [d['line'] for d in expected])
        self.assertEqual([d['hoursLate'] for d in due], [d['hoursLate'] for d in expected])
        self.assertEqual(sorted(d['lineUid'] for d in due if d['atRisk']), oracle.deliveries_at_risk())
        self.assertEqual(len({d['shipmentUid'] for d in due}), 7)
        self.assertEqual(len({d['shipmentUid'] for d in due if d['hoursLate'] > 0}), 3, 'three deliveries late against the committed date')
        self.assertEqual(sorted(d['productId'] for d in due if d['atRisk']), ['PART004', 'PART005'])

    def test_no_delivery_is_due_once_its_hour_has_passed(self):
        _, readings, window = replay_night()
        due = plan.inbound(delivery_lines(), owndata.products(), readings, 'D2', window, '2026-12-14T10:00:00Z')
        self.assertEqual(due, [])

    def test_plan_order_agrees_with_the_oracle(self):
        _, readings, window = replay_night()
        lots = indoor.exposure(lots_on(oracle.window_date()), owndata.products(), readings, window)
        self.assertEqual({l['uid']: (l['daysLeft'], l['expiryStatus']) for l in lots}, oracle.lots_at_risk_expiry())
        due = plan.inbound(delivery_lines(), owndata.products(), readings, 'D2', window, '2026-12-14T03:00:00Z')
        result = plan.protection_plan(lots, [d for d in due if d['atRisk']], 6)
        self.assertEqual([i['uid'] for i in result['protect']], oracle.protection_order())
        self.assertEqual((result['freeBefore'], result['freeAfter'], result['uncovered'], result['expired']), (6, 1, [], []))
        self.assertEqual(result['protect'][-1]['expiryStatus'], 'TooSoonToShip', 'the lot too close to expiry to ship comes last')

    def test_another_place_must_be_dry_enough_and_have_room_for_everything(self):
        zones = [{'zoneId': z, 'name': 'Zone ' + z, 'capacityLots': n} for z, n in (('A', 4), ('B', 9), ('C', 9), ('D', 9))]
        products = {'COOKIE': {'criticalRelativeHumidity': 60}, 'NUT': {'criticalRelativeHumidity': 75}, 'CHOC': {'criticalRelativeHumidity': 70}}
        lots = [{'productId': p, 'storageZone': z} for p, z in (('COOKIE', 'A'), ('COOKIE', 'A'), ('NUT', 'B'), ('CHOC', 'C'), ('CHOC', 'C'), ('CHOC', 'D'))]
        dry = {'A': {'peak': 50}, 'B': {'peak': 45}, 'C': {'peak': 41}, 'D': {'peak': 66}}

        def other(wanted, peaks=dry):
            items = [{'productId': p} for p in wanted]
            return (plan.places({'protect': items, 'uncovered': []}, [], lots, products, zones, peaks, 'C')['other'] or {}).get('zoneId')
        self.assertEqual(other(['COOKIE', 'COOKIE']), 'A', 'where the lots of the same product stand, although B is drier')
        self.assertEqual(other(['COOKIE'] * 3), 'B', 'A has two free positions only')
        self.assertEqual(other(['COOKIE'] * 9), None, 'nowhere room for nine')
        self.assertEqual(other(['COOKIE'], dict(dry, A={'peak': 60}, B={'peak': 61})), None, 'the limit counts as reached')
        self.assertEqual(other(['NUT', 'COOKIE'], dict(dry, A={'peak': 62}, B={'peak': 59})), 'B', 'the lowest limit counts')
        self.assertEqual(other([]), None, 'nothing to protect')
        lines = [{'lineUid': p, 'productId': p, 'atRisk': risky} for p, risky in (('CHOC', False), ('COOKIE', True), ('NUT', False), ('NEW', False))]
        found = plan.places({'protect': [], 'uncovered': []}, lines, lots, products, zones, dry, 'C')
        self.assertEqual(found, {'other': None, 'alsoKept': ['CHOC'], 'expired': {'lots': 0, 'units': 0}})

    def test_plan_rules(self):
        def lot(uid, status, sensitivity='High', quantity=10, reaches='2026-12-14T09:00:00Z'):
            return {'uid': uid, 'productId': 'P', 'productName': uid, 'quantity': quantity, 'zoneId': 'D1', 'sensitivity': sensitivity,
                    'reachesAt': reaches, 'expiryStatus': status, 'daysLeft': {'Expired': -1, 'TooSoonToShip': 5}.get(status, 40)}
        lots = [lot('soon', 'TooSoonToShip', quantity=500), lot('gone', 'Expired', quantity=900), lot('medium', 'OkToShip', 'Medium'),
                lot('late-risk', 'OkToShip', reaches='2026-12-14T12:00:00Z'), lot('big', 'OkToShip', quantity=50), lot('small', 'OkToShip', quantity=5)]
        result = plan.protection_plan(lots, [], 3)
        self.assertEqual([i['uid'] for i in result['protect']], ['big', 'small', 'medium'])
        self.assertEqual([i['uid'] for i in result['uncovered']], ['late-risk', 'soon'])
        self.assertEqual([i['uid'] for i in result['expired']], ['gone'], 'an expired lot never gets a position')
        self.assertEqual(plan.protection_plan(lots, [], 0)['protect'], [])


if __name__ == '__main__':
    unittest.main()
