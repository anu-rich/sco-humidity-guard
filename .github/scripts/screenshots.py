"""Plays the README's story on the running application with a headless browser, checks each step on the
page, and takes the pictures for docs/.

    python3 .github/scripts/screenshots.py OUTPUT_FOLDER
    python3 .github/scripts/screenshots.py OUTPUT_FOLDER visitors     with the setting VISITORS: two people at once

The steps are those of "Sam's Monday in 5 minutes" in README.md and of its long version, docs/TOUR.md: the warning, what
is at risk, option A and SCO closing the issue, Monday 06:00, the field history of a lot, Monday 11:00 and a lot
moving back, Start again, the issue that nobody answers, option B, and the fault drill; and, while two pictures
of the Management Portal are taken, the replay clock an hour back and forward again. How long SCO takes is printed.
The IRIS BI dashboard is read before the decision, after it, and after the clock has moved: it must follow at once.
In each state the page is also opened 390 pixels wide, like a phone, with every section open: nothing may stick out.
The expected figures are the README's; the tests in tests/py recompute them from the raw files. Pictures of
the page show its first screen only (1280 x 866). Needs the Python package playwright with its Chromium
browser, and the Inter typeface for the same look on every runner.
"""
import base64
import os
import sys
import time

from playwright.sync_api import sync_playwright

BASE = os.environ.get('BASE_URL', 'http://localhost:52773')
USER = os.environ.get('IRIS_USER', 'superuser')
PASSWORD = os.environ.get('IRIS_PASSWORD', 'SYS')
OUT = sys.argv[1] if len(sys.argv) > 1 else 'docs'
DOCS = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'docs')
failures = []


def check(name, got, wanted):
    """Compare a text of the page with what the README says; wanted may be a part of it."""
    got = got.replace('\xa0', ' ') if isinstance(got, str) else got
    ok = wanted in got if isinstance(wanted, str) else got == wanted
    print(('PASS ' if ok else 'FAIL ') + name + ('' if ok else f': expected {wanted!r}, the page shows {got!r}'), flush=True)
    if not ok:
        failures.append(name)


def path_of(name):
    return os.path.join(OUT, name)


def portal_login_if_asked(page):
    """Fill the Management Portal login form when the page shows one."""
    password = page.locator('input[type="password"]')
    if not password.count():
        return False
    user = page.locator('input[type="text"], input:not([type])').first
    user.fill(USER)
    password.first.fill(PASSWORD)
    password.first.press('Enter')
    page.wait_for_load_state('networkidle')
    page.wait_for_timeout(2000)
    return True


def portal_picture(page, path, name, wait_ms):
    """Open a page of the Management Portal and, with a name, take its picture."""
    page.goto(BASE + path, wait_until='networkidle')
    if portal_login_if_asked(page):
        page.goto(BASE + path, wait_until='networkidle')
    page.wait_for_timeout(wait_ms)
    if name:
        page.screenshot(path=path_of(name), full_page=True)
        print('saved', name, flush=True)


def picture(page, name):
    page.mouse.move(5, 5)
    page.wait_for_timeout(600)
    page.screenshot(path=path_of(name))
    print('saved', name, flush=True)


def timed(page, what, selector, text, seconds):
    """Wait until an element of the page shows a text; print and return how long it took."""
    started = time.time()
    page.locator(selector, has_text=text).first.wait_for(timeout=seconds * 1000)
    took = time.time() - started
    print('TIME %s: %.0f s' % (what, took), flush=True)
    return took


def clock_button(page, selector):
    with page.expect_response(lambda r: '/humidity/replay' in r.url and r.request.method == 'POST'):
        page.click('#replaybar ' + selector)
    page.wait_for_timeout(700)


def steps(page):
    return [li.get_attribute('class') or '' for li in page.locator('#steps li').all()]


