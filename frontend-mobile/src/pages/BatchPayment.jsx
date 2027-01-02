import { useEffect, useMemo, useRef, useState } from 'react'
import { View, Text, Button, ScrollView } from '@tarojs/components'
import Taro from '@tarojs/taro'
import { useNavigate } from 'react-router-dom'

import { apiFetch, resolveErrorMessage } from '../services/api'
import { env, dialog, toWeappRoute, useDidShow, getSafeAreaBottomInset } from '../platform'
import { getAppConfig } from '../platform/init'
import H5PageHeader from '../components/H5PageHeader'
import PayQrOverlay from '../components/PayQrOverlay'
import { t } from '../i18n'
import { formatCents } from '../utils/money'
import {
  buildAssessmentRoute,
  buildPaymentRoute,
  resolveAssessmentEnabled,
} from '../utils/creditFlow.mjs'
import {
  parseOrderIds,
  resolveBatchOrderRow,
  resolveBatchPayAction,
  summarizeBatchOrders,
} from '../utils/batchPayment.mjs'

// #3833: 批量支付汇总页（H5 + weapp 共用唯一业务逻辑源）。
// 入参（一律 query）：order_ids 逗号分隔。逐单 GET /api/orders/:id 取实时状态，
// 逐单提供可达的去支付/去评测入口，支付成功经 return_path 回到本页。

