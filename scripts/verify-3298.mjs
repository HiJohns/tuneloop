#!/usr/bin/env node
// #3298 — 实名审核弹窗的真实 DOM 证据（R4 通过弹窗 / R5 驳回弹窗）。
//
// 为什么需要它：`frontend-pc` 没有 jsdom / @testing-library / vitest（package.json 只有
// dev/build/preview/lint），所以「证件照真的渲染出 2 张」「未勾选时通过按钮真的禁用」
// 「载荷真的带 name_matches_id_card: true」这类用户面断言不能靠源码 grep。这里沿用本仓
// 既定做法（scripts/verify-3266.mjs）：用 esbuild 打包**真实组件**（含 antd），在
// headless Chromium 中渲染并驱动，结果以 base64 快照回传给调用方。
//
// 用法（由 scripts/verify-3298.sh 调用）：
//   node scripts/verify-3298.mjs approve   → 夹具 A（未采录）/ B（已采录）/ C（second_doc）
//                                            + 植入副本（删 disabled）负例
//   node scripts/verify-3298.mjs reject    → 空表单 / 选类型 / 填原因 / 载荷
//                                            + 植入副本（去 code 门）负例
//
// 输出：写入 $VERIFY_OUT 指定的 JSON（测量值），退出码 0 = 测量完成且断言成立。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，基础设施错误，不得当 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'approve' && MODE !== 'reject') {
  console.error('usage: node scripts/verify-3298.mjs <approve|reject>');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, `tmp/verify-3298/${MODE}`);
const MODALS = 'frontend-pc/src/components/FaceReviewModals.jsx';
const PLANT_COMPONENT = 'frontend-pc/src/components/__plant_3298_modals.jsx';
const PLANT_ABS = resolve(ROOT, PLANT_COMPONENT);
const VIRTUAL_TIME_BUDGET = 20000;

