#!/usr/bin/env node
// #3818 — PC rich text editor upload overlay coverage / input blocking real DOM evidence.
// Usage: node scripts/verify-3818-ui.mjs
// Emits UI3818_* tokens; exit 0 only when all assertions pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3818');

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
function makeRect(input) {
  const left = input.left;
  const top = input.top;
  return {
    left: left,
    top: top,
    right: input.right != null ? input.right : left + input.width,
    bottom: input.bottom != null ? input.bottom : top + input.height,
    width: input.right != null ? input.right - left : input.width,
    height: input.bottom != null ? input.bottom - top : input.height,
  };
}
function unionRect(rects) {
  const left = Math.min(...rects.map((r) => r.left));
  const top = Math.min(...rects.map((r) => r.top));
  const right = Math.max(...rects.map((r) => r.right));
  const bottom = Math.max(...rects.map((r) => r.bottom));
  return makeRect({ left, top, right, bottom });
}
function covers(outer, inner, eps = 1) {
  return outer.left <= inner.left + eps
    && outer.top <= inner.top + eps
    && outer.right >= inner.right - eps
    && outer.bottom >= inner.bottom - eps;
}
function overlayNode(root) {
  return root.querySelector('[data-testid="rich-text-upload-overlay"]');
}
function overlayReady(root) {
  const o = overlayNode(root);
  return !!o && (o.textContent || '').includes('上传中') && o.style.width !== '' && o.style.height !== '';
}
function dispatchFile(input, name) {
  const dt = new DataTransfer();
  dt.items.add(new File([new Uint8Array([137, 80, 78, 71])], name, { type: 'image/png' }));
  input.files = dt.files;
  input.dispatchEvent(new Event('change'));
}
`;

const HANDBOOK_BODY = `
async function main() {
  setTestStorage();
  const filler = Array.from({ length: 22 }, (_, i) => '<p>填充行 ' + (i + 1) + '</p>').join('');
  const initialHtml = '<p>前半段后半段</p>' + filler + '<p>最后一行</p>';
  let savedValue = '';
  let uploadCount = 0;
  const uploadRequests = [];
  await installFetch(async (url, method) => {
    if (url.includes('/api/public/settings/')) {
      return [200, { code: 20000, data: { value: savedValue || initialHtml } }];
    }
    if (url.includes('/api/upload')) {
      uploadCount += 1;
      uploadRequests.push(uploadCount);
      if (uploadCount === 1) {
        await wait(500);
        return [200, { code: 20000, data: { url: '/uploads/3818.png' } }];
      }
      await wait(300);
      return [200, { code: 50000, message: '上传失败' }];
    }
    if (url.includes('/api/admin/content/') && method === 'PUT') {
      savedValue = '';
      await wait(80);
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
  }, 6000);

  const editor = activeEl.querySelector('.ql-editor');

  // Place the caret in the middle of the first paragraph (after 前半段).
  const firstP = editor.querySelector('p');
  editor.focus();
  const range = document.createRange();
  range.setStart(firstP.firstChild, 3);
  range.collapse(true);
  const sel = window.getSelection();
  sel.removeAllRanges();
  sel.addRange(range);
  await wait(30);

  const btn = activeEl.querySelector('.ql-image');
  const beforeInputs = CAPTURED_INPUTS.length;
  btn.click();
  await wait(20);
  const input = CAPTURED_INPUTS[CAPTURED_INPUTS.length - 1];
  const inputCreated = CAPTURED_INPUTS.length > beforeInputs && !!input;
  dispatchFile(input, '3818.png');

  const successOverlayVisible = await waitFor(() => overlayReady(activeEl), 1500);
  const newEditor = activeEl.querySelector('.ql-editor');
  // Quill restores the caret scroll when the toolbar click blurs the editor;
  // scroll to the last line during upload so the bottom row is in view for
  // the geometry/pointer assertions.
  newEditor.scrollTop = newEditor.scrollHeight;
  await wait(30);
  const overlay = overlayNode(activeEl);
  const newWrapper = activeEl.querySelector('.rich-text-editor');
  const newToolbar = activeEl.querySelector('.ql-toolbar');
  const newLastP = Array.from(newEditor.querySelectorAll('p')).find((p) => (p.textContent || '').includes('最后一行')) || newEditor.querySelector('p:last-child');

  const wrapperRect = makeRect(newWrapper.getBoundingClientRect());
  const editorRect = makeRect(newEditor.getBoundingClientRect());
  const toolbarRect = makeRect(newToolbar.getBoundingClientRect());
  const overlayRect = makeRect(overlay.getBoundingClientRect());
  const lastRect = makeRect(newLastP.getBoundingClientRect());
  const union = unionRect([wrapperRect, toolbarRect, editorRect]);

  const noWrapperOverflow = wrapperRect.bottom >= editorRect.bottom - 1
    && wrapperRect.top <= toolbarRect.top + 1
    && wrapperRect.bottom >= toolbarRect.bottom - 1;
  const overlayCoversFull = covers(overlayRect, union);
  const overlayCoversLastLine = covers(overlayRect, lastRect);

  const hitX = (lastRect.left + lastRect.right) / 2;
  const hitY = (lastRect.top + lastRect.bottom) / 2;
  const hit = document.elementFromPoint(hitX, hitY);
  const mouseBlocked = !!hit && (hit === overlay || overlay.contains(hit));

  const editableDuringUpload = newEditor.getAttribute('contenteditable');
  const textBefore = newEditor.textContent;
  const htmlBefore = newEditor.innerHTML;
  newEditor.focus();
  const keyEvt = new KeyboardEvent('keydown', { key: 'x', code: 'KeyX', bubbles: true, cancelable: true });
  newLastP.dispatchEvent(keyEvt);
  const keyPrevented = keyEvt.defaultPrevented;
  let execThrew = false;
  try {
    document.execCommand('insertText', false, 'HACK');
  } catch {
    execThrew = true;
  }
  await wait(20);
  const textAfter = newEditor.textContent;
  const htmlAfter = newEditor.innerHTML;
  const keyboardBlocked = editableDuringUpload === 'false'
    && keyPrevented
    && !execThrew
    && textAfter === textBefore
    && htmlAfter === htmlBefore
    && !textAfter.includes('HACK');

  // Duplicate click during upload must not create a second file input or upload.
  const inputsBeforeDup = CAPTURED_INPUTS.length;
  btn.click();
  await wait(30);
  const duplicateBlocked = inputCreated
    && CAPTURED_INPUTS.length === inputsBeforeDup
    && uploadCount === 1;

  const successDone = await waitFor(() => {
    const overlayNow = overlayNode(activeEl);
    const edNow = activeEl.querySelector('.ql-editor');
    const img = edNow && edNow.querySelector('img[src="/uploads/3818.png"]');
    return !overlayNow && !!img && edNow.getAttribute('contenteditable') !== 'false';
  }, 5000);
  const overlayGoneAfterSuccess = !overlayNode(activeEl);
  const successContainer = activeEl.querySelector('.ql-container');
  const edAfter = activeEl.querySelector('.ql-editor');
  const restoredAfterSuccess = successDone
    && edAfter.getAttribute('contenteditable') !== 'false'
    && !(successContainer && successContainer.classList.contains('ql-disabled'));
  const html = edAfter ? edAfter.innerHTML : '';
  const imgPos = html.indexOf('/uploads/3818.png');
  const cursorInserted = imgPos >= 0
    && html.slice(0, imgPos).includes('前半段')
    && html.slice(imgPos).includes('后半段');

  // Second round: upload failure path must also clear overlay and restore editing.
  btn.click();
  await wait(20);
  const failInput = CAPTURED_INPUTS[CAPTURED_INPUTS.length - 1];
  dispatchFile(failInput, '3818-fail.png');
  const failOverlayVisible = await waitFor(() => overlayReady(activeEl), 1500);
  const failOverlay = overlayNode(activeEl);
  const failEditor = activeEl.querySelector('.ql-editor');
  const failEditorRect = makeRect(failEditor.getBoundingClientRect());
  const failOverlayRect = failOverlay ? makeRect(failOverlay.getBoundingClientRect()) : null;
  const failDisabled = failEditor.getAttribute('contenteditable') === 'false';
  const failCovered = !!failOverlayRect && covers(failOverlayRect, failEditorRect);
  const failDone = await waitFor(() => {
    const overlayNow = overlayNode(activeEl);
    const edNow = activeEl.querySelector('.ql-editor');
    const container = activeEl.querySelector('.ql-container');
    return !overlayNow
      && edNow.getAttribute('contenteditable') !== 'false'
      && !(container && container.classList.contains('ql-disabled'));
  }, 5000);
  const failEdAfter = activeEl.querySelector('.ql-editor');
  const imgCountAfterFailure = failEdAfter ? failEdAfter.querySelectorAll('img').length : -1;
  const restoredAfterFailure = failOverlayVisible
    && failDisabled
    && failCovered
    && failDone
    && imgCountAfterFailure === 1
    && !(failEdAfter ? failEdAfter.innerHTML : '').includes('3818-fail.png');

  // Negative: legacy inset:0 on the fixed-height wrapper (height=420) misses editor bottom.
  const legacyOverlay = makeRect({
    left: wrapperRect.left,
    top: wrapperRect.top,
    right: wrapperRect.right,
    bottom: wrapperRect.top + 420,
  });
  const legacyGapDetected = legacyOverlay.bottom < editorRect.bottom
    && !covers(legacyOverlay, editorRect)
    && covers(overlayRect, editorRect);

  const result = {
    loaded: loaded && inputCreated,
    successOverlayVisible,
    noWrapperOverflow,
    overlayCoversFull,
    overlayCoversLastLine,
    mouseBlocked,
    keyboardBlocked,
    editableDuringUpload,
    keyPrevented,
    duplicateBlocked,
    overlayGoneAfterSuccess,
    restoredAfterSuccess,
    cursorInserted,
    restoredAfterFailure,
    failOverlayVisible,
    failDisabled,
    failCovered,
    legacyGapDetected,
    uploadCount,
    uploadRequests,
    errors: ERRORS,
    geometry: {
      wrapper: wrapperRect,
      toolbar: toolbarRect,
      editor: editorRect,
      overlay: overlayRect,
      last: lastRect,
      union: union,
      legacyOverlay: legacyOverlay,
      hitTag: hit ? String(hit.tagName || '') : null,
      hitInsideOverlay: mouseBlocked,
      scrollTopDuring: newEditor.scrollTop,
      scrollHeightDuring: newEditor.scrollHeight,
      clientHeightDuring: newEditor.clientHeight,
    },
  };
  root.unmount();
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
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({ VITE_API_BASE_URL: '/api', MODE: 'production', DEV: false, PROD: true }),
    },
    logLevel: 'silent',
  });
}

