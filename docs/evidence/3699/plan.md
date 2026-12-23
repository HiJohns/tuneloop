## Accepted Plan (Rev 1)

Issue: #3699 — 小程序端员工账户订单管理列表显示不稳定、滑动仅增加少量订单且大量订单不可见
Checks-Index: v1
Tags: bug, code:js, code:go, scope:mobile

> **Architect 现状核对（只读，baseline `origin/main`，不运行任何重命令）**
>
> 1. 缺陷页面唯一命中 `frontend-mobile/src/pages/StaffOrders.jsx`：H5 薄壳 `frontend-mobile/src/pages/staff-orders/index.tsx` 与 weapp 薄壳 `frontend-mobile/src/pages-weapp/staff-orders/index.tsx` 共用该组件；Issue 截图顶部标题「订单管理」、Tab「进行中/已完成」、子筛「全部/未支付/待发货/…」、卡片 `#id + 状态 + 下单日 + 乐器 + 预计天数 + 预期归还日` 与 `StaffOrders.jsx:137-280` 一致。
> 2. 根因 A（主因，直接解释「初始 1 单、滑动增加几个、大量看不到」）：`StaffOrders.jsx:84-100` 请求 `GET /api/warehouse/orders?page=N&pageSize=20` **未带 status**，服务端按全状态分页（`backend/handlers/warehouse.go:99-101` 仅单 status 过滤，默认 `ORDER BY updated_at DESC`），随后前端第 92-94 行用 `MAIN_INCLUDE[mainTab]` 做**客户端二次过滤**。`total` 仍是全状态总数、`hasMore` 用全状态 total 判断；若第 1 页 20 条中仅有 1 条属于「进行中」，页面只剩 1 张卡片、内容高度不足又无法触底加载第 2 页，用户只能靠回弹/滑动触发下一页，每页再过滤掉大部分，最终大量订单永远不出现。与截图第一张仅 1 单、第二张滑动后出现 `#53a11d5a`/`#fc751a3d`/`#27e416ce` 的现象完全一致。
> 3. 根因 B（状态集合遗漏）：`MAIN_INCLUDE.active`（`StaffOrders.jsx:59-62`）缺少真实订单状态 `pending_damage_response` / `damage_appealing` / `deposit_refunding`（后端 `models.OrderStatus*` 与 `STATUS_LABELS` 均存在），这些进行中订单永不出现在任何 Tab；`SUB_FILTERS.completed` 无 `全部` 项（`StaffOrders.jsx:31-35`），进入「已完成」点任一子筛后无法回到全部；`paid` 子筛只传 `status=paid` 漏掉同label的 `pending_shipment`（`STATUS_LABELS` 两者均为「待发货」）。
> 4. 根因 C（请求/分页竞态）：`StaffOrders.jsx:108-112` 两个 `useEffect` 在挂载/切换时重复触发 `fetchOrders`（初始挂载发出 2 次 page=1；切 Tab/筛选且 page>1 时也会双发）；无请求序/取消，旧 Tab 慢响应会覆盖新 Tab 列表；`onScrollToLower`（143-149）用异步 state `loadingMore` 做守卫，连续触底可能重复 `setPage(p=>p+1)` 跳页；`fetchOrders` 失败后 page 已递增但未回退，下一次触底直接请求下一页造成永久漏页；追加无按 id 去重。
> 5. 后端最小扩展裁定：`GET /api/warehouse/orders` 现有 `status` 仅支持单值，无法让服务端按 Tab 过滤并返回正确的 `total`。沿用本仓既有逗号多状态口径（`repair_request.go:43-47`、`repair_service.go:686-688`）扩展 `status` 支持逗号分隔；单值行为不变。排序补 `id DESC` 次键保证同 `updated_at` 下分页稳定。
> 6. Core Document Consistency Scan：`docs/spec/api/api.md` §6.13 原写 `status | string | 订单状态 (...)`，未声明多状态能力；`docs/spec/ui/ui.md` §3.12 未写明进行中/已完成的状态范围与「已完成全部」口径。本单需要同步这两份核心文档，已登记 `## Core Update`（先文档后代码）。

### 1. Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. 需求 = Issue #3699 正文与两张真机截图（员工账户「订单管理」进行中/全部列表显示不稳定、大量订单不可见）；
  2. 当前页面 = `frontend-mobile/src/pages/StaffOrders.jsx:59-112,143-150,210-270`（共用组件，weapp 入口 `frontend-mobile/src/pages-weapp/staff-orders/index.tsx:1-7`）；
  3. 当前接口 = `backend/main.go:737` 注册 `GET /api/warehouse/orders`，handler `backend/handlers/warehouse.go:73-165`：`status` 单值 `Where("status = ?", status)` (99-101)、`total` 由同查询 `Count` (113-114)、`Order("updated_at DESC")` (118)；
  4. 真实状态全集 = `backend/models/models.go:158-172`（reserved/paid/pending_shipment/in_transit/shipped/in_lease/returning/returned/completed/cancelled/deposit_refunding/damage_appealing/pending_damage_response/expired/transferred）；
  5. 同仓多状态先例 = `backend/handlers/repair_request.go:43-47`、`backend/handlers/repair_service.go:686-688`（`strings.Split(statusParam, ",")` + `Where("status IN ?", statuses)`）；
  6. 前端测试基线 = `frontend-mobile/vitest.config.js`（jsdom，`@tarojs/components` → `src/taro-shim.js`，`tests` 包含 `scripts/page-smoke/**/*.test.jsx`）；既有 `frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`（员工订单触底 page=2，必须保持）与 `staff-orders-scrollx-3476.test.jsx`（8 个 active chips + 点击 status=in_lease，必须保持）；
  7. 证据契约 = 本计划 `### Evidence Contract` 是 token 唯一源；runner `scripts/verify-3699.sh` 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3699` 收尾。
- **端点表（Endpoint Table Rule，完整 METHOD /api/...）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/warehouse/orders` | `backend/main.go:737`；`bash scripts/api-endpoint-check.sh --extract` 含该行 | 本单扩展查询参数 `status` 支持逗号分隔多状态；路径、方法、权限组、响应包裹结构不变 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3699/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **差异核对 / 损坏输入拒绝规则**
  1. 切换 Tab 或子筛时，旧请求即使在途也必须被忽略（seq 不匹配丢弃），不得污染新列表（R2 `STAFF_ORDERS_STALE_RACE_LEAK=0`）；
  2. `status` 逗号参数中前导/尾随空格与空片段必须忽略；全空视为无状态过滤（兼容空参数）；单值仍按 `status = ?`；多值按 `status IN ?`；
  3. 页面触底加载失败不得推进页码（下次触底必须重试同一页；R2 `STAFF_ORDERS_LOADMORE_SAME_PAGE_RETRY=1`）；
  4. 追加列表必须按订单 id 去重，禁止重复渲染同一订单（R2 `STAFF_ORDERS_ACTIVE_UNIQUE=45`）；
  5. 无 `status` 参数的请求只会返回混合状态订单（测试桩对无 status/错 status 返回 completed 订单），旧实现因此拿不到进行中订单；新实现必须始终带 `status`（R2 首步即断言 active 全状态 CSV）；
  6. weapp 构建产物 wxml 不得出现原生 HTML 交互/媒体标签（R4 `STAFF_ORDERS_WEAPP_RAW_HTML_COUNT=0`）。
