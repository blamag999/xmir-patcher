/**
 * Xiaomi CR8806 Cloud Traffic & Status Logger + HTML Dashboard
 * Deploy as Web App: Execute as "Me", Who has access: "Anyone".
 *
 * Tokens are stored in Script Properties (INGEST_TOKEN, VIEW_TOKEN) so they can
 * be rotated independently. Run setupTokens() once in the Apps Script editor,
 * or set them under Project Settings -> Script Properties.
 */

const DEFAULT_INGEST_TOKEN = 'CHANGE_ME_INGEST_SECRET';
const DEFAULT_VIEW_TOKEN   = 'CHANGE_ME_VIEW_SECRET';

const RAW_SHEET = 'RawSamples';
const DAILY_SHEET = 'DailySummary';
const MONTHLY_SHEET = 'MonthlySummary';
const RAW_RETENTION_DAYS = 7;

/**
 * Helper: Run once from the Apps Script editor to store independent tokens in Script Properties.
 */
function setupTokens() {
  const props = PropertiesService.getScriptProperties();
  if (!props.getProperty('INGEST_TOKEN')) props.setProperty('INGEST_TOKEN', DEFAULT_INGEST_TOKEN);
  if (!props.getProperty('VIEW_TOKEN'))   props.setProperty('VIEW_TOKEN', DEFAULT_VIEW_TOKEN);
}

function getToken_(key, fallback) {
  const v = PropertiesService.getScriptProperties().getProperty(key);
  return v || fallback;
}

function ensureSheets_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let raw = ss.getSheetByName(RAW_SHEET);
  if (!raw) {
    raw = ss.insertSheet(RAW_SHEET);
    raw.appendRow(['sample_id', 'boot_id', 'timestamp', 'iso_time', 'day', 'iface', 'rx_bytes', 'tx_bytes', 'cpu', 'ram_pct', 'temp_c', 'uptime', 'clients', 'wan_ip', 'compacted']);
  }
  let daily = ss.getSheetByName(DAILY_SHEET);
  if (!daily) {
    daily = ss.insertSheet(DAILY_SHEET);
    daily.appendRow(['date', 'rx_bytes', 'tx_bytes', 'rx_gb', 'tx_gb', 'total_gb']);
  }
  let monthly = ss.getSheetByName(MONTHLY_SHEET);
  if (!monthly) {
    monthly = ss.insertSheet(MONTHLY_SHEET);
    monthly.appendRow(['month', 'rx_bytes', 'tx_bytes', 'rx_gb', 'tx_gb', 'total_gb']);
  }
  return { ss, raw, daily, monthly };
}

function jsonOut_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj))
    .setMimeType(ContentService.MimeType.JSON);
}

/**
 * Recompute totals for the specified days directly from RawSamples, then update DailySummary & MonthlySummary.
 * Guarantees idempotency even if a previous run failed after writing RawSamples.
 */
