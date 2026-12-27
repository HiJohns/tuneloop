// 后端错误消息统一解析器（#1675）
// 后端 message 是机器可读稳定标识（英文），前端在此集中翻译为用户友好中文。
// #2480：后端也可能给出面向用户的中文文案（如「网点名称已存在」），此时必须原样透传，
// 不能被 code 家族通用文案（40900「数据冲突，请刷新后重试」）遮蔽。
// 解析顺序（唯一出口 resolveErrorMessage）：
//   L1 ERROR_MESSAGE_MAP 精确英文键 → L2 可读中文 message 透传 → L3 code 家族兜底 →
//   L4 raw_message（**已不可达**：含 CJK 的文案在 L2 已返回；层名保留仅为兼容历史
//   断言/日志口径，不再有返回分支）→ L5 调用点 fallback。
// #2504：ASCII 机器串（如后端硬编码 `access denied`）一律不外溢，落到 code 家族或 fallback。
// #2560：5xx 的中文串不再「一律屏蔽」，改按**形态**判定——内部诊断形态（拼接 err.Error()）
// 走 code_map/fallback，固定用户文案（可操作提示）原样透传；判定表见 isInternalDiagnosticMessage。

// #3783：PC 后台不允许顾客登录，员工账户的 40312 提示必须引导至 H5/微信小程序，
// 不得提示「切换到顾客身份」。单一字面量 owner：ERROR_CODE_MAP 与后端旧中文 message
// 的 PC 映射（ERROR_MESSAGE_MAP）共用本常量。
const PC_STAFF_ORDER_BLOCKED_MESSAGE = '员工账户不支持在 PC 后台下单，请使用 H5 或微信小程序以顾客身份租赁'

// L2: code 家族 → 通用中文（兜底）
export const ERROR_CODE_MAP = {
  40000: '请求参数有误，请检查后重试',
  40001: '请求参数有误，请检查后重试',
  40002: '信息不完整，请补充必填项',
  40003: '操作不符合当前业务规则',
  40004: '数据已存在，请勿重复操作',
  40005: '当前状态不允许此操作',
  40006: '用户名或密码错误', // #2080
  40007: '账号未激活，请联系管理员', // #2080
  40008: '服务已停用，请联系管理员', // #2080
  40100: '登录状态异常，请重新登录',
  40101: '登录已过期，请重新登录',
  40102: '登录已过期，请重新登录',
  40104: '登录状态异常，请重新登录',
  40300: '暂无权限执行此操作',
  40301: '暂无权限执行此操作',
  40303: '暂无权限访问该页面', // #2504：personnel/权限中间件「权限范围不匹配」
  40312: PC_STAFF_ORDER_BLOCKED_MESSAGE, // #2964/#3783：顾客域下单端点身份门控（PC 引导 H5/微信小程序）
  40400: '未找到相关数据',
  40900: '数据冲突，请刷新后重试',
  40901: '数据冲突，请刷新后重试',
  // #3270：IAM 权威账号锁定（HTTP 423）。与 42900（本进程频控）互斥：后端
  // message 含动态剩余秒数时按 L2 原样透传，本行只在 message 缺失/机器串时兜底。
  42300: '账号已锁定，请稍后重试',
  42900: '操作过于频繁，请稍后再试',
  50000: '服务器开小差了，请稍后再试',
  50001: '服务暂不可用，请稍后再试',
  50002: '数据保存失败，请稍后再试',
  50003: '文件上传失败，请重试',
  50004: '数据保存失败，请稍后再试',
  // #2597：命名空间主组织配置异常（持久配置不变量违反，不可重试）——
  // 文案与后端 `CreateAdminTransitSite` 的 message 逐字一致。
  50014: '命名空间主组织配置异常（应为 1 个），请联系平台管理员处理',

  // #2598：上游 IAM 401/403/404（配置/权限/数据不一致）——持久失败，不可重试。
  // 文案必须与后端 `backend/handlers/iam_failure.go` 的 iamConfigErrorMessage 逐字一致。
  50015: '身份服务配置异常，请联系平台管理员处理',
  // #2708：多组织账号未选择组织（后端 50202 且 message 缺失时的兜底）
  50202: '登录上下文缺失（未选择组织），请重新登录',
}

