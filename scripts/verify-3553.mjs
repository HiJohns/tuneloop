#!/usr/bin/env node
// #3553 R4：PC 用户管理详情历史介绍信只读 label —— 真实组件 DOM 证据。
//
// 做法：esbuild 打包真实的 UserManagement（antd + React），用 services/api 桩注入
// 一条顾客列表 / 详情数据（历史 intro_letter_url 有值），headless Chromium
// `--dump-dom` 断言：普通驱动点击「详情」打开详情 Modal 后，DOM 文本含
// 「历史介绍信（只读）」且不含旧 label「介绍信（学生作为第二证件需上传）」。
// 输出（stdout）：R4_PC_INTRO_READONLY_LABEL / R4_PC_INTRO_OLD_LABEL_ABSENT /
// R4_PC_RENDER_FATAL；Chromium 缺失 exit 2（基础设施错误，不得当 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { writeFileSync, mkdirSync, readdirSync, existsSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { resolve, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT = resolve(ROOT, 'tmp/verify-3553-pc')
mkdirSync(OUT, { recursive: true })

const fail = (msg, code = 1) => { console.error(`ERROR: ${msg}`); process.exit(code) }

const apiStub = `
const userRow = {
  id: 'u-legacy-3553',
  username: 'legacy3553',
  phone: '13800000000',
  personnel_type: 'customer',
  status: 'active',
  created_at: '2026-01-01T00:00:00Z',
}
const detail = {
  id: 'u-legacy-3553',
  username: 'legacy3553',
  personnel_type: 'customer',
  intro_letter_url: '/uploads/media/legacy_intro.jpg',
  id_photo_front: '',
  id_photo_back: '',
  id_photo_other: '',
  id_photo_other_type: 'student',
  id_verify_status: 'none',
}
export const api = {
  get: async (url) => {
    const u = String(url || '')
    if (u.startsWith('/admin/user-management/u-legacy-3553')) return { code: 20000, data: detail }
    if (u === '/admin/user-management') return { code: 20000, data: { list: [userRow], total: 1 } }
    return { code: 20000, data: { list: [], total: 0 } }
  },
  post: async () => ({ code: 20000, data: {} }),
  put: async () => ({ code: 20000, data: {} }),
  delete: async () => ({ code: 20000, data: {} }),
}
export const faceReviewApi = {
  queue: async () => ({ code: 20000, data: { list: [], total: 0 } }),
  review: async () => ({ code: 20000, data: {} }),
  userBatches: async () => ({ code: 20000, data: { list: [], total: 0 } }),
  history: async () => ({ code: 20000, data: { list: [], total: 0 } }),
}
export const fetchBlob = async () => new Blob([])
export const formatBeijingDate = (v) => String(v || '')
export const formatBeijingDateTimeShort = (v) => String(v || '')
export const getToken = () => ''
export const ensureFreshToken = async () => ''
export const redirectToLogin = () => {}
export default { api, faceReviewApi, fetchBlob }
`

const apiStubPlugin = {
  name: 'stub-services-api',
  setup(b) {
    b.onResolve({ filter: /services\/api$/ }, () => ({ path: 'services-api-stub', namespace: 'stub' }))
    b.onLoad({ filter: /.*/, namespace: 'stub' }, () => ({ contents: apiStub, loader: 'js' }))
  },
}

const driver = `
function byText(selector, text) {
  return Array.from(document.querySelectorAll(selector)).find(el => (el.textContent || '').trim().includes(text))
}
function sleep(ms) { return new Promise((resolve) => setTimeout(resolve, ms)) }
async function main() {
  const probe = document.createElement('div')
  probe.id = 'probe'
  probe.textContent = 'PROBE_DETAIL_OPEN=0 PROBE_ERRORS=0'
  document.body.appendChild(probe)
  const errors = []
  window.addEventListener('error', (e) => errors.push(e?.message || 'error'))
  window.addEventListener('unhandledrejection', (e) => errors.push(String(e?.reason || 'unhandled rejection')))
  let button = null
  for (let i = 0; i < 60; i += 1) {
    await sleep(100)
    button = byText('button', '详情')
    if (button) break
  }
  if (button) button.click()
  let opened = 0
  for (let i = 0; i < 80; i += 1) {
    await sleep(100)
    if ((document.body.textContent || '').includes('历史介绍信（只读）')) { opened = 1; break }
  }
  probe.textContent = 'PROBE_DETAIL_OPEN=' + opened + ' PROBE_ERRORS=' + errors.length
}
main()
`

