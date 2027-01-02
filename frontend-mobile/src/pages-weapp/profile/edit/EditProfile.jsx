import { useState, useEffect, useRef } from 'react'
import Taro from '@tarojs/taro'
import { View, Text, Input, Button, Picker } from '@tarojs/components'
import { useNavigate } from 'react-router-dom'
import { apiFetch, getToken, resolveErrorMessage } from '../../../services/api'
import { env, dialog, getInputValue, navigation, useDidShow, wxLogin as wxLoginCode, storage, session } from '../../../platform'
import H5PageHeader from '../../../components/H5PageHeader'
import AddressManager from '../../../components/AddressManager'
import { formatBeijingDateTimeShort } from '../../../utils/format'
import { parseJWT } from '../../../platform/init'
import IdPhotoUploader from '../../../components/IdPhotoUploader'
import { getSnapshot, subscribe, reportUploadState, markPhotoSaved } from '../../../utils/idPhotoUploadStore'
import { t } from '../../../i18n'
import { SECOND_DOC_OPTIONS, SECOND_DOC_LABELS } from '../../../utils/secondDocType'




// #3007: 证件照槽位中文名（保存门禁提示用）。
const PHOTO_SIDE_LABELS = { front: '身份证正面', back: '身份证反面', other: '第二证件' }

