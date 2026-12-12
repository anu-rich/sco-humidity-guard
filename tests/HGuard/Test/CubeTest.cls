Include %occInclude

/// The as-of cube agrees with SQL, a build is seen at once, and the as-of refresh task is scheduled.
Class HGuard.Test.CubeTest Extends %UnitTest.TestCase
{

Method TestCubeMatchesSql()
{
	set asOf = ##class(HGuard.AsOf).Date()
	for status = "Expired", "TooSoonToShip", "OkToShip" {
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.ProductInventory WHERE quantity > 0 AND HGuard.AsOfExpiryStatus(expirationDate) = ?", status)
		do rs.%Next()
		set sql = rs.%Get("n"), sc = $$$OK
		set mdx = ##class(%DeepSee.ResultSet).%ExecuteDirect("SELECT FROM [HGuardLotExpiry] WHERE [ExpiryStatus].[H1].[Status].&["_status_"]", , .sc)
		do $$$AssertStatusOK(sc, "MDX for "_status)
		set cube = $select($isobject(mdx):+mdx.%GetOrdinalValue(), 1:"")
		do $$$AssertEquals(cube, +sql, status_" lots as of "_asOf_": cube "_cube_", SQL "_sql)
	}
}

/// IRIS BI answers a query it has answered before from its result cache. After a build the answer must be a new one:
/// SCO's KPI values and the dashboard rest on it.
Method TestABuildIsSeenAtOnce()
{
	set before = ..HighestInZoneC()
	do $$$AssertTrue((before > 39) && (before < 46), "the climate room's highest modelled humidity: "_before)
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 1 uid, relativeHumidity FROM SC_Data.HumidityReading WHERE zoneId = 'C' ORDER BY observedAt")
	do $$$AssertTrue(rs.%Next(), "a reading of the climate room")
	set uid = rs.%Get("uid"), rh = rs.%Get("relativeHumidity"), change = "UPDATE SC_Data.HumidityReading SET relativeHumidity = ? WHERE uid = ?"
	do $$$AssertEquals(##class(%SQL.Statement).%ExecDirect(, change, 99, uid).%SQLCODE, 0)
	do $$$AssertStatusOK(##class(HGuard.Humidity.Engine).BuildCubes())
	do $$$AssertEquals(..HighestInZoneC(), 99, "right after the build")
	do $$$AssertEquals(##class(%SQL.Statement).%ExecDirect(, change, rh, uid).%SQLCODE, 0)
	do $$$AssertStatusOK(##class(HGuard.Humidity.Engine).BuildCubes())
	do $$$AssertEquals(..HighestInZoneC(), before, "and after the next one")
	do $$$AssertStatusOK(##class(HGuard.AsOf).Refresh(1, .rebuilt))
	do $$$AssertEquals(rebuilt, "HGuardLotExpiry", "the as-of cube too")
}

ClassMethod HighestInZoneC() As %Numeric
{
	set mdx = ##class(%DeepSee.ResultSet).%ExecuteDirect("SELECT [Measures].[MaxRH] ON 0 FROM [HGuardHumidity] WHERE [Zone].[H1].[Zone].&[C]", , .sc)
	$$$ThrowOnError(sc)
	quit +mdx.%GetOrdinalValue()
}

Method TestRefreshTaskScheduled()
{
	do $$$AssertNotEquals(##class(HGuard.Setup).FindTask(), "", "the daily as-of refresh task exists")
}

}
