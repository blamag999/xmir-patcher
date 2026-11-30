/**
 * CR8806 Google Sheets dashboard and Looker-friendly daily health history.
 * Add this as SheetsDashboard.gs in the SAME bound Apps Script project as Code.gs.
 * No changes to doPost(), existing tokens, deployment, or collector schema.
 */
const HEALTH_SHEET = 'HealthDailySummary';
const HEALTH_HEADERS = ['date', 'samples', 'cpu_avg_pct', 'cpu_max_pct',
  'ram_avg_pct', 'ram_max_pct', 'temp_avg_c', 'temp_max_c',
  'ping_avg_ms', 'ping_max_ms', 'ping_samples', 'clients_latest',
  'reboots_observed', 'gaps_over_15m_observed', 'last_sample_ts'];

function onOpen() {
  SpreadsheetApp.getUi().createMenu('CR8806 Dashboard')
    .addItem('Create / open Dashboard', 'setupCr8806Dashboard')
    .addItem('Open traffic details', 'openCr8806TrafficDetails')
    .addItem('Refresh dashboard', 'refreshCr8806Dashboard')
    .addItem('Enable 15-minute refresh', 'enableCr8806Refresh')
    .addItem('Disable automatic refresh', 'disableCr8806Refresh')
    .addToUi();
}

function setupCr8806Dashboard() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  if (!ss.getSheetByName('Dashboard')) ss.insertSheet('Dashboard', 0);
  if (!ss.getSheetByName('DashboardDetails')) ss.insertSheet('DashboardDetails');
  ensureHealthSummarySheet_(ss);
  buildCr8806Dashboard_(ss);
  refreshCr8806Dashboard();
  ss.setActiveSheet(ss.getSheetByName('Dashboard'));
}

function openCr8806TrafficDetails() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  const details = ss.getSheetByName('DashboardDetails');
  if (details) ss.setActiveSheet(details);
}

function enableCr8806Refresh() {
  disableCr8806Refresh();
  ScriptApp.newTrigger('refreshCr8806Dashboard').timeBased().everyMinutes(15).create();
  SpreadsheetApp.getUi().alert('Dashboard refresh enabled every 15 minutes.');
}

function disableCr8806Refresh() {
  ScriptApp.getProjectTriggers()
    .filter(t => t.getHandlerFunction() === 'refreshCr8806Dashboard')
    .forEach(t => ScriptApp.deleteTrigger(t));
}

function ensureHealthSummarySheet_(ss) {
  let sheet = ss.getSheetByName(HEALTH_SHEET);
  if (!sheet) {
    sheet = ss.insertSheet(HEALTH_SHEET);
    sheet.getRange(1, 1, 1, HEALTH_HEADERS.length).setValues([HEALTH_HEADERS]);
    sheet.setFrozenRows(1);
    sheet.getRange(1, 1, 1, HEALTH_HEADERS.length)
      .setFontWeight('bold').setBackground('#16324f').setFontColor('#ffffff');
  } else {
    const got = sheet.getRange(1, 1, 1, HEALTH_HEADERS.length).getValues()[0];
    if (got.join('|') !== HEALTH_HEADERS.join('|')) {
      throw new Error('HealthDailySummary schema mismatch; no data overwritten.');
    }
  }
  return sheet;
}

// Only *observed* samples count. No synthetic zeroes and no compacted traffic rows.
// A saved day is updated from available raw samples while still inside retention.
function aggregateCr8806Health_(rows) {
  const grouped = {};
  rows.forEach(row => {
    if (Number(row[14])) return;
    const day = String(row[4] || '').slice(0, 10);
    const ts = Number(row[2]);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(day) || !Number.isFinite(ts) || ts <= 0) return;
    if (!grouped[day]) grouped[day] = [];
    grouped[day].push(row);
  });
  return Object.keys(grouped).sort().map(day => {
    const list = grouped[day].sort((a, b) => Number(a[2]) - Number(b[2]));
    const vals = (i, positive) => list.map(r => r[i])
      .filter(v => v !== '' && v != null && Number.isFinite(Number(v)) && (!positive || Number(v) >= 0))
      .map(Number);
    const average = arr => arr.length ? Math.round(arr.reduce((a,b) => a+b, 0) / arr.length * 100) / 100 : '';
    const maximum = arr => arr.length ? Math.max(...arr) : '';
    const cpu = vals(8, true), ram = vals(9, true), temp = vals(10, false), ping = vals(17, true);
    let reboots = 0, gaps = 0;
    for (let i = 1; i < list.length; i++) {
      const prev = list[i-1], cur = list[i];
      if ((prev[1] && cur[1] && prev[1] !== cur[1]) || Number(cur[11]) < Number(prev[11])) reboots++;
      if (Number(cur[2]) - Number(prev[2]) > 900) gaps++;
    }
    const latest = list[list.length - 1];
    return [day, list.length, average(cpu), maximum(cpu), average(ram), maximum(ram),
      average(temp), maximum(temp), average(ping), maximum(ping), ping.length,
      Number(latest[12]) || 0, reboots, gaps, Number(latest[2])];
  });
}

