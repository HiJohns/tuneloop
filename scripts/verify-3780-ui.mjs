#!/usr/bin/env node
// #3780 — PC rich text editor cursor insertion / upload overlay real DOM evidence.
// Usage: node scripts/verify-3780-ui.mjs
// Emits UI3780_* tokens; exit 0 only when all assertions pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3780');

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
    status: status,
    headers: { get: () => null },
    json: async () => body,
    text: async () => JSON.stringify(body),
    clone() { return makeResponse(status, body); },
  };
}
async function installFetch(handler) {
  window.fetch = async (url, options) => {
    const method = ((options && options.method) || 'GET').toUpperCase();
    const target = String(url);
    let parsedBody = null;
    if (options && typeof options.body === 'string') {
      try { parsedBody = JSON.parse(options.body); } catch { parsedBody = options.body; }
    }
    CALLS.push({ url: target, method: method, body: parsedBody });
    const result = await handler(target, method, parsedBody);
    return makeResponse(result[0], result[1]);
  };
}
function setTestStorage() {
  const payload = { exp: Math.floor(Date.now() / 1000) + 3600 };
  const token = 'x.' + encode64(JSON.stringify(payload)).replace(/=+$/, '') + '.y';
  localStorage.setItem('token', token);
  localStorage.setItem('token_expiry', String(Date.now() + 3600 * 1000));
  localStorage.setItem('permission_mapping', '{}');
  localStorage.setItem('user_info', '{}');
  localStorage.setItem('user_sys_perm', '0');
  localStorage.setItem('user_cus_perm', '0');
}
let CAPTURED_INPUTS = [];
const origCreateElement = document.createElement.bind(document);
document.createElement = function (tag, ...rest) {
  const el = origCreateElement(tag, ...rest);
  if (String(tag).toLowerCase() === 'input') CAPTURED_INPUTS.push(el);
  return el;
};
function buttonIn(scope, text) {
  return Array.from(scope.querySelectorAll('button'))
    .find((b) => (b.textContent || '').includes(text)) || null;
}
function imageIsAtStart(html) {
  const pos = html.indexOf('<img');
  if (pos < 0) return false;
  const before = html.slice(0, pos).replace(/<[^>]*>/g, '').trim();
  return before === '';
}
`;

const HANDBOOK_BODY = `
async function main() {
  setTestStorage();
  let savedValue = '';
  let uploadCount = 0;
  await installFetch(async (url, method, body) => {
    if (url.includes('/api/public/settings/')) {
      return [200, { code: 20000, data: { value: savedValue || '<p>前半段后半段</p>' } }];
    }
    if (url.includes('/api/upload')) {
      uploadCount += 1;
      await wait(400);
      return [200, { code: 20000, data: { url: '/uploads/3780-cursor.png' } }];
    }
    if (url.includes('/api/admin/content/') && method === 'PUT') {
      savedValue = body && typeof body.value === 'string' ? body.value : '';
      await wait(120);
      return [200, { code: 20000, data: {} }];
    }
    return [200, { code: 20000, data: {} }];
  });

  const activeEl = document.getElementById('root');
  const root = createRoot(activeEl);
  root.render(React.createElement(MembershipHandbookPage));

  const loaded = await waitFor(() => {
    const ed = activeEl.querySelector('.ql-editor');
    return !!ed && (ed.textContent || '').includes('前半段后半段');
  });

  // Place the caret in the middle of the paragraph (after 前半段).
  const editor = activeEl.querySelector('.ql-editor');
  editor.focus();
  const p = editor.querySelector('p');
  const range = document.createRange();
  range.setStart(p.firstChild, 3);
  range.collapse(true);
  const sel = window.getSelection();
  sel.removeAllRanges();
  sel.addRange(range);
  await wait(40);

  const btn = activeEl.querySelector('.ql-image');
  const beforeInputs = CAPTURED_INPUTS.length;
  btn.click();
  await wait(30);
  const input = CAPTURED_INPUTS[CAPTURED_INPUTS.length - 1];
  const inputCreated = CAPTURED_INPUTS.length > beforeInputs && !!input;
  const dt = new DataTransfer();
  dt.items.add(new File([new Uint8Array([137, 80, 78, 71])], '3780-cursor.png', { type: 'image/png' }));
  input.files = dt.files;
  input.dispatchEvent(new Event('change'));

  const overlayVisible = await waitFor(() => {
    const overlay = activeEl.querySelector('[data-testid="rich-text-upload-overlay"]');
    return !!overlay && (overlay.textContent || '').includes('上传中');
  }, 1500);

  // Duplicate click during upload must not issue a second upload request.
  const inputsBeforeDup = CAPTURED_INPUTS.length;
  btn.click();
  await wait(60);
  const duplicateBlocked = inputCreated && CAPTURED_INPUTS.length === inputsBeforeDup && uploadCount === 1;

  await waitFor(() => !!activeEl.querySelector('.ql-editor img[src="/uploads/3780-cursor.png"]'), 5000);
  await waitFor(() => !activeEl.querySelector('[data-testid="rich-text-upload-overlay"]'), 2000);
  const overlayGone = !activeEl.querySelector('[data-testid="rich-text-upload-overlay"]');

  const edAfter = activeEl.querySelector('.ql-editor');
  const html = edAfter ? edAfter.innerHTML : '';
  const imgPos = html.indexOf('<img');
  const middleInsert = imgPos >= 0
    && html.slice(0, imgPos).includes('前半段')
    && html.slice(imgPos).includes('后半段');
  const notAtStart = middleInsert && !imageIsAtStart(html);

  const saveBtn = buttonIn(activeEl, '保存');
  if (saveBtn) saveBtn.click();
  await waitFor(() => savedValue.includes('/uploads/3780-cursor.png'), 5000);
  await wait(160);
  const putCall = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/api/admin/content/membership_handbook')).pop();
  const savedHtml = putCall && putCall.body ? String(putCall.body.value || '') : '';
  const savedImgPos = savedHtml.indexOf('<img');
  const saveHasCursor = savedImgPos >= 0
    && savedHtml.slice(0, savedImgPos).includes('前半段')
    && savedHtml.slice(savedImgPos).includes('后半段');

  // Negative judge: an image inserted at the very beginning of the HTML is detected.
  const negativeAtStartDetected = imageIsAtStart('<p><img src="/uploads/x.png"></p><p>前半段后半段</p>')
    && !imageIsAtStart(savedHtml);

  root.unmount();
  publish({
    loaded,
    middleInsert,
    notAtStart,
    overlayVisible,
    duplicateBlocked,
    overlayGone,
    saveHasCursor,
    negativeAtStartDetected,
    errors: ERRORS,
    html,
    savedHtml,
    uploadCount,
  });
}
main();
`;

function entrySource(imports, body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    ...imports,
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
    loader: { '.css': 'text' },
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({ VITE_API_BASE_URL: '/api', MODE: 'production', DEV: false, PROD: true }),
    },
    logLevel: 'silent',
  });
}

function writePage(name, bundleFile) {
  const scriptUrl = `file://${resolve(OUT_DIR, bundleFile)}`;
  const html = [
    '<!doctype html><html><head><base href="http://localhost/"></head><body><div id="root"></div>',
    `<script src="${scriptUrl}"></script>`,
    '</body></html>',
  ].join('');
  const file = resolve(OUT_DIR, `${name}.html`);
  writeFileSync(file, html);
  return file;
}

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

