// #3005 R3：40310 调用点决策模块的真值表（node --test，无框架依赖）。
//
// 证据 token 走 stdout（verify-3005.sh 收集）：
//   TARGET_IDPHOTO / TARGET_FACE / TARGET_UNKNOWN_IDPHOTO
//   MSG_CACHED_HONEST / MSG_UNCACHED_NO_CLAIM
//   LANDING_H5 / LANDING_WEAPP / R3_OK
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  IDENTITY_PATHS,
  identityGateTarget,
  identityGateMessage,
  postMembershipLanding,
} from './identityGate.js'

test('40310 reasons → 导航目标（未知默认补证件照，不跳核身）', () => {
  assert.equal(identityGateTarget(['no_id_photo']), IDENTITY_PATHS.idPhoto)
  assert.equal(identityGateTarget(['no_id_photo', 'not_verified']), IDENTITY_PATHS.idPhoto)
  assert.equal(identityGateTarget(['not_verified']), IDENTITY_PATHS.faceVerify)
  assert.equal(identityGateTarget([]), IDENTITY_PATHS.idPhoto)
  assert.equal(identityGateTarget(undefined), IDENTITY_PATHS.idPhoto)
  assert.equal(identityGateTarget('not_verified'), IDENTITY_PATHS.idPhoto)
})

test('暂存文案与事实一致：失败不得声称「已为您暂存」', () => {
  const cached = identityGateMessage('请先完成实名认证', true)
  const uncached = identityGateMessage('请先完成实名认证', false)
  assert.match(cached, /已为您暂存/)
  assert.match(uncached, /暂存失败/)
  assert.ok(!uncached.includes('已为您暂存'), `uncached message must not claim cached: ${uncached}`)
  // 后端 message 原样透传（不得回落到固定串）
  assert.match(identityGateMessage('请先上传身份证', true), /^请先上传身份证/)
  assert.match(identityGateMessage(undefined, true), /^请先完成实名认证/)
})

test('会员费支付成功后的落点（两端）', () => {
  assert.equal(postMembershipLanding(false), '/')
  assert.equal(postMembershipLanding(true), '/pages-weapp/home/index')
})

test('证据 token', () => {
  const out = (line) => process.stdout.write(`${line}\n`)
  const idPhoto = identityGateTarget(['no_id_photo']) === IDENTITY_PATHS.idPhoto
  const face = identityGateTarget(['not_verified']) === IDENTITY_PATHS.faceVerify
  const unknown = identityGateTarget(undefined) === IDENTITY_PATHS.idPhoto &&
    identityGateTarget([]) === IDENTITY_PATHS.idPhoto
  const cachedMsg = identityGateMessage('x', true)
  const uncachedMsg = identityGateMessage('x', false)
  const honest = cachedMsg.includes('已为您暂存')
  const noClaim = uncachedMsg.includes('暂存失败') && !uncachedMsg.includes('已为您暂存')
  const landingH5 = postMembershipLanding(false) === '/'
  const landingWeapp = postMembershipLanding(true) === '/pages-weapp/home/index'

  out(`TARGET_IDPHOTO=${idPhoto ? 1 : 0}`)
  out(`TARGET_FACE=${face ? 1 : 0}`)
  out(`TARGET_UNKNOWN_IDPHOTO=${unknown ? 1 : 0}`)
  out(`MSG_CACHED_HONEST=${honest ? 1 : 0}`)
  out(`MSG_UNCACHED_NO_CLAIM=${noClaim ? 1 : 0}`)
  out(`LANDING_H5=${landingH5 ? 1 : 0}`)
  out(`LANDING_WEAPP=${landingWeapp ? 1 : 0}`)
  out(`R3_OK=${idPhoto && face && unknown && honest && noClaim && landingH5 && landingWeapp ? 1 : 0}`)
})
