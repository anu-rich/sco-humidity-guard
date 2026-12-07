/// Asks a weather operation for hourly humidity at a point.
/// Mode live calls the service; fixture and replay answer from the recorded files.
Class HGuard.Weather.ForecastRequest Extends Ens.Request
{

Property SiteId As %String(MAXLEN = 64);

Property Latitude As %String(MAXLEN = 20);

Property Longitude As %String(MAXLEN = 20);

/// live, fixture or replay
Property Mode As %String(MAXLEN = 20);

}
