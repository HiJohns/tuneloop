// #3622：维修服务加价共享表单（工作台内联 + 维修服务详情页共用，跨端 Taro 控件）。
// 区分必选加价（mandatory，必填已产生检测/前置工时费）与可选增项（optional，不接受仍按原报价继续）。
import { useState } from 'react'
import { View, Text, Input, Textarea, Button } from '@tarojs/components'
import { apiFetch, resolveErrorMessage } from '../services/api'
import { dialog, env, getInputValue } from '../platform'
import { formatCents, toYuan, yuanToCents } from '../utils/money'

const baseUrl = env.apiBaseUrl
const labelStyle = { fontSize: 12, color: '#52525B', marginTop: 4 }
const inputStyle = {
  width: '100%', height: 40, border: '1px solid #E4E4E7', borderRadius: 8,
  padding: '0 10px', fontSize: 14, boxSizing: 'border-box', backgroundColor: '#FFFFFF',
}
const textareaStyle = {
  width: '100%', minHeight: 64, border: '1px solid #E4E4E7', borderRadius: 8,
  padding: 10, fontSize: 13, boxSizing: 'border-box', backgroundColor: '#FFFFFF',
}
const btnStyle = {
  width: '100%', height: 44, borderRadius: 10, backgroundColor: '#18181B', color: '#FFFFFF',
  fontSize: 14, fontWeight: 'bold', display: 'flex', alignItems: 'center',
  justifyContent: 'center', margin: 0,
}
const btnSecondaryStyle = {
  width: '100%', height: 40, borderRadius: 10, backgroundColor: '#F4F4F5', color: '#3F3F46',
  fontSize: 13, fontWeight: 'bold', display: 'flex', alignItems: 'center',
  justifyContent: 'center', margin: 0,
}
const ADJUST_TYPES = [
  { value: 'mandatory', label: '必选加价', hint: '不加价则原工单无法继续维修；用户拒绝将终止维修并扣除已产生工时费' },
  { value: 'optional', label: '可选增项', hint: '发现额外问题；用户不接受仍按原报价继续基础维修' },
]

// #3719：打开表单时用当前原报价预填；0/缺失保持空串（可选物料费为空，兼容未传 base 的调用方）
const prefillYuanText = (cents) => {
  const c = Number(cents || 0)
  if (!Number.isFinite(c) || c <= 0) return ''
  return String(toYuan(c))
}

