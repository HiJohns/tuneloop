#!/usr/bin/env node
// #3876 — PC merged identity review queue/dialog real DOM evidence
// (esbuild + headless Chromium; stub fetch; no pass on missing Chromium).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3876-pc');
const ENTRY = resolve(OUT_DIR, 'entry.jsx');
const BUNDLE = resolve(OUT_DIR, 'bundle.js');
const HTML = resolve(OUT_DIR, 'index.html');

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
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));
const CALLS = [];
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
async function waitFor(fn, timeout = 6000) {
  const start = Date.now();
  while (Date.now() - start < timeout) {
    try { if (fn()) return true; } catch {}
    await wait(50);
  }
  try { return !!fn(); } catch { return false; }
}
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
function makeResponse(status, body) {
  return {
    ok: status >= 200 && status < 300,
    status,
    headers: { get: () => null },
    json: async () => body,
    text: async () => JSON.stringify(body),
    clone() { return makeResponse(status, body); },
  };
}
function activeModal() {
  const contents = Array.from(document.querySelectorAll('.ant-modal-content')).filter((el) => {
    const wrap = el.closest('.ant-modal-wrap');
    if (!wrap) return false;
    const st = window.getComputedStyle(wrap);
    return st.display !== 'none' && st.visibility !== 'hidden';
  });
  return contents.length ? contents[contents.length - 1] : null;
}
function byTestId(scope, id) {
  return (scope || document).querySelector('[data-testid="' + id + '"]');
}
function button(scope, id) {
  return byTestId(scope, id);
}
function bodyText() {
  return (document.body && document.body.innerText) || '';
}
function messageHas(text) {
  return Array.from(document.querySelectorAll('.ant-message *'))
    .some((el) => (el.textContent || '').includes(text));
}
function clickEl(el) {
  if (!el) return false;
  el.click();
  return true;
}
function toggleCheckbox(modal) {
  const el = byTestId(modal, 'name-consistent-checkbox');
  const input = el && el.tagName === 'INPUT' ? el : (el ? el.querySelector('input') : null);
  if (!input) return false;
  input.click();
  if (!input.checked) {
    const label = input.closest('label');
    if (label) label.click();
  }
  return input.checked;
}
`;

const ENTRY_SRC = `import React from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import FaceReviewPage from './src/pages/admin/face-review/index.jsx';
${PAGE_PRELUDE}
const STATE = { batch: 'b1', queueFetches: 0, openCalls: [], reviewCalls: [] };
const ITEMS = {
  b1: {
    batch_id: 'b1', user_id: 'u1', user_name: '张三',
    kind: 'registration', includes_second_doc: true,
    review_target: '身份证和学生证', second_doc_type: 'student', second_doc_type_label: '学生证',
    id_photo_other_type: 'student', id_info_collected: true,
    real_name: '张三', id_card_no_masked: '****1234',
    id_card_expire: '2036-12-31', id_card_authority: '北京市公安局', id_card_address: '北京市东城区XX路1号',
    id_photos: ['/front.jpg', '/back.jpg', '/other.jpg'],
    selfie_urls: ['/selfie.jpg', '/selfie.mp4'],
    submitted_at: '2027-01-02T00:00:00Z', first_doc_approved: false,
  },
  b2: {
    batch_id: 'b2', user_id: 'u2', user_name: '李四',
    kind: 'registration', includes_second_doc: false,
    review_target: '身份证', id_info_collected: true,
    real_name: '李四', id_card_no_masked: '****5678',
    id_photo_expire: '2036-12-31', id_card_expire: '2036-12-31',
    id_card_authority: '北京市公安局', id_card_address: '北京市西城区XX路2号',
    id_photos: ['/front2.jpg', '/back2.jpg'],
    selfie_urls: ['/selfie2.jpg'],
    submitted_at: '2027-01-02T01:00:00Z', first_doc_approved: false,
  },
};
function sessionData(batchId) {
  const item = ITEMS[batchId];
  return {
    ...item,
    session_token: batchId === 'b1' ? 'tok-b1' : 'tok-b2',
    expires_at: '2027-01-02T00:15:00Z',
    id_photo_front: item.id_photos[0] || '',
    id_photo_back: item.id_photos[1] || '',
    id_photo_other: item.id_photos[2] || '',
  };
}
window.fetch = async (url, options = {}) => {
  const method = String((options && options.method) || 'GET').toUpperCase();
  const target = String(url);
  let body = null;
  if (options && typeof options.body === 'string') {
    try { body = JSON.parse(options.body); } catch { body = options.body; }
  }
  CALLS.push({ url: target, method, body });
  if (method === 'GET' && target.includes('/admin/face-review/queue')) {
    STATE.queueFetches += 1;
    const item = ITEMS[STATE.batch];
    return makeResponse(200, { code: 20000, data: { list: [item], total: 1, page: 1, page_size: 20 } });
  }
  if (method === 'POST' && /\\/admin\\/face-review\\/[^/]+\\/open$/.test(target)) {
    const batchId = target.split('/admin/face-review/')[1].split('/')[0];
    STATE.openCalls.push({ batchId });
    return makeResponse(200, { code: 20000, data: sessionData(batchId) });
  }
  if (method === 'POST' && /\\/admin\\/face-review\\/[^/]+$/.test(target)) {
    const batchId = target.split('/admin/face-review/')[1];
    STATE.reviewCalls.push({ batchId, body });
    if (batchId === 'b2') {
      return makeResponse(409, {
        code: 40904,
        message: '证件材料已变化或审核会话已被其他窗口接管，请刷新后重试',
        data: { reasons: ['review_session_stale'] },
      });
    }
    STATE.batch = 'b2';
    return makeResponse(200, { code: 20000, data: { status: 'approved' } });
  }
  return makeResponse(200, { code: 20000, data: {} });
};

