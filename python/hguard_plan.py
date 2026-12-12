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
    committed time of arrival, so the page shows which suppliers are late into a damp night. The
    contest's dataset gives the hour of a truck without a time zone; SCO reads it as UTC, and so does this.
    Every line also says whether it would be at risk with the hour read as local time.

The order of the plan: goods that can still ship first; then the earliest risk (the hour a lot's zone
reaches the limit, or the hour a delivery is due); then the more sensitive product; then more units.

The climate room is the driest place, but a scarce one, and not the only answer. places() looks for another zone
in which the goods stay below their limits, and for the lots that need the climate room anyway; recommend() says
which place is right; options() gives the shift lead the choice, the recommended option first, each with what
speaks for and against it.

Times are UTC text 'YYYY-MM-DDTHH:00:00Z'. Standard library only, no IRIS import (IRIS calls it
through Embedded Python, HGuard.Humidity.Py; the offline tests import it directly).
"""
import datetime as dt

import hguard_indoor as indoor
import hguard_weather as weather

# Another zone than the climate room is good enough when its modelled peak stays this many points below the limit:
# the indoor humidity is modelled, not measured.
MARGIN = 5.0
# Minutes to move one lot (pallet) with a forklift, for the time estimate of an option.
MINUTES_PER_LOT = 10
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
    criticalRh, zoneId (the goods-in zone), zoneRh (modelled there in the hour due), atRisk,
    atRiskIfLocal (the same with the hour of arrival read as local time instead of UTC), and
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
        local = due - dt.timedelta(hours=indoor.TZ_OFFSET_HOURS)
        local_rh = zone_rh_at(readings, goods_in_zone, weather.to_text(local)) if begin <= local < end else None
        committed = line.get('committed') or line.get('requested') or ''
        late = max(0, hours_between(committed, line['eta'])) if committed else 0
        out.append(dict(line, productName=product.get('productName', line['productId']),
                        sensitivity=product.get('humiditySensitivity', ''),
                        criticalRh=None if limit is None else float(limit),
                        zoneId=goods_in_zone, zoneRh=rh,
                        atRisk=bool(rh is not None and limit is not None and rh >= float(limit)),
                        atRiskIfLocal=bool(local_rh is not None and limit is not None and local_rh >= float(limit)),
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


def places(plan, lines, lots, products, zones, peaks, safe_zone):
    """The places for the goods of a plan, beside the free positions of the climate room.

    plan:     protection_plan() output
    lines:    every delivery line due in the window (inbound() output)
    lots:     every lot of the site in stock [{productId, storageZone, quantity, expiryStatus}]
    products: {productId: {criticalRelativeHumidity}}
    zones:    the site's zones [{zoneId, name, capacityLots}]
    peaks:    modelled peak per zone in the window {zoneId: {peak}} (hguard_indoor.zone_peaks())
    Returns {other, alsoKept, expired}. other is a zone that would do instead, {zoneId, name, peak, margin, free}, or
    None: its modelled peak stays below the limit of everything in the plan (margin: by how many points), and it has
    a free position for each item. Of several, the one where most lots of the same products stand, then the drier
    one. alsoKept lists the uids of the lines that are not at risk but whose product is kept in the climate room
    (more than half of its lots stand there): they will ask for a position there too. expired counts the expired
    lots that take positions in the climate room, {lots, units}.
    """
    items = plan['protect'] + plan['uncovered']
    wanted = {i['productId'] for i in items}
    limit = min((float(products[p]['criticalRelativeHumidity']) for p in wanted), default=0)
    candidates = []
    for zone in zones:
        uid = zone['zoneId']
        stored = [lot for lot in lots if lot.get('storageZone') == uid]
        free = int(zone['capacityLots']) - len(stored)
        if uid == safe_zone or uid not in peaks or peaks[uid]['peak'] >= limit or free < len(items):
            continue
        same = sum(1 for lot in stored if lot['productId'] in wanted)
        candidates.append((-same, peaks[uid]['peak'], uid, {'zoneId': uid, 'name': zone['name'], 'peak': peaks[uid]['peak'],
                                                            'margin': round(limit - peaks[uid]['peak'], 1), 'free': free}))

    def kept(product):
        own = [lot.get('storageZone') for lot in lots if lot['productId'] == product]
        return own.count(safe_zone) * 2 > len(own)

    expired = [lot for lot in lots if lot.get('storageZone') == safe_zone and lot.get('expiryStatus') == 'Expired']
    return {'other': min(candidates)[3] if items and candidates else None,
            'alsoKept': [line['lineUid'] for line in lines if not line['atRisk'] and kept(line['productId'])],
            'expired': {'lots': len(expired), 'units': sum(float(lot['quantity']) for lot in expired)}}


def recommend(plan, found):
    """Which place to recommend: 'climate', 'other', or 'cover' when there is none.

    The climate room is right when it takes everything at risk and still has a position for each lot that arrives in
    the same hours and is kept there anyway, or when no other zone stays at least MARGIN points below the limit.
    Otherwise the other zone is right.
    """
    if plan['protect'] and not plan['uncovered'] and len(found['alsoKept']) <= plan['freeAfter']:
        return 'climate'
    if found['other'] and found['other']['margin'] >= MARGIN:
        return 'other'
    if plan['protect']:
        return 'climate'
    return 'other' if found['other'] else 'cover'


def count(n, one, many=None):
    """'1 lot', '3 lots', '2,960 units'."""
    return f"{n:,.0f} {one if n == 1 else many or one + 's'}"


def goods(items):
    """'3 lots and 2 deliveries': the items of a plan; one delivery can bring several lines."""
    lots = sum(1 for i in items if i['kind'] == 'lot')
    trucks = len({i['shipmentUid'] for i in items if i['kind'] == 'delivery'})
    return ' and '.join(text for n, text in ((lots, count(lots, 'lot')), (trucks, count(trucks, 'delivery', 'deliveries'))) if n)


def label(name):
    """A zone's name within a sentence: 'Racks A' -> 'racks A'."""
    return name[:1].lower() + name[1:]


