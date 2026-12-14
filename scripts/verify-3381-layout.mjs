#!/usr/bin/env node
// #3381 — H5 横向 ScrollView（scrollX）的真实 Chromium 布局证据（R2 正例 / R3 负例）。
//
// 为什么需要它：jsdom 没有布局引擎（`clientWidth` / `scrollWidth` / `scrollLeft` 恒 0），
// 「chips 条可横滑」「页面不被撑宽」这类结论只能由真实浏览器引擎给出（计划 D8）。
// 这里沿用本仓既定做法（`scripts/verify-3267.mjs`）：esbuild 打包**真实页面组件**
// （`frontend-mobile/src/pages/MyLeases.jsx`）与**真实 shim**（`src/taro-shim.js`），
// 在 headless Chromium 里渲染、测量、点击，测量值以 base64 回传给调用方。
//
// 用法（由 scripts/verify-3381.sh 调用）：
//   node scripts/verify-3381-layout.mjs main  <outdir>   → R2（横向契约生效）
//   node scripts/verify-3381-layout.mjs plant <outdir>   → R3（剥离契约锚点块后同一夹具）
//
// 退出码：0 = 测量完成（断言判定在 runner 里）；2 = 基础设施错误（CHROMIUM_NOT_FOUND /
// PLANT_ANCHOR_MISSING / TAILWIND_FAILED）。2 不得当作 PASS 或 FAIL。
import { build } from '../frontend-mobile/node_modules/esbuild/lib/main.js'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const MODE = process.argv[2]
const OUT_ARG = process.argv[3]
if (MODE !== 'main' && MODE !== 'plant') {
  console.error('usage: node scripts/verify-3381-layout.mjs <main|plant> <outdir>')
  process.exit(2)
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const FM = resolve(ROOT, 'frontend-mobile')
const SHIM = resolve(FM, 'src/taro-shim.js')
const PLANT_SHIM = resolve(FM, 'scripts/page-smoke/__plant-3381-shim.js')
const OUT_DIR = OUT_ARG ? resolve(OUT_ARG) : resolve(ROOT, 'tmp/verify-3381-layout', MODE)
const VIEWPORT = process.env.LAYOUT_VIEWPORT || '375,667'
const VIRTUAL_TIME_BUDGET = 20000

mkdirSync(OUT_DIR, { recursive: true })

function findChrome() {
  if (process.env.CHROME_BIN) {
    return existsSync(process.env.CHROME_BIN) ? process.env.CHROME_BIN : null
  }
  const base = resolve(process.env.HOME || '/root', '.cache/ms-playwright')
  if (!existsSync(base)) return null
  const dirs = readdirSync(base)
  const ordered = [
    ...dirs.filter((d) => d.startsWith('chromium_headless_shell-')),
    ...dirs.filter((d) => d.startsWith('chromium-')),
  ]
  for (const dir of ordered) {
    for (const rel of [
      'chrome-headless-shell-linux64/chrome-headless-shell',
      'chrome-linux/chrome',
      'chrome-linux64/chrome',
    ]) {
      const candidate = resolve(base, dir, rel)
      if (existsSync(candidate)) return candidate
    }
  }
  return null
}

const CHROME = findChrome()
if (!CHROME) {
  console.error('CHROMIUM_NOT_FOUND')
  process.exit(2)
}

// 真实 Tailwind 产物：`flex` / `whitespace-nowrap` / `px-4` 必须由生产配置文件编译，
// 手搓 style 的静态页布局数字无效（计划 §1 盲区 3）。
function buildCss() {
  const out = resolve(OUT_DIR, 'tailwind.css')
  const bin = resolve(FM, 'node_modules/.bin/tailwindcss')
  if (!existsSync(bin)) {
    console.error('TAILWIND_FAILED: frontend-mobile/node_modules/.bin/tailwindcss not found')
    process.exit(2)
  }
  try {
    execFileSync(
      bin,
      ['-c', 'tailwind.config.mjs', '-i', 'src/index.css', '-o', out, '--minify'],
      { cwd: FM, encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 },
    )
  } catch (error) {
    console.error(`TAILWIND_FAILED: ${error && error.message ? error.message.slice(0, 400) : error}`)
    process.exit(2)
  }
  if (!existsSync(out) || readFileSync(out, 'utf8').length < 1024) {
    console.error('TAILWIND_FAILED: emitted css is missing or too small')
    process.exit(2)
  }
  return out
}

const CONTRACT_BEGIN = '// #3381:HORIZONTAL_OVERFLOW_CONTRACT:BEGIN'
const CONTRACT_END = '// #3381:HORIZONTAL_OVERFLOW_CONTRACT:END'
const SHIM_IMPORT = "from './utils/scrollLayout'"
const PLANT_IMPORT = "from '../../src/utils/scrollLayout'"

// 负例副本：把 shim 复制到 page-smoke/ 下并**剥离契约锚点区间**（R3）。
// 复制后相对 import 路径会失效，改为指向 src/utils/scrollLayout；任一锚点缺失都
// 判 PLANT_ANCHOR_MISSING（基础设施错误），不得当作负例成立。
function writePlant() {
  const original = readFileSync(SHIM, 'utf8')
  const start = original.indexOf(CONTRACT_BEGIN)
  const end = original.indexOf(CONTRACT_END)
  if (start < 0 || end < 0 || end < start) {
    console.error('PLANT_ANCHOR_MISSING: HORIZONTAL_OVERFLOW_CONTRACT 区间未找到')
    process.exit(2)
  }
  if (!original.includes(SHIM_IMPORT)) {
    console.error('PLANT_ANCHOR_MISSING: shim 的 scrollLayout import 行未找到')
    process.exit(2)
  }
  const stripped = `${original.slice(0, start)}${original.slice(end + CONTRACT_END.length)}`
  const planted = stripped.replace(SHIM_IMPORT, PLANT_IMPORT)
  if (planted.includes(CONTRACT_BEGIN)) {
    console.error('PLANT_ANCHOR_MISSING: 区间剥离后仍残留锚点')
    process.exit(2)
  }
  writeFileSync(PLANT_SHIM, planted)
  return PLANT_SHIM
}

// 路由替身：MyLeases 只用 useNavigate / useSearchParams；夹具不导航。
function writeRouterStub() {
  const file = resolve(OUT_DIR, 'react-router-stub.mjs')
  writeFileSync(file, [
    'export const useNavigate = () => (() => {})',
    'export const useSearchParams = () => [new URLSearchParams(window.location.search), () => {}]',
    'export const useLocation = () => ({ pathname: window.location.pathname, search: window.location.search, state: null })',
    'export const useParams = () => ({})',
    'export const Navigate = () => null',
    'export const Link = (props) => props.children',
    'export default { useNavigate, useSearchParams, useLocation, useParams, Navigate, Link }',
  ].join('\n'))
  return file
}

const ORDERS = [
  {
    id: 'aaaaaaaa-1111-4111-8111-111111111111',
    status: 'shipped',
    instrument_name: '雅马哈 U1 立式钢琴',
    instrument_category: '钢琴',
    instrument_id: 'inst-3381-1',
    created_at: '2026-12-01T03:00:00Z',
    deposit: 10000,
    shipping_fee: 2000,
    pricing_breakdown: { total_amount: 25400 },
  },
  {
    id: 'bbbbbbbb-2222-4222-8222-222222222222',
    status: 'in_lease',
    instrument_name: '卡瓦依 K300 立式钢琴',
    instrument_category: '钢琴',
    instrument_id: 'inst-3381-2',
    created_at: '2026-12-02T03:00:00Z',
    deposit: 0,
    shipping_fee: 0,
    pricing_breakdown: { total_amount: 12800 },
  },
]

const PAGE_PRELUDE = `
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && (event.reason && event.reason.message || event.reason)) || event)));
const CALLS = [];
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const ORDERS = ${JSON.stringify(ORDERS)};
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
function jsonResponse(payload) {
  return new Response(JSON.stringify(payload), { status: 200, headers: { 'Content-Type': 'application/json' } });
}
window.fetch = (url) => {
  const target = String(url);
  CALLS.push(target);
  if (target.includes('/orders')) {
    return Promise.resolve(jsonResponse({ code: 20000, message: 'ok', data: { list: ORDERS, total: 2 } }));
  }
  return Promise.resolve(jsonResponse({ code: 20000, message: 'ok', data: {} }));
};
async function waitFor(predicate, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (predicate()) return true;
    await wait(50);
  }
  return predicate();
}
function pageOverflow() {
  const doc = document.documentElement;
  const raw = doc.scrollWidth - window.innerWidth;
  if (raw <= 1) return 0;
  return Math.round(raw);
}
function chipButtons() {
  const box = document.querySelector('[data-scroll-x="1"]');
  return box ? Array.from(box.querySelectorAll('button')) : [];
}
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(MyLeases));
  await waitFor(() => document.body.innerText.includes('订单 #'), 8000);
  await wait(300);

  const box = document.querySelector('[data-scroll-x="1"]');
  if (!box) {
    publish({ error: 'chips-container-missing', errors: ERRORS });
    return;
  }
  await wait(200);

  const result = {
    innerWidth: window.innerWidth,
    docScrollWidth: document.documentElement.scrollWidth,
    pageOverflow: pageOverflow(),
    chipsCount: chipButtons().length,
    chipsClientWidth: box.clientWidth,
    chipsScrollWidth: box.scrollWidth,
    chipsScrollable: box.scrollWidth > box.clientWidth + 1 ? 1 : 0,
    chipsScrollLeft: 0,
    chipsScrolled: 0,
    chipClickRequests: 0,
    chipClicked: 0,
    renderErrors: ERRORS.length,
    errors: ERRORS,
  };

  box.scrollLeft = 200;
  await wait(200);
  result.chipsScrollLeft = box.scrollLeft;
  result.chipsScrolled = box.scrollLeft > 0 ? 1 : 0;

  const leaseChip = chipButtons().find((b) => (b.textContent || '').trim() === '租赁中');
  if (leaseChip) {
    leaseChip.click();
    result.chipClicked = 1;
    await wait(600);
    result.chipClickRequests = CALLS.filter((u) => u.includes('status=in_lease')).length;
  }

  result.calls = CALLS;
  // 诊断字段（不进合同 token）：chips 实际盒宽，用于区分「内容真的不宽」与「字体无度量」。
  result.chips = Array.from(document.querySelectorAll('[data-scroll-x="1"] button')).map((b) => {
    const rect = b.getBoundingClientRect();
    return { text: (b.textContent || '').trim(), width: Math.round(rect.width), left: Math.round(rect.left) };
  });
  result.bodyText = (document.body.innerText || '').slice(0, 200);
  publish(result);
}
main();
`

function entrySource(shimPath, routerStub) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    `import MyLeases from ${JSON.stringify(resolve(FM, 'src/pages/MyLeases.jsx'))};`,
    PAGE_PRELUDE,
  ].join('\n')
}

