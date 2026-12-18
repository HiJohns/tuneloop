#!/usr/bin/env node
// #3562 — PC 实名审核页第二证件类型展示真实 DOM 证据（R4）。
// 沿用 verify-3518.mjs / verify-3548.mjs 的 esbuild + headless Chromium +
// MemoryRouter + fetch stub 模式。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3562/page');
const VIRTUAL_TIME_BUDGET = 30000;

const FIXTURES = {
  list: [
    {
      batch_id: 'b-second-3562-a',
      user_id: 'u-3562-a',
      user_name: '张三',
      kind: 'second_doc',
      id_photos: ['/uploads/media/id_photos/3562_other.jpg'],
      selfie_urls: [],
      submitted_at: '2026-12-16T10:05:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
      id_photo_other_type: 'student',
    },
    {
      batch_id: 'b-second-3562-b',
      user_id: 'u-3562-b',
      user_name: '李四',
      kind: 'second_doc',
      id_photos: ['/uploads/media/id_photos/3562_other_b.jpg'],
      selfie_urls: [],
      submitted_at: '2026-12-16T10:06:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
      id_photo_other_type: '',
    },
    {
      batch_id: 'b-reg-3562-c',
      user_id: 'u-3562-c',
      user_name: '王五',
      kind: 'registration',
      id_photos: ['/uploads/media/front.jpg', '/uploads/media/back.jpg'],
      selfie_urls: ['/uploads/media/selfie.jpg'],
      submitted_at: '2026-12-16T10:07:00Z',
      id_info_collected: false,
      id_photo_other_type: '',
    },
  ],
  history: [
    {
      batch_id: 'h-second-3562-a',
      user_id: 'u-3562-a',
      user_name: '张三',
      real_name: '张三',
      kind: 'second_doc',
      result: 'approve',
      reviewed_by: '审核员甲',
      reviewed_at: '2026-12-16T11:00:00Z',
      submitted_at: '2026-12-16T10:05:00Z',
      second_doc_type: 'student',
    },
    {
      batch_id: 'h-second-3562-b',
      user_id: 'u-3562-b',
      user_name: '李四',
      real_name: '李四',
      kind: 'second_doc',
      result: 'approve',
      reviewed_by: '审核员甲',
      reviewed_at: '2026-12-16T11:05:00Z',
      submitted_at: '2026-12-16T10:06:00Z',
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
    return jsonResponse({ code: 20000, data: { list: FIXTURES.list, total: 3, page: 1, page_size: 20 } });
  }
  if (method === 'GET' && /\\/admin\\/face-review\\/history(\\?|$)/.test(target)) {
    return jsonResponse({ code: 20000, data: { list: FIXTURES.history, total: 2, page: 1, page_size: 20 } });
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
function historyRows() {
  return Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'))
    .filter((row) => Array.from(row.querySelectorAll('button')).some((b) => norm(b.textContent) === norm('查看详情')));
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
function closeDetailModal(modal) {
  if (!modal) return;
  const btn = modal.querySelector('.ant-modal-close');
  if (btn) btn.click();
}
`;

const PAGE_BODY = `
async function main() {
  const measurements = {
    R4_QUEUE_TYPE_SHOWN: 0,
    R4_QUEUE_UNSET_SHOWN: 0,
    R4_REG_QUEUE_TYPE_DASH: 0,
    R4_MODAL_TYPE_SHOWN: 0,
    R4_MODAL_UNSET_SHOWN: 0,
    R4_REJECT_MODAL_TYPE_SHOWN: 0,
    R4_EMPTY_NOT_BLOCKED: 0,
    R4_HISTORY_TYPE_SHOWN: 0,
    R4_HISTORY_UNSET_SHOWN: 0,
    R4_NO_TYPE_SELECT: 0,
    R4_RENDER_ERRORS: 0,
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
    return found.length === 3 ? found : null;
  }, 12000);
  if (!rows) {
    details.error = 'queue rows not rendered';
    details.bodyText = document.body.innerText.slice(0, 800);
    measurements.R4_RENDER_ERRORS = ERRORS.length || 1;
    publish({ measurements, details, errors: ERRORS });
    return;
  }
  const rowA = rows.find((r) => (r.innerText || '').includes('张三'));
  const rowB = rows.find((r) => (r.innerText || '').includes('李四'));
  const rowC = rows.find((r) => (r.innerText || '').includes('王五'));
  if (!rowA || !rowB || !rowC) {
    details.error = 'rows for fixtures not found';
    details.rows = rows.map((r) => (r.innerText || '').slice(0, 120));
    publish({ measurements, details, errors: ERRORS });
    return;
  }

  // #3603：队列合并为单一最左「认证对象」列（queue-review-target），
  // 不再有独立「第二证件类型」列/queue-second-doc-type 节点/第二证件类型：前缀。
  const targetOf = (row) => {
    const el = row.querySelector('[data-testid="queue-review-target"]');
    return el ? norm(el.textContent) : '';
  };
  const headers = Array.from(document.querySelectorAll('.ant-table-thead th')).map((th) => norm(th.textContent));
  const typeCol = headers.indexOf(norm('第二证件类型'));
  const noTypeColumn = typeCol < 0;
  const queueTable = document.querySelector('.ant-table');
  const queueText = queueTable ? (queueTable.innerText || '') : '';
  const noLegacyPrefixOrNode = !queueText.includes('第二证件类型：')
    && !document.querySelector('[data-testid="queue-second-doc-type"]');
  const typeA = targetOf(rowA);
  measurements.R4_QUEUE_TYPE_SHOWN = noTypeColumn && noLegacyPrefixOrNode
    && typeA === norm('学生证') ? 1 : 0;
  const typeB = targetOf(rowB);
  measurements.R4_QUEUE_UNSET_SHOWN = noTypeColumn && noLegacyPrefixOrNode
    && typeB === norm('第二证件（未指定类型）') ? 1 : 0;

  // registration row 首列为「身份证」，无独立第二证件类型列（旧横线列已移除）。
  const typeC = targetOf(rowC);
  measurements.R4_REG_QUEUE_TYPE_DASH = noTypeColumn && noLegacyPrefixOrNode
    && typeC === norm('身份证') ? 1 : 0;
  details.typeCol = typeCol;
  details.rowC = rowC.innerText;

  // 通过弹窗：有类型 second_doc。
  rowButton(rowA, '通过').click();
  let modal = await waitFor(() => {
    const m = openModal();
    return m && m.querySelector('[data-testid="approve-modal"]') ? m : null;
  }, 6000);
  if (!modal) throw new Error('approve modal A missing');
  const modalTypeA = modal.querySelector('[data-testid="second-doc-history-type"]');
  measurements.R4_MODAL_TYPE_SHOWN = modalTypeA && norm(modalTypeA.textContent).includes(norm('第二证件类型：学生证'))
    && norm(modalTypeA.textContent).includes(norm('只读')) ? 1 : 0;
  const selectsInModalA = modal.querySelectorAll('select, input[type="radio"], input[type="checkbox"]').length;
  const noSelectA = selectsInModalA === 0 && !norm(modal.innerText).includes(norm('请选择第二证件类型'));
  await cancelModal(modal);

  // 通过弹窗：历史空类型不阻塞。
  rowButton(rowB, '通过').click();
  modal = await waitFor(() => {
    const m = openModal();
    return m && m.querySelector('[data-testid="approve-modal"]') ? m : null;
  }, 6000);
  if (!modal) throw new Error('approve modal B missing');
  const unsetB = modal.querySelector('[data-testid="second-doc-type-unset"]');
  measurements.R4_MODAL_UNSET_SHOWN = unsetB && norm(unsetB.textContent).includes(norm('未指定（历史数据）')) ? 1 : 0;
  const submitBtnB = modal.querySelector('[data-testid="approve-submit"]');
  measurements.R4_EMPTY_NOT_BLOCKED = submitBtnB && !submitBtnB.disabled ? 1 : 0;
  const selectsInModalB = modal.querySelectorAll('select, input[type="radio"], input[type="checkbox"]').length;
  const noSelectB = selectsInModalB === 0 && !norm(modal.innerText).includes(norm('请选择第二证件类型'));
  await cancelModal(modal);

  // 驳回弹窗同样展示用户所选类型。
  rowButton(rowA, '驳回').click();
  modal = await waitFor(() => {
    const m = openModal();
    return m && m.querySelector('[data-testid="reject-modal"]') ? m : null;
  }, 6000);
  if (!modal) throw new Error('reject modal A missing');
  const rejectType = modal.querySelector('[data-testid="second-doc-history-type"]');
  measurements.R4_REJECT_MODAL_TYPE_SHOWN = rejectType && norm(rejectType.textContent).includes(norm('学生证')) ? 1 : 0;
  const selectsInModalR = modal.querySelectorAll('select, input[type="radio"], input[type="checkbox"]').length;
  const noSelectR = selectsInModalR === 0 && !norm(modal.innerText).includes(norm('请选择第二证件类型'));
  await cancelModal(modal);

  // 审核历史 tab。
  const historyTab = Array.from(document.querySelectorAll('.ant-tabs-tab')).find((el) => norm(el.textContent).includes(norm('审核历史')));
  if (!historyTab) throw new Error('history tab missing');
  historyTab.click();
  const hRows = await waitFor(() => {
    const found = historyRows();
    return found.length === 2 ? found : null;
  }, 12000);
  if (!hRows) throw new Error('history rows not rendered');
  const hA = hRows.find((r) => (r.innerText || '').includes('张三'));
  const hB = hRows.find((r) => (r.innerText || '').includes('李四'));
  if (!hA || !hB) throw new Error('history fixture rows missing');

  rowButton(hA, '查看详情').click();
  modal = await waitFor(() => {
    const m = openModal();
    return m && m.querySelector('[data-testid="history-second-doc-type"]') ? m : null;
  }, 6000);
  if (!modal) throw new Error('history detail modal A missing');
  const histTypeA = modal.querySelector('[data-testid="history-second-doc-type"]');
  measurements.R4_HISTORY_TYPE_SHOWN = histTypeA && norm(histTypeA.textContent).includes(norm('学生证')) ? 1 : 0;
  closeDetailModal(modal);
  await wait(900);

  rowButton(hB, '查看详情').click();
  modal = await waitFor(() => {
    const m = openModal();
    return m && m.querySelector('[data-testid="history-second-doc-type-unset"]') ? m : null;
  }, 6000);
  if (!modal) throw new Error('history detail modal B missing');
  const histTypeB = modal.querySelector('[data-testid="history-second-doc-type-unset"]');
  measurements.R4_HISTORY_UNSET_SHOWN = histTypeB && norm(histTypeB.textContent).includes(norm('未指定（历史数据）')) ? 1 : 0;
  closeDetailModal(modal);
  await wait(600);

  // 页面/弹窗均无类型选择控件。
  const pageSelects = document.querySelectorAll('select').length;
  measurements.R4_NO_TYPE_SELECT = noSelectA && noSelectB && noSelectR && pageSelects === 0 ? 1 : 0;
  measurements.R4_RENDER_ERRORS = ERRORS.length;
  details.historyH = rowB.innerText;
  publish({ measurements, details, errors: ERRORS });
}
main().catch((error) => {
  publish({
    measurements: {
      R4_QUEUE_TYPE_SHOWN: 0,
      R4_QUEUE_UNSET_SHOWN: 0,
      R4_REG_QUEUE_TYPE_DASH: 0,
      R4_MODAL_TYPE_SHOWN: 0,
      R4_MODAL_UNSET_SHOWN: 0,
      R4_REJECT_MODAL_TYPE_SHOWN: 0,
      R4_EMPTY_NOT_BLOCKED: 0,
      R4_HISTORY_TYPE_SHOWN: 0,
      R4_HISTORY_UNSET_SHOWN: 0,
      R4_NO_TYPE_SELECT: 0,
      R4_RENDER_ERRORS: 1,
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
  for (const [key, value] of Object.entries(out.measurements)) {
    console.log(`${key}=${value}`);
  }
  return out;
}

runPage().then((out) => {
  const m = out.measurements || {};
  const ok = m.R4_QUEUE_TYPE_SHOWN === 1 &&
    m.R4_QUEUE_UNSET_SHOWN === 1 &&
    m.R4_REG_QUEUE_TYPE_DASH === 1 &&
    m.R4_MODAL_TYPE_SHOWN === 1 &&
    m.R4_MODAL_UNSET_SHOWN === 1 &&
    m.R4_REJECT_MODAL_TYPE_SHOWN === 1 &&
    m.R4_EMPTY_NOT_BLOCKED === 1 &&
    m.R4_HISTORY_TYPE_SHOWN === 1 &&
    m.R4_HISTORY_UNSET_SHOWN === 1 &&
    m.R4_NO_TYPE_SELECT === 1 &&
    m.R4_RENDER_ERRORS === 0;
  console.log(`HARNESS_ASSERT_OK=${ok ? 1 : 0}`);
  process.exit(ok ? 0 : 1);
}).catch((error) => {
  console.error(String(error && error.stack || error));
  console.error('HARNESS_FAILED');
  process.exit(1);
});
