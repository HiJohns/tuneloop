// #2962 R1–R3：购物车按身份收敛的渲染断言（jsdom 真实 render，不用静态 grep）。
//
// 语义（Accepted Plan / Decision Lock）：
//   - 员工身份（JWT oid/tid 非空或 role 非 USER/GUEST）→ 首页/详情页不渲染购物车
//     入口（DOM 不存在，不是 opacity/display 隐藏）；购物车页只渲染阻断视图。
//   - 顾客（role=USER、无 oid/tid）与游客（无 token）行为不变。
//   - 阻断视图不清空 cart_{user_id}（D4），不自动跳转（D3）。
//
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
// 负例：NaiveCartEntry 是「修前形态」（入口无条件渲染），探针必须判它「可见」，
// 证明断言不是恒真/恒假 —— NAIVE_ENTRY_RED=1。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import Home from '../../src/pages/Home'
import Detail from '../../src/pages/Detail'
import Cart from '../../src/pages/Cart'
import WeappHome from '../../src/pages-weapp/Home'
import WeappDetail from '../../src/pages-weapp/Detail'
import WeappCart from '../../src/pages-weapp/cart'
import { installFetchMock, makeToken, customerToken } from './mock-platform'
import { fixtures } from './fixtures'

const emit = (token) => process.stdout.write(`${token}\n`)

const STAFF_TOKEN = makeToken() // role=STAFF + oid/tid（员工身份）
const CUSTOMER_TOKEN = customerToken() // role=USER，无 oid/tid

