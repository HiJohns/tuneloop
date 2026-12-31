// #3492：唯一的「添加成员」弹窗（直接添加 + 申请双语义同处说明）。
//
// 契约：
//   直接添加（同商户成员 / 新建账号）：POST /sites/:id/members
//     → 20000/20100 立即生效（Modal.success「成员已添加，立即生效」）
//   申请（非本商户成员 / 新用户）：POST /sites/:id/members/apply
//     → 20100 pending_approval（商户管理员审批；成功后 Modal.success 显示审批角色与入口）
//
// `40311` 由后端以 HTTP 403 返回 → 传输层 throw（#2563）；必须在 catch 侧用
// `isNeedApplyError(error)` 判定后走 promptApply，否则引导永远弹不出来（#2939）。
// `40911` 是 HTTP 409 → result 对象，响应分支保留。
import { useState, useEffect } from 'react'
import { Alert, Button, Form, Input, Modal, Select, message } from 'antd'
import api, { adminApi, invitesApi } from '../services/api'
import PasswordSettingFields from './PasswordSettingFields'
import InitialPasswordModal from './InitialPasswordModal'
import { pendingActivationNotice } from '../utils/deferredRoles'
import FormConflictAlert from './FormConflictAlert'
import { conflictText, isBusinessCorrectableConflict } from '../utils/formConflict'
import { userFacingErrorMessage } from '../services/apiError';
import { isNeedApplyError, buildSiteApplyPayload } from '../utils/siteMemberApply';
import { ADD_MEMBER_LABEL, APPROVAL_GUIDE } from '../utils/siteMemberEntry'
import { hasRegisteredDuplicate, resolveMemberFormSubmit } from '../utils/memberDuplicateGuard'

const SITE_ROLES = ['site_admin', 'site_member']

