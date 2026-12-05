// #3005：40310 调用点的暂存动作（H5 `pages/*` 与 weapp `pages-weapp/*` 共用一份实现）。
//
// 「订单已为您暂存」这句文案只有在暂存真的成功时才允许出现，因此暂存结果必须由
// 唯一的实现返回给调用点，避免两端各写一份 `cachePendingOrder` 后行为漂移
// （Rev 2 D11 / R7：`PENDING_CACHE_DEFS=0`、`PENDING_CACHE_SHARED_REFS=2`）。
import { apiFetch } from '../services/api'
import { env } from '../platform'

export async function cachePendingOrder(body) {
  try {
    const resp = await apiFetch(`${env.apiBaseUrl}/user/pending-orders`, {
      method: 'POST',
      body: JSON.stringify({ payload: body }),
    })
    return !!resp && (resp.ok || resp.status === 200)
  } catch {
    return false
  }
}
