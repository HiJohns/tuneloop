import { useEffect, useState } from 'react'
import { useNavigate, useParams } from 'react-router-dom'
import { Alert, Button, Card, Descriptions, Skeleton, Space, Tag } from 'antd'
import api from '../services/api'
import { formatCents } from '../utils/money'
import { formatBeijingDate, formatBeijingDateTimeShort } from '../utils/date'
import { PC_ORDER_STATUS_MAP, PC_ORDER_NEXT_STEP_MAP } from '../utils/orderStatus'

const AGREEMENT_STATUS_TEXT = {
  not_uploaded: '待上传',
  pending_review: '待审核',
  approved: '已通过',
  rejected: '已驳回',
  not_required: '无需签署',
}

const CREDIT_STATE_TEXT = {
  pending: '待评测',
  approved: '已通过',
  rejected: '已拒绝',
  expired: '已过期',
}

const DAMAGE_STATUS_TEXT = {
  pending: '待回应',
  agreed: '已接受',
  appealed: '申诉中',
  completed: '已完成',
}

const PAY_METHOD_TEXT = {
  jsapi: '微信支付',
  native: '扫码支付',
  waived: '优惠码免付',
  mock: '测试支付',
}

function bjTodayStr() {
  return new Date(Date.now() + 8 * 3600000).toISOString().slice(0, 10)
}

function formatDeliveryAddress(raw) {
  if (!raw) return ''
  try {
    const obj = JSON.parse(raw)
    if (typeof obj === 'string') return obj
    if (typeof obj === 'object' && obj !== null) {
      if (obj.street) {
        return [obj.street, obj.phone ? `电话:${obj.phone}` : ''].filter(Boolean).join(' ')
      }
      const parts = [obj.province, obj.city, obj.district, obj.detail].filter(Boolean)
      const prefix = [obj.recipient_name, obj.phone].filter(Boolean).join(' ')
      return [prefix, parts.join('')].filter(Boolean).join(' ')
    }
    return raw
  } catch (err) {
    return raw
  }
}

function formatPayMethod(method) {
  if (!method) return '支付'
  return PAY_METHOD_TEXT[method] || method
}

async function fetchAllOrderLogs(orderId) {
  const pageSize = 100
  let page = 1
  let collected = []
  let total = 0
  for (let i = 0; i < 100; i += 1) {
    const res = await api.get(`/orders/${orderId}/logs`, { params: { page, pageSize } })
    if (!res || res.code !== 20000) break
    const pageLogs = (res.data && res.data.logs) || []
    collected = collected.concat(pageLogs)
    total = Number((res.data && res.data.total) || 0)
    if (collected.length >= total || pageLogs.length === 0) break
    page += 1
  }
  return collected
}

function renderLogDetail(detail) {
  if (detail === null || detail === undefined || detail === '') return null
  if (typeof detail === 'string') {
    return <div style={{ marginTop: 4, fontSize: 12, color: '#666' }}>{detail}</div>
  }
  if (typeof detail !== 'object') {
    return <div style={{ marginTop: 4, fontSize: 12, color: '#666' }}>{String(detail)}</div>
  }
  const handled = new Set(['items', 'reason_text', 'total_before_cents', 'total_after_cents'])
  const rest = {}
  Object.keys(detail).forEach((key) => {
    if (!handled.has(key)) rest[key] = detail[key]
  })
  const hasTotal = detail.total_before_cents !== undefined || detail.total_after_cents !== undefined
  return (
    <div style={{ marginTop: 4, fontSize: 12, color: '#666', lineHeight: '18px' }}>
      {detail.reason_text && <div>原因：{detail.reason_text}</div>}
      {Array.isArray(detail.items) && detail.items.map((item, idx) => (
        <div key={idx}>
          {item.label}：¥{formatCents(item.before_cents)} → ¥{formatCents(item.after_cents)}
        </div>
      ))}
      {hasTotal && (
        <div>合计：¥{formatCents(detail.total_before_cents)} → ¥{formatCents(detail.total_after_cents)}</div>
      )}
      {Object.keys(rest).length > 0 && <div>{JSON.stringify(rest)}</div>}
    </div>
  )
}

