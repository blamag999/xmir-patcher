/**
 * Xiaomi CR8806 Cloud Traffic & Status Logger + HTML Dashboard (Schema v4 - 19 cols)
 * Deploy as Web App: Execute as "Me", Who has access: "Anyone".
 *
 * SECURITY (Fail-Closed):
 * Both INGEST_TOKEN and VIEW_TOKEN MUST be set in Project Settings -> Script Properties,
 * must NOT start with "CHANGE_ME", and must NOT equal each other.
 */

const RAW_SHEET = 'RawSamples';
const DAILY_SHEET = 'DailySummary';
const MONTHLY_SHEET = 'MonthlySummary';
const UNVERIFIED_SHEET = 'UnverifiedSamples';
const RAW_RETENTION_DAYS = 7;
const COLLECTOR_GEN_V3 = 3;

const HEADER_V1 = ['sample_id', 'timestamp', 'iso_time', 'iface', 'rx_bytes', 'tx_bytes', 'cpu', 'ram_pct', 'temp_c', 'uptime', 'clients', 'wan_ip'];
const HEADER_V2 = ['sample_id', 'boot_id', 'timestamp', 'iso_time', 'day', 'iface', 'rx_bytes', 'tx_bytes', 'cpu', 'ram_pct', 'temp_c', 'uptime', 'clients', 'wan_ip', 'compacted'];
const HEADER_V3 = ['sample_id', 'boot_id', 'timestamp', 'iso_time', 'day', 'iface', 'rx_bytes', 'tx_bytes', 'cpu', 'ram_pct', 'temp_c', 'uptime', 'clients', 'wan_ip', 'compacted', 'post_mig'];

const HEADER_V4 = HEADER_V3.concat(['wan_speed', 'ping_ms', 'clients_band']);

function jsonOut_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj))
    .setMimeType(ContentService.MimeType.JSON);
}

/**
 * Fail-closed token validation: rejects unset, placeholder ("CHANGE_ME*"), short, or identical tokens.
 */
function validateTokens_() {
  const props = PropertiesService.getScriptProperties();
  const ingest = String(props.getProperty('INGEST_TOKEN') || '').trim();
  const view = String(props.getProperty('VIEW_TOKEN') || '').trim();
  if (!ingest || !view) {
    return { ok: false, err: 'Tokens not configured in Script Properties (INGEST_TOKEN, VIEW_TOKEN)' };
  }
  if (ingest.indexOf('CHANGE_ME') === 0 || view.indexOf('CHANGE_ME') === 0) {
    return { ok: false, err: 'Placeholder tokens detected; set unique INGEST_TOKEN and VIEW_TOKEN in Script Properties' };
  }
  if (ingest.length < 8 || view.length < 8) {
    return { ok: false, err: 'Tokens must be at least 8 characters' };
  }
  if (ingest === view) {
    return { ok: false, err: 'INGEST_TOKEN and VIEW_TOKEN must be distinct' };
  }
  return { ok: true, ingest: ingest, view: view };
}

function arraysEqual_(a, b) {
  if (!a || !b || a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    if (String(a[i]) !== String(b[i])) return false;
  }
  return true;
}

let cachedSheetTz_ = null;

function getSheetTimeZone_() {
  if (!cachedSheetTz_) {
    cachedSheetTz_ = SpreadsheetApp.getActiveSpreadsheet().getSpreadsheetTimeZone();
  }
  return cachedSheetTz_;
}

// Initialize under ScriptLock. Existing data used the Apps Script timezone
// before the sheet-timezone change; a new dataset uses the spreadsheet setting.
function getTrafficTimeZone_(ss, props) {
  const saved = props.getProperty('TRAFFIC_TIME_ZONE');
  if (saved) return saved;

  const hasHistory = props.getProperty('LAST_PRUNED_DATE') || props.getProperty('MIGRATION_STATE') ||
    [RAW_SHEET, DAILY_SHEET, MONTHLY_SHEET, UNVERIFIED_SHEET].some(name => {
      const sheet = ss.getSheetByName(name);
      return sheet && sheet.getLastRow() > 1;
    });
  const tz = hasHistory ? Session.getScriptTimeZone() : getSheetTimeZone_();
  props.setProperty('TRAFFIC_TIME_ZONE', tz);
  return tz;
}

function sheetDateText_(value, format) {
  if (Object.prototype.toString.call(value) === '[object Date]') {
    return Utilities.formatDate(value, getSheetTimeZone_(), format);
  }
  return value == null ? '' : String(value);
}

function normalizeV3Cell_(value, column) {
  if (column === 3) return sheetDateText_(value, 'yyyy-MM-dd HH:mm:ss');
  if (column === 4) return sheetDateText_(value, 'yyyy-MM-dd');
  if (value === '' || value == null) return '';
  if ([2, 6, 7, 8, 9, 10, 11, 12, 14, 15].includes(column)) {
    const numeric = Number(value);
    if (Number.isFinite(numeric)) return numeric;
  }
  return String(value);
}

function verifyV3Copy_(expected, copied) {
  return expected.length === copied.length && expected.every((value, column) =>
    normalizeV3Cell_(value, column) === normalizeV3Cell_(copied[column], column));
}

