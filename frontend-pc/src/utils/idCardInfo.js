// #3519：PC 用户详情身份证信息区块的唯一判定（完整实名 5 项 + 编辑态）。
//
// 完整实名信息 = real_name / id_card_no / id_card_expire / id_card_authority /
// id_card_address TrimSpace 后均非空（与后端 userHasCompleteIDInfo 同口径）。
// 已核身但缺项：允许补录有效期/签发机关/住址，姓名与证号锁定不可改；
// 已核身且完整：整块只读，无保存按钮。

export const ID_CARD_FIELDS = [
  'real_name',
  'id_card_no',
  'id_card_expire',
  'id_card_authority',
  'id_card_address',
]

function valueOf(user, field) {
  if (!user) return ''
  const raw = user[field]
  return String(raw == null ? '' : raw).trim()
}

export function isIdCardComplete(user) {
  if (!user) return false
  return ID_CARD_FIELDS.every((field) => valueOf(user, field) !== '')
}

export function resolveIdCardEditState(user) {
  const complete = isIdCardComplete(user)
  const faceVerified = Boolean(user && user.face_verified)
  if (faceVerified) {
    if (complete) {
      return {
        complete: true,
        readOnly: true,
        lockIdentity: true,
        canSave: false,
        showIncompleteTag: false,
      }
    }
    return {
      complete: false,
      readOnly: false,
      lockIdentity: true,
      canSave: true,
      showIncompleteTag: true,
    }
  }
  // 未核身：已采集（有姓名）或仅上传证件照（待采集）均维持既可编辑既有分支。
  return {
    complete,
    readOnly: false,
    lockIdentity: false,
    canSave: true,
    showIncompleteTag: false,
  }
}
