/// The outcome of one humidity poll (written by <class>HGuard.Weather.Router</class>): whether the
/// mode's first weather source answered, which source was used in the end, and what went wrong.
Class HGuard.Feed.Poll Extends %Persistent
{

/// Real time of the poll in UTC.
Property PolledAt As %TimeStamp [ Required ];

/// replay, fixture or live
Property Mode As %String(MAXLEN = 16);

/// Why the poll ran: schedule, api, replay, mode, start, drill.
Property Reason As %String(MAXLEN = 50);

/// True when the mode's first source answered (the archive in replay, Open-Meteo in fixture and live).
Property Ok As %Boolean;

/// True when the poll produced readings at all (from the first source, the NWS or the recording).
Property HasData As %Boolean;

Property Source As %String(MAXLEN = 40);

Property Endpoint As %String(MAXLEN = 1000);

/// What went wrong, as the operations reported it.
Property Problem As %String(MAXLEN = 2000);

Index PolledAtIdx On PolledAt;

}
