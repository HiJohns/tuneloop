// #3876: merged identity review dialog (row-level accept/reject/retain,
// confirm/cancel, token CAS). Controlled component; payload via util.
import { useState } from 'react'
import { Button, Checkbox, Image, Input, Modal, Select, Space, Tag, Typography } from 'antd'
import {
  NAME_CONFIRM_HINT,
  NAME_CONFIRM_LABEL,
  REJECT_CODE_OPTIONS,
  SECOND_DOC_REJECT_CODE_OPTIONS,
  SECOND_DOC_TYPE_LABELS,
  buildMergedReviewPayload,
  canSubmitMergedReview,
  reviewTargetLabel,
  secondDocTypeLabel,
} from '../utils/faceReviewCheck'
import { faceReviewReviewTitle } from '../utils/faceReviewKind'

const { Text } = Typography
const labelStyle = { width: 96, display: 'inline-block' }
const FACE_CAPTURE_VIDEO_RE = /\.(mp4|mov|webm)(\?|$)/i

function normalizeOptions(options) {
  return (options || []).map((o) => (typeof o === 'string' ? { value: o, label: o } : o))
}

function DecisionButtons({ value, onChange, testPrefix, labels = ['接受', '拒绝'], values = ['accepted', 'rejected'] }) {
  return (
    <Space data-testid={`${testPrefix}-decision`}>
      {values.map((v, i) => (
        <Button
          key={v}
          size="small"
          type={value === v ? 'primary' : 'default'}
          danger={v !== values[0]}
          data-testid={`${testPrefix}-${v === 'accepted' ? 'accept' : v === 'rejected' ? 'reject' : v === 'retained' ? 'retain' : v}`}
          onClick={() => onChange(v)}
        >
          {labels[i]}
        </Button>
      ))}
    </Space>
  )
}

function RejectForm({ kind, code, reason, onCode, onReason, testIdPrefix }) {
  const options = normalizeOptions(kind === 'second_doc' ? SECOND_DOC_REJECT_CODE_OPTIONS : REJECT_CODE_OPTIONS)
  const isOther = code === 'other'
  return (
    <div style={{ marginTop: 8 }} data-testid={`${testIdPrefix}-reject-form`}>
      <Select
        data-testid={`${testIdPrefix}-reject-code`}
        className="reject-code-select"
        value={code || undefined}
        onChange={onCode}
        options={options}
        placeholder="拒绝理由（必选）"
        style={{ width: '100%', marginBottom: 8 }}
      />
      <Input.TextArea
        data-testid={`${testIdPrefix}-reject-reason`}
        id={`${testIdPrefix}-reject-reason`}
        rows={2}
        value={reason}
        onChange={(e) => onReason(e.target.value)}
        placeholder={isOther ? '拒绝原因（必填）' : '审核备注（选填，仅供内部留痕）'}
        maxLength={200}
      />
    </div>
  )
}

