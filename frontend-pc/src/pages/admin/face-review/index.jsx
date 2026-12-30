// 实名核身人工审核队列（#1793 T5）
// 权限：平台员工/系统管理员（SysPermUserUpdate = bit 18）
// 列表：pending 批次 + 用户证件照三张 + 自拍图/视频 → 通过/驳回
// 字段边界：仅展示审核所需（姓名 + 证件照 + 自拍），不展示身份证号明文
// #3298：通过必须显式确认「姓名与身份证一致」（证件照对照 + 勾选，默认不勾选）；
//        姓名不一致只能驳回，并从 5 类结构化原因中选择。
import { useState, useCallback, useEffect } from 'react'
import { useSearchParams } from 'react-router-dom'
import { Table, Card, Button, Space, Tag, Image, Modal, Input, Select, Tabs, message, Typography } from 'antd'
import { CheckCircleOutlined, CloseCircleOutlined } from '@ant-design/icons'
import { faceReviewApi } from '../../../services/api'
import { formatBeijingDateTimeShort } from '../../../utils/date'
import { userFacingErrorMessage } from '../../../services/apiError';
import { REJECT_CODE_OPTIONS, nameConsistencyLabel, rejectCodeLabel, secondDocTargetLabel, secondDocTypeLabel } from '../../../utils/faceReviewCheck'
import { faceReviewKindLabel } from '../../../utils/faceReviewKind'
import { FaceReviewApproveModal, FaceReviewRejectModal } from '../../../components/FaceReviewModals'

const { Text } = Typography

export default function FaceReviewPage() {
  const [searchParams, setSearchParams] = useSearchParams()
  const filterUserId = searchParams.get('user_id') || ''
  const [list, setList] = useState([])
  const [loading, setLoading] = useState(false)
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(20)
  const [total, setTotal] = useState(0)
  const [reviewing, setReviewing] = useState(null) // 当前驳回的 batch record
  // #1807/#1822: 通过弹窗两态——未采录时员工录入 5 项实名信息（根据证件照核对）；
  // 已采录（id_info_collected=true）时仅展示只读摘要做证/人核验。
  // #3298: 表单状态与确认门收敛到 FaceReviewApproveModal（载荷由 util 唯一生成）。
  const [approving, setApproving] = useState(null) // 当前通过的 batch record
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

  // #3298: 载荷由 FaceReviewApproveModal 经 util 生成，页面只负责提交与刷新。
  // #1822: 已采录用户不带身份证字段（防覆盖已存实名）；#3162: 第二证件复审只置认证态。
  const handleApprove = async (payload) => {
    if (!approving?.batch_id) return
    setSubmitting(true)
    try {
      const resp = await faceReviewApi.review(approving.batch_id, payload)
      if (resp.code === 20000) {
        message.success('已通过')
        setApproving(null)
        fetchQueue()
      } else {
        message.error(resp.message || '操作失败')
      }
    } catch (error) {
      message.error(userFacingErrorMessage(error, '操作失败'))
    } finally {
      setSubmitting(false)
    }
  }

  const handleReject = async (payload) => {
    if (!reviewing?.batch_id) return
    setSubmitting(true)
    try {
      const resp = await faceReviewApi.review(reviewing.batch_id, payload)
      if (resp.code === 20000) {
        message.success('已驳回')
        setReviewing(null)
        fetchQueue()
      } else {
        message.error(resp.message || '操作失败')
      }
    } catch (error) {
      message.error(userFacingErrorMessage(error, '操作失败'))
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
          {faceReviewKindLabel(record.kind) === '第二证件复审'
            ? secondDocTargetLabel(record.id_photo_other_type)
            : '身份证'}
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
        // #3825: 第一证件未审核通过时，第二证件行不渲染通过/驳回按钮，仅显示等待文案
        // （严格 === false，兼容既有 mock 缺字段时保持既有行为）。
        if (record.kind === 'second_doc' && record.first_doc_approved === false) {
          return (
            <Text data-testid="second-doc-waiting-first-doc" type="secondary">
              等待身份证照审核结果
            </Text>
          )
        }
        return (
          <Space>
            <Button
              size="small"
              type="primary"
              icon={<CheckCircleOutlined />}
              onClick={() => setApproving(record)}
            >
              通过
            </Button>
            <Button
              size="small"
              danger
              icon={<CloseCircleOutlined />}
              onClick={() => setReviewing(record)}
            >
              驳回
            </Button>
          </Space>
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
      {/* #3298: 通过弹窗（证件照对照 + 强制姓名一致确认 + 载荷由 util 生成） */}
      <FaceReviewApproveModal
        open={!!approving}
        record={approving}
        submitting={submitting}
        onSubmit={handleApprove}
        onCancel={() => setApproving(null)}
      />
      {/* #3298: 驳回弹窗（结构化类型 + 原因） */}
      <FaceReviewRejectModal
        open={!!reviewing}
        record={reviewing}
        submitting={submitting}
        onSubmit={handleReject}
        onCancel={() => setReviewing(null)}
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
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>审核时间</Text><Text>{historyDetail.reviewed_at ? formatBeijingDateTimeShort(historyDetail.reviewed_at) : '-'}</Text></Space>
            <Space><Text type="secondary" style={{ width: 110, display: 'inline-block' }}>审核人</Text><Text>{historyDetail.reviewed_by || '-'}</Text></Space>
          </Space>
        )}
      </Modal>
    </Card>
  )
}