const FIXTURES = {
  a: {
    batch_id: 'b-uncollected-3298',
    kind: 'registration',
    id_info_collected: false,
    id_photos: ['/uploads/media/front.jpg', '/uploads/media/back.jpg'],
  },
  b: {
    batch_id: 'b-collected-3298',
    kind: 'registration',
    id_info_collected: true,
    real_name: '王五',
    id_card_no_masked: '****1234',
    id_card_expire: '2036-03-03',
    id_card_authority: '北京市公安局',
    id_card_address: '北京市朝阳区XX路3号',
    id_photos: ['/uploads/media/front.jpg', '/uploads/media/back.jpg'],
  },
  c: {
    // #3162：second_doc 复审批次只复核第二证件照（类型/介绍信已退役，历史值只读）。
    batch_id: 'b-second-3298',
    kind: 'second_doc',
    id_photo_other_type: 'work',
    id_photos: ['/uploads/media/other.jpg'],
  },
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
const SUBMISSIONS = [];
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
function findButton(label) {
  const buttons = Array.from(document.querySelectorAll('.ant-modal-footer button'));
  const normalize = (text) => (text || '').replace(/\\s+/g, '');
  return buttons.find((b) => normalize(b.textContent) === label) || null;
}
function submitButton(testId, label) {
  return document.querySelector('[data-testid="' + testId + '"]') || findButton(label);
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
function setTextArea(selector, value) {
  setInputValue(selector, value, window.HTMLTextAreaElement.prototype);
}
function checkboxInput() {
  return document.querySelector('[data-testid="name-consistent-checkbox"] input')
    || document.querySelector('.ant-checkbox-input');
}
function approveModal(props) {
  return React.createElement(FaceReviewApproveModal, Object.assign({
    open: true,
    submitting: false,
    onSubmit: (payload) => SUBMISSIONS.push(payload),
    onCancel: () => {},
  }, props));
}
function rejectModal(props) {
  return React.createElement(FaceReviewRejectModal, Object.assign({
    open: true,
    submitting: false,
    onSubmit: (payload) => SUBMISSIONS.push(payload),
    onCancel: () => {},
  }, props));
}
`;

// ---------------------------------------------------------------------------
// 通过弹窗：A（未采录）/ B（已采录）/ C（second_doc）/ P（植入副本负例）
// ---------------------------------------------------------------------------
const APPROVE_BODY = `
async function main() {
  const mode = window.__SCENARIO || 'a';
  const root = createRoot(document.getElementById('root'));
  const record = FIXTURES[window.__FIXTURE] || FIXTURES.a;
  root.render(approveModal({ record }));
  await wait(900);

  const modal = document.querySelector('[data-testid="approve-modal"]');
  const checkbox = checkboxInput();
  const submit = submitButton('approve-submit', '确认通过');
  const photoImages = document.querySelectorAll('[data-testid="id-photo-compare"] img').length;
  const bodyText = (modal && modal.innerText) || '';
  const state = {
    modalRendered: Boolean(modal),
    photoImages: photoImages,
    hasNameInput: Boolean(document.querySelector('#approve-real-name')),
    hasCollectedName: bodyText.includes('王五'),
    checkboxExists: Boolean(checkbox),
    checkboxChecked: Boolean(checkbox && checkbox.checked),
    submitExists: Boolean(submit),
    submitDisabled: Boolean(submit && submit.disabled),
    bodyText: bodyText.slice(0, 200),
  };

  if (mode === 'plant-no-disabled') {
    // 负例：植入副本删掉了 disabled={!gate.ok} —— 未勾选也允许提交。
    if (submit) submit.click();
    await wait(400);
    publish({ state: state, submissions: SUBMISSIONS.length, payload: SUBMISSIONS[0] || null, errors: ERRORS });
    return;
  }

  if (mode === 'c') {
    // second_doc：无需类型/确认 → 直接提交，载荷只有 { action: 'approve' }。
    if (submit) submit.click();
    await wait(400);
    publish({ state: state, submissions: SUBMISSIONS.length, payload: SUBMISSIONS[0] || null, errors: ERRORS });
    return;
  }

  // A/B：勾选后「确认通过」必须可用，并能提交出带确认字段的载荷。
  if (checkbox) checkbox.click();
  await wait(400);
  const afterCheck = submitButton('approve-submit', '确认通过');
  const enabledAfterCheck = Boolean(afterCheck && !afterCheck.disabled);
  if (mode === 'b' && afterCheck) afterCheck.click();
  await wait(400);
  publish({
    state: state,
    checkboxChecked: Boolean(checkboxInput() && checkboxInput().checked),
    enabledAfterCheck: enabledAfterCheck,
    submissions: SUBMISSIONS.length,
    payload: SUBMISSIONS[0] || null,
    errors: ERRORS,
  });
}
main();
`;

// ---------------------------------------------------------------------------
// 驳回弹窗：空表单 → 选类型 → 填原因 → 载荷；植入副本（去 code 门）负例
// ---------------------------------------------------------------------------
const REJECT_BODY = `
async function main() {
  const mode = window.__SCENARIO || 'main';
  const root = createRoot(document.getElementById('root'));
  root.render(rejectModal({ record: FIXTURES.a }));
  await wait(900);

  const submit0 = submitButton('reject-submit', '确认驳回');
  const disabledWithoutCode = Boolean(submit0 && submit0.disabled);
  const selectRoot = document.querySelector('.reject-code-select');
  const state = {
    selectRendered: Boolean(selectRoot),
    disabledWithoutCode: disabledWithoutCode,
    submitExists: Boolean(submit0),
  };

  if (mode === 'plant-no-code-gate') {
    // 负例：植入副本去掉了「类型必选」门 —— 只填原因即可提交。
    setTextArea('#reject-reason', '证件与本人不符');
    await wait(300);
    const plantedSubmit = submitButton('reject-submit', '确认驳回');
    const enabledWithoutCode = Boolean(plantedSubmit && !plantedSubmit.disabled);
    if (plantedSubmit && enabledWithoutCode) plantedSubmit.click();
    await wait(400);
    publish({ state: state, enabledWithoutCode: enabledWithoutCode, submissions: SUBMISSIONS.length, errors: ERRORS });
    return;
  }

  // 打开下拉，数选项（antd Select 用 mousedown 切换展开，plain click 不触发）
  if (selectRoot) {
    const selector = selectRoot.querySelector('.ant-select-selector');
    selector.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
    selector.click();
  }
  await wait(600);
  const optionEls = Array.from(document.querySelectorAll('.ant-select-item-option'));
  const codeOptions = optionEls.length;
  const target = optionEls.find((el) => (el.textContent || '').includes('姓名与身份证不一致'));
  if (target) target.click();
  await wait(400);
  const afterCode = submitButton('reject-submit', '确认驳回');
  const disabledWithoutReason = Boolean(afterCode && afterCode.disabled);

  setTextArea('#reject-reason', '证件与本人不符');
  await wait(400);
  const afterReason = submitButton('reject-submit', '确认驳回');
  const enabledWithBoth = Boolean(afterReason && !afterReason.disabled);
  if (afterReason) afterReason.click();
  await wait(400);

  publish({
    state: state,
    codeOptions: codeOptions,
    disabledWithoutReason: disabledWithoutReason,
    enabledWithBoth: enabledWithBoth,
    submissions: SUBMISSIONS.length,
    payload: SUBMISSIONS[0] || null,
    errors: ERRORS,
  });
}
main();
`;

function entrySource(componentImport, body, factory) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    `import { ${factory} } from ${JSON.stringify(componentImport)};`,
    PAGE_PRELUDE,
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
    define: { 'process.env.NODE_ENV': '"production"' },
    logLevel: 'silent',
  });
}

function writePage(name, bundleFile, fixture, scenario) {
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script>window.__FIXTURE=${JSON.stringify(fixture)};window.__SCENARIO=${JSON.stringify(scenario)};</script>`,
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

function plantSource(marker, replacement) {
  const original = readFileSync(resolve(ROOT, MODALS), 'utf8');
  if (!original.includes(marker)) {
    throw new Error(`PLANT_ANCHOR_MISSING: ${marker}`);
  }
  writeFileSync(PLANT_ABS, original.replace(marker, replacement));
}

function cleanup() {
  if (existsSync(PLANT_ABS)) rmSync(PLANT_ABS, { force: true });
}

function countErrors(page, others) {
  const list = [...(page.errors || [])];
  for (const other of others) list.push(...(other.errors || []));
  return list.length;
}

async function runApprove() {
  const bundleFile = resolve(OUT_DIR, 'bundle-approve.js');
  await bundle(entrySource('./src/components/FaceReviewModals', APPROVE_BODY, 'FaceReviewApproveModal'), bundleFile);

  const pageA = writePage('fixture-a', './bundle-approve.js', 'a', 'a');
  const pageB = writePage('fixture-b', './bundle-approve.js', 'b', 'b');
  const pageC = writePage('fixture-c', './bundle-approve.js', 'c', 'c');
  const a = runChromium(pageA);
  const b = runChromium(pageB);
  const c = runChromium(pageC);

  // 植入副本：删掉 disabled={!gate.ok} → 未勾选也允许提交（判据必须判红）。
  plantSource("okButtonProps={{ loading: submitting, disabled: !gate.ok, 'data-testid': 'approve-submit' }}",
    "okButtonProps={{ loading: submitting, 'data-testid': 'approve-submit' }}");
  const plantBundle = resolve(OUT_DIR, 'bundle-plant.js');
  await bundle(entrySource('./src/components/__plant_3298_modals', APPROVE_BODY, 'FaceReviewApproveModal'), plantBundle);
  const plantPage = writePage('fixture-plant', './bundle-plant.js', 'b', 'plant-no-disabled');
  const plant = runChromium(plantPage);
  cleanup();

  const payloadB = b.payload || {};
  const payloadC = c.payload || {};
  // 负例判据：植入副本（删 disabled）在未勾选时渲染出可点击的「确认通过」→ 捕获为 1。
  const plantDisableDetected = Boolean(plant.state && plant.state.submitExists && plant.state.submitDisabled === false);

  return {
    measurements: {
      R4_PHOTO_IMAGES: (a.state && a.state.photoImages) || 0,
      R4_NAME_SHOWN: a.state && a.state.hasNameInput && b.state && b.state.hasCollectedName ? 1 : 0,
      R4_CHECKBOX_DEFAULT_UNCHECKED: a.state && a.state.checkboxExists && !a.state.checkboxChecked ? 1 : 0,
      R4_OK_DISABLED_UNCHECKED: a.state && a.state.submitDisabled ? 1 : 0,
      R4_OK_ENABLED_AFTER_CHECK: b.enabledAfterCheck && b.checkboxChecked ? 1 : 0,
      R4_PAYLOAD_NAME_MATCHES_TRUE: payloadB.name_matches_id_card === true ? 1 : 0,
      R4_COLLECTED_BRANCH_CONFIRM: b.state && b.state.checkboxExists ? 1 : 0,
      R4_SECOND_DOC_NO_CONFIRM: c.state && !c.state.checkboxExists
        && Object.prototype.hasOwnProperty.call(payloadC, 'name_matches_id_card') === false ? 1 : 0,
      R4_RENDER_ERRORS: countErrors(a, [b, c]),
      R4_PLANT_DISABLE_RED: plantDisableDetected ? 1 : 0,
    },
    details: {
      fixtureA: a.state,
      fixtureB: { state: b.state, payload: payloadB },
      fixtureC: { state: c.state, payload: payloadC },
      plant: { state: plant.state, submissions: plant.submissions },
    },
  };
}

async function runReject() {
  const bundleFile = resolve(OUT_DIR, 'bundle-reject.js');
  await bundle(entrySource('./src/components/FaceReviewModals', REJECT_BODY, 'FaceReviewRejectModal'), bundleFile);

  const mainPage = writePage('reject-main', './bundle-reject.js', 'a', 'main');
  const main = runChromium(mainPage);

  // 植入副本：去掉「类型必选」门 → 只填原因即可提交（判据必须判红）。
  plantSource('const gate = validateRejectForm({ rejectCode, reason })',
    'const gate = { ok: Boolean(String(reason || \'\').trim()), message: \'\' }');
  const plantBundle = resolve(OUT_DIR, 'bundle-plant.js');
  await bundle(entrySource('./src/components/__plant_3298_modals', REJECT_BODY, 'FaceReviewRejectModal'), plantBundle);
  const plantPage = writePage('reject-plant', './bundle-plant.js', 'a', 'plant-no-code-gate');
  const plant = runChromium(plantPage);
  cleanup();

  const payload = main.payload || {};
  return {
    measurements: {
      R5_CODE_OPTIONS: main.codeOptions || 0,
      R5_OK_DISABLED_WITHOUT_CODE: main.state && main.state.disabledWithoutCode ? 1 : 0,
      R5_OK_DISABLED_WITHOUT_REASON: main.disabledWithoutReason ? 1 : 0,
      R5_PAYLOAD_CODE_IS_NAME_MISMATCH: payload.reject_code === 'name_mismatch' ? 1 : 0,
      R5_RENDER_ERRORS: countErrors(main, [plant]),
      R5_PLANT_CODE_GATE_RED: plant.enabledWithoutCode && plant.submissions === 1 ? 1 : 0,
    },
    details: {
      main: { state: main.state, codeOptions: main.codeOptions, payload },
      plant: { enabledWithoutCode: plant.enabledWithoutCode, submissions: plant.submissions },
    },
  };
}

let result;
try {
  result = MODE === 'approve' ? await runApprove() : await runReject();
} catch (error) {
  cleanup();
  console.error(`HARNESS_FAILED: ${error && error.message ? error.message : error}`);
  const out = process.env.VERIFY_OUT;
  if (out) writeFileSync(out, JSON.stringify({ ok: false, measurements: {}, details: { error: String(error) } }));
  process.exit(1);
}
cleanup();

const out = process.env.VERIFY_OUT;
if (out) {
  writeFileSync(out, JSON.stringify({ ok: true, mode: MODE, measurements: result.measurements, details: result.details }));
}
console.log(`HARNESS_OK mode=${MODE}`);
for (const [key, value] of Object.entries(result.measurements)) {
  console.log(`${key}=${value}`);
}
console.log(`DETAILS=${JSON.stringify(result.details)}`);