- **Tool Preflight / 盲区**
  1. `bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,frontend,weapp,api" --files "..." --list` 输出：`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`；`WARN:CHECK_UNKNOWN_TAG bug,frontend,weapp,api` 与 `WARN:CHECK_CAP dropped=...` 在 Decision Lock D7 登记，未选中模块不打开、执行内联最小步骤；
  2. `frontend-diag`：Issue 无 JS 运行时错误/白屏/Console 报错，属列表数据/分页逻辑缺陷，不添加 console 诊断；
  3. `api-path-check`：仅沿用既有 `apiFetch(`${baseUrl}/warehouse/orders?...`)` 唯一前缀，不新增双前缀；URL 构造集中在单函数；
  4. jsdom 无布局引擎：R2 通过给 `[data-scroll-y]` 注入 `scrollTop/clientHeight/scrollHeight` 并派发 `scroll` 验证触底请求（与 #3372 既有用例同法），不主张真机滚动手感；weapp 真机由 R4 fresh `build:weapp` + 产物探针兜底；
  5. analyze 阶段只读：仅 `gh` / `git` / `grep` / `sed` / `curl`（读取 Issue 截图）/ `plan-lint` / `contract-tokens` / `api-endpoint-check`；未运行 `go build/test`、`npm build/test`、`make`、全量 pre-ready，未创建 worktree。

### 2. 变更设计（实现前锁定）

**B1 `backend/handlers/warehouse.go`（`ListOrders`，`GET /api/warehouse/orders`）**
- 解析 `status`：`strings.TrimSpace(c.Query("status"))`；非空时 `strings.Split(status, ",")`，逐项 TrimSpace 并丢弃空串：
  - 0 项 → 不加状态条件（等价空参数）；
  - 1 项 → 保留原 `Where("status = ?", statuses[0])`（单状态向后兼容）；
  - ≥2 项 → `Where("status IN ?", statuses)`（同 `repair_request.go` 先例）。
- 状态条件在 `Count(&total)` 与分页 `Offset/Limit/Find` 之前应用，保证 `total` 与列表同口径（前端 `hasMore` 正确）。
- 排序从 `Order("updated_at DESC")` 改为 `Order("updated_at DESC, id DESC")`，保证同 `updated_at` 下分页顺序确定、不重复/不漏项。
- 不改路径、方法、权限组、响应 schema（`{code:20000,data:{list,total,page,pageSize}}`）。
- 验证：R1 后端定向测试。

**B2 `frontend-mobile/src/pages/StaffOrders.jsx`（唯一前端产品源）**
- 状态/筛选单一常量：
  - `TAB_STATUSES.active = ['reserved','paid','pending_shipment','in_transit','shipped','in_lease','expired','returning','pending_damage_response','damage_appealing','deposit_refunding']`（补全 3 个原遗漏的进行中状态）；
  - `TAB_STATUSES.completed = ['returned','completed','cancelled','transferred']`；
  - `SUB_FILTERS.completed` 首位补 `{ key: '', label: '全部' }`（回到全部已完成的唯一入口）；
  - `paid` 子筛声明 `statuses: ['paid','pending_shipment']`（同「待发货」中文标签两状态都查）；其余子筛沿用自身 key；空 key 使用 `TAB_STATUSES[mainTab]`。
  - 移除 `MAIN_INCLUDE` 与客户端二次过滤；查询状态集合与展示集合统一由上述常量产出。
- 请求 URL 统一由 `buildOrdersUrl(mainTab, subFilter, pageNum)` 生成：`${baseUrl}/warehouse/orders?page=${pageNum}&pageSize=20&status=${encodeURIComponent(statuses.join(','))}`（始终带 `status`）。
- 引入 `useRef` 控制并发：`reqSeqRef`（每次重置/首屏自增，旧请求响应按 seq 丢弃）、`pageRef`（当前已成功页码）、`loadingRef`/`loadingMoreRef`（同步守卫）、`hasMoreRef`。
- 合并为一个重置+首屏 effect（deps `[mainTab, subFilter, baseUrl]`）：自增 seq、重置 `pageRef=1/loadingMoreRef=false/hasMore=true/orders=[]`、只发一次 page=1；成功按 seq 写入 `orders` 并 `setHasMore(total > 20)`；失败按 seq 记录 `console.error` 并置 `hasMore=false`；finally 仅当 seq 匹配时清 loading。
- `loadMore`（`onScrollToLower` 调用，不使用 `page` state/第二个 effect）：同步检查 `loadingRef/loadingMoreRef/hasMoreRef` 后请求 `pageRef+1`；成功且 seq 匹配时按 id 去重合并，`pageRef=nextPage`，`setHasMore(nextPage*20 < total)`；失败或非 20000 不推进 `pageRef`，仅清 `loadingMoreRef` 以便下次触底重试同一页；seq 不匹配直接丢弃且不得清当前 loading 状态。
- 订单追加 helper 按 `String(id)` 去重；保留既有卡片渲染/排序/点击跳转/搜索/扫码/BottomNav 逻辑不变。
- 验证：R2 新 render 用例 + R3 既有回归/lint + R4 weapp 构建。

