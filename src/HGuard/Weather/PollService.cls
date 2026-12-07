Include %occInclude

/// Business service without an adapter: runs a poll through the production on request and waits
/// for it (used by the REST API, the container start hook and the tests).
Class HGuard.Weather.PollService Extends Ens.BusinessService
{

Parameter ADAPTER;

Property Target As Ens.DataType.ConfigName [ InitialExpression = "HGuard Weather Router" ];

Parameter SETTINGS = "Target:Basic";

/// The production item name of this service.
Parameter ITEM = "HGuard Weather Poll";

Method OnProcessInput(pInput As HGuard.Weather.PollRequest, Output pOutput As HGuard.Weather.PollResponse) As %Status
{
	quit ..SendRequestSync(..Target, pInput, .pOutput, 300)
}

/// Run one poll through the production and wait for the result.
ClassMethod Run(site As %String = "LOC-WARE-001", reason As %String = "api", Output response As HGuard.Weather.PollResponse) As %Status
{
	set response = ""
	set sc = ##class(Ens.Director).CreateBusinessService(..#ITEM, .service)
	if $$$ISERR(sc) quit sc
	set request = ##class(HGuard.Weather.PollRequest).%New()
	set request.SiteId = site, request.Reason = reason
	quit service.ProcessInput(request, .response)
}

}
