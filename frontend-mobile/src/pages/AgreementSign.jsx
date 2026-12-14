import { useState, useEffect } from 'react'
import Taro from '@tarojs/taro'
import { useNavigate, useSearchParams } from 'react-router-dom'
import { View, Text, Button } from '@tarojs/components'
import { apiFetch, getToken } from '../services/api'
import { env, uploadFile, dialog } from '../platform'
import { t } from '../i18n'

// #3428：担保协议签署页（承租人上传签字件，独立页面 —— #2217 多步流程禁页内切步骤）。
//
// 流程：下载/打印协议（模板与实例属 #3427）→ 担保人签字 → 拍照或从相册选图
// （PDF 走会话文件）→ 上传 → 等待员工审核。
//
// 跨端约束：全部使用 Taro 组件（View/Text/Button），**禁止原生 HTML 交互标签**
// （weapp 不可达）；H5 的文件选择在运行期用 DOM API 创建隐式 input（不上屏、不进 JSX）。
// 参数：#1674 —— 只读 query 的 order_id，禁止路径参数。

const MAX_SIGNED_BYTES = 10 * 1024 * 1024

const STATUS_TEXT = {
  not_uploaded: t('待上传'),
  pending_review: t('待审核'),
  approved: t('已通过'),
  rejected: t('已驳回'),
  not_required: t('无需签署'),
}

