Include %occInclude

/// The humidity clock and mode.
/// <ul>
/// <li><b>replay</b> (default): the real humid, rainy night of 4 to 5 December 2016 at the DC, recorded from the
/// Open-Meteo archive and played on the night after the first Sunday on or after the as-of date
/// (<class>HGuard.AsOf</class>). The clock is a cursor on that night that people move by the hour.</li>
/// <li><b>fixture</b>: the Open-Meteo and NWS forecasts recorded on 2026-12-01 at 10:00 UTC; the clock
/// stands at the recording hour.</li>
/// <li><b>live</b>: Open-Meteo, with the NWS as second source and the fixture as the last fallback;
/// the clock is the real time, which is the point of a live forecast.</li>
/// </ul>
/// The mode comes from the <code>HUMIDITY_MODE</code> setting at each container start and can be
/// changed with <code>PUT /hguard/api/v1/humidity/mode</code>. Times are UTC text YYYY-MM-DDTHH:00:00Z.
/// <p>In the replay each visitor's copy of the warehouse (<class>HGuard.Visitor.Warehouse</class>) has a cursor of its own:
/// the methods take the site, and without one they mean the original.</p>
Class HGuard.Humidity.Clock
{

/// The hour the forecast fixture was recorded.
Parameter FIXTURENOW = "2026-12-01T10:00:00Z";

ClassMethod Mode() As %String
{
	set mode = $get(^HGuard.Config("humidity", "mode"))
	quit $select(..ValidMode(mode):mode, 1:"replay")
}

ClassMethod ValidMode(mode As %String) As %Boolean
{
	quit $listfind($listbuild("replay", "fixture", "live"), mode) > 0
}

/// Change the mode; switching to replay puts the cursor back at the start of the replay night.
ClassMethod SetMode(mode As %String) As %Status
{
	set mode = $zconvert($zstrip(mode, "<>W"), "L")
	if '..ValidMode(mode) quit $$$ERROR($$$GeneralError, "Mode must be replay, fixture or live, not '"_mode_"'")
	set ^HGuard.Config("humidity", "mode") = mode
	if mode = "replay" do ..Reset()
	quit $$$OK
}

/// The current hour of the humidity clock.
ClassMethod Now(site As %String = "") As %String
{
	set mode = ..Mode()
	if mode = "fixture" quit ..#FIXTURENOW
	if mode = "live" quit ..WallHour()
	set copy = ##class(HGuard.Visitor.Warehouse).Number(site)
	set cursor = $select(copy:$get(^HGuard.State("copy", copy, "cursor")), 1:$get(^HGuard.Config("humidity", "cursor")))
	set timeline = ..Timeline()
	if (cursor = "") || (cursor ] timeline.last) || (timeline.first ] cursor) set cursor = timeline.start
	quit cursor
}

/// The real current hour in UTC (live mode only).
ClassMethod WallHour() As %String
{
	set ts = $zdatetime($ztimestamp, 3, 1)
	quit $extract(ts, 1, 10)_"T"_$extract(ts, 12, 13)_":00:00Z"
}

/// The replay night for the current as-of date: {first, last, start, shiftDays, recordedSunday}.
ClassMethod Timeline() As %DynamicObject
{
	set asOf = ##class(HGuard.AsOf).Date()
	if $get(^HGuard.Config("humidity", "timeline", asOf)) = "" {
		set ^HGuard.Config("humidity", "timeline", asOf) = ##class(HGuard.Humidity.Py).ReplayTimeline(asOf)
	}
	quit {}.%FromJSON(^HGuard.Config("humidity", "timeline", asOf))
}

/// Put the replay cursor at the start of the replay night (Sunday 22:00 local).
ClassMethod Reset(site As %String = "")
{
	do ..Set(..Timeline().start, site)
}

/// Move the replay cursor by whole hours (kept inside the replay night). Returns the new hour.
ClassMethod Move(hours As %Integer, site As %String = "") As %String
{
	quit ..MoveTo(..AddHours(..Now(site), hours), site)
}

