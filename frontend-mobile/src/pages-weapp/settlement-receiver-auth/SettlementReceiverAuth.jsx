import { useState } from 'react'
import Taro from '@tarojs/taro'
import { View, Text, Button, Input } from '@tarojs/components'
import { wxLogin, request, env, navigation } from '../../platform'

const INVALID_TOKEN_MESSAGE = '授权链接无效，请返回 PC 端重新生成二维码'
const EXPIRED_MESSAGE = '二维码已过期或已失效，请返回 PC 端重新生成二维码'
const CANCELLED_MESSAGE = '授权已取消，请返回 PC 端重新生成二维码'
const FAILURE_MESSAGE = '授权失败，请稍后重试'
const CANCELLED_DONE_MESSAGE = '已取消授权，请返回 PC 端重新生成二维码'

const pageStyle = {
  minHeight: '100vh',
  padding: '24px 20px',
  backgroundColor: '#fafafa',
  boxSizing: 'border-box',
}
const cardStyle = {
  backgroundColor: '#fff',
  borderRadius: 12,
  padding: 20,
  boxSizing: 'border-box',
}
const titleStyle = {
  display: 'block',
  fontSize: 18,
  fontWeight: '700',
  color: '#27272a',
  marginBottom: 8,
}
const textStyle = {
  display: 'block',
  fontSize: 14,
  color: '#52525b',
  lineHeight: '22px',
  marginBottom: 12,
}
const labelStyle = {
  display: 'block',
  fontSize: 13,
  color: '#3f3f46',
  marginBottom: 6,
}
const inputStyle = {
  height: 44,
  padding: '0 12px',
  border: '1px solid #d4d4d8',
  borderRadius: 8,
  fontSize: 14,
  boxSizing: 'border-box',
  width: '100%',
  marginBottom: 16,
}
const primaryBtn = {
  backgroundColor: '#915F38',
  color: '#fff',
  borderRadius: 8,
  height: 48,
  fontSize: 15,
  fontWeight: '700',
  border: 'none',
  margin: 0,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
}
const secondaryBtn = {
  ...primaryBtn,
  backgroundColor: '#fff',
  color: '#52525b',
  border: '1px solid #d4d4d8',
  marginTop: 12,
}

export function parseSettlementReceiverToken(params) {
  const raw = params || {}
  let token = raw.token ? String(raw.token) : ''
  if (!token && raw.scene) {
    let decoded = String(raw.scene)
    try { decoded = decodeURIComponent(decoded) } catch { /* keep raw scene */ }
    if (decoded.startsWith('psr_')) token = decoded
  }
  if (!token.startsWith('psr_')) return ''
  return token
}

function resolveConfirmMessage(result) {
  const serverMessage = result && typeof result.message === 'string' ? result.message : ''
  if (serverMessage.includes('过期')) return EXPIRED_MESSAGE
  if (serverMessage.includes('取消')) return CANCELLED_MESSAGE
  if (result && (result.code === 50200 || result.code === 50000 || result.code === 500)) return FAILURE_MESSAGE
  if (result && result.code === 40002 && serverMessage) return serverMessage
  if (!result || result.code !== 20000) return serverMessage || FAILURE_MESSAGE
  return FAILURE_MESSAGE
}

