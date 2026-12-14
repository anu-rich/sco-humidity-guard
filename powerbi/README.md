# Power BI report

An interactive Power BI report on the data of InterSystems Supply Chain Orchestrator (SCO). It answers Sam's question on Monday
morning: did the damp night spoil anything, what did the night shift do about it, and should the goods go back now? The chart shows why
not yet: on Tuesday, 04:00, dock D1 passes the limit of cookies again.

![The night: 10 damp hours outdoors, humidity by hour outdoors and in every zone, what stands where, and the goods that were moved](docs/1-the-night.png)

## Open it

1. Install [Power BI Desktop](https://www.microsoft.com/en-us/download/details.aspx?id=58494): free, Windows, November 2026 or later.
2. Open [`Humidity Guard.pbix`](Humidity%20Guard.pbix) with a double click. The data is in the file: no login, no SCO needed. It is
   the story after the night shift chose option A, racks A: Monday, 14 December, 06:00.
3. *Home > Refresh > Data* reads the [online demo](https://humidity-guard.developer.iris-cloud.app/) again. The first time, Power BI asks
   how to connect: choose *Anonymous*, then *Connect*. If that first refresh ends with an error, refresh once more. You see the demo's
   original warehouse on Sunday, 22:00, before the decision: visitors of the page play in copies of it.

**Your own installation** (the three commands of the main README): press the arrow under *Home > Transform data*, choose *Edit
parameters*, set `SCO address` to `http://localhost:52773`, `SCO user` to `superuser` and `SCO password` to `SYS`, press *OK*, then
*Apply changes*. Press a button on the application's page, refresh the report, and it follows; after *Start again* it counts from zero. The parameters are plain text in the
file, so do not save it with a password that matters.

`Humidity Guard.pbip` is the same report as text, without data: the model in `Humidity Guard.SemanticModel` (TMDL), the pages in
`Humidity Guard.Report` (PBIR). Open it and press *Refresh now*.

## What it shows

| Page | Sam's question | What to click |
|---|---|---|
| **The night** | How damp was it, in which zones, and is anything at risk now? | a zone: the page follows, and the button at the top right opens its air and its lots |
| **Decisions** | Who moved what, when and why, and what did SCO do with the issue? | the filters *Lot or delivery* and *Who* |
| **Zone** | What stands in this zone, and would its air harm it? | choose a zone at the top right |

While editing, Power BI follows a button with Ctrl + click. *Zone* is a drill-through page: a right click on a zone in any chart or
table, then *Drill through*, opens it too. There, *Show all zones* gives you the whole list back, to choose another one.

| The same page on Sunday, 22:00, before the decision | Who moved what, when and why |
|:---:|:---:|
| ![Sunday, 22:00: damp air from 01:00 to 11:00, 3 lots and 2 deliveries are at risk](docs/0-before.png) | ![Decisions: five changes with time, place, option, user and reason, and the closed issue in SCO](docs/2-decisions.png) |
| **Where the cookies stood** | **Where they went** |
| ![Dock staging D1: up to 66 % humidity, no lot left there is over its limit](docs/3-zone-at-the-dock.png) | ![Racks A: up to 50 % humidity, 43 lots, three of them moved in that night](docs/3-zone.png) |

## Where the data comes from

| Tables in Power BI | Read from |
|---|---|
| Readings, Damp windows | the custom objects of this application in SCO's Data API, `/api/SC/scdata/v1/humidityreadings` and `/humiditywindows` |
| SCO issues | SCO's Data API, `/api/SC/scdata/v1/issues` |
| SCO KPI | SCO's Analytics API, `/api/SC/scbi/v1/kpi/values/HGuardDampHoursAhead` |
| Zones, At risk | the application's view of SCO's lots and deliveries, `/hguard/api/v1/humidity` |
| Changes, Lots | the field history, `/hguard/api/v1/audit/changes`: where a lot stands is the last entry about it |

The line at the bottom of every page names the damp hours of the next 24 hours, once from SCO's own Business KPI and once from the
readings in the report, and the hours of the whole damp window. The outdoor humidity is
recorded weather (Open-Meteo); the zones, the limits of the goods and the modelled humidity indoors are this entry's own example data.

## How it was checked

The workflow [`powerbi`](../.github/workflows/powerbi.yml) installs the application as the README says and plays the story in it: a
first round, *Start again*, and a second round. It records the answers of the REST API at three moments: right after *Start again*; on
Sunday, 22:00, when SCO has opened its issue and nobody has decided; and on Monday, 06:00, after the night shift chose option A, the one
the application recommends. Then it installs Power BI Desktop from Microsoft on a Windows machine, opens the project, refreshes it at
all three moments and saves the `.pbix`. It opens that file again and then

- asks the model in DAX for every figure (1,771 on Sunday, 1,662 on Monday) and compares them with figures computed from the REST
  API without Power BI ([`report.py`](../.github/powerbi/report.py)): totals, every zone, every hour, every lot, every change;
- clicks like Sam: a zone in the chart, the button to the zone, the drill-through to the zone where the goods went, and reads what the pages then say;
- takes the pictures above.

The Windows machine cannot run the Linux containers, so it gets the recorded answers of the installation at `http://localhost:52773`,
behind the same login. The refresh from the online demo was checked three times: twice on such a machine on
12 December 2026, and once by the workflow on 13 December ([run](https://github.com/anu-rich/sco-humidity-guard/actions/runs/49081671265)).
Each time the demo stood at Sunday, 22:00, before the decision, and all 1,771 figures were equal. The line at the bottom of each page says
where the data in the file came from.

The report was written as text by an AI coding agent (Claude, Anthropic), like the rest of this repository.
