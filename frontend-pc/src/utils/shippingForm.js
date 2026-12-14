// #3266：「发货」表单的校验与载荷判定（纯函数，无 React/antd 依赖，可被 node --test 直测）。
//
// 口径来源（Accepted Plan Decision Lock D2/D3/D4）：
//   * 请求体字段与单位由后端 `PUT /api/warehouse/orders/:id/shipping` 决定
//     （`tracking_number` / `company` / `shipped_at` 必填，`shipping_fee` 可选，单位=元）；
//   * `orders.tracking_number` / `orders.courier_company` 均为 `varchar(100)`，
//     前端用同一上限做 UX 前置校验（后端仍为权威）；
//   * `shipping_fee` 留空 = 0，前端不做分↔元换算（换算 `models.FromYuan` 在服务端）。

export const SHIPPING_FIELD_MAX_LEN = 100;

const MESSAGES = {
  trackingRequired: '请输入物流单号',
  trackingTooLong: `物流单号不能超过 ${SHIPPING_FIELD_MAX_LEN} 个字符`,
  companyRequired: '请输入快递公司',
  companyTooLong: `快递公司不能超过 ${SHIPPING_FIELD_MAX_LEN} 个字符`,
  feeNotPositive: '物流费必须是 0 或正数',
  feeTooPrecise: '物流费最多两位小数',
};

function toTrimmedString(value) {
  if (value === null || value === undefined) return '';
  return String(value).trim();
}

// 物流费：留空（空串/纯空白/null/undefined）→ 0；其余必须是有限、非负、两位小数内可表示。
function parseShippingFee(rawValue) {
  const text = toTrimmedString(rawValue);
  if (text === '') return { ok: true, value: 0 };

  const numeric = Number(text);
  if (!Number.isFinite(numeric) || numeric < 0) {
    return { ok: false, error: MESSAGES.feeNotPositive };
  }
  // 浮点表示误差容忍（如 0.1 + 0.2）：允许 1e-9 内的偏差。
  if (Math.abs(numeric * 100 - Math.round(numeric * 100)) > 1e-9) {
    return { ok: false, error: MESSAGES.feeTooPrecise };
  }
  return { ok: true, value: numeric };
}

/**
 * 校验发货表单并生成请求载荷。
 *
 * @param {{ tracking_number?: unknown, company?: unknown, shipping_fee?: unknown }} values
 * @param {string} shippedAtIso 调用方提供的发货时间（ISO 串）
 * @returns {{ ok: true, payload: { tracking_number: string, company: string, shipping_fee: number, shipped_at: string } }
 *          | { ok: false, errors: Record<string, string> }}
 */
export function normalizeShippingForm(values, shippedAtIso) {
  const source = values && typeof values === 'object' ? values : {};
  const trackingNumber = toTrimmedString(source.tracking_number);
  const company = toTrimmedString(source.company);
  const errors = {};

  if (!trackingNumber) {
    errors.tracking_number = MESSAGES.trackingRequired;
  } else if (trackingNumber.length > SHIPPING_FIELD_MAX_LEN) {
    errors.tracking_number = MESSAGES.trackingTooLong;
  }

  if (!company) {
    errors.company = MESSAGES.companyRequired;
  } else if (company.length > SHIPPING_FIELD_MAX_LEN) {
    errors.company = MESSAGES.companyTooLong;
  }

  const fee = parseShippingFee(source.shipping_fee);
  if (!fee.ok) errors.shipping_fee = fee.error;

  if (Object.keys(errors).length > 0) {
    return { ok: false, errors };
  }

  return {
    ok: true,
    payload: {
      tracking_number: trackingNumber,
      company,
      shipping_fee: fee.value,
      shipped_at: shippedAtIso,
    },
  };
}
