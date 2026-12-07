/// SCO's per-minute task chain runs cleanly with this application installed.
/// SC.Tasks.MasterTask synchronizes cubes, raises and closes KPI issues and runs issue analysis;
/// it stops at the first error, so one bad issue KPI stops that work for every KPI.
Class HGuard.Test.SCOTasksTest Extends %UnitTest.TestCase
{

Method TestMasterTaskRunsClean()
{
	set sc = $$$OK
	try {
		set task = ##class(SC.Tasks.MasterTask).%New()
		set sc = task.OnTask()
	} catch ex {
		set sc = ex.AsStatus()
	}
	do $$$AssertStatusOK(sc, "SC.Tasks.MasterTask")
}

}
