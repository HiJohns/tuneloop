#!/usr/bin/env node
// #3122 R6：弹窗真实渲染证据（esbuild 打包 + headless Chromium 断言 DOM）。
//
// 为什么不是 build-only / grep-only：`SiteMemberApplyModal` 与 `ApproveInviteModal` 的
// 标题、字段标签、提示、审批预填都只在真实渲染后才存在（antd Modal 走 portal，源码里
// 只有 JSX 属性）。本脚本把两个组件分别 bundle、在 Chromium 里渲染，再对 DOM 文本断言：
//   * 申请弹窗：标题「添加成员」、8 个字段标签、顶部提示、旧标题「申请加入」=0、照片=0；
//   * 审批弹窗：申请字段预填、密码模式 2 项、按钮「同意并创建」。
//
// Chromium 缺失 → exit 2（调用方必须判 FAIL，不得 SKIP 充 PASS，Decision Lock D7）。
//
// 输出 token（供 scripts/verify-3122.sh r6 机器判定）：
//   UI_APPLY_TITLE_OK=1 UI_APPLY_OLD_TITLE=0 UI_APPLY_FIELD_LABELS=8
//   UI_APPLY_PHOTO_LABEL=0 UI_APPLY_HINT=1 UI_APPROVE_PREFILL=1
//   UI_APPROVE_PASSWORD_MODES=2 UI_APPROVE_OK_TEXT_OK=1
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { writeFileSync, mkdirSync, readdirSync, existsSync, rmSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { resolve, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT = resolve(ROOT, 'tmp/verify-3122')
mkdirSync(OUT, { recursive: true })

const APPLY_TITLE = '添加成员'
const OLD_TITLE = '申请加入'
const APPLY_HINT = '根据规定，您不能直接创建成员。请填写成员基本信息与角色，提交后由商户管理员审批。'
const FIELD_LABELS = ['姓名', '登录名', '邮箱', '手机号', '职位', '简介', '角色', '备注']
const APPROVE_OK_TEXT = '同意并创建'
const PREFILL = {
  name: '张三3122',
  username: 'zhangsan3122',
  phone: '13800003122',
  site: '海淀门店',
  requester: '王店长',
}

const bit = (v) => (v ? 1 : 0)
const count = (hay, needle) => (needle ? hay.split(needle).length - 1 : 0)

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

// render(entry, name) → DOM string（bundle + Chromium --dump-dom）
async function render(entry, name) {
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
    loader: { '.css': 'empty' },
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env.VITE_API_BASE_URL': '"/api"',
      'import.meta.env.VITE_BEACONIAM_EXTERNAL_URL': '""',
    },
    logLevel: 'silent',
  })
  writeFileSync(
    resolve(dir, 'index.html'),
    `<!doctype html><html><body><div id="root"></div><script src="./bundle.js"></script></body></html>`,
  )
  return execFileSync(
    chrome,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      '--virtual-time-budget=8000',
      '--dump-dom',
      `file://${resolve(dir, 'index.html')}`,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 },
  )
}

const chrome = findChrome()
if (!chrome) {
  console.error('CHROMIUM_NOT_FOUND: headless Chromium 不可用，R6 判定 FAIL（不得 SKIP）')
  process.exit(2)
}

const applyEntry = `
import React from 'react'
import { createRoot } from 'react-dom/client'
import SiteMemberApplyModal from './src/components/SiteMemberApplyModal'
createRoot(document.getElementById('root')).render(
  React.createElement(SiteMemberApplyModal, {
    open: true,
    siteId: 'site-3122',
    siteName: ${JSON.stringify(PREFILL.site)},
    onClose: () => {},
    onSubmitted: () => {},
  })
)
`

const approveEntry = `
import React from 'react'
import { createRoot } from 'react-dom/client'
import ApproveInviteModal from './src/components/ApproveInviteModal'
createRoot(document.getElementById('root')).render(
  React.createElement(ApproveInviteModal, {
    open: true,
    invite: {
      id: 'invite-3122',
      site_name: ${JSON.stringify(PREFILL.site)},
      requested_by_name: ${JSON.stringify(PREFILL.requester)},
      created_at: '2026-12-05T10:00:00Z',
      role: 'site_admin',
      request_payload: {
        name: ${JSON.stringify(PREFILL.name)},
        username: ${JSON.stringify(PREFILL.username)},
        email: 'z@example.com',
        phone: ${JSON.stringify(PREFILL.phone)},
        position: '店员',
        bio: '<p>钢琴调律 5 年</p>',
        role: 'site_admin',
        note: '补一名店员',
      },
    },
    onClose: () => {},
    onApproved: () => {},
  })
)
`

const problems = []
const record = (label, actual, expected) => {
  if (String(actual) !== String(expected)) problems.push(`${label}: expected=${expected} actual=${actual}`)
}

const applyDom = await render(applyEntry, 'apply')
const approveDom = await render(approveEntry, 'approve')

// ── 申请弹窗 ────────────────────────────────────────────────────────────────
const applyTitleHits = count(applyDom, APPLY_TITLE)
const applyOldTitleHits = count(applyDom, OLD_TITLE)
const presentLabels = FIELD_LABELS.filter((label) => applyDom.includes(label))
const photoHits = count(applyDom, '照片')
const hintHits = count(applyDom, APPLY_HINT)

record('UI_APPLY_TITLE_OK', bit(applyTitleHits >= 1), 1)
record('UI_APPLY_OLD_TITLE', applyOldTitleHits, 0)
record('UI_APPLY_FIELD_LABELS', presentLabels.length, 8)
record('UI_APPLY_PHOTO_LABEL', photoHits, 0)
record('UI_APPLY_HINT', bit(hintHits >= 1), 1)

// ── 审批弹窗 ────────────────────────────────────────────────────────────────
const prefillHits = [PREFILL.name, PREFILL.username, PREFILL.phone, PREFILL.site, PREFILL.requester]
  .filter((v) => approveDom.includes(v))
const prefillOk = prefillHits.length === 5
const passwordModes = [count(approveDom, '自动生成'), count(approveDom, '手动设置')]
  .map((n) => (n > 0 ? 1 : 0))
  .reduce((a, b) => a + b, 0)
const approveOkText = bit(count(approveDom, APPROVE_OK_TEXT) >= 1)

record('UI_APPROVE_PREFILL', bit(prefillOk), 1)
record('UI_APPROVE_PASSWORD_MODES', passwordModes, 2)
record('UI_APPROVE_OK_TEXT_OK', approveOkText, 1)

if (problems.length > 0) {
  console.error('## UI_RENDER_FAIL')
  for (const p of problems) console.error(p)
  console.error(`# apply dom bytes=${applyDom.length} approve dom bytes=${approveDom.length}`)
  console.error(applyDom.slice(0, 1200))
  process.exit(1)
}

console.log('## UI_RENDER (headless Chromium, esbuild bundle)')
console.log(`UI_APPLY_TITLE_OK=1`)
console.log(`UI_APPLY_OLD_TITLE=0`)
console.log(`UI_APPLY_FIELD_LABELS=8`)
console.log(`UI_APPLY_PHOTO_LABEL=0`)
console.log(`UI_APPLY_HINT=1`)
console.log(`UI_APPROVE_PREFILL=1`)
console.log(`UI_APPROVE_PASSWORD_MODES=2`)
console.log(`UI_APPROVE_OK_TEXT_OK=1`)
console.log(`# apply modal dom bytes=${applyDom.length}; approve modal dom bytes=${approveDom.length}`)

// 清理 bundle 产物（只保留 token 输出到证据文件）
rmSync(OUT, { recursive: true, force: true })
