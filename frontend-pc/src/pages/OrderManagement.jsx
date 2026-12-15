import { useState, useEffect } from 'react'
import { useNavigate } from 'react-router-dom'
import { Table, Card, Tag, Input, Select, Space, Spin, Button, Modal, message, DatePicker } from 'antd'
import dayjs from 'dayjs'
import api from '../services/api'
import { formatBeijingDate } from '../utils/date'
import { PC_ORDER_STATUS_MAP } from '../utils/orderStatus'

const formatMD = formatBeijingDate

const NOT_STARTED = ['reserved', 'paid', 'in_transit', 'shipped']
const NOT_RETURNED = ['reserved', 'paid', 'in_transit', 'shipped', 'in_lease']

const calcDays = (r) => {
  if (!r.delivered_at) return '-'
  const start = new Date(r.delivered_at)
  if (isNaN(start.getTime())) return '-'
  const end = r.returned_at ? new Date(r.returned_at) : new Date()
  if (isNaN(end.getTime())) return '-'
  const diff = Math.round((end - start) / (1000 * 60 * 60 * 24)) + 1
  return `${diff}天`
}

export default function OrderManagement() {
  const navigate = useNavigate()
  const [orders, setOrders] = useState([])
  const [loading, setLoading] = useState(true)
  const [total, setTotal] = useState(0)
  // #3515: restore sn/page from URL so reload and detail-page back navigation keep filters.
  const [page, setPage] = useState(() => {
    const p = parseInt(new URLSearchParams(window.location.search).get('page') || '1', 10)
    return Number.isFinite(p) && p >= 1 ? p : 1
  })
  // #2009: 支持 /orders?status=&lease_end_date_eq= 预置（仪表盘「生效租约/今日到期」联动）
  const [statusFilter, setStatusFilter] = useState(() => new URLSearchParams(window.location.search).get('status') || '')
  const [leaseEndDateEq] = useState(() => new URLSearchParams(window.location.search).get('lease_end_date_eq') || '')
  const [snSearch, setSnSearch] = useState(() => new URLSearchParams(window.location.search).get('sn') || '')
  // #1971：支持 /orders?start_date=&end_date= 预置（仪表盘「今日新订单」联动）
  const [dateRange, setDateRange] = useState(() => {
    const sp = new URLSearchParams(window.location.search)
    const f = sp.get('start_date'); const t = sp.get('end_date')
    return f && t ? [dayjs(f), dayjs(t)] : null
  })
  const [debugMode, setDebugMode] = useState(false)
  const [debugModal, setDebugModal] = useState({ open: false, order: null, status: '', deliveredAt: null, returnedAt: null })
  const [debugSaving, setDebugSaving] = useState(false)

  useEffect(() => { api.get('/config').then(r => { if (r.code === 20000 && r.data?.debug_mode) setDebugMode(true) }).catch(() => {}) }, [])

  useEffect(() => { fetchOrders() }, [page, statusFilter, snSearch, dateRange])

  // #3515: keep list filter state in URL query so returning from /orders/:id preserves it.
  useEffect(() => {
    const params = new URLSearchParams(window.location.search)
    if (statusFilter) params.set('status', statusFilter); else params.delete('status')
    if (snSearch) params.set('sn', snSearch); else params.delete('sn')
    if (dateRange && dateRange[0] && dateRange[1]) {
      params.set('start_date', dateRange[0].format('YYYY-MM-DD'))
      params.set('end_date', dateRange[1].format('YYYY-MM-DD'))
    } else {
      params.delete('start_date')
      params.delete('end_date')
    }
    if (page > 1) params.set('page', String(page)); else params.delete('page')
    const qs = params.toString()
    const next = `${window.location.pathname}${qs ? '?' + qs : ''}`
    window.history.replaceState({}, '', next)
  }, [statusFilter, snSearch, dateRange, page])

  const fetchOrders = async () => {
    setLoading(true)
    try {
      const params = { page, pageSize: 20 }
      if (statusFilter) params.status = statusFilter
      if (leaseEndDateEq) params.lease_end_date_eq = leaseEndDateEq
      if (snSearch) params.sn = snSearch
      if (dateRange && dateRange[0] && dateRange[1]) {
        params.start_date = dateRange[0].format('YYYY-MM-DD')
        params.end_date = dateRange[1].format('YYYY-MM-DD')
      }
      const res = await api.get('/merchant/orders', { params })
      if (res.code === 20000) {
        setOrders(res.data.list)
        setTotal(res.data.total)
      }
    } catch (e) {
      console.error('[OrderManagement] fetchOrders failed:', e)
      message.error('订单加载失败，请刷新页面重试')
    }
    setLoading(false)
  }

  const columns = [
    { title: '订单号', dataIndex: 'id', key: 'id', width: 140, render: (id, r) => (
      <Button type="link" style={{ padding: 0 }} onClick={(e) => { e.stopPropagation(); navigate(`/orders/${id}`) }}>
        {r.order_no || (id ? id.slice(0, 8) + '...' : '-')}
      </Button>
    )},
    { title: 'SN', dataIndex: 'instrument_sn', key: 'instrument_sn', width: 100 },
    { title: '状态', dataIndex: 'status', key: 'status', width: 80, render: (s) => {
      const m = PC_ORDER_STATUS_MAP[s] || { color: 'default', text: s }
      return <Tag color={m.color}>{m.text}</Tag>
    }},
    { title: '下单时间', dataIndex: 'created_at', key: 'created_at', width: 80, render: (v) => v ? formatMD(v) : '-' },
    { title: '租期起始', key: 'delivered_at', width: 80, render: (_, r) => r.delivered_at ? formatMD(r.delivered_at) : '-' },
    { title: '预计归还', key: 'end_date', width: 80, render: (_, r) => formatMD(r.end_date) },
    { title: '租期结束', key: 'returned_at', width: 80, render: (_, r) => r.returned_at ? formatMD(r.returned_at) : '-' },
    { title: '租赁天数', key: 'days', width: 70, render: (_, r) => calcDays(r) },
    { title: '租赁人', dataIndex: 'user_name', key: 'user_name', width: 100, render: (v) => v || '-' },
    ...(debugMode ? [{
      title: '操作', key: 'action', width: 80, render: (_, r) => (
        <Button size="small" onClick={(e) => {
          e.stopPropagation()
          setDebugModal({
            open: true, order: r, status: r.status,
            deliveredAt: r.delivered_at ? dayjs(r.delivered_at) : null,
            returnedAt: r.returned_at ? dayjs(r.returned_at) : null,
          })
        }}>调试</Button>
      )
    }] : []),
  ]

  return (
    <Card title="订单管理" style={{ margin: 24 }}>
      <Space style={{ marginBottom: 16 }}>
        <Select
          placeholder="筛选状态" allowClear style={{ width: 140 }}
          onChange={v => { setStatusFilter(v || ''); setPage(1) }}
          options={Object.entries(PC_ORDER_STATUS_MAP).map(([k, v]) => ({ value: k, label: v.text }))}
        />
        <Input.Search
          placeholder="搜索 SN" style={{ width: 200 }} defaultValue={snSearch}
          onSearch={v => { setSnSearch(v); setPage(1) }}
        />
        <DatePicker.RangePicker
          value={dateRange}
          onChange={(v) => { setDateRange(v); setPage(1) }}
        />
      </Space>
      <Spin spinning={loading}>
        <Table
          dataSource={orders} columns={columns} rowKey="id"
          onRow={(record) => ({
            onClick: () => navigate(`/orders/${record.id}`),
            style: { cursor: 'pointer' },
          })}
          pagination={{ current: page, total, pageSize: 20, onChange: setPage }}
          scroll={{ x: 800 }}
        />
      </Spin>
      <Modal title="调试订单" open={debugModal.open} onCancel={() => setDebugModal(p => ({ ...p, open: false }))}
        footer={[
          <Button key="clear-start" danger onClick={async () => {
            setDebugSaving(true)
            try {
              const res = await api.put(`/orders/${debugModal.order.id}/admin-update?clear_delivered=1&clear_returned=1`, {
                status: shippedStatus(debugModal.order.status),
              })
              if (res.code === 20000) { message.success('已清除起始日'); setDebugModal(p => ({ ...p, deliveredAt: null, returnedAt: null })); fetchOrders() }
              else message.error(res.message || '清除失败')
            } catch { message.error('清除失败') }
            setDebugSaving(false)
          }}>清除起始日</Button>,
          <Button key="clear-end" onClick={async () => {
            setDebugSaving(true)
            try {
              const res = await api.put(`/orders/${debugModal.order.id}/admin-update?clear_returned=1`, {
                status: 'in_lease',
              })
              if (res.code === 20000) { message.success('已清除归还日'); setDebugModal(p => ({ ...p, returnedAt: null })); fetchOrders() }
              else message.error(res.message || '清除失败')
            } catch { message.error('清除失败') }
            setDebugSaving(false)
          }}>清除归还日</Button>,
          <Button key="save" type="primary" loading={debugSaving} onClick={async () => {
            setDebugSaving(true)
            try {
              const body = { status: debugModal.status }
              const params = new URLSearchParams()
              if (debugModal.deliveredAt) {
                body.delivered_at = debugModal.deliveredAt.format('YYYY-MM-DD')
              } else {
                params.set('clear_delivered', '1')
              }
              if (debugModal.returnedAt) {
                body.returned_at = debugModal.returnedAt.format('YYYY-MM-DD')
              } else {
                params.set('clear_returned', '1')
              }
              const qs = params.toString()
              const url = `/orders/${debugModal.order.id}/admin-update${qs ? '?' + qs : ''}`
              const res = await api.put(url, body)
              if (res.code === 20000) { message.success('已保存'); setDebugModal(p => ({ ...p, open: false })); fetchOrders() }
              else message.error(res.message || '保存失败')
            } catch (err) { message.error('保存失败') }
            setDebugSaving(false)
          }}>保存</Button>,
        ]}>
        <div style={{ marginBottom: 12 }}>
          <div style={{ marginBottom: 4, fontSize: 12, color: '#888' }}>订单状态</div>
          <Select value={debugModal.status} onChange={v => setDebugModal(p => ({ ...p, status: v }))} style={{ width: '100%' }}>
            {Object.entries(PC_ORDER_STATUS_MAP).map(([k, v]) => (
              <Select.Option key={k} value={k}>{v.text}</Select.Option>
            ))}
          </Select>
        </div>
        <div style={{ marginBottom: 12 }}>
          <div style={{ marginBottom: 4, fontSize: 12, color: '#888' }}>到货日（起始）</div>
          <DatePicker value={debugModal.deliveredAt} onChange={d => setDebugModal(p => ({ ...p, deliveredAt: d }))} style={{ width: '100%' }} placeholder="选择日期/留空清除" />
        </div>
        <div style={{ marginBottom: 12 }}>
          <div style={{ marginBottom: 4, fontSize: 12, color: '#888' }}>归还日（结束）</div>
          <DatePicker value={debugModal.returnedAt} onChange={d => setDebugModal(p => ({ ...p, returnedAt: d }))} style={{ width: '100%' }} placeholder="选择日期/留空清除" />
        </div>
      </Modal>
    </Card>
  )
}

function shippedStatus(status) {
  const idx = ['reserved', 'paid', 'pending_shipment', 'in_transit', 'shipped'].indexOf(status)
  return idx >= 0 ? 'shipped' : status
}
