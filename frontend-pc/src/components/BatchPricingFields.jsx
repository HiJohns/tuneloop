// #2711：批量设价弹窗的渲染唯一 owner（依赖态 / 缩进 / 提示文案 / 开关复位）。
//
// 两页（`pages/InstrumentStock.jsx`、`pages/admin/instrument/List.jsx`）只消费本组件，
// 禁止各自再写一份 `BATCH_PRICE_FIELDS.map` 或 info `Alert`（#2514/#2519 教训，D4）。
// 字段规格（含 `dependsOn` / `indent`）与可编辑判据都在 `utils/batchPricing.js`，
// 本组件不持有一份自己的字段列表（D8：缩进值也只从规格读取）。
//
// 依赖语义（#2711）：
//   - 「差额押金」从属于「押金（全额）」：父开关未开时子开关 disabled；
//   - 父开关关闭时把子项自动复位为关闭，避免「子项 enabled 但开关已 disabled」的死态；
//   - 提交体仍由 `buildBatchPricingPayload` 校验（本组件只负责渲染与复位）。

import { Alert, Form, InputNumber, Switch } from 'antd'

import { BATCH_PRICE_FIELDS, dependentFieldKeys, isBatchPricingFieldEditable } from '../utils/batchPricing'

export const BATCH_PRICING_INFO =
  '勾选要修改的项并填写金额；未勾选的项不会被改动。日租金/逾期日租金须大于 0，押金可为 0（显式零押金）。差额押金须先开启押金（全额），且不得大于全额押金。'

// enabledStateOf(getFieldValue) → 与 values 同形的 { [key]: { enabled } }，仅用于依赖判据。
function enabledStateOf(getFieldValue) {
  const state = {}
  BATCH_PRICE_FIELDS.forEach((field) => {
    state[field.key] = { enabled: !!getFieldValue([field.key, 'enabled']) }
  })
  return state
}

export default function BatchPricingFields({ form }) {
  return (
    <Form.Item noStyle shouldUpdate>
      {({ getFieldValue }) => {
        const enabledState = enabledStateOf(getFieldValue)
        return (
          <>
            <Alert type="info" showIcon style={{ marginBottom: 16 }} message={BATCH_PRICING_INFO} />
            {BATCH_PRICE_FIELDS.map((field) => (
              <div
                key={field.key}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: 12,
                  marginBottom: 12,
                  paddingLeft: field.indent || 0,
                }}
              >
                <Form.Item name={[field.key, 'enabled']} valuePropName="checked" noStyle>
                  <Switch
                    checkedChildren="改"
                    unCheckedChildren="不改"
                    disabled={!isBatchPricingFieldEditable(enabledState, field)}
                    onChange={(checked) => {
                      if (checked) return
                      dependentFieldKeys(field.key).forEach((childKey) => {
                        form?.setFieldValue?.([childKey, 'enabled'], false)
                      })
                    }}
                  />
                </Form.Item>
                <span style={{ width: 88 }}>{field.label}</span>
                <Form.Item noStyle shouldUpdate>
                  {({ getFieldValue: getFieldValueInner }) => (
                    <Form.Item name={[field.key, 'value']} noStyle>
                      <InputNumber
                        style={{ flex: 1 }}
                        min={0}
                        placeholder={field.unit}
                        disabled={!getFieldValueInner([field.key, 'enabled'])}
                      />
                    </Form.Item>
                  )}
                </Form.Item>
              </div>
            ))}
          </>
        )
      }}
    </Form.Item>
  )
}