function findSheetById_(ss, id) {
  if (id === null || id === undefined) return null;
  const sheets = ss.getSheets();
  for (let i = 0; i < sheets.length; i++) {
    if (sheets[i].getSheetId() === id) return sheets[i];
  }
  return null;
}

function getDayStartEpoch_(dayStr, tz) {
  // Parse YYYY-MM-DD at 00:00:00 in the spreadsheet/script timezone accurately
  const parts = dayStr.split('-');
  const y = Number(parts[0]), m = Number(parts[1]) - 1, d = Number(parts[2]);
  const utcGuess = Date.UTC(y, m, d, 0, 0, 0);
  const formatted = Utilities.formatDate(new Date(utcGuess), tz, 'yyyy-MM-dd HH:mm:ss');
  const fp = formatted.split(/[- :]/);
  const localAsUtc = Date.UTC(Number(fp[0]), Number(fp[1]) - 1, Number(fp[2]), Number(fp[3]), Number(fp[4]), Number(fp[5]));
  const offsetMs = localAsUtc - utcGuess;
  return Math.floor((utcGuess - offsetMs) / 1000);
}

function getJsonProp_(props, key, fallback) {
  const raw = props.getProperty(key);
  if (!raw) return fallback;
  try {
    return JSON.parse(raw);
  } catch (_) {
    return fallback;
  }
}

// One row per day keeps migration data outside the Script Properties value limit.
const MIGRATION_METADATA_HEADER = ['day', 'rx_bytes', 'tx_bytes', 'approximate', 'needs_review', 'recompute'];

function ensureRowCapacity_(sheet, rows) {
  const available = sheet.getMaxRows();
  if (rows > available) sheet.insertRowsAfter(available, rows - available);
}

function appendRows_(sheet, rows, columns) {
  if (!rows.length) return;
  const last = sheet.getLastRow();
  ensureRowCapacity_(sheet, last + rows.length);
  sheet.getRange(last + 1, 1, rows.length, columns).setValues(rows);
}

function readMigrationMetadata_(ss, id) {
  const sheet = findSheetById_(ss, Number(id));
  if (!sheet || !arraysEqual_(sheet.getRange(1, 1, 1, 6).getValues()[0], MIGRATION_METADATA_HEADER)) {
    throw new Error('migration_metadata_missing_or_invalid');
  }
  const baselines = {};
  const verifiedDays = {};
  const last = sheet.getLastRow();
  if (last > 1) {
    for (const [day, rx, tx, approximate, needsReview, recompute] of sheet.getRange(2, 1, last - 1, 6).getValues()) {
      const dayKey = sheetDateText_(day, 'yyyy-MM-dd');
      if (recompute === true) {
        verifiedDays[dayKey] = true;
      } else {
        baselines[dayKey] = { rx, tx, approximate, needs_review: needsReview };
      }
    }
  }
  return { baselines, verifiedDays };
}

function loadBaselines_(ss, props) {
  const id = props.getProperty('BASELINE_SHEET_ID');
  return id ? readMigrationMetadata_(ss, id).baselines : getJsonProp_(props, 'BASELINE_DAYS', {});
}

/**
 * Ensures all tabs exist and completes/initiates 2-phase schema migration (v1, v2 or v3 -> v4).
 * Always called inside LockService.getScriptLock().
 */
