"""Several visitors at once (docs/REFERENCE.md): each browser plays the night in a warehouse of its own, and SCO runs the
issues side by side. Needs the setting VISITORS=3; without it there is nothing to test here.

    VISITORS=3 docker compose up -d --wait
    python3 -m unittest discover -s tests/py -p test_visitors.py -v

1. Two visitors arrive at the same moment: two copies of the warehouse, two SCO issues, two questions to a shift lead.
2. One answers and goes on with the clock; the other one still sees Sunday, 22:00 and the open question.
3. Nobody can answer for somebody else, and the original (no browser id) stays as it was.
4. Three visitors play round after round at the same time. SCO must not close an issue by mistake, and nobody may meet
   the traces of another one.
5. A fourth visitor finds no free place and shares the original, with a friendly sentence on the page.
"""
import concurrent.futures
import time
import unittest

import oracle_humidity as oracle
from client import API, SCO, call, wait_for

H = API + '/humidity'
KPI = 'HGuardDampWindowAhead'
START = '2026-12-14T03:00:00Z'
MONDAY_06 = '2026-12-14T11:00:00Z'
MONDAY_11 = '2026-12-14T16:00:00Z'
# a browser's id, as web/app.js makes it: 32 hexadecimal digits
ANNA, BEN, CARLA, DAVID = (f'{n:032x}' for n in (0xa11a, 0xbe11, 0xca21a, 0xda71d))


class Visitor:
    """A browser: every request carries its id."""

    def __init__(self, id):
        self.id = id

    def call(self, method, path, body=None):
        return call(method, API + path, body, visitor=self.id)

    def state(self):
        status, _, s = self.call('GET', '/humidity/')
        assert status == 200, (status, s)
        return s

    def replay(self, body):
        status, _, s = self.call('POST', '/humidity/replay', body)
        assert status == 200, (status, s)
        return s

    def question(self, seconds=60):
        """Wait until SCO asks about this visitor's damp window; return the issue."""
        def asked():
            s = self.state()
            issue, window = s['issue'], s['window']
            assert issue.get('status') != 'closed' or issue['impactedObjectId'] != window.get('uid'), ('closed by mistake', issue)
            open_question = (issue.get('latestAnalysis') or {}).get('status') == 'workflow' and (issue.get('task') or {}).get('id')
            return issue if issue.get('impactedObjectId') == window.get('uid') and open_question else None
        return wait_for(asked, seconds, 'SCO asks ' + self.id[-5:], every=0.5)

    def answer(self, issue, option):
        status, _, body = self.call('POST', f"/humidity/issues/{issue['uid']}/decision", {'option': option})
        assert status == 200, (status, body)
        wait_for(lambda: self.state()['issue'].get('status') == 'closed', 60, 'SCO closes the issue of ' + self.id[-5:], every=0.5)
        return self.state()

    def changes(self, **query):
        status, _, body = self.call('GET', '/audit/changes?' + '&'.join(f'{k}={v}' for k, v in query.items()))
        assert status == 200, (status, body)
        return body['changes']


def at_once(*work):
    with concurrent.futures.ThreadPoolExecutor(len(work)) as pool:
        return [f.result() for f in [pool.submit(w) for w in work]]


