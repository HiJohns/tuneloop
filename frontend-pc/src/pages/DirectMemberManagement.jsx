import { useCallback, useEffect, useState } from 'react'
import { Card, Table, Button, Space, message, Modal, Input, Form, Alert, Typography } from 'antd'
import { PlusOutlined, UserAddOutlined, ReloadOutlined } from '@ant-design/icons'
import { useNavigate } from 'react-router-dom'
import { invitesApi, personnelApi } from '../services/api'
import { formatBeijingDate } from '../utils/date'
import { createIntentState } from '../utils/staffCreateIntent'
import { DEFAULT_INVITE_KIND, buildMerchantInvitePayload } from '../utils/inviteKind'
import FormConflictAlert from '../components/FormConflictAlert'
import InviteKindSelect from '../components/InviteKindSelect'
import CreateTechnicianModal from '../components/CreateTechnicianModal'
import { conflictText, isBusinessCorrectableConflict } from '../utils/formConflict'
import { userFacingErrorMessage } from '../services/apiError';

// #2114 直属成员管理（子页）：
// - 商户管理员：管理/邀请本商户直属成员（直属员工 merchant_staff / 维修师傅 repair_technician，#3276）
// - 平台管理员：邀请平台直属员工（platform_staff）
const ROLE_LABEL = {
  merchant_admin: '商户管理员',
  site_admin: '网点管理员',
  site_member: '商户直属员工',
  merchant_staff: '商户直属员工',
  repair_technician: '维修师傅',
  platform_staff: '平台员工',
}

