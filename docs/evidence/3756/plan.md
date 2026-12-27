## Accepted Plan (Rev 1)

Issue: #3756 — [Follow-up of #3746/#3747] [Bug] 历史订单详情 500：buildFeeDetail 回填 accounts 触发结算守恒校验失败
Checks-Index: v1
Tags: bug, code:go, ui

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,code:go,ui" --files "backend/handlers/order.go,backend/handlers/order_historical_fallback_3756_test.go,frontend-mobile/src/pages/OrderDetail.jsx,frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx,frontend-mobile/scripts/page-smoke/order-detail-error-3756.test.jsx,frontend-pc/src/pages/OrderDetail.jsx,scripts/verify-3756-ui.mjs,scripts/verify-3756.sh,docs/spec/api/api.md,docs/spec/ui/ui.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`（流程/元数据标签，登记于 Decision Lock D8，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED <module>`；`frontend-diag` 无 JS ReferenceError/白屏诉求，根因已由源码定位（非猜测）；`enum-validation` 不新增业务枚举值（沿用既有 `40400`/`50000` 与既有状态码）；其余未选模块不触发。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `eslint` / `make` / 全量 pre-ready、未创建 worktree。运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **核心文档一致性（`[Core Update Required]`）**：已读 `AGENTS.md` → `## Core Documents`；`docs/spec/api/api.md` §6.5 定义 `GET /api/orders/:id` 的 `fee_detail` 分账户对象但未写历史落库 breakdown 缺字段时的只读降级口径；`docs/spec/ui/ui.md` §2.11 移动端订单详情未写错误态、§3.33 PC 订单详情错误态仅写 404。本单按“历史只读降级 + 非 404 可重试错误”同步两处文档（先文档后代码）。

## 0. 现状核对（只读，baseline `origin/develop` @ `0e80b5bdd`）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | `buildFeeDetail` 在命中历史落库 `settlementData.breakdown`（有 `paid_block`）且 `points_account` / `cash_account` / `payable_account` 任一缺失时，调用 `computeSettlement(order, db)` 回填展示账户；一旦返回错误即 `return nil, err`，`GetOrder` 记为 `[GetOrder] build fee detail failed` 并返回 HTTP 500 `结算计算失败，请稍后重试` | `backend/handlers/order.go:405-449,872-877` | 历史已结算订单详情整页不可用 |
| F2 | `computeSettlementWithDamageOverride` → `deriveRefundSpecInput` → `services.ComputeRefundSpec` 对守恒/限额 fail-closed；历史订单若 `order.Deposit=200` 且 `CashPaid=0`（已退款后净额归零或历史数据不一致），`refundable=200`、`paidTotal=0` 触发 `total refund 200 exceeds total paid 0`（日志与 #3756 现象逐字一致） | `backend/handlers/user_settlement.go:658-705,1182-1200`；`backend/services/settlement_refund_spec.go:90-210`（限额分支约 `:165-180`） | 历史回填分支不应把展示失败升级为整页 500，但结算执行/预览必须继续 fail-closed |
| F3 | 历史已结算订单的真实结算展示已完整持久化在 `settlements.breakdown` 的 `paid_block` / `payable_block` / `net_block`（#1803 T2）；#3709 之前落库的行只缺 `points_account` / `cash_account` / `payable_account` | `backend/handlers/user_settlement.go:1485-1495`；`backend/handlers/order.go:419-443` | 回填失败时可原样返回历史三段（只读回退），无需改写历史数据 |
| F4 | 前端 `hasSettlementAccounts(feeDetail)` 仅在三个账户对象全部存在时为真；缺失时移动端 H5/weapp/PC 均只渲染既有 `paid_block` / `payable_block` 并跳过分账结算段，不崩溃（#3747 D11 既有降级契约） | `frontend-mobile/src/utils/settlementPresentation.mjs:74-76`；`frontend-pc/src/utils/settlementPresentation.js:110-112`；`frontend-mobile/src/pages/OrderDetail.jsx:498-503`；`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:430-435`；`frontend-pc/src/pages/OrderDetail.jsx:382-386` | 后端返回无账户历史三段即可正常打开 |
| F5 | 移动端 H5 `OrderDetail.fetchOrder` 仅在 `result.code === 20000` 时 `setOrder`，非 200（500 业务码/网络错误）静默保持 `order=null` → 渲染分支显示「订单不存在」；weapp `loadOrder` 相同 | `frontend-mobile/src/pages/OrderDetail.jsx:197-211,460-469`；`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:171-189,399-407` | 后端 500 被误报为「订单不存在」，用户无法重试 |
| F6 | PC `OrderDetail` 请求分支 `if (res && res.code === 20000 && res.data) ... else { setNotFound(true) }`，任意“已解析但非 200”的业务结果（非抛错路径）都被标成「订单不存在或无权查看」；catch 分支对非 404 已走 `loadError` 但错误卡片无「重试」按钮 | `frontend-pc/src/pages/OrderDetail.jsx:196-224,343-358`；`frontend-pc/src/services/api.js:300-345`；`frontend-pc/src/services/apiError.js:14-58` | PC 也不得把非 404 失败误报不存在；错误态应可重试 |
| F7 | 既有测试盲区：`settlement_accounts_3709_test.go` 只覆盖分账户正常/组合夹具（无历史 settle 缺 accounts 的 500 复现）；`settlement_1803_test.go` 只测三段重建不测回填失败；移动端 page-smoke 无 OrderDetail 非 200 错误态用例；PC `verify-3746-ui.mjs` 只渲染成功态 | `backend/handlers/settlement_accounts_3709_test.go:183-345`；`backend/handlers/settlement_1803_test.go:242-324`；`frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`；`scripts/verify-3746-ui.mjs` | 需新增红绿实证与双端真实渲染负例 |
| F8 | 核心文档现状：`docs/spec/api/api.md` §6.5 的 `fee_detail` 说明未写历史缺账户降级；`docs/spec/ui/ui.md` §2.11 未写错误态、§3.33 错误态仅写 404 | `docs/spec/api/api.md:3961-4045`；`docs/spec/ui/ui.md:1505-1545,4697-4700` | 需按 Core Update 同步口径 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 验收建议 | 具体处置步骤 |
|---|---|
| `7b4b0bad` 及 `5f` 历史单可正常打开或有明确可重试错误，不再 500/误报不存在 | 后端 `buildFeeDetail` 历史回填分支失败时只读降级返回历史 `paid_block`/`payable_block`/`net_block`（不返回 500）；移动端 H5/weapp 与 PC 错误态区分 404 与其它错误并展示可重试错误 + 「重试」按钮；R1/R2/R3 复现此类历史数据形状（含 `Deposit=200,CashPaid=0` 精确触发 `total refund 200 exceeds total paid 0`） |
| 保留 fail-closed 守恒校验，不放松新结算计算 | 不改 `services.ComputeRefundSpec` / `computeSettlement` 任何计算与校验；仅在 `buildFeeDetail` 的“历史落库 breakdown 缺 accounts 的展示回填”分支捕获错误并记录日志后降级；未结算/非历史路径与所有结算执行/预览路径仍返回错误。R1 断言同一夹具 `computeSettlement` 仍返回 `ErrSettlementInvariantViolation` 且 `buildFeeDetail` 无历史 breakdown 时仍返回错误 |
| 补历史 breakdown 缺 accounts 的兼容/负例测试 | 新增 `backend/handlers/order_historical_fallback_3756_test.go`（历史回填失败降级 + 历史回填成功 + 负例 conservation fail-closed/unsettled fail-closed）；新增移动端 page-smoke 错误态/历史降级渲染用例与 PC 真实 DOM 错误态渲染脚本；新增统一证据 runner `scripts/verify-3756.sh` |
| 前端非 200 不应误报 `订单不存在` | 移动端 H5/weapp `OrderDetail` 增加 `loadError` 状态：仅 `40400` 显示「订单不存在」，其它非 200/网络错误显示 `resolveErrorMessage(result, '订单加载失败，请稍后重试')` + 「重试」按钮；PC `OrderDetail` 仅 404（`status===404 || code===40400`）走 `notFound`，其它非 200/异常走 `loadError`（透出 `ApiError` 用户文案）+ 「重试」按钮 |
| 核心文档同步 | 先更新 `docs/spec/api/api.md` §6.5 与 `docs/spec/ui/ui.md` §2.11/§3.33，R5 静态断言锁定 |

