"""Weather mock: a stand-in for the Open-Meteo and US National Weather Service APIs.

It answers at the paths the real services use, with responses recorded from them (see
recordings/README.md), so Humidity Guard gets its weather from outside IRIS, over HTTP, and sees the
same numbers on every run:

    GET /v1/forecast?latitude=..&longitude=..&hourly=..   Open-Meteo forecast API (api.open-meteo.com)
    GET /v1/archive?latitude=..&longitude=..&start_date=..&end_date=..&hourly=..
                                                          Open-Meteo historical weather API
                                                          (archive-api.open-meteo.com)
    GET /points/{lat},{lon}                               NWS point metadata (api.weather.gov)
    GET /gridpoints/{office}/{x},{y}                      NWS gridpoint forecast

Requests are checked the way a client of the real service would need them to be right: the location
must be the CrunchCo Distribution Center (the only place recorded), the hourly variables and dates must
be in the recording, and the NWS calls must carry a User-Agent header. A mismatch gets an error in the
service's own style instead of a silent answer.

Control endpoints of the mock itself (not part of either API):

    GET  /mock/health      status, recordings, request counts, active faults
    GET  /mock/requests    the last 100 requests to the two APIs (time, method, path, status, user agent)
    POST /mock/faults      {"service":"open-meteo"|"nws"|"all","status":503,"count":3}: the next `count`
                           requests to that service fail with that status (a fault drill); {"clear":true}
                           ends it
    GET  /mock/faults      the faults still pending

Standard library only. Listens on port 8080 (PORT), serves the files in ./recordings (RECORDINGS).
"""
import collections
import datetime as dt
import json
import os
import re
import signal
import sys
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
RECORDINGS = os.environ.get('RECORDINGS', os.path.join(HERE, 'recordings'))
PORT = int(os.environ.get('PORT', '8080'))
ACCESS_LOG = True

# The only place recorded: the CrunchCo Distribution Center, Harrisburg PA (SCO location LOC-WARE-001).
SITE_LAT, SITE_LON = 40.26407, -76.79541
SITE_TOLERANCE = 0.05

FORECAST_FILE = 'open-meteo-forecast-2026-12-01T10Z.json'
ARCHIVE_FILE = 'open-meteo-archive-2016-12-03-to-06.json'
POINTS_FILE = 'nws-points-2026-12-07T12Z.json'
GRIDPOINTS = {('CTP', '109', '38'): 'nws-gridpoint-CTP-109-38-2026-12-01T10Z.json'}

OPEN_METEO_JSON = 'application/json; charset=utf-8'
GEO_JSON = 'application/geo+json'
PROBLEM_JSON = 'application/problem+json'

_lock = threading.RLock()
_counts = collections.Counter()
_recent = collections.deque(maxlen=100)
_faults = {}  # service -> {"status": int, "count": int}


def load(name):
    with open(os.path.join(RECORDINGS, name), 'rb') as f:
        return f.read()


def recorded_hourly(name):
    """The hourly variables and the first and last day of a recorded Open-Meteo answer."""
    doc = json.loads(load(name).decode('utf-8'))
    times = doc['hourly']['time']
    return set(doc['hourly']) - {'time'}, times[0][:10], times[-1][:10]


def near_site(lat, lon, tolerance=SITE_TOLERANCE):
    return abs(lat - SITE_LAT) <= tolerance and abs(lon - SITE_LON) <= tolerance


def take_fault(service):
    """The HTTP status of a pending fault for this service (and count it down), or None."""
    with _lock:
        for key in (service, 'all'):
            fault = _faults.get(key)
            if fault and fault['count'] > 0:
                fault['count'] -= 1
                if fault['count'] == 0:
                    del _faults[key]
                return fault['status']
    return None


