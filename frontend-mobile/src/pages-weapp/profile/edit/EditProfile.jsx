import { useState, useEffect } from 'react'
import Taro, { useDidShow } from '@tarojs/taro'
import { View, Text, Input, Button, Picker } from '@tarojs/components'
import { useNavigate } from 'react-router-dom'
import { apiFetch, getToken, resolveErrorMessage } from '../../../services/api'
import { env, dialog, getInputValue, wxLogin as wxLoginCode, storage, session } from '../../../platform'
import AddressManager from '../../../components/AddressManager'
import { formatBeijingDateTimeShort } from '../../../utils/format'
import { parseJWT } from '../../../platform/init'
import IdPhotoUploader from '../../../components/IdPhotoUploader'
import IntroLetterUploader from '../../../components/IntroLetterUploader'
import { t } from '../../../i18n'



const ID_TYPE_OPTIONS = ['学生证', '教职工证', '教师证', '工作证', '其他']

// #3007: 证件照槽位中文名（保存门禁提示用）。
const PHOTO_SIDE_LABELS = { front: '身份证正面', back: '身份证反面', other: '第二证件' }

// #1924: 审核员指定的类型码 → 展示名（兼容存量中文值）。
const SECOND_DOC_LABELS = { student: t('学生证'), teacher: t('教职工证'), work: t('工作证'), other: t('其他') }
// #2057 裁定3: 第二证件类型由用户自报（student 必需介绍信）。
const SECOND_DOC_OPTIONS = [
  { code: 'student', label: '学生证' },
  { code: 'teacher', label: '教职工证' },
  { code: 'work', label: '工作证' },
  { code: 'other', label: '其他' },
]

