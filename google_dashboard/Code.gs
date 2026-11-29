/**
 * Xiaomi CR8806 Cloud Traffic & Status Logger + HTML Dashboard
 * Deploy as Web App: Execute as "Me", Who has access: "Anyone".
 * Set SECRET_TOKEN below to match the token configured in CR8806 Custom Panel.
 */

const SECRET_TOKEN = 'CHANGE_ME_TO_A_STRONG_SECRET';
const RAW_SHEET = 'RawSamples';
const DAILY_SHEET = 'DailySummary';
const MONTHLY_SHEET = 'MonthlySummary';
const RAW_RETENTION_DAYS = 7;

function ensureSheets_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let raw = ss.getSheetByName(RAW_SHEET);
  if (!raw) {
    raw = ss.insertSheet(RAW_SHEET);
    raw.appendRow(['sample_id', 'timestamp', 'iso_time', 'iface', 'rx_bytes', 'tx_bytes', 'cpu', 'ram_pct', 'temp_c', 'uptime', 'clients', 'wan_ip']);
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
 * Receives batched 5-min samples every 30 min from CR8806 (no OAuth needed; uses SECRET_TOKEN).
 */
function doPost(e) {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(15000)) {
    return jsonOut_({ ok: false, err: 'busy' });
  }
  try {
    const body = JSON.parse((e && e.postData && e.postData.contents) || '{}');
    if (!body.secret || body.secret !== SECRET_TOKEN) {
      return jsonOut_({ ok: false, err: 'unauthorized' });
    }
    const samples = Array.isArray(body.samples) ? body.samples : [];
    const { raw, daily, monthly } = ensureSheets_();
    if (samples.length === 0) {
      return jsonOut_({ ok: true, added: 0 });
    }

    // Deduplicate against recent sample_ids in RawSamples
    const lastRow = raw.getLastRow();
    const existingIds = new Set();
    if (lastRow > 1) {
      const startRow = Math.max(2, lastRow - 600);
      const vals = raw.getRange(startRow, 1, lastRow - startRow + 1, 1).getValues();
      for (let i = 0; i < vals.length; i++) {
        if (vals[i][0]) existingIds.add(String(vals[i][0]));
      }
    }

    const newRows = [];
    const dailyDelta = {};
    const monthlyDelta = {};

    for (let i = 0; i < samples.length; i++) {
      const s = samples[i];
      const sid = String(s.id || '');
      if (!sid || existingIds.has(sid)) continue;
      existingIds.add(sid);

      const ts = Number(s.ts) || 0;
      const dt = new Date(ts * 1000);
      const tz = Session.getScriptTimeZone();
      const iso = Utilities.formatDate(dt, tz, 'yyyy-MM-dd HH:mm:ss');
      const dayKey = Utilities.formatDate(dt, tz, 'yyyy-MM-dd');
      const monKey = Utilities.formatDate(dt, tz, 'yyyy-MM');
      const rx = Math.max(0, Number(s.rx) || 0);
      const tx = Math.max(0, Number(s.tx) || 0);

      newRows.push([
        sid, ts, iso, String(s.iface || ''), rx, tx,
        Number(s.cpu) || 0, Number(s.ram_pct) || 0, String(s.temp_c || ''),
        Number(s.uptime) || 0, Number(s.clients) || 0, String(s.wan_ip || '')
      ]);

      if (!dailyDelta[dayKey]) dailyDelta[dayKey] = { rx: 0, tx: 0 };
      dailyDelta[dayKey].rx += rx;
      dailyDelta[dayKey].tx += tx;

      if (!monthlyDelta[monKey]) monthlyDelta[monKey] = { rx: 0, tx: 0 };
      monthlyDelta[monKey].rx += rx;
      monthlyDelta[monKey].tx += tx;
    }

    if (newRows.length > 0) {
      raw.getRange(raw.getLastRow() + 1, 1, newRows.length, newRows[0].length).setValues(newRows);
      applySummaryDeltas_(daily, dailyDelta);
      applySummaryDeltas_(monthly, monthlyDelta);
    }

    return jsonOut_({ ok: true, added: newRows.length });
  } catch (err) {
    return jsonOut_({ ok: false, err: String(err) });
  } finally {
    lock.releaseLock();
  }
}

