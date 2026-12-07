/// IRIS BI cube over SCO's custom object HumidityReading: hourly relative humidity outdoors (forecast,
/// archive, second source) and in each warehouse zone (modelled, not measured). Rebuilt after every
/// poll, because the horizon dimension is computed against the humidity clock and SCO's custom objects
/// have no change tracking. Compiled when the container starts, after the custom object exists.
Class HGuard.Cube.Humidity Extends %DeepSee.CubeDefinition [ DependsOn = (SC.Data.HumidityReading, HGuard.Humidity.Clock) ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee"
  name="HGuardHumidity" displayName="Humidity readings"
  sourceClass="SC.Data.HumidityReading" countMeasureName="%COUNT" countMeasureCaption="Readings">
  <dimension name="Zone" displayName="Zone" type="data">
    <hierarchy name="H1">
      <level name="Zone" displayName="Zone" sourceExpression="$select(%source.zoneId=&quot;&quot;:&quot;Outdoor&quot;,1:%source.zoneId)"/>
    </hierarchy>
  </dimension>
  <dimension name="Kind" displayName="Kind" type="data">
    <hierarchy name="H1">
      <level name="Kind" displayName="Kind" sourceProperty="kind"/>
    </hierarchy>
  </dimension>
  <dimension name="Source" displayName="Source" type="data">
    <hierarchy name="H1">
      <level name="Source" displayName="Source" sourceProperty="source"/>
    </hierarchy>
  </dimension>
  <dimension name="Band" displayName="Humidity band" type="data">
    <hierarchy name="H1">
      <level name="Band" displayName="Band" sourceProperty="relativeHumidity"
        rangeExpression="(,60):lt60;[60,70):60to70;[70,85):70to85;[85,):85plus;"/>
    </hierarchy>
  </dimension>
  <dimension name="Horizon" displayName="Horizon" type="data">
    <hierarchy name="H1">
      <level name="Horizon" displayName="Horizon" sourceExpression="##class(HGuard.Humidity.Clock).Horizon(%source.observedAt)"/>
    </hierarchy>
  </dimension>
  <dimension name="Hour" displayName="Hour (UTC)" type="data">
    <hierarchy name="H1">
      <level name="Hour" displayName="Hour (UTC)" sourceExpression="$extract(%source.observedAt,1,13)_&quot;:00&quot;"/>
    </hierarchy>
  </dimension>
  <dimension name="Site" displayName="Site" type="data">
    <hierarchy name="H1">
      <level name="Site" displayName="Site" sourceProperty="locationId"/>
    </hierarchy>
  </dimension>
  <measure name="AvgRH" displayName="Average RH" sourceProperty="relativeHumidity" aggregate="AVG" type="number" formatString="#.0"/>
  <measure name="MaxRH" displayName="Highest RH" sourceProperty="relativeHumidity" aggregate="MAX" type="number" formatString="#.0"/>
  <measure name="AvgDoorShare" displayName="Door open share" sourceProperty="doorOpenShare" aggregate="AVG" type="number" formatString="#.00"/>
  <listing name="Readings" displayName="Readings" fieldList="uid,locationId,zoneId,observedAt,relativeHumidity,kind,source"/>
</cube>
}

}
