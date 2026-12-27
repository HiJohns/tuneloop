## Accepted Plan (Rev 1)

Issue: #3758 — [Follow-up of #3746] [Bug][PC] 订单管理列表/详情未返回 order_no，业务订单号显示 UUID
Checks-Index: v1
Tags: bug, status:todo

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo" --files "backend/handlers/merchant_order.go,backend/handlers/order.go,backend/handlers/order_no_display_3758_test.go,frontend-pc/src/pages/OrderManagement.jsx,frontend-pc/src/pages/OrderDetail.jsx,frontend-pc/tests/orderNoDisplay-3758.test.mjs,scripts/verify-3758-ui.mjs,scripts/verify-3758.sh,docs/spec/api/api.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`（流程/元数据标签，登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=contract-check.md,external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,db-migration-check.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,multi-node-collaboration.md`（未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED <module>`：`frontend-diag` 无 JS 运行时错误/白屏诉求，根因已由源码定位；`api-path-check` 本单不新增端点/不改路由，仅补既有响应字段；其余未选模块不触发）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `eslint` / `make` / 全量 pre-ready、未创建 worktree。运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **核心文档一致性（`[Core Update Required]`）**：已读 `AGENTS.md` → `## Core Documents`；`docs/spec/api/api.md` §6.5 已列 `GET /api/orders/:id` 响应但未含 `order_no`，员工订单列表仅在 #1791 T3 附注提到 `/api/merchant/orders` 且未列 `order_no`；按本单为既有响应追加只读 `order_no` 的事实先同步该文档，再改后端代码。`docs/spec/features.md`、`docs/spec/ui/ui.md`（§3.33 已写明详情使用 `order_no || id`）、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md` 无新增差异不改。

## 0. 现状核对（只读，baseline `origin/develop` @ `0e80b5bdd`）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | `ListMerchantOrders` 的自定义响应结构 `OrderItem` 只有 `id` 等字段，没有 `order_no`；循环构造 `OrderItem` 时只写入 `o.ID` 未写入 `o.OrderNo` | `backend/handlers/merchant_order.go:71-89,123-131` | `GET /api/merchant/orders` 列表项缺失 `order_no`，PC 列表只能用 `id` 前 8 位回退显示 UUID（`e50289f6...`） |
| F2 | `GetOrder` 组装 `orderData` map 时包含 `id`、`tenant_id`、`user_id` 等字段，但未包含 `order_no` | `backend/handlers/order.go:811-859` | `GET /api/orders/:id` 详情响应缺失 `order_no`，PC 详情标题与「订单号」字段显示 UUID |
| F3 | `models.Order` 已有持久化字段 `OrderNo string`（`gorm:"type:varchar(24)" json:"order_no"`），下单由 `createOrderWithNo` 生成 `YL<YYYYMMDD>-<NNN>`；历史订单允许空串（#1981 部分唯一索引） | `backend/models/models.go:261`；`backend/handlers/order_no.go:19,31-49` | 本单只读透传既有字段，不改模型/迁移/生成逻辑 |
| F4 | PC 订单管理列表订单号列渲染 `{r.order_no \|\| (id ? id.slice(0, 8) + '...' : '-')}`；链接跳转使用 `id` | `frontend-pc/src/pages/OrderManagement.jsx:93-99` | 后端返回 `order_no` 后自动优先显示业务号；无业务号的历史订单回退 UUID 前 8 位；无需改前端产品代码 |
| F5 | PC 订单详情标题与「订单号」字段渲染 `order.order_no \|\| order.id \|\| id`（标题与 Descriptions 两处） | `frontend-pc/src/pages/OrderDetail.jsx:404,409` | 后端返回 `order_no` 后两处自动优先显示业务号；无业务号的历史订单回退完整 UUID；无需改前端产品代码 |
| F6 | `GetOrders`（顾客/员工通用订单列表）返回 `orderList{models.Order}`，已随模型 JSON 自带 `order_no`；本单不涉及 | `backend/handlers/order.go:143-150` | 无需改动，回归不触碰 |
| F7 | 接口文档 §6.5 `GET /api/orders/:id` 响应示例未列 `order_no`；`/api/merchant/orders` 仅在「订单接口买家核身状态」处提到每项 `user_id_verify_status`，未列 `order_no` | `docs/spec/api/api.md:3963-3998,6416-6417` | 需 Core Update 同步既有响应新增的只读 `order_no` 字段 |
| F8 | 既有测试盲区：`merchant_order_test.go` 只断言日期过滤与数量；`order_detail_scope_3515_test.go` 断言可见性与 additonal 字段但未断言 `order_no`；PC `orderDetail-3515.test.mjs` 未断言订单号展示回退；`verify-3746-ui.mjs` 的 fixture 带 `order_no` 但未断言列表/详情订单号列 | `backend/handlers/merchant_order_test.go:21-200`；`backend/handlers/order_detail_scope_3515_test.go:130-190`；`frontend-pc/tests/orderDetail-3515.test.mjs:80-150`；`scripts/verify-3746-ui.mjs:137-142` | 补后端接口字段测试与 PC 真实 DOM 展示/回退断言，防止缺字段回归 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| `GET /api/merchant/orders` 返回 `order_no` | `backend/handlers/merchant_order.go` 的 `OrderItem` 增加 `OrderNo string \`json:"order_no"\``；循环内 `item.OrderNo = o.OrderNo`（空串原样输出，不用 UUID 填充） |
| `GET /api/orders/:id` 返回 `order_no` | `backend/handlers/order.go` 的 `orderData` map 增加 `"order_no": order.OrderNo`（空串原样输出） |
| PC 列表/详情优先显示 `YL...` 业务订单号，UUID 仅在无业务号时回退 | 既有 `OrderManagement.jsx:96` 与 `OrderDetail.jsx:404,409` 已实现 `order_no \|\| id` 回退；不改前端产品代码，仅用 R2 真实 DOM 渲染 + R3 源码接线守卫锁定回退顺序 |
| 补接口字段与页面展示测试 | 新增 `backend/handlers/order_no_display_3758_test.go`（列表/详情有业务号与历史空号两态 + 负例）；新增 `frontend-pc/tests/orderNoDisplay-3758.test.mjs`（源码接线 + 变异负例 + 既有回归）；新增 `scripts/verify-3758-ui.mjs`（esbuild + headless Chromium 渲染列表/详情）与 `scripts/verify-3758.sh` 统一证据 runner |
| 不改变订单/仓库既有语义 | 仅追加只读响应字段；不改 `GET /api/orders/:id` 可见性谓词、不改 `ListMerchantOrders` 过滤/分页/排序、不改模型/迁移/前端展示文案/跳转路径；同步 `docs/spec/api/api.md` 既有响应字段说明 |

