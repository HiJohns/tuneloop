import { useState, useEffect, useCallback } from 'react'
import Taro, { useDidShow } from '@tarojs/taro'
import { View, Text, Image, ScrollView, Input } from '@tarojs/components'
import { apiFetch, getToken, notificationApi, resolveLogin , resolveErrorMessage } from '../services/api'
import { identityBadgeText, roleBadgeTextFromRoles, isStaffBadgeVisible } from '../utils/identity'
import { env, storage, session, eventBus, wxLogin, dialog, getSafeAreaBottomInset } from '../platform'
import { parseJWT } from '../platform/init'
import BottomNav from '../components-weapp/BottomNav'
import JoinSiteModal from '../components/JoinSiteModal'
import ErrorBoundary from '../components-weapp/ErrorBoundary'
import { profileBadgeTotal } from '../utils/profileBadge.mjs'
import { loginPointEntryVisible } from '../utils/accountSelect.mjs'

function Badge({ count }) {
  return (
    <View style={{ position: 'absolute', top: -4, right: -8, backgroundColor: '#FF2A55', color: '#fff', fontSize: 10, fontWeight: '900', width: 16, height: 16, borderRadius: 999, display: 'flex', alignItems: 'center', justifyContent: 'center', border: '1px solid #fff' }}>
      {count > 9 ? '9+' : count}
    </View>
  )
}

function EditProfileModal({ visible, user, onClose, onSave, baseUrl }) {
  const safeBottom = getSafeAreaBottomInset()
  const [form, setForm] = useState({ name: '', phone: '', email: '' })
  const [saving, setSaving] = useState(false)
  const [msg, setMsg] = useState('')

  useEffect(() => {
    if (user) setForm({ name: user.name || '', phone: user.phone || '', email: user.email || '' })
  }, [user, visible])

  if (!visible) return null

  const handleSave = async () => {
    setSaving(true)
    setMsg('')
    try {
      const resp = await apiFetch(`${baseUrl}/users/me`, {
        method: 'PUT',
        body: JSON.stringify({ name: form.name, phone: form.phone, email: form.email }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        if (result.data?.email_confirmation === 'pending') {
          setMsg('邮箱修改已提交，请查收确认邮件')
        } else {
          setMsg('资料已更新')
          onSave(form)
        }
      } else {
        setMsg(resolveErrorMessage(result, '更新失败'))
      }
    } catch (err) {
      setMsg('网络错误: ' + err.message)
    }
    setSaving(false)
  }

  return (
    <View style={{ position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, backgroundColor: 'rgba(0,0,0,0.5)', zIndex: 50, display: 'flex', alignItems: 'flex-end', justifyContent: 'center' }}>
      <View data-testid="edit-profile-sheet" style={{ backgroundColor: '#fff', borderTopLeftRadius: 16, borderTopRightRadius: 16, width: '100%', maxWidth: 480, padding: 24, paddingBottom: 24 + safeBottom }}>
        <Text style={{ fontSize: 18, fontWeight: '700', marginBottom: 16 }}>编辑资料</Text>
        <View>
          <View style={{ marginBottom: 16 }}>
            <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 4 }}>姓名</Text>
            <Input value={form.name} onInput={e => setForm({ ...form, name: e.detail.value })} style={{ width: '100%', border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14 }} />
          </View>
          <View style={{ marginBottom: 16 }}>
            <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 4 }}>手机</Text>
            <Input value={form.phone} onInput={e => setForm({ ...form, phone: e.detail.value })} style={{ width: '100%', border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14 }} />
          </View>
          <View style={{ marginBottom: 16 }}>
            <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 4 }}>邮箱</Text>
            <Input value={form.email} onInput={e => setForm({ ...form, email: e.detail.value })} style={{ width: '100%', border: '1px solid #d4d4d8', borderRadius: 8, padding: '8px 12px', fontSize: 14 }} />
          </View>
        </View>
        {msg && <Text style={{ fontSize: 14, textAlign: 'center', marginTop: 12, color: '#d97706' }}>{msg}</Text>}
        <View style={{ display: 'flex', marginTop: 16 }}>
          <View style={{ flex: '1 1 0%', textAlign: 'center', paddingTop: 8, paddingBottom: 8, border: '1px solid #d4d4d8', borderRadius: 8, color: '#6b7280', marginRight: 12 }} onClick={onClose}>取消</View>
          <View style={{ flex: '1 1 0%', textAlign: 'center', paddingTop: 8, paddingBottom: 8, backgroundColor: '#92400e', color: '#fff', borderRadius: 8 }} onClick={handleSave}>{saving ? '保存中...' : '保存'}</View>
        </View>
      </View>
    </View>
  )
}