def story(page):
    page.goto(BASE + '/hguard/', wait_until='networkidle')
    timed(page, 'the issue is open and SCO asks the shift lead', '#issue button', 'choose A', 300)

    print('-- Sunday 22:00', flush=True)
    check('the clock', page.inner_text('#clock'), 'Sunday 13 December, 22:00')
    check('the warning', page.inner_text('#level'), 'High')
    check('the damp hours', page.inner_text('#windowtext'), 'Damp air from Monday 01:00 to 11:00.')
    check('the peak', page.inner_text('#windowfacts'), 'peaks at 100 %: 10 hours at or above 85 %')
    check('what is at risk', page.inner_text('#risk'), '3 lots and 2 deliveries')
    check('what it cost', page.inner_text('#stake'), 'USD 19,751.50 at cost')
    rows = [' '.join(r.inner_text().split()) for r in page.locator('#risks tr').all()]
    check('the list, one line each', rows, [
        'Lots in dock staging D1 Units Shelf life on Monday', 'Butter Sugar Cookies (12 ct) 2,960 28 days',
        'Gingerbread House Kit 210 26 days', 'Gingerbread Cookies (10 ct) 93 21 days, cannot ship',
        'Arriving Monday 04:00 Units Supplier', 'Gingerbread House Kit 304 Harvest Hollow Nut Co.',
        'Gingerbread Cookies (10 ct) 130 Golden Oven Bakery'])
    check('why', page.inner_text('#riskwhy'), 'From Monday 04:00, with the dock doors open, D1 is modelled to pass their limit of 60 % and reach 66.3 %.')
    check('the trucks', page.inner_text('#windowtrucks'), '7 supplier deliveries are due to arrive on Monday at 04:00, 3 of them later than promised. '
          'The dataset says 09:00 without a time zone, and SCO reads it as UTC. Read as local time, no delivery would be at risk.')
    check('what is example data', page.inner_text('#riskwhy'), 'Storage zones, limits and indoor humidity are our own example data.')
    check('the options', [' '.join(o.inner_text().split()) for o in page.locator('.option p').all()], [
        'A. Move 3 lots and 2 deliveries to racks A recommended Peaks at 50.3 %, takes 5 of 20 free places. Better: 9.7 points below the limit, '
        'and the climate room keeps its 6 free places for 2 more lots arriving then. Against it: 9.1 points damper than the climate room.',
        'B. Move them to climate room C Peaks at 41.2 %, takes 5 of 6 free places. Against it: only 1 place is left for 2 more lots '
        'that arrive then and are kept there. 3 expired lots block places there.',
        'C. Cover them in place, open the doors less With the dock doors open at most 26 instead of 39 minutes an hour from 04:00 to 09:00, nothing has '
        'to move: by our example model, D1 then peaks at 59.3 %. Against it: 7 trucks want the doors then.'])
    check('their buttons', [b.inner_text() for b in page.locator('button.decide').all()], ['Shift lead: choose A', 'Choose B', 'Choose C'])
    check('what speaks against moving all of it', page.inner_text('#early'), 'Both deliveries are early (promised for 17 and 18 Dec): after the damp air they need no place.')
    check('the strip: SCO asks', steps(page), ['done', 'done', 'now', '', ''])
    chart = page.locator('#chart').bounding_box()
    page.mouse.move(chart['x'] + chart['width'] * 0.6, chart['y'] + 60)
    check('the chart answers the pointer', page.inner_text('#chart .tip'), 'dock staging D1')
    picture(page, 'page-issue-open.png')


def phone(page, when):
    """The page 390 pixels wide, like a phone, once as it opens and once with every section open."""
    small = page.context.new_page()
    small.set_viewport_size({'width': 390, 'height': 844})
    small.goto(BASE + '/hguard/', wait_until='networkidle')
    small.wait_for_timeout(700)
    os.makedirs(path_of('phone'), exist_ok=True)
    small.screenshot(path=path_of(os.path.join('phone', when.replace(' ', '-').replace(':', '') + '.png')), full_page=True)
    small.evaluate("document.querySelectorAll('details').forEach((d) => { d.open = true; })")
    small.wait_for_timeout(300)
    check('390 px wide, ' + when + ': nothing sticks out', small.evaluate('document.documentElement.scrollWidth <= document.documentElement.clientWidth'), True)
    small.screenshot(path=path_of(os.path.join('phone', when.replace(' ', '-').replace(':', '') + '-all-open.png')), full_page=True)
    small.close()


def dashboard(page, when, wanted, name=None):
    """The table Damp windows of the IRIS BI dashboard, as the portal shows it now."""
    portal = page.context.new_page()
    portal.set_viewport_size({'width': 1360, 'height': 900})
    portal_picture(portal, '/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Humidity%20Guard/Humidity.dashboard', name, 12000)
    text = ' '.join(portal.inner_text('body').split())
    check('the dashboard, ' + when, text[text.find('Damp windows ('):][:160], wanted)
    portal.close()


