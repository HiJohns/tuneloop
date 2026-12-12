// #3276：商户级邀请「邀请身份」的唯一 owner。
//
// 背景（Owner 裁定 comment #4，2026-12-10）：PC 邀请必须让管理员显式选择
// 「邀请后担任什么角色」。后端 `POST /api/admin/merchants/:id/invites`
// （`backend/handlers/member_invite_2114.go`）只区分两种 kind：
//   - `merchant_staff`      → role = merchant_staff（商户直属员工）
//   - `repair_technician`   → role = repair_technician（维修师傅，商户级）
//   - 其它（`default`）     → 静默降级 `merchant_member` / `role=member`
// 因为未知 kind 会被后端静默放宽语义，前端必须在此模块做白名单收口
// （D5）：页面/组件禁止再写字面量 kind 或自己的 options 数组。

// 顺序即 UI 顺序，必须与后端 `switch kind` 的两个 case 逐字一致。
export const MERCHANT_INVITE_KINDS = ['merchant_staff', 'repair_technician']

// 缺省邀请身份：进入弹窗时不替用户猜「维修师傅」。
export const DEFAULT_INVITE_KIND = 'merchant_staff'

// 下拉选项的 label 唯一 owner（维修师傅沿用 ROLE_LABEL.repair_technician 用词）。
export const INVITE_KIND_OPTIONS = [
  { value: 'merchant_staff', label: '直属员工' },
  { value: 'repair_technician', label: '维修师傅' },
]

// 「创建维修师」撞库（#2402 死路径）的收敛文案：必须同时给出
// 入口锚点（直属成员管理）与身份锚点（维修师傅），否则用户仍然无路可走。
export const TECH_INVITE_HINT =
  '该手机号/邮箱/登录名已被占用，无法直接创建维修师；' +
  '请到「直属成员管理」→「邀请直属成员」，把「邀请身份」选为「维修师傅」后发送邀请。'

// normalizeInviteKind：仅白名单值原样返回，其余（空/未知/非字符串）一律回落缺省。
// 禁止透传：后端 `default` 分支会把未知 kind 静默降级为 `merchant_member`。
export function normalizeInviteKind(kind) {
  if (typeof kind !== 'string') return DEFAULT_INVITE_KIND
  return MERCHANT_INVITE_KINDS.includes(kind) ? kind : DEFAULT_INVITE_KIND
}

// buildMerchantInvitePayload：三处邀请发送点的唯一出口。
// 入参缺失不抛错（identifier 非字符串 → ''，交给既有 required 校验拦截）。
export function buildMerchantInvitePayload({ identifier, kind } = {}) {
  return {
    identifier: String(identifier ?? '').trim(),
    kind: normalizeInviteKind(kind),
  }
}
