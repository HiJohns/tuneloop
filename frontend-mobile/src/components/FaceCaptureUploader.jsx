// FaceCaptureUploader — 实名核身人脸采样组件（H5 + weapp 共用，#1792 T4/#1807）
// 自拍照片（必选）+ 动态视频（可选，活体佐证）→ POST /user/face-capture
// UI 与 IdPhotoUploader 一致：虚线小窗口 → 点击采样 → 返回显示缩略图。
// Props:
//   initialStatus: id_verify_status（none/uploaded/pending_review/verified/rejected）
//   onSubmitSuccess(): 提交成功回调（刷新状态）
import { useState, useRef, useEffect } from 'react'
import Taro from '@tarojs/taro'
import { View, Text, Image } from '@tarojs/components'
import { dialog, uploadFile, env } from '../platform'
import { resolveErrorMessage } from '../services/api'
import { storage, session } from '../platform'
import { t } from '../i18n'

// #3491: 上传恢复标记（H5 无本地可复用的 File/临时路径 → videoPath 为空）。
const RESUME_MARKER_KEY = 'face_capture_upload_resume_v1'
const writeUploadMarker = () => {
  storage.setJSON(RESUME_MARKER_KEY, { videoPath: '', startedAt: Date.now() })
}
const clearUploadMarker = () => {
  storage.removeItem(RESUME_MARKER_KEY)
}