function recomputeSummaries_(raw, daily, monthly, affectedDaySet) {
  const days = Object.keys(affectedDaySet);
  if (days.length === 0) return;

  // 1. Aggregate affected days from RawSamples
  const dayTotals = {};
  for (let i = 0; i < days.length; i++) dayTotals[days[i]] = { rx: 0, tx: 0 };

  const rawLast = raw.getLastRow();
  if (rawLast > 1) {
    // Columns: 5=day, 7=rx_bytes, 8=tx_bytes
    const rawData = raw.getRange(2, 5, rawLast - 1, 4).getValues();
    for (let i = 0; i < rawData.length; i++) {
      const d = String(rawData[i][0] || '');
      if (affectedDaySet[d]) {
        dayTotals[d].rx += Math.max(0, Number(rawData[i][2]) || 0);
        dayTotals[d].tx += Math.max(0, Number(rawData[i][3]) || 0);
      }
    }
  }

  // 2. Overwrite affected days in DailySummary
  const dLast = daily.getLastRow();
  const dRowMap = {};
  if (dLast > 1) {
    const dKeys = daily.getRange(2, 1, dLast - 1, 1).getValues();
    for (let i = 0; i < dKeys.length; i++) {
      dRowMap[String(dKeys[i][0])] = i + 2;
    }
  }
  const dAppend = [];
  for (let i = 0; i < days.length; i++) {
    const d = days[i];
    const rx = dayTotals[d].rx;
    const tx = dayTotals[d].tx;
    const rxgb = +(rx / 1073741824).toFixed(3);
    const txgb = +(tx / 1073741824).toFixed(3);
    const tot = +(rxgb + txgb).toFixed(3);
    if (dRowMap[d]) {
      daily.getRange(dRowMap[d], 2, 1, 5).setValues([[rx, tx, rxgb, txgb, tot]]);
    } else {
      dAppend.push([d, rx, tx, rxgb, txgb, tot]);
    }
  }
  if (dAppend.length > 0) {
    daily.getRange(daily.getLastRow() + 1, 1, dAppend.length, 6).setValues(dAppend);
  }

  // 3. Recompute MonthlySummary from DailySummary (single source of truth)
  const monthTotals = {};
  const dLastNow = daily.getLastRow();
  if (dLastNow > 1) {
    const allDays = daily.getRange(2, 1, dLastNow - 1, 3).getValues();
    for (let i = 0; i < allDays.length; i++) {
      const dk = String(allDays[i][0] || '');
      if (dk.length < 7) continue;
      const mk = dk.slice(0, 7);
      if (!monthTotals[mk]) monthTotals[mk] = { rx: 0, tx: 0 };
      monthTotals[mk].rx += Math.max(0, Number(allDays[i][1]) || 0);
      monthTotals[mk].tx += Math.max(0, Number(allDays[i][2]) || 0);
    }
  }

  const mLast = monthly.getLastRow();
  const mRowMap = {};
  if (mLast > 1) {
    const mKeys = monthly.getRange(2, 1, mLast - 1, 1).getValues();
    for (let i = 0; i < mKeys.length; i++) {
      mRowMap[String(mKeys[i][0])] = i + 2;
    }
  }
  const mAppend = [];
  const months = Object.keys(monthTotals).sort();
  for (let i = 0; i < months.length; i++) {
    const m = months[i];
    const rx = monthTotals[m].rx;
    const tx = monthTotals[m].tx;
    const rxgb = +(rx / 1073741824).toFixed(3);
    const txgb = +(tx / 1073741824).toFixed(3);
    const tot = +(rxgb + txgb).toFixed(3);
    if (mRowMap[m]) {
      monthly.getRange(mRowMap[m], 2, 1, 5).setValues([[rx, tx, rxgb, txgb, tot]]);
    } else {
      mAppend.push([m, rx, tx, rxgb, txgb, tot]);
    }
  }
  if (mAppend.length > 0) {
    monthly.getRange(monthly.getLastRow() + 1, 1, mAppend.length, 6).setValues(mAppend);
  }
}

/**
 * Receives batched 5-min samples from CR8806 (authenticated via INGEST_TOKEN).
 * Only returns ok:true AFTER RawSamples, DailySummary, and MonthlySummary are all updated.
 */