export default function SettlementReceiverAuth() {
  const [token] = useState(() => parseSettlementReceiverToken(Taro.getCurrentInstance().router?.params || {}))
  const [receiverName, setReceiverName] = useState('')
  const [submitting, setSubmitting] = useState(false)
  const [cancelling, setCancelling] = useState(false)
  const [status, setStatus] = useState(token ? 'idle' : 'invalid')
  const [message, setMessage] = useState(token ? '' : INVALID_TOKEN_MESSAGE)
  const [authorized, setAuthorized] = useState(null)

  const handleNameInput = (event) => {
    const value = event?.detail?.value ?? event?.target?.value ?? ''
    setReceiverName(String(value))
  }

  const goBack = () => {
    if (navigation && typeof navigation.safeBack === 'function') {
      navigation.safeBack()
    }
  }

  const failWith = (text) => {
    setMessage(text)
    setStatus('error')
  }

  const handleConfirm = async () => {
    if (!token || submitting) return
    const name = receiverName.trim()
    if (!name) {
      failWith('请填写收款人姓名')
      return
    }
    setSubmitting(true)
    setMessage('')
    try {
      const code = await wxLogin()
      if (!code) {
        failWith(FAILURE_MESSAGE)
        return
      }
      const res = await request(`${env.apiBaseUrl}/public/settlement-receiver-auth/${encodeURIComponent(token)}/confirm`, {
        method: 'POST',
        body: JSON.stringify({ wx_code: code, receiver_name: name }),
      })
      const result = await res.json()
      if (result && result.code === 20000) {
        const data = result.data || {}
        setAuthorized({
          receiverName: data.receiver_name || name,
          receiverAccountMasked: data.receiver_account_masked || '',
        })
        setStatus('success')
        setMessage('')
        return
      }
      failWith(resolveConfirmMessage(result))
    } catch {
      failWith(FAILURE_MESSAGE)
    } finally {
      setSubmitting(false)
    }
  }

  const handleCancel = async () => {
    if (!token || cancelling) return
    setCancelling(true)
    setMessage('')
    try {
      const res = await request(`${env.apiBaseUrl}/public/settlement-receiver-auth/${encodeURIComponent(token)}/cancel`, {
        method: 'POST',
      })
      const result = await res.json()
      if (result && result.code === 20000) {
        setStatus('cancelled')
        setMessage(CANCELLED_DONE_MESSAGE)
        return
      }
      const serverMessage = result && typeof result.message === 'string' ? result.message : ''
      failWith(serverMessage || FAILURE_MESSAGE)
    } catch {
      failWith(FAILURE_MESSAGE)
    } finally {
      setCancelling(false)
    }
  }

  return (
    <View style={pageStyle}>
      <View style={cardStyle}>
        <Text style={titleStyle}>分账接收方授权</Text>
        {status === 'invalid' && (
          <View>
            <Text style={textStyle}>{message}</Text>
            <Button style={secondaryBtn} onClick={goBack}>返回</Button>
          </View>
        )}
        {status !== 'invalid' && (
          <View>
            {status === 'idle' && (
              <View>
                <Text style={textStyle}>请确认将当前微信作为商户分账个人接收方。</Text>
                <Text style={labelStyle}>收款人姓名（用于对账展示）</Text>
                <Input
                  style={inputStyle}
                  value={receiverName}
                  placeholder="请填写收款人姓名"
                  onInput={handleNameInput}
                />
                <Button style={primaryBtn} onClick={handleConfirm} disabled={submitting}>
                  {submitting ? '处理中...' : '确认授权'}
                </Button>
                <Button style={secondaryBtn} onClick={handleCancel} disabled={cancelling}>
                  {cancelling ? '处理中...' : '取消授权'}
                </Button>
              </View>
            )}
            {status === 'success' && authorized && (
              <View>
                <Text style={textStyle}>授权成功</Text>
                <Text style={labelStyle}>收款人：{authorized.receiverName}</Text>
                <Text style={textStyle}>账号标识：{authorized.receiverAccountMasked}</Text>
                <Text style={textStyle}>请返回 PC 端保存分账配置</Text>
                <Button style={secondaryBtn} onClick={goBack}>返回</Button>
              </View>
            )}
            {status === 'cancelled' && (
              <View>
                <Text style={textStyle}>{message}</Text>
                <Button style={secondaryBtn} onClick={goBack}>返回</Button>
              </View>
            )}
            {status === 'error' && (
              <View>
                <Text style={textStyle}>{message}</Text>
                <Button style={secondaryBtn} onClick={goBack}>返回</Button>
              </View>
            )}
          </View>
        )}
      </View>
    </View>
  )
}
