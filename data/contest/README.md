# CrunchCo contest dataset (downloaded at setup)

The "Holiday Rush" contest dataset is not stored in this repository. The setup downloads it from
[isc-chlangle/sc-developer-contest-setup](https://github.com/isc-chlangle/sc-developer-contest-setup)
at commit `90f15b90705043aab2cd79092db925acc3604a62`, folder `dataset/`, together with that repository's
`LICENSE`: the MIT licence, Copyright (c) 2026 InterSystems Corporation.

`dataset.json` lists the 18 files with their size and SHA-256. A file is used only when it matches:

- inside IRIS, at install, `HGuard.Data.Download` fetches each file over HTTPS, checks it and writes it to
  `<mgr>/hguard/data/contest/`, where `HGuard.Data.Loader` loads it into SCO's SC_Data tables. If a file
  cannot be fetched or does not match, the setup stops with a message naming the file and the reason;
- outside IRIS, `contest_dataset.py` does the same for the tests' oracles and the own-dataset generator
  (`python3 data/contest/contest_dataset.py` downloads once into `.cache/contest-dataset/` and prints the
  folder; `CONTEST_DATA_DIR` points it at a folder that already holds the files).

The data is a snapshot of CrunchCo Distribution as of Friday 2026-12-11, covering 2026-11-20 to
2027-01-31: 17 files, 30,938 data rows. The application maps the friendly headers onto SCO's SC_Data
columns when it loads them (see `python/hguard_dataset.py`); two columns have no place in the SCO data
model and are not loaded: `products.csv` ImageUrl and `salesOrders.csv` Type.
