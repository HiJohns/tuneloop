// #3298：PC 实名审核弹窗的纯函数层（选项集 / 门控 / 载荷 / 校验）。
//
// 这里是「结构化驳回码」在前端的唯一来源：REJECT_CODE_OPTIONS 必须与后端
// backend/handlers/face_review.go 的 validRejectCode 逐字一致（R6 码表一致性断言
// 把两侧钉死，前端多一个后端不认的码会让员工提交必 400）。
//
// 姓名一致性确认（name_matches_id_card）只能来自员工勾选：canSubmitApprove 与
// buildApprovePayload 都不读取任何预填/OCR 字段，预填无法把确认态置为 true。
//
// #3562：第二证件复审批次只复核证件照与用户所选类型（只读展示，审核端不选择类型、
// 不提交 second_doc_type、无介绍信门禁、不要求姓名确认）。

// 结构化驳回类型（5 值，与后端 validRejectCode 同序同值）。
export const REJECT_CODE_OPTIONS = [
  { value: 'name_mismatch', label: '姓名与身份证不一致' },
  { value: 'id_photo_unclear', label: '身份证照片不清晰或不完整' },
  { value: 'selfie_mismatch', label: '自拍与本人或证件照不符' },
  { value: 'id_expired', label: '身份证已过期' },
  { value: 'other', label: '其他（见审核备注）' },
]

export const REJECT_CODE_VALUES = REJECT_CODE_OPTIONS.map((option) => option.value)

export const REJECT_CODE_LABELS = REJECT_CODE_OPTIONS.reduce((acc, option) => {
  acc[option.value] = option.label
  return acc
}, {})

// #3604: 第二证件复审（kind=second_doc）的驳回归属语义——wire 值枚举不变，
// 文案与前端弹窗选项按 kind 切换；标签与后端 secondDocRejectCodeText 逐字一致。
export const SECOND_DOC_REJECT_CODE_LABELS = {
  name_mismatch: '第二证件信息与提交信息不一致',
  id_photo_unclear: '第二证件照片不清晰或不完整',
  selfie_mismatch: '第二证件照片与提交信息不符',
  id_expired: '第二证件已过期',
  other: '其他（见审核备注）',
}

export const SECOND_DOC_REJECT_CODE_OPTIONS = [
  { value: 'id_photo_unclear', label: SECOND_DOC_REJECT_CODE_LABELS.id_photo_unclear },
  { value: 'other', label: SECOND_DOC_REJECT_CODE_LABELS.other },
]

export const SECOND_DOC_REJECT_CODE_VALUES = SECOND_DOC_REJECT_CODE_OPTIONS.map((option) => option.value)

// #3604: 驳回弹窗按批次 kind 选择选项集；仅 second_doc 收敛为 2 项，其余保持全局 5 项。
export function rejectCodeOptionsForKind(kind) {
  return kind === 'second_doc' ? SECOND_DOC_REJECT_CODE_OPTIONS : REJECT_CODE_OPTIONS
}

// #3562: 第二证件类型由用户提交（student/teacher/work/other），审核端只读展示，
// 不选择类型、不提交 `second_doc_type`。
export const SECOND_DOC_TYPE_LABELS = {
  student: '学生证',
  teacher: '教职工证',
  work: '工作证',
  other: '其他',
}

// #3562: 空值（历史数据）→ 未指定（历史数据）；已知 code → 中文；未知历史值 → 原串。
export function secondDocTypeLabel(value) {
  const key = String(value == null ? '' : value).trim()
  if (!key) return '未指定（历史数据）'
  return SECOND_DOC_TYPE_LABELS[key] || key
}

// #3603: 队列合并列「认证对象」的历史空类型兼容文案（队列不能空白/显示 `-`/误显身份证）。
export const SECOND_DOC_UNSET_TARGET_LABEL = '第二证件（未指定类型）'

// #3603: 队列合并列取值——second_doc 显示用户所选类型（未知历史值回退原串），
// 历史空类型显示固定兼容文案；非 second_doc 的「身份证」由调用方处理。
export function secondDocTargetLabel(value) {
  const key = String(value == null ? '' : value).trim()
  if (!key) return SECOND_DOC_UNSET_TARGET_LABEL
  return secondDocTypeLabel(key)
}

