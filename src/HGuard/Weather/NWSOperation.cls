Include Ensemble

/// Business operation for the US National Weather Service (api.weather.gov, free and keyless, a
/// User-Agent is required): the gridpoint forecast for the site, the second weather source.
/// Live mode asks /points/{lat},{lon} for the forecast grid and then reads the grid's
/// relativeHumidity, temperature and dewpoint layers; fixture mode answers with the gridpoint
/// forecast recorded on 2026-12-01 at 10:00 UTC (trimmed to those layers). The NWS has no archive,
/// so the replay does not use it.
Class HGuard.Weather.NWSOperation Extends Ens.BusinessOperation
{

Parameter ADAPTER = "EnsLib.HTTP.OutboundAdapter";

Parameter INVOCATION = "Queue";

Property UserAgent As %String(MAXLEN = 100) [ InitialExpression = "sco-humidity-guard/0.1" ];

Property FixtureFile As %String(MAXLEN = 200) [ InitialExpression = "nws-gridpoint-CTP-109-38-2026-12-01T10Z.json" ];

Parameter SETTINGS = "UserAgent:Basic,FixtureFile:Basic";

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
	if request.Mode '= "live" quit ##class(HGuard.Weather.Files).Read(..FixtureFile, "nws", "fixture", response)
	// the NWS answers with a redirect to more than four decimals, so round first
	set point = "/points/"_$fnumber(request.Latitude, "", 4)_","_$fnumber(request.Longitude, "", 4)
	set sc = ..Get(point, .body)
	if $$$ISERR(sc) quit sc
	set grid = ""
	try { set grid = {}.%FromJSON(body).properties.forecastGridData } catch {}
	if grid = "" quit $$$ERROR($$$GeneralError, "The NWS points answer has no forecastGridData")
	set path = $piece(grid, "api.weather.gov", 2)
	set sc = ..Get(path, .body)
	if $$$ISERR(sc) quit sc
	do response.Body.Write(body)
	set response.Source = "nws", response.Origin = "live", response.Location = grid
	quit $$$OK
}

Method Get(path As %String, Output body As %String) As %Status
{
	set body = ""
	set http = ##class(%Net.HttpRequest).%New()
	set http.UserAgent = ..UserAgent
	do http.SetHeader("Accept", "application/geo+json")
	set sc = ..Adapter.SendFormDataArray(.reply, "GET", http, , , path)
	if $$$ISERR(sc) quit sc
	if reply.StatusCode '= 200 quit $$$ERROR($$$GeneralError, "NWS answered HTTP "_reply.StatusCode_" for "_path)
	set body = $select($isobject(reply.Data):reply.Data.Read(3000000), 1:reply.Data)
	quit $$$OK
}

}
