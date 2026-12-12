"""Indoor humidity in the warehouse zones, modelled from the outdoor air and the dock door activity.

This is a deliberately simple illustration, not a building-physics model: it ignores temperature,
condensation and air flow between zones. It says one thing only: a zone near the dock doors follows
the outdoor humidity while the doors stand open, a rack zone far from the doors barely moves, and a
climate room with a dehumidifier stays near its set point.

    indoor RH = baseline + draft factor x door-open share x (outdoor RH - baseline) + small variation

  * baseline:        the zone's normal relative humidity with the doors shut (zones.csv)
  * draft factor:    how much of the outdoor air reaches the zone when the doors are open (zones.csv)
  * door-open share: the share of the hour the dock doors stand open, from the shift pattern below
                     plus a small deterministic variation
  * small variation: a deterministic variation of at most +/- 0.8 points, so the series is not
                     perfectly smooth but is the same on every run

Lot exposure: a lot is at risk when the modelled humidity in its zone, during the damp window,
reaches the product's critical relative humidity (product_humidity.csv).

Door measure: the same rule read backwards. It says how long the dock doors may stand open so that nothing
would have to move at all.

Standard library only, no IRIS import; IRIS calls it through Embedded Python (HGuard.Humidity.Py).
"""
import datetime as dt
import hashlib
import math

import hguard_weather as weather

SEED = 2026
# US Eastern Standard Time. The distribution center is in Harrisburg, Pennsylvania; the replayed night
# and the as-of week are in December, when no daylight saving time applies.
TZ_OFFSET_HOURS = -5
# Local hours [from, to): share of the hour the dock doors stand open on a weekday / on a weekend.
DOOR_SCHEDULE = (
    (0, 4, 0.25, 0.15),    # night shift loads the first trucks for the stores
    (4, 9, 0.65, 0.30),    # outbound wave: most trucks leave
    (9, 16, 0.45, 0.25),   # receiving from suppliers
    (16, 20, 0.35, 0.20),
    (20, 24, 0.30, 0.20),
)
DOOR_VARIATION = 0.05
SENSOR_NOISE = 0.8
CLIMATE_ROOM_MARGIN = 5.0


def variation(scale, *key):
    """A deterministic number in [-scale, +scale] derived from the key (no random state)."""
    digest = hashlib.sha256('|'.join(str(k) for k in (SEED,) + key).encode('utf-8')).digest()
    unit = int.from_bytes(digest[:8], 'big') / 2 ** 64
    return (2 * unit - 1) * scale


def local_time(time_text):
    return weather.to_time(time_text) + dt.timedelta(hours=TZ_OFFSET_HOURS)


def door_share(time_text):
    """Share of the hour starting at time_text (UTC) that the dock doors stand open."""
    local = local_time(time_text)
    weekend = local.weekday() >= 5
    base = 0.0
    for start, end, weekday_share, weekend_share in DOOR_SCHEDULE:
        if start <= local.hour < end:
            base = weekend_share if weekend else weekday_share
            break
    return round(min(1.0, max(0.0, base + variation(DOOR_VARIATION, 'door', time_text))), 3)


def zone_rh(zone, outdoor_rh, share, time_text):
    """Modelled relative humidity of one zone for one hour."""
    base = float(zone['baselineRelativeHumidity'])
    value = base + float(zone['draftFactor']) * share * (outdoor_rh - base)
    if int(zone.get('climateControlled') or 0):
        value = min(value, base + CLIMATE_ROOM_MARGIN)
    value += variation(SENSOR_NOISE, 'sensor', zone['zoneId'], time_text)
    return round(min(100.0, max(0.0, value)), 1)


def indoor_series(outdoor_points, zones):
    """Readings for every zone and every outdoor hour that has a humidity value:
    [{zoneId, time, rh, doorShare, outdoorRh}]."""
    out = []
    for p in outdoor_points:
        if p.get('rh') is None:
            continue
        share = door_share(p['time'])
        for zone in zones:
            out.append({'zoneId': zone['zoneId'], 'time': p['time'], 'rh': zone_rh(zone, p['rh'], share, p['time']),
                        'doorShare': share, 'outdoorRh': p['rh']})
    return out


def zone_peaks(readings, start, end):
    """{zoneId: {peak, peakTime}} over start <= time < end."""
    s, e = weather.to_time(start), weather.to_time(end)
    peaks = {}
    for r in readings:
        t = weather.to_time(r['time'])
        if s <= t < e:
            best = peaks.get(r['zoneId'])
            if best is None or r['rh'] > best['peak']:
                peaks[r['zoneId']] = {'peak': r['rh'], 'peakTime': r['time']}
    return peaks


