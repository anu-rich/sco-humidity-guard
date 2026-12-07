/// Humidity Guard inside IRIS: SCO data model extension, production, workflow role, DTL, cubes,
/// and the Embedded Python rules on the recorded humid night.
Class HGuard.Test.HumidityTest Extends %UnitTest.TestCase
{

Method TestCustomObjectsAndAttributes()
{
	for cls = "SC.Data.HumidityReading", "SC.Data.HumidityWindow" {
		do $$$AssertTrue(##class(%Dictionary.CompiledClass).%ExistsId(cls), cls_" was created through SCO's Data Model API")
	}
	for prop = "SC.Data.ProductInventory||storageZone", "SC.Data.Product||humiditySensitivity", "SC.Data.Product||criticalHumidity" {
		do $$$AssertTrue(##class(%Dictionary.CompiledProperty).%ExistsId(prop), prop_" custom attribute")
	}
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.ProductInventory WHERE storageZone IS NOT NULL")
	do rs.%Next()
	do $$$AssertEquals(rs.%Get("n"), 119, "every lot in stock has a zone")
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.Product WHERE humiditySensitivity IS NOT NULL")
	do rs.%Next()
	do $$$AssertEquals(rs.%Get("n"), 16, "the 16 parts have a humidity sensitivity")
}

Method TestProductionHasTheHosts()
{
	do $$$AssertTrue(##class(HGuard.SCO.Production).Present(), "all Humidity Guard hosts are in the production")
	do ##class(Ens.Director).GetProductionStatus(.name, .state)
	do $$$AssertEquals(state, 1, name_" is running")
	set production = ##class(Ens.Config.Production).%OpenId(name)
	set items = ##class(HGuard.SCO.Production).Items(), ptr = 0
	while $listnext(items, ptr, spec) {
		set enabled = 0
		for i = 1:1:production.Items.Count() {
			if production.Items.GetAt(i).Name = $list(spec, 1) set enabled = production.Items.GetAt(i).Enabled
		}
		do $$$AssertTrue(enabled, $list(spec, 1)_" is enabled")
	}
}

Method TestWorkflowRole()
{
	set role = ##class(HGuard.SCO.Workflow).#ROLE
	do $$$AssertTrue(##class(EnsLib.Workflow.RoleDefinition).%ExistsId(role), "role "_role)
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM EnsLib_Workflow.RoleMembership WHERE RoleName = ?", role)
	do rs.%Next()
	do $$$AssertTrue(rs.%Get("n") >= 1, "the role has a member")
}

Method TestDTLIntoTheCustomObject()
{
	set point = ##class(HGuard.Weather.HourlyPoint).%New()
	set point.Uid = "TEST-1", point.LocationId = "LOC-WARE-001", point.ZoneId = "D1", point.ObservedAt = "2026-12-14 09:00:00"
	set point.RelativeHumidity = 66.3, point.Kind = "model", point.Source = "indoor model", point.IsForecast = 1, point.DoorOpenShare = 0.65
	set sc = $classmethod("HGuard.Weather.PointToReading", "Transform", point, .reading)
	do $$$AssertStatusOK(sc, "DTL")
	do $$$AssertEquals(reading.%ClassName(1), "SC.Data.HumidityReading")
	do $$$AssertEquals(reading.uid, "TEST-1")
	do $$$AssertEquals(reading.zoneId, "D1")
	do $$$AssertEquals(+reading.relativeHumidity, 66.3)
	do $$$AssertEquals(reading.observedAt, "2026-12-14 09:00:00")
	do $$$AssertEquals(reading.kind, "model")
}

Method TestRecordedNightRulesInPython()
{
	set raw = ..RecordedNight()
	set points = ##class(HGuard.Humidity.Py).ReplayPoints(raw, "2026-12-11")
	set outlook = {}.%FromJSON(##class(HGuard.Humidity.Py).Outlook(points, "2026-12-14T03:00:00Z"))
	do $$$AssertEquals(outlook.level, "High", "Sunday 22:00 EST")
	do $$$AssertEquals(outlook.window.start, "2026-12-14T06:00:00Z")
	do $$$AssertEquals(outlook.window.end, "2026-12-14T16:00:00Z")
	do $$$AssertEquals(outlook.window.hours, 10)
	set outlook = {}.%FromJSON(##class(HGuard.Humidity.Py).Outlook(points, "2026-12-14T16:00:00Z"))
	do $$$AssertNotEquals(outlook.level, "High", "Monday 11:00 EST")
	set zones = ##class(HGuard.Zone.Zone).AsJSON("LOC-WARE-001")
	do $$$AssertEquals(zones.%Size(), 5, "five zones")
	set indoor = [].%FromJSON(##class(HGuard.Humidity.Py).Indoor(points, zones.%ToJSON()))
	do $$$AssertEquals(indoor.%Size(), [].%FromJSON(points).%Size() * 5, "one modelled value per zone and hour")
}

Method TestCubesAnswer()
{
	for cube = "HGuardHumidity", "HGuardDampWindows" {
		set sc = $$$OK, rs = ##class(%DeepSee.ResultSet).%ExecuteDirect("SELECT FROM ["_cube_"]", , .sc)
		do $$$AssertStatusOK(sc, "MDX on "_cube)
		do $$$AssertTrue($isobject(rs) && (rs.%GetOrdinalValue() > 0), cube_" has facts")
	}
}

Method TestClockArithmetic()
{
	do $$$AssertEquals(##class(HGuard.Humidity.Clock).AddHours("2026-12-14T03:00:00Z", 13), "2026-12-14T16:00:00Z")
	do $$$AssertEquals(##class(HGuard.Humidity.Clock).AddHours("2026-12-14T03:00:00Z", -4), "2026-12-13T23:00:00Z")
	do $$$AssertEquals(##class(HGuard.Humidity.Clock).HoursBetween("2026-12-14T03:00:00Z", "2026-12-14T09:00:00Z"), 6)
	do $$$AssertEquals(##class(HGuard.Humidity.Clock).Normalize("2026-12-14 03:00:00"), "2026-12-14T03:00:00Z")
	do $$$AssertEquals(##class(HGuard.Humidity.Clock).Normalize("soon"), "")
}

ClassMethod RecordedNight() As %String
{
	set stream = ##class(%Stream.FileCharacter).%New()
	set stream.TranslateTable = "UTF8"
	do stream.LinkToFile(##class(HGuard.Setup).Home()_"data/weather/open-meteo-archive-2016-12-03-to-06.json")
	quit stream.Read(1000000)
}

}
