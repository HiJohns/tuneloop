// IdPhotoUploader — 身份证单面上传组件（H5 + weapp 共用，#1599/#1787）
// Props:
//   side: 'front' | 'back' | 'other'
//   initialUrl: 已上传的照片 URL（从 GET /user/id-photos 或 /users/me 预填）
//   onChange(url): 上传成功后回调新 URL；点击删除后回调 ''
//   onSelect(file): 延迟上传模式下用户新选图（父组件感知已选图）
//   onClear(): 点击删除当前图片后回调（父组件撤销 onSelect 侧的状态——#1845 R1）
//   defer: 延迟上传模式（注册页专用）——仅本地预览，通过 uploadPending() 显式上传
//   holdUpload: 类型未就绪时暂存本地预览，holdUpload 变为 false 后自动上传（#3823）
//   sessionUpload: { sessionId } — 延迟上传时使用会话级端点（无 token）
import { useState, useRef, useEffect, useImperativeHandle, forwardRef } from 'react'
import Taro from '@tarojs/taro'
import { View, Text, Image } from '@tarojs/components'
import { dialog, uploadFile, env, storage, session } from '../platform'
import { resolveErrorMessage, resolveUploadError, resolveUploadFailureMessage } from '../services/api'
import { t } from '../i18n'
import { resolveIdPhotoDeleteAction } from '../utils/idPhotoDeleteRule'


// #3007: 上传链路任何失败都必须显式可见（中文原因 + 可重试），且父组件必须能感知。
// 失败原因优先级：服务端可读文案（resolveUploadError / resolveErrorMessage）→ 网络/选择兜底文案。
// #3160: 只有 CJK 文案可直出——`Failed to fetch` / `NetworkError` 等 ASCII 原串不得抛给用户
// （docs/cases/id-photos.md §上传失败与重试口径）。
const CJK_RE = /[\u3400-\u4dbf\u4e00-\u9fff]/
const describeUploadError = (err, fallback) => {
  const raw = err && err.message ? String(err.message) : ''
  if (!raw || raw === 'upload failed') return fallback
  if (!CJK_RE.test(raw)) return fallback
  return raw
}

const describeChooseError = (err) => {
  const raw = err && (err.errMsg || err.message) ? String(err.errMsg || err.message) : ''
  if (/cancel/i.test(raw)) return t('已取消选择图片')
  if (/auth|deny|denied|permission/i.test(raw)) return t('未获得相册/相机权限，请在微信设置中允许后重试')
  return t('选择图片失败，请重试')
}

// #3160: 上传/删除响应必须先解析再判定。weapp 两条链路给的 `data` 形状不同：
//   * 上传走 platform.uploadFile（wx.uploadFile）→ `data` 是**字符串**，需 JSON.parse；
//   * 删除走 Taro.request（dataType=json）→ `data` 已是**对象**，再 parse 必抛 SyntaxError
//     （Round 1 审计 Bug 1：删除成功也会被判成失败）。
// H5 是 Response，需 await json()。两者都兼容；解析失败/非对象一律回落空对象 →
// 调用方走中文兜底，绝不把 HTML/空 body 当作可读原因。
const readUploadJson = async (resp) => {
  try {
    const raw = env.isMiniProgram ? resp?.data : await resp?.json()
    if (raw && typeof raw === 'object') return raw
    if (typeof raw !== 'string' || !raw.trim()) return {}
    const parsed = JSON.parse(raw)
    return parsed && typeof parsed === 'object' ? parsed : {}
  } catch {
    return {}
  }
}

// #3160: weapp Taro.request 返回 {statusCode, data}，与 H5 Response 不同形——归一成
// readUploadJson 可解析的形状（删除路径专用，上传路径由 platform.uploadFile 归一）。
const normalizeDeleteResponse = (res) => ({
  ok: res?.statusCode >= 200 && res?.statusCode < 300,
  status: res?.statusCode || 0,
  data: res?.data,
})