export const ID_CARD_PATTERN = /^\d{17}[\dX]$/

export const NAME_CONFIRM_LABEL = '我已核对：身份证上的姓名与上方姓名一致'
export const NAME_CONFIRM_HINT = '未确认姓名一致性不能通过；如不一致请驳回（选择「姓名与身份证不一致」）'

export function rejectCodeLabel(code, kind) {
  if (kind === 'second_doc') return SECOND_DOC_REJECT_CODE_LABELS[code] || '-'
  return REJECT_CODE_LABELS[code] || '-'
}

// 注册核身批次（kind != second_doc）必须核对姓名；第二证件复审批次无姓名录入对象（D1）。
export function isNameConfirmRequired(record) {
  return Boolean(record) && record.kind !== 'second_doc'
}

function trimmed(value) {
  return String(value == null ? '' : value).trim()
}

// 通过弹窗的表单校验（不含姓名确认门，确认门见 canSubmitApprove）。
export function validateApproveForm({
  record,
  realName,
  idCardNo,
  idCardExpire,
  idCardAuthority,
  idCardAddress,
} = {}) {
  if (!record) {
    return { ok: false, errors: { record: '缺少审核批次' }, message: '缺少审核批次' }
  }
  const errors = {}
  // #3562：second_doc 复审批次无类型选择/介绍信门槛，只需复核证件照（D1：也不要求姓名确认）。
  if (record.kind === 'second_doc') {
    // no-op：仅复核证件照
  } else if (!record.id_info_collected) {
    if (!trimmed(realName)) errors.real_name = '请填写真实姓名'
    if (!trimmed(idCardNo)) {
      errors.id_card_no = '请填写身份证号'
    } else if (!ID_CARD_PATTERN.test(trimmed(idCardNo))) {
      errors.id_card_no = '身份证号格式不正确（18 位，末位可为 X）'
    }
    if (!trimmed(idCardExpire)) errors.id_card_expire = '请填写身份证有效期'
    if (!trimmed(idCardAuthority)) errors.id_card_authority = '请填写签发机关'
    if (!trimmed(idCardAddress)) errors.id_card_address = '请填写证件住址'
  }
  const ok = Object.keys(errors).length === 0
  return { ok, errors, message: ok ? '' : Object.values(errors)[0] }
}

// 通过按钮门控：表单合法 + （注册核身）员工已勾选姓名一致。
export function canSubmitApprove({
  record,
  nameConfirmed,
  realName,
  idCardNo,
  idCardExpire,
  idCardAuthority,
  idCardAddress,
} = {}) {
  const form = validateApproveForm({
    record,
    realName,
    idCardNo,
    idCardExpire,
    idCardAuthority,
    idCardAddress,
  })
  const needsConfirm = isNameConfirmRequired(record)
  const confirmed = nameConfirmed === true
  const ok = form.ok && (!needsConfirm || confirmed)
  let message = ''
  if (!ok) {
    message = needsConfirm && !confirmed && form.ok ? NAME_CONFIRM_HINT : form.message
  }
  return { ok, needsConfirm, confirmed, form, message }
}

// 通过请求载荷（唯一来源）。注册核身 approve 必带 name_matches_id_card: true。
export function buildApprovePayload({
  record,
  nameConfirmed,
  realName,
  idCardNo,
  idCardExpire,
  idCardAuthority,
  idCardAddress,
} = {}) {
  const payload = { action: 'approve' }
  // #3562：第二证件复审只置认证态 —— 不带 second_doc_type（用户类型为权威），也不带姓名确认（D1）。
  if (record && record.kind === 'second_doc') {
    return payload
  }
  if (!record || !record.id_info_collected) {
    payload.real_name = trimmed(realName)
    payload.id_card_no = trimmed(idCardNo)
    payload.id_card_expire = trimmed(idCardExpire)
    payload.id_card_authority = trimmed(idCardAuthority)
    payload.id_card_address = trimmed(idCardAddress)
  }
  if (nameConfirmed === true) {
    payload.name_matches_id_card = true
  }
  return payload
}