**B3 `backend/handlers/warehouse_test.go`（新增定向用例）**
- 新增 `TestListWarehouseOrdersStatusCSV`（沿用 `testfixtures.SetupTestDB`、`testfixtures.SeedOrderParents`、handler 路由测试模式，禁止局部 DDL/清表）：
  - seed 覆盖 active（paid/pending_shipment/damage_appealing）、completed/cancelled 等状态共 > pageSize 边界；设置相同 `updated_at` 以验证稳定排序；
  - `?status=paid,pending_shipment&page=1&pageSize=1` 与 page=2：只返回这两状态、`total` 等于过滤后总数（不等全量总数）、两页 id 不重复且按 `id DESC`；
  - 含空片段/空格 `?status=%20paid%20,pending_shipment,` 仍正确；
  - 单值 `?status=paid` 保持只返回 paid；
  - 负例：`?status=completed,cancelled` 不得返回 paid/pending_shipment，证明 IN 条件确实过滤而非忽略 status。

**B4 `frontend-mobile/scripts/page-smoke/staff-orders-pagination-3699.test.jsx`（新增 jsdom render 用例）**
- 复用 #3372/#3476 模式：`MemoryRouter` `/staff/orders` 渲染真实 `<StaffOrders />`，默认员工 token，`globalThis.fetch` 桩解析 URL path+query（`URL`/`decodeURIComponent`），记录所有 `/warehouse/orders` 请求；`emit` 输出合同 token。
- 桩语义：
  - active 预期状态集合（与 `TAB_STATUSES.active` 一致）请求：返回 45 条 active 订单（id `ao-0001`..`ao-0045`，状态轮转覆盖全部 active 状态含 `damage_appealing`/`pending_damage_response`/`deposit_refunding`，`total=45`），按 page/pageSize 切片；
  - completed 预期状态集合请求：返回 completed 订单（id `co-0001`..，`total` 匹配）；
  - 无 status 或状态集合不匹配：返回 completed 混合订单（模拟服务端未过滤），用于证明旧实现拿不到 active 列表；
  - page2 可配置 deferred reject/resolve 用于竞态与失败重试。
- 用例与断言（`render(` + `fireEvent` + `waitFor` + `act`）：
  1. **active 全状态筛选+分页+首屏单发**：挂载后断言 page=1 请求恰 1 次（`STAFF_ORDERS_INITIAL_PAGE1_REQUESTS=1`）、URL `status` 集合等于 active 全集合（`STAFF_ORDERS_ACTIVE_STATUS_PARAM=1`）；初始 20 条含 `定损申诉` 卡片（`STAFF_ORDERS_DAMAGE_STATUS_VISIBLE=1`）；触底加载 page2 → 40 条；再触底 page3 → 45 条且 DOM 中 `#ao-xxxx` 去重后恰 45 个（`STAFF_ORDERS_ACTIVE_UNIQUE=45`）。
  2. **completed 全部 chip + 状态集合**：点击「已完成」后等待 completed 请求，横向 chips 首项为「全部」（`STAFF_ORDERS_COMPLETED_ALL_CHIP=1`），其 `status` 集合等于 completed 全集合（`STAFF_ORDERS_COMPLETED_STATUS_PARAM=1`）。
  3. **旧请求竞态不泄漏**：active 触底发 page2 deferred；未返回前切「已完成」并完成 completed 请求；再 resolve 旧 active page2；断言 DOM 仅含 completed 订单、无 `#ao-` 泄漏（`STAFF_ORDERS_STALE_RACE_LEAK=0`）。
  4. **加载失败重试同一页**：active 触底 page2 首次 reject；再次触底必须再次请求 `page=2`（不得请求 page=3），成功追加后包含 page2 订单且无漏页（`STAFF_ORDERS_LOADMORE_SAME_PAGE_RETRY=1`）。
  5. 捕获 `window.error`/unhandledrejection/console.error 为 0（`STAFF_ORDERS_RENDER_ERRORS=0`），runner 输出 `STAFF_ORDERS_RENDER_TEST_EXIT=0`。
- 红绿自证（写入用例注释与 Bug Reflection Matrix）：修复前实现（无 status 参数 + 客户端过滤）在桩下拿不到 active 订单、初始请求 2 次、无 completed 全部 chip、错误后跳 page3、旧请求可覆盖新 Tab，上述断言会失败；修复后全通过。

