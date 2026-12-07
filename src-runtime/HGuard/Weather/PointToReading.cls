/// Data transformation: one hourly humidity value (HGuard.Weather.HourlyPoint) into SCO's custom
/// object HumidityReading (SC.Data.HumidityReading). Compiled when the container starts, right after
/// SCO's Data Model API has created the custom object.
Class HGuard.Weather.PointToReading Extends Ens.DataTransformDTL [ DependsOn = (HGuard.Weather.HourlyPoint, SC.Data.HumidityReading) ]
{

Parameter IGNOREMISSINGSOURCE = 1;

Parameter REPORTERRORS = 1;

Parameter TREATEMPTYREPEATINGFIELDASNULL = 0;

XData DTL [ XMLNamespace = "http://www.intersystems.com/dtl" ]
{
<transform sourceClass='HGuard.Weather.HourlyPoint' targetClass='SC.Data.HumidityReading' create='new' language='objectscript' >
<assign value='source.Uid' property='target.uid' action='set' />
<assign value='source.LocationId' property='target.locationId' action='set' />
<assign value='source.ZoneId' property='target.zoneId' action='set' />
<assign value='source.ObservedAt' property='target.observedAt' action='set' />
<assign value='source.RelativeHumidity' property='target.relativeHumidity' action='set' />
<assign value='source.TemperatureC' property='target.temperatureC' action='set' />
<assign value='source.DewPointC' property='target.dewPointC' action='set' />
<assign value='source.DoorOpenShare' property='target.doorOpenShare' action='set' />
<assign value='source.Kind' property='target.kind' action='set' />
<assign value='source.Source' property='target.source' action='set' />
<assign value='source.IsForecast' property='target.isForecast' action='set' />
<assign value='source.RunId' property='target.runId' action='set' />
</transform>
}

}
