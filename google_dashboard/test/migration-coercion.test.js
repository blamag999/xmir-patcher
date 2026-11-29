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