// L1: 高频后端 message → 具体中文
export const ERROR_MESSAGE_MAP = {
  // #3783/#2964：后端 40312 仍返回固定旧中文 message；PC 解析层 L1 message_map
  // 先于 L2 中文透传，命中后统一显示 PC 新引导文案（避免绕过前置守卫时回吐旧口径）。
  '员工账户不支持下单，请切换到顾客身份后使用': PC_STAFF_ORDER_BLOCKED_MESSAGE,
  'invalid credentials': '用户名或密码错误', // #2080
  'account not active': '账号未激活，请联系管理员', // #2080
  'user id verification required': '用户未完成实名核身，请联系平台运营完成审核', // #1793 T5
  'instrument id is required': '缺少乐器信息',
  'instrument not found': '未找到乐器',
  'user not found': '未找到用户',
  'order not found': '未找到订单',
  'order_id is required': '缺少订单信息',
  'order id is required': '缺少订单信息',
  'site not found': '未找到网点',
  'tenant_id not found': '未找到租户信息',
  'Tenant ID is required': '缺少租户信息',
  'appeal not found': '未找到申诉记录',
  'ticket not found': '未找到维修工单',
  'ticket id required': '缺少工单信息',
  'forwarding session not found': '未找到流转记录',
  'property not found': '未找到属性',
  'setting key is required': '缺少配置项标识',
  'invalid side, must be front or back': '请选择正确的证件面',
  'sn is required': '请填写乐器序列号',
  'tracking number required': '请填写物流单号',
  'Merchant not found': '未找到商户',
  'merchant not found': '未找到商户',
  'Member not found': '未找到会员',
  'invalid parameters': '请求参数有误，请检查后重试',
  'invalid request': '请求参数有误，请检查后重试',
  'invalid request body': '请求参数有误，请检查后重试',
  'invalid id': '参数有误，请刷新后重试',
  'not found': '未找到相关数据',
  'failed to save payment record': '支付记录保存失败，请重试',
  'failed to create payment record': '支付创建失败，请重试',
  'failed to create payment': '支付创建失败，请重试',
  'failed to update order status': '订单状态更新失败，请重试',
  'failed to update instrument status': '乐器状态更新失败，请重试',
  'failed to update status': '状态更新失败，请重试',
  'failed to record status history': '状态记录保存失败，请重试',
  'failed to query pricing config': '价格配置读取失败，请重试',
  'user sync failed': '用户信息同步失败，请重试',
  'File upload failed': '文件上传失败，请重试',
  'invalid input': '输入有误，请检查后重试',
  '该手机号或邮箱已注册，请直接登录': '该手机号或邮箱已注册，请直接登录',
  'membership payment requires open_id': '暂无法发起支付，请重新登录后重试',
  'registration session not found or not pending': '注册会话已失效，请重新提交',
  'registration session expired, please resubmit': '注册会话已过期，请重新提交',
  'wx_user_not_found': '该微信尚未注册，请先注册会员',
  // #2241: instrument sort boundary (machine-readable English from backend)
  'already first': '已在最前',
  'already last': '已在最后',
  // #1798: instrument delete error messages (machine-readable English from backend)
  'instrument in use': '乐器正在使用中，无法删除',
  'instrument has linked orders': '乐器存在关联订单（历史交易），无法删除',
  'delete instrument failed': '删除乐器失败，请重试',
}

// #2480：判定后端 message 是否为「面向用户的可读文案」。
// 口径：字符串且含 CJK 统一表意文字（含扩展 A）。ASCII 串视为机器码，仍走 L1/L3 映射，
// 避免把后端英文技术串（如 `failed to load site: ...`）直接抛给用户。
const CJK_RE = /[\u3400-\u4dbf\u4e00-\u9fff]/

export function isHumanReadableMessage(message) {
  return typeof message === 'string' && CJK_RE.test(message)
}

