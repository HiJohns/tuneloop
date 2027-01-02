// #3298：PC 实名审核的通过/驳回对话框（受控组件，表单状态内聚）。
//
// 通过弹窗强制「姓名与身份证一致」的显式确认（注册核身批次）：
//   * 证件照对照：正面/反面以 antd `Image` 展示（点击可放大预览）；
//   * 待确认姓名：未采录 = 5 项输入；已采录 = 只读摘要；
//   * 勾选框默认不勾选，未勾选时「通过」禁用（后端 400 双保险）。
// #3826：审核对话框内含「拒绝」「通过」两个按钮；「拒绝」叠出既有驳回对话框。
// #3562：第二证件复审批次只复核第二证件照与用户所选类型（只读展示、无类型选择、无介绍信、不要求姓名确认）。
// 驳回弹窗要求结构化类型（5 类）；仅「其他（见审核备注）」必填原因（#3547），提交载荷 `{reject_code, reason}`。
//
// 运行时行为（渲染/点击/载荷）由 scripts/verify-3298.mjs 的真实 DOM 证据承担（R4/R5）。
import { useState } from 'react'
import { Button, Checkbox, Image, Input, Modal, Select, Space, Tag, Typography } from 'antd'
import {
  NAME_CONFIRM_HINT,
  NAME_CONFIRM_LABEL,
  rejectCodeOptionsForKind,
  secondDocTypeLabel,
  buildApprovePayload,
  buildRejectPayload,
  canSubmitApprove,
  validateRejectForm,
} from '../utils/faceReviewCheck'
import { faceReviewQueueLabel, faceReviewReviewTitle, faceReviewRejectTitle } from '../utils/faceReviewKind'
import { formatBeijingDateTimeShort } from '../utils/date'

const { Text } = Typography

const labelStyle = { width: 90, display: 'inline-block' }

// #3518: 最近核身/注册核身批次素材按扩展名分流照片与视频。
const FACE_CAPTURE_VIDEO_RE = /\.(mp4|mov|webm)(\?|$)/i

function secondDocCaptureKindLabel(kind) {
  if (!kind || kind === 'registration') return '注册核身'
  if (kind === 'identity') return '身份证复审'
  return kind
}

function SecondDocFaceCapture({ capture }) {
  if (!capture) {
    return (
      <div data-testid="second-doc-face-capture" style={{ marginTop: 16 }}>
        <Text type="secondary" style={{ display: 'block' }}>最近核身/注册核身批次自拍照片与视频</Text>
        <Text type="secondary" style={{ display: 'block', marginTop: 4 }}>最近核身/注册核身批次：无</Text>
      </div>
    )
  }
  const urls = Array.isArray(capture.selfie_urls) ? capture.selfie_urls : []
  const photos = urls.filter((u) => u && !FACE_CAPTURE_VIDEO_RE.test(u))
  const videos = urls.filter((u) => u && FACE_CAPTURE_VIDEO_RE.test(u))
  return (
    <div data-testid="second-doc-face-capture" style={{ marginTop: 16 }}>
      <Text type="secondary" style={{ display: 'block', marginBottom: 4 }}>最近核身/注册核身批次自拍照片与视频</Text>
      <Text type="secondary" style={{ display: 'block', marginBottom: 8 }}>
        来源批次：{capture.batch_id} · {secondDocCaptureKindLabel(capture.kind)} · 提交时间：{formatBeijingDateTimeShort(capture.submitted_at)}
      </Text>
      <Text type="secondary" style={{ display: 'block', marginBottom: 4 }}>自拍照片</Text>
      {photos.length > 0 ? (
        <Space size={12} style={{ marginBottom: 12 }} wrap>
          {photos.map((url, index) => (
            <Image
              key={`${url}-${index}`}
              src={url}
              width={180}
              height={120}
              style={{ objectFit: 'cover', borderRadius: 4, background: '#f4f4f5' }}
              preview={{ src: url }}
            />
          ))}
        </Space>
      ) : (
        <Text type="secondary" style={{ display: 'block', marginBottom: 12 }}>无</Text>
      )}
      <Text type="secondary" style={{ display: 'block', marginBottom: 4 }}>自拍视频</Text>
      {videos.length > 0 ? (
        <Space size={12} wrap>
          {videos.map((url, index) => (
            <video
              key={`${url}-${index}`}
              src={url}
              controls
              preload="metadata"
              style={{ width: 220, height: 140, borderRadius: 4, background: '#000' }}
            />
          ))}
        </Space>
      ) : (
        <Text type="secondary" style={{ display: 'block' }}>无</Text>
      )}
    </div>
  )
}

