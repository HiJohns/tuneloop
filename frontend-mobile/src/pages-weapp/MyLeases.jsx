import { useState, useEffect } from 'react'
import { formatCents } from '../utils/money'
import Taro, { useDidShow } from '@tarojs/taro'
import { View, Text, Button, ScrollView, Image } from '@tarojs/components'
import { apiFetch, getToken, resolveErrorMessage } from '../services/api'
import { dialog, env } from '../platform'
import LeaseFilterBar from '../components/LeaseFilterBar'
import {
  LEASE_MAIN_TABS,
  LEASE_SUB_FILTERS,
  leaseInitFilter,
  filterLeaseOrders,
} from '../utils/leaseFilters.mjs'
import { formatBeijingDate } from '../utils/format'
import { t } from '../i18n'

const STATUS_LABELS = {
  reserved: t('未支付'), paid: t('待发货'), pending_shipment: t('待发货'),
  shipped: t('已发货'), in_lease: t('租赁中'),
  returning: t('归还中'), returned: t('已归还'), completed: t('已完成'),
  cancelled: t('已取消'), expired: t('超期'), transferred: t('已过户'),
  damage_appealing: t('定损申诉'), pending_damage_response: t('待回应定损'),
  deposit_refunding: t('结算处理中'),
}

const STATUS_COLORS = {
  reserved: { backgroundColor: '#dbeafe', color: '#1d4ed8' },
  paid: { backgroundColor: '#ffedd5', color: '#c2410c' },
  pending_shipment: { backgroundColor: '#ffedd5', color: '#c2410c' },
  shipped: { backgroundColor: '#dcfce7', color: '#15803d' },
  in_lease: { backgroundColor: '#e0e7ff', color: '#4338ca' },
  returning: { backgroundColor: '#fef9c3', color: '#a16207' },
  returned: { backgroundColor: '#f3f4f6', color: '#4b5563' },
  completed: { backgroundColor: '#f3f4f6', color: '#4b5563' },
  cancelled: { backgroundColor: '#fee2e2', color: '#b91c1c' },
  expired: { backgroundColor: '#fee2e2', color: '#b91c1c' },
  transferred: { backgroundColor: '#f3e8ff', color: '#7e22ce' },
  damage_appealing: { backgroundColor: '#ffedd5', color: '#c2410c' },
  pending_damage_response: { backgroundColor: '#fee2e2', color: '#b91c1c' },
  deposit_refunding: { backgroundColor: '#fef3c7', color: '#b45309' },
}

const getActualRent = (order) => {
  if (!order.pricing_breakdown) return 0
  try {
    const pb = typeof order.pricing_breakdown === 'string'
      ? JSON.parse(order.pricing_breakdown)
      : order.pricing_breakdown
    return pb?.total_amount || pb?.actual_rent_amount || 0
  } catch { return 0 }
}

// #3760: persist the selected {mainTab, subFilter} pair so weapp page
// re-mounts/rebuilds keep the last selection. Only valid pairs are stored or
// restored; explicit `?status=` entry params always take precedence.
const LEASE_FILTER_STORAGE_KEY = 'my_leases_filter'
const DEFAULT_LEASE_FILTER = { mainTab: 'active', subFilter: '' }
const MAIN_TAB_KEYS = LEASE_MAIN_TABS.map((tab) => tab.key)

function subFilterKeys(mainTab) {
  return (LEASE_SUB_FILTERS[mainTab] || []).map((filter) => filter.key)
}

function isValidLeaseFilterPair(pair) {
  if (!pair || typeof pair !== 'object') return false
  const { mainTab, subFilter } = pair
  return MAIN_TAB_KEYS.includes(mainTab)
    && typeof subFilter === 'string'
    && subFilterKeys(mainTab).includes(subFilter)
}

function readStoredLeaseFilter() {
  try {
    const raw = Taro.getStorageSync(LEASE_FILTER_STORAGE_KEY)
    let parsed = raw
    if (typeof raw === 'string') {
      if (!raw) return { ...DEFAULT_LEASE_FILTER }
      parsed = JSON.parse(raw)
    }
    if (isValidLeaseFilterPair(parsed)) {
      return { mainTab: parsed.mainTab, subFilter: parsed.subFilter }
    }
  } catch {
    // Corrupt/unavailable storage must not block rendering.
  }
  return { ...DEFAULT_LEASE_FILTER }
}

