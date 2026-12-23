import { useState, useEffect, useMemo } from 'react'
import { formatCents } from '../utils/money'
import Taro from '@tarojs/taro'
import { View, Text, Image, Button, ScrollView, Input, Picker } from '@tarojs/components'
import { apiFetch, getToken, redirectToLogin, addressesApi, ordersApi, guarantorsApi, getCartKey , resolveErrorMessage } from '../services/api'
import dayjs from 'dayjs'
import { dialog, env, session, storage, eventBus, toWeappRoute, getSafeAreaBottomInset } from '../platform'
import { getAppConfig } from '../platform/init'
import { resolvePostOrderRoute, resolveAssessmentEnabled } from '../utils/creditFlow.mjs'
import { rentDaysInputState, rentDaysCommitState, rentDaysStepState } from '../utils/rentDays.mjs'
import { addressValidationMessage, saveCheckoutAddress } from '../utils/addressFlow.mjs'
import { CHECKOUT_SNAPSHOT_KEY, resolveCheckoutItems } from '../utils/checkoutSelection.mjs'
import { calculateDays, calculateEndDate } from '../utils/daycalc'
import { formatBeijingDate } from '../utils/format'
import regions from '../data/regions.json'
import IdPhotoUploader from '../components/IdPhotoUploader'
import VerifyWarningBar from '../components/VerifyWarningBar'
import { t } from '../i18n'
import { isStaffRole } from '../utils/role'
import { identityGateTarget, identityGateMessage } from '../utils/identityGate'
import { cachePendingOrder } from '../utils/pendingOrderCache'
import { NOTICE_LEGAL, NOTICE_WARNING } from '../utils/noticeStyles.mjs'
import { CHECKOUT_BAR_MIN_CLEARANCE, computeBarClearance } from '../utils/scrollLayout'
import { fetchWaiverEligibility, secondDocVerifiedOf, downloadGuaranteeContractTemplate } from '../utils/depositWaiver'

// #3371：下单页底栏高度运行时测量（同 Home.jsx #2343 口径）；无 selector query
// （smoke/H5/jsdom）一律回落下限，分支不得抛错。
function useBottomBarClearance(selector, fallback, ready) {
  const [clearance, setClearance] = useState(fallback)
  useEffect(() => {
    if (!ready) return
    const measure = () => {
      try {
        const query = Taro.createSelectorQuery && Taro.createSelectorQuery()
        if (!query || !query.select) return
        query.select(selector).boundingClientRect(rect => {
          const next = computeBarClearance({ measuredHeight: rect && rect.height, fallback })
          setClearance(prev => (prev === next ? prev : next))
        }).exec()
      } catch { /* 保持下限（smoke/H5 无 selector query） */ }
    }
    if (Taro.nextTick) Taro.nextTick(measure)
    else measure()
  }, [selector, fallback, ready])
  return clearance
}



// #3005 D1: 40310 时先暂存再询问——「订单已为您暂存」的文案必须与实际缓存结果一致。
// 暂存动作的 owner 是 `utils/pendingOrderCache.js`（Rev 2 D11），本文件不再自带实现。


// #3005: 40310 调用点收敛（同 H5 口径）；weapp 目标统一为完整
// `/pages-weapp/<route>/index`，避免 Taro 兼容层把短路径拼成 /pages/* 而静默失败。
async function handleIdentityGateWeapp(resp, body) {
  const cached = await cachePendingOrder(body)
  const confirmed = await dialog.confirm(identityGateMessage(resp?.message, cached) + '，是否前往完成实名认证？')
  if (confirmed) Taro.navigateTo({ url: `/pages-weapp${identityGateTarget(resp?.data?.reasons)}/index` })
}

const IMG_BASE = env.apiBaseUrl.replace(/\/api$/, '')
const fixImg = (url) => url && !url.startsWith('http') && !url.startsWith('data:') ? IMG_BASE + url : url
const CHECKOUT_DAYS_OPTIONS = { min: 1, max: 730, fallback: 1 }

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

function computeTieredRent(pricingV2, days, baseDailyRate) {
  if (!pricingV2?.tiers?.length) {
    return (pricingV2?.base_daily_rate || baseDailyRate || 0) * days
  }
  let remaining = days
  let total = 0
  let prevMax = 0
  for (const tier of pricingV2.tiers) {
    const tierDays = tier.days_max > 0 ? tier.days_max - prevMax : remaining
    const segDays = Math.min(tierDays, remaining)
    total += segDays * tier.daily_rate
    remaining -= segDays
    prevMax = tier.days_max
    if (remaining <= 0) break
  }
  return total
}

function getItemPricing(item) {
  const pricing = parsePricing(item.pricing)
  const days = item.rent_qty || 1
  const dailyRent = item.daily_rent || pricing[0]?.daily_rent || item.base_daily_rate || 0
  const rent = item.pricing_v2?.tiers?.length
    ? computeTieredRent(item.pricing_v2, days, item.pricing_v2.base_daily_rate || dailyRent)
    : dailyRent * days
  const deposit = item.pricing_v2?.deposit ?? item.deposit ?? pricing[0]?.deposit ?? 0
  const depositReduced = item.pricing_v2?.deposit_reduced ?? null
  return { dailyRent, deposit, depositReduced, rent, shippingFee: item.shipping_fee || pricing[0]?.shipping_fee || 0 }
}

