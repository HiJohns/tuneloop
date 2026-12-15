#!/usr/bin/env node
// #3514 R7 — real Chromium layout + 320/375 screenshots for the shared
// TerminalState component (production Tailwind CSS + real taro shim).
//
// Emits contract tokens on stdout:
//   R7_SCREENSHOT_320_OK / R7_SCREENSHOT_375_OK
//   R7_CENTER_320_OK / R7_CENTER_375_OK
//   R7_BG_TEXT_320_OK / R7_BG_TEXT_375_OK
//   R7_NAIVE_BARE_LAYOUT_RED
//
// Exit codes: 0 = all checks pass (tokens reflect actual values; callers also
// emit R7_LAYOUT_EXIT from the process status), 1 = a layout/visual check
// failed, 2 = infrastructure error (CHROMIUM_NOT_FOUND / TAILWIND_FAILED /
// HARNESS_FAILED) — never treated as PASS or FAIL.
import { build } from '../frontend-mobile/node_modules/esbuild/lib/main.js'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const FM = resolve(ROOT, 'frontend-mobile')
const SHIM = resolve(FM, 'src/taro-shim.js')
const TERMINAL_COMPONENT = resolve(FM, 'src/components/TerminalState.jsx')
const OUT_DIR = resolve(ROOT, 'docs/evidence/3514')
const WORK = resolve(ROOT, 'tmp/verify-3514-layout')
const VIEWPORTS = [
  { width: 320, height: 667, key: '320' },
  { width: 375, height: 667, key: '375' },
]
const MESSAGES = ['乐器不存在', '订单不存在', '暂无内容']
const VIRTUAL_TIME_BUDGET = 20000
const SHOT_MESSAGE = '乐器不存在'

mkdirSync(OUT_DIR, { recursive: true })
rmSync(WORK, { recursive: true, force: true })
mkdirSync(WORK, { recursive: true })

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

function buildCss() {
  const out = resolve(WORK, 'tailwind.css')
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

const PAGE_PRELUDE = `
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && (event.reason && event.reason.message || event.reason)) || event)));
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const MESSAGES = ${JSON.stringify(MESSAGES)};
const SHOT_MESSAGE = ${JSON.stringify(SHOT_MESSAGE)};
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
function textNode(root, message) {
  const candidates = Array.from(root.querySelectorAll('*'));
  return candidates.find((el) => el.children.length === 0 && (el.textContent || '').trim() === message) || root;
}
function measure(root, message, terminalRootPresent) {
  const el = textNode(root, message);
  const rootRect = root.getBoundingClientRect();
  const rect = el.getBoundingClientRect();
  const rootStyle = getComputedStyle(root);
  const textStyle = getComputedStyle(el);
  return {
    terminalRootPresent,
    innerWidth: window.innerWidth,
    innerHeight: window.innerHeight,
    docScrollWidth: document.documentElement.scrollWidth,
    rootWidth: Math.round(rootRect.width * 100) / 100,
    rootHeight: Math.round(rootRect.height * 100) / 100,
    centerDx: Math.round(Math.abs((rect.left + rect.width / 2) - window.innerWidth / 2) * 100) / 100,
    centerDy: Math.round(Math.abs((rect.top + rect.height / 2) - window.innerHeight / 2) * 100) / 100,
    background: rootStyle.backgroundColor,
    color: textStyle.color,
    fontWeight: textStyle.fontWeight,
    rootClassName: String(root.className || ''),
    textClassName: String(el.className || ''),
    text: (el.textContent || '').trim(),
  };
}
async function main() {
  const reactRoot = createRoot(document.getElementById('root'));
  const results = { messages: {}, errors: ERRORS };

  // Negative fixture: bare pre-fix style (p-4, no full-screen/centering).
  reactRoot.render(React.createElement(View, { className: 'p-4' }, SHOT_MESSAGE));
  await wait(200);
  const holder = document.getElementById('root');
  const naiveRoot = holder.firstElementChild || holder;
  results.naive = measure(naiveRoot, SHOT_MESSAGE, false);

  // Render positive messages in reverse so SHOT_MESSAGE is the final DOM state
  // captured by --screenshot.
  const ordered = [MESSAGES[1], MESSAGES[2], MESSAGES[0]].filter(Boolean);
  for (const message of ordered) {
    reactRoot.render(React.createElement(TerminalState, { message }));
    await wait(250);
    const root = document.querySelector('[data-testid="terminal-state"]');
    if (!root) {
      results.messages[message] = { error: 'terminal-state-missing' };
      continue;
    }
    results.messages[message] = measure(root, message, true);
  }
  results.finalText = (document.body.innerText || '').trim();
  results.domErrorCount = ERRORS.length;
  publish(results);
}
main();
`

function entrySource() {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    `import TerminalState from ${JSON.stringify(TERMINAL_COMPONENT)};`,
    "import { View } from '@tarojs/components';",
    PAGE_PRELUDE,
  ].join('\n')
}

async function bundle(outfile) {
  await build({
    stdin: { contents: entrySource(), resolveDir: FM, loader: 'jsx' },
    bundle: true,
    outfile,
    platform: 'browser',
    format: 'iife',
    jsx: 'automatic',
    alias: {
      '@tarojs/components': SHIM,
    },
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({
        VITE_API_BASE_URL: '/api',
        VITE_APP_VERSION: '1.0.3514',
        VITE_BEACONIAM_EXTERNAL_URL: '',
        DEV: false,
      }),
    },
    logLevel: 'silent',
  })
}

