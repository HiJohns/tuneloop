import { useState, useEffect, useCallback, useRef } from 'react'
import { formatCents } from '../utils/money'
import { useSearchParams, useNavigate } from 'react-router-dom'
import { instrumentsApi, getToken, apiFetch, redirectToLogin, getCartKey } from '../services/api'
import { ArrowLeft, Shield, Clock, AlertCircle, MapPin, Bell, CheckCircle, X, ShoppingCart } from 'lucide-react'
import { Switch, Tag } from 'antd'
import dayjs from 'dayjs'
import { env, storage, session, eventBus, getWindowSize, previewImage } from '../platform'
import { formatBeijingDate, formatBeijingDateTimeShort } from '../utils/format'
import { calculateDays } from '../utils/daycalc'
import { View, Text, Image, Button, Video, ScrollView } from '@tarojs/components'
import TerminalState from '../components/TerminalState'
import { pendingOrderHint } from '../utils/pendingOrder.mjs'
import { isStaffRole } from '../utils/role'

const PLACEHOLDER_IMAGE = 'data:image/svg+xml,' + encodeURIComponent(`
  <svg xmlns="http://www.w3.org/2000/svg" width="200" height="160" viewBox="0 0 200 160">
    <rect fill="#f3f4f6" width="200" height="160"/>
    <text x="100" y="80" text-anchor="middle" fill="#9ca3af" font-size="14">暂无图片</text>
  </svg>
`)

function parseImages(images) {
  if (!images) return []
  if (Array.isArray(images)) return images
  if (typeof images === 'string') {
    try { return JSON.parse(images) } catch { return [] }
  }
  return []
}

function parsePricing(pricing) {
  if (!pricing) return {}
  if (typeof pricing === 'object') return pricing
  if (typeof pricing === 'string') {
    try { return JSON.parse(pricing) } catch { return {} }
  }
  return {}
}

