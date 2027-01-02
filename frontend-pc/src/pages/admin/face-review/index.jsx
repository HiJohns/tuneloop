// 实名核身人工审核队列（#1793 T5）
// 权限：平台员工/系统管理员（SysPermUserUpdate = bit 18）
// 列表：pending 批次 + 用户证件照三张 + 自拍图/视频 → 开始审核 → 审核对话框 通过/拒绝（拒绝再弹驳回框，
// #3826）
// 字段边界：仅展示审核所需（姓名 + 证件照 + 自拍），不展示身份证号明文
// #3298：通过必须显式确认「姓名与身份证一致」（证件照对照 + 勾选，默认不勾选）；
//        姓名不一致只能驳回，并从 5 类结构化原因中选择。
import { useState, useCallback, useEffect } from 'react'
import { useSearchParams } from 'react-router-dom'
import { Table, Card, Button, Space, Tag, Image, Modal, Input, Select, Tabs, message, Typography } from 'antd'
import { faceReviewApi } from '../../../services/api'
import { formatBeijingDateTimeShort } from '../../../utils/date'
import { userFacingErrorMessage } from '../../../services/apiError';
import { REJECT_CODE_OPTIONS, nameConsistencyLabel, rejectCodeLabel, secondDocTypeLabel, reviewTargetLabel } from '../../../utils/faceReviewCheck'
import { faceReviewKindLabel } from '../../../utils/faceReviewKind'
import { FaceReviewReviewModal } from '../../../components/FaceReviewModals'

const { Text } = Typography

