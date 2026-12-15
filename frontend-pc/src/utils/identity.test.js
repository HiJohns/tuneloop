// #3157 R1：PC 顶栏身份文案纯函数单测（node --test，无 DOM）。
//
// 输出 `ID_*` token 供 scripts/verify-3157.sh r1 机器断言；负例（变异检测器）
// 证明漏网点 / 无组织仍带分隔符 / 顺序颠倒时对应 token 会变 0。
import test from 'node:test'
import assert from 'node:assert/strict'

import { IDENTITY_SEPARATOR, buildTopbarIdentity } from './identity.js'

const bit = (v) => (v ? '1' : '0')

const FULL_INPUT = {
  name: '林维训',
  email: 'lin@example.com',
  tenantName: '卡丹萨',
  siteName: '卡丹萨西铁营',
  businessRole: 'site_member',
}

// 生产函数与注入变异共用同一判定函数 —— 保证负例真能判红。
const evaluateIdentity = (format) => {
  const full = format(FULL_INPUT)
  const noSite = format({ ...FULL_INPUT, siteName: '' })
  const noOrg = format({ name: '林维训', businessRole: 'site_member' })
  const emailFallback = format({ name: '   ', email: 'lin@example.com', tenantName: '卡丹萨', siteName: '卡丹萨西铁营', businessRole: 'site_admin' })
  const cases = [full, noSite, noOrg, emailFallback]
  const noEmptySegments = (value) => value.split(IDENTITY_SEPARATOR).every((segment) => segment.trim() !== '')
  return {
    ID_FULL: full === ['林维训', '卡丹萨', '卡丹萨西铁营', '员工'].join(IDENTITY_SEPARATOR),
    ID_NO_SITE: noSite === ['林维训', '卡丹萨', '员工'].join(IDENTITY_SEPARATOR),
    ID_NO_ORG: noOrg === ['林维训', '员工'].join(IDENTITY_SEPARATOR),
    ID_EMAIL_FALLBACK: emailFallback === ['lin@example.com', '卡丹萨', '卡丹萨西铁营', '管理员'].join(IDENTITY_SEPARATOR),
    ID_NO_LEAD_TRAIL: cases.every((value) => Boolean(value) &&
      !value.startsWith(IDENTITY_SEPARATOR) && !value.endsWith(IDENTITY_SEPARATOR) && noEmptySegments(value)),
    ID_ORDER: full.indexOf('林维训') < full.indexOf('卡丹萨') &&
      full.indexOf('卡丹萨') < full.indexOf('卡丹萨西铁营') &&
      full.indexOf('卡丹萨西铁营') < full.indexOf('员工'),
  }
}

test('R1-1: 双段组织 + 身份标签、缺段省略、无组织、空名回退 email、顺序与分隔符', () => {
  const got = evaluateIdentity(buildTopbarIdentity)
  for (const [name, value] of Object.entries(got)) {
    console.log(`${name}=${bit(value)}`)
    assert.equal(value, true, `${name} 应为真`)
  }
  assert.equal(buildTopbarIdentity({ ...FULL_INPUT, name: ' 林维训 ', tenantName: ' 卡丹萨 ', siteName: ' 卡丹萨西铁营 ' }),
    ['林维训', '卡丹萨', '卡丹萨西铁营', '员工'].join(IDENTITY_SEPARATOR))
  assert.equal(buildTopbarIdentity({ tenantName: '卡丹萨', siteName: '卡丹萨西铁营', businessRole: 'site_member' }),
    ['卡丹萨', '卡丹萨西铁营', '员工'].join(IDENTITY_SEPARATOR))
  assert.equal(buildTopbarIdentity(), '员工')
})

test('R1-2: 注入负例（漏段不省略 / 无组织仍带分隔符 / 顺序颠倒）必须被检测器判红', () => {
  // 变异 A：不省略空段（缺 siteName / 无组织时仍保留空段与分隔符）。
  const naiveJoin = (input) => [input.name, input.tenantName, input.siteName, '员工']
    .map((part) => String(part || '').trim())
    .join(IDENTITY_SEPARATOR)
  const naiveGot = evaluateIdentity(naiveJoin)
  assert.equal(naiveGot.ID_NO_SITE, false, '缺 siteName 未省略必须使 ID_NO_SITE=0')
  assert.equal(naiveGot.ID_NO_LEAD_TRAIL, false, '无组织仍输出分隔符/空段必须使 ID_NO_LEAD_TRAIL=0')

  // 变异 B：商户名与网点名顺序颠倒。
  const reversed = (input) => {
    const value = buildTopbarIdentity(input)
    const parts = value.split(IDENTITY_SEPARATOR)
    return parts.length >= 4 ? [parts[0], parts[2], parts[1], ...parts.slice(3)].join(IDENTITY_SEPARATOR) : value
  }
  assert.equal(evaluateIdentity(reversed).ID_ORDER, false, '组织段顺序颠倒必须使 ID_ORDER=0')
})
