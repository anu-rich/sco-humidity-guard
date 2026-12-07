# Adapted from intersystems-community/sco-workbench, commit 552b3cc
# (https://github.com/intersystems-community/sco-workbench), MIT licence,
# Copyright (c) 2026 InterSystems Corporation; the licence is in python/LICENSE-sco-workbench.
# Parts taken from backend/src/util/sc-data-mapping.ts:
#   - norm() is normalizeName(), singular() is singular(), resolve_table() follows
#     resolveScDataTable() (exact name, then singular name);
#   - load_order() follows the loop of orderSampleCsvFiles() (take the first file whose parents are
#     loaded, otherwise the first one left);
#   - the key-header rule (KEY_HEADERS) follows KEY_HEADERS.
# Parts taken from backend/src/iris/sc-data-load-ops.ts:
#   - the writable-column test in schema() follows isWritableColumn();
#   - plan_header() follows planScDataColumns() (key column first, then headers matched by name to
#     writable columns, unmatched headers reported);
#   - the boolean words in convert() follow coerceScDataCell(); the staged file with a header row of
#     target column names follows buildStagedCsv().
# Written for this repository: the alias table for the contest's headers, the Coordinates split,
# the date and integer conversions, the preferred load order and the manifest.
"""Map the CrunchCo contest CSV files onto Supply Chain Orchestrator's SC_Data tables.

The contest files use friendly headers ("SupplierId", "PlacedDate", "ShipTo", ...), while SC_Data
uses the data-model attribute names ("supplierId", "orderPlacedDate", "shipToLocationId", ...).
stage() resolves every file to an SC_Data table, maps every header to a column of that table,
converts the values each column type needs, and writes one CSV per table (header row = SC_Data
column names) for SQL LOAD DATA, plus a manifest listing the tables in foreign-key order.

Header rules, in this order:
  1. the key header (ID, id, bomid) goes to uid;
  2. the alias table below (contest header -> data-model attribute);
  3. otherwise a case- and punctuation-insensitive name match.
Headers that match no column are reported, not guessed.

Standard library only, and no IRIS import: IRIS passes in the installed schema (rows of
INFORMATION_SCHEMA.COLUMNS and KEY_COLUMN_USAGE), so this module can be tested without a server.
"""
import collections
import csv
import os
import re

# Contest header (normalized) -> SC_Data column(s) per table (normalized table name).
# A list means that one source value fills several columns.
ALIASES = {
    'customer': {'primarylocation': 'primaryLocationId'},
    'supplier': {'primarylocation': 'primaryLocationId'},
    # The SQL column is "name" although the Data API calls it locationName.
    'location': {'state': 'stateProvince', 'zip': 'postalCode'},
    'product': {'brand': 'productBrand', 'category': 'productCategory', 'family': 'productFamily'},
    'bom': {'unitofmeasure': 'unitOfMeasure'},
    'demandplan': {'product': 'productId', 'location': 'locationId', 'periodlength': 'timeFrameDays'},
    'inventorythreshold': {'locationid': 'siteLocationId',
                           'upperthreshold': 'quantityUpperThreshold',
                           'lowerthreshold': 'quantityLowerThreshold'},
    'productinventory': {'locationid': 'siteLocationId', 'uom': 'quantityUom'},
    'purchaseorder': {'status': 'orderStatus', 'placeddate': 'orderPlacedDate',
                      'shipto': 'shipToLocationId', 'valuecurrency': 'orderCurrency',
                      'requestshipdate': 'requestedShipDate'},
    'purchaseorderline': {'orderid': 'purchaseOrderId', 'uom': 'unitOfMeasure',
                          'currency': 'valueCurrency'},
    'salesorder': {'status': 'orderStatus', 'placeddate': 'orderPlacedDate',
                   'shipto': 'shipToLocationId', 'valuecurrency': 'orderCurrency',
                   'requestshipdate': 'requestedShipDate'},
    'salesorderline': {'orderid': 'salesOrderId', 'uom': 'unitOfMeasure',
                       'currency': 'valueCurrency'},
    # SCO's shipment cubes decide "delivered" and "late" from actualTimeOfArrival,
    # so the delivery date fills both deliveredDateTime and actualTimeOfArrival.
    'salesshipment': {'originid': 'originLocationId', 'destinationid': 'destinationLocationId',
                      'shipdate': 'actualShipDate', 'eta': 'estimatedTimeOfArrival',
                      'deliverydate': ['deliveredDateTime', 'actualTimeOfArrival'],
                      'requesteddeliverydate': 'requestedTimeOfArrival',
                      'committeddeliverydate': 'committedTimeOfArrival'},
    'salesshipmentline': {'shipmentid': 'salesShipmentId', 'orderlineid': 'salesOrderLineId',
                          'orderid': 'salesOrderId', 'orderlinenumber': 'salesOrderLineNumber',
                          'quantity': 'quantityShipped', 'uom': 'unitOfMeasure'},
    'supplyshipment': {'originid': 'originLocationId', 'destinationid': 'destinationLocationId',
                       'shipdate': 'actualShipDate', 'eta': 'estimatedTimeOfArrival',
                       'deliverydate': ['deliveredDateTime', 'actualTimeOfArrival'],
                       'requesteddeliverydate': 'requestedTimeOfArrival',
                       'committeddeliverydate': 'committedTimeOfArrival'},
    'supplyshipmentline': {'shipmentid': 'supplyShipmentId', 'orderlineid': 'purchaseOrderLineId',
                           'orderid': 'purchaseOrderId', 'orderlinenumber': 'purchaseOrderLineNumber',
                           'quantity': 'quantityShipped', 'uom': 'unitOfMeasure'},
}
KEY_HEADERS = ('uid', 'id', 'bomid')
# Used to break ties when the foreign keys leave the order open.
PREFERRED_ORDER = ['location', 'carrier', 'customer', 'supplier', 'product', 'bom',
                   'inventorythreshold', 'productinventory', 'demandplan',
                   'purchaseorder', 'purchaseorderline', 'supplyshipment', 'supplyshipmentline',
                   'salesorder', 'salesorderline', 'salesshipment', 'salesshipmentline']
