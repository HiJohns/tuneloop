#!/usr/bin/env node
// #3826 — PC 实名审核队列「开始审核 → 审核对话框 通过/拒绝 → 拒绝再弹驳回框」
// 真实 DOM 证据（R2）。
//
// 沿用 scripts/verify-3548.mjs / verify-3298.mjs 的 esbuild + headless Chromium
// 方案：打包真实 FaceReviewPage + MemoryRouter，stub fetch 返回 4 条 pending
// （registration 未采录/已采录、identity、second_doc），真实点击并读取 DOM/载荷。
//
// 用法（由 scripts/verify-3826.sh 调用）：
//   node scripts/verify-3826-ui.mjs flow
//
// 输出：$VERIFY_OUT 指定 JSON；退出码 0 = 测量完成且断言全绿。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，基础设施错误，不得当 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'flow') {
  console.error('usage: node scripts/verify-3826-ui.mjs flow');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const PAGE_SRC = resolve(PC, 'src/pages/admin/face-review/index.jsx');
const PLANT_REL = './src/pages/admin/__plant_3826_face_review.jsx';
const PLANT_ABS = resolve(PC, 'src/pages/admin/__plant_3826_face_review.jsx');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3826/flow');
const VIRTUAL_TIME_BUDGET = 180000;

const FIXTURES = {
  list: [
    {
      batch_id: 'b-reg-uncollected-3826',
      user_id: 'u-uncollected-3826',
      user_name: '注册未采录',
      kind: 'registration',
      id_info_collected: false,
      id_photos: ['/uploads/media/id_photos/3826_front.jpg', '/uploads/media/id_photos/3826_back.jpg'],
      selfie_urls: ['/uploads/media/face_captures/u-uncollected/selfie.jpg'],
      submitted_at: '2026-12-30T02:00:00Z',
    },
    {
      batch_id: 'b-reg-collected-3826',
      user_id: 'u-collected-3826',
      user_name: '注册已采录',
      kind: 'registration',
      id_info_collected: true,
      real_name: '王已录',
      id_card_no_masked: '****1234',
      id_card_expire: '2035-12-31',
      id_card_authority: '北京市公安局',
      id_card_address: '北京市海淀区测试路1号',
      id_photos: ['/uploads/media/id_photos/3826c_front.jpg', '/uploads/media/id_photos/3826c_back.jpg'],
      selfie_urls: ['/uploads/media/face_captures/u-collected/selfie.jpg'],
      submitted_at: '2026-12-30T02:05:00Z',
    },
    {
      batch_id: 'b-identity-3826',
      user_id: 'u-identity-3826',
      user_name: '身份证复审人',
      kind: 'identity',
      id_info_collected: true,
      real_name: '李复审',
      id_card_no_masked: '****5678',
      id_card_expire: '2036-06-30',
      id_card_authority: '上海市公安局',
      id_card_address: '上海市浦东新区测试路2号',
      id_photos: ['/uploads/media/id_photos/3826i_front.jpg', '/uploads/media/id_photos/3826i_back.jpg'],
      selfie_urls: ['/uploads/media/face_captures/u-identity/selfie.jpg'],
      submitted_at: '2026-12-30T02:10:00Z',
    },
    {
      batch_id: 'b-second-3826',
      user_id: 'u-second-3826',
      user_name: '第二证件人',
      kind: 'second_doc',
      id_info_collected: false,
      id_photo_other_type: 'teacher',
      id_photos: ['/uploads/media/id_photos/3826_other.jpg'],
      selfie_urls: [],
      submitted_at: '2026-12-30T02:15:00Z',
      latest_face_capture: {
        batch_id: 'b-latest-3826',
        kind: 'registration',
        submitted_at: '2026-12-01T08:00:00Z',
        selfie_urls: ['/uploads/media/face_captures/u-second/latest.jpg'],
      },
    },
  ],
};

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

