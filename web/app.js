// Humidity Guard status page. Reads the application's REST API (same web application, same login).
'use strict';

const api = (path, options) => fetch('../api/v1/' + path, Object.assign({ credentials: 'same-origin', headers: { 'Content-Type': 'application/json' } }, options || {}))
  .then((r) => r.text().then((text) => {
    let body = {};
    try { body = text ? JSON.parse(text) : {}; } catch (e) { body = { error: { message: text } }; }
    if (!r.ok) throw new Error((body.error && body.error.message) || r.status + ' ' + r.statusText);
    return body;
  }));

const $ = (id) => document.getElementById(id);
const fmt = new Intl.NumberFormat('en-US');
const esc = (s) => String(s === undefined || s === null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const showError = (e) => { const p = $('error'); p.textContent = String((e && e.message) || e); p.hidden = !e; };
const ZONE_COLORS = { D1: 'var(--d1)', D2: 'var(--d2)', A: 'var(--za)', B: 'var(--zb)', C: 'var(--zc)' };
// What changed in the weather data, and the credits the sources ask for, per mode.
const CREDITS = {
  replay: 'Hourly values of 4–5 Dec 2016 from the historical weather API, played unchanged on other dates. ' +
    'Contains modified Copernicus Climate Change Service information 2026. Neither the European Commission nor ECMWF ' +
    'is responsible for any use that may be made of the Copernicus information or data it contains.',
  fixture: 'Forecast recorded on 2026-12-01 at 10:00 UTC. Second source: US National Weather Service, recorded the same hour ' +
    'and trimmed to the humidity, temperature and dew point layers (public domain).',
  live: 'Second source: US National Weather Service (public domain).',
};
let state = null;
let lastClock = '';

function hoursFrom(text, hours) {
  const d = new Date(text);
  d.setUTCHours(d.getUTCHours() + hours);
  return d.toISOString().slice(0, 13) + ':00:00Z';
}

function renderHeader(s) {
  const site = s.site || {};
  $('site').textContent = [site.name, [site.city, site.state].filter(Boolean).join(', ')].filter(Boolean).join(' · ');
  const c = s.clock;
  $('mode').textContent = c.mode;
  $('mode').className = 'badge mode-' + c.mode;
  $('clock').textContent = c.local + ' (EST)';
  $('clockutc').textContent = c.now.replace('T', ' ').replace(':00:00Z', ':00 UTC');
  const bar = $('replaybar');
  bar.hidden = c.mode !== 'replay';
  if (c.replay) {
    $('replaytext').textContent = 'Replay of the humid, rainy night of 4–5 Dec 2016 at the DC (about 5.5 mm of rain; Open-Meteo historical weather API), played on the night after Sunday ' +
      c.replay.startLocal.split(' ').slice(1, 3).join(' ') + ': ' + c.replay.firstLocal + ' to ' + c.replay.lastLocal + '.';
  }
  document.querySelectorAll('.credit-extra').forEach((el) => { el.textContent = ' ' + (CREDITS[c.mode] || ''); });
}

function renderOutlook(s) {
  const o = s.outlook || {};
  const level = o.level || 'unknown';
  $('level').textContent = level;
  $('level').className = 'level level-' + level.toLowerCase();
  const w = o.window;
  $('windowtext').textContent = w
    ? 'Damp window: ' + w.hours + ' h at or above 85 % from ' + w.startLocal + ' to ' + w.endLocal.split(' ').pop() + ' (peak ' + w.peak + ' %).'
    : 'No damp window in the forecast.';
  const kpi = s.kpis && s.kpis.HGuardDampHoursAhead;
  $('damphours').textContent = (kpi === '' || kpi === undefined ? o.dampHoursAhead : kpi) + ' h' + (kpi !== '' && kpi !== undefined ? ' (SCO KPI)' : '');
  $('source').textContent = o.source || '';
  $('endpoint').textContent = o.endpoint ? o.endpoint.replace(/\?.*$/, '') : '';
  $('endpoint').title = o.endpoint || '';
  $('sourcenote').hidden = !o.note;
  $('sourcenote').textContent = o.note || '';
}

function chip(status, resolution) {
  const cls = status === 'closed' ? 'closed' : (status === 'open' ? 'open' : 'workflow');
  return '<span class="chip chip-' + cls + '">' + esc(status) + (resolution ? ' · ' + esc(resolution) : '') + '</span>';
}

function renderIssue(s) {
  const i = s.issue;
  const box = $('issue');
  if (!i || !i.uid) {
    box.innerHTML = '<p class="muted">No issue yet. SCO’s per-minute task opens one when a damp window is due within 3 hours.</p>';
    return;
  }
  const a = i.latestAnalysis || {};
  const note = i.note || {};
  const task = i.task || {};
  let html = '<p>' + chip(i.status, i.resolutionType) + ' <span class="muted small">' + esc(i.uid) + '</span></p>';
  html += '<p>' + esc(i.description) + '</p>';
  html += '<dl class="facts">';
  html += '<dt>Damp window</dt><dd>' + esc(i.impactedObjectId) + '</dd>';
  html += '<dt>Analysis</dt><dd>' + esc(a.status || 'waiting for SCO') + (a.processName ? ' (' + esc(a.processName) + ')' : '') + '</dd>';
  if (a.severity) html += '<dt>Severity / urgency</dt><dd>' + esc(a.severity) + ' / ' + esc(a.urgency) + ' (scale 1 to 3)</dd>';
  html += '</dl>';
  const full = note.analysis || {};
  if (full.rootCause) html += '<p><strong>Why:</strong> ' + esc(full.rootCause) + '</p>';
  if (full.impact) html += '<p><strong>Impact:</strong> ' + esc(full.impact) + '</p>';
  // the full texts of the options (SCO's scenario records keep them cut to their field lengths)
  const scenarios = (full.options && full.options.length ? full.options : a.scenarios) || [];
  const canAnswer = a.status === 'workflow' && i.status !== 'closed' && !task.complete;
  if (scenarios.length) {
    html += '<div class="options">';
    scenarios.forEach((o) => {
      html += '<div class="option' + (o.recommended ? ' recommended' : '') + '"><strong>' + esc(o.optionNumber) + '. ' + esc(o.optionName) + '</strong>' +
        (o.recommended ? ' <span class="chip chip-open">recommended</span>' : '') + '<br><span class="small">' + esc(o.description) + '</span>' +
        (canAnswer ? '<br><button type="button" class="decide" data-option="' + esc(o.optionNumber) + '">Shift lead: choose ' + esc(o.optionNumber) + '</button>' : '') + '</div>';
    });
    html += '</div>';
  }
  if (task.id) {
    html += '<p class="small">Workflow task ' + esc(task.id) + ' for role “' + esc(task.role) + '”: ' + esc(task.status) +
      (task.action ? ', answer ' + esc(task.action) : '') + '.</p>';
  } else if (a.status && a.status !== 'workflow' && i.status !== 'closed') {
    html += '<p class="small muted">Waiting for SCO to register the workflow task (its per-minute task does this).</p>';
  }
  if (note.outcome) html += '<p><strong>Outcome:</strong> ' + esc(note.outcome) + '</p>';
  if (i.resolutionNote) html += '<p class="small">Resolution note in SCO: ' + esc(i.resolutionNote) + '</p>';
  box.innerHTML = html;
  box.querySelectorAll('button.decide').forEach((b) => b.addEventListener('click', () => decide(i.uid, b.dataset.option)));
}

function expiryCell(l) {
  if (l.expiryStatus === 'TooSoonToShip') return '<span class="chip chip-open">' + esc(l.daysLeft) + ' days: too soon to ship</span>';
  if (l.expiryStatus === 'Expired') return '<span class="chip chip-bad">expired</span>';
  if (l.daysLeft === null || l.daysLeft === undefined || l.daysLeft === '') return '<span class="muted">no date</span>';
  return esc(l.daysLeft) + ' days';
}

function renderLots(s) {
  const a = s.assessment || {};
  const lots = a.lots || [];
  const rows = lots.map((l) => '<tr><td>' + esc(l.productName) + '</td><td class="mono">' + esc(l.uid.slice(0, 8)) + '</td><td>' + esc(l.zoneId) +
    '</td><td class="num">' + fmt.format(l.quantity) + '</td><td class="num">' + esc(l.zonePeak) + ' %</td><td class="num">' + esc(l.criticalRh) + ' %</td><td>' +
    expiryCell(l) + '</td></tr>');
  $('lots').innerHTML = rows.length ? rows.join('') : '<tr><td colspan="7" class="muted">No lot at risk in the current picture.</td></tr>';
  $('expirynote').textContent = a.windowDate
    ? 'Expiry counted on ' + a.windowDate + ', the date of the damp window: lots with 21 days or fewer left are too soon to ship to stores. ' +
      'Climate-room positions go first to goods that can still ship; expired lots get none.'
    : '';
}

function localText(utc) {
  if (!utc) return '';
  const d = new Date(Date.parse(utc) - 5 * 3600000);
  return ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'][d.getUTCDay()] + ' ' + d.getUTCDate() + ' ' +
    ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.getUTCMonth()] + ' ' +
    String(d.getUTCHours()).padStart(2, '0') + ':00';
}

