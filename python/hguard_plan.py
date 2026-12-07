"""What to protect from a damp window, and in which order.

Two links from the humidity problem to the other two of Sam's problems, both computed from SCO's data:

  * Expiring stock. A lot at risk is weighed with its expiry, counted on the date of the damp window by
    the application's expiry rule (HGuard.AsOf: expired with 0 days left or fewer, too soon to ship
    with 1 to 21 days left). The climate room's free positions go first to goods that can still ship:
    lots too close to expiry to ship come after the others, and expired lots never get one (they are
    listed for a write-off check instead).
  * Supplier deliveries. Supply shipments due at the site during the damp window are unloaded in the
    goods-in zone. A delivery line is at risk when that zone is modelled to reach the product's
    critical humidity in the hour the delivery is due. Each delivery is also compared with its
    committed time of arrival, so the page shows which suppliers are late into a damp night.

The order of the plan: goods that can still ship first; then the earliest risk (the hour a lot's zone
reaches the limit, or the hour a delivery is due); then the more sensitive product; then more units.

Times are UTC text 'YYYY-MM-DDTHH:00:00Z'. Standard library only, no IRIS import (IRIS calls it
through Embedded Python, HGuard.Humidity.Py; the offline tests import it directly).
"""
import hguard_weather as weather

EXPIRY_RANK = {'OkToShip': 0, 'NoExpiryDate': 0, 'TooSoonToShip': 1}
SENSITIVITY_RANK = {'High': 0, 'Medium': 1, 'Low': 2}


def hours_between(a, b):
    """Whole hours from a to b (UTC text), negative when b is earlier."""
    return int((weather.to_time(b) - weather.to_time(a)).total_seconds() // 3600)


def zone_rh_at(readings, zone_id, time_text):
    """Modelled relative humidity of a zone in the hour starting at time_text, or None."""
    hour = weather.to_text(weather.floor_hour(weather.to_time(time_text)))
    for r in readings:
        if r['zoneId'] == zone_id and r['time'] == hour:
            return r['rh']
    return None


def inbound(lines, products, readings, goods_in_zone, window, now):
    """Supplier delivery lines due at the site in [max(now, window start), window end).

    lines:    [{lineUid, shipmentUid, supplierId, supplierName, eta, committed, requested, productId,
                quantity, receivingZone}] (eta, committed, requested as UTC text or '')
    products: {productId: {productName, humiditySensitivity, criticalRelativeHumidity}}
    readings: modelled indoor readings [{zoneId, time, rh}] (python/hguard_indoor.py)
    Returns the lines due, sorted by time due then shipment and line, each with productName, sensitivity,
    criticalRh, zoneId (the goods-in zone), zoneRh (modelled there in the hour due), atRisk, and
    hoursLate (hours after the committed time of arrival, 0 when on time or early).
    """
    if not window or not goods_in_zone:
        return []
    start = window['start'] if weather.to_time(window['start']) >= weather.to_time(now) else now
    begin, end = weather.to_time(start), weather.to_time(window['end'])
    out = []
    for line in lines:
        if not line.get('eta'):
            continue
        due = weather.to_time(line['eta'])
        if not begin <= due < end:
            continue
        product = products.get(line['productId']) or {}
        limit = product.get('criticalRelativeHumidity')
        rh = zone_rh_at(readings, goods_in_zone, line['eta'])
        committed = line.get('committed') or line.get('requested') or ''
        late = max(0, hours_between(committed, line['eta'])) if committed else 0
        out.append(dict(line, productName=product.get('productName', line['productId']),
                        sensitivity=product.get('humiditySensitivity', ''),
                        criticalRh=None if limit is None else float(limit),
                        zoneId=goods_in_zone, zoneRh=rh,
                        atRisk=bool(rh is not None and limit is not None and rh >= float(limit)),
                        hoursLate=late))
    return sorted(out, key=lambda x: (x['eta'], x['shipmentUid'], x['lineUid']))


def protection_plan(lots, lines, free_positions):
    """Order the lots and delivery lines at risk for the climate room's free positions.

    lots:  lots at risk (hguard_indoor.exposure() with expiryStatus and daysLeft)
    lines: delivery lines at risk (inbound() items with atRisk true)
    Returns {protect, uncovered, expired, freeBefore, freeAfter}; protect and uncovered hold items
    {kind ('lot' or 'delivery'), uid, productId, productName, quantity, fromZone, sensitivity, riskAt,
    expiryStatus, daysLeft, shipmentUid, supplierName}, in plan order.
    """
    items, expired = [], []
    for lot in lots:
        status = lot.get('expiryStatus') or 'NoExpiryDate'
        item = {'kind': 'lot', 'uid': lot['uid'], 'productId': lot['productId'], 'productName': lot['productName'],
                'quantity': lot['quantity'], 'fromZone': lot['zoneId'], 'sensitivity': lot['sensitivity'],
                'riskAt': lot.get('reachesAt') or '', 'expiryStatus': status, 'daysLeft': lot.get('daysLeft')}
        (expired if status == 'Expired' else items).append(item)
    for line in lines:
        if not line.get('atRisk'):
            continue
        items.append({'kind': 'delivery', 'uid': line['lineUid'], 'productId': line['productId'],
                      'productName': line['productName'], 'quantity': line['quantity'], 'fromZone': line['zoneId'],
                      'sensitivity': line['sensitivity'], 'riskAt': line['eta'], 'expiryStatus': 'OkToShip',
                      'daysLeft': None, 'shipmentUid': line['shipmentUid'], 'supplierName': line.get('supplierName', '')})
    items.sort(key=lambda i: (EXPIRY_RANK.get(i['expiryStatus'], 0), i['riskAt'] or '9999',
                              SENSITIVITY_RANK.get(i['sensitivity'], 3), -float(i['quantity'] or 0), i['uid']))
    free = max(0, int(free_positions))
    return {'protect': items[:free], 'uncovered': items[free:], 'expired': expired,
            'freeBefore': free, 'freeAfter': free - min(free, len(items))}
