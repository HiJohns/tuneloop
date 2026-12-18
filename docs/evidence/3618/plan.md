## Accepted Plan (Rev 1)

Issue: #3618 — 员工帮顾客 代收货 操作失败。报错。路径设计有bug
Checks-Index: v1

Tags: bug, code:js, frontend-ux, mobile, path-routing

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:M,frontend" --files "frontend-mobile/src/pages/StaffDeliverConfirm.jsx,frontend-mobile/src/pages/staff-deliver-confirm/index.tsx,frontend-mobile/src/pages-weapp/staff-deliver-confirm/index.tsx,frontend-mobile/src/pages-weapp/staff-deliver-confirm/index.config.ts,frontend-mobile/src/App-H5.jsx,frontend-mobile/src/app.config.ts,frontend-mobile/src/platform/navigation.js,frontend-mobile/src/pages/OrderDetail.jsx,frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx,frontend-mobile/scripts/page-smoke/staff-deliver-confirm-3618.test.jsx,scripts/verify-3618.sh,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/evidence/3618/plan.md,docs/evidence/3618/R1-h5-staff-deliver.txt,docs/evidence/3618/R2-weapp-staff-deliver.txt,docs/evidence/3618/R3-regression-build.txt,docs/evidence/3618/R4-route-docs.txt" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:M` / `frontend` 为流程/规模/宽泛标签（登记于 Decision Lock D7）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（不打开未选模块，记录 `SKIP:CHECK_NOT_SELECTED`）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / 源码与文档阅读 + `api-endpoint-check --extract`），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；运行时/渲染/构建证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单与 `docs/spec/ui/ui.md`（页面/路由表、§3.12 员工订单详情状态按钮）及 `docs/spec/api/api.md` §6.15。`docs/spec/ui/ui.md` 把 `shipped` 员工状态写成「无按钮」且没有员工代收货页路由；`docs/spec/api/api.md` §6.15 未记录员工代收货调用方。与本单「员工代收货应走 `PUT /api/warehouse/orders/:id/delivery` 并新增 `/staff/deliver` 页面」冲突/缺失，故标记 `[Core Update Required]`，先按 `## Core Update` 修订两份核心文档，再改代码与测试。

## 0. 事实口径（只读核对，tracked baseline `origin/develop` @ `0975fa26a`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | H5 员工订单详情 `shipped` 状态的「代收货」按钮跳转 `/staff/receive?order_id=...&instrument=...` | `frontend-mobile/src/pages/OrderDetail.jsx:1230`；`showStaffDeliver = isStaff && status === 'shipped'`（`:489`） | 该路由在 `App-H5.jsx` 挂的是 `StaffReceiveConfirm` |
| F2 | weapp 员工订单详情同一「代收货」按钮跳转 `/pages-weapp/staff-receive-confirm/index?order_id=...&instrument=...` | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:1099`；`showStaffDeliver` 同源（`:432`） | 与 H5 同陷：进入归还验收页 |
| F3 | `StaffReceiveConfirm.jsx` 是**归还验收**页（标题「接收确认」），提交 `PUT /api/warehouse/orders/:id/return-inspect`，携带 `instrument_sn`/`scan_time`/`damage_amount`/`overdue_fee`/`additional_shipping_fee` | `frontend-mobile/src/pages/StaffReceiveConfirm.jsx:108-127`（提交）；`:149-151`（标题「接收确认」） | 对 `shipped` 订单提交必失败 |
| F4 | 后端 `InspectReturn` 要求订单 `status = returning`，否则 400 `40002 order not found or not in returning status` | `backend/handlers/warehouse.go:514-567`（`InspectReturn` 状态查询 `:554-559`） | 用户看到「接收失败/报错」的直接根因；与 #3618 现象一致 |
| F5 | 后端 `ConfirmDelivery` 已支持员工代收货（site_admin/site_member/merchant_admin/system_admin，按可见组织校验，历史备注「员工代收货」，并上报微信确认收货），入参仅 `delivered_at` + `photos` | `backend/handlers/warehouse.go:320-495`（员工判定 `:348-367`，更新订单 `:414-423`，历史备注 `:430-434`）；路由 `PUT /api/warehouse/orders/:id/delivery` 注册于 `backend/main.go:816`（`userOptionalAuth`） | 后端无需改动；员工代收货的正确入口是 delivery |
| F6 | 顾客 `ReceiveConfirm.jsx` 已正确调用 `PUT /api/warehouse/orders/:id/delivery`，但它是顾客页（标题「确认收货」，成功跳 `/my-leases` 或 `Taro.navigateBack`），不具员工语义 | `frontend-mobile/src/pages/ReceiveConfirm.jsx:95-106`（提交）；`:149`（标题） | 不复用为员工页，避免员工落到顾客页 |
| F7 | 既有路由表把 `/staff/receive` 指向 `StaffReceiveConfirm`（归还验收/接收确认），且存在历史路径 `/staff/receiving/:orderId` 重定向到 `/staff/receive`；weapp `navigation.js` 同映 `/staff/receive` → `/pages-weapp/staff-receive-confirm/index` | `frontend-mobile/src/App-H5.jsx:307-308`；`frontend-mobile/src/platform/navigation.js:34` | 保持现有归还接收路径不破坏；为员工代收货新增独立 `/staff/deliver` 路由/页面 |
| F8 | 既有 page-smoke 无「员工代收货按钮目标 + 代收货提交 API」断言；只有 `missing-param-terminal-3392` / `fetch-failure-terminal-3414` / `terminal-state-3514` 覆盖 `/staff/receive` 终止态，以及 `staff-order-gate-2964` 员工身份拦截 | `rg -n "代收货|staff-receive-confirm|staff/deliver" frontend-mobile/scripts/page-smoke` 仅命中既有终态/路径参数测试引用 | 新增渲染测试覆盖行为 + 负例，不翻转既有断言 |
| F9 | 页面注册一致性要求：`app.config.ts` 的 `h5Pages` / `weappPages` 与薄壳 `src/pages/<kebab>/index.tsx` / `src/pages-weapp/<p>/index.tsx` 必须同提交注册，否则 `build:h5` 失败 | `AGENTS.md`「页面注册一致性（#1989）」；`frontend-mobile/src/app.config.ts` `h5Pages`/`weappPages` | 新页 `/staff/deliver` 需同时在 H5 + weapp 注册薄壳并加 `navigation.js` 映射 |
| F10 | 当前 UI 文档未描述员工代收货页与按钮（员工订单详情 `shipped` 状态写「无」） | `docs/spec/ui/ui.md:214-215,245-246,3187-3195,3533` | 需 Core Update：补页面/路由/按钮口径，并把 `StaffReceiveConfirm` 定位写清为归还接收确认 |
| F11 | 当前 API 文档 §6.15 仅写「确认收货（租赁中）」未说明员工代收货调用方 | `docs/spec/api/api.md:4311-4328` | 需 Core Update 补充员工角色调用与组织隔离说明，不改变接口语义 |

## 1. 实现设计

### 1.0 先文档（[Core Update Required]）

按 `## Core Update` 先修订 `docs/spec/ui/ui.md` 与 `docs/spec/api/api.md`（描述新 `/staff/deliver` 页、员工代收货按钮目标与 API 调用方），再改代码与测试；R4 对其做静态断言。