// 驳回弹窗校验：类型必须选；仅「其他（见审核备注）」要求填写原因（#3547）。
// #3604: second_doc 仅允许第二证件选项集（2 项），其余 kind 保持全局 5 项。
export function validateRejectForm({ rejectCode, reason, kind } = {}) {
  const allowed = kind === 'second_doc' ? SECOND_DOC_REJECT_CODE_VALUES : REJECT_CODE_VALUES
  const errors = {}
  if (!trimmed(rejectCode)) {
    errors.reject_code = '请选择驳回类型'
  } else if (!allowed.includes(rejectCode)) {
    errors.reject_code = '驳回类型无效'
  }
  if (rejectCode === 'other' && !trimmed(reason)) errors.reason = '请填写驳回原因'
  const ok = Object.keys(errors).length === 0
  return { ok, errors, message: ok ? '' : Object.values(errors)[0] }
}

export function buildRejectPayload({ rejectCode, reason } = {}) {
  return { action: 'reject', reject_code: rejectCode, reason: trimmed(reason) }
}

// 历史列表/详情的「姓名一致性」展示（旧记录没有留痕 → 未记录，不推断为已确认）。
export function nameConsistencyLabel(item) {
  if (!item || item.name_checked !== true) return '未记录'
  return item.name_consistency === 'matched' ? '已确认一致' : '已确认'
}

// #3876: merged review (row-level primary/second decisions + confirm/cancel).
// Pure decision/payload helpers shared by the PC dialog and tests.
export function primaryRowFormValid({ record, realName, idCardNo, idCardExpire, idCardAuthority, idCardAddress } = {}) {
  if (!record) return { ok: false, message: '缺少审核批次' }
  const errors = {}
  if (!record.id_info_collected) {
    if (!trimmed(realName)) errors.real_name = '请填写真实姓名'
    if (!trimmed(idCardNo)) {
      errors.id_card_no = '请填写身份证号'
    } else if (!ID_CARD_PATTERN.test(trimmed(idCardNo))) {
      errors.id_card_no = '身份证号格式不正确（18 位，末位可为 X）'
    }
    if (!trimmed(idCardExpire)) errors.id_card_expire = '请填写身份证有效期'
    if (!trimmed(idCardAuthority)) errors.id_card_authority = '请填写签发机关'
    if (!trimmed(idCardAddress)) errors.id_card_address = '请填写证件地址'
  }
  const ok = Object.keys(errors).length === 0
  return { ok, errors, message: ok ? '' : Object.values(errors)[0] }
}

export function rejectDecisionValid({ code, reason, kind } = {}) {
  const allowed = kind === 'second_doc' ? SECOND_DOC_REJECT_CODE_VALUES : REJECT_CODE_VALUES
  if (!trimmed(code)) return { ok: false, message: '请选择驳回类型' }
  if (!allowed.includes(String(code).trim())) return { ok: false, message: '驳回类型无效' }
  if (code === 'other' && !trimmed(reason)) return { ok: false, message: '选择「其他」时请填写驳回原因' }
  return { ok: true, message: '' }
}

