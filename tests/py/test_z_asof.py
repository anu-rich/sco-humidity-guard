"""Changes the as-of setting through the API and puts it back. Runs last (it also moves the replay
night, which is the weekend after the as-of date)."""
import unittest

import oracle
from client import API, call


class ChangeAsOfTest(unittest.TestCase):

    def setUp(self):
        status, _, body = call('GET', API + '/as-of')
        self.assertEqual(status, 200, body)
        self.original = body['setting']

    def tearDown(self):
        call('PUT', API + '/as-of', {'value': self.original})

    def test_cube_and_replay_follow_the_as_of_date(self):
        status, _, body = call('PUT', API + '/as-of', {'value': '2026-12-20'})
        self.assertEqual(status, 200, body)
        self.assertEqual(body['date'], '2026-12-20')
        self.assertIn('HGuardLotExpiry', body['rebuiltCubes'])
        lots, _ = oracle.expiry('2026-12-20')
        status, _, body = call('GET', API + '/inventory/expiry')
        self.assertEqual(body['lots']['TooSoonToShip'], lots['TooSoonToShip'])
        status, _, body = call('GET', API + '/humidity/')
        self.assertEqual(status, 200, body)
        self.assertEqual(body['clock']['replay']['start'], '2026-12-21T03:00:00Z', 'the replay night is the weekend after the as-of date')
        status, _, body = call('PUT', API + '/as-of', {'value': self.original})
        self.assertEqual(status, 200, body)
        status, _, body = call('GET', API + '/humidity/')
        self.assertEqual(body['clock']['replay']['start'], '2026-12-14T03:00:00Z')


if __name__ == '__main__':
    unittest.main()
