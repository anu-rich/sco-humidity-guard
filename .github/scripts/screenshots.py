"""Screenshots of the running application for the README (docs/), taken with a headless browser.

    python3 .github/scripts/screenshots.py OUTPUT_FOLDER

Waits until SCO has opened the damp-air issue and its analysis has reached the workflow step, then
captures the Humidity Guard page, the IRIS BI dashboard, the Workflow inbox and the production, makes
the shift lead's decision on the page and captures the result. Needs the Python package playwright
with its Chromium browser.
"""
import base64
import json
import os
import sys
import time
import urllib.request

from playwright.sync_api import sync_playwright

BASE = os.environ.get('BASE_URL', 'http://localhost:52773')
USER = os.environ.get('IRIS_USER', 'superuser')
PASSWORD = os.environ.get('IRIS_PASSWORD', 'SYS')
OUT = sys.argv[1] if len(sys.argv) > 1 else 'docs'


def get(path):
    request = urllib.request.Request(BASE + path)
    request.add_header('Authorization', 'Basic ' + base64.b64encode(f'{USER}:{PASSWORD}'.encode()).decode())
    with urllib.request.urlopen(request, timeout=120) as response:
        return json.loads(response.read().decode('utf-8'))


def wait_for_workflow(seconds=300):
    deadline = time.time() + seconds
    while time.time() < deadline:
        state = get('/hguard/api/v1/humidity/')
        issue = state.get('issue') or {}
        if (issue.get('latestAnalysis') or {}).get('status') == 'workflow':
            return issue['uid']
        time.sleep(5)
    raise SystemExit('the issue did not reach the workflow step in time')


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


def shot(page, url, name, wait_ms):
    page.goto(url, wait_until='networkidle')
    if portal_login_if_asked(page):
        page.goto(url, wait_until='networkidle')
    page.wait_for_timeout(wait_ms)
    page.screenshot(path=os.path.join(OUT, name), full_page=True)
    print('saved', name)


def main():
    os.makedirs(OUT, exist_ok=True)
    uid = wait_for_workflow()
    print('issue in workflow:', uid)
    with sync_playwright() as p:
        browser = p.chromium.launch()
        context = browser.new_context(viewport={'width': 1360, 'height': 900}, http_credentials={'username': USER, 'password': PASSWORD})
        page = context.new_page()
        shot(page, BASE + '/hguard/', '1-page-issue-open.png', 4000)
        shot(page, BASE + '/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Humidity%20Guard/Humidity.dashboard', '2-iris-bi-dashboard.png', 12000)
        shot(page, BASE + '/csp/sc/EnsPortal.WFWorklist.zen', '3-workflow-inbox.png', 5000)
        shot(page, BASE + '/csp/sc/EnsPortal.ProductionConfig.zen', '4-sco-production.png', 6000)
        page.goto(BASE + '/hguard/', wait_until='networkidle')
        page.wait_for_timeout(3000)
        page.click('button.decide[data-option="A"]')
        deadline = time.time() + 90
        while time.time() < deadline:
            issue = get('/hguard/api/v1/humidity/').get('issue') or {}
            if issue.get('status') == 'closed':
                break
            time.sleep(3)
        page.reload(wait_until='networkidle')
        page.wait_for_timeout(4000)
        page.screenshot(path=os.path.join(OUT, '5-page-after-decision.png'), full_page=True)
        print('saved 5-page-after-decision.png')
        browser.close()


if __name__ == '__main__':
    main()
