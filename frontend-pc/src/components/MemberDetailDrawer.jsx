// #2393：成员详情抽屉——承载基础信息、身份、网点与维修师档案（bio/专长/照片）。
// 档案读取按 user_id（兼容历史档案，不做迁移）；编辑/补录复用 technicianApi；
// 照片必须走 FormData 媒体管线（technicianApi.uploadPhoto），禁止 api.post JSON 直传。
import { useCallback, useEffect, useState } from 'react'
import { Alert, Button, Drawer, Form, Image, Space, Spin, Tag, message } from 'antd'
import FormConflictAlert from './FormConflictAlert'
import TechnicianProfileFields from './TechnicianProfileFields'
import { technicianApi } from '../services/api'
import { userFacingErrorMessage } from '../services/apiError'
import { conflictText, isBusinessCorrectableConflict } from '../utils/formConflict'
import {
  buildExperiencePayload,
  canEditTechnicianProfileOnStaffPage,
  canViewTechnicianProfileOnStaffPage,
  parseExperience,
  pickTechnicianProfile,
} from '../utils/technicianProfileForm'

const SECTION_TITLE_STYLE = { fontWeight: 600, fontSize: 14, margin: '12px 0 8px' }

function memberDisplayName(member) {
  return member?.display_name || member?.name || member?.username || '成员'
}

function isTechnicianMember(member) {
  if (member?.is_technician === true) return true
  if (Array.isArray(member?.identities) && member.identities.includes('repair_technician')) return true
  return Array.isArray(member?.identity_labels) && member.identity_labels.includes('维修师傅')
}

function Section({ title, children }) {
  return (
    <div className="member-detail-section">
      <div className="member-detail-section-title" style={SECTION_TITLE_STYLE}>{title}</div>
      {children}
    </div>
  )
}

