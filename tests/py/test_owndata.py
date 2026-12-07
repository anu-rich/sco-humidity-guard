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
import hguard_weather as weather  # noqa: E402
import oracle_humidity as oracle  # noqa: E402

WEATHER = os.path.join(ROOT, 'data', 'weather')


def read(name):
    with open(os.path.join(WEATHER, name), encoding='utf-8') as f:
        return f.read()


class GeneratorTest(unittest.TestCase):

    def test_generated_files_are_reproducible(self):
        with tempfile.TemporaryDirectory() as tmp:
            for folder in ('data/contest', 'data/weather', 'data/own'):
                shutil.copytree(os.path.join(ROOT, folder), os.path.join(tmp, folder))
            for name in ('lot_zones.csv', 'door_activity.csv', 'indoor_model.csv'):
                os.remove(os.path.join(tmp, 'data', 'own', name))
            owndata.generate(tmp)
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


if __name__ == '__main__':
    unittest.main()
