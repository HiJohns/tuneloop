import { useState, useEffect } from 'react'
import { formatCents } from '../utils/money'
import { useNavigate, useSearchParams } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text, ScrollView, Button, Image, Video, Input, Textarea } from '@tarojs/components'
import { apiFetch, getToken, resolveErrorMessage, resolveUploadError } from '../services/api'
import { dialog, env, getInputValue, toWeappRoute, uploadFile as uploadFileApi } from '../platform'
import RepairRecordPanel from '../components/RepairRecordPanel'
import StaffIdPhotoViewer from '../components/StaffIdPhotoViewer'
import { formatBeijingDateTimeShort } from '../utils/format'
import { photoSrc } from '../utils/media'
import { isMerchantLevelTechnician } from '../utils/role'
import { t } from '../i18n'


export default function RepairRequestDetail() {
  const navigate = useNavigate()
  const [searchParams] = useSearchParams()
  const requestId = searchParams.get('request_id')
  const baseUrl = env.apiBaseUrl

  const [request, setRequest] = useState(null)
  const [records, setRecords] = useState([])
  const [roles, setRoles] = useState([])
  const [sites, setSites] = useState([])
  const [quotes, setQuotes] = useState([])
  const [acceptedQuote, setAcceptedQuote] = useState(null)
  const [loading, setLoading] = useState(true)
  const [actionLoading, setActionLoading] = useState(false)
  const [quoteForm, setQuoteForm] = useState({ material_fee: '', service_fee: '', logistics_fee: '', duration: '', comment: '' })
  const [editingQuoteId, setEditingQuoteId] = useState(null)
  const [showQuoteForm, setShowQuoteForm] = useState(false)
  const [trackingCompany, setTrackingCompany] = useState('')
  const [trackingNumber, setTrackingNumber] = useState('')
  const [returnCompany, setReturnCompany] = useState('')
  const [returnNumber, setReturnNumber] = useState('')
  const [unpackPhotos, setUnpackPhotos] = useState([])
  const [techTab, setTechTab] = useState('complete')
  const [completeComment, setCompleteComment] = useState('')
  const [completePhotos, setCompletePhotos] = useState([])
  const [completeVideo, setCompleteVideo] = useState(null)

  const goBack = () => {
    if (env.isMiniProgram) Taro.navigateBack()
    else navigate(-1)
  }

  const nav = (to) => {
    if (!env.isMiniProgram) return navigate(to)
    if (to === -1) return goBack()
    const route = toWeappRoute(to)
    if (!route) { dialog.alert('该功能请在 H5 端使用'); return }
    if (route.type === 'switchTab') return Taro.switchTab({ url: route.url })
    return Taro.navigateTo({ url: route.url })
  }

  const token = getToken()
  const isCustomer = (() => {
    if (!token) return true
    try {
      const payload = JSON.parse(atob(token.split('.')[1]))
      return payload?.role === 'USER' || !payload?.role
    } catch { return true }
  })()
  // #1884: gate panels by the request's sites (not just by role name)
  const requestSiteIds = [request?.site_id, request?.transit_site_id, request?.controlled_site_id].filter(Boolean)
  // #3613: 按站点成员的有效角色集合判定（roles 优先，回退主 role）。
  const effectiveSiteRoles = (s) => {
    const list = Array.isArray(s?.roles) && s.roles.length > 0 ? s.roles : [s?.role]
    return list.map(r => String(r || '').trim().toLowerCase())
  }
  const isRequestSiteStaff = sites.some(s => requestSiteIds.includes(s.site_id)
    && effectiveSiteRoles(s).some(r => ['site_admin', 'site_member'].includes(r)))
  // #3613: 覆盖该站点的商户级技师（无 site_members 行）也可报价/写记录；
  // request 已由 GET /repair-requests/:id 服务端鉴权通过后才会设置，后端仍二次校验。
  const isRequestSiteTech = sites.some(s => requestSiteIds.includes(s.site_id)
    && effectiveSiteRoles(s).includes('repair_technician'))
    || (isMerchantLevelTechnician(token) && !!request)

  const fetchData = async () => {
    if (!requestId) return
    setLoading(true)
    try {
      const [reqRes, recRes, roleRes, quoteRes] = await Promise.all([
        apiFetch(`${baseUrl}/repair-requests/${requestId}`),
        apiFetch(`${baseUrl}/repair-requests/${requestId}/records`),
        apiFetch(`${baseUrl}/site-members/me`),
        apiFetch(`${baseUrl}/repair-requests/${requestId}/quotes`),
      ])
      const req = await reqRes.json()
      const rec = await recRes.json()
      const role = await roleRes.json()
      const q = await quoteRes.json()
      if (req.code === 20000) setRequest(req.data)
      if (rec.code === 20000) setRecords(rec.data?.records || [])
      if (role.code === 20000) { setRoles(role.data?.roles || []); setSites(role.data?.sites || []) }
      if (q.code === 20000) {
        setQuotes(q.data?.list || [])
        setAcceptedQuote(q.data?.accepted_quote || null)
      }
    } catch {}
    setLoading(false)
  }

  useEffect(() => { fetchData() }, [requestId])

  const handleAction = async (action, body = {}) => {
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/repair-requests/${requestId}/${action}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
      })
      const r = await resp.json()
      if (r.code === 20000) {
        setQuoteForm({ material_fee: '', service_fee: '', logistics_fee: '', duration: '', comment: '' })
        setEditingQuoteId(null)
        setShowQuoteForm(false)
        await fetchData()
      } else {
        dialog.alert(resolveErrorMessage(r, '操作失败'))
      }
    } catch (err) { dialog.alert('操作失败') }
    setActionLoading(false)
  }

  const handleAcceptQuote = async (quoteId) => {
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/repair-requests/${requestId}/quotes/${quoteId}/accept`, { method: 'POST' })
      const r = await resp.json()
      if (r.code === 20000) {
        nav(`/repair-quote?request_id=${requestId}`)
      } else {
        dialog.alert(resolveErrorMessage(r, '操作失败'))
      }
    } catch { dialog.alert('操作失败') }
    setActionLoading(false)
  }

  const handleSubmitTracking = async () => {
    if (!trackingCompany || !trackingNumber) { dialog.alert('请填写物流公司和单号'); return }
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/repair-requests/${requestId}/tracking`, {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ tracking_company: trackingCompany, tracking_number: trackingNumber }),
      })
      const r = await resp.json()
      if (r.code === 20000) {
        setTrackingCompany('')
        setTrackingNumber('')
        await fetchData()
      } else {
        dialog.alert(resolveErrorMessage(r, '提交失败'))
      }
    } catch { dialog.alert('提交失败') }
    setActionLoading(false)
  }

  const handleAppeal = async () => {
    setActionLoading(true)
    try {
      let reason = ''
      if (env.isMiniProgram) {
        reason = (await dialog.showDialog({
          type: 'editable',
          title: t('申诉'),
          message: t('请输入申诉原因'),
          placeholder: t('请输入申诉原因'),
        })) || ''
      } else {
        reason = prompt('请输入申诉原因')
      }
      if (!reason) { setActionLoading(false); return }
      const resp = await apiFetch(`${baseUrl}/repair-appeals`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          category: 'repair',
          object_type: 'repair_request',
          object_id: requestId,
          description: reason,
        }),
      })
      const r = await resp.json()
      if (r.code === 20000) { await fetchData() }
      else { dialog.alert(resolveErrorMessage(r, '申诉提交失败')) }
    } catch { dialog.alert('操作失败') }
    setActionLoading(false)
  }

  const handleConfirmReceipt = async () => {
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/repair-requests/${requestId}/confirm-receipt`, { method: 'POST' })
      const r = await resp.json()
      if (r.code === 20000) { await fetchData() }
      else { dialog.alert(resolveErrorMessage(r, '操作失败')) }
    } catch { dialog.alert('操作失败') }
    setActionLoading(false)
  }

  const handleReturnShipping = async () => {
    if (!returnCompany || !returnNumber) { dialog.alert('请填写物流公司和单号'); return }
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/repair-requests/${requestId}/return-shipping`, {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ return_company: returnCompany, return_tracking_number: returnNumber }),
      })
      const r = await resp.json()
      if (r.code === 20000) {
        setReturnCompany('')
        setReturnNumber('')
        await fetchData()
      } else {
        dialog.alert(resolveErrorMessage(r, '提交失败'))
      }
    } catch { dialog.alert('提交失败') }
    setActionLoading(false)
  }

  const uploadFile = async (file) => {
    // #2184: 统一走 platform.uploadFile（自动注入 Authorization）
    const resp = await uploadFileApi(`${baseUrl}/upload`, file)
    const r = env.isMiniProgram ? JSON.parse(resp.data) : await resp.json()
    const authErr = resolveUploadError(resp, r)
    if (authErr) throw new Error(authErr)
    if (r.code === 20000) return r.data.file_key
    throw new Error(resolveErrorMessage(r, 'upload failed'))
  }

  const handlePhotoUpload = async (file) => {
    if (!file) return
    try {
      const key = await uploadFile(file)
      setUnpackPhotos(p => [...p, key])
    } catch {}
  }

  const handleUnpackPhotoChoose = async () => {
    try {
      const res = await Taro.chooseImage({ count: 9, sizeType: ['compressed'], sourceType: ['camera', 'album'] })
      for (const path of res.tempFilePaths || []) {
        await handlePhotoUpload(path)
      }
    } catch {}
  }

  const handleCompletePhotoChoose = async () => {
    try {
      const res = await Taro.chooseImage({ count: 9 - completePhotos.length, sizeType: ['compressed'], sourceType: ['camera', 'album'] })
      setCompletePhotos(p => [...p, ...(res.tempFilePaths || [])].slice(0, 9))
    } catch {}
  }

  const handleCompleteVideoChoose = async () => {
    try {
      const res = await Taro.chooseMedia({ count: 1, mediaType: ['video'], sourceType: ['camera', 'album'] })
      const file = res.tempFiles?.[0]?.tempFilePath
      if (file) setCompleteVideo(file)
    } catch {}
  }

  const handleTechComplete = async () => {
    setActionLoading(true)
    try {
      const photoKeys = []
      for (const f of completePhotos) {
        const key = await uploadFile(f)
        photoKeys.push(key)
      }
      let videoKey = ''
      if (completeVideo) {
        videoKey = await uploadFile(completeVideo)
      }
      // Save progress record first
      await apiFetch(`${baseUrl}/repair-requests/${requestId}/records`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ comment: completeComment, photos: photoKeys, video_url: videoKey || undefined }),
      })
      // Then complete the repair
      const resp = await apiFetch(`${baseUrl}/repair-requests/${requestId}/complete`, { method: 'POST' })
      const r = await resp.json()
      if (r.code === 20000) {
        setCompleteComment('')
        setCompletePhotos([])
        setCompleteVideo(null)
        await fetchData()
      } else {
        dialog.alert(resolveErrorMessage(r, '操作失败'))
      }
    } catch { dialog.alert('操作失败') }
    setActionLoading(false)
  }

  if (!requestId) return <View className="h-screen flex items-center justify-center"><Text>请选择维修工单</Text></View>
  if (loading) return <View className="h-screen flex items-center justify-center"><Text className="text-zinc-400">加载中...</Text></View>
  if (!request) return <View className="h-screen flex items-center justify-center"><Text className="text-zinc-400">维修工单不存在</Text></View>

  const status = request.status

  return (
    <View style={{ backgroundColor: "#FDFBF7", maxWidth: 480, margin: '0 auto' }} className="flex flex-col h-screen">
      {/* #2099/#1511：weapp 用原生导航栏（pages-weapp/repair-request 已设标题），手写条仅 H5 */}
      {!env.isMiniProgram && (
      <View className="bg-white px-4 py-3 border-b border-zinc-100 flex items-center gap-2">
        <Text className="text-lg mr-2" onClick={goBack}>{'<'}</Text>
        <Text className="text-lg font-bold flex-1">维修工单详情</Text>
      </View>
      )}

      <ScrollView scrollY data-testid="repair-request-scroll" className="flex-1 px-4 min-h-0"
        style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}
      >
        {/* Request info */}
        <View className="bg-white rounded-2xl shadow-sm p-4 mt-4">
          <View><Text className="text-sm font-bold text-black">维修工单信息</Text></View>
          <View className="mt-3" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            <View className="flex justify-between items-center">
              <Text className="text-xs text-zinc-400">识别码</Text>
              <Text className="text-xs text-zinc-600">{request.instrument_sn || '-'}</Text>
            </View>
            <View className="flex justify-between items-center">
              <Text className="text-xs text-zinc-400">状态</Text>
              <Text className="text-xs text-zinc-600">{status}</Text>
            </View>
            <View className="flex justify-between items-center">
              <Text className="text-xs text-zinc-400">乐器类别</Text>
              <Text className="text-xs text-zinc-600">{request.instrument_type || '-'}</Text>
            </View>
            <View className="flex justify-between items-center">
              <Text className="text-xs text-zinc-400">品牌</Text>
              <Text className="text-xs text-zinc-600">{request.brand || '-'}</Text>
            </View>
            <View className="flex justify-between items-center">
              <Text className="text-xs text-zinc-400">型号</Text>
              <Text className="text-xs text-zinc-600">{request.model || '-'}</Text>
            </View>
            <View className="flex justify-between items-center">
              <Text className="text-xs text-zinc-400">描述</Text>
              <Text className="text-xs text-zinc-600">{request.description || '-'}</Text>
            </View>
            {isCustomer && (
            <View className="flex justify-between items-center">
              <Text className="text-xs text-zinc-400">顾客</Text>
              <Text className="text-xs text-zinc-600">{request.reporter_name || '-'}</Text>
            </View>
            )}
            <View className="flex justify-between items-center">
              <Text className="text-xs text-zinc-400">商户</Text>
              <Text className="text-xs text-zinc-600">{request.merchant_name || '-'}</Text>
            </View>
            <View className="flex justify-between items-center">
              <Text className="text-xs text-zinc-400">网点</Text>
              <Text className="text-xs text-zinc-600">{request.site_name || '-'}</Text>
            </View>
            <View className="flex justify-between items-center">
              <Text className="text-xs text-zinc-400">创建时间</Text>
              <Text className="text-xs text-zinc-600">{request.created_at ? formatBeijingDateTimeShort(request.created_at) : '-'}</Text>
            </View>
          </View>
        </View>

        {/* Media: photos and video */}
        {request.photos && JSON.parse(request.photos).length > 0 && (
        <View className="bg-white rounded-2xl shadow-sm p-4 mt-4">
          <View><Text className="text-sm font-bold text-black mb-2">图片</Text></View>
          <View className="flex flex-wrap gap-2">
            {JSON.parse(request.photos).map((p, i) => (
              <Image key={i} src={photoSrc(p)} className="w-24 h-24 rounded-lg object-cover" mode="aspectFill" />
            ))}
          </View>
        </View>
        )}
        {request.video_url && (
        <View className="bg-white rounded-2xl shadow-sm p-4 mt-4">
          <View><Text className="text-sm font-bold text-black mb-2">视频</Text></View>
          <Video src={photoSrc(request.video_url)} className="w-full h-48 rounded-lg" controls />
        </View>
        )}

        {/* ID photo verification for staff (#1599) */}
        {!isCustomer && request.user_id && (
          <View className="mt-4">
            <StaffIdPhotoViewer userId={request.user_id} />
          </View>
        )}

        {/* Repair records panel — visible to customer, technician, and staff */}
        {(isCustomer || isRequestSiteTech || isRequestSiteStaff) && (
          <RepairRecordPanel instrumentId={requestId} records={records} baseUrl={baseUrl}
            onRecordAdded={fetchData} hideForm={!isCustomer && !isRequestSiteTech && !isRequestSiteStaff} />
        )}

        {/* ========== PENDING ASSESSMENT ========== */}
        {status === 'pending_assessment' && isRequestSiteTech && (
          <>
          {/* Quote list (always shown) */}
          {quotes.length > 0 && (
            <View className="bg-white rounded-2xl shadow-sm p-4 mt-4">
              <Text className="text-sm font-bold text-black mb-3">本网点报价 ({quotes.filter(q => q.status === 'pending').length})</Text>
              {acceptedQuote && quotes.some(q => q.is_renegotiation) && (
                <View className="opacity-50 border border-zinc-200 rounded-xl p-3 mb-3">
                  <Text className="text-xs font-bold text-zinc-500 mb-2">原报价（已接受）</Text>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-500">材料费</Text>
                    <Text className="text-xs text-zinc-700">¥{formatCents(Number(acceptedQuote.material_fee || 0))}</Text>
                  </View>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-500">服务费</Text>
                    <Text className="text-xs text-zinc-700">¥{formatCents(Number(acceptedQuote.service_fee || 0))}</Text>
                  </View>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-500">物流费</Text>
                    <Text className="text-xs text-zinc-700">¥{formatCents(Number(acceptedQuote.logistics_fee || 0))}</Text>
                  </View>
                  <View className="flex justify-between mt-1">
                    <Text className="text-xs font-bold text-zinc-500">原报价合计</Text>
                    <Text className="text-xs font-bold text-zinc-700">¥{formatCents(Number(acceptedQuote.total || 0))}</Text>
                  </View>
                </View>
              )}
              {quotes.filter(q => q.status === 'pending').map(q => (
                <View key={q.id} className="border border-zinc-200 rounded-xl p-3 mb-3">
                  <View style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                    <View className="flex justify-between">
                      <Text className="text-xs text-zinc-500">报价单号</Text>
                      <Text className="text-xs text-zinc-700">{q.quote_no}</Text>
                    </View>
                    <View className="flex justify-between">
                      <Text className="text-xs text-zinc-500">材料费</Text>
                      <Text className="text-xs text-zinc-700">¥{formatCents((q.material_fee || 0))}</Text>
                    </View>
                    <View className="flex justify-between">
                      <Text className="text-xs text-zinc-500">服务费</Text>
                      <Text className="text-xs text-zinc-700">¥{formatCents((q.service_fee || 0))}</Text>
                    </View>
                    <View className="flex justify-between">
                      <Text className="text-xs text-zinc-500">物流费</Text>
                      <Text className="text-xs text-zinc-700">¥{formatCents((q.logistics_fee || 0))}</Text>
                    </View>
                    {q.duration && (
                    <View className="flex justify-between">
                      <Text className="text-xs text-zinc-500">工期</Text>
                      <Text className="text-xs text-zinc-700">{q.duration}</Text>
                    </View>
                    )}
                    {q.comment && (
                    <View className="mt-1">
                      <Text className="text-xs text-zinc-500">备注：{q.comment}</Text>
                    </View>
                    )}
                  </View>
                </View>
              ))}
            </View>
          )}

          {/* Quote form (hidden by default, shown when adding/editing) */}
          {showQuoteForm && (
            <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4">
              <Text className="text-sm font-bold text-black mb-3">
                {editingQuoteId ? '编辑报价' : '提交报价'}
              </Text>
              <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
                value={quoteForm.material_fee} onInput={e => setQuoteForm(p => ({ ...p, material_fee: e.detail?.value || e.target?.value || '' }))}
                placeholder="材料费（元）" type={env.isMiniProgram ? 'digit' : 'number'} />
              <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
                value={quoteForm.service_fee} onInput={e => setQuoteForm(p => ({ ...p, service_fee: e.detail?.value || e.target?.value || '' }))}
                placeholder="服务费（元）" type={env.isMiniProgram ? 'digit' : 'number'} />
              <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
                value={quoteForm.logistics_fee} onInput={e => setQuoteForm(p => ({ ...p, logistics_fee: e.detail?.value || e.target?.value || '' }))}
                placeholder="物流费（元）" type={env.isMiniProgram ? 'digit' : 'number'} />
              <View className="flex items-center gap-2 mb-2">
                <Input className="flex-1 border border-zinc-300 rounded-lg px-3 py-2 text-sm"
                  value={quoteForm.duration} onInput={e => setQuoteForm(p => ({ ...p, duration: e.detail?.value || e.target?.value || '' }))}
                  placeholder="工期" type="number" />
                <Text className="text-sm text-zinc-500">天</Text>
              </View>
              <Textarea className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
                value={quoteForm.comment} onInput={e => setQuoteForm(p => ({ ...p, comment: e.detail?.value || e.target?.value || '' }))}
                placeholder="报价备注（禁止含联系方式）" />
              <View className="flex gap-2">
                <Button onClick={() => handleAction('quotes', {
                  material_fee: Number(quoteForm.material_fee),
                  service_fee: Number(quoteForm.service_fee),
                  logistics_fee: Number(quoteForm.logistics_fee),
                  duration: quoteForm.duration ? quoteForm.duration + '天' : '',
                  comment: quoteForm.comment,
                })}
                  disabled={actionLoading || !quoteForm.material_fee || !quoteForm.service_fee}
                  className="flex-1 py-3 bg-black text-white rounded-xl font-bold text-sm text-center">
                  {editingQuoteId ? '保存修改' : '提交报价'}
                </Button>
                <Button onClick={() => { setShowQuoteForm(false); setEditingQuoteId(null); setQuoteForm({ material_fee: '', service_fee: '', logistics_fee: '', duration: '', comment: '' }) }}
                  className="py-3 px-4 border border-zinc-300 rounded-xl font-bold text-sm text-zinc-600 text-center">
                  取消
                </Button>
              </View>
            </View>
          )}

          {/* Add / Edit buttons */}
          {!showQuoteForm && (
            <View className="mt-2 mb-4" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <Button onClick={() => { setShowQuoteForm(true); setEditingQuoteId(null); setQuoteForm({ material_fee: '', service_fee: '', logistics_fee: '', duration: '', comment: '' }) }}
                className="w-full py-3 bg-black text-white rounded-xl font-bold text-sm text-center">
                添加报价
              </Button>
              {quotes.filter(q => q.status === 'pending').slice(-1).map(q => (
                <Button key={q.id} onClick={() => {
                  setEditingQuoteId(q.id)
                  setQuoteForm({
                    material_fee: String(q.material_fee || ''),
                    service_fee: String(q.service_fee || ''),
                    logistics_fee: String(q.logistics_fee || ''),
                    duration: q.duration ? q.duration.replace('天', '') : '',
                    comment: q.comment || '',
                  })
                  setShowQuoteForm(true)
                }}
                  className="w-full py-2 border border-zinc-300 rounded-xl font-bold text-sm text-zinc-600 text-center">
                  编辑最新报价
                </Button>
              ))}
            </View>
          )}
          </>
        )}

        {status === 'pending_assessment' && isCustomer && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4">
            <Text className="text-sm font-bold text-black mb-3">报价列表</Text>
            {quotes.length === 0 ? (
              <Text className="text-xs text-zinc-400">暂无报价</Text>
            ) : (
              quotes.filter(q => q.status === 'pending').map(q => (
                <View key={q.id} className="border border-zinc-200 rounded-xl p-3 mb-3">
                  <View style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                    <View className="flex justify-between">
                      <Text className="text-xs text-zinc-500">报价单号</Text>
                      <Text className="text-xs text-zinc-700">{q.quote_no}</Text>
                    </View>
                    <View className="flex justify-between">
                      <Text className="text-xs text-zinc-500">材料费</Text>
                      <Text className="text-xs text-zinc-700">¥{formatCents((q.material_fee || 0))}</Text>
                    </View>
                    <View className="flex justify-between">
                      <Text className="text-xs text-zinc-500">服务费</Text>
                      <Text className="text-xs text-zinc-700">¥{formatCents((q.service_fee || 0))}</Text>
                    </View>
                    <View className="flex justify-between">
                      <Text className="text-xs text-zinc-500">物流费</Text>
                      <Text className="text-xs text-zinc-700">¥{formatCents((q.logistics_fee || 0))}</Text>
                    </View>
                    {q.duration && (
                    <View className="flex justify-between">
                      <Text className="text-xs text-zinc-500">工期</Text>
                      <Text className="text-xs text-zinc-700">{q.duration}</Text>
                    </View>
                    )}
                    {q.comment && (
                    <View className="mt-1">
                      <Text className="text-xs text-zinc-500">备注：{q.comment}</Text>
                    </View>
                    )}
                  </View>
                  <Button onClick={() => handleAcceptQuote(q.id)} disabled={actionLoading}
                    className="w-full mt-2 py-2 bg-blue-600 text-white rounded-xl font-bold text-sm text-center">
                    接受此报价
                  </Button>
                </View>
              ))
            )}
          </View>
        )}

        {status === 'pending_payment' && isCustomer && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4">
            <Text className="text-sm font-bold text-black mb-3">待付款</Text>
            <Text className="text-xs text-zinc-500 mb-3">您已接受报价，请前往支付。</Text>
            <Button onClick={() => nav(`/repair-quote?request_id=${requestId}`)}
              className="w-full py-3 bg-black text-white rounded-xl font-bold text-sm text-center">
              去支付
            </Button>
          </View>
        )}

        {status === 'pending_ship' && isCustomer && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4">
            <Text className="text-sm font-bold text-black mb-3">待发送</Text>
            <View className="bg-zinc-50 rounded-xl p-3 mb-3">
              <Text className="text-xs text-zinc-500 mb-1">收货信息</Text>
              {request.merchant_type === 'controlled' ? (
                <View style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-400">地址</Text>
                    <Text className="text-xs text-zinc-700 text-right">{request.transit_site_address || '-'}</Text>
                  </View>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-400">电话</Text>
                    <Text className="text-xs text-zinc-700">{request.transit_site_phone || '-'}</Text>
                  </View>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-400">中转单号</Text>
                    <Text className="text-xs text-zinc-700">{request.transit_order_number || '-'}</Text>
                  </View>
                </View>
              ) : (
                <View style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-400">商户</Text>
                    <Text className="text-xs text-zinc-700">{request.merchant_name || '-'}</Text>
                  </View>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-400">网点</Text>
                    <Text className="text-xs text-zinc-700">{request.site_name || '-'}</Text>
                  </View>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-400">地址</Text>
                    <Text className="text-xs text-zinc-700 text-right">{request.site_address || '-'}</Text>
                  </View>
                  <View className="flex justify-between">
                    <Text className="text-xs text-zinc-400">电话</Text>
                    <Text className="text-xs text-zinc-700">{request.site_phone || '-'}</Text>
                  </View>
                </View>
              )}
            </View>
            <Text className="text-xs text-red-500 mb-2">* 请将{request.merchant_type === 'controlled' ? '中转单号' : '物流单号'}写入物流留言</Text>
            <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
              value={trackingCompany} onInput={e => setTrackingCompany(e.detail?.value || e.target?.value || '')}
              placeholder="物流公司" />
            <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
              value={trackingNumber} onInput={e => setTrackingNumber(e.detail?.value || e.target?.value || '')}
              placeholder="物流单号" />
            <Button onClick={handleSubmitTracking} disabled={actionLoading || !trackingCompany || !trackingNumber}
              className="w-full py-3 bg-black text-white rounded-xl font-bold text-sm text-center">
              {actionLoading ? '处理中...' : '提交发货'}
            </Button>
          </View>
        )}

        {/* ========== REPAIRING (technician) ========== */}
        {status === 'repairing' && isRequestSiteTech && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4">
            <View className="flex border-b border-zinc-200 mb-4">
              <View className={`flex-1 pb-2 text-center font-bold text-sm ${techTab === 'complete' ? 'border-b-2 border-black text-black' : 'text-zinc-400'}`} onClick={() => setTechTab('complete')}>
                <Text>维修完成</Text>
              </View>
              <View className={`flex-1 pb-2 text-center font-bold text-sm ${techTab === 'requote' ? 'border-b-2 border-black text-black' : 'text-zinc-400'}`} onClick={() => setTechTab('requote')}>
                <Text>重新报价</Text>
              </View>
            </View>

            {techTab === 'complete' && (
              <View>
                <Textarea className="w-full border border-zinc-300 rounded-lg p-3 text-sm"
                  value={completeComment} onInput={e => setCompleteComment(getInputValue(e))} placeholder="输入维修备注..." />
                <View className="flex flex-wrap gap-2 mt-3 mb-3">
                  {completePhotos.map((f, i) => (
                    <View key={i} className="relative">
                      <Image src={env.isMiniProgram ? f : URL.createObjectURL(f)} className="w-16 h-16 rounded object-cover" />
                      <Text className="absolute -top-1 -right-1 w-4 h-4 bg-red-500 text-white text-xs rounded-full text-center leading-4" onClick={() => setCompletePhotos(p => p.filter((_, j) => j !== i))}>×</Text>
                    </View>
                  ))}
                  {env.isMiniProgram ? (
                    <View className="w-16 h-16 border-2 border-dashed border-zinc-300 rounded flex items-center justify-center" onClick={handleCompletePhotoChoose}>
                      <Text className="text-2xl text-zinc-300">+</Text>
                    </View>
                  ) : (
                  <View className="w-16 h-16 border-2 border-dashed border-zinc-300 rounded flex items-center justify-center" onClick={() => { const el = document.createElement('input'); el.type='file'; el.accept='image/*'; el.multiple=true; el.onchange=e => setCompletePhotos(p => [...p, ...Array.from(e.target.files || [])]); el.click() }}>
                    <Text className="text-2xl text-zinc-300">+</Text>
                  </View>
                  )}
                  {!completeVideo && (
                    env.isMiniProgram ? (
                    <View className="w-16 h-16 border-2 border-dashed border-zinc-300 rounded flex items-center justify-center" onClick={handleCompleteVideoChoose}>
                      <Text className="text-xs text-zinc-300">视频</Text>
                    </View>
                    ) : (
                    <View className="w-16 h-16 border-2 border-dashed border-zinc-300 rounded flex items-center justify-center" onClick={() => { const el = document.createElement('input'); el.type='file'; el.accept='video/*'; el.onchange=e => { const f=e.target.files?.[0]; if(f) setCompleteVideo(f) }; el.click() }}>
                      <Text className="text-xs text-zinc-300">视频</Text>
                    </View>
                    )
                  )}
                  {completeVideo && <Text className="text-xs text-zinc-500 self-center">✓ 已选视频</Text>}
                </View>
                <Button onClick={handleTechComplete} disabled={actionLoading}
                  className="w-full py-3 bg-green-600 text-white rounded-xl font-bold text-sm text-center">
                  维修完成
                </Button>
              </View>
            )}

            {techTab === 'requote' && (
              <View>
                <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
                  value={quoteForm.material_fee} onInput={e => setQuoteForm(p => ({ ...p, material_fee: e.detail?.value || e.target?.value || '' }))}
                  placeholder="材料费（元）" type={env.isMiniProgram ? 'digit' : 'number'} />
                <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
                  value={quoteForm.service_fee} onInput={e => setQuoteForm(p => ({ ...p, service_fee: e.detail?.value || e.target?.value || '' }))}
                  placeholder="服务费（元）" type={env.isMiniProgram ? 'digit' : 'number'} />
                <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
                  value={quoteForm.logistics_fee} onInput={e => setQuoteForm(p => ({ ...p, logistics_fee: e.detail?.value || e.target?.value || '' }))}
                  placeholder="物流费（元）" type={env.isMiniProgram ? 'digit' : 'number'} />
                <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
                  value={quoteForm.duration} onInput={e => setQuoteForm(p => ({ ...p, duration: e.detail?.value || e.target?.value || '' }))}
                  placeholder="工期（如：3个工作日）" />
                <Button onClick={() => handleAction('requote', {
                  material_fee: Number(quoteForm.material_fee),
                  service_fee: Number(quoteForm.service_fee),
                  logistics_fee: Number(quoteForm.logistics_fee),
                  duration: quoteForm.duration,
                })}
                  disabled={actionLoading || !quoteForm.material_fee || !quoteForm.service_fee}
                  className="w-full py-3 bg-yellow-600 text-white rounded-xl font-bold text-sm text-center">
                  重新报价
                </Button>
              </View>
            )}
          </View>
        )}

        {/* ========== RETURNED ========== */}
        {status === 'returned' && isCustomer && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4">
            <Text className="text-sm font-bold text-black mb-3">已发回</Text>
            <Text className="text-xs text-zinc-500 mb-3">乐器已发回，请确认收货。</Text>
            <Button onClick={handleConfirmReceipt} disabled={actionLoading}
              className="w-full py-3 bg-black text-white rounded-xl font-bold text-sm text-center mb-3">
              确认收货
            </Button>
            <Button onClick={handleAppeal} disabled={actionLoading}
              className="w-full py-2 bg-red-500 text-white rounded-xl font-bold text-sm text-center">
              申诉
            </Button>
          </View>
        )}

        {/* ========== TRANSIT PROCESSING (transit staff) ========== */}
        {status === 'transit_processing' && isRequestSiteStaff && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4">
            <Text className="text-sm font-bold text-black mb-3">中转处理</Text>
            <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
              value={quoteForm.material_fee} onInput={e => setQuoteForm(p => ({ ...p, material_fee: e.detail?.value || e.target?.value || '' }))}
              placeholder="中转服务费（元）" type={env.isMiniProgram ? 'digit' : 'number'} />
            <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
              value={quoteForm.service_fee} onInput={e => setQuoteForm(p => ({ ...p, service_fee: e.detail?.value || e.target?.value || '' }))}
              placeholder="中转物流费（元）" type={env.isMiniProgram ? 'digit' : 'number'} />
            <Button onClick={() => handleAction('transit-process', {
              transit_service_fee: Number(quoteForm.material_fee),
              transit_logistics_fee: Number(quoteForm.service_fee),
            })}
              disabled={actionLoading || !quoteForm.material_fee}
              className="w-full py-3 bg-black text-white rounded-xl font-bold text-sm text-center">
              提交中转处理
            </Button>
          </View>
        )}

        {/* ========== SHIPPING (staff receive) ========== */}
        {status === 'shipping' && isRequestSiteStaff && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4">
            <Text className="text-sm font-bold text-black mb-3">收货处理</Text>
            <View className="bg-zinc-50 rounded-xl p-3 mb-3" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
              <Text className="text-xs text-zinc-500">物流信息</Text>
              {request.tracking_company && <Text className="text-xs text-zinc-700">物流公司：{request.tracking_company}</Text>}
              {request.tracking_number && <Text className="text-xs text-zinc-700">物流单号：{request.tracking_number}</Text>}
              {!request.tracking_company && <Text className="text-xs text-zinc-400">暂无物流信息</Text>}
            </View>
            {request.merchant_type === 'controlled' ? (
              <>
                <View className="flex flex-wrap gap-2 mb-3">
                  {unpackPhotos.length > 0 && unpackPhotos.map((p, i) => (
                    <Image key={i} src={photoSrc(p)} className="w-16 h-16 rounded object-cover" mode="aspectFill" />
                  ))}
                  {env.isMiniProgram ? (
                    <View className="w-16 h-16 border-2 border-dashed border-zinc-300 rounded flex items-center justify-center" onClick={handleUnpackPhotoChoose}>
                      <Text className="text-2xl text-zinc-300">+</Text>
                    </View>
                  ) : (
                  <View className="w-16 h-16 border-2 border-dashed border-zinc-300 rounded flex items-center justify-center" onClick={() => { const el = document.createElement('input'); el.type='file'; el.accept='image/*'; el.onchange=e=>handlePhotoUpload(e.target.files?.[0]); el.click() }}>
                    <Text className="text-2xl text-zinc-300">+</Text>
                  </View>
                  )}
                </View>
                <Button onClick={() => handleAction('transit-relay', { direction: 'in', transit_order_number: request.transit_order_number || '', unpack_photos: unpackPhotos })}
                  disabled={actionLoading}
                  className="w-full py-3 bg-blue-600 text-white rounded-xl font-bold text-sm text-center">
                  中转处理
                </Button>
              </>
            ) : (
              <Button onClick={() => handleAction('receive')} disabled={actionLoading}
                className="w-full py-3 bg-green-600 text-white rounded-xl font-bold text-sm text-center">
                确认收货
              </Button>
            )}
          </View>
        )}

        {/* ========== TRANSIT IN (staff receive) ========== */}
        {status === 'transit_in' && isRequestSiteStaff && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4">
            <Text className="text-sm font-bold text-black mb-3">转入收货</Text>
            <Button onClick={() => handleAction('receive')} disabled={actionLoading}
              className="w-full py-3 bg-green-600 text-white rounded-xl font-bold text-sm text-center">
              确认收货
            </Button>
          </View>
        )}

        {/* ========== RETURN PENDING (staff fill return logistics) ========== */}
        {status === 'return_pending' && isRequestSiteStaff && (
          <>
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4">
            <Text className="text-sm font-bold text-black mb-3">收件人信息</Text>
            {request.merchant_type === 'controlled' ? (
              <View className="bg-zinc-50 rounded-xl p-3" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                <View className="flex justify-between">
                  <Text className="text-xs text-zinc-400">中转网点</Text>
                  <Text className="text-xs text-zinc-700">{request.transit_site_name || '-'}</Text>
                </View>
                <View className="flex justify-between">
                  <Text className="text-xs text-zinc-400">地址</Text>
                  <Text className="text-xs text-zinc-700 text-right">{request.transit_site_address || '-'}</Text>
                </View>
                <View className="flex justify-between">
                  <Text className="text-xs text-zinc-400">电话</Text>
                  <Text className="text-xs text-zinc-700">{request.transit_site_phone || '-'}</Text>
                </View>
              </View>
            ) : (
              <View className="bg-zinc-50 rounded-xl p-3" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                <View className="flex justify-between">
                  <Text className="text-xs text-zinc-400">姓名</Text>
                  <Text className="text-xs text-zinc-700">{request.reporter_name || '-'}</Text>
                </View>
                <View className="flex justify-between">
                  <Text className="text-xs text-zinc-400">电话</Text>
                  <Text className="text-xs text-zinc-700">{request.reporter_phone || '-'}</Text>
                </View>
                <View className="flex justify-between">
                  <Text className="text-xs text-zinc-400">地址</Text>
                  <Text className="text-xs text-zinc-700 text-right">{request.reporter_address || '-'}</Text>
                </View>
                <View className="flex justify-between">
                  <Text className="text-xs text-zinc-400">邮编</Text>
                  <Text className="text-xs text-zinc-700">{request.reporter_postal_code || '-'}</Text>
                </View>
              </View>
            )}
          </View>
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4">
            <Text className="text-sm font-bold text-black mb-3">发回物流</Text>
            <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
              value={returnCompany} onInput={e => setReturnCompany(e.detail?.value || e.target?.value || '')}
              placeholder="物流公司" />
            <Input className="w-full border border-zinc-300 rounded-lg px-3 py-2 text-sm mb-2"
              value={returnNumber} onInput={e => setReturnNumber(e.detail?.value || e.target?.value || '')}
              placeholder="物流单号" />
            <Button onClick={handleReturnShipping} disabled={actionLoading || !returnCompany || !returnNumber}
              className="w-full py-3 bg-black text-white rounded-xl font-bold text-sm text-center">
              提交发回
            </Button>
          </View>
          </>
        )}

        {/* ========== TRANSIT OUT (staff relay out) ========== */}
        {status === 'transit_out' && isRequestSiteStaff && (
          <View className="bg-white rounded-2xl shadow-sm p-4 mt-4 mb-4">
            <Text className="text-sm font-bold text-black mb-3">转出中转</Text>
            <View className="flex flex-wrap gap-2 mb-3">
              {unpackPhotos.length > 0 && unpackPhotos.map((p, i) => (
                <Image key={i} src={photoSrc(p)} className="w-16 h-16 rounded object-cover" mode="aspectFill" />
              ))}
              {env.isMiniProgram ? (
                <View className="w-16 h-16 border-2 border-dashed border-zinc-300 rounded flex items-center justify-center" onClick={handleUnpackPhotoChoose}>
                  <Text className="text-2xl text-zinc-300">+</Text>
                </View>
              ) : (
              <View className="w-16 h-16 border-2 border-dashed border-zinc-300 rounded flex items-center justify-center" onClick={() => { const el = document.createElement('input'); el.type='file'; el.accept='image/*'; el.onchange=e=>handlePhotoUpload(e.target.files?.[0]); el.click() }}>
                <Text className="text-2xl text-zinc-300">+</Text>
              </View>
              )}
            </View>
            <Button onClick={() => handleAction('transit-relay', { direction: 'out', transit_order_number: request.transit_order_number || '', unpack_photos: unpackPhotos })}
              disabled={actionLoading}
              className="w-full py-3 bg-blue-600 text-white rounded-xl font-bold text-sm text-center">
              转出处理
            </Button>
          </View>
        )}
      </ScrollView>
    </View>
  )
}
