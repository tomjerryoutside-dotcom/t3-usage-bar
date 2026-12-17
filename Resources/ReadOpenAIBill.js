// This task owns only its own page. No cookie, key or API request interception.
const name = 'T3 Usage Bar · OpenAI 额度发放记录';
const url = 'https://platform.openai.com/settings/organization/billing/credit-grants';
const emit = result => console.log('T3BILL ' + JSON.stringify(result));

function grantRow(table, amount, nowMs = Date.now()) {
  const number = text => Number(text.replaceAll(',', ''));
  const usd = /^(?:US\s*)?\$\s*([\d,]+\.\d{2})\s*\/\s*(?:US\s*)?\$\s*([\d,]+\.\d{2})$/i;
  const translated = /^([\d,]+\.\d{2})\s*美元\s*\/\s*([\d,]+\.\d{2})\s*美元$/;
  const active = [], depleted = [];
  for (const cells of table) {
    if (cells.length !== 4) continue;
    const [received, status, balance, expires] = cells.map(s => s.replace(/[\u200b-\u200f\u2066-\u2069]/g, '').replace(/\s+/g, ' ').trim());
    const m = balance.match(usd) || balance.match(translated);
    if (!m || number(m[2]) !== amount) continue;
    const parseDate = s => {
      const zh = s.match(/^(\d{4})年\s*(\d+)月\s*(\d+)日$/);
      if (zh) return Date.UTC(+zh[1], +zh[2]-1, +zh[3]);
      if (!/^(?:[a-z]{3,9} \d{1,2}, \d{4}|\d{4}-\d{2}-\d{2})$/i.test(s)) return NaN;
      return Date.parse(s.includes(',') ? s + ' UTC' : s);
    };
    const start = parseDate(received), end = parseDate(expires);
    const value = number(m[1]);
    if (!(start < end && nowMs <= end + 38 * 3600_000 && value >= 0 && value <= amount)) continue;
    const row = {balance: value, expiry: new Date(end).toISOString().slice(0, 10)};
    if (/^(Available|Active|可用|可用的|有效|生效中)$/i.test(status)) {
      active.push(row);
    } else if (value === 0 && nowMs >= start - 14 * 3600_000 &&
               /^(Inactive|Used|Depleted|Exhausted|已用完|不可用|未激活|已停用|无效)$/i.test(status)) {
      depleted.push({start, end, row});
    }
  }
  if (active.length) return active.length === 1 ? active[0] : null;
  const [latest, second] = depleted.sort((a, b) => b.end - a.end || b.start - a.start);
  if (!latest || (latest.end === second?.end && latest.start === second.start)) return null;
  return latest.row;
}

// This function runs in the page, both while polling and when taking the receipt.
function billPage(polling) {
  const login = location.pathname.startsWith('/login');
  const project = [...document.links].filter(a => a.origin === location.origin)
    .map(a => a.pathname.match(/^\/settings\/(proj_[a-zA-Z0-9_-]+)(?:\/|$)/)?.[1]).find(Boolean);
  const rows = [...document.querySelectorAll('table tbody tr')].map(tr => [...tr.cells].map(td => td.innerText));
  const ready = rows.some(cells => cells.length === 4 && /\$|美元/.test(cells[2])) ||
    /No credit grants|暂无(?:赠额|额度|记录|数据|信用额度|$)/im.test(document.querySelector('main, [role="main"]')?.innerText ?? '');
  if (polling) return login || Boolean(project && ready);
  if (location.origin !== 'https://platform.openai.com' || login) return {status:'login'};
  if (location.pathname !== '/settings/organization/billing/credit-grants' || !ready) return {status:'unavailable'};
  return {project, rows};
}

async function readBill(page, expected) {
  await page.goto(url);
  await page.waitForFunction(billPage, true, {timeout: 15000}).catch(() => {});
  const data = await page.evaluate(billPage, false);
  if (data.status) return data;
  if (!data.project) return {status:'identity'};
  const { createHash } = await import('node:crypto');
  if (createHash('sha256').update(data.project).digest('hex') !== expected.projectDigest) return {status:'identity'};
  const row = grantRow(data.rows, expected.amount);
  return row ? {status:'ok', ...row} : {status:'noGrant'};
}

const spaces = await listTaskSpaces();
const prior = spaces.find(s => s.name === name);
if (mode === 'finish') {
  if (prior?.ownership === 'agent' && String(prior.id) === spaceID) {
    const task = await useTaskSpace(name);
    await task.finish({keep:[]});
  }
} else if (prior && prior.ownership !== 'agent') {
  emit({status:'busy'});
} else {
  const task = prior ? await useTaskSpace(name) : await createTaskSpace(name);
  let result;
  try {
    const page = prior ? (await task.tabs()).find(t => t.openedBy !== 'unknown')?.page : task.page('p1');
    result = await readBill(page ?? await task.newPage(), expected);
  }
  catch { result = {status:'unavailable'}; }
  emit({...result, spaceID:String(task.spaceId)});
}
