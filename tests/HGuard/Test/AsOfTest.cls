/// The as-of date rules (calendar days, 21-day ship window) and value conversions.
Class HGuard.Test.AsOfTest Extends %UnitTest.TestCase
{

Method TestDefault()
{
	do $$$AssertEquals(##class(HGuard.AsOf).#DEFAULT, "2026-12-11", "default is the dataset snapshot date")
	do $$$AssertEquals(##class(HGuard.AsOf).ShipWindowDays(), 21, "ship window is 3 weeks")
}

Method TestResolve()
{
	do $$$AssertEquals(##class(HGuard.AsOf).Resolve("2026-12-11"), "2026-12-11")
	do $$$AssertEquals(##class(HGuard.AsOf).Resolve(" 2027-01-10 "), "2027-01-10", "surrounding spaces are ignored")
	do $$$AssertEquals(##class(HGuard.AsOf).Resolve("TODAY"), $zdate($horolog, 3), "today means the server date")
	do $$$AssertEquals(##class(HGuard.AsOf).Resolve("2026-02-30"), "", "not a calendar date")
	do $$$AssertEquals(##class(HGuard.AsOf).Resolve("12/11/2026"), "", "only YYYY-MM-DD")
	do $$$AssertEquals(##class(HGuard.AsOf).Resolve(""), "")
}

Method TestOverrideWins()
{
	do $$$AssertEquals(##class(HGuard.AsOf).Date("2027-01-10"), "2027-01-10")
	do $$$AssertEquals(##class(HGuard.AsOf).Date("not a date"), ##class(HGuard.AsOf).Date(), "an invalid override falls back to the setting")
}

Method TestDaysLeft()
{
	set asOf = "2026-12-11"
	do $$$AssertEquals(##class(HGuard.AsOf).DaysLeft("2027-01-01 08:47:00", asOf), 21)
	do $$$AssertEquals(##class(HGuard.AsOf).DaysLeft("2026-12-11 23:59:00", asOf), 0)
	do $$$AssertEquals(##class(HGuard.AsOf).DaysLeft("2026-12-10", asOf), -1)
	do $$$AssertEquals(##class(HGuard.AsOf).DaysLeft("", asOf), "")
}

Method TestExpiryStatus()
{
	set asOf = "2026-12-11"
	do $$$AssertEquals(##class(HGuard.AsOf).ExpiryStatus("2026-12-11 14:00:00", asOf), "Expired", "expiring on the as-of day")
	do $$$AssertEquals(##class(HGuard.AsOf).ExpiryStatus("2026-12-12 00:00:00", asOf), "TooSoonToShip", "1 day left")
	do $$$AssertEquals(##class(HGuard.AsOf).ExpiryStatus("2027-01-01 23:59:00", asOf), "TooSoonToShip", "21 days left")
	do $$$AssertEquals(##class(HGuard.AsOf).ExpiryStatus("2027-01-02 00:00:00", asOf), "OkToShip", "22 days left")
	do $$$AssertEquals(##class(HGuard.AsOf).ExpiryStatus("", asOf), "NoExpiryDate")
}

Method TestStoredValueFormats()
{
	// cube source expressions and SQL pass logical values: %PosixTime numbers or %Date day numbers
	set posix = ##class(%Library.PosixTime).OdbcToLogical("2027-01-02 00:00:00")
	do $$$AssertEquals(##class(HGuard.AsOf).ExpiryStatus(posix, "2026-12-11"), "OkToShip", "%PosixTime logical value")
	do $$$AssertEquals(##class(HGuard.AsOf).DaysLeft($zdateh("2026-12-20", 3), "2026-12-11"), 9, "%Date logical value")
}

}
