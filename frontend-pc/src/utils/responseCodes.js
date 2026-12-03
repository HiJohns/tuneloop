// #2841：业务成功码判定的唯一谓词。
//
// 背景：后端创建类端点返回 `20100`（HTTP 201），查询/更新返回 `20000`
// （HTTP 200）——例如 `POST /api/merchants` → `backend/handlers/merchant.go`
// 的 `c.JSON(http.StatusCreated, gin.H{"code": 20100, ...})`；全仓 13 个创建类
// 端点一致。而传输层（`frontend-pc/src/services/api.js`）对 2xx **原样返回**
// body，不把 `20100` 归一成 `20000`。
//
// 因此页面若用 `resp.code !== 20000` 判失败，会把**成功创建**当失败：
// #2841 现场即商户创建页弹「操作失败」并 return（不导航、不刷新列表）→ 用户
// 重复提交 → 撞 409 重名。
//
// 口径（`docs/spec/api/api.md` §1.3）：客户端必须以**成功码集合**判定，
// 禁止页面内联 `code !== 20000`。既有 20+ 处内联双码判定行为与本谓词等价，
// 按 Decision Lock D2 不在本单机械迁移。
export const SUCCESS_CODES = Object.freeze([20000, 20100])

/**
 * 响应是否为业务成功。
 *
 * 容忍损坏输入：`null`/`undefined`/非对象 → `false`（不抛错）；`code` 支持
 * 字符串数字（宽松数值相等）；缺失 `code` → `false`（fail-closed，避免把未知
 * 形状当成功）。
 *
 * @param {{code?: unknown}|null|undefined} resp
 * @returns {boolean}
 */
export function isBusinessSuccess(resp) {
  if (!resp || typeof resp !== 'object') return false
  if (!('code' in resp)) return false
  const code = Number(resp.code)
  return SUCCESS_CODES.includes(code)
}
