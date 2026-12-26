import { useState, useEffect } from 'react'
import { formatCents } from '../utils/money'
import { useNavigate, useSearchParams } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text, Button, ScrollView, Input, Textarea, Image, Video } from '@tarojs/components'
import { apiFetch , resolveErrorMessage } from '../services/api'
import { formatDeliveryAddress } from '../utils/format'
import { photoSrc } from '../utils/media'
import { ArrowLeft, Truck, Wrench, RotateCcw, CheckCircle, User, Archive, Clock } from 'lucide-react'
import { dialog, env, storage, previewImage } from '../platform'
import InstrumentInfo from '../components/InstrumentInfo'
import LeaseInfo from '../components/LeaseInfo'

const eventLabels = {
  'pending_shipment → shipped': '寄出乐器',
  'shipped → in_lease': '租赁开始',
  'in_lease → returning': '申请归还',
  'returning → pending_damage_response': '归还定损',
  'pending_damage_response → assessed': '定损确认',
  'returning → returned': '收到归还',
  'returning → completed': '订单完成',
  'returned → assessed': '定损',
  'assessed → maintenance': '维修中',
  'maintenance → repaired': '完成维修',
  'returned → completed': '订单完成',
  ' → paid': '已支付',
  ' → pending_shipment': '待发货',
  ' → cancelled': '已取消',
  'paid → cancelled': '订单取消',
}

function formatActivityTime(timeStr) {
  if (!timeStr) return ''
  const d = new Date(timeStr)
  return `${d.getFullYear()}年${d.getMonth() + 1}月${d.getDate()}日`
}

function parsePricing(pricing) {
  if (!pricing) return []
  if (Array.isArray(pricing)) return pricing
  if (typeof pricing === 'string') {
    try { return JSON.parse(pricing) } catch { return [] }
  }
  return []
}