const PAGE_PRELUDE = `
const FIXTURES = ${JSON.stringify(FIXTURES)};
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
const SUBMISSIONS = [];
let QUEUE_GETS = 0;
function mark(stage) {
  window.__STAGE = stage;
  const el = document.getElementById('stage');
  if (el) el.textContent = stage;
}
window.fetch = async (url, options) => {
  const method = (options && options.method) || 'GET';
  const target = String(url || '');
  if (method === 'GET' && /\\/admin\\/face-review\\/queue(\\?|$)/.test(target)) {
    QUEUE_GETS += 1;
    return jsonResponse({ code: 20000, data: { list: FIXTURES.list, total: FIXTURES.list.length, page: 1, page_size: 20 } });
  }
  if (method === 'GET' && /\\/admin\\/face-review\\/history(\\?|$)/.test(target)) {
    return jsonResponse({ code: 20000, data: { list: [], total: 0, page: 1, page_size: 20 } });
  }
  if (method === 'POST' && /\\/admin\\/face-review\\/[^/?]+/.test(target)) {
    const batch = (target.match(/\\/admin\\/face-review\\/([^/?]+)/) || [])[1] || '';
    let payload = null;
    try { payload = JSON.parse((options && options.body) || '{}'); } catch (e) { payload = { parse_error: String(e) }; }
    SUBMISSIONS.push({ batch, payload });
    return jsonResponse({ code: 20000, data: {} });
  }
  return jsonResponse({ code: 20000, data: {} });
};
async function waitFor(fn, timeout) {
  const deadline = Date.now() + (timeout || 15000);
  while (Date.now() < deadline) {
    const value = fn();
    if (value) return value;
    await wait(120);
  }
  return null;
}
function visibleRows() {
  return Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'))
    .filter((row) => row.querySelector('[data-testid="queue-review-target"]'));
}
function rowByUser(name) {
  const needle = norm(name);
  return visibleRows().find((row) => norm(row.textContent || '').includes(needle)) || null;
}
function rowButtons(row) {
  return Array.from(row.querySelectorAll('button'));
}
function rowStartButton(row) {
  return rowButtons(row).find((b) => norm(b.textContent) === norm('开始审核'))
    || row.querySelector('[data-testid="queue-start-review"]');
}
function rowOnlyStartReview(rows) {
  return rows.length > 0 && rows.every((row) => {
    const btns = rowButtons(row).filter((b) => b.offsetParent !== null || b.textContent);
    const labels = btns.map((b) => norm(b.textContent));
    return btns.length === 1 && labels[0] === norm('开始审核') &&
      Boolean(row.querySelector('[data-testid="queue-start-review"]')) &&
      !labels.some((label) => label === norm('通过') || label === norm('驳回'));
  });
}
function modalVisible(modal) {
  if (!modal) return false;
  if (modal.classList.contains('ant-zoom-leave') || modal.classList.contains('ant-zoom-leave-start')) return false;
  const wrap = modal.closest('.ant-modal-wrap');
  if (wrap && (wrap.style.display === 'none' || wrap.classList.contains('ant-modal-wrap-hidden'))) return false;
  const style = getComputedStyle(modal);
  return style.display !== 'none' && style.visibility !== 'hidden';
}
function findModal(testId) {
  const modals = Array.from(document.querySelectorAll('.ant-modal')).filter((m) => modalVisible(m));
  return modals.find((m) => m.querySelector('[data-testid="' + testId + '"]')) || null;
}
function modalTitle(modal) {
  const el = modal && modal.querySelector('.ant-modal-title');
  return norm(el ? el.textContent : '');
}
function footerButton(modal, label) {
  if (!modal) return null;
  return Array.from(modal.querySelectorAll('.ant-modal-footer button'))
    .find((b) => norm(b.textContent) === norm(label)) || null;
}
function closeModal(modal) {
  if (!modal) return;
  const closeBtn = modal.querySelector('.ant-modal-close');
  if (closeBtn) closeBtn.click();
}
function checkboxInput(modal) {
  if (!modal) return null;
  const marked = modal.querySelector('[data-testid="name-consistent-checkbox"]');
  if (marked && marked.tagName === 'INPUT') return marked;
  if (marked && marked.querySelector('input')) return marked.querySelector('input');
  return modal.querySelector('.ant-checkbox-input');
}
function setInputValue(selector, value, proto) {
  const el = document.querySelector(selector);
  if (!el) throw new Error('missing field: ' + selector);
  const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
  setter.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
}
function setText(selector, value) {
  setInputValue(selector, value, window.HTMLInputElement.prototype);
}
function visibleOptions() {
  return Array.from(document.querySelectorAll('.ant-select-dropdown'))
    .filter((d) => {
      const style = getComputedStyle(d);
      return style.display !== 'none' && !d.classList.contains('ant-select-dropdown-hidden');
    })
    .flatMap((d) => Array.from(d.querySelectorAll('.ant-select-item-option')));
}
async function openRejectOptions(modal) {
  const selectRoot = modal && modal.querySelector('.reject-code-select');
  if (!selectRoot) throw new Error('missing .reject-code-select');
  const selector = selectRoot.querySelector('.ant-select-selector');
  selector.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
  selector.click();
  await wait(700);
  return visibleOptions();
}
async function waitClosed(testId) {
  return Boolean(await waitFor(() => !findModal(testId), 8000));
}
`;