const IdPhotoUploader = forwardRef(function IdPhotoUploader({ side, initialUrl = '', onChange, onSelect, onClear, defer = false, holdUpload = false, sessionUpload, leftAligned = false, extraFields = {}, beforeUpload, uploadPath = '', label: customLabel, onUploadStateChange, deleteContext = null }, ref) {
  const [url, setUrl] = useState(initialUrl || '')
  const [uploading, setUploading] = useState(false)
  const [pendingFile, setPendingFile] = useState(null)
  const fileInputRef = useRef(null)
  // #3823: 最新 extraFields 通过 ref 读取，保证类型变化触发自动上传时携带最新类型，
  // 且不因对象 identity 变化重跑自动上传 effect。
  const extraFieldsRef = useRef(extraFields)
  extraFieldsRef.current = extraFields
  const pendingUploadRef = useRef(null)

  // #1686: initialUrl arrives asynchronously (EditProfile fetchUser) — the
  // component state must follow the prop after mount, otherwise the saved
  // id photo never shows when re-opening the edit page.
  // #3531: 离页期间上传完成→返回重挂/刷新后 initialUrl 变为新 URL 时也要同步
  // （旧逻辑 `!url` 只在空预览时生效，会保留旧图/旧 URL）；上传中或 defer
  // 已选本地文件时不覆盖预览。
  const lastInitialUrlRef = useRef(initialUrl || '')
  useEffect(() => {
    if (!initialUrl) return
    // 只在 initialUrl 真的切换到新值（或从上传态恢复后）同步；本地删除清空
    // url 时 initialUrl prop 仍是旧值，不得用旧值把刚删除的照片回弹回来。
    if (initialUrl === lastInitialUrlRef.current) return
    if (uploading || pendingFile) return
    lastInitialUrlRef.current = initialUrl
    setUrl(initialUrl)
  }, [initialUrl, uploading, pendingFile])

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
      const customUpload = !!uploadPath
      const customPath = uploadPath ? (uploadPath.startsWith('/') ? uploadPath : `/${uploadPath}`) : ''
      const uploadUrl = customUpload
        ? `${base}${customPath}`
        : useSession
          ? `${base}/auth/registration-sessions/${sessionUpload.sessionId}/id-photo`
          : `${base}/user/id-photo`
      // #2184: 统一走 platform.uploadFile；会话上传为匿名 public 端点 → auth:false，用户上传自动注入 token
      const resp = await uploadFile(uploadUrl, fileOrPath, {
        name: 'file',
        formData: customUpload ? { ...extraFields } : { side, ...extraFields },
        auth: !useSession,
      })
      // #3160: 先解析响应体，再判定状态——旧的「先 throw 'upload failed'」会让
      // 403/40902 等服务端中文原因永远到不了用户（只能看到通用「证件照上传失败」）。
      const json = await readUploadJson(resp)
      if (!resp.ok) {
        throw new Error(resolveUploadFailureMessage(resp, json, t('证件照上传失败，请检查网络后重试')))
      }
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
    // 保留 beforeUpload 前置钩子；证件类型/介绍信已退役。
    if (beforeUpload) {
      const msg = beforeUpload(fileOrPath)
      if (msg) {
        if (env.isMiniProgram) dialog.toast(msg)
        else dialog.alert(msg)
        return
      }
    }
    if (defer || holdUpload) {
      setPendingFile(fileOrPath)
      setUrl(env.isMiniProgram ? fileOrPath : URL.createObjectURL(fileOrPath))
      if (onSelect) onSelect(fileOrPath) // #1845: 通知父组件已选图
      return
    }
    // #3823: 清除陈旧待上传状态，避免即时上传与 pendingFile 双状态并存。
    setPendingFile(null)
    uploadToServer(fileOrPath)
  }

  // #3823: 待上传文件的唯一上传实现（uploadPending 与 holdUpload 自动上传共用），
  // 以 in-flight promise 防重入：重复调用返回同一结果，不并发重复请求。
  const uploadPendingNow = (overrideSessionId, overrideExtraFields) => {
    if (pendingUploadRef.current) return pendingUploadRef.current
    // 'skip' = 该槽未选图（注册页勿判为失败——#1845：空槽误报上传失败）。
    if (!pendingFile) return Promise.resolve('skip')
    const fileToUpload = pendingFile
    const task = (async () => {
      setUploading(true)
      reportUploadState('uploading')
      try {
        const base = env.apiBaseUrl || '/api'
        const useSession = overrideSessionId || sessionUpload?.sessionId
        const customUpload = !!uploadPath
        const customPath = uploadPath ? (uploadPath.startsWith('/') ? uploadPath : `/${uploadPath}`) : ''
        const uploadUrl = customUpload
          ? `${base}${customPath}`
          : useSession
            ? `${base}/auth/registration-sessions/${useSession}/id-photo`
            : `${base}/user/id-photo`

        const mergedExtra = { ...extraFieldsRef.current, ...(overrideExtraFields || {}) }
        // #2184: 统一走 platform.uploadFile；会话上传匿名 auth:false，用户上传自动注入 token
        const resp = await uploadFile(uploadUrl, fileToUpload, {
          name: 'file',
          formData: customUpload ? { ...mergedExtra } : { side, ...mergedExtra },
          auth: !useSession,
        })
        // #3160: 与立即上传同一顺序——先解析响应体，再判定（延迟上传同样要展示服务端原文）。
        const json = await readUploadJson(resp)
        if (!resp.ok) {
          throw new Error(resolveUploadFailureMessage(resp, json, t('证件照上传失败，请检查网络后重试')))
        }
        const authErr = resolveUploadError(resp, json)
        if (authErr) throw new Error(authErr)
        if (json.code === 20000) {
          setPendingFile(null)
          const uploadedUrl = json.data?.url || ''
          if (uploadedUrl) {
            setUrl(uploadedUrl)
            if (onChange) onChange(uploadedUrl)
          }
          reportUploadState('done')
          return uploadedUrl || side // session upload returns no url
        }
        throw new Error(resolveErrorMessage(json, 'upload failed'))
      } catch (err) {
        // #3007: 失败显式可见（中文原因 + 父组件可感知），不静默返回 null；保留 pendingFile 供重试/重选。
        const reason = describeUploadError(err, t('证件照上传失败，请检查网络后重试'))
        notifyFailure(reason)
        reportUploadState('failed', reason)
        return null
      } finally {
        setUploading(false)
        pendingUploadRef.current = null
      }
    })()
    pendingUploadRef.current = task
    return task
  }

  useImperativeHandle(ref, () => ({
    // #3518: 父组件（编辑资料「重新提交第二证件照」CTA）触发重新选择文件。
    chooseFile: () => {
      if (env.isMiniProgram) handleWeappChoose()
      else fileInputRef.current?.click()
    },
    // True when the user picked a local image (defer/holdUpload) or an uploaded URL exists.
    hasFile: () => !!(pendingFile || url),
    // Explicit upload for defer mode (registration pages): returns URL or null.
    // overrideSessionId (#1807): 新建注册 session 后显式传入新 sid——
    // prop 更新有 React 批处理时序延迟，注册页在创建 session 后立即上传时
    // 直接传 sid，避免走 user/id-photo 端点（匿名 401 上传失败）。
    uploadPending: async (overrideSessionId, overrideExtraFields) => (
      uploadPendingNow(overrideSessionId, overrideExtraFields)
    ),
  }))

  // #3823: 类型就绪（holdUpload=false）且有本地暂存文件 → 自动上传一次；
  // 依赖只用 [defer, holdUpload, pendingFile]，extraFields 经 ref 读取最新值。
  // 失败保留 pendingFile 且依赖不变，不会无限重试；重选/切类型后可再次触发。
  useEffect(() => {
    if (defer || holdUpload || !pendingFile) return
    uploadPendingNow()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [defer, holdUpload, pendingFile])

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
    // #3823: defer/holdUpload 的本地待上传预览仅清本地，不发 DELETE、不影响已存照片。
    if ((defer || holdUpload) && pendingFile) {
      setPendingFile(null)
      setUrl(initialUrl || '')
      if (onClear) onClear()
      reportUploadState('done')
      return
    }
    // #3561: with deleteContext (EditProfile), block while an instrument is
    // unreturned and pick the copy by verification status. Without it
    // (register/Checkout callers) keep the legacy confirmation flow (#3160).
    let confirmMessage = '删除后需重新上传并重新审核，确定删除该证件照？'
    if (deleteContext) {
      const action = resolveIdPhotoDeleteAction(side, deleteContext)
      if (action.type === 'blocked') {
        notifyFailure(t(action.message))
        return
      }
      confirmMessage = action.message
    }
    // #3160: 删除会丢弃已审核通过的证件照 → 必须二次确认（文案 owner = ui.md §2.25）。
    // 取消时零副作用：不发请求、不改本地状态。
    const confirmed = await dialog.confirm(t(confirmMessage))
    if (!confirmed) return

    // #3520: custom upload slots (e.g. guarantee contract) only clear local state;
    // never DELETE /user/id-photo (that would wipe the user's own ID photo).
    if (uploadPath) {
      setUrl('')
      setPendingFile(null)
      if (onChange) onChange('')
      if (onClear) onClear()
      reportUploadState('done')
      return
    }

    const base = env.apiBaseUrl || '/api'
    const headers = { Authorization: 'Bearer ' + getToken() }
    let resp
    try {
      if (env.isMiniProgram) {
        resp = normalizeDeleteResponse(await Taro.request({
          url: `${base}/user/id-photo?side=${side}`,
          method: 'DELETE',
          header: headers,
        }))
      } else {
        resp = await fetch(`${base}/user/id-photo?side=${side}`, { method: 'DELETE', headers })
      }
    } catch {
      // #3160: 网络层失败同样不得清空本地预览（旧实现无条件 setUrl('') 造成 UI 与服务端分叉）。
      notifyFailure(t('删除失败，请重试'))
      return
    }

    const json = await readUploadJson(resp)
    if (!resp.ok || json.code !== 20000) {
      notifyFailure(resolveUploadFailureMessage(resp, json, t('删除失败，请重试')))
      return
    }

    setUrl('')
    setPendingFile(null)
    if (onChange) onChange('')
    // 删图后同步撤销 onSelect 记录的父组件状态。
    if (onClear) onClear()
    // #3160: 删除成功后清除该槽的历史上传失败态，否则保存门禁会一直拦住用户。
    reportUploadState('done')
  }

  const labelMap = { front: '正面', back: '反面', other: '其他证件' }
  const label = customLabel || labelMap[side] || side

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
