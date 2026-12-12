"""Demo video of Sam's Monday morning, recorded from the running application with a headless browser.

    python3 .github/scripts/video.py OUTPUT_FOLDER

Waits until SCO has opened the damp-air issue and its analysis has reached the workflow step (so the
recording does not show minutes of waiting), then records the Humidity Guard page while it walks
through the story of the README's "Sam's Monday in 5 minutes": the question Sam starts with, the
forecast and where it comes from, the issue and what is at risk, the shift lead's decision, the lots
moving, the field history, and Sam moving a lot back once the damp air has passed. Short captions are
drawn on the page itself, so they are part of the recording. Writes OUTPUT_FOLDER/raw.webm (1280x720);
the workflow turns it into an H.264 mp4. Needs the Python package playwright with its Chromium browser.
"""
import base64
import json
import os
import shutil
import sys
import time
import urllib.request

from playwright.sync_api import sync_playwright

BASE = os.environ.get('BASE_URL', 'http://localhost:52773')
USER = os.environ.get('IRIS_USER', 'superuser')
PASSWORD = os.environ.get('IRIS_PASSWORD', 'SYS')
OUT = sys.argv[1] if len(sys.argv) > 1 else 'video'
SIZE = {'width': 1280, 'height': 720}

# Drawn on top of the page: a caption bar at the bottom and a frame around the part being talked about.
CAPTION_SCRIPT = """
window.__caption = (text) => {
  let bar = document.getElementById('__caption');
  if (!bar) {
    bar = document.createElement('div');
    bar.id = '__caption';
    bar.style.cssText = 'position:fixed;left:50%;bottom:24px;transform:translateX(-50%);width:max-content;max-width:88%;z-index:99999;' +
      'background:rgba(15,20,30,0.88);color:#fff;font:600 26px/1.35 Inter,system-ui,-apple-system,"Segoe UI",sans-serif;' +
      'padding:14px 22px;border-radius:10px;text-align:center;box-shadow:0 4px 18px rgba(0,0,0,0.35)';
    document.body.appendChild(bar);
  }
  bar.textContent = text;
  bar.style.display = text ? 'block' : 'none';
};
window.__mark = (selector) => {
  document.querySelectorAll('[data-video-mark]').forEach((el) => { el.style.outline = ''; el.removeAttribute('data-video-mark'); });
  const found = selector && document.querySelector(selector);
  // the closed sections below the chart: only the one being talked about is open
  const section = found && found.closest('details.card');
  document.querySelectorAll('details.card').forEach((d) => { d.open = d === section; });
  // a card's heading stands for the whole card
  const el = found && found.tagName === 'H2' ? (found.closest('section, details') || found) : found;
  if (el) {
    el.setAttribute('data-video-mark', '1');
    el.style.outline = '4px solid #f5a623';
    el.style.outlineOffset = '3px';
    // the cards of the first screen are shown with the top of the page, above the caption
    if (el.getBoundingClientRect().bottom + window.scrollY < window.innerHeight - 130) window.scrollTo({ top: 0, behavior: 'smooth' });
    else el.scrollIntoView({ behavior: 'smooth', block: 'start' });
  }
};
"""


def get(path):
    request = urllib.request.Request(BASE + path)
    request.add_header('Authorization', 'Basic ' + base64.b64encode(f'{USER}:{PASSWORD}'.encode()).decode())
    with urllib.request.urlopen(request, timeout=120) as response:
        return json.loads(response.read().decode('utf-8'))


def wait_until(probe, seconds, what):
    deadline = time.time() + seconds
    while time.time() < deadline:
        value = probe()
        if value:
            return value
        time.sleep(3)
    raise SystemExit('timed out waiting for: ' + what)


def issue_state():
    return get('/hguard/api/v1/humidity/').get('issue') or {}


def caption(page, text, seconds):
    page.evaluate('t => window.__caption(t)', text)
    page.wait_for_timeout(int(seconds * 1000))


def mark(page, selector, pause=1.2):
    page.evaluate('s => window.__mark(s)', selector)
    page.wait_for_timeout(int(pause * 1000))


