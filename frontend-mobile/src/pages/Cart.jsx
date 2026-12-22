import { useState, useEffect, useRef, useMemo, useCallback } from 'react'
import { formatCents } from '../utils/money'
import Taro from '@tarojs/taro'
import { View, Text, Image, Button, ScrollView } from '@tarojs/components'
import { useNavigate } from 'react-router-dom'
import dayjs from 'dayjs'
import { dialog, storage, eventBus, env, session, useDidShow } from '../platform'
import { apiFetch, getCartKey, getToken, redirectToLogin } from '../services/api'
import { isStaffRole } from '../utils/role'
import { safeBottomPadding } from '../utils/safeArea'
// #3108: 批量结算快照的唯一写入方（判定逻辑见 utils/checkoutSelection.mjs）。
import { CHECKOUT_SNAPSHOT_KEY, buildCheckoutSnapshot } from '../utils/checkoutSelection.mjs'

const PLACEHOLDER_IMAGE = 'data:image/svg+xml,' + encodeURIComponent(`
  <svg xmlns="http://www.w3.org/2000/svg" width="200" height="160" viewBox="0 0 200 160">
    <rect fill="#f3f4f6" width="200" height="160"/>
    <text x="100" y="80" text-anchor="middle" fill="#9ca3af" font-size="14">暂无图片</text>
  </svg>
`)

// Relative /uploads/media/... paths must be resolved to an absolute URL for
// the weapp <Image> component (same fixImg pattern as Detail.jsx).
function fixImg(url, baseUrl) {
  if (!url) return url
  if (url.startsWith('http') || url.startsWith('data:')) return url
  return baseUrl.replace(/\/api$/, '') + url
}

function parseImages(images) {
  if (!images) return []
  if (Array.isArray(images)) return images
  if (typeof images === 'string') {
    try { return JSON.parse(images) } catch { return [] }
  }
  return []
}

function parsePricing(pricing) {
  if (!pricing) return []
  if (Array.isArray(pricing)) return pricing
  if (typeof pricing === 'string') {
    try { return JSON.parse(pricing) } catch { return [] }
  }
  return []
}

// computeTieredBreakdown returns per-tier segments (days / daily_rate / fee)
// and the total rent, per the pricing_v2 tier table (#1659/#1658 refinement).
function computeTieredBreakdown(pricingV2, days, baseDailyRate) {
  if (!pricingV2?.tiers?.length) {
    const rate = pricingV2?.base_daily_rate || baseDailyRate || 0
    return { tiers: [{ days, rate, fee: rate * days }], total: rate * days }
  }
  let remaining = days
  let total = 0
  let prevMax = 0
  const tiers = []
  for (const tier of pricingV2.tiers) {
    const tierDays = tier.days_max > 0 ? tier.days_max - prevMax : remaining
    const segDays = Math.min(tierDays, remaining)
    if (segDays <= 0) break
    tiers.push({ days: segDays, rate: tier.daily_rate, fee: segDays * tier.daily_rate })
    total += segDays * tier.daily_rate
    remaining -= segDays
    prevMax = tier.days_max
    if (remaining <= 0) break
  }
  return { tiers, total }
}

function getItemPricing(item) {
  const days = item.rent_qty || 30
  const dailyRent = item.daily_rent || 0
  const bd = computeTieredBreakdown(item.pricing_v2, days, dailyRent)
  const rent = bd.total
  const deposit = item.deposit || 0
  return { dailyRent, deposit, rent, tiers: bd.tiers }
}

// #3109: 条目身份与「可勾选」判定只有一个实现（模块作用域），挂载 / 登录合并 /
// 再次显示三个选中集合派生点全部复用它，禁止各入口各写一份过滤。
const getItemId = (item) => item.instrument_id || item.id

// #1659: 已租出（或其它非 available）的乐器不可选中。`stock_status` 缺失表示
// 「尚未查询到」——不能凭缺失禁用，由 refreshStockStatus() 细化；只有明确的
// 非 available 值才算已租出。
const isRentedOut = (item) => {
  const st = item?.stock_status
  return Boolean(st) && st !== 'available'
}

