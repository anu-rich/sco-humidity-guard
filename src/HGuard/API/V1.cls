Include %occInclude

/// REST API v1, under /hguard/api/v1. All answers are JSON; errors look like
/// {"error":{"status":400,"message":"..."}}.
/// <table>
/// <tr><td>GET /health</td><td>application, version, as-of date, dataset and startup state</td></tr>
/// <tr><td>GET /as-of</td><td>the as-of setting and the date in effect</td></tr>
/// <tr><td>PUT /as-of</td><td>change it: {"value":"2026-12-20"} or {"value":"today"}; dependent cubes are rebuilt</td></tr>
/// <tr><td>GET /dataset</td><td>rows per SC_Data table, expected (from the files) and present</td></tr>
/// <tr><td>GET /inventory/expiry[?asOf=YYYY-MM-DD]</td><td>lots and units by expiry status</td></tr>
/// <tr><td>GET /python[?asOf=YYYY-MM-DD]</td><td>Embedded Python facts and a shelf-life summary computed in Python</td></tr>
/// <tr><td>/humidity/...</td><td>the humidity product, see <class>HGuard.API.Humidity</class></td></tr>
/// <tr><td>/audit/...</td><td>the field-level audit trail, see <class>HGuard.API.Audit</class></td></tr>
/// <tr><td>/feed/...</td><td>the weather feed's health and the production's errors by type, see <class>HGuard.API.Feed</class></td></tr>
/// </table>
Class HGuard.API.V1 Extends HGuard.API.Base
{

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/health" Method="GET" Call="Health"/>
<Route Url="/as-of" Method="GET" Call="GetAsOf"/>
<Route Url="/as-of" Method="PUT" Call="PutAsOf"/>
<Route Url="/dataset" Method="GET" Call="Dataset"/>
<Route Url="/inventory/expiry" Method="GET" Call="InventoryExpiry"/>
<Route Url="/python" Method="GET" Call="Python"/>
<Route Url="/humidity" Method="GET" Call="HGuard.API.Humidity:State"/>
<Map Prefix="/humidity" Forward="HGuard.API.Humidity"/>
<Map Prefix="/audit" Forward="HGuard.API.Audit"/>
<Route Url="/feed" Method="GET" Call="HGuard.API.Feed:State"/>
<Map Prefix="/feed" Forward="HGuard.API.Feed"/>
</Routes>
}

