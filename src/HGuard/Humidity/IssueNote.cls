/// What Humidity Guard knows about one SCO issue: the full analysis it gave SCO (SCO keeps the short
/// form in the issue's analysis record), and the shift lead's decision with its outcome.
Class HGuard.Humidity.IssueNote Extends %Persistent
{

Property IssueUid As %String(MAXLEN = 256) [ Required ];

Property WindowUid As %String(MAXLEN = 128);

Property SiteId As %String(MAXLEN = 64);

/// The analysis as JSON (see <method>HGuard.Humidity.Analysis.Analyze</method>).
Property Analysis As %String(MAXLEN = "");

/// The user who answered on the Humidity Guard page, the option and the comment, recorded before the
/// page asks SCO to complete the workflow task (SCO's task answer does not carry the page user).
Property RequestedBy As %String(MAXLEN = 128);

Property RequestedOption As %String(MAXLEN = 20);

Property Comment As %String(MAXLEN = 1000);

/// A, B, C or the action that ended the task.
Property Decision As %String(MAXLEN = 50);

Property DecidedBy As %String(MAXLEN = 128);

/// Real time of the decision (an audit field, not used in any calculation).
Property DecidedAt As %TimeStamp;

Property Outcome As %String(MAXLEN = 2000);

/// The lot moves made for the decision, as JSON.
Property Moves As %String(MAXLEN = "");

Index IssueKey On IssueUid [ Unique ];

ClassMethod For(issueUid As %String) As HGuard.Humidity.IssueNote
{
	set note = ..IssueKeyOpen(issueUid)
	if '$isobject(note) set note = ..%New(), note.IssueUid = issueUid
	quit note
}

/// The note as JSON, or {} when there is none.
ClassMethod Get(issueUid As %String) As %DynamicObject
{
	set note = ..IssueKeyOpen(issueUid)
	if '$isobject(note) quit {}
	set out = {"issueUid":(note.IssueUid), "windowUid":(note.WindowUid), "siteId":(note.SiteId), "decision":(note.Decision), "decidedBy":(note.DecidedBy), "decidedAt":(note.DecidedAt), "comment":(note.Comment), "outcome":(note.Outcome)}
	set out.analysis = $select(note.Analysis = "":{}, 1:{}.%FromJSON(note.Analysis))
	set out.moves = $select(note.Moves = "":[], 1:[].%FromJSON(note.Moves))
	quit out
}

}
