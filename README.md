# Humidity Guard

A complete reference application for Sam's damp-air problem at the CrunchCo Distribution Center, on
InterSystems Supply Chain Orchestrator (SCO), built from classes you can reuse in your own SCO code: a
humidity forecast becomes an SCO issue, a BPL analysis finds the lots and deliveries at risk, the shift
lead decides in an Interoperability Workflow task, the lots move to the climate room, and every change
is on record.

## TL;DR

- A complete reference application for Sam's humidity problem on SCO, built from reusable classes: weather business operations (Open-Meteo, US NWS), a damp-window issue KPI on a custom SCO object, a BPL issue analysis with an Interoperability Workflow step, and a field-level audit trail of the SCO data it changes.
- A forecast of 6+ hours at or above 85 % opens one SCO issue per damp window, the BPL names the lots and supplier deliveries at risk, the shift lead chooses, the lots move to the climate room through SCO's Data API, and SCO closes the issue.
- It meets Sam's other two problems where its own data does: lots at risk are weighed with their expiry, and supplier deliveries due in the damp window are flagged, late ones marked. It does not rate suppliers or pick lots for orders.
- The weather comes from outside IRIS, over HTTP: a weather-mock container serves recorded Open-Meteo and NWS answers (a real humid, rainy night at the DC, 4–5 Dec 2016); live mode calls the real services.
- One command starts SCO Community Edition, the weather mock and the application with the contest dataset; open http://localhost:52773/hguard/ and log in as `superuser` / `SYS`.
- Demo video (3:33, recorded automatically from the running application, captions, no voice-over): https://youtu.be/fD51o4SBDZE
- Online demo, nothing to install and no login: https://humidity-guard.developer.iris-cloud.app/ (InterSystems Developer Cloud; one shared story that starts over by itself after 15 quiet minutes).

## Contents