// 证件照对照：#3162 起 second_doc 复审批次只展示第二证件照（无类型/介绍信）。
function IDPhotoCompare({ photos, variant }) {
  const isSecondDoc = variant === 'second_doc'
  if (!photos || photos.length === 0) {
    return <Text type="secondary">{isSecondDoc ? '该批次未返回第二证件照' : '该批次未上传证件照'}</Text>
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
            {isSecondDoc
              ? `第二证件照${photos.length > 1 ? `（${index + 1}）` : ''}`
              : index === 0 ? '证件照正面' : index === 1 ? '证件照反面' : `证件照（${index + 1}）`}
          </Text>
        </Space>
      ))}
    </Space>
  )
}

// #3825: 第二证件复审比对区——第一证件审核通过后用身份证正面与第二证件照比对。
// 只展示身份证正面（id_front_photo），不展示反面或其他资料；缺失正面显示占位。
function SecondDocCompare({ record }) {
  const frontUrl = record && record.id_front_photo
  const photos = Array.isArray(record && record.id_photos) ? record.id_photos : []
  return (
    <div data-testid="second-doc-compare" style={{ marginTop: 12 }}>
      <Space size={24} align="start" wrap>
        <Space direction="vertical" size={4}>
          <Text type="secondary" style={{ fontSize: 12 }}>身份证正面</Text>
          {frontUrl ? (
            <Image
              src={frontUrl}
              width={180}
              height={120}
              style={{ objectFit: 'cover', borderRadius: 4, background: '#f4f4f5' }}
              preview={{ src: frontUrl }}
            />
          ) : (
            <Text type="secondary">未返回身份证正面照片</Text>
          )}
        </Space>
        <Space direction="vertical" size={4}>
          <Text type="secondary" style={{ fontSize: 12 }}>第二证件照</Text>
          {photos.length > 0 ? (
            <Space size={12} wrap>
              {photos.map((url, index) => (
                <Image
                  key={`${url}-${index}`}
                  src={url}
                  width={180}
                  height={120}
                  style={{ objectFit: 'cover', borderRadius: 4, background: '#f4f4f5' }}
                  preview={{ src: url }}
                />
              ))}
            </Space>
          ) : (
            <Text type="secondary">未返回第二证件照</Text>
          )}
        </Space>
      </Space>
    </div>
  )
}

