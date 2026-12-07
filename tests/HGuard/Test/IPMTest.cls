/// The application is installed as an IPM module. Fails when IPM is missing or the module is not
/// registered, which happens when the image build had to fall back to a direct compile.
Class HGuard.Test.IPMTest Extends %UnitTest.TestCase
{

Method TestModuleRegistered()
{
	do $$$AssertTrue(..IPMInstalled(), "IPM is installed")
	quit:'..IPMInstalled()
	do $$$AssertTrue($classmethod("%IPM.Storage.Module", "NameExists", "sco-humidity-guard"), "module sco-humidity-guard is registered with IPM")
}

ClassMethod IPMInstalled() As %Boolean
{
	new $namespace
	set $namespace = "%SYS"
	quit ##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main")
}

}