/// Put the replay cursor at a given hour (kept inside the replay night). Returns the new hour.
ClassMethod MoveTo(time As %String, site As %String = "") As %String
{
	set timeline = ..Timeline(), time = ..Normalize(time)
	if time = "" set time = timeline.start
	if timeline.first ] time set time = timeline.first
	if time ] timeline.last set time = timeline.last
	do ..Set(time, site)
	quit time
}

ClassMethod Set(time As %String, site As %String) [ Private ]
{
	set copy = ##class(HGuard.Visitor.Warehouse).Number(site)
	if copy {
		set ^HGuard.State("copy", copy, "cursor") = time
	} else {
		set ^HGuard.Config("humidity", "cursor") = time
	}
}

/// UTC text plus a number of hours.
ClassMethod AddHours(time As %String, hours As %Integer) As %String
{
	set posix = ##class(%Library.PosixTime).OdbcToLogical($translate($extract(time, 1, 19), "T", " "))
	set posix = posix + (hours * 3600 * 1000000)
	set odbc = ##class(%Library.PosixTime).LogicalToOdbc(posix)
	quit $extract(odbc, 1, 10)_"T"_$extract(odbc, 12, 13)_":00:00Z"
}

/// Hours from <var>a</var> to <var>b</var> (UTC text), negative when b is earlier.
ClassMethod HoursBetween(a As %String, b As %String) As %Integer
{
	set pa = ##class(%Library.PosixTime).OdbcToLogical($translate($extract(a, 1, 19), "T", " "))
	set pb = ##class(%Library.PosixTime).OdbcToLogical($translate($extract(b, 1, 19), "T", " "))
	quit (pb - pa) \ (3600 * 1000000)
}

/// "2026-12-14T03:00:00Z", "2026-12-14 03:00:00" or "2026-12-14T03:00" -> "2026-12-14T03:00:00Z"; "" when not a time.
ClassMethod Normalize(time As %String) As %String
{
	set time = $zstrip(time, "<>W")
	if time '? 4N1"-"2N1"-"2N1(1"T",1" ")2N.E quit ""
	set odbc = $extract(time, 1, 10)_" "_$extract(time, 12, 13)_":00:00"
	try { set odbc = ##class(%Library.PosixTime).LogicalToOdbc(##class(%Library.PosixTime).OdbcToLogical(odbc)) } catch { set odbc = "" }
	if odbc = "" quit ""
	quit $extract(odbc, 1, 10)_"T"_$extract(odbc, 12, 13)_":00:00Z"
}

/// UTC text as an ODBC timestamp for SQL and DateTime properties: "2026-12-14 03:00:00".
ClassMethod ToOdbc(time As %String) As %String
{
	quit $extract(time, 1, 10)_" "_$extract(time, 12, 19)
}

/// Where an hour lies relative to the clock, for the readings cube: Past, Next24h or Later.
ClassMethod Horizon(observedAt As %String) As %String
{
	set t = observedAt
	if t ? 1.N set t = ##class(%Library.PosixTime).LogicalToOdbc(t)
	set t = $extract(t, 1, 10)_"T"_$extract(t, 12, 13)_":00:00Z"
	set now = ..Now(), hours = ..HoursBetween(now, t)
	quit $select(hours < 0:"Past", hours < 24:"Next24h", 1:"Later")
}

/// Mode, clock and replay night as JSON for the API.
ClassMethod Describe(site As %String = "") As %DynamicObject
{
	set now = ..Now(site), mode = ..Mode()
	set info = {"mode":(mode), "now":(now), "local":(##class(HGuard.Humidity.Py).Local(now)), "asOf":(##class(HGuard.AsOf).Date())}
	if mode = "replay" {
		set timeline = ..Timeline()
		set timeline.firstLocal = ##class(HGuard.Humidity.Py).Local(timeline.first)
		set timeline.lastLocal = ##class(HGuard.Humidity.Py).Local(timeline.last)
		set timeline.startLocal = ##class(HGuard.Humidity.Py).Local(timeline.start)
		set info.replay = timeline
	}
	quit info
}

}