function ensureAndMigrateSheets_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  const props = PropertiesService.getScriptProperties();
  const tz = getTrafficTimeZone_(ss, props);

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
  let unverified = ss.getSheetByName(UNVERIFIED_SHEET);
  if (!unverified) {
    unverified = ss.insertSheet(UNVERIFIED_SHEET);
    unverified.appendRow(['sample_id', 'boot_id', 'timestamp', 'iso_time', 'day', 'iface', 'rx_bytes', 'tx_bytes', 'gen', 'reason']);
  }

  // Resume interrupted migration if MIGRATION_STATE exists
  const migState = getJsonProp_(props, 'MIGRATION_STATE', null);
  if (migState) {
    if (migState.phase === 'ready_to_swap') {
      completeMigrationSwap_(ss, props, migState);
    } else {
      // Interrupted during 'copying': only delete the exact tmp sheet belonging to this attempt
      for (const id of [migState.tmp_id, migState.metadata_id]) {
        const staleTmp = findSheetById_(ss, id);
        if (staleTmp && staleTmp.getName() !== RAW_SHEET) ss.deleteSheet(staleTmp);
      }
      props.deleteProperty('MIGRATION_STATE');
    }
  }

  let raw = ss.getSheetByName(RAW_SHEET);
  if (!raw) {
    raw = ss.insertSheet(RAW_SHEET);
    raw.appendRow(HEADER_V4);
    SpreadsheetApp.flush();
    return { ss, raw, daily, monthly, unverified };
  }

  const lastCol = raw.getLastColumn();
  if (lastCol === 0) {
    raw.appendRow(HEADER_V4);
    SpreadsheetApp.flush();
    return { ss, raw, daily, monthly, unverified };
  }

  const header = raw.getRange(1, 1, 1, lastCol).getValues()[0];
  if (arraysEqual_(header, HEADER_V4)) {
    return { ss, raw, daily, monthly, unverified };
  }

  let srcVersion = 0;
  if (arraysEqual_(header, HEADER_V1)) srcVersion = 1;
  else if (arraysEqual_(header, HEADER_V2)) srcVersion = 2;
  else if (arraysEqual_(header, HEADER_V3)) srcVersion = 3;
  else {
    throw new Error('schema_mismatch: unrecognized RawSamples header (' + header.join(',') + ')');
  }

  // Two-phase migration from v1, v2 or v3 to v4
  const migrationTs = Math.floor(Date.now() / 1000);
  const backupName = 'RawSamples_v' + srcVersion + '_backup_' + migrationTs;
  const tmpName = 'RawSamples_v4_tmp_' + migrationTs;
  const tmpSheet = ss.insertSheet(tmpName);

  const stateObj = {
    phase: 'copying',
    src_id: raw.getSheetId(),
    tmp_id: tmpSheet.getSheetId(),
    backup_name: backupName,
    migration_ts: migrationTs,
    pending_last_pruned: props.getProperty('LAST_PRUNED_DATE') || ''
  };
  props.setProperty('MIGRATION_STATE', JSON.stringify(stateObj));

  tmpSheet.appendRow(HEADER_V4);

  const srcLastRow = raw.getLastRow();
  let srcIds = new Set();
  let srcRxSum = 0, srcTxSum = 0;
  const rawDayTotals = {};
  const convertedRows = [];

  if (srcLastRow > 1) {
    const rows = raw.getRange(2, 1, srcLastRow - 1, lastCol).getValues();
    for (let i = 0; i < rows.length; i++) {
      const r = rows[i];
      if (srcVersion === 3) {
        // Keep date keys as text even if Sheets decoded the source cells as dates.
        r[3] = sheetDateText_(r[3], 'yyyy-MM-dd HH:mm:ss');
        r[4] = sheetDateText_(r[4], 'yyyy-MM-dd');
        convertedRows.push(r.concat(['', '', '']));
        continue;
      }
      let sid, bid, ts, iso, dayKey, iface, rx, tx, cpu, ram, temp, up, cli, wip, cmp;
      if (srcVersion === 1) {
        sid = String(r[0] || '');
        ts = Number(r[1]) || 0;
        iso = sheetDateText_(r[2], 'yyyy-MM-dd HH:mm:ss') || Utilities.formatDate(new Date(ts * 1000), tz, 'yyyy-MM-dd HH:mm:ss');
        dayKey = Utilities.formatDate(new Date(ts * 1000), tz, 'yyyy-MM-dd');
        bid = sid.indexOf('_') > 0 ? sid.split('_')[0] : '';
        iface = String(r[3] || '');
        rx = Math.max(0, Number(r[4]) || 0);
        tx = Math.max(0, Number(r[5]) || 0);
        cpu = Number(r[6]) || 0;
        ram = Number(r[7]) || 0;
        temp = String(r[8] || '');
        up = Number(r[9]) || 0;
        cli = Number(r[10]) || 0;
        wip = String(r[11] || '');
        cmp = 0;
      } else {
        sid = String(r[0] || '');
        bid = String(r[1] || '');
        ts = Number(r[2]) || 0;
        iso = sheetDateText_(r[3], 'yyyy-MM-dd HH:mm:ss');
        dayKey = sheetDateText_(r[4], 'yyyy-MM-dd') || Utilities.formatDate(new Date(ts * 1000), tz, 'yyyy-MM-dd');
        iface = String(r[5] || '');
        rx = Math.max(0, Number(r[6]) || 0);
        tx = Math.max(0, Number(r[7]) || 0);
        cpu = Number(r[8]) || 0;
        ram = Number(r[9]) || 0;
        temp = String(r[10] || '');
        up = Number(r[11]) || 0;
        cli = Number(r[12]) || 0;
        wip = String(r[13] || '');
        cmp = Number(r[14]) ? 1 : 0;
      }
      if (!sid || srcIds.has(sid)) continue;
      srcIds.add(sid);
      srcRxSum += rx;
      srcTxSum += tx;
      if (!rawDayTotals[dayKey]) rawDayTotals[dayKey] = { rx: 0, tx: 0 };
      rawDayTotals[dayKey].rx += rx;
      rawDayTotals[dayKey].tx += tx;

      // post_mig = 0 marks pre-migration rows
      convertedRows.push([sid, bid, ts, iso, dayKey, iface, rx, tx, cpu, ram, temp, up, cli, wip, cmp, 0, '', '', '']);
    }
  }

  if (convertedRows.length > 0) {
    ensureRowCapacity_(tmpSheet, convertedRows.length + 1);
    tmpSheet.getRange(2, 4, convertedRows.length, 2).setNumberFormat('@');
    tmpSheet.getRange(2, 1, convertedRows.length, HEADER_V4.length).setValues(convertedRows);
  }
  SpreadsheetApp.flush();

  // Verify row count, unique IDs, and total UP/DOWN bytes in tmpSheet before ready_to_swap
  const verifyLastRow = tmpSheet.getLastRow();
  if (verifyLastRow - 1 !== convertedRows.length) {
    throw new Error('migration_verify_failed: row count mismatch');
  }
  if (srcVersion === 3) {
    if (convertedRows.length) {
      const copied = tmpSheet.getRange(2, 1, convertedRows.length, HEADER_V4.length).getValues();
      // Compare ID, post_mig and both byte counters on every row so totals
      // cannot change even if Sheets coerces date or numeric cells.
      if (copied.some((row, i) => !verifyV3Copy_(convertedRows[i], row))) {
        throw new Error('migration_verify_failed: v3 rows changed during copy');
      }
    }
    stateObj.phase = 'ready_to_swap';
    stateObj.preserve_metadata = true;
    props.setProperty('MIGRATION_STATE', JSON.stringify(stateObj));
    completeMigrationSwap_(ss, props, stateObj);
    return { ss, raw: tmpSheet, daily, monthly, unverified };
  }

  if (convertedRows.length > 0) {
    const vData = tmpSheet.getRange(2, 1, convertedRows.length, 8).getValues();
    let vRx = 0, vTx = 0;
    const vIds = new Set();
    for (let i = 0; i < vData.length; i++) {
      vIds.add(String(vData[i][0]));
      vRx += Number(vData[i][6]) || 0;
      vTx += Number(vData[i][7]) || 0;
    }
    if (vIds.size !== srcIds.size || [...srcIds].some(id => !vIds.has(id)) || vRx !== srcRxSum || vTx !== srcTxSum) {
      throw new Error('migration_verify_failed: ID set or byte sum mismatch');
    }
  }

  // Classify existing DailySummary days using the mathematical 7-day prune cutoff
  const pruneCutoffEpoch = migrationTs - (RAW_RETENTION_DAYS * 86400);
  const existingBaselines = loadBaselines_(ss, props);
  const pendingBaselines = Object.assign({}, existingBaselines);
  let contiguousPruned = stateObj.pending_last_pruned;

  const dLast = daily.getLastRow();
  const dailyRows = dLast > 1 ? daily.getRange(2, 1, dLast - 1, 3).getValues() : [];
  const dailyByDay = new Map(dailyRows.filter(row => row[0]).map(row => [sheetDateText_(row[0], 'yyyy-MM-dd'), row]));
  const allDays = new Set([...dailyByDay.keys(), ...Object.keys(rawDayTotals)]);

  let stillContiguous = true;
  for (const dKey of [...allDays].sort()) {
    if (contiguousPruned && dKey <= contiguousPruned) continue;
    const summary = dailyByDay.get(dKey);
    const rTot = rawDayTotals[dKey] || null;
    const dayStart = getDayStartEpoch_(dKey, tz);
    const strictlyAfterPruneCutoff = dayStart > pruneCutoffEpoch;

    if (summary && !rTot && !strictlyAfterPruneCutoff && stillContiguous) {
      if (!contiguousPruned || dKey > contiguousPruned) contiguousPruned = dKey;
      continue;
    }
    stillContiguous = false;
    if (!summary) continue; // Raw-only days must be summarized after the swap.
    const dRx = Math.max(0, Number(summary[1]) || 0);
    const dTx = Math.max(0, Number(summary[2]) || 0);

    // Only recompute from raw if strictly after v1's 7-day prune cutoff AND raw_rx >= daily_rx AND raw_tx >= daily_tx
    if (strictlyAfterPruneCutoff && rTot && rTot.rx >= dRx && rTot.tx >= dTx) {
      // Full raw data verified (recovers any un-summarized v1 rows if raw > daily)
      continue;
    }

    // Otherwise preserve historical DailySummary as baseline and flag for review/approximate
    const crossMismatch = rTot && ((rTot.rx > dRx && rTot.tx < dTx) || (rTot.rx < dRx && rTot.tx > dTx));
    if (!pendingBaselines[dKey]) {
      pendingBaselines[dKey] = {
        rx: dRx,
        tx: dTx,
        approximate: true,
        needs_review: !!crossMismatch
      };
    }
  }

  const verifiedDays = {};
  const allRawDays = Object.keys(rawDayTotals);
  for (let i = 0; i < allRawDays.length; i++) {
    const dk = allRawDays[i];
    if ((!contiguousPruned || dk > contiguousPruned) && !pendingBaselines[dk]) {
      verifiedDays[dk] = true;
    }
  }

  const metadata = ss.insertSheet('TrafficMigrationMetadata_' + migrationTs);
  stateObj.metadata_id = metadata.getSheetId();
  props.setProperty('MIGRATION_STATE', JSON.stringify(stateObj));
  const metadataRows = [MIGRATION_METADATA_HEADER];
  for (const [day, baseline] of Object.entries(pendingBaselines)) {
    metadataRows.push([day, baseline.rx, baseline.tx, !!baseline.approximate, !!baseline.needs_review, false]);
  }
  for (const day of Object.keys(verifiedDays)) metadataRows.push([day, 0, 0, false, false, true]);
  ensureRowCapacity_(metadata, metadataRows.length);
  metadata.getRange(1, 1, metadataRows.length, 1).setNumberFormat('@');
  metadata.getRange(1, 1, metadataRows.length, 6).setValues(metadataRows);
  SpreadsheetApp.flush();

  stateObj.phase = 'ready_to_swap';
  stateObj.pending_last_pruned = contiguousPruned;
  props.setProperty('MIGRATION_STATE', JSON.stringify(stateObj));

  completeMigrationSwap_(ss, props, stateObj, daily, monthly);
  raw = ss.getSheetByName(RAW_SHEET);
  return { ss, raw, daily, monthly, unverified };
}

