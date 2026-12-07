/// Weather feed health (HGuard.Feed.*): error patterns, the poll record, and an open feed issue that does
/// not disturb SCO's per-minute task chain.
Class HGuard.Test.FeedTest Extends %UnitTest.TestCase
{

Method TestErrorPatterns()
{
	set one = ##class(HGuard.Feed.Health).ErrorPattern("ERROR #5001: Open-Meteo answered HTTP 503 at http://weather-mock:8080/v1/archive?latitude=40.264070&timezone=GMT: {""error"": true}")
	set two = ##class(HGuard.Feed.Health).ErrorPattern("ERROR #5001: Open-Meteo answered HTTP 503 at http://weather-mock:8080/v1/archive?latitude=41&timezone=GMT: {""error"": true}")
	do $$$AssertEquals(one, two, "the same error with other details has the same pattern")
	do $$$AssertTrue(one [ "HTTP 503", "the HTTP status stays in the pattern")
	do $$$AssertTrue(one [ "#5001", "the error code stays in the pattern")
	set three = ##class(HGuard.Feed.Health).ErrorPattern("ERROR #5001: Open-Meteo answered HTTP 404 at http://weather-mock:8080/v1/archive?latitude=41: {""error"": true}")
	do $$$AssertNotEquals(one, three, "another HTTP status is another pattern")
}

Method TestPollsAreRecorded()
{
	set stats = ##class(HGuard.Feed.Health).Stats(24)
	do $$$AssertTrue(stats.polls.count >= 1, "the start poll is recorded")
	do $$$AssertEquals(stats.polls.streak, 0, "the weather mock answered")
	do $$$AssertTrue($isobject(stats.errors) && $isobject(stats.hosts), "errors by type and calls per host")
	do $$$AssertEquals(stats.problems.%Size(), 0, "the statistics read without SQL problems: "_stats.problems.%ToJSON())
	set calls = 0, iter = stats.hosts.%GetIterator()
	while iter.%GetNext(.k, .h) {
		if h.host = "HGuard Open-Meteo Mock" set calls = h.calls
	}
	do $$$AssertTrue(calls >= 1, "the weather mock's operation was called (message headers): "_stats.hosts.%ToJSON())
}

Method TestMasterTaskRunsWithAnOpenFeedIssue()
{
	set uid = "HGUARD-FEED-UNITTEST-"_$job
	set sc = ##class(HGuard.Feed.Health).OpenFeedIssue(uid, 3)
	do $$$AssertStatusOK(sc, "SCO opens the feed issue")
	do $$$AssertEquals(##class(HGuard.Feed.Health).IssueStatus(uid), "open")
	set sc = $$$OK
	try {
		set sc = ##class(SC.Tasks.MasterTask).%New().OnTask()
	} catch ex {
		set sc = ex.AsStatus()
	}
	do $$$AssertStatusOK(sc, "SC.Tasks.MasterTask with an open feed issue")
	set sc = ##class(HGuard.Feed.Health).CloseFeedIssue(uid, "Closed by the unit test")
	do $$$AssertStatusOK(sc, "SCO closes the feed issue")
	do $$$AssertEquals(##class(HGuard.Feed.Health).IssueStatus(uid), "closed")
}

}