async function bundle(outfile, shimPath, routerStub) {
  await build({
    stdin: { contents: entrySource(shimPath, routerStub), resolveDir: FM, loader: 'jsx' },
    bundle: true,
    outfile,
    platform: 'browser',
    format: 'iife',
    jsx: 'automatic',
    alias: {
      '@tarojs/components': shimPath,
      '@tarojs/taro': resolve(FM, 'scripts/page-smoke/taro-stub.js'),
      'react-router-dom': routerStub,
    },
    define: {
      'process.env.NODE_ENV': '"production"',
      // iife 输出没有 import.meta：platform/browser.js 的 import.meta.env.* 必须显式注入。
      'import.meta.env': JSON.stringify({
        VITE_API_BASE_URL: '/api',
        VITE_APP_VERSION: '1.0.3381',
        VITE_BEACONIAM_EXTERNAL_URL: '',
        DEV: false,
      }),
    },
    logLevel: 'silent',
  })
}

function writePage(name, cssFile, bundleFile) {
  const html = [
    '<!doctype html><html><head><meta charset="utf-8">',
    `<link rel="stylesheet" href="${cssFile}">`,
    '</head><body><div id="root"></div>',
    `<script src="${bundleFile}"></script>`,
    '</body></html>',
  ].join('')
  const file = resolve(OUT_DIR, `${name}.html`)
  writeFileSync(file, html)
  return file
}