function completeMigrationSwap_(ss, props, migState, dailySheet, monthlySheet) {
  const srcSheet = findSheetById_(ss, migState.src_id);
  const tmpSheet = findSheetById_(ss, migState.tmp_id);

  if (!srcSheet || !tmpSheet) throw new Error('migration_swap_failed: source or target sheet missing');

  const metadata = migState.preserve_metadata ? null : (migState.metadata_id
    ? readMigrationMetadata_(ss, migState.metadata_id)
    : { baselines: migState.pending_baselines || {}, verifiedDays: migState.pending_verified_days || {} });

  if (srcSheet.getName() === RAW_SHEET) {
    srcSheet.setName(migState.backup_name);
  }
  if (tmpSheet.getName() !== RAW_SHEET) {
    tmpSheet.setName(RAW_SHEET);
  }
  const raw = ss.getSheetByName(RAW_SHEET);
  if (!raw) {
    throw new Error('migration_swap_failed: target RawSamples missing');
  }

  if (migState.preserve_metadata) {
    SpreadsheetApp.flush();
    props.deleteProperty('MIGRATION_STATE');
    return;
  }

  const { baselines, verifiedDays } = metadata;
  // Idempotently activate pending configuration AND recompute verified unpruned days BEFORE clearing MIGRATION_STATE
  const lastPruned = migState.pending_last_pruned || '';
  if (migState.metadata_id) {
    props.setProperty('BASELINE_SHEET_ID', String(migState.metadata_id));
  } else {
    props.setProperty('BASELINE_DAYS', JSON.stringify(baselines));
  }
  if (lastPruned) {
    props.setProperty('LAST_PRUNED_DATE', lastPruned);
  }
  props.setProperty('ACTIVE_COLLECTOR_GEN', String(COLLECTOR_GEN_V3));

  const daily = dailySheet || ss.getSheetByName(DAILY_SHEET);
  const monthly = monthlySheet || ss.getSheetByName(MONTHLY_SHEET);
  if (daily && monthly && Object.keys(verifiedDays).length > 0) {
    recomputeSummaries_(raw, daily, monthly, verifiedDays, baselines, lastPruned);
  }

  SpreadsheetApp.flush();
  props.deleteProperty('MIGRATION_STATE');
}

