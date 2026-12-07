"""Unit tests of the dataset mapping (python/hguard_dataset.py). No IRIS needed."""
import collections
import csv
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'python'))
import hguard_dataset as ds  # noqa: E402

# A tiny made-up schema in INFORMATION_SCHEMA shape:
# (TABLE_NAME, COLUMN_NAME, DATA_TYPE, IS_IDENTITY, IS_GENERATED, IS_UPDATABLE, AUTO_INCREMENT)
COLUMNS = [
    ('Location', 'ID', 'bigint', 'YES', 'NO', 'YES', 'YES'),
    ('Location', 'uid', 'varchar', 'NO', 'NO', 'YES', 'NO'),
    ('Location', 'name', 'varchar', 'NO', 'NO', 'YES', 'NO'),
    ('Location', 'stateProvince', 'varchar', 'NO', 'NO', 'YES', 'NO'),
    ('Location', 'coordinates', 'varchar', 'NO', 'NO', 'YES', 'NO'),
    ('Location', 'latitude', 'varchar', 'NO', 'NO', 'YES', 'NO'),
    ('Location', 'longitude', 'varchar', 'NO', 'NO', 'YES', 'NO'),
    ('Location', 'recordCreatedTime', 'timestamp', 'NO', 'YES', 'YES', 'NO'),
    ('BOM', 'uid', 'varchar', 'NO', 'NO', 'YES', 'NO'),
    ('BOM', 'productId', 'varchar', 'NO', 'NO', 'YES', 'NO'),
    ('BOM', 'isAlternate', 'bit', 'NO', 'NO', 'YES', 'NO'),
    ('BOM', 'quantity', 'integer', 'NO', 'NO', 'YES', 'NO'),
    ('SupplyShipment', 'uid', 'varchar', 'NO', 'NO', 'YES', 'NO'),
    ('SupplyShipment', 'deliveredDateTime', 'timestamp', 'NO', 'NO', 'YES', 'NO'),
    ('SupplyShipment', 'actualTimeOfArrival', 'timestamp', 'NO', 'NO', 'YES', 'NO'),
]
KEYS = [('BOM', 'Location'), ('SupplyShipment', 'Location')]


class MappingTest(unittest.TestCase):

    def test_norm_and_singular(self):
        self.assertEqual(ds.norm('Parent Item Id'), 'parentitemid')
        self.assertEqual(ds.singular('inventorythresholds'), 'inventorythreshold')
        self.assertEqual(ds.singular('carriers'), 'carrier')
        self.assertEqual(ds.singular('bom'), 'bom')

    def test_convert(self):
        stats = collections.Counter()
        self.assertEqual(ds.convert('NO', 'bit', stats, 'c'), '0')
        self.assertEqual(ds.convert('yes', 'bit', stats, 'c'), '1')
        self.assertEqual(ds.convert('2026-12-10', 'timestamp', stats, 'c'), '2026-12-10 00:00:00')
        self.assertEqual(ds.convert('2026-12-10 08:00:00', 'date', stats, 'c'), '2026-12-10')
        self.assertEqual(ds.convert('440.0', 'integer', stats, 'c'), '440')
        self.assertEqual(ds.convert(' ', 'varchar', stats, 'c'), '')

    def test_resolve_table(self):
        tables = ['Location', 'BOM', 'PurchaseOrderLine', 'InventoryThreshold']
        self.assertEqual(ds.resolve_table('locations.csv', tables), 'Location')
        self.assertEqual(ds.resolve_table('BOM.csv', tables), 'BOM')
        self.assertEqual(ds.resolve_table('purchaseOrderLines.csv', tables), 'PurchaseOrderLine')
        self.assertEqual(ds.resolve_table('inventoryThresholds.csv', tables), 'InventoryThreshold')
        self.assertIsNone(ds.resolve_table('weather.csv', tables))

    def test_stage(self):
        with tempfile.TemporaryDirectory() as data, tempfile.TemporaryDirectory() as out:
            self._write(data, 'locations.csv', ['ID', 'Name', 'State', 'Coordinates', 'Extra'],
                        [['LOC-1', 'Depot', 'PA', '40.1, -76.2', 'x']])
            self._write(data, 'BOM.csv', ['bomid', 'ProductId', 'Is Alternate', 'Quantity'],
                        [['B-1', 'P-1', 'NO', '2.0'], ['', '', '', '']])
            self._write(data, 'supplyShipments.csv', ['ID', 'DeliveryDate'], [['S-1', '2026-12-01']])
            self._write(data, 'weather.csv', ['ID'], [['W-1']])
            manifest = ds.stage(data, out, COLUMNS, KEYS)

            order = [t['table'] for t in manifest['tables']]
            self.assertEqual(order[0], 'Location', 'referenced tables load first')
            self.assertEqual(set(order), {'Location', 'BOM', 'SupplyShipment'})
            self.assertEqual(manifest['skipped'][0]['file'], 'weather.csv')

            location = next(t for t in manifest['tables'] if t['table'] == 'Location')
            self.assertEqual(location['columns'], ['uid', 'name', 'stateProvince', 'coordinates', 'latitude', 'longitude'])
            self.assertEqual(location['unmatched'], ['Extra'])
            with open(location['csv'], encoding='utf-8', newline='') as f:
                staged = list(csv.reader(f))
            self.assertEqual(staged[1], ['LOC-1', 'Depot', 'PA', '40.1, -76.2', '40.1', '-76.2'])

            bom = next(t for t in manifest['tables'] if t['table'] == 'BOM')
            self.assertEqual(bom['rows'], 1, 'blank rows are dropped')
            with open(bom['csv'], encoding='utf-8', newline='') as f:
                self.assertEqual(list(csv.reader(f))[1], ['B-1', 'P-1', '0', '2'])

            shipment = next(t for t in manifest['tables'] if t['table'] == 'SupplyShipment')
            self.assertEqual(shipment['columns'], ['uid', 'deliveredDateTime', 'actualTimeOfArrival'])
            with open(shipment['csv'], encoding='utf-8', newline='') as f:
                self.assertEqual(list(csv.reader(f))[1], ['S-1', '2026-12-01 00:00:00', '2026-12-01 00:00:00'])

    @staticmethod
    def _write(folder, name, header, rows):
        with open(os.path.join(folder, name), 'w', encoding='utf-8', newline='') as f:
            writer = csv.writer(f, lineterminator='\r\n')
            writer.writerow(header)
            writer.writerows(rows)


if __name__ == '__main__':
    unittest.main()