export default function Detail() {
  const [searchParams] = useSearchParams()
  // #3395：缺参直达（手输/外链/截断分享）时把 null/undefined 字面量一并归一化为缺参。
  const idRaw = searchParams.get('id') || ''
  const id = (idRaw === 'null' || idRaw === 'undefined') ? '' : idRaw
  const navigate = useNavigate()
  const [instrument, setInstrument] = useState(null)
  const [loading, setLoading] = useState(true)
  const [activeOrder, setActiveOrder] = useState(null)
  const [currentUser, setCurrentUser] = useState(null)
  const [currentBanner, setCurrentBanner] = useState(0)
  const [jumpReset, setJumpReset] = useState(false)
  const [displayMedia, setDisplayMedia] = useState(null)
  const [pricingV2, setPricingV2] = useState(null)
  const [auditLogs, setAuditLogs] = useState([])
  const [cartBouncing, setCartBouncing] = useState(false)
  const [fullscreenImage, setFullscreenImage] = useState(null)
  const bannerTouchStartXRef = useRef(0)
  const isRentable = instrument?.stock_status === 'available'
  const isCustomer = !currentUser || currentUser?.role === 'USER'
  // #2962：购物车/加购属顾客域。员工身份（isStaffRole）即便 /users/me 快照仍是
  // USER（缓存滞后），也不得看到加购按钮与浮动购物车入口。
  const isStaff = isStaffRole()
  const canShop = isRentable && isCustomer && !isStaff
  const baseUrl = env.apiBaseUrl
  const dailyRent = pricingV2?.base_daily_rate || 0
  const deposit = instrument?.deposit || pricingV2?.deposit || 0
  const liveVideo = displayMedia?.video || (instrument?.video ? { url: instrument.video } : null)
  const overdueDailyFee = pricingV2?.overdue_daily_fee || dailyRent || 0
  const shippingFee = pricingV2?.shipping_fee || 0

  const cartItemCount = (() => {
    try {
      const cartData = storage.getJSON(getCartKey(), {items: []})
      return cartData.items?.length || 0
    } catch { return 0 }
  })()

  const isInCart = (() => {
    try {
      const cartData = storage.getJSON(getCartKey(), {items: []})
      return cartData.items?.some(i => i.id === id || i.instrument_id === id) || false
    } catch { return false }
  })()

  const handleAddToCart = () => {
    if (isInCart) {
      navigate('/cart')
      return
    }
    try {
      const cartData = storage.getJSON(getCartKey(), {items: []}) || {items: []}
      cartData.items.push({
        id,
        instrument_id: id,
        name: instrument?.name,
        sn: instrument?.sn,
        cover_image: instrument?.cover_image || '',
        images: instrument?.images || [],
        category_name: instrument?.category_name || '',
        daily_rent: dailyRent,
        deposit,
        site_id: instrument?.site_id || '',
        site_name: instrument?.site_name || '',
        site_address: instrument?.site_address || '',
        site_phone: instrument?.site_phone || '',
        tenant_id: instrument?.tenant_id || '',
        tenant_name: instrument?.tenant_name || '',
        level_name: instrument?.level_name || '',
        shipping_fee: shippingFee || 0,
        pricing_v2: pricingV2 ? { base_daily_rate: pricingV2.base_daily_rate, tiers: pricingV2.tiers } : null,
        rent_qty: 30,
      })
      storage.setJSON(getCartKey(), cartData)
      setCartBouncing(true)
      setTimeout(() => setCartBouncing(false), 600)
    } catch {}
  }

  // 立即租赁入口登录检查（#1690）：游客点击时先记回跳目标再走登录分流，
  // 避免直接跳 checkout 后 prepay 匿名 401（对齐 Cart.jsx handleCheckout）。
  const handleRentNow = () => {
    const token = getToken()
    if (!token) {
      session.setItem('post_auth_redirect', `/checkout?id=${id}`)
      redirectToLogin('checkout')
      return
    }
    navigate(`/checkout?id=${id}`)
  }

  useEffect(() => {
    const fetchData = async () => {
      // #3395：缺参不发任何业务请求（详情 / 媒体 / 定价 / 审计日志）。
      if (!id) { setLoading(false); return }
      try {
        setLoading(true)
        const token = getToken()
        const headers = token ? { 'Authorization': `Bearer ${token}` } : {}

        const [instRes, mediaRes, pv2Res] = await Promise.all([
          apiFetch(`${baseUrl}/public/instruments/${id}`),
          apiFetch(`${baseUrl}/public/instruments/${id}/display-media`),
          apiFetch(`${baseUrl}/public/instruments/${id}/pricing-v2`),
        ])
        const instData = await instRes.json()
        if (instData.code === 20000) setInstrument(instData.data)

        const mediaData = await mediaRes.json()
        if (mediaData.code === 20000) setDisplayMedia(mediaData.data)

        const pv2Data = await pv2Res.json()
        if (pv2Data.code === 20000) setPricingV2(pv2Data.data)

        if (token) {
          try {
            const userRes = await apiFetch(`${baseUrl}/users/me`, { headers })
            const userData = await userRes.json()
            if (userData.code === 20000) setCurrentUser(userData.data)
          } catch {}
          try {
            const inst = instData.data
            if (inst?.sn) {
              const orderRes = await apiFetch(`${baseUrl}/orders/by-instrument-sn?sn=${encodeURIComponent(inst.sn)}`)
              const orderData = await orderRes.json()
              if (orderData.code === 20000 && orderData.data) setActiveOrder(orderData.data)
            }
          } catch {}
          const role = (() => { try { return JSON.parse(atob((token || '').split('.')[1]))?.role } catch { return null } })()
          if (role && role !== 'USER') {
            try {
              const logRes = await apiFetch(`${baseUrl}/admin/audit-logs?resource_type=instrument&resource_id=${id}&pageSize=20`, { headers })
              const logData = await logRes.json()
              if (logData.code === 20000) setAuditLogs(logData.data?.list || [])
            } catch {}
          }
        }
      } catch {}
      setLoading(false)
    }
    fetchData()
  }, [id])

  const bannerImagesSource = Array.isArray(displayMedia?.images) && displayMedia.images.length > 0
    ? displayMedia.images.map(i => ({
        url: i.url?.replace(/\.\w+$/, '_display.webp') || i.url
      }))
    : (parseImages(instrument?.images) || []).map(url => ({ url }))
  const bannerImages = bannerImagesSource.length > 0
    ? bannerImagesSource
    : [{ url: 'data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="375" height="232" viewBox="0 0 375 232"><rect fill="#f0f0f0" width="375" height="232"/><text x="188" y="120" text-anchor="middle" fill="#ccc" font-size="20">暂无图片</text></svg>') }]

  // #3395：缺参直达不渲染详情/可交互区块（复用既有终止文案）。
  if (!id) {
    return <TerminalState message="乐器不存在" />
  }

  if (loading) {
    return <View className="p-4">加载中...</View>
  }

  if (!instrument) {
    return <TerminalState message="乐器不存在" />
  }

  const levelName = instrument.level_name || ''

  const levelBg = levelName.includes('大师') ? '#8A2BE2'
    : levelName.includes('专业') ? '#0084FF'
    : levelName.includes('入门') ? '#FF6B00'
    : '#71717a'

  return (
    <View className="h-screen flex flex-col antialiased" style={{ backgroundColor: '#FDFBF7' }}>
      {/* Nav bar */}
      <View className="w-full pt-3 pb-2 px-4 flex justify-between items-center" style={{ backgroundColor: '#FDF4E7' }}>
        <Text className="text-xl font-bold text-black" onClick={() => navigate(-1)}>❮</Text>
        <Text className="text-lg font-black text-black">乐器详情</Text>
        <Text className="text-sm font-bold text-zinc-700">★ 收藏</Text>
      </View>

      <ScrollView className="w-full flex-1" scrollY scrollWithAnimation showScrollbar={false} style={{ minHeight: 0, overflowY: 'scroll' }}>
        {/* Banner carousel */}
        <View className="w-full overflow-hidden"
          onTouchStart={(e) => { bannerTouchStartXRef.current = e.touches[0].clientX }}
          onTouchEnd={(e) => {
            const diff = e.changedTouches[0].clientX - bannerTouchStartXRef.current
            if (Math.abs(diff) > 50 && bannerImages.length > 1) {
              setCurrentBanner(prev => {
                if (diff < 0) {
                  if (prev >= bannerImages.length - 1) return prev + 1
                  return prev + 1
                }
                if (prev <= 0) return prev - 1
                return prev - 1
              })
            }
          }}
        >
          <View className="w-full overflow-hidden" style={{ height: `${Math.round(getWindowSize().width * 4 / 3)}px` }}>
            <View className="flex flex-row h-full" style={{
              width: `${(bannerImages.length + 2) * 100}%`,
              transform: `translateX(-${(currentBanner + 1) * (100 / (bannerImages.length + 2))}%)`,
              transition: jumpReset ? 'none' : 'transform 0.5s ease-in-out',
            }}
              onTransitionEnd={() => {
                if (currentBanner === -1) {
                  setJumpReset(true)
                  setCurrentBanner(bannerImages.length - 1)
                  setTimeout(() => setJumpReset(false), 50)
                } else if (currentBanner === bannerImages.length) {
                  setJumpReset(true)
                  setCurrentBanner(0)
                  setTimeout(() => setJumpReset(false), 50)
                }
              }}>
              {bannerImages.length > 0 && (
                <View key="clone-last" className="h-full" style={{ width: `${100 / (bannerImages.length + 2)}%` }}>
                  <Image src={bannerImages[bannerImages.length - 1].url || bannerImages[bannerImages.length - 1]} className="w-full h-full object-cover"
                    onClick={() => {
                      try {
                        const urls = bannerImages.map(im => im.url || im)
                        previewImage({ urls, current: urls[urls.length - 1] })
                      } catch (e) { console.warn('[Preview] failed:', e) }
                    }} />
                </View>
              )}
              {bannerImages.map((img, i) => (
                <View key={i} className="h-full" style={{ width: `${100 / (bannerImages.length + 2)}%` }}>
                  <Image src={img.url || img} className="w-full h-full object-cover"
                    onClick={() => {
                      try {
                        const urls = bannerImages.map(im => im.url || im)
                        previewImage({ urls, current: img.url || img })
                      } catch (e) { console.warn('[Preview] previewImage failed:', e) }
                    }} />
                </View>
              ))}
              {bannerImages.length > 0 && (
                <View key="clone-first" className="h-full" style={{ width: `${100 / (bannerImages.length + 2)}%` }}>
                  <Image src={bannerImages[0].url || bannerImages[0]} className="w-full h-full object-cover"
                    onClick={() => {
                      try {
                        const urls = bannerImages.map(im => im.url || im)
                        previewImage({ urls, current: urls[0] })
                      } catch (e) { console.warn('[Preview] previewImage failed:', e) }
                    }} />
                </View>
        )}
      </View>
    </View>
          <View className="flex items-center justify-center pb-3" style={{ backgroundColor: '#FDF4E7', gap: 6 }}>
            {bannerImages.map((_, i) => (
              <View key={i} className={`${i === currentBanner ? 'w-3' : 'w-1.5'} h-1.5 rounded-full ${i === currentBanner ? '' : ''}`} style={i === currentBanner ? { backgroundColor: '#915F38' } : { backgroundColor: 'rgba(0,0,0,0.15)' }} />
            ))}
          </View>
        </View>
        <View className="px-4 mt-4 pb-4">

          {/* Card A: Instrument info + deposit */}
          <View className="bg-white rounded-2xl p-4 shadow-sm mb-3 flex flex-col" style={{ gap: 8 }}>
            <View className="flex justify-between items-start w-full">
              <View className="flex-1 min-w-0 pr-4">
                {/* #2967: detail-title 仅作测试锚点，标题样式（truncate 单行省略）保持 #1842 契约 */}
                <Text data-testid="detail-title" className="block text-2xl font-black text-black tracking-wide truncate">{instrument.name || instrument.sn}</Text>
              </View>
              <View className="flex-shrink-0 whitespace-nowrap text-right">
                <Text className="text-base tracking-tight">
                  押金 ¥{formatCents((deposit || 0))} <Text className="text-zinc-400 font-normal">❯</Text>
                </Text>
              </View>
            </View>
            <View className="flex items-center" style={{ gap: 12 }}>
              {levelName && (
                <View className="inline-block text-white font-black px-2.5 py-0.5 rounded-full shadow-sm" style={{ backgroundColor: levelBg }}>
                  {levelName}
                </View>
              )}
              <Text className="text-base tracking-tight">
                日租 ¥{formatCents(Number(dailyRent || 0))}/日
              </Text>
            </View>
            {/* #2967: 识别码全文只读行（标题单行省略保持 #1842；公开详情接口无 name，标题即识别码） */}
            <View className="flex items-start text-xs text-zinc-500 font-bold" style={{ gap: 8, marginTop: 8 }}>
              <Text className="flex-shrink-0">识别码</Text>
              <Text data-testid="detail-sn" className="flex-1 min-w-0" style={{ whiteSpace: 'normal', wordBreak: 'break-all' }}>
                {instrument.sn || '—'}
              </Text>
            </View>
            <View className="border-t border-zinc-100 pt-3 flex justify-between items-center text-xs text-zinc-500 font-bold">
              <View className="flex items-center" style={{ gap: 4 }}><Text>🏠</Text><Text>{instrument.site_name || '暂无网点'}</Text></View>
              <View className="flex items-center" style={{ gap: 4 }}><Text>📍</Text><Text>{instrument.site_address || '暂无地址'}</Text></View>
              <View className="flex items-center" style={{ gap: 4 }}><Text>📞</Text><Text>{instrument.site_phone || ''}</Text></View>
            </View>
          </View>

          {/* Video player */}
          {liveVideo && (
            <View className="px-0">
              <Video
                src={liveVideo.url}
                poster={liveVideo.thumb_url || ''}
                controls
                className="w-full rounded-2xl"
                style={{ maxHeight: 400 }}
              />
            </View>
          )}

          {/* Poster image */}
          {instrument?.poster && (
            <View className="px-0">
              <Image
                src={instrument.poster}
                className="w-full rounded-2xl object-contain"
                style={{ maxWidth: 750 }}
                mode="widthFix"
              />
            </View>
          )}

          {/* Card C: Specifications & properties */}
          <View className="bg-white rounded-2xl p-4 shadow-sm mb-3" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            <Text className="text-base font-black text-black">规格参数</Text>
            {(() => {
              // #1896: only rows with actual values — unassigned definitions
              // are no longer injected by the API, and empty values must not
              // render a blank card.
              const propEntries = Object.entries(instrument.properties || {}).filter(([, vals]) =>
                (Array.isArray(vals) ? vals : [vals]).some(v => v != null && String(v).trim() !== '')
              )
              if (propEntries.length === 0) {
                return <Text className="block text-sm text-zinc-400">暂无规格参数</Text>
              }
              return propEntries.map(([key, vals]) => (
                <View key={key} className="flex justify-between items-center">
                  <Text className="text-sm font-bold text-zinc-600">{key}</Text>
                  <Text className="text-sm text-zinc-400">
                    {(Array.isArray(vals) ? vals : [vals]).join(', ')}
                  </Text>
                </View>
              ))
            })()}
          </View>

          {/* Pricing V2 tiers */}
          {isRentable && pricingV2?.tiers?.length > 0 && (
            <View className="bg-white rounded-2xl p-4 shadow-sm mb-3" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <Text className="text-base font-black text-black">定价策略</Text>
              {pricingV2.tiers.map((tier, i) => {
                const prevMax = i > 0 ? pricingV2.tiers[i - 1].days_max : 0
                const range = tier.days_max > 0 ? `${prevMax + 1}-${tier.days_max}天` : `${prevMax + 1}天以上`
                return (
                  <View key={i} className="flex justify-between text-sm">
                    <Text className="text-zinc-500">{range}</Text>
                    <Text className="font-bold text-black">¥{formatCents((Math.round(tier.daily_rate) || 0))}/天</Text>
                  </View>
                )
              })}
              {(pricingV2.deposit > 0 || pricingV2.shipping_fee > 0) && (
                <View className="border-t border-zinc-100 pt-2" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                  {pricingV2.deposit > 0 && (
                    <View className="flex justify-between text-sm">
                      <Text className="text-zinc-500">押金</Text>
                      <Text className="text-black">¥{formatCents((pricingV2.deposit || 0))}</Text>
                    </View>
                  )}
                  {pricingV2.shipping_fee > 0 && (
                    <View className="flex justify-between text-sm">
                      <Text className="text-zinc-500">物流费</Text>
                      <Text className="font-bold text-black">¥{formatCents((pricingV2.shipping_fee || 0))}</Text>
                    </View>
                  )}
                </View>
              )}
              <View className="border-t border-zinc-100 pt-2 mt-1" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                <View className="flex justify-between text-sm">
                  <Text className="text-zinc-500">合计金额</Text>
                  <Text className="text-black font-bold">预付全款租金 + 固定押金 + 往返运费</Text>
                </View>
              </View>
              <View className="border-t border-zinc-100 pt-2 mt-1">
                <Text className="text-xs text-orange-600 font-medium">
                  ⚠️ 逾期后每日自动扣款 ¥{formatCents((overdueDailyFee || 0))}/日；押金归还质检通过后退还
                </Text>
              </View>
            </View>
          )}

          {/* Rent-to-own (#1863) */}
          {isRentable && instrument?.rent_to_own?.enabled !== false && (
            <View className="bg-white rounded-2xl p-4 shadow-sm mb-3">
              <View className="flex items-center">
                <Text>🎁</Text>
                <Text className="font-bold text-sm text-purple-800 ml-1">租购转化</Text>
              </View>
              <Text className="text-purple-600 text-sm mt-1 font-bold">
                {instrument?.rent_to_own?.content || `如需购买此乐器，请联系商户${instrument?.site_phone || ''}`}
              </Text>
            </View>
          )}

          {/* Rental notice card removed (#1840) */}

          {/* Audit log section (staff only) */}
          {!isCustomer && currentUser && auditLogs.length > 0 && (
            <View className="bg-white rounded-2xl p-4 shadow-sm mb-3">
              <Text className="text-base font-black text-black mb-3">操作日志</Text>
              <View className="max-h-48 overflow-y-auto" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                {auditLogs.map((log, i) => (
                  <View key={log.id || i} className="flex gap-2 items-center py-1.5 px-2 bg-gray-50 rounded text-xs">
                    <Text className="text-gray-400 w-28 flex-shrink-0">{formatBeijingDateTimeShort(log.created_at)}</Text>
                    <View className="px-1.5 py-0.5 rounded bg-white text-gray-600 font-medium">
                      {{'CREATE': '创建', 'UPDATE': '编辑', 'DELETE': '删除', 'SHIP': '发货', 'RECEIVE': '收货', 'RETURN': '归还', 'INSPECT': '验收'}[log.action] || log.action}
                    </View>
                    <Text className="text-gray-400">{log.actor_name || ''}</Text>
                  </View>
                ))}
              </View>
            </View>
          )}

        </View>
      </ScrollView>

      {/* Floating cart icon — high zIndex above the native ScrollView layer
          (weapp: native scroll component can cover subsequent fixed views)
          #2962: 员工身份不渲染（购物车属顾客域）。 */}
      {!isStaff && (
      <View
        data-testid="detail-cart-entry"
        onClick={() => navigate('/cart')}
        className={`fixed bottom-24 right-4 text-white p-3 rounded-full shadow-lg ${cartBouncing ? 'scale-125' : ''}`}
        style={{ transition: 'transform 0.3s ease-in-out', zIndex: 10004, backgroundColor: '#002140' }}
      >
        <Text className="text-xl">🛒</Text>
        {cartItemCount > 0 && (
          <Text className="absolute -top-1 -right-1 bg-red-500 text-white text-xs w-5 h-5 rounded-full flex items-center justify-center font-bold">
            {cartItemCount}
          </Text>
        )}
      </View>
      )}

      {/* Bottom panel */}
      <View className="border-t border-zinc-100 p-4 flex flex-col z-50 shadow-2xl" style={{ backgroundColor: '#FDF4E7', gap: 8 }}>
        {isRentable && canShop ? (
          <>
            <View className="flex w-full" style={{ gap: 12 }}>
              <View
                onClick={handleAddToCart}
                className={'flex-1 h-12 rounded-full shadow-sm flex items-center justify-center' + (isInCart ? ' opacity-60' : '')}
                style={{ background: isInCart ? '#9CA3AF' : 'linear-gradient(135deg, #E2B07E, #C98E54)' }}
              >
                <Text className="text-white font-black text-base">{isInCart ? '已加入购物车' : '加入购物车'}</Text>
              </View>
              <View
                onClick={handleRentNow}
                className="flex-1 h-12 rounded-full shadow-sm flex items-center justify-center"
                style={{ background: 'linear-gradient(135deg, #FA5E3C, #E63917)' }}
              >
                <Text className="text-white font-black text-base">立即租赁</Text>
              </View>
            </View>
          </>
        ) : isRentable ? (
          // 乐器可租但当前角色非顾客（员工）——显示可租提示而非"不可租赁"
          <View className="p-3 bg-green-50 rounded-lg text-center">
            <Text className="block text-green-700 font-bold">乐器可租赁</Text>
            <Text className="block text-gray-400 mt-1">当前乐器可供租赁</Text>
          </View>
        ) : activeOrder ? (
          activeOrder.order_status === 'in_lease' ? (
            <View className="p-3 bg-green-50 rounded-lg" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <Text className="text-green-700 font-medium">租赁中</Text>
              <Text className="text-gray-500 text-sm">
                租期：{formatBeijingDate(activeOrder.start_date)} 至 {formatBeijingDate(activeOrder.end_date)}
              </Text>
              {activeOrder.end_date && new Date(activeOrder.end_date) < new Date() && (
                <Text className="text-red-600 font-bold">
                  超期 {calculateDays(new Date(activeOrder.end_date), new Date())} 天
                </Text>
              )}
              {isCustomer && (
              <View
                onClick={() => navigate(`/return?order_id=${activeOrder.order_id}&instrument=${id}`)}
                className="w-full py-2 bg-orange-500 text-white rounded-lg font-medium text-center"
              >
                <Text>归还乐器</Text>
              </View>
              )}
            </View>
          ) : activeOrder.order_status === 'returning' ? (
            <View className="p-3 bg-orange-50 rounded-lg" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <Text className="text-orange-700 font-medium">归还中</Text>
              <Text className="text-gray-500 text-sm">该乐器正在归还流程中</Text>
              <Text className="text-gray-500 text-sm">
                租期：{formatBeijingDate(activeOrder.start_date)} 至 {formatBeijingDate(activeOrder.end_date)}
              </Text>
              {activeOrder.deposit_refunded && (
                <Text className="text-green-600 text-sm mt-1">押金已退还</Text>
              )}
            </View>
          ) : activeOrder.order_status === 'reserved' && activeOrder.is_mine ? (
            // #2352 F1: 本人未支付订单——给出「继续支付」入口，避免只剩「已预约」让人误解
            <View className="p-3 bg-blue-50 rounded-lg" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <Text className="text-blue-700 font-medium">待支付</Text>
              <Text className="text-gray-500 text-sm">
                租期：{formatBeijingDate(activeOrder.start_date)} 至 {formatBeijingDate(activeOrder.end_date)}
              </Text>
              <Text className="text-red-500 text-xs">{pendingOrderHint(activeOrder.payment_deadline)}</Text>
              <View
                onClick={() => navigate(`/payment?type=rent&id=${activeOrder.order_id}`)}
                style={{ width: '100%', paddingTop: 10, paddingBottom: 10, backgroundColor: '#B98E5F', color: '#fff', borderRadius: 8, fontWeight: 700, textAlign: 'center' }}
              >
                <Text style={{ color: '#fff', fontWeight: 700 }}>继续评测 / 去支付</Text>
              </View>
            </View>
          ) : ['reserved', 'pending', 'paid', 'pending_shipment'].includes(activeOrder.order_status) ? (
            <View className="p-3 bg-blue-50 rounded-lg" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <Text className="text-blue-700 font-medium">已预约</Text>
              <Text className="text-gray-500 text-sm">
                租期：{formatBeijingDate(activeOrder.start_date)} 至 {formatBeijingDate(activeOrder.end_date)}
              </Text>
            </View>
          ) : ['in_transit', 'shipped'].includes(activeOrder.order_status) ? (
            <View className="p-3 bg-cyan-50 rounded-lg text-center" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <Text className="text-cyan-700 font-medium">乐器物流中</Text>
              <Text className="text-gray-500 text-sm">该乐器正在运输途中</Text>
              {currentUser?.id === activeOrder?.user_id && (
                <View
                  onClick={() => navigate(`/receive?order_id=${activeOrder.order_id}&instrument=${id}`)}
                  className="w-full py-3 bg-green-500 text-white rounded-lg font-medium mt-2 text-center"
                >
                  <Text>确认收货</Text>
                </View>
              )}
            </View>
          ) : activeOrder.order_status === 'expired' ? (
            <View className="p-3 bg-red-50 rounded-lg" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <Text className="text-red-700 font-medium">已超期</Text>
              <Text className="text-gray-500 text-sm">
                租期：{formatBeijingDate(activeOrder.start_date)} 至 {formatBeijingDate(activeOrder.end_date)}
              </Text>
              {activeOrder.end_date && (
                <Text className="text-red-600 font-bold">
                  超期 {calculateDays(new Date(activeOrder.end_date), new Date())} 天
                </Text>
              )}
              {isCustomer && (
                <View
                  onClick={() => navigate(`/return?order_id=${activeOrder.order_id}&instrument=${id}`)}
                  className="w-full py-2 bg-orange-500 text-white rounded-lg font-medium text-center"
                >
                  <Text>归还乐器</Text>
                </View>
              )}
            </View>
          ) : (
            <View className="p-3 bg-cyan-50 rounded-lg text-center" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <Text className="text-cyan-700 font-medium">乐器物流中</Text>
              <Text className="text-gray-500 text-sm">该乐器正在运输途中</Text>
              {currentUser?.id === activeOrder?.user_id && (
                <View
                  onClick={() => navigate(`/receive?order_id=${activeOrder.order_id}&instrument=${id}`)}
                  className="w-full py-3 bg-green-500 text-white rounded-lg font-medium mt-2 text-center"
                >
                  <Text>确认收货</Text>
                </View>
              )}
            </View>
          )
        ) : (
          <View className="p-3 bg-gray-100 rounded-lg text-center">
            <Text className="block text-gray-500 font-bold">该乐器目前不可租赁</Text>
            <Text className="block text-gray-400 mt-1">乐器已被预约，暂时无法租赁</Text>
          </View>
        )}
      </View>

      {/* Fullscreen image/video overlay */}
      {fullscreenImage && (
        <View className="fixed inset-0 bg-black z-50 flex items-center justify-center" onClick={() => setFullscreenImage(null)}>
          {liveVideo && fullscreenImage === liveVideo.url ? (
            <Video src={liveVideo.url} poster={liveVideo.thumb_url} controls className="w-full" style={{ maxHeight: '100%' }} />
          ) : (
            <Image src={fullscreenImage} className="max-w-full max-h-full object-contain" />
          )}
        </View>
      )}
    </View>
  )
}