def hour_back(page, seconds):
    """An hour back the damp air is more than 3 hours away. The issue must survive SCO's next checks, because SCO
    raises an issue only once per record. In two parts, with other work in between: next() runs each."""
    print('-- one hour back for %d s, and forward again' % seconds, flush=True)
    started = time.time()
    page.click('#replaybar summary')
    clock_button(page, '[data-hours="-1"]')
    check('the clock', page.inner_text('#clock'), 'Sunday 13 December, 21:00')
    check('the warning', page.inner_text('#level'), 'Watch')
    yield
    page.wait_for_timeout(max(0, seconds - (time.time() - started)) * 1000)
    page.reload(wait_until='networkidle')
    page.click('#replaybar summary')
    clock_button(page, '[data-hours="1"]')
    page.click('#replaybar summary')
    check('the clock', page.inner_text('#clock'), 'Sunday 13 December, 22:00')
    check('SCO still asks the shift lead', steps(page), ['done', 'done', 'now', '', ''])
    yield


def decision(page):
    page.wait_for_selector('button.decide[data-option="A"]')
    print('-- the shift lead chooses A', flush=True)
    page.click('button.decide[data-option="A"]')
    took = timed(page, 'from the click to the closed issue', '#issue', 'closed by SCO', 60)
    check('in about ten seconds', took < 15, True)
    check('the outcome', page.inner_text('#issue'), 'Moved 3 of 3 lots to zone A; 2 of 2 delivery lines to be received in zone A.')
    check('nothing at risk', page.inner_text('#risk'), 'Nothing')
    check('the strip: all done', steps(page), ['done'] * 5)
    picture(page, 'page-after-decision.png')
    phone(page, 'after the decision')
    dashboard(page, 'after the decision, the damp air still ahead', 'Ahead 1 10.00 100.0')

    print('-- Monday 06:00, the field history', flush=True)
    clock_button(page, '[data-local="30"]')
    check('Sam arrives', page.inner_text('#clock'), 'Monday 14 December, 06:00')
    check('still damp outside', page.inner_text('#windowtext'), 'Damp air until Monday 11:00.')
    check('nothing at risk', page.inner_text('#risk'), 'Nothing')
    page.click('#fieldhistory > summary')
    check('five changes', page.locator('#audit tr').count(), 5)
    page.click('#audit a.record:has-text("Butter Sugar Cookies")')
    page.locator('#auditfilter', has_text='Showing').wait_for()
    page.wait_for_timeout(700)
    first = ' '.join(page.locator('#audit tr').first.inner_text().split())
    check('from where, to where', first, 'D1 A')
    check('why', first, 'zone D1 modelled to reach 66.3 %, Butter Sugar Cookies (12 ct) limit 60 %')

    print('-- Monday 11:00, a lot moves back', flush=True)
    clock_button(page, '[data-local="35"]')
    check('the damp air has passed', page.inner_text('#windowtext'), 'No damp window ahead.')
    check('three lots can go back', page.locator('#moved button.moveback').count(), 3)
    check('what speaks against it', page.inner_text('#moved'), 'The air is dry again, until Tuesday 04:00. Then D1 is modelled to pass the limit of 60 % once more (62.2 %). '
          'SCO will open no issue for it: only 4 damp hours in a row, and it takes 6. Move back only what is picked before that:')
    check('one of them cannot ship', page.locator('#moved li', has_text='cannot ship').inner_text(), 'Gingerbread Cookies (10 ct)')
    phone(page, 'Monday 11:00')
    dashboard(page, 'Monday 11:00', 'Passed 1 10.00 100.0')
    page.click('#moved li:has-text("Butter Sugar Cookies") button')
    page.wait_for_function("document.querySelectorAll('#moved button.moveback').length === 2")
    page.wait_for_function("document.querySelectorAll('#audit tr').length === 3")
    check('the history has the way back', ' '.join(page.locator('#audit tr').first.inner_text().split()), 'A D1')


