"""Expected humidity results computed from the raw files, independently of the application.

Nothing here imports python/hguard_*.py. It re-derives, from the recorded night (data/weather), the
directly written zone and product tables (data/own) and the contest lots (data/contest), what the README
promises: the damp window of the replay night, the lot positions, and which lots are at risk. The
indoor estimate here leaves out the small deterministic variations the application adds to the
model, so zone peaks are compared with a tolerance, and the set of lots at risk exactly.
"""
import csv
import datetime as dt
import json
import os

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
STORM = os.path.join(ROOT, 'data', 'weather', 'open-meteo-archive-2016-12-03-to-06.json')
AS_OF = dt.date(2026, 12, 11)
DAMP = 85


def _csv(*parts):
    with open(os.path.join(ROOT, *parts), encoding='utf-8-sig', newline='') as f:
        return list(csv.DictReader(f))


def replay_sunday(as_of=AS_OF):
    return as_of + dt.timedelta(days=(6 - as_of.weekday()) % 7)


def storm_hours(as_of=AS_OF):
    """[(UTC datetime, rh)] of the recorded night, moved by whole weeks to the replay Sunday."""
    with open(STORM, encoding='utf-8') as f:
        doc = json.load(f)
    shift = replay_sunday(as_of) - dt.date(2016, 12, 4)
    assert shift.days % 7 == 0
    out = []
    for text, rh in zip(doc['hourly']['time'], doc['hourly']['relative_humidity_2m']):
        t = dt.datetime.fromisoformat(text).replace(tzinfo=dt.timezone.utc) + shift
        out.append((t, rh))
    return out


def replay_start(as_of=AS_OF):
    """Sunday 22:00 EST of the replay night, in UTC."""
    sunday = replay_sunday(as_of)
    return dt.datetime(sunday.year, sunday.month, sunday.day, 22, tzinfo=dt.timezone.utc) + dt.timedelta(hours=5)


def damp_window(hours, now):
    """The first run of 6+ consecutive hours at or above 85 percent that ends after now: (start, end, n, peak)."""
    runs, start, peak, prev = [], None, 0, None
    for t, rh in hours:
        wet = rh is not None and rh >= DAMP
        if wet and start is not None and prev is not None and t - prev == dt.timedelta(hours=1):
            peak = max(peak, rh)
        elif wet:
            if start is not None:
                runs.append((start, prev + dt.timedelta(hours=1), peak))
            start, peak = t, rh
        elif start is not None:
            runs.append((start, prev + dt.timedelta(hours=1), peak))
            start = None
        prev = t
    if start is not None:
        runs.append((start, prev + dt.timedelta(hours=1), peak))
    for s, e, p in runs:
        n = int((e - s).total_seconds() // 3600)
        if n >= 6 and e > now:
            return s, e, n, p
    return None


def level(hours, now):
    w = damp_window(hours, now)
    if w and w[0] <= now + dt.timedelta(hours=3):
        return 'High'
    if any(rh is not None and rh >= DAMP and now <= t < now + dt.timedelta(hours=24) for t, rh in hours):
        return 'Watch'
    return 'Normal'


def lot_zones(as_of=AS_OF):
    """{lot uid: zone} by the rules written in data/own (README and generator docstring)."""
    rows = _csv('data', 'contest', 'productInventory.csv')
    staged = {}
    for r in sorted(rows, key=lambda r: (r['ExpirationDate'], r['id'])):
        left = (dt.date.fromisoformat(r['ExpirationDate'][:10]) - as_of).days
        if float(r['Quantity'] or 0) > 0 and left >= 22 and r['ProductId'] not in staged:
            staged[r['ProductId']] = r['id']
    zones = {}
    for r in rows:
        part, qty = r['ProductId'], float(r['Quantity'] or 0)
        if qty <= 0:
            zones[r['id']] = ''
        elif staged.get(part) == r['id']:
            zones[r['id']] = 'D1' if part in ('PART001', 'PART002', 'PART003', 'PART004', 'PART005', 'PART006') else 'D2'
        elif part in ('PART002', 'PART007', 'PART008', 'PART015'):
            zones[r['id']] = 'C'
        elif int(part[4:]) <= 9:
            zones[r['id']] = 'A'
        else:
            zones[r['id']] = 'B'
    return zones


def door_share(t):
    """Shift pattern without the small variations (weekday / weekend share of the hour)."""
    local = t - dt.timedelta(hours=5)
    weekend = local.weekday() >= 5
    for a, b, wd, we in ((0, 4, .25, .15), (4, 9, .65, .30), (9, 16, .45, .25), (16, 20, .35, .20), (20, 24, .30, .20)):
        if a <= local.hour < b:
            return we if weekend else wd
    return 0


def zone_peaks(hours, window):
    """{zone: modelled peak RH during the window} without the variations."""
    zones = {z['zoneId']: z for z in _csv('data', 'own', 'zones.csv')}
    peaks = {}
    for t, rh in hours:
        if not (window[0] <= t < window[1]) or rh is None:
            continue
        for zid, z in zones.items():
            base, draft = float(z['baselineRelativeHumidity']), float(z['draftFactor'])
            value = base + draft * door_share(t) * (rh - base)
            if z['climateControlled'] == '1':
                value = min(value, base + 5)
            peaks[zid] = max(peaks.get(zid, 0), value)
    return peaks


def lots_at_risk(as_of=AS_OF):
    """Lot uids at risk on the replay night with the original positions."""
    hours = storm_hours(as_of)
    window = damp_window(hours, replay_start(as_of))
    peaks = zone_peaks(hours, window)
    limits = {p['productId']: float(p['criticalRelativeHumidity']) for p in _csv('data', 'own', 'product_humidity.csv')}
    zones = lot_zones(as_of)
    qty = {r['id']: float(r['Quantity'] or 0) for r in _csv('data', 'contest', 'productInventory.csv')}
    parts = {r['id']: r['ProductId'] for r in _csv('data', 'contest', 'productInventory.csv')}
    return sorted(uid for uid, z in zones.items() if z and qty[uid] > 0 and peaks.get(z, 0) >= limits[parts[uid]])


def utc_text(t):
    return t.strftime('%Y-%m-%dT%H:%M:%SZ')
