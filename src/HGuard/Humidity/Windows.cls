Include %occInclude

/// Keeps SCO's custom object HumidityWindow up to date: one record per damp window at a site.
/// <ul>
/// <li>Ahead: the window is under way or starts within the lead time (3 hours). The issue KPI
/// HGuardDampWindowAhead matches exactly these records, so SCO opens one issue per window. A window that
/// was Ahead stays so when a newer forecast moves its start later again: SCO raises an issue only once
/// per record, so an issue that closed for an hour would never come back.</li>
/// <li>Watch: forecast further ahead.</li>
/// <li>Passed: the clock is past its end. Dropped: the forecast no longer shows it. Reset: the replay
/// was started again. In all three the KPI no longer matches and SCO closes the issue by itself
/// (resolution noLongerValid).</li>
/// </ul>
/// A new forecast is matched to an existing Ahead or Watch record of the site when the two overlap
/// in time; otherwise a new record is created, with a uid made of the site, the first damp hour and a
/// running number (so a replay that starts again gets new records and new issues). SC.Data.HumidityWindow only exists once the container
/// has created the custom object, so it is reached by name.
Class HGuard.Humidity.Windows
{

Parameter CLASS = "SC.Data.HumidityWindow";

/// Update the records of a site from an outlook. Returns the uid of the current window, or "".
ClassMethod Update(site As %String, now As %String, outlook As %DynamicObject, source As %String) As %String
{
	set current = outlook.window, currentUid = ""
	set status = $select(outlook.level = "High":"Ahead", 1:"Watch")
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID, uid, windowStart, windowEnd FROM SC_Data.HumidityWindow WHERE locationId = ? AND status IN ('Ahead', 'Watch') ORDER BY windowStart", site)
	if rs.%SQLCODE < 0 $$$ThrowStatus($$$ERROR($$$GeneralError, "HumidityWindow: SQLCODE "_rs.%SQLCODE_" "_rs.%Message))
	set open = 0
	while rs.%Next() {
		set open = open + 1, open(open) = $listbuild(rs.ID, rs.uid, ..Utc(rs.windowStart), ..Utc(rs.windowEnd))
	}
	set matched = ""
	if $isobject(current) {
		for i = 1:1:open {
			set start = $list(open(i), 3), end = $list(open(i), 4)
			// [start, end) overlaps [current.start, current.end)
			if (start ']] current.end) && (current.start ']] end) && (start '= current.end) && (current.start '= end) {
				set matched = i
				quit
			}
		}
		if matched '= "" {
			set w = $classmethod(..#CLASS, "%OpenId", $list(open(matched), 1))
			if w.status = "Ahead" set status = "Ahead"
		} else {
			set w = $classmethod(..#CLASS, "%New")
			set w.uid = "HW-"_site_"-"_$translate($extract(current.start, 1, 13), "-:", "")_"-"_$increment(^HGuard.State("window"))
			set w.locationId = site, w.firstSeenAt = ##class(HGuard.Humidity.Clock).ToOdbc(now), w.episode = ..Episode()
		}
		set before = $listbuild(w.windowStart, w.windowEnd, +w.hours, +w.peakRelativeHumidity, w.status)
		set w.windowStart = ##class(HGuard.Humidity.Clock).ToOdbc(current.start)
		set w.windowEnd = ##class(HGuard.Humidity.Clock).ToOdbc(current.end)
		set w.hours = current.hours, w.peakRelativeHumidity = current.peak, w.status = status, w.source = source
		set w.lastSeenAt = ##class(HGuard.Humidity.Clock).ToOdbc(now)
		$$$ThrowOnError(w.%Save())
		// the clock alone (lastSeenAt) is no news for SCO
		if before '= $listbuild(w.windowStart, w.windowEnd, +w.hours, +w.peakRelativeHumidity, w.status) do ##class(HGuard.SCO.Task).Changed(w.%Id(), w.uid)
		set currentUid = w.uid
	}
	for i = 1:1:open {
		continue:i=matched
		set w = $classmethod(..#CLASS, "%OpenId", $list(open(i), 1))
		continue:'$isobject(w)
		set w.status = $select((now ]] $list(open(i), 4)) || (now = $list(open(i), 4)):"Passed", 1:"Dropped")
		$$$ThrowOnError(w.%Save())
		do ##class(HGuard.SCO.Task).Changed(w.%Id(), w.uid)
	}
	quit currentUid
}

/// Mark every open window of a site Reset (the replay starts again); their issues close by themselves.
ClassMethod ResetSite(site As %String) As %Status
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM SC_Data.HumidityWindow WHERE locationId = ? AND status IN ('Ahead', 'Watch')", site)
	while rs.%Next() {
		set w = $classmethod(..#CLASS, "%OpenId", rs.ID)
		continue:'$isobject(w)
		set w.status = "Reset"
		set sc = w.%Save()
		if $$$ISERR(sc) quit
		do ##class(HGuard.SCO.Task).Changed(w.%Id(), w.uid)
	}
	set ^HGuard.Config("humidity", "episode") = ..Episode() + 1
	quit $$$OK
}

/// The replay episode: 1 at the start, one more after each reset.
ClassMethod Episode() As %Integer
{
	quit $get(^HGuard.Config("humidity", "episode"), 1)
}

/// The record of a window as JSON, or {} when it does not exist.
ClassMethod Get(uid As %String) As %DynamicObject
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, locationId, windowStart, windowEnd, hours, peakRelativeHumidity, status, source, firstSeenAt, lastSeenAt, episode FROM SC_Data.HumidityWindow WHERE uid = ?", uid)
	if (rs.%SQLCODE < 0) || 'rs.%Next() quit {}
	quit {"uid":(rs.uid), "locationId":(rs.locationId), "start":(..Utc(rs.windowStart)), "end":(..Utc(rs.windowEnd)), "hours":(+rs.hours), "peak":(+rs.peakRelativeHumidity), "status":(rs.status), "source":(rs.source), "firstSeenAt":(..Utc(rs.firstSeenAt)), "lastSeenAt":(..Utc(rs.lastSeenAt)), "episode":(+rs.episode)}
}

ClassMethod Utc(value As %String) As %String
{
	if value = "" quit ""
	quit $extract(value, 1, 10)_"T"_$extract(value, 12, 13)_":00:00Z"
}

}
