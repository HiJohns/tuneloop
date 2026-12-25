import { useState, useEffect, useCallback, useRef } from 'react'
import { useNavigate } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text, Image, Button, ScrollView, Input, Textarea } from '@tarojs/components'
import { apiFetch } from '../services/api'
import { dialog, env, getInputValue, scanQRCode } from '../platform'
import { formatBeijingDate } from '../utils/format'
import { calculateDays } from '../utils/daycalc'
import { Package, Search, Scan } from 'lucide-react'
import BottomNav from '../components/BottomNav'
import BottomNavWeapp from '../components-weapp/BottomNav'
import { t } from '../i18n'


const MAIN_TABS = [
  { key: 'active', label: '进行中' },
  { key: 'completed', label: '已完成' },
]

const PAGE_SIZE = 20

const TAB_STATUSES = {
  active: [
    'reserved', 'paid', 'pending_shipment', 'in_transit', 'shipped', 'in_lease',
    'expired', 'returning', 'pending_damage_response', 'damage_appealing', 'deposit_refunding',
  ],
  completed: ['returned', 'completed', 'cancelled', 'transferred'],
}

const SUB_FILTERS = {
  active: [
    { key: '', label: '全部' },
    { key: 'reserved', label: '未支付' },
    { key: 'paid', label: '待发货', statuses: ['paid', 'pending_shipment'] },
    { key: 'shipped', label: '已发货' },
    { key: 'in_transit', label: '运输中' },
    { key: 'in_lease', label: '租赁中' },
    { key: 'expired', label: '已超期' },
    { key: 'returning', label: '归还中' },
  ],
  completed: [
    { key: '', label: '全部' },
    { key: 'completed', label: '已完成' },
    { key: 'cancelled', label: '已取消' },
    { key: 'transferred', label: '已过户' },
  ],
}
const allStatusKeys = ['reserved', 'paid', 'pending_shipment', 'in_transit', 'shipped', 'in_lease', 'expired', 'returning', 'returned', 'completed', 'cancelled', 'transferred']

const STATUS_LABELS = {
  reserved: t('未支付'), paid: t('待发货'), pending_shipment: t('待发货'),
  in_transit: t('运输中'), shipped: t('已发货'), in_lease: t('租赁中'),
  returning: t('归还中'), returned: t('已归还'), completed: t('已完成'),
  cancelled: t('已取消'), expired: t('超期'), transferred: t('已过户'),
  damage_appealing: t('定损申诉'), pending_damage_response: t('待回应定损'),
  deposit_refunding: t('结算处理中'),
}

const STATUS_COLORS = {
  paid: 'bg-orange-100 text-orange-700', pending_shipment: 'bg-orange-100 text-orange-700',
  in_transit: 'bg-cyan-100 text-cyan-700', shipped: 'bg-green-100 text-green-700',
  in_lease: 'bg-indigo-100 text-indigo-700', returning: 'bg-yellow-100 text-yellow-700',
  reserved: 'bg-blue-100 text-blue-700', returned: 'bg-gray-100 text-gray-600',
  completed: 'bg-gray-100 text-gray-600', cancelled: 'bg-red-100 text-red-700',
  expired: 'bg-red-100 text-red-700', transferred: 'bg-purple-100 text-purple-700',
  damage_appealing: 'bg-orange-100 text-orange-700', pending_damage_response: 'bg-red-100 text-red-700',
  deposit_refunding: 'bg-amber-100 text-amber-700',
}

const statusesForFilter = (mainTab, subFilter) => {
  const filters = SUB_FILTERS[mainTab] || []
  const matched = filters.find(f => f.key === subFilter)
  if (matched?.statuses) return matched.statuses
  if (matched?.key) return [matched.key]
  return TAB_STATUSES[mainTab] || []
}