function runChromium(pageFile) {
  const dump = execFileSync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      '--virtual-time-budget=30000',
      '--dump-dom',
      `file://${pageFile}`,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, env: chromiumEnv() },
  );
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/);
  if (!match) {
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 600).replace(/\s+/g, ' ')}`);
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'));
}

function emit(map) {
  for (const [key, value] of Object.entries(map)) {
    console.log(`${key}=${value}`);
  }
}

async function main() {
  rmSync(OUT_DIR, { recursive: true, force: true });
  mkdirSync(OUT_DIR, { recursive: true });
  const outBundle = resolve(OUT_DIR, 'handbook.js');
  await bundle(entrySource([
    "import MembershipHandbookPage from './src/pages/System/MembershipHandbookPage.jsx';",
  ], HANDBOOK_BODY), outBundle);
  const r = runChromium(writePage('handbook', 'handbook.js'));
  const noJsErrors = (r.errors || []).length === 0 ? 1 : 0;
  emit({
    UI3780_HANDBOOK_LOAD: r.loaded ? 1 : 0,
    UI3780_CURSOR_MIDDLE_INSERT: r.middleInsert ? 1 : 0,
    UI3780_NOT_INSERTED_AT_START: r.notAtStart ? 1 : 0,
    UI3780_UPLOAD_OVERLAY_VISIBLE: r.overlayVisible ? 1 : 0,
    UI3780_DUPLICATE_CLICK_BLOCKED: r.duplicateBlocked ? 1 : 0,
    UI3780_OVERLAY_GONE_AFTER_UPLOAD: r.overlayGone ? 1 : 0,
    UI3780_SAVE_PUT_HAS_CURSOR_IMAGE: r.saveHasCursor ? 1 : 0,
    UI3780_NO_JS_ERRORS: noJsErrors,
    UI3780_NEGATIVE_AT_START_DETECTED: r.negativeAtStartDetected ? 1 : 0,
  });
  console.error(JSON.stringify(r, null, 2));
  const ok = r.loaded && r.middleInsert && r.notAtStart && r.overlayVisible
    && r.duplicateBlocked && r.overlayGone && r.saveHasCursor
    && r.negativeAtStartDetected && noJsErrors;
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(2);
});