export default function EditProfile() {
  const [name, setName] = useState('')
  const [nickname, setNickname] = useState('')
  const [phone, setPhone] = useState('')
  const [email, setEmail] = useState('')
  const [idPhotoFront, setIdPhotoFront] = useState('')
  const [idPhotoBack, setIdPhotoBack] = useState('')
  const [idPhotoOther, setIdPhotoOther] = useState('')
  const [idPhotoOtherType, setIdPhotoOtherType] = useState('') // #1924: 审核员指定（只读展示）
  const [idPhotoOtherVerified, setIdPhotoOtherVerified] = useState(false) // #1924: 第二证件审核态
  const [secondDocType, setSecondDocType] = useState('') // #2057: 第二证件类型（自报）
  const [introLetterKey, setIntroLetterKey] = useState('') // #2057: 介绍信存储键
  const [realName, setRealName] = useState('')
  const [idCardNo, setIdCardNo] = useState('')
  const [faceVerified, setFaceVerified] = useState(false)
  const [faceVerifiedAt, setFaceVerifiedAt] = useState('')
  const [idVerifyStatus, setIdVerifyStatus] = useState('') // #1792 T4: 五态聚合
  const [saving, setSaving] = useState(false)
  const [bindingWx, setBindingWx] = useState(false)
  // #3007: 证件照上传态（失败 / 上传中）——保存门禁据此阻断「保存成功」假象。
  const [photoUploadFailures, setPhotoUploadFailures] = useState({})
  const [photoUploading, setPhotoUploading] = useState({})
  const baseUrl = env.apiBaseUrl
  const navigate = useNavigate()

  // #1807: 进入独立「人脸识别模式」页（自拍照片 + 动态视频采样）。
  // H5 用 react-router 路径；weapp 用完整 /pages-weapp/... 路径（#1665 跨端导航规则）。
  const goFaceVerify = () => {
    if (!env.isMiniProgram) return navigate('/face-verify')
    Taro.navigateTo({ url: '/pages-weapp/face-verify/index' })
  }

  // #1811 P4: none 态「去上传身份证」→ 滚动到本页身份证照片上传区（不跳转）。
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
          setIdPhotoOtherType(result.data.id_photo_other_type || '') // #1924: 审核员指定（只读）
          setIdPhotoOtherVerified(result.data.id_photo_other_verified || false) // #1924
          setSecondDocType(result.data.id_photo_other_type || '') // #2057: 预填已存类型
          setIntroLetterKey(result.data.intro_letter_url || '') // #2057: 预填介绍信
          setRealName(result.data.real_name || '')
          setIdCardNo(result.data.id_card_no || '')
          setFaceVerified(result.data.face_verified || false)
          setFaceVerifiedAt(result.data.face_verified_at || '')
          setIdVerifyStatus(result.data.id_verify_status || '')
        }
      } catch (e) {
        // Silently ignore fetch errors on mount
      }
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

  // #3007: 上传组件回传状态（uploading/done/failed）→ 记录每个槽位的失败/上传中。
  // onChange 成功仍由各自 setter 处理；这里只维护保存门禁所需的聚合态。
  const applyPhotoUploadState = (side, state, message) => {
    const withoutSide = (obj) => {
      if (!Object.prototype.hasOwnProperty.call(obj, side)) return obj
      const next = { ...obj }
      delete next[side]
      return next
    }
    setPhotoUploading(prev => (state === 'uploading' ? { ...prev, [side]: true } : withoutSide(prev)))
    setPhotoUploadFailures(prev => (
      state === 'failed'
        ? { ...prev, [side]: message || t('证件照上传失败，请重试') }
        : withoutSide(prev)
    ))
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
          // #2435: 用户自报类型（审核员可在 second_doc 审核时修正）。
          ...(idPhotoOther && secondDocType ? { id_photo_other_type: secondDocType } : {}),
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

  // #2057 裁定3: 第二证件上传前置——须先选类型；student 必传介绍信。
  // #3160: 身份证正反面是硬前置（后端 40902 `no_id_photo` 权威），必须**先于**类型分支拦截，
  // 且不依赖 secondDocType（#3162 退役类型/介绍信分支后本判据仍成立）。命中即不发请求。
  const gateSecondDoc = () => {
    if (!idPhotoFront || !idPhotoBack) return t('请先上传身份证正反面，再上传第二证件')
    if (!secondDocType) return '请先选择第二证件类型'
    if (secondDocType === 'student' && !introLetterKey) return '学生证作为第二证件需先上传介绍信'
    return null
  }

  return (
    <View style={{ height: '100vh', backgroundColor: '#f4f4f5', display: 'flex', flexDirection: 'column' }}>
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
        <View id="edit-id-photo-section" style={{ marginBottom: 20 }}>
          <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 10 }}>身份证照片</Text>
          {/* #1807: 正反面一行（各 ~48%） */}
          <View style={{ display: 'flex', flexDirection: 'row', justifyContent: 'space-between', marginBottom: 12 }}>
            <View style={{ width: '48%', display: 'flex', justifyContent: 'center' }}>
              <IdPhotoUploader side="front" initialUrl={idPhotoFront} onChange={setIdPhotoFront}
                onUploadStateChange={(state, msg) => applyPhotoUploadState('front', state, msg)} />
            </View>
            <View style={{ width: '48%', display: 'flex', justifyContent: 'center' }}>
              <IdPhotoUploader side="back" initialUrl={idPhotoBack} onChange={setIdPhotoBack}
                onUploadStateChange={(state, msg) => applyPhotoUploadState('back', state, msg)} />
            </View>
          </View>
          {/* #2057 裁定3: 第二证件可选；类型由用户自报（平台审核时可修正）；student 必传介绍信 */}
          <Text style={{ fontSize: 13, color: '#6b7280', marginBottom: 8 }}>第二证件照（可选，请选择证件类型）</Text>
          <View style={{ marginBottom: 10 }}>
            <Picker mode="selector" range={SECOND_DOC_OPTIONS.map(o => o.label)}
              disabled={idPhotoOtherVerified}
              value={Math.max(0, SECOND_DOC_OPTIONS.findIndex(o => o.code === secondDocType))}
              onChange={e => setSecondDocType(SECOND_DOC_OPTIONS[e.detail.value]?.code || '')}>
              <View style={{ border: '1px solid #d4d4d8', borderRadius: 8, height: 40, display: 'flex', alignItems: 'center', paddingLeft: 12, paddingRight: 12, boxSizing: 'border-box', fontSize: 14, color: secondDocType ? '#000' : '#9ca3af' }}>
                {SECOND_DOC_LABELS[secondDocType] || '请选择证件类型'}
              </View>
            </Picker>
          </View>
          {secondDocType === 'student' && (
            <View style={{ marginBottom: 10 }}>
              <Text style={{ fontSize: 13, color: '#6b7280', marginBottom: 6, display: 'block' }}>
                介绍信（学生证必传）
              </Text>
              <IntroLetterUploader initialKey={introLetterKey}
                onChange={(k) => setIntroLetterKey(k)} leftAligned />
            </View>
          )}
          {idPhotoOther ? (
            <View style={{ marginBottom: 8 }}>
              {/* #2435：类型未定时提示用户选择，不出现无解释空白 */}
              <Text style={{ fontSize: 12, display: 'block', color: idPhotoOtherVerified ? '#16a34a' : '#a16207' }}>
                第二证件类型：{idPhotoOtherVerified
                  ? (SECOND_DOC_LABELS[idPhotoOtherType] || idPhotoOtherType || '已指定类型')
                  : (secondDocType ? (SECOND_DOC_LABELS[secondDocType] || secondDocType) : '请选择第二证件类型')}
              </Text>
              <Text style={{ fontSize: 12, display: 'block', color: '#a1a1aa', marginTop: 2 }}>
                {idPhotoOtherVerified ? '✅ 已认证（类型由平台核定，不可自行修改）' : '可自行选择后保存；审核员可在审核时修正'}
              </Text>
            </View>
          ) : null}
          <View>
            <IdPhotoUploader side="other" initialUrl={idPhotoOther}
              extraFields={{ second_doc_type: secondDocType, intro_letter_url: introLetterKey }}
              beforeUpload={gateSecondDoc}
              onUploadStateChange={(state, msg) => applyPhotoUploadState('other', state, msg)}
              onChange={(u) => { setIdPhotoOther(u); if (u) setIdPhotoOtherVerified(false) }} leftAligned />
          </View>
          {/* #2039: 第二证件以身份证正反面为前提（后端强制；此处前置提示） */}
          {(!idPhotoFront || !idPhotoBack) && (
            <Text style={{ fontSize: 12, color: '#a16207', marginTop: 6, display: 'block' }}>
              请先上传身份证正反面，再上传第二证件
            </Text>
          )}
        </View>
        {/* 实名认证区块 (#1787) */}
        <View style={{ marginBottom: 20 }}>
          <Text style={{ fontSize: 14, color: '#6b7280', marginBottom: 10 }}>实名认证</Text>
          {faceVerified ? (
            <View style={{ padding: 12, backgroundColor: '#f0fdf4', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#bbf7d0' }}>
              {/* #3071: 四行逐行分列——每行 Text 显式 display:'block'（weapp <text> / H5 shim <span> 默认 inline，不块级化会并作一行；marginTop 对 inline 垂直无效） */}
              <Text style={{ fontSize: 13, color: '#16a34a', fontWeight: '600', display: 'block' }}>✅ 已认证</Text>
              {realName && <Text style={{ fontSize: 12, color: '#6b7280', marginTop: 4, display: 'block' }}>姓名：{realName}</Text>}
              {idCardNo && <Text style={{ fontSize: 12, color: '#6b7280', marginTop: 4, display: 'block' }}>身份证：{maskIdCard(idCardNo)}</Text>}
              {faceVerifiedAt && <Text style={{ fontSize: 12, color: '#9ca3af', marginTop: 4, display: 'block' }}>认证时间：{formatBeijingDateTimeShort(faceVerifiedAt)}</Text>}
            </View>
          ) : idVerifyStatus === 'pending_review' ? (
            <View style={{ padding: 12, backgroundColor: '#fefce8', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fde68a' }}>
              <Text style={{ fontSize: 13, color: '#dc2626', fontWeight: '700', display: 'block' }}>⚠️ 实名认证审核中</Text>
              <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>已提交人脸采样，平台员工审核通过后即完成实名认证（人工审核约需 1-2 个工作日；如页面提供微信自动核身，完成后即时生效）。</Text>
            </View>
          ) : (
            <View>
              {/* #1811: 按 id_verify_status 细分文案 + 分行（weapp Text 不渲染 \n） */}
              <View style={{ padding: 12, backgroundColor: '#fefce8', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fde68a' }}>
                {idVerifyStatus === 'none' ? (
                  <>
                    <Text style={{ fontSize: 13, color: '#dc2626', fontWeight: '700', display: 'block' }}>⚠️ 尚未完成实名认证</Text>
                    <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>请先上传身份证照片</Text>
                    <View onClick={goIdPhotoSection} style={{ marginTop: 8, width: '100%', height: 36, backgroundColor: '#fde68a', borderRadius: 8, display: 'flex', alignItems: 'center', justifyContent: 'center', boxSizing: 'border-box' }}>
                      <Text style={{ fontSize: 13, color: '#92400e', fontWeight: '700' }}>去上传身份证 👉</Text>
                    </View>
                  </>
                ) : idVerifyStatus === 'rejected' ? (
                  <>
                    <Text style={{ fontSize: 13, color: '#dc2626', fontWeight: '700', display: 'block' }}>⚠️ 审核未通过</Text>
                    <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>请重新发起人脸识别</Text>
                    <View onClick={goFaceVerify} style={{ marginTop: 8, width: '100%', height: 36, backgroundColor: '#fde68a', borderRadius: 8, display: 'flex', alignItems: 'center', justifyContent: 'center', boxSizing: 'border-box' }}>
                      <Text style={{ fontSize: 13, color: '#92400e', fontWeight: '700' }}>发起人脸识别 👉</Text>
                    </View>
                  </>
                ) : (
                  <>
                    <Text style={{ fontSize: 13, color: '#dc2626', fontWeight: '700', display: 'block' }}>⚠️ 已上传身份证照片</Text>
                    <Text style={{ fontSize: 12, color: '#b45309', marginTop: 4, display: 'block' }}>请完成人脸识别</Text>
                    <View onClick={goFaceVerify} style={{ marginTop: 8, width: '100%', height: 36, backgroundColor: '#fde68a', borderRadius: 8, display: 'flex', alignItems: 'center', justifyContent: 'center', boxSizing: 'border-box' }}>
                      <Text style={{ fontSize: 13, color: '#92400e', fontWeight: '700' }}>发起人脸识别 👉</Text>
                    </View>
                  </>
                )}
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