function writeStoredLeaseFilter(pair) {
  if (!isValidLeaseFilterPair(pair)) return
  try {
    Taro.setStorageSync(LEASE_FILTER_STORAGE_KEY, pair)
  } catch {
    // Storage failure is non-fatal; keep the current UI state.
  }
}

export default function MyLeases() {
  const nav = (url) => {
    if (Taro.getCurrentPages().length >= 9) {
      Taro.reLaunch({ url })
    } else {
      Taro.navigateTo({ url })
    }
  }
  const instance = Taro.getCurrentInstance()
  const routerParams = instance.router?.params || {}
  const hasExplicitStatus = Object.prototype.hasOwnProperty.call(routerParams, 'status')
  const initialPair = hasExplicitStatus
    ? leaseInitFilter(String(routerParams.status || ''))
    : readStoredLeaseFilter()
  const [mainTab, setMainTab] = useState(initialPair.mainTab)
  const [subFilter, setSubFilter] = useState(initialPair.subFilter)
  const [orders, setOrders] = useState([])
  const [loading, setLoading] = useState(true)
  const [page, setPage] = useState(1)
  const [loadingMore, setLoadingMore] = useState(false)
  const [hasMore, setHasMore] = useState(true)
  const [refreshKey, setRefreshKey] = useState(0)

  useDidShow(() => {
    setRefreshKey(k => k + 1)
    // #2175: 二级页（navigateTo）——status 由 router.params 传入（见 initStatus）
  })

  const baseUrl = env.apiBaseUrl
  const fixImg = (url) => url && !url.startsWith('http') && !url.startsWith('data:') ? baseUrl.replace(/\/api$/, '') + url : url

  const token = getToken()
  const isStaff = (() => {
    try {
      if (!token) return false
      const payload = JSON.parse(atob(token.split('.')[1]))
      return payload?.role && payload.role !== 'USER'
    } catch { return false }
  })()

  useEffect(() => {
    setPage(1)
    setOrders([])
    setHasMore(true)
  }, [baseUrl, mainTab, subFilter, refreshKey])

  useEffect(() => {
    writeStoredLeaseFilter({ mainTab, subFilter })
  }, [mainTab, subFilter])

  useEffect(() => {
    const fetchOrders = async () => {
      if (page === 1) setLoading(true)
      else setLoadingMore(true)
      try {
        const statusKey = subFilter || ''
        let url = `${baseUrl}/orders?page=${page}&page_size=10`
        if (statusKey) url += `&status=${statusKey}`
        const resp = await apiFetch(url)
        const result = await resp.json()
        let list = []
        if (result.code === 20000) {
          list = result.data?.list || []
        }
        list = filterLeaseOrders(list, mainTab, subFilter)
        setOrders(prev => page === 1 ? list : [...prev, ...list])
        setHasMore((result.data?.total || 0) > (page * 10))
      } catch (err) {
        console.error('Failed to fetch orders:', err)
      }
      setLoading(false)
      setLoadingMore(false)
    }
    fetchOrders()
  }, [page, baseUrl, mainTab, subFilter, refreshKey])

  const handleCancelFromList = async (orderId, status) => {
    if (!(await dialog.confirm('确认取消该订单？取消后不可恢复。', { title: '取消订单' }))) return
    try {
      const resp = await apiFetch(`${baseUrl}/orders/${orderId}/cancel-by-user`, { method: 'POST' })
      const result = await resp.json()
      if (result.code === 20000) {
        if (result.data?.refund_amount > 0) {
          Taro.redirectTo({ url: `/pages-weapp/payment/index?type=refund&id=${orderId}` })
        } else {
          setOrders(prev => prev.map(o => o.id === orderId ? { ...o, status: 'cancelled' } : o))
        }
      } else {
        dialog.alert(resolveErrorMessage(result, '请稍后重试'), { title: t('取消失败') })
      }
    } catch (err) {
      dialog.alert(resolveErrorMessage(err, '网络异常，请重试'), { title: t('取消失败') })
    }
  }

  return (
    <View style={{ display: 'flex', flexDirection: 'column', height: '100vh', backgroundColor: '#FDFBF7', width: '100%', overflow: 'hidden' }}>
      {/* Title bar removed — native navigation bar shows 我的租赁 (#1511) */}

      <LeaseFilterBar
        mainTab={mainTab}
        subFilter={subFilter}
        onMainTabChange={(tab) => { setMainTab(tab); setSubFilter('') }}
        onSubFilterChange={(key) => setSubFilter(key)}
      />

      <ScrollView scrollY style={{ flex: '1 1 0%', paddingBottom: 72, minHeight: 0, overflowY: 'auto', overflowX: 'hidden', width: '100%' }}
        onScrollToLower={() => {
          if (!loadingMore && hasMore) {
            setLoadingMore(true)
            setPage(prev => prev + 1)
          }
        }}
        lowerThreshold={50}
        enableBackToTop
      >
        <View style={{ paddingLeft: 16, paddingRight: 16, overflow: 'hidden' }}>
        {loading ? (
          <View style={{ textAlign: 'center', paddingTop: 64, paddingBottom: 64, color: '#a1a1aa', fontWeight: '500' }}>加载中...</View>
        ) : orders.length === 0 ? (
          <View style={{ textAlign: 'center', paddingTop: 64, paddingBottom: 64 }}>
            <Text style={{ fontSize: 48, color: '#e4e4e7', marginBottom: 16, textAlign: 'center' }}>📦</Text>
            <Text style={{ color: '#a1a1aa', fontWeight: '500', textAlign: 'center' }}>暂无租约</Text>
          </View>
        ) : (
          <>
          <View>
              {orders.map(order => {
              const showReturn = !isStaff && order.status === 'in_lease'
              const showStaffReceive = isStaff && order.status === 'returning'
              const showStaffShip = isStaff && ['paid', 'pending_shipment'].includes(order.status)
              const showPay = !isStaff && order.status === 'reserved'
              const showCancel = !isStaff && ['reserved', 'paid', 'pending_shipment'].includes(order.status)
              const showConfirm = !isStaff && order.status === 'shipped'
              const isTerminal = ['completed', 'returned', 'cancelled'].includes(order.status)

              return (
              <View
                key={order.id}
                data-testid={`lease-order-${order.id}`}
                style={{ backgroundColor: '#fff', borderRadius: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', padding: 16, marginBottom: 12, boxSizing: 'border-box', maxWidth: '100%' }}
                onClick={() => nav(`/pages-weapp/order-detail/index?id=${order.id}`)}
              >
                <View style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 8 }}>
                  <Text style={{ fontSize: 14, fontWeight: '900', color: '#000', flex: '1 1 0%', minWidth: 0, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                    订单 #{order.id?.slice(0, 8)}
                  </Text>
                  <Text style={{ fontSize: 12, padding: '2px 8px', borderRadius: 999, fontWeight: '700', flexShrink: 0, marginLeft: 8, textAlign: 'center', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', lineHeight: 1.4, ...(STATUS_COLORS[order.status] || { backgroundColor: '#f3f4f6', color: '#4b5563' }) }}>
                    {STATUS_LABELS[order.status] || order.status}
                  </Text>
                </View>
                <View style={{ display: 'flex', flexDirection: 'row', overflow: 'hidden' }}>
                  <View style={{ flex: '1 1 0%', flexShrink: 1, minWidth: 0, overflow: 'hidden' }}>
                <View style={{ fontSize: 14 }}>
                  {order.instrument_name && (
                    <View style={{ marginBottom: 4 }}><Text style={{ color: '#a1a1aa', fontWeight: '500' }}>
                      乐器: <Text style={{ color: '#000', fontWeight: '500' }}>{order.instrument_name}</Text>
                      {order.instrument_category && <Text style={{ color: '#d4d4d8', marginLeft: 4 }}>({order.instrument_category})</Text>}
                    </Text></View>
                  )}
                  {order.created_at && (
                    <View style={{ marginBottom: 4 }}><Text style={{ color: '#a1a1aa', fontWeight: '500' }}>
                      下单日: <Text style={{ color: '#000', fontWeight: '500' }}>{formatBeijingDate(order.created_at)}</Text>
                    </Text></View>
                  )}
                  <View style={{ display: 'flex', alignItems: 'center' }}>
                    <Text style={{ color: '#a1a1aa', fontWeight: '500', marginRight: 8 }}>总金额:</Text>
                    <Text style={{ color: '#000', fontWeight: '900' }}>¥{formatCents(((getActualRent(order) || 0) + (order.deposit || 0) + (order.shipping_fee || 0)))}</Text>
                  </View>
                  {/* #1918: 总额含运费时标注口径，避免与"租金+押金"记忆不符 */}
                  {order.shipping_fee > 0 && (
                    <Text style={{ color: '#a1a1aa', fontSize: 12 }}>含运费 ¥{formatCents(order.shipping_fee)}</Text>
                  )}
                </View>
                  </View>
                  {order.cover_image && <Image src={fixImg(order.cover_image)} style={{ width: 80, height: 80, borderRadius: 8, marginLeft: 12 }} mode="aspectFill" />}
                </View>
                <View style={{ marginTop: 12, display: 'flex', flexDirection: 'row', gap: 8, overflow: 'hidden' }}>
                  {!isTerminal && (
                    <>
                      {showPay && (
                        <Button
                          onClick={(e) => { e.stopPropagation(); Taro.redirectTo({ url: `/pages-weapp/payment/index?type=rent&id=${order.id}` }) }}
                          style={{ flex: '1 1 0%', minWidth: 0, height: 40, margin: 0, padding: 0, lineHeight: '40px', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#000', color: '#fff', borderRadius: 12, fontWeight: '900', fontSize: 14 }}
                        >
                          支付
                        </Button>
                      )}
                      {showConfirm && (
                        <Button
                          onClick={(e) => { e.stopPropagation(); nav(`/pages-weapp/order-detail/index?id=${order.id}`) }}
                          style={{ flex: '1 1 0%', minWidth: 0, height: 40, margin: 0, padding: 0, lineHeight: '40px', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#16a34a', color: '#fff', borderRadius: 12, fontWeight: '900', fontSize: 14 }}
                        >
                          确认收货
                        </Button>
                      )}
                      {showReturn && (
                        <Button
                          onClick={(e) => {
                            e.stopPropagation()
                            nav(`/pages-weapp/return-confirm/index?order_id=${order.id}&instrument=${order.instrument_id}`)
                          }}
                          style={{ flex: '1 1 0%', minWidth: 0, height: 40, margin: 0, padding: 0, lineHeight: '40px', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#f97316', color: '#fff', borderRadius: 12, fontWeight: '900', fontSize: 14 }}
                        >
                          归还
                        </Button>
                      )}
                      {showStaffReceive && (
                        <Button
                          onClick={(e) => { e.stopPropagation(); nav(`/pages-weapp/receiving-interface/index?order_id=${order.id}`) }}
                          style={{ flex: '1 1 0%', minWidth: 0, height: 40, margin: 0, padding: 0, lineHeight: '40px', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#be123c', color: '#fff', borderRadius: 12, fontWeight: '900', fontSize: 14 }}
                        >
                          接收
                        </Button>
                      )}
                      {showStaffShip && (
                        <Button
                          onClick={(e) => { e.stopPropagation(); nav(`/pages-weapp/shipping-interface/index?order_id=${order.id}`) }}
                          style={{ flex: '1 1 0%', minWidth: 0, height: 40, margin: 0, padding: 0, lineHeight: '40px', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#000', color: '#fff', borderRadius: 12, fontWeight: '900', fontSize: 14 }}
                        >
                          发货
                        </Button>
                      )}
                      {showCancel && (
                        <Button
                          onClick={(e) => { e.stopPropagation(); handleCancelFromList(order.id, order.status) }}
                          style={{ flex: '1 1 0%', minWidth: 0, height: 40, margin: 0, padding: 0, lineHeight: '40px', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#ef4444', color: '#fff', borderRadius: 12, fontWeight: '900', fontSize: 14 }}
                        >
                          取消订单
                        </Button>
                      )}
                      {!showPay && !showConfirm && !showReturn && !showCancel && !showStaffReceive && !showStaffShip && (
                        <View style={{ width: '100%', height: 40, margin: 0, padding: 0, lineHeight: '40px', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#f4f4f5', borderRadius: 12, textAlign: 'center' }}>
                          <Text style={{ color: '#a1a1aa', fontWeight: '900', fontSize: 14, textAlign: 'center' }}>等待处理</Text>
                        </View>
                      )}
                    </>
                  )}
                </View>
              </View>
              )
            })}
          </View>
          {loadingMore && (
            <View style={{ textAlign: 'center', paddingTop: 16, paddingBottom: 16 }}>
              <Text style={{ color: '#a1a1aa', fontSize: 14, textAlign: 'center' }}>加载更多...</Text>
            </View>
          )}
          </>
        )}
        </View>
      </ScrollView>
    </View>
  )
}