def nobody_answers(page):
    print('-- Start again, nobody answers', flush=True)
    started = time.time()
    page.click('#replaybar [data-reset="1"]')
    page.locator('#issue .wait').wait_for(timeout=15000)
    check('the page says that SCO is at work', page.inner_text('#issue'), 'SCO ')
    timed(page, 'the next question', '#issue button', 'choose A', 180)
    took = time.time() - started
    print('TIME from Start again to the next question: %.1f s' % took, flush=True)
    check('within seconds', took < 15, True)
    started = time.time()
    clock_button(page, '[data-local="35"]')
    timed(page, 'the issue closed by itself', '#issue', 'Closed by itself.', 180)
    took = time.time() - started
    print('TIME from Monday 11:00 to the issue closed by itself: %.1f s' % took, flush=True)
    check('within seconds', took < 15, True)
    phone(page, 'nobody answered')
    check('the strip: no lot moved', steps(page), ['done', 'done', 'done', 'skip', 'done'])


def the_climate_room(page):
    print('-- Start again, the shift lead chooses B', flush=True)
    clock_button(page, '[data-reset="1"]')
    timed(page, 'from Start again to the next question', '#issue button', 'choose A', 180)
    page.click('button.decide[data-option="B"]')
    timed(page, 'from the click on B to the closed issue', '#issue', 'closed by SCO', 60)
    check('the outcome', page.inner_text('#issue'), 'Moved 3 of 3 lots to zone C; 2 of 2 delivery lines to be received in zone C.')
    check('nothing at risk', page.inner_text('#risk'), 'Nothing')
    check('where the lots are', ' '.join(page.locator('#risks tr').first.inner_text().split()), 'Now in climate room C')
    check('the strip: all done', steps(page), ['done'] * 5)


def fault_drill(page):
    print('-- the fault drill', flush=True)
    page.click('#weather > summary')
    page.click('#drill')
    took = timed(page, 'the fault drill', '#feedstatus', 'is open', 120)
    check('about half a minute', took < 60, True)
    check('the errors are summed up by pattern', page.inner_text('#feederrors'), 'HTTP 503')
    phone(page, 'the fault drill')
    page.click('#enddrill')
    timed(page, 'the end of the drill', '#feedstatus', 'feed OK', 60)


def two_visitors(browser):
    """Two people open the page at the same time, as in the online demo (setting VISITORS, docs/REFERENCE.md). Each has a
    warehouse of their own: whatever one presses, the other one's page stays as it is."""
    pages = []
    for name in ('Anna', 'Ben'):
        page = browser.new_context(viewport={'width': 1280, 'height': 866}, http_credentials={'username': USER, 'password': PASSWORD}).new_page()
        page.on('pageerror', lambda e, name=name: check('no script error on the page of ' + name, str(e), None))
        pages.append(page)
    anna, ben = pages
    print('-- two visitors open the page at the same time', flush=True)
    started = time.time()
    for page in pages:
        page.goto(BASE + '/hguard/', wait_until='commit')
    for page in pages:
        timed(page, 'the question', '#issue button', 'choose A', 120)
        check('the clock', page.inner_text('#clock'), 'Sunday 13 December, 22:00')
        check('what is at risk', page.inner_text('#risk'), '3 lots and 2 deliveries')
        check('nobody else is mentioned', page.locator('#shared').is_hidden(), True)
    print('TIME from opening the page to the question, two at once: %.1f s' % (time.time() - started), flush=True)

    print('-- Anna decides and goes on, Ben reads', flush=True)
    ben.click('#fieldhistory > summary')
    anna.click('button.decide[data-option="A"]')
    timed(anna, 'from the click to the closed issue', '#issue', 'closed by SCO', 60)
    clock_button(anna, '[data-local="30"]')
    ben.wait_for_timeout(12000)  # his page has asked for news in the meantime
    check('Ben: still Sunday', ben.inner_text('#clock'), 'Sunday 13 December, 22:00')
    check('Ben: SCO still asks him', steps(ben), ['done', 'done', 'now', '', ''])
    check('Ben: his goods are still at risk', ben.inner_text('#risk'), '3 lots and 2 deliveries')
    check('Ben: nothing in his field history', ben.inner_text('#audit'), 'No change recorded since the setup.')
    ben.screenshot(path=path_of('visitor-ben.png'))

    print('-- Ben starts again, Anna reads', flush=True)
    started = time.time()
    clock_button(ben, '[data-reset="1"]')
    timed(ben, 'the next question', '#issue button', 'choose A', 120)
    print('TIME from Start again to the next question: %.1f s' % (time.time() - started), flush=True)
    anna.wait_for_timeout(11000)
    check('Anna: still Monday morning', anna.inner_text('#clock'), 'Monday 14 December, 06:00')
    check('Anna: nothing at risk', anna.inner_text('#risk'), 'Nothing')
    anna.click('#fieldhistory > summary')
    check('Anna: five changes', anna.locator('#audit tr').count(), 5)
    anna.screenshot(path=path_of('visitor-anna.png'))

    print('-- both press at the same moment', flush=True)
    anna.click('#replaybar [data-reset="1"]')
    ben.click('button.decide[data-option="B"]')
    timed(anna, "Anna's next question", '#issue button', 'choose A', 120)
    timed(ben, "Ben's closed issue", '#issue', 'closed by SCO', 60)
    check('Ben: the climate room', ben.inner_text('#issue'), 'Moved 3 of 3 lots to zone C; 2 of 2 delivery lines to be received in zone C.')
    check('Anna: her goods are at risk again', anna.inner_text('#risk'), '3 lots and 2 deliveries')


