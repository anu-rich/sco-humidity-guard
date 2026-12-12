/// SCO's per-minute task chain runs cleanly with this application installed.
/// SC.Tasks.MasterTask synchronizes cubes, raises and closes KPI issues and runs issue analysis;
/// it stops at the first error, so one bad issue KPI stops that work for every KPI.
Class HGuard.Test.SCOTasksTest Extends %UnitTest.TestCase
{

Method TestMasterTaskRunsClean()
{
	do $$$AssertStatusOK(..RunMasterTask(), "SC.Tasks.MasterTask")
}

/// Run SC.Tasks.MasterTask once, well away from SCO's own run at the start of every minute. Two runs at a time
/// queue the analysis of a new issue twice, and SCO's analysis queue stops at the second one for good ("Issue
/// Analysis is not in Created state"): no later issue would be analysed.
ClassMethod RunMasterTask() As %Status
{
	set second = $piece($horolog, ",", 2) # 60
	if second < 15 hang 15 - second
	if second > 45 hang 75 - second
	try {
		set sc = ##class(SC.Tasks.MasterTask).%New().OnTask()
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

}