ClassMethod Health() As %Status
{
	set dataset = ..DatasetState()
	set ready = $get(^HGuard.State("ready"))
	set startup = {"finishedAt":(ready)}
	do startup.%Set("ready", ready '= "", "boolean")
	// visitors with a warehouse of their own (setting VISITORS): how many SCO keeps at most, and how many there are
	set visitors = {"limit":(##class(HGuard.Visitor.Warehouse).Limit()), "copies":(##class(HGuard.Visitor.Warehouse).Count())}
	set reply = {
		"status":"ok",
		"application":(##class(HGuard.Setup).#APPNAME),
		"version":(##class(HGuard.Setup).#VERSION),
		"namespace":($namespace),
		"asOf":(##class(HGuard.AsOf).Date()),
		"dataset":(dataset),
		"startup":(startup),
		"visitors":(visitors),
		"ipm":(##class(HGuard.Setup).IPMState())
	}
	quit ..Reply(reply)
}

ClassMethod GetAsOf() As %Status
{
	quit ..Reply(..AsOfInfo())
}

ClassMethod PutAsOf() As %Status
{
	set body = ..Body()
	if '$isobject(body) || (body.value = "") quit ..Fail(..#HTTP400BADREQUEST, "Send {""value"":""YYYY-MM-DD""} or {""value"":""today""}")
	if ##class(HGuard.AsOf).Resolve(body.value) = "" quit ..Fail(..#HTTP400BADREQUEST, "Not a valid as-of date: "_body.value_". Use YYYY-MM-DD or today.")
	set sc = ##class(HGuard.AsOf).Set(body.value, .rebuilt)
	if $$$ISERR(sc) quit ..Fail(..#HTTP500INTERNALSERVERERROR, $system.Status.GetErrorText(sc))
	set info = ..AsOfInfo(), cubes = []
	for i = 1:1:$length(rebuilt, ",") {
		if $piece(rebuilt, ",", i) '= "" {
			do cubes.%Push($piece(rebuilt, ",", i))
		}
	}
	set info.rebuiltCubes = cubes
	quit ..Reply(info)
}

ClassMethod Dataset() As %Status
{
	set state = ..DatasetState(.tables)
	set state.tables = tables
	quit ..Reply(state)
}

/// Lots and units by expiry status. The status is computed in SQL with HGuard.AsOfExpiryStatus,
/// the same function the IRIS BI cube uses, for the as-of date or a one-off ?asOf=.
ClassMethod InventoryExpiry() As %Status
{
	set override = ..Param("asOf")
	if (override '= "") && (##class(HGuard.AsOf).Resolve(override) = "") quit ..Fail(..#HTTP400BADREQUEST, "asOf must be YYYY-MM-DD or today")
	set asOf = ##class(HGuard.AsOf).Date(override)
	set statuses = $listbuild("Expired", "TooSoonToShip", "OkToShip", "NoExpiryDate")
	set lots = {}, units = {}, ptr = 0
	while $listnext(statuses, ptr, s) {
		do lots.%Set(s, 0, "number")
		do units.%Set(s, 0, "number")
	}
	set sql = "SELECT HGuard.AsOfExpiryStatus(expirationDate, ?) AS expiryStatus, quantity FROM SC_Data.ProductInventory WHERE quantity > 0 AND siteLocationId = ?"
	set rs = ##class(%SQL.Statement).%ExecDirect(, sql, asOf, ##class(HGuard.Setup).#SITE)
	if rs.%SQLCODE < 0 quit ..Fail(..#HTTP500INTERNALSERVERERROR, rs.%Message)
	while rs.%Next() {
		set s = rs.%Get("expiryStatus")
		do lots.%Set(s, lots.%Get(s) + 1, "number")
		do units.%Set(s, units.%Get(s) + rs.%Get("quantity"), "number")
	}
	quit ..Reply({"asOf":(asOf), "shipWindowDays":(##class(HGuard.AsOf).ShipWindowDays()), "lots":(lots), "units":(units)})
}

ClassMethod Python() As %Status
{
	set override = ..Param("asOf")
	if (override '= "") && (##class(HGuard.AsOf).Resolve(override) = "") quit ..Fail(..#HTTP400BADREQUEST, "asOf must be YYYY-MM-DD or today")
	quit ..Reply({}.%FromJSON(##class(HGuard.Py).Info(override)))
}

/// The as-of setting, the date in effect and the rules derived from it.
ClassMethod AsOfInfo() As %DynamicObject
{
	set window = ##class(HGuard.AsOf).ShipWindowDays()
	set info = {
		"setting":(##class(HGuard.AsOf).Setting()),
		"date":(##class(HGuard.AsOf).Date()),
		"default":(##class(HGuard.AsOf).#DEFAULT),
		"shipWindowDays":(window),
		"rules":{
			"Expired":"0 days left or fewer",
			"TooSoonToShip":("1 to "_window_" days left"),
			"OkToShip":("more than "_window_" days left")
		}
	}
	quit info
}

/// Expected rows (from the load report) and rows present, in total and per table.
ClassMethod DatasetState(Output tables As %DynamicArray) As %DynamicObject
{
	set tables = [], rows = 0, expected = 0, complete = 1, report = ""
	try { set report = {}.%FromJSON($get(^HGuard.Config("dataset"), "{}")) } catch {}
	if $isobject(report) && $isobject(report.tables) {
		set iter = report.tables.%GetIterator()
		while iter.%GetNext(.k, .t) {
			set n = ##class(HGuard.Data.Loader).Count(t.table)
			set rows = rows + n, expected = expected + t.expected
			if n < t.expected set complete = 0
			do tables.%Push({"table":(t.table), "file":(t.file), "rows":(n), "expected":(t.expected)})
		}
	}
	set state = {"rows":(rows), "expected":(expected)}
	do state.%Set("loaded", complete && (expected > 0), "boolean")
	// where the files came from, and whether they still match the manifest
	try {
		set manifest = ##class(HGuard.Data.Download).Manifest(), checks = ##class(HGuard.Data.Download).Check(), good = 0
		for i = 0:1:checks.%Size() - 1 { set:checks.%Get(i).ok good = good + 1 }
		set state.source = {"repository":(manifest.repository), "commit":(manifest.commit), "files":(checks.%Size()), "filesMatchingSha256":(good)}
	} catch {}
	quit state
}

}
