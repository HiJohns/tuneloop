// #2084：维修师工作台区块（待报价/维修中/已完成 + 报价/加价/完成）共享组件。
// 用于：① MyRepairs「维修服务」Tab 内联（省一跳）② 独立页 /tech-repair-workbench（RS-02 深链）。
// 自包含（挂载即拉 scope=mine 三查询）；仅用 @tarojs/components + platform + services/api（跨端）。
import { useState, useEffect, useRef } from 'react'
import { formatCents } from '../utils/money'
import { View, Text, Video, Button, Image } from '@tarojs/components'
import { apiFetch, resolveErrorMessage, resolveUploadError } from '../services/api'
import Taro from '@tarojs/taro'
import { dialog, env, uploadFile as uploadFileApi } from '../platform'
import { formatBeijingDate } from '../utils/format'
import { photoSrc } from '../utils/media'
import ImageUploader from './ImageUploader'
import RepairServiceQuoteForm from './RepairServiceQuoteForm'
import RepairServiceAdjustForm from './RepairServiceAdjustForm'
import { adjustBaseCents, adjustAlreadyAccepted, adjustDisplayTotalCents } from '../utils/repairService'
import SegmentedTabs from './SegmentedTabs'
import { t } from '../i18n'

// #3679：维修工作台初始分组白名单（与下方六 chip / groupDefs 键一致）
const REPAIR_GROUP_KEYS = ['pending_quote', 'pending_payment', 'shipping', 'working', 'pending_return', 'done']

const svcStatusLabels = {
  pending_quote: '待报价', pending_payment: '待付款', paid: '已支付·待寄出',
  shipping: '寄送中', pending_repair: '待维修', repairing: '维修中', adjust_pending: '加价待确认',
  done_repair: '待发回', closed: '已结算', cancelled: '已取消',
}
// RS-12：每项金额与待办提示
const svcAmount = (rr) => `¥${formatCents(adjustDisplayTotalCents(rr))}`
const svcTodo = (rr) => ({
  pending_quote: '等待用户接受报价',
  pending_payment: '等待用户支付',
  paid: '已支付，等待寄出',
  shipping: '寄送中，等待收货',
  pending_repair: '已代收，待您开始维修',
  repairing: '维修进行中',
  adjust_pending: '加价待用户确认',
  done_repair: '待网点发回结算',
  closed: '已结算',
}[rr.status] || '')

const cardStyle = {
  display: 'flex', flexDirection: 'column', gap: 6,
  backgroundColor: '#FFFFFF', borderRadius: 12, padding: 12, marginBottom: 10,
}
const btnPrimaryStyle = {
  width: '100%', margin: 0, height: 40, display: 'flex', alignItems: 'center',
  justifyContent: 'center', backgroundColor: '#171717', color: '#FFFFFF',
  borderRadius: 8, fontSize: 14, fontWeight: 'bold',
}
const btnSecondaryStyle = {
  width: '100%', margin: 0, height: 36, display: 'flex', alignItems: 'center',
  justifyContent: 'center', backgroundColor: '#F4F4F5', color: '#3F3F46',
  borderRadius: 8, fontSize: 13, fontWeight: 'bold',
}
const labelStyle = { fontSize: 12, color: '#71717A' }