export default function MemberDetailDrawer({ open, member, businessRole, onClose }) {
  const [profile, setProfile] = useState(null)
  const [loadingProfile, setLoadingProfile] = useState(false)
  const [editing, setEditing] = useState(null) // null | 'edit' | 'create'
  const [saving, setSaving] = useState(false)
  const [pendingPhoto, setPendingPhoto] = useState(null)
  const [photoUrl, setPhotoUrl] = useState('')
  const [formConflict, setFormConflict] = useState('')
  const [form] = Form.useForm()

  const memberId = member?.id || member?.user_id || ''
  const canView = canViewTechnicianProfileOnStaffPage(businessRole)
  const canEdit = canEditTechnicianProfileOnStaffPage(businessRole, member?.status, profile ? profile.status : null)
  const isTech = isTechnicianMember(member)

  const resetEditing = useCallback(() => {
    setEditing(null)
    setPendingPhoto(null)
    setPhotoUrl('')
    setFormConflict('')
  }, [])

  const fetchProfile = useCallback(async () => {
    if (!open || !memberId || !canView) {
      setProfile(null)
      setLoadingProfile(false)
      return
    }
    setLoadingProfile(true)
    try {
      const resp = await technicianApi.list({ user_id: memberId, page_size: 20 })
      if (resp && resp.code === 20000) {
        setProfile(pickTechnicianProfile(resp.data?.list || [], memberId))
      } else {
        setProfile(null)
        message.error(resp?.message || '加载维修师档案失败')
      }
    } catch (e) {
      setProfile(null)
      message.error(userFacingErrorMessage(e, '加载维修师档案失败'))
    } finally {
      setLoadingProfile(false)
    }
  }, [open, memberId, canView])

  useEffect(() => {
    if (!open) return
    resetEditing()
    setProfile(null)
  }, [open, memberId, resetEditing])

  useEffect(() => {
    fetchProfile()
  }, [fetchProfile])

  const selectPhoto = (file) => {
    setPendingPhoto(file)
    try {
      setPhotoUrl(URL.createObjectURL(file))
    } catch {
      setPhotoUrl('')
    }
    return false
  }

  const openEdit = () => {
    setPendingPhoto(null)
    setPhotoUrl(profile?.photo || '')
    setFormConflict('')
    setEditing('edit')
  }

  const openCreate = () => {
    setPendingPhoto(null)
    setPhotoUrl('')
    setFormConflict('')
    setEditing('create')
  }

  const uploadPendingPhoto = async (profileId) => {
    if (!pendingPhoto || !profileId) return
    const fd = new FormData()
    fd.append('file', pendingPhoto)
    const up = await technicianApi.uploadPhoto(profileId, fd)
    if (!up || up.code !== 20000) {
      message.error(up?.message || '照片上传失败')
    }
  }

  const submitProfile = async () => {
    let values
    try {
      values = await form.validateFields()
    } catch (err) {
      if (err?.errorFields) return
      throw err
    }
    const experience = buildExperiencePayload(values.experience)
    const bio = values.bio || ''
    setSaving(true)
    setFormConflict('')
    try {
      let resp
      let profileId = profile?.id
      if (editing === 'edit' && profile) {
        resp = await technicianApi.update(profile.id, { bio, experience })
      } else {
        resp = await technicianApi.create({ user_id: memberId, bio, experience })
        profileId = resp?.data?.id
      }
      if (resp && resp.code === 20000) {
        await uploadPendingPhoto(profileId)
        message.success(editing === 'edit' ? '已更新维修师档案' : '已补录维修师档案')
        resetEditing()
        await fetchProfile()
      } else if (isBusinessCorrectableConflict(resp)) {
        setFormConflict(conflictText(resp, '保存维修师档案失败，请修改后重试'))
      } else {
        message.error(resp?.message || '保存维修师档案失败')
      }
    } catch (e) {
      if (isBusinessCorrectableConflict(e)) {
        setFormConflict(conflictText(e, '保存维修师档案失败，请修改后重试'))
      } else {
        message.error(userFacingErrorMessage(e, '保存维修师档案失败'))
      }
    } finally {
      setSaving(false)
    }
  }

  const initialExperience = editing === 'edit' && profile ? parseExperience(profile.experience) : []
  const initialBio = editing === 'edit' && profile ? (profile.bio || '') : ''

  const renderForm = () => (
    <Form
      key={`${memberId}-${editing}-${profile?.id || 'none'}`}
      form={form}
      layout="vertical"
      initialValues={{ bio: initialBio, experience: initialExperience }}
      onValuesChange={() => { if (formConflict) setFormConflict('') }}
    >
      <FormConflictAlert text={formConflict} testId="member-profile-conflict" />
      <TechnicianProfileFields photoUrl={photoUrl} onSelectPhoto={selectPhoto} />
      <Space>
        <Button type="primary" onClick={submitProfile} loading={saving}>保存档案</Button>
        <Button onClick={resetEditing} disabled={saving}>取消</Button>
      </Space>
    </Form>
  )

  const renderReadonlyReason = (targetProfile) => {
    if (member?.status !== 'active') return '成员已停用/未激活，维修师档案仅可查看，无法编辑'
    if (targetProfile && targetProfile.status !== 'active') return '维修师档案已停用，仅可查看，无法编辑'
    return '当前角色仅可查看，无法编辑'
  }

  const renderProfileSection = () => {
    if (!canView) {
      return <Alert type="info" showIcon message="当前角色无权查看维修师档案" />
    }
    if (loadingProfile) {
      return <Spin />
    }
    if (!profile) {
      return (
        <div>
          <div>{isTech ? '暂无维修师档案' : '无维修师档案'}</div>
          {isTech && canEdit && editing !== 'create' && (
            <Button style={{ marginTop: 8 }} onClick={openCreate}>补录档案</Button>
          )}
          {isTech && !canEdit && editing !== 'create' && (
            <div style={{ marginTop: 8, color: '#888' }}>{renderReadonlyReason(null)}</div>
          )}
          {editing === 'create' && <div style={{ marginTop: 12 }}>{renderForm()}</div>}
        </div>
      )
    }
    return (
      <div>
        <Space align="start" size={16} style={{ display: 'flex', marginBottom: 8 }}>
          {(profile.photo_thumb || profile.photo) && (
            <Image src={profile.photo_thumb || profile.photo} width={72} height={72} style={{ objectFit: 'cover', borderRadius: 6 }} />
          )}
          <div>
            <Tag color={profile.status === 'active' ? 'green' : 'default'}>
              {profile.status === 'active' ? '启用' : '停用'}
            </Tag>
            <div style={{ marginTop: 6 }}>
              {buildExperiencePayload(parseExperience(profile.experience)).length
                ? buildExperiencePayload(parseExperience(profile.experience)).map((e) => `${e.craft} ${e.years} 年`).join(' · ')
                : '暂无专长记录'}
            </div>
          </div>
        </Space>
        <div
          className="ql-editor"
          style={{ padding: 0 }}
          dangerouslySetInnerHTML={{ __html: profile.bio || '<p>暂无介绍</p>' }}
        />
        {editing === 'edit' ? (
          <div style={{ marginTop: 12 }}>{renderForm()}</div>
        ) : canEdit ? (
          <Button style={{ marginTop: 8 }} onClick={openEdit}>编辑档案</Button>
        ) : (
          <div style={{ marginTop: 8, color: '#888' }}>{renderReadonlyReason(profile)}</div>
        )}
      </div>
    )
  }

  return (
    <Drawer
      title={member ? `成员详情 · ${memberDisplayName(member)}` : '成员详情'}
      open={open}
      onClose={onClose}
      width={560}
      destroyOnClose={false}
    >
      {member && (
        <>
          <Section title="基础信息">
            <div>展示名：{member.display_name || '-'}</div>
            <div>姓名：{member.name || '-'}</div>
            <div>用户名：{member.username || '-'}</div>
            <div>手机：{member.phone || '-'}</div>
            <div>邮箱：{member.email || '-'}</div>
            <div>状态：{member.status || '-'}</div>
          </Section>
          <Section title="身份">
            <div>
              {Array.isArray(member.identity_labels) && member.identity_labels.length
                ? member.identity_labels.join('、')
                : '- '}
            </div>
          </Section>
          <Section title="网点">
            <div>
              {Array.isArray(member.sites) && member.sites.length
                ? member.sites.map((s) => `${s?.name || '-'}${Array.isArray(s?.roles) && s.roles.length ? `（${s.roles.join('、')}）` : ''}`).join('；')
                : '-'}
            </div>
          </Section>
          <Section title="维修师档案（仅与维修师相关）">
            {renderProfileSection()}
          </Section>
        </>
      )}
    </Drawer>
  )
}
