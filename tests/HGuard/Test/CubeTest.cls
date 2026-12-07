/// The as-of cube agrees with SQL, and the as-of refresh task is scheduled.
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

Method TestRefreshTaskScheduled()
{
	do $$$AssertNotEquals(##class(HGuard.Setup).FindTask(), "", "the daily as-of refresh task exists")
}

}
