#!/usr/bin/env node
// #3746 — PC order detail four-section settlement display real DOM evidence.
// Usage: node scripts/verify-3746-ui.mjs screenshot|status
// Emits R2_* / R3_* tokens; exit 0 only when all assertions pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT_DIR = resolve(ROOT, 'tmp/verify-3746')

function findChrome() {
  const base = resolve(process.env.HOME || '/root', '.cache/ms-playwright')
  if (!existsSync(base)) return null
  const dirs = readdirSync(base)
  const ordered = [
    ...dirs.filter((d) => d.startsWith('chromium_headless_shell-')),
    ...dirs.filter((d) => d.startsWith('chromium-')),
  ]
  for (const dir of ordered) {
    for (const rel of [
      'chrome-headless-shell-linux64/chrome-headless-shell',
      'chrome-linux/chrome',
      'chrome-linux64/chrome',
    ]) {
      const candidate = resolve(base, dir, rel)
      if (existsSync(candidate)) return candidate
    }
  }
  return null
}

const CHROME = findChrome()
if (!CHROME) {
  console.error('CHROMIUM_NOT_FOUND')
  process.exit(2)
}

const PAGE_PRELUDE = `
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));
const CALLS = [];
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
async function waitFor(fn, timeout = 6000) {
  const start = Date.now();
  while (Date.now() - start < timeout) {
    try { if (fn()) return true; } catch {}
    await wait(50);
  }
  try { return !!fn(); } catch { return false; }
}
function encode64(text) {
  const bytes = new TextEncoder().encode(text);
  let binary = '';
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}
function publish(payload) {
  const pre = document.createElement('pre');
  pre.id = 'result';
  pre.textContent = encode64(JSON.stringify(payload));
  document.body.appendChild(pre);
}
function makeResponse(status, body) {
  return {
    ok: status >= 200 && status < 300,
    status: status,
    headers: { get: () => null },
    json: async () => body,
    text: async () => JSON.stringify(body),
    clone() { return makeResponse(status, body); },
  };
}
async function installFetch(handler) {
  window.fetch = async (url, options) => {
    const method = ((options && options.method) || 'GET').toUpperCase();
    const target = String(url);
    let parsedBody = null;
    if (options && typeof options.body === 'string') {
      try { parsedBody = JSON.parse(options.body); } catch { parsedBody = options.body; }
    }
    CALLS.push({ url: target, method: method, body: parsedBody });
    const result = await handler(target, method, parsedBody);
    return makeResponse(result[0], result[1]);
  };
}
function setTestStorage() {
  const payload = { exp: Math.floor(Date.now() / 1000) + 3600 };
  const token = 'x.' + encode64(JSON.stringify(payload)).replace(/=+$/, '') + '.y';
  localStorage.setItem('token', token);
  localStorage.setItem('token_expiry', String(Date.now() + 3600 * 1000));
  localStorage.setItem('permission_mapping', '{}');
  localStorage.setItem('user_info', '{}');
  localStorage.setItem('user_sys_perm', '0');
  localStorage.setItem('user_cus_perm', '0');
}
const RGB = {
  black: 'rgb(0, 0, 0)',
  gray: 'rgb(113, 113, 122)',
  green: 'rgb(22, 163, 74)',
  red: 'rgb(239, 68, 68)',
  orange: 'rgb(245, 158, 11)',
  blue: 'rgb(37, 99, 235)',
};
function el(testid) {
  return document.querySelector('[data-testid="' + testid + '"]');
}
function textOf(testid) {
  const node = el(testid);
  return node ? (node.textContent || '') : '';
}
function colorOf(testid) {
  const node = el(testid);
  return node ? getComputedStyle(node).color : '';
}
function fullText() {
  return (document.body && document.body.textContent) || '';
}
const FORBIDDEN = [
  '应退款', '乐币账户', '现金账户', '-1 点', '-9 点',
  '退款合计', '净支出', '净额', '（折后）应付', '仅',
  '押金退款中', '退款 · 微信', '退款（wechat_pay）',
];
`;

