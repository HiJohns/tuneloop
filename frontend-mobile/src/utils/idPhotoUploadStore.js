// #3531: 证件照上传聚合态（uploading / failures / saved）模块级 store。
// 目的：EditProfile 在同一 JS 会话内卸载/重挂（H5 路由离开）或页面栈切换
// （weapp）后仍可恢复上传中/失败未重试/已保存反馈，避免丢反馈与上传竞态。
// 不持久化到 localStorage/Storage（整页刷新/杀进程后以 GET /users/me 为准）。
const emptyState = () => ({ uploading: {}, failures: {}, saved: false })

let state = emptyState()
const listeners = new Set()

const isPlainObject = (value) => Boolean(value) && typeof value === 'object' && !Array.isArray(value)

const sanitize = (raw) => ({
  uploading: isPlainObject(raw && raw.uploading) ? { ...raw.uploading } : {},
  failures: isPlainObject(raw && raw.failures) ? { ...raw.failures } : {},
  saved: Boolean(raw && typeof raw.saved === 'boolean' && raw.saved),
})

const snapshot = () => sanitize(state)

const notify = () => {
  const next = snapshot()
  listeners.forEach((fn) => {
    try {
      fn(next)
    } catch {
      // 单个订阅者异常不得中断上传回调或其他订阅者
    }
  })
}

export function getSnapshot() {
  return snapshot()
}

export function subscribe(fn) {
  if (typeof fn !== 'function') return () => {}
  listeners.add(fn)
  return () => {
    listeners.delete(fn)
  }
}

// reportUploadState — status:
//   'uploading' → 该侧上传中，清除旧失败，saved=false
//   'failed'    → 记录失败原因，清除上传中，saved=false
//   其它('done'/未知) → 仅清理该侧 uploading/failed（saved 由 markPhotoSaved 维护）
export function reportUploadState(side, status, message) {
  if (!side) return
  const next = sanitize(state)
  delete next.uploading[side]
  delete next.failures[side]
  if (status === 'uploading') {
    next.uploading[side] = true
    next.saved = false
  } else if (status === 'failed') {
    next.failures[side] = message || ''
    next.saved = false
  }
  state = next
  notify()
}

export function markPhotoSaved() {
  if (state.saved === true) return
  state = { ...sanitize(state), saved: true }
  notify()
}

// 仅测试清理用：重置全部状态并通知订阅者。
export function resetIdPhotoUploadStore() {
  state = emptyState()
  notify()
}
