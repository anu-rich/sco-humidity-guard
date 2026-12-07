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
  const scenarios = a.scenarios || [];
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

function renderLots(s) {
  const lots = (s.assessment && s.assessment.lots) || [];
  const rows = lots.map((l) => '<tr><td>' + esc(l.productName) + '</td><td class="mono">' + esc(l.uid.slice(0, 8)) + '</td><td>' + esc(l.zoneId) +
    '</td><td class="num">' + fmt.format(l.quantity) + '</td><td class="num">' + esc(l.zonePeak) + ' %</td><td class="num">' + esc(l.criticalRh) + ' %</td></tr>');
  $('lots').innerHTML = rows.length ? rows.join('') : '<tr><td colspan="6" class="muted">No lot at risk in the current picture.</td></tr>';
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

function render(s) {
  state = s;
  renderHeader(s);
  renderOutlook(s);
  renderIssue(s);
  renderLots(s);
  renderZones(s);
  renderHistory(s);
  if (s.clock.now !== lastClock) {
    lastClock = s.clock.now;
    api('humidity/series').then(renderChart).catch(showError);
  }
}

function refresh() {
  return api('humidity/').then((s) => { showError(null); render(s); }).catch(showError);
}

function replay(body) {
  document.body.classList.add('busy');
  return api('humidity/replay', { method: 'POST', body: JSON.stringify(body) })
    .then((s) => { showError(null); render(s); })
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

refresh();
setInterval(refresh, 10000);
