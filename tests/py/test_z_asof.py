"""Changes the as-of setting through the API and puts it back. Runs last (it also moves the replay
night, which is the weekend after the as-of date)."""
import unittest

import oracle
import oracle_humidity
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
        # on that night no truck arrives: the climate room has a place for every lot at risk, and nobody else needs it
        status, _, body = call('POST', API + '/humidity/replay', {'reset': True})
        self.assertEqual(status, 200, body)
        assessment = body['assessment']
        self.assertEqual((assessment['windowDate'], assessment['deliveriesDue']), ('2026-12-21', 0))
        climate, racks, cover = assessment['options']
        free = oracle_humidity.climate_room_free()
        self.assertEqual((climate['optionNumber'], climate['zone'], climate['recommended'], climate['places'], climate['free']), ('A', 'C', 1, 3, free))
        self.assertEqual(climate['why'], 'Better: the driest place, and no other lot needs it in these hours.')
        self.assertEqual((racks['optionNumber'], racks['zone'], racks['recommended'], cover['action']), ('B', 'A', 0, 'cover'))
        status, _, body = call('PUT', API + '/as-of', {'value': self.original})
        self.assertEqual(status, 200, body)
        # back to this weekend, at the start of the story: the racks are right
        status, _, body = call('POST', API + '/humidity/replay', {'reset': True})
        self.assertEqual(status, 200, body)
        self.assertEqual(body['clock']['replay']['start'], '2026-12-14T03:00:00Z')
        self.assertEqual((body['clock']['now'], body['assessment']['options'][0]['zone']), ('2026-12-14T03:00:00Z', oracle_humidity.racks_instead()[0]))


if __name__ == '__main__':
    unittest.main()
