// #3298：PC 实名审核的通过/驳回对话框（受控组件，表单状态内聚）。
//
// 通过弹窗强制「姓名与身份证一致」的显式确认：
//   * 证件照对照：正面/反面以 antd `Image` 展示（点击可放大预览）；
//   * 待确认姓名：未采录 = 5 项输入；已采录 = 只读摘要；
//   * 勾选框默认不勾选，未勾选时「确认通过」禁用（后端 400 双保险）。
// 驳回弹窗要求结构化类型（5 类）+ 原因，提交载荷 `{reject_code, reason}`。
//
// 运行时行为（渲染/点击/载荷）由 scripts/verify-3298.mjs 的真实 DOM 证据承担（R4/R5）。
import { useState } from 'react'
import { Checkbox, Image, Input, Modal, Select, Space, Tag, Typography } from 'antd'
import {
  NAME_CONFIRM_HINT,
  NAME_CONFIRM_LABEL,
  REJECT_CODE_OPTIONS,
  SECOND_DOC_OPTIONS,
  buildApprovePayload,
  buildRejectPayload,
  canSubmitApprove,
  validateRejectForm,
} from '../utils/faceReviewCheck'

const { Text } = Typography

const labelStyle = { width: 90, display: 'inline-block' }

function IDPhotoCompare({ photos }) {
  if (!photos || photos.length === 0) {
    return <Text type="secondary">该批次未上传证件照</Text>
  }
  return (
    <Space size={12} data-testid="id-photo-compare">
      {photos.map((url, index) => (
        <Space key={`${url}-${index}`} direction="vertical" size={2}>
          <Image
            src={url}
            width={180}
            height={120}
            style={{ objectFit: 'cover', borderRadius: 4, background: '#f4f4f5' }}
            preview={{ src: url }}
          />
          <Text type="secondary" style={{ fontSize: 12 }}>
            {index === 0 ? '证件照正面' : index === 1 ? '证件照反面' : `证件照（${index + 1}）`}
          </Text>
        </Space>
      ))}
    </Space>
  )
}