- [Requirements](#requirements)
- [Install](#install)
- [Open](#open)
- [Sam's Monday in 5 minutes](#sams-monday-in-5-minutes)
- [Reusable parts](#reusable-parts)
- [Community Idea: field-level audit trail (DPI-I-978)](#community-idea-field-level-audit-trail-dpi-i-978)
- [Weather feed health](#weather-feed-health)
- [What is technically interesting](#what-is-technically-interesting)
- [Modes](#modes)
- [The model, in plain words](#the-model-in-plain-words)
- [REST API](#rest-api)
- [Run the tests](#run-the-tests)
- [Bonus table](#bonus-table)
- [Architecture](#architecture)
- [Project layout](#project-layout)
- [Data sources and licences](#data-sources-and-licences)
- [Troubleshooting](#troubleshooting)
- [How this was built](#how-this-was-built)

## Requirements

- Docker Engine 24 or later, or Docker Desktop, with Docker Compose v2.1.1 or later, the first release
  with `docker compose up --wait` (`docker compose version` prints it).
- About 4 GB of free memory and 8 GB of free disk. The SCO image is 1.6 GB to download and 3.9 GB unpacked.
- Free ports 52773 (web), 1972 (IRIS superserver) and 8773 (the weather mock, on 127.0.0.1 only); see
  [Troubleshooting](#troubleshooting) to use others.
- Internet access for the first build: the images, the InterSystems Package Manager, and the contest
  dataset, which the setup downloads from GitHub at a pinned commit and checks file by file. The
  application itself runs offline unless you switch to live mode.
- Linux (x86-64 or ARM64), macOS (Intel or Apple silicon), or Windows 10/11 with Docker Desktop. No step
  needs `sudo` beyond what your Docker installation itself needs.
- Python 3.9 or later, only to run the tests; their oracles download the contest dataset once, too.

## Install

<!-- ci:install -->
```bash
git clone https://github.com/anu-rich/sco-humidity-guard.git
cd sco-humidity-guard
docker compose up -d --build --wait
```
<!-- /ci:install -->

The last command returns when everything is ready: about 3 minutes on a GitHub-hosted runner, most of
it the 1.6 GB image download. Later starts take well under a minute.

What happens on the way:

1. **Weather mock.** A small Python container (`docker/weather-mock`) starts. It answers at the paths of
   the Open-Meteo and api.weather.gov APIs with responses recorded from them.
2. **Image build.** IRIS starts once inside the SCO image: the predefined accounts' passwords are
   un-expired (SCO Community Edition ships them expired), IPM is installed and the module is loaded with
   `zpm "load"`. Its install step downloads the contest dataset from
   [isc-chlangle/sc-developer-contest-setup](https://github.com/isc-chlangle/sc-developer-contest-setup)
   at commit `90f15b9` (17 CSV files and the licence, each checked against its SHA-256 in
   `data/contest/dataset.json`; if a file cannot be fetched or does not match, the build stops and says
   which and why), loads it into SCO, loads the warehouse zones, builds the cubes, and creates the shift
   lead's workflow role, the TLS client for the weather services and the audit trail's watch list.
3. **Container start.** Once SCO's REST API answers, a start hook extends SCO's data model through SCO's
   Data Model API (custom objects `HumidityReading` and `HumidityWindow`, custom attributes on `Product`,
   `ProductInventory` and `SupplyShipmentLine`), fills them from the own dataset (each value recorded in
   the audit trail), compiles the classes that use them, adds the Humidity Guard hosts to the SCO
   production, runs the first humidity poll against the weather mock, and deploys the Business KPIs and
   the IRIS BI dashboard. The container reports healthy when this has finished.

To stop: `docker compose down`; the next `docker compose up -d --wait` starts fresh. To keep the state
between runs, use `docker compose stop` and `docker compose start`.

### From the community IPM registry

Version 1.1.0 is on the community IPM registry (pm.community.intersystems.com). In the `SC` namespace of an SCO 2026.1 instance, with IPM installed in `%SYS` and `zpm "enable -community"` run in `SC`:

```
SC> zpm "install sco-humidity-guard"
SC> do ##class(HGuard.Setup).AfterStart()
```

`AfterStart` is the work of the container start hook; it calls SCO's REST API, at `http://webgateway` as `superuser`/`SYS` unless `SCO_REST_BASE`, `SCO_API_USER` and `SCO_API_PASSWORD` say otherwise, so the predefined passwords must not be expired. The install step needs an SCO instance whose SC_Data holds no other data. The install step downloads the contest dataset from GitHub. The `ipm-registry` workflow does exactly this in a fresh SCO container and then runs the README's checks ([run 48264644084](https://github.com/anu-rich/sco-humidity-guard/actions/runs/48264644084)); `ipm-package` checks the package on every push.

## Open

<!-- ci:urls -->
| What | URL |
|---|---|
| Humidity Guard page | http://localhost:52773/hguard/ |
| The page's data (REST API) | http://localhost:52773/hguard/api/v1/humidity |
| Field history: who changed what, when and why (REST API) | http://localhost:52773/hguard/api/v1/audit/changes |
| Damp windows (SCO Data API, custom object) | http://localhost:52773/api/SC/scdata/v1/humiditywindows |
| Humidity readings (SCO Data API, custom object) | http://localhost:52773/api/SC/scdata/v1/humidityreadings?pageSize=50 |
| Damp hours in the next 24 hours (SCO Business KPI) | http://localhost:52773/api/SC/scbi/v1/kpi/values/HGuardDampHoursAhead |
| IRIS BI dashboard | http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Humidity%20Guard/Humidity.dashboard |
| Workflow inbox (the shift lead's task) | http://localhost:52773/csp/sc/EnsPortal.WFWorklist.zen |
| SCO production with the Humidity Guard hosts | http://localhost:52773/csp/sc/EnsPortal.ProductionConfig.zen |
| Management Portal | http://localhost:52773/csp/sys/%25CSP.Portal.Home.zen?$NAMESPACE=SC |
| Weather mock: its recordings and the requests it has served | http://localhost:8773/mock/health |
<!-- /ci:urls -->

Log in as `superuser` with password `SYS`, the Community Edition's default. In the demo this one
login also plays the night shift lead. The weather mock needs no login.

## Sam's Monday in 5 minutes

Sam runs the CrunchCo Distribution Center in Harrisburg, Pennsylvania. The dataset is a snapshot of
Friday 11 December 2026; the replay plays a real humid, rainy night (about 5.5 mm of rain) on the night
of Sunday 13 to Monday 14 December. Sam's question on Monday morning: *did the damp night spoil
anything, and what did the night shift do about it?*

1. **Sunday 22:00.** Open http://localhost:52773/hguard/. The clock stands at *Sun 13 Dec 22:00 (EST)*.
   Outlook **High**: *10 h at or above 85 % from Mon 14 Dec 01:00 to 11:00 (peak 100 %)*, the real hourly
   values at the DC's location on 4–5 December 2016. *Fetched from* shows where they came from:
   `http://weather-mock:8080/v1/archive`, the weather mock, over HTTP.
2. **The issue opens by itself.** Within about a minute SCO's per-minute task opens an issue for the
   damp window (KPI `HGuardDampWindowAhead`), and SCO's issue analysis runs the BPL
   `HGuard.BP.HumidityAnalysis`. The issue card fills in: severity 3, urgency 2; *zone D1 is modelled
   to reach 66 % with the dock doors open, from Mon 04:00* (the outbound wave).
   - **Lots at risk:** Butter Sugar Cookies (2,960 units), Gingerbread House Kit (210) and Gingerbread
     Cookies (93), limit 60 %. The table shows their days to expiry on Monday: 28, 26 and 21; the
     gingerbread cookies are already too close to expiry to ship to stores.
   - **Supplier deliveries due in the damp window:** 7 deliveries are due at Mon 04:00, 3 of them late
     against their committed date. Two lines would wait in the damp goods-in lane D2 (modelled 62 %,
     limit 60 %): 130 Gingerbread Cookies from Golden Oven Bakery and 304 Gingerbread House Kits from
     Harvest Hollow Nut Co.
   - **Options:** A, *move 3 lots, receive 2 lines in zone C*, is recommended: 5 of the climate room's
     6 free positions, the lot that can no longer ship last. B is *cover the pallets in place*, C
     *no action*. The night shift lead's workflow task is waiting; it is also in the Management
     Portal's Workflow inbox.
3. **The shift lead decides.** Click *Shift lead: choose A*. The page passes the answer to SCO's
   `completeissueworkflow` API; the BPL moves the three lots to zone C and marks the two delivery lines
   to be received there, through SCO's Data API, and tells SCO the action succeeded; SCO closes the issue
   with the shift lead's note. The **field history** lists the five changes: the record, D1 → C (or none
   → C), when, who decided (the logged-in IRIS user), and why (*zone D1 modelled to reach 66.3 %, limit
   60 %*, the SCO issue and option A).
4. **Monday 06:00, Sam arrives.** Click *Mon 06:00*. Still damp outside (High until 11:00), nothing at
   risk, one issue for one damp window, and the answer to Sam's question on one page, without SQL: click
   *Butter Sugar Cookies (12 ct), lot 111f92ef* in the history to see where it has been and why.
5. **Monday 11:00.** Click *Mon 11:00*: the damp air has passed (78 % and falling). *Moved for damp air*
   lists the three lots with *Move back to D1*; click one, and the history shows its third move, with
   the logged-in user and the reason.
6. **The weather feed fails.** In *Weather feed health*, click *Fault drill*: the weather mock fails
   every call and three polls fail (about half a minute: the operation retries each call for 10
   seconds before it gives up). The production's errors appear summed up by pattern (one row: *Open-Meteo
   answered HTTP 503 at http://weather-mock:#/v1/archive?...*), and SCO gets an issue: *Weather feed
   failing: 3 polls in a row without the first weather source*. Click *End the drill*: the next poll
   gets its data and closes the issue.
7. **The other ending.** Click *Start again* (the lots go back to D1, the receiving zones are cleared,
   both recorded in the history; the clock goes back to Sunday 22:00) and wait for the new issue, but do
   not answer it. Click *Mon 11:00*: within a minute SCO closes the issue by itself, resolution
   `noLongerValid`.

The IRIS BI dashboard shows the same night as charts and tables, and the SCO Data API links show the
damp windows, readings and issues as SCO stores them.

Sunday 22:00, the issue in the workflow step (left), and after the shift lead chose A (right):

| Issue open, waiting for the shift lead | After the decision |
|---|---|
| ![Humidity Guard page at Sunday 22:00: outlook High, the SCO issue with severity, urgency, why, impact and the three options](docs/page-issue-open.png) | ![Humidity Guard page after option A: the issue is closed with resolution bpl, the lots are in zone C and the field history lists the moves](docs/page-after-decision.png) |

| IRIS BI dashboard | Workflow worklist | SCO production with the Humidity Guard hosts |
|---|---|---|
| ![IRIS BI dashboard: relative humidity by hour outdoors and per zone, zones in the next 24 hours, damp windows, outdoor hours by band](docs/iris-bi-dashboard.png) | ![Management Portal worklist with the shift lead's task](docs/workflow-worklist.png) | ![Production configuration: SCO's hosts and the Humidity Guard services, processes and operations, all running](docs/sco-production.png) |

The screenshots are taken on a clean runner by `.github/workflows/screenshots.yml`.

## Reusable parts

The application is made of separate classes and files that you can take into your own SCO code; the
table says what each one does. They are not separate packages. The IPM module `sco-humidity-guard`
(`module.xml`) installs the whole application: its install step downloads the contest dataset and loads
it, and it stops when SC_Data already holds other data, so it needs an empty SCO instance. The SCO data
model extension, the production hosts, the Business KPIs and the IRIS BI dashboard are then set up by
the container's start hook (`HGuard.Setup.AfterStart`), once SCO's REST API answers. The site is the
CrunchCo DC (`HGuard.Setup` `SITE`), and the weather mock has recordings for that site only.

| Part | Where | What it gives you |
|---|---|---|
| Weather operations | `HGuard.Weather.OpenMeteoOperation`, `HGuard.Weather.NWSOperation` | Interoperability operations (HTTP outbound adapter) for Open-Meteo's forecast and archive APIs and the NWS point and gridpoint APIs. The adapter's server decides who answers: the real service, a self-hosted Open-Meteo, or the weather mock. |
| Weather mock | `docker/weather-mock` | A standard-library Python server that answers at the real paths with recorded responses, refuses what its recordings cannot answer (another place, other dates or variables, a missing User-Agent), and can fail on purpose (`POST /mock/faults`) to drill the fallbacks. |
| Poll pipeline | `HGuard.Weather.Router`, `HGuard.Humidity.Engine`, DTL `HGuard.Weather.PointToReading` | Fetch, fall back (Open-Meteo, then NWS, then the recording), write hourly readings into an SCO custom object, keep one record per damp window. |
| SCO data model extension | `HGuard.SCO.Model` | Custom objects and attributes created through SCO's Data Model API, idempotently, at container start. |
| Issue KPI on a custom object | `kpi/HGuardDampWindowAhead.json`, `HGuard.Cube.DampWindows` | One SCO issue per damp window, closed by SCO when the window passes or drops; `HGuard.KPI.Deploy` checks a KPI for the SCO 1.7.3 pitfalls before deploying it. |
| Issue analysis and human step | `HGuard.BP.HumidityAnalysis`, `HGuard.Humidity.Analysis`, `HGuard.SCO.Workflow` | A BPL in SCO's issue-analysis context: severity, urgency, scenarios, a workflow task, and the decision carried out through SCO's Data API. |
| Damp-air rules | `python/hguard_weather.py`, `hguard_indoor.py`, `hguard_plan.py` | The outlook rule, the indoor model, the lots and deliveries at risk and the climate-room plan, in standard-library Python run by Embedded Python and testable without IRIS. |
| Field-level audit trail | `HGuard.Audit.*`, `/hguard/api/v1/audit` | Who changed a chosen field of any SCO object, when, from what to what and why ([below](#community-idea-field-level-audit-trail-dpi-i-978)). |
| Feed health | `HGuard.Feed.*`, `python/hguard_feed.py`, `/hguard/api/v1/feed` | Every poll recorded; the production's errors summed up per host and error pattern; an SCO issue while the weather feed keeps failing ([below](#weather-feed-health)). |

To adapt it to another warehouse, change the source: the site is `HGuard.Setup` `SITE`, the zones
(draft factor, baseline, capacity, climate room, goods-in lane) are `data/own/zones.csv`, the products'
sensitivity and limits are `data/own/product_humidity.csv`, the thresholds (85 %, 6 hours, 3 hours
ahead) are at the top of `python/hguard_weather.py`, and the weather mock needs recordings for the new
place (or use live mode).

Scope, plainly: the reference application solves one of Sam's three problems, damp air, from the
forecast to the closed issue. It meets the other two only where its own data does: the expiry of the
lots at risk, and the supplier deliveries due in a damp window (with their lateness). It is not a
supplier-performance tool and does not pick lots for orders.

## Community Idea: field-level audit trail (DPI-I-978)

[DPI-I-978 "Audit Trail History at the Field Level"](https://ideas.intersystems.com/ideas/DPI-I-978),
marked Community Opportunity on the InterSystems Ideas portal, asks for a user interface to audit chosen
fields: who updated a field over time and what changed, without running SQL queries.

What Humidity Guard builds for it:

- **Chosen fields.** A watch list (`HGuard.Audit.Watch`) of fields of SCO data model objects. It starts
  with a lot's zone and quantity, the receiving zone of a delivery line, and a product's humidity limits;
  any stored field of an SC.Data object can be added or switched off on the page (*Watched fields*) or
  with `PUT /hguard/api/v1/audit/fields`.
- **Who, when, what and why.** Every change Humidity Guard makes goes through `HGuard.Audit.Trail`: it
  reads the old value, writes the new one (through SCO's Data API; with SQL for the values written at
  setup and by the replay's reset), reads it back and records the record, the field, old and new value,
  the time, the IRIS user, the channel (page, workflow decision, workflow inbox, replay reset, setup) and
  the reason, with the SCO issue and the option it carries out.
- **Changes made elsewhere.** A production service (*HGuard Field Audit*) compares the watched fields
  with their last known values every minute and records what changed outside Humidity Guard, through
  SCO's Data API, SQL or another application.
- **The interface.** The page's *Field history* table, filtered by field or by record (click a record),
  and `GET /hguard/api/v1/audit/changes?object=ProductInventory&uid=...&field=storageZone`.

Try it: steps 3 to 5 of [Sam's Monday](#sams-monday-in-5-minutes), or

```bash
curl -u superuser:SYS "http://localhost:52773/hguard/api/v1/audit/changes?object=ProductInventory&field=storageZone&limit=10"
```

How it helps Sam: on Monday morning the answer to *who moved the gingerbread pallets to zone C, when and
why* is one click, with the SCO issue and the forecast behind the move; a change that did not go through
the night procedure shows up as *Outside Humidity Guard*.

Not covered: by default IRIS keeps no user for a change made outside Humidity Guard, and SCO's tables
cannot take triggers without changing SCO's classes, so such an entry has no user and the time it was
noticed, within a minute; history starts when the module is installed.

## Weather feed health

Every damp-air alert depends on the weather that reaches it, so the application watches its own feed:

- **Polls.** The weather router records every poll (`HGuard.Feed.Poll`): whether the mode's first source
  answered, which source was used, and what went wrong.
- **Errors.** `HGuard.Feed.Health.Stats` reads the errors of the namespace's production from its event
  log, SCO's hosts included, and sums them up per host and error pattern: the message with placeholders
  for its varying details (URL queries, quoted values, uids, numbers), keeping error codes and HTTP
  status codes (`python/hguard_feed.py`). Next to it: the calls and the error answers of each Humidity
  Guard host, from the message headers.
- **An SCO issue.** After three polls in a row without the first source, an SCO issue is opened
  (*Weather feed failing ... Humidity alerts may be stale*); the next poll that gets its data closes it.
- **A fault drill.** The weather mock can fail on purpose, so all of this can be seen without waiting for
  a real outage: *Fault drill* on the page, or `POST /hguard/api/v1/feed/drill`.

Try it: step 6 of [Sam's Monday](#sams-monday-in-5-minutes), or

```bash
curl -u superuser:SYS -X POST -H "Content-Type: application/json" -d '{"polls":3}' http://localhost:52773/hguard/api/v1/feed/drill
curl -u superuser:SYS -X POST -H "Content-Type: application/json" -d '{}' http://localhost:52773/hguard/api/v1/feed/drill/end
```

When the feed stops, the card says so and SCO keeps an issue open until data arrives again, so nobody
acts on stale numbers without knowing it. The card is a page view and a REST resource (`?hours=` from 1
to 720, 24 by default); it is not an IRIS BI dashboard.

## What is technically interesting

- **SCO's whole issue life cycle, with no shortcut around SCO.** The issue is raised by SCO's own
  per-minute task from a Business KPI (`issueKpi: true`), analysed by SCO's issue analysis (the KPI's
  `analysisService` names our BPL), handed to an Interoperability Workflow task with
  `saveWorkflowAnalysisToIssue()`, answered through SCO's `completeissueworkflow` API, and closed by
  SCO either after `WorkflowActionStatus` (the action succeeded) or by itself as `noLongerValid`.
- **One issue per damp window.** The KPI watches a custom object, `HumidityWindow`, one record per
  damp window, rather than the site: SCO raises an issue only once per record, so every damp window
  gets its own record and its own issue, and the issue closes when its window is Passed or Dropped.
- **Weather from outside IRIS, through the same operations in every mode.** The production has two
  items of each weather operation class: one pointed at the real service (live), one at the weather
  mock (replay and fixture). The router picks by mode; no weather file is read inside IRIS. The mock
  checks the requests (location, variables, dates, User-Agent) and can fail on purpose, which the tests
  use to drill the fallback from Open-Meteo to the NWS.
- **SCO's data model extended through SCO's API.** Two custom objects and four custom attributes are
  created with `/scmodel/v1/objects` and `/scmodel/v1/attributes`; SCO generates the classes and the
  Data API paths. Because there is no web server while the image is built, this runs when the
  container starts, and the classes that use the new objects (a DTL and two cubes, `src-runtime/`) are
  compiled right after.
- **Interoperability, added by code to SCO's running production** (SCO's production class is not
  modified): two timer services (weather and field audit), an adapterless service for on-demand polls,
  a router process, four HTTP operations, a DTL into the custom object, the BPL, the workflow
  operation, and SCO's `SingleIssueBS`, which the Community Edition production lacks.
- **A dataset that is downloaded, not shipped.** The contest CSVs come from their GitHub repository at
  a pinned commit, each checked by SHA-256 before it is loaded, inside IRIS (`HGuard.Data.Download`) and,
  for the test oracles, outside it (`data/contest/contest_dataset.py`).
- **Numbers that do not drift.** The replay and the fixture fix the clock; the replay night follows the
  as-of date (`AS_OF_DATE`) shared with the rest of the application.
- **Tests that wait for SCO, not for mocks of SCO.** CI installs from this README on a clean runner and
  watches SCO open, analyse and close real issues; expected values come from an independent oracle over
  the raw files.

## Modes

| `HUMIDITY_MODE` | Weather | Clock |
|---|---|---|
| `replay` (default) | the recorded humid, rainy night of 4–5 Dec 2016 at the DC, from the weather mock's Open-Meteo archive path, played on the night after the first Sunday on or after the as-of date | a replay clock you move with the page's buttons or `POST /hguard/api/v1/humidity/replay` |
| `fixture` | the Open-Meteo and NWS forecasts recorded on 2026-12-01 at 10:00 UTC, from the weather mock | fixed at the recording hour |
| `live` | api.open-meteo.com now, api.weather.gov as second source; the recorded forecast from the weather mock if both fail | the real time |

Set it before starting, for example `HUMIDITY_MODE=live docker compose up -d --wait`, or switch while
running with `PUT /hguard/api/v1/humidity/mode` and `{"mode":"live"}`. Live mode calls only
api.open-meteo.com and api.weather.gov, with the User-Agent `sco-humidity-guard/0.1`.

## The model, in plain words

- **Damp window**: 6 or more hours in a row with outdoor relative humidity at or above 85 %. The
  outlook is **High** when a damp window is under way or due within 3 hours (this opens the issue),
  **Watch** when damp hours are forecast in the next 24 hours, **Normal** otherwise.
- **Indoor humidity** in a zone is not measured. It is modelled from the outdoor humidity and the dock
  door activity, as an illustration, not building physics:
  *zone RH = baseline + draft factor × share of the hour the dock doors stand open × (outdoor RH −
  baseline)*, plus a small fixed variation of at most 0.8 points. It ignores temperature and
  condensation. It only says that staging lanes near the dock doors follow the outdoor air when the
  doors are open, racks further back barely move, and the climate room stays near its set point.
- **Lots at risk**: a lot whose zone is modelled to reach the product's critical humidity during the
  damp window. The critical values (60 % for baked cookies, 70–80 % for candy, chocolate and nuts) are
  illustrative choices for the demo, written in `data/own/product_humidity.csv`.
- **Expiry of a lot at risk**: counted on the date of the damp window by the application's expiry rule
  (expired with 0 days left or fewer, too soon to ship with 1 to 21 days left: this application's reading
  of the contest's 3-week rule).
- **Deliveries due in the damp window**: SCO supply shipments to the DC, not yet arrived, whose
  estimated arrival falls in the rest of the window. SCO's Data API gives the dataset's times in UTC, and
  the page shows them in US Eastern time. A delivery line is at risk when the goods-in lane (zone D2) is
  modelled to reach the product's limit in the hour it is due. A delivery is late when it is due after
  its committed time of arrival.
- **The plan for the climate room**: its free positions (capacity minus lots stored) go first to goods
  that can still ship, then to the earliest risk, the more sensitive product, the more units; each lot
  and each delivery line takes one position; expired lots get none.
- **Severity** 3 when a High-sensitivity lot or delivery line is at risk, 2 for Medium only, 1 for none.
  **Urgency** 3 when the first risk (a zone reaching a lot's limit, or a delivery at risk being due) is
  within 2 hours, 2 within 8 hours, 1 later.

## REST API

Base URL `http://localhost:52773/hguard/api/v1`, Basic authentication, JSON in and out.

| Method and path | What it does |
|---|---|
| `GET /humidity` | clock and mode, outlook (with the URL the weather came from), current damp window, lots and deliveries at risk with the plan, zones, lots moved for damp air, the SCO issue with its analysis and workflow task, recent issues, KPI values |
| `GET /humidity/series` | hourly readings outdoors and per zone (`from`, `to` optional, UTC) |
| `POST /humidity/replay` | `{"hours":1}`, `{"to":"2026-12-14T11:00:00Z"}` or `{"reset":true}`; moves the replay clock and polls |
| `PUT /humidity/mode` | `{"mode":"replay"}`, `"fixture"` or `"live"` |
| `POST /humidity/poll` | polls now, through the production |
| `POST /humidity/issues/{uid}/decision` | `{"option":"A","comment":"..."}`: the shift lead's answer, passed to SCO's `completeissueworkflow` |
| `POST /humidity/lots/{uid}/zone` | `{"zone":"D1","reason":"..."}`: moves a lot through SCO's Data API, recorded in the field history |
| `GET /audit/changes` | the field history, newest first (`object`, `uid`, `field`, `issue`, `limit` optional) |
| `GET /audit/fields`, `PUT /audit/fields` | the watched fields; `{"object":"Product","field":"shelfLife","enabled":true}` adds or switches one |
| `POST /audit/scan` | looks for changes made outside Humidity Guard now |
| `GET /feed` | the weather feed's health: recent polls, the streak without the first source, the feed issues in SCO, calls and errors per host, the production's errors per error pattern (`hours` optional) |
| `POST /feed/drill`, `POST /feed/drill/end` | `{"polls":3}`: fault drill on the weather mock (replay and fixture modes); end it |
| `GET /health`, `GET /as-of`, `PUT /as-of`, `GET /dataset` | the application's state (including whether the module is registered with IPM), the as-of date, the dataset with its source commit and SHA-256 check |

```bash
curl -u superuser:SYS http://localhost:52773/hguard/api/v1/humidity
```

## Run the tests

<!-- ci:test -->
```bash
docker compose exec -T sco iris session IRIS -U SC "##class(HGuard.Setup).RunTests()"
python3 -m unittest discover -s tests/py -v
```
<!-- /ci:test -->

- The first command runs the ObjectScript `%UnitTest` classes in `tests/HGuard/Test/` inside the
  container and exits with status 1 if any test fails: SCO data model extension, production hosts,
  weather from the mock and no weather file in IRIS, workflow role, the DTL, the cubes, the Embedded
  Python rules on the recorded night, the downloaded dataset (SHA-256), the audit trail, the feed's
  error types and an open feed issue during SCO's task chain, and one run of
  SCO's per-minute task chain (`SC.Tasks.MasterTask`), which must finish without an error (one broken
  issue KPI stops that chain for every KPI).
- The second command runs the Python tests in `tests/py/`. `test_humidity.py` follows the whole life
  cycle on the running application and waits for SCO's own scheduler (a few minutes), including the
  field history and a fault drill on the weather mock; `test_y_feed.py` drills the feed health and its
  SCO issue; `test_owndata.py`, `test_mapping.py`, `test_feed.py` and `test_weather_mock.py` need no
  container. Expected values come from `oracle_humidity.py` and
  `oracle.py`, which read the raw files on their own; they download the contest dataset once into
  `.cache/` (`CONTEST_DATA_DIR` points them at a copy instead). Use `BASE_URL`, `IRIS_USER`,
  `IRIS_PASSWORD` and `WEATHER_MOCK_URL` to point them elsewhere.

## Bonus table

The technology bonuses this entry claims, in the Bonus Table template the organizers posted in the
comments to the contest's [technology bonus post](https://community.intersystems.com/post/technology-bonuses-intersystems-programming-contest-holiday-rush-supply-chain): a + in *Added* marks a claimed bonus,
and *Proof* says where to see it.

| Bonus Title | Proof | Added |
|---|---|:---:|
| Build Your Own Dataset | `data/own/`: the warehouse zones (draft factors, capacities, the climate room and the goods-in lane), loaded into the application's zone table at install (`HGuard.Zone.Zone`), and the products' humidity sensitivity and the lot positions, written into SCO custom attributes at container start (`HGuard.SCO.Model`); the analysis uses all three; the generator also writes the dock door activity and the indoor humidity modelled (not measured) for the replayed night, which the tests check; see its README | + |
| Business Intelligence Visualization |  |  |
| Embedded Python | run inside IRIS by `HGuard.Humidity.Py`: `python/hguard_weather.py` (Open-Meteo and NWS parsing, outlook rule), `python/hguard_indoor.py` (indoor model, lots at risk), `python/hguard_plan.py` (deliveries due in the damp window, the climate-room plan) and the replay helpers in `python/hguard_owndata.py`; `python/hguard_feed.py` (the production's errors per error pattern), run by `HGuard.Feed.Health`; and `python/hguard_dataset.py` (contest dataset mapping), run by `HGuard.Data.Loader` | + |
| Docker Container Usage | `docker-compose.yml` (SCO, the Web Gateway and the weather mock), `Dockerfile`, `docker/`; the commands are in [Install](#install), and [Sam's Monday in 5 minutes](#sams-monday-in-5-minutes) walks through a warehouse task | + |
| IPM Package Deployment | `zpm "install sco-humidity-guard"` from the community IPM registry (version 1.1.0), then `do ##class(HGuard.Setup).AfterStart()`; installed into a fresh SCO container and checked by the `ipm-registry` workflow ([run 48264644084](https://github.com/anu-rich/sco-humidity-guard/actions/runs/48264644084)); see [IPM](#from-the-community-ipm-registry) | + |
| Online Demo | https://humidity-guard.developer.iris-cloud.app/ on InterSystems Developer Cloud, no login: the whole story with the page's own buttons (move the clock, decide as the shift lead, watch SCO close the issue), as one shared story that starts over by itself after 15 quiet minutes; the IRIS BI dashboard and the Workflow inbox are shown as pictures | + |
| Implement an InterSystems Community Idea | [DPI-I-978 "Audit Trail History at the Field Level"](https://ideas.intersystems.com/ideas/DPI-I-978): `HGuard.Audit.*`, the page's *Field history*, `/hguard/api/v1/audit`; see [Community Idea](#community-idea-field-level-audit-trail-dpi-i-978) and steps 3 to 5 of [Sam's Monday](#sams-monday-in-5-minutes) | + |
| Find a Bug in Supply Chain Orchestrator | reported by this entry's author, each with steps to reproduce: first, [sco-bug-reports#45](https://github.com/intersystems-community/sco-bug-reports/issues/45) (closeissue answers 200 for a comment over 512 characters, but the issue stays open); second, [sco-bug-reports#49](https://github.com/intersystems-community/sco-bug-reports/issues/49) (an inactive issue KPI still raises and closes issues) | + |
| Complete the Survey | the contest's participant questionnaire, answered for this project on 2026-12-09 | + |
| First Article on Developer Community |  |  |
| Second Article on Developer Community |  |  |
| Video | [demo of Sam's Monday morning on YouTube](https://youtu.be/fD51o4SBDZE), 3:33, recorded from the running application | + |

Total: 23 points (Build Your Own Dataset 3, Embedded Python 3, Docker Container Usage 2, IPM Package Deployment 2, Online Demo 2, Implement an InterSystems Community Idea 4, Find a Bug in Supply Chain Orchestrator 3, Complete the Survey 1, Video 3).

## Architecture

```
 browser / curl                                   GitHub Actions (tests)
       |                                                |
       v                                                v
 webgateway  (Apache + InterSystems Web Gateway, port 52773)
       |
       v
 sco  (SCO Community Edition 2026.1-1.7.3, namespace SC)
   /hguard/ui/, /hguard/api/v1/          page and REST API (HGuard.API.*)
   SCO production SC.Core.BP.SCDefaultProduction, plus:
     HGuard Weather Scheduler  --+                     (Ens.InboundAdapter, every 30 s)
     HGuard Weather Poll       --+--> HGuard Weather Router
                                      (process)   live:           --> HGuard Open-Meteo, HGuard NWS ----> api.open-meteo.com, api.weather.gov
                                                  replay, fixture: --> HGuard Open-Meteo Mock,      ----> weather-mock (container, port 8080:
                                                                       HGuard NWS Mock                    recorded answers at the same paths)
                                          |
                                          +-- DTL HGuard.Weather.PointToReading --> SC.Data.HumidityReading (custom object)
                                          +-- outlook rule (Python) ------------> SC.Data.HumidityWindow  (custom object)
                                          +-- rebuild cubes HGuardHumidity, HGuardDampWindows
     HGuard Field Audit (every 60 s) --> HGuard.Audit.Trail.Scan: watched SC.Data fields changed elsewhere
     every poll --> HGuard.Feed.Poll; 3 in a row without the first source --> SCO issue (Data API), closed when it answers
   SCO per-minute task SC.Tasks.MasterTask
     KPI HGuardDampWindowAhead (issue KPI on HGuardDampWindows) --> opens / closes SC.Data.Issue
     analysisService --> Queue/Run Issue Analysis --> HGuard Humidity Analysis (BPL)
                                                        +-- lots at risk (with expiry), deliveries due, plan, severity, urgency, options
                                                        +-- HGuard Shift Lead (EnsLib.Workflow.Operation) --> task
   /api/SC/scbi/v1/completeissueworkflow  <-- the page (shift lead's answer)
   BPL: option A --> HGuard.Audit.Trail --> PATCH /api/SC/scdata/v1/productinventories/{uid} storageZone=C
                                        --> PATCH /api/SC/scdata/v1/supplyshipmentlines/{uid} receivingZone=C
                --> WorkflowActionStatus --> issue closed
   IRIS BI dashboard Humidity Guard/Humidity (dfi/)
```

## Project layout

```
docker-compose.yml     the three services, settings and healthchecks
Dockerfile             SCO image + this application, installed at build time
docker/                build step, start hook, Web Gateway image and configuration
docker/weather-mock/   the weather mock: server.py and the recorded answers it serves (recordings/)
module.xml             IPM module
src/HGuard/            ObjectScript classes (UDL): API, Humidity, Weather, Audit, Feed, BP, SCO, Data, Zone, Cube, ...
src-runtime/HGuard/    classes compiled at container start, after SCO has created the custom objects
python/                Embedded Python: weather, indoor model, plan, feed error types, dataset generator, dataset mapping
kpi/                   SCO Business KPI definitions (JSON), deployed through SCO's Analytics API
dfi/                   IRIS BI pivots and dashboard
web/                   the page served by IRIS
data/contest/          the contest dataset's manifest (source, commit, SHA-256) and its downloader for the tests
data/own/              the application's own dataset and what the generator writes (see its README)
tests/HGuard/Test/     ObjectScript unit tests
tests/py/              Python tests and the oracles
docs/                  screenshots
.github/               CI: follows this README on a clean runner; manual screenshot, video and live-check runs
```

## Data sources and licences

- The contest dataset: downloaded at setup from
  [isc-chlangle/sc-developer-contest-setup](https://github.com/isc-chlangle/sc-developer-contest-setup),
  commit `90f15b9`, unchanged (SHA-256 checked), MIT licence, Copyright (c) 2026 InterSystems Corporation
  (the licence file is downloaded with the data). The dataset is not stored in this repository
  (`data/contest/README.md`), apart from four columns of its `productInventory.csv` in
  `data/own/lot_zones.csv` (next item).
- `docker/weather-mock/recordings/`: weather data by [Open-Meteo.com](https://open-meteo.com/), licence
  [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), and from the US National Weather Service
  (api.weather.gov), a US government work in the public domain. What was changed: the answers were
  recorded on 2026-12-01 (the NWS point answer on 2026-12-07); the NWS gridpoint answer is trimmed to its
  humidity, temperature and dew point layers; the replay plays the archived hourly values of 4–5 Dec 2016
  unchanged but on other dates (moved by whole weeks to the as-of weekend), and only the hours around the
  clock are stored. The archived values come from Open-Meteo's historical weather API, which is based on
  reanalysis data of the Copernicus Climate Change Service (C3S) at ECMWF: contains modified Copernicus
  Climate Change Service information 2026; neither the European Commission nor ECMWF is responsible for
  any use that may be made of the Copernicus information or data it contains. The page and the IRIS BI
  dashboard show the Open-Meteo credit next to the data.
- `data/own/`: written and generated for this repository; see `data/own/README.md` for what is
  invented and how. One exception: `lot_zones.csv` repeats four columns of the contest dataset's
  `productInventory.csv` for each of its 120 lots (`uid`, `productId`, `quantity`, `expirationDate`),
  next to the generated `storageZone` and `rule`; those columns are under the dataset's MIT licence,
  Copyright (c) 2026 InterSystems Corporation, copied unchanged as `data/own/LICENSE-contest-dataset`.
- `docker/webgateway/CSP.conf` and `CSP.ini`: copies, unchanged, from
  [intersystems-community/sco-community-setup-example](https://github.com/intersystems-community/sco-community-setup-example),
  commit `6e01194`, MIT licence, Copyright (c) 2026 InterSystems Developer Community
  (`docker/webgateway/LICENSE`); the compose layout follows the same example. The Web Gateway image
  build strips Windows line endings from them, in case a checkout added any.
- `python/hguard_dataset.py` and the schema queries and `LOAD DATA` statement in
  `src/HGuard/Data/Loader.cls`: adapted from
  [intersystems-community/sco-workbench](https://github.com/intersystems-community/sco-workbench),
  commit `552b3cc`, files `backend/src/util/sc-data-mapping.ts` and
  `backend/src/iris/sc-data-load-ops.ts`, MIT licence, Copyright (c) 2026 InterSystems Corporation
  (`python/LICENSE-sco-workbench`); the header of each file lists the adapted parts.
- Images: `containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3` and
  `containers.intersystems.com/intersystems/webgateway:2026.1`, pulled from the InterSystems Container
  Registry, and `python:3.13-alpine` from Docker Hub for the weather mock, pulled when you build; nothing
  from the SCO image is redistributed in this repository.
- IPM 0.10.10 is downloaded from the community registry (pm.community.intersystems.com) during the build.
- Everything else in this repository was written for it.

How the application uses SCO: through SCO's REST APIs (Data, Analytics and Data Model APIs); through
its data model tables (`SC_Data.*`, read with SQL, and the custom objects and attributes it creates
written as objects or with SQL); by running `SC.Core.Tasks.BuildCubes` once at install and
`SC.Tasks.MasterTask` once in a unit test; by adding `SC.Core.BP.Service.SingleIssueBS` and
`EnsLib.Workflow.Operation`, with its own hosts, to SCO's running production by code (SCO's production
class is not changed); and in its issue analysis BPL through SCO's issue-analysis context
(`SC.Core.BP.IssueContext`, `SC.Core.BP.Message.IssueAnalysisRequest`,
`SC.Core.Data.Internal.IssueAnalysis`) and `SC.Core.Util.IssueUtil.WorkflowActionStatus`.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `Bind for 0.0.0.0:52773 failed: port is already allocated` | Another IRIS or SCO container uses the port. Stop it, or choose other ports: `WEB_PORT=52780 SUPERSERVER_PORT=1980 WEATHER_PORT=8780 docker compose up -d --wait`, then use port 52780 in the URLs (and 8780 for the weather mock; the tests take `WEATHER_PORT` too). |
| `unknown flag: --wait` | Docker Compose is older than v2.1.1, the first release with `up --wait`. Update Docker, or run `docker compose up -d --build` and wait until `docker compose ps` shows `healthy`. |
| The build stops with *Cannot download the contest dataset* | The build fetches the dataset from raw.githubusercontent.com; the message names the file and the reason (no connection, HTTP status, or a SHA-256 that does not match). Check the internet access of Docker builds (proxy, firewall) and build again. |
| `--wait` ends with `container ... is unhealthy` | The start hook did not finish. Its log: `docker compose exec sco cat /tmp/hguard-after-start.log`. IRIS's log: `docker compose logs sco`. |
| The first poll fails, or the page shows *No weather source answered* | The weather mock is not reachable from IRIS. `docker compose ps` should show `weather-mock` healthy; its log: `docker compose logs weather-mock`. |
| The issue card stays empty | SCO opens issues and runs their analysis from its per-minute task; allow up to two minutes. The production's event log (Management Portal, Interoperability) shows the BPL's runs. |
| *SCO did not accept the answer yet* | SCO registers the workflow task with its per-minute task; answer again a minute later. |
| Live mode shows a note about a fallback | Open-Meteo or the NWS did not answer; the note says which source was used. |
| The build stops with `Image build step failed` | The lines above it name the failing step; such failures are bugs worth reporting. |
| The build log shows *WARNING: The module is NOT registered with IPM* | IPM could not be installed or `zpm "load"` failed; the build compiled the sources directly instead, so the application works but `zpm "list"` does not show it (and the unit test `IPMTest` fails). |
| 401 Unauthorized | Use `superuser` / `SYS`. If you changed the password in the portal, set `SCO_API_USER` and `SCO_API_PASSWORD` in `docker-compose.yml`; the start hook and the BPL call SCO's APIs with them. |
| Windows: `/bin/sh^M` or similar errors | The files were checked out with CRLF line endings. `.gitattributes` prevents this for new clones; otherwise run `git config core.autocrlf false` and clone again. |
| Start from scratch | `docker compose down`, then `docker compose up -d --build --wait`. |

## How this was built

The code, tests and documentation in this repository were written by AI coding agents (Claude, Anthropic) at the request of the repository owner.

## License

MIT, see [LICENSE](LICENSE). Third-party files keep their own licences: the Web Gateway configuration
(`docker/webgateway/LICENSE`), the code adapted from sco-workbench (`python/LICENSE-sco-workbench`), the
recorded weather data (Open-Meteo, CC BY 4.0; NWS, public domain), and the contest dataset, which is
downloaded at setup with its MIT licence; the four contest columns in `data/own/lot_zones.csv` come with
that licence too (`data/own/LICENSE-contest-dataset`).