const SCREENSHOT_BODY = `
function baseOrder(id) {
  return {
    id: id,
    order_no: 'ORD-' + id,
    status: 'completed',
    instrument_id: 'inst-3746',
    instrument_sn: 'SN-3746',
    lease_term: 1,
    start_date: '2026-12-01',
    end_date: '2027-01-01',
    fee_detail: {
      paid_block: {
        contract_rent: { amount: 1000, date: '2026-12-01', tiers: [{ tier: 1, rate: 100, days: 10, subtotal: 1000 }] },
        deposit: { amount: 0 },
        renewals: [],
        subtotal: 1000,
      },
      payable_block: {
        actual_rent: { amount: 100, days: 1, tiers: [{ tier: 1, rate: 100, days: 1, subtotal: 100 }] },
        discount_amount: 0,
        overdue_fee: { amount: 0, days: 0 },
        shipping_fee: { amount: 100 },
        damage_fee: { amount: 100 },
        subtotal: 300,
      },
      net_block: { direction: 'refund', amount: 999, items: [] },
      points_account: {
        used_points: 10, cap_points: 10, consumed_points: 1, refund_points: 9,
        used_cents: 1000, consumed_cents: 100, refund_cents: 900,
      },
      cash_account: {
        cash_paid_collected_cents: 0, cash_paid_net_cents: 0,
        cash_refundable_cents: 0, cash_shortfall_cents: 200,
        net_cash_cents: -200, net_cash_direction: 'shortfall',
        cash_refundable_gross_cents: 0, payable_shortfall_gross_cents: 200,
      },
      payable_account: {
        rent_list_cents: 100, coupon_discount_cents: 0, rent_after_coupon_cents: 100,
        overdue_fee_cents: 0, shipping_fee_cents: 100, damage_fee_cents: 100,
        disputed_amount_cents: 0, payable_total_cents: 300,
      },
    },
    settlement: {
      refund_method: 'wechat',
      refund_status: 'pending',
      payable_shortfall: 200,
      breakdown: { prepaid_points_used_cents: 0 },
    },
    payment_records: [],
    refund_records: [],
  };
}

function sumOrder(id) {
  const order = baseOrder(id);
  order.fee_detail.payable_block.subtotal = 999;
  order.fee_detail.payable_block.shipping_fee.amount = 100;
  order.fee_detail.payable_block.damage_fee.amount = 100;
  order.fee_detail.payable_block.actual_rent.amount = 100;
  order.fee_detail.payable_account.payable_total_cents = 300;
  return order;
}

function legacyOrder(id) {
  const order = baseOrder(id);
  order.fee_detail = {
    paid_block: {
      contract_rent: { amount: 1000, date: '2026-12-01', tiers: [{ tier: 1, rate: 100, days: 10, subtotal: 1000 }] },
      deposit: { amount: 0 },
      renewals: [],
      subtotal: 1000,
    },
    payable_block: {
      actual_rent: { amount: 100, days: 1, tiers: [] },
      discount_amount: 0,
      overdue_fee: { amount: 0, days: 0 },
      shipping_fee: { amount: 100 },
      subtotal: 200,
    },
    net_block: { direction: 'refund', amount: 500, items: [] },
  };
  order.settlement = { refund_method: 'wechat', refund_status: 'completed', cash_refundable: 0 };
  return order;
}

async function main() {
  setTestStorage();
  let currentOrder = null;
  await installFetch(async (url, method) => {
    if (url.includes('/logs')) return [200, { code: 20000, data: { logs: [], total: 0 } }];
    if (url.includes('/api/public/instruments/')) return [200, { code: 20000, data: { sn: 'SN-3746', name: 'Test' } }];
    if (url.includes('/agreement')) return [200, { code: 20000, data: {} }];
    if (url.includes('/api/orders/') && method === 'GET' && currentOrder) {
      return [200, { code: 20000, data: currentOrder }];
    }
    return [200, { code: 20000, data: {} }];
  });
  const rootEl = document.getElementById('root');
  async function mount(order) {
    currentOrder = order;
    const root = createRoot(rootEl);
    root.render(
      React.createElement(MemoryRouter, { initialEntries: ['/orders/' + order.id] },
        React.createElement(Routes, null,
          React.createElement(Route, { path: '/orders/:id', element: React.createElement(OrderDetail) })
        )
      )
    );
    await waitFor(() => !!el('settlement-section-status') && !!el('settlement-section-paid'));
    await wait(120);
    return root;
  }
  async function unmount(root) {
    root.unmount();
    rootEl.innerHTML = '';
    await wait(60);
  }
  function sectionText(id) { return textOf(id); }

  // 1. Screenshot shape fixture.
  let root = await mount(baseOrder('o-3746-a'));
  const sectionOrder = Array.from(document.querySelectorAll('[data-testid^="settlement-section-"]'))
    .map((node) => node.getAttribute('data-testid'));
  const full = fullText();
  const paidText = sectionText('settlement-section-paid');
  const payableText = sectionText('settlement-section-payable');
  const splitText = sectionText('settlement-section-split');
  const statusText = sectionText('settlement-section-status');

  const fourSections = JSON.stringify(sectionOrder) === JSON.stringify([
    'settlement-section-paid', 'settlement-section-payable', 'settlement-section-split', 'settlement-section-status',
  ]) &&
    paidText.includes('实付部分') && payableText.includes('实际应付部分') &&
    splitText.includes('分账结算') && splitText.includes('乐币明细') && splitText.includes('现金明细') &&
    statusText.includes('结算状态与操作') &&
    splitText.indexOf('乐币明细') < splitText.indexOf('现金明细') &&
    !!el('settlement-split-points') && !!el('settlement-split-cash');

  const paidOk = paidText.includes('合同租金') && paidText.includes('12月1日') &&
    paidText.includes('¥10.00') && paidText.includes('第1阶梯') &&
    paidText.includes('¥1.00/天 × 10天 = ¥10.00') &&
    paidText.includes('押金：免押金') && paidText.includes('¥0.00') &&
    paidText.includes('合计实付') && textOf('amount-total-paid').trim() === '¥10.00' &&
    paidText.includes('支付构成') && paidText.includes('乐币消耗') &&
    paidText.includes('10 点') && paidText.includes('面值 ¥10.00') &&
    paidText.includes('现金实付') && textOf('amount-cash-paid').trim() === '¥0.00' &&
    !!el('settlement-paid-composition') && !!el('amount-points-used') &&
    !!el('amount-paid-face') && !el('amount-prepaid-used');

  const payableOk = payableText.includes('实际租金') && payableText.includes('¥1.00') &&
    payableText.includes('第1阶梯') && payableText.includes('物流费') &&
    payableText.includes('损坏赔偿') && payableText.includes('实际应付合计') &&
    textOf('amount-total-payable').trim() === '¥3.00' &&
    textOf('amount-damage').trim() === '¥1.00' &&
    payableText.includes('支付构成') && payableText.includes('乐币消耗') &&
    payableText.includes('1 点') && payableText.includes('面值 ¥1.00') &&
    payableText.includes('现金应付') && textOf('amount-cash-payable').trim() === '¥2.00' &&
    !!el('settlement-payable-composition') && !!el('amount-points-consumed') &&
    !!el('amount-payable-face');

  const splitPointsOk = splitText.includes('乐币明细') && splitText.includes('使用乐币') &&
    textOf('amount-points-used-split').trim() === '10 点' &&
    splitText.includes('本单消耗') && textOf('amount-points-consumed-split').trim() === '1 点（面值 ¥1.00）' &&
    splitText.includes('退还乐币') && textOf('amount-points-refunded').trim() === '9 点（面值 ¥9.00）' &&
    !full.includes('-1 点') && !full.includes('-9 点') &&
    !splitText.includes('乐币账户');

  const splitCashOk = splitText.includes('现金明细') && splitText.includes('已收现金') &&
    textOf('amount-cash-collected').trim() === '¥0.00' &&
    splitText.includes('应补缴现金') && textOf('amount-cash-shortfall').trim() === '¥2.00' &&
    !splitText.includes('应退现金') && !el('amount-cash-refund') &&
    splitText.includes('其中：物流费') && textOf('cash-detail-shipping').trim() === '¥1.00' &&
    splitText.includes('其中：损坏赔偿') && textOf('cash-detail-damage').trim() === '¥1.00' &&
    !splitText.includes('其中：逾期费') && !el('cash-detail-overdue') &&
    !splitText.includes('现金账户');

  const negatives = FORBIDDEN.every((word) => !full.includes(word)) &&
    !(full.includes('应退现金') && full.includes('应补缴现金')) &&
    full.includes('待补缴') && !full.includes('去补缴');

  const colorsOk = colorOf('amount-total-paid') === RGB.black &&
    colorOf('amount-total-payable') === RGB.black &&
    colorOf('amount-damage') === RGB.red &&
    colorOf('amount-points-refunded') === RGB.green &&
    colorOf('amount-cash-collected') === RGB.gray &&
    colorOf('amount-paid-face') === RGB.gray &&
    colorOf('amount-payable-face') === RGB.gray &&
    colorOf('amount-cash-paid') === RGB.gray &&
    colorOf('amount-cash-shortfall') === RGB.red &&
    colorOf('settlement-status-badge') === RGB.orange &&
    textOf('settlement-status-badge').trim() === '待补缴';

  await unmount(root);

  // 2. Mismatched subtotal (999) must not be recomputed from items.
  root = await mount(sumOrder('o-3746-b'));
  const sumText = fullText();
  const noClientSum = textOf('amount-total-payable').trim() === '¥9.99' &&
    !sumText.includes('实际应付合计¥3.00') && !sumText.includes('实际应付合计 ¥3.00');
  await unmount(root);

  // 3. Legacy fixture without account objects.
  root = await mount(legacyOrder('o-3746-c'));
  const legacyText = fullText();
  const legacyOk = !!el('settlement-section-paid') && !!el('settlement-section-payable') &&
    !!el('settlement-section-status') && !el('settlement-section-split') &&
    !legacyText.includes('分账结算') && !legacyText.includes('应退款') &&
    !legacyText.includes('乐币账户') && !legacyText.includes('现金账户') &&
    !legacyText.includes('净额') && !legacyText.includes('（折后）应付') &&
    legacyText.includes('合计实付') && legacyText.includes('实际应付合计');
  await unmount(root);

  publish({
    fourSections: !!fourSections,
    paidOk: !!paidOk,
    payableOk: !!payableOk,
    splitPointsOk: !!splitPointsOk,
    splitCashOk: !!splitCashOk,
    negatives: !!negatives,
    colorsOk: !!colorsOk,
    noClientSum: !!noClientSum,
    legacyOk: !!legacyOk,
    sectionOrder: sectionOrder,
    errors: ERRORS,
  });
}
main();
`;