// 审核对话框（#3826）。onSubmit 只在门控通过时被调用，载荷由 buildApprovePayload 唯一生成；
// onReject 叠出驳回对话框（取消驳回只关驳回框，审核框保留）。
export function FaceReviewReviewModal({ open, record, submitting, onSubmit, onReject, onCancel }) {
  const [session, setSession] = useState(null)
  const [nameConfirmed, setNameConfirmed] = useState(false)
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
      title={faceReviewReviewTitle(record)}
      onCancel={onCancel}
      footer={[
        <Button
          key="reject"
          danger
          data-testid="review-reject"
          disabled={submitting}
          onClick={onReject}
        >
          拒绝
        </Button>,
        <Button
          key="approve"
          type="primary"
          data-testid="approve-submit"
          loading={submitting}
          disabled={!gate.ok}
          onClick={handleOk}
        >
          通过
        </Button>,
      ]}
    >
      <div data-testid="review-modal">
      <div data-testid="approve-modal">
        <Tag data-testid="approve-kind-label" style={{ marginBottom: 8 }}>
          {faceReviewQueueLabel(record && record.kind)}
        </Tag>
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
            {/* #3562：第二证件复审只复核第二证件照与用户所选类型（只读展示，不提供类型选择）。
                D1：该批次无姓名录入对象，不要求姓名一致性确认。 */}
            <Text type="secondary" style={{ display: 'block', marginBottom: 8 }}>
              第二证件复审：请核对第二证件照内容与用户所选类型（只读展示，不涉及姓名录入核对）。确认无误后通过即完成认证。
            </Text>
            <Text style={{ display: 'block', marginBottom: 8 }}>
              <Text type="secondary">用户姓名：</Text>
              <Text strong data-testid="second-doc-user-name">{record.user_name || '-'}</Text>
            </Text>
            <IDPhotoCompare photos={record && record.id_photos} variant="second_doc" />
            <SecondDocCompare record={record} />
            {record && record.id_photo_other_type ? (
              <Text type="secondary" style={{ display: 'block', marginTop: 12 }} data-testid="second-doc-history-type">
                第二证件类型：{secondDocTypeLabel(record.id_photo_other_type)}（用户提交，只读）
              </Text>
            ) : (
              <Text type="secondary" style={{ display: 'block', marginTop: 12 }} data-testid="second-doc-type-unset">
                第二证件类型：未指定（历史数据）
              </Text>
            )}
            {record && record.intro_letter_url && (
              <div style={{ marginTop: 12 }}>
                <Text type="secondary" style={{ display: 'block', marginBottom: 4 }}>历史介绍信（只读）：</Text>
                <Image
                  src={record.intro_letter_url}
                  width={80}
                  height={80}
                  style={{ objectFit: 'cover', borderRadius: 4 }}
                  preview={{ src: record.intro_letter_url }}
                />
              </div>
            )}
            <SecondDocFaceCapture capture={record && record.latest_face_capture} />
          </div>
        )}
        {!gate.ok && formError && (
          <div style={{ marginTop: 8 }}>
            <Text type="danger">{formError}</Text>
          </div>
        )}
      </div>
      </div>
    </Modal>
  )
}

// 驳回弹窗：必须选结构化类型（5 类）；仅「其他（见审核备注）」必填原因（#3547）。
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

  const recordKind = record && record.kind
  const gate = validateRejectForm({ rejectCode, reason, kind: recordKind })
  const isOther = rejectCode === 'other'
  const otherReasonMissing = isOther && String(reason || '').trim() === ''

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
      title={faceReviewRejectTitle(record)}
      okText="确认驳回"
      cancelText="取消"
      onOk={handleOk}
      onCancel={onCancel}
      okButtonProps={{ danger: true, loading: submitting, disabled: !gate.ok, 'data-testid': 'reject-submit' }}
    >
      <div data-testid="reject-modal">
        <Tag data-testid="reject-kind-label" style={{ marginBottom: 8 }}>
          {faceReviewQueueLabel(record && record.kind)}
        </Tag>
        {record && record.kind === 'second_doc' && (
          record.id_photo_other_type ? (
            <Text type="secondary" style={{ display: 'block', marginBottom: 8 }} data-testid="second-doc-history-type">
              第二证件类型：{secondDocTypeLabel(record.id_photo_other_type)}（用户提交，只读）
            </Text>
          ) : (
            <Text type="secondary" style={{ display: 'block', marginBottom: 8 }} data-testid="second-doc-type-unset">
              第二证件类型：未指定（历史数据）
            </Text>
          )
        )}
        {record && record.kind === 'second_doc' && (
          <SecondDocCompare record={record} />
        )}
        <Text type="secondary" style={{ display: 'block', marginBottom: 8 }}>
          驳回类型会展示给顾客；仅「其他（见审核备注）」需要填写驳回原因/审核备注。
        </Text>
        <Select
          className="reject-code-select"
          value={rejectCode || undefined}
          onChange={setRejectCode}
          options={rejectCodeOptionsForKind(recordKind)}
          placeholder="驳回类型（必选）"
          style={{ width: '100%', marginBottom: 12 }}
        />
        <Input.TextArea
          id="reject-reason"
          rows={3}
          value={reason}
          onChange={(e) => setReason(e.target.value)}
          placeholder={isOther
            ? '驳回原因（必填，将展示给顾客并写入审核备注）'
            : '审核备注（选填，仅供内部留痕；标准驳回类型无需填写）'}
          maxLength={200}
          showCount
        />
        {otherReasonMissing && (
          <div style={{ marginTop: 6 }} data-testid="reject-other-reason-hint">
            <Text type="danger">选择「其他」时请填写驳回原因</Text>
          </div>
        )}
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
