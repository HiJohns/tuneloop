// #3561: pure decision rule for deleting an ID / second-document photo.
// Copy is owned by docs/spec/ui/ui.md §2.25. Callers pass the server-derived
// verification state (/api/users/me) plus has_unreturned_rental.
const COPY_BLOCKED_RENTAL = '您有乐器未归还，不允许删除'
const COPY_CONFIRM_NO_LEASE = '删除后您将无法租赁乐器，确认吧？'
const COPY_CONFIRM_ID_APPLICATION_VOID = '删除后您提交的身份证认证申请将自动作废，是否确认？'
const COPY_CONFIRM_SECOND_DOC_APPLICATION_VOID = '删除后您提交的第二证件认证申请将自动作废，是否确认？'

export function resolveIdPhotoDeleteAction(side, context = {}) {
  const ctx = context || {}
  if (ctx.hasUnreturnedRental === true) {
    return { type: 'blocked', message: COPY_BLOCKED_RENTAL }
  }
  if (side === 'front' || side === 'back') {
    const verified = ctx.faceVerified === true || ctx.idVerifyStatus === 'verified'
    if (verified) {
      return { type: 'confirm', message: COPY_CONFIRM_NO_LEASE }
    }
    return { type: 'confirm', message: COPY_CONFIRM_ID_APPLICATION_VOID }
  }
  if (side === 'other') {
    const approved = ctx.otherApproved === true || ctx.idPhotoOtherStatus === 'approved'
    if (approved) {
      return { type: 'confirm', message: COPY_CONFIRM_NO_LEASE }
    }
    return { type: 'confirm', message: COPY_CONFIRM_SECOND_DOC_APPLICATION_VOID }
  }
  return { type: 'confirm', message: '删除后需重新上传并重新审核，确定删除该证件照？' }
}

export const ID_PHOTO_DELETE_COPY = {
  blockedRental: COPY_BLOCKED_RENTAL,
  confirmNoLease: COPY_CONFIRM_NO_LEASE,
  confirmIdApplicationVoid: COPY_CONFIRM_ID_APPLICATION_VOID,
  confirmSecondDocApplicationVoid: COPY_CONFIRM_SECOND_DOC_APPLICATION_VOID,
}
