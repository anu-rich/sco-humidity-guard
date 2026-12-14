# Humidity Guard: reference

Details behind the [README](../README.md), for people who read or reuse the code.

- [Architecture](#architecture)
- [What happens during the install](#what-happens-during-the-install)
- [The IPM package](#the-ipm-package)
- [Modes](#modes)
- [Several visitors at once](#several-visitors-at-once)
- [The as-of date](#the-as-of-date)
- [The model, in plain words](#the-model-in-plain-words)
- [REST API](#rest-api)
- [Community Idea: field-level audit trail (DPI-I-978)](#community-idea-field-level-audit-trail-dpi-i-978)
- [Field history](#field-history)
- [Weather feed health](#weather-feed-health)
- [Adapting it to another warehouse](#adapting-it-to-another-warehouse)
- [Reusable parts](#reusable-parts)
- [The contest's five criteria, and where to look](#the-contests-five-criteria-and-where-to-look)
- [Project layout](#project-layout)
- [Data sources and licences in full](#data-sources-and-licences-in-full)
- [How the application uses SCO](#how-the-application-uses-sco)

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
                                          +-- a damp window has changed: HGuard.SCO.Task asks for SCO's task at once
     HGuard Visitors (only with VISITORS) --> the same for a visitor's copy of the warehouse, without fetching weather
     HGuard Field Audit (every 60 s) --> HGuard.Audit.Trail.Scan: watched SC.Data fields changed elsewhere
     every poll --> HGuard.Feed.Poll; 3 in a row without the first source --> SCO issue (Data API), closed when it answers
   SCO per-minute task SC.Tasks.MasterTask
     KPI HGuardDampWindowAhead (issue KPI on HGuardDampWindows) --> opens / closes SC.Data.Issue
     analysisService --> Queue/Run Issue Analysis --> HGuard Humidity Analysis (BPL)
                                                        +-- lots at risk (with expiry), deliveries due, plan, severity, urgency, options
                                                        +-- HGuard Shift Lead (EnsLib.Workflow.Operation) --> task
   /api/SC/scbi/v1/completeissueworkflow  <-- the page (shift lead's answer)
   BPL: A or B   --> HGuard.Audit.Trail --> PATCH /api/SC/scdata/v1/productinventories/{uid} storageZone
                                        --> PATCH /api/SC/scdata/v1/supplyshipmentlines/{uid} receivingZone
                --> WorkflowActionStatus --> issue closed
   IRIS BI dashboard Humidity Guard/Humidity (dfi/)
```

- The issue is raised by SCO's own per-minute task from a Business KPI (`issueKpi: true`), analysed by SCO's
  issue analysis (the KPI's `analysisService` names our BPL), handed to an Interoperability Workflow task with
  `saveWorkflowAnalysisToIssue()`, answered through SCO's `completeissueworkflow` API, and closed by SCO after
  `WorkflowActionStatus` (the action succeeded) or by itself as `noLongerValid`.
- In the replay a whole night passes with a few clicks, so SCO does not wait for the next full minute. When a damp window
  has changed, `HGuard.SCO.Task` asks IRIS's task manager to run SCO's task now (`%SYS.Task` `RunNow` and `WakeTASKMGR`), and
  SCO's service *Queue Issue Analysis* looks every 2 seconds instead of every 30. The task, the KPI and the analysis
  are SCO's, and the task manager never runs a task twice at the same time.
- The cube behind the KPI changes only while SCO's task does not run, one change at a time. If it changes while the task
  reads it, SCO finds too few damp windows and closes the issues of the others
  ([what happened](BUILD-NOTES.md#what-went-wrong-and-how-it-was-solved)).
- Texts have limits: SCO keeps 512 characters of an option's description, and a workflow task request takes 2,000 of its
  message. A longer message stops the business process, and nobody is asked. So the options stay whole, and a long list
  of lots is cut.
- Two custom objects and four custom attributes are created through SCO's Data Model API
  (`/scmodel/v1/objects`, `/scmodel/v1/attributes`); SCO generates their classes and Data API paths. There is no
  web server while the image is built, so this runs when the container starts, and the classes that use the new
  objects (a DTL and two cubes, `src-runtime/`) are compiled right after.
- The hosts are added to SCO's running production by code, without changing SCO's production class: two timer
  services (weather and field audit), an adapterless service for on-demand polls, a router process, four HTTP
  operations, the BPL, the workflow operation, and SCO's `SingleIssueBS`, which the Community Edition's production
  lacks; with the setting `VISITORS` also an operation that makes the visitors' copies of the warehouse.
- The production has two items of each weather operation class: one pointed at the real service (live), one at
  the weather mock (replay and fixture). The router picks by mode; no weather file is read inside IRIS.

## What happens during the install

1. **Weather mock.** A small Python container (`docker/weather-mock`) starts. It answers at the paths of the
   Open-Meteo and api.weather.gov APIs with responses recorded from them.
2. **Image build.** IRIS starts once inside the SCO image: the predefined accounts' passwords are un-expired (SCO
   Community Edition ships them expired), IPM is installed and the module is loaded with `zpm "load"`. Its install
   step downloads the contest dataset from
   [isc-chlangle/sc-developer-contest-setup](https://github.com/isc-chlangle/sc-developer-contest-setup) at commit
   `90f15b9` (17 CSV files and the licence, each checked against its SHA-256 in `data/contest/dataset.json`; if a
   file cannot be fetched or does not match, the build stops and says which and why), loads it into SCO, loads the
   warehouse zones, builds the cubes, and creates the shift lead's workflow role, the TLS client for the weather
   services and the audit trail's watch list.
3. **Container start.** Once SCO's REST API answers, a start hook (`docker/after-start.sh`, with more tries if it does not finish) extends SCO's data model (custom objects
   `HumidityReading` and `HumidityWindow`, custom attributes on `Product`, `ProductInventory` and
   `SupplyShipmentLine`), fills them from the own dataset (each value recorded in the audit trail), compiles the
   classes that use them, adds the Humidity Guard hosts to the SCO production, runs the first humidity poll, and
   deploys the Business KPIs and the IRIS BI dashboard. The container reports healthy when this has finished.

`docker compose down` stops and removes everything; the next `docker compose up -d --wait` starts fresh. To keep the
state between runs, use `docker compose stop` and `docker compose start`.

## The IPM package

`sco-humidity-guard` is on the community IPM registry (pm.community.intersystems.com). In the `SC` namespace of an SCO
2026.1 instance, with IPM installed in `%SYS` and `zpm "enable -community"` run in `SC`:

```
SC> zpm "install sco-humidity-guard"
SC> do ##class(HGuard.Setup).AfterStart()
```

- The install step needs an SCO instance whose SC_Data holds no other data; it downloads the contest dataset from
  GitHub and loads it, and stops when other data is there. The module installs the whole application, not single
  parts.
- `AfterStart` is the work of the container's start hook. It calls SCO's REST API, at `http://webgateway` as
  `superuser`/`SYS` unless `SCO_REST_BASE`, `SCO_API_USER` and `SCO_API_PASSWORD` say otherwise, so the predefined
  passwords must not be expired.
- The weather mock is a container of its own (`docker/weather-mock`), which IPM does not start. When none answers at
  `weather-mock:8080` and `HUMIDITY_MODE` is not set, `AfterStart` takes live weather instead of the replayed night.
- Two workflows check this in a fresh SCO container and then run the README's checks: `ipm-registry` with the package
  on the community registry (for version 1.3.0: [run 49256270849](https://github.com/anu-rich/sco-humidity-guard/actions/runs/49256270849)),
  and `ipm-package` with the package built from the commit, on every push to `main`.

## Modes

| `HUMIDITY_MODE` | Weather | Clock |
|---|---|---|
| `replay` (default) | the recorded humid, rainy night of 4–5 Dec 2016 at the DC, from the weather mock's Open-Meteo archive path, played on the night after the first Sunday on or after the as-of date | a replay clock you move with the page's buttons or `POST /hguard/api/v1/humidity/replay` |
| `fixture` | the Open-Meteo and NWS forecasts recorded on 2026-12-01 at 10:00 UTC, from the weather mock | fixed at the recording hour |
| `live` | api.open-meteo.com now, api.weather.gov as second source; the recorded forecast from the weather mock if both fail | the real time |

Set it in a file named `.env` next to `docker-compose.yml` (`HUMIDITY_MODE=live`) or in the environment, then run
`docker compose up -d --wait`; or switch while running with `PUT /hguard/api/v1/humidity/mode` and `{"mode":"live"}`.
Live mode calls only api.open-meteo.com and api.weather.gov, with the User-Agent `sco-humidity-guard/0.1`. The page warns as
far ahead as the forecast goes (today and the next two days) and names the lots at risk for the next 48 hours; SCO opens the
issue when the damp air is 3 hours away.

## Several visitors at once

A normal installation has one warehouse, and everybody who opens the page sees the same clock, the same lots and the same
SCO issue, as a shift does. For a public demo that is wrong: two people would move each other's clock and take each other's
decision. The setting `VISITORS` gives every browser a warehouse of its own in SCO:

<!-- ci:visitors -->
```bash
VISITORS=3 docker compose up -d --wait
python3 -m unittest discover -s tests/py -p test_visitors.py -v
```
<!-- /ci:visitors -->

The first command starts SCO afresh with at most three such warehouses, the second lets visitors play in them at the same time;
CI runs both with every push to `main`.

- **A copy in SCO.** When a browser opens the page for the first time, `HGuard.Visitor.Warehouse` copies the location, its 120
  lots and the supplier deliveries due in the replayed night. A copied record has the uid of the original with a dot and a
  number at the end, for example `LOC-WARE-001.7`. That takes less than a second.
- **SCO runs the issues side by side.** Every copy has its own replay clock and its own damp windows. SCO's KPI raises an issue for
  each, SCO's analysis runs the BPL for each, and each has its own question to the shift lead. One visitor's answer moves only that
  visitor's lots, through SCO's Data API.
- **The same for all:** the weather, the modelled indoor humidity, the zones and the products; also the weather feed with
  its fault drill.
- **Who is who.** The page sends a random id of the browser (header `X-Humidity-Guard-Visitor`, kept in the browser's local
  storage). A request without it, for example from `curl` or Power BI, sees the original warehouse.
- **When all places are taken.** A newcomer gets the place of the visitor whose last click was the longest ago, if that was
  more than ten minutes ago. Otherwise the newcomer shares the original warehouse, and the page says so.
- **On a small server.** A copy needs little memory, but every connection of the Web Gateway is an IRIS process of 10 to 30 MiB,
  and by default their number has no limit. For SCO in 1 GB, run Apache with a single process and limit the connections
  (`Maximum_Server_Connections` in `CSP.ini`): 8 for the page, and 8 of their own for SCO's API under `/api`, which the page's
  requests call. With that and 128 MB of global buffers, 20 visitors playing at once needed 780 MiB.

## The as-of date

The contest dataset is a snapshot of Friday 11 December 2026. Every "today" in the application comes from one setting,
`AS_OF_DATE` (default `2026-12-11`, or `today`; `PUT /hguard/api/v1/as-of` changes it while running), so the numbers
do not drift. The replay night is the night after the first Sunday on or after it: Sunday 13 to Monday 14 December.
Only live mode looks at the real clock.

## The model, in plain words

- **Damp window**: 6 or more hours in a row with outdoor relative humidity at or above 85 %. The outlook is **High**
  when a damp window is under way or starts within 3 hours (this opens the issue), **Watch** when damp hours are forecast
  in the next 24 hours, **Normal** otherwise.
- **One record per damp window.** The issue KPI watches the custom object `HumidityWindow`, not the site, because SCO
  raises an issue only once per record. The issue closes when its window is Passed or Dropped. A window that was
  announced stays announced when a newer forecast moves its start later.
- **Indoor humidity** in a zone is not measured. It is modelled from the outdoor humidity and the dock door activity,
  as an illustration, not building physics: *zone RH = baseline + draft factor × share of the hour the dock doors
  stand open × (outdoor RH − baseline)*, plus a small fixed variation of at most 0.8 points. It ignores temperature
  and condensation. It only says that staging lanes near the dock doors follow the outdoor air when the doors are
  open, racks further back barely move, and the climate room stays near its set point.
- **Lots at risk**: a lot whose zone is modelled to reach the product's critical humidity during the damp window. The
  critical values (60 % for baked cookies, 70–80 % for candy, chocolate and nuts) are illustrative choices for the
  demo, written in `data/own/product_humidity.csv`.
- **Expiry of a lot at risk**: counted on the date of the damp window by the application's expiry rule (expired with 0
  days left or fewer, too soon to ship with 1 to 21 days left: this application's reading of the contest's 3-week rule).
- **Deliveries due to arrive in the damp window**: SCO supply shipments to the DC, not yet arrived, whose estimated
  arrival falls in the rest of the window. The contest's dataset gives every shipment the time 09:00:00 without a time
  zone. SCO's Data API returns it as UTC, so the application reads it as UTC, and the page shows it in US Eastern time:
  04:00. Read as local time, no delivery would be at risk; every line carries that answer too (`atRiskIfLocal`). A
  delivery line is at risk when the goods-in lane (zone D2) is modelled to reach the product's limit in the hour it is
  due to arrive. A delivery is late when its estimated arrival is after its committed time of arrival.
- **The plan for the climate room**: its free positions (capacity minus lots stored) go first to goods that can still
  ship, then to the earliest risk, the more sensitive product, the more units; each lot and each delivery line takes
  one position; expired lots get none.
- **The places.** The climate room is the driest zone. Another zone would do when it is modelled to stay below the limits of
  everything at risk and has a position for each item; of several, the one where most lots of the same products stand.
- **The recommendation.** The climate room is recommended in two cases: when it takes everything at risk and still has a
  position for each delivery line of the same hours that is not at risk but is kept there anyway (more than half of the
  product's lots stand there); or when no other zone stays at least 5 points below the lowest limit, because the indoor
  humidity is modelled, not measured. Otherwise the other zone is recommended. On the replayed night that is racks A; a
  week later, when no truck arrives in the damp hours, it is the climate room (the tests check both).
- **The options** are the two places and to cover everything in place and open the dock doors less; the recommended one is
  always option A. Without another zone, the third option is to do nothing. Each option says what speaks against it.
- **The doors as a measure**: the model's rule read backwards. Of the hours in which a zone with goods at risk reaches their
  limit, the most whole minutes an hour the doors may stand open so that it does not, with the model's largest variation
  (0.8 points) to spare. It is a measure, not a promise: the trucks of these hours want the doors.
- **What speaks against moving at all**: deliveries at risk whose committed time is after the damp window (they could arrive
  later, be on time, and need no place), and lots that can no longer ship. Against moving lots back: the next hour within
  the forecast (48 hours) in which their old zone is modelled to reach the limit again, and whether SCO will open an issue
  for it (only for 6 damp hours in a row).
- **What is at stake**: units times the average purchase price of the product in SCO's purchase order lines.
- **Severity** 3 when a High-sensitivity lot or delivery line is at risk, 2 for Medium only, 1 for none. **Urgency** 3
  when the first risk (a zone reaching a lot's limit, or a delivery at risk arriving) is within 2 hours, 2 within 8
  hours, 1 later.

## REST API

Base URL `http://localhost:52773/hguard/api/v1`, Basic authentication, JSON in and out. With the setting
[`VISITORS`](#several-visitors-at-once), the header `X-Humidity-Guard-Visitor` (16 to 64 letters and digits) says whose
warehouse is meant; its first request makes the copy. Without the header, it is the original.

| Method and path | What it does |
|---|---|
| `GET /humidity` | clock and mode, outlook (with the URL the weather came from), current damp window, lots and deliveries at risk and what they cost, the options with what speaks for and against each, the doors as a measure, zones, lots moved for damp air (with the next hour in which their old zone passes the limit again), the SCO issue with its analysis and workflow task, recent issues, KPI values |
| `GET /humidity/series` | hourly readings outdoors and per zone (`from`, `to` optional, UTC) |
| `POST /humidity/replay` | `{"hours":1}`, `{"to":"2026-12-14T11:00:00Z"}` or `{"reset":true}`; moves the replay clock and polls |
| `PUT /humidity/mode` | `{"mode":"replay"}`, `"fixture"` or `"live"` |
| `POST /humidity/poll` | polls now, through the production |
| `POST /humidity/issues/{uid}/decision` | `{"option":"A","comment":"..."}`: the shift lead's answer, passed to SCO's `completeissueworkflow` |
| `POST /humidity/lots/{uid}/zone` | `{"zone":"D1","reason":"..."}`: moves a lot through SCO's Data API, recorded in the field history |
| `GET /audit/changes` | the field history, newest first (`object`, `uid`, `field`, `issue`, `limit` optional) |
| `GET /audit/fields`, `PUT /audit/fields` | the watched fields; `{"object":"Product","field":"shelfLife","enabled":true}` adds or switches one |
| `POST /audit/scan` | looks for changes made outside Humidity Guard now |
| `GET /feed` | the weather feed's health: recent polls, the streak without the first source, the feed issues in SCO, calls and errors per host, the production's errors per error pattern (`hours` optional, 1 to 720, default 24) |
| `POST /feed/drill`, `POST /feed/drill/end` | `{"polls":3}`: fault drill on the weather mock (replay and fixture modes); end it |
| `GET /health`, `GET /as-of`, `PUT /as-of`, `GET /dataset` | the application's state (including whether the module is registered with IPM, and how many visitors have a warehouse of their own), the as-of date, the dataset with its source commit and SHA-256 check |
| `GET /inventory/expiry`, `GET /python` | lots and units by expiry status (`asOf` optional); Embedded Python facts |

```bash
curl -u superuser:SYS http://localhost:52773/hguard/api/v1/humidity
curl -u superuser:SYS "http://localhost:52773/hguard/api/v1/audit/changes?object=ProductInventory&field=storageZone&limit=10"
```

## Community Idea: field-level audit trail (DPI-I-978)

[DPI-I-978 "Audit Trail History at the Field Level"](https://ideas.intersystems.com/ideas/DPI-I-978), marked Community Opportunity, asks for a user interface to audit chosen fields: who updated a field over time and what changed, without SQL.

- **Chosen fields:** a watch list. Any stored field of an SCO object can be added on the page or through the REST API.
- **Who, when, what and why:** every change Humidity Guard makes is recorded with the user, old and new value, the reason, the SCO issue and the option.
- **Changes made elsewhere** (SCO's Data API, SQL) are found within a minute. They have no user: by default IRIS keeps none.
- **Where:** *Field history* on the page, `GET /hguard/api/v1/audit/changes`, and the details below.

## Field history

How the answer to DPI-I-978 works.

- **Chosen fields.** A watch list (`HGuard.Audit.Watch`) of fields of SCO data model objects. It starts with a lot's
  zone and quantity, the receiving zone of a delivery line, and a product's humidity limits; any stored field of an
  SC.Data object can be added or switched off on the page (*Watched fields*) or with `PUT /hguard/api/v1/audit/fields`.
- **Who, when, what and why.** Every change Humidity Guard makes goes through `HGuard.Audit.Trail`: it reads the old
  value, writes the new one (through SCO's Data API; with SQL for the values written at setup and by the replay's
  reset), reads it back and records the record, the field, old and new value, the time, the IRIS user, the channel
  (page, workflow decision, workflow inbox, replay reset, setup) and the reason, with the SCO issue and the option it
  carries out.
- **Changes made elsewhere.** A production service (*HGuard Field Audit*) compares the watched fields with their last
  known values every minute and records what changed outside Humidity Guard, through SCO's Data API, SQL or another
  application.
- **Not covered.** By default IRIS keeps no user for a change made outside Humidity Guard, and SCO's tables cannot
  take triggers without changing SCO's classes, so such an entry has no user and the time it was noticed, within a
  minute. The history starts when the module is installed.

## Weather feed health

Every damp-air alert depends on the weather that reaches it, so the application watches its own feed. The page shows it
under *Weather: source, rule and feed health*.

- **Polls.** The weather router records every poll (`HGuard.Feed.Poll`): whether the mode's first source answered, which
  source was used, and what went wrong.
- **Errors.** `HGuard.Feed.Health.Stats` reads the errors of the namespace's production from its event log, SCO's hosts
  included, and sums them up per host and error pattern: the message with placeholders for its varying details (URL
  queries, quoted values, uids, numbers), keeping error codes and HTTP status codes (`python/hguard_feed.py`). Next to
  it: the calls and the error answers of each Humidity Guard host, from the message headers.
- **An SCO issue.** After three polls in a row without the first source, an SCO issue is opened (*Weather feed failing
  ... Humidity alerts may be stale*); the next poll that gets its data closes it.
- **A fault drill.** The weather mock can fail on purpose: *Fault drill* on the page, or

```bash
curl -u superuser:SYS -X POST -H "Content-Type: application/json" -d '{"polls":3}' http://localhost:52773/hguard/api/v1/feed/drill
curl -u superuser:SYS -X POST -H "Content-Type: application/json" -d '{}' http://localhost:52773/hguard/api/v1/feed/drill/end
```

A drill takes about half a minute: the operation retries each failed call for 10 seconds before it gives up.

## Adapting it to another warehouse

Change the source: the site is `HGuard.Setup` `SITE`, the zones (draft factor, baseline, capacity, climate room, goods-in
lane) are `data/own/zones.csv`, the products' sensitivity and limits are `data/own/product_humidity.csv`, the thresholds
(85 %, 6 hours, 3 hours ahead) are at the top of `python/hguard_weather.py`, and the weather mock needs recordings for the
new place (or use live mode).

## Reusable parts

Separate classes and files that you can take into your own SCO code:

| Part | Where |
|---|---|
| Weather operations for Open-Meteo and the US National Weather Service, with a fallback between them | [`HGuard.Weather.*`](../src/HGuard/Weather) |
| A weather mock that answers at the real services' paths, refuses what it has not recorded, and can fail on purpose | [`docker/weather-mock`](../docker/weather-mock/server.py) |
| SCO's data model extended by code: two custom objects, four custom attributes | [`HGuard.SCO.Model`](../src/HGuard/SCO/Model.cls) |
| An issue KPI on a custom object, checked before it is deployed for what breaks KPIs in SCO 1.7.3 | [`HGuard.KPI.Deploy`](../src/HGuard/KPI/Deploy.cls), [`kpi/`](../kpi) |
| Issue analysis with a human step, and the decision carried out through SCO's APIs | [`HGuard.BP.HumidityAnalysis`](../src/HGuard/BP/HumidityAnalysis.cls), [`HGuard.SCO.Workflow`](../src/HGuard/SCO/Workflow.cls) |
| The damp-air rules in plain Python, testable without IRIS | [`python/`](../python) |
| The field history of any SCO object | [`HGuard.Audit.*`](../src/HGuard/Audit) |
| Weather feed health: polls, error patterns, an SCO issue while the feed fails | [`HGuard.Feed.*`](../src/HGuard/Feed) |

## The contest's five criteria, and where to look

| Criterion | Where |
|---|---|
| Complexity | [`HumidityAnalysis`](../src/HGuard/BP/HumidityAnalysis.cls): a business process inside SCO's own issue analysis, with a workflow task for a person; [`SCO.Production`](../src/HGuard/SCO/Production.cls): our hosts added to SCO's running production |
| Clarity of instructions | [Install](../README.md#install): three commands; [CI](https://github.com/anu-rich/sco-humidity-guard/actions) runs exactly these on a clean machine with every push to `main` |
| Developer experience | [Reusable parts](#reusable-parts): weather operations, weather mock, field-level audit trail (community idea DPI-I-978); `zpm "install sco-humidity-guard"` |
| Applicability | [Sam's three problems](TOUR.md#sams-three-problems); tests that watch SCO open, analyse and close real issues ([`test_humidity.py`](../tests/py/test_humidity.py)) |
| Usability | the [demo](https://humidity-guard.developer.iris-cloud.app/): one decision, three buttons |

## Project layout

```
docker-compose.yml     the three services, settings and healthchecks
Dockerfile             SCO image + this application, installed at build time
docker/                build step, start hook, Web Gateway image and configuration
docker/weather-mock/   the weather mock: server.py and the recorded answers it serves (recordings/)
module.xml             IPM module
src/HGuard/            ObjectScript classes (UDL): API, Humidity, Weather, Audit, Feed, BP, SCO, Visitor, Data, Zone, Cube, ...
src-runtime/HGuard/    classes compiled at container start, after SCO has created the custom objects
python/                Embedded Python: weather, indoor model, plan, feed error patterns, dataset generator, dataset mapping
kpi/                   SCO Business KPI definitions (JSON), deployed through SCO's Analytics API
dfi/                   IRIS BI pivots and dashboard
web/                   the page served by IRIS
data/contest/          the contest dataset's manifest (source, commit, SHA-256) and its downloader for the tests
data/own/              the application's own dataset and what the generator writes (see its README)
tests/HGuard/Test/     ObjectScript unit tests
tests/py/              Python tests and the oracles
docs/                  the long tour, install and tests, build notes, this file; the pictures and the logo
.github/               CI: follows the README on a clean runner; IPM package checks; manual picture, video and live-mode runs
```

## Data sources and licences in full

- The contest dataset: downloaded at setup from
  [isc-chlangle/sc-developer-contest-setup](https://github.com/isc-chlangle/sc-developer-contest-setup), commit
  `90f15b9`, unchanged (SHA-256 checked), MIT licence, Copyright (c) 2026 InterSystems Corporation (the licence file is
  downloaded with the data). The dataset is not stored in this repository (`data/contest/README.md`), apart from four
  columns of its `productInventory.csv` in `data/own/lot_zones.csv` (below).
- `docker/weather-mock/recordings/`: weather data by [Open-Meteo.com](https://open-meteo.com/), licence
  [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), and from the US National Weather Service
  (api.weather.gov), a US government work in the public domain. What was changed: the answers were recorded on
  2026-12-01 (the NWS point answer on 2026-12-07); the NWS gridpoint answer is trimmed to its humidity, temperature and
  dew point layers; the replay plays the archived hourly values of 4–5 Dec 2016 unchanged but on other dates (moved by
  whole weeks to the as-of weekend), and only the hours around the clock are stored. The archived values come from
  Open-Meteo's historical weather API, which is based on reanalysis data of the Copernicus Climate Change Service (C3S)
  at ECMWF: contains modified Copernicus Climate Change Service information 2026; neither the European Commission nor
  ECMWF is responsible for any use that may be made of the Copernicus information or data it contains. The page and the
  IRIS BI dashboard show the Open-Meteo credit next to the data.
- `data/own/`: written and generated for this repository; see `data/own/README.md` for what is invented and how. One
  exception: `lot_zones.csv` repeats four columns of the contest dataset's `productInventory.csv` for each of its 120
  lots (`uid`, `productId`, `quantity`, `expirationDate`), next to the generated `storageZone` and `rule`; those columns
  are under the dataset's MIT licence, Copyright (c) 2026 InterSystems Corporation, copied unchanged as
  `data/own/LICENSE-contest-dataset`.
- `docker/webgateway/CSP.conf` and `CSP.ini`: copies, unchanged, from
  [intersystems-community/sco-community-setup-example](https://github.com/intersystems-community/sco-community-setup-example),
  commit `6e01194`, MIT licence, Copyright (c) 2026 InterSystems Developer Community (`docker/webgateway/LICENSE`); the
  compose layout follows the same example. The Web Gateway image build strips Windows line endings from them, in case a
  checkout added any.
- `python/hguard_dataset.py` and the schema queries and `LOAD DATA` statement in `src/HGuard/Data/Loader.cls`: adapted from
  [intersystems-community/sco-workbench](https://github.com/intersystems-community/sco-workbench), commit `552b3cc`, files
  `backend/src/util/sc-data-mapping.ts` and `backend/src/iris/sc-data-load-ops.ts`, MIT licence, Copyright (c) 2026
  InterSystems Corporation (`python/LICENSE-sco-workbench`); the header of each file lists the adapted parts.
- `HGuard.SCO.Task` finds out whether SCO's task is running by its job number in `%SYS.Task` and then `^$JOB`. The same repository does it
  that way too (`backend/src/process/system-classes-ai.ts`); the code here was written for this entry.
- Images: `containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3` and
  `containers.intersystems.com/intersystems/webgateway:2026.1`, pulled from the InterSystems Container Registry, and
  `python:3.13-alpine` from Docker Hub for the weather mock, pulled when you build; nothing from the SCO image is
  redistributed in this repository.
- IPM 0.10.10 is downloaded from the community registry (pm.community.intersystems.com) during the build.
- The pictures in `docs/` are drawn with the Inter typeface (SIL Open Font License 1.1) that the CI runner installs; the
  font is not part of this repository.
- Everything else in this repository was written for it.

## How the application uses SCO

Through SCO's REST APIs (Data, Analytics and Data Model APIs); through its data model tables (`SC_Data.*`, read with SQL,
and the custom objects and attributes it creates written as objects or with SQL; with the setting `VISITORS` also copies of
the location, its lots and the deliveries due in the replayed night); by running `SC.Core.Tasks.BuildCubes`
once at install and `SC.Tasks.MasterTask` in two unit tests, and by asking IRIS's task manager to run SCO's scheduled
task `SC_MasterTask` at once when a damp window has changed; by adding `SC.Core.BP.Service.SingleIssueBS` and
`EnsLib.Workflow.Operation`, with its own hosts, to SCO's running production by code, and setting the timer of SCO's service
*Queue Issue Analysis* to 2 seconds (SCO's production class is not changed); and in its issue analysis BPL through SCO's issue-analysis context (`SC.Core.BP.IssueContext`,
`SC.Core.BP.Message.IssueAnalysisRequest`, `SC.Core.Data.Internal.IssueAnalysis`) and
`SC.Core.Util.IssueUtil.WorkflowActionStatus`.
