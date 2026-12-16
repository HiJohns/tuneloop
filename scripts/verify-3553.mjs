#!/usr/bin/env node
// #3553 R4：PC 用户管理历史介绍信只读 label —— 真实组件 DOM 证据。
//
// 做法：esbuild 打包真实 UserManagement（antd + React + MemoryRouter），
// 用 services/api 的桩模块注入固定列表/详情，headless Chromium `--dump-dom` 断言 DOM。
// 输出（stdout）：R4_PC_INTRO_READONLY_LABEL / R4_PC_INTRO_OLD_LABEL_ABSENT /
// R4_PC_RENDER_FATAL；不一致时 exit 1；Chromium 缺失 exit 2（基础设施错误，不得当 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { writeFileSync, mkdirSync, readdirSync, existsSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { resolve, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT = resolve(ROOT, 'tmp/verify-3553-pc')
mkdirSync(OUT, { recursive: true })

const failInfra = (msg) => { console.error(msg); process.exit(2) }

const apiStub = `
const row = {
  id: 'u-legacy-3553',
  username: 'legacy3553',
  nickname: 'legacy3553',
  phone: '13800000000',
  personnel_type: 'customer',
  status: 'active',
}
const detail = {
  id: 'u-legacy-3553',
  username: 'legacy3553',
  nickname: 'legacy3553',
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
    if (String(url).includes('/admin/user-management/u-legacy-3553')) {
      return { code: 20000, data: detail }
    }
    if (String(url).includes('/admin/user-management')) {
      return { code: 20000, data: { list: [row], total: 1 } }
    }
    return { code: 20000, data: {} }
  },
  post: async () => ({ code: 20000, data: {} }),
  put: async () => ({ code: 20000, data: {} }),
  delete: async () => ({ code: 20000, data: {} }),
}
export const faceReviewApi = {
  userBatches: async () => ({ code: 20000, data: { list: [], total: 0 } }),
  queue: async () => ({ code: 20000, data: { list: [], total: 0 } }),
  review: async () => ({ code: 20000, data: {} }),
  history: async () => ({ code: 20000, data: { list: [], total: 0 } }),
}
export const fetchBlob = async () => new Blob([])
export const formatBeijingDate = (v) => String(v || '')
export const getToken = () => ''
export const ensureFreshToken = async () => ''
export const redirectToLogin = () => {}
export default { api, faceReviewApi, fetchBlob, getToken, ensureFreshToken, redirectToLogin }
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
function step(fn, wait) { return new Promise((resolve) => setTimeout(() => { fn(); resolve() }, wait)) }
async function main() {
  const probe = document.createElement('div')
  probe.id = 'probe'
  probe.textContent = 'PROBE_DETAIL_OPENED=0'
  document.body.appendChild(probe)
  await step(() => {}, 800)
  const detailBtn = Array.from(document.querySelectorAll('button')).find(el => (el.textContent || '').trim() === '详情')
  if (detailBtn) detailBtn.click()
  await step(() => {}, 1000)
  const modalOpen = document.querySelector('.ant-modal') ? 1 : 0
  probe.textContent = 'PROBE_DETAIL_OPENED=' + modalOpen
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
const url = `file://${resolve(dir, 'index.html')}`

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
if (!chrome) failInfra('CHROMIUM_NOT_FOUND')

const dom = execFileSync(chrome, [
  '--headless=new', '--no-sandbox', '--disable-gpu', '--disable-dev-shm-usage',
  '--virtual-time-budget=8000', '--dump-dom', url,
], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })

const text = dom.replace(/<[^>]*>/g, ' ')
const count = (haystack, needle) => haystack.split(needle).length - 1
const FATAL = /TypeError|ReferenceError|is not a function/i
const probe = dom.match(/PROBE_DETAIL_OPENED=([0-9]+)/)
const detailOpened = probe ? Number(probe[1]) : 0
const readonlyLabel = count(text, '历史介绍信（只读）') >= 1 ? 1 : 0
const oldLabelAbsent = count(text, '介绍信（学生作为第二证件需上传）') === 0 ? 1 : 0
const renderFatal = (FATAL.test(text) || detailOpened !== 1) ? 1 : 0

const tokens = {
  R4_PC_INTRO_READONLY_LABEL: readonlyLabel,
  R4_PC_INTRO_OLD_LABEL_ABSENT: oldLabelAbsent,
  R4_PC_RENDER_FATAL: renderFatal,
}
const expected = {
  R4_PC_INTRO_READONLY_LABEL: 1,
  R4_PC_INTRO_OLD_LABEL_ABSENT: 1,
  R4_PC_RENDER_FATAL: 0,
}

if (process.env.VERIFY_3553_PC_DUMP === '1') {
  writeFileSync(resolve(OUT, 'user-management.dom.html'), dom)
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
