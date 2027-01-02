// FaceVerify — 人脸识别模式独立页（#1807 → #1811 重构）
// 编辑资料页身份证照未验证时，黄色警告 + 链接进入本页。
// weapp：全屏 Camera 前摄预览 + 快门（拍照+自动录像+眨眼引导）→ 自动上传 → 自动返回。
// H5：保留卡片式 FaceCaptureUploader（下期统一）。
import { useState, useEffect, useRef } from 'react'
import Taro from '@tarojs/taro'
import { View, Text, Camera, Image, Input, Button } from '@tarojs/components'
import { useNavigate } from 'react-router-dom'
import { apiFetch, resolveErrorMessage, resolveUploadError } from '../services/api'
import { env, dialog, uploadFile, getCameraContext, storage, useDidShow } from '../platform'
import { getAppConfig } from '../platform/init'
import FaceCaptureUploader from '../components/FaceCaptureUploader'
import H5PageHeader from '../components/H5PageHeader'
import { setIdentityVerifyCache } from '../hooks/useIdentityGuard'
// #2109: E证通小程序 SDK（weapp 自动核身；顶层无 wx 访问，H5 打包安全）
import { startEid } from '../mp_ecard_sdk/main'
import { t } from '../i18n'
// #3065: 自动核身跳转失败的唯一分类/文案出口（D1：页面只消费，不内联第二份关键词表）
import { classifyEidJumpFailure, EID_JUMP_CANCEL, EID_JUMP_BLOCKED, EID_JUMP_FAILED, EID_JUMP_TOAST } from '../utils/eidJumpFailure'


const ACTION_PROMPTS = ['请眨眨眼', '请左右转头', '请张嘴', '请微笑']

// #3491: 本地上传恢复标记（weapp 记录临时视频路径；H5 只记录上传已发起）。
// 损坏/非对象标记一律清除并视为无标记，不 crash。
const RESUME_MARKER_KEY = 'face_capture_upload_resume_v1'

const readResumeMarker = () => {
  const raw = storage.getItem(RESUME_MARKER_KEY)
  if (!raw) return null
  let parsed = null
  try {
    parsed = JSON.parse(raw)
  } catch {
    storage.removeItem(RESUME_MARKER_KEY)
    return null
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    storage.removeItem(RESUME_MARKER_KEY)
    return null
  }
  return {
    videoPath: typeof parsed.videoPath === 'string' ? parsed.videoPath : '',
    startedAt: typeof parsed.startedAt === 'number' ? parsed.startedAt : 0,
  }
}

const saveResumeMarker = (videoPath) => {
  const marker = { videoPath: videoPath || '', startedAt: Date.now() }
  storage.setJSON(RESUME_MARKER_KEY, marker)
  return marker
}

const deleteResumeMarker = () => {
  storage.removeItem(RESUME_MARKER_KEY)
}

