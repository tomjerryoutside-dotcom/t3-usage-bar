import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';

// Run the bundled ego script with no browser or matching task space.
const source = await readFile(new URL('../Resources/ReadOpenAIBill.js', import.meta.url), 'utf8');
const AsyncFunction = (async () => {}).constructor;
const reader = new AsyncFunction('mode', 'listTaskSpaces', 'document', 'location', 'console',
  source + '\nreturn {grantRow, billPage};');
const document = {links: [], querySelectorAll: () => [], querySelector: () => null};
const location = new URL('https://platform.openai.com/settings/organization/billing/credit-grants');
const {grantRow, billPage} = await reader('finish', async () => [], document, location);
const row = (status, money, start = 'Nov 22, 2026', end = 'Dec 22, 2026') => [start, status, money, end];
const active = row('Available', '$190.76 / $200.00');
const zero = row('Inactive', 'US$0.00 / US$200.00');
const other = row('Inactive', 'US$0.00 / US$109.00', 'Nov 05, 2026', '-');
const renewal = row('Available', '$200.00 / $200.00', 'Dec 22, 2026', 'Jan 22, 2027');
const match = (rows, at = '2026-12-17') => grantRow(rows, 200, Date.parse(at));
const exhausted = {balance: 0, expiry: '2026-12-22'};

test('available balance and exhausted live table', () => {
  assert.deepEqual(match([active]), {balance: 190.76, expiry: '2026-12-22'});
  assert.deepEqual(match([zero, other]), exhausted);
});
test('renewal takes priority in both orders', () => {
  for (const rows of [[zero, renewal], [renewal, zero]]) {
    assert.deepEqual(match(rows, '2026-12-22'), {balance: 200, expiry: '2027-01-22'});
  }
});
test('invalid or ambiguous balances', () => {
  for (const rows of [[row('Inactive', 'US$50.00 / US$200.00')], [row('Active', '$0.00 / $109.00')],
    [row('Available', '$200.01 / $200.00')], [active, active, zero], [zero, zero],
    [row('Used', '$0.00 / $200.00', 'Dec 22, 2026')], [other]]) assert.equal(match(rows), null);
});
test('UTC date grace bounds', () => {
  assert.equal(match([zero], '2026-12-25'), null);
  assert.equal(match([active], '2026-12-25'), null);
  assert.equal(match([zero], '2026-11-21T09:59:59Z'), null);
  assert.deepEqual(match([zero], '2026-11-21T10:00:00Z'), exhausted);
  assert.deepEqual(match([zero], '2026-12-23T14:00:00Z'), exhausted);
  assert.equal(match([zero], '2026-12-23T14:00:01Z'), null);
});
test('most recent depletion wins unless tied', () => {
  const next = row('Exhausted', '$0.00 / $200.00', 'Dec 22, 2026', 'Jan 22, 2027');
  assert.deepEqual(match([zero, next], '2026-12-22'), {balance: 0, expiry: '2027-01-22'});
  const earlier = row('Used', '$0.00 / $200.00', 'Nov 21, 2026');
  assert.deepEqual(match([earlier, earlier, zero]), exhausted);
});
test('Chinese date, status and currency', () => {
  assert.deepEqual(match([['2026年11月22日', '已用完', '0.00 美元 / 200.00 美元', '2026年12月22日']]), exhausted);
  assert.equal(match([row('可用', '10.00 美元 / 200.00 美元')]).balance, 10);
});
test('skeleton is unavailable until the table or explicit empty state renders', () => {
  document.links = [new URL('/settings/proj_x', location)];
  document.querySelectorAll = () => [{cells: [{innerText: ''}]}];
  assert.equal(billPage(true), false);
  assert.deepEqual(billPage(false), {status: 'unavailable'});
  for (const innerText of ['No credit grants', '暂无']) {
    document.querySelector = () => ({innerText});
    assert.equal(billPage(true), true);
  }
  document.querySelector = () => null;
  document.querySelectorAll = () => [{cells: zero.map(innerText => ({innerText}))}];
  assert.equal(billPage(true), true);
  document.links = [];
  assert.equal(billPage(true), false);
  location.pathname = '/login';
  assert.equal(billPage(true), true);
});
test('user-owned space is busy and never touched', async () => {
  const prior = {name: 'T3 Usage Bar · OpenAI 额度发放记录', ownership: 'user'};
  let output;
  await reader('read', async () => [prior], document, location, {log: text => { output = text; }});
  assert.equal(output, 'T3BILL {"status":"busy"}');
});
