#!/usr/bin/env node
// #3518 — PC second_doc 通过弹窗真实 DOM 证据（R3）。
// 沿用 verify-3548.mjs 的 esbuild + headless Chromium + MemoryRouter + fetch stub 模式。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3518/page');
const VIRTUAL_TIME_BUDGET = 30000;

const FIXTURES = {
  list: [
    {
      batch_id: 'b-second-3518-a',
      user_id: 'u-3518-a',
      user_name: '张三',
      kind: 'second_doc',
      id_photos: ['/uploads/media/id_photos/3518_other.jpg'],
      selfie_urls: [],
      submitted_at: '2026-08-28T10:05:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
      id_photo_other_type: 'student',
      latest_face_capture: {
        batch_id: 'b-reg-3518-a',
        kind: 'registration',
        submitted_at: '2026-08-28T10:00:00Z',
        selfie_urls: [
          '/uploads/media/face_captures/3518/u-a/selfie.jpg',
          '/uploads/media/face_captures/3518/u-a/selfie.mp4',
        ],
      },
    },
    {
      batch_id: 'b-second-3518-b',
      user_id: 'u-3518-b',
      user_name: '李四',
      kind: 'second_doc',
      id_photos: ['/uploads/media/id_photos/3518_other_b.jpg'],
      selfie_urls: [],
      submitted_at: '2026-08-29T10:05:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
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
    R3_USER_NAME_SHOWN: 0,
    R3_SECOND_PHOTO_SHOWN: 0,
    R3_HISTORY_TYPE_SHOWN: 0,
    R3_HISTORY_TYPE_EMPTY_ABSENT: 0,
    R3_SOURCE_BATCH_SHOWN: 0,
    R3_SOURCE_TIME_SHOWN: 0,
    R3_SELFIE_PHOTO_SHOWN: 0,
    R3_SELFIE_PHOTO_PREVIEW: 0,
    R3_SELFIE_VIDEO_CONTROLS: 0,
    R3_NO_FACE_CAPTURE_NONE: 0,
    R3_NO_FRONT_BACK_LABELS: 0,
    R3_NO_TYPE_SELECT: 0,
    R3_RENDER_ERRORS: 0,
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
    details.bodyText = document.body.innerText.slice(0, 600);
    measurements.R3_RENDER_ERRORS = ERRORS.length || 1;
    publish({ measurements, details, errors: ERRORS });
    return;
  }
  const rowA = rows.find((r) => (r.innerText || '').includes('张三'));
  const rowB = rows.find((r) => (r.innerText || '').includes('李四'));
  if (!rowA || !rowB) {
    details.error = 'rows for fixtures not found';
    details.rows = rows.map((r) => (r.innerText || '').slice(0, 100));
    publish({ measurements, details, errors: ERRORS });
    return;
  }

  // Fixture A: 有历史类型 + 有最近核身照片/视频。
  rowButton(rowA, '通过').click();
  let modal = await waitFor(() => {
    const m = openModal();
    return m && m.querySelector('[data-testid="approve-modal"]') ? m : null;
  }, 6000);
  if (!modal) throw new Error('fixture A approve modal missing');
  let modalText = modal.innerText || '';
  let normText = norm(modalText);
  const nameEl = modal.querySelector('[data-testid="second-doc-user-name"]');
  measurements.R3_USER_NAME_SHOWN = nameEl && norm(nameEl.textContent).includes(norm('张三')) ? 1 : 0;
  const compare = modal.querySelector('[data-testid="id-photo-compare"]');
  const compareImgs = compare ? compare.querySelectorAll('img').length : 0;
  const compareText = compare ? norm(compare.textContent || '') : '';
  measurements.R3_SECOND_PHOTO_SHOWN = compareImgs === 1 && compareText.includes(norm('第二证件照')) ? 1 : 0;
  const historyEl = modal.querySelector('[data-testid="second-doc-history-type"]');
  measurements.R3_HISTORY_TYPE_SHOWN = historyEl && norm(historyEl.textContent).includes(norm('学生证'))
    && norm(historyEl.textContent).includes(norm('只读')) ? 1 : 0;
  const capture = modal.querySelector('[data-testid="second-doc-face-capture"]');
  const captureText = capture ? (capture.innerText || '') : '';
  const captureNorm = norm(captureText);
  measurements.R3_SOURCE_BATCH_SHOWN = captureNorm.includes(norm('来源批次：')) && captureText.includes('b-reg-3518-a') ? 1 : 0;
  measurements.R3_SOURCE_TIME_SHOWN = captureNorm.includes(norm('提交时间：')) &&
    (captureNorm.includes(norm('8月28日 18:00')) || captureNorm.includes(norm('2026年8月28日 18:00'))) ? 1 : 0;
  const captureImgs = capture ? capture.querySelectorAll('img').length : 0;
  measurements.R3_SELFIE_PHOTO_SHOWN = captureImgs >= 1 && captureNorm.includes(norm('自拍照片')) ? 1 : 0;
  const videoEl = capture ? capture.querySelector('video') : null;
  const videoOk = videoEl && videoEl.hasAttribute('controls') && String(videoEl.getAttribute('src') || '').includes('selfie.mp4');
  measurements.R3_SELFIE_VIDEO_CONTROLS = videoOk ? 1 : 0;

  if (captureImgs >= 1) {
    capture.querySelector('img').click();
    await wait(700);
    const previewEl = document.querySelector('.ant-image-preview-root, .ant-image-preview-wrap, .ant-image-preview-mask, .ant-image-preview');
    measurements.R3_SELFIE_PHOTO_PREVIEW = previewEl ? 1 : 0;
  }
  const noFrontBackA = !normText.includes(norm('证件照正面')) && !normText.includes(norm('证件照反面'));
  const noSelectA = modal.querySelectorAll('select').length === 0 &&
    !normText.includes(norm('请选择第二证件类型'));
  details.fixtureA = { modalText: modalText.slice(0, 1200), captureImgs };
  await cancelModal(modal);

  // Fixture B: 无历史类型 + 无最近核身批次。
  rowButton(rowB, '通过').click();
  modal = await waitFor(() => {
    const m = openModal();
    return m && m.querySelector('[data-testid="approve-modal"]') ? m : null;
  }, 6000);
  if (!modal) throw new Error('fixture B approve modal missing');
  modalText = modal.innerText || '';
  normText = norm(modalText);
  const historyElB = modal.querySelector('[data-testid="second-doc-history-type"]');
  measurements.R3_HISTORY_TYPE_EMPTY_ABSENT = !historyElB && !normText.includes(norm('学生证')) &&
    !normText.includes(norm('历史第二证件类型')) ? 1 : 0;
  const captureB = modal.querySelector('[data-testid="second-doc-face-capture"]');
  const captureBNorm = captureB ? norm(captureB.innerText || '') : '';
  measurements.R3_NO_FACE_CAPTURE_NONE = captureBNorm.includes(norm('最近核身/注册核身批次：无')) ? 1 : 0;
  const noFrontBackB = !normText.includes(norm('证件照正面')) && !normText.includes(norm('证件照反面'));
  const noSelectB = modal.querySelectorAll('select').length === 0 &&
    !normText.includes(norm('请选择第二证件类型'));
  measurements.R3_NO_FRONT_BACK_LABELS = noFrontBackA && noFrontBackB ? 1 : 0;
  measurements.R3_NO_TYPE_SELECT = noSelectA && noSelectB ? 1 : 0;
  details.fixtureB = { modalText: modalText.slice(0, 1200) };
  await cancelModal(modal);

  measurements.R3_RENDER_ERRORS = ERRORS.length;
  publish({ measurements, details, errors: ERRORS });
}
main().catch((error) => {
  publish({
    measurements: {
      R3_USER_NAME_SHOWN: 0,
      R3_SECOND_PHOTO_SHOWN: 0,
      R3_HISTORY_TYPE_SHOWN: 0,
      R3_HISTORY_TYPE_EMPTY_ABSENT: 0,
      R3_SOURCE_BATCH_SHOWN: 0,
      R3_SOURCE_TIME_SHOWN: 0,
      R3_SELFIE_PHOTO_SHOWN: 0,
      R3_SELFIE_PHOTO_PREVIEW: 0,
      R3_SELFIE_VIDEO_CONTROLS: 0,
      R3_NO_FACE_CAPTURE_NONE: 0,
      R3_NO_FRONT_BACK_LABELS: 0,
      R3_NO_TYPE_SELECT: 0,
      R3_RENDER_ERRORS: 1,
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
  const ok = m.R3_USER_NAME_SHOWN === 1 &&
    m.R3_SECOND_PHOTO_SHOWN === 1 &&
    m.R3_HISTORY_TYPE_SHOWN === 1 &&
    m.R3_HISTORY_TYPE_EMPTY_ABSENT === 1 &&
    m.R3_SOURCE_BATCH_SHOWN === 1 &&
    m.R3_SOURCE_TIME_SHOWN === 1 &&
    m.R3_SELFIE_PHOTO_SHOWN === 1 &&
    m.R3_SELFIE_PHOTO_PREVIEW === 1 &&
    m.R3_SELFIE_VIDEO_CONTROLS === 1 &&
    m.R3_NO_FACE_CAPTURE_NONE === 1 &&
    m.R3_NO_FRONT_BACK_LABELS === 1 &&
    m.R3_NO_TYPE_SELECT === 1 &&
    m.R3_RENDER_ERRORS === 0;
  console.log(`HARNESS_ASSERT_OK=${ok ? 1 : 0}`);
  process.exit(ok ? 0 : 1);
}).catch((error) => {
  console.error(String(error && error.stack || error));
  console.error('HARNESS_FAILED');
  process.exit(1);
});