export default function FaceVerify() {
  const [status, setStatus] = useState('')
  // #3486: 驳回原因来自 GET /users/me 的 id_verify_reject_reason（仅 rejected 非空）。
  const [rejectReason, setRejectReason] = useState('')
  // #3161: primary document invalidation fact from GET /users/me.
  const [identityInvalidatedAt, setIdentityInvalidatedAt] = useState('')
  // #3160: 证件照状态三态——'unknown'（取数失败/未返回）不得折叠为 'no'，
  // 否则取数失败会伪装成「没上传证件照」，把用户引去做与真实状态无关的操作。
  const [idPhotoState, setIdPhotoState] = useState('unknown')
  const [loading, setLoading] = useState(true)
  const [cameraErr, setCameraErr] = useState('')
  // Phase: idle → photo_done → recording → blink → uploading → fail(保留素材可重试)
  const [phase, setPhase] = useState('idle')
  const [countdown, setCountdown] = useState(0)
  const [blinkVisible, setBlinkVisible] = useState(false)
  const [uploadError, setUploadError] = useState('')
  // #2109: 自动核身（E证通）
  const [autoName, setAutoName] = useState('')
  const [autoIdCard, setAutoIdCard] = useState('')
  const [autoSubmitting, setAutoSubmitting] = useState(false)
  // #3065: 自动通道失败分流——'' 无失败 / blocked 平台限制 / failed 其他失败；
  // manualFallback=true 表示用户点了「改走人工通道」，渲染既有手动采集通道。
  const [eidFailKind, setEidFailKind] = useState('')
  const [manualFallback, setManualFallback] = useState(false)
  // #2272: 首帧同步用启动缓存；无缓存时先 loading，避免先渲染相机再切自动
  const cachedFace = getAppConfig()?.face_verify
  const [autoAvailable, setAutoAvailable] = useState(Boolean(env.isMiniProgram && cachedFace?.auto_enabled))
  const [capabilityLoaded, setCapabilityLoaded] = useState(Boolean(cachedFace))
  const [actionPrompt, setActionPrompt] = useState('')
  const photoPathRef = useRef('')
  const videoPathRef = useRef('')
  const lastBatchIdRef = useRef('')
  // #3491: 后端批次完整度（has_image/has_video）+ 查询失败态 + 离开恢复
  const [latestBatch, setLatestBatch] = useState(null)
  const [batchQueryFailed, setBatchQueryFailed] = useState(false)
  const [resumeMarker, setResumeMarker] = useState(() => readResumeMarker())
  // #3605: 面板可见性不再依赖本地 marker，点「仅提交照片」后需要会话内 dismissed
  // 以关闭当前面板（新不完整批次/重新进入时复位）。
  const [resumeDismissed, setResumeDismissed] = useState(false)
  const [captureOverride, setCaptureOverride] = useState(false)
  const [resuming, setResuming] = useState(false)
  const [resumeError, setResumeError] = useState('')
  // #3491: weapp video_saved=false 持久部分失败态（仅照片已提交，可重试视频/仅提交照片）。
  const [partial, setPartial] = useState(null)
  const [partialBusy, setPartialBusy] = useState(false)
  const [partialError, setPartialError] = useState('')
  // #3876: upload stores draft only; explicit submit creates review session.
  const [draftBatchId, setDraftBatchId] = useState('')
  const [submitBusy, setSubmitBusy] = useState(false)
  const [submitError, setSubmitError] = useState('')
  const unmountedRef = useRef(false)
  const cancelRequestedRef = useRef(false)
  const countdownRef = useRef(null)
  // 上传管理（#1821）：task 句柄 / 停滞看门狗 / 部件标识 / 处理标记
  const uploadTaskRef = useRef(null)
  const stallTimerRef = useRef(null)
  const lastProgressAtRef = useRef(0)
  const uploadPartRef = useRef('')
  const stallHandledRef = useRef(false)
  const navigate = useNavigate()
  const baseUrl = env.apiBaseUrl

  // #2272：核身能力由服务端下发（weapp 才启用自动通道；H5 永远手动）
  const loadFaceCapability = async () => {
    try {
      const resp = await apiFetch(`${baseUrl}/config`)
      const r = await resp.json()
      const fv = r?.data?.face_verify
      setAutoAvailable(Boolean(env.isMiniProgram && fv?.auto_enabled))
      setCapabilityLoaded(true)
    } catch {
      setAutoAvailable(false)
      setCapabilityLoaded(true)
    }
  }
  useEffect(() => { loadFaceCapability() }, [])

  // #1821: 桌面版微信（Mac/Windows）的 <camera> 仅支持拍照，录像不可用——
  // 之前在此环境下静默走了「录像失败→仅提交照片」，用户以为已上传视频。
  const isDesktopWeapp = (() => {
    if (!env.isMiniProgram) return false
    try {
      const platform = Taro.getSystemInfoSync().platform
      return platform === 'mac' || platform === 'windows'
    } catch {
      return false
    }
  })()

  const clearResumeMarker = () => {
    deleteResumeMarker()
    setResumeMarker(null)
  }

  // #3491: 批次素材完整度唯一来源（GET /user/face-capture/status 的 latest_batch）。
  // latest_batch 缺省 = 无批次（正常）；存在但字段缺失/类型错误/请求失败 = 显式失败，
  // 绝不猜测 true/false。
  const fetchBatchStatus = async () => {
    try {
      const resp = await apiFetch(`${baseUrl}/user/face-capture/status`)
      const r = await resp.json()
      if (unmountedRef.current) return false
      if (r.code !== 20000) {
        setBatchQueryFailed(true)
        return false
      }
      const lb = r.data?.latest_batch
      if (lb === undefined || lb === null) {
        setLatestBatch(null)
        setDraftBatchId('')
        setBatchQueryFailed(false)
        deleteResumeMarker()
        setResumeMarker(null)
        return true
      }
      if (typeof lb !== 'object' || Array.isArray(lb) ||
          typeof lb.has_image !== 'boolean' || typeof lb.has_video !== 'boolean') {
        setBatchQueryFailed(true)
        return false
      }
      const normalized = {
        id: lb.id || '',
        status: lb.status || '',
        reject_reason: lb.reject_reason || null,
        has_image: lb.has_image,
        has_video: lb.has_video,
      }
      const incomplete = normalized.status === 'pending' &&
        normalized.has_image === true && normalized.has_video === false
      if (incomplete && (!latestBatch || latestBatch.id !== normalized.id)) {
        setResumeDismissed(false)
      }
      setLatestBatch(normalized)
      // #3876: restore draft state on reload so the user can explicitly submit
      // the saved face draft without recapturing.
      if (normalized.status === 'draft' && normalized.has_image === true) {
        setDraftBatchId(normalized.id)
      } else {
        setDraftBatchId(prev => (prev && prev === normalized.id ? '' : prev))
      }
      setBatchQueryFailed(false)
      if (normalized.status !== 'pending' && normalized.status !== 'draft') {
        deleteResumeMarker()
        setResumeMarker(null)
      } else if (normalized.status === 'pending' && normalized.has_video === true) {
        deleteResumeMarker()
        setResumeMarker(null)
      }
      return true
    } catch {
      if (!unmountedRef.current) setBatchQueryFailed(true)
      return false
    }
  }

  const fetchStatus = async () => {
    try {
      const resp = await apiFetch(`${baseUrl}/users/me`)
      const r = await resp.json()
      if (unmountedRef.current) return
      if (r.code === 20000) {
        setStatus(r.data.id_verify_status || '')
        setRejectReason(r.data.id_verify_reject_reason || '')
        setIdentityInvalidatedAt(r.data.identity_invalidated_at || '')
        // #3160: 三态——取到数据才判定「有/无」，不得让失败态落进 'no'。
        setIdPhotoState((r.data.id_photo_front || r.data.id_photo_back || r.data.id_photo_other) ? 'yes' : 'no')
        // #2109: 预填自动核身姓名/证号（已有则带出，可修改）
        if (r.data.real_name) setAutoName(prev => prev || r.data.real_name)
        if (r.data.id_card_no) setAutoIdCard(prev => prev || r.data.id_card_no)
        await fetchBatchStatus()
      } else {
        setIdPhotoState('unknown')
        setRejectReason('')
        setIdentityInvalidatedAt('')
        setLatestBatch(null)
        setBatchQueryFailed(false)
      }
    } catch {
      if (unmountedRef.current) return
      // #3486: 取数失败 → 'unknown'（独立于 'no'），页面给「加载失败，请稍后重试」+ 重试入口。
      setIdPhotoState('unknown')
      setRejectReason('')
      setIdentityInvalidatedAt('')
      setLatestBatch(null)
      setBatchQueryFailed(false)
      dialog.toast('加载失败，请稍后重试')
    } finally {
      if (!unmountedRef.current) setLoading(false)
    }
  }

  // #3160: 状态加载失败的重试入口——重取 /users/me 后按真实状态恢复核心流程。
  const retryFetchStatus = () => {
    setLoading(true)
    fetchStatus()
  }

  // #3491: 返回/切回前台时重新查询（H5 bfcache + visibilitychange；weapp Taro.useDidShow）。
  useDidShow(() => { fetchStatus() })

  // Cleanup countdown / watchdog / active upload on unmount（保留 resume marker）。
  useEffect(() => {
    unmountedRef.current = false
    return () => {
      unmountedRef.current = true
      if (countdownRef.current) clearInterval(countdownRef.current)
      if (stallTimerRef.current) clearInterval(stallTimerRef.current)
      try {
        if (uploadTaskRef.current && typeof uploadTaskRef.current.abort === 'function') {
          uploadTaskRef.current.abort()
        }
      } catch {}
      uploadTaskRef.current = null
    }
  }, [])

  // #3879: H5 返回优先应用内回退（React Router history.state.idx > 0），不要
  // 无条件 push 新条目；直接打开（无应用内上级）时用 replace fallback 回编辑资料页。
  const canH5GoBack = () => typeof window !== 'undefined' &&
    Boolean(window.history && window.history.state &&
      typeof window.history.state.idx === 'number' && window.history.state.idx > 0)

  const goBack = () => {
    if (!env.isMiniProgram) {
      if (canH5GoBack()) {
        navigate(-1)
        return
      }
      navigate('/profile/edit', { replace: true })
      return
    }
    // #2238：本页常经 redirectTo（身份守卫/Payment replace）进入，栈内可能无上级页；
    // 直接 navigateBack 会触发微信框架错误（_WeixinJSCore.invokeHandler2 is not a function），
    // 且返回被守卫页会立即再次重定向（回弹）。无上级页时回「我的」（守卫豁免页）。
    const stack = (Taro.getCurrentPages && Taro.getCurrentPages()) || []
    if (stack.length > 1) {
      Taro.navigateBack()
      return
    }
    // reLaunch（而非 switchTab）：本页可能由 redirectTo 进入且栈内无上级页，
    // 直接切 tab 在部分微信客户端会触发框架层错误；reLaunch 重置栈更稳。
    Taro.reLaunch({ url: '/pages-weapp/profile/index' }).catch(() => {})
  }

  // #2239：「去上传身份证」直达「编辑资料 → 证件照」区块（不再只回退）
  const goUploadId = () => {
    if (!env.isMiniProgram) return navigate('/profile/edit?section=id-photo', { replace: true })
    Taro.navigateTo({ url: '/pages-weapp/profile/edit/index?section=id-photo' }).catch(() => {})
  }

  // #2202: 逃生通道 - 前往「我的」页登出
  const goToProfile = () => {
    if (env.isMiniProgram) {
      Taro.switchTab({ url: '/pages-weapp/profile/index' })
    } else {
      navigate('/profile', { replace: true })
    }
  }

  // #3006：weapp 静态状态统一出口——任何状态都能离开，无需先完成认证。
  // 复用既有 goBack / goToProfile 语义（栈内无上级页时回「我的」，见 #2238/#2202）。
  const renderExitControls = () => (
    <View style={{ marginTop: 16, display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
      <View
        data-testid="face-verify-exit-back"
        onClick={goBack}
        style={{ paddingLeft: 24, paddingRight: 24, height: 40, borderRadius: 20, backgroundColor: '#915F38', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
      >
        <Text style={{ fontSize: 14, color: '#fff' }}>返回</Text>
      </View>
      <View
        data-testid="face-verify-exit-profile"
        onClick={goToProfile}
        style={{ marginTop: 10 }}
      >
        <Text style={{ fontSize: 12, color: '#71717a' }}>
          暂不实名认证？前往退出登录
        </Text>
      </View>
    </View>
  )

  // Camera error handler
  const handleCameraError = (e) => {
    setCameraErr(e.detail?.errMsg || '摄像头授权失败，请在小程序设置中允许使用摄像头')
  }

  const [uploadProgress, setUploadProgress] = useState(null)

  // #1821: 上传管理三件套——
  // 1) 总超时：照片 90s / 视频 300s
  // 2) 停滞看门狗：黑屏/后台/断流时微信不再派发进度事件且定时器被挂起；
  //    90s 无任何进度 → abort 任务 + 弹窗，绝不留下无限"正在上传"
  // 3) 进度百分比：显示真实上传进度
  //
  // 语义约定（audit #1821 Bug1/2/3）：
  // - stallHandledRef 只表示「停滞看门狗已弹窗接管 UI」——由 handleUploadStall
  //   置 true，startUploadPart 重置；wrapUploadTimeout 硬超时不得置它，
  //   否则超时会被上层 catch 当"已停滞处理"吞掉 → 图片无限上传中 / 视频假成功
  const STALL_MS = 90000

  const clearStallWatchdog = () => {
    if (stallTimerRef.current) {
      clearInterval(stallTimerRef.current)
      stallTimerRef.current = null
    }
  }

  // abort 当前底层上传任务（Taro.uploadFile 的 UploadTask），
  // 硬超时与停滞看门狗共用（audit Bug1/2：超时也必须中止传输，防半包批次）。
  const abortActiveUpload = () => {
    try {
      if (uploadTaskRef.current && typeof uploadTaskRef.current.abort === 'function') {
        uploadTaskRef.current.abort()
      }
    } catch {}
    uploadTaskRef.current = null
  }

  const startUploadPart = (name) => {
    uploadPartRef.current = name
    lastProgressAtRef.current = Date.now()
    stallHandledRef.current = false
    setUploadProgress(null)
    clearStallWatchdog()
    stallTimerRef.current = setInterval(() => {
      if (Date.now() - lastProgressAtRef.current > STALL_MS) {
        handleUploadStall()
      }
    }, 5000)
  }

  const onUploadProgress = (p) => {
    lastProgressAtRef.current = Date.now()
    setUploadProgress(p)
  }

  const wrapUploadTimeout = (promise, ms) =>
    Promise.race([
      promise,
      new Promise((_, reject) =>
        setTimeout(() => {
          clearStallWatchdog()
          abortActiveUpload()
          reject(new Error('上传超时，请检查网络后重试'))
        }, ms)
      ),
    ])

  const uploadImagePart = async () => {
    startUploadPart('image')
    try {
      const imgResp = await wrapUploadTimeout(
        uploadFile(`${baseUrl}/user/face-capture`, photoPathRef.current, {
          name: 'image',
          onProgress: onUploadProgress,
          onStart: (task) => { uploadTaskRef.current = task },
        }),
        90000
      )
      clearStallWatchdog()
      uploadTaskRef.current = null
      if (!imgResp.ok) throw new Error('照片上传失败')
      const imgJson = JSON.parse(imgResp.data)
      const authErr = resolveUploadError(imgResp, imgJson)
      if (authErr) throw new Error(authErr)
      if (imgJson.code !== 20000) throw new Error(resolveErrorMessage(imgJson, '提交失败'))
      const batchId = imgJson.data?.batch_id || ''
      lastBatchIdRef.current = batchId
      return batchId
    } catch (err) {
      clearStallWatchdog()
      // audit #1821 Bug1：停滞（watchdog abort，stallHandledRef=true）时 UI 已由
      // handleUploadStall 接管（fail 态弹窗）→ 静默返回空 batchId 即可；
      // 其余错误（含硬超时）必须 throw → doUpload 外层 catch 进 fail 态，
      // 绝不静默卡在 Uploading（旧代码超时误置 stallHandledRef 导致无限"正在上传"）。
      if (stallHandledRef.current) return ''
      throw err
    }
  }

  const uploadVideoPart = async (batchId, filePath) => {
    const targetPath = filePath || videoPathRef.current
    startUploadPart('video')
    try {
      const vidResp = await wrapUploadTimeout(
        uploadFile(`${baseUrl}/user/face-capture`, targetPath, {
          name: 'video',
          formData: { batch_id: batchId },
          onProgress: onUploadProgress,
          onStart: (task) => { uploadTaskRef.current = task },
        }),
        300000
      )
      clearStallWatchdog()
      uploadTaskRef.current = null
      if (!vidResp.ok) throw new Error('视频上传失败')
      const vidJson = JSON.parse(vidResp.data)
      const authErr = resolveUploadError(vidResp, vidJson)
      if (authErr) throw new Error(authErr)
      if (vidJson.code !== 20000) throw new Error(resolveErrorMessage(vidJson, '视频上传失败'))
      // #2105/#3491：视频保存失败不再静默——仅照片已提交，由调用方进入持久部分失败态
      // （不得仅 toast 后 finishSubmit 成功；见 enterPartialFailure / partial panel）。
      if (vidJson.data?.video_saved === false) {
        return false
      }
      return true
    } catch (err) {
      clearStallWatchdog()
      // audit #1821 Bug2/3：任何失败（硬超时/停滞/服务端错误）一律 throw——
      // 由 doUpload 层统一分流（停滞时 handleUploadStall 已弹 askVideoFail，
      // doUpload 依据 stallHandledRef 不重复弹窗、不 finishSubmit）。
      // 旧代码停滞时静默 return 会令 doUpload 误以为成功 → finishSubmit 假成功。
      throw err
    }
  }

  // #2109: 微信自动核身（E证通）——按钮点击 → 取 EidToken → startEid 跳转
  // 官方 eID 数字身份小程序 → 回调拉结果 → 服务端落库 face_verified=true
  const handleAutoVerify = async () => {
    const name = autoName.trim()
    const idCard = autoIdCard.trim().toUpperCase()
    if (!name || !idCard) { dialog.toast('请填写真实姓名与身份证号'); return }
    if (!/^\d{17}[\dX]$/.test(idCard)) { dialog.toast('身份证号格式不正确（18 位，末位可为 X）'); return }
    setAutoSubmitting(true)
    try {
      const resp = await apiFetch(`${baseUrl}/user/face-verify/token`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ name, id_card_no: idCard }),
      })
      const r = await resp.json()
      if (r.code === 40012) {
        // 服务端未配置自动核身（FACE_VERIFY_PROVIDER/密钥）→ 隐藏自动区块，人工通道兜底
        setAutoAvailable(false)
        dialog.toast('自动核身暂未开通，请使用下方人工通道')
        return
      }
      if (r.code !== 20000) throw new Error(resolveErrorMessage(r, '发起核身失败'))
      const eidToken = r.data?.biz_token
      if (!eidToken) throw new Error('发起核身失败')
      startEid({
        data: { token: eidToken },
        verifyDoneCallback: async (res) => {
          if (!res || !res.verifyDone) { dialog.toast('核身未完成，可重新发起'); return }
          try {
            const rr = await apiFetch(`${baseUrl}/user/face-verify/result`, {
              method: 'POST',
              headers: { 'Content-Type': 'application/json' },
              body: JSON.stringify({ biz_token: res.token || eidToken }),
            })
            const rj = await rr.json()
            if (rj.code === 20000 && rj.data?.passed) {
              setStatus('verified')
              dialog.toast('核身通过，实名认证已完成')
            } else {
              dialog.toast('核验未通过，可重新发起或使用人工通道')
            }
          } catch {
            dialog.toast('结果查询失败，请稍后重试')
          }
        },
        cancelCallback: (fail) => {
          // #3065: 区分「用户主动取消」与「平台限制/其它失败」——不得把全部失败伪装成取消。
          const kind = classifyEidJumpFailure(fail)
          if (kind === EID_JUMP_CANCEL) { dialog.toast(t(EID_JUMP_TOAST.cancel)); return }
          // D5：原始 errMsg / appid 只留痕在 console，不进用户可见文案。
          console.log('[FaceVerify] EID 跳转失败', kind, fail)
          setEidFailKind(kind === EID_JUMP_BLOCKED ? EID_JUMP_BLOCKED : EID_JUMP_FAILED)
          dialog.toast(t(EID_JUMP_TOAST[kind] || EID_JUMP_TOAST.failed))
        },
      })
    } catch (e) {
      dialog.toast(e.message || '发起核身失败')
    } finally {
      setAutoSubmitting(false)
    }
  }

  const finishSubmit = (toastText) => {
    if (unmountedRef.current) return
    clearStallWatchdog()
    const batchId = lastBatchIdRef.current || partial?.batchId || ''
    // #3876: upload only saves a draft; explicit submit is required.
    setCaptureOverride(false)
    setManualFallback(false)
    setPhase('idle')
    setPartial(null)
    setPartialBusy(false)
    setPartialError('')
    setDraftBatchId(batchId)
    setSubmitError('')
    setUploadProgress(null)
    dialog.toast(toastText || '人脸素材已保存为草稿，请点击提交认证')
  }

  const submitIdentity = async () => {
    if (submitBusy) return
    setSubmitBusy(true)
    setSubmitError('')
    try {
      const resp = await apiFetch(`${baseUrl}/user/identity/submit`, { method: 'POST' })
      const result = await resp.json()
      if (result.code !== 20000) throw new Error(resolveErrorMessage(result, '提交认证失败'))
      deleteResumeMarker()
      setResumeMarker(null)
      setDraftBatchId('')
      setStatus('pending_review')
      setRejectReason('')
      setIdentityVerifyCache('pending_review')
      dialog.toast('提交成功，等待审核')
      setTimeout(() => {
        if (unmountedRef.current) return
        goBack()
      }, 800)
    } catch (err) {
      setSubmitError(err.message || '提交认证失败，请重试')
    } finally {
      if (!unmountedRef.current) setSubmitBusy(false)
    }
  }

  // #3491: weapp 视频保存失败（video_saved=false）→ 持久部分失败态（不静默成功）。
  const enterPartialFailure = (batchId) => {
    clearStallWatchdog()
    setUploadProgress(null)
    setPartialError('')
    setPartial({ batchId })
    setPhase('idle')
  }

  const handlePartialRetryVideo = async () => {
    if (!partial?.batchId || partialBusy) return
    const batchId = partial.batchId
    setPartialBusy(true)
    setPartialError('')
    cancelRequestedRef.current = false
    try {
      const saved = await uploadVideoPart(batchId)
      if (unmountedRef.current || cancelRequestedRef.current) return
      if (saved === false) throw new Error('视频保存失败，照片草稿已保存')
      setPartial(null)
      finishSubmit()
    } catch (err) {
      if (unmountedRef.current || cancelRequestedRef.current) return
      setPartialError(`视频上传失败：${err?.message || '请重试'}`)
    } finally {
      if (!unmountedRef.current) setPartialBusy(false)
    }
  }

  const handlePartialPhotoOnly = () => {
    setPartial(null)
    setPartialError('')
    clearResumeMarker()
    finishSubmit('人脸素材已保存为草稿，请点击提交认证')
  }

  // #1821: 视频上传失败/超时/停滞（慢网）→ 照片批次已建好，询问是否仅提交照片，
  // 不静默降级也不整体重来（重试只补视频，不重复传照片/不新建批次）。
  function askVideoFail(batchId, err) {
    if (unmountedRef.current) return
    setUploadProgress(null)
    dialog.showDialog({
      type: 'confirm',
      title: t('视频上传未完成'),
      message: `照片草稿已保存，但动态视频上传失败${err && err.message ? '：' + err.message : ''}。您可重试视频（网络较慢时可能需要几分钟），或仅使用当前照片草稿（之后需点击「提交认证」提交审核）。`,
      confirmText: t('重试视频'),
      cancelText: t('仅使用照片草稿'),
    }).then(async (retry) => {
      if (unmountedRef.current) return
      if (!retry) {
        clearResumeMarker()
        finishSubmit('人脸素材已保存为草稿，请点击提交认证（未含视频）')
        return
      }
      setPhase('Uploading')
      try {
        const saved = await uploadVideoPart(batchId)
        if (unmountedRef.current || cancelRequestedRef.current) return
        if (saved === false) {
          enterPartialFailure(batchId)
          return
        }
        finishSubmit()
      } catch (e2) {
        if (unmountedRef.current) return
        if (!stallHandledRef.current) askVideoFail(batchId, e2)
      }
    })
  }

  // 停滞看门狗触发：abort 后按当前部件分流。
  // audit #1821 Bug3：abort → task fail → uploadVideoPart/uploadImagePart
  // 的 catch 会 throw → doUpload catch 依据 stallHandledRef 不再重复弹窗，
  // 也不会 finishSubmit——UI 完全由本函数弹的模态/fail 态接管，杜绝
  // 「弹窗一闪而过 + 假成功跳页」竞态。
  function handleUploadStall() {
    if (unmountedRef.current) return
    clearStallWatchdog()
    abortActiveUpload()
    stallHandledRef.current = true
    setUploadProgress(null)
    if (uploadPartRef.current === 'video' && lastBatchIdRef.current) {
      askVideoFail(lastBatchIdRef.current, new Error('网络停滞（可能是锁屏/断流），请重试或仅使用照片草稿'))
    } else {
      setUploadError('上传停滞（网络中断或锁屏挂起），请重试')
      setPhase('fail')
    }
  }

  // Upload photo + optional video → POST /user/face-capture (weapp 分离上传)
  const doUpload = async () => {
    setUploadError('')
    setUploadProgress(null)
    cancelRequestedRef.current = false
    // #3491：上传启动前持久化 resume marker（保留本地临时视频路径供返回续传）。
    if (!readResumeMarker()) {
      setResumeMarker(saveResumeMarker(videoPathRef.current || ''))
    }
    try {
      const batchId = await uploadImagePart()
      if (!batchId) return // 停滞已处理（fail 态弹窗）
      if (videoPathRef.current && batchId) {
        try {
          const saved = await uploadVideoPart(batchId)
          if (unmountedRef.current || cancelRequestedRef.current) return
          if (saved === false) {
            enterPartialFailure(batchId)
            return
          }
          finishSubmit()
        } catch (err) {
          if (unmountedRef.current || cancelRequestedRef.current) return
          if (!stallHandledRef.current) askVideoFail(batchId, err)
        }
      } else {
        finishSubmit()
      }
    } catch (err) {
      if (unmountedRef.current || cancelRequestedRef.current) return
      // P5: 上传失败进入 fail 态并保留已录素材（photo/video temp paths），
      // 供「重试上传」直接复用——不丢失已录素材状态。
      setUploadProgress(null)
      clearStallWatchdog()
      setUploadError(err.message || '上传失败，请重试')
      setPhase('fail')
    }
  }

  // P5: fail 态「重试上传」——复用保留的 photo/video ref 重新上传（不重拍）。
  const handleRetryUpload = () => {
    if (!photoPathRef.current) {
      setUploadError('未找到已拍摄素材，请重新拍摄')
      return
    }
    setPhase('Uploading')
    doUpload()
  }

  // P5: fail 态「重新拍摄」——清空保留素材，回到 idle 可重新采集。
  const handleRetake = () => {
    photoPathRef.current = ''
    videoPathRef.current = ''
    clearResumeMarker()
    setUploadError('')
    setActionPrompt('')
    setPhase('idle')
  }

  // #3491: weapp 上传中「取消上传并返回」——中止本地任务、保留 marker、退回上一页。
  const cancelWeappUpload = () => {
    cancelRequestedRef.current = true
    clearStallWatchdog()
    abortActiveUpload()
    setUploadProgress(null)
    goBack()
  }

  // #3491: 恢复面板「继续上传视频」——向既有 pending 批次追加视频。
  const handleResumeUpload = async () => {
    if (!latestBatch || !resumeMarker?.videoPath || resuming) return
    setResuming(true)
    setResumeError('')
    cancelRequestedRef.current = false
    try {
      const saved = await uploadVideoPart(latestBatch.id, resumeMarker.videoPath)
      if (unmountedRef.current || cancelRequestedRef.current) return
      if (saved === false) throw new Error('视频保存失败，仅照片草稿已保存')
      clearResumeMarker()
      setLatestBatch(prev => (prev ? { ...prev, has_video: true, status: 'draft' } : prev))
      setDraftBatchId(latestBatch.id)
      setStatus('uploaded')
      dialog.toast('人脸素材已保存为草稿，请点击提交认证')
    } catch (err) {
      if (unmountedRef.current || cancelRequestedRef.current) return
      setResumeError(`视频上传失败：${err?.message || '请重试'}`)
    } finally {
      if (!unmountedRef.current) setResuming(false)
    }
  }

  const cancelResumeUpload = () => {
    cancelRequestedRef.current = true
    clearStallWatchdog()
    abortActiveUpload()
    setUploadProgress(null)
    setResuming(false)
    goBack()
  }

  const handleResumeRecapture = () => {
    clearResumeMarker()
    setResumeError('')
    setUploadError('')
    setActionPrompt('')
    photoPathRef.current = ''
    videoPathRef.current = ''
    setCaptureOverride(true)
    setManualFallback(true)
    setPhase('idle')
  }

  const handleResumePhotoOnly = () => {
    clearResumeMarker()
    setResumeError('')
    setResumeDismissed(true)
    if (latestBatch?.status === 'draft' && latestBatch?.id) setDraftBatchId(latestBatch.id)
    dialog.toast('人脸素材已保存为草稿，请点击提交认证')
  }

  const handleStopRecord = () => {
    if (countdownRef.current) {
      clearInterval(countdownRef.current)
      countdownRef.current = null
    }
    setBlinkVisible(false)
    setPhase('Uploading')
    const cam = getCameraContext()
    cam.stopRecord({
      success: (res) => {
        const vp = res?.tempVideoPath || ''
        videoPathRef.current = vp
        doUpload()
      },
      fail: () => {
        // #1821: 录像拿不到素材（桌面版微信等）——不再静默降级为仅照片上传。
        videoPathRef.current = ''
        setPhase('idle')
        dialog.showDialog({
          type: 'confirm',
          title: t('未获取到视频'),
          message: t('当前设备未能录制视频（电脑版微信通常不支持录像）。实名认证需要动态视频，请改用手机微信完成；如需继续请仅使用照片草稿（不推荐）。'),
          confirmText: t('仅使用照片草稿'),
          cancelText: t('知道了'),
        }).then((ok) => {
          if (ok) doUpload()
        })
      },
    })
  }

  // Shutter button: idle → take photo → photo_done; Recording/Blink → stop early
  const handleShutter = () => {
    if (phase === 'idle') {
      const cam = getCameraContext()
      cam.takePhoto({
        quality: 'high',
        success: (res) => {
          const photoPath = res?.tempImagePath
          if (!photoPath) return
          photoPathRef.current = photoPath
          setPhase('photo_done')
        },
      })
    } else if (phase === 'Recording' || phase === 'Blink') {
      handleStopRecord()
    }
  }

  // Start 5s recording with countdown + blink/action prompt in last 2s.
  // Extracted per plan 3.4 for readability and future testability.
  const startRecording = () => {
    const cam = getCameraContext()
    cam.startRecord({
      success: () => {
        setPhase('Recording')
        setCountdown(5)
        let remaining = 5
        countdownRef.current = setInterval(() => {
          remaining -= 1
          setCountdown(remaining)
          if (remaining <= 2) setBlinkVisible(true)
          if (remaining <= 0) {
            clearInterval(countdownRef.current)
            countdownRef.current = null
            handleStopRecord()
          }
        }, 1000)
      },
      fail: (err) => {
        // #1821: 开始录像失败要给反馈（桌面微信常不支持），不再静默卡住。
        dialog.alert(t('当前设备不支持视频录制，实名认证需要动态视频。请改用手机微信操作。'), { title: t('无法开始录像') })
        setPhase('photo_done')
      },
    })
  }

  // Continue from photo_done → recording: pick random action + start record
  const handleContinueRecord = () => {
    setActionPrompt(ACTION_PROMPTS[Math.floor(Math.random() * ACTION_PROMPTS.length)])
    startRecording()
  }

  // ---- Status-based message bar (shown in both weapp and H5) ----
  // #3314: 每条文案都是一个独立块。weapp `<text>` 与 H5 shim `<span>` 默认
  // display:inline，纵向 margin 与换行都不生效 → 标题与正文挤成一行。
  // 因此状态条内**每个** <Text> 都显式 `display: 'block'`，外层 View 统一带
  // `data-testid="face-verify-status-bar"` 作为渲染断言锚点（page-smoke R5）。
  const renderInvalidatedBanner = () => {
    if (loading || status === 'verified' || !identityInvalidatedAt) return null
    return (
      <View data-testid="face-verify-invalidated-banner" style={{ padding: 12, backgroundColor: '#fffbeb', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fde68a', marginBottom: 12 }}>
        <Text style={{ fontSize: 13, color: '#92400e', fontWeight: '600', display: 'block' }}>
          {t('证件信息已变更，请重新完成实名核身（审核通过后可继续下单）')}
        </Text>
      </View>
    )
  }

  const renderStatusBarContent = () => {
    if (loading) return null
    if (status === 'verified') {
      return (
        <View data-testid="face-verify-status-bar" style={{ padding: 12, backgroundColor: '#f0fdf4', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#bbf7d0', marginBottom: 12 }}>
          <Text style={{ fontSize: 13, color: '#16a34a', fontWeight: '600', display: 'block' }}>✅ 已实名认证</Text>
        </View>
      )
    }
    if (idPhotoState === 'unknown') {
      // #3160: 取数失败 ≠ 没上传证件照。必须显式说明「加载失败」并给重试入口，
      // 绝不渲染「请先上传身份证」（那会把用户引去做与真实状态无关的操作）。
      return (
        <View data-testid="face-verify-status-bar" style={{ padding: 12, backgroundColor: '#fefce8', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fde68a', marginBottom: 12 }}>
          <Text style={{ fontSize: 13, color: '#b45309', fontWeight: '600', display: 'block' }}>加载失败，请稍后重试</Text>
          <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>暂时无法获取实名与证件照状态，请检查网络后重试。</Text>
          <View
            data-testid="face-verify-retry"
            onClick={retryFetchStatus}
            style={{ marginTop: 12, display: 'block', paddingTop: 4, paddingBottom: 4 }}
          >
            <Text style={{ fontSize: 13, color: '#d97706', fontWeight: '600', textDecorationLine: 'underline', display: 'block' }}>重试 ›</Text>
          </View>
        </View>
      )
    }
    if (idPhotoState === 'no') {
      return (
        <View data-testid="face-verify-status-bar" style={{ padding: 12, backgroundColor: '#fefce8', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fde68a', marginBottom: 12 }}>
          <Text style={{ fontSize: 13, color: '#b45309', fontWeight: '600', display: 'block' }}>⚠️ 请先上传身份证正反面照片</Text>
          <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>人脸识别前需先上传身份证正反面照片。</Text>
          <View onClick={goUploadId} style={{ marginTop: 8 }}>
            <Text style={{ fontSize: 13, color: '#d97706', fontWeight: '600', textDecorationLine: 'underline', display: 'block' }}>去上传身份证 ›</Text>
          </View>
        </View>
      )
    }
    if (status === 'pending_review') {
      return (
        <View data-testid="face-verify-status-bar" style={{ padding: 12, backgroundColor: '#fefce8', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fde68a', marginBottom: 12 }}>
          <Text style={{ fontSize: 13, color: '#b45309', fontWeight: '600', display: 'block' }}>⏳ 认证处理中（实名认证待审核）</Text>
          <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>已提交人脸采样，平台员工审核中，审核通过后即完成实名认证（人工审核约需 1-2 个工作日；如页面提供微信自动核身，完成后即时生效）。</Text>
        </View>
      )
    }
    if (status === 'rejected') {
      return (
        <View data-testid="face-verify-status-bar" style={{ padding: 12, backgroundColor: '#fef2f2', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fecaca', marginBottom: 12 }}>
          <Text style={{ fontSize: 13, color: '#dc2626', fontWeight: '700', display: 'block' }}>⚠️ 审核未通过</Text>
          <Text style={{ fontSize: 12, color: '#b91c1c', marginTop: 4, display: 'block' }}>
            {rejectReason ? `驳回原因：${rejectReason}` : '请重新发起人脸识别。'}
          </Text>
          <Text style={{ fontSize: 12, color: '#b91c1c', marginTop: 4, display: 'block' }}>请重新采集人脸信息后再次提交</Text>
        </View>
      )
    }
    return null
  }

  const renderStatusBar = () => {
    if (loading) return null
    const content = renderStatusBarContent()
    const banner = renderInvalidatedBanner()
    if (!banner) return content
    return (
      <View>
        {banner}
        {content}
      </View>
    )
  }

  // #3491: 批次状态查询失败显式提示（不猜测完成/未完成，不显示恢复面板）。
  const renderBatchQueryFailure = () => {
    if (loading || !batchQueryFailed) return null
    return (
      <View data-testid="face-verify-batch-query-failed" style={{ padding: 12, backgroundColor: '#fef2f2', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fecaca', marginBottom: 12 }}>
        <Text style={{ fontSize: 13, color: '#b91c1c', fontWeight: '600', display: 'block' }}>上传状态查询失败，请重试</Text>
        <View
          data-testid="face-verify-batch-retry"
          onClick={() => { fetchBatchStatus() }}
          style={{ marginTop: 8, display: 'block' }}
        >
          <Text style={{ fontSize: 13, color: '#dc2626', fontWeight: '600', textDecorationLine: 'underline', display: 'block' }}>重试 ›</Text>
        </View>
      </View>
    )
  }

  // #3491: weapp video_saved=false 持久部分失败面板（与 H5 face-capture-partial 等价）。
  // 不自动成功/跳页；提供「重试视频」（append batch_id）与「仅提交照片」。
  const renderWeappPartialFailure = () => {
    if (!partial) return null
    return (
      <View data-testid="face-capture-partial" style={{ padding: 12, backgroundColor: '#fef3c7', borderRadius: 8, marginTop: 8 }}>
        <Text style={{ fontSize: 12, color: '#92400e', fontWeight: '600', display: 'block' }}>视频保存失败，照片草稿已保存，请继续重试视频或提交认证</Text>
        {partialError && (
          <Text style={{ fontSize: 12, color: '#b91c1c', marginTop: 6, display: 'block' }}>{partialError}</Text>
        )}
        {partialBusy && (
          <Text style={{ fontSize: 12, color: '#92400e', marginTop: 6, display: 'block' }}>
            正在上传视频…（可离开本页，返回后可继续查看）
          </Text>
        )}
        {!partialBusy && (
          <View style={{ display: 'flex', flexDirection: 'row', marginTop: 8 }}>
            <View
              data-testid="face-capture-retry-video"
              onClick={handlePartialRetryVideo}
              style={{ paddingLeft: 14, paddingRight: 14, height: 34, borderRadius: 17, backgroundColor: '#915F38', display: 'flex', alignItems: 'center', justifyContent: 'center', marginRight: 8 }}
            >
              <Text style={{ fontSize: 12, color: '#fff', fontWeight: '600' }}>重试视频</Text>
            </View>
            <View
              data-testid="face-capture-accept-photo"
              onClick={handlePartialPhotoOnly}
              style={{ paddingLeft: 14, paddingRight: 14, height: 34, borderRadius: 17, backgroundColor: 'rgba(255,255,255,0.25)', borderWidth: 1, borderStyle: 'solid', borderColor: '#d97706', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
            >
              <Text style={{ fontSize: 12, color: '#92400e', fontWeight: '600' }}>仅使用照片草稿</Text>
            </View>
          </View>
        )}
      </View>
    )
  }

  const renderDraftSubmitPanel = () => {
    if (!draftBatchId) return null
    return (
      <View data-testid="identity-submit-panel" style={{ padding: 12, backgroundColor: '#eff6ff', borderRadius: 8, marginTop: 8 }}>
        <Text style={{ fontSize: 12, color: '#1d4ed8', fontWeight: '600', display: 'block' }}>
          人脸素材已保存为草稿，请点击「提交认证」提交审核
        </Text>
        {latestBatch && latestBatch.status === 'draft' && latestBatch.has_image === true && latestBatch.has_video === false && (
          <Text data-testid="identity-submit-draft-hint" style={{ fontSize: 12, color: '#1d4ed8', marginTop: 4, display: 'block' }}>
            动态视频尚未上传，可直接提交认证，或重新采集后再提交认证。
          </Text>
        )}
        <View
          data-testid="identity-submit-btn"
          onClick={submitBusy ? undefined : submitIdentity}
          style={{ marginTop: 8, height: 36, borderRadius: 18, backgroundColor: '#2563eb', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
        >
          <Text style={{ fontSize: 13, color: '#fff', fontWeight: '600' }}>{submitBusy ? '处理中...' : '提交认证'}</Text>
        </View>
        {submitError && (
          <Text style={{ fontSize: 12, color: '#dc2626', marginTop: 6, display: 'block' }}>{submitError}</Text>
        )}
      </View>
    )
  }

  // #3605: 恢复面板条件（两端统一）——仅由后端完整度决定：pending_review +
  // latest_batch(status=pending, has_image=true, has_video=false) 且查询成功；
  // 不再要求本地 resume marker（marker 只决定是否提供「继续上传视频」）；
  // 查询失败/字段损坏或 has_video=true 时不展示。
  const showResumePanel = !loading && idPhotoState === 'yes' && status === 'pending_review' &&
    !batchQueryFailed && latestBatch && latestBatch.status === 'pending' &&
    latestBatch.has_image === true && latestBatch.has_video === false && !resumeDismissed

  const renderResumePanel = () => {
    if (!showResumePanel) return null
    const markerVideoPath = resumeMarker?.videoPath || ''
    const resumePct = uploadProgress && uploadProgress.total > 0
      ? Math.min(100, Math.round((uploadProgress.loaded / uploadProgress.total) * 100))
      : null
    return (
      <View data-testid="face-verify-resume-panel" style={{ padding: 12, backgroundColor: '#fffbeb', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fde68a', marginBottom: 12 }}>
        <Text style={{ fontSize: 13, color: '#92400e', fontWeight: '700', display: 'block' }}>实名认证上传未完成</Text>
        <Text style={{ fontSize: 12, color: '#92400e', marginTop: 4, display: 'block', lineHeight: '18px' }}>
          照片已提交；动态视频尚未上传完成。可继续上传视频，或重新采集，或使用当前照片草稿（随后点击「提交认证」）。
        </Text>
        {!markerVideoPath && (
          <Text style={{ fontSize: 12, color: '#92400e', marginTop: 4, display: 'block', lineHeight: '18px' }}>
            原视频临时文件已失效，请重新采集视频或仅使用照片草稿。
          </Text>
        )}
        {resumeError && (
          <Text style={{ fontSize: 12, color: '#b91c1c', marginTop: 6, display: 'block' }}>{resumeError}</Text>
        )}
        {resuming && (
          <View style={{ marginTop: 8 }}>
            <Text style={{ fontSize: 12, color: '#92400e', display: 'block' }}>
              {resumePct !== null
                ? `正在上传视频 ${resumePct}%（可离开本页，返回后可继续查看）`
                : '正在上传视频…（可离开本页，返回后可继续查看）'}
            </Text>
            <View data-testid="face-verify-resume-cancel" onClick={cancelResumeUpload} style={{ marginTop: 6, display: 'block', paddingTop: 4, paddingBottom: 4 }}>
              <Text style={{ fontSize: 12, color: '#d97706', fontWeight: '600', display: 'block' }}>取消上传并返回</Text>
            </View>
          </View>
        )}
        {!resuming && (
          <View style={{ marginTop: 8, display: 'flex', flexDirection: 'row', flexWrap: 'wrap' }}>
            {markerVideoPath && (
              <View data-testid="face-verify-resume-video" onClick={handleResumeUpload} style={{ paddingLeft: 14, paddingRight: 14, height: 36, borderRadius: 18, backgroundColor: '#915F38', display: 'flex', alignItems: 'center', justifyContent: 'center', marginRight: 8, marginBottom: 8 }}>
                <Text style={{ fontSize: 12, color: '#fff', fontWeight: '600' }}>继续上传视频</Text>
              </View>
            )}
            <View data-testid="face-verify-resume-recapture" onClick={handleResumeRecapture} style={{ paddingLeft: 14, paddingRight: 14, height: 36, borderRadius: 18, backgroundColor: 'rgba(255,255,255,0.25)', borderWidth: 1, borderStyle: 'solid', borderColor: '#d97706', display: 'flex', alignItems: 'center', justifyContent: 'center', marginRight: 8, marginBottom: 8 }}>
              <Text style={{ fontSize: 12, color: '#92400e', fontWeight: '600' }}>重新采集</Text>
            </View>
            <View data-testid="face-verify-resume-photo-only" onClick={handleResumePhotoOnly} style={{ paddingLeft: 14, paddingRight: 14, height: 36, borderRadius: 18, backgroundColor: 'rgba(255,255,255,0.25)', borderWidth: 1, borderStyle: 'solid', borderColor: '#d97706', display: 'flex', alignItems: 'center', justifyContent: 'center', marginBottom: 8 }}>
              <Text style={{ fontSize: 12, color: '#92400e', fontWeight: '600' }}>仅使用照片草稿</Text>
            </View>
          </View>
        )}
      </View>
    )
  }

  // ---- weapp: full-screen camera mode ----
  if (env.isMiniProgram) {
    // Status-only modes: don't show camera
    // #3160: unknown（取数失败）也走静态卡片——没有确定状态就不得渲染相机。
    // #3491: pending_review + captureOverride（恢复面板点「重新采集」）例外，允许重新进入相机。
    if (loading || status === 'verified' || idPhotoState !== 'yes' || draftBatchId || (status === 'pending_review' && !captureOverride)) {
      return (
        <View style={{ minHeight: '100vh', backgroundColor: '#f4f4f5' }}>
          <View style={{ margin: 16, backgroundColor: '#fff', borderRadius: 12, padding: 16 }}>
            <Text style={{ fontSize: 14, fontWeight: '700', color: '#111', marginBottom: 8, display: 'block' }}>实名认证</Text>
            {renderStatusBar()}
            {renderBatchQueryFailure()}
            {renderResumePanel()}
            {renderWeappPartialFailure()}
            {renderDraftSubmitPanel()}
            {renderExitControls()}
          </View>
        </View>
      )
    }

    // #2272：能力未加载前先 loading（不渲染相机/自动通道）
    if (!capabilityLoaded) {
      return (
        <View style={{ minHeight: '100vh', backgroundColor: '#f4f4f5', padding: 16, boxSizing: 'border-box' }}>
          <View style={{ backgroundColor: '#fff', borderRadius: 12, padding: 16 }}>
            <Text style={{ fontSize: 14, fontWeight: '700', color: '#111', marginBottom: 8, display: 'block' }}>实名认证</Text>
            {renderStatusBar()}
            <Text style={{ fontSize: 13, color: '#6b7280', marginTop: 12, display: 'block' }}>加载中…</Text>
            {renderExitControls()}
          </View>
        </View>
      )
    }

    // #2272：自动通道可用 → 默认仅渲染自动核身（不渲染相机/上传入口）
    // #3065：跳转真的失败后才出现「改走人工通道」入口（默认不双通道并列，见 D3）
    if (autoAvailable && !manualFallback) {
      return (
        <View style={{ minHeight: '100vh', backgroundColor: '#f4f4f5', padding: 16, boxSizing: 'border-box' }}>
          <View style={{ backgroundColor: '#fff', borderRadius: 12, padding: 16 }}>
            <Text style={{ fontSize: 14, fontWeight: '700', color: '#111', marginBottom: 8, display: 'block' }}>实名认证</Text>
            {renderStatusBar()}
            <View style={{ marginTop: 12, padding: 12, backgroundColor: '#f0fdf4', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#bbf7d0' }}>
              <Text style={{ fontSize: 13, fontWeight: '700', color: '#166534', display: 'block' }}>微信自动核身（腾讯云）</Text>
              <Text style={{ fontSize: 12, color: '#15803d', marginTop: 4, display: 'block' }}>
                填写真实姓名与身份证号，跳转微信官方核验，通过后自动完成实名认证。
              </Text>
              <Input
                style={{ height: 40, backgroundColor: '#fff', borderRadius: 8, paddingLeft: 12, paddingRight: 12, marginTop: 8, fontSize: 13, boxSizing: 'border-box' }}
                value={autoName}
                onInput={e => setAutoName(e.detail?.value ?? e.target?.value ?? '')}
                placeholder="真实姓名（与身份证一致）"
              />
              <Input
                style={{ height: 40, backgroundColor: '#fff', borderRadius: 8, paddingLeft: 12, paddingRight: 12, marginTop: 8, fontSize: 13, boxSizing: 'border-box' }}
                value={autoIdCard}
                onInput={e => setAutoIdCard(e.detail?.value ?? e.target?.value ?? '')}
                placeholder="身份证号（18 位）"
              />
              <Button
                onClick={handleAutoVerify}
                disabled={autoSubmitting || !autoName.trim() || !autoIdCard.trim()}
                style={{ width: '100%', margin: 0, marginTop: 10, height: 44, display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#16a34a', color: '#fff', borderRadius: 8, fontSize: 14, fontWeight: '700', boxSizing: 'border-box' }}
              >
                {autoSubmitting ? '处理中...' : '发起微信核身'}
              </Button>
              {/* #3065：自动通道失败（平台限制/其它 fail）→ 说明原因 + 人工通道兜底 */}
              {eidFailKind ? (
                <View data-testid="face-verify-eid-blocked" style={{ marginTop: 10, padding: 12, backgroundColor: '#fef2f2', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fecaca' }}>
                  <Text style={{ fontSize: 12, color: '#b91c1c', display: 'block', lineHeight: '18px' }}>
                    {eidFailKind === EID_JUMP_BLOCKED
                      ? t('微信提示该功能暂不可用，可改用人工通道完成实名认证')
                      : t('核身跳转失败，可重试或改用人工通道')}
                  </Text>
                  <Button
                    data-testid="face-verify-eid-manual-cta"
                    onClick={() => setManualFallback(true)}
                    style={{ width: '100%', margin: 0, marginTop: 8, height: 40, display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#915F38', color: '#fff', borderRadius: 8, fontSize: 13, fontWeight: '700', boxSizing: 'border-box' }}
                  >
                    {t('改走人工通道')}
                  </Button>
                </View>
              ) : null}
            </View>
            {renderExitControls()}
          </View>
        </View>
      )
    }

    // Camera mode: idle / photo_done / recording / blink / uploading
    // #1821: 采集窗压缩至约 1/4 屏 + resolution=low → 录制视频为低分辨率，
    // 上传更快、服务器占用更小（全屏预览不改变录制分辨率，真正压缩靠 low）。
    const shutterLabel = phase === 'Uploading' ? '处理中...'
      : phase === 'Recording' || phase === 'Blink' ? '停止'
      : '拍照'

    // #1821: 桌面微信录像不可用 → 直接引导用手机，不进相机流程。
    if (isDesktopWeapp) {
      return (
        <View style={{ minHeight: '100vh', backgroundColor: '#f4f4f5', display: 'flex', flexDirection: 'column', alignItems: 'center', paddingTop: 60, paddingLeft: 32, paddingRight: 32 }}>
          <Text style={{ fontSize: 18, fontWeight: '700', color: '#111', marginBottom: 12 }}>请使用手机微信</Text>
          <Text style={{ fontSize: 13, color: '#52525b', textAlign: 'center', lineHeight: '20px', marginBottom: 28 }}>
            实名认证需要录制动态视频（活体检测），电脑版微信不支持视频录制。请使用手机微信打开本小程序完成实名认证。
          </Text>
          {renderExitControls()}
        </View>
      )
    }

    return (
      <View data-testid="face-verify-manual-channel" style={{ position: 'relative', width: '100vw', minHeight: '100vh', backgroundColor: '#0b0b0f', display: 'flex', flexDirection: 'column', alignItems: 'center', paddingTop: 24, paddingBottom: 48, boxSizing: 'border-box' }}>
        {cameraErr ? (
          <View style={{ width: '100%', height: '100vh', display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center' }}>
            <Text style={{ fontSize: 15, color: '#fff', marginBottom: 16, textAlign: 'center', paddingHorizontal: 32 }}>⚠️ {cameraErr}</Text>
            <View onClick={goBack} style={{ paddingLeft: 24, paddingRight: 24, height: 44, backgroundColor: '#915F38', borderRadius: 22, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
              <Text style={{ fontSize: 14, color: '#fff' }}>返回</Text>
            </View>
          </View>
        ) : (
          <>
            {/* Status bar (top) */}
            <View style={{ width: '100%', paddingLeft: 16, paddingRight: 16, zIndex: 10 }}>
              {renderStatusBar()}
              {renderBatchQueryFailure()}
              {renderWeappPartialFailure()}
            </View>
            {/* #2202: 逃生入口 */}
            {/* #3065：手动采集态同样需要两条可见出口（R2 断言；#3006 只覆盖 7 个静态状态） */}
            <View style={{ width: '100%', paddingLeft: 16, paddingRight: 16, paddingTop: 8, zIndex: 10, display: 'flex', flexDirection: 'row', alignItems: 'center', justifyContent: 'center' }}>
              <View
                data-testid="face-verify-exit-back"
                onClick={goBack}
                style={{ marginRight: 16 }}
              >
                <Text style={{ fontSize: 12, color: 'rgba(255,255,255,0.6)', textAlign: 'center' }}>{t('返回')}</Text>
              </View>
              <View
                data-testid="face-verify-exit-profile"
                onClick={goToProfile}
              >
                <Text style={{ fontSize: 12, color: 'rgba(255,255,255,0.6)', textAlign: 'center' }}>{t('暂不实名认证？前往退出登录')}</Text>
              </View>
            </View>

            {/* Compact camera stage (~1/4 screen area) */}
            <View style={{ marginTop: 20, width: 232, height: 320, borderRadius: 20, overflow: 'hidden', position: 'relative', backgroundColor: '#000' }}>
              <Camera
                devicePosition="front"
                resolution="low"
                style={{ position: 'absolute', top: 0, left: 0, width: '100%', height: '100%' }}
                onError={handleCameraError}
              />
              {/* Blink prompt (inside stage, visible during last 2s) */}
              {blinkVisible && phase !== 'Uploading' && (
                <View style={{ position: 'absolute', top: 0, left: 0, right: 0, bottom: 0, display: 'flex', alignItems: 'center', justifyContent: 'center', zIndex: 10 }}>
                  <View style={{ backgroundColor: 'rgba(0,0,0,0.6)', borderRadius: 8, paddingLeft: 20, paddingRight: 20, paddingTop: 8, paddingBottom: 8 }}>
                    <Text style={{ fontSize: 18, color: '#fff', fontWeight: '700' }}>{actionPrompt || '请眨眨眼'}</Text>
                  </View>
                </View>
              )}
              {/* Countdown (inside stage bottom) */}
              {(phase === 'Recording' || phase === 'Blink') && countdown > 0 ? (
                <View style={{ position: 'absolute', bottom: 12, left: 0, right: 0, display: 'flex', justifyContent: 'center', zIndex: 10 }}>
                  <Text style={{ fontSize: 15, color: 'rgba(255,255,255,0.9)' }}>{countdown}s</Text>
                </View>
              ) : null}
              {/* 录像中红点指示 */}
              {(phase === 'Recording' || phase === 'Blink') && (
                <View style={{ position: 'absolute', top: 10, left: 12, display: 'flex', flexDirection: 'row', alignItems: 'center', zIndex: 10 }}>
                  <View style={{ width: 8, height: 8, borderRadius: 4, backgroundColor: '#dc2626', marginRight: 5 }} />
                  <Text style={{ fontSize: 11, color: '#fff' }}>录制中</Text>
                </View>
              )}
            </View>

            {/* Instruction / upload error text under the stage */}
            <View style={{ marginTop: 14, paddingLeft: 28, paddingRight: 28, width: '100%', display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
              {uploadError ? (
                <Text style={{ fontSize: 13, color: '#fca5a5', textAlign: 'center', lineHeight: '18px' }}>{uploadError}</Text>
              ) : phase === 'Uploading' ? (
                <>
                  <Text style={{ fontSize: 13, color: 'rgba(255,255,255,0.7)', textAlign: 'center', lineHeight: '18px' }}>
                    {uploadProgress && uploadProgress.total > 0
                      ? `正在上传 ${Math.min(100, Math.round((uploadProgress.loaded / uploadProgress.total) * 100))}%（可离开本页，返回后可继续或查看状态）`
                      : '正在上传…（可离开本页，返回后可继续或查看状态）'}
                  </Text>
                  <View
                    data-testid="face-verify-upload-cancel"
                    onClick={cancelWeappUpload}
                    style={{ marginTop: 8, paddingLeft: 16, paddingRight: 16, height: 34, borderRadius: 17, backgroundColor: 'rgba(255,255,255,0.2)', borderWidth: 1, borderStyle: 'solid', borderColor: 'rgba(255,255,255,0.5)', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
                  >
                    <Text style={{ fontSize: 12, color: '#fff', fontWeight: '600' }}>取消上传并返回</Text>
                  </View>
                </>
              ) : (
                <Text style={{ fontSize: 12, color: 'rgba(255,255,255,0.6)', textAlign: 'center', lineHeight: '18px' }}>
                  {phase === 'Recording' || phase === 'Blink'
                    ? '请正对屏幕，保持面部在框内，完成提示动作（≤5 秒）'
                    : phase === 'photo_done'
                      ? '照片已采集，即将录制动态视频'
                      : '请正对屏幕并保持光线充足，点击下方快门拍照；随后录制 ≤5 秒视频完成动作验证。视频为压缩采集，上传更快'}
                </Text>
              )}
            </View>

            {/* Photo confirmation transition panel (photo_done phase) */}
            {phase === 'photo_done' && (
              <View style={{ position: 'absolute', top: 0, left: 0, right: 0, bottom: 0, display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', backgroundColor: 'rgba(0,0,0,0.88)', zIndex: 20 }}>
                <Image
                  src={photoPathRef.current}
                  style={{ width: 180, height: 240, borderRadius: 12, marginBottom: 24 }}
                  mode="aspectFill"
                />
                <Text style={{ fontSize: 16, color: '#fff', fontWeight: '600', marginBottom: 8 }}>图像采集完成！</Text>
                <Text style={{ fontSize: 13, color: 'rgba(255,255,255,0.8)', marginBottom: 36, paddingHorizontal: 40, textAlign: 'center', lineHeight: '20px' }}>下面还需要采集一段视频，录制过程中会提示您完成一个动作，请配合。</Text>
                <View style={{ display: 'flex', flexDirection: 'row', alignItems: 'center' }}>
                  <View
                    onClick={handleRetake}
                    style={{
                      paddingLeft: 22, paddingRight: 22, height: 44,
                      borderRadius: 22, backgroundColor: 'rgba(255,255,255,0.25)',
                      border: '1px solid rgba(255,255,255,0.6)',
                      display: 'flex', alignItems: 'center', justifyContent: 'center',
                      marginRight: 16,
                    }}>
                    <Text style={{ fontSize: 14, color: '#fff', fontWeight: '600' }}>重新拍摄</Text>
                  </View>
                  <View
                    onClick={handleContinueRecord}
                    style={{
                      paddingLeft: 22, paddingRight: 22, height: 44,
                      borderRadius: 22, backgroundColor: '#915F38',
                      display: 'flex', alignItems: 'center', justifyContent: 'center',
                    }}>
                    <Text style={{ fontSize: 14, color: '#fff', fontWeight: '600' }}>继续录视频</Text>
                  </View>
                </View>
              </View>
            )}

            {/* Bottom controls: fail → 重试上传/重新拍摄; photo_done → hidden (panel above); else → shutter */}
            {phase !== 'photo_done' && (
              <View style={{ marginTop: 28, display: 'flex', justifyContent: 'center', alignItems: 'center', zIndex: 10 }}>
                {phase === 'fail' ? (
                  <View style={{ display: 'flex', flexDirection: 'row', alignItems: 'center' }}>
                    {/* 重新拍摄（左，次要） */}
                    <View
                      onClick={handleRetake}
                      style={{
                        paddingLeft: 22, paddingRight: 22, height: 44,
                        borderRadius: 22, backgroundColor: 'rgba(255,255,255,0.25)',
                        border: '1px solid rgba(255,255,255,0.6)',
                        display: 'flex', alignItems: 'center', justifyContent: 'center',
                        marginRight: 16,
                      }}>
                      <Text style={{ fontSize: 14, color: '#fff', fontWeight: '600' }}>重新拍摄</Text>
                    </View>
                    {/* 重试上传（右，主要） */}
                    <View
                      onClick={handleRetryUpload}
                      style={{
                        paddingLeft: 22, paddingRight: 22, height: 44,
                        borderRadius: 22, backgroundColor: '#915F38',
                        display: 'flex', alignItems: 'center', justifyContent: 'center',
                      }}>
                      <Text style={{ fontSize: 14, color: '#fff', fontWeight: '600' }}>重试上传</Text>
                    </View>
                  </View>
                ) : (
                  <View
                    onClick={phase === 'Uploading' ? undefined : handleShutter}
                    style={{
                      width: 64, height: 64, borderRadius: 32,
                      border: '3px solid #fff',
                      backgroundColor: phase === 'Recording' || phase === 'Blink' ? '#dc2626' : 'rgba(255,255,255,0.25)',
                      display: 'flex', alignItems: 'center', justifyContent: 'center',
                    }}>
                    <Text style={{ fontSize: 13, color: '#fff', fontWeight: '600' }}>{shutterLabel}</Text>
                  </View>
                )}
              </View>
            )}
          </>
        )}
      </View>
    )
  }

  // ---- H5: card-based with FaceCaptureUploader (kept from #1807, #1811 C requirement) ----
  return (
    <View style={{ minHeight: '100vh', backgroundColor: '#f4f4f5' }}>
      <H5PageHeader title="人脸识别" onBack={goBack} />

      <View style={{ margin: 16, backgroundColor: '#fff', borderRadius: 12, padding: 16 }}>
        <Text style={{ fontSize: 14, fontWeight: '700', color: '#111', marginBottom: 8, display: 'block' }}>实名认证</Text>
        {renderStatusBar()}
        {renderBatchQueryFailure()}
        {renderResumePanel()}
        {renderDraftSubmitPanel()}
        {/* #2202: 逃生入口 */}
        <View onClick={goToProfile} style={{ padding: 12, backgroundColor: '#f4f4f5', borderRadius: 8, marginBottom: 12, display: 'flex', alignItems: 'center' }}>
          <Text style={{ fontSize: 12, color: '#71717a' }}>暂不实名认证？前往退出登录</Text>
        </View>
        {!loading && status !== 'verified' && idPhotoState === 'yes' && (status !== 'pending_review' || captureOverride) && (
          <View>
            <View style={{ padding: 12, backgroundColor: '#f4f4f5', borderRadius: 8, marginBottom: 12 }}>
              <Text style={{ fontSize: 12, color: '#6b7280' }}>
                请完成以下人脸采样。提交后由平台员工依据身份证照核对填写实名信息（真实姓名、身份证号等），审核通过即完成实名认证。
              </Text>
            </View>
            <FaceCaptureUploader
              initialStatus={status}
              onSubmitSuccess={() => {
                deleteResumeMarker()
                setResumeMarker(null)
                setCaptureOverride(false)
                setStatus('pending_review')
                setRejectReason('')
                dialog.toast('提交成功，等待审核')
                setTimeout(() => {
                  if (unmountedRef.current) return
                  navigate('/profile/edit', { replace: true })
                }, 800)
              }}
            />
          </View>
        )}
      </View>
    </View>
  )
}
