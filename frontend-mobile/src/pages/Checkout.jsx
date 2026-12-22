import { useState, useEffect, useMemo, useRef, useLayoutEffect } from 'react'
import { formatCents } from '../utils/money'
import { useNavigate, useSearchParams } from 'react-router-dom'
import { View, Text, Image, Button, ScrollView, Input } from '@tarojs/components'
import { apiFetch, getToken, redirectToLogin, addressesApi, ordersApi, getCartKey , resolveErrorMessage, guarantorsApi } from '../services/api'
import { ArrowLeft, MapPin, Clock, Calendar, Plus, CheckCircle } from 'lucide-react'
import dayjs from 'dayjs'
import { dialog, env, session, storage, eventBus, getInputValue } from '../platform'
import { getAppConfig } from '../platform/init'
import { resolvePostOrderRoute, resolveAssessmentEnabled } from '../utils/creditFlow.mjs'
import { calculateDays, calculateEndDate } from '../utils/daycalc'
import { formatBeijingDate } from '../utils/format'
import { t } from '../i18n'
import regions from '../data/regions.json'
import IdPhotoUploader from '../components/IdPhotoUploader'
import VerifyWarningBar from '../components/VerifyWarningBar'
import { rentDaysInputState, rentDaysCommitState, rentDaysStepState } from '../utils/rentDays.mjs'
import { addressValidationMessage, saveCheckoutAddress } from '../utils/addressFlow.mjs'
import { CHECKOUT_SNAPSHOT_KEY, resolveCheckoutItems } from '../utils/checkoutSelection.mjs'
import { isStaffRole } from '../utils/role'
import { identityGateTarget, identityGateMessage } from '../utils/identityGate'
import { cachePendingOrder } from '../utils/pendingOrderCache'
import { NOTICE_LEGAL, NOTICE_WARNING } from '../utils/noticeStyles.mjs'
import { computeBarClearance, CHECKOUT_BAR_MIN_CLEARANCE } from '../utils/scrollLayout'
import { safeBottomPadding } from '../utils/safeArea'
import { fetchWaiverEligibility, secondDocVerifiedOf, downloadGuaranteeContractTemplate } from '../utils/depositWaiver'

const CHECKOUT_DAYS_OPTIONS = { min: 1, max: 730, fallback: 1 }

// #3005: 40310 的调用点收敛——先暂存（文案与事实一致），再弹**可关闭**对话框；
// 用户取消 → 零导航（表单与暂存订单都保留）。#3004 之后 40310 由 api 层以结构化错误
// 抛出（err.code/err.data），返回码形态（resp.code）同样兼容。
async function handleIdentityGate(resp, body, go) {
  const cached = await cachePendingOrder(body)
  const confirmed = await dialog.confirm(identityGateMessage(resp?.message, cached) + '，是否前往完成实名认证？')
  if (confirmed) go(identityGateTarget(resp?.data?.reasons))
}

// #3005 D1: 40310 时先暂存再询问——「订单已为您暂存」的文案必须与实际缓存结果一致。
// 暂存动作的 owner 是 `utils/pendingOrderCache.js`（Rev 2 D11），本文件不再自带实现。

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
  const days = item.rent_qty || 30
  const dailyRent = item.daily_rent || 0
  const rent = item.pricing_v2?.tiers?.length
    ? computeTieredRent(item.pricing_v2, days, item.pricing_v2.base_daily_rate || dailyRent)
    : dailyRent * days
  const deposit = item.pricing_v2?.deposit ?? item.deposit ?? 0
  const depositReduced = item.pricing_v2?.deposit_reduced ?? null
  const shippingFee = item.shipping_fee || 0
  return { dailyRent, deposit, depositReduced, rent, shippingFee }
}