function lateText(hours) {
  if (!hours) return 'on time';
  return hours >= 24 ? 'late, ' + Math.round(hours / 24) + ' day' + (Math.round(hours / 24) === 1 ? '' : 's') : 'late, ' + hours + ' h';
}

function renderDeliveries(s) {
  const a = s.assessment || {};
  const lines = a.deliveries || [];
  const shipments = new Set(lines.map((d) => d.shipmentUid));
  const late = new Set(lines.filter((d) => d.hoursLate > 0).map((d) => d.shipmentUid));
  const risky = lines.filter((d) => d.atRisk).length;
  $('deliveriesnote').textContent = a.window && a.window.start
    ? shipments.size + ' SCO supply shipment' + (shipments.size === 1 ? '' : 's') + ' due at the DC during the rest of the damp window (times from SCO, shown in EST), unloaded in goods-in zone ' +
      (a.goodsInZone || '?') + '. ' + risky + ' line' + (risky === 1 ? '' : 's') + ' at risk; ' + late.size + ' deliver' + (late.size === 1 ? 'y' : 'ies') + ' late against the committed date.'
    : 'No damp window ahead.';
  const rows = lines.map((d) => '<tr' + (d.atRisk ? ' class="risk"' : '') + '><td>' + esc(localText(d.eta)) + '</td><td>' + esc(d.supplierName) + '</td><td>' +
    (d.hoursLate > 0 ? '<span class="chip chip-open">' + esc(lateText(d.hoursLate)) + '</span>' : 'on time') + '</td><td>' + esc(d.productName) + '</td><td class="num">' +
    fmt.format(d.quantity) + '</td><td class="num">' + (d.zoneRh === null || d.zoneRh === undefined ? '' : esc(d.zoneRh) + ' %') + '</td><td class="num">' +
    (d.criticalRh === null || d.criticalRh === undefined ? '' : esc(d.criticalRh) + ' %') + '</td><td>' + (d.receivingZone ? '<strong>' + esc(d.receivingZone) + '</strong>' : (d.atRisk ? '<span class="muted">at risk</span>' : '')) + '</td></tr>');
  $('deliveries').innerHTML = rows.length ? rows.join('') : '<tr><td colspan="8" class="muted">No supplier delivery is due during the damp window.</td></tr>';
}