export default function FaceReviewPage() {
  const [searchParams, setSearchParams] = useSearchParams()
  const filterUserId = searchParams.get('user_id') || ''
  const [list, setList] = useState([])
  const [loading, setLoading] = useState(false)
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(20)
  const [total, setTotal] = useState(0)
  // #1807/#1822: 通过弹窗两态——未采录时员工录入 5 项实名信息（根据证件照核对）；
  // 已采录（id_info_collected=true）时仅展示只读摘要做证/人核验。
  // #3298/#3826: 表单状态与确认门收敛到 FaceReviewReviewModal（载荷由 util 唯一生成）。
  // #3826: approving 为审核对话框当前记录（框内通过/拒绝共用）；reviewing 为从审核框叠出的驳回记录。
  const [approving, setApproving] = useState(null) // 当前审核对话框的 batch record
  const [previewVideo, setPreviewVideo] = useState(null) // #1921: 大窗播放的自拍视频 URL
  const [submitting, setSubmitting] = useState(false)
  // #2242: 审核历史（队列 | 历史）
  const [activeTab, setActiveTab] = useState('queue')
  const [historyList, setHistoryList] = useState([])
  const [historyLoading, setHistoryLoading] = useState(false)
  const [historyPage, setHistoryPage] = useState(1)
  const [historyPageSize, setHistoryPageSize] = useState(20)
  const [historyTotal, setHistoryTotal] = useState(0)
  const [historyName, setHistoryName] = useState('')
  const [historyAction, setHistoryAction] = useState('')
  // #3298: 按结构化驳回类型筛选历史
  const [historyRejectCode, setHistoryRejectCode] = useState('')
  const [historyDetail, setHistoryDetail] = useState(null)

  const fetchQueue = useCallback(async () => {
    setLoading(true)
    try {
      const params = { page, page_size: pageSize, ...(filterUserId ? { user_id: filterUserId } : {}) }
      const resp = await faceReviewApi.queue(params)
      if (resp.code === 20000) {
        setList(resp.data?.list || [])
        setTotal(resp.data?.total || 0)
      } else {
        message.error(resp.message || '加载审核队列失败')
      }
    } catch (error) {
      message.error(userFacingErrorMessage(error, '加载审核队列失败'))
    } finally {
      setLoading(false)
    }
  }, [filterUserId, page, pageSize])

  useEffect(() => { fetchQueue() }, [fetchQueue])

  // #2242: 审核历史（服务端分页 + 实名姓名搜索）；#3298: 增加驳回类型筛选。
  const fetchHistory = useCallback(async () => {
    setHistoryLoading(true)
    try {
      const params = { page: historyPage, page_size: historyPageSize }
      if (historyName) params.real_name = historyName
      if (historyAction) params.action = historyAction
      if (historyRejectCode) params.reject_code = historyRejectCode
      if (filterUserId) params.user_id = filterUserId
      const resp = await faceReviewApi.history(params)
      if (resp.code === 20000) {
        setHistoryList(resp.data?.list || [])
        setHistoryTotal(resp.data?.total || 0)
      } else {
        message.error(resp.message || '加载审核历史失败')
      }
    } catch (error) {
      message.error(userFacingErrorMessage(error, '加载审核历史失败'))
    } finally {
      setHistoryLoading(false)
    }
  }, [historyPage, historyPageSize, historyName, historyAction, historyRejectCode, filterUserId])

  useEffect(() => {
    if (activeTab === 'history') fetchHistory()
  }, [activeTab, fetchHistory])

  const [openingId, setOpeningId] = useState(null)

  const staleSessionMessage = '证件材料已变化或审核会话已被其他窗口接管，请刷新后重试'
  const errorCodeOf = (error) => error?.response?.data?.code || error?.code || error?.data?.code
  const errorMessageOf = (error, fallback) => {
    const msg = error?.response?.data?.message || error?.message
    if (errorCodeOf(error) === 40904) return staleSessionMessage
    return userFacingErrorMessage(error, fallback) || msg || fallback
  }

  // #3876: row-level start opens a token-bound review session before the dialog.
  const handleStartReview = async (record) => {
    if (!record?.batch_id || openingId) return
    setOpeningId(record.batch_id)
    try {
      const resp = await faceReviewApi.openReviewSession(record.batch_id)
      if (resp.code === 20000 && resp.data?.session_token) {
        setApproving({ ...record, ...resp.data, batch_id: record.batch_id })
      } else {
        message.error(resp.message || '打开审核会话失败')
        fetchQueue()
      }
    } catch (error) {
      const code = errorCodeOf(error)
      message.error(code === 40904 ? staleSessionMessage : errorMessageOf(error, '打开审核会话失败'))
      fetchQueue()
    } finally {
      setOpeningId(null)
    }
  }

  // #3876: confirm submits token + row-level decisions; stale token 409/40904
  // closes the dialog and refreshes the queue.
  const handleConfirm = async (payload) => {
    if (!approving?.batch_id) return
    setSubmitting(true)
    try {
      const resp = await faceReviewApi.review(approving.batch_id, payload)
      if (resp.code === 20000) {
        message.success('审核已提交')
        setApproving(null)
        fetchQueue()
      } else if (resp.code === 40904) {
        message.error(staleSessionMessage)
        setApproving(null)
        fetchQueue()
      } else {
        message.error(resp.message || '操作失败')
      }
    } catch (error) {
      const code = errorCodeOf(error)
      if (code === 40904) {
        message.error(staleSessionMessage)
        setApproving(null)
        fetchQueue()
      } else {
        message.error(errorMessageOf(error, '操作失败'))
      }
    } finally {
      setSubmitting(false)
    }
  }

  const columns = [
    {
      // #3560/#3603: 最左唯一「认证对象」纯文本列（不用 Tag/不加多余标签）：
      // 身份证显示「身份证」；第二证件显示用户所选类型（历史空类型显示兼容文案）。
      title: '认证对象',
      key: 'review_target',
      render: (_, record) => (
        <Text data-testid="queue-review-target">
          {reviewTargetLabel(record)}
        </Text>
      ),
    },
    {
      title: '用户',
      dataIndex: 'user_name',
      key: 'user_name',
      render: (name, record) => (
        <Space direction="vertical" size={0}>
          <Text strong>{name || '-'}</Text>
          <Text type="secondary" style={{ fontSize: 12 }}>{record.user_id}</Text>
        </Space>
      ),
    },
    {
      title: '证件照片',
      key: 'id_photos',
      render: (_, record) => (
        <Space data-testid="queue-id-photos">
          {(record.id_photos || []).map((url, i) => (
            <Image key={i} src={url} width={48} height={48} style={{ objectFit: 'cover', borderRadius: 4 }} />
          ))}
          {(record.id_photos || []).length === 0 && <Text type="secondary">无</Text>}
        </Space>
      ),
    },
    {
      title: '自拍照',
      key: 'selfie_photos',
      render: (_, record) => {
        if (record.kind === 'second_doc') return <Text type="secondary">不适用</Text>
        const photos = (record.selfie_urls || []).filter((u) => !/\.(mp4|mov|webm)(\?|$)/i.test(u))
        return (
          <Space>
            {photos.map((url, i) => (
              <Image key={i} src={url} width={48} height={48} style={{ objectFit: 'cover', borderRadius: 4 }} />
            ))}
            {photos.length === 0 && <Text type="secondary">无</Text>}
          </Space>
        )
      },
    },
    {
      title: '自拍视频',
      key: 'selfie_videos',
      render: (_, record) => {
        if (record.kind === 'second_doc') return <Text type="secondary">不适用</Text>
        const videos = (record.selfie_urls || []).filter((u) => /\.(mp4|mov|webm)(\?|$)/i.test(u))
        return (
          <Space direction="vertical" size={4}>
            {/* #1921: 96×64 缩略，点击弹出大窗播放（证件照/自拍照为 antd Image，自带点击放大预览） */}
            {videos.map((url, i) => (
              <video
                key={i}
                src={url}
                muted
                preload="metadata"
                onClick={() => setPreviewVideo(url)}
                style={{ width: 96, height: 64, borderRadius: 4, background: '#f4f4f5', cursor: 'pointer', objectFit: 'cover' }}
              />
            ))}
            {videos.length === 0 && <Text type="secondary">无</Text>}
          </Space>
        )
      },
    },
    {
      title: '提交时间',
      dataIndex: 'submitted_at',
      key: 'submitted_at',
      render: (v) => v ? formatBeijingDateTimeShort(v) : '-',
    },
    {
      title: '操作',
      key: 'action',
      render: (_, record) => {
        // #3825: 第一证件未审核通过时，第二证件行不渲染「开始审核」按钮，仅显示等待文案
        // （严格 === false，兼容既有 mock 缺字段时保持既有行为）。
        if (record.kind === 'second_doc' && record.first_doc_approved === false) {
          return (
            <Text data-testid="second-doc-waiting-first-doc" type="secondary">
              等待身份证照审核结果
            </Text>
          )
        }
        return (
          <Button
            size="small"
            type="primary"
            data-testid="queue-start-review"
            loading={openingId === record.batch_id}
            onClick={() => handleStartReview(record)}
          >
            开始审核
          </Button>
        )
      },
    },
  ]

  // #2242: 历史列表列；#3298: 增加姓名一致性 / 确认时间 / 驳回类型。
  const historyColumns = [
    {
      title: '审核时间',
      dataIndex: 'reviewed_at',
      key: 'reviewed_at',
      width: 170,
      render: (v) => (v ? formatBeijingDateTimeShort(v) : '-'),
    },
    {
      title: '实名姓名 / 用户',
      key: 'real_name',
      render: (_, r) => (
        <Space direction="vertical" size={0}>
          <Text strong>{r.real_name || '-'}</Text>
          <Text type="secondary" style={{ fontSize: 12 }}>{r.user_name || r.user_id}</Text>
        </Space>
      ),
    },
    {
      title: '批次',
      dataIndex: 'kind',
      key: 'kind',
      width: 120,
      render: (k) => (
        <Tag color={k === 'second_doc' ? 'blue' : k === 'identity' ? 'purple' : undefined}>
          {faceReviewKindLabel(k)}
        </Tag>
      ),
    },
    {
      title: '结果',
      dataIndex: 'result',
      key: 'result',
      width: 90,
      render: (v) => (v === 'approve' ? <Tag color="green">通过</Tag> : <Tag color="red">驳回</Tag>),
    },
    {
      title: '姓名一致性',
      key: 'name_consistency',
      width: 120,
      render: (_, r) => (
        r.name_checked
          ? <Tag color="green">{nameConsistencyLabel(r)}</Tag>
          : <Text type="secondary">{nameConsistencyLabel(r)}</Text>
      ),
    },
    {
      title: '确认时间',
      dataIndex: 'name_checked_at',
      key: 'name_checked_at',
      width: 170,
      render: (v) => (v ? formatBeijingDateTimeShort(v) : '-'),
    },
    {
      title: '驳回类型',
      dataIndex: 'reject_code',
      key: 'reject_code',
      width: 150,
      render: (v, r) => (v ? rejectCodeLabel(v, r.kind) : '-'),
    },
    {
      title: '驳回原因',
      dataIndex: 'reject_reason',
      key: 'reject_reason',
      render: (v) => v || '-',
    },
    {
      title: '审核人',
      dataIndex: 'reviewed_by',
      key: 'reviewed_by',
      width: 140,
      render: (v) => v || '-',
    },
    {
      title: '操作',
      key: 'action',
      width: 100,
      render: (_, r) => <Button type="link" size="small" onClick={() => setHistoryDetail(r)}>查看详情</Button>,
    },
  ]

  return (
    <Card
      title="实名核身审核"
      extra={
        <Space>
          {filterUserId && (
            <Tag closable onClose={() => { searchParams.delete('user_id'); setSearchParams(searchParams) }}>
              按用户筛选：{filterUserId.slice(0, 8)}…
            </Tag>
          )}
          <Button size="small" onClick={fetchQueue}>刷新</Button>
        </Space>
      }
    >
      <Tabs
        activeKey={activeTab}
        onChange={setActiveTab}
        items={[
          {
            key: 'queue',
            label: total ? `待审核（${total}）` : '待审核',
            children: (
              <Table
                rowKey="batch_id"
                columns={columns}
                dataSource={list}
                loading={loading}
                pagination={{
                  current: page, pageSize, total, showSizeChanger: true,
                  showTotal: (t) => `共 ${t} 条`,
                  onChange: (p, ps) => { setPage(p); setPageSize(ps) },
                }}
                locale={{ emptyText: '暂无待审核批次' }}
              />
            ),
          },
          {
            key: 'history',
            label: '审核历史',
            children: (
              <>
                <Space style={{ marginBottom: 12 }} wrap>
                  <Input.Search
                    allowClear
                    placeholder="按实名姓名搜索"
                    style={{ width: 220 }}
                    onSearch={(v) => { setHistoryPage(1); setHistoryName((v || '').trim()) }}
                    onChange={(e) => {
                      // #2242 审计修复：清空时立即重置并重查（allowClear 不触发 onSearch）
                      if (!e.target.value) { setHistoryPage(1); setHistoryName('') }
                    }}
                  />
                  <Select
                    allowClear
                    placeholder="结果"
                    style={{ width: 120 }}
                    value={historyAction || undefined}
                    onChange={(v) => { setHistoryPage(1); setHistoryAction(v || '') }}
                    options={[{ value: 'approve', label: '通过' }, { value: 'reject', label: '驳回' }]}
                  />
                  {/* #3298: 结构化驳回类型筛选（码表来自 util，与后端 validRejectCode 一致） */}
                  <Select
                    allowClear
                    placeholder="驳回类型"
                    style={{ width: 200 }}
                    value={historyRejectCode || undefined}
                    onChange={(v) => { setHistoryPage(1); setHistoryRejectCode(v || '') }}
                    options={REJECT_CODE_OPTIONS}
                  />
                  <Button size="small" onClick={fetchHistory}>刷新</Button>
                </Space>
                <Table
                  rowKey="batch_id"
                  size="small"
                  columns={historyColumns}
                  dataSource={historyList}
                  loading={historyLoading}
                  pagination={{
                    current: historyPage, pageSize: historyPageSize, total: historyTotal,
                    showSizeChanger: true, showTotal: (t) => `共 ${t} 条`,
                    onChange: (p, ps) => { setHistoryPage(p); setHistoryPageSize(ps) },
                  }}
                  locale={{ emptyText: '暂无审核历史' }}
                />
              </>
            ),
          },
        ]}
      />
      {/* #3876: merged row-level review dialog with token CAS */}
      <FaceReviewReviewModal
        open={!!approving}
        record={approving}
        submitting={submitting}
        onConfirm={handleConfirm}
        onCancel={() => setApproving(null)}
      />

      {/* #1921: 自拍视频大窗播放 */}
      <Modal
        open={!!previewVideo}
        title="自拍视频预览"
        footer={null}
        width={720}
        onCancel={() => setPreviewVideo(null)}
        destroyOnClose
      >
        {previewVideo && (
          <video
            src={previewVideo}
            controls
            autoPlay
            style={{ width: '100%', maxHeight: '70vh', borderRadius: 8, background: '#000' }}
          />
        )}
      </Modal>
      {/* #2242: 历史详情（审批快照）；#3298: 增加姓名一致性 / 确认时间 / 驳回类型 */}
      <Modal
        title="审核详情"
        open={!!historyDetail}
        onCancel={() => setHistoryDetail(null)}
        footer={null}
        width={560}
      >
        {historyDetail && (
          <Space direction="vertical" size={6} style={{ width: '100%' }}>
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>审核结果</Text>
              {historyDetail.result === 'approve' ? <Tag color="green">通过</Tag> : <Tag color="red">驳回</Tag>}</Space>
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>实名姓名</Text><Text strong>{historyDetail.real_name || '-'}</Text></Space>
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>身份证号</Text><Text strong>{historyDetail.id_card_no_masked || '-'}</Text></Space>
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>有效期</Text><Text>{historyDetail.id_card_expire || '-'}</Text></Space>
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>签发机关</Text><Text>{historyDetail.id_card_authority || '-'}</Text></Space>
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>住址</Text><Text>{historyDetail.id_card_address || '-'}</Text></Space>
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>姓名一致性</Text><Text>{nameConsistencyLabel(historyDetail)}</Text></Space>
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>确认时间</Text><Text>{historyDetail.name_checked_at ? formatBeijingDateTimeShort(historyDetail.name_checked_at) : '-'}</Text></Space>
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>驳回类型</Text><Text>{historyDetail.reject_code ? rejectCodeLabel(historyDetail.reject_code, historyDetail.kind) : '-'}</Text></Space>
            {(historyDetail.kind === 'second_doc' || historyDetail.second_doc_type) && (
              /* #3562: 第二证件类型为现行字段；历史快照空值只读兼容显示未指定 */
              historyDetail.second_doc_type ? (
                <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>第二证件类型</Text><Text data-testid="history-second-doc-type">{secondDocTypeLabel(historyDetail.second_doc_type)}</Text></Space>
              ) : (
                <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>第二证件类型</Text><Text data-testid="history-second-doc-type-unset">{secondDocTypeLabel('')}</Text></Space>
              )
            )}
            {historyDetail.reject_reason && (
              <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>驳回原因</Text><Text>{historyDetail.reject_reason}</Text></Space>
            )}
            {historyDetail.primary_decision && (
              <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>身份证行</Text><Text>{historyDetail.primary_decision === 'accepted' ? '接受' : historyDetail.primary_decision === 'rejected' ? '拒绝' : historyDetail.primary_decision}</Text></Space>
            )}
            {historyDetail.second_doc_decision && (
              <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>第二证件行</Text><Text data-testid="history-second-doc-decision">{historyDetail.second_doc_decision === 'accepted' ? '接受' : historyDetail.second_doc_decision === 'retained' ? '保留' : historyDetail.second_doc_decision === 'rejected' ? '拒绝' : historyDetail.second_doc_decision}</Text></Space>
            )}
            {historyDetail.primary_reject_code && (
              <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>身份证拒绝类型</Text><Text>{rejectCodeLabel(historyDetail.primary_reject_code, 'registration')}</Text></Space>
            )}
            {historyDetail.second_doc_reject_code && (
              <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>第二证件拒绝类型</Text><Text>{rejectCodeLabel(historyDetail.second_doc_reject_code, 'second_doc')}</Text></Space>
            )}
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>审核时间</Text><Text>{historyDetail.reviewed_at ? formatBeijingDateTimeShort(historyDetail.reviewed_at) : '-'}</Text></Space>
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>审核人</Text><Text>{historyDetail.reviewed_by || '-'}</Text></Space>
          </Space>
        )}
      </Modal>
    </Card>
  )
}