### 1.1 后端/API/数据库：无改动

`ConfirmDelivery`（`PUT /api/warehouse/orders/:id/delivery`）已支持员工代收货与组织隔离，`InspectReturn` 保持仅 `returning` 可用；不新增/修改端点、模型、migration，不改 `backend/`。`docs/spec/api/api.md` §6.15 仅补文档口径。

### 1.2 新增员工代收货页 `frontend-mobile/src/pages/StaffDeliverConfirm.jsx`（H5+weapp 共享源）

对齐 `ReceiveConfirm.jsx` 的跨端控件与 `StaffReceiveConfirm.jsx` 的终止态/上传约定，单独承载员工代收货：

1. **参数**：沿用 query 统一约定（#1674）`order_id` + `instrument`；`null`/`undefined` 字面量归一化为空（同 #3392 口径）。
2. **数据加载**：调用 `GET /api/orders/:id` 取订单（`shipped` 状态展示），乐器取 `instrument` 参数，缺省回退 `order.instrument_id` 后请求 `GET /api/public/instruments/:id`（同 `StaffReceiveConfirm` 口径，URL 中替换为实际 id）；`!orderId` 或缺参/取数失败渲染共享 `TerminalState`（「订单不存在」，同 #3414/#3514），不发空 id 请求。
3. **展示**：H5 顶部返回 + 标题「代收货」（weapp 用原生导航标题「代收货」，`!env.isMiniProgram` 条件包裹）；乐器信息卡片 `InstrumentInfo`（点击跳乐器详情：H5 `/instrument?id=...`，weapp `Taro.navigateTo('/pages-weapp/detail/index?id=...')`）；订单/配送信息与 `LeaseInfo` 展示（含下单人、收货地址、租期、费用摘要，复用现有组件/文案，避免新造格式）；底部固定提交按钮（内联 `height: 48`、`margin: 0`、`width: 100%`，跨端高度一致）。
4. **拍照留档（必填）**：复用跨端组件 `ImageUploader`（`maxImages={5}`，内部全 Taro 组件，H5 hidden input 走 `!env.isMiniProgram` 分支）；未选照片时提交按钮 `disabled` 且文案「请先拍照存档」，选照片后文案「代收货」/处理中「处理中...」；提交前逐张 `uploadFile(`${baseUrl}/upload`, file)` 并用 `resolveUploadError`/`resolveUploadResult` 处理上传失败。
5. **提交**：调用 `PUT /api/warehouse/orders/:id/delivery`（URL 的 `:id` 替换为 `orderId`），body `{ delivered_at: new Date().toISOString(), photos: photoUrls }`（与 `ReceiveConfirm` / API 文档 §6.15 一致）。**禁止**调用 `PUT /api/warehouse/orders/:id/return-inspect`，不传 `instrument_sn`/`scan_time`/`damage_amount`。
6. **成功/失败反馈**：`code === 20000` → `dialog.alert('代收货成功')`，H5 `navigate('/staff/orders')`（回到员工订单列表），weapp `Taro.navigateBack()`；失败 → `dialog.alert('代收货失败: {msg}', { msg: resolveErrorMessage(result, '') })`，网络异常 → `dialog.alert('操作失败: {msg}')`；提交中防重复提交。
7. **data-testid**：主按钮 `data-testid="staff-deliver-submit"`、照片区沿用 `ImageUploader`、根/标题等不强制；便于 page-smoke 断言。
8. **跨端硬规则**：全部交互/媒体控件使用 Taro 组件（`View/Text/Image/Button`）与共享 `ImageUploader`；不使用原生 `<div>/<img>/<button>/<input>`（H5 隐藏 file input 必须包 `!env.isMiniProgram`，由 `ImageUploader` 负责）。

### 1.3 路由/注册/导航接线

1. **H5 薄壳**：`frontend-mobile/src/pages/staff-deliver-confirm/index.tsx` → `export { default } from '../StaffDeliverConfirm'`（#1989 一致性）。
2. **H5 路由**：`frontend-mobile/src/App-H5.jsx` 引入 `StaffDeliverConfirm` 并新增 `<Route path="/staff/deliver" element={<ProtectedRoute><StaffDeliverConfirm /></ProtectedRoute>} />`；不改 `/staff/receive`、`/staff/receiving` 既有路由。
3. **weapp 薄壳**：`frontend-mobile/src/pages-weapp/staff-deliver-confirm/index.tsx`（`useIdentityGuard()` + `<PageShell><StaffDeliverConfirm /></PageShell>`，同其他薄壳）+ `index.config.ts`（`navigationBarTitleText: '代收货'`）。
4. **app.config.ts**：`h5Pages` 增加 `'pages/staff-deliver-confirm/index'`，`weappPages` 增加 `'pages-weapp/staff-deliver-confirm/index'`（两端同提交注册，保证 `build:h5`/`build:weapp` 通过）。
5. **跨端导航映射**：`frontend-mobile/src/platform/navigation.js` 的 `ROUTE_MAP` 增加 `{ match: '/staff/deliver', type: 'navigateTo', url: '/pages-weapp/staff-deliver-confirm/index' }`（保留 query）。
6. **OrderDetail H5 入口**：`frontend-mobile/src/pages/OrderDetail.jsx` 的 `showStaffDeliver` 按钮目标从 `/staff/receive?order_id=...` 改为 `/staff/deliver?order_id=${orderId}&instrument=${order.instrument_id}`；文案「代收货」、绿色 `#15803d`/`bg-green-700` 与图标 `PackageCheck` 不变；可加 `data-testid="staff-order-deliver-btn"` 便于测试。
7. **OrderDetail weapp 入口**：`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx` 的 `showStaffDeliver` 按钮从 `/pages-weapp/staff-receive-confirm/index?...` 改为 `Taro.navigateTo({ url: `/pages-weapp/staff-deliver-confirm/index?order_id=${id}&instrument=${order.instrument_id}` })`；文案/色值不变。
8. **不修改**：`StaffReceiveConfirm.jsx`（归还验收页保持原状）、`ReceiveConfirm.jsx`（顾客页保持原状）、`StaffInstrumentDetail` 的归还接收路径（非本单现象）、`/staff/receiving/:orderId` 重定向与既有测试。相邻问题记录于 Out of Scope，不静默扩张。