class Handler(BaseHTTPRequestHandler):
    server_version = 'weather-mock/1.0'
    protocol_version = 'HTTP/1.1'

    # --- plumbing -------------------------------------------------------------------------

    def log_message(self, fmt, *args):  # the access log line is written in send()
        pass

    def send(self, status, body, content_type, recording=None):
        data = body if isinstance(body, bytes) else json.dumps(body).encode('utf-8')
        self.send_response(status)
        self.send_header('Content-Type', content_type)
        self.send_header('Content-Length', str(len(data)))
        self.send_header('Cache-Control', 'no-store')
        if recording:
            self.send_header('X-Recorded-Response', recording)
        self.end_headers()
        if self.command != 'HEAD':
            self.wfile.write(data)
        if self.path.startswith('/mock/'):
            return  # the mock's own endpoints (health checks every few seconds) stay out of the logs
        entry = {'time': dt.datetime.now(dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'), 'method': self.command,
                 'path': self.path, 'status': status, 'userAgent': self.headers.get('User-Agent', '')}
        with _lock:
            _recent.append(entry)
        if ACCESS_LOG:
            print(f"{entry['time']} {self.client_address[0]} {self.command} {self.path} {status} "
                  f"\"{entry['userAgent']}\"", flush=True)

    def open_meteo_error(self, status, reason):
        self.send(status, {'error': True, 'reason': reason}, OPEN_METEO_JSON)

    def nws_problem(self, status, title, detail):
        self.send(status, {'type': 'https://api.weather.gov/problems/' + title.replace(' ', ''),
                           'title': title, 'status': status, 'detail': detail}, PROBLEM_JSON)

    def read_json(self):
        length = int(self.headers.get('Content-Length') or 0)
        raw = self.rfile.read(length) if length else b''
        return json.loads(raw.decode('utf-8')) if raw else {}

    # --- routing --------------------------------------------------------------------------

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        query = urllib.parse.parse_qs(url.query, keep_blank_values=True)
        path = url.path.rstrip('/') or '/'
        with _lock:
            _counts[path if path.startswith('/mock') else re.sub(r'^/(points|gridpoints)/.*', r'/\1', path)] += 1
        if path == '/v1/forecast':
            return self.open_meteo(query, FORECAST_FILE, archive=False)
        if path == '/v1/archive':
            return self.open_meteo(query, ARCHIVE_FILE, archive=True)
        if path.startswith('/points/'):
            return self.nws_points(path[len('/points/'):])
        if path.startswith('/gridpoints/'):
            return self.nws_gridpoint(path[len('/gridpoints/'):])
        if path == '/mock/health':
            return self.health()
        if path == '/mock/requests':
            with _lock:
                recent = list(_recent)
            return self.send(200, recent, OPEN_METEO_JSON)
        if path == '/mock/faults':
            with _lock:
                faults = dict(_faults)
            return self.send(200, faults, OPEN_METEO_JSON)
        return self.send(404, {'error': True, 'reason': 'No such path in the weather mock: ' + url.path}, OPEN_METEO_JSON)

    def do_HEAD(self):
        self.do_GET()

    def do_POST(self):
        if urllib.parse.urlsplit(self.path).path.rstrip('/') != '/mock/faults':
            return self.send(404, {'error': True, 'reason': 'POST only goes to /mock/faults'}, OPEN_METEO_JSON)
        try:
            body = self.read_json()
        except ValueError:
            return self.send(400, {'error': True, 'reason': 'Send JSON'}, OPEN_METEO_JSON)
        if body.get('clear'):
            with _lock:
                _faults.clear()
            return self.send(200, {}, OPEN_METEO_JSON)
        service = body.get('service', 'all')
        status, count = body.get('status', 503), body.get('count', 1)
        valid = (service in ('open-meteo', 'nws', 'all') and isinstance(status, int) and 400 <= status <= 599
                 and isinstance(count, int) and 1 <= count <= 1000)
        if not valid:
            return self.send(400, {'error': True, 'reason': 'Send {"service":"open-meteo|nws|all","status":400..599,"count":1..1000}'},
                             OPEN_METEO_JSON)
        with _lock:
            _faults[service] = {'status': status, 'count': count}
            faults = dict(_faults)
        return self.send(200, faults, OPEN_METEO_JSON)

    # --- Open-Meteo -----------------------------------------------------------------------

    def open_meteo(self, query, recording, archive):
        fault = take_fault('open-meteo')
        if fault:
            return self.open_meteo_error(fault, 'Fault drill: the weather mock was asked to fail this request')
        try:
            lat, lon = float(query['latitude'][0]), float(query['longitude'][0])
        except (KeyError, IndexError, ValueError):
            return self.open_meteo_error(400, 'Parameter latitude and longitude must be numbers')
        if not near_site(lat, lon):
            return self.open_meteo_error(404, f'No recording for {lat}, {lon}: the weather mock only has the CrunchCo '
                                              f'Distribution Center ({SITE_LAT}, {SITE_LON})')
        variables, first_day, last_day = recorded_hourly(recording)
        asked = [v for v in ','.join(query.get('hourly', [])).split(',') if v]
        missing = [v for v in asked if v not in variables]
        if missing:
            return self.open_meteo_error(400, 'Hourly variable not in the recording: ' + ', '.join(missing))
        zone = (query.get('timezone') or ['GMT'])[0]
        if zone.upper() not in ('GMT', 'UTC'):
            return self.open_meteo_error(400, 'The recording is in GMT; ask with timezone=GMT')
        if archive:
            start, end = (query.get('start_date') or [''])[0], (query.get('end_date') or [''])[0]
            if not re.fullmatch(r'\d{4}-\d{2}-\d{2}', start) or not re.fullmatch(r'\d{4}-\d{2}-\d{2}', end):
                return self.open_meteo_error(400, 'Parameter start_date and end_date are required (YYYY-MM-DD)')
            if start < first_day or end > last_day or start > end:
                return self.open_meteo_error(404, f'No recording for {start} to {end}: the archive recording covers '
                                                  f'{first_day} to {last_day}')
        return self.send(200, load(recording), OPEN_METEO_JSON, recording)

    # --- US National Weather Service ------------------------------------------------------

    def nws_allowed(self):
        fault = take_fault('nws')
        if fault:
            self.nws_problem(fault, 'Service Unavailable', 'Fault drill: the weather mock was asked to fail this request')
            return False
        if not self.headers.get('User-Agent'):
            self.nws_problem(403, 'Forbidden', 'A User-Agent header is required (the real api.weather.gov asks for one)')
            return False
        return True

    def nws_points(self, rest):
        if not self.nws_allowed():
            return None
        match = re.fullmatch(r'(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)', urllib.parse.unquote(rest))
        if not match:
            return self.nws_problem(400, 'Invalid Parameter', 'Use /points/{latitude},{longitude}')
        if not near_site(float(match.group(1)), float(match.group(2)), 0.01):
            return self.nws_problem(404, 'Not Found', 'The weather mock only has the point of the CrunchCo Distribution Center')
        return self.send(200, load(POINTS_FILE), GEO_JSON, POINTS_FILE)

    def nws_gridpoint(self, rest):
        if not self.nws_allowed():
            return None
        match = re.fullmatch(r'([A-Z]{3})/(\d+),(\d+)', urllib.parse.unquote(rest))
        recording = GRIDPOINTS.get(match.groups()) if match else None
        if not recording:
            return self.nws_problem(404, 'Not Found', 'The weather mock only has the gridpoint CTP/109,38')
        return self.send(200, load(recording), GEO_JSON, recording)

    # --- the mock itself ------------------------------------------------------------------

    def health(self):
        files = sorted(f for f in os.listdir(RECORDINGS) if f.endswith('.json'))
        with _lock:
            body = {'status': 'ok', 'service': 'weather-mock', 'recordings': files, 'requests': dict(_counts),
                    'faults': dict(_faults)}
        return self.send(200, body, OPEN_METEO_JSON)


def main():
    for name in [FORECAST_FILE, ARCHIVE_FILE, POINTS_FILE] + list(GRIDPOINTS.values()):
        load(name)  # fail at start, not at the first request, when a recording is missing
    server = ThreadingHTTPServer(('0.0.0.0', PORT), Handler)
    server.daemon_threads = True
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    print(f'weather-mock listening on port {PORT}, recordings in {RECORDINGS}', flush=True)
    try:
        server.serve_forever()
    except (KeyboardInterrupt, SystemExit):
        pass
    finally:
        server.server_close()


if __name__ == '__main__':
    main()
