"""Tests against the running application, through the web server, as a client would use it.

    python3 -m unittest discover -s tests/py -v

Settings: BASE_URL (default http://localhost:52773), IRIS_USER (superuser), IRIS_PASSWORD (SYS).
Expected numbers come from tests/py/oracle.py, which reads the contest CSV files directly.
"""
import unittest

import client
import oracle
from client import API, APP, BASE, SCO, WEATHER_MOCK, call


class ApplicationTest(unittest.TestCase):

    def test_health(self):
        status, _, body = call('GET', API + '/health')
        self.assertEqual(status, 200, body)
        self.assertEqual(body['status'], 'ok')
        self.assertEqual(body['namespace'], 'SC')
        self.assertTrue(body['startup']['ready'], body)
        self.assertTrue(body['dataset']['loaded'], body)
        self.assertTrue(body['ipm']['registered'], 'the module is not registered with IPM: the build compiled the sources directly')

    def test_login_is_required_and_browsers_are_asked_for_it(self):
        for url in (API + '/health', API + '/humidity', APP + '/', APP + '/ui/index.html'):
            status, headers, _ = call('GET', url, auth=False)
            self.assertEqual(status, 401, url)
            self.assertIn('basic', (headers.get('WWW-Authenticate') or '').lower(), url)

    def test_wrong_password_is_refused(self):
        status, _, _ = call('GET', API + '/health', password=client.PASSWORD + '-wrong')
        self.assertEqual(status, 401)

    def test_status_page(self):
        status, headers, body = call('GET', APP + '/ui/')
        self.assertEqual(status, 200)
        self.assertIn('text/html', headers.get('Content-Type', ''))
        self.assertIn('<title>Humidity Guard</title>', body)
        for name, kind in (('app.js', 'text/javascript'), ('style.css', 'text/css'), ('favicon.svg', 'image/svg+xml')):
            status, headers, _ = call('GET', APP + '/ui/' + name)
            self.assertEqual(status, 200, name)
            self.assertIn(kind, headers.get('Content-Type', ''), name)
        status, _, _ = call('GET', APP + '/ui/..%2Fpython%2Fhguard_dataset.py')
        self.assertEqual(status, 404)

    def test_dataset_matches_the_csv_files(self):
        status, _, body = call('GET', API + '/dataset')
        self.assertEqual(status, 200, body)
        expected = oracle.row_counts()
        self.assertEqual(sum(expected.values()), 30938)
        by_file = {t['file']: t for t in body['tables']}
        self.assertEqual(set(by_file), set(expected))
        for name, count in expected.items():
            self.assertEqual(by_file[name]['rows'], count, name)
        self.assertEqual(body['rows'], 30938)

    def test_dataset_was_downloaded_and_checked(self):
        status, _, body = call('GET', API + '/dataset')
        self.assertEqual(status, 200, body)
        source = body['source']
        self.assertEqual(source['repository'], 'https://github.com/isc-chlangle/sc-developer-contest-setup')
        self.assertEqual(source['commit'], '90f15b90705043aab2cd79092db925acc3604a62')
        self.assertEqual((source['files'], source['filesMatchingSha256']), (18, 18))

    def test_weather_mock_answers_on_the_docker_host(self):
        status, _, body = call('GET', WEATHER_MOCK + '/mock/health', auth=False)
        self.assertEqual(status, 200, body)
        self.assertEqual(body['service'], 'weather-mock')
        self.assertIn('open-meteo-archive-2016-12-03-to-06.json', body['recordings'])
        status, _, body = call('GET', WEATHER_MOCK + '/v1/forecast?latitude=40.26407&longitude=-76.79541&hourly=relative_humidity_2m', auth=False)
        self.assertEqual(status, 200, body)
        self.assertEqual(len(body['hourly']['time']), 96)

    def test_audit_trail_api(self):
        status, _, body = call('GET', API + '/audit/fields')
        self.assertEqual(status, 200, body)
        watched = {(f['object'], f['field']) for f in body if f['enabled'] and f['available']}
        self.assertIn(('ProductInventory', 'storageZone'), watched)
        self.assertIn(('SupplyShipmentLine', 'receivingZone'), watched)
        status, _, body = call('GET', API + '/audit/changes?object=ProductInventory&field=storageZone&limit=500')
        self.assertEqual(status, 200, body)
        initial = [c for c in body['changes'] if c['channel'] == 'Setup']
        self.assertEqual(len(initial), 119, 'each lot in stock got its initial zone from the own dataset, recorded')
        status, _, body = call('PUT', API + '/audit/fields', {'object': 'Product', 'field': 'noSuchField'})
        self.assertEqual(status, 400, body)
        status, _, body = call('GET', API + '/audit/changes?limit=lots')
        self.assertEqual(status, 400, body)

    def test_sco_data_api_answers_with_the_documented_account(self):
        status, _, body = call('GET', SCO + '/scdata/v1/backend-version')
        self.assertEqual(status, 200, body)
        self.assertEqual(str(body).strip(), '1.7.3')

    def test_default_as_of_date(self):
        status, _, body = call('GET', API + '/as-of')
        self.assertEqual(status, 200, body)
        self.assertEqual(body['date'], '2026-12-11')
        self.assertEqual(body['shipWindowDays'], 21)

    def test_expiry_summary_matches_oracle(self):
        for as_of in ('2026-12-11', '2026-12-01', '2027-01-10'):
            status, _, body = call('GET', API + '/inventory/expiry?asOf=' + as_of)
            self.assertEqual(status, 200, body)
            lots, units = oracle.expiry(as_of)
            self.assertEqual(body['asOf'], as_of)
            for key in ('Expired', 'TooSoonToShip', 'OkToShip'):
                self.assertEqual(body['lots'][key], lots[key], f'{as_of} {key} lots')
                self.assertAlmostEqual(body['units'][key], units[key], places=3, msg=f'{as_of} {key} units')

    def test_bad_as_of_is_rejected(self):
        status, _, body = call('GET', API + '/inventory/expiry?asOf=2026-13-01')
        self.assertEqual(status, 400, body)
        status, _, body = call('PUT', API + '/as-of', {'value': 'yesterday'})
        self.assertEqual(status, 400, body)

    def test_embedded_python(self):
        status, _, body = call('GET', API + '/python?asOf=2026-12-11')
        self.assertEqual(status, 200, body)
        self.assertTrue(body['python'].startswith('3.'), body)
        lots, _ = oracle.expiry('2026-12-11')
        self.assertEqual(body['lotsInStock'], sum(lots.values()))
        self.assertEqual(body['lotsPastWindow'], lots['OkToShip'])

    def test_bi_portal_is_enabled(self):
        status, _, _ = call('GET', BASE + '/csp/sc/_DeepSee.UserPortal.Home.zen')
        self.assertEqual(status, 200)

    def test_custom_objects_in_the_sco_data_model(self):
        for name, path in (('HumidityReading', 'humidityreadings'), ('HumidityWindow', 'humiditywindows')):
            status, _, body = call('GET', SCO + '/scmodel/v1/objects/' + name)
            self.assertEqual(status, 200, body)
            self.assertEqual(body['className'], 'SC.Data.' + name)
            status, _, body = call('GET', f'{SCO}/scdata/v1/{path}?pageSize=1')
            self.assertEqual(status, 200, body)

    def test_kpi_definitions(self):
        status, _, body = call('GET', SCO + '/scbi/v1/kpi/definitions/HGuardDampWindowAhead')
        self.assertEqual(status, 200, body)
        self.assertTrue(body['issueKpi'])
        self.assertEqual(body['analysisService'], 'HGuard Humidity Analysis')
        self.assertLessEqual(len(body['description']), 128)
        status, _, body = call('GET', SCO + '/scbi/v1/kpi/definitions/HGuardDampHoursAhead')
        self.assertEqual(status, 200, body)


if __name__ == '__main__':
    unittest.main()
