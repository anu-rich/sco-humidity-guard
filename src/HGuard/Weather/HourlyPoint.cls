/// One hourly humidity value on its way into SCO: the source of the DTL
/// HGuard.Weather.PointToReading, whose target is SCO's custom object HumidityReading.
Class HGuard.Weather.HourlyPoint Extends Ens.Request
{

Property Uid As %String(MAXLEN = 128);

Property LocationId As %String(MAXLEN = 64);

/// Empty for outdoor air.
Property ZoneId As %String(MAXLEN = 16);

/// UTC, ODBC format (YYYY-MM-DD HH:MM:SS).
Property ObservedAt As %String(MAXLEN = 30);

Property RelativeHumidity As %Numeric(SCALE = 2);

Property TemperatureC As %Numeric(SCALE = 2);

Property DewPointC As %Numeric(SCALE = 2);

Property DoorOpenShare As %Numeric(SCALE = 3);

/// observed, forecast, compare or model
Property Kind As %String(MAXLEN = 16);

Property Source As %String(MAXLEN = 32);

Property IsForecast As %Boolean;

Property RunId As %String(MAXLEN = 64);

}
