// #2939：网点成员管理「添加成员」的 need-apply 判定与申请 payload 派生（纯函数）。
//
// 背景：#2114 P2/P3 让「未注册 / 非本商户成员」的添加请求返回 `40311`，PC 客户端应据此
// 弹「是否提出加入申请？」。但后端把 `40311` 挂在 **HTTP 403** 上，而传输层
// `services/apiError.js::resolveHttpFailure`（#2563 契约）对 403 返回 `kind: 'throw'`，
// 于是组件里 `response.code === 40311` 的响应分支永远走不到，最终被 catch 的
// `message.error('操作失败')` 吞成通用 toast。`40911` 是 **HTTP 409** → result 对象，
// 响应分支可达。
//
// 因此判定必须同时覆盖两种错误形态，且放在 catch 侧（不改 403 → throw 的全站契约：
// 回退会让 256 个无 else 分支的调用点静默成功，属红线）。
//
// 本模块不做 IO、不依赖 React / antd，可直接 `node --test` 覆盖。

// 需要「提交加入申请」的业务码：40311（P2/P3 非本商户成员）、40911（跨租户 direct bind）。
export const NEED_APPLY_CODES = [40311, 40911]

/**
 * 传输层抛出的错误是否属于「需提交加入申请」。
 *
 * 只认 `name === 'ApiError'`（#2563 抛出的唯一形态）且 `code ∈ NEED_APPLY_CODES`；
 * `null` / 非对象 / 非数字 code / 非 ApiError（如断网 TypeError）一律 false。
 * 绝不抛异常——它是 catch 分支里的守卫，自身崩溃会再次吞掉原始错误。
 */
export function isNeedApplyError(error) {
  if (!error || typeof error !== 'object') return false
  if (error.name !== 'ApiError') return false
  const code = error.code
  if (typeof code !== 'number' || !Number.isFinite(code)) return false
  return NEED_APPLY_CODES.includes(code)
}

const firstNonEmpty = (...values) => {
  for (const value of values) {
    const text = typeof value === 'string' ? value.trim() : ''
    if (text) return text
  }
  return ''
}

/**
 * 派生 `POST /api/sites/:id/members/apply` 的请求体（D3 口径，与改动前逐字一致）。
 *
 * - `existing`（已有账号）：手机号 → 邮箱 → 用户名
 * - `new`（新账号）：手机号 → 邮箱（新账号没有用户名可用）
 *
 * 返回值恒为 `{ identifier, role }`；`trim` 在这里做一次，调用方不必重复。
 */
export function buildSiteApplyPayload({ formMode, phone, email, username, role } = {}) {
  const identifier = formMode === 'existing'
    ? firstNonEmpty(phone, email, username)
    : firstNonEmpty(phone, email)
  return { identifier, role }
}
