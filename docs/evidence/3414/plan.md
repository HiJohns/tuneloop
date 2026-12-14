## Accepted Plan (Rev 2)

Issue: #3414 — [Follow-up] H5 三页在「订单不存在/取数失败」时仍渲染空表单与误导性空收据（#3392 同类剩余面）
Checks-Index: v1

Tags: bug, frontend, scope:mobile, followup:acceptance

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,frontend,scope:mobile" --files "frontend-mobile/src/pages/ReturnConfirm.jsx,frontend-mobile/src/pages/StaffReceiveConfirm.jsx,frontend-mobile/src/pages/ReturnSettlement.jsx,frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx,frontend-mobile/scripts/page-smoke/mock-platform.js,scripts/verify-3414.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`：标签不在 `prompts/checks/index.tsv`，按 **D12** 登记，不静默忽略。
> - **已选中但触发器不匹配**：`SKIP:CHECK_TRIGGER_NOT_MATCHED frontend-diag`（该模块触发词是 `ReferenceError`/`TypeError`/`白屏`/Console 报错；本单是「取数失败后的渲染分支缺失」，无运行时异常）。
> - **已选中并执行**：`api-path-check`（本单不改请求 URL/方法/参数，只改失败后的渲染分支 + 测试桩；沿用 #3392 已核验的 6 条已注册端点，见「事实口径」#14）。
> - `WARN:CHECK_CAP dropped=...`：未选中即禁止打开，改为内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单**不新增/不修改任何产品控件**，只把「取数失败」导向既有终止文案；控件可达性由 R4 带参回归的 `render(` DOM 断言承担）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：`ReturnConfirm`/`StaffReceiveConfirm` 的 `catch` 保留 `console.error`；`ReturnSettlement` 的既有 `catch {}` 本单不改语义，但**其后果已显式化为终止态**）、
>   `SKIP:CHECK_NOT_SELECTED reachability.md`（内联：可达入口 = canonical 路由 `App-H5.jsx:288/305/330` + 深入链接）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：零 `backend/**` diff、不改 API 契约、不改模型/DB）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，结果正确性由渲染断言直接判定）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `npm run build:weapp` / `eslint` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

### Rev 2 变更摘要（相对 Rev 1）

| # | Rev 1 | Rev 2 | 依据 |
|---|-------|-------|------|
| 1 | R4 依赖默认桩/兜底 `{list: []}`：`/user/settlements/:id/calculate` 无成功分支 | 共享桩 `mock-platform.js` **新增该端点成功分支**（返回真实 handler 同形对象：`{order_id, actual_rent_days:3, actual_rent_amount:30000, fee_items:[]}`），作为**单一 owner** | 事实 #18/#19/#20；D15 选择 Option B（而非 per-file 内联桩） |
| 2 | `### Files` 只含 `fetch-failure-terminal-3414.test.jsx` + `verify-3414.sh` | 追加 `frontend-mobile/scripts/page-smoke/mock-platform.js`；**不改** `missing-param-terminal-3392.test.jsx`（其 R4 断言文本与绿态均保持） | D15 |
| 3 | R4 只断言「不出现终止文案」 | R4 增断言「渲染**响应派生值**」：`R4_SETTLEMENT_RECEIPT_RICH=1`（`实际租期` + `¥300.00`，伪造 `{}` 永远产出 `¥0.00` 且无该行）与 `R4_SETTLEMENT_STUB_SHAPE=1`（直接钉住桩返回对象形态，防退化回 list 折叠） | 语义变更规则 2（负例必须证明旧行为不再发生） |
| 4 | 无既有断言影响说明 | 新增 `### 既有断言与 fixture 影响清单（语义变更）`：登记 #3392 R4「断言不变、绿的原因改变」，并说明为何无需翻转断言文本 | AGENTS.md §语义变更：必须翻转旧断言（规则 1/3） |
| 5 | 无实施状态 | 新增 `## 实施状态`：fix commit `46b6e675a` 已在 `origin/issue-3414`，R1–R3 已 PASS；Rev 2 解除 R4–R8 阻塞 | 评论 #2/#3 |

其余章节（D1–D14、同族扫描、可达性、Bug Reflection Matrix、R1–R3/R5–R8 判据、Out of Scope）沿用 Rev 1，未变更。

## 事实口径与现状核对（只读，`origin/develop` @ `ed3fbd9db`，`origin/issue-3414` @ `46b6e675a`）

| # | 事实 | 证据（可复现命令/位置） |
|---|------|--------------------------|
| 1 | H5 生产入口是 Vite + `App-H5.jsx` 路由表（不是 Taro H5） | `frontend-mobile/src/main.jsx:3`；`frontend-mobile/package.json` 的 `build` = `vite build` |
| 2 | 三条 canonical 路由已注册（入参形态为 query） | `frontend-mobile/src/App-H5.jsx:288`（`/return`）、`:305`（`/staff/receive`）、`:330`（`/return-settlement`）；路径形态 `:287`/`:304`/`:329`（归 #3390） |
| 3 | #3392 的**缺参**终止态已合入 `origin/develop` | `git merge-base --is-ancestor 9bea07233 origin/develop` → 是；`ReturnConfirm.jsx:154-159`、`StaffReceiveConfirm.jsx:130-135`、`ReturnSettlement.jsx:70-77` 均为 `if (!orderId)` 早退 + `订单不存在` |
| 4 | `/return`：**有 `order_id` 但订单取数失败**时 `order` 保持 `null`，`loading` 转 false 后渲染完整归还表单 | `ReturnConfirm.jsx:44-69`（`:53` 才 `setOrder`，`:64 catch` 仅 `console.error`，`:67 setLoading(false)`）；`:161 if (loading)`；`:167` 起主渲染对 `order` 无早退 |
| 5 | `/staff/receive` 同构：订单失败后仍渲染接收面板（拍照留档 + 定损评估 + 确认接收） | `StaffReceiveConfirm.jsx:37-57`（`:44` 才 `setOrder`，`:55` 仅 `console.error`，`:56 setLoading(false)`）；`:137 if (loading)`；`:143` 起主渲染 |
| 6 | `/return-settlement`：结算/订单取数失败后 `settlement` 保持 `null`，渲染「归还申请已提交」+「暂无差额」+ `¥0.00` | `ReturnSettlement.jsx:21-38`（`:28`/`:32` 仅 20000 才赋值，`:37 catch {}`，`:38 setLoading(false)`）；`:79 if (loading)`；`:96`/`:115-117` |
| 7 | 服务端对伪 id 的确切返回：订单 404 + `40400 未找到订单` | `backend/handlers/order.go:455-461`；`backend/handlers/user_settlement.go:65-68` |
| 8 | 客户端取数语义：`api.get` 对非 2xx **抛出**（`ReturnSettlement` 走 `catch`），`apiFetch` **返回** Response | `frontend-mobile/src/services/api.js:508-535`、`:566-594` |
| 9 | 终止文案「订单不存在」已是项目用户面串，且已入 zh-CN 字典 | `frontend-mobile/src/i18n/locales/zh-CN.json:203`；`src/i18n/index.js:17`；先例 `ReceiveConfirm.jsx:79`、`OrderDetail.jsx:382`、`Renewal.jsx:95` |
| 10 | 失败形态**不需要新增请求**：伪 id 必须问服务端才知道无效，因此「取数已发生 → 失败 → 终止态」是本单判据；与 #3392 的「缺参 → 零业务请求」互不覆盖 | 事实 #4–#6 的 effect 已有 `if (!orderId)` 前置，伪 id 会走到真正的请求分支 |
| 11 | 三页的既有渲染用例只有 #3392 的「缺参/带参」用例（不带失败桩） | `frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx`；`grep -rln "missing-id\|40400" frontend-mobile/scripts/page-smoke/`（Rev 1 时 0 命中，Rev 2 起由本单新增用例覆盖） |
| 12 | 冒烟基建可注入失败桩：`setup.js` 装 fetch 桩，测试内可 `global.fetch.mockImplementation` 覆盖并按 URL 断言；`fixtures.order.instrument_id='inst-1'` | `frontend-mobile/scripts/page-smoke/setup.js:8`、`mock-platform.js`、`fixtures.js` |
| 13 | 三页均为**跨端共享 jsx**：weapp 薄壳 import 同一组件，页面已注册 | `pages-weapp/return-confirm/index.tsx:2`、`pages-weapp/staff-receive-confirm/index.tsx:2`、`pages-weapp/return-settlement/index.tsx:2`；`app.config.ts:24/29/37` |
| 14 | 本单涉及的读接口全部已注册，且本单不改请求 URL/方法/参数 | `bash scripts/api-endpoint-check.sh --check`：`GET /api/orders/:id`、`GET /api/public/instruments/:id`、`GET /api/user/settlements/:id/calculate`、`GET /api/orders/:id/outbound-photos`、`GET /api/instrument-photo-specs/:id`、`PUT /api/warehouse/orders/:id/return-inspect` 均 `OK`（`OK=6 UNKNOWN=0`） |
| 15 | `instrument` 单独取数失败**不属于**本症状面：提交接口 `instrument_sn` 为 `binding:"required"`，缺值只会得到显式 400 报错 | `backend/handlers/warehouse.go:516`、`:526-528` |
| 16 | 测试档位：`vitest` include `scripts/page-smoke/**/*.test.jsx`；ESLint `no-undef: error` 且 `**/*.test.jsx` 属 ignores | `frontend-mobile/vitest.config.js`、`frontend-mobile/eslint.config.mjs:70` |
| 17 | 构建必须 Node 22（Taro v4 不兼容 Node 24） | `AGENTS.md` §Node.js 版本要求；`scripts/verify-3392.sh:76-81` 的 `NODE22_BIN` 先例 |
| 18 | **共享桩缺结算成功分支**：`mock-platform.js` 无 `/user/settlements/` 判断，落到末尾 `return json({ list: [] })`；`processApiResponse` 对 `data.data.list` 为数组时**直接返回该数组**，于是 `api.get('/user/settlements/x/calculate')` 得到 `[]` → `settleResp?.code !== 20000` → `settlement` 恒为 `null` | `frontend-mobile/scripts/page-smoke/mock-platform.js:37`（兜底）；`frontend-mobile/src/services/api.js:439`（`processApiResponse`）、`:452`（`if (Array.isArray(data.data.list)) return data.data.list`）；评论 #2 的可复现命令 |
| 19 | 真实 handler 返回 `{code:20000, data:<breakdown 对象>}`，breakdown 键含 `actual_rent_days` / `actual_rent_amount`（分）/ `fee_items`（数组，元素 `{item,direction,amount}`）；`ReturnSettlement` 只读这三个键 + 订单 `deposit` | `backend/handlers/user_settlement.go:1046-1050`（响应）、`:1601`/`:1602`/`:1613`（breakdown 键）；`ReturnSettlement.jsx:60-84`、`:118-127` |
| 20 | 该端点的消费者只有三处，且共享桩改动的影响面可静态界定：① `ReturnSettlement`（`api.get`，本单目标）；② `Payment` 的 `type=appeal` 分支（`apiFetch`，`Payment.jsx:54`）；③ `h5-path-param-routes-3390.test.jsx:159` 在**自身桩内**覆盖该 URL（不落到共享默认桩）。`grep -rn "type=appeal" frontend-mobile/scripts/page-smoke/` → 0 命中，即无既有冒烟用例渲染该分支 | `frontend-mobile/src/pages/ReturnSettlement.jsx:25`、`frontend-mobile/src/pages/Payment.jsx:54`、`h5-path-param-routes-3390.test.jsx:159` |
| 21 | #3392 R4 目前在默认桩下**绿的原因是空对象伪收据**：`settlement===null` → `s = settlement \|\| {}`（`ReturnSettlement.jsx:47`）→ 渲染「暂无差额」。本单产品修复后同一入口会变终止态 → 该断言必红；Rev 1 的 R4 fixture 声明（兜底 `{list: []}`「正常返回」）因此不可满足 | `missing-param-terminal-3392.test.jsx:319-324`；`ReturnSettlement.jsx:47`；评论 #2 的红绿实测 |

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
| `/staff/shipping` | `ShippingInterface` | 失败后只渲染标题空壳：**无可交互控件、无伪造金额** | 不属本症状类，不在本单 |
| `/staff/receiving` | `ReceivingInterface` | 扫描优先：内容全 `{currentItem && …}` 门控 | 不属本症状类 |
| `/orders/:id`（`OrderDetail`）、`/renewal/:orderId` | `OrderDetail`、`Renewal` | 前者有 `订单不存在` 终止分支（`:382`）；后者走路径参数（归 #3390） | 无需变更 |

- 结论：本单 3 页是**唯一未覆盖的同症状面**；不静默扩张到 `ShippingInterface`（不同症状）与 #3391/#3394/#3395 的已归属页面（D11）。

## 可达性（这缺陷为什么真实存在）

| 入口 | 参数 | 现状 | 修后 |
|------|------|------|------|
| 过期分享链接 / 已删除订单 / 跨租户 id / 手输笔误打开 `/return?order_id=missing-id` | 有 `order_id`，服务端 404 `40400` | 请求 `/orders/missing-id` → `order` 仍 `null` → 渲染完整归还表单，提交才失败 | 终止态「订单不存在」，**不渲染表单** |
| 同上打开 `/staff/receive?order_id=missing-id` | 同上 | 请求失败 → 渲染接收面板，提交才 400 | 终止态「订单不存在」，**不渲染接收面板** |
| 同上打开 `/return-settlement?order_id=missing-id` | 同上 | 结算 `api.get` 抛错被 `catch {}` 吞 → 渲染「归还申请已提交」+「暂无差额」+ `¥0.00` | 终止态「订单不存在」，**不渲染收据明细** |
| 网络中断/5xx（同一 id） | 有效 id，取数失败 | 与上三行同形 | 同上终止态（D3：单一终止文案） |

- 上游前置条件：**无**。三条 canonical 路由由 React Router 直接匹配（事实 #2），仅需登录态；请求失败由服务端 404 或网络异常自然产生 → 无「新逻辑不可达」风险。

## 变更设计（实现前锁定）

### D1 方向：三页各补一条「取数失败终止态」，不新增页面、不改路由、不改请求、不改后端

- 判定量（唯一）：**取数结束（`loading === false`）后，页面核心对象仍为空**
  - `/return`、`/staff/receive`：核心对象 = `order`
  - `/return-settlement`：核心对象 = `settlement`
- 失败时：渲染既有终止文案「订单不存在」，**不渲染**提交表单/接收面板/收据明细。请求本身仍发出（伪 id 只能由服务端判定无效，事实 #10）。
- 有参主链路行为不变（R4 覆盖）。

### D2 `/return`（`ReturnConfirm.jsx`）实现

`if (loading)` 块之后、主 `return (` 之前新增：

```jsx
// #3414：order_id 存在但取数失败（伪 id / 已删除 / 跨租户 / 网络异常）——
// 订单上下文为空时不放行可交互的归还表单（提交必然失败）。
if (!order) {
  return <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen flex items-center justify-center">
    <Text className="text-zinc-400 font-medium">{t("订单不存在")}</Text>
  </View>
}
```

- 既有 `if (!orderId)` 早退（`:154-159`）保持在前，零请求语义不变；`instrument` 失败不触发终止态。
- **已实现**（commit `46b6e675a`），Rev 2 不改该 hunk。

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
- **已实现**（commit `46b6e675a`）。

### D4 终止文案统一为「订单不存在」（不区分 404 与网络失败）

- Issue 的 `proposed_acceptance` 明确「复用『订单不存在』」；本单不新增 i18n key、不改 `docs/spec/ui/ui.md`。
- `ReturnSettlement.jsx` 文件无 i18n import，沿用该文件 #3392 的裸中文串写法，与 `:74` 完全一致。

### D5 `/return-settlement`（`ReturnSettlement.jsx`）实现

`if (loading)` 块之后新增：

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
- **已实现**（commit `46b6e675a`）。

### D6 不新增状态变量、不改 effect 的请求结构

`!order` / `!settlement` 在 `loading === false` 之后判定，等价于「取数已结束且未拿到核心对象」，不需要额外的 `loadFailed` state。

### D7 weapp 仅做构建 + 产物探针，不做真机

三页均为共享 jsx，本单只改渲染分支，无平台 API 差异 → R8 覆盖编译与原生标签探针；真机视觉属 Out of Scope（记录为 RISK 而非 PASS）。

### D8 证据形态（8 行，全部由 `scripts/verify-3414.sh` 生成）

- R1/R2/R3 = 三页「伪 id 取数失败」jsdom `render(`，每行含**同文件内联复刻修前形态**的负例（可判红），并断言「请求确实发生过」。
- R4 = 带参主链路回归 + 结算桩保真度（三页在**成功桩**下仍渲染表单/面板/收据，且结算收据渲染的是响应派生值）。
- R5 = 三个改动源文件 ESLint；R6 = H5 生产构建（Vite）；R7 = 全量 `npm run smoke`；R8 = weapp 构建 + wxml 原生标签探针 + 三页 bundle。
- token 唯一源 = 本计划 `## Evidence Contract`；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3414`（#3046）。

### D9 H5 证据用 Vite `npm run build`，不跑 Taro `build:h5`

### D10 语义权威 = `target_semantics`

目标口径：**取数失败必须终止态，且不得渲染可交互空表单 / 空面板 / 伪收据**；不引用历史基线。

### D11 不把同族其它页面并入本单

### D12 `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`

### D13 不改验收工具/规则

`plan-lint` / `pre-ready-check` / `scripts/tests/**` / `scripts/verify-lib.sh` / `scripts/contract-tokens.sh` / `scripts/api-endpoint-check.sh` 零 diff；本单只改产品代码 + 测试桩/用例 + runner。

### D14 不改 `App-H5.jsx`（路径参数兼容层归 #3390）

### D15 **共享桩是唯一 owner**：`/user/settlements/*/calculate` 成功分支落在 `mock-platform.js`（采纳 Option B，不采纳 per-file 内联桩 Option A）

- 根因是**共享桩保真度缺口**（事实 #18），不是某一用例的局部问题：`Payment` 的 `type=appeal` 分支读同一端点（事实 #20），任何未来渲染该分支的用例都会静默拿到 `[]`；per-file 内联桩（Option A）会把这个坑留给下一次（AGENTS.md §根因下沉预判）。
- 影响面已静态封闭（事实 #20）：`ReturnSettlement`（本单目标）、`Payment type=appeal`（当前无冒烟用例渲染）、`h5-path-param-routes-3390.test.jsx`（自身桩已覆盖，不落默认桩）。R7 全量 `npm run smoke` 是运行期兜底。
- 桩返回体必须与真实 handler 同形（事实 #19）：`{ order_id:'order-1', actual_rent_days:3, actual_rent_amount:30000, fee_items: [] }`，放在兜底 `return json({ list: [] })` 之前。
- **`fee_items` 保持空数组是刻意选择**：#3392 R4 断言「暂无差额」（`:321`），非空 `fee_items` 会把它翻红；空数组 + 非零 `actual_rent_days`/`actual_rent_amount` 既保持 #3392 绿态，又让 R4 能断言「响应派生值」（伪造 `{}` 永远渲染 `¥0.00` 且无「实际租期」行）→ 无需改动 #3392 的任何断言。

### D16 R4 的判据升级为「响应派生值 + 桩形态」，不只看「无终止文案」

- `R4_SETTLEMENT_RECEIPT_RICH=1`：收据必须出现 `实际租期` 行与 `¥300.00`（`actual_rent_amount=30000` 分）；这两个值只可能来自桩响应，不可能来自 `s = settlement || {}` 的兜底。
- `R4_SETTLEMENT_STUB_SHAPE=1`：测试内直接 `api.get('/user/settlements/order-1/calculate')`，断言返回**非数组对象**且 `code === 20000`、`Array.isArray(data.fee_items)`；把共享桩的形态钉住，防止有人改回 `{list: []}`（会被 `processApiResponse` 折叠成 `[]`，事实 #18）。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 三个 H5 页面在「`order_id` 存在但取数失败」（过期分享、已删除订单、跨租户 id、手输笔误、网络异常）时：`/return`、`/staff/receive` 渲染可交互但无订单上下文的表单/接收面板；`/return-settlement` 渲染「归还申请已提交 + 暂无差额 + ¥0.00」的伪收据 |
| trigger | 浏览器命中 `App-H5.jsx:288/305/330` 且带无效 `order_id`；服务端 `GET /api/orders/:id` 与 `GET /api/user/settlements/:id/calculate` 返回 404 `40400`（事实 #7） |
| root cause | 三页把「参数缺失」修好了（#3392 的 `if (!orderId)` 早退），但**没有「参数无效 / 取数失败」的渲染判定**：`if (loading)` 之后直接进入主渲染，核心对象为 `null` 时仍渲染表单/面板/收据 |
| test blind spot | #3392 的用例只覆盖「缺参（零请求）」与「带参（成功）」两端，失败分支零断言；且**带参那一端是假绿**——共享桩没有结算成功分支（事实 #18/#21），`settlement` 恒 `null`，`s = {}` 把「取数失败」渲染成"看似成功"的空收据，于是带参断言（`暂无差额`）在缺陷形态下也成立。本单必须同时修「产品分支」与「测试桩保真度」，否则 R4 不可满足、#3392 R4 必红 |
| same-class paths | 见「同族扫描」：同症状面仅本单 3 页 |
| fix layer | 三个共享页面组件的**渲染分支**（各 1 个 hunk）+ 共享测试桩补一条成功分支（D15）；请求结构、路由、后端、DB 全部零改动 |
| red-green | 红：同文件内联复刻修前形态（`NaiveReturnConfirm`/`NaiveStaffReceiveConfirm`/`NaiveReturnSettlement`）→ `R1_NAIVE_PANEL_RED=1`/`R2_…=1`/`R3_NAIVE_RECEIPT_RED=1`；修后同入口出现「订单不存在」且无表单/面板/收据；Rev 2 追加负例：注释掉共享桩成功分支 → `R4_SETTLEMENT_WITH_PARAM`/`R4_SETTLEMENT_RECEIPT_RICH`/`R4_SETTLEMENT_STUB_SHAPE` 全 0 且 `R7_SMOKE_EXIT` 非 0 |
| rejection basis | 只删控件但保留伪收据、或把早退写到 `if (loading)` 之前（把带参入口也终止）→ R1–R4 变红；用 per-file 内联桩替代共享桩修复（Option A）→ D15 违规；桩返回 `{list: []}`（保真度回退）→ `R4_SETTLEMENT_STUB_SHAPE` 变 0 |
| prevention | 新增 1 个用例文件（3 个失败入口 + 3 个修前形态负例 + 带参回归 + 桩形态断言），并修复共享桩保真度缺口，使「失败分支」「缺参分支」「带参分支」三者各自可判红 |
| blast radius | 产品侧：仅「取数失败」语义在 3 个页面各 1 处改变；测试侧：共享桩新增 1 条成功分支，影响面静态封闭于 3 个消费者（事实 #20），R7 全量冒烟为运行期兜底 |
| semantics authority | `target_semantics`（目标口径 = 取数失败必须终止态、不得渲染可交互空界面 / 伪收据）；不引用历史基线口径 |
| observability | 前端无既有埋点通道，本单不新增日志/埋点；判定靠渲染断言与请求 URL 断言，不靠运行时观测 → 记录为已知边界 |
| rollback | 三个单文件各 1 个 `if` 早退 hunk + 1 条测试桩分支，无 schema/接口依赖 → revert 即回原行为 |
| follow-ups | 无新增；同族剩余面已在 #3390/#3391/#3394/#3395 有 owner |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `/return` 伪 id 取数失败 → 终止态：请求已发生但订单为 404 `40400`；`render(` 后出现「订单不存在」，无「物流信息」/「提交归还」，无 spinner；修前形态负例仍渲染表单（可判红） | `frontend-mobile/src/pages/ReturnConfirm.jsx`、`frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx` | `bash scripts/verify-3414.sh r1`（内部 `vitest run -t '^R1 '` + `render(`，入口 `/return?order_id=missing-id`） | 修后工作树；fetch 桩对 `/orders/missing-id` 返回 404 `40400`；STAFF token | H5（jsdom） | `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ORDER_REQUEST_FIRED=1`、`R1_NO_SUBMIT_CONTROL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0` | `docs/evidence/3414/R1-return-fetch-failure.txt` |
| R2 `/staff/receive` 伪 id 取数失败 → 终止态：出现「订单不存在」，无「接收确认」/「定损评估」/「确认接收」，无 spinner；订单请求已发生且无乐器请求；修前形态负例仍渲染面板（可判红） | `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`、`frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx` | `bash scripts/verify-3414.sh r2`（内部 `vitest run -t '^R2 '` + `render(`，入口 `/staff/receive?order_id=missing-id`） | 修后工作树；fetch 桩 404 `40400`；STAFF token | H5（jsdom） | `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ORDER_REQUEST_FIRED=1`、`R2_NO_RECEIVE_CONTROL=1`、`R2_NAIVE_PANEL_RED=1`、`R2_VITEST_EXIT=0` | `docs/evidence/3414/R2-staff-receive-fetch-failure.txt` |
| R3 `/return-settlement` 伪 id 取数失败 → 终止态：出现「订单不存在」，无「归还申请已提交」/「暂无差额」/「实际租金」，无 spinner；结算与订单请求均已发生；修前形态负例仍渲染伪收据（可判红） | `frontend-mobile/src/pages/ReturnSettlement.jsx`、`frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx` | `bash scripts/verify-3414.sh r3`（内部 `vitest run -t '^R3 '` + `render(`，入口 `/return-settlement?order_id=missing-id`） | 修后工作树；fetch 桩 404 `40400`；STAFF token | H5（jsdom） | `R3_TERMINAL_TEXT=1`、`R3_NO_SPINNER=1`、`R3_SETTLEMENT_REQUEST_FIRED=1`、`R3_NO_RECEIPT=1`、`R3_NAIVE_RECEIPT_RED=1`、`R3_VITEST_EXIT=0` | `docs/evidence/3414/R3-return-settlement-fetch-failure.txt` |
| R4 带参主链路零回归 + 结算桩保真度：`/return?order_id=order-1&instrument=inst-1` 渲染「归还乐器」+「物流信息」；`/staff/receive?...` 渲染「接收确认」+「定损评估」；`/return-settlement?order_id=order-1` 渲染**响应派生**收据（「归还申请已提交」+「实际租期」+ `¥300.00`），无终止文案；共享桩返回非数组对象形态 | `frontend-mobile/src/pages/ReturnConfirm.jsx`、`frontend-mobile/src/pages/StaffReceiveConfirm.jsx`、`frontend-mobile/src/pages/ReturnSettlement.jsx`、`frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx`、`frontend-mobile/scripts/page-smoke/mock-platform.js` | `bash scripts/verify-3414.sh r4`（内部 `vitest run -t '^R4 '` + 三条带参 `render(` + 直接 `api.get` 形态断言） | 修后工作树；共享桩 `/user/settlements/order-1/calculate` → `{code:20000,data:{order_id:'order-1',actual_rent_days:3,actual_rent_amount:30000,fee_items:[]}}`；`/orders/*` → `fixtures.order`；`/public/instruments/*` → `fixtures.instrument` | H5（jsdom） | `R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_SETTLEMENT_RECEIPT_RICH=1`、`R4_SETTLEMENT_STUB_SHAPE=1`、`R4_VITEST_EXIT=0` | `docs/evidence/3414/R4-with-param-regression.txt` |
| R5 三个改动源文件 ESLint `no-undef` 为 0 | `scripts/verify-3414.sh` | `bash scripts/verify-3414.sh r5`（`npx eslint` 逐文件，Node 22） | 修后工作树 | H5 + weapp 共用源 | `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=3` | `docs/evidence/3414/R5-eslint.txt` |
| R6 H5 生产构建（Vite `npm run build`）通过 | `scripts/verify-3414.sh` | `bash scripts/verify-3414.sh r6`（`npm run build`，Node 22） | 修后工作树 | H5（Vite 生产构建） | `R6_H5_BUILD_EXIT=0` | `docs/evidence/3414/R6-h5-build.txt` |
| R7 冒烟全量回归通过（含本单新增用例与 #3392 既有缺参/带参用例——后者在 Rev 2 桩下仍须绿） | `frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx`、`frontend-mobile/scripts/page-smoke/mock-platform.js`、`scripts/verify-3414.sh` | `bash scripts/verify-3414.sh r7`（`npm run smoke`，Node 22） | 修后工作树 | H5（jsdom 全量） | `R7_SMOKE_EXIT=0`、`R7_SMOKE_PASSED_FILES_POSITIVE=1`、`R7_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3414/R7-smoke.txt` |
| R8 weapp 构建通过、产物无原生 HTML 交互标签、三页 bundle 存在 | `scripts/verify-3414.sh` | `bash scripts/verify-3414.sh r8`（`npm run build:weapp` + wxml 探针，Node 22） | 修后工作树；`dist-weapp/` 由本次构建生成 | weapp | `R8_WEAPP_BUILD_EXIT=0`、`R8_WEAPP_NATIVE_TAGS=0`、`R8_WEAPP_PAGE_BUNDLE=3` | `docs/evidence/3414/R8-weapp-probe.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | fetch 桩覆写：`/orders/missing-id` → HTTP 404 + `{code:40400,message:'未找到订单'}`；`localStorage.token=makeToken()`（STAFF）；入口 `/return?order_id=missing-id`；负例 `NaiveReturnConfirm`（内联复刻 `:161` 后无 `!order` 早退） | `render(<MemoryRouter initialEntries={['/return?order_id=missing-id']}><Routes><Route path="/return" element={<ReturnConfirm />} /></Routes></MemoryRouter>)` | `docs/evidence/3414/R1-return-fetch-failure.txt` | 见 Assertions R1 | 去掉 `!order` 早退（恢复修前形态）→ `R1_TERMINAL_TEXT`/`R1_NO_SUBMIT_CONTROL` 变 0；负例不再渲染表单 → `R1_NAIVE_PANEL_RED` 变 0；把早退写在 `if (loading)` 之前 → `R1_NO_SPINNER` 变 0 |
| R2 | 同 R1 的 404 桩；入口 `/staff/receive?order_id=missing-id`；负例 `NaiveStaffReceiveConfirm` | `render(<MemoryRouter initialEntries={['/staff/receive?order_id=missing-id']}><Routes><Route path="/staff/receive" element={<StaffReceiveConfirm />} /></Routes></MemoryRouter>)` | `docs/evidence/3414/R2-staff-receive-fetch-failure.txt` | 见 Assertions R2 | 恢复修前形态 → `R2_TERMINAL_TEXT`/`R2_NO_RECEIVE_CONTROL` 变 0；负例请求未发生 → `R2_NAIVE_PANEL_RED` 变 0 |
| R3 | 同 R1 的 404 桩（`/user/settlements/missing-id/calculate` 与 `/orders/missing-id` 都 404）；入口 `/return-settlement?order_id=missing-id`；负例 `NaiveReturnSettlement` | `render(<MemoryRouter initialEntries={['/return-settlement?order_id=missing-id']}><Routes><Route path="/return-settlement" element={<ReturnSettlement />} /></Routes></MemoryRouter>)` | `docs/evidence/3414/R3-return-settlement-fetch-failure.txt` | 见 Assertions R3 | 恢复修前形态 → `R3_TERMINAL_TEXT`/`R3_NO_RECEIPT` 变 0；负例不渲染伪收据 → `R3_NAIVE_RECEIPT_RED` 变 0 |
| R4 | 共享桩（D15）：`/orders/*` → `fixtures.order`（`instrument_id='inst-1'`）、`/public/instruments/*` → `fixtures.instrument`、`/user/settlements/order-1/calculate` → `{order_id:'order-1',actual_rent_days:3,actual_rent_amount:30000,fee_items:[]}`；三条带参入口 | 三条 `render(<MemoryRouter initialEntries={[...]}>…)` + `api.get('/user/settlements/order-1/calculate')` 直接形态断言 | `docs/evidence/3414/R4-with-param-regression.txt` | 见 Assertions R4 | 注释掉共享桩成功分支（回退到兜底 `{list: []}`）→ `R4_SETTLEMENT_WITH_PARAM`/`R4_SETTLEMENT_RECEIPT_RICH`/`R4_SETTLEMENT_STUB_SHAPE` 全变 0 且 `R7_SMOKE_EXIT` 非 0；把桩体改成 `{list:[...]}`（被 `processApiResponse` 折叠成数组）→ `R4_SETTLEMENT_STUB_SHAPE` 变 0；早退放到 `if (loading)` 之前 → 三条带参入口全终止（`R4_*_WITH_PARAM` 变 0）；`!settlement` 误写为 `!orderDeposit` → `R4_SETTLEMENT_WITH_PARAM` 变 0 |
| R5 | 修后 fix commit 工作树 + Node 22；`ReturnConfirm.jsx`、`StaffReceiveConfirm.jsx`、`ReturnSettlement.jsx` | `npx eslint` 逐文件（`frontend-mobile/`） | `docs/evidence/3414/R5-eslint.txt` | 见 Assertions R5 | 漏 import（如新增 `Text` 未引入）→ `R5_ESLINT_NO_UNDEF` 非 0；只 lint 1 文件 → `R5_ESLINT_FILES` 变 1 |
| R6 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3414/R6-h5-build.txt` | 见 Assertions R6 | 构建失败 → `R6_H5_BUILD_EXIT` 非 0；Node 24 构建 → 失败（须 Node 22） |
| R7 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量（含本单新增与 #3392 既有用例） | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3414/R7-smoke.txt` | 见 Assertions R7 | 既有用例回归（如 #3392 R4 因共享桩缺成功分支而红）→ `R7_SMOKE_EXIT` 非 0；新用例未被 include 收录 → `R7_SMOKE_PASSED_FILES_POSITIVE` 变 0；汇总出现 failed → `R7_SMOKE_FAILED_TOKENS` 非 0 |
| R8 | 修后 fix commit 工作树 + Node 22；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + wxml 原生标签探针 + 三页 bundle 存在 | `docs/evidence/3414/R8-weapp-probe.txt` | 见 Assertions R8 | weapp 可达路径引入原生 `div/img/button` → `R8_WEAPP_NATIVE_TAGS` 非 0；任一页未进构建 → `R8_WEAPP_PAGE_BUNDLE` 非 3 |

### Assertions

- **R1**：`R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ORDER_REQUEST_FIRED=1`、`R1_NO_SUBMIT_CONTROL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0`。
  - 断言对象是**渲染出的 DOM 文本 + 真实请求 URL**：`waitFor` 稳定后 `screen.getByText('订单不存在')` 命中、`screen.queryByText('加载中...')` 为 `null`；`global.fetch.mock.calls` 中**存在** `url.endsWith('/orders/missing-id')`；`screen.queryByText('物流信息')`、`screen.queryByText('提交归还')`、`screen.queryByText('请先拍照存档')` 均为 `null`。
  - 可假性：同文件内联 `NaiveReturnConfirm` 在 404 桩下必须渲染「物流信息」+「提交归还」且没有「订单不存在」→ `R1_NAIVE_PANEL_RED=1`。
- **R2**：`R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ORDER_REQUEST_FIRED=1`、`R2_NO_RECEIVE_CONTROL=1`、`R2_NAIVE_PANEL_RED=1`、`R2_VITEST_EXIT=0`。
  - 出现「订单不存在」、无「加载中...」；存在 `url.endsWith('/orders/missing-id')`；`queryByText('接收确认')`、`queryByText('定损评估')`、`queryByText('确认接收')`、`queryByText('拍照留档')` 均为 `null`；**无**任何 `/public/instruments/` 请求。
- **R3**：`R3_TERMINAL_TEXT=1`、`R3_NO_SPINNER=1`、`R3_SETTLEMENT_REQUEST_FIRED=1`、`R3_NO_RECEIPT=1`、`R3_NAIVE_RECEIPT_RED=1`、`R3_VITEST_EXIT=0`。
  - 出现「订单不存在」、无「加载中...」；存在 `url.includes('/user/settlements/missing-id/calculate')`；`queryByText('归还申请已提交')`、`queryByText('暂无差额')`、`queryByText('实际租金')`、`queryByText('费用更新（预估）')` 均为 `null`。
- **R4**：`R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_SETTLEMENT_RECEIPT_RICH=1`、`R4_SETTLEMENT_STUB_SHAPE=1`、`R4_VITEST_EXIT=0`。
  - `/return?order_id=order-1&instrument=inst-1`：出现「归还乐器」与「物流信息」，请求命中 `/orders/order-1` 与 `/public/instruments/inst-1`，且**无**「订单不存在」。
  - `/staff/receive?order_id=order-1&instrument=inst-1`：出现「接收确认」与「定损评估」，且无「订单不存在」。
  - `/return-settlement?order_id=order-1`：出现「归还申请已提交」与「暂无差额」，请求命中 `/user/settlements/order-1/calculate` 与 `/orders/order-1`；**`R4_SETTLEMENT_RECEIPT_RICH`** = `screen.queryByText('实际租期')` 命中 **且** `screen.queryByText('¥300.00')` 命中（二者只可能来自桩响应的 `actual_rent_days=3` / `actual_rent_amount=30000`；伪造 `s={}` 渲染的 `实际租金` 是 `¥0.00` 且无「实际租期」行）。
  - **`R4_SETTLEMENT_STUB_SHAPE`**：`const settleResp = await api.get('/user/settlements/order-1/calculate')` → 断言 `settleResp && typeof settleResp === 'object' && !Array.isArray(settleResp) && settleResp.code === 20000 && Array.isArray(settleResp.data?.fee_items)`（钉住共享桩形态，防 `{list:[]}` 折叠回退）。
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
| R4 | `bash scripts/verify-3414.sh r4` | `docs/evidence/3414/R4-with-param-regression.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R4 '` + 三条带参 `render(` DOM 断言 + 直接 `api.get` 形态断言 `R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_SETTLEMENT_RECEIPT_RICH=1`、`R4_SETTLEMENT_STUB_SHAPE=1`、`R4_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_SETTLEMENT_RECEIPT_RICH=1`、`R4_SETTLEMENT_STUB_SHAPE=1`、`R4_VITEST_EXIT=0` | 注释掉共享桩成功分支 → `R4_SETTLEMENT_WITH_PARAM`/`R4_SETTLEMENT_RECEIPT_RICH`/`R4_SETTLEMENT_STUB_SHAPE` 全变 `0` 且 `R7_SMOKE_EXIT` 非 `0`；桩体改成 list 形态（被折叠成数组）→ `R4_SETTLEMENT_STUB_SHAPE` 变 `0`；早退放到 `if (loading)` 之前 → 三条带参入口被终止（`R4_*_WITH_PARAM` 变 `0`） | dev |
| R5 | `bash scripts/verify-3414.sh r5` | `docs/evidence/3414/R5-eslint.txt` | exit 0；首行 provenance；三文件 ESLint 退出码与 `no-undef` 命中 `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=3`；末行 `RESULT: PASS` | `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=3` | 漏 import → `R5_ESLINT_NO_UNDEF` 非 `0`；只 lint 一文件 → `R5_ESLINT_FILES` 变 `1` | dev |
| R6 | `bash scripts/verify-3414.sh r6` | `docs/evidence/3414/R6-h5-build.txt` | exit 0；首行 provenance；`npm run build` 退出码进 token `R6_H5_BUILD_EXIT=0`；末行 `RESULT: PASS` | `R6_H5_BUILD_EXIT=0` | 构建失败 → `R6_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） | dev |
| R7 | `bash scripts/verify-3414.sh r7` | `docs/evidence/3414/R7-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码与汇总 `R7_SMOKE_EXIT=0`、`R7_SMOKE_PASSED_FILES_POSITIVE=1`、`R7_SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `R7_SMOKE_EXIT=0`、`R7_SMOKE_PASSED_FILES_POSITIVE=1`、`R7_SMOKE_FAILED_TOKENS=0` | 既有用例回归（#3392 R4 因共享桩缺成功分支而红）→ `R7_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `R7_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `R7_SMOKE_FAILED_TOKENS` 非 `0` | dev |
| R8 | `bash scripts/verify-3414.sh r8` | `docs/evidence/3414/R8-weapp-probe.txt` | exit 0；首行 provenance；`npm run build:weapp` 退出码 + 原生标签探针命中数 + 三页 bundle 存在 `R8_WEAPP_BUILD_EXIT=0`、`R8_WEAPP_NATIVE_TAGS=0`、`R8_WEAPP_PAGE_BUNDLE=3`；末行 `RESULT: PASS` | `R8_WEAPP_BUILD_EXIT=0`、`R8_WEAPP_NATIVE_TAGS=0`、`R8_WEAPP_PAGE_BUNDLE=3` | 引入原生 `div/img/button` → `R8_WEAPP_NATIVE_TAGS` 非 `0`；任一页未进构建 → `R8_WEAPP_PAGE_BUNDLE` 非 `3` | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | `@testing-library/react` `render(` + `MemoryRouter` 真实渲染，断言 DOM 文本、请求 URL 与修前形态负例 |
| R2 | render | 同上（接收面板 + 负例对照） |
| R3 | render | 同上（伪收据 + 负例对照） |
| R4 | render | 同上（三条带参主链路回归 + 结算响应派生值 + 桩形态断言） |
| R5 | build | 改动源文件 ESLint |
| R6 | build | Vite H5 生产构建 |
| R7 | render | jsdom 冒烟全量（用例均以 `render(` 渲染页面） |
| R8 | build | weapp 构建 + wxml 探针 + 三页 bundle 存在 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| H5 生产入口 | `frontend-mobile/src/main.jsx:3`、`frontend-mobile/package.json` | `main.jsx` import `App-H5.jsx`；`build` = `vite build` |
| 路由表 | `frontend-mobile/src/App-H5.jsx:287-288`、`:304-305`、`:329-330` | 三条 canonical 路由 + 三条路径参数路由均注册；本单不修改该文件（D14） |
| `/return` 组件 | `frontend-mobile/src/pages/ReturnConfirm.jsx:44-69/154-165/167` | `!orderId` 早退存在（#3392）；`if (loading)` 之后无 `!order` 判定（修前） |
| `/staff/receive` 组件 | `frontend-mobile/src/pages/StaffReceiveConfirm.jsx:37-57/130-141/143` | 同上 |
| `/return-settlement` 组件 | `frontend-mobile/src/pages/ReturnSettlement.jsx:21-45/70-85/87` | `!orderId` 早退存在；`if (loading)` 之后无 `!settlement` 判定（修前） |
| 服务端失败语义 | `backend/handlers/order.go:455-461`、`backend/handlers/user_settlement.go:65-68` | 伪 id → HTTP 404 + `code:40400` + `未找到订单` |
| 服务端成功形态 | `backend/handlers/user_settlement.go:1046-1050`、`:1601`/`:1602`/`:1613` | `{code:20000,data:{... actual_rent_days, actual_rent_amount, fee_items ...}}`；R4 的桩体必须与此同形 |
| 客户端取数语义 | `frontend-mobile/src/services/api.js:439-462`、`:508-535`、`:566-594` | `processApiResponse` 对 `data.data.list` 数组直接返回数组（list 折叠陷阱）；`api.get` 非 2xx 抛出；`apiFetch` 返回 Response |
| 测试桩 | `frontend-mobile/scripts/page-smoke/mock-platform.js:16-44` | **无** `/user/settlements/` 分支 → 落到 `:37` 兜底 `{list:[]}`（事实 #18）；Rev 2 在此补成功分支 |
| 测试面 | `frontend-mobile/scripts/page-smoke/` | 三页仅有 #3392 的用例；其 R4（`:319-324`）依赖「`settlement` 为 null 时渲染空收据」这一缺陷形态 |
| 测试档位 | `frontend-mobile/vitest.config.js`、`scripts/page-smoke/setup.js` | include `scripts/page-smoke/**/*.test.jsx`；`installFetchMock` 自动安装；可覆盖 `mockImplementation` |
| 接口注册 | `bash scripts/api-endpoint-check.sh --check` | 6 条端点 `OK=6 UNKNOWN=0`（事实 #14） |
| weapp 侧 | `pages-weapp/return-confirm/index.tsx:2`、`pages-weapp/staff-receive-confirm/index.tsx:2`、`pages-weapp/return-settlement/index.tsx:2`、`app.config.ts:24/29/37` | 同一共享 jsx；本单分支无平台 API |

**差异核对与损坏输入拒绝**

- Issue 正文行号（`ReturnSettlement.jsx:44-53`、`ReturnConfirm.jsx:164`、`StaffReceiveConfirm.jsx:134`）相对 `origin/develop` 有 +2～+6 行漂移；本计划一律使用本轮实测行号（事实 #4–#6），实现以 `if (loading)` 块位置为锚点。
- Issue 正文 `ReturnSettlement.jsx:44-53` 描述「`code !== 20000` 或抛错时 `settlement` 保持 null」与实测一致（事实 #6）；`catch {}` 为空是既有实现，本单不改。
- 夹具必须让**终止文案**、**表单/面板/收据文本**、**响应派生值**、**请求 URL** 四者可辨：`getByText('订单不存在')`、`queryByText('物流信息')`、`queryByText('接收确认')`、`queryByText('暂无差额')`、`queryByText('实际租期')`、`getByText('¥300.00')`、`fetch.mock.calls` 的 `endsWith('/orders/missing-id')`；不接受「源码里出现某字符串」这类代理证据。
- `?order_id=missing-id` 必须**真的被请求**（否则 R1–R3 会退化成 #3392 的零请求场景，判据失真）→ 失败桩只拦响应、不阻止请求，并显式断言请求已发生。
- 共享桩的成功体必须让「响应派生值」与「伪造兜底值」不可混淆（D16）：`actual_rent_days=3`（伪造无该行）、`actual_rent_amount=30000`（伪造渲染 `¥0.00`）；`fee_items` 必须为空数组以免翻转 #3392 的 `暂无差额` 断言（D15）。
- 若实现时发现三页的 `if (loading)` 邻域被并发改动，以 D2/D3/D5 的**插入位置**为准 rebase，不改判定量。

**工具预检（light 边界）**

- 本轮只读：`gh issue view`、`git fetch/log/show`、`grep`、`sed`、`ls`、`bash scripts/select-checks.sh`、`bash scripts/api-endpoint-check.sh --check`、`bash ~/.config/opencode/scripts/issue-context.sh`、`bash scripts/plan-lint.sh`（本地草稿自检）、`bash scripts/contract-tokens.sh --plan ... --checklist`。
- `/work` 的重命令（`vitest` / `npm run build` / `npm run smoke` / `npm run build:weapp` / `eslint`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并使用 Node 22。
- 盲区：jsdom 不做布局计算，R1–R4 只证明分支/请求/文本语义，不证明视觉位置；weapp 真机与视觉不在本单（D7）；共享桩改动的影响面是**静态推断**（事实 #20），运行期由 R7 全量冒烟兜底。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 三页各补一条「取数失败终止态」，判定量 = 取数结束后核心对象是否为空（`order` / `settlement`） | Architect | 伪 id 只能由服务端判定，「请求已发生 → 失败 → 终止」是唯一可行判据 | 审计若要改判定量 → 回 Architect |
| **D2** 早退插在 `if (loading)` **之后**、主 `return` 之前 | Architect | `order`/`settlement` 初值为 `null`，放前面会把首帧与主链路一起终止 | 若要求提前 → 必须先引入「独立失败 state」，否则 `R4_*_WITH_PARAM` 判红 |
| **D3** 终止文案统一「订单不存在」（404 与网络失败共用） | Architect | Issue `proposed_acceptance` 明确「复用『订单不存在』」 | 若要区分「加载失败」→ 属范围变更，回 Architect |
| **D4** `instrument` 单独失败不触发终止态 | Architect | 订单上下文仍在；`instrument_sn` 为 `binding:"required"` | 若要求一并终止 → 回 Architect |
| **D5** `/return-settlement` 以 `!settlement` 为判定量（不用 `!orderDeposit`） | Architect | 押金是可选行（`orderDeposit != null` 才渲染），结算结果是收据主体 | 若改为 `!orderDeposit` → `R4_SETTLEMENT_WITH_PARAM` 判红 |
| **D6** 不新增 `loadFailed` state、不改 effect 请求结构 | Architect | `loading===false && !core` 与「失败」等价；改动面最小 | 若要求显式 state → 回 Architect 重写 R1–R4 断言 |
| **D7** weapp 仅构建 + 产物探针，不做真机 | Architect | 本单分支无平台 API；三页均为共享 jsx | 记录为 RISK 而非 PASS |
| **D8** 证据 8 行全部由 `scripts/verify-3414.sh` 生成（`verify-lib` 对账） | Architect | #3046：token 唯一源 = 本计划合同 | 缺行/改名 → plan-lint / P12 判红 |
| **D9** H5 证据用 Vite `npm run build`，不跑 Taro `build:h5` | Architect | `App-H5.jsx` 只在 Vite 产物中；Taro 侧由 R8 覆盖 | 若要求 `build:h5` → 回 Architect 追加行 |
| **D10** 同族其它页面不并入本单 | Architect | 症状形态不同或已有 owner（#3390/#3391/#3394/#3395） | 若要求扩张 → 回 Architect 重新拆分 |
| **D11** `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile` | Architect | 两标签只标注领域/范围，不派生检查模块 | 已登记 |
| **D12** 语义权威 = `target_semantics` | Architect | 不涉及历史基线对比 | 若要求按历史基线评 → 回 Architect |
| **D13** 不改验收工具/规则（`plan-lint` / `pre-ready-check` / `scripts/tests/**` / `verify-lib` / `contract-tokens`） | Architect | 本单只改产品代码 + 测试桩/用例 + runner | 任何工具改动 → REJECT（验收规则独立性） |
| **D14** 不改 `App-H5.jsx`（路径参数兼容层归 #3390） | Architect | canonical 路由已接线；#3390 是该文件 owner | 若要求顺手改 → 回 Architect（与 #3390 冲突） |
| **D15** 结算成功桩落在**共享桩** `mock-platform.js`（Option B），返回真实 handler 同形对象，`fee_items: []`；不改 `missing-param-terminal-3392.test.jsx` | Architect | 根因是共享桩保真度缺口（事实 #18），`Payment type=appeal` 读同一端点（事实 #20）；`fee_items: []` 是保持 #3392 R4 绿态的必要条件 | 若改用 per-file 内联桩（Option A）→ 违反根因下沉，REJECT；若用非空 `fee_items` → 必翻 #3392 R4 断言（须先回 Architect 登记翻转清单） |
| **D16** R4 判据 = 「响应派生值 + 桩形态」，不只看「无终止文案」 | Architect | 仅断言「无终止文案」时，伪造 `{}` 的空收据也能通过（缺陷形态）；`实际租期` + `¥300.00` 只能来自响应 | 若删掉这两个 token → R4 失去可假性防线，REJECT |

## Out of Scope

- **缺参类**（无 `order_id` / `null` / `undefined` 字面量）：已由 **#3392** 覆盖（`status:waitForConfirm`），本单不重复其判据与用例；**不改其断言文本**（D15：只补共享桩，R4 由假绿变为真绿）。
- **路径参数形态**（`/return/:orderId`、`/staff/receiving/:orderId`、`/return-settlement/:orderId` 的兼容层）：归 **#3390**（`status:ready`）。
- **永久 spinner 类**：`/payment`、`/repair-quote` → **#3394**；`/receive`、`/content` → **#3391**。
- **空 id 请求类**：`/instrument` → **#3395**。
- **同族其它页面**：`/staff/shipping`、`/staff/receiving` 不属本症状类，不修改（D10）。
- **不改后端**：`backend/**` 零 diff；不改 4 条接口契约，不改 DB/迁移。
- **不新增/不删除路由、不改 `App-H5.jsx`**（D14）。
- **不新增 i18n 字符串、不改 `docs/spec/ui/ui.md`、不改 `docs/cases/*`**（D3）。
- **不改产品控件**：无新增/删除按钮、输入框、上传入口。
- **不改 `Payment` 的 `type=appeal` 分支**：共享桩改动让该分支在冒烟中也会拿到真实形态，但本单不修改其产品逻辑、不新增该分支的用例（事实 #20）。
- **weapp 真机视觉/手势**：R8 只证明构建 + 产物探针 + 三页 bundle 存在（D7）。
- **不改验收工具/规则**：`~/.config/opencode/scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/tests/**`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh` 零 diff（D13）。
- **不新增依赖/页面注册**：`package.json`、`app.config.ts`、`App-H5.jsx` 零改动。

## Files（变更文件清单）

- `frontend-mobile/src/pages/ReturnConfirm.jsx`
- `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`
- `frontend-mobile/src/pages/ReturnSettlement.jsx`
- `frontend-mobile/scripts/page-smoke/fetch-failure-terminal-3414.test.jsx`
- `frontend-mobile/scripts/page-smoke/mock-platform.js`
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
- Basis: 3 个产品源文件（各 1 个渲染早退 hunk）+ 1 个共享测试桩（1 条成功分支）+ 1 个新增 jsdom 用例文件（4 个 `it`，含 3 个修前形态负例组件）+ 1 个证据 runner；8 条证据行（4 渲染、1 ESLint、1 H5 构建、1 全量冒烟、1 weapp 构建+探针）；无 migration / 无 API 变更 / 无 DB / 无跨仓依赖 / 无新增依赖 / 无新增页面或路由
- Confidence: high

## Dependencies

无

## Rollback

三个单文件各 1 个渲染早退 hunk + 共享桩 1 条分支 + 1 个新增用例文件 + 1 个 runner；无 schema/接口/依赖变更 → `git revert` 即回原行为（失败时恢复为「空表单/伪收据」，不影响请求与提交链路；共享桩回退后 #3392 R4 回到「假绿」状态）。

### 既有断言与 fixture 影响清单（语义变更）

> 依据 `AGENTS.md` §「语义变更：必须翻转旧断言」（规则 1/2/3）。本单**没有断言文本被翻转**；但有一条既有用例的「绿的原因」被改变，必须显式登记。

| 文件:行 | 断言（不变） | 旧绿的原因（缺陷形态） | Rev 2 下绿的原因 | 处理 |
|---|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx:319-324` | `getByText('暂无差额')` + `归还申请已提交` + 结算/订单请求 URL | 共享桩无结算成功分支 → `settlement === null` → `s = settlement \|\| {}`（`ReturnSettlement.jsx:47`）渲染空收据；即断言在**缺陷形态**下也成立（假绿） | 共享桩返回真实结算体（`actual_rent_days=3`、`actual_rent_amount=30000`、`fee_items:[]`）→ `settlement` 非空 → 收据由响应数据渲染 | 断言文本与期望值**不改**；文件**不进** 本单 `### Files`（D15）；由 R7 全量冒烟证明其仍绿 |
| 本单 `R4`（新增，非既有） | `R4_SETTLEMENT_WITH_PARAM=1`（`归还申请已提交` + 无终止文案 + 请求命中） | — | 同上；并追加 `R4_SETTLEMENT_RECEIPT_RICH=1`（`实际租期` + `¥300.00`）与 `R4_SETTLEMENT_STUB_SHAPE=1` 作为**新语义的判据** | 新增行，已在 R4 合同内 |

- 反向判据（必须能判红）：注释掉共享桩的 `/user/settlements/` 成功分支 → `R4_SETTLEMENT_WITH_PARAM`/`R4_SETTLEMENT_RECEIPT_RICH`/`R4_SETTLEMENT_STUB_SHAPE` 全 0 且 `R7_SMOKE_EXIT` 非 0（#3392 R4 同时变红）→ 证明该 fixture 是承重件，不是可选装饰。
- 未保留任何与需求相反的测试：#3392 R4 的断言（「带参仍渲染收据」）与新语义一致，只是过去靠假绿成立。

## 实施状态（Rev 2 发布时）

- fix commit `46b6e675a`（`fix(issue-3414): H5 three pages render terminal state when order fetch fails`）已在 `origin/issue-3414`，基于 `origin/develop` @ `f6cd1a4db`；D2/D3/D5 三处早退已落地。
- 已跑通：R1、R2、R3 三行（`RESULT: PASS`，token 全 1）。
- 待办（Rev 2 解锁）：① 共享桩补 `/user/settlements/` 成功分支（D15）；② 3414 用例 R4 增 `R4_SETTLEMENT_RECEIPT_RICH` / `R4_SETTLEMENT_STUB_SHAPE`；③ **在最终 fix commit 之后重跑 R1–R8 全部 8 行**（R1–R3 虽不受桩影响，也须重出证，避免「证据早于桩变更」）；④ 生成 `docs/evidence/3414/evidence.json`；⑤ 用 `REFRESH:` 刷新 `docs/evidence/3414/plan.md`（`scripts/plan-source.sh --issue 3414 --fresh`）；⑥ `pre-ready-check` 通过后 `status:ready`。
- 提交纪律：在 `issue-3414` 上**新增**提交（禁止 amend/force-push 改写已推送的 `46b6e675a`）；commit 与前均需 `scripts/work_branch_guard.sh 3414`。

*Model: deepseek-v4.1-flash*

