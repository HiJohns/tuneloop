// #3261：网点类型（sites.type）的唯一判定源。
//
// 后端枚举口径见 docs/spec/api/api.md：direct（默认）/ franchise / transit；
// partner（历史第三类门店）暂不支持，传值返回 40002。PC 端此前把三个中文字面量
// 当 Select value 提交，导致枚举不同源、详情页直出英文原值。
// 页面只允许调用本模块，禁止再内联枚举字面量或映射表。

export const SITE_TYPE_LABELS = {
  direct: '直营店',
  franchise: '加盟店',
  transit: '中转网点',
}

// 「加盟店」在建店流程开放前一律 disabled（依赖 IAM 独立组织模型 beaconiam#509）。
export const FRANCHISE_CLOSED_LABEL = '加盟店（暂未开放）'

export const FRANCHISE_CLOSED_HINT =
  '加盟店暂未开放：待 IAM 组织独立性模型（HiJohns/beaconiam#509）就绪后开放'

const normalize = (value) => (value === null || value === undefined ? '' : String(value).trim())

// 展示映射：空 → '-'；已知枚举 → 中文；其他（含批量导入遗留的中文原值）→ 原值。
export function siteTypeLabel(value) {
  const key = normalize(value)
  if (!key) return '-'
  return SITE_TYPE_LABELS[key] || key
}

// 下拉选项：创建态只有「直营店」可选，「加盟店」保留但 disabled，永不出 partner 项。
// 编辑态把存量 franchise 显示为纯「加盟店」（存量不是「未开放」）；
// 当前值不在已知枚举（transit / 遗留中文）→ 追加一条只读选项，避免 antd 直出原值。
export function buildTypeOptions({ mode = 'create', currentValue = '' } = {}) {
  const current = normalize(currentValue)
  const franchiseLabel =
    mode === 'edit' && current === 'franchise'
      ? SITE_TYPE_LABELS.franchise
      : FRANCHISE_CLOSED_LABEL

  const options = [
    { value: 'direct', label: SITE_TYPE_LABELS.direct, disabled: false },
    { value: 'franchise', label: franchiseLabel, disabled: true },
  ]

  if (current && !options.some((option) => option.value === current)) {
    options.push({ value: current, label: siteTypeLabel(current), disabled: true })
  }

  return options
}

// 创建态：表单里选不到其它值，任何输入（含空/清空/遗留值）一律落 direct。
export function resolveCreateSiteType() {
  return 'direct'
}

// 提交 payload：编辑态不写 type（后端 #3260 缺省保留原值），创建态恒 direct。
export function buildSitePayload({ values = {}, mode = 'create', editingSite = null } = {}) {
  const payload = {
    name: values.name,
    address: values.address || '',
    phone: values.phone || '',
    postal_code: values.postal_code || '',
    parent_id: editingSite ? editingSite.parent_id : undefined,
    transit_site_id: values.transit_site_id || '',
    merchant_id: values.merchant_id || '',
  }

  if (mode !== 'edit') {
    payload.type = resolveCreateSiteType(values.type)
  }

  return payload
}