const STATUS_BODY = `
function baseOrder(id) {
  return {
    id: id,
    order_no: 'ORD-' + id,
    status: 'completed',
    instrument_id: 'inst-3746',
    lease_term: 1,
    start_date: '2026-12-01',
    end_date: '2027-01-01',
    fee_detail: {
      paid_block: {
        contract_rent: { amount: 1000, date: '2026-12-01', tiers: [] },
        deposit: { amount: 0 },
        renewals: [],
        subtotal: 1000,
      },
      payable_block: {
        actual_rent: { amount: 100, days: 1, tiers: [] },
        discount_amount: 0,
        overdue_fee: { amount: 0, days: 0 },
        shipping_fee: { amount: 100 },
        damage_fee: { amount: 0 },
        subtotal: 200,
      },
      net_block: { direction: 'refund', amount: 999, items: [] },
      points_account: {
        used_points: 10, consumed_points: 1, refund_points: 0,
        used_cents: 1000, consumed_cents: 100, refund_cents: 0,
      },
      cash_account: {
        cash_paid_collected_cents: 1000, cash_refundable_cents: 0, cash_shortfall_cents: 0,
        net_cash_cents: 0, net_cash_direction: 'none',
      },
      payable_account: {
        rent_list_cents: 100, coupon_discount_cents: 0, rent_after_coupon_cents: 100,
        overdue_fee_cents: 0, shipping_fee_cents: 100, damage_fee_cents: 0,
        disputed_amount_cents: 0, payable_total_cents: 200,
      },
    },
    settlement: {
      refund_method: 'wechat',
      refund_status: 'completed',
      payable_shortfall: 0,
      breakdown: { prepaid_points_used_cents: 0 },
    },
    payment_records: [],
    refund_records: [],
  };
}
function setCash(order, patch) {
  order.fee_detail.cash_account = { ...order.fee_detail.cash_account, ...patch };
}
function setPoints(order, patch) {
  order.fee_detail.points_account = { ...order.fee_detail.points_account, ...patch };
}

async function main() {
  setTestStorage();
  let currentOrder = null;
  await installFetch(async (url, method) => {
    if (url.includes('/logs')) return [200, { code: 20000, data: { logs: [], total: 0 } }];
    if (url.includes('/api/public/instruments/')) return [200, { code: 20000, data: { sn: 'SN-3746' } }];
    if (url.includes('/agreement')) return [200, { code: 20000, data: {} }];
    if (url.includes('/api/orders/') && method === 'GET' && currentOrder) {
      return [200, { code: 20000, data: currentOrder }];
    }
    return [200, { code: 20000, data: {} }];
  });
  const rootEl = document.getElementById('root');
  async function mount(order) {
    currentOrder = order;
    const root = createRoot(rootEl);
    root.render(
      React.createElement(MemoryRouter, { initialEntries: ['/orders/' + order.id] },
        React.createElement(Routes, null,
          React.createElement(Route, { path: '/orders/:id', element: React.createElement(OrderDetail) })
        )
      )
    );
    await waitFor(() => !!el('settlement-section-status'));
    await wait(100);
    return root;
  }
  async function unmount(root) {
    root.unmount();
    rootEl.innerHTML = '';
    await wait(50);
  }
  function badge() {
    const node = el('settlement-status-badge');
    return node ? { text: (node.textContent || '').trim(), color: getComputedStyle(node).color } : null;
  }
  function refundStatus() {
    const node = el('refund-status');
    return node ? { text: (node.textContent || '').trim(), color: getComputedStyle(node).color } : null;
  }
  const results = {};

  // a. deposit_refunding + refunding
  let order = baseOrder('s-a');
  order.status = 'deposit_refunding';
  order.settlement.refund_status = 'refunding';
  let root = await mount(order);
  results.a = { badge: badge(), refund: refundStatus() };
  await unmount(root);

  // b. completed + completed + cash direction refund
  order = baseOrder('s-b');
  setCash(order, { net_cash_direction: 'refund', cash_refundable_cents: 500, net_cash_cents: 500 });
  root = await mount(order);
  results.b = { badge: badge(), refund: refundStatus() };
  await unmount(root);

  // c. completed + completed + direction none + refund points
  order = baseOrder('s-c');
  setPoints(order, { refund_points: 2, refund_cents: 200 });
  root = await mount(order);
  results.c = { badge: badge(), refund: refundStatus() };
  await unmount(root);

  // d. completed + completed + none + no refund
  order = baseOrder('s-d');
  root = await mount(order);
  results.d = { badge: badge(), refund: refundStatus() };
  await unmount(root);

  // e. completed + failed
  order = baseOrder('s-e');
  order.settlement.refund_status = 'failed';
  root = await mount(order);
  results.e = { badge: badge(), refund: refundStatus() };
  await unmount(root);

  // f. completed + payable_shortfall 2500
  order = baseOrder('s-f');
  order.settlement.refund_status = 'pending';
  order.settlement.payable_shortfall = 2500;
  root = await mount(order);
  const hint = document.querySelector('[data-testid="shortfall-staff-hint"]');
  results.f = {
    badge: badge(),
    amount: textOf('shortfall-amount').trim(),
    amountColor: colorOf('shortfall-amount'),
    hint: hint ? (hint.textContent || '').trim() : '',
    hintColor: colorOf('shortfall-staff-hint'),
    hasGoPay: fullText().includes('去补缴'),
    full: fullText(),
  };
  await unmount(root);

  // g. completed + cash_shortfall snapshot (paid)
  order = baseOrder('s-g');
  setCash(order, { net_cash_direction: 'none', cash_shortfall_cents: 200 });
  root = await mount(order);
  const paidHint = document.querySelector('[data-testid="shortfall-staff-paid-hint"]');
  results.g = {
    paidHint: paidHint ? (paidHint.textContent || '').trim() : '',
    paidColor: colorOf('shortfall-staff-paid-hint'),
    hasPendingHint: !!el('shortfall-staff-hint'),
    full: fullText(),
  };
  await unmount(root);

  // h. cancelled + same snapshot
  order = baseOrder('s-h');
  order.status = 'cancelled';
  setCash(order, { net_cash_direction: 'none', cash_shortfall_cents: 200 });
  root = await mount(order);
  results.h = {
    full: fullText(),
    hasPaidHint: !!el('shortfall-staff-paid-hint'),
    hasPendingHint: !!el('shortfall-staff-hint'),
  };
  await unmount(root);

  // i. records on a non-terminal status (deposit_refunding)
  order = baseOrder('s-i');
  order.status = 'deposit_refunding';
  order.settlement.refund_status = 'refunding';
  order.payment_records = [
    { id: 'p1', method: 'jsapi', amount: 1000, created_at: '2026-12-01T10:00:00Z' },
    { id: 'p2', method: 'waived', amount: 100, coupon_discount: 100, created_at: '2026-12-01T10:01:00Z' },
  ];
  order.refund_records = [
    { id: 'r1', method: 'wechat_pay', amount: 500, created_at: '2026-12-02T10:00:00Z' },
    { id: 'r2', method: 'cash_withdrawal', amount: 100, created_at: '2026-12-02T10:01:00Z' },
    { id: 'r3', method: 'gift_points', amount: 200, created_at: '2026-12-02T10:02:00Z' },
    { id: 'r4', method: 'prepaid', amount: 100, created_at: '2026-12-02T10:03:00Z' },
    { id: 'r5', method: 'unknown', amount: 10, created_at: '2026-12-02T10:04:00Z' },
  ];
  root = await mount(order);
  const recordText = fullText();
  const groupNodes = Array.from(document.querySelectorAll('[data-testid^="refund-group-"]'));
  const groupIds = groupNodes.map((n) => n.getAttribute('data-testid'));
  results.i = {
    hasRecords: !!el('settlement-records'),
    recordText: recordText,
    groupIds: groupIds,
    cashGroupText: textOf('refund-group-cash'),
    pointsGroupText: textOf('refund-group-points'),
    otherGroupText: textOf('refund-group-other'),
  };
  await unmount(root);

  // 7 combos for cash direction exclusivity.
  const combos = [
    {
      name: 'cash_only',
      expected: '应退现金',
      apply: (o) => setCash(o, { net_cash_direction: 'refund', cash_refundable_cents: 500, cash_shortfall_cents: 0, net_cash_cents: 500 }),
    },
    {
      name: 'points_cancel',
      expected: '无需现金退补',
      apply: (o) => {
        o.status = 'cancelled';
        setPoints(o, { refund_points: 5, refund_cents: 500 });
      },
    },
    {
      name: 'deposit_only',
      expected: '应退现金',
      apply: (o) => setCash(o, { net_cash_direction: 'refund', cash_refundable_cents: 1000, cash_shortfall_cents: 0, net_cash_cents: 1000 }),
    },
    {
      name: 'points_cash_refund',
      expected: '应退现金',
      apply: (o) => {
        setPoints(o, { refund_points: 3, refund_cents: 300 });
        setCash(o, { net_cash_direction: 'refund', cash_refundable_cents: 500, cash_shortfall_cents: 0, net_cash_cents: 500 });
      },
    },
    {
      name: 'points_cash_shortfall',
      expected: '应补缴现金',
      apply: (o) => {
        setPoints(o, { refund_points: 3, refund_cents: 300 });
        setCash(o, { net_cash_direction: 'shortfall', cash_refundable_cents: 0, cash_shortfall_cents: 200, net_cash_cents: -200 });
      },
    },
    {
      name: 'cash_shortfall_only',
      expected: '应补缴现金',
      apply: (o) => setCash(o, { net_cash_direction: 'shortfall', cash_refundable_cents: 0, cash_shortfall_cents: 200, net_cash_cents: -200 }),
    },
    {
      name: 'points_only',
      expected: '无需现金退补',
      apply: (o) => setPoints(o, { refund_points: 4, refund_cents: 400 }),
    },
  ];
  const comboResults = [];
  for (const combo of combos) {
    const co = baseOrder('combo-' + combo.name);
    combo.apply(co);
    const coRoot = await mount(co);
    const split = textOf('settlement-section-split');
    const all = fullText();
    const hasRefund = split.includes('应退现金');
    const hasShortfall = split.includes('应补缴现金');
    const hasNone = split.includes('无需现金退补');
    const directionCount = [hasRefund, hasShortfall, hasNone].filter(Boolean).length;
    const forbidden = FORBIDDEN.filter((word) => all.includes(word));
    const shortfallDetailOk = hasShortfall
      ? split.includes('其中：物流费')
      : !split.includes('其中：物流费');
    comboResults.push({
      name: combo.name,
      expected: combo.expected,
      hasRefund: hasRefund,
      hasShortfall: hasShortfall,
      hasNone: hasNone,
      directionCount: directionCount,
      forbidden: forbidden,
      shortfallDetailOk: shortfallDetailOk,
      ok: directionCount === 1 && split.includes(combo.expected) && forbidden.length === 0 && shortfallDetailOk,
    });
    await unmount(coRoot);
  }
  results.combos = comboResults;

  publish({ results: results, errors: ERRORS });
}
main();
`;