## Core Update（[Core Update Required]，先文档后代码）

| 文档 | 当前状态（baseline `origin/develop`） | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §6.5 | `GET /api/orders/:id` 响应示例与 Additive 字段说明（#3515 D-9）未列 `order_no` | 在 §6.5 响应示例 `data` 增加只读字段 `order_no`（业务订单号 `YL<YYYYMMDD>-<NNN>`；历史订单/未生成时为空串，不返回 UUID），并补充 #3758 additive 说明：不新增端点、不改既有字段语义 | 响应契约新增字段需与接口文档一致 |
| `docs/spec/api/api.md` 买家核身状态 / 员工订单列表附注（约 `:6416-6417`） | 仅说明 `GET /api/merchant/orders` 每项含 `user_id_verify_status`，未列 `order_no` | 在该附注（或相邻员工订单列表说明）补充 #3758：`GET /api/merchant/orders` 列表项追加只读 `order_no`（空串=历史无业务号；前端回退 UUID），不改变列表过滤/分页/可见范围 | 员工订单列表响应契约需记录 `order_no` |

> 不改 `docs/spec/ui/ui.md`（§3.33 已写「订单号（`order_no || id`）」与 PC 列表回退口径）、`docs/cases/**`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md`（无跨端差异）。

## 1. 实现设计（实现前锁定）

### 1.1 后端列表 `backend/handlers/merchant_order.go`

- 在 `ListMerchantOrders` 内 `type OrderItem struct` 的 `ID` 之后新增：
  `OrderNo string \`json:"order_no"\``。
- 在 `for _, o := range orders` 构造 `item := OrderItem{ ... }` 时增加 `OrderNo: o.OrderNo,`（与 `ID` 同一初始化块）。
- 不改 `log.Printf`、可见范围 `applyOrderVisibilityScope`、过滤参数、分页、用户/核身/乐器查询逻辑；不新增端点/路由。

### 1.2 后端详情 `backend/handlers/order.go`

- 在 `GetOrder` 的 `orderData := map[string]interface{}{ ... }` 中增加 `"order_no": order.OrderNo,`（紧随 `"id": order.ID`）。
- 不改可见性分支（`role == "USER"` 与非 USER 的 `applyOrderVisibilityScope`）、不改 `orderData` 其他字段及金额/结算计算；不新增端点/路由。

### 1.3 PC 展示（只验证，不改产品源码）

- `frontend-pc/src/pages/OrderManagement.jsx:96` 已使用 `r.order_no || (id ? id.slice(0, 8) + '...' : '-')`；R2 真实 DOM 断言有业务号行显示 `YL...` 且不显示 UUID 前 8 位，历史空号行显示 UUID 前 8 位 + `...`。
- `frontend-pc/src/pages/OrderDetail.jsx:404,409` 已使用 `order.order_no || order.id || id`；R2 真实 DOM 断言标题与「订单号」字段均显示 `YL...` 且不出现完整 UUID，历史空号回退完整 UUID。
- 本单不修改这两个 PC 页面文件；如实施时发现展示顺序与上述不符，按 `root_cause: plan_gap` 走 `escalation_router.sh`，不得静默改计划。

### 1.4 测试与证据脚本

1. 新增 `backend/handlers/order_no_display_3758_test.go`（遵守测试夹具契约：`testfixtures.SetupTestDB(t)` / `testutil.SetDB(t, db)`，不 `gorm.Open`/不局部 DDL/不清表）：
   - setup：`gin.SetMode(gin.TestMode)`；`db := testfixtures.SetupTestDB(t)`；`testutil.SetDB(t, db)`；seed tenant/site/staff user/customer user/instrument，并建两条订单：
     - 业务号订单 `id = uuid.NewString()`、`OrderNo = "YL20261222-004"`、`TenantID/OrgID/UserID` 合法、`Status = "reserved"`、`Deposit`/`CashPaid` 按 fail-closed 要求（沿用 #3515 `models.FromYuan(500)` 模式），`testfixtures.SeedOrderParents(t, db, &order)`；
     - 历史订单 `id = uuid.NewString()`、`OrderNo = ""`，其他字段同上。
   - router：`GET /api/merchant/orders` → `ListMerchantOrders`；`GET /api/orders/:id` → `GetOrder`；请求使用 `testutil.TestActor{TenantID: tenantID, OrgID: orgID, UserID: staffSub, Role: "STAFF"}.InjectContext`。
   - `t.Run("ListMerchantOrders", ...)`：GET `/api/merchant/orders?page=1&pageSize=20` 返回 200/20000；按 `id` 找两行；断言业务号行 `row["order_no"] === "YL20261222-004"`、历史行存在 `"order_no"` 键且值为 `""`；负例：历史行 `order_no` 不等于其订单 UUID；业务号行 `order_no` 不等于其 UUID。
   - `t.Run("GetOrder", ...)`：分别 GET 两条订单详情；断言 200/20000、`data["order_no"] === "YL20261222-004"` 与历史 `data["order_no"] === ""` 且键存在；负例：历史详情 `order_no` 不等于订单 `id`；再用顾客 actor（`Role: "USER"`, `UserID: owner.IAMSub`）GET 业务号订单断言同一 `order_no`（只读字段在顾客/员工分支均返回）。
