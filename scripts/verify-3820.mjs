#!/usr/bin/env node
// #3820 — PC 库管工作台归还验收：统一弹窗 + 表单内选择 + 数字金额输入真实 DOM 证据。
//
// 沿用 #3267/#3566 的 esbuild + headless Chromium 方案（frontend-pc 无 jsdom/@testing-library）：
//   * modal → R1：OrderAcceptanceModal 统一弹窗、decision toggle、InputNumber 约束/即时错误、
//     照片必填、回调 payload（decision 参数）、错误 Alert 原样 + 负例；
//   * page  → R2：真实 WarehouseManagement + fetch/upload/API stub，行内/扫码入口打开同一统一弹窗、
//     弹窗内切换后 PUT 载荷/成功文案/错误透传 + 负例。
//
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，基础设施错误，不得当 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'modal' && MODE !== 'page') {
  console.error('usage: node scripts/verify-3820.mjs <modal|page>');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3820', MODE);
const PLANT_MODAL = 'frontend-pc/src/components/__plant_3820_modal.jsx';
const PLANT_PAGE = 'frontend-pc/src/pages/__plant_3820_WarehouseManagement.jsx';
const PLANT_MODAL_ABS = resolve(ROOT, PLANT_MODAL);
const PLANT_PAGE_ABS = resolve(ROOT, PLANT_PAGE);
const ORDER_NO = 'YL20261230-001';
const BACKEND_MESSAGE = '参数不合法：照片不能为空';
const VIRTUAL_TIME_BUDGET = 30000;

mkdirSync(OUT_DIR, { recursive: true });

function findChrome() {
  const base = resolve(process.env.HOME || '/root', '.cache/ms-playwright');
  if (!existsSync(base)) return null;
  const dirs = readdirSync(base);
  const ordered = [
    ...dirs.filter((d) => d.startsWith('chromium_headless_shell-')),
    ...dirs.filter((d) => d.startsWith('chromium-')),
  ];
  for (const dir of ordered) {
    for (const rel of [
      'chrome-headless-shell-linux64/chrome-headless-shell',
      'chrome-linux/chrome',
      'chrome-linux64/chrome',
    ]) {
      const candidate = resolve(base, dir, rel);
      if (existsSync(candidate)) return candidate;
    }
  }
  return null;
}

const CHROME = findChrome();
if (!CHROME) {
  console.error('CHROMIUM_NOT_FOUND');
  process.exit(2);
}

const COMMON_PRELUDE = `
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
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
function norm(text) {
  return (text || '').replace(/\\s+/g, '');
}
function jsonResponse(payload, status) {
  return new Response(JSON.stringify(payload), {
    status: status || 200,
    headers: { 'Content-Type': 'application/json' },
  });
}
async function waitFor(fn, timeout) {
  const deadline = Date.now() + (timeout || 12000);
  while (Date.now() < deadline) {
    const value = fn();
    if (value) return value;
    await wait(100);
  }
  return null;
}
function visibleModals() {
  return Array.from(document.querySelectorAll('.ant-modal')).filter((m) => {
    const wrap = m.closest('.ant-modal-wrap');
    if (wrap && getComputedStyle(wrap).display === 'none') return false;
    return Boolean(m.querySelector('.ant-modal-title'));
  });
}
function modalTitleOf(modal) {
  return norm((modal.querySelector('.ant-modal-title') || {}).textContent || '');
}
function modalByTitle(needle) {
  return visibleModals().find((m) => modalTitleOf(m).includes(norm(needle))) || null;
}
function footerButton(modal, label) {
  return Array.from(modal.querySelectorAll('.ant-modal-footer button'))
    .find((b) => norm(b.textContent) === norm(label)) || null;
}
function okButton(modal) {
  return modal.querySelector('.ant-modal-footer .ant-btn-primary');
}
function setInputValue(el, value) {
  if (!el) throw new Error('missing input');
  const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
  setter.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
}
function injectPhoto(modal) {
  const input = modal.querySelector('[data-testid="acceptance-photo-input"]');
  if (!input) throw new Error('acceptance-photo-input missing');
  const file = new File([new Uint8Array([1, 2, 3])], 'receipt.jpg', { type: 'image/jpeg' });
  const data = new DataTransfer();
  data.items.add(file);
  input.files = data.files;
  input.dispatchEvent(new Event('change', { bubbles: true }));
}
function toggleOption(modal, label) {
  const group = modal.querySelector('[data-testid="acceptance-decision-toggle"]');
  if (!group) return false;
  const candidates = Array.from(group.querySelectorAll('label, button'));
  const target = candidates.find((el) => norm(el.textContent) === norm(label));
  if (!target) return false;
  target.click();
  return true;
}
function damageInput(modal) {
  return modal.querySelector('[data-testid="acceptance-damage-amount"]');
}
function damageErrorText(modal) {
  const node = modal.querySelector('[data-testid="acceptance-damage-error"]');
  return node ? norm(node.textContent) : '';
}
function noticeTexts() {
  return Array.from(document.querySelectorAll('.ant-message-notice-content'))
    .map((n) => (n.textContent || '').replace(/\\s+/g, ' ').trim())
    .filter(Boolean);
}
async function waitForNewNotice(beforeSet, timeout) {
  const deadline = Date.now() + (timeout || 8000);
  while (Date.now() < deadline) {
    const fresh = noticeTexts().filter((t) => !beforeSet.has(t));
    if (fresh.length) return fresh[fresh.length - 1];
    await wait(100);
  }
  return '';
}
`;

const MODAL_PRELUDE = `
function unifiedTitleOf(title) {
  return norm(title).includes(norm('归还验收')) && !norm(title).includes('无损坏') && !norm(title).includes('有损坏');
}
const SUBMISSIONS = [];
const CANCELS = [];
function acceptance(props) {
  return React.createElement(OrderAcceptanceModal, Object.assign({
    open: true,
    submitting: false,
    errorMessage: '',
    onSubmit: (files, amount, notes, decision) => SUBMISSIONS.push({
      files: files ? files.length : 0,
      amount: amount === undefined ? null : amount,
      notes: notes === undefined ? null : notes,
      decision: decision === undefined ? null : decision,
    }),
    onCancel: () => CANCELS.push(Date.now()),
  }, props));
}
`;

const MODAL_BODY = `
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(acceptance({ mode: 'inspect', decision: 'pass', orderNo: ${JSON.stringify(ORDER_NO)} }));
  const modal = await waitFor(() => visibleModals()[0], 8000);
  if (!modal) throw new Error('modal missing');
  await wait(200);

  const titlePass = modalTitleOf(modal);
  const okPass = norm(okButton(modal).textContent);
  const toggle = modal.querySelector('[data-testid="acceptance-decision-toggle"]');
  const damageBefore = Boolean(damageInput(modal));
  const toggleReady = Boolean(toggle) && norm(toggle.textContent).includes('无损坏') && norm(toggle.textContent).includes('有损坏');

  const switchedToReject = toggleOption(modal, '有损坏');
  await wait(500);
  const modalReject = visibleModals()[0];
  const titleReject = modalTitleOf(modalReject);
  const okReject = norm(okButton(modalReject).textContent);
  const damageElement = damageInput(modalReject);

  const switchedBack = toggleOption(modalReject, '无损坏');
  await wait(400);
  const modalPass2 = visibleModals()[0];
  const passFieldHidden = !damageInput(modalPass2) && norm(okButton(modalPass2).textContent) === '确认验收通过';

  const switchedAgain = toggleOption(modalPass2, '有损坏');
  await wait(400);
  const modalReject2 = visibleModals()[0];
  const damageEl = damageInput(modalReject2);
  const inputIsNumber = Boolean(damageEl)
    && damageEl.tagName === 'INPUT'
    && damageEl.classList.contains('ant-input-number-input')
    && modalReject2.querySelectorAll('.ant-input-number-input').length === 1;

  setInputValue(damageEl, '五百元abc');
  await wait(300);
  const cjkVal = damageEl.value;
  const cjkRejected = cjkVal === '' || !/[^0-9.]/.test(cjkVal);

  setInputValue(damageEl, '12.345');
  await wait(300);
  const decimalVal = damageEl.value;

  setInputValue(damageEl, '-5');
  await wait(300);
  const negativeVal = damageEl.value;
  const decimalsMax2 = decimalVal === '12.34'
    && /^[0-9]+(\\.[0-9]{1,2})?$/.test(decimalVal)
    && !negativeVal.includes('-')
    && /^[0-9]+(\\.[0-9]{1,2})?$/.test(negativeVal);

  setInputValue(damageEl, '');
  await wait(300);
  const emptyErr = damageErrorText(modalReject2);
  const emptyDisabled = okButton(modalReject2).disabled === true;
  setInputValue(damageEl, '0');
  await wait(300);
  const zeroErr = damageErrorText(modalReject2);
  const zeroDisabled = okButton(modalReject2).disabled === true;
  const inlineErrorDisabled = emptyErr.includes('请填写赔偿金额')
    && emptyDisabled
    && zeroErr.includes('请填写赔偿金额')
    && zeroDisabled;

  setInputValue(damageEl, '500');
  await wait(300);
  const noPhotoDisabled = okButton(modalReject2).disabled === true;
  const disabledNode = modalReject2.querySelector('[data-testid="acceptance-disabled-reason"]');
  const photoReasonOk = Boolean(disabledNode) && norm(disabledNode.textContent).includes(norm('请先至少上传 1 张照片'));

  injectPhoto(modalReject2);
  await wait(400);
  const rejectOkButton = footerButton(modalReject2, '提交定损');
  const rejectBefore = SUBMISSIONS.length;
  if (!rejectOkButton) throw new Error('reject ok button missing');
  rejectOkButton.click();
  await wait(400);
  const rejectSub = SUBMISSIONS.length > rejectBefore ? SUBMISSIONS[SUBMISSIONS.length - 1] : null;

  toggleOption(modalReject2, '无损坏');
  await wait(400);
  const passOkButton = footerButton(modalReject2, '确认验收通过');
  const passBefore = SUBMISSIONS.length;
  if (!passOkButton) throw new Error('pass ok button missing');
  passOkButton.click();
  await wait(400);
  const passSub = SUBMISSIONS.length > passBefore ? SUBMISSIONS[SUBMISSIONS.length - 1] : null;

  const payloadOk = Boolean(rejectSub && passSub)
    && rejectSub.decision === 'reject' && rejectSub.amount === 500 && rejectSub.files === 1
    && passSub.decision === 'pass' && passSub.amount === 0 && passSub.files === 1;

  root.render(acceptance({
    mode: 'inspect', decision: 'pass', orderNo: ${JSON.stringify(ORDER_NO)},
    errorMessage: ${JSON.stringify(BACKEND_MESSAGE)},
  }));
  await wait(500);
  const alertNode = document.querySelector('[data-testid="acceptance-error"]');
  const alertText = alertNode ? norm(alertNode.textContent) : '';
  const photoGateErrorAlert = photoReasonOk && alertText.includes(${JSON.stringify(BACKEND_MESSAGE)});

  const singleModal = visibleModals().length === 1;
  const toggleSwitch = switchedToReject && switchedBack && switchedAgain
    && unifiedTitleOf(titlePass)
    && titleReject === titlePass
    && titlePass.includes(norm(${JSON.stringify(ORDER_NO)}))
    && toggleReady
    && okPass === '确认验收通过'
    && okReject === '提交定损'
    && !damageBefore
    && Boolean(damageElement)
    && passFieldHidden;

  publish({
    measurements: {
      R1_SINGLE_MODAL: singleModal ? 1 : 0,
      R1_UNIFIED_TITLE: unifiedTitleOf(titlePass) ? 1 : 0,
      R1_TOGGLE_SWITCH: toggleSwitch ? 1 : 0,
      R1_INPUT_NUMBER: inputIsNumber ? 1 : 0,
      R1_CJK_REJECTED: cjkRejected ? 1 : 0,
      R1_DECIMALS_MAX2: decimalsMax2 ? 1 : 0,
      R1_INLINE_ERROR_DISABLED: inlineErrorDisabled ? 1 : 0,
      R1_PASS_REJECT_PAYLOAD: payloadOk ? 1 : 0,
      R1_PHOTO_GATE_ERROR_ALERT: photoGateErrorAlert ? 1 : 0,
    },
    details: {
      titlePass,
      titleReject,
      cjkVal,
      decimalVal,
      negativeVal,
      emptyErr,
      zeroErr,
      rejectSub,
      passSub,
      alertText,
      photoReasonOk,
      noPhotoDisabled,
      disabledText: disabledNode ? norm(disabledNode.textContent) : null,
      errors: ERRORS,
    },
  });
}
main().catch((error) => {
  publish({
    measurements: {
      R1_SINGLE_MODAL: 0,
      R1_UNIFIED_TITLE: 0,
      R1_TOGGLE_SWITCH: 0,
      R1_INPUT_NUMBER: 0,
      R1_CJK_REJECTED: 0,
      R1_DECIMALS_MAX2: 0,
      R1_INLINE_ERROR_DISABLED: 0,
      R1_PASS_REJECT_PAYLOAD: 0,
      R1_PHOTO_GATE_ERROR_ALERT: 0,
    },
    details: { error: String((error && error.stack) || error), errors: ERRORS },
  });
});
`;

const MODAL_PLANT_BODY = `
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(acceptance({ mode: 'inspect', decision: 'pass', orderNo: ${JSON.stringify(ORDER_NO)} }));
  const modal = await waitFor(() => visibleModals()[0], 8000);
  if (!modal) throw new Error('plant modal missing');
  await wait(200);
  const title = modalTitleOf(modal);
  publish({
    measurements: {
      PLANT_OLD_TITLE_DETECTED: unifiedTitleOf(title) ? 0 : 1,
    },
    details: { title, errors: ERRORS },
  });
}
main().catch((error) => {
  publish({ measurements: { PLANT_OLD_TITLE_DETECTED: 0 }, details: { error: String(error) } });
});
`;

const ORDER_RETURNING = {
  id: 'o-3820-1',
  order_no: 'YL20261230-001',
  instrument_sn: 'SN123',
  instrument_name: '测试乐器',
  user_name: '测试客户',
  user_phone: '13800000000',
  status: 'returning',
  updated_at: '2026-12-30T01:00:00Z',
};
const ORDER_SHIPPED = {
  id: 'o-3820-2',
  order_no: 'YL20261230-002',
  instrument_sn: 'SN456',
  instrument_name: '测试乐器2',
  user_name: '测试客户2',
  user_phone: '13800000001',
  status: 'shipped',
  updated_at: '2026-12-30T01:00:00Z',
};

const PAGE_PRELUDE = `
const ORDER_RETURNING = ${JSON.stringify(ORDER_RETURNING)};
const ORDER_SHIPPED = ${JSON.stringify(ORDER_SHIPPED)};
const BACKEND_MESSAGE = ${JSON.stringify(BACKEND_MESSAGE)};
const STATE = { puts: [], shortfall: 0, errorNext: false };
window.__STATE = STATE;
try { Object.defineProperty(navigator, 'mediaDevices', { value: undefined, configurable: true }); } catch (e) {}
window.fetch = async (url, options) => {
  const method = (options && options.method) || 'GET';
  const target = String(url || '');
  if (method === 'GET' && /\\/warehouse\\/orders(\\?|$)/.test(target)) {
    return jsonResponse({ code: 20000, data: { list: [ORDER_RETURNING, ORDER_SHIPPED], total: 2, page: 1, pageSize: 20 } });
  }
  if (method === 'POST' && /\\/upload(\\?|$)/.test(target)) {
    return jsonResponse({ code: 20000, data: { url: 'https://cdn/3820.webp' } });
  }
  if (method === 'PUT' && /\\/warehouse\\/orders\\/[^/]+\\/return-inspect(\\?|$)/.test(target)) {
    let body = null;
    try { body = JSON.parse((options && options.body) || 'null'); } catch (e) { body = null; }
    STATE.puts.push({ path: 'return-inspect', body });
    if (STATE.errorNext) {
      STATE.errorNext = false;
      return jsonResponse({ code: 400, message: BACKEND_MESSAGE });
    }
    return jsonResponse({ code: 20000, data: { shortfall_amount: STATE.shortfall } });
  }
  if (method === 'PUT' && /\\/warehouse\\/orders\\/[^/]+\\/delivery(\\?|$)/.test(target)) {
    let body = null;
    try { body = JSON.parse((options && options.body) || 'null'); } catch (e) { body = null; }
    STATE.puts.push({ path: 'delivery', body });
    return jsonResponse({ code: 20000, data: {} });
  }
  return jsonResponse({ code: 20000, data: {} });
};
window.prompt = () => 'SN123';
function rowOf(orderNo) {
  const rows = Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'));
  return rows.find((r) => (r.textContent || '').includes(orderNo)) || null;
}
function rowButton(orderNo, label) {
  const row = rowOf(orderNo);
  if (!row) return null;
  return Array.from(row.querySelectorAll('button')).find((b) => norm(b.textContent) === norm(label)) || null;
}
async function openAcceptanceModal(orderNo, triggerLabel) {
  const button = rowButton(orderNo, triggerLabel);
  if (!button) throw new Error('row button missing: ' + triggerLabel);
  button.click();
  const modal = await waitFor(() => visibleModals().find((m) => modalTitleOf(m).includes(norm(orderNo))), 8000);
  if (!modal) throw new Error('acceptance modal missing for ' + triggerLabel);
  await wait(250);
  return modal;
}
async function closeModal(modal) {
  const cancel = footerButton(modal, '取消');
  if (cancel) cancel.click();
  await waitFor(() => !visibleModals().some((m) => modalTitleOf(m).includes(norm(topOrderNo()))), 4000);
  await wait(300);
}
function topOrderNo() { return ${JSON.stringify(ORDER_RETURNING.order_no)}; }
`;

const PAGE_BODY = `
function unifiedTitleOf(title) {
  return norm(title).includes(norm('归还验收')) && !norm(title).includes('无损坏') && !norm(title).includes('有损坏');
}
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(WarehouseManagement, null));
  const ready = await waitFor(() => {
    const rows = Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'));
    return rows.length >= 2 ? rows : null;
  }, 12000);
  if (!ready) throw new Error('orders list not rendered');

  const entryResults = {};
  for (const label of ['无损坏', '有损坏']) {
    const modal = await openAcceptanceModal(${JSON.stringify(ORDER_RETURNING.order_no)}, label);
    const modals = visibleModals();
    const title = modalTitleOf(modal);
    entryResults[label] = {
      count: modals.length,
      title,
      ok: modals.length === 1
        && unifiedTitleOf(title)
        && title.includes(norm(${JSON.stringify(ORDER_RETURNING.order_no)}))
        && Boolean(modal.querySelector('[data-testid="acceptance-decision-toggle"]')),
    };
    const cancel = footerButton(modal, '取消');
    if (cancel) cancel.click();
    await wait(600);
  }

  // 场景 1：行内「有损坏」入口 → 弹窗内切换到 无损坏 → 提交（载荷 damage_amount=0 + 无短款文案）
  const modal1 = await openAcceptanceModal(${JSON.stringify(ORDER_RETURNING.order_no)}, '有损坏');
  toggleOption(modal1, '无损坏');
  await wait(300);
  injectPhoto(modal1);
  await wait(300);
  const beforeNotice1 = new Set(noticeTexts());
  const putsBefore1 = STATE.puts.length;
  const ok1 = footerButton(visibleModals()[0], '确认验收通过');
  if (!ok1) throw new Error('pass ok missing scenario1');
  ok1.click();
  await waitFor(() => STATE.puts.length > putsBefore1, 12000);
  const put1 = STATE.puts[putsBefore1] || {};
  const notice1 = await waitForNewNotice(beforeNotice1, 8000);
  await wait(800);

  // 场景 2：行内「无损坏」入口 → 弹窗内切换到 有损坏 → 输入 500 → 提交（载荷 500 + 定损文案）
  const modal2 = await openAcceptanceModal(${JSON.stringify(ORDER_RETURNING.order_no)}, '无损坏');
  toggleOption(modal2, '有损坏');
  await wait(300);
  injectPhoto(modal2);
  await wait(300);
  const amountInput2 = damageInput(visibleModals()[0]);
  if (!amountInput2) throw new Error('damage input missing scenario2');
  setInputValue(amountInput2, '500');
  await wait(300);
  const beforeNotice2 = new Set(noticeTexts());
  const putsBefore2 = STATE.puts.length;
  const ok2 = footerButton(visibleModals()[0], '提交定损');
  if (!ok2) throw new Error('reject ok missing scenario2');
  ok2.click();
  await waitFor(() => STATE.puts.length > putsBefore2, 12000);
  const put2 = STATE.puts[putsBefore2] || {};
  const notice2 = await waitForNewNotice(beforeNotice2, 8000);
  await wait(800);

  // 场景 3：有短款成功文案
  const modal3 = await openAcceptanceModal(${JSON.stringify(ORDER_RETURNING.order_no)}, '无损坏');
  injectPhoto(modal3);
  await wait(300);
  STATE.shortfall = 1234;
  const beforeNotice3 = new Set(noticeTexts());
  const putsBefore3 = STATE.puts.length;
  const ok3 = footerButton(visibleModals()[0], '确认验收通过');
  if (!ok3) throw new Error('pass ok missing scenario3');
  ok3.click();
  await waitFor(() => STATE.puts.length > putsBefore3, 12000);
  const notice3 = await waitForNewNotice(beforeNotice3, 8000);
  STATE.shortfall = 0;
  await wait(800);

  // 场景 4：确认收货 payload + 文案
  const modal4 = await openAcceptanceModal(${JSON.stringify(ORDER_SHIPPED.order_no)}, '确认收货');
  injectPhoto(modal4);
  await wait(300);
  const beforeNotice4 = new Set(noticeTexts());
  const putsBefore4 = STATE.puts.length;
  const ok4 = footerButton(visibleModals()[0], '确认收货');
  if (!ok4) throw new Error('delivery ok missing scenario4');
  ok4.click();
  await waitFor(() => STATE.puts.length > putsBefore4, 12000);
  const put4 = STATE.puts[putsBefore4] || {};
  const notice4 = await waitForNewNotice(beforeNotice4, 8000);
  await wait(800);

  // 场景 5：后端错误消息原样显示在 acceptance-error
  STATE.errorNext = true;
  const modal5 = await openAcceptanceModal(${JSON.stringify(ORDER_RETURNING.order_no)}, '无损坏');
  injectPhoto(modal5);
  await wait(300);
  const ok5 = footerButton(visibleModals()[0], '确认验收通过');
  if (!ok5) throw new Error('ok missing scenario5');
  ok5.click();
  const alertNode = await waitFor(() => document.querySelector('[data-testid="acceptance-error"]'), 8000);
  const alertText = alertNode ? norm(alertNode.textContent) : '';
  const cancel5 = footerButton(visibleModals()[0], '取消');
  if (cancel5) cancel5.click();
  await wait(400);

  const passBody = (put1 && put1.body) || {};
  const damageBody = (put2 && put2.body) || {};
  const deliveryBody = (put4 && put4.body) || {};

  const passPayloadOk = put1.path === 'return-inspect'
    && passBody.damage_amount === 0
    && Array.isArray(passBody.photos) && passBody.photos.length === 1
    && passBody.instrument_sn === 'SN123'
    && !('condition' in passBody);
  const damagePayloadOk = put2.path === 'return-inspect'
    && damageBody.damage_amount === 500
    && Array.isArray(damageBody.photos) && damageBody.photos.length === 1
    && damageBody.instrument_sn === 'SN123';
  const deliveryPayloadOk = put4.path === 'delivery'
    && typeof deliveryBody.delivered_at === 'string' && deliveryBody.delivered_at.length > 0
    && Array.isArray(deliveryBody.photos) && deliveryBody.photos.length === 1;
  const successCopyOk = notice1.includes('验收通过，结算退款已自动发起')
    && notice2.includes('已提交定损，等待顾客确认')
    && notice3.includes('已发起结算，待顾客补缴 ¥12.34，补缴完成后订单自动完成')
    && notice4.includes('收货确认成功');
  const backendErrorOk = alertText.includes(BACKEND_MESSAGE);
  const singleModalPerEntry = entryResults['无损坏'] && entryResults['无损坏'].ok
    && entryResults['有损坏'] && entryResults['有损坏'].ok;

  publish({
    measurements: {
      R2_PAGE_RENDER_ERRORS: ERRORS.length,
      R2_SINGLE_MODAL_PER_ENTRY: singleModalPerEntry ? 1 : 0,
      R2_PAYLOAD_PASS_ZERO: passPayloadOk ? 1 : 0,
      R2_PAYLOAD_DAMAGE_500: damagePayloadOk ? 1 : 0,
      R2_DELIVERY_PAYLOAD: deliveryPayloadOk ? 1 : 0,
      R2_SUCCESS_COPY: successCopyOk ? 1 : 0,
      R2_BACKEND_ERROR_MESSAGE: backendErrorOk ? 1 : 0,
    },
    details: {
      entryResults,
      put1,
      put2,
      put4,
      notice1,
      notice2,
      notice3,
      notice4,
      alertText,
      errors: ERRORS,
    },
  });
}
main().catch((error) => {
  publish({
    measurements: {
      R2_PAGE_RENDER_ERRORS: 1,
      R2_SINGLE_MODAL_PER_ENTRY: 0,
      R2_PAYLOAD_PASS_ZERO: 0,
      R2_PAYLOAD_DAMAGE_500: 0,
      R2_DELIVERY_PAYLOAD: 0,
      R2_SUCCESS_COPY: 0,
      R2_BACKEND_ERROR_MESSAGE: 0,
    },
    details: { error: String((error && error.stack) || error), errors: ERRORS },
  });
});
`;

const PAGE_PLANT_BODY = `
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(WarehouseManagement, null));
  const ready = await waitFor(() => {
    const rows = Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'));
    return rows.length >= 2 ? rows : null;
  }, 12000);
  if (!ready) throw new Error('plant orders list not rendered');
  const modal = await openAcceptanceModal(${JSON.stringify(ORDER_RETURNING.order_no)}, '无损坏');
  toggleOption(modal, '有损坏');
  await wait(300);
  const currentModal = visibleModals()[0];
  injectPhoto(currentModal);
  await wait(300);
  const amount = damageInput(currentModal);
  setInputValue(amount, '500');
  await wait(300);
  const putsBefore = STATE.puts.length;
  const ok = footerButton(currentModal, '提交定损');
  if (!ok) throw new Error('plant reject ok missing');
  ok.click();
  await waitFor(() => STATE.puts.length > putsBefore, 12000);
  const put = STATE.puts[putsBefore] || {};
  const body = put.body || {};
  publish({
    measurements: {
      PLANT_DECISION_DROPPED_DETECTED: body.damage_amount === 500 ? 0 : 1,
    },
    details: { put, errors: ERRORS },
  });
}
main().catch((error) => {
  publish({ measurements: { PLANT_DECISION_DROPPED_DETECTED: 0 }, details: { error: String(error) } });
});
`;

function entrySource(importPath, prelude, body, extraImport) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    extraImport,
    `import WarehouseManagement from ${JSON.stringify(importPath)};`,
    COMMON_PRELUDE,
    prelude || '',
    body,
  ].join('\n');
}