function SingleCheckout({ id, navigate, resumePending }) {
  const [instrument, setInstrument] = useState(null)
  const [pricingV2, setPricingV2] = useState(null)
  const [addresses, setAddresses] = useState([])
  const [loading, setLoading] = useState(true)
  const [submitting, setSubmitting] = useState(false)
  const [user, setUser] = useState(null)
  const [waiver, setWaiver] = useState(null)
  const [selectedAddressId, setSelectedAddressId] = useState('')
  const [discountCode, setDiscountCode] = useState('')
  const [discountInfo, setDiscountInfo] = useState(null)
  const [discountChecking, setDiscountChecking] = useState(false)
  const [useNewAddress, setUseNewAddress] = useState(false)
  const [newAddress, setNewAddress] = useState({ recipient_name: '', phone: '', province: '', city: '', district: '', detail: '', postal_code: '' })
  const [saveAddress, setSaveAddress] = useState(true)
  const [days, setDays] = useState(30)
  const [daysInputText, setDaysInputText] = useState('30')
  const [rentalCalc, setRentalCalc] = useState(null)
  const [rentalCalcLoading, setRentalCalcLoading] = useState(false)
  // #2357（Owner 2026-11-15 改判）：差额押金在确认页用拉杆选择，需 2 位担保人。
  const [depositTierState, setDepositTierState] = useState('full')
  const depositWaived = depositTierState === 'reduced'
  const [guarantors, setGuarantors] = useState([])
  const [selectedGuarantorIds, setSelectedGuarantorIds] = useState([])
  const [showAddGuarantor, setShowAddGuarantor] = useState(false)
  const [newGuarantor, setNewGuarantor] = useState({ name: '', phone: '', company: '', title: '', address: '', id_card_no: '' })
  const [gPhotoFront, setGPhotoFront] = useState('')
  const [gPhotoBack, setGPhotoBack] = useState('')
  const [gPhotoOther, setGPhotoOther] = useState('')
  const [savingGuarantor, setSavingGuarantor] = useState(false)
  const selectedCheckoutProvince = regions.find(r => r.name === newAddress.province)
  const selectedCheckoutCity = selectedCheckoutProvince ? selectedCheckoutProvince.children.find(c => c.name === newAddress.city) : null
  const checkoutDistrictNames = selectedCheckoutCity ? selectedCheckoutCity.children.map(d => d.name) : []
  const hasCheckoutDistrict = checkoutDistrictNames.length > 0
  const effectiveNewAddress = hasCheckoutDistrict ? newAddress : { ...newAddress, district: '' }

  useEffect(() => {
    const token = getToken()
    if (!token) {
      session.setItem('post_auth_redirect', `/checkout?id=${id}`)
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

        try {
          const guarResp = await apiFetch(`${env.apiBaseUrl}/user/guarantors`)
          const guarResult = await guarResp.json()
          if (guarResult.code === 20000) {
            setGuarantors(Array.isArray(guarResult.data) ? guarResult.data : guarResult.data?.list || [])
          }
        } catch (e) { console.error('Failed to load guarantors:', e) }
      } catch (err) {
        console.error('Failed to load checkout data:', err)
      }
      setLoading(false)
    }
    loadData()
  }, [id])

  // #2041: 回跳续提（?resume_pending=<id>）——先校验乐器仍可租，已被租出则清理暂存并提示失效；可租则回填续航天数/优惠码
  useEffect(() => {
    if (!resumePending || !instrument) return
    let cancelled = false
    const resume = async () => {
      if (instrument.stock_status !== 'available') {
        try { await apiFetch(`${env.apiBaseUrl}/user/pending-orders/${resumePending}`, { method: 'DELETE' }) } catch { /* 清理失败不阻断提示 */ }
        if (cancelled) return
        await dialog.alert(t("该乐器已被租出，暂存的待提交订单已失效"))
        if (!cancelled) navigate(-1)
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
        if (cached.payload.discount_code) setDiscountCode(cached.payload.discount_code)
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
  // #2357: 默认全额；打开「差额押金」拉杆后按 deposit_reduced 计价。
  const effectiveDeposit = depositWaived && canReduceDeposit ? Number(depositReduced) : (isZeroDeposit ? 0 : deposit)
  // Shipping fee is not determined at order time (#1570): staff fills the
  // actual fee at dispatch, not charged at checkout.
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

  const handleApplyDiscount = async () => {
    const code = discountCode.trim()
    if (!code) return
    setDiscountChecking(true)
    try {
      const resp = await apiFetch(`${env.apiBaseUrl}/discount-codes/apply`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ code }),
      })
      const result = await resp.json()
      if (result.code === 20000 && result.data) {
        setDiscountInfo(result.data)
        dialog.alert(`优惠码有效：${result.data.policy_name}（租金${((1 - result.data.rent_discount) * 100).toFixed(0)}%折扣）`)
      } else {
        setDiscountInfo(null)
        dialog.alert(resolveErrorMessage(result, '优惠码无效'))
      }
    } catch (e) {
      setDiscountInfo(null)
      dialog.alert(t("优惠码校验失败"))
    }
    setDiscountChecking(false)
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
      const resp = await apiFetch(`${env.apiBaseUrl}/user/guarantors`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          ...newGuarantor,
          id_photo_front: gPhotoFront,
          id_photo_back: gPhotoBack,
          other_cert_photo: gPhotoOther,
        }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        const g = result.data
        setGuarantors(prev => [...prev, g])
        setSelectedGuarantorIds(prev => prev.includes(g.id) ? prev : [...prev, g.id])
        setNewGuarantor({ name: '', phone: '', company: '', title: '', address: '', id_card_no: '' })
        setGPhotoFront('')
        setGPhotoBack('')
        setGPhotoOther('')
        setShowAddGuarantor(false)
        dialog.alert(t("担保人已保存"))
      } else {
        dialog.alert(t("保存失败: {msg}", { msg: resolveErrorMessage(result, '未知错误') }))
      }
    } catch (err) {
      dialog.alert(t("保存失败: {msg}", { msg: err?.message || '网络错误' }))
    }
    setSavingGuarantor(false)
  }

  const toggleGuarantor = (guarantorId) => {
    setSelectedGuarantorIds(prev => prev.includes(guarantorId) ? prev.filter(x => x !== guarantorId) : [...prev, guarantorId])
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
    if (!getToken()) { dialog.alert(t("请先登录才能下单")); return }
    // #3161: zero-deposit order requires an approved second certificate.
    if (isZeroDeposit && secondDocVerified === false) {
      dialog.alert(t("零押金租赁需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核"))
      return
    }
    // #2357: 差额档需 ≥2 位本人担保人（确认页选择）
    if (depositWaived && canReduceDeposit && selectedGuarantorIds.length < 2) {
      dialog.alert(t("差额押金订单需至少选择 2 位担保人"))
      return
    }
    if (!useNewAddress && !selectedAddressId) {
      dialog.alert(t("请选择收货地址"))
      return
    }
    // #2774: 必填集合与后端 #2765 同口径（district 可选），避免必然失败的保存/下单
    if (useNewAddress) {
      const invalidAddress = addressValidationMessage(effectiveNewAddress)
      if (invalidAddress) { dialog.alert(invalidAddress); return }
    }

    setSubmitting(true)
      let body = null
    try {
      let deliveryAddress = null

      if (useNewAddress) {
        if (saveAddress) {
          // #2774 / #2979：保存失败不再静默；40002（地址不合法）与 40900（重复地址）都中止
          // 本次下单，其它错误提示后继续。提示必须 await —— 弹窗未关不得建单/跳评测页。
          const savedAddress = await saveCheckoutAddress({ address: effectiveNewAddress, createAddress: addressesApi.create })
          if (savedAddress.message) await dialog.alert(savedAddress.message)
          if (savedAddress.blocked) {
            // #2979：重复地址 → 自动选中后端下发的既有地址，本次提交到此为止。
            if (savedAddress.duplicate && savedAddress.addressId) await selectExistingAddress(savedAddress.addressId)
            setSubmitting(false)
            return
          }
        }
        deliveryAddress = `${effectiveNewAddress.recipient_name} ${effectiveNewAddress.phone} ${effectiveNewAddress.province}${effectiveNewAddress.city}${effectiveNewAddress.district} ${effectiveNewAddress.detail}${effectiveNewAddress.postal_code ? ' ' + effectiveNewAddress.postal_code : ''}`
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
      if (discountCode.trim()) body.discount_code = discountCode.trim()
      // #2357: 档位随下单提交（差额档附带担保人；信用路径统一 payscore）
      body.deposit_tier = isZeroDeposit ? 'zero' : (depositWaived && canReduceDeposit ? 'reduced' : 'full')
      body.deposit_credit_path = 'payscore'
      if (body.deposit_tier === 'reduced') body.guarantor_ids = selectedGuarantorIds

      const resp = await ordersApi.create(body)
      if (resp.code === 20000 || resp.code === 20100) {
        // #2041: 续提成功 → 清理暂存的待提交订单
        if (resumePending) {
          apiFetch(`${env.apiBaseUrl}/user/pending-orders/${resumePending}`, { method: 'DELETE' }).catch(() => {})
        }
        const orderId = resp.data?.order_id
        if (orderId) {
          // #3172 D1: 下单后路由唯一判定（requires_assessment=false → 支付页；
          // true/缺失 → 评测页，fail-closed）。
          const route = resolvePostOrderRoute({
            orderId,
            requiresAssessment: resp.data?.requires_assessment,
          })
          navigate(route.path)
        } else {
          navigate('/success', { replace: true })
        }
      } else if (resp.code === 40310) {
        await handleIdentityGate(resp, body, navigate)
      } else if (resp.code === 40313) {
        dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage(resp, '未知错误') }))
      } else {
        dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage(resp, '未知错误') }))
      }
    } catch (err) {
      if (err?.code === 40310) {
        // #3004: 40310 以结构化错误抛出（err.code/err.data），此处转成可关闭对话框。
        await handleIdentityGate(err, body, navigate)
      } else if (err?.code === 40313) {
        // #3161: 差额档第二证件门禁按可关闭对话框展示后端原文，不新增全局跳转。
        dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage({ code: err.code, message: err.message }, '未知错误') }))
      } else {
        dialog.alert(t("下单失败: {msg}", { msg: err?.message || '网络错误' }))
      }
    }
    setSubmitting(false)
  }

  const inputClass = 'w-full border border-gray-300 rounded-lg px-3 py-2 text-sm focus:border-brand-primary'
  const labelClass = 'block text-sm font-medium text-gray-700 mb-1'

  if (loading) return <View className="min-h-screen flex items-center justify-center"><Text className="text-zinc-400">{t("加载中...")}</Text></View>
  if (!instrument) return <View className="min-h-screen flex items-center justify-center"><Text className="text-zinc-400">{t("乐器不存在")}</Text></View>

  return (
    <View className="min-h-screen pb-44" style={{ backgroundColor: '#FDFBF7' }}>
      <View className="px-4 pt-4 pb-3 flex items-center gap-2" style={{ backgroundImage: 'linear-gradient(to bottom, #FDF4E7, #FFFFFF)' }}>
        <ArrowLeft size={20} className="text-black cursor-pointer" onClick={() => navigate(-1)} />
        <Text className="text-lg font-black text-black">{t("确认订单")}</Text>
      </View>

      <View className="p-4">
        {/* #1792 T4: 核身警告条（仅警告不阻断提交） */}
        <VerifyWarningBar status={user?.id_verify_status || ''} navigate={navigate} />
        <View className="mb-3">
          <Text className="font-black text-black">{t("租赁乐器")}</Text>
          <View className="flex gap-3 mt-2">
            <Image src={instrument?.cover_image || instrument?.images?.[0]} mode="aspectFill" className="w-20 h-20 object-cover rounded-lg" style={{ backgroundColor: "#FDF4E7" }} />
            <View className="flex-1 justify-center">
              <Text className="font-black text-sm text-black">{instrument?.name || instrument?.sn}</Text>
              <Text className="text-xs text-zinc-500">{instrument?.category_name}</Text>
              {/* #1937: 受控商户 —— 合作商户占位 + 中转网点地址（后端 instrument.transit_info 已下发） */}
              {instrument?.transit_info ? (
                <View>
                  <Text className="text-xs text-zinc-400">{t("商户: 合作商户（中转发货）")}</Text>
                  {instrument.transit_info.address && <Text className="text-xs text-zinc-400">{t("中转地址:")} {instrument.transit_info.address}</Text>}
                </View>
              ) : (instrument?.site_name && <Text className="text-xs text-zinc-400">{t("网点:")} {instrument.site_name}</Text>)}
            </View>
          </View>
        </View>

        {/* #2357（Owner 2026-11-15 改判）：差额押金回到确认页，用拉杆展开；
            全额押金=0 的乐器不显示（零押金场景）。 */}
        {hasReducedTier && secondDocVerified === false && (
          <View className="bg-white rounded-2xl shadow-sm px-4 py-3 mb-3">
            <Text className="text-xs text-amber-700">{t("差额押金需先完成第二证件认证")}</Text>
          </View>
        )}

        {canReduceDeposit && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mb-3">
            <View
              style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}
              onClick={() => setDepositTierState(depositWaived ? 'full' : 'reduced')}
            >
              <View style={{ flex: 1 }}>
                <Text className="font-black text-black">{t('差额押金')}</Text>
                <Text className="block text-xs text-zinc-400 mt-0.5">
                  {t(resolveAssessmentEnabled(getAppConfig()) ? '需 2 位担保人 + 微信信用评测' : '需 2 位担保人')}
                </Text>
              </View>
              <Text className="font-medium" style={{ marginRight: 12 }}>¥{formatCents(Number(depositReduced))}</Text>
              <View style={{ width: 44, height: 24, borderRadius: 12, backgroundColor: depositWaived ? '#915F38' : '#d4d4d8', position: 'relative', flexShrink: 0 }}>
                <View style={{ position: 'absolute', top: 2, left: depositWaived ? 22 : 2, width: 20, height: 20, borderRadius: 10, backgroundColor: '#fff', transition: 'left 0.2s' }} />
              </View>
            </View>
            {depositWaived && (
              <View className="bg-amber-50 border border-amber-100 rounded-lg px-3 py-2 mt-3">
                <Text className="text-xs text-amber-700 leading-relaxed">
                  {t("应提供两位担保人的联系方式。我们的员工将会与他们联系确认，若担保人不符合要求，订单将被取消并退款。")}
                </Text>
              </View>
            )}
          </View>
        )}

        {depositWaived && canReduceDeposit && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mb-3">
            <Text className="font-black text-black mb-1">{t("担保人信息")}</Text>
            <View data-testid="guarantee-template-download" className="mb-2" onClick={() => downloadGuaranteeContractTemplate(env.apiBaseUrl)}>
              <Text className="text-xs text-brand-primary underline">{t("下载担保合同模板")}</Text>
            </View>
            <Text className="text-zinc-400 mb-3">{t("已选")} {selectedGuarantorIds.length}/2</Text>
            {guarantors.length > 0 && (
              <View className="mb-3">
                {guarantors.map((g, gi) => (
                  <label
                    key={g.id}
                    className={`flex items-start gap-3 p-3 border rounded-lg cursor-pointer ${gi > 0 ? 'mt-2' : ''} ${
                      selectedGuarantorIds.includes(g.id) ? 'border-brand-primary bg-blue-50' : 'border-gray-200'
                    }`}
                  >
                    <input
                      type="checkbox"
                      checked={selectedGuarantorIds.includes(g.id)}
                      onChange={() => toggleGuarantor(g.id)}
                      className="mt-1"
                    />
                    <View className="flex-1 text-sm">
                      <Text className="font-medium">{g.name} · {g.phone}</Text>
                      {(g.company || g.title) && <Text className="block text-xs text-gray-400">{[g.company, g.title].filter(Boolean).join(' / ')}</Text>}
                      {g.address && <Text className="block text-xs text-gray-400">{g.address}</Text>}
                    </View>
                  </label>
                ))}
              </View>
            )}
            {showAddGuarantor ? (
              <View className="bg-gray-50 rounded-lg p-3">
                <View className="grid grid-cols-2 gap-2">
                  <input className={inputClass} value={newGuarantor.name} onChange={e => setNewGuarantor(prev => ({ ...prev, name: e.target.value }))} placeholder={t("姓名")} />
                  <input className={inputClass} value={newGuarantor.phone} onChange={e => setNewGuarantor(prev => ({ ...prev, phone: e.target.value }))} placeholder={t("联系电话")} />
                </View>
                <View className="mt-2">
                  <input className={inputClass} value={newGuarantor.company} onChange={e => setNewGuarantor(prev => ({ ...prev, company: e.target.value }))} placeholder={t("工作单位")} />
                </View>
                <View className="mt-2">
                  <input className={inputClass} value={newGuarantor.title} onChange={e => setNewGuarantor(prev => ({ ...prev, title: e.target.value }))} placeholder={t("职务")} />
                </View>
                <View className="mt-2">
                  <input className={inputClass} value={newGuarantor.address} onChange={e => setNewGuarantor(prev => ({ ...prev, address: e.target.value }))} placeholder={t("地址（选填）")} />
                </View>
                <View className="mt-2">
                  <input className={inputClass} value={newGuarantor.id_card_no} onChange={e => setNewGuarantor(prev => ({ ...prev, id_card_no: e.target.value }))} placeholder={t("18位身份证号")} />
                </View>
                <View className="flex gap-2 mt-2">
                  <View className="flex-1 flex flex-col items-center text-center">
                    <Text className="text-gray-500 mb-1">{t("身份证正面*")}</Text>
                    <IdPhotoUploader side="front" uploadPath="/upload" onChange={onFrontPhotoChange} />
                  </View>
                  <View className="flex-1 flex flex-col items-center text-center">
                    <Text className="text-gray-500 mb-1">{t("身份证反面*")}</Text>
                    <IdPhotoUploader side="back" uploadPath="/upload" onChange={setGPhotoBack} />
                  </View>
                  <View className="flex-1 flex flex-col items-center text-center">
                    <Text className="text-gray-500 mb-1">{t("担保合同*")}</Text>
                    <IdPhotoUploader side="other" uploadPath="/upload" label={t("担保合同")} onChange={setGPhotoOther} />
                  </View>
                </View>
                <View className="flex gap-2 mt-3">
                  <Button onClick={handleSaveGuarantor} disabled={savingGuarantor} style={{ flex: 1, backgroundColor: '#B98E5F', color: '#fff', borderRadius: 8, fontSize: 14, border: 'none' }}>
                    <Text style={{ color: '#fff', fontSize: 14 }}>{savingGuarantor ? '保存中...' : '保存'}</Text>
                  </Button>
                  <Button onClick={() => setShowAddGuarantor(false)} style={{ flex: 1, backgroundColor: '#f4f4f5', color: '#71717a', borderRadius: 8, fontSize: 14, border: 'none' }}>
                    <Text style={{ color: '#71717a', fontSize: 14 }}>{t("取消")}</Text>
                  </Button>
                </View>
              </View>
            ) : (
              <Button onClick={() => setShowAddGuarantor(true)} style={{ backgroundColor: '#f4f4f5', color: '#71717a', borderRadius: 8, fontSize: 14, border: 'none', padding: '10px 0' }}>
                <Text style={{ color: '#71717a', fontSize: 14 }}>{t("+ 新增担保人")}</Text>
              </Button>
            )}
          </View>
        )}

        <View className="bg-white rounded-2xl shadow-sm p-4 mb-3">
          <Text className="font-black text-black mb-3 flex items-center gap-2">
            <Calendar size={16} className="text-brand-primary" />
            {t("租期选择")}
          </Text>
          <View className="flex items-center gap-3">
            <Button
              onClick={() => handleDaysStep(-1)}
              className="w-10 h-10 border rounded-lg text-lg font-medium text-gray-500"
            >−</Button>
            <input
              type="number"
              min={1}
              max={730}
              value={daysInputText}
              onChange={e => handleDaysInput(e.target.value)}
              onBlur={handleDaysCommit}
              className="flex-1 text-center text-xl font-bold border rounded-lg py-2"
            />
            <Button
              onClick={() => handleDaysStep(1)}
              className="w-10 h-10 border rounded-lg text-lg font-medium text-gray-500"
            >+</Button>
            <Text className="text-sm text-gray-500">{t("天")}</Text>
          </View>
          <View className="mt-2 text-xs text-gray-400 flex items-center gap-1">
            <Clock size={12} />
            {t("预计归还:")} {formatBeijingDate(returnDate)}
            {pricingV2?.tiers?.length > 0 && <Text className="ml-1">{t("· 阶梯计价")}</Text>}
          </View>
        </View>

        <View className="bg-white rounded-2xl shadow-sm p-4 mb-3">
          <Text className="font-black text-black mb-3">{t("费用明细")}</Text>
          <View className="text-sm">
            {/* 费用主体 */}
            <View>
              <View className="flex justify-between items-center mb-2">
                <Text className="text-zinc-400">{t("租金 (")}{days}{t("天)")}</Text>
                <Text className="font-medium flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents(totalRent)}</Text>
              </View>
              <View className="flex justify-between items-center">
                <Text className="text-zinc-400">{t("押金")}</Text>
                {isZeroDeposit ? (
                  <Text className="text-green-600 font-medium flex-shrink-0 ml-auto whitespace-nowrap">{t("¥0（零押金）")}</Text>
                ) : (
                  <Text className="font-medium flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents((deposit || 0))}</Text>
                )}
              </View>
            </View>

            {/* 阶梯定价说明 */}
            {pricingV2?.tiers?.length > 0 && (
              <View className="bg-zinc-50 rounded-lg px-3 py-2.5 mt-3">
                <View className="flex items-center gap-1 mb-1">
                  <Text className="text-xs text-zinc-500 font-medium">{t("阶梯定价")}</Text>
                </View>
                <View>
                  {pricingV2.tiers.map((tier, i) => {
                    const prevMax = i > 0 ? pricingV2.tiers[i - 1].days_max : 0
                    const range = tier.days_max > 0 ? `${prevMax + 1}-${tier.days_max}天` : `${prevMax + 1}天以上`
                    return (
                      <View key={i} className="flex justify-between text-xs mb-1">
                        <Text className="text-zinc-400">{range}</Text>
                        <Text className="text-zinc-600 font-medium">¥{formatCents(Number(tier.daily_rate))}{t("/天")}</Text>
                      </View>
                    )
                  })}
                </View>
              </View>
            )}

            {/* 优惠码 */}
            <View className="flex items-center gap-2 mt-3">
              <Input
                value={discountCode}
                onInput={e => setDiscountCode(getInputValue(e))}
                placeholder={t("优惠码（选填）")}
                className="flex-1 border rounded-lg px-3 py-2 text-sm"
                style={{ flex: 1, border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14 }}
              />
              <Button
                size="mini"
                disabled={discountChecking}
                onClick={handleApplyDiscount}
                style={{ backgroundColor: '#915F38', color: '#fff', borderRadius: 8, fontSize: 13 }}
              >
                <Text style={{ color: '#fff', fontSize: 13 }}>{discountChecking ? '校验中...' : '使用'}</Text>
              </Button>
            </View>
            {discountInfo && (
              <View className="flex justify-between text-green-600 text-xs mt-2">
                <Text className="font-medium">{t("优惠(")}{discountInfo.policy_name})</Text>
                <Text className="font-bold">-{(1 - discountInfo.rent_discount) * 100}%</Text>
              </View>
            )}

            {/* 合计 */}
            <View className="border-t pt-3 mt-3 flex justify-between items-center">
              <Text className="font-black text-zinc-900 text-base">{t("合计")}</Text>
              <Text className="text-brand-primary font-black text-lg flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents(totalAmount)}</Text>
            </View>
            <Text className="text-zinc-400 text-right mt-1">{t("租金 ¥")}{formatCents(totalRent)} {t("+ 押金 ¥")}{formatCents((deposit || 0))}</Text>
            {effectiveDeposit === 0 ? (
              // #1732: 0 押金订单（乐器本身 0 押金或免押金）→ 快递到付文案
              <Text style={NOTICE_WARNING}>{t("尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时我们将选择顺丰快递到付且保价，请注意检查乐器状态后方可支付运费，谢谢您，祝您使用愉快！")}</Text>
            ) : (
              // #1732: 已付押金订单 → 押金扣除文案
              <Text style={NOTICE_WARNING}>{t("尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时的物流费届时将从您的押金中扣除，请注意查收并检验乐器状态，谢谢您，祝您使用愉快！")}</Text>
            )}
          </View>
        </View>

        <View className="bg-white rounded-2xl shadow-sm p-4 mb-3">
          <Text className="font-black text-black mb-3 flex items-center gap-2">
            <MapPin size={16} className="text-brand-primary" />
            {t("收货地址")}
          </Text>

          {addresses.length > 0 && !useNewAddress && (
            <View className="mb-3">
              {addresses.map((addr, ai) => (
                <label
                  key={addr.id}
                  className={`flex items-start gap-3 p-3 border rounded-lg cursor-pointer ${ai > 0 ? 'mt-2' : ''} ${
                    selectedAddressId === addr.id ? 'border-brand-primary bg-blue-50' : 'border-gray-200'
                  }`}
                >
                  <input
                    type="radio"
                    name="address"
                    checked={selectedAddressId === addr.id}
                    onChange={() => { setSelectedAddressId(addr.id); setUseNewAddress(false) }}
                    className="mt-1"
                  />
                  <View className="flex-1 text-sm">
                    <Text className="font-medium">{addr.recipient_name} · {addr.phone}</Text>
                    <Text className="text-xs text-gray-400">{addr.province}{addr.city}{addr.district} {addr.detail}</Text>
                    {addr.is_default && <Text className="text-xs text-brand-primary">{t("默认")}</Text>}
                  </View>
                </label>
              ))}
            </View>
          )}

          {(addresses.length === 0 || useNewAddress) && (
            <View>
              <View className="grid grid-cols-2 gap-2">
                <View>
                  <label className={labelClass}>{t("收货人")}</label>
                  <input className={inputClass} value={newAddress.recipient_name} onChange={e => setNewAddress(prev => ({ ...prev, recipient_name: e.target.value }))} placeholder={t("姓名")} />
                </View>
                <View>
                  <label className={labelClass}>{t("电话")}</label>
                  <input className={inputClass} value={newAddress.phone} onChange={e => setNewAddress(prev => ({ ...prev, phone: e.target.value }))} placeholder={t("手机号")} />
                </View>
              </View>
              <View className={`grid ${hasCheckoutDistrict ? 'grid-cols-3' : 'grid-cols-2'} gap-2 mt-3`}>
                <select className={inputClass} value={newAddress.province} onChange={e => setNewAddress(prev => ({ ...prev, province: e.target.value, city: '', district: '' }))}>
                  <option value="">{t("省")}</option>
                  {regions.map((r, i) => <option key={i} value={r.name}>{r.name}</option>)}
                </select>
                <select className={inputClass} value={newAddress.city} onChange={e => setNewAddress(prev => ({ ...prev, city: e.target.value, district: '' }))}>
                  <option value="">{t("市")}</option>
                  {selectedCheckoutProvince ? selectedCheckoutProvince.children.map((c, i) => <option key={i} value={c.name}>{c.name}</option>) : null}
                </select>
                {hasCheckoutDistrict && (
                  <select className={inputClass} value={newAddress.district} onChange={e => setNewAddress(prev => ({ ...prev, district: e.target.value }))}>
                    <option value="">{t("区")}</option>
                    {checkoutDistrictNames.map((d, i) => <option key={i} value={d}>{d}</option>)}
                  </select>
                )}
              </View>
              <View className="mt-3">
                <input className={inputClass} value={newAddress.detail} onChange={e => setNewAddress(prev => ({ ...prev, detail: e.target.value }))} placeholder={t("详细地址")} />
              </View>
              <View className="mt-3">
                <input className={inputClass} value={newAddress.postal_code} onChange={e => setNewAddress(prev => ({ ...prev, postal_code: e.target.value }))} placeholder={t("邮编")} pattern="\d{6}" maxLength={6} inputMode="numeric" title={t("请输入6位数字邮编")} />
              </View>
              <label className="flex items-center gap-2 text-sm text-gray-500 cursor-pointer mt-3">
                <input type="checkbox" checked={saveAddress} onChange={e => setSaveAddress(e.target.checked)} />
                {t("设置为我的收货地址")}
              </label>
            </View>
          )}

          {addresses.length > 0 && !useNewAddress && (
            <Button
              onClick={() => setUseNewAddress(true)}
              className="mt-3 text-sm text-brand-primary flex items-center gap-1"
            >
              <Plus size={14} /> {t("使用新地址")}
            </Button>
          )}
          {useNewAddress && addresses.length > 0 && (
            <Button
              onClick={() => setUseNewAddress(false)}
              className="mt-3 text-sm text-gray-400"
            >
              {t("选择已有地址")}
            </Button>
          )}
        </View>

        <View className="bg-amber-50 border border-amber-100 rounded-2xl p-4 text-sm text-amber-700 mb-3">
          <Text className="font-medium mb-1">{t("租赁须知")}</Text>
          <ul className="text-xs text-amber-600">
            <li>{t("· 提交即生成订单，需在10分钟内完成支付")}</li>
            <li className="mt-1">{t("· 超时未支付订单将自动取消")}</li>
            <li className="mt-1">{t("· 发货前可取消订单免手续费")}</li>
            <li className="mt-1">{t("· 押金在归还验收后原路退还")}</li>
          </ul>
        </View>
      </View>

      <View className="fixed bottom-0 left-0 right-0 bg-white border-t border-zinc-100 p-4 safe-area-pb">
        <View className="flex items-center justify-between mb-2">
          <Text className="text-sm text-zinc-400">{t("应付总额")}</Text>
          <Text className="text-xl font-black" style={{ color: '#915F38' }}>¥{formatCents(totalAmount)}</Text>
        </View>
        <Text style={{ ...NOTICE_LEGAL, padding: '0 4px' }}>
          {t('下单之前请您仔细阅读《租用服务协议》、《平台规则文档》、《乐器损耗与赔偿标准》细则')}
        </Text>
        {/* #2406：主 CTA 固定 48px 高（业界惯例 44~48），不再用上下 padding 撑高 */}
        <Button
          onClick={handleSubmit}
          disabled={submitting}
          style={{ width: '100%', height: 48, margin: 0, padding: 0, backgroundColor: submitting ? 'rgba(185,142,95,0.5)' : '#B98E5F', color: '#fff', borderRadius: 12, border: 'none', outline: 'none', fontSize: 16, fontWeight: '600', lineHeight: '48px', display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 8 }}
        >
          {submitting ? '处理中...' : '提交订单'}
        </Button>
      </View>
    </View>
  )
}