// 通过弹窗。onSubmit 只在门控通过时被调用，载荷由 buildApprovePayload 唯一生成。
export function FaceReviewApproveModal({ open, record, submitting, onSubmit, onCancel }) {
  const [session, setSession] = useState(null)
  const [nameConfirmed, setNameConfirmed] = useState(false)
  const [secondDocType, setSecondDocType] = useState('')
  const [realName, setRealName] = useState('')
  const [idCardNo, setIdCardNo] = useState('')
  const [idCardExpire, setIdCardExpire] = useState('')
  const [idCardAuthority, setIdCardAuthority] = useState('')
  const [idCardAddress, setIdCardAddress] = useState('')
  const [formError, setFormError] = useState('')

  // 每次打开（或换批次）重置：确认态只可能被「重置为 false」，不可能被预填置 true。
  const sessionKey = open && record ? `${record.batch_id}:${record.kind}` : null
  if (sessionKey !== session) {
    setSession(sessionKey)
    setNameConfirmed(false)
    setSecondDocType((record && record.id_photo_other_type) || '')
    setRealName('')
    setIdCardNo('')
    setIdCardExpire('')
    setIdCardAuthority('')
    setIdCardAddress('')
    setFormError('')
  }

  const gate = canSubmitApprove({
    record,
    nameConfirmed,
    secondDocType,
    realName,
    idCardNo,
    idCardExpire,
    idCardAuthority,
    idCardAddress,
  })

  const handleOk = () => {
    if (!gate.ok) {
      setFormError(gate.message)
      return
    }
    onSubmit(
      buildApprovePayload({
        record,
        nameConfirmed,
        secondDocType,
        realName,
        idCardNo,
        idCardExpire,
        idCardAuthority,
        idCardAddress,
      }),
    )
  }

  const isSecondDoc = Boolean(record) && record.kind === 'second_doc'
  const collected = Boolean(record) && record.id_info_collected

  return (
    <Modal
      open={open}
      width={760}
      title="通过核身申请"
      okText="确认通过"
      cancelText="取消"
      onOk={handleOk}
      onCancel={onCancel}
      okButtonProps={{ loading: submitting, disabled: !gate.ok, 'data-testid': 'approve-submit' }}
    >
      <div data-testid="approve-modal">
        {!isSecondDoc && (
          <>
            <Text type="secondary" style={{ display: 'block', marginBottom: 8 }}>
              请先将身份证照片上的姓名与下方待确认姓名逐字比对，一致才允许通过；不一致请驳回。
            </Text>
            <IDPhotoCompare photos={record && record.id_photos} />
            <div style={{ margin: '16px 0 8px' }}>
              {collected ? (
                <div style={{ border: '1px solid #f0f0f0', background: '#fafafa', borderRadius: 6, padding: '12px 16px' }}>
                  <Space direction="vertical" size={6} style={{ width: '100%' }}>
                    <Space>
                      <Text type="secondary" style={labelStyle}>真实姓名</Text>
                      <Text strong>{record.real_name || '-'}</Text>
                    </Space>
                    <Space>
                      <Text type="secondary" style={labelStyle}>身份证号</Text>
                      <Text strong>{record.id_card_no_masked || '-'}</Text>
                    </Space>
                    <Space>
                      <Text type="secondary" style={labelStyle}>有效期</Text>
                      <Text>{record.id_card_expire || '-'}</Text>
                    </Space>
                    <Space>
                      <Text type="secondary" style={labelStyle}>签发机关</Text>
                      <Text>{record.id_card_authority || '-'}</Text>
                    </Space>
                    <Space align="start">
                      <Text type="secondary" style={labelStyle}>住址</Text>
                      <Text style={{ flex: 1 }}>{record.id_card_address || '-'}</Text>
                    </Space>
                  </Space>
                </div>
              ) : (
                <div>
                  <Text type="secondary" style={{ display: 'block', marginBottom: 8 }}>
                    请根据证件照核对填写完整实名信息（实名信息由员工填写，顾客不自行输入）。
                  </Text>
                  <Input
                    id="approve-real-name"
                    value={realName}
                    onChange={(e) => setRealName(e.target.value)}
                    placeholder="真实姓名（必填）"
                    style={{ marginBottom: 12 }}
                  />
                  <Input
                    id="approve-id-card-no"
                    value={idCardNo}
                    onChange={(e) => setIdCardNo(e.target.value)}
                    placeholder="身份证号（必填，18 位）"
                    maxLength={18}
                    style={{ marginBottom: 12 }}
                  />
                  <Input
                    id="approve-id-card-expire"
                    value={idCardExpire}
                    onChange={(e) => setIdCardExpire(e.target.value)}
                    placeholder="身份证有效期（必填，如 2035-12-31 或 长期）"
                    maxLength={20}
                    style={{ marginBottom: 12 }}
                  />
                  <Input
                    id="approve-id-card-authority"
                    value={idCardAuthority}
                    onChange={(e) => setIdCardAuthority(e.target.value)}
                    placeholder="签发机关（必填，按证件照抄录）"
                    maxLength={100}
                    style={{ marginBottom: 12 }}
                  />
                  <Input
                    id="approve-id-card-address"
                    value={idCardAddress}
                    onChange={(e) => setIdCardAddress(e.target.value)}
                    placeholder="证件住址（必填，按证件照抄录）"
                    maxLength={200}
                  />
                </div>
              )}
            </div>
            <Checkbox
              data-testid="name-consistent-checkbox"
              checked={nameConfirmed}
              onChange={(e) => setNameConfirmed(e.target.checked)}
              style={{ marginTop: 12 }}
            >
              {NAME_CONFIRM_LABEL}
            </Checkbox>
            {!nameConfirmed && (
              <div style={{ marginTop: 8 }}>
                <Text type="danger" data-testid="name-confirm-hint">{NAME_CONFIRM_HINT}</Text>
              </div>
            )}
          </>
        )}
        {isSecondDoc && (
          <div>
            <Text type="secondary" style={{ display: 'block', marginBottom: 8 }}>
              第二证件复审：请核对第二证件内容并指定类型（该批次不涉及姓名录入核对）。
            </Text>
            <Text type="secondary" style={{ display: 'block', marginBottom: 8 }} data-testid="second-doc-reported">
              第二证件类型（用户自报{record && record.id_photo_other_type ? `：${record.id_photo_other_type}` : '：未选择'}；审核人可修正）
              {record && record.id_photo_other_verified ? '（当前已认证，可修改类型）' : '（当前未认证）'}
            </Text>
            <Select
              value={secondDocType || undefined}
              onChange={setSecondDocType}
              options={SECOND_DOC_OPTIONS}
              placeholder="选择第二证件类型"
              style={{ width: 220 }}
            />
            {record && record.intro_letter_url && (
              <div style={{ marginTop: 12 }}>
                <Text type="secondary" style={{ display: 'block', marginBottom: 4 }}>介绍信：</Text>
                <Image
                  src={record.intro_letter_url}
                  width={80}
                  height={80}
                  style={{ objectFit: 'cover', borderRadius: 4 }}
                  preview={{ src: record.intro_letter_url }}
                />
              </div>
            )}
            {secondDocType === 'student' && record && !record.intro_letter_url && (
              <div style={{ marginTop: 12 }}>
                <Text type="danger">学生证作为第二证件需介绍信，请驳回并要求补传</Text>
              </div>
            )}
          </div>
        )}
        {!gate.ok && formError && (
          <div style={{ marginTop: 8 }}>
            <Text type="danger">{formError}</Text>
          </div>
        )}
      </div>
    </Modal>
  )
}