export default function Profile() {
  const safeBottom = getSafeAreaBottomInset()
  const nav = (url) => {
    if (Taro.getCurrentPages().length >= 9) {
      Taro.reLaunch({ url })
    } else {
      Taro.navigateTo({ url })
    }
  }
  const [user, setUser] = useState(null)
  const [loading, setLoading] = useState(true)
  // #1694: login button debounce — rapid taps must not open multiple
  // register/login flows (several stacked modal windows).
  const [loginBusy, setLoginBusy] = useState(false)
  const [showEdit, setShowEdit] = useState(false)
  const [showJoin, setShowJoin] = useState(false)
  const [unreadCount, setUnreadCount] = useState(0)
  const [orderCounts, setOrderCounts] = useState({ reserved: 0, in_lease: 0, returning: 0, completed: 0 })
  const [transitMember, setTransitMember] = useState(false) // #1937: 中转网点成员身份
  const [myRoles, setMyRoles] = useState([]) // #2089: /site-members/me roles（网点角色 ∪ fn_roles）
  const [pendingQuoteCount, setPendingQuoteCount] = useState(0) // #2089: 师傅「待报价」角标
  const [pendingInvites, setPendingInvites] = useState([]) // #2216: 我的待接受定向邀请（无则不显示入口）
  const [showLoginPointSwitch, setShowLoginPointSwitch] = useState(false) // #3805: 与 H5 统一的多登录点入口门槛

  const baseUrl = env.apiBaseUrl
  const fixImg = (url) => url && !url.startsWith('http') && !url.startsWith('data:') ? baseUrl.replace(/\/api$/, '') + url : url

  // #3805: 入口门槛与 H5 共用 loginPointEntryVisible——仅已登录非游客读取
  // GET /api/auth/login-contexts；游客/无 token 不请求；失败/异常 fail-closed 隐藏。
  const fetchLoginPoints = useCallback(async () => {
    const tk = getToken()
    const claims = tk ? (parseJWT(tk) || {}) : {}
    if (!tk || claims.role === 'GUEST') { setShowLoginPointSwitch(false); return }
    try {
      const resp = await apiFetch(`${baseUrl}/auth/login-contexts`)
      const result = await resp.json()
      setShowLoginPointSwitch(
        result.code === 20000 && loginPointEntryVisible(result.data?.contexts)
      )
    } catch {
      setShowLoginPointSwitch(false)
    }
  }, [baseUrl])

  // #2216: 「加入网点」入口仅在存在对我的 pending 定向邀请时显示。
  const fetchPendingInvites = useCallback(async () => {
    if (!getToken()) { setPendingInvites([]); return }
    try {
      const resp = await apiFetch(`${baseUrl}/user/invitations/pending`)
      const result = await resp.json()
      if (result.code === 20000) setPendingInvites(result.data?.list || [])
    } catch { setPendingInvites([]) }
  }, [baseUrl])

  // #2135: 未读数提升为组件作用域，供挂载/轮询/事件总线（unreadSync）/useDidShow 共用
  const fetchUnread = useCallback(async () => {
    // #1903: guest state must not poll the backend
    if (!getToken()) { setUnreadCount(0); return }
    try {
      const resp = await notificationApi.unreadCount()
      setUnreadCount(resp?.data?.count ?? 0)
    } catch {}
  }, [])

  // Refresh user data every time the page becomes visible (e.g. returning
  // from the profile edit page) — #1588. The eventBus subscription stays
  // mounted once via useEffect.
  // #2041/#2053 整改：weapp「待提交订单」入口 + 续提（与 H5 PendingOrdersModal 语义一致）
  const [showPending, setShowPending] = useState(false)
  const [pendingList, setPendingList] = useState([])
  const [pendingLoading, setPendingLoading] = useState(false)
  const idVerified = ['verified', 'pending_review'].includes(user?.id_verify_status)
  const openPending = () => {
    setShowPending(true)
    setPendingLoading(true)
    apiFetch(`${env.apiBaseUrl}/user/pending-orders`)
      .then(r => r.json())
      .then(res => { if (res.code === 20000) setPendingList(res.data?.list || []) })
      .catch(() => {})
      .finally(() => setPendingLoading(false))
  }
  const removePending = async (id) => {
    try {
      await apiFetch(`${env.apiBaseUrl}/user/pending-orders/${id}`, { method: 'DELETE' })
      setPendingList(prev => prev.filter(x => x.id !== id))
    } catch { /* 取消失败不阻断 */ }
  }
  const continuePending = (item) => {
    setShowPending(false)
    if (idVerified && item.payload?.instrument_id) {
      Taro.navigateTo({ url: `/pages-weapp/checkout/index?id=${item.payload.instrument_id}&resume_pending=${item.id}` })
    } else {
      nav('/pages-weapp/profile/edit/index')
    }
  }

  useDidShow(() => {
    // #2041: 实名通知点击后置位 → 直达「待提交订单」（读后即清，幂等）
    try {
      if (storage.getItem('open_pending_modal') === '1') {
        storage.removeItem('open_pending_modal')
        openPending()
      }
    } catch { /* 标记读取失败不影响页面 */ }
    const fetchUser = async () => {
      // #1903: guest state has no token — skip the protected call (#1620 stale UI)
      if (!getToken()) { setUser(null); setLoading(false); return }
      try {
        const resp = await apiFetch(`${baseUrl}/users/me`)
        const result = await resp.json()
        if (result.code === 20000) setUser(result.data)
        else setUser(null) // not logged in — clear stale UI (#1620)
      } catch (err) {
        console.error('Failed to fetch user:', err)
        setUser(null) // token missing/invalid — clear stale UI (#1620)
      }
      setLoading(false)
    }
    fetchUser()
    fetchLoginPoints() // #3805：与 H5 同口径刷新「切换登录点」入口
    fetchUnread() // #2135：页面每次显示刷新未读角标（覆盖新通知到达场景）
  })

  useEffect(() => {
    const refreshUser = async () => {
      setLoading(true)
      try {
        const resp = await apiFetch(`${baseUrl}/users/me`)
        const result = await resp.json()
        if (result.code === 20000) setUser(result.data)
      } catch (err) {
        console.error('Failed to fetch user:', err)
      }
      setLoading(false)
      fetchLoginPoints()
      fetchUnread() // #3824: 登录点切换后按新上下文刷新未读角标
    }
    eventBus.on('loginSuccess', refreshUser)
    return () => eventBus.off('loginSuccess', refreshUser)
  }, [baseUrl, fetchLoginPoints, fetchUnread])

  useEffect(() => {
    fetchUnread()
    const interval = setInterval(fetchUnread, 30000)
    eventBus.on('unreadSync', fetchUnread)
    return () => {
      clearInterval(interval)
      eventBus.off('unreadSync', fetchUnread)
    }
  }, [fetchUnread])

  const displayName = user?.nickname || user?.name || user?.username || '路人'
  const token = getToken()
  const claims = token ? parseJWT(token) : {}
  // isStaff 统一判定（#1639 / #1700）：对齐后端 GetBusinessRole——role == 'USER'
  // （含 oid/tid 非空的顾客）→ 顾客；仅非 USER 角色才视为员工
  const isStaff = !!claims.role && claims.role !== 'USER'
  // #2117/#2502: 头部身份徽标角色标签——显示**全部**适用标签（与账户选择页口径一致：员工 · 维修师傅）。
  // 统一由 utils/identity.js 收口，页面不再自拼口径。
  const roleBadgeText = roleBadgeTextFromRoles(myRoles, isStaff)
  // #2089：金刚区角色判定（纯维修师 / 员工兼师傅）
  const isTech = myRoles.includes('repair_technician')
  const hasSiteRole = myRoles.some(r => ['site_admin', 'site_member'].includes(r))
  const isPureTech = isTech && !hasSiteRole
  // #2081: 一人多角——经登录点选择页登录时落盘的可登录上下文列表（用于头部「多身份顾客」徽标）
  // #3243 D6：入口文案统一为「切换登录点」（选择的是登录点，不是身份）
  // #3805：入口门槛与 H5 统一为当前账号 loginPointCount > 1（见 showLoginPointSwitch），
  // 本地 login_contexts 仅保留用于头部多身份顾客徽标。
  let multiContextCount = 0
  try {
    const parsedContexts = JSON.parse(storage.getItem('login_contexts') || 'null')
    if (Array.isArray(parsedContexts)) multiContextCount = parsedContexts.length
  } catch {}
  const hasMultipleContexts = multiContextCount > 1
  const isGuest = claims.role === 'GUEST' || (!token && user === null)
  const hasGuestToken = claims.role === 'GUEST'
  // Two-phase registration (#1663): a pending registration session means the
  // guest already filled the form once — surface "继续完成注册" instead of a
  // fresh "注册为会员" entry.
  const [pendingSession, setPendingSession] = useState(null)
  // P-05: the guest button label reflects the current WeChat account state —
  // an already-registered user (≥1 bound account, just not logged in) sees
  // "登录" instead of the misleading "注册为会员". Until the probe query
  // finishes the label defaults to "登录" (never flashes a wrong label).
  const [wechatHasAccount, setWechatHasAccount] = useState(false)
  const [wechatQueryDone, setWechatQueryDone] = useState(false)

  useEffect(() => {
    let cancelled = false
    const checkPendingSession = async () => {
      if (!isGuest) return
      const sid = session.getItem('pending_registration_session')
      if (!sid) { setPendingSession(null); return }
      try {
        const resp = await apiFetch(`${baseUrl}/auth/registration-sessions/me?session_id=${sid}`)
        const result = await resp.json()
        if (!cancelled) {
          if (result.code === 20000 && result.data?.status === 'pending') {
            setPendingSession(sid)
          } else {
            session.removeItem('pending_registration_session')
            setPendingSession(null)
          }
        }
      } catch {
        if (!cancelled) setPendingSession(null)
      }
    }
    checkPendingSession()
    return () => { cancelled = true }
  }, [isGuest, baseUrl])

  // P-05: silently query wx-accounts on page entry (guest only) to decide
  // the button label. The code consumed here is fine — the actual login
  // (resolveLogin) re-runs wx.login for a fresh code on click.
  useEffect(() => {
    let cancelled = false
    const checkWechatAccounts = async () => {
      if (!isGuest) return
      try {
        const code = await wxLogin()
        if (!code || cancelled) return
        const resp = await apiFetch(`${baseUrl}/auth/wx-accounts?code=${encodeURIComponent(code)}`)
        const result = await resp.json()
        if (!cancelled && result.code === 20000) {
          setWechatHasAccount((result.data?.accounts || []).length > 0)
          setWechatQueryDone(true)
        }
      } catch { /* keep default (登录) */ }
    }
    checkWechatAccounts()
    return () => { cancelled = true }
  }, [isGuest, baseUrl])

  // #2412：金刚区角标必须随订单状态变化刷新。tab 页 switchTab 回来不会重新 mount，
  // 旧实现只在 mount 拉一次 counts → 订单被取消后角标仍显示 1，点进去列表却是空的。
  const fetchOrderCounts = useCallback(async () => {
    try {
      const resp = await apiFetch(`${baseUrl}/user/orders/counts`)
      const result = await resp.json()
      if (result.code === 20000) {
        setOrderCounts(result.data || {})
      }
    } catch {}
  }, [baseUrl])

  useEffect(() => {
    if (!isStaff) fetchOrderCounts()
  }, [fetchOrderCounts, isStaff])

  // #1937: 中转网点成员 → 个人中心展示「中转工作台」入口（/site-members/me 返回 site_type）
  // #2095: tab 页 switchTab 回前台不重新 mount → useDidShow 重取（roles/待报价角标同步）
  const refreshStaffData = async () => {
      try {
        const resp = await apiFetch(`${baseUrl}/site-members/me`)
        const result = await resp.json()
        if (result.code === 20000) {
          const sites = result.data?.sites || []
          setTransitMember(sites.some(s => s.site_type === 'transit'))
          // #2089：金刚区按角色适配（roles = 网点角色 ∪ JWT fn_roles，#2082）
          const roles = result.data?.roles || []
          setMyRoles(roles)
          if (roles.includes('repair_technician')) {
            try {
              const cntRes = await apiFetch(`${baseUrl}/repair-services?scope=mine&status=pending_quote`)
              const cntJson = await cntRes.json()
              if (cntJson.code === 20000) setPendingQuoteCount(cntJson.data?.total ?? (cntJson.data?.list || []).length)
            } catch {}
          }
        }
        } catch {}
  }
  useEffect(() => {
    if (isStaff) refreshStaffData()
    fetchPendingInvites()
  }, [baseUrl, isStaff])
  useDidShow(() => {
    if (isStaff) refreshStaffData()
    else fetchOrderCounts() // #2412：回前台/切回 tab 时刷新金刚区角标
    fetchPendingInvites()
  })

  const handleLogout = () => {
    storage.removeItem('token')
    storage.removeItem('token_expiry')
    storage.removeItem('refresh_token')
    storage.removeItem('login_contexts') // #2081: 避免下一个账号继承上一账号的身份列表
    storage.removeItem('login_context') // #2111: 清除所选上下文记录
    session.removeItem('wx_accounts_prefetched') // #2118: 清除登录预取（防跨会话误用）
    // Clear UI state immediately so the page does not keep showing the
    // previous account after logout (#1620).
    setUser(null)
    setLoading(false)
    setShowLoginPointSwitch(false)
    // reLaunch forces a fresh page stack — switchTab would keep the
    // cached tab state alive (stale login UI on tab return).
    Taro.reLaunch({ url: '/pages-weapp/home/index' })
  }

  const handleSwitchAccount = () => {
    Taro.navigateTo({ url: '/pages-weapp/account-select/index' })
  }

  // 来源 A 分流（#1639）：未登录点击「我的」→ wx.login → wx-accounts → 0/1/N
  const handleGuestLogin = async () => {
    if (loginBusy) return
    setLoginBusy(true)
    // #2118：点击即给加载反馈 + 总超时兜底（此前点击后无反馈，卡顿被感知为"死机"）
    Taro.showLoading({ title: '登录中...', mask: true })
    try {
      const timeout = new Promise((_, rej) => setTimeout(() => rej(new Error('login_timeout')), 12000))
      const ok = await Promise.race([resolveLogin('profile'), timeout])
      if (ok) {
        Taro.reLaunch({ url: '/pages-weapp/profile/index' })
      }
    } catch (e) {
      dialog.alert(e && e.message === 'login_timeout' ? '登录超时，请重试' : '登录失败，请重试')
    } finally {
      Taro.hideLoading()
      setTimeout(() => setLoginBusy(false), 800)
    }
  }

  const goMyLeasesStatus = (status) => {
    // #2175: 租赁页降为二级页（navigateTo，可带 query）；不再用 switchTab/tab_params
    Taro.navigateTo({ url: `/pages-weapp/my-leases/index${status ? '?status=' + status : ''}` })
  }

  if (loading) {
    return <View style={{ height: '100vh', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#FDFBF7' }}><Text style={{ color: '#a1a1aa' }}>加载中...</Text></View>
  }

  return (
    <ErrorBoundary>
    <View style={{ height: '100vh', width: '100vw', backgroundColor: '#FDFBF7', overflow: 'hidden', display: 'flex', flexDirection: 'column', position: 'relative' }}>
      <ScrollView style={{ width: '100%', flex: '1 1 0%', minHeight: 0, overflowY: 'scroll' }} scrollY showScrollbar={false}>

        {/* 1. 头部渐变身份区 */}
        <View style={{ width: '100%', background: 'linear-gradient(to bottom, #FDF4E7, #fff)', paddingLeft: 24, paddingRight: 24, paddingTop: 32, paddingBottom: 16, display: 'flex', alignItems: 'flex-start', boxSizing: 'border-box' }}>
          <View style={{ display: 'flex', alignItems: 'center' }}>
            <View style={{ width: 80, height: 80, borderRadius: 999, overflow: 'hidden', border: '2px solid #fff', boxShadow: '0 1px 2px rgba(0,0,0,0.05)', flexShrink: 0, backgroundColor: '#e4e4e7', display: 'flex', alignItems: 'center', justifyContent: 'center' }} onClick={() => !isGuest && setShowEdit(true)}>
              {!isGuest && user?.avatar ? (
                <Image src={fixImg(user.avatar)} style={{ width: '100%', height: '100%' }} mode="aspectFill" />
              ) : (
                <Text style={{ fontSize: 30 }}>👤</Text>
              )}
            </View>
            <View style={{ marginLeft: 16 }}>
            {isGuest ? (
              <>
                <View style={{ backgroundColor: '#915F38', padding: '10px 24px', borderRadius: 999, opacity: loginBusy ? 0.6 : 1 }} onClick={handleGuestLogin}>
                  <Text style={{ color: '#fff', fontWeight: '700', fontSize: 14 }}>{hasGuestToken ? '👋 轻触绑定手机' : (pendingSession ? '✏️ 继续完成注册' : (wechatQueryDone ? (wechatHasAccount ? '👉 登录' : '👉 注册为会员') : '👉 登录'))}</Text>
                </View>
                <View
                  data-testid="guest-password-login"
                  style={{ marginTop: 8, padding: '4px 4px', display: 'flex' }}
                  onClick={() => Taro.navigateTo({ url: '/pages-weapp/login/index' })}
                >
                  <Text style={{ color: '#915F38', fontSize: 13, fontWeight: '600' }}>用户名密码登录</Text>
                </View>
              </>
            ) : (
              <>
              {/* #2117 修订：名字与「店·职位」徽标**分行**（并排有时挤成两行，观感差） */}
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'flex-start' }}>
                <Text style={{ fontSize: 24, fontWeight: '900', color: '#000', letterSpacing: '0.025em' }}>{displayName}</Text>
                {(isStaff || hasMultipleContexts) && (
                  <Text style={{
                    fontSize: 11, marginTop: 6, padding: '2px 8px', borderRadius: 999,
                    overflow: 'hidden', maxWidth: 260,
                    color: isStaff ? '#1e3a8a' : '#71717a',
                    backgroundColor: isStaff ? '#e0e7ff' : '#f4f4f5',
                  }}>
                    {isStaffBadgeVisible(claims.role)
                      // #2849 R5：职位 = JWT `role` ∪ 网点角色（商户级技师 fn_roles 为空，
                      // 只传 `roles` 会因空数组 truthy 回退成「员工」，与 H5 不一致）。
                      ? identityBadgeText({ tenantName: user?.tenant_name, siteName: user?.site_name, jwtRole: claims.role, siteRoles: myRoles, isStaff })
                      : roleBadgeText}
                  </Text>
                )}
              </View>
              {/* #2117 修订：员工上下文完全隐藏会员行（会员是个人属性，避免与网点身份混淆） */}
              {!isStaff && user?.membership_level_id && (
                <Text style={{ fontSize: 12, color: '#b45309', marginTop: 2 }}>
                  {user?.membership_level_name || `Level ${user?.membership_level_id}`}
                </Text>
              )}
              {!isStaff && (
                <Text style={{ fontSize: 14, color: '#71717a', marginTop: 6 }}>{user?.phone || '未绑定手机'}</Text>
              )}
              <View style={{ display: 'flex', flexDirection: 'row', alignItems: 'center', marginTop: 8 }}>
                <View
                  style={{ backgroundColor: 'rgba(255,255,255,0.8)', border: '1px solid #f4f4f5', color: '#92400e', fontSize: 12, fontWeight: '700', padding: '0 16px', height: 32, borderRadius: 999, boxShadow: '0 1px 2px rgba(0,0,0,0.05)', display: 'flex', alignItems: 'center', justifyContent: 'center', alignSelf: 'flex-start' }}
                  onClick={handleLogout}
                >
                  退出登录
                </View>
                {!isGuest && showLoginPointSwitch && (
                  <View
                    data-testid="profile-switch-login-point"
                    style={{ marginLeft: 8, backgroundColor: 'rgba(255,255,255,0.8)', border: '1px solid #f4f4f5', color: '#92400e', fontSize: 12, fontWeight: '700', padding: '0 16px', height: 32, borderRadius: 999, boxShadow: '0 1px 2px rgba(0,0,0,0.05)', display: 'flex', alignItems: 'center', justifyContent: 'center', alignSelf: 'flex-start' }}
                    onClick={handleSwitchAccount}
                  >
                    切换登录点
                  </View>
                )}
              </View>
              </>
            )}
          </View>
          </View>
        </View>

        {/* 2. 金刚过滤区 */}
        <View style={{ marginLeft: 16, marginRight: 16, backgroundColor: '#fff', borderRadius: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', marginTop: 12, padding: 16, display: 'flex', justifyContent: 'space-around' }}>
          {isGuest ? (
            <>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12, opacity: 0.5 }}>
                <View style={{ fontSize: 24, marginBottom: 4 }}>🔒</View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>待付款</Text>
              </View>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12, opacity: 0.5 }}>
                <View style={{ fontSize: 24, marginBottom: 4 }}>🔒</View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>租赁中</Text>
              </View>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12, opacity: 0.5 }}>
                <View style={{ fontSize: 24, marginBottom: 4 }}>🔒</View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>维修中</Text>
              </View>
            </>
          ) : isStaff ? (
            <>
              {isPureTech ? (
                <>
                  {/* #2089 纯维修师：待报价（角标）/ 维修中 / 已完成 / 系统通知 */}
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => nav('/pages-weapp/my-repairs/index?tab=service&group=pending_quote')}>
                <View style={{ fontSize: 24, marginBottom: 4, position: 'relative' }}>
                  📝
                  {pendingQuoteCount > 0 && <Badge count={pendingQuoteCount} />}
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>待报价</Text>
              </View>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => nav('/pages-weapp/my-repairs/index?tab=service&group=working')}>
                <View style={{ fontSize: 24, marginBottom: 4, position: 'relative' }}>
                  🛠️
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>维修中</Text>
              </View>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => nav('/pages-weapp/my-repairs/index?tab=service&group=done')}>
                <View style={{ fontSize: 24, marginBottom: 4, position: 'relative' }}>
                  ✅
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>已完成</Text>
              </View>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => nav('/pages-weapp/messages/index')}>
                <View style={{ fontSize: 24, marginBottom: 4, position: 'relative' }}>
                  🔔
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>系统通知</Text>
              </View>
                </>
              ) : (
                <>
                  {/* 网点员工（现状四项）+ #2089 员工兼师傅加「待报价」 */}
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => nav('/pages-weapp/staff-orders/index')}>
                <View style={{ fontSize: 24, marginBottom: 4, position: 'relative' }}>
                  📋
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>订单管理</Text>
              </View>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => nav('/pages-weapp/staff-instruments/index')}>
                <View style={{ fontSize: 24, marginBottom: 4, position: 'relative' }}>
                  🎸
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>乐器管理</Text>
              </View>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => nav('/pages-weapp/receiving-interface/index')}>
                <View style={{ fontSize: 24, marginBottom: 4, position: 'relative' }}>
                  📥
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>接收</Text>
              </View>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => nav('/pages-weapp/shipping-interface/index')}>
                <View style={{ fontSize: 24, marginBottom: 4, position: 'relative' }}>
                  📤
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>发货</Text>
              </View>
              {isTech && (
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => nav('/pages-weapp/my-repairs/index?tab=service&group=pending_quote')}>
                <View style={{ fontSize: 24, marginBottom: 4, position: 'relative' }}>
                  📝
                  {pendingQuoteCount > 0 && <Badge count={pendingQuoteCount} />}
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>待报价</Text>
              </View>
              )}
              {transitMember && (
                <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => nav('/pages-weapp/transit-workbench/index')}>
                  <View style={{ fontSize: 24, marginBottom: 4 }}>🚚</View>
                  <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>中转工作台</Text>
                </View>
              )}
                </>
              )}
            </>
          ) : (
            <>
              {/* #2177 顾客金刚区：租赁记录 / 维修记录 / 待支付 / 租赁中（#3804） */}
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => goMyLeasesStatus('')}>
                <View style={{ fontSize: 24, marginBottom: 4 }}>
                  📋
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>租赁记录</Text>
              </View>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => nav('/pages-weapp/my-repairs/index')}>
                <View style={{ fontSize: 24, marginBottom: 4 }}>
                  🔧
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>维修记录</Text>
              </View>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => goMyLeasesStatus('reserved')}>
                <View style={{ fontSize: 24, marginBottom: 4, position: 'relative' }}>
                  📥
                  {orderCounts.reserved > 0 && <Badge count={orderCounts.reserved} />}
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>待支付</Text>
              </View>
              <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', paddingTop: 4, paddingBottom: 4, borderRadius: 12 }} onClick={() => goMyLeasesStatus('in_lease')}>
                <View style={{ fontSize: 24, marginBottom: 4, position: 'relative' }}>
                  💬
                  {orderCounts.in_lease > 0 && <Badge count={orderCounts.in_lease} />}
                </View>
                <Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>租赁中</Text>
              </View>
            </>
          )}
        </View>

        {/* 4. 下方通用抽屉式列表 */}
        <View style={{ marginLeft: 16, marginRight: 16, backgroundColor: '#fff', borderRadius: 16, boxShadow: '0 1px 2px 0 rgba(0,0,0,0.05)', marginTop: 12, padding: 16 }}>
          {/* 1. 平台规则（非游客） */}
          {!isGuest && (
            <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', paddingTop: 14, paddingBottom: 14, borderBottom: '1px solid #f4f4f5' }} onClick={() => nav('/pages-weapp/setting/index')}>
              <View style={{ display: 'flex', alignItems: 'center' }}>
                <Text style={{ fontSize: 18, marginRight: 8 }}>📄</Text>
                <Text style={{ fontSize: 16, fontWeight: '700', color: '#27272a' }}>平台规则</Text>
              </View>
              <Text style={{ fontSize: 14, color: '#d4d4d8' }}>❯</Text>
            </View>
          )}
          {/* 2. 会员中心（顾客） */}
          {!isStaff && !isGuest && (
            <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', paddingTop: 14, paddingBottom: 14, borderBottom: '1px solid #f4f4f5' }} onClick={() => nav('/pages-weapp/membership/index')}>
              <View style={{ display: 'flex', alignItems: 'center' }}>
                <Text style={{ fontSize: 18, marginRight: 8 }}>👑</Text>
                <Text style={{ fontSize: 16, fontWeight: '700', color: '#27272a' }}>会员中心</Text>
              </View>
              <Text style={{ fontSize: 14, color: '#d4d4d8' }}>❯</Text>
            </View>
          )}
          {/* 3. 个人资料（非游客） */}
          {!isGuest && (
            <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', paddingTop: 14, paddingBottom: 14, borderBottom: '1px solid #f4f4f5' }} onClick={() => nav('/pages-weapp/profile/edit/index')}>
              <View style={{ display: 'flex', alignItems: 'center' }}>
                <Text style={{ fontSize: 18, marginRight: 8 }}>✏️</Text>
                <Text style={{ fontSize: 16, fontWeight: '700', color: '#27272a' }}>个人资料</Text>
              </View>
              <Text style={{ fontSize: 14, color: '#d4d4d8' }}>❯</Text>
            </View>
          )}
          {/* 4. 系统通知（非游客） */}
          {!isGuest && (
            <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', paddingTop: 14, paddingBottom: 14, borderBottom: '1px solid #f4f4f5' }} onClick={() => nav('/pages-weapp/messages/index')}>
              <View style={{ display: 'flex', alignItems: 'center' }}>
                <Text style={{ fontSize: 18, marginRight: 8 }}>✉️</Text>
                <Text style={{ fontSize: 16, fontWeight: '700', color: '#27272a' }}>系统通知</Text>
              </View>
              <View style={{ display: 'flex', alignItems: 'center' }}>
                {unreadCount > 0 && <Text style={{ fontSize: 12, color: '#FF2A55', fontWeight: '700', marginRight: 4 }}>{unreadCount}条未读</Text>}
                <Text style={{ fontSize: 14, color: '#d4d4d8' }}>❯</Text>
              </View>
            </View>
          )}
          {/* 5. 申请发票（顾客） */}
          {!isStaff && !isGuest && (
            <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', paddingTop: 14, paddingBottom: 14, borderBottom: '1px solid #f4f4f5' }} onClick={() => nav('/pages-weapp/invoice/index')}>
              <View style={{ display: 'flex', alignItems: 'center' }}>
                <Text style={{ fontSize: 18, marginRight: 8 }}>🧾</Text>
                <Text style={{ fontSize: 16, fontWeight: '700', color: '#27272a' }}>申请发票</Text>
              </View>
              <Text style={{ fontSize: 14, color: '#d4d4d8' }}>❯</Text>
            </View>
          )}
          {/* #2216 机制 / #2222 文案: 加入商户（定向邀请）——仅存在对我的 pending 邀请时显示；对齐 H5
              #3087：行尾显示合并后的条目数角标（1 条网点级 = 1，不按底层邀请行数） */}
          {pendingInvites.length > 0 && (
            <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', paddingTop: 14, paddingBottom: 14, borderBottom: '1px solid #f4f4f5' }} onClick={() => setShowJoin(true)}>
              <View style={{ display: 'flex', alignItems: 'center' }}>
                <Text style={{ fontSize: 18, marginRight: 8 }}>🤝</Text>
                <Text style={{ fontSize: 16, fontWeight: '700', color: '#27272a' }}>加入商户</Text>
              </View>
              <View style={{ display: 'flex', alignItems: 'center' }}>
                <View style={{ minWidth: 18, height: 18, borderRadius: 999, backgroundColor: '#FF2A55', display: 'flex', alignItems: 'center', justifyContent: 'center', paddingLeft: 5, paddingRight: 5, marginRight: 6 }}>
                  <Text style={{ fontSize: 11, color: '#fff', fontWeight: '700' }}>{pendingInvites.length}</Text>
                </View>
                <Text style={{ fontSize: 14, color: '#d4d4d8' }}>❯</Text>
              </View>
            </View>
          )}
          {/* 6. 商务合作（全员） */}
          <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', paddingTop: 14, paddingBottom: 14, borderBottom: '1px solid #f4f4f5' }} onClick={() => nav('/pages-weapp/content/index?key=cooperation')}>
            <View style={{ display: 'flex', alignItems: 'center' }}>
              <Text style={{ fontSize: 18, marginRight: 8 }}>💼</Text>
              <Text style={{ fontSize: 16, fontWeight: '700', color: '#27272a' }}>商务合作</Text>
            </View>
            <Text style={{ fontSize: 14, color: '#d4d4d8' }}>❯</Text>
          </View>
          {/* 7. 联系我们（全员） */}
          <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', paddingTop: 14, paddingBottom: 14, borderBottom: '1px solid #f4f4f5' }} onClick={() => nav('/pages-weapp/content/index?key=contact_us')}>
            <View style={{ display: 'flex', alignItems: 'center' }}>
              <Text style={{ fontSize: 18, marginRight: 8 }}>📞</Text>
              <Text style={{ fontSize: 16, fontWeight: '700', color: '#27272a' }}>联系我们</Text>
            </View>
            <Text style={{ fontSize: 14, color: '#d4d4d8' }}>❯</Text>
          </View>
          {/* 8. 关于（全员） */}
          <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', paddingTop: 14, paddingBottom: 14 }} onClick={() => nav('/pages-weapp/about/index')}>
            <View style={{ display: 'flex', alignItems: 'center' }}>
              <Text style={{ fontSize: 18, marginRight: 8 }}>ℹ️</Text>
              <Text style={{ fontSize: 16, fontWeight: '700', color: '#27272a' }}>关于</Text>
            </View>
            <Text style={{ fontSize: 14, color: '#d4d4d8' }}>❯</Text>
          </View>
        </View>

        {/* #1692: frontend package version for build attribution */}
        {env.version && (
          <Text style={{ display: 'block', textAlign: 'center', fontSize: 12, color: '#d4d4d8', marginTop: 24, marginBottom: 12 }}>
            v{env.version}
          </Text>
        )}
        {/* 底部垫片：BottomNav 为 absolute 覆盖层，滚到底时需 ≥nav 高度的
            内边距才能让版本号浮在导航上方可见（菜单加长后曾遮挡） */}
        <View style={{ height: 120 + safeBottom }} />
      </ScrollView>

      {/* 待提交订单弹层（#2041/#2053 整改） */}
      {showPending && (
        <View style={{ position: 'fixed', left: 0, right: 0, top: 0, bottom: 0, zIndex: 50, backgroundColor: 'rgba(0,0,0,0.5)', display: 'flex', alignItems: 'flex-end' }}
          onClick={() => setShowPending(false)}>
          <View style={{ backgroundColor: '#fff', width: '100%', minHeight: 120, maxHeight: '70vh', borderRadius: '16px 16px 0 0', padding: 16, paddingBottom: 16 + safeBottom, overflow: 'scroll' }}
            onClick={e => e.stopPropagation()}>
            <Text style={{ fontSize: 15, fontWeight: '700', color: '#18181b', display: 'block', marginBottom: 12 }}>待提交订单</Text>
            {pendingLoading ? (
              <Text style={{ fontSize: 13, color: '#a1a1aa' }}>加载中...</Text>
            ) : pendingList.length === 0 ? (
              <Text style={{ fontSize: 13, color: '#a1a1aa' }}>暂无待提交订单</Text>
            ) : pendingList.map(item => (
              <View key={item.id} style={{ borderBottom: '1px solid #f4f4f5', paddingTop: 10, paddingBottom: 10 }}>
                <Text style={{ fontSize: 13, color: '#18181b', display: 'block' }}>乐器：{item.payload?.instrument_id || '—'}</Text>
                <View style={{ display: 'flex', gap: 8, marginTop: 8 }}>
                  <View onClick={() => removePending(item.id)}
                    style={{ flex: 1, height: 32, borderRadius: 16, backgroundColor: '#f4f4f5', display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
                    <Text style={{ color: '#3f3f46', fontSize: 12, fontWeight: '700' }}>取消</Text>
                  </View>
                  <View onClick={() => continuePending(item)}
                    style={{ flex: 1, height: 32, borderRadius: 16, backgroundColor: '#915F38', display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
                    <Text style={{ color: '#fff', fontSize: 12, fontWeight: '700' }}>{idVerified ? '继续提交' : '完成实名后提交'}</Text>
                  </View>
                </View>
              </View>
            ))}
          </View>
        </View>
      )}

      {/* 5. 底部固定导航栏 — #3087 D3：「我的」角标 = 个人中心可见数字徽标之和（两端共用 profileBadgeTotal） */}
      <BottomNav
        active="profile"
        badges={{
          profile: profileBadgeTotal({
            isStaff,
            isTech,
            unreadCount,
            pendingInviteCount: pendingInvites.length,
            pendingQuoteCount,
            orderCounts,
          }),
        }}
      />

      <EditProfileModal
        visible={showEdit}
        user={user}
        baseUrl={baseUrl}
        onClose={() => setShowEdit(false)}
        onSave={(updated) => { setUser({ ...user, ...updated }); setShowEdit(false) }}
      />
      <JoinSiteModal visible={showJoin} onClose={() => setShowJoin(false)} onAccepted={() => { setShowJoin(false); fetchPendingInvites(); if (isStaff) refreshStaffData() }} />
    </View>
    </ErrorBoundary>
  )
}
