/// Asks the weather router to refresh the humidity picture of a site: fetch the forecast for the
/// current mode, write the readings, update the damp windows and the cubes.
Class HGuard.Weather.PollRequest Extends Ens.Request
{

Property SiteId As %String(MAXLEN = 64) [ InitialExpression = "LOC-WARE-001" ];

/// Why the poll runs: schedule, api, replay, mode, start, drill; visit makes a visitor's copy of the warehouse.
Property Reason As %String(MAXLEN = 50);

}
