"""Hourly outdoor humidity from Open-Meteo or the US National Weather Service, and the site outlook.

Everything here works on plain Python data and the standard library, with no IRIS import, so the
same code runs inside IRIS (Embedded Python, see HGuard.Humidity.Py) and in the offline tests.

A point is a dict {"time": "YYYY-MM-DDTHH:00:00Z", "rh": percent, "temp": degC, "dew": degC};
times are always UTC and on the hour. A missing value is None.

The outlook rule (the only rule the SCO issue depends on):
  * a damp hour has relative humidity at or above DAMP_RH (85 percent);
  * a damp window is a run of at least WINDOW_HOURS (6) consecutive damp hours;
  * High:   a damp window is under way, or starts within LEAD_HOURS (3) hours;
  * Watch:  not High, but at least one damp hour in the next WATCH_HOURS (24) hours;
  * Normal: otherwise.
"""
import datetime as dt
import json
import re

DAMP_RH = 85.0
WINDOW_HOURS = 6
LEAD_HOURS = 3
WATCH_HOURS = 24
HOUR = dt.timedelta(hours=1)
UTC = dt.timezone.utc


def to_time(value):
    """Parse an ISO time ('2026-12-01T10:00', '...Z', '...+00:00') as an aware UTC datetime."""
    text = value.strip().replace('Z', '+00:00')
    stamp = dt.datetime.fromisoformat(text)
    if stamp.tzinfo is None:
        stamp = stamp.replace(tzinfo=UTC)
    return stamp.astimezone(UTC)


def to_text(stamp):
    """UTC datetime -> 'YYYY-MM-DDTHH:MM:SSZ'."""
    return stamp.astimezone(UTC).strftime('%Y-%m-%dT%H:%M:%SZ')


def floor_hour(stamp):
    return stamp.astimezone(UTC).replace(minute=0, second=0, microsecond=0)


def _number(value):
    if value is None:
        return None
    try:
        return round(float(value), 2)
    except (TypeError, ValueError):
        return None


def parse_open_meteo(doc):
    """Points from an Open-Meteo forecast or archive answer (hourly relative_humidity_2m,
    temperature_2m, dew_point_2m). Local times are converted with utc_offset_seconds."""
    if isinstance(doc, (str, bytes)):
        doc = json.loads(doc)
    hourly = doc.get('hourly') or {}
    times = hourly.get('time') or []
    offset = dt.timedelta(seconds=int(doc.get('utc_offset_seconds') or 0))
    rh = hourly.get('relative_humidity_2m') or [None] * len(times)
    temp = hourly.get('temperature_2m') or [None] * len(times)
    dew = hourly.get('dew_point_2m') or [None] * len(times)
    points = []
    for i, text in enumerate(times):
        local = dt.datetime.fromisoformat(text)
        stamp = (local - offset).replace(tzinfo=UTC) if local.tzinfo is None else local.astimezone(UTC)
        points.append({'time': to_text(stamp), 'rh': _number(rh[i]), 'temp': _number(temp[i]), 'dew': _number(dew[i])})
    return sorted(points, key=lambda p: p['time'])


_DURATION = re.compile(r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?)?$')


def _hours(duration):
    """'PT1H' -> 1, 'P1DT6H' -> 30. Minutes are rounded up to a whole hour."""
    match = _DURATION.match(duration)
    if not match:
        raise ValueError('unexpected duration ' + duration)
    days, hours, minutes = (int(x or 0) for x in match.groups())
    return max(1, days * 24 + hours + (1 if minutes else 0))


def _expand(layer):
    """{hour time: value} from an NWS gridpoint layer whose values hold 'start/duration' validTimes."""
    out = {}
    for item in (layer or {}).get('values', []):
        start_text, duration = item['validTime'].split('/')
        start = floor_hour(to_time(start_text))
        for k in range(_hours(duration)):
            out[to_text(start + k * HOUR)] = _number(item.get('value'))
    return out


