import { useEffect, useCallback } from 'react'
import { getToken, parseJWT, apiFetch } from '../services/api'
import { storage, env, useDidShow } from '../platform'

// #3004（纠正 #2202）：**浏览放行**。本 hook 只负责把 `id_verify_status` 写入缓存，
// 供 VerifyWarningBar 等展示层消费；**不得**做任何导航。
// 旧口径（#2202「未实名顾客被全局拉回核身页」）已由本单废弃：强制实名 = 不能下单，
// 不是不能浏览。拦截发生在下单/支付调用点（40310 → 可关闭对话框，见 #3005）。
// 导出签名（useIdentityGuard / setIdentityVerifyCache）保持不变：54 个
// pages-weapp/**/index.tsx 薄壳零改动。
const CACHE_KEY = 'identity_verify_cache'

function isPureCustomer() {
  const payload = parseJWT(getToken())
  return payload?.role === 'USER' && !payload?.oid && !payload?.tid
}

export function setIdentityVerifyCache(status) {
  storage.setItem(CACHE_KEY, JSON.stringify({ status, ts: Date.now() }))
}

export function useIdentityGuard() {
  const check = useCallback(() => {
    if (!isPureCustomer()) return
    // 只刷新缓存；网络失败静默（浏览路径不得因核身查询失败而中断或跳转）。
    apiFetch(`${env.apiBaseUrl}/users/me`)
      .then(r => r.json())
      .then(data => {
        if (data.code === 20000 && data.data?.id_verify_status) {
          setIdentityVerifyCache(data.data.id_verify_status)
        }
      })
      .catch(() => {})
  }, [])

  useEffect(() => { check() }, [check])
  useDidShow(check)
}
