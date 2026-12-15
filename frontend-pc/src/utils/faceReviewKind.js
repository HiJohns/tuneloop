// #3166: 实名审核队列批次 kind 的唯一中文词表。
// registration（缺省）/ second_doc / identity（身份证复审）以外的未知值按注册核身处理。
export function faceReviewKindLabel(kind) {
  if (kind === 'identity') return '身份证复审'
  if (kind === 'second_doc') return '第二证件复审'
  return '注册核身'
}
