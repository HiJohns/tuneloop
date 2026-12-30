import { useState, useEffect } from 'react'
import Taro from '@tarojs/taro'
import { View, Text, Button } from '@tarojs/components'
import { wxLogin, storage, session, env, request, navigation, dialog } from '../../platform'
import { maskOpenid } from '../../utils/wechatBind.mjs'
import { resolveLogin } from '../../services/api'
import { resolveErrorMessage } from '../../services/errorMessages'

const primaryBtn = {
  backgroundColor: '#915F38',
  color: '#fff',
  borderRadius: 22,
  height: 48,
  padding: '0 32px',
  fontSize: 14,
  fontWeight: '700',
  border: 'none',
  margin: 0,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
}

const secondaryBtn = {
  ...primaryBtn,
  backgroundColor: 'transparent',
  color: '#52525b',
  border: '1px solid #d4d4d8',
  marginTop: 10,
}

export default function Bind() {
  const [status, setStatus] = useState('loading')
  const [bindToken, setBindToken] = useState('')
  const [mergeInfo, setMergeInfo] = useState(null)
  const [mergeResult, setMergeResult] = useState(null)
  // #2601：失败态文案统一由解析层（services/errorMessages.js）给出，页面只保留
  // 调用点 fallback；否则持久失败（500/50015 配置异常）会被写成可重试的「请重试」。
  const [failText, setFailText] = useState('')
  // #2840：只有「凭证/二维码失效」这类服务端拒绝才提示重新生成二维码；
  // 网络瞬时失败不得误导用户去让管理员重发码。
  const [showMergeHint, setShowMergeHint] = useState(false)

  useEffect(() => {
    const params = Taro.getCurrentInstance().router?.params || {}
    // Two entry paths: direct query param (?token=) and mini-program code
    // scene (scene=bind_<token>, URL-encoded). See #1640.
    let token = params.token || ''
    if (!token && params.scene) {
      const decoded = decodeURIComponent(params.scene)
      if (decoded.startsWith('bind_')) token = decoded.slice(5)
    }
    if (!token) {
      setStatus('error')
      return
    }
    setBindToken(token)
    doBind(token)
  }, [])

  const doBind = async (token) => {
    try {
      const code = await wxLogin()
      if (!code) { setStatus('error'); return }
      const res = await request(`${env.apiBaseUrl}/auth/wx-accounts?code=${encodeURIComponent(code)}`)
      const result = await res.json()
      const openid = result?.data?.openid
      if (result.code === 20000 && openid) {
        const payload = { token, wx_openid: openid }
        if (result.data.exchange_token) payload.exchange_token = result.data.exchange_token
        const confRes = await request(`${env.apiBaseUrl}/wechat-bind/confirm`, {
          method: 'POST',
          body: JSON.stringify(payload),
        })
        const confResult = await confRes.json()
        if (confResult.code === 20000) {
          setStatus('success')
          return
        }
        // #2410 D3 / #2445：该微信已绑定其他账户 → 在 Bind 页直接确认合并，
        // 不再把员工引到「我的 → 编辑资料」的不可达路径。
        if (confResult.code === 40900 && confResult.data?.needs_merge) {
          setMergeInfo(confResult.data)
          setStatus('needs_merge')
          return
        }
        setFailText(resolveErrorMessage(confResult, '绑定失败，请稍后重试'))
      }
      setStatus('error')
    } catch {
      setStatus('error')
    }
  }

  // #2445：X（管理员预建）→ obsolete，Y（员工个人账户）保留并接收网点身份。
  // #2567 变更点 4：二次确认——合并前必须让顾客看到「绑定到哪个组织、原来是谁、
  // 原员工账户将被废止」，避免一键合并掉别人的员工身份。
  const doMerge = async () => {
    if (!bindToken || !mergeInfo?.merge_ticket) {
      setStatus('error')
      return
    }
    const orgLabel = mergeInfo?.org_name || '该组织'
    const staffLabel = mergeInfo?.staff_name || '原员工'
    const confirmed = await dialog.confirm(
      `确认合并？\n\n将把「${orgLabel}」的员工身份绑定到你的账户（原员工：${staffLabel}）。\n合并后原员工账户（${staffLabel}）将被废止，不再出现在成员列表。`
    )
    if (!confirmed) return
    setStatus('merging')
    try {
      const res = await request(`${env.apiBaseUrl}/wechat-bind/merge`, {
        method: 'POST',
        body: JSON.stringify({ token: bindToken, merge_ticket: mergeInfo.merge_ticket }),
      })
      const result = await res.json()
      if (result.code === 20000 && result.data?.merged) {
        setMergeResult(result.data)
        setStatus('merged')
        return
      }
      setFailText(resolveErrorMessage(result, '合并失败，请稍后重试'))
      // #2840：服务端 40002/40004 = token 或 merge_ticket 失效 → 才提示重新生成二维码。
      setShowMergeHint([40002, 40004].includes(Number(result.code)))
      setStatus('merge_error')
    } catch {
      setShowMergeHint(false)
      setStatus('merge_error')
    }
  }

  // 合并后当前 token 的员工上下文已变化：清会话，重新微信登录时进入登录点选择
  // （顾客 + 网点），个人中心随后显示「切换登录点」。
  const goRelogin = async () => {
    storage.removeItem('token')
    storage.removeItem('token_expiry')
    storage.removeItem('refresh_token')
    storage.removeItem('login_contexts')
    storage.removeItem('login_context')
    session.removeItem('wx_accounts_prefetched')
    session.removeItem('wx_login_token')
    // 合并后 Y 具备「顾客 + 网点」上下文：直接拉起登录，进入身份选择页。
    const ok = await resolveLogin('profile')
    if (ok) Taro.reLaunch({ url: '/pages-weapp/profile/index' })
  }

  return (
    <View style={{ height: '100vh', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#fafafa', padding: 32, boxSizing: 'border-box' }}>
      {status === 'loading' && <Text style={{ color: '#a1a1aa' }}>正在绑定...</Text>}
      {status === 'merging' && <Text style={{ color: '#a1a1aa' }}>正在合并账户...</Text>}

      {status === 'success' && (
        <View style={{ alignItems: 'center' }}>
          <Text style={{ display: 'block', fontSize: 48, marginBottom: 16 }}>✅</Text>
          <Text style={{ display: 'block', fontSize: 18, fontWeight: '700', color: '#000', marginBottom: 8, textAlign: 'center' }}>绑定成功</Text>
          <Text style={{ display: 'block', fontSize: 14, color: '#71717a', marginBottom: 24, textAlign: 'center' }}>PC 端将自动刷新</Text>
          <Button onClick={() => navigation.safeBack()} style={primaryBtn}>返回</Button>
        </View>
      )}

      {status === 'needs_merge' && (
        <View style={{ alignItems: 'center', padding: 12, width: '100%', boxSizing: 'border-box' }}>
          <Text style={{ display: 'block', fontSize: 48, marginBottom: 16 }}>🔗</Text>
          <Text style={{ display: 'block', fontSize: 18, fontWeight: '700', color: '#000', marginBottom: 8, textAlign: 'center' }}>该微信已绑定个人账户</Text>
          <View style={{ width: '100%', backgroundColor: '#fff', borderRadius: 12, padding: 16, boxSizing: 'border-box', marginBottom: 12 }}>
            <Text style={{ display: 'block', fontSize: 14, color: '#18181b', lineHeight: '22px', textAlign: 'center' }}>
              将绑定到 {mergeInfo?.org_name || '该组织'}（原员工：{mergeInfo?.staff_name || '原员工'}）
            </Text>
            <Text style={{ display: 'block', fontSize: 13, color: '#b45309', lineHeight: '20px', textAlign: 'center', marginTop: 6 }}>
              原员工账户将被废止，网点身份与角色转入你的个人账户；合并后可重新登录并切换为员工身份。
            </Text>
          </View>
          {maskOpenid(mergeInfo?.openid) ? (
            <Text style={{ display: 'block', fontSize: 12, color: '#a1a1aa', marginBottom: 16, textAlign: 'center' }}>
              绑定编号：{maskOpenid(mergeInfo?.openid)}
            </Text>
          ) : null}
          {mergeInfo?.merge_ticket ? (
            <View style={{ width: '100%', display: 'flex', flexDirection: 'column' }}>
              <Button onClick={doMerge} style={primaryBtn}>确认合并（原员工账户将废止）</Button>
              <Button onClick={() => navigation.safeBack()} style={secondaryBtn}>取消</Button>
            </View>
          ) : (
            <>
              <Text style={{ display: 'block', fontSize: 13, color: '#b45309', marginBottom: 16, textAlign: 'center', lineHeight: '20px' }}>
                当前服务端未返回合并凭证，请让管理员重新生成绑定二维码后再扫码。
              </Text>
              <Button onClick={() => navigation.safeBack()} style={primaryBtn}>返回</Button>
            </>
          )}
        </View>
      )}

      {status === 'merged' && (
        <View style={{ alignItems: 'center', width: '100%', boxSizing: 'border-box' }}>
          <Text style={{ display: 'block', fontSize: 48, marginBottom: 16 }}>✅</Text>
          <Text style={{ display: 'block', fontSize: 18, fontWeight: '700', color: '#000', marginBottom: 8, textAlign: 'center' }}>合并成功</Text>
          <Text style={{ display: 'block', fontSize: 14, color: '#71717a', marginBottom: 12, textAlign: 'center', lineHeight: '22px' }}>
            员工身份已转入你的个人账户，原员工账户已废止。请重新登录小程序，在「我的」页点击「切换登录点」进入员工身份。
          </Text>
          {mergeResult?.needs_credentials ? (
            <>
              <Text style={{ display: 'block', fontSize: 13, color: '#b45309', marginBottom: 12, textAlign: 'center', lineHeight: '20px' }}>
                你还没有设置登录用户名/密码，设置后可用于 PC 后台登录。
              </Text>
              {/* #2992：必须把合并目标（to_user_id）带到设置页——设置页据此校验
                  「声明目标 == 当前会话 sub」，防止残留他人 token 时写错账户。 */}
              <Button
                onClick={() => navigation.navigateTo(
                  `/pages-weapp/credentials/index?username=${encodeURIComponent(mergeResult.suggested_username || '')}`
                  + `&to_user_id=${encodeURIComponent(mergeResult.to_user_id || '')}`
                )}
                style={{ ...primaryBtn, marginBottom: 10 }}
              >
                设置登录账号
              </Button>
            </>
          ) : null}
          <Button onClick={goRelogin} style={primaryBtn}>去登录</Button>
        </View>
      )}

      {status === 'merge_error' && (
        <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
          <Text style={{ display: 'block', fontSize: 48, marginBottom: 16 }}>❌</Text>
          <Text style={{ display: 'block', fontSize: 18, fontWeight: '700', color: '#000', marginBottom: 8 }}>合并失败</Text>
          <Text style={{ display: 'block', fontSize: 14, color: '#71717a', marginBottom: 8, textAlign: 'center', lineHeight: '22px' }}>
            {failText || '合并失败，请稍后重试'}
          </Text>
          {showMergeHint && (
            <Text style={{ display: 'block', fontSize: 14, color: '#71717a', marginBottom: 24, textAlign: 'center', lineHeight: '22px' }}>
              请让管理员重新生成绑定二维码后再扫码。
            </Text>
          )}
          <Button onClick={() => navigation.safeBack()} style={primaryBtn}>返回</Button>
        </View>
      )}

      {status === 'error' && (
        <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
          <Text style={{ display: 'block', fontSize: 48, marginBottom: 16 }}>❌</Text>
          <Text style={{ display: 'block', fontSize: 18, fontWeight: '700', color: '#000', marginBottom: 8 }}>绑定失败</Text>
          <Text style={{ display: 'block', fontSize: 14, color: '#71717a', marginBottom: 24, textAlign: 'center', lineHeight: '22px' }}>
            {failText || '绑定失败，请稍后重试'}
          </Text>
          <Button onClick={() => navigation.safeBack()} style={primaryBtn}>返回</Button>
        </View>
      )}
    </View>
  )
}