const normalizeOrderPrefix = (value) => String(value ?? '').trim().replace(/^#/, '').trim()

const buildOrdersUrl = (baseUrl, mainTab, subFilter, pageNum, keyword = '') => {
  const statuses = statusesForFilter(mainTab, subFilter)
  const base = `${baseUrl}/warehouse/orders?page=${pageNum}&pageSize=${PAGE_SIZE}&status=${encodeURIComponent(statuses.join(','))}`
  const prefix = normalizeOrderPrefix(keyword)
  return prefix ? `${base}&order_prefix=${encodeURIComponent(prefix)}` : base
}

const mergeUniqueOrders = (prev, incoming) => {
  const seen = new Set(prev.map(o => String(o.id)))
  const merged = [...prev]
  for (const order of incoming) {
    const key = String(order.id)
    if (seen.has(key)) continue
    seen.add(key)
    merged.push(order)
  }
  return merged
}

export default function StaffOrders() {
  const navigate = useNavigate()
  const [mainTab, setMainTab] = useState('active')
  const [subFilter, setSubFilter] = useState('')
  const [orders, setOrders] = useState([])
  const [loading, setLoading] = useState(true)
  const [loadingMore, setLoadingMore] = useState(false)
  const [, setHasMore] = useState(true)
  const [searchInput, setSearchInput] = useState('')
  const [activeKeyword, setActiveKeyword] = useState('')
  const baseUrl = env.apiBaseUrl

  const reqSeqRef = useRef(0)
  const pageRef = useRef(1)
  const loadingRef = useRef(false)
  const loadingMoreRef = useRef(false)
  const hasMoreRef = useRef(true)

  useEffect(() => {
    const seq = ++reqSeqRef.current
    pageRef.current = 1
    loadingRef.current = true
    loadingMoreRef.current = false
    hasMoreRef.current = true
    setOrders([])
    setLoading(true)
    setLoadingMore(false)
    setHasMore(true)

    const fetchFirstPage = async () => {
      try {
        const resp = await apiFetch(buildOrdersUrl(baseUrl, mainTab, subFilter, 1, activeKeyword))
        const result = await resp.json()
        if (reqSeqRef.current !== seq) return
        let list = []
        if (result.code === 20000) {
          list = result.data?.list || []
        } else if (Array.isArray(result)) {
          list = result
        }
        const total = Number(result.data?.total) || 0
        setOrders(mergeUniqueOrders([], list))
        hasMoreRef.current = total > PAGE_SIZE
        setHasMore(total > PAGE_SIZE)
      } catch (err) {
        if (reqSeqRef.current !== seq) return
        console.error('Failed to fetch orders:', err)
        hasMoreRef.current = false
        setHasMore(false)
      } finally {
        if (reqSeqRef.current === seq) {
          loadingRef.current = false
          setLoading(false)
        }
      }
    }
    fetchFirstPage()
  }, [mainTab, subFilter, activeKeyword, baseUrl])

  const loadMore = useCallback(async () => {
    if (loadingRef.current || loadingMoreRef.current || !hasMoreRef.current) return
    const seq = reqSeqRef.current
    const nextPage = pageRef.current + 1
    loadingMoreRef.current = true
    setLoadingMore(true)
    try {
      const resp = await apiFetch(buildOrdersUrl(baseUrl, mainTab, subFilter, nextPage, activeKeyword))
      const result = await resp.json()
      if (reqSeqRef.current !== seq) return
      if (result.code !== 20000) return
      const list = result.data?.list || []
      const total = Number(result.data?.total) || 0
      pageRef.current = nextPage
      setOrders(prev => mergeUniqueOrders(prev, list))
      hasMoreRef.current = nextPage * PAGE_SIZE < total
      setHasMore(nextPage * PAGE_SIZE < total)
    } catch (err) {
      if (reqSeqRef.current !== seq) return
      console.error('Failed to load more orders:', err)
    } finally {
      if (reqSeqRef.current === seq) {
        loadingMoreRef.current = false
        setLoadingMore(false)
      }
    }
  }, [baseUrl, mainTab, subFilter, activeKeyword])

  const handleSearch = (rawValue) => {
    const next = normalizeOrderPrefix(rawValue ?? searchInput)
    if (!next) {
      if (activeKeyword) setActiveKeyword('')
      return
    }
    setActiveKeyword(next)
  }

  const handleQRScan = async () => {
    try {
      const result = await scanQRCode()
      if (env.isMiniProgram) {
        Taro.navigateTo({ url: `/pages-weapp/order-detail/index?id=${result}` })
      } else {
        navigate(`/staff/orders/${result}`)
      }
    } catch {
      dialog.alert('扫码失败，请手动输入订单号')
    }
  }

  return (
    <View style={{ backgroundColor: "#FDFBF7" }} className="flex flex-col h-screen">
      <View style={{ backgroundImage: 'linear-gradient(to bottom, #FDF4E7, #FFFFFF)' }} className="px-4 pt-4 pb-3">
        <Text className="text-lg font-black text-black">订单管理</Text>
      </View>

      <ScrollView scrollY className="flex-1 min-h-0 overflow-y-auto"
        onScrollToLower={loadMore}
        lowerThreshold={50}
        enableBackToTop
      >
      {/* #2179: 水平内边距移入 ScrollView 内部普通 View（weapp ScrollView 的 padding 不约束子元素宽度，AGENTS §#1514） */}
      <View style={{ paddingLeft: 16, paddingRight: 16, paddingBottom: 96, boxSizing: 'border-box' }}>
      <View className="bg-white mt-3 rounded-2xl shadow-sm p-4">
        <View className="flex gap-2 mb-3">
          {MAIN_TABS.map(tab => (
            <View
              key={tab.key}
              onClick={() => { setMainTab(tab.key); setSubFilter('') }}
              className={`flex-1 py-2 rounded-lg text-sm font-black text-center ${
                mainTab === tab.key ? 'bg-black text-white' : 'bg-zinc-100 text-zinc-500'
              }`}
            >
              {tab.label}
            </View>
          ))}
        </View>
        <ScrollView scrollX>
          <View className="flex gap-2 whitespace-nowrap">
            {SUB_FILTERS[mainTab].map(f => (
              <View
                key={f.key}
                onClick={() => { setSubFilter(f.key) }}
                className={`px-3 py-1.5 rounded-full text-xs font-bold whitespace-nowrap ${
                  subFilter === f.key ? 'bg-black text-white' : 'bg-zinc-100 text-zinc-600'
                }`}
              >
                {f.label}
              </View>
            ))}
          </View>
        </ScrollView>
      </View>

      {/* Search Bar */}
      <View className="bg-white mt-3 rounded-2xl shadow-sm p-4">
        <View
          data-testid="staff-orders-search-row"
          style={{ display: 'flex', alignItems: 'center', width: '100%', boxSizing: 'border-box' }}
        >
          <View
            data-testid="staff-orders-search-input-wrap"
            style={{ flexGrow: 1, flexShrink: 1, flexBasis: '0%', minWidth: 0, position: 'relative', boxSizing: 'border-box' }}
          >
            <Search size={16} className="text-zinc-400" style={{ position: 'absolute', left: 12, top: 12 }} />
            <Input
              data-testid="staff-orders-search-input"
              value={searchInput}
              onInput={e => {
                const value = getInputValue(e)
                setSearchInput(value)
                if (!normalizeOrderPrefix(value) && activeKeyword) setActiveKeyword('')
              }}
              placeholder="输入订单号搜索"
              style={{ width: '100%', height: '40px', boxSizing: 'border-box', paddingLeft: '36px', paddingRight: '12px', fontSize: '14px', backgroundColor: '#FAFAFA', borderRadius: '8px' }}
              {...(env.isMiniProgram
                ? { confirmType: 'search', onConfirm: e => handleSearch(getInputValue(e)) }
                : { onKeyDown: e => e.key === 'Enter' && handleSearch() })}
            />
          </View>
          <View
            data-testid="staff-orders-search-submit"
            onClick={() => handleSearch()}
            style={{ marginLeft: '8px', height: '40px', paddingLeft: '14px', paddingRight: '14px', backgroundColor: '#000000', borderRadius: '8px', flexShrink: 0, display: 'flex', alignItems: 'center', justifyContent: 'center', boxSizing: 'border-box' }}
          >
            <Text className="text-xs font-bold text-white">搜索</Text>
          </View>
          {env.isWechatBrowser && (
            <View onClick={handleQRScan} className="px-3 py-2 bg-zinc-50 rounded-lg flex items-center gap-1">
              <Scan size={18} />
              <Text className="text-xs font-bold text-zinc-600">扫码</Text>
            </View>
          )}
        </View>
      </View>

      {/* Order List */}
      <View className="mt-3" style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
        {loading ? (
          <View className="text-center text-zinc-400 py-8 font-medium">加载中...</View>
        ) : orders.length === 0 ? (
          <View className="text-center text-zinc-400 py-12">
            <Package size={48} className="mx-auto mb-3 opacity-50" />
            <Text className="font-medium">暂无订单</Text>
          </View>
        ) : (
          <>
            {(mainTab === 'active' ? [...orders].sort((a, b) => new Date(b.created_at) - new Date(a.created_at)) : [...orders].sort((a, b) => new Date(b.returned_at || b.end_date || 0) - new Date(a.returned_at || a.end_date || 0))).map(order => {
              const isTerminal = ['completed', 'returned', 'cancelled', 'transferred'].includes(order.status)
              return (
              <View
                key={order.id}
                className="bg-white rounded-2xl shadow-sm p-4"
                onClick={() => env.isMiniProgram ? Taro.navigateTo({ url: `/pages-weapp/order-detail/index?id=${order.id}` }) : navigate(`/staff/orders/${order.id}`)}
              >
                <View className="flex items-center justify-between mb-2">
                  <Text className="text-sm font-black text-black flex-1 min-w-0 truncate">#{order.id?.slice(0, 8)}</Text>
                  <Text className={`text-xs px-2 py-1 rounded-full font-bold flex-shrink-0 ml-2 ${STATUS_COLORS[order.status] || 'bg-zinc-100 text-zinc-500'}`}>
                    {STATUS_LABELS[order.status] || order.status}
                  </Text>
                </View>
                <View className="flex flex-row">
                  <View className="flex-1">
                    {isTerminal ? (
                      order.status === 'cancelled' ? (
                      <View className="text-sm" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                        <View><Text className="text-zinc-400 font-medium">乐器: {order.instrument_category || '-'}</Text></View>
                        <View><Text className="text-zinc-400 font-medium">创建日: {order.start_date ? formatBeijingDate(order.start_date) : formatBeijingDate(order.created_at)}</Text></View>
                        <View><Text className="text-zinc-400 font-medium">状态: <Text className="text-red-500 font-medium">已取消</Text></Text></View>
                      </View>
                    ) : order.returned_at ? (
                      <View className="text-sm" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                        <View><Text className="text-zinc-400 font-medium">实际租期: {formatBeijingDate(order.start_date)} ~ {formatBeijingDate(order.returned_at)}</Text></View>
                        <View><Text className="text-zinc-400 font-medium">实际天数: {(() => { const d = calculateDays(new Date((order.start_date || '').slice(0,10)), new Date((order.returned_at || '').slice(0,10))); return d || '-'; })()} 天</Text></View>
                        <View><Text className="text-zinc-400 font-medium">乐器: {order.instrument_category || '-'}</Text></View>
                      </View>
                    ) : (
                      <View className="text-sm" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                        <View><Text className="text-zinc-400 font-medium">租赁日期: {formatBeijingDate(order.start_date)} ~ {formatBeijingDate(order.end_date)}</Text></View>
                        <View><Text className="text-zinc-400 font-medium">乐器: {order.instrument_category || '-'}</Text></View>
                      </View>
                    )) : (
                      <View className="text-sm" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                        <View><Text className="text-zinc-400 font-medium">下单日: {formatBeijingDate(order.created_at)}</Text></View>
                        <View><Text className="text-zinc-400 font-medium">乐器: {order.instrument_category || '-'}</Text></View>
                        <View><Text className="text-zinc-400 font-medium">预计天数: {order.lease_term || (order.start_date && order.end_date ? calculateDays(new Date(order.start_date.slice(0,10)), new Date(order.end_date.slice(0,10))) : '-')} 天</Text></View>
                        <View><Text className="text-zinc-400 font-medium">预期归还日: {formatBeijingDate(order.end_date)}</Text></View>
                      </View>
                    )}
                  </View>
                  {order.cover_image && <Image src={order.cover_image} className="w-20 h-20 rounded-lg ml-3 self-start" mode="aspectFill" />}
                </View>
              </View>
              )
            })}
            {loadingMore && <View className="text-center py-4 text-zinc-400 font-medium">加载中...</View>}
          </>
        )}
      </View>
      </View>
      </ScrollView>

      {env.isMiniProgram ? (
        <BottomNavWeapp active="profile" />
      ) : (
        <BottomNav active="profile" navigate={navigate} />
      )}
    </View>
  )
}