/**
 * Idempotently recompute DailySummary for affectedDays (> lastPrunedDate) and MonthlySummary from DailySummary.
 * - Normal days: sum(all unique rows for day)
 * - Baseline days: BASELINE_DAYS[day] + sum(rows with post_mig == 1 for day)
 */
function recomputeSummaries_(raw, daily, monthly, affectedDaySet, baselines, lastPrunedDate) {
  const days = Object.keys(affectedDaySet).filter(function(d) {
    return !lastPrunedDate || d > lastPrunedDate;
  });
  if (days.length === 0) return;

  const targetSet = {};
  const daySums = {};
  for (let i = 0; i < days.length; i++) {
    const d = days[i];
    targetSet[d] = true;
    if (baselines && baselines[d]) {
      daySums[d] = { rx: Number(baselines[d].rx) || 0, tx: Number(baselines[d].tx) || 0, isBase: true };
    } else {
      daySums[d] = { rx: 0, tx: 0, isBase: false };
    }
  }

  const rawLast = raw.getLastRow();
  if (rawLast > 1) {
    // Col 5=day, 7=rx_bytes, 8=tx_bytes, ..., 16=post_mig -> range(2, 5, rawLast-1, 12)
    const rawData = raw.getRange(2, 5, rawLast - 1, 12).getValues();
    for (let i = 0; i < rawData.length; i++) {
      const d = sheetDateText_(rawData[i][0], 'yyyy-MM-dd');
      if (!targetSet[d]) continue;
      const postMig = Number(rawData[i][11]) || 0;
      if (daySums[d].isBase && postMig !== 1) continue;
      daySums[d].rx += Math.max(0, Number(rawData[i][2]) || 0);
      daySums[d].tx += Math.max(0, Number(rawData[i][3]) || 0);
    }
  }

  const dLast = daily.getLastRow();
  const dRowMap = {};
  if (dLast > 1) {
    const dKeys = daily.getRange(2, 1, dLast - 1, 1).getValues();
    for (let i = 0; i < dKeys.length; i++) dRowMap[sheetDateText_(dKeys[i][0], 'yyyy-MM-dd')] = i + 2;
  }

  const dAppend = [];
  for (let i = 0; i < days.length; i++) {
    const d = days[i];
    const rx = daySums[d].rx;
    const tx = daySums[d].tx;
    const rxgb = +(rx / 1073741824).toFixed(3);
    const txgb = +(tx / 1073741824).toFixed(3);
    const tot = +(rxgb + txgb).toFixed(3);
    if (dRowMap[d]) {
      daily.getRange(dRowMap[d], 2, 1, 5).setValues([[rx, tx, rxgb, txgb, tot]]);
    } else {
      dAppend.push([d, rx, tx, rxgb, txgb, tot]);
    }
  }
  appendRows_(daily, dAppend, 6);

  // MonthlySummary derived strictly from DailySummary
  const monthTotals = {};
  const dLastNow = daily.getLastRow();
  if (dLastNow > 1) {
    const allDays = daily.getRange(2, 1, dLastNow - 1, 3).getValues();
    for (let i = 0; i < allDays.length; i++) {
      const dk = sheetDateText_(allDays[i][0], 'yyyy-MM-dd');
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
    for (let i = 0; i < mKeys.length; i++) mRowMap[sheetDateText_(mKeys[i][0], 'yyyy-MM')] = i + 2;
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
  appendRows_(monthly, mAppend, 6);
}

function networkMetrics_(sample) {
  if (Number(sample.compacted)) return ['', '', ''];
  const link = String(sample.wan_speed ?? '');
  const ping = String(sample.ping_ms ?? '');
  const band = String(sample.clients_band ?? '');
  return [
    link === 'down' ? link : (/^[1-9]\d{0,5}$/.test(link) ? Number(link) : ''),
    /^\d{1,5}(?:\.\d{1,3})?$/.test(ping) ? Number(ping) : '',
    /^\d{1,5}(?:\/\d{1,5}){3}$/.test(band) ? band : ''
  ];
}

function doPost(e) {
  const tok = validateTokens_();
  if (!tok.ok) return jsonOut_({ ok: false, err: tok.err });

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) return jsonOut_({ ok: false, err: 'busy' });

  try {
    const body = JSON.parse((e && e.postData && e.postData.contents) || '{}');
    if (!body.secret || body.secret !== tok.ingest) {
      return jsonOut_({ ok: false, err: 'unauthorized' });
    }

    const { ss, raw, daily, monthly, unverified } = ensureAndMigrateSheets_();
    const samples = Array.isArray(body.samples) ? body.samples : [];
    if (samples.length === 0) {
      return jsonOut_({ ok: true, added: 0, acked_ids: [], late_ids: [], unverified_ids: [] });
    }

    const props = PropertiesService.getScriptProperties();
    const lastPrunedDate = props.getProperty('LAST_PRUNED_DATE') || '';
    const baselines = loadBaselines_(ss, props);
    const tz = getTrafficTimeZone_(ss, props);

    const rawDaysById = new Map();
    const rawLast = raw.getLastRow();
    if (rawLast > 1) {
      const vals = raw.getRange(2, 1, rawLast - 1, 5).getValues();
      for (let i = 0; i < vals.length; i++) {
        if (vals[i][0]) rawDaysById.set(String(vals[i][0]), sheetDateText_(vals[i][4], 'yyyy-MM-dd'));
      }
    }

    const existingUnvIds = new Set();
    const unvLast = unverified.getLastRow();
    if (unvLast > 1) {
      const uvals = unverified.getRange(2, 1, unvLast - 1, 1).getValues();
      for (let i = 0; i < uvals.length; i++) {
        if (uvals[i][0]) existingUnvIds.add(String(uvals[i][0]));
      }
    }

    const newRawRows = [];
    const newUnvRows = [];
    const affectedDays = {};
    const ackedIds = [];
    const lateIds = [];
    const unverifiedIds = [];

    for (let i = 0; i < samples.length; i++) {
      const s = samples[i];
      const sid = String(s.id || '');
      if (!sid) continue;

      // A retry may carry a timestamp that maps to a different day now.
      // Its persisted day also decides whether that day is already finalized.
      if (rawDaysById.has(sid)) {
        const originalDay = rawDaysById.get(sid);
        if (!/^\d{4}-\d{2}-\d{2}$/.test(originalDay)) {
          throw new Error('stored_sample_day_invalid');
        }
        if (!lastPrunedDate || originalDay > lastPrunedDate) affectedDays[originalDay] = true;
        ackedIds.push(sid);
        continue;
      }

      const ts = Number(s.ts) || 0;
      const dt = new Date(ts * 1000);
      const iso = Utilities.formatDate(dt, tz, 'yyyy-MM-dd HH:mm:ss');
      const dayKey = Utilities.formatDate(dt, tz, 'yyyy-MM-dd');
      const gen = Number(s.gen) || 0;
      const rx = Math.max(0, Number(s.rx) || 0);
      const tx = Math.max(0, Number(s.tx) || 0);

      if (lastPrunedDate && dayKey <= lastPrunedDate) {
        lateIds.push(sid);
        continue;
      }

      if (existingUnvIds.has(sid)) {
        unverifiedIds.push(sid);
        continue;
      }

      // Baseline day rule: ONLY auto-add unknown IDs carrying collector gen >= COLLECTOR_GEN_V3
      if (baselines[dayKey] && gen < COLLECTOR_GEN_V3) {
        existingUnvIds.add(sid);
        newUnvRows.push([
          sid, String(s.boot_id || ''), ts, iso, dayKey, String(s.iface || ''),
          rx, tx, gen, 'baseline_day_legacy_gen'
        ]);
        unverifiedIds.push(sid);
        continue;
      }

      rawDaysById.set(sid, dayKey);
      affectedDays[dayKey] = true;
      ackedIds.push(sid);

      newRawRows.push([
        sid, String(s.boot_id || ''), ts, iso, dayKey, String(s.iface || ''),
        rx, tx, Number(s.cpu) || 0, Number(s.ram_pct) || 0, String(s.temp_c || ''),
        Number(s.uptime) || 0, Number(s.clients) || 0, String(s.wan_ip || ''),
        Number(s.compacted) ? 1 : 0, 1, ...networkMetrics_(s)
      ]);
    }

    appendRows_(unverified, newUnvRows, 10);
    appendRows_(raw, newRawRows, HEADER_V4.length);

    recomputeSummaries_(raw, daily, monthly, affectedDays, baselines, lastPrunedDate);
    SpreadsheetApp.flush();

    return jsonOut_({
      ok: true,
      added: newRawRows.length,
      acked_ids: ackedIds,
      late_ids: lateIds,
      unverified_ids: unverifiedIds
    });
  } catch (err) {
    return jsonOut_({ ok: false, err: String(err) });
  } finally {
    lock.releaseLock();
  }
}

/**
 * Re-entrant daily pruning:
 * 1. Recompute summaries for days > LAST_PRUNED_DATE and < cutoffDate
 * 2. SpreadsheetApp.flush()
 * 3. Commit new LAST_PRUNED_DATE BEFORE deleting rows (so interrupted runs never recompute partial days)
 * 4. Coalesce contiguous row ranges and delete bottom-up
 */
function pruneOldRawSamples() {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) return;
  try {
    const { ss, raw, daily, monthly } = ensureAndMigrateSheets_();
    const rawLast = raw.getLastRow();
    if (rawLast <= 1) return;

    const props = PropertiesService.getScriptProperties();
    const tz = getTrafficTimeZone_(ss, props);
    const cutoffDate = Utilities.formatDate(new Date(Date.now() - RAW_RETENTION_DAYS * 86400 * 1000), tz, 'yyyy-MM-dd');
    let lastPrunedDate = props.getProperty('LAST_PRUNED_DATE') || '';
    const baselines = loadBaselines_(ss, props);

    const dayCol = raw.getRange(2, 5, rawLast - 1, 1).getValues();
    const toFinalize = {};
    let newestPrunable = lastPrunedDate;

    for (let i = 0; i < dayCol.length; i++) {
      const d = sheetDateText_(dayCol[i][0], 'yyyy-MM-dd');
      if (!d || d >= cutoffDate) continue;
      if (!lastPrunedDate || d > lastPrunedDate) {
        toFinalize[d] = true;
      }
      if (!newestPrunable || d > newestPrunable) {
        newestPrunable = d;
      }
    }

    // Step 1 & 2: Finalize summaries for unfinalized old days and flush to disk
    if (Object.keys(toFinalize).length > 0) {
      recomputeSummaries_(raw, daily, monthly, toFinalize, baselines, lastPrunedDate);
      SpreadsheetApp.flush();
    }

    // Step 3: Advance LAST_PRUNED_DATE BEFORE deleting any rows
    if (newestPrunable && (!lastPrunedDate || newestPrunable > lastPrunedDate)) {
      lastPrunedDate = newestPrunable;
      props.setProperty('LAST_PRUNED_DATE', lastPrunedDate);
    }
    if (!lastPrunedDate) return;

    // Step 4: Coalesce contiguous row ranges with day <= lastPrunedDate and delete bottom-up
    const ranges = [];
    let startIdx = -1, count = 0;
    for (let i = 0; i < dayCol.length; i++) {
      const d = sheetDateText_(dayCol[i][0], 'yyyy-MM-dd');
      if (d && d <= lastPrunedDate) {
        if (startIdx < 0) { startIdx = i + 2; count = 1; }
        else count++;
      } else if (startIdx >= 0) {
        ranges.push([startIdx, count]);
        startIdx = -1; count = 0;
      }
    }
    if (startIdx >= 0) ranges.push([startIdx, count]);

    for (let r = ranges.length - 1; r >= 0; r--) {
      raw.deleteRows(ranges[r][0], ranges[r][1]);
    }
    SpreadsheetApp.flush();
  } finally {
    lock.releaseLock();
  }
}