async function main() {
  const rootEl = document.createElement('div');
  document.body.appendChild(rootEl);
  const root = createRoot(rootEl);
  root.render(React.createElement(MemoryRouter, { initialEntries: ['/face-review'] },
    React.createElement(FaceReviewPage)));
  const queueReady = await waitFor(() => {
    const el = document.querySelector('[data-testid="queue-review-target"]');
    return !!el && (el.textContent || '').includes('身份证和学生证');
  }, 8000);
  const targetBoth = queueReady;
  const queueRowCount = document.querySelectorAll('.ant-table-tbody tr.ant-table-row').length;

  // Open b1 session dialog.
  const startBtn = document.querySelector('[data-testid="queue-start-review"]');
  clickEl(startBtn);
  const modalReady = await waitFor(() => !!activeModal() && !!byTestId(activeModal(), 'primary-accept'), 8000);
  let dialog = activeModal();
  const initialDisabled = !!dialog && button(dialog, 'review-confirm')?.disabled === true;
  const hasSecondRow = !!dialog && !!byTestId(dialog, 'second-doc-row');

  // Primary reject switches second row to retained/reject and shows reason form.
  clickEl(dialog && button(dialog, 'primary-reject'));
  await waitFor(() => !!byTestId(activeModal(), 'second-retain'), 4000);
  dialog = activeModal();
  const rejectFormVisible = !!dialog && !!byTestId(dialog, 'primary-reject-code') && !!byTestId(dialog, 'primary-reject-reason');
  const secondRetainText = (byTestId(dialog, 'second-retain')?.textContent || '').replace(/\\s+/g, '');
  const secondRejectText = (byTestId(dialog, 'second-reject')?.textContent || '').replace(/\\s+/g, '');
  const retainRejectSwitch = secondRetainText === '保留' && secondRejectText === '拒绝'
    && !!byTestId(dialog, 'second-retain') && !!byTestId(dialog, 'second-reject');
  const rejectDisabled = !!dialog && button(dialog, 'review-confirm')?.disabled === true;

  // Primary accept -> accept form; second accept -> still disabled until name confirm.
  clickEl(dialog && button(dialog, 'primary-accept'));
  await waitFor(() => !!byTestId(activeModal(), 'primary-accept-form'), 4000);
  dialog = activeModal();
  const acceptFormVisible = !!dialog && !!byTestId(dialog, 'name-consistent-checkbox')
    && !!byTestId(dialog, 'primary-accept-form');
  clickEl(dialog && button(dialog, 'second-accept'));
  await wait(100);
  dialog = activeModal();
  const disabledBeforeConfirm = !!dialog && button(dialog, 'review-confirm')?.disabled === true;
  const checkboxToggled = toggleCheckbox(dialog);
  const enabledAfterConfirm = await waitFor(() => {
    const d = activeModal();
    return !!d && button(d, 'review-confirm')?.disabled === false;
  }, 4000);

  // Cancel: zero review POST and modal closes.
  const callsBeforeCancel = STATE.reviewCalls.length;
  const cancelBtn = activeModal() && button(activeModal(), 'review-cancel');
  const cancelClicked = clickEl(cancelBtn);
  await wait(200);
  const modalClosedByCancel = await waitFor(() => !activeModal(), 4000);
  const cancelZeroSideEffect = modalClosedByCancel && STATE.reviewCalls.length === callsBeforeCancel;
  const afterCancelReviewCalls = STATE.reviewCalls.length;
  const afterCancelWrapStyle = (() => {
    const wrap = document.querySelector('.ant-modal-wrap');
    return wrap ? (wrap.className + '|' + (wrap.getAttribute('style') || '') + '|' + window.getComputedStyle(wrap).display) : 'none';
  })();

  // Re-open b1 and submit accept+accept with session token.
  await waitFor(() => !!document.querySelector('[data-testid="queue-start-review"]'), 4000);
  clickEl(document.querySelector('[data-testid="queue-start-review"]'));
  await waitFor(() => !!activeModal() && !!byTestId(activeModal(), 'primary-accept'), 8000);
  dialog = activeModal();
  clickEl(button(dialog, 'primary-accept'));
  await waitFor(() => !!byTestId(activeModal(), 'second-accept'), 4000);
  dialog = activeModal();
  clickEl(button(dialog, 'second-accept'));
  toggleCheckbox(activeModal());
  await waitFor(() => button(activeModal(), 'review-confirm')?.disabled === false, 4000);
  clickEl(button(activeModal(), 'review-confirm'));
  await waitFor(() => STATE.reviewCalls.length >= 1, 5000);
  const firstModalClosed = await waitFor(() => !activeModal(), 5000);
  const firstQueueFetches = STATE.queueFetches;
  const firstReview = STATE.reviewCalls[0] || { body: null };
  const resultMatrixPayload = !!firstReview.body
    && firstReview.body.session_token === 'tok-b1'
    && firstReview.body.primary && firstReview.body.primary.decision === 'accepted'
    && firstReview.body.second_doc && firstReview.body.second_doc.decision === 'accepted'
    && firstReview.body.name_matches_id_card === true;

  // b2 now in queue: stale token 409/40904 shows refresh message and closes/refreshes.
  const queueSwitched = await waitFor(() => {
    const el = document.querySelector('[data-testid="queue-review-target"]');
    return !!el && (el.textContent || '').trim() === '身份证';
  }, 6000);
  const queueFetchesBeforeStale = STATE.queueFetches;
  clickEl(document.querySelector('[data-testid="queue-start-review"]'));
  const secondModalReady = await waitFor(() => !!activeModal() && !!byTestId(activeModal(), 'primary-accept'), 8000);
  dialog = activeModal();
  const secondAcceptClicked = clickEl(button(dialog, 'primary-accept'));
  await waitFor(() => !!byTestId(activeModal(), 'name-consistent-checkbox'), 4000);
  const secondToggled = toggleCheckbox(activeModal());
  const secondConfirmEnabled = await waitFor(() => button(activeModal(), 'review-confirm')?.disabled === false, 4000);
  const secondConfirmClicked = clickEl(button(activeModal(), 'review-confirm'));
  const staleMessage = await waitFor(
    () => messageHas('证件材料已变化或审核会话已被其他窗口接管，请刷新后重试'),
    5000,
  );
  const staleClosed = await waitFor(() => !activeModal(), 5000);
  await wait(300);
  const staleRefreshed = STATE.queueFetches > queueFetchesBeforeStale;

  root.unmount();
  rootEl.remove();
  publish({
    queueReady: targetBoth,
    queueRowCount,
    modalReady,
    firstModalClosed,
    firstQueueFetches,
    queueSwitched,
    secondModalReady,
    secondAcceptClicked,
    secondToggled,
    secondConfirmEnabled,
    secondConfirmClicked,
    initialDisabled,
    checkboxToggled,
    hasSecondRow,
    rejectFormVisible,
    secondRetainText,
    secondRejectText,
    hasRetain: !!byTestId(dialog, 'second-retain'),
    retainRejectSwitch,
    rejectDisabled,
    acceptFormVisible,
    disabledBeforeConfirm,
    enabledAfterConfirm,
    cancelZeroSideEffect,
    modalClosedByCancel,
    cancelClicked,
    afterCancelReviewCalls,
    afterCancelWrapStyle,
    callsBeforeCancel,
    resultMatrixPayload,
    staleMessage,
    staleClosed,
    staleRefreshed,
    reviewCalls: STATE.reviewCalls,
    errors: ERRORS,
  });
}
main().catch((e) => publish({ fatal: String(e && e.stack ? e.stack : e), errors: ERRORS }));
`;

mkdirSync(OUT_DIR, { recursive: true });
writeFileSync(ENTRY, ENTRY_SRC);

await build({
  stdin: { contents: ENTRY_SRC, resolveDir: PC, loader: 'jsx' },
  bundle: true,
  outfile: BUNDLE,
  platform: 'browser',
  format: 'iife',
  jsx: 'automatic',
  loader: { '.css': 'text' },
  define: {
    'process.env.NODE_ENV': '"production"',
    'import.meta.env': JSON.stringify({ VITE_API_BASE_URL: '/api', MODE: 'production', DEV: false, PROD: true }),
  },
  logLevel: 'silent',
});

const scriptUrl = `file://${BUNDLE}`;
writeFileSync(HTML, `<!doctype html><html><head><base href="http://localhost/"></head><body><div id="root"></div><script src="${scriptUrl}"></script></body></html>`);