function refreshCr8806Dashboard() {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(15000)) return;
  try {
    const ss = SpreadsheetApp.getActiveSpreadsheet();
    const dashboard = ss.getSheetByName('Dashboard');
    if (!dashboard) return; // must explicitly run setup first
    const raw = ss.getSheetByName(RAW_SHEET);
    const count = raw ? Math.max(0, raw.getLastRow() - 1) : 0;
    const rows = count ? raw.getRange(2, 1, count, HEADER_V4.length).getValues() : [];
    const nonCompacted = rows.filter(r => !Number(r[14]))
      .sort((x,y) => Number(x[2]) - Number(y[2]));
    const latest = nonCompacted[nonCompacted.length - 1] || null;
    const health = ensureHealthSummarySheet_(ss);
    const grouped = aggregateCr8806Health_(nonCompacted);
    const last = health.getLastRow();
    const saved = last > 1 ? health.getRange(2, 1, last - 1, HEALTH_HEADERS.length).getValues() : [];
    const lookup = {};
    saved.forEach((r,i) => { lookup[String(r[0]).slice(0,10)] = i + 2; });
    grouped.forEach(row => {
      // A finalized day's older samples may already have been pruned. Never overwrite
      // a stored complete day with an incomplete raw subset.
      if (lookup[row[0]]) {
        const previous = saved[lookup[row[0]] - 2];
        if (row[1] >= Number(previous[1] || 0)) {
          health.getRange(lookup[row[0]], 1, 1, row.length).setValues([row]);
        }
      } else {
        health.appendRow(row);
      }
    });
    const reporting = !!latest && Number.isFinite(Number(latest[2])) &&
      Date.now() / 1000 - Number(latest[2]) <= 2700;
    dashboard.getRange('B3').setValue(reporting ? 'REPORTING' : 'NO RECENT DATA');
    dashboard.getRange('D3').setValue(latest && latest[17] !== '' ? latest[17] + ' ms' : '—');
    const uptime = latest && latest[11] !== '' ? Number(latest[11]) : NaN;
    dashboard.getRange('F3').setValue(Number.isFinite(uptime) && uptime >= 0
      ? Math.floor(uptime / 86400) + 'd ' + Math.floor((uptime % 86400) / 3600) + 'h ' + Math.floor((uptime % 3600) / 60) + 'm' : '—');
    dashboard.getRange('H3').setValue(latest ? sheetDateText_(latest[3], 'yyyy-MM-dd HH:mm:ss') : '—');
    dashboard.getRange('B7').setValue(latest && latest[8] !== '' ? Number(latest[8]) : '');
    dashboard.getRange('D7').setValue(latest && latest[9] !== '' ? Number(latest[9]) : '');
    dashboard.getRange('F7').setValue(latest && latest[10] !== '' ? Number(latest[10]) : '');
    dashboard.getRange('H7').setFormula('=IFERROR(ARRAYFORMULA(LOOKUP(2;1/(DailySummary!A2:A<>"");DailySummary!F2:F));"")');
    dashboard.getRange('J7').setFormula('=IFERROR(ARRAYFORMULA(LOOKUP(2;1/(MonthlySummary!A2:A<>"");MonthlySummary!F2:F));"")');
    ['B7:C7','D7:E7','F7:G7'].forEach(addr =>
      dashboard.getRange(addr).setNumberFormat('0.0'));
    ['H7:I7','J7:K7'].forEach(addr =>
      dashboard.getRange(addr).setNumberFormat('0.00 "GB"'));
    const total = latest && latest[12] !== '' ? Number(latest[12]) : NaN;
    dashboard.getRange('B11').setValue(Number.isFinite(total) && total >= 0 ? total : '—');
    const band = latest ? String(latest[18] || '') : '';
    const groups = /^\d+\/\d+\/\d+\/\d+$/.test(band) ? band.split('/').map(Number) : null;
    if (groups) {
      const classified = groups.reduce((sum,n) => sum + n, 0);
      const unclassified = Number.isFinite(total) ? Math.max(0, total - classified) : 0;
      dashboard.getRange('D11:H11').setValues([[...groups, unclassified]]);
      dashboard.getRange('B13').setValue('2.4 GHz: ' + groups[0] + '  |  5 GHz: ' + groups[1] +
        '  |  LAN: ' + groups[2] + '  |  Unknown: ' + groups[3] + '  |  Unclassified: ' + unclassified);
    } else {
      dashboard.getRange('D11:H11').clearContent();
      dashboard.getRange('B13').setValue('Connection breakdown unavailable');
    }
    const alerts = [];
    if (!reporting) alerts.push('No recent router data');
    let reboots = 0, gaps = 0;
    const recent = nonCompacted.slice(-96);
    for (let i=1; i<recent.length; i++) {
      const p=recent[i-1], c=recent[i];
      if ((p[1] && c[1] && p[1] !== c[1]) || Number(c[11]) < Number(p[11])) reboots++;
      if (Number(c[2]) - Number(p[2]) > 900) gaps++;
    }
    if (reboots) alerts.push(reboots + ' observed reboot(s)');
    if (gaps) alerts.push(gaps + ' sampling gap(s) >15 min');
    const unverified = ss.getSheetByName(UNVERIFIED_SHEET);
    const invalidCount = unverified ? Math.max(0, unverified.getLastRow() - 1) : 0;
    if (invalidCount) alerts.push(invalidCount + ' unverified sample(s)');
    dashboard.getRange('B15').setValue(alerts.length ? '⚠ ' + alerts.join(' | ') : '✓ No reporting anomalies detected');
    dashboard.getRange('B15:J15').setBackground(alerts.length ? '#4b3524' : '#14382d')
      .setFontColor(alerts.length ? '#fde68a' : '#86efac');
    const detail = ss.getSheetByName('DashboardDetails');
    if (detail) {
      detail.getRange('B3').setFormula('=IFERROR(ARRAYFORMULA(LOOKUP(2;1/(DailySummary!A2:A<>"");DailySummary!F2:F));"")');
      detail.getRange('D3').setFormula('=IFERROR(ARRAYFORMULA(LOOKUP(2;1/(MonthlySummary!A2:A<>"");MonthlySummary!F2:F));"")');
    }
    SpreadsheetApp.flush();
  } finally {
    lock.releaseLock();
  }
}

