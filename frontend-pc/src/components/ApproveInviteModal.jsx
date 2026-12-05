// #3122：商户管理员「审批并创建成员」弹窗。
//
// 语义（#3122 Owner 决策 / Decision Lock D1）：网点管理员提交的**结构化**申请
// （`request_payload` 非空）审批通过即建号——复用后端 `addMembersCore`（IAM 建号 +
// 本地 users + site_members + 角色模板）；`request_payload` 为空的存量申请仍走旧的
// 「同意 → 发邀请」确认框，由调用方（InviteManagement）区分。
//
// 本弹窗只读展示申请字段（姓名 / 登录名 / 邮箱 / 手机号 / 职位 / 简介 / 角色 / 备注 /
// 提交网点 / 提交人 / 时间），密码模式复用共享件 PasswordSettingFields（默认自动生成 +
// 首次登录强制改密，D2）。初始密码由后端一次性返回，调用方用 InitialPasswordModal 展示。
import { useState } from 'react'
import { Alert, Descriptions, Form, Modal, message, Typography } from 'antd'
import PasswordSettingFields from './PasswordSettingFields'
import { invitesApi } from '../services/api'
import { userFacingErrorMessage } from '../services/apiError'
import { formatBeijingDate } from '../utils/date'

const ROLE_LABEL = {
  site_admin: '网点管理员',
  site_member: '网点员工',
}

/** 审批按钮文案（R6 断言 `UI_APPROVE_OK_TEXT_OK`）。 */
export const APPROVE_OK_TEXT = '同意并创建'

export default function ApproveInviteModal({ open, invite, onClose, onApproved }) {
  const [form] = Form.useForm()
  const [submitting, setSubmitting] = useState(false)
  const [autoGenerate, setAutoGenerate] = useState(true)
  const [forcePasswordChange, setForcePasswordChange] = useState(true)

  const payload = (invite && invite.request_payload) || {}

  const reset = () => {
    form.resetFields()
    setAutoGenerate(true)
    setForcePasswordChange(true)
  }

  const handleCancel = () => {
    reset()
    if (onClose) onClose()
  }

  const handleOk = async () => {
    if (!invite) return
    let values = {}
    if (!autoGenerate) {
      try {
        values = await form.validateFields()
      } catch {
        return // 密码强度校验失败由 PasswordSettingFields 自身展示
      }
    }
    setSubmitting(true)
    try {
      const body = {
        auto_generate: autoGenerate,
        force_password_change: forcePasswordChange,
      }
      if (!autoGenerate) body.password = (values.password || '').trim()
      const resp = await invitesApi.approve(invite.id, body)
      if (resp && resp.code === 20000) {
        message.success('已同意并创建成员')
        reset()
        if (onApproved) onApproved(resp.data || {})
        if (onClose) onClose()
        return
      }
      message.error((resp && resp.message) || '操作失败')
    } catch (error) {
      message.error(userFacingErrorMessage(error, '操作失败'))
    } finally {
      setSubmitting(false)
    }
  }

  return (
    <Modal
      title="审批并创建成员"
      open={open}
      onCancel={handleCancel}
      onOk={handleOk}
      okText={APPROVE_OK_TEXT}
      cancelText="取消"
      confirmLoading={submitting}
      width={640}
      destroyOnClose
    >
      <Alert
        type="info"
        showIcon
        className="mb-3"
        message="同意后系统将按以下信息直接创建成员账号，并把初始密码一次性展示给你。"
      />
      <Descriptions column={2} size="small" bordered>
        <Descriptions.Item label="姓名">{payload.name || '-'}</Descriptions.Item>
        <Descriptions.Item label="登录名">{payload.username || '-'}</Descriptions.Item>
        <Descriptions.Item label="邮箱">{payload.email || '-'}</Descriptions.Item>
        <Descriptions.Item label="手机号">{payload.phone || '-'}</Descriptions.Item>
        <Descriptions.Item label="职位">{payload.position || '-'}</Descriptions.Item>
        <Descriptions.Item label="角色">{ROLE_LABEL[payload.role || invite?.role] || payload.role || invite?.role || '-'}</Descriptions.Item>
        <Descriptions.Item label="提交网点" span={2}>{invite?.site_name || '-'}</Descriptions.Item>
        <Descriptions.Item label="提交人" span={2}>{invite?.requested_by_name || '-'}</Descriptions.Item>
        <Descriptions.Item label="提交时间" span={2}>{invite?.created_at ? formatBeijingDate(invite.created_at) : '-'}</Descriptions.Item>
        <Descriptions.Item label="简介" span={2}>
          {payload.bio ? (
            <Typography.Text>{String(payload.bio).replace(/<[^>]*>/g, ' ').trim() || '-'}</Typography.Text>
          ) : (
            '-'
          )}
        </Descriptions.Item>
        <Descriptions.Item label="备注" span={2}>{payload.note || invite?.request_note || '-'}</Descriptions.Item>
      </Descriptions>
      <Form form={form} layout="vertical" style={{ marginTop: 16 }}>
        <PasswordSettingFields
          autoGenerate={autoGenerate}
          forcePasswordChange={forcePasswordChange}
          onAutoGenerateChange={setAutoGenerate}
          onForcePasswordChangeChange={setForcePasswordChange}
        />
      </Form>
    </Modal>
  )
}