export default function TechRepairSections({ initialGroup = '' } = {}) {
  const [loading, setLoading] = useState(true)
  const [pendingQuotes, setPendingQuotes] = useState([])
  const [pendingPay, setPendingPay] = useState([]) // #2088：已报价·待付款（pending_payment）
  const [pendingReturn, setPendingReturn] = useState([]) // #2091：待发回（done_repair）
  const [shipped, setShipped] = useState([]) // #2116 修订：已寄出·待收货（shipping 独立分组）
  const [receiveFiles, setReceiveFiles] = useState([]) // #2116 修订：收货照片（多张累计统一提交）
  const [completeFiles, setCompleteFiles] = useState([]) // #3673：完成修理留痕照片（至少 1 张）
  const [fetchError, setFetchError] = useState(false) // #2130：列表拉取失败（区别于"无数据"）
  const [working, setWorking] = useState([])
  const [doneList, setDoneList] = useState([])
  const [activeGroup, setActiveGroup] = useState('pending_quote') // #2148：状态网格看板选中组
  const userPickedRef = useRef(false) // #2148：用户手动点选后不再自动切换
  // 排序：提交时间(created_at)/最后更新时间(updated_at) × 逆序(desc)/正序(asc)；默认提交时间逆序
  const [sortField, setSortField] = useState('created_at')
  const [sortDir, setSortDir] = useState('desc')
  const [expanded, setExpanded] = useState('') // `${id}:quote|adjust`
  const [submitting, setSubmitting] = useState(false)
  const baseUrl = env.apiBaseUrl

  const fetchLists = async () => {
    setLoading(true)
    // #2128：列表范围由前端控制——当前默认最近 30 天（API 支持 start/end，扩展筛选只改前端）
    const startISO = encodeURIComponent(new Date(Date.now() - 30 * 24 * 3600 * 1000).toISOString())
    const sortParam = sortDir === 'desc' ? `-${sortField}` : sortField // 例：-created_at
    try {
      const [qRes, pRes, sRes, wRes, rRes, dRes] = await Promise.all([
        apiFetch(`${baseUrl}/repair-services?scope=mine&start=${startISO}&status=pending_quote&sort=${sortParam}`),
        apiFetch(`${baseUrl}/repair-services?scope=mine&start=${startISO}&status=pending_payment&sort=${sortParam}`), // #2088：已报价·待付款
        apiFetch(`${baseUrl}/repair-services?scope=mine&start=${startISO}&status=shipping&sort=${sortParam}`), // #2116 修订：已寄出独立分组
        apiFetch(`${baseUrl}/repair-services?scope=mine&start=${startISO}&status=pending_repair,repairing,adjust_pending&sort=${sortParam}`),
        apiFetch(`${baseUrl}/repair-services?scope=mine&start=${startISO}&status=done_repair&sort=${sortParam}`), // #2091：待发回
        apiFetch(`${baseUrl}/repair-services?scope=mine&start=${startISO}&status=closed&sort=${sortParam}`),
      ])
      const q = await qRes.json()
      const p = await pRes.json()
      const sv = await sRes.json()
      const w = await wRes.json()
      const r = await rRes.json()
      const d = await dRes.json() // #2134 修订3：缺失的解析——已完成组从未读过响应体（恒 0 的真根因）
      const qItems = q.code === 20000 ? (q.data?.list || []) : []
      const pItems = p.code === 20000 ? (p.data?.list || []) : []
      const svItems = sv.code === 20000 ? (sv.data?.list || []) : []
      const wItems = w.code === 20000 ? (w.data?.list || []) : []
      const rItems = r.code === 20000 ? (r.data?.list || []) : []
      const dItems = d.code === 20000 ? (d.data?.list || []) : []
      setPendingQuotes(qItems)
      setPendingPay(pItems)
      setShipped(svItems)
      setWorking(wItems)
      setPendingReturn(rItems)
      setDoneList(dItems)
      setFetchError(false) // #2130：任一成功响应即视为拉取成功
      // #2148：首次加载后默认选中第一个非空组（用户手动点选后不再自动切换）
      // #3679：显式合法 initialGroup 优先（即使该组为空）；否则保持首个非空组逻辑
      if (!userPickedRef.current) {
        const requested = typeof initialGroup === 'string' ? initialGroup.trim() : ''
        if (REPAIR_GROUP_KEYS.includes(requested)) {
          setActiveGroup(requested)
        } else {
          const firstNonEmpty = [
            ['pending_quote', qItems], ['pending_payment', pItems], ['shipping', svItems],
            ['working', wItems], ['pending_return', rItems], ['done', dItems],
          ].find(([, items]) => items.length > 0)
          setActiveGroup(firstNonEmpty ? firstNonEmpty[0] : 'pending_quote')
        }
      }
    } catch (e) {
      // #2130：拉取失败不再静默置空——置错误态，由面板内错误卡+重试呈现
      setFetchError(true)
      dialog.alert(resolveErrorMessage(e))
    }
    setLoading(false)
  }

  useEffect(() => { fetchLists() }, [sortField, sortDir])

  const toggle = (id, mode) => {
    if (expanded === `${id}:${mode}`) { setExpanded(''); return }
    setReceiveFiles([]); setCompleteFiles([])
    setExpanded(`${id}:${mode}`)
  }

  // #2116 修订：多张拍照统一提交——ImageUploader 累计后一键上传+收货（参照租赁收货环节）
  const submitReceive = async (id) => {
    if (!env.isMiniProgram) {
      dialog.alert('收货拍照请在小程序中操作')
      return
    }
    if (receiveFiles.length === 0) {
      dialog.alert('请先拍照留档')
      return
    }
    setSubmitting(true)
    try {
      const keys = []
      for (const f of receiveFiles) {
        const resp = await uploadFileApi(`${baseUrl}/upload`, f)
        const r = JSON.parse(resp.data)
        const authErr = resolveUploadError(resp, r)
        if (authErr) throw new Error(authErr)
        if (r.code !== 20000) throw new Error(r.message || '上传失败')
        keys.push(r.data.file_key)
      }
      const res = await apiFetch(`${baseUrl}/repair-services/${id}/receive`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ photos: keys }),
      })
      const result = await res.json()
      if (result.code === 20000) {
        dialog.alert(result.data?.status === 'repairing' ? '已确认收货，开始维修' : '已代收货，等待维修师开始维修')
        setExpanded('')
        setReceiveFiles([])
        fetchLists()
      } else {
        dialog.alert(resolveErrorMessage(result))
      }
    } catch (e) {
      dialog.alert(resolveErrorMessage(e))
    }
    setSubmitting(false)
  }

  // #2116：代收后师傅本人开始维修（pending_repair → repairing）
  const submitStart = async (id) => {
    setSubmitting(true)
    try {
      const res = await apiFetch(`${baseUrl}/repair-services/${id}/start`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
      })
      const result = await res.json()
      if (result.code === 20000) {
        dialog.alert('已开始维修')
        fetchLists()
      } else {
        dialog.alert(resolveErrorMessage(result))
      }
    } catch (e) {
      dialog.alert(resolveErrorMessage(e))
    }
    setSubmitting(false)
  }

  const submitComplete = async (id) => {
    // #3673：完成修理必须拍照留痕（至少 1 张）；H5 与 weapp 共用同一上传/提交逻辑。
    if (completeFiles.length === 0) {
      dialog.alert('请先拍照留档')
      return
    }
    setSubmitting(true)
    try {
      const keys = []
      for (const f of completeFiles) {
        const resp = await uploadFileApi(`${baseUrl}/upload`, f)
        const r = env.isMiniProgram ? JSON.parse(resp.data || '{}') : await resp.json()
        const authErr = resolveUploadError(resp, r)
        if (authErr) throw new Error(authErr)
        if (r.code !== 20000 || !r.data?.file_key) throw new Error(r.message || '上传失败')
        keys.push(r.data.file_key)
      }
      const res = await apiFetch(`${baseUrl}/repair-services/${id}/complete`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ photos: keys }),
      })
      const result = await res.json()
      if (result.code === 20000) {
        dialog.alert('已完工，等待网点发回')
        setCompleteFiles([])
        setExpanded('')
        fetchLists()
      } else {
        dialog.alert(resolveErrorMessage(result))
      }
    } catch (e) {
      dialog.alert(resolveErrorMessage(e))
    }
    setSubmitting(false)
  }

  // #2119: 行点击 → 维修单详情（RS-API-3 员工可读；留痕/存档图/加价入口在详情页）
  const openDetail = (id) => {
    if (env.isMiniProgram) Taro.navigateTo({ url: `/pages-weapp/repair-service-detail/index?order_id=${id}` })
    else window.location.assign(`/repair-service-detail?order_id=${id}`)
  }

  // #2116 修订：瘦身行——编号/提交人/时间/状态 + 最多一个按钮；媒体与表单收进展开区
  const renderRow = (rr, opts = {}) => {
    // #2146：状态圆角胶囊（已结算=浅绿，其余=浅灰）+ 行尾箭头
    const isDone = rr.status === 'closed'
    const statusBg = isDone ? '#DCFCE7' : '#F4F4F5'
    const statusFg = isDone ? '#16A34A' : '#52525B'
    return (
      // #2145：整卡可点进详情；内部按钮/面板 stopPropagation 防误触导航
      <View key={rr.id} style={cardStyle} onClick={opts.onInfoTap}>
        <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B' }}>
            编码 {rr.repair_code || '-'}
          </Text>
          <View style={{ display: 'flex', alignItems: 'center', gap: 4 }}>
            <View style={{ backgroundColor: statusBg, borderRadius: 999, paddingLeft: 8, paddingRight: 8, paddingTop: 2, paddingBottom: 2 }}>
              <Text style={{ fontSize: 11, fontWeight: 'bold', color: statusFg }}>{svcStatusLabels[rr.status] || rr.status}</Text>
            </View>
            <Text style={{ fontSize: 14, color: '#A1A1AA' }}>›</Text>
          </View>
        </View>
        <Text style={{ fontSize: 11, color: '#A1A1AA' }}>
          提交人：{rr.user_name || '-'} · {rr.created_at ? formatBeijingDate(rr.created_at) : '-'}{opts.hint ? ` · ${opts.hint}` : ''}
        </Text>
        {opts.button && (
          <Button disabled={submitting}
            onClick={(e) => { e.stopPropagation(); opts.button.onClick(e) }}
            style={{ ...(opts.button.secondary ? btnSecondaryStyle : btnPrimaryStyle), opacity: submitting ? 0.5 : 1 }}>
            {opts.button.label}
          </Button>
        )}
        {opts.panel ? <View onClick={(e) => e.stopPropagation()}>{opts.panel}</View> : null}
      </View>
    )
  }

  const renderQuoteCard = (rr) => {
    const isOpen = expanded === `${rr.id}:quote`
    let photos = []
    try { photos = Array.isArray(rr.photos) ? rr.photos : JSON.parse(rr.photos || '[]') } catch { photos = [] }
    return renderRow(rr, {
      onInfoTap: () => openDetail(rr.id),
      button: { label: isOpen ? '收起' : '填写报价', onClick: () => toggle(rr.id, 'quote'), secondary: true },
      panel: !isOpen ? null : (
        <View style={{ display: 'flex', flexDirection: 'column', gap: 8, paddingTop: 4, borderTop: '1px solid #f4f4f5' }}>
          <Text style={{ fontSize: 12, color: '#52525B' }}>{rr.description || '（无描述）'}</Text>
          <Text style={{ fontSize: 12, color: '#52525B' }}>{t('返程地址')}：{rr.return_address || t('未填写')}</Text>
          <Text style={{ fontSize: 12, color: '#52525B' }}>
            {t('顾客手机号')}：{String(rr.customer_phone || '').trim() || t('未提供')}
          </Text>
          {photos.length > 0 && (
            <View style={{ display: 'flex', flexDirection: 'row', flexWrap: 'wrap', gap: 6 }}>
              {photos.map((p, i) => (
                <Image key={i} src={photoSrc(p)} style={{ width: 72, height: 72, borderRadius: 6, backgroundColor: '#f4f4f5' }} />
              ))}
            </View>
          )}
          {rr.video_url ? (
            <Video src={photoSrc(rr.video_url)} controls style={{ width: '100%', height: 160, borderRadius: 8, backgroundColor: '#000000' }} />
          ) : null}
          <RepairServiceQuoteForm
            serviceId={rr.id}
            onSubmitted={() => { setExpanded(''); fetchLists() }}
          />
        </View>
      ),
    })
  }

  const renderWorkCard = (rr) => {
    if (rr.status === 'shipping') {
      const isOpen = expanded === `${rr.id}:receive`
      return renderRow(rr, {
        onInfoTap: () => openDetail(rr.id),
        hint: '等待收货',
        button: { label: isOpen ? '收起' : '收货确认（拍照留档）', onClick: () => toggle(rr.id, 'receive'), secondary: true },
        panel: !isOpen ? null : (
          <View style={{ display: 'flex', flexDirection: 'column', gap: 8, paddingTop: 4, borderTop: '1px solid #f4f4f5' }}>
            <Text style={labelStyle}>收货拍照（可拍多张，至少 1 张后统一提交）</Text>
            <ImageUploader maxImages={9} onChange={(files) => setReceiveFiles(files)} />
            <Button disabled={submitting || receiveFiles.length === 0} onClick={() => submitReceive(rr.id)}
              style={{ ...btnPrimaryStyle, opacity: (submitting || receiveFiles.length === 0) ? 0.5 : 1 }}>
              {submitting ? '处理中...' : `提交收货（${receiveFiles.length} 张）`}
            </Button>
          </View>
        ),
      })
    }
    if (rr.status === 'pending_repair') {
      return renderRow(rr, {
        onInfoTap: () => openDetail(rr.id),
        hint: '已代收，待开始维修',
        button: { label: '开始维修', onClick: () => submitStart(rr.id) },
      })
    }
    const isOpen = expanded === `${rr.id}:adjust`
    const isCompleteOpen = expanded === `${rr.id}:complete`
    const base = adjustBaseCents(rr)
    const adjustAccepted = adjustAlreadyAccepted(rr)
    const adjustTypeText = rr.adjust_type === 'optional' ? '可选增项'
      : (rr.adjust_type === 'mandatory' ? '必选加价' : '加价')
    return renderRow(rr, {
      hint: rr.status === 'adjust_pending' ? `加价待用户确认（${adjustTypeText}），暂不能完工` : undefined,
      onInfoTap: () => openDetail(rr.id),
      button: rr.status === 'repairing'
        ? { label: isCompleteOpen ? '收起' : '完成修理（拍照留档）', onClick: () => toggle(rr.id, 'complete'), secondary: true }
        : null,
      panel: rr.status === 'repairing' ? (
        <View style={{ display: 'flex', flexDirection: 'column', gap: 8, paddingTop: 4, borderTop: '1px solid #f4f4f5' }}>
          {isCompleteOpen && (
            <>
              <Text style={labelStyle}>完成修理拍照（可拍多张，至少 1 张后统一提交）</Text>
              <ImageUploader maxImages={9} onChange={(files) => setCompleteFiles(files)} />
              <Button disabled={submitting || completeFiles.length === 0} onClick={() => submitComplete(rr.id)}
                style={{ ...btnPrimaryStyle, opacity: (submitting || completeFiles.length === 0) ? 0.5 : 1 }}>
                {submitting ? '处理中...' : `提交完工（${completeFiles.length} 张）`}
              </Button>
            </>
          )}
          {adjustAccepted ? (
            <Text style={labelStyle}>已接受过加价，不能再次发起加价</Text>
          ) : (
            <>
              <Button disabled={submitting} onClick={() => toggle(rr.id, 'adjust')}
                style={{ ...btnSecondaryStyle, opacity: submitting ? 0.5 : 1 }}>
                {isOpen ? '收起加价' : '发起加价'}
              </Button>
              {isOpen && (
                <>
                  <Text style={labelStyle}>发起加价（收货后维修中方可发起）</Text>
                  <RepairServiceAdjustForm
                    serviceId={rr.id}
                    baseLaborCents={base.laborCents}
                    baseMaterialCents={base.materialCents}
                    baseLogisticsCents={base.logisticsCents}
                    onSubmitted={() => { setExpanded(''); fetchLists() }}
                    onCancel={() => setExpanded('')}
                  />
                </>
              )}
            </>
          )}
        </View>
      ) : null,
    })
  }

  // #2130：拉取失败 → 错误卡 + 重试（替代误导性的全 0 分组）
  if (fetchError) {
    return (
      <View>
        <Text style={{ fontSize: 11, color: '#A1A1AA', marginBottom: 6, display: 'block' }}>列表范围：最近 30 天</Text>
        <View style={cardStyle}>
          <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#B91C1C' }}>列表拉取失败</Text>
          <Text style={labelStyle}>网络异常或登录态失效，请检查网络后重试。</Text>
          <Button disabled={loading} onClick={fetchLists}
            style={{ ...btnPrimaryStyle, opacity: loading ? 0.5 : 1 }}>
            {loading ? '重试中...' : '重试'}
          </Button>
        </View>
      </View>
    )
  }

  // #2148：状态网格看板（六 chip 含计数）+ 仅渲染选中组
  const groupDefs = [
    { key: 'pending_quote', label: '待报价', items: pendingQuotes, empty: '暂无待报价维修单', render: renderQuoteCard },
    { key: 'pending_payment', label: '已报价·待付款', items: pendingPay, empty: '暂无待付款维修单', render: (rr) => renderRow(rr, { onInfoTap: () => openDetail(rr.id), hint: svcTodo(rr) }) },
    { key: 'shipping', label: '已寄出·待收货', items: shipped, empty: '暂无待收货维修单', render: renderWorkCard },
    { key: 'working', label: '维修中', items: working, empty: '暂无维修中维修单', render: renderWorkCard },
    { key: 'pending_return', label: '待发回', items: pendingReturn, empty: '暂无待发回维修单', render: (rr) => renderRow(rr, { onInfoTap: () => openDetail(rr.id), hint: svcTodo(rr) }) },
    { key: 'done', label: '已完成', items: doneList, empty: '暂无已完成维修单', render: (rr) => renderRow(rr, { onInfoTap: () => openDetail(rr.id) }) },
  ]
  const activeDef = groupDefs.find(g => g.key === activeGroup) || groupDefs[0]

  return (
    <View>
      {/* #2128 列表范围声明 + #2148 状态网格看板（flex-wrap，避免 weapp 横向 ScrollView 陷阱） */}
      <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
        <Text style={{ fontSize: 11, color: '#A1A1AA' }}>列表范围：最近 30 天</Text>
        <Text onClick={fetchLists} style={{ fontSize: 12, color: '#71717A' }}>刷新</Text>
      </View>
      {/* 排序：提交时间/最后更新时间 × 逆序/正序（默认提交时间逆序） */}
      <View style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 10 }}>
        <SegmentedTabs
          options={[{ key: 'created_at', label: '提交时间' }, { key: 'updated_at', label: '最后更新' }]}
          value={sortField}
          onChange={(k) => setSortField(k)}
          style={{ flex: 1 }}
        />
        <View onClick={() => setSortDir(d => (d === 'desc' ? 'asc' : 'desc'))}
          style={{ paddingTop: 6, paddingBottom: 6, paddingLeft: 10, paddingRight: 10, borderRadius: 8, backgroundColor: '#F4F4F5' }}>
          <Text style={{ fontSize: 12, color: '#52525B' }}>{sortDir === 'desc' ? '↓ 逆序' : '↑ 正序'}</Text>
        </View>
      </View>
      <View style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginBottom: 12 }}>
        {groupDefs.map(g => {
          const active = g.key === activeGroup
          const n = g.items.length
          return (
            <View key={g.key} onClick={() => { userPickedRef.current = true; setActiveGroup(g.key) }}
              style={{ width: '31%', boxSizing: 'border-box', paddingTop: 8, paddingBottom: 8, borderRadius: 10,
                backgroundColor: active ? '#171717' : '#F4F4F5',
                display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center' }}>
              <Text style={{ fontSize: 12, fontWeight: 'bold', color: active ? '#FFFFFF' : (n > 0 ? '#18181B' : '#A1A1AA') }}>{g.label}</Text>
              <Text style={{ fontSize: 16, fontWeight: '900', marginTop: 2, color: active ? '#FFFFFF' : (n > 0 ? '#915F38' : '#C4C4C8') }}>{n}</Text>
            </View>
          )
        })}
      </View>
      {loading ? (
        <Text style={{ fontSize: 12, color: '#A1A1AA', paddingLeft: 12, display: 'block' }}>加载中...</Text>
      ) : activeDef.items.length === 0 ? (
        <Text style={{ fontSize: 12, color: '#A1A1AA', paddingLeft: 12, display: 'block' }}>{activeDef.empty}</Text>
      ) : activeDef.items.map(activeDef.render)}
    </View>
  )
}
