# Install, addresses, tests, troubleshooting

The three commands are in the [README](../README.md#install). IPM is in the [reference](REFERENCE.md#the-ipm-package).

## What the install needs and does

Docker (Engine 24 or later, or Docker Desktop) with Compose v2.1.1 or later, about 4 GB of memory and 8 GB of disk, the free
ports 52773, 1972 and 8773, and internet access for the first build. CI tests it on Linux. Python 3.9 or later is needed only
to run the Python tests.

`docker compose up -d --build --wait` returns when everything is ready: 2 to 3 minutes on a GitHub-hosted runner; on a slower
line add the download of the 1.6 GB image. It starts SCO Community Edition with the contest dataset and this application, the
Web Gateway, and a weather mock that serves recorded weather over HTTP
([step by step](REFERENCE.md#what-happens-during-the-install)). `docker compose down` stops and removes it.

Two sister entries, [Control Tower](https://github.com/anu-rich/holiday-rush-control-tower) and
[FEFO Picker](https://github.com/anu-rich/sco-fefo-picker), install the same way, each on its own. They use the same ports, so
run one at a time.

## Live weather

For the real weather, write `HUMIDITY_MODE=live` into a file `.env` in the same folder and run `docker compose up -d --wait`
again. On 12 December 2026 it told the same story: damp air from Monday 14 December, 01:00, peak 97 %
([run 49004810598](https://github.com/anu-rich/sco-humidity-guard/actions/runs/49004810598)). The other settings are in the
[reference](REFERENCE.md#modes).

## Addresses

Log in as `superuser` with password `SYS`, the Community Edition's default. This one login also plays the night shift lead.
CI asks every address of this table with every push to `main`.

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

## Run the tests

<!-- ci:test -->
```bash
docker compose exec -T sco iris session IRIS -U SC "##class(HGuard.Setup).RunTests()"
python3 -m unittest discover -s tests/py -v
```
<!-- /ci:test -->

The first command runs the ObjectScript unit tests; they also run SCO's per-minute task, which must end without an error. The
second (Python 3.9 or later) follows real issues through SCO: answered with A, with B, and not at all. It takes one to two
minutes. The expected values come from [`oracle_humidity.py`](../tests/py/oracle_humidity.py), which shares no code with the application.

CI follows the README on a clean machine with every push to `main`: it installs with the three commands, asks every address
above, and runs these two commands.

## Demo and video

The [online demo](https://humidity-guard.developer.iris-cloud.app/) runs on InterSystems Developer Cloud. Each visitor gets a
warehouse of their own in SCO ([how](REFERENCE.md#several-visitors-at-once)). The dashboard, the Workflow inbox and the
production are shown there as pictures.

The [video](https://youtu.be/EC4HQoL7azI) (3:54) was recorded automatically from the running application, version 1.2.0, with
captions and no voice-over, by `.github/workflows/video.yml` and `.github/scripts/video.py`.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| The SCO container or the build stops with a message about too many cores | The Community Edition runs on [at most 20 cores](https://docs.intersystems.com/supplychainlatest/csp/docbook/DocBook.UI.Page.cls?KEY=ACLOUD). Docker Desktop: Settings, Resources, at most 20 CPUs; with WSL 2: `processors=16` under `[wsl2]` in `.wslconfig`, then `wsl --shutdown`. IRIS also starts during the image build, so a limit in `docker-compose.yml` alone is not enough. Not tested: no such machine was at hand. |
| `port is already allocated` | Another IRIS or SCO container uses the port. Stop it, or choose other ports in a file named `.env` (one per line: `WEB_PORT=52780`, `SUPERSERVER_PORT=1980`, `WEATHER_PORT=8780`), start again and use 52780 in the URLs. |
| `unknown flag: --wait` | Docker Compose is older than v2.1.1. Update it, or run `docker compose up -d --build` and wait until `docker compose ps` shows `healthy`. |
| The build stops with *Cannot download the contest dataset* | The message names the file and the reason. Check the internet access of Docker builds (proxy, firewall) and build again. |
| `container ... is unhealthy` | The start hook did not finish: `docker compose exec sco cat /tmp/hguard-after-start.log` and `docker compose logs sco`. |
| *No weather source answered* | `docker compose ps` should show `weather-mock` healthy; its log: `docker compose logs weather-mock`. |
| The issue does not appear within seconds, or *SCO did not accept the answer yet* | SCO's task was busy; its own round comes once a minute, allow two. The Management Portal's event log (Interoperability) shows the runs of our process. |
| 401 Unauthorized | Use `superuser` / `SYS`. If you changed the password, set `SCO_API_USER` and `SCO_API_PASSWORD` in `docker-compose.yml`. |
| Windows: `/bin/sh^M` errors | The files were checked out with CRLF line endings. Clone again with `git clone -c core.autocrlf=false`. |
