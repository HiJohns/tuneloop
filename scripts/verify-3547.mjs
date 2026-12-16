#!/usr/bin/env node
// #3547 — 实名审核驳回弹窗的真实 DOM 证据（标准 4 类无原因可提交 / other 必填原因提示）。
//
// 沿用 scripts/verify-3298.mjs 模式：用 esbuild 打包真实组件（含 antd），在 headless
// Chromium 中渲染并驱动，结果以 base64 快照回传给调用方。
//
// 用法（由 scripts/verify-3547.sh r2 调用）：
//   node scripts/verify-3547.mjs reject
//
// 输出：写入 $VERIFY_OUT 指定的 JSON（measurements = 合同 token），退出码 0 = 测量完成。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，基础设施错误，不得当 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'reject') {
  console.error('usage: node scripts/verify-3547.mjs reject');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3547/reject');
const MODALS = 'frontend-pc/src/components/FaceReviewModals.jsx';
const PLANT_COMPONENT = 'frontend-pc/src/components/__plant_3547_modals.jsx';
const PLANT_ABS = resolve(ROOT, PLANT_COMPONENT);
const VIRTUAL_TIME_BUDGET = 20000;

const FIXTURE = {
  batch_id: 'b-reject-3547',
  kind: 'registration',
  id_photos: ['/uploads/media/front.jpg', '/uploads/media/back.jpg'],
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
const FIXTURE = ${JSON.stringify(FIXTURE)};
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
function setTextArea(selector, value) {
  const el = document.querySelector(selector);
  if (!el) throw new Error('missing field: ' + selector);
  const setter = Object.getOwnPropertyDescriptor(window.HTMLTextAreaElement.prototype, 'value').set;
  setter.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
}
function rejectModal() {
  return React.createElement(FaceReviewRejectModal, {
    open: true,
    record: FIXTURE,
    submitting: false,
    onSubmit: (payload) => SUBMISSIONS.push(payload),
    onCancel: () => {},
  });
}
async function chooseOption(labelPart) {
  const selectRoot = document.querySelector('.reject-code-select');
  if (!selectRoot) throw new Error('missing .reject-code-select');
  const selector = selectRoot.querySelector('.ant-select-selector');
  selector.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
  selector.click();
  await wait(600);
  const optionEls = Array.from(document.querySelectorAll('.ant-select-item-option'));
  const target = optionEls.find((el) => (el.textContent || '').includes(labelPart));
  if (!target) throw new Error('missing option: ' + labelPart);
  target.click();
  await wait(500);
}
`;

const REJECT_BODY = `
async function main() {
  const scenario = window.__SCENARIO || 'std';
  const root = createRoot(document.getElementById('root'));
  root.render(rejectModal());
  await wait(900);

  const textarea = document.querySelector('#reject-reason');
  const state0 = {
    modalRendered: Boolean(document.querySelector('[data-testid="reject-modal"]')),
    textareaExists: Boolean(textarea),
    submitDisabledInitial: Boolean(submitButton('reject-submit', '确认驳回') && submitButton('reject-submit', '确认驳回').disabled),
  };

  if (scenario === 'std') {
    await chooseOption('姓名与身份证不一致');
    const textareaAfter = document.querySelector('#reject-reason');
    const submit = submitButton('reject-submit', '确认驳回');
    const placeholder = textareaAfter ? textareaAfter.getAttribute('placeholder') || '' : '';
    const enabled = Boolean(submit && !submit.disabled);
    if (submit && enabled) submit.click();
    await wait(500);
    publish({
      state: state0,
      placeholder: placeholder,
      enabledWithoutReason: enabled,
      hintCount: document.querySelectorAll('[data-testid="reject-other-reason-hint"]').length,
      submissions: SUBMISSIONS.length,
      payload: SUBMISSIONS[0] || null,
      errors: ERRORS,
    });
    return;
  }

  if (scenario === 'other' || scenario === 'plant-other') {
    await chooseOption('其他（见审核备注）');
    const textareaAfter = document.querySelector('#reject-reason');
    const submit0 = submitButton('reject-submit', '确认驳回');
    const placeholder = textareaAfter ? textareaAfter.getAttribute('placeholder') || '' : '';
    const hintEl = document.querySelector('[data-testid="reject-other-reason-hint"]');
    const hintText = hintEl ? (hintEl.innerText || hintEl.textContent || '') : '';
    const disabledWithoutReason = Boolean(submit0 && submit0.disabled);
    const hintVisible = Boolean(hintEl && hintText.includes('选择「其他」时请填写驳回原因'));

    if (scenario === 'plant-other') {
      if (submit0 && !submit0.disabled) submit0.click();
      await wait(500);
      const enabledWithoutReason = Boolean(submit0 && !submit0.disabled);
      publish({
        state: state0,
        placeholder: placeholder,
        disabledWithoutReason: disabledWithoutReason,
        enabledWithoutReason: enabledWithoutReason,
        hintVisible: hintVisible,
        submissions: SUBMISSIONS.length,
        payload: SUBMISSIONS[0] || null,
        errors: ERRORS,
      });
      return;
    }

    setTextArea('#reject-reason', '请补充材料');
    await wait(500);
    const submit1 = submitButton('reject-submit', '确认驳回');
    const enabledWithReason = Boolean(submit1 && !submit1.disabled);
    const hintAfter = document.querySelectorAll('[data-testid="reject-other-reason-hint"]').length;
    if (submit1 && enabledWithReason) submit1.click();
    await wait(500);
    publish({
      state: state0,
      placeholder: placeholder,
      disabledWithoutReason: disabledWithoutReason,
      hintVisible: hintVisible,
      hintAfterCount: hintAfter,
      enabledWithReason: enabledWithReason,
      submissions: SUBMISSIONS.length,
      payload: SUBMISSIONS[0] || null,
      errors: ERRORS,
    });
  }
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
  const bundleFile = resolve(OUT_DIR, 'bundle-3547.js');
  await bundle(entrySource('./src/components/FaceReviewModals'), bundleFile);

  const std = runChromium(writePage('std', './bundle-3547.js', 'std'));
  const other = runChromium(writePage('other', './bundle-3547.js', 'other'));

  // 植入副本：把 gate 替换为「选中类型即 ok」，去掉 other 原因门 → 未填原因即可提交（判据必须可检出）。
  plantSource('const gate = validateRejectForm({ rejectCode, reason })',
    'const gate = { ok: Boolean(String(rejectCode || \'\').trim()), message: \'\' }');
  const plantBundle = resolve(OUT_DIR, 'bundle-plant-3547.js');
  await bundle(entrySource('./src/components/__plant_3547_modals'), plantBundle);
  const plant = runChromium(writePage('plant-other', './bundle-plant-3547.js', 'plant-other'));

  const stdPayload = std.payload || {};
  const otherPayload = other.payload || {};
  const plantPayload = plant.payload || {};
  const stdSubmit = std.enabledWithoutReason
    && std.submissions === 1
    && std.hintCount === 0
    && /选填/.test(std.placeholder || '');
  const plantDetected = plant.enabledWithoutReason === true
    && plant.submissions === 1
    && plantPayload.reject_code === 'other'
    && plantPayload.reason === '';

  return {
    measurements: {
      R2_DOM_STD_SUBMIT_NO_REASON: stdSubmit ? 1 : 0,
      R2_DOM_STD_PAYLOAD_EMPTY_REASON: stdPayload.action === 'reject'
        && stdPayload.reject_code === 'name_mismatch'
        && stdPayload.reason === '' ? 1 : 0,
      R2_DOM_OTHER_DISABLED_NO_REASON: other.disabledWithoutReason ? 1 : 0,
      R2_DOM_OTHER_HINT_VISIBLE: other.hintVisible ? 1 : 0,
      R2_DOM_OTHER_ENABLED_WITH_REASON: other.enabledWithReason ? 1 : 0,
      R2_DOM_OTHER_PAYLOAD: otherPayload.action === 'reject'
        && otherPayload.reject_code === 'other'
        && otherPayload.reason === '请补充材料' ? 1 : 0,
      R2_DOM_RENDER_ERRORS: countErrors([std, other, plant]),
      R2_DOM_PLANT_OTHER_GATE_RED: plantDetected ? 1 : 0,
    },
    details: {
      std: { state: std.state, placeholder: std.placeholder, payload: stdPayload, submissions: std.submissions },
      other: {
        state: other.state,
        placeholder: other.placeholder,
        disabledWithoutReason: other.disabledWithoutReason,
        hintVisible: other.hintVisible,
        enabledWithReason: other.enabledWithReason,
        payload: otherPayload,
      },
      plant: {
        disabledWithoutReason: plant.disabledWithoutReason,
        enabledWithoutReason: plant.enabledWithoutReason,
        submissions: plant.submissions,
        payload: plantPayload,
      },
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
