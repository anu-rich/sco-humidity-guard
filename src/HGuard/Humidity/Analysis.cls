Include %occInclude

/// The issue analysis behind the BPL HGuard.BP.HumidityAnalysis, and the decision it carries out.
/// <p><b>Lots at risk:</b> a lot is at risk when the modelled humidity in its zone, during the damp
/// window, reaches the product's critical relative humidity (python/hguard_indoor.py). Each lot is
/// weighed with its expiry on the date of the damp window (the application's expiry rule,
/// <class>HGuard.AsOf</class>).</p>
/// <p><b>Deliveries:</b> supply shipments due at the site during the damp window are unloaded in the
/// goods-in zone (zones.csv); a delivery line is at risk when that zone is modelled to reach the
/// product's limit in the hour it is due. Late deliveries (due after their committed time) are marked
/// (python/hguard_plan.py).</p>
/// <p><b>Plan:</b> the climate room's free positions go first to goods that can still ship, then to the
/// earliest risk, the more sensitive product, the more units; expired lots get none.</p>
/// <p><b>Severity</b> (1 to 3): 3 when a High-sensitivity lot or delivery line is at risk, 2 when only
/// Medium ones are, 1 when none is.<br/>
/// <b>Urgency</b> (1 to 3): from the clock to the first risk (a zone reaches a lot's limit, or a delivery
/// at risk is due): 2 hours or less 3, up to 8 hours 2, later 1.</p>
/// <p><b>Options</b> offered to the shift lead: A move the lots at risk to the climate room and receive
/// the delivery lines at risk there (recommended when the room has a position for all: it is the driest
/// zone), B the same in another zone that stays below the limits and has a position for all, as the racks
/// do, C cover the pallets in place. Without such a zone, B is to cover the pallets and C to do nothing.</p>
/// <p><b>What speaks against the advice</b> is said with it: each place's modelled peak and free positions,
/// other lots that need the climate room in the same hours, deliveries that are early and could arrive
/// after the damp air, and lots that can no longer ship (<method>Caveats</method>). <method>MovedLots</method>
/// does the same for the way back: the next hour in which the old zone is modelled to pass the limit again.</p>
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

