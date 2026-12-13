import { useState, useEffect } from 'react'
import { formatCents } from '../utils/money'
import { useNavigate, useSearchParams } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text, ScrollView, Button, Input } from '@tarojs/components'
import { apiFetch } from '../services/api'
import { dialog, env, toWeappRoute } from '../platform'

export default function RepairQuote() {
  const navigate = useNavigate()
  const [searchParams] = useSearchParams()
  const requestId = searchParams.get('request_id')
  const baseUrl = env.apiBaseUrl

  const goBack = () => {
    if (env.isMiniProgram) Taro.navigateBack()
    else navigate(-1)
  }

  const nav = (to, opts) => {
    if (!env.isMiniProgram) return navigate(to, opts)
    if (to === -1) return goBack()
    const route = toWeappRoute(to)
    if (!route) { dialog.alert('该功能请在 H5 端使用'); return }
    if (route.type === 'switchTab') return Taro.switchTab({ url: route.url })
    return Taro.navigateTo({ url: route.url })
  }

  const [request, setRequest] = useState(null)
  const [acceptedQuote, setAcceptedQuote] = useState(null)
  const [loading, setLoading] = useState(true)
  const [paying, setPaying] = useState(false)

  const fetchData = async () => {
    if (!requestId) return
    setLoading(true)
    try {
      const [rRes, qRes] = await Promise.all([
        apiFetch(`${baseUrl}/repair-requests/${requestId}`),
        apiFetch(`${baseUrl}/repair-requests/${requestId}/quotes`),
      ])
      const r = await rRes.json()
      const q = await qRes.json()
      if (r.code === 20000) setRequest(r.data)
      if (q.code === 20000) {
        const all = q.data?.list || []
        const accepted = all.find(qq => qq.status === 'accepted')
        setAcceptedQuote(accepted || null)
      }
    } catch {}
    setLoading(false)
  }

  useEffect(() => { fetchData() }, [requestId])

  const handlePay = () => {
    if (paying) return
    setPaying(true)
    nav(`/payment?type=repair&id=${requestId}`, { replace: true })
  }

  // #3394：缺 `request_id` 直达（手输地址 / 外链 / 截断分享）不得永久停留在「加载中...」。
  // 文案复用本页既有终止态「维修工单不存在」（与「工单取不到」同语义）。
  if (!requestId) return <View className="h-screen flex items-center justify-center"><Text className="text-zinc-400">维修工单不存在</Text></View>
  if (loading) return <View className="h-screen flex items-center justify-center"><Text className="text-zinc-400">加载中...</Text></View>
  if (!request) return <View className="h-screen flex items-center justify-center"><Text className="text-zinc-400">维修工单不存在</Text></View>

  const status = request.status
  const isControlled = request.merchant_type === 'controlled'

  const materialFee = acceptedQuote?.material_fee || 0
  const serviceFee = acceptedQuote?.service_fee || 0
  const logisticsFee = acceptedQuote?.logistics_fee || 0
  const transitServiceFee = request?.transit_service_fee || 0
  const transitLogisticsFee = request?.transit_logistics_fee || 0
  const total = acceptedQuote?.total_amount ?? acceptedQuote?.total ?? 0

  return (
    <View style={{ backgroundColor: "#FDFBF7" }} className="flex flex-col h-screen">
      {/* 页首仅 H5（weapp 用原生导航栏，#2220） */}
      {!env.isMiniProgram && (
      <View className="bg-white px-4 py-3 border-b border-zinc-100 flex items-center gap-2">
        <Text className="text-lg mr-2" onClick={goBack}>{'<'}</Text>
        <Text className="text-lg font-bold flex-1">维修报价</Text>
      </View>
      )}

      <ScrollView scrollY data-testid="repair-quote-scroll" className="flex-1 px-4 min-h-0"
        style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}
      >
        {/* Fee breakdown */}
        <View className="bg-white rounded-2xl shadow-sm p-4 mt-4">
          <Text className="text-sm font-bold text-black mb-3">费用明细</Text>
          {acceptedQuote ? (
            <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <View className="flex justify-between">
                <Text className="text-xs text-zinc-500">材料费</Text>
                <Text className="text-xs text-zinc-700">¥{formatCents((materialFee || 0))}</Text>
              </View>
              <View className="flex justify-between">
                <Text className="text-xs text-zinc-500">服务费</Text>
                <Text className="text-xs text-zinc-700">¥{formatCents((serviceFee || 0))}</Text>
              </View>
              <View className="flex justify-between">
                <Text className="text-xs text-zinc-500">物流费 (C段)</Text>
                <Text className="text-xs text-zinc-700">¥{formatCents((logisticsFee || 0))}</Text>
              </View>
              {isControlled && (
                <>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-500">中转服务费</Text>
                    <Text className="text-xs text-zinc-700">¥{formatCents((transitServiceFee || 0))}</Text>
                  </View>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-500">中转物流费 (B+D段)</Text>
                    <Text className="text-xs text-zinc-700">¥{formatCents((transitLogisticsFee || 0))}</Text>
                  </View>
                </>
              )}
              <View className="border-t border-zinc-200 pt-2 mt-2">
                <View className="flex justify-between">
                  <Text className="text-sm font-bold text-black">合计</Text>
                  <Text className="text-sm font-bold text-red-600">¥{formatCents((total || 0))}</Text>
                </View>
              </View>
              {acceptedQuote.duration && (
                <View className="flex justify-between">
                  <Text className="text-xs text-zinc-500">工期</Text>
                  <Text className="text-xs text-zinc-700">{acceptedQuote.duration}</Text>
                </View>
              )}
              {acceptedQuote.comment && (
                <Text className="text-xs text-zinc-500 mt-1">备注：{acceptedQuote.comment}</Text>
              )}
            </View>
          ) : (
            <Text className="text-xs text-zinc-400">暂无报价信息</Text>
          )}
        </View>

        {/* PENDING PAYMENT: Pay button */}
        {status === 'pending_payment' && acceptedQuote && (
          <Button onClick={handlePay} disabled={paying}
            className="w-full mt-4 py-3 bg-black text-white rounded-xl font-bold text-sm text-center">
            {paying ? '处理中...' : '确认支付'}
          </Button>
        )}
      </ScrollView>
    </View>
  )
}