function doPost(e) {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(15000)) {
    return jsonOut_({ ok: false, err: 'busy' });
  }
  try {
    const body = JSON.parse((e && e.postData && e.postData.contents) || '{}');
    const ingestToken = getToken_('INGEST_TOKEN', DEFAULT_INGEST_TOKEN);
    if (!body.secret || body.secret !== ingestToken) {
      return jsonOut_({ ok: false, err: 'unauthorized' });
    }
    const samples = Array.isArray(body.samples) ? body.samples : [];
    const { raw, daily, monthly } = ensureSheets_();
    if (samples.length === 0) {
      return jsonOut_({ ok: true, added: 0, acked_ids: [], late_ids: [] });
    }

    const lastPrunedDate = PropertiesService.getScriptProperties().getProperty('LAST_PRUNED_DATE') || '';
    const tz = Session.getScriptTimeZone();

    // Load all existing sample_ids in RawSamples for exact dedup
    const existingIds = new Set();
    const rawLast = raw.getLastRow();
    if (rawLast > 1) {
      const vals = raw.getRange(2, 1, rawLast - 1, 1).getValues();
      for (let i = 0; i < vals.length; i++) {
        if (vals[i][0]) existingIds.add(String(vals[i][0]));
      }
    }

    const newRows = [];
    const affectedDays = {};
    const ackedIds = [];
    const lateIds = [];

    for (let i = 0; i < samples.length; i++) {
      const s = samples[i];
      const sid = String(s.id || '');
      if (!sid) continue;

      const ts = Number(s.ts) || 0;
      const dt = new Date(ts * 1000);
      const iso = Utilities.formatDate(dt, tz, 'yyyy-MM-dd HH:mm:ss');
      const dayKey = Utilities.formatDate(dt, tz, 'yyyy-MM-dd');

      // Samples arriving after their day was pruned are reported as late_ids (never overwrite finalized day)
      if (lastPrunedDate && dayKey <= lastPrunedDate) {
        lateIds.push(sid);
        continue;
      }

      affectedDays[dayKey] = true;
      ackedIds.push(sid);

      if (existingIds.has(sid)) {
        // Already in RawSamples, but still recompute dayKey in case a prior run failed before summarizing
        continue;
      }
      existingIds.add(sid);

      const rx = Math.max(0, Number(s.rx) || 0);
      const tx = Math.max(0, Number(s.tx) || 0);
      newRows.push([
        sid, String(s.boot_id || ''), ts, iso, dayKey, String(s.iface || ''),
        rx, tx, Number(s.cpu) || 0, Number(s.ram_pct) || 0, String(s.temp_c || ''),
        Number(s.uptime) || 0, Number(s.clients) || 0, String(s.wan_ip || ''),
        Number(s.compacted) ? 1 : 0
      ]);
    }

    if (newRows.length > 0) {
      raw.getRange(raw.getLastRow() + 1, 1, newRows.length, newRows[0].length).setValues(newRows);
    }

    // Recompute affected days & monthly totals BEFORE returning ok:true
    recomputeSummaries_(raw, daily, monthly, affectedDays);

    return jsonOut_({
      ok: true,
      added: newRows.length,
      acked_ids: ackedIds,
      late_ids: lateIds
    });
  } catch (err) {
    return jsonOut_({ ok: false, err: String(err) });
  } finally {
    lock.releaseLock();
  }
}

/**
 * Daily trigger: summarizes and prunes RawSamples older than RAW_RETENTION_DAYS,
 * advancing LAST_PRUNED_DATE contiguously only after each day is summarized.
 */
function pruneOldRawSamples() {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(15000)) return;
  try {
    const { raw, daily, monthly } = ensureSheets_();
    const rawLast = raw.getLastRow();
    if (rawLast <= 1) return;

    const tz = Session.getScriptTimeZone();
    const cutoffDate = Utilities.formatDate(new Date(Date.now() - RAW_RETENTION_DAYS * 86400 * 1000), tz, 'yyyy-MM-dd');
    const dayCol = raw.getRange(2, 5, rawLast - 1, 1).getValues();

    const oldDaysSet = {};
    for (let i = 0; i < dayCol.length; i++) {
      const d = String(dayCol[i][0] || '');
      if (d && d < cutoffDate) oldDaysSet[d] = true;
    }
    const oldDays = Object.keys(oldDaysSet).sort();
    if (oldDays.length === 0) return;

    // 1. Ensure all old days are freshly summarized before deleting any raw row
    recomputeSummaries_(raw, daily, monthly, oldDaysSet);

    // 2. Delete rows belonging to those summarized days (bottom-up for safe row indices)
    for (let i = dayCol.length - 1; i >= 0; i--) {
      const d = String(dayCol[i][0] || '');
      if (oldDaysSet[d]) {
        raw.deleteRow(i + 2);
      }
    }

    // 3. Advance LAST_PRUNED_DATE contiguously to the latest pruned day
    const newestPruned = oldDays[oldDays.length - 1];
    const props = PropertiesService.getScriptProperties();
    const cur = props.getProperty('LAST_PRUNED_DATE') || '';
    if (!cur || newestPruned > cur) {
      props.setProperty('LAST_PRUNED_DATE', newestPruned);
    }
  } finally {
    lock.releaseLock();
  }
}