export default function DirectMemberManagement() {
  const navigate = useNavigate()
  const businessRole = localStorage.getItem('user_business_role') || ''
  const isMerchantAdmin = businessRole === 'merchant_admin'
  const isSystemAdmin = businessRole === 'system_admin'

  const [merchant, setMerchant] = useState(null)
  const [list, setList] = useState([])
  const [loading, setLoading] = useState(false)
  const [inviteOpen, setInviteOpen] = useState(false)
  const [inviteKind, setInviteKind] = useState('merchant_staff')
  const [inviteForm] = Form.useForm()
  // #2485（沿用 #2480 D8）：业务可纠正冲突用表单内持久提示，不用 3 秒 toast。
  const [inviteConflict, setInviteConflict] = useState('')
  const [inviting, setInviting] = useState(false)
  // #2679：创建维修师对话框状态；表单/冲突/一次性密码全部由共享件
  // CreateTechnicianModal 持有（与 /staff 同一实现，禁止第二套）。
  const [techOpen, setTechOpen] = useState(false)
  // #2153：服务端分页
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(20)
  const [total, setTotal] = useState(0)

  const fetchList = useCallback(async () => {
    setLoading(true)
    try {
      const resp = await personnelApi.list({ direct: 'true', page, page_size: pageSize })
      if (resp.code === 20000) {
        setList(resp.data?.list || [])
        setTotal(resp.data?.total || 0)
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '加载直属员工失败'))
    } finally {
      setLoading(false)
    }
  }, [page, pageSize])

  useEffect(() => {
    fetchList()
    if (isMerchantAdmin) {
      invitesApi.myMerchant()
        .then((resp) => { if (resp.code === 20000) setMerchant(resp.data) })
        .catch(() => {})
    }
  }, [fetchList, isMerchantAdmin])

  const openInvite = (kind) => {
    setInviteKind(kind)
    inviteForm.resetFields()
    // #3276：商户邀请要显式选邀请身份，默认「直属员工」；平台邀请无 kind 字段。
    if (kind !== 'platform_staff') inviteForm.setFieldsValue({ kind: DEFAULT_INVITE_KIND })
    setInviteConflict('')
    setInviteOpen(true)
  }

  const handleInvite = async () => {
    try {
      const values = await inviteForm.validateFields()
      setInviting(true)
      setInviteConflict('') // #2485 D8：提交开始即清空
      let resp
      if (inviteKind === 'platform_staff') {
        resp = await invitesApi.invitePlatformStaff({ identifier: values.identifier.trim() })
      } else {
        if (!merchant?.id) {
          message.error('未获取到商户上下文，无法邀请')
          setInviting(false)
          return
        }
        resp = await invitesApi.inviteToMerchant(
          merchant.id,
          buildMerchantInvitePayload({ identifier: values.identifier, kind: values.kind }),
        )
      }
      if (resp.code === 20100) {
        message.success('邀请已发出，待对方接受')
        setInviteConflict('')
        setInviteOpen(false)
      } else if (isBusinessCorrectableConflict(resp)) {
        // #2485：已有待处理邀请/已被占用等业务冲突改为表单内持久提示。
        setInviteConflict(conflictText(resp, '邀请失败，请调整后重试'))
      } else {
        message.error(resp.message || '邀请失败')
      }
    } catch (err) {
      if (err?.errorFields) return
      message.error(userFacingErrorMessage(err, '邀请失败'))
    } finally {
      setInviting(false)
    }
  }

  const columns = [
    { title: '姓名', dataIndex: 'name', key: 'name', width: 140 },
    { title: '邮箱', dataIndex: 'email', key: 'email', ellipsis: true },
    { title: '手机号', dataIndex: 'phone', key: 'phone', width: 140 },
    {
      title: '职位',
      dataIndex: 'position',
      key: 'position',
      width: 160,
      render: (v, record) => v || ROLE_LABEL[record.role] || record.role || '-',
    },
    {
      title: '加入时间',
      dataIndex: 'created_at',
      key: 'created_at',
      width: 160,
      render: (v) => (v ? formatBeijingDate(v) : '-'),
    },
  ]

  return (
    <div className="p-6">
      <Card
        title={isSystemAdmin ? '直属成员管理 · 平台' : '直属成员管理 · 商户直属'}
        extra={
          <Space>
            <Button icon={<ReloadOutlined />} onClick={fetchList}>刷新</Button>
            {isMerchantAdmin && (
              <Button
                icon={<UserAddOutlined />}
                disabled={!merchant?.id}
                onClick={() => openInvite('merchant_staff')}
              >
                邀请直属成员
              </Button>
            )}
            {isSystemAdmin && (
              <Button icon={<UserAddOutlined />} onClick={() => openInvite('platform_staff')}>
                邀请平台员工
              </Button>
            )}
            {isMerchantAdmin && (
              <Button type="primary" icon={<PlusOutlined />} onClick={() => setTechOpen(true)}>
                创建维修师
              </Button>
            )}
            <Button icon={<PlusOutlined />} onClick={() => navigate('/staff', { state: createIntentState() })}>
              创建员工
            </Button>
          </Space>
        }
      >
        {isMerchantAdmin && (
          <Alert
            type="info"
            showIcon
            style={{ marginBottom: 16 }}
            message={`商户：${merchant?.name || '（加载中）'}`}
            description="直属成员直接归属商户（不属于任何网点）。邀请需对方在「我的 → 系统消息」接受后生效。"
          />
        )}
        <Table
          columns={columns}
          dataSource={list}
          loading={loading}
          rowKey="id"
          pagination={{
            current: page, pageSize, total, showSizeChanger: true,
            showTotal: (t) => `共 ${t} 条`,
            onChange: (p, ps) => { setPage(p); setPageSize(ps) },
          }}
          locale={{ emptyText: '暂无直属员工' }}
        />
      </Card>

      <Modal
        title={inviteKind === 'platform_staff' ? '邀请平台员工' : '邀请直属成员'}
        open={inviteOpen}
        onCancel={() => { setInviteConflict(''); setInviteOpen(false); }}
        onOk={handleInvite}
        okText="发出邀请"
        okButtonProps={{ loading: inviting }}
        cancelText="取消"
        destroyOnClose
      >
        <Alert
          type="info"
          showIcon
          style={{ marginBottom: 16 }}
          message="被邀请人需已在本平台注册"
          description={
            <Typography.Text type="secondary" style={{ fontSize: 12 }}>
              输入对方的手机号或邮箱；若尚未注册，请先让本人注册（或使用「创建员工」）。
            </Typography.Text>
          }
        />
        <FormConflictAlert text={inviteConflict} testId="direct-invite-conflict" />
        <Form form={inviteForm} layout="vertical">
          <Form.Item
            name="identifier"
            label="手机号 / 邮箱"
            rules={[{ required: true, message: '请输入被邀请人的手机号或邮箱' }]}
          >
            <Input placeholder="手机号或邮箱" autoComplete="off" />
          </Form.Item>
          {/* #3276：邀请身份 = 邀请后担任的角色（直属员工 / 维修师傅） */}
          {inviteKind !== 'platform_staff' && (
            <Form.Item
              name="kind"
              label="邀请身份"
              rules={[{ required: true, message: '请选择邀请身份' }]}
              extra="维修师傅属商户级角色（不挂靠网点）；接受邀请后与直属员工并列。"
            >
              <InviteKindSelect />
            </Form.Item>
          )}
        </Form>
      </Modal>

      {/* #2679：创建维修师对话框（/staff 与本页复用同一共享件） */}
      <CreateTechnicianModal
        open={techOpen}
        onCancel={() => setTechOpen(false)}
        onCreated={fetchList}
      />
    </div>
  )
}