def caveats(items, lines, window_end):
    """What the data says against moving all of it, wherever it goes, [{about, text}]: deliveries at risk that are
    promised only for after the damp window, and lots that can no longer ship."""
    out, trucks = [], {}
    for line in lines:
        if line['atRisk']:
            trucks[line['shipmentUid']] = line.get('committed') or ''
    early = sorted({indoor.local_time(c).date() for c in trucks.values() if c and weather.to_time(c) >= weather.to_time(window_end)})
    if early:
        n = sum(1 for c in trucks.values() if c and weather.to_time(c) >= weather.to_time(window_end))
        who = ('The delivery is' if len(trucks) == 1 else f"{n} of the {len(trucks)} deliveries {'is' if n == 1 else 'are'}" if n < len(trucks)
               else 'Both deliveries are' if n == 2 else f'All {n} deliveries are')
        # "17 and 18 Dec", "30 Dec and 2 Jan"
        days = [f"{d.day}" if i + 1 < len(early) and early[i + 1].month == d.month else f"{d.day} {d:%b}" for i, d in enumerate(early)]
        when = ' and '.join([', '.join(days[:-1]), days[-1]]) if len(days) > 1 else days[0]
        out.append({'about': 'deliveries', 'text': f"{who} early (promised for {when}): after the damp air {'it needs' if n == 1 else 'they need'} no place."})
    for item in items:
        if item['kind'] == 'lot' and item['expiryStatus'] == 'TooSoonToShip':
            out.append({'about': 'expiry', 'text': f"{item['quantity']:,.0f} {item['productName']} can no longer ship."})
    return out


