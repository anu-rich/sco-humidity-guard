Include %occInclude

/// Extends SCO's data model through SCO's own Data Model API (<code>/api/SC/scmodel/v1</code>):
/// <ul>
/// <li>custom object <b>HumidityReading</b>: hourly relative humidity at a site or in a warehouse zone
/// (outdoor forecast or archive, NWS second source, modelled indoor humidity); SCO generates
/// SC.Data.HumidityReading and the Data API path /humidityreadings;</li>
/// <li>custom object <b>HumidityWindow</b>: one record per damp window, the record the issue KPI
/// watches (Data API path /humiditywindows);</li>
/// <li>custom attributes <b>storageZone</b> on ProductInventory (the lot's zone),
/// <b>humiditySensitivity</b> and <b>criticalHumidity</b> on Product, and <b>receivingZone</b> on
/// SupplyShipmentLine (where a delivery line is to be received).</li>
/// </ul>
/// The calls need SCO's REST API, which is only reachable once the container runs (the image build
/// has no web server), so this runs from the container start hook. Every step checks first and is
/// harmless to repeat. Data-model descriptions keep to SCO's allowed characters (no dash, colon or
/// percent sign).
Class HGuard.SCO.Model
{

/// The custom object definition sent to POST /scmodel/v1/objects.
ClassMethod ReadingObject() As %DynamicObject
{
	quit {
		"objectName":"HumidityReading",
		"description":"Hourly relative humidity at a site or in a warehouse zone, from a forecast, an archive or the indoor model",
		"attributes":[
			{"name":"locationId","dataType":"String","maxLength":64,"required":1,"description":"SCO location uid"},
			{"name":"zoneId","dataType":"String","maxLength":16,"required":0,"description":"Warehouse zone, empty for outdoor air"},
			{"name":"observedAt","dataType":"DateTime","required":1,"description":"Start of the hour in UTC"},
			{"name":"relativeHumidity","dataType":"Numeric","required":1,"description":"Relative humidity in percent"},
			{"name":"temperatureC","dataType":"Numeric","required":0,"description":"Air temperature in degrees Celsius"},
			{"name":"dewPointC","dataType":"Numeric","required":0,"description":"Dew point in degrees Celsius"},
			{"name":"doorOpenShare","dataType":"Numeric","required":0,"description":"Share of the hour the dock doors stood open, for indoor values"},
			{"name":"kind","dataType":"String","maxLength":16,"required":0,"description":"observed, forecast, compare or model"},
			{"name":"source","dataType":"String","maxLength":32,"required":0,"description":"Open Meteo, NWS, Open Meteo archive or indoor model"},
			{"name":"isForecast","dataType":"Boolean","required":0,"description":"True for values at or after the clock hour"},
			{"name":"runId","dataType":"String","maxLength":64,"required":0,"description":"Poll that wrote the value"}
		]
	}
}

/// The second custom object: one record per damp window at a site. The issue KPI watches these
/// records, so every damp window gets its own SCO issue, and the issue closes when its window passes or
/// drops out of the forecast.
ClassMethod WindowObject() As %DynamicObject
{
	quit {
		"objectName":"HumidityWindow",
		"description":"A run of damp hours at a site, with relative humidity at or above the alert level, as forecast",
		"attributes":[
			{"name":"locationId","dataType":"String","maxLength":64,"required":1,"description":"SCO location uid"},
			{"name":"windowStart","dataType":"DateTime","required":1,"description":"First damp hour in UTC"},
			{"name":"windowEnd","dataType":"DateTime","required":1,"description":"End of the last damp hour in UTC"},
			{"name":"hours","dataType":"Numeric","required":0,"description":"Number of damp hours"},
			{"name":"peakRelativeHumidity","dataType":"Numeric","required":0,"description":"Highest relative humidity in the window, in percent"},
			{"name":"status","dataType":"String","maxLength":16,"required":1,"description":"Ahead, Watch, Passed, Dropped or Reset"},
			{"name":"source","dataType":"String","maxLength":32,"required":0,"description":"Weather source of the latest forecast"},
			{"name":"firstSeenAt","dataType":"DateTime","required":0,"description":"Clock hour when the window was first forecast"},
			{"name":"lastSeenAt","dataType":"DateTime","required":0,"description":"Clock hour of the latest forecast that showed it"},
			{"name":"episode","dataType":"Numeric","required":0,"description":"Replay episode, raised by each reset"}
		]
	}
}

/// Custom attributes: object, name, type, max length, description.
ClassMethod Attributes() As %DynamicArray
{
	quit [
		{"object":"ProductInventory", "body":{"name":"storageZone","dataType":"String","maxLength":16,"required":0,"description":"Warehouse zone of the lot"}},
		{"object":"Product", "body":{"name":"humiditySensitivity","dataType":"String","maxLength":16,"required":0,"description":"High, Medium or Low sensitivity to damp air"}},
		{"object":"Product", "body":{"name":"criticalHumidity","dataType":"Numeric","required":0,"description":"Relative humidity in percent above which the item is at risk"}},
		{"object":"SupplyShipmentLine", "body":{"name":"receivingZone","dataType":"String","maxLength":16,"required":0,"description":"Warehouse zone where the line is to be received"}}
	]
}

/// Create what is missing. <var>log</var> returns one line per step.
ClassMethod Extend(Output log As %String) As %Status
{
	set log = "", sc = $$$OK
	try {
		for object = ..ReadingObject(), ..WindowObject() {
			set name = object.objectName
			if ##class(%Dictionary.CompiledClass).%ExistsId("SC.Data."_name) {
				set log = log_"custom object "_name_" exists; "
				continue
			}
			set code = ##class(HGuard.Util.SCORest).Call("POST", ..Prefix()_"/scmodel/v1/objects", object.%ToJSON(), .body, .error)
			if code '= 200 $$$ThrowStatus($$$ERROR($$$GeneralError, "POST /scmodel/v1/objects ("_name_"): HTTP "_code_" "_error_" "_$extract(body, 1, 400)))
			set log = log_"custom object "_name_" created; "
		}
		set list = ..Attributes()
		for i = 0:1:list.%Size() - 1 {
			set a = list.%Get(i), cls = "SC.Data."_a.object
			if ##class(%Dictionary.CompiledProperty).%ExistsId(cls_"||"_a.body.name) {
				set log = log_a.object_"."_a.body.name_" exists; "
				continue
			}
			set code = ##class(HGuard.Util.SCORest).Call("POST", ..Prefix()_"/scmodel/v1/attributes/"_a.object, a.body.%ToJSON(), .body, .error)
			if code '= 200 $$$ThrowStatus($$$ERROR($$$GeneralError, "POST /scmodel/v1/attributes/"_a.object_": HTTP "_code_" "_error_" "_$extract(body, 1, 400)))
			set log = log_a.object_"."_a.body.name_" added; "
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Fill the custom attributes from data/own: product sensitivity always, lot zones only where no
/// zone is set yet (so lots moved by the shift lead keep their new zone across restarts). Every value
/// that changes goes through the field-level audit trail (channel Setup).
ClassMethod LoadOwnData(Output log As %String) As %Status
{
	set sc = $$$OK, log = ""
	try {
		set dir = ##class(HGuard.Setup).Home()_"data/own/"
		set context = {"who":"Humidity Guard setup", "channel":"Setup", "reason":"Product humidity sensitivity from the own dataset (data/own/product_humidity.csv)."}
		set products = ##class(HGuard.Zone.Zone).ReadCsv(dir_"product_humidity.csv"), n = 0
		for i = 0:1:products.%Size() - 1 {
			set p = products.%Get(i)
			$$$ThrowOnError(##class(HGuard.Audit.Trail).Change("Product", p.productId, "humiditySensitivity", p.humiditySensitivity, "sql", context, .one))
			set changed = one.changed
			$$$ThrowOnError(##class(HGuard.Audit.Trail).Change("Product", p.productId, "criticalHumidity", +p.criticalRelativeHumidity, "sql", context, .one))
			set n = n + (changed || one.changed)
		}
		set log = log_n_" products given their humidity sensitivity; "
		set lots = ##class(HGuard.Zone.Zone).ReadCsv(dir_"lot_zones.csv"), n = 0
		for i = 0:1:lots.%Size() - 1 {
			set l = lots.%Get(i)
			continue:l.storageZone=""
			continue:##class(HGuard.Audit.Trail).Value("ProductInventory", "storageZone", l.uid)'=""
			set context.reason = "Initial position from the own dataset (data/own/lot_zones.csv): "_l.rule_"."
			$$$ThrowOnError(##class(HGuard.Audit.Trail).Change("ProductInventory", l.uid, "storageZone", l.storageZone, "sql", context, .one))
			set n = n + one.changed
		}
		set log = log_n_" lots placed in zones"
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Start the replay's warehouse again: every lot back in its zone from data/own/lot_zones.csv and no
/// receiving zone on any delivery line. Each change is recorded in the field-level audit trail
/// (channel Replay reset, user <var>who</var>). <var>site</var> names a visitor's copy of the warehouse; without it
/// the original starts again.
ClassMethod ResetLots(who As %String = "", Output log As %String, site As %String = "") As %Status
{
	set sc = $$$OK, log = "", moved = 0, cleared = 0, copy = ##class(HGuard.Visitor.Warehouse).Number(site), mark = $select(copy:"."_copy, 1:"")
	try {
		set context = {"who":(who), "channel":"Replay reset", "reason":"The replay was started again: the lot goes back to its position in the own dataset (data/own/lot_zones.csv)."}
		set lots = ##class(HGuard.Zone.Zone).ReadCsv(##class(HGuard.Setup).Home()_"data/own/lot_zones.csv")
		for i = 0:1:lots.%Size() - 1 {
			set l = lots.%Get(i)
			continue:l.storageZone=""
			$$$ThrowOnError(##class(HGuard.Audit.Trail).Change("ProductInventory", l.uid_mark, "storageZone", l.storageZone, "sql", context, .one))
			set moved = moved + one.changed
		}
		set context.reason = "The replay was started again: the delivery line no longer has a receiving zone."
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.SupplyShipmentLine WHERE receivingZone IS NOT NULL")
		if rs.%SQLCODE < 0 $$$ThrowStatus($$$ERROR($$$GeneralError, "SupplyShipmentLine: SQLCODE "_rs.%SQLCODE_" "_rs.%Message))
		while rs.%Next() {
			continue:##class(HGuard.Visitor.Warehouse).Number(rs.uid)'=copy
			$$$ThrowOnError(##class(HGuard.Audit.Trail).Change("SupplyShipmentLine", rs.uid, "receivingZone", "", "sql", context, .one))
			set cleared = cleared + one.changed
		}
		set log = moved_" lots moved back; "_cleared_" receiving zones cleared"
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

ClassMethod Prefix() As %String
{
	quit ##class(HGuard.Util.SCORest).Prefix()
}

}
