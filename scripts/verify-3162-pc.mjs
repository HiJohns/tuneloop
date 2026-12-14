#!/usr/bin/env node
// #3162 R6：PC 审核弹窗只读历史类型 + 用户管理去掉类型筛选 —— 真实组件 DOM 证据。
//
// 做法：esbuild 打包真实的 FaceReviewPage / UserManagement（antd + React），
// 用 services/api 的桩模块注入固定数据，headless Chromium `--dump-dom` 断言 DOM。
// 输出（stdout）：PC_REVIEW_TYPE_SELECT / PC_REVIEW_HISTORY_TYPE_TEXT /
// PC_REVIEW_PAYLOAD_TYPE_FIELD / PC_REVIEW_INTRO_GATE / PC_USERS_FILTER_OPTION /
// PC_RENDER_FATAL，全部为整数 token；不一致时 exit 1（不得 SKIP 充 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { writeFileSync, mkdirSync, readdirSync, existsSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { resolve, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT = resolve(ROOT, 'tmp/verify-3162-pc')
mkdirSync(OUT, { recursive: true })

const fail = (msg) => { console.error(`FAIL: ${msg}`); process.exit(1) }

// services/api 桩：审核队列返回一条 second_doc 记录（含历史类型 + 历史介绍信），
// review 调用把 payload 记录到 window.__reviewPayload。
const apiStub = `
const record = {
  batch_id: 'b-1',
  user_id: 'u-1',
  user_name: '第二证件用户',
  kind: 'second_doc',
  submitted_at: '2026-12-07T10:00:00Z',
  has_second_doc: true,
  id_photo_other_verified: false,
  // #3162: 历史只读值
  id_photo_other_type: 'student',
  intro_letter_url: '',
  id_info_collected: true,
  real_name: '张三',
  id_card_no_masked: '1101**********1234',
  id_card_expire: '2035-12-31',
  id_card_authority: '北京市公安局',
  id_card_address: '北京市',
  id_photos: [],
  selfie_urls: [],
}
export const faceReviewApi = {
  queue: async () => ({ code: 20000, data: { list: [record], total: 1 } }),
  review: async (id, payload) => { window.__reviewPayload = payload; return { code: 20000, data: {} } },
  userBatches: async () => ({ code: 20000, data: { list: [record], total: 1 } }),
  history: async () => ({ code: 20000, data: { list: [], total: 0 } }),
}
export const api = {
  get: async () => ({ code: 20000, data: { list: [], total: 0 } }),
  post: async () => ({ code: 20000, data: {} }),
  put: async () => ({ code: 20000, data: {} }),
  delete: async () => ({ code: 20000, data: {} }),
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

// 页面驱动脚本：等队列渲染 → 点「通过」打开弹窗 → 点「确认通过」提交 →
// 把审核 payload 是否携带 second_doc_type 写进 #probe（供 --dump-dom 读取）。
const driver = `
function byText(selector, text) {
  return Array.from(document.querySelectorAll(selector)).find(el => (el.textContent || '').trim().includes(text))
}
function step(fn, wait) { return new Promise((resolve) => setTimeout(() => { fn(); resolve() }, wait)) }
async function main() {
  const probe = document.createElement('div')
  probe.id = 'probe'
  probe.textContent = 'PROBE_PAYLOAD_TYPE_FIELD=unknown'
  document.body.appendChild(probe)
  await step(() => {}, 800)
  const approve = byText('button', '通过')
  if (approve) approve.click()
  await step(() => {}, 500)
  const ok = byText('.ant-modal-footer button', '确认通过')
  if (ok) ok.click()
  await step(() => {}, 600)
  const payload = window.__reviewPayload || {}
  probe.textContent = 'PROBE_PAYLOAD_TYPE_FIELD=' +
    (Object.prototype.hasOwnProperty.call(payload, 'second_doc_type') ? '1' : '0')
}
main()
`

const faceReviewEntry = `
import React from 'react'
import { createRoot } from 'react-dom/client'
import { MemoryRouter } from 'react-router-dom'
import FaceReviewPage from './src/pages/admin/face-review/index.jsx'
createRoot(document.getElementById('root')).render(
  React.createElement(MemoryRouter, null, React.createElement(FaceReviewPage))
)
${driver}
`

const userManagementEntry = `
import React from 'react'
import { createRoot } from 'react-dom/client'
import { MemoryRouter } from 'react-router-dom'
import UserManagement from './src/pages/System/UserManagement.jsx'
createRoot(document.getElementById('root')).render(
  React.createElement(MemoryRouter, null, React.createElement(UserManagement))
)
`

async function renderScene(name, entry) {
  const dir = resolve(OUT, name)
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
      // 页面在模块顶层读取 import.meta.env；file:// 下必须由构建期注入。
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
if (!chrome) fail('CHROMIUM_NOT_FOUND (PC 行禁止 SKIP 充 PASS)')

const dump = (url) => execFileSync(chrome, [
  '--headless=new', '--no-sandbox', '--disable-gpu', '--disable-dev-shm-usage',
  '--virtual-time-budget=8000', '--dump-dom', url,
], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })

const count = (haystack, needle) => haystack.split(needle).length - 1
const FATAL = /TypeError|ReferenceError|is not a function/i

// ---- 场景 A：PC 审核弹窗（second_doc + 历史类型） ----
const reviewUrl = await renderScene('face-review', faceReviewEntry)
const reviewDom = dump(reviewUrl)
const reviewText = reviewDom.replace(/<[^>]*>/g, ' ')

const typeSelect = count(reviewDom, '选择第二证件类型') + count(reviewText, '请指定第二证件类型')
const historyText = /历史第二证件类型：\s*学生证/.test(reviewText) ? 1 : 0
const probe = reviewDom.match(/PROBE_PAYLOAD_TYPE_FIELD=([0-9a-z]+)/)
const payloadTypeField = probe ? Number(probe[1]) : -1
const introGate = count(reviewText, '需介绍信') + count(reviewText, '请驳回并要求补传')
const reviewFatal = FATAL.test(reviewText) ? 1 : 0

// ---- 场景 B：PC 用户管理筛选条 ----
const usersUrl = await renderScene('user-management', userManagementEntry)
const usersDom = dump(usersUrl)
const usersText = usersDom.replace(/<[^>]*>/g, ' ')
const usersFilter = count(usersText, '类型未定') + count(usersText, '第二证件：全部')
// 渲染存活标记：筛选条真实渲染（否则「无类型筛选」= 空页面假绿）。
const usersAlive = count(usersText, '导出 CSV') >= 1 && count(usersText, 'IAM 孤儿账号') >= 1
const usersFatal = (FATAL.test(usersText) || !usersAlive) ? 1 : 0

const tokens = {
  PC_REVIEW_TYPE_SELECT: typeSelect,
  PC_REVIEW_HISTORY_TYPE_TEXT: historyText,
  PC_REVIEW_PAYLOAD_TYPE_FIELD: payloadTypeField,
  PC_REVIEW_INTRO_GATE: introGate,
  PC_USERS_FILTER_OPTION: usersFilter,
  PC_RENDER_FATAL: reviewFatal || usersFatal,
}
const expected = {
  PC_REVIEW_TYPE_SELECT: 0,
  PC_REVIEW_HISTORY_TYPE_TEXT: 1,
  PC_REVIEW_PAYLOAD_TYPE_FIELD: 0,
  PC_REVIEW_INTRO_GATE: 0,
  PC_USERS_FILTER_OPTION: 0,
  PC_RENDER_FATAL: 0,
}

if (process.env.VERIFY_3162_PC_DUMP === '1') {
  writeFileSync(resolve(OUT, 'face-review.dom.html'), reviewDom)
  writeFileSync(resolve(OUT, 'user-management.dom.html'), usersDom)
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
