Include %occInclude

/// REST API for the humidity product, under /hguard/api/v1/humidity (forwarded from
/// <class>HGuard.API.V1</class>). JSON in and out.
/// <table>
/// <tr><td>GET /</td><td>clock and mode, outlook, current damp window, lots at risk, zones, the SCO
/// issue with its analysis and workflow task, recent issues, KPI values</td></tr>
/// <tr><td>GET /series[?from=&amp;to=]</td><td>hourly readings outdoors and per zone (default: 12 hours
/// before the clock to 24 hours after)</td></tr>
/// <tr><td>POST /replay</td><td>{"hours":1}, {"to":"2026-12-14T11:00:00Z"} or {"reset":true}; moves the
/// replay clock and polls</td></tr>
/// <tr><td>PUT /mode</td><td>{"mode":"replay|fixture|live"}; switches the mode and polls</td></tr>
/// <tr><td>POST /poll</td><td>polls now, through the production</td></tr>
/// <tr><td>POST /issues/{uid}/decision</td><td>{"option":"A","comment":"..."}: the shift lead's answer,
/// passed to SCO's completeissueworkflow API</td></tr>
/// <tr><td>POST /lots/{uid}/zone</td><td>{"zone":"D1","reason":"..."}: move a lot through SCO's Data API,
/// recorded in the field-level audit trail with the user and the reason</td></tr>
/// </table>
/// With the setting VISITORS every browser works in a copy of the warehouse of its own
/// (<class>HGuard.Visitor.Warehouse</class>), which its first request makes.
Class HGuard.API.Humidity Extends HGuard.API.Base
{

Parameter KPI = "HGuardDampWindowAhead";

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/" Method="GET" Call="State"/>
<Route Url="/series" Method="GET" Call="Series"/>
<Route Url="/replay" Method="POST" Call="Replay"/>
<Route Url="/mode" Method="PUT" Call="Mode"/>
<Route Url="/poll" Method="POST" Call="Poll"/>
<Route Url="/issues/:uid/decision" Method="POST" Call="Decision"/>
<Route Url="/lots/:uid/zone" Method="POST" Call="MoveLot"/>
</Routes>
}

ClassMethod State() As %Status
{
	quit ..Reply(..Snapshot())
}

ClassMethod Series() As %Status
{
	set site = ..Site(), now = ##class(HGuard.Humidity.Clock).Now(site)
	set from = ##class(HGuard.Humidity.Clock).Normalize(..Param("from")), to = ##class(HGuard.Humidity.Clock).Normalize(..Param("to"))
	if from = "" set from = ##class(HGuard.Humidity.Clock).AddHours(now, -12)
	if to = "" set to = ##class(HGuard.Humidity.Clock).AddHours(now, 24)
	set series = ##class(HGuard.Humidity.Readings).Series(site, from, to)
	set series.from = from, series.to = to, series.now = now
	set outlook = ##class(HGuard.Humidity.Outlook).Get(site)
	set series.window = $select($isobject(outlook.window):outlook.window, 1:"")
	quit ..Reply(series)
}

