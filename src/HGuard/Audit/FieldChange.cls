/// One change of a watched field (see <class>HGuard.Audit.Trail</class>): which record and field, the
/// value before and after, when, who and through which channel, and why (with the SCO issue and the
/// decision when the change carries one out).
Class HGuard.Audit.FieldChange Extends %Persistent
{

/// SCO data model object, for example ProductInventory.
Property ObjectName As %String(MAXLEN = 64) [ Required ];

/// The record's uid.
Property ObjectId As %String(MAXLEN = 256) [ Required ];

Property Field As %String(MAXLEN = 64) [ Required ];

Property OldValue As %String(MAXLEN = 1000);

Property NewValue As %String(MAXLEN = 1000);

/// Real time of the change in UTC (for a change made outside Humidity Guard: when it was noticed).
Property ChangedAt As %TimeStamp [ Required ];

/// The humidity clock at that moment (the replay hour in replay mode), UTC text.
Property ClockAt As %String(MAXLEN = 30);

/// The IRIS user who made or decided the change; empty when IRIS does not know it (a change made
/// outside Humidity Guard).
Property ChangedBy As %String(MAXLEN = 128);

/// How the change was made: "Humidity Guard page", "Workflow decision on the page", "Workflow inbox",
/// "Replay reset", "Setup" or "Outside Humidity Guard".
Property Channel As %String(MAXLEN = 64);

Property Reason As %String(MAXLEN = 2000);

/// The SCO issue the change carries out a decision for, if any.
Property IssueUid As %String(MAXLEN = 256);

/// The option chosen for that issue (A, B or C).
Property Decision As %String(MAXLEN = 20);

/// The damp window (HumidityWindow uid) behind the issue.
Property WindowUid As %String(MAXLEN = 128);

/// True when Humidity Guard noticed the change by comparing with the last known value.
Property Detected As %Boolean [ InitialExpression = 0 ];

Index RecordKey On (ObjectName, ObjectId, Field);

Index ChangedAtIdx On ChangedAt;

Index IssueIdx On IssueUid;

/// The change as JSON for the REST API and the page.
Method ToJSON() As %DynamicObject
{
	set out = {"id":(..%Id()), "object":(..ObjectName), "uid":(..ObjectId), "field":(..Field), "from":(..OldValue), "to":(..NewValue),
		"changedAt":(..ChangedAt), "clockAt":(..ClockAt), "changedBy":(..ChangedBy), "channel":(..Channel), "reason":(..Reason),
		"issueUid":(..IssueUid), "decision":(..Decision), "windowUid":(..WindowUid)}
	do out.%Set("detected", +..Detected, "boolean")
	quit out
}

}