// #2560：内部诊断形态表（唯一 owner 见 Accepted Plan D2；PC 与 mobile 逐字一致）。
// 小写化后 substring 匹配：后端把 err.Error() 拼进 5xx message 时几乎必然命中其一。
export const INTERNAL_DIAGNOSTIC_MARKERS = [
  'pq:',
  'sqlstate',
  'rpc error',
  'grpc:',
  'dial tcp',
  'connection refused',
  'connection reset',
  'no such host',
  'i/o timeout',
  'context deadline exceeded',
  'context canceled',
  'unexpected eof',
  'invalid memory address',
  'nil pointer',
  'panic:',
  'runtime error',
  'unsupported protocol scheme',
  'x509:',
  'cannot unmarshal',
  'record not found',
]

// 「中文前缀 + 冒号 + ASCII 尾串」= 拼接诊断的特征形态（固定用户文案不会长这样）。
// 方括号用 \u005B/\u005D 表示：字符类里的裸 [ ] 会被解析器当作类结束符（且 ESLint
// no-useless-escape 不允许简单转义）。语义与原字符类逐一等价（已用样本比对）。
const DIAGNOSTIC_TAIL_RE = /[：:]\s*[A-Za-z][A-Za-z0-9_.:@/'"()\u005B\u005D{}<>,;=+\-* ]{2,}$/

// #2560：5xx message 是否为「内部诊断形态」（命中则必须屏蔽，未命中才可透传）。
export function isInternalDiagnosticMessage(message) {
  if (typeof message !== 'string' || message.trim() === '') return false
  const lowered = message.toLowerCase()
  if (INTERNAL_DIAGNOSTIC_MARKERS.some((marker) => lowered.includes(marker))) return true
  return DIAGNOSTIC_TAIL_RE.test(message.trim())
}

function hasMessage(message) {
  return typeof message === 'string' && message.trim() !== ''
}

// 解析核心（层序唯一 owner）；返回 { text, layer } 便于断言「哪一层胜出」。
// layer ∈ message_map | human_message | code_map | raw_message（仅保留层名，不可达） | fallback
export function resolveErrorCore(result, options = {}) {
  const {
    codeMap = ERROR_CODE_MAP,
    messageMap = ERROR_MESSAGE_MAP,
    fallback = '操作失败，请重试',
  } = options
  if (!result) return { text: fallback, layer: 'fallback' }
  const { code, message } = result
  if (hasMessage(message) && messageMap[message]) return { text: messageMap[message], layer: 'message_map' }
  // #2497/#2560：5xx（code >= 50000）的中文串按**形态**判定——
  // 内部诊断（拼接 err.Error()）必须走 code_map/fallback 屏蔽；固定用户文案（可操作提示）
  // 原样透传，否则用户会失去处置指引（#2560 主诉）。
  const numericCode = Number(code)
  const isServerError = Number.isFinite(numericCode) && numericCode >= 50000
  if (isServerError && hasMessage(message) && isHumanReadableMessage(message)) {
    if (isInternalDiagnosticMessage(message)) {
      const mapped = codeMap[code] || codeMap[numericCode]
      return mapped ? { text: mapped, layer: 'code_map' } : { text: fallback, layer: 'fallback' }
    }
    return { text: message, layer: 'human_message' }
  }
  // #2480：可读中文文案优先于 code 家族通用文案（40900/40901 等）——
  // #2290/#2104 曾把 4091x 排除出 map，本单把规则升级为「含 CJK 即优先透传」。
  if (isHumanReadableMessage(message)) return { text: message, layer: 'human_message' }
  if (code && codeMap[code]) return { text: codeMap[code], layer: 'code_map' }
  // #2504 D8：L4 raw_message 返回分支已删除（不可达：含 CJK 的文案在 L2 已返回）。
  // 未知 code + ASCII 机器串（如 `access denied`）一律走 fallback，不直出后端技术串。
  return { text: fallback, layer: 'fallback' }
}

// 解析器（唯一出口）
export function resolveErrorMessage(result, fallback = '操作失败，请重试') {
  return resolveErrorCore(result, { fallback }).text
}