export function canSubmitMergedReview({
  record,
  primaryDecision,
  secondDecision,
  nameConfirmed,
  primaryRejectCode,
  primaryRejectReason,
  secondRejectCode,
  secondRejectReason,
  realName,
  idCardNo,
  idCardExpire,
  idCardAuthority,
  idCardAddress,
} = {}) {
  if (!record) return { ok: false, message: '缺少审核批次' }
  const isSecondOnly = record.kind === 'second_doc'
  const includesSecond = Boolean(record.includes_second_doc) || isSecondOnly
  if (isSecondOnly) {
    if (secondDecision !== 'accepted' && secondDecision !== 'rejected') {
      return { ok: false, message: '请选择第二证件审核结果' }
    }
    if (secondDecision === 'rejected') {
      const v = rejectDecisionValid({ code: secondRejectCode, reason: secondRejectReason, kind: 'second_doc' })
      if (!v.ok) return v
    }
    return { ok: true, message: '' }
  }
  if (primaryDecision !== 'accepted' && primaryDecision !== 'rejected') {
    return { ok: false, message: '请选择身份证审核结果（接受/拒绝）' }
  }
  if (primaryDecision === 'accepted') {
    if (nameConfirmed !== true) return { ok: false, message: NAME_CONFIRM_HINT }
    const form = primaryRowFormValid({
      record, realName, idCardNo, idCardExpire, idCardAuthority, idCardAddress,
    })
    if (!form.ok) return form
    if (includesSecond && secondDecision !== 'accepted' && secondDecision !== 'rejected') {
      return { ok: false, message: '请选择第二证件审核结果' }
    }
    if (includesSecond && secondDecision === 'rejected') {
      const v = rejectDecisionValid({ code: secondRejectCode, reason: secondRejectReason, kind: 'second_doc' })
      if (!v.ok) return v
    }
    return { ok: true, message: '' }
  }
  // primary rejected
  const pv = rejectDecisionValid({ code: primaryRejectCode, reason: primaryRejectReason, kind: 'registration' })
  if (!pv.ok) return pv
  if (includesSecond) {
    if (secondDecision !== 'retained' && secondDecision !== 'rejected') {
      return { ok: false, message: '请选择第二证件保留或拒绝' }
    }
    if (secondDecision === 'rejected') {
      const sv = rejectDecisionValid({ code: secondRejectCode, reason: secondRejectReason, kind: 'second_doc' })
      if (!sv.ok) return sv
    }
  }
  return { ok: true, message: '' }
}

export function buildMergedReviewPayload({
  record,
  sessionToken,
  primaryDecision,
  secondDecision,
  nameConfirmed,
  primaryRejectCode,
  primaryRejectReason,
  secondRejectCode,
  secondRejectReason,
  realName,
  idCardNo,
  idCardExpire,
  idCardAuthority,
  idCardAddress,
} = {}) {
  const token = sessionToken || (record && record.session_token) || ''
  const isSecondOnly = record && record.kind === 'second_doc'
  const includesSecond = Boolean(record && record.includes_second_doc) || isSecondOnly
  const payload = { session_token: token }
  if (isSecondOnly) {
    payload.primary = {}
    payload.second_doc = {
      decision: secondDecision,
      ...(secondDecision === 'rejected' ? {
        reject_code: primaryOr(secondRejectCode),
        reason: trimmed(secondRejectReason),
      } : {}),
    }
    return payload
  }
  const primary = { decision: primaryDecision }
  if (primaryDecision === 'accepted') {
    if (record && !record.id_info_collected) {
      primary.real_name = trimmed(realName)
      primary.id_card_no = trimmed(idCardNo)
      primary.id_card_expire = trimmed(idCardExpire)
      primary.id_card_authority = trimmed(idCardAuthority)
      primary.id_card_address = trimmed(idCardAddress)
    }
    payload.name_matches_id_card = nameConfirmed === true
  } else {
    primary.reject_code = primaryOr(primaryRejectCode)
    primary.reason = trimmed(primaryRejectReason)
  }
  payload.primary = primary
  if (includesSecond) {
    payload.second_doc = { decision: secondDecision }
    if (secondDecision === 'rejected') {
      payload.second_doc.reject_code = primaryOr(secondRejectCode)
      payload.second_doc.reason = trimmed(secondRejectReason)
    }
  }
  return payload
}

function primaryOr(v) {
  return trimmed(v)
}

export function reviewTargetLabel(record) {
  if (!record) return '身份证'
  if (record.review_target) return record.review_target
  const includesSecond = Boolean(record.includes_second_doc) || record.kind === 'second_doc'
  if (record.kind === 'second_doc') return secondDocTargetLabel(record.second_doc_type || record.id_photo_other_type)
  if (includesSecond) return `身份证和${secondDocTypeLabel(record.second_doc_type || record.id_photo_other_type)}`
  return '身份证'
}