export default function RepairServiceAdjustForm({ serviceId, onSubmitted, onCancel, baseLaborCents = 0, baseMaterialCents = 0, baseLogisticsCents = 0 }) {
  const [adjustType, setAdjustType] = useState('')
  const [adjustNote, setAdjustNote] = useState('')
  const [laborYuan, setLaborYuan] = useState(() => prefillYuanText(baseLaborCents))
  const [materialYuan, setMaterialYuan] = useState(() => prefillYuanText(baseMaterialCents))
  // #3720：物流费按全量绝对值预填（两位小数；无值时 0.00，保证首屏与基准一致）
  const [logisticsYuan, setLogisticsYuan] = useState(() => formatCents(Number(baseLogisticsCents || 0)))
  const [incurredYuan, setIncurredYuan] = useState('')
  const [submitting, setSubmitting] = useState(false)
  // #3719：H5 使用原生数字输入并带下限/步进约束；weapp 使用 digit 数字键盘
  const amountInputProps = env.isMiniProgram
    ? { type: 'digit' }
    : { type: 'number', min: '0', step: '0.01', inputMode: 'decimal' }

  const safeCents = (v) => {
    const c = yuanToCents(v)
    return Number.isFinite(c) ? c : 0
  }
  const laborCents = safeCents(laborYuan)
  const materialCents = safeCents(materialYuan)
  const logisticsCents = safeCents(logisticsYuan)
  const totalCents = laborCents + materialCents + logisticsCents
  const baseLabor = Number(baseLaborCents || 0)
  const baseMaterial = Number(baseMaterialCents || 0)
  const baseLogistics = Number(baseLogisticsCents || 0)
  const baseTotal = baseLabor + baseMaterial + baseLogistics
  const delta = totalCents - baseTotal
  const belowBase = totalCents < baseTotal
  const laborBelowBase = laborCents < baseLabor
  const materialBelowBase = materialCents < baseMaterial
  const logisticsBelowBase = logisticsCents < baseLogistics

  const submit = async () => {
    if (totalCents < baseTotal) {
      dialog.alert('新总价不能低于原报价合计（¥' + formatCents(baseTotal) + '）')
      return
    }
    const note = adjustNote.trim()
    if (!adjustType) { dialog.alert('请选择加价类型（必选加价或可选增项）'); return }
    if (!note) { dialog.alert('请填写加价说明'); return }
    if (Array.from(note).length > 200) { dialog.alert('加价说明最多 200 字'); return }
    const labor = yuanToCents(laborYuan)
    if (!Number.isFinite(labor) || labor <= 0) { dialog.alert('请填写正确的工时费'); return }
    const materialRaw = String(materialYuan || '').trim()
    const material = materialRaw === '' ? 0 : yuanToCents(materialRaw)
    if (!Number.isFinite(material) || material < 0) { dialog.alert('请填写正确的物料费'); return }
    const logisticsRaw = String(logisticsYuan || '').trim()
    const logistics = Number.isFinite(yuanToCents(logisticsRaw)) ? yuanToCents(logisticsRaw) : NaN
    if (logisticsRaw === '' || !Number.isFinite(logistics) || logistics < 0) { dialog.alert('请填写正确的物流费'); return }
    const newQuoteCents = labor + material
    let incurredCents = 0
    if (adjustType === 'mandatory') {
      if (String(incurredYuan).trim() === '') {
        dialog.alert('必选加价必须填写已产生检测/前置工时费')
        return
      }
      const n = parseFloat(incurredYuan)
      if (isNaN(n) || n <= 0) {
        dialog.alert('必选加价必须填写已产生检测/前置工时费')
        return
      }
      incurredCents = Math.round(n * 100)
      if (incurredCents > newQuoteCents) { dialog.alert('已产生工时费不能超过新报价'); return }
    }
    const payload = {
      new_quote_cents: newQuoteCents,
      adjust_labor_cents: labor,
      adjust_material_cents: material,
      adjust_logistics_cents: logistics,
      adjust_type: adjustType,
      adjust_note: note,
    }
    if (adjustType === 'mandatory') payload.incurred_cents = incurredCents
    setSubmitting(true)
    try {
      const res = await apiFetch(`${baseUrl}/repair-services/${serviceId}/adjust`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload),
      })
      const result = await res.json()
      if (result.code === 20000) {
        const d = result.data || {}
        const baseMsg = `加价申请已提交，用户确认后补差价 ¥${formatCents(d.payable_cents || 0)}`
        dialog.alert(adjustType === 'optional' ? `${baseMsg}；用户不接受仍可按原报价继续维修` : baseMsg)
        if (onSubmitted) onSubmitted()
      } else {
        dialog.alert(resolveErrorMessage(result))
      }
    } catch (e) {
      dialog.alert(resolveErrorMessage(e))
    }
    setSubmitting(false)
  }

  return (
    <View style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
      <Text style={labelStyle}>{`原报价：工时费 ¥${formatCents(baseLabor)} + 物料费 ¥${formatCents(baseMaterial)} + 物流费 ¥${formatCents(baseLogistics)} = ¥${formatCents(baseTotal)}`}</Text>
      <Text style={labelStyle}>加价类型（必选）</Text>
      {ADJUST_TYPES.map(opt => {
        const selected = adjustType === opt.value
        return (
          <View key={opt.value} onClick={() => setAdjustType(opt.value)}
            style={{ display: 'flex', flexDirection: 'row', alignItems: 'center', gap: 8, padding: 10, border: selected ? '1px solid #915F38' : '1px solid #E4E4E7', borderRadius: 8, backgroundColor: selected ? '#FDF6F0' : '#FFFFFF' }}>
            <View style={{ width: 16, height: 16, borderRadius: 999, boxSizing: 'border-box', border: selected ? '5px solid #915F38' : '1px solid #D4D4D8' }} />
            <View style={{ display: 'flex', flexDirection: 'column', flex: '1 1 0%', minWidth: 0 }}>
              <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#3F3F46' }}>{opt.label}</Text>
              <Text style={{ fontSize: 11, color: '#71717A' }}>{opt.hint}</Text>
            </View>
          </View>
        )
      })}
      <Text style={labelStyle}>加价说明（必填，≤200 字）</Text>
      <Textarea value={adjustNote} maxlength={200} onInput={e => setAdjustNote(getInputValue(e))}
        placeholder="请说明加价理由/费用依据" style={textareaStyle} />
      <Text style={labelStyle}>新工时费（全量，含原价）</Text>
      <Input style={inputStyle} {...amountInputProps} value={laborYuan}
        onInput={e => setLaborYuan(getInputValue(e))} placeholder="全量，如 250" />
      {laborBelowBase && (
        <Text style={{ fontSize: 11, color: '#B45309' }}>{`工时费低于原报价 ¥${formatCents(baseLabor)}`}</Text>
      )}
      <Text style={labelStyle}>新物料费（全量，含原价，可空）</Text>
      <Input style={inputStyle} {...amountInputProps} value={materialYuan}
        onInput={e => setMaterialYuan(getInputValue(e))} placeholder="全量，如 30" />
      {materialBelowBase && (
        <Text style={{ fontSize: 11, color: '#B45309' }}>{`物料费低于原报价 ¥${formatCents(baseMaterial)}`}</Text>
      )}
      <Text style={labelStyle}>新物流费（全量，含原预估）</Text>
      <Input style={inputStyle} {...amountInputProps} value={logisticsYuan}
        onInput={e => setLogisticsYuan(getInputValue(e))} placeholder="全量，如 50" />
      {logisticsBelowBase && (
        <Text style={{ fontSize: 11, color: '#B45309' }}>{`物流费低于原报价 ¥${formatCents(baseLogistics)}`}</Text>
      )}
      <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
        <Text style={labelStyle}>新总价（全量）</Text>
        <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B' }}>{`¥${formatCents(totalCents)}`}</Text>
      </View>
      <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
        <Text style={labelStyle}>本次增加</Text>
        <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B' }}>{delta < 0 ? `-¥${formatCents(-delta)}` : `+¥${formatCents(delta)}`}</Text>
      </View>
      {belowBase && (
        <Text style={{ fontSize: 12, color: '#DC2626' }}>{`新总价不能低于原报价合计（¥${formatCents(baseTotal)}）`}</Text>
      )}
      {adjustType === 'mandatory' && (
        <>
          <Text style={labelStyle}>已产生检测/前置工时费（元，必填；用户拒绝时从退款扣除）</Text>
          <Input style={inputStyle} {...amountInputProps} value={incurredYuan}
            onInput={e => setIncurredYuan(getInputValue(e))} placeholder="如 50" />
        </>
      )}
      {adjustType === 'optional' && (
        <Text style={{ fontSize: 11, color: '#71717A' }}>用户不接受时仍按原报价继续基础维修</Text>
      )}
      <Button disabled={submitting || belowBase} onClick={submit}
        style={{ ...btnStyle, opacity: (submitting || belowBase) ? 0.5 : 1 }}>
        {submitting ? '处理中...' : '提交加价申请'}
      </Button>
      {onCancel && (
        <Button disabled={submitting} onClick={onCancel} style={btnSecondaryStyle}>取消</Button>
      )}
    </View>
  )
}
