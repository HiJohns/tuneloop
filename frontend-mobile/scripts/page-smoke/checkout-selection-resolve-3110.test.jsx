// #3110 R2：`resolveCheckoutItems` 的输入形态矩阵（纯函数单测）。
//
// 本文件只证明**判定分支**，不渲染页面（页面取证由 R1 的
// `checkout-selection-3108.test.jsx` C8 承担，二者不可互换）：
//   1 旧格式快照（只有 items）与当前购物车无交集 → 整体退回全量（本单修复的核心）
//   2 旧格式快照与当前购物车有交集 → 交集（保持，禁止被兜底放大成 2）
//   3 旧格式快照 items 为空 → 全量（既有 `ids.length === 0 → cart`）
//   4 购物车本身为空 + 旧格式快照 → 空（兜底不得凭空造行）
//   5 无快照 → 全量（#3108 既有回退）
//   6 v1 快照 `cart_sig` 不匹配 → 全量（#3108 D3）
//   7 v1 快照 `cart_sig` 匹配 + 只选 inst-1 → 1
//   8 修前规则自证伪（复刻无兜底的旧表达式）→ 0（夹具对红绿有判别力）
//
// 无 DOM、无 platform mock、无 storage 访问（模块本身即纯函数）。
import { describe, it, expect } from 'vitest'
import { resolveCheckoutItems, cartSignature, itemKey } from '../../src/utils/checkoutSelection.mjs'
import { fixtures } from './fixtures'

const emit = (token) => process.stdout.write(`${token}\n`)

const item2 = {
  ...fixtures.cartItem,
  instrument_id: 'inst-2',
  sn: 'SN-SMOKE-2',
  pricing_v2: { ...fixtures.cartItem.pricing_v2, deposit: 0 },
}
const cart = [fixtures.cartItem, item2]

// 旧格式快照：升级瞬间 localStorage 里仍是修前版本写入的 {items:[…]}，
// 既无 selected_ids，也无 cart_sig。
const legacyNoIntersection = { items: [{ instrument_id: 'inst-3', sn: 'SN-SMOKE-3', rent_qty: 30 }] }
const legacyOverlap = { items: [{ instrument_id: 'inst-1', sn: 'SN-SMOKE-1', rent_qty: 30 }] }
const legacyEmptyItems = { items: [] }

const v1Snapshot = (ids, cartItems = cart) => ({
  v: 1,
  items: cartItems.filter((item) => ids.includes(item.instrument_id)),
  selected_ids: ids,
  cart_sig: cartSignature(cartItems),
})

// 修前形态（#3108 模块末行的原始表达式）：`cart.filter(...)` 无空结果兜底。
const prefixRule = (cartItems, snapshot) => {
  const current = Array.isArray(cartItems) ? cartItems : []
  if (!snapshot || typeof snapshot !== 'object') return current
  const raw = Array.isArray(snapshot.selected_ids) && snapshot.selected_ids.length
    ? snapshot.selected_ids
    : (Array.isArray(snapshot.items) ? snapshot.items.map(itemKey) : [])
  const ids = raw.map(String).filter(Boolean)
  if (ids.length === 0) return current
  if (snapshot.cart_sig && snapshot.cart_sig !== cartSignature(current)) return current
  const wanted = new Set(ids)
  return current.filter((item) => wanted.has(itemKey(item)))
}

describe('resolveCheckoutItems 形态矩阵 (#3110 R2)', () => {
  it('1 旧格式快照与当前购物车无交集 → 整体退回全量（本单修复）', () => {
    const rows = resolveCheckoutItems(cart, legacyNoIntersection)
    expect(rows).toHaveLength(2)
    expect(rows.map(itemKey)).toEqual(['inst-1', 'inst-2'])
    emit(`RESOLVE_LEGACY_NO_INTERSECTION=${rows.length}`)
  })

  it('2 旧格式快照与当前购物车有交集 → 交集（不得被兜底放大）', () => {
    const rows = resolveCheckoutItems(cart, legacyOverlap)
    expect(rows).toHaveLength(1)
    expect(rows.map(itemKey)).toEqual(['inst-1'])
    emit(`RESOLVE_LEGACY_OVERLAP=${rows.length}`)
  })

  it('3 旧格式快照 items 为空 → 全量（既有 ids.length === 0 分支）', () => {
    const rows = resolveCheckoutItems(cart, legacyEmptyItems)
    expect(rows).toHaveLength(2)
    emit(`RESOLVE_LEGACY_EMPTY_ITEMS=${rows.length}`)
  })

  it('4 购物车本身为空 + 旧格式快照 → 空（兜底不得凭空造行）', () => {
    const rows = resolveCheckoutItems([], legacyNoIntersection)
    expect(rows).toHaveLength(0)
    emit(`RESOLVE_EMPTY_CART=${rows.length}`)
  })

  it('5 无快照 → 全量（#3108 既有回退）', () => {
    const rows = resolveCheckoutItems(cart, null)
    expect(rows).toHaveLength(2)
    emit(`RESOLVE_NO_SNAPSHOT=${rows.length}`)
  })

  it('6 v1 快照 cart_sig 不匹配 → 全量（#3108 D3）', () => {
    const stale = { ...v1Snapshot(['inst-1']), cart_sig: cartSignature([fixtures.cartItem]) }
    const rows = resolveCheckoutItems(cart, stale)
    expect(rows).toHaveLength(2)
    emit(`RESOLVE_SIG_MISMATCH=${rows.length}`)
  })

  it('7 v1 快照 cart_sig 匹配且只勾选 inst-1 → 1 件', () => {
    const rows = resolveCheckoutItems(cart, v1Snapshot(['inst-1']))
    expect(rows).toHaveLength(1)
    expect(rows.map(itemKey)).toEqual(['inst-1'])
    emit(`RESOLVE_SIG_MATCH=${rows.length}`)
  })

  it('8 自证伪：修前规则在同一夹具下得 0 件（夹具能区分红绿）', () => {
    const rows = prefixRule(cart, legacyNoIntersection)
    expect(rows).toHaveLength(0)
    emit(`RESOLVE_PREFIX_RULE_LEGACY=${rows.length}`)
  })
})
