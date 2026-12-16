#!/usr/bin/env node
// #3519 — 实名审核弹窗 + PC 用户详情身份证补录的真实 DOM 证据（R3/R4）。
//
// 用法（由 scripts/verify-3519.sh 调用）：
//   node scripts/verify-3519.mjs approve      → R3 半采录 5 项输入/禁用/载荷 + 完整摘要 + 植入负例
//   node scripts/verify-3519.mjs userdetail   → R4 已核身缺 3 项可编辑/锁定/保存 PUT + 完整只读 + 植入负例
//
// 输出：写入 $VERIFY_OUT 指定的 JSON（测量值），退出码 0 = 测量完成且断言成立。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，基础设施错误，不得当 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'approve' && MODE !== 'userdetail') {
  console.error('usage: node scripts/verify-3519.mjs <approve|userdetail>');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, `tmp/verify-3519/${MODE}`);
const MODALS = 'frontend-pc/src/components/FaceReviewModals.jsx';
const USER_PAGE = 'frontend-pc/src/pages/System/UserManagement.jsx';
const PLANT_MODALS = 'frontend-pc/src/components/__plant_3519_modals.jsx';
const PLANT_MODALS_ABS = resolve(ROOT, PLANT_MODALS);
const PLANT_PAGE = 'frontend-pc/src/pages/System/__plant_3519_user.jsx';
const PLANT_PAGE_ABS = resolve(ROOT, PLANT_PAGE);
const VIRTUAL_TIME_BUDGET = 20000;

const APPROVE_FIXTURES = {
  partial: {
    batch_id: 'b-partial-3519',
    kind: 'registration',
    id_info_collected: false,
    id_photos: ['/uploads/media/front.jpg', '/uploads/media/back.jpg'],
  },
  complete: {
    batch_id: 'b-complete-3519',
    kind: 'registration',
    id_info_collected: true,
    real_name: '王五',
    id_card_no_masked: '****1234',
    id_card_expire: '2036-03-03',
    id_card_authority: '北京市公安局',
    id_card_address: '北京市朝阳区XX路3号',
    id_photos: ['/uploads/media/front.jpg', '/uploads/media/back.jpg'],
  },
};