def options(plan, found, doors, lines, zones, peaks, safe_zone, against):
    """The options for the shift lead, numbered A, B, C, the recommended one first.

    doors:   hguard_indoor.door_measure() output or None
    against: caveats() output
    Returns [{optionNumber, optionName, description, feasibility, recommended, timeImpact, costImpact, action, facts, why,
    but}]; action is move, cover or none. facts, why and but are the sentences on the page: the option in figures, why
    it is the better one (the recommended option only), and what speaks against it. description is the whole text for
    SCO, which keeps 512 characters, so the order in which the climate room is filled comes last. A moving option
    also has zone, peak, places (the free positions it takes) and free (how many there are).
    """
    advice, other, out = recommend(plan, found), found['other'], []
    names = {z['zoneId']: label(z['name']) for z in zones}
    left, kept, room = plan['freeAfter'], len(found['alsoKept']), plan['freeBefore']
    more = count(kept, 'more lot') + ' arriving then'

    def moving(kind, zone, items, peak, free, why, objections):
        best = advice == kind
        return {'optionName': f"Move {goods(items)} to {names[zone]}", 'feasibility': 3, 'recommended': int(best),
                'timeImpact': MINUTES_PER_LOT * len(items), 'costImpact': 0, 'action': 'move', 'zone': zone, 'peak': peak,
                'places': len(items), 'free': free, 'facts': f"Peaks at {peak:g} %, takes {len(items)} of {free} free places.",
                'why': f"Better: {why}." if best else '', 'but': 'Against it: ' + ' '.join(objections) if objections else ''}

    if plan['protect']:
        if not plan['uncovered'] and kept <= left:
            why = 'the driest place, and ' + (f"{count(left, 'place')} {'stays' if left == 1 else 'stay'} free for {more}" if kept
                                              else 'no other lot needs it in these hours')
        elif other:
            why = f"{names[other['zoneId']]} would stay only {other['margin']:g} points below the limit"
        else:
            why = 'no other zone below the limit has room for everything'
        objections = []
        if kept > left:
            objections.append(f"{'only ' + count(left, 'place') if left else 'no place'} {'is' if left < 2 else 'are'} left for {count(kept, 'more lot')} "
                              f"that {'arrives' if kept == 1 else 'arrive'} then and {'is' if kept == 1 else 'are'} kept there.")
        if plan['uncovered']:
            objections.append(f"{len(plan['uncovered'])} more do not fit and stay covered at the dock.")
        expired = found['expired']
        if expired['lots']:
            objections.append(f"{count(expired['lots'], 'expired lot')} {'blocks a place' if expired['lots'] == 1 else 'block places'} there.")
        if not objections and other:
            objections.append(f"{names[other['zoneId']]} would do too.")
        option = moving('climate', safe_zone, plan['protect'], peaks[safe_zone]['peak'], room, why, objections)
        option['feasibility'] = 2 if plan['uncovered'] else 3
        out.append(option)
    if other:
        why = f"{other['margin']:g} points below the limit, and the climate room "
        why += ('has no free place' if not plan['protect'] else f"has only {count(room, 'free place')}" if plan['uncovered']
                else f"keeps its {count(room, 'free place')} for {more}")
        objections = []
        if safe_zone in peaks:
            objections.append(f"{other['peak'] - peaks[safe_zone]['peak']:.1f} points damper than the climate room.")
        if other['margin'] < MARGIN:
            objections.append(f"Only {other['margin']:g} points below the limit.")
        out.append(moving('other', other['zoneId'], plan['protect'] + plan['uncovered'], other['peak'], other['free'], why, objections))
    cover = {'optionName': 'Cover them in place, open the doors less', 'feasibility': 2, 'recommended': int(advice == 'cover'), 'timeImpact': 15,
             'costImpact': 0, 'action': 'cover', 'facts': '', 'why': '', 'but': ''}
    if doors:
        hours = ' to '.join(indoor.local_time(doors[k]).strftime('%H:%M') for k in ('from', 'to'))
        cover['facts'] = (f"With the dock doors open at most {doors['minutes']} instead of {doors['instead']} minutes an hour from {hours}, nothing has to "
                          f"move: by our example model, {doors['zoneId']} then peaks at {doors['peak']:g} %.")
        trucks = len({line['shipmentUid'] for line in lines})
        if trucks:
            cover['but'] = f"Against it: {count(trucks, 'truck')} {'wants' if trucks == 1 else 'want'} the doors then."
    out.append(cover)
    if not other:
        out.append({'optionName': 'No action', 'feasibility': 3, 'recommended': 0, 'timeImpact': 0, 'costImpact': 0, 'action': 'none',
                    'facts': '', 'why': '', 'but': 'Against it: the goods may take up moisture.'})
    out.sort(key=lambda o: -o['recommended'])
    for number, option in zip('ABC', out):
        option['optionNumber'] = number
        if option['action'] == 'move':
            text = [f"Use {option['places']} of the {option['free']} free positions of {names[option['zone']]} "
                    f"(modelled at {option['peak']:g} % at most)."]
        elif option['action'] == 'cover':
            text = ['Keep the lots where they are, cover them and the delivered pallets with film, and keep the dock doors closed '
                    'between trucks.', option['facts']]
        else:
            text = ['Accept the risk.']
        text += [option['why'], option['but']] + [c['text'] for c in against if option['recommended']]
        if option.get('zone') == safe_zone:
            order = (f"{i}. {item['productName']} ({'lot in ' + item['fromZone'] if item['kind'] == 'lot' else 'delivery'})"
                     for i, item in enumerate(plan['protect'], 1))
            text.append('Order: ' + '; '.join(order) + '.')
        option['description'] = ' '.join(x for x in text if x)
    return out