function serializeDashboardData_(data) {
  return JSON.stringify(data).replace(/[<>&\u2028\u2029]/g, char =>
    '\\u' + char.charCodeAt(0).toString(16).padStart(4, '0'));
}

function doGet(e) {
  const tok = validateTokens_();
  if (!tok.ok) {
    return HtmlService.createHtmlOutput('<h3>503 Configuration Required</h3><p>' + tok.err + '</p>');
  }
  const token = String((e && e.parameter && e.parameter.token) || '').trim();
  if (!token || token !== tok.view) {
    return HtmlService.createHtmlOutput('<h3>403 Unauthorized</h3><p>Missing or invalid ?token= parameter.</p>');
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(15000)) {
    return HtmlService.createHtmlOutput('<h3>503 Busy</h3><p>Sheet is updating, please refresh in a few seconds.</p>');
  }
  let data;
  try {
    data = getDashboardData_();
  } finally {
    lock.releaseLock();
  }

  if (e && e.parameter && e.parameter.api === '1') {
    return jsonOut_(data);
  }
  const tpl = HtmlService.createTemplateFromFile('Dashboard');
  tpl.initialData = serializeDashboardData_(data);
  return tpl.evaluate()
    .setTitle('Xiaomi CR8806 Cloud Dashboard')
    .setXFrameOptionsMode(HtmlService.XFrameOptionsMode.ALLOWALL);
}

