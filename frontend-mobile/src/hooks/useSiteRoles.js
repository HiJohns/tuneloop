// #3722: 共享角色刷新 hook — BottomNav 等常驻组件唯一 owner。
// 角色来源 GET /site-members/me（= 网点角色 ∪ JWT fn_roles）。
// 刷新时机：挂载、平台 useDidShow（weapp tab switchTab 复显 / H5 pageshow + visibilitychange）、
// eventBus 'loginSuccess'（登录/切换登录点/切换账号）。
// 缓存按当前 token 隔离；token 变化/清除时丢弃旧角色与在途过期响应。
import { useCallback, useEffect, useRef, useState } from 'react'
import { apiFetch, getToken } from '../services/api'
import { env, eventBus, useDidShow } from '../platform'

let roleCache = { token: null, roles: null }
let inflight = { token: null, promise: null }

export function resetSiteRolesCache() {
  roleCache = { token: null, roles: null }
  inflight = { token: null, promise: null }
}

function cachedRolesFor(token) {
  if (!token) return null
  if (roleCache.token === token && Array.isArray(roleCache.roles)) return roleCache.roles
  return null
}

function fetchRolesFor(token) {
  if (inflight.token === token && inflight.promise) return inflight.promise
  const promise = (async () => {
    try {
      const resp = await apiFetch(`${env.apiBaseUrl}/site-members/me`)
      const res = await resp.json()
      if (res?.code === 20000) {
        return Array.isArray(res.data?.roles) ? res.data.roles : []
      }
      return null
    } catch {
      return null
    } finally {
      if (inflight.token === token && inflight.promise === promise) {
        inflight = { token: null, promise: null }
      }
    }
  })()
  inflight = { token, promise }
  return promise
}

export function useSiteRoles() {
  const [roles, setRoles] = useState(() => cachedRolesFor(getToken()))
  const mountedRef = useRef(true)
  const seqRef = useRef(0)
  const lastTokenRef = useRef(getToken())

  const refresh = useCallback(async () => {
    const token = getToken()
    const seq = ++seqRef.current

    if (!token) {
      roleCache = { token: null, roles: null }
      inflight = { token: null, promise: null }
      lastTokenRef.current = null
      if (mountedRef.current) setRoles(null)
      return
    }

    const cached = cachedRolesFor(token)
    const tokenChanged = lastTokenRef.current !== token
    lastTokenRef.current = token
    if (cached) {
      if (mountedRef.current && seq === seqRef.current) setRoles(cached)
    } else if (tokenChanged) {
      // 新账号尚无缓存：先清空上一账号角色，避免短暂沿用错误显隐口径。
      if (mountedRef.current && seq === seqRef.current) setRoles(null)
    }

    const next = await fetchRolesFor(token)
    // token 已变化/被清除 → 丢弃旧 token 的迟到响应，不写缓存也不覆盖新状态。
    if (getToken() !== token) return
    if (next === null) return
    roleCache = { token, roles: next }
    if (!mountedRef.current || seq !== seqRef.current) return
    setRoles(next)
  }, [])

  useEffect(() => {
    mountedRef.current = true
    refresh()
    return () => { mountedRef.current = false }
  }, [refresh])

  useEffect(() => {
    const onLogin = () => { refresh() }
    eventBus.on('loginSuccess', onLogin)
    return () => { eventBus.off('loginSuccess', onLogin) }
  }, [refresh])

  useDidShow(() => { refresh() })

  return roles
}
