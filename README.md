# Humidity Guard

Damp-air protection for a warehouse, built on InterSystems Supply Chain Orchestrator (SCO): a
humidity forecast becomes an SCO issue, SCO's issue analysis finds the lots at risk, the shift lead
decides in an Interoperability Workflow task, and the issue closes itself when the damp air passes.

## TL;DR

- SCO's full issue life cycle for damp air at the CrunchCo Distribution Center: create, analyse, human step, close.
- A forecast of 6+ hours at or above 85 % relative humidity opens one SCO issue per damp window; a BPL analysis names the lots at risk and asks the shift lead to move them.
- The shift lead answers through SCO's workflow API; the lots move to the climate room through SCO's Data API, and SCO closes the issue. Unanswered issues close by themselves when the forecast drops.
- Works offline: it replays a real humid, rainy night at the DC (Open-Meteo archive, 4–5 Dec 2016, about 5.5 mm of rain) and has a recorded forecast; live mode uses Open-Meteo with the US National Weather Service as second source.
- One command starts SCO Community Edition with everything installed; open http://localhost:52773/hguard/ and log in as `superuser` / `SYS`.

## Contents

- [Requirements](#requirements)
- [Install](#install)
- [Open](#open)
- [Sam's Monday in 5 minutes](#sams-monday-in-5-minutes)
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
- Internet access for the first build (the images and the InterSystems Package Manager are downloaded).
  The application itself runs offline unless you switch to live mode.
- Linux (x86-64 or ARM64), macOS (Intel or Apple silicon), or Windows 10/11 with Docker Desktop.
- Python 3.9 or later, only to run the tests.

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

1. **Image build.** IRIS starts once inside the SCO image: the predefined accounts' passwords are
   un-expired (SCO Community Edition ships them expired), IPM is installed and the module is loaded
   with `zpm "load"`, which compiles the code, loads the contest dataset and the warehouse zones,
   builds the cubes, creates the shift lead's workflow role and the TLS client for the weather services.
   SCO's own cubes are built right after `zpm "load"` returns, outside its transaction.
2. **Container start.** Once SCO's REST API answers, a start hook extends SCO's data model through
   SCO's Data Model API (custom objects `HumidityReading` and `HumidityWindow`, custom attributes on
   `Product` and `ProductInventory`), compiles the classes that use them, adds the Humidity Guard hosts
   to the SCO production, runs the first humidity poll, and deploys the Business KPIs and the IRIS BI
   dashboard. The container reports healthy when this has finished.

To stop: `docker compose down`; the next `docker compose up -d --wait` starts fresh. To keep the state
between runs, use `docker compose stop` and `docker compose start`.

## Open

<!-- ci:urls -->
| What | URL |
|---|---|
| Humidity Guard page | http://localhost:52773/hguard/ |
| The page's data (REST API) | http://localhost:52773/hguard/api/v1/humidity |
| Damp windows (SCO Data API, custom object) | http://localhost:52773/api/SC/scdata/v1/humiditywindows |
| Humidity readings (SCO Data API, custom object) | http://localhost:52773/api/SC/scdata/v1/humidityreadings?pageSize=50 |
| Damp hours in the next 24 hours (SCO Business KPI) | http://localhost:52773/api/SC/scbi/v1/kpi/values/HGuardDampHoursAhead |
| IRIS BI dashboard | http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Humidity%20Guard/Humidity.dashboard |
| Workflow inbox (the shift lead's task) | http://localhost:52773/csp/sc/EnsPortal.WFWorklist.zen |
| SCO production with the Humidity Guard hosts | http://localhost:52773/csp/sc/EnsPortal.ProductionConfig.zen |
| Management Portal | http://localhost:52773/csp/sys/%25CSP.Portal.Home.zen?$NAMESPACE=SC |
<!-- /ci:urls -->

Log in as `superuser` with password `SYS`, the Community Edition's default. In the demo this one
login also plays the night shift lead.

## Sam's Monday in 5 minutes

Sam runs the CrunchCo Distribution Center in Harrisburg, Pennsylvania. The dataset is a snapshot of
Friday 11 December 2026; the replay plays a real humid, rainy night (about 5.5 mm of rain) on the night
of Sunday 13 to Monday 14 December.

1. **Sunday 22:00.** Open http://localhost:52773/hguard/. The clock stands at *Sun 13 Dec 22:00 (EST)*.
   Outlook **High**: *10 h at or above 85 % from Mon 14 Dec 01:00 to 11:00 (peak 100 %)*. These are
   the real hourly values at the DC's location on 4–5 December 2016, from the Open-Meteo archive.
2. **The issue opens by itself.** Within about a minute SCO's per-minute task opens an issue for the
   damp window (KPI `HGuardDampWindowAhead`), and SCO's issue analysis runs the BPL
   `HGuard.BP.HumidityAnalysis`. The issue card fills in: severity 3, urgency 2; *zone D1 is modelled
   to reach 66 % with the dock doors open, from Mon 04:00* (the outbound wave); *3 lots at risk:
   Butter Sugar Cookies (2,960 units), Gingerbread House Kit (210), Gingerbread Cookies (93), limit
   60 %*. Option A, *move 3 lots to zone C*, is recommended (the climate room has 6 free positions);
   B is *cover the pallets in place*, C *no action*. The night shift lead's workflow task is waiting;
   it is also in the Management Portal's Workflow inbox.
3. **The shift lead decides.** Click *Shift lead: choose A*. The page passes the answer to SCO's
   `completeissueworkflow` API; the BPL moves the three lots to zone C through SCO's Data API and tells
   SCO the action succeeded; SCO closes the issue with the shift lead's note. The table of lots at
   risk is now empty.
4. **Monday 06:00, Sam arrives.** Click *Mon 06:00*. Still damp outside (High until 11:00), nothing at
   risk, and still one issue for one damp window.
5. **Monday 11:00.** Click *Mon 11:00*: the damp air has passed (78 % and falling). Nothing is open.
6. **The other ending.** Click *Start again* (the lots go back to D1, the clock to Sunday 22:00) and
   wait for the new issue, but do not answer it. Click *Mon 11:00*: within a minute SCO closes the
   issue by itself, resolution `noLongerValid`.

The IRIS BI dashboard shows the same night as charts and tables, and the SCO Data API links show the
damp windows, readings and issues as SCO stores them.

Sunday 22:00, the issue in the workflow step (left), and after the shift lead chose A (right):

| Issue open, waiting for the shift lead | After the decision |
|---|---|
| ![Humidity Guard page at Sunday 22:00: outlook High, the SCO issue with severity, urgency, why, impact and the three options](docs/page-issue-open.png) | ![Humidity Guard page after option A: the issue is closed with resolution bpl and the three lots are in zone C](docs/page-after-decision.png) |

| IRIS BI dashboard | Workflow worklist | SCO production with the Humidity Guard hosts |
|---|---|---|
| ![IRIS BI dashboard: relative humidity by hour outdoors and per zone, zones in the next 24 hours, damp windows, outdoor hours by band](docs/iris-bi-dashboard.png) | ![Management Portal worklist with the shift lead's task](docs/workflow-worklist.png) | ![Production configuration: SCO's hosts and the Humidity Guard services, processes and operations, all running](docs/sco-production.png) |

The screenshots are taken on a clean runner by `.github/workflows/screenshots.yml`.

## What is technically interesting

- **SCO's whole issue life cycle, with no shortcut around SCO.** The issue is raised by SCO's own
  per-minute task from a Business KPI (`issueKpi: true`), analysed by SCO's issue analysis (the KPI's
  `analysisService` names our BPL), handed to an Interoperability Workflow task with
  `saveWorkflowAnalysisToIssue()`, answered through SCO's `completeissueworkflow` API, and closed by
  SCO either after `WorkflowActionStatus` (the action succeeded) or by itself as `noLongerValid`.
- **One issue per damp window.** The KPI watches a custom object, `HumidityWindow`, one record per
  damp window, rather than the site: SCO raises an issue only once per record, so every damp window
  gets its own record and its own issue, and the issue closes when its window is Passed or Dropped.
- **SCO's data model extended through SCO's API.** Two custom objects and three custom attributes are
  created with `/scmodel/v1/objects` and `/scmodel/v1/attributes`; SCO generates the classes and the
  Data API paths. Because there is no web server while the image is built, this runs when the
  container starts, and the classes that use the new objects (a DTL and two cubes, `src-runtime/`) are
  compiled right after.
- **Interoperability, added by code to SCO's running production** (SCO's production class is not
  modified): a timer service, an adapterless service for on-demand polls, a router process, HTTP
  operations for Open-Meteo and the NWS, a DTL into the custom object, the BPL, the workflow operation,
  and SCO's `SingleIssueBS`, which the Community Edition production lacks.
- **Two weather sources and two fallbacks.** Open-Meteo first; the NWS gridpoint forecast when
  Open-Meteo does not answer; the recorded forecast when neither does, with a note on the page saying
  which one was used.
- **Numbers that do not drift.** The replay and the fixture fix the clock; the replay night follows the
  as-of date (`AS_OF_DATE`) shared with the rest of the application.
- **Tests that wait for SCO, not for mocks.** CI installs from this README on a clean runner and
  watches SCO open, analyse and close real issues; expected values come from an independent oracle over
  the raw files.

## Modes

| `HUMIDITY_MODE` | Weather | Clock |
|---|---|---|
| `replay` (default) | the recorded humid, rainy night of 4–5 Dec 2016 at the DC (Open-Meteo archive, about 5.5 mm of rain), played on the night after the first Sunday on or after the as-of date | a replay clock you move with the page's buttons or `POST /hguard/api/v1/humidity/replay` |
| `fixture` | the Open-Meteo and NWS forecasts recorded on 2026-12-01 at 10:00 UTC | fixed at the recording hour |
| `live` | Open-Meteo now, the NWS as second source; the recorded forecast if both fail | the real time |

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
- **Severity** 3 when a High-sensitivity lot is at risk, 2 for Medium only, 1 for none. **Urgency** 3
  when a zone reaches a lot's limit within 2 hours, 2 within 8 hours, 1 later.

## REST API

Base URL `http://localhost:52773/hguard/api/v1`, Basic authentication, JSON in and out.

| Method and path | What it does |
|---|---|
| `GET /humidity` | clock and mode, outlook, current damp window, lots at risk, zones, the SCO issue with its analysis and workflow task, recent issues, KPI values |
| `GET /humidity/series` | hourly readings outdoors and per zone (`from`, `to` optional, UTC) |
| `POST /humidity/replay` | `{"hours":1}`, `{"to":"2026-12-14T11:00:00Z"}` or `{"reset":true}`; moves the replay clock and polls |
| `PUT /humidity/mode` | `{"mode":"replay"}`, `"fixture"` or `"live"` |
| `POST /humidity/poll` | polls now, through the production |
| `POST /humidity/issues/{uid}/decision` | `{"option":"A","comment":"..."}`: the shift lead's answer, passed to SCO's `completeissueworkflow` |
| `GET /health`, `GET /as-of`, `PUT /as-of`, `GET /dataset` | the application's state (including whether the module is registered with IPM), the as-of date, the dataset |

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
  workflow role, the DTL, the cubes, the Embedded Python rules on the recorded night, the dataset, and
  one run of SCO's per-minute task chain (`SC.Tasks.MasterTask`), which must finish without an error
  (one broken issue KPI stops that chain for every KPI).
- The second command runs the Python tests in `tests/py/`. `test_humidity.py` follows the whole life
  cycle on the running application and waits for SCO's own scheduler (a few minutes); `test_owndata.py`
  checks the generated dataset and the humidity rules without IRIS; expected values come from
  `oracle_humidity.py` and `oracle.py`, which read the raw files on their own. Use `BASE_URL`,
  `IRIS_USER` and `IRIS_PASSWORD` to point them elsewhere.

## Bonus table

The technology bonuses this entry claims, with the names and points of the contest's
[technology bonus post](https://community.intersystems.com/post/technology-bonuses-intersystems-programming-contest-holiday-rush-supply-chain).

| Bonus | Points | Where to see it |
|---|---:|---|
| Docker Container Usage | 2 | `docker-compose.yml`, `Dockerfile`, `docker/`; the commands are in [Install](#install), and [Sam's Monday in 5 minutes](#sams-monday-in-5-minutes) walks through a warehouse task |
| Embedded Python | 3 | `python/hguard_weather.py` (Open-Meteo and NWS parsing, outlook rule), `python/hguard_indoor.py` (indoor model, lots at risk) and the replay helpers in `python/hguard_owndata.py`, called from IRIS by `HGuard.Humidity.Py`; `python/hguard_dataset.py` (contest dataset mapping) |
| Build Your Own Dataset | 3 | `data/own/`: the warehouse zones, the products' humidity sensitivity and the lot positions, loaded into SCO at install (`HGuard.Zone.Zone`, `HGuard.SCO.Model`); the generator also writes the dock door activity and the indoor humidity modelled (not measured) for the replayed night, which the tests check; see its README |

Total: 8 points.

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
     HGuard Weather Poll       --+--> HGuard Weather Router --> HGuard Open-Meteo  (HTTP; fixture / archive offline)
                                      (process)            --> HGuard NWS        (HTTP; fixture offline)
                                          |
                                          +-- DTL HGuard.Weather.PointToReading --> SC.Data.HumidityReading (custom object)
                                          +-- outlook rule (Python) ------------> SC.Data.HumidityWindow  (custom object)
                                          +-- rebuild cubes HGuardHumidity, HGuardDampWindows
   SCO per-minute task SC.Tasks.MasterTask
     KPI HGuardDampWindowAhead (issue KPI on HGuardDampWindows) --> opens / closes SC.Data.Issue
     analysisService --> Queue/Run Issue Analysis --> HGuard Humidity Analysis (BPL)
                                                        +-- lots at risk, severity, urgency, options
                                                        +-- HGuard Shift Lead (EnsLib.Workflow.Operation) --> task
   /api/SC/scbi/v1/completeissueworkflow  <-- the page (shift lead's answer)
   BPL: option A --> PATCH /api/SC/scdata/v1/productinventories/{uid} storageZone=C --> WorkflowActionStatus --> issue closed
   IRIS BI dashboard Humidity Guard/Humidity (dfi/)
```

## Project layout

```
docker-compose.yml     the two services, settings and healthchecks
Dockerfile             SCO image + this application, installed at build time
docker/                build step, start hook, Web Gateway image and configuration
module.xml             IPM module
src/HGuard/            ObjectScript classes (UDL): API, Humidity, Weather, BP, SCO, Zone, Cube, ...
src-runtime/HGuard/    classes compiled at container start, after SCO has created the custom objects
python/                Embedded Python: weather, indoor model, dataset generator, contest dataset mapping
kpi/                   SCO Business KPI definitions (JSON), deployed through SCO's Analytics API
dfi/                   IRIS BI pivots and dashboard
web/                   the page served by IRIS
data/contest/          the contest dataset (see its README)
data/own/              the application's own dataset and what the generator writes (see its README)
data/weather/          recorded weather answers for the fixture and replay modes (see its README)
tests/HGuard/Test/     ObjectScript unit tests
tests/py/              Python tests and the oracles
docs/                  screenshots
.github/               CI: follows this README on a clean runner; manual screenshot and live-check runs
```

## Data sources and licences

- `data/contest/`: the contest dataset from
  [isc-chlangle/sc-developer-contest-setup](https://github.com/isc-chlangle/sc-developer-contest-setup),
  commit `90f15b9`, unchanged, MIT licence, Copyright (c) 2026 InterSystems Corporation
  (`data/contest/LICENSE`).
- `data/weather/`: weather data by [Open-Meteo.com](https://open-meteo.com/), licence
  [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), and from the US National Weather Service
  (api.weather.gov), a US government work in the public domain. What was changed: the answers were
  recorded on 2026-12-01; the NWS answer is trimmed to its humidity, temperature and dew point layers;
  the replay plays the archived hourly values of 4–5 Dec 2016 unchanged but on other dates (moved by
  whole weeks to the as-of weekend), and only the hours around the clock are stored. The archived values
  come from Open-Meteo's historical weather API, which is based on reanalysis data of the Copernicus
  Climate Change Service (C3S) at ECMWF: contains modified Copernicus Climate Change Service information
  2026; neither the European Commission nor ECMWF is responsible for any use that may be made of the
  Copernicus information or data it contains. The page and the IRIS BI dashboard show the Open-Meteo
  credit next to the data.
- `data/own/`: written and generated for this repository; see `data/own/README.md` for what is
  invented and how.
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
  Registry when you build; nothing from the SCO image is redistributed in this repository.
- IPM 0.10.10 is downloaded from the community registry (pm.community.intersystems.com) during the build.
- Everything else in this repository was written for it.

How the application uses SCO: through SCO's REST APIs (Data, Analytics and Data Model APIs); through
its data model tables (`SC_Data.*`, read with SQL, and the custom objects and attributes it creates
written as objects); by running `SC.Core.Tasks.BuildCubes` once at install and `SC.Tasks.MasterTask`
once in a unit test; by adding `SC.Core.BP.Service.SingleIssueBS` and `EnsLib.Workflow.Operation`,
with its own hosts, to SCO's running production by code (SCO's production class is not changed); and
in its issue analysis BPL through SCO's issue-analysis context (`SC.Core.BP.IssueContext`,
`SC.Core.BP.Message.IssueAnalysisRequest`, `SC.Core.Data.Internal.IssueAnalysis`) and
`SC.Core.Util.IssueUtil.WorkflowActionStatus`.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `Bind for 0.0.0.0:52773 failed: port is already allocated` | Another IRIS or SCO container uses the port. Stop it, or choose other ports: `WEB_PORT=52780 SUPERSERVER_PORT=1980 docker compose up -d --wait`, then use port 52780 in the URLs. |
| `unknown flag: --wait` | Docker Compose is older than v2.1.1, the first release with `up --wait`. Update Docker, or run `docker compose up -d --build` and wait until `docker compose ps` shows `healthy`. |
| `--wait` ends with `container ... is unhealthy` | The start hook did not finish. Its log: `docker compose exec sco cat /tmp/hguard-after-start.log`. IRIS's log: `docker compose logs sco`. |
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

MIT, see [LICENSE](LICENSE). Third-party files keep their own licences: the contest dataset
(`data/contest/LICENSE`), the Web Gateway configuration (`docker/webgateway/LICENSE`), the code adapted
from sco-workbench (`python/LICENSE-sco-workbench`), and the recorded weather data (Open-Meteo, CC BY 4.0;
NWS, public domain).
