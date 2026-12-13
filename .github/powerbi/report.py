# -*- coding: utf-8 -*-
"""Humidity Guard's Power BI report: what it must show, computed here from the REST API without Power BI, and the clicks to test.

The same figures are asked from the model inside Power BI Desktop in DAX (QUERIES) and compared in run.py."""
import time
from collections import defaultdict
from datetime import datetime, timedelta

PROJECT = "Humidity Guard"
ADDRESS = "https://humidity-guard.developer.iris-cloud.app"
API = "/hguard/api/v1"
DATA = "/api/SC/scdata/v1"
KPI = "/api/SC/scbi/v1/kpi/values/HGuardDampHoursAhead"
MOVES = f"{API}/audit/changes?hideSetup=1&limit=500"
ZONES = f"{API}/audit/changes?object=ProductInventory&field=storageZone&limit=500"
LIMITS = f"{API}/audit/changes?object=Product&field=criticalHumidity&limit=500"

QUERIES = {
    "totals": """EVALUATE ROW ( "damp hours", [Damp hours outdoors], "highest", ROUND ( [Highest humidity in the damp window], 1 ), "at risk", [Goods at risk],
        "lots at risk", [Lots at risk], "deliveries at risk", [Deliveries at risk], "moves", [Moves], "lots in stock", [Lots in the zone],
        "lots by history", [Lots by field history], "lots over limit", [Card lots over], "climate places free", [Climate places free],
        "readings", COUNTROWS ( Readings ), "open issues", [Open SCO issues], "closed issues", [Closed SCO issues], "SCO KPI", SUM ( 'SCO KPI'[Damp hours ahead] ),
        "damp hours ahead", COUNTROWS ( FILTER ( Readings, Readings[Place] = "Outdoors" && Readings[Humidity] >= 85 && Readings[Hour ahead] = 1 ) ) )""",
    "zones": """EVALUATE SELECTCOLUMNS ( Zones, Zones[Zone ID], "lots", Zones[Lots stored], "units", Zones[Units stored], "free", Zones[Free], "peak", ROUND ( Zones[Peak], 1 ),
        "history", CALCULATE ( COUNTROWS ( Lots ) ), "hours", CALCULATE ( [Hours at 60 % or more] ) )""",
    "readings": """EVALUATE SELECTCOLUMNS ( Readings, Readings[Place], "local", FORMAT ( Readings[Hour], "yyyy-mm-dd hh:nn" ), "rh", ROUND ( Readings[Humidity], 1 ) )""",
    "changes": """EVALUATE SELECTCOLUMNS ( Changes, Changes[No.], Changes[Goods], Changes[Moved to], "when", FORMAT ( Changes[When], "yyyy-mm-dd hh:nn" ), Changes[Who], Changes[Why],
        "issue", RELATED ( 'SCO issues'[Status] ) )""",
    "lots": "EVALUATE SELECTCOLUMNS ( Lots, Lots[Lot], Lots[Goods], Lots[Zone ID], Lots[Limit] )",
    "headlines": """EVALUATE ROW ( "night", [Night headline], "decisions", [Decisions headline], "zone", [Zone headline] )""",
}


def requests(api):
    """what Power BI asks for (record.py saves the answers for a machine without Docker)"""
    return [f"{API}/humidity", MOVES, ZONES, LIMITS, KPI] \
        + [f"{DATA}/{x}?pageSize=1000&pageIndex={i}" for x in ("issues", "humiditywindows", "humidityreadings") for i in (0, 1)]


def prepare(call, save):
    """plays the night twice before the answers are recorded, because a demo is played again and again: a first round with a decision,
    then "Start again" (saved as "again"); in the second round SCO opens its issue (saved as "before"), the shift lead answers it with
    the option the application recommends, it is Monday 06:00"""
    def wait(what, ok, limit):
        t = time.time()
        while time.time() - t < limit:
            s = call("GET", f"{API}/humidity")
            i = s.get("issue") or {}
            if i.get("impactedObjectId") == s["window"].get("uid") and ok(i):
                print(what, "after", round(time.time() - t), "s")
                return s
            time.sleep(5)
        raise SystemExit(f"not within {limit} s: {what}")

    def decide(s):
        best = next(o for o in s["assessment"]["options"] if o["recommended"])
        print("the shift lead chooses", best["optionNumber"], best["optionName"])
        # SCO registers the workflow task with a task that runs once a minute; until then it answers "not yet"
        call("POST", f"{API}/humidity/issues/{s['issue']['uid']}/decision", {"option": best["optionNumber"], "comment": best["optionName"]}, patience=240)
        wait("SCO closed the issue", lambda i: i.get("status") == "closed", 300)

    opened = ("SCO opened and analysed the issue", lambda i: i.get("status") not in (None, "closed") and i.get("latestAnalysis"), 420)
    decide(wait(*opened))
    call("POST", f"{API}/humidity/replay", {"reset": True})
    time.sleep(20)
    save("again")
    s = wait(*opened)
    save("before")
    decide(s)
    call("POST", f"{API}/humidity/replay", {"to": "2026-12-14T11:00:00Z"})
    time.sleep(20)