const USER_FIXTURES = {
  partial: {
    id: 'u-partial-3519',
    username: 'partial3519',
    nickname: '用户甲',
    phone: '13800000001',
    status: 'active',
    membership_level_id: 1,
    points: 0,
    face_verified: true,
    face_verify_method: 'tencent',
    id_verify_status: 'verified',
    personnel_type: 'customer',
    real_name: '王五',
    id_card_no: '110101199003031234',
    id_card_expire: '',
    id_card_authority: '',
    id_card_address: '',
    id_photo_front: '/uploads/media/front.jpg',
    id_photo_back: '/uploads/media/back.jpg',
    id_photo_other: '',
    intro_letter_url: '',
  },
  complete: {
    id: 'u-complete-3519',
    username: 'complete3519',
    nickname: '用户乙',
    phone: '13800000002',
    status: 'active',
    membership_level_id: 1,
    points: 0,
    face_verified: true,
    face_verify_method: 'manual',
    id_verify_status: 'verified',
    personnel_type: 'customer',
    real_name: '王五',
    id_card_no: '110101199003031234',
    id_card_expire: '2036-03-03',
    id_card_authority: '北京市公安局',
    id_card_address: '北京市朝阳区XX路3号',
    id_photo_front: '/uploads/media/front.jpg',
    id_photo_back: '/uploads/media/back.jpg',
    id_photo_other: '',
    intro_letter_url: '',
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

const ERRORS_PRELUDE = `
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
`;

const APPROVE_PRELUDE = `${ERRORS_PRELUDE}
const FIXTURES = ${JSON.stringify(APPROVE_FIXTURES)};
const SUBMISSIONS = [];
function findFooterButton(label) {
  const buttons = Array.from(document.querySelectorAll('.ant-modal-footer button'));
  const normalize = (text) => (text || '').replace(/\\s+/g, '');
  return buttons.find((b) => normalize(b.textContent) === label) || null;
}
function approveSubmit() {
  return document.querySelector('[data-testid="approve-submit"]') || findFooterButton('确认通过');
}
function setInputValue(selector, value) {
  const el = document.querySelector(selector);
  if (!el) throw new Error('missing field: ' + selector);
  const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
  setter.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
}
function checkboxInput() {
  return document.querySelector('[data-testid="name-consistent-checkbox"] input')
    || document.querySelector('.ant-checkbox-input');
}
`;

const APPROVE_BODY = `
async function main() {
  const mode = window.__SCENARIO || 'partial';
  const fixtureKey = window.__FIXTURE || 'partial';
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(FaceReviewApproveModal, {
    open: true,
    submitting: false,
    record: FIXTURES[fixtureKey],
    onSubmit: (payload) => SUBMISSIONS.push(payload),
    onCancel: () => {},
  }));
  await wait(900);

  const modal = document.querySelector('[data-testid="approve-modal"]');
  const bodyText = (modal && modal.innerText) || '';
  const fields = [
    '#approve-real-name',
    '#approve-id-card-no',
    '#approve-id-card-expire',
    '#approve-id-card-authority',
    '#approve-id-card-address',
  ];
  const visibleInputs = fields.filter((sel) => Boolean(document.querySelector(sel))).length;
  const submit = approveSubmit();
  const initialDisabled = Boolean(submit && submit.disabled);

  if (mode === 'plant-force-collected') {
    // 负例：植入副本强制把半采录当 collected 只读 → 5 个输入消失，判据必须检出。
    publish({
      visibleInputs: visibleInputs,
      bodyText: bodyText.slice(0, 300),
      errors: ERRORS,
    });
    return;
  }

  if (fixtureKey === 'complete') {
    const summaryValues = ['王五', '****1234', '2036-03-03', '北京市公安局', '北京市朝阳区XX路3号'];
    publish({
      visibleInputs: visibleInputs,
      bodyText: bodyText,
      summaryAll5: summaryValues.every((v) => bodyText.includes(v)),
      errors: ERRORS,
    });
    return;
  }

  // 半采录：5 项输入可见；缺项/未勾选禁用；填满 5 项 + 勾选后载荷含全 5 项。
  const checkAfterFill = () => approveSubmit();
  const values = {
    '#approve-real-name': '补齐姓名',
    '#approve-id-card-no': '110101199005051234',
    '#approve-id-card-expire': '2037-05-05',
    '#approve-id-card-authority': '上海市公安局',
    '#approve-id-card-address': '上海市浦东新区YY路5号',
  };
  for (const [sel, value] of Object.entries(values)) {
    setInputValue(sel, value);
  }
  await wait(400);
  const filledButUncheckedSubmit = checkAfterFill();
  const disabledWithFieldsNoCheckbox = Boolean(filledButUncheckedSubmit && filledButUncheckedSubmit.disabled);
  const checkbox = checkboxInput();
  if (checkbox) checkbox.click();
  await wait(400);
  const enabledSubmit = approveSubmit();
  const enabledAfterCheck = Boolean(enabledSubmit && !enabledSubmit.disabled);
  if (enabledSubmit) enabledSubmit.click();
  await wait(400);

  publish({
    visibleInputs: visibleInputs,
    initialDisabled: initialDisabled,
    disabledWithFieldsNoCheckbox: disabledWithFieldsNoCheckbox,
    enabledAfterCheck: enabledAfterCheck,
    payload: SUBMISSIONS[0] || null,
    errors: ERRORS,
  });
}
main();
`;

const USER_PRELUDE = `${ERRORS_PRELUDE}
const FIXTURES = ${JSON.stringify(USER_FIXTURES)};
const REQUESTS = [];
const FETCH_DETAIL = window.__FIXTURE || 'partial';

function jsonResponse(payload, status) {
  return new Response(JSON.stringify(payload), {
    status: status || 200,
    headers: { 'Content-Type': 'application/json' },
  });
}

window.fetch = async (url, options) => {
  const method = (options && options.method) || 'GET';
  const target = String(url || '');
  const body = options && options.body && method !== 'GET' ? String(options.body) : '';
  REQUESTS.push({ url: target, method: method, body: body });
  if (method === 'GET' && /\\/admin\\/user-management(\\?|$)/.test(target)) {
    const detail = FIXTURES[FETCH_DETAIL];
    return jsonResponse({
      code: 20000,
      data: {
        list: [{
          id: detail.id,
          nickname: detail.nickname,
          username: detail.username,
          phone: detail.phone,
          status: detail.status,
          membership_level_id: detail.membership_level_id,
          points: detail.points,
          level: '普通会员',
          registered_at: '2026-01-01T00:00:00Z',
          last_active: '2026-01-02T00:00:00Z',
        }],
        total: 1,
      },
    });
  }
  if (method === 'GET' && /\\/admin\\/user-management\\/[^/?]+$/.test(target)) {
    return jsonResponse({ code: 20000, data: FIXTURES[FETCH_DETAIL] });
  }
  if (method === 'GET' && /\\/admin\\/face-review\\/user\\//.test(target)) {
    return jsonResponse({ code: 20000, data: { list: [], total: 0 } });
  }
  if (method === 'PUT' && /\\/admin\\/user-management\\/[^/]+\\/id-card$/.test(target)) {
    return jsonResponse({ code: 20000, data: { ok: true } });
  }
  return jsonResponse({ code: 20000, data: {} });
};

function setInputValue(selector, value) {
  const el = document.querySelector(selector);
  if (!el) throw new Error('missing field: ' + selector);
  const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
  setter.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
}

function inputDisabled(selector) {
  const el = document.querySelector(selector);
  if (!el) return null;
  return Boolean(el.disabled || el.readOnly);
}
`;

const USER_BODY = `
async function main() {
  const mode = window.__SCENARIO || 'partial';
  const detailKey = window.__FIXTURE || 'partial';
  const detail = FIXTURES[detailKey];
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(
    MemoryRouter,
    null,
    React.createElement(UserManagement, null),
  ));
  await wait(1200);

  // 打开用户详情（昵称链接按钮）
  const nickname = detail.nickname;
  const openBtn = Array.from(document.querySelectorAll('button')).find(
    (b) => (b.textContent || '').trim() === nickname,
  ) || Array.from(document.querySelectorAll('button')).find(
    (b) => (b.textContent || '').includes(nickname),
  );
  if (!openBtn) {
    publish({ error: 'open-detail-missing', text: document.body.innerText.slice(0, 400), errors: ERRORS });
    return;
  }
  openBtn.click();
  await wait(900);

  // 展开「身份证信息」Collapse
  const headers = Array.from(document.querySelectorAll('.ant-collapse-header'));
  const idCardHeader = headers.find((el) => (el.textContent || '').includes('身份证信息'));
  if (!idCardHeader) {
    publish({ error: 'collapse-missing', text: document.body.innerText.slice(0, 500), errors: ERRORS });
    return;
  }
  idCardHeader.click();
  await wait(700);

  const bodyText = document.body.innerText;
  const saveBtn = document.querySelector('[data-testid="id-card-save"]');
  const states = {
    expireDisabled: inputDisabled('#id_card_expire'),
    authorityDisabled: inputDisabled('#id_card_authority'),
    addressDisabled: inputDisabled('#id_card_address'),
    realNameDisabled: inputDisabled('#real_name'),
    idCardNoDisabled: inputDisabled('#id_card_no'),
    hasExpireInput: Boolean(document.querySelector('#id_card_expire')),
    saveVisible: Boolean(saveBtn),
    tagShown: bodyText.includes('待补全'),
  };

  if (mode === 'plant-old-readonly') {
    // 负例：植入副本恢复 disabled=verified 全禁用 → 3 个可补录字段也变禁用，判据检出。
    publish({ states: states, errors: ERRORS });
    return;
  }

  if (detailKey === 'complete') {
    const completeReadonly = states.hasExpireInput &&
      states.expireDisabled === true && states.authorityDisabled === true &&
      states.addressDisabled === true && states.realNameDisabled === true &&
      states.idCardNoDisabled === true && !states.saveVisible && !states.tagShown;
    publish({ states: states, completeReadonly: completeReadonly, errors: ERRORS });
    return;
  }

  // 半采录/已核身缺 3 项：3 字段可编辑、姓名/证号锁定、待补全 + 保存可见
  const partialEditable = states.hasExpireInput &&
    states.expireDisabled === false && states.authorityDisabled === false &&
    states.addressDisabled === false;
  const identityLocked = states.realNameDisabled === true && states.idCardNoDisabled === true;

  setInputValue('#id_card_expire', '2040-12-31');
  setInputValue('#id_card_authority', '广州市公安局');
  setInputValue('#id_card_address', '广州市天河区ZZ路8号');
  await wait(400);
  const clickableSave = document.querySelector('[data-testid="id-card-save"]');
  if (clickableSave) clickableSave.click();
  await wait(600);

  const put = REQUESTS.find((r) => r.method === 'PUT' && /\\/id-card$/.test(r.url)) || null;
  let putBody = null;
  try { putBody = put && put.body ? JSON.parse(put.body) : null; } catch (error) { putBody = null; }
  const putHasMetadata = Boolean(putBody &&
    putBody.id_card_expire === '2040-12-31' &&
    putBody.id_card_authority === '广州市公安局' &&
    putBody.id_card_address === '广州市天河区ZZ路8号' &&
    putBody.real_name === '王五' &&
    putBody.id_card_no === '110101199003031234');

  publish({
    states: states,
    partialEditable: partialEditable,
    identityLocked: identityLocked,
    putUrl: put ? put.url : null,
    putHasMetadata: putHasMetadata,
    errors: ERRORS,
  });
}
main();
`;

function entrySource(componentImport, extraImports, body, factory) {
  const importLine = factory === 'default'
    ? `import UserManagement from ${JSON.stringify(componentImport)};`
    : `import { ${factory} } from ${JSON.stringify(componentImport)};`;
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    ...extraImports,
    importLine,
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

function plantSource(absPath, sourcePath, marker, replacement) {
  const original = readFileSync(resolve(ROOT, sourcePath), 'utf8');
  if (!original.includes(marker)) {
    throw new Error(`PLANT_ANCHOR_MISSING: ${marker}`);
  }
  writeFileSync(absPath, original.replace(marker, replacement));
}

function cleanup() {
  if (existsSync(PLANT_MODALS_ABS)) rmSync(PLANT_MODALS_ABS, { force: true });
  if (existsSync(PLANT_PAGE_ABS)) rmSync(PLANT_PAGE_ABS, { force: true });
}

function countErrors(...pages) {
  let total = 0;
  for (const page of pages) total += (page && page.errors ? page.errors.length : 0);
  return total;
}

async function runApprove() {
  const bundleFile = resolve(OUT_DIR, 'bundle-approve.js');
  await bundle(
    entrySource('./src/components/FaceReviewModals', [], APPROVE_PRELUDE + APPROVE_BODY, 'FaceReviewApproveModal'),
    bundleFile,
  );

  const pagePartial = writePage('approve-partial', './bundle-approve.js', 'partial', 'partial');
  const pageComplete = writePage('approve-complete', './bundle-approve.js', 'complete', 'complete');
  const partial = runChromium(pagePartial);
  const complete = runChromium(pageComplete);

  // 植入副本：强制把半采录当 collected 只读。
  plantSource(
    PLANT_MODALS_ABS,
    MODALS,
    '  const collected = Boolean(record) && record.id_info_collected',
    '  const collected = Boolean(record)',
  );
  const plantBundle = resolve(OUT_DIR, 'bundle-plant-approve.js');
  await bundle(
    entrySource('./src/components/__plant_3519_modals', [], APPROVE_PRELUDE + APPROVE_BODY, 'FaceReviewApproveModal'),
    plantBundle,
  );
  const plantPage = writePage('approve-plant', './bundle-plant-approve.js', 'partial', 'plant-force-collected');
  const plant = runChromium(plantPage);
  cleanup();

  const payload = partial.payload || {};
  const payloadAll5 =
    payload.real_name === '补齐姓名' &&
    payload.id_card_no === '110101199005051234' &&
    payload.id_card_expire === '2037-05-05' &&
    payload.id_card_authority === '上海市公安局' &&
    payload.id_card_address === '上海市浦东新区YY路5号' &&
    payload.name_matches_id_card === true;
  const submitDisabled = Boolean(partial.initialDisabled && partial.disabledWithFieldsNoCheckbox);
  const completeSummaryAll5 = Boolean(complete.summaryAll5 && complete.visibleInputs === 0);
  const plantRed = Boolean(plant.visibleInputs === 0 && String(plant.bodyText || '').includes('王五') === false);

  return {
    measurements: {
      R3_PARTIAL_FIVE_INPUTS: partial.visibleInputs === 5 ? 1 : 0,
      R3_PARTIAL_SUBMIT_DISABLED: submitDisabled ? 1 : 0,
      R3_PARTIAL_PAYLOAD_ALL5: payloadAll5 ? 1 : 0,
      R3_COMPLETE_SUMMARY_ALL5: completeSummaryAll5 ? 1 : 0,
      R3_RENDER_ERRORS: countErrors(partial, complete),
      R3_PLANT_FORCE_COLLECTED_RED: plantRed ? 1 : 0,
    },
    details: {
      partial: { visibleInputs: partial.visibleInputs, payload, initialDisabled: partial.initialDisabled, disabledWithFieldsNoCheckbox: partial.disabledWithFieldsNoCheckbox },
      complete: { visibleInputs: complete.visibleInputs, summaryAll5: complete.summaryAll5 },
      plant: { visibleInputs: plant.visibleInputs, bodyText: plant.bodyText },
    },
  };
}

async function runUserDetail() {
  const extraImports = ["import { MemoryRouter } from 'react-router-dom';"];
  const bundleFile = resolve(OUT_DIR, 'bundle-userdetail.js');
  await bundle(
    entrySource('./src/pages/System/UserManagement', extraImports, USER_PRELUDE + USER_BODY, 'default'),
    bundleFile,
  );

  const pagePartial = writePage('userdetail-partial', './bundle-userdetail.js', 'partial', 'partial');
  const pageComplete = writePage('userdetail-complete', './bundle-userdetail.js', 'complete', 'complete');
  const partial = runChromium(pagePartial);
  const complete = runChromium(pageComplete);

  // 植入副本：恢复旧 disabled = verified 全禁用。
  plantSource(
    PLANT_PAGE_ABS,
    USER_PAGE,
    'disabled={idCardEditState.readOnly}',
    "disabled={idCardStatusTag === 'verified'}",
  );
  const plantBundle = resolve(OUT_DIR, 'bundle-plant-userdetail.js');
  await bundle(
    entrySource('./src/pages/System/__plant_3519_user', extraImports, USER_PRELUDE + USER_BODY, 'default'),
    plantBundle,
  );
  const plantPage = writePage('userdetail-plant', './bundle-plant-userdetail.js', 'partial', 'plant-old-readonly');
  const plant = runChromium(plantPage);
  cleanup();

  const ps = partial.states || {};
  const cs = complete.states || {};
  const plantOldReadonlyRed = Boolean(
    plant.states &&
    plant.states.expireDisabled === true &&
    plant.states.authorityDisabled === true &&
    plant.states.addressDisabled === true,
  );

  return {
    measurements: {
      R4_PARTIAL_FIELDS_EDITABLE: partial.partialEditable ? 1 : 0,
      R4_PARTIAL_IDENTITY_LOCKED: partial.identityLocked ? 1 : 0,
      R4_PARTIAL_SAVE_VISIBLE: ps.saveVisible ? 1 : 0,
      R4_PARTIAL_TAG_SHOWN: ps.tagShown ? 1 : 0,
      R4_SAVE_PUT_HAS_METADATA: partial.putHasMetadata ? 1 : 0,
      R4_COMPLETE_READONLY: complete.completeReadonly ? 1 : 0,
      R4_RENDER_ERRORS: countErrors(partial, complete),
      R4_PLANT_OLD_READONLY_RED: plantOldReadonlyRed ? 1 : 0,
    },
    details: {
      partial: { states: ps, putUrl: partial.putUrl, putHasMetadata: partial.putHasMetadata, error: partial.error },
      complete: { states: cs, error: complete.error },
      plant: { states: plant.states, error: plant.error },
    },
  };
}

let result;
try {
  result = MODE === 'approve' ? await runApprove() : await runUserDetail();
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