const PAGE_BODY = `
async function main() {
  const measurements = {
    FR3826_DOM_ROWS_RENDERED: 0,
    FR3826_DOM_ROW_ONLY_START_REVIEW: 0,
    FR3826_DOM_REVIEW_MODAL_TITLE_REG: 0,
    FR3826_DOM_REVIEW_MODAL_TITLE_IDENTITY: 0,
    FR3826_DOM_REVIEW_MODAL_TITLE_SECOND: 0,
    FR3826_DOM_REVIEW_SHOWS_MATERIALS: 0,
    FR3826_DOM_CHECKBOX_DEFAULT_UNCHECKED: 0,
    FR3826_DOM_APPROVE_DISABLED_WITHOUT_CONFIRM: 0,
    FR3826_DOM_APPROVE_ENABLED_AFTER_CONFIRM: 0,
    FR3826_DOM_APPROVE_PAYLOAD_OK: 0,
    FR3826_DOM_UNCOLLECTED_PAYLOAD_OK: 0,
    FR3826_DOM_SECOND_DOC_NO_CONFIRM: 0,
    FR3826_DOM_REJECT_OPENS_FROM_REVIEW: 0,
    FR3826_DOM_REJECT_CANCEL_RETURNS_TO_REVIEW: 0,
    FR3826_DOM_REJECT_OPTIONS_SECOND_DOC: 0,
    FR3826_DOM_REJECT_OPTIONS_REG: 0,
    FR3826_DOM_REJECT_PAYLOAD_OK: 0,
    FR3826_DOM_MODALS_CLOSE_AFTER_ACTION: 0,
    FR3826_DOM_QUEUE_REFRESHED: 0,
    FR3826_DOM_NO_JS_ERRORS: 0,
    FR3826_DOM_NEG_OLD_ROW_BUTTONS_DETECTED: 0,
  };
  const details = {};
  let modalsClosedAfterEveryAction = true;
  let queueRefreshedAfterActions = true;

  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(MemoryRouter, null, React.createElement(FaceReviewPage, null)));

  const rows = await waitFor(() => {
    const found = visibleRows();
    return found.length === 4 ? found : null;
  }, 15000);
  if (!rows) {
    details.error = 'queue rows not rendered';
    details.bodyText = document.body.innerText.slice(0, 800);
    publish({ measurements, details, errors: ERRORS });
    return;
  }
  measurements.FR3826_DOM_ROWS_RENDERED = rows.length;
  measurements.FR3826_DOM_ROW_ONLY_START_REVIEW = rowOnlyStartReview(rows) ? 1 : 0;

  mark('start');
  async function openReview(userName) {
    const row = rowByUser(userName);
    if (!row) throw new Error('row not found: ' + userName);
    const btn = rowStartButton(row);
    if (!btn) throw new Error('start review button missing: ' + userName);
    btn.click();
    const modal = await waitFor(() => findModal('review-modal'), 10000);
    if (!modal) throw new Error('review modal missing: ' + userName);
    return modal;
  }

  mark('collected-open');
  // 1) 已采录 registration：标题、资料、勾选默认未勾选、未勾选禁用、勾选可用、通过载荷
  let modal = await openReview('注册已采录');
  const regTitle = modalTitle(modal);
  measurements.FR3826_DOM_REVIEW_MODAL_TITLE_REG = regTitle === norm('审核实名核身') ? 1 : 0;
  const compareImgs = modal.querySelectorAll('[data-testid="id-photo-compare"] img').length;
  const reviewText = norm(modal.innerText || '');
  const hasRejectBtn = Boolean(modal.querySelector('[data-testid="review-reject"]'));
  const approveBtn0 = modal.querySelector('[data-testid="approve-submit"]');
  const hasMaterials = compareImgs === 2 && hasRejectBtn && Boolean(approveBtn0) &&
    reviewText.includes(norm('实名核身审核（身份证+人脸）')) &&
    reviewText.includes(norm('王已录')) &&
    !reviewText.includes(norm('确认通过'));
  measurements.FR3826_DOM_REVIEW_SHOWS_MATERIALS = hasMaterials ? 1 : 0;
  const checkbox0 = checkboxInput(modal);
  const checkboxDefaultUnchecked = Boolean(checkbox0) && !checkbox0.checked;
  measurements.FR3826_DOM_CHECKBOX_DEFAULT_UNCHECKED = checkboxDefaultUnchecked ? 1 : 0;
  measurements.FR3826_DOM_APPROVE_DISABLED_WITHOUT_CONFIRM =
    approveBtn0 && approveBtn0.disabled ? 1 : 0;
  details.collectedReview = { regTitle, compareImgs, hasRejectBtn, checkboxDefaultUnchecked };

  if (checkbox0) checkbox0.click();
  await wait(500);
  modal = findModal('review-modal');
  const approveBtn1 = modal ? modal.querySelector('[data-testid="approve-submit"]') : null;
  measurements.FR3826_DOM_APPROVE_ENABLED_AFTER_CONFIRM =
    approveBtn1 && !approveBtn1.disabled ? 1 : 0;

  const subBefore1 = SUBMISSIONS.length;
  const getsBefore1 = QUEUE_GETS;
  if (approveBtn1 && !approveBtn1.disabled) approveBtn1.click();
  await waitFor(() => SUBMISSIONS.length > subBefore1, 10000);
  const sub1 = SUBMISSIONS[subBefore1] || null;
  const payload1 = (sub1 && sub1.payload) || {};
  measurements.FR3826_DOM_APPROVE_PAYLOAD_OK =
    sub1 && sub1.batch === 'b-reg-collected-3826' &&
    payload1.action === 'approve' && payload1.name_matches_id_card === true &&
    Object.prototype.hasOwnProperty.call(payload1, 'real_name') === false ? 1 : 0;
  const closed1 = await waitClosed('review-modal');
  const refreshed1 = Boolean(await waitFor(() => QUEUE_GETS > getsBefore1, 8000));
  modalsClosedAfterEveryAction = modalsClosedAfterEveryAction && closed1;
  queueRefreshedAfterActions = queueRefreshedAfterActions && refreshed1;
  details.approveCollected = { payload: payload1, closed1, refreshed1 };

  mark('uncollected-open');
  // 2) 未采录 registration：仅勾选不填 5 项仍禁用；填 5 项 + 勾选后通过载荷
  modal = await openReview('注册未采录');
  let checkbox = checkboxInput(modal);
  if (checkbox) checkbox.click();
  await wait(400);
  modal = findModal('review-modal');
  const approveStillDisabled = modal ? modal.querySelector('[data-testid="approve-submit"]') : null;
  const disabledWithoutForm = Boolean(approveStillDisabled && approveStillDisabled.disabled);
  setText('#approve-real-name', '赵未录');
  setText('#approve-id-card-no', '110101199004041234');
  setText('#approve-id-card-expire', '2036-04-04');
  setText('#approve-id-card-authority', '北京市公安局');
  setText('#approve-id-card-address', '北京市海淀区XX路4号');
  await wait(600);
  modal = findModal('review-modal');
  const approveUncollected = modal ? modal.querySelector('[data-testid="approve-submit"]') : null;
  const enabledAfterForm = Boolean(approveUncollected && !approveUncollected.disabled && disabledWithoutForm);
  details.uncollectedGate = { disabledWithoutForm, enabledAfterForm };
  const subBefore2 = SUBMISSIONS.length;
  if (enabledAfterForm) approveUncollected.click();
  await waitFor(() => SUBMISSIONS.length > subBefore2, 10000);
  const sub2 = SUBMISSIONS[subBefore2] || null;
  const payload2 = (sub2 && sub2.payload) || {};
  const payloadFieldsOk = payload2.action === 'approve' && payload2.name_matches_id_card === true &&
    payload2.real_name === '赵未录' && payload2.id_card_no === '110101199004041234' &&
    payload2.id_card_expire === '2036-04-04' && payload2.id_card_authority === '北京市公安局' &&
    payload2.id_card_address === '北京市海淀区XX路4号';
  const uncollectedOk = sub2 && sub2.batch === 'b-reg-uncollected-3826' &&
    disabledWithoutForm && enabledAfterForm && payloadFieldsOk;
  measurements.FR3826_DOM_UNCOLLECTED_PAYLOAD_OK = uncollectedOk ? 1 : 0;
  const closed2 = await waitClosed('review-modal');
  modalsClosedAfterEveryAction = modalsClosedAfterEveryAction && closed2;
  details.approveUncollected = { payload: payload2, disabledWithoutForm, enabledAfterForm, closed2 };

  mark('identity-open');
  // 3) identity 行：审核框标题「审核身份证复审」；关闭回到队列
  modal = await openReview('身份证复审人');
  measurements.FR3826_DOM_REVIEW_MODAL_TITLE_IDENTITY =
    modalTitle(modal) === norm('审核身份证复审') ? 1 : 0;
  await wait(200);
  closeModal(modal);
  await waitClosed('review-modal');
  await wait(300);

  mark('second-open');
  // 4) second_doc：标题、无姓名确认、通过可用；拒绝叠层、选项 2、取消返回审核框、确认驳回
  modal = await openReview('第二证件人');
  const secondTitle = modalTitle(modal);
  measurements.FR3826_DOM_REVIEW_MODAL_TITLE_SECOND =
    secondTitle === norm('审核第二证件复审') ? 1 : 0;
  const secondCheckbox = checkboxInput(modal);
  const secondApprove = modal.querySelector('[data-testid="approve-submit"]');
  measurements.FR3826_DOM_SECOND_DOC_NO_CONFIRM =
    !secondCheckbox && Boolean(secondApprove) && !secondApprove.disabled &&
    Boolean(modal.querySelector('[data-testid="review-reject"]')) ? 1 : 0;
  details.secondReview = { secondTitle, hasCheckbox: Boolean(secondCheckbox), approveDisabled: secondApprove ? secondApprove.disabled : null };

  const reviewRejectBtn = modal.querySelector('[data-testid="review-reject"]');
  if (!reviewRejectBtn) throw new Error('review reject button missing');
  reviewRejectBtn.click();
  const rejectModal = await waitFor(() => findModal('reject-modal'), 10000);
  if (!rejectModal) throw new Error('reject modal missing after review reject');
  const reviewStillOpen = Boolean(findModal('review-modal'));
  const rejectTitle = modalTitle(rejectModal);
  measurements.FR3826_DOM_REJECT_OPENS_FROM_REVIEW =
    reviewStillOpen && rejectTitle === norm('驳回第二证件复审') ? 1 : 0;

  let options = await openRejectOptions(rejectModal);
  let optionLabels = options.map((el) => norm(el.textContent));
  const secondOptionCount = options.length;
  const secondOptionsOk = secondOptionCount === 2 &&
    optionLabels.every((label) => !label.includes(norm('身份证')));
  measurements.FR3826_DOM_REJECT_OPTIONS_SECOND_DOC = secondOptionsOk ? secondOptionCount : (secondOptionCount === 2 ? 1 : secondOptionCount);
  details.rejectSecond = { reviewStillOpen, rejectTitle, optionLabels };

  mark('second-reject-cancel');
  const rejectCancelBtn = footerButton(rejectModal, '取消');
  if (rejectCancelBtn) rejectCancelBtn.click();
  const rejectClosedOnCancel = await waitClosed('reject-modal');
  const reviewKeptOnCancel = Boolean(findModal('review-modal'));
  measurements.FR3826_DOM_REJECT_CANCEL_RETURNS_TO_REVIEW =
    rejectClosedOnCancel && reviewKeptOnCancel ? 1 : 0;
  details.rejectCancel = { rejectClosedOnCancel, reviewKeptOnCancel };

  mark('second-reject-again');
  // 再次点拒绝，选 id_photo_unclear 并确认驳回
  modal = findModal('review-modal');
  const rejectAgain = modal ? modal.querySelector('[data-testid="review-reject"]') : null;
  if (!rejectAgain) throw new Error('review reject button missing after cancel');
  rejectAgain.click();
  const rejectModal2 = await waitFor(() => findModal('reject-modal'), 10000);
  if (!rejectModal2) throw new Error('reject modal missing on second open');
  options = await openRejectOptions(rejectModal2);
  const targetOption = options.find((el) => norm(el.textContent).includes(norm('第二证件照片不清晰或不完整')));
  if (!targetOption) throw new Error('second_doc reject option missing');
  targetOption.click();
  await wait(500);
  const rejectModal3 = findModal('reject-modal');
  const rejectSubmit = rejectModal3 ? rejectModal3.querySelector('[data-testid="reject-submit"]') : null;
  const subBefore3 = SUBMISSIONS.length;
  const getsBefore3 = QUEUE_GETS;
  if (rejectSubmit && !rejectSubmit.disabled) rejectSubmit.click();
  await waitFor(() => SUBMISSIONS.length > subBefore3, 10000);
  const sub3 = SUBMISSIONS[subBefore3] || null;
  const payload3 = (sub3 && sub3.payload) || {};
  measurements.FR3826_DOM_REJECT_PAYLOAD_OK =
    sub3 && sub3.batch === 'b-second-3826' &&
    payload3.action === 'reject' && payload3.reject_code === 'id_photo_unclear' &&
    (payload3.reason === '' || payload3.reason === undefined) ? 1 : 0;
  const rejectClosedAfterSubmit = await waitClosed('reject-modal');
  const reviewClosedAfterSubmit = await waitClosed('review-modal');
  const closed3 = rejectClosedAfterSubmit && reviewClosedAfterSubmit;
  const refreshed3 = Boolean(await waitFor(() => QUEUE_GETS > getsBefore3, 8000));
  modalsClosedAfterEveryAction = modalsClosedAfterEveryAction && closed3;
  queueRefreshedAfterActions = queueRefreshedAfterActions && refreshed3;
  details.rejectSubmit = { payload: payload3, closed3, refreshed3 };

  mark('reg-reject-options');
  // 5) registration 行打开审核框 → 点拒绝 → 驳回类型选项数=5 → 取消回审核框 → X 关闭
  const rowsNow = await waitFor(() => {
    const found = visibleRows();
    return found.length === 4 ? found : null;
  }, 10000);
  if (!rowsNow) throw new Error('queue rows missing after actions');
  modal = await openReview('注册已采录');
  const regRejectBtn = modal.querySelector('[data-testid="review-reject"]');
  if (!regRejectBtn) throw new Error('registration review reject missing');
  regRejectBtn.click();
  const regRejectModal = await waitFor(() => findModal('reject-modal'), 10000);
  if (!regRejectModal) throw new Error('registration reject modal missing');
  const regOptions = await openRejectOptions(regRejectModal);
  measurements.FR3826_DOM_REJECT_OPTIONS_REG = regOptions.length === 5 ? 5 : 0;
  details.rejectRegOptions = regOptions.map((el) => norm(el.textContent));
  const regCancel = footerButton(regRejectModal, '取消');
  if (regCancel) regCancel.click();
  await waitClosed('reject-modal');
  await wait(300);
  const regReviewAfterCancel = findModal('review-modal');
  if (regReviewAfterCancel) closeModal(regReviewAfterCancel);
  await waitClosed('review-modal');

  measurements.FR3826_DOM_MODALS_CLOSE_AFTER_ACTION = modalsClosedAfterEveryAction ? 1 : 0;
  measurements.FR3826_DOM_QUEUE_REFRESHED = queueRefreshedAfterActions ? 1 : 0;
  measurements.FR3826_DOM_NO_JS_ERRORS = ERRORS.length === 0 ? 1 : 0;
  mark('done');
  publish({ measurements, details, errors: ERRORS });
}
main().catch((error) => {
  publish({
    measurements: {
      FR3826_DOM_ROWS_RENDERED: 0,
      FR3826_DOM_ROW_ONLY_START_REVIEW: 0,
      FR3826_DOM_REVIEW_MODAL_TITLE_REG: 0,
      FR3826_DOM_REVIEW_MODAL_TITLE_IDENTITY: 0,
      FR3826_DOM_REVIEW_MODAL_TITLE_SECOND: 0,
      FR3826_DOM_REVIEW_SHOWS_MATERIALS: 0,
      FR3826_DOM_CHECKBOX_DEFAULT_UNCHECKED: 0,
      FR3826_DOM_APPROVE_DISABLED_WITHOUT_CONFIRM: 0,
      FR3826_DOM_APPROVE_ENABLED_AFTER_CONFIRM: 0,
      FR3826_DOM_APPROVE_PAYLOAD_OK: 0,
      FR3826_DOM_UNCOLLECTED_PAYLOAD_OK: 0,
      FR3826_DOM_SECOND_DOC_NO_CONFIRM: 0,
      FR3826_DOM_REJECT_OPENS_FROM_REVIEW: 0,
      FR3826_DOM_REJECT_CANCEL_RETURNS_TO_REVIEW: 0,
      FR3826_DOM_REJECT_OPTIONS_SECOND_DOC: 0,
      FR3826_DOM_REJECT_OPTIONS_REG: 0,
      FR3826_DOM_REJECT_PAYLOAD_OK: 0,
      FR3826_DOM_MODALS_CLOSE_AFTER_ACTION: 0,
      FR3826_DOM_QUEUE_REFRESHED: 0,
      FR3826_DOM_NO_JS_ERRORS: 0,
      FR3826_DOM_NEG_OLD_ROW_BUTTONS_DETECTED: 0,
    },
    details: { error: String(error && error.stack || error), submissions: SUBMISSIONS, queueGets: QUEUE_GETS },
    errors: ERRORS,
  });
});
`;

