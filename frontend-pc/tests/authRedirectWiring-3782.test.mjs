// #3782 R2: auth redirect source wiring guards + mutation negatives (node --test).
// Tokens: PROTECTED_ROUTE_SAVES_REDIRECT=1 APP_CALLBACK_CONSUMES_REDIRECT=1
//         LOGOUT_CLEARS_REDIRECT=1 API_REAUTH_SAVES_REDIRECT=1
//         WIRING_MUTATION_NEGATIVE_CAUGHT=1
//         (AUTH_REDIRECT_WIRING_EXIT is emitted by scripts/verify-3782.sh from test_rc)
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const srcDir = path.join(here, '..', 'src')
const read = (rel) => fs.readFileSync(path.join(srcDir, rel), 'utf8')

const mutationOutcomes = {}

function sliceFunction(src, signature) {
  const start = src.indexOf(signature)
  if (start < 0) return ''
  let depth = 0
  let seen = false
  for (let i = start; i < src.length; i++) {
    const ch = src[i]
    if (ch === '{') { depth++; seen = true }
    if (ch === '}') {
      depth--
      if (seen && depth === 0) return src.slice(start, i + 1)
    }
  }
  return src.slice(start)
}

function protectedRouteGuard(src) {
  const redirectBlock = sliceFunction(src, 'function redirectToLogin')
  const useAuthBlock = sliceFunction(src, 'export function useAuth')
  return {
    save: redirectBlock.includes('saveCurrentPostAuthRedirect()'),
    clear: useAuthBlock.includes('clearPostAuthRedirect()'),
  }
}

function appGuard(src) {
  const handleLogoutBlock = sliceFunction(src, 'function handleLogout')
  const redirectBlock = sliceFunction(src, 'const redirectToIAMLogin = (direct) => {')
  const directBranchHasSave = /if\s*\(\s*direct\s*\)[^\n]*saveCurrentPostAuthRedirect\(\)/.test(redirectBlock)
  const consumeCalls = (src.match(/consumePostAuthRedirect\(\)/g) || []).length
  const bareRead = src.includes("sessionStorage.getItem('post_auth_redirect')") ||
    src.includes("sessionStorage.removeItem('post_auth_redirect')")
  return {
    logoutClear: handleLogoutBlock.includes('clearPostAuthRedirect()'),
    directSave: directBranchHasSave,
    consumeCount: consumeCalls,
    noBareStorage: !bareRead,
  }
}

function apiGuard(src) {
  const marker = "window.location.href = '/logout'"
  let idx = -1
  const sites = []
  while ((idx = src.indexOf(marker, idx + 1)) !== -1) sites.push(idx)
  const windowsOk = sites.every((i) => src.slice(Math.max(0, i - 400), i).includes('saveCurrentPostAuthRedirect()'))
  const saveCalls = (src.match(/saveCurrentPostAuthRedirect\(\)/g) || []).length
  return { sites: sites.length, windowsOk, saveCalls }
}

function logoutPageGuard(src) {
  return {
    noClear: !src.includes('clearPostAuthRedirect'),
    noRemove: !/removeItem\(\s*['"]post_auth_redirect['"]/.test(src),
  }
}

test('ProtectedRoute saves on redirectToLogin', () => {
  const src = read('components/ProtectedRoute.jsx')
  const guard = protectedRouteGuard(src)
  assert.equal(guard.save, true)
  const mutated = src.replace('  saveCurrentPostAuthRedirect()\n', '')
  assert.notEqual(mutated, src)
  assert.equal(protectedRouteGuard(mutated).save, false)
  mutationOutcomes.protectedRouteSave = true
  console.log('PROTECTED_ROUTE_SAVES_REDIRECT=1')
})

test('App active logout clears, direct re-login saves, callback consumes twice with no bare storage access', () => {
  const src = read('App.jsx')
  const guard = appGuard(src)
  assert.equal(guard.directSave, true)
  assert.equal(guard.consumeCount, 2)
  assert.equal(guard.noBareStorage, true)

  const noDirectSave = src.replace('    if (direct) saveCurrentPostAuthRedirect()\n', '')
  assert.notEqual(noDirectSave, src)
  assert.equal(appGuard(noDirectSave).directSave, false)

  const oneConsume = src.replace('const redirectTo = consumePostAuthRedirect()', "const redirectTo = '/'")
  assert.notEqual(oneConsume, src)
  assert.equal(appGuard(oneConsume).consumeCount, 1)
  mutationOutcomes.appDirectSave = true
  mutationOutcomes.appConsume = true
  console.log('APP_CALLBACK_CONSUMES_REDIRECT=1')
})

test('active logout clears saved target in App handleLogout and ProtectedRoute useAuth', () => {
  const appSrc = read('App.jsx')
  const protectedSrc = read('components/ProtectedRoute.jsx')
  assert.equal(appGuard(appSrc).logoutClear, true)
  assert.equal(protectedRouteGuard(protectedSrc).clear, true)

  const noHandleLogoutClear = appSrc.replace('  clearPostAuthRedirect()\n  // Clear localStorage', '  // Clear localStorage')
  assert.notEqual(noHandleLogoutClear, appSrc)
  assert.equal(appGuard(noHandleLogoutClear).logoutClear, false)

  const noUseAuthClear = protectedSrc.replace('      clearPostAuthRedirect()\n', '')
  assert.notEqual(noUseAuthClear, protectedSrc)
  assert.equal(protectedRouteGuard(noUseAuthClear).clear, false)
  mutationOutcomes.logoutClear = true
  console.log('LOGOUT_CLEARS_REDIRECT=1')
})

test('services/api.js saves current location before all five forced /logout navigations', () => {
  const src = read('services/api.js')
  const guard = apiGuard(src)
  assert.equal(guard.sites, 5)
  assert.equal(guard.windowsOk, true)
  assert.equal(guard.saveCalls, 5)

  const mutated = src.replace('saveCurrentPostAuthRedirect()', 'noop()')
  assert.notEqual(mutated, src)
  assert.equal(apiGuard(mutated).windowsOk, false)
  mutationOutcomes.apiSave = true
  console.log('API_REAUTH_SAVES_REDIRECT=1')
})

test('LogoutPage relay keeps saved target', () => {
  const src = read('pages/LogoutPage.jsx')
  const guard = logoutPageGuard(src)
  assert.equal(guard.noClear, true)
  assert.equal(guard.noRemove, true)

  const mutated = src.replace('    localStorage.removeItem(\'logout_reason\')', "    localStorage.removeItem('logout_reason')\n    clearPostAuthRedirect()")
  assert.notEqual(mutated, src)
  assert.equal(logoutPageGuard(mutated).noClear, false)
  mutationOutcomes.logoutPageKeep = true
})

test('all wiring mutation negatives were caught by guards', () => {
  const required = ['protectedRouteSave', 'appDirectSave', 'appConsume', 'logoutClear', 'apiSave', 'logoutPageKeep']
  for (const key of required) {
    assert.equal(mutationOutcomes[key], true, `mutation negative ${key} must be caught`)
  }
  console.log('WIRING_MUTATION_NEGATIVE_CAUGHT=1')
})
