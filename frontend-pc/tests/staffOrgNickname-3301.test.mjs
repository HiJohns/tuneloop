// #3301: 人员管理编辑页「组织昵称（本商户）」纯函数 + Vite SSR 真实渲染证据。
// frontend-pc 无组件测试运行器（无 vitest/jsdom/@testing-library），按计划 D8
// 使用 vite.createServer(middlewareMode) + ssrLoadModule + react-dom/server.renderToStaticMarkup。
import test, { after } from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import React from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { MemoryRouter } from 'react-router-dom'
import { createServer } from 'vite'

import {
  ORG_NICKNAME_MAX,
  initialOrgNickname,
  buildOrgNicknameUpdate,
} from '../src/utils/staffOrgNickname.js'

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || ''

function emit(name, value) {
  const line = `${name}=${value}`
  console.log(line)
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`)
}

const FIXTURE = {
  id: 'u-3301',
  name: '张三',
  email: 'zhangsan@example.com',
  phone: '13800000000',
  site_id: 'site-3301',
  role: 'site_member',
  roles: ['site_member'],
  is_site_staff: true,
  org_nickname: '东城店张三',
}

let viteServer = null
let StaffEdit = null
async function ensureStaffEdit() {
  if (StaffEdit) return StaffEdit
  const root = fileURLToPath(new URL('..', import.meta.url))
  viteServer = await createServer({
    root,
    server: { middlewareMode: true },
    appType: 'custom',
    logLevel: 'silent',
  })
  const mod = await viteServer.ssrLoadModule('/src/pages/StaffEdit.jsx')
  StaffEdit = mod.default
  return StaffEdit
}

async function renderStaffEdit() {
  const Component = await ensureStaffEdit()
  return renderToStaticMarkup(
    React.createElement(
      MemoryRouter,
      { initialEntries: [{ pathname: '/staff/u-3301/edit', state: { user: FIXTURE } }] },
      React.createElement(Component),
    ),
  )
}

after(async () => {
  if (viteServer) await viteServer.close()
})

test('未改动时 payload 省略 org_nickname（含缺键场景）', () => {
  const unchanged = buildOrgNicknameUpdate({ name: '张三', org_nickname: '东城店张三' }, FIXTURE)
  const missing = buildOrgNicknameUpdate({ name: '张三' }, FIXTURE)
  const ok = unchanged.changed === false && missing.changed === false
  emit('R4_PAYLOAD_OMITS_UNCHANGED', ok ? 1 : 0)
  assert.equal(ok, true)
})

test('改动时 payload 携带 trim 后的 org_nickname', () => {
  const out = buildOrgNicknameUpdate({ org_nickname: ' 西城店张三 ' }, FIXTURE)
  const ok = out.changed === true && out.value === '西城店张三'
  emit('R4_PAYLOAD_SENDS_CHANGED', ok ? 1 : 0)
  assert.equal(ok, true)
})

test('显式清空时 payload 提交空串', () => {
  const out = buildOrgNicknameUpdate({ org_nickname: '' }, FIXTURE)
  const ok = out.changed === true && out.value === ''
  emit('R4_PAYLOAD_SENDS_CLEAR', ok ? 1 : 0)
  assert.equal(ok, true)
})

test('回显初值来自 user.org_nickname（缺省空串）且上限 64', () => {
  const ok = initialOrgNickname(FIXTURE) === '东城店张三' &&
    initialOrgNickname({}) === '' &&
    initialOrgNickname(null) === '' &&
    ORG_NICKNAME_MAX === 64
  emit('R4_PREFILL_INITIAL_VALUE', ok ? 1 : 0)
  assert.equal(ok, true)
})

test('StaffEdit 渲染可见「组织昵称（本商户）」字段与提示语', async () => {
  const html = await renderStaffEdit()
  const ok = html.includes('组织昵称（本商户）') &&
    html.includes('只影响本商户；留空则显示个人姓名')
  emit('R4_RENDER_ORG_FIELD_VISIBLE', ok ? 1 : 0)
  assert.equal(ok, true)
})

test('StaffEdit 渲染保留「姓名」个人姓名字段', async () => {
  const html = await renderStaffEdit()
  const ok = html.includes('姓名') && html.includes('请输入姓名')
  emit('R4_RENDER_PERSONAL_NAME_VISIBLE', ok ? 1 : 0)
  assert.equal(ok, true)
})
