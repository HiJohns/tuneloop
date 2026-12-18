## Accepted Plan (Rev 1)

Issue: #3619 — 员工退款成功后跳转顾客支付页并提示「员工账户不支持支付」（权限类假报错），实际退款与订单完成已成功

Checks-Index: v1

Tags: bug, code:js, frontend-ux, role-gate

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S,frontend" --files "frontend-mobile/src/pages/OrderDetail.jsx,frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx,frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx,scripts/verify-3619.sh,docs/spec/ui/ui.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` / `frontend` 为流程/规模/泛化标签（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理，记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码与文档阅读），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；运行时/渲染/构建证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单与 `docs/spec/ui/ui.md` §2.14（支付页员工阻断视图，#2964）、§2.11/§3.12（订单详情状态按钮表，员工 `deposit_refunding` 显示「退款」`#d97706`）。现有核心文档未规定员工退款成功后的落点，且支付页员工阻断口径与「成功退款后不应跳顾客支付页」一致，无冲突（不标 `[Core Update Required]`）；本计划同批在 `docs/spec/ui/ui.md` 补充员工退款成功落点口径（R4 静态断言），避免后续实现回跳顾客支付页。

## 0. 事实口径（只读核对，baseline `origin/develop` @ `0975fa26a`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | H5 员工订单详情 `handleStaffRefund` 在 `POST /api/orders/:id/refund` 成功（`code === 20000`）后执行 `navigate('/payment?type=refund&id=...', { replace: true })` | `frontend-mobile/src/pages/OrderDetail.jsx:278-296`（成功分支 `:287-289`） | 把员工送到顾客域支付页 |
| F2 | weapp 员工订单详情同名 handler 成功后 `dialog.toast('退款成功')` 并 `setTimeout(() => Taro.redirectTo('/pages-weapp/payment/index?type=refund&id=...'), 800)` | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:269-287`（成功分支 `:277-279`） | 与 H5 同源缺陷，且延迟 800ms 重定向 |
| F3 | H5/weapp 支付页均为员工渲染阻断视图「员工账户不支持支付 / 请切换到顾客身份后使用」（#2964），且两数据 effect 首行 `if (isStaff) return` 短路，不请求 `/pay/calculate` | `frontend-mobile/src/pages/Payment.jsx:47-57,125-141`；`frontend-mobile/src/pages-weapp/payment/Payment.jsx:95-100,158-172`；`docs/spec/ui/ui.md:1590` | 员工退款成功后落到该页 → 用户看到权限类阻断文案（即 #3619 的「说无权限」），实际退款已成功、订单已 completed |
| F4 | 后端 `StaffRefundOrder` 成功时已执行 `executeRefund`、把订单更新为 `completed`、把乐器恢复为 `available` 并返回 `20000` | `backend/handlers/user_settlement.go:1914-2046`（`completed` 写入 `:2022-2026`，响应 `:2036-2045`） | 后端无需修改；缺陷纯在前端成功后的路由/刷新 |
| F5 | 后端 `StaffRefundOrder` 仅允许 `site_admin/site_member/merchant_admin/system_admin` 且按乐器归属可见性校验；无权限时返回 403/40300「没有退款权限」 | `backend/handlers/user_settlement.go:1920-1989` | 真实经员工操作的退款成功后不应再出现 403；现象来自成功后的顾客支付页阻断视图，不是拒绝服务端结果 |
| F6 | 现有 page-smoke 无「员工退款成功后不跳顾客支付页 / 刷新为已完成」断言（#3609 仅覆盖员工需补缴 CTA 门控，#2964 仅覆盖顾客域页面员工阻断） | `rg -n "staff-refund|handleStaffRefund|员工账户不支持支付" frontend-mobile/scripts/page-smoke` 仅命中 2964 支付/下单阻断与注释 | 新增页面渲染测试覆盖 H5/weapp 成功落点 + 可证伪负例 |
| F7 | H5/weapp 两个订单详情文件为独立副本，各自维护 `isStaff` 判定；订单刷新接口为 `GET /api/orders/:id`，响应含 `status` | `frontend-mobile/src/pages/OrderDetail.jsx:104-140`；`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:69-123,142-169` | 两端必须对称修复；刷新复用既有接口，不新增 API |
| F8 | `docs/spec/ui/ui.md` §3.12 员工订单详情状态按钮表未写 `deposit_refunding` 退款成功后的落点；§2.14 已明确支付页员工阻断 | `docs/spec/ui/ui.md:1521,1590,3187-3195` | 补文档口径：退款成功提示并刷新订单详情为已完成，不跳顾客支付页（自然与 §2.14 互洽） |

## 1. 实现设计

### 1.1 后端/API/数据库：无改动

不改 `POST /api/orders/:id/refund`（`StaffRefundOrder`）响应、支付页路由、结算逻辑、模型或 migration；`docs/spec/api/api.md` 不变。前端仅消费既有 `POST /api/orders/:id/refund` 与 `GET /api/orders/:id`。

### 1.2 前端 H5：`frontend-mobile/src/pages/OrderDetail.jsx`

1. `handleStaffRefund` 增加重入守卫 `if (refunding) return`；退款按钮加 `data-testid="staff-refund-btn"`，`onClick={refunding ? undefined : handleStaffRefund}`（处理中不可重复触发）。
2. 成功分支（`result.code === 20000`）删除 `navigate('/payment?type=refund&id=...', { replace: true })`，改为：
   - `dialog.toast('退款成功')`；
   - 重新拉取 `GET ${baseUrl}/orders/${orderId}`，`code === 20000` 时 `setOrder(reloadData.data)`（状态变 `completed`，`showStaffRefund` 自动隐藏，渲染「该订单已完成」）；
   - 刷新请求失败或非 20000 时，用成功事实做本地兜底 `setOrder(prev => prev ? { ...prev, status: 'completed' } : prev)`，保证退款按钮消失、不留下可重复点击的 `deposit_refunding` 界面。
3. 保留失败分支/网络异常 `dialog.alert('退款失败: ...')` 与 `refunding` 收尾不变；不跳转任何页面。

### 1.3 前端 weapp：`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`

对称修改：
1. `handleStaffRefund` 成功分支删除 `setTimeout(() => Taro.redirectTo({ url: '/pages-weapp/payment/index?type=refund&id=...' }), 800)`；改为 `dialog.toast('退款成功', { icon: 'success' })` 后 `await loadOrder()`（复用既有 `GET /api/orders/:id` + 日志刷新）并用本地兜底 `setOrder(prev => (prev ? { ...prev, status: 'completed' } : prev))` 确保刷新失败时也完成状态收口（幂等）。
2. 退款按钮 `data-testid="staff-refund-btn"` 保留既有 `actionLoading ? undefined : handleStaffRefund` 防重复；不改其余按钮与状态分支。
3. 全部使用 Taro `View/Text`（无新增原生 HTML 交互/媒体标签）。

### 1.4 新增渲染测试：`frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx`

复用 page-smoke vitest/jsdom `render(` + `fireEvent` + `waitFor` + `@testing-library/react` 模式；用动态 fetch mock（`refundDone=false` 时 `GET /api/orders/:id` 返回 `status='deposit_refunding'`，`POST /api/orders/:id/refund` 返回 `20000` 并置 `refundDone=true`，其后 `GET` 返回 `status='completed'`；`/logs` 返回 `{logs:[],total:0}`，`/agreement` 返回 `{required:false}`，`/public/instruments/` 返回 `fixtures.instrument`）。身份 = `makeToken()`（员工）。

- `describe('OD3619-H5 ...')`：
  - `dialog.confirm` spy `mockResolvedValue(true)`，`dialog.toast` spy；`LocationProbe` 记录 MemoryRouter 落点；`render(` H5 `OrderDetail`（初始 `/staff/orders/order-3619`，路由含 `/payment` 探针）。
  - 等 `[data-testid="staff-refund-btn"]` 出现后 `fireEvent.click`；等待 `refundDone` 且 body 含「该订单已完成」。
  - 断言并 emit：`H5_REFUND_POST=1`（POST 已调用）、`H5_TOAST=1`（toast 文案含「退款成功」）、`H5_NO_PAYMENT_NAV=1`（探测路由仍为 `/staff/orders/order-3619` 且从未进入 `/payment`）、`H5_RELOADED_COMPLETED=1`（退款后存在新的 `GET /api/orders/:id` 且 body 含「该订单已完成」、`[data-testid="staff-refund-btn"]===null`）、`H5_NO_BLOCKED_TEXT=1`（body 不含「员工账户不支持支付」与「暂无权限」）。
  - 可证伪负例：内联 `NaiveH5StaffRefund` 复刻修前成功分支 `navigate('/payment?type=refund&id=order-3619')`，路由 `/payment` 渲染真实 H5 `Payment`（员工态）→ 断言 body 含「员工账户不支持支付」→ `H5_NEGATIVE_RED=1`，证明「不跳支付页 / 无阻断文案」不是恒真。
- `describe('OD3619-WEAPP ...')`：
  - `dialog.confirm`/`dialog.toast` spy；`const taro = (await import('@tarojs/taro')).default`，`vi.spyOn(taro,'redirectTo')`；`render(` weapp `OrderDetail`（`window.history.replaceState('/weapp-order-detail?id=order-3619')`）。
  - 点击 `staff-refund-btn` 后等待 body 含「该订单已完成」。
  - 断言并 emit：`WEAPP_REFUND_POST=1`、`WEAPP_TOAST=1`、`WEAPP_NO_PAYMENT_REDIRECT=1`（`redirectTo` 从未被调用，尤其不含 `/pages-weapp/payment/index?type=refund`）、`WEAPP_RELOADED_COMPLETED=1`（退款后再次 `GET /api/orders/:id` 且 body 含「该订单已完成」、退款按钮消失）、`WEAPP_NO_BLOCKED_TEXT=1`。
  - 可证伪负例：内联 `NaiveWeappStaffRefund` 点击触发 `Taro.redirectTo('/pages-weapp/payment/index?type=refund&id=order-3619')` → 断言 spy 被调用且 URL 为该支付页 → `WEAPP_NEGATIVE_RED=1`。
- 所有证据 token 通过 `process.stdout.write`（`emit(...)`）输出，由 `scripts/verify-3619.sh` 提取。

### 1.5 证据 runner：`scripts/verify-3619.sh`

- source `scripts/verify-lib.sh`；首行 `verify_lib_provenance 3619`，末行 `verify_lib_finish 3619`；支持 `r1|r2|r3|r4|all`；重命令（vitest/ESLint/build）逐条经 `heavy-run.sh --scope host`；产物只写 `docs/evidence/3619/R*.txt`。
- `r1`：Node 22 运行 `vitest run --config vitest.config.js scripts/page-smoke/order-detail-refund-staff-3619.test.jsx -t OD3619-H5`，提取 `H5_*` tokens + `H5_VITEST_EXIT`。
- `r2`：同文件 `-t OD3619-WEAPP`，提取 `WEAPP_*` tokens + `WEAPP_VITEST_EXIT`。
- `r3`：Node 22 + 变更源文件 ESLint（`src/pages/OrderDetail.jsx`、`src/pages-weapp/order-detail/OrderDetail.jsx`，`no-undef=0`）+ 定向 vitest（新测试 + `order-detail-shortfall-staff-3609`、`agreement-download-3427`、`agreement-download-weapp-3427`、`agreement-sign-3428`、`verify-warning-bar-pending-3105`、`damage-receipt-3602`、`shortfall-payment-param-3399`）+ fresh `build:h5` + fresh `build:weapp` + wxml 原生 HTML 探针。
- `r4`：`docs/spec/ui/ui.md` 静态 grep 断言（含「员工退款成功」「不跳转顾客支付页」/「刷新订单详情」新口径）。

### 1.6 文档同步：`docs/spec/ui/ui.md`

在 §3.12 员工订单详情（或 §2.11 状态按钮表附近的员工口径）补充：员工在 `deposit_refunding` 点击「退款」成功（`POST /api/orders/:id/refund` 返回 20000）后，提示「退款成功」并刷新订单详情为「已完成」，**不得跳转**顾客支付页 `/payment?type=refund`（该页对员工仅渲染阻断视图，见 §2.14），H5 与 weapp 同口径。

## 被翻转的既有断言

- 既有自动化断言：无翻转。现有 page-smoke 没有覆盖员工退款成功后的路由/刷新断言（#2964 只覆盖支付/下单页员工阻断正向行为，#3609 只覆盖员工补缴 CTA 门控），本单新增断言不改变既有断言期望。
- 文档化口径补充（非翻转）：`docs/spec/ui/ui.md` §3.12 未规定员工退款成功落点，补充为「刷新订单详情为已完成、不跳顾客支付页」，与 §2.14 支付页阻断口径一致。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 员工在 `deposit_refunding` 订单点击「退款」成功（订单已 completed）后，页面显示「员工账户不支持支付 / 请切换到顾客身份后使用」（用户描述为说无权限） | 员工订单详情点击退款，`POST /api/orders/:id/refund` 返回 20000 | H5 `handleStaffRefund` 成功分支 `navigate('/payment?type=refund&id=...')`，把员工送到 #2964 对员工阻断的顾客支付页 | page-smoke 无员工退款成功路径断言；既有测试只验证支付页阻断，不验证不应跳过去 | weapp 同名 handler | H5 `OrderDetail.jsx` 成功分支改为 toast + `GET /api/orders/:id` 刷新（失败兜底 completed），删除 `navigate('/payment')` | R1：点击后 `POST` 成功、toast「退款成功」、路由仍在订单详情、body 为「该订单已完成」且无阻断文案；Naive 负例跳支付页命中阻断文案 | 新增 page-smoke 渲染断言并纳入 R3 回归 |
| weapp 员工退款成功后同样跳到顾客支付页并出现「员工账户不支持支付」 | 员工在 weapp 订单详情点击退款成功 | weapp `handleStaffRefund` 成功分支 800ms 后 `Taro.redirectTo('/pages-weapp/payment/index?type=refund&id=...')` | weapp 独立副本无对应成功落点测试，仅看 H5 会漏 | 两端独立副本 | weapp `OrderDetail.jsx` 删除 redirectTo，改为 toast + `await loadOrder()` + completed 兜底 | R2：`Taro.redirectTo` 未被调用、toast「退款成功」、body 含「该订单已完成」且退款按钮消失；Naive 负例 redirectTo 支付页命中 | R2 独立 token + R3 fresh build:weapp + wxml 探针 |
| 退款成功后订单详情仍停留在 `deposit_refunding` 旧状态，员工可再次点退款得到 409 或看到过期按钮 | 成功后未刷新或刷新请求失败/超时 | 旧代码用跳转代替刷新；直接删除跳转而没有刷新会留旧状态 | 仅断言「不跳支付页」的测试无法发现状态未更新 | H5 reload 分支、weapp loadOrder 分支 | 成功后拉取 `GET /api/orders/:id` 并用成功事实做 `status='completed'` 兜底 | R1/R2：断言退款后 GET 增加且 body 含「该订单已完成」、`staff-refund-btn` 为 null；负例（不刷新）无「该订单已完成」 | 断言同时覆盖刷新请求计数与完成态文案/按钮消失 |
| H5 退款按钮处理中未禁用，慢请求下重复点击触发二次退款请求 | 员工连续点击退款按钮 | H5 使用 `refunding` 状态但 `onClick={handleStaffRefund}` 无重入守卫 | 无并发点击测试 | weapp 已有 `actionLoading` 守卫 | H5 `handleStaffRefund` 首行 `if (refunding) return` + 按钮处理中不绑定 onClick | R1：首次点击成功只发一次 POST（mock 计数=1）且成功后按钮消失 | 沿用 weapp 守卫口径，成功/失败 finally 收尾 |
| 测试若只断言「最终提示成功」会被旧行为骗绿：旧代码也 toast「退款成功」再跳支付页 | weapp 旧代码先 toast 再 redirect；只看 toast 的测试无法捕获缺陷 | 测试盲区：缺少对导航副作用的负向断言 | 只断言 toast 文案会把修前判绿 | H5/weapp 成功反馈与导航副作用 | R1/R2 同时断言 toast 与「无支付页导航/重定向」双向条件 | 负例（修前形态）在同样 toast 下触发支付页导航并显示阻断文案，证明断言可判红 | 每个正向断言配可证伪负例并独立 token |
| 文档仍暗示员工退款后看退款收据页（顾客支付页），后续改动可能回跳 | 阅读 `docs/spec/ui/ui.md` 员工订单详情/支付页章节 | 核心文档未写员工退款成功落点，支付页 §2.14 阻断与退款按钮表之间缺少衔接 | 文档口径未进入回归断言 | H5/weapp 订单详情、`/payment` 阻断页 | 同步更新 `docs/spec/ui/ui.md` §3.12/§2.11 员工退款成功落点，与 §2.14 一致 | R4：静态 grep 命中「员工退款成功」「不跳转顾客支付页」口径 token | R4 纳入合同与 Files |
| 修复误改顾客正常退款/取消流程（顾客取消订单成功后仍应可跳退款收据页） | 顾客 `handleCancel` 成功后按 `refund_amount > 0` 跳 `/payment?type=refund` | 若在公共路由/支付页层面粗暴删除 `/payment?type=refund` 或改坏 `handleCancel` | 只测员工不测顾客回归 | 顾客取消退款、消息详情退款分流 | 仅修改 `isStaff` 退款按钮对应 `handleStaffRefund` 成功分支，不动 `handleCancel` 与支付页阻断逻辑 | R3 回归 `shortfall-payment-param-3399` + `order-detail-shortfall-staff-3609` + 既有 payment page 测试；R1/R2 只点员工 `staff-refund-btn` | Out of Scope 明确不改顾客支付页/取消流程，R3 跑既有订单详情/支付相关套件 |
| weapp 改动误用原生 HTML 标签或新按钮在 weapp 不可见 | 修改 weapp `OrderDetail.jsx` 退款区 | weapp 原生 HTML 交互标签静默不渲染；className 高度不可靠 | jsdom 通过不等于 weapp 产物合规 | weapp 可达按钮区 | 退款按钮继续使用 Taro `View`，仅加 `data-testid`；不加原生标签 | R3：fresh `build:weapp` exit 0 + wxml 原生 HTML 探针命中 0 | R3 固定构建与探针 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 员工退款成功不跳顾客支付页、提示退款成功并刷新订单为已完成（jsdom 真实 `render(` + `fireEvent`） | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx` | `bash scripts/verify-3619.sh r1`（vitest jsdom `render(` + `fireEvent` + `waitFor`，H5 `/staff/orders/order-3619`） | `GET /api/orders/:id` 先返回 `status=deposit_refunding`，`POST /api/orders/:id/refund` 返回 20000，随后 `GET` 返回 `status=completed`；员工 `makeToken()`；`dialog.confirm=true` | mobile H5（jsdom shim 渲染验证） | POST 调用 1 次；toast 文案含「退款成功」；路由保持 `/staff/orders/order-3619` 未到 `/payment`；退款后出现新 `GET` 且 body 含「该订单已完成」、退款按钮消失；body 不含「员工账户不支持支付」与「暂无权限」；Naive 负例跳 `/payment` 命中「员工账户不支持支付」证明断言可判红 | `bash scripts/verify-3619.sh r1` → `docs/evidence/3619/R1-h5-staff-refund.txt` |
| R2 weapp 员工退款成功不调 `Taro.redirectTo` 支付页、提示退款成功并刷新订单为已完成（jsdom 真实 `render(` + `fireEvent`） | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx` | `bash scripts/verify-3619.sh r2`（vitest jsdom `render(` + `fireEvent` + `waitFor`，weapp `/weapp-order-detail?id=order-3619`） | 同一订单状态机；员工 `makeToken()`；`dialog.confirm=true`；`Taro.redirectTo` spy | mobile weapp（jsdom shim 渲染验证） | POST 调用 1 次；toast 含「退款成功」；`Taro.redirectTo` 未被调用；退款后出现新 `GET` 且 body 含「该订单已完成」、退款按钮消失；无阻断文案；Naive 负例调用 `Taro.redirectTo('/pages-weapp/payment/index?type=refund&id=order-3619')` 命中证明断言可判红 | `bash scripts/verify-3619.sh r2` → `docs/evidence/3619/R2-weapp-staff-refund.txt` |
| R3 变更源文件 ESLint + 订单详情/支付定向 page-smoke 回归（jsdom `render` + `fireEvent`）+ fresh H5/weapp 构建 + wxml 原生 HTML 探针 | `scripts/verify-3619.sh`、`frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx` | `bash scripts/verify-3619.sh r3`（Node 22：ESLint + 定向 vitest `render(`/`fireEvent` + `build:h5` + `build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | H5/weapp 构建与 mobile 回归 | 定向 vitest 集合（新 R1/R2 + `order-detail-shortfall-staff-3609`、`agreement-download-3427`、`agreement-download-weapp-3427`、`agreement-sign-3428`、`verify-warning-bar-pending-3105`、`damage-receipt-3602`、`shortfall-payment-param-3399`）exit 0；ESLint exit 0 且 `no-undef=0`；H5/weapp 构建 exit 0；weapp 产物 wxml 原生 HTML 标签命中 0 | `bash scripts/verify-3619.sh r3` → `docs/evidence/3619/R3-regression-build.txt` |
| R4 核心 UI 文档同步员工退款成功落点口径（静态 grep 断言） | `docs/spec/ui/ui.md` | `bash scripts/verify-3619.sh r4`（`grep -F` 命中计数） | fix commit 后工作树 | docs（Markdown 静态断言） | ui.md 员工订单详情/支付页相关章节含「员工退款成功」「刷新订单详情」「不跳转顾客支付页」口径，且保留支付页员工阻断说明 | `bash scripts/verify-3619.sh r4` → `docs/evidence/3619/R4-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 渲染 H5 OrderDetail 员工退款成功与可证伪负例 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 渲染 weapp OrderDetail 员工退款成功与可证伪负例 |
| R3 | render+command | 定向 vitest（`render`/`fireEvent` 回归）+ ESLint + H5/weapp 构建 + wxml 探针 |
| R4 | static | `docs/spec/ui/ui.md` 关键口径静态 grep 校验 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | H5 env；员工 `makeToken()`；订单 `status=deposit_refunding`；`POST /api/orders/:id/refund` 返回 20000 并切换后续 `GET /api/orders/:id` 为 `status=completed`；`dialog.confirm` 返回 true；Naive 负例 `NaiveH5StaffRefund` 跳 `/payment` | `bash scripts/verify-3619.sh r1`（vitest `order-detail-refund-staff-3619.test.jsx -t OD3619-H5`） | `docs/evidence/3619/R1-h5-staff-refund.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_REFUND_POST=1` `H5_TOAST=1` `H5_NO_PAYMENT_NAV=1` `H5_RELOADED_COMPLETED=1` `H5_NO_BLOCKED_TEXT=1` `H5_NEGATIVE_RED=1` `H5_VITEST_EXIT=0` | 未发 POST 或重复 POST → `H5_REFUND_POST=0`；无「退款成功」toast → `H5_TOAST=0`；导航到 `/payment` → `H5_NO_PAYMENT_NAV=0`；未刷新/状态仍 deposit_refunding/按钮仍在 → `H5_RELOADED_COMPLETED=0`；body 出现「员工账户不支持支付」或「暂无权限」→ `H5_NO_BLOCKED_TEXT=0`；Naive 未命中「员工账户不支持支付」→ `H5_NEGATIVE_RED=0` |
| R2 | weapp env（`/weapp-order-detail?id=order-3619`）；员工 `makeToken()`；同一动态订单 mock；`Taro.redirectTo` spy；Naive 负例 `NaiveWeappStaffRefund` 调用 `Taro.redirectTo` 支付页 | `bash scripts/verify-3619.sh r2`（vitest `order-detail-refund-staff-3619.test.jsx -t OD3619-WEAPP`） | `docs/evidence/3619/R2-weapp-staff-refund.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_REFUND_POST=1` `WEAPP_TOAST=1` `WEAPP_NO_PAYMENT_REDIRECT=1` `WEAPP_RELOADED_COMPLETED=1` `WEAPP_NO_BLOCKED_TEXT=1` `WEAPP_NEGATIVE_RED=1` `WEAPP_VITEST_EXIT=0` | 未发 POST → `WEAPP_REFUND_POST=0`；无 toast → `WEAPP_TOAST=0`；`Taro.redirectTo` 被调用（任意支付页 URL）→ `WEAPP_NO_PAYMENT_REDIRECT=0`；未刷新/状态未完成/按钮仍在 → `WEAPP_RELOADED_COMPLETED=0`；出现阻断文案 → `WEAPP_NO_BLOCKED_TEXT=0`；Naive 未触发 redirectTo 支付页 → `WEAPP_NEGATIVE_RED=0` |
| R3 | fix commit 后干净工作树、Node 22、frontend-mobile 依赖；变更源文件 ESLint；定向 vitest 集合（新测试 + 3609/3427/3427-weapp/3428/3105/3602/3399）；fresh `dist-h5`/`dist-weapp` 构建与 wxml 探针 | `bash scripts/verify-3619.sh r3`（ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3619/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一既有套件/新测试失败 → `MOBILE_VITEST_EXIT` 非 0；ESLint 失败或 `no-undef>0` → 对应 token 非 0；H5/weapp 构建失败 → 对应 token 非 0；weapp wxml 含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT>0`；跑全量 `npm run smoke` 或 `go test ./...` → P20 `E_LOCAL_FULL_SUITE` |
| R4 | 仓库内 `docs/spec/ui/ui.md` 真身文档 | `bash scripts/verify-3619.sh r4`（`grep -F` 命中计数，无网络无 DB） | `docs/evidence/3619/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_3619=1` | ui.md 缺「员工退款成功」或「不跳转顾客支付页」或「刷新订单详情」口径 → `DOC_UI_3619=0` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3619`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 `{H5_REFUND_POST, H5_TOAST, H5_NO_PAYMENT_NAV, H5_RELOADED_COMPLETED, H5_NO_BLOCKED_TEXT, H5_NEGATIVE_RED, H5_VITEST_EXIT}`；R2 `{WEAPP_REFUND_POST, WEAPP_TOAST, WEAPP_NO_PAYMENT_REDIRECT, WEAPP_RELOADED_COMPLETED, WEAPP_NO_BLOCKED_TEXT, WEAPP_NEGATIVE_RED, WEAPP_VITEST_EXIT}`；R3 `{MOBILE_ESLINT_EXIT, MOBILE_ESLINT_UNDEF, MOBILE_VITEST_EXIT, MOBILE_H5_BUILD_EXIT, MOBILE_WEAPP_BUILD_EXIT, WEAPP_RAW_HTML_COUNT}`；R4 `{DOC_UI_3619}`。
- language：用户文案逐字断言（「退款成功」「该订单已完成」「员工账户不支持支付」「暂无权限」）；员工退款成功 body 不得含阻断/无权限文案。
- derived values：H5/WEAPP/DOC 标志为布尔 1；`*_EXIT=0`、`ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：R1 在退款前断言 `[data-testid="staff-refund-btn"]` 存在且点击后消失、body 含「该订单已完成」；R2 同样在 weapp `render(` 产物断言；R1 路由探针断言未进入 `/payment`。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3619.sh r1` | `docs/evidence/3619/R1-h5-staff-refund.txt` | `H5_REFUND_POST=1` `H5_TOAST=1` `H5_NO_PAYMENT_NAV=1` `H5_RELOADED_COMPLETED=1` `H5_NO_BLOCKED_TEXT=1` `H5_NEGATIVE_RED=1` `H5_VITEST_EXIT=0` | 同左 | 员工退款成功仍跳 `/payment` 或出现「员工账户不支持支付」「暂无权限」任一 = 0；未刷新为「该订单已完成」或退款按钮仍在 = 0；无「退款成功」toast = 0；POST 非 1 次 = 0；Naive 负例未命中阻断文案 = 0；vitest 失败 `H5_VITEST_EXIT!=0` 即 FAIL | dev |
| R2 | `bash scripts/verify-3619.sh r2` | `docs/evidence/3619/R2-weapp-staff-refund.txt` | `WEAPP_REFUND_POST=1` `WEAPP_TOAST=1` `WEAPP_NO_PAYMENT_REDIRECT=1` `WEAPP_RELOADED_COMPLETED=1` `WEAPP_NO_BLOCKED_TEXT=1` `WEAPP_NEGATIVE_RED=1` `WEAPP_VITEST_EXIT=0` | 同左 | 员工退款成功调用 `Taro.redirectTo` 至支付页或出现阻断文案 = 0；未刷新为「该订单已完成」或退款按钮仍在 = 0；无「退款成功」toast = 0；POST 非 1 次 = 0；Naive 负例未触发 redirectTo 支付页 = 0；vitest 失败 `WEAPP_VITEST_EXIT!=0` 即 FAIL | dev |
| R3 | `bash scripts/verify-3619.sh r3` | `docs/evidence/3619/R3-regression-build.txt` | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | vitest 失败 `MOBILE_VITEST_EXIT!=0` 或 ESLint 失败 `MOBILE_ESLINT_EXIT!=0` 或 `no-undef>0` 或 H5/weapp 构建失败 `MOBILE_*_BUILD_EXIT!=0` 或 wxml 命中原生 HTML 标签 `WEAPP_RAW_HTML_COUNT>0` 即 FAIL | dev |
| R4 | `bash scripts/verify-3619.sh r4` | `docs/evidence/3619/R4-docs.txt` | `DOC_UI_3619=1` | 同左 | ui.md 未写入员工退款成功后刷新订单详情为已完成且不跳转顾客支付页口径 `DOC_UI_3619=0` 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3619/R1-h5-staff-refund.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3619/R2-weapp-staff-refund.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3619/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3619/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 员工退款成功行为 = `backend/handlers/user_settlement.go:1914-2046` 的 `StaffRefundOrder`（20000 时 `executeRefund` + 订单 `completed`）；② 员工身份判定 = 两端现有 `isStaff`（JWT `oid`/`tid` 非空或 `role` 非空且非 `USER`，与 `frontend-mobile/src/utils/role.js::isStaffRole()` 同口径）；③ 前端缺陷点 = `frontend-mobile/src/pages/OrderDetail.jsx:278-296` 与 `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:269-287`；④ 支付页员工阻断契约 = `docs/spec/ui/ui.md` §2.14（L1590）与 `frontend-mobile/src/pages/Payment.jsx:125-141`；⑤ 文档权威 = `docs/spec/ui/ui.md` §2.11/§3.12；⑥ 既有回归契约 = #2964（支付/下单员工阻断）、#3609（员工补缴 CTA 门控）、#3602（定损确认框/小票）、#3399（消息详情去补缴键）。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n 'staff-refund-btn\|员工退款成功' origin/develop -- frontend-mobile docs/spec/ui/ui.md`（应 0 命中，确认无人先落地）；`git log -1 -- frontend-mobile/src/pages/OrderDetail.jsx frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx docs/spec/ui/ui.md`；若他人已改同区域，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders/:id` | `backend/main.go` 路由注册；两端 `OrderDetail` 既有调用 | 退款后刷新订单为 completed（只读引用，不改） |
| `POST /api/orders/:id/refund` | `backend/main.go` 路由注册；`StaffRefundOrder` | 员工退款既有触发端点（只读引用，不改） |
| `GET /api/orders/:id/logs` | `backend/main.go` 路由注册；两端 `OrderDetail` 既有分页日志调用 | 回归依赖（不改） |
| `GET /api/orders/:id/agreement` | `backend/main.go` 路由注册；两端 `OrderDetail` 既有协议卡片调用 | 回归依赖（不改） |

  `bash scripts/api-endpoint-check.sh --check tmp/plan-3619.md`（上述端点所在文件）：`OK=4 UNKNOWN=0 TOTAL=4`。
- **工具预检**：页面 smoke 使用 vitest + jsdom shim（`@tarojs/components` → `src/taro-shim.js`），**盲区**：jsdom 不执行真实微信 `Taro.redirectTo` 原生跳转、真实浏览器渲染与真机；由 R1 `MemoryRouter` 路由探针、R2 `Taro.redirectTo` spy、R3 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针补充；真机体验/预生产复测不在本单范围。`select-checks.sh` 输出见头部；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理，记录 `SKIP:CHECK_NOT_SELECTED` 于 Decision Lock。
- **数据初始化/执行顺序**：先更新文档口径（R4 可随后生成）→ 改 H5/weapp `OrderDetail.jsx` → 新增 page-smoke 测试 → 新增 `scripts/verify-3619.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3619.sh all` 生成 R1–R4 产物 → 生成 `docs/evidence/3619/evidence.json` 与 `pre-ready-3619.json`（`/work` 通过 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 员工退款成功落点：提示「退款成功」并刷新订单详情为 `completed`（H5 `GET /api/orders/:id` + 失败兜底 `status='completed'`；weapp `loadOrder()` + 同兜底），**禁止**跳转 `/payment?type=refund` 或 `/pages-weapp/payment/index?type=refund` | Architect（本计划锁定，依据 #3619 现象与 §2.14 支付页员工阻断） | 已锁定：成功分支删除导航，toast + 刷新 + completed 兜底；R1/R2 断言路由不变/无 redirectTo、body 完成态且无阻断文案 | 无 |
| D2 顾客侧既有行为不变：`handleCancel` 成功后 `refund_amount > 0` 仍跳 `/payment?type=refund&id=...`；支付页员工阻断（#2964）与消息详情分流（#1858）不改 | Architect | 已锁定：只改两端 `handleStaffRefund` 成功分支；R3 回归既有相关套件 | 无 |
| D3 不新增/不改后端端点、模型、migration；`docs/spec/api/api.md` 不变；复用 `GET /api/orders/:id` 刷新 | Architect | 已核对端点表 `OK=4 UNKNOWN=0 TOTAL=4` | 无 |
| D4 文档同步不标 `[Core Update Required]`：核心 UI 文档与期望无冲突，仅补充员工退款成功落点口径（§3.12/§2.11），R4 静态断言 | Architect | 已锁定：doc 变更纳入 Files/矩阵 R4 | 无 |
| D5 测试选择器：两端退款按钮统一 `data-testid="staff-refund-btn"`；H5 增加 `refunding` 重入守卫；weapp 保留 `actionLoading` 守卫；不使用原生 HTML 标签 | Architect | 已锁定：R1/R2 通过 `staff-refund-btn` 点击，R3 wxml 探针 | 无 |
| D6 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` / `frontend` 为流程/规模/泛化标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤；已选并读取 `light-heavy`/`verification-matrix`/`plan-completeness`/`frontend-diag`/`api-path-check` | Architect | 已登记；无未知业务标签 | 无 |

## Out of Scope

- 不改后端（`backend/handlers/*.go`、`StaffRefundOrder`、订单状态/结算逻辑）、不改 API 路由/模型/DB/migration；`docs/spec/api/api.md` 不变。
- 不改顾客支付页的员工阻断逻辑（#2964）、`Payment.jsx` / weapp `Payment.jsx`、`handleCancel` 顾客取消退款流程、消息详情退款分流（#1858/#3399）、员工订单列表、PC 管理后台（`frontend-pc`）。
- 不修改 `frontend-mobile/src/pages/ReceivingInterface.jsx` / `StaffReceiveConfirm.jsx` / `InspectReturn` 自动退款链路（本单只修 `deposit_refunding` 员工手动退款成功后的落点）。
- 不引入 H5↔weapp 新平台差异（两端同口径 toast + 刷新 + completed 兜底）；不修改 `docs/cases/h5-weapp-differences.md`（无新增平台差异）。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 本地重复 gate（全量回归由批次 gate 承担；analyze 阶段不运行任何重命令）。
- 不包含预生产真机复测/小程序上传发布（部署侧验收由后续流程执行）。

### Workload

- Size: S
- Basis: 2 个前端源码文件（H5 `OrderDetail.jsx` + weapp `OrderDetail.jsx`）+ 1 个新 page-smoke 测试 + 1 个证据 runner + 1 份文档；无后端/迁移/外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx`
- `scripts/verify-3619.sh`

文档：

- `docs/spec/ui/ui.md`

证据产物：

- `docs/evidence/3619/plan.md`
- `docs/evidence/3619/R1-h5-staff-refund.txt`
- `docs/evidence/3619/R2-weapp-staff-refund.txt`
- `docs/evidence/3619/R3-regression-build.txt`
- `docs/evidence/3619/R4-docs.txt`
- `docs/evidence/3619/evidence.json`
- `docs/evidence/3619/pre-ready-3619.json`

*Model: DeepSeek V4.1 Flash 1214*

