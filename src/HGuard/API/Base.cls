Include %occInclude

/// Shared behaviour of this application's REST classes: JSON replies and errors, and the login
/// check. The web application admits requests without valid credentials as UnknownUser, and
/// <method>OnPreDispatch</method> answers them 401 with a Basic challenge, so that a browser shows
/// its login dialog and then sends the user name and password with every request.
Class HGuard.API.Base Extends %CSP.REST [ Abstract ]
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

/// Runs before every request: only authenticated users get further.
ClassMethod OnPreDispatch(pUrl As %String, pMethod As %String, ByRef pContinue As %Boolean) As %Status
{
	if $username = "UnknownUser" {
		set pContinue = 0
		set %response.Status = ..#HTTP401UNAUTHORIZED
		do %response.SetHeader("WWW-Authenticate", "Basic realm=""Humidity Guard""")
		set %response.ContentType = "application/json"
		write {"error":{"status":401, "message":"Log in with an IRIS user name and password."}}.%ToJSON()
	}
	quit $$$OK
}

/// Write a JSON reply, optionally with an HTTP status such as "201 Created".
ClassMethod Reply(body As %DynamicAbstractObject, status As %String = "") As %Status
{
	if status '= "" set %response.Status = status
	set %response.ContentType = "application/json"
	write body.%ToJSON()
	quit $$$OK
}

/// Write a JSON error: {"error":{"status":400,"message":"..."}}.
ClassMethod Fail(status As %String, message As %String) As %Status
{
	set %response.Status = status
	set %response.ContentType = "application/json"
	write {"error":{"status":(+status), "message":(message)}}.%ToJSON()
	quit $$$OK
}

/// The request body as a dynamic object, or "" when it is empty or not JSON.
ClassMethod Body() As %DynamicAbstractObject
{
	if '$isobject(%request.Content) quit ""
	set body = ""
	try { set body = {}.%FromJSON(%request.Content) } catch {}
	quit body
}

/// A query parameter ("" when absent).
ClassMethod Param(name As %String) As %String
{
	quit $get(%request.Data(name, 1))
}

}