// #3369：H5 底栏高度运行时测量（DOM：ref + offsetHeight；ResizeObserver 可用时跟踪）。
// 算术唯一判定是 utils/scrollLayout.js 的 computeBarClearance（#3371）——此处只喂实测值，
// 不重复 `max(…, … + 16)`（ui.md §2.22 明令任何调用点禁止自行算余量）。
// `ready` = 底栏已挂载（批量页在购物车加载完成前先渲染空态，顶栏/底栏都不在树上），
// 与 weapp `useBottomBarClearance(selector, fallback, ready)` 同口径。
function useBatchBarClearance(fallback, ready) {
  const barRef = useRef(null)
  const [clearance, setClearance] = useState(fallback)
  useLayoutEffect(() => {
    if (!ready) return undefined
    const el = barRef.current
    if (!el) return undefined
    const measure = () => {
      const next = computeBarClearance({ measuredHeight: el.offsetHeight, fallback })
      setClearance(prev => (prev === next ? prev : next))
    }
    measure()
    const RO = typeof globalThis.ResizeObserver === 'function' ? globalThis.ResizeObserver : null
    if (!RO) return undefined
    const ro = new RO(measure)
    ro.observe(el)
    return () => ro.disconnect()
  }, [fallback, ready])
  return { barRef, clearance }
}

