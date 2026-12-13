## Accepted Plan (Rev 1)

Issue: #3414 — [Follow-up] H5 三页在「订单不存在/取数失败」时仍渲染空表单与误导性空收据（#3392 同类剩余面）
Checks-Index: v1

Tags: bug, frontend, scope:mobile, followup:acceptance

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,frontend,scope:mobile" --files "frontend-mobile/src/pages/ReturnConfirm.jsx,frontend-mobile/src/pages/StaffReceiveConfirm.jsx,frontend-mobile/src/pages/ReturnSettlement.jsx,frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx,scripts/verify-3414.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`：标签不在 `prompts/checks/index.tsv`，按 **D12** 登记，不静默忽略。
> - **已选中但触发器不匹配**：`SKIP:CHECK_TRIGGER_NOT_MATCHED frontend-diag`（该模块的触发词是 `ReferenceError`/`TypeError`/`白屏`/Console 报错；本单是「取数失败后的渲染分支缺失」，无运行时异常——缺陷证据是代码路径 + fetch 桩 `render(` 断言，不是 Console 日志）。
> - **已选中并执行**：`api-path-check`（本单不改请求 URL/方法/参数，只改失败后的渲染分支；沿用 #3392 已核验的 6 条已注册端点，见「事实口径」#14）。
> - `WARN:CHECK_CAP dropped=...`：未选中即禁止打开，改为内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单**不新增/不修改任何控件**，只把「取数失败」导向既有终止文案；控件可达性由 R4 带参回归的 `render(` DOM 断言承担）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：`ReturnConfirm`/`StaffReceiveConfirm` 的 `catch` 仍保留 `console.error`；`ReturnSettlement` 的既有 `catch {}` 本单不改语义，但**其后果已显式化为终止态**——修前该 `catch` 产生「还款成功」假收据，修后产生「订单不存在」；不新增任何吞错分支）、
>   `SKIP:CHECK_NOT_SELECTED reachability.md`（内联：可达入口 = canonical 路由 `App-H5.jsx:288/305/330` + 深入链接（过期分享/手输伪 id），前置条件仅「登录态」，见「可达性」）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：零 `backend/**` diff、不改 API 契约、不改模型、不改 DB）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，结果正确性由渲染断言直接判定）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `npm run build:weapp` / `eslint` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 事实口径与现状核对（只读，`origin/develop` @ `ed3fbd9db`）

| # | 事实 | 证据（可复现命令/位置） |
|---|------|--------------------------|
| 1 | H5 生产入口是 Vite + `App-H5.jsx` 路由表（不是 Taro H5） | `frontend-mobile/src/main.jsx:3`；`frontend-mobile/package.json` 的 `build` = `vite build` |
| 2 | 三条 canonical 路由已注册（入参形态为 query） | `frontend-mobile/src/App-H5.jsx:288`（`/return`）、`:305`（`/staff/receive`）、`:330`（`/return-settlement`）；路径形态 `:287`/`:304`/`:329`（归 #3390） |
| 3 | #3392 的**缺参**终止态已合入 `origin/develop`（本单是同一症状面的**另一触发类**） | `git merge-base --is-ancestor 9bea07233 origin/develop` → 是；`ReturnConfirm.jsx:154-159`、`StaffReceiveConfirm.jsx:130-135`、`ReturnSettlement.jsx:70-77` 均为 `if (!orderId)` 早退 + `订单不存在` |
| 4 | `/return`：**有 `order_id` 但订单取数失败**时 `order` 保持 `null`，`loading` 转 false 后渲染完整归还表单（物流输入 + 提交按钮） | `ReturnConfirm.jsx:44-69`（effect：`:53 if (orderResult.code === 20000)` 才 `setOrder`，`:64 catch` 仅 `console.error`，`:67 setLoading(false)`）；`:161 if (loading)`；`:167` 起的主渲染对 `order` **无早退**（`:179` 的 `order &&` 只包订单信息/时间线，`物流信息` 区块 `:244` 与提交按钮 `:301` 完全不受 `order` 约束） |
| 5 | `/staff/receive` 同构：订单失败后仍渲染接收面板（拍照留档 + 定损评估 + 确认接收） | `StaffReceiveConfirm.jsx:37-57`（`:44` 才 `setOrder`，`:55` 仅 `console.error`，`:56 setLoading(false)`）；`:137 if (loading)`；`:143` 起主渲染的 `order &&` 只包 `LeaseInfo`（`:155`），拍照/定损面板与提交按钮不依赖 `order`（`:170`/`:204`/`:239`） |
| 6 | `/return-settlement`：结算/订单取数失败后 `settlement` 保持 `null`，渲染「归还申请已提交」+「暂无差额」+ `¥0.00` | `ReturnSettlement.jsx:21-38`（`:28`/`:32` 仅 20000 才 `setSettlement`/`setOrderDeposit`，`:37 catch {}`，`:38 setLoading(false)`）；`:79 if (loading)`；`:96`「归还申请已提交」、`:115-117`「暂无差额」/`¥0.00`、`:127`「实际租金」 |
| 7 | 服务端对伪 id 的确切返回：订单 404 + `40400 未找到订单` | `backend/handlers/order.go:455-461`（`record not found` → 404/40400）；`backend/handlers/user_settlement.go:65-68`（同） |
| 8 | 客户端取数语义：`api.get` 对非 2xx **抛出**（`ReturnSettlement` 走 `catch`），`apiFetch` **返回** Response（`ReturnConfirm`/`StaffReceiveConfirm` 读到 `code:40400` 后不 `setOrder`） | `frontend-mobile/src/services/api.js:508-535`（非 ok → 解析 + throw）；`:566-594`（`apiFetch` 原样返回 Response） |
| 9 | 终止文案「订单不存在」已是项目用户面串，且已入 zh-CN 字典（`t()` 缺失回退原串） | `frontend-mobile/src/i18n/locales/zh-CN.json:203`；`src/i18n/index.js:17`；项目内用例：`ReceiveConfirm.jsx:79`、`OrderDetail.jsx:382`、`Renewal.jsx:95` |
| 10 | 失败形态**不需要新增请求**：伪 id 必须问服务端才知道无效，因此「取数已发生 → 失败 → 终止态」是本单判据；这与 #3392 的「缺参 → 零业务请求」互不覆盖 | 事实 #4–#6 的 effect 已有 `if (!orderId)` 前置（#3392 引入），伪 id 会走到真正的请求分支 |
| 11 | 三页的既有渲染用例只有 #3392 的「缺参/带参」用例（不带失败桩），失败分支目前**零断言** | `frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx`（修前形态负例都是「缺参」形态）；`grep -rln "missing-id\|40400" frontend-mobile/scripts/page-smoke/` → 0 命中 |
| 12 | 冒烟基建可注入失败桩：`setup.js` 装 fetch 桩，测试内可 `global.fetch.mockImplementation` 覆盖并按 URL 断言；`fixtures.order.instrument_id='inst-1'` | `frontend-mobile/scripts/page-smoke/setup.js:8`、`mock-platform.js:16-57`、`fixtures.js` |
| 13 | 三页均为**跨端共享 jsx**：weapp 薄壳 import 同一组件，页面已注册 | `pages-weapp/return-confirm/index.tsx:2`、`pages-weapp/staff-receive-confirm/index.tsx:2`、`pages-weapp/return-settlement/index.tsx:2`；`app.config.ts:24/29/37` |
| 14 | 本单涉及的读接口全部已注册，且本单不改请求 URL/方法/参数 | `bash scripts/api-endpoint-check.sh --check`：`GET /api/orders/:id`、`GET /api/public/instruments/:id`、`GET /api/user/settlements/:id/calculate`、`GET /api/orders/:id/outbound-photos`、`GET /api/instrument-photo-specs/:id`、`PUT /api/warehouse/orders/:id/return-inspect` 均 `OK`（`OK=6 UNKNOWN=0`） |
| 15 | `instrument` 单独取数失败**不属于**本症状面：提交接口 `instrument_sn` 为 `binding:"required"`，缺值只会得到显式 400 报错，不会伪造数据 | `backend/handlers/warehouse.go:516`（`InstrumentSN string json:"instrument_sn" binding:"required"`）、`:526-528`（绑定失败 → 40002 文案） |
| 16 | 测试档位：`vitest` include `scripts/page-smoke/**/*.test.jsx`；ESLint `no-undef: error` 且 `**/*.test.jsx` 属 ignores | `frontend-mobile/vitest.config.js`、`frontend-mobile/eslint.config.mjs:70` |
| 17 | 构建必须 Node 22（Taro v4 不兼容 Node 24） | `AGENTS.md` §Node.js 版本要求；`scripts/verify-3392.sh:76-81` 的 `NODE22_BIN` 先例 |

## 同族扫描（Issue 正文「同类剩余面」的交付）

> 判定口径：**「取数失败后仍渲染可交互但无上下文的界面 / 伪造金额」** 才算同症状。只渲染空壳、或走扫描入口、或已有终止态的，不算。

| 页面/路由 | 组件 | 取数失败后的实际表现 | 归属 |
|---|---|---|---|
| `/return`（`?order_id=` 伪 id） | `ReturnConfirm` | 渲染完整归还表单 + 提交按钮，`order` 为 `null` | **本单（#3414）** |
| `/staff/receive`（`?order_id=` 伪 id） | `StaffReceiveConfirm` | 渲染拍照/定损/确认接收面板，`order` 为 `null` | **本单（#3414）** |
| `/return-settlement`（`?order_id=` 伪 id） | `ReturnSettlement` | 渲染「归还申请已提交」+「暂无差额」+ `¥0.00`（伪收据） | **本单（#3414）** |
| `/receive`、`/content` | `ReceiveConfirm`、`ContentPage` | 已有终止态（#3391，`status:waitForConfirm`） | #3391 覆盖，不重复 |
| `/payment`、`/repair-quote` | `Payment`、`RepairQuote` | 永久 spinner（另一症状类） | #3394（`status:accepted`） |
| `/instrument` | `Detail` | 空 id 请求（另一症状类） | #3395（`status:waitForConfirm`） |
| `/staff/shipping` | `ShippingInterface` | 失败后只渲染标题空壳：`{!order && !orderId}` 的扫码框不出现、`{order && instrument}` 区块与 `{order &&` 提交条都不渲染 → **无可交互控件、无伪造金额** | 不属本症状类（无「可交互空表单/伪收据」），不在本单 |
| `/staff/receiving` | `ReceivingInterface` | 扫描优先：内容全 `{currentItem && …}` 门控，失败时只剩扫码入口主体 | 不属本症状类 |
| `/orders/:id`（`OrderDetail`）、`/renewal/:orderId` | `OrderDetail`、`Renewal` | 前者有 `订单不存在` 终止分支（`:382`）；后者走路径参数（归 #3390） | 无需变更 |

- 结论：本单 3 页是**唯一未覆盖的同症状面**；不静默扩张到 `ShippingInterface`（不同症状）与 #3391/#3394/#3395 的已归属页面（D11）。

## 可达性（这缺陷为什么真实存在）

| 入口 | 参数 | 现状 | 修后 |
|------|------|------|------|
| 过期分享链接 / 已删除订单 / 跨租户 id / 手输笔误打开 `/return?order_id=missing-id` | 有 `order_id`，服务端 404 `40400` | 请求 `/orders/missing-id` → `order` 仍为 `null` → 渲染完整归还表单（物流输入 + 提交按钮），提交才会失败 | 终止态「订单不存在」，**不渲染表单** |
| 同上打开 `/staff/receive?order_id=missing-id` | 同上 | 请求失败 → 渲染接收面板（拍照 + 定损 + 确认接收），提交才 400 | 终止态「订单不存在」，**不渲染接收面板** |
| 同上打开 `/return-settlement?order_id=missing-id` | 同上 | 结算 `api.get` 抛错被 `catch {}` 吞 → 渲染「归还申请已提交」+「暂无差额」+ `¥0.00`，用户误以为结算为 0 | 终止态「订单不存在」，**不渲染收据明细** |
| 网络中断/5xx（同一 id） | 有效 id，取数失败 | 与上三行同形（同样渲染空表单/伪收据） | 同上终止态（D3：单一终止文案） |

- 上游前置条件：**无**。三条 canonical 路由由 React Router 直接匹配（事实 #2），仅需登录态；请求失败由服务端 404 或网络异常自然产生 → 无「新逻辑不可达」风险。

## 变更设计（实现前锁定）

### D1 方向：三页各补一条「取数失败终止态」，不新增页面、不改路由、不改请求、不改后端

- 判定量（唯一）：**取数结束（`loading === false`）后，页面核心对象仍为空**
  - `/return`、`/staff/receive`：核心对象 = `order`（无订单上下文时表单/面板的提交必然失败）
  - `/return-settlement`：核心对象 = `settlement`（无结算结果时收据金额全 0，无法与「结算为 0」区分）
- 失败时：渲染既有终止文案「订单不存在」，**不渲染**提交表单/接收面板/收据明细。请求本身仍发出（伪 id 只能由服务端判定无效，事实 #10）。
- 有参主链路行为不变（R4 覆盖）。

### D2 `/return`（`ReturnConfirm.jsx`）实现

`if (loading)` 块之后、主 `return (` 之前新增（`order` 无数据即失败；`setOrder` 与 `setLoading(false)` 在同一 async 批次内完成，不会闪终止态）：

```jsx
// #3414：order_id 存在但取数失败（伪 id / 已删除 / 跨租户 / 网络异常）——
// 订单上下文为空时不放行可交互的归还表单（提交必然失败）。
if (!order) {
  return <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen flex items-center justify-center">
    <Text className="text-zinc-400 font-medium">{t("订单不存在")}</Text>
  </View>
}
```

- 既有 `if (!orderId)` 早退（`:154-159`）保持在前，零请求语义不变；`instrument` 失败不触发终止态（订单上下文仍在，发回地址/物流提交均可用，且 `instrument` 只影响信息展示）。
- 影响面：失败入口 → 终止态；成功入口零行为变化。

### D3 `/staff/receive`（`StaffReceiveConfirm.jsx`）实现

同位置、同形状（复用该文件既有 `t("订单不存在")`）：

```jsx
// #3414：订单取数失败时不放行接收面板（拍照/定损/确认接收都依赖订单上下文）。
if (!order) {
  return <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen flex items-center justify-center">
    <Text className="text-zinc-400 font-medium">{t("订单不存在")}</Text>
  </View>
}
```

- 不改动两个附属 effect（`outbound-photos` 已有 `if (!orderId) return`；`instrument-photo-specs` 依赖 `instrument`）。
- `instrument` 单独失败**不**触发终止态：提交会得到显式 400 报错（事实 #15），不会伪造数据；若一并终止会阻断「订单可读、乐器接口偶发抖动」时的合法接收操作（D4）。

### D4 终止文案统一为「订单不存在」（不区分 404 与网络失败）

- Issue 的 `proposed_acceptance` 明确「复用『订单不存在』」；本单不新增 i18n key、不改 `docs/spec/ui/ui.md`。
- 语义：对用户而言两者都是「这个链接打不开这张订单」，且页面无重试控件（与 #3391/#3392 的既有终止态一致，避免同族三套文案）。
- `ReturnSettlement.jsx` 文件无 i18n import，沿用该文件 #3392 的裸中文串写法（`订单不存在`），与 `:74` 完全一致。

### D5 `/return-settlement`（`ReturnSettlement.jsx`）实现

`if (loading)` 块之后新增（`settlement` 为 `null` ⇔ 结算取数未成功，事实 #6）：

```jsx
// #3414：结算取数失败（伪 id / 已删除 / 网络异常）不渲染收据——
// 空对象会被渲染成「暂无差额 + ¥0.00」，与「结算为 0」无法区分。
if (!settlement) {
  return (
    <View className="min-h-screen flex items-center justify-center" style={{ backgroundColor: '#FDFBF7' }}>
      <Text className="text-zinc-400 font-medium">订单不存在</Text>
    </View>
  )
}
```

- 既有 `if (!orderId)` 早退（`:70-77`）与 `useEffect` 的 `if (orderId) … else setLoading(false)`（`:41-45`）**不改**（#3392 已冻结）。
- 收据主体（感谢语/费用更新/返回按钮）在有参主链路零改动；返回按钮用的 `orderId` 派生逻辑不变。

### D6 不新增状态变量、不改 effect 的请求结构

`!order` / `!settlement` 在 `loading === false` 之后判定，等价于「取数已结束且未拿到核心对象」，不需要额外的 `loadFailed` state（更少的改动面、无首帧闪烁）。React 18 在同一 async 函数内 `setOrder` + `setLoading(false)` 自动批处理；即便不批处理，先出现 spinner 再出现表单/终止态，也不会先出现终止态。

### D7 weapp 仅做构建 + 产物探针，不做真机

三页均为共享 jsx，本单只改渲染分支，无平台 API 差异 → R8 覆盖编译与原生标签探针；真机视觉属 Out of Scope（记录为 RISK 而非 PASS）。

### D8 证据形态（8 行，全部由 `scripts/verify-3414.sh` 生成）

- R1/R2/R3 = 三页「伪 id 取数失败」jsdom `render(`（`@testing-library/react` + `MemoryRouter`，fetch 桩按 URL 返回 `404/40400`），每行含**同文件内联复刻修前形态**的负例（可判红），并断言「请求确实发生过」（与 #3392 的零请求判据区分开）。
- R4 = 带参主链路回归（三页在 fixtures 正常返回下仍渲染表单/面板/收据——防止终止态写错位置把正常入口也终止）。
- R5 = 三个改动源文件 ESLint；R6 = H5 生产构建（Vite）；R7 = 全量 `npm run smoke`；R8 = weapp 构建 + wxml 原生标签探针 + 三页 bundle。
- token 唯一源 = 本计划 `## Evidence Contract`；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3414`（#3046）。
- 用例实现约定：每个入口渲染前 `cleanup()` + 重装桩；失败桩用 `global.fetch.mockImplementation` 覆盖（`/orders/` 与 `/user/settlements/` → HTTP 404 + `{code:40400,message:'未找到订单'}`），`afterEach` 调 `installFetchMock()` 还原默认桩；断言在 `waitFor` 稳定后读取 `screen.*` 与 `global.fetch.mock.calls`；请求判定用 **URL 精确形态**（`some(u => u.endsWith('/orders/missing-id'))`），禁止只看 `includes('/orders/')`。

### D9 H5 证据用 Vite `npm run build`，不跑 Taro `build:h5`

`App-H5.jsx` 只在 Vite 产物中（事实 #1）；共享 jsx 的 Taro 侧由 R8 `build:weapp` 覆盖。

### D10 语义权威 = `target_semantics`

目标口径：**取数失败必须终止态，且不得渲染可交互空表单 / 空面板 / 伪收据**；不引用历史基线（现状即缺陷面）。

### D11 不把同族其它页面并入本单

`ShippingInterface`（空壳/无控件）、`ReceivingInterface`（扫描优先）、#3391/#3394/#3395 已归属页面均不属本症状类或已有 owner；一单多症状会让判据混用（见「同族扫描」）。

### D12 `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`

两个标签只标注领域/范围，不派生检查模块 → 登记，不静默忽略。

### D13 不改验收工具/规则

`plan-lint` / `pre-ready-check` / `scripts/tests/**` / `scripts/verify-lib.sh` / `scripts/contract-tokens.sh` / `scripts/api-endpoint-check.sh` 零 diff；本单只改产品代码 + 新增用例/runner。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 三个 H5 页面在「`order_id` 存在但取数失败」（过期分享、已删除订单、跨租户 id、手输笔误、网络异常）时：`/return`、`/staff/receive` 渲染可交互但无订单上下文的表单/接收面板；`/return-settlement` 渲染「归还申请已提交 + 暂无差额 + ¥0.00」的伪收据 |
| trigger | 浏览器命中 `App-H5.jsx:288/305/330` 且带无效 `order_id`；服务端 `GET /api/orders/:id` 与 `GET /api/user/settlements/:id/calculate` 返回 404 `40400`（事实 #7） |
| root cause | 三页把「参数缺失」修好了（#3392 的 `if (!orderId)` 早退），但**没有「参数无效 / 取数失败」的渲染判定**：`ReturnConfirm.jsx:161`、`StaffReceiveConfirm.jsx:137`、`ReturnSettlement.jsx:79` 的 `if (loading)` 之后直接进入主渲染，核心对象为 `null` 时仍渲染表单/面板/收据。判定量停在「id 是否为空」，未覆盖「id 是否有效」 |
| test blind spot | #3392 的用例只覆盖「缺参（零请求）」与「带参（成功）」两端，**没有任何失败桩**（事实 #11）→ 「有 id 但 404」这条中间路径零断言；构建通过 + Console 无报错（`catch` 里只有 `console.error`/空 `catch`），空表单与伪收据不进任何断言 |
| same-class paths | 见「同族扫描」：同症状面仅本单 3 页；`ShippingInterface`/`ReceivingInterface` 不同症状；#3391/#3394/#3395/#3390 已归属 |
| fix layer | 仅三个共享页面组件的**渲染分支**（各 1 个 hunk）；请求结构、路由、后端、DB 全部零改动 |
| red-green | 红：同文件内联复刻修前形态（`NaiveReturnConfirm` 失败仍渲染 `物流信息`/`提交归还`；`NaiveStaffReceiveConfirm` 同构；`NaiveReturnSettlement` 失败仍渲染「暂无差额」/`¥0.00`）→ `R1_NAIVE_PANEL_RED=1`/`R2_…=1`/`R3_NAIVE_RECEIPT_RED=1`；修后同入口出现「订单不存在」且无表单/面板/收据（`R1_TERMINAL_TEXT=1` 等） |
| rejection basis | 只删控件但保留伪收据、或把早退写到 `if (loading)` 之前（把带参入口也终止）→ R1–R4 变红（`R1_NO_SUBMIT_CONTROL` / `R3_NO_RECEIPT` / `R4_*_WITH_PARAM`） |
| prevention | 新增 1 个用例文件（3 个失败入口 + 3 个修前形态负例 + 带参回归），并断言「请求已发出」（区分于 #3392 的零请求判据），使失败分支与缺参分支各自可判红 |
| blast radius | 仅「取数失败」语义在 3 个页面各 1 处改变（空表单/面板/伪收据 → 终止文案）；成功链路（归还提交、接收提交、结算收据、返回按钮、订单/乐器信息展示）零改动；weapp 与 H5 同享同一 jsx |
| semantics authority | 本单为 `target_semantics`（目标口径 = 取数失败必须终止态、不得渲染可交互空界面 / 伪收据）；不引用历史基线口径 |
| observability | 前端无既有埋点通道，本单不新增日志/埋点；判定靠渲染断言与请求 URL 断言，不靠运行时观测 → 记录为已知边界 |
| rollback | 三个单文件各 1 个 `if` 早退 hunk，无 schema/接口依赖 → revert 即回原行为 |
| follow-ups | 无新增；同族剩余面已在 #3390/#3391/#3394/#3395 有 owner |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `/return` 伪 id 取数失败 → 终止态：请求已发生但订单为 404 `40400`；`render(` 后出现「订单不存在」，无「物流信息」/「提交归还」，无 spinner；修前形态负例仍渲染表单（可判红） | `frontend-mobile/src/pages/ReturnConfirm.jsx`、`frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx` | `bash scripts/verify-3414.sh r1`（内部 `vitest run -t '^R1 '` + `@testing-library/react` `render(`，入口 `/return?order_id=missing-id`） | 修后工作树；fetch 桩对 `/orders/missing-id` 返回 404 `40400`；STAFF token | H5（jsdom 渲染同一共享 jsx） | `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ORDER_REQUEST_FIRED=1`、`R1_NO_SUBMIT_CONTROL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0` | `docs/evidence/3414/R1-return-fetch-failure.txt` |
| R2 `/staff/receive` 伪 id 取数失败 → 终止态：出现「订单不存在」，无「接收确认」/「定损评估」/「确认接收」，无 spinner；订单请求已发生且无乐器请求（订单失败即不推导）；修前形态负例仍渲染面板（可判红） | `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`、`frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx` | `bash scripts/verify-3414.sh r2`（内部 `vitest run -t '^R2 '` + `render(`，入口 `/staff/receive?order_id=missing-id`） | 修后工作树；fetch 桩 404 `40400`；STAFF token | H5（jsdom） | `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ORDER_REQUEST_FIRED=1`、`R2_NO_RECEIVE_CONTROL=1`、`R2_NAIVE_PANEL_RED=1`、`R2_VITEST_EXIT=0` | `docs/evidence/3414/R2-staff-receive-fetch-failure.txt` |
| R3 `/return-settlement` 伪 id 取数失败 → 终止态：出现「订单不存在」，无「归还申请已提交」/「暂无差额」/「实际租金」/`¥0.00`，无 spinner；结算与订单请求均已发生；修前形态负例仍渲染伪收据（可判红） | `frontend-mobile/src/pages/ReturnSettlement.jsx`、`frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx` | `bash scripts/verify-3414.sh r3`（内部 `vitest run -t '^R3 '` + `render(`，入口 `/return-settlement?order_id=missing-id`） | 修后工作树；fetch 桩 404 `40400`；STAFF token | H5（jsdom） | `R3_TERMINAL_TEXT=1`、`R3_NO_SPINNER=1`、`R3_SETTLEMENT_REQUEST_FIRED=1`、`R3_NO_RECEIPT=1`、`R3_NAIVE_RECEIPT_RED=1`、`R3_VITEST_EXIT=0` | `docs/evidence/3414/R3-return-settlement-fetch-failure.txt` |
| R4 带参主链路零回归（默认 fixtures 正常返回）：`/return?order_id=order-1&instrument=inst-1` 渲染「归还乐器」+「物流信息」；`/staff/receive?order_id=order-1&instrument=inst-1` 渲染「接收确认」+「定损评估」；`/return-settlement?order_id=order-1` 渲染「归还申请已提交」+「暂无差额」 | `frontend-mobile/src/pages/ReturnConfirm.jsx`、`frontend-mobile/src/pages/StaffReceiveConfirm.jsx`、`frontend-mobile/src/pages/ReturnSettlement.jsx`、`frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx` | `bash scripts/verify-3414.sh r4`（内部 `vitest run -t '^R4 '` + 三条 `render(` 带参入口） | 修后工作树；`fixtures.order` / `fixtures.instrument` 正常返回 | H5（jsdom） | `R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_VITEST_EXIT=0` | `docs/evidence/3414/R4-with-param-regression.txt` |
| R5 三个改动源文件 ESLint `no-undef` 为 0 | `scripts/verify-3414.sh` | `bash scripts/verify-3414.sh r5`（`npx eslint` 逐文件，Node 22） | 修后工作树 | H5 + weapp 共用源 | `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=3` | `docs/evidence/3414/R5-eslint.txt` |
| R6 H5 生产构建（Vite `npm run build`）通过 | `scripts/verify-3414.sh` | `bash scripts/verify-3414.sh r6`（`npm run build`，Node 22） | 修后工作树 | H5（Vite 生产构建） | `R6_H5_BUILD_EXIT=0` | `docs/evidence/3414/R6-h5-build.txt` |
| R7 冒烟全量回归通过（含本单新增用例与 #3392 既有缺参用例） | `frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx`、`scripts/verify-3414.sh` | `bash scripts/verify-3414.sh r7`（`npm run smoke`，Node 22） | 修后工作树 | H5（jsdom 全量） | `R7_SMOKE_EXIT=0`、`R7_SMOKE_PASSED_FILES_POSITIVE=1`、`R7_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3414/R7-smoke.txt` |
| R8 weapp 构建通过、产物无原生 HTML 交互标签、三页 bundle 存在（共享 jsx 的 Taro 编译不回退） | `scripts/verify-3414.sh` | `bash scripts/verify-3414.sh r8`（`npm run build:weapp` + wxml 探针，Node 22） | 修后工作树；`dist-weapp/` 由本次构建生成 | weapp | `R8_WEAPP_BUILD_EXIT=0`、`R8_WEAPP_NATIVE_TAGS=0`、`R8_WEAPP_PAGE_BUNDLE=3` | `docs/evidence/3414/R8-weapp-probe.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | fetch 桩覆写：`/orders/missing-id` → HTTP 404 + `{code:40400,message:'未找到订单'}`；`localStorage.token=makeToken()`（STAFF）；入口 `/return?order_id=missing-id`；负例 `NaiveReturnConfirm`（内联复刻 `:161` 后无 `!order` 早退） | `render(<MemoryRouter initialEntries={['/return?order_id=missing-id']}><Routes><Route path="/return" element={<ReturnConfirm />} /></Routes></MemoryRouter>)` | `docs/evidence/3414/R1-return-fetch-failure.txt` | 见 Assertions R1 | 去掉 `!order` 早退（恢复修前形态）→ `R1_TERMINAL_TEXT 变 0`、`R1_NO_SUBMIT_CONTROL 变 0`；负例不再渲染表单 → `R1_NAIVE_PANEL_RED 变 0`；把早退写在 `if (loading)` 之前 → `R1_NO_SPINNER 变 0` |
| R2 | 同 R1 的 404 桩；入口 `/staff/receive?order_id=missing-id`；负例 `NaiveStaffReceiveConfirm` | `render(<MemoryRouter initialEntries={['/staff/receive?order_id=missing-id']}><Routes><Route path="/staff/receive" element={<StaffReceiveConfirm />} /></Routes></MemoryRouter>)` | `docs/evidence/3414/R2-staff-receive-fetch-failure.txt` | 见 Assertions R2 | 恢复修前形态 → `R2_TERMINAL_TEXT 变 0`、`R2_NO_RECEIVE_CONTROL 变 0`；负例请求未发生 → `R2_NAIVE_PANEL_RED 变 0` |
| R3 | 同 R1 的 404 桩（`/user/settlements/missing-id/calculate` 与 `/orders/missing-id` 都 404）；入口 `/return-settlement?order_id=missing-id`；负例 `NaiveReturnSettlement`（复刻 `:79` 后直接渲染收据） | `render(<MemoryRouter initialEntries={['/return-settlement?order_id=missing-id']}><Routes><Route path="/return-settlement" element={<ReturnSettlement />} /></Routes></MemoryRouter>)` | `docs/evidence/3414/R3-return-settlement-fetch-failure.txt` | 见 Assertions R3 | 恢复修前形态 → `R3_TERMINAL_TEXT 变 0`、`R3_NO_RECEIPT 变 0`；负例不渲染伪收据 → `R3_NAIVE_RECEIPT_RED 变 0` |
| R4 | 默认 `installFetchMock()`：`/orders/*` → `fixtures.order`（`instrument_id='inst-1'`）、`/public/instruments/*` → `fixtures.instrument`、`/user/settlements/*` → 兜底 `{list: []}`；三条带参入口 | 三条 `render(<MemoryRouter initialEntries={[...]}>…)` | `docs/evidence/3414/R4-with-param-regression.txt` | 见 Assertions R4 | 早退条件写成 `if (!order)` 但放到 `if (loading)` 之前 → 三条带参入口全部终止（`R4_*_WITH_PARAM 变 0`）；`!settlement` 写成 `!orderDeposit` → 结算页在有结算无押金时被终止（`R4_SETTLEMENT_WITH_PARAM 变 0`） |
| R5 | 修后 fix commit 工作树 + Node 22；`pages/ReturnConfirm.jsx`、`pages/StaffReceiveConfirm.jsx`、`pages/ReturnSettlement.jsx` | `npx eslint` 逐文件（`frontend-mobile/`） | `docs/evidence/3414/R5-eslint.txt` | 见 Assertions R5 | 漏 import（如新增 `Text` 未引入）→ `R5_ESLINT_NO_UNDEF` 非 `0`；只 lint 1 文件 → `R5_ESLINT_FILES` 变 `1` |
| R6 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3414/R6-h5-build.txt` | 见 Assertions R6 | 构建失败 → `R6_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） |
| R7 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量（含本单新增与 #3392 既有用例） | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3414/R7-smoke.txt` | 见 Assertions R7 | 既有用例回归（如带参归还页被终止）→ `R7_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `R7_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `R7_SMOKE_FAILED_TOKENS` 非 `0` |
| R8 | 修后 fix commit 工作树 + Node 22；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + wxml 原生标签探针 + 三页 bundle 存在 | `docs/evidence/3414/R8-weapp-probe.txt` | 见 Assertions R8 | weapp 可达路径引入原生 `div/img/button` → `R8_WEAPP_NATIVE_TAGS` 非 `0`；任一页未进构建（`dist-weapp/pages-weapp/{return-confirm,staff-receive-confirm,return-settlement}/index.js` 缺失）→ `R8_WEAPP_PAGE_BUNDLE` 非 `3` |

### Assertions

- **R1**：`R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ORDER_REQUEST_FIRED=1`、`R1_NO_SUBMIT_CONTROL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0`。
  - 断言对象是**渲染出的 DOM 文本 + 真实请求 URL**：`waitFor` 稳定后 `screen.getByText('订单不存在')` 命中、`screen.queryByText('加载中...')` 为 `null`；`global.fetch.mock.calls` 中**存在** `url.endsWith('/orders/missing-id')`（证明这是「id 有效传入但服务端判定无效」的触发类，不是 #3392 的零请求类）；`screen.queryByText('物流信息')`、`screen.queryByText('提交归还')`、`screen.queryByText('请先拍照存档')` 均为 `null`。
  - 可假性：同文件内联 `NaiveReturnConfirm`（复刻修前「`if (loading)` 之后直接渲染表单」）在 404 桩下必须渲染「物流信息」+「提交归还」且**没有**「订单不存在」→ `R1_NAIVE_PANEL_RED=1`。
- **R2**：`R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ORDER_REQUEST_FIRED=1`、`R2_NO_RECEIVE_CONTROL=1`、`R2_NAIVE_PANEL_RED=1`、`R2_VITEST_EXIT=0`。
  - 出现「订单不存在」、无「加载中...」；存在 `url.endsWith('/orders/missing-id')`；`queryByText('接收确认')`、`queryByText('定损评估')`、`queryByText('确认接收')`、`queryByText('拍照留档')` 均为 `null`；**无**任何 `/public/instruments/` 请求（订单失败即不推导乐器）。
  - 可假性：`NaiveStaffReceiveConfirm` 复刻修前形态 → 渲染「接收确认」+「定损评估」且无终止文案。
- **R3**：`R3_TERMINAL_TEXT=1`、`R3_NO_SPINNER=1`、`R3_SETTLEMENT_REQUEST_FIRED=1`、`R3_NO_RECEIPT=1`、`R3_NAIVE_RECEIPT_RED=1`、`R3_VITEST_EXIT=0`。
  - 出现「订单不存在」、无「加载中...」；存在 `url.includes('/user/settlements/missing-id/calculate')`；`queryByText('归还申请已提交')`、`queryByText('暂无差额')`、`queryByText('实际租金')`、`queryByText('费用更新（预估）')` 均为 `null`（伪收据不再冒充结算结果）。
  - 可假性：`NaiveReturnSettlement` 直接渲染收据 → 渲染「归还申请已提交」+「暂无差额」且无「订单不存在」。
- **R4**：`R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_VITEST_EXIT=0`。
  - `/return?order_id=order-1&instrument=inst-1`：出现「归还乐器」与「物流信息」，请求命中 `/orders/order-1` 与 `/public/instruments/inst-1`。
  - `/staff/receive?order_id=order-1&instrument=inst-1`：出现「接收确认」与「定损评估」。
  - `/return-settlement?order_id=order-1`：出现「归还申请已提交」与「暂无差额」，请求命中 `/user/settlements/order-1/calculate`。
- **R5**：`R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=3`。
- **R6**：`R6_H5_BUILD_EXIT=0`。
- **R7**：`R7_SMOKE_EXIT=0`、`R7_SMOKE_PASSED_FILES_POSITIVE=1`、`R7_SMOKE_FAILED_TOKENS=0`。
- **R8**：`R8_WEAPP_BUILD_EXIT=0`、`R8_WEAPP_NATIVE_TAGS=0`、`R8_WEAPP_PAGE_BUNDLE=3`。
- **provenance**：8 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL` / `MISS:` / `VALUE_MISMATCH:` / `EMIT_INVALID:`；`docs/evidence/3414/` 内不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` / 无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3414/R1-return-fetch-failure.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3414/R2-staff-receive-fetch-failure.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3414/R3-return-settlement-fetch-failure.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3414/R4-with-param-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3414/R5-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3414/R6-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3414/R7-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3414/R8-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3414.sh r1` | `docs/evidence/3414/R1-return-fetch-failure.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R1 '` + `render(` DOM 与请求断言 `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ORDER_REQUEST_FIRED=1`、`R1_NO_SUBMIT_CONTROL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ORDER_REQUEST_FIRED=1`、`R1_NO_SUBMIT_CONTROL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0` | 去掉 `!order` 早退 → `R1_TERMINAL_TEXT` 与 `R1_NO_SUBMIT_CONTROL` 变 `0`；负例不再渲染表单 → `R1_NAIVE_PANEL_RED` 变 `0` | dev |
| R2 | `bash scripts/verify-3414.sh r2` | `docs/evidence/3414/R2-staff-receive-fetch-failure.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R2 '` + `render(` DOM 与请求断言 `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ORDER_REQUEST_FIRED=1`、`R2_NO_RECEIVE_CONTROL=1`、`R2_NAIVE_PANEL_RED=1`、`R2_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ORDER_REQUEST_FIRED=1`、`R2_NO_RECEIVE_CONTROL=1`、`R2_NAIVE_PANEL_RED=1`、`R2_VITEST_EXIT=0` | 去掉 `!order` 早退 → `R2_TERMINAL_TEXT` 与 `R2_NO_RECEIVE_CONTROL` 变 `0`；负例未渲染面板 → `R2_NAIVE_PANEL_RED` 变 `0` | dev |
| R3 | `bash scripts/verify-3414.sh r3` | `docs/evidence/3414/R3-return-settlement-fetch-failure.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R3 '` + `render(` DOM 与请求断言 `R3_TERMINAL_TEXT=1`、`R3_NO_SPINNER=1`、`R3_SETTLEMENT_REQUEST_FIRED=1`、`R3_NO_RECEIPT=1`、`R3_NAIVE_RECEIPT_RED=1`、`R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R3_TERMINAL_TEXT=1`、`R3_NO_SPINNER=1`、`R3_SETTLEMENT_REQUEST_FIRED=1`、`R3_NO_RECEIPT=1`、`R3_NAIVE_RECEIPT_RED=1`、`R3_VITEST_EXIT=0` | 去掉 `!settlement` 早退 → `R3_TERMINAL_TEXT` 与 `R3_NO_RECEIPT` 变 `0`；负例不渲染伪收据 → `R3_NAIVE_RECEIPT_RED` 变 `0` | dev |
| R4 | `bash scripts/verify-3414.sh r4` | `docs/evidence/3414/R4-with-param-regression.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R4 '` + 三条带参 `render(` DOM 断言 `R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_VITEST_EXIT=0` | 早退放到 `if (loading)` 之前 → 三条带参入口被终止（`R4_*_WITH_PARAM` 变 `0`）；`!settlement` 误写为 `!orderDeposit` → `R4_SETTLEMENT_WITH_PARAM` 变 `0` | dev |
| R5 | `bash scripts/verify-3414.sh r5` | `docs/evidence/3414/R5-eslint.txt` | exit 0；首行 provenance；三文件 ESLint 退出码与 `no-undef` 命中 `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=3`；末行 `RESULT: PASS` | `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=3` | 漏 import → `R5_ESLINT_NO_UNDEF` 非 `0`；只 lint 一文件 → `R5_ESLINT_FILES` 变 `1` | dev |
| R6 | `bash scripts/verify-3414.sh r6` | `docs/evidence/3414/R6-h5-build.txt` | exit 0；首行 provenance；`npm run build` 退出码进 token `R6_H5_BUILD_EXIT=0`；末行 `RESULT: PASS` | `R6_H5_BUILD_EXIT=0` | 构建失败 → `R6_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） | dev |
| R7 | `bash scripts/verify-3414.sh r7` | `docs/evidence/3414/R7-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码与汇总 `R7_SMOKE_EXIT=0`、`R7_SMOKE_PASSED_FILES_POSITIVE=1`、`R7_SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `R7_SMOKE_EXIT=0`、`R7_SMOKE_PASSED_FILES_POSITIVE=1`、`R7_SMOKE_FAILED_TOKENS=0` | 既有用例回归 → `R7_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `R7_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `R7_SMOKE_FAILED_TOKENS` 非 `0` | dev |
| R8 | `bash scripts/verify-3414.sh r8` | `docs/evidence/3414/R8-weapp-probe.txt` | exit 0；首行 provenance；`npm run build:weapp` 退出码 + 原生标签探针命中数 + 三页 bundle 存在 `R8_WEAPP_BUILD_EXIT=0`、`R8_WEAPP_NATIVE_TAGS=0`、`R8_WEAPP_PAGE_BUNDLE=3`；末行 `RESULT: PASS` | `R8_WEAPP_BUILD_EXIT=0`、`R8_WEAPP_NATIVE_TAGS=0`、`R8_WEAPP_PAGE_BUNDLE=3` | 引入原生 `div/img/button` → `R8_WEAPP_NATIVE_TAGS` 非 `0`；任一页未进构建 → `R8_WEAPP_PAGE_BUNDLE` 非 `3` | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | `@testing-library/react` `render(` + `MemoryRouter` 真实渲染，断言 DOM 文本、请求 URL 与修前形态负例 |
| R2 | render | 同上（接收面板 + 负例对照） |
| R3 | render | 同上（伪收据 + 负例对照） |
| R4 | render | 同上（三条带参主链路回归） |
| R5 | build | 改动源文件 ESLint |
| R6 | build | Vite H5 生产构建 |
| R7 | render | jsdom 冒烟全量（用例均以 `render(` 渲染页面） |
| R8 | build | weapp 构建 + wxml 探针 + 三页 bundle 存在 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| H5 生产入口 | `frontend-mobile/src/main.jsx:3`、`frontend-mobile/package.json` | `main.jsx` import `App-H5.jsx`；`build` = `vite build` |
| 路由表 | `frontend-mobile/src/App-H5.jsx:287-288`、`:304-305`、`:329-330` | 三条 canonical 路由 + 三条路径参数路由均注册；本单不修改该文件（D7 同源约束，见下 D8 说明） |
| `/return` 组件 | `frontend-mobile/src/pages/ReturnConfirm.jsx:44-69/154-165/167` | `!orderId` 早退存在（#3392）；`if (loading)` 之后无 `!order` 判定 |
| `/staff/receive` 组件 | `frontend-mobile/src/pages/StaffReceiveConfirm.jsx:37-57/130-141/143` | `!orderId` 早退存在；`if (loading)` 之后无 `!order` 判定 |
| `/return-settlement` 组件 | `frontend-mobile/src/pages/ReturnSettlement.jsx:21-45/70-85/87` | `!orderId` 早退存在；`if (loading)` 之后无 `!settlement` 判定 |
| 服务端失败语义 | `backend/handlers/order.go:455-461`、`backend/handlers/user_settlement.go:65-68` | 伪 id → HTTP 404 + `code:40400` + `未找到订单` |
| 客户端取数语义 | `frontend-mobile/src/services/api.js:508-535`、`:566-594` | `api.get` 非 2xx 抛出；`apiFetch` 返回 Response（调用方读 `code`） |
| 可复用文案 | `frontend-mobile/src/i18n/locales/zh-CN.json:203`、`src/i18n/index.js:17` | 「订单不存在」已入字典；`t()` 缺失回退原串 |
| 测试面 | `frontend-mobile/scripts/page-smoke/` | 三页仅有 #3392 的缺参/带参用例，失败分支零断言（事实 #11） |
| 测试档位 | `frontend-mobile/vitest.config.js`、`scripts/page-smoke/setup.js`、`mock-platform.js`、`fixtures.js` | include `scripts/page-smoke/**/*.test.jsx`；`installFetchMock` 自动安装；可覆盖 `mockImplementation` |
| 接口注册 | `bash scripts/api-endpoint-check.sh --check` | 6 条端点 `OK=6 UNKNOWN=0`（事实 #14） |
| weapp 侧 | `pages-weapp/return-confirm/index.tsx:2`、`pages-weapp/staff-receive-confirm/index.tsx:2`、`pages-weapp/return-settlement/index.tsx:2`、`app.config.ts:24/29/37` | 同一共享 jsx；本单分支无平台 API |

**差异核对与损坏输入拒绝**

- Issue 正文行号（`ReturnSettlement.jsx:44-53`、`ReturnConfirm.jsx:164`、`StaffReceiveConfirm.jsx:134`）相对 `origin/develop` 已有 +2～+6 行漂移（#3392 合入后行号变化）；本计划一律使用本轮实测行号（事实 #4–#6），实现以 `if (loading)` 块位置为锚点，不按 Issue 的行号硬编码。
- Issue 正文 `ReturnSettlement.jsx:44-53` 描述「`code !== 20000` 或抛错时 `settlement` 保持 null」与实测一致（事实 #6）；`catch {}` 为空是既有实现，本单不改。
- 夹具必须让**终止文案**、**表单/面板/收据文本**、**请求 URL** 三者唯一可辨：`getByText('订单不存在')`、`queryByText('物流信息')`、`queryByText('接收确认')`、`queryByText('暂无差额')`、`fetch.mock.calls` 的 `endsWith('/orders/missing-id')`；不接受「源码里出现某字符串」这类代理证据。
- `?order_id=missing-id` 必须**真的被请求**（否则 R1–R3 会退化成 #3392 的零请求场景，判据失真）→ 失败桩只拦响应，不阻止请求，并显式断言请求已发生。
- 若实现时发现三页的 `if (loading)` 邻域被并发改动，以本计划 D2/D3/D5 的**插入位置**为准 rebase，不改判定量。

**工具预检（light 边界）**

- 本轮只读：`gh issue view`、`git fetch/log/show`、`grep`、`sed`、`ls`、`bash scripts/select-checks.sh`、`bash scripts/api-endpoint-check.sh --check`、`bash ~/.config/opencode/scripts/issue-context.sh`、`bash scripts/plan-lint.sh`（本地草稿自检）。
- `/work` 的重命令（`vitest` / `npm run build` / `npm run smoke` / `npm run build:weapp` / `eslint`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并使用 Node 22。
- 盲区：jsdom 不做布局计算，R1–R4 只证明分支/请求/文本语义，不证明视觉位置；weapp 真机与视觉不在本单（D7）；React 18 批处理保证「不会先显终止态」，但极端并发渲染顺序不被 jsdom 断言覆盖 → 由 R4 带参回归做反向保护。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 三页各补一条「取数失败终止态」，判定量 = 取数结束后核心对象是否为空（`order` / `settlement`）；不新增页面、不改路由、不改请求 | Architect | 伪 id 只能由服务端判定，因此「请求已发生 → 失败 → 终止」是本单唯一可行判据 | 若审计要求改判定量（如改为「先校验 id 格式」）→ 回 Architect（客户端无法判定 id 有效性，会引入正则白名单假设） |
| **D2** 早退插在 `if (loading)` **之后**、主 `return` 之前 | Architect | `order`/`settlement` 初值为 `null`，放在 `loading` 之前会把首帧与主链路一起终止 | 若审计要求提前 → 必须先引入「独立失败 state」，否则 `R4_*_WITH_PARAM` 判红 |
| **D3** 终止文案统一「订单不存在」（404 与网络失败共用） | Architect | Issue `proposed_acceptance` 明确「复用『订单不存在』」；不新增 i18n key、不改 `ui.md` | 若审计要求区分「加载失败」→ 需新增文案 + i18n 字典 + 断言（回 Architect，属范围变更） |
| **D4** `instrument` 单独失败不触发终止态 | Architect | 订单上下文仍在（发回地址/物流/接收提交均可用）；`instrument_sn` 为 `binding:"required"`，缺值只会显式 400（事实 #15） | 若审计认为应一并终止 → 回 Architect（会让「乐器接口抖动」阻断合法接收操作） |
| **D5** `/return-settlement` 以 `!settlement` 为判定量（不用 `!orderDeposit`） | Architect | 押金是可选行（`orderDeposit != null` 才渲染，`:121`），结算结果是收据主体 | 若审计改为 `!orderDeposit` → `R4_SETTLEMENT_WITH_PARAM` 判红（真实结算无押金时被误终止） |
| **D6** 不新增 `loadFailed` state、不改 effect 请求结构 | Architect | `loading===false && !core` 与「失败」等价；改动面最小、无首帧闪烁 | 若审计要求显式 state → 回 Architect 重写 R1–R4 断言 |
| **D7** weapp 仅构建 + 产物探针，不做真机 | Architect | 本单分支无平台 API；三页均为共享 jsx | 记录为 RISK 而非 PASS：weapp 真机属 Out of Scope |
| **D8** 本单**不改** `App-H5.jsx`（路径参数兼容层归 #3390） | Architect | canonical 路由已接线；#3390 是 `App-H5.jsx` 的 owner（`status:ready`） | 若审计要求顺手改路径参数 → 回 Architect（与 #3390 冲突） |
| **D9** 证据 8 行全部由 `scripts/verify-3414.sh` 生成（`verify-lib` 对账） | Architect | #3046：token 唯一源 = 本计划合同；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3414` | 缺行/改名 → plan-lint / P12 判红 |
| **D10** H5 证据用 Vite `npm run build`，不跑 Taro `build:h5` | Architect | `App-H5.jsx` 只在 Vite 产物中；共享 jsx 的 Taro 侧由 R8 覆盖 | 若审计要求 `build:h5` → 回 Architect 追加行（不改 Files 结论） |
| **D11** 同族其它页面不并入本单 | Architect | 症状形态不同（空壳无控件 / 扫描优先）或已有 owner（#3390/#3391/#3394/#3395） | 若审计要求扩张 → 回 Architect 重新拆分 |
| **D12** `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile` | Architect | 两标签只标注领域/范围，不派生检查模块 | 已登记 |
| **D13** 语义权威 = `target_semantics` | Architect | 不涉及历史基线对比；`## Bug Reflection Matrix` 的 semantics authority 行声明 | 若审计要求按历史基线评 → 回 Architect（会让「伪收据」被当作既有行为放过） |
| **D14** 不改验收工具/规则（`plan-lint` / `pre-ready-check` / `scripts/tests/**` / `verify-lib` / `contract-tokens`） | Architect | 本单只改产品代码 + 新增 runner/用例 | 任何工具改动 → REJECT（验收规则独立性） |

## Out of Scope

- **缺参类**（无 `order_id` / `null` / `undefined` 字面量）：已由 **#3392** 覆盖（`status:waitForConfirm`），本单不重复其判据与用例。
- **路径参数形态**（`/return/:orderId`、`/staff/receiving/:orderId`、`/return-settlement/:orderId` 的兼容层）：归 **#3390**（`status:ready`）；本单终止态在其落地后仍作为 fail-closed 兜底。
- **永久 spinner 类**：`/payment`、`/repair-quote` → **#3394**；`/receive`、`/content` → **#3391**。
- **空 id 请求类**：`/instrument` → **#3395**。
- **同族其它页面**：`/staff/shipping`（失败后仅标题空壳，无可交互控件、无伪造金额）、`/staff/receiving`（扫描优先、内容按 `currentItem` 门控）不属本症状类，不修改（D11）。
- **不改后端**：`backend/**` 零 diff；不改 `GET /api/orders/:id`、`GET /api/user/settlements/:id/calculate`、`GET /api/public/instruments/:id`、`PUT /api/warehouse/orders/:id/return-inspect` 契约，不改 DB/迁移。
- **不新增/不删除路由、不改 `App-H5.jsx`**（D8）。
- **不新增 i18n 字符串、不改 `docs/spec/ui/ui.md`、不改 `docs/cases/*`**（D3；三页与 weapp 行为一致，不产生新的跨端差异）。
- **不改交互控件**：无新增/删除按钮、输入框、上传入口；`提交归还`、拍照、`确认接收`、`返回` 等控件零改动。
- **不新增分布式/流程类状态**：不引入「失败重试」按钮、不改 `keepalive`/返回栈语义。
- **weapp 真机视觉/手势**：R8 只证明构建通过 + 产物无原生 HTML 交互标签 + 三页 bundle 存在（D7）。
- **不改验收工具/规则**：`~/.config/opencode/scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/tests/**`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh` 零 diff（D14）。
- **不新增依赖/页面注册**：`package.json`、`app.config.ts`、`App-H5.jsx` 零改动。

## Files（变更文件清单）

- `frontend-mobile/src/pages/ReturnConfirm.jsx`
- `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`
- `frontend-mobile/src/pages/ReturnSettlement.jsx`
- `frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx`
- `scripts/verify-3414.sh`
- `docs/evidence/3414/plan.md`
- `docs/evidence/3414/evidence.json`
- `docs/evidence/3414/pre-ready-3414.json`
- `docs/evidence/3414/R1-return-fetch-failure.txt`
- `docs/evidence/3414/R2-staff-receive-fetch-failure.txt`
- `docs/evidence/3414/R3-return-settlement-fetch-failure.txt`
- `docs/evidence/3414/R4-with-param-regression.txt`
- `docs/evidence/3414/R5-eslint.txt`
- `docs/evidence/3414/R6-h5-build.txt`
- `docs/evidence/3414/R7-smoke.txt`
- `docs/evidence/3414/R8-weapp-probe.txt`

### Workload

- Size: S
- Basis: 3 个产品源文件（各 1 个渲染早退 hunk）+ 1 个新增 jsdom 用例文件（4 个 `it`，含 3 个修前形态负例组件）+ 1 个证据 runner；8 条证据行（4 渲染、1 ESLint、1 H5 构建、1 全量冒烟、1 weapp 构建+探针）；无 migration / 无 API 变更 / 无 DB / 无跨仓依赖 / 无新增依赖 / 无新增页面或路由
- Confidence: high

## Dependencies

无

## Rollback

三个单文件各 1 个渲染早退 hunk + 1 个新增用例文件 + 1 个 runner；无 schema/接口/依赖变更 → `git revert` 即回原行为（失败时恢复为「空表单/伪收据」，不影响请求与提交链路）。

*Model: deepseek-v4.1-flash*