function getDashboardData_() {
  const { ss, raw, daily, monthly, unverified } = ensureAndMigrateSheets_();
  const props = PropertiesService.getScriptProperties();
  const baselines = loadBaselines_(ss, props);
  const nowSec = Math.floor(Date.now() / 1000);

  let latest = null;
  const rawTrend = [];
  let connectionTrend = [];
  const rawLast = raw.getLastRow();
  if (rawLast > 1) {
    const start = Math.max(2, rawLast - 575);
    const rows = raw.getRange(start, 1, rawLast - start + 1, HEADER_V4.length).getValues();
    for (let i = 0; i < rows.length; i++) {
      const r = rows[i];
      rawTrend.push({
        boot_id: String(r[1] || ''),
        ts: Number(r[2]) || 0,
        iso: sheetDateText_(r[3], 'yyyy-MM-dd HH:mm:ss'),
        time: sheetDateText_(r[3], 'yyyy-MM-dd HH:mm:ss').slice(11, 16),
        iface: String(r[5] || ''),
        cpu: Number(r[8]) || 0,
        ram: Number(r[9]) || 0,
        temp: parseFloat(r[10]) || 0,
        uptime: Number(r[11]) || 0,
        clients: Number(r[12]) || 0,
        wan_ip: String(r[13] || ''),
        compacted: Number(r[14]) || 0,
        wan_speed: r[16] === 'down' ? 'down' : (Number(r[16]) || null),
        ping_ms: r[17] === '' ? null : Number(r[17]),
        clients_band: String(r[18] || '')
      });
    }
    rawTrend.sort(function(a, b) { return a.ts - b.ts; });
    connectionTrend = rawTrend.filter(function(row) {
      return !row.compacted && row.ts >= nowSec - 86400 && row.ts <= nowSec;
    }).map(function(row) {
      return { ts: row.ts, time: row.time, ping_ms: row.ping_ms, clients_band: row.clients_band };
    });
    if (rawTrend.length > 96) rawTrend.splice(0, rawTrend.length - 96);
    // Pick latest non-compacted row for live hardware KPI if available
    let lastHw = rawTrend[rawTrend.length - 1];
    for (let k = rawTrend.length - 1; k >= 0; k--) {
      if (!rawTrend[k].compacted) { lastHw = rawTrend[k]; break; }
    }
    const newestTs = rawTrend[rawTrend.length - 1].ts;
    const ageMin = Math.max(0, Math.round((nowSec - newestTs) / 60));
    latest = {
      iso: lastHw.iso,
      age_min: ageMin,
      online: ageMin <= 45,
      iface: lastHw.iface,
      cpu: lastHw.cpu,
      ram_pct: lastHw.ram,
      temp_c: String(lastHw.temp),
      uptime: lastHw.uptime,
      clients: lastHw.clients,
      wan_ip: lastHw.wan_ip,
      wan_speed: lastHw.wan_speed,
      ping_ms: lastHw.ping_ms,
      clients_band: lastHw.clients_band
    };
  }

  const dailyList = [];
  const dLast = daily.getLastRow();
  if (dLast > 1) {
    const start = Math.max(2, dLast - 29);
    const rows = daily.getRange(start, 1, dLast - start + 1, 6).getValues();
    for (let i = 0; i < rows.length; i++) {
      const dk = sheetDateText_(rows[i][0], 'yyyy-MM-dd');
      const b = baselines[dk] || null;
      dailyList.push({
        date: dk,
        rx_gb: Number(rows[i][3]) || 0,
        tx_gb: Number(rows[i][4]) || 0,
        total_gb: Number(rows[i][5]) || 0,
        approximate: !!(b && b.approximate),
        needs_review: !!(b && b.needs_review)
      });
    }
    dailyList.sort(function(a, b) { return a.date.localeCompare(b.date); });
  }

  const monthlyList = [];
  const mLast = monthly.getLastRow();
  if (mLast > 1) {
    const start = Math.max(2, mLast - 11);
    const rows = monthly.getRange(start, 1, mLast - start + 1, 6).getValues();
    for (let i = 0; i < rows.length; i++) {
      monthlyList.push({ month: sheetDateText_(rows[i][0], 'yyyy-MM'), rx_gb: Number(rows[i][3]) || 0, tx_gb: Number(rows[i][4]) || 0, total_gb: Number(rows[i][5]) || 0 });
    }
    monthlyList.sort(function(a, b) { return a.month.localeCompare(b.month); });
  }

  const unverifiedCount = Math.max(0, unverified.getLastRow() - 1);
  const today = Utilities.formatDate(new Date(nowSec * 1000), getTrafficTimeZone_(ss, props), 'yyyy-MM-dd');
  return { latest, rawTrend, dailyList, monthlyList, unverifiedCount, today, connectionTrend };
}
