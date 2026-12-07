"""Expected values computed straight from the contest CSV files, independently of the application.

The tests compare what the running application reports (through its REST API and SCO's) with
these numbers. Nothing here imports the application's own code. The CSV files are the contest
dataset as data/contest/contest_dataset.py downloads it (pinned commit, SHA-256 checked).
"""
import csv
import datetime
import os
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
sys.path.insert(0, os.path.join(ROOT, 'data', 'contest'))
import contest_dataset  # noqa: E402

DATA = contest_dataset.folder()
SHIP_WINDOW_DAYS = 21


def rows(file_name):
    """Data rows of one contest file (blank lines ignored)."""
    with open(os.path.join(DATA, file_name), encoding='utf-8-sig', newline='') as f:
        reader = csv.reader(f)
        next(reader)
        return [r for r in reader if any(x.strip() for x in r)]


def row_counts():
    """{file name: data rows} for every CSV file."""
    return {name: len(rows(name)) for name in sorted(os.listdir(DATA)) if name.endswith('.csv')}


def expiry(as_of, window=SHIP_WINDOW_DAYS):
    """Lots and units by expiry status on a given date, in calendar days:
    Expired = 0 days left or fewer, TooSoonToShip = 1..window, OkToShip = more."""
    day = datetime.date.fromisoformat(as_of)
    lots = {'Expired': 0, 'TooSoonToShip': 0, 'OkToShip': 0, 'NoExpiryDate': 0}
    units = dict(lots)
    with open(os.path.join(DATA, 'productInventory.csv'), encoding='utf-8-sig', newline='') as f:
        for r in csv.DictReader(f):
            quantity = float(r['Quantity'] or 0)
            if quantity <= 0:
                continue
            text = r['ExpirationDate'].strip()
            if not text:
                status = 'NoExpiryDate'
            else:
                left = (datetime.date.fromisoformat(text[:10]) - day).days
                status = 'Expired' if left <= 0 else ('TooSoonToShip' if left <= window else 'OkToShip')
            lots[status] += 1
            units[status] += quantity
    return lots, units