def stamp(t):
    return datetime.fromisoformat(t.replace("Z", "").replace(" ", "T"))


def expected(api):
    """api(path) -> decoded JSON of one GET request; returns {query: rows as Power BI must answer them} and the facts for the story"""
    a = api(f"{API}/humidity")
    moves, zone_history, limit_history = (api(x)["changes"] for x in (MOVES, ZONES, LIMITS))
    readings = api(f"{DATA}/humidityreadings?pageSize=1000&pageIndex=0")
    issues = {i["uid"]: i for i in api(f"{DATA}/issues?pageSize=1000&pageIndex=0")}
    sco = api(KPI)["values"][0]["value"]
    now, window = stamp(a["clock"]["now"]), a["window"] or {}
    damp = bool(window.get("start"))            # without a damp window ahead the answer has no start, hours and peak
    shift = (int(a["clock"]["local"][-5:-3]) - now.hour + 12) % 24 - 12
    local = lambda t: (stamp(t) + timedelta(hours=shift)).strftime("%Y-%m-%d %H:%M")
    place = lambda r: r.get("zoneId") or "Outdoors"
    inside = lambda t: damp and stamp(window["start"]) <= stamp(t) < stamp(window["end"])
    again = max((int(c["id"]) for c in moves if c["channel"] == "Replay reset"), default=0)      # what is older belongs to an earlier round
    made = [c for c in moves if int(c["id"]) > again and c["field"] in ("storageZone", "receivingZone")]
    why = lambda c: c["reason"].split(f" Option {c['decision']} of SCO issue")[0]
    limits, stands = {}, {}
    for c in sorted(limit_history, key=lambda c: -int(c["id"])):
        limits.setdefault(c["record"], int(float(c["to"])))
    for c in sorted(zone_history, key=lambda c: -int(c["id"])):
        stands.setdefault(c["uid"], c)
    # SCO's issue of the damp window ahead, or the latest one when none is ahead
    ahead_of = window.get("uid")
    latest = max((i["recordCreatedTime"] for i in issues.values()), default=None)
    current = [i for i in issues.values() if (i["impactedObjectId"] == ahead_of if ahead_of else i["recordCreatedTime"] == latest)]
    peaks = {z: p["peak"] for z, p in a["assessment"]["zonePeaks"].items()}
    lots = [[u[:8], c["record"].split(", lot ")[0], c["to"], limits[c["record"].split(", lot ")[0]]] for u, c in stands.items()]
    over_limit = lambda l: peaks.get(l[2], 0) >= l[3]
    over = sum(map(over_limit, lots))
    in_zone, hours = defaultdict(int), defaultdict(int)
    for l in lots:
        in_zone[l[2]] += 1
    for r in readings:
        if place(r) != "Outdoors" and inside(r["observedAt"]) and r["relativeHumidity"] >= 60:
            hours[place(r)] += 1
    ahead = sum(place(r) == "Outdoors" and now <= stamp(r["observedAt"]) < now + timedelta(hours=24) and r["relativeHumidity"] >= 85 for r in readings)
    assert ahead == sco, f"SCO's KPI HGuardDampHoursAhead says {sco}, the readings {ahead}"
    # a delivery that will be received in another zone is at risk only if that zone is too damp as well
    waits = lambda d: d["atRisk"] and (not d.get("receivingZone") or peaks.get(d["receivingZone"], 0) >= d["criticalRh"])
    risk_lots, risk_deliveries = a["assessment"]["lots"], [d for d in a["assessment"]["deliveries"] if waits(d)]
    at_risk = len(risk_lots) + len(risk_deliveries)
    moved_lots = sum(c["object"] == "ProductInventory" for c in made)
    moved_deliveries = sum(c["object"] == "SupplyShipmentLine" for c in made)
    day = lambda t: (stamp(t) + timedelta(hours=shift)).strftime("%a %H:%M")
    night = (f"Damp air {day(window['start'])} to {day(window['end'])}: {len(risk_lots)} lots and {len(risk_deliveries)} deliveries are at risk" if at_risk
             else f"Nothing is at risk: {moved_lots} lots and {moved_deliveries} deliveries were moved in time" if made else "Nothing is at risk")
    options = sorted({c["decision"] for c in made if c["decision"]})
    decided = f"{len(made)} changes, each with who, when and why" + (f" ({', '.join('Option ' + o for o in options)})" if options else "") if made else "Nobody has moved anything yet"
    climate = [z for z in a["zones"] if z["climateControlled"]]
    want = {
        "totals": [[window.get("hours") or 0, max(peaks.values(), default=None), at_risk, len(risk_lots), len(risk_deliveries), len(made), sum(z["lots"] for z in a["zones"]), len(lots), over,
                    sum(z["free"] for z in climate), len(readings), sum(i["status"] != "closed" for i in current), sum(i["status"] == "closed" for i in current), sco, ahead or None]],
        "zones": [[z["zoneId"], z["lots"], z["units"], z["free"], peaks.get(z["zoneId"]), in_zone[z["zoneId"]] or None, hours[z["zoneId"]] or None] for z in a["zones"]],
        "readings": [[place(r), local(r["observedAt"]), round(r["relativeHumidity"], 1)] for r in readings],
        "changes": [[int(c["id"]), c["record"].split(", ")[0], c["to"], local(c["clockAt"]), c["changedBy"], why(c), issues[c["issueUid"]]["status"] if c["issueUid"] else None] for c in made],
        "lots": lots,
        "headlines": [[night, decided, "Choose a zone to see its air and its lots"]],
    }
    worst = max(a["zones"], key=lambda z: hours[z["zoneId"]] * 1000 + peaks.get(z["zoneId"], 0))
    z = worst["zoneId"]
    n = sum(over_limit(l) for l in lots if l[2] == z)
    air = f"up to {peaks[z]:.0f} % humidity, " + (f"{n} lot{'s' if n > 1 else ''} over the limit" if n else "no lot over its limit") if z in peaks else "no damp window is forecast"
    facts = {"headlines": want["headlines"][0], "zone": worst["name"], "hours": hours[z], "peak": f"{peaks[z]:.1f}" if z in peaks else "no damp window is forecast",
             "lots": worst["lots"], "zone headline": f"{worst['name']}: {air}", "reason": why(made[0]) if made else None}
    facts["lots in"] = {z["name"]: z["lots"] for z in a["zones"]}
    facts["footer"] = f"Damp hours in the next 24 hours: {sco} in SCO's Business KPI HGuardDampHoursAhead, {ahead} in these readings; " \
        + (f"the whole damp window has {window['hours']}." if damp else "no damp window is forecast.")
    went = [c["to"] for c in made]              # where the goods went, or the climate room
    facts["safe"] = next(z["name"] for z in a["zones"] if (z["zoneId"] == max(went, key=went.count) if went else z["climateControlled"]))
    return want, facts


