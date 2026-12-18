#!/usr/bin/env node
// #3604 — 第二证件复审驳回弹窗的真实 DOM 证据（second_doc 仅 2 项且无身份证文案 / registration 5 项保留）。
//
// 沿用 scripts/verify-3547.mjs / verify-3298.mjs 模式：用 esbuild 打包真实组件（含 antd），
// 在 headless Chromium 中渲染并驱动，结果写入 $VERIFY_OUT 指定的 JSON。
//
// 用法（由 scripts/verify-3604.sh r3 调用）：
//   node scripts/verify-3604.mjs reject
//
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，基础设施错误，不得当 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'reject') {
  console.error('usage: node scripts/verify-3604.mjs reject');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3604/reject');
const MODALS = 'frontend-pc/src/components/FaceReviewModals.jsx';
const PLANT_COMPONENT = 'frontend-pc/src/components/__plant_3604_modals.jsx';
const PLANT_ABS = resolve(ROOT, PLANT_COMPONENT);
const VIRTUAL_TIME_BUDGET = 20000;

const FIXTURES = {
  sd: {
    batch_id: 'b-3604-sd',
    kind: 'second_doc',
    id_photo_other_type: 'work',
    id_photos: ['/uploads/other.jpg'],
  },
  reg: {
    batch_id: 'b-3604-reg',
    kind: 'registration',
    id_photos: ['/uploads/front.jpg', '/uploads/back.jpg'],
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
function submitButton(testId, label) {
  const direct = document.querySelector('[data-testid="' + testId + '"]');
  if (direct) return direct;
  const buttons = Array.from(document.querySelectorAll('.ant-modal-footer button'));
  const normalize = (text) => (text || '').replace(/\\s+/g, '');
  return buttons.find((b) => normalize(b.textContent) === label) || null;
}
function rejectModal(fixture) {
  return React.createElement(FaceReviewRejectModal, {
    open: true,
    record: fixture,
    submitting: false,
    onSubmit: (payload) => SUBMISSIONS.push(payload),
    onCancel: () => {},
  });
}
async function openOptions() {
  const selectRoot = document.querySelector('.reject-code-select');
  if (!selectRoot) throw new Error('missing .reject-code-select');
  const selector = selectRoot.querySelector('.ant-select-selector');
  selector.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
  selector.click();
  await wait(600);
  return Array.from(document.querySelectorAll('.ant-select-item-option'));
}
`;

const REJECT_BODY = `
async function main() {
  const scenario = window.__SCENARIO || 'sd';
  const fixture = scenario === 'reg' ? FIXTURES.reg : FIXTURES.sd;
  const root = createRoot(document.getElementById('root'));
  root.render(rejectModal(fixture));
  await wait(900);

  const optionEls = await openOptions();
  const optionLabels = optionEls.map((el) => (el.textContent || '').trim());
  const optionValues = optionEls.map((el) => el.getAttribute('title') || (el.textContent || '').trim());
  const modalEl = document.querySelector('[data-testid="reject-modal"]');
  const modalTextBefore = modalEl ? (modalEl.innerText || modalEl.textContent || '') : '';

  if (scenario === 'reg') {
    publish({
      optionCount: optionEls.length,
      optionLabels,
      modalText: modalTextBefore,
      submissions: SUBMISSIONS.length,
      payload: SUBMISSIONS[0] || null,
      errors: ERRORS,
    });
    return;
  }

  if (scenario === 'plant-sd') {
    publish({
      optionCount: optionEls.length,
      optionLabels,
      modalText: modalTextBefore,
      submissions: SUBMISSIONS.length,
      payload: SUBMISSIONS[0] || null,
      errors: ERRORS,
    });
    return;
  }

  const target = optionEls.find((el) => (el.textContent || '').includes('第二证件照片不清晰或不完整'));
  if (!target) throw new Error('missing second-doc option');
  target.click();
  await wait(500);

  const submit = submitButton('reject-submit', '确认驳回');
  const enabledWithoutReason = Boolean(submit && !submit.disabled);
  if (submit && enabledWithoutReason) submit.click();
  await wait(500);
  const modalElAfter = document.querySelector('[data-testid="reject-modal"]');
  const modalTextAfter = modalElAfter ? (modalElAfter.innerText || modalElAfter.textContent || '') : '';
  publish({
    optionCount: optionEls.length,
    optionLabels,
    modalTextBefore,
    modalTextAfter,
    enabledWithoutReason,
    submissions: SUBMISSIONS.length,
    payload: SUBMISSIONS[0] || null,
    errors: ERRORS,
  });
}
main();
`;

function entrySource(componentImport) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    `import { FaceReviewRejectModal } from ${JSON.stringify(componentImport)};`,
    PAGE_PRELUDE,
    REJECT_BODY,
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

function writePage(name, bundleFile, scenario) {
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script>window.__SCENARIO=${JSON.stringify(scenario)};</script>`,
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

function countErrors(pages) {
  return pages.reduce((sum, page) => sum + ((page.errors || []).length), 0);
}

async function runReject() {
  const bundleFile = resolve(OUT_DIR, 'bundle-3604.js');
  await bundle(entrySource('./src/components/FaceReviewModals'), bundleFile);

  const sd = runChromium(writePage('sd', './bundle-3604.js', 'sd'));
  const reg = runChromium(writePage('reg', './bundle-3604.js', 'reg'));

  // 植入副本：second_doc 绕过 kind 选项过滤（退回全局 5 项身份证口径）→ 判据必须可检出。
  plantSource(
    'options={rejectCodeOptionsForKind(recordKind)}',
    "options={[{ value: 'name_mismatch', label: '姓名与身份证不一致' }, { value: 'id_photo_unclear', label: '身份证照片不清晰或不完整' }, { value: 'selfie_mismatch', label: '自拍与本人或证件照不符' }, { value: 'id_expired', label: '身份证已过期' }, { value: 'other', label: '其他（见审核备注）' }]}",
  );
  const plantBundle = resolve(OUT_DIR, 'bundle-plant-3604.js');
  await bundle(entrySource('./src/components/__plant_3604_modals'), plantBundle);
  const plant = runChromium(writePage('plant-sd', './bundle-plant-3604.js', 'plant-sd'));

  const sdLabels = sd.optionLabels || [];
  const regLabels = reg.optionLabels || [];
  const plantLabels = plant.optionLabels || [];
  const sdNoIdCard = !String(sd.modalTextBefore || '').includes('身份证')
    && !String(sd.modalTextAfter || '').includes('身份证')
    && sdLabels.every((label) => !String(label).includes('身份证'));
  const sdPayload = sd.payload || {};
  const plantDetected = plant.optionCount !== 2
    || plantLabels.some((label) => String(label).includes('身份证'));

  return {
    measurements: {
      S3604_DOM_SD_OPTION_COUNT: typeof sd.optionCount === 'number' ? sd.optionCount : -1,
      S3604_DOM_SD_LABEL_SECOND_DOC: sdLabels.includes('第二证件照片不清晰或不完整') ? 1 : 0,
      S3604_DOM_SD_NO_ID_CARD_COPY: sdNoIdCard ? 1 : 0,
      S3604_DOM_SD_SUBMIT_NO_REASON: sd.enabledWithoutReason === true && sd.submissions === 1 ? 1 : 0,
      S3604_DOM_SD_PAYLOAD: sdPayload.action === 'reject'
        && sdPayload.reject_code === 'id_photo_unclear'
        && sdPayload.reason === '' ? 1 : 0,
      S3604_DOM_REG_OPTION_COUNT: typeof reg.optionCount === 'number' ? reg.optionCount : -1,
      S3604_DOM_REG_ID_CARD_LABEL_KEPT: regLabels.includes('身份证照片不清晰或不完整') ? 1 : 0,
      S3604_DOM_RENDER_ERRORS: countErrors([sd, reg, plant]),
      S3604_DOM_NEG_KIND_FILTER_RED: plantDetected ? 1 : 0,
    },
    details: {
      sd: {
        optionCount: sd.optionCount,
        optionLabels: sdLabels,
        modalTextBefore: sd.modalTextBefore,
        modalTextAfter: sd.modalTextAfter,
        enabledWithoutReason: sd.enabledWithoutReason,
        payload: sdPayload,
      },
      reg: { optionCount: reg.optionCount, optionLabels: regLabels },
      plant: { optionCount: plant.optionCount, optionLabels: plantLabels },
    },
  };
}

let result;
try {
  result = await runReject();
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