def at_stake(items, prices):
    """What the goods cost: units times the average purchase price of the product, {value, currency}. None when
    nothing is at risk, when a price is missing, or when the prices are in different currencies."""
    used = [prices.get(i['productId']) for i in items]
    if not used or None in used or len({p['currency'] for p in used}) > 1:
        return None
    return {'value': round(sum(float(i['quantity']) * float(p['price']) for i, p in zip(items, used)), 2), 'currency': used[0]['currency']}


def advise(data):
    """What the shift lead is told about a damp window, from one object with everything it rests on:

    {plan: protection_plan() output, lots: every lot in stock, atRisk: exposure() output, lines: inbound() output,
    products, zones, peaks, outdoor: [{time, rh}], readings: indoor_series() output, window: {start, end},
    safeZone, limitAt: local text of the hour of the first risk, prices: {productId: {price, currency}}}

    Returns {options, caveats, places, doors, atStake, recommendation, subject, deliveriesAtRiskIfLocal}.
    """
    plan, lines, window = data['plan'], data['lines'], data['window']
    items = plan['protect'] + plan['uncovered']
    in_danger = data['atRisk'] + [line for line in lines if line['atRisk']]
    found = places(plan, lines, data['lots'], data['products'], data['zones'], data['peaks'], data['safeZone'])
    doors = indoor.door_measure(in_danger, data['zones'], data['outdoor'], data['readings'], window['start'], window['end'])
    against = caveats(items, lines, window['end'])
    choice = options(plan, found, doors, lines, data['zones'], data['peaks'], data['safeZone'], against) if in_danger else []
    best = next((o for o in choice if o['recommended'] and o['action'] == 'move'), None)
    if best:
        text = f"{best['optionName']} before {data['limitAt']} ({best['places']} of {best['free']} free places)."
        if best['places'] < len(items):
            text += f" {len(items) - best['places']} more do not fit: cover them."
    else:
        text = ('Cover the pallets and keep' if items else 'Keep') + ' the dock doors closed between trucks.'
    # a delivery that has been given a safe place is no longer at stake
    stake = [item for item in in_danger if not item.get('receivingZone')]
    return {'options': choice, 'caveats': against, 'places': found, 'doors': doors, 'atStake': at_stake(stake, data['prices']),
            'recommendation': text, 'subject': label(best['optionName']) if best else 'cover the pallets',
            'deliveriesAtRiskIfLocal': len({line['shipmentUid'] for line in lines if line['atRiskIfLocal']})}
