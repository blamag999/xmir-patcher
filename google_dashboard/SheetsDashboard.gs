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
    .addItem('Refresh dashboard', 'refreshCr8806Dashboard')
    .addItem('Enable 15-minute refresh', 'enableCr8806Refresh')
    .addItem('Disable automatic refresh', 'disableCr8806Refresh')
    .addToUi();
}

function setupCr8806Dashboard() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  if (!ss.getSheetByName('Dashboard')) ss.insertSheet('Dashboard', 0);
  ensureHealthSummarySheet_(ss);
  buildCr8806Dashboard_(ss);
  refreshCr8806Dashboard();
  ss.setActiveSheet(ss.getSheetByName('Dashboard'));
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
    if (!raw || raw.getLastRow() < 2) {
      dashboard.getRange('B5').setValue('No router samples yet');
      return;
    }
    const count = raw.getLastRow() - 1;
    // Read the 7-day retention window only; never migrate or change raw samples.
    const rows = raw.getRange(2, 1, count, HEADER_V4.length).getValues();
    const nonCompacted = rows.filter(r => !Number(r[14]));
    nonCompacted.sort((a,b) => Number(a[2]) - Number(b[2]));
    const latest = nonCompacted[nonCompacted.length - 1];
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
    dashboard.getRange('B5').setValue(latest ? (Date.now() / 1000 - Number(latest[2]) <= 2700 ? 'REPORTING' : 'NO RECENT DATA') : 'NO RECENT DATA');
    dashboard.getRange('D5').setValue(latest && latest[17] !== '' ? latest[17] + ' ms' : '—');
    const uptime = latest ? Number(latest[11]) : NaN;
    dashboard.getRange('F5').setValue(Number.isFinite(uptime) && uptime >= 0
      ? Math.floor(uptime / 86400) + 'd ' + Math.floor((uptime % 86400) / 3600) + 'h ' + Math.floor((uptime % 3600) / 60) + 'm'
      : '—');
    dashboard.getRange('H5').setValue(latest ? sheetDateText_(latest[3], 'yyyy-MM-dd HH:mm:ss') : '—');
    dashboard.getRange('B9').setValue(latest ? Number(latest[8]) : '');
    dashboard.getRange('D9').setValue(latest ? Number(latest[9]) : '');
    dashboard.getRange('F9').setValue(latest && latest[10] !== '' ? Number(latest[10]) : '');
    dashboard.getRange('H9').setValue(latest ? Number(latest[12]) : '');
    dashboard.getRange('B9:D9').setNumberFormat('0.0');
    const split = latest ? /^\d+\/\d+\/\d+\/\d+$/.test(String(latest[18] || '')) ?
      String(latest[18]).split('/').map(Number) : null : null;
    if (split) {
      const unclassified = Math.max(0, Number(latest[12]) - split.reduce((a,b)=>a+b,0));
      dashboard.getRange('B13:F13').setValues([[...split, unclassified]]);
    } else {
      dashboard.getRange('B13:F13').clearContent();
    }
    dashboard.getRange('B17').setFormula('=IFERROR(ARRAYFORMULA(LOOKUP(2;1/(DailySummary!A2:A<>"");DailySummary!F2:F));"")');
    dashboard.getRange('D17').setFormula('=IFERROR(ARRAYFORMULA(LOOKUP(2;1/(MonthlySummary!A2:A<>"");MonthlySummary!F2:F));"")');
    dashboard.getRange('F17').setValue(latest ? sheetDateText_(latest[3], 'yyyy-MM-dd HH:mm:ss') : '—');
    dashboard.getRange('B17:D17').setNumberFormat('0.00 "GB"');
    SpreadsheetApp.flush();
  } finally {
    lock.releaseLock();
  }
}

function buildCr8806Dashboard_(ss) {
  const sheet = ss.getSheetByName('Dashboard');
  sheet.getRange('A1:I22').clear({contentsOnly:false});
  sheet.setHiddenGridlines(true);
  sheet.setFrozenRows(2);
  sheet.setColumnWidths(1, 9, 118);
  sheet.setRowHeight(1, 44);
  sheet.getRange('A1:I2').setBackground('#0d1b2b').setFontColor('#ffffff');
  sheet.getRange('B1:H2').merge().setValue('CR8806  |  NETWORK OVERVIEW')
    .setFontSize(18).setFontWeight('bold').setVerticalAlignment('middle');
  const sections = [{row:4,title:'ROUTER STATUS',labels:['Status','Ping','Uptime','Last report']},
    {row:8,title:'HARDWARE HEALTH',labels:['CPU %','RAM %','Temp °C','Clients']},
    {row:12,title:'CONNECTION TYPES',labels:['2.4 GHz','5 GHz','LAN','Unknown','Unclassified']},
    {row:16,title:'TRAFFIC / LAST SAMPLE',labels:['Latest daily GB','Latest monthly GB','Last sample']}];
  sections.forEach(group => {
    sheet.getRange(group.row-1,2,1,7).merge().setValue(group.title)
      .setBackground('#1e3a5a').setFontColor('#ffffff').setFontWeight('bold');
    const cols = group.row === 12 ? [2,3,4,5,6] : group.row === 16 ? [2,4,6] : [2,4,6,8];
    cols.forEach((col,i) => {
      sheet.getRange(group.row, col).setValue(group.labels[i])
        .setFontWeight('bold').setFontColor('#456078');
      sheet.getRange(group.row+1,col).setFontSize(16).setFontWeight('bold');
    });
  });
  sheet.getRange('B20:H21').merge().setValue('Daily and monthly charts below. Detailed health history: HealthDailySummary. The Web App and Looker Studio share this workbook.')
    .setWrap(true).setFontColor('#64748b');
  sheet.getCharts().forEach(chart => sheet.removeChart(chart));
  addCr8806TrafficChart_(ss, sheet, 'DailySummary', 'Daily traffic', 'B24');
  addCr8806TrafficChart_(ss, sheet, 'MonthlySummary', 'Monthly traffic', 'B43');
}

function addCr8806TrafficChart_(ss, dashboard, sourceName, title, anchor) {
  const source = ss.getSheetByName(sourceName);
  if (!source || source.getLastRow() < 2) return;
  const size = source.getLastRow();
  // Column A is the date/month. Columns D/E are rx_gb/tx_gb.
  // Never graph cumulative byte columns B/C in the same chart.
  const chart = dashboard.newChart()
    .setChartType(Charts.ChartType.COLUMN)
    .addRange(source.getRange(1, 1, size, 1))
    .addRange(source.getRange(1, 4, size, 2))
    .setNumHeaders(1)
    .setOption('title', title + ' · Download / Upload (GB)')
    .setOption('isStacked', true)
    .setOption('height', 340)
    .setOption('width', 850)
    .setOption('legend', {position:'top'})
    .setOption('colors', ['#3b82f6','#10b981'])
    .setPosition(dashboard.getRange(anchor).getRow(), dashboard.getRange(anchor).getColumn(), 0, 0)
    .build();
  dashboard.insertChart(chart);
}
