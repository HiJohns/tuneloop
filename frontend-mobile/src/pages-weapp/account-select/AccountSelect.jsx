import { useState, useEffect } from 'react'
import Taro from '@tarojs/taro'
import { View, Text, Input } from '@tarojs/components'
import {dialog, request, wxLogin as wxLoginCode, storage, session, env, eventBus, getInputValue, navigation } from '../../platform'
import { resolveErrorMessage, getToken } from '../../services/api'
import { parseJWT } from '../../platform/init'
import { identityRoleText } from '../../utils/identity'
import {
  decideAfterSelectFailure,
  isAccountPrefetchFresh,
  buildLoginPoints,
  sortLoginPoints,
  currentLoginPointKey,
  isCurrentLoginPoint,
  parsePwdLoginPending,
  buildPendingLoginPoints,
} from '../../utils/accountSelect.mjs'



const TAB_PAGES = ['/pages-weapp/home/index', '/pages-weapp/mall/index', '/pages-weapp/profile/index']

function navigatePostAuth(url) {
  if (TAB_PAGES.includes(url)) {
    Taro.switchTab({ url })
  } else {
    Taro.redirectTo({ url })
  }
}

function currentRouteMode() {
  try {
    const params = Taro.getCurrentInstance()?.router?.params || {}
    return params.mode || ''
  } catch {
    return ''
  }
}

function persistLogin3565(data, contextItem, contextsList) {
  storage.setItem('token', data.access_token)
  if (data.expires_in) {
    storage.setItem('token_expiry', (new Date().getTime() + data.expires_in * 1000).toString())
  }
  if (data.refresh_token) storage.setItem('refresh_token', data.refresh_token)
  else storage.removeItem('refresh_token') // #2111: set-or-clear
  if (contextItem) {
    try {
      const loginContext = { type: contextItem.type, context: contextItem.context || '' }
      if (contextItem.user_id) loginContext.user_id = contextItem.user_id
      storage.setItem('login_context', JSON.stringify(loginContext))
    } catch { /* ignore storage errors */ }
  }
  if (Array.isArray(contextsList) && contextsList.length > 0) {
    try {
      storage.setItem('login_contexts', JSON.stringify(
        contextsList.map(it => ({ type: it.type, label: it.label }))
      ))
    } catch { /* ignore storage errors */ }
  }
}

