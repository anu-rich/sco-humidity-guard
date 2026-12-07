Include Ensemble

/// Business operation for the Open-Meteo APIs (no key; the free API is for non-commercial use): hourly
/// relative humidity, temperature and dew point at a site, over HTTP with the HTTP outbound adapter.
/// <ul>
/// <li>a request with mode live or fixture asks the forecast API (<code>/v1/forecast</code>, one day back,
/// three days ahead, times in UTC);</li>
/// <li>a request with mode replay asks the historical weather API (<code>/v1/archive</code>) for the
/// request's StartDate to EndDate.</li>
/// </ul>
/// The adapter's server decides who answers. The production has two items of this class:
/// "HGuard Open-Meteo" calls api.open-meteo.com over HTTPS (live mode), and "HGuard Open-Meteo Mock" calls
/// the weather-mock container, which answers at the same paths with recorded responses (replay and
/// fixture modes, and the last fallback of live mode). Either way the weather reaches IRIS over HTTP.
Class HGuard.Weather.OpenMeteoOperation Extends Ens.BusinessOperation
{

Parameter ADAPTER = "EnsLib.HTTP.OutboundAdapter";

Parameter INVOCATION = "Queue";

Property UserAgent As %String(MAXLEN = 100) [ InitialExpression = "sco-humidity-guard/0.1" ];

Property ForecastDays As %Integer [ InitialExpression = 3 ];

Property PastDays As %Integer [ InitialExpression = 1 ];

/// The hourly variables asked for.
Property Hourly As %String(MAXLEN = 200) [ InitialExpression = "relative_humidity_2m,temperature_2m,dew_point_2m" ];

Parameter SETTINGS = "UserAgent:Basic,ForecastDays:Basic,PastDays:Basic,Hourly:Basic";

XData MessageMap
{
<MapItems>
<MapItem MessageType="HGuard.Weather.ForecastRequest">
<Method>Forecast</Method>
</MapItem>
</MapItems>
}

Method Forecast(request As HGuard.Weather.ForecastRequest, Output response As HGuard.Weather.ForecastResponse) As %Status
{
	set response = ##class(HGuard.Weather.ForecastResponse).%New()
	set archive = (request.Mode = "replay")
	set url = "/v1/"_$select(archive:"archive", 1:"forecast")_"?latitude="_request.Latitude_"&longitude="_request.Longitude
	if archive {
		if (request.StartDate '? 4N1"-"2N1"-"2N) || (request.EndDate '? 4N1"-"2N1"-"2N) quit $$$ERROR($$$GeneralError, "An archive request needs StartDate and EndDate (YYYY-MM-DD)")
		set url = url_"&start_date="_request.StartDate_"&end_date="_request.EndDate
	} else {
		set url = url_"&past_days="_..PastDays_"&forecast_days="_..ForecastDays
	}
	set url = url_"&hourly="_..Hourly_"&timezone=GMT"
	set http = ##class(%Net.HttpRequest).%New()
	set http.UserAgent = ..UserAgent
	set reply = "", sc = ..Adapter.SendFormDataArray(.reply, "GET", http, , , url)
	set location = ##class(HGuard.Weather.Endpoint).URL(..Adapter, url)
	set problem = ##class(HGuard.Weather.Endpoint).Problem("Open-Meteo", location, sc, reply)
	if problem '= "" quit $$$ERROR($$$GeneralError, problem)
	if $isobject(reply.Data) { do response.Body.CopyFrom(reply.Data) } else { do response.Body.Write(reply.Data) }
	set response.Source = $select(archive:"open-meteo-archive", 1:"open-meteo"), response.Origin = request.Mode, response.Location = location
	quit $$$OK
}

}
