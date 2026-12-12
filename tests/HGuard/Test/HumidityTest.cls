/// Humidity Guard inside IRIS: SCO data model extension, production, workflow role, DTL, cubes,
/// the weather coming from the weather mock over HTTP, and the Embedded Python rules on the recorded
/// humid night.
Class HGuard.Test.HumidityTest Extends %UnitTest.TestCase
{

Method TestCustomObjectsAndAttributes()
{
	for cls = "SC.Data.HumidityReading", "SC.Data.HumidityWindow" {
		do $$$AssertTrue(##class(%Dictionary.CompiledClass).%ExistsId(cls), cls_" was created through SCO's Data Model API")
	}
	for prop = "SC.Data.ProductInventory||storageZone", "SC.Data.Product||humiditySensitivity", "SC.Data.Product||criticalHumidity", "SC.Data.SupplyShipmentLine||receivingZone" {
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

Method TestWeatherComesFromOutsideIRIS()
{
	// no recorded weather inside IRIS: the module copies none, and the image leaves the recordings out
	set home = ##class(HGuard.Setup).Home()
	do $$$AssertNotTrue(##class(%File).DirectoryExists(home_"data/weather"), "no data/weather folder in IRIS")
	do $$$AssertNotTrue(##class(%File).DirectoryExists("/home/irisowner/app/docker/weather-mock"), "the weather recordings are not in the IRIS image")
	do $$$AssertNotTrue(##class(%Dictionary.CompiledClass).%ExistsId("HGuard.Weather.Files"), "no class reads weather files")
	do $$$AssertTrue(##class(HGuard.Setup).MockAnswers(), "the weather mock answers (else an install without HUMIDITY_MODE takes live weather)")
	// the mock items of the production point at the weather-mock container, over HTTP
	do ##class(Ens.Director).GetProductionStatus(.name, .state)
	set production = ##class(Ens.Config.Production).%OpenId(name)
	for item = "HGuard Open-Meteo Mock", "HGuard NWS Mock" {
		set server = "", tls = "unset"
		for i = 1:1:production.Items.Count() {
			set it = production.Items.GetAt(i)
			continue:it.Name'=item
			for j = 1:1:it.Settings.Count() {
				set setting = it.Settings.GetAt(j)
				if setting.Name = "HTTPServer" set server = setting.Value
				if setting.Name = "SSLConfig" set tls = setting.Value
			}
		}
		do $$$AssertEquals(server, ##class(HGuard.SCO.Production).MockHost(), item_" calls the weather mock")
		do $$$AssertEquals(tls, "unset", item_" uses plain HTTP inside the compose network")
	}
	// the outlook says where the values came from
	set outlook = ##class(HGuard.Humidity.Outlook).Get(##class(HGuard.Setup).#SITE)
	do $$$AssertTrue(outlook.endpoint [ ("http://"_##class(HGuard.SCO.Production).MockHost()_":"), "the last poll fetched from the weather mock: "_outlook.endpoint)
}

Method TestWorkflowRole()
{
	set role = ##class(HGuard.SCO.Workflow).#ROLE
	do $$$AssertTrue(##class(EnsLib.Workflow.RoleDefinition).%ExistsId(role), "role "_role)
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM EnsLib_Workflow.RoleMembership WHERE RoleName = ?", role)
	do rs.%Next()
	do $$$AssertTrue(rs.%Get("n") >= 1, "the role has a member")
}

/// A damp night with many lots: the workflow task must still fit the request (2,000 characters), with every option whole.
Method TestWorkflowTaskFits()
{
	set result = {"rootCause":"Damp air.", "subject":"move 80 lots to racks A", "windowLocal":{"start":"Mon 14 Dec 01:00"}, "caveats":[{"text":"Both deliveries are early."}],
		"options":[{"optionNumber":"A", "optionName":"Move 80 lots to racks A", "recommended":1, "facts":"Peaks at 50 %.", "why":"Better: dry.", "but":"Against it: far."},
			{"optionNumber":"B", "optionName":"Cover them in place", "recommended":0, "facts":"", "why":"", "but":"Against it: damp."}]}
	set result.impact = "80 lots at risk: "_$translate($justify("", 5000), " ", "x")
	set task = ##class(HGuard.Humidity.Analysis).Task(result)
	do $$$AssertEquals(task.actions, "A,B")
	do $$$AssertEquals($length(task.message), 2000, "as long as the request allows")
	for part = "Damp air.", "80 lots at risk: xxx", "A (recommended): Move 80 lots to racks A. Peaks at 50 %. Better: dry. Against it: far.", "B: Cover them in place. Against it: damp.", "Both deliveries are early.", "Answer on the Humidity Guard page" {
		do $$$AssertTrue(task.message [ part, part)
	}
	set request = ##class(EnsLib.Workflow.TaskRequest).%New()
	set request.%Subject = task.subject, request.%Message = task.message, request.%Actions = task.actions
	do $$$AssertStatusOK(request.%ValidateObject(), "the request accepts it")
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
	do $$$AssertTrue(raw [ "relative_humidity_2m", "the weather mock answers at the archive path")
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

/// The recorded night, asked from the weather mock at Open-Meteo's archive path, as the replay asks it.
ClassMethod RecordedNight() As %String
{
	set request = ##class(%Net.HttpRequest).%New()
	set request.Server = ##class(HGuard.SCO.Production).MockHost(), request.Port = ##class(HGuard.SCO.Production).MockPort()
	set request.UserAgent = "sco-humidity-guard-tests", request.Timeout = 30
	set sc = request.Get("/v1/archive?latitude=40.26407&longitude=-76.79541&start_date=2016-12-03&end_date=2016-12-06&hourly=relative_humidity_2m,temperature_2m,dew_point_2m&timezone=GMT")
	if $$$ISERR(sc) || (request.HttpResponse.StatusCode '= 200) quit ""
	set data = request.HttpResponse.Data
	quit $select($isobject(data):data.Read(1000000), 1:data)
}

}
