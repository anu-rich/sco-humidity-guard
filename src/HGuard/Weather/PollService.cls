Include %occInclude

/// Business service without an adapter: runs a poll through the production on request and waits
/// for it (used by the REST API, the container start hook and the tests). A request for a visitor's copy of the
/// warehouse goes to "HGuard Visitors", which needs no weather (<class>HGuard.Visitor.Operation</class>).
Class HGuard.Weather.PollService Extends Ens.BusinessService
{

Parameter ADAPTER;

Property Target As Ens.DataType.ConfigName [ InitialExpression = "HGuard Weather Router" ];

Property Visitors As Ens.DataType.ConfigName [ InitialExpression = "HGuard Visitors" ];

Parameter SETTINGS = "Target:Basic,Visitors:Basic";

/// The production item name of this service.
Parameter ITEM = "HGuard Weather Poll";

Method OnProcessInput(pInput As HGuard.Weather.PollRequest, Output pOutput As HGuard.Weather.PollResponse) As %Status
{
	set copy = ##class(HGuard.Visitor.Warehouse).Number(pInput.SiteId)
	quit ..SendRequestSync($select(copy:..Visitors, 1:..Target), pInput, .pOutput, 300)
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
