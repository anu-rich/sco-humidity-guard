// Humidity Guard page. Reads the application's REST API (same web application, same login).
// The page has three cards (warning, at risk, decision) under a strip that shows how far SCO is with the
// issue of this damp night; everything else is in closed sections below the chart.
'use strict';

// A random id of this browser. In a public demo (setting VISITORS) it stands for the visitor's own copy of the warehouse;
// in a normal installation the server ignores it.
const visitor = (() => {
  const key = 'humidity-guard-visitor';
  let id = '';
  try { id = localStorage.getItem(key) || ''; } catch (e) { /* a browser that keeps nothing: the id lasts as long as the page */ }
  if (!/^[0-9a-f]{32}$/.test(id)) {
    id = Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, '0')).join('');
    try { localStorage.setItem(key, id); } catch (e) { /* see above */ }
  }
  return id;
})();

const api = (path, options) => fetch('../api/v1/' + path, Object.assign({ credentials: 'same-origin', headers: { 'Content-Type': 'application/json', 'X-Humidity-Guard-Visitor': visitor } }, options || {}))
  .then((r) => r.text().then((text) => {
    let body = {};
    try { body = text ? JSON.parse(text) : {}; } catch (e) { body = { error: { message: text } }; }
    if (!r.ok) throw new Error((body.error && body.error.message) || r.status + ' ' + r.statusText);
    return body;
  }));