export default function OrderDetail() {
  const { id } = useParams()
  const navigate = useNavigate()
  const [order, setOrder] = useState(null)
  const [instrument, setInstrument] = useState(null)
  const [agreement, setAgreement] = useState(null)
  const [logs, setLogs] = useState([])
  const [loading, setLoading] = useState(true)
  const [notFound, setNotFound] = useState(false)
  const [loadError, setLoadError] = useState('')

  useEffect(() => {
    if (!id) {
      setLoading(false)
      setNotFound(true)
      return undefined
    }
    let cancelled = false
    const load = async () => {
      setLoading(true)
      setNotFound(false)
      setLoadError('')
      try {
        const res = await api.get(`/orders/${id}`)
        if (cancelled) return
        if (res && res.code === 20000 && res.data) {
          setOrder(res.data)
          try {
            const allLogs = await fetchAllOrderLogs(id)
            if (!cancelled) setLogs(allLogs)
          } catch (logErr) {
            console.error('[OrderDetail] fetch logs failed:', logErr)
          }
        } else {
          setNotFound(true)
        }
      } catch (err) {
        if (cancelled) return
        const status = (err && (err.status || (err.response && err.response.status))) || 0
        if (status === 404 || (err && err.code === 40400)) {
          setNotFound(true)
        } else {
          setLoadError('订单加载失败，请稍后重试')
        }
      } finally {
        if (!cancelled) setLoading(false)
      }
    }
    load()
    return () => { cancelled = true }
  }, [id])

  useEffect(() => {
    if (!order || !order.instrument_id) return undefined
    let cancelled = false
    api.get(`/public/instruments/${order.instrument_id}`)
      .then((res) => {
        if (!cancelled && res && res.code === 20000 && res.data) setInstrument(res.data)
      })
      .catch(() => {})
    return () => { cancelled = true }
  }, [order])

  useEffect(() => {
    if (!id) return undefined
    let cancelled = false
    api.get(`/orders/${id}/agreement`)
      .then((res) => {
        if (!cancelled && res && res.code === 20000 && res.data) setAgreement(res.data)
      })
      .catch(() => {})
    return () => { cancelled = true }
  }, [id])

  if (loading) {
    return (
      <Card title="订单详情" style={{ margin: 24 }}>
        <Skeleton active />
      </Card>
    )
  }

  if (notFound) {
    return (
      <Card title="订单详情" style={{ margin: 24 }}>
        <Alert type="warning" showIcon message="订单不存在或无权查看" />
        <Button style={{ marginTop: 16 }} onClick={() => navigate('/orders')}>返回订单列表</Button>
      </Card>
    )
  }

  if (loadError || !order) {
    return (
      <Card title="订单详情" style={{ margin: 24 }}>
        <Alert type="error" showIcon message={loadError || '订单加载失败，请稍后重试'} />
        <Button style={{ marginTop: 16 }} onClick={() => navigate('/orders')}>返回订单列表</Button>
      </Card>
    )
  }

  const status = order.status || ''
  const statusMeta = PC_ORDER_STATUS_MAP[status] || { color: 'default', text: status || '-' }
  const nextStep = PC_ORDER_NEXT_STEP_MAP[status] || ''
  const bjToday = bjTodayStr()
  const endDay = order.end_date ? String(order.end_date).slice(0, 10) : ''
  const isOverdue = (status === 'in_lease' || status === 'expired') && endDay && endDay < bjToday
  const overdueFee = order.fee_detail && order.fee_detail.payable_block && order.fee_detail.payable_block.overdue_fee

  const inst = instrument || {}
  const instrumentSN = inst.sn || order.instrument_sn || '-'
  const instrumentCategory = inst.category_name || order.instrument_category || '-'
  const instrumentLevel = inst.level_name || order.level || '-'
  const merchantName = inst.tenant_name || order.merchant_name || '-'
  const siteName = inst.site_name || '-'
  const coverImage = inst.cover_image || inst.poster || inst.thumbnail || ''

  const settlement = order.settlement
  const refundStatusText = (() => {
    if (!settlement || !settlement.refund_status) return ''
    if (settlement.refund_status === 'completed') {
      return Number(settlement.cash_refundable) > 0 || Number(settlement.prepaid_refunded) > 0 || Number(settlement.gift_points_refunded) > 0
        ? '已退款'
        : '无需退款'
    }
    if (settlement.refund_status === 'pending' && Number(settlement.payable_shortfall) > 0) return '待补缴'
    if (settlement.refund_status === 'pending') return '处理中'
    return settlement.refund_status
  })()

  return (
    <div style={{ margin: 24 }}>
      <Space style={{ marginBottom: 16 }}>
        <Button onClick={() => navigate(-1)}>返回</Button>
        <Button type="link" onClick={() => navigate('/orders')}>订单列表</Button>
      </Space>

      <Card
        title={`订单详情 ${order.order_no || order.id || id}`}
        extra={<Tag color={statusMeta.color}>{statusMeta.text}</Tag>}
        style={{ marginBottom: 16 }}
      >
        <Descriptions column={2} size="small">
          <Descriptions.Item label="订单号">{order.order_no || order.id || id}</Descriptions.Item>
          <Descriptions.Item label="状态">{statusMeta.text}</Descriptions.Item>
          <Descriptions.Item label="下一步提示">{nextStep || '-'}</Descriptions.Item>
          <Descriptions.Item label="下单时间">{formatBeijingDateTimeShort(order.created_at)}</Descriptions.Item>
          <Descriptions.Item label="支付时间">{order.paid_at ? formatBeijingDateTimeShort(order.paid_at) : '-'}</Descriptions.Item>
        </Descriptions>
      </Card>

      {isOverdue && (
        <Alert
          type="error"
          showIcon
          style={{ marginBottom: 16 }}
          message="租约已超期"
          description={`超期 ${overdueFee && overdueFee.days !== undefined ? overdueFee.days : 0} 天 · 累计逾期费 ¥${formatCents(overdueFee && overdueFee.amount)}`}
        />
      )}

      <Card title="乐器信息" style={{ marginBottom: 16 }}>
        <Space align="start" size={16}>
          {coverImage && (
            <img src={coverImage} alt="乐器封面" style={{ width: 120, height: 90, objectFit: 'cover' }} />
          )}
          <Descriptions column={1} size="small">
            <Descriptions.Item label="SN">{instrumentSN}</Descriptions.Item>
            <Descriptions.Item label="名称">{inst.name || order.instrument_name || '-'}</Descriptions.Item>
            <Descriptions.Item label="类别">{instrumentCategory}</Descriptions.Item>
            <Descriptions.Item label="级别">{instrumentLevel}</Descriptions.Item>
            <Descriptions.Item label="商户">{merchantName}</Descriptions.Item>
            <Descriptions.Item label="网点">{siteName}</Descriptions.Item>
          </Descriptions>
        </Space>
      </Card>

      <Card title="客户信息" style={{ marginBottom: 16 }}>
        <Descriptions column={2} size="small">
          <Descriptions.Item label="姓名">{order.user_name || '-'}</Descriptions.Item>
          <Descriptions.Item label="手机">{order.user_phone || '-'}</Descriptions.Item>
          <Descriptions.Item label="邮箱">{order.user_email || '-'}</Descriptions.Item>
          <Descriptions.Item label="核身状态">{order.user_id_verify_status || '-'}</Descriptions.Item>
          <Descriptions.Item label="收货地址" span={2}>{formatDeliveryAddress(order.delivery_address) || '-'}</Descriptions.Item>
          {order.transit_info && (
            <Descriptions.Item label="中转网点" span={2}>
              {order.merchant_name || '合作商户'}
              {order.transit_info.contact ? ` · ${order.transit_info.contact}` : ''}
              {order.transit_info.phone ? ` · ${order.transit_info.phone}` : ''}
              {order.transit_info.address ? ` · ${order.transit_info.address}` : ''}
            </Descriptions.Item>
          )}
        </Descriptions>
      </Card>

      <Card title="租期信息" style={{ marginBottom: 16 }}>
        <Descriptions column={2} size="small">
          <Descriptions.Item label="租期">{order.lease_term !== undefined ? `${order.lease_term} 个月` : '-'}</Descriptions.Item>
          <Descriptions.Item label="实际租期天数">{order.actual_rent_days !== undefined ? `${order.actual_rent_days} 天` : '-'}</Descriptions.Item>
          <Descriptions.Item label="起始日期">{order.start_date ? formatBeijingDate(order.start_date) : '-'}</Descriptions.Item>
          <Descriptions.Item label="结束日期">{order.end_date ? formatBeijingDate(order.end_date) : '-'}</Descriptions.Item>
          <Descriptions.Item label="到货时间">{order.delivered_at ? formatBeijingDateTimeShort(order.delivered_at) : '-'}</Descriptions.Item>
          <Descriptions.Item label="归还时间">{order.returned_at ? formatBeijingDateTimeShort(order.returned_at) : '-'}</Descriptions.Item>
        </Descriptions>
      </Card>

      <Card title="金额明细" style={{ marginBottom: 16 }}>
        {order.fee_detail && (
          <>
            <h4>实付部分</h4>
            <Descriptions column={1} size="small">
              <Descriptions.Item label="合同租金">
                ¥{formatCents(order.fee_detail.paid_block && order.fee_detail.paid_block.contract_rent && order.fee_detail.paid_block.contract_rent.amount)}
                {order.fee_detail.paid_block && order.fee_detail.paid_block.contract_rent && order.fee_detail.paid_block.contract_rent.date
                  ? `（${formatBeijingDate(order.fee_detail.paid_block.contract_rent.date)}）`
                  : ''}
              </Descriptions.Item>
              {((order.fee_detail.paid_block && order.fee_detail.paid_block.contract_rent && order.fee_detail.paid_block.contract_rent.tiers) || []).map((tier, idx) => (
                <Descriptions.Item key={`ct-${idx}`} label={`第${tier.tier}阶梯`}>
                  ¥{formatCents(tier.rate)}/天 × {tier.days}天 = ¥{formatCents(tier.subtotal)}
                </Descriptions.Item>
              ))}
              {Number(order.fee_detail.paid_block && order.fee_detail.paid_block.contract_rent && order.fee_detail.paid_block.contract_rent.discount_amount) > 0 && (
                <Descriptions.Item label="优惠券抵扣">−¥{formatCents(order.fee_detail.paid_block.contract_rent.discount_amount)}</Descriptions.Item>
              )}
              <Descriptions.Item label="押金">
                {Number(order.fee_detail.paid_block && order.fee_detail.paid_block.deposit && order.fee_detail.paid_block.deposit.amount) === 0
                  ? '免押金'
                  : `¥${formatCents(order.fee_detail.paid_block && order.fee_detail.paid_block.deposit && order.fee_detail.paid_block.deposit.amount)}`}
              </Descriptions.Item>
              {((order.fee_detail.paid_block && order.fee_detail.paid_block.renewals) || []).map((renewal, idx) => (
                <Descriptions.Item key={`ren-${idx}`} label="续费">
                  ¥{formatCents(renewal.amount)}
                </Descriptions.Item>
              ))}
              <Descriptions.Item label="合计实付">¥{formatCents(order.fee_detail.paid_block && order.fee_detail.paid_block.subtotal)}</Descriptions.Item>
            </Descriptions>

            <h4 style={{ marginTop: 16 }}>应付部分</h4>
            <Descriptions column={1} size="small">
              <Descriptions.Item label="实际租金">¥{formatCents(order.fee_detail.payable_block && order.fee_detail.payable_block.actual_rent && order.fee_detail.payable_block.actual_rent.amount)}</Descriptions.Item>
              {((order.fee_detail.payable_block && order.fee_detail.payable_block.actual_rent && order.fee_detail.payable_block.actual_rent.tiers) || []).map((tier, idx) => (
                <Descriptions.Item key={`pt-${idx}`} label={`第${tier.tier}阶梯`}>
                  ¥{formatCents(tier.rate)}/天 × {tier.days}天 = ¥{formatCents(tier.subtotal)}
                </Descriptions.Item>
              ))}
              {Number(order.fee_detail.payable_block && order.fee_detail.payable_block.discount_amount) > 0 && (
                <Descriptions.Item label="优惠券抵扣">−¥{formatCents(order.fee_detail.payable_block.discount_amount)}</Descriptions.Item>
              )}
              {Number(order.fee_detail.payable_block && order.fee_detail.payable_block.overdue_fee && order.fee_detail.payable_block.overdue_fee.amount) > 0 && (
                <Descriptions.Item label="逾期费">
                  ¥{formatCents(order.fee_detail.payable_block.overdue_fee.amount)}
                  {Number(order.fee_detail.payable_block.overdue_fee.days) > 0 ? `（${order.fee_detail.payable_block.overdue_fee.days}天）` : ''}
                </Descriptions.Item>
              )}
              {Number(order.fee_detail.payable_block && order.fee_detail.payable_block.shipping_fee && order.fee_detail.payable_block.shipping_fee.amount) > 0 && (
                <Descriptions.Item label="物流费">¥{formatCents(order.fee_detail.payable_block.shipping_fee.amount)}</Descriptions.Item>
              )}
              {Number(order.logistics_fee_total) > 0 && (
                <Descriptions.Item label="物流费（含各段）">¥{formatCents(order.logistics_fee_total)}</Descriptions.Item>
              )}
              <Descriptions.Item label="实际应付">¥{formatCents(order.fee_detail.payable_block && order.fee_detail.payable_block.subtotal)}</Descriptions.Item>
              {order.fee_detail.segment_model && Number(order.fee_detail.discounted_due) > 0 && (
                <Descriptions.Item label="（折后）应付">¥{formatCents(order.fee_detail.discounted_due)}</Descriptions.Item>
              )}
            </Descriptions>

            <h4 style={{ marginTop: 16 }}>净额</h4>
            <Descriptions column={1} size="small">
              {order.fee_detail.net_block && order.fee_detail.net_block.direction && order.fee_detail.net_block.direction !== 'none' && (
                <Descriptions.Item label={order.fee_detail.net_block.direction === 'refund' ? '应退款' : '应补缴'}>
                  ¥{formatCents(order.fee_detail.net_block.amount)}
                </Descriptions.Item>
              )}
            </Descriptions>
          </>
        )}

        {settlement && (
          <Descriptions column={2} size="small" style={{ marginTop: 16 }}>
            {settlement.refund_method && <Descriptions.Item label="退款方式">{settlement.refund_method}</Descriptions.Item>}
            {settlement.refund_status && <Descriptions.Item label="退款状态">{refundStatusText}</Descriptions.Item>}
            {Number(settlement.payable_shortfall) > 0 && (
              <Descriptions.Item label="需补缴">¥{formatCents(settlement.payable_shortfall)}</Descriptions.Item>
            )}
          </Descriptions>
        )}

        {['completed', 'returned'].includes(order.status) && ((order.payment_records || []).length > 0 || (order.refund_records || []).length > 0) && (
          <div style={{ marginTop: 16 }}>
            <h4>收支明细</h4>
            {(order.payment_records || []).map((record) => (
              <div key={record.id}>
                {record.method === 'waived' ? '优惠券抵扣' : formatPayMethod(record.method)} · ¥{formatCents(record.amount)} · {formatBeijingDateTimeShort(record.created_at)}
              </div>
            ))}
            {(order.refund_records || []).map((record) => (
              <div key={record.id}>
                退款{record.method ? `（${record.method}）` : ''} · ¥{formatCents(record.amount)} · {formatBeijingDateTimeShort(record.created_at)}
              </div>
            ))}
          </div>
        )}
      </Card>

      <Card title="履约信息" style={{ marginBottom: 16 }}>
        {order.damage && (
          <div style={{ marginBottom: 16 }}>
            <h4>定损信息</h4>
            <Descriptions column={1} size="small">
              <Descriptions.Item label="定损金额">¥{formatCents(order.damage.damage_amount)}</Descriptions.Item>
              <Descriptions.Item label="定损说明">{order.damage.description || '-'}</Descriptions.Item>
              <Descriptions.Item label="定损状态">{DAMAGE_STATUS_TEXT[order.damage.status] || order.damage.status || '-'}</Descriptions.Item>
            </Descriptions>
            {(order.damage.photos || []).length > 0 && (
              <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginTop: 8 }}>
                {(order.damage.photos || []).map((photo, idx) => (
                  <img key={idx} src={photo} alt="定损照片" style={{ width: 72, height: 72, objectFit: 'cover' }} />
                ))}
              </div>
            )}
          </div>
        )}

        {order.deposit_waived && (
          <div style={{ marginBottom: 16 }}>
            <h4>担保人信息</h4>
            {(order.guarantors || []).map((guarantor, idx) => (
              <div key={guarantor.id || idx}>
                {guarantor.name} · {guarantor.phone}
                {guarantor.company || guarantor.title ? ` · ${[guarantor.company, guarantor.title].filter(Boolean).join(' / ')}` : ''}
                {guarantor.address ? ` · ${guarantor.address}` : ''}
              </div>
            ))}
            {order.recommendation_letter && (
              <a href={order.recommendation_letter} target="_blank" rel="noreferrer">查看推荐信</a>
            )}
          </div>
        )}

        {agreement && agreement.required && (
          <div style={{ marginBottom: 16 }}>
            <h4>担保协议</h4>
            <Tag>{AGREEMENT_STATUS_TEXT[agreement.status] || agreement.status}</Tag>
            <div style={{ marginTop: 4 }}>{agreement.message}</div>
            {agreement.status === 'rejected' && agreement.agreement && agreement.agreement.reject_reason && (
              <div style={{ color: '#dc2626' }}>驳回原因：{agreement.agreement.reject_reason}</div>
            )}
          </div>
        )}

        {(order.deposit_credit_path === 'payscore' || order.credit_state) && (
          <div style={{ marginBottom: 16 }}>
            <h4>信用免押</h4>
            <Descriptions column={1} size="small">
              <Descriptions.Item label="信用通道">{order.deposit_credit_path === 'payscore' ? '微信支付分' : (order.deposit_credit_path || '-')}</Descriptions.Item>
              <Descriptions.Item label="信用状态">{CREDIT_STATE_TEXT[order.credit_state] || order.credit_state || '-'}</Descriptions.Item>
            </Descriptions>
          </div>
        )}

        <div>
          <h4>发票</h4>
          {order.invoice_applied
            ? <div>已申请发票{order.invoice_applied_at ? `（${formatBeijingDateTimeShort(order.invoice_applied_at)}）` : ''}</div>
            : <div>未申请发票</div>}
        </div>
      </Card>

      <Card title="订单日志">
        {logs.length === 0 && <div style={{ color: '#999' }}>暂无日志</div>}
        {logs.map((log, idx) => (
          <div key={idx} style={{ marginBottom: 12 }}>
            <div style={{ fontWeight: 600 }}>{log.event_label || log.event}</div>
            <div style={{ color: '#999', fontSize: 12 }}>
              {formatBeijingDateTimeShort(log.time || log.created_at)}
              {log.operator ? ` · ${log.operator === 'system' ? '系统' : log.operator}` : ''}
            </div>
            {renderLogDetail(log.detail)}
          </div>
        ))}
      </Card>
    </div>
  )
}
