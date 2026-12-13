Include %occInclude

/// SCO's per-minute task SC.Tasks.MasterTask, and the two IRIS BI cubes its KPIs rest on.
/// <p><b>At once instead of at the next full minute.</b> The task raises and closes the issues of SCO's Business
/// KPIs. The task manager runs it every minute, but in the replay a whole night passes with a few clicks. So when a
/// damp window has changed, <method>Refresh</method> asks the task manager to run the task now. It is the same task,
/// with the same KPI: the issue is there within a second. The task manager never runs a task twice at the same time,
/// which matters: two runs at once would queue an analysis twice, and SCO's analysis queue stops at the second one.</p>
/// <p><b>Never under the task's hands.</b> The task reads from the cube which windows the KPI matches. When the cube or
/// its result cache changes while it reads, it finds too few, and closes the issues of the windows it did not find. SCO
/// raises an issue only once per record, so such an issue would never come back. Hence the gate in
/// <method>Refresh</method>: one process at a time, only while the task does not run, and not around the full minute.</p>
Class HGuard.SCO.Task
{

/// The name of the task in the task manager.
Parameter NAME = "SC_MasterTask";

/// The Business KPI whose issues belong to the damp windows.
Parameter KPI = "HGuardDampWindowAhead";

/// The cube of that KPI: one fact per damp window.
Parameter CUBE = "HGuardDampWindows";

/// A damp window has changed: the next <method>Refresh</method> brings it to the cube and to SCO's attention.
ClassMethod Changed(id As %String, uid As %String)
{
	set ^HGuard.State("changed", id) = uid
}

/// Bring the cubes up to date and, when damp windows have changed, have SCO's task look at them now. With
/// <var>readings</var> the cube of the hourly readings is rebuilt as well; with <var>all</var> also the cube of the
/// damp windows, which otherwise only gets the changed ones. <var>seen</var> returns whether SCO has dealt with the
/// changed windows ("" when there were none). SCO's custom objects have no change tracking, so SCO's own cube
/// synchronisation does not refresh these two.
ClassMethod Refresh(readings As %Boolean = 0, all As %Boolean = 0, Output seen As %Boolean) As %Status
{
	set seen = ""
	if 'readings && 'all && ($data(^HGuard.State("changed")) < 10) quit $$$OK
	lock +^HGuard.State("gate"):120
	if '$test quit $$$ERROR($$$GeneralError, "The cubes are still being refreshed by another process")
	set sc = $$$OK, task = ..Id()
	try {
		// no issue rests on the readings, so this cube does not have to wait for the task
		if readings set sc = ..Build("HGuardHumidity")
		// before the KPIs exist (the first start) the changed windows wait for the call that follows their deployment
		set changed = $data(^HGuard.Config("kpi")) && ($data(^HGuard.State("changed")) > 1)
		if all || changed do ..WaitWhileRunning(task)
		if all set sc = $$$ADDSC(sc, ..Build(..#CUBE))
		if changed {
			set id = ""
			for {
				set id = $order(^HGuard.State("changed", id), 1, uid)
				quit:id=""
				kill ^HGuard.State("changed", id)
				set windows(id) = uid
				set sc = $$$ADDSC(sc, ##class(%DeepSee.Utils).%ProcessFact(..#CUBE, id))
			}
			set sc = $$$ADDSC(sc, ..ClearCache(..#CUBE))
			set seen = ..RunNow(task, .windows)
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	lock -^HGuard.State("gate")
	quit sc
}

/// Rebuild a cube and drop the answers IRIS BI has kept.
ClassMethod Build(cube As %String) As %Status [ Private ]
{
	if '##class(%DeepSee.Utils).%CubeExists(cube) quit $$$OK
	set sc = ##class(%DeepSee.Utils).%BuildCube(cube, 0, 0)
	if $$$ISOK(sc) set sc = ..ClearCache(cube)
	quit sc
}

/// SCO's KPI values and the dashboard may be answered from the result cache, which is kept under the cube's name in
/// upper case.
ClassMethod ClearCache(cube As %String) As %Status [ Private ]
{
	quit ##class(%DeepSee.Query.Engine).%ClearCache($zconvert(cube, "U"))
}

/// Ask the task manager to run SCO's task now, and wait until SCO has seen the windows (<method>Seen</method>). After
/// <var>seconds</var> give up: SCO's next full minute does the work.
ClassMethod RunNow(task As %String, ByRef windows, seconds As %Numeric = 5) As %Boolean
{
	if task = "" quit 0
	set until = $zhorolog + seconds, again = 0, seen = 0
	while 'seen && ($zhorolog < until) {
		if $zhorolog > again {
			// RunNow alone waits for the task manager's next look, up to a minute
			do ##class(%SYS.Task).RunNow(task)
			do ##class(%SYS.Task).WakeTASKMGR()
			set again = $zhorolog + 1
		}
		hang 0.05
		set seen = ..Seen(.windows)
	}
	quit seen
}

/// True when SCO has an issue for each of the windows that is Ahead, and has closed those of the others (or is carrying
/// out a decision for them, which closes them as well).
ClassMethod Seen(ByRef windows) As %Boolean
{
	set id = "", seen = 1
	for {
		set id = $order(windows(id), 1, uid)
		quit:id=""
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT status FROM SC_Data.HumidityWindow WHERE ID = ?", id)
		set ahead = $select(rs.%Next():rs.%Get("status"), 1:"") = "Ahead"
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT status FROM SC_Data.Issue WHERE triggerObjectId = ? AND impactedObjectId = ?", ..#KPI, uid)
		set issue = $select(rs.%Next():rs.%Get("status"), 1:"")
		if ahead && (issue = "") set seen = 0
		if 'ahead && (issue '= "") && '$listfind($listbuild("closed", "workflow action triggered"), issue) set seen = 0
	}
	quit seen
}

/// Wait until SCO's task does not run; around the full minute, when the task manager starts it, wait for that run.
ClassMethod WaitWhileRunning(task As %String, seconds As %Integer = 60)
{
	set until = $zhorolog + seconds
	while $zhorolog < until {
		set second = $piece($ztimestamp, ",", 2) # 60
		if (second > 59.5) || (second < 0.7) {
			hang 0.1
			continue
		}
		if '..Running(task) quit
		hang 0.05
	}
}

/// Whether the task manager has a process for the task at work.
ClassMethod Running(task As %String) As %Boolean
{
	if task = "" quit 0
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT RunningJobNumber AS job FROM %SYS.Task WHERE ID = ?", task)
	set job = $select(rs.%Next():rs.%Get("job"), 1:"")
	quit (job '= "") && ''$data(^$JOB(job))
}

/// The task's number in the task manager, or "".
ClassMethod Id() As %String
{
	set id = ""
	try { set id = ##class(%SYS.Task).FindId(..#NAME) } catch {}
	quit id
}

}