function buildCr8806Dashboard_(ss) {
  const sheet = ss.getSheetByName('Dashboard');
  sheet.getCharts().forEach(c => sheet.removeChart(c));
  sheet.getRange('A1:K65').breakApart();
  sheet.getRange('A1:K65').clear();
  sheet.setHiddenGridlines(true);
  sheet.setFrozenRows(2);
  sheet.setColumnWidths(1, 11, 112);
  sheet.setRowHeights(1, 17, 30);
  sheet.setRowHeight(1, 44);
  sheet.setRowHeight(7, 48);
  sheet.setRowHeight(11, 46);
  sheet.setRowHeight(15, 36);
  sheet.getRange('A1:K17').setBackground('#0a1020').setFontColor('#e9f2ff');
  sheet.getRange('B1:J1').merge().setValue('CR8806  |  NETWORK OVERVIEW')
    .setFontSize(18).setFontWeight('bold').setBackground('#16324f');
  [['B2','STATUS'],['D2','PING'],['F2','UPTIME'],['H2','LAST REPORT']].forEach(([cell,label]) =>
    sheet.getRange(cell).setValue(label).setFontSize(10).setFontColor('#91a8c2'));
  ['B3:C3','D3:E3','F3:G3','H3:J3'].forEach(addr => sheet.getRange(addr).merge()
    .setBackground('#17263b').setFontSize(12).setFontWeight('bold'));
  sheet.getRange('B5:J5').merge().setValue('ROUTER HEALTH  /  TRAFFIC TOTALS')
    .setFontSize(11).setFontColor('#91a8c2');
  const tiles = [
    ['B6:C6','B7:C7','CPU'],
    ['D6:E6','D7:E7','RAM'],
    ['F6:G6','F7:G7','TEMP °C'],
    ['H6:I6','H7:I7','TODAY (GB)'],
    ['J6:K6','J7:K7','THIS MONTH (GB)']
  ];
  tiles.forEach(([labelCell,valueCell,title]) => {
    sheet.getRange(labelCell).merge().setValue(title).setFontSize(10)
      .setFontColor('#b5c6d9').setBackground('#1e3a5a').setFontWeight('bold');
    sheet.getRange(valueCell).merge().setBackground('#17263b')
      .setFontColor('#ffffff').setFontWeight('bold').setFontSize(17)
      .setHorizontalAlignment('center').setVerticalAlignment('middle');
  });
  sheet.getRange('B9:J9').merge().setValue('CONNECTED DEVICES')
    .setFontSize(11).setFontColor('#91a8c2');
  sheet.getRange('B10').setValue('TOTAL');
  [['D10','2.4 GHz'],['E10','5 GHz'],['F10','LAN'],
   ['G10','UNKNOWN'],['H10','UNCLASSIFIED']].forEach(([cell,label]) =>
    sheet.getRange(cell).setValue(label).setFontColor('#91a8c2').setFontSize(9));
  ['B11:C11','D11','E11','F11','G11','H11'].forEach(addr => sheet.getRange(addr).merge()
    .setBackground('#17263b').setFontWeight('bold').setFontSize(17)
    .setHorizontalAlignment('center').setVerticalAlignment('middle'));
  sheet.getRange('B13:J13').merge().setFontSize(11).setFontColor('#b5c6d9');
  sheet.getRange('B15:J15').merge().setFontSize(11).setFontWeight('bold').setWrap(true);
  const details = ss.getSheetByName('DashboardDetails');
  if (details) sheet.getRange('B17:J17').merge().setFormula(
    '=HYPERLINK("#gid=' + details.getSheetId() + '";"▸ View charts and monthly summary")');
  sheet.getRange('B17:J17').setFontColor('#60a5fa').setFontSize(13).setFontWeight('bold');
  if (details) buildCr8806Details_(ss, details);
}

