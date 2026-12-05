// #3122：网点管理员「添加成员」弹窗（网点管理员唯一可用的成员入口）。
//
// 语义（#3122 Owner 决策）：网点管理员不能直接创建成员，**为网点添加成员**时填写成员
// 基本信息与角色，提交后由**商户管理员**审批；审批通过即建号（不再只是发邀请）。
//
// 契约（backend/handlers/member_invite_2114.go::ApplySiteMembership）：
//   POST /sites/:id/members/apply
//     { name, username, email?, phone, position?, bio?, role, note? }
//     → 20100 { invite_id, status: pending_approval }  提交成功（等待商户管理员审批）
//     → 40002  字段缺失/非法（姓名、登录名、手机号必填）
//     → 40900  登录名/手机号/邮箱已被使用，或该人已有待处理申请
//     → 403 / 其它：原样透出后端中文 message（不静默）
//
// 表单字段与商户管理员「创建员工」保持一致（姓名 / 登录名 / 邮箱 / 手机号 / 职位 /
// 简介 / 角色 / 备注），但**不含照片**（Owner 决策：照片仅维修师需要）也**不含密码**
// （Decision Lock D2：密码在审批阶段由商户管理员用 PasswordSettingFields 设置）。
// 本组件不提供任何「直接创建/直接添加」调用——网点管理员只能提交申请。
import { useState } from 'react'
import { Alert, Form, Input, Modal, Select, message } from 'antd'
import ReactQuill from 'react-quill'
import 'react-quill/dist/quill.snow.css'
import { buildSiteApplyPayload, DEFAULT_APPLY_ROLE } from '../utils/siteMemberEntry'
import { invitesApi } from '../services/api'

const APPLY_ROLES = [
  { value: 'site_member', label: '网点员工' },
  { value: 'site_admin', label: '网点管理员' },
]

/** 提交成功文案（与 ui.md §3.31 一致，禁止改写为「已加入」）。 */
export const APPLY_SUBMITTED_TEXT = '已提交申请，等待商户管理员审批'
/** 40900 的去重提示（表单内持久提示，不用 3 秒 toast）。 */
export const APPLY_DUPLICATE_TEXT = '该登录名/手机号/邮箱已被使用，或该成员已有待处理的申请'
/** 顶部说明（#3122 期望 A：不得暗示「本人加入」）。 */
export const APPLY_HINT_TEXT = '根据规定，您不能直接创建成员。请填写成员基本信息与角色，提交后由商户管理员审批。'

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
      title="添加成员"
      open={open}
      onCancel={handleCancel}
      onOk={handleSubmit}
      confirmLoading={submitting}
      okText="提交申请"
      cancelText="取消"
      width={640}
      destroyOnClose
    >
      <Alert type="info" showIcon className="mb-3" message={APPLY_HINT_TEXT} />
      {duplicate && (
        <Alert type="warning" showIcon className="mb-3" message={duplicate} data-testid="apply-duplicate" />
      )}
      <Form form={form} layout="vertical" preserve={false}>
        <Form.Item name="name" label="姓名" rules={[{ required: true, message: '请输入成员姓名' }]}>
          <Input placeholder="姓名" autoComplete="off" />
        </Form.Item>
        <Form.Item
          name="username"
          label="登录名"
          extra="仅用于登录，全站唯一。"
          rules={[{ required: true, message: '请输入登录名' }]}
        >
          <Input placeholder="登录名" autoComplete="off" />
        </Form.Item>
        <Form.Item name="email" label="邮箱（选填）">
          <Input placeholder="邮箱" autoComplete="off" />
        </Form.Item>
        <Form.Item name="phone" label="手机号" rules={[{ required: true, message: '请输入手机号' }]}>
          <Input placeholder="手机号" autoComplete="off" />
        </Form.Item>
        <Form.Item name="position" label="职位">
          <Input placeholder="如：店员 / 店长" autoComplete="off" />
        </Form.Item>
        <Form.Item name="bio" label="简介">
          <ReactQuill theme="snow" placeholder="如：钢琴调律 5 年" style={{ background: '#fff' }} />
        </Form.Item>
        <Form.Item name="role" label="角色" initialValue={DEFAULT_APPLY_ROLE}>
          <Select options={APPLY_ROLES} />
        </Form.Item>
        <Form.Item name="note" label="备注（选填）">
          <Input.TextArea rows={2} placeholder={`如：${siteName || '本网点'}补一名店员`} maxLength={200} />
        </Form.Item>
      </Form>
    </Modal>
  )
}
