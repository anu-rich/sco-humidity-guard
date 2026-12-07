Include %occInclude

/// Small helpers shared by the weather operations: the full URL a call went to, and one plain sentence
/// for a call that failed.
Class HGuard.Weather.Endpoint
{

/// The full URL of a call through an HTTP outbound adapter: scheme, server, port (when not the
/// default for the scheme) and path.
ClassMethod URL(adapter As EnsLib.HTTP.OutboundAdapter, path As %String) As %String
{
	set tls = (adapter.SSLConfig '= ""), port = +adapter.HTTPPort
	set scheme = $select(tls:"https", 1:"http")
	set default = $select(tls:443, 1:80)
	quit scheme_"://"_adapter.HTTPServer_$select((port = 0) || (port = default):"", 1:":"_port)_path
}

/// "" when the call returned HTTP 200, otherwise a sentence that says what went wrong: the service did
/// not answer (connection, timeout) or answered with an HTTP error, with the start of its answer.
ClassMethod Problem(service As %String, location As %String, sc As %Status, reply) As %String
{
	set code = $select($isobject(reply):+reply.StatusCode, 1:0)
	if $$$ISOK(sc) && (code = 200) quit ""
	if code {
		quit service_" answered HTTP "_code_" at "_location_": "_..Excerpt(reply)
	}
	quit service_" did not answer at "_location_": "_$system.Status.GetErrorText(sc)
}

/// The first 200 characters of an HTTP answer's body, on one line.
ClassMethod Excerpt(reply As %Net.HttpResponse) As %String
{
	set text = ""
	try {
		if $isobject(reply.Data) {
			do reply.Data.Rewind()
			set text = reply.Data.Read(200)
		} else {
			set text = $extract(reply.Data, 1, 200)
		}
	} catch {}
	quit $translate(text, $char(13, 10), "  ")
}

}