function entrySource(imports, body) {
  return [
    "import React from 'react'",
    "import { createRoot } from 'react-dom/client'",
    ...imports,
    PAGE_PRELUDE,
    body,
  ].join('\n')
}

async function bundle(entry, outfile) {
  await build({
    stdin: { contents: entry, resolveDir: PC, loader: 'jsx' },
    bundle: true,
    outfile,
    platform: 'browser',
    format: 'iife',
    jsx: 'automatic',
    loader: { '.css': 'text' },
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({ VITE_API_BASE_URL: '/api', MODE: 'production', DEV: false, PROD: true }),
    },
    logLevel: 'silent',
  })
}

function writePage(name, bundleFile, scenario) {
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script>window.__SCENARIO=${JSON.stringify(scenario)};</script>`,
    `<script src="./${bundleFile}"></script>`,
    '</body></html>',
  ].join('')
  const file = resolve(OUT_DIR, `${name}.html`)
  writeFileSync(file, html)
  return file
}

function chromiumEnv() {
  const env = { ...process.env }
  const localLibDir = '/tmp/opencode/chromium-libs/usr/lib/x86_64-linux-gnu'
  if (existsSync(localLibDir)) {
    env.LD_LIBRARY_PATH = env.LD_LIBRARY_PATH ? `${localLibDir}:${env.LD_LIBRARY_PATH}` : localLibDir
  }
  return env
}

function runChromium(pageFile) {
  const dump = execFileSync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      '--virtual-time-budget=30000',
      '--dump-dom',
      `file://${pageFile}`,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, env: chromiumEnv() },
  )
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/)
  if (!match) {
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 600).replace(/\s+/g, ' ')}`)
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'))
}

function emit(map) {
  for (const [key, value] of Object.entries(map)) {
    console.log(`${key}=${value}`)
  }
}

async function runScreenshot() {
  const outBundle = resolve(OUT_DIR, 'screenshot.js')
  await bundle(entrySource([
    "import { MemoryRouter, Routes, Route } from 'react-router-dom'",
    "import OrderDetail from './src/pages/OrderDetail.jsx'",
  ], SCREENSHOT_BODY), outBundle)
  const r = runChromium(writePage('screenshot', 'screenshot.js', 'screenshot'))
  const noJsErrors = (r.errors || []).length === 0 ? 1 : 0
  emit({
    R2_FOUR_SECTIONS: r.fourSections ? 1 : 0,
    R2_SCREENSHOT_PAID: r.paidOk ? 1 : 0,
    R2_SCREENSHOT_PAYABLE: r.payableOk ? 1 : 0,
    R2_SCREENSHOT_SPLIT_POINTS: r.splitPointsOk ? 1 : 0,
    R2_SCREENSHOT_SPLIT_CASH: r.splitCashOk ? 1 : 0,
    R2_NEGATIVES: r.negatives ? 1 : 0,
    R2_COLOR_SEMANTICS: r.colorsOk ? 1 : 0,
    R2_NO_CLIENT_SUM: r.noClientSum ? 1 : 0,
    R2_LEGACY_DEGRADE: r.legacyOk ? 1 : 0,
    R2_NO_JS_ERRORS: noJsErrors,
  })
  console.error(JSON.stringify(r, null, 2))
  const ok = r.fourSections && r.paidOk && r.payableOk && r.splitPointsOk && r.splitCashOk
    && r.negatives && r.colorsOk && r.noClientSum && r.legacyOk && noJsErrors
  process.exit(ok ? 0 : 1)
}

async function runStatus() {
  const outBundle = resolve(OUT_DIR, 'status.js')
  await bundle(entrySource([
    "import { MemoryRouter, Routes, Route } from 'react-router-dom'",
    "import OrderDetail from './src/pages/OrderDetail.jsx'",
  ], STATUS_BODY), outBundle)
  const r = runChromium(writePage('status', 'status.js', 'status'))
  const res = r.results || {}
  const badgeOk = res.a?.badge?.text === '结算处理中' && res.a?.badge?.color === 'rgb(245, 158, 11)' &&
    res.b?.badge?.text === '已退款' && res.b?.badge?.color === 'rgb(22, 163, 74)' &&
    res.c?.badge?.text === '已完成' && res.c?.badge?.color === 'rgb(22, 163, 74)' &&
    res.d?.badge?.text === '已完成' && res.d?.badge?.color === 'rgb(22, 163, 74)' &&
    res.e?.badge?.text === '退款失败' && res.e?.badge?.color === 'rgb(239, 68, 68)' &&
    res.f?.badge?.text === '待补缴' && res.f?.badge?.color === 'rgb(245, 158, 11)'
  const refundOk = res.a?.refund?.text === '退款处理中' && res.a?.refund?.color === 'rgb(245, 158, 11)' &&
    res.b?.refund?.text === '已退款' && res.b?.refund?.color === 'rgb(22, 163, 74)' &&
    res.c?.refund?.text === '已完成' && res.c?.refund?.color === 'rgb(22, 163, 74)' &&
    res.d?.refund?.text === '无需退款' && res.d?.refund?.color === 'rgb(113, 113, 122)' &&
    res.e?.refund?.text === '退款失败' && res.e?.refund?.color === 'rgb(239, 68, 68)'
  const shortfallOk = res.f?.amount === '需补缴 ¥25.00' &&
    res.f?.amountColor === 'rgb(239, 68, 68)' &&
    res.f?.hint === '待顾客补缴' &&
    res.f?.hintColor === 'rgb(245, 158, 11)' &&
    res.f?.hasGoPay === false
  const staffOk = res.g?.paidHint === '顾客已补缴 ¥2.00' &&
    res.g?.paidColor === 'rgb(22, 163, 74)' &&
    res.g?.hasPendingHint === false &&
    !(res.g?.full || '').includes('待顾客补缴') &&
    res.h?.hasPaidHint === false && res.h?.hasPendingHint === false &&
    !(res.h?.full || '').includes('顾客已补缴')
  const records = res.i || {}
  const recordsText = records.recordText || ''
  const groupsOk = records.hasRecords === true &&
    JSON.stringify(records.groupIds) === JSON.stringify([
      'refund-group-cash', 'refund-group-points', 'refund-group-other',
    ]) &&
    (records.cashGroupText || '').includes('现金退款') &&
    (records.cashGroupText || '').includes('现金退款（微信）') &&
    (records.pointsGroupText || '').includes('乐币退还') &&
    (records.otherGroupText || '').includes('预付点') &&
    (records.otherGroupText || '').includes('退款') &&
    !recordsText.includes('退款 · 微信') &&
    !recordsText.includes('退款（wechat_pay）') &&
    !recordsText.includes('退款合计') &&
    !recordsText.includes('净支出') &&
    !recordsText.includes('wechat_pay') &&
    recordsText.includes('微信支付') &&
    recordsText.includes('优惠券抵扣')
  const directionExclusive = (res.combos || []).every((c) => c.directionCount === 1 && !(c.hasRefund && c.hasShortfall))
  const combosOk = (res.combos || []).length === 7 && (res.combos || []).every((c) => c.ok)
  const noJsErrors = (r.errors || []).length === 0 ? 1 : 0
  emit({
    R3_STATUS_BADGE_MAP: badgeOk ? 1 : 0,
    R3_REFUND_STATUS_CALLBACK: refundOk ? 1 : 0,
    R3_SHORTFALL_ANY_STATUS: shortfallOk ? 1 : 0,
    R3_STAFF_SHORTFALL_NOTICE: staffOk ? 1 : 0,
    R3_REFUND_CHANNEL_GROUPS: groupsOk ? 1 : 0,
    R3_CASH_DIRECTION_EXCLUSIVE: directionExclusive ? 1 : 0,
    R3_REGRESSION_COMBOS: combosOk ? 1 : 0,
    R3_NO_JS_ERRORS: noJsErrors,
  })
  console.error(JSON.stringify(r, null, 2))
  const ok = badgeOk && refundOk && shortfallOk && staffOk && groupsOk
    && directionExclusive && combosOk && noJsErrors
  process.exit(ok ? 0 : 1)
}

async function main() {
  const scenario = process.argv[2]
  if (!['screenshot', 'status'].includes(scenario)) {
    console.error('usage: node scripts/verify-3746-ui.mjs screenshot|status')
    process.exit(2)
  }
  rmSync(OUT_DIR, { recursive: true, force: true })
  mkdirSync(OUT_DIR, { recursive: true })
  if (scenario === 'screenshot') await runScreenshot()
  else await runStatus()
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err))
  process.exit(2)
})
