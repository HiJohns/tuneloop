import { useState, useEffect, useRef } from 'react'
import { formatCents } from '../utils/money'
import { useNavigate, useSearchParams } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text, ScrollView, Button, Input } from '@tarojs/components'
import { apiFetch, getToken, resolveErrorMessage } from '../services/api'
import { dialog, env, getInputValue, toWeappRoute } from '../platform'
import { isStaffRole } from '../utils/role'
import BottomNav from '../components/BottomNav'
import TechRepairSections from '../components/TechRepairSections'
import SegmentedTabs from '../components/SegmentedTabs' // #2150 统一分段控制器
import BottomNavWeapp from '../components-weapp/BottomNav'
import { formatBeijingDate, repairStatusLabel } from '../utils/format'
import { t } from '../i18n'
import { adjustPendingDiff } from '../utils/repairService'
import H5PageHeader from '../components/H5PageHeader'


const statusLabels = {
  pending_assessment: '待评估', transit_processing: '中转处理中',
  pending_ship: '待发送', shipping: '发送中', transit_in: '转入中',
  pending_payment: '待付款', repairing: '维修中',
  return_pending: '待发回', transit_out: '转出中', returned: '已发回',
  closed: '已关闭', appealing: '申诉中',
}

// #3656 Rev3：后端 repair_access 规范化（fail-closed）。
const REPAIR_TABS = ['service', 'warranty']
const WORK_SCOPE_ENUM = ['all', 'mine', 'unassigned']
const SERVICE_SCOPE_ENUM = ['all', 'mine']

function validScopeSubset(value, allowed) {
  if (!Array.isArray(value)) return null
  const out = []
  for (const raw of value) {
    if (typeof raw !== 'string') return null
    const v = raw.trim()
    if (!allowed.includes(v) || out.includes(v)) return null
    out.push(v)
  }
  return out
}

function normalizeRepairAccess(raw) {
  const empty = {
    context: 'none', roles: [], tabs: [], defaultTab: '',
    workScopes: [], defaultWorkScope: '',
    serviceScopes: [], defaultServiceScope: '', canClaim: false,
  }
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return empty
  const tabs = validScopeSubset(raw.tabs, REPAIR_TABS)
  const workScopes = validScopeSubset(raw.work_scopes, WORK_SCOPE_ENUM)
  const serviceScopes = validScopeSubset(raw.service_scopes, SERVICE_SCOPE_ENUM)
  if (!tabs || !workScopes || !serviceScopes) return empty
  if (tabs.length === 0) return empty
  const defaultTab = typeof raw.default_tab === 'string' ? raw.default_tab.trim() : ''
  const defaultWorkScope = typeof raw.default_work_scope === 'string' ? raw.default_work_scope.trim() : ''
  const defaultServiceScope = typeof raw.default_service_scope === 'string' ? raw.default_service_scope.trim() : ''
  if (!defaultTab || !tabs.includes(defaultTab)) return empty
  if (tabs.includes('warranty')) {
    if (workScopes.length === 0 || !workScopes.includes(defaultWorkScope)) return empty
  } else if (workScopes.length !== 0) return empty
  if (tabs.includes('service')) {
    if (serviceScopes.length === 0 || !serviceScopes.includes(defaultServiceScope)) return empty
  } else if (serviceScopes.length !== 0) return empty
  return {
    context: typeof raw.context === 'string' && raw.context ? raw.context : 'none',
    roles: Array.isArray(raw.roles) ? raw.roles.filter((r) => typeof r === 'string') : [],
    tabs,
    defaultTab,
    workScopes,
    defaultWorkScope,
    serviceScopes,
    defaultServiceScope,
    canClaim: raw.can_claim === true,
  }
}

// #3656 Rev3：纯维修师（商户上下文、无商户员工 all 能力）从 repair_access 派生。
function isPureTechAccess(access) {
  return access.context === 'merchant'
    && access.workScopes.includes('mine') && !access.workScopes.includes('all')
    && access.serviceScopes.includes('mine') && !access.serviceScopes.includes('all')
}