export default function SiteMemberApplyModal({
  open,
  siteId,
  siteName,
  roles = null,
  membersBase = '/sites',
  onClose,
  onAdded,
}) {
  const [availableRoles, setAvailableRoles] = useState([])
  const [selectedRole, setSelectedRole] = useState('site_admin')
  const [adding, setAdding] = useState(false)
  const [formConflict, setFormConflict] = useState('')
  const [formMode, setFormMode] = useState('new')
  const [username, setUsername] = useState('')
  const [name, setName] = useState('')
  const [email, setEmail] = useState('')
  const [phone, setPhone] = useState('')
  const [existingUser, setExistingUser] = useState(null)
  const [duplicates, setDuplicates] = useState({})
  const [checking, setChecking] = useState(false)
  // #2373：密码模式（D1）——密码模式即直接激活；自动生成默认。
  const [autoGenerate, setAutoGenerate] = useState(true)
  const [forcePasswordChange, setForcePasswordChange] = useState(true)
  const [passwordDraft, setPasswordDraft] = useState('')
  const [initialPasswords, setInitialPasswords] = useState([])
  const [passwordModalOpen, setPasswordModalOpen] = useState(false)
  const [pwdForm] = Form.useForm()

  useEffect(() => {
    if (roles && roles.length > 0) {
      setAvailableRoles(roles)
      return
    }
    let cancelled = false
    adminApi.listRoles({ page_size: 100 }).then((resp) => {
      if (!cancelled && resp && resp.code === 20000) {
        setAvailableRoles((resp.data?.list || []).filter((r) => SITE_ROLES.includes(r.code)))
      }
    }).catch(() => { /* non-critical */ })
    return () => { cancelled = true }
  }, [roles])

  const checkField = async (field, value) => {
    if (!value || !value.trim()) return
    setChecking(true)
    try {
      const resp = await api.get(`/users/check?${field}=${encodeURIComponent(value.trim())}`)
      if (resp.code === 20000 && resp.data?.exists) {
        setDuplicates((prev) => ({ ...prev, [field]: true }))
        setExistingUser(resp.data.user)
      } else {
        setDuplicates((prev) => ({ ...prev, [field]: false }))
      }
    } catch { /* non-critical */ }
    setChecking(false)
  }

  const hasDuplicate = hasRegisteredDuplicate(duplicates)

  const switchToExisting = () => {
    setFormMode('existing')
  }

  const switchToNew = () => {
    setFormMode('new')
    setExistingUser(null)
    setDuplicates({})
  }

  const resetForm = () => {
    setFormMode('new')
    setSelectedRole('site_admin')
    setUsername('')
    setName('')
    setEmail('')
    setPhone('')
    setExistingUser(null)
    setDuplicates({})
    setAutoGenerate(true)
    setForcePasswordChange(true)
    setPasswordDraft('')
    setInitialPasswords([])
    setPasswordModalOpen(false)
    setFormConflict('')
    if (pwdForm) pwdForm.resetFields()
  }

  const isFormValid = () => {
    const action = resolveMemberFormSubmit({
      formMode,
      hasDuplicate,
      duplicates,
      existingUser,
      username,
      name,
      email,
      phone,
      autoGenerate,
      passwordDraft,
    })
    return action === 'existing' || action === 'new'
  }

  const closeModal = () => {
    resetForm()
    if (onClose) onClose()
  }

  // #2114 P2/P3：网点管理员无权限直接添加非本商户成员 → 引导提交加入申请（商户管理员审批）。
  const promptApply = (payload) => {
    Modal.confirm({
      title: '需要商户管理员同意',
      content: `您没有权限直接添加该用户，需本商户的${APPROVAL_GUIDE.approverRole}审批。是否提出加入申请？审批入口：${APPROVAL_GUIDE.entryLabel}（待审批列表）。`,
      okText: '提出申请',
      cancelText: '取消',
      onOk: async () => {
        try {
          const resp = await invitesApi.applySiteMembership(siteId, payload)
          if (resp.code === 20100) {
            Modal.success({
              title: APPROVAL_GUIDE.submittedTitle,
              content: APPROVAL_GUIDE.submittedDetail,
            })
            closeModal()
            if (onAdded) onAdded()
          } else if (isBusinessCorrectableConflict(resp)) {
            // #2485：已有待处理申请等冲突改为持久提示。
            setFormConflict(conflictText(resp, '提交申请失败，请调整后重试'))
          } else {
            message.error(resp.message || '提交申请失败')
          }
        } catch {
          message.error('提交申请失败')
        }
      },
    })
  }

  const handleSubmit = async () => {
    setFormConflict('')
    const submitAction = resolveMemberFormSubmit({
      formMode,
      hasDuplicate,
      duplicates,
      existingUser,
      username,
      name,
      email,
      phone,
      autoGenerate,
      passwordDraft,
    })
    if (submitAction === 'blocked-duplicate') {
      message.warning('该账号已注册，无法按新建用户提交，请改为绑定现有用户')
      return
    }
    if (submitAction === 'invalid') {
      return
    }
    setAdding(true)
    try {
      if (formMode === 'existing') {
        // #2428 D3：跨租户账号禁止 direct bind，改为提交加入申请。
        if (existingUser.same_tenant === false) {
          promptApply(buildSiteApplyPayload({ formMode: 'existing', phone, email, username, role: selectedRole }))
          setAdding(false)
          return
        }
        const response = await api.post(`${membersBase}/${siteId}/members`, {
          user_ids: [{ user_id: existingUser.id, role: selectedRole }],
        })
        if (response.code === 20000 || response.code === 20100) {
          Modal.success({
            title: '成员已添加，立即生效',
            content: '无需审批，成员已绑定到本网点。',
          })
          if (response.data?.role_errors?.length > 0) {
            message.warning('绑定成功，但部分角色权限分配失败。')
          }
          const deferredNotice = pendingActivationNotice(response.data)
          if (deferredNotice) message.info(deferredNotice)
          closeModal()
          if (onAdded) onAdded()
        } else if (response.code === 40311 || response.code === 40911) {
          promptApply(buildSiteApplyPayload({ formMode: 'existing', phone, email, username, role: selectedRole }))
        } else {
          message.error(response.message || '绑定失败')
        }
      } else {
        // #2373：手动密码先做前端强度校验（与后端一致），通过后再提交 #2371 契约字段。
        if (!autoGenerate) {
          try {
            await pwdForm.validateFields()
          } catch {
            setAdding(false)
            return
          }
        }
        const password = autoGenerate ? '' : passwordDraft
        if (!email.trim() && !autoGenerate && !password) {
          message.error('需填写邮箱或设置密码')
          setAdding(false)
          return
        }
        const newUser = {
          username: username.trim(),
          name: name.trim(),
          phone: phone.trim(),
          role: selectedRole,
          auto_generate: autoGenerate,
          force_password_change: forcePasswordChange,
        }
        if (email.trim()) newUser.email = email.trim()
        if (!autoGenerate) newUser.password = password
        const response = await api.post(`${membersBase}/${siteId}/members`, {
          new_users: [newUser],
        })
        if (response.code === 20000 || response.code === 20100) {
          const data = response.data || {}
          if (data.bind_errors?.length > 0) {
            message.error(`添加成员失败：${data.bind_errors.map((e) => e.error || '未知错误').join('；')}`)
            closeModal()
            if (onAdded) onAdded()
            return
          }
          Modal.success({
            title: '成员已添加，立即生效',
            content: '无需审批，成员已绑定到本网点。',
          })
          const passwords = (data.initial_passwords || []).map((p) => ({
            identifier: p.identifier || p.email || p.username || '',
            password: p.password,
          }))
          if (data.role_errors?.length > 0) {
            message.warning('用户创建成功，但部分角色权限分配失败。')
          }
          // #2373：先重置表单（closeModal → resetForm 会清空 initialPasswords/passwordModalOpen），
          // 再打开一次性密码 Modal，避免刚拿到的密码被 resetForm 清空。
          closeModal()
          if (onAdded) onAdded()
          if (passwords.length > 0) {
            setInitialPasswords(passwords)
            setPasswordModalOpen(true)
          }
        } else if (response.code === 40311 || response.code === 40911) {
          promptApply(buildSiteApplyPayload({ formMode: 'new', phone, email, role: selectedRole }))
        } else if (response.code === 40902) {
          // #2031：既有账户不允许管理员挂接（一人一号）→ 引导本人自助加入
          Modal.info({
            title: '该手机号/邮箱已注册',
            content: response.message || '该手机号/邮箱已在本平台注册，请让本人登录后自助加入（作为员工加入 / 注册为顾客）。',
          })
        } else {
          message.error(response.message || '添加成员失败')
        }
      }
    } catch (error) {
      // #2939：`40311` 由后端以 HTTP 403 返回 → 传输层 throw（#2563），响应分支不可达；
      // 必须在这里判定后走「申请加入」引导，否则引导永远弹不出来（旧行为=通用「操作失败」）。
      // 其它错误按 #2609 口径透出后端可读文案，ASCII 技术串回落中文兜底。
      if (isNeedApplyError(error)) {
        promptApply(buildSiteApplyPayload({ formMode, phone, email, username, role: selectedRole }))
      } else {
        message.error(userFacingErrorMessage(error, '操作失败'))
      }
    }
    setAdding(false)
  };

  return (
    <>
      <Modal
        title={ADD_MEMBER_LABEL}
        open={open}
        onCancel={closeModal}
        footer={null}
        width={520}
        destroyOnClose
      >
        <Alert
          type="info"
          showIcon
          className="mb-3"
          message="添加成员说明"
          description={(
            <div>
              <div>{APPROVAL_GUIDE.directSemantics}</div>
              <div>{APPROVAL_GUIDE.applySemantics}</div>
            </div>
          )}
        />
        <FormConflictAlert text={formConflict} testId="site-member-form-conflict" />
        {formMode === 'existing' && existingUser ? (
          <>
            <Alert
              type="info"
              message="绑定现有用户"
              description="以下用户已在系统中注册，将直接绑定到本网点。"
              style={{ marginBottom: 16 }}
            />
            <div style={{ marginBottom: 24, padding: 12, background: '#fafafa', borderRadius: 6 }}>
              <p><strong>用户名：</strong>{existingUser.username || '-'}</p>
              <p><strong>姓名：</strong>{existingUser.display_name || existingUser.name || '-'}</p>
              <p><strong>邮箱：</strong>{existingUser.email || '-'}</p>
              <p><strong>手机：</strong>{existingUser.phone_masked || '-'}</p>
            </div>
            <Button type="link" onClick={switchToNew} style={{ padding: 0, marginBottom: 16 }}>
              改为新建用户
            </Button>
          </>
        ) : (
          <>
            <div style={{ marginBottom: 16 }}>
              <label data-field-label="username" style={{ display: 'block', marginBottom: 4, color: '#666' }}>用户名 <span style={{ color: '#ff4d4f' }}>*</span></label>
              <Input
                data-testid="add-username"
                value={username}
                onChange={(e) => { setUsername(e.target.value); setDuplicates((prev) => ({ ...prev, username: false })) }}
                onBlur={(e) => checkField('username', e.target.value)}
                status={duplicates.username ? 'error' : undefined}
              />
              {duplicates.username && <span style={{ color: '#ff4d4f', fontSize: 12 }}>该用户名已注册</span>}
            </div>
            <div style={{ marginBottom: 16 }}>
              <label data-field-label="name" style={{ display: 'block', marginBottom: 4, color: '#666' }}>姓名 <span style={{ color: '#ff4d4f' }}>*</span></label>
              <Input data-testid="add-name" value={name} onChange={(e) => setName(e.target.value)} />
            </div>
            <div style={{ marginBottom: 16 }}>
              <label data-field-label="email" style={{ display: 'block', marginBottom: 4, color: '#666' }}>邮箱（选填）</label>
              <Input
                data-testid="add-email"
                value={email}
                onChange={(e) => { setEmail(e.target.value); setDuplicates((prev) => ({ ...prev, email: false })) }}
                onBlur={(e) => checkField('email', e.target.value)}
                status={duplicates.email ? 'error' : undefined}
              />
              {duplicates.email && <span style={{ color: '#ff4d4f', fontSize: 12 }}>该邮箱已注册</span>}
            </div>
            <div style={{ marginBottom: 16 }}>
              <label data-field-label="phone" style={{ display: 'block', marginBottom: 4, color: '#666' }}>手机 <span style={{ color: '#ff4d4f' }}>*</span></label>
              <Input
                data-testid="add-phone"
                value={phone}
                onChange={(e) => { setPhone(e.target.value); setDuplicates((prev) => ({ ...prev, phone: false })) }}
                onBlur={(e) => checkField('phone', e.target.value)}
                status={duplicates.phone ? 'error' : undefined}
              />
              {duplicates.phone && <span style={{ color: '#ff4d4f', fontSize: 12 }}>该手机号已注册</span>}
            </div>
            {hasDuplicate && existingUser && (
              <div style={{ marginBottom: 16, padding: 8, background: '#fff2f0', borderRadius: 4 }}>
                <span style={{ color: '#ff4d4f' }}>该用户已注册</span>
                <Button type="link" onClick={switchToExisting} style={{ padding: '0 0 0 8px', height: 'auto' }}>
                  改为绑定现有用户
                </Button>
                <div style={{ color: '#ff4d4f', fontSize: 12, marginTop: 4 }}>
                  请改为绑定现有用户后再提交（不支持按新用户创建）
                </div>
              </div>
            )}
          </>
        )}

        <div style={formMode === 'existing' ? { borderTop: '1px solid #f0f0f0', paddingTop: 16 } : {}}>
          <label data-field-label="role" style={{ display: 'block', marginBottom: 8, color: '#666' }}>角色</label>
          <Select data-testid="add-role" value={selectedRole} onChange={setSelectedRole} style={{ width: '100%' }}>
            {availableRoles.map((r) => (
              <Select.Option key={r.code} value={r.code}>{r.name}</Select.Option>
            ))}
          </Select>
          {formMode !== 'existing' && (
            <Form form={pwdForm} component={false} onValuesChange={(_, vals) => setPasswordDraft(vals.password || '')}>
              <PasswordSettingFields
                autoGenerate={autoGenerate}
                forcePasswordChange={forcePasswordChange}
                onAutoGenerateChange={setAutoGenerate}
                onForcePasswordChangeChange={setForcePasswordChange}
              />
            </Form>
          )}
        </div>

        <div style={{ textAlign: 'right', marginTop: 16 }}>
          <Button onClick={closeModal} style={{ marginRight: 8 }}>
            取消
          </Button>
          <Button
            type="primary"
            onClick={handleSubmit}
            loading={adding}
            disabled={!isFormValid()}
          >
            确认添加
          </Button>
        </div>
      </Modal>

      <InitialPasswordModal
        open={passwordModalOpen}
        passwords={initialPasswords}
        onClose={() => { setPasswordModalOpen(false); setInitialPasswords([]) }}
        title="已创建 · 初始密码仅显示一次"
      />
    </>
  )
}
