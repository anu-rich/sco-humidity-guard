# CrunchCo contest dataset

The 17 CSV files in this folder are the "Holiday Rush" contest dataset, copied unchanged (byte for
byte, CRLF line endings kept) from
[isc-chlangle/sc-developer-contest-setup](https://github.com/isc-chlangle/sc-developer-contest-setup)
at commit `90f15b90705043aab2cd79092db925acc3604a62`, folder `dataset/`.
They are distributed under that repository's MIT licence (Copyright (c) 2026 InterSystems
Corporation), reproduced in [LICENSE](LICENSE).

The data is a snapshot of CrunchCo Distribution as of Friday 2026-12-11, covering 2026-11-20 to
2027-01-31: 17 files, 30,938 data rows. The application maps the friendly headers onto SCO's
SC_Data columns when it loads them (see `python/hguard_dataset.py`); two columns have no place in
the SCO data model and are not loaded: `products.csv` ImageUrl and `salesOrders.csv` Type.