2. 新增 `frontend-pc/tests/orderNoDisplay-3758.test.mjs`（`node --test`，沿用 #3515 / #3428 源码接线模式，因为 PC 无 jsdom/vitest）：
   - 读取 `OrderManagement.jsx` / `OrderDetail.jsx`；`evaluateList` 断言含 `r.order_no` 优先与 `id.slice(0, 8) + '...'` 回退，且链接跳转仍为 `/orders/${id}`；`evaluateDetail` 断言 `order.order_no || order.id || id` 在标题（`title={`）与 `Descriptions.Item label="订单号"` 两处均出现。
   - 变异负例（同一判定函数）：把 `r.order_no ||` 从源码片段删除后 `evaluateList` 必须为 false；把详情两处 `order.order_no ||` 删除后 `evaluateDetail` 必须为 false；证明断言能判红。
   - 输出 token：`LIST_ORDER_NO_FALLBACK_OK=1`、`DETAIL_ORDER_NO_FALLBACK_OK=1`、`NEGATIVE_MUTATION_CAUGHT=1`、`PC_WIRING_TEST_EXIT=0`。
3. 新增 `scripts/verify-3758-ui.mjs`（沿用 `scripts/verify-3746-ui.mjs` 的 esbuild + headless Chromium `--dump-dom` 模式，不新增测试框架；Chromium 缺失 exit 2 `CHROMIUM_NOT_FOUND`）：
   - 真实渲染 `OrderDetail`（`MemoryRouter` + `Routes` + mock fetch 返回订单详情）：fixture A `id="a28d5770-5e7b-46b3-981f-929d7c8486a2"`、`order_no="YL20261223-005"`，含既有 `fee_detail` 最小合法结构；断言页面标题与「订单号」字段显示 `YL20261223-005`，页面文本不含完整 UUID `a28d5770-5e7b-46b3-981f-929d7c8486a2`；fixture B 无 `order_no`（或空串）同 id，断言标题/字段回退显示完整 UUID；无 JS runtime error。
   - 真实渲染 `OrderManagement`（`MemoryRouter` route `/orders`，mock fetch 返回 `/api/merchant/orders` 列表两行）：业务号行 `id="a28d5770-..."` + `order_no="YL20261222-004"`，历史行 `id="e50289f6-1111-4111-8111-111111111111"` + `order_no=""`；断言表格文本含 `YL20261222-004`、含 `e50289f6...`（历史回退），业务号行不出现 `a28d5770...`，无 JS runtime error；输出 tokens（`DETAIL_ORDER_NO_VISIBLE=1` `DETAIL_BUSINESS_UUID_ABSENT=1` `DETAIL_LEGACY_FALLBACK=1` `LIST_ORDER_NO_VISIBLE=1` `LIST_LEGACY_FALLBACK=1` `LIST_BUSINESS_UUID_ABSENT=1` `PC_UI_NO_JS_ERRORS=1` `PC_UI_RENDER_EXIT=0`）。
4. 新增 `scripts/verify-3758.sh`（遵循 #3046）：`source scripts/verify-lib.sh`、`verify_lib_provenance 3758`、`verify_lib_finish 3758`、dirty 排除 `docs/evidence/3758` 与 `tmp`；支持 `r1|r2|r3|r4|r5|all`；重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22 探测（缺失 exit 2，仅用于 PC node/eslint/build 行）。各行：
   - `r1`：`cd backend && heavy go build ./...` + `cd backend && heavy go test ./handlers -run 'TestOrderNoDisplay3758' -count=1` + `cd backend && heavy go test ./... -run '^$' -count=1`（编译冒烟；不跑全量测试）→ `docs/evidence/3758/R1-backend-order-no.txt`，输出 `BACKEND_BUILD_EXIT=0` `BACKEND_TARGETED_TEST_EXIT=0` `BACKEND_COMPILE_SMOKE_EXIT=0` `R1_BACKEND_EXIT=0`。
   - `r2`：`heavy node scripts/verify-3758-ui.mjs` → `docs/evidence/3758/R2-pc-order-no-render.txt`，汇总 8 个 token 并 `PC_UI_RENDER_EXIT=0`。
   - `r3`：Node 22 `cd frontend-pc && heavy node --test tests/orderNoDisplay-3758.test.mjs` + `cd frontend-pc && heavy node --test tests/orderDetail-3515.test.mjs tests/orderAmountEdit-3516.test.mjs tests/settlementPresentation-3746.test.mjs` → `docs/evidence/3758/R3-pc-wiring-regression.txt`，输出 `LIST_ORDER_NO_FALLBACK_OK=1` `DETAIL_ORDER_NO_FALLBACK_OK=1` `NEGATIVE_MUTATION_CAUGHT=1` `PC_WIRING_TEST_EXIT=0` `PC_EXISTING_TESTS_EXIT=0` `R3_PC_TESTS_EXIT=0`。
   - `r4`：Node 22 `cd frontend-pc && heavy ./node_modules/.bin/eslint src/pages/OrderManagement.jsx src/pages/OrderDetail.jsx`（统计 `no-undef=0`）+ `cd frontend-pc && heavy npm run build` → `docs/evidence/3758/R4-pc-lint-build.txt`，输出 `PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0`。
   - `r5`：静态文档检查 `docs/spec/api/api.md` 含 §6.5 `GET /api/orders/:id` 的 `order_no` 字段说明且员工列表附注含 `GET /api/merchant/orders` 的 `order_no` 说明（grep 非交互，无临时产物）→ `docs/evidence/3758/R5-api-doc-order-no.txt`，输出 `API_DOC_DETAIL_ORDER_NO=1` `API_DOC_LIST_ORDER_NO=1` `API_DOC_CHECK_EXIT=0`。
