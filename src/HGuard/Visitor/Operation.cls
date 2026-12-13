Include %occInclude

/// Business operation without adapter, "HGuard Visitors" in the production: the work for a visitor's copy of the
/// warehouse (<class>HGuard.Visitor.Warehouse</class>). A request with the reason "visit" makes the copy; every request
/// brings the copy's outlook and damp window to where its clock stands, and SCO's task looks at once
/// (<method>HGuard.Humidity.Engine.Follow</method>). No weather is fetched, so a visitor's fault drill on the weather
/// feed does not stop the others. The production has this item only with the setting VISITORS.
Class HGuard.Visitor.Operation Extends Ens.BusinessOperation
{

Parameter INVOCATION = "Queue";

XData MessageMap
{
<MapItems>
<MapItem MessageType="HGuard.Weather.PollRequest">
<Method>Follow</Method>
</MapItem>
</MapItems>
}

Method Follow(request As HGuard.Weather.PollRequest, Output response As HGuard.Weather.PollResponse) As %Status
{
	set sc = $$$OK, made = 0
	try {
		set response = ##class(HGuard.Weather.PollResponse).%New(), site = request.SiteId
		if request.Reason = "visit" {
			$$$ThrowOnError(##class(HGuard.Visitor.Warehouse).Make(site))
			set made = 1
		}
		set result = ##class(HGuard.Humidity.Engine).Follow(site)
		set response.Mode = "replay", response.Clock = ##class(HGuard.Humidity.Clock).Now(site)
		set response.Level = result.level, response.Source = result.source, response.WindowUid = result.windowUid, response.Readings = 0
	} catch ex {
		set sc = ex.AsStatus()
		// the visitor will not get this copy
		if made do ##class(HGuard.Visitor.Warehouse).Remove(##class(HGuard.Visitor.Warehouse).Number(request.SiteId))
	}
	quit sc
}

}
