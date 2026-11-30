// #2480 v2（D5/D7）：业务可纠正冲突的判定与文案（唯一口径）。
//
// 「业务可纠正」= 用户改一个输入就能重试的 4xx 冲突。这类错误必须用**持久提示**
// （FormConflictAlert）而非 3 秒 toast，否则用户读不完就消失（#2480 Owner 追加期望 ②）。
//
// 40901/40902 明确**排除**：一人一号 / 既有账户需要用户「选择」而非「改输入」，
// 且两页已有 Modal 引导分支（D4）。
//
// #2729：追加 IAM namespace 级唯一性冲突（用户的输入改一下即可重试）——
//   40911 用户名/登录名重复、40913 手机号重复、40914 邮箱重复
//   （backend/handlers/user_staff.go respondIAMCreateConflict）。
// 40911 **双语义**：除用户名冲突外，site_member.go / merchant_member.go 也用它表示
// 「跨租户禁止 direct bind」（`data.need_invite`，需邀请而非改输入）。那两个消费页
// 已在 rubric 之前用专用分支拦截该形态（SiteMemberManagement.jsx / MerchantMemberManagement.jsx），
// 因此本白名单不需为它加特判（D2），双语义写进 docs/spec/api/api.md 码表。
// 40910（未细分 IAM 冲突）/40901/40902 仍**排除**：它们要求「本人登录自助加入/
// 既有账户 Modal」，不是改输入即可重试。

// #2729：CJK 口径复用 services/errorMessages.js 的唯一 owner（与 resolveErrorMessage
// L2 同规则），禁止在本模块另写正则。
import { isHumanReadableMessage } from '../services/errorMessages.js'

export const BUSINESS_CORRECTABLE_CODES = [40002, 40004, 40005, 40900, 40911, 40913, 40914]

// 损坏输入（null / undefined / 非对象 / 非数字 code）一律 false，不抛错。
export function isBusinessCorrectableConflict(result) {
  if (!result || typeof result !== 'object') return false
  const code = Number(result.code)
  if (!Number.isFinite(code)) return false
  return BUSINESS_CORRECTABLE_CODES.includes(code)
}

// 文案：后端具体 message 优先（含 CJK 的可读文案），否则用调用点给的兜底文案。
//
// #2729 / #2504：ASCII-only message（英文机器串、上游 `err.Error()` 拼接的诊断串）一律
// **不得**成为用户可见文案 —— 它既不含可操作原因，还会把真实原因（如「该员工已是本商户
// 的维修师」）遮蔽成通用数据冲突。
export function conflictText(result, fallback = '请修改后重新提交') {
  const raw = result && typeof result === 'object' ? result.message : ''
  const message = typeof raw === 'string' ? raw.trim() : ''
  return isHumanReadableMessage(message) ? message : fallback
}
