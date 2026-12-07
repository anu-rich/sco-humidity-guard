"""Offline tests of the weather mock (docker/weather-mock/server.py). No Docker and no IRIS needed:
the server runs in a thread on a free local port.

The mock must answer at the real services' paths with the recorded responses, unchanged, and refuse
requests the recordings cannot answer, in the services' own error style.
"""
import importlib.util
import json
import os
import threading
import unittest
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
MOCK = os.path.join(HERE, '..', '..', 'docker', 'weather-mock')

spec = importlib.util.spec_from_file_location('weather_mock_server', os.path.join(MOCK, 'server.py'))
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)
server.ACCESS_LOG = False

SITE = 'latitude=40.26407&longitude=-76.79541'
HOURLY = 'hourly=relative_humidity_2m,temperature_2m,dew_point_2m'
UA = {'User-Agent': 'sco-humidity-guard-tests'}


class WeatherMockTest(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.httpd = server.ThreadingHTTPServer(('127.0.0.1', 0), server.Handler)
        cls.base = 'http://127.0.0.1:%d' % cls.httpd.server_address[1]
        cls.thread = threading.Thread(target=cls.httpd.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()
        cls.httpd.server_close()

    def call(self, path, method='GET', body=None, headers=None):
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(self.base + path, data=data, method=method, headers=headers or {})
        if data is not None:
            request.add_header('Content-Type', 'application/json')
        try:
            with urllib.request.urlopen(request, timeout=10) as response:
                return response.status, response.headers, response.read()
        except urllib.error.HTTPError as error:
            return error.code, error.headers, error.read()

    def recording(self, name):
        with open(os.path.join(MOCK, 'recordings', name), 'rb') as f:
            return f.read()

    def test_open_meteo_forecast_is_the_recording(self):
        status, headers, body = self.call(f'/v1/forecast?{SITE}&{HOURLY}&past_days=1&forecast_days=3&timezone=GMT')
        self.assertEqual(status, 200)
        self.assertEqual(body, self.recording(server.FORECAST_FILE))
        self.assertIn('application/json', headers['Content-Type'])

    def test_open_meteo_archive_is_the_recording(self):
        status, _, body = self.call(f'/v1/archive?{SITE}&start_date=2016-12-03&end_date=2016-12-06&{HOURLY}&timezone=GMT')
        self.assertEqual(status, 200)
        self.assertEqual(body, self.recording(server.ARCHIVE_FILE))

    def test_open_meteo_refuses_what_is_not_recorded(self):
        status, _, body = self.call(f'/v1/forecast?latitude=48.85&longitude=2.35&{HOURLY}')
        self.assertEqual(status, 404)
        self.assertTrue(json.loads(body)['error'])
        status, _, _ = self.call(f'/v1/forecast?{SITE}&hourly=snowfall')
        self.assertEqual(status, 400)
        status, _, _ = self.call(f'/v1/archive?{SITE}&start_date=2020-01-01&end_date=2020-01-02&{HOURLY}')
        self.assertEqual(status, 404)
        status, _, _ = self.call(f'/v1/archive?{SITE}&{HOURLY}')
        self.assertEqual(status, 400, 'the archive needs start_date and end_date')
        status, _, _ = self.call(f'/v1/forecast?{SITE}&{HOURLY}&timezone=America%2FNew_York')
        self.assertEqual(status, 400, 'the recordings are in GMT')

    def test_nws_points_then_gridpoint(self):
        status, headers, body = self.call('/points/40.2641,-76.7954', headers=UA)
        self.assertEqual(status, 200)
        self.assertEqual(headers['Content-Type'], 'application/geo+json')
        grid = json.loads(body)['properties']['forecastGridData']
        self.assertEqual(grid, 'https://api.weather.gov/gridpoints/CTP/109,38')
        status, _, body = self.call(grid.split('api.weather.gov')[1], headers=UA)
        self.assertEqual(status, 200)
        self.assertEqual(body, self.recording('nws-gridpoint-CTP-109-38-2026-12-01T10Z.json'))

    def test_nws_needs_a_user_agent_and_a_known_point(self):
        request = urllib.request.Request(self.base + '/points/40.2641,-76.7954')
        request.add_header('User-Agent', '')
        try:
            urllib.request.urlopen(request, timeout=10)
            self.fail('expected 403')
        except urllib.error.HTTPError as error:
            self.assertEqual(error.code, 403)
        status, _, body = self.call('/points/39.0,-77.0', headers=UA)
        self.assertEqual((status, json.loads(body)['status']), (404, 404))
        status, _, _ = self.call('/gridpoints/LWX/1,1', headers=UA)
        self.assertEqual(status, 404)

    def test_fault_drill(self):
        status, _, _ = self.call('/mock/faults', 'POST', {'service': 'open-meteo', 'status': 503, 'count': 2})
        self.assertEqual(status, 200)
        try:
            for _ in range(2):
                status, _, body = self.call(f'/v1/forecast?{SITE}&{HOURLY}')
                self.assertEqual(status, 503)
                self.assertTrue(json.loads(body)['error'])
            status, _, _ = self.call('/points/40.2641,-76.7954', headers=UA)
            self.assertEqual(status, 200, 'a fault for open-meteo leaves the NWS alone')
            status, _, _ = self.call(f'/v1/forecast?{SITE}&{HOURLY}')
            self.assertEqual(status, 200, 'the drill ends after its count')
            status, _, _ = self.call('/mock/faults', 'POST', {'service': 'weather', 'status': 200})
            self.assertEqual(status, 400)
        finally:
            self.call('/mock/faults', 'POST', {'clear': True})

    def test_health_and_request_log(self):
        self.call(f'/v1/forecast?{SITE}&{HOURLY}')
        status, _, body = self.call('/mock/health')
        self.assertEqual(status, 200)
        health = json.loads(body)
        self.assertEqual(health['status'], 'ok')
        self.assertIn(server.ARCHIVE_FILE, health['recordings'])
        self.assertGreaterEqual(health['requests'].get('/v1/forecast', 0), 1)
        status, _, body = self.call('/mock/requests')
        recent = json.loads(body)
        self.assertTrue(any(r['path'].startswith('/v1/forecast') for r in recent))
        self.assertFalse(any(r['path'].startswith('/mock/') for r in recent), 'health checks stay out of the request log')


if __name__ == '__main__':
    unittest.main()
