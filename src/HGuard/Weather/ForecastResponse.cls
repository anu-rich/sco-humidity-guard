/// The raw answer of a weather service or of the weather mock, as JSON text.
Class HGuard.Weather.ForecastResponse Extends Ens.Response
{

/// open-meteo, open-meteo-archive or nws
Property Source As %String(MAXLEN = 40);

/// The mode of the request: live, fixture or replay.
Property Origin As %String(MAXLEN = 20);

/// The URL called.
Property Location As %String(MAXLEN = 1000);

Property Body As %Stream.GlobalCharacter;

}
