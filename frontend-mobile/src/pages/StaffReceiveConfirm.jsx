import { useState, useEffect } from 'react'
import { formatCents } from '../utils/money'
import { useNavigate, useSearchParams } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text, Image, Button, ScrollView, Input } from '@tarojs/components'
import { ArrowLeft, CheckCircle, Camera, AlertTriangle, Image as ImageIcon } from 'lucide-react'
import ImageUploader from '../components/ImageUploader'
import { apiFetch, resolveErrorMessage, resolveUploadError } from '../services/api'
import { dialog, env, uploadFile, getInputValue } from '../platform'
import InstrumentInfo from '../components/InstrumentInfo'
import LeaseInfo from '../components/LeaseInfo'
import { t } from '../i18n'

export default function StaffReceiveConfirm() {
  const [searchParams] = useSearchParams()
  const navigate = useNavigate()
  // #3392：`null` / `undefined` 字面量归一化为缺参（与 ReceiveConfirm 同口径）。
  const orderIdRaw = searchParams.get('order_id') || ''
  const orderId = (orderIdRaw === 'null' || orderIdRaw === 'undefined') ? '' : orderIdRaw
  const instrumentIdRaw = searchParams.get('instrument') || ''
  const instrumentId = (instrumentIdRaw === 'null' || instrumentIdRaw === 'undefined') ? '' : instrumentIdRaw
  const baseUrl = env.apiBaseUrl

  const [instrument, setInstrument] = useState(null)
  const [order, setOrder] = useState(null)
  const [loading, setLoading] = useState(true)
  const [submitting, setSubmitting] = useState(false)
  const [photoFiles, setPhotoFiles] = useState([])
  const [outboundPhotos, setOutboundPhotos] = useState([])
  const [photoSpecs, setPhotoSpecs] = useState([])
  const [overdueFee, setOverdueFee] = useState('')
  const [additionalShippingFee, setAdditionalShippingFee] = useState('')
  const [damageAmount, setDamageAmount] = useState('')
  const [damageReason, setDamageReason] = useState('')
  const [hasDamage, setHasDamage] = useState(false)

  useEffect(() => {
    const fetchData = async () => {
      // #3392：缺参直达不发空 id 业务请求（订单 + 乐器都依赖 order_id）。
      if (!orderId) { setLoading(false); return }
      try {
        const orderResp = await apiFetch(`${baseUrl}/orders/${orderId}`)
        const orderResult = await orderResp.json()
        if (orderResult.code === 20000) {
          setOrder(orderResult.data)
          // #3392：乐器 URL 参数优先，否则从订单推导（同 ReturnConfirm 口径）——
          // 缺 instrument 的直达链接不再发 `/public/instruments/` 空 id 请求。
          const instId = instrumentId || orderResult.data.instrument_id
          if (instId) {
            const instResp = await apiFetch(`${baseUrl}/public/instruments/${instId}`)
            const instResult = await instResp.json()
            if (instResult.code === 20000) setInstrument(instResult.data)
          }
        }
      } catch (err) { console.error('Failed to load data:', err) }
      setLoading(false)
    }
    fetchData()
  }, [orderId, instrumentId])

  useEffect(() => {
    if (!orderId) return
    apiFetch(`${baseUrl}/orders/${orderId}/outbound-photos`)
      .then(r => r.json())
      .then(res => { if (res.code === 20000) setOutboundPhotos(res.data.outbound_photos || []) })
      .catch(() => {})
  }, [orderId])

  useEffect(() => {
    if (!instrument?.category_id) return
    apiFetch(`${baseUrl}/instrument-photo-specs/${instrument.category_id}`)
      .then(r => r.json())
      .then(res => { if (res.code === 20000) setPhotoSpecs(res.data?.photo_requirements || []) })
      .catch(() => {})
  }, [instrument?.category_id])

  const handleConfirmReceive = async () => {
    setSubmitting(true)
    try {
      const photoUrls = []
      for (const file of photoFiles) {
        const uploadResp = await uploadFile(`${baseUrl}/upload`, file)
        const uploadResult = env.isMiniProgram ? JSON.parse(uploadResp.data || '{}') : await uploadResp.json()
        const authErr = resolveUploadError(uploadResp, uploadResult)
        if (authErr) throw new Error(authErr)
        if (uploadResult.code === 20000 && uploadResult.data?.url) { photoUrls.push(uploadResult.data.url) }
      }
      const dmgAmt = hasDamage ? (parseFloat(damageAmount) || 0) : 0
      if (hasDamage && dmgAmt <= 0) {
        dialog.alert(t("请填写赔偿金额"))
        setSubmitting(false)
        return
      }
      const resp = await apiFetch(`${baseUrl}/warehouse/orders/${orderId}/return-inspect`, {
        method: 'PUT',
        body: JSON.stringify({
          instrument_sn: instrument?.sn,
          scan_time: new Date().toISOString(),
          notes: damageReason.trim() || '验收通过',
          photos: photoUrls,
          damage_amount: dmgAmt,
          overdue_fee: parseFloat(overdueFee) || 0,
          additional_shipping_fee: parseFloat(additionalShippingFee) || 0,
        }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        if (dmgAmt > 0) {
          dialog.alert(t("已提交定损，已通知顾客确认"))
        } else {
          const sa = result.data?.shortfall_amount || 0
          if (sa > 0) {
            dialog.alert(`已发起结算，待顾客补缴 ¥${formatCents(sa)}，补缴完成后订单自动完成`)
          } else {
            dialog.alert(t("接收确认成功"))
          }
        }
        if (env.isMiniProgram) {
          Taro.navigateBack()
        } else if (dmgAmt <= 0) {
          navigate(`/return-settlement?order_id=${orderId}`)
        } else {
          navigate('/staff/orders')
        }
      } else { dialog.alert(t("接收失败: {msg}", { msg: resolveErrorMessage(result, '') })) }
    } catch (err) { dialog.alert(t("操作失败: {msg}", { msg: err.message })) }
    setSubmitting(false)
  }

  // #3392：缺参直达不渲染可交互但无上下文的接收面板（订单 / 乐器均未知）。
  if (!orderId) {
    return <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen flex items-center justify-center">
      <Text className="text-zinc-400 font-medium">{t("订单不存在")}</Text>
    </View>
  }

  if (loading) {
    return <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen flex items-center justify-center">
      <Text className="text-zinc-400 font-medium">{t("加载中...")}</Text>
    </View>
  }

  // #3414：订单取数失败时不放行接收面板（拍照/定损/确认接收都依赖订单上下文）。
  if (!order) {
    return <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen flex items-center justify-center">
      <Text className="text-zinc-400 font-medium">{t("订单不存在")}</Text>
    </View>
  }

  return (
    <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen pb-24">
      {!env.isMiniProgram && (
        <View style={{ backgroundImage: 'linear-gradient(to bottom, #FDF4E7, #FFFFFF)' }} className="px-4 pt-4 pb-3 flex items-center gap-2">
          <View onClick={() => navigate(-1)}><ArrowLeft size={20} className="text-black" /></View>
          <Text className="text-lg font-black text-black">{t("接收确认")}</Text>
        </View>
      )}

      <ScrollView>
      <View className="mx-4">{instrument && <InstrumentInfo instrument={instrument} onClick={() => env.isMiniProgram ? Taro.navigateTo({ url: `/pages-weapp/detail/index?id=${instrument.id}` }) : navigate(`/instrument?id=${instrument.id}`)} />}</View>

      {order && (
        <LeaseInfo
          status={order.status}
          startDate={order.start_date}
          endDate={order.end_date}
          deliveredAt={order.delivered_at}
          dailyRate={order.pricing_breakdown?.final_daily_rent || order.pricing_breakdown?.base_daily_rent || 0}
          rentDays={order.pricing_breakdown?.rent_days || 0}
          createdAt={order.created_at}
        />
      )}

      {/* Photo Upload */}
      <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
        <Text className="text-base font-black text-black mb-3 flex items-center gap-2">
          <Camera size={18} />{t("拍照留档")}
        </Text>
        <Text className="text-xs text-red-500 font-normal mb-3">{t("请拍摄乐器当前状态照片作为接收留档")}</Text>

        {photoSpecs.length > 0 && (
          <View className="mb-4 p-3 bg-blue-50 rounded-lg">
            <Text className="text-sm font-bold text-blue-800 mb-1">{t("拍照要求")}</Text>
            <Text className="text-xs text-blue-700" style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
              {photoSpecs.map((spec, idx) => (
                <Text key={idx} className="block">• {spec.position}: {spec.description}</Text>
              ))}
            </Text>
          </View>
        )}

        {outboundPhotos.length > 0 && (
          <View className="mb-4">
            <Text className="text-xs font-bold text-zinc-500 mb-2 flex items-center gap-1">
              <ImageIcon size={14} />{t("出库照片（供对比）")}
            </Text>
            <View className="grid grid-cols-3 gap-2">
              {outboundPhotos.map((p, i) => (
                <Image key={i} src={p.url} alt={t("出库照")} className="w-full rounded border object-cover h-20" />
              ))}
            </View>
          </View>
        )}

        <ImageUploader maxImages={5} onChange={(files) => setPhotoFiles(files)} />
      </View>

      {/* 定损区块：无损坏/有损坏 toggle + 追缴费用 */}
      <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
        <Text className="text-base font-black text-black mb-3 flex items-center gap-2">
          <AlertTriangle size={18} />{t("定损评估")}
        </Text>
        <View className="flex gap-3 mb-4">
          <View onClick={() => { setHasDamage(false); setDamageReason(''); setDamageAmount('') }}
            className="flex-1 py-2 rounded-lg font-medium text-sm flex items-center justify-center"
            style={{ backgroundColor: !hasDamage ? '#dcfce7' : '#f4f4f5', color: !hasDamage ? '#15803d' : '#71717a', borderWidth: 2, borderStyle: 'solid', borderColor: !hasDamage ? '#22c55e' : 'transparent' }}>
            <Text className="text-sm font-bold">{t("无损坏")}</Text>
          </View>
          <View onClick={() => setHasDamage(true)}
            className="flex-1 py-2 rounded-lg font-medium text-sm flex items-center justify-center"
            style={{ backgroundColor: hasDamage ? '#fee2e2' : '#f4f4f5', color: hasDamage ? '#dc2626' : '#71717a', borderWidth: 2, borderStyle: 'solid', borderColor: hasDamage ? '#ef4444' : 'transparent' }}>
            <Text className="text-sm font-bold">{t("有损坏")}</Text>
          </View>
        </View>
        {hasDamage && (
          <View style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
            <View>
              <Text className="text-xs font-bold text-zinc-500 mb-1">{t("损坏维修赔偿（元）")}</Text>
              <Input type={env.isMiniProgram ? 'digit' : 'number'} value={damageAmount} onInput={e => setDamageAmount(getInputValue(e))}
                placeholder="0.00" className="w-full border rounded-lg px-3 py-2 text-sm" />
            </View>
            <View>
              <Text className="text-xs font-bold text-zinc-500 mb-1">{t("备注说明")}</Text>
              <Input value={damageReason} onInput={e => setDamageReason(getInputValue(e))}
                placeholder={t("选填")} className="w-full border rounded-lg px-3 py-2 text-sm" />
            </View>
          </View>
        )}
      </View>
      </ScrollView>

      {/* Submit Button */}
      <View className="fixed bottom-0 left-0 right-0 bg-white border-t border-zinc-100 p-4 safe-area-pb shadow-2xl">
        <Button onClick={handleConfirmReceive} disabled={submitting || photoFiles.length === 0}
          className="w-full py-3 bg-green-600 text-white rounded-2xl font-black flex items-center justify-center gap-2">
          <CheckCircle size={20} />{submitting ? '处理中...' : (photoFiles.length === 0 ? '请先拍照存档' : '确认接收')}
        </Button>
      </View>
    </View>
  )
}
