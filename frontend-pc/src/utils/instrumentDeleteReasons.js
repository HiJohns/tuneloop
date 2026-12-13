// #3378：DELETE /api/instruments/batch 的 failed[].reason → 用户可见中文。
//
// `access denied` 是跨端点共享机器串（admin / billing / personnel /
// technician_profile / instrument_media / instrument_loss 都产出），不能进全局
// ERROR_MESSAGE_MAP：L1 先于 code 家族命中，会把 personnel 40303 的
// 「暂无权限访问该页面」覆盖成乐器文案（#2504 的 40303 护栏会立刻判红）。
// 因此映射只落在批量删除域内，文案逐字取单条删除的 403 文案
// （backend/handlers/instrument.go 的 403 分支 + docs/spec/api/api.md §5.7.5）。
// 显式 `.js` 扩展名：本模块要被 `node --test` 直接加载（同 utils/formConflict.js 的既有写法）。
import { resolveErrorMessage } from '../services/errorMessages.js'

export const BATCH_DELETE_REASON_LABELS = {
  'access denied': '无权操作该乐器：超出当前账号的数据范围',
}

// 兜底必须恒为中文：`reason` 按 api.md 定义就是 machine-readable English，
// 任何未登记机器码都不外溢到界面（#2504）。
export const BATCH_DELETE_REASON_FALLBACK = '删除失败，请重试'

// formatBatchDeleteReasons(failedItems) → 单行中文（多条以「；」连接）
//
// 其余 reason（instrument not found / instrument in use /
// instrument has linked orders / delete instrument failed）一律复用全局 L1，
// 不在本模块复制文案，避免两处漂移。`labels` 形参只用于负例注入。
export function formatBatchDeleteReasons(failedItems, labels = BATCH_DELETE_REASON_LABELS) {
  return (Array.isArray(failedItems) ? failedItems : [])
    .map((item) => {
      const reason = item && item.reason
      if (typeof reason === 'string' && labels[reason]) return labels[reason]
      return resolveErrorMessage({ message: reason }, BATCH_DELETE_REASON_FALLBACK)
    })
    .join('；')
}