// 驳回弹窗：结构化类型（5 类）+ 原因；两者齐备前「确认驳回」禁用。
export function FaceReviewRejectModal({ open, record, submitting, onSubmit, onCancel }) {
  const [session, setSession] = useState(null)
  const [rejectCode, setRejectCode] = useState('')
  const [reason, setReason] = useState('')
  const [formError, setFormError] = useState('')

  const sessionKey = open && record ? `${record.batch_id}:reject` : null
  if (sessionKey !== session) {
    setSession(sessionKey)
    setRejectCode('')
    setReason('')
    setFormError('')
  }

  const gate = validateRejectForm({ rejectCode, reason })

  const handleOk = () => {
    if (!gate.ok) {
      setFormError(gate.message)
      return
    }
    onSubmit(buildRejectPayload({ rejectCode, reason }))
  }

  return (
    <Modal
      open={open}
      width={560}
      title="驳回核身申请"
      okText="确认驳回"
      cancelText="取消"
      onOk={handleOk}
      onCancel={onCancel}
      okButtonProps={{ danger: true, loading: submitting, disabled: !gate.ok, 'data-testid': 'reject-submit' }}
    >
      <div data-testid="reject-modal">
        <Text type="secondary" style={{ display: 'block', marginBottom: 8 }}>
          驳回类型与原因都会展示给顾客。姓名与身份证不一致请选择「姓名与身份证不一致」。
        </Text>
        <Select
          className="reject-code-select"
          value={rejectCode || undefined}
          onChange={setRejectCode}
          options={REJECT_CODE_OPTIONS}
          placeholder="驳回类型（必选）"
          style={{ width: '100%', marginBottom: 12 }}
        />
        <Input.TextArea
          id="reject-reason"
          rows={3}
          value={reason}
          onChange={(e) => setReason(e.target.value)}
          placeholder="驳回原因（必填，将展示给顾客并写入审核备注）"
          maxLength={200}
          showCount
        />
        <div style={{ marginTop: 12 }}>
          <Tag color="orange">顾客可见：类型标签 + 处理指引</Tag>
        </div>
        {!gate.ok && formError && (
          <div style={{ marginTop: 8 }}>
            <Text type="danger">{formError}</Text>
          </div>
        )}
      </div>
    </Modal>
  )
}