function renderZones(s) {
  const peaks = (s.assessment && s.assessment.zonePeaks) || {};
  $('zones').innerHTML = (s.zones || []).map((z) => '<tr><td><span class="swatch" style="background:' + (ZONE_COLORS[z.zoneId] || 'gray') + '"></span>' +
    esc(z.zoneId) + ' ' + esc(z.name) + (peaks[z.zoneId] ? ' <span class="muted small">peak ' + peaks[z.zoneId].peak + ' %</span>' : '') +
    '</td><td class="num">' + esc(z.draftFactor) + '</td><td class="num">' + esc(z.lots) + '</td><td class="num">' + esc(z.free) + '</td></tr>').join('');
}

function renderHistory(s) {
  const rows = (s.issues || []).map((i) => '<tr><td>' + esc(i.created) + '</td><td class="mono small">' + esc(i.window) + '</td><td>' + chip(i.status) + '</td><td>' +
    esc(i.resolutionType || '') + '</td><td class="num">' + esc(i.severity || '') + '</td><td class="num">' + esc(i.urgency || '') + '</td></tr>');
  $('history').innerHTML = rows.length ? rows.join('') : '<tr><td colspan="6" class="muted">None yet.</td></tr>';
}

function renderChart(series) {
  const W = 900, H = 300, L = 40, R = 10, T = 10, B = 30;
  const t0 = Date.parse(series.from), t1 = Date.parse(series.to);
  const x = (t) => L + (Date.parse(t) - t0) / (t1 - t0) * (W - L - R);
  const y = (v) => T + (100 - v) / (100 - 30) * (H - T - B);
  const line = (points, color, dash) => points.length ? '<polyline fill="none" stroke="' + color + '" stroke-width="2"' + (dash ? ' stroke-dasharray="4 3"' : '') +
    ' points="' + points.map((p) => x(p.time).toFixed(1) + ',' + y(Math.max(30, p.rh)).toFixed(1)).join(' ') + '"/>' : '';
  let svg = '<svg viewBox="0 0 ' + W + ' ' + H + '" preserveAspectRatio="none" xmlns="http://www.w3.org/2000/svg">';
  if (series.window && series.window.start) {
    const xs = Math.max(L, x(series.window.start)), xe = Math.min(W - R, x(series.window.end));
    if (xe > xs) svg += '<rect x="' + xs + '" y="' + T + '" width="' + (xe - xs) + '" height="' + (H - T - B) + '" fill="var(--window)"/>';
  }
  [40, 60, 85, 100].forEach((v) => {
    svg += '<line x1="' + L + '" x2="' + (W - R) + '" y1="' + y(v) + '" y2="' + y(v) + '" stroke="var(--line)"' + (v === 85 ? ' stroke-dasharray="6 4"' : '') + '/>';
    svg += '<text x="4" y="' + (y(v) + 4) + '" class="axis">' + v + '%</text>';
  });
  for (let h = 0; h <= (t1 - t0) / 3600000; h += 6) {
    const t = hoursFrom(series.from, h);
    const local = new Date(Date.parse(t) - 5 * 3600000);
    const anchor = x(t) > W - R - 40 ? 'end' : (x(t) < L + 40 ? 'start' : 'middle');
    svg += '<text x="' + x(t) + '" y="' + (H - 8) + '" class="axis" text-anchor="' + anchor + '">' + ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'][local.getUTCDay()] + ' ' +
      String(local.getUTCHours()).padStart(2, '0') + ':00</text>';
  }
  svg += line(series.outdoor || [], 'var(--outdoor)');
  svg += line(series.compare || [], 'var(--compare)', true);
  Object.keys(series.zones || {}).forEach((z) => { svg += line(series.zones[z], ZONE_COLORS[z] || 'gray'); });
  if (series.now) svg += '<line x1="' + x(series.now) + '" x2="' + x(series.now) + '" y1="' + T + '" y2="' + (H - B) + '" stroke="var(--fg)" stroke-width="1.5"/>';
  svg += '</svg>';
  $('chart').innerHTML = svg;
  const items = [['Outdoor', 'var(--outdoor)']];
  if ((series.compare || []).length) items.push(['Outdoor, NWS (second source)', 'var(--compare)']);
  Object.keys(series.zones || {}).forEach((z) => items.push(['Zone ' + z, ZONE_COLORS[z] || 'gray']));
  $('legend').innerHTML = items.map((i) => '<span><span class="swatch" style="background:' + i[1] + '"></span>' + esc(i[0]) + '</span>').join(' ') +
    ' <span class="muted small">Shaded: damp window. Vertical line: clock. Dashed: 85 %.</span>';
}

