Include %occInclude

/// The human step: the Interoperability Workflow role of the shift lead, and the decision through
/// SCO's own API.
/// <p>The workflow role "HGuard Shift Lead" has the demo login SuperUser as its member, so the task
/// also appears in the Workflow inbox of the Management Portal. The Humidity Guard page answers the
/// task through SCO's <code>POST /api/SC/scbi/v1/completeissueworkflow/{uid}</code>, which completes
/// the workflow task with the chosen option and records the comment on the issue.</p>
Class HGuard.SCO.Workflow
{

Parameter ROLE = "HGuard Shift Lead";

/// The IRIS user who stands in for the shift lead in the demo.
Parameter USER = "SuperUser";

/// Create the workflow role and its member (harmless to repeat).
ClassMethod EnsureRole() As %Status
{
	set sc = $$$OK
	try {
		if '##class(EnsLib.Workflow.RoleDefinition).%ExistsId(..#ROLE) {
			$$$ThrowOnError(##class(EnsLib.Workflow.RoleDefinition).CreateRole(..#ROLE))
		}
		if '##class(EnsLib.Workflow.UserDefinition).%ExistsId(..#USER) {
			$$$ThrowOnError(##class(EnsLib.Workflow.UserDefinition).CreateUser(..#USER, "Night shift lead (demo login)"))
		}
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM EnsLib_Workflow.RoleMembership WHERE RoleName = ? AND UserName = ?", ..#ROLE, ..#USER)
		if rs.%Next() && (rs.n = 0) {
			$$$ThrowOnError(##class(EnsLib.Workflow.RoleDefinition).AddUserToRole(..#ROLE, ..#USER, 1, "Night shift lead"))
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Answer the workflow task of an issue through SCO's API. Returns the HTTP status; <var>message</var>
/// returns SCO's answer.
ClassMethod Decide(issueUid As %String, option As %String, comment As %String, Output message As %String) As %Integer
{
	set body = {"selectedOption":(option), "comment":(comment)}
	set code = ##class(HGuard.Util.SCORest).Call("POST", ##class(HGuard.Util.SCORest).Prefix()_"/scbi/v1/completeissueworkflow/"_issueUid, body.%ToJSON(), .answer, .error)
	set message = $select(answer '= "":answer, 1:error)
	quit code
}

/// The workflow task with this id (TaskResponse), as JSON, or {}.
ClassMethod Task(taskId As %String) As %DynamicObject
{
	if taskId = "" quit {}
	set sql = "SELECT ID, ""%Action"" AS taskAction, ""%Actions"" AS taskActions, ""%Status"" AS taskStatus, ""%Subject"" AS taskSubject, ""%UserName"" AS taskUser, ""%RoleName"" AS taskRole, TaskStatus_IsComplete AS taskComplete, TaskStatus_TimeCreated AS taskCreated, TaskStatus_TimeCompleted AS taskCompleted FROM EnsLib_Workflow.TaskResponse WHERE ID = ?"
	set rs = ##class(%SQL.Statement).%ExecDirect(, sql, taskId)
	if (rs.%SQLCODE < 0) || 'rs.%Next() quit {}
	set out = {"id":(rs.%Get("ID")), "action":(rs.%Get("taskAction")), "actions":(rs.%Get("taskActions")), "status":(rs.%Get("taskStatus")), "subject":(rs.%Get("taskSubject")), "userName":(rs.%Get("taskUser")), "role":(rs.%Get("taskRole")), "created":(rs.%Get("taskCreated")), "completed":(rs.%Get("taskCompleted"))}
	do out.%Set("complete", +rs.%Get("taskComplete"), "boolean")
	quit out
}

}