function writePage(cssFile, bundleFile) {
  const html = [
    '<!doctype html><html><head><meta charset="utf-8">',
    `<link rel="stylesheet" href="${cssFile}">`,
    '</head><body><div id="root"></div>',
    `<script src="${bundleFile}"></script>`,
    '</body></html>',
  ].join('')
  const file = resolve(WORK, 'page.html')
  writeFileSync(file, html)
  return file
}

function dumpDom(pageFile, width) {
  const dump = execFileSync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      '--hide-scrollbars',
      '--force-device-scale-factor=1',
      `--window-size=${width},667`,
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

function screenshot(pageFile, width, height, outPath) {
  execFileSync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      '--hide-scrollbars',
      '--force-device-scale-factor=1',
      `--window-size=${width},${height}`,
      `--virtual-time-budget=${VIRTUAL_TIME_BUDGET}`,
      `--screenshot=${outPath}`,
      `file://${pageFile}`,
    ],
    { encoding: 'utf8', maxBuffer: 32 * 1024 * 1024, stdio: ['ignore', 'pipe', 'pipe'] },
  )
}

function pngInfo(file) {
  if (!existsSync(file)) return null
  const buf = readFileSync(file)
  if (buf.length < 24) return null
  const magic = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
  for (let i = 0; i < magic.length; i += 1) {
    if (buf[i] !== magic[i]) return null
  }
  if (buf.subarray(12, 16).toString('ascii') !== 'IHDR') return null
  return {
    width: buf.readUInt32BE(16),
    height: buf.readUInt32BE(20),
    size: buf.length,
  }
}

const norm = (s) => String(s || '').replace(/\s+/g, ' ').trim()
const BG = 'rgb(253, 251, 247)'
const FG = 'rgb(161, 161, 170)'
const WEIGHT = '500'

function centerOk(m, width) {
  if (!m || m.error) return false
  if (!m.terminalRootPresent) return false
  if (Math.abs(m.rootWidth - m.innerWidth) > 1) return false
  if (m.innerWidth !== width) return false
  if (m.docScrollWidth > m.innerWidth + 1) return false
  return m.centerDx <= 2 && m.centerDy <= 2
}

function bgTextOk(m) {
  if (!m || m.error) return false
  return norm(m.background) === BG && norm(m.color) === FG && norm(m.fontWeight) === WEIGHT
}

const tokens = {}
let failed = false

try {
  const css = buildCss()
  const bundleFile = resolve(WORK, 'bundle.js')
  await bundle(bundleFile)
  const page = writePage(`./${css.split('/').pop()}`, `./${bundleFile.split('/').pop()}`)

  const measurements = {}
  for (const vp of VIEWPORTS) {
    const details = dumpDom(page, vp.width)
    measurements[vp.key] = details

    const shotPath = resolve(OUT_DIR, `terminal-${vp.key}.png`)
    screenshot(page, vp.width, vp.height, shotPath)
    const info = pngInfo(shotPath)
    const shotOk = !!info && info.width === vp.width && info.height === vp.height
    const shotToken = `R7_SCREENSHOT_${vp.key}_OK`
    tokens[shotToken] = shotOk ? 1 : 0

    const centerAll = MESSAGES.every((msg) => centerOk(details.messages?.[msg], vp.width))
    const centerToken = `R7_CENTER_${vp.key}_OK`
    tokens[centerToken] = centerAll ? 1 : 0

    const bgTextAll = MESSAGES.every((msg) => bgTextOk(details.messages?.[msg]))
    const bgToken = `R7_BG_TEXT_${vp.key}_OK`
    tokens[bgToken] = bgTextAll ? 1 : 0

    console.log(`VIEWPORT=${vp.key} screenshot=${shotPath} png=${info ? `${info.width}x${info.height}` : 'missing'}`)
    console.log(`VIEWPORT_${vp.key}_MEASUREMENTS=${JSON.stringify({
      innerWidth: details.messages?.[MESSAGES[0]]?.innerWidth,
      messages: details.messages,
      naive: details.naive,
      errors: details.errors,
    })}`)

    if (!shotOk || !centerAll || !bgTextAll) failed = true

    if (vp.key === '320') {
      const naive = details.naive
      const naiveUnified = centerOk(naive, vp.width) && bgTextOk(naive)
      const naiveRendered = !!naive && naive.text === SHOT_MESSAGE
      const naiveRed = naiveRendered && !naiveUnified ? 1 : 0
      tokens.R7_NAIVE_BARE_LAYOUT_RED = naiveRed
      if (naiveRed !== 1) failed = true
    }

    if ((details.domErrorCount || 0) > 0 || (details.errors || []).length > 0) {
      failed = true
    }
  }
} catch (error) {
  console.error(`HARNESS_FAILED: ${error && error.message ? error.message : error}`)
  process.exit(2)
}

for (const [name, value] of Object.entries(tokens)) {
  console.log(`${name}=${value}`)
}
console.log(`R7_HARNESS_OK=${failed ? 0 : 1}`)
process.exit(failed ? 1 : 0)
