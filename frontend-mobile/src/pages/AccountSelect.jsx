import { useState, useEffect, useCallback, useRef } from 'react'
import { useNavigate } from 'react-router-dom'
import { View, Text } from '@tarojs/components'
import { apiFetch, getToken, resolveErrorMessage } from '../services/api'
import { env, storage, eventBus, dialog } from '../platform'
import { parseJWT, storeToken, cachePermissions } from '../platform/init'
import { identityRoleText } from '../utils/identity'
import { resetSiteRolesCache } from '../hooks/useSiteRoles'
import H5PageHeader from '../components/H5PageHeader'
import {
  buildLoginPoints,
  sortLoginPoints,
  currentLoginPointKey,
  isCurrentLoginPoint,
  loginContextFromClaims,
} from '../utils/accountSelect.mjs'

const LOAD_ERROR_TEXT = '无法加载当前账号登录点，请重试'

// #3792: H5 当前账号登录点选择页。
// 只展示当前账号的登录点（组织在前、顾客最后，由共享比较器排序），
// 切换走既有 POST /api/auth/login-select bearer 模式；不新增后端接口。
export default function AccountSelect() {
  const navigate = useNavigate()
  const [loading, setLoading] = useState(true)
  const [authorized, setAuthorized] = useState(true)
  const [points, setPoints] = useState([])
  const [error, setError] = useState('')
  const [currentKey, setCurrentKey] = useState('')
  const [loggingIn, setLoggingIn] = useState('')
  const switchGuard = useRef(false)

  const loadPoints = useCallback(async () => {
    const token = getToken()
    const claims = token ? (parseJWT(token) || {}) : {}
    if (!token || claims.role === 'GUEST') {
      setAuthorized(false)
      setPoints([])
      setError('')
      setLoggingIn('')
      setLoading(false)
      return
    }
    setAuthorized(true)
    setLoading(true)
    setError('')
    try {
      const resp = await apiFetch(`${env.apiBaseUrl}/auth/login-contexts`)
      const result = await resp.json()
      if (result.code === 20000 && Array.isArray(result.data?.contexts)) {
        const userId = result.data.user_id || ''
        const built = sortLoginPoints(buildLoginPoints([{ user_id: userId, contexts: result.data.contexts }]))
        let ctx = null
        try {
          const raw = storage.getItem('login_context')
          if (raw) {
            const parsed = JSON.parse(raw)
            if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
              const scoped = parsed.user_id ? String(parsed.user_id) : ''
              if (!scoped || scoped === String(userId)) ctx = parsed
            }
          }
        } catch { /* 损坏的 login_context 走 claims 兜底 */ }
        if (!ctx) ctx = loginContextFromClaims(claims)
        setPoints(built)
        setCurrentKey(ctx ? currentLoginPointKey(ctx) : '')
        setError('')
      } else {
        setPoints([])
        setError(LOAD_ERROR_TEXT)
      }
    } catch {
      setPoints([])
      setError(LOAD_ERROR_TEXT)
    }
    setLoading(false)
  }, [])

  useEffect(() => { loadPoints() }, [loadPoints])

  const handleSwitch = async (item) => {
    if (switchGuard.current || loggingIn) return
    const token = getToken()
    if (!token) {
      dialog.toast('请先登录')
      return
    }
    switchGuard.current = true
    setLoggingIn(item.key)
    try {
      const resp = await apiFetch(`${env.apiBaseUrl}/auth/login-select`, {
        method: 'POST',
        body: JSON.stringify({ context: item.context }),
      })
      const result = await resp.json()
      if (result.code === 20000 && result.data?.access_token) {
        const newToken = result.data.access_token
        storeToken(newToken, result.data.expires_in || 3600, result.data.refresh_token)
        cachePermissions(parseJWT(newToken))
        const loginContext = { type: item.type, context: item.context || '' }
        if (item.user_id) loginContext.user_id = item.user_id
        storage.setItem('login_context', JSON.stringify(loginContext))
        storage.setItem('login_contexts', JSON.stringify(
          points.map(p => ({ type: p.type, label: p.label }))
        ))
        resetSiteRolesCache()
        eventBus.emit('loginSuccess')
        setLoggingIn('')
        switchGuard.current = false
        navigate('/profile', { replace: true })
        return
      }
      dialog.toast(resolveErrorMessage(result, '登录失败，请重试'))
    } catch {
      dialog.toast('登录失败，请重试')
    }
    setLoggingIn('')
    switchGuard.current = false
  }

  const badgeTextOf = (item) => {
    if (item.role_badges && item.role_badges.length > 0) return item.role_badges.join(' · ')
    if (item.type === 'customer') return '顾客身份'
    return identityRoleText({ role: item.role, functionalRoles: item.functional_roles })
  }

  const header = <H5PageHeader title="选择登录点" onBack={() => navigate('/profile')} />

  if (loading) {
    return (
      <View style={{ minHeight: '100vh', backgroundColor: '#fafafa' }}>
        {header}
        <View style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', padding: 48 }}>
          <Text style={{ fontSize: 14, color: '#a1a1aa' }}>加载中...</Text>
        </View>
      </View>
    )
  }

  if (!authorized) {
    return (
      <View style={{ minHeight: '100vh', backgroundColor: '#fafafa' }}>
        {header}
        <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', padding: 32 }}>
          <Text style={{ fontSize: 16, fontWeight: '700', color: '#18181b', marginBottom: 16 }}>请先登录</Text>
          <View onClick={() => navigate('/profile')}
            style={{ width: 200, height: 40, backgroundColor: '#915F38', borderRadius: 20, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
            <Text style={{ color: '#fff', fontSize: 14, fontWeight: '700' }}>返回登录</Text>
          </View>
        </View>
      </View>
    )
  }

  if (error) {
    return (
      <View style={{ minHeight: '100vh', backgroundColor: '#fafafa' }}>
        {header}
        <View style={{ padding: 24, boxSizing: 'border-box' }}>
          <Text style={{ fontSize: 16, fontWeight: '700', color: '#b91c1c', display: 'block', marginBottom: 16 }}>{error}</Text>
          <View onClick={() => loadPoints()}
            style={{ width: '100%', height: 44, backgroundColor: '#915F38', borderRadius: 22, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
            <Text style={{ color: '#fff', fontSize: 14, fontWeight: '700' }}>重试</Text>
          </View>
        </View>
      </View>
    )
  }

  return (
    <View style={{ minHeight: '100vh', backgroundColor: '#fafafa' }}>
      {header}
      <View style={{ padding: 20, boxSizing: 'border-box' }}>
        <Text style={{ fontSize: 20, fontWeight: '900', color: '#000', display: 'block', marginBottom: 4 }}>选择登录点</Text>
        <Text style={{ fontSize: 13, color: '#a1a1aa', display: 'block', marginBottom: 16 }}>当前账号有 {points.length} 个登录点</Text>
        <Text style={{ fontSize: 13, fontWeight: '700', color: '#71717a', display: 'block', marginBottom: 10 }}>当前账号登录点</Text>
        {points.map((item) => {
          const isCurrent = isCurrentLoginPoint(item, currentKey)
          return (
            <View
              key={item.key}
              data-testid="account-select-row"
              onClick={() => { if (!loggingIn && !isCurrent) handleSwitch(item) }}
              style={{ backgroundColor: '#fff', borderRadius: 12, padding: '14px 16px', marginBottom: 12, display: 'flex', alignItems: 'center', justifyContent: 'space-between', boxShadow: '0 1px 2px rgba(0,0,0,0.04)' }}
            >
              <View style={{ display: 'flex', alignItems: 'center', minWidth: 0 }}>
                <View style={{ width: 36, height: 36, borderRadius: 999, backgroundColor: item.type === 'customer' ? '#FDEBD0' : '#E3EAF3', display: 'flex', alignItems: 'center', justifyContent: 'center', marginRight: 12, flexShrink: 0 }}>
                  <Text style={{ fontSize: 16 }}>{item.type === 'customer' ? '👤' : '💼'}</Text>
                </View>
                <View style={{ minWidth: 0 }}>
                  <Text style={{ fontSize: 15, fontWeight: '700', color: '#18181b', display: 'block' }}>{item.label}</Text>
                  <View style={{ display: 'flex', alignItems: 'center', marginTop: 2 }}>
                    <Text style={{ fontSize: 12, color: '#a1a1aa', display: 'block' }}>{badgeTextOf(item)}</Text>
                    {isCurrent && (
                      <Text style={{ fontSize: 10, color: '#915F38', backgroundColor: '#F5E9DE', borderRadius: 6, padding: '1px 6px', marginLeft: 6 }}>当前登录点</Text>
                    )}
                  </View>
                </View>
              </View>
              <View
                data-testid={`account-select-action-${item.context}`}
                style={{ backgroundColor: isCurrent ? '#E4E4E7' : '#915F38', borderRadius: 999, padding: '6px 14px', flexShrink: 0 }}
              >
                <Text style={{ color: isCurrent ? '#71717a' : '#fff', fontSize: 13, fontWeight: '700' }}>
                  {loggingIn === item.key ? '登录中...' : (isCurrent ? '当前' : '登录')}
                </Text>
              </View>
            </View>
          )
        })}
      </View>
    </View>
  )
}