/// The assessment of a damp window at the current clock: lots at risk, deliveries due, the plan for the
/// climate room, zone peaks, severity, urgency, texts and options. Also used by the status page for
/// the live picture.
ClassMethod Assess(window As %DynamicObject) As %DynamicObject
{
	set site = window.locationId, now = ##class(HGuard.Humidity.Clock).Now()
	set result = {"siteId":(site), "clock":(now), "window":(window), "lots":[], "deliveries":[], "plan":{}, "zonePeaks":{}, "severity":1, "urgency":1}
	if window.start = "" {
		set result.rootCause = "No damp window is forecast.", result.impact = "No lots at risk.", result.recommendation = "No action needed."
		set result.options = []
		quit result
	}
	set readings = ##class(HGuard.Humidity.Readings).Indoor(site, window.start, window.end)
	// expiry is counted on the date of the damp window (local date of its first hour)
	set windowDate = ##class(HGuard.Humidity.Py).LocalDate(window.start)
	set lots = ..Lots(site, windowDate), products = ..Products()
	set exposure = [].%FromJSON(##class(HGuard.Humidity.Py).Exposure(lots.%ToJSON(), products.%ToJSON(), readings.%ToJSON(), {"start":(window.start), "end":(window.end)}.%ToJSON()))
	set peaks = {}.%FromJSON(##class(HGuard.Humidity.Py).ZonePeaks(readings.%ToJSON(), window.start, window.end))
	set goodsIn = ##class(HGuard.Zone.Zone).GoodsInZone(site)
	set lines = ..Deliveries(site, window.start, window.end)
	set deliveries = [].%FromJSON(##class(HGuard.Humidity.Py).Inbound(lines.%ToJSON(), products.%ToJSON(), readings.%ToJSON(), goodsIn, {"start":(window.start), "end":(window.end)}.%ToJSON(), now))
	set free = ..FreeLots(site, ..#SAFEZONE)
	set plan = {}.%FromJSON(##class(HGuard.Humidity.Py).Plan(exposure.%ToJSON(), deliveries.%ToJSON(), free))
	// what speaks against the climate room: another zone that would do, and lots that are kept there anyway
	set places = {}.%FromJSON(##class(HGuard.Humidity.Py).Places(plan.%ToJSON(), deliveries.%ToJSON(), lots.%ToJSON(), products.%ToJSON(), ##class(HGuard.Zone.Zone).AsJSON(site).%ToJSON(), peaks.%ToJSON(), ..#SAFEZONE))
	set result.lots = exposure, result.deliveries = deliveries, result.plan = plan, result.zonePeaks = peaks
	set result.windowDate = windowDate, result.goodsInZone = goodsIn, result.safeZone = ..#SAFEZONE, result.safeZoneFree = free
	// severity and urgency over everything at risk
	set severity = 1, first = "", atRiskLines = []
	set iter = exposure.%GetIterator()
	while iter.%GetNext(.k, .lot) {
		do ..Weigh(lot.sensitivity, lot.reachesAt, .severity, .first)
	}
	set iter = deliveries.%GetIterator()
	while iter.%GetNext(.k, .line) {
		continue:'line.atRisk
		do atRiskLines.%Push(line)
		do ..Weigh(line.sensitivity, line.eta, .severity, .first)
	}
	set urgency = 1
	if first '= "" {
		set hours = ##class(HGuard.Humidity.Clock).HoursBetween(now, first)
		set urgency = $select(hours <= 2:3, hours <= 8:2, 1:1)
		set result.hoursUntilLimit = hours, result.limitReachedAt = first, result.limitReachedLocal = ##class(HGuard.Humidity.Py).Local(first)
	}
	set result.severity = severity, result.urgency = urgency
	// texts
	set n = exposure.%Size(), m = atRiskLines.%Size()
	set startLocal = ##class(HGuard.Humidity.Py).Local(window.start), endLocal = ##class(HGuard.Humidity.Py).Local(window.end)
	set result.windowLocal = {"start":(startLocal), "end":(endLocal)}
	set text = "Outdoor relative humidity at or above 85 % for "_window.hours_" h from "_startLocal_" to "_$piece(endLocal, " ", 4)_" (peak "_window.peak_" %)."
	if n {
		set zonesText = "", zoneList = ..ZonesOf(exposure)
		for i = 1:1:$listlength(zoneList) {
			set z = $list(zoneList, i), p = peaks.%Get(z)
			set zonesText = zonesText_$select(zonesText = "":"", 1:"; ")_"zone "_z_" is modelled to reach "_$select($isobject(p):p.peak, 1:"?")_" % with the dock doors open"
		}
		set firstLot = ""
		set iter = exposure.%GetIterator()
		while iter.%GetNext(.k, .lot) {
			if (lot.reachesAt '= "") && ((firstLot = "") || (firstLot ] lot.reachesAt)) set firstLot = lot.reachesAt
		}
		set text = text_" "_$zconvert($extract(zonesText), "U")_$extract(zonesText, 2, *)_$select(firstLot '= "":", from "_##class(HGuard.Humidity.Py).Local(firstLot), 1:"")_"."
	}
	if m set text = text_" Deliveries are unloaded in goods-in zone "_goodsIn_"."
	set result.rootCause = text
	set impact = ""
	if n {
		set list = "", tooSoon = 0
		set iter = exposure.%GetIterator()
		while iter.%GetNext(.k, .lot) {
			set list = list_$select(list = "":"", 1:", ")_lot.productName_" ("_$fnumber(lot.quantity, ",", 0)_" units, "_lot.zoneId_", limit "_lot.criticalRh_" %"_..ExpiryNote(lot)_")"
			if lot.expiryStatus = "TooSoonToShip" set tooSoon = tooSoon + 1
		}
		set impact = n_" lot"_$select(n = 1:"", 1:"s")_" at risk: "_list_"."
	} else {
		set impact = "No lot is in a zone that reaches its product's limit during the window."
	}
	if m {
		set list = ""
		set iter = atRiskLines.%GetIterator()
		while iter.%GetNext(.k, .line) {
			set list = list_$select(list = "":"", 1:", ")_line.productName_" ("_$fnumber(line.quantity, ",", 0)_" units from "_line.supplierName_", arriving "_$piece(##class(HGuard.Humidity.Py).Local(line.eta), " ", 4)_", goods-in modelled at "_line.zoneRh_" %, limit "_line.criticalRh_" %)"
		}
		set impact = impact_" "_m_" delivery line"_$select(m = 1:"", 1:"s")_" due to arrive in the window would wait in damp air: "_list_"."
	}
	set late = ..LateShipments(deliveries, .shipments)
	if late set impact = impact_" "_late_" of the "_shipments_" deliveries due to arrive in the window "_$select(late = 1:"is", 1:"are")_" later than promised."
	set result.impact = impact, result.lateDeliveries = late, result.deliveriesDue = shipments
	set protect = plan.protect.%Size(), uncovered = plan.uncovered.%Size(), other = places.other
	// the recommended place: the climate room when everything fits, else the other zone, else the climate room for a part
	set place = $select(protect && (uncovered = 0):..#SAFEZONE, $isobject(other):other.zoneId, protect:..#SAFEZONE, 1:"")
	set result.advice = "cover the pallets"
	if place '= "" {
		set goods = ..Goods(plan, place), positions = $select(place = ..#SAFEZONE:free, 1:other.free)
		set what = ..What(..Count(goods, "lot"), ..Count(goods, "delivery"), place), result.advice = what
		set result.recommendation = $zconvert($extract(what), "U")_$extract(what, 2, *)_" before "_result.limitReachedLocal_" ("_goods.%Size()_" of "_positions_" free positions)."_$select((place = ..#SAFEZONE) && uncovered:" "_uncovered_" more cannot fit; cover them at the dock.", 1:"")
	} elseif n || m {
		set result.recommendation = "The climate room has no free position: cover the pallets and keep the dock doors closed between trucks."
	} else {
		set result.recommendation = "Keep the dock doors closed between trucks."
	}
	// the options, and what the data says against them
	set options = [], result.caveats = ..Caveats(..Goods(plan), atRiskLines, window.end)
	if protect || n || m {
		set cover = "B"
		if protect {
			set climate = ..MoveOption("A", ..#SAFEZONE, "climate room "_..#SAFEZONE, plan, peaks.%Get(..#SAFEZONE).peak, free)
			set climate.recommended = (place = ..#SAFEZONE), climate.but = ..RoomNeeded(places.alsoKept.%Size(), free - protect)
			set order = "", iter = plan.protect.%GetIterator()
			while iter.%GetNext(.k, .item) {
				set order = order_$select(order = "":"", 1:"; ")_(k + 1)_". "_item.productName_" ("_$select(item.kind = "lot":"lot in "_item.fromZone, 1:"delivery")_")"
			}
			// SCO keeps 512 characters, so what speaks against the option comes before the order
			if climate.but '= "" set climate.description = climate.description_" "_climate.but
			set iter = result.caveats.%GetIterator()
			while iter.%GetNext(.k, .caveat) { set climate.description = climate.description_" "_caveat.text }
			if uncovered set climate.description = climate.description_" "_uncovered_" more do not fit and stay covered at the dock.", climate.feasibility = 2
			set climate.description = climate.description_" Order: "_order_"."
			do options.%Push(climate)
		}
		if $isobject(other) {
			set racks = ..MoveOption("B", other.zoneId, $zconvert($extract(other.name), "L")_$extract(other.name, 2, *), plan, other.peak, other.free)
			set racks.recommended = (place = other.zoneId), cover = "C"
			do options.%Push(racks)
		}
		do options.%Push({"optionNumber":(cover), "optionName":"Cover the pallets in place", "description":"Keep the lots where they are, cover them and the delivered pallets with film, and keep the dock doors closed between trucks.", "feasibility":2, "recommended":('$isobject(other) && (('protect) || (uncovered > 0))), "timeImpact":15, "costImpact":0, "action":"cover"})
		if cover = "B" do options.%Push({"optionNumber":"C", "optionName":"No action", "description":"Accept the risk; the goods may take up moisture.", "feasibility":3, "recommended":0, "timeImpact":0, "costImpact":0, "action":"none"})
	}
	set result.options = options
	quit result
}

/// Raise <var>severity</var> for a sensitivity and keep the earliest risk time in <var>first</var>.
ClassMethod Weigh(sensitivity As %String, at As %String, ByRef severity As %Integer, ByRef first As %String) [ Private ]
{
	if sensitivity = "High" set severity = 3
	if (sensitivity = "Medium") && (severity < 2) set severity = 2
	if (at '= "") && ((first = "") || (first ] at)) set first = at
}

/// ", 21 days to expiry: too soon to ship" for a lot that cannot ship or has expired, else "".
ClassMethod ExpiryNote(lot As %DynamicObject) As %String
{
	if lot.expiryStatus = "TooSoonToShip" quit ", "_lot.daysLeft_" days to expiry: too soon to ship"
	if lot.expiryStatus = "Expired" quit ", expired: no climate-room position"
	quit ""
}

/// The goods of a plan that go to a zone: the climate room takes those that fit, another zone takes all.
ClassMethod Goods(plan As %DynamicObject, zone As %String = "") As %DynamicArray
{
	set out = []
	for list = "protect", "uncovered" {
		continue:(list = "uncovered")&&(zone = ..#SAFEZONE)
		set items = plan.%Get(list)
		continue:'$isobject(items)
		set iter = items.%GetIterator()
		while iter.%GetNext(.k, .item) { do out.%Push(item) }
	}
	quit out
}

/// An option that moves the goods of a plan to a zone: its name, its modelled peak in the damp window, and the
/// free positions it takes.
ClassMethod MoveOption(number As %String, zone As %String, label As %String, plan As %DynamicObject, peak As %Numeric, free As %Integer) As %DynamicObject
{
	set goods = ..Goods(plan, zone), n = goods.%Size()
	quit {"optionNumber":(number), "optionName":(..ShortWhat(..Count(goods, "lot"), ..Shipments(goods), label)), "description":("Use "_n_" of the "_free_" free positions of "_label_" (modelled at "_peak_" % at most)."),
		"feasibility":3, "recommended":0, "timeImpact":(n * ..#MINUTESPERLOT), "costImpact":0, "action":"move", "zone":(zone), "peak":(peak), "places":(n), "free":(free), "but":""}
}

/// "2 more lots arriving then are kept there too: only 1 place is left." when the climate room has no position
/// left for lots that arrive in the same hours and are always kept there; "" when it has.
ClassMethod RoomNeeded(lots As %Integer, left As %Integer) As %String
{
	if lots <= left quit ""
	quit lots_" more lot"_$select(lots = 1:" arriving then is", 1:"s arriving then are")_" kept there too: "_$select(left < 1:"no place is", left = 1:"only 1 place is", 1:"only "_left_" places are")_" left."
}

/// "move 3 lots and receive 2 delivery lines in zone C", or one of the two parts.
ClassMethod What(lots As %Integer, lines As %Integer, zone As %String) As %String
{
	set parts = ""
	if lots set parts = "move "_lots_" lot"_$select(lots = 1:"", 1:"s")
	if lines set parts = parts_$select(parts = "":"receive ", 1:" and receive ")_lines_" delivery line"_$select(lines = 1:"", 1:"s")
	quit parts_" in zone "_zone
}

/// The same, short enough for an option name: "Move 3 lots, receive 2 deliveries in climate room C".
ClassMethod ShortWhat(lots As %Integer, deliveries As %Integer, label As %String) As %String
{
	set parts = ""
	if lots set parts = "Move "_lots_" lot"_$select(lots = 1:"", 1:"s")
	if deliveries set parts = parts_$select(parts = "":"Receive ", 1:", receive ")_deliveries_" deliver"_$select(deliveries = 1:"y", 1:"ies")
	quit parts_" in "_label
}

/// Items of a kind in a plan list.
ClassMethod Count(items As %DynamicArray, kind As %String) As %Integer
{
	set n = 0, iter = items.%GetIterator()
	while iter.%GetNext(.k, .item) { set:item.kind=kind n = n + 1 }
	quit n
}

/// How many deliveries the delivery lines of a plan list belong to (one delivery can bring several lines).
ClassMethod Shipments(items As %DynamicArray) As %Integer
{
	set n = 0, iter = items.%GetIterator()
	while iter.%GetNext(.k, .item) {
		continue:(item.kind '= "delivery")||$data(seen(item.shipmentUid))
		set seen(item.shipmentUid) = 1, n = n + 1
	}
	quit n
}

/// What the data says against moving all of it, wherever it goes, as [{about, text}]: deliveries at risk that are
/// promised only for after the damp window (they can arrive later, be on time, and need no place), and the expiry of
/// lots that can no longer ship. <var>end</var> is the end of the damp window.
ClassMethod Caveats(goods As %DynamicArray, lines As %DynamicArray, end As %String) As %DynamicArray
{
	set out = [], all = 0, early = 0, iter = lines.%GetIterator()
	while iter.%GetNext(.k, .line) {
		continue:$data(seen(line.shipmentUid))
		set seen(line.shipmentUid) = 1, all = all + 1
		continue:(line.committed = "")||(end ] line.committed)
		set early = early + 1, promised(line.committed) = $piece(##class(HGuard.Humidity.Py).Local(line.committed), " ", 2, 3)
	}
	if early {
		set days = "", at = "", text = ""
		for {
			set at = $order(promised(at), 1, day)
			quit:at=""
			if '$listfind(days, day) set days = days_$listbuild(day)
		}
		// "17 and 18 Dec", "30 Dec and 02 Jan"
		for i = 1:1:$listlength(days) {
			set day = $list(days, i), last = (i = $listlength(days))
			set text = text_$select(i = 1:"", last:" and ", 1:", ")_$select('last && ($piece($list(days, i + 1), " ", 2) = $piece(day, " ", 2)):$piece(day, " ", 1), 1:day)
		}
		set who = $select(all = 1:"The delivery is", early < all:early_" of the "_all_" deliveries "_$select(early = 1:"is", 1:"are"), all = 2:"Both deliveries are", 1:"All "_all_" deliveries are")
		do out.%Push({"about":"deliveries", "text":(who_" early (promised for "_text_"): after the damp air "_$select(early = 1:"it needs", 1:"they need")_" no place.")})
	}
	set iter = goods.%GetIterator()
	while iter.%GetNext(.k, .item) {
		if (item.kind = "lot") && (item.expiryStatus = "TooSoonToShip") do out.%Push({"about":"expiry", "text":($fnumber(item.quantity, ",", 0)_" "_item.productName_" can no longer ship.")})
	}
	quit out
}

/// The lots that a damp-air decision moved and that are still where it put them
/// (<class>HGuard.Audit.Trail</class>), with what speaks against moving each one back now: <var>again</var>,
/// the next hour of the stored forecast in which the zone it came from is modelled to reach its limit once more
/// (null when there is none), and <var>expiryStatus</var>, counted on the date of the clock.
ClassMethod MovedLots(site As %String) As %DynamicArray
{
	set moved = ##class(HGuard.Audit.Trail).MovedForDamp(site)
	if 'moved.%Size() quit moved
	set now = ##class(HGuard.Humidity.Clock).Now(), ahead = ##class(HGuard.Humidity.Clock).AddHours(now, 48)
	set stock = ..Lots(site, ##class(HGuard.Humidity.Py).LocalDate(now)), products = ..Products()
	set iter = stock.%GetIterator()
	while iter.%GetNext(.k, .lot) { set lots(lot.uid) = lot }
	// the exposure of these lots if they were back where they came from
	set back = [], iter = moved.%GetIterator()
	while iter.%GetNext(.k, .m) {
		do m.%Set("again", "", "null")
		set lot = $get(lots(m.uid))
		continue:'$isobject(lot)
		set m.expiryStatus = lot.expiryStatus, lot.storageZone = m.from
		do back.%Push(lot)
	}
	set readings = ##class(HGuard.Humidity.Readings).Indoor(site, now, ahead)
	set risks = [].%FromJSON(##class(HGuard.Humidity.Py).Exposure(back.%ToJSON(), products.%ToJSON(), readings.%ToJSON(), {"start":(now), "end":(ahead)}.%ToJSON()))
	set iter = risks.%GetIterator()
	while iter.%GetNext(.k, .risk) { set next(risk.uid) = {"at":(risk.reachesAt), "peak":(risk.zonePeak), "limit":(risk.criticalRh)} }
	set iter = moved.%GetIterator()
	while iter.%GetNext(.k, .m) {
		if $isobject($get(next(m.uid))) set m.again = next(m.uid)
	}
	quit moved
}

/// Deliveries due in the window that are late against their committed time; <var>shipments</var>
/// returns how many deliveries are due.
ClassMethod LateShipments(deliveries As %DynamicArray, Output shipments As %Integer) As %Integer
{
	set iter = deliveries.%GetIterator(), shipments = 0, late = 0
	while iter.%GetNext(.k, .line) {
		continue:$data(seen(line.shipmentUid))
		set seen(line.shipmentUid) = 1, shipments = shipments + 1
		if line.hoursLate > 0 set late = late + 1
	}
	quit late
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

/// Items at risk that the shift lead decides about: lots and delivery lines.
ClassMethod AtRisk(result As %DynamicObject) As %Integer
{
	set n = result.lots.%Size(), iter = result.deliveries.%GetIterator()
	while iter.%GetNext(.k, .line) { set:line.atRisk n = n + 1 }
	quit n
}

/// The workflow task text for the shift lead: {subject, message, actions}.
ClassMethod Task(result As %DynamicObject) As %DynamicObject
{
	set subject = "Damp air at the Harrisburg DC from "_result.windowLocal.start_": "_result.advice_"?"
	set message = result.rootCause_$char(10)_result.impact_$char(10)_$char(10)
	set iter = result.options.%GetIterator(), actions = ""
	while iter.%GetNext(.k, .o) {
		set message = message_o.optionNumber_": "_o.optionName_". "_o.description_$select(o.recommended:" (recommended)", 1:"")_$char(10)
		set actions = actions_$select(actions = "":"", 1:",")_o.optionNumber
	}
	set message = message_$char(10)_"Answer on the Humidity Guard page, or with SCO's completeissueworkflow API."
	quit {"subject":($extract(subject, 1, 250)), "message":(message), "actions":(actions)}
}

/// Carry out the shift lead's decision for an issue and report it to SCO. An option with a zone (A the
/// climate room, B the racks) moves the lots of the plan there through SCO's Data API (custom attribute
/// storageZone) and marks the delivery lines to be received there (custom attribute receivingZone); each change is
/// recorded in the field-level audit trail with who decided, the issue and the reason. When the
/// decision came through SCO's completeissueworkflow API, SCO is told the action succeeded
/// (WorkflowActionStatus), which closes the issue; when it was made in the Workflow inbox instead, the
/// issue is closed through SCO's closeissue API with a note.
ClassMethod Decide(issueUid As %String, option As %String, user As %String = "") As %String
{
	set note = ##class(HGuard.Humidity.IssueNote).For(issueUid)
	set analysis = $select(note.Analysis = "":{"lots":[], "plan":{"protect":[]}}, 1:{}.%FromJSON(note.Analysis))
	// who decided: the page records its user before it asks SCO to complete the task
	set viaPage = (note.RequestedBy '= "") && (note.RequestedOption = option)
	set who = $select(viaPage:note.RequestedBy, user '= "":user, 1:"")
	set channel = $select(viaPage:"Workflow decision on the Humidity Guard page", 1:"Workflow inbox")
	set moves = [], outcome = "", failed = 0
	// what the option says; the options of an issue opened by version 1.1.0 carry no action and no zone
	set chosen = {}, options = $select($isobject(analysis.options):analysis.options, 1:[]), iter = options.%GetIterator()
	while iter.%GetNext(.k, .one) { if one.optionNumber = option { set chosen = one } }
	set action = $select(chosen.action '= "":chosen.action, 1:$case(option, "A":"move", "B":"cover", "C":"none", :""))
	if action = "move" {
		set zone = $select(chosen.zone '= "":chosen.zone, 1:..#SAFEZONE)
		set plan = ..Goods($select($isobject(analysis.plan):analysis.plan, 1:{}), zone)
		set windowText = $select($isobject(analysis.windowLocal):analysis.windowLocal.start_" to "_$piece(analysis.windowLocal.end, " ", 4), 1:"")
		set iter = plan.%GetIterator(), movedLots = 0, lots = 0, markedLines = 0, lines = 0
		while iter.%GetNext(.k, .item) {
			set why = ..ItemReason(item, analysis)
			set context = {"who":(who), "channel":(channel), "issue":(issueUid), "decision":(option), "window":(note.WindowUid),
				"reason":("Damp window "_windowText_": "_why_". Option "_option_" of SCO issue "_issueUid_$select(note.Comment '= "":" ("_note.Comment_")", 1:"")_".")}
			if item.kind = "lot" {
				set lots = lots + 1
				set sc = ##class(HGuard.Audit.Trail).Change("ProductInventory", item.uid, "storageZone", zone, "api", context, .changed)
				if $$$ISOK(sc) set movedLots = movedLots + 1
				do moves.%Push({"kind":"lot", "lot":(item.uid), "product":(item.productName), "from":(item.fromZone), "to":(zone), "ok":($$$ISOK(sc)), "error":($select($$$ISERR(sc):$system.Status.GetErrorText(sc), 1:""))})
			} else {
				set lines = lines + 1
				set sc = ##class(HGuard.Audit.Trail).Change("SupplyShipmentLine", item.uid, "receivingZone", zone, "api", context, .changed)
				if $$$ISOK(sc) set markedLines = markedLines + 1
				do moves.%Push({"kind":"delivery", "line":(item.uid), "shipment":(item.shipmentUid), "product":(item.productName), "from":(item.fromZone), "to":(zone), "ok":($$$ISOK(sc)), "error":($select($$$ISERR(sc):$system.Status.GetErrorText(sc), 1:""))})
			}
			if $$$ISERR(sc) set failed = failed + 1
		}
		set outcome = "Moved "_movedLots_" of "_lots_" lots to zone "_zone_$select(lines:"; "_markedLines_" of "_lines_" delivery lines to be received in zone "_zone, 1:"")_"."
	} elseif action = "cover" {
		set outcome = "Lots kept in place; pallets covered and dock doors kept closed between trucks."
	} elseif action = "none" {
		set outcome = "No action taken."
	} else {
		set outcome = "No decision: "_option
	}
	set note.Decision = option, note.DecidedBy = who, note.DecidedAt = $zdatetime($horolog, 3), note.Outcome = outcome, note.Moves = moves.%ToJSON()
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
		set comment = "Option "_option_" chosen in the Workflow inbox"_$select(who '= "":" by "_who, 1:"")_". "_outcome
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

/// Why one item of the plan goes to another zone, for the audit trail.
ClassMethod ItemReason(item As %DynamicObject, analysis As %DynamicObject) As %String
{
	if item.kind = "lot" {
		set iter = analysis.lots.%GetIterator()
		while iter.%GetNext(.k, .lot) {
			if lot.uid = item.uid quit
		}
		if '$isobject($get(lot)) || (lot.uid '= item.uid) quit item.productName_" in zone "_item.fromZone
		quit "zone "_lot.zoneId_" modelled to reach "_lot.zonePeak_" %, "_lot.productName_" limit "_lot.criticalRh_" %"_..ExpiryNote(lot)
	}
	set iter = analysis.deliveries.%GetIterator()
	while iter.%GetNext(.k, .line) {
		if line.lineUid = item.uid quit
	}
	if '$isobject($get(line)) || (line.lineUid '= item.uid) quit item.productName_" delivered into goods-in"
	quit "goods-in zone "_line.zoneId_" modelled at "_line.zoneRh_" % when the delivery from "_line.supplierName_" arrives ("_##class(HGuard.Humidity.Py).Local(line.eta)_"), "_line.productName_" limit "_line.criticalRh_" %"
}

/// The SCO issue as a dynamic object (selected fields), or {} when unknown.
ClassMethod Issue(issueUid As %String) As %DynamicObject
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, status, resolutionType, impactedObjectType, impactedObjectId, severity, urgency, description FROM SC_Data.Issue WHERE uid = ?", issueUid)
	if (rs.%SQLCODE < 0) || 'rs.%Next() quit {}
	quit {"uid":(rs.uid), "status":(rs.status), "resolutionType":(rs.resolutionType), "impactedObjectType":(rs.impactedObjectType), "impactedObjectId":(rs.impactedObjectId), "severity":(rs.severity), "urgency":(rs.urgency), "description":(rs.description)}
}

/// In-stock lots of a site with their zone (SCO custom attribute storageZone) and their expiry on a
/// date (YYYY-MM-DD, default the as-of date), by the application's expiry rule.
ClassMethod Lots(site As %String, date As %String = "") As %DynamicArray
{
	set out = [], date = ##class(HGuard.AsOf).Date(date)
	set sql = "SELECT uid, productId, quantity, storageZone, expirationDate, HGuard.AsOfDaysLeft(expirationDate, ?) AS daysLeft, HGuard.AsOfExpiryStatus(expirationDate, ?) AS expiryStatus FROM SC_Data.ProductInventory WHERE siteLocationId = ? AND quantity > 0"
	set rs = ##class(%SQL.Statement).%ExecDirect(, sql, date, date, site)
	while rs.%Next() {
		set left = rs.%Get("daysLeft")
		set lot = {"uid":(rs.%Get("uid")), "productId":(rs.%Get("productId")), "quantity":(+rs.%Get("quantity")), "storageZone":(rs.%Get("storageZone")), "expiryStatus":(rs.%Get("expiryStatus"))}
		do lot.%Set("daysLeft", $select(left = "":"", 1:+left), $select(left = "":"null", 1:"number"))
		do out.%Push(lot)
	}
	quit out
}

/// Supplier delivery lines due at a site in [from, to) (UTC text), not yet arrived, with the supplier,
/// the committed and requested times and the receiving zone (custom attribute receivingZone). SCO's
/// Data API gives the dataset's times in UTC, and so does this. Read in ODBC mode, so the times compare
/// as timestamps whatever their logical form.
ClassMethod Deliveries(site As %String, from As %String, to As %String) As %DynamicArray
{
	set out = []
	set sql = "SELECT s.uid AS shipmentUid, s.supplierId, sup.name AS supplierName, s.estimatedTimeOfArrival AS eta, s.committedTimeOfArrival AS committed, s.requestedTimeOfArrival AS requested, l.uid AS lineUid, l.productId, l.quantityShipped AS quantity, l.receivingZone "_
		"FROM SC_Data.SupplyShipment s JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = s.uid LEFT JOIN SC_Data.Supplier sup ON sup.uid = s.supplierId "_
		"WHERE s.destinationLocationId = ? AND s.actualTimeOfArrival IS NULL AND s.estimatedTimeOfArrival >= ? AND s.estimatedTimeOfArrival < ? "_
		"ORDER BY s.estimatedTimeOfArrival, s.uid, l.uid"
	set stmt = ##class(%SQL.Statement).%New(1)
	$$$ThrowOnError(stmt.%Prepare(sql))
	set rs = stmt.%Execute(site, ##class(HGuard.Humidity.Clock).ToOdbc(from), ##class(HGuard.Humidity.Clock).ToOdbc(to))
	if rs.%SQLCODE < 0 $$$ThrowStatus($$$ERROR($$$GeneralError, "Deliveries: SQLCODE "_rs.%SQLCODE_" "_rs.%Message))
	while rs.%Next() {
		do out.%Push({"shipmentUid":(rs.%Get("shipmentUid")), "supplierId":(rs.%Get("supplierId")), "supplierName":(rs.%Get("supplierName")), "eta":(..Utc(rs.%Get("eta"))), "committed":(..Utc(rs.%Get("committed"))), "requested":(..Utc(rs.%Get("requested"))), "lineUid":(rs.%Get("lineUid")), "productId":(rs.%Get("productId")), "quantity":(+rs.%Get("quantity")), "receivingZone":(rs.%Get("receivingZone"))})
	}
	quit out
}

/// ODBC timestamp text ("2026-12-14 09:00:00") -> UTC text on the hour, "" for none.
ClassMethod Utc(value As %String) As %String
{
	if value = "" quit ""
	quit $extract(value, 1, 10)_"T"_$extract(value, 12, 13)_":00:00Z"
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

/// The text limits of SCO's analysis record and scenarios, for the start log: "IssueAnalysis:rootCauseAnalysis=..., ...".
ClassMethod Limits() As %String
{
	set out = ""
	for prop = "IssueAnalysis:rootCauseAnalysis", "IssueAnalysis:impactAnalysis", "IssueAnalysis:recommendation", "IssueAnalysis:supportingData", "IssueAnalysis:actionTaken", "ActionScenario:optionName", "ActionScenario:description" {
		set max = "?"
		try {
			set p = ##class(%Dictionary.CompiledProperty).%OpenId("SC.Core.Data.Internal."_$piece(prop, ":", 1)_"||"_$piece(prop, ":", 2))
			set max = $select('$isobject(p):"none", p.Parameters.IsDefined("MAXLEN"):p.Parameters.GetAt("MAXLEN"), 1:"default")
		} catch {}
		set out = out_$select(out = "":"", 1:", ")_prop_"="_$select(max = "":"unlimited", 1:max)
	}
	quit out
}

}
