Include %occInclude

/// A warehouse for each visitor of a public demo. SCO has one warehouse; two people who play the replayed night in it
/// at the same time would move each other's clock and take each other's decision. With the setting VISITORS (default 0:
/// off, as in a normal installation) every browser gets a copy of the warehouse in SCO: the location, its lots and the
/// supplier deliveries due in the replayed night.
/// <ul>
/// <li>A copy has a replay clock and damp windows of its own. So SCO's KPI raises an issue for it, SCO's analysis runs
/// the BPL, the Workflow asks about it and SCO closes it, next to the issues of the other copies.</li>
/// <li>A copied record has the uid of the original with a dot and the number of the copy at the end, for example
/// LOC-WARE-001.7. No uid of the contest's dataset has a dot.</li>
/// <li>The weather, the modelled indoor humidity, the zones and the products are the same for all and are not copied.</li>
/// <li>The page sends a random id of its browser with every request, and a new id gets a new copy. A request without an
/// id (curl, Power BI) sees the original.</li>
/// <li>SCO keeps VISITORS copies. A newcomer takes the place of the visitor whose last click was the longest ago; when
/// all have clicked within the last ten minutes, the newcomer shares the original with others in the same case.</li>
/// </ul>
/// ^HGuard.State("visitor", id) holds the number of a browser's copy, ^HGuard.State("copy", number) the browser, its last
/// click (seconds, UTC) and the as-of date the copy was made for; its replay cursor is one level below.
Class HGuard.Visitor.Warehouse
{

/// Seconds without a click after which a visitor's copy may go to a newcomer.
Parameter AWAY = 600;

/// How many copies SCO keeps at most; 0: everybody shares the one warehouse. Only the replay has copies, and none is made
/// before the start work is done: without the first readings it would be a night without damp air.
ClassMethod Limit() As %Integer
{
	if '$data(^HGuard.State("ready")) quit 0
	quit $select(##class(HGuard.Humidity.Clock).Mode() = "replay":+$get(^HGuard.Config("visitors")), 1:0)
}

/// The number of the copy that a uid belongs to, 0 for a record of the original.
ClassMethod Number(uid As %String) As %Integer
{
	quit $select(uid ? 1.E1"."1.9N:+$piece(uid, ".", *), 1:0)
}

/// The uid of the original of a record, whether it is a copy or not.
ClassMethod Original(uid As %String) As %String
{
	quit $select(..Number(uid):$piece(uid, ".", 1, *-1), 1:uid)
}

/// The warehouse that a record belongs to, as far as its uid tells: the original's or a copy's site.
ClassMethod SiteOf(uid As %String) As %String
{
	set copy = ..Number(uid)
	quit ##class(HGuard.Setup).#SITE_$select(copy:"."_copy, 1:"")
}

/// The id of the browser that sent this request, or "" (no copies here, or a request without an id).
ClassMethod Visitor() As %String
{
	if '$isobject($get(%request)) || '..Limit() quit ""
	set id = %request.GetCgiEnv("HTTP_X_HUMIDITY_GUARD_VISITOR")
	if id = "" set id = $get(%request.Data("visitor", 1))
	quit $select(id ? 16.64AN:id, 1:"")
}

/// The warehouse of this request: the visitor's copy, or the original.
ClassMethod Site() As %String
{
	set site = ##class(HGuard.Setup).#SITE, id = ..Visitor()
	if id = "" quit site
	set copy = $get(^HGuard.State("visitor", id))
	if copy = "" quit site
	// a copy is made for one replayed night: after a change of the as-of date the visitor gets a new one
	if $listget($get(^HGuard.State("copy", copy)), 3) '= ##class(HGuard.AsOf).Date() quit site
	quit site_"."_copy
}

/// The warehouse of this request, and a new copy for a browser that has none (any more).
ClassMethod Arrive() As %String
{
	set id = ..Visitor(), site = ..Site()
	if id = "" quit site
	if '..Number(site) {
		// two windows of one browser ask at the same time: the second one finds the copy of the first
		lock +^HGuard.State("visitor", id):60
		set site = ..Site()
		if '..Number(site) && ..Room() set site = ..New(id, site)
		lock -^HGuard.State("visitor", id)
	}
	// a click keeps the copy; a page that is only open somewhere does not
	set copy = ..Number(site)
	if copy && (%request.Method '= "GET") set $list(^HGuard.State("copy", copy), 2) = ..Now()
	quit site
}

/// A new copy for a browser, made by the production (<class>HGuard.Visitor.Operation</class>). Returns its site, or the
/// original when that fails: the visitor can play there too.
ClassMethod New(id As %String, site As %String) As %String [ Private ]
{
	set copy = $increment(^HGuard.State("copies"))
	set ^HGuard.State("copy", copy) = $listbuild(id, ..Now(), ##class(HGuard.AsOf).Date())
	set sc = ##class(HGuard.Weather.PollService).Run(site_"."_copy, "visit")
	if $$$ISERR(sc) {
		kill ^HGuard.State("copy", copy)
		do ..Log("no copy of the warehouse for a visitor: "_$system.Status.GetErrorText(sc))
		quit site
	}
	set ^HGuard.State("visitor", id) = copy
	quit site_"."_copy
}

/// Whether a newcomer can have a copy: there is room, or somebody has not clicked for long enough.
ClassMethod Room() As %Boolean
{
	if ..Count() < ..Limit() quit 1
	set oldest = ..Oldest(.used)
	quit (oldest '= "") && ((..Now() - used) > ..#AWAY)
}

/// The number of copies.
ClassMethod Count() As %Integer
{
	set n = 0, copy = ""
	for {
		set copy = $order(^HGuard.State("copy", copy))
		quit:copy=""
		set n = n + 1
	}
	quit n
}

/// The copy whose visitor clicked the longest ago; <var>used</var> returns when that was.
ClassMethod Oldest(Output used As %Integer) As %String
{
	set oldest = "", used = "", copy = ""
	for {
		set copy = $order(^HGuard.State("copy", copy), 1, about)
		quit:copy=""
		set at = +$listget(about, 2)
		if (oldest = "") || (at < used) set oldest = copy, used = at
	}
	quit oldest
}

/// Seconds, UTC.
ClassMethod Now() As %Integer
{
	set stamp = $ztimestamp
	quit ($piece(stamp, ",", 1) * 86400) + ($piece(stamp, ",", 2) \ 1)
}

/// The records of a copy, in SCO: the location, its lots where the own dataset puts them, and the supplier deliveries
/// due in the replayed night with their lines.
ClassMethod Make(site As %String) As %Status
{
	set copy = ..Number(site), original = ..Original(site), sc = $$$OK, level = $tlevel
	if 'copy quit $$$ERROR($$$GeneralError, site_" is not a copy")
	do ..Keep(..Limit(), ..#AWAY)
	set timeline = ##class(HGuard.Humidity.Clock).Timeline()
	set lots = ##class(HGuard.Zone.Zone).ReadCsv(##class(HGuard.Setup).Home()_"data/own/lot_zones.csv")
	// the audit scan waits: it must not take the copies for changes made elsewhere
	lock +^HGuard.AuditSnap:30
	if '$test quit $$$ERROR($$$GeneralError, "The field audit is busy")
	tstart
	try {
		do ..Copy("Location", "uid = ?", $listbuild(original), copy)
		set change("siteLocationId") = site, change("storageZone") = ""
		for i = 0:1:lots.%Size() - 1 { set change("storageZone", lots.%Get(i).uid) = lots.%Get(i).storageZone }
		do ..Copy("ProductInventory", "siteLocationId = ?", $listbuild(original), copy, .change)
		kill change
		set change("destinationLocationId") = site
		set due = "destinationLocationId = ? AND actualTimeOfArrival IS NULL AND estimatedTimeOfArrival >= ? AND estimatedTimeOfArrival <= ?"
		set hours = $listbuild(original, ##class(HGuard.Humidity.Clock).ToOdbc(timeline.first), ##class(HGuard.Humidity.Clock).ToOdbc(timeline.last))
		do ..Copy("SupplyShipment", due, hours, copy, .change, .shipments)
		set shipment = ""
		for {
			set shipment = $order(shipments(shipment))
			quit:shipment=""
			kill change
			set change("supplyShipmentId") = shipment_"."_copy, change("receivingZone") = ""
			do ..Copy("SupplyShipmentLine", "supplyShipmentId = ?", $listbuild(shipment), copy, .change)
		}
		// the field history of a copied lot starts like the original's, with its first place
		for i = 0:1:lots.%Size() - 1 {
			set lot = lots.%Get(i)
			continue:lot.storageZone=""
			set context = {"who":"Humidity Guard setup", "channel":"Setup", "reason":("Initial position from the own dataset (data/own/lot_zones.csv): "_lot.rule_".")}
			do ##class(HGuard.Audit.Trail).Record("ProductInventory", lot.uid_"."_copy, "storageZone", "", lot.storageZone, context)
		}
		do ##class(HGuard.Audit.Trail).Known(copy)
		tcommit
	} catch ex {
		set sc = ex.AsStatus()
		if $tlevel > level trollback 1
	}
	lock -^HGuard.AuditSnap
	quit sc
}

/// Copy the records of an SCO object that a condition selects. <var>change</var>(property) = value says what is
/// different in every copy, <var>change</var>(property, uid) in the copy of one record; <var>uids</var> returns the
/// uids of the originals.
ClassMethod Copy(object As %String, where As %String, values As %List, copy As %Integer, ByRef change, Output uids) [ Private ]
{
	kill uids
	set args = $listlength(values)
	for i = 1:1:args set args(i) = $list(values, i)
	// in ODBC mode, so that times compare as text whatever their logical form
	set statement = ##class(%SQL.Statement).%New(1)
	$$$ThrowOnError(statement.%Prepare("SELECT ID, uid FROM SC_Data."_object_" WHERE "_where))
	set rs = statement.%Execute(args...)
	if rs.%SQLCODE < 0 $$$ThrowStatus($$$ERROR($$$GeneralError, "Copy of "_object_": SQLCODE "_rs.%SQLCODE_" "_rs.%Message))
	while rs.%Next() {
		set uids(rs.%Get("uid")) = rs.%Get("ID")
	}
	set uid = ""
	for {
		set uid = $order(uids(uid), 1, id)
		quit:uid=""
		set record = $classmethod("SC.Data."_object, "%OpenId", id).%ConstructClone(0)
		set record.uid = uid_"."_copy, property = ""
		for {
			set property = $order(change(property), 1, value)
			quit:property=""
			set $property(record, property) = $get(change(property, uid), value)
		}
		$$$ThrowOnError(record.%Save())
	}
}

/// Remove copies beyond <var>limit</var>, the ones not used for the longest time first, but none whose visitor has
/// clicked within the last <var>away</var> seconds.
ClassMethod Keep(limit As %Integer, away As %Integer = 0)
{
	lock +^HGuard.State("keep"):60
	while ..Count() > limit {
		set oldest = ..Oldest(.used)
		quit:oldest=""
		quit:(away && ((..Now() - used) <= away))
		do ..Remove(oldest)
	}
	lock -^HGuard.State("keep")
}

/// Remove a copy from SCO. Its damp windows stay, marked Reset, so that SCO closes an issue that is still open.
ClassMethod Remove(copy As %Integer)
{
	set site = ##class(HGuard.Setup).#SITE_"."_copy, id = $listget($get(^HGuard.State("copy", copy)), 1), like = "%."_copy
	// first of all it no longer belongs to its visitor: who comes back now gets a new one, not a half-removed one
	if (id '= "") && ($get(^HGuard.State("visitor", id)) = copy) kill ^HGuard.State("visitor", id)
	do ##class(HGuard.Humidity.Windows).ResetSite(site)
	lock +^HGuard.AuditSnap:30
	for table = "SC_Data.SupplyShipmentLine", "SC_Data.SupplyShipment", "SC_Data.ProductInventory", "SC_Data.Location", "HGuard_Audit.FieldChange" {
		set column = $select(table [ "Audit":"ObjectId", 1:"uid")
		set rs = ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM "_table_" WHERE "_column_" LIKE ?", like)
		if rs.%SQLCODE < 0 do ..Log("copy "_copy_" of the warehouse: DELETE FROM "_table_": SQLCODE "_rs.%SQLCODE_" "_rs.%Message)
	}
	do ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM HGuard_Humidity.Outlook WHERE SiteId = ?", site)
	do ##class(HGuard.Audit.Trail).Forget(copy)
	lock -^HGuard.AuditSnap
	kill ^HGuard.State("copy", copy)
}

/// A line in messages.log.
ClassMethod Log(message As %String) [ Private ]
{
	try { do ##class(%SYS.System).WriteToConsoleLog("Humidity Guard: "_message, 0, 1) } catch {}
}

}
