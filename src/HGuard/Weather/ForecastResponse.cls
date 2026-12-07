/// The raw answer of a weather service (or of a recorded file), as JSON text.
Class HGuard.Weather.ForecastResponse Extends Ens.Response
{

/// open-meteo, open-meteo-archive or nws
Property Source As %String(MAXLEN = 40);

/// live, fixture or replay
Property Origin As %String(MAXLEN = 20);

/// The URL called, or the recorded file read.
Property Location As %String(MAXLEN = 1000);

Property Body As %Stream.GlobalCharacter;

}