## Core Update（[Core Update Required]，先文档后代码）

| 文档 | 当前状态（baseline `origin/develop`） | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §6.5（`GET /api/orders/:id`） | `fee_detail` 示例与说明只定义三账户对象，未写历史落库 breakdown 缺账户时的展示降级与错误语义 | 在 §6.5 `fee_detail` 说明处追加 **#3756 历史结算分账户只读降级**：历史落库 `settlements.breakdown` 缺 `points_account`/`cash_account`/`payable_account` 时仅用于展示回填；可重算时补全三账户，若历史数据自相矛盾导致守恒/限额校验失败，则保留原 `paid_block`/`payable_block`/`net_block` 并省略分账户对象（前端按无账户态降级），订单详情仍返回 200；`computeSettlement`/`ComputeRefundSpec` 的 fail-closed 守恒校验不放宽，未结算/非历史路径失败仍 500 `50000`。不新增端点/字段语义变化 | 响应契约补充历史兼容分支与错误边界 |
| `docs/spec/ui/ui.md` §2.11（移动端订单详情） | 未写错误态；未写历史缺分账户降级 | 新增错误态条目：仅 `404`/`40400` 显示「订单不存在」；其它非 200/网络错误显示明确可重试错误文案与「重试」按钮，不得误报「订单不存在」；历史 `fee_detail` 缺分账户对象时按无账户态渲染既有 `paid_block`/`payable_block`，不崩溃 | 用户可见错误语义与降级契约需要设计文档覆盖 |
| `docs/spec/ui/ui.md` §3.33（PC 订单详情错误态） | 仅写「404 显示订单不存在或无权查看」 | 在既有错误态行补充：仅 404/40400 显示「订单不存在或无权查看」；其它非 200/5xx 显示可重试错误（透出后端用户文案或「订单加载失败，请稍后重试」）与「重试」按钮，不得误报不存在；历史缺分账户按无账户态降级渲染 | PC 错误语义同步 |

> 不改 `docs/spec/features.md` / `docs/spec/permissions.md` / `docs/topics/iam/iam.md`（symlink） / `docs/cases/h5-weapp-differences.md`（无跨端功能差异新增：两端同一错误语义）。

## 1. 实现设计（实现前锁定）

### 1.1 后端 `backend/handlers/order.go`（仅历史回填分支降级，fail-closed 不变）

- `buildFeeDetail` 的历史分支（`settlementData["breakdown"]` 为 map 且含 `paid_block`）内：
  - 当 `points_account` / `cash_account` / `payable_account` 任一缺失时，仍先尝试 `computeSettlement(order, db)` 做只读展示回填（保持 #3709 正常回填行为）。
  - **改动点**：若 `computeSettlement` 返回错误，不再 `return nil, err`，改为：
    1. `log.Printf("[buildFeeDetail] historical breakdown missing accounts for order %s — backfill skipped, using legacy blocks: %v", order.ID, err)`（显式记录错误，非静默吞错；该分支只读展示，不落库、不做资金动作）；
    2. 保持 `pointsAccount`/`cashAccount`/`payableAccount` 为 nil（已存在的非 nil 字段原样保留）；
    3. 正常返回历史 `paid_block` / `payable_block` / `net_block` / `segment_model` / `discounted_due`；
    4. 返回 map 时仅当账户对象非 nil 才写入 `points_account` / `cash_account` / `payable_account` 键（保持 #3709 之前旧响应形态：缺账户时省略键，而非 `null`），前端 `hasSettlementAccounts` 为 false 并按既有无账户态降级。
  - 成功路径保持原样：`computeSettlement` 结果填充缺失账户对象，输出与 #3709 一致。
- 非历史分支（`settlementData` 无 breakdown、breakdown 无 `paid_block`）保持 `computeSettlement` 失败即 `return nil, err`（`GetOrder` 仍 500 fail-closed）。
- 不改 `services.ComputeRefundSpec` / `services.SettlementCalculator` / `computeSettlement*` / `deriveRefundSpecInput` 任何计算或守恒校验；不改数据库写入/迁移；不改 `GetOrder` 其它字段与可见性逻辑。

### 1.2 移动端 H5 `frontend-mobile/src/pages/OrderDetail.jsx`

- 新增 `const [loadError, setLoadError] = useState('')`。
- `fetchOrder`：
  - 开始时 `setLoadError('')`；
  - `const result = await resp.json();` 后：
    - `result.code === 20000` → `setOrder(result.data)`；
    - `result.code === 40400` → `setOrder(null)`（保持渲染「订单不存在」）；
    - 其它 → `setOrder(null); setLoadError(resolveErrorMessage(result, '订单加载失败，请稍后重试'))`；
  - `catch (err)` → `setOrder(null); setLoadError(resolveErrorMessage(err, '订单加载失败，请稍后重试'))`（不再静默只 `console.error` 后落到「订单不存在」）。
- 渲染顺序：`if (loading) ...` → `if (loadError) ...` 错误态（显示 `loadError` 文案 + `<Button onClick={fetchOrder}>重试</Button>`，复用现有头/返回与背景风格）→ `if (!order) ...订单不存在...`。
- 不改正常态四段式布局/展示契约/`hasAccounts` 降级逻辑；不改其它页面。

### 1.3 移动端 weapp `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`

- 与 H5 对称：新增 `loadError` state；`loadOrder` 中按 `result.code === 20000` / `40400` / 其它设置 `loadError`（`resolveErrorMessage(result, '订单加载失败，请稍后重试')`），catch 同样设置可重试错误。
- 渲染新增错误态分支（使用 Taro `<View>/<Text>/<Button>`，禁止原生 HTML 标签；按钮内联 style 显式 `margin: 0` 与固定高度，遵循既有 weapp 按钮规范），含「重试」按钮调用 `loadOrder`；仅在 `!order && !loadError` 时显示「订单不存在」。
- 不改 weapp 正常态展示与既有 testid/行为；不改 `hasAccounts` 降级分支。

### 1.4 PC `frontend-pc/src/pages/OrderDetail.jsx`

- 引入 `userFacingErrorMessage`（`../services/apiError`）或使用既有错误 message 解析；保持 #2563 映射 owner 不复制逻辑。
- `load` 请求分支：
  - 成功 `res && res.code === 20000 && res.data` → setOrder；
  - `res && res.code === 40400` → `setNotFound(true)`；
  - 其它 → `setOrder(null); setLoadError((res && res.message) || '订单加载失败，请稍后重试')`（不再 `setNotFound(true)`）。
- `catch`：`status === 404 || err.code === 40400` → `setNotFound(true)`；其它 → `setLoadError(userFacingErrorMessage(err, '订单加载失败，请稍后重试'))`（对 HTTP 500 `ApiError` 透出后端用户文案，如 `结算计算失败，请稍后重试`）。
- `loadError` 渲染卡片增加「重试」按钮：`onClick={() => setRefreshKey((v) => v + 1)}`（保持既有「返回订单列表」按钮与标题/样式）。
- 不改 `notFound` 文案（404 仍「订单不存在或无权查看」）、不改正常态展示/修改金额/日志/协议逻辑；不改 `api.js` / `apiError.js`。