const useToken = (token) => {
  if (!token) {
    window.localStorage.removeItem('token')
    window.localStorage.removeItem('token_expiry')
    return
  }
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const seedCart = (items) => window.localStorage.setItem('cart_user-1', JSON.stringify({ items }))

// 探针：入口是否「渲染」——只看 DOM 存在性（D2：不渲染 = 不存在）。
const entryVisible = (container, testid) => !!container.querySelector(`[data-testid="${testid}"]`)

// 顾客语义需要 /users/me 返回 role=USER（fixtures.user 默认 STAFF，是员工快照）。
// 该打桩只影响本文件的顾客用例，不改动既有全局夹具。
const stubUserRole = (role) => {
  const baseFetch = global.fetch
  vi.stubGlobal('fetch', vi.fn(async (input, init) => {
    if (String(input).includes('/users/me')) {
      return {
        ok: true,
        status: 200,
        headers: { get: () => 'application/json' },
        json: async () => ({ code: 20000, data: { ...fixtures.user, role, oid: role === 'USER' ? '' : fixtures.user.oid, tid: role === 'USER' ? '' : fixtures.user.tid }, message: 'success' }),
        text: async () => '',
        clone() { return this },
      }
    }
    return baseFetch(input, init)
  }))
}

// 修前形态（回归样本）：入口无条件渲染，无身份判定。
// 探针必须在它身上判「可见」，否则说明断言恒假、无法捕获本缺陷。
function NaiveCartEntry() {
  return (
    <div>
      <div data-testid="home-cart-entry">🛒</div>
    </div>
  )
}

afterEach(() => {
  cleanup()
})

beforeEach(() => {
  // setup.js 只在 beforeAll 安装一次 fetch mock；本文件用 vi.stubGlobal 打桩 /users/me，
  // 每个用例前重新安装，避免跨用例把全局 fetch 清空。
  installFetchMock()
})

describe('#2962 R1 首页购物车入口按身份渲染 (home-entry)', () => {
  it('R1-1 员工身份：H5 首页不渲染 home-cart-entry', async () => {
    useToken(STAFF_TOKEN)
    const { container } = render(<MemoryRouter initialEntries={['/']}><Home /></MemoryRouter>)
    await waitFor(() => { expect(container.textContent.length).toBeGreaterThan(0) })
    const visible = entryVisible(container, 'home-cart-entry')
    expect(visible).toBe(false)
    emit(`HOME_STAFF_ENTRY=${visible ? 1 : 0}`)
  })

  it('R1-2 顾客身份：H5 首页渲染 home-cart-entry', async () => {
    useToken(CUSTOMER_TOKEN)
    const { container } = render(<MemoryRouter initialEntries={['/']}><Home /></MemoryRouter>)
    await waitFor(() => { expect(entryVisible(container, 'home-cart-entry')).toBe(true) })
    emit('HOME_CUSTOMER_ENTRY=1')
  })

  it('R1-3 游客（无 token）：H5 首页渲染 home-cart-entry', async () => {
    useToken(null)
    const { container } = render(<MemoryRouter initialEntries={['/']}><Home /></MemoryRouter>)
    await waitFor(() => { expect(entryVisible(container, 'home-cart-entry')).toBe(true) })
    emit('HOME_GUEST_ENTRY=1')
  })

  it('R1-4 员工身份：weapp 首页不渲染 home-cart-entry', async () => {
    useToken(STAFF_TOKEN)
    window.history.replaceState({}, '', '/')
    const { container } = render(<WeappHome />)
    await waitFor(() => { expect(container.textContent.length).toBeGreaterThan(0) })
    const visible = entryVisible(container, 'home-cart-entry')
    expect(visible).toBe(false)
    emit(`WEAPP_HOME_STAFF_ENTRY=${visible ? 1 : 0}`)
  })

  it('R1-5 可证伪负例：修前形态（NaiveCartEntry）被探针判为可见', () => {
    const { container } = render(<NaiveCartEntry />)
    const naiveVisible = entryVisible(container, 'home-cart-entry')
    // 修前形态必须判「可见」，否则探针恒假、无法捕获回归
    expect(naiveVisible).toBe(true)
    emit('NAIVE_ENTRY_RED=1')
  })
})

describe('#2962 R2 详情页入口与加购按钮按身份渲染 (detail-entry)', () => {
  it('R2-1 员工身份：H5 详情页无 detail-cart-entry、无「加入购物车」', async () => {
    useToken(STAFF_TOKEN)
    const { container } = render(<MemoryRouter initialEntries={['/detail?id=inst-1']}><Detail /></MemoryRouter>)
    // 等乐器加载完成（员工落在既有「乐器可租赁」提示分支）
    await waitFor(() => { expect(container.textContent).toContain('乐器可租赁') })
    const hasCart = entryVisible(container, 'detail-cart-entry')
    const hasAddToCart = container.textContent.includes('加入购物车')
    expect(hasCart).toBe(false)
    expect(hasAddToCart).toBe(false)
    emit(`DETAIL_STAFF_CART=${hasCart ? 1 : 0}`)
    emit(`DETAIL_STAFF_ADDTOCART=${hasAddToCart ? 1 : 0}`)
  })

  it('R2-2 顾客身份：H5 详情页有 detail-cart-entry 与「加入购物车」', async () => {
    useToken(CUSTOMER_TOKEN)
    stubUserRole('USER')
    const { container } = render(<MemoryRouter initialEntries={['/detail?id=inst-1']}><Detail /></MemoryRouter>)
    await waitFor(() => {
      expect(entryVisible(container, 'detail-cart-entry')).toBe(true)
      expect(container.textContent).toContain('加入购物车')
    })
    emit('DETAIL_CUSTOMER_CART=1')
    emit('DETAIL_CUSTOMER_ADDTOCART=1')
  })

  it('R2-3 员工身份：weapp 详情页无 detail-cart-entry', async () => {
    useToken(STAFF_TOKEN)
    window.history.replaceState({}, '', '/detail?id=inst-1')
    const { container } = render(<WeappDetail />)
    await waitFor(() => { expect(container.textContent).toContain('乐器可租赁') })
    const hasCart = entryVisible(container, 'detail-cart-entry')
    expect(hasCart).toBe(false)
    emit(`WEAPP_DETAIL_STAFF_CART=${hasCart ? 1 : 0}`)
  })
})

describe('#2962 R3 购物车页员工阻断视图 (cart-guard)', () => {
  it('R3-1 员工身份：H5 购物车只渲染阻断视图（无条目/去结算/批量删除，页头标题仍在）', async () => {
    useToken(STAFF_TOKEN)
    seedCart([fixtures.cartItem])
    const { container } = render(<MemoryRouter initialEntries={['/cart']}><Cart /></MemoryRouter>)
    await waitFor(() => { expect(entryVisible(container, 'cart-staff-blocked')).toBe(true) })

    const blocked = entryVisible(container, 'cart-staff-blocked') ? 1 : 0
    const items = container.textContent.includes(fixtures.cartItem.sn) ? 1 : 0
    const checkout = container.textContent.includes('去结算') ? 1 : 0
    const batchDelete = entryVisible(container, 'cart-batch-delete') ? 1 : 0
    const headerTitle = container.querySelector('[data-testid="cart-header-title"]')?.textContent === '购物车' ? 1 : 0

    expect(blocked).toBe(1)
    expect(items).toBe(0)
    expect(checkout).toBe(0)
    expect(batchDelete).toBe(0)
    expect(headerTitle).toBe(1)
    expect(container.textContent).toContain('员工账户不支持购物车')

    emit(`CART_STAFF_BLOCKED=${blocked}`)
    emit(`CART_STAFF_ITEMS=${items}`)
    emit(`CART_STAFF_CHECKOUT=${checkout}`)
    emit(`CART_STAFF_BATCH_DELETE=${batchDelete}`)
    emit(`CART_STAFF_HEADER_TITLE=${headerTitle}`)

    // D4：不清空本地购物车数据（切回顾客身份原样还在）
    const stored = JSON.parse(window.localStorage.getItem('cart_user-1') || '{}')
    expect(stored.items?.length).toBe(1)
  })

  it('R3-2 顾客身份：H5 购物车正常渲染条目与「去结算」', async () => {
    useToken(CUSTOMER_TOKEN)
    seedCart([fixtures.cartItem])
    const { container } = render(<MemoryRouter initialEntries={['/cart']}><Cart /></MemoryRouter>)
    await waitFor(() => {
      // 购物车条目标题渲染的是 sn（Cart.jsx: item.sn || item.name）
      expect(container.textContent).toContain(fixtures.cartItem.sn)
      expect(container.textContent).toContain('去结算')
    })
    expect(entryVisible(container, 'cart-staff-blocked')).toBe(false)
    emit('CART_CUSTOMER_ITEMS=1')
    emit('CART_CUSTOMER_CHECKOUT=1')
  })

  it('R3-3 员工身份：weapp 购物车薄壳渲染阻断视图', async () => {
    useToken(STAFF_TOKEN)
    seedCart([fixtures.cartItem])
    window.history.replaceState({}, '', '/weapp-cart')
    // Cart 内部用 useNavigate（H5 路由语义），薄壳渲染同样需要 Router 上下文
    const { container } = render(<MemoryRouter initialEntries={['/weapp-cart']}><WeappCart /></MemoryRouter>)
    await waitFor(() => { expect(entryVisible(container, 'cart-staff-blocked')).toBe(true) })
    expect(container.textContent).not.toContain('去结算')
    emit('WEAPP_CART_STAFF_BLOCKED=1')
  })
})
