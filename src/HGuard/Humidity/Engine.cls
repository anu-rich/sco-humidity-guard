Include %occInclude

/// What a poll does with the hourly outdoor values once the weather router has them:
/// <ol>
/// <li>models the indoor humidity of each zone (Embedded Python, python/hguard_indoor.py);</li>
/// <li>writes outdoor, second-source and indoor readings into SCO's HumidityReading through the DTL;</li>
/// <li>applies the outlook rule (python/hguard_weather.py) and updates the HumidityWindow records;</li>
/// <li>stores the outlook and brings the two humidity cubes up to date; when a damp window has changed, SCO's
/// per-minute task is asked to look at once (<class>HGuard.SCO.Task</class>) and opens or closes the issue.</li>
/// </ol>
/// <method>Follow</method> does the same for a visitor's copy of the warehouse, without a poll.
Class HGuard.Humidity.Engine
{

/// Readings are kept from this many hours before the clock ...
Parameter HOURSBACK = 24;

/// ... to this many hours after it.
Parameter HOURSAHEAD = 48;

/// <var>primary</var> and <var>compare</var> are JSON arrays of outdoor points (compare may be "");
/// <var>endpoint</var> is the URL the primary values came from.
ClassMethod Apply(site As %String, mode As %String, now As %String, primary As %String, source As %String, compare As %String = "", note As %String = "", endpoint As %String = "") As %DynamicObject
{
	set runId = mode_"-"_$translate($extract(now, 1, 13), "-:", "")_"-"_$increment(^HGuard.State("run"))
	set from = ##class(HGuard.Humidity.Clock).AddHours(now, -..#HOURSBACK)
	set to = ##class(HGuard.Humidity.Clock).AddHours(now, ..#HOURSAHEAD)
	set outdoor = ..Between({}.%FromJSON(primary), from, to)
	set second = $select(compare = "":"", 1:..Between({}.%FromJSON(compare), from, to))
	set zones = ##class(HGuard.Zone.Zone).AsJSON(site)
	set indoor = {}.%FromJSON(##class(HGuard.Humidity.Py).Indoor(outdoor.%ToJSON(), zones.%ToJSON()))
	set outlook = {}.%FromJSON(##class(HGuard.Humidity.Py).Outlook(primary, now))
	set count = ##class(HGuard.Humidity.Readings).Replace(site, now, runId, outdoor, source, second, indoor)
	set windowUid = ##class(HGuard.Humidity.Windows).Update(site, now, outlook, source)
	$$$ThrowOnError(##class(HGuard.Humidity.Outlook).Store(site, mode, outlook, source, note, runId, windowUid, endpoint))
	$$$ThrowOnError(##class(HGuard.SCO.Task).Refresh(1))
	set ^HGuard.State("poll", site) = $listbuild(mode, now, $horolog, runId)
	quit {"level":(outlook.level), "readings":(count), "windowUid":(windowUid), "runId":(runId)}
}

/// Points with from &lt;= time &lt; to (UTC text compares in order).
ClassMethod Between(points As %DynamicArray, from As %String, to As %String) As %DynamicArray
{
	set out = [], iter = points.%GetIterator()
	while iter.%GetNext(.k, .p) {
		if ((p.time = from) || (p.time ] from)) && (to ] p.time) do out.%Push(p)
	}
	quit out
}

/// A visitor's copy of the warehouse (<class>HGuard.Visitor.Warehouse</class>) has moved its own clock. The night and the
/// modelled indoor humidity are the same for every copy, so the readings that the last poll stored for the original do;
/// the outlook, the damp window and the issue belong to the copy.
ClassMethod Follow(site As %String) As %DynamicObject
{
	set now = ##class(HGuard.Humidity.Clock).Now(site), original = ##class(HGuard.Visitor.Warehouse).Original(site)
	set night = ##class(HGuard.Humidity.Outlook).Get(original)
	set from = ##class(HGuard.Humidity.Clock).AddHours(now, -..#HOURSBACK), to = ##class(HGuard.Humidity.Clock).AddHours(now, ..#HOURSAHEAD)
	set outdoor = ##class(HGuard.Humidity.Readings).Outdoor(original, from, to)
	set outlook = {}.%FromJSON(##class(HGuard.Humidity.Py).Outlook(outdoor.%ToJSON(), now))
	set windowUid = ##class(HGuard.Humidity.Windows).Update(site, now, outlook, night.source)
	$$$ThrowOnError(##class(HGuard.Humidity.Outlook).Store(site, night.mode, outlook, night.source, night.note, night.runId, windowUid, night.endpoint))
	$$$ThrowOnError(##class(HGuard.SCO.Task).Refresh())
	quit {"level":(outlook.level), "windowUid":(windowUid), "source":(night.source)}
}

/// Rebuild both cubes over SCO's custom objects.
ClassMethod BuildCubes() As %Status
{
	quit ##class(HGuard.SCO.Task).Refresh(1, 1)
}

/// True when the scheduled poll has something new to do: replay and fixture polls run when the
/// mode or the clock changed; live polls run every <var>liveMinutes</var>.
ClassMethod Due(site As %String, liveMinutes As %Integer = 60) As %Boolean
{
	set last = $get(^HGuard.State("poll", site))
	if last = "" quit 1
	set mode = ##class(HGuard.Humidity.Clock).Mode()
	if mode '= $list(last, 1) quit 1
	if mode '= "live" quit ##class(HGuard.Humidity.Clock).Now() '= $list(last, 2)
	set then = $list(last, 3), nowH = $horolog
	set minutes = ((nowH - then) * 1440) + (($piece(nowH, ",", 2) - $piece(then, ",", 2)) \ 60)
	quit minutes >= liveMinutes
}

}