export function FaceReviewReviewModal({ open, record, submitting, onConfirm, onSubmit, onCancel }) {
  const [session, setSession] = useState(null)
  const [primaryDecision, setPrimaryDecision] = useState('')
  const [secondDecision, setSecondDecision] = useState('')
  const [nameConfirmed, setNameConfirmed] = useState(false)
  const [realName, setRealName] = useState('')
  const [idCardNo, setIdCardNo] = useState('')
  const [idCardExpire, setIdCardExpire] = useState('')
  const [idCardAuthority, setIdCardAuthority] = useState('')
  const [idCardAddress, setIdCardAddress] = useState('')
  const [primaryRejectCode, setPrimaryRejectCode] = useState('')
  const [primaryRejectReason, setPrimaryRejectReason] = useState('')
  const [secondRejectCode, setSecondRejectCode] = useState('')
  const [secondRejectReason, setSecondRejectReason] = useState('')
  const [formError, setFormError] = useState('')

  const sessionKey = open && record ? `${record.batch_id || ''}:${record.session_token || ''}` : null
  if (sessionKey !== session) {
    setSession(sessionKey)
    setPrimaryDecision('')
    setSecondDecision('')
    setNameConfirmed(false)
    setRealName(record?.real_name || '')
    setIdCardNo('')
    setIdCardExpire('')
    setIdCardAuthority('')
    setIdCardAddress('')
    setPrimaryRejectCode('')
    setPrimaryRejectReason('')
    setSecondRejectCode('')
    setSecondRejectReason('')
    setFormError('')
  }

  const isSecondOnly = Boolean(record) && record.kind === 'second_doc'
  const includesSecond = Boolean(record && (record.includes_second_doc || isSecondOnly))
  const secondKind = 'second_doc'

  const handlePrimaryDecision = (next) => {
    setPrimaryDecision(next)
    setFormError('')
    if (!includesSecond) return
    if (next === 'accepted' && secondDecision === 'retained') setSecondDecision('')
    if (next === 'rejected' && secondDecision === 'accepted') setSecondDecision('')
  }

  const gate = canSubmitMergedReview({
    record,
    primaryDecision,
    secondDecision,
    nameConfirmed,
    primaryRejectCode,
    primaryRejectReason,
    secondRejectCode,
    secondRejectReason,
    realName,
    idCardNo,
    idCardExpire,
    idCardAuthority,
    idCardAddress,
  })

  const handleConfirm = () => {
    if (!gate.ok) {
      setFormError(gate.message)
      return
    }
    const payload = buildMergedReviewPayload({
      record,
      sessionToken: record?.session_token,
      primaryDecision,
      secondDecision,
      nameConfirmed,
      primaryRejectCode,
      primaryRejectReason,
      secondRejectCode,
      secondRejectReason,
      realName,
      idCardNo,
      idCardExpire,
      idCardAuthority,
      idCardAddress,
    })
    const cb = onConfirm || onSubmit
    if (cb) cb(payload)
  }

  const selfieUrls = Array.isArray(record?.selfie_urls) ? record.selfie_urls : []
  const selfiePhotos = selfieUrls.filter((u) => u && !FACE_CAPTURE_VIDEO_RE.test(u))
  const selfieVideos = selfieUrls.filter((u) => u && FACE_CAPTURE_VIDEO_RE.test(u))
  const frontUrl = record?.id_photo_front || record?.primary?.id_photo_front || ''
  const backUrl = record?.id_photo_back || record?.primary?.id_photo_back || ''
  const otherUrl = record?.id_photo_other || record?.second_doc?.photo
    || (includesSecond ? (record?.id_photos || [])[2] : '')
  const docType = record?.second_doc_type || record?.id_photo_other_type || record?.second_doc?.type || ''
  const collected = Boolean(record && record.id_info_collected)
  // Unmount immediately when closed so cancel has zero side effects and a
  // subsequent start-review always mounts a fresh session dialog.
  if (!open) return null

  return (
    <Modal
      open={open}
      width={860}
      title={faceReviewReviewTitle(record)}
      onCancel={onCancel}
      footer={[
        <Button key="cancel" data-testid="review-cancel" disabled={submitting} onClick={onCancel}>
          取消
        </Button>,
        <Button
          key="confirm"
          type="primary"
          data-testid="review-confirm"
          loading={submitting}
          disabled={!gate.ok}
          onClick={handleConfirm}
        >
          确认
        </Button>,
      ]}
    >
      <div data-testid="review-modal">
        <Tag style={{ marginBottom: 8 }}>{reviewTargetLabel(record)}</Tag>
        <Text type="secondary" data-testid="review-session-target" style={{ marginLeft: 8 }}>
          {record?.review_target || reviewTargetLabel(record)}
        </Text>

        <div data-testid="review-media" style={{ marginTop: 12 }}>
          <Text type="secondary" style={{ display: 'block', marginBottom: 4 }}>本次认证自拍/视频</Text>
          <Space size={12} wrap>
            {selfiePhotos.map((url, i) => (
              <Image key={`sp-${i}`} src={url} width={140} height={96} style={{ objectFit: 'cover' }} preview={{ src: url }} />
            ))}
            {selfieVideos.map((url, i) => (
              <video key={`sv-${i}`} src={url} controls preload="metadata" style={{ width: 180, height: 110, background: '#000' }} />
            ))}
            {selfiePhotos.length === 0 && selfieVideos.length === 0 && <Text type="secondary">无</Text>}
          </Space>
        </div>

        {!isSecondOnly && (
          <div data-testid="primary-review-row" style={{ marginTop: 16, borderTop: '1px solid #f0f0f0', paddingTop: 12 }}>
            <Space align="start" size={24} wrap>
              <Space direction="vertical" size={8}>
                <Text type="secondary">身份证正面</Text>
                {frontUrl ? <Image src={frontUrl} width={180} height={120} style={{ objectFit: 'cover' }} preview={{ src: frontUrl }} /> : <Text type="secondary">无</Text>}
                <Text type="secondary">身份证反面</Text>
                {backUrl ? <Image src={backUrl} width={180} height={120} style={{ objectFit: 'cover' }} preview={{ src: backUrl }} /> : <Text type="secondary">无</Text>}
              </Space>
              <div style={{ flex: 1, minWidth: 320 }}>
                <DecisionButtons
                  value={primaryDecision}
                  onChange={handlePrimaryDecision}
                  testPrefix="primary"
                  labels={['接受', '拒绝']}
                  values={['accepted', 'rejected']}
                />
                {primaryDecision === 'accepted' && (
                  <div style={{ marginTop: 10 }} data-testid="primary-accept-form">
                    {collected ? (
                      <Space direction="vertical" size={4}>
                        <Text><Text type="secondary" style={labelStyle}>真实姓名</Text><Text strong>{record?.real_name || '-'}</Text></Text>
                        <Text><Text type="secondary" style={labelStyle}>身份证号</Text><Text strong>{record?.id_card_no_masked || '-'}</Text></Text>
                        <Text><Text type="secondary" style={labelStyle}>有效期</Text><Text>{record?.id_card_expire || '-'}</Text></Text>
                        <Text><Text type="secondary" style={labelStyle}>签发机关</Text><Text>{record?.id_card_authority || '-'}</Text></Text>
                        <Text><Text type="secondary" style={labelStyle}>住址</Text><Text>{record?.id_card_address || '-'}</Text></Text>
                      </Space>
                    ) : (
                      <Space direction="vertical" style={{ width: '100%' }} size={8}>
                        <Input data-testid="primary-real-name" value={realName} onChange={(e) => setRealName(e.target.value)} placeholder="真实姓名（必填）" />
                        <Input data-testid="primary-id-card-no" value={idCardNo} onChange={(e) => setIdCardNo(e.target.value)} placeholder="身份证号（必填，18 位）" maxLength={18} />
                        <Input data-testid="primary-id-card-expire" value={idCardExpire} onChange={(e) => setIdCardExpire(e.target.value)} placeholder="身份证有效期（必填）" maxLength={20} />
                        <Input data-testid="primary-id-card-authority" value={idCardAuthority} onChange={(e) => setIdCardAuthority(e.target.value)} placeholder="签发机关（必填）" maxLength={100} />
                        <Input data-testid="primary-id-card-address" value={idCardAddress} onChange={(e) => setIdCardAddress(e.target.value)} placeholder="证件住址（必填）" maxLength={200} />
                      </Space>
                    )}
                    <Checkbox
                      data-testid="name-consistent-checkbox"
                      checked={nameConfirmed}
                      onChange={(e) => setNameConfirmed(e.target.checked)}
                      style={{ marginTop: 10 }}
                    >
                      {NAME_CONFIRM_LABEL}
                    </Checkbox>
                    {!nameConfirmed && (
                      <div style={{ marginTop: 6 }}>
                        <Text type="danger" data-testid="name-confirm-hint">{NAME_CONFIRM_HINT}</Text>
                      </div>
                    )}
                  </div>
                )}
                {primaryDecision === 'rejected' && (
                  <RejectForm
                    kind="registration"
                    code={primaryRejectCode}
                    reason={primaryRejectReason}
                    onCode={setPrimaryRejectCode}
                    onReason={setPrimaryRejectReason}
                    testIdPrefix="primary"
                  />
                )}
              </div>
            </Space>
          </div>
        )}

        {includesSecond && (
          <div data-testid="second-doc-row" style={{ marginTop: 16, borderTop: '1px solid #f0f0f0', paddingTop: 12 }}>
            <Space align="start" size={24} wrap>
              <Space direction="vertical" size={6}>
                <Text type="secondary">第二证件照</Text>
                {otherUrl ? <Image src={otherUrl} width={180} height={120} style={{ objectFit: 'cover' }} preview={{ src: otherUrl }} /> : <Text type="secondary">无</Text>}
                <Text type="secondary" data-testid="second-doc-type-readonly">
                  类型：{docType ? (SECOND_DOC_TYPE_LABELS[docType] || secondDocTypeLabel(docType)) : secondDocTypeLabel('')}
                </Text>
              </Space>
              <div style={{ flex: 1, minWidth: 280 }}>
                {isSecondOnly || primaryDecision === 'accepted' ? (
                  <DecisionButtons
                    value={secondDecision}
                    onChange={setSecondDecision}
                    testPrefix="second"
                    labels={['接受', '拒绝']}
                    values={['accepted', 'rejected']}
                  />
                ) : primaryDecision === 'rejected' ? (
                  <DecisionButtons
                    value={secondDecision}
                    onChange={setSecondDecision}
                    testPrefix="second"
                    labels={['保留', '拒绝']}
                    values={['retained', 'rejected']}
                  />
                ) : (
                  <Text type="secondary">请先选择身份证审核结果</Text>
                )}
                {secondDecision === 'rejected' && (
                  <RejectForm
                    kind={secondKind}
                    code={secondRejectCode}
                    reason={secondRejectReason}
                    onCode={setSecondRejectCode}
                    onReason={setSecondRejectReason}
                    testIdPrefix="second"
                  />
                )}
              </div>
            </Space>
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

export const FaceReviewMergedModal = FaceReviewReviewModal

// Legacy export kept as a compatibility shim; the merged dialog owns row-level
// rejection forms, so the old nested reject modal is no longer used.
export function FaceReviewRejectModal() {
  return null
}