function chromiumEnv() {
  const env = { ...process.env };
  const localLibDir = '/tmp/opencode/chromium-libs/usr/lib/x86_64-linux-gnu';
  if (existsSync(localLibDir)) {
    env.LD_LIBRARY_PATH = env.LD_LIBRARY_PATH
      ? `${localLibDir}:${env.LD_LIBRARY_PATH}`
      : localLibDir;
  }
  return env;
}

let dump = '';
try {
  dump = execFileSync(
    CHROME,
    [
      '--headless=new', '--no-sandbox', '--disable-gpu', '--disable-dev-shm-usage',
      '--virtual-time-budget=150000', '--dump-dom', `file://${HTML}`,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, env: chromiumEnv(), stdio: ['ignore', 'pipe', 'pipe'] },
  );
} catch (error) {
  console.error('CHROMIUM_RUN_FAILED', error.message);
  process.exit(1);
}
const match = dump.match(/<pre id="result">([^<]*)<\/pre>/);
if (!match) {
  console.error('RESULT_MISSING');
  process.exit(1);
}
const result = JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'));

if (process.env.DEBUG_3876) console.error(JSON.stringify(result, null, 2));
const tokens = {
  R5_PC_DOM_TESTS_PASS: result.queueReady && result.queueRowCount === 1 && result.modalReady
    && result.initialDisabled && result.hasSecondRow && result.rejectFormVisible
    && result.retainRejectSwitch && result.rejectDisabled && result.acceptFormVisible
    && result.disabledBeforeConfirm && result.enabledAfterConfirm && result.cancelZeroSideEffect
    && result.resultMatrixPayload && result.staleMessage && result.staleClosed
    && result.staleRefreshed && result.errors.length === 0 ? 1 : 0,
  R5_QUEUE_AGGREGATED: result.queueRowCount === 1 ? 1 : 0,
  R5_TARGET_LABEL_BOTH: result.queueReady ? 1 : 0,
  R5_PRIMARY_ACCEPT_FORM: result.acceptFormVisible ? 1 : 0,
  R5_PRIMARY_REJECT_REASON: result.rejectFormVisible ? 1 : 0,
  R5_SECOND_SWITCH_RETAIN_REJECT: result.retainRejectSwitch ? 1 : 0,
  R5_CONFIRM_DISABLED_RULES: result.initialDisabled && result.rejectDisabled && result.disabledBeforeConfirm && result.enabledAfterConfirm ? 1 : 0,
  R5_CANCEL_ZERO_SIDE_EFFECT: result.cancelZeroSideEffect ? 1 : 0,
  R5_RESULT_MATRIX_OK: result.resultMatrixPayload ? 1 : 0,
  R5_STALE_TOKEN_UI_409: result.staleMessage && result.staleClosed && result.staleRefreshed ? 1 : 0,
};
for (const [k, v] of Object.entries(tokens)) console.log(`${k}=${v}`);
console.log(`R5_ERRORS=${result.errors.length}`);
if (result.errors.length) console.error(result.errors.join('\n'));
rmSync(OUT_DIR, { recursive: true, force: true });
process.exit(tokens.R5_PC_DOM_TESTS_PASS === 1 ? 0 : 1);
