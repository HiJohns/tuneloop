import { useState } from 'react'
import { Alert, Form, Input, Modal, message } from 'antd'
import FormConflictAlert from './FormConflictAlert'
import InitialPasswordModal from './InitialPasswordModal'
import PasswordSettingFields from './PasswordSettingFields'
import { staffApi } from '../services/api'
import { userFacingErrorMessage } from '../services/apiError'
import { resolveErrorMessage } from '../services/errorMessages'
import { resolveCreateFeedback } from '../utils/createFeedback'
import { TECH_INVITE_HINT } from '../utils/inviteKind'
import { conflictText, isBusinessCorrectableConflict } from '../utils/formConflict'

// #2679：「创建维修师」对话框的**唯一实现**。
// - 入口两处复用：`/staff`（人员管理）与 `/staff/direct`（直属成员管理）都 import 本组件，
//   禁止复制第二套创建逻辑（R2）。
// - 提交只走 `staffApi.createUser({ user_type: 'repair_technician' })`：服务端一次建用户 +
//   建师傅档案（#2068/#2122），前端不得再要求管理员去「技师档案」页绑 user_id（R3）。
// - 业务可纠正冲突（40900 等）走 `FormConflictAlert` 表单内**持久**提示；其余错误走
//   `userFacingErrorMessage` / `resolveErrorMessage` 的中文映射，禁止裸常量兜底（R5）。
export default function CreateTechnicianModal({
  open,
  onCancel,
  onCreated,
  title = '创建维修师（直属商户）',
  conflictTestId = 'create-technician-conflict',
}) {
  const [form] = Form.useForm()
  // #2480 D8：业务可纠正冲突在表单内持久提示，提交开始即清空，取消/成功也清空。
  const [conflict, setConflict] = useState('')
  const [creating, setCreating] = useState(false)
  // #2372：密码模式（默认自动生成 + 强制改密）。
  const [autoGenerate, setAutoGenerate] = useState(true)
  const [forcePasswordChange, setForcePasswordChange] = useState(true)
  const [initialPasswords, setInitialPasswords] = useState([])
  const [passwordModalOpen, setPasswordModalOpen] = useState(false)

  const resetForm = () => {
    form.resetFields()
    setConflict('')
    setAutoGenerate(true)
    setForcePasswordChange(true)
  }

  // 关闭对话框（取消 / 创建成功共用）：先清空表单，再通知调用方关闭。
  // #2679（Round 2）：成功后必须关闭——`/staff/direct` 抽取前内联实现在成功分支即
  // `setTechOpen(false)`，抽取共享件不得静默改变该行为（否则自动密码模式下创建框与
  // 一次性「初始密码」框两层 Modal 叠加）。
  const closeDialog = () => {
    resetForm()
    if (onCancel) onCancel()
  }

  const handleCancel = () => closeDialog()

  const handleSubmit = async () => {
    try {
      const values = await form.validateFields()
      setCreating(true)
      setConflict('') // #2480 D8：提交开始即清空陈旧冲突提示
      // #2372：username 为唯一必填登录标识（#2376）；email 选填。
      const payload = {
        user_type: 'repair_technician',
        name: values.name,
        username: (values.username || '').trim(),
        phone: values.phone,
        position: values.position,
        auto_generate: autoGenerate,
        force_password_change: forcePasswordChange,
      }
      if (values.email?.trim()) payload.email = values.email.trim()
      if (!autoGenerate) payload.password = values.password
      const resp = await staffApi.createUser(payload)
      if (resp.code === 20000) {
        // #2388：按创建通道分支（禁止用「是否有 initial_password」猜模式）。
        const feedback = resolveCreateFeedback({
          autoGenerate,
          password: values.password,
          email: values.email,
          username: values.username,
        })
        if (feedback.kind === 'password_auto') {
          const plain = resp.data?.initial_password
          const list = (resp.data?.initial_passwords || []).map(p => ({
            identifier: p.identifier || p.email || p.username || '',
            password: p.password,
          }))
          if (plain) list.push({ identifier: payload.username || payload.email || '', password: plain })
          setInitialPasswords(list)
          setPasswordModalOpen(true)
          message.success('已创建，初始密码仅显示一次')
          message.info('请提醒该维修师登录后到「个人中心」绑定微信')
        } else if (feedback.kind === 'password_manual') {
          message.success('已创建，账号可用用户名 + 你设置的密码登录')
          message.info('请提醒该维修师登录后到「个人中心」绑定微信')
        } else if (feedback.kind === 'invite') {
          // #2228 P2：邀请制——不下发初始密码；激活前顾客侧不可见。
          Modal.info({
            title: '已创建并发送邀请',
            width: 480,
            content: (
              <div>
                <p><b>邀请邮件</b>已发送至 {values.email}。</p>
                <p>请其查收 → 点击链接完成激活并设置密码；亦可从系统消息查看；激活前不可登录。</p>
              </div>
            ),
          })
        } else {
          Modal.error({ title: '无法创建', content: '请填写邮箱（走邀请）或设置密码（自动生成/手动设置）' })
        }
        if (onCreated) onCreated(resp.data)
        closeDialog()
      } else if (isBusinessCorrectableConflict(resp)) {
        // #2485 D7/D8：手机号/邮箱/用户名冲突（CreateUser 40900，HTTP 409）→ 表单内持久提示。
        // #3276：撞库只给通用冲突文案会让技师创建变成死路径（#2402），必须追加
        // 「去哪邀请 + 选哪个身份」的可行指引；不在此处发邀请（D6）。
        setConflict(`${conflictText(resp, '创建维修师失败，请调整后重试')} ${TECH_INVITE_HINT}`)
      } else {
        // 4091x（IAM 字段冲突）等未显式处理的 code 不得静默，也不得退化成裸常量。
        message.error(resolveErrorMessage(resp, '创建维修师失败，请稍后重试'))
      }
    } catch (err) {
      if (err?.errorFields) return
      message.error(userFacingErrorMessage(err, '创建维修师失败'))
    } finally {
      setCreating(false)
    }
  }

  return (
    <>
      <Modal
        title={title}
        open={open}
        onCancel={handleCancel}
        onOk={handleSubmit}
        okText="创建"
        okButtonProps={{ loading: creating }}
        cancelText="取消"
        destroyOnClose
      >
        <Alert
          type="info"
          showIcon
          style={{ marginBottom: 16 }}
          message="维修师直属商户（不挂靠网点）"
          description="创建后即成为本商户直属维修师，并同时建立技师档案；无需再到「技师档案」绑定账号。"
        />
        <FormConflictAlert text={conflict} testId={conflictTestId} />
        <Form form={form} layout="vertical">
          <Form.Item name="name" label="姓名" rules={[{ required: true, message: '请输入姓名' }]}>
            <Input placeholder="姓名" onChange={() => { if (conflict) setConflict('') }} />
          </Form.Item>
          <Form.Item name="phone" label="手机号" rules={[{ required: true, message: '请输入手机号' }]}>
            <Input placeholder="手机号" onChange={() => { if (conflict) setConflict('') }} />
          </Form.Item>
          <Form.Item name="email" label="邮箱（选填）">
            <Input
              placeholder="留空则用下方密码模式直接创建"
              onChange={() => { if (conflict) setConflict('') }}
            />
          </Form.Item>
          <Form.Item
            name="username"
            label="登录用户名"
            rules={[{ required: true, message: '请填写用户名' }]}
            extra="仅用于登录，平台内唯一。员工姓名请填「姓名」。"
          >
            <Input
              placeholder="登录用户名"
              autoComplete="off"
              onChange={() => { if (conflict) setConflict('') }}
            />
          </Form.Item>
          <Form.Item name="position" label="职位/专长">
            <Input placeholder="如 钢琴维修" />
          </Form.Item>
          <PasswordSettingFields
            autoGenerate={autoGenerate}
            forcePasswordChange={forcePasswordChange}
            onAutoGenerateChange={setAutoGenerate}
            onForcePasswordChangeChange={setForcePasswordChange}
          />
        </Form>
      </Modal>

      <InitialPasswordModal
        open={passwordModalOpen}
        title="已创建 · 初始密码仅显示一次"
        passwords={initialPasswords}
        onClose={() => { setPasswordModalOpen(false); setInitialPasswords([]) }}
      />
    </>
  )
}