function buildCr8806Details_(ss, details) {
  details.getCharts().forEach(c => details.removeChart(c));
  details.getRange('A1:Q24').breakApart();
  details.getRange('A1:Q24').clear();
  details.setHiddenGridlines(true);
  details.setColumnWidths(1, 17, 105);
  details.getRange('B1:J1').merge().setValue('CR8806  |  TRAFFIC DETAILS')
    .setFontSize(17).setFontWeight('bold').setBackground('#16324f').setFontColor('#ffffff');
  details.getRange('B2').setValue('LATEST DAY (GB)');
  details.getRange('D2').setValue('LATEST MONTH (GB)');
  details.getRange('B3').setNumberFormat('0.00 "GB"');
  details.getRange('D3').setNumberFormat('0.00 "GB"');
  const main = ss.getSheetByName('Dashboard');
  if (main) details.getRange('H2:J2').merge().setFormula(
    '=HYPERLINK("#gid=' + main.getSheetId() + '";"◂ Back to overview")');
  addCr8806TrafficChart_(ss, details, 'DailySummary', 'Daily traffic', 'B5');
  addCr8806TrafficChart_(ss, details, 'MonthlySummary', 'Monthly traffic', 'J5');
  details.getRange('B22').setValue('MONTHLY SUMMARY').setFontWeight('bold');
  details.getRange('B24').setFormula(
    '=IFERROR(QUERY(MonthlySummary!A:F;"select A,D,E,F where A is not null";1);"")');
  details.getRange('B24:E24').setFontWeight('bold').setBackground('#1e3a5a')
    .setFontColor('#ffffff');
  details.getRange('C25:E100').setNumberFormat('0.00 "GB"');
}

function addCr8806TrafficChart_(ss, dashboard, sourceName, title, anchor) {
  const source = ss.getSheetByName(sourceName);
  if (!source || source.getLastRow() < 2) return;
  const size = source.getLastRow();
  const chart = dashboard.newChart()
    .setChartType(Charts.ChartType.COLUMN)
    .addRange(source.getRange(1, 1, size, 1))
    .addRange(source.getRange(1, 4, size, 2))
    .setNumHeaders(1)
    .setOption('title', title + ' · Download / Upload (GB)')
    .setOption('isStacked', true)
    .setOption('height', 320)
    .setOption('width', 600)
    .setOption('legend', {position:'top'})
    .setOption('colors', ['#3b82f6','#10b981'])
    .setPosition(dashboard.getRange(anchor).getRow(), dashboard.getRange(anchor).getColumn(), 0, 0)
    .build();
  dashboard.insertChart(chart);
}
