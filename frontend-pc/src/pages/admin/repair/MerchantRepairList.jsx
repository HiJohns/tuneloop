import { useState, useEffect } from 'react'
import dayjs from 'dayjs'
import { useSearchParams } from 'react-router-dom'
import { formatCents } from '../../../utils/money'
import { Alert, Card, Table, Tag, Spin, Select, Tabs, Modal, Descriptions, Image, Rate, Empty, DatePicker, Space, Input, message, Radio, Button } from 'antd'
import { api, technicianApi } from '../../../services/api'
import { formatBeijingDate, formatBeijingDateTimeShort } from '../../../utils/date'
import { resolveErrorMessage } from '../../../services/errorMessages'
import { userFacingErrorMessage } from '../../../services/apiError'
import {
  DEFAULT_PAGE_SIZE,
  PAGE_SIZE_OPTIONS,
  resolveRepairActiveTab,
  resolveRepairListAccess,
  resolveRepairListQuery,
  resolveScopeLabel,
  sumRepairServiceQuoteCents,
  repairQuoteTotals,
} from '../../../utils/repairAccess'

const statusLabels = {
  pending_assessment: '待估价', transit_processing: '中转处理中',
  pending_ship: '待发送', shipping: '发送中', transit_in: '转入中',
  pending_payment: '待付款', repairing: '维修中', return_pending: '待发回',
  transit_out: '转出中', returned: '已发回',
  closed: '已关闭', appealing: '申诉中',
}
const statusColors = {
  pending_assessment: 'purple', transit_processing: 'gold',
  closed: 'default', appealing: 'red',
  pending_ship: 'orange', shipping: 'blue', transit_in: 'cyan',
  pending_payment: 'cyan', repairing: 'geekblue', return_pending: 'lime',
  transit_out: 'blue', returned: 'green',
}
const svcTimelineLabels = {
  created: '创建维修单', technician_selected: '选择维修师', reassigned: '转派', quoted: '维修师报价',
  quote_accepted: '接受报价', quote_declined: '拒绝报价', paid: '支付成功', shipped: '乐器寄出',
  received_by_tech: '维修师收货', received_by_staff: '网点代收货', repair_started: '开始维修',
  adjust_requested: '维修师发起加价', adjust_accepted: '同意加价',
  adjust_paid: '补差价到账', adjust_declined: '拒绝加价', leg_fee: '分段物流费登记',
  repair_completed: '完成修理', settled: '发回结算', reviewed: '提交评价',
  shortfall_paid: '补缴到账', payment_timeout: '支付超时关闭',
}
const svcStatusLabels = {
  pending_quote: '待报价', pending_payment: '待付款', paid: '已支付·待寄出',
  shipping: '寄送中', pending_repair: '待维修', repairing: '维修中', adjust_pending: '加价待确认',
  done_repair: '待发回', closed: '已结算', cancelled: '已取消',
}

