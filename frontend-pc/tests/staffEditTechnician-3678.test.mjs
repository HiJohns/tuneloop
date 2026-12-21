// #3678: PC 人员管理编辑维修师 — 归属只读「直属商户（维修师傅）」+ 兼任角色
// （repair_technician 保留；仅可兼任 merchant_staff 或 merchant_admin，二者互斥）。
// frontend-pc 无组件测试运行器（无 vitest/jsdom/@testing-library），沿用
// tests/staffOrgNickname-3301.test.mjs 的 Vite SSR + renderToStaticMarkup 方式。
import test, { after } from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import React from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { MemoryRouter } from 'react-router-dom'
import { createServer } from 'vite'

import {
  staffFormRules,
  resolveTechnicianSecondaryRole,
  buildTechnicianRoles,
  validateTechnicianRoles,
  merchantAffiliationLabel,
  buildStaffUpdatePayload,
} from '../src/utils/staffForm.js'

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || ''

function emit(name, value) {
  const line = `${name}=${value}`
  console.log(line)
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`)
}

function emitCheck(name, ok) {
  emit(name, ok ? 1 : 0)
  assert.equal(ok, true, name)
}

const FIXTURE_A = {
  id: 'u-3678-a',
  name: '维修师甲',
  email: 'tech-a@example.com',
  phone: '13800000001',
  roles: ['repair_technician'],
  is_technician: true,
  site_id: 'site-legacy',
  merchant_role: '',
}

const FIXTURE_B = {
  id: 'u-3678-b',
  name: '维修师乙',
  email: 'tech-b@example.com',
  phone: '13800000002',
  roles: ['repair_technician', 'merchant_admin'],
  is_technician: true,
}

const FIXTURE_C = {
  id: 'u-3678-c',
  name: '直属员工丙',
  email: 'staff-c@example.com',
  phone: '13800000003',
  roles: ['merchant_staff'],
  is_direct_staff: true,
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

async function renderStaffEdit(fixture) {
  const Component = await ensureStaffEdit()
  return renderToStaticMarkup(
    React.createElement(
      MemoryRouter,
      { initialEntries: [{ pathname: `/staff/${fixture.id}/edit`, state: { user: fixture } }] },
      React.createElement(Component),
    ),
  )
}

after(async () => {
  if (viteServer) await viteServer.close()
})

test('technician rules: 只读归属且无网点选择 (#3678)', () => {
  assert.deepEqual(staffFormRules('technician'), {
    showPosition: false,
    showSite: false,
    requireSite: false,
    showMerchantReadonly: true,
  })
  const rules = staffFormRules('technician')
  assert.equal(rules.showMerchantReadonly, true)
  assert.equal(rules.showSite, false)
})

test('兼任角色解析与只读归属文案 (#3678)', () => {
  assert.equal(resolveTechnicianSecondaryRole(FIXTURE_A), '')
  assert.equal(resolveTechnicianSecondaryRole(FIXTURE_B), 'merchant_admin')
  assert.equal(resolveTechnicianSecondaryRole({ roles: ['repair_technician', 'merchant_staff'] }), 'merchant_staff')
  assert.equal(merchantAffiliationLabel(FIXTURE_A, 'technician'), '直属商户（维修师傅）')
  assert.equal(merchantAffiliationLabel({ merchant_role: '管理员' }, 'direct'), '直属商户（管理员）')
  assert.equal(merchantAffiliationLabel({}, 'direct'), '直属商户')
  assert.equal(buildTechnicianRoles('').join(','), 'repair_technician')
  assert.equal(buildTechnicianRoles('merchant_admin').join(','), 'repair_technician,merchant_admin')
  assert.equal(buildTechnicianRoles('bogus').join(','), 'repair_technician')
})

test('payload: 选择商户直属员工时始终保留 repair_technician 且剥离单值字段 (#3678)', () => {
  const payload = buildStaffUpdatePayload(
    { secondary_role: 'merchant_staff', role: 'merchant_staff', site_id: 'site-legacy' },
    FIXTURE_A,
    'technician',
  )
  const ok = Array.isArray(payload.roles) &&
    payload.roles.includes('repair_technician') &&
    payload.roles.includes('merchant_staff') &&
    !('role' in payload) &&
    !('site_id' in payload) &&
    !('secondary_role' in payload)
  emitCheck('PC_TECH_PAYLOAD_STAFF_KEEPS_TECH', ok)
})

test('payload: 切换商户管理员 (#3678)', () => {
  const payload = buildStaffUpdatePayload(
    { secondary_role: 'merchant_admin', site_id: 'site-legacy' },
    FIXTURE_A,
    'technician',
  )
  const ok = Array.isArray(payload.roles) &&
    payload.roles.includes('repair_technician') &&
    payload.roles.includes('merchant_admin') &&
    !payload.roles.includes('merchant_staff') &&
    !('role' in payload) &&
    !('site_id' in payload)
  emitCheck('PC_TECH_PAYLOAD_SWITCH_ADMIN', ok)
})

test('payload: 清空兼任回到纯维修师 (#3678)', () => {
  const payload = buildStaffUpdatePayload(
    { secondary_role: undefined, role: 'merchant_staff', site_id: 'site-legacy' },
    FIXTURE_A,
    'technician',
  )
  const ok = Array.isArray(payload.roles) &&
    payload.roles.length === 1 &&
    payload.roles[0] === 'repair_technician' &&
    !('role' in payload) &&
    !('site_id' in payload)
  emitCheck('PC_TECH_PAYLOAD_CLEAR', ok)
})

test('validateTechnicianRoles: 同时兼任两个角色被拒，合法组合通过 (#3678)', () => {
  const both = validateTechnicianRoles(['repair_technician', 'merchant_staff', 'merchant_admin'])
  const siteRole = validateTechnicianRoles(['repair_technician', 'site_member'])
  const missingTech = validateTechnicianRoles(['merchant_staff'])
  const ok = both !== '' && both.includes('不能同时兼任') &&
    siteRole !== '' && missingTech !== '' &&
    validateTechnicianRoles(['repair_technician']) === '' &&
    validateTechnicianRoles(['repair_technician', 'merchant_staff']) === '' &&
    validateTechnicianRoles(['repair_technician', 'merchant_admin']) === ''
  emitCheck('PC_TECH_BOTH_REJECTED', ok)
})

test('payload: 非维修师（直属员工）保持既有单值 role 与 site 未变化删除语义 (#3678)', () => {
  const direct = buildStaffUpdatePayload(
    { role: 'merchant_staff', site_id: 'site-x' },
    FIXTURE_C,
    'direct',
  )
  const siteSame = buildStaffUpdatePayload(
    { role: 'site_member', site_id: 's1', secondary_role: 'merchant_admin' },
    { roles: ['site_member'], is_site_staff: true, site_id: 's1' },
    'site',
  )
  const siteChanged = buildStaffUpdatePayload(
    { role: 'site_member', site_id: 's2' },
    { roles: ['site_member'], is_site_staff: true, site_id: 's1' },
    'site',
  )
  const ok = direct.role === 'merchant_staff' &&
    !('roles' in direct) &&
    !('secondary_role' in direct) &&
    !('site_id' in direct) &&
    siteSame.role === 'site_member' &&
    !('roles' in siteSame) &&
    !('secondary_role' in siteSame) &&
    !('site_id' in siteSame) &&
    siteChanged.site_id === 's2'
  emitCheck('PC_TECH_NON_TECH_UNCHANGED', ok)
})

test('negative: 旧单值 payload 不满足维修师保留断言（可证伪）', () => {
  const naiveOldPayload = { role: 'merchant_staff' }
  const satisfiesTechPreserved = (payload) => Array.isArray(payload.roles) &&
    payload.roles.includes('repair_technician')
  assert.equal(satisfiesTechPreserved(naiveOldPayload), false)
})

test('SSR 维修师 fixture: 归属只读「直属商户（维修师傅）」、无归属网点控件、含兼任角色 (#3678)', async () => {
  const html = await renderStaffEdit(FIXTURE_A)
  const affiliationReadonly = html.includes('直属商户（维修师傅）')
  const noSiteSelect = !html.includes('归属网点') && !html.includes('请选择归属网点')
  const secondaryUI = html.includes('兼任角色') && html.includes('维修师傅') && html.includes('商户直属员工') && html.includes('商户管理员')
  emitCheck('PC_TECH_AFFILIATION_READONLY', affiliationReadonly)
  emitCheck('PC_TECH_NO_SITE_SELECT', noSiteSelect)
  emitCheck('PC_TECH_SECONDARY_UI', secondaryUI)
})

test('SSR 组合 fixture: 归属只读且角色集合显示组合文案 (#3678)', async () => {
  const html = await renderStaffEdit(FIXTURE_B)
  const ok = html.includes('直属商户（维修师傅）') &&
    !html.includes('归属网点') &&
    html.includes('维修师傅 · 商户管理员')
  assert.equal(ok, true)
})

test('SSR 非维修师 fixture: 仍为单值角色 Select 且不含兼任角色 (#3678)', async () => {
  const html = await renderStaffEdit(FIXTURE_C)
  const ok = html.includes('商户直属员工') &&
    html.includes('角色') &&
    !html.includes('兼任角色')
  assert.equal(ok, true)
})