const entry = `
import React from 'react'
import { createRoot } from 'react-dom/client'
import { MemoryRouter } from 'react-router-dom'
import UserManagement from './src/pages/System/UserManagement.jsx'
createRoot(document.getElementById('root')).render(
  React.createElement(MemoryRouter, null, React.createElement(UserManagement))
)
${driver}
`

async function renderScene() {
  const dir = resolve(OUT, 'user-management')
  mkdirSync(dir, { recursive: true })
  const bundle = resolve(dir, 'bundle.js')
  await build({
    stdin: { contents: entry, resolveDir: PC, loader: 'jsx' },
    bundle: true,
    outfile: bundle,
    platform: 'browser',
    format: 'iife',
    jsx: 'automatic',
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({ VITE_API_BASE_URL: 'http://api.test', MODE: 'production', DEV: false, PROD: true }),
    },
    plugins: [apiStubPlugin],
    logLevel: 'silent',
  })
  writeFileSync(resolve(dir, 'index.html'),
    `<!doctype html><html><body><div id="root"></div><script src="./bundle.js"></script></body></html>`)
  return `file://${resolve(dir, 'index.html')}`
}

function findChrome() {
  const base = resolve(process.env.HOME || '/root', '.cache/ms-playwright')
  if (!existsSync(base)) return null
  const dirs = readdirSync(base)
  const ordered = [
    ...dirs.filter((d) => d.startsWith('chromium_headless_shell-')),
    ...dirs.filter((d) => d.startsWith('chromium-')),
  ]
  for (const d of ordered) {
    for (const p of [
      'chrome-headless-shell-linux64/chrome-headless-shell',
      'chrome-linux/chrome',
      'chrome-linux64/chrome',
    ]) {
      const f = resolve(base, d, p)
      if (existsSync(f)) return f
    }
  }
  return null
}

const chrome = findChrome()
if (!chrome) fail('CHROMIUM_NOT_FOUND (PC 行禁止 SKIP 充 PASS)', 2)

const url = await renderScene()
const dom = execFileSync(chrome, [
  '--headless=new', '--no-sandbox', '--disable-gpu', '--disable-dev-shm-usage',
  '--virtual-time-budget=8000', '--dump-dom', url,
], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })
const text = dom.replace(/<[^>]*>/g, ' ')
const count = (haystack, needle) => haystack.split(needle).length - 1
const FATAL = /TypeError|ReferenceError|is not a function/i
const openProbe = dom.match(/PROBE_DETAIL_OPEN=([0-9]+)/)
const errorProbe = dom.match(/PROBE_ERRORS=([0-9]+)/)
const detailOpen = openProbe ? Number(openProbe[1]) : 0
const errorCount = errorProbe ? Number(errorProbe[1]) : 0

const tokens = {
  R4_PC_INTRO_READONLY_LABEL: count(text, '历史介绍信（只读）') >= 1 ? 1 : 0,
  R4_PC_INTRO_OLD_LABEL_ABSENT: count(dom, '介绍信（学生作为第二证件需上传）') === 0 ? 1 : 0,
  R4_PC_RENDER_FATAL: (FATAL.test(text) || detailOpen !== 1 || errorCount > 0) ? 1 : 0,
}
const expected = {
  R4_PC_INTRO_READONLY_LABEL: 1,
  R4_PC_INTRO_OLD_LABEL_ABSENT: 1,
  R4_PC_RENDER_FATAL: 0,
}

let failed = 0
for (const [k, v] of Object.entries(tokens)) {
  console.log(`${k}=${v}`)
  if (v !== expected[k]) {
    console.error(`MISMATCH ${k} expected=${expected[k]} actual=${v}`)
    failed = 1
  }
}
process.exit(failed)
