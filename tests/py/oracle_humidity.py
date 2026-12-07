"""Expected humidity results computed from the raw files, independently of the application.

Nothing here imports python/hguard_*.py. It re-derives, from the recorded night
(docker/weather-mock/recordings), the directly written zone and product tables (data/own) and the
contest data (downloaded by data/contest/contest_dataset.py), what the README promises: the damp
window of the replay night, the lot positions, which lots are at risk and how many days they have left,
which supplier deliveries are due in the damp window, which of them are late or at risk, and the order
in which the climate room takes them. The indoor estimate here leaves out the small deterministic
variations the application adds to the model, so zone peaks are compared with a tolerance, and the
sets of lots and lines at risk exactly.
"""
import csv
import datetime as dt
import json
import os
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
STORM = os.path.join(ROOT, 'docker', 'weather-mock', 'recordings', 'open-meteo-archive-2016-12-03-to-06.json')
sys.path.insert(0, os.path.join(ROOT, 'data', 'contest'))
import contest_dataset  # noqa: E402

AS_OF = dt.date(2026, 12, 11)
DAMP = 85
SITE = 'LOC-WARE-001'
UTC = dt.timezone.utc


def _csv(*parts):
    """Rows of data/own/... files, or of a contest file when the path is ('contest', name)."""
    path = contest_dataset.csv_path(parts[1]) if parts[0] == 'contest' else os.path.join(ROOT, *parts)
    with open(path, encoding='utf-8-sig', newline='') as f:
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
    rows = _csv('contest', 'productInventory.csv')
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
    inventory = _csv('contest', 'productInventory.csv')
    qty = {r['id']: float(r['Quantity'] or 0) for r in inventory}
    parts = {r['id']: r['ProductId'] for r in inventory}
    return sorted(uid for uid, z in zones.items() if z and qty[uid] > 0 and peaks.get(z, 0) >= limits[parts[uid]])


def utc_text(t):
    return t.strftime('%Y-%m-%dT%H:%M:%SZ')


# --- links to the other two problems: expiry and supplier deliveries ------------------------------

def window_date(as_of=AS_OF):
    """The local (EST) date of the first hour of the replay night's damp window."""
    window = damp_window(storm_hours(as_of), replay_start(as_of))
    return (window[0] - dt.timedelta(hours=5)).date()


def expiry_on(expiration_text, day, ship_window=21):
    """(days left, status) of a lot on a day, by the contest's rule in calendar days."""
    left = (dt.date.fromisoformat(expiration_text[:10]) - day).days
    return left, ('Expired' if left <= 0 else ('TooSoonToShip' if left <= ship_window else 'OkToShip'))


def lots_at_risk_expiry(as_of=AS_OF):
    """{lot uid: (days left, status)} of the lots at risk, counted on the date of the damp window."""
    day = window_date(as_of)
    inventory = {r['id']: r for r in _csv('contest', 'productInventory.csv')}
    return {uid: expiry_on(inventory[uid]['ExpirationDate'], day) for uid in lots_at_risk(as_of)}


def goods_in_zone():
    return next(z['zoneId'] for z in _csv('data', 'own', 'zones.csv') if z['goodsIn'] == '1')


def modelled_rh(zone_id, t, rh):
    """Modelled RH of a zone in the hour starting at t (UTC) for an outdoor RH, without the variations."""
    z = next(z for z in _csv('data', 'own', 'zones.csv') if z['zoneId'] == zone_id)
    base, draft = float(z['baselineRelativeHumidity']), float(z['draftFactor'])
    value = base + draft * door_share(t) * (rh - base)
    return min(value, base + 5) if z['climateControlled'] == '1' else value


def _utc(text):
    """A dataset time, read as UTC the way SCO's Data API gives it ('2026-12-14 09:00:00' -> 09:00Z)."""
    return dt.datetime.fromisoformat(text[:19]).replace(tzinfo=UTC)


def deliveries_due(as_of=AS_OF, now=None):
    """Lines of the supply shipments not yet delivered to the DC whose ETA falls in the rest of the
    damp window: [{shipment, line, supplier, product, quantity, eta, hoursLate}]."""
    hours = storm_hours(as_of)
    now = now or replay_start(as_of)
    window = damp_window(hours, now)
    begin, end = max(window[0], now), window[1]
    suppliers = {r['ID']: r['Name'] for r in _csv('contest', 'suppliers.csv')}
    shipments = {r['ID']: r for r in _csv('contest', 'supplyShipments.csv')
                 if r['DestinationId'] == SITE and not r['DeliveryDate'] and begin <= _utc(r['ETA']) < end}
    out = []
    for line in _csv('contest', 'supplyShipmentLines.csv'):
        s = shipments.get(line['ShipmentId'])
        if not s:
            continue
        committed = s['CommittedDeliveryDate'] or s['RequestedDeliveryDate']
        late = max(0, int((_utc(s['ETA']) - _utc(committed)).total_seconds() // 3600)) if committed else 0
        out.append({'shipment': s['ID'], 'line': line['ID'], 'supplier': suppliers.get(s['SupplierId'], ''),
                    'product': line['ProductId'], 'quantity': float(line['Quantity']), 'eta': _utc(s['ETA']), 'hoursLate': late})
    return sorted(out, key=lambda x: (x['eta'], x['shipment'], x['line']))


def deliveries_at_risk(as_of=AS_OF, now=None):
    """Line uids due in the damp window whose product's limit is reached in the goods-in zone in the
    hour the delivery is due."""
    rh_at = dict(storm_hours(as_of))
    limits = {p['productId']: float(p['criticalRelativeHumidity']) for p in _csv('data', 'own', 'product_humidity.csv')}
    zone = goods_in_zone()
    return sorted(d['line'] for d in deliveries_due(as_of, now)
                  if modelled_rh(zone, d['eta'], rh_at[d['eta']]) >= limits[d['product']])


def protection_order(as_of=AS_OF):
    """The uids the climate room takes, in order: goods that can still ship first, then the earliest
    risk, the more sensitive product, the more units."""
    hours = storm_hours(as_of)
    start = replay_start(as_of)
    window = damp_window(hours, start)
    peaks = zone_peaks(hours, window)
    products = {p['productId']: p for p in _csv('data', 'own', 'product_humidity.csv')}
    inventory = {r['id']: r for r in _csv('contest', 'productInventory.csv')}
    zones = lot_zones(as_of)
    rank = {'High': 0, 'Medium': 1, 'Low': 2}
    items = []
    for uid, (left, status) in lots_at_risk_expiry(as_of).items():
        if status == 'Expired':
            continue
        part = inventory[uid]['ProductId']
        limit = float(products[part]['criticalRelativeHumidity'])
        reach = next(t for t, rh in hours if window[0] <= t < window[1] and modelled_rh(zones[uid], t, rh) >= limit)
        items.append(((1 if status == 'TooSoonToShip' else 0), reach, rank[products[part]['humiditySensitivity']],
                      -float(inventory[uid]['Quantity']), uid))
    at_risk = set(deliveries_at_risk(as_of))
    for d in deliveries_due(as_of):
        if d['line'] in at_risk:
            items.append((0, d['eta'], rank[products[d['product']]['humiditySensitivity']], -d['quantity'], d['line']))
    return [i[-1] for i in sorted(items)]