function modalEntrySource(importPath, prelude, body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    `import OrderAcceptanceModal from ${JSON.stringify(importPath)};`,
    COMMON_PRELUDE,
    prelude || '',
    body,
  ].join('\n');
}

async function bundle(entry, outfile) {
  await build({
    stdin: { contents: entry, resolveDir: PC, loader: 'jsx' },
    bundle: true,
    outfile,
    platform: 'browser',
    format: 'iife',
    jsx: 'automatic',
    loader: { '.png': 'dataurl', '.svg': 'dataurl', '.jpg': 'dataurl' },
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({
        VITE_API_BASE_URL: '/api',
        MODE: 'production',
        DEV: false,
        PROD: true,
      }),
    },
    logLevel: 'silent',
  });
}

function writePage(name, bundleFile) {
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script src="${bundleFile}"></script>`,
    '</body></html>',
  ].join('');
  const file = resolve(OUT_DIR, `${name}.html`);
  writeFileSync(file, html);
  return file;
}

function runChromium(pageFile) {
  const dump = execFileSync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      `--virtual-time-budget=${VIRTUAL_TIME_BUDGET}`,
      '--dump-dom',
      `file://${pageFile}`,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 },
  );
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/);
  if (!match) {
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 400).replace(/\s+/g, ' ')}`);
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'));
}

function cleanup() {
  if (existsSync(PLANT_MODAL_ABS)) rmSync(PLANT_MODAL_ABS, { force: true });
  if (existsSync(PLANT_PAGE_ABS)) rmSync(PLANT_PAGE_ABS, { force: true });
}

function plantOldTitleModal() {
  const original = readFileSync(resolve(PC, 'src/components/OrderAcceptanceModal.jsx'), 'utf8');
  const needle = "inspect: { title: '归还验收' }";
  if (!original.includes(needle)) {
    throw new Error('PLANT_ANCHOR_MISSING: unified inspect title not found');
  }
  writeFileSync(PLANT_MODAL_ABS, original.replace(needle, "inspect: { title: '归还验收（无损坏）' }"));
}

function plantDroppedDecisionPage() {
  const original = readFileSync(resolve(PC, 'src/pages/WarehouseManagement.jsx'), 'utf8');
  const needle = 'decision: effectiveDecision,';
  if (!original.includes(needle)) {
    throw new Error('PLANT_ANCHOR_MISSING: effectiveDecision wiring not found');
  }
  writeFileSync(PLANT_PAGE_ABS, original.replace(needle, 'decision: current.decision,'));
}

async function runModalMode() {
  const mainBundle = resolve(OUT_DIR, 'bundle-modal.js');
  await bundle(modalEntrySource('./src/components/OrderAcceptanceModal', MODAL_PRELUDE, MODAL_BODY), mainBundle);
  const main = runChromium(writePage('modal', './bundle-modal.js'));
  if (main.details && Array.isArray(main.details.errors) && main.details.errors.length > 0) {
    throw new Error(`R1_RUNTIME_ERRORS: ${JSON.stringify(main.details.errors)}`);
  }

  plantOldTitleModal();
  const plantBundle = resolve(OUT_DIR, 'bundle-modal-plant.js');
  await bundle(
    modalEntrySource('./src/components/__plant_3820_modal', MODAL_PRELUDE, MODAL_PLANT_BODY),
    plantBundle,
  );
  const plant = runChromium(writePage('modal-plant', './bundle-modal-plant.js'));
  cleanup();

  const measurements = { ...main.measurements };
  measurements.R1_NEG_OLD_COPY = plant.measurements && plant.measurements.PLANT_OLD_TITLE_DETECTED === 1 ? 1 : 0;
  return { measurements, details: { main: main.details, plant: plant.details } };
}

async function runPageMode() {
  const mainBundle = resolve(OUT_DIR, 'bundle-page.js');
  await bundle(entrySource('./src/pages/WarehouseManagement', PAGE_PRELUDE, PAGE_BODY, ''), mainBundle);
  const main = runChromium(writePage('page', './bundle-page.js'));

  plantDroppedDecisionPage();
  const plantBundle = resolve(OUT_DIR, 'bundle-page-plant.js');
  await bundle(
    entrySource('./src/pages/__plant_3820_WarehouseManagement', PAGE_PRELUDE, PAGE_PLANT_BODY, ''),
    plantBundle,
  );
  const plant = runChromium(writePage('page-plant', './bundle-page-plant.js'));
  cleanup();

  const measurements = { ...main.measurements };
  measurements.R2_NEG_PAGE = plant.measurements && plant.measurements.PLANT_DECISION_DROPPED_DETECTED === 1 ? 1 : 0;
  return { measurements, details: { main: main.details, plant: plant.details } };
}

let result;
try {
  result = MODE === 'modal' ? await runModalMode() : await runPageMode();
} catch (error) {
  cleanup();
  console.error(`HARNESS_FAILED: ${error && error.message ? error.message : error}`);
  const out = process.env.VERIFY_OUT;
  if (out) writeFileSync(out, JSON.stringify({ ok: false, measurements: {}, details: { error: String(error) } }));
  process.exit(1);
}

const out = process.env.VERIFY_OUT;
if (out) {
  writeFileSync(out, JSON.stringify({
    ok: true,
    mode: MODE,
    measurements: result.measurements,
    details: result.details,
  }));
}
console.log(`HARNESS_OK mode=${MODE}`);
for (const [key, value] of Object.entries(result.measurements)) {
  console.log(`${key}=${value}`);
}
console.log(`DETAILS=${JSON.stringify(result.details)}`);