const FaceCaptureUploader = ({ initialStatus = '', onSubmitSuccess }) => {
  const [imagePath, setImagePath] = useState('')
  const [imagePreview, setImagePreview] = useState('')
  const [videoPath, setVideoPath] = useState('')
  const [videoPreview, setVideoPreview] = useState('')
  const [submitting, setSubmitting] = useState(false)
  const [error, setError] = useState('')
  const [draftBatchId, setDraftBatchId] = useState('')
  const [submitBusy, setSubmitBusy] = useState(false)
  const [submitError, setSubmitError] = useState('')
  // #3491: video_saved=false 的部分成功必须持久显式（不 toast 后直接成功）。
  const [partial, setPartial] = useState(null)
  const imageInputRef = useRef(null)
  const videoInputRef = useRef(null)
  const mountedRef = useRef(true)
  const submittingRef = useRef(false)
  const abortRef = useRef(null)
  const cancelledRef = useRef(false)

  useEffect(() => {
    mountedRef.current = true
    return () => {
      mountedRef.current = false
      if (submittingRef.current) {
        try {
          if (abortRef.current && typeof abortRef.current.abort === 'function') {
            abortRef.current.abort()
          }
        } catch {}
      }
    }
  }, [])

  const setBusy = (busy) => {
    submittingRef.current = busy
    if (mountedRef.current) setSubmitting(busy)
  }

  const getToken = () => storage.getItem('token') || session.getItem('token')

  // #3007: 选图失败必须显式（中文原因 + 可重试），不得空 catch 吞掉。
  const notifyChooseFailure = (kind) => (err) => {
    const raw = err && (err.errMsg || err.message) ? String(err.errMsg || err.message) : ''
    if (/cancel/i.test(raw)) {
      dialog.toast(t('已取消选择{kind}', { kind }))
      return
    }
    if (/auth|deny|denied|permission/i.test(raw)) {
      dialog.toast(t('未获得相册/相机权限，请在微信设置中允许后重试'))
      return
    }
    dialog.toast(t('选择{kind}失败，请重试', { kind }))
  }

  const pickImage = () => {
    if (submitting) return
    if (env.isMiniProgram) {
      Taro.chooseMedia({ count: 1, mediaType: ['image'], sourceType: ['album', 'camera'] })
        .then(res => {
          const f = res.tempFiles?.[0]
          if (f) { setImagePath(f.tempFilePath); setImagePreview(f.tempFilePath) }
        })
        .catch(notifyChooseFailure('自拍照片'))
    } else {
      imageInputRef.current?.click()
    }
  }

  const pickVideo = () => {
    if (submitting) return
    if (env.isMiniProgram) {
      Taro.chooseMedia({ count: 1, mediaType: ['video'], sourceType: ['album', 'camera'] })
        .then(res => {
          const f = res.tempFiles?.[0]
          if (f) {
            setVideoPath(f.tempFilePath)
            // 视频用 thumbTempFilePath 缩略图（chooseMedia 返回首帧）
            setVideoPreview(f.thumbTempFilePath || f.tempFilePath)
          }
        })
        .catch(notifyChooseFailure('动态视频'))
    } else {
      videoInputRef.current?.click()
    }
  }

  const handleH5Image = (e) => {
    const file = e.target.files?.[0]
    if (file) { setImagePath(file); setImagePreview(URL.createObjectURL(file)) }
    e.target.value = ''
  }

  const handleH5Video = (e) => {
    const file = e.target.files?.[0]
    if (file) { setVideoPath(file); setVideoPreview(URL.createObjectURL(file)) }
    e.target.value = ''
  }

  // #3491: 取消上传 → abort 当前请求 + 显式反馈 + 保留 marker（可返回后恢复）。
  const cancelUpload = () => {
    cancelledRef.current = true
    try {
      if (abortRef.current && typeof abortRef.current.abort === 'function') {
        abortRef.current.abort()
      }
    } catch {}
    abortRef.current = null
    setBusy(false)
    setError('已取消上传，可重试')
  }

  const submit = async () => {
    if (!imagePath) {
      setError('请先选择自拍照片')
      return
    }
    cancelledRef.current = false
    setBusy(true)
    setError('')
    setPartial(null)
    writeUploadMarker()
    const base = env.apiBaseUrl || '/api'
    const headers = { Authorization: 'Bearer ' + getToken() }
    setSubmitError('')
    try {
      let draftId = ''
      if (env.isMiniProgram) {
        // #1792 修复: weapp 分离上传（Taro.uploadFile 一次仅一个文件）——
        // 先传 image（创建批次拿 batch_id），再传 video（带 batch_id 追加）。
        const resp = await uploadFile(`${base}/user/face-capture`, imagePath, {
          name: 'image',
          onStart: (task) => { abortRef.current = task },
        })
        if (!mountedRef.current || cancelledRef.current) return
        if (!resp.ok) throw new Error('upload failed')
        const json = JSON.parse(resp.data)
        if (json.code !== 20000) throw new Error(resolveErrorMessage(json, '提交失败'))
        const batchId = json.data?.batch_id
        draftId = batchId || ''
        abortRef.current = null
        // 可选视频：追加到同一批次（不再静默丢弃）。
        if (videoPath && batchId) {
          const videoResp = await uploadFile(`${base}/user/face-capture`, videoPath, {
            name: 'video',
            formData: { batch_id: batchId },
            onStart: (task) => { abortRef.current = task },
          })
          if (!mountedRef.current || cancelledRef.current) return
          if (!videoResp.ok) throw new Error('video upload failed')
          const videoJson = JSON.parse(videoResp.data)
          if (videoJson.code !== 20000) throw new Error(resolveErrorMessage(videoJson, '视频上传失败'))
          abortRef.current = null
          // #2105/#3491：视频保存失败不再静默成功（仅照片已提交 → 持久提示 + 重试）。
          if (videoJson.data?.video_saved === false) {
            setDraftBatchId(videoJson.data?.batch_id || batchId)
            setPartial({ batchId: videoJson.data?.batch_id || batchId })
            return
          }
        }
      } else {
        // H5：FormData 一次带 image + 可选 video；AbortController 支持取消。
        const controller = new AbortController()
        abortRef.current = controller
        const formData = new FormData()
        formData.append('image', imagePath)
        if (videoPath) formData.append('video', videoPath)
        const fetchResp = await fetch(`${base}/user/face-capture`, {
          method: 'POST',
          headers,
          body: formData,
          signal: controller.signal,
        })
        if (!mountedRef.current || cancelledRef.current) return
        const json = await fetchResp.json()
        if (json.code !== 20000) throw new Error(resolveErrorMessage(json, '提交失败'))
        draftId = json.data?.batch_id || ''
        abortRef.current = null
        // #2105/#3491：视频保存失败不再静默成功（仅照片已提交 → 持久提示 + 重试）。
        if (json.data?.video_saved === false) {
          setDraftBatchId(draftId)
          setPartial({ batchId: draftId })
          return
        }
      }
      if (!mountedRef.current) return
      if (draftId) {
        // #3876: upload stores a draft only; explicit 提交认证 is required.
        setDraftBatchId(draftId)
        setImagePath('')
        setVideoPath('')
        setPartial(null)
        setError('')
      } else {
        clearUploadMarker()
        setImagePath('')
        setVideoPath('')
        if (onSubmitSuccess) onSubmitSuccess()
      }
    } catch (err) {
      if (!mountedRef.current) return
      if (cancelledRef.current) {
        setError('已取消上传，可重试')
        return
      }
      setError(err.message || '提交失败，请重试')
    } finally {
      setBusy(false)
    }
  }

  // #3491: 视频保存失败后「重试视频」——向既有 pending 批次追加 video（不重传图片）。
  const retryVideo = async () => {
    if (!partial || submitting) return
    if (!videoPath) {
      setError('视频上传失败：未找到动态视频，请重新选择')
      return
    }
    cancelledRef.current = false
    setBusy(true)
    setError('')
    const base = env.apiBaseUrl || '/api'
    const headers = { Authorization: 'Bearer ' + getToken() }
    try {
      let json
      if (env.isMiniProgram) {
        const resp = await uploadFile(`${base}/user/face-capture`, videoPath, {
          name: 'video',
          formData: { batch_id: partial.batchId },
          onStart: (task) => { abortRef.current = task },
        })
        if (!mountedRef.current || cancelledRef.current) return
        if (!resp.ok) throw new Error('video upload failed')
        json = JSON.parse(resp.data)
      } else {
        const controller = new AbortController()
        abortRef.current = controller
        const formData = new FormData()
        formData.append('video', videoPath)
        formData.append('batch_id', partial.batchId)
        const fetchResp = await fetch(`${base}/user/face-capture`, {
          method: 'POST',
          headers,
          body: formData,
          signal: controller.signal,
        })
        if (!mountedRef.current || cancelledRef.current) return
        json = await fetchResp.json()
      }
      if (!mountedRef.current) return
      if (json.code !== 20000) throw new Error(resolveErrorMessage(json, '视频上传失败'))
      if (json.data?.video_saved === false) throw new Error('视频保存失败，照片草稿已保存')
      abortRef.current = null
      setPartial(null)
      setDraftBatchId(partial.batchId)
      setImagePath('')
      setVideoPath('')
    } catch (err) {
      if (!mountedRef.current) return
      if (cancelledRef.current) {
        setError('已取消上传，可重试')
        return
      }
      setError(`视频上传失败：${err.message || '请重试'}`)
    } finally {
      setBusy(false)
    }
  }

  // #3876: explicit identity submit (POST /user/identity/submit).
  const submitAuth = async () => {
    if (submitBusy) return
    setSubmitBusy(true)
    setSubmitError('')
    const base = env.apiBaseUrl || '/api'
    const headers = { 'Content-Type': 'application/json', Authorization: 'Bearer ' + getToken() }
    try {
      const resp = await fetch(`${base}/user/identity/submit`, { method: 'POST', headers })
      const json = await resp.json()
      if (json.code !== 20000) throw new Error(resolveErrorMessage(json, '提交认证失败'))
      clearUploadMarker()
      setDraftBatchId('')
      setPartial(null)
      setImagePath('')
      setVideoPath('')
      if (onSubmitSuccess) onSubmitSuccess()
    } catch (err) {
      setSubmitError(err.message || '提交认证失败，请重试')
    } finally {
      setSubmitBusy(false)
    }
  }

  // #3491: 明确选择仅照片（当前草稿）→ 显式提交认证。
  const acceptPhotoOnly = () => {
    clearUploadMarker()
    setPartial(null)
    setError('')
    if (draftBatchId) {
      submitAuth()
    } else {
      setImagePath('')
      setVideoPath('')
    }
  }

  const statusText = {
    none: '未上传身份证',
    uploaded: '已上传，待自拍',
    pending_review: '审核中',
    verified: '已认证',
    rejected: '审核未通过',
  }

  return (
    <View style={{ marginTop: 8 }}>
      {/* 人脸采样标题（#1807：必要步骤——未实装腾讯云时也须完成采样等待人工审核） */}
      <Text style={{ fontSize: 13, fontWeight: '700', color: '#6b7280', marginBottom: 6 }}>人脸采样（必填）</Text>
      {/* 状态展示 */}
      {initialStatus && initialStatus !== 'none' && (
        <View style={{ padding: 8, backgroundColor: initialStatus === 'rejected' ? '#fef2f2' : '#f4f4f5', borderRadius: 8, marginBottom: 8 }}>
          <Text style={{ fontSize: 12, color: initialStatus === 'rejected' ? '#dc2626' : '#6b7280' }}>
            {statusText[initialStatus] || initialStatus}
          </Text>
        </View>
      )}

      {/* 人脸采样：虚线小窗口 → 点击采样 → 缩略图（与身份证照上传一致） */}
      <View style={{ display: 'flex', flexDirection: 'row', marginBottom: 8 }}>
        {/* 自拍照片（必选） */}
        <View
          onClick={submitting ? undefined : pickImage}
          style={{ width: 128, height: 80, border: '2px dashed #d4d4d8', borderRadius: 8, display: 'flex', alignItems: 'center', justifyContent: 'center', marginRight: 12, overflow: 'hidden', backgroundColor: '#fafafa', flexShrink: 0 }}>
          {imagePreview ? (
            <Image src={imagePreview} mode="aspectFill" style={{ width: '100%', height: '100%' }} />
          ) : (
            <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
              <Text style={{ fontSize: 22 }}>📷</Text>
              <Text style={{ fontSize: 11, color: '#9ca3af', marginTop: 2 }}>自拍照片（必选）</Text>
            </View>
          )}
        </View>
        {/* 动态视频（可选，活体佐证） */}
        <View
          onClick={submitting ? undefined : pickVideo}
          style={{ width: 128, height: 80, border: '2px dashed #d4d4d8', borderRadius: 8, display: 'flex', alignItems: 'center', justifyContent: 'center', overflow: 'hidden', backgroundColor: '#fafafa', flexShrink: 0 }}>
          {videoPreview ? (
            <Image src={videoPreview} mode="aspectFill" style={{ width: '100%', height: '100%' }} />
          ) : (
            <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
              <Text style={{ fontSize: 22 }}>🎥</Text>
              <Text style={{ fontSize: 11, color: '#9ca3af', marginTop: 2 }}>动态视频（可选）</Text>
            </View>
          )}
        </View>
      </View>
      {/* H5 文件输入（weapp 分支不渲染——无裸 HTML 交互控件问题） */}
      {!env.isMiniProgram && (
        <>
          <input ref={imageInputRef} type="file" accept="image/jpeg,image/png,image/webp" style={{ display: 'none' }} onChange={handleH5Image} />
          <input ref={videoInputRef} type="file" accept="video/mp4,video/quicktime,video/webm" style={{ display: 'none' }} onChange={handleH5Video} />
        </>
      )}

      <View
        onClick={submitting ? undefined : submit}
        style={{ width: '100%', paddingTop: 13, paddingBottom: 13, backgroundColor: submitting || !imagePath ? '#d4d4d8' : '#915F38', borderRadius: 20, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
        <Text style={{ color: '#fff', fontSize: 13, fontWeight: '600' }}>{submitting ? '处理中...' : '发起人脸识别'}</Text>
      </View>
      {submitting && (
        <View style={{ marginTop: 8 }}>
          <Text data-testid="face-capture-uploading-copy" style={{ fontSize: 12, color: '#6b7280', display: 'block' }}>
            正在上传，可离开本页；返回后可查看上传状态
          </Text>
          <View
            data-testid="face-capture-cancel"
            onClick={cancelUpload}
            style={{ marginTop: 6, display: 'inline-block', paddingTop: 4, paddingBottom: 4 }}
          >
            <Text style={{ fontSize: 12, color: '#d97706', fontWeight: '600', display: 'block' }}>取消上传</Text>
          </View>
        </View>
      )}
      {draftBatchId && !submitting && (
        <View data-testid="identity-submit-panel" style={{ marginTop: 10, padding: 10, backgroundColor: '#eff6ff', borderRadius: 8 }}>
          <Text style={{ fontSize: 12, color: '#1d4ed8', fontWeight: '600', display: 'block' }}>
            人脸素材已保存为草稿，请点击「提交认证」提交审核
          </Text>
          <View
            data-testid="identity-submit-btn"
            onClick={submitBusy ? undefined : submitAuth}
            style={{ marginTop: 8, height: 36, borderRadius: 18, backgroundColor: '#2563eb', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
          >
            <Text style={{ fontSize: 13, color: '#fff', fontWeight: '600' }}>
              {submitBusy ? '处理中...' : '提交认证'}
            </Text>
          </View>
          {submitError && (
            <Text style={{ fontSize: 12, color: '#dc2626', marginTop: 6, display: 'block' }}>{submitError}</Text>
          )}
        </View>
      )}
      {partial && !submitting && (
        <View data-testid="face-capture-partial" style={{ marginTop: 10, padding: 10, backgroundColor: '#fef3c7', borderRadius: 8 }}>
          <Text style={{ fontSize: 12, color: '#92400e', fontWeight: '600', display: 'block' }}>视频保存失败，仅照片草稿已保存，请继续重试视频或提交认证</Text>
          <View style={{ display: 'flex', flexDirection: 'row', marginTop: 8 }}>
            <View
              data-testid="face-capture-retry-video"
              onClick={retryVideo}
              style={{ paddingLeft: 14, paddingRight: 14, height: 34, borderRadius: 17, backgroundColor: '#915F38', display: 'flex', alignItems: 'center', justifyContent: 'center', marginRight: 8 }}
            >
              <Text style={{ fontSize: 12, color: '#fff', fontWeight: '600' }}>重试视频</Text>
            </View>
            <View
              data-testid="face-capture-accept-photo"
              onClick={acceptPhotoOnly}
              style={{ paddingLeft: 14, paddingRight: 14, height: 34, borderRadius: 17, backgroundColor: 'rgba(255,255,255,0.25)', borderWidth: 1, borderStyle: 'solid', borderColor: '#d97706', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
            >
              <Text style={{ fontSize: 12, color: '#92400e', fontWeight: '600' }}>仅使用照片草稿</Text>
            </View>
          </View>
        </View>
      )}
      {error && <Text style={{ fontSize: 12, color: '#dc2626', marginTop: 6 }}>{error}</Text>}
      <Text style={{ fontSize: 11, color: '#9ca3af', marginTop: 6 }}>
        {initialStatus === 'pending_review' ? '已提交，等待平台审核' : '人脸采样为实名认证必要步骤：上传仅保存草稿，需点击「提交认证」后进入平台审核'}
      </Text>
    </View>
  )
}

export default FaceCaptureUploader