export default function BatchPayment() {
  const navigate = useNavigate()
  const safeBottom = getSafeAreaBottomInset()
  const params = env.isMiniProgram
    ? (Taro.getCurrentInstance().router?.params || {})
    : Object.fromEntries(new URLSearchParams(typeof window !== 'undefined' ? window.location.search : ''))

  const orderIds = useMemo(() => parseOrderIds(params.order_ids || ''), [params.order_ids])
  const orderIdsKey = orderIds.join(',')
  const batchPath = useMemo(
    () => `/batch-payment?order_ids=${orderIds.map(encodeURIComponent).join(',')}`,
    [orderIdsKey],
  )

  const [rows, setRows] = useState([])
  const [loading, setLoading] = useState(true)
  const [isPaying, setIsPaying] = useState(false)
  const [qrPay, setQrPay] = useState(null)
  const payingRef = useRef(false)

  const nav = (to) => {
    if (to === -1) {
      if (env.isMiniProgram) return Taro.navigateBack()
      return navigate(-1)
    }
    if (!env.isMiniProgram) return navigate(to)
    const route = toWeappRoute(to)
    if (!route) {
      dialog.alert(t('暂时无法前往，请从首页重新进入'))
      return
    }
    if (route.type === 'switchTab') return Taro.switchTab({ url: route.url })
    if (route.type === 'redirectTo') return Taro.redirectTo({ url: route.url })
    return Taro.navigateTo({ url: route.url })
  }

  const loadOrders = async () => {
    if (orderIds.length === 0) {
      setRows([])
      setLoading(false)
      return
    }
    const assessmentEnabled = resolveAssessmentEnabled(getAppConfig())
    const loaded = await Promise.all(orderIds.map(async (id) => {
      try {
        const resp = await apiFetch(`${env.apiBaseUrl}/orders/${id}?logs_limit=0`)
        const result = await resp.json()
        if (result.code === 20000) {
          return resolveBatchOrderRow({ id, detail: result.data || {}, assessmentEnabled })
        }
        return resolveBatchOrderRow({
          id,
          error: resolveErrorMessage(result, t('加载失败')),
          assessmentEnabled,
        })
      } catch (err) {
        return resolveBatchOrderRow({
          id,
          error: err?.message || t('加载失败'),
          assessmentEnabled,
        })
      }
    }))
    setRows(loaded)
    setLoading(false)
  }

  useEffect(() => {
    setLoading(true)
    loadOrders()
  }, [orderIdsKey])

  // #2993/#2407: 从支付/评测页返回时刷新逐单状态（跳过首次挂载，effect 已负责）。
  const didShowRef = useRef(false)
  useDidShow(() => {
    if (!didShowRef.current) {
      didShowRef.current = true
      return
    }
    loadOrders()
  })

  const summary = summarizeBatchOrders(rows)
  const payAction = useMemo(() => resolveBatchPayAction(rows), [rows])

  const goRow = (row) => {
    if (row.action === 'pay') {
      nav(buildPaymentRoute({ orderId: row.id, returnPath: batchPath }))
    } else if (row.action === 'assess') {
      nav(buildAssessmentRoute({ orderId: row.id, returnPath: batchPath }))
    }
  }

  // #3880: 一键合并支付（微信支付 APIv3 合单支付）。
  // 仅 combine 态可触发；isPaying + payingRef 同步防重复提交。
  const handleBatchPayAll = async () => {
    if (payAction.kind !== 'combine') return
    if (payingRef.current || isPaying) return
    payingRef.current = true
    setIsPaying(true)
    try {
      const resp = await apiFetch(`${env.apiBaseUrl}/pay/prepay`, {
        method: 'POST',
        headers: { 'x-client-platform': env.isMiniProgram ? 'weapp' : 'h5' },
        body: JSON.stringify({ order_type: 'rent', order_ids: payAction.orderIds }),
      })
      const result = await resp.json()
      if (result.code !== 20000) {
        dialog.alert(resolveErrorMessage(result, t('支付失败')))
        payingRef.current = false
        setIsPaying(false)
        return
      }
      const pd = result.data?.data
      if (env.isMiniProgram) {
        if (!pd?.prepay_id) {
          dialog.alert(t('支付参数缺失，请稍后重试'))
          payingRef.current = false
          setIsPaying(false)
          return
        }
        Taro.requestPayment({
          appId: pd.app_id || 'wxcb44a1be70e356ed',
          timeStamp: pd.time_stamp,
          nonceStr: pd.nonce_str,
          package: pd.package,
          signType: pd.sign_type,
          paySign: pd.pay_sign,
          success: () => {
            dialog.toast(t('支付成功'))
            payingRef.current = false
            setIsPaying(false)
            loadOrders()
          },
          fail: () => {
            dialog.alert(t('支付失败，请重试'))
            payingRef.current = false
            setIsPaying(false)
          },
        })
        return
      }
      if (!pd?.code_url) {
        dialog.alert(t('支付参数缺失，请稍后重试'))
        payingRef.current = false
        setIsPaying(false)
        return
      }
      setQrPay({
        code_url: pd.code_url,
        out_trade_no: pd.out_trade_no,
        amount: payAction.amountCents,
      })
    } catch (err) {
      dialog.alert(t('支付失败: {msg}', { msg: err?.message || t('支付失败') }))
      payingRef.current = false
      setIsPaying(false)
    }
  }

  const header = !env.isMiniProgram && (
    <H5PageHeader title={t('批量支付')} onBack={() => nav(-1)} />
  )

  if (orderIds.length === 0) {
    return (
      <View style={{ minHeight: '100vh', backgroundColor: '#FDFBF7' }}>
        {header}
        <View
          data-testid="batch-missing-ids"
          style={{ margin: 16, padding: 24, backgroundColor: '#fff', borderRadius: 16, textAlign: 'center' }}
        >
          <Text style={{ display: 'block', fontSize: 16, fontWeight: 700, color: '#18181b' }}>
            {t('缺少订单信息')}
          </Text>
          <Text style={{ display: 'block', marginTop: 8, fontSize: 12, color: '#71717a' }}>
            {t('请从我的租赁重新进入待支付订单')}
          </Text>
          <Button
            data-testid="batch-back-my-leases"
            style={{ margin: '16px 0 0', padding: 0, height: 48, lineHeight: '48px', backgroundColor: '#B98E5F', color: '#fff', borderRadius: 12, fontSize: 16, fontWeight: 700, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
            onClick={() => nav('/my-leases')}
          >
            <Text style={{ color: '#fff' }}>{t('返回我的订单')}</Text>
          </Button>
        </View>
      </View>
    )
  }

  return (
    <View style={{ minHeight: '100vh', backgroundColor: '#FDFBF7' }}>
      {header}
      {loading ? (
        <View style={{ padding: 40, textAlign: 'center' }}>
          <Text style={{ color: '#a1a1aa' }}>{t('加载中...')}</Text>
        </View>
      ) : (
        <ScrollView
          scrollY
          style={{ padding: '12px 0 24px', boxSizing: 'border-box' }}
        >
          <View
            data-testid="batch-summary"
            style={{ margin: '0 16px 12px', padding: 16, backgroundColor: '#fff', borderRadius: 16 }}
          >
            <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <Text style={{ fontSize: 13, color: '#71717a' }}>{t('订单数量')}</Text>
              <Text style={{ fontSize: 14, color: '#18181b', fontWeight: 700 }}>{summary.totalCount}</Text>
            </View>
            <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 8 }}>
              <Text style={{ fontSize: 13, color: '#71717a' }}>{t('订单合计')}</Text>
              <Text data-testid="batch-total" style={{ fontSize: 16, color: '#B98E5F', fontWeight: 700 }}>
                {`¥${formatCents(summary.totalCents)}`}
              </Text>
            </View>
            <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 8 }}>
              <Text style={{ fontSize: 13, color: '#71717a' }}>{t('待支付合计')}</Text>
              <Text data-testid="batch-pending-total" style={{ fontSize: 14, color: '#18181b', fontWeight: 700 }}>
                {`¥${formatCents(summary.pendingCents)}`}
              </Text>
            </View>
          </View>

          {payAction.kind === 'combine' ? (
            <View style={{ margin: '0 16px 12px' }}>
              <Button
                data-testid="batch-pay-all"
                disabled={isPaying}
                onClick={handleBatchPayAll}
                style={{ margin: 0, width: '100%', height: 48, backgroundColor: isPaying ? '#d4d4d8' : '#B98E5F', color: '#fff', borderRadius: 12, fontSize: 16, fontWeight: 700, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
              >
                <Text style={{ color: '#fff' }}>{`${t('一键支付全部')}（${payAction.count}${t('单')}） ¥${formatCents(payAction.amountCents)}`}</Text>
              </Button>
            </View>
          ) : null}

          {payAction.kind === 'blocked_error' || payAction.kind === 'blocked_assess' || payAction.kind === 'too_many' ? (
            <View
              data-testid="batch-combine-hint"
              style={{ margin: '0 16px 12px', padding: 12, backgroundColor: '#FEF3C7', borderRadius: 12 }}
            >
              <Text style={{ fontSize: 13, color: '#92400e' }}>{payAction.message}</Text>
            </View>
          ) : null}

          {rows.map((row) => (
            <View
              key={row.id}
              data-testid="batch-order-row"
              data-order-id={row.id}
              style={{ margin: '0 16px 12px', padding: 16, backgroundColor: '#fff', borderRadius: 16 }}
            >
              <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <Text style={{ fontSize: 15, fontWeight: 700, color: '#18181b', flex: 1, minWidth: 0, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                  {row.instrumentName || row.orderNo || row.id}
                </Text>
                <Text style={{ fontSize: 12, color: row.statusKind === 'paid' ? '#16a34a' : '#71717a', flexShrink: 0, marginLeft: 8 }}>
                  {row.statusLabel}
                </Text>
              </View>
              {row.orderNo ? (
                <Text style={{ display: 'block', marginTop: 6, fontSize: 12, color: '#71717a' }}>
                  {row.orderNo}
                </Text>
              ) : null}
              <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 10 }}>
                <Text style={{ fontSize: 14, fontWeight: 700, color: '#18181b' }}>
                  {`¥${formatCents(row.payableCents)}`}
                </Text>
                {row.action === 'pay' || row.action === 'assess' ? (
                  <Button
                    data-testid={`batch-order-action-${row.action}`}
                    data-action-id={row.id}
                    style={{ margin: 0, padding: '0 16px', height: 40, lineHeight: '40px', backgroundColor: '#B98E5F', color: '#fff', borderRadius: 20, fontSize: 14, fontWeight: 700, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
                    onClick={() => goRow(row)}
                  >
                    <Text style={{ color: '#fff' }}>{row.action === 'pay' ? t('去支付') : t('去评测')}</Text>
                  </Button>
                ) : null}
              </View>
            </View>
          ))}

          {summary.allSettled ? (
            <View
              data-testid="batch-complete"
              style={{ margin: '4px 16px 12px', padding: 16, backgroundColor: '#fff', borderRadius: 16, textAlign: 'center' }}
            >
              <Text style={{ display: 'block', fontSize: 15, fontWeight: 700, color: '#16a34a' }}>
                {t('全部订单已支付')}
              </Text>
              <Button
                data-testid="batch-view-my-leases"
                style={{ margin: '12px 0 0', padding: 0, height: 44, lineHeight: '44px', backgroundColor: '#B98E5F', color: '#fff', borderRadius: 12, fontSize: 15, fontWeight: 700, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
                onClick={() => nav('/my-leases')}
              >
                <Text style={{ color: '#fff' }}>{t('查看我的订单')}</Text>
              </Button>
            </View>
          ) : null}
          <View style={{ height: 24 + safeBottom }} />
        </ScrollView>
      )}
      {qrPay ? (
        <PayQrOverlay
          pay={qrPay}
          onClose={() => {
            setQrPay(null)
            payingRef.current = false
            setIsPaying(false)
          }}
          onPaid={() => {
            setQrPay(null)
            payingRef.current = false
            setIsPaying(false)
            dialog.toast(t('支付成功'))
            loadOrders()
          }}
        />
      ) : null}
    </View>
  )
}
