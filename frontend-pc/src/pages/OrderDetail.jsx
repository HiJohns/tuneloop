import { Fragment, useEffect, useState } from 'react'
import { useNavigate, useParams } from 'react-router-dom'
import { Alert, Button, Card, Descriptions, Input, InputNumber, Modal, Select, Skeleton, Space, Tag, message } from 'antd'
import api from '../services/api'
import { userFacingErrorMessage } from '../services/apiError'
import { formatCents } from '../utils/money'
import {
  AMOUNT_INPUT_INVALID_MESSAGE,
  AMOUNT_INPUT_MAX_YUAN,
  EMPTY_AMOUNT_FIELD_ERRORS,
  amountInputTextError,
  buildAmountEditForm,
  prefillAmountEditValues,
  validateAmountInput,
} from '../utils/orderAmountEdit'
import { formatBeijingDate, formatBeijingDateTimeShort } from '../utils/date'
import { PC_ORDER_STATUS_MAP, PC_ORDER_NEXT_STEP_MAP } from '../utils/orderStatus'
import { checkPermission, ORDER_AMOUNT_EDIT_PERMISSION } from '../config/menuPermissions'
import {
  SETTLEMENT_TEXT,
  SETTLEMENT_COLORS,
  formatMoney,
  formatPoints,
  formatPointFace,
  formatPayMethod,
  hasSettlementAccounts,
  readPaidComposition,
  readPayableComposition,
  readSplitAccounts,
  readPayableDamageCents,
  readPayableTotalCents,
  cashShortfallDetailRows,
  netCashDirectionLabel,
  settlementStatusBadge,
  refundStatusText,
  refundStatusColor,
  staffShortfallNotice,
  formatRefundMethodLabel,
  groupRefundRecords,
} from '../utils/settlementPresentation'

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

const AMOUNT_EDIT_REASON_OPTIONS = [
  { value: 'negotiation_discount', label: '协商优惠' },
  { value: 'fee_waiver', label: '费用减免' },
  { value: 'shipping_adjust', label: '物流费调整' },
  { value: 'compensation', label: '补偿' },
  { value: 'other', label: '其他' },
]

function genAmountEditRequestId() {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID()
  }
  return `amt-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`
}

