# Humidity Guard

Damp air is on its way to the cookies. InterSystems Supply Chain Orchestrator (SCO) opens the issue, works out which lots are at risk, asks the shift lead, moves the lots and closes the issue. Humidity Guard makes SCO do all of it.

[![CI](https://github.com/anu-rich/sco-humidity-guard/actions/workflows/ci.yml/badge.svg)](https://github.com/anu-rich/sco-humidity-guard/actions/workflows/ci.yml) ![IPM 1.2.0](https://img.shields.io/badge/IPM-1.2.0-blue) ![MIT](https://img.shields.io/badge/licence-MIT-green)

**[Online demo](https://humidity-guard.developer.iris-cloud.app/)** (no login) · [Video](https://youtu.be/EC4HQoL7azI) · [For judges](#for-judges-three-minutes) · [Install](#install) · [Bonus table](#bonus-table) · [How this was built](#how-this-was-built) · [Open Exchange](https://openexchange.intersystems.com/package/Humidity-Guard)

![Sunday 22:00: the warning, what is at risk, and the decision the shift lead has to take](docs/page-issue-open.png)

Lots, expiry dates and supplier deliveries come from the contest's dataset. It has no storage zones and no humidity data: the zones, the humidity limits and the indoor humidity are our own example data. The outdoor humidity comes from Open-Meteo's weather archive. The dataset gives every truck the same time, 09:00 without a time zone. SCO reads it as UTC, so here the trucks arrive at 04:00; read as local time, no delivery would be at risk, and the same rule would advise the climate room.

## TL;DR

- Sam usually finds out when the cookies are already soft. Here he finds a closed issue: what was at risk, who decided, what was moved.
- SCO itself runs the whole life of the issue: KPI, analysis, a person's decision, action, closing.
- The advice comes with its reasons: which place is better and why, what speaks against it, and the measure without any move.
- Expiry dates and supplier trucks count: what can no longer ship, what arrives in the damp hours, and what arrives late.
- The weather arrives over HTTP, live or as a recorded damp night, so that everybody sees the same story. Three commands install it.

## For judges: three minutes

1. Open the [demo](https://humidity-guard.developer.iris-cloud.app/). It is Sunday, 22:00: damp air from 01:00, three lots and two deliveries at risk. (All visitors share one story. If the page does not ask the shift lead, press **Start again**; SCO opens the issue within two minutes.)
2. Two places would protect the goods. The page recommends racks A, says why, and what speaks against it. Press **Shift lead: choose A**. In about ten seconds the lots are in racks A and SCO has closed the issue.
3. Press **Monday 06:00**: Sam arrives, it is still damp outside, and nothing is at risk.
4. Open **Field history** and click a lot: where it has been, when, who decided and why.
5. Press **Start again**, wait for the new issue (SCO checks once a minute), and do not answer it. Press **Monday 11:00**: SCO closes it by itself.

## Five criteria, and the proof for each

| Criterion | Where |
|---|---|
| Complexity | [`HumidityAnalysis`](src/HGuard/BP/HumidityAnalysis.cls): a business process inside SCO's own issue analysis, with a workflow task for a person; [`SCO.Production`](src/HGuard/SCO/Production.cls): our hosts added to SCO's running production |
| Clarity of instructions | [Install](#install): three commands; [CI](https://github.com/anu-rich/sco-humidity-guard/actions) runs exactly these on a clean machine with every push to `main` |
| Developer experience | [Reusable parts](#reusable-parts): weather operations, weather mock, field-level audit trail (community idea DPI-I-978); `zpm "install sco-humidity-guard"` |
| Applicability | [Sam's three problems](#sams-three-problems); tests that watch SCO open, analyse and close real issues ([`test_humidity.py`](tests/py/test_humidity.py)) |
| Usability | the [demo](https://humidity-guard.developer.iris-cloud.app/): one decision, three buttons |

## Sam's three problems

| Problem | What Sam gets here | SCO features |
|---|---|---|
| Damp air | a warning, the lots at risk, a decision, the move, a closed issue | Data Integration, custom objects, Business KPI, Issue Management with analysis and workflow, dashboard |
| Expiring stock | the expiry of every lot at risk; in the climate room, goods that can still ship come first | inventory data |
| Late suppliers | the trucks due to arrive in the damp hours, late ones marked | supply shipments |

More from this account: [Control Tower](https://github.com/anu-rich/holiday-rush-control-tower), Sam's whole morning on one page, and [FEFO Picker](https://github.com/anu-rich/sco-fefo-picker), expiring stock from the shelf to the dock. Each installs on its own; they use the same ports, so run one at a time.

## Install

You need Docker (Engine 24 or later, or Docker Desktop) with Compose v2.1.1 or later, about 4 GB of memory and 8 GB of disk, the free ports 52773, 1972 and 8773, and internet access for the first build. CI tests it on Linux.

<!-- ci:install -->
```bash
git clone https://github.com/anu-rich/sco-humidity-guard.git
cd sco-humidity-guard
docker compose up -d --build --wait
```
<!-- /ci:install -->

The last command returns when everything is ready: 2 to 3 minutes on a GitHub-hosted runner; on a slower line add the download of the 1.6 GB image. It starts SCO Community Edition with the contest dataset and this application, the Web Gateway, and a weather mock that serves recorded weather over HTTP ([step by step](docs/REFERENCE.md#what-happens-during-the-install)). `docker compose down` stops and removes it.

For the real weather, write `HUMIDITY_MODE=live` into a file `.env` in the same folder and run `docker compose up -d --wait` again. On 12 December 2026 it told the same story: damp air from Monday 14 December, 01:00, peak 97 % ([run 49004810598](https://github.com/anu-rich/sco-humidity-guard/actions/runs/49004810598)).

With IPM, in the `SC` namespace of an SCO instance without other data: `zpm "install sco-humidity-guard"`, then `do ##class(HGuard.Setup).AfterStart()` ([details](docs/REFERENCE.md#the-ipm-package)).

## Open

Log in as `superuser` with password `SYS`, the Community Edition's default. This one login also plays the night shift lead.

<!-- ci:urls -->
| What | URL |
|---|---|
| **Humidity Guard** | http://localhost:52773/hguard/ |
| The page's data and the field history (REST) | http://localhost:52773/hguard/api/v1/humidity <br> http://localhost:52773/hguard/api/v1/audit/changes |
| Damp windows and readings (SCO Data API, custom objects) | http://localhost:52773/api/SC/scdata/v1/humiditywindows <br> http://localhost:52773/api/SC/scdata/v1/humidityreadings?pageSize=50 |
| Damp hours ahead (SCO Business KPI) | http://localhost:52773/api/SC/scbi/v1/kpi/values/HGuardDampHoursAhead |
| IRIS BI dashboard | http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Humidity%20Guard/Humidity.dashboard |
| Workflow inbox (the shift lead's task) | http://localhost:52773/csp/sc/EnsPortal.WFWorklist.zen |
| SCO production with the Humidity Guard hosts | http://localhost:52773/csp/sc/EnsPortal.ProductionConfig.zen |
| Management Portal | http://localhost:52773/csp/sys/%25CSP.Portal.Home.zen?$NAMESPACE=SC |
| Weather mock, no login | http://localhost:8773/mock/health |
<!-- /ci:urls -->

## Sam's Monday in 5 minutes

Sam runs the CrunchCo Distribution Center in Harrisburg, Pennsylvania. The data is a snapshot of Friday 11 December 2026. The page replays a real damp night at that place (4–5 December 2016) on the night from Sunday 13 to Monday 14 December.

1. **Sunday 22:00, the warning.** Damp air from Monday 01:00 to 11:00, peak 100 %. Within about a minute SCO's own task opens the issue, and SCO's analysis runs our business process.
2. **What is at risk.** From 04:00, with the dock doors open, the dock staging lane D1 is modelled to reach 66 %; the limit for cookies is 60 %. Three of the six lots there are at risk: 2,960 Butter Sugar Cookies, 210 Gingerbread House Kits and 93 Gingerbread Cookies. Seven supplier deliveries are due to arrive at 04:00, three of them later than promised. Two would wait in damp air: 304 House Kits from Harvest Hollow Nut Co. and 130 Gingerbread Cookies from Golden Oven Bakery. All five cost USD 19,751.50 at purchase prices.
3. **The decision.** SCO asks the night shift lead, on the page and in the Management Portal's Workflow inbox. Choose A: our process moves the lots through SCO's Data API and SCO closes the issue.
   - **A, recommended: racks A.** Modelled at 50 %, well below the limit, 20 free places. And the climate room keeps its places for two lots of chocolate that arrive at the same hour.
   - **B: the climate room.** Drier (41 %), but only one place would be left for the chocolate, and three expired lots block places.
   - **C: no move.** With the dock doors open at most 26 instead of 39 minutes an hour, D1 stays at 59 % in our example model. But seven trucks want the doors.

   What speaks against moving at all: both deliveries are early (promised for 17 and 18 December) and need no place after the damp air, and the 93 Gingerbread Cookies can no longer ship to stores.
4. **Monday 06:00, Sam arrives.** Still damp outside, nothing at risk. *Field history* shows the five changes: what, from where to where, when, who and why.
5. **Monday 11:00.** The damp air has passed, but the page warns: on Tuesday from 04:00, D1 is modelled to pass the limit again, too briefly for an SCO issue. So only what is picked on Monday should go back. Press *Move back to D1*; its history gets a third entry.
6. **The other endings.** *Start again*, wait for the new issue and choose B: the same goods go to the climate room. Or do not answer and press *Monday 11:00*: SCO closes the issue by itself.
7. **A broken weather feed.** Under *Weather*, press *Fault drill*: three polls fail (about half a minute), the errors are summed up by pattern, and the feed gets its own SCO issue. *End the drill* closes it.

| After the decision | IRIS BI dashboard | Workflow inbox | SCO production with our hosts |
|---|---|---|---|
| ![The page after option A: nothing is at risk](docs/page-after-decision.png) | ![Humidity by hour, outdoors and per zone, and the damp windows](docs/iris-bi-dashboard.png) | ![The Management Portal's worklist with the shift lead's task](docs/workflow-worklist.png) | ![SCO's hosts and ours, all running](docs/sco-production.png) |

## Demo and video

The [online demo](https://humidity-guard.developer.iris-cloud.app/) runs on InterSystems Developer Cloud: one story shared by all visitors, which starts over by itself after 15 quiet minutes. The dashboard, the Workflow inbox and the production are shown there as pictures. The [video](https://youtu.be/EC4HQoL7azI) (3:54) was recorded automatically from the running application, with captions and no voice-over.

## Power BI report

[`powerbi/Humidity Guard.pbix`](powerbi/Humidity%20Guard.pbix) opens with a double click in the free Power BI Desktop (Windows). The data is inside; *Refresh* reads the demo or your own installation again. Click a zone and the page follows; the button at the top right opens its lots. [How to open it, and how it was checked](powerbi/README.md).

![Power BI: the night by hour and zone, what stands where, and the goods that were moved](powerbi/docs/1-the-night.png)

## Reusable parts

Separate classes and files that you can take into your own SCO code:

| Part | Where |
|---|---|
| Weather operations for Open-Meteo and the US National Weather Service, with a fallback between them | [`HGuard.Weather.*`](src/HGuard/Weather) |
| A weather mock that answers at the real services' paths, refuses what it has not recorded, and can fail on purpose | [`docker/weather-mock`](docker/weather-mock/server.py) |
| SCO's data model extended by code: two custom objects, four custom attributes | [`HGuard.SCO.Model`](src/HGuard/SCO/Model.cls) |
| An issue KPI on a custom object, checked before it is deployed for what breaks KPIs in SCO 1.7.3 | [`HGuard.KPI.Deploy`](src/HGuard/KPI/Deploy.cls), [`kpi/`](kpi) |
| Issue analysis with a human step, and the decision carried out through SCO's APIs | [`HGuard.BP.HumidityAnalysis`](src/HGuard/BP/HumidityAnalysis.cls), [`HGuard.SCO.Workflow`](src/HGuard/SCO/Workflow.cls) |
| The damp-air rules in plain Python, testable without IRIS | [`python/`](python) |
| The field history of any SCO object | [`HGuard.Audit.*`](src/HGuard/Audit) |
| Weather feed health: polls, error patterns, an SCO issue while the feed fails | [`HGuard.Feed.*`](src/HGuard/Feed) |

The rules, the REST API, the modes (replay, recorded forecast, live weather) and the architecture are in the [reference](docs/REFERENCE.md).

## Community Idea: field-level audit trail (DPI-I-978)

[DPI-I-978 "Audit Trail History at the Field Level"](https://ideas.intersystems.com/ideas/DPI-I-978), marked Community Opportunity, asks for a user interface to audit chosen fields: who updated a field over time and what changed, without SQL.

- **Chosen fields:** a watch list. Any stored field of an SCO object can be added on the page or through the REST API.
- **Who, when, what and why:** every change Humidity Guard makes is recorded with the user, old and new value, the reason, the SCO issue and the option.
- **Changes made elsewhere** (SCO's Data API, SQL) are found within a minute. They have no user: by default IRIS keeps none.
- **Where:** *Field history* on the page, `GET /hguard/api/v1/audit/changes`, and the [details](docs/REFERENCE.md#field-history).

## Run the tests

<!-- ci:test -->
```bash
docker compose exec -T sco iris session IRIS -U SC "##class(HGuard.Setup).RunTests()"
python3 -m unittest discover -s tests/py -v
```
<!-- /ci:test -->

The first command runs the ObjectScript unit tests; they also run SCO's per-minute task, which must end without an error. The second (Python 3.9 or later) follows real issues through SCO: answered with A, with B, and not at all. It takes a few minutes, waiting for SCO's own clock. The expected values come from [`oracle_humidity.py`](tests/py/oracle_humidity.py), which shares no code with the application.

## Bonus table

In the Bonus Table template the organizers posted in the comments to the [technology bonus post](https://community.intersystems.com/post/technology-bonuses-intersystems-programming-contest-holiday-rush-supply-chain): a + in *Added* marks a claimed bonus.

| Bonus Title | Proof | Added |
|---|---|:---:|
| Build Your Own Dataset | [`data/own/`](data/own/README.md): the warehouse zones (draft factors, capacities, climate room, goods-in lane), the products' sensitivity to humidity, and the position of every lot. The analysis uses all three | + |
| Business Intelligence Visualization | [`powerbi/`](powerbi/README.md): an interactive Power BI report on SCO's data, read through SCO's and this application's REST APIs; [`Humidity Guard.pbix`](powerbi/Humidity%20Guard.pbix) opens with a double click, the data is inside; see [Power BI report](#power-bi-report) | + |
| Embedded Python | [`python/`](python), run inside IRIS by `HGuard.Humidity.Py`, `HGuard.Feed.Health` and `HGuard.Data.Loader`: weather parsing and outlook, indoor model, lots and deliveries at risk, the plan for the climate room, error patterns, dataset mapping | + |
| Docker Container Usage | [`docker-compose.yml`](docker-compose.yml) (SCO, Web Gateway, weather mock), [`Dockerfile`](Dockerfile); the commands are in [Install](#install), and [Sam's Monday](#sams-monday-in-5-minutes) walks through a warehouse task | + |
| IPM Package Deployment | `zpm "install sco-humidity-guard"` from the community registry; installed from there into a fresh SCO container and checked ([run 49027273632](https://github.com/anu-rich/sco-humidity-guard/actions/runs/49027273632), version 1.2.0); see [the IPM package](docs/REFERENCE.md#the-ipm-package) | + |
| Online Demo | https://humidity-guard.developer.iris-cloud.app/ on InterSystems Developer Cloud, no login; see [Demo and video](#demo-and-video) | + |
| Implement an InterSystems Community Idea | [DPI-I-978](https://ideas.intersystems.com/ideas/DPI-I-978): `HGuard.Audit.*`, *Field history* on the page, `/hguard/api/v1/audit`; see [Community Idea](#community-idea-field-level-audit-trail-dpi-i-978) | + |
| Find a Bug in Supply Chain Orchestrator | reported from this account, with steps to reproduce: [sco-bug-reports#45](https://github.com/intersystems-community/sco-bug-reports/issues/45) and [sco-bug-reports#49](https://github.com/intersystems-community/sco-bug-reports/issues/49) | + |
| Complete the Survey | the contest's participant questionnaire, answered for this project on 2026-12-09 | + |
| First Article on Developer Community |  |  |
| Second Article on Developer Community |  |  |
| Video | [Sam's Monday morning on YouTube](https://youtu.be/EC4HQoL7azI), 3:54, recorded from the running application | + |

Total: 26 points (Build Your Own Dataset 3, Business Intelligence Visualization 3, Embedded Python 3, Docker Container Usage 2, IPM Package Deployment 2, Online Demo 2, Implement an InterSystems Community Idea 4, Find a Bug in Supply Chain Orchestrator 3, Complete the Survey 1, Video 3).

## What went wrong and how it was solved

- **SCO raises an issue only once per record.** A KPI on the warehouse would have warned of the first damp night and then stayed silent, so every damp window is its own record with its own issue. A window once announced stays announced when a newer forecast moves its start; else its issue would close and never come back.
- **`zpm "load"` runs the install in one transaction**, and SCO's per-minute task can hold a cube locked until that transaction ends. SCO's cubes are now built after the commit, with retries while a cube is locked.
- **One broken issue KPI stops SCO's per-minute task:** the KPIs after it raise no issues ([sco-bug-reports#39](https://github.com/intersystems-community/sco-bug-reports/issues/39)). Every KPI is checked before it is deployed, and a test runs the whole task and fails on any error.
- **`closeissue` answers 200 for a comment over 512 characters, but the issue stays open** ([sco-bug-reports#45](https://github.com/intersystems-community/sco-bug-reports/issues/45)). The application reads the issue back before it believes the answer.
- **The first IPM package could not be installed:** it carried the classes, but not the folders the install copies. `module.xml` now lists them, and CI installs the package into a fresh SCO container.

## How this was built

This entry was written by AI coding agents (Claude, Anthropic) working for the repository owner, who agreed to enter it in the contest and to publish it. Because an AI wrote it, nothing here should be taken on trust: the figures on the page are recomputed in CI from the raw data by a separate program, the install runs from this README on a clean machine with every push to `main`, and separate review agents have checked the origin of the code.

## Data sources and licences

- **Contest dataset:** downloaded at install from [isc-chlangle/sc-developer-contest-setup](https://github.com/isc-chlangle/sc-developer-contest-setup), MIT, Copyright (c) 2026 InterSystems Corporation. Four of its columns are in [`lot_zones.csv`](data/own/README.md), with the licence next to them.
- **Weather:** [Open-Meteo.com](https://open-meteo.com/), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) (contains modified Copernicus Climate Change Service information 2026), and the US National Weather Service, public domain.
- **Dataset loader:** adapted in part from [sco-workbench](https://github.com/intersystems-community/sco-workbench), MIT ([licence](python/LICENSE-sco-workbench)).
- **Web Gateway configuration:** from [sco-community-setup-example](https://github.com/intersystems-community/sco-community-setup-example), MIT ([licence](docker/webgateway/LICENSE)).
- **Everything else** was written for this repository: MIT, see [LICENSE](LICENSE). What was changed, commits and file names: [in full](docs/REFERENCE.md#data-sources-and-licences-in-full).

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| The SCO container or the build stops with a message about too many cores | The Community Edition runs on [at most 20 cores](https://docs.intersystems.com/supplychainlatest/csp/docbook/DocBook.UI.Page.cls?KEY=ACLOUD). Docker Desktop: Settings, Resources, at most 20 CPUs; with WSL 2: `processors=16` under `[wsl2]` in `.wslconfig`, then `wsl --shutdown`. IRIS also starts during the image build, so a limit in `docker-compose.yml` alone is not enough. Not tested: we had no such machine. |
| `port is already allocated` | Another IRIS or SCO container uses the port. Stop it, or choose other ports in a file named `.env` (one per line: `WEB_PORT=52780`, `SUPERSERVER_PORT=1980`, `WEATHER_PORT=8780`), start again and use 52780 in the URLs. |
| `unknown flag: --wait` | Docker Compose is older than v2.1.1. Update it, or run `docker compose up -d --build` and wait until `docker compose ps` shows `healthy`. |
| The build stops with *Cannot download the contest dataset* | The message names the file and the reason. Check the internet access of Docker builds (proxy, firewall) and build again. |
| `container ... is unhealthy` | The start hook did not finish: `docker compose exec sco cat /tmp/hguard-after-start.log` and `docker compose logs sco`. |
| *No weather source answered* | `docker compose ps` should show `weather-mock` healthy; its log: `docker compose logs weather-mock`. |
| The issue does not appear, or *SCO did not accept the answer yet* | SCO works once a minute; allow two. The Management Portal's event log (Interoperability) shows the runs of our process. |
| 401 Unauthorized | Use `superuser` / `SYS`. If you changed the password, set `SCO_API_USER` and `SCO_API_PASSWORD` in `docker-compose.yml`. |
| Windows: `/bin/sh^M` errors | The files were checked out with CRLF line endings. Clone again with `git clone -c core.autocrlf=false`. |