// 负例：把真实页面复制为植入副本并改回旧「通过」「驳回」行内双按钮，
// 同一 DOM 判据必须识别到行内双按钮（FR3826_DOM_NEG_OLD_ROW_BUTTONS_DETECTED=1）。
const PLANT_BODY = `
async function main() {
  const measurements = { FR3826_DOM_NEG_OLD_ROW_BUTTONS_DETECTED: 0 };
  const details = {};
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(MemoryRouter, null, React.createElement(PlantedPage, null)));
  const rows = await waitFor(() => {
    const found = visibleRows();
    return found.length === 4 ? found : null;
  }, 15000);
  if (!rows) {
    details.error = 'planted rows not rendered';
    publish({ measurements, details, errors: ERRORS });
    return;
  }
  const oldButtonsPresent = rows.every((row) => {
    const labels = rowButtons(row).map((b) => norm(b.textContent));
    return labels.includes(norm('通过')) && labels.includes(norm('驳回'));
  });
  const onlyStart = rowOnlyStartReview(rows);
  measurements.FR3826_DOM_NEG_OLD_ROW_BUTTONS_DETECTED =
    oldButtonsPresent && !onlyStart ? 1 : 0;
  details.planted = { oldButtonsPresent, onlyStart, buttons: rows.map((r) => rowButtons(r).map((b) => norm(b.textContent))) };
  publish({ measurements, details, errors: ERRORS });
}
main().catch((error) => {
  publish({
    measurements: { FR3826_DOM_NEG_OLD_ROW_BUTTONS_DETECTED: 0 },
    details: { error: String(error && error.stack || error) },
    errors: ERRORS,
  });
});
`;

