# Humidity Guard

Sam runs a cookie warehouse, and on Sunday at 22:00 three lots and two deliveries worth USD 19,751.50 stand in the way of damp air.
InterSystems Supply Chain Orchestrator (SCO) runs the whole life of the issue itself: its KPI raises it, its analysis finds the goods at risk, its Workflow asks the shift lead, our process moves the lots, and SCO closes the issue. On Monday Sam finds a closed issue: what was at risk, who decided, what was moved.

**[Online demo](https://humidity-guard.developer.iris-cloud.app/)** (no login) ·
[Video](https://youtu.be/EC4HQoL7azI) (3:54) ·
[Open Exchange](https://openexchange.intersystems.com/package/Humidity-Guard) ·
[Install](#install) · [Bonus table](#bonus-table) ·
[![CI](https://github.com/anu-rich/sco-humidity-guard/actions/workflows/ci.yml/badge.svg)](https://github.com/anu-rich/sco-humidity-guard/actions/workflows/ci.yml)

![Sunday 22:00: the warning, what is at risk, and the decision the shift lead has to take](https://github.com/anu-rich/sco-humidity-guard/raw/main/docs/page-issue-open.png)

**This entry was written by AI coding agents (Claude, Anthropic) working for the repository owner: the code, the tests, the texts, the pictures and the video.** [How it was built](https://github.com/anu-rich/sco-humidity-guard/blob/main/docs/BUILD-NOTES.md)

Humidity Guard goes deep into one of the contest's tasks, damp air. For Sam's whole morning, see our [Holiday Rush Control Tower](https://github.com/anu-rich/holiday-rush-control-tower).

## Sam's Monday in 5 minutes

Open the [online demo](https://humidity-guard.developer.iris-cloud.app/). You get a warehouse of your own in SCO: no other visitor moves your clock or takes your decision.

1. **Sunday 22:00, the warning.** Damp air from Monday 01:00 to 11:00, peak 100 %. From 04:00, with the dock doors open, the staging lane D1 is modelled to reach 66 %; the limit for cookies is 60 %.
2. **What is at risk.** Three lots: 2,960 Butter Sugar Cookies, 210 Gingerbread House Kits and 93 Gingerbread Cookies. Two deliveries due at 04:00: 304 House Kits and 130 Gingerbread Cookies.
3. **The options.** A, recommended: racks A, modelled at 50 %, 20 free places. B: the climate room, 41 %, but only one place would be left for two lots of chocolate that arrive at the same hour. C: no move, with the dock doors open at most 26 instead of 39 minutes an hour. The page also says what speaks against moving at all.
4. **Press "Shift lead: choose A".** In about ten seconds the lots are in racks A and SCO has closed the issue.
5. **Press "Monday 06:00".** Sam arrives. It is still damp outside, and nothing is at risk.
6. **Open "Field history" and click a lot.** Five changes: what, from where to where, when, who and why.
7. **Press "Start again" and do not answer.** The strip shows SCO at work; a few seconds later it asks again. Press **Monday 11:00**: the damp air has passed, and SCO closes the issue by itself.

[The long version](https://github.com/anu-rich/sco-humidity-guard/blob/main/docs/TOUR.md) has the other endings, a broken weather feed, and what speaks against moving the lots back.

## What SCO does in this night

| Step | SCO | Our part |
|---|---|---|
| opens the issue | a Business KPI on a custom object, and SCO's own task | [`kpi/`](https://github.com/anu-rich/sco-humidity-guard/tree/main/kpi), [`HGuard.SCO.Model`](https://github.com/anu-rich/sco-humidity-guard/blob/main/src/HGuard/SCO/Model.cls) |
| works out what is at risk | issue analysis, which runs a business process | [`HGuard.BP.HumidityAnalysis`](https://github.com/anu-rich/sco-humidity-guard/blob/main/src/HGuard/BP/HumidityAnalysis.cls) |
| asks the shift lead | an Interoperability Workflow task | [`HGuard.SCO.Workflow`](https://github.com/anu-rich/sco-humidity-guard/blob/main/src/HGuard/SCO/Workflow.cls) |
| moves the lots | the Data API | [`HGuard.Audit.Trail`](https://github.com/anu-rich/sco-humidity-guard/blob/main/src/HGuard/Audit/Trail.cls): every change with who, when and why |
| closes the issue | after the move, or by itself when the damp air has passed | [`test_humidity.py`](https://github.com/anu-rich/sco-humidity-guard/blob/main/tests/py/test_humidity.py) watches it |

## Install

You need Docker with Docker Compose v2.1.1 or newer, about 4 GB of free memory, 8 GB of disk, the free ports 52773, 1972 and 8773, and internet access for the first build.

<!-- ci:install -->
```bash
git clone https://github.com/anu-rich/sco-humidity-guard.git
cd sco-humidity-guard
docker compose up -d --build --wait
```
<!-- /ci:install -->

The last command returns when everything is ready: 2 to 3 minutes on a GitHub-hosted runner. Log in as `superuser` with password `SYS` (the Community Edition's default).

<!-- ci:urls -->
| What | Address |
|---|---|
| Sam's page | http://localhost:52773/hguard/ |
| The shift lead's task in SCO's Workflow inbox | http://localhost:52773/csp/sc/EnsPortal.WFWorklist.zen |
| IRIS BI dashboard | http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Humidity%20Guard/Humidity.dashboard |
<!-- /ci:urls -->

CI runs exactly these commands on a clean machine with every push to `main`, asks all [11 addresses](https://github.com/anu-rich/sco-humidity-guard/blob/main/docs/INSTALL.md#addresses), and runs the [tests](https://github.com/anu-rich/sco-humidity-guard/blob/main/docs/INSTALL.md#run-the-tests): they follow real issues through SCO and compare every figure with a separate program that reads the raw files.

More: [install, tests and troubleshooting](https://github.com/anu-rich/sco-humidity-guard/blob/main/docs/INSTALL.md) · [reference: rules, REST API, IPM, architecture, licences](https://github.com/anu-rich/sco-humidity-guard/blob/main/docs/REFERENCE.md)

## Bonus table

In the Bonus Table template the organizers posted in the comments to the [technology bonus post](https://community.intersystems.com/post/technology-bonuses-intersystems-programming-contest-holiday-rush-supply-chain): a + in *Added* marks a claimed bonus.

| Bonus Title | Proof | Added |
|---|---|:---:|
| Build Your Own Dataset | [`data/own/`](https://github.com/anu-rich/sco-humidity-guard/blob/main/data/own/README.md): the warehouse zones (draft factors, capacities, climate room, goods-in lane), the products' sensitivity to humidity, and the position of every lot. The analysis uses all three | + |
| Business Intelligence Visualization | [`powerbi/`](https://github.com/anu-rich/sco-humidity-guard/blob/main/powerbi/README.md): an interactive Power BI report on SCO's data, read through SCO's and this application's REST APIs; [`Humidity Guard.pbix`](https://github.com/anu-rich/sco-humidity-guard/blob/main/powerbi/Humidity%20Guard.pbix) opens with a double click, the data is inside; see [Power BI report](https://github.com/anu-rich/sco-humidity-guard/blob/main/powerbi/README.md) | + |
| Embedded Python | [`python/`](https://github.com/anu-rich/sco-humidity-guard/tree/main/python), run inside IRIS by `HGuard.Humidity.Py`, `HGuard.Feed.Health` and `HGuard.Data.Loader`: weather parsing and outlook, indoor model, lots and deliveries at risk, the plan for the climate room, error patterns, dataset mapping | + |
| Docker Container Usage | [`docker-compose.yml`](https://github.com/anu-rich/sco-humidity-guard/blob/main/docker-compose.yml) (SCO, Web Gateway, weather mock), [`Dockerfile`](https://github.com/anu-rich/sco-humidity-guard/blob/main/Dockerfile); the commands are in [Install](#install), and [Sam's Monday](#sams-monday-in-5-minutes) walks through a warehouse task | + |
| IPM Package Deployment | `zpm "install sco-humidity-guard"` from the community registry; installed from there into a fresh SCO container and checked ([run 49256270849](https://github.com/anu-rich/sco-humidity-guard/actions/runs/49256270849), version 1.3.0); see [the IPM package](https://github.com/anu-rich/sco-humidity-guard/blob/main/docs/REFERENCE.md#the-ipm-package) | + |
| Online Demo | https://humidity-guard.developer.iris-cloud.app/ on InterSystems Developer Cloud, no login; see [Demo and video](https://github.com/anu-rich/sco-humidity-guard/blob/main/docs/INSTALL.md#demo-and-video) | + |
| Implement an InterSystems Community Idea | [DPI-I-978](https://ideas.intersystems.com/ideas/DPI-I-978): `HGuard.Audit.*`, *Field history* on the page, `/hguard/api/v1/audit`; see [Community Idea](https://github.com/anu-rich/sco-humidity-guard/blob/main/docs/REFERENCE.md#community-idea-field-level-audit-trail-dpi-i-978) | + |
| Find a Bug in Supply Chain Orchestrator | reported from this account, with steps to reproduce: [sco-bug-reports#45](https://github.com/intersystems-community/sco-bug-reports/issues/45) and [sco-bug-reports#49](https://github.com/intersystems-community/sco-bug-reports/issues/49) | + |
| Complete the Survey | the contest's participant questionnaire, answered for this project on 2026-12-09 | + |
| First Article on Developer Community |  |  |
| Second Article on Developer Community |  |  |
| Video | [Sam's Monday morning on YouTube](https://youtu.be/EC4HQoL7azI), 3:54, recorded from the running application | + |

Total: 26 points (Build Your Own Dataset 3, Business Intelligence Visualization 3, Embedded Python 3, Docker Container Usage 2, IPM Package Deployment 2, Online Demo 2, Implement an InterSystems Community Idea 4, Find a Bug in Supply Chain Orchestrator 3, Complete the Survey 1, Video 3).

## Limits and invented data

- **The storage zones, the humidity limits and the indoor humidity are invented.** The contest's dataset has none of them. Lots, expiry dates and deliveries are the contest's. The damp night is real: 4–5 December 2016 at that place, recorded by Open-Meteo and replayed on 13–14 December 2026.
- **The advice is as good as that model.** Another warehouse needs [its own zones and limits](https://github.com/anu-rich/sco-humidity-guard/blob/main/docs/REFERENCE.md#adapting-it-to-another-warehouse).
- **The trucks hang on one hour.** The dataset gives every truck 09:00 without a time zone. SCO reads it as UTC, so they arrive at 04:00. Read as local time, no delivery would be at risk, and the advice would be the climate room.
- **The online demo shows the dashboard, the Workflow inbox and the production as pictures.** They are live in your own installation.
- **A change made outside Humidity Guard has no user in the field history:** by default IRIS keeps none.
- **Not tested on a machine with more than 20 CPU cores**, where the Community Edition's licence may stop IRIS from starting.
- **The video has captions and no voice.** It was recorded with version 1.2.0; the page looks the same in this one.

## License

MIT, see [LICENSE](https://github.com/anu-rich/sco-humidity-guard/blob/main/LICENSE). The contest dataset, the weather data and two adapted files keep their own licences: [docs/REFERENCE.md](https://github.com/anu-rich/sco-humidity-guard/blob/main/docs/REFERENCE.md#data-sources-and-licences-in-full).