# The cover for the listing: the name, the one sentence, and the first screen of the page.
COVER = """<!doctype html><meta charset="utf-8"><style>
body { margin: 0; width: 1280px; height: 640px; overflow: hidden; position: relative; color: #fff; font-family: Inter, sans-serif;
  background: linear-gradient(125deg, #0a2f5c, #0b5cad); }
.words { position: absolute; left: 56px; top: 92px; width: 400px; }
.words img { width: 92px; height: 92px; }
h1 { margin: 18px 0 14px; font-size: 48px; line-height: 1.1; letter-spacing: -0.5px; }
p { margin: 0; font-size: 23px; line-height: 1.42; }
.page { position: absolute; left: 490px; top: 84px; width: 752px; border-radius: 12px; box-shadow: 0 18px 50px rgba(0, 0, 0, 0.45); }
</style><div class="words"><img src="data:image/svg+xml;base64,LOGO"><h1>Humidity Guard</h1>
<p>Three lots and two deliveries worth USD 19,751.50 stand in the way of damp air. Supply Chain Orchestrator opens the issue, finds
what is at risk, asks the shift lead, and closes the issue when the lots have moved.</p></div><img class="page" src="data:image/png;base64,PAGE">"""


def cover(browser):
    with open(os.path.join(DOCS, 'logo.svg'), encoding='utf-8') as f:
        logo = f.read().replace('#0b5cad', '#tmp').replace('#fff', '#0b5cad').replace('#tmp', '#fff')
    with open(path_of('page-issue-open.png'), 'rb') as f:
        shot = base64.b64encode(f.read()).decode()
    page = browser.new_page(viewport={'width': 1280, 'height': 640})
    page.set_content(COVER.replace('LOGO', base64.b64encode(logo.encode()).decode()).replace('PAGE', shot), wait_until='load')
    page.screenshot(path=path_of('cover.png'))
    print('saved cover.png', flush=True)


def main():
    os.makedirs(OUT, exist_ok=True)
    problems = []
    with sync_playwright() as p:
        browser = p.chromium.launch()
        if 'visitors' in sys.argv[2:]:
            two_visitors(browser)
            browser.close()
            print(f'{len(failures)} failed: {failures}' if failures else 'neither visitor has noticed the other')
            sys.exit(1 if failures else 0)
        context = browser.new_context(viewport={'width': 1280, 'height': 866}, http_credentials={'username': USER, 'password': PASSWORD})
        page = context.new_page()
        page.on('pageerror', lambda e: problems.append(str(e)))
        story(page)
        phone(page, 'Sunday 22:00')
        dashboard(page, 'Sunday 22:00', 'Ahead 1 10.00 100.0', 'iris-bi-dashboard.png')
        portal = context.new_page()
        portal.set_viewport_size({'width': 1360, 'height': 900})
        hour = hour_back(page, 75)
        next(hour)
        portal_picture(portal, '/csp/sc/EnsPortal.WFWorklist.zen', 'workflow-worklist.png', 5000)
        portal_picture(portal, '/csp/sc/EnsPortal.ProductionConfig.zen', 'sco-production.png', 6000)
        portal.close()
        next(hour)
        decision(page)
        nobody_answers(page)
        the_climate_room(page)
        fault_drill(page)
        cover(browser)
        browser.close()
    check('no script error on the page', problems, [])
    print(f'{len(failures)} failed: {failures}' if failures else 'the page shows what the README says')
    sys.exit(1 if failures else 0)


if __name__ == '__main__':
    main()
