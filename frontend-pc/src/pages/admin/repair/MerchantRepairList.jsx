import { useState, useEffect, useMemo } from 'react'
import dayjs from 'dayjs'
import { useSearchParams } from 'react-router-dom'
import { formatCents } from '../../../utils/money'
import { Alert, Card, Table, Tag, Spin, Select, Tabs, Modal, Descriptions, Image, Rate, Empty, DatePicker, Space, Input, message } from 'antd'
import { api, technicianApi } from '../../../services/api'
import { formatBeijingDate, formatBeijingDateTimeShort } from '../../../utils/date'
import { resolveErrorMessage } from '../../../services/errorMessages'
import { userFacingErrorMessage } from '../../../services/apiError'
import { resolveRepairListAccess, resolveRepairActiveTab, sumRepairServiceQuoteCents } from '../../../utils/repairAccess'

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

// #1952 阶段4：维修服务（type='service'）状态（RS-API 契约）
// RS-API-4：时间线类型 → 展示文案（与后端 record_type 对应）
const svcTimelineLabels = {
  created: '创建维修单', technician_selected: '选择维修师', reassigned: '转派', quoted: '维修师报价',
  quote_accepted: '接受报价', paid: '支付成功', shipped: '乐器寄出',
  adjust_requested: '维修师发起加价', adjust_accepted: '同意加价',
  adjust_paid: '补差价到账', adjust_declined: '拒绝加价', leg_fee: '分段物流费登记',
  repair_completed: '完成修理', settled: '发回结算', reviewed: '提交评价',
  shortfall_paid: '补缴到账',
}

const svcStatusLabels = {
  pending_quote: '待报价', pending_payment: '待付款', paid: '已支付·待寄出',
  shipping: '寄送中', repairing: '维修中', adjust_pending: '加价待确认',
  done_repair: '待发回', closed: '已结算',
}
const svcStatusColors = {
  pending_quote: 'orange', pending_payment: 'cyan', paid: 'blue',
  shipping: 'geekblue', repairing: 'purple', adjust_pending: 'gold',
  done_repair: 'lime', closed: 'green',
}
const yuan = (cents) => (cents == null ? '-' : `¥${formatCents(cents)}`)

function readLocalJSON(key, fallback) {
  try {
    const raw = localStorage.getItem(key)
    return raw ? JSON.parse(raw) : fallback
  } catch {
    return fallback
  }
}

// #3656：单一能力判据 resolveRepairListAccess — 按角色/权限生成 Tab 与默认 Tab：
// - 商户管理员（JWT role=OWNER）有「维修工单」；非 owner 不渲染、不请求 merchant 端点
// - 「服务单」admin 模式（repair:read / 系统级）走 /admin/repair-services；
//   纯维修师（functionalRoles=repair_technician）mine 模式走 /api/repair-services?scope=mine
// - 无任何能力（如仅 instrument:read 的 site_member）→ 无 Tab，显式提示（不静默空表）
export default function MerchantRepairList() {
  const [searchParams] = useSearchParams()
  const searchKey = searchParams.toString()
  const orderId = searchParams.get('order_id') || ''
  const access = useMemo(() => {
    try {
      const userInfo = readLocalJSON('user_info', {})
      const sysPerm = parseInt(localStorage.getItem('user_sys_perm') || '0', 10) || 0
      const cusPerm = parseInt(localStorage.getItem('user_cus_perm') || '0', 10) || 0
      const mapping = readLocalJSON('permission_mapping', {})
      return resolveRepairListAccess({ userInfo, sysPerm, cusPerm, mapping })
    } catch {
      return { tabs: [], serviceMode: null, defaultTab: '' }
    }
  }, [])
  const { tabs, serviceMode, defaultTab } = access
  const [activeTab, setActiveTab] = useState(() => resolveRepairActiveTab(tabs, defaultTab, new URLSearchParams(searchKey)))
  useEffect(() => {
    setActiveTab(resolveRepairActiveTab(tabs, defaultTab, new URLSearchParams(searchKey)))
  }, [searchKey, tabs, defaultTab])

  if (tabs.length === 0) {
    return (
      <Card title="维修管理">
        <Alert type="warning" showIcon message="当前账号暂无维修列表查看权限" />
      </Card>
    )
  }

  const items = []
  if (tabs.includes('warranty')) {
    items.push({ key: 'warranty', label: '维修工单', children: <WarrantyList /> })
  }
  if (tabs.includes('service')) {
    items.push({ key: 'service', label: '服务单', children: <ServiceList mode={serviceMode} activeOrderId={orderId} /> })
  }
  return (
    <Card title="维修管理">
      <Tabs activeKey={activeTab} onChange={setActiveTab} items={items} />
    </Card>
  )
}

