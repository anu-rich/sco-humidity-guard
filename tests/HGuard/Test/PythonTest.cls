/// Embedded Python is available and works on SCO data.
Class HGuard.Test.PythonTest Extends %UnitTest.TestCase
{

Method TestVersion()
{
	do $$$AssertEquals($extract(##class(HGuard.Py).Version(), 1, 2), "3.", "Python 3")
}

Method TestInfoReadsInventory()
{
	set info = {}.%FromJSON(##class(HGuard.Py).Info("2026-12-11"))
	do $$$AssertEquals(info.asOf, "2026-12-11")
	do $$$AssertEquals(info.lotsInStock, 119, "119 of the 120 lots have stock")
	do $$$AssertEquals(info.lotsPastWindow, 57, "57 lots in stock have more than 21 days left on 2026-12-11")
}

}
