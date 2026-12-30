// #3267：库管工作台「确认收货 / 归还验收」的校验与载荷判定（纯函数，无 React/antd 依赖，
// 可被 `node --test` 直测）。
//
// 口径来源（Accepted Plan D3/D7 + docs/spec/api/api.md §6.15/§6.16）：
//   * 两处 PUT 的 `photos` 均为必填：字段**缺省** → 400「参数不合法：照片不能为空」
//     （空数组 `[]` 能通过 binding，但违背 #1720「收货必须上传照片」，故前端按 ≥1 张把关）；
//   * `condition` 不进载荷：服务端由 `damage_amount` 推导（>0 → damaged，=0 → good）。
//     因此「拒绝」必须携带 >0 的赔偿金额，否则订单会被改写成「通过」并自动退款；
//   * 照片上限 10 张与移动端「拍照存档（强制）」一致（docs/spec/ui/ui.md §3.12）。

export const ACCEPTANCE_PHOTO_MIN = 1;
export const ACCEPTANCE_PHOTO_MAX = 10;

export const ACCEPTANCE_MESSAGES = {
  photosRequired: '请先至少上传 1 张照片',
  photosTooMany: `最多上传 ${ACCEPTANCE_PHOTO_MAX} 张照片`,
  damageRequired: '请填写赔偿金额',
  damageTooPrecise: '赔偿金额最多两位小数',
};

function toTrimmedString(value) {
  if (value === null || value === undefined) return '';
  return String(value).trim();
}

/**
 * 归还验收使用的乐器序列号：显式传入（扫码路径）优先，其次行内 `record.instrument_sn`。
 * 两者都为空/纯空白时返回 `''`，由调用方决定是否 prompt 兜底（#3567）。
 *
 * @param {{ explicitSn?: unknown, recordSn?: unknown }} input
 * @returns {string}
 */
export function resolveInspectInstrumentSn({ explicitSn, recordSn } = {}) {
  const explicit = toTrimmedString(explicitSn);
  if (explicit !== '') return explicit;
  return toTrimmedString(recordSn);
}

/**
 * 统一清洗上传结果：去空白、去空值、保序去重。
 * @param {unknown} urls
 * @returns {string[]}
 */
export function collectPhotoUrls(urls) {
  if (!Array.isArray(urls)) return [];
  const seen = new Set();
  const collected = [];
  for (const raw of urls) {
    const url = toTrimmedString(raw);
    if (url === '' || seen.has(url)) continue;
    seen.add(url);
    collected.push(url);
  }
  return collected;
}

/**
 * #3820：赔偿金额输入即时净化（供 InputNumber.parser 与受控 state 使用）。
 * 只保留数字与小数分隔符，剥离汉字/字母/负号/空格/¥ 等非数字；只保留第一个小数点；
 * 小数部分最多两位（第 3 位起截断）；前导单独 `.` 归一为 `0.`。
 * 提交前仍由 validateAcceptance / buildReturnInspectBody 二次把关。
 *
 * @param {unknown} raw
 * @returns {string}
 */
export function sanitizeDamageAmountInput(raw) {
  if (raw === null || raw === undefined) return '';
  const digits = String(raw).replace(/[^0-9.]/g, '');
  if (digits === '') return '';
  const firstDot = digits.indexOf('.');
  if (firstDot < 0) return digits;
  const intPart = digits.slice(0, firstDot);
  const fracDigits = digits.slice(firstDot + 1).replace(/\./g, '');
  const intNorm = intPart === '' ? '0' : intPart;
  if (fracDigits === '') return `${intNorm}.`;
  return `${intNorm}.${fracDigits.slice(0, 2)}`;
}

// 赔偿金额：必须是有限数且 > 0（0 会被服务端改写成 good），最多两位小数。
function parseDamageAmount(rawValue) {
  const text = toTrimmedString(rawValue);
  if (text === '') return { ok: false, error: ACCEPTANCE_MESSAGES.damageRequired };

  const numeric = Number(text);
  if (!Number.isFinite(numeric) || numeric <= 0) {
    return { ok: false, error: ACCEPTANCE_MESSAGES.damageRequired };
  }
  // 浮点表示误差容忍（如 0.1 + 0.2）：允许 1e-9 内的偏差。
  if (Math.abs(numeric * 100 - Math.round(numeric * 100)) > 1e-9) {
    return { ok: false, error: ACCEPTANCE_MESSAGES.damageTooPrecise };
  }
  return { ok: true, value: numeric };
}

/**
 * 表单判定（不含 IO）。
 *
 * @param {{ mode?: string, decision?: string, photoCount?: unknown, damageAmountYuan?: unknown }} input
 *   mode: 'delivery'（确认收货）| 'inspect'（归还验收）；decision: 'pass' | 'reject'（delivery 忽略）
 * @returns {{ ok: boolean, errors: Record<string, string>, disabledReason: string, damageAmountYuan: number }}
 *   disabledReason 为「按钮禁用时必须展示给用户的前置条件」，无则空串。
 */
export function validateAcceptance({ mode, decision, photoCount, damageAmountYuan } = {}) {
  const count = Number(photoCount);
  const safeCount = Number.isFinite(count) ? count : 0;
  const errors = {};

  if (safeCount < ACCEPTANCE_PHOTO_MIN) {
    errors.photos = ACCEPTANCE_MESSAGES.photosRequired;
  } else if (safeCount > ACCEPTANCE_PHOTO_MAX) {
    errors.photos = ACCEPTANCE_MESSAGES.photosTooMany;
  }

  const isReject = mode === 'inspect' && decision === 'reject';
  let amount = 0;
  if (isReject) {
    const parsed = parseDamageAmount(damageAmountYuan);
    if (!parsed.ok) errors.damage_amount = parsed.error;
    else amount = parsed.value;
  }

  const disabledReason = errors.photos || errors.damage_amount || '';
  return {
    ok: Object.keys(errors).length === 0,
    errors,
    disabledReason,
    damageAmountYuan: amount,
  };
}

/**
 * 确认收货载荷（字段名逐字对齐 docs/spec/api/api.md §6.15）。
 * @param {{ deliveredAtIso?: string, photoUrls?: unknown }} input
 */
export function buildDeliveryBody({ deliveredAtIso, photoUrls } = {}) {
  return {
    delivered_at: deliveredAtIso,
    photos: collectPhotoUrls(photoUrls),
  };
}

/**
 * 归还验收载荷（字段名逐字对齐 docs/spec/api/api.md §6.16；不含 `condition`）。
 * 拒绝路径金额非法时直接抛错，绝不静默落 0（0 会被服务端改写成 good）。
 *
 * @param {{ instrumentSn?: unknown, scanTimeIso?: string, decision?: string,
 *           photoUrls?: unknown, damageAmountYuan?: unknown, notes?: unknown }} input
 */
export function buildReturnInspectBody({
  instrumentSn,
  scanTimeIso,
  decision,
  photoUrls,
  damageAmountYuan,
  notes,
} = {}) {
  let damageAmount = 0;
  if (decision === 'reject') {
    const parsed = parseDamageAmount(damageAmountYuan);
    if (!parsed.ok) throw new Error(parsed.error);
    damageAmount = parsed.value;
  }

  return {
    instrument_sn: toTrimmedString(instrumentSn),
    scan_time: scanTimeIso,
    photos: collectPhotoUrls(photoUrls),
    damage_amount: damageAmount,
    notes: toTrimmedString(notes),
  };
}
