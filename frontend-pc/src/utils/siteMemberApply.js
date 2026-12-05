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

const DEFAULT_APPLY_ROLE = 'site_member'

const trimmedString = (value) => (typeof value === 'string' ? value.trim() : '')

/**
 * 派生 `POST /api/sites/:id/members/apply` 的请求体（#3122 结构化口径）。
 *
 * 契约：`{ name, username, email?, phone, position?, bio?, role, note? }`——姓名 /
 * 登录名 / 手机号必填；`email / position / bio / note` 空串**省略**；`role` 缺省
 * `site_member`。**不再产出 `identifier`**：用户名有独立字段，账户唯一性由后端的
 * username / phone / email 三字段预检负责（D3）。
 *
 * 签名保留 `formMode` 只为兼容既有 4 个调用点（`SiteMemberManagement` 的 existing/new
 * 分支）；结构化后两条分支产出同一集合——`existing` 不再把 `username` 当身份标识。
 * `trim` 在这里做一次，调用方不必重复。
 */
export function buildSiteApplyPayload(values = {}) {
  // `values.formMode` 仅保留兼容（existing/new 两分支产出同一集合），此处不读取。
  const { name, username, email, phone, position, bio, role, note } = values
  const payload = {
    name: trimmedString(name),
    username: trimmedString(username),
  }
  const trimmedEmail = trimmedString(email)
  if (trimmedEmail) payload.email = trimmedEmail
  payload.phone = trimmedString(phone)
  const trimmedPosition = trimmedString(position)
  if (trimmedPosition) payload.position = trimmedPosition
  const trimmedBio = trimmedString(bio)
  if (trimmedBio) payload.bio = trimmedBio
  payload.role = trimmedString(role) || DEFAULT_APPLY_ROLE
  const trimmedNote = trimmedString(note)
  if (trimmedNote) payload.note = trimmedNote
  return payload
}