**B5 `scripts/verify-3699.sh`（新增证据 runner，按 #3046 契约）**
- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3699`（dirty 只统计产品文件，排除 `docs/evidence/3699` 与 `tmp`）；末行 `verify_lib_finish 3699` 对账并输出 `RESULT: PASS|FAIL`；支持 `r1|r2|r3|r4|r5|all`；重命令逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22 探测（Taro v4 不兼容 Node 24），缺失显式判红。
- `r1` → `docs/evidence/3699/R1-backend-status-filter.txt`：`cd backend && go build ./...` + `cd backend && go test ./handlers -run '^TestListWarehouseOrdersStatusCSV$' -count=1 -v`，采集 `BACKEND_BUILD_EXIT=0`、`BACKEND_STATUS_CSV_TEST_EXIT=0`、`BACKEND_STATUS_CSV_TEST_PASS=1`（`--- PASS: TestListWarehouseOrdersStatusCSV`）。
- `r2` → `docs/evidence/3699/R2-frontend-pagination-render.txt`：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/staff-orders-pagination-3699.test.jsx`，采集 B4 全部 token 与 `STAFF_ORDERS_RENDER_TEST_EXIT=0`。
- `r3` → `docs/evidence/3699/R3-regression-lint.txt`：Node 22 ESLint（`src/pages/StaffOrders.jsx` + 新测试文件，要求 `no-undef=0`）+ 既有 `scroll-pagination-3372.test.jsx`、`staff-orders-scrollx-3476.test.jsx` 两个定向 vitest 回归（不跑全量），采集 `STAFF_ORDERS_ESLINT_EXIT=0`、`STAFF_ORDERS_ESLINT_UNDEF=0`、`STAFF_ORDERS_REGRESSION_TESTS=2`、`STAFF_ORDERS_REGRESSION_EXIT=0`。
- `r4` → `docs/evidence/3699/R4-weapp-build.txt`：清空 `frontend-mobile/dist-h5`/`dist-weapp` 后 Node 22 fresh `npm run build:h5` 与 `npm run build:weapp`；断言 `dist-weapp/pages-weapp/staff-orders/index.js` 存在、`dist-weapp/**/*.wxml`（排除 `base.wxml`）原生 HTML 交互/媒体标签命中 0，采集 `STAFF_ORDERS_H5_BUILD_EXIT=0`、`STAFF_ORDERS_WEAPP_BUILD_EXIT=0`、`STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT=1`、`STAFF_ORDERS_WEAPP_RAW_HTML_COUNT=0`。
- `r5` → `docs/evidence/3699/R5-docs-sync.txt`：静态断言 `docs/spec/api/api.md` 含多状态/逗号分隔说明、`docs/spec/ui/ui.md` §3.12 含进行中/已完成状态范围口径、`bash scripts/api-endpoint-check.sh --extract` 含 `GET /api/warehouse/orders`，采集 `DOC_API_STATUS_CSV=1`、`DOC_UI_STAFF_ORDERS_STATUS=1`、`ENDPOINT_WAREHOUSE_ORDERS_REGISTERED=1`。
- 不跑全量 `go test ./...` / `npm run smoke`；产物只写 `docs/evidence/3699/R*.txt`。

**B6 文档同步（Core Update，先文档后代码）**
- 见 `## Core Update`：`docs/spec/api/api.md` §6.13 与 `docs/spec/ui/ui.md` §3.12。

### 3. Core Update

