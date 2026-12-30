// #2244：协议勾选（显性阅读同意流，方案 1：复用 #2258 合并阅读页）
// 行为：未选中点击 → 进入合并阅读页的「同意流」；已选中点击 → 直接取消。
// 结果回写：storage 标记 + eventBus（H5 SPA/整页返回）+ useDidShow（weapp 返回栈）。
// #3838：多个注册页实例堆叠时，同意结果按 request_id 隔离，实例只消费自己的结果。

import Taro from '@tarojs/taro'
import { useEffect, useCallback, useRef } from 'react'
import { Text, View } from '@tarojs/components'
import { env, eventBus, navigation, storage, useDidShow } from '../platform'
import { t } from '../i18n'

export const AGREEMENT_CONSENT_RESULT_KEY = 'agreement_consent_result'
export const AGREEMENT_CONSENT_EVENT = 'agreementConsentChanged'
export const AGREEMENT_CONSENT_REQUEST_KEY = 'agreement_consent_request'
export const agreementConsentResultKey = (requestId) => `agreement_consent_result:${requestId}`

const CONSENT_URL_H5 = '/content?key=related_agreements&consent=1'
const CONSENT_URL_WEAPP = '/pages-weapp/content/index?key=related_agreements&consent=1'

let consentRequestSeq = 0
function nextConsentRequestId() {
  consentRequestSeq += 1
  const rand = Math.random().toString(36).slice(2, 8)
  return `${Date.now().toString(36)}-${consentRequestSeq}-${rand}`
}

export default function AgreementCheckbox({ agreed, onChange, style, onOpenConsent, onOpenRead }) {
  const pendingRequestRef = useRef('')

  const applyResult = useCallback(() => {
    const isWeapp = env.isMiniProgram
    const pendingId = pendingRequestRef.current || (!isWeapp ? (storage.getItem(AGREEMENT_CONSENT_REQUEST_KEY) || '') : '')
    if (pendingId) {
      const result = storage.getItem(agreementConsentResultKey(pendingId))
      if (result) {
        storage.removeItem(agreementConsentResultKey(pendingId))
        if (!isWeapp && storage.getItem(AGREEMENT_CONSENT_REQUEST_KEY) === pendingId) {
          storage.removeItem(AGREEMENT_CONSENT_REQUEST_KEY)
        }
        pendingRequestRef.current = ''
        onChange(result === 'agree')
        return
      }
      if (!isWeapp) {
        storage.removeItem(AGREEMENT_CONSENT_REQUEST_KEY)
      }
      return
    }
    const result = storage.getItem(AGREEMENT_CONSENT_RESULT_KEY)
    if (!result) return
    storage.removeItem(AGREEMENT_CONSENT_RESULT_KEY)
    onChange(result === 'agree')
  }, [onChange])

  // H5：整页返回（挂载时读取）/ SPA 返回（事件）
  useEffect(() => { applyResult() }, [applyResult])
  useEffect(() => {
    eventBus.on(AGREEMENT_CONSENT_EVENT, applyResult)
    return () => eventBus.off(AGREEMENT_CONSENT_EVENT, applyResult)
  }, [applyResult])
  // weapp：navigateBack 不重新挂载页面 → 页面显示时读取（#2267 统一走 platform）。
  useDidShow(() => {
    if (env.isMiniProgram) applyResult()
  })

  // #2244 审计修复（Bug 1）：H5 必须走 SPA 路由（保留页面状态 + 返回时挂载回填确定），
  // 由调用页传入 useNavigate 包装；weapp 保持 navigateTo。未传回调时降级为整页跳转。
  const openConsent = () => {
    const requestId = nextConsentRequestId()
    pendingRequestRef.current = requestId
    if (env.isMiniProgram) {
      Taro.navigateTo({ url: `${CONSENT_URL_WEAPP}&request_id=${encodeURIComponent(requestId)}` })
      return
    }
    storage.setItem(AGREEMENT_CONSENT_REQUEST_KEY, requestId)
    if (onOpenConsent) {
      onOpenConsent()
      return
    }
    navigation.redirect(CONSENT_URL_H5)
  }
  const openPlainRead = () => {
    if (env.isMiniProgram) {
      Taro.navigateTo({ url: '/pages-weapp/content/index?key=related_agreements' })
      return
    }
    if (onOpenRead) {
      onOpenRead()
      return
    }
    navigation.redirect('/content?key=related_agreements')
  }
  const toggle = () => {
    if (agreed) {
      onChange(false)
      return
    }
    openConsent()
  }

  return (
    <View style={{ display: 'flex', flexDirection: 'row', alignItems: 'center', flexWrap: 'wrap', ...style }}>
      <View
        onClick={toggle}
        style={{ width: 18, height: 18, borderRadius: 4, border: agreed ? 'none' : '1px solid #d4d4d8', backgroundColor: agreed ? '#915F38' : '#fff', display: 'flex', alignItems: 'center', justifyContent: 'center', flexShrink: 0 }}
      >
        {agreed ? <Text style={{ color: '#fff', fontSize: 12, lineHeight: '18px' }}>✓</Text> : null}
      </View>
      <Text style={{ fontSize: 12, color: '#a1a1aa', marginLeft: 8 }}>{t("我已阅读并同意所有「")}</Text>
      <Text style={{ fontSize: 12, color: '#915F38' }} onClick={openPlainRead}>{t("相关协议")}</Text>
      <Text style={{ fontSize: 12, color: '#a1a1aa' }}>」</Text>
    </View>
  )
}
