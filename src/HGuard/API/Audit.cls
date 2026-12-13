Include %occInclude

/// REST API of the field-level audit trail, under /hguard/api/v1/audit (forwarded from
/// <class>HGuard.API.V1</class>); see <class>HGuard.Audit.Trail</class>.
/// <table>
/// <tr><td>GET /changes[?object=&amp;uid=&amp;field=&amp;issue=&amp;limit=&amp;hideSetup=1]</td><td>changes of
/// watched fields, newest first: record, field, from, to, when, who, channel, reason, SCO issue and
/// decision (scans for changes made elsewhere first); hideSetup=1 leaves out the initial values written
/// at setup</td></tr>
/// <tr><td>GET /fields</td><td>the watched fields</td></tr>
/// <tr><td>PUT /fields</td><td>{"object":"Product","field":"shelfLife","enabled":true,"label":"..."}: watch a
/// field of an SCO object, or switch a watch on or off</td></tr>
/// <tr><td>POST /scan</td><td>look for changes made outside Humidity Guard now</td></tr>
/// </table>
Class HGuard.API.Audit Extends HGuard.API.Base
{

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/changes" Method="GET" Call="Changes"/>
<Route Url="/fields" Method="GET" Call="Fields"/>
<Route Url="/fields" Method="PUT" Call="SetField"/>
<Route Url="/scan" Method="POST" Call="Scan"/>
</Routes>
}

ClassMethod Changes() As %Status
{
	set sc = ##class(HGuard.Audit.Trail).Scan(.detected)
	if $$$ISERR(sc) quit ..Fail(..#HTTP500INTERNALSERVERERROR, $system.Status.GetErrorText(sc))
	set site = ##class(HGuard.Visitor.Warehouse).Site()
	set filter = {"site":(site), "object":(..Param("object")), "uid":(..Param("uid")), "field":(..Param("field")), "issue":(..Param("issue"))}
	do filter.%Set("hideSetup", (..Param("hideSetup") = 1) || (..Param("hideSetup") = "true"), "boolean")
	set limit = ..Param("limit")
	if (limit '= "") && (limit '? 1.3N) quit ..Fail(..#HTTP400BADREQUEST, "limit must be a whole number from 1 to 500")
	set changes = ##class(HGuard.Audit.Trail).Changes(filter, $select(limit = "":50, 1:+limit))
	quit ..Reply({"changes":(changes), "count":(changes.%Size()), "detectedNow":(detected), "setupEntries":(##class(HGuard.Audit.Trail).SetupCount(site)), "fields":(##class(HGuard.Audit.Watch).List())})
}

ClassMethod Fields() As %Status
{
	quit ..Reply(##class(HGuard.Audit.Watch).List())
}

ClassMethod SetField() As %Status
{
	set body = ..Body()
	if '$isobject(body) || (body.object = "") || (body.field = "") quit ..Fail(..#HTTP400BADREQUEST, "Send {""object"":""ProductInventory"",""field"":""storageZone"",""enabled"":true}")
	set enabled = $select(body.%IsDefined("enabled"):''body.enabled, 1:1)
	set sc = ##class(HGuard.Audit.Watch).Set(body.object, body.field, enabled, body.label, $username)
	if $$$ISERR(sc) quit ..Fail(..#HTTP400BADREQUEST, $system.Status.GetErrorText(sc))
	// a new watch starts from the values it finds now
	set sc = ##class(HGuard.Audit.Trail).Scan()
	if $$$ISERR(sc) quit ..Fail(..#HTTP500INTERNALSERVERERROR, $system.Status.GetErrorText(sc))
	quit ..Reply(##class(HGuard.Audit.Watch).List())
}

ClassMethod Scan() As %Status
{
	set sc = ##class(HGuard.Audit.Trail).Scan(.detected)
	if $$$ISERR(sc) quit ..Fail(..#HTTP500INTERNALSERVERERROR, $system.Status.GetErrorText(sc))
	quit ..Reply({"detected":(detected)})
}

}