class VisitorsTest(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        status, _, health = call('GET', API + '/health')
        assert status == 200, health
        if not health['visitors']['limit']:
            raise unittest.SkipTest('everybody shares one warehouse here (VISITORS is not set)')
        assert health['visitors']['limit'] == 3, health['visitors']

    def at_the_start(self, s):
        self.assertEqual((s['clock']['now'], s['outlook']['level'], s['window']['status']), (START, 'High', 'Ahead'))
        self.assertEqual(len(s['assessment']['lots']), len(oracle.lots_at_risk()))
        self.assertEqual(s['assessment']['atStake'], {'value': oracle.at_stake(), 'currency': 'USD'})
        self.assertEqual([o['optionNumber'] for o in s['assessment']['options']], ['A', 'B', 'C'])
        self.assertEqual(s['movedForDamp'], [])

    def test_1_two_visitors_do_not_meet(self):
        racks = oracle.racks_instead()[0]
        status, _, before = call('GET', H + '/')
        self.assertEqual((status, before['site']['copy'], before['site']['shared']), (200, 0, 0), 'without a browser id: the original')
        anna, ben = Visitor(ANNA), Visitor(BEN)

        # 1. two browsers open the page at the same moment
        started = time.time()
        first, second = at_once(anna.state, ben.state)
        copies = {first['site']['copy'], second['site']['copy']}
        self.assertEqual(len(copies - {0}), 2, 'two copies of the warehouse')
        self.assertEqual(first['site']['name'], before['site']['name'])
        for s in (first, second):
            self.at_the_start(s)
        a, b = at_once(anna.question, ben.question)
        print(f'TIME from opening the page to the question, two at once: {time.time() - started:.1f} s')
        self.assertNotEqual(a['uid'], b['uid'])
        for i in (a, b):
            status, _, issue = call('GET', f"{SCO}/scdata/v1/issues/{i['uid']}")
            self.assertEqual((status, issue['triggerType'], issue['triggerObjectId'], issue['processName']),
                             (200, 'KPI', KPI, 'HGuard Humidity Analysis'), "raised by SCO's own KPI")
        self.assertEqual(anna.changes(hideSetup=1), [])

        # 2. Anna decides and goes on; for Ben nothing has happened
        s = anna.answer(a, 'A')
        self.assertEqual(s['assessment']['lots'], [])
        s = anna.replay({'to': MONDAY_06})
        self.assertEqual((s['clock']['now'], len(s['movedForDamp'])), (MONDAY_06, len(oracle.lots_at_risk())))
        s = ben.state()
        self.at_the_start(s)
        self.assertEqual((s['issue']['uid'], s['issue'].get('resolutionType')), (b['uid'], None), 'his question is still open')
        self.assertEqual(ben.changes(hideSetup=1), [])
        self.assertEqual({c['to'] for c in anna.changes(hideSetup=1)}, {racks})
        # her lots are records of SCO; the original's and Ben's have not moved
        for lot in oracle.lots_at_risk():
            places = []
            for uid in (lot, f"{lot}.{first['site']['copy']}", f"{lot}.{second['site']['copy']}"):
                status, _, record = call('GET', f'{SCO}/scdata/v1/productinventories/{uid}')
                self.assertEqual(status, 200, record)
                places.append(record['storageZone'])
            self.assertEqual(places, ['D1', racks, 'D1'], lot)

        # 3. nobody answers for somebody else
        status, _, body = anna.call('POST', f"/humidity/issues/{b['uid']}/decision", {'option': 'C'})
        self.assertEqual(status, 404, body)
        status, _, body = call('POST', f"{H}/issues/{b['uid']}/decision", {'option': 'C'})
        self.assertEqual(status, 404, body)
        # Ben does not answer: at Monday 11:00 SCO closes his issue by itself, at once
        started = time.time()
        ben.replay({'to': MONDAY_11})
        wait_for(lambda: ben.state()['issue']['status'] == 'closed', 70, 'SCO closes the unanswered issue', every=0.5)
        print(f'TIME from Monday 11:00 to the issue closed by itself: {time.time() - started:.1f} s')
        self.assertEqual(ben.state()['issue']['resolutionType'], 'noLongerValid')
        self.assertEqual(anna.state()['clock']['now'], MONDAY_06)
        status, _, after = call('GET', H + '/')
        self.assertEqual((after['clock']['now'], after['window']['uid'], after['movedForDamp']), (before['clock']['now'], before['window']['uid'], []),
                         'the original is as it was')

    def test_2_three_play_at_the_same_time(self):
        places = {'A': oracle.racks_instead()[0], 'B': 'C'}

        def play(id, options):
            visitor, waits = Visitor(id), []
            visitor.state()
            for option in options:
                started = time.time()
                s = visitor.replay({'reset': True})
                self.at_the_start(s)
                issue = visitor.question()
                waits.append(time.time() - started)
                s = visitor.answer(issue, option)
                self.assertEqual((s['issue']['uid'], s['issue']['resolutionType'], s['issue']['note']['decision']), (issue['uid'], 'bpl', option))
                if option in places:
                    self.assertEqual({m['to'] for m in s['movedForDamp']}, {places[option]})
                else:
                    self.assertEqual(s['movedForDamp'], [])
                s = visitor.replay({'hours': 8})
                self.assertEqual(s['clock']['now'], MONDAY_06)
            return waits

        waits = at_once(lambda: play(ANNA, 'ABCABA'), lambda: play(BEN, 'BACBAB'), lambda: play(CARLA, 'CABACB'))
        slowest = max(w for one in waits for w in one)
        print('TIME from Start again to the question, three at once: ' + ', '.join(f'{w:.1f}' for one in waits for w in one) + ' s')
        self.assertLess(slowest, 30, 'nobody waits for the full minute and a 30 second timer')

        # a fourth visitor comes while all three are here: the original, shared, and the page says so
        david = Visitor(DAVID)
        s = david.state()
        self.assertEqual((s['site']['copy'], s['site']['shared']), (0, 1))
        status, _, health = call('GET', API + '/health')
        self.assertEqual((health['visitors'], health['dataset']['rows']), ({'limit': 3, 'copies': 3}, 30938), 'the copies are not counted as data')
        status, _, body = call('GET', API + '/inventory/expiry')
        self.assertEqual(sum(body['lots'].values()), 119)


if __name__ == '__main__':
    unittest.main()
