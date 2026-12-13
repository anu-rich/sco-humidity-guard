Include %occInclude

/// SCO's per-minute task chain runs cleanly with this application installed, and at once when a damp window has changed.
/// SC.Tasks.MasterTask synchronizes cubes, raises and closes KPI issues and runs issue analysis;
/// it stops at the first error, so one bad issue KPI stops that work for every KPI.
Class HGuard.Test.SCOTasksTest Extends %UnitTest.TestCase
{

Method TestMasterTaskRunsClean()
{
	do $$$AssertStatusOK(..RunMasterTask(), "SC.Tasks.MasterTask")
}

/// A damp window appears at another site and goes again (HGuard.SCO.Task): SCO's task opens and closes its issue without
/// waiting for the full minute, and the open question about our own site stays open.
Method TestSCOLooksAtOnce()
{
	set ours = ##class(HGuard.API.Humidity).CurrentIssue("LOC-WARE-001")
	do $$$AssertNotEquals(ours.status, "closed", "SCO has an open issue for our site")
	set w = $classmethod("SC.Data.HumidityWindow", "%New")
	set w.uid = "HW-UNITTEST-"_$job_"-"_($piece($ztimestamp, ",", 2) \ 1), w.locationId = "HGUARD-UNITTEST", w.status = "Ahead", w.hours = 6, w.peakRelativeHumidity = 90
	set w.windowStart = "2026-12-14 06:00:00", w.windowEnd = "2026-12-14 12:00:00"
	do $$$AssertStatusOK(..Look(w, .seen, .took), "SCO's task asked to look")
	do $$$AssertTrue(seen, "SCO has dealt with the new window after "_took_" s")
	do $$$AssertTrue(took < 5, "at once")
	set issue = ..Issue(w.uid)
	do $$$AssertTrue($listfind($listbuild("", "closed"), $listget(issue, 1)) = 0, "its issue is "_$listget(issue, 1))
	set w.status = "Reset"
	do $$$AssertStatusOK(..Look(w, .seen, .took), "and once more")
	do $$$AssertTrue(seen, "SCO has dealt with the end of the window after "_took_" s")
	set issue = ..Issue(w.uid)
	do $$$AssertEquals($listtostring(issue), "closed,noLongerValid", "its issue has closed by itself")
	do $$$AssertEquals($listget(..Issue(ours.impactedObjectId), 2), "", "the issue of our site is untouched")
}

/// Save a window and have SCO look: <var>seen</var> whether SCO has dealt with it, <var>took</var> the seconds without the
/// wait for the gate, which stays shut around the full minute.
ClassMethod Look(w, Output seen As %Boolean, Output took As %Numeric) As %Status
{
	set sc = w.%Save()
	if $$$ISERR(sc) quit sc
	do ##class(HGuard.SCO.Task).Changed(w.%Id(), w.uid)
	do ##class(HGuard.SCO.Task).WaitWhileRunning(##class(HGuard.SCO.Task).Id())
	set started = $zhorolog
	set sc = ##class(HGuard.SCO.Task).Refresh(, , .seen), took = $zhorolog - started
	quit sc
}

/// Status and resolution of the KPI's issue for a window.
ClassMethod Issue(window As %String) As %List
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT status, resolutionType FROM SC_Data.Issue WHERE triggerObjectId = 'HGuardDampWindowAhead' AND impactedObjectId = ?", window)
	quit $select(rs.%Next():$listbuild(rs.status, rs.resolutionType), 1:"")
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