// AccountSelect — 微信登录点选择页（#1639 / #3243 / #3565）
// 登录时选择的是**登录点**（一个组织关系 = 一个登录点，或「顾客」），不是身份：
// 同组织多角色合并为一条登录点的角色徽标（服务端 `role_badges`）。
// 顺序由服务端 `rank` + `label` 决定（前端只按共享比较器排序，不拼文本）。
export default function AccountSelect() {
  const [accounts, setAccounts] = useState([])
  const [loading, setLoading] = useState(true)
  const [showPwd, setShowPwd] = useState(false)
  const [identifier, setIdentifier] = useState('')
  const [password, setPassword] = useState('')
  const [loggingIn, setLoggingIn] = useState('')
  const [pwdLoggingIn, setPwdLoggingIn] = useState(false)
  // #3243 D5：当前登录点（登录成功时落盘的 login_context）。读取失败 → 空 key，
  // 页面不显示徽标，行为与今天一致。
  const [currentKey, setCurrentKey] = useState('')
  // #3565：账密多上下文 pending / 当前账号上下文切换
  const [pending, setPending] = useState(null)
  const [pendingPoints, setPendingPoints] = useState([])
  const [pendingExpired, setPendingExpired] = useState('')
  const [currentPoints, setCurrentPoints] = useState([])
  const [currentUserId, setCurrentUserId] = useState('')
  // #3601: explicit current-account loading states + pwd-select expired state.
  const [currentLoaded, setCurrentLoaded] = useState(false)
  const [currentError, setCurrentError] = useState('')
  const [reloadNonce, setReloadNonce] = useState(0)
  const [pwdModeExpired, setPwdModeExpired] = useState(false)

  const hasCustomer = accounts.some(a => a.is_customer)

  // #2027 S1 (B1): flatten to loginable contexts (org + customer). Legacy IAM
  // responses without contexts fall back to one login point per account.
  // #2455 R7 / #3243 D2：label 一律由服务端组合（基名 = IAM 组织名，冲突才加商户
  // 前缀），前端不再自拼 sites.name 或 `商户名 · 网点名`，否则会出现第二套口径。
  // #3243 D3：跨账户的全局序由共享比较器产出（rank → label → user_id）。
  const contextItems = sortLoginPoints(buildLoginPoints(accounts))
  // #3565: only show the WeChat-bound accounts section when those accounts
  // belong to a different user_id than the currently logged-in account (same
  // user is not duplicated).
  const wxVisibleAccounts = currentLoaded
    ? accounts.filter(a => a && a.user_id && a.user_id !== currentUserId)
    : accounts
  const wxContextItems = currentLoaded && wxVisibleAccounts.length === 0
    ? []
    : sortLoginPoints(buildLoginPoints(wxVisibleAccounts))
  const showCurrentSection = currentLoaded
  const showWxSection = pending ? false : (showCurrentSection ? wxContextItems.length > 0 : contextItems.length > 0)
  // #3487 D2：用户名密码登录入口对所有账户构成（含纯顾客、空账户、员工/混合）常显
  // （此前仅「存在非顾客上下文」时显示，#1639/#2077），保证纯顾客也能从本页切换其他账号。
  const greetingName = accounts[0]?.name || accounts[0]?.nickname || ''
  // #3601 (C0): logged-in switch mode owns its own greeting/subtitle; the
  // WeChat-bound account identity is confined to its dedicated section.
  const pageTitle = showCurrentSection
    ? '选择登录点'
    : (greetingName ? `欢迎 ${greetingName}` : '选择登录点')
  const pageSubtitle = showCurrentSection
    ? `当前账号有 ${currentPoints.length} 个登录点`
    : `该微信关联了 ${contextItems.length} 个登录点`
  const wxBindNames = wxVisibleAccounts
    .map(a => (a && (a.name || a.nickname || a.user_id)) || '')
    .filter(Boolean)
  const wxAccountLabel = wxBindNames.join(' / ') || (wxVisibleAccounts[0]?.user_id || '')

  useEffect(() => {
    try {
      const raw = storage.getItem('login_context')
      setCurrentKey(raw ? currentLoginPointKey(JSON.parse(raw)) : '')
    } catch {
      setCurrentKey('')
    }
  }, [])

  useEffect(() => {
    const load = async () => {
      const routeMode = currentRouteMode()
      const rawPending = session.getItem('pwd_login_pending')
      // #3601: ?mode=pwd-select requires a valid pending payload; missing or
      // corrupt pending must never fall back to the WeChat account list.
      if (routeMode === 'pwd-select') {
        const parsed = parsePwdLoginPending(rawPending)
        if (parsed) {
          setPending(parsed)
          setPendingPoints(buildPendingLoginPoints(parsed))
          setPwdModeExpired(false)
          setLoading(false)
          return
        }
        if (rawPending) session.removeItem('pwd_login_pending')
        setPending(null)
        setPendingPoints([])
        setPwdModeExpired(true)
        setLoading(false)
        return
      }
      // #3565: pending password-selection mode — do not call wx.login/wx-accounts.
      if (rawPending) {
        const parsed = parsePwdLoginPending(rawPending)
        if (parsed) {
          setPending(parsed)
          setPendingPoints(buildPendingLoginPoints(parsed))
          setLoading(false)
          return
        }
        session.removeItem('pwd_login_pending')
      }
      try {
        const token = getToken()
        let curUserId = ''
        let curPts = []
        if (token) {
          let currentOK = false
          try {
            const res = await request(`${env.apiBaseUrl}/auth/login-contexts`, {
              headers: { Authorization: `Bearer ${token}` },
            })
            if (res.ok !== false) {
              const result = await res.json()
              if (result.code === 20000 && result.data && Array.isArray(result.data.contexts)) {
                curUserId = result.data.user_id || ''
                curPts = sortLoginPoints(buildLoginPoints([{
                  user_id: curUserId,
                  contexts: result.data.contexts,
                }]))
                currentOK = true
              }
            }
          } catch { /* handled as load failure below */ }
          if (!currentOK) {
            // #3601: never fall back to the WeChat-bound account list on failure.
            setCurrentLoaded(false)
            setCurrentError('无法加载当前账号登录点，请重试')
            setCurrentUserId('')
            setCurrentPoints([])
            setAccounts([])
            setLoading(false)
            return
          }
        }
        setCurrentLoaded(Boolean(token))
        setCurrentError('')
        setCurrentUserId(curUserId)
        setCurrentPoints(curPts)

        let wxAccounts = []
        let wxLoaded = false
        // #2118：优先消费 resolveLogin 的预取结果——避免退出后紧接的第二次 wx.login 被节流
        //（该二次 login 是"约 1 分钟才进入选择页"的根因；预取命中即无 wx.login）
        try {
          const raw = session.getItem('wx_accounts_prefetched')
          if (raw) {
            const pf = JSON.parse(raw)
            if (pf && Array.isArray(pf.accounts) && isAccountPrefetchFresh(pf.ts)) {
              wxAccounts = pf.accounts || []
              session.setItem('wx_login_token', pf.exchange_token || '')
              session.removeItem('wx_accounts_prefetched')
              wxLoaded = true
            } else {
              session.removeItem('wx_accounts_prefetched')
            }
          }
        } catch { /* 预取解析失败 → 回退自取 */ }

        if (!wxLoaded) {
          try {
            const code = await wxLoginCode()
            if (!code) {
              if (!token) dialog.toast('登录状态失效，请重试')
            } else {
              const res = await request(`${env.apiBaseUrl}/auth/wx-accounts?code=${encodeURIComponent(code)}`)
              const result = await res.json()
              if (result.code === 20000 && result.data) {
                wxAccounts = result.data.accounts || []
                // Keep the exchange_token for wx-login-select on account click
                // (WeChat code is single-use, consumed by wx-accounts above)
                session.setItem('wx_login_token', result.data.exchange_token || '')
              } else if (!token) {
                dialog.toast(resolveErrorMessage(result, '获取账户失败'))
              }
            }
          } catch {
            if (!token) dialog.toast('网络错误，请重试')
          }
        }
        setAccounts(wxAccounts)
      } catch {
        if (!getToken()) dialog.toast('网络错误，请重试')
      }
      setLoading(false)
    }
    load()
  }, [reloadNonce])

  const handleContextLogin = async (item, retried = false) => {
    if (!retried) setLoggingIn(item.key)
    try {
      const exchangeToken = session.getItem('wx_login_token') || ''
      const body = { exchange_token: exchangeToken, context: item.context }
      // Legacy multi-account IAM resolves by user_id; harmless when context is set.
      if (item.user_id) body.user_id = item.user_id
      const res = await request(`${env.apiBaseUrl}/auth/wx-login-select`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
      })
      const result = await res.json()
      if (result.code === 20000 && result.data?.access_token) {
        storage.setItem('token', result.data.access_token)
        if (result.data.expires_in) {
          storage.setItem('token_expiry', (new Date().getTime() + result.data.expires_in * 1000).toString())
        }
        if (result.data.refresh_token) storage.setItem('refresh_token', result.data.refresh_token)
        else storage.removeItem('refresh_token') // #2111: set-or-clear
        // #2111: 记录本次所选上下文（刷新后一致性校验基准）；#3601 附带 user_id
        try {
          const loginContext = { type: item.type, context: item.context || '' }
          if (item.user_id) loginContext.user_id = item.user_id
          storage.setItem('login_context', JSON.stringify(loginContext))
        } catch {}
        // #2081: 一人多角——记住本次账号的可登录上下文，个人中心据此显示「切换登录点」入口
        // （多身份账号登录必经本页选上下文，故此处落盘可覆盖全部多身份会话；退出登录时清除）
        try {
          storage.setItem('login_contexts', JSON.stringify(
            contextItems.map(it => ({ type: it.type, label: it.label }))
          ))
        } catch {}
        session.removeItem('wx_login_token')
        eventBus.emit('loginSuccess')
        setLoggingIn('')
        const postAuth = session.getItem('post_auth_redirect')
        if (postAuth) {
          session.removeItem('post_auth_redirect')
          navigatePostAuth(postAuth)
        } else {
          Taro.switchTab({ url: '/pages-weapp/profile/index' })
        }
        return
      }
      const decision = decideAfterSelectFailure(result.code)
      if (decision === 'refresh-and-retry' && !retried) {
        session.removeItem('wx_login_token')
        const code = await wxLoginCode()
        if (code) {
          const accRes = await request(`${env.apiBaseUrl}/auth/wx-accounts?code=${encodeURIComponent(code)}`)
          const acc = await accRes.json()
          if (acc.code === 20000 && acc.data?.exchange_token) {
            session.setItem('wx_login_token', acc.data.exchange_token)
            return handleContextLogin(item, true)
          }
        }
        session.removeItem('wx_login_token')
        dialog.toast('登录凭证已过期，请返回重试')
      } else {
        session.removeItem('wx_login_token')
        dialog.toast(result.code === 40110 ? '登录凭证已过期，请返回重试' : resolveErrorMessage(result, '登录失败，请重试'))
      }
    } catch {
      session.removeItem('wx_login_token')
      dialog.toast('网络错误，请重试')
    }
    if (!retried) setLoggingIn('')
  }

  // #3565: pending password selection (exchange_token + context).
  const handlePendingSelect = async (item) => {
    if (!pending || loggingIn) return
    setLoggingIn(item.key)
    setPendingExpired('')
    try {
      const res = await request(`${env.apiBaseUrl}/auth/login-select`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ exchange_token: pending.exchange_token, context: item.context }),
      })
      const result = await res.json()
      if (result.code === 20000 && result.data?.access_token) {
        persistLogin3565(result.data, item, pendingPoints)
        session.removeItem('pwd_login_pending')
        session.removeItem('wx_accounts_prefetched')
        session.removeItem('wx_login_token')
        eventBus.emit('loginSuccess')
        setPending(null)
        setPendingPoints([])
        setLoggingIn('')
        const postAuth = session.getItem('post_auth_redirect')
        if (postAuth) {
          session.removeItem('post_auth_redirect')
          navigatePostAuth(postAuth)
        } else {
          Taro.switchTab({ url: '/pages-weapp/profile/index' })
        }
        return
      }
      if (result.code === 40110) {
        session.removeItem('pwd_login_pending')
        setPending(null)
        setPendingPoints([])
        setPendingExpired('登录凭证已过期，请重新登录')
        dialog.toast('登录凭证已过期，请重新登录')
      } else {
        dialog.toast(resolveErrorMessage(result, '登录失败，请重试'))
      }
    } catch {
      dialog.toast('网络错误，请重试')
    }
    setLoggingIn('')
  }

  // #3565: logged-in context switch (bearer mode) for the current account.
  const handleCurrentContextLogin = async (item) => {
    if (loggingIn) return
    const token = getToken()
    if (!token) {
      dialog.toast('请先登录')
      return
    }
    setLoggingIn(item.key)
    try {
      const res = await request(`${env.apiBaseUrl}/auth/login-select`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
        body: JSON.stringify({ context: item.context }),
      })
      const result = await res.json()
      if (result.code === 20000 && result.data?.access_token) {
        persistLogin3565(result.data, item, currentPoints)
        session.removeItem('pwd_login_pending')
        eventBus.emit('loginSuccess')
        setLoggingIn('')
        const postAuth = session.getItem('post_auth_redirect')
        if (postAuth) {
          session.removeItem('post_auth_redirect')
          navigatePostAuth(postAuth)
        } else {
          Taro.switchTab({ url: '/pages-weapp/profile/index' })
        }
        return
      }
      dialog.toast(result.code === 40110 ? '登录凭证已过期，请重新登录' : resolveErrorMessage(result, '登录失败，请重试'))
    } catch {
      dialog.toast('网络错误，请重试')
    }
    setLoggingIn('')
  }

  const handlePwdLogin = async () => {
    if (!identifier.trim() || !password) {
      dialog.toast('请输入账号和密码')
      return
    }
    setPwdLoggingIn(true)
    try {
      const res = await request(`${env.apiBaseUrl}/auth/login`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ identifier: identifier.trim(), password }),
      })
      const result = await res.json()
      // #3565: multi-context password login → switch to pending selection view.
      if (result.code === 20000 && result.data?.needs_context_selection) {
        const payload = {
          exchange_token: result.data.exchange_token || '',
          user_id: result.data.user_id || '',
          contexts: result.data.contexts || [],
        }
        const parsed = parsePwdLoginPending(payload)
        if (parsed) {
          session.removeItem('wx_accounts_prefetched')
          session.removeItem('wx_login_token')
          session.setItem('pwd_login_pending', JSON.stringify(payload))
          setPending(parsed)
          setPendingPoints(buildPendingLoginPoints(parsed))
          setPendingExpired('')
          setShowPwd(false)
          setPwdLoggingIn(false)
          return
        }
        dialog.toast('登录失败，请重试')
        setPwdLoggingIn(false)
        return
      }
      if (result.code === 20000 && result.data?.access_token) {
        storage.setItem('token', result.data.access_token)
        if (result.data.expires_in) {
          storage.setItem('token_expiry', (new Date().getTime() + result.data.expires_in * 1000).toString())
        }
        // #2111: 账密登录同步 refresh_token（set-or-clear），并按令牌记录所选上下文
        if (result.data.refresh_token) storage.setItem('refresh_token', result.data.refresh_token)
        else storage.removeItem('refresh_token')
        try {
          const claims = parseJWT(result.data.access_token) || {}
          const loginContext = { type: claims.oid ? 'org' : 'customer', context: claims.oid || '' }
          const userId = claims.user_id || claims.sub || ''
          if (userId) loginContext.user_id = userId
          storage.setItem('login_context', JSON.stringify(loginContext))
        } catch { storage.removeItem('login_context') }
        // #3487 D5：账切磋换账号后旧账号上下文列表/预取不跨账号残留
        try { storage.removeItem('login_contexts') } catch {}
        session.removeItem('wx_accounts_prefetched')
        session.removeItem('wx_login_token')
        session.removeItem('pwd_login_pending')
        eventBus.emit('loginSuccess')
        const postAuth = session.getItem('post_auth_redirect')
        if (postAuth) {
          session.removeItem('post_auth_redirect')
          navigatePostAuth(postAuth)
        } else {
          Taro.switchTab({ url: '/pages-weapp/profile/index' })
        }
        return
      }
      dialog.toast(resolveErrorMessage(result, '登录失败，请重试'))
    } catch {
      dialog.toast('网络错误，请重试')
    }
    setPwdLoggingIn(false)
  }

  const goRegister = () => {
    Taro.redirectTo({ url: '/pages-weapp/profile-complete/index' })
  }

  const renderRow = (item, onSelect, allowCurrent = false) => {
    // #3601: only rows belonging to the current-account section (or the
    // unlogged WeChat list) may be marked "当前登录点"; wx-bound rows and
    // pending rows must stay clickable and never inherit a stale badge.
    const isCurrent = allowCurrent ? isCurrentLoginPoint(item, currentKey) : false
    // #3243 D4：徽标由服务端 `role_badges` 单点组合；旧服务端缺字段时回退
    // identityRoleText（#2849 口径），顾客行保持既有文案。
    const badgeText = (item.role_badges && item.role_badges.length > 0)
      ? item.role_badges.join(' · ')
      : (item.type === 'customer' ? '顾客身份' : identityRoleText({ role: item.role, functionalRoles: item.functional_roles }))
    return (
      <View key={item.key} onClick={() => { if (!loggingIn && !isCurrent) onSelect(item) }}
        style={{ backgroundColor: '#fff', borderRadius: 12, padding: '14px 16px', marginBottom: 12, display: 'flex', alignItems: 'center', justifyContent: 'space-between', boxShadow: '0 1px 2px rgba(0,0,0,0.04)' }}>
        <View style={{ display: 'flex', alignItems: 'center', minWidth: 0 }}>
          <View style={{ width: 36, height: 36, borderRadius: 999, backgroundColor: item.type === 'customer' ? '#FDEBD0' : '#E3EAF3', display: 'flex', alignItems: 'center', justifyContent: 'center', marginRight: 12, flexShrink: 0 }}>
            <Text style={{ fontSize: 16 }}>{item.type === 'customer' ? '👤' : '💼'}</Text>
          </View>
          <View style={{ minWidth: 0 }}>
            <Text style={{ fontSize: 15, fontWeight: '700', color: '#18181b', display: 'block' }} numberOfLines={1}>{item.label}</Text>
            <View style={{ display: 'flex', alignItems: 'center', marginTop: 2 }}>
              <Text style={{ fontSize: 12, color: '#a1a1aa', display: 'block' }}>{badgeText}</Text>
              {/* #3243 D5：当前登录点徽标（login_context 命中行），无记录时不显示 */}
              {isCurrent && (
                <Text style={{ fontSize: 10, color: '#915F38', backgroundColor: '#F5E9DE', borderRadius: 6, padding: '1px 6px', marginLeft: 6 }}>当前登录点</Text>
              )}
            </View>
          </View>
        </View>
        <View style={{ backgroundColor: isCurrent ? '#E4E4E7' : '#915F38', borderRadius: 999, padding: '6px 14px', flexShrink: 0 }}>
          <Text style={{ color: isCurrent ? '#71717a' : '#fff', fontSize: 13, fontWeight: '700' }}>{loggingIn === item.key ? '登录中...' : (isCurrent ? '当前' : '登录')}</Text>
        </View>
      </View>
    )
  }

  if (loading) {
    return <View style={{ height: '100vh', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#fafafa' }}><Text style={{ color: '#a1a1aa' }}>加载中...</Text></View>
  }

  if (pwdModeExpired) {
    return (
      <View style={{ minHeight: '100vh', backgroundColor: '#fafafa', padding: 24, boxSizing: 'border-box' }}>
        <Text style={{ fontSize: 18, fontWeight: '700', color: '#18181b', display: 'block', marginBottom: 16 }}>登录选择已失效，请返回重新登录</Text>
        <View onClick={() => Taro.redirectTo({ url: '/pages-weapp/login/index' })}
          style={{ width: '100%', height: 44, backgroundColor: '#915F38', borderRadius: 22, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
          <Text style={{ color: '#fff', fontSize: 14, fontWeight: '700' }}>返回登录</Text>
        </View>
      </View>
    )
  }

  if (currentError) {
    return (
      <View style={{ minHeight: '100vh', backgroundColor: '#fafafa', padding: 24, boxSizing: 'border-box' }}>
        <Text style={{ fontSize: 16, fontWeight: '700', color: '#b91c1c', display: 'block', marginBottom: 16 }}>{currentError}</Text>
        <View onClick={() => { setCurrentError(''); setLoading(true); setReloadNonce(n => n + 1) }}
          style={{ width: '100%', height: 44, backgroundColor: '#915F38', borderRadius: 22, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
          <Text style={{ color: '#fff', fontSize: 14, fontWeight: '700' }}>重试</Text>
        </View>
      </View>
    )
  }

  if (pending) {
    return (
      <View style={{ minHeight: '100vh', backgroundColor: '#fafafa', padding: 24, boxSizing: 'border-box' }}>
        <Text style={{ fontSize: 20, fontWeight: '900', color: '#000', display: 'block', marginBottom: 4 }}>选择登录点</Text>
        <Text style={{ fontSize: 13, color: '#a1a1aa', display: 'block', marginBottom: 20 }}>请选择本次登录使用的组织或顾客身份</Text>
        {pendingExpired && (
          <Text style={{ fontSize: 13, color: '#b91c1c', display: 'block', marginBottom: 12 }}>{pendingExpired}</Text>
        )}
        {pendingPoints.map(item => renderRow(item, handlePendingSelect, false))}
        <View style={{ marginTop: 24, display: 'flex', justifyContent: 'center' }} onClick={() => navigation.safeBack()}>
          <Text style={{ color: '#a1a1aa', fontSize: 13 }}>返回</Text>
        </View>
      </View>
    )
  }

  return (
    <View style={{ minHeight: '100vh', backgroundColor: '#fafafa', padding: 24, boxSizing: 'border-box' }}>
      <Text style={{ fontSize: 20, fontWeight: '900', color: '#000', display: 'block', marginBottom: 4 }}>{pageTitle}</Text>
      <Text style={{ fontSize: 13, color: '#a1a1aa', display: 'block', marginBottom: 20 }}>{pageSubtitle}</Text>
      {pendingExpired && (
        <Text style={{ fontSize: 13, color: '#b91c1c', display: 'block', marginBottom: 12 }}>{pendingExpired}</Text>
      )}

      {showCurrentSection && (
        <>
          <Text style={{ fontSize: 14, fontWeight: '700', color: '#18181b', display: 'block', marginBottom: 8 }}>当前账号登录点</Text>
          {currentPoints.length === 0 ? (
            <Text style={{ fontSize: 13, color: '#a1a1aa', display: 'block', marginBottom: 12 }}>当前账号暂无可用登录点</Text>
          ) : currentPoints.map(item => renderRow(item, handleCurrentContextLogin, true))}
        </>
      )}

      {showCurrentSection && showWxSection && (
        <>
          <Text style={{ fontSize: 14, fontWeight: '700', color: '#18181b', display: 'block', marginBottom: 4, marginTop: 16 }}>当前微信绑定账号</Text>
          <Text style={{ fontSize: 12, color: '#71717a', display: 'block', marginBottom: 4 }}>微信账号：{wxAccountLabel}</Text>
          <Text style={{ fontSize: 12, color: '#b45309', display: 'block', marginBottom: 8 }}>该微信绑定账号与当前登录账号不同，切换后将使用该账号登录</Text>
        </>
      )}

      {(showCurrentSection ? wxContextItems : contextItems).map(item => renderRow(item, handleContextLogin, !showCurrentSection))}

      {!hasCustomer && !showCurrentSection && (
        <View onClick={goRegister}
          style={{ backgroundColor: '#fff', borderRadius: 12, padding: '14px 16px', marginBottom: 12, display: 'flex', alignItems: 'center', justifyContent: 'space-between', boxShadow: '0 1px 2px rgba(0,0,0,0.04)' }}>
          <View>
            <Text style={{ fontSize: 15, fontWeight: '700', color: '#18181b', display: 'block' }}>注册为顾客</Text>
            <Text style={{ fontSize: 12, color: '#a1a1aa', display: 'block', marginTop: 2 }}>使用微信注册顾客身份</Text>
          </View>
          <Text style={{ color: '#915F38', fontSize: 16 }}>›</Text>
        </View>
      )}

      <View onClick={() => setShowPwd(!showPwd)}
        style={{ padding: '10px 4px', display: 'flex', justifyContent: 'center' }}>
        <Text style={{ color: '#915F38', fontSize: 14, fontWeight: '600' }}>{showPwd ? '收起' : '用户名密码登录'}</Text>
      </View>

      {showPwd && (
        <View style={{ backgroundColor: '#fff', borderRadius: 12, padding: 16, marginTop: 4, boxShadow: '0 1px 2px rgba(0,0,0,0.04)' }}>
          <Input value={identifier} onInput={e => setIdentifier(getInputValue(e))} placeholder="用户名 / 邮箱 / 手机号"
            style={{ width: '100%', height: 44, border: '1px solid #d4d4d8', borderRadius: 8, paddingLeft: 12, paddingRight: 12, fontSize: 14, marginBottom: 12, boxSizing: 'border-box' }} />
          <Input value={password} onInput={e => setPassword(getInputValue(e))} password placeholder="密码"
            style={{ width: '100%', height: 44, border: '1px solid #d4d4d8', borderRadius: 8, paddingLeft: 12, paddingRight: 12, fontSize: 14, marginBottom: 12, boxSizing: 'border-box' }} />
          <View onClick={handlePwdLogin}
            style={{ width: '100%', height: 44, backgroundColor: '#915F38', borderRadius: 22, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
            <Text style={{ color: '#fff', fontSize: 14, fontWeight: '700' }}>{pwdLoggingIn ? '登录中...' : '登录'}</Text>
          </View>
        </View>
      )}

      <View style={{ marginTop: 24, display: 'flex', justifyContent: 'center' }} onClick={() => navigation.safeBack()}>
        <Text style={{ color: '#a1a1aa', fontSize: 13 }}>返回</Text>
      </View>
    </View>
  )
}
