// IdPhotoUploader — 身份证单面上传组件（H5 + weapp 共用，#1599/#1787）
// Props:
//   side: 'front' | 'back' | 'other'
//   initialUrl: 已上传的照片 URL（从 GET /user/id-photos 或 /users/me 预填）
//   onChange(url): 上传成功后回调新 URL；点击删除后回调 ''
//   onSelect(file): 延迟上传模式下用户新选图（父组件感知已选图）
//   onClear(): 点击删除当前图片后回调（父组件撤销 onSelect 侧的状态——#1845 R1）
//   defer: 延迟上传模式（注册页专用）——仅本地预览，通过 uploadPending() 显式上传
//   sessionUpload: { sessionId } — 延迟上传时使用会话级端点（无 token）
import { useState, useRef, useEffect, useImperativeHandle, forwardRef } from 'react'
import Taro from '@tarojs/taro'
import { View, Text, Image } from '@tarojs/components'
import { dialog, uploadFile, env, storage, session } from '../platform'
import { resolveErrorMessage, resolveUploadError } from '../services/api'
import { t } from '../i18n'


// #3007: 上传链路任何失败都必须显式可见（中文原因 + 可重试），且父组件必须能感知。
// 失败原因优先级：服务端可读文案（resolveUploadError / resolveErrorMessage）→ 网络/选择兜底文案。
const describeUploadError = (err, fallback) => {
  const raw = err && err.message ? String(err.message) : ''
  if (!raw || raw === 'upload failed') return fallback
  return raw
}

const describeChooseError = (err) => {
  const raw = err && (err.errMsg || err.message) ? String(err.errMsg || err.message) : ''
  if (/cancel/i.test(raw)) return t('已取消选择图片')
  if (/auth|deny|denied|permission/i.test(raw)) return t('未获得相册/相机权限，请在微信设置中允许后重试')
  return t('选择图片失败，请重试')
}

