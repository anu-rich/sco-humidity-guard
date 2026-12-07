Include %occInclude

/// The issue analysis behind the BPL HGuard.BP.HumidityAnalysis, and the decision it carries out.
/// <p><b>Which lots:</b> a lot is at risk when the modelled humidity in its zone, during the damp
/// window, reaches the product's critical relative humidity (python/hguard_indoor.py).</p>
/// <p><b>Severity</b> (1 to 3): 3 when a lot of a High-sensitivity product is at risk, 2 when only
/// Medium ones are, 1 when none is.<br/>
/// <b>Urgency</b> (1 to 3): from the clock to the first hour a zone reaches a lot's limit: 2 hours or
/// less 3, up to 8 hours 2, later 1.</p>
/// <p><b>Options</b> offered to the shift lead: A move the lots at risk to the climate room C
/// (recommended when C has room), B keep them and cover the pallets with the dock doors closed between
/// trucks, C no action.</p>
Class HGuard.Humidity.Analysis
{

/// The zone that protects humidity-sensitive goods.
Parameter SAFEZONE = "C";

/// Minutes to move one lot (pallet) with a forklift, for the time estimate of option A.
Parameter MINUTESPERLOT = 10;

/// Analyse an SCO issue raised by the KPI HGuardDampWindowAhead. Saves and returns the analysis.
ClassMethod Analyze(issueUid As %String) As %DynamicObject
{
	set issue = ..Issue(issueUid)
	set window = ##class(HGuard.Humidity.Windows).Get(issue.impactedObjectId)
	if window.uid = "" {
		// not a window issue: fall back to the site outlook
		set outlook = ##class(HGuard.Humidity.Outlook).Get($select(issue.impactedObjectId '= "":issue.impactedObjectId, 1:"LOC-WARE-001"))
		set window = {"uid":"", "locationId":(outlook.siteId), "hours":0, "peak":0}
		if $isobject(outlook.window) set window.start = outlook.window.start, window.end = outlook.window.end, window.hours = outlook.window.hours, window.peak = outlook.window.peak
	}
	set result = ..Assess(window)
	set result.issueUid = issueUid
	set note = ##class(HGuard.Humidity.IssueNote).For(issueUid)
	set note.WindowUid = window.uid, note.SiteId = window.locationId, note.Analysis = result.%ToJSON()
	$$$ThrowOnError(note.%Save())
	quit result
}

/// The assessment of a damp window at the current clock: lots at risk, zone peaks, severity,
/// urgency, texts and options. Also used by the status page for the live picture.
ClassMethod Assess(window As %DynamicObject) As %DynamicObject
{
	set site = window.locationId, now = ##class(HGuard.Humidity.Clock).Now()
	set result = {"siteId":(site), "clock":(now), "window":(window), "lots":[], "zonePeaks":{}, "severity":1, "urgency":1}
	if window.start = "" {
		set result.rootCause = "No damp window is forecast.", result.impact = "No lots at risk.", result.recommendation = "No action needed."
		set result.options = []
		quit result
	}
	set readings = ##class(HGuard.Humidity.Readings).Indoor(site, window.start, window.end)
	set lots = ..Lots(site), products = ..Products()
	set exposure = [].%FromJSON(##class(HGuard.Humidity.Py).Exposure(lots.%ToJSON(), products.%ToJSON(), readings.%ToJSON(), {"start":(window.start), "end":(window.end)}.%ToJSON()))
	set peaks = {}.%FromJSON(##class(HGuard.Humidity.Py).ZonePeaks(readings.%ToJSON(), window.start, window.end))
	set result.lots = exposure, result.zonePeaks = peaks
	// severity and urgency
	set severity = 1, first = ""
	set iter = exposure.%GetIterator()
	while iter.%GetNext(.k, .lot) {
		if lot.sensitivity = "High" set severity = 3
		if (lot.sensitivity = "Medium") && (severity < 2) set severity = 2
		if (lot.reachesAt '= "") && ((first = "") || (first ] lot.reachesAt)) set first = lot.reachesAt
	}
	set urgency = 1
	if first '= "" {
		set hours = ##class(HGuard.Humidity.Clock).HoursBetween(now, first)
		set urgency = $select(hours <= 2:3, hours <= 8:2, 1:1)
		set result.hoursUntilLimit = hours, result.limitReachedAt = first, result.limitReachedLocal = ##class(HGuard.Humidity.Py).Local(first)
	}
	set result.severity = severity, result.urgency = urgency
	// zone C room
	set free = ..FreeLots(site, ..#SAFEZONE), result.safeZone = ..#SAFEZONE, result.safeZoneFree = free
	// texts
	set n = exposure.%Size(), startLocal = ##class(HGuard.Humidity.Py).Local(window.start), endLocal = ##class(HGuard.Humidity.Py).Local(window.end)
	set result.windowLocal = {"start":(startLocal), "end":(endLocal)}
	set text = "Outdoor relative humidity at or above 85 % for "_window.hours_" h from "_startLocal_" to "_$piece(endLocal, " ", 4)_" (peak "_window.peak_" %)."
	set zonesText = ""
	if n {
		set z = "", zoneList = ..ZonesOf(exposure)
		for i = 1:1:$listlength(zoneList) {
			set z = $list(zoneList, i), p = peaks.%Get(z)
			set zonesText = zonesText_$select(zonesText = "":"", 1:"; ")_"zone "_z_" is modelled to reach "_$select($isobject(p):p.peak, 1:"?")_" % with the dock doors open"
		}
		set text = text_" "_$zconvert($extract(zonesText), "U")_$extract(zonesText, 2, *)_", from "_result.limitReachedLocal_"."
	}
	set result.rootCause = text
	if n {
		set list = ""
		set iter = exposure.%GetIterator()
		while iter.%GetNext(.k, .lot) {
			set list = list_$select(list = "":"", 1:", ")_lot.productName_" ("_$fnumber(lot.quantity, ",", 0)_" units, "_lot.zoneId_", limit "_lot.criticalRh_" %)"
		}
		set result.impact = n_" lot"_$select(n = 1:"", 1:"s")_" at risk: "_list_"."
		set result.recommendation = "Move the "_$select(n = 1:"lot", 1:n_" lots")_" to climate room "_..#SAFEZONE_" before "_result.limitReachedLocal_"."
	} else {
		set result.impact = "No lot is in a zone that reaches its product's limit during the window."
		set result.recommendation = "Keep the dock doors closed between trucks."
	}
	// options
	set feasible = (free >= n)
	set options = []
	if n {
		do options.%Push({"optionNumber":"A", "optionName":("Move "_n_" lot"_$select(n = 1:"", 1:"s")_" to zone "_..#SAFEZONE), "description":("Move the lots at risk to climate room "_..#SAFEZONE_" ("_free_" free positions)."), "feasibility":($select(feasible:3, 1:1)), "recommended":(feasible), "timeImpact":(n * ..#MINUTESPERLOT), "costImpact":0})
		do options.%Push({"optionNumber":"B", "optionName":"Cover the pallets in place", "description":"Keep the lots where they are, cover the pallets with film and keep the dock doors closed between trucks.", "feasibility":2, "recommended":('feasible), "timeImpact":15, "costImpact":0})
		do options.%Push({"optionNumber":"C", "optionName":"No action", "description":"Accept the risk; the goods may take up moisture.", "feasibility":3, "recommended":0, "timeImpact":0, "costImpact":0})
	}
	set result.options = options
	quit result
}

/// Copy the analysis into SCO's analysis record and scenarios (context of the BPL), and prepare the
/// workflow task. Texts are cut to the lengths SCO's analysis record accepts.
ClassMethod Fill(context As SC.Core.BP.IssueContext, result As %DynamicObject) As %Status
{
	set a = context.analysis
	set a.severity = result.severity, a.urgency = result.urgency
	set cls = "SC.Core.Data.Internal.IssueAnalysis"
	set a.rootCauseAnalysis = ..Fit(result.rootCause, cls, "rootCauseAnalysis")
	set a.impactAnalysis = ..Fit(result.impact, cls, "impactAnalysis")
	set a.recommendation = ..Fit(result.recommendation, cls, "recommendation")
	set iter = result.options.%GetIterator(), scls = "SC.Core.Data.Internal.ActionScenario"
	while iter.%GetNext(.k, .o) {
		$$$ThrowOnError(context.createNewScenario())
		set s = context.newScenario
		set s.optionNumber = o.optionNumber, s.optionName = ..Fit(o.optionName, scls, "optionName")
		set s.description = ..Fit(o.description, scls, "description"), s.feasibility = o.feasibility
		set s.recommended = o.recommended, s.timeImpact = o.timeImpact, s.costImpact = o.costImpact
		$$$ThrowOnError(context.addScenarioToAnalysis())
	}
	quit $$$OK
}

/// The workflow task text for the shift lead: {subject, message, actions}.
ClassMethod Task(result As %DynamicObject) As %DynamicObject
{
	set n = result.lots.%Size()
	set subject = "Damp air at the Harrisburg DC from "_result.windowLocal.start_": move "_n_" lot"_$select(n = 1:"", 1:"s")_" to zone "_..#SAFEZONE_"?"
	set message = result.rootCause_$char(10)_result.impact_$char(10)_$char(10)
	set iter = result.options.%GetIterator(), actions = ""
	while iter.%GetNext(.k, .o) {
		set message = message_o.optionNumber_": "_o.optionName_". "_o.description_$select(o.recommended:" (recommended)", 1:"")_$char(10)
		set actions = actions_$select(actions = "":"", 1:",")_o.optionNumber
	}
	set message = message_$char(10)_"Answer on the Humidity Guard page, or with SCO's completeissueworkflow API."
	quit {"subject":($extract(subject, 1, 250)), "message":(message), "actions":(actions)}
}

/// Carry out the shift lead's decision for an issue and report it to SCO. Option A moves the lots
/// at risk to the climate room through SCO's Data API (custom attribute storageZone). When the
/// decision came through SCO's completeissueworkflow API, SCO is told the action succeeded
/// (WorkflowActionStatus), which closes the issue; when it was made in the Workflow inbox instead,
/// the issue is closed through SCO's closeissue API with a note.
ClassMethod Decide(issueUid As %String, option As %String, user As %String = "") As %String
{
	set note = ##class(HGuard.Humidity.IssueNote).For(issueUid)
	set analysis = $select(note.Analysis = "":{"lots":[]}, 1:{}.%FromJSON(note.Analysis))
	set moves = [], outcome = "", failed = 0
	if option = "A" {
		set iter = analysis.lots.%GetIterator()
		while iter.%GetNext(.k, .lot) {
			set code = ##class(HGuard.Util.SCORest).Call("PATCH", ##class(HGuard.Util.SCORest).Prefix()_"/scdata/v1/productinventories/"_lot.uid, {"storageZone":(..#SAFEZONE)}.%ToJSON(), .body, .error)
			set ok = (code = 200)
			if 'ok set failed = failed + 1
			do moves.%Push({"lot":(lot.uid), "product":(lot.productName), "from":(lot.zoneId), "to":(..#SAFEZONE), "ok":(ok), "http":(code)})
		}
		set outcome = "Moved "_(moves.%Size() - failed)_" of "_moves.%Size()_" lots to zone "_..#SAFEZONE_"."
	} elseif option = "B" {
		set outcome = "Lots kept in place; pallets covered and dock doors kept closed between trucks."
	} elseif option = "C" {
		set outcome = "No action taken."
	} else {
		set outcome = "No decision: "_option
	}
	set note.Decision = option, note.DecidedBy = user, note.DecidedAt = $zdatetime($horolog, 3), note.Outcome = outcome, note.Moves = moves.%ToJSON()
	do note.%Save()
	// SCO's completeissueworkflow completes the workflow task (which resumes this process) before it
	// marks the issue "workflow action triggered", so give it a moment. A task answered in the Workflow
	// inbox never gets that status.
	set deadline = $zhorolog + 20, status = ""
	for {
		set status = ..Issue(issueUid).status
		quit:(status = "workflow action triggered")||(status = "closed")||($zhorolog > deadline)
		hang 0.5
	}
	if status = "workflow action triggered" {
		set sc = ##class(SC.Core.Util.IssueUtil).WorkflowActionStatus(issueUid, $select(failed:$$$ERROR($$$GeneralError, outcome), 1:$$$OK))
		if $$$ISERR(sc) set outcome = outcome_" (SCO: "_$system.Status.GetErrorText(sc)_")"
	} elseif (status '= "closed") && ($listfind($listbuild("A", "B", "C"), option)) {
		set comment = "Option "_option_" chosen in the Workflow inbox"_$select(user '= "":" by "_user, 1:"")_". "_outcome
		// closeissue needs a JSON body (without one SCO answers 415); read the issue back to know the result
		set code = ##class(HGuard.Util.SCORest).Call("POST", ##class(HGuard.Util.SCORest).Prefix()_"/scbi/v1/closeissue/"_issueUid, {"comment":($extract(comment, 1, 1000))}.%ToJSON(), .body, .error)
		if ..Issue(issueUid).status '= "closed" {
			set outcome = outcome_" SCO did not close the issue (closeissue HTTP "_code_" "_$extract($select(body '= "":body, 1:error), 1, 200)_"); it closes by itself when the damp window passes."
		}
	}
	set note.Outcome = outcome
	do note.%Save()
	quit outcome
}

/// The SCO issue as a dynamic object (selected fields), or {} when unknown.
ClassMethod Issue(issueUid As %String) As %DynamicObject
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, status, resolutionType, impactedObjectType, impactedObjectId, severity, urgency, description FROM SC_Data.Issue WHERE uid = ?", issueUid)
	if (rs.%SQLCODE < 0) || 'rs.%Next() quit {}
	quit {"uid":(rs.uid), "status":(rs.status), "resolutionType":(rs.resolutionType), "impactedObjectType":(rs.impactedObjectType), "impactedObjectId":(rs.impactedObjectId), "severity":(rs.severity), "urgency":(rs.urgency), "description":(rs.description)}
}

/// In-stock lots of a site with their zone (SCO custom attribute storageZone).
ClassMethod Lots(site As %String) As %DynamicArray
{
	set out = []
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, productId, quantity, storageZone FROM SC_Data.ProductInventory WHERE siteLocationId = ? AND quantity > 0", site)
	while rs.%Next() {
		do out.%Push({"uid":(rs.uid), "productId":(rs.productId), "quantity":(+rs.quantity), "storageZone":(rs.storageZone)})
	}
	quit out
}

/// Products with a humidity sensitivity (SCO custom attributes), keyed by product id.
ClassMethod Products() As %DynamicObject
{
	set out = {}
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, name, humiditySensitivity, criticalHumidity FROM SC_Data.Product WHERE humiditySensitivity IS NOT NULL")
	while rs.%Next() {
		do out.%Set(rs.uid, {"productName":(rs.name), "humiditySensitivity":(rs.humiditySensitivity), "criticalRelativeHumidity":(+rs.criticalHumidity)})
	}
	quit out
}

/// Free lot positions in a zone: its capacity minus the in-stock lots stored there.
ClassMethod FreeLots(site As %String, zone As %String) As %Integer
{
	set capacity = 0
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT CapacityLots FROM HGuard_Zone.Zone WHERE SiteLocationId = ? AND ZoneId = ?", site, zone)
	if rs.%Next() set capacity = +rs.CapacityLots
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.ProductInventory WHERE siteLocationId = ? AND storageZone = ? AND quantity > 0", site, zone)
	set used = $select(rs.%Next():+rs.n, 1:0)
	quit capacity - used
}

/// The distinct zones of the lots at risk, in order of appearance.
ClassMethod ZonesOf(exposure As %DynamicArray) As %List
{
	set out = "", iter = exposure.%GetIterator()
	while iter.%GetNext(.k, .lot) {
		if '$listfind(out, lot.zoneId) set out = out_$listbuild(lot.zoneId)
	}
	quit out
}

/// Text cut to the MAXLEN of a %String property (50 when the property does not set one).
ClassMethod Fit(text As %String, class As %String, property As %String) As %String
{
	set max = 50
	try {
		set p = ##class(%Dictionary.CompiledProperty).%OpenId(class_"||"_property)
		if $isobject(p) {
			if p.Parameters.IsDefined("MAXLEN") {
				set max = p.Parameters.GetAt("MAXLEN")
			}
		}
	} catch {}
	if (max = "") || ($length(text) <= max) quit text
	quit $extract(text, 1, max - 3)_"..."
}

/// The text limits of SCO's analysis record, for the start log: "rootCauseAnalysis=..., ...".
ClassMethod Limits() As %String
{
	set out = ""
	for prop = "rootCauseAnalysis", "impactAnalysis", "recommendation", "supportingData", "actionTaken" {
		set max = "?"
		try {
			set p = ##class(%Dictionary.CompiledProperty).%OpenId("SC.Core.Data.Internal.IssueAnalysis||"_prop)
			set max = $select('$isobject(p):"none", p.Parameters.IsDefined("MAXLEN"):p.Parameters.GetAt("MAXLEN"), 1:"default")
		} catch {}
		set out = out_$select(out = "":"", 1:", ")_prop_"="_$select(max = "":"unlimited", 1:max)
	}
	quit out
}

}
