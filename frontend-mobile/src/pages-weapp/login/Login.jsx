import { useState, useRef } from 'react'
import Taro from '@tarojs/taro'
import { View, Text, Button, Input } from '@tarojs/components'
import {dialog, wxLogin, storage, session, env, request, eventBus, navigation } from '../../platform'
import { resolveErrorMessage, openSinglePage } from '../../services/api'
import { computeExpiryMs } from '../../services/sessionToken.mjs'
import { parseJWT } from '../../platform/init'
import AgreementCheckbox from '../../components/AgreementCheckbox'
import { parsePwdLoginPending } from '../../utils/accountSelect.mjs'
import { t } from '../../i18n'



const TAB_PAGES = ['/pages-weapp/home/index', '/pages-weapp/mall/index', '/pages-weapp/profile/index']

// redirectTo cannot target tabBar pages; use switchTab for those.
function navigatePostAuth(url) {
  if (TAB_PAGES.includes(url)) {
    Taro.switchTab({ url })
  } else {
    Taro.redirectTo({ url })
  }
}

async function handleWxLogin() {
  Taro.showLoading({ title: '正在登录...' })
  try {
    const code = await wxLogin()
    if (!code) { Taro.hideLoading(); return }
    const res = await request(`${env.apiBaseUrl}/auth/wx-login`, {
      method: 'POST',
      body: JSON.stringify({ code }),
    })
    const result = await res.json()
    if (result.code === 20000 && result.data?.token) {
      storage.setItem('token', result.data.token)
      // #2325: 与其余登录路径一致写入过期时间，否则 getToken() 立即判定未登录
      storage.setItem('token_expiry', String(computeExpiryMs(result.data.expires_in, result.data.token)))
      // #2111/#2325: /auth/wx-login 不返回 refresh_token；清除陈旧值，避免跨账号复用
      storage.removeItem('refresh_token')
      Taro.hideLoading()
      eventBus.emit('loginSuccess')
      // New user (incl. GUEST from openid-not-found): must go to registration
      // FIRST — a stale post_auth_redirect must not hijack the flow (#1535).
      if (result.data.is_new === true) {
        openSinglePage('/pages-weapp/profile-complete/index', { replace: true })
        return
      }
      const postAuth = session.getItem('post_auth_redirect')
      if (postAuth) {
        session.removeItem('post_auth_redirect')
        navigatePostAuth(postAuth)
        return
      }
      const pages = Taro.getCurrentPages()
      if (pages.length > 1) {
        navigation.safeBack()
      } else {
        Taro.switchTab({ url: '/pages-weapp/home/index' })
      }
      return
    }
  } catch {}
  Taro.hideLoading()
}

async function handleIAMLogin(identifier, password) {
  Taro.showLoading({ title: '正在登录...' })
  try {
    const res = await request(`${env.apiBaseUrl}/auth/login`, {
      method: 'POST',
      body: JSON.stringify({ identifier, password }),
    })
    const result = await res.json()
    // #3565: multi-context password login must not store a token — stash the
    // single-use exchange token + contexts and move to the account-select step.
    if (result.code === 20000 && result.data?.needs_context_selection) {
      const payload = {
        exchange_token: result.data.exchange_token || '',
        user_id: result.data.user_id || '',
        contexts: result.data.contexts || [],
      }
      const parsed = parsePwdLoginPending(payload)
      if (!parsed) {
        dialog.toast('登录信息不完整，请重试')
        Taro.hideLoading()
        return
      }
      // #3601: drop stale WeChat login residue before entering pending selection.
      session.removeItem('wx_accounts_prefetched')
      session.removeItem('wx_login_token')
      session.setItem('pwd_login_pending', JSON.stringify(payload))
      const verified = parsePwdLoginPending(session.getItem('pwd_login_pending'))
      if (!verified) {
        dialog.toast('登录信息保存失败，请重试')
        Taro.hideLoading()
        return
      }
      Taro.hideLoading()
      Taro.redirectTo({ url: '/pages-weapp/account-select/index?mode=pwd-select' })
      return
    }
    if (result.code === 20000 && result.data?.access_token) {
      storage.setItem('token', result.data.access_token)
      storage.setItem('token_expiry', (Date.now() + (result.data.expires_in || 3600) * 1000).toString())
      // #2111/#3565: refresh_token set-or-clear + login_context derived from JWT claims.
      if (result.data.refresh_token) storage.setItem('refresh_token', result.data.refresh_token)
      else storage.removeItem('refresh_token')
      try {
        const claims = parseJWT(result.data.access_token) || {}
        const loginContext = { type: claims.oid ? 'org' : 'customer', context: claims.oid || '' }
        const userId = claims.user_id || claims.sub || ''
        if (userId) loginContext.user_id = userId
        storage.setItem('login_context', JSON.stringify(loginContext))
      } catch {
        storage.removeItem('login_context')
      }
      // #3601: old account contexts/prefetch must not leak into a new account session.
      try { storage.removeItem('login_contexts') } catch { /* ignore storage errors */ }
      session.removeItem('wx_accounts_prefetched')
      session.removeItem('wx_login_token')
      session.removeItem('pwd_login_pending')
      eventBus.emit('loginSuccess')
      Taro.hideLoading()
      const postAuth = session.getItem('post_auth_redirect')
      if (postAuth) {
        session.removeItem('post_auth_redirect')
        navigatePostAuth(postAuth)
      } else {
        const pages = Taro.getCurrentPages()
        if (pages.length > 1) {
          navigation.safeBack()
        } else {
          Taro.switchTab({ url: '/pages-weapp/profile/index' })
        }
      }
      return
    }
    dialog.toast(resolveErrorMessage(result, '登录失败 [L1]'))
  } catch (err) {
    dialog.toast(t('网络错误 ') + (err.message || ''))
  }
  Taro.hideLoading()
}