function WarrantyList() {
  const [requests, setRequests] = useState([])
  const [loading, setLoading] = useState(true)
  const [statusFilter, setStatusFilter] = useState('')
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(20)
  const [total, setTotal] = useState(0)
  const [loadError, setLoadError] = useState('')

  useEffect(() => {
    setLoading(true)
    setLoadError('')
    const q = new URLSearchParams()
    if (statusFilter) q.set('status', statusFilter)
    q.set('page', page)
    q.set('page_size', pageSize)
    api.get(`/merchant/repair-requests?${q}`).then(r => {
      if (r.code === 20000) {
        setRequests(r.data?.list || [])
        setTotal(r.data?.total || 0)
      } else {
        setLoadError(resolveErrorMessage(r, '加载维修工单失败'))
      }
    }).catch(e => {
      setLoadError(userFacingErrorMessage(e, '加载维修工单失败'))
    }).finally(() => setLoading(false))
  }, [statusFilter, page, pageSize])

  const columns = [
    { title: '创建时间', dataIndex: 'created_at', key: 'created_at', render: v => v ? formatBeijingDate(v) : '-' },
    { title: '乐器', dataIndex: 'user_instrument_id', key: 'instrument', render: (_, r) => r.sn || '-' },
    { title: '状态', dataIndex: 'status', key: 'status', render: s => <Tag color={statusColors[s]}>{statusLabels[s] || s}</Tag> },
    { title: '网点', dataIndex: 'site_id', key: 'site', render: (_, r) => r.site_name || '-' },
    { title: '报价', dataIndex: 'quote_amount', key: 'quote', render: v => v ? `¥${formatCents(v)}` : '-' },
  ]

  return (
    <>
      <Select value={statusFilter} onChange={v => { setStatusFilter(v); setPage(1) }} placeholder="全部" style={{ width: 140, marginBottom: 12 }}>
        <Select.Option value="">全部</Select.Option>
        {Object.entries(statusLabels).map(([k, v]) => <Select.Option key={k} value={k}>{v}</Select.Option>)}
      </Select>
      {loadError ? <Alert type="error" showIcon message={loadError} /> : loading ? <Spin /> : <Table rowKey="id" dataSource={requests} columns={columns}
        pagination={{
          current: page, pageSize, total, showSizeChanger: true,
          showTotal: (t) => `共 ${t} 条`,
          onChange: (p, ps) => { setPage(p); setPageSize(ps) },
        }}
      />}
    </>
  )
}

