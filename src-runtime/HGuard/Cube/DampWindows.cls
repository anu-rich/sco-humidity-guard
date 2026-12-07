/// IRIS BI cube over SCO's custom object HumidityWindow, one fact per damp window. The issue KPI
/// HGuardDampWindowAhead watches its Status dimension: SCO's per-minute task opens one issue per
/// window that is Ahead and closes it (noLongerValid) when the window passes or drops. The listing is
/// what SCO's issue task needs. Compiled when the container starts, after the custom object exists.
Class HGuard.Cube.DampWindows Extends %DeepSee.CubeDefinition [ DependsOn = SC.Data.HumidityWindow ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee"
  name="HGuardDampWindows" displayName="Damp windows"
  sourceClass="SC.Data.HumidityWindow" countMeasureName="%COUNT" countMeasureCaption="Windows">
  <dimension name="Status" displayName="Status" type="data">
    <hierarchy name="H1">
      <level name="Status" displayName="Status" sourceProperty="status"/>
    </hierarchy>
  </dimension>
  <dimension name="Site" displayName="Site" type="data">
    <hierarchy name="H1">
      <level name="Site" displayName="Site" sourceProperty="locationId"/>
    </hierarchy>
  </dimension>
  <dimension name="Source" displayName="Source" type="data">
    <hierarchy name="H1">
      <level name="Source" displayName="Source" sourceProperty="source"/>
    </hierarchy>
  </dimension>
  <measure name="Hours" displayName="Damp hours" sourceProperty="hours" aggregate="SUM" type="number"/>
  <measure name="PeakRH" displayName="Peak RH" sourceProperty="peakRelativeHumidity" aggregate="MAX" type="number" formatString="#.0"/>
  <listing name="Windows" displayName="Windows" fieldList="uid,locationId,windowStart,windowEnd,hours,peakRelativeHumidity,status"/>
</cube>
}

}
