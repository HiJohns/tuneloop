// #2437：页面级 DialogHost 的队列归属/超时纯函数。
export const DIALOG_HOST_TIMEOUT_MS = 1500

// 多页面宿主同时挂载时，仅当前顶层页面消费队列。
export function pickHostRoute(hostRoutes = [], topRoute = '') {
  if (!hostRoutes.length) return ''
  if (topRoute) return hostRoutes.includes(topRoute) ? topRoute : ''
  return hostRoutes[0]
}

// #3574：宿主已接管（consumed）或宿主当前可用（hostAvailable，含排队等待）时
// 都不得走 fallback；只有真正无宿主可接管且未被消费时才回退。
export function shouldFallbackOnTimeout({ consumed = false, hostAvailable = false } = {}) {
  return !consumed && !hostAvailable
}