ClassMethod Replay() As %Status
{
	if ##class(HGuard.Humidity.Clock).Mode() '= "replay" quit ..Fail("409 Conflict", "The clock only moves in replay mode; switch with PUT /humidity/mode")
	set body = ..Body(), site = ..Site()
	if '$isobject(body) quit ..Fail(..#HTTP400BADREQUEST, "Send {""hours"":1}, {""to"":""2026-12-14T11:00:00Z""} or {""reset"":true}")
	if body.reset {
		set sc = ..Reset(site)
		if $$$ISERR(sc) quit ..Fail(..#HTTP500INTERNALSERVERERROR, $system.Status.GetErrorText(sc))
	} elseif body.to '= "" {
		if ##class(HGuard.Humidity.Clock).Normalize(body.to) = "" quit ..Fail(..#HTTP400BADREQUEST, "to must be a UTC time like 2026-12-14T11:00:00Z")
		do ##class(HGuard.Humidity.Clock).MoveTo(body.to, site)
	} elseif body.hours '= "" {
		if body.hours '? .1"-"1.3N quit ..Fail(..#HTTP400BADREQUEST, "hours must be a whole number")
		do ##class(HGuard.Humidity.Clock).Move(body.hours, site)
	} else {
		quit ..Fail(..#HTTP400BADREQUEST, "Send {""hours"":1}, {""to"":""2026-12-14T11:00:00Z""} or {""reset"":true}")
	}
	set sc = ##class(HGuard.Weather.PollService).Run(site, "replay")
	if $$$ISERR(sc) quit ..Fail(..#HTTP500INTERNALSERVERERROR, $system.Status.GetErrorText(sc))
	quit ..Reply(..Snapshot(site))
}

/// Start the replay again: open windows are marked Reset (SCO then closes their issues), the lots go
/// back to their zones, and the clock goes back to Sunday 22:00.
ClassMethod Reset(site As %String = {..Site()}) As %Status
{
	set sc = ##class(HGuard.Humidity.Windows).ResetSite(site)
	if $$$ISERR(sc) quit sc
	set sc = ##class(HGuard.SCO.Model).ResetLots($username, , site)
	if $$$ISERR(sc) quit sc
	do ##class(HGuard.Humidity.Clock).Reset(site)
	quit $$$OK
}

ClassMethod Mode() As %Status
{
	set body = ..Body()
	if '$isobject(body) || (body.mode = "") quit ..Fail(..#HTTP400BADREQUEST, "Send {""mode"":""replay""}, {""mode"":""fixture""} or {""mode"":""live""}")
	set sc = ##class(HGuard.Humidity.Clock).SetMode(body.mode)
	if $$$ISERR(sc) quit ..Fail(..#HTTP400BADREQUEST, $system.Status.GetErrorText(sc))
	set sc = ##class(HGuard.Weather.PollService).Run(..Site(), "mode")
	if $$$ISERR(sc) quit ..Fail(..#HTTP500INTERNALSERVERERROR, $system.Status.GetErrorText(sc))
	quit ..Reply(..Snapshot())
}

ClassMethod Poll() As %Status
{
	set sc = ##class(HGuard.Weather.PollService).Run(..Site(), "api", .response)
	if $$$ISERR(sc) quit ..Fail(..#HTTP500INTERNALSERVERERROR, $system.Status.GetErrorText(sc))
	quit ..Reply(..Snapshot())
}

ClassMethod Decision(uid As %String) As %Status
{
	set body = ..Body()
	if '$isobject(body) || '$listfind($listbuild("A", "B", "C"), body.option) quit ..Fail(..#HTTP400BADREQUEST, "Send {""option"":""A""} (A, B or C) and an optional comment")
	set issue = ##class(HGuard.Humidity.Analysis).Issue(uid)
	if issue.uid = "" quit ..Fail(..#HTTP404NOTFOUND, "No SCO issue "_uid)
	// a visitor answers for the own warehouse only
	if ##class(HGuard.Humidity.Windows).Get(issue.impactedObjectId).locationId '= ..Site() quit ..Fail(..#HTTP404NOTFOUND, "SCO issue "_uid_" belongs to another warehouse")
	set comment = $select(body.comment '= "":body.comment, 1:"Option "_body.option_" chosen on the Humidity Guard page by "_$username)
	// the BPL carries out the decision; it records who decided in the audit trail from this note
	set note = ##class(HGuard.Humidity.IssueNote).For(uid)
	set note.RequestedBy = $username, note.RequestedOption = body.option, note.Comment = $extract(body.comment, 1, 1000)
	set sc = note.%Save()
	if $$$ISERR(sc) quit ..Fail(..#HTTP500INTERNALSERVERERROR, $system.Status.GetErrorText(sc))
	set code = ##class(HGuard.SCO.Workflow).Decide(uid, body.option, $extract(comment, 1, 1000), .message)
	set answer = message
	try { set answer = {}.%FromJSON(message) } catch {}
	if code = 200 quit ..Reply({"issue":(uid), "option":(body.option), "sco":(answer)})
	if code = 400 quit ..Fail("409 Conflict", "SCO did not accept the answer yet: "_message_" Try again in a few seconds.")
	quit ..Fail("502 Bad Gateway", "SCO answered HTTP "_code_": "_message)
}

/// Move one lot to another zone of the site, through SCO's Data API, with an audit trail entry. A
/// reason is required: it is what the history shows.
ClassMethod MoveLot(uid As %String) As %Status
{
	set body = ..Body(), site = ..Site()
	if '$isobject(body) || (body.zone = "") || ($zstrip(body.reason, "<>W") = "") quit ..Fail(..#HTTP400BADREQUEST, "Send {""zone"":""D1"",""reason"":""why the lot moves""}")
	if '##class(HGuard.Zone.Zone).Exists(site, body.zone) quit ..Fail(..#HTTP400BADREQUEST, "No zone "_body.zone_" at "_site)
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT storageZone FROM SC_Data.ProductInventory WHERE uid = ? AND siteLocationId = ?", uid, site)
	if 'rs.%Next() quit ..Fail(..#HTTP404NOTFOUND, "No lot "_uid_" at "_site)
	if (rs.storageZone '= body.zone) && (##class(HGuard.Humidity.Analysis).FreeLots(site, body.zone) < 1) quit ..Fail("409 Conflict", "Zone "_body.zone_" has no free position")
	set context = {"who":($username), "channel":"Humidity Guard page", "reason":($extract($zstrip(body.reason, "<>W"), 1, 1000))}
	set sc = ##class(HGuard.Audit.Trail).Change("ProductInventory", uid, "storageZone", body.zone, "api", context, .result)
	if $$$ISERR(sc) quit ..Fail("502 Bad Gateway", $system.Status.GetErrorText(sc))
	quit ..Reply({"lot":(uid), "change":(result), "history":(##class(HGuard.Audit.Trail).Changes({"site":(site), "object":"ProductInventory", "uid":(uid)}, 20))})
}

/// Everything the page shows, in one object.
ClassMethod Snapshot(site As %String = {..Site()}) As %DynamicObject
{
	set out = {"site":(..SiteInfo(site)), "clock":(##class(HGuard.Humidity.Clock).Describe(site))}
	set outlook = ##class(HGuard.Humidity.Outlook).Get(site)
	set out.outlook = outlook
	// the damp window under way or next, and the live picture of the lots at risk
	set window = $select(outlook.windowUid '= "":##class(HGuard.Humidity.Windows).Get(outlook.windowUid), 1:{})
	if window.uid = "" {
		set window = {"locationId":(site)}
		if $isobject(outlook.window) set window.start = outlook.window.start, window.end = outlook.window.end, window.hours = outlook.window.hours, window.peak = outlook.window.peak
	}
	set out.window = window
	set out.assessment = ##class(HGuard.Humidity.Analysis).Assess(window)
	set out.zones = ..Zones(site)
	set out.movedForDamp = ##class(HGuard.Humidity.Analysis).MovedLots(site)
	set out.issue = ..CurrentIssue(site)
	set out.issues = ..RecentIssues(6, site)
	// a visitor's copy has no readings of its own, so the KPI that counts damp hours says nothing about it
	set copy = ##class(HGuard.Visitor.Warehouse).Number(site)
	set out.kpis = {"HGuardDampWindowAhead":(..KpiValue("HGuardDampWindowAhead", site)), "HGuardDampHoursAhead":($select(copy:"", 1:..KpiValue("HGuardDampHoursAhead", site)))}
	quit out
}

/// The most recent issue of the damp-window KPI for a warehouse, with SCO's analysis, the workflow task and our note.
ClassMethod CurrentIssue(site As %String = {..Site()}) As %DynamicObject
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 1 uid FROM SC_Data.Issue WHERE triggerObjectId = ? AND impactedObjectId IN (SELECT uid FROM SC_Data.HumidityWindow WHERE locationId = ?) ORDER BY ID DESC", ..#KPI, site)
	if (rs.%SQLCODE < 0) || 'rs.%Next() quit {}
	set uid = rs.uid
	set code = ##class(HGuard.Util.SCORest).Call("GET", ##class(HGuard.Util.SCORest).Prefix()_"/scdata/v1/issues/"_uid, , .body, .error)
	set issue = {"uid":(uid)}
	if code = 200 { try { set issue = {}.%FromJSON(body) } catch {} }
	set analysis = issue.latestAnalysis
	set issue.task = ##class(HGuard.SCO.Workflow).Task($select($isobject(analysis):analysis.workflowId, 1:""))
	set issue.note = ##class(HGuard.Humidity.IssueNote).Get(uid)
	quit issue
}

ClassMethod RecentIssues(count As %Integer, site As %String = {..Site()}) As %DynamicArray
{
	set out = []
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP "_(+count)_" uid, impactedObjectId, status, resolutionType, severity, urgency, recordCreatedTime, lastUpdatedTime FROM SC_Data.Issue WHERE triggerObjectId = ? AND impactedObjectId IN (SELECT uid FROM SC_Data.HumidityWindow WHERE locationId = ?) ORDER BY ID DESC", ..#KPI, site)
	while rs.%Next() {
		do out.%Push({"uid":(rs.uid), "window":(rs.impactedObjectId), "status":(rs.status), "resolutionType":(rs.resolutionType), "severity":(rs.severity), "urgency":(rs.urgency), "created":(rs.recordCreatedTime), "updated":(rs.lastUpdatedTime)})
	}
	quit out
}

/// Zones of the site with their lots and free positions.
ClassMethod Zones(site As %String) As %DynamicArray
{
	set zones = ##class(HGuard.Zone.Zone).AsJSON(site), counts = {}
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT storageZone, COUNT(*) AS lots, SUM(quantity) AS units FROM SC_Data.ProductInventory WHERE siteLocationId = ? AND quantity > 0 GROUP BY storageZone", site)
	while rs.%Next() { do counts.%Set(rs.storageZone, {"lots":(+rs.lots), "units":(+rs.units)}) }
	set iter = zones.%GetIterator()
	while iter.%GetNext(.k, .z) {
		set c = counts.%Get(z.zoneId)
		set z.lots = $select($isobject(c):c.lots, 1:0), z.units = $select($isobject(c):c.units, 1:0)
		set z.free = z.capacityLots - z.lots
	}
	quit zones
}

/// The warehouse; <var>copy</var> is the number of a visitor's copy, 0 for the original.
ClassMethod SiteInfo(site As %String) As %DynamicObject
{
	set copy = ##class(HGuard.Visitor.Warehouse).Number(site)
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, name, city, stateProvince, latitude, longitude FROM SC_Data.Location WHERE uid = ?", site)
	if (rs.%SQLCODE < 0) || 'rs.%Next() quit {"uid":(site), "copy":(copy)}
	quit {"uid":(rs.uid), "copy":(copy), "shared":('copy && (##class(HGuard.Visitor.Warehouse).Visitor() '= "")), "name":(rs.name), "city":(rs.city), "state":(rs.stateProvince), "latitude":(rs.latitude), "longitude":(rs.longitude)}
}

/// The value of a Business KPI for a warehouse, through SCO's Analytics API ("" when it cannot be read).
ClassMethod KpiValue(name As %String, site As %String = {..Site()}) As %String
{
	set code = ##class(HGuard.Util.SCORest).Call("GET", ##class(HGuard.Util.SCORest).Prefix()_"/scbi/v1/kpi/values/"_name_"?kpiFilter=(site,"_site_")", , .body, .error)
	if code '= 200 quit ""
	set value = ""
	try { set value = {}.%FromJSON(body).values.%Get(0).value } catch {}
	quit value
}

/// The warehouse of this request: the only one, or the visitor's copy.
ClassMethod Site() As %String
{
	quit ##class(HGuard.Visitor.Warehouse).Arrive()
}

}
