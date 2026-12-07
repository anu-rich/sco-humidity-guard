Include Ensemble

/// Business process: one humidity poll for a site.
/// <ol>
/// <li>replay: the recorded night from the Open-Meteo operation, moved to the as-of week;</li>
/// <li>live and fixture: Open-Meteo first and the NWS second; when Open-Meteo fails the NWS forecast
/// is used, and when both fail (live) the recorded forecast is used, with a note saying so;</li>
/// <li>then <class>HGuard.Humidity.Engine</class> writes the readings (DTL into SCO's HumidityReading),
/// updates the damp windows and the cubes.</li>
/// </ol>
Class HGuard.Weather.Router Extends Ens.BusinessProcess
{

Property OpenMeteo As Ens.DataType.ConfigName [ InitialExpression = "HGuard Open-Meteo" ];

Property NWS As Ens.DataType.ConfigName [ InitialExpression = "HGuard NWS" ];

Property TimeoutSeconds As %Integer [ InitialExpression = 40 ];

Parameter SETTINGS = "OpenMeteo:Basic,NWS:Basic,TimeoutSeconds:Basic";

Method OnRequest(request As HGuard.Weather.PollRequest, Output response As HGuard.Weather.PollResponse) As %Status
{
	set sc = $$$OK
	try {
		set response = ##class(HGuard.Weather.PollResponse).%New()
		set site = $select(request.SiteId '= "":request.SiteId, 1:"LOC-WARE-001")
		set mode = ##class(HGuard.Humidity.Clock).Mode(), now = ##class(HGuard.Humidity.Clock).Now()
		set response.Mode = mode, response.Clock = now
		set ask = ##class(HGuard.Weather.ForecastRequest).%New()
		set ask.SiteId = site, ask.Mode = mode
		do ..Geo(site, .lat, .lon)
		set ask.Latitude = lat, ask.Longitude = lon
		set primary = "", compare = "", source = "", note = ""
		if mode = "replay" {
			$$$ThrowOnError(..SendRequestSync(..OpenMeteo, ask, .answer, ..TimeoutSeconds))
			set primary = ##class(HGuard.Humidity.Py).ReplayPoints(..Text(answer), ##class(HGuard.AsOf).Date())
			set source = "open-meteo archive"
		} else {
			set scOM = ..SendRequestSync(..OpenMeteo, ask, .om, ..TimeoutSeconds)
			if $$$ISOK(scOM) && $isobject($get(om)) && (..Text(om) '= "") {
				set primary = ##class(HGuard.Humidity.Py).ParseOpenMeteo(..Text(om))
				set source = $select(om.Origin = "live":"open-meteo", 1:"open-meteo fixture")
			}
			set scNWS = ..SendRequestSync(..NWS, ask, .nws, ..TimeoutSeconds)
			if $$$ISOK(scNWS) && $isobject($get(nws)) && (..Text(nws) '= "") {
				set compare = ##class(HGuard.Humidity.Py).ParseNWS(..Text(nws))
			}
			if (primary = "") && (compare '= "") {
				set primary = compare, compare = "", source = $select(mode = "live":"nws", 1:"nws fixture")
				set note = "Open-Meteo did not answer ("_$extract($system.Status.GetErrorText(scOM), 1, 200)_"); the NWS forecast is used."
			}
			if primary = "" {
				set ask.Mode = "fixture"
				$$$ThrowOnError(..SendRequestSync(..OpenMeteo, ask, .fallback, ..TimeoutSeconds))
				set primary = ##class(HGuard.Humidity.Py).ParseOpenMeteo(..Text(fallback)), source = "open-meteo fixture"
				set note = "Neither Open-Meteo nor the NWS answered; the forecast recorded on 2026-12-01 is used."
			}
		}
		set result = ##class(HGuard.Humidity.Engine).Apply(site, mode, now, primary, source, compare, note)
		set response.Level = result.level, response.Source = source, response.Note = note
		set response.Readings = result.readings, response.WindowUid = result.windowUid
		$$$LOGINFO("Poll "_mode_" at "_now_": "_result.level_" from "_source_", "_result.readings_" readings"_$select(note '= "":"; "_note, 1:""))
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// The body of a weather answer as text.
ClassMethod Text(answer As HGuard.Weather.ForecastResponse) As %String
{
	if '$isobject(answer) || '$isobject(answer.Body) quit ""
	do answer.Body.Rewind()
	quit answer.Body.Read(3600000)
}

/// Latitude and longitude of an SCO location.
ClassMethod Geo(site As %String, Output lat As %String, Output lon As %String)
{
	set lat = "40.26407", lon = "-76.79541"
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT latitude, longitude FROM SC_Data.Location WHERE uid = ?", site)
	if (rs.%SQLCODE = 0) && rs.%Next() && (rs.latitude '= "") set lat = $zstrip(rs.latitude, "<>W"), lon = $zstrip(rs.longitude, "<>W")
}

}
