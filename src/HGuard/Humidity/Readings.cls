Include %occInclude

/// Writes hourly readings into SCO's custom object HumidityReading and reads them back for the page.
/// Each value goes through the DTL HGuard.Weather.PointToReading (source HGuard.Weather.HourlyPoint,
/// target SC.Data.HumidityReading). The DTL and SC.Data.HumidityReading only exist once the container
/// has created the custom object, so they are reached by name at run time.
/// <p>A visitor's copy of the warehouse (<class>HGuard.Visitor.Warehouse</class>) has no readings of its own: the night is
/// the same, so it is given the original's.</p>
Class HGuard.Humidity.Readings
{

Parameter DTL = "HGuard.Weather.PointToReading";

/// Replace the readings of a site with those of one poll. <var>outdoor</var>, <var>compare</var> and
/// <var>indoor</var> are dynamic arrays of points (see python/hguard_weather.py and hguard_indoor.py).
/// Outdoor values before the clock hour are "observed", the others "forecast"; the second source is
/// "compare"; indoor values are always "model" (modelled, not measured; isForecast tells past from
/// future). Returns the number of readings written.
ClassMethod Replace(site As %String, now As %String, runId As %String, outdoor As %DynamicArray, source As %String, compare As %DynamicArray, indoor As %DynamicArray) As %Integer
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM SC_Data.HumidityReading WHERE locationId = ?", site)
	if rs.%SQLCODE < 0 $$$ThrowStatus($$$ERROR($$$GeneralError, "DELETE readings: SQLCODE "_rs.%SQLCODE_" "_rs.%Message))
	set count = 0
	set iter = outdoor.%GetIterator()
	while iter.%GetNext(.k, .p) {
		continue:p.rh=""
		set future = (p.time ] now) || (p.time = now)
		set count = count + ..Write(site, "", p, $select(future:"forecast", 1:"observed"), source, future, runId)
	}
	if $isobject(compare) {
		set iter = compare.%GetIterator()
		while iter.%GetNext(.k, .p) {
			continue:p.rh=""
			set future = (p.time ] now) || (p.time = now)
			set count = count + ..Write(site, "", p, "compare", "nws", future, runId)
		}
	}
	set iter = indoor.%GetIterator()
	while iter.%GetNext(.k, .r) {
		set future = (r.time ] now) || (r.time = now)
		set p = {"time":(r.time), "rh":(r.rh), "doorShare":(r.doorShare)}
		set count = count + ..Write(site, r.zoneId, p, "model", "indoor model", future, runId)
	}
	quit count
}

/// One reading through the DTL into SC.Data.HumidityReading. Returns 1.
ClassMethod Write(site As %String, zone As %String, p As %DynamicObject, kind As %String, source As %String, future As %Boolean, runId As %String) As %Integer
{
	set point = ##class(HGuard.Weather.HourlyPoint).%New()
	set point.Uid = site_"-"_$select(zone = "":"OUT", 1:zone)_"-"_kind_"-"_$translate($extract(p.time, 1, 13), "-T:", "")
	set point.LocationId = site, point.ZoneId = zone, point.ObservedAt = ##class(HGuard.Humidity.Clock).ToOdbc(p.time)
	set point.RelativeHumidity = p.rh, point.TemperatureC = p.temp, point.DewPointC = p.dew, point.DoorOpenShare = p.doorShare
	set point.Kind = kind, point.Source = source, point.IsForecast = future, point.RunId = runId
	$$$ThrowOnError($classmethod(..#DTL, "Transform", point, .reading))
	$$$ThrowOnError(reading.%Save())
	quit 1
}

/// Hourly series of a site for the page: outdoor (by kind) and each zone, between two UTC hours.
ClassMethod Series(site As %String, from As %String, to As %String) As %DynamicObject
{
	set out = {"outdoor":[], "compare":[], "zones":{}}
	set sql = "SELECT zoneId, kind, observedAt, relativeHumidity, doorOpenShare FROM SC_Data.HumidityReading WHERE locationId = ? AND observedAt >= ? AND observedAt < ? ORDER BY zoneId, observedAt"
	set rs = ##class(%SQL.Statement).%ExecDirect(, sql, ##class(HGuard.Visitor.Warehouse).Original(site), ##class(HGuard.Humidity.Clock).ToOdbc(from), ##class(HGuard.Humidity.Clock).ToOdbc(to))
	if rs.%SQLCODE < 0 quit out
	while rs.%Next() {
		set t = ..ToUtc(rs.observedAt), kind = rs.kind, zone = rs.zoneId
		set item = {"time":(t), "rh":(+rs.relativeHumidity), "kind":(kind)}
		if zone = "" {
			if kind = "compare" { do out.compare.%Push(item) } else { do out.outdoor.%Push(item) }
		} else {
			if 'out.zones.%IsDefined(zone) do out.zones.%Set(zone, [])
			do item.%Set("doorShare", +rs.doorOpenShare, "number")
			do out.zones.%Get(zone).%Push(item)
		}
	}
	quit out
}

/// Outdoor humidity of a site in [from, to), observed and forecast by the first source: [{time, rh}].
ClassMethod Outdoor(site As %String, from As %String, to As %String) As %DynamicArray
{
	set out = []
	set sql = "SELECT observedAt, relativeHumidity FROM SC_Data.HumidityReading WHERE locationId = ? AND kind IN ('observed', 'forecast') AND observedAt >= ? AND observedAt < ? ORDER BY observedAt"
	set rs = ##class(%SQL.Statement).%ExecDirect(, sql, ##class(HGuard.Visitor.Warehouse).Original(site), ##class(HGuard.Humidity.Clock).ToOdbc(from), ##class(HGuard.Humidity.Clock).ToOdbc(to))
	if rs.%SQLCODE < 0 quit out
	while rs.%Next() { do out.%Push({"time":(..ToUtc(rs.observedAt)), "rh":(+rs.relativeHumidity)}) }
	quit out
}

/// Modelled indoor readings of a site in [from, to) as the JSON array hguard_indoor expects.
ClassMethod Indoor(site As %String, from As %String, to As %String) As %DynamicArray
{
	set out = []
	set sql = "SELECT zoneId, observedAt, relativeHumidity, doorOpenShare FROM SC_Data.HumidityReading WHERE locationId = ? AND kind = 'model' AND observedAt >= ? AND observedAt < ?"
	set rs = ##class(%SQL.Statement).%ExecDirect(, sql, ##class(HGuard.Visitor.Warehouse).Original(site), ##class(HGuard.Humidity.Clock).ToOdbc(from), ##class(HGuard.Humidity.Clock).ToOdbc(to))
	if rs.%SQLCODE < 0 quit out
	while rs.%Next() {
		do out.%Push({"zoneId":(rs.zoneId), "time":(..ToUtc(rs.observedAt)), "rh":(+rs.relativeHumidity), "doorShare":(+rs.doorOpenShare)})
	}
	quit out
}

/// Stored DateTime (ODBC text) -> UTC text YYYY-MM-DDTHH:00:00Z.
ClassMethod ToUtc(value As %String) As %String
{
	quit $extract(value, 1, 10)_"T"_$extract(value, 12, 13)_":00:00Z"
}

}