export default function AgreementSign() {
  const [searchParams] = useSearchParams()
  const navigate = useNavigate()
  const orderId = searchParams.get('order_id') || ''
  const baseUrl = env.apiBaseUrl
  const token = getToken()

  const [agreement, setAgreement] = useState(null)
  const [loading, setLoading] = useState(true)
  const [pickedFile, setPickedFile] = useState(null)
  const [uploading, setUploading] = useState(false)
  const [error, setError] = useState('')

  useEffect(() => {
    if (!orderId) {
      setLoading(false)
      setError(t('缺少订单信息'))
      return undefined
    }
    let cancelled = false
    const load = async () => {
      try {
        const resp = await apiFetch(`${baseUrl}/orders/${orderId}/agreement`)
        const result = await resp.json()
        if (!cancelled && result.code === 20000) {
          setAgreement(result.data)
          if (!result.data?.required) setError(t('该订单无需签署担保协议'))
        } else if (!cancelled) {
          setError(result.message || t('读取协议状态失败'))
        }
      } catch (e) {
        if (!cancelled) setError(t('读取协议状态失败，请稍后重试'))
      }
      if (!cancelled) setLoading(false)
    }
    load()
    return () => { cancelled = true }
  }, [orderId, baseUrl])

  const goBack = () => {
    if (env.isMiniProgram) {
      Taro.navigateBack()
      return
    }
    navigate(`/order?id=${orderId}`)
  }

  // H5 文件选择：运行期创建隐式 input（不在 JSX 里出现原生标签，weapp 分支不执行）。
  const pickFileH5 = () => new Promise((resolve) => {
    const input = document.createElement('input')
    input.type = 'file'
    input.accept = 'application/pdf,image/jpeg,image/png'
    input.onchange = () => resolve(input.files && input.files[0] ? input.files[0] : null)
    input.click()
  })

  const applyPickedFile = (file) => {
    if (!file) return false
    if (file.size > MAX_SIGNED_BYTES) {
      setError(t('扫描件超过 10MB 上限，请压缩后重试'))
      return false
    }
    setPickedFile({
      path: file.path || file.tempFilePath,
      name: file.name || t('签字件图片'),
      size: file.size,
    })
    return true
  }

  // weapp 取图入口：相册 + 拍照都必须可达（`chooseMessageFile` 只能选会话文件，
  // 不能拍照、不能进相册）；PDF 才走 `chooseMessageFile`。
  const chooseImageWeapp = async () => {
    try {
      const res = await Taro.chooseImage({
        count: 1,
        sizeType: ['compressed', 'original'],
        sourceType: ['album', 'camera'],
      })
      applyPickedFile(res?.tempFiles?.[0])
    } catch (e) {
      // 用户取消选择 → 不提示错误
    }
  }

  const choosePdfWeapp = async () => {
    try {
      const res = await Taro.chooseMessageFile({ count: 1, type: 'file', extension: ['pdf'] })
      applyPickedFile(res?.tempFiles?.[0])
    } catch (e) {
      // 用户取消选择 → 不提示错误
    }
  }

  const chooseFile = async () => {
    setError('')
    if (env.isMiniProgram) {
      await chooseImageWeapp()
      return
    }
    const file = await pickFileH5()
    if (!file) return
    if (file.size > MAX_SIGNED_BYTES) {
      setError(t('扫描件超过 10MB 上限，请压缩后重试'))
      return
    }
    setPickedFile(file)
  }

  const uploadSigned = async () => {
    if (!pickedFile) {
      setError(t('请先选择签字后的协议扫描件（PDF 或图片）'))
      return
    }
    setUploading(true)
    setError('')
    try {
      const target = env.isMiniProgram ? pickedFile.path : pickedFile
      const resp = await uploadFile(`${baseUrl}/orders/${orderId}/agreement/signed`, target, { name: 'file' })
      const payload = typeof resp.json === 'function'
        ? await resp.json()
        : (typeof resp.data === 'string' ? JSON.parse(resp.data || '{}') : (resp.data || {}))
      // 跨端响应差异：H5 fetch 用 `ok`，weapp Taro.uploadFile 用 `statusCode`。
      const okStatus = typeof resp.ok === 'boolean'
        ? resp.ok
        : (resp.statusCode === undefined || resp.statusCode < 400)
      if (okStatus && payload.code === 20000) {
        setAgreement((prev) => ({
          ...(prev || {}),
          status: 'pending_review',
          message: payload.data?.message || t('扫描件已提交，等待员工审核'),
          agreement: { ...(prev?.agreement || {}), status: 'pending_review', reject_reason: '' },
        }))
        setPickedFile(null)
        dialog.toast(t('扫描件已提交，等待审核'))
      } else {
        // 禁止静默吞错：后端 message 原样展示（类型/大小/权限均由后端判定）。
        setError(payload.message || t('上传失败，请稍后重试'))
      }
    } catch (e) {
      setError(t('上传失败，请稍后重试'))
    } finally {
      setUploading(false)
    }
  }

  const status = agreement?.status || 'not_uploaded'
  const rejectReason = agreement?.agreement?.reject_reason || ''

  return (
    <View className="min-h-screen" style={{ backgroundColor: '#FDFBF7' }}>
      {!env.isMiniProgram && (
        <View className="px-4 pt-4 pb-3 flex items-center" style={{ gap: 8, backgroundImage: 'linear-gradient(to bottom, #FDF4E7, #FFFFFF)' }}>
          <Text className="text-xl font-bold text-black" onClick={goBack}>❮</Text>
          <Text className="text-lg font-black text-black">{t('签署担保协议')}</Text>
        </View>
      )}

      <View className="bg-white mx-4 mt-3 rounded-2xl p-4" style={{ boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
        <View className="flex items-center justify-between mb-2">
          <Text className="text-base font-black text-black">{t('协议状态')}</Text>
          <Text data-testid="agreement-sign-status" className="text-xs font-black text-zinc-600">
            {STATUS_TEXT[status] || status}
          </Text>
        </View>
        <Text className="text-xs text-zinc-500" style={{ lineHeight: '18px' }}>
          {agreement?.message || t('请由担保人签字后上传扫描件（PDF 或图片，≤10MB）')}
        </Text>
        {status === 'rejected' && rejectReason && (
          <Text data-testid="agreement-sign-reject-reason" className="text-xs text-red-600" style={{ display: 'block', marginTop: 8, lineHeight: '18px' }}>
            {t('驳回原因：')}{rejectReason}
          </Text>
        )}

        <View style={{ display: 'flex', flexDirection: 'column', gap: 10, marginTop: 14 }}>
          <Button
            data-testid="agreement-sign-choose"
            onClick={chooseFile}
            style={{ width: '100%', margin: 0, height: 44, display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#FFFFFF', color: '#3f3f46', fontWeight: 900, borderRadius: 12, border: '1px solid #e4e4e7', fontSize: 14 }}
          >
            {pickedFile ? t('重新拍照或选图') : t('拍照或从相册选择')}
          </Button>
          {env.isMiniProgram && (
            <Button
              data-testid="agreement-sign-choose-pdf"
              onClick={choosePdfWeapp}
              style={{ width: '100%', margin: 0, height: 44, display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#FFFFFF', color: '#3f3f46', fontWeight: 900, borderRadius: 12, border: '1px solid #e4e4e7', fontSize: 14 }}
            >
              {t('选择 PDF 签字件')}
            </Button>
          )}
          {pickedFile && (
            <Text className="text-xs text-zinc-500" style={{ lineHeight: '18px' }}>
              {t('已选择：')}{pickedFile.name || t('签字件')}
            </Text>
          )}
          <Button
            data-testid="agreement-sign-upload"
            onClick={uploadSigned}
            disabled={uploading || !pickedFile}
            style={{ width: '100%', margin: 0, height: 48, display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: (uploading || !pickedFile) ? '#d4d4d8' : '#3f3f46', color: '#FFFFFF', fontWeight: 900, borderRadius: 12, border: 'none', fontSize: 15 }}
          >
            {uploading ? t('处理中...') : t('提交签字件')}
          </Button>
          {!pickedFile && !loading && (
            <Text className="text-xs text-zinc-400" style={{ lineHeight: '18px' }}>{t('请先选择签字件再提交')}</Text>
          )}
        </View>

        {error && (
          <Text data-testid="agreement-sign-error" className="text-xs text-red-600" style={{ display: 'block', marginTop: 8, lineHeight: '18px' }}>
            {error}
          </Text>
        )}
        {token ? null : (
          <Text className="text-xs text-zinc-400" style={{ display: 'block', marginTop: 8, lineHeight: '18px' }}>
            {t('请先登录后再上传签字件')}
          </Text>
        )}
      </View>
    </View>
  )
}
