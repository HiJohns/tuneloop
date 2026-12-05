import { useCallback, useEffect, useState } from 'react'
import { Card, Table, Button, Space, Tag, message, Modal, Input, Select, Typography } from 'antd'
import { ReloadOutlined } from '@ant-design/icons'
import { invitesApi } from '../services/api'
import { formatBeijingDate } from '../utils/date'
import { userFacingErrorMessage } from '../services/apiError';
import ApproveInviteModal from '../components/ApproveInviteModal'
import InitialPasswordModal from '../components/InitialPasswordModal'

// #2114 邀请管理（子页）：网点管理员的加入申请 → 商户管理员审批。
const STATUS_META = {
  pending_approval: { color: 'orange', text: '待审批' },
  pending: { color: 'blue', text: '等待中' },
  accepted: { color: 'green', text: '已接受' },
  rejected: { color: 'red', text: '已拒绝' },
  expired: { color: 'default', text: '已过期' },
  cancelled: { color: 'default', text: '已取消' },
}

const KIND_LABEL = {
  site_member: '网点成员',
  merchant_member: '商户成员',
  merchant_staff: '商户直属员工',
  platform_staff: '平台员工',
}

const ROLE_LABEL = {
  site_admin: '网点管理员',
  site_member: '网点员工',
  member: '商户成员',
  merchant_staff: '商户直属员工',
  repair_technician: '维修师傅',
}

