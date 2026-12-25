#!/usr/bin/env node
// #3733 — PC rich text editor shared component real DOM evidence.
// Usage: node scripts/verify-3733-ui.mjs handbook|content
// Emits UI3733_* tokens; exit 0 only when all assertions pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3733');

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
async function clickImage(scope, name) {
  const btn = scope.querySelector('.ql-image');
  if (!btn) return false;
  const before = CAPTURED_INPUTS.length;
  btn.click();
  await wait(30);
  if (CAPTURED_INPUTS.length <= before) return false;
  const input = CAPTURED_INPUTS[CAPTURED_INPUTS.length - 1];
  const dt = new DataTransfer();
  dt.items.add(new File([new Uint8Array([137, 80, 78, 71])], name, { type: 'image/png' }));
  input.files = dt.files;
  input.dispatchEvent(new Event('change'));
  return true;
}
function messageHas(text) {
  return Array.from(document.querySelectorAll('.ant-message *'))
    .some((el) => (el.textContent || '').includes(text));
}
function buttonIn(scope, text) {
  return Array.from(scope.querySelectorAll('button'))
    .find((b) => (b.textContent || '').includes(text)) || null;
}
`;

const HANDBOOK_BODY = `
async function main() {
  setTestStorage();
  let savedValue = '';
  let uploadFail = false;
  await installFetch(async (url, method, body) => {
    if (url.includes('/api/public/settings/')) {
      return [200, { code: 20000, data: { value: savedValue || '<p>初始内容</p>' } }];
    }
    if (url.includes('/api/upload')) {
      if (uploadFail) return [200, { code: 50000, message: '图片上传失败' }];
      return [200, { code: 20000, data: { url: '/uploads/3733-hb.png' } }];
    }
    if (url.includes('/api/admin/content/') && method === 'PUT') {
      savedValue = body && typeof body.value === 'string' ? body.value : '';
      await wait(150);
      return [200, { code: 20000, data: {} }];
    }
    return [200, { code: 20000, data: {} }];
  });

  let activeEl = document.getElementById('root');
  let root = createRoot(activeEl);
  root.render(React.createElement(MembershipHandbookPage));

  const loaded = await waitFor(() => {
    const ed = activeEl.querySelector('.ql-editor');
    return !!ed && (ed.textContent || '').includes('初始内容');
  });

  const inserted = await clickImage(activeEl, 'hb.png');
  const imageInserted = inserted && await waitFor(() =>
    !!activeEl.querySelector('.ql-editor img[src="/uploads/3733-hb.png"]'));

  const saveBtn = buttonIn(activeEl, '保存');
  if (saveBtn) saveBtn.click();
  await wait(30);
  const duringSaving = !!activeEl.querySelector('.ql-editor')
    && !!activeEl.querySelector('.ql-editor img[src="/uploads/3733-hb.png"]');
  await waitFor(() => savedValue.includes('/uploads/3733-hb.png'), 5000);
  await wait(100);
  const putCall = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/api/admin/content/membership_handbook')).pop();
  const savePutHasImage = !!putCall && !!putCall.body
    && String(putCall.body.value || '').includes('<img src="/uploads/3733-hb.png"');
  const afterSaving = !!activeEl.querySelector('.ql-editor')
    && !!activeEl.querySelector('.ql-editor img[src="/uploads/3733-hb.png"]');
  const savingNoBlank = duringSaving && afterSaving;

  root.unmount();
  const remountEl = document.createElement('div');
  document.body.appendChild(remountEl);
  activeEl = remountEl;
  root = createRoot(remountEl);
  root.render(React.createElement(MembershipHandbookPage));
  const reloadRendered = await waitFor(() =>
    !!activeEl.querySelector('.ql-editor img[src="/uploads/3733-hb.png"]'));

  uploadFail = true;
  const imgBefore = activeEl.querySelectorAll('.ql-editor img').length;
  await clickImage(activeEl, 'fail.png');
  const toast = await waitFor(() => messageHas('图片上传失败'), 5000);
  await wait(100);
  const imgAfter = activeEl.querySelectorAll('.ql-editor img').length;
  const uploadFailToast = toast && imgAfter === imgBefore;

  const result = {
    loaded,
    imageInserted,
    savePutHasImage,
    reloadRendered,
    uploadFailToast,
    savingNoBlank,
    errors: ERRORS,
    savedValue,
    putCall,
  };
  publish(result);
}
main();
`;

const CONTENT_BODY = `
async function main() {
  setTestStorage();
  let uploadFail = false;
  let uploadCount = 0;
  const initial = {
    contact_us: '<p>联系我们初始</p>',
    cooperation: '<p>商务合作初始</p>',
  };
  await installFetch(async (url, method, body) => {
    if (url.includes('/api/public/settings/')) {
      const key = url.split('/').pop().split('?')[0];
      return [200, { code: 20000, data: { value: initial[key] || '' } }];
    }
    if (url.includes('/api/upload')) {
      uploadCount += 1;
      if (uploadFail) return [200, { code: 50000, message: '图片上传失败' }];
      if (uploadCount === 1) return [200, { code: 20000, data: { url: '/uploads/3733-a.png' } }];
      return [200, { code: 20000, data: { url: '/uploads/3733-b.png' } }];
    }
    if (url.includes('/api/admin/content/') && method === 'PUT') {
      await wait(120);
      return [200, { code: 20000, data: {} }];
    }
    return [200, { code: 20000, data: {} }];
  });

  const activeEl = document.getElementById('root');
  const root = createRoot(activeEl);
  root.render(React.createElement(ContentEdit));
  const activePane = () => document.querySelector('.ant-tabs-tabpane-active');

  const loadedA = await waitFor(() => {
    const pane = activePane();
    const ed = pane && pane.querySelector('.ql-editor');
    return !!ed && (ed.textContent || '').includes('联系我们初始');
  });
  const paneA = activePane();
  const insertedA = await clickImage(paneA, 'a.png');
  const tabAImage = loadedA && insertedA
    && await waitFor(() => !!paneA.querySelector('.ql-editor img[src="/uploads/3733-a.png"]'), 5000);

  const tabBLabel = Array.from(document.querySelectorAll('.ant-tabs-tab'))
    .find((el) => (el.textContent || '').includes('商务合作'));
  if (tabBLabel) tabBLabel.click();
  const loadedB = await waitFor(() => {
    const pane = activePane();
    const ed = pane && pane.querySelector('.ql-editor');
    return pane !== paneA && !!ed && (ed.textContent || '').includes('商务合作初始');
  });
  const paneB = activePane();
  const tabBCleanBeforeInsert = loadedB
    && !paneB.querySelector('.ql-editor img[src="/uploads/3733-a.png"]');

  const insertedB = await clickImage(paneB, 'b.png');
  const tabBImage = insertedB
    && await waitFor(() => !!paneB.querySelector('.ql-editor img[src="/uploads/3733-b.png"]'), 5000);
  const tabAIsolated = !!paneA.querySelector('.ql-editor img[src="/uploads/3733-a.png"]')
    && !paneA.querySelector('.ql-editor img[src="/uploads/3733-b.png"]');

  const saveB = buttonIn(paneB, '保存');
  if (saveB) saveB.click();
  await wait(30);
  const duringSavingB = !!paneB.querySelector('.ql-editor')
    && !!paneB.querySelector('.ql-editor img[src="/uploads/3733-b.png"]');
  await waitFor(() => CALLS.some((c) => c.method === 'PUT' && c.url.includes('/api/admin/content/cooperation')), 5000);
  await wait(180);
  const putB = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/api/admin/content/cooperation')).pop();
  const saveBPutKey = !!putB && !!putB.body
    && String(putB.body.value || '').includes('/uploads/3733-b.png')
    && !String(putB.body.value || '').includes('/uploads/3733-a.png');
  const afterSavingB = !!paneB.querySelector('.ql-editor')
    && !!paneB.querySelector('.ql-editor img[src="/uploads/3733-b.png"]');

  const tabALabel = Array.from(document.querySelectorAll('.ant-tabs-tab'))
    .find((el) => (el.textContent || '').includes('联系我们'));
  if (tabALabel) tabALabel.click();
  await waitFor(() => activePane() === paneA, 3000);
  const saveA = buttonIn(paneA, '保存');
  if (saveA) saveA.click();
  await wait(30);
  const duringSavingA = !!paneA.querySelector('.ql-editor')
    && !!paneA.querySelector('.ql-editor img[src="/uploads/3733-a.png"]');
  await waitFor(() => CALLS.some((c) => c.method === 'PUT' && c.url.includes('/api/admin/content/contact_us')), 5000);
  await wait(180);
  const putA = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/api/admin/content/contact_us')).pop();
  const saveAPutKey = !!putA && !!putA.body
    && String(putA.body.value || '').includes('/uploads/3733-a.png')
    && !String(putA.body.value || '').includes('/uploads/3733-b.png');
  const afterSavingA = !!paneA.querySelector('.ql-editor')
    && !!paneA.querySelector('.ql-editor img[src="/uploads/3733-a.png"]');
  const saveNoBlank = duringSavingA && duringSavingB && afterSavingA && afterSavingB;

  uploadFail = true;
  const imgBefore = activePane().querySelectorAll('.ql-editor img').length;
  await clickImage(activePane(), 'fail.png');
  const toast = await waitFor(() => messageHas('图片上传失败'), 5000);
  await wait(100);
  const imgAfter = activePane().querySelectorAll('.ql-editor img').length;
  const uploadFailToast = toast && imgAfter === imgBefore;

  const result = {
    tabAImage,
    tabBCleanBeforeInsert,
    tabBImage,
    tabAIsolated,
    saveAPutKey,
    saveBPutKey,
    uploadFailToast,
    saveNoBlank,
    errors: ERRORS,
    putA,
    putB,
  };
  publish(result);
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
  // Serve the page with an http base URI so Quill's URL sanitizer accepts
  // relative upload URLs (/uploads/...) exactly as it does in production.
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

async function runHandbook() {
  const outBundle = resolve(OUT_DIR, 'handbook.js');
  await bundle(entrySource([
    "import MembershipHandbookPage from './src/pages/System/MembershipHandbookPage.jsx';",
  ], HANDBOOK_BODY), outBundle);
  const r = runChromium(writePage('handbook', 'handbook.js'));
  const noJsErrors = (r.errors || []).length === 0 ? 1 : 0;
  emit({
    UI3733_HANDBOOK_LOAD_RENDER: r.loaded ? 1 : 0,
    UI3733_HANDBOOK_IMAGE_INSERTED: r.imageInserted ? 1 : 0,
    UI3733_HANDBOOK_SAVE_PUT_HAS_IMAGE: r.savePutHasImage ? 1 : 0,
    UI3733_HANDBOOK_RELOAD_RENDER_IMAGE: r.reloadRendered ? 1 : 0,
    UI3733_HANDBOOK_UPLOAD_FAIL_TOAST: r.uploadFailToast ? 1 : 0,
    UI3733_HANDBOOK_SAVING_NO_BLANK: r.savingNoBlank ? 1 : 0,
    UI3733_NO_JS_ERRORS: noJsErrors,
  });
  console.error(JSON.stringify(r, null, 2));
  const ok = r.loaded && r.imageInserted && r.savePutHasImage && r.reloadRendered
    && r.uploadFailToast && r.savingNoBlank && noJsErrors;
  process.exit(ok ? 0 : 1);
}

async function runContent() {
  const outBundle = resolve(OUT_DIR, 'content.js');
  await bundle(entrySource([
    "import ContentEdit from './src/pages/admin/ContentEdit.jsx';",
  ], CONTENT_BODY), outBundle);
  const r = runChromium(writePage('content', 'content.js'));
  const noJsErrors = (r.errors || []).length === 0 ? 1 : 0;
  emit({
    UI3733_CONTENT_TAB_A_IMAGE: r.tabAImage ? 1 : 0,
    UI3733_CONTENT_TAB_B_CLEAN_BEFORE_INSERT: r.tabBCleanBeforeInsert ? 1 : 0,
    UI3733_CONTENT_TAB_B_IMAGE: r.tabBImage ? 1 : 0,
    UI3733_CONTENT_TAB_A_ISOLATED: r.tabAIsolated ? 1 : 0,
    UI3733_CONTENT_SAVE_A_PUT_KEY: r.saveAPutKey ? 1 : 0,
    UI3733_CONTENT_SAVE_B_PUT_KEY: r.saveBPutKey ? 1 : 0,
    UI3733_CONTENT_UPLOAD_FAIL_TOAST: r.uploadFailToast ? 1 : 0,
    UI3733_CONTENT_SAVE_NO_BLANK: r.saveNoBlank ? 1 : 0,
    UI3733_CONTENT_NO_JS_ERRORS: noJsErrors,
  });
  console.error(JSON.stringify(r, null, 2));
  const ok = r.tabAImage && r.tabBCleanBeforeInsert && r.tabBImage && r.tabAIsolated
    && r.saveAPutKey && r.saveBPutKey && r.uploadFailToast && r.saveNoBlank && noJsErrors;
  process.exit(ok ? 0 : 1);
}

async function main() {
  const scenario = process.argv[2];
  if (!['handbook', 'content'].includes(scenario)) {
    console.error('usage: node scripts/verify-3733-ui.mjs handbook|content');
    process.exit(2);
  }
  rmSync(OUT_DIR, { recursive: true, force: true });
  mkdirSync(OUT_DIR, { recursive: true });
  if (scenario === 'handbook') await runHandbook();
  else await runContent();
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(2);
});
