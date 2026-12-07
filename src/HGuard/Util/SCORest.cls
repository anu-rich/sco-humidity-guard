Include %occInclude

/// Minimal HTTP client for SCO's own REST APIs (Data, Analytics, Data Model), used where the
/// documented API is the only supported way in, for example to create Business KPIs.
/// <p>Inside the Docker setup the APIs are reached through the Web Gateway service
/// (<code>SCO_REST_BASE</code>, default <code>http://webgateway</code>) with the account in
/// <code>SCO_API_USER</code> / <code>SCO_API_PASSWORD</code> (default: the Community Edition's
/// <code>superuser</code> / <code>SYS</code>).</p>
Class HGuard.Util.SCORest
{

/// Base URL of the web server in front of IRIS.
ClassMethod Base() As %String
{
	set base = $system.Util.GetEnviron("SCO_REST_BASE")
	quit $select(base '= "":base, 1:"http://webgateway")
}

/// Path prefix of SCO's REST applications for the current namespace, e.g. /api/SC.
ClassMethod Prefix() As %String
{
	quit "/api/"_$namespace
}

/// Send one request. Returns the HTTP status code, or 0 when no response arrived (see <var>error</var>).
/// <var>path</var> is relative to the server, e.g. /api/SC/scbi/v1/kpi/definitions.
ClassMethod Call(method As %String, path As %String, body As %String = "", Output response As %String, Output error As %String, base As %String = "") As %Integer
{
	set response = "", error = ""
	try {
		set base = $select(base '= "":base, 1:..Base())
		set request = ##class(%Net.HttpRequest).%New()
		set rest = $piece(base, "://", 2), hostport = $piece(rest, "/", 1)
		set request.Https = ($zconvert($piece(base, "://", 1), "L") = "https")
		set request.Server = $piece(hostport, ":", 1)
		set request.Port = $select($piece(hostport, ":", 2) '= "":$piece(hostport, ":", 2), request.Https:443, 1:80)
		set request.Timeout = 60
		set user = $system.Util.GetEnviron("SCO_API_USER"), password = $system.Util.GetEnviron("SCO_API_PASSWORD")
		if user = "" set user = "superuser"
		if password = "" set password = "SYS"
		do request.SetHeader("Authorization", "Basic "_$system.Encryption.Base64Encode(user_":"_password))
		// no Accept header: some SCO endpoints answer text/plain and return 406 to "Accept: application/json"
		if body '= "" {
			set request.ContentType = "application/json"
			set request.ContentCharset = "utf-8"
			do request.EntityBody.Write(body)
		}
		set sc = request.Send($zconvert(method, "U"), path)
		if $$$ISERR(sc) {
			set error = $system.Status.GetErrorText(sc)
			return 0
		}
		set data = request.HttpResponse.Data
		set response = $select($isobject(data):data.Read(3000000), 1:data)
		return request.HttpResponse.StatusCode
	} catch ex {
		set error = ex.DisplayString()
	}
	quit 0
}

/// Wait until SCO's Data API answers through the web server (at most <var>seconds</var>).
ClassMethod WaitReady(seconds As %Integer = 300, Output version As %String) As %Status
{
	set version = "", deadline = $zhorolog + seconds, code = 0, error = ""
	while $zhorolog < deadline {
		set code = ..Call("GET", ..Prefix()_"/scdata/v1/backend-version", , .version, .error)
		if code = 200 quit
		hang 2
	}
	if code = 200 quit $$$OK
	quit $$$ERROR($$$GeneralError, "SCO REST API not reachable at "_..Base()_" after "_seconds_" s (last HTTP status "_code_" "_error_")")
}

}