function BatchCheckout({ navigate }) {
  const [submitting, setSubmitting] = useState(false)
  const [cartItems, setCartItems] = useState([])
  const [addresses, setAddresses] = useState([])
  const [selectedAddressId, setSelectedAddressId] = useState('')
  const [useNewAddress, setUseNewAddress] = useState(false)
  const [newAddress, setNewAddress] = useState({ recipient_name: '', phone: '', province: '', city: '', district: '', detail: '', postal_code: '' })
  const [saveAddress, setSaveAddress] = useState(true)
  const [previewImages, setPreviewImages] = useState([])
  const [previewIndex, setPreviewIndex] = useState(-1)
  const [user, setUser] = useState(null)
  const [waiver, setWaiver] = useState(null)
  const depositWaived = false // #2352 Rev.2 D5: 旧免押/差额复选框已退役
  const [guarantors, setGuarantors] = useState([])
  const [selectedGuarantorIds, setSelectedGuarantorIds] = useState([])
  const [showAddGuarantor, setShowAddGuarantor] = useState(false)
  const [newGuarantor, setNewGuarantor] = useState({ name: '', phone: '', company: '', title: '', address: '' })
  const [savingGuarantor, setSavingGuarantor] = useState(false)
  const selectedCheckoutProvince = regions.find(r => r.name === newAddress.province)
  const selectedCheckoutCity = selectedCheckoutProvince ? selectedCheckoutProvince.children.find(c => c.name === newAddress.city) : null
  const checkoutDistrictNames = selectedCheckoutCity ? selectedCheckoutCity.children.map(d => d.name) : []
  const hasCheckoutDistrict = checkoutDistrictNames.length > 0
  const effectiveNewAddress = hasCheckoutDistrict ? newAddress : { ...newAddress, district: '' }
  // #3369：H5 批量结算底栏留白（实测 + 下限，算术见 utils/scrollLayout.js）。
  const { barRef, clearance: scrollPad } = useBatchBarClearance(CHECKOUT_BAR_MIN_CLEARANCE.batch, cartItems.length > 0)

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
        const guarResp = await apiFetch(`${env.apiBaseUrl}/user/guarantors`)
        const guarResult = await guarResp.json()
        if (guarResult.code === 20000) {
          setGuarantors(Array.isArray(guarResult.data) ? guarResult.data : guarResult.data?.list || [])
        }
      } catch (e) { console.error('Failed to load guarantors:', e) }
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
        map[key] = {
          tenant_id: item.tenant_id,
          tenant_name: item.tenant_name || '',
          site_name: item.site_name || '',
          site_address: item.site_address || '',
          site_phone: item.site_phone || '',
          shippingFee: 0,
          items: [],
        }
      }
      const itemShipping = item.shipping_fee || 0
      if (itemShipping > map[key].shippingFee) map[key].shippingFee = itemShipping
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
  }, [groups, depositWaived, canReduceAll])
  const grandTotal = useMemo(() => {
    let total = 0
    for (const group of groups) {
      let groupRent = 0
      for (const item of group.items) groupRent += getItemPricing(item).rent
      total += groupRent + effectiveGroupDeposit(group)
    }
    return total
  }, [groups, depositWaived, canReduceAll])

  const inputClass = 'w-full border border-gray-300 rounded-lg px-3 py-2 text-sm focus:border-brand-primary'
  const labelClass = 'block text-sm font-medium text-gray-700 mb-1'

  const handleSaveGuarantor = async () => {
    if (!newGuarantor.name.trim() || !newGuarantor.phone.trim()) {
      dialog.alert(t("请填写担保人姓名和电话"))
      return
    }
    if (!newGuarantor.id_card_no.trim() || newGuarantor.id_card_no.trim().length !== 18) {
      dialog.alert(t("请填写18位身份证号"))
      return
    }
    setSavingGuarantor(true)
    try {
      const resp = await apiFetch(`${env.apiBaseUrl}/user/guarantors`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(newGuarantor),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        const g = result.data
        setGuarantors(prev => [...prev, g])
        setSelectedGuarantorIds(prev => prev.includes(g.id) ? prev : [...prev, g.id])
        setNewGuarantor({ name: '', phone: '', company: '', title: '', address: '' })
        setShowAddGuarantor(false)
        dialog.alert(t("担保人已保存"))
      } else {
        dialog.alert(t("保存失败: {msg}", { msg: resolveErrorMessage(result, '未知错误') }))
      }
    } catch (err) {
      dialog.alert(t("保存失败: {msg}", { msg: err?.message || '网络错误' }))
    }
    setSavingGuarantor(false)
  }

  const toggleGuarantor = (guarantorId) => {
    setSelectedGuarantorIds(prev => prev.includes(guarantorId) ? prev.filter(x => x !== guarantorId) : [...prev, guarantorId])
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
    if (!getToken()) { dialog.alert(t("请先登录才能下单")); return }
    if (cartItems.length === 0) return
    // #3161: any zero-deposit item requires an approved second certificate.
    if (hasZeroDepositItem && secondDocVerified === false) {
      dialog.alert(t("零押金租赁需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核"))
      return
    }
    // #2352 Rev.2 D3: 档位/担保人改在支付页选择。
    // #2352 D2: 旧 #1867 资格校验/推荐信已退役；差额档仅保留 2 位担保人 + 信用评测。
    if (!useNewAddress && !selectedAddressId) {
      dialog.alert(t("请选择收货地址"))
      return
    }
    // #2774: 必填集合与后端 #2765 同口径（district 可选），避免必然失败的保存/下单
    if (useNewAddress) {
      const invalidAddress = addressValidationMessage(effectiveNewAddress)
      if (invalidAddress) { dialog.alert(invalidAddress); return }
    }
    setSubmitting(true)
      let body = null
    try {
      let deliveryAddress = null

      if (useNewAddress) {
        if (saveAddress) {
          // #2774 / #2979：保存失败不再静默；40002（地址不合法）与 40900（重复地址）都中止
          // 本次下单，其它错误提示后继续。提示必须 await —— 弹窗未关不得建单/跳评测页。
          const savedAddress = await saveCheckoutAddress({ address: effectiveNewAddress, createAddress: addressesApi.create })
          if (savedAddress.message) await dialog.alert(savedAddress.message)
          if (savedAddress.blocked) {
            // #2979：重复地址 → 自动选中后端下发的既有地址，本次提交到此为止。
            if (savedAddress.duplicate && savedAddress.addressId) await selectExistingAddress(savedAddress.addressId)
            setSubmitting(false)
            return
          }
        }
        deliveryAddress = `${effectiveNewAddress.recipient_name} ${effectiveNewAddress.phone} ${effectiveNewAddress.province}${effectiveNewAddress.city}${effectiveNewAddress.district} ${effectiveNewAddress.detail}${effectiveNewAddress.postal_code ? ' ' + effectiveNewAddress.postal_code : ''}`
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
        // #2357: 批量结算暂只支持全额/零押（多件乐器的差额配置可能不同，逐件差额待后续）；
        // 单品确认页的「差额押金」拉杆走上面单品分支。
        body.deposit_tier = allZeroDeposit ? 'zero' : 'full'
        if (body.deposit_tier === 'reduced') {
          body.guarantor_ids = selectedGuarantorIds
        }
        const orderResp = await ordersApi.batchCreate(body)
        if (orderResp.code === 20000) {
          const orders = orderResp.data?.orders || []
          if (orders.length > 0) {
            const ids = new Set(cartItems.map(item => item.instrument_id || item.id))
            const cart = storage.getJSON(getCartKey(), { items: [] }) || { items: [] }
            storage.setJSON(getCartKey(), { items: cart.items.filter(item => !ids.has(item.instrument_id || item.id)) })
            storage.removeItem(CHECKOUT_SNAPSHOT_KEY)
            eventBus.emit('cartUpdated')
            // Keep /checkout in history so payment back button returns here (#1629)
            const route = resolvePostOrderRoute({
              orderId: orders[0].order_id,
              requiresAssessment: orders[0].requires_assessment,
            })
            navigate(route.path)
          } else {
            dialog.alert(t("下单成功，但未生成订单"))
          }
        } else if (orderResp.code === 40310) {
          await handleIdentityGate(orderResp, body, navigate)
        } else if (orderResp.code === 40313) {
          dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage(orderResp, '未知错误') }))
        } else {
          dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage(orderResp, '未知错误') }))
        }
    } catch (err) {
      if (err?.code === 40310) {
        await handleIdentityGate(err, body, navigate)
      } else if (err?.code === 40313) {
        dialog.alert(t("下单失败: {msg}", { msg: resolveErrorMessage({ code: err.code, message: err.message }, '未知错误') }))
      } else {
        dialog.alert(t("下单失败: {msg}", { msg: err?.message || '网络错误' }))
      }
    }
    setSubmitting(false)
  }

  if (cartItems.length === 0) {
    return (
      <View className="min-h-screen bg-zinc-50 flex items-center justify-center">
        <Text className="text-zinc-400">{t("购物车为空")}</Text>
      </View>
    )
  }

  return (
    <View className="container h-screen w-screen bg-zinc-50 overflow-hidden flex flex-col relative antialiased">
      <View className="w-full pt-3 pb-2 px-4 flex justify-between items-center bg-white border-b border-zinc-100 flex-shrink-0">
        <Text className="text-xl font-bold text-black" onClick={() => navigate(-1)}>❮</Text>
        <Text className="text-lg font-black text-black">{t("确认支付")}</Text>
        <View className="w-6"></View>
      </View>

      {/* #3369：H5 生产由 Vite 打包，`ScrollView` 即 `div`（`taro-shim.js`），`scrollY` 不生效；
          必须显式 `flex:1 1 0%` + `minHeight:0` + `overflowY:auto` 才在框内滚动，
          否则「详细地址 / 邮编」被根层 `overflow-hidden` 裁掉并被底栏覆盖。 */}
      <ScrollView
        data-testid="checkout-batch-scroll"
        className="w-full flex-1 pb-36"
        scrollY
        showScrollbar={false}
        style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch', paddingBottom: scrollPad }}
      >
        {/* #1792 T4: 核身警告条（仅警告不阻断提交） */}
        <View className="px-4 pt-3">
          <VerifyWarningBar status={user?.id_verify_status || ''} navigate={navigate} />
        </View>
        <View className="p-4 m-4 bg-white rounded-2xl shadow-sm border border-zinc-100 flex flex-col items-center">
          <View className="text-center">
            <Text className="text-xs text-zinc-400 font-bold block">{t('应付合计')}</Text>
            <Text className="text-4xl font-black tracking-tight block">
              ¥{formatCents(grandTotal)}
            </Text>
          </View>

          <View className="w-full border-t border-dashed border-zinc-200 pt-4">
            {groups.map((group) => {
              let groupRent = 0
              let groupDeposit = 0
              group.items.forEach(item => {
                const p = getItemPricing(item)
                groupRent += p.rent
                groupDeposit += p.deposit
              })
              const groupSubtotal = groupRent + (depositWaived ? 0 : groupDeposit)
              return (
                <View key={group.tenant_id || 'unknown'} className="rounded-xl p-3" style={{ backgroundColor: 'rgba(250,250,250,0.4)' }}>
                  <View className="flex items-center justify-between mb-2">
                    <View className="flex items-center" style={{ gap: 4 }}>
                      <Text>🏢</Text>
                      <Text className="text-sm font-bold text-zinc-700">{group.tenant_name}</Text>
                      <Text className="text-zinc-300 mx-0.5">|</Text>
                      <Text>📍</Text>
                      <Text className="text-sm text-zinc-600">{group.site_name}</Text>
                    </View>
                  </View>
                  {group.items.map((item) => {
                    const p = getItemPricing(item)
                    const images = parseImages(item.images)
                        const imgSrc = item.cover_image || images[0] || ''
                    return (
                      <View key={item.instrument_id || item.id} className="flex items-center py-1.5 border-b border-zinc-100">
                        {imgSrc && (
                          <Image src={imgSrc} className="w-8 h-8 rounded object-cover bg-zinc-100 mr-2 flex-shrink-0" />
                        )}
                        <View className="flex-1 min-w-0">
                          <Text className="text-xs font-bold text-zinc-700 truncate">{item.sn || item.name}</Text>
                          <Text className="text-zinc-400">{item.category_name || ''}</Text>
                        </View>
                        <Text className="text-zinc-500 flex-shrink-0 ml-2">
                          {item.rent_qty || 30}{t("天 · ¥")}{formatCents((p.rent || 0))}
                        </Text>
                      </View>
                    )
                  })}
                  <View className="flex justify-between items-center mt-1 pt-1 border-t" style={{ borderColor: 'rgba(228,228,231,0.6)' }}>
                    <Text className="text-zinc-400">
                      {Number(effectiveGroupDeposit(group)) === 0 ? '零押金' : `押金 ¥${formatCents(effectiveGroupDeposit(group))}`}
                    </Text>
                    <Text className="text-sm font-bold text-zinc-800">{t("小计 ¥")}{formatCents((groupSubtotal || 0))}</Text>
                  </View>
                </View>
              )
            })}
          </View>

          {/* #2299: 批量结算 D1 物流费提醒（与单件同构，按合计有效押金判定） */}
          <Text style={NOTICE_WARNING}>
            {effectiveGrandDeposit === 0
              ? t("尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时我们将选择顺丰快递到付且保价，请注意检查乐器状态后方可支付运费，谢谢您，祝您使用愉快！")
              : t("尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时的物流费届时将从您的押金中扣除，请注意查收并检验乐器状态，谢谢您，祝您使用愉快！")}
          </Text>

          <View className="w-full bg-zinc-50 p-3 rounded-xl text-zinc-400 leading-normal">
            {t("🔒 暖心提示：资产固定押金将在乐器归还、网点网管质检合格后，按原支付渠道原路退回至您的微信零钱。")}
          </View>

          <View className="w-full border-t border-dashed border-zinc-200 pt-4">
            <Text className="text-xs font-bold text-zinc-500 mb-3">{t("📍 收货地址")}</Text>

            {addresses.length > 0 && !useNewAddress && (
              <View className="mb-3">
                {addresses.map((addr, ai) => (
                  <label
                    key={addr.id}
                    className={`flex items-start gap-3 p-3 border rounded-lg cursor-pointer ${ai > 0 ? 'mt-2' : ''} ${
                      selectedAddressId === addr.id ? 'border-brand-primary bg-blue-50' : 'border-gray-200'
                    }`}
                  >
                    <input
                      type="radio"
                      name="batch-address"
                      checked={selectedAddressId === addr.id}
                      onChange={() => { setSelectedAddressId(addr.id); setUseNewAddress(false) }}
                      className="mt-1"
                    />
                    <View className="flex-1 text-xs">
                      <Text className="font-medium text-zinc-800">{addr.recipient_name} · {addr.phone}</Text>
                      <Text className="text-zinc-400">{addr.province}{addr.city}{addr.district} {addr.detail}</Text>
                      {addr.is_default && <Text className="text-xs text-brand-primary">{t("默认")}</Text>}
                    </View>
                  </label>
                ))}
              </View>
            )}

             {(addresses.length === 0 || useNewAddress) && (
               <View>
                 <View className="grid grid-cols-2 gap-2">
                   <View>
                     <label className={labelClass}>{t("收货人")}</label>
                     <input className={inputClass} value={newAddress.recipient_name} onChange={e => setNewAddress(prev => ({ ...prev, recipient_name: e.target.value }))} placeholder={t("姓名")} />
                   </View>
                   <View>
                     <label className={labelClass}>{t("电话")}</label>
                     <input className={inputClass} value={newAddress.phone} onChange={e => setNewAddress(prev => ({ ...prev, phone: e.target.value }))} placeholder={t("手机号")} />
                   </View>
                 </View>
                 <View className={`grid ${hasCheckoutDistrict ? 'grid-cols-3' : 'grid-cols-2'} gap-2 mt-3`}>
                   <select className={inputClass} value={newAddress.province} onChange={e => setNewAddress(prev => ({ ...prev, province: e.target.value, city: '', district: '' }))}>
                     <option value="">{t("省")}</option>
                     {regions.map((r, i) => <option key={i} value={r.name}>{r.name}</option>)}
                   </select>
                   <select className={inputClass} value={newAddress.city} onChange={e => setNewAddress(prev => ({ ...prev, city: e.target.value, district: '' }))}>
                     <option value="">{t("市")}</option>
                     {selectedCheckoutProvince ? selectedCheckoutProvince.children.map((c, i) => <option key={i} value={c.name}>{c.name}</option>) : null}
                   </select>
                   {hasCheckoutDistrict && (
                     <select className={inputClass} value={newAddress.district} onChange={e => setNewAddress(prev => ({ ...prev, district: e.target.value }))}>
                       <option value="">{t("区")}</option>
                       {checkoutDistrictNames.map((d, i) => <option key={i} value={d}>{d}</option>)}
                     </select>
                   )}
                 </View>
                 <View className="mt-3">
                   <input className={inputClass} value={newAddress.detail} onChange={e => setNewAddress(prev => ({ ...prev, detail: e.target.value }))} placeholder={t("详细地址")} />
                 </View>
                 <View className="mt-3">
                   <input className={inputClass} value={newAddress.postal_code} onChange={e => setNewAddress(prev => ({ ...prev, postal_code: e.target.value }))} placeholder={t("邮编")} pattern="\d{6}" maxLength={6} inputMode="numeric" title={t("请输入6位数字邮编")} />
                 </View>
                 <label className="flex items-center gap-2 text-xs text-zinc-500 cursor-pointer mt-3">
                   <input type="checkbox" checked={saveAddress} onChange={e => setSaveAddress(e.target.checked)} />
                   {t("设置为我的收货地址")}
                 </label>
               </View>
             )}

            {addresses.length > 0 && !useNewAddress && (
              <Text className="mt-3 text-xs text-brand-primary" onClick={() => setUseNewAddress(true)}>{t("+ 使用新地址")}</Text>
            )}
            {useNewAddress && addresses.length > 0 && (
              <Text className="mt-3 text-xs text-zinc-400" onClick={() => setUseNewAddress(false)}>{t("选择已有地址")}</Text>
            )}
          </View>
        </View>

        <View className="mx-4 p-4 bg-white rounded-2xl shadow-sm flex items-center justify-between border border-zinc-100">
          <View className="flex items-center" style={{ gap: 12 }}>
            <Text className="text-2xl">🟢</Text>
            <View>
              <Text className="block text-base font-black text-black">{t("微信支付")}</Text>
              <Text className="block text-zinc-400">{t("亿万用户的安全选择")}</Text>
            </View>
          </View>
          <Text className="text-sm font-black" style={{ color: '#915F38' }}>✓</Text>
        </View>
      </ScrollView>

      <View ref={barRef} data-testid="checkout-batch-bar" className="absolute bottom-0 left-0 right-0 bg-white p-4 pb-6 border-t border-zinc-100 z-50 flex flex-col items-center" style={{ paddingBottom: safeBottomPadding(24) }}>
        <Text style={{ ...NOTICE_LEGAL, padding: '0 8px' }}>
          {t('下单之前请您仔细阅读《租用服务协议》、《平台规则文档》、《乐器损耗与赔偿标准》细则')}
        </Text>
         <Button
          style={{ width: '100%', margin: 0, backgroundColor: submitting ? 'rgba(185,142,95,0.5)' : '#B98E5F', color: '#fff', fontWeight: 900, fontSize: 16, height: 48, borderRadius: 999, border: 'none', outline: 'none', display: 'flex', alignItems: 'center', justifyContent: 'center', letterSpacing: '0.05em' }}
          onClick={handleSubmit}
          disabled={submitting}
        >
          {submitting ? '处理中...' : `确认支付 ¥${formatCents(grandTotal)}`}
        </Button>
      </View>
    </View>
  )
}

export default function Checkout() {
  const [searchParams] = useSearchParams()
  const navigate = useNavigate()
  // #2964：确认订单页属顾客域。员工身份（isStaffRole，JWT oid/tid/role）只渲染阻断视图，
  // 在 SingleCheckout / BatchCheckout 挂载之前返回——员工态不发起地址/乐器/担保人请求。
  // 不自动跳转（避免深链/回跳循环，Decision Lock D3）。
  const isStaff = isStaffRole()
  if (isStaff) {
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
          onClick={() => navigate('/')}
          style={{ marginTop: 8, color: '#2563eb', fontWeight: 700, fontSize: 14, borderBottom: '1px solid #2563eb', paddingBottom: 2 }}
        >去首页</Text>
      </View>
    )
  }
  // 跨端统一 query 约定（#1674）：单乐器直达结算 ?id=
  const id = searchParams.get('id') || ''
  // #2041: 待提交订单回跳续提（?resume_pending=<id>）
  const resumePending = searchParams.get('resume_pending') || ''
  if (id) {
    return <SingleCheckout id={id} navigate={navigate} resumePending={resumePending} />
  }
  return <BatchCheckout navigate={navigate} />
}
