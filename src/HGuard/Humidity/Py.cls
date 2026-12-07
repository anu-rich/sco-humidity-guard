/// Embedded Python bridge to the humidity code in python/ (hguard_weather, hguard_indoor,
/// hguard_owndata). Every method takes and returns JSON text, so the same Python functions are used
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