// #3673：服务单详情时间线照片解析（历史记录 photos='[]'/缺失 → []，不崩溃）。
function parseTimelinePhotos(raw) {
  let arr = raw
  if (typeof raw === 'string') { try { arr = JSON.parse(raw || '[]') } catch { arr = [] } }
  if (!Array.isArray(arr)) return []
  return arr.filter(p => typeof p === 'string' && p)
}
function resolvePhotoUrl(p) {
  if (!p) return ''
  if (/^https?:\/\//.test(p) || p.startsWith('data:')) return p
  return p.startsWith('/') ? p : `/uploads/media/${p}`
}
const svcStatusColors = {
  pending_quote: 'orange', pending_payment: 'cyan', paid: 'blue',
  shipping: 'geekblue', pending_repair: 'cyan', repairing: 'purple', adjust_pending: 'gold',
  done_repair: 'lime', closed: 'green', cancelled: 'default',
}
const yuan = (cents) => (cents == null ? '-' : `¥${formatCents(cents)}`)

// #3677：详情支付汇总拆分口径（made = 现金 + 优惠抵扣）。
function paymentBreakdown(payments) {
  const made = Number(payments?.made_cents || 0)
  const coupon = Number(payments?.coupon_discount_cents || 0)
  const cash = payments?.cash_paid_cents != null
    ? Number(payments.cash_paid_cents)
    : Math.max(0, made - coupon)
  return { made, coupon, cash }
}

function formatRangeTag(range) {
  if (!Array.isArray(range) || range.length === 0) return ''
  const fmt = (v) => (v && typeof v.format === 'function' ? v.format('YYYY-MM-DD HH:mm') : String(v || ''))
  return `${fmt(range[0])} ~ ${fmt(range[1])}`
}

function ScopeRadio({ scopes, value, onChange }) {
  if (!Array.isArray(scopes) || scopes.length === 0) return null
  return (
    <Radio.Group
      value={value}
      onChange={(e) => onChange(e.target.value)}
      optionType="button"
      buttonStyle="solid"
    >
      {scopes.map((scope) => (
        <Radio.Button key={scope} value={scope}>{resolveScopeLabel(scope) || scope}</Radio.Button>
      ))}
    </Radio.Group>
  )
}

const RANGE_PRESETS = [
  { label: '今天', value: [dayjs().startOf('day'), dayjs().endOf('day')] },
  { label: '最近7天', value: [dayjs().subtract(6, 'day').startOf('day'), dayjs().endOf('day')] },
]

function TimeRangeFilter({ range, onChange }) {
  const setRange = (next) => onChange(next && next.length === 2 ? next : null)
  return (
    <Space size={8} wrap>
      <DatePicker.RangePicker
        value={range || null}
        onChange={(v) => setRange(v)}
        presets={RANGE_PRESETS}
        showTime={{ format: 'HH:mm' }}
        format="YYYY-MM-DD HH:mm"
        allowClear={false}
        placeholder={['开始时间', '结束时间']}
      />
      {range && range.length === 2 && (
        <Tag
          closable
          onClose={(e) => { e?.preventDefault?.(); setRange(null) }}
          data-testid="repair-time-range-tag"
        >
          {formatRangeTag(range)}
        </Tag>
      )}
    </Space>
  )
}

// #3656 Rev3：单一能力来源 = GET /api/site-members/me 的 repair_access；
// 服务单优先默认 Tab、角色矩阵按钮组、created_at DESC、分页 25/50、时间可移除标签。
export default function MerchantRepairList() {
  const [searchParams] = useSearchParams()
  const searchKey = searchParams.toString()
  const orderId = searchParams.get('order_id') || ''
  const [accessLoading, setAccessLoading] = useState(true)
  const [access, setAccess] = useState(() => resolveRepairListAccess({ repairAccess: null }))
  const [activeTab, setActiveTab] = useState('')

  useEffect(() => {
    let cancelled = false
    setAccessLoading(true)
    api.get('/site-members/me').then((r) => {
      if (cancelled) return
      if (r && r.code === 20000) {
        setAccess(resolveRepairListAccess({ repairAccess: r.data?.repair_access }))
      } else {
        setAccess(resolveRepairListAccess({ repairAccess: null }))
      }
    }).catch(() => {
      if (!cancelled) setAccess(resolveRepairListAccess({ repairAccess: null }))
    }).finally(() => {
      if (!cancelled) setAccessLoading(false)
    })
    return () => { cancelled = true }
  }, [])

  const { tabs, defaultTab } = access
  useEffect(() => {
    if (tabs.length === 0) {
      setActiveTab('')
      return
    }
    setActiveTab(resolveRepairActiveTab(tabs, defaultTab, new URLSearchParams(searchKey)))
  }, [searchKey, tabs, defaultTab])

  if (accessLoading) {
    return <div style={{ padding: 40, textAlign: 'center' }}><Spin /></div>
  }
  if (tabs.length === 0) {
    return (
      <Card>
        <Alert type="warning" showIcon message="当前账号暂无维修列表查看权限" />
      </Card>
    )
  }

  const items = tabs.map((tab) => {
    if (tab === 'service') {
      return {
        key: 'service',
        label: '服务单',
        children: <ServiceList access={access} activeOrderId={orderId} />,
      }
    }
    return {
      key: 'warranty',
      label: '维修工单',
      children: <WarrantyList access={access} />,
    }
  })

  return (
    <div>
      <Tabs activeKey={activeTab} onChange={setActiveTab} items={items} />
    </div>
  )
}

function WarrantyList({ access }) {
  const { workScopes, defaultWorkScope, canClaim } = access
  const [requests, setRequests] = useState([])
  const [loading, setLoading] = useState(true)
  const [statusFilter, setStatusFilter] = useState('')
  const [scope, setScope] = useState(defaultWorkScope || workScopes[0] || '')
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(DEFAULT_PAGE_SIZE)
  const [total, setTotal] = useState(0)
  const [range, setRange] = useState(null)
  const [loadError, setLoadError] = useState('')
  const [refreshKey, setRefreshKey] = useState(0)
  const [claimingId, setClaimingId] = useState('')

  useEffect(() => {
    let cancelled = false
    setLoading(true)
    setLoadError('')
    const params = resolveRepairListQuery({ tab: 'warranty', scope, page, pageSize, status: statusFilter, range })
    api.get('/merchant/repair-requests', { params }).then((r) => {
      if (cancelled) return
      if (r && r.code === 20000) {
        setRequests(r.data?.list || [])
        setTotal(r.data?.total || 0)
      } else {
        setLoadError(resolveErrorMessage(r, '加载维修工单失败'))
      }
    }).catch((e) => {
      if (!cancelled) setLoadError(userFacingErrorMessage(e, '加载维修工单失败'))
    }).finally(() => {
      if (!cancelled) setLoading(false)
    })
    return () => { cancelled = true }
  }, [scope, page, pageSize, statusFilter, range, refreshKey])

  const claim = async (row) => {
    if (!row || !row.id) return
    setClaimingId(row.id)
    try {
      const r = await api.post(`/repair-requests/${row.id}/claim`)
      if (r && r.code === 20000) {
        message.success('认领成功')
        setRefreshKey((k) => k + 1)
      } else {
        message.error(resolveErrorMessage(r, '认领失败'))
      }
    } catch (e) {
      message.error(userFacingErrorMessage(e, '认领失败'))
    } finally {
      setClaimingId('')
    }
  }

  const columns = [
    { title: '创建时间', dataIndex: 'created_at', key: 'created_at', render: (v) => (v ? formatBeijingDate(v) : '-') },
    { title: '乐器', dataIndex: 'user_instrument_id', key: 'instrument', render: (_, r) => r.sn || '-' },
    { title: '状态', dataIndex: 'status', key: 'status', render: (s) => <Tag color={statusColors[s]}>{statusLabels[s] || s}</Tag> },
    { title: '网点', dataIndex: 'site_id', key: 'site', render: (_, r) => r.site_name || '-' },
    { title: '维修师', dataIndex: 'worker_id', key: 'worker', render: (v) => v || '-' },
    { title: '报价', dataIndex: 'quote_amount', key: 'quote', render: (v) => (v ? `¥${formatCents(v)}` : '-') },
  ]
  if (canClaim) {
    columns.push({
      title: '操作',
      key: 'action',
      render: (_, r) => {
        const unassigned = !r.worker_id
        const terminal = r.status === 'closed' || r.status === 'cancelled'
        if (!unassigned || terminal) return '-'
        return (
          <Button
            size="small"
            type="primary"
            loading={claimingId === r.id}
            onClick={() => claim(r)}
          >认领</Button>
        )
      },
    })
  }

  return (
    <>
      <Space size={8} wrap style={{ marginBottom: 12 }}>
        <ScopeRadio scopes={workScopes} value={scope} onChange={(v) => { setScope(v); setPage(1) }} />
        <Select
          value={statusFilter || undefined}
          onChange={(v) => { setStatusFilter(v || ''); setPage(1) }}
          placeholder="全部状态"
          allowClear
          style={{ width: 140 }}
        >
          {Object.entries(statusLabels).map(([k, v]) => <Select.Option key={k} value={k}>{v}</Select.Option>)}
        </Select>
        <TimeRangeFilter range={range} onChange={(v) => { setRange(v); setPage(1) }} />
      </Space>
      {loadError ? <Alert type="error" showIcon message={loadError} /> : loading ? <Spin /> : (
        <Table
          rowKey="id"
          dataSource={requests}
          columns={columns}
          pagination={{
            current: page,
            pageSize,
            total,
            showSizeChanger: true,
            pageSizeOptions: PAGE_SIZE_OPTIONS.map(String),
            showTotal: (t) => `共 ${t} 条`,
            onChange: (p, ps) => {
              if (ps && ps !== pageSize) { setPageSize(ps); setPage(1) } else { setPage(p) }
            },
          }}
        />
      )}
    </>
  )
}

function ServiceList({ access, activeOrderId = '' }) {
  const { serviceScopes, defaultServiceScope } = access
  const [list, setList] = useState([])
  const [total, setTotal] = useState(0)
  const [loading, setLoading] = useState(true)
  const [loadError, setLoadError] = useState('')
  const [statusFilter, setStatusFilter] = useState('')
  const [scope, setScope] = useState(defaultServiceScope || serviceScopes[0] || '')
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(DEFAULT_PAGE_SIZE)
  const [range, setRange] = useState(null)
  const [detail, setDetail] = useState(null)
  const [detailLoading, setDetailLoading] = useState(false)
  const [refreshKey, setRefreshKey] = useState(0)
  const businessRole = localStorage.getItem('user_business_role') || ''
  const isSiteAdmin = businessRole === 'site_admin'
  const [reassignRow, setReassignRow] = useState(null)
  const [reassignTechs, setReassignTechs] = useState([])
  const [reassignTechID, setReassignTechID] = useState('')
  const [reassignReason, setReassignReason] = useState('')
  const [reassigning, setReassigning] = useState(false)

  const openReassign = (row) => {
    setReassignRow(row)
    setReassignTechID('')
    setReassignReason('')
    technicianApi.options({ status: 'active' }).then((r) => {
      if (r && r.code === 20000) setReassignTechs(r.data?.list || [])
    }).catch(() => {})
  }

  const submitReassign = async () => {
    if (!reassignTechID) { message.warning('请选择目标维修师'); return }
    if (!reassignReason.trim()) { message.warning('请填写转派原因（必填）'); return }
    setReassigning(true)
    try {
      const r = await api.post(`/repair-services/${reassignRow.id}/reassign`, {
        technician_id: reassignTechID, reason: reassignReason.trim(),
      })
      if (r && r.code === 20000) {
        message.success('已转派，等待新维修师报价')
        setReassignRow(null)
        setRefreshKey((k) => k + 1)
      } else {
        message.error(resolveErrorMessage(r, '转派失败'))
      }
    } catch (e) {
      message.error(userFacingErrorMessage(e, '转派失败'))
    } finally {
      setReassigning(false)
    }
  }

  useEffect(() => {
    let cancelled = false
    setLoading(true)
    setLoadError('')
    const params = resolveRepairListQuery({ tab: 'service', scope, page, pageSize, status: statusFilter, range })
    api.get('/admin/repair-services', { params }).then((r) => {
      if (cancelled) return
      if (r && r.code === 20000) {
        setList(r.data?.list || [])
        setTotal(r.data?.total || 0)
      } else {
        setLoadError(resolveErrorMessage(r, '加载维修服务单失败'))
      }
    }).catch((e) => {
      if (!cancelled) setLoadError(userFacingErrorMessage(e, '加载维修服务单失败'))
    }).finally(() => {
      if (!cancelled) setLoading(false)
    })
    return () => { cancelled = true }
  }, [scope, statusFilter, page, pageSize, range, refreshKey])

  function openDetail(id) {
    if (!id) return
    setDetailLoading(true)
    api.get(`/user/repair-services/${id}`).then((r) => {
      if (r && r.code === 20000) {
        setDetail(r.data || {})
      } else {
        setDetail(null)
        message.error(resolveErrorMessage(r, '加载维修服务详情失败'))
      }
    }).catch((e) => {
      setDetail(null)
      message.error(userFacingErrorMessage(e, '加载维修服务详情失败'))
    }).finally(() => setDetailLoading(false))
  }

  useEffect(() => {
    if (activeOrderId) openDetail(activeOrderId)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeOrderId])

  const quoteTotal = (row) => {
    if (row && row.quote_total_cents != null) return row.quote_total_cents
    return sumRepairServiceQuoteCents(row)
  }

  const adminColumns = [
    { title: '维修编码', dataIndex: 'repair_code', key: 'repair_code', render: (v) => v || '-' },
    { title: '状态', dataIndex: 'status', key: 'status', render: (s) => <Tag color={svcStatusColors[s]}>{svcStatusLabels[s] || s}</Tag> },
    { title: '顾客', dataIndex: 'customer_name', key: 'customer_name', render: (v, r) => `${v || '-'}${r.customer_phone ? ` ${r.customer_phone}` : ''}` },
    { title: '维修师', dataIndex: 'technician_name', key: 'technician_name', render: (v) => v || '-' },
    { title: '报价合计（含物流费）', dataIndex: 'quote_total_cents', key: 'quote_total', render: (_, r) => yuan(quoteTotal(r)) },
    { title: '已付', dataIndex: 'paid_cents', key: 'paid_cents', render: (v, r) => {
      const coupon = Number(r.coupon_discount_cents || 0)
      if (coupon <= 0) return yuan(v)
      return (
        <div>
          <div>{yuan(v)}</div>
          <div style={{ fontSize: 12, color: '#71717A' }}>优惠抵扣 {yuan(coupon)}</div>
        </div>
      )
    } },
    { title: '待补缴', dataIndex: 'shortfall_cents', key: 'shortfall_cents', render: (v) => (v > 0 ? yuan(v) : '-') },
    { title: '创建时间', dataIndex: 'created_at', key: 'created_at', render: (v) => (v ? formatBeijingDateTimeShort(v) : '-') },
    { title: '更新时间', dataIndex: 'updated_at', key: 'updated_at', render: (v) => (v ? formatBeijingDateTimeShort(v) : '-') },
    { title: '操作', key: 'action', render: (_, r) => (
      <Space size={8}>
        <a onClick={() => openDetail(r.id)}>详情</a>
        {isSiteAdmin && r.status === 'pending_quote' && <a onClick={() => openReassign(r)}>转派</a>}
      </Space>
    ) },
  ]

  const review = detail?.review
  const fees = detail?.logistics_fees || []
  const rr = detail?.repair || {}
  const qt = repairQuoteTotals(rr)
  const timeline = detail?.timeline || []
  const payments = detail?.payments

  return (
    <>
      <Space size={8} wrap style={{ marginBottom: 12 }}>
        <ScopeRadio scopes={serviceScopes} value={scope} onChange={(v) => { setScope(v); setPage(1) }} />
        <Select
          value={statusFilter || undefined}
          onChange={(v) => { setStatusFilter(v || ''); setPage(1) }}
          placeholder="全部状态"
          allowClear
          style={{ width: 140 }}
        >
          {Object.entries(svcStatusLabels).map(([k, v]) => <Select.Option key={k} value={k}>{v}</Select.Option>)}
        </Select>
        <TimeRangeFilter range={range} onChange={(v) => { setRange(v); setPage(1) }} />
      </Space>
      {loadError ? <Alert type="error" showIcon message={loadError} /> : loading ? <Spin /> : (
        <Table
          rowKey="id"
          dataSource={list}
          columns={adminColumns}
          pagination={{
            current: page,
            pageSize,
            total,
            showSizeChanger: true,
            pageSizeOptions: PAGE_SIZE_OPTIONS.map(String),
            showTotal: (t) => `共 ${t} 条`,
            onChange: (p, ps) => {
              if (ps && ps !== pageSize) { setPageSize(ps); setPage(1) } else { setPage(p) }
            },
          }}
        />
      )}
      <Modal
        title={`维修服务详情${rr.repair_code ? ` · ${rr.repair_code}` : ''}`}
        open={!!detail}
        onCancel={() => setDetail(null)}
        footer={null}
        width={680}
      >
        {detailLoading ? <Spin /> : (
          <>
            <Descriptions size="small" column={2} bordered>
              <Descriptions.Item label="维修编码" span={2}>{rr.repair_code || '-'}</Descriptions.Item>
              <Descriptions.Item label="状态" span={2}>
                <Tag color={svcStatusColors[rr.status]}>{svcStatusLabels[rr.status] || rr.status}</Tag>
              </Descriptions.Item>
              <Descriptions.Item label="描述" span={2}>{rr.description || '-'}</Descriptions.Item>
              <Descriptions.Item label="返程地址" span={2}>
                {String(rr.return_address || '').trim() || detail?.customer?.address || '未填写'}
              </Descriptions.Item>
              <Descriptions.Item label="顾客手机号" span={2}>
                {String(detail?.customer?.phone || '').trim() || '未提供'}
              </Descriptions.Item>
              <Descriptions.Item label="修理费">{yuan(qt.repairCents)}</Descriptions.Item>
              <Descriptions.Item label="物料费">{yuan(qt.materialCents)}</Descriptions.Item>
              <Descriptions.Item label="物流费/上门费预估">{yuan(qt.logisticsCents)}</Descriptions.Item>
              <Descriptions.Item label="报价合计（不含物流费）">{yuan(qt.quoteSubtotalCents)}</Descriptions.Item>
              <Descriptions.Item label="报价合计（含物流费）">{yuan(qt.quoteTotalCents)}</Descriptions.Item>
              {qt.hasAdjust && qt.splitAdjust ? (
                <>
                  <Descriptions.Item label="加价后工时费">{yuan(rr.adjust_labor_cents)}</Descriptions.Item>
                  <Descriptions.Item label="加价后物料费">{yuan(rr.adjust_material_cents)}</Descriptions.Item>
                </>
              ) : (
                <Descriptions.Item label="加价后修理费">{qt.hasAdjust ? yuan(rr.adjusted_quote_cents) : '-'}</Descriptions.Item>
              )}
              {qt.hasAdjust && (
                <>
                  <Descriptions.Item label="新总价（不含物流费）">{yuan(qt.adjustedSubtotalCents)}</Descriptions.Item>
                  <Descriptions.Item label="加价后合计（含物流费）">{yuan(qt.adjustedTotalCents)}</Descriptions.Item>
                </>
              )}
              <Descriptions.Item label="到此为止修理费">{rr.incurred_repair_cents == null ? '-' : yuan(rr.incurred_repair_cents)}</Descriptions.Item>
              <Descriptions.Item label="寄出物流" span={2}>
                {rr.tracking_number ? `${rr.tracking_company || ''} ${rr.tracking_number}` : '-'}
              </Descriptions.Item>
              <Descriptions.Item label="发回物流" span={2}>
                {rr.return_tracking_number ? `${rr.return_company || ''} ${rr.return_tracking_number}` : '-'}
              </Descriptions.Item>
              <Descriptions.Item label="寄件网点" span={2}>
                {detail?.site ? `${detail.site.name}${detail.site.address ? `（${detail.site.address}）` : ''}` : '-'}
              </Descriptions.Item>
              <Descriptions.Item label="创建时间">{rr.created_at ? formatBeijingDateTimeShort(rr.created_at) : '-'}</Descriptions.Item>
              <Descriptions.Item label="结算时间">{rr.closed_at ? formatBeijingDateTimeShort(rr.closed_at) : '-'}</Descriptions.Item>
            </Descriptions>

            <Descriptions size="small" column={1} bordered style={{ marginTop: 12 }}
              items={[
                {
                  key: 'legs', label: '分段物流费（实填）',
                  children: fees.length === 0 ? '-' : fees.map((f) => (
                    <div key={f.id}>第 {f.leg} 段：{yuan(f.amount_cents)}（{f.filled_by ? f.filled_by.slice(0, 8) : '-'}）</div>
                  )),
                },
                {
                  key: 'timeline', label: '状态时间线',
                  children: timeline.length === 0 ? '-' : timeline.map((t) => (
                    <div key={t.id}>
                      [{t.created_at ? formatBeijingDateTimeShort(t.created_at) : '-'}]{' '}
                      {svcTimelineLabels[t.record_type] || t.record_type}
                      {t.comment ? ` — ${t.comment}` : ''}
                      {parseTimelinePhotos(t.photos).length > 0 && (
                        <Image.PreviewGroup>
                          <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', marginTop: 4 }}>
                            {parseTimelinePhotos(t.photos).map((p, i) => (
                              <Image key={i} src={resolvePhotoUrl(p)} width={64} height={64}
                                style={{ objectFit: 'cover', borderRadius: 6 }} />
                            ))}
                          </div>
                        </Image.PreviewGroup>
                      )}
                    </div>
                  )),
                },
                {
                  key: 'payments', label: '支付汇总',
                  children: payments
                    ? (() => {
                        const b = paymentBreakdown(payments)
                        return `已付 ${yuan(b.made)}` +
                          (b.coupon > 0 ? `（实付现金 ${yuan(b.cash)} ｜ 优惠抵扣 ${yuan(b.coupon)}）` : '') +
                          (payments.refund_cents > 0 ? ` ｜ 已退 ${yuan(payments.refund_cents)}` : '') +
                          (payments.pending_shortfall_cents > 0 ? ` ｜ 待补缴 ${yuan(payments.pending_shortfall_cents)}` : '')
                      })()
                    : '-',
                },
              ]}
            />

            <div style={{ marginTop: 12 }}>
              <div style={{ fontWeight: 'bold', marginBottom: 6 }}>用户评价</div>
              {review && review.id ? (
                <div>
                  <Rate disabled value={review.rating} />
                  {review.message ? <div style={{ marginTop: 6 }}>{review.message}</div> : null}
                  {(() => {
                    let photos = []
                    try { photos = typeof review.photos === 'string' ? JSON.parse(review.photos || '[]') : (review.photos || []) } catch { photos = [] }
                    return photos.length ? (
                      <Image.PreviewGroup style={{ marginTop: 8 }}>
                        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginTop: 8 }}>
                          {photos.map((p, i) => <Image key={i} src={p} width={80} height={80} style={{ objectFit: 'cover', borderRadius: 8 }} />)}
                        </div>
                      </Image.PreviewGroup>
                    ) : null
                  })()}
                </div>
              ) : <Empty image={Empty.PRESENTED_IMAGE_SIMPLE} description="暂无评价" />}
            </div>
          </>
        )}
      </Modal>
      <Modal
        title={`转派维修单${reassignRow?.repair_code ? ` · ${reassignRow.repair_code}` : ''}`}
        open={!!reassignRow}
        onCancel={() => setReassignRow(null)}
        onOk={submitReassign}
        okText="确认转派"
        confirmLoading={reassigning}
        width={480}
      >
        <div style={{ marginBottom: 8 }}>当前维修师：{reassignRow?.technician_name || '-'}</div>
        <Select
          value={reassignTechID || undefined}
          onChange={setReassignTechID}
          placeholder="选择目标维修师（本商户在册）"
          style={{ width: '100%', marginBottom: 12 }}
          options={reassignTechs.map((t) => ({ value: t.id, label: t.name || t.id }))}
        />
        <Input.TextArea
          value={reassignReason}
          onChange={(e) => setReassignReason(e.target.value)}
          placeholder="转派原因（必填，将记入时间线与审计）"
          rows={3}
          maxLength={200}
          showCount
        />
        <div style={{ color: '#999', fontSize: 12, marginTop: 8 }}>
          请先与顾客线下沟通并确认同意后，再执行转派（线下沟通系统不留痕）。
        </div>
      </Modal>
    </>
  )
}
