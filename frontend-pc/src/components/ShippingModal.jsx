import { useEffect } from 'react';
import { Alert, Form, Input, Modal } from 'antd';
import { normalizeShippingForm, SHIPPING_FIELD_MAX_LEN } from '../utils/shippingForm';

// #3266：库管工作台「发货」的唯一录入入口。
// 取代原先连弹 3 次浏览器原生 prompt()（单号/快递公司/物流费）——三字段同屏、可回看修改、
// 就地校验、后端失败文案留在对话框内、取消不发请求。
//
// 责任边界：本组件只做采集与就地校验（normalizeShippingForm）；请求与状态刷新由父层
// WarehouseManagement.handleUpdateShipping 承担，错误文案由父层通过 errorMessage 回传。
export default function ShippingModal({ open, order, submitting, errorMessage, onSubmit, onCancel }) {
  const [form] = Form.useForm();

  // 关闭后清空，避免下次打开残留上一次（可能是失败订单）的单号。
  useEffect(() => {
    if (!open) form.resetFields();
  }, [open, form]);

  const applyFieldErrors = (errors) => {
    form.setFields(
      Object.keys(errors).map((name) => ({ name, errors: [errors[name]] })),
    );
  };

  const handleOk = () => {
    const result = normalizeShippingForm(form.getFieldsValue(), new Date().toISOString());
    if (!result.ok) {
      applyFieldErrors(result.errors);
      return;
    }
    onSubmit(result.payload);
  };

  const handleCancel = () => {
    form.resetFields();
    onCancel();
  };

  const orderNo = order && order.order_no ? order.order_no : '';

  return (
    <Modal
      open={open}
      title={`发货 · ${orderNo}`}
      okText="提交发货"
      cancelText="取消"
      confirmLoading={!!submitting}
      maskClosable={false}
      onOk={handleOk}
      onCancel={handleCancel}
      afterClose={() => form.resetFields()}
    >
      {errorMessage ? (
        <div data-testid="shipping-error" style={{ marginBottom: 12 }}>
          <Alert type="error" showIcon message={errorMessage} />
        </div>
      ) : null}
      <Form form={form} layout="vertical" preserve={false}>
        <Form.Item label="物流单号" name="tracking_number">
          <Input placeholder="请输入物流单号" maxLength={SHIPPING_FIELD_MAX_LEN} allowClear />
        </Form.Item>
        <Form.Item label="快递公司" name="company">
          <Input placeholder="请输入快递公司" maxLength={SHIPPING_FIELD_MAX_LEN} allowClear />
        </Form.Item>
        <Form.Item label="物流费" name="shipping_fee">
          <Input placeholder="无运费可留空" inputMode="decimal" addonAfter="元" allowClear />
        </Form.Item>
      </Form>
    </Modal>
  );
}