let auditFilter = { field: '', uid: '', label: '' };

function renderMoved(s) {
  const moved = s.movedForDamp || [];
  const damp = s.outlook && s.outlook.level === 'High';
  $('moved').innerHTML = moved.length
    ? '<p><strong>Moved for damp air:</strong></p><ul class="movedlist">' + moved.map((m) => '<li>' + esc(m.record) + ': ' + esc(m.from) + ' &rarr; ' + esc(m.to) +
      ' <button type="button" class="moveback" data-uid="' + esc(m.uid) + '" data-zone="' + esc(m.from) + '"' + (damp ? ' disabled title="The damp window is still under way"' : '') +
      '>Move back to ' + esc(m.from) + '</button></li>').join('') + '</ul>'
    : '';
  $('moved').querySelectorAll('button.moveback').forEach((b) => b.addEventListener('click', () => moveBack(b.dataset.uid, b.dataset.zone)));
}

function renderAudit(data) {
  const select = $('auditfield');
  const fields = data.fields || [];
  const current = select.value;
  select.innerHTML = '<option value="">all watched fields</option>' + fields.filter((f) => f.enabled).map((f) =>
    '<option value="' + esc(f.object + '.' + f.field) + '">' + esc(f.label) + '</option>').join('');
  select.value = current;
  $('watches').innerHTML = fields.map((f) => '<li><label><input type="checkbox" data-object="' + esc(f.object) + '" data-field="' + esc(f.field) + '"' +
    (f.enabled ? ' checked' : '') + '> ' + esc(f.label) + ' <span class="mono muted">' + esc(f.object + '.' + f.field) + '</span>' +
    (f.available ? '' : ' <span class="muted">(not in the data model yet)</span>') + '</label></li>').join('');
  $('watches').querySelectorAll('input[type=checkbox]').forEach((c) => c.addEventListener('change', () =>
    api('audit/fields', { method: 'PUT', body: JSON.stringify({ object: c.dataset.object, field: c.dataset.field, enabled: c.checked }) }).then(refreshAudit).catch(showError)));
  $('auditfilter').innerHTML = auditFilter.uid ? 'Showing ' + esc(auditFilter.label) + ' <button type="button" id="auditall">Show all</button>' : 'Click a record to see its history.';
  if ($('auditall')) $('auditall').addEventListener('click', () => { auditFilter.uid = ''; auditFilter.label = ''; refreshAudit(); });
  $('showsetuplabel').textContent = 'show the ' + fmt.format(data.setupEntries || 0) + ' initial values from the own dataset';
  const rows = (data.changes || []).map((c) => '<tr' + (c.detected ? ' class="outside"' : '') + '><td class="small when">' + esc((c.changedAt || '').slice(5, 16).replace('-', '/')) +
    (c.clockAt ? '<br><span class="muted">clock ' + esc(localText(c.clockAt).replace(/ \d+ [A-Z][a-z]{2} /, ' ')) + '</span>' : '') + '</td><td><a href="#" class="record" data-uid="' + esc(c.uid) +
    '" data-label="' + esc(c.record) + '">' + esc(c.record) + '</a></td><td>' + esc(c.fieldLabel) + '</td><td>' + (c.from === '' ? '<span class="muted">none</span>' : esc(c.from)) +
    '</td><td>' + (c.to === '' ? '<span class="muted">none</span>' : '<strong>' + esc(c.to) + '</strong>') + '</td><td>' + (c.changedBy ? esc(c.changedBy) : '<em class="muted">unknown</em>') +
    '</td><td class="small">' + esc(c.channel) + '</td><td class="small">' + esc(c.reason) + (c.issueUid ? '<br><span class="muted">SCO issue ' + esc(c.issueUid.slice(0, 8)) +
    (c.decision ? ', option ' + esc(c.decision) : '') + '</span>' : '') + '</td></tr>');
  $('audit').innerHTML = rows.length ? rows.join('') : '<tr><td colspan="8" class="muted">No change recorded since the setup.</td></tr>';
  $('audit').querySelectorAll('a.record').forEach((a) => a.addEventListener('click', (e) => {
    e.preventDefault();
    auditFilter.uid = a.dataset.uid;
    auditFilter.label = a.dataset.label;
    refreshAudit();
  }));
}