export default function EditProfile() {
  const [name, setName] = useState('')
  const [nickname, setNickname] = useState('')
  const [phone, setPhone] = useState('')
  const [email, setEmail] = useState('')
  const [idPhotoFront, setIdPhotoFront] = useState('')
  const [idPhotoBack, setIdPhotoBack] = useState('')
  const [idPhotoOther, setIdPhotoOther] = useState('')
  const [secondDocType, setSecondDocType] = useState('') // #3562: 第二证件类型（必选）
  const [idPhotoOtherVerified, setIdPhotoOtherVerified] = useState(false) // #1924: 第二证件审核态
  const [idPhotoOtherStatus, setIdPhotoOtherStatus] = useState('') // #3518: 第二证件审核状态
  const [idPhotoOtherRejectReason, setIdPhotoOtherRejectReason] = useState('') // #3518: 第二证件驳回原因
  const [realName, setRealName] = useState('')
  const [idCardNo, setIdCardNo] = useState('')
  const [faceVerified, setFaceVerified] = useState(false)
  const [faceVerifiedAt, setFaceVerifiedAt] = useState('')
  const [idVerifyStatus, setIdVerifyStatus] = useState('') // #1792 T4: 五态聚合
  const [idVerifyRejectReason, setIdVerifyRejectReason] = useState('') // #3486: 驳回原因（仅 rejected 非空）
  const [identityScenario, setIdentityScenario] = useState(null) // #3876: 1..5
  const [identityScenarioSubstate, setIdentityScenarioSubstate] = useState('') // 2a/2b/2c
  const [identityScenarioCopy, setIdentityScenarioCopy] = useState('')
  // #3605: 后端人脸批次完整度（pending_review 下决定是否展示「查看实名认证进度」入口）。
  const [latestBatch, setLatestBatch] = useState(null)
  const [batchQueryFailed, setBatchQueryFailed] = useState(false)
  const [identityInvalidatedAt, setIdentityInvalidatedAt] = useState('') // #3161: 证件变更失效标记
  const [hasUnreturnedRental, setHasUnreturnedRental] = useState(false) // #3561: 有乐器未归还不能删证件照
  const [needsCredentials, setNeedsCredentials] = useState(false) // #3546: 员工 PC 登录凭据设置入口
  const [saving, setSaving] = useState(false)
  const [bindingWx, setBindingWx] = useState(false)
  // #3007/#3531: 证件照上传聚合态（上传中 / 失败未重试 / 已保存）提升为模块级 store，
  // 离页卸载后返回仍可恢复；保存门禁与「发起人脸识别」CTA 门禁均以此为准。
  const [photoState, setPhotoState] = useState(() => getSnapshot())
  const photoUploadFailures = photoState.failures
  const photoUploading = photoState.uploading
  const photoSaved = photoState.saved // #3486: 上传/删除成功即已自动持久化
  const hadUploadingRef = useRef(false)
  const idPhotoOtherRef = useRef(null)
  const baseUrl = env.apiBaseUrl
  const navigate = useNavigate()

  useEffect(() => subscribe(setPhotoState), [])

  // #1807/#3531: 进入独立「人脸识别模式」页（自拍照片 + 动态视频采样）。
  // H5 用 react-router 路径；weapp 用完整 /pages-weapp/... 路径（#1665 跨端导航规则）。
  // 上传中或存在失败未重试时阻断跳转，避免丢反馈/照片替换与核身批次竞态。
  const goFaceVerify = () => {
    if (Object.keys(photoUploading).length > 0) {
      dialog.toast(t('证件照正在上传，请稍候'))
      return
    }
    const failedSides = Object.keys(photoUploadFailures)
    if (failedSides.length > 0) {
      const names = failedSides.map((side) => PHOTO_SIDE_LABELS[side] || side).join('、')
      dialog.toast(t('证件照上传未成功（{names}），请重新上传后再发起人脸识别', { names }))
      return
    }
    if (!env.isMiniProgram) return navigate('/face-verify')
    Taro.navigateTo({ url: '/pages-weapp/face-verify/index' })
  }

  // #1811 P4 / #2239: ?section=id-photo 自动滚动到本页身份证照片上传区。
  // #3486: 不再绑定自指「去上传身份证」按钮（缺正反面时显示置灰占位）。
  const goIdPhotoSection = () => {
    if (env.isMiniProgram) {
      Taro.pageScrollTo({ selector: '#edit-id-photo-section', duration: 300, offsetTop: -10 })
    } else {
      const el = document.getElementById('edit-id-photo-section')
      if (el && el.scrollIntoView) el.scrollIntoView({ behavior: 'smooth', block: 'start' })
    }
  }

  const token = getToken()
  const claims = token ? parseJWT(token) : {}
  // 员工判定统一口径（#1639 / #1700）：对齐后端 GetBusinessRole——
  // role == 'USER'（含 oid/tid 非空的顾客）→ 顾客；仅非 USER 角色才视为员工
  const isStaff = !!claims.role && claims.role !== 'USER'

  // #3605: 批次素材完整度唯一来源（GET /user/face-capture/status 的 latest_batch），
  // 与 FaceVerify.fetchBatchStatus 同口径：latest_batch 缺省=无批次；非 20000 /
  // 字段缺失或非布尔 / 网络失败 = 显式查询失败，绝不猜测 true/false。
  const fetchFaceCaptureStatus = async () => {
    try {
      const resp = await apiFetch(`${baseUrl}/user/face-capture/status`)
      const result = await resp.json()
      if (result.code !== 20000) {
        setBatchQueryFailed(true)
        setLatestBatch(null)
        return
      }
      const lb = result.data?.latest_batch
      if (lb === undefined || lb === null) {
        setLatestBatch(null)
        setBatchQueryFailed(false)
        return
      }
      if (typeof lb !== 'object' || Array.isArray(lb) ||
          typeof lb.has_image !== 'boolean' || typeof lb.has_video !== 'boolean') {
        setBatchQueryFailed(true)
        setLatestBatch(null)
        return
      }
      setLatestBatch({
        id: lb.id || '',
        status: lb.status || '',
        has_image: lb.has_image,
        has_video: lb.has_video,
      })
      setBatchQueryFailed(false)
    } catch (e) {
      setBatchQueryFailed(true)
      setLatestBatch(null)
    }
  }

  // #2103：fetchUser 提升为组件级——挂载 + useDidShow（人脸核验返回后即时刷新
  // 「审核中」状态，无需退出重进；#2095 同款 tab/回前台刷新模式）
  const fetchUser = async () => {
      try {
        const resp = await apiFetch(`${baseUrl}/users/me`)
        const result = await resp.json()
        if (result.code === 20000) {
          setName(result.data.name || '')
          // WeChat nickname is only the default value; the user may edit it
          // freely (#1588). phone/email prefill from current profile.
          setNickname(result.data.nickname || result.data.wx_nickname || result.data.name || '')
          setPhone(result.data.phone || '')
          setEmail(result.data.email || '')
          setIdPhotoFront(result.data.id_photo_front || '')
          setIdPhotoBack(result.data.id_photo_back || '')
          setIdPhotoOther(result.data.id_photo_other || '')
          setSecondDocType(result.data.id_photo_other_type || '')
          setIdPhotoOtherVerified(result.data.id_photo_other_verified || false) // #1924
          setIdPhotoOtherStatus(result.data.id_photo_other_status || '') // #3518
          setIdPhotoOtherRejectReason(result.data.id_photo_other_reject_reason || '') // #3518
          setRealName(result.data.real_name || '')
          setIdCardNo(result.data.id_card_no || '')
          setFaceVerified(result.data.face_verified || false)
          setFaceVerifiedAt(result.data.face_verified_at || '')
          const nextStatus = result.data.id_verify_status || ''
          setIdVerifyStatus(nextStatus)
          setIdVerifyRejectReason(result.data.id_verify_reject_reason || '')
          setIdentityScenario(result.data.identity_scenario ?? null)
          setIdentityScenarioSubstate(result.data.identity_scenario_substate || '')
          setIdentityScenarioCopy(result.data.identity_scenario_copy || '')
          setIdentityInvalidatedAt(result.data.identity_invalidated_at || '')
          setHasUnreturnedRental(result.data.has_unreturned_rental === true) // #3561
          setNeedsCredentials(result.data.needs_credentials === true) // #3546
          if (nextStatus === 'pending_review' || nextStatus === 'uploaded') {
            await fetchFaceCaptureStatus()
          } else {
            setLatestBatch(null)
            setBatchQueryFailed(false)
          }
        }
      } catch (e) {
        // Silently ignore fetch errors on mount
      }
  }

  // #3486 fix: 上传/删除证件照后只刷新实名与证件照相关字段——不得覆盖用户
  // 尚未点「保存」的姓名/昵称/手机号/邮箱等表单输入。
  const refreshIdVerifyState = async (localOverride = {}) => {
    try {
      const resp = await apiFetch(`${baseUrl}/users/me`)
      const result = await resp.json()
      if (result.code === 20000) {
        setIdPhotoFront(localOverride.frontCleared ? '' : (result.data.id_photo_front || ''))
        setIdPhotoBack(localOverride.backCleared ? '' : (result.data.id_photo_back || ''))
        setIdPhotoOther(result.data.id_photo_other || '')
        setSecondDocType(result.data.id_photo_other_type || '')
        setIdPhotoOtherVerified(result.data.id_photo_other_verified || false)
        setIdPhotoOtherStatus(result.data.id_photo_other_status || '') // #3518
        setIdPhotoOtherRejectReason(result.data.id_photo_other_reject_reason || '') // #3518
        setFaceVerified(result.data.face_verified || false)
        setFaceVerifiedAt(result.data.face_verified_at || '')
        const nextStatus = result.data.id_verify_status || ''
        setIdVerifyStatus(nextStatus)
        setIdVerifyRejectReason(result.data.id_verify_reject_reason || '')
        setIdentityScenario(result.data.identity_scenario ?? null)
        setIdentityScenarioSubstate(result.data.identity_scenario_substate || '')
        setIdentityScenarioCopy(result.data.identity_scenario_copy || '')
        setIdentityInvalidatedAt(result.data.identity_invalidated_at || '')
        setHasUnreturnedRental(result.data.has_unreturned_rental === true) // #3561
        if (nextStatus === 'pending_review' || nextStatus === 'uploaded') {
          await fetchFaceCaptureStatus()
        } else {
          setLatestBatch(null)
          setBatchQueryFailed(false)
        }
      }
    } catch (e) {
      // Keep current state on refresh failure; upload feedback remains visible
    }
  }

  // #3486: 证件照上传/删除成功后服务端已持久化，立即重取 /users/me 刷新
  // 权威 id_verify_status + id_verify_reject_reason（不再依赖离开页面再回来）。
  // 删除成功（url === ''）后以本地清空为准，避免刷新响应还带旧 URL 时照片回弹。
  const handlePhotoChange = (side, url) => {
    if (side === 'front') setIdPhotoFront(url || '')
    else if (side === 'back') setIdPhotoBack(url || '')
    markPhotoSaved()
    const override = url ? {} : (side === 'front' ? { frontCleared: true } : { backCleared: true })
    refreshIdVerifyState(override)
  }

  // #3531: 上一次仍有上传、本次已全部结束且无失败 → 刷新服务端权威
  // id_verify_status / id_photo_*（覆盖离页期间完成的上传）。
  useEffect(() => {
    const hasUploading = Object.keys(photoUploading).length > 0
    const hasFailures = Object.keys(photoUploadFailures).length > 0
    const hadUploading = hadUploadingRef.current
    hadUploadingRef.current = hasUploading
    if (hadUploading && !hasUploading && !hasFailures) {
      refreshIdVerifyState()
    }
  }, [photoUploading, photoUploadFailures])

  const hasIdCardPair = Boolean(idPhotoFront && idPhotoBack)
  // #3825: 第一证件审核通过判定——优先服务端 id_verify_status；旧响应缺字段时回退
  // face_verified 且正反面齐全（与后端 deriveIdVerifyStatus == verified 同口径）。
  const firstDocApproved = idVerifyStatus
    ? idVerifyStatus === 'verified'
    : (faceVerified && hasIdCardPair)
  // #3823: 驳回态旧缩略图不展示，以状态为唯一权威并强制重挂清除旧预览。
  const otherRejected = idPhotoOtherStatus === 'rejected'
  // #3827 (2027-01-03): 审核拒绝保留列值但当前有效材料失效——驳回态主证件
  // 仍不展示旧缩略图，进入/离开驳回态时重挂 IdPhotoUploader。
  const primaryRejected = idVerifyStatus === 'rejected' && !faceVerified
  // #3561: state passed to IdPhotoUploader for blocked/confirm copy.
  const deleteContext = {
    faceVerified,
    idVerifyStatus,
    otherApproved: idPhotoOtherVerified || idPhotoOtherStatus === 'approved',
    idPhotoOtherStatus,
    hasUnreturnedRental,
  }
  // #2239：从「证件照管理」/人脸识别页带 ?section=id-photo 直达 → 自动滚动到证件照区块
  const sectionParam = (() => {
    try {
      if (env.isMiniProgram) return Taro.getCurrentInstance()?.router?.params?.section || ''
      return new URLSearchParams(window.location.search).get('section') || ''
    } catch { return '' }
  })()
  useEffect(() => {
    if (sectionParam !== 'id-photo') return undefined
    const timer = setTimeout(() => goIdPhotoSection(), 400)
    return () => clearTimeout(timer)
  }, [sectionParam])

  useEffect(() => {
    fetchUser()
  }, [])
  useDidShow(() => {
    fetchUser()
  })

  // #3007/#3531: 上传组件回传状态（uploading/done/failed）→ 写入模块级 store。
  // onChange 成功仍由各自 setter 处理；这里只维护保存/CTA 门禁所需的聚合态。
  const applyPhotoUploadState = (side, state, message) => {
    reportUploadState(
      side,
      state,
      state === 'failed' ? (message || t('证件照上传失败，请重试')) : message,
    )
  }

  const handleSave = async () => {
    // #3007: 已选图但上传未成功时不得提示「保存成功」（否则 DB 无证件照 = 静默失败）。
    const failedSides = Object.keys(photoUploadFailures)
    if (failedSides.length > 0) {
      const names = failedSides.map((s) => PHOTO_SIDE_LABELS[s] || s).join('、')
      dialog.toast(t('证件照上传未成功（{names}），请重新上传后再保存', { names }))
      return
    }
    if (Object.keys(photoUploading).length > 0) {
      dialog.toast(t('证件照正在上传，请稍候再保存'))
      return
    }
    // #3562: 已有第二证件照（或已选新照）必须选择类型后才能保存。
    const hasOtherPhoto = Boolean(idPhotoOther || idPhotoOtherRef.current?.hasFile())
    if (hasOtherPhoto && !secondDocType) {
      dialog.toast(t('请先选择第二证件类型'))
      return
    }
    setSaving(true)
    try {
      const resp = await apiFetch(`${baseUrl}/users/me`, {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          name, nickname, phone, email,
          // #1686: id photos were never submitted — backend supports them.
          ...(idPhotoFront ? { id_photo_front: idPhotoFront } : {}),
          ...(idPhotoBack ? { id_photo_back: idPhotoBack } : {}),
          ...(idPhotoOther ? { id_photo_other: idPhotoOther } : {}),
          // #3823: 用户主动选择的类型在无照片时也可持久化（删除后 Picker 保留）。
          ...(secondDocType ? { id_photo_other_type: secondDocType } : {}),
          // #1807: real_name/id_card_no 不再由顾客提交——实名信息由员工在
          // 审核流程根据身份证照核对填写（face_review approve）。
        }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        // H5 (Vite) has no Taro runtime — use platform dialog/navigation
        if (env.isMiniProgram) {
          dialog.toast('保存成功', { icon: 'success' })
          // eslint-disable-next-line no-undef
          setTimeout(() => Taro.navigateBack(), 800)
        } else {
          dialog.toast('保存成功')
          // eslint-disable-next-line no-undef
          setTimeout(() => window.history.back(), 800)
        }
      } else {
        dialog.toast(resolveErrorMessage(result, '保存失败'))
      }
    } catch {
      dialog.toast('网络错误')
    }
    setSaving(false)
  }

  // 员工绑定微信（#1639 计划 §五）：wx.login 拿 code → POST /users/me/wx-bind
  const handleBindWx = async () => {
    if (bindingWx) return
    setBindingWx(true)
    try {
      const code = await wxLoginCode()
      if (!code) { dialog.toast('获取微信登录凭证失败'); setBindingWx(false); return }
      const resp = await apiFetch(`${baseUrl}/users/me/wx-bind`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ code }),
      })
      const result = await resp.json()
      if (result.code === 20000 && result.data?.needs_merge) {
        // #2228 P3：一微信一账户——该微信已绑定其他账户，提示「将合并」（拒绝=放弃绑定）
        const ok = await dialog.confirm('发现您已使用此微信号注册有账户，将合并：当前账户的组织关系与密码将迁移至该微信账户，当前账户作废并需重新登录。是否继续？')
        if (!ok) {
          dialog.toast('已放弃绑定该微信号')
          setBindingWx(false)
          return
        }
        const mergeResp = await apiFetch(`${baseUrl}/users/me/wx-merge`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ to_user_id: result.data.existing_user_id, openid: result.data.openid }),
        })
        const mergeResult = await mergeResp.json()
        if (mergeResult.code === 20000) {
          dialog.toast('账户已合并，请重新登录')
          // 自动登出（当前账户已 obsolete）：清会话后回首页，重登（微信）后可见「切换身份」
          storage.removeItem('token')
          storage.removeItem('token_expiry')
          storage.removeItem('refresh_token')
          storage.removeItem('login_contexts')
          storage.removeItem('login_context')
          session.removeItem('wx_accounts_prefetched')
          setTimeout(() => Taro.reLaunch({ url: '/pages-weapp/home/index' }), 900)
        } else {
          dialog.toast(resolveErrorMessage(mergeResult, '账户合并失败'))
        }
        setBindingWx(false)
        return
      }
      if (result.code === 20000) {
        dialog.toast('微信绑定成功')
      } else {
        dialog.toast(resolveErrorMessage(result, '微信绑定失败'))
      }
    } catch {
      dialog.toast('网络错误')
    }
    setBindingWx(false)
  }

  // #3160: 身份证正反面是硬前置（后端 40902 `no_id_photo` 权威），必须**先于**其它判断拦截；
  // #3823: 第二证件类型与选图解耦——先选图可本地预览，类型在提交/自动上传前校验。
  const gateSecondDoc = () => {
    // #3827: 已认证用户审核完成后正反面已被清理，豁免正反面前置（与后端一致）。
    if (!faceVerified && (!idPhotoFront || !idPhotoBack)) return t('请先上传身份证正反面，再上传第二证件')
    return null
  }

  // #3531: 上传中/失败未重试的聚合展示与「发起人脸识别」CTA 弱化样式。
  const failedPhotoSides = Object.keys(photoUploadFailures)
  const hasPhotoUploading = Object.keys(photoUploading).length > 0
  const hasPhotoFailures = failedPhotoSides.length > 0
  const failedPhotoNames = failedPhotoSides
    .map((side) => PHOTO_SIDE_LABELS[side] || side)
    .join('、')
  const failedPhotoReasons = failedPhotoSides
    .map((side) => photoUploadFailures[side])
    .filter(Boolean)
    .join('；')
  const faceCtaBlocked = hasPhotoUploading || hasPhotoFailures
  // #3605: 仅「后端 pending 批次只有照片、尚无视频」时提供核身页恢复入口。
  const hasIncompleteFaceUpload = !batchQueryFailed && Boolean(latestBatch) &&
    latestBatch.status === 'pending' &&
    latestBatch.has_image === true && latestBatch.has_video === false
  // #3876: 已上传人脸草稿（未显式提交）→ 提供去提交认证入口。
  const hasDraftFaceUpload = !batchQueryFailed && Boolean(latestBatch) &&
    latestBatch.status === 'draft' && latestBatch.has_image === true
  const faceCtaStyle = {
    marginTop: 8,
    width: '100%',
    height: 36,
    backgroundColor: faceCtaBlocked ? '#fef3c7' : '#fde68a',
    opacity: faceCtaBlocked ? 0.5 : 1,
    borderRadius: 8,
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'center',
    boxSizing: 'border-box',
  }

  // #3876: derive five-scenario fallback for legacy responses lacking scenario fields.
  const fallbackScenario = (() => {
    if (faceVerified) {
      if (idPhotoOtherVerified || idPhotoOtherStatus === 'approved') return 5
      if (idPhotoOtherStatus === 'pending' || idPhotoOtherStatus === 'rejected' || idPhotoOther || idPhotoOtherStatus === 'unverified') return 4
      return 3
    }
    if (idVerifyStatus === 'rejected') return hasIdCardPair ? 2 : 1
    if (!hasIdCardPair) return 1
    if (idVerifyStatus === 'pending_review') return 2
    return 2
  })()
  const effectiveScenario = identityScenario || fallbackScenario
  const effectiveSubstate = identityScenarioSubstate || (effectiveScenario === 2
    ? (idVerifyStatus === 'pending_review' ? '2b' : idVerifyStatus === 'rejected' ? '2c' : '2a')
    : '')
  const scenarioTitle = effectiveScenario === 1
    ? '证件照不齐'
    : effectiveScenario === 2
      ? (effectiveSubstate === '2b' ? '认证处理中' : effectiveSubstate === '2c' ? '身份证审核未通过' : '身份证未认证')
      : effectiveScenario === 3
        ? '仅第二证件照未提交'
        : effectiveScenario === 4
          ? '仅第二证件照未认证'
          : '完成认证'
  const scenarioSecondCopy = idPhotoOtherStatus === 'pending'
    ? '第二证件照审核中，请等待审核通过'
    : idPhotoOtherStatus === 'rejected'
      ? '第二证件审核未通过，请重新提交'
      : '第二证件照已提交，等待审核'

  return (
    <View style={{ height: '100vh', backgroundColor: '#f4f4f5', display: 'flex', flexDirection: 'column' }}>
      <H5PageHeader title="编辑资料" onBack={() => navigation.safeBack('/profile')} />
      <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 12, padding: 16 }}>
        <View style={{ marginBottom: 20 }}>
          <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 6 }}>姓名</Text>
          <Input value={name} onInput={e => setName(getInputValue(e))}
            placeholder={name ? '' : '请输入真实姓名'}
            style={{ width: '100%', height: 44, border: '1px solid #d4d4d8', borderRadius: 8, paddingLeft: 12, paddingRight: 12, fontSize: 14, boxSizing: 'border-box' }} />
        </View>
        <View style={{ marginBottom: 20 }}>
          <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 6 }}>昵称</Text>
          <Input value={nickname} onInput={e => setNickname(getInputValue(e))}
            placeholder={nickname ? '' : '请输入昵称'}
            style={{ width: '100%', height: 44, border: '1px solid #d4d4d8', borderRadius: 8, paddingLeft: 12, paddingRight: 12, fontSize: 14, boxSizing: 'border-box' }} />
        </View>
        <View style={{ marginBottom: 20 }}>
          <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 6 }}>手机号</Text>
          <Input value={phone} onInput={e => setPhone(getInputValue(e))}
            placeholder={phone ? '' : '请输入手机号'}
            style={{ width: '100%', height: 44, border: '1px solid #d4d4d8', borderRadius: 8, paddingLeft: 12, paddingRight: 12, fontSize: 14, boxSizing: 'border-box' }} />
        </View>
        <View style={{ marginBottom: 20 }}>
          <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 6 }}>邮箱</Text>
          <Input value={email} onInput={e => setEmail(getInputValue(e))}
            placeholder={email ? '' : '请输入邮箱'}
            style={{ width: '100%', height: 44, border: '1px solid #d4d4d8', borderRadius: 8, paddingLeft: 12, paddingRight: 12, fontSize: 14, boxSizing: 'border-box' }} />
        </View>
        {identityInvalidatedAt && !faceVerified && (
          <View data-testid="edit-identity-invalidated-hint" style={{ marginBottom: 12, padding: 10, backgroundColor: '#fffbeb', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fde68a' }}>
            <Text style={{ fontSize: 12, color: '#92400e', fontWeight: '600', display: 'block' }}>{t('证件已变更，需重新完成实名核身')}</Text>
          </View>
        )}
        <View id="edit-id-photo-section" style={{ marginBottom: 20 }}>
          <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 10 }}>身份证照片</Text>
          {/* #1807: 正反面一行（各 ~48%） */}
          <View style={{ display: 'flex', flexDirection: 'row', justifyContent: 'space-between', marginBottom: 12 }}>
            <View style={{ width: '48%', display: 'flex', justifyContent: 'center' }}>
              <IdPhotoUploader side="front"
                key={primaryRejected ? 'primary-rejected' : 'primary-active'}
                initialUrl={primaryRejected ? '' : idPhotoFront}
                label={primaryRejected ? '重新上传身份证正面' : undefined}
                onChange={(u) => handlePhotoChange('front', u)}
                deleteContext={deleteContext}
                onUploadStateChange={(state, msg) => applyPhotoUploadState('front', state, msg)} />
            </View>
            <View style={{ width: '48%', display: 'flex', justifyContent: 'center' }}>
              <IdPhotoUploader side="back"
                key={primaryRejected ? 'primary-rejected' : 'primary-active'}
                initialUrl={primaryRejected ? '' : idPhotoBack}
                label={primaryRejected ? '重新上传身份证反面' : undefined}
                onChange={(u) => handlePhotoChange('back', u)}
                deleteContext={deleteContext}
                onUploadStateChange={(state, msg) => applyPhotoUploadState('back', state, msg)} />
            </View>
          </View>
          {photoSaved && (
            <Text data-testid="edit-id-photo-saved" style={{ fontSize: 12, color: '#16a34a', marginBottom: 8, display: 'block' }}>证件照已保存</Text>
          )}
          {hasPhotoUploading && (
            <Text data-testid="edit-id-photo-uploading" style={{ fontSize: 12, color: '#b45309', marginBottom: 8, display: 'block' }}>{t('证件照正在上传，请稍候')}</Text>
          )}
          {hasPhotoFailures && (
            <Text data-testid="edit-id-photo-upload-failed" style={{ fontSize: 12, color: '#dc2626', marginBottom: 8, display: 'block' }}>
              {failedPhotoReasons
                ? t('证件照上传未成功（{names}），请重新上传后再保存（{reason}）', { names: failedPhotoNames, reason: failedPhotoReasons })
                : t('证件照上传未成功（{names}），请重新上传后再保存', { names: failedPhotoNames })}
            </Text>
          )}
          {/* #3562: 第二证件必须选择类型（student/teacher/work/other），介绍信仍退役 */}
          <Text style={{ fontSize: 13, color: '#6b7280', marginBottom: 8 }}>第二证件照（可选）</Text>
          {!firstDocApproved && (
            <Text data-testid="second-doc-first-id-hint" style={{ fontSize: 12, color: '#b45309', marginBottom: 6, display: 'block' }}>
              请先提交身份证照并完成实名认证
            </Text>
          )}
          <Text style={{ fontSize: 12, color: '#6b7280', marginBottom: 4, display: 'block' }}>第二证件类型</Text>
          <View style={{ marginBottom: 10 }}>
            {env.isMiniProgram ? (
              <Picker data-testid="edit-second-doc-type-picker" mode="selector"
                range={SECOND_DOC_OPTIONS.map(o => o.label)}
                value={Math.max(0, SECOND_DOC_OPTIONS.findIndex(o => o.code === secondDocType))}
                onChange={e => {
                  const idx = Number(e?.detail?.value ?? e?.target?.value)
                  setSecondDocType(SECOND_DOC_OPTIONS[idx]?.code || '')
                }}>
                <View style={{ border: '1px solid #d4d4d8', borderRadius: 8, height: 40, display: 'flex', alignItems: 'center', paddingLeft: 12, paddingRight: 12, boxSizing: 'border-box', fontSize: 14, color: secondDocType ? '#000' : '#9ca3af' }}>
                  {SECOND_DOC_LABELS[secondDocType] || '请选择第二证件类型'}
                </View>
              </Picker>
            ) : (
              <select data-testid="edit-second-doc-type-picker"
                style={{ width: '100%', border: '1px solid #d4d4d8', borderRadius: 8, height: 40, paddingLeft: 12, paddingRight: 12, boxSizing: 'border-box', fontSize: 14, color: secondDocType ? '#000' : '#9ca3af', backgroundColor: '#fff' }}
                value={secondDocType}
                onChange={e => setSecondDocType(e.target.value)}>
                <option value="">请选择第二证件类型</option>
                {SECOND_DOC_OPTIONS.map(o => <option key={o.code} value={o.code}>{o.label}</option>)}
              </select>
            )}
          </View>
          {idPhotoOther && !secondDocType && (
            <Text data-testid="edit-second-doc-type-legacy-hint" style={{ fontSize: 12, color: '#a16207', marginBottom: 6, display: 'block' }}>
              历史数据未指定类型，请选择
            </Text>
          )}
          <View>
            <IdPhotoUploader ref={idPhotoOtherRef} side="other"
              key={otherRejected ? 'second-doc-rejected' : 'second-doc-active'}
              initialUrl={otherRejected ? '' : idPhotoOther}
              label={otherRejected ? '重新上传第二证件' : undefined}
              holdUpload={!secondDocType}
              extraFields={{ second_doc_type: secondDocType }}
              beforeUpload={gateSecondDoc}
              deleteContext={deleteContext}
              onUploadStateChange={(state, msg) => applyPhotoUploadState('other', state, msg)}
              onChange={(u) => { setIdPhotoOther(u || ''); setIdPhotoOtherVerified(false); markPhotoSaved(); refreshIdVerifyState() }} leftAligned />
          </View>
          {/* #3518/#3562: 第二证件审核状态/驳回重提入口（重提前须先选类型） */}
          {idPhotoOtherStatus === 'pending' && !firstDocApproved && (
            <View data-testid="second-doc-pending">
              <Text data-testid="second-doc-waiting-first-doc" style={{ fontSize: 12, color: '#b45309', marginTop: 6, display: 'block' }}>等待身份证照审核结果</Text>
            </View>
          )}
          {idPhotoOtherStatus === 'pending' && firstDocApproved && (
            <Text data-testid="second-doc-pending" style={{ fontSize: 12, color: '#b45309', marginTop: 6, display: 'block' }}>第二证件照审核中，请等待审核通过</Text>
          )}
          {idPhotoOtherStatus === 'approved' && (
            <Text data-testid="second-doc-approved" style={{ fontSize: 12, color: '#16a34a', marginTop: 6, display: 'block' }}>第二证件已认证</Text>
          )}
          {idPhotoOtherStatus === 'rejected' && (
            <View data-testid="second-doc-rejected" style={{ marginTop: 8, padding: 10, backgroundColor: '#fef2f2', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fecaca' }}>
              <Text style={{ fontSize: 13, color: '#dc2626', fontWeight: '700', display: 'block' }}>第二证件审核未通过</Text>
              {idPhotoOtherRejectReason ? (
                <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>{`驳回原因：${idPhotoOtherRejectReason}`}</Text>
              ) : null}
              <Text data-testid="second-doc-rejected-expired" style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>原证件照已失效，请重新上传</Text>
              <Text style={{ fontSize: 12, color: '#6b7280', marginTop: 4, display: 'block' }}>仅需重新提交第二证件照，无需重新进行人脸识别</Text>
              <View data-testid="second-doc-resubmit" onClick={() => idPhotoOtherRef.current?.chooseFile()}
                style={{ marginTop: 8, height: 36, backgroundColor: '#fee2e2', borderRadius: 8, display: 'flex', alignItems: 'center', justifyContent: 'center', boxSizing: 'border-box' }}>
                <Text style={{ fontSize: 13, color: '#b91c1c', fontWeight: '700' }}>重新提交第二证件照</Text>
              </View>
            </View>
          )}
          {/* #2039: 第二证件以身份证正反面为前提（后端强制；此处前置提示）；#3827 已认证用户豁免 */}
          {!faceVerified && (!idPhotoFront || !idPhotoBack) && (
            <Text style={{ fontSize: 12, color: '#a16207', marginTop: 6, display: 'block' }}>
              请先上传身份证正反面，再上传第二证件
            </Text>
          )}
        </View>
        {/* 实名认证区块 (#1787) */}
        <View style={{ marginBottom: 20 }}>
          <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 10 }}>实名认证</Text>
          <View data-testid="identity-scenario-panel" data-scenario={effectiveScenario} style={{ marginBottom: 10, padding: 10, backgroundColor: '#fafafa', borderRadius: 8 }}>
            <Text style={{ fontSize: 12, color: '#6b7280', display: 'block' }} data-testid="identity-scenario-title">{scenarioTitle}</Text>
            {effectiveScenario === 1 && (
              <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>请补全全部证件（第二证件照保留但视为未认证）</Text>
            )}
            {effectiveScenario === 2 && effectiveSubstate === '2a' && (
              <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>已上传证件照，请完成人脸采集并提交认证</Text>
            )}
            {effectiveScenario === 2 && effectiveSubstate === '2b' && (
              <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>认证处理中，请等待审核通过后再下单，不可重复提交</Text>
            )}
            {effectiveScenario === 2 && effectiveSubstate === '2c' && (
              <Text style={{ fontSize: 12, color: '#dc2626', marginTop: 4, display: 'block' }}>{idVerifyRejectReason ? `驳回原因：${idVerifyRejectReason}` : '身份证认证未通过，请重新提交'}</Text>
            )}
            {effectiveScenario === 3 && (
              <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>请补传第二证件照并选择类型；完整押金可租，零押金/差额押金禁止</Text>
            )}
            {effectiveScenario === 4 && (
              <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }} data-testid="identity-scenario-4-copy">{scenarioSecondCopy}；完整押金可租，零押金/差额押金禁止</Text>
            )}
            {effectiveScenario === 5 && (
              <Text style={{ fontSize: 12, color: '#16a34a', marginTop: 4, display: 'block' }}>身份证与第二证件均已认证通过</Text>
            )}
          </View>
          {faceVerified ? (
            <View style={{ padding: 12, backgroundColor: '#f0fdf4', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#bbf7d0' }}>
              {/* #3071: 四行逐行分列——每行 Text 显式 display:'block'（weapp <text> / H5 shim <span> 默认 inline，不块级化会并作一行；marginTop 对 inline 垂直无效） */}
              <Text style={{ fontSize: 13, color: '#16a34a', fontWeight: '600', display: 'block' }}>✅ 已认证</Text>
              {realName && <Text style={{ fontSize: 12, color: '#6b7280', marginTop: 4, display: 'block' }}>姓名：{realName}</Text>}
              {idCardNo && <Text style={{ fontSize: 12, color: '#6b7280', marginTop: 4, display: 'block' }}>身份证：{maskIdCard(idCardNo)}</Text>}
              {faceVerifiedAt && <Text style={{ fontSize: 12, color: '#9ca3af', marginTop: 4, display: 'block' }}>认证时间：{formatBeijingDateTimeShort(faceVerifiedAt)}</Text>}
            </View>
          ) : idVerifyStatus === 'rejected' ? (
            <View data-testid="edit-identity-rejected" style={{ padding: 12, backgroundColor: '#fef2f2', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fecaca' }}>
              <Text style={{ fontSize: 13, color: '#dc2626', fontWeight: '700', display: 'block' }}>⚠️ 审核未通过</Text>
              <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>
                {idVerifyRejectReason ? `驳回原因：${idVerifyRejectReason}` : '请重新发起人脸识别'}
              </Text>
              {(primaryRejected || !hasIdCardPair) && (
                <Text data-testid="edit-id-photo-resubmit-hint" style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>
                  请重新上传身份证正反面照片后再发起人脸识别
                </Text>
              )}
              <View data-testid="edit-face-verify-cta" onClick={goFaceVerify} style={faceCtaStyle}>
                <Text style={{ fontSize: 13, color: '#92400e', fontWeight: '700' }}>发起人脸识别 👉</Text>
              </View>
            </View>
          ) : !hasIdCardPair ? (
            <View data-testid="edit-identity-panel-disabled" style={{ padding: 12, backgroundColor: '#f4f4f5', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#e4e4e7' }}>
              <Text style={{ fontSize: 12, color: '#9ca3af', display: 'block' }}>上传身份证正反面后开启实名认证</Text>
            </View>
          ) : idVerifyStatus === 'pending_review' ? (
            <View style={{ padding: 12, backgroundColor: '#fefce8', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fde68a' }}>
              <Text style={{ fontSize: 13, color: '#b45309', fontWeight: '700', display: 'block' }}>⏳ 认证处理中（实名认证待审核）</Text>
              <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>已提交人脸采样，平台员工审核中，审核通过后即完成实名认证（人工审核约需 1-2 个工作日；如页面提供微信自动核身，完成后即时生效）。</Text>
              {hasIncompleteFaceUpload && (
                <Text data-testid="edit-face-verify-resume-hint" style={{ fontSize: 12, color: '#b45309', marginTop: 6, display: 'block' }}>照片已提交，动态视频尚未上传完成，可进入核身页继续上传视频或重新采集。</Text>
              )}
              {hasIncompleteFaceUpload && (
                <View data-testid="edit-face-verify-resume-cta" onClick={goFaceVerify} style={faceCtaStyle}>
                  <Text style={{ fontSize: 13, color: '#92400e', fontWeight: '700' }}>查看实名认证进度</Text>
                </View>
              )}
            </View>
          ) : (
            <View style={{ padding: 12, backgroundColor: '#fefce8', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fde68a' }}>
              <Text style={{ fontSize: 13, color: '#b45309', fontWeight: '700', display: 'block' }}>身份证照片已上传</Text>
              <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>待完成人脸识别</Text>
              {hasDraftFaceUpload && (
                <Text data-testid="edit-face-verify-draft-hint" style={{ fontSize: 12, color: '#1d4ed8', marginTop: 6, display: 'block' }}>人脸素材已保存为草稿，进入核身页点击「提交认证」提交审核。</Text>
              )}
              {hasDraftFaceUpload && (
                <View data-testid="edit-face-verify-draft-cta" onClick={goFaceVerify} style={faceCtaStyle}>
                  <Text style={{ fontSize: 13, color: '#92400e', fontWeight: '700' }}>去提交认证 👉</Text>
                </View>
              )}
              <View data-testid="edit-face-verify-cta" onClick={goFaceVerify} style={faceCtaStyle}>
                <Text style={{ fontSize: 13, color: '#92400e', fontWeight: '700' }}>发起人脸识别 👉</Text>
              </View>
            </View>
          )}
        </View>
        {isStaff && (
          <View style={{ marginBottom: 20 }}>
            <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 10 }}>微信账户</Text>
            <View onClick={handleBindWx}
              style={{ width: '100%', height: 44, border: '1px solid #d4d4d8', borderRadius: 8, display: 'flex', alignItems: 'center', justifyContent: 'center', boxSizing: 'border-box' }}>
              <Text style={{ fontSize: 14, color: '#915F38', fontWeight: '600' }}>{bindingWx ? '绑定中...' : '绑定微信账户'}</Text>
            </View>
          </View>
        )}
        {env.isMiniProgram && isStaff && needsCredentials && (
          <View style={{ marginBottom: 20 }}>
            <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 10 }}>登录账号</Text>
            <View data-testid="edit-credentials-entry"
              onClick={() => Taro.navigateTo({ url: '/pages-weapp/credentials/index' })}
              style={{ width: '100%', height: 44, border: '1px solid #d4d4d8', borderRadius: 8, display: 'flex', alignItems: 'center', justifyContent: 'center', boxSizing: 'border-box' }}>
              <Text style={{ fontSize: 14, color: '#915F38', fontWeight: '600' }}>设置登录账号</Text>
            </View>
          </View>
        )}
        <Button onClick={handleSave}
          style={{ width: '100%', height: 44, backgroundColor: '#915F38', color: '#fff', borderRadius: 22, fontSize: 16, fontWeight: '700', lineHeight: '44px', border: 'none', marginTop: 8, boxSizing: 'border-box' }}>
          {saving ? '保存中...' : '保存'}
        </Button>
      </View>

      {/* #2022: 收货地址管理（由会员中心迁入） */}
      <AddressManager user={{ name, phone }} />
    </View>
  )
}

// #1807: 身份证号掩码展示（如 110***********1234）。
function maskIdCard(no) {
  if (!no || no.length < 8) return no || ''
  return no.slice(0, 3) + '***********' + no.slice(-4)
}
