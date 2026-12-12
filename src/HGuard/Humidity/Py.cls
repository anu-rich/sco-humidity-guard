/// Embedded Python bridge to the humidity code in python/ (hguard_weather, hguard_indoor,
/// hguard_plan, hguard_owndata). Every method takes and returns JSON text, so the same Python functions are used
/// here and in the offline tests.
Class HGuard.Humidity.Py
{

/// Points from an Open-Meteo answer (forecast or archive).
ClassMethod ParseOpenMeteo(raw As %String) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_weather
    return json.dumps(hguard_weather.parse_open_meteo(raw))
}

/// Points from an NWS gridpoint answer.
ClassMethod ParseNWS(raw As %String) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_weather
    return json.dumps(hguard_weather.parse_nws(raw))
}

/// The site outlook at <var>now</var> (UTC text) from outdoor points (JSON array).
ClassMethod Outlook(points As %String, now As %String) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_weather
    return json.dumps(hguard_weather.outlook(json.loads(points), now))
}

/// The recorded night moved to the replay night of the as-of week, as points.
ClassMethod ReplayPoints(raw As %String, asOf As %String) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_owndata
    return json.dumps(hguard_owndata.replay_points(raw, asOf))
}

/// The days of the recorded night that the replay asks Open-Meteo's archive for: {start, end}.
ClassMethod ReplayRange() As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_owndata
    return json.dumps(hguard_owndata.replay_range())
}

/// The replay cursor's range and starting point for the as-of date: {first, last, start, shiftDays}.
ClassMethod ReplayTimeline(asOf As %String) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_owndata
    timeline = hguard_owndata.replay_timeline(asOf)
    timeline['shiftDays'] = hguard_owndata.replay_shift_days(asOf)
    timeline['recordedSunday'] = hguard_owndata.STORM_SUNDAY
    return json.dumps(timeline)
}

/// Modelled indoor readings for every zone (JSON array of zones) and outdoor point.
ClassMethod Indoor(points As %String, zones As %String) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_indoor
    return json.dumps(hguard_indoor.indoor_series(json.loads(points), json.loads(zones)))
}

/// Lots at risk during a damp window. Arguments are JSON: lots array, products object, readings
/// array, window object.
ClassMethod Exposure(lots As %String, products As %String, readings As %String, window As %String) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_indoor
    return json.dumps(hguard_indoor.exposure(json.loads(lots), json.loads(products), json.loads(readings), json.loads(window)))
}

/// Peak modelled humidity per zone in [start, end).
ClassMethod ZonePeaks(readings As %String, start As %String, end As %String) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_indoor
    return json.dumps(hguard_indoor.zone_peaks(json.loads(readings), start, end))
}

/// Supplier delivery lines due during a damp window, with the goods-in zone's modelled humidity when
/// each is due (python/hguard_plan.py). Arguments are JSON except the zone id and the clock.
ClassMethod Inbound(lines As %String, products As %String, readings As %String, zone As %String, window As %String, now As %String) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_plan
    return json.dumps(hguard_plan.inbound(json.loads(lines), json.loads(products), json.loads(readings), zone, json.loads(window), now))
}

/// The plan for the climate room's free positions (python/hguard_plan.py).
ClassMethod Plan(lots As %String, lines As %String, free As %Integer) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_plan
    return json.dumps(hguard_plan.protection_plan(json.loads(lots), [l for l in json.loads(lines) if l.get('atRisk')], int(free)))
}

/// What the shift lead is told about a damp window: the options, the recommended one first, with what speaks for
/// and against each (python/hguard_plan.py, advise()). One JSON object in, one out.
ClassMethod Advise(facts As %String) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_plan
    return json.dumps(hguard_plan.advise(json.loads(facts)))
}

/// How many damp hours in a row an hour belongs to (python/hguard_weather.py).
ClassMethod DampHoursAt(points As %String, time As %String) As %Integer [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_weather
    return hguard_weather.damp_hours_at(json.loads(points), time)
}

/// The local (US Eastern Standard Time) date of a UTC time: "2026-12-14".
ClassMethod LocalDate(time As %String) As %String [ Language = python ]
{
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_indoor
    return hguard_indoor.local_time(time).strftime('%Y-%m-%d')
}

/// Local (US Eastern Standard Time) text for a UTC time: "Mon 14 Dec 01:00".
ClassMethod Local(time As %String) As %String [ Language = python ]
{
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_indoor
    return hguard_indoor.local_time(time).strftime('%a %d %b %H:%M')
}

/// Make the installed python/ folder importable.
ClassMethod Path() [ Language = python ]
{
    import sys
    import iris
    folder = iris.cls('HGuard.Setup').Home() + 'python'
    if folder not in sys.path:
        sys.path.insert(0, folder)
}

}
