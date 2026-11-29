const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const context = vm.createContext({
  SpreadsheetApp: {
    getActiveSpreadsheet: () => ({ getSpreadsheetTimeZone: () => 'Asia/Ho_Chi_Minh' }),
  },
  Utilities: {
    formatDate(value, zone, pattern) {
      const parts = new Intl.DateTimeFormat('en-CA', {
        timeZone: zone, hourCycle: 'h23', year: 'numeric', month: '2-digit',
        day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit',
      }).formatToParts(value);
      const fields = Object.fromEntries(parts.map(part => [part.type, part.value]));
      const day = `${fields.year}-${fields.month}-${fields.day}`;
      return pattern === 'yyyy-MM-dd' ? day : `${day} ${fields.hour}:${fields.minute}:${fields.second}`;
    },
  },
});
vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'), context);

test('v3 copy accepts Sheets date and numeric coercion without dropping meaningful fields', () => {
  const source = [
    'sample-a', 'boot-a', '1800000000', '2026-11-29 00:00:00', '2026-11-29', 'eth0',
    '300', '40', '42.0', 25, '41.0', 810, 1, '192.0.2.1', '0', '1', '', '', '',
  ];
  const copied = [...source];
  copied[3] = copied[4] = new Date('2026-11-28T17:00:00Z');
  for (const index of [2, 6, 7, 8, 10, 14, 15]) copied[index] = Number(copied[index]);

  assert.equal(context.verifyV3Copy_(source, copied), true);
  for (const [column, changed] of [
    [0, 'sample-b'], [4, new Date('2026-11-29T17:00:00Z')], [6, 299], [7, 39], [15, 0],
  ]) {
    const damaged = [...copied];
    damaged[column] = changed;
    assert.equal(context.verifyV3Copy_(source, damaged), false, `column ${column} changed`);
  }
});

test('getSheetTimeZone_ caches getSpreadsheetTimeZone across calls', () => {
  let tzCalls = 0;
  const cachedContext = vm.createContext({
    SpreadsheetApp: {
      getActiveSpreadsheet: () => ({
        getSpreadsheetTimeZone: () => {
          tzCalls += 1;
          return 'Asia/Ho_Chi_Minh';
        },
      }),
    },
    Utilities: context.Utilities,
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'), cachedContext);

  const d = new Date('2026-11-28T17:00:00Z');
  assert.equal(cachedContext.sheetDateText_(d, 'yyyy-MM-dd'), '2026-11-29');
  assert.equal(cachedContext.sheetDateText_(d, 'yyyy-MM-dd HH:mm:ss'), '2026-11-29 00:00:00');
  assert.equal(tzCalls, 1);
});

test('month-end retries repair the stored day and keep the legacy aggregation timezone', () => {
  const initialTs = Date.parse('2026-11-30T18:00:00Z') / 1000;
  const props = new Map([
    ['INGEST_TOKEN', 'fixture_ingest'], ['VIEW_TOKEN', 'fixture_view'],
    ['LAST_PRUNED_DATE', '2026-11-29'],
  ]);
  let scriptTz = 'UTC';
  const data = {};
  const ss = {
    getSpreadsheetTimeZone: () => 'Asia/Ho_Chi_Minh',
    getSheetByName: name => data[name],
    insertSheet(name) {
      const rows = [];
      const sheet = {
        rows,
        appendRow: row => rows.push(row),
        getLastRow: () => rows.length,
        getLastColumn: () => rows[0]?.length || 0,
        getMaxRows: () => 1000,
        getRange(top, left, height, width) {
          return {
            getValues: () => Array.from({ length: height }, (_, i) =>
              Array.from({ length: width }, (_, j) => rows[top + i - 1]?.[left + j - 1] ?? '')),
            setValues(values) {
              values.forEach((row, i) => row.forEach((value, j) => {
                (rows[top + i - 1] ??= [])[left + j - 1] = value;
              }));
            },
          };
        },
      };
      data[name] = sheet;
      return sheet;
    },
  };
  const fixture = vm.createContext({
    SpreadsheetApp: { getActiveSpreadsheet: () => ss, flush() {} },
    PropertiesService: {
      getScriptProperties: () => ({ getProperty: key => props.get(key), setProperty: (key, value) => props.set(key, value) }),
    },
    Session: { getScriptTimeZone: () => scriptTz },
    LockService: { getScriptLock: () => ({ tryLock: () => true, releaseLock() {} }) },
    Utilities: context.Utilities,
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8') +
    '\njsonOut_ = value => value;', fixture);

  const raw = ss.insertSheet('RawSamples');
  raw.appendRow(vm.runInContext('HEADER_V4', fixture));
  // Sheets may deserialize a stored calendar day as midnight in the sheet timezone.
  raw.appendRow(['retry', 'boot', initialTs, '2026-11-30 18:00:00',
    new Date('2026-11-29T17:00:00Z'), 'eth0', 100, 20, 1, 1, 1, 1, 1, '', 0, 1, '', '', '']);

  function post(id, ts, rx, tx) {
    return fixture.doPost({ postData: { contents: JSON.stringify({
      secret: 'fixture_ingest', samples: [{ id, ts, rx, tx, gen: 3 }],
    }) } });
  }
  function totals(sheet) {
    return data[sheet].rows.slice(1).map(row => Array.from(row).slice(0, 3));
  }
  assert.equal(post('retry', initialTs, 100, 20).added, 0);
  assert.equal(props.get('TRAFFIC_TIME_ZONE'), 'UTC');
  assert.deepEqual(totals('DailySummary'), [['2026-11-30', 100, 20]]);

  scriptTz = 'Asia/Ho_Chi_Minh';
  const result = post('retry', initialTs + 8 * 3600, 100, 20);
  assert.equal(result.ok, true);
  assert.equal(result.acked_ids[0], 'retry');
  assert.equal(post('new', initialTs + 300, 40, 7).added, 1);
  assert.deepEqual(totals('DailySummary'), [['2026-11-30', 140, 27]]);
  assert.deepEqual(totals('MonthlySummary'), [['2026-11', 140, 27]]);
  assert.equal(props.get('LAST_PRUNED_DATE'), '2026-11-29');

  // An empty deployment can adopt its own sheet timezone independently.
  props.delete('TRAFFIC_TIME_ZONE');
  props.delete('LAST_PRUNED_DATE');
  scriptTz = 'UTC';
  const empty = { getSheetByName: () => null };
  const emptyProps = { getProperty: key => props.get(key), setProperty: (key, value) => props.set(key, value) };
  assert.equal(fixture.getTrafficTimeZone_(empty, emptyProps), 'Asia/Ho_Chi_Minh');
});

test('Dashboard serializes text without closing its containing script', () => {
  const text = ['</script>', '<img src=x onerror=alert(1)>', '&\u2028\u2029'].join('');
  const serialized = context.serializeDashboardData_({ iface: text });
  assert.doesNotMatch(serialized, /[<>&\u2028\u2029]/);
  assert.deepEqual(JSON.parse(serialized), { iface: text });
  const dashboard = fs.readFileSync(path.join(__dirname, '..', 'Dashboard.html'), 'utf8');
  assert.match(dashboard, /insertCell\(\)\.textContent = m\.month/);
  assert.doesNotMatch(dashboard, /\.innerHTML\s*=/);
});