def parse_nws(doc):
    """Points from an NWS gridpoint answer (api.weather.gov/gridpoints/{office}/{x},{y}):
    relativeHumidity, temperature and dewpoint, each expanded to hourly values (degrees Celsius)."""
    if isinstance(doc, (str, bytes)):
        doc = json.loads(doc)
    props = doc.get('properties') or {}
    rh = _expand(props.get('relativeHumidity'))
    temp = _expand(props.get('temperature'))
    dew = _expand(props.get('dewpoint'))
    for name, layer in (('temperature', temp), ('dewpoint', dew)):
        unit = ((props.get(name) or {}).get('uom') or '')
        if unit.endswith('degF'):
            for key, value in layer.items():
                layer[key] = None if value is None else round((value - 32) * 5 / 9, 2)
    return [{'time': t, 'rh': rh.get(t), 'temp': temp.get(t), 'dew': dew.get(t)} for t in sorted(rh)]


def shift(points, days):
    """The same points moved by a whole number of days (the replay)."""
    delta = dt.timedelta(days=days)
    return [dict(p, time=to_text(to_time(p['time']) + delta)) for p in points]


def damp_runs(points, damp=DAMP_RH):
    """Runs of consecutive damp hours: [{start, end, hours, peak}], end exclusive (UTC text)."""
    runs, current = [], None
    previous = None
    for p in sorted(points, key=lambda q: q['time']):
        stamp = to_time(p['time'])
        wet = p.get('rh') is not None and p['rh'] >= damp
        continuous = previous is not None and stamp - previous == HOUR
        if wet and current is not None and continuous:
            current['end'] = stamp + HOUR
            current['peak'] = max(current['peak'], p['rh'])
        elif wet:
            if current:
                runs.append(current)
            current = {'start': stamp, 'end': stamp + HOUR, 'peak': p['rh']}
        elif current:
            runs.append(current)
            current = None
        previous = stamp
    if current:
        runs.append(current)
    return [{'start': to_text(r['start']), 'end': to_text(r['end']),
             'hours': int((r['end'] - r['start']) / HOUR), 'peak': r['peak']} for r in runs]


def damp_hours_at(points, time):
    """How many damp hours in a row the hour at time belongs to (0 when it is not damp). A damp window, and with it
    an SCO issue, takes WINDOW_HOURS of them."""
    stamp = to_time(time)
    return next((run['hours'] for run in damp_runs(points) if to_time(run['start']) <= stamp < to_time(run['end'])), 0)


def outlook(points, now, damp=DAMP_RH, window_hours=WINDOW_HOURS, lead_hours=LEAD_HOURS, watch_hours=WATCH_HOURS):
    """The site outlook at time `now` (UTC text or datetime) from outdoor points around it.

    Returns {level, now, window, dampHoursAhead, peakAhead, nextDampHour, rule}; window is the damp
    window under way or the next one ({start, end, hours, peak}) or None.
    """
    now = floor_hour(to_time(now) if isinstance(now, str) else now)
    ahead_end = now + watch_hours * HOUR
    ahead = [p for p in points if now <= to_time(p['time']) < ahead_end and p.get('rh') is not None]
    damp_ahead = [p for p in ahead if p['rh'] >= damp]
    windows = [r for r in damp_runs(points, damp) if r['hours'] >= window_hours and to_time(r['end']) > now]
    window = windows[0] if windows else None
    if window and to_time(window['start']) <= now + lead_hours * HOUR:
        level = 'High'
    elif damp_ahead:
        level = 'Watch'
    else:
        level = 'Normal'
    return {
        'level': level,
        'now': to_text(now),
        'window': window,
        'dampHoursAhead': len(damp_ahead),
        'peakAhead': max((p['rh'] for p in ahead), default=None),
        'nextDampHour': damp_ahead[0]['time'] if damp_ahead else None,
        'rule': {'dampRH': damp, 'windowHours': window_hours, 'leadHours': lead_hours, 'watchHours': watch_hours},
    }


def between(points, start, end):
    """Points with start <= time < end (UTC text or datetime)."""
    start = to_time(start) if isinstance(start, str) else start
    end = to_time(end) if isinstance(end, str) else end
    return [p for p in points if start <= to_time(p['time']) < end]
