"""Offline tests of the error patterns of the feed health (python/hguard_feed.py). No IRIS needed."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'python'))
import hguard_feed as feed  # noqa: E402

DRILL = ('ERROR #5001: Open-Meteo answered HTTP 503 at http://weather-mock:8080/v1/archive?latitude=40.264070&longitude=-76.795410'
         '&start_date=2016-12-03&end_date=2016-12-06&timezone=GMT: {"error": true, "reason": "Fault drill"}')


class ErrorPatternTest(unittest.TestCase):

    def test_varying_parts_are_replaced(self):
        self.assertEqual(feed.error_pattern(DRILL),
                         'ERROR #5001: Open-Meteo answered HTTP 503 at http://weather-mock:#/v1/archive?...: {"...": true, "...": "..."}')
        self.assertEqual(feed.error_pattern('No ProductInventory with uid 111f92ef-a269-4ef6-8e60-475015b0d418'),
                         'No ProductInventory with uid <uid>')
        self.assertEqual(feed.error_pattern("Cannot open 'x.csv' after 3 attempts"), "Cannot open '...' after # attempts")

    def test_codes_tell_types_apart(self):
        self.assertNotEqual(feed.error_pattern(DRILL), feed.error_pattern(DRILL.replace('HTTP 503', 'HTTP 404')))
        self.assertNotEqual(feed.error_pattern('ERROR #5001: x'), feed.error_pattern('ERROR #6059: x'))

    def test_group_counts_by_host_and_pattern(self):
        rows = [{'host': 'HGuard Open-Meteo Mock', 'text': DRILL, 'time': '2026-12-07 10:00:00'},
                {'host': 'HGuard Open-Meteo Mock', 'text': DRILL.replace('40.264070', '40.3'), 'time': '2026-12-07 10:01:00'},
                {'host': 'HGuard Weather Router', 'text': DRILL, 'time': '2026-12-07 10:01:00'},
                {'host': 'HGuard NWS Mock', 'text': 'ERROR #6059: Unable to open TCP/IP socket to server weather-mock:8080', 'time': '2026-12-07 10:02:00'}]
        groups = feed.group(rows)
        self.assertEqual([(g['host'], g['count']) for g in groups],
                         [('HGuard Open-Meteo Mock', 2), ('HGuard NWS Mock', 1), ('HGuard Weather Router', 1)])
        self.assertEqual((groups[0]['first'], groups[0]['last']), ('2026-12-07 10:00:00', '2026-12-07 10:01:00'))
        self.assertIn('40.3', groups[0]['example'], 'the example is the latest text')

    def test_streak(self):
        self.assertEqual(feed.streak([{'ok': False}, {'ok': False}, {'ok': True}, {'ok': False}]), 2)
        self.assertEqual(feed.streak([{'ok': True}]), 0)
        self.assertEqual(feed.streak([]), 0)


if __name__ == '__main__':
    unittest.main()
