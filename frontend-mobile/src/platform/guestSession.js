// #3230: 冷启动静默登录（weapp 无 token 时调 POST /api/auth/wx-login）只接纳 role=GUEST。
//
// 后端把「只有 code」的请求当作静默游客通道（backend/handlers/auth.go WxLogin Channel 3），
// IAM 认得该 openid 时**原样返回真实账号令牌**。对「员工 + 顾客」双身份账号，IAM 的歧义判定
// 只看非 member relation，顾客角色可挂在 member relation 上 → 静默签出**员工**令牌。
// 旧实现无条件把 data.token 落盘 → 用户什么都没做，身份就从顾客变成员工。
//
// 因此静默通道只允许产生匿名游客身份；员工/顾客身份必须由用户在 account-select 显式选择。
export const SILENT_GUEST_ENDPOINT = '/auth/wx-login'

const DEFAULT_EXPIRES_IN = 2592000

export function isSilentGuestClaims(claims) {
  return !!claims && claims.role === 'GUEST'
}

function clearRefreshToken(storage) {
  try {
    storage.removeItem('refresh_token')
  } catch {
    // 清理失败不阻断启动
  }
}

// adoptSilentGuestSession 依赖注入（不直接 import platform/Taro，便于 Node 层断言）。
// 返回 { adopted: true } 或 { adopted: false, reason }；永不抛出。
export async function adoptSilentGuestSession({ request, storage, wxLogin, apiBaseUrl, parseJWT }) {
  const rejected = (reason) => ({ adopted: false, reason })
  try {
    const code = await wxLogin()
    if (!code) return rejected('no-code')

    const response = await request(`${apiBaseUrl}${SILENT_GUEST_ENDPOINT}`, {
      method: 'POST',
      body: JSON.stringify({ code }),
    })
    const result = await response.json()
    const token = result && result.code === 20000 && result.data ? result.data.token : ''
    if (!token) return rejected('no-token')

    const claims = parseJWT(token)
    if (!isSilentGuestClaims(claims)) {
      // 非 GUEST：丢弃令牌，并清陈旧 refresh_token（#2111 set-or-clear 口径；
      // 否则后续 401 会用旧 refresh token 静默续签成另一个身份）。
      clearRefreshToken(storage)
      return rejected('not-guest')
    }

    const expiresIn = Number(result.data.expires_in) > 0
      ? Number(result.data.expires_in)
      : DEFAULT_EXPIRES_IN
    storage.setItem('token', token)
    storage.setItem('token_expiry', String(Date.now() + expiresIn * 1000))
    if (result.data.refresh_token) storage.setItem('refresh_token', result.data.refresh_token)
    else storage.removeItem('refresh_token')
    return { adopted: true }
  } catch {
    // 静默游客登录失败不阻断浏览（与改造前行为一致）
    return rejected('error')
  }
}
