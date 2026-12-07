Include %occInclude

/// REST API of the weather feed's health, under /hguard/api/v1/feed (forwarded from
/// <class>HGuard.API.V1</class>); see <class>HGuard.Feed.Health</class>.
/// <table>
/// <tr><td>GET /[?hours=24]</td><td>recent polls and the streak without the first weather source, the
/// feed issues in SCO, calls and error answers per Humidity Guard host, and the production's errors by
/// host and type</td></tr>
/// <tr><td>POST /drill</td><td>{"polls":3}: fault drill; the weather mock fails every call and the
/// application polls, so the errors and the SCO issue appear (replay and fixture modes only)</td></tr>
/// <tr><td>POST /drill/end</td><td>the weather mock answers again; one poll, which closes the issue</td></tr>
/// </table>
Class HGuard.API.Feed Extends HGuard.API.Base
{

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/" Method="GET" Call="State"/>
<Route Url="/drill" Method="POST" Call="Drill"/>
<Route Url="/drill/end" Method="POST" Call="EndDrill"/>
</Routes>
}

ClassMethod State() As %Status
{
	set hours = ..Param("hours")
	if (hours '= "") && (hours '? 1.3N) quit ..Fail(..#HTTP400BADREQUEST, "hours must be a whole number from 1 to 720")
	quit ..Reply(##class(HGuard.Feed.Health).Stats($select(hours = "":24, 1:+hours)))
}

ClassMethod Drill() As %Status
{
	set body = ..Body(), polls = 3
	if $isobject(body) && (body.polls '= "") {
		if (body.polls '? 1.2N) || (body.polls < 1) || (body.polls > 10) quit ..Fail(..#HTTP400BADREQUEST, "polls must be a whole number from 1 to 10")
		set polls = +body.polls
	}
	set sc = ##class(HGuard.Feed.Health).Drill(polls)
	if $$$ISERR(sc) quit ..Fail("409 Conflict", $system.Status.GetErrorText(sc))
	quit ..Reply(##class(HGuard.Feed.Health).Stats())
}

ClassMethod EndDrill() As %Status
{
	set sc = ##class(HGuard.Feed.Health).EndDrill()
	if $$$ISERR(sc) quit ..Fail(..#HTTP500INTERNALSERVERERROR, $system.Status.GetErrorText(sc))
	quit ..Reply(##class(HGuard.Feed.Health).Stats())
}

}