/**
 * Serves the HTML Dashboard when accessed with ?token=VIEW_TOKEN (separate from INGEST_TOKEN).
 */
function doGet(e) {
  const token = (e && e.parameter && e.parameter.token) || '';
  const viewToken = getToken_('VIEW_TOKEN', DEFAULT_VIEW_TOKEN);
  if (!token || token !== viewToken) {
    return HtmlService.createHtmlOutput('<h3>403 Unauthorized</h3><p>Missing or invalid ?token= parameter.</p>');
  }
  if (e && e.parameter && e.parameter.api === '1') {
    return jsonOut_(getDashboardData_());
  }
  const tpl = HtmlService.createTemplateFromFile('Dashboard');
  tpl.initialData = JSON.stringify(getDashboardData_());
  return tpl.evaluate()
    .setTitle('Xiaomi CR8806 Cloud Dashboard')
    .setXFrameOptionsMode(HtmlService.XFrameOptionsMode.ALLOWALL);
}

function getDashboardData_() {
  const { raw, daily, monthly } = ensureSheets_();
  const nowSec = Math.floor(Date.now() / 1000);

  let latest = null;
  const rawTrend = [];
  const rawLast = raw.getLastRow();
  if (rawLast > 1) {
    const start = Math.max(2, rawLast - 95);
    const rows = raw.getRange(start, 1, rawLast - start + 1, 15).getValues();
    for (let i = 0; i < rows.length; i++) {
      const r = rows[i];
      rawTrend.push({
        boot_id: String(r[1] || ''),
        ts: Number(r[2]) || 0,
        iso: String(r[3] || ''),
        time: String(r[3] || '').slice(11, 16),
        iface: String(r[5] || ''),
        cpu: Number(r[8]) || 0,
        ram: Number(r[9]) || 0,
        temp: parseFloat(r[10]) || 0,
        uptime: Number(r[11]) || 0,
        clients: Number(r[12]) || 0,
        wan_ip: String(r[13] || ''),
        compacted: Number(r[14]) || 0
      });
    }
    rawTrend.sort(function(a, b) { return a.ts - b.ts; });
    const last = rawTrend[rawTrend.length - 1];
    const ageMin = Math.max(0, Math.round((nowSec - last.ts) / 60));
    latest = {
      iso: last.iso,
      age_min: ageMin,
      online: ageMin <= 45,
      iface: last.iface,
      cpu: last.cpu,
      ram_pct: last.ram,
      temp_c: String(last.temp),
      uptime: last.uptime,
      clients: last.clients,
      wan_ip: last.wan_ip
    };
  }

  const dailyList = [];
  const dLast = daily.getLastRow();
  if (dLast > 1) {
    const start = Math.max(2, dLast - 29);
    const rows = daily.getRange(start, 1, dLast - start + 1, 6).getValues();
    for (let i = 0; i < rows.length; i++) {
      dailyList.push({ date: String(rows[i][0]), rx_gb: Number(rows[i][3]) || 0, tx_gb: Number(rows[i][4]) || 0, total_gb: Number(rows[i][5]) || 0 });
    }
    dailyList.sort(function(a, b) { return a.date.localeCompare(b.date); });
  }

  const monthlyList = [];
  const mLast = monthly.getLastRow();
  if (mLast > 1) {
    const start = Math.max(2, mLast - 11);
    const rows = monthly.getRange(start, 1, mLast - start + 1, 6).getValues();
    for (let i = 0; i < rows.length; i++) {
      monthlyList.push({ month: String(rows[i][0]), rx_gb: Number(rows[i][3]) || 0, tx_gb: Number(rows[i][4]) || 0, total_gb: Number(rows[i][5]) || 0 });
    }
    monthlyList.sort(function(a, b) { return a.month.localeCompare(b.month); });
  }

  return { latest, rawTrend, dailyList, monthlyList };
}