def first_reach(readings, zone_id, threshold, start, end):
    """First hour in [start, end) when the zone reaches the threshold, or None."""
    s, e = weather.to_time(start), weather.to_time(end)
    for r in sorted(readings, key=lambda x: x['time']):
        if r['zoneId'] == zone_id and s <= weather.to_time(r['time']) < e and r['rh'] >= threshold:
            return r['time']
    return None


def door_measure(goods, zones, outdoor, readings, start, end):
    """How many whole minutes of an hour the dock doors may stand open so that no zone with goods at risk reaches
    their lowest limit, whatever the model's small variation adds.

    goods:    [{zoneId, criticalRh}], the lots at risk in their zone and the delivery lines in the goods-in zone
    zones:    the site's zones (zones.csv)
    outdoor:  [{time, rh}], the outdoor humidity
    readings: indoor_series() output with the doors as they are
    Returns {minutes, instead, from, to, zoneId, peak}: at most minutes instead of up to instead, between two hours
    (UTC), and the zone that then comes closest to its limit, with its modelled peak in the window. None when
    nothing is at risk, or when doors shut all the time would not be enough.
    """
    limits = {}
    for item in goods:
        limits[item['zoneId']] = min(limits.get(item['zoneId'], 100.0), float(item['criticalRh']))
    s, e = weather.to_time(start), weather.to_time(end)
    air = {p['time']: float(p['rh']) for p in outdoor if p.get('rh') is not None and s <= weather.to_time(p['time']) < e}
    over = sorted(r['time'] for r in readings if r['time'] in air and r['rh'] >= limits.get(r['zoneId'], 101))
    if not over:
        return None
    first, last = over[0], over[-1]
    own = [z for z in zones if z['zoneId'] in limits]
    minutes = 60
    for time in (t for t in air if first <= t <= last):
        for zone in own:
            base = float(zone['baselineRelativeHumidity'])
            per_minute = float(zone['draftFactor']) * (air[time] - base) / 60
            if per_minute > 0:
                minutes = min(minutes, math.ceil((limits[zone['zoneId']] - SENSOR_NOISE - base) / per_minute) - 1)
    if minutes < 0:
        return None
    shares = {r['time']: float(r['doorShare']) for r in readings if r['time'] in air}

    def peak(zone):
        return max(zone_rh(zone, air[t], min(shares[t], minutes / 60) if first <= t <= last else shares[t], t) for t in air)
    closest = min(own, key=lambda zone: limits[zone['zoneId']] - peak(zone))
    return {'minutes': minutes, 'instead': int(max(shares[t] for t in air if first <= t <= last) * 60), 'from': first,
            'to': weather.to_text(weather.to_time(last) + dt.timedelta(hours=1)), 'zoneId': closest['zoneId'], 'peak': peak(closest)}


def exposure(lots, products, readings, window):
    """Lots at risk during the damp window.

    lots:     [{uid, productId, quantity, storageZone}], optionally with expirationDate, daysLeft and
              expiryStatus, which are passed through (see python/hguard_plan.py)
    products: {productId: {productName, humiditySensitivity, criticalRelativeHumidity}}
    readings: indoor_series() output covering the window
    window:   {start, end} (UTC text)
    Returns [{uid, productId, productName, quantity, zoneId, sensitivity, criticalRh, zonePeak, reachesAt}]
    sorted by the time the zone reaches the limit, then by quantity (largest first).
    """
    if not window:
        return []
    peaks = zone_peaks(readings, window['start'], window['end'])
    at_risk = []
    for lot in lots:
        product = products.get(lot['productId'])
        zone = lot.get('storageZone') or ''
        if not product or not zone or float(lot.get('quantity') or 0) <= 0 or zone not in peaks:
            continue
        limit = float(product['criticalRelativeHumidity'])
        if peaks[zone]['peak'] >= limit:
            item = {
                'uid': lot['uid'], 'productId': lot['productId'], 'productName': product['productName'],
                'quantity': float(lot['quantity']), 'zoneId': zone,
                'sensitivity': product['humiditySensitivity'], 'criticalRh': limit,
                'zonePeak': peaks[zone]['peak'],
                'reachesAt': first_reach(readings, zone, limit, window['start'], window['end']),
            }
            item.update({k: lot[k] for k in ('expirationDate', 'daysLeft', 'expiryStatus') if k in lot})
            at_risk.append(item)
    return sorted(at_risk, key=lambda x: (x['reachesAt'] or '', -x['quantity'], x['uid']))
