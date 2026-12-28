import { useState, useEffect } from 'react'
import { useNavigate } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text, Image, Button, ScrollView, Input } from '@tarojs/components'
import { apiFetch, resolveErrorMessage, resolveUploadError } from '../services/api'
import { formatDeliveryAddress, formatBeijingDateTimeShort } from '../utils/format'
import { Camera, Scan } from 'lucide-react'
import H5PageHeader from '../components/H5PageHeader'
import { dialog, env, uploadFile, scanQRCode, navigation, getInputValue } from '../platform'
import InstrumentInfo from '../components/InstrumentInfo'
import StaffIdPhotoViewer from '../components/StaffIdPhotoViewer'

const PLACEHOLDER_IMAGE = 'data:image/svg+xml,' + encodeURIComponent('<svg width="200" height="200" xmlns="http://www.w3.org/2000/svg"><rect fill="#f3f4f6" width="200" height="200"/><text x="100" y="100" text-anchor="middle" dominant-baseline="middle" fill="#9ca3af" font-size="14">暂无图片</text></svg>')

export default function ShippingInterface() {
  const navigate = useNavigate()
  const orderId = (navigation.getQueryParams().order_id || '')
  const [order, setOrder] = useState(null)
  const [instrument, setInstrument] = useState(null)
  const [logistics, setLogistics] = useState({ company: '', trackingNumber: '', shippingFee: '' })
  const [photos, setPhotos] = useState([])
  const [submitting, setSubmitting] = useState(false)
  const [cancelling, setCancelling] = useState(false)
  const [codeInput, setCodeInput] = useState('')
  const [lookupError, setLookupError] = useState('')
  const [lookupLoading, setLookupLoading] = useState(false)

  const baseUrl = env.apiBaseUrl

  const fetchInstrumentById = async (id) => {
    try {
      const resp = await apiFetch(`${baseUrl}/public/instruments/${id}`)
      const result = await resp.json()
      if (result.code === 20000 && result.data) return result.data
    } catch (err) {
      console.error('Failed to fetch instrument:', err)
    }
    return null
  }

  const fetchOrder = async (targetOrderId) => {
    try {
      const resp = await apiFetch(`${baseUrl}/orders/${targetOrderId}`)
      const result = await resp.json()
      if (result.code === 20000) {
        setOrder(result.data)
        const inst = await fetchInstrumentById(result.data.instrument_id)
        if (inst) {
          setInstrument(inst)
        }
      }
    } catch (err) {
      console.error('Failed to fetch order:', err)
    }
  }

  useEffect(() => {
    if (orderId) {
      fetchOrder(orderId)
    }
  }, [orderId])
  const handleLookupByCode = async (code) => {
    if (!code.trim()) return
    setLookupError('')
    setLookupLoading(true)
    try {
      const sn = code.trim()
      const resp = await apiFetch(`${baseUrl}/orders/by-instrument-sn?sn=${encodeURIComponent(sn)}`)
      const result = await resp.json()
      if (result.code === 20000 && result.data) {
        const orderStatus = result.data.order_status
        if (orderStatus === 'paid' || orderStatus === 'pending_shipment') {
          fetchOrder(result.data.order_id)
          setCodeInput('')
        } else {
          setLookupError('该订单当前不可发货（状态：' + (orderStatus || '未知') + '）')
        }
      } else {
        setLookupError(resolveErrorMessage(result, '未找到该乐器的待发货订单'))
      }
    } catch (err) {
      setLookupError('查询失败: ' + err.message)
    }
    setLookupLoading(false)
  }

  const handleScan = async () => {
    try {
      const code = await scanQRCode()
      if (code) handleLookupByCode(code)
    } catch (err) {
      setLookupError('扫码失败: ' + err.message)
    }
  }

  const handlePhotoCapture = (e) => {
    const files = Array.from(e.target.files || [])
    setPhotos(prev => [...prev, ...files].slice(0, 10))
  }

  const handlePhotoCaptureWeapp = async () => {
    try {
      const res = await Taro.chooseImage({ count: 10 - photos.length, sizeType: ['compressed'], sourceType: ['camera', 'album'] })
      setPhotos(prev => [...prev, ...(res.tempFilePaths || [])].slice(0, 10))
    } catch (err) {
      console.error('Failed to choose image:', err)
    }
  }

  const removePhoto = (idx) => {
    setPhotos(prev => prev.filter((_, i) => i !== idx))
  }

  // #1796 T7: 买家核身状态（T3 订单接口 user_id_verify_status）。
  const buyerVerifyStatus = order?.user_id_verify_status || ''
  const buyerVerified = !buyerVerifyStatus || buyerVerifyStatus === 'verified' // 状态未知（旧订单）不阻断

  const canSubmit = !!(logistics.company.trim() && logistics.trackingNumber.trim() && logistics.shippingFee !== '' && photos.length >= 1 && orderId && !submitting && buyerVerified)

  const handleSubmit = async () => {
    if (!canSubmit || !orderId) return

    setSubmitting(true)

    try {
      const photoUrls = []
      for (const file of photos) {
        const resp = await uploadFile(`${baseUrl}/upload`, file)
        const result = env.isMiniProgram ? JSON.parse(resp.data || '{}') : await resp.json()
        const authErr = resolveUploadError(resp, result)
        if (authErr) throw new Error(authErr)
        if (result.code === 20000 && result.data?.url) {
          photoUrls.push(result.data.url)
        }
      }

      const resp = await apiFetch(`${baseUrl}/warehouse/orders/${orderId}/shipping`, {
        method: 'PUT',
        body: JSON.stringify({
          tracking_number: logistics.trackingNumber,
          company: logistics.company,
          shipped_at: new Date().toISOString(),
          shipping_fee: Number(logistics.shippingFee) || 0,
          photos: photoUrls,
        }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.alert('发货成功')
        if (env.isMiniProgram) {
          Taro.navigateBack()
        } else {
          navigate('/staff/orders')
        }
      } else {
        dialog.alert('发货失败: ' + resolveErrorMessage(result))
      }
    } catch (err) {
      dialog.alert('发货失败: ' + err.message)
    }
    setSubmitting(false)
  }

  const handleStaffCancel = async () => {
    if (!orderId) return
    const confirmed = await dialog.confirm('确认取消订单？取消后费用将原路退还，且无法恢复。')
    if (!confirmed) return
    setCancelling(true)
    try {
      const resp = await apiFetch(`${baseUrl}/warehouse/orders/${orderId}/staff-cancel`, {
        method: 'POST',
        body: JSON.stringify({ reason: '担保人不符合要求' }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.alert('订单已取消，费用已原路退还')
        if (env.isMiniProgram) {
          Taro.navigateBack()
        } else {
          navigate('/staff/orders')
        }
      } else {
        dialog.alert('取消失败: ' + resolveErrorMessage(result))
      }
    } catch (err) {
      dialog.alert('取消失败: ' + err.message)
    }
    setCancelling(false)
  }

  return (
    <View className="min-h-screen pb-24" style={{backgroundColor: '#FDFBF7'}}>
      <H5PageHeader title="发货" onBack={() => navigate(-1)} />

      <ScrollView>
        <View className="p-4" style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
        {!order && !orderId && (
          <View className="bg-white rounded-2xl shadow-sm p-4" style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
            <Text className="font-black text-black flex items-center gap-2">
              <Scan size={18} />
              扫描乐器识别码
            </Text>
            <View
              data-testid="shipping-scan-row"
              style={{ display: 'flex', alignItems: 'center', width: '100%', gap: 8, boxSizing: 'border-box' }}
            >
              <Input
                data-testid="shipping-sn-input"
                value={codeInput}
                onInput={e => setCodeInput(getInputValue(e))}
                placeholder="输入乐器 SN 或扫码"
                className="flex-1 border rounded-lg px-3 py-2 text-sm"
                style={{ flexGrow: 1, flexShrink: 1, flexBasis: '0%', minWidth: 0, boxSizing: 'border-box' }}
              />
              <Button
                data-testid="shipping-query-btn"
                onClick={() => handleLookupByCode(codeInput)}
                disabled={lookupLoading || !codeInput.trim()}
                className="px-4 py-2 bg-black text-white rounded-lg text-sm font-black"
                style={{ flexShrink: 0, whiteSpace: 'nowrap', minWidth: '92px', boxSizing: 'border-box' }}
              >
                <Text className="text-sm">{lookupLoading ? '查询中...' : '查询'}</Text>
              </Button>
              <Button
                data-testid="shipping-scan-btn"
                onClick={handleScan}
                className="px-4 py-2 bg-black text-white rounded-lg text-sm font-black"
                style={{ flexShrink: 0, boxSizing: 'border-box' }}
              >
                <Scan size={18} />
              </Button>
            </View>
            {lookupError && (
              <Text className="text-sm text-red-500 font-medium">{lookupError}</Text>
            )}
          </View>
        )}

        {order && instrument && (
          <>
            <InstrumentInfo instrument={instrument} />

            {/* Order Info */}
            <View className="bg-white mt-3 rounded-2xl shadow-sm p-4">
              <Text className="font-black text-black mb-3">订单信息</Text>
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                <View className="flex items-start gap-2">
                  <Text className="text-xs font-bold text-zinc-400 w-16 flex-shrink-0">订单号</Text>
                  <Text className="text-sm text-black font-mono font-medium truncate" title={order.id}>{order.id.length > 32 ? order.id.slice(0, 32) + '...' : order.id}</Text>
                </View>
                <View className="flex items-start gap-2">
                  <Text className="text-xs font-bold text-zinc-400 w-16 flex-shrink-0">创建时间</Text>
                  <Text className="text-sm text-black font-medium">{order.created_at ? formatBeijingDateTimeShort(order.created_at) : '-'}</Text>
                </View>
                {order.user_name && (
                  <View className="flex items-start gap-2">
                    <Text className="text-xs font-bold text-zinc-400 w-16 flex-shrink-0">创建人</Text>
                    <Text className="text-sm text-black font-medium">{order.user_name}</Text>
                    {/* #1796 T7: 核身角标（仅聚合状态，无敏感字段） */}
                    {buyerVerifyStatus && buyerVerifyStatus !== 'verified' && (
                      <Text className={`text-xs font-bold px-2 py-0.5 rounded-full ${buyerVerifyStatus === 'pending_review' ? 'bg-amber-100 text-amber-600' : 'bg-red-100 text-red-500'}`}>
                        {buyerVerifyStatus === 'pending_review' ? '审核中' : '未核身'}
                      </Text>
                    )}
                  </View>
                )}
                {order.delivery_address && (
                  <View className="flex items-start gap-2">
                    <Text className="text-xs font-bold text-zinc-400 w-16 flex-shrink-0">收件地址</Text>
                    <Text className="text-sm text-black font-medium">{formatDeliveryAddress(order.delivery_address)}</Text>
                  </View>
                )}
              </View>
            </View>

            {/* ID photo verification (#1599) */}
            {order.user_id && (
              <View className="mt-3">
                <StaffIdPhotoViewer userId={order.user_id} />
              </View>
            )}

            {/* Deposit-free warning card (#1557) */}
            {order.deposit_waived && (
              <View className="bg-amber-50 border border-amber-300 mt-3 rounded-2xl p-4">
                <Text className="font-black text-amber-700 mb-2">⚠️ 本订单为免押金订单</Text>
                <Text className="text-xs text-amber-700 leading-relaxed">
                  如担保人不符合要求，请取消订单（费用将原路退还）。
                </Text>
                {(order.guarantors || []).length > 0 && (
                  <View className="mt-2" style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                    {order.guarantors.map((g, i) => (
                      <Text key={g.id || i} className="block text-xs text-amber-800 bg-white rounded-lg px-2.5 py-1.5">
                        {g.name} · {g.phone}
                        {(g.company || g.title) ? ` · ${[g.company, g.title].filter(Boolean).join(' / ')}` : ''}
                      </Text>
                    ))}
                  </View>
                )}
                <Button
                  onClick={handleStaffCancel}
                  disabled={cancelling}
                  className="w-full mt-3 py-2.5 bg-red-500 text-white rounded-xl font-black"
                >
                  {cancelling ? '处理中...' : '取消订单'}
                </Button>
              </View>
            )}
            {/* Logistics Info */}
            <View className="bg-white mt-3 rounded-2xl shadow-sm p-4" style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
              <Text className="font-black text-black flex items-center gap-2">
                <Text className="w-2 h-2 bg-red-500 rounded-full inline-block" />
                物流信息
                <Text className="text-xs text-zinc-400 font-normal">（必填）</Text>
              </Text>
              <Text className="text-xs text-zinc-400">请填写发货物流信息，用于配送乐器</Text>
              <View>
                <Text className="text-xs font-bold text-zinc-500 mb-1">承运公司</Text>
                <Input
                  value={logistics.company}
                  onInput={e => setLogistics({ ...logistics, company: getInputValue(e) })}
                  placeholder="如：顺丰速运"
                  className="w-full border rounded-lg px-3 py-2 text-sm"
                />
              </View>
              <View>
                <Text className="text-xs font-bold text-zinc-500 mb-1">快递单号</Text>
                <Input
                  value={logistics.trackingNumber}
                  onInput={e => setLogistics({ ...logistics, trackingNumber: getInputValue(e) })}
                  placeholder="请输入快递单号"
                  className="w-full border rounded-lg px-3 py-2 text-sm"
                />
              </View>
              <View>
                <Text className="text-xs font-bold text-zinc-500 mb-1">物流费（元）</Text>
                <Input
                  type="digit" // #1754: weapp number 键盘无小数点 → digit
                  value={logistics.shippingFee}
                  onInput={e => setLogistics({ ...logistics, shippingFee: getInputValue(e) })}
                  placeholder="请输入物流费"
                  className="w-full border rounded-lg px-3 py-2 text-sm"
                />
              </View>
            </View>

            {/* Photo Capture */}
            <View className="bg-white mt-3 rounded-2xl shadow-sm p-4">
              <Text className="font-black text-black mb-3 flex items-center gap-2">
                <Camera size={16} />
                拍照留档
                <Text className="text-xs text-red-500 font-normal">（必填，至少 1 张）</Text>
              </Text>
              <View className="grid grid-cols-3 gap-2 mb-3">
                {photos.map((file, i) => (
                  <View key={i} className="relative aspect-square rounded-lg overflow-hidden border">
                    <Image src={env.isMiniProgram ? file : URL.createObjectURL(file)} alt="" className="w-full h-full object-cover" />
                    <Button
                      onClick={() => removePhoto(i)}
                      className="absolute top-1 right-1 rounded-full w-5 h-5 flex items-center justify-center"
                    >
                      <Text className="text-white text-xs">✕</Text>
                    </Button>
                  </View>
                ))}
                {photos.length < 10 && (
                  env.isMiniProgram ? (
                    <View className="aspect-square border-2 border-dashed border-gray-300 rounded-lg flex flex-col items-center justify-center text-gray-400" onClick={handlePhotoCaptureWeapp}>
                      <Camera size={24} />
                      <Text className="text-xs mt-1">拍摄</Text>
                    </View>
                  ) : (
                    <label className="aspect-square border-2 border-dashed border-gray-300 rounded-lg flex flex-col items-center justify-center cursor-pointer text-gray-400">
                      <Camera size={24} />
                      <Text className="text-xs mt-1">拍摄</Text>
                      <input type="file" accept="image/*" capture="environment" multiple className="hidden" onChange={handlePhotoCapture} />
                    </label>
                  )
                )}
              </View>
              {photos.length === 0 && (
                <Text className="text-xs text-red-500 font-normal">请先拍照存档（至少 1 张）</Text>
              )}
              {photos.length > 0 && (
                <Text className="text-xs text-gray-400">已拍摄 {photos.length} 张，最多 10 张</Text>
              )}
            </View>
          </>
        )}
        </View>
      </ScrollView>

      {/* Submit Button */}
      {order && (
        <View className="fixed bottom-0 left-0 right-0 bg-white border-t border-zinc-100 p-4 safe-area-pb shadow-2xl">
          {/* #1796 T7: 未核身提示（置灰原因，非静默） */}
          {!buyerVerified && (
            <Text className="block text-center text-red-500 text-xs mb-2">
              用户未完成实名核身，请联系平台运营完成审核
            </Text>
          )}
          <Button
            onClick={handleSubmit}
            disabled={!canSubmit}
            style={{ width: '100%', margin: 0, backgroundColor: canSubmit ? '#B98E5F' : '#d4d4d8', color: '#fff', fontWeight: '800', fontSize: 16, height: 48, borderRadius: 999, display: 'flex', alignItems: 'center', justifyContent: 'center', letterSpacing: '0.05em' }}
          >
            {submitting ? '处理中...' : photos.length === 0 ? '请先拍照存档' : !buyerVerified ? '等待核身' : '提交发货'}
          </Button>
        </View>
      )}
    </View>
  )
}