export default function MyRepairs() {
  const navigate = useNavigate()
  const [searchParams] = useSearchParams()
  // #2050 维修区角色互斥：员工=内部维修工单，顾客=维修服务（含 oid/tid 非空的顾客仍是顾客）
  const token = getToken()
  const isStaff = isStaffRole(token)
  const isCustomer = !isStaff
  // Cross-end navigation (issue-1673): weapp has no react-router short paths;
  // central toWeappRoute maps H5 paths → /pages-weapp/... page urls.
  const nav = (to) => {
    if (!env.isMiniProgram) return navigate(to)
    if (to === -1) return Taro.navigateBack()
    const route = toWeappRoute(to)
    if (!route) { dialog.alert('该功能请在 H5 端使用'); return }
    if (route.type === 'switchTab') return Taro.switchTab({ url: route.url })
    return Taro.navigateTo({ url: route.url })
  }
  const [snInput, setSnInput] = useState('')
  const [myRepairs, setMyRepairs] = useState([])
  const [pendingRepairs, setPendingRepairs] = useState([])
  const [acceptanceRepairs, setAcceptanceRepairs] = useState([])
  const [repairRequests, setRepairRequests] = useState([])
  const [loading, setLoading] = useState(true)
  const [repairAccess, setRepairAccess] = useState(() => normalizeRepairAccess(null))
  const [workLoading, setWorkLoading] = useState(true)
  const [workError, setWorkError] = useState('')
  const [staffServices, setStaffServices] = useState([])
  const [staffServicesLoaded, setStaffServicesLoaded] = useState(false)
  const [staffServicesLoading, setStaffServicesLoading] = useState(false)
  const [serviceError, setServiceError] = useState('')
  const [shippingBack, setShippingBack] = useState(false)
  const [showSiteRepairs, setShowSiteRepairs] = useState(true)
  const [showPending, setShowPending] = useState(true)
  // #1957 入口区分：维修工单（v3）/ 维修服务（RS-10）；#2050 顾客锁定「维修服务」
  // #3656 Rev3：员工/技师只有在 repair_access 归一化后才应用显式 ?tab（白名单校验）。
  const [svcTab, setSvcTab] = useState(isStaff ? 'legacy' : 'service')
  // #3613: 用户显式点选 tab 后不再自动切换（纯技师默认 service 仅作用于未指定 tab 的首屏）。
  const userPickedTabRef = useRef(false)
  const [myServices, setMyServices] = useState([])
  const [servicesLoaded, setServicesLoaded] = useState(false)
  const [svcPage, setSvcPage] = useState(1)
  const [svcHasMore, setSvcHasMore] = useState(true)
  const [svcLoadingMore, setSvcLoadingMore] = useState(false)
  // 排序：创建时间(created_at)/最后更新时间(updated_at) × 逆序/正序；默认创建时间逆序
  const [sortField, setSortField] = useState('created_at')
  const [sortDir, setSortDir] = useState('desc')
  const baseUrl = env.apiBaseUrl

  // #3656 Rev3：工单列表加载（按 repair_access.work_scopes 调服务端范围；错误显式化）。
  const loadWorkOrders = async (accessArg) => {
    const access = accessArg && Array.isArray(accessArg.workScopes) ? accessArg : repairAccess
    setWorkLoading(true)
    setWorkError('')
    try {
      const scopes = access.workScopes || []
      let list = []
      if (scopes.includes('all')) {
        const res = await apiFetch(`${baseUrl}/repair-requests?scope=all`)
        const result = await res.json()
        if (result.code !== 20000) {
          setRepairRequests([])
          setWorkError(resolveErrorMessage(result, '加载维修工单失败'))
          return
        }
        list = result.data?.list || []
      } else if (scopes.includes('mine') || scopes.includes('unassigned')) {
        const promises = []
        if (scopes.includes('mine')) {
          promises.push(apiFetch(`${baseUrl}/repair-requests?scope=mine`).then((r) => r.json()))
        }
        if (scopes.includes('unassigned')) {
          promises.push(apiFetch(`${baseUrl}/repair-requests?scope=unassigned`).then((r) => r.json()))
        }
        const results = await Promise.all(promises)
        const failed = results.find((r) => r.code !== 20000)
        if (failed) {
          setRepairRequests([])
          setWorkError(resolveErrorMessage(failed, '加载维修工单失败'))
          return
        }
        const seen = new Set()
        for (const r of results) {
          for (const item of (r.data?.list || [])) {
            if (!item || !item.id || seen.has(item.id)) continue
            seen.add(item.id)
            list.push(item)
          }
        }
      }
      setRepairRequests(list)
    } catch (e) {
      setRepairRequests([])
      setWorkError('加载维修工单失败')
    } finally {
      setWorkLoading(false)
    }
  }

  // #3656 Rev3：商户服务单列表（仅 service_scopes 含 all 的角色；GET /api/admin/repair-services?scope=all）。
  const fetchStaffServices = async () => {
    setStaffServicesLoading(true)
    setServiceError('')
    try {
      const res = await apiFetch(`${baseUrl}/admin/repair-services?scope=all&page=1&page_size=25`)
      const result = await res.json()
      if (result.code === 20000) {
        setStaffServices(result.data?.list || [])
      } else {
        setStaffServices([])
        setServiceError(resolveErrorMessage(result, '加载维修服务单失败'))
      }
    } catch (e) {
      setStaffServices([])
      setServiceError('加载维修服务单失败')
    } finally {
      setStaffServicesLoaded(true)
      setStaffServicesLoading(false)
    }
  }

  const fetchRepairs = async () => {
    setLoading(true)
    try {
      const roleRes = await apiFetch(`${baseUrl}/site-members/me`)
      const role = await roleRes.json()
      const access = normalizeRepairAccess(role.code === 20000 ? role.data?.repair_access : null)
      setRepairAccess(access)
      const allowedTabKeys = access.tabs.map((tabKey) => (tabKey === 'service' ? 'service' : 'legacy'))
      if (!userPickedTabRef.current) {
        const explicitTab = (searchParams.get('tab') || '').trim()
        let desired = ''
        if (explicitTab === 'service' && allowedTabKeys.includes('service')) desired = 'service'
        else if ((explicitTab === 'legacy' || explicitTab === 'warranty') && allowedTabKeys.includes('legacy')) desired = 'legacy'
        if (!desired && access.defaultTab) desired = access.defaultTab === 'service' ? 'service' : 'legacy'
        if (!desired && allowedTabKeys.length > 0) desired = allowedTabKeys[0]
        if (desired && allowedTabKeys.includes(desired)) setSvcTab(desired)
        else if (allowedTabKeys.length > 0) setSvcTab(allowedTabKeys[0])
      }

      const accessIsSite = access.context === 'site'
      const accessIsPureTech = isPureTechAccess(access)
      // Staff/tech: fetch my repairs + pending (既有面板，失败保持空态；按 repair_access 门控)
      const [myList, pendingList, acceptanceList] = await Promise.all([
        accessIsPureTech
          ? apiFetch(`${baseUrl}/repair/mine`).then(r => r.json()).then(r => (r.code === 20000 ? (r.data?.list || []) : [])).catch(e => { /* 既有面板：失败保持空列表 */ return [] })
          : Promise.resolve([]),
        (accessIsPureTech || accessIsSite)
          ? apiFetch(`${baseUrl}/repair/pending`).then(r => r.json()).then(r => (r.code === 20000 ? (r.data?.list || []) : [])).catch(e => { /* 既有面板：失败保持空列表 */ return [] })
          : Promise.resolve([]),
        accessIsSite
          ? apiFetch(`${baseUrl}/repair/acceptance`).then(r => r.json()).then(r => (r.code === 20000 ? (r.data?.list || []) : [])).catch(e => { /* 既有面板：失败保持空列表 */ return [] })
          : Promise.resolve([]),
      ])
      setMyRepairs(myList)
      setPendingRepairs(pendingList)
      setAcceptanceRepairs(acceptanceList)

      // #3656 Rev3：无线程能力/无工单 Tab 时不请求内部列表（fail-closed）。
      if (access.tabs.includes('warranty') && access.workScopes.length > 0) {
        await loadWorkOrders(access)
      }
      if (access.tabs.includes('service') && access.serviceScopes.includes('all')) {
        await fetchStaffServices()
      }
    } catch (e) {
      setRepairAccess(normalizeRepairAccess(null))
    }
    setLoading(false)
  }

  // #1957：维修服务（type='service'）我的单（顾客视角，只读摘要；完整流程见阶段3a）
  const fetchMyServices = async (pageNum = 1, append = false) => {
    if (append) setSvcLoadingMore(true)
    try {
      const sortParam = sortDir === 'desc' ? `-${sortField}` : sortField
      const res = await apiFetch(`${baseUrl}/user/repair-services?sort=${sortParam}&page=${pageNum}&page_size=20`)
      const result = await res.json()
      if (result.code === 20000) {
        const list = result.data?.list || []
        setMyServices(prev => (append ? [...prev, ...list] : list))
        setSvcHasMore(pageNum * 20 < (result.data?.total || 0))
      }
    } catch {}
    setServicesLoaded(true)
    setSvcLoadingMore(false)
  }

  // #2050：顾客侧历史维修工单（v3 legacy，type != 'service'）——只读，跟进存量/在途单
  const fetchLegacyRepairs = async () => {
    try {
      const res = await apiFetch(`${baseUrl}/repair-requests`)
      const result = await res.json()
      if (result.code === 20000) {
        setRepairRequests((result.data?.list || []).filter(r => r.type !== 'service'))
      }
    } catch {}
  }

  // #2050：顾客=维修服务 + 只读历史维修工单；员工=内部维修工单（互不拉取对方数据）
  useEffect(() => {
    setSvcPage(1)
    setSvcHasMore(true)
    if (isCustomer) { fetchMyServices(1, false); fetchLegacyRepairs() }
    else fetchRepairs()
  }, [sortField, sortDir])

  useEffect(() => { if (svcPage > 1) fetchMyServices(svcPage, true) }, [svcPage])

  // #3656 Rev3：维修区块/接口门控只消费 repair_access（不再读取 /site-members/me.roles 旧并集）。
  const isSiteContext = repairAccess.context === 'site'
  const isMerchantContext = repairAccess.context === 'merchant'
  const isPureTech = isPureTechAccess(repairAccess)
  const headerTitle = isCustomer ? '我的维修服务' : isPureTech ? '维修工作台' : '维修工单管理'
  useEffect(() => {
    if (!env.isMiniProgram) return
    if (typeof Taro.setNavigationBarTitle === 'function') {
      Taro.setNavigationBarTitle({ title: headerTitle })
    }
  }, [headerTitle])
  const hasSiteBlock = isSiteContext
  const hasMerchantStaffBlock = isMerchantContext && repairAccess.workScopes.includes('all')
  const hasServiceAll = repairAccess.serviceScopes.includes('all')
  const hasServiceMine = repairAccess.serviceScopes.includes('mine')
  const hasAnyRepairAccess = repairAccess.tabs.length > 0
  const repairTabOptions = repairAccess.tabs.map((tabKey) => (
    tabKey === 'service'
      ? { key: 'service', label: '维修服务' }
      : { key: 'legacy', label: '维修工单' }
  ))
  const allowedTabKeys = repairTabOptions.map((option) => option.key)
  const defaultTabKey = repairAccess.defaultTab === 'service' ? 'service' : 'legacy'
  const fallbackTabKey = allowedTabKeys.includes(defaultTabKey) ? defaultTabKey : (allowedTabKeys[0] || 'legacy')
  const effectiveSvcTab = isStaff && !allowedTabKeys.includes(svcTab) ? fallbackTabKey : svcTab

  const handleSearch = () => {
    if (!snInput.trim()) return
    nav(`/repair?instrument_id=${snInput.trim()}`)
  }

  const handleShipBack = async (id) => {
    let company = ''
    let number = ''
    if (env.isMiniProgram) {
      company = (await dialog.showDialog({
        type: 'editable',
        title: t('发回物流'),
        message: t('输入物流公司'),
        placeholder: t('输入物流公司'),
      })) || ''
      if (!company) return
      number = (await dialog.showDialog({
        type: 'editable',
        title: t('发回物流'),
        message: t('输入物流单号'),
        placeholder: t('输入物流单号'),
      })) || ''
      if (!number) return''
    } else {
      company = prompt('输入物流公司')
      if (!company) return
      number = prompt('输入物流单号')
      if (!number) return
    }
    setShippingBack(true)
    try {
      const resp = await apiFetch(`${baseUrl}/repair-requests/${id}/return-shipping`, {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ return_company: company, return_tracking_number: number }),
      })
      const result = await resp.json()
      if (result.code === 20000) { await fetchRepairs() }
      else { dialog.alert(resolveErrorMessage(result)) }
    } catch {}
    setShippingBack(false)
  }

  const svcStatusLabels = {
    pending_quote: '待报价', pending_payment: '待付款', paid: '已支付·待寄出',
    shipping: '寄送中', pending_repair: '待维修', repairing: '维修中', adjust_pending: '加价待确认',
    done_repair: '待发回', closed: '已结算', cancelled: '已取消',
  }
  // RS-12：分状态分组 + 待办提示（金额/标志来自列表接口 reviewed/pending_shortfall_cents）
  const svcTodo = (s) => {
    if (s.status === 'pending_quote') return s.technician_id ? '等待维修师报价' : '待选择维修师'
    if (s.status === 'pending_payment') return '待接受报价并支付'
    if (s.status === 'adjust_pending') {
      const diff = adjustPendingDiff(s) || 0
      return `待决定：继续需补差价 ¥${formatCents(Math.max(0, diff))}`
    }
    if (s.status === 'closed') {
      if (s.pending_shortfall_cents > 0) return `待补缴 ¥${formatCents(s.pending_shortfall_cents)}`
      return s.reviewed ? '' : '待评价'
    }
    return ''
  }
  const svcGroups = [
    { key: 'todo', label: '待我处理', match: s => ['pending_quote', 'pending_payment', 'adjust_pending'].includes(s.status) },
    { key: 'doing', label: '进行中', match: s => ['paid', 'shipping', 'pending_repair', 'repairing', 'done_repair'].includes(s.status) },
    { key: 'done', label: '已完成', match: s => ['closed', 'cancelled'].includes(s.status) },
  ]

  const openServiceTab = () => {
    setSvcTab('service')
    // #2128：「我的维修服务」为顾客专属数据源——员工/技师不得拉取
    if (isCustomer && !servicesLoaded) fetchMyServices()
    // #3656 Rev3：仅 service_scopes 含 all 的商户员工/组合拉取本商户服务单列表
    if (!isCustomer && hasServiceAll && !staffServicesLoaded) fetchStaffServices()
  }

  const serviceSection = (
    <View style={{ display: 'flex', flexDirection: 'column' }}>
      {!isCustomer && hasServiceMine && (
        <View className="bg-white rounded-2xl shadow-sm p-4 mt-4">
          <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B', marginBottom: 8, display: 'block' }}>维修师工作台</Text>
          {/* #2084：工作台内容内联（省一跳）；独立页 /tech-repair-workbench 保留（RS-02 深链） */}
          <TechRepairSections initialGroup={(searchParams.get('group') || '').trim()} />
        </View>
      )}
      {/* #3656 Rev3：商户服务单列表（仅 service_scopes 含 all；GET /api/admin/repair-services?scope=all） */}
      {!isCustomer && hasServiceAll && (
        <View className="bg-white rounded-2xl shadow-sm p-4 mt-4" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
          <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B' }}>服务单（本商户）({staffServices.length})</Text>
          {staffServicesLoading ? (
            <Text style={{ fontSize: 12, color: '#A1A1AA' }}>加载中...</Text>
          ) : serviceError ? (
            <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <Text style={{ fontSize: 12, color: '#DC2626' }}>{serviceError}</Text>
              <Button onClick={fetchStaffServices}
                style={{ height: 40, margin: 0, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
                className="bg-black text-white rounded-lg text-xs font-bold">重试</Button>
            </View>
          ) : staffServices.length === 0 ? (
            <Text style={{ fontSize: 12, color: '#A1A1AA' }}>暂无维修服务单</Text>
          ) : (
            <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              {staffServices.map(s => (
                <View key={s.id} className="border border-zinc-100 rounded-xl p-3" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}
                  onClick={() => nav(`/repair-service-detail?order_id=${s.id}`)}>
                  <View className="flex justify-between items-center">
                    <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B' }}>编码 {s.repair_code || '-'}</Text>
                    <Text style={{ fontSize: 12, color: '#A1A1AA' }}>{svcStatusLabels[s.status || s.repair_status] || s.status || s.repair_status || '-'}</Text>
                  </View>
                  <Text style={{ fontSize: 12, color: '#52525B' }}>{s.description || '（无描述）'}</Text>
                  <Text style={{ fontSize: 11, color: '#A1A1AA' }}>顾客 {s.user_name || '-'}</Text>
                  <Text style={{ fontSize: 11, color: '#A1A1AA' }}>{s.created_at ? formatBeijingDate(s.created_at) : '-'}</Text>
                </View>
              ))}
            </View>
          )}
        </View>
      )}
      {/* #2128：「我的维修服务」= 顾客专属面板（员工/技师不显示，避免空列表误导） */}
      {isCustomer && (
      <View className="bg-white rounded-2xl shadow-sm p-4 mt-4" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
        <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B' }}>我的维修服务 ({myServices.length})</Text>
        {/* 排序：创建时间/最后更新时间 × 逆序/正序（默认创建时间逆序） */}
        <View style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
          <SegmentedTabs
            options={[{ key: 'created_at', label: '创建时间' }, { key: 'updated_at', label: '最后更新' }]}
            value={sortField}
            onChange={(k) => setSortField(k)}
            style={{ flex: 1 }}
          />
          <View onClick={() => setSortDir(d => (d === 'desc' ? 'asc' : 'desc'))}
            style={{ paddingTop: 6, paddingBottom: 6, paddingLeft: 10, paddingRight: 10, borderRadius: 8, backgroundColor: '#F4F4F5' }}>
            <Text style={{ fontSize: 12, color: '#52525B' }}>{sortDir === 'desc' ? '↓ 逆序' : '↑ 正序'}</Text>
          </View>
        </View>
        {!servicesLoaded ? (
          <Text style={{ fontSize: 12, color: '#A1A1AA' }}>加载中...</Text>
        ) : myServices.length === 0 ? (
          <Text style={{ fontSize: 12, color: '#A1A1AA' }}>暂无维修服务记录</Text>
        ) : (
          svcGroups.map(g => {
            const items = myServices.filter(g.match)
            if (items.length === 0) return null
            return (
              <View key={g.key} style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                <Text style={{ fontSize: 12, fontWeight: 'bold', color: '#71717A' }}>{g.label}（{items.length}）</Text>
                {items.map(s => {
                  const todo = svcTodo(s)
                  return (
                    <View key={s.id} className="border border-zinc-100 rounded-xl p-3" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}
                      onClick={() => nav(`/repair-service-detail?order_id=${s.id}`)}>
                      <View className="flex justify-between items-center">
                        <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B' }}>
                          编码 {s.repair_code || '-'}
                        </Text>
                        <Text style={{ fontSize: 12, color: '#A1A1AA' }}>{svcStatusLabels[s.status] || s.status}</Text>
                      </View>
                      <Text style={{ fontSize: 12, color: '#52525B' }}>{s.description || '（无描述）'}</Text>
                      {todo ? (
                        <Text style={{ fontSize: 11, fontWeight: 'bold', color: '#D97706' }}>{todo}</Text>
                      ) : null}
                      <Text style={{ fontSize: 11, color: '#A1A1AA' }}>
                        {s.created_at ? formatBeijingDate(s.created_at) : '-'}
                      </Text>
                    </View>
                  )
                })}
              </View>
            )
          })
        )}
      </View>
      )}
      {/* #2050 顾客侧历史维修工单（v3 legacy，只读）：创建入口已废弃，存量/在途单仍可查看跟进 */}
      {isCustomer && repairRequests.length > 0 && (
        <View className="bg-white rounded-2xl shadow-sm p-4 mt-4" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
          <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B' }}>历史维修工单（{repairRequests.length}）</Text>
          {repairRequests.map(r => (
            <View key={r.id} className="border border-zinc-100 rounded-xl p-3" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}
              onClick={() => nav(`/repair-request?request_id=${r.id}`)}>
              <View className="flex justify-between items-center">
                <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B' }}>{r.instrument_sn || '#' + (r.id || '').slice(0, 8)}</Text>
                <Text style={{ fontSize: 12, color: '#A1A1AA' }}>{statusLabels[r.status] || r.status}</Text>
              </View>
              <Text style={{ fontSize: 11, color: '#A1A1AA' }}>
                {r.created_at ? formatBeijingDate(r.created_at) : '-'}
              </Text>
            </View>
          ))}
        </View>
      )}
    </View>
  )

  return (
    <View style={{ backgroundColor: "#FDFBF7" }} className="flex flex-col h-screen">
      <H5PageHeader title={headerTitle} />

      {/* #1957 RS-10 入口区分：维修工单（v3 legacy）/ 维修服务；#2050 顾客锁定「维修服务」。
          #3656 Rev3：员工/技师只展示 repair_access.tabs 中的 Tab（顺序/默认均由后端决定）。 */}
      {isStaff && hasAnyRepairAccess && repairTabOptions.length > 0 && (
      <View style={{ backgroundColor: '#FFFFFF', padding: '10px 16px 0' }}>
        <SegmentedTabs
          options={repairTabOptions}
          value={effectiveSvcTab}
          onChange={(k) => {
            userPickedTabRef.current = true
            if (k === 'service') openServiceTab()
            else setSvcTab('legacy')
          }}
        />
      </View>
      )}

      {isStaff && !hasAnyRepairAccess && !loading ? (
        <View style={{ padding: '24px 16px' }}>
          <Text style={{ fontSize: 13, color: '#A1A1AA' }}>当前账号暂无维修列表查看权限</Text>
        </View>
      ) : effectiveSvcTab === 'service' ? (
      <ScrollView scrollY className="flex-1 min-h-0 overflow-y-auto"
        onScrollToLower={() => { if (svcHasMore && !svcLoadingMore && servicesLoaded) setSvcPage(p => p + 1) }}>
        <View style={{ padding: '0 16px 96px', boxSizing: 'border-box' }}>
          {serviceSection}
          {svcLoadingMore && <View><Text style={{ fontSize: 12, color: '#A1A1AA', textAlign: 'center', paddingTop: 12 }}>加载更多...</Text></View>}
        </View>
      </ScrollView>
      ) : (
      <ScrollView scrollY className="flex-1 min-h-0 overflow-y-auto">
        <View style={{ padding: '0 16px 96px', boxSizing: 'border-box' }}>
        {/* Scan / SN search — staff and repair technicians only */}
        {!isCustomer && (
        <View className="bg-white rounded-2xl shadow-sm p-4 mt-4">
          <Text className="text-sm font-bold text-black mb-2">扫码查找乐器</Text>
          <View className="flex gap-2">
            <Input className="flex-1 border border-zinc-300 rounded-lg px-3 py-2 text-sm"
              value={snInput} onInput={e => setSnInput(getInputValue(e))} placeholder="输入乐器编号或扫码" />
            <Button onClick={handleSearch} className="px-4 py-2 bg-black text-white rounded-lg text-sm font-bold">查找</Button>
          </View>
          {hasSiteBlock && (
            <Button onClick={() => nav('/receiving-repair-scan')}
              className="w-full mt-2 py-2 bg-zinc-100 text-zinc-700 rounded-lg text-sm font-bold">
              扫码收货
            </Button>
          )}
        </View>
        )}

        {/* Pure repair technician: My repairs + pending_assessment/repairing requests */}
        {isPureTech && (
          <>
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <View><Text className="text-sm font-bold text-black">我的维修 ({myRepairs.length})</Text></View>
            {loading ? (
              <View><Text className="text-xs text-zinc-400">加载中...</Text></View>
            ) : myRepairs.length === 0 ? (
              <View><Text className="text-xs text-zinc-400">暂无进行中的维修</Text></View>
            ) : (
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                {myRepairs.map(inst => (
                  <View key={inst.id} className="border border-zinc-100 rounded-xl p-3"
                    onClick={() => nav(`/repair?instrument_id=${inst.id}`)}>
                    <View><Text className="text-sm font-bold text-black">{inst.sn || '未知SN'}</Text></View>
                    <View className="mt-1">
                      <Text className="text-xs text-zinc-400">
                        状态: {repairStatusLabel(inst.repair_status)}
                      </Text>
                    </View>
                  </View>
                ))}
              </View>
            )}
          </View>
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <View><Text className="text-sm font-bold text-black">维修工单（本人/未认领）({repairRequests.length})</Text></View>
            {workError ? (
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                <Text className="text-xs text-red-600">{workError}</Text>
                <Button onClick={loadWorkOrders}
                  style={{ height: 36, margin: 0, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
                  className="bg-black text-white rounded-lg text-xs font-bold">重试</Button>
              </View>
            ) : workLoading ? (
              <View><Text className="text-xs text-zinc-400">加载中...</Text></View>
            ) : repairRequests.length === 0 ? (
              <View><Text className="text-xs text-zinc-400">暂无</Text></View>
            ) : (
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                {repairRequests.map(r => (
                  <View key={r.id} className="border border-zinc-100 rounded-xl p-3"
                    onClick={() => nav(`/repair-request?request_id=${r.id}`)}>
                    <Text className="text-sm font-bold text-black">{r.instrument_sn || '#' + (r.id || '').slice(0, 8)}</Text>
                    <Text className="text-xs text-zinc-400">{statusLabels[r.status] || r.status}</Text>
                  </View>
                ))}
              </View>
            )}
          </View>
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <View><Text className="text-sm font-bold text-black">待维修乐器 ({pendingRepairs.length})</Text></View>
            {pendingRepairs.length === 0 ? (
              <View><Text className="text-xs text-zinc-400">暂无</Text></View>
            ) : (
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                {pendingRepairs.map(inst => (
                  <View key={inst.id} className="border border-zinc-100 rounded-xl p-3"
                    onClick={() => nav(`/repair?instrument_id=${inst.id}`)}
                    style={{ display: 'flex', flexDirection: 'column', gap: 4, cursor: 'pointer' }}>
                    <View><Text className="text-sm font-bold text-black">{inst.sn || '未知SN'}</Text></View>
                    <View><Text className="text-xs text-zinc-400">{inst.category_name || ''}</Text></View>
                    <Button
                      style={{ height: 40, margin: 0, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
                      className="bg-black text-white rounded-lg text-xs font-bold"
                      onClick={(e) => { e.stopPropagation(); nav(`/repair?instrument_id=${inst.id}`) }}
                    >接单</Button>
                  </View>
                ))}
              </View>
            )}
          </View>
          </>
        )}

        {/* #3656：商户直属员工（merchant_staff/merchant_admin，无 site 挂靠）工单列表 */}
        {hasMerchantStaffBlock && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <View><Text className="text-sm font-bold text-black">维修工单（本商户）({repairRequests.length})</Text></View>
            {workError ? (
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                <Text className="text-xs text-red-600">{workError}</Text>
                <Button onClick={loadWorkOrders}
                  style={{ height: 36, margin: 0, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
                  className="bg-black text-white rounded-lg text-xs font-bold">重试</Button>
              </View>
            ) : workLoading ? (
              <View><Text className="text-xs text-zinc-400">加载中...</Text></View>
            ) : repairRequests.length === 0 ? (
              <View><Text className="text-xs text-zinc-400">暂无维修工单</Text></View>
            ) : (
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                {repairRequests.map(r => (
                  <View key={r.id} className="border border-zinc-100 rounded-xl p-3" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}
                    onClick={() => nav(`/repair-request?request_id=${r.id}`)}>
                    <View className="flex justify-between items-center">
                      <Text className="text-sm font-bold text-black">{r.instrument_sn || '#' + (r.id || '').slice(0, 8)}</Text>
                      <Text className="text-xs text-zinc-400">{statusLabels[r.status] || r.status}</Text>
                    </View>
                    <Text className="text-xs text-zinc-400">顾客 {r.reporter_name || '-'}</Text>
                  </View>
                ))}
              </View>
            )}
          </View>
        )}

        {/* Staff: Site repair requests + return-pending logistics */}
        {hasSiteBlock && (
          <>
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <View className="flex justify-between items-center" onClick={() => setShowSiteRepairs(v => !v)}>
              <Text className="text-sm font-bold text-black">维修工单（本网点全部）({repairRequests.length})</Text>
              <Text className="text-xs text-zinc-400">{showSiteRepairs ? '▾' : '▸'}</Text>
            </View>
            {showSiteRepairs && (workError ? (
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                <Text className="text-xs text-red-600">{workError}</Text>
                <Button onClick={loadWorkOrders}
                  style={{ height: 36, margin: 0, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
                  className="bg-black text-white rounded-lg text-xs font-bold">重试</Button>
              </View>
            ) : workLoading ? (
              <View><Text className="text-xs text-zinc-400">加载中...</Text></View>
            ) : repairRequests.length === 0 ? (
              <View><Text className="text-xs text-zinc-400">暂无维修工单</Text></View>
            ) : (
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                {repairRequests.map(r => (
                  <View key={r.id} className="border border-zinc-100 rounded-xl p-3" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}
                    onClick={() => nav(`/repair-request?request_id=${r.id}`)}>
                    <View className="flex justify-between items-center">
                      <Text className="text-sm font-bold text-black">{r.created_at ? formatBeijingDate(r.created_at) : '#' + r.id?.slice(0, 8)}</Text>
                      <Text className="text-xs text-zinc-400">{statusLabels[r.status] || r.status}</Text>
                    </View>
                    <View className="flex justify-between items-center">
                      <Text className="text-xs text-zinc-400">识别码</Text>
                      <Text className="text-xs text-zinc-600">{r.instrument_sn || '-'}</Text>
                    </View>
                    <View className="flex justify-between items-center">
                      <Text className="text-xs text-zinc-400">类别</Text>
                      <Text className="text-xs text-zinc-600">{r.instrument_type || '-'}</Text>
                    </View>
                    <View className="flex justify-between items-center">
                      <Text className="text-xs text-zinc-400">品牌/型号</Text>
                      <Text className="text-xs text-zinc-600">{r.brand && r.model ? `${r.brand} ${r.model}` : r.brand || r.model || '-'}</Text>
                    </View>
                    <View className="flex justify-between items-center">
                      <Text className="text-xs text-zinc-400">顾客</Text>
                      <Text className="text-xs text-zinc-600">{r.reporter_name || '-'}</Text>
                    </View>
                    {r.status === 'return_pending' && (
                      <Button onClick={(e) => { e.stopPropagation(); handleShipBack(r.id) }} disabled={shippingBack}
                        className="mt-1 py-1.5 bg-black text-white rounded-lg text-xs font-bold">{shippingBack ? '处理中...' : '填物流发回'}</Button>
                    )}
                  </View>
                ))}
              </View>
            ))}
          </View>
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <View><Text className="text-sm font-bold text-black">待验收乐器 ({acceptanceRepairs.length})</Text></View>
            {loading ? (
              <View><Text className="text-xs text-zinc-400">加载中...</Text></View>
            ) : acceptanceRepairs.length === 0 ? (
              <View><Text className="text-xs text-zinc-400">暂无待验收乐器</Text></View>
            ) : (
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                {acceptanceRepairs.map(inst => (
                  <View key={inst.id} className="border border-zinc-100 rounded-xl p-3"
                    onClick={() => nav(`/repair?instrument_id=${inst.id}`)}
                    style={{ display: 'flex', flexDirection: 'column', gap: 4, cursor: 'pointer' }}>
                    <View><Text className="text-sm font-bold text-black">{inst.sn || '未知SN'}</Text></View>
                    <View><Text className="text-xs text-zinc-400">{inst.repair_worker_name ? `维修师: ${inst.repair_worker_name}` : '已修复，等待验收'}</Text></View>
                    <Button onClick={(e) => { e.stopPropagation(); nav(`/repair?instrument_id=${inst.id}`) }}
                      style={{ height: 40, margin: 0, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
                      className="bg-black text-white rounded-lg text-xs font-bold">去验收</Button>
                  </View>
                ))}
              </View>
            )}
          </View>
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <View className="flex justify-between items-center" onClick={() => setShowPending(v => !v)}>
              <Text className="text-sm font-bold text-black">待维修乐器 ({pendingRepairs.length})</Text>
              <Text className="text-xs text-zinc-400">{showPending ? '▾' : '▸'}</Text>
            </View>
            {showPending && (pendingRepairs.length === 0 ? (
              <View><Text className="text-xs text-zinc-400">暂无等待维修的乐器</Text></View>
            ) : (
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                {pendingRepairs.map(inst => (
                  <View key={inst.id} className="border border-zinc-100 rounded-xl p-3"
                    onClick={() => nav(`/repair?instrument_id=${inst.id}`)}
                    style={{ display: 'flex', flexDirection: 'column', gap: 4, cursor: 'pointer' }}>
                    <View><Text className="text-sm font-bold text-black">{inst.sn || '未知SN'}</Text></View>
                    <View><Text className="text-xs text-zinc-400">{inst.category_name || ''}</Text></View>
                  </View>
                ))}
              </View>
            ))}
          </View>
          </>
        )}
        </View>
      </ScrollView>
      )}

      {env.isMiniProgram ? (
        <BottomNavWeapp active="service" />
      ) : (
      <BottomNav active="service" navigate={navigate} />
      )}
    </View>
  )
}
