"""HTTP helpers for the tests that talk to the running application through the web server.

Settings: BASE_URL (default http://localhost:52773), IRIS_USER (superuser), IRIS_PASSWORD (SYS).
"""
import base64
import json
import os
import time
import urllib.error
import urllib.request

BASE = os.environ.get('BASE_URL', 'http://localhost:52773').rstrip('/')
# The weather mock's port on the Docker host (docker-compose.yml WEATHER_PORT, 127.0.0.1 only).
WEATHER_MOCK = os.environ.get('WEATHER_MOCK_URL', 'http://localhost:' + os.environ.get('WEATHER_PORT', '8773')).rstrip('/')
USER = os.environ.get('IRIS_USER', 'superuser')
PASSWORD = os.environ.get('IRIS_PASSWORD', 'SYS')
APP = BASE + '/hguard'
API = APP + '/api/v1'
SCO = BASE + '/api/SC'


def call(method, url, body=None, auth=True, password=None, visitor=None):
    """Return (status, headers, parsed JSON or text). visitor is a browser's id, as the page sends it."""
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(url, data=data, method=method)
    if data is not None:
        request.add_header('Content-Type', 'application/json')
    if visitor:
        request.add_header('X-Humidity-Guard-Visitor', visitor)
    if auth:
        token = base64.b64encode(f'{USER}:{password or PASSWORD}'.encode()).decode()
        request.add_header('Authorization', 'Basic ' + token)
    try:
        with urllib.request.urlopen(request, timeout=180) as response:
            status, headers, raw = response.status, response.headers, response.read()
    except urllib.error.HTTPError as error:
        status, headers, raw = error.code, error.headers, error.read()
    text = raw.decode('utf-8', 'replace')
    try:
        return status, headers, json.loads(text)
    except ValueError:
        return status, headers, text


def wait_for(probe, seconds, what, every=5):
    """Call probe() until it returns something truthy; fail with `what` after `seconds`."""
    deadline = time.time() + seconds
    last = None
    while time.time() < deadline:
        last = probe()
        if last:
            return last
        time.sleep(every)
    raise AssertionError(f'timed out after {seconds} s waiting for: {what}')


def kpi_value(name):
    status, _, body = call('GET', f'{SCO}/scbi/v1/kpi/values/{name}')
    assert status == 200, (status, body)
    return body['values'][0]['value']