// 选中集合 = 仅可勾选的条目。合计 / 网点小计 / 「删除所选(N)」/ 勾选框都从
// 这一个集合派生，因此「显示为空框却被计入」在结构上不可能出现。
const selectableIds = (items) => new Set((items || []).filter((i) => !isRentedOut(i)).map(getItemId))

export default function Cart() {
  const navigate = useNavigate()
  const [cartItems, setCartItems] = useState([])
  const [selected, setSelected] = useState(new Set())

  // Cross-end navigation. H5 uses react-router paths; weapp must use the
  // full /pages-weapp/... page paths — Taro's react-router shim converts
  // navigate('/xxx') into Taro.navigateTo('/pages/xxx/index'), which does
  // NOT exist in the weapp build (all pages live under pages-weapp/), so
  // navigation silently fails (去结算无反应 — 排查见 #1665 方法论沉淀).
  const nav = (to) => {
    if (!env.isMiniProgram) return navigate(to)
    if (to === -1) return Taro.navigateBack()
    if (to === '/') return Taro.switchTab({ url: '/pages-weapp/home/index' })
    if (to === '/checkout') return Taro.navigateTo({ url: '/pages-weapp/checkout/index' })
    if (typeof to === 'string' && to.startsWith('/instrument?')) {
      const id = to.split('?')[1]?.match(/id=([^&]*)/)?.[1] || ''
      return Taro.navigateTo({ url: `/pages-weapp/detail/index?id=${id}` })
    }
    return Taro.navigateTo({ url: to })
  }

  // #2963: 条目（封面 / 识别码块 / 阶梯价格块）点击进乐器详情。
  // 进详情是只读动作，与库存状态无关（已租出行同样可看详情，详情页自身按
  // isRentable 关闭租赁/加购）；脏条目（缺 instrument_id/id）不导航，避免
  // 跳 /instrument?id=undefined。
  const openDetail = (itemId) => {
    if (!itemId) return
    nav(`/instrument?id=${itemId}`)
  }

  // #1639 购物车合并去重：按 instrument_id + 租期（rent_qty/days）去重
  const mergeDedup = (accountItems, guestItems) => {
    const merged = accountItems.slice()
    guestItems.forEach(guestItem => {
      const dup = merged.some(i =>
        getItemId(i) === getItemId(guestItem) &&
        (i.rent_qty || i.days || 30) === (guestItem.rent_qty || guestItem.days || 30)
      )
      if (!dup) merged.push(guestItem)
    })
    return merged
  }

  // #1659/#3109: refresh stock_status of every cart item so rented-out instruments
  // are shown as unavailable (grayscale + disabled checkbox). Frontend check
  // is UX-only; the backend CreateOrder re-validates as the hard boundary.
  //
  // #3109: 提取为可重入的单飞函数——挂载 effect 与每次「再次显示」都要调用，
  // 否则离开购物车期间被租走的乐器会继续按旧 available 计入合计。
  const stockRefreshInFlight = useRef(false)
  const refreshStockStatus = useCallback(async () => {
    if (stockRefreshInFlight.current) return
    stockRefreshInFlight.current = true
    try {
      const items = storage.getJSON(getCartKey(), { items: [] })?.items || []
      if (!items.length) return
      const stockMap = new Map()
      await Promise.all(items.map(async (item) => {
        if (!item.instrument_id) return
        try {
          const res = await apiFetch(`${env.apiBaseUrl}/public/instruments/${item.instrument_id}`)
          const data = await res.json()
          if (data.code === 20000 && data.data?.stock_status) {
            stockMap.set(getItemId(item), data.data.stock_status)
          }
        } catch {}
      }))
      // Merge stock_status into the CURRENT state (not a stale storage read)
      // so enrichMissingPricing's daily_rent/deposit completion is preserved.
      setCartItems(prev => {
        const updated = prev.map(item => {
          const st = stockMap.get(getItemId(item))
          return st !== undefined ? { ...item, stock_status: st } : item
        })
        storage.setJSON(getCartKey(), { items: updated })
        return updated
      })
      // Drop rented-out items from the selection so they never count toward
      // grandTotal / checkout (#1659). Same predicate as selectableIds().
      setSelected(prev => {
        const next = new Set(prev)
        stockMap.forEach((st, id) => {
          if (st !== 'available' && next.has(id)) next.delete(id)
        })
        return next
      })
    } finally {
      stockRefreshInFlight.current = false
    }
  }, [])

  // 挂载时查一次；再次显示由 useDidShow 触发第二次（单飞保证不并发重复请求）。
  useEffect(() => {
    refreshStockStatus()
  }, [refreshStockStatus])

  useEffect(() => {
    const data = storage.getJSON(getCartKey(), { items: [] }) || { items: [] }
    setCartItems(data.items)
    // #3109: 挂载即刻只选可勾选条目（不再「先全选、等异步库存检查剔除」），
    // 否则首屏的合计 / 「删除所选(N)」会把已租出条目计入。
    setSelected(selectableIds(data.items))

    const token = getToken()
    if (!token) return
    // 登录后自动合并游客购物车（去重），不再弹 confirm（#1639 方案 b）
    const guestData = storage.getJSON('cart', { items: [] })
    if (guestData.items?.length > 0) {
      const merged = mergeDedup(data.items, guestData.items)
      storage.setJSON(getCartKey(), { items: merged })
      storage.setJSON('cart', { items: [] })
      setCartItems(merged)
      // Sync selection after merge — the initial selection was derived from the
      // (empty) account cart, so without this the merged items are never
      // selected and grandTotal stays 0 (去结算 disabled).
      setSelected(selectableIds(merged))
      eventBus.emit('cartUpdated')
    }
  }, [])

  // weapp 页面栈返回（如 Checkout→支付→返回）不会重新 mount——重新读
  // storage 保证与首页角标一致（下单后购物车项已移除，页面必须同步）。
  // H5 每次进入都重新 mount，此 hook 幂等无害（#1665 购物车 stale 教训）。
  //
  // #3109: 再次显示必须同时 (1) 只选可勾选条目，(2) 重查库存——用户离开购物车
  // 期间乐器可能被他人租走，只重读 storage 会把旧 available 继续计入合计。
  useDidShow(() => {
    const data = storage.getJSON(getCartKey(), { items: [] }) || { items: [] }
    setCartItems(data.items)
    setSelected(selectableIds(data.items))
    refreshStockStatus()
  })

  useEffect(() => {
    const enrichMissingPricing = async () => {
      const needsFetch = cartItems.filter(item => !item.pricing_v2?.tiers?.length && item.instrument_id)
      if (!needsFetch.length) return
      const updated = await Promise.all(cartItems.map(async (item) => {
        if (item.pricing_v2?.tiers?.length || !item.instrument_id) return item
        try {
          const res = await apiFetch(`${env.apiBaseUrl}/public/instruments/${item.instrument_id}/pricing-v2`)
          const data = await res.json()
          if (data.code === 20000 && data.data?.tiers?.length) {
            return {
              ...item,
              pricing_v2: { base_daily_rate: data.data.base_daily_rate, tiers: data.data.tiers },
              daily_rent: data.data.base_daily_rate || item.daily_rent,
              deposit: data.data.deposit || item.deposit,
              shipping_fee: data.data.shipping_fee || item.shipping_fee,
            }
          }
        } catch {}
        return item
      }))
      setCartItems(updated)
      storage.setJSON(getCartKey(), { items: updated })
    }
    if (cartItems.length > 0) enrichMissingPricing()
  }, [cartItems.length])

  const toggleSelect = (itemId) => {
    setSelected(prev => {
      const item = cartItems.find(i => getItemId(i) === itemId)
      if (item && isRentedOut(item)) return prev  // #1659: rented-out cannot be selected
      const next = new Set(prev)
      if (next.has(itemId)) next.delete(itemId); else next.add(itemId)
      return next
    })
  }

  const adjustRentDays = (itemId, delta) => {
    setCartItems(prev => {
      const updated = prev.map(item => {
        if (getItemId(item) === itemId) {
          const days = Math.max(1, Math.min(365, (item.rent_qty || item.days || 30) + delta))
          return { ...item, rent_qty: days }
        }
        return item
      })
      storage.setJSON(getCartKey(), { items: updated })
      return updated
    })
  }

  const groups = useMemo(() => {
    const map = {}
    cartItems.forEach(item => {
      const key = `${item.tenant_id || 'unknown'}-${item.site_id || 'unknown'}`
      if (!map[key]) {
        map[key] = {
          tenant_id: item.tenant_id,
          tenant_name: item.tenant_name || '',
          site_name: item.site_name || '',
          site_address: item.site_address || '',
          site_phone: item.site_phone || '',
          items: [],
        }
      }
      map[key].items.push(item)
    })
    return Object.values(map)
  }, [cartItems])

  const grandTotal = useMemo(() => {
    let total = 0
    groups.forEach(group => {
      let grpRent = 0
      let grpDeposit = 0
      group.items.forEach(item => {
        if (!selected.has(getItemId(item))) return
        const p = getItemPricing(item)
        grpRent += p.rent
        grpDeposit += p.deposit
      })
      if (grpRent + grpDeposit > 0) {
        total += grpRent + grpDeposit
      }
    })
    return total
  }, [groups, selected])

  const handleRemove = async (itemId) => {
    const ok = await dialog.confirm('确定要删除该乐器吗？')
    if (!ok) return
    const updated = cartItems.filter(item => getItemId(item) !== itemId)
    setCartItems(updated)
    storage.setJSON(getCartKey(), { items: updated })
    setSelected(prev => { const next = new Set(prev); next.delete(itemId); return next })
    eventBus.emit('cartUpdated')
  }

  // #2042: 批量删除所选商品
  const handleBatchDelete = async () => {
    const ids = [...selected]
    if (ids.length === 0) return
    const ok = await dialog.confirm(`确认删除选中的 ${ids.length} 件商品？`)
    if (!ok) return
    const updated = cartItems.filter(item => !selected.has(getItemId(item)))
    setCartItems(updated)
    storage.setJSON(getCartKey(), { items: updated })
    setSelected(new Set())
    eventBus.emit('cartUpdated')
  }

  const handleCheckout = () => {
    const token = getToken()
    if (!token) {
      session.setItem('post_auth_redirect', '/checkout')
      redirectToLogin('checkout')
      return
    }
    const selItems = cartItems.filter(item => selected.has(getItemId(item)) && !isRentedOut(item))
    if (selItems.length === 0) return
    // #3108: 快照只记录「勾选意图」（selected_ids + 全量购物车指纹），结算页据此
    // 回流当前购物车行；不得存条目副本（价格/租期会过期）。
    // 勾选意图 = 可结算项：已租出条目在页面上是空灰框且无法取消勾选，但
    // `useDidShow` 会把 storage 里的全部条目重选进 selected（weapp 返回/H5 bfcache），
    // 因此必须用已过滤 rented 的 selItems，否则它们会进结算页与下单 body（#3108 R1）。
    storage.setJSON(CHECKOUT_SNAPSHOT_KEY, buildCheckoutSnapshot(cartItems, selItems.map(getItemId)))
    nav('/checkout')
  }

  const handleGoHome = () => {
    nav('/')
  }

  // #2616: 本页 weapp 端是自定义导航（pages-weapp/cart/index.config.ts
  // navigationStyle: 'custom'），头部必须为原生胶囊预留右上角空间，否则右侧动作
  // 会压在胶囊（关闭/更多）下并被裁切。menu.left 是胶囊左边缘的绝对 X 坐标：
  // 右对齐内容需要「屏幕宽 - 左边缘」的右侧内边距（Home 的 `windowWidth - menuRight`
  // 只适用于居中窄元素）。胶囊 API 不可用时保守预留 96，宁可留白也不重叠。
  const navBar = useMemo(() => {
    if (!env.isMiniProgram) return { statusBarHeight: 0, capsuleReserveRight: 0 }
    try {
      const sys = Taro.getSystemInfoSync() || {}
      const menu = Taro.getMenuButtonBoundingClientRect ? Taro.getMenuButtonBoundingClientRect() : null
      const windowWidth = sys.windowWidth || 375
      return {
        statusBarHeight: sys.statusBarHeight || 0,
        capsuleReserveRight: menu && menu.left > 0
          ? Math.max(0, windowWidth - menu.left + 8)
          : 96,
      }
    } catch {
      return { statusBarHeight: 0, capsuleReserveRight: 96 }
    }
  }, [])

  // #2962：购物车属顾客域。员工身份（isStaffRole，JWT oid/tid/role）只渲染阻断视图；
  // 不清空 cart_{user_id}（数据属同一自然人，切回顾客上下文原样还在，Decision Lock D4），
  // 也不自动跳转（避免深链/回跳循环，Decision Lock D3）。
  const isStaff = isStaffRole()

  const renderCartHeader = (trailing) => (
    <View
      data-testid="cart-header"
      className="pb-2 flex items-center bg-white border-b border-zinc-100 flex-shrink-0"
      style={{
        boxSizing: 'border-box',
        width: '100%',
        paddingTop: env.isMiniProgram ? navBar.statusBarHeight + 8 : 12,
        paddingLeft: 16,
        paddingRight: env.isMiniProgram ? navBar.capsuleReserveRight : 16,
      }}
    >
      <Text className="text-xl font-bold text-black" style={{ flexShrink: 0 }} onClick={() => nav(-1)}>❮</Text>
      <Text
        data-testid="cart-header-title"
        className="text-lg font-black text-black"
        style={{ flex: '1 1 0%', minWidth: 0, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', textAlign: 'center' }}
      >购物车</Text>
      {trailing || <View style={{ width: 24, flexShrink: 0 }} />}
    </View>
  )

  if (isStaff) {
    return (
      <View style={{ backgroundColor: "#FDFBF7", height: '100vh', overflow: 'hidden' }} className="container h-screen w-screen overflow-hidden flex flex-col relative antialiased">
        {renderCartHeader(null)}
        <View
          data-testid="cart-staff-blocked"
          style={{ flex: '1 1 0%', minHeight: 0, display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', padding: 24, gap: 12 }}
        >
          <Text style={{ fontSize: 64, opacity: 0.2, lineHeight: '72px' }}>🛒</Text>
          <Text style={{ fontSize: 16, fontWeight: 900, color: '#3f3f46', textAlign: 'center' }}>员工账户不支持购物车</Text>
          <Text style={{ fontSize: 13, color: '#a1a1aa', textAlign: 'center' }}>请切换到顾客身份后使用</Text>
          <Text
            data-testid="cart-staff-go-home"
            onClick={handleGoHome}
            style={{ marginTop: 8, color: '#2563eb', fontWeight: 700, fontSize: 14, borderBottom: '1px solid #2563eb', paddingBottom: 2 }}
          >去首页</Text>
        </View>
      </View>
    )
  }

  return (
    <View style={{ backgroundColor: "#FDFBF7", height: '100vh', overflow: 'hidden' }} className="container h-screen w-screen overflow-hidden flex flex-col relative antialiased">
      {/* #2042: 批量删除（有选择时显示）；#2616: 不换行、不被压缩 */}
      {renderCartHeader(selected.size > 0 ? (
        <Text
          data-testid="cart-batch-delete"
          className="text-sm text-red-500 font-bold"
          style={{ flexShrink: 0, whiteSpace: 'nowrap' }}
          onClick={handleBatchDelete}
        >删除所选({selected.size})</Text>
      ) : null)}

      {/* #3373：H5 生产链路里 `ScrollView` 就是 `div`（vite alias → taro-shim），
          `scrollY` / `showScrollbar` 不生效；容器自身必须显式三件套（flex / minHeight / overflowY），
          缺一即被根层 `overflow:hidden` 裁死、条目不可滚（契约见 docs/spec/ui/ui.md §1.5）。 */}
      <ScrollView data-testid="cart-scroll" className="w-full flex-1 pb-24" scrollY showScrollbar={false}
        style={{ flex: '1 1 0%', minHeight: 0, height: '100%', overflowY: 'auto', WebkitOverflowScrolling: 'touch', paddingBottom: safeBottomPadding(96) }}>
        {cartItems.length === 0 ? (
          // #3073: 空态三元素（图标 / 主文案 / 行动链接）必须显式同轴居中。
          // `items-center` 只约束子元素盒子；weapp 无 preflight（无 Tailwind base），
          // 容器 `w-full` + `px-6` 按 content-box 计算会溢出 48px、`Text` 盒内文字按平台
          // 默认 text-align:left 贴左 —— 两条平台不对称都必须显式钉死（AGENTS.md #1514）。
          <View
            data-testid="cart-empty"
            className="w-full flex flex-col items-center justify-center pt-24 px-6"
            style={{ gap: 16, boxSizing: 'border-box' }}
          >
            <View className="w-48 h-48 bg-transparent flex items-center justify-center relative">
              <Text className="text-9xl opacity-20">🛒</Text>
              <Text className="text-4xl absolute bottom-6 right-8">🎸</Text>
            </View>
            <Text
              data-testid="cart-empty-title"
              className="text-zinc-500 text-lg font-medium tracking-wide"
              style={{ display: 'block', width: '100%', textAlign: 'center' }}
            >购物车还是空的</Text>
            <View data-testid="cart-empty-action" style={{ width: '100%', textAlign: 'center' }}>
              <Text
                className="text-blue-600 font-bold text-sm border-b border-blue-600 pb-0.5"
                style={{
                  display: 'inline-block',
                  borderBottomWidth: '1px',
                  borderBottomStyle: 'solid',
                  borderBottomColor: '#2563eb',
                }}
                onClick={handleGoHome}
              >去逛逛</Text>
            </View>
          </View>
        ) : (
          <View className="p-4" style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
            {groups.map((group) => {
              let totalRent = 0
              let totalDeposit = 0
              group.items.forEach(item => {
                if (!selected.has(getItemId(item))) return
                const p = getItemPricing(item)
                totalRent += p.rent
                totalDeposit += p.deposit
              })
              const groupSubtotal = totalRent + totalDeposit

              return (
                <View key={group.tenant_id || 'unknown'} className="bg-white rounded-2xl shadow-sm overflow-hidden flex flex-col">
                  <View className="px-4 py-2.5 flex items-center justify-between border-b border-zinc-100 text-zinc-400 font-bold">
                    <View className="flex items-center" style={{ gap: 4 }}>
                      <Text>🏢</Text>
                      <Text className="text-zinc-700 font-black">{group.tenant_name}</Text>
                      <Text className="mx-1 text-zinc-300">|</Text>
                      <Text>📍</Text>
                      <Text className="text-zinc-600">{group.site_name}</Text>
                    </View>
                    <Text className="text-orange-600 bg-orange-50 px-1.5 py-0.5 rounded scale-90">合并打包</Text>
                  </View>

                  <View className="divide-y divide-zinc-50 px-4">
                    {group.items.map((item) => {
                      const rentedOut = isRentedOut(item)
                      const images = parseImages(item.images)
                      const imgSrc = fixImg(item.cover_image || images[0], env.apiBaseUrl) || PLACEHOLDER_IMAGE
                      const itemId = getItemId(item)
                      const pricing = getItemPricing(item)
                      const days = item.rent_qty || item.days || 30
                      const itemSubtotal = pricing.rent + pricing.deposit
                      return (
                        <View key={itemId} className="py-4 flex items-start">
                          {/* #2834: 40×80 热区（与 80 高主图垂直居中）内居中 20×20 视觉框。
                              borderStyle 必须显式 solid —— 只给 width/color 时 weapp 边框不渲染（#2616 真机仍不可辨识的根因）。 */}
                          <View
                            data-testid="cart-select-hit"
                            className="flex-shrink-0 flex items-center justify-center"
                            onClick={() => !rentedOut && toggleSelect(itemId)}
                            style={{ width: 40, height: 80, marginTop: 0 }}
                          >
                            <View
                              data-testid="cart-select-box"
                              style={{
                                width: 20, height: 20, borderRadius: 4, borderWidth: 2, borderStyle: 'solid',
                                borderColor: rentedOut ? '#E4E4E7' : (selected.has(itemId) ? '#B98E5F' : '#8C857B'),
                                backgroundColor: rentedOut ? '#F4F4F5' : (selected.has(itemId) ? '#B98E5F' : '#FFFFFF'),
                                display: 'flex', alignItems: 'center', justifyContent: 'center',
                                opacity: rentedOut ? 0.6 : 1,
                              }}
                            >
                              {!rentedOut && selected.has(itemId) && <Text style={{ color: 'white', fontSize: 12, fontWeight: 'bold' }}>✓</Text>}
                            </View>
                          </View>

                          {/* Left column: cover image (top-aligned) */}
                          <View className="flex flex-col items-center flex-shrink-0" style={{ width: 80 }}>
                            <View
                              data-testid="cart-item-cover"
                              className="w-20 h-20 bg-zinc-50 rounded-xl overflow-hidden flex items-center justify-center"
                              style={{ position: 'relative' }}
                              onClick={() => openDetail(itemId)}
                            >
                              <Image
                                src={imgSrc}
                                className="w-16 h-16 object-contain"
                                style={rentedOut ? { filter: 'grayscale(1)', opacity: 0.55 } : undefined}
                              />
                              {rentedOut && (
                                <View
                                  style={{
                                    position: 'absolute', left: 0, right: 0, bottom: 0,
                                    backgroundColor: 'rgba(0,0,0,0.55)', paddingVertical: 2,
                                    // #2735：居中必须写在块级覆盖容器上（Text 是内联元素，text-align 对自身无效）。
                                    textAlign: 'center',
                                  }}
                                >
                                  <Text style={{ color: '#fff', fontSize: 9, fontWeight: 'bold' }}>已被租出</Text>
                                </View>
                              )}
                            </View>
                            {/* #3359：租期步进器从首行迁到封面图正下方（左列），把整行宽度让给识别码。
                                宽度固定 80（与封面列同宽，D2：不得加宽，否则再次压缩识别码）；
                                weapp 无 preflight，必须显式 boxSizing + borderStyle（#1514 / #2616）。 */}
                            {!rentedOut && (
                              <View
                                data-testid="cart-item-days"
                                className="flex items-center"
                                style={{
                                  width: 80, height: 30, marginTop: 6,
                                  boxSizing: 'border-box',
                                  borderWidth: 1, borderStyle: 'solid', borderColor: '#E4E4E7',
                                  borderRadius: 15, backgroundColor: '#FFFFFF',
                                }}
                              >
                                <View
                                  data-testid="cart-days-minus"
                                  onClick={() => adjustRentDays(itemId, -1)}
                                  style={{
                                    width: 22, height: 28,
                                    display: 'flex', alignItems: 'center', justifyContent: 'center',
                                  }}
                                >
                                  <Text style={{ fontSize: 14, fontWeight: 'bold', color: '#A1A1AA' }}>—</Text>
                                </View>
                                {/* #3361：值区从 26 放宽到 34（80 − 2×1 边框 − 2×22 热区），
                                    并显式单行（nowrap + 像素 lineHeight）+ overflow hidden，
                                    使 3 位数天数（100–365，如 180天 / 365天）不折行、不侵入热区。 */}
                                <View
                                  data-testid="cart-days-value-box"
                                  style={{ flex: '1 1 0%', minWidth: 0, textAlign: 'center', overflow: 'hidden' }}
                                >
                                  <Text
                                    data-testid="cart-days-value"
                                    style={{ fontSize: 11, fontWeight: 900, color: '#18181B', whiteSpace: 'nowrap', lineHeight: '28px' }}
                                  >{days}天</Text>
                                </View>
                                <View
                                  data-testid="cart-days-plus"
                                  onClick={() => adjustRentDays(itemId, 1)}
                                  style={{
                                    width: 22, height: 28,
                                    display: 'flex', alignItems: 'center', justifyContent: 'center',
                                  }}
                                >
                                  <Text style={{ fontSize: 14, fontWeight: 'bold', color: '#3F3F46' }}>+</Text>
                                </View>
                              </View>
                            )}
                          </View>

                          {/* Right column: info + tier pricing */}
                          <View className="flex-1 flex flex-col min-w-0">
                            {/* Row 1: SN + category/level bubbles + top-right remove (×) */}
                            <View className="flex items-start justify-between">
                              <View
                                data-testid="cart-item-title"
                                className="flex-1 min-w-0"
                                style={{ cursor: 'pointer' }}
                                onClick={() => openDetail(itemId)}
                              >
                                <Text
                                  data-testid="cart-item-sn"
                                  className="text-base font-black text-black tracking-wide block"
                                  style={{ whiteSpace: 'normal', wordBreak: 'break-all' }}
                                >{item.sn || item.name || '未知乐器'}</Text>
                                <View className="flex items-center flex-wrap gap-1 mt-1">
                                  {item.level_name && <Text className="bg-blue-50 text-blue-600 font-black px-1.5 py-0.5 rounded flex-shrink-0">{item.level_name}</Text>}
                                  <Text className="text-xs text-amber-600 bg-amber-50 px-2 py-0.5 rounded font-extrabold flex-shrink-0">🔶 {item.category_name || '乐器'}</Text>
                                </View>
                              </View>
                              {/* #3359：单项删除改为条目首行右上角 ×（首行的最后一个子元素）。
                                  lineHeight 必须写像素字符串（数字会被当作倍数）。已租出条目同样保留删除入口。 */}
                              <View
                                data-testid="cart-item-remove"
                                onClick={() => handleRemove(itemId)}
                                style={{
                                  width: 32, height: 32, flexShrink: 0, marginLeft: 4,
                                  display: 'flex', alignItems: 'center', justifyContent: 'center',
                                }}
                              >
                                <Text style={{ fontSize: 22, lineHeight: '22px', color: '#A1A1AA' }}>×</Text>
                              </View>
                            </View>

                            {/* Tier breakdown (小票标准：阶梯天数×日租金=费用 → 租金合计 + 押金 + 总金额) */}
                            <View
                              data-testid="cart-item-price"
                              className="text-right mt-2"
                              style={{ display: 'flex', flexDirection: 'column', gap: 2, cursor: 'pointer' }}
                              onClick={() => openDetail(itemId)}
                            >
                              {pricing.tiers.map((tier, i) => (
                                <Text key={i} className="block text-zinc-500">
                                  {tier.days}天 × ¥{formatCents((tier.rate || 0))}/天 = ¥{formatCents((tier.fee || 0))}
                                </Text>
                              ))}
                              <Text className="block text-zinc-500">租金合计 ¥{formatCents(pricing.rent)}</Text>
                              <Text className="block text-zinc-500">押金 ¥{formatCents(pricing.deposit)}</Text>
                              <Text className="block font-bold text-black pt-0.5">总金额 ¥{formatCents(itemSubtotal)}</Text>
                            </View>
                          </View>
                        </View>
                      )
                    })}
                  </View>

                  <View className="border-t border-zinc-100 p-4 flex justify-between items-end flex-shrink-0 mt-auto">
                    <View className="flex flex-col text-zinc-400 font-semibold min-w-0 flex-1" style={{ gap: 4 }}>
                      <Text className="truncate">🗺️ 发货仓: {group.site_address || group.site_name || '-'}</Text>
                      {group.site_phone && <Text className="truncate">📞 电话: {group.site_phone}</Text>}
                    </View>

                    <View className="text-right flex-shrink-0 ml-3">
                      <Text className="text-zinc-400 font-bold block mb-0.5">网点小计</Text>
                      <Text className="text-black font-black text-lg tracking-tight">
                        ¥{formatCents(groupSubtotal)}
                      </Text>
                    </View>
                  </View>
                </View>
              )
            })}
          </View>
        )}
      </ScrollView>

      <View data-testid="cart-bottom-bar" className="absolute bottom-0 left-0 right-0 bg-white border-t border-zinc-100 p-4 pb-6 flex justify-between items-center z-50 shadow-2xl flex-shrink-0" style={{ paddingBottom: safeBottomPadding(24) }}>
        <View>
          <Text className="text-sm text-zinc-400">合计总额</Text>
          <Text className="text-xl font-black text-black tracking-wide">¥{formatCents(grandTotal)}</Text>
        </View>
        <Button
          className={grandTotal <= 0
            ? "m-0 bg-zinc-300 text-zinc-500 font-extrabold text-base px-10 h-12 rounded-full shadow-md flex items-center justify-center"
            : "m-0 text-white font-extrabold text-base px-10 h-12 rounded-full shadow-md flex items-center justify-center"}
          style={grandTotal > 0 ? { backgroundColor: '#B98E5F' } : {}}
          onClick={handleCheckout}
          disabled={grandTotal <= 0}
        >
           去结算
         </Button>
       </View>
    </View>
  )
}