function writePage(name, bundleFile) {
  const scriptUrl = `file://${resolve(OUT_DIR, bundleFile)}`;
  const cssFile = resolve(OUT_DIR, `${name}.css`);
  const cssLink = existsSync(cssFile) ? `<link rel="stylesheet" href="file://${cssFile}">` : '';
  const html = [
    `<!doctype html><html><head><base href="http://localhost/">${cssLink}</head><body><div id="root"></div>`,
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
      '--window-size=1280,1000',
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
    "import './src/index.css';",
    "import MembershipHandbookPage from './src/pages/System/MembershipHandbookPage.jsx';",
  ], HANDBOOK_BODY), outBundle);
  const r = runChromium(writePage('handbook', 'handbook.js'));
  const noJsErrors = (r.errors || []).length === 0 ? 1 : 0;
  const successOverlayGone = r.overlayGoneAfterSuccess ? 1 : 0;
  emit({
    UI3818_NO_WRAPPER_OVERFLOW: r.noWrapperOverflow ? 1 : 0,
    UI3818_OVERLAY_COVERS_FULL_EDITOR: r.overlayCoversFull ? 1 : 0,
    UI3818_OVERLAY_COVERS_LAST_LINE: r.overlayCoversLastLine ? 1 : 0,
    UI3818_MOUSE_BLOCKED_LAST_LINE: r.mouseBlocked ? 1 : 0,
    UI3818_KEYBOARD_BLOCKED_DURING_UPLOAD: r.keyboardBlocked ? 1 : 0,
    UI3818_DUPLICATE_CLICK_BLOCKED: r.duplicateBlocked ? 1 : 0,
    UI3818_OVERLAY_GONE_AFTER_UPLOAD: successOverlayGone,
    UI3818_EDITOR_RESTORED_AFTER_SUCCESS: r.restoredAfterSuccess ? 1 : 0,
    UI3818_CURSOR_INSERT_PRESERVED: r.cursorInserted ? 1 : 0,
    UI3818_EDITOR_RESTORED_AFTER_FAILURE: r.restoredAfterFailure ? 1 : 0,
    UI3818_NO_JS_ERRORS: noJsErrors,
    UI3818_NEGATIVE_OLD_INSET_GAP_DETECTED: r.legacyGapDetected ? 1 : 0,
  });
  console.error(JSON.stringify(r, null, 2));
  const ok = r.loaded && r.successOverlayVisible && r.noWrapperOverflow
    && r.overlayCoversFull && r.overlayCoversLastLine && r.mouseBlocked
    && r.keyboardBlocked && r.duplicateBlocked && r.overlayGoneAfterSuccess
    && r.restoredAfterSuccess && r.cursorInserted && r.restoredAfterFailure
    && r.legacyGapDetected && noJsErrors === 1;
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(2);
});
