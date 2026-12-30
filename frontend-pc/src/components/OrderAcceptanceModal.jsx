import { useEffect, useRef, useState } from 'react';
import { Alert, Button, Descriptions, Input, InputNumber, Modal, Radio, Space, Typography } from 'antd';
import { CameraOutlined, DeleteOutlined } from '@ant-design/icons';
import {
  ACCEPTANCE_PHOTO_MAX,
  sanitizeDamageAmountInput,
  validateAcceptance,
} from '../utils/warehouseAcceptance';

// #3267：库管工作台「确认收货 / 归还验收」的唯一录入入口。
// 取代原来「行内 prompt 取序列号 + 直接 PUT（不带 photos）」的调用链：后端自 #1720 起要求
// `photos` 必填，缺字段 → 400，核心仓库流程此前完全不可用。
//
// 责任边界：本组件只做采集与就地校验（validateAcceptance）；上传与业务请求由父层
// WarehouseManagement.submitAcceptance 承担，失败文案由父层通过 errorMessage 回传。
//
// 照片采集用浏览器原生文件选择器：桌面端可直接拍照/选文件，不依赖非标准的
// `getUserMedia` + `ImageCapture`（Safari/Firefox 缺失，桌面常无摄像头）。
// #3820：无损坏 / 有损坏共用同一个验收对话框，分支在表单内选择。
const MODE_COPY = {
  delivery: { title: '确认收货', okText: '确认收货' },
  inspect: { title: '归还验收' },
};

function normalizeDecision(value) {
  return value === 'reject' ? 'reject' : 'pass';
}

function copyFor(mode, decision) {
  if (mode === 'delivery') return MODE_COPY.delivery;
  return {
    title: MODE_COPY.inspect.title,
    okText: decision === 'reject' ? '提交定损' : '确认验收通过',
  };
}