function SingleCheckout({ id, nav, resumePending = '' }) {
  const safeBottom = getSafeAreaBottomInset()
  const [instrument, setInstrument] = useState(null)
  const [pricingV2, setPricingV2] = useState(null)
  const [addresses, setAddresses] = useState([])
  const [loading, setLoading] = useState(true)
  const [submitting, setSubmitting] = useState(false)
  const [user, setUser] = useState(null)
  const [waiver, setWaiver] = useState(null)
  const [selectedAddressId, setSelectedAddressId] = useState('')
  const [useNewAddress, setUseNewAddress] = useState(false)
  const [newAddress, setNewAddress] = useState({ recipient_name: '', phone: '', province: '', city: '', district: '', detail: '', postal_code: '' })
  const [saveAddress, setSaveAddress] = useState(true)
  const [days, setDays] = useState(30)
  const [rentalCalc, setRentalCalc] = useState(null)
  const [rentalCalcLoading, setRentalCalcLoading] = useState(false)
  const [daysInputText, setDaysInputText] = useState('30')

  // #2357（Owner 2026-11-15 改判）：差额押金在确认页用拉杆选择，需 2 位担保人。
  const [depositTierState, setDepositTierState] = useState('full')
  const depositWaived = depositTierState === 'reduced'
  const [guarantors, setGuarantors] = useState([])
  const [selectedGuarantorIds, setSelectedGuarantorIds] = useState([])
  const [showAddGuarantor, setShowAddGuarantor] = useState(false)
  const [newGuarantor, setNewGuarantor] = useState({ name: '', phone: '', company: '', title: '', address: '', id_card_no: '' })
  const [savingGuarantor, setSavingGuarantor] = useState(false)
  // #1782: guarantor ID photo uploads + OCR auto-fill
  const [gPhotoFront, setGPhotoFront] = useState('')
  const [gPhotoBack, setGPhotoBack] = useState('')
  const [gPhotoOther, setGPhotoOther] = useState('')

  // #3371：单件结算走页面级滚动，留白挂在根容器 `paddingBottom` 上（下限 176）。
  const barClearance = useBottomBarClearance(
    '#checkout-single-bar',
    CHECKOUT_BAR_MIN_CLEARANCE.single,
    !loading && !!instrument,
  )

  const provinceNames = regions.map(r => r.name)
  const selectedProv = regions.find(r => r.name === newAddress.province)
  const cityNames = selectedProv ? selectedProv.children.map(c => c.name) : []
  const selectedCity = selectedProv ? selectedProv.children.find(c => c.name === newAddress.city) : null
  const districtNames = selectedCity ? selectedCity.children.map(d => d.name) : []

  const provinceIdx = newAddress.province ? provinceNames.indexOf(newAddress.province) : -1
  const cityIdx = newAddress.city ? cityNames.indexOf(newAddress.city) : -1
  const districtIdx = newAddress.district ? districtNames.indexOf(newAddress.district) : -1

  useEffect(() => {
    const token = getToken()
    if (!token) {
      session.setItem('post_auth_redirect', `/checkout/${id}`)
      redirectToLogin('checkout')
      return
    }

    const loadData = async () => {
      setLoading(true)
      try {
        const [instRes, addrRes] = await Promise.all([
          apiFetch(`${env.apiBaseUrl}/public/instruments/${id}`),
          addressesApi.list(),
        ])
        const instResult = await instRes.json()
        if (instResult.code === 20000) {
          setInstrument(instResult.data)
        }

        let addrList = []
        if (Array.isArray(addrRes)) {
          addrList = addrRes
        } else if (addrRes?.code === 20000) {
          addrList = addrRes.data?.list || []
        }
        const seen = new Set()
        addrList = addrList.filter(addr => {
          const key = JSON.stringify({ n: addr.recipient_name, p: addr.phone, d: addr.detail })
          if (seen.has(key)) return false
          seen.add(key)
          return true
        })
        setAddresses(addrList)
        const defaultAddr = addrList.find(a => a.is_default)
        if (defaultAddr) {
          setSelectedAddressId(defaultAddr.id)
        } else if (addrList.length === 0) {
          setUseNewAddress(true)
        }

        const pv2Res = await apiFetch(`${env.apiBaseUrl}/public/instruments/${id}/pricing-v2`)
        const pv2Result = await pv2Res.json()
        if (pv2Result.code === 20000) {
          setPricingV2(pv2Result.data)
        }

        const gRes = await apiFetch(`${env.apiBaseUrl}/user/guarantors`)
        const gResult = await gRes.json()
        if (gResult.code === 20000) {
          setGuarantors(gResult.data?.list || [])
        }
      } catch (err) {
        console.error('Failed to load checkout data:', err)
      }
      setLoading(false)
    }
    loadData()
  }, [id])

  // #2201: 补 #2041 续提——消费 resume_pending（校验乐器可租 / 失效清理+提示 / 可租回填天数）
  useEffect(() => {
    if (!resumePending || !instrument) return
    let cancelled = false
    const resume = async () => {
      if (instrument.stock_status !== 'available') {
        try { await apiFetch(`${env.apiBaseUrl}/user/pending-orders/${resumePending}`, { method: 'DELETE' }) } catch { /* 清理失败不阻断提示 */ }
        if (cancelled) return
        await dialog.alert(t('该乐器已被租出，暂存的待提交订单已失效'), { title: t('订单已失效') })
        if (!cancelled) Taro.navigateBack()
        return
      }
      try {
        const pr = await apiFetch(`${env.apiBaseUrl}/user/pending-orders`)
        const prj = await pr.json()
        const cached = (prj.data?.list || []).find(x => String(x.id) === String(resumePending))
        if (cancelled || !cached?.payload) return
        if (cached.payload.rent_days) {
          const next = rentDaysCommitState(cached.payload.rent_days, { ...CHECKOUT_DAYS_OPTIONS, fallback: 30 })
          setDays(next.days)
          setDaysInputText(next.text)
        }
      } catch { /* 回填失败不阻断结算 */ }
    }
    resume()
    return () => { cancelled = true }
  }, [instrument, resumePending])

  useEffect(() => {
    const fetchUser = async () => {
      try {
        const userRes = await apiFetch(`${env.apiBaseUrl}/users/me`)
        const userResult = await userRes.json()
        if (userResult.code === 20000) {
          setUser(userResult.data)
          setNewAddress(prev => ({
            ...prev,
            recipient_name: prev.recipient_name || userResult.data.name || '',
            phone: prev.phone || userResult.data.phone || '',
          }))
        }
      } catch {}
    }
    fetchUser()
  }, [])

  useEffect(() => {
    let cancelled = false
    fetchWaiverEligibility(env.apiBaseUrl).then((w) => {
      if (!cancelled) setWaiver(w)
    })
    return () => { cancelled = true }
  }, [])

  const totalRent = pricingV2 ? computeTieredRent(pricingV2, days, pricingV2.base_daily_rate || 0) : 0
  const depositReduced = pricingV2?.deposit_reduced ?? null
  const deposit = pricingV2?.deposit ?? instrument?.deposit ?? parsePricing(instrument?.pricing)[0]?.deposit ?? 0
  const isZeroDeposit = Number(deposit) === 0
  const secondDocVerified = secondDocVerifiedOf(waiver)
  // #2357 修正：deposit_reduced = 0/空 表示未配置；必须 0 < reduced < full 才提供差额档。
  const hasReducedTier = !isZeroDeposit && depositReduced != null && Number(depositReduced) > 0 && Number(depositReduced) < Number(deposit)
  // #3161: reduced tier also requires an approved second certificate.
  const canReduceDeposit = hasReducedTier && secondDocVerified === true
  // 确认页：默认全额；打开差额拉杆后按 deposit_reduced 计价。
  const effectiveDeposit = depositWaived && canReduceDeposit ? Number(depositReduced) : (isZeroDeposit ? 0 : deposit)
  // Shipping fee is not determined at order time (#1570): the staff fills
  // the actual fee at dispatch, and it is not charged at checkout.
  const totalAmount = totalRent + effectiveDeposit
  const startDate = dayjs().format('YYYY-MM-DD')
  const returnDate = dayjs(calculateEndDate(new Date(), days)).format('YYYY-MM-DD')

  const handleDaysInput = (value) => {
    const next = rentDaysInputState(value, CHECKOUT_DAYS_OPTIONS)
    setDays(next.days)
    setDaysInputText(next.text)
  }

  const handleDaysCommit = () => {
    const next = rentDaysCommitState(daysInputText, CHECKOUT_DAYS_OPTIONS)
    setDays(next.days)
    setDaysInputText(next.text)
  }

  const handleDaysStep = (delta) => {
    const next = rentDaysStepState(days, delta, CHECKOUT_DAYS_OPTIONS)
    setDays(next.days)
    setDaysInputText(next.text)
  }

  // #2979：重复地址 → 刷新地址簿并选中后端下发的既有地址（is_default 按现值，不写库），
  // 让用户直接复用该地址而不是重填/重复建单。
  const selectExistingAddress = async (addressId) => {
    try {
      const res = await addressesApi.list()
      const list = Array.isArray(res) ? res : (res?.code === 20000 ? (res.data?.list || []) : [])
      setAddresses(list)
      if (list.some(item => item.id === addressId)) {
        setSelectedAddressId(addressId)
        setUseNewAddress(false)
      }
    } catch {
      // 地址簿拉取失败：保留现有列表与表单，用户确认提示后可手动选择
    }
  }

  const handleSubmit = async () => {
    // #3161: zero-deposit order requires an approved second certificate.
    if (isZeroDeposit && secondDocVerified === false) {
      dialog.alert(t("零押金租赁需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核"))
      return
    }
    if (!useNewAddress && !selectedAddressId) {
      dialog.alert(t("请选择收货地址"))
      return
    }
    // #2774: 必填集合与后端 #2765 同口径（district 可选），避免必然失败的保存/下单
    if (useNewAddress) {
      const invalidAddress = addressValidationMessage(newAddress)
      if (invalidAddress) { dialog.alert(invalidAddress); return }
    }
    // #2357: 差额档需 ≥2 位本人担保人（在确认页选择）
    if (depositWaived && selectedGuarantorIds.length < 2) {
      dialog.alert(t("差额押金订单需至少选择 2 位担保人"))
      return
    }

    const token = getToken()
    let role = ''
    try {
      if (token) {
        const payload = JSON.parse(atob(token.split('.')[1]))
        role = payload.role || ''
      }
    } catch {}
    if (role === 'GUEST') {
      dialog.alert(t("请先登录才能下单"))
      return
    }

    setSubmitting(true)
      let body = null
    try {
      let deliveryAddress = null

      if (useNewAddress) {
        if (saveAddress) {
          // #2774 / #2979：保存失败不再静默；40002（地址不合法）与 40900（重复地址）都中止
          // 本次下单，其它错误提示后继续。提示必须 await —— 弹窗未关不得建单/跳评测页。
          const savedAddress = await saveCheckoutAddress({ address: newAddress, createAddress: addressesApi.create })
          if (savedAddress.message) await dialog.alert(savedAddress.message)
          if (savedAddress.blocked) {
            // #2979：重复地址 → 自动选中后端下发的既有地址，本次提交到此为止。
            if (savedAddress.duplicate && savedAddress.addressId) await selectExistingAddress(savedAddress.addressId)
            setSubmitting(false)
            return
          }
        }
        deliveryAddress = `${newAddress.recipient_name} ${newAddress.phone} ${newAddress.province}${newAddress.city}${newAddress.district} ${newAddress.detail}${newAddress.postal_code ? ' ' + newAddress.postal_code : ''}`
      } else {
        const addr = addresses.find(a => a.id === selectedAddressId)
        if (addr) {
          deliveryAddress = `${addr.recipient_name} ${addr.phone} ${addr.province}${addr.city}${addr.district} ${addr.detail}${addr.postal_code ? ' ' + addr.postal_code : ''}`
        }
      }

      body = {
        instrument_id: id,
        start_date: startDate,
        end_date: returnDate,
        rent_days: days,
      }
      if (deliveryAddress) body.delivery_address = deliveryAddress
      // #2357: 档位随下单提交（差额档附带担保人；信用路径统一 payscore）
      body.deposit_tier = isZeroDeposit ? 'zero' : (depositWaived && canReduceDeposit ? 'reduced' : 'full')
      body.deposit_credit_path = 'payscore'
      if (body.deposit_tier === 'reduced') body.guarantor_ids = selectedGuarantorIds

      const resp = await ordersApi.create(body)
      if (resp.code === 20000 || resp.code === 20100) {
        eventBus.emit('cartUpdated')
        // #2201: 续提成功 → 清理暂存的待提交订单
        if (resumePending) {
          apiFetch(`${env.apiBaseUrl}/user/pending-orders/${resumePending}`, { method: 'DELETE' }).catch(() => {})
        }
        const orderId = resp.data?.order_id
        if (orderId) {
          // #3172 D1: 下单后路由唯一判定（H5 路径 → toWeappRoute 单一映射）。
          const route = resolvePostOrderRoute({
            orderId,
            requiresAssessment: resp.data?.requires_assessment,
          })
          const target = toWeappRoute(route.path)
          Taro.redirectTo({ url: target ? target.url : route.path })
        } else {
          Taro.redirectTo({ url: '/pages-weapp/success/index' })
        }
      } else {
        if (resp.code === 40310) {
          await handleIdentityGateWeapp(resp, body)
        } else if (resp.code === 40313) {
          dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage(resp, '未知错误') }))
        } else {
          dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage(resp, '未知错误') }))
        }
      }
    } catch (err) {
      if (err?.code === 40310) {
        // #3004: 40310 以结构化错误抛出（err.code/err.data），此处转成可关闭对话框。
        await handleIdentityGateWeapp(err, body)
      } else if (err?.code === 40313) {
        dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage({ code: err.code, message: err.message }, '未知错误') }))
      } else {
        dialog.alert(t("下单失败: {msg}", { msg: err?.message || '网络错误' }))
      }
    }
    setSubmitting(false)
  }

  const handleSaveGuarantor = async () => {
    if (!newGuarantor.name.trim() || !newGuarantor.phone.trim()) {
      dialog.alert(t("请填写担保人姓名和电话"))
      return
    }
    if (!newGuarantor.id_card_no.trim() || newGuarantor.id_card_no.trim().length !== 18) {
      dialog.alert(t("请填写18位身份证号"))
      return
    }
    if (!gPhotoFront) {
      dialog.alert(t("请上传身份证正面照"))
      return
    }
    if (!gPhotoBack) {
      dialog.alert(t("请上传身份证反面照"))
      return
    }
    if (!gPhotoOther) {
      dialog.alert(t("请上传担保合同"))
      return
    }
    setSavingGuarantor(true)
    try {
      const payload = {
        ...newGuarantor,
        id_photo_front: gPhotoFront,
        id_photo_back: gPhotoBack,
        other_cert_photo: gPhotoOther,
      }
      const resp = await guarantorsApi.create(payload)
      if (resp.code === 20000) {
        const saved = resp.data
        setGuarantors(prev => [...prev, saved])
        setSelectedGuarantorIds(prev => [...prev, saved.id])
        setNewGuarantor({ name: '', phone: '', company: '', title: '', address: '', id_card_no: '' })
        setGPhotoFront('')
        setGPhotoBack('')
        setGPhotoOther('')
        setShowAddGuarantor(false)
        dialog.toast(t("担保人已保存"), { icon: 'success' })
      } else {
        dialog.alert(t("保存失败: {msg}", { msg: resolveErrorMessage(resp, '未知错误') }))
      }
    } catch (err) {
      dialog.alert(t("保存失败: {msg}", { msg: err?.message || '网络错误' }))
    }
    setSavingGuarantor(false)
  }

  const toggleGuarantor = (gid) => {
    setSelectedGuarantorIds(prev => prev.includes(gid) ? prev.filter(x => x !== gid) : [...prev, gid])
  }

  // #1782: 正面身份证上传成功后，调用腾讯云 OCR 自动填充姓名/身份证号/住址。
  // 未配置或识别失败时静默降级为手动填写（不阻断流程）。
  const onFrontPhotoChange = async (url) => {
    setGPhotoFront(url || '')
    if (!url) return
    try {
      const storageKey = url.replace(/^\/uploads\/media\//, '')
      const resp = await guarantorsApi.idcardOCR(storageKey, 'FRONT')
      if (resp.code === 20000 && resp.data?.available) {
        const d = resp.data
        setNewGuarantor(prev => ({
          ...prev,
          name: prev.name || d.name || '',
          id_card_no: prev.id_card_no || d.id_num || '',
          address: prev.address || d.address || '',
        }))
      }
    } catch (err) {
      // silent degrade — OCR failure must not block manual entry
    }
  }

  if (loading) return <View style={{ minHeight: '100vh', backgroundColor: '#FDFBF7', display: 'flex', alignItems: 'center', justifyContent: 'center' }}><Text style={{ color: '#a1a1aa' }}>{t("加载中...")}</Text></View>
  if (!instrument) return <View style={{ minHeight: '100vh', backgroundColor: '#FDFBF7', display: 'flex', alignItems: 'center', justifyContent: 'center' }}><Text style={{ color: '#a1a1aa' }}>{t("乐器不存在")}</Text></View>

  return (
    <View data-testid="checkout-single-root" style={{ minHeight: '100vh', backgroundColor: '#FDFBF7', paddingBottom: barClearance }}>
      <View style={{ paddingLeft: 16, paddingRight: 16, paddingTop: 16, paddingBottom: 16 }}>
        {/* #3105: 核身警告条（与 H5 `/checkout` 共用 `VerifyWarningBar`，不阻断提交） */}
        <VerifyWarningBar status={user?.id_verify_status || ''} />
        <View style={{ backgroundColor: '#fff', borderRadius: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', padding: 16, marginBottom: 12 }}>
          <Text style={{ fontWeight: '900', color: '#000', marginBottom: 8 }}>{t("租赁乐器")}</Text>
          <View style={{ display: 'flex' }}>
            <Image
              src={fixImg(instrument.cover_image || parseImages(instrument.images)?.[0] || '')}
              style={{ width: 80, height: 80, borderRadius: 8, backgroundColor: '#FDF4E7', marginRight: 12, flexShrink: 0 }}
            />
            <View style={{ flex: '1 1 0%', justifyContent: 'center' }}>
              <Text style={{ fontWeight: '900', fontSize: 14, color: '#000', marginBottom: 4, display: 'block' }}>{instrument.name || instrument.sn || id?.slice(0, 8)}</Text>
              <Text style={{ fontSize: 12, color: '#71717a', marginBottom: 2, display: 'block' }}>{instrument.category_name}{instrument.level_name ? ` · ${instrument.level_name}` : ''}</Text>
              {/* #1937: 受控商户 —— 合作商户占位 + 中转网点地址（后端 instrument.transit_info 已下发） */}
              {instrument.transit_info ? (
                <View>
                  <Text style={{ fontSize: 12, color: '#a1a1aa', display: 'block' }}>{t("商户: 合作商户（中转发货）")}</Text>
                  {instrument.transit_info.address && <Text style={{ fontSize: 12, color: '#a1a1aa', display: 'block' }}>{t("中转地址:")} {instrument.transit_info.address}</Text>}
                </View>
              ) : (
                <Text style={{ fontSize: 12, color: '#a1a1aa', display: 'block' }}>{t("网点:")} {instrument.site_name || '-'}</Text>
              )}
            </View>
          </View>
        </View>

        <View style={{ backgroundColor: '#fff', borderRadius: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', padding: 16, marginBottom: 12 }}>
          <Text style={{ fontWeight: '900', color: '#000', marginBottom: 12, display: 'flex', alignItems: 'center' }}>
            <Text style={{ fontSize: 16, color: '#915F38', marginRight: 8 }}>📅</Text>
            {t("租期选择")}
          </Text>
          <View style={{ display: 'flex', alignItems: 'center' }}>
            <Button
              onClick={() => handleDaysStep(-1)}
              style={{ width: 40, height: 40, border: '1px solid #d4d4d8', borderRadius: 8, fontSize: 18, fontWeight: '500', color: '#6b7280', display: 'flex', alignItems: 'center', justifyContent: 'center', lineHeight: '40px', textAlign: 'center', marginRight: 0 }}
            >−</Button>
            <Input
              type="number"
              value={daysInputText}
              onInput={e => handleDaysInput(e.detail.value)}
              onBlur={handleDaysCommit}
              style={{ flex: '1 1 0%', textAlign: 'center', fontSize: 20, fontWeight: 'bold', border: '1px solid #d4d4d8', borderRadius: 8, paddingTop: 8, paddingBottom: 8, marginLeft: 12, marginRight: 12 }}
            />
            <Button
              onClick={() => handleDaysStep(1)}
              style={{ width: 40, height: 40, border: '1px solid #d4d4d8', borderRadius: 8, fontSize: 18, fontWeight: '500', color: '#6b7280', display: 'flex', alignItems: 'center', justifyContent: 'center', lineHeight: '40px', textAlign: 'center', marginLeft: 0 }}
            >+</Button>
            <Text style={{ fontSize: 14, color: '#6b7280', marginLeft: 12 }}>{t("天")}</Text>
          </View>
          <View style={{ marginTop: 8, fontSize: 12, color: '#9ca3af', display: 'flex', alignItems: 'center' }}>
            <Text style={{ fontSize: 12, marginRight: 4 }}>🕐</Text>
            <Text>{t("预计归还:")} {formatBeijingDate(returnDate)}</Text>
            {pricingV2?.tiers?.length > 0 && <Text style={{ marginLeft: 4 }}>{t("· 阶梯计价")}</Text>}
          </View>
        </View>

        {/* #2357（Owner 2026-11-15 改判）：差额押金回到确认页，用拉杆展开；
            全额押金=0 的乐器不显示该拉杆（零押金场景）。 */}

        {hasReducedTier && secondDocVerified === false && (
          <View style={{ backgroundColor: '#fff', borderRadius: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', padding: 16, marginBottom: 12 }}>
            <Text style={{ fontSize: 12, color: '#b45309' }}>{t("差额押金需先完成第二证件认证")}</Text>
          </View>
        )}

        {canReduceDeposit && (
        <View style={{ backgroundColor: '#fff', borderRadius: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', padding: 16, marginBottom: 12 }}>
          <View style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }} onClick={() => {
            setDepositTierState(depositTierState === 'reduced' ? 'full' : 'reduced')
          }}>
            <Text style={{ fontWeight: '900', color: '#000' }}>{t("差额押金（减免）")}</Text>
            <View style={{ width: 44, height: 24, borderRadius: 12, backgroundColor: depositWaived ? '#915F38' : '#d4d4d8', position: 'relative', flexShrink: 0 }}>
              <View style={{ position: 'absolute', top: 2, left: depositWaived ? 22 : 2, width: 20, height: 20, borderRadius: 10, backgroundColor: '#fff', transition: 'left 0.2s' }} />
            </View>
          </View>
          <Text style={{ fontSize: 11, color: '#a1a1aa', marginTop: 6 }}>
            {t(resolveAssessmentEnabled(getAppConfig()) ? '需 2 位担保人 + 微信信用评测' : '需 2 位担保人')}
          </Text>

          {depositWaived && (
            <View style={{ marginTop: 12, borderTop: '1px dashed #e4e4e7', paddingTop: 12 }}>
              <View style={{ backgroundColor: '#fffbeb', border: '1px solid #fef3c7', borderRadius: 8, padding: 10, marginBottom: 10 }}>
                <Text style={{ fontSize: 12, color: '#b45309', lineHeight: '18px' }}>{t("应提供两位担保人的联系方式。我们的员工将会与他们联系确认。")}</Text>
              </View>

              <View data-testid="guarantee-template-download" onClick={() => downloadGuaranteeContractTemplate(env.apiBaseUrl)} style={{ marginBottom: 10 }}>
                <Text style={{ fontSize: 12, color: '#915F38', textDecorationLine: 'underline' }}>{t("下载担保合同模板")}</Text>
              </View>

              {guarantors.length > 0 && (
                <View style={{ marginBottom: 10 }}>
                  <Text style={{ fontSize: 13, fontWeight: '700', color: '#374151', marginBottom: 6 }}>{t("已保存担保人")}</Text>
                  {guarantors.map(g => (
                    <View key={g.id} style={{ display: 'flex', alignItems: 'center', padding: 10, border: selectedGuarantorIds.includes(g.id) ? '1px solid #915F38' : '1px solid #e4e4e7', borderRadius: 8, backgroundColor: selectedGuarantorIds.includes(g.id) ? '#fffbeb' : 'transparent', marginBottom: 8 }}
                      onClick={() => toggleGuarantor(g.id)}>
                      <View style={{ width: 16, height: 16, borderRadius: 4, border: '1px solid #d4d4d8', backgroundColor: selectedGuarantorIds.includes(g.id) ? '#915F38' : 'transparent', display: 'flex', alignItems: 'center', justifyContent: 'center', marginRight: 10, flexShrink: 0 }}>
                        {selectedGuarantorIds.includes(g.id) && <Text style={{ color: '#fff', fontSize: 10 }}>✓</Text>}
                      </View>
                      <View style={{ flex: '1 1 0%', minWidth: 0 }}>
                        <Text style={{ fontSize: 13, fontWeight: '600', color: '#000' }}>{g.name} · {g.phone}</Text>
                        <Text style={{ fontSize: 11, color: '#9ca3af' }}>{[g.company, g.title].filter(Boolean).join(' / ') || '-'}</Text>
                        {g.address && <Text style={{ fontSize: 11, color: '#9ca3af' }}>{g.address}</Text>}
                      </View>
                    </View>
                  ))}
                </View>
              )}

              {showAddGuarantor && (
                <View style={{ backgroundColor: '#fafafa', borderRadius: 8, padding: 10, marginBottom: 10 }}>
                  <Text style={{ fontSize: 13, fontWeight: '700', color: '#374151', marginBottom: 8 }}>{t("新增担保人")}</Text>
                  <View style={{ display: 'flex', marginBottom: 8 }}>
                    <View style={{ flex: '1 1 0%', marginRight: 8 }}>
                      <Text style={{ fontSize: 12, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("姓名*")}</Text>
                      <Input value={newGuarantor.name} onInput={e => setNewGuarantor(prev => ({ ...prev, name: e.detail.value }))} placeholder={t("担保人姓名")}
                        style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', height: 44, boxSizing: 'border-box' }} />
                    </View>
                    <View style={{ flex: '1 1 0%' }}>
                      <Text style={{ fontSize: 12, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("电话*")}</Text>
                      <Input value={newGuarantor.phone} onInput={e => setNewGuarantor(prev => ({ ...prev, phone: e.detail.value }))} placeholder={t("手机号")}
                        style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', height: 44, boxSizing: 'border-box' }} />
                    </View>
                  </View>
                  <View style={{ display: 'flex', marginBottom: 8 }}>
                    <View style={{ flex: '1 1 0%', marginRight: 8 }}>
                      <Text style={{ fontSize: 12, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("公司/单位")}</Text>
                      <Input value={newGuarantor.company} onInput={e => setNewGuarantor(prev => ({ ...prev, company: e.detail.value }))} placeholder={t("公司/单位")}
                        style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', height: 44, boxSizing: 'border-box' }} />
                    </View>
                    <View style={{ flex: '1 1 0%' }}>
                      <Text style={{ fontSize: 12, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("职务")}</Text>
                      <Input value={newGuarantor.title} onInput={e => setNewGuarantor(prev => ({ ...prev, title: e.detail.value }))} placeholder={t("职务")}
                        style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', height: 44, boxSizing: 'border-box' }} />
                    </View>
                  </View>
                  <View style={{ marginBottom: 8 }}>
                    <Text style={{ fontSize: 12, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("身份证号*")}</Text>
                    <Input value={newGuarantor.id_card_no} onInput={e => setNewGuarantor(prev => ({ ...prev, id_card_no: e.detail.value }))} placeholder={t("18位身份证号")}
                      style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', height: 44, boxSizing: 'border-box' }} />
                  </View>
                  <View style={{ marginBottom: 8 }}>
                    <Text style={{ fontSize: 12, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("地址*")}</Text>
                    <Input value={newGuarantor.address} onInput={e => setNewGuarantor(prev => ({ ...prev, address: e.detail.value }))} placeholder={t("联系地址")}
                      style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', height: 44, boxSizing: 'border-box' }} />
                  </View>
                  {/* #1782 / #3631: ID photo uploads stacked per row on weapp */}
                  <View data-testid="guarantor-photo-slots" style={{ display: 'flex', flexDirection: 'column', width: '100%', marginBottom: 8 }}>
                    <View data-testid="guarantor-slot-front" style={{ width: '100%', display: 'flex', flexDirection: 'column', alignItems: 'center', marginBottom: 8 }}>
                      <Text style={{ fontSize: 11, color: '#374151', marginBottom: 4 }}>{t("身份证正面*")}</Text>
                      <IdPhotoUploader side="front" uploadPath="/upload" onChange={onFrontPhotoChange} />
                    </View>
                    <View data-testid="guarantor-slot-back" style={{ width: '100%', display: 'flex', flexDirection: 'column', alignItems: 'center', marginBottom: 8 }}>
                      <Text style={{ fontSize: 11, color: '#374151', marginBottom: 4 }}>{t("身份证反面*")}</Text>
                      <IdPhotoUploader side="back" uploadPath="/upload" onChange={setGPhotoBack} />
                    </View>
                    <View data-testid="guarantor-slot-contract" style={{ width: '100%', display: 'flex', flexDirection: 'column', alignItems: 'center', marginBottom: 0 }}>
                      <Text style={{ fontSize: 11, color: '#374151', marginBottom: 4 }}>{t("担保合同*")}</Text>
                      <IdPhotoUploader side="other" uploadPath="/upload" label={t("担保合同")} onChange={setGPhotoOther} />
                    </View>
                  </View>
                  <Button onClick={savingGuarantor ? undefined : handleSaveGuarantor}
                    style={{ width: '100%', backgroundColor: savingGuarantor ? 'rgba(145,95,56,0.5)' : '#915F38', color: '#fff', borderRadius: 8, fontWeight: '700', fontSize: 14, textAlign: 'center', padding: '10px 0', lineHeight: '20px', margin: 0 }}>
                    {savingGuarantor ? '保存中...' : '保存担保人'}
                  </Button>
                </View>
              )}

              {/* #3631: status and toggle are separate block rows on weapp */}
              <View data-testid="guarantor-selected-status" style={{ width: '100%', marginBottom: 8 }}>
                <Text style={{ display: 'block', fontSize: 12, color: selectedGuarantorIds.length < 2 ? '#ef4444' : '#16a34a', fontWeight: '600' }}>
                  {selectedGuarantorIds.length >= 2 ? `已选 ${selectedGuarantorIds.length} 位担保人` : `已选 ${selectedGuarantorIds.length}/2（需至少 2 位担保人）`}
                </Text>
              </View>

              <View data-testid="guarantor-toggle-row" style={{ width: '100%', marginBottom: 8 }} onClick={() => setShowAddGuarantor(!showAddGuarantor)}>
                <Text style={{ display: 'block', fontSize: 13, color: '#915F38' }}>{showAddGuarantor ? '− 收起' : '+ 新增担保人'}</Text>
              </View>
            </View>
          )}
        </View>
        )}

        <View style={{ backgroundColor: '#fff', borderRadius: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', padding: 16, marginBottom: 12 }}>
          <Text style={{ fontWeight: '900', color: '#000', marginBottom: 12 }}>{t("费用明细")}</Text>
          <View style={{ fontSize: 14 }}>
            <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
              <Text style={{ color: '#a1a1aa' }}>{t("租金 (")}{days}{t("天)")}</Text>
              <Text style={{ fontWeight: '500', flexShrink: 0, marginLeft: 'auto', whiteSpace: 'nowrap' }}>¥{formatCents(totalRent)}</Text>
            </View>
            {pricingV2?.tiers?.length > 0 && (
              <View style={{ fontSize: 12, color: '#a1a1aa', paddingLeft: 8, paddingBottom: 4, borderBottom: '1px dashed #d4d4d8' }}>
                {pricingV2.tiers.map((tier, i) => {
                  const prevMax = i > 0 ? pricingV2.tiers[i - 1].days_max : 0
                  const range = tier.days_max > 0 ? `${prevMax + 1}-${tier.days_max}天` : `${prevMax + 1}天以上`
                  return <Text key={i} style={{ marginRight: 12 }}>{range}: ¥{formatCents(Number(tier.daily_rate))}{t("/天")}</Text>
                })}
              </View>
            )}
            <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
              <Text style={{ color: '#a1a1aa' }}>{t("押金")}</Text>
              <Text style={{ fontWeight: '500', flexShrink: 0, marginLeft: 'auto', whiteSpace: 'nowrap' }}>
                {isZeroDeposit ? <Text>¥0<Text style={{ fontSize: 10, color: '#16a34a', marginLeft: 4 }}>{t("(零押金)")}</Text></Text>
                  : <Text>¥{formatCents(Number(effectiveDeposit))}</Text>}
              </Text>
            </View>
            <View style={{ borderTop: '1px solid #d4d4d8', paddingTop: 8, display: 'flex', justifyContent: 'space-between', fontWeight: '700', fontSize: 16, marginBottom: 4 }}>
              <Text style={{ color: '#18181b' }}>{t("合计")}</Text>
              <Text style={{ color: '#915F38', flexShrink: 0, marginLeft: 'auto', whiteSpace: 'nowrap' }}>¥{formatCents(totalAmount)}</Text>
            </View>
            <Text style={{ fontSize: 10, color: '#a1a1aa', textAlign: 'right' }}>{t("租金 ¥")}{formatCents(totalRent)} {t("+ 押金 ¥")}{formatCents((effectiveDeposit || 0))}</Text>
            {/* #1732: 物流费提醒——0 押金（含免押金）快递到付，已付押金从押金扣除 */}
            <Text style={NOTICE_WARNING}>
              {effectiveDeposit === 0
                ? t('尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时我们将选择顺丰快递到付且保价，请注意检查乐器状态后方可支付运费，谢谢您，祝您使用愉快！')
                : t('尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时的物流费届时将从您的押金中扣除，请注意查收并检验乐器状态，谢谢您，祝您使用愉快！')}
            </Text>
          </View>
        </View>

        <View style={{ backgroundColor: '#fff', borderRadius: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', padding: 16, marginBottom: 12 }}>
          <Text style={{ fontWeight: '900', color: '#000', marginBottom: 12, display: 'flex', alignItems: 'center' }}>
            <Text style={{ fontSize: 16, color: '#915F38', marginRight: 8 }}>📍</Text>
            {t("收货地址")}
          </Text>

          {addresses.length > 0 && !useNewAddress && (
            <View style={{ marginBottom: 12 }}>
              {addresses.map(addr => (
                <View
                  key={addr.id}
                  style={{ display: 'flex', padding: 12, border: selectedAddressId === addr.id ? '1px solid #915F38' : '1px solid #e4e4e7', borderRadius: 8, backgroundColor: selectedAddressId === addr.id ? '#eff6ff' : 'transparent', marginBottom: 8 }}
                  onClick={() => { setSelectedAddressId(addr.id); setUseNewAddress(false) }}
                >
                  <View style={{ width: 16, height: 16, borderRadius: 999, border: '1px solid #d4d4d8', display: 'flex', alignItems: 'center', justifyContent: 'center', marginTop: 2, marginRight: 12 }}>
                    {selectedAddressId === addr.id && <View style={{ width: 8, height: 8, borderRadius: 999, backgroundColor: '#915F38' }} />}
                  </View>
                  <View style={{ flex: '1 1 0%', fontSize: 14 }}>
                    <Text style={{ fontWeight: '500', marginBottom: 4 }}>{addr.recipient_name} · {addr.phone}</Text>
                    <Text style={{ fontSize: 12, color: '#9ca3af' }}>{addr.province}{addr.city}{addr.district} {addr.detail}</Text>
                    {addr.is_default && <Text style={{ fontSize: 12, color: '#915F38', marginTop: 2 }}>{t("默认")}</Text>}
                  </View>
                </View>
              ))}
            </View>
          )}

          {(addresses.length === 0 || useNewAddress) && (
            <View>
              <View style={{ display: 'flex', marginBottom: 8 }}>
                <View style={{ flex: '1 1 0%', marginRight: 8 }}>
                  <Text style={{ fontSize: 14, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("收货人")}</Text>
                  <Input value={newAddress.recipient_name} onInput={e => setNewAddress(prev => ({ ...prev, recipient_name: e.detail.value }))} placeholder={t("姓名")}
                    style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', height: 44, boxSizing: 'border-box' }} />
                </View>
                <View style={{ flex: '1 1 0%' }}>
                  <Text style={{ fontSize: 14, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("电话")}</Text>
                  <Input value={newAddress.phone} onInput={e => setNewAddress(prev => ({ ...prev, phone: e.detail.value }))} placeholder={t("手机号")}
                    style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', height: 44, boxSizing: 'border-box' }} />
                </View>
              </View>
              <View style={{ display: 'flex', marginBottom: 8 }}>
                <View style={{ flex: '1 1 0%', marginRight: 8 }}>
                  <Text style={{ fontSize: 14, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("省")}</Text>
                  <Picker mode="selector" range={provinceNames} value={provinceIdx >= 0 ? provinceIdx : 0}
                    onChange={e => setNewAddress(prev => ({ ...prev, province: provinceNames[e.detail.value], city: '', district: '' }))}>
                    <View style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, color: newAddress.province ? '#000' : '#9ca3af' }}>
                      {newAddress.province || '省'}
                    </View>
                  </Picker>
                </View>
                <View style={{ flex: '1 1 0%', marginRight: 8 }}>
                  <Text style={{ fontSize: 14, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("市")}</Text>
                  <Picker mode="selector" range={cityNames} value={cityIdx >= 0 ? cityIdx : 0}
                    onChange={e => setNewAddress(prev => ({ ...prev, city: cityNames[e.detail.value], district: '' }))}>
                    <View style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, color: newAddress.city ? '#000' : '#9ca3af' }}>
                      {newAddress.city || '市'}
                    </View>
                  </Picker>
                </View>
                 {districtNames.length > 0 && (
                 <View style={{ flex: '1 1 0%' }}>
                   <Text style={{ fontSize: 14, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("区")}</Text>
                   <Picker mode="selector" range={districtNames} value={districtIdx >= 0 ? districtIdx : 0}
                     onChange={e => setNewAddress(prev => ({ ...prev, district: districtNames[e.detail.value] }))}>
                     <View style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, color: newAddress.district ? '#000' : '#9ca3af' }}>
                       {newAddress.district || '区'}
                     </View>
                   </Picker>
                 </View>
                 )}
               </View>
               <View style={{ marginBottom: 8 }}>
                 <Text style={{ fontSize: 14, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("详细地址")}</Text>
                 <Input value={newAddress.detail} onInput={e => setNewAddress(prev => ({ ...prev, detail: e.detail.value }))} placeholder={t("详细地址")}
                  style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%' }} />
              </View>
              <View style={{ marginBottom: 8 }}>
                <Text style={{ fontSize: 14, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("邮编")}</Text>
                <Input value={newAddress.postal_code} onInput={e => setNewAddress(prev => ({ ...prev, postal_code: e.detail.value }))} placeholder={t("邮编")}
                  maxlength={6} style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%' }} />
              </View>
              <View style={{ display: 'flex', alignItems: 'center', marginBottom: 8 }} onClick={() => setSaveAddress(!saveAddress)}>
                <View style={{ width: 16, height: 16, borderRadius: 4, border: '1px solid #d4d4d8', backgroundColor: saveAddress ? '#915F38' : 'transparent', display: 'flex', alignItems: 'center', justifyContent: 'center', marginRight: 8 }}>
                  {saveAddress && <Text style={{ color: '#fff', fontSize: 10 }}>✓</Text>}
                </View>
                <Text style={{ fontSize: 14, color: '#6b7280' }}>{t("设置为我的收货地址")}</Text>
              </View>
            </View>
          )}

          {addresses.length > 0 && !useNewAddress && (
            <Text style={{ marginTop: 12, fontSize: 14, color: '#915F38' }} onClick={() => setUseNewAddress(true)}>{t("+ 使用新地址")}</Text>
          )}
          {useNewAddress && addresses.length > 0 && (
            <Text style={{ marginTop: 12, fontSize: 14, color: '#9ca3af' }} onClick={() => setUseNewAddress(false)}>{t("选择已有地址")}</Text>
          )}
        </View>

        <View style={{ backgroundColor: '#fffbeb', border: '1px solid #fef3c7', borderRadius: 16, padding: 16, fontSize: 14, color: '#b45309', marginBottom: 12 }}>
          <Text style={{ fontWeight: '500', marginBottom: 4 }}>{t("租赁须知")}</Text>
          <View style={{ fontSize: 12, color: '#d97706' }}>
            <Text style={{ marginBottom: 2 }}>{t("· 提交即生成订单，需在10分钟内完成支付")}</Text>
            <Text style={{ marginBottom: 2 }}>{t("· 超时未支付订单将自动取消")}</Text>
            <Text style={{ marginBottom: 2 }}>{t("· 发货前可取消订单免手续费")}</Text>
            <Text>{t("· 押金在归还验收后原路退还")}</Text>
          </View>
        </View>
      </View>

      <View id="checkout-single-bar" data-testid="checkout-single-bar" style={{ position: 'fixed', bottom: 0, left: 0, right: 0, backgroundColor: '#fff', borderTop: '1px solid #f4f4f5', padding: 16, paddingBottom: 16 + safeBottom }}>
        <View style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 8 }}>
          <Text style={{ fontSize: 14, color: '#a1a1aa' }}>{t("应付总额")}</Text>
          <Text style={{ fontSize: 20, fontWeight: '900', color: '#915F38' }}>¥{formatCents(totalAmount)}</Text>
        </View>
        <View style={{ paddingLeft: 4, paddingRight: 4 }}>
          <Text style={NOTICE_LEGAL}>
            {t('下单之前请您仔细阅读《租用服务协议》、《平台规则文档》、《乐器损耗与赔偿标准》细则')}
          </Text>
        </View>
        {/* #2406：主 CTA 固定 48px 高（业界惯例 44~48），不再用上下 padding 撑高 */}
        <Button
          onClick={handleSubmit}
          disabled={submitting}
          style={{ width: '100%', height: 48, margin: 0, padding: 0, backgroundColor: submitting ? 'rgba(145,95,56,0.5)' : '#915F38', color: '#fff', borderRadius: 12, fontSize: 16, fontWeight: '600', lineHeight: '48px', textAlign: 'center', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
        >
          {submitting ? '处理中...' : '提交订单'}
        </Button>
      </View>
    </View>
  )
}

function BatchCheckout({ nav }) {
  const safeBottom = getSafeAreaBottomInset()
  const [submitting, setSubmitting] = useState(false)
  const [cartItems, setCartItems] = useState([])
  const [addresses, setAddresses] = useState([])
  const [selectedAddressId, setSelectedAddressId] = useState('')
  const [useNewAddress, setUseNewAddress] = useState(false)
  const [newAddress, setNewAddress] = useState({ recipient_name: '', phone: '', province: '', city: '', district: '', detail: '', postal_code: '' })
  const [saveAddress, setSaveAddress] = useState(true)
  const [user, setUser] = useState(null)
  const [waiver, setWaiver] = useState(null)

  // #2352 Rev.2 D3: 档位在支付页自选，确认页不再有 depositWaived 语义。
  const [guarantors, setGuarantors] = useState([])
  const [selectedGuarantorIds, setSelectedGuarantorIds] = useState([])
  const [showAddGuarantor, setShowAddGuarantor] = useState(false)
  const [newGuarantor, setNewGuarantor] = useState({ name: '', phone: '', company: '', title: '', address: '' })
  const [savingGuarantor, setSavingGuarantor] = useState(false)

  // #3371：批量结算的留白载体是滚动内容末尾的 spacer（`scroll-view` 自身 padding
  // 不参与滚动高度）；下限 144，实测底栏更高时按实测抬高。
  const barClearance = useBottomBarClearance(
    '#checkout-batch-bar',
    CHECKOUT_BAR_MIN_CLEARANCE.batch,
    cartItems.length > 0,
  )

  const provinceNames = regions.map(r => r.name)
  const selectedProv = regions.find(r => r.name === newAddress.province)
  const cityNames = selectedProv ? selectedProv.children.map(c => c.name) : []
  const selectedCity = selectedProv ? selectedProv.children.find(c => c.name === newAddress.city) : null
  const districtNames = selectedCity ? selectedCity.children.map(d => d.name) : []

  const provinceIdx = newAddress.province ? provinceNames.indexOf(newAddress.province) : -1
  const cityIdx = newAddress.city ? cityNames.indexOf(newAddress.city) : -1
  const districtIdx = newAddress.district ? districtNames.indexOf(newAddress.district) : -1

  useEffect(() => {
    const token = getToken()
    if (!token) {
      session.setItem('post_auth_redirect', '/checkout')
      redirectToLogin('checkout')
      return
    }
    const loadData = async () => {
      // #3108: 结算只包含本次勾选项。快照（cart_checkout）记录勾选意图 + 全量指纹，
      // 这里回流到当前购物车行；无快照（登录回跳/深链）或指纹过期 → 整体退回全量。
      const cart = storage.getJSON(getCartKey(), { items: [] }) || { items: [] }
      const snapshot = storage.getJSON(CHECKOUT_SNAPSHOT_KEY, null)
      setCartItems(resolveCheckoutItems(cart.items, snapshot))
      try {
        const addrRes = await addressesApi.list()
        let addrList = []
        if (Array.isArray(addrRes)) {
          addrList = addrRes
        } else if (addrRes?.code === 20000) {
          addrList = addrRes.data?.list || []
        }
        setAddresses(addrList)
        const defaultAddr = addrList.find(a => a.is_default)
        if (defaultAddr) setSelectedAddressId(defaultAddr.id)
        else if (addrList.length === 0) setUseNewAddress(true)
      } catch (e) {
        setUseNewAddress(true)
      }
      try {
        const gRes = await apiFetch(`${env.apiBaseUrl}/user/guarantors`)
        const gResult = await gRes.json()
        if (gResult.code === 20000) {
          setGuarantors(gResult.data?.list || [])
        }
      } catch {}
    }
    loadData()
  }, [])

  useEffect(() => {
    const fetchUser = async () => {
      try {
        const resp = await apiFetch(`${env.apiBaseUrl}/users/me`)
        const result = await resp.json()
        if (result.code === 20000) {
          setUser(result.data)
          setNewAddress(prev => ({
            ...prev,
            recipient_name: prev.recipient_name || result.data.name || '',
            phone: prev.phone || result.data.phone || '',
          }))
        }
      } catch {}
    }
    fetchUser()
  }, [])

  useEffect(() => {
    let cancelled = false
    fetchWaiverEligibility(env.apiBaseUrl).then((w) => {
      if (!cancelled) setWaiver(w)
    })
    return () => { cancelled = true }
  }, [])

  const groups = useMemo(() => {
    const map = {}
    cartItems.forEach(item => {
      const key = `${item.tenant_id || 'unknown'}-${item.site_id || 'unknown'}`
      if (!map[key]) {
        const itemShipping = parsePricing(item.pricing)[0]?.shipping_fee || 0
        map[key] = {
          tenant_id: item.tenant_id,
          tenant_name: item.tenant_name || '',
          site_name: item.site_name || '',
          site_address: item.site_address || '',
          site_phone: item.site_phone || '',
          shippingFee: itemShipping,
          items: [],
        }
      }
      map[key].items.push(item)
    })
    return Object.values(map)
  }, [cartItems])

  const canReduceAll = useMemo(() => {
    if (cartItems.length === 0) return false
    return groups.every(group => group.items.every(item => {
      const p = getItemPricing(item)
      return Number(p.deposit) === 0 || p.depositReduced != null
    }))
  }, [groups, cartItems.length])
  const allZeroDeposit = useMemo(() => {
    if (cartItems.length === 0) return false
    return groups.every(group => group.items.every(item => Number(getItemPricing(item).deposit) === 0))
  }, [groups, cartItems.length])
  const hasZeroDepositItem = useMemo(() => {
    if (cartItems.length === 0) return false
    return groups.some(group => group.items.some(item => Number(getItemPricing(item).deposit) === 0))
  }, [groups, cartItems.length])
  const secondDocVerified = secondDocVerifiedOf(waiver)
  const effectiveGroupDeposit = (group) => {
    let total = 0
    for (const item of group.items) {
      const p = getItemPricing(item)
      if (Number(p.deposit) === 0) continue
      total += Number(p.deposit)
    }
    return total
  }
  const grandDeposit = useMemo(() => {
    let total = 0
    for (const group of groups) for (const item of group.items) total += Number(getItemPricing(item).deposit)
    return total
  }, [groups])
  const effectiveGrandDeposit = useMemo(() => {
    let total = 0
    for (const group of groups) total += effectiveGroupDeposit(group)
    return total
  }, [groups])
  const grandTotal = useMemo(() => {
    let total = 0
    for (const group of groups) {
      let groupRent = 0
      for (const item of group.items) groupRent += getItemPricing(item).rent
      total += groupRent + effectiveGroupDeposit(group)
    }
    return total
  }, [groups])

  // #2979：重复地址 → 刷新地址簿并选中后端下发的既有地址（is_default 按现值，不写库），
  // 让用户直接复用该地址而不是重填/重复建单。
  const selectExistingAddress = async (addressId) => {
    try {
      const res = await addressesApi.list()
      const list = Array.isArray(res) ? res : (res?.code === 20000 ? (res.data?.list || []) : [])
      setAddresses(list)
      if (list.some(item => item.id === addressId)) {
        setSelectedAddressId(addressId)
        setUseNewAddress(false)
      }
    } catch {
      // 地址簿拉取失败：保留现有列表与表单，用户确认提示后可手动选择
    }
  }

  const handleSubmit = async () => {
    if (cartItems.length === 0) return
    // #3161: any zero-deposit item requires an approved second certificate.
    if (hasZeroDepositItem && secondDocVerified === false) {
      dialog.alert(t("零押金租赁需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核"))
      return
    }
    if (!useNewAddress && !selectedAddressId) {
      dialog.alert(t("请选择收货地址"))
      return
    }
    // #2774: 必填集合与后端 #2765 同口径（district 可选），避免必然失败的保存/下单
    if (useNewAddress) {
      const invalidAddress = addressValidationMessage(newAddress)
      if (invalidAddress) { dialog.alert(invalidAddress); return }
    }
    // #2352 Rev.2 D3: 确认页不采集担保人/推荐信/档位（档位在支付页自选）。

    const token = getToken()
    let role = ''
    try {
      if (token) {
        const payload = JSON.parse(atob(token.split('.')[1]))
        role = payload.role || ''
      }
    } catch {}
    if (role === 'GUEST') {
      dialog.alert(t("请先登录才能下单"))
      return
    }

    setSubmitting(true)
      let body = null
    try {
      let deliveryAddress = null

      if (useNewAddress) {
        if (saveAddress) {
          // #2774 / #2979：保存失败不再静默；40002（地址不合法）与 40900（重复地址）都中止
          // 本次下单，其它错误提示后继续。提示必须 await —— 弹窗未关不得建单/跳评测页。
          const savedAddress = await saveCheckoutAddress({ address: newAddress, createAddress: addressesApi.create })
          if (savedAddress.message) await dialog.alert(savedAddress.message)
          if (savedAddress.blocked) {
            // #2979：重复地址 → 自动选中后端下发的既有地址，本次提交到此为止。
            if (savedAddress.duplicate && savedAddress.addressId) await selectExistingAddress(savedAddress.addressId)
            setSubmitting(false)
            return
          }
        }
        deliveryAddress = `${newAddress.recipient_name} ${newAddress.phone} ${newAddress.province}${newAddress.city}${newAddress.district} ${newAddress.detail}${newAddress.postal_code ? ' ' + newAddress.postal_code : ''}`
      } else {
        const addr = addresses.find(a => a.id === selectedAddressId)
        if (addr) {
          deliveryAddress = `${addr.recipient_name} ${addr.phone} ${addr.province}${addr.city}${addr.district} ${addr.detail}${addr.postal_code ? ' ' + addr.postal_code : ''}`
        }
      }

      const items = cartItems.map(item => ({
        instrument_id: item.instrument_id || item.id,
        start_date: dayjs().format('YYYY-MM-DD'),
        end_date: dayjs().add((item.rent_qty || 30) - 1, 'day').format('YYYY-MM-DD'),
        rent_days: item.rent_qty || 30,
      }))
      body = { items }
      if (deliveryAddress) body.delivery_address = deliveryAddress
      // #2357: 购物车暂无差额拉杆（多件乐器差额配置可能不同）；全额/零押二选一
      body.deposit_tier = allZeroDeposit ? 'zero' : 'full'
      body.deposit_credit_path = 'payscore'
      const orderResp = await ordersApi.batchCreate(body)
      if (orderResp.code === 20000) {
        const orders = orderResp.data?.orders || []
        if (orders.length > 0) {
          const ids = new Set(cartItems.map(item => item.instrument_id || item.id))
          const cart = storage.getJSON(getCartKey(), { items: [] }) || { items: [] }
          storage.setJSON(getCartKey(), { items: cart.items.filter(item => !ids.has(item.instrument_id || item.id)) })
          // #3108: 与 H5 对齐——批量下单成功后清掉结算快照，避免下次复用。
          storage.removeItem(CHECKOUT_SNAPSHOT_KEY)
          eventBus.emit('cartUpdated')
          // #3172 D1: 批量下单后按首单 requires_assessment 走同一下单后路由判定。
          const route = resolvePostOrderRoute({
            orderId: orders[0].order_id,
            requiresAssessment: orders[0].requires_assessment,
          })
          const target = toWeappRoute(route.path)
          Taro.redirectTo({ url: target ? target.url : route.path })
        } else {
          dialog.alert(t("下单成功，但未生成订单"))
        }
      } else {
        if (orderResp.code === 40310) {
          await handleIdentityGateWeapp(orderResp, body)
        } else if (orderResp.code === 40313) {
          dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage(orderResp, '未知错误') }))
        } else {
          dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage(orderResp, '未知错误') }))
        }
      }
    } catch (err) {
      if (err?.code === 40310) {
        // #3004: 40310 以结构化错误抛出（err.code/err.data），此处转成可关闭对话框。
        await handleIdentityGateWeapp(err, body)
      } else if (err?.code === 40313) {
        dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage({ code: err.code, message: err.message }, '未知错误') }))
      } else {
        dialog.alert(t("下单失败: {msg}", { msg: err?.message || '网络错误' }))
      }
    }
    setSubmitting(false)
  }

  const handleSaveGuarantor = async () => {
    if (!newGuarantor.name.trim() || !newGuarantor.phone.trim()) {
      dialog.alert(t("请填写担保人姓名和电话"))
      return
    }
    setSavingGuarantor(true)
    try {
      const resp = await guarantorsApi.create(newGuarantor)
      if (resp.code === 20000) {
        const saved = resp.data
        setGuarantors(prev => [...prev, saved])
        setSelectedGuarantorIds(prev => [...prev, saved.id])
        setNewGuarantor({ name: '', phone: '', company: '', title: '', address: '' })
        setShowAddGuarantor(false)
        dialog.toast(t("担保人已保存"), { icon: 'success' })
      } else {
        dialog.alert(t("保存失败: {msg}", { msg: resolveErrorMessage(resp, '未知错误') }))
      }
    } catch (err) {
      dialog.alert(t("保存失败: {msg}", { msg: err?.message || '网络错误' }))
    }
    setSavingGuarantor(false)
  }

  const toggleGuarantor = (gid) => {
    setSelectedGuarantorIds(prev => prev.includes(gid) ? prev.filter(x => x !== gid) : [...prev, gid])
  }

  if (cartItems.length === 0) {
    return (
      <View style={{ minHeight: '100vh', backgroundColor: '#fafafa', display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
        <Text style={{ color: '#a1a1aa' }}>{t("购物车为空")}</Text>
      </View>
    )
  }

  return (
    <View style={{ height: '100vh', width: '100vw', backgroundColor: '#fafafa', overflow: 'hidden', display: 'flex', flexDirection: 'column', position: 'relative' }}>
      <ScrollView data-testid="checkout-batch-scroll" style={{ width: '100%', flex: '1 1 0%' }} scrollY showScrollbar={false}>
        {/* #3105: 核身警告条（批量结算，与 H5 `/checkout` 批量同文案同操作） */}
        <View style={{ padding: '12px 16px 0' }}>
          <VerifyWarningBar status={user?.id_verify_status || ''} />
        </View>
        <View style={{ padding: 16, margin: 16, backgroundColor: '#fff', borderRadius: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', border: '1px solid #f4f4f5', display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
          <View style={{ textAlign: 'center' }}>
            <Text style={{ fontSize: 12, color: '#a1a1aa', fontWeight: '700' }}>{t('应付合计')}</Text>
            <Text style={{ color: '#C21838', fontSize: 36, fontWeight: '900', letterSpacing: '-0.025em' }}>
              ¥{formatCents(grandTotal)}
            </Text>
          </View>

          <View style={{ width: '100%', borderTop: '1px dashed #e4e4e7', paddingTop: 16, marginTop: 16 }}>
            {groups.map((group) => {
              let groupRent = 0
              group.items.forEach(item => { groupRent += getItemPricing(item).rent })
              const groupSubtotal = groupRent + effectiveGroupDeposit(group)
              return (
                <View key={group.tenant_id || 'unknown'} style={{ backgroundColor: 'rgba(250,250,250,0.4)', borderRadius: 12, padding: 12, marginBottom: 12 }}>
                  <View style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 8 }}>
                    <View style={{ display: 'flex', alignItems: 'center' }}>
                      <Text style={{ marginRight: 4 }}>🏢</Text>
                      <Text style={{ fontSize: 14, fontWeight: '700', color: '#3f3f46', marginRight: 4 }}>{group.tenant_name}</Text>
                      <Text style={{ color: '#d4d4d8', marginRight: 4 }}>|</Text>
                      <Text style={{ marginRight: 4 }}>📍</Text>
                      <Text style={{ fontSize: 14, color: '#52525b' }}>{group.site_name}</Text>
                    </View>
                    <Text style={{ fontSize: 12, color: '#a1a1aa' }}>{group.items.length}{t("件")}</Text>
                  </View>
                  {group.items.map((item) => {
                    const p = getItemPricing(item)
                    const images = parseImages(item.images)
                    const imgSrc = fixImg(images[0] || item.cover || '')
                    return (
                      <View key={item.instrument_id || item.id} style={{ display: 'flex', alignItems: 'center', paddingTop: 6, paddingBottom: 6, borderBottom: '1px solid #f4f4f5' }}>
                        {imgSrc && (
                          <Image src={imgSrc} style={{ width: 32, height: 32, borderRadius: 4, backgroundColor: '#f4f4f5', marginRight: 8, flexShrink: 0 }} />
                        )}
                        <View style={{ flex: '1 1 0%', minWidth: 0 }}>
                          <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{item.sn || item.name}</Text>
                          <Text style={{ fontSize: 10, color: '#a1a1aa' }}>{item.category_name || ''}</Text>
                        </View>
                        <Text style={{ fontSize: 10, color: '#6b7280', flexShrink: 0, marginLeft: 8 }}>
                          {item.rent_qty || 1}{t("天 · ¥")}{formatCents((p.rent || 0))}
                        </Text>
                      </View>
                    )
                  })}
                  <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 4, paddingTop: 4, borderTop: '1px solid rgba(228,228,231,0.6)' }}>
                    <Text style={{ fontSize: 10, color: '#a1a1aa' }}>
                      {Number(effectiveGroupDeposit(group)) === 0 ? '零押金' : `押金 ¥${formatCents(effectiveGroupDeposit(group))}`}
                    </Text>
                    <Text style={{ fontSize: 14, fontWeight: '700', color: '#27272a' }}>{t("小计 ¥")}{formatCents((groupSubtotal || 0))}</Text>
                  </View>
                </View>
              )
            })}
          </View>

          {/* #2299: 批量结算 D1 物流费提醒（与单件同构，按合计有效押金判定） */}
          <Text style={{ ...NOTICE_WARNING, width: '100%' }}>
            {effectiveGrandDeposit === 0
              ? t('尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时我们将选择顺丰快递到付且保价，请注意检查乐器状态后方可支付运费，谢谢您，祝您使用愉快！')
              : t('尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时的物流费届时将从您的押金中扣除，请注意查收并检验乐器状态，谢谢您，祝您使用愉快！')}
          </Text>

          <View style={{ width: '100%', backgroundColor: '#fafafa', padding: 12, borderRadius: 12, fontSize: 11, color: '#a1a1aa', lineHeight: '20px' }}>
            {t("🔒 暖心提示：资产固定押金将在乐器归还、网点网管质检合格后，按原支付渠道原路退回至您的微信零钱。")}
          </View>

          <View style={{ width: '100%', borderTop: '1px dashed #e4e4e7', paddingTop: 16, marginTop: 16 }}>
            <Text style={{ fontSize: 12, fontWeight: '700', color: '#6b7280', marginBottom: 12 }}>{t("📍 收货地址")}</Text>

            {addresses.length > 0 && !useNewAddress && (
              <View style={{ marginBottom: 12 }}>
                {addresses.map(addr => (
                  <View
                    key={addr.id}
                    style={{ display: 'flex', padding: 12, border: selectedAddressId === addr.id ? '1px solid #915F38' : '1px solid #e4e4e7', borderRadius: 8, backgroundColor: selectedAddressId === addr.id ? '#eff6ff' : 'transparent', marginBottom: 8 }}
                    onClick={() => { setSelectedAddressId(addr.id); setUseNewAddress(false) }}
                  >
                    <View style={{ width: 16, height: 16, borderRadius: 999, border: '1px solid #d4d4d8', display: 'flex', alignItems: 'center', justifyContent: 'center', marginTop: 2, marginRight: 12 }}>
                      {selectedAddressId === addr.id && <View style={{ width: 8, height: 8, borderRadius: 999, backgroundColor: '#915F38' }} />}
                    </View>
                    <View style={{ flex: '1 1 0%', fontSize: 12 }}>
                      <Text style={{ fontWeight: '500', color: '#27272a', marginBottom: 4 }}>{addr.recipient_name} · {addr.phone}</Text>
                      <Text style={{ color: '#a1a1aa' }}>{addr.province}{addr.city}{addr.district} {addr.detail}</Text>
                      {addr.is_default && <Text style={{ fontSize: 12, color: '#915F38', marginTop: 2 }}>{t("默认")}</Text>}
                    </View>
                  </View>
                ))}
              </View>
            )}

            {(addresses.length === 0 || useNewAddress) && (
              <View>
                <View style={{ display: 'flex', marginBottom: 8 }}>
                  <View style={{ flex: '1 1 0%', marginRight: 8 }}>
                    <Text style={{ fontSize: 14, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("收货人")}</Text>
                  <Input value={newAddress.recipient_name} onInput={e => setNewAddress(prev => ({ ...prev, recipient_name: e.detail.value }))} placeholder={t("姓名")}
                    style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', height: 44, boxSizing: 'border-box' }} />
                </View>
                <View style={{ flex: '1 1 0%' }}>
                  <Text style={{ fontSize: 14, fontWeight: '500', color: '#374151', marginBottom: 4 }}>{t("电话")}</Text>
                  <Input value={newAddress.phone} onInput={e => setNewAddress(prev => ({ ...prev, phone: e.detail.value }))} placeholder={t("手机号")}
                    style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', height: 44, boxSizing: 'border-box' }} />
                </View>
              </View>
              <View style={{ display: 'flex', marginBottom: 8 }}>
                <View style={{ flex: '1 1 0%', marginRight: 8 }}>
                  <Picker mode="selector" range={provinceNames} value={provinceIdx >= 0 ? provinceIdx : 0}
                      onChange={e => setNewAddress(prev => ({ ...prev, province: provinceNames[e.detail.value], city: '', district: '' }))}>
                      <View style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, color: newAddress.province ? '#000' : '#9ca3af' }}>{newAddress.province || '省'}</View>
                    </Picker>
                  </View>
                  <View style={{ flex: '1 1 0%', marginRight: 8 }}>
                    <Picker mode="selector" range={cityNames} value={cityIdx >= 0 ? cityIdx : 0}
                      onChange={e => setNewAddress(prev => ({ ...prev, city: cityNames[e.detail.value], district: '' }))}>
                      <View style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, color: newAddress.city ? '#000' : '#9ca3af' }}>{newAddress.city || '市'}</View>
                    </Picker>
                  </View>
                  {districtNames.length > 0 && (
                  <View style={{ flex: '1 1 0%' }}>
                    <Picker mode="selector" range={districtNames} value={districtIdx >= 0 ? districtIdx : 0}
                      onChange={e => setNewAddress(prev => ({ ...prev, district: districtNames[e.detail.value] }))}>
                      <View style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, color: newAddress.district ? '#000' : '#9ca3af' }}>{newAddress.district || '区'}</View>
                    </Picker>
                  </View>
                  )}
                </View>
                <Input value={newAddress.detail} onInput={e => setNewAddress(prev => ({ ...prev, detail: e.detail.value }))} placeholder={t("详细地址")}
                  style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', marginBottom: 8 }} />
                <Input value={newAddress.postal_code} onInput={e => setNewAddress(prev => ({ ...prev, postal_code: e.detail.value }))} placeholder={t("邮编")}
                  maxlength={6} style={{ border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14, width: '100%', marginBottom: 8 }} />
                <View style={{ display: 'flex', alignItems: 'center', marginBottom: 8 }} onClick={() => setSaveAddress(!saveAddress)}>
                  <View style={{ width: 16, height: 16, borderRadius: 4, border: '1px solid #d4d4d8', backgroundColor: saveAddress ? '#915F38' : 'transparent', display: 'flex', alignItems: 'center', justifyContent: 'center', marginRight: 8 }}>
                    {saveAddress && <Text style={{ color: '#fff', fontSize: 10 }}>✓</Text>}
                  </View>
                  <Text style={{ fontSize: 12, color: '#6b7280' }}>{t("设置为我的收货地址")}</Text>
                </View>
              </View>
            )}

            {addresses.length > 0 && !useNewAddress && (
              <Text style={{ marginTop: 12, fontSize: 12, color: '#915F38' }} onClick={() => setUseNewAddress(true)}>{t("+ 使用新地址")}</Text>
            )}
            {useNewAddress && addresses.length > 0 && (
              <Text style={{ marginTop: 12, fontSize: 12, color: '#9ca3af' }} onClick={() => setUseNewAddress(false)}>{t("选择已有地址")}</Text>
            )}
          </View>
        </View>

        <View style={{ marginLeft: 16, marginRight: 16, padding: 16, backgroundColor: '#fff', borderRadius: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', display: 'flex', alignItems: 'center', justifyContent: 'space-between', border: '1px solid #f4f4f5' }}>
          <View style={{ display: 'flex', alignItems: 'center' }}>
            <Text style={{ fontSize: 24, marginRight: 12 }}>🟢</Text>
            <View>
              <Text style={{ fontSize: 16, fontWeight: '900', color: '#000' }}>{t("微信支付")}</Text>
              <Text style={{ fontSize: 11, color: '#a1a1aa' }}>{t("亿万用户的安全选择")}</Text>
            </View>
          </View>
          <Text style={{ fontSize: 14, fontWeight: '900', color: '#f97316' }}>✓</Text>
        </View>
        {/* #3371：留白 spacer 必须是滚动内容的最后一个子节点，否则不抬高 scrollHeight。 */}
        <View data-testid="checkout-batch-bottom-spacer" style={{ width: '100%', height: barClearance }} />
      </ScrollView>

      <View id="checkout-batch-bar" data-testid="checkout-batch-bar" style={{ position: 'absolute', bottom: 0, left: 0, right: 0, backgroundColor: '#fff', padding: 16, paddingBottom: 24 + safeBottom, borderTop: '1px solid #f4f4f5', zIndex: 50, display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
        <View style={{ paddingLeft: 8, paddingRight: 8 }}>
          <Text style={NOTICE_LEGAL}>
            {t('下单之前请您仔细阅读《租用服务协议》、《平台规则文档》、《乐器损耗与赔偿标准》细则')}
          </Text>
        </View>
        <Button
          onClick={handleSubmit}
          disabled={submitting}
          style={{ width: '100%', margin: 0, backgroundColor: submitting ? 'rgba(185,142,95,0.5)' : '#B98E5F', color: '#fff', fontWeight: '800', fontSize: 16, height: 48, borderRadius: 999, boxShadow: '0 4px 6px -1px rgba(0,0,0,0.1)', display: 'flex', alignItems: 'center', justifyContent: 'center', letterSpacing: '0.05em' }}
        >
          {submitting ? '处理中...' : `确认支付 ¥${formatCents(grandTotal)}`}
        </Button>
      </View>
    </View>
  )
}

export default function Checkout() {
  const instance = Taro.getCurrentInstance()
  const { id, resume_pending } = instance.router?.params || {}
  const nav = (url) => { Taro.navigateTo({ url }) }
  // #2964：确认订单页属顾客域（weapp 是独立实现，不是 H5 薄壳）。员工身份只渲染
  // 阻断视图；Home 是 tabBar 页，动作必须走 switchTab（navigateTo 会静默失败）。
  if (isStaffRole()) {
    return (
      <View
        data-testid="checkout-staff-blocked"
        style={{ backgroundColor: '#FDFBF7', minHeight: '100vh', display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', padding: 24, gap: 12 }}
      >
        <Text style={{ fontSize: 64, opacity: 0.2, lineHeight: '72px' }}>🧾</Text>
        <Text style={{ fontSize: 16, fontWeight: 900, color: '#3f3f46', textAlign: 'center' }}>员工账户不支持下单</Text>
        <Text style={{ fontSize: 13, color: '#a1a1aa', textAlign: 'center' }}>请切换到顾客身份后使用</Text>
        <Text
          data-testid="checkout-staff-go-home"
          onClick={() => Taro.switchTab({ url: '/pages-weapp/home/index' })}
          style={{ marginTop: 8, color: '#2563eb', fontWeight: 700, fontSize: 14, borderBottom: '1px solid #2563eb', paddingBottom: 2 }}
        >去首页</Text>
      </View>
    )
  }
  if (id) {
    return <SingleCheckout id={id} nav={nav} resumePending={resume_pending || ''} />
  }
  return <BatchCheckout nav={nav} />
}
