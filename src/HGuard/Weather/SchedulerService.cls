/// Business service on a timer (Ens.InboundAdapter, CallInterval): asks the weather router for a
/// poll when there is something new: in replay and fixture modes when the clock or the mode changed,
/// in live mode every LivePollMinutes.
Class HGuard.Weather.SchedulerService Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

Property SiteId As %String(MAXLEN = 64) [ InitialExpression = "LOC-WARE-001" ];

Property LivePollMinutes As %Integer [ InitialExpression = 60 ];

Property Target As Ens.DataType.ConfigName [ InitialExpression = "HGuard Weather Router" ];

Parameter SETTINGS = "SiteId:Basic,LivePollMinutes:Basic,Target:Basic";

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
	if '##class(HGuard.Humidity.Engine).Due(..SiteId, ..LivePollMinutes) quit $$$OK
	set request = ##class(HGuard.Weather.PollRequest).%New()
	set request.SiteId = ..SiteId, request.Reason = "schedule"
	quit ..SendRequestSync(..Target, request, .response, 300)
}

}