export default function OrderAcceptanceModal({
  open,
  mode = 'delivery',
  decision: initialDecision = 'pass',
  orderNo = '',
  instrumentSn = '',
  submitting = false,
  errorMessage = '',
  onSubmit,
  onCancel,
}) {
  const [files, setFiles] = useState([]);
  const [previews, setPreviews] = useState([]);
  const [decision, setDecision] = useState(normalizeDecision(initialDecision));
  const [damageAmount, setDamageAmount] = useState('');
  const [valueFlavor, setValueFlavor] = useState(false);
  const [notes, setNotes] = useState('');
  const [limitWarning, setLimitWarning] = useState('');
  const inputRef = useRef(null);
  const damageInputRef = useRef(null);

  const isInspect = mode === 'inspect';
  const effectiveDecision = isInspect ? decision : 'pass';
  const isReject = isInspect && effectiveDecision === 'reject';
  const judgement = validateAcceptance({
    mode,
    decision: effectiveDecision,
    photoCount: files.length,
    damageAmountYuan: damageAmount,
  });
  const copy = copyFor(mode, effectiveDecision);

  const resetForm = () => {
    setFiles([]);
    setDamageAmount('');
    setNotes('');
    setLimitWarning('');
  };

  // 关闭后清空，避免下次打开残留上一次（可能是失败订单）的照片与金额。
  useEffect(() => {
    if (!open) resetForm();
  }, [open]);

  // 打开或父层初始选择变化时同步弹窗内的选择（父层校验入口作为初始快捷方式）。
  useEffect(() => {
    if (open) setDecision(normalizeDecision(initialDecision));
  }, [open, initialDecision]);

  // 缩略图预览：文件变化时重建 blob URL，并在下一次变化/卸载时释放，避免泄漏。
  useEffect(() => {
    const urls = files.map((file) => URL.createObjectURL(file));
    setPreviews(urls);
    return () => urls.forEach((url) => URL.revokeObjectURL(url));
  }, [files]);

  const handlePick = () => {
    if (inputRef.current) inputRef.current.click();
  };

  const handleFiles = (event) => {
    const selected = Array.from(event.target.files || []);
    // 允许再次选择同一文件（否则 value 不变不会触发 change）。
    event.target.value = '';
    if (selected.length === 0) return;
    setFiles((previous) => {
      const merged = [...previous, ...selected];
      if (merged.length > ACCEPTANCE_PHOTO_MAX) {
        setLimitWarning(`最多上传 ${ACCEPTANCE_PHOTO_MAX} 张照片`);
        return merged.slice(0, ACCEPTANCE_PHOTO_MAX);
      }
      setLimitWarning('');
      return merged;
    });
  };

  const handleRemove = (index) => {
    setFiles((previous) => previous.filter((_, position) => position !== index));
    setLimitWarning('');
  };

  const handleOk = () => {
    // 前置校验不通过 → 不发请求（照片缺失 / 有损坏分支金额非法）。
    if (!judgement.ok) return;
    if (onSubmit) onSubmit(files, judgement.damageAmountYuan, notes.trim(), effectiveDecision);
  };

  const handleDamageInput = (raw) => {
    const sanitized = sanitizeDamageAmountInput(raw);
    // 净化前后值相同（如输入被完全剥离的汉字）时切换受控值表示，强制 InputNumber
    // 以净化后的显示值重渲染，避免内部仍保留未净化文本。
    if (sanitized === damageAmount) setValueFlavor((flavor) => !flavor);
    setDamageAmount(sanitized);
    if (damageInputRef.current && damageInputRef.current.value !== sanitized) {
      damageInputRef.current.value = sanitized;
    }
  };

  const damageFieldValue = damageAmount === ''
    ? (valueFlavor ? '' : null)
    : (valueFlavor ? damageAmount : Number(damageAmount));

  const handleCancel = () => {
    resetForm();
    if (onCancel) onCancel();
  };

  return (
    <Modal
      open={open}
      title={`${copy.title} · ${orderNo}`}
      okText={copy.okText}
      cancelText="取消"
      confirmLoading={!!submitting}
      maskClosable={false}
      okButtonProps={{ disabled: !judgement.ok }}
      onOk={handleOk}
      onCancel={handleCancel}
      afterClose={resetForm}
      width={560}
    >
      {/* #3567：只读展示本次将使用的订单号与乐器序列号，供提交前核对（不提供编辑控件） */}
      <div data-testid="acceptance-summary" style={{ marginBottom: 12 }}>
        <Descriptions size="small" column={1} bordered>
          <Descriptions.Item label="订单号">
            <span data-testid="acceptance-order-no">{orderNo || '-'}</span>
          </Descriptions.Item>
          <Descriptions.Item label="乐器序列号">
            <span data-testid="acceptance-instrument-sn">{String(instrumentSn || '').trim() || '-'}</span>
          </Descriptions.Item>
        </Descriptions>
      </div>

      {errorMessage ? (
        <div data-testid="acceptance-error" style={{ marginBottom: 12 }}>
          <Alert type="error" showIcon message={errorMessage} />
        </div>
      ) : null}

      {isInspect ? (
        <div style={{ marginBottom: 12 }}>
          <Radio.Group
            data-testid="acceptance-decision-toggle"
            optionType="button"
            buttonStyle="solid"
            value={effectiveDecision}
            onChange={(event) => setDecision(normalizeDecision(event.target.value))}
          >
            <Radio.Button value="pass">无损坏</Radio.Button>
            <Radio.Button value="reject">有损坏</Radio.Button>
          </Radio.Group>
        </div>
      ) : null}

      <div style={{ marginBottom: 8 }}>
        <Typography.Text type="danger">必填，至少 1 张</Typography.Text>
        <Typography.Text type="secondary" style={{ marginLeft: 8 }}>
          最多 {ACCEPTANCE_PHOTO_MAX} 张
        </Typography.Text>
      </div>

      <input
        ref={inputRef}
        type="file"
        accept="image/*"
        multiple
        data-testid="acceptance-photo-input"
        style={{ display: 'none' }}
        onChange={handleFiles}
      />
      <Button icon={<CameraOutlined />} onClick={handlePick}>
        拍照 / 选择照片
      </Button>

      <div data-testid="acceptance-photo-list" style={{ marginTop: 8 }}>
        {files.length === 0 ? (
          <Typography.Text type="secondary">尚未选择照片</Typography.Text>
        ) : (
          <Typography.Text>已选 {files.length} 张</Typography.Text>
        )}
        {limitWarning ? (
          <Typography.Text type="warning" style={{ marginLeft: 8 }}>
            {limitWarning}
          </Typography.Text>
        ) : null}
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginTop: 8 }}>
          {previews.map((url, index) => (
            <div key={url} style={{ position: 'relative', width: 88 }}>
              <img
                src={url}
                alt={`收货/验收照片 ${index + 1}`}
                style={{ width: 88, height: 88, objectFit: 'cover', borderRadius: 6 }}
              />
              <Button
                size="small"
                danger
                type="text"
                icon={<DeleteOutlined />}
                aria-label={`移除第 ${index + 1} 张照片`}
                onClick={() => handleRemove(index)}
              />
            </div>
          ))}
        </div>
      </div>

      {isReject ? (
        <Space direction="vertical" style={{ width: '100%', marginTop: 12 }}>
          <div>
            <div style={{ marginBottom: 4 }}>
              <Typography.Text>赔偿金额（元）</Typography.Text>
            </div>
            <InputNumber
              ref={damageInputRef}
              prefix="¥"
              inputMode="decimal"
              stringMode
              min={0}
              step={0.01}
              precision={2}
              controls={false}
              data-testid="acceptance-damage-amount"
              style={{ width: '100%' }}
              value={damageFieldValue}
              parser={(text) => sanitizeDamageAmountInput(text)}
              formatter={(value) => (value === null || value === undefined ? '' : sanitizeDamageAmountInput(value))}
              onInput={handleDamageInput}
              onChange={(value) => setDamageAmount(sanitizeDamageAmountInput(value === null || value === undefined ? '' : value))}
              placeholder="必须大于 0，最多两位小数"
            />
            {judgement.errors.damage_amount ? (
              <div data-testid="acceptance-damage-error" style={{ marginTop: 4 }}>
                <Typography.Text type="danger">{judgement.errors.damage_amount}</Typography.Text>
              </div>
            ) : null}
          </div>
          <div>
            <div style={{ marginBottom: 4 }}>
              <Typography.Text>损坏描述</Typography.Text>
            </div>
            <Input.TextArea
              rows={2}
              data-testid="acceptance-notes"
              value={notes}
              onChange={(event) => setNotes(event.target.value)}
              placeholder="选填，说明损坏情况"
            />
          </div>
        </Space>
      ) : null}

      {judgement.disabledReason ? (
        <div data-testid="acceptance-disabled-reason" style={{ marginTop: 12 }}>
          <Typography.Text type="danger">{judgement.disabledReason}</Typography.Text>
        </div>
      ) : null}
    </Modal>
  );
}
