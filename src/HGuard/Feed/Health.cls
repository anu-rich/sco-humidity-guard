Include %occInclude

/// Weather feed health: whether the polls get their weather, what the production's errors were, and
/// an SCO issue while the weather feed keeps failing.
/// <ul>
/// <li><b>Errors.</b> <method>Stats</method> reads the errors of the namespace's production from its
/// event log and sums them up per host and error pattern (python/hguard_feed.py: the message with
/// placeholders for its varying details); it also counts the calls and the error answers of each
/// Humidity Guard host from the message headers.</li>
/// <li><b>Polls.</b> The weather router records every poll (<class>HGuard.Feed.Poll</class>): whether
/// the mode's first source answered, the source used and the problem.</li>
/// <li><b>SCO issue.</b> After <parameter>STREAK</parameter> polls in a row without the first source, an
/// SCO issue is opened through SCO's Data API (trigger type externalEvent, impacted object the site): the
/// damp-air alerts may be stale. The next poll that gets the first source again closes it through SCO's
/// closeissue API.</li>
/// </ul>
Class HGuard.Feed.Health
{

/// Polls in a row without the first weather source before an SCO issue is opened.
Parameter STREAK = 3;

/// The issue's trigger object id, how the page finds the feed issues among SCO's issues.
Parameter TRIGGER = "HGuardWeatherFeed";

/// Record one poll and open or close the feed issue. Called by the weather router; never fails the poll.
ClassMethod Record(mode As %String, reason As %String, ok As %Boolean, hasData As %Boolean, source As %String, endpoint As %String, problem As %String)
{
	try {
		set p = ##class(HGuard.Feed.Poll).%New()
		set p.PolledAt = $zdatetime($ztimestamp, 3), p.Mode = mode, p.Reason = reason, p.Ok = ''ok, p.HasData = ''hasData
		set p.Source = source, p.Endpoint = $extract(endpoint, 1, 1000), p.Problem = $extract(problem, 1, 2000)
		do p.%Save()
		do ..Evaluate(problem)
	} catch {}
}

/// Polls in a row, newest first, without the first weather source.
ClassMethod Streak() As %Integer
{
	set n = 0
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 50 Ok FROM HGuard_Feed.Poll ORDER BY ID DESC")
	while rs.%Next() {
		quit:rs.Ok
		set n = n + 1
	}
	quit n
}

/// Open the feed issue after STREAK failed polls; close it once the first source answers again.
ClassMethod Evaluate(problem As %String = "") As %Status
{
	set sc = $$$OK, streak = ..Streak(), open = ..OpenIssue()
	if (streak >= ..#STREAK) && (open = "") {
		set sc = ..OpenFeedIssue("HGUARD-FEED-"_$translate($zdatetime($ztimestamp, 8, 1), ": ", ""), streak)
	} elseif (streak = 0) && (open '= "") {
		set sc = ..CloseFeedIssue(open, "The weather feed answers again: the poll of "_$zdatetime($ztimestamp, 3)_" UTC got its first source.")
	}
	quit sc
}

/// Open the feed issue in SCO through the Data API (trigger type externalEvent, impacted object the site).
ClassMethod OpenFeedIssue(uid As %String, streak As %Integer) As %Status
{
	set issue = {"uid":(uid), "description":("Weather feed failing: "_streak_" polls in a row without the first weather source. Humidity alerts may be stale."),
		"triggerType":"externalEvent", "triggerObjectId":(..#TRIGGER), "impactedObjectType":"Location", "impactedObjectId":(##class(HGuard.Setup).#SITE),
		"severity":2, "status":"open"}
	set code = ##class(HGuard.Util.SCORest).Call("POST", ##class(HGuard.Util.SCORest).Prefix()_"/scdata/v1/issues", issue.%ToJSON(), .body, .error)
	if (code '= 200) && (code '= 201) quit $$$ERROR($$$GeneralError, "SCO did not open the feed issue: HTTP "_code_" "_$extract($select(body '= "":body, 1:error), 1, 300))
	set ^HGuard.State("feedIssue") = uid
	quit $$$OK
}

/// Close the feed issue through SCO's closeissue API with a comment.
ClassMethod CloseFeedIssue(uid As %String, comment As %String) As %Status
{
	set code = ##class(HGuard.Util.SCORest).Call("POST", ##class(HGuard.Util.SCORest).Prefix()_"/scbi/v1/closeissue/"_uid, {"comment":(comment)}.%ToJSON(), .body, .error)
	if ..IssueStatus(uid) '= "closed" quit $$$ERROR($$$GeneralError, "SCO did not close the feed issue "_uid_": HTTP "_code_" "_$extract($select(body '= "":body, 1:error), 1, 300))
	if $get(^HGuard.State("feedIssue")) = uid kill ^HGuard.State("feedIssue")
	quit $$$OK
}

/// The uid of the open feed issue, or "".
ClassMethod OpenIssue() As %String
{
	set uid = $get(^HGuard.State("feedIssue"))
	if uid = "" quit ""
	if ..IssueStatus(uid) = "closed" {
		kill ^HGuard.State("feedIssue")
		quit ""
	}
	quit uid
}

ClassMethod IssueStatus(uid As %String) As %String
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT status FROM SC_Data.Issue WHERE uid = ?", uid)
	quit $select(rs.%Next():rs.status, 1:"")
}

/// The feed and the production at a glance, for the page and GET /hguard/api/v1/feed: recent polls and
/// the streak, the feed issues in SCO, calls and error answers per Humidity Guard host, and the
/// production's errors by host and type over the last <var>hours</var>.
ClassMethod Stats(hours As %Integer = 24) As %DynamicObject
{
	set hours = $select((hours > 0) && (hours <= 720):hours\1, 1:24)
	set stamp = $ztimestamp, now = $zdatetime(stamp, 3)
	set secs = ($piece(stamp, ",", 1) * 86400) + ($piece(stamp, ",", 2) \ 1) - (hours * 3600)
	set from = $zdatetime((secs \ 86400)_","_(secs # 86400), 3)
	set out = {"from":(from), "to":(now), "hours":(hours), "threshold":(..#STREAK)}
	// polls
	set polls = [], total = 0, good = 0
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 12 PolledAt, Mode, Reason, Ok, HasData, Source, Endpoint, Problem FROM HGuard_Feed.Poll ORDER BY ID DESC")
	while rs.%Next() {
		set item = {"at":(rs.PolledAt), "mode":(rs.Mode), "reason":(rs.Reason), "source":(rs.Source), "endpoint":(rs.Endpoint), "problem":(rs.Problem)}
		do item.%Set("ok", +rs.Ok, "boolean")
		do item.%Set("hasData", +rs.HasData, "boolean")
		do polls.%Push(item)
	}
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n, SUM(CASE WHEN Ok = 1 THEN 1 ELSE 0 END) AS good FROM HGuard_Feed.Poll WHERE PolledAt >= ?", from)
	if rs.%Next() set total = +rs.n, good = +rs.good
	set out.polls = {"count":(total), "firstSourceAnswered":(good), "streak":(..Streak()), "recent":(polls)}
	// feed issues in SCO
	set issues = []
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 5 uid, status, resolutionType, description, recordCreatedTime, lastUpdatedTime FROM SC_Data.Issue WHERE triggerObjectId = ? ORDER BY ID DESC", ..#TRIGGER)
	while rs.%Next() {
		do issues.%Push({"uid":(rs.uid), "status":(rs.status), "resolutionType":(rs.resolutionType), "description":(rs.description), "created":(rs.recordCreatedTime), "updated":(rs.lastUpdatedTime)})
	}
	set out.issues = issues, out.openIssue = ..OpenIssue()
	// calls and error answers per Humidity Guard host, from the message headers, newest first. Read in
	// ODBC mode, so the times compare as text whatever their logical form, and the message type is
	// checked in code (1 or Request, 2 or Response).
	set hosts = {}, problems = []
	set stmt = ##class(%SQL.Statement).%New(1)
	set sc = stmt.%Prepare("SELECT TOP 20000 TargetConfigName, SourceConfigName, Type, IsError, TimeCreated FROM Ens.MessageHeader ORDER BY ID DESC")
	if $$$ISERR(sc) {
		do problems.%Push("Message headers: "_$system.Status.GetErrorText(sc))
	} else {
		set rs = stmt.%Execute()
		if rs.%SQLCODE < 0 do problems.%Push("Message headers: SQLCODE "_rs.%SQLCODE_" "_rs.%Message)
		while rs.%Next() {
			quit:rs.%GetData(5)']]from
			set type = rs.%GetData(3), request = (type = 1) || (type = "Request"), answer = (type = 2) || (type = "Response")
			set host = $select(request:rs.%GetData(1), answer && rs.%GetData(4):rs.%GetData(2), 1:"")
			continue:$extract(host, 1, 6)'="HGuard"
			if 'hosts.%IsDefined(host) do hosts.%Set(host, {"host":(host), "calls":0, "errors":0})
			set h = hosts.%Get(host)
			if request { set h.calls = h.calls + 1 } else { set h.errors = h.errors + 1 }
		}
	}
	set list = [], iter = hosts.%GetIterator()
	while iter.%GetNext(.k, .h) { do list.%Push(h) }
	set out.hosts = list, out.problems = problems
	// the production's errors, by host and type (python/hguard_feed.py)
	set rows = []
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 20000 ConfigName, Text, TimeLogged FROM Ens_Util.Log WHERE Type = 2 AND TimeLogged >= ? ORDER BY ID", from)
	while rs.%Next() {
		do rows.%Push({"host":(rs.ConfigName), "text":($extract(rs.Text, 1, 2000)), "time":(rs.TimeLogged)})
	}
	set out.errorCount = rows.%Size()
	set out.errors = [].%FromJSON(##class(HGuard.Feed.Health).Group(rows.%ToJSON()))
	quit out
}

/// Errors summed up per host and pattern (python/hguard_feed.py).
ClassMethod Group(rows As %String) As %String [ Language = python ]
{
    import json
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_feed
    return json.dumps(hguard_feed.group(json.loads(rows))[:50])
}

/// The pattern of one error message (python/hguard_feed.py).
ClassMethod ErrorPattern(text As %String) As %String [ Language = python ]
{
    import iris
    iris.cls('HGuard.Humidity.Py').Path()
    import hguard_feed
    return hguard_feed.error_pattern(text)
}

/// Fault drill: ask the weather mock to fail every call, then poll <var>polls</var> times (each poll
/// fails, and the third opens the feed issue). <method>EndDrill</method> ends it. Only for the modes that
/// use the weather mock.
ClassMethod Drill(polls As %Integer = 3) As %Status
{
	set mode = ##class(HGuard.Humidity.Clock).Mode()
	if mode = "live" quit $$$ERROR($$$GeneralError, "The fault drill uses the weather mock, which live mode does not call; switch to replay or fixture first")
	set sc = ..MockFaults({"service":"all", "status":503, "count":1000})
	if $$$ISERR(sc) quit sc
	for i = 1:1:polls {
		// each poll fails; the failure is recorded by the router
		do ##class(HGuard.Weather.PollService).Run(##class(HGuard.Setup).#SITE, "drill")
	}
	quit $$$OK
}

/// End the fault drill: the weather mock answers again, and one poll gets the first source back.
ClassMethod EndDrill() As %Status
{
	set sc = ..MockFaults({"clear":true})
	if $$$ISERR(sc) quit sc
	quit ##class(HGuard.Weather.PollService).Run(##class(HGuard.Setup).#SITE, "drill end")
}

/// Send the weather mock's fault switch (POST /mock/faults).
ClassMethod MockFaults(body As %DynamicObject) As %Status
{
	set request = ##class(%Net.HttpRequest).%New()
	set request.Server = ##class(HGuard.SCO.Production).MockHost(), request.Port = ##class(HGuard.SCO.Production).MockPort()
	set request.Timeout = 10, request.ContentType = "application/json"
	do request.EntityBody.Write(body.%ToJSON())
	set sc = request.Post("/mock/faults")
	if $$$ISERR(sc) quit $$$ERROR($$$GeneralError, "The weather mock did not answer: "_$system.Status.GetErrorText(sc))
	if request.HttpResponse.StatusCode '= 200 quit $$$ERROR($$$GeneralError, "The weather mock answered HTTP "_request.HttpResponse.StatusCode)
	quit $$$OK
}

}
