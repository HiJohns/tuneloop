import { useCallback, useEffect, useState } from 'react'
import { Alert, Button, Input, Modal, Select, Space, Spin, Table, Tag, Typography, message } from 'antd'
import { transferApi } from '../services/api'
import { userFacingErrorMessage } from '../services/apiError'
import { formatBeijingDate } from '../utils/date'

// #3623 网点成员转出申请审批（商户管理员）：列表 → 详情（当前全部关联身份 + 批准结果预告）→ 同意/拒绝。
const STATUS_META = {
  pending: { color: 'orange', text: '待审批' },
  approved: { color: 'green', text: '已通过' },
  rejected: { color: 'red', text: '已拒绝' },
}

export default function MemberTransferApproval() {
  const [list, setList] = useState([])
  const [loading, setLoading] = useState(false)
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(20)
  const [total, setTotal] = useState(0)
  const [status, setStatus] = useState('pending')
  const [detailOpen, setDetailOpen] = useState(false)
  const [detailLoading, setDetailLoading] = useState(false)
  const [detail, setDetail] = useState(null)
  const [rejectOpen, setRejectOpen] = useState(false)
  const [rejectReason, setRejectReason] = useState('')
  const [submitting, setSubmitting] = useState(false)

  const fetchList = useCallback(async () => {
    setLoading(true)
    try {
      const resp = await transferApi.list({ ...(status ? { status } : {}), page, page_size: pageSize })
      if (resp.code === 20000) {
        setList(resp.data?.list || [])
        setTotal(resp.data?.total || 0)
      } else {
        message.error(resp.message || '加载转出申请失败')
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '加载转出申请失败'))
    } finally {
      setLoading(false)
    }
  }, [status, page, pageSize])

  useEffect(() => {
    fetchList()
  }, [fetchList])

  const openDetail = async (record) => {
    setDetail(null)
    setDetailOpen(true)
    setDetailLoading(true)
    try {
      const resp = await transferApi.detail(record.id)
      if (resp.code === 20000) {
        setDetail(resp.data)
      } else {
        message.error(resp.message || '加载申请详情失败')
        setDetailOpen(false)
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '加载申请详情失败'))
      setDetailOpen(false)
    } finally {
      setDetailLoading(false)
    }
  }

  const handleApprove = () => {
    if (!detail) return
    Modal.confirm({
      title: '同意该转出申请？',
      content: detail.predicted_outcome_text,
      okText: '确认同意转出',
      cancelText: '取消',
      onOk: async () => {
        setSubmitting(true)
        try {
          const resp = await transferApi.approve(detail.id)
          if (resp.code === 20000) {
            message.success('已同意转出申请')
            setDetailOpen(false)
            fetchList()
          } else {
            message.error(resp.message || '审批失败')
          }
        } catch (err) {
          message.error(userFacingErrorMessage(err, '审批失败'))
        } finally {
          setSubmitting(false)
        }
      },
    })
  }

  const openReject = () => {
    setRejectReason('')
    setRejectOpen(true)
  }

  const handleReject = async () => {
    if (!detail) return
    setSubmitting(true)
    try {
      const resp = await transferApi.reject(detail.id, rejectReason)
      if (resp.code === 20000) {
        message.success('已拒绝该转出申请')
        setRejectOpen(false)
        setDetailOpen(false)
        fetchList()
      } else {
        message.error(resp.message || '拒绝失败')
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '拒绝失败'))
    } finally {
      setSubmitting(false)
    }
  }

  const columns = [
    {
      title: '提交网点',
      dataIndex: 'site_name',
      key: 'site_name',
      width: 160,
    },
    {
      title: '对象',
      key: 'user',
      render: (_, record) => (
        <div>
          <div>{record.user_name || '-'}</div>
          <Typography.Text type="secondary" style={{ fontSize: 12 }}>
            {[record.user_phone, record.user_email].filter(Boolean).join(' / ') || '-'}
          </Typography.Text>
        </div>
      ),
    },
    {
      title: '申请人',
      dataIndex: 'requested_by_name',
      key: 'requested_by_name',
      width: 120,
    },
    {
      title: '申请时间',
      dataIndex: 'requested_at',
      key: 'requested_at',
      width: 160,
      render: (v) => formatBeijingDate(v),
    },
    {
      title: '状态',
      dataIndex: 'status',
      key: 'status',
      width: 100,
      render: (v) => {
        const meta = STATUS_META[v] || { color: 'default', text: v }
        return <Tag color={meta.color}>{meta.text}</Tag>
      },
    },
    {
      title: '操作',
      key: 'actions',
      width: 100,
      render: (_, record) => (
        <Button type="link" size="small" onClick={() => openDetail(record)}>
          {record.status === 'pending' ? '审批' : '查看'}
        </Button>
      ),
    },
  ]

  const identities = Array.isArray(detail?.identities) ? detail.identities : []

  return (
    <div>
      <div style={{ marginBottom: 12, display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
        <Select
          style={{ width: 140 }}
          value={status}
          onChange={(v) => { setStatus(v || ''); setPage(1) }}
          options={[
            { value: 'pending', label: '待审批' },
            { value: 'approved', label: '已通过' },
            { value: 'rejected', label: '已拒绝' },
          ]}
        />
        <Button onClick={fetchList}>刷新</Button>
      </div>

      <Table
        columns={columns}
        dataSource={list}
        loading={loading}
        rowKey="id"
        pagination={{
          current: page,
          pageSize,
          total,
          showSizeChanger: true,
          showTotal: (t) => `共 ${t} 条`,
          onChange: (p, ps) => { setPage(p); setPageSize(ps) },
        }}
        locale={{ emptyText: '暂无转出申请' }}
      />

      <Modal
        title="转出申请详情"
        open={detailOpen}
        onCancel={() => setDetailOpen(false)}
        width={640}
        footer={detail ? [
          <Button key="reject" danger onClick={openReject} disabled={submitting}>拒绝</Button>,
          <Button key="approve" type="primary" onClick={handleApprove} disabled={detail.stale || submitting} loading={submitting}>
            同意转出
          </Button>,
          <Button key="close" onClick={() => setDetailOpen(false)}>关闭</Button>,
        ] : null}
      >
        <Spin spinning={detailLoading}>
        {detail ? (
          <Space direction="vertical" size={12} style={{ width: '100%' }}>
            <div><strong>申请网点：</strong>{detail.site_name || '-'}</div>
            <div>
              <strong>目标成员：</strong>{detail.user_name || '-'}
              {(detail.user_phone || detail.user_email) && (
                <Typography.Text type="secondary">
                  {' '}（{[detail.user_phone, detail.user_email].filter(Boolean).join(' / ')}）
                </Typography.Text>
              )}
            </div>
            <div>
              <strong>当前关联身份（{detail.identity_count ?? identities.length}）：</strong>
              <ul style={{ margin: '6px 0 0', paddingLeft: 20 }}>
                {identities.length === 0 ? (
                  <li>无</li>
                ) : identities.map((identity, idx) => (
                  <li key={`${identity.kind}-${identity.site_id || identity.org_id || idx}-${idx}`}>
                    {identity.label}
                    {identity.site_name ? ` · ${identity.site_name}` : ''}
                    {identity.kind === 'site_member' && identity.role
                      ? ` · ${identity.role === 'site_admin' ? '网点管理员' : '网点员工'}`
                      : ''}
                  </li>
                ))}
              </ul>
            </div>
            <Alert
              type={detail.stale ? 'warning' : 'info'}
              showIcon
              message={detail.predicted_outcome_text}
            />
          </Space>
        ) : null}
        </Spin>
      </Modal>

      <Modal
        title="拒绝转出申请"
        open={rejectOpen}
        onCancel={() => setRejectOpen(false)}
        onOk={handleReject}
        okText="确认拒绝"
        okButtonProps={{ danger: true, loading: submitting }}
        cancelText="取消"
      >
        <p style={{ color: '#666' }}>拒绝后不会解除该成员身份，将通知申请人。</p>
        <Input.TextArea
          rows={3}
          placeholder="拒绝原因（选填，将通知申请人）"
          value={rejectReason}
          onChange={(e) => setRejectReason(e.target.value)}
        />
      </Modal>
    </div>
  )
}