### 1.4 新增渲染测试 `frontend-mobile/scripts/page-smoke/staff-deliver-confirm-3618.test.jsx`

复用 page-smoke vitest/jsdom `render(` + `fireEvent` + `waitFor` + `@testing-library/react` 模式；员工 token 用 `makeToken()`（role=STAFF + oid/tid）；测试订单覆写 `GET /api/orders/:id`（请求 id=`order-3618`）返回 `status: 'shipped'` 且 `instrument_id: 'inst-1'`，`GET /api/public/instruments/:id`（请求 id=`inst-1`）返回 `fixtures.instrument`；上传 mock 返回 `/uploads/media/3618-delivery.jpg`：

- `describe('SDC3618-H5 ...')`：
  - **导航**：`MemoryRouter` 路由 `/staff/orders/:id` 挂 H5 `OrderDetail`，等待「代收货」按钮出现，`fireEvent.click` → `LocationProbe` 断言落点 `pathname === '/staff/deliver'` 且 query 含 `order_id=order-3618` 与 `instrument=inst-1`，且不含 `/staff/receive`；记录 `H5_ORDER_NAV_DELIVER=1`、`H5_ORDER_NAV_OLD_ROUTE=0`。
  - **代收货页提交**：`MemoryRouter` `/staff/deliver?order_id=order-3618&instrument=inst-1` 渲染 `StaffDeliverConfirm`，等待标题「代收货」与按钮 `[data-testid="staff-deliver-submit"]` 出现；断言初始按钮 disabled 且文案「请先拍照存档」（`H5_PHOTO_GATE_DISABLED=1`）；`container.querySelector('input[type="file"]')` 触发 `fireEvent.change` 选图（stub `URL.createObjectURL`）；`fireEvent.click` 提交按钮；等待 fetch 记录 `PUT` 调用：断言 URL 以 `/api/warehouse/orders/order-3618/delivery` 结尾（`H5_DELIVERY_API_CALLED=1`），body JSON 含可解析 ISO `delivered_at` 与 `photos` 含 `/uploads/media/3618-delivery.jpg`（`H5_DELIVERY_BODY_OK=1`），整个请求记录中 `/return-inspect` 调用数为 0（`H5_RETURN_INSPECT_CALLS=0`，断言 `==0`），`dialog.alert` 被调用且含「代收货成功」（`H5_SUCCESS_ALERT=1`），`H5_ORDER_DELIVER_PAGE_TITLE=1`。
  - **可证伪负例**：同文件内联 `NaiveReturnInspect`（用旧路径调用 `PUT /api/warehouse/orders/:id/return-inspect`，id=`order-3618`），render 后断言记录到 return-inspect 调用 → `H5_NEGATIVE_RED=1`（证明 `H5_RETURN_INSPECT_CALLS` 断言可判红）。
  - 所有 token `process.stdout.write`（`emit`）。
- `describe('SDC3618-WEAPP ...')`：
  - **weapp 入口**：`window.history.replaceState` 设 `/weapp-order-detail?id=order-3618`，`vi.spyOn(Taro, 'navigateTo')`，渲染 weapp `OrderDetail`，点击「代收货」；断言 `Taro.navigateTo` 被调用且首个 URL 为 `/pages-weapp/staff-deliver-confirm/index?order_id=order-3618&instrument=inst-1`（`WEAPP_ORDER_NAV_DELIVER=1`、`WEAPP_NAV_TARGET_OK=1`），没有调用 `/pages-weapp/staff-receive-confirm/index`（`WEAPP_ORDER_NAV_OLD_ROUTE=0`）。
  - **路由映射**：`toWeappRoute('/staff/deliver?order_id=order-3618&instrument=inst-1')` 返回 `{ type: 'navigateTo', url: '/pages-weapp/staff-deliver-confirm/index?order_id=order-3618&instrument=inst-1' }`（`WEAPP_ROUTE_MAP_OK=1`）。
  - **可证伪负例**：内联旧跳转按钮 `NaiveOldDeliverButton` 点击调用 `Taro.navigateTo('/pages-weapp/staff-receive-confirm/index?...')`，断言 spy 命中旧路由 → `WEAPP_NEGATIVE_RED=1`。
- 回归不翻转既有断言；不修改既有测试文件。

### 1.5 证据 runner `scripts/verify-3618.sh`

- source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3618`，末行 `verify_lib_finish 3618`（`--dir docs/evidence/3618`）；支持 `r1..r4` / `all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3618/R*.txt`；`r1/r2` 用 Node 22 + `vitest run --config vitest.config.js scripts/page-smoke/staff-deliver-confirm-3618.test.jsx -t "SDC3618-H5"` / `"SDC3618-WEAPP"` 提取对应 tokens；`r3` 用 Node 22 跑 ESLint（变更源文件 `src/pages/StaffDeliverConfirm.jsx`、`src/pages/OrderDetail.jsx`、`src/pages-weapp/order-detail/OrderDetail.jsx`、`src/platform/navigation.js`、`src/App-H5.jsx`、`src/pages/staff-deliver-confirm/index.tsx`、`src/pages-weapp/staff-deliver-confirm/index.tsx`，`no-undef=0`）+ 定向 vitest 回归集合（新测试 + `missing-param-terminal-3392.test.jsx`、`fetch-failure-terminal-3414.test.jsx`、`terminal-state-3514.test.jsx`、`h5-path-param-routes-3390.test.jsx`、`staff-order-gate-2964.test.jsx`、`staff-instrument-detail-3229.test.jsx`）+ fresh `npm run build:h5` + fresh `npm run build:weapp` + wxml 原生 HTML 探针（`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'| wc -l` 期望 0）；`r4` 静态检查新页文件存在、`app.config.ts` 两端注册、`App-H5.jsx` 路由、`navigation.js` 映射、两处 `OrderDetail` 目标，以及 `docs/spec/ui/ui.md` / `docs/spec/api/api.md` 新口径。
- `evidence.json`（`docs/evidence/3618/evidence.json`）与 `docs/evidence/3618/pre-ready-3618.json` 在 fix commit 后由 `/work` 生成。

## 被翻转的既有断言