def story(d, facts):
    """clicks through the report like Sam, takes the pictures, and checks that the pages follow the clicks; returns what did not"""
    problems = []

    def see(where, *texts):
        missing = d.shows(*texts)
        print(("ok    " if not missing else "FAIL  ") + where + ": " + (" | ".join(texts) if not missing else f"missing {missing}"))
        problems.extend(missing)

    d.page("The night")
    see("The night", facts["headlines"][0], facts["peak"], facts["footer"])
    d.canvas_picture("1-the-night")
    d.window_picture("window")
    (d.bar("Hours of the damp window at 60 % or more") if facts["hours"] else d.cell("What stands where now", facts["zone"])).click()
    d.settle()
    d.press_button("See the air and the lots of this zone")
    see("button to the zone", facts["zone headline"], f"of {facts['lots']} lots, by their field history")
    d.canvas_picture("3-zone-at-the-dock")
    d.page("Decisions")
    see("Decisions", facts["headlines"][1], *([facts["reason"]] if facts["reason"] else []))
    d.canvas_picture("2-decisions")
    d.page("The night")
    d.cell("What stands where now", facts["safe"]).click()
    d.settle()
    d.drill(d.cell("What stands where now", facts["safe"]), "Zone")
    see("drill through to " + facts["safe"], facts["safe"] + ":")
    d.canvas_picture("3-zone")
    d.press_button("Show all zones")             # after a drill-through the selector offers only the one item until this button is pressed
    other = d.choose(facts["safe"])
    see("the selector after 'Show all zones'", f"{other}:", f"of {facts['lots in'].get(other)} lots, by their field history")
    d.page("The night")
    return problems