function canEditOrderAmount() {
  try {
    const sysPerm = parseInt(localStorage.getItem('user_sys_perm') || '0')
    const cusPerm = parseInt(localStorage.getItem('user_cus_perm') || '0')
    const cusPermMapping = JSON.parse(localStorage.getItem('permission_mapping') || '{}')
    const userInfo = JSON.parse(localStorage.getItem('user_info') || '{}')
    return checkPermission(ORDER_AMOUNT_EDIT_PERMISSION, sysPerm, cusPerm, cusPermMapping, userInfo)
  } catch (err) {
    return false
  }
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
    try {
      return renderLogDetail(JSON.parse(detail))
    } catch (err) {
      return <div style={{ marginTop: 4, fontSize: 12, color: '#666' }}>{detail}</div>
    }
  }
  if (typeof detail !== 'object') {
    return <div style={{ marginTop: 4, fontSize: 12, color: '#666' }}>{String(detail)}</div>
  }
  const handled = new Set([
    'items', 'reason_text', 'reason_code', 'total_before_cents', 'total_after_cents',
    'operator', 'request_id',
  ])
  const rest = {}
  Object.keys(detail).forEach((key) => {
    if (!handled.has(key)) rest[key] = detail[key]
  })
  const hasTotal = detail.total_before_cents !== undefined || detail.total_after_cents !== undefined
  const operatorName = detail.operator && (detail.operator.name || detail.operator.id)
  return (
    <div style={{ marginTop: 4, fontSize: 12, color: '#666', lineHeight: '18px' }}>
      {detail.reason_text && <div>原因：{detail.reason_text}</div>}
      {operatorName && <div>操作人：{operatorName}</div>}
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
  const [refreshKey, setRefreshKey] = useState(0)
  const [editModalOpen, setEditModalOpen] = useState(false)
  const [editForm, setEditForm] = useState({ rent: null, deposit: null, shipping: null, reasonCode: 'other', reasonText: '' })
  const [editFieldErrors, setEditFieldErrors] = useState(EMPTY_AMOUNT_FIELD_ERRORS)
  const [editRequestId, setEditRequestId] = useState('')
  const [editSubmitting, setEditSubmitting] = useState(false)
  const [editError, setEditError] = useState('')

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
        } else if (res && res.code === 40400) {
          setNotFound(true)
        } else {
          setOrder(null)
          setLoadError((res && res.message) || '订单加载失败，请稍后重试')
        }
      } catch (err) {
        if (cancelled) return
        const status = (err && (err.status || (err.response && err.response.status))) || 0
        if (status === 404 || (err && err.code === 40400)) {
          setNotFound(true)
        } else {
          setLoadError(userFacingErrorMessage(err, '订单加载失败，请稍后重试'))
        }
      } finally {
        if (!cancelled) setLoading(false)
      }
    }
    load()
    return () => { cancelled = true }
  }, [id, refreshKey])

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

  const beforeRentCents = Number((order && order.pricing_breakdown && order.pricing_breakdown.total_amount) ?? (order && order.monthly_rent) ?? 0)
  const beforeDepositCents = Number((order && order.deposit) ?? 0)
  const beforeShippingCents = Number((order && order.shipping_fee) ?? 0)
  const parsedRent = validateAmountInput(editForm.rent)
  const parsedDeposit = validateAmountInput(editForm.deposit)
  const parsedShipping = validateAmountInput(editForm.shipping)
  const rentInvalid = Boolean(parsedRent.error)
  const depositInvalid = Boolean(parsedDeposit.error)
  const shippingInvalid = Boolean(parsedShipping.error)
  const afterRentPreview = parsedRent.cents === null ? beforeRentCents : parsedRent.cents
  const afterDepositPreview = parsedDeposit.cents === null ? beforeDepositCents : parsedDeposit.cents
  const afterShippingPreview = parsedShipping.cents === null ? beforeShippingCents : parsedShipping.cents
  const anyPreviewInvalid = rentInvalid || depositInvalid || shippingInvalid
  const totalAfterPreview = anyPreviewInvalid
    ? null
    : afterRentPreview + afterDepositPreview + afterShippingPreview

  const openEditModal = () => {
    setEditForm({
      ...prefillAmountEditValues({
        rent: beforeRentCents,
        deposit: beforeDepositCents,
        shipping: beforeShippingCents,
      }),
      reasonCode: 'other',
      reasonText: '',
    })
    setEditFieldErrors(EMPTY_AMOUNT_FIELD_ERRORS)
    setEditRequestId(genAmountEditRequestId())
    setEditError('')
    setEditModalOpen(true)
  }

  const closeEditModal = () => {
    setEditModalOpen(false)
    setEditError('')
    setEditRequestId('')
  }

  const submitAmountEdit = async () => {
    if (!order) return
    const resolved = buildAmountEditForm(editForm, {
      rent: beforeRentCents,
      deposit: beforeDepositCents,
      shipping: beforeShippingCents,
    })
    if (Object.values(editFieldErrors).some(Boolean) || resolved.hasInvalid) {
      const msg = AMOUNT_INPUT_INVALID_MESSAGE
      setEditError(msg)
      message.error(msg)
      return
    }
    const body = {
      reason_code: editForm.reasonCode || 'other',
      reason_text: (editForm.reasonText || '').trim(),
      request_id: editRequestId || genAmountEditRequestId(),
    }
    Object.assign(body, resolved.fields)
    if (resolved.changedCount === 0) {
      const msg = '请至少填写一项要修改的金额'
      setEditError(msg)
      message.error(msg)
      return
    }
    if (!body.reason_text) {
      const msg = '请填写修改原因'
      setEditError(msg)
      message.error(msg)
      return
    }
    if (body.reason_text.length > 200) {
      const msg = '修改原因不能超过 200 个字符'
      setEditError(msg)
      message.error(msg)
      return
    }
    setEditRequestId(body.request_id)
    setEditSubmitting(true)
    setEditError('')
    try {
      const res = await api.put('/orders/' + order.id + '/amounts', body)
      if (res && res.code === 20000) {
        message.success('修改金额成功')
        setEditModalOpen(false)
        setEditForm({ rent: null, deposit: null, shipping: null, reasonCode: 'other', reasonText: '' })
        setEditFieldErrors(EMPTY_AMOUNT_FIELD_ERRORS)
        setEditRequestId('')
        setRefreshKey((v) => v + 1)
      } else {
        const msg = (res && res.message) || '修改金额失败，请稍后重试'
        setEditError(msg)
        message.error(msg)
      }
    } catch (err) {
      const msg = (err && (err.message || err.msg)) || '修改金额失败，请稍后重试'
      setEditError(msg)
      message.error(msg)
    } finally {
      setEditSubmitting(false)
    }
  }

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
        <Button autoInsertSpace={false} style={{ marginTop: 16 }} onClick={() => setRefreshKey((v) => v + 1)}>重试</Button>
        <Button style={{ marginTop: 16 }} onClick={() => navigate('/orders')}>返回订单列表</Button>
      </Card>
    )
  }

  const status = order.status || ''
  const canEditAmount = order.status === 'reserved' && canEditOrderAmount()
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
  const feeDetail = order.fee_detail
  const paidBlock = feeDetail && feeDetail.paid_block
  const payableBlock = feeDetail && feeDetail.payable_block
  const hasAccounts = hasSettlementAccounts(feeDetail)
  const paidComposition = hasAccounts ? readPaidComposition(feeDetail, settlement) : null
  const payableComposition = hasAccounts ? readPayableComposition(feeDetail) : null
  const splitAccounts = hasAccounts ? readSplitAccounts(feeDetail) : null
  const payableDamageCents = hasAccounts ? readPayableDamageCents(feeDetail) : 0
  const payableTotalCents = readPayableTotalCents(feeDetail)
  const shortfallDetailRows = hasAccounts ? cashShortfallDetailRows(feeDetail) : []
  const cashDirection = splitAccounts ? netCashDirectionLabel(splitAccounts.cash.direction) : null
  const statusBadge = settlementStatusBadge(order)
  const staffNotice = staffShortfallNotice(order)
  const refundStatusLabel = refundStatusText(settlement, order.fee_detail)
  const refundStatusColorValue = refundStatusColor(settlement, order.fee_detail)
  const refundGroups = groupRefundRecords(order.refund_records)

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

      <Card
        title="金额明细"
        style={{ marginBottom: 16 }}
        extra={canEditAmount && (
          <Button type="primary" onClick={openEditModal}>修改金额</Button>
        )}
      >
        {order.fee_detail && (
          <>
            <div data-testid="settlement-section-paid">
              <h4>{SETTLEMENT_TEXT.sections.paid}</h4>
              <Descriptions column={1} size="small">
                <Descriptions.Item label={`${SETTLEMENT_TEXT.labels.contractRent}${order.fee_detail.paid_block && order.fee_detail.paid_block.contract_rent && order.fee_detail.paid_block.contract_rent.date ? `（${formatBeijingDate(order.fee_detail.paid_block.contract_rent.date)}）` : ''}`}>
                  <span style={{ color: SETTLEMENT_COLORS.black }}>¥{formatCents(order.fee_detail.paid_block && order.fee_detail.paid_block.contract_rent && order.fee_detail.paid_block.contract_rent.amount)}</span>
                </Descriptions.Item>
                {((order.fee_detail.paid_block && order.fee_detail.paid_block.contract_rent && order.fee_detail.paid_block.contract_rent.tiers) || []).map((tier, idx) => (
                  <Descriptions.Item key={`ct-${idx}`} label={`第${tier.tier}阶梯`}>
                    <span style={{ color: SETTLEMENT_COLORS.gray }}>¥{formatCents(tier.rate)}/天 × {tier.days}天 = ¥{formatCents(tier.subtotal)}</span>
                  </Descriptions.Item>
                ))}
                {Number(order.fee_detail.paid_block && order.fee_detail.paid_block.contract_rent && order.fee_detail.paid_block.contract_rent.discount_amount) > 0 && (
                  <Descriptions.Item label={SETTLEMENT_TEXT.labels.couponDiscount}>
                    <span style={{ color: SETTLEMENT_COLORS.green }}>−¥{formatCents(order.fee_detail.paid_block.contract_rent.discount_amount)}</span>
                  </Descriptions.Item>
                )}
                <Descriptions.Item label={Number(paidBlock && paidBlock.deposit && paidBlock.deposit.amount) === 0 ? SETTLEMENT_TEXT.labels.depositWaived : SETTLEMENT_TEXT.labels.deposit}>
                  <span style={{ color: Number(paidBlock && paidBlock.deposit && paidBlock.deposit.amount) === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black }}>
                    {formatMoney(paidBlock && paidBlock.deposit && paidBlock.deposit.amount)}
                  </span>
                </Descriptions.Item>
                {((paidBlock && paidBlock.renewals) || []).map((renewal, idx) => (
                  <Fragment key={`ren-${idx}`}>
                    <Descriptions.Item label={SETTLEMENT_TEXT.labels.renewal}>
                      <span style={{ color: SETTLEMENT_COLORS.black }}>{formatMoney(renewal.amount)}</span>
                    </Descriptions.Item>
                    {(renewal.tiers || []).map((tier, tidx) => (
                      <Descriptions.Item key={`rt-${tidx}`} label={`第${tier.tier}阶梯`}>
                        <span style={{ color: SETTLEMENT_COLORS.gray }}>¥{formatCents(tier.rate)}/天 × {tier.days}天 = ¥{formatCents(tier.subtotal)}</span>
                      </Descriptions.Item>
                    ))}
                    {Number(renewal.discount_amount) > 0 && (
                      <Descriptions.Item label={SETTLEMENT_TEXT.labels.couponDiscount}>
                        <span style={{ color: SETTLEMENT_COLORS.green }}>−¥{formatCents(renewal.discount_amount)}</span>
                      </Descriptions.Item>
                    )}
                  </Fragment>
                ))}
                <Descriptions.Item label={SETTLEMENT_TEXT.labels.totalPaid}>
                  <span data-testid="amount-total-paid" style={{ color: SETTLEMENT_COLORS.black }}>
                    ¥{formatCents(order.fee_detail.paid_block && order.fee_detail.paid_block.subtotal)}
                  </span>
                </Descriptions.Item>
              </Descriptions>
              {hasAccounts && (
                <div data-testid="settlement-paid-composition">
                  <h5>{SETTLEMENT_TEXT.labels.paymentComposition}</h5>
                  <Descriptions column={1} size="small">
                    <Descriptions.Item label={SETTLEMENT_TEXT.labels.pointsUsed}>
                      <span data-testid="amount-points-used" style={{ color: paidComposition.pointsUsed === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black }}>
                        {formatPoints(paidComposition.pointsUsed)}
                        <span data-testid="amount-paid-face" style={{ color: SETTLEMENT_COLORS.gray }}>（面值 ¥{formatCents(paidComposition.pointsUsedFaceCents)}）</span>
                      </span>
                    </Descriptions.Item>
                    <Descriptions.Item label={SETTLEMENT_TEXT.labels.cashPaid}>
                      <span data-testid="amount-cash-paid" style={{ color: paidComposition.cashPaidCollectedCents === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black }}>
                        {formatMoney(paidComposition.cashPaidCollectedCents)}
                      </span>
                    </Descriptions.Item>
                    {paidComposition.prepaidUsedCents > 0 && (
                      <Descriptions.Item label={SETTLEMENT_TEXT.labels.prepaidPoints}>
                        <span data-testid="amount-prepaid-used" style={{ color: SETTLEMENT_COLORS.black }}>
                          {formatMoney(paidComposition.prepaidUsedCents)}
                        </span>
                      </Descriptions.Item>
                    )}
                  </Descriptions>
                </div>
              )}
            </div>

            <div data-testid="settlement-section-payable" style={{ marginTop: 16 }}>
              <h4>{SETTLEMENT_TEXT.sections.payable}</h4>
              <Descriptions column={1} size="small">
                <Descriptions.Item label={SETTLEMENT_TEXT.labels.actualRent}>
                  <span style={{ color: SETTLEMENT_COLORS.black }}>¥{formatCents(order.fee_detail.payable_block && order.fee_detail.payable_block.actual_rent && order.fee_detail.payable_block.actual_rent.amount)}</span>
                </Descriptions.Item>
                {((order.fee_detail.payable_block && order.fee_detail.payable_block.actual_rent && order.fee_detail.payable_block.actual_rent.tiers) || []).map((tier, idx) => (
                  <Descriptions.Item key={`pt-${idx}`} label={`第${tier.tier}阶梯`}>
                    <span style={{ color: SETTLEMENT_COLORS.gray }}>¥{formatCents(tier.rate)}/天 × {tier.days}天 = ¥{formatCents(tier.subtotal)}</span>
                  </Descriptions.Item>
                ))}
                {Number(payableBlock && payableBlock.discount_amount) > 0 && (
                  <Descriptions.Item label={SETTLEMENT_TEXT.labels.couponDiscount}>
                    <span style={{ color: SETTLEMENT_COLORS.green }}>−¥{formatCents(payableBlock.discount_amount)}</span>
                  </Descriptions.Item>
                )}
                {Number(payableBlock && payableBlock.overdue_fee && payableBlock.overdue_fee.amount) > 0 && (
                  <Descriptions.Item label={`${SETTLEMENT_TEXT.labels.overdueFee}${Number(payableBlock.overdue_fee.days) > 0 ? `（${payableBlock.overdue_fee.days}天）` : ''}`}>
                    <span style={{ color: SETTLEMENT_COLORS.red }}>{formatMoney(payableBlock.overdue_fee.amount)}</span>
                  </Descriptions.Item>
                )}
                {Number(order.logistics_fee_total) > 0 ? (
                  <Descriptions.Item label={SETTLEMENT_TEXT.labels.shippingFeeTotal}>
                    <span style={{ color: SETTLEMENT_COLORS.black }}>{formatMoney(order.logistics_fee_total)}</span>
                  </Descriptions.Item>
                ) : Number(payableBlock && payableBlock.shipping_fee && payableBlock.shipping_fee.amount) > 0 ? (
                  <Descriptions.Item label={SETTLEMENT_TEXT.labels.shippingFee}>
                    <span style={{ color: SETTLEMENT_COLORS.black }}>{formatMoney(payableBlock.shipping_fee.amount)}</span>
                  </Descriptions.Item>
                ) : null}
                {hasAccounts && payableDamageCents > 0 && (
                  <Descriptions.Item label={SETTLEMENT_TEXT.labels.damageFee}>
                    <span data-testid="amount-damage" style={{ color: SETTLEMENT_COLORS.red }}>{formatMoney(payableDamageCents)}</span>
                  </Descriptions.Item>
                )}
                <Descriptions.Item label={SETTLEMENT_TEXT.labels.totalPayable}>
                  <span data-testid="amount-total-payable" style={{ color: SETTLEMENT_COLORS.black }}>{formatMoney(payableTotalCents)}</span>
                </Descriptions.Item>
              </Descriptions>
              {hasAccounts && (
                <div data-testid="settlement-payable-composition">
                  <h5>{SETTLEMENT_TEXT.labels.paymentComposition}</h5>
                  <Descriptions column={1} size="small">
                    <Descriptions.Item label={SETTLEMENT_TEXT.labels.pointsUsed}>
                      <span data-testid="amount-points-consumed" style={{ color: payableComposition.pointsConsumed === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black }}>
                        {formatPoints(payableComposition.pointsConsumed)}
                        <span data-testid="amount-payable-face" style={{ color: SETTLEMENT_COLORS.gray }}>（面值 ¥{formatCents(payableComposition.pointsConsumedFaceCents)}）</span>
                      </span>
                    </Descriptions.Item>
                    <Descriptions.Item label={SETTLEMENT_TEXT.labels.cashPayable}>
                      <span data-testid="amount-cash-payable" style={{ color: payableComposition.cashPayableCents === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black }}>
                        {formatMoney(payableComposition.cashPayableCents)}
                      </span>
                    </Descriptions.Item>
                  </Descriptions>
                </div>
              )}
            </div>

            {hasAccounts && (
              <div data-testid="settlement-section-split" style={{ marginTop: 16 }}>
                <h4>{SETTLEMENT_TEXT.sections.split}</h4>
                <h5 data-testid="settlement-split-points">{SETTLEMENT_TEXT.split.points}</h5>
                <Descriptions column={1} size="small">
                  <Descriptions.Item label={SETTLEMENT_TEXT.labels.splitPointsUsed}>
                    <span data-testid="amount-points-used-split" style={{ color: splitAccounts.points.used === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black }}>
                      {formatPoints(splitAccounts.points.used)}
                    </span>
                  </Descriptions.Item>
                  <Descriptions.Item label={SETTLEMENT_TEXT.labels.splitPointsConsumed}>
                    <span data-testid="amount-points-consumed-split" style={{ color: splitAccounts.points.consumed === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black }}>
                      {formatPointFace(splitAccounts.points.consumed, splitAccounts.points.consumedCents)}
                    </span>
                  </Descriptions.Item>
                  <Descriptions.Item label={SETTLEMENT_TEXT.labels.splitPointsRefund}>
                    <span data-testid="amount-points-refunded" style={{ color: splitAccounts.points.refund > 0 ? SETTLEMENT_COLORS.green : SETTLEMENT_COLORS.gray }}>
                      {formatPointFace(splitAccounts.points.refund, splitAccounts.points.refundCents)}
                    </span>
                  </Descriptions.Item>
                </Descriptions>
                <h5 data-testid="settlement-split-cash">{SETTLEMENT_TEXT.split.cash}</h5>
                <Descriptions column={1} size="small">
                  <Descriptions.Item label={SETTLEMENT_TEXT.labels.cashCollected}>
                    <span data-testid="amount-cash-collected" style={{ color: splitAccounts.cash.collectedCents === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black }}>
                      {formatMoney(splitAccounts.cash.collectedCents)}
                    </span>
                  </Descriptions.Item>
                  {cashDirection && cashDirection.key === 'refund' && (
                    <Descriptions.Item label={cashDirection.label}>
                      <span data-testid="amount-cash-refund" style={{ color: SETTLEMENT_COLORS.green }}>{formatMoney(splitAccounts.cash.refundableCents)}</span>
                    </Descriptions.Item>
                  )}
                  {cashDirection && cashDirection.key === 'shortfall' && (
                    <>
                      <Descriptions.Item label={cashDirection.label}>
                        <span data-testid="amount-cash-shortfall" style={{ color: SETTLEMENT_COLORS.red }}>{formatMoney(splitAccounts.cash.shortfallCents)}</span>
                      </Descriptions.Item>
                      {shortfallDetailRows.map((row) => (
                        <Descriptions.Item key={row.key} label={row.label}>
                          <span data-testid={`cash-detail-${row.key}`} style={{ color: row.color }}>{formatMoney(row.cents)}</span>
                        </Descriptions.Item>
                      ))}
                    </>
                  )}
                  {cashDirection && cashDirection.key === 'none' && (
                    <Descriptions.Item label={SETTLEMENT_TEXT.labels.noCashAdjustment}>
                      <span data-testid="amount-cash-none" style={{ color: SETTLEMENT_COLORS.gray }}>{cashDirection.label}</span>
                    </Descriptions.Item>
                  )}
                </Descriptions>
              </div>
            )}
          </>
        )}
      </Card>

      {(settlement || feeDetail) && (
        <Card
          title={SETTLEMENT_TEXT.sections.status}
          data-testid="settlement-section-status"
          style={{ marginBottom: 16 }}
          extra={statusBadge && (
            <Tag data-testid="settlement-status-badge" style={{ color: statusBadge.color, borderColor: statusBadge.color }}>{statusBadge.text}</Tag>
          )}
        >
          <Descriptions column={2} size="small">
            {settlement && settlement.refund_method && (
              <Descriptions.Item label={SETTLEMENT_TEXT.labels.refundMethod}><span data-testid="refund-method">{formatRefundMethodLabel(settlement.refund_method)}</span></Descriptions.Item>
            )}
            {settlement && settlement.refund_status && (
              <Descriptions.Item label={SETTLEMENT_TEXT.labels.refundStatus}>
                <span data-testid="refund-status" style={{ color: refundStatusColorValue }}>{refundStatusLabel}</span>
              </Descriptions.Item>
            )}
          </Descriptions>
          {staffNotice.state === 'pending' && (
            <div style={{ marginTop: 8 }}>
              <div data-testid="shortfall-amount" style={{ color: SETTLEMENT_COLORS.red }}>{`${SETTLEMENT_TEXT.labels.shortfallDue} ${formatMoney(staffNotice.amountCents)}`}</div>
              <div data-testid="shortfall-staff-hint" style={{ color: SETTLEMENT_COLORS.orange }}>{SETTLEMENT_TEXT.labels.staffPendingShortfall}</div>
            </div>
          )}
          {staffNotice.state === 'paid' && (
            <div data-testid="shortfall-staff-paid-hint" style={{ marginTop: 8, color: SETTLEMENT_COLORS.green }}>
              {`${SETTLEMENT_TEXT.labels.staffPaidShortfall} ${formatMoney(staffNotice.amountCents)}`}
            </div>
          )}
        </Card>
      )}

      {((order.payment_records || []).length > 0 || (order.refund_records || []).length > 0) && (
        <Card title={SETTLEMENT_TEXT.labels.incomeRecords} data-testid="settlement-records" style={{ marginBottom: 16 }}>
          {(order.payment_records || []).length > 0 && (
            <div style={{ marginBottom: 12 }}>
              <h4>{SETTLEMENT_TEXT.labels.paymentRecords}</h4>
              {(order.payment_records || []).map((record) => (
                <div key={record.id}>
                  {record.method === 'waived' ? SETTLEMENT_TEXT.labels.couponDiscount : formatPayMethod(record.method)} · ¥{formatCents(record.amount)} · {formatBeijingDateTimeShort(record.created_at)}
                </div>
              ))}
            </div>
          )}
          {(order.refund_records || []).length > 0 && (
            <div>
              <h4>{SETTLEMENT_TEXT.labels.refundRecords}</h4>
              {refundGroups.map((group) => (
                <div key={group.channel} data-testid={`refund-group-${group.channel}`}>
                  <div><strong>{group.label}</strong></div>
                  {group.records.map((record) => (
                    <div key={record.id}>
                      <span>{formatRefundMethodLabel(record.method)}</span> · <span style={{ color: SETTLEMENT_COLORS.green }}>¥{formatCents(record.amount)}</span> · {formatBeijingDateTimeShort(record.created_at)}
                    </div>
                  ))}
                </div>
              ))}
            </div>
          )}
        </Card>
      )}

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

      <Modal
        title="修改金额"
        open={editModalOpen}
        onOk={submitAmountEdit}
        onCancel={closeEditModal}
        okText="提交修改"
        cancelText="取消"
        confirmLoading={editSubmitting}
        destroyOnClose
      >
        <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
          <div>
            <div>租金（元，留空表示不修改）</div>
            <InputNumber
              min={0}
              max={AMOUNT_INPUT_MAX_YUAN}
              step={0.01}
              precision={2}
              style={{ width: '100%' }}
              placeholder="请输入金额"
              value={editForm.rent}
              data-testid="amount-edit-rent"
              onChange={(val) => setEditForm((f) => ({ ...f, rent: val === undefined ? null : val }))}
              onInput={(raw) => setEditFieldErrors((e) => ({ ...e, rent: amountInputTextError(raw) }))}
              onBlur={() => setEditFieldErrors((e) => ({ ...e, rent: '' }))}
            />
            {editFieldErrors.rent && (
              <div data-testid="amount-edit-rent-error" style={{ color: '#ff4d4f', fontSize: 12 }}>
                {AMOUNT_INPUT_INVALID_MESSAGE}
              </div>
            )}
            <div data-testid="amount-edit-rent-preview" style={{ fontSize: 12, color: '#666' }}>
              修改前 ¥{formatCents(beforeRentCents)} → 修改后 {rentInvalid ? '—' : `¥${formatCents(afterRentPreview)}`}
            </div>
          </div>
          <div>
            <div>押金（元，留空表示不修改）</div>
            <InputNumber
              min={0}
              max={AMOUNT_INPUT_MAX_YUAN}
              step={0.01}
              precision={2}
              style={{ width: '100%' }}
              placeholder="请输入金额"
              value={editForm.deposit}
              data-testid="amount-edit-deposit"
              onChange={(val) => setEditForm((f) => ({ ...f, deposit: val === undefined ? null : val }))}
              onInput={(raw) => setEditFieldErrors((e) => ({ ...e, deposit: amountInputTextError(raw) }))}
              onBlur={() => setEditFieldErrors((e) => ({ ...e, deposit: '' }))}
            />
            {editFieldErrors.deposit && (
              <div data-testid="amount-edit-deposit-error" style={{ color: '#ff4d4f', fontSize: 12 }}>
                {AMOUNT_INPUT_INVALID_MESSAGE}
              </div>
            )}
            <div data-testid="amount-edit-deposit-preview" style={{ fontSize: 12, color: '#666' }}>
              修改前 ¥{formatCents(beforeDepositCents)} → 修改后 {depositInvalid ? '—' : `¥${formatCents(afterDepositPreview)}`}
            </div>
          </div>
          <div>
            <div>物流费（元，留空表示不修改）</div>
            <InputNumber
              min={0}
              max={AMOUNT_INPUT_MAX_YUAN}
              step={0.01}
              precision={2}
              style={{ width: '100%' }}
              placeholder="请输入金额"
              value={editForm.shipping}
              data-testid="amount-edit-shipping"
              onChange={(val) => setEditForm((f) => ({ ...f, shipping: val === undefined ? null : val }))}
              onInput={(raw) => setEditFieldErrors((e) => ({ ...e, shipping: amountInputTextError(raw) }))}
              onBlur={() => setEditFieldErrors((e) => ({ ...e, shipping: '' }))}
            />
            {editFieldErrors.shipping && (
              <div data-testid="amount-edit-shipping-error" style={{ color: '#ff4d4f', fontSize: 12 }}>
                {AMOUNT_INPUT_INVALID_MESSAGE}
              </div>
            )}
            <div data-testid="amount-edit-shipping-preview" style={{ fontSize: 12, color: '#666' }}>
              修改前 ¥{formatCents(beforeShippingCents)} → 修改后 {shippingInvalid ? '—' : `¥${formatCents(afterShippingPreview)}`}
            </div>
          </div>
          <div>
            <div>应付预览</div>
            <div data-testid="amount-edit-total-preview">
              {totalAfterPreview === null ? '—' : `¥${formatCents(totalAfterPreview)}`}
            </div>
          </div>
          <div>
            <div>原因分类</div>
            <Select
              style={{ width: '100%' }}
              value={editForm.reasonCode}
              options={AMOUNT_EDIT_REASON_OPTIONS}
              onChange={(val) => setEditForm((f) => ({ ...f, reasonCode: val }))}
            />
          </div>
          <div>
            <div>修改原因（必填，最多 200 字）</div>
            <Input.TextArea
              rows={3}
              maxLength={200}
              value={editForm.reasonText}
              onChange={(e) => setEditForm((f) => ({ ...f, reasonText: e.target.value }))}
            />
          </div>
          {editError && <Alert type="error" showIcon message={editError} />}
        </div>
      </Modal>
    </div>
  )
}