BOOL_TRUE = {'yes', 'y', 'true', 't', '1'}
BOOL_FALSE = {'no', 'n', 'false', 'f', '0'}
INT_TYPES = {'integer', 'int', 'bigint', 'smallint', 'tinyint'}
TIMESTAMP_TYPES = {'timestamp', 'datetime', 'posixtime', 'timestamp2'}

Column = collections.namedtuple('Column', 'table name dtype writable')


def norm(text):
    """Lower case, letters and digits only: 'Parent Item Id' -> 'parentitemid'."""
    return re.sub(r'[^a-z0-9]', '', (text or '').strip().lower())


def singular(word):
    """English singular of a normalized table or file name: 'inventorythresholds' -> 'inventorythreshold'."""
    if word.endswith('ies') and len(word) > 3:
        return word[:-3] + 'y'
    if re.search(r'(ch|sh|s|x|z)es$', word):
        return word[:-2]
    if word.endswith('s') and not word.endswith('ss'):
        return word[:-1]
    return word


def _yes(value):
    return str(value).strip().upper() in ('YES', '1', 'TRUE')


def schema(column_rows, fk_rows=()):
    """Build the schema from INFORMATION_SCHEMA rows.

    column_rows: (TABLE_NAME, COLUMN_NAME, DATA_TYPE, IS_IDENTITY, IS_GENERATED, IS_UPDATABLE, AUTO_INCREMENT)
    fk_rows:     (TABLE_NAME, REFERENCED_TABLE_NAME)
    Returns (columns by table name, parents by normalized table name).
    """
    tables = collections.OrderedDict()
    for row in column_rows:
        table, name, dtype = row[0], row[1], (row[2] or '')
        identity, generated, updatable, auto = (list(row[3:7]) + ['', '', '', ''])[:4]
        writable = not (_yes(identity) or _yes(generated) or _yes(auto)) and str(updatable).strip().upper() != 'NO'
        tables.setdefault(table, []).append(Column(table, name, dtype.lower(), writable))
    parents = collections.defaultdict(set)
    for row in fk_rows:
        child, parent = norm(row[0]), norm(row[1])
        if child and parent and child != parent:
            parents[child].add(parent)
    return tables, parents


def convert(value, dtype, stats, column):
    """Return the value in the form the SC_Data column type accepts; count each kind of change in stats."""
    v = (value or '').strip()
    if v == '':
        return ''
    if dtype == 'bit':
        if v.lower() in BOOL_TRUE:
            return '1'
        if v.lower() in BOOL_FALSE:
            return '0'
        stats[f'{column}: unrecognized boolean {v!r}'] += 1
        return v
    if dtype == 'date' and len(v) > 10 and re.match(r'\d{4}-\d{2}-\d{2}[ T]', v):
        stats[f'{column}: date-time cut to date'] += 1
        return v[:10]
    if dtype in TIMESTAMP_TYPES and re.fullmatch(r'\d{4}-\d{2}-\d{2}', v):
        stats[f'{column}: date padded to 00:00:00'] += 1
        return v + ' 00:00:00'
    if dtype in INT_TYPES and re.fullmatch(r'-?\d+\.0+', v):
        stats[f'{column}: "N.0" written as integer'] += 1
        return v.split('.')[0]
    return v


