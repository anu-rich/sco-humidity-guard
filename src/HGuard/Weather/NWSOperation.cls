Include Ensemble

/// Business operation for the US National Weather Service API (free and keyless; a User-Agent is
/// required): the gridpoint forecast for the site, the second weather source. It asks
/// <code>/points/{lat},{lon}</code> for the site's forecast grid, then reads the grid's
/// relativeHumidity, temperature and dewpoint layers from <code>/gridpoints/{office}/{x},{y}</code>.
/// <p>The adapter's server decides who answers. The production has two items of this class: "HGuard
/// NWS" calls api.weather.gov over HTTPS (live mode), and "HGuard NWS Mock" calls the weather-mock
/// container, which answers at the same paths with responses recorded from the NWS (fixture mode). The
/// NWS has no archive, so the replay does not use it.</p>
Class HGuard.Weather.NWSOperation Extends Ens.BusinessOperation
{

Parameter ADAPTER = "EnsLib.HTTP.OutboundAdapter";

Parameter INVOCATION = "Queue";

Property UserAgent As %String(MAXLEN = 100) [ InitialExpression = "sco-humidity-guard/0.1" ];

Parameter SETTINGS = "UserAgent:Basic";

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
	// the NWS answers with a redirect to more than four decimals, so round first
	set point = "/points/"_$fnumber(request.Latitude, "", 4)_","_$fnumber(request.Longitude, "", 4)
	set sc = ..Get(point, .body)
	if $$$ISERR(sc) quit sc
	set grid = ""
	try { set grid = {}.%FromJSON(body).properties.forecastGridData } catch {}
	if grid = "" quit $$$ERROR($$$GeneralError, "The NWS points answer has no forecastGridData")
	// the grid URL names api.weather.gov; its path is asked from the server this item is set up for
	set path = $piece(grid, "api.weather.gov", 2)
	if $extract(path) '= "/" quit $$$ERROR($$$GeneralError, "Unexpected NWS grid URL: "_grid)
	set sc = ..Get(path, .body, .location)
	if $$$ISERR(sc) quit sc
	do response.Body.Write(body)
	set response.Source = "nws", response.Origin = request.Mode, response.Location = location
	quit $$$OK
}

Method Get(path As %String, Output body As %String, Output location As %String) As %Status
{
	set body = ""
	set http = ##class(%Net.HttpRequest).%New()
	set http.UserAgent = ..UserAgent
	do http.SetHeader("Accept", "application/geo+json")
	set reply = "", sc = ..Adapter.SendFormDataArray(.reply, "GET", http, , , path)
	set location = ##class(HGuard.Weather.Endpoint).URL(..Adapter, path)
	set problem = ##class(HGuard.Weather.Endpoint).Problem("The NWS", location, sc, reply)
	if problem '= "" quit $$$ERROR($$$GeneralError, problem)
	set body = $select($isobject(reply.Data):reply.Data.Read(3000000), 1:reply.Data)
	quit $$$OK
}

}