const IdPhotoUploader = forwardRef(function IdPhotoUploader({ side, initialUrl = '', onChange, onSelect, onClear, defer = false, sessionUpload, leftAligned = false, extraFields = {}, beforeUpload, onUploadStateChange }, ref) {
  const [url, setUrl] = useState(initialUrl || '')
  const [uploading, setUploading] = useState(false)
  const [pendingFile, setPendingFile] = useState(null)
  const fileInputRef = useRef(null)

  // #1686: initialUrl arrives asynchronously (EditProfile fetchUser) — the
  // component state must follow the prop after mount, otherwise the saved
  // id photo never shows when re-opening the edit page.
  useEffect(() => {
    if (initialUrl && !url) setUrl(initialUrl)
  }, [initialUrl])

  const getToken = () => storage.getItem('token') || session.getItem('token')

  // #1686: backend returns relative /uploads/media/... paths — weapp Image
  // needs a full URL (same-origin works on H5).
  const resolveImageUrl = (u) => {
    if (!u || !u.startsWith('/')) return u
    if (!env.isMiniProgram) return u
    const base = (env.apiBaseUrl || '').replace(/\/api$/, '')
    return base + u
  }

  const notifyFailure = (message) => {
    const msg = message || t('证件照上传失败，请重试')
    if (env.isMiniProgram) {
      dialog.toast(msg)
    } else {
      dialog.alert(msg)
    }
  }

  const reportUploadState = (state, message) => {
    if (onUploadStateChange) onUploadStateChange(state, message)
  }

  const uploadToServer = async (fileOrPath) => {
    setUploading(true)
    reportUploadState('uploading')
    try {
      const base = env.apiBaseUrl || '/api'
      // Determine upload endpoint: session-scoped (no auth) or user-scoped (with token)
      const useSession = sessionUpload?.sessionId
      const uploadUrl = useSession
        ? `${base}/auth/registration-sessions/${sessionUpload.sessionId}/id-photo`
        : `${base}/user/id-photo`
      // #2184: 统一走 platform.uploadFile；会话上传为匿名 public 端点 → auth:false，用户上传自动注入 token
      const resp = await uploadFile(uploadUrl, fileOrPath, {
        name: 'file',
        formData: { side, ...extraFields },
        auth: !useSession,
      })
      if (!resp.ok) throw new Error('upload failed')
      const json = env.isMiniProgram ? JSON.parse(resp.data) : await resp.json()
      const authErr = resolveUploadError(resp, json)
      if (authErr) throw new Error(authErr)
      if (json.code === 20000 && json.data?.url) {
        setUrl(json.data.url)
        if (onChange) onChange(json.data.url)
        reportUploadState('done')
      } else if (json.code === 20000) {
        // Session upload returns no url (file stored server-side by key)
        if (onChange) onChange(side) // signal success with side name
        reportUploadState('done')
      } else {
        throw new Error(resolveErrorMessage(json, 'upload failed'))
      }
    } catch (err) {
      // #3007: 失败必须是显式分支——中文原因 + 通知父组件（不得静默当 skip）。
      const reason = describeUploadError(err, t('证件照上传失败，请检查网络后重试'))
      notifyFailure(reason)
      reportUploadState('failed', reason)
    } finally {
      setUploading(false)
    }
  }

  // Defer mode: keep the file locally until uploadPending() is called.
  const handleSelect = (fileOrPath) => {
    // #2057: 第二证件存在前置条件（先选类型；student 必传介绍信）——
    // 返回错误文案时中断上传，避免服务端 40902。
    if (beforeUpload) {
      const msg = beforeUpload(fileOrPath)
      if (msg) {
        if (env.isMiniProgram) dialog.toast(msg)
        else dialog.alert(msg)
        return
      }
    }
    if (defer) {
      setPendingFile(fileOrPath)
      setUrl(env.isMiniProgram ? fileOrPath : URL.createObjectURL(fileOrPath))
      if (onSelect) onSelect(fileOrPath) // #1845: 通知父组件已选图（豁免判定/标签）
      return
    }
    uploadToServer(fileOrPath)
  }

  useImperativeHandle(ref, () => ({
    // True when the user picked a local image (defer) or an uploaded URL exists.
    hasFile: () => !!(pendingFile || url),
    // Explicit upload for defer mode (registration pages): returns URL or null.
    // overrideSessionId (#1807): 新建注册 session 后显式传入新 sid——
    // prop 更新有 React 批处理时序延迟，注册页在创建 session 后立即上传时
    // 直接传 sid，避免走 user/id-photo 端点（匿名 401 上传失败）。
    uploadPending: async (overrideSessionId, overrideExtraFields) => {
      // 'skip' = 该槽未选图（注册页勿判为失败——#1845：空槽误报上传失败）。
      if (!pendingFile) return 'skip'
      setUploading(true)
      reportUploadState('uploading')
      try {
        const base = env.apiBaseUrl || '/api'
        const useSession = overrideSessionId || sessionUpload?.sessionId
        const uploadUrl = useSession
          ? `${base}/auth/registration-sessions/${useSession}/id-photo`
          : `${base}/user/id-photo`

        // #2184: 统一走 platform.uploadFile；会话上传匿名 auth:false，用户上传自动注入 token
        const resp = await uploadFile(uploadUrl, pendingFile, {
          name: 'file',
          formData: { side, ...extraFields, ...(overrideExtraFields || {}) },
          auth: !useSession,
        })
        if (!resp.ok) throw new Error('upload failed')
        const json = env.isMiniProgram ? JSON.parse(resp.data) : await resp.json()
        const authErr = resolveUploadError(resp, json)
        if (authErr) throw new Error(authErr)
        if (json.code === 20000) {
          setPendingFile(null)
          reportUploadState('done')
          return json.data?.url || side // session upload returns no url
        }
        throw new Error(resolveErrorMessage(json, 'upload failed'))
      } catch (err) {
        // #3007: 失败显式可见（中文原因 + 父组件可感知），不静默返回 null。
        const reason = describeUploadError(err, t('证件照上传失败，请检查网络后重试'))
        notifyFailure(reason)
        reportUploadState('failed', reason)
        return null
      } finally {
        setUploading(false)
      }
    },
  }))

  const handleWeappChoose = () => {
    Taro.chooseImage({ count: 1, sizeType: ['compressed'], sourceType: ['album', 'camera'] })
      .then(res => {
        const path = res.tempFilePaths?.[0]
        if (path) {
          handleSelect(path)
          return
        }
        // #3007: 选择返回空素材不得静默——显式中文提示可重试。
        notifyFailure(t('未获取到图片，请重新选择'))
      })
      .catch((err) => {
        // #3007: 空 catch 会把“选图失败/权限拒绝”吞成无事发生（H2 静默失败源）。
        notifyFailure(describeChooseError(err))
      })
  }

  const handleH5File = (e) => {
    const file = e.target.files?.[0]
    if (file) handleSelect(file)
    e.target.value = ''
  }

  const handleRemove = async () => {
    // Best-effort server-side delete; keep the UI consistent even if it fails
    try {
      const base = env.apiBaseUrl || '/api'
      const headers = { Authorization: 'Bearer ' + getToken() }
      if (env.isMiniProgram) {
        await Taro.request({ url: `${base}/user/id-photo?side=${side}`, method: 'DELETE', header: headers })
      } else {
        await fetch(`${base}/user/id-photo?side=${side}`, { method: 'DELETE', headers })
      }
    } catch { /* ignore */ }
    setUrl('')
    setPendingFile(null)
    if (onChange) onChange('')
    // #1845 R1: 删图后同步撤销 onSelect 记录的父组件状态（如学生证豁免
    // otherPicked），否则父组件误判「已传证」而放行无证提交。
    if (onClear) onClear()
  }

  const labelMap = { front: '正面', back: '反面', other: '其他证件' }
  const label = labelMap[side] || side

  return (
    <View className={`flex flex-col ${leftAligned ? 'items-start' : 'items-center'}`}>
      {url ? (
        <View className="relative w-32">
          {env.isMiniProgram ? (
            <Image src={resolveImageUrl(url)} mode="aspectFill" className="w-32 h-20 rounded-lg" style={{ width: 128, height: 80 }} />
          ) : (
            <img src={url} alt={`身份证${label}`} className="w-32 h-20 object-cover rounded-lg" />
          )}
          <View className="absolute -top-2 -right-2 w-5 h-5 bg-red-500 text-white rounded-full flex items-center justify-center text-xs"
            onClick={handleRemove}>✕</View>
        </View>
      ) : (
        <View className="w-32 h-20 border-2 border-dashed border-gray-300 rounded-lg flex flex-col items-center justify-center"
          onClick={env.isMiniProgram ? handleWeappChoose : () => fileInputRef.current?.click()}>
          <Text className="text-gray-400 text-xs">{label}</Text>
          <Text className="text-gray-300 text-xs mt-1">{uploading ? '上传中...' : '点击上传'}</Text>
        </View>
      )}
      {!env.isMiniProgram && (
        <input ref={fileInputRef} type="file" accept="image/jpeg,image/png,image/webp"
          className="hidden" onChange={handleH5File} />
      )}
    </View>
  )
})

export default IdPhotoUploader
