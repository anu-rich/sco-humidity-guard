# Recorded weather

Answers of the two keyless weather services for the CrunchCo Distribution Center (40.264070,
−76.795410), recorded so that the fixture and replay modes, and the tests, work offline and give the
same numbers every time.

| File | Source | Recorded |
|---|---|---|
| `open-meteo-forecast-2026-12-01T10Z.json` | Open-Meteo forecast API: hourly `relative_humidity_2m`, `temperature_2m`, `dew_point_2m`, `precipitation`, one day back and three days ahead, times in UTC | 2026-12-01 10:03 UTC, unchanged |
| `nws-gridpoint-CTP-109-38-2026-12-01T10Z.json` | US National Weather Service, gridpoint forecast CTP/109,38 (the grid cell that `api.weather.gov/points/40.2641,-76.7954` names) | 2026-12-01 10:03 UTC, trimmed to the layers the application reads: `relativeHumidity`, `temperature`, `dewpoint` |
| `open-meteo-archive-2016-12-03-to-06.json` | Open-Meteo historical weather API (based on the ERA5 reanalysis): hourly values for 3 to 6 December 2016, times in UTC | 2026-12-01, unchanged |

The replayed night: on the night of Sunday 4 to Monday 5 December 2016, light rain reached the DC around
midnight (about 5.5 mm in all) and
relative humidity stayed at or above 85 % from 01:00 to 10:00 local time (peak 100 %), then dropped to
78 % at 11:00 and below 65 % in the afternoon. The replay plays these hourly values, unchanged, on the
night after the first Sunday on or after the application's as-of date (by default Sunday 13 to Monday
14 December 2026, a whole number of weeks later, so weekday and hours match).

Licences: weather data by [Open-Meteo.com](https://open-meteo.com/), licence
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). What was changed: the answers were recorded
on 2026-12-01, the NWS answer is trimmed to three layers, and the replay plays the archived values on
other dates. The archived values come from Open-Meteo's historical weather API, which is based on
reanalysis data of the Copernicus Climate Change Service (C3S) at ECMWF: contains modified Copernicus
Climate Change Service information 2026; neither the European Commission nor ECMWF is responsible for
any use that may be made of the Copernicus information or data it contains. NWS data is a US
government work in the public domain.
