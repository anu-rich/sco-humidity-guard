# Sam's Monday, the long version

The long version of [Sam's Monday in 5 minutes](../README.md#sams-monday-in-5-minutes), in the
[online demo](https://humidity-guard.developer.iris-cloud.app/) (no login) or in your own installation
(http://localhost:52773/hguard/).

Sam runs the CrunchCo Distribution Center in Harrisburg, Pennsylvania. The data is a snapshot of Friday 11 December 2026. The
page replays a real damp night at that place (4–5 December 2016) on the night from Sunday 13 to Monday 14 December.

Lots, expiry dates and supplier deliveries come from the contest's dataset. It has no storage zones and no humidity data: the
zones, the humidity limits and the indoor humidity are our own example data ([what is invented, and how](../data/own/README.md)).
The outdoor humidity comes from Open-Meteo's weather archive. The dataset gives every truck the same time, 09:00 without a time
zone. SCO reads it as UTC, so here the trucks arrive at 04:00; read as local time, no delivery would be at risk, and the same
rule would advise the climate room.

## What it is about

- Sam usually finds out when the cookies are already soft. Here he finds a closed issue: what was at risk, who decided, what was moved.
- SCO itself runs the whole life of the issue: KPI, analysis, a person's decision, action, closing.
- The advice comes with its reasons: which place is better and why, what speaks against it, and the measure without any move.
- Expiry dates and supplier trucks count: what can no longer ship, what arrives in the damp hours, and what arrives late.
- The weather arrives over HTTP, live or as a recorded damp night, so that everybody sees the same story.

## Step by step

1. **Sunday 22:00, the warning.** Damp air from Monday 01:00 to 11:00, peak 100 %. SCO's own task opens the issue, and SCO's
   analysis runs our business process.
2. **What is at risk.** From 04:00, with the dock doors open, the dock staging lane D1 is modelled to reach 66 %; the limit for
   cookies is 60 %. Three of the six lots there are at risk: 2,960 Butter Sugar Cookies, 210 Gingerbread House Kits and 93
   Gingerbread Cookies. Seven supplier deliveries are due to arrive at 04:00, three of them later than promised. Two would wait
   in damp air: 304 House Kits from Harvest Hollow Nut Co. and 130 Gingerbread Cookies from Golden Oven Bakery. All five cost
   USD 19,751.50 at purchase prices.
3. **The decision.** SCO asks the night shift lead, on the page and in the Management Portal's Workflow inbox. Choose A: our
   process moves the lots through SCO's Data API and SCO closes the issue.
   - **A, recommended: racks A.** Modelled at 50 %, well below the limit, 20 free places. And the climate room keeps its places
     for two lots of chocolate that arrive at the same hour.
   - **B: the climate room.** Drier (41 %), but only one place would be left for the chocolate, and three expired lots block
     places.
   - **C: no move.** With the dock doors open at most 26 instead of 39 minutes an hour, D1 stays at 59 % in our example model.
     But seven trucks want the doors.

   What speaks against moving at all: both deliveries are early (promised for 17 and 18 December) and need no place after the
   damp air, and the 93 Gingerbread Cookies can no longer ship to stores.
4. **Monday 06:00, Sam arrives.** Still damp outside, nothing at risk. *Field history* shows the five changes: what, from where
   to where, when, who and why.
5. **Monday 11:00.** The damp air has passed, but the page warns: on Tuesday from 04:00, D1 is modelled to pass the limit again,
   too briefly for an SCO issue. So only what is picked on Monday should go back. Press *Move back to D1*; its history gets a
   third entry.
6. **The other endings.** *Start again*, wait for the new issue and choose B: the same goods go to the climate room. Or do not
   answer and press *Monday 11:00*: SCO closes the issue by itself.
7. **A broken weather feed.** Under *Weather*, press *Fault drill*: three polls fail (about half a minute), the errors are
   summed up by pattern, and the feed gets its own SCO issue. *End the drill* closes it.

| After the decision | IRIS BI dashboard | Workflow inbox | SCO production with our hosts |
|---|---|---|---|
| ![The page after option A: nothing is at risk](page-after-decision.png) | ![Humidity by hour, outdoors and per zone, and the damp windows](iris-bi-dashboard.png) | ![The Management Portal's worklist with the shift lead's task](workflow-worklist.png) | ![SCO's hosts and ours, all running](sco-production.png) |

## Sam's three problems

| Problem | What Sam gets here | SCO features |
|---|---|---|
| Damp air | a warning, the lots at risk, a decision, the move, a closed issue | Data Integration, custom objects, Business KPI, Issue Management with analysis and workflow, dashboard |
| Expiring stock | the expiry of every lot at risk; in the climate room, goods that can still ship come first | inventory data |
| Late suppliers | the trucks due to arrive in the damp hours, late ones marked | supply shipments |

More from this account: [Control Tower](https://github.com/anu-rich/holiday-rush-control-tower), Sam's whole morning on one
page, and [FEFO Picker](https://github.com/anu-rich/sco-fefo-picker), expiring stock from the shelf to the dock.
