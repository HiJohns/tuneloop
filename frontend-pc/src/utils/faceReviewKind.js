// #3166: 实名审核队列批次 kind 的唯一中文词表。
// registration（缺省）/ second_doc / identity（身份证复审）以外的未知值按注册核身处理。
export function faceReviewKindLabel(kind) {
  if (kind === 'identity') return '身份证复审'
  if (kind === 'second_doc') return '第二证件复审'
  return '注册核身'
}

// #3548: 队列行级「审核类型」完整标签（与历史 Tab 的短标签区分）。
export function faceReviewQueueLabel(kind) {
  if (kind === 'identity') return '身份证复审（身份证正反面）'
  if (kind === 'second_doc') return '第二证件复审（仅第二证件照）'
  return '实名核身审核（身份证+人脸）'
}

// #3548/#3826: 审核对话框标题随批次类型变化（record 为 null/缺省时按 registration）。
// #3826 起对话框为中性「审核…」对话框（内含通过/拒绝），不再用旧「通过…」标题。
export function faceReviewReviewTitle(record) {
  const kind = record && record.kind
  if (kind === 'identity') return '审核身份证复审'
  if (kind === 'second_doc') return '审核第二证件复审'
  return '审核实名核身'
}

export function faceReviewRejectTitle(record) {
  const kind = record && record.kind
  if (kind === 'identity') return '驳回身份证复审'
  if (kind === 'second_doc') return '驳回第二证件复审'
  return '驳回实名核身审核'
}