### 1.5 测试与证据脚本

1. **新增 `backend/handlers/order_historical_fallback_3756_test.go`**（遵守测试夹具契约：`testfixtures.SetupTestDB(t)` + `testutil.SetDB(t, db)`，不 `gorm.Open` / 不局部 DDL / 不清表；参考 `order_detail_scope_3515_test.go` / `settlement_accounts_3709_test.go`）：
   - fixture A（精确复现 #3756 守恒失败的历史订单）：`Status=completed`、`LeaseTerm=10`、`PricingBreakdown` 含 `base_daily_rent=100,rent_days=10,total_amount=1000,tier_segments=[1x10@100]`、`DeliveredAt`/`ReturnedAt` 同日（actualDays=1）、`Deposit=meta 200 分`、`CashPaid=0`、`GiftPointsUsed=0`、`ShippingFee=0`、`CouponDiscount=0`；落库 `models.Settlement` 的 `Breakdown` 仅含历史三段 `paid_block` / `payable_block` / `net_block`（不含三个 account 对象）。先调用 `computeSettlement` 断言 `errors.Is(err, services.ErrSettlementInvariantViolation)` 且错误串含 `total refund 200 exceeds total paid 0`（红绿前提：守恒校验未放松）。再经生产路由 `GET /api/orders/:id`（`GetOrder`）断言 HTTP 200 / `code=20000`；`fee_detail.paid_block`、`fee_detail.payable_block`、`fee_detail.net_block` 与落库历史值一致；`points_account`/`cash_account`/`payable_account` 键不存在或为 null；输出 tokens。
   - fixture B（负例：非历史/未结算路径仍 fail-closed）：同一不一致订单调用 `buildFeeDetail(order, db, nil)` 必须返回 error（不允许把回填分支的降级扩散成全局吞错）；输出 token `HIST_UNSETTLED_FAIL_CLOSED=1`。
   - fixture C（正例：历史回填成功）：`Deposit=200`、`CashPaid=300` 等可重算一致订单 + 历史三段 breakdown；`GET /api/orders/:id` 200 且三个账户对象均存在（`points_account.used_points`/`cash_account.cash_paid_collected_cents`/`payable_account.payable_total_cents` 等）并体现 #3709 回填仍有效；输出 token `HIST_LEGACY_BACKFILL_OK=1`。
   - 输出全部 token：`HIST_LEGACY_HTTP_200=1` `HIST_LEGACY_BLOCKS_KEPT=1` `HIST_LEGACY_ACCOUNTS_OMITTED=1` `HIST_LEGACY_CONSERVATION_FAIL_CLOSED=1` `HIST_UNSETTLED_FAIL_CLOSED=1` `HIST_LEGACY_BACKFILL_OK=1`。
2. **新增 `frontend-mobile/scripts/page-smoke/order-detail-error-3756.test.jsx`**（vitest jsdom 真实 `render(` + `screen`/`waitFor` + `fireEvent`，H5 真实 platform，weapp 沿用 `vi.doMock('../../src/platform')` → `platform/index.weapp.js` + Taro request spy，参考 `order-refund-split-3584.test.jsx` / `order-detail-settlement-3747.test.jsx`）：
   - H5 + weapp 各三组真实渲染：
     - 500 业务错误（HTTP 500 body `{code:50000,message:"结算计算失败，请稍后重试"}`）：页面文本不含「订单不存在」，含「结算计算失败，请稍后重试」与「重试」按钮，且 `fireEvent.click` 重试会再次发 GET 请求；
     - 404（`{code:40400,message:"订单不存在"}` 或 HTTP 404）：页面显示「订单不存在」；
     - 历史 200 订单（`code=20000`，`fee_detail` 只有 `paid_block`/`payable_block`/`net_block`，无三个 account 对象）：页面正常渲染订单详情（出现「实付部分」/费用区块），无「订单不存在」、无错误态，不崩溃（覆盖后端只读降级后的前端表现）。
   - 输出 tokens：`H5_500_ERROR_VISIBLE=1` `H5_500_NOT_NOT_FOUND=1` `H5_500_RETRY_VISIBLE=1` `H5_404_NOT_FOUND=1` `H5_LEGACY_NO_ACCOUNTS_OK=1` `WEAPP_500_ERROR_VISIBLE=1` `WEAPP_500_NOT_NOT_FOUND=1` `WEAPP_500_RETRY_VISIBLE=1` `WEAPP_404_NOT_FOUND=1` `WEAPP_LEGACY_NO_ACCOUNTS_OK=1`。
3. **新增 `scripts/verify-3756-ui.mjs`**（沿用 `scripts/verify-3746-ui.mjs` 的 esbuild + headless Chromium `--dump-dom` 模式；Chromium 缺失 exit 2 `CHROMIUM_NOT_FOUND`，不新增测试框架）：
   - 真实渲染 PC `OrderDetail`（MemoryRouter route `/orders/:id` + mock fetch）三组：
     - HTTP 500 body `{code:50000,message:"结算计算失败，请稍后重试"}` → DOM 文本含 `结算计算失败，请稍后重试` 与 `重试` 按钮，不含 `订单不存在或无权查看`；
     - HTTP 404 / `code 40400` → DOM 文本含 `订单不存在或无权查看`；
     - HTTP 200 `code=20000` 历史 `fee_detail` 无账户对象 → 正常渲染（含 `实付部分`）且无错误态/无 JS runtime error。
   - 输出 tokens：`PC_500_ERROR_VISIBLE=1` `PC_500_NOT_NOT_FOUND=1` `PC_500_RETRY_VISIBLE=1` `PC_404_NOT_FOUND=1` `PC_LEGACY_NO_ACCOUNTS_OK=1` `PC_UI_NO_JS_ERRORS=1`。
4. **新增 `scripts/verify-3756.sh`**（遵循 #3046）：`source scripts/verify-lib.sh`、首行 `verify_lib_provenance 3756`、末行 `verify_lib_finish 3756`；`verify_lib_dirty` 排除 `docs/evidence/3756` 与 `tmp`；支持 `r1|r2|r3|r4|r5|all`；重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22 探测/`node_modules` 共享链接（缺失 exit 2，不静默 SKIP）。各行：
   - `r1`：`cd backend && heavy go build ./...` + `go test ./handlers -run '^TestHistoricalBreakdownFallback3756$' -count=1 -v` + `go test ./handlers -run '^(TestFeeDetail_SettledReconstruction|TestSettlementFailClosed3583|TestGetOrder_FeeDetail_Settled|TestGetOrder_FeeDetail_Unsettled)$' -count=1 -v` + `go test ./... -run '^$' -count=1`（编译冒烟；不跑全量实效）→ `docs/evidence/3756/R1-historical-fallback.txt`，提取 tokens `HIST_LEGACY_HTTP_200=1` `HIST_LEGACY_BLOCKS_KEPT=1` `HIST_LEGACY_ACCOUNTS_OMITTED=1` `HIST_LEGACY_CONSERVATION_FAIL_CLOSED=1` `HIST_UNSETTLED_FAIL_CLOSED=1` `HIST_LEGACY_BACKFILL_OK=1` 及 `BACKEND_BUILD_EXIT=0` `BACKEND_COMPILE_SMOKE_EXIT=0` `BACKEND_REGRESSION_TEST_EXIT=0` `R1_BACKEND_EXIT=0`。
   - `r2`：Node 22 `cd frontend-mobile && heavy ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/order-detail-error-3756.test.jsx` + 既有回归 `scripts/page-smoke/order-refund-split-3584.test.jsx`、`scripts/page-smoke/order-detail-settlement-3747.test.jsx` → `docs/evidence/3756/R2-mobile-detail-error-render.txt`，提取 10 个移动端 tokens + `MOBILE_EXISTING_REGRESSION=1` + `R2_MOBILE_RENDER_EXIT=0`。
   - `r3`：Node 22 `heavy node scripts/verify-3756-ui.mjs` → `docs/evidence/3756/R3-pc-detail-error-render.txt`，提取 6 个 PC tokens + `R3_PC_RENDER_EXIT=0`。
   - `r4`：Node 22 移动端 ESLint（`src/pages/OrderDetail.jsx`、`src/pages-weapp/order-detail/OrderDetail.jsx` 统计 `no-undef=0`）+ `npm run build:h5` + `npm run build:weapp` + `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l`；PC ESLint（`src/pages/OrderDetail.jsx`，`no-undef=0`）+ `npm run build` → `docs/evidence/3756/R4-frontend-lint-build.txt`，提取 `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_NO_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0`。
   - `r5`：静态检查 `docs/spec/api/api.md` 含 #3756 历史降级说明与 fail-closed 说明；`docs/spec/ui/ui.md` 含移动端错误态与 PC 错误态说明 → `docs/evidence/3756/R5-docs-static.txt`，提取 `DOC_API_HISTORICAL_FALLBACK=1` `DOC_API_FAIL_CLOSED=1` `DOC_UI_MOBILE_ERROR_STATE=1` `DOC_UI_PC_ERROR_STATE=1` `R5_DOCS_EXIT=0`。
