// #3782 R1: post_auth_redirect pure helper contract (node --test, no DOM).
// Tokens: POST_AUTH_REDIRECT_SAVE_OK=1 POST_AUTH_REDIRECT_CONSUME_OK=1
//         POST_AUTH_REDIRECT_CLEAR_OK=1 POST_AUTH_REDIRECT_NEGATIVE_OK=1
//         AUTH_REDIRECT_UNIT_EXIT=0
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  POST_AUTH_REDIRECT_KEY,
  sanitizePostAuthRedirect,
  savePostAuthRedirect,
  consumePostAuthRedirect,
  clearPostAuthRedirect,
} from '../src/utils/authRedirect.js'

function fakeStorage(initial) {
  const map = new Map(Object.entries(initial || {}))
  return {
    getItem: (k) => (map.has(k) ? map.get(k) : null),
    setItem: (k, v) => { map.set(k, String(v)) },
    removeItem: (k) => { map.delete(k) },
    _map: map,
  }
}

test('save stores pathname plus query', () => {
  const storage = fakeStorage()
  const saved = savePostAuthRedirect({ pathname: '/merchants', search: '?tab=orders&page=2' }, storage)
  assert.equal(saved, true)
  assert.equal(storage.getItem(POST_AUTH_REDIRECT_KEY), '/merchants?tab=orders&page=2')
  console.log('POST_AUTH_REDIRECT_SAVE_OK=1')
})

test('consume returns saved value once then falls back to /', () => {
  const storage = fakeStorage({ [POST_AUTH_REDIRECT_KEY]: '/merchants?tab=orders&page=2' })
  assert.equal(consumePostAuthRedirect(storage), '/merchants?tab=orders&page=2')
  assert.equal(storage.getItem(POST_AUTH_REDIRECT_KEY), null)
  assert.equal(consumePostAuthRedirect(storage), '/')
  console.log('POST_AUTH_REDIRECT_CONSUME_OK=1')
})

test('clear removes key and saving / clears stale value', () => {
  const storage = fakeStorage({ [POST_AUTH_REDIRECT_KEY]: '/orders' })
  clearPostAuthRedirect(storage)
  assert.equal(storage.getItem(POST_AUTH_REDIRECT_KEY), null)

  const storage2 = fakeStorage({ [POST_AUTH_REDIRECT_KEY]: '/orders' })
  const saved = savePostAuthRedirect({ pathname: '/', search: '' }, storage2)
  assert.equal(saved, false)
  assert.equal(storage2.getItem(POST_AUTH_REDIRECT_KEY), null)
  console.log('POST_AUTH_REDIRECT_CLEAR_OK=1')
})

test('negative open-redirect and pipeline paths fall back to /', () => {
  const bad = ['//evil.com/x', 'https://evil.com', '/\\evil.com', '/callback', '/logout', '/orders\nX', '', null, undefined]
  for (const raw of bad) {
    assert.equal(sanitizePostAuthRedirect(raw), '/', `sanitize ${JSON.stringify(raw)}`)
  }
  for (const raw of ['//evil.com/x', 'https://evil.com', '/\\evil.com', '/callback', '/logout', '/orders\nX', '', null]) {
    const storage = fakeStorage({ [POST_AUTH_REDIRECT_KEY]: raw })
    assert.equal(consumePostAuthRedirect(storage), '/', `consume ${JSON.stringify(raw)}`)
  }

  const storage = fakeStorage({ [POST_AUTH_REDIRECT_KEY]: '/orders' })
  assert.equal(savePostAuthRedirect({ pathname: '/callback', search: '' }, storage), false)
  assert.equal(savePostAuthRedirect({ pathname: '/logout', search: '?x=1' }, storage), false)
  assert.equal(storage.getItem(POST_AUTH_REDIRECT_KEY), '/orders')

  const storage2 = fakeStorage()
  assert.equal(savePostAuthRedirect({ pathname: '/orders', search: '?next=%2Fcallback' }, storage2), true)
  assert.equal(consumePostAuthRedirect(storage2), '/orders?next=%2Fcallback')
  console.log('POST_AUTH_REDIRECT_NEGATIVE_OK=1')
})

test('unit exit marker', () => {
  console.log('AUTH_REDIRECT_UNIT_EXIT=0')
})
