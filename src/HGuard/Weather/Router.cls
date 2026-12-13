Include Ensemble

/// Business process: one humidity poll for a site. Every source is asked over HTTP through an
/// operation; which one depends on the mode:
/// <ol>
/// <li>replay: the recorded night from Open-Meteo's historical weather API, served by the weather mock
/// ("HGuard Open-Meteo Mock"), moved to the as-of week;</li>
/// <li>fixture: the forecasts recorded on 2026-12-01, served by the weather mock ("HGuard Open-Meteo
/// Mock" first, "HGuard NWS Mock" second);</li>
/// <li>live: the real services ("HGuard Open-Meteo" first, "HGuard NWS" second); when neither answers,
/// the recorded forecast from the weather mock, with a note saying so;</li>
/// <li>then <class>HGuard.Humidity.Engine</class> writes the readings (DTL into SCO's HumidityReading),
/// updates the damp windows and the cubes.</li>
/// </ol>
/// When Open-Meteo fails in fixture or live mode, the NWS forecast is used and the note says why.
Class HGuard.Weather.Router Extends Ens.BusinessProcess
{

Property OpenMeteo As Ens.DataType.ConfigName [ InitialExpression = "HGuard Open-Meteo" ];

Property NWS As Ens.DataType.ConfigName [ InitialExpression = "HGuard NWS" ];

Property OpenMeteoMock As Ens.DataType.ConfigName [ InitialExpression = "HGuard Open-Meteo Mock" ];

Property NWSMock As Ens.DataType.ConfigName [ InitialExpression = "HGuard NWS Mock" ];

Property TimeoutSeconds As %Integer [ InitialExpression = 40 ];

Parameter SETTINGS = "OpenMeteo:Basic,NWS:Basic,OpenMeteoMock:Basic,NWSMock:Basic,TimeoutSeconds:Basic";

Method OnRequest(request As HGuard.Weather.PollRequest, Output response As HGuard.Weather.PollResponse) As %Status
{
	set sc = $$$OK, mode = "", firstSource = 0, source = "", endpoint = "", problem = "", hasData = 0
	try {
		set response = ##class(HGuard.Weather.PollResponse).%New()
		set site = $select(request.SiteId '= "":request.SiteId, 1:"LOC-WARE-001")
		set mode = ##class(HGuard.Humidity.Clock).Mode(), now = ##class(HGuard.Humidity.Clock).Now(site)
		set response.Mode = mode, response.Clock = now
		set ask = ##class(HGuard.Weather.ForecastRequest).%New()
		set ask.SiteId = site, ask.Mode = mode
		do ..Geo(site, .lat, .lon)
		set ask.Latitude = lat, ask.Longitude = lon
		set primary = "", compare = "", source = "", note = "", endpoint = ""
		if mode = "replay" {
			set range = {}.%FromJSON(##class(HGuard.Humidity.Py).ReplayRange())
			set ask.StartDate = range.start, ask.EndDate = range.end
			$$$ThrowOnError(..SendRequestSync(..OpenMeteoMock, ask, .answer, ..TimeoutSeconds))
			set primary = ##class(HGuard.Humidity.Py).ReplayPoints(..Text(answer), ##class(HGuard.AsOf).Date())
			set source = "open-meteo archive", endpoint = answer.Location, firstSource = 1
		} else {
			set live = (mode = "live")
			set scOM = ..SendRequestSync($select(live:..OpenMeteo, 1:..OpenMeteoMock), ask, .om, ..TimeoutSeconds)
			if $$$ISOK(scOM) && $isobject($get(om)) && (..Text(om) '= "") {
				set primary = ##class(HGuard.Humidity.Py).ParseOpenMeteo(..Text(om))
				set source = $select(live:"open-meteo", 1:"open-meteo fixture"), endpoint = om.Location, firstSource = 1
			} else {
				set problem = "Open-Meteo: "_..Why(scOM)
			}
			set scNWS = ..SendRequestSync($select(live:..NWS, 1:..NWSMock), ask, .nws, ..TimeoutSeconds)
			if $$$ISOK(scNWS) && $isobject($get(nws)) && (..Text(nws) '= "") {
				set compare = ##class(HGuard.Humidity.Py).ParseNWS(..Text(nws))
			}
			if (primary = "") && (compare '= "") {
				set primary = compare, compare = "", source = $select(live:"nws", 1:"nws fixture"), endpoint = nws.Location
				set note = "Open-Meteo did not answer ("_..Why(scOM)_"); the NWS forecast is used."
			}
			if (primary = "") && live {
				set ask.Mode = "fixture"
				set scRecorded = ..SendRequestSync(..OpenMeteoMock, ask, .recorded, ..TimeoutSeconds)
				if $$$ISOK(scRecorded) && $isobject($get(recorded)) && (..Text(recorded) '= "") {
					set primary = ##class(HGuard.Humidity.Py).ParseOpenMeteo(..Text(recorded))
					set source = "open-meteo fixture", endpoint = recorded.Location
					set note = "Neither Open-Meteo nor the NWS answered; the forecast recorded on 2026-12-01 is used, from the weather mock."
				}
			}
			if primary = "" {
				$$$ThrowStatus($$$ERROR($$$GeneralError, "No weather source answered. Open-Meteo: "_..Why(scOM)_" NWS: "_..Why(scNWS)))
			}
		}
		set hasData = 1
		set result = ##class(HGuard.Humidity.Engine).Apply(site, mode, now, primary, source, compare, note, endpoint)
		set response.Level = result.level, response.Source = source, response.Note = note
		set response.Readings = result.readings, response.WindowUid = result.windowUid
		$$$LOGINFO("Poll "_mode_" at "_now_": "_result.level_" from "_source_" ("_endpoint_"), "_result.readings_" readings"_$select(note '= "":"; "_note, 1:""))
	} catch ex {
		set sc = ex.AsStatus()
		set problem = $select(problem '= "":problem_"; ", 1:"")_$system.Status.GetErrorText(sc)
	}
	// the feed's health: every poll, and whether the mode's first source answered
	do ##class(HGuard.Feed.Health).Record(mode, request.Reason, firstSource, hasData, source, endpoint, problem)
	quit sc
}

/// The body of a weather answer as text.
ClassMethod Text(answer As HGuard.Weather.ForecastResponse) As %String
{
	if '$isobject(answer) || '$isobject(answer.Body) quit ""
	do answer.Body.Rewind()
	quit answer.Body.Read(3600000)
}

/// The error text of a failed call, shortened for a note.
ClassMethod Why(sc As %Status) As %String
{
	if $$$ISOK(sc) quit "no data"
	quit $extract($system.Status.GetErrorText(sc), 1, 300)
}

/// Latitude and longitude of an SCO location.
ClassMethod Geo(site As %String, Output lat As %String, Output lon As %String)
{
	set lat = "40.26407", lon = "-76.79541"
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT latitude, longitude FROM SC_Data.Location WHERE uid = ?", site)
	if (rs.%SQLCODE = 0) && rs.%Next() && (rs.latitude '= "") set lat = $zstrip(rs.latitude, "<>W"), lon = $zstrip(rs.longitude, "<>W")
}

}