export default function InviteManagement() {
  const [list, setList] = useState([])
  const [loading, setLoading] = useState(false)
  // #2157：服务端分页
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(20)
  const [total, setTotal] = useState(0)
  const [status, setStatus] = useState(undefined)
  const [rejectTarget, setRejectTarget] = useState(null)
  const [rejectReason, setRejectReason] = useState('')
  const [submitting, setSubmitting] = useState(false)
  // #3122：结构化申请走「审批并创建成员」弹窗；初始密码一次性展示。
  const [approveTarget, setApproveTarget] = useState(null)
  const [initialPasswords, setInitialPasswords] = useState([])
  const [passwordModalOpen, setPasswordModalOpen] = useState(false)

  const fetchList = useCallback(async () => {
    setLoading(true)
    try {
      const resp = await invitesApi.list({ ...(status ? { status } : {}), page, page_size: pageSize })
      if (resp.code === 20000) {
        setList(resp.data?.invites || [])
        setTotal(resp.data?.total || 0)
      } else {
        message.error(resp.message || '加载邀请列表失败')
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '加载邀请列表失败'))
    } finally {
      setLoading(false)
    }
  }, [status, page, pageSize])

  useEffect(() => {
    fetchList()
  }, [fetchList])

  // #3122：结构化申请（request_payload 非空）→ 打开「审批并创建成员」弹窗（审批即建号）；
  // 存量申请（无 request_payload）→ 保持旧的「同意后发出邀请」确认框。
  const handleApprove = (record) => {
    if (record.request_payload) {
      setApproveTarget(record)
      return
    }
    Modal.confirm({
      title: '同意该加入申请？',
      content: `将向 ${record.invitee_name || record.invitee_identifier} 发出加入邀请，待其本人接受后生效。`,
      okText: '同意',
      cancelText: '取消',
      onOk: async () => {
        try {
          const resp = await invitesApi.approve(record.id)
          if (resp.code === 20000) {
            message.success('已同意，邀请已发出')
            fetchList()
          } else {
            message.error(resp.message || '操作失败')
          }
        } catch (err) {
          message.error(userFacingErrorMessage(err, '操作失败'))
        }
      },
    })
  }

  // 审批即建号成功：一次性展示初始密码（不落盘、不写 localStorage）。
  const handleApproved = (data) => {
    const passwords = (data.initial_passwords || []).map((p) => ({
      identifier: p.identifier || p.username || p.email || '',
      password: p.password,
    }))
    fetchList()
    if (passwords.length > 0) {
      setInitialPasswords(passwords)
      setPasswordModalOpen(true)
    }
    if (data.role_errors && data.role_errors.length > 0) {
      message.warning('成员已创建，但部分角色权限分配失败。')
    }
  }

  const openReject = (record) => {
    setRejectTarget(record)
    setRejectReason('')
  }

  const handleReject = async () => {
    setSubmitting(true)
    try {
      const resp = await invitesApi.reject(rejectTarget.id, rejectReason)
      if (resp.code === 20000) {
        message.success('已拒绝该申请')
        setRejectTarget(null)
        fetchList()
      } else {
        message.error(resp.message || '操作失败')
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '操作失败'))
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
      render: (v, record) => v || (record.kind === 'platform_staff' ? '平台' : '商户直属'),
    },
    {
      title: '对象',
      key: 'invitee',
      render: (_, record) => (
        <div>
          <div>{record.invitee_name || '-'}</div>
          <Typography.Text type="secondary" style={{ fontSize: 12 }}>{record.invitee_identifier || '-'}</Typography.Text>
        </div>
      ),
    },
    {
      title: '类型 / 职位',
      key: 'kind',
      width: 160,
      render: (_, record) => (
        <Space direction="vertical" size={0}>
          <span>{KIND_LABEL[record.kind] || record.kind}</span>
          <Typography.Text type="secondary" style={{ fontSize: 12 }}>
            {ROLE_LABEL[record.role] || record.role}
          </Typography.Text>
        </Space>
      ),
    },
    {
      title: '时间',
      dataIndex: 'created_at',
      key: 'created_at',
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
      width: 160,
      render: (_, record) => {
        if (record.status !== 'pending_approval') {
          return record.status === 'rejected' && record.reject_reason
            ? <Typography.Text type="secondary" style={{ fontSize: 12 }}>{record.reject_reason}</Typography.Text>
            : <span style={{ color: '#bbb' }}>—</span>
        }
        return (
          <Space>
            <Button type="link" size="small" onClick={() => handleApprove(record)}>同意</Button>
            <Button type="link" size="small" danger onClick={() => openReject(record)}>拒绝</Button>
          </Space>
        )
      },
    },
  ]

  return (
    <div className="p-6">
      <Card
        title="邀请管理"
        extra={
          <Space>
            <Select
              placeholder="全部状态"
              allowClear
              style={{ width: 140 }}
              value={status}
              onChange={(v) => { setStatus(v); setPage(1); }}
              options={[
                { value: 'pending_approval', label: '待审批' },
                { value: 'pending', label: '等待中' },
                { value: 'accepted', label: '已接受' },
                { value: 'rejected', label: '已拒绝' },
              ]}
            />
            <Button icon={<ReloadOutlined />} onClick={fetchList}>刷新</Button>
          </Space>
        }
      >
        <Table
          columns={columns}
          dataSource={list}
          loading={loading}
          rowKey="id"
          pagination={{
            current: page, pageSize, total, showSizeChanger: true,
            showTotal: (t) => `共 ${t} 条`,
            onChange: (p, ps) => { setPage(p); setPageSize(ps); },
          }}
          locale={{ emptyText: '暂无邀请记录' }}
        />
      </Card>

      <ApproveInviteModal
        open={!!approveTarget}
        invite={approveTarget}
        onClose={() => setApproveTarget(null)}
        onApproved={handleApproved}
      />

      <InitialPasswordModal
        open={passwordModalOpen}
        title="已创建 · 初始密码仅显示一次"
        passwords={initialPasswords}
        onClose={() => { setPasswordModalOpen(false); setInitialPasswords([]) }}
      />

      <Modal
        title="拒绝加入申请"
        open={!!rejectTarget}
        onCancel={() => setRejectTarget(null)}
        onOk={handleReject}
        okText="确认拒绝"
        okButtonProps={{ danger: true, loading: submitting }}
        cancelText="取消"
      >
        <p style={{ color: '#666' }}>
          拒绝 {rejectTarget?.invitee_name || rejectTarget?.invitee_identifier} 的加入申请。
        </p>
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