- **既有自动化断言**：无翻转。现有 page-smoke 未断言员工订单详情「代收货」跳转目标或代收货提交 API（F8）；`missing-param-terminal-3392` / `fetch-failure-terminal-3414` / `terminal-state-3514` 针对 `/staff/receive` 归还接收页，保持语义与断言不变。
- **文档化契约翻转（需 Core Update）**：
  - `docs/spec/ui/ui.md:3194` 员工订单详情状态按钮表 `shipped` 行「无 / 乐器已发货，等待用户签收」→ 「代收货 → `/staff/deliver`（员工；`shipped` 状态；调用 `PUT /api/warehouse/orders/:id/delivery`）」。依据 = #1693 员工代收货能力与 #3618（当前按钮错跳归还验收路由导致报错）。
  - `docs/spec/ui/ui.md:215/246` 页面/路由表新增 `StaffDeliverConfirm.jsx` `/staff/deliver`「员工代收货确认」，并将 `StaffReceiveConfirm` 说明明确为归还接收确认（`returning`）。
  - `docs/spec/api/api.md:4311-4328` §6.15 增补「员工（site_admin/site_member/merchant_admin/system_admin）可按可见组织范围代顾客确认收货；员工代收货写入历史备注『员工代收货，物流签收，开始租赁』」。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` 页面/路由表（L214-215、L245-246） | 只有 `StaffReceiveConfirm.jsx` `/staff/receiving/:orderId`「员工收货确认」；无员工代收货页 | 新增 `StaffDeliverConfirm.jsx` `/staff/deliver`「员工代收货确认」页面表行与路由表行；`StaffReceiveConfirm` 说明改为归还接收确认（`returning`） | 新增 H5+weapp 员工代收货页与路由，核心 UI 文档须与代码/路由表同步 |
| `docs/spec/ui/ui.md` §3.12 员工订单详情状态按钮表（L3187-3195，`shipped` 行） | `shipped` 行为「无 / 乐器已发货，等待用户签收」 | 改为 `shipped` 行：员工点击「代收货」→ `/staff/deliver?order_id=:order_id&instrument=:instrument_id`（`PUT /api/warehouse/orders/:id/delivery`），租期以实际到货时间起算；`returning` 行仍为「接收 → `/staff/receiving`」 | 员工代收货是既有 #1693 能力；#3618 显示按钮存在但当前错跳 `/staff/receive`（归还验收），文档须锁定正确路径 |
| `docs/spec/ui/ui.md` §3.22 对象页展示规范（L3533） | 仅列 `StaffReceiveConfirm` | 追加 `StaffDeliverConfirm` 行（乐器信息卡片 + 跳转） | 新页遵循同一订单对象页展示规范 |
| `docs/spec/api/api.md` §6.15 确认收货（L4311-4328） | 只描述通用确认收货请求/响应，未说明员工代收货调用方 | 增补调用方说明：顾客本人或员工角色（site_admin/site_member/merchant_admin/system_admin）可按可见组织范围代收货；员工代收写在 order_status_history 备注；`GET /api/orders/:id`、`POST /api/upload` 前置步骤不变 | 后端 #1693 已支持员工代收货，API 文档补齐调用方与行为口径 |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 员工在订单详情点「代收货」，进入标题「接收确认」的归还验收表单；填完照片/定损点提交后报「order not found or not in returning status」 | 员工账号对 `status=shipped` 订单在订单详情点「代收货」（H5 或 weapp） | `OrderDetail` 代收货按钮错跳 `/staff/receive`（→ `StaffReceiveConfirm`），该页提交 `PUT /api/warehouse/orders/:id/return-inspect`（要求 `returning`） | 既有 page-smoke 未断言代收货按钮目标与提交 API；#1693 只验证了后端支持员工 delivery，未验证前端路由接对 | weapp `OrderDetail` 副本同一按钮错跳 `/pages-weapp/staff-receive-confirm/index`；`navigation.js` 无 `/staff/deliver` 映射 | H5/weapp `OrderDetail` 改跳 `/staff/deliver` + 新增 `StaffDeliverConfirm` 提交 `PUT /api/warehouse/orders/:id/delivery` | R1：H5 点击落 `/staff/deliver` 且页面提交 delivery、0 次 return-inspect；R2：weapp 点击命中 `/pages-weapp/staff-deliver-confirm/index` 且路由映射正确；Naive 负例命中旧 route/return-inspect | R1/R2 行为断言 + 负例 + R3 构建/wxml 探针 |
| 修复只改 H5，weapp 员工仍落到归还验收页 | weapp 员工对 `shipped` 订单点「代收货」 | `pages-weapp/order-detail/OrderDetail.jsx` 是独立副本，需对称改跳转 | 无 weapp 对应断言；只看 H5 测试会漏 | 两端 OrderDetail 独立副本的员工动作按钮 | 两端同时改目标；weapp 新页走 `pages-weapp/staff-deliver-confirm/index` 薄壳 + `index.config.ts` + `navigation.js` 映射 | R2：weapp DOM 点击断言 `Taro.navigateTo` URL；路由映射断言；R3 `build:weapp` | R2 独立 token + R3 weapp 构建与 wxml 原生 HTML 探针 |
| 新路由注册了但 H5 薄壳/`app.config.ts` 缺失导致 `build:h5` 失败或页面 404 | 新增 `/staff/deliver` 路由后员工点击跳转 | #1989：`h5Pages` 条目必须存在 `src/pages/<kebab>/index.tsx`；weapp 页必须注册 `app.config.ts` 与薄壳 | 仅测组件渲染不会发现路由表/构建失败 | 其他移动端新增页面（如 `receive-confirm`、`staff-receive-confirm`） | 同提交加 H5/weapp 薄壳、`app.config.ts` 两端注册、`App-H5.jsx` 路由与 `navigation.js` 映射 | R3 fresh `build:h5`/`build:weapp` exit 0；R4 配置/文件静态断言 | R4 `ROUTE_3618_CONFIG`/`ROUTE_3618_PAGE_FILES` 守卫 + R3 双构建 |
| 代收货页未选照片就能提交，或上传失败仍调 delivery | 员工打开新页直接点提交 / 上传接口返回错误 | 若按钮不按照片数 disabled、上传失败未 `resolveUploadError` 拦截，会出现空 `photos` 被后端拒绝或脏提交 | 只断言最终 API 调用无法覆盖前置门禁 | `ReceiveConfirm` / `StaffReceiveConfirm` 同样要求拍照留档 | 复用 `ImageUploader` + 提交前上传逐张校验；无照片 disabled 文案「请先拍照存档」 | R1：初始按钮 disabled 且文案；选图上传后 body `photos` 含上传 URL | R1 `H5_PHOTO_GATE_DISABLED` + `H5_DELIVERY_BODY_OK` |
| 把员工代收货误接到顾客页 `/receive`，成功后跳 `/my-leases` 或语义/文案错乱 | 图省事复用 `ReceiveConfirm` | 顾客页成功跳转与标题面向顾客，员工上下文错误 | 只测 API 200 不看标题/落点 | 顾客 `ReceiveConfirm`、员工 `StaffReceiveConfirm`、员工 `ReceivingInterface` | 独立 `StaffDeliverConfirm` 员工页（标题「代收货」、H5 成功回 `/staff/orders`、weapp `navigateBack`）；顾客页不动 | R1：标题「代收货」、成功 alert「代收货成功」、H5 成功路由断言；R3 既有 `ReceiveConfirm`/`StaffReceiveConfirm` 回归不翻转 | R1 `H5_ORDER_DELIVER_PAGE_TITLE` + R3 回归集合 |
| 后端员工 `ConfirmDelivery` 若缺组织隔离会跨网点代收货 | 员工调用 `PUT /api/warehouse/orders/:id/delivery` | 后端已有 isStaff + `ApplyOrgScope`（F5），非本单缺陷；若新页错传字段（缺 `delivered_at`/`photos`）则 400 | 旧前端错调 `return-inspect` 掩盖了 delivery 契约验证 | 顾客 `ReceiveConfirm`、PC 库管 `OrderDelivery` 共用同一端点 | 新页保持与 API 文档 §6.15 相同 body（`delivered_at` ISO + `photos` URL 数组）；后端不改 | R1 body 解析断言 `delivered_at` 可解析且 `photos` 非空；R4 api.md 员工调用方口径 | R1 `H5_DELIVERY_BODY_OK` + R4 `DOC_API_3618` |
| 核心 UI/API 文档仍把 `/staff/receive` 当归还验收/员工收货通用名、未写代收货路由与调用方，后续改动按文档再次接错 | 阅读 `docs/spec/ui/ui.md` / `docs/spec/api/api.md` 做后续改动 | 文档缺少员工代收货页与按钮目标；`StaffReceiveConfirm` 名称「员工收货确认」易混淆 | 文档断言未纳入既有套件 | 员工归还接收路径 `/staff/receiving`、`/staff/receive` 与 `StaffReceiveConfirm` | 先 Core Update 修文档：新增页面/路由/按钮行并明确归还接收语义；api.md 补员工调用方；R4 静态断言 | R4：`DOC_UI_3618=1` + `DOC_API_3618=1` 命中新口径 | R4 纳入合同行与 Files；计划标记 `[Core Update Required]` |
| weapp 新页误用原生 HTML 标签或 `ImageUploader` 在 weapp 不可见 | 新增页面复用控件时写了 `div/img/button/input` | Taro weapp 不渲染原生 HTML 交互/媒体标签；`ImageUploader` 已跨端但需保持 | jsdom 渲染通过不等于 weapp 产物合规 | 所有新增 weapp 可达 UI | 新页只用 Taro `View/Text/Image/Button` + 共享 `ImageUploader`（H5 hidden input 已包 `!env.isMiniProgram`） | R3：`build:weapp` exit 0 + wxml 原生 HTML 探针 `WEAPP_RAW_HTML_COUNT=0` | R3 产物探针 + AGENTS 前端流程可达性审计 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 员工订单详情「代收货」按钮改跳 `/staff/deliver`；新页 `StaffDeliverConfirm` 用 `render(` + `fireEvent` 验证照片门禁、`PUT /api/warehouse/orders/:id/delivery` 提交、0 次 return-inspect、成功提示与可证伪负例 | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages/StaffDeliverConfirm.jsx`、`frontend-mobile/scripts/page-smoke/staff-deliver-confirm-3618.test.jsx` | `bash scripts/verify-3618.sh r1`（vitest jsdom `render(` + `fireEvent` + `waitFor`，H5 `/staff/orders/:id`（id=order-3618）→ `/staff/deliver?order_id=order-3618&instrument=inst-1`） | 员工 token（`makeToken()`）；`GET /api/orders/:id`（id=order-3618）返回 `status=shipped, instrument_id=inst-1`；upload mock 返回 `/uploads/media/3618-delivery.jpg`；delivery mock 返回 20000 | mobile H5（jsdom shim render 验证） | 点击代收货落 `/staff/deliver` 且 query 含 `order_id=order-3618&instrument=inst-1`（非 `/staff/receive`）；页面标题「代收货」；初始按钮 disabled 文案「请先拍照存档」；选图后提交 `PUT /api/warehouse/orders/:id/delivery`（id=order-3618），body 含 ISO `delivered_at` 与 `photos=['/uploads/media/3618-delivery.jpg']`；return-inspect 调用数 0；成功 alert 含「代收货成功」；NaiveReturnInspect 负例确实命中 return-inspect | `bash scripts/verify-3618.sh r1` → `docs/evidence/3618/R1-h5-staff-deliver.txt` |
| R2 weapp 员工订单详情「代收货」按钮改跳 `/pages-weapp/staff-deliver-confirm/index`；`navigation.js` 映射 `/staff/deliver` 保留 query；`render(` + `fireEvent` 断言 `Taro.navigateTo` 目标与负例 | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/platform/navigation.js`、`frontend-mobile/src/pages-weapp/staff-deliver-confirm/index.tsx`、`frontend-mobile/scripts/page-smoke/staff-deliver-confirm-3618.test.jsx` | `bash scripts/verify-3618.sh r2`（vitest jsdom `render(` + `fireEvent`，weapp `/weapp-order-detail?id=order-3618`；`toWeappRoute` 断言） | 员工 token；同一 `shipped` 订单；`vi.spyOn(Taro,'navigateTo')`；旧路由负例按钮 | mobile weapp（jsdom shim render 验证） | 点击代收货调用 `Taro.navigateTo({url:'/pages-weapp/staff-deliver-confirm/index?order_id=order-3618&instrument=inst-1'})`，未调用 staff-receive-confirm；`toWeappRoute('/staff/deliver?...')` 返回 navigateTo 该 URL 且 query 完整；NaiveOldDeliverButton 负例命中旧路由 | `bash scripts/verify-3618.sh r2` → `docs/evidence/3618/R2-weapp-staff-deliver.txt` |
| R3 变更源文件 ESLint + 新测试与既有移动端回归（vitest `render(` 回归）+ fresh H5/weapp 构建 + wxml 原生 HTML 探针 | `scripts/verify-3618.sh`、`frontend-mobile/src/pages/StaffDeliverConfirm.jsx`、`frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/platform/navigation.js`、`frontend-mobile/src/App-H5.jsx`、`frontend-mobile/src/app.config.ts`、`frontend-mobile/src/pages/staff-deliver-confirm/index.tsx`、`frontend-mobile/src/pages-weapp/staff-deliver-confirm/index.tsx`、`frontend-mobile/src/pages-weapp/staff-deliver-confirm/index.config.ts` | `bash scripts/verify-3618.sh r3`（Node 22：ESLint + 定向 vitest `render(`/`fireEvent` + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | H5/weapp 构建与 mobile 回归 | ESLint exit 0 且 `no-undef=0`；定向 vitest（`staff-deliver-confirm-3618` + `missing-param-terminal-3392` + `fetch-failure-terminal-3414` + `terminal-state-3514` + `h5-path-param-routes-3390` + `staff-order-gate-2964` + `staff-instrument-detail-3229`）exit 0；fresh `build:h5`/`build:weapp` exit 0；weapp 产物 wxml 原生 HTML 标签命中 0 | `bash scripts/verify-3618.sh r3` → `docs/evidence/3618/R3-regression-build.txt` |
| R4 路由注册/新页文件/两处入口静态断言（`ROUTE_3618_CONFIG` / `ROUTE_3618_PAGE_FILES`）与核心文档口径静态断言（`DOC_UI_3618` / `DOC_API_3618`） | `scripts/verify-3618.sh`、`docs/spec/ui/ui.md`、`docs/spec/api/api.md` | `bash scripts/verify-3618.sh r4`（`grep -Fq` / 文件存在性检查，无网络无 DB） | fix commit 后工作树 | docs + 静态配置 | `frontend-mobile/src/app.config.ts` 同时含 `pages/staff-deliver-confirm/index` 与 `pages-weapp/staff-deliver-confirm/index`；`App-H5.jsx` 含 `/staff/deliver` 路由；`navigation.js` 含 `/staff/deliver` → `/pages-weapp/staff-deliver-confirm/index`；新页 4 个文件（H5 jsx/薄壳、weapp 薄壳/config）存在；两处 OrderDetail 指向新路由且不再以 `/staff/receive`/`staff-receive-confirm` 作为代收货目标；ui.md 含 `StaffDeliverConfirm.jsx` `/staff/deliver` 代收货与 `PUT /api/warehouse/orders/:id/delivery` 口径；api.md 含员工代收货调用方说明 | `bash scripts/verify-3618.sh r4` → `docs/evidence/3618/R4-route-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 渲染 H5 OrderDetail/StaffDeliverConfirm + 可证伪负例 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` 渲染 weapp OrderDetail + `toWeappRoute` + 可证伪负例 |
| R3 | render+command | 定向 vitest（`render`/`fireEvent` 回归）+ ESLint + H5/weapp fresh 构建 + wxml 原生 HTML 探针 |
| R4 | static | 路由/文件/核心文档关键口径静态断言（`grep -F` + 文件存在性） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | 员工 token；订单 `order-3618` `status=shipped, instrument_id=inst-1`；乐器 `inst-1`；upload mock `/uploads/media/3618-delivery.jpg`；delivery mock 20000；`URL.createObjectURL` stub；NaiveReturnInspect 负例 | `bash scripts/verify-3618.sh r1`（vitest `staff-deliver-confirm-3618.test.jsx -t SDC3618-H5`） | `docs/evidence/3618/R1-h5-staff-deliver.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_ORDER_NAV_DELIVER=1` `H5_ORDER_NAV_OLD_ROUTE=0` `H5_ORDER_DELIVER_PAGE_TITLE=1` `H5_DELIVERY_API_CALLED=1` `H5_DELIVERY_BODY_OK=1` `H5_RETURN_INSPECT_CALLS=0` `H5_PHOTO_GATE_DISABLED=1` `H5_SUCCESS_ALERT=1` `H5_NEGATIVE_RED=1` `H5_VITEST_EXIT=0` | 点击后落 `/staff/receive` → `H5_ORDER_NAV_OLD_ROUTE=1`；页面仍调 return-inspect → `H5_RETURN_INSPECT_CALLS>0`；body 缺 delivered_at/photos → `H5_DELIVERY_BODY_OK=0`；未选照片按钮可点 → `H5_PHOTO_GATE_DISABLED=0`；无成功提示 → `H5_SUCCESS_ALERT=0`；Naive 未出现 return-inspect 调用 → `H5_NEGATIVE_RED=0`；vitest 失败 `H5_VITEST_EXIT!=0` |
| R2 | 员工 token；weapp `/weapp-order-detail?id=order-3618`；同一 `shipped` 订单；`Taro.navigateTo` spy；`toWeappRoute` 输入 `/staff/deliver?order_id=order-3618&instrument=inst-1`；NaiveOldDeliverButton 负例 | `bash scripts/verify-3618.sh r2`（vitest `staff-deliver-confirm-3618.test.jsx -t SDC3618-WEAPP`） | `docs/evidence/3618/R2-weapp-staff-deliver.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_ORDER_NAV_DELIVER=1` `WEAPP_NAV_TARGET_OK=1` `WEAPP_ORDER_NAV_OLD_ROUTE=0` `WEAPP_ROUTE_MAP_OK=1` `WEAPP_NEGATIVE_RED=1` `WEAPP_VITEST_EXIT=0` | 点击后调用 staff-receive-confirm → `WEAPP_ORDER_NAV_OLD_ROUTE=1`；目标 URL query 缺失/错误 → `WEAPP_NAV_TARGET_OK=0`；`toWeappRoute` 不映射 → `WEAPP_ROUTE_MAP_OK=0`；Naive 未命中旧路由 → `WEAPP_NEGATIVE_RED=0`；vitest 失败 `WEAPP_VITEST_EXIT!=0` |
| R3 | fix commit 后干净工作树；Node 22；frontend-mobile 依赖；变更源文件 ESLint；定向 vitest 集合（新测试 + 3392/3414/3514/3390/2964/3229）；fresh `dist-h5`/`dist-weapp` 与 wxml 探针 | `bash scripts/verify-3618.sh r3`（ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3618/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一回归/新测试失败 → `MOBILE_VITEST_EXIT!=0`；ESLint 失败或 `no-undef>0` → 对应 token 非 0；H5/weapp 构建失败 → 对应 token 非 0；weapp wxml 含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT>0`；跑全量 `npm run smoke`/`go test ./...` 作为行级命令 → P20 `E_LOCAL_FULL_SUITE` |
| R4 | 仓库内真实文件（`App-H5.jsx` / `app.config.ts` / `navigation.js` / 两处 OrderDetail / 新页 4 文件 / `docs/spec/ui/ui.md` / `docs/spec/api/api.md`） | `bash scripts/verify-3618.sh r4`（`grep -Fq` + `test -f`，无网络无 DB） | `docs/evidence/3618/R4-route-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`ROUTE_3618_CONFIG=1` `ROUTE_3618_PAGE_FILES=1` `DOC_UI_3618=1` `DOC_API_3618=1` | app.config 缺任一端注册或 `navigation.js` 缺映射 → `ROUTE_3618_CONFIG=0`；新页任一文件缺失 → `ROUTE_3618_PAGE_FILES=0`；ui.md 缺 `StaffDeliverConfirm.jsx` `/staff/deliver` 代收货或 `PUT /api/warehouse/orders/:id/delivery` 口径 → `DOC_UI_3618=0`；api.md 缺员工代收货调用方说明 → `DOC_API_3618=0` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3618`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 `{H5_ORDER_NAV_DELIVER, H5_ORDER_NAV_OLD_ROUTE, H5_ORDER_DELIVER_PAGE_TITLE, H5_DELIVERY_API_CALLED, H5_DELIVERY_BODY_OK, H5_RETURN_INSPECT_CALLS, H5_PHOTO_GATE_DISABLED, H5_SUCCESS_ALERT, H5_NEGATIVE_RED, H5_VITEST_EXIT}`；R2 `{WEAPP_ORDER_NAV_DELIVER, WEAPP_NAV_TARGET_OK, WEAPP_ORDER_NAV_OLD_ROUTE, WEAPP_ROUTE_MAP_OK, WEAPP_NEGATIVE_RED, WEAPP_VITEST_EXIT}`；R3 `{MOBILE_ESLINT_EXIT, MOBILE_ESLINT_UNDEF, MOBILE_VITEST_EXIT, MOBILE_H5_BUILD_EXIT, MOBILE_WEAPP_BUILD_EXIT, WEAPP_RAW_HTML_COUNT}`；R4 `{ROUTE_3618_CONFIG, ROUTE_3618_PAGE_FILES, DOC_UI_3618, DOC_API_3618}`。
- language：用户文案逐字断言（「代收货」「请先拍照存档」「代收货成功」）；提交 body 键名逐字 `delivered_at` / `photos`；不出现 `instrument_sn`/`scan_time`/`damage_amount` 调用 `return-inspect`。
- derived values：标志位为 1/0 布尔；`*_EXIT=0`、`ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`、`RETURN_INSPECT_CALLS=0`。
- title/section order：R1 断言 H5 落点 `/staff/deliver` 且页面标题「代收货」、成功 alert「代收货成功」；R2 断言 weapp `Taro.navigateTo` 精确 URL 且 `toWeappRoute` 同 URL。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3618.sh r1` | `docs/evidence/3618/R1-h5-staff-deliver.txt` | `H5_ORDER_NAV_DELIVER=1` `H5_ORDER_NAV_OLD_ROUTE=0` `H5_ORDER_DELIVER_PAGE_TITLE=1` `H5_DELIVERY_API_CALLED=1` `H5_DELIVERY_BODY_OK=1` `H5_RETURN_INSPECT_CALLS=0` `H5_PHOTO_GATE_DISABLED=1` `H5_SUCCESS_ALERT=1` `H5_NEGATIVE_RED=1` `H5_VITEST_EXIT=0` | 同左 | 点击仍落 `/staff/receive` 或调用 `/return-inspect` 或 body 缺字段或未拍照可提交或缺成功提示或 Naive 负例不红或 vitest 失败即 FAIL | dev |
| R2 | `bash scripts/verify-3618.sh r2` | `docs/evidence/3618/R2-weapp-staff-deliver.txt` | `WEAPP_ORDER_NAV_DELIVER=1` `WEAPP_NAV_TARGET_OK=1` `WEAPP_ORDER_NAV_OLD_ROUTE=0` `WEAPP_ROUTE_MAP_OK=1` `WEAPP_NEGATIVE_RED=1` `WEAPP_VITEST_EXIT=0` | 同左 | weapp 仍跳 staff-receive-confirm 或 URL query 错/缺映射/Naive 负例不红/vitest 失败即 FAIL | dev |
| R3 | `bash scripts/verify-3618.sh r3` | `docs/evidence/3618/R3-regression-build.txt` | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | 任一回归/新测试失败或 ESLint/no-undef/构建失败或 wxml 命中原生 HTML 标签即 FAIL | dev |
| R4 | `bash scripts/verify-3618.sh r4` | `docs/evidence/3618/R4-route-docs.txt` | `ROUTE_3618_CONFIG=1` `ROUTE_3618_PAGE_FILES=1` `DOC_UI_3618=1` `DOC_API_3618=1` | 同左 | app.config/路由/导航映射缺失或新页文件缺失或 ui.md/api.md 缺新口径即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3618/R1-h5-staff-deliver.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3618/R2-weapp-staff-deliver.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3618/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3618/R4-route-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 路由注册 = `frontend-mobile/src/App-H5.jsx` + `frontend-mobile/src/app.config.ts` + `frontend-mobile/src/platform/navigation.js`；② 订单/乐器数据 = `GET /api/orders/:id` 与 `GET /api/public/instruments/:id`（只读，不改后端）；③ 代收货接口 = `PUT /api/warehouse/orders/:id/delivery`（`backend/handlers/warehouse.go:320` `ConfirmDelivery`，`backend/main.go:816` 注册）；④ 归还验收接口 = `PUT /api/warehouse/orders/:id/return-inspect`（`InspectReturn`，仅 `returning` 状态）；⑤ 文档权威 = `docs/spec/ui/ui.md`（页面/路由表、§3.12 员工订单详情状态按钮）与 `docs/spec/api/api.md` §6.15；⑥ 既有回归契约 = #3392/#3414/#3514（缺参/取数失败终止态）、#3390（路径参数重定向）、#2964（员工身份拦截）、#3229（员工乐器详情）。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n 'StaffDeliverConfirm\|staff/deliver\|staff-deliver-confirm' origin/develop -- frontend-mobile docs`（应 0 命中，确认无人先落地）；`git log -1 -- frontend-mobile/src/pages/OrderDetail.jsx frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx frontend-mobile/src/App-H5.jsx frontend-mobile/src/app.config.ts frontend-mobile/src/platform/navigation.js docs/spec/ui/ui.md docs/spec/api/api.md`；若他人已改同区域，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders/:id` | `backend/main.go` 路由注册；`StaffReceiveConfirm`/`OrderDetail` 既有调用 | 新页读取订单（不改） |
| `GET /api/public/instruments/:id` | `backend/main.go` 路由注册；`StaffReceiveConfirm` 既有调用 | 新页读取乐器（不改） |
| `POST /api/upload` | `backend/main.go` 路由注册；`ReceiveConfirm`/`StaffReceiveConfirm` 既有调用 | 新页逐张上传照片（不改） |
| `PUT /api/warehouse/orders/:id/delivery` | `backend/main.go:816`；`ConfirmDelivery` 支持员工代收货（#1693） | **新页提交员工代收货的唯一端点** |
| `PUT /api/warehouse/orders/:id/return-inspect` | `backend/main.go:730`；`InspectReturn` 仅 `returning` | 仅作负例：新页不得调用 |

  `bash scripts/api-endpoint-check.sh --extract | grep -E '^(PUT|GET|POST) /api/(warehouse/orders/:id/(delivery|return-inspect)|orders/:id|public/instruments/:id|upload)$'` 输出上述 5 条完整路径；计划内端点均由仓库路由注册表核对。
- **工具预检**：页面 smoke 使用 vitest + jsdom + `@tarojs/components`→`src/taro-shim.js` + `@tarojs/taro`→`taro-stub.js`，**盲区**：不执行真实微信原生跳转/相机/上传；由 R1/R2 断言 `MemoryRouter` 落点与 `Taro.navigateTo` spy 参数、R3 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针补充；真机/预生产复测不在本单范围。`select-checks.sh` 输出见头部；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（不打开未选模块），记录 `SKIP:CHECK_NOT_SELECTED` 于 Decision Lock。
- **数据初始化/执行顺序**：先 Core Update 两份文档 → 新增 `StaffDeliverConfirm.jsx` 与 H5/weapp 薄壳/config → 注册 `App-H5.jsx`/`app.config.ts`/`navigation.js` → 改两端 `OrderDetail` 代收货目标 → 新增 page-smoke 测试 → 新增 `scripts/verify-3618.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3618.sh all` 生成 R1–R4 → 生成 `docs/evidence/3618/evidence.json` 与 `pre-ready-3618.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 员工代收货使用独立页 `/staff/deliver`（`StaffDeliverConfirm.jsx`，H5 `pages/staff-deliver-confirm/index.tsx` + weapp `pages-weapp/staff-deliver-confirm/index.tsx`），不改 `StaffReceiveConfirm.jsx`（归还接收确认）与 `ReceiveConfirm.jsx`（顾客确认收货） | Architect（本计划锁定，依据 #3618 路径设计缺陷与 F3/F5/F6） | 已锁定：代收货按钮两端只跳 `/staff/deliver` / `/pages-weapp/staff-deliver-confirm/index`；`/staff/receive`、`/staff/receiving` 既有路由与页面不动 | 无 |
| D2 新页提交 `PUT /api/warehouse/orders/:id/delivery`，body `{ delivered_at: ISO8601 当前时间, photos: [POST /api/upload 返回 url] }`；照片必填（复用 `ImageUploader`，未拍照 disabled 文案「请先拍照存档」）；绝不调用 `PUT /api/warehouse/orders/:id/return-inspect` | Architect（依据 F5 API 契约与 #3618 报错根因） | 已锁定：R1 断言 delivery 被调用、body 有效、return-inspect=0、照片门禁；后端不改 | 无 |
| D3 成功反馈：H5 `dialog.alert('代收货成功')` 后 `navigate('/staff/orders')`；weapp `dialog.alert('代收货成功')` 后 `Taro.navigateBack()`；失败 `resolveErrorMessage` 透出后端 message（不静默吞错） | Architect（沿用 `StaffReceiveConfirm`/`ReceiveConfirm` 约定） | 已锁定：R1 断言成功提示文案；网络/业务错误显示 `代收货失败`/`操作失败` | 无 |
| D4 核心文档冲突处理：本计划 `[Core Update Required]`，先按 `## Core Update` 修订 `docs/spec/ui/ui.md` 与 `docs/spec/api/api.md` 再改代码；无外部依赖 | Architect | 已锁定，文档变更纳入 Files/矩阵 R4 | 无 |
| D5 不新增/不改后端端点、模型、migration；`docs/spec/api/api.md` 仅补 §6.15 调用方说明；不改 PC 端 | Architect | 已核对端点表 5 条均存在（`api-endpoint-check --extract`）；不触发 migration 审计 | 无 |
| D6 不翻转既有测试：保留 `/staff/receive`（归还接收）与 `/staff/receiving/:orderId` 重定向测试；不改 `StaffInstrumentDetail` 的归还接收路径（非本单现象） | Architect | 已锁定：R3 回归集合包含 `missing-param-terminal-3392` / `fetch-failure-terminal-3414` / `terminal-state-3514` / `h5-path-param-routes-3390` / `staff-order-gate-2964` / `staff-instrument-detail-3229` | 若回归失败 → 先核对是否本单引入，不修改既有断言 |
| D7 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo` / `size:M` / `frontend` 为流程/规模/泛化标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤（`core-doc-check`/`core-update-audit`/`design-doc-coverage` 已按核心文档清单人工核对并触发 Core Update）；已选并读取 `light-heavy`/`verification-matrix`/`plan-completeness`/`frontend-diag`/`api-path-check` | Architect | 已登记；无未知业务标签 | 无 |

## Out of Scope

- 不改后端（`backend/` 无 diff）、不改数据库/migration、不新增 API 端点；`PUT /api/warehouse/orders/:id/return-inspect` 与 `ConfirmDelivery` 后端逻辑保持现状（F4/F5 已核对）。
- 不改 `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`（归还接收确认页）与 `ReceiveConfirm.jsx`（顾客确认收货页）；不改 `/staff/receive`、`/staff/receiving/:orderId` 历史路由与 `navigation.js` 既有映射。
- 不改 `StaffInstrumentDetail.jsx` 的归还接收导航（H5 `/staff/receiving` vs weapp `staff-receive-confirm` 的既有差异不属本单 #3618 代收货现象；如需收敛另立 Issue）。
- 不改 `frontend-pc` 库管工作台「确认收货」（PC 已走正确端点）；不改维修服务单 `POST /api/repair-services/:id/receive` 的代收货流程（另一业务域，现状通过）。
- 不引入 H5↔weapp 新平台差异；不修改 `docs/cases/h5-weapp-differences.md`（无新增可接受差异）。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 本地重复 gate（全量回归由批次 gate 承担；analyze 阶段不运行任何重命令）。
- 不含预生产真机复测/小程序上传发布（部署侧验收由后续流程执行）。

### Workload

- Size: M
- Basis: 新增 1 个共享页 + 2 个薄壳/config + 路由/配置/导航 3 文件 + 2 处 OrderDetail 入口 + 1 个 page-smoke 测试 + 1 个证据 runner + 2 份核心文档；无后端/迁移/外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/StaffDeliverConfirm.jsx`
- `frontend-mobile/src/pages/staff-deliver-confirm/index.tsx`
- `frontend-mobile/src/pages-weapp/staff-deliver-confirm/index.tsx`
- `frontend-mobile/src/pages-weapp/staff-deliver-confirm/index.config.ts`
- `frontend-mobile/src/App-H5.jsx`
- `frontend-mobile/src/app.config.ts`
- `frontend-mobile/src/platform/navigation.js`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/scripts/page-smoke/staff-deliver-confirm-3618.test.jsx`
- `scripts/verify-3618.sh`

文档：

- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`

证据产物：

- `docs/evidence/3618/plan.md`
- `docs/evidence/3618/R1-h5-staff-deliver.txt`
- `docs/evidence/3618/R2-weapp-staff-deliver.txt`
- `docs/evidence/3618/R3-regression-build.txt`
- `docs/evidence/3618/R4-route-docs.txt`
- `docs/evidence/3618/evidence.json`
- `docs/evidence/3618/pre-ready-3618.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