def main():
    os.makedirs(OUT, exist_ok=True)
    raw = os.path.join(OUT, 'raw')
    shutil.rmtree(raw, ignore_errors=True)
    uid = wait_until(lambda: (lambda i: i.get('uid') if (i.get('latestAnalysis') or {}).get('status') == 'workflow' else None)(issue_state()),
                     420, 'the issue reaches the workflow step')
    print('issue in workflow:', uid, flush=True)
    started = time.time()
    with sync_playwright() as p:
        browser = p.chromium.launch()
        context = browser.new_context(viewport=SIZE, record_video_dir=raw, record_video_size=SIZE,
                                      http_credentials={'username': USER, 'password': PASSWORD})
        context.add_init_script(CAPTION_SCRIPT)
        page = context.new_page()
        page.goto(BASE + '/hguard/', wait_until='networkidle')
        page.wait_for_selector('#issue .options')
        page.wait_for_timeout(1500)

        caption(page, 'Recorded automatically in CI from the running application. No voice-over.', 5)
        caption(page, 'Sam runs the CrunchCo Distribution Center. December, a damp night ahead.', 4.5)
        caption(page, "Sam's question: will the damp air spoil any stock tonight, and what will the night shift do about it?", 6)

        mark(page, '#h-outlook')
        caption(page, 'Sunday 22:00: damp air is forecast from 01:00 to 11:00, 10 hours at or above 85 % relative humidity.', 6)
        mark(page, '#endpoint', 0.6)
        caption(page, 'The forecast comes over HTTP from the weather-mock container: recorded Open-Meteo data, outside IRIS.', 6)
        mark(page, '#h-chart')
        caption(page, 'Outdoors in black; the dock lanes D1 and D2 follow the damp air while the doors are open.', 6)

        mark(page, '#steps')
        caption(page, "SCO's own per-minute task opened the issue, and a business process worked out what is at risk.", 7)
        mark(page, '#h-risk')
        caption(page, 'Three lots in lane D1 will pass their limit of 60 %. Zones, limits and indoor humidity are our own example data.', 7)
        caption(page, 'Seven supplier deliveries are due to arrive at 04:00 (09:00 in the dataset, read as UTC). Two would wait in the damp goods-in lane.', 8)

        mark(page, '#h-issue')
        caption(page, 'Option A is recommended: racks A stay 9.7 points below the limit, and the climate room keeps its places for two lots that belong there.', 8)
        caption(page, 'Option B: the climate room. It is drier, but only one place would be left for these two lots.', 6)
        caption(page, 'Option C: open the dock doors less, 26 instead of 39 minutes an hour, and nothing has to move. But 7 trucks want them.', 7)
        caption(page, 'The night shift lead decides: option A.', 3)
        page.click('button.decide[data-option="A"]')
        caption(page, "The answer goes to SCO's workflow API; the business process moves the lots through SCO's Data API.", 4)
        page.locator('#issue', has_text='closed by SCO').wait_for(timeout=120000)
        mark(page, '#steps')
        caption(page, 'SCO closed the issue with the shift lead\'s note. Nothing is at risk any more.', 5)
        mark(page, '#h-risk')
        caption(page, 'The three lots are now in racks A.', 4)

        mark(page, '#h-audit')
        caption(page, 'The field history shows who moved each lot and delivery line, when, from where, and why.', 7)
        page.locator('#audit tr', has_text='Butter Sugar Cookies').first.locator('a.record').click()
        page.wait_for_timeout(2500)
        mark(page, '#h-audit', 0.5)
        caption(page, "One lot's history: its first place in D1, then the move to racks A with the SCO issue behind it.", 7)

        page.evaluate("window.scrollTo({top:0, behavior:'smooth'})")
        page.wait_for_timeout(1000)
        page.click('#replaybar button[data-local="30"]')
        page.wait_for_load_state('networkidle')
        page.wait_for_timeout(2500)
        mark(page, '#h-outlook')
        caption(page, 'Monday 06:00, Sam arrives: still damp outside, but nothing is at risk.', 6)
        page.click('#replaybar button[data-local="35"]')
        page.wait_for_load_state('networkidle')
        page.wait_for_timeout(2500)
        mark(page, '#h-outlook')
        caption(page, 'Monday 11:00: the damp air has passed (78 % and falling).', 5)
        page.wait_for_selector('button.moveback:not([disabled])')
        mark(page, '#moved')
        caption(page, 'But the page warns: on Tuesday from 04:00, lane D1 is modelled to pass the limit again, too briefly for an SCO issue.', 7)
        caption(page, 'So Sam moves back only the lot that is picked on Monday.', 4)
        page.locator('#moved li', has_text='Butter Sugar Cookies').locator('button.moveback').click()
        page.wait_for_load_state('networkidle')
        page.wait_for_timeout(3000)
        mark(page, '#h-audit')
        caption(page, "The lot's history now has the move back too, with the user and the reason.", 7)

        mark(page, '#h-feed')
        caption(page, "Sam also checks the weather feed: every poll is recorded, and the production's errors are summed up by pattern.", 6)
        page.evaluate('t => window.__caption(t)', 'A fault drill: the weather mock is told to fail, and three polls fail in a row.')
        page.click('#drill')
        page.wait_for_function("document.querySelector('#feedstatus').textContent.includes('is open')", timeout=180000)
        mark(page, '#h-feed', 0.5)
        caption(page, 'SCO now holds an issue: the weather feed is failing, humidity alerts may be stale. One row per error pattern.', 8)
        page.evaluate('t => window.__caption(t)', 'End of the drill: the weather mock answers again.')
        page.click('#enddrill')
        page.wait_for_function("document.querySelector('#feedstatus').textContent.includes('feed OK')", timeout=180000)
        caption(page, 'The next poll gets its data, and SCO closes the feed issue.', 5)

        page.evaluate("window.scrollTo({top:0, behavior:'smooth'})")
        page.wait_for_timeout(1500)
        page.evaluate('() => window.__mark(null)')
        caption(page, 'Humidity Guard: SCO opens the issue, works out what is at risk, asks the shift lead, moves the lots and closes the issue.', 6)
        page.evaluate('() => window.__caption("")')
        page.wait_for_timeout(800)
        video = page.video
        context.close()
        browser.close()
        shutil.move(video.path(), os.path.join(OUT, 'raw.webm'))
    shutil.rmtree(raw, ignore_errors=True)
    print('recorded %.0f s of story' % (time.time() - started), flush=True)


if __name__ == '__main__':
    main()