[Core Update Required]（先更新两份核心文档，再实现代码与测试）

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §6.13 `GET /api/warehouse/orders` 查询参数表 | `status` 仅描述为单值订单状态 | 将 `status` 说明更新为：订单状态；支持单个状态或逗号分隔多状态（如 `paid,pending_shipment,damage_appealing`）；状态条件同时作用于 `data.total` 与分页 `data.list`；单值保持兼容；列表按 `updated_at DESC, id DESC` 稳定排序 | 本单扩展接口多状态过滤能力，核心 API 文档必须与实现一致 |
| `docs/spec/ui/ui.md` §3.12 员工订单管理订单列表页 | 只写「状态筛选 Tab：全部 / 待发货 / 运输中 / 租赁中 / 归还验收」，未说明进行中/已完成状态范围与「已完成全部」 | 补充：列表分「进行中」「已完成」两个主 Tab；「进行中·全部」包含 reserved/paid/pending_shipment/in_transit/shipped/in_lease/expired/returning/pending_damage_response/damage_appealing/deposit_refunding；「待发货」同时含 paid 与 pending_shipment；「已完成」含「全部」子筛，范围 returned/completed/cancelled/transferred；分页按服务端过滤后的 `total` 触底加载 | UI 规格需与修复后的列表口径一致，避免后续审计误判状态范围 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端 `GET /api/warehouse/orders` 支持逗号分隔多状态、单值兼容、total 同口径、分页稳定排序 | `backend/handlers/warehouse.go`、`backend/handlers/warehouse_test.go` | `bash scripts/verify-3699.sh r1`（`cd backend && go build ./...` 与 `cd backend && go test ./handlers -run '^TestListWarehouseOrdersStatusCSV$' -count=1 -v`） | 多状态 page1/page2、带空格与空片段、单状态、负例 status=completed,cancelled | Go backend handlers | `BACKEND_BUILD_EXIT=0`、`BACKEND_STATUS_CSV_TEST_EXIT=0`、`BACKEND_STATUS_CSV_TEST_PASS=1`；过滤后只返回目标状态、total 为过滤后数量、两页 id 不重复、负例不返回 paid | `docs/evidence/3699/R1-backend-status-filter.txt` |
| R2 员工订单 active 全状态 CSR 请求 + 分页去重 + 首屏单发 + 已完成全部 chip + 旧请求竞态/失败重试 | `frontend-mobile/src/pages/StaffOrders.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-pagination-3699.test.jsx` | `bash scripts/verify-3699.sh r2`（vitest jsdom 真实 `render(` + `fireEvent` + `waitFor`，路由 `/staff/orders`） | active 默认全部（45 条跨 3 页，含 damage/refund 状态）；切已完成；切 Tab 时旧 page2 延迟返回；page2 首次失败后重试 | H5（jsdom，共用 weapp 源） | `STAFF_ORDERS_ACTIVE_STATUS_PARAM=1`、`STAFF_ORDERS_INITIAL_PAGE1_REQUESTS=1`、`STAFF_ORDERS_DAMAGE_STATUS_VISIBLE=1`、`STAFF_ORDERS_ACTIVE_UNIQUE=45`、`STAFF_ORDERS_COMPLETED_ALL_CHIP=1`、`STAFF_ORDERS_COMPLETED_STATUS_PARAM=1`、`STAFF_ORDERS_STALE_RACE_LEAK=0`、`STAFF_ORDERS_LOADMORE_SAME_PAGE_RETRY=1`、`STAFF_ORDERS_RENDER_ERRORS=0`、`STAFF_ORDERS_RENDER_TEST_EXIT=0` | `docs/evidence/3699/R2-frontend-pagination-render.txt` |
| R3 变更文件 ESLint `no-undef=0` + 既有员工订单 render 回归（#3372 触底分页 + #3476 chips scrollX） | `scripts/verify-3699.sh`、`frontend-mobile/src/pages/StaffOrders.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-pagination-3699.test.jsx`、`frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-scrollx-3476.test.jsx` | `bash scripts/verify-3699.sh r3`（Node 22 ESLint + 2 文件定向 vitest） | fix commit 后干净工作树；既有 2 个 render 用例文件零改动 | H5（jsdom）与源码 lint | `STAFF_ORDERS_ESLINT_EXIT=0`、`STAFF_ORDERS_ESLINT_UNDEF=0`、`STAFF_ORDERS_REGRESSION_TESTS=2`、`STAFF_ORDERS_REGRESSION_EXIT=0` | `docs/evidence/3699/R3-regression-lint.txt` |
| R4 fresh H5 + weapp 构建成功、staff-orders 页面产物存在、weapp wxml 无原生 HTML 交互/媒体标签 | `frontend-mobile/src/pages/StaffOrders.jsx`、`scripts/verify-3699.sh` | `bash scripts/verify-3699.sh r4`（Node 22；清空 dist 后 `npm run build:h5` + `npm run build:weapp`） | 清空 `dist-h5`/`dist-weapp` 后 fresh 构建 | H5 + weapp 构建产物 | `STAFF_ORDERS_H5_BUILD_EXIT=0`、`STAFF_ORDERS_WEAPP_BUILD_EXIT=0`、`STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT=1`、`STAFF_ORDERS_WEAPP_RAW_HTML_COUNT=0` | `docs/evidence/3699/R4-weapp-build.txt` |
| R5 核心文档同步（api.md 多状态口径、ui.md 状态范围）与端点注册表静态断言 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`scripts/verify-3699.sh` | `bash scripts/verify-3699.sh r5`（`grep -F` + `scripts/api-endpoint-check.sh --extract`） | fix commit 后工作树 | docs（Markdown 静态断言）与路由注册表 | `DOC_API_STATUS_CSV=1`、`DOC_UI_STAFF_ORDERS_STATUS=1`、`ENDPOINT_WAREHOUSE_ORDERS_REGISTERED=1` | `docs/evidence/3699/R5-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | 后端 go build + Go 定向测试（含多状态/单值/负例/分页稳定断言） |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor`：状态筛选、分页去重、竞态、失败重试 |
| R3 | render | ESLint + 既有 2 个 jsdom render 回归（#3372 触底分页、#3476 scrollX chips） |
| R4 | static | fresh H5/weapp 构建 + weapp wxml 原生 HTML 静态探针（UI static exemption，Owner 豁免见 D9） |
| R5 | static | 核心文档静态 `grep -F` + 端点注册表校验 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `testfixtures.SetupTestDB` + 多状态订单 seed（paid/pending_shipment/damage_appealing/completed/cancelled，>pageSize，含相同 updated_at） | `cd backend && go test ./handlers -run '^TestListWarehouseOrdersStatusCSV$' -count=1 -v`（包装于 `scripts/verify-3699.sh r1`） | `docs/evidence/3699/R1-backend-status-filter.txt` | exit 0；首行 provenance；`BACKEND_BUILD_EXIT=0`、`BACKEND_STATUS_CSV_TEST_EXIT=0`、`BACKEND_STATUS_CSV_TEST_PASS=1`；page1/page2 只含目标状态且 id 不重复；total=过滤后数量；单值 `status=paid` 仍只返回 paid；首尾空格/空片段不影响 | 多状态被忽略或 total 用全量总数 → 测试断言失败；单值兼容被破坏 → 测试失败；负例 `status=completed,cancelled` 返回 paid → 测试失败；go build 或测试非 0 → 对应 token 非 0 |
| R2 | jsdom + `MemoryRouter /staff/orders` + 默认员工 token + fetch 桩（active 全状态集合返回 45 条 ao-0001..ao-0045 轮转覆盖 11 个 active 状态、total=45；completed 集合返回 co-*；无/错 status 返回 completed 混合订单；page2 可 deferred reject/resolve） | `bash scripts/verify-3699.sh r2`（vitest `staff-orders-pagination-3699.test.jsx`，真实 `render(` + `fireEvent`） | `docs/evidence/3699/R2-frontend-pagination-render.txt` | exit 0；首行 provenance；首屏 page1 请求 1 次；URL status 解码后等于 active 全集合；20→40→45 条且唯一 id 45；含「定损申诉」卡片；已完成 chips 首项「全部」且 status 集合=completed 全集合；竞态后无 `#ao-` 泄漏；page2 失败重试仍请求 page=2；渲染错误 0；全部 B4 token 等于期望值 | 无 status 参数或状态缺项 → `STAFF_ORDERS_ACTIVE_STATUS_PARAM` 为 0 且等待 active 卡片失败；重复首屏请求 → `STAFF_ORDERS_INITIAL_PAGE1_REQUESTS` 为 2；重复/漏项 → `STAFF_ORDERS_ACTIVE_UNIQUE` 非 45；已完成无「全部」→ `STAFF_ORDERS_COMPLETED_ALL_CHIP` 为 0；旧请求泄漏 → `STAFF_ORDERS_STALE_RACE_LEAK` 为 1；失败后跳页 → `STAFF_ORDERS_LOADMORE_SAME_PAGE_RETRY` 为 0；渲染抛错 → `STAFF_ORDERS_RENDER_ERRORS` 非 0 |
| R3 | fix commit 后干净工作树；Node 22；`StaffOrders.jsx` + 新测试文件；既有 `scroll-pagination-3372.test.jsx`、`staff-orders-scrollx-3476.test.jsx` 零改动 | `bash scripts/verify-3699.sh r3`（ESLint + 2 文件定向 vitest） | `docs/evidence/3699/R3-regression-lint.txt` | exit 0；首行 provenance；ESLint exit 0 且 no-undef=0；2 个既有 render 用例文件全绿；全部 token 等于期望值 | ESLint 失败或 no-undef>0 → `ESLINT_EXIT`/`ESLint_UNDEF` 非期望值；既有触底分页或 scrollX 回归失败 → `REGRESSION_EXIT` 非 0；少跑文件 → `REGRESSION_TESTS` 不等于 2 |
| R4 | fix commit 后干净工作树；Node 22；清空 `frontend-mobile/dist-h5` 与 `frontend-mobile/dist-weapp` | `bash scripts/verify-3699.sh r4`（`npm run build:h5` + `npm run build:weapp` + weapp wxml 探针） | `docs/evidence/3699/R4-weapp-build.txt` | exit 0；首行 provenance；两次构建 exit 0；`dist-weapp/pages-weapp/staff-orders/index.js` 存在；wxml（排除 base.wxml）原生 HTML 交互/媒体标签命中 0；全部 token 等于期望值 | 任一构建失败或复用旧 dist → 对应 BUILD_EXIT 非 0 / PAGE_JS_PRESENT 非 1；weapp 页面产物缺失；wxml 命中原生 HTML 标签 → RAW_HTML_COUNT 非 0 |
| R5 | 仓库内 `docs/spec/api/api.md` §6.13、`docs/spec/ui/ui.md` §3.12 与 `scripts/api-endpoint-check.sh --extract` 路由清单 | `bash scripts/verify-3699.sh r5`（`grep -F` + `scripts/api-endpoint-check.sh --extract`） | `docs/evidence/3699/R5-docs-sync.txt` | exit 0；首行 provenance；api.md 含逗号分隔多状态与 total 同口径说明；ui.md 含进行中/已完成状态范围；extract 含 `GET /api/warehouse/orders`；全部 token 等于期望值 | 任一文档未更新/仍是旧单状态描述 → 对应 DOC_* 为 0；路由未注册 → ENDPOINT token 为 0 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3699`，dirty 只统计产品文件，排除 `docs/evidence/3699` 与 `tmp`）；`dirty=true` 无效，必须在 fix commit 之后的干净树重跑。
- **对账**：token 唯一源是本计划 `### Evidence Contract`；runner 由 `verify_lib_finish 3699` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **row count / ID set**：每条产物恰好一条 `RESULT: PASS|FAIL` 尾行，每个合同 token 恰出现一次且值等于期望值；R1 3 个 token、R2 10 个 token、R3 4 个 token、R4 4 个 token、R5 3 个 token。
- **derived values**：`STAFF_ORDERS_ACTIVE_UNIQUE=45` 由 DOM 中 `#ao-xxxx` 唯一集合计数得出；`STAFF_ORDERS_STALE_RACE_LEAK=0` 在旧 active page2 resolve 后检查 `#ao-` 出现数；`STAFF_ORDERS_LOADMORE_SAME_PAGE_RETRY=1` 检查失败后下一次请求 page 仍为 2 且从未出现 page=3；`BACKEND_STATUS_CSV_TEST_PASS=1` 由 `--- PASS: TestListWarehouseOrdersStatusCSV` 行判定。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由批次 gate 承担）。
- **禁止替代证据**：R2 必须真实 `render(` + `fireEvent`，不得用 build 通过/源码 grep 替代；R4 不得复用旧 `dist-weapp`；R1 不得只跑编译不跑定向测试。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3699/R1-backend-status-filter.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3699/R2-frontend-pagination-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3699/R3-regression-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3699/R4-weapp-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3699/R5-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3699/pre-ready-3699.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3699/evidence.json`：`schema_version=1`、`issue=3699`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空且含 baseline 三个模块（`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md`，另含实际读取的 `frontend-diag.md` / `api-path-check.md`）。
evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3699.sh r1` | `docs/evidence/3699/R1-backend-status-filter.txt` | exit 0；首行 provenance；含 `BACKEND_BUILD_EXIT=0`、`BACKEND_STATUS_CSV_TEST_EXIT=0`、`BACKEND_STATUS_CSV_TEST_PASS=1`；末行 `RESULT: PASS` | 3 项 token 全为期望值 | 多状态未过滤/total 非过滤后数量/单值不兼容/负例返回 paid/go build 或测试非 0 → 对应 token 非期望值即 FAIL | dev |
| R2 | `bash scripts/verify-3699.sh r2` | `docs/evidence/3699/R2-frontend-pagination-render.txt` | exit 0；首行 provenance；含 `STAFF_ORDERS_ACTIVE_STATUS_PARAM=1`、`STAFF_ORDERS_INITIAL_PAGE1_REQUESTS=1`、`STAFF_ORDERS_DAMAGE_STATUS_VISIBLE=1`、`STAFF_ORDERS_ACTIVE_UNIQUE=45`、`STAFF_ORDERS_COMPLETED_ALL_CHIP=1`、`STAFF_ORDERS_COMPLETED_STATUS_PARAM=1`、`STAFF_ORDERS_STALE_RACE_LEAK=0`、`STAFF_ORDERS_LOADMORE_SAME_PAGE_RETRY=1`、`STAFF_ORDERS_RENDER_ERRORS=0`、`STAFF_ORDERS_RENDER_TEST_EXIT=0`；末行 `RESULT: PASS` | 10 项 token 全为期望值 | 无 status 或状态缺失/首屏重复请求/分页漏重/无完成全部 chip/竞态泄漏/失败后跳页/渲染错误/vitest 非 0 → 对应 token 非期望值即 FAIL | dev |
| R3 | `bash scripts/verify-3699.sh r3` | `docs/evidence/3699/R3-regression-lint.txt` | exit 0；首行 provenance；含 `STAFF_ORDERS_ESLINT_EXIT=0`、`STAFF_ORDERS_ESLINT_UNDEF=0`、`STAFF_ORDERS_REGRESSION_TESTS=2`、`STAFF_ORDERS_REGRESSION_EXIT=0`；末行 `RESULT: PASS` | 4 项 token 全为期望值 | ESLint 失败或 no-undef>0；既有 #3372/#3476 回归失败或未跑满 2 文件 → 对应 token 非期望值即 FAIL | dev |
| R4 | `bash scripts/verify-3699.sh r4` | `docs/evidence/3699/R4-weapp-build.txt` | exit 0；首行 provenance；含 `STAFF_ORDERS_H5_BUILD_EXIT=0`、`STAFF_ORDERS_WEAPP_BUILD_EXIT=0`、`STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT=1`、`STAFF_ORDERS_WEAPP_RAW_HTML_COUNT=0`；末行 `RESULT: PASS` | 4 项 token 全为期望值 | H5/weapp 构建失败或复用旧 dist；staff-orders 页面 JS 缺失；wxml 含原生 HTML 标签 → 对应 token 非期望值即 FAIL | dev |
| R5 | `bash scripts/verify-3699.sh r5` | `docs/evidence/3699/R5-docs-sync.txt` | exit 0；首行 provenance；含 `DOC_API_STATUS_CSV=1`、`DOC_UI_STAFF_ORDERS_STATUS=1`、`ENDPOINT_WAREHOUSE_ORDERS_REGISTERED=1`；末行 `RESULT: PASS` | 3 项 token 全为期望值 | 任一核心文档未同步/路由未注册 → 对应 token 为 0 即 FAIL | dev |

### Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---------|---------|------------|-----------------|------------------|-----------|-----------|------------|
| 员工订单「进行中·全部」初始仅 1 单 | 打开 `/staff/orders`，默认 active 全部 | 前端不带 status 取全状态分页后客户端过滤；total/hasMore 用全状态总数 | #3372 桩返回 20 条全 paid，未覆盖混合状态 | 同页 completed Tab 过滤；`MyLeases.jsx` 同类客户端过滤（见 Out of Scope） | 前端查询带 Tab 全状态 CSV + 后端支持多状态；移除客户端过滤 | 新测试桩在无 status 时只返回 completed 混合单，旧实现等待 active 卡片会失败；修复后 `ACTIVE_STATUS_PARAM=1` 且 45 条可见 | 计划与回归断言明确 status 参数集合；UI 文档记录状态范围 |
| 滑动一下只增加几个订单，仍不完整 | 内容高度不足时反复触底/回弹 | 过滤后短页 + `hasMore` 与过滤集合不一致，滚动触发链不稳定 | 既有用例每页 20 条全可见，未覆盖短页 | completed Tab；任一客户端过滤分页列表 | 服务端过滤使每页满 20 条，hasMore 用过滤后 total | R2 验证 20→40→45 完整 45 条唯一订单 | 禁止分页后再客户端丢弃记录；后端 total 与分页同查询 |
| 已完成 Tab 无「全部」入口 | 进入已完成并点任一子筛 | `SUB_FILTERS.completed` 缺 `key:''` | #3476 仅断言 active 8 chips | 未来新增 Tab 子筛 | 前端常量补 `全部` chip | R2 断言 completed chips 首项为全部 | 子筛数组首项统一包含全部 |
| 待发货子筛漏 pending_shipment | 点「待发货」 | 子筛把 key 直接当唯一 status，但 paid/pending_shipment 同标签 | 旧测试点击租赁中仅覆盖单状态 | 其他同标签状态组 | `paid` 子筛声明 statuses 数组，后端支持多状态 | 源码断言与 R2 覆盖；R1 后端测试覆盖 paid,pending_shipment | 子筛状态映射集中定义 |
| 定损申诉/押金退款中等订单永不可见 | 订单进入 pending_damage_response/damage_appealing/deposit_refunding | active 状态集合漏 3 个真实状态，被客户端过滤丢弃 | 测试数据未包含这些状态 | `STATUS_LABELS` 已有标签但无 Tab 覆盖 | 前端 active 状态集合补全 3 状态，服务端按集过滤 | R2 首屏 20 条包含「定损申诉」卡片 `DAMAGE_STATUS_VISIBLE=1` | 状态全集对照 `models.OrderStatus*` 静态核对 |
| 切 Tab 后旧响应覆盖新列表 | active page2 慢返回前切 completed | 无请求序号/取消，异步响应直接 setOrders | 既有测试无延迟响应竞态 | 任何带筛选的列表页 | 前端请求 seq ref，旧响应按 seq 丢弃 | R2 deferred page2 + 切 Tab，修复后 `STALE_RACE_LEAK=0`，旧实现泄漏 `#ao-` | 所有列表请求带 seq 或 Abort 语义 |
| 加载某页失败后永久漏页 | 网络抖动致 page2 reject 后继续触底 | page 已递增但未成功后回退，下次直接请求 page3 | 既有测试无失败路径 | 分页加载更多路径 | 失败不推进 pageRef；仅成功推进；同步 loadingMoreRef 守卫 | R2 首次 page2 reject 后再次触底仍请求 page=2，从未 page=3，`SAME_PAGE_RETRY=1` | 失败语义与页码推进绑定成功回调 |
| 首屏双请求、追加重复订单/不稳定 | 挂载或切筛 | 两个 effect 各自 fetch；append 无 id 去重 | 测试只数 page2，未数 page1 次数与唯一 id | 其他双 effect 分页页 | 单重置+首屏 effect、loadMore 回调、id 去重合并 | R2 `INITIAL_PAGE1_REQUESTS=1`、`ACTIVE_UNIQUE=45`（旧实现为 2 次请求且可能重复） | 分页列表禁止 page state effect 与 reset effect 并存 |