5. `/work` 在 fix commit 后于干净 worktree 运行 `bash scripts/verify-3756.sh all` 生成 R1–R5 产物、`docs/evidence/3756/evidence.json`（schema v1、`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰好一条 `pass=true`、`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`）与 `docs/evidence/3756/pre-ready-3756.json`。

### 被翻转的既有断言（语义变更强制清单）

- 无既有断言被翻转：`settlement_accounts_3709_test.go`（正常/组合分账户）、`settlement_failclosed_3583_test.go`（守恒 fail-closed）、`settlement_1803_test.go`（三段重建）、移动端既有 OrderDetail page-smoke（含 3584/3747 四段式与 legacy 无账户降级）保持成立；本单仅新增历史回填降级分支与错误态行为断言，不放宽任何既有失败预期。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 历史订单详情接口 500 | 历史已结算订单 `settlements.breakdown` 缺 #3709 分账户（`paid_block` 存在）且实时 `computeSettlement` 触发守恒/限额失败（如 `Deposit=200,CashPaid=0` → `total refund 200 exceeds total paid 0`） | `buildFeeDetail` 历史回填分支把展示用 `computeSettlement` 错误直接 `return nil, err`，`GetOrder` 升级为 500 | `settlement_accounts_3709_test.go` / `settlement_1803_test.go` 只测正常夹具，无历史缺 accounts 且不一致的负例 | `GetOrder` 唯一调用 `buildFeeDetail`；其它结算调用方（预览/执行/定损）必须保持 fail-closed | 历史展示回填层（`backend/handlers/order.go` `buildFeeDetail`） | 修前该夹具 GET `/api/orders/:id` 500；修后 200 且保留历史三段、省略账户键；同一夹具 `computeSettlement` 仍返回 `ErrSettlementInvariantViolation` | R1 路由级历史夹具测试 + conservation fail-closed 断言 |
| 历史订单前端显示「订单不存在」 | 500 响应 / 网络错误时移动端 `loadOrder`/`fetchOrder` 只对 20000 setOrder，其它分支静默置空 | 前端未区分 404 与可重试错误，`order=null` 被统一渲染为「订单不存在」 | page-smoke 只测成功态，无 HTTP 500/网络错误渲染用例 | 移动端 H5 `OrderDetail`、weapp `OrderDetail`、PC `OrderDetail`（非 200 result 分支） | 前端错误态分支（3 个 OrderDetail 页面） | 修前 500 页显示「订单不存在」；修后显示后端可重试文案 + 「重试」按钮且不含「订单不存在」；404 仍显示「订单不存在」 | R2（H5+weapp vitest 真实 render）+ R3（PC Chromium 真实 DOM）双端负例 |
| PC 非 404 业务错误被标成「订单不存在或无权查看」 | `api.get` 对 409/404 等返回 result 对象，非 20000 一律 `setNotFound(true)` | PC 请求分支把“非 200”当“404”，且错误态无重试入口 | PC 测试只渲染成功四段式/fixture，无错误响应渲染 | PC `OrderDetail` 请求错误分支 | PC 错误态分支 | 修前非 404 result 显示不存在；修后仅 404/40400 显示不存在，其它显示 `loadError` 用户文案 + 重试 | R3 真实 DOM 三态（500/404/历史200） |
| 历史订单无 accounts 渲染崩溃/空白 | 后端只读降级返回缺 `points_account`/`cash_account`/`payable_account` 的 `fee_detail` | 若前端假设账户对象恒存在会访问空对象或 `hasAccounts` 判断失效 | 既有 legacy 降级测试未与错误态/历史真实后端形状联动 | 移动端 H5/weapp 与 PC 四段式渲染 | 既有 `hasSettlementAccounts` 降级分支（不改展示契约）+ 新测试锁定 | R2/R3 断言 200 历史无账户订单正常渲染费用区块且无错误态/无 JS error | R2/R3 历史 200 无账户渲染断言 |
| 修复误放宽守恒校验 | 为消除 500 直接放松 `ComputeRefundSpec` 限额/守恒检查 | 错误修复层（改纯计算校验而不是展示回填分支）会破坏结算执行安全性 | 无“同一夹具 computeSettlement 仍报错”的回归断言 | `ComputeRefundSpec`、`SettlementCalculator`、`computeSettlement` 全部执行/预览路径 | 明确只在 `buildFeeDetail` 历史展示分支降级，计算层零改动 | R1 `HIST_LEGACY_CONSERVATION_FAIL_CLOSED=1` 证明守恒仍抛 `ErrSettlementInvariantViolation` | R1 负例固定断言 + Out of Scope 禁止改计算层 |
| 非历史/未结算路径错误被一并吞掉 | 把 `buildFeeDetail` 全部错误吞成降级，或 `GetOrder` 不再返回 500 | 降级范围写得过宽会掩盖新订单真实结算缺陷 | 无未结算不一致订单的 500 断言 | `buildFeeDetail` 非历史分支、其它 `computeSettlement` 调用方 | 仅历史 persisted breakdown 缺 accounts 分支降级，其它路径保持 error | R1 断言 `buildFeeDetail(order, db, nil)` 仍返回 error（`HIST_UNSETTLED_FAIL_CLOSED=1`） | R1 未结算 negtive + 既有 #3583 fail-closed 回归 |
| #3709 正常历史回填被误删 | 为了修复 500 直接删掉历史回填，导致可重算的历史订单丢失分账户展示 | 以“一律返回 legacy”替代“先试回填、失败才降级” | 原 #3709 回填成功路径未有历史缺 accounts 夹具断言 | `buildFeeDetail` 历史分支 | 保留 try-compute 成功路径并补正例测试 | R1 `HIST_LEGACY_BACKFILL_OK=1` 断言可重算历史单返回三账户对象 | R1 正例夹具 + 既有 #3709 分账户回归 |
| 文档漂移导致后续再次误判 | 只改代码未记录历史降级与错误态语义 | `api.md` 未写历史降级、`ui.md` 错误态未区分 404/可重试 | 无文档一致性断言 | `docs/spec/api/api.md` §6.5、`docs/spec/ui/ui.md` §2.11/§3.33 | Core Docs（先文档后代码） | R5 静态 grep 断言文档含历史降级/fail-closed/移动端与 PC 错误态说明 | R5 Core Update 文档静态断言 |
| 前端 weapp 错误态使用原生 HTML 或高度异常 | weapp 新增错误态 UI 使用 `<div>/<button>` 或依赖 Tailwind 高度 | 违反 weapp 原生标签禁区/按钮规范 | 既有 wxml 探针未覆盖新错误态 | 移动端 weapp OrderDetail 错误态 | weapp 页面使用 Taro 组件 + 内联 style | R2 真实 weapp render + R4 `npm run build:weapp` 与 wxml 探针 `WEAPP_RAW_HTML_COUNT=0` | R4 构建 + wxml 原生 HTML 探针 |

## Dependencies

无

### Workload

- Size: L
- Basis: 后端 1 个实现文件（order.go 历史回填分支）+ 1 个 Go 路由级测试 + 3 个前端 OrderDetail 页面（H5/weapp/PC）+ 1 个移动端 page-smoke 测试 + 1 个 PC UI 渲染脚本 + 1 个证据 runner + 2 份核心文档同步 + 5 条证据合同行与证据/pre-ready 产物；无 migration、无新端点、无外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试/工具：

- `backend/handlers/order.go`
- `backend/handlers/order_historical_fallback_3756_test.go`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/scripts/page-smoke/order-detail-error-3756.test.jsx`
- `frontend-pc/src/pages/OrderDetail.jsx`
- `scripts/verify-3756-ui.mjs`
- `scripts/verify-3756.sh`