export default function StaffInstrumentDetail() {
  const [searchParams] = useSearchParams()
  const navigate = useNavigate()
  const id = searchParams.get('id') || ''
  const [instrument, setInstrument] = useState(null)
  const [loading, setLoading] = useState(true)
  const [actionLoading, setActionLoading] = useState(false)
  const [activeOrder, setActiveOrder] = useState(null)
  const [sessions, setSessions] = useState([])
  const [authError, setAuthError] = useState(false)
  const [previewVideoUrl, setPreviewVideoUrl] = useState(null)

  const baseUrl = env.apiBaseUrl

  useEffect(() => {
    if (!id) {
      // #3389: no id (query-less entry / empty path segment) must land on the
      // existing `!instrument` terminal state instead of spinning forever.
      setLoading(false)
      return
    }
    const fetchInstrument = async () => {
      try {
        setLoading(true)
        const resp = await apiFetch(`${baseUrl}/instruments/${id}`)
        const result = await resp.json()
        if (result.code === 40104) {
          setAuthError(true)
          return
        }
        if (result.code === 20000) {
          setInstrument(result.data)
          const inst = result.data
          if (inst.sn && inst.stock_status === 'rented') {
            try {
              const orderResp = await apiFetch(`${baseUrl}/orders/by-instrument-sn?sn=${encodeURIComponent(inst.sn)}`)
              const orderResult = await orderResp.json()
              if (orderResult.code === 20000 && orderResult.data) {
                setActiveOrder(orderResult.data)
              }
            } catch {}
          }
        }
      } catch (err) {
        console.error('Failed to fetch instrument:', err)
      }
      setLoading(false)
    }
    fetchInstrument()
  }, [id])

  useEffect(() => {
    const fetchActivityLog = async () => {
      try {
        const resp = await apiFetch(`${baseUrl}/instruments/${id}/activity-log`)
        const result = await resp.json()
        if (result.code === 20000 && result.data?.sessions) {
          setSessions(result.data.sessions)
        }
      } catch (err) {
        console.error('Failed to fetch activity log:', err)
      }
    }
    if (id) fetchActivityLog()
  }, [id])

  const statusColor = {
    available: 'bg-green-100 text-green-700',
    rented: 'bg-indigo-100 text-indigo-700',
    maintenance: 'bg-orange-100 text-orange-700',
    archived: 'bg-gray-100 text-gray-700',
    lost: 'bg-gray-100 text-gray-700',
  }

  const statusLabel = {
    available: '可租',
    rented: '租赁中',
    maintenance: '维修中',
    archived: '已下架',
    lost: '已丢失',
  }

  const handleShip = async () => {
    if (instrument.stock_status !== 'rented') {
      dialog.alert('乐器不在租赁中状态，无法发货')
      return
    }
    if (env.isMiniProgram) {
      Taro.navigateTo({ url: `/pages-weapp/shipping-interface/index?instrument=${instrument.id}` })
    } else {
      navigate(`/staff/shipping?instrument=${instrument.id}`)
    }
  }

  const handleReceive = async () => {
    if (instrument.stock_status !== 'rented') {
      dialog.alert('乐器不在租赁状态')
      return
    }
    if (activeOrder) {
      if (env.isMiniProgram) {
        Taro.navigateTo({ url: `/pages-weapp/staff-receive-confirm/index?order_id=${activeOrder.order_id}&instrument=${instrument.id}` })
      } else {
        navigate(`/staff/receiving?order_id=${activeOrder.order_id}&instrument=${instrument.id}`)
      }
    } else {
      dialog.alert('未找到关联订单')
    }
  }

  const handleCompleteMaintenance = async () => {
    if (instrument.stock_status !== 'maintenance') {
      dialog.alert('乐器不在维修中状态')
      return
    }
    try {
      setActionLoading(true)
      const maintResp = await apiFetch(`${baseUrl}/instruments/${id}/status`, {
        method: 'PUT',
        body: JSON.stringify({ stock_status: 'available' }),
      })
      const maintResult = await maintResp.json()
      if (maintResult.code === 20000) {
        dialog.alert('维修完成')
        if (env.isMiniProgram) {
          Taro.navigateBack()
        } else {
          navigate('/staff/instruments')
        }
      } else {
        dialog.alert('操作失败: ' + maintResult.message)
      }
    } catch (err) {
      dialog.alert('操作失败: ' + err.message)
    }
    setActionLoading(false)
  }

  const handleArchive = async () => {
    try {
      setActionLoading(true)
      const resp = await apiFetch(`${baseUrl}/instruments/${id}/status`, {
        method: 'PUT',
        body: JSON.stringify({ stock_status: 'archived' }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.alert('已下架')
        if (env.isMiniProgram) {
          Taro.navigateBack()
        } else {
          navigate('/staff/instruments')
        }
      } else {
        dialog.alert('操作失败: ' + resolveErrorMessage(result))
      }
    } catch (err) {
      dialog.alert('操作失败: ' + err.message)
    }
    setActionLoading(false)
  }

  if (authError) {
    return (
      <View className="min-h-screen flex items-center justify-center" style={{backgroundColor: '#FDFBF7'}}>
        <Text className="text-zinc-500 font-black text-center px-8">无权限访问该页面</Text>
      </View>
    )
  }

  if (loading) {
    return (
      <View className="min-h-screen flex items-center justify-center" style={{backgroundColor: '#FDFBF7'}}>
        <Text className="text-zinc-500 font-black">加载中...</Text>
      </View>
    )
  }

  if (!instrument) {
    return (
      <View className="min-h-screen flex items-center justify-center" style={{backgroundColor: '#FDFBF7'}}>
        <Text className="text-zinc-400 font-black">乐器不存在</Text>
      </View>
    )
  }

  const pricing = parsePricing(instrument.pricing)
  const pricingInfo = pricing[0] || {}

  return (
    <View className="min-h-screen pb-24" style={{backgroundColor: '#FDFBF7'}}>
      {!env.isMiniProgram && (
        <View className=" px-4 pt-4 pb-3 flex items-center gap-2" style={{ backgroundImage: 'linear-gradient(to bottom, #FDF4E7, #FFFFFF)' }}>
          <View onClick={() => navigate(-1)}><ArrowLeft size={20} className="text-black" /></View>
          <Text className="text-lg font-black text-black">乐器详情</Text>
        </View>
      )}

      <View className="p-4" style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
        {/* Image */}
        <InstrumentInfo instrument={instrument} />

        {/* Basic Info */}
        <View className="bg-white mt-3 rounded-2xl shadow-sm p-4">
          <View className="flex items-center justify-between mb-3">
            <Text data-testid="staff-instrument-title" className="text-lg font-black">{instrument.sn || '-'}</Text>
            <Text className={`px-3 py-1 rounded-full text-sm font-black ${statusColor[instrument.stock_status] || 'bg-gray-100'}`}>
              {statusLabel[instrument.stock_status] || instrument.stock_status}
            </Text>
          </View>
          <View className="text-sm" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            <View className="flex justify-between">
              <Text className="text-zinc-500 font-medium">SN</Text>
              <Text className="font-mono font-black">{instrument.sn || '-'}</Text>
            </View>
            <View className="flex justify-between">
              <Text className="text-zinc-500 font-medium">分类</Text>
              <Text className="font-black">{instrument.category_name || '-'}</Text>
            </View>
            <View className="flex justify-between">
              <Text className="text-zinc-500 font-medium">分级</Text>
              <Text className="font-black">{instrument.level_name || instrument.level || '-'}</Text>
            </View>
            <View className="flex justify-between">
              <Text className="text-zinc-500 font-medium">网点</Text>
              <Text className="font-black">{instrument.site_name || '-'}</Text>
            </View>
            {instrument.properties && Object.keys(instrument.properties).length > 0 && (
              <View className="pt-2 border-t border-zinc-100">
                <Text className="text-zinc-500 text-xs block mb-1 font-medium">动态属性</Text>
                {Object.entries(instrument.properties).map(([key, vals]) => (
                  <View key={key} className="flex justify-between text-xs mt-1">
                    <Text className="text-zinc-400">{key}</Text>
                    <Text className="font-black">{(Array.isArray(vals) ? vals : [vals]).join(', ')}</Text>
                  </View>
                ))}
              </View>
            )}
          </View>
        </View>

        {/* Lease Info - Only for reserved/returning */}
        {activeOrder && (
          <LeaseInfo
            status={activeOrder.status}
            startDate={activeOrder.start_date}
            endDate={activeOrder.end_date}
            deliveredAt={activeOrder.delivered_at}
            dailyRate={activeOrder.pricing_breakdown?.final_daily_rent || activeOrder.pricing_breakdown?.base_daily_rent || 0}
            rentDays={activeOrder.pricing_breakdown?.rent_days || 0}
            createdAt={activeOrder.created_at}
          />
        )}

        {/* Pricing Info */}
        <View className="bg-white mt-3 rounded-2xl shadow-sm p-4">
          <Text className="font-black text-base text-black mb-3">租赁设置</Text>
          <View className="text-sm" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            <View className="flex justify-between">
              <Text className="text-zinc-500 font-medium">日租金</Text>
              <Text className="font-black">¥{formatCents((pricingInfo.daily_rent || instrument.base_daily_rate || 0 || 0))}</Text>
            </View>
            <View className="flex justify-between">
              <Text className="text-zinc-500 font-medium">押金</Text>
              <Text className="font-black">¥{formatCents((pricingInfo.deposit || 0 || 0))}</Text>
            </View>
            <View className="flex justify-between">
              <Text className="text-zinc-500 font-medium">物流费</Text>
              <Text className="font-black">¥{formatCents((pricingInfo.shipping_fee || 0 || 0))}</Text>
            </View>
            <View className="flex justify-between">
              <Text className="text-zinc-500 font-medium">逾期日费</Text>
              <Text className="font-black">¥{formatCents((pricingInfo.overdue_daily_fee || pricingInfo.daily_rent || 0 || 0))}</Text>
            </View>
          </View>
        </View>

        {/* Activity Log Timeline */}
        {sessions.length > 0 && (
          <View className="bg-white mt-3 rounded-2xl shadow-sm p-4">
            <View className="flex items-center gap-2 mb-4">
              <Clock size={18} className="text-zinc-400" />
              <Text className="font-black text-base text-black">操作记录</Text>
            </View>
            {sessions.map((session) => (
              <View key={session.order_id}>
                {session.events?.map((event, ei) => {
                  const label = eventLabels[event.status_key || event.event] || event.event
                  return (
                    <View key={ei} className="relative pl-6 pb-4 border-l-2 border-zinc-200">
                      <View className="text-sm">
                        <View className="flex items-center gap-2">
                          <Text className="font-black">{label}</Text>
                          <Text className="text-zinc-400 text-xs">{formatActivityTime(event.time)}</Text>
                        </View>
                        {event.operator && (
                          <Text className="text-zinc-400 text-xs">{event.operator}</Text>
                        )}
                        {event.media?.length > 0 && (
                          <View className="flex gap-2 mt-2 flex-wrap">
                            {event.media.map((m, mi) => {
                              if (m.file_type === 'image') {
                                return (
                                  <Image
                                    key={`image-${mi}-${m.url}`}
                                    data-testid="staff-activity-image"
                                    src={photoSrc(m.url)}
                                    className="w-16 h-16 rounded object-cover"
                                    mode="aspectFill"
                                    onClick={() => {
                                      const images = event.media
                                        .filter(x => x.file_type === 'image')
                                        .map(x => photoSrc(x.url))
                                      previewImage({ urls: images, current: photoSrc(m.url) })
                                    }}
                                  />
                                )
                              }
                              if (m.file_type === 'video') {
                                return (
                                  <View
                                    key={`video-${mi}-${m.url}`}
                                    data-testid="staff-activity-video-thumb"
                                    className="relative"
                                    onClick={() => setPreviewVideoUrl(photoSrc(m.url))}
                                  >
                                    <Image
                                      src={photoSrc(m.url)}
                                      className="w-16 h-16 rounded object-cover"
                                      mode="aspectFill"
                                    />
                                    <View className="absolute inset-0 flex items-center justify-center rounded" style={{ backgroundColor: 'rgba(0,0,0,0.3)' }}>
                                      <Text className="text-white text-xs">▶</Text>
                                    </View>
                                  </View>
                                )
                              }
                              return null
                            })}
                          </View>
                        )}
                      </View>
                    </View>
                  )
                })}
              </View>
            ))}
          </View>
        )}

        {/* Booker Info Card - Only show for reserved status */}
        {instrument.stock_status === 'rented' && (instrument.booker_name || instrument.booker_phone) && (
          <View className="mb-4 p-4 bg-yellow-50 border border-yellow-200 rounded-lg">
            <View className="flex items-center gap-2 mb-3">
              <User size={18} className="text-yellow-600" />
              <Text className="font-black text-yellow-800">预约人信息</Text>
            </View>
            {instrument.booker_name && (
              <View className="mb-2 text-sm">
                <Text className="text-gray-500">姓名：</Text>
                <Text className="text-gray-800">{instrument.booker_name}</Text>
              </View>
            )}
            {instrument.booker_phone && (
              <View className="mb-2 text-sm">
                <Text className="text-gray-500">电话：</Text>
                <Text className="text-gray-800">{instrument.booker_phone}</Text>
              </View>
            )}
            {instrument.booker_email && (
              <View className="mb-2 text-sm">
                <Text className="text-gray-500">邮箱：</Text>
                <Text className="text-gray-800">{instrument.booker_email}</Text>
              </View>
            )}
            {instrument.delivery_address && (
              <View className="text-sm">
                <Text className="text-gray-500">收货地址：</Text>
                <Text className="text-gray-800">{formatDeliveryAddress(instrument.delivery_address)}</Text>
              </View>
            )}
          </View>
        )}
      </View>

      {/* Action Buttons */}
      <View className="fixed bottom-0 left-0 right-0 bg-white border-t border-zinc-100 p-4 safe-area-pb shadow-2xl">
        {(() => {
          const mapping = storage.getJSON('permission_mapping', {})
          const cusPerm = parseInt(storage.getItem('user_cus_perm') || '0')
          const has = (code) => { const b = mapping[code]; return b !== undefined && (cusPerm & (1 << b)) !== 0 }
          return (
            <View className="flex gap-3">
              {instrument.stock_status === 'available' && has('instrument:edit') && (
                <Button onClick={handleArchive} disabled={actionLoading} className="flex-1 py-3 bg-zinc-600 text-white rounded-2xl font-black flex items-center justify-center gap-2">
                  <Archive size={18} />下架
                </Button>
              )}
              {instrument.stock_status === 'rented' && has('order:update') && activeOrder && ['paid', 'pending_shipment'].includes(activeOrder.status) && (
                <Button onClick={handleShip} className="flex-1 py-3 bg-blue-600 text-white rounded-2xl font-black flex items-center justify-center gap-2">
                  <Truck size={18} />发货
                </Button>
              )}
              {instrument.stock_status === 'returning' && has('order:update') && (
                <Button onClick={handleReceive} disabled={actionLoading || !activeOrder} className="flex-1 py-3 text-white rounded-2xl font-black flex items-center justify-center gap-2">
                  <RotateCcw size={18} />接收
                </Button>
              )}
              {instrument.stock_status === 'maintenance' && has('order:update') && (
                <Button onClick={() => env.isMiniProgram ? dialog.alert('维修功能请在 H5 端使用') : navigate(`/repair?instrument_id=${id}`)} className="flex-1 py-3 bg-purple-600 text-white rounded-2xl font-black flex items-center justify-center gap-2">
                  <Wrench size={18} />送修
                </Button>
              )}
              {(instrument.stock_status === 'returned' || instrument.stock_status === 'assessed') && has('order:update') && (
                <Button onClick={() => env.isMiniProgram ? dialog.alert('维修功能请在 H5 端使用') : navigate(`/repair?instrument_id=${id}`)} className="flex-1 py-3 bg-green-600 text-white rounded-2xl font-black flex items-center justify-center gap-2">
                  <CheckCircle size={18} />完成订单
                </Button>
              )}
              {instrument.stock_status === 'rented' && has('inventory:manage') && activeOrder && ['returning', 'in_lease'].includes(activeOrder.status) && (
                <Button onClick={handleReceive} disabled={actionLoading || !activeOrder} className="py-3 bg-green-600 text-white rounded-lg font-black flex items-center justify-center gap-2">
                  <RotateCcw size={18} />接收确认
                </Button>
              )}
              {instrument.stock_status === 'maintenance' && (
                <>
                  {instrument.repair_status === 'repair_pending' && (
                    <Button onClick={() => env.isMiniProgram ? dialog.alert('维修功能请在 H5 端使用') : navigate(`/repair?instrument_id=${id}`)} className="py-3 bg-purple-500 text-white rounded-lg font-medium flex items-center justify-center gap-2">
                      <CheckCircle size={18} />开始维修
                    </Button>
                  )}
                  {instrument.repair_status === 'repair_in_progress' && (
                    <Button onClick={() => env.isMiniProgram ? dialog.alert('维修功能请在 H5 端使用') : navigate(`/repair?instrument_id=${id}`)} className="py-3 bg-purple-500 text-white rounded-lg font-medium flex items-center justify-center gap-2">
                      <CheckCircle size={18} />维修完成
                    </Button>
                  )}
                  {instrument.repair_status === 'repair_completed' && (
                    <Button onClick={() => env.isMiniProgram ? dialog.alert('维修功能请在 H5 端使用') : navigate(`/repair?instrument_id=${id}`)} className="py-3 bg-green-600 text-white rounded-lg font-medium flex items-center justify-center gap-2">
                      <CheckCircle size={18} />验收
                    </Button>
                  )}
                </>
              )}
            </View>
          )
        })()}
      </View>

      {previewVideoUrl && (
        <View
          data-testid="staff-activity-video-overlay"
          onClick={() => setPreviewVideoUrl(null)}
          style={{ position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, zIndex: 10000, backgroundColor: 'rgba(0,0,0,0.9)', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
        >
          <View
            onClick={(e) => { if (e && e.stopPropagation) e.stopPropagation() }}
            style={{ width: '100%', maxHeight: '100%' }}
          >
            <Video
              data-testid="staff-activity-video"
              src={previewVideoUrl}
              controls
              style={{ width: '100%', maxHeight: '100%' }}
            />
          </View>
          <View
            data-testid="staff-activity-video-close"
            onClick={(e) => { if (e && e.stopPropagation) e.stopPropagation(); setPreviewVideoUrl(null) }}
            style={{ position: 'fixed', top: 20, right: 20, zIndex: 10001, color: '#fff', fontSize: 28, cursor: 'pointer', width: 40, height: 40, display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: 'rgba(0,0,0,0.5)', borderRadius: '50%' }}
          >
            ✕
          </View>
        </View>
      )}
    </View>
  )
}
