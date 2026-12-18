#!/usr/bin/env node
// #3548 — PC 实名审核队列类型标签 / 照片分组 / 弹窗标题的真实 DOM 证据（R2）。
//
// 为什么需要它：frontend-pc 无 jsdom/vitest，沿用 scripts/verify-3298.mjs /
// verify-3519.mjs 的 esbuild + headless Chromium 方案：打包真实 FaceReviewPage +
// FaceReviewModals + MemoryRouter，用 fetch stub 返回同用户 registration / second_doc
// 两条 pending，点击行内「通过」「驳回」并读取真实 DOM。
//
// 用法（由 scripts/verify-3548.sh 调用）：
//   node scripts/verify-3548.mjs page
//
// 输出：写入 $VERIFY_OUT 指定的 JSON；退出码 0 = 测量完成。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，基础设施错误，不得当 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'page') {
  console.error('usage: node scripts/verify-3548.mjs page');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3548/page');
const VIRTUAL_TIME_BUDGET = 25000;

const FIXTURES = {
  list: [
    {
      batch_id: 'b-reg-3548',
      user_id: 'u-same-3548',
      user_name: '同一用户',
      kind: 'registration',
      id_photos: ['/uploads/media/id_photos/3548_front.jpg', '/uploads/media/id_photos/3548_back.jpg'],
      selfie_urls: ['/uploads/media/face_captures/u-same/batch-reg/selfie.jpg'],
      submitted_at: '2026-08-28T10:00:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
    },
    {
      batch_id: 'b-second-3548',
      user_id: 'u-same-3548',
      user_name: '同一用户',
      kind: 'second_doc',
      id_photos: ['/uploads/media/id_photos/3548_other.jpg'],
      selfie_urls: [],
      submitted_at: '2026-08-28T10:05:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
      id_photo_other_type: 'teacher',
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
    await wait(120);
  }
  return null;
}
function visibleRows() {
  return Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'))
    .filter((row) => row.querySelector('[data-testid="queue-review-target"]'));
}
function rowKindLabel(row) {
  const el = row.querySelector('[data-testid="queue-review-target"]');
  return el ? norm(el.textContent) : '';
}
function photoCount(row) {
  const wrap = row.querySelector('[data-testid="queue-id-photos"]');
  return wrap ? wrap.querySelectorAll('img').length : -1;
}
function rowButton(row, label) {
  return Array.from(row.querySelectorAll('button')).find((b) => norm(b.textContent) === label) || null;
}
function openModal() {
  const modals = Array.from(document.querySelectorAll('.ant-modal')).filter((m) => {
    const wrap = m.closest('.ant-modal-wrap');
    if (wrap && getComputedStyle(wrap).display === 'none') return false;
    return Boolean(m.querySelector('.ant-modal-title'));
  });
  return modals[modals.length - 1] || null;
}
async function cancelModal(modal) {
  if (!modal) return;
  const btn = Array.from(modal.querySelectorAll('.ant-modal-footer button'))
    .find((b) => norm(b.textContent) === '取消');
  if (btn) btn.click();
  await wait(900);
}
`;

const PAGE_BODY = `
async function main() {
  const measurements = {
    R2_ROW_KIND_DISTINCT: 0,
    R2_REG_ROW_LABEL_OK: 0,
    R2_SECOND_ROW_LABEL_OK: 0,
    R2_REG_ROW_PHOTOS: -1,
    R2_SECOND_ROW_PHOTOS: -1,
    R2_APPROVE_SECOND_TITLE_OK: 0,
    R2_APPROVE_SECOND_PHOTO_LABELS_OK: 0,
    R2_APPROVE_REG_TITLE_OK: 0,
    R2_APPROVE_REG_PHOTO_LABELS_OK: 0,
    R2_REJECT_SECOND_TITLE_OK: 0,
    R2_APPROVE_KIND_LABEL_OK: 0,
    R2_GENERIC_TITLE_ABSENT: 0,
    R2_RENDER_ERRORS: 0,
  };
  const details = {};
  let genericHits = document.body.innerText.includes('通过核身申请') || document.body.innerText.includes('驳回核身申请') ? 1 : 0;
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
    details.bodyText = document.body.innerText.slice(0, 600);
    measurements.R2_RENDER_ERRORS = ERRORS.length || 1;
    publish({ measurements, details, errors: ERRORS });
    return;
  }

  // #3560/#3603: 队列首列为「认证对象」纯文本（身份证 / 所选类型：本 fixture 为 teacher → 教职工证）。
  const regRow = rows.find((r) => rowKindLabel(r) === norm('身份证'));
  const secondRow = rows.find((r) => rowKindLabel(r) === norm('教职工证'));
  if (!regRow || !secondRow) {
    details.error = 'kind rows not found';
    details.labels = rows.map((r) => rowKindLabel(r));
    publish({ measurements, details, errors: ERRORS });
    return;
  }

  const regLabel = rowKindLabel(regRow);
  const secondLabel = rowKindLabel(secondRow);
  details.regLabel = regLabel;
  details.secondLabel = secondLabel;
  measurements.R2_ROW_KIND_DISTINCT = regLabel && secondLabel && regLabel !== secondLabel ? 1 : 0;
  measurements.R2_REG_ROW_LABEL_OK = regLabel === norm('身份证') ? 1 : 0;
  measurements.R2_SECOND_ROW_LABEL_OK = secondLabel === norm('教职工证') ? 1 : 0;
  measurements.R2_REG_ROW_PHOTOS = photoCount(regRow);
  measurements.R2_SECOND_ROW_PHOTOS = photoCount(secondRow);

  // 1) second_doc 通过弹窗
  rowButton(secondRow, '通过').click();
  let modal = await waitFor(() => {
    const m = openModal();
    return m && m.querySelector('[data-testid="approve-modal"]') ? m : null;
  }, 6000);
  if (!modal) throw new Error('second approve modal missing');
  let title = norm((modal.querySelector('.ant-modal-title') || {}).textContent || '');
  let modalText = modal.innerText || '';
  if (modalText.includes('通过核身申请') || modalText.includes('驳回核身申请')) genericHits += 1;
  const secondKindEl = modal.querySelector('[data-testid="approve-kind-label"]');
  const secondKindText = norm(secondKindEl ? secondKindEl.textContent : '');
  const secondCompare = modal.querySelector('[data-testid="id-photo-compare"]');
  const secondCompareImgs = secondCompare ? secondCompare.querySelectorAll('img').length : -1;
  const secondCompareText = secondCompare ? norm(secondCompare.textContent || '') : '';
  measurements.R2_APPROVE_SECOND_TITLE_OK =
    title.includes(norm('通过第二证件复审')) && !title.includes(norm('通过核身申请')) ? 1 : 0;
  measurements.R2_APPROVE_SECOND_PHOTO_LABELS_OK =
    secondCompareImgs === 1 && secondCompareText.includes(norm('第二证件照')) &&
    !secondCompareText.includes(norm('证件照正面')) && !secondCompareText.includes(norm('证件照反面')) ? 1 : 0;
  details.approveSecond = { title, secondKindText, secondCompareImgs, secondCompareText };
  await cancelModal(modal);

  // 2) registration 通过弹窗
  rowButton(regRow, '通过').click();
  modal = await waitFor(() => {
    const m = openModal();
    return m && m.querySelector('[data-testid="approve-modal"]') ? m : null;
  }, 6000);
  if (!modal) throw new Error('registration approve modal missing');
  title = norm((modal.querySelector('.ant-modal-title') || {}).textContent || '');
  modalText = modal.innerText || '';
  if (modalText.includes('通过核身申请') || modalText.includes('驳回核身申请')) genericHits += 1;
  const regKindEl = modal.querySelector('[data-testid="approve-kind-label"]');
  const regKindText = norm(regKindEl ? regKindEl.textContent : '');
  const regCompare = modal.querySelector('[data-testid="id-photo-compare"]');
  const regCompareImgs = regCompare ? regCompare.querySelectorAll('img').length : -1;
  const regCompareText = regCompare ? norm(regCompare.textContent || '') : '';
  measurements.R2_APPROVE_REG_TITLE_OK =
    title.includes(norm('通过实名核身审核')) && !title.includes(norm('通过核身申请')) ? 1 : 0;
  measurements.R2_APPROVE_REG_PHOTO_LABELS_OK =
    regCompareImgs === 2 && regCompareText.includes(norm('证件照正面')) && regCompareText.includes(norm('证件照反面')) ? 1 : 0;
  details.approveReg = { title, regKindText, regCompareImgs, regCompareText };
  await cancelModal(modal);

  // 3) second_doc 驳回弹窗
  rowButton(secondRow, '驳回').click();
  modal = await waitFor(() => {
    const m = openModal();
    return m && m.querySelector('[data-testid="reject-modal"]') ? m : null;
  }, 6000);
  if (!modal) throw new Error('second reject modal missing');
  title = norm((modal.querySelector('.ant-modal-title') || {}).textContent || '');
  modalText = modal.innerText || '';
  if (modalText.includes('通过核身申请') || modalText.includes('驳回核身申请')) genericHits += 1;
  const rejectKindEl = modal.querySelector('[data-testid="reject-kind-label"]');
  const rejectKindText = norm(rejectKindEl ? rejectKindEl.textContent : '');
  measurements.R2_REJECT_SECOND_TITLE_OK =
    title.includes(norm('驳回第二证件复审')) && !title.includes(norm('驳回核身申请')) ? 1 : 0;
  measurements.R2_APPROVE_KIND_LABEL_OK =
    secondKindText.includes(norm('第二证件复审（仅第二证件照）')) &&
    regKindText.includes(norm('实名核身审核（身份证+人脸）')) &&
    rejectKindText.includes(norm('第二证件复审（仅第二证件照）')) ? 1 : 0;
  details.rejectSecond = { title, rejectKindText };
  await cancelModal(modal);

  measurements.R2_GENERIC_TITLE_ABSENT = genericHits === 0 ? 1 : 0;
  measurements.R2_RENDER_ERRORS = ERRORS.length;
  publish({ measurements, details, errors: ERRORS });
}
main().catch((error) => {
  publish({
    measurements: {
      R2_ROW_KIND_DISTINCT: 0,
      R2_REG_ROW_LABEL_OK: 0,
      R2_SECOND_ROW_LABEL_OK: 0,
      R2_REG_ROW_PHOTOS: -1,
      R2_SECOND_ROW_PHOTOS: -1,
      R2_APPROVE_SECOND_TITLE_OK: 0,
      R2_APPROVE_SECOND_PHOTO_LABELS_OK: 0,
      R2_APPROVE_REG_TITLE_OK: 0,
      R2_APPROVE_REG_PHOTO_LABELS_OK: 0,
      R2_REJECT_SECOND_TITLE_OK: 0,
      R2_APPROVE_KIND_LABEL_OK: 0,
      R2_GENERIC_TITLE_ABSENT: 0,
      R2_RENDER_ERRORS: 1,
    },
    details: { error: String(error && error.stack || error) },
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

async function runPage() {
  const bundleFile = resolve(OUT_DIR, 'bundle-page.js');
  await bundle(entrySource(), bundleFile);
  const pageFile = resolve(OUT_DIR, 'page.html');
  writeFileSync(
    pageFile,
    `<!doctype html><html><body><div id="root"></div><script src="./bundle-page.js"></script></body></html>`,
  );
  const result = runChromium(pageFile);
  const out = {
    measurements: result.measurements || {},
    details: result.details || {},
    errors: result.errors || [],
  };
  if (process.env.VERIFY_OUT) {
    writeFileSync(process.env.VERIFY_OUT, JSON.stringify(out, null, 2));
  }
  console.log(`HARNESS_OK=${Object.keys(out.measurements).length}`);
  console.log(`R2_RENDER_ERRORS=${out.measurements.R2_RENDER_ERRORS}`);
  return out;
}

runPage().then((out) => {
  const m = out.measurements || {};
  const ok = m.R2_ROW_KIND_DISTINCT === 1 &&
    m.R2_REG_ROW_LABEL_OK === 1 &&
    m.R2_SECOND_ROW_LABEL_OK === 1 &&
    m.R2_REG_ROW_PHOTOS === 2 &&
    m.R2_SECOND_ROW_PHOTOS === 1 &&
    m.R2_APPROVE_SECOND_TITLE_OK === 1 &&
    m.R2_APPROVE_SECOND_PHOTO_LABELS_OK === 1 &&
    m.R2_APPROVE_REG_TITLE_OK === 1 &&
    m.R2_APPROVE_REG_PHOTO_LABELS_OK === 1 &&
    m.R2_REJECT_SECOND_TITLE_OK === 1 &&
    m.R2_APPROVE_KIND_LABEL_OK === 1 &&
    m.R2_GENERIC_TITLE_ABSENT === 1 &&
    m.R2_RENDER_ERRORS === 0;
  console.log(`HARNESS_ASSERT_OK=${ok ? 1 : 0}`);
  process.exit(ok ? 0 : 1);
}).catch((error) => {
  console.error(String(error && error.stack || error));
  console.error('HARNESS_FAILED');
  process.exit(1);
});