function entrySource(pageImport, body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    "import { MemoryRouter } from 'react-router-dom';",
    `import FaceReviewPage from ${JSON.stringify(pageImport)};`,
    "const PlantedPage = FaceReviewPage;",
    PAGE_PRELUDE + body,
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

function cleanPlant() {
  if (existsSync(PLANT_ABS)) rmSync(PLANT_ABS, { force: true });
}

async function runFlow() {
  const bundleFile = resolve(OUT_DIR, 'bundle-flow.js');
  await bundle(entrySource('./src/pages/admin/face-review/index.jsx', PAGE_BODY), bundleFile);
  const pageFile = resolve(OUT_DIR, 'flow.html');
  writeFileSync(
    pageFile,
    `<!doctype html><html><body><div id="stage"></div><div id="root"></div><script src="./bundle-flow.js"></script></body></html>`,
  );
  const flow = runChromium(pageFile);

  // 植入旧双按钮副本
  cleanPlant();
  try {
    const original = readFileSync(PAGE_SRC, 'utf8');
    const start = original.indexOf("title: '操作'");
    const end = original.indexOf('// #2242: 历史列表列');
    if (start < 0 || end < 0 || end <= start) throw new Error('PLANT_ANCHOR_MISSING action column');
    const col = original.slice(start, end);
    const plantedCol = col.replace(
      /<Button[\s\S]*?<\/Button>/,
      '<Space><Button size="small" onClick={() => setApproving(record)}>通过</Button>' +
        '<Button size="small" danger onClick={() => setReviewing(record)}>驳回</Button></Space>',
    );
    if (plantedCol === col) throw new Error('PLANT_ANCHOR_MISSING start button');
    const plantedSource = original.replace(col, plantedCol).replace(/from '\.\.\/\.\.\/\.\.\//g, "from '../../");
    writeFileSync(PLANT_ABS, plantedSource);

    const plantBundle = resolve(OUT_DIR, 'bundle-plant.js');
    await bundle(entrySource(PLANT_REL, PLANT_BODY), plantBundle);
    const plantPage = resolve(OUT_DIR, 'plant.html');
    writeFileSync(
      plantPage,
      `<!doctype html><html><body><div id="root"></div><script src="./bundle-plant.js"></script></body></html>`,
    );
    const plant = runChromium(plantPage);
    flow.measurements = Object.assign({}, flow.measurements, plant.measurements || {});
    flow.details = Object.assign({}, flow.details, { plant: plant.details || {} });
    flow.errors = [...(flow.errors || []), ...(plant.errors || [])];
  } finally {
    cleanPlant();
  }

  const out = {
    measurements: flow.measurements || {},
    details: flow.details || {},
    errors: flow.errors || [],
  };
  if (process.env.VERIFY_OUT) {
    writeFileSync(process.env.VERIFY_OUT, JSON.stringify(out, null, 2));
  }
  console.log(`HARNESS_OK=${Object.keys(out.measurements).length}`);
  console.log(`FR3826_DOM_ERRORS=${out.errors.length}`);
  return out;
}

runFlow().then((out) => {
  const m = out.measurements || {};
  const tokens = [
    'FR3826_DOM_ROW_ONLY_START_REVIEW',
    'FR3826_DOM_REVIEW_MODAL_TITLE_REG',
    'FR3826_DOM_REVIEW_MODAL_TITLE_IDENTITY',
    'FR3826_DOM_REVIEW_MODAL_TITLE_SECOND',
    'FR3826_DOM_REVIEW_SHOWS_MATERIALS',
    'FR3826_DOM_CHECKBOX_DEFAULT_UNCHECKED',
    'FR3826_DOM_APPROVE_DISABLED_WITHOUT_CONFIRM',
    'FR3826_DOM_APPROVE_ENABLED_AFTER_CONFIRM',
    'FR3826_DOM_APPROVE_PAYLOAD_OK',
    'FR3826_DOM_UNCOLLECTED_PAYLOAD_OK',
    'FR3826_DOM_SECOND_DOC_NO_CONFIRM',
    'FR3826_DOM_REJECT_OPENS_FROM_REVIEW',
    'FR3826_DOM_REJECT_CANCEL_RETURNS_TO_REVIEW',
    'FR3826_DOM_REJECT_PAYLOAD_OK',
    'FR3826_DOM_MODALS_CLOSE_AFTER_ACTION',
    'FR3826_DOM_QUEUE_REFRESHED',
    'FR3826_DOM_NO_JS_ERRORS',
    'FR3826_DOM_NEG_OLD_ROW_BUTTONS_DETECTED',
  ];
  const ok = m.FR3826_DOM_ROWS_RENDERED === 4 &&
    m.FR3826_DOM_REJECT_OPTIONS_SECOND_DOC === 2 &&
    m.FR3826_DOM_REJECT_OPTIONS_REG === 5 &&
    tokens.every((token) => m[token] === 1);
  console.log(`HARNESS_ASSERT_OK=${ok ? 1 : 0}`);
  process.exit(ok ? 0 : 1);
}).catch((error) => {
  console.error(String(error && error.stack || error));
  console.error('HARNESS_FAILED');
  process.exit(1);
});