// #1952：维修服务（type='service'）列表 + 详情（报价/加价/分段物流/结算/评价）
// #3656：mode='admin'（repair:read）走 /api/admin/repair-services；mode='mine'（纯维修师）
// 走 /api/repair-services?scope=mine；详情统一 /api/user/repair-services/:id。
function ServiceList({ mode = 'admin', activeOrderId = '' }) {
  const [list, setList] = useState([])
  const [total, setTotal] = useState(0)
  const [loading, setLoading] = useState(true)
  const [loadError, setLoadError] = useState('')
  const [statusFilter, setStatusFilter] = useState('')
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(20)
  // #2129：时间范围由前端控制（当前默认近 30 天；后端仅接受 start/end 区间）
  const [range, setRange] = useState([dayjs().subtract(30, 'day').startOf('day'), dayjs().endOf('day')])
  const [detail, setDetail] = useState(null) // {repair, logistics_fees, review?, site?}
  const [detailLoading, setDetailLoading] = useState(false)
  const [refreshKey, setRefreshKey] = useState(0)
  // #2229：网点管理员在询价阶段转派（原因必填；线下已与顾客沟通同意——系统不留痕）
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
    // #3123：目标列表走**窄读选项**端点（`repair:read`，只返回 {id,name}）。
    // 档案列表端点已收紧为商户级人员管理（`member:invite`），site_admin 无权调用 →
    // 若继续复用它，网点管理员转派下拉会变空（RS-15 回归）。
    technicianApi.options({ status: 'active' }).then(r => {
      if (r.code === 20000) setReassignTechs(r.data?.list || [])
    })
  }

  const submitReassign = async () => {
    if (!reassignTechID) { message.warning('请选择目标维修师'); return }
    if (!reassignReason.trim()) { message.warning('请填写转派原因（必填）'); return }
    setReassigning(true)
    try {
      const r = await api.post(`/repair-services/${reassignRow.id}/reassign`, {
        technician_id: reassignTechID, reason: reassignReason.trim(),
      })
      if (r.code === 20000) {
        message.success('已转派，等待新维修师报价')
        setReassignRow(null)
        setRefreshKey(k => k + 1)
      } else {
        message.error(r.message || '转派失败')
      }
    } catch (e) {
      message.error('转派失败')
    } finally {
      setReassigning(false)
    }
  }

  useEffect(() => {
    setLoading(true)
    setLoadError('')
    let req
    if (mode === 'mine') {
      // #3656：纯维修师任务列表（scope=mine 按 technician_id 匹配本人），不传 start/end
      const params = { scope: 'mine' }
      if (statusFilter) params.status = statusFilter
      req = api.get('/repair-services', { params })
    } else {
      // #2129：PC 服务单列表——授权范围=商户组织（网点账号后端自然为空）+ start/end + 分页
      const params = { page, page_size: pageSize }
      if (statusFilter) params.status = statusFilter
      if (range && range[0]) params.start = range[0].toISOString()
      if (range && range[1]) params.end = range[1].toISOString()
      req = api.get('/admin/repair-services', { params })
    }
    req.then(r => {
      if (r.code === 20000) {
        setList(r.data?.list || [])
        setTotal(r.data?.total || 0)
      } else {
        setLoadError(resolveErrorMessage(r, '加载维修服务单失败'))
      }
    }).catch(e => {
      setLoadError(userFacingErrorMessage(e, '加载维修服务单失败'))
    }).finally(() => setLoading(false))
  }, [mode, statusFilter, page, pageSize, range, refreshKey])

  function openDetail(id) {
    if (!id) return
    setDetailLoading(true)
    // RS-API-3：详情含 site（寄件地址）/ logistics_fees（分段物流）/ review（评价）
    api.get(`/user/repair-services/${id}`).then(r => {
      if (r.code === 20000) {
        setDetail(r.data || {})
      } else {
        setDetail(null)
        message.error(resolveErrorMessage(r, '加载维修服务详情失败'))
      }
    }).catch(e => {
      setDetail(null)
      message.error(userFacingErrorMessage(e, '加载维修服务详情失败'))
    }).finally(() => setDetailLoading(false))
  }

  useEffect(() => {
    if (activeOrderId) openDetail(activeOrderId)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeOrderId])

  const adminColumns = [
    { title: '维修编码', dataIndex: 'repair_code', key: 'repair_code', render: v => v || '-' },
    { title: '状态', dataIndex: 'status', key: 'status', render: s => <Tag color={svcStatusColors[s]}>{svcStatusLabels[s] || s}</Tag> },
    { title: '顾客', dataIndex: 'customer_name', key: 'customer_name', render: (v, r) => `${v || '-'}${r.customer_phone ? ` ${r.customer_phone}` : ''}` }, // #2229：完整可见（受控商户口径不适用）
    { title: '维修师', dataIndex: 'technician_name', key: 'technician_name', render: v => v || '-' },
    { title: '报价合计', dataIndex: 'quote_total_cents', key: 'quote_total', render: v => yuan(v) },
    { title: '已付', dataIndex: 'paid_cents', key: 'paid_cents', render: v => yuan(v) },
    { title: '待补缴', dataIndex: 'shortfall_cents', key: 'shortfall_cents', render: v => (v > 0 ? yuan(v) : '-') },
    { title: '创建时间', dataIndex: 'created_at', key: 'created_at', render: v => v ? formatBeijingDateTimeShort(v) : '-' },
    { title: '更新时间', dataIndex: 'updated_at', key: 'updated_at', render: v => v ? formatBeijingDateTimeShort(v) : '-' },
    { title: '操作', key: 'action', render: (_, r) => (
      <Space size={8}>
        <a onClick={() => openDetail(r.id)}>详情</a>
        {isSiteAdmin && r.status === 'pending_quote' && <a onClick={() => openReassign(r)}>转派</a>}
      </Space>
    ) },
  ]

  const mineColumns = [
    { title: '维修编码', dataIndex: 'repair_code', key: 'repair_code', render: v => v || '-' },
    { title: '状态', dataIndex: 'status', key: 'status', render: s => <Tag color={svcStatusColors[s]}>{svcStatusLabels[s] || s}</Tag> },
    { title: '描述', dataIndex: 'description', key: 'description', render: v => v || '-' },
    { title: '顾客', dataIndex: 'user_name', key: 'user_name', render: v => v || '-' },
    { title: '报价合计', dataIndex: 'quote_total_cents', key: 'quote_total', render: (_, r) => yuan(sumRepairServiceQuoteCents(r)) },
    { title: '创建时间', dataIndex: 'created_at', key: 'created_at', render: v => v ? formatBeijingDateTimeShort(v) : '-' },
    { title: '更新时间', dataIndex: 'updated_at', key: 'updated_at', render: v => v ? formatBeijingDateTimeShort(v) : '-' },
    { title: '操作', key: 'action', render: (_, r) => (
      <Space size={8}>
        <a onClick={() => openDetail(r.id)}>详情</a>
      </Space>
    ) },
  ]

  const columns = mode === 'mine' ? mineColumns : adminColumns

  // 详情：评价展示（评分/留言/照片预览）—— #1952 验收项
  // #白屏修复：JSX 在渲染期即求值（即使 Modal 未打开），detail 初值 null——一律安全解引用
  const review = detail?.review
  const fees = detail?.logistics_fees || []
  const rr = detail?.repair || {}
  const timeline = detail?.timeline || []
  const payments = detail?.payments

  return (
    <>
      <Space style={{ marginBottom: 12 }}>
        <Select value={statusFilter} onChange={(v) => { setPage(1); setStatusFilter(v) }} placeholder="全部" style={{ width: 140 }}>
          <Select.Option value="">全部</Select.Option>
          {Object.entries(svcStatusLabels).map(([k, v]) => <Select.Option key={k} value={k}>{v}</Select.Option>)}
        </Select>
        {/* #2129：默认近 30 天；未来扩展筛选只改前端 */}
        {mode === 'mine' ? null : (
          <DatePicker.RangePicker
            value={range}
            onChange={(v) => { setPage(1); setRange(v) }}
            showTime={{ format: 'HH:mm' }}
            format="YYYY-MM-DD HH:mm"
            allowClear={false}
          />
        )}
      </Space>
      {loadError ? <Alert type="error" showIcon message={loadError} /> : loading ? <Spin /> : (
        <Table
          rowKey="id"
          dataSource={list}
          columns={columns}
          pagination={{
            current: page, pageSize, total, showSizeChanger: true,
            showTotal: (t) => `共 ${t} 条`,
            onChange: (p, s) => { setPage(p); setPageSize(s) },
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
              <Descriptions.Item label="状态" span={2}>
                <Tag color={svcStatusColors[rr.status]}>{svcStatusLabels[rr.status] || rr.status}</Tag>
              </Descriptions.Item>
              <Descriptions.Item label="描述" span={2}>{rr.description || '-'}</Descriptions.Item>
              <Descriptions.Item label="报价修理费">{yuan(rr.quote_repair_cents)}</Descriptions.Item>
              <Descriptions.Item label="物流费预估">{yuan(rr.quote_logistics_cents)}</Descriptions.Item>
              <Descriptions.Item label="加价后修理费">{rr.adjusted_quote_cents == null ? '-' : yuan(rr.adjusted_quote_cents)}</Descriptions.Item>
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
                  children: fees.length === 0 ? '-' : fees.map(f => (
                    <div key={f.id}>第 {f.leg} 段：{yuan(f.amount_cents)}（{f.filled_by ? f.filled_by.slice(0, 8) : '-'}）</div>
                  )),
                },
                {
                  key: 'timeline', label: '状态时间线',
                  children: timeline.length === 0 ? '-' : timeline.map(t => (
                    <div key={t.id}>
                      [{t.created_at ? formatBeijingDateTimeShort(t.created_at) : '-'}]{' '}
                      {svcTimelineLabels[t.record_type] || t.record_type}
                      {t.comment ? ` — ${t.comment}` : ''}
                    </div>
                  )),
                },
                {
                  key: 'payments', label: '支付汇总',
                  children: payments
                    ? `已付 ${yuan(payments.made_cents)}` +
                      (payments.refund_cents > 0 ? ` ｜ 已退 ${yuan(payments.refund_cents)}` : '') +
                      (payments.pending_shortfall_cents > 0 ? ` ｜ 待补缴 ${yuan(payments.pending_shortfall_cents)}` : '')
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
      {/* #2229：转派（网点管理员·询价阶段·原因必填留痕） */}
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
          options={reassignTechs.map(t => ({ value: t.id, label: t.name || t.id }))}
        />
        <Input.TextArea
          value={reassignReason}
          onChange={e => setReassignReason(e.target.value)}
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
