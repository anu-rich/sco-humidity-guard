Include Ensemble

/// Business operation for Open-Meteo (api.open-meteo.com, no key; its free API is for non-commercial use): hourly relative
/// humidity, temperature and dew point at the site, over HTTPS with the HTTP outbound adapter.
/// <ul>
/// <li>live: calls the forecast API (one day back, three days ahead, times in UTC);</li>
/// <li>fixture: answers with the forecast recorded on 2026-12-01 at 10:00 UTC;</li>
/// <li>replay: answers with the recorded archive of the humid night of 4 to 5 December 2016.</li>
/// </ul>
/// The recorded files are in data/weather (see its README for the source and licence).
Class HGuard.Weather.OpenMeteoOperation Extends Ens.BusinessOperation
{

Parameter ADAPTER = "EnsLib.HTTP.OutboundAdapter";

Parameter INVOCATION = "Queue";

Property UserAgent As %String(MAXLEN = 100) [ InitialExpression = "sco-humidity-guard/0.1" ];

Property ForecastDays As %Integer [ InitialExpression = 3 ];

Property PastDays As %Integer [ InitialExpression = 1 ];

Property FixtureFile As %String(MAXLEN = 200) [ InitialExpression = "open-meteo-forecast-2026-12-01T10Z.json" ];

Property ArchiveFile As %String(MAXLEN = 200) [ InitialExpression = "open-meteo-archive-2016-12-03-to-06.json" ];

Parameter SETTINGS = "UserAgent:Basic,ForecastDays:Basic,PastDays:Basic,FixtureFile:Basic,ArchiveFile:Basic";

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
	if request.Mode = "replay" quit ##class(HGuard.Weather.Files).Read(..ArchiveFile, "open-meteo-archive", "replay", response)
	if request.Mode '= "live" quit ##class(HGuard.Weather.Files).Read(..FixtureFile, "open-meteo", "fixture", response)
	set url = "/v1/forecast?latitude="_request.Latitude_"&longitude="_request.Longitude_
		"&hourly=relative_humidity_2m,temperature_2m,dew_point_2m&past_days="_..PastDays_
		"&forecast_days="_..ForecastDays_"&timezone=GMT"
	set http = ##class(%Net.HttpRequest).%New()
	set http.UserAgent = ..UserAgent
	set sc = ..Adapter.SendFormDataArray(.reply, "GET", http, , , url)
	if $$$ISERR(sc) quit sc
	if reply.StatusCode '= 200 quit $$$ERROR($$$GeneralError, "Open-Meteo answered HTTP "_reply.StatusCode)
	if $isobject(reply.Data) { do response.Body.CopyFrom(reply.Data) } else { do response.Body.Write(reply.Data) }
	set response.Source = "open-meteo", response.Origin = "live", response.Location = "https://"_..Adapter.HTTPServer_url
	quit $$$OK
}

}