function runChromium(pageFile) {
  const dump = execFileSync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      `--window-size=${VIEWPORT}`,
      `--virtual-time-budget=${VIRTUAL_TIME_BUDGET}`,
      '--dump-dom',
      `file://${pageFile}`,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 },
  )
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/)
  if (!match) {
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 400).replace(/\s+/g, ' ')}`)
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'))
}

function cleanup() {
  if (existsSync(PLANT_SHIM)) rmSync(PLANT_SHIM, { force: true })
}

let result
try {
  const css = buildCss()
  const routerStub = writeRouterStub()
  const shim = MODE === 'plant' ? writePlant() : SHIM
  const bundleFile = resolve(OUT_DIR, `bundle-${MODE}.js`)
  await bundle(bundleFile, shim, routerStub)
  const page = writePage(MODE, `./${css.split('/').pop()}`, `./${bundleFile.split('/').pop()}`)
  result = runChromium(page)
} catch (error) {
  cleanup()
  console.error(`HARNESS_FAILED: ${error && error.message ? error.message : error}`)
  process.exit(1)
}
cleanup()

if (result.error) {
  console.error(`HARNESS_ABORT: ${result.error}`)
  console.error(`HARNESS_ERRORS=${JSON.stringify(result.errors || [])}`)
  process.exit(1)
}

const modeTag = MODE === 'plant' ? 'PLANT' : 'MAIN'
const measurements = MODE === 'main'
  ? {
    PAGE_OVERFLOW_PX: result.pageOverflow,
    CHIPS_SCROLLABLE: result.chipsScrollable,
    CHIPS_SCROLLED: result.chipsScrolled,
    CHIPS_COUNT: result.chipsCount,
    CHIP_CLICK_REQUESTS: result.chipClickRequests,
    RENDER_ERRORS: result.renderErrors,
    HARNESS_EXIT: 0,
  }
  : {
    PLANT_PAGE_OVERFLOW_GT0: result.pageOverflow > 0 ? 1 : 0,
    PLANT_CHIPS_SCROLLED: result.chipsScrolled,
    PLANT_RENDER_ERRORS: result.renderErrors,
    HARNESS_PLANT_EXIT: 0,
  }

const out = process.env.VERIFY_OUT
if (out) {
  writeFileSync(out, JSON.stringify({ ok: true, mode: MODE, measurements, details: result }))
}
console.log(`HARNESS_OK mode=${modeTag}`)
for (const [key, value] of Object.entries(measurements)) {
  console.log(`${key}=${value}`)
}
console.log(`DETAILS=${JSON.stringify({
  innerWidth: result.innerWidth,
  docScrollWidth: result.docScrollWidth,
  pageOverflow: result.pageOverflow,
  chipsClientWidth: result.chipsClientWidth,
  chipsScrollWidth: result.chipsScrollWidth,
  chipsScrollLeft: result.chipsScrollLeft,
  chipClicked: result.chipClicked,
  calls: result.calls,
})}`)