function applySummaryDeltas_(sheet, deltaMap) {
  const keys = Object.keys(deltaMap);
  if (keys.length === 0) return;
  const lastRow = sheet.getLastRow();
  const rowMap = {};
  if (lastRow > 1) {
    const data = sheet.getRange(2, 1, lastRow - 1, 3).getValues();
    for (let i = 0; i < data.length; i++) {
      rowMap[String(data[i][0])] = { row: i + 2, rx: Number(data[i][1]) || 0, tx: Number(data[i][2]) || 0 };
    }
  }
  const toAppend = [];
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    const d = deltaMap[k];
    if (rowMap[k]) {
      const rx = rowMap[k].rx + d.rx;
      const tx = rowMap[k].tx + d.tx;
      const rxgb = +(rx / 1073741824).toFixed(3);
      const txgb = +(tx / 1073741824).toFixed(3);
      sheet.getRange(rowMap[k].row, 2, 1, 5).setValues([[rx, tx, rxgb, txgb, +(rxgb + txgb).toFixed(3)]]);
    } else {
      const rxgb = +(d.rx / 1073741824).toFixed(3);
      const txgb = +(d.tx / 1073741824).toFixed(3);
      toAppend.push([k, d.rx, d.tx, rxgb, txgb, +(rxgb + txgb).toFixed(3)]);
    }
  }
  if (toAppend.length > 0) {
    sheet.getRange(sheet.getLastRow() + 1, 1, toAppend.length, 6).setValues(toAppend);
  }
}

/**
 * Optional daily trigger: prunes RawSamples older than RAW_RETENTION_DAYS (summaries stay forever).
 */
function pruneOldRawSamples() {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(15000)) return;
  try {
    const { raw } = ensureSheets_();
    const lastRow = raw.getLastRow();
    if (lastRow <= 1) return;
    const cutoff = Math.floor(Date.now() / 1000) - (RAW_RETENTION_DAYS * 86400);
    const tsCol = raw.getRange(2, 2, lastRow - 1, 1).getValues();
    let deleteCount = 0;
    for (let i = 0; i < tsCol.length; i++) {
      if ((Number(tsCol[i][0]) || 0) < cutoff) deleteCount++;
      else break;
    }
    if (deleteCount > 0) {
      raw.deleteRows(2, deleteCount);
    }
  } finally {
    lock.releaseLock();
  }
}

/**
 * Serves the HTML Dashboard when accessed with ?token=SECRET_TOKEN
 */
function doGet(e) {
  const token = (e && e.parameter && e.parameter.token) || '';
  if (token !== SECRET_TOKEN) {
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
    const start = Math.max(2, rawLast - 95); // ~8 hours of 5-min samples
    const rows = raw.getRange(start, 1, rawLast - start + 1, 12).getValues();
    for (let i = 0; i < rows.length; i++) {
      const r = rows[i];
      rawTrend.push({
        time: String(r[2]).slice(11, 16),
        cpu: Number(r[6]) || 0,
        ram: Number(r[7]) || 0,
        temp: parseFloat(r[8]) || 0
      });
    }
    const last = rows[rows.length - 1];
    const ageMin = Math.max(0, Math.round((nowSec - (Number(last[1]) || 0)) / 60));
    latest = {
      iso: String(last[2]),
      age_min: ageMin,
      online: ageMin <= 45,
      iface: String(last[3]),
      cpu: Number(last[6]) || 0,
      ram_pct: Number(last[7]) || 0,
      temp_c: String(last[8]),
      uptime: Number(last[9]) || 0,
      clients: Number(last[10]) || 0,
      wan_ip: String(last[11])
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
  }

  const monthlyList = [];
  const mLast = monthly.getLastRow();
  if (mLast > 1) {
    const start = Math.max(2, mLast - 11);
    const rows = monthly.getRange(start, 1, mLast - start + 1, 6).getValues();
    for (let i = 0; i < rows.length; i++) {
      monthlyList.push({ month: String(rows[i][0]), rx_gb: Number(rows[i][3]) || 0, tx_gb: Number(rows[i][4]) || 0, total_gb: Number(rows[i][5]) || 0 });
    }
  }

  return { latest, rawTrend, dailyList, monthlyList };
}
