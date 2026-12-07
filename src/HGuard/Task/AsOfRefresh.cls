/// Daily Task Manager task: rebuilds the as-of dependent cubes when the effective as-of date has
/// changed, which only happens when the setting is "today". Scheduled by <class>HGuard.Setup</class>.
Class HGuard.Task.AsOfRefresh Extends %SYS.Task.Definition
{

Parameter TaskName = "HGuard as-of refresh";

Method OnTask() As %Status
{
	quit ##class(HGuard.AsOf).Refresh(0)
}

}