### Decision Lock

| # | 决策 | 依据 / 责任 |
|---|------|-------------|
| D1 | **修法：服务端多状态过滤 + 前端分页状态机重构**。`GET /api/warehouse/orders` 的 `status` 支持逗号分隔（单值兼容），前端始终按 Tab/子筛状态集合请求并移除客户端二次过滤；保留既有响应结构和页面卡片渲染 | Issue 截图与源码根因；沿用同仓 `repair_request.go` 多状态先例；Architect 锁定 |
| D2 | **进行中状态全集** = 现有 active 8 状态 + `pending_damage_response`、`damage_appealing`、`deposit_refunding`；已完成 = `returned`、`completed`、`cancelled`、`transferred`；`paid` 子筛同时查 `pending_shipment`；已完成补「全部」chip | `models.OrderStatus*`、`STATUS_LABELS` 与业务语义；Architect 锁定 |
| D3 | **排序**：后端增加 `id DESC` 次键保证分页稳定；前端保留既有按 `created_at`（进行中）与 `returned_at/end_date`（已完成）展示排序，不改业务排序口径 | 稳定分页所需；避免改变既有展示语义 |
| D4 | **分页失败/竞态语义**：重复触底必须同步守卫；旧请求按 seq 丢弃；失败不推进页码，下次触底重试同页；追加按 id 去重；首屏仅发 1 次 page=1 | 直接修复「显示不稳定/漏单」；R2 提供负例断言 |
| D5 | **范围边界**：只改员工订单管理共用页 `StaffOrders.jsx` + `GET /api/warehouse/orders` handler + 两份核心文档 + 测试/runner；不改 `MyLeases.jsx`、PC 端 `WarehouseManagement.jsx`、搜索/扫码、卡片样式、bottom nav、API 响应 schema | 最小修复面；发现同类路径先不扩张，另立 Issue（见 Out of Scope） |
| D6 | **证据与 gate**：5 条行级证据；R2/R3 真实 `render(` + `fireEvent`；R4 fresh H5/weapp 构建与 wxml 探针；不跑全量套件（P20 约束）；`docs/evidence/3699/plan.md`、`evidence.json`、`pre-ready-3699.json`、`work-summary.md`、`changed-files.txt` 持久化并列入 Files；重命令经 `heavy-run.sh --scope host`、Node 22 | #3046 / #2651 / #3476 同口径 |
| D7 | **Check index 登记**：`select-checks.sh --tags "bug,frontend,weapp,api"` 返回 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`；`WARN:CHECK_UNKNOWN_TAG bug,frontend,weapp,api` 与 `WARN:CHECK_CAP dropped=...` 为选择器诊断（未选中模块不打开，执行内联最小步骤，例如无 runtime 报错故不添加诊断日志；URL 保持单一 baseUrl 前缀） | checks selector 唯一权威 + #346 |
| D8 | **两轮失败升级**：若 R2/R1 同一验收行连续两轮失败，按 `verification-matrix.md` §8 回 Architect 更新计划或输入，不叠局部补丁 | #115 防长返工 |
| D9 | **UI static exemption（Owner 豁免）**：R4 仅验证 fresh H5/weapp 构建 exit 0、staff-orders 页面产物存在与 weapp wxml 无原生 HTML 标签，是构建产物静态探针而非 UI 交互证据；UI 交互/分页行为由 R2/R3 的真实 jsdom `render(` + `fireEvent` 断言承担 | plan-lint `E_UI_EVIDENCE` 口径 + Architect 显式豁免 |

### 被翻转的既有断言

- 无既有测试断言语义被翻转；既有 `scroll-pagination-3372.test.jsx`（员工订单触底 page=2 / 未触底 0）与 `staff-orders-scrollx-3476.test.jsx`（8 active chips、点击租赁中发 `status=in_lease`）保持原样并继续全绿。
- 既有 `backend/handlers/warehouse_test.go:TestListWarehouseOrders` 无 status 参数仍返回列表，保持通过；新增用例验证多状态与单值兼容。

### Out of Scope

- 不修改 `frontend-mobile/src/pages/MyLeases.jsx` 与 `frontend-mobile/src/pages-weapp/MyLeases.jsx`：存在同类客户端过滤/翻页模式，但本 Issue 仅报员工订单管理；如需修另立 Issue。
- 不修改 `frontend-mobile/src/pages-weapp/**` 独立副本、`frontend-pc/src/pages/WarehouseManagement.jsx`、PC 订单管理页、其他后端 `/api/orders`、`/api/merchant/orders` 接口。
- 不改页面搜索栏原生 `<input>`/`lucide-react` 既有实现、卡片 UI/颜色/文案、扫码逻辑、底部导航、排序字段语义。
- 不改 `GET /api/warehouse/orders` 路径、方法、权限组、响应 JSON 字段、分页默认 pageSize 上限（maxPageSize=100）；不改数据库模型/migration/数据。
- 不新增状态筛选 chip（damage/refund 状态在「进行中·全部」可见即可）；不改 `STATUS_LABELS` 文案与 i18n。
- 不运行全量 `go test ./...` / `npm run smoke` / 全量 pre-ready；analyze 阶段不运行任何重命令。
- 不做 weapp 真机人工回执；R4 只验证 fresh 构建产物与 wxml 探针（真机体验由人工验收兜底）。

### Workload

- Size: M
- Basis: 2 个产品源文件（前端共享页 1 + Go handler 1）+ 2 个测试文件（前端 render 1 + Go 定向测试 1）+ 1 个新证据 runner + 2 份核心文档同步；5 条证据行；无 DB/migration/外部依赖；按 rubric（3–5 文件实现/测试、证据 5 行）计 M；不拆分：后端多状态过滤与前端分页修复互为闭环，拆开无法复现完整 45 单可见
- Confidence: high（根因与截图/源码逐条对应；本仓有同构多状态先例与 jsdom 分页测试基线；仅真机滚动手感未主张）

### Files（变更文件清单）

- `frontend-mobile/src/pages/StaffOrders.jsx`
- `frontend-mobile/scripts/page-smoke/staff-orders-pagination-3699.test.jsx`
- `backend/handlers/warehouse.go`
- `backend/handlers/warehouse_test.go`
- `scripts/verify-3699.sh`
- `frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`
- `frontend-mobile/scripts/page-smoke/staff-orders-scrollx-3476.test.jsx`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/3699/plan.md`
- `docs/evidence/3699/R1-backend-status-filter.txt`
- `docs/evidence/3699/R2-frontend-pagination-render.txt`
- `docs/evidence/3699/R3-regression-lint.txt`
- `docs/evidence/3699/R4-weapp-build.txt`
- `docs/evidence/3699/R5-docs-sync.txt`
- `docs/evidence/3699/evidence.json`
- `docs/evidence/3699/pre-ready-3699.json`
- `docs/evidence/3699/work-summary.md`
- `docs/evidence/3699/changed-files.txt`

*Model: DeepSeek V4.1 Flash 1214*

