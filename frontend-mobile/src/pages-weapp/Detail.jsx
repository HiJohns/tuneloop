import { useState, useEffect, useCallback, useRef } from 'react'
import { formatCents } from '../utils/money'
import Taro, { useDidShow } from '@tarojs/taro'
import { View, Text, Image, ScrollView, Video } from '@tarojs/components'
import TerminalState from '../components/TerminalState'
import { apiFetch, getCartKey, getToken, resolveLogin } from '../services/api'
import { dialog, env, getSafeAreaBottomInset, getWindowSize, previewImage, session, storage } from '../platform'
import { isStaffRole } from '../utils/role'
import { formatBeijingDate, formatBeijingDateTimeShort } from '../utils/format'
import { calculateDays } from '../utils/daycalc'
import { t } from '../i18n'
import { pendingOrderHint } from '../utils/pendingOrder.mjs'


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
  const instance = Taro.getCurrentInstance()
  const routerParams = instance.router?.params || {}
  const idRaw = routerParams.id || ''
  // #3395：与 H5 同口径归一化，缺参不取数。
  const id = (idRaw === 'null' || idRaw === 'undefined') ? '' : idRaw
  const nav = (url) => { Taro.navigateTo({ url }) }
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
  const safeBottom = getSafeAreaBottomInset()
  const isRentable = instrument?.stock_status === 'available'
  const isCustomer = !currentUser || currentUser?.role === 'USER'
  // #2962：员工身份（isStaffRole）不显示加购按钮与浮动购物车入口（与 H5 详情页同构）。
  const isStaff = isStaffRole()
  const canShop = isRentable && isCustomer && !isStaff
  const baseUrl = env.apiBaseUrl
  const fixImg = (url) => url && !url.startsWith('http') && !url.startsWith('data:') ? baseUrl.replace(/\/api$/, '') + url : url
  const dailyRent = pricingV2?.base_daily_rate || 0
  const deposit = instrument?.deposit || pricingV2?.deposit || 0
  const liveVideo = displayMedia?.video || (instrument?.video ? { url: instrument.video } : null)
  const overdueDailyFee = pricingV2?.overdue_daily_fee || dailyRent || 0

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
      nav('/pages-weapp/cart/index')
      return
    }
    // #1657: guard against tapping add-to-cart before instrument/pricing data
    // loads — otherwise the snapshot gets empty cover_image/name/daily_rent.
    if (!instrument?.id || !pricingV2) {
      dialog.toast('乐器信息加载中，请稍候')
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
        shipping_fee: pricingV2?.shipping_fee || 0,
        pricing_v2: pricingV2 ? { base_daily_rate: pricingV2.base_daily_rate, tiers: pricingV2.tiers } : null,
        rent_qty: 30,
      })
      storage.setJSON(getCartKey(), cartData)
      setCartBouncing(true)
      setTimeout(() => setCartBouncing(false), 600)
    } catch {}
  }

  const fetchData = useCallback(async () => {
    // #3395：缺参不发任何业务请求；mount 与 useDidShow 共用此守卫。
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
  }, [id, baseUrl])

  useEffect(() => {
    fetchData()
  }, [fetchData])

  // 页面栈返回（归还/支付等流程 navigateBack 回详情旧实例）不重新 mount——
  // 重新拉取 instrument/activeOrder，避免库存状态 stale（#1665 教训：
  // 乐器已归还 available 但详情仍显示不可租赁）。
  useDidShow(() => {
    fetchData()
  })

  const bannerImagesSource = Array.isArray(displayMedia?.images) && displayMedia.images.length > 0
    ? displayMedia.images.map(i => ({
        url: fixImg(i.url)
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
    return <View style={{ padding: 16 }}>加载中...</View>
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
    <View style={{ height: '100vh', display: 'flex', flexDirection: 'column', backgroundColor: '#FDFBF7' }}>
      {/* Top bar removed — native navigation bar shows 乐器详情 title (#1511) */}

      <ScrollView style={{ width: '100%', flex: '1 1 0%', minHeight: 0, overflowY: 'scroll' }} scrollY scrollWithAnimation showScrollbar={false}>
        {/* Banner carousel */}
        <View style={{ width: '100%', overflow: 'hidden' }}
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
          <View style={{ width: '100%', overflow: 'hidden', height: Math.round(getWindowSize().width * 4 / 3) }}>
            <View style={{ display: 'flex', flexDirection: 'row', height: '100%', width: `${(bannerImages.length + 2) * 100}%`, transform: `translateX(-${(currentBanner + 1) * (100 / (bannerImages.length + 2))}%)`, transition: jumpReset ? 'none' : 'transform 0.5s ease-in-out' }}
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
                <View key="clone-last" style={{ height: '100%', width: `${100 / (bannerImages.length + 2)}%` }}>
                  <Image src={bannerImages[bannerImages.length - 1].url || bannerImages[bannerImages.length - 1]} style={{ width: '100%', height: '100%' }}
                    onClick={() => { try { previewImage({ urls: bannerImages.map(im => im.url || im).filter(Boolean), current: bannerImages[bannerImages.length - 1].url || bannerImages[bannerImages.length - 1] }) } catch {} }} />
                </View>
              )}
              {bannerImages.map((img, i) => (
                <View key={i} style={{ height: '100%', width: `${100 / (bannerImages.length + 2)}%` }}>
                  <Image src={img.url || img} style={{ width: '100%', height: '100%' }}
                    onClick={() => { try { previewImage({ urls: bannerImages.map(im => im.url || im).filter(Boolean), current: img.url || img }) } catch {} }} />
                </View>
              ))}
              {bannerImages.length > 0 && (
                <View key="clone-first" style={{ height: '100%', width: `${100 / (bannerImages.length + 2)}%` }}>
                  <Image src={bannerImages[0].url || bannerImages[0]} style={{ width: '100%', height: '100%' }}
                    onClick={() => { try { previewImage({ urls: bannerImages.map(im => im.url || im).filter(Boolean), current: bannerImages[0].url || bannerImages[0] }) } catch {} }} />
                </View>
              )}
            </View>
          </View>
          <View style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', paddingBottom: 12, backgroundColor: '#FDF4E7' }}>
            {bannerImages.map((_, i) => (
              <View key={i} style={{
                width: i === currentBanner ? 12 : 6, height: 6, borderRadius: 999,
                backgroundColor: i === currentBanner ? '#915F38' : 'rgba(0,0,0,0.15)', marginLeft: i === 0 ? 0 : 6,
              }} />
            ))}
          </View>
        </View>
        <View style={{ paddingLeft: 16, paddingRight: 16, marginTop: 16, paddingBottom: 16 }}>
          {/* Card A: Instrument info + deposit */}
          <View style={{ backgroundColor: '#fff', borderRadius: 16, padding: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', display: 'flex', flexDirection: 'column', marginBottom: 12 }}>
            {/* #1842: 标题独占整行（单行省略）——押金不再与标题同行，杜绝长标题交叠 */}
            {/* #2967: detail-title 仅作测试锚点；标题样式（nowrap+ellipsis 单行省略）保持 #1842 契约 */}
            <Text data-testid="detail-title" style={{ display: 'block', width: '100%', fontSize: 24, fontWeight: '900', color: '#000', letterSpacing: '0.025em', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{instrument.name || instrument.sn}</Text>
            <View style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginTop: 10, width: '100%' }}>
              <View style={{ display: 'flex', alignItems: 'center', flexShrink: 1, minWidth: 0 }}>
                {levelName && (
                  <View style={{ backgroundColor: levelBg, color: '#fff', fontSize: 10, fontWeight: '900', padding: '2px 10px', borderRadius: 999, boxShadow: '0 1px 2px rgba(0,0,0,0.05)', marginRight: 12, flexShrink: 0 }}>
                    {levelName}
                  </View>
                )}
                <Text style={{ color: '#C21838', fontSize: 16, letterSpacing: '-0.025em', whiteSpace: 'nowrap' }}>
                  日租 ¥{formatCents(Number(dailyRent || 0))}/日
                </Text>
              </View>
              <View style={{ flexShrink: 0, whiteSpace: 'nowrap', textAlign: 'right', marginLeft: 8 }}>
                <Text style={{ color: '#C21838', fontSize: 16, letterSpacing: '-0.025em' }}>
                  押金 ¥{formatCents((deposit || 0))} <Text style={{ color: '#a1a1aa', fontWeight: '400' }}>❯</Text>
                </Text>
              </View>
            </View>
            {/* #2967: 识别码全文只读行（内联样式：weapp 不依赖 Tailwind 任意值/变体类） */}
            <View style={{ display: 'flex', alignItems: 'flex-start', marginTop: 8, gap: 8 }}>
              <Text style={{ fontSize: 12, color: '#71717a', fontWeight: 700, flexShrink: 0 }}>识别码</Text>
              <Text data-testid="detail-sn" style={{ fontSize: 12, color: '#71717a', fontWeight: 700, flex: 1, minWidth: 0, whiteSpace: 'normal', wordBreak: 'break-all' }}>
                {instrument.sn || '—'}
              </Text>
            </View>
            <View style={{ borderTop: '1px solid #f4f4f5', paddingTop: 12, marginTop: 12, display: 'flex', flexDirection: 'column', fontSize: 12, color: '#71717a', fontWeight: '700' }}>
              <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <View style={{ display: 'flex', alignItems: 'center', flexShrink: 1, minWidth: 0 }}><Text style={{ marginRight: 4 }}>🏠</Text><Text>{instrument.site_name || '暂无网点'}</Text></View>
                <View style={{ display: 'flex', alignItems: 'center', flexShrink: 0 }}><Text style={{ marginRight: 4 }}>📞</Text><Text>{instrument.site_phone || ''}</Text></View>
              </View>
              <View style={{ display: 'flex', alignItems: 'center', marginTop: 6 }}><Text style={{ marginRight: 4 }}>📍</Text><Text style={{ flex: 1 }}>{instrument.site_address || '暂无地址'}</Text></View>
            </View>
          </View>

          {/* Video player */}
          {liveVideo && (
            <View style={{ marginBottom: 12 }}>
              <Video
                src={fixImg(liveVideo.url)}
                poster={fixImg(liveVideo.thumb_url || '')}
                controls
                style={{ width: '100%', borderRadius: 16, maxHeight: 400 }}
              />
            </View>
          )}

          {/* Poster image */}
          {instrument?.poster && (
            <View style={{ marginBottom: 12 }}>
              <Image
                src={fixImg(instrument.poster)}
                style={{ width: '100%', borderRadius: 16, maxWidth: 750 }}
                mode="widthFix"
              />
            </View>
          )}

          {/* Card C: Specifications & properties */}
          <View style={{ backgroundColor: '#fff', borderRadius: 16, padding: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', marginBottom: 12 }}>
            <Text style={{ fontSize: 16, fontWeight: '900', color: '#000', marginBottom: 8 }}>规格参数</Text>
            {instrument.properties && typeof instrument.properties === 'object' ? (
              Object.entries(instrument.properties).map(([key, vals]) => (
                <View key={key} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
                  <Text style={{ fontSize: 14, fontWeight: '700', color: '#52525b' }}>{key}</Text>
                  <Text style={{ fontSize: 14, color: '#a1a1aa' }}>
                    {(Array.isArray(vals) ? vals : [vals]).join(', ') || '-'}
                  </Text>
                </View>
              ))
            ) : (
              <Text style={{ fontSize: 14, color: '#a1a1aa' }}>暂无规格参数</Text>
            )}
          </View>

          {/* Pricing V2 tiers */}
          {isRentable && pricingV2?.tiers?.length > 0 && (
            <View style={{ backgroundColor: '#fff', borderRadius: 16, padding: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', marginBottom: 12 }}>
              <Text style={{ fontSize: 16, fontWeight: '900', color: '#000', marginBottom: 8 }}>定价策略</Text>
              {pricingV2.tiers.map((tier, i) => {
                const prevMax = i > 0 ? pricingV2.tiers[i - 1].days_max : 0
                const range = tier.days_max > 0 ? `${prevMax + 1}-${tier.days_max}天` : `${prevMax + 1}天以上`
                return (
                  <View key={i} style={{ display: 'flex', justifyContent: 'space-between', marginBottom: 8 }}>
                    <Text style={{ color: '#71717a', fontSize: 14 }}>{range}</Text>
                    <Text style={{ fontWeight: '700', color: '#000', fontSize: 14 }}>¥{formatCents((Math.round(tier.daily_rate) || 0))}/天</Text>
                  </View>
                )
              })}
              {(pricingV2.deposit > 0 || pricingV2.shipping_fee > 0) && (
                <View style={{ borderTop: '1px solid #f4f4f5', paddingTop: 8, marginTop: 4 }}>
                  {pricingV2.deposit > 0 && (
                    <View style={{ display: 'flex', justifyContent: 'space-between', marginBottom: 4 }}>
                      <Text style={{ color: '#71717a', fontSize: 14 }}>押金</Text>
                      <Text style={{ color: '#000', fontSize: 14 }}>¥{formatCents((pricingV2.deposit || 0))}</Text>
                    </View>
                  )}
                  {pricingV2.shipping_fee > 0 && (
                    <View style={{ display: 'flex', justifyContent: 'space-between', marginBottom: 4 }}>
                      <Text style={{ color: '#71717a', fontSize: 14 }}>物流费</Text>
                      <Text style={{ fontWeight: '700', color: '#000', fontSize: 14 }}>¥{formatCents((pricingV2.shipping_fee || 0))}</Text>
                    </View>
                  )}
                </View>
              )}
              <View style={{ borderTop: '1px solid #f4f4f5', paddingTop: 8, marginTop: 4 }}>
                <View style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <Text style={{ color: '#71717a', fontSize: 14 }}>合计金额</Text>
                  <Text style={{ color: '#000', fontWeight: '700', fontSize: 14 }}>预付全款租金 + 固定押金 + 往返运费</Text>
                </View>
              </View>
              <View style={{ borderTop: '1px solid #f4f4f5', paddingTop: 8, marginTop: 4 }}>
                <Text style={{ fontSize: 12, color: '#ea580c', fontWeight: '500' }}>
                  ⚠️ 逾期后每日自动扣款 ¥{formatCents((overdueDailyFee || 0))}/日；押金归还质检通过后退还
                </Text>
              </View>
            </View>
          )}

          {/* Rent-to-own (#1863) */}
          {isRentable && instrument?.rent_to_own?.enabled !== false && (
            <View style={{ backgroundColor: '#fff', borderRadius: 16, padding: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', marginBottom: 12 }}>
              <View style={{ display: 'flex', alignItems: 'center' }}>
                <Text>🎁</Text>
                <Text style={{ fontWeight: '700', fontSize: 14, color: '#6b21a8', marginLeft: 4 }}>租购转化</Text>
              </View>
              <Text style={{ color: '#9333ea', fontSize: 14, marginTop: 4, fontWeight: '700' }}>
                {instrument?.rent_to_own?.content || `如需购买此乐器，请联系商户${instrument?.site_phone || ''}`}
              </Text>
            </View>
          )}

          {/* Rental notice card removed (#1840) */}

          {/* Audit log section (staff only) */}
          {!isCustomer && currentUser && auditLogs.length > 0 && (
            <View style={{ backgroundColor: '#fff', borderRadius: 16, padding: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', marginBottom: 12 }}>
              <Text style={{ fontSize: 16, fontWeight: '900', color: '#000', marginBottom: 12 }}>操作日志</Text>
              <View style={{ maxHeight: 192, overflowY: 'auto' }}>
                {auditLogs.map((log, i) => (
                  <View key={log.id || i} style={{ display: 'flex', alignItems: 'center', padding: '6px 8px', backgroundColor: '#f9fafb', borderRadius: 4, fontSize: 12, marginBottom: 8 }}>
                    <Text style={{ color: '#9ca3af', width: 112, flexShrink: 0 }}>{formatBeijingDateTimeShort(log.created_at)}</Text>
                    <View style={{ padding: '2px 6px', borderRadius: 4, backgroundColor: '#fff', color: '#4b5563', fontWeight: '500', marginRight: 8 }}>
                      {{'CREATE': '创建', 'UPDATE': '编辑', 'DELETE': '删除', 'SHIP': '发货', 'RECEIVE': '收货', 'RETURN': '归还', 'INSPECT': '验收'}[log.action] || log.action}
                    </View>
                    <Text style={{ color: '#9ca3af' }}>{log.actor_name || ''}</Text>
                  </View>
                ))}
              </View>
            </View>
          )}

        </View>
      </ScrollView>

      {/* Floating cart icon — #2962：员工身份不渲染（购物车属顾客域）。 */}
      {!isStaff && (
      <View data-testid="detail-cart-entry" onClick={() => nav('/pages-weapp/cart/index')} style={{ position: 'fixed', bottom: 96 + safeBottom, right: 16, backgroundColor: '#002140', color: '#fff', padding: 12, borderRadius: 999, boxShadow: '0 4px 6px -1px rgba(0,0,0,0.1)', zIndex: 51, transform: cartBouncing ? 'scale(1.25)' : 'scale(1)', transition: 'transform 0.3s ease-in-out' }}>
        <Text style={{ fontSize: 20 }}>🛒</Text>
        {cartItemCount > 0 && (
          <Text style={{ position: 'absolute', top: -4, right: -4, backgroundColor: '#ef4444', color: '#fff', fontSize: 12, width: 20, height: 20, borderRadius: 999, display: 'flex', alignItems: 'center', justifyContent: 'center', fontWeight: '700' }}>
            {cartItemCount}
          </Text>
        )}
      </View>
      )}

      {/* Bottom panel */}
      <View data-testid="detail-bottom-panel" style={{ backgroundColor: '#FDF4E7', borderTop: '1px solid #f4f4f5', padding: 16, paddingBottom: 16 + safeBottom, display: 'flex', flexDirection: 'column', zIndex: 50, boxShadow: '0 -4px 6px -1px rgba(0,0,0,0.1)' }}>
        {isRentable && canShop ? (
          <>
            <View style={{ display: 'flex', width: '100%' }}>
              <View
                onClick={handleAddToCart}                style={{ flex: '1 1 0%', height: 48, borderRadius: 999, boxShadow: '0 1px 2px rgba(0,0,0,0.05)', display: 'flex', alignItems: 'center', justifyContent: 'center', background: isInCart ? '#9CA3AF' : 'linear-gradient(135deg, #E2B07E, #C98E54)', marginRight: 12, opacity: isInCart ? 0.6 : 1 }}
              >
                <Text style={{ color: '#fff', fontWeight: '900', fontSize: 16 }}>{isInCart ? '已加入购物车' : '加入购物车'}</Text>
              </View>
              <View
                onClick={async () => {
                  const token = getToken()
                  let role = ''
                  try {
                    if (token) {
                      const payload = JSON.parse(atob(token.split('.')[1]))
                      role = payload.role || ''
                    }
                  } catch {}
                  if (!token || role === 'GUEST') {
                    session.setItem('post_auth_redirect', `/pages-weapp/detail/index?id=${id}`)
                    const ok = await resolveLogin('checkout')
                    if (ok) nav(`/pages-weapp/checkout/index?id=${id}`)
                    return
                  }
                  nav(`/pages-weapp/checkout/index?id=${id}`)
                }}
                style={{ flex: '1 1 0%', height: 48, borderRadius: 999, boxShadow: '0 1px 2px rgba(0,0,0,0.05)', display: 'flex', alignItems: 'center', justifyContent: 'center', background: 'linear-gradient(135deg, #FA5E3C, #E63917)' }}
              >
                <Text style={{ color: '#fff', fontWeight: '900', fontSize: 16 }}>立即租赁</Text>
              </View>
            </View>
          </>
        ) : isRentable ? (
          // 乐器可租但当前角色非顾客（员工/未登录顾客例外已在上分支）——显示可租提示而非"不可租赁"
          <View style={{ padding: 12, backgroundColor: '#f0fdf4', borderRadius: 8, textAlign: 'center' }}>
            <Text style={{ color: '#15803d', fontWeight: '700', fontSize: 15, display: 'block' }}>乐器可租赁</Text>
            <Text style={{ color: '#9ca3af', fontSize: 13, marginTop: 4, display: 'block' }}>当前乐器可供租赁</Text>
          </View>
        ) : activeOrder ? (
          activeOrder.order_status === 'in_lease' ? (
            <View style={{ padding: 12, backgroundColor: '#f0fdf4', borderRadius: 8, marginBottom: 8 }}>
              <Text style={{ color: '#15803d', fontWeight: '500' }}>租赁中</Text>
              <Text style={{ color: '#6b7280', fontSize: 14 }}>
                租期：{formatBeijingDate(activeOrder.start_date)} 至 {formatBeijingDate(activeOrder.end_date)}
              </Text>
              {activeOrder.end_date && new Date(activeOrder.end_date) < new Date() && (
                <Text style={{ color: '#dc2626', fontWeight: '700' }}>
                  超期 {calculateDays(new Date(activeOrder.end_date), new Date())} 天
                </Text>
              )}
              {isCustomer && (
              <View
                onClick={() => nav(`/pages-weapp/return-confirm/index?order_id=${activeOrder.order_id}&instrument=${id}`)}
                style={{ width: '100%', paddingTop: 8, paddingBottom: 8, backgroundColor: '#f97316', color: '#fff', borderRadius: 8, fontWeight: '500', textAlign: 'center', marginTop: 8 }}
              >
                <Text>归还乐器</Text>
              </View>
              )}
            </View>
          ) : activeOrder.order_status === 'returning' ? (
            <View style={{ padding: 12, backgroundColor: '#fff7ed', borderRadius: 8, marginBottom: 8 }}>
              <Text style={{ color: '#c2410c', fontWeight: '500' }}>归还中</Text>
              <Text style={{ color: '#6b7280', fontSize: 14 }}>该乐器正在归还流程中</Text>
              <Text style={{ color: '#6b7280', fontSize: 14 }}>
                租期：{formatBeijingDate(activeOrder.start_date)} 至 {formatBeijingDate(activeOrder.end_date)}
              </Text>
              {activeOrder.deposit_refunded && (
                <Text style={{ color: '#16a34a', fontSize: 14, marginTop: 4 }}>押金已退还</Text>
              )}
            </View>
          ) : activeOrder.order_status === 'reserved' && activeOrder.is_mine ? (
            // #2352 F1: 本人未支付订单——给出「继续支付」入口（weapp 走完整页面路径）
            <View style={{ padding: 12, backgroundColor: '#eff6ff', borderRadius: 8, marginBottom: 8 }}>
              <Text style={{ color: '#1d4ed8', fontWeight: '500' }}>{t('待支付')}</Text>
              <Text style={{ color: '#6b7280', fontSize: 14 }}>
                租期：{formatBeijingDate(activeOrder.start_date)} 至 {formatBeijingDate(activeOrder.end_date)}
              </Text>
              <Text style={{ color: '#ef4444', fontSize: 12, marginTop: 4, display: 'block' }}>{pendingOrderHint(activeOrder.payment_deadline)}</Text>
              <View
                onClick={() => nav(`/pages-weapp/payment/index?type=rent&id=${activeOrder.order_id}`)}
                style={{ width: '100%', height: 44, marginTop: 8, display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#B98E5F', color: '#fff', borderRadius: 8 }}
              >
                <Text style={{ color: '#fff', fontWeight: '700' }}>{t('继续评测 / 去支付')}</Text>
              </View>
            </View>
          ) : ['reserved', 'pending', 'paid', 'pending_shipment'].includes(activeOrder.order_status) ? (
            <View style={{ padding: 12, backgroundColor: '#eff6ff', borderRadius: 8, marginBottom: 8 }}>
              <Text style={{ color: '#1d4ed8', fontWeight: '500' }}>已预约</Text>
              <Text style={{ color: '#6b7280', fontSize: 14 }}>
                租期：{formatBeijingDate(activeOrder.start_date)} 至 {formatBeijingDate(activeOrder.end_date)}
              </Text>
            </View>
          ) : ['in_transit', 'shipped'].includes(activeOrder.order_status) ? (
            <View style={{ padding: 12, backgroundColor: '#ecfeff', borderRadius: 8, marginBottom: 8, textAlign: 'center' }}>
              <Text style={{ color: '#0e7490', fontWeight: '500' }}>乐器物流中</Text>
              <Text style={{ color: '#6b7280', fontSize: 14 }}>该乐器正在运输途中</Text>
              {currentUser?.id === activeOrder?.user_id && (
                <View
                  onClick={() => nav(`/pages-weapp/receive-confirm/index?order_id=${activeOrder.order_id}&instrument=${id}`)}
                  style={{ width: '100%', paddingTop: 12, paddingBottom: 12, backgroundColor: '#22c55e', color: '#fff', borderRadius: 8, fontWeight: '500', marginTop: 8, textAlign: 'center' }}
                >
                  <Text>确认收货</Text>
                </View>
              )}
            </View>
          ) : activeOrder.order_status === 'expired' ? (
            <View style={{ padding: 12, backgroundColor: '#fef2f2', borderRadius: 8, marginBottom: 8 }}>
              <Text style={{ color: '#dc2626', fontWeight: '500' }}>已超期</Text>
              <Text style={{ color: '#6b7280', fontSize: 14 }}>
                租期：{formatBeijingDate(activeOrder.start_date)} 至 {formatBeijingDate(activeOrder.end_date)}
              </Text>
              {activeOrder.end_date && (
                <Text style={{ color: '#dc2626', fontWeight: '700' }}>
                  超期 {calculateDays(new Date(activeOrder.end_date), new Date())} 天
                </Text>
              )}
              {isCustomer && (
                <View
                  onClick={() => nav(`/pages-weapp/return-confirm/index?order_id=${activeOrder.order_id}&instrument=${id}`)}
                  style={{ width: '100%', paddingTop: 8, paddingBottom: 8, backgroundColor: '#f97316', color: '#fff', borderRadius: 8, fontWeight: '500', textAlign: 'center', marginTop: 8 }}
                >
                  <Text>归还乐器</Text>
                </View>
              )}
            </View>
          ) : (
            <View style={{ padding: 12, backgroundColor: '#ecfeff', borderRadius: 8, marginBottom: 8, textAlign: 'center' }}>
              <Text style={{ color: '#0e7490', fontWeight: '500' }}>乐器物流中</Text>
              <Text style={{ color: '#6b7280', fontSize: 14 }}>该乐器正在运输途中</Text>
              {currentUser?.id === activeOrder?.user_id && (
                <View
                  onClick={() => nav(`/pages-weapp/receive-confirm/index?order_id=${activeOrder.order_id}&instrument=${id}`)}
                  style={{ width: '100%', paddingTop: 12, paddingBottom: 12, backgroundColor: '#22c55e', color: '#fff', borderRadius: 8, fontWeight: '500', marginTop: 8, textAlign: 'center' }}
                >
                  <Text>确认收货</Text>
                </View>
              )}
            </View>
          )
        ) : (
          <View style={{ padding: 12, backgroundColor: '#f3f4f6', borderRadius: 8, textAlign: 'center' }}>
            <Text style={{ color: '#6b7280', fontWeight: '700', fontSize: 15, display: 'block' }}>该乐器目前不可租赁</Text>
            <Text style={{ color: '#9ca3af', fontSize: 13, marginTop: 4, display: 'block' }}>乐器已被预约，暂时无法租赁</Text>
          </View>
        )}
      </View>

      {/* Fullscreen image/video overlay */}
      {fullscreenImage && (
        <View style={{ position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, backgroundColor: '#000', zIndex: 50, display: 'flex', alignItems: 'center', justifyContent: 'center' }} onClick={() => setFullscreenImage(null)}>
          {liveVideo && fullscreenImage === liveVideo.url ? (
            <Video src={fixImg(liveVideo.url)} poster={fixImg(liveVideo.thumb_url)} controls style={{ width: '100%', maxHeight: '100%' }} />
          ) : (
            <Image src={fixImg(fullscreenImage)} style={{ maxWidth: '100%', maxHeight: '100%' }} mode="aspectFit" />
          )}
        </View>
      )}

    </View>
  )
}