5. `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3758.sh all` 生成 R1–R5 产物、`docs/evidence/3758/evidence.json`（schema v1，`dirty=false`，`commit` = 最新 fix commit，`build` 含短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`）与 `docs/evidence/3758/pre-ready-3758.json`。

### 被翻转的既有断言（语义变更强制清单）

- 无既有断言被翻转：既有 `orderDetail-3515.test.mjs`、`orderAmountEdit-3516.test.mjs`、`settlementPresentation-3746.test.mjs`、`merchant_order_test.go`、`order_detail_scope_3515_test.go` 保持成立（本单只追加只读字段，不改变既有字段/可见性/展示语义）；仅新增本单断言。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| PC 列表订单号列显示 UUID 前 8 位 | 打开 `/orders`，列表行有 `orders.order_no` 但 API 未返回 | `ListMerchantOrders` 自定义 `OrderItem` 未声明/赋值 `OrderNo`，JSON 无法透传 | `merchant_order_test.go` 仅断言日期过滤/条数，未断言列表项 `order_no` 字段；`verify-3746-ui.mjs` 的 fixture 带 `order_no` 但未断言订单号列 | `GetOrder` 详情 `orderData` map 同类漏字段；`GetOrders` 通过嵌入模型已自带字段（无需改） | 后端响应装配层（`merchant_order.go`） | 修复前 R1 `ListMerchantOrders` 断言 `row["order_no"]` 缺失/为 nil 失败；修复后为 `YL20261222-004` | R1 Go 接口字段测试 + R2 真实 DOM 列表渲染持续断言 |
| PC 详情标题与订单号字段显示完整 UUID | 打开 `/orders/:id`，订单有业务号但 API 未返回 | `GetOrder` 的 `orderData` map 漏写 `"order_no"` | `order_detail_scope_3515_test.go` 只断言 `deposit_credit_path` 等 additive 字段，未断言 `order_no` | 同仓其他手写响应 map 若新增字段需核对（本单只涉及 GetOrder） | 后端响应装配层（`order.go`） | 修复前 R1 `GetOrder` 断言 `data["order_no"]` 缺失失败；修复后为 `YL20261223-005` | R1 Go 接口字段测试 + R2 真实 DOM 详情渲染持续断言 |
| 历史订单无业务号时错误填入 UUID | 订单 `order_no` 为空串（#1981 部分唯一索引允许） | 修复若用 `order_no || id` 在响应层填充会破坏「仅在无业务号时回退」且让历史数据看似有业务号 | 既有测试 fixture 未覆盖空 `OrderNo` 响应值 | 列表/详情两个端点均有空号历史订单 | 后端响应层（原样透传空串）+ PC 回退层（既有 `\|\| id`） | 修复后 R1 断言历史行 `order_no == ""` 且 != UUID；R2 断言列表历史行回退 `e50289f6...`、详情历史行回退完整 UUID | R1 负例断言 + R2 负例/DOM 断言防止接口层伪造业务号 |
| PC 列表业务号行仍泄露 UUID | 列表行同时拿到 `id` 与 `order_no`，展示逻辑错误地优先 `id` | 若前端渲染顺序改成 `id \|\| order_no` 或直接渲染 `id` | 既有 PC 测试未锁定订单号展示优先级 | 详情页两处（title + Descriptions 行） | PC 展示层（既有 `order_no` 优先表达式，不改代码） | R3 源码接线断言 + 变异负例（删 `r.order_no \|\|` 判红）证明优先级；R2 真实 DOM 断言业务行不出现 UUID 前缀 | R2 `LIST_BUSINESS_UUID_ABSENT=1` + R3 变异负例持续守卫 |
| PC 详情业务号行仍泄露 UUID | 详情页标题/字段误用 `id` | 若前端表达式顺序错误或只改一处 | 详情两处展示点未同时被既有测试锁定 | 标题行与 Descriptions「订单号」行 | PC 展示层（既有两处 `order.order_no \|\| order.id \|\| id`，不改代码） | R3 断言两处均含 `order_no` 优先；R2 真实 DOM 断言页面不含完整 UUID | R2 `DETAIL_BUSINESS_UUID_ABSENT=1` + R3 两处接线断言 |
| 接口字段缺失导致前端回退 UUID，用户误认为列表/详情是另一笔订单 | 任何调用 `GET /api/merchant/orders` 或 `GET /api/orders/:id` 的 PC 页面 | 前端既有回退掩盖了后端漏字段，使问题只表现为「显示 UUID」而非 500 | 前端单独测试若 mock 自带 `order_no` 会掩盖真实接口缺失；需要后端真接口 + 前端渲染两层证据 | 其他新增响应字段（如 #3515 additive）也应补接口字段测试 | 后端 + 集成测试层 | 修复前 R1 后端测试失败 + R2 若 mock 不返回 order_no 则断言业务号失败；修复后两者同绿 | Evidence Contract 同时要求后端接口断言（R1）与页面真实 DOM（R2），禁止仅用 mock 单层证据 |
| 响应字段名与前端消费不一致（snake_case） | 后端若输出 `OrderNo`/`orderNo` 而非 `order_no` | 手写 map/struct tag 拼写错误 | 既有测试未断言 JSON key 原文 | 列表 struct tag 与详情 map key 两处 | 后端响应层 | R1 直接按 JSON key `order_no` 解码断言；R2 mock 使用真实接口字段名 `order_no` | R1 断言 JSON 反序列化字段；R5 接口文档同步字段名 |
| 文档与接口契约漂移 | 后端新增 `order_no` 后未更新核心接口文档 | `docs/spec/api/api.md` §6.5 示例与员工列表附注未列字段 | 既有测试不检查文档 | `GET /api/orders/:id` 与 `GET /api/merchant/orders` 两处契约 | Core Docs（api.md） | R5 grep 断言文档两处均含 `order_no`/端点说明，缺失则 token=0 | R5 Core Update 文档检查 + plan-lint endpoint 校验 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端 `GET /api/merchant/orders` 与 `GET /api/orders/:id` 返回只读 `order_no`（业务号透传 + 历史空号不伪造 UUID + 编译冒烟） | `backend/handlers/merchant_order.go`、`backend/handlers/order.go`、`backend/handlers/order_no_display_3758_test.go`、`scripts/verify-3758.sh` | `bash scripts/verify-3758.sh r1`（`cd backend && heavy go build ./...` + `go test ./handlers -run 'TestOrderNoDisplay3758' -count=1` + `go test ./... -run '^$' -count=1`） | 业务号订单 `OrderNo="YL20261222-004"` 与历史空号订单 `OrderNo=""` 的列表/详情/顾客路径 | backend HTTP JSON（Go 接口测试） | 列表项与详情 `data` 均含 JSON key `order_no`：业务号订单为 `YL20261222-004`、历史订单为空串且不等于订单 UUID；顾客与员工路径均返回；`go build ./...` 与包编译冒烟 exit 0；tokens `BACKEND_BUILD_EXIT=0` `BACKEND_TARGETED_TEST_EXIT=0` `BACKEND_COMPILE_SMOKE_EXIT=0` `R1_BACKEND_EXIT=0` | `bash scripts/verify-3758.sh r1` → `docs/evidence/3758/R1-backend-order-no.txt` |
| R2 PC 列表/详情真实 DOM 展示：优先业务订单号、UUID 仅无业务号时回退（含负例与无 JS 错误） | `frontend-pc/src/pages/OrderManagement.jsx`、`frontend-pc/src/pages/OrderDetail.jsx`、`scripts/verify-3758-ui.mjs`、`scripts/verify-3758.sh` | `bash scripts/verify-3758.sh r2`（esbuild + headless Chromium 真实 DOM `render(`；`node scripts/verify-3758-ui.mjs`） | OrderDetail fixture：`order_no="YL20261223-005"` 与历史无号；OrderManagement 列表两行：业务号行 `YL20261222-004` + 历史空号行 `e50289f6-...` | PC `/orders` 与 `/orders/:id` 真实 DOM | 真实 DOM render：详情标题与「订单号」字段显示 `YL20261223-005` 且页面不含完整 UUID `a28d5770-...`；历史订单回退完整 UUID；列表业务号行显示 `YL20261222-004` 且不出现 `a28d5770...`；历史行显示 `e50289f6...` 回退；无 JS runtime error；tokens `DETAIL_ORDER_NO_VISIBLE=1` `DETAIL_BUSINESS_UUID_ABSENT=1` `DETAIL_LEGACY_FALLBACK=1` `LIST_ORDER_NO_VISIBLE=1` `LIST_LEGACY_FALLBACK=1` `LIST_BUSINESS_UUID_ABSENT=1` `PC_UI_NO_JS_ERRORS=1` `PC_UI_RENDER_EXIT=0` | `bash scripts/verify-3758.sh r2` → `docs/evidence/3758/R2-pc-order-no-render.txt` |
| R3 PC 订单号展示源码接线守卫（含变异负例）+ 既有 PC 订单详情回归 | `frontend-pc/tests/orderNoDisplay-3758.test.mjs`、`frontend-pc/tests/orderDetail-3515.test.mjs`、`frontend-pc/tests/orderAmountEdit-3516.test.mjs`、`frontend-pc/tests/settlementPresentation-3746.test.mjs`、`scripts/verify-3758.sh` | `bash scripts/verify-3758.sh r3`（Node 22 `node --test` 定向新测试 + 既有回归） | fix commit 后干净工作树；源码接线（`r.order_no \|\| ...`、`order.order_no \|\| order.id \|\| id` 两处）及变异负例 | PC 源码守卫（Node 22 `node --test`，无 UI 行为声称；UI 由 R2 真实 DOM 承担） | 新测试断言列表/详情回退顺序、链接仍用 `id`、变异删除 `order_no` 优先时判红；既有 #3515/#3516/#3746 PC 测试全绿；tokens `LIST_ORDER_NO_FALLBACK_OK=1` `DETAIL_ORDER_NO_FALLBACK_OK=1` `NEGATIVE_MUTATION_CAUGHT=1` `PC_WIRING_TEST_EXIT=0` `PC_EXISTING_TESTS_EXIT=0` `R3_PC_TESTS_EXIT=0` | `bash scripts/verify-3758.sh r3` → `docs/evidence/3758/R3-pc-wiring-regression.txt` |
| R4 PC ESLint（no-undef=0）与 fresh 构建（evidence_type: static；UI 行为由 R2 真实 DOM 承担） | `frontend-pc/src/pages/OrderManagement.jsx`、`frontend-pc/src/pages/OrderDetail.jsx`、`scripts/verify-3758.sh` | `bash scripts/verify-3758.sh r4`（Node 22 ESLint 两页面 + `npm run build`） | fix commit 后干净工作树；Node 22；`frontend-pc/node_modules` 可用 | PC 构建产物 | `PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0` | `bash scripts/verify-3758.sh r4` → `docs/evidence/3758/R4-pc-lint-build.txt` |
| R5 Core Update `docs/spec/api/api.md` 同步既有接口 `order_no` 契约 | `docs/spec/api/api.md`、`scripts/verify-3758.sh` | `bash scripts/verify-3758.sh r5`（静态 grep 检查文档 §6.5 与员工订单列表附注） | fix commit 后干净工作树；文档已先于代码更新 | Core Docs（静态文档证据） | 文档 §6.5 `GET /api/orders/:id` 响应示例/说明含 `order_no`；`GET /api/merchant/orders` 附注含列表项 `order_no`；tokens `API_DOC_DETAIL_ORDER_NO=1` `API_DOC_LIST_ORDER_NO=1` `API_DOC_CHECK_EXIT=0` | `bash scripts/verify-3758.sh r5` → `docs/evidence/3758/R5-api-doc-order-no.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | Go 定向接口测试 + `go build ./...` + 包编译冒烟退出码（无 UI 行为声称） |
| R2 | render | esbuild + headless Chromium 真实 DOM 渲染（PC 列表/详情 `render(` / DOM 文本断言，含负例） |
| R3 | static | Node 22 `node --test` 源码接线断言 + 变异负例 + 既有回归退出码（无 UI 行为声称；UI 由 R2 承担） |
| R4 | static | Node 22 ESLint + fresh `npm run build` 退出码（无 UI 行为声称；UI 由 R2 承担） |
| R5 | static | Core Update 文档静态 grep 检查（无 UI 行为声称） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `testfixtures.SetupTestDB` 种子：租户/网点/员工/顾客/乐器 + 两条订单（业务号 `YL20261222-004`；历史 `OrderNo=""`） | `bash scripts/verify-3758.sh r1`（`GET /api/merchant/orders` → `ListMerchantOrders`；`GET /api/orders/:id` → `GetOrder`） | `docs/evidence/3758/R1-backend-order-no.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_TARGETED_TEST_EXIT=0` `BACKEND_COMPILE_SMOKE_EXIT=0` `R1_BACKEND_EXIT=0`；列表与详情均按 JSON key `order_no` 解码断言；业务号订单值逐字 `YL20261222-004`，历史订单值为空串且键存在 | 列表项缺少 `order_no` 键；详情 `data` 缺少 `order_no` 键；历史订单 `order_no` 被填充为 UUID 或非空；字段输出为 `OrderNo`/`orderNo` 其他命名；编译或定向测试失败 → 对应 token 非 0 |
| R2 | OrderDetail：业务号 `order_no=YL20261223-005` / `id=a28d5770-5e7b-46b3-981f-929d7c8486a2` 与历史空号同 id；OrderManagement 列表：业务号行 `YL20261222-004`、历史空号行 `id=e50289f6-1111-4111-8111-111111111111` | `bash scripts/verify-3758.sh r2`（esbuild + headless Chromium 真实 DOM 渲染 `OrderDetail` 与 `OrderManagement`，`--dump-dom` 读取文本与 testid） | `docs/evidence/3758/R2-pc-order-no-render.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`DETAIL_ORDER_NO_VISIBLE=1` `DETAIL_BUSINESS_UUID_ABSENT=1` `DETAIL_LEGACY_FALLBACK=1` `LIST_ORDER_NO_VISIBLE=1` `LIST_LEGACY_FALLBACK=1` `LIST_BUSINESS_UUID_ABSENT=1` `PC_UI_NO_JS_ERRORS=1` `PC_UI_RENDER_EXIT=0`；业务行/详情文本含 `YL...`，不含 UUID；历史行回退显示 UUID（列表前 8 位 + `...`，详情完整 UUID） | 页面仍显示业务订单的 UUID（列表 `a28d5770...` 或详情完整 UUID）；业务号未显示；历史订单空白/显示 `-` 而非 UUID 回退；出现 JS runtime error → 对应 token=0 |
| R3 | fix commit 后干净工作树；`OrderManagement.jsx` / `OrderDetail.jsx` 当前源码；变异负例片段（删除 `r.order_no \|\|` / 删除详情 `order.order_no \|\|`）；既有 PC 测试文件 | `bash scripts/verify-3758.sh r3`（Node 22 `node --test tests/orderNoDisplay-3758.test.mjs` + 既有 3 文件回归） | `docs/evidence/3758/R3-pc-wiring-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LIST_ORDER_NO_FALLBACK_OK=1` `DETAIL_ORDER_NO_FALLBACK_OK=1` `NEGATIVE_MUTATION_CAUGHT=1` `PC_WIRING_TEST_EXIT=0` `PC_EXISTING_TESTS_EXIT=0` `R3_PC_TESTS_EXIT=0` | `r.order_no` 优先或 `id.slice(0, 8) + '...'` 回退缺失；详情两处任一处缺 `order_no` 优先；变异负例未被判红；既有 #3515/#3516/#3746 PC 测试失败 → 对应 token 非 0 |
| R4 | fix commit 后干净工作树；Node 22；PC 两页面源文件；清空/重建 `frontend-pc/dist` fresh 构建 | `bash scripts/verify-3758.sh r4`（Node 22 ESLint + `npm run build`） | `docs/evidence/3758/R4-pc-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0` | ESLint 存在 error/no-undef；`npm run build` exit 非 0；任一 token 反向 |
| R5 | fix commit 后干净工作树；更新后的 `docs/spec/api/api.md` | `bash scripts/verify-3758.sh r5`（静态 grep 断言文档字段与附注） | `docs/evidence/3758/R5-api-doc-order-no.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`API_DOC_DETAIL_ORDER_NO=1` `API_DOC_LIST_ORDER_NO=1` `API_DOC_CHECK_EXIT=0` | `docs/spec/api/api.md` §6.5 未含 `order_no` 字段说明或员工列表附注未含 `GET /api/merchant/orders` 的 `order_no` 说明；任一 token 非 1 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3758`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 4 token；R2 8 token；R3 6 token；R4 4 token；R5 3 token（与 Evidence Contract 逐字一致）。
- title/section order：列表订单号列业务号行逐字显示 `YL20261222-004`，详情标题与「订单号」字段逐字显示 `YL20261223-005`；历史订单仅在 `order_no` 为空时回退 UUID。
- language：接口字段名统一 `order_no`（snake_case），用户面仍显示既有业务号文本，不新增文案/不引入新 i18n key。
- derived values：后端只透传 `orders.order_no`，不在响应层用 `id` 补值；前端仅做 `order_no || id` 回退，不推算新编号。
- provenance：全部产物由 fix commit 之后干净工作树生成（dirty 仅统计 tracked 产品文件，排除 `docs/evidence/3758` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3758/R1-backend-order-no.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3758/R2-pc-order-no-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3758/R3-pc-wiring-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3758/R4-pc-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3758/R5-api-doc-order-no.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3758.sh r1` | `docs/evidence/3758/R1-backend-order-no.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_TARGETED_TEST_EXIT=0` `BACKEND_COMPILE_SMOKE_EXIT=0` `R1_BACKEND_EXIT=0` | 4 个 token 取断言列值 | 列表/详情缺 `order_no` 键；历史订单 `order_no` 被填 UUID/非空；字段命名非 `order_no`；编译或定向测试失败；任一 token 非 0 | dev |
| R2 | `bash scripts/verify-3758.sh r2` | `docs/evidence/3758/R2-pc-order-no-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DETAIL_ORDER_NO_VISIBLE=1` `DETAIL_BUSINESS_UUID_ABSENT=1` `DETAIL_LEGACY_FALLBACK=1` `LIST_ORDER_NO_VISIBLE=1` `LIST_LEGACY_FALLBACK=1` `LIST_BUSINESS_UUID_ABSENT=1` `PC_UI_NO_JS_ERRORS=1` `PC_UI_RENDER_EXIT=0` | 8 个 token 取断言列值 | 列表/详情业务行显示 UUID；未显示 `YL...`；历史订单未回退 UUID；出现 JS runtime error；任一 token 反向 | dev |
| R3 | `bash scripts/verify-3758.sh r3` | `docs/evidence/3758/R3-pc-wiring-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LIST_ORDER_NO_FALLBACK_OK=1` `DETAIL_ORDER_NO_FALLBACK_OK=1` `NEGATIVE_MUTATION_CAUGHT=1` `PC_WIRING_TEST_EXIT=0` `PC_EXISTING_TESTS_EXIT=0` `R3_PC_TESTS_EXIT=0` | 6 个 token 取断言列值 | 源码接线缺失或顺序反转；变异负例未被捕获；既有 #3515/#3516/#3746 PC 测试失败；任一 token 非期望值 | dev |
| R4 | `bash scripts/verify-3758.sh r4` | `docs/evidence/3758/R4-pc-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0` | 4 个 token 取断言列值 | ESLint error 或 no-undef>0；`npm run build` 非 0；任一 token 反向 | dev |
| R5 | `bash scripts/verify-3758.sh r5` | `docs/evidence/3758/R5-api-doc-order-no.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`API_DOC_DETAIL_ORDER_NO=1` `API_DOC_LIST_ORDER_NO=1` `API_DOC_CHECK_EXIT=0` | 3 个 token 取断言列值 | `docs/spec/api/api.md` 缺 §6.5 `order_no` 或员工列表 `order_no` 附注；任一 token 非 1 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3758 正文（现象/原因/验收建议：`GET /api/merchant/orders` 与 `GET /api/orders/:id` 返回 `order_no`；PC 列表/详情优先业务号回退 UUID；补接口字段与页面展示测试）；② 模型与既有生成真值：`backend/models/models.go:261`（`OrderNo`）、`backend/handlers/order_no.go`（`YL<YYYYMMDD>-<NNN>`，历史空串 #1981）；③ 现有响应装配真值：`backend/handlers/merchant_order.go:71-131`（缺字段）、`backend/handlers/order.go:811-859`（缺字段）；④ PC 展示真值：`frontend-pc/src/pages/OrderManagement.jsx:93-99`、`frontend-pc/src/pages/OrderDetail.jsx:404,409`（已实现 `order_no` 优先回退）；⑤ 接口文档真值：`docs/spec/api/api.md:3963-3998,6416-6417`；⑥ 既有测试真值：#F8。
- **差异核对**：`git fetch origin --prune`；baseline `origin/develop`=`0e80b5bdd`；`git grep -n "func ListMerchantOrders\|func GetOrder"` 仅 `merchant_order.go` / `order.go` 两处；`git grep -n "order_no" frontend-pc/src` 确认 PC 仅 OrderManagement/OrderDetail（及 Warehouse/Agreement 等其他页面消费各自接口）无需改动；若 `/work` 发现基线已漂移或同文件存在冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule；本单不新增/不改后端路由，仅向既有响应追加只读字段）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/merchant/orders` | `backend/main.go:458`；`handlers.ListMerchantOrders` | 列表项追加只读 `order_no`（`OrderItem` 结构字段 + 循环赋值） |
| `GET /api/orders/:id` | `backend/main.go:785`；`handlers.GetOrder` | 详情 `data` 追加只读 `order_no`（`orderData` map） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3758/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`），未运行 Go 测试/编译、Node/vitest/eslint/build/全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点执行。盲区：PC 无 jsdom，R2 使用 headless Chromium + `--dump-dom` 读取真实 DOM 文本；R3 源码静态守卫仅锁定接线，不替代 R2；R1 接口测试使用 `testfixtures.SetupTestDB` 真实 GORM/PostgreSQL 夹具；`scripts/verify-3758-ui.mjs` 需 Chromium（`~/.cache/ms-playwright`），缺失 exit 2 不静默 SKIP。
- **执行顺序**：先更新 `docs/spec/api/api.md`（Core Update）→ 修改 `backend/handlers/merchant_order.go` 与 `backend/handlers/order.go` → 新增 Go 测试/PC 测试/UI 渲染脚本/runner → fix commit 后干净 worktree 运行 `bash scripts/verify-3758.sh all` → 生成 `docs/evidence/3758/plan.md`（本轮已写）/`evidence.json`/`pre-ready-3758.json`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 字段口径：两接口均返回既有 `orders.order_no` 原值；历史订单/未生成时为 `""`，响应层禁止用 `id` 填充；前端仅在 `order_no` 为空时回退 UUID（既有表达式保持） | Architect（Issue 验收建议 + 模型 #1965/#1981 既有语义） | 已锁定：R1 断言业务号/空号两态与负例；R2 断言列表/详情回退；R3 锁定源码顺序 | 无；响应层伪造业务号或前端优先 UUID 即 FAIL |
| D2 范围：只改后端两处响应装配 + Core Update `docs/spec/api/api.md` + 测试/证据脚本；不改 PC 产品源码（两页面已正确）、不改移动端、不改模型/迁移/路由/可见性/金额计算 | Architect（Issue 最小范围 + §0 F4/F5 现状） | 已锁定：Out of Scope 列出；Files allowlist 含只读目标文件；R3/R4 回归通过 | 若实施发现前端展示与现状不符 → `plan_gap` 回 Architect，不静默扩张 |
| D3 接口向后兼容：仅追加只读字段 `order_no`，不改既有 JSON 字段名/类型/状态码/错误码；`GET /api/orders/:id` 顾客与员工分支返回同字段；不改变可见性谓词 | Architect（既有 #3515 additive 约定） | 已锁定：R1 断言顾客与员工路径均返回 `order_no`；既有 #3515/#3516 测试回归全绿 | 无 |
| D4 PC 证据形态：R2 为真实 DOM render（headless Chromium），R3/R4/R5 为 static 命令退出码不声称 UI 行为（UI 由 R2 承担）；PC 无 jsdom 不新增框架；`verify-3758-ui.mjs` Chromium 缺失 exit 2 不跳过 | Architect（verification-matrix §2.1 + #3746 既有模式） | 已锁定：Evidence Types 标注 static；Decision Lock 本行记录豁免 | 无 |
| D5 Core Docs：`docs/spec/api/api.md` §6.5 与员工订单列表附注同步 `order_no`（先文档后代码）；`docs/spec/ui/ui.md` §3.33 已含 `order_no \|\| id` 不改；其余核心文档无冲突不改 | Architect（core-doc 只读核对） | 已锁定：R5 静态 grep 断言两处文档；`api-endpoint-check --check` `UNKNOWN=0` | 阻塞实现；文档缺字段即 R5 FAIL |
| D6 检查模块/标签：`WARN:CHECK_UNKNOWN_TAG status:todo` 为流程标签；selector 返回 5 模块（baseline 3 + `frontend-diag` + `api-path-check`）；`checks_applied` 按此写入；drop 模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 保持 light 只读 | Architect | 已登记；无未知业务标签阻塞 | 无 |
| D7 验证范围：R1 后端定向测试 + `go build ./...` + 包编译冒烟；R2 PC 真实 DOM 渲染；R3 PC 源码接线 + 既有回归；R4 ESLint + fresh build；R5 文档静态；不跑全量 `go test ./...` 实效测试 / 全量 `npm run smoke` / 全量 pre-ready 作为行级命令 | Architect（#70 验证层级 +#2651 吞吐规则） | 已锁定：R1–R5 token 集合与命令；全量回归由批次 gate 承担 | 无 |

## Out of Scope

- 不改 `frontend-pc/src/pages/OrderManagement.jsx`、`frontend-pc/src/pages/OrderDetail.jsx` 产品代码（已有 `order_no` 优先回退；只读验证）；不改 `frontend-mobile/**`（移动端 `GetOrders`/详情已自行消费，且本单仅 PC）。
- 不改 `orders.order_no` 的生成/回填/唯一索引/模型/迁移（#1965/#1981 既有实现）；不为历史订单补生成业务号；不改 `GetOrders`、`GetOrderByInstrumentSN`、`ListTransitOrders`、仓库/协议等其他端点。
- 不改可见性谓词、过滤/分页/排序、金额/结算/用户核身等任何既有字段与计算逻辑；不新增端点/路由/权限。
- 不改 `docs/spec/ui/ui.md`、`docs/cases/**`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）及 i18n 字典/inventory（无新增用户文案）。
- 不运行全量 Go 测试实效、全量 `npm run smoke`、全量 pre-ready（analyze 只读；行级证据只跑定向测试/编译冒烟/渲染/ESLint/build/文档静态检查）。
- 不引入新测试框架/依赖/设计系统；不照搬原型。

### Workload

- Size: S
- Basis: 2 个后端产品文件（各 1–2 行追加只读字段）+ 1 份 Core Update 文档 + 1 个 Go 接口测试 + 1 个 PC 源码守卫测试 + 2 个证据脚本（`verify-3758-ui.mjs` / `verify-3758.sh`）+ 5 行证据产物 + 持久 gate；无前端产品改动/无模型迁移/无新端点/无外部依赖
- Confidence: high

### Files（变更文件清单）

实现与 Core Update：

- `backend/handlers/merchant_order.go`
- `backend/handlers/order.go`
- `docs/spec/api/api.md`
- `frontend-pc/src/pages/OrderManagement.jsx`
- `frontend-pc/src/pages/OrderDetail.jsx`

测试与证据 runner：

- `backend/handlers/order_no_display_3758_test.go`
- `frontend-pc/tests/orderNoDisplay-3758.test.mjs`
- `frontend-pc/tests/orderDetail-3515.test.mjs`
- `frontend-pc/tests/orderAmountEdit-3516.test.mjs`
- `frontend-pc/tests/settlementPresentation-3746.test.mjs`
- `scripts/verify-3758-ui.mjs`
- `scripts/verify-3758.sh`

证据与报告：

- `docs/evidence/3758/R1-backend-order-no.txt`
- `docs/evidence/3758/R2-pc-order-no-render.txt`
- `docs/evidence/3758/R3-pc-wiring-regression.txt`
- `docs/evidence/3758/R4-pc-lint-build.txt`
- `docs/evidence/3758/R5-api-doc-order-no.txt`
- `docs/evidence/3758/plan.md`
- `docs/evidence/3758/evidence.json`
- `docs/evidence/3758/pre-ready-3758.json`

*Model: deepseek-v4.1-flash*