function renderFeed(f) {
  const p = f.polls || {};
  const issues = f.issues || [];
  const open = issues.find((i) => i.uid === f.openIssue);
  $('feedstatus').innerHTML = (p.streak
    ? '<span class="chip chip-bad">' + esc(p.streak) + ' poll' + (p.streak === 1 ? '' : 's') + ' in a row without the first weather source</span> '
    : '<span class="chip chip-closed">feed OK</span> ') +
    esc(p.firstSourceAnswered + ' of ' + p.count + ' polls in the last ' + f.hours + ' h got their first source. ') +
    (open ? '<strong>SCO issue ' + esc(open.uid) + ' is open:</strong> ' + esc(open.description)
      : (issues.length ? 'Last feed issue in SCO: ' + esc(issues[0].uid) + ', ' + esc(issues[0].status) + (issues[0].resolutionType ? ' · ' + esc(issues[0].resolutionType) : '') + '.'
        : 'No feed issue in SCO. One opens after ' + esc(f.threshold) + ' polls in a row without the first source.'));
  const errors = f.errors || [];
  $('feederrors').innerHTML = errors.length ? errors.slice(0, 8).map((e) => '<tr><td class="small">' + esc(e.host) + '</td><td class="mono small" title="' + esc(e.example) + '">' +
    esc(e.pattern) + '</td><td class="num">' + esc(e.count) + '</td><td class="small when">' + esc((e.last || '').slice(5, 16).replace('-', '/')) + '</td></tr>').join('')
    : '<tr><td colspan="4" class="muted">No error in the last ' + esc(f.hours) + ' h.</td></tr>';
  const hosts = f.hosts || [];
  $('feedhosts').innerHTML = hosts.length ? hosts.map((h) => '<tr><td class="small">' + esc(h.host) + '</td><td class="num">' + esc(h.calls) + '</td><td class="num">' +
    (h.errors ? '<strong>' + esc(h.errors) + '</strong>' : '0') + '</td></tr>').join('') : '<tr><td colspan="3" class="muted">No calls yet.</td></tr>';
  $('drillbar').hidden = !!(state && state.clock && state.clock.mode === 'live');
}