function handleGuestBrowse() {
  navigation.safeBack()
}

export default function Login() {
  const [identifier, setIdentifier] = useState('')
  const [password, setPassword] = useState('')
  const [agreed, setAgreed] = useState(false) // #2206: 协议同意
  const [tapCount, setTapCount] = useState(0)
  const [showDevMode, setShowDevMode] = useState(false)
  const loginInFlightRef = useRef(false)

  const handleVersionTap = () => {
    const next = tapCount + 1
    setTapCount(next)
    if (next >= 5) {
      setShowDevMode(true)
      setTapCount(0)
    }
  }

  // #2206: 协议同意校验（模块级函数无法访问组件 state，在组件内校验）
  const handleWxLoginClick = async () => {
    if (!agreed) {
      dialog.toast(t("请阅读并同意《相关协议》"))
      return
    }
    if (loginInFlightRef.current) return
    loginInFlightRef.current = true
    try {
      await handleWxLogin()
    } finally {
      loginInFlightRef.current = false
    }
  }

  const handleIAMLoginClick = async () => {
    if (!agreed) {
      dialog.toast(t("请阅读并同意《相关协议》"))
      return
    }
    if (loginInFlightRef.current) return
    loginInFlightRef.current = true
    try {
      await handleIAMLogin(identifier, password)
    } finally {
      loginInFlightRef.current = false
    }
  }

  return (
    <View style={{ height: '100vh', width: '100vw', backgroundColor: '#fafafa' }}>
      <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', height: '100%', width: '100%', paddingLeft: 32, paddingRight: 32, boxSizing: 'border-box' }}>
      <Text style={{ fontSize: 28, fontWeight: '900', color: '#000', marginBottom: 48 }}>{t("登录")}</Text>

      {/* Channel 1: WeChat one-click */}
      <View style={{ width: '100%', paddingLeft: 0, paddingRight: 0 }}>
        <Button onClick={handleWxLoginClick}
          style={{ margin: 0, width: '100%', backgroundColor: '#07c160', color: '#fff', borderRadius: 24, fontSize: 16, fontWeight: '700', marginBottom: 16, paddingTop: 12, paddingBottom: 12, border: 'none', boxSizing: 'border-box' }}>
          <Text style={{ color: '#fff', fontSize: 16, fontWeight: '700' }}>{t("📱 微信用户一键登录")}</Text>
        </Button>
      </View>

      {/* Divider */}
      <View style={{ display: 'flex', alignItems: 'center', width: '100%', marginBottom: 16 }}>
        <View style={{ flex: 1, height: 1, backgroundColor: '#e4e4e7' }} />
        <Text style={{ paddingLeft: 12, paddingRight: 12, fontSize: 14, color: '#a1a1aa' }}>{t("其他方式")}</Text>
        <View style={{ flex: 1, height: 1, backgroundColor: '#e4e4e7' }} />
      </View>

      {/* Channel 2: IAM account login */}
      <View style={{ width: '100%', marginBottom: 12 }}>
        <Input placeholder={t("用户名 / 邮箱 / 手机号")} value={identifier} onInput={e => setIdentifier(e.detail.value)}
          style={{ margin: 0, width: '100%', height: 44, border: '1px solid #d4d4d8', borderRadius: 12, padding: '0 16px', boxSizing: 'border-box', fontSize: 14, lineHeight: '44px', marginBottom: 12 }} />
        <Input placeholder={t("密码")} password value={password} onInput={e => setPassword(e.detail.value)}
          style={{ margin: 0, width: '100%', height: 44, border: '1px solid #d4d4d8', borderRadius: 12, padding: '0 16px', boxSizing: 'border-box', fontSize: 14, lineHeight: '44px', marginBottom: 16 }} />
         <Button onClick={handleIAMLoginClick}
          style={{ margin: 0, width: '100%', height: 44, backgroundColor: '#915F38', color: '#fff', borderRadius: 22, fontSize: 14, fontWeight: '700', lineHeight: '44px', boxSizing: 'border-box' }}>
          {t("登录")}
        </Button>
      </View>

      {/* Channel 3: Guest browse */}
      <View style={{ marginTop: 24 }}>
        <Text style={{ fontSize: 14, color: '#71717a' }} onClick={handleGuestBrowse}>{t("👀 随便看看")}</Text>
      </View>

      {/* #2206/#2244: 协议同意（必选，显性阅读同意流） */}
      <AgreementCheckbox agreed={agreed} onChange={setAgreed} style={{ marginTop: 20 }} />

      {/* Developer mode toggle */}
      <Text style={{ fontSize: 10, color: '#d4d4d8', marginTop: 32 }} onClick={handleVersionTap}>{t("版本 v")}{env.version || 'dev'}</Text>
      {showDevMode && (
        <View style={{ marginTop: 12, width: '100%' }}>
          <Button onClick={() => { storage.removeItem('token'); storage.removeItem('token_expiry'); navigation.safeBack() }}
            style={{ width: '100%', height: 36, backgroundColor: '#fee2e2', color: '#b91c1c', borderRadius: 8, fontSize: 12, display: 'flex', alignItems: 'center', justifyContent: 'center', lineHeight: '36px' }}>
            {t("清除 Token")}
          </Button>
        </View>
      )}
    </View>
    </View>
  )
}
