#!/usr/bin/env node
// #3825 — PC 实名审核队列等待态真实 DOM + 弹窗身份证正面对比（R2）。
// 沿用 verify-3603.mjs 模式：esbuild 打包真实 FaceReviewPage，headless Chromium 驱动，
// 结果写入 $VERIFY_OUT JSON（measurements 即合同 token）。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，基础设施错误，不得当 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3825/page');
const VIRTUAL_TIME_BUDGET = 30000;

const FIXTURES = {
  list: [
    {
      batch_id: 'b-sd-wait-3825',
      user_id: 'u-sd-wait-3825',
      user_name: '等待用户',
      kind: 'second_doc',
      first_doc_approved: false,
      id_photos: ['/uploads/media/id_photos/3825_other_wait.jpg'],
      selfie_urls: [],
      submitted_at: '2026-12-30T10:00:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
      id_photo_other_type: 'student',
    },
    {
      batch_id: 'b-sd-ok-3825',
      user_id: 'u-sd-ok-3825',
      user_name: '通过用户',
      kind: 'second_doc',
      first_doc_approved: true,
      id_photos: ['/uploads/media/id_photos/3825_other_ok.jpg'],
      selfie_urls: [],
      submitted_at: '2026-12-30T10:01:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
      id_photo_other_type: 'work',
      id_front_photo: '/uploads/media/id_photos/3825_front_ok.jpg',
    },
  ],
  history: [],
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
function jsonResponse(payload) {
  return new Response(JSON.stringify(payload), {
    status: 200,
    headers: { 'Content-Type': 'application/json' },
  });
}
window.fetch = async (url, options) => {
  const method = (options && options.method) || 'GET';
  const target = String(url || '');
  if (method === 'GET' && /\\/admin\\/face-review\\/queue(\\?|$)/.test(target)) {
    return jsonResponse({ code: 20000, data: { list: FIXTURES.list, total: 2, page: 1, page_size: 20 } });
  }
  if (method === 'GET' && /\\/admin\\/face-review\\/history(\\?|$)/.test(target)) {
    return jsonResponse({ code: 20000, data: { list: [], total: 0, page: 1, page_size: 20 } });
  }
  return jsonResponse({ code: 20000, data: {} });
};
async function waitFor(fn, timeout) {
  const deadline = Date.now() + (timeout || 12000);
  while (Date.now() < deadline) {
    const value = fn();
    if (value) return value;
    await wait(80);
  }
  return null;
}
function visibleRows() {
  return Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'))
    .filter((row) => row.querySelector('[data-testid="queue-review-target"]'));
}
function rowButton(row, label) {
  return Array.from(row.querySelectorAll('button')).find((b) => norm(b.textContent) === label) || null;
}
function findModal(testId) {
  return Array.from(document.querySelectorAll('.ant-modal')).find((m) => m.querySelector('[data-testid="' + testId + '"]')) || null;
}
`;

const PAGE_BODY = `
async function main() {
  const measurements = {
    R2_WAITING_NO_START_BUTTON: 0,
    R2_WAITING_COPY: 0,
    R2_VERIFIED_START_BUTTON: 0,
    R2_START_OPENS_REVIEW_MODAL: 0,
    R2_REVIEW_MODAL_DECISION_BUTTONS: 0,
    R2_APPROVE_COMPARE_FRONT: 0,
    R2_REJECT_COMPARE_FRONT: 0,
    R2_COMPARE_NO_BACK_OR_OTHER: 0,
    R2_VERIFIED_FRONT_IMAGE: 0,
    R2_NO_JS_ERRORS: 0,
  };
  const details = {};
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(
    MemoryRouter,
    null,
    React.createElement(FaceReviewPage, null),
  ));

  const rows = await waitFor(() => {
    const found = visibleRows();
    return found.length === 2 ? found : null;
  }, 12000);
  if (!rows) {
    details.error = 'queue rows not rendered';
    details.bodyText = (document.body.innerText || '').slice(0, 800);
    publish({ measurements, details, errors: ERRORS });
    return;
  }
  const rowWait = rows.find((r) => (r.innerText || '').includes('等待用户')) || null;
  const rowOk = rows.find((r) => (r.innerText || '').includes('通过用户')) || null;
  if (!rowWait || !rowOk) {
    details.error = 'fixture rows missing';
    publish({ measurements, details, errors: ERRORS });
    return;
  }

  const waitButtons = Array.from(rowWait.querySelectorAll('button'));
  const waitEl = rowWait.querySelector('[data-testid="second-doc-waiting-first-doc"]');
  measurements.R2_WAITING_NO_START_BUTTON = waitButtons.length === 0 ? 1 : 0;
  measurements.R2_WAITING_COPY =
    waitEl && norm(waitEl.textContent).includes(norm('等待身份证照审核结果')) ? 1 : 0;
  details.waitRowText = (rowWait.innerText || '').slice(0, 300);
  details.waitButtons = waitButtons.map((b) => norm(b.textContent));

  const okButtons = Array.from(rowOk.querySelectorAll('button'));
  const startBtn = okButtons.find((b) => b.getAttribute('data-testid') === 'queue-start-review') || null;
  const startOnly = okButtons.length === 1 && startBtn && norm(startBtn.textContent) === norm('开始审核');
  measurements.R2_VERIFIED_START_BUTTON = startOnly ? 1 : 0;
  details.okButtons = okButtons.map((b) => ({ text: norm(b.textContent), testid: b.getAttribute('data-testid') }));
  if (!startOnly) {
    measurements.R2_NO_JS_ERRORS = ERRORS.length === 0 ? 1 : 0;
    publish({ measurements, details, errors: ERRORS });
    return;
  }

  function compareCheck(modal) {
    if (!modal) return { ok: false, noBackOrOther: false, hasFrontImg: false, text: '', srcs: [] };
    const compare = modal.querySelector('[data-testid="second-doc-compare"]');
    if (!compare) return { ok: false, noBackOrOther: false, hasFrontImg: false, text: '', srcs: [] };
    const text = compare.innerText || compare.textContent || '';
    const imgs = Array.from(compare.querySelectorAll('img'));
    const srcs = imgs.map((img) => String(img.getAttribute('src') || ''));
    const allContent = (modal.innerText || modal.textContent || '');
    const hasFrontLabel = norm(text).includes(norm('身份证正面'));
    const hasSecondLabel = norm(text).includes(norm('第二证件照'));
    const hasFrontImg = srcs.some((s) => s.includes('3825_front_ok.jpg'));
    // #3825 D17/D18: 满足行必须真实身份证正面图片，不得以存量占位（未返回身份证正面照片）通过。
    const ok = hasFrontLabel && hasSecondLabel && hasFrontImg;
    const noBackOrOther = !norm(allContent).includes(norm('证件照反面')) &&
      !norm(allContent).includes(norm('身份证反面')) &&
      !srcs.some((s) => s.includes('back') || s.includes('3825_other_wait')) &&
      !norm(text).includes(norm('其他资料'));
    return { ok, noBackOrOther, hasFrontImg, text: allContent.slice(0, 600), srcs };
  }

  startBtn.click();
  const reviewModal = await waitFor(() => findModal('review-modal'), 8000);
  measurements.R2_START_OPENS_REVIEW_MODAL = reviewModal ? 1 : 0;
  if (reviewModal) {
    const rejectBtn = reviewModal.querySelector('[data-testid="review-reject"]');
    const approveBtn = reviewModal.querySelector('[data-testid="approve-submit"]');
    const hasDecisionButtons = rejectBtn && approveBtn &&
      norm(rejectBtn.textContent).includes(norm('拒绝')) &&
      norm(approveBtn.textContent).includes(norm('通过'));
    measurements.R2_REVIEW_MODAL_DECISION_BUTTONS = hasDecisionButtons ? 1 : 0;
  }
  const approveCheck = compareCheck(reviewModal);
  measurements.R2_APPROVE_COMPARE_FRONT = approveCheck.ok ? 1 : 0;
  details.approveCompare = approveCheck;

  let rejectCheck = { ok: false, noBackOrOther: false, text: '', srcs: [] };
  const rejectBtnTrigger = reviewModal ? reviewModal.querySelector('[data-testid="review-reject"]') : null;
  if (rejectBtnTrigger) {
    rejectBtnTrigger.click();
    const rejectModal = await waitFor(() => findModal('reject-modal'), 8000);
    rejectCheck = compareCheck(rejectModal);
  }
  measurements.R2_REJECT_COMPARE_FRONT = rejectCheck.ok ? 1 : 0;
  details.rejectCompare = rejectCheck;

  measurements.R2_COMPARE_NO_BACK_OR_OTHER =
    approveCheck.noBackOrOther && rejectCheck.noBackOrOther ? 1 : 0;
  measurements.R2_VERIFIED_FRONT_IMAGE =
    approveCheck.hasFrontImg && rejectCheck.hasFrontImg ? 1 : 0;
  measurements.R2_NO_JS_ERRORS = ERRORS.length === 0 ? 1 : 0;
  details.errors = ERRORS;
  publish({ measurements, details, errors: ERRORS });
}
main().catch((error) => {
  publish({
    measurements: {
      R2_WAITING_NO_START_BUTTON: 0,
      R2_WAITING_COPY: 0,
      R2_VERIFIED_START_BUTTON: 0,
      R2_START_OPENS_REVIEW_MODAL: 0,
      R2_REVIEW_MODAL_DECISION_BUTTONS: 0,
      R2_APPROVE_COMPARE_FRONT: 0,
      R2_REJECT_COMPARE_FRONT: 0,
      R2_COMPARE_NO_BACK_OR_OTHER: 0,
      R2_VERIFIED_FRONT_IMAGE: 0,
      R2_NO_JS_ERRORS: 0,
    },
    details: { error: String((error && error.stack) || error) },
    errors: ERRORS,
  });
});
`;

function entrySource() {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    "import { MemoryRouter } from 'react-router-dom';",
    "import FaceReviewPage from './src/pages/admin/face-review/index.jsx';",
    PAGE_PRELUDE + PAGE_BODY,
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

let result;
try {
  const bundleFile = resolve(OUT_DIR, 'bundle-page.js');
  await bundle(entrySource(), bundleFile);
  const pageFile = resolve(OUT_DIR, 'page.html');
  writeFileSync(
    pageFile,
    `<!doctype html><html><body><div id="root"></div><script src="./bundle-page.js"></script></body></html>`,
  );
  result = runChromium(pageFile);
} catch (error) {
  const out = process.env.VERIFY_OUT;
  if (out) {
    writeFileSync(out, JSON.stringify({ ok: false, measurements: {}, details: { error: String(error) } }));
  }
  console.error(`HARNESS_FAILED: ${error && error.message ? error.message : error}`);
  process.exit(1);
}

const out = process.env.VERIFY_OUT;
if (out) {
  writeFileSync(out, JSON.stringify({ ok: true, measurements: result.measurements || {}, details: result.details || {} }));
}
console.log('HARNESS_OK mode=pc');
for (const [key, value] of Object.entries(result.measurements || {})) {
  console.log(`${key}=${value}`);
}
console.log(`DETAILS=${JSON.stringify(result.details || {})}`);