const $ = (id) => document.getElementById(id);
const fmt = new Intl.NumberFormat('en-US');
const money = new Intl.NumberFormat('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const esc = (s) => String(s === undefined || s === null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const count = (n, one, many) => fmt.format(n) + ' ' + (n === 1 ? one : many || one + 's');

// Writes HTML only when it has changed, so that a refresh never takes a button away from under the pointer.
const written = new WeakMap();
function put(el, html) {
  if (written.get(el) === html) return;
  written.set(el, html);
  el.innerHTML = html;
}

let state = null;
let phase = { name: 'quiet', issue: null };
let deciding = null;
let lastClock = '';

// ---- errors ------------------------------------------------------------------------------------------

let keepErrorUntil = 0;
// The answer to a click stays for a while; an error of the page's own refresh goes away with the next good one.
function showError(e, clicked) {
  const p = $('error');
  if (!e && Date.now() < keepErrorUntil) return;
  if (e && clicked) keepErrorUntil = Date.now() + 20000;
  p.textContent = e ? String(e.message || e) : '';
  p.hidden = !e;
}

function clearError() {
  keepErrorUntil = 0;
  showError(null);
}

// ---- times: SCO gives UTC, the page shows US Eastern Standard Time -------------------------------------

const DAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const HOUR = 3600000;
const est = (utc) => new Date(Date.parse(utc) - 5 * HOUR);
const hourText = (utc) => String(est(utc).getUTCHours()).padStart(2, '0') + ':00';
const dayTime = (utc) => DAYS[est(utc).getUTCDay()] + ' ' + hourText(utc);
const longTime = (utc) => DAYS[est(utc).getUTCDay()] + ' ' + est(utc).getUTCDate() + ' ' + MONTHS[est(utc).getUTCMonth()] + ', ' + hourText(utc);
const shortTime = (utc) => (utc ? DAYS[est(utc).getUTCDay()].slice(0, 3) + ' ' + est(utc).getUTCDate() + ' ' + MONTHS[est(utc).getUTCMonth()].slice(0, 3) + ' ' + hourText(utc) : '');
const addHours = (utc, hours) => new Date(Date.parse(utc) + hours * HOUR).toISOString().slice(0, 13) + ':00:00Z';

// ---- where SCO is with this damp night -----------------------------------------------------------------

// The steps of the strip per phase: done, now, skip (not needed) or '' (not yet).
const STEPS = {
  quiet: ['', '', '', '', ''],
  opening: ['now', '', '', '', ''],
  analysing: ['done', 'now', '', '', ''],
  nothing: ['done', 'done', 'skip', 'skip', ''],
  asking: ['done', 'done', 'now', '', ''],
  acting: ['done', 'done', 'done', 'now', ''],
  closed: ['done', 'done', 'done', 'done', 'done'],
  expiring: ['done', 'done', 'skip', 'skip', 'now'],
  expired: ['done', 'done', 'skip', 'skip', 'done'],
};
const STEP_TEXT = { done: ' (done)', now: ' (now)', skip: ' (not needed)' };
// Phases that end by SCO's own work: the page shows a running clock and looks more often.
const WAITING = ['opening', 'analysing', 'acting', 'expiring'];

function phaseOf(s) {
  const windowUid = (s.window && s.window.uid) || '';
  let issue = s.issue && s.issue.uid ? s.issue : null;
  // SCO's latest issue can belong to an earlier damp window: after "Start again", or in another mode
  if (issue && windowUid && issue.impactedObjectId !== windowUid) issue = null;
  if (issue && !windowUid && s.clock.mode !== 'replay' && issue.status === 'closed') issue = null;
  if (!issue) return { name: windowUid && s.window.status === 'Ahead' ? 'opening' : 'quiet', issue: null };
  const analysis = issue.latestAnalysis || {}, note = issue.note || {}, task = issue.task || {};
  const option = (deciding && deciding.uid === issue.uid && deciding.option) || note.decision || task.action || '';
  if (issue.status === 'closed') return { name: issue.resolutionType === 'noLongerValid' ? 'expired' : 'closed', issue: issue, option: option };
  if (option || task.complete) return { name: 'acting', issue: issue, option: option };
  if (!windowUid) return { name: 'expiring', issue: issue };
  if (analysis.status === 'workflow' && task.id) return { name: 'asking', issue: issue };
  if (note.analysis && note.analysis.options && !note.analysis.options.length) return { name: 'nothing', issue: issue };
  return { name: 'analysing', issue: issue };
}

// Whether an option moves lots: then it names the zone (in an issue opened by version 1.1.0, option A moves them).
const movesLots = (option) => {
  const chosen = ((((phase.issue || {}).note || {}).analysis || {}).options || []).find((o) => o.optionNumber === option) || {};
  return chosen.action ? !!chosen.zone : option === 'A';
};

let since = { key: '', at: 0 };
function renderSteps(s) {
  const steps = STEPS[phase.name === 'closed' && !phase.option ? 'expired' : phase.name].slice();
  if (steps[2] === 'skip' && phase.issue && phase.issue.task && phase.issue.task.id) steps[2] = 'done'; // asked, not answered
  if (phase.option && !movesLots(phase.option)) {
    steps[3] = 'skip';
    if (phase.name === 'acting') steps[4] = 'now';
  }
  $('steps').querySelectorAll('li').forEach((li, i) => {
    li.className = steps[i];
    if (steps[i] === 'now') li.setAttribute('aria-current', 'step'); else li.removeAttribute('aria-current');
    let text = li.querySelector('.sr');
    if (!text) { text = document.createElement('span'); text.className = 'sr'; li.appendChild(text); }
    text.textContent = STEP_TEXT[steps[i]] || '';
  });
  // the running clock counts from the moment this page saw SCO start to work
  const uid = (s.window && s.window.uid) || '';
  const key = phase.name === 'opening' || phase.name === 'analysing' ? 'open ' + uid : phase.name + ' ' + uid;
  if (since.key !== key) since = { key: key, at: Date.now() };
}

function tick() {
  const seconds = Math.max(0, Math.floor((Date.now() - since.at) / 1000));
  document.querySelectorAll('.elapsed').forEach((el) => { el.textContent = Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0'); });
}

const clockIcon = '<svg class="ticker" viewBox="0 0 24 24" width="26" height="26" aria-hidden="true"><circle cx="12" cy="12" r="10"/><path d="M12 12V5.5"/></svg>';
const waitHtml = (title, text) => '<div class="wait">' + clockIcon + '<p><strong>' + title + '</strong> <span class="elapsed" aria-hidden="true"></span><br><span class="muted small">' + text + '</span></p></div>';

// ---- header and replay controls ------------------------------------------------------------------------

// What was changed in the weather data, and the credits its sources ask for, per mode.
const CREDITS = {
  replay: ' Hourly values of 4–5 December 2016 from the historical weather API, played unchanged on other dates. ' +
    'Contains modified Copernicus Climate Change Service information 2026. Neither the European Commission nor ECMWF ' +
    'is responsible for any use that may be made of the Copernicus information or data it contains.',
  fixture: ' Forecast recorded on 2026-12-01 at 10:00 UTC. Second source: US National Weather Service, recorded the same hour ' +
    'and trimmed to the humidity, temperature and dew point layers (public domain).',
  live: ' Second source: US National Weather Service (public domain).',
};

function renderHeader(s) {
  const site = s.site || {}, c = s.clock;
  $('site').textContent = [site.name, [site.city, site.state].filter(Boolean).join(', ')].filter(Boolean).join(' · ');
  $('mode').textContent = c.mode;
  $('clock').textContent = longTime(c.now);
  const utc = c.now.replace('T', ' ').replace(':00:00Z', ':00 UTC');
  $('clock').title = utc;
  $('clockutc').textContent = '(' + utc + ')';
  $('replaybar').hidden = c.mode !== 'replay';
  $('replaytext').textContent = c.mode === 'live' ? 'The weather now: Open-Meteo, with the US National Weather Service as second source.' : 'A forecast recorded on 1 December 2026; the clock stands at that hour.';
  if (c.replay) {
    const start = est(c.replay.start);
    $('replaytext').textContent = 'A real damp December night at this warehouse (Open-Meteo, 4–5 December 2016), replayed on the ' +
      (c.replay.start.slice(0, 10) === '2026-12-14' ? 'contest weekend.' : 'night of ' + DAYS[start.getUTCDay()] + ' ' + start.getUTCDate() + ' ' + MONTHS[start.getUTCMonth()] + '.');
    document.querySelectorAll('#replaybar button[data-local]').forEach((b) => b.setAttribute('aria-pressed', String(replayTime(b.dataset.local) === c.now)));
  }
  document.querySelectorAll('.credit-extra').forEach((el) => { el.textContent = CREDITS[c.mode] || ''; });
  // all copies of the warehouse are taken: the only case in which visitors of a public demo meet
  $('shared').hidden = !site.shared;
  // the raw data of a copy: the same addresses, only with its site or the visitor's id
  if (site.copy) {
    document.querySelectorAll('#inside a[data-site]').forEach((a) => { a.href = a.dataset.site + encodeURIComponent(site.uid); });
    document.querySelectorAll('#inside a[href^="../api/"]').forEach((a) => { a.href = a.getAttribute('href').split('?')[0] + '?visitor=' + visitor; });
  }
}

// data-local counts hours from Sunday 00:00 local time; the first replay hour is Sunday 18:00
const replayTime = (local) => addHours(state.clock.replay.first, Number(local) - 18);

// ---- card 1: the warning -------------------------------------------------------------------------------

function renderOutlook(s) {
  const o = s.outlook || {}, w = o.window, level = o.level || 'unknown', now = s.clock.now;
  $('level').textContent = level;
  $('level').className = 'level level-' + level.toLowerCase();
  let text = 'No damp air ahead.', facts = '';
  if (w) {
    const sameDay = dayTime(w.start).split(' ')[0] === dayTime(w.end).split(' ')[0];
    text = now >= w.start ? 'Damp air until ' + dayTime(w.end) + '.' : 'Damp air from ' + dayTime(w.start) + ' to ' + (sameDay ? hourText(w.end) : dayTime(w.end)) + '.';
    facts = 'Outdoor humidity peaks at ' + w.peak + ' %: ' + count(w.hours, 'hour') + ' at or above 85 %.';
  } else if (o.dampHoursAhead) {
    text = 'No damp window ahead.';
    facts = count(o.dampHoursAhead, 'damp hour') + ' in the next 24, but never 6 in a row.';
  }
  const a = s.assessment || {}, hours = distinct((a.deliveries || []).map((d) => d.eta)), trucks = [];
  if (a.deliveriesDue) {
    trucks.push(count(a.deliveriesDue, 'supplier delivery is', 'supplier deliveries are') + ' due to arrive ' +
      (hours.length === 1 ? 'on ' + dayTime(hours[0]).replace(' ', ' at ') : 'in these hours') + ', ' + (a.lateDeliveries || 'none') + ' of them later than promised.');
    // the contest's dataset has the same time for every truck
    trucks.push('The dataset says 09:00 without a time zone, and SCO reads it as UTC. Read as local time, ' +
      (a.deliveriesAtRiskIfLocal ? count(a.deliveriesAtRiskIfLocal, 'delivery', 'deliveries') : 'no delivery') + ' would be at risk.');
  }
  $('windowtext').textContent = text;
  $('windowfacts').textContent = facts.replace(/ %/g, '\u00a0%');
  $('windowtrucks').textContent = trucks.join(' ');
  $('sourcenote').hidden = !o.note;
  $('sourcenote').textContent = o.note || '';
}

// ---- card 2: what is at risk ---------------------------------------------------------------------------

function zoneName(s, id) {
  const zone = (s.zones || []).find((z) => z.zoneId === id);
  if (!zone) return 'zone ' + id;
  const name = zone.name.charAt(0).toLowerCase() + zone.name.slice(1);
  return name.split(' ').pop() === id ? name : name + ' ' + id;
}

const distinct = (list) => list.filter((x, i) => list.indexOf(x) === i);

function renderRisk(s) {
  const a = s.assessment || {}, lots = a.lots || [], moved = s.movedForDamp || [];
  const lines = (a.deliveries || []).filter((d) => d.atRisk);
  const open = lines.filter((d) => !d.receivingZone);
  const shipments = distinct(open.map((d) => d.shipmentUid)).length;
  const titles = [];
  if (lots.length) titles.push(count(lots.length, 'lot'));
  if (shipments) titles.push(count(shipments, 'delivery', 'deliveries'));
  $('risk').textContent = titles.join(' and ') || 'Nothing';
  $('risk').className = titles.length ? 'level-high' : 'level-normal';
  $('stake').textContent = titles.length && a.atStake ? a.atStake.currency + '\u00a0' + money.format(a.atStake.value) + ' at cost' : '';
  $('early').textContent = open.length ? (a.caveats || []).filter((c) => c.about === 'deliveries').map((c) => c.text).join(' ') : '';

  let html = '';
  const day = a.windowDate ? ' on ' + DAYS[new Date(a.windowDate + 'T00:00:00Z').getUTCDay()] : '';
  distinct(lots.map((l) => l.zoneId)).forEach((zone) => {
    html += '<tr><th scope="col">Lots in ' + esc(zoneName(s, zone)) + '</th><th scope="col" class="num">Units</th><th scope="col">Shelf life' + day + '</th></tr>';
    lots.filter((l) => l.zoneId === zone).forEach((l) => {
      html += '<tr><td title="Lot ' + esc(l.uid) + '">' + esc(l.productName) + '</td><td class="num">' + fmt.format(l.quantity) + '</td><td>' +
        (l.daysLeft === null || l.daysLeft === undefined || l.daysLeft === '' ? '' : esc(count(l.daysLeft, 'day'))) +
        (l.expiryStatus === 'TooSoonToShip' ? ', <span class="note">cannot ship</span>' : l.expiryStatus === 'Expired' ? ', <span class="note">expired</span>' : '') + '</td></tr>';
    });
  });
  distinct(open.map((d) => d.eta)).forEach((eta) => {
    html += '<tr><th scope="col">Arriving ' + esc(dayTime(eta)) + '</th><th scope="col" class="num">Units</th><th scope="col">Supplier</th></tr>';
    open.filter((d) => d.eta === eta).forEach((d) => {
      html += '<tr><td title="Delivery ' + esc(d.shipmentUid) + '">' + esc(d.productName) + '</td><td class="num">' + fmt.format(d.quantity) + '</td><td>' + esc(d.supplierName) +
        (d.hoursLate > 0 ? ', <span class="note">' + esc(lateText(d.hoursLate)) + '</span>' : '') + '</td></tr>';
    });
  });
  if (!titles.length && moved.length) {
    // where the decision has put the lots, in the order of the issue's analysis
    const before = ((phase.issue && phase.issue.note && phase.issue.note.analysis) || {}).lots || [];
    const place = (m) => before.findIndex((l) => l.uid === m.uid);
    html = '<tr><th scope="col">Now in ' + esc(zoneName(s, moved[0].to)) + '</th><th scope="col" class="num">Units</th><th scope="col">Moved from</th></tr>' +
      moved.slice().sort((x, y) => place(x) - place(y)).map((m) => {
        const lot = before[place(m)];
        return '<tr><td title="Lot ' + esc(m.uid) + '">' + esc(lot ? lot.productName : m.record) + '</td><td class="num">' + (lot ? fmt.format(lot.quantity) : '') + '</td><td>' + esc(m.from) + '</td></tr>';
      }).join('');
  }
  put($('risks'), html ? '<tbody>' + html + '</tbody>' : '');

  const why = [];
  distinct(lots.map((l) => l.zoneId)).forEach((zone) => {
    const here = lots.filter((l) => l.zoneId === zone), first = here.map((l) => l.reachesAt).filter(Boolean).sort()[0];
    why.push((first ? 'From ' + dayTime(first) + ', with' : 'With') + ' the dock doors open, ' + zone + ' is modelled to pass their limit of ' +
      Math.min.apply(null, here.map((l) => l.criticalRh)) + ' % and reach ' + here[0].zonePeak + ' %.');
  });
  if (!lots.length && open.length) why.push('Goods-in zone ' + open[0].zoneId + ' is modelled at ' + open[0].zoneRh + ' % when they arrive; their limit is ' + open[0].criticalRh + ' %.');
  if (!titles.length) {
    const sent = distinct(lines.map((d) => d.shipmentUid)).length;
    if (sent) why.push(count(sent, 'delivery', 'deliveries') + ' will be received in ' + zoneName(s, lines[0].receivingZone) + '.');
    if (!moved.length && !sent) why.push(a.window && a.window.start ? 'No lot or delivery meets air above its limit.' : 'No damp window ahead.');
  }
  if (titles.length) why.push('Storage zones, limits and indoor humidity are our own example data.');
  $('riskwhy').textContent = why.join(' ').replace(/ %/g, '\u00a0%');
}

// ---- card 3: the decision ------------------------------------------------------------------------------

function optionsHtml(i) {
  const full = (i.note && i.note.analysis) || {};
  // the full texts of the options (SCO's scenario records keep them cut to their field lengths)
  const options = (full.options && full.options.length ? full.options : (i.latestAnalysis || {}).scenarios) || [];
  // the sentences come from python/hguard_plan.py: the option in figures, why it is better, what speaks against it
  const words = (text) => esc(text).replace(/ %/g, '&nbsp;%').replace(/^Better:/, '<b class="for">Better:</b>').replace(/^Against it:/, '<b class="note">Against&nbsp;it:</b>');
  return '<div class="options">' + options.map((o) => {
    const n = esc(o.optionNumber), said = [o.facts, o.why, o.but].filter(Boolean).map(words).join(' ');
    const name = o.recommended ? o.optionName : o.optionName.replace(/^Move .* to /, 'Move them to ');
    const button = '<button type="button" class="decide" data-option="' + n + '">' + (o.recommended ? 'Shift lead: choose ' : 'Choose ') + n + '</button>';
    const text = '<p><strong>' + n + '. ' + esc(name).replace(/ (\S+)$/, '&nbsp;$1') + '</strong>' + (o.recommended ? ' <span class="chip chip-closed">recommended</span>' : '') +
      (said ? '<br><span class="muted small">' + said + '</span>' : '') + '</p>';
    return '<div class="option' + (o.recommended ? ' recommended' : '') + '" title="' + esc(o.description) + '">' + (o.recommended ? text + button : button + text) + '</div>';
  }).join('') + '</div>';
}

function decisionHtml(s) {
  const i = phase.issue, note = (i && i.note) || {}, closed = '<p><span class="chip chip-closed">closed by SCO</span></p>';
  const moved = (s.movedForDamp || []).length, ahead = s.outlook && s.outlook.window;
  switch (phase.name) {
    case 'opening':
      return waitHtml('SCO opens the issue', 'Its own task looks at the damp window now. If it is busy, its next round comes within a minute.');
    case 'analysing':
      return waitHtml('SCO has opened the issue', 'Its analysis works out what is at risk, then SCO asks the shift lead.');
    case 'asking':
      return optionsHtml(i);
    case 'acting':
      return waitHtml('Option ' + esc(phase.option) + ' chosen', movesLots(phase.option)
        ? 'SCO moves the lots through its Data API and closes the issue.' : 'SCO records the decision and closes the issue.');
    case 'expiring':
      return waitHtml('The damp air has passed, nobody answered', 'SCO closes the issue by itself. If its task is busy, the next round comes within a minute.');
    case 'expired':
      return closed + '<p><strong>Closed by itself.</strong> The damp air had passed and nobody had answered.</p>';
    case 'closed':
      if (!phase.option) return closed + '<p>Closed in SCO without a decision on this page. ' + esc(i.resolutionNote) + '</p>';
      return closed + '<p><strong>Option ' + esc(phase.option) + ' carried out.</strong> ' + esc(note.outcome) + '</p>' +
        '<p class="muted small">' + (note.decidedBy ? 'Decided by ' + esc(note.decidedBy) + ', the night shift lead. ' : '') +
        (movesLots(phase.option) ? 'Every move, with user and reason, is in the <a href="#fieldhistory">field history</a>.' : '') +
        (moved && ahead ? ' The lots can go back when the damp air has passed.' : '') + '</p>';
    case 'nothing':
      return '<p>Nothing is at risk, so nobody has to decide. SCO closes the issue when the damp air has passed.</p>';
    default:
      return '<p class="muted">' + (ahead
        ? 'Nothing to decide yet. SCO opens the issue three hours before the damp air: ' + esc(dayTime(addHours(s.outlook.window.start, -3))) + '.'
        : 'Nothing to decide. SCO opens an issue when 6 or more damp hours in a row are under way or start within 3 hours.') + '</p>';
  }
}

function renderMoved(s) {
  const moved = s.movedForDamp || [], ahead = s.outlook && s.outlook.window;
  // the first lot whose old zone is modelled to reach its limit again soon
  const next = moved.filter((m) => m.again).sort((x, y) => (x.again.at < y.again.at ? -1 : 1))[0];
  put($('moved'), moved.length && !ahead
    ? '<p><strong>The air is dry again' + (next ? ', until ' + esc(dayTime(next.again.at)) : '') + '.</strong> ' +
      (next ? 'Then ' + esc(next.from) + ' is modelled to pass the limit of ' + esc(next.again.limit) + '&nbsp;% once more (' + esc(next.again.peak) + '&nbsp;%). ' +
        (next.again.dampHours < 6 ? 'SCO will open no issue for it: ' + (next.again.dampHours ? 'only ' + count(next.again.dampHours, 'damp hour') + ' in a row' : 'no damp hour outdoors') + ', and it takes 6. ' : '') +
        'Move back only what is picked before that:' : 'These lots can go back:') +
      '</p><ul class="movedlist">' + moved.map((m) => '<li><span>' + esc(m.record).replace(/, lot (\w+)$/, ' <span class="muted">$1</span>') +
      (m.expiryStatus === 'TooSoonToShip' || m.expiryStatus === 'Expired' ? ' <span class="note">cannot ship</span>' : '') +
      '</span> <button type="button" class="moveback" data-uid="' + esc(m.uid) + '" data-zone="' + esc(m.from) + '">Move back to ' + esc(m.from) + '</button></li>').join('') + '</ul>'
    : '');
}

// ---- closed sections: the issue in SCO ------------------------------------------------------------------

function chip(status, resolution) {
  const cls = status === 'closed' ? 'closed' : (status === 'open' ? 'open' : 'workflow');
  return '<span class="chip chip-' + cls + '">' + esc(status) + (resolution ? ' · ' + esc(resolution) : '') + '</span>';
}

function renderFacts(s) {
  const i = s.issue;
  if (!i || !i.uid) {
    put($('issuefacts'), '<p class="muted">No issue yet.</p>');
    return;
  }
  const a = i.latestAnalysis || {}, note = i.note || {}, task = i.task || {}, full = note.analysis || {};
  const row = (name, html) => (html ? '<dt>' + name + '</dt><dd>' + html + '</dd>' : '');
  put($('issuefacts'), '<p>' + chip(i.status, i.resolutionType) + ' <span class="mono small">' + esc(i.uid) + '</span>' + (phase.issue ? '' : ' <span class="muted small">of an earlier damp window</span>') + '</p>' +
    '<p>' + esc(i.description) + '</p><dl class="facts">' +
    row('Damp window', '<span class="mono small">' + esc(i.impactedObjectId) + '</span>') +
    row('Analysis', esc(a.status || 'waiting for SCO') + (a.processName ? ' (' + esc(a.processName) + ')' : '')) +
    row('Severity / urgency', a.severity ? esc(a.severity) + ' / ' + esc(a.urgency) + ' (scale 1 to 3)' : '') +
    row('Why', esc(full.rootCause)) +
    row('Impact', esc(full.impact)) +
    (full.options || []).map((o) => row('Option ' + esc(o.optionNumber), '<strong>' + esc(o.optionName) + '.</strong> ' + esc(o.description))).join('') +
    row('Workflow task', task.id ? esc(task.id) + ' for role “' + esc(task.role) + '”: ' + esc(task.status) + (task.action ? ', answer ' + esc(task.action) : '') : '') +
    row('Outcome', esc(note.outcome)) +
    row('Resolution note', esc(i.resolutionNote)) + '</dl>');
}

function renderHistory(s) {
  const rows = (s.issues || []).map((i) => '<tr><td>' + esc(i.created) + '</td><td class="mono small">' + esc(i.window) + '</td><td>' + chip(i.status) + '</td><td>' +
    esc(i.resolutionType || '') + '</td><td class="num">' + esc(i.severity || '') + '</td><td class="num">' + esc(i.urgency || '') + '</td></tr>');
  put($('history'), rows.length ? rows.join('') : '<tr><td colspan="6" class="muted">None yet.</td></tr>');
}

// ---- closed sections: the full tables --------------------------------------------------------------------

function expiryCell(l) {
  if (l.expiryStatus === 'TooSoonToShip') return '<span class="chip chip-open">' + esc(l.daysLeft) + ' days: too soon to ship</span>';
  if (l.expiryStatus === 'Expired') return '<span class="chip chip-bad">expired</span>';
  if (l.daysLeft === null || l.daysLeft === undefined || l.daysLeft === '') return '<span class="muted">no date</span>';
  return esc(l.daysLeft) + ' days';
}

function renderLots(s) {
  const a = s.assessment || {};
  const rows = (a.lots || []).map((l) => '<tr><td>' + esc(l.productName) + '</td><td class="mono">' + esc(l.uid.slice(0, 8)) + '</td><td>' + esc(l.zoneId) +
    '</td><td class="num">' + fmt.format(l.quantity) + '</td><td class="num">' + esc(l.zonePeak) + ' %</td><td class="num">' + esc(l.criticalRh) + ' %</td><td>' +
    expiryCell(l) + '</td></tr>');
  put($('lots'), rows.length ? rows.join('') : '<tr><td colspan="7" class="muted">No lot at risk in the current picture.</td></tr>');
  $('expirynote').textContent = a.windowDate
    ? 'Expiry counted on ' + a.windowDate + ', the date of the damp window: lots with 21 days or fewer left are too soon to ship to stores. ' +
      'Climate-room positions go first to goods that can still ship; expired lots get none.'
    : '';
}

function lateText(hours) {
  if (!hours) return 'on time';
  return hours >= 24 ? 'late, ' + count(Math.round(hours / 24), 'day') : 'late, ' + hours + ' h';
}

function renderDeliveries(s) {
  const a = s.assessment || {}, lines = a.deliveries || [];
  const shipments = distinct(lines.map((d) => d.shipmentUid)).length;
  const late = distinct(lines.filter((d) => d.hoursLate > 0).map((d) => d.shipmentUid)).length;
  const risky = lines.filter((d) => d.atRisk).length;
  $('deliveriesnote').textContent = a.window && a.window.start
    ? count(shipments, 'SCO supply shipment') + ' due to arrive at the DC during the rest of the damp window, unloaded in goods-in zone ' + (a.goodsInZone || '?') +
      '. The dataset gives every truck the same time, 09:00 without a time zone; SCO reads it as UTC, and this table shows it in EST. ' + count(risky, 'line') + ' at risk; ' + count(late, 'delivery', 'deliveries') + ' later than promised (the committed date).'
    : 'No damp window ahead.';
  const rows = lines.map((d) => '<tr' + (d.atRisk ? ' class="risk"' : '') + '><td>' + esc(shortTime(d.eta)) + '</td><td>' + esc(d.supplierName) + '</td><td>' +
    (d.hoursLate > 0 ? '<span class="chip chip-open">' + esc(lateText(d.hoursLate)) + '</span>' : 'on time') + '</td><td>' + esc(d.productName) + '</td><td class="num">' +
    fmt.format(d.quantity) + '</td><td class="num">' + (d.zoneRh === null || d.zoneRh === undefined ? '' : esc(d.zoneRh) + ' %') + '</td><td class="num">' +
    (d.criticalRh === null || d.criticalRh === undefined ? '' : esc(d.criticalRh) + ' %') + '</td><td>' + (d.receivingZone ? '<strong>' + esc(d.receivingZone) + '</strong>' : (d.atRisk ? '<span class="muted">at risk</span>' : '')) + '</td></tr>');
  put($('deliveries'), rows.length ? rows.join('') : '<tr><td colspan="8" class="muted">No supplier delivery is due to arrive during the damp window.</td></tr>');
}

const KEYS = { D1: 'd1', D2: 'd2', C: 'zc' };
const colorOf = (zone) => 'var(--' + (KEYS[zone] || 'rack') + ')';

function renderZones(s) {
  const peaks = (s.assessment && s.assessment.zonePeaks) || {};
  put($('zones'), (s.zones || []).map((z) => '<tr><td><span class="key" style="background:' + colorOf(z.zoneId) + '"></span>' +
    esc(z.zoneId) + ' ' + esc(z.name) + (peaks[z.zoneId] ? ' <span class="muted small">peak ' + esc(peaks[z.zoneId].peak) + ' %</span>' : '') +
    '</td><td class="num">' + esc(z.draftFactor) + '</td><td class="num">' + esc(z.lots) + '</td><td class="num">' + esc(z.free) + '</td></tr>').join(''));
}

// ---- the chart -------------------------------------------------------------------------------------------

let chartData = null;

// The limit of the goods at risk, also after they have been moved (from the issue's analysis).
function goodsLimit() {
  const a = (state && state.assessment) || {}, full = (phase.issue && phase.issue.note && phase.issue.note.analysis) || {};
  const limits = (a.lots && a.lots.length ? a.lots : full.lots || []).map((l) => l.criticalRh).filter(Boolean);
  return limits.length ? Math.min.apply(null, limits) : 0;
}

// The width of an axis label in the font the reader has.
function labelWidth(words) {
  const pen = document.createElement('canvas').getContext('2d');
  pen.font = '600 11.5px ' + getComputedStyle(document.body).fontFamily;
  return pen.measureText(words).width;
}

function renderChart(series) {
  chartData = series;
  const box = $('chart'), limit = goodsLimit(), now = series.now || '';
  const limitText = 'limit of the goods ' + limit + ' %', dampText = 'damp from 85 %';
  const W = Math.max(300, box.clientWidth), H = 200, narrow = W < 620, L = narrow ? 46 : Math.ceil(labelWidth(limit ? limitText : dampText)) + 12, R = 14, T = 8, B = 26;
  const t0 = Date.parse(series.from), t1 = Date.parse(series.to);
  const x = (t) => L + (Date.parse(t) - t0) / (t1 - t0) * (W - L - R);
  const y = (v) => T + (100 - Math.max(30, v)) / 70 * (H - T - B);
  const line = (points, color, width) => (points && points.length ? '<polyline fill="none" stroke="' + color + '" stroke-width="' + width + '" stroke-linejoin="round" stroke-linecap="round" points="' +
    points.map((p) => x(p.time).toFixed(1) + ',' + y(p.rh).toFixed(1)).join(' ') + '"/>' : '');
  const text = (tx, ty, anchor, cls, words) => '<text x="' + tx.toFixed(1) + '" y="' + ty.toFixed(1) + '" text-anchor="' + anchor + '" class="' + cls + '">' + esc(words) + '</text>';
  let svg = '<svg viewBox="0 0 ' + W + ' ' + H + '" width="' + W + '" height="' + H + '" xmlns="http://www.w3.org/2000/svg">';
  if (series.window && series.window.start) {
    const xs = Math.max(L, x(series.window.start)), xe = Math.min(W - R, x(series.window.end));
    if (xe > xs) {
      svg += '<rect x="' + xs.toFixed(1) + '" y="' + T + '" width="' + (xe - xs).toFixed(1) + '" height="' + (H - T - B) + '" fill="var(--window)"/>';
      if (xe - xs > 70) svg += text((xs + xe) / 2, H - B - 6, 'middle', 'axis', 'damp air');
    }
  }
  [40, 60, 100].filter((v) => v !== limit).forEach((v) => {
    svg += '<line x1="' + L + '" x2="' + (W - R) + '" y1="' + y(v).toFixed(1) + '" y2="' + y(v).toFixed(1) + '" class="grid-line"/>' + text(L - 8, y(v) + 4, 'end', 'axis', v + ' %');
  });
  [[85, dampText], [limit, limitText]].filter((r) => r[0]).forEach((r) => {
    svg += '<line x1="' + L + '" x2="' + (W - R) + '" y1="' + y(r[0]).toFixed(1) + '" y2="' + y(r[0]).toFixed(1) + '" class="ref-line"/>' +
      text(L - 8, y(r[0]) + 4, 'end', 'axis strong', narrow ? r[0] + ' %' : r[1]);
  });
  for (let h = 0; h <= (t1 - t0) / HOUR; h += 6) {
    if (narrow && h !== 12 && h !== 24) continue;
    const t = addHours(series.from, h), anchor = x(t) > W - R - 40 ? 'end' : (x(t) < L + 30 ? 'start' : 'middle');
    svg += text(x(t), H - 8, anchor, t === now ? 'axis strong' : 'axis', DAYS[est(t).getUTCDay()].slice(0, 3) + ' ' + hourText(t) + (t === now ? ', now' : ''));
  }
  if (now) svg += '<line x1="' + x(now).toFixed(1) + '" x2="' + x(now).toFixed(1) + '" y1="' + T + '" y2="' + (H - B) + '" class="now-line"/>';
  const zones = Object.keys(series.zones || {}).sort((a, b) => (KEYS[a] ? 1 : 0) - (KEYS[b] ? 1 : 0));
  zones.forEach((z) => { svg += line(series.zones[z], colorOf(z), KEYS[z] ? 2 : 1.5); });
  svg += line(series.compare, 'var(--rack)', 1.5) + line(series.outdoor, 'var(--outdoor)', 2);
  // one direct label: the highest indoor value of the damp window
  let top = null;
  zones.forEach((z) => (series.zones[z] || []).forEach((p) => {
    if (series.window && p.time >= series.window.start && p.time < series.window.end && (!top || p.rh > top.rh)) top = { rh: p.rh, time: p.time, zone: z };
  }));
  if (top) svg += '<circle cx="' + x(top.time).toFixed(1) + '" cy="' + y(top.rh).toFixed(1) + '" r="4.5" class="dot" fill="' + colorOf(top.zone) + '"/>' + text(x(top.time), y(top.rh) - 9, 'middle', 'axis strong', top.zone + ' ' + top.rh + ' %');
  box.innerHTML = svg + '</svg><div class="cross" hidden></div><div class="tip" hidden></div>';

  const names = {}, items = [['outdoors', 'var(--outdoor)']];
  zones.forEach((z) => { names[z] = zoneName(state, z); });
  Object.keys(KEYS).filter((z) => names[z]).forEach((z) => items.push([names[z], colorOf(z)]));
  const racks = zones.filter((z) => !KEYS[z]);
  if (racks.length) items.push(['racks ' + racks.join(', '), 'var(--rack)']);
  if ((series.compare || []).length) items.push(['outdoors, second source', 'var(--rack)']);
  put($('legend'), items.map((i) => '<span><span class="key" style="background:' + i[1] + '"></span>' + esc(i[0]) + '</span>').join(''));

  // the readout: every series at the hour under the pointer
  const rows = [['outdoors', 'var(--outdoor)', series.outdoor || []]].concat(zones.map((z) => [names[z], colorOf(z), series.zones[z]]));
  const tip = box.querySelector('.tip'), cross = box.querySelector('.cross');
  box.onpointerleave = () => { tip.hidden = cross.hidden = true; };
  box.onpointermove = (e) => {
    const left = e.clientX - box.getBoundingClientRect().left;
    const hour = Math.round((left - L) / (W - L - R) * (t1 - t0) / HOUR);
    if (hour < 0 || hour > (t1 - t0) / HOUR) return box.onpointerleave();
    const t = addHours(series.from, hour);
    const values = rows.map((r) => [r[0], r[1], r[2].find((p) => p.time === t)]).filter((r) => r[2]).sort((a, b) => b[2].rh - a[2].rh);
    if (!values.length) return box.onpointerleave();
    tip.innerHTML = '<strong>' + esc(dayTime(t)) + '</strong>' + values.map((v) => '<br><span class="key" style="background:' + v[1] + '"></span><b>' + esc(v[2].rh) + ' %</b> ' + esc(v[0])).join('');
    tip.hidden = cross.hidden = false;
    cross.style.cssText = 'left:' + x(t) + 'px;top:' + T + 'px;height:' + (H - T - B) + 'px';
    tip.style.left = Math.min(W - tip.offsetWidth - 4, Math.max(0, x(t) < W / 2 ? x(t) + 12 : x(t) - tip.offsetWidth - 12)) + 'px';
    return null;
  };
}

// ---- closed sections: field history -----------------------------------------------------------------------

const auditFilter = { uid: '', label: '' };

function renderAudit(data) {
  const select = $('auditfield'), fields = data.fields || [], current = select.value;
  put(select, '<option value="">all watched fields</option>' + fields.filter((f) => f.enabled).map((f) =>
    '<option value="' + esc(f.object + '.' + f.field) + '">' + esc(f.label) + '</option>').join(''));
  select.value = current;
  put($('watches'), fields.map((f) => '<li><label><input type="checkbox" data-object="' + esc(f.object) + '" data-field="' + esc(f.field) + '"' +
    (f.enabled ? ' checked' : '') + '> ' + esc(f.label) + ' <span class="mono muted">' + esc(f.object + '.' + f.field) + '</span>' +
    (f.available ? '' : ' <span class="muted">(not in the data model yet)</span>') + '</label></li>').join(''));
  put($('auditfilter'), auditFilter.uid ? 'Showing ' + esc(auditFilter.label) + ' <button type="button" id="auditall">Show all</button>' : 'Click a record to see its history.');
  $('showsetuplabel').textContent = 'show the ' + fmt.format(data.setupEntries || 0) + ' initial values from the own dataset';
  const rows = (data.changes || []).map((c) => '<tr' + (c.detected ? ' class="outside"' : '') + '><td class="small when">' + esc((c.changedAt || '').slice(5, 16).replace('-', '/')) +
    (c.clockAt ? '<br><span class="muted">clock ' + esc(shortTime(c.clockAt).replace(/ \d+ [A-Z][a-z]{2} /, ' ')) + '</span>' : '') + '</td><td><a href="#" class="record" data-uid="' + esc(c.uid) +
    '" data-label="' + esc(c.record) + '">' + esc(c.record) + '</a></td><td>' + esc(c.fieldLabel) + '</td><td>' + (c.from === '' ? '<span class="muted">none</span>' : esc(c.from)) +
    '</td><td>' + (c.to === '' ? '<span class="muted">none</span>' : '<strong>' + esc(c.to) + '</strong>') + '</td><td>' + (c.changedBy ? esc(c.changedBy) : '<em class="muted">unknown</em>') +
    '</td><td class="small">' + esc(c.channel) + '</td><td class="small">' + esc(c.reason) + (c.issueUid ? '<br><span class="muted">SCO issue ' + esc(c.issueUid.slice(0, 8)) +
    (c.decision ? ', option ' + esc(c.decision) : '') + '</span>' : '') + '</td></tr>');
  put($('audit'), rows.length ? rows.join('') : '<tr><td colspan="8" class="muted">No change recorded since the setup.</td></tr>');
}

function refreshAudit() {
  const q = [], field = $('auditfield').value;
  if (field) q.push('object=' + encodeURIComponent(field.split('.')[0]), 'field=' + encodeURIComponent(field.split('.')[1]));
  if (auditFilter.uid) q.push('uid=' + encodeURIComponent(auditFilter.uid));
  // a record's own history always starts with its initial value; the general list leaves those out unless asked
  if (!auditFilter.uid && !$('showsetup').checked) q.push('hideSetup=1');
  q.push('limit=' + (auditFilter.uid ? 100 : 30));
  return api('audit/changes?' + q.join('&')).then(renderAudit).catch(showError);
}

function watchField(object, field, enabled) {
  return api('audit/fields', { method: 'PUT', body: JSON.stringify({ object: object, field: field, enabled: enabled }) })
    .then(() => { clearError(); return refreshAudit(); })
    .catch((e) => { showError(e, true); written.delete($('watches')); return refreshAudit(); });
}

// ---- closed sections: the weather feed ----------------------------------------------------------------------

function renderSource(s) {
  const o = s.outlook || {}, kpi = s.kpis && s.kpis.HGuardDampHoursAhead, has = kpi !== '' && kpi !== undefined;
  $('damphours').textContent = (has ? kpi : o.dampHoursAhead) + ' h' + (has ? ' (SCO KPI)' : '');
  $('source').textContent = o.source || '';
  $('endpoint').textContent = o.endpoint || '';
}

function renderFeed(f) {
  const p = f.polls || {}, issues = f.issues || [], open = issues.find((i) => i.uid === f.openIssue);
  put($('feedstatus'), (p.streak
    ? '<span class="chip chip-bad">' + esc(count(p.streak, 'poll')) + ' in a row without the first weather source</span> '
    : '<span class="chip chip-closed">feed OK</span> ') +
    esc(p.firstSourceAnswered + ' of ' + p.count + ' polls in the last ' + f.hours + ' h got their first source. ') +
    (open ? '<strong>SCO issue ' + esc(open.uid) + ' is open:</strong> ' + esc(open.description)
      : (issues.length ? 'Last feed issue in SCO: ' + esc(issues[0].uid) + ', ' + esc(issues[0].status) + (issues[0].resolutionType ? ' · ' + esc(issues[0].resolutionType) : '') + '.'
        : 'No feed issue in SCO. One opens after ' + esc(f.threshold) + ' polls in a row without the first source.')));
  const errors = f.errors || [], hosts = f.hosts || [];
  put($('feederrors'), errors.length ? errors.slice(0, 8).map((e) => '<tr><td class="small">' + esc(e.host) + '</td><td class="mono small" title="' + esc(e.example) + '">' +
    esc(e.pattern) + '</td><td class="num">' + esc(e.count) + '</td><td class="small when">' + esc((e.last || '').slice(5, 16).replace('-', '/')) + '</td></tr>').join('')
    : '<tr><td colspan="4" class="muted">No error in the last ' + esc(f.hours) + ' h.</td></tr>');
  put($('feedhosts'), hosts.length ? hosts.map((h) => '<tr><td class="small">' + esc(h.host) + '</td><td class="num">' + esc(h.calls) + '</td><td class="num">' +
    (h.errors ? '<strong>' + esc(h.errors) + '</strong>' : '0') + '</td></tr>').join('') : '<tr><td colspan="3" class="muted">No calls yet.</td></tr>');
  $('drillbar').hidden = !!(state && state.clock && state.clock.mode === 'live');
}

const refreshFeed = () => api('feed').then(renderFeed).catch(showError);

// ---- refresh ---------------------------------------------------------------------------------------------------

// Answers can arrive out of order: an older picture never replaces a newer one.
let asked = 0, shown = 0;
function show(ticket, s) {
  if (ticket < shown) return false;
  shown = ticket;
  state = s;
  const before = phase.name;
  phase = phaseOf(s);
  renderHeader(s);
  renderSteps(s);
  renderOutlook(s);
  renderRisk(s);
  put($('issue'), decisionHtml(s));
  renderMoved(s);
  renderFacts(s);
  renderHistory(s);
  renderLots(s);
  renderDeliveries(s);
  renderZones(s);
  renderSource(s);
  tick();
  const key = [s.clock.mode, s.clock.now, goodsLimit()].join(' ');
  if (key !== lastClock) {
    lastClock = key;
    api('humidity/series').then(renderChart).catch(showError);
  }
  return before !== phase.name;
}

let timer = 0, round = 0;
function refresh(everything) {
  const ticket = ++asked;
  return api('humidity/').then((s) => {
    const moved = show(ticket, s);
    showError(null);
    return moved || everything ? Promise.all([refreshAudit(), refreshFeed()]) : null;
  }).catch(showError);
}

// Every ten seconds; every second while SCO is at work, then with the history and the feed every fifth time.
function loop() {
  const busy = WAITING.indexOf(phase.name) >= 0;
  round += 1;
  clearTimeout(timer);
  timer = setTimeout(() => refresh(!busy || round % 5 === 0).then(loop), busy ? 1000 : 10000);
}

// ---- what people click ------------------------------------------------------------------------------------------

function act(work) {
  clearTimeout(timer); // the page's own refresh must not overtake the click's answer
  document.body.classList.add('busy');
  clearError();
  return work().catch((e) => showError(e, true)).then(() => { document.body.classList.remove('busy'); loop(); });
}

const post = (path, body) => api(path, { method: 'POST', body: JSON.stringify(body || {}) });

function replay(body) {
  return act(() => {
    const ticket = ++asked;
    return post('humidity/replay', body).then((s) => { show(ticket, s); return refreshAudit(); });
  });
}

function decide(uid, option) {
  deciding = { uid: uid, option: option };
  show(++asked, state);
  return act(() => post('humidity/issues/' + encodeURIComponent(uid) + '/decision', { option: option })
    .catch((e) => { deciding = null; show(++asked, state); throw e; })
    .then(() => { deciding = null; return refresh(true); }));
}

function moveBack(uid, zone) {
  return act(() => post('humidity/lots/' + encodeURIComponent(uid) + '/zone', { zone: zone, reason: 'Damp air has passed: back to ' + zone + ' for picking.' })
    .then(() => refresh(true)));
}

const feedDrill = (path, body) => act(() => post(path, body).then((f) => { renderFeed(f); return refresh(true); }));

$('replaybar').addEventListener('click', (e) => {
  const b = e.target.closest('button');
  if (!b || !state) return;
  if (b.dataset.reset) replay({ reset: true });
  else if (b.dataset.hours) replay({ hours: Number(b.dataset.hours) });
  else if (b.dataset.local && state.clock.replay) replay({ to: replayTime(b.dataset.local) });
});
$('issue').addEventListener('click', (e) => {
  const b = e.target.closest('button.decide');
  if (b && phase.issue && !deciding) decide(phase.issue.uid, b.dataset.option);
});
$('moved').addEventListener('click', (e) => {
  const b = e.target.closest('button.moveback');
  if (b) moveBack(b.dataset.uid, b.dataset.zone);
});
$('audit').addEventListener('click', (e) => {
  const a = e.target.closest('a.record');
  if (!a) return;
  e.preventDefault();
  auditFilter.uid = a.dataset.uid;
  auditFilter.label = a.dataset.label;
  refreshAudit();
});
$('auditfilter').addEventListener('click', (e) => {
  if (!e.target.closest('#auditall')) return;
  auditFilter.uid = auditFilter.label = '';
  refreshAudit();
});
$('watches').addEventListener('change', (e) => watchField(e.target.dataset.object, e.target.dataset.field, e.target.checked));
$('watchform').addEventListener('submit', (e) => {
  e.preventDefault();
  watchField($('watchobject').value.trim(), $('watchfield').value.trim(), true).then(() => { $('watchobject').value = $('watchfield').value = ''; });
});
$('auditfield').addEventListener('change', refreshAudit);
$('showsetup').addEventListener('change', refreshAudit);
$('drill').addEventListener('click', () => feedDrill('feed/drill', { polls: 3 }));
$('enddrill').addEventListener('click', () => feedDrill('feed/drill/end'));

// A link to a closed section (#fieldhistory, #scoissue, #tables, #weather, #inside) opens it.
function openSection() {
  const section = /^#[a-z]+$/.test(location.hash) && document.querySelector('details' + location.hash);
  if (!section) return;
  section.open = true;
  section.scrollIntoView({ behavior: 'smooth' });
}
addEventListener('hashchange', openSection);
document.addEventListener('click', (e) => {
  const a = e.target.closest('a[href^="#"]');
  if (a && a.getAttribute('href') === location.hash) openSection(); // a second click on the same link
});
addEventListener('resize', () => { if (chartData) requestAnimationFrame(() => renderChart(chartData)); });
openSection();
setInterval(tick, 1000);
refresh(true).then(loop);