def resolve_table(file_name, table_names):
    """SC_Data table for a CSV file name ('purchaseOrderLines.csv' -> 'PurchaseOrderLine'), or None."""
    stem = norm(os.path.splitext(file_name)[0])
    by_norm = {norm(t): t for t in table_names}
    if stem in by_norm:
        return by_norm[stem]
    for key, table in by_norm.items():
        if singular(key) == singular(stem):
            return table
    return None


def plan_header(table, header, columns):
    """Map a CSV header onto the columns of one table.

    Returns (plan, derived, unmatched, notes): plan lists (column, source index, header, type);
    derived lists (column, source index, part) for values split out of a "lat, lon" Coordinates field.
    """
    by_norm = {norm(c.name): c for c in columns}
    writable = {k: c for k, c in by_norm.items() if c.writable}
    aliases = ALIASES.get(norm(table), {})
    plan, unmatched, notes, used = [], [], [], set()
    for index, head in enumerate(header):
        key = norm(head)
        if key in KEY_HEADERS:
            targets = ['uid']
        elif key in aliases:
            alias = aliases[key]
            targets = alias if isinstance(alias, list) else [alias]
        else:
            targets = [head]
        hit = False
        for target in targets:
            t = norm(target)
            if t in writable and t not in used:
                plan.append((writable[t].name, index, head, writable[t].dtype))
                used.add(t)
                hit = True
            elif t in by_norm and t not in writable:
                notes.append(f'{head} -> {by_norm[t].name} exists but is not writable')
            elif t not in by_norm and key in aliases:
                notes.append(f'alias target {target} for {head} is not a column of {table}')
        if not hit:
            unmatched.append(head)
    # "lat, lon" in Coordinates also fills latitude and longitude when the table has them
    derived = []
    coord = next((i for i, h in enumerate(header) if norm(h) == 'coordinates'), None)
    if coord is not None:
        for part, name in ((0, 'latitude'), (1, 'longitude')):
            if name in writable and name not in used:
                derived.append((writable[name].name, coord, part))
                used.add(name)
                notes.append(f'{header[coord]} split into {writable[name].name}')
    return plan, derived, unmatched, notes


def load_order(keys, parents):
    """Order normalized table names so that every table comes after the tables it references."""
    rank = {k: i for i, k in enumerate(PREFERRED_ORDER)}
    present = set(keys)
    pending = sorted(keys, key=lambda k: (rank.get(k, len(rank)), k))
    ordered, done = [], set()
    while pending:
        nxt = next((k for k in pending if not ((parents.get(k, set()) & present) - done - {k})), pending[0])
        pending.remove(nxt)
        done.add(nxt)
        ordered.append(nxt)
    return ordered


def stage(data_dir, stage_dir, column_rows, fk_rows=()):
    """Map every CSV in data_dir and write the staged files to stage_dir.

    Returns a manifest dict:
      tables:  [{file, table, rows, columns, csv, unmatched, notes, conversions}] in load order
      skipped: [{file, reason}]
    """
    tables, parents = schema(column_rows, fk_rows)
    os.makedirs(stage_dir, exist_ok=True)
    staged, skipped = {}, []
    for file_name in sorted(os.listdir(data_dir)):
        if not file_name.lower().endswith('.csv'):
            continue
        table = resolve_table(file_name, tables)
        if table is None:
            skipped.append({'file': file_name, 'reason': 'no SC_Data table matches the file name'})
            continue
        with open(os.path.join(data_dir, file_name), encoding='utf-8-sig', newline='') as f:
            reader = csv.reader(f)
            header = next(reader, [])
            rows = [r for r in reader if any(x.strip() for x in r)]
        plan, derived, unmatched, notes = plan_header(table, header, tables[table])
        if not any(p[0].lower() == 'uid' for p in plan):
            skipped.append({'file': file_name, 'reason': f'no key column (uid) for {table}'})
            continue
        stats = collections.Counter()
        out_rows = []
        for row in rows:
            values = [convert(row[i] if i < len(row) else '', dtype, stats, col) for col, i, _, dtype in plan]
            for col, i, part in derived:
                bits = [b.strip() for b in (row[i] if i < len(row) else '').split(',')]
                values.append(bits[part] if len(bits) == 2 else '')
            out_rows.append(values)
        names = [p[0] for p in plan] + [d[0] for d in derived]
        path = os.path.join(stage_dir, f'{table}.csv')
        with open(path, 'w', encoding='utf-8', newline='') as f:
            writer = csv.writer(f, lineterminator='\n')
            writer.writerow(names)
            writer.writerows(out_rows)
        staged[norm(table)] = {
            'file': file_name, 'table': table, 'rows': len(out_rows), 'columns': names,
            'csv': path.replace('\\', '/'), 'unmatched': unmatched, 'notes': notes,
            'conversions': dict(sorted(stats.items())),
        }
    ordered = [staged[k] for k in load_order(list(staged), parents)]
    return {'tables': ordered, 'skipped': skipped}