文档：

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`

证据与计划产物：

- `docs/evidence/3756/plan.md`
- `docs/evidence/3756/R1-historical-fallback.txt`
- `docs/evidence/3756/R2-mobile-detail-error-render.txt`
- `docs/evidence/3756/R3-pc-detail-error-render.txt`
- `docs/evidence/3756/R4-frontend-lint-build.txt`
- `docs/evidence/3756/R5-docs-static.txt`
- `docs/evidence/3756/evidence.json`
- `docs/evidence/3756/pre-ready-3756.json`

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 历史 breakdown 缺 accounts 回填失败只读降级 + 守恒/未结算 fail-closed 保留 + 历史回填成功 + 后端编译/回归 | `backend/handlers/order.go`、`backend/handlers/order_historical_fallback_3756_test.go`、`scripts/verify-3756.sh` | `bash scripts/verify-3756.sh r1`（`cd backend && go build ./...` + `go test ./handlers -run '^TestHistoricalBreakdownFallback3756$'` + 既有定向回归 + `go test ./... -run '^$'` 编译冒烟） | 历史 settled 订单 breakdown 有 `paid_block` 无 accounts 且 `Deposit=200,CashPaid=0`（守恒失败）；历史可重算订单；未结算不一致订单 | backend HTTP JSON / Go 路由级集成测试 | 历史失败夹具 `GET /api/orders/:id` HTTP 200 且保留历史 `paid_block`/`payable_block`/`net_block`、无 accounts 键；同夹具 `computeSettlement` 仍返回 `ErrSettlementInvariantViolation`；`buildFeeDetail(order,db,nil)` 仍报错；历史成功夹具回填三账户；`go build` 与编译冒烟 exit 0；tokens `HIST_LEGACY_HTTP_200=1` `HIST_LEGACY_BLOCKS_KEPT=1` `HIST_LEGACY_ACCOUNTS_OMITTED=1` `HIST_LEGACY_CONSERVATION_FAIL_CLOSED=1` `HIST_UNSETTLED_FAIL_CLOSED=1` `HIST_LEGACY_BACKFILL_OK=1` `BACKEND_BUILD_EXIT=0` `BACKEND_COMPILE_SMOKE_EXIT=0` `BACKEND_REGRESSION_TEST_EXIT=0` `R1_BACKEND_EXIT=0` | `bash scripts/verify-3756.sh r1` → `docs/evidence/3756/R1-historical-fallback.txt` |
| R2 移动端 H5/weapp 订单详情错误态（500 非「订单不存在」+ 重试；404 仍不存在；历史无账户 200 正常渲染）与既有 OrderDetail page-smoke 回归 | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-error-3756.test.jsx`、`scripts/verify-3756.sh` | `bash scripts/verify-3756.sh r2`（Node 22 vitest jsdom 真实 `render(` + `screen` + `fireEvent` + `waitFor`，H5 + weapp platform） | fetch/Taro request 返回 HTTP 500 `{code:50000,message:"结算计算失败，请稍后重试"}`；返回 404/40400；返回 HTTP 200 历史 `fee_detail` 无 accounts；既有 3584/3747 回归 | mobile H5 + weapp 真实 DOM（render） | 500 渲染：页面含「结算计算失败，请稍后重试」+「重试」，不含「订单不存在」，点击重试再次请求；404 渲染「订单不存在」；历史 200 渲染费用区块无错误态不崩溃；既有 3584/3747 全绿；tokens `H5_500_ERROR_VISIBLE=1` `H5_500_NOT_NOT_FOUND=1` `H5_500_RETRY_VISIBLE=1` `H5_404_NOT_FOUND=1` `H5_LEGACY_NO_ACCOUNTS_OK=1` `WEAPP_500_ERROR_VISIBLE=1` `WEAPP_500_NOT_NOT_FOUND=1` `WEAPP_500_RETRY_VISIBLE=1` `WEAPP_404_NOT_FOUND=1` `WEAPP_LEGACY_NO_ACCOUNTS_OK=1` `MOBILE_EXISTING_REGRESSION=1` `R2_MOBILE_RENDER_EXIT=0` | `bash scripts/verify-3756.sh r2` → `docs/evidence/3756/R2-mobile-detail-error-render.txt` |
| R3 PC 订单详情错误态真实 DOM（500 非「不存在」+ 重试；404 不存在；历史无账户 200 正常渲染；无 JS 错误） | `frontend-pc/src/pages/OrderDetail.jsx`、`scripts/verify-3756-ui.mjs`、`scripts/verify-3756.sh` | `bash scripts/verify-3756.sh r3`（esbuild + headless Chromium 真实 DOM render `scripts/verify-3756-ui.mjs`） | HTTP 500 body `{code:50000,message:"结算计算失败，请稍后重试"}`；HTTP 404/40400；HTTP 200 历史 fee_detail 无 accounts | PC `/orders/:id` 真实 DOM | 500 页面含 `结算计算失败，请稍后重试` + 「重试」，不含 `订单不存在或无权查看`；404 显示 `订单不存在或无权查看`；历史 200 正常渲染费用区块；无 JS runtime error；tokens `PC_500_ERROR_VISIBLE=1` `PC_500_NOT_NOT_FOUND=1` `PC_500_RETRY_VISIBLE=1` `PC_404_NOT_FOUND=1` `PC_LEGACY_NO_ACCOUNTS_OK=1` `PC_UI_NO_JS_ERRORS=1` `R3_PC_RENDER_EXIT=0` | `bash scripts/verify-3756.sh r3` → `docs/evidence/3756/R3-pc-detail-error-render.txt` |
| R4 前端 ESLint（no-undef=0）+ H5/weapp/PC fresh build + weapp wxml 原生 HTML 探针 | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-pc/src/pages/OrderDetail.jsx`、`scripts/verify-3756.sh` | `bash scripts/verify-3756.sh r4`（Node 22 ESLint + `npm run build:h5` + `npm run build:weapp` + wxml `grep -rlE` 探针 + PC ESLint + `npm run build`） | fix commit 后干净工作树；Node 22；fresh 产物 | mobile H5 + weapp + PC 构建产物 | 两端 ESLint exit 0 且 no-undef=0；H5/weapp/PC build exit 0；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签文件数=0；tokens `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_NO_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0` | `bash scripts/verify-3756.sh r4` → `docs/evidence/3756/R4-frontend-lint-build.txt` |
| R5 Core Update `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md` 同步历史降级与错误态口径 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`scripts/verify-3756.sh` | `bash scripts/verify-3756.sh r5`（静态 grep 检查两份核心文档） | fix commit 后干净工作树；文档先于代码更新 | docs/static | api.md §6.5 含历史缺 accounts 只读降级与 fail-closed 不放宽说明；ui.md §2.11 含移动端错误态说明、§3.33 含 PC 非 404 可重试错误说明；tokens `DOC_API_HISTORICAL_FALLBACK=1` `DOC_API_FAIL_CLOSED=1` `DOC_UI_MOBILE_ERROR_STATE=1` `DOC_UI_PC_ERROR_STATE=1` `R5_DOCS_EXIT=0` | `bash scripts/verify-3756.sh r5` → `docs/evidence/3756/R5-docs-static.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | integration | Go 路由级集成测试（真实 `GetOrder` + PostgreSQL 夹具，历史缺 accounts 回填失败 200 降级、守恒/未结算 fail-closed、回填正例）+ `go build ./...` + 编译冒烟 + 既有定向回归 |
| R2 | render | Node 22 vitest jsdom 真实 `render(` + `screen` + `fireEvent` + `waitFor`（移动端 H5 + weapp 订单详情 500/404/历史无账户三态 + 既有回归） |
| R3 | render | esbuild + headless Chromium 真实 DOM 渲染（PC `/orders/:id` 500/404/历史无账户三态，`--dump-dom` 断言文本、重试按钮、无 JS error） |
| R4 | static | Node 22 ESLint（no-undef=0）+ fresh `npm run build:h5` / `build:weapp` / PC `npm run build` 退出码 + weapp wxml 原生 HTML 探针（无 UI 行为声称；UI 行为由 R2/R3 承担） |
| R5 | static | Core Update 文档静态 grep 断言（无 UI 行为声称） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | fixture A：历史 settled 订单 `Status=completed`，`LeaseTerm=10`，`base_daily_rent=100,rent_days=10,total_amount=1000`，`DeliveredAt`/`ReturnedAt` 同日，`Deposit=200 分`、`CashPaid=0`、`GiftPointsUsed=0`、`ShippingFee=0`、`CouponDiscount=0`，落库 `settlements.breakdown` 仅含历史 `paid_block`/`payable_block`/`net_block`（无 accounts）；fixture B 同一订单 `buildFeeDetail(order,db,nil)` 未结算路径；fixture C `Deposit=200,CashPaid=300` 一致历史订单 | `bash scripts/verify-3756.sh r1`（`cd backend && go build ./...` + `go test ./handlers -run '^TestHistoricalBreakdownFallback3756$'` + 既有定向回归 + `go test ./... -run '^$'` 编译冒烟；生产入口 `GetOrder` 路由 `GET /api/orders/:id` + `buildFeeDetail`/`computeSettlement`） | `docs/evidence/3756/R1-historical-fallback.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；fixture A `GET /api/orders/:id` HTTP 200 / code 20000、`fee_detail` 保留落库 `paid_block`/`payable_block`/`net_block` 且不含 `points_account`/`cash_account`/`payable_account` 键、`computeSettlement` 返回 `ErrSettlementInvariantViolation`（错误含 `total refund 200 exceeds total paid 0`）；fixture B 返回 error；fixture C 三账户对象存在；tokens `HIST_LEGACY_HTTP_200=1` `HIST_LEGACY_BLOCKS_KEPT=1` `HIST_LEGACY_ACCOUNTS_OMITTED=1` `HIST_LEGACY_CONSERVATION_FAIL_CLOSED=1` `HIST_UNSETTLED_FAIL_CLOSED=1` `HIST_LEGACY_BACKFILL_OK=1` `BACKEND_BUILD_EXIT=0` `BACKEND_COMPILE_SMOKE_EXIT=0` `BACKEND_REGRESSION_TEST_EXIT=0` `R1_BACKEND_EXIT=0` | 历史失败 fixture 仍 500；`fee_detail` 丢失历史 `paid_block`/`payable_block`/`net_block`；历史失败订单被填上 accounts 或 200 返回却无 blocks；`computeSettlement` 不再报守恒（校验被放宽）；未结算路径错误被吞（`buildFeeDetail(order,db,nil)` 无 error）；历史成功订单未回填 accounts；编译/回归失败 → 对应 token 非期望值 |
| R2 | H5 真实 platform + weapp `platform/index.weapp.js` mock；请求 `/orders/order-3756` 返回：①HTTP 500 `{code:50000,message:"结算计算失败，请稍后重试"}`；②HTTP 404/`{code:40400}`；③HTTP 200 `code=20000` 历史订单（`fee_detail` 仅 `paid_block`/`payable_block`/`net_block`，无 accounts）；另运行既有 3584/3747 page-smoke 文件 | `bash scripts/verify-3756.sh r2`（Node 22 `vitest run` 真实 `render(` + `screen` + `fireEvent` + `waitFor`，H5 与 weapp 两套 OrderDetail） | `docs/evidence/3756/R2-mobile-detail-error-render.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；500 态 DOM 含 `结算计算失败，请稍后重试` 与 `重试`、不含 `订单不存在`，`fireEvent.click(重试)` 后 fetch 调用次数增加；404 态 DOM 含 `订单不存在`；历史无账户 200 态 DOM 含费用区块且无错误态/无「订单不存在」；既有 3584/3747 测试通过；tokens `H5_500_ERROR_VISIBLE=1` `H5_500_NOT_NOT_FOUND=1` `H5_500_RETRY_VISIBLE=1` `H5_404_NOT_FOUND=1` `H5_LEGACY_NO_ACCOUNTS_OK=1` `WEAPP_500_ERROR_VISIBLE=1` `WEAPP_500_NOT_NOT_FOUND=1` `WEAPP_500_RETRY_VISIBLE=1` `WEAPP_404_NOT_FOUND=1` `WEAPP_LEGACY_NO_ACCOUNTS_OK=1` `MOBILE_EXISTING_REGRESSION=1` `R2_MOBILE_RENDER_EXIT=0` | 500 态显示「订单不存在」；500 态无「重试」按钮或点击不重试；404 态不显示「订单不存在」；历史无账户 200 态崩溃/显示错误态；weapp 使用原生 HTML 控件；既有 3584/3747 回归失败；任一 token 非期望值 |
| R3 | PC MemoryRouter `/orders/:id`；mock fetch：①HTTP 500 `{code:50000,message:"结算计算失败，请稍后重试"}`；②HTTP 404 `{code:40400,message:"订单不存在"}`；③HTTP 200 `code=20000` 历史订单（`fee_detail` 仅三段无 accounts） | `bash scripts/verify-3756.sh r3`（Node 22 `node scripts/verify-3756-ui.mjs`，esbuild + headless Chromium `--dump-dom` 真实 DOM 渲染 PC `OrderDetail`） | `docs/evidence/3756/R3-pc-detail-error-render.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；500 态 DOM 含 `结算计算失败，请稍后重试` 与 `重试`、不含 `订单不存在或无权查看`；404 态 DOM 含 `订单不存在或无权查看`；历史无账户 200 态 DOM 含 `实付部分` 费用区块且无错误态；无 JS runtime error；tokens `PC_500_ERROR_VISIBLE=1` `PC_500_NOT_NOT_FOUND=1` `PC_500_RETRY_VISIBLE=1` `PC_404_NOT_FOUND=1` `PC_LEGACY_NO_ACCOUNTS_OK=1` `PC_UI_NO_JS_ERRORS=1` `R3_PC_RENDER_EXIT=0` | 500 态显示 `订单不存在或无权查看`；500 态缺 `重试` 按钮；404 态不显示不存在；历史无账户 200 态崩溃/显示错误态；出现 JS runtime error；Chromium 缺失时 exit 2 判 FAIL 而非 SKIP；任一 token 非期望值 |
| R4 | fix commit 后干净工作树；Node 22；变更的 3 个前端页面源文件；fresh `frontend-mobile/dist-h5` / `dist-weapp` 与 `frontend-pc/dist` 构建产物 | `bash scripts/verify-3756.sh r4`（Node 22 ESLint + `npm run build:h5` + `npm run build:weapp` + wxml `grep -rlE` 探针 + PC ESLint + `npm run build`） | `docs/evidence/3756/R4-frontend-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_NO_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0` | ESLint 有 error 或 no-undef>0；`build:h5`/`build:weapp`/PC `build` exit 非 0；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签计数>0；Node 22/node_modules 缺失时 exit 2 判 FAIL；任一 token 非期望值 |
| R5 | fix commit 后干净工作树；更新后的 `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md` | `bash scripts/verify-3756.sh r5`（静态 grep 断言文档段落，无临时文件） | `docs/evidence/3756/R5-docs-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_HISTORICAL_FALLBACK=1` `DOC_API_FAIL_CLOSED=1` `DOC_UI_MOBILE_ERROR_STATE=1` `DOC_UI_PC_ERROR_STATE=1` `R5_DOCS_EXIT=0` | api.md §6.5 缺历史分账户只读降级或 fail-closed 不放宽说明；ui.md §2.11 缺移动端错误态说明或 §3.33 缺 PC 非 404 可重试错误说明；任一 token 非 1 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3756`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 10 token；R2 12 token；R3 7 token；R4 9 token；R5 5 token（与 Evidence Contract 逐字一致）。
- title/section order：500 态显示后端用户文案 `结算计算失败，请稍后重试` + `重试`；404 态才显示「订单不存在」/「订单不存在或无权查看」；历史无账户 200 态显示费用区块（移动端费用区块/PC `实付部分`）。
- language：后端日志英文/既有中文错误文案保持既有；前端错误态复用 `resolveErrorMessage`/`userFacingErrorMessage`，不新增硬编码绕开解析层；weapp 错误态仅 Taro 组件。
- derived values：后端只读历史 `settlements.breakdown` 原值，不重算历史失败订单数字；`computeSettlement`/`ComputeRefundSpec` 零改动；前端不做金额推算。
- provenance：全部产物由 fix commit 之后干净工作树生成（dirty 仅统计 tracked 产品文件，排除 `docs/evidence/3756` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`evidence.json.build` 匹配 `^1\.0\.[0-9a-f]{7,40}$`；`evidence.json.checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3756/R1-historical-fallback.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3756/R2-mobile-detail-error-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3756/R3-pc-detail-error-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3756/R4-frontend-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3756/R5-docs-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3756.sh r1` | `docs/evidence/3756/R1-historical-fallback.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`HIST_LEGACY_HTTP_200=1` `HIST_LEGACY_BLOCKS_KEPT=1` `HIST_LEGACY_ACCOUNTS_OMITTED=1` `HIST_LEGACY_CONSERVATION_FAIL_CLOSED=1` `HIST_UNSETTLED_FAIL_CLOSED=1` `HIST_LEGACY_BACKFILL_OK=1` `BACKEND_BUILD_EXIT=0` `BACKEND_COMPILE_SMOKE_EXIT=0` `BACKEND_REGRESSION_TEST_EXIT=0` `R1_BACKEND_EXIT=0` | 10 个 token 取断言列值 | 历史失败订单详情仍 500；历史三段丢失；失败订单被填 accounts；守恒校验被放宽（`computeSettlement` 不报错）；未结算路径错误被吞；历史成功订单未回填 accounts；编译/回归失败；任一 token 非期望值 | dev |
| R2 | `bash scripts/verify-3756.sh r2` | `docs/evidence/3756/R2-mobile-detail-error-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_500_ERROR_VISIBLE=1` `H5_500_NOT_NOT_FOUND=1` `H5_500_RETRY_VISIBLE=1` `H5_404_NOT_FOUND=1` `H5_LEGACY_NO_ACCOUNTS_OK=1` `WEAPP_500_ERROR_VISIBLE=1` `WEAPP_500_NOT_NOT_FOUND=1` `WEAPP_500_RETRY_VISIBLE=1` `WEAPP_404_NOT_FOUND=1` `WEAPP_LEGACY_NO_ACCOUNTS_OK=1` `MOBILE_EXISTING_REGRESSION=1` `R2_MOBILE_RENDER_EXIT=0` | 12 个 token 取断言列值 | 500 态出现「订单不存在」；500 态无「重试」或点击不重试；404 态不显示「订单不存在」；历史无账户 200 态崩溃/显示错误态；既有 3584/3747 回归失败；任一 token 非期望值 | dev |
| R3 | `bash scripts/verify-3756.sh r3` | `docs/evidence/3756/R3-pc-detail-error-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_500_ERROR_VISIBLE=1` `PC_500_NOT_NOT_FOUND=1` `PC_500_RETRY_VISIBLE=1` `PC_404_NOT_FOUND=1` `PC_LEGACY_NO_ACCOUNTS_OK=1` `PC_UI_NO_JS_ERRORS=1` `R3_PC_RENDER_EXIT=0` | 7 个 token 取断言列值 | 500 态显示 `订单不存在或无权查看`；500 态缺「重试」；404 态不显示不存在；历史无账户 200 态崩溃/错误态；JS runtime error；Chromium 缺失被当 PASS；任一 token 非期望值 | dev |
| R4 | `bash scripts/verify-3756.sh r4` | `docs/evidence/3756/R4-frontend-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_NO_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0` | 9 个 token 取断言列值 | ESLint error/no-undef>0；H5/weapp/PC 构建非 0；wxml 原生 HTML 计数>0；任一 token 非期望值 | dev |
| R5 | `bash scripts/verify-3756.sh r5` | `docs/evidence/3756/R5-docs-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_HISTORICAL_FALLBACK=1` `DOC_API_FAIL_CLOSED=1` `DOC_UI_MOBILE_ERROR_STATE=1` `DOC_UI_PC_ERROR_STATE=1` `R5_DOCS_EXIT=0` | 5 个 token 取断言列值 | api.md 缺历史缺账户只读降级或 fail-closed 说明；ui.md 缺移动端/PC 错误态说明；任一 token 非 1 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3756 正文（现象/根因方向/验收建议）；② 后端响应装配真值：`backend/handlers/order.go:405-449`（`buildFeeDetail` 历史回填分支）与 `:872-877`（`GetOrder` 错误处理）；③ 结算守恒真值：`backend/services/settlement_refund_spec.go:90-210`（`ComputeRefundSpec` 限额/守恒 fail-closed，报错串 `total refund %d exceeds total paid %d`）与 `backend/handlers/user_settlement.go:658-705,1182-1200`；④ 历史落库形状真值：`backend/handlers/user_settlement.go:1485-1495`（`paid_block`/`payable_block`/`net_block` 三段持久化）；⑤ 前端展示降级真值：`frontend-mobile/src/utils/settlementPresentation.mjs:74-76`、`frontend-pc/src/utils/settlementPresentation.js:110-112` 与三个 `OrderDetail` 页面 `hasAccounts` 守卫；⑥ 错误解析真值：`frontend-pc/src/services/errorMessages.js` / `frontend-mobile/src/services/errorMessages.js` 的 `resolveErrorMessage`（50000 固定中文用户文案透传）；⑦ 既有测试真值：§0 F7；⑧ 文档真值：`docs/spec/api/api.md:3961-4045`、`docs/spec/ui/ui.md:1505-1545,4697-4700`。
- **差异核对**：`git fetch origin --prune`；baseline `origin/develop`=`0e80b5bdd`；`git grep -n "buildFeeDetail("` 仅 `order.go` 定义与 `GetOrder` 调用两处；`git grep -n "func computeSettlement\|func ComputeRefundSpec"` 唯一计算入口；三个 OrderDetail 页面为仅有的订单详情前端入口（H5/weapp/PC）；若 `/work` 发现基线已漂移或同文件存在冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule；本单不新增/不改后端路由，沿用既有端点）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders/:id` | `backend/main.go`（`orders.GET("/:id", GetOrder)`）；`handlers.GetOrder` | 历史缺 accounts 回填失败时返回 200 + 历史三段；前端按 404/非 404 区分错误态 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3756/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`），未运行 Go 测试/编译、Node/vitest/eslint/build/全量 pre-ready、未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点执行。盲区：jsdom 不执行微信真机渲染引擎，但可验证 Taro 组件树/文本/事件，weapp 原生 HTML 由 R4 `build:weapp` + wxml 探针兜底；PC 无 jsdom，R3 使用 headless Chromium + `--dump-dom` 读取真实 DOM 文本与按钮；R1 使用 `testfixtures.SetupTestDB` 真实 PostgreSQL/GORM 夹具；Chromium/Node 22/node_modules 缺失时 runner exit 2 判 FAIL 不静默 SKIP。
- **执行顺序**：先更新 `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md`（Core Update）→ 改 `backend/handlers/order.go` → 改移动端 H5/weapp `OrderDetail.jsx` → 改 PC `OrderDetail.jsx` → 新增 Go 测试/移动端 page-smoke/PC UI 脚本/`scripts/verify-3756.sh` → fix commit 后干净 worktree 运行 `bash scripts/verify-3756.sh all` → 生成 `docs/evidence/3756/plan.md`（本轮已写）/`evidence.json`/`pre-ready-3756.json`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 历史回填失败策略：**只读降级**——仅在 `buildFeeDetail` 历史 persisted breakdown（有 `paid_block`）缺 accounts 的展示回填分支捕获 `computeSettlement` 错误，记录日志并返回历史 `paid_block`/`payable_block`/`net_block`（省略缺账户键），不 500；不改历史 DB 数据、不做数据修复/回填迁移 | Architect（Issue 验收建议 + F1/F3/F4） | 已锁定：R1 `HIST_LEGACY_HTTP_200=1` `HIST_LEGACY_BLOCKS_KEPT=1` `HIST_LEGACY_ACCOUNTS_OMITTED=1`；R2/R3 历史无账户 200 正常渲染 | 若无历史 `paid_block` 的旧格式订单仍 500，按 `root_cause: plan_gap` 回 Architect 另评范围，不静默扩大 |
| D2 fail-closed 守恒校验不放宽：`ComputeRefundSpec` / `SettlementCalculator` / `computeSettlement*` 零改动；未结算/非历史 `buildFeeDetail` 分支仍返回 error 由 `GetOrder` 500；结算执行/预览/定损/退款路径保持 fail-closed | Architect（Issue 验收建议 + F2） | 已锁定：R1 `HIST_LEGACY_CONSERVATION_FAIL_CLOSED=1` `HIST_UNSETTLED_FAIL_CLOSED=1` + 既有 `TestSettlementFailClosed3583` 回归 | 若实施中需要改计算层 → 直接 REJECT/回 Architect，不静默放宽 |
| D3 历史回填成功路径保留：先尝试 `computeSettlement` 成功则补全三账户（#3709 既有行为）；仅失败时降级 | Architect（F3 + #3709 既有契约） | 已锁定：R1 `HIST_LEGACY_BACKFILL_OK=1` | 成功路径被删或回填数值变化 → R1 FAIL |
| D4 前端错误语义契约：仅 HTTP 404 或业务码 `40400` 显示「订单不存在」/「订单不存在或无权查看」；其它非 200/网络错误显示可重试错误文案（移动端 `resolveErrorMessage`、PC `userFacingErrorMessage`）+「重试」按钮；重试重新发起 GET `/api/orders/:id`；错误态不得再落到不存在态 | Architect（Issue 验收建议 + F5/F6 + ui.md §3.33 既有 404 口径） | 已锁定：R2 10 个移动端 token + R3 6 个 PC token | 任一平台把 500 显示为不存在或缺重试 → 对应行 FAIL |
| D5 历史无账户前端渲染：`fee_detail` 缺 `points_account`/`cash_account`/`payable_account` 时按既有 `hasSettlementAccounts=false` 深降级渲染 `paid_block`/`payable_block`，不修改共享展示契约模块、不做前端补算 | Architect（F4 + #3747 D11 既有契约） | 已锁定：R2 `H5_LEGACY_NO_ACCOUNTS_OK=1` `WEAPP_LEGACY_NO_ACCOUNTS_OK=1`；R3 `PC_LEGACY_NO_ACCOUNTS_OK=1` | 任一端崩溃或显示错误态 → FAIL |
| D6 证据形态：R1 为 Go 路由级集成测试；R2/R3 为真实 DOM render（`evidence_type: render`，R2 vitest jsdom H5+weapp，R3 esbuild+headless Chromium PC）；R4/R5 为 static 退出码/文档断言不声称 UI 行为 | Architect（verification-matrix §2.1 + 既有 #3746/#3747 模式） | 已锁定：Evidence Types 表与各 R 行 token 集合；Chromium/Node 22 缺失 exit 2 | 无 |
| D7 Core Docs：`docs/spec/api/api.md` §6.5 与 `docs/spec/ui/ui.md` §2.11/§3.33 先文档后代码；其余核心文档无冲突不改 | Architect（core-doc 只读核对） | 已锁定：R5 静态 grep 断言 4 项文档口径；`api-endpoint-check --check` `UNKNOWN=0` | 阻塞实现；文档缺口径即 R5 FAIL |
| D8 检查模块/标签：`WARN:CHECK_UNKNOWN_TAG status:todo` 为流程标签；selector 返回 5 模块（baseline 3 + `frontend-diag` + `enum-validation`）；`checks_applied` 按此写入；drop 模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；不新增枚举值；analyze 保持 light 只读 | Architect | 已登记；无未知业务标签阻塞 | 无 |
| D9 验证范围：R1 后端定向路由测试 + `go build ./...` + 编译冒烟 + 既有定向回归；R2 移动端定向 vitest 新用例 + 既有 OrderDetail page-smoke 回归；R3 PC 真实 DOM 三态；R4 两端 ESLint + fresh build:h5/weapp/PC + wxml 探针；R5 文档静态；不跑全量 `go test ./...` 实效测试 / 全量 `npm run smoke` / 全量 pre-ready 作为行级命令 | Architect（#70 验证层级 + #2651 吞吐规则） | 已锁定：R1–R5 token 集合与命令；全量回归由批次 gate 承担 | 无 |

## Out of Scope

- 不进行历史数据修复/回填/DB 迁移，不改写任何 `settlements` / `orders` / 迁移文件；不关闭/waived 历史补缴记录；不改历史订单状态机。
- 不放宽 `ComputeRefundSpec`、`SettlementCalculator`、`computeSettlementWithDamageOverride`、`deriveRefundSpecInput` 的任何校验或公式；不改 `GetOrder` 可见性/金额/日志/协议/修改金额/支付/退款/通知等其它字段或逻辑；不新增端点/路由/权限。
- 不改 `frontend-mobile/src/utils/settlementPresentation.mjs`、`frontend-pc/src/utils/settlementPresentation.js`、`refundDisplay.js` 的展示契约；不改 Payment/ReturnSettlement/MessageDetail/订单列表等其它页面；不新增设计系统或原型代码。
- 不改 `docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md`（无跨端功能差异）。
- 不运行全量 Go 测试实效、全量 `npm run smoke`、全量 pre-ready 作为行级命令（analyze 只读；行级证据只跑定向测试/编译冒烟/真实渲染/ESLint/构建/文档静态检查）；不引入新测试框架/依赖。

*Model: deepseek-v4.1-flash*

