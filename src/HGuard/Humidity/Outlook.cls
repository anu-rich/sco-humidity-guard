/// The latest humidity outlook of a site, written by every poll (see <class>HGuard.Humidity.Engine</class>).
/// Level is High, Watch or Normal by the rule in python/hguard_weather.py.
Class HGuard.Humidity.Outlook Extends %Persistent
{

Property SiteId As %String(MAXLEN = 64) [ Required ];

Property Level As %String(MAXLEN = 16);

Property Mode As %String(MAXLEN = 16);

/// The humidity clock when the outlook was made (UTC text).
Property Clock As %String(MAXLEN = 30);

Property Source As %String(MAXLEN = 40);

/// The URL the outdoor values came from (the weather mock or the real service).
Property Endpoint As %String(MAXLEN = 1000);

Property Note As %String(MAXLEN = 500);

Property RunId As %String(MAXLEN = 64);

/// The damp window under way or next (HumidityWindow uid), if any.
Property WindowUid As %String(MAXLEN = 128);

Property WindowStart As %String(MAXLEN = 30);

Property WindowEnd As %String(MAXLEN = 30);

Property WindowHours As %Integer;

Property WindowPeak As %Numeric(SCALE = 1);

Property DampHoursAhead As %Integer;

Property PeakAhead As %Numeric(SCALE = 1);

/// The full outlook as returned by the Python rule (JSON).
Property Detail As %String(MAXLEN = "");

Index SiteKey On SiteId [ Unique ];

ClassMethod Store(site As %String, mode As %String, outlook As %DynamicObject, source As %String, note As %String, runId As %String, windowUid As %String, endpoint As %String = "") As %Status
{
	set row = ..SiteKeyOpen(site)
	if '$isobject(row) set row = ..%New(), row.SiteId = site
	set row.Level = outlook.level, row.Mode = mode, row.Clock = outlook.now, row.Source = source, row.Note = note, row.Endpoint = endpoint
	set row.RunId = runId, row.WindowUid = windowUid, row.DampHoursAhead = outlook.dampHoursAhead, row.PeakAhead = outlook.peakAhead
	set w = outlook.window
	if $isobject(w) {
		set row.WindowStart = w.start, row.WindowEnd = w.end, row.WindowHours = w.hours, row.WindowPeak = w.peak
	} else {
		set row.WindowStart = "", row.WindowEnd = "", row.WindowHours = "", row.WindowPeak = ""
	}
	set row.Detail = outlook.%ToJSON()
	quit row.%Save()
}

/// The outlook of a site as JSON, or {} before the first poll.
ClassMethod Get(site As %String) As %DynamicObject
{
	set row = ..SiteKeyOpen(site)
	if '$isobject(row) quit {}
	set out = {"siteId":(row.SiteId), "level":(row.Level), "mode":(row.Mode), "clock":(row.Clock), "source":(row.Source), "endpoint":(row.Endpoint), "note":(row.Note), "runId":(row.RunId), "windowUid":(row.WindowUid), "dampHoursAhead":(+row.DampHoursAhead)}
	do out.%Set("peakAhead", $select(row.PeakAhead = "":"", 1:+row.PeakAhead), $select(row.PeakAhead = "":"null", 1:"number"))
	if row.WindowStart '= "" {
		set out.window = {"start":(row.WindowStart), "end":(row.WindowEnd), "hours":(+row.WindowHours), "peak":(+row.WindowPeak), "startLocal":(##class(HGuard.Humidity.Py).Local(row.WindowStart)), "endLocal":(##class(HGuard.Humidity.Py).Local(row.WindowEnd))}
	} else {
		do out.%Set("window", "", "null")
	}
	quit out
}

}
