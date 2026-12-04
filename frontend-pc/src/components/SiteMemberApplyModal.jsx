// #2934：「申请加入」弹窗（网点管理员唯一可用的成员入口）。
//
// 契约（backend/handlers/member_invite_2114.go::ApplySiteMembership）：
//   POST /sites/:id/members/apply  { identifier, role, note }
//     → 20100 { invite_id, status: pending_approval }  提交成功（等待商户管理员审批）
//     → 40900  该用户已有待处理的邀请申请
//     → 403 / 其它：原样透出后端中文 message（不静默）
//
// 刻意**不含**「姓名」字段：后端契约没有姓名字段（申请人=当前登录的网点管理员，
// 被邀请人只按手机号/邮箱定位），填了也发不出去（ui.md §3.31 同口径）。
// 本组件不提供任何「直接创建/直接添加」调用——网点管理员只能申请。
import { useState } from 'react'
import { Alert, Form, Input, Modal, Select, message } from 'antd'
import { buildSiteApplyPayload, DEFAULT_APPLY_ROLE } from '../utils/siteMemberEntry'
import { invitesApi } from '../services/api'

const APPLY_ROLES = [
  { value: 'site_member', label: '网点员工' },
  { value: 'site_admin', label: '网点管理员' },
]

/** 提交成功文案（与 ui.md §3.31 一致，禁止改写为「已加入」）。 */
export const APPLY_SUBMITTED_TEXT = '已提交申请，等待商户管理员审批'
/** 40900 的去重提示（表单内持久提示，不用 3 秒 toast）。 */
export const APPLY_DUPLICATE_TEXT = '该手机号/邮箱已有待处理的邀请申请'

export default function SiteMemberApplyModal({ open, siteId, siteName, onClose, onSubmitted }) {
  const [form] = Form.useForm()
  const [submitting, setSubmitting] = useState(false)
  const [duplicate, setDuplicate] = useState('')

  const handleCancel = () => {
    setDuplicate('')
    form.resetFields()
    if (onClose) onClose()
  }

  const handleSubmit = async () => {
    let values
    try {
      values = await form.validateFields()
    } catch (e) {
      return // 校验失败由表单自身展示
    }
    if (!siteId) {
      message.error('缺少归属网点，无法提交申请')
      return
    }

    setSubmitting(true)
    setDuplicate('')
    try {
      const resp = await invitesApi.applySiteMembership(siteId, buildSiteApplyPayload(values))
      if (resp && resp.code === 20100) {
        message.success(APPLY_SUBMITTED_TEXT)
        form.resetFields()
        if (onSubmitted) onSubmitted(resp.data)
        if (onClose) onClose()
        return
      }
      if (resp && resp.code === 40900) {
        setDuplicate(APPLY_DUPLICATE_TEXT)
        return
      }
      message.error((resp && resp.message) || '提交申请失败，请稍后重试')
    } catch (error) {
      message.error((error && error.message) || '提交申请失败，请稍后重试')
    } finally {
      setSubmitting(false)
    }
  }

  return (
    <Modal
      title="申请加入"
      open={open}
      onCancel={handleCancel}
      onOk={handleSubmit}
      confirmLoading={submitting}
      okText="提交申请"
      cancelText="取消"
      destroyOnClose
    >
      <Alert
        type="info"
        showIcon
        className="mb-3"
        message={`提交后由商户管理员审批并发邀请；审批通过前不会加入「${siteName || '本网点'}」。`}
      />
      {duplicate && (
        <Alert type="warning" showIcon className="mb-3" message={duplicate} data-testid="apply-duplicate" />
      )}
      <Form form={form} layout="vertical" preserve={false}>
        <Form.Item
          name="identifier"
          label="手机号或邮箱"
          rules={[{ required: true, message: '请输入被邀请人的手机号或邮箱' }]}
        >
          <Input placeholder="手机号或邮箱" autoComplete="off" />
        </Form.Item>
        <Form.Item name="role" label="角色" initialValue={DEFAULT_APPLY_ROLE}>
          <Select options={APPLY_ROLES} />
        </Form.Item>
        <Form.Item name="note" label="备注（选填）">
          <Input.TextArea rows={2} placeholder="如：海淀门店补一名店员" maxLength={200} />
        </Form.Item>
      </Form>
    </Modal>
  )
}