function refreshFeed() {
  return api('feed').then(renderFeed).catch(showError);
}

function feedDrill(path, body) {
  document.body.classList.add('busy');
  return api(path, { method: 'POST', body: JSON.stringify(body || {}) })
    .then((f) => { renderFeed(f); return refresh(); })
    .catch(showError)
    .finally(() => document.body.classList.remove('busy'));
}

function refreshAudit() {
  const q = [];
  const field = $('auditfield').value;
  if (field) q.push('object=' + encodeURIComponent(field.split('.')[0]), 'field=' + encodeURIComponent(field.split('.')[1]));
  if (auditFilter.uid) q.push('uid=' + encodeURIComponent(auditFilter.uid));
  // a record's own history always starts with its initial value; the general list leaves those out unless asked
  if (!auditFilter.uid && !$('showsetup').checked) q.push('hideSetup=1');
  q.push('limit=' + (auditFilter.uid ? 100 : 30));
  return api('audit/changes?' + q.join('&')).then(renderAudit).catch(showError);
}

function moveBack(uid, zone) {
  document.body.classList.add('busy');
  return api('humidity/lots/' + encodeURIComponent(uid) + '/zone', { method: 'POST', body: JSON.stringify({ zone: zone, reason: 'Damp air has passed: back to ' + zone + ' for picking.' }) })
    .then(() => refresh())
    .catch(showError)
    .finally(() => document.body.classList.remove('busy'));
}

function render(s) {
  state = s;
  renderHeader(s);
  renderOutlook(s);
  renderIssue(s);
  renderLots(s);
  renderDeliveries(s);
  renderZones(s);
  renderMoved(s);
  renderHistory(s);
  if (s.clock.now !== lastClock) {
    lastClock = s.clock.now;
    api('humidity/series').then(renderChart).catch(showError);
  }
}

function refresh() {
  return api('humidity/').then((s) => { showError(null); render(s); return Promise.all([refreshAudit(), refreshFeed()]); }).catch(showError);
}

function replay(body) {
  document.body.classList.add('busy');
  return api('humidity/replay', { method: 'POST', body: JSON.stringify(body) })
    .then((s) => { showError(null); render(s); return refreshAudit(); })
    .catch(showError)
    .finally(() => document.body.classList.remove('busy'));
}

function decide(uid, option) {
  document.body.classList.add('busy');
  return api('humidity/issues/' + encodeURIComponent(uid) + '/decision', { method: 'POST', body: JSON.stringify({ option: option }) })
    .then(() => refresh())
    .catch(showError)
    .finally(() => document.body.classList.remove('busy'));
}

document.querySelectorAll('#replaybar button').forEach((b) => b.addEventListener('click', () => {
  if (b.dataset.reset) return replay({ reset: true });
  if (b.dataset.hours) return replay({ hours: Number(b.dataset.hours) });
  if (b.dataset.local && state && state.clock.replay) {
    // replay hours are counted from Sunday 00:00 local; the first replay hour is Sunday 18:00
    return replay({ to: hoursFrom(state.clock.replay.first, Number(b.dataset.local) - 18) });
  }
  return null;
}));

$('auditfield').addEventListener('change', refreshAudit);
$('showsetup').addEventListener('change', refreshAudit);
$('drill').addEventListener('click', () => feedDrill('feed/drill', { polls: 3 }));
$('enddrill').addEventListener('click', () => feedDrill('feed/drill/end'));
$('watchform').addEventListener('submit', (e) => {
  e.preventDefault();
  api('audit/fields', { method: 'PUT', body: JSON.stringify({ object: $('watchobject').value.trim(), field: $('watchfield').value.trim(), enabled: true }) })
    .then(() => { $('watchobject').value = ''; $('watchfield').value = ''; showError(null); return refreshAudit(); })
    .catch(showError);
});

refresh();
setInterval(refresh, 10000);
