"""The weather feed health on the running application: a fault drill on the weather mock makes the
polls fail; the production's errors are summed up by pattern, SCO gets an issue after three polls in
a row without the first source, and the issue closes when the feed answers again. Runs after the
humidity life cycle (the file name sorts it there), in replay mode."""
import unittest

from client import API, SCO, call


class FeedHealthTest(unittest.TestCase):

    def test_fault_drill_opens_and_closes_an_sco_issue(self):
        status, _, s = call('GET', API + '/feed')
        self.assertEqual(status, 200, s)
        self.assertEqual(s['polls']['streak'], 0, 'the feed answers before the drill')
        status, _, s = call('POST', API + '/feed/drill', {'polls': 3})
        try:
            self.assertEqual(status, 200, s)
            self.assertGreaterEqual(s['polls']['streak'], 3)
            uid = s['openIssue']
            self.assertTrue(uid.startswith('HGUARD-FEED-'), s)
            status, _, issue = call('GET', f'{SCO}/scdata/v1/issues/{uid}')
            self.assertEqual((status, issue.get('status'), issue.get('triggerType'), issue.get('impactedObjectId')),
                             (200, 'open', 'externalEvent', 'LOC-WARE-001'), issue)
            mock_errors = [e for e in s['errors'] if e['host'] == 'HGuard Open-Meteo Mock']
            self.assertTrue(mock_errors, s['errors'])
            self.assertGreaterEqual(mock_errors[0]['count'], 3, 'the three failures share one pattern')
            self.assertIn('HTTP 503', mock_errors[0]['pattern'])
            self.assertIn('/v1/archive?...', mock_errors[0]['pattern'])
            self.assertEqual(s['problems'], [])
            hosts = {h['host']: h for h in s['hosts']}
            self.assertIn('HGuard Open-Meteo Mock', hosts, s['hosts'])
            self.assertGreaterEqual(hosts['HGuard Open-Meteo Mock']['errors'], 3, hosts)
            self.assertGreater(hosts['HGuard Open-Meteo Mock']['calls'], 3, hosts)
        finally:
            status, _, end = call('POST', API + '/feed/drill/end', {})
        self.assertEqual(status, 200, end)
        self.assertEqual(end['polls']['streak'], 0)
        self.assertEqual(end['openIssue'], '')
        status, _, issue = call('GET', f'{SCO}/scdata/v1/issues/{uid}')
        self.assertEqual(issue.get('status'), 'closed', issue)

    def test_bad_requests(self):
        status, _, _ = call('GET', API + '/feed?hours=week')
        self.assertEqual(status, 400)
        status, _, _ = call('POST', API + '/feed/drill', {'polls': 50})
        self.assertEqual(status, 400)


if __name__ == '__main__':
    unittest.main()
