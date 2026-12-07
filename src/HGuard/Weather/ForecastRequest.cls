/// Asks a weather operation for hourly humidity at a point. Mode replay asks Open-Meteo's historical
/// weather API for StartDate to EndDate; live and fixture ask the forecast APIs. Which server answers
/// (the real service or the weather mock) is decided by the production item the router sends it to.
Class HGuard.Weather.ForecastRequest Extends Ens.Request
{

Property SiteId As %String(MAXLEN = 64);

Property Latitude As %String(MAXLEN = 20);

Property Longitude As %String(MAXLEN = 20);

/// live, fixture or replay
Property Mode As %String(MAXLEN = 20);

/// First day of an archive request (YYYY-MM-DD), replay only.
Property StartDate As %String(MAXLEN = 10);

/// Last day of an archive request (YYYY-MM-DD), replay only.
Property EndDate As %String(MAXLEN = 10);

}
