import { useState, useEffect } from 'react'
import { formatCents } from '../utils/money'
import { useNavigate, useSearchParams } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text, Button, ScrollView } from '@tarojs/components'
import { ArrowLeft, CheckCircle, Camera, User, MapPin } from 'lucide-react'
import ImageUploader from '../components/ImageUploader'
import { apiFetch, resolveErrorMessage, resolveUploadError, resolveUploadFailureMessage } from '../services/api'
import { dialog, env, uploadFile } from '../platform'
import { formatDeliveryAddress } from '../utils/format'
import InstrumentInfo from '../components/InstrumentInfo'
import LeaseInfo from '../components/LeaseInfo'
import TerminalState from '../components/TerminalState'
import { t } from '../i18n'

// #3618: 员工代收货确认页（shipped → 员工代顾客确认收货）。
// 必须提交 PUT /api/warehouse/orders/:id/delivery（不是归还验收的 return-inspect）。
export default function StaffDeliverConfirm() {
  const [searchParams] = useSearchParams()
  const navigate = useNavigate()
  // 跨端统一 query 约定（#1674）：?order_id= / ?instrument=
  // #3392: `null` / `undefined` 字面量归一化为缺参。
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

  useEffect(() => {
    const fetchData = async () => {
      if (!orderId) { setLoading(false); return }
      try {
        const orderResp = await apiFetch(`${baseUrl}/orders/${orderId}`)
        const orderResult = await orderResp.json()
        if (orderResult.code === 20000) {
          setOrder(orderResult.data)
          // 乐器 URL 参数优先，否则从订单推导（同 StaffReceiveConfirm 口径）。
          const instId = instrumentId || orderResult.data.instrument_id
          if (instId) {
            const instResp = await apiFetch(`${baseUrl}/public/instruments/${instId}`)
            const instResult = await instResp.json()
            if (instResult.code === 20000) setInstrument(instResult.data)
          }
        }
      } catch (err) {
        console.error('Failed to load data:', err)
      }
      setLoading(false)
    }
    fetchData()
  }, [orderId, instrumentId, baseUrl])

  const handleConfirmDeliver = async () => {
    if (!orderId || photoFiles.length === 0) return
    setSubmitting(true)
    try {
      const photoUrls = []
      for (const file of photoFiles) {
        const uploadResp = await uploadFile(`${baseUrl}/upload`, file)
        const uploadResult = env.isMiniProgram ? JSON.parse(uploadResp.data || '{}') : await uploadResp.json()
        const authErr = resolveUploadError(uploadResp, uploadResult)
        if (authErr) throw new Error(authErr)
        if (uploadResult.code !== 20000 || !uploadResult.data?.url) {
          throw new Error(resolveUploadFailureMessage(uploadResp, uploadResult, t("上传失败，请重试")))
        }
        photoUrls.push(uploadResult.data.url)
      }
      const resp = await apiFetch(`${baseUrl}/warehouse/orders/${orderId}/delivery`, {
        method: 'PUT',
        body: JSON.stringify({
          delivered_at: new Date().toISOString(),
          photos: photoUrls,
        }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.alert(t("代收货成功"))
        if (env.isMiniProgram) {
          Taro.navigateBack()
        } else {
          navigate('/staff/orders')
        }
      } else {
        dialog.alert(t("代收货失败: {msg}", { msg: resolveErrorMessage(result, '') }))
      }
    } catch (err) {
      dialog.alert(t("操作失败: {msg}", { msg: err.message }))
    }
    setSubmitting(false)
  }

  if (!orderId) {
    return <TerminalState message={t("订单不存在")} />
  }

  if (loading) {
    return <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen flex items-center justify-center">
      <Text className="text-zinc-400 font-medium">{t("加载中...")}</Text>
    </View>
  }

  if (!order) {
    return <TerminalState message={t("订单不存在")} />
  }

  const pb = order.pricing_breakdown || {}
  const subtotal = pb.total_amount || 0
  const deposit = order.deposit || 0
  const shipping = pb.shipping_fee || order.shipping_fee || 0
  const total = subtotal + deposit + shipping

  return (
    <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen pb-24">
      {!env.isMiniProgram && (
        <View style={{ backgroundImage: 'linear-gradient(to bottom, #FDF4E7, #FFFFFF)' }} className="px-4 pt-4 pb-3 flex items-center gap-2">
          <View onClick={() => navigate(-1)}><ArrowLeft size={20} className="text-black" /></View>
          <Text className="text-lg font-black text-black">{t("代收货")}</Text>
        </View>
      )}

      <ScrollView>
        <View className="mx-4">
          {instrument && (
            <InstrumentInfo
              instrument={instrument}
              onClick={() => env.isMiniProgram
                ? Taro.navigateTo({ url: `/pages-weapp/detail/index?id=${instrument.id}` })
                : navigate(`/instrument?id=${instrument.id}`)}
            />
          )}
        </View>

        <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
          <Text className="text-base font-black text-black mb-3">{t("配送信息")}</Text>
          <View style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
            <View className="flex items-start gap-3">
              <User size={18} className="text-zinc-400 mt-0.5" />
              <View className="flex items-start flex-1 min-w-0">
                <Text className="text-xs font-bold text-zinc-400 w-16 flex-shrink-0">{t("下单人")}</Text>
                <View>
                  <Text className="text-sm font-black text-black">{order.user_name || '-'}</Text>
                  {order.user_phone && <Text className="text-xs text-zinc-500">{order.user_phone}</Text>}
                </View>
              </View>
            </View>
            <View className="flex items-start gap-3">
              <MapPin size={18} className="text-zinc-400 mt-0.5" />
              <View className="flex items-start flex-1 min-w-0">
                <Text className="text-xs font-bold text-zinc-400 w-16 flex-shrink-0">{t("收货地址")}</Text>
                <Text className="text-sm font-medium text-black">{formatDeliveryAddress(order.delivery_address) || '-'}</Text>
              </View>
            </View>
          </View>
        </View>

        <LeaseInfo
          status={order.status}
          startDate={order.start_date}
          endDate={order.end_date}
          deliveredAt={order.delivered_at}
          dailyRate={pb.final_daily_rent || pb.base_daily_rent || 0}
          rentDays={pb.rent_days || 0}
          createdAt={order.created_at}
        />

        <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
          <Text className="text-base font-black text-black mb-3">{t("费用信息")}</Text>
          <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            <View className="flex justify-between text-sm">
              <Text className="text-zinc-500 font-medium">{t("租金小计")}</Text>
              <Text className="text-black font-black">¥{formatCents(subtotal)}</Text>
            </View>
            <View className="flex justify-between text-sm">
              <Text className="text-zinc-500 font-medium">{t("押金")}</Text>
              <Text className="text-black font-black">¥{formatCents(deposit)}</Text>
            </View>
            {shipping > 0 && (
              <View className="flex justify-between text-sm">
                <Text className="text-zinc-500 font-medium">{t("物流费")}</Text>
                <Text className="text-black font-black">¥{formatCents(shipping)}</Text>
              </View>
            )}
            <View className="border-t border-zinc-100 pt-2 mt-1">
              <View className="flex justify-between text-sm">
                <Text className="text-zinc-700 font-bold">{t("合计")}</Text>
                <Text className="text-green-600 font-black text-base">¥{formatCents(total)}</Text>
              </View>
            </View>
          </View>
        </View>

        <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
          <Text className="text-base font-black text-black mb-3 flex items-center gap-2">
            <Camera size={18} />{t("拍照留档")}
          </Text>
          <Text className="text-xs text-red-500 font-normal mb-3">{t("请拍摄乐器当前状态照片作为代收货留档")}</Text>
          <ImageUploader maxImages={5} onChange={(files) => setPhotoFiles(files)} />
        </View>
      </ScrollView>

      <View className="fixed bottom-0 left-0 right-0 bg-white border-t border-zinc-100 p-4 safe-area-pb shadow-2xl">
        <Button
          data-testid="staff-deliver-submit"
          onClick={handleConfirmDeliver}
          disabled={submitting || photoFiles.length === 0}
          style={{ width: '100%', height: 48, margin: 0, display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 8 }}
          className="w-full bg-green-600 text-white rounded-2xl font-black flex items-center justify-center gap-2"
        >
          <CheckCircle size={20} />
          <Text>{submitting ? '处理中...' : (photoFiles.length === 0 ? '请先拍照存档' : '代收货')}</Text>
        </Button>
      </View>
    </View>
  )
}
