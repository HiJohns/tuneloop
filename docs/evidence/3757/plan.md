## Accepted Plan (Rev 1)

Issue: #3757 — [Follow-up of #3732] [Bug] 商户员工登录点卡丹萨订单列表可见但详情 404（可见性 org 过滤不一致）
Checks-Index: v1
Tags: bug, code:go

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go" --files "backend/handlers/order_scope.go,backend/handlers/warehouse.go,backend/handlers/order_visibility_3757_test.go,scripts/verify-3757.sh,docs/spec/api/api.md,docs/spec/permissions.md,docs/evidence/3757/plan.md,docs/evidence/3757/R1-merchant-root-visibility.txt,docs/evidence/3757/R2-site-isolation-negative.txt,docs/evidence/3757/R3-regression-build.txt,docs/evidence/3757/R4-docs-static.txt,docs/evidence/3757/evidence.json,docs/evidence/3757/pre-ready-3757.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED core-doc-check`（本单触达两份核心文档，已按 `## Core Update` 同步，R4 静态断言）；`SKIP:CHECK_NOT_SELECTED core-update-audit`（同上，文档先行）；`SKIP:CHECK_NOT_SELECTED frontend-diag` / `diag-feasibility`（无前端/JS 运行时改动，后端纯逻辑）；`SKIP:CHECK_NOT_SELECTED api-path-check`（不新增/不改端点，仅复用既有路由，端点表见 Input Truth）；`SKIP:CHECK_NOT_SELECTED dd-diff-check`（无 DDL/迁移）；其余 dropped 模块与本单无关，均执行内联最小步骤。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh` / `contract-tokens.sh --lint-plan`；未运行 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。
> * `[Core Update Required]`：本单同步修订核心文档 `docs/spec/api/api.md` §6.5 / §6.5.1 / §6.5.2 / §6.13 与 `docs/spec/permissions.md` §3.2 订单可见性说明，详见 `## Core Update`；文档先行更新，R4 静态断言守护。

## 0. 现状与根因（只读核对，baseline `origin/develop` @ `0e80b5bdd`）

| # | 事实（可复现） | 位置（可复现） | 说明 |
|---|---|---|---|
| F1 | 移动端员工「我的 → 订单管理」列表请求 `GET /api/warehouse/orders`；列表权限过滤仅在 `orgID != "" && orgID != tenantID` 时追加 `org_id = orgID`，因此商户根登录点（`oid == tid`）**不加 org 过滤**，返回本商户全部网点订单 | `frontend-mobile/src/pages/StaffOrders.jsx:82`；`backend/handlers/warehouse.go:73-99`（`ListOrders`） | 商户根员工列表可见全商户订单 |
| F2 | 订单详情 `GET /api/orders/:id` 非顾客分支调用 `applyOrderVisibilityScope`；该 helper 按 `business_role` 对 `site_admin`/`site_member` 一律加 `tenant_id = tid AND org_id = oid` | `backend/handlers/order.go:538-555`（`GetOrder`）；`backend/handlers/order_scope.go:22-33` | 商户根员工的 `oid = 商户根组织`，而订单 `orders.org_id` 落在网点组织（`user_rental.go` 下单取乐器/站点 org）→ 详情 404 |
| F3 | `GetBusinessRole` 对商户根登录点的员工（IAM 关系角色 `STAFF`/`WORKER`，`tid == oid == 商户根`）返回 `site_member`（#2681 修复，不再升格 `merchant_admin`）；商户根 `site_member` 无 `site_members` 行 | `backend/middleware/iam.go:648-678`；`docs/spec/permissions.md:221` | 根因是业务角色/结构判据在 helper 中丢失了 `oid == tid` 商户直属身份分支 |
| F4 | 同一组织可见性权威表（#3234 D1）明确：商户直属员工/成员/技师（`oid == tid == 商户根`，无 `site_members` 行）可见**商户子树**（商户根 + 全部下级网点）；网点级 `site_admin`/`site_member`（`oid != tid`）仅**当前登录组织**；`oid == tid` 只是商户直属身份结构判据，不是管理员凭据 | `docs/spec/permissions.md:214-228`；`backend/middleware/iam.go:696-730`（`GetVisibleOrgIDs`） | 订单读取口径应与之同口径（permissions.md 原文已写「订单（#2621 D8/D9）同口径」） |
| F5 | `applyOrderVisibilityScope` 当前被 5 条读/写路径共用：详情（`GetOrder`）、日志（`GetOrderLogs`）、担保协议（`loadAgreementOrder`）、PC 商户订单列表（`ListMerchantOrders`）、待支付金额修改（`UpdateOrderAmounts`） | `backend/handlers/order.go:552,1730`；`backend/handlers/agreement.go:712`；`backend/handlers/merchant_order.go:27`；`backend/handlers/order_amount_3516.go:163` | 修复 helper 即同时修复这些路径；列表 `ListOrders` 未复用 helper 导致口径漂移 |
| F6 | `ListOrders` 在 `oid` 为空且 `tid` 非空时不加任何 org 过滤（fail-open 返回全租户订单），而 helper 对 `site_member`/`site_admin` 空 `oid` 返回 `WHERE 1 = 0`（fail-closed） | `backend/handlers/warehouse.go:90-98`；`backend/handlers/order_scope.go:27-32` | 同一谓词不一致的第二个缺口；统一复用 helper 后列表同样 fail-closed |
| F7 | 既有测试盲区：`order_detail_scope_3515_test.go` 只测网点级 `STAFF`（`oid != tid`）与 `merchant_admin`（`OWNER`，`oid == tid`）；`order_visibility_2621_test.go` 只测 `/api/orders` 列表；`warehouse_order_prefix_3732_test.go` 只设 tenant context 无 role/org。无任何「商户根 `STAFF`（`oid == tid`）列表可见 → 详情 200」用例 | `backend/handlers/order_detail_scope_3515_test.go:100-183`；`backend/handlers/order_visibility_2621_test.go:180-250`；`backend/handlers/warehouse_order_prefix_3732_test.go:41-67` | 红绿实证需新增用例覆盖 |
| F8 | 核心文档 `docs/spec/api/api.md` §6.5 当前写「`site_admin`/`site_member` 仅可见 `tenant_id = JWT tid AND org_id = JWT oid`」，与权限矩阵的商户直属员工商户子树口径冲突，且正是导致 bug 的旧契约描述；§6.13 未写列表可见性谓词 | `docs/spec/api/api.md:3965,4139,4149,4400-4412` | 必须按本单目标语义修订（见 `## Core Update`） |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 验收建议 | 具体处置步骤 |
|---|---|
| 商户级员工（卡丹萨登录点）列表与详情可见范围一致 | 修改 `backend/handlers/order_scope.go` 的 `applyOrderVisibilityScope`：`site_admin`/`site_member` 且 `oid == tid`（商户直属身份，结构判据，`oid` 非空）→ 按商户子树返回 `orders.tenant_id = tenantID`（覆盖本商户全部网点订单）；`ListOrders` 移除手写 tenant/org 过滤并复用 `applyOrderVisibilityScope`，使 `GET /api/warehouse/orders` 与 `GET /api/orders/:id`（及 logs/agreement/amounts/merchant orders）使用同一谓词 |
| 网点登录点（卡丹萨西铁营）仍按本网点隔离，不能放大到全租户 | `site_admin`/`site_member` 且 `oid != tid` 保持 `orders.tenant_id = tenantID AND orders.org_id = orgID`；R2 负例断言网点级列表只含本网点订单、跨网点详情/logs/agreement 均 404 |
| 补列表可见→详情 200 的一致性测试及跨网点负例 | 新增 `backend/handlers/order_visibility_3757_test.go`：`TestOrderVisibility3757MerchantRoot`（列表 2 单 → 详情 A/B 均 200 + logs/agreement/merchant list 一致 + 跨租户隐藏）、`TestOrderVisibility3757SiteIsolationNegative`（网点级列表/详情隔离 404、空 `oid` 列表空 + 详情 404、跨租户 404、merchant_admin 不回归）；R1/R2 运行并断言 token |
| 红绿实证（bug 标签强制） | 实现前先新增测试并运行确认失败（红样：旧 helper 下 merchant-root 详情 404、merchant list=0；空 org 列表非空），再改 helper 与 ListOrders 运行同一测试通过（绿）；`scripts/verify-3757.sh` 输出固定 token |
| 核心文档同步 | 先更新 `docs/spec/api/api.md` §6.5 / §6.5.1 / §6.5.2 / §6.13 与 `docs/spec/permissions.md` 订单可见性说明，再改代码；R4 静态断言新口径存在且旧严格谓词短语已移除 |

## 1. 实现设计（实现前锁定）

### B1 `backend/handlers/order_scope.go`（唯一可见性谓词）

- 保持函数签名 `func applyOrderVisibilityScope(q *gorm.DB, ctx context.Context) *gorm.DB` 与所有现有调用点（`GetOrder` / `GetOrderLogs` / `loadAgreementOrder` / `ListMerchantOrders` / `UpdateOrderAmounts`）不变。
- 新判定（按业务角色 + 结构判据，顺序固定）：
  1. `bizRole == BusinessRoleSiteAdmin || bizRole == BusinessRoleSiteMember`：
     - `strings.TrimSpace(orgID) == ""` → `q.Where("1 = 0")`（fail-closed，保持现状）。
     - `orgID == tenantID`（且 `tenantID` 非空）→ `q.Where("orders.tenant_id = ?", tenantID)`（商户直属身份 `oid == tid == 商户根`，商户子树 = 本商户全部网点订单；与 `ListOrders` 历史行为、`GetVisibleOrgIDs` #3234 D1 及 `docs/spec/permissions.md` 一致）。
     - 否则（`oid != tid` 网点级）→ `q.Where("orders.tenant_id = ? AND orders.org_id = ?", tenantID, orgID)`（网点隔离，保持 #3515 行为）。
  2. 其他员工角色（`merchant_admin` / `platform_staff` / `system_admin`）→ `q.Where("orders.tenant_id = ?", tenantID)`（保持不变）。
- 更新函数上方注释，写明 #3757 口径：`site_member` 且 `oid == tid` = 商户直属员工（无 `site_members` 行）→ 商户子树（tenant-only）；`oid != tid` = 网点级 → `org_id = orgID`；空 `oid` fail-closed；`oid == tid` 非管理员凭据（#2681/#2687）。
- 不新增数据库查询、不调用 IAM（避免 `GetVisibleOrgIDs` 在无 IAM client 时 fallback `[orgID]` 导致同样 404）；仅用 JWT 已注入的 `tid`/`oid`/`role` 判据。

### B2 `backend/handlers/warehouse.go`（`ListOrders` 复用单一谓词）

- 删除 `ListOrders` 内手写的 `tenant_id = ?` 与 `if orgID != "" && orgID != tenantID { query.Where("org_id = ?", orgID) }` 两段过滤，改为在 `query := db.Model(&models.Order{})` 后调用 `query = applyOrderVisibilityScope(query, ctx)`。
- 保留既有 `site_id`、`status` CSV、`keyword`、`order_prefix`、分页与排序逻辑不变；`applyOrderVisibilityScope` 的 `orgID` 空值 fail-closed 与 merchant-root tenant-only 语义使列表与详情逐行一致。
- 兼容性核对：旧调用方中 tenant 非空 + `oid != tid` 的 `site_admin/site_member` 得到相同 `tenant_id + org_id` 过滤；`oid == tid` 得到相同 tenant-only；`oid` 为空从 fail-open 改为 fail-closed（预期修复）；`merchant_admin` 得到相同 tenant-only；既有测试（仅设置 tenant context 无 role）经 `GetBusinessRole` 走 customer/other 分支得到相同 tenant-only 过滤，不翻转既有断言。

### B3 新增测试 `backend/handlers/order_visibility_3757_test.go`

- 遵循测试夹具契约：`testfixtures.SetupTestDB(t)` + `testutil.SetDB(t, db)`，不写局部 DDL/连接；`testfixtures.SeedTenantFK` / `SeedSiteFK` / `SeedOrderParents` 建 FK 依赖（参考 `order_detail_scope_3515_test.go` 模式）。
- fixture：`tenantID`（商户根 org）、`siteOrgA`、`siteOrgB`、`otherTenantID`；订单 `orderA`（`org_id=siteOrgA`）、`orderB`（`org_id=siteOrgB`）、`otherTenantOrder`（`tenant_id=otherTenantID`，`org_id=otherTenantID`）；用户/乐器经 `SeedOrderParents` 建行；订单字段按 `order_detail_scope_3515_test.go` 最小可返回详情 fixture 构造（含 `StartDate`/`EndDate`/`Status=reserved`/`OrderNo` 等，确保 `GetOrder` 200 且不触发结算/定损错误）。
- 路由：`GET /api/orders/:id`（`GetOrder`）、`GET /api/orders/:id/logs`（`GetOrderLogs`）、`GET /api/orders/:id/agreement`（`GetOrderAgreement`）、`GET /api/merchant/orders`（`ListMerchantOrders`）、`GET /api/warehouse/orders`（`ListOrders`）。
- **`TestOrderVisibility3757MerchantRoot`**（R1）：
  - actor `merchantRootStaff := testutil.TestActor{TenantID: tenantID, OrgID: tenantID, UserID: "iam-sub-3757-merchant", Role: "STAFF"}`（`GetBusinessRole` = `site_member`，`oid == tid`）。
  - `GET /api/warehouse/orders?page=1&pageSize=20` → 200，列表包含 orderA + orderB（计数 2），不包含 otherTenantOrder；`t.Logf("MERCHANT_ROOT_LIST_COUNT=%d", n)`、`MERCHANT_ROOT_LIST_HAS_BOTH_SITES=1`、`MERCHANT_ROOT_OTHER_TENANT_HIDDEN=1`。
  - `GET /api/orders/<orderA>` 与 `/orderB` → 均 200；`MERCHANT_ROOT_DETAIL_A_OK=1`、`MERCHANT_ROOT_DETAIL_B_OK=1`。
  - `GET /api/orders/<orderA>/logs?page=1&pageSize=100` → 200；`MERCHANT_ROOT_LOGS_OK=1`。
  - `GET /api/orders/<orderA>/agreement` → 200；`MERCHANT_ROOT_AGREEMENT_OK=1`。
  - `GET /api/merchant/orders?page=1&pageSize=20` → 200，列表包含 orderA + orderB（计数 2）；`MERCHANT_ROOT_MERCHANT_LIST_COUNT=2`。
  - 负例断言：otherTenantOrder 不出现在列表、详情 404（`MERCHANT_ROOT_OTHER_TENANT_HIDDEN=1`）。
- **`TestOrderVisibility3757SiteIsolationNegative`**（R2）：
  - actor `siteStaffA := {TenantID: tenantID, OrgID: siteOrgA, UserID: "iam-sub-3757-siteA", Role: "STAFF"}`：`GET /api/warehouse/orders` 只含 orderA（不含 orderB/otherTenantOrder）；`SITE_LIST_HAS_OWN_SITE=1`、`SITE_LIST_HIDES_OTHER_SITE=1`；详情 orderA 200、orderB 404；logs/agreement orderB 404；`SITE_DETAIL_OWN_OK=1`、`SITE_DETAIL_CROSS_404=1`、`SITE_LOGS_CROSS_404=1`、`SITE_AGREEMENT_CROSS_404=1`。
  - actor `emptyOrgStaff := {TenantID: tenantID, OrgID: "", UserID: "iam-sub-3757-siteA", Role: "STAFF"}`：`GET /api/warehouse/orders` 返回空列表（`total=0`，修复前 fail-open 返回 2 条），详情 orderA 404；`EMPTY_ORG_LIST_COUNT=0`、`EMPTY_ORG_DETAIL_404=1`。
  - actor `otherTenantStaff := {TenantID: otherTenantID, OrgID: otherTenantID, UserID: "iam-sub-3757-other", Role: "STAFF"}`：详情 orderA 404；`CROSS_TENANT_DETAIL_404=1`。
  - actor `merchantAdmin := {TenantID: tenantID, OrgID: tenantID, UserID: "iam-sub-3757-admin", Role: "OWNER"}`：列表含 A/B 且详情 orderB 200；`MERCHANT_ADMIN_UNCHANGED=1`。
- 红绿：先在未修代码上运行两个新测试，预期 MerchantRoot 失败（detail 404、merchant list=0）且 SiteIsolation 的 `EMPTY_ORG_LIST_COUNT=2` 不符（红样记录在 `tmp/red-3757.log`，不入库）；应用 B1+B2 后同一命令全通过（绿）。

### B4 证据 runner `scripts/verify-3757.sh`（新增）

- 遵循 `#3046`：`source scripts/verify-lib.sh`、首行 `verify_lib_provenance 3757`、末行 `verify_lib_finish 3757`；`verify_lib_dirty` 排除 `docs/evidence/3757` 与 `tmp`；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 持锁（缺失则直接执行）；支持 `r1|r2|r3|r4|all`；`tok()`/`expect()` 从 go test `-v` 日志提取 `NAME=数字` token 并 `verify_lib_emit`，期望值不符即 FAIL。
- `r1`：`cd backend && go test ./handlers -run '^TestOrderVisibility3757MerchantRoot$' -count=1 -v` → `docs/evidence/3757/R1-merchant-root-visibility.txt`，校验并 emit `MERCHANT_ROOT_LIST_COUNT=2`、`MERCHANT_ROOT_LIST_HAS_BOTH_SITES=1`、`MERCHANT_ROOT_DETAIL_A_OK=1`、`MERCHANT_ROOT_DETAIL_B_OK=1`、`MERCHANT_ROOT_LOGS_OK=1`、`MERCHANT_ROOT_AGREEMENT_OK=1`、`MERCHANT_ROOT_MERCHANT_LIST_COUNT=2`、`MERCHANT_ROOT_OTHER_TENANT_HIDDEN=1`、`R1_TEST_EXIT=0`。
- `r2`：`cd backend && go test ./handlers -run '^TestOrderVisibility3757SiteIsolationNegative$' -count=1 -v` → `docs/evidence/3757/R2-site-isolation-negative.txt`，校验并 emit `SITE_LIST_HAS_OWN_SITE=1`、`SITE_LIST_HIDES_OTHER_SITE=1`、`SITE_DETAIL_OWN_OK=1`、`SITE_DETAIL_CROSS_404=1`、`SITE_LOGS_CROSS_404=1`、`SITE_AGREEMENT_CROSS_404=1`、`EMPTY_ORG_LIST_COUNT=0`、`EMPTY_ORG_DETAIL_404=1`、`CROSS_TENANT_DETAIL_404=1`、`MERCHANT_ADMIN_UNCHANGED=1`、`R2_TEST_EXIT=0`。
- `r3`：`cd backend && go build ./...` + `cd backend && go test ./handlers -run '^(TestOrderVisibility2621|TestOrderDetailScope3515|TestListWarehouseOrdersOrderPrefix|TestListWarehouseOrdersStatusCSV|TestListWarehouseOrders)$' -count=1 -v` → `docs/evidence/3757/R3-regression-build.txt`，校验 `BACKEND_BUILD_EXIT=0`、`BACKEND_REGRESSION_TEST_EXIT=0`、`BACKEND_REGRESSION_TEST_PASS=1`（日志含 5 个顶层 `--- PASS:` 即 PASS）。
- `r4`：静态检查 `docs/spec/api/api.md` 与 `docs/spec/permissions.md` → `docs/evidence/3757/R4-docs-static.txt`：断言 §6.5 含商户直属员工（`oid == tid`）商户子树口径（`DOC_API_MERCHANT_ROOT_SCOPE=1`）、网点级 `oid != tid` 隔离（`DOC_API_SITE_ISOLATION=1`）、空 `oid` fail-closed（`DOC_API_EMPTY_ORG_FAIL_CLOSED=1`）、列表/详情一致（`DOC_API_LIST_DETAIL_CONSISTENCY=1`）、permissions.md 订单可见性说明（`DOC_PERMISSIONS_ORDER_SCOPE=1`）、旧短语「`site_admin`/`site_member` 仅可见 `tenant_id = JWT tid AND org_id = JWT oid`」已不存在（`DOC_OLD_STRICT_PREDICATE_ABSENT=1`）、`R4_DOCS_EXIT=0`。
- `/work` 在 fix commit 后干净树执行 `bash scripts/verify-3757.sh all` 生成 R1–R4 产物、`docs/evidence/3757/evidence.json`（schema v1，`dirty=false`，`commit` = 最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`）与 `docs/evidence/3757/pre-ready-3757.json`。

### B5 文档更新（`## Core Update`）

- 先更新 `docs/spec/api/api.md` 的 4 处可见性描述（§6.5 订单详情、§6.5.1 日志、§6.5.2 金额修改、§6.13 `GET /api/warehouse/orders`），把「`site_admin`/`site_member` 仅可见 `tenant_id = JWT tid AND org_id = JWT oid`」替换为分角色口径：商户直属员工（`business_role=site_member` 且 `oid == tid == 商户根组织`，无 `site_members` 行）→ `orders.tenant_id = JWT tid`（商户子树/本商户全部网点）；网点级 `site_admin`/`site_member`（`oid != tid`）→ `tenant_id = JWT tid AND org_id = JWT oid`；`site_admin`/`site_member` 空 `oid` → fail-closed（`WHERE 1 = 0`）；`merchant_admin`/`platform_staff`/`system_admin` → `tenant_id = JWT tid`；顾客仅本人；匿名 401。并在 §6.13 明确 `GET /api/warehouse/orders` 与 `GET /api/orders/:id` 共用 `applyOrderVisibilityScope`，列表可见的订单详情不 404。
- 在 `docs/spec/permissions.md` §3.2 组织可见范围表后补充一条订单可见性说明（商户直属员工 `oid == tid` 按商户子树 = `orders.tenant_id = tid`；网点级 `oid != tid` 仅 `orders.org_id = oid`；空 `oid` fail-closed；订单详情/日志/协议/金额修改/列表同谓词）。
- 文档先于代码提交；不改其他规格文档（`docs/spec/features.md` / `docs/spec/ui/ui.md` 无相关口径冲突；`README.md` 无相关描述）。

### 被翻转的既有断言

- 无既有断言被翻转：`order_detail_scope_3515_test.go`（网点级隔离 404 + merchant_admin 全租户可见）、`order_visibility_2621_test.go`（`GET /api/orders` 网点隔离）、`warehouse_order_prefix_3732_test.go` / `warehouse_test.go`（`GET /api/warehouse/orders` 仅 tenant context 无 role，helper 结果与旧过滤一致）均保持成立；仅新增本单断言。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 商户根登录点员工订单列表可见但详情 404 | 员工 `Role=STAFF`、`tid == oid == 商户根` 登录「卡丹萨」打开订单详情 | `applyOrderVisibilityScope` 对 `site_member` 一律加 `org_id = oid`，丢失 `oid == tid` 商户直属身份（商户子树）分支；`orders.org_id` 是网点组织 | #3515 只测网点级 `STAFF`（`oid != tid`）与 `merchant_admin`（`OWNER`），未测商户根 `STAFF` | `GetOrder` / `GetOrderLogs` / `loadAgreementOrder` / `ListMerchantOrders` / `UpdateOrderAmounts` 全走同一 helper | 共享可见性 helper `applyOrderVisibilityScope` | 修前 R1 detail A/B 404、merchant list=0 → 失败；修后详情 200 且列表/merchant list 计数 2 | R1 生产入口路由测试 + R3 既有回归 |
| 订单日志端点同样 404 | 商户根员工详情页加载日志时间线 | 同上 helper | 无商户根员工 logs 用例 | `GET /api/orders/:id/logs` | 同 helper | 修前 404；修后 R1 `MERCHANT_ROOT_LOGS_OK=1` | R1 断言 logs 200 |
| 担保协议端点同样 404 | 商户根员工打开担保协议 | `loadAgreementOrder` 复用同一 helper | 无商户根员工 agreement 用例 | `GET /api/orders/:id/agreement` | 同 helper | 修前 404；修后 R1 `MERCHANT_ROOT_AGREEMENT_OK=1` | R1 断言 agreement 200 |
| PC 商户订单列表对商户根员工为空 | 商户根员工调用 `GET /api/merchant/orders` | `ListMerchantOrders` 复用同一 helper，严格 `org_id = 商户根` 匹配不到网点订单 | #3515 只测网点级 staff 列表跨网点隐藏 | `ListMerchantOrders` | 同 helper | 修前 R1 merchant list=1? 实际 0；修后 `MERCHANT_ROOT_MERCHANT_LIST_COUNT=2` | R1 断言计数 2 |
| 列表与详情谓词漂移导致 fail-open 缺口 | `oid` 为空但 `tid` 非空的员工请求列表 | `ListOrders` 手写过滤在 `orgID == ""` 时不加任何 org 过滤，helper 却 fail-closed | 无空 `oid` 列表用例 | `WarehouseHandler.ListOrders` | 列表复用 `applyOrderVisibilityScope` 单一谓词 | 修前空 org 列表可能返回 2 条；修后 `EMPTY_ORG_LIST_COUNT=0` | R2 断言空 org 列表 0 + 详情 404 |
| 过度放大导致网点级员工跨网点越权 | 网点登录点（`oid != tid`）员工访问其他网点订单 | 若简单把 `site_member` 全部改成 tenant-only 会破坏网点隔离 | 既有 #3515 测网点隔离但新增分支可能误伤 | `ListOrders` / `GetOrder` / `GetOrderLogs` / `GetOrderAgreement` / `ListMerchantOrders` | helper 仅在 `oid == tid` 分支放宽，`oid != tid` 保留 `org_id = orgID` | 修后 R2 网点级列表不含 orderB、详情/logs/agreement 404；若放宽则 token=0 | R2 负例 + R3 `TestOrderDetailScope3515` |
| 跨租户泄漏 | 另一商户根员工用 orderA id 请求详情 | tenant 条件若被改写为仅 org 可能漏 tenant；helper 保留 `orders.tenant_id = tid` | 无跨租户商户根 employee 用例 | 所有 helper 调用点 | helper 的 tenant 约束 + R2 跨租户负例 | 修后 R2 `CROSS_TENANT_DETAIL_404=1`、R1 `MERCHANT_ROOT_OTHER_TENANT_HIDDEN=1` | R1/R2 跨租户负例断言 |
| 管理员能力回归 | `merchant_admin`（`OWNER`，`oid == tid`）访问任意网点订单 | 改 `oid == tid` 分支时可能误改 `GetBusinessRole` 输出或优先分支 | 既有多处测试覆盖，仍补显式断言 | `GetBusinessRole` / helper | 不改 `GetBusinessRole`；helper 只对 `site_member` 结构判定，`merchant_admin` 仍走 tenant-only | 修后 R2 `MERCHANT_ADMIN_UNCHANGED=1` | R2 + R3 回归 |
| 核心文档旧契约强化错误行为 | 开发者按 api.md #3515 旧谓词实现/审计 | `docs/spec/api/api.md` §6.5 写死 strict `org_id = oid`，未区分商户直属员工 | 无文档一致性断言 | api.md §6.5 / §6.5.1 / §6.5.2 / §6.13；permissions.md | 文档先行修订 + R4 静态断言 | 修前旧短语命中 → R4 `DOC_OLD_STRICT_PREDICATE_ABSENT=0`；修后为 1 | R4 docs static 断言 |

## Dependencies

无

### Workload

- Size: L
- Basis: 6 个实现/测试/文档文件（order_scope.go、warehouse.go、order_visibility_3757_test.go、verify-3757.sh、api.md、permissions.md）+ 4 条证据合同行 + 2 份核心文档口径同步；无 migration、无外部依赖
- Confidence: high

### Files（变更文件清单）

- `backend/handlers/order_scope.go`
- `backend/handlers/warehouse.go`
- `backend/handlers/order_visibility_3757_test.go`
- `scripts/verify-3757.sh`
- `docs/spec/api/api.md`
- `docs/spec/permissions.md`
- `docs/evidence/3757/plan.md`
- `docs/evidence/3757/R1-merchant-root-visibility.txt`
- `docs/evidence/3757/R2-site-isolation-negative.txt`
- `docs/evidence/3757/R3-regression-build.txt`
- `docs/evidence/3757/R4-docs-static.txt`
- `docs/evidence/3757/evidence.json`
- `docs/evidence/3757/pre-ready-3757.json`

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 商户直属员工（`oid == tid`）列表可见 → 详情/日志/协议/商户列表一致 | `backend/handlers/order_scope.go`、`backend/handlers/warehouse.go`、`backend/handlers/order_visibility_3757_test.go`、`scripts/verify-3757.sh` | `bash scripts/verify-3757.sh r1`（路由级 Go 测试 `GET /api/warehouse/orders`、`GET /api/orders/:id`、`GET /api/orders/:id/logs`、`GET /api/orders/:id/agreement`、`GET /api/merchant/orders`） | actor `TenantID=tenantID OrgID=tenantID Role=STAFF`；tenant 内 2 个网点订单 + 1 个跨租户订单 | backend | 列表计数 2 且含 A/B；详情 A/B 均 200；logs 200；agreement 200；merchant list 计数 2；跨租户订单隐藏且详情 404；tokens `MERCHANT_ROOT_LIST_COUNT=2` `MERCHANT_ROOT_LIST_HAS_BOTH_SITES=1` `MERCHANT_ROOT_DETAIL_A_OK=1` `MERCHANT_ROOT_DETAIL_B_OK=1` `MERCHANT_ROOT_LOGS_OK=1` `MERCHANT_ROOT_AGREEMENT_OK=1` `MERCHANT_ROOT_MERCHANT_LIST_COUNT=2` `MERCHANT_ROOT_OTHER_TENANT_HIDDEN=1` `R1_TEST_EXIT=0` | `bash scripts/verify-3757.sh r1` → `docs/evidence/3757/R1-merchant-root-visibility.txt` |
| R2 网点级隔离 + 空 `oid` fail-closed + 跨租户 404 + 管理员不回归 | `backend/handlers/order_scope.go`、`backend/handlers/warehouse.go`、`backend/handlers/order_visibility_3757_test.go`、`scripts/verify-3757.sh` | `bash scripts/verify-3757.sh r2`（路由级 Go 测试同 R1 路由） | actor 网点级 `OrgID=siteOrgA`、空 `OrgID=""`、跨租户 `otherTenantID`、`merchant_admin Role=OWNER` | backend | 网点级列表只含 A（隐藏 B）；详情 A 200、B 404；logs/agreement B 404；空 `oid` 列表计数 0 且详情 404；跨租户详情 404；merchant_admin 列表含 A/B 且详情 B 200；tokens `SITE_LIST_HAS_OWN_SITE=1` `SITE_LIST_HIDES_OTHER_SITE=1` `SITE_DETAIL_OWN_OK=1` `SITE_DETAIL_CROSS_404=1` `SITE_LOGS_CROSS_404=1` `SITE_AGREEMENT_CROSS_404=1` `EMPTY_ORG_LIST_COUNT=0` `EMPTY_ORG_DETAIL_404=1` `CROSS_TENANT_DETAIL_404=1` `MERCHANT_ADMIN_UNCHANGED=1` `R2_TEST_EXIT=0` | `bash scripts/verify-3757.sh r2` → `docs/evidence/3757/R2-site-isolation-negative.txt` |
| R3 后端编译与既有订单可见性/仓库列表回归 | `backend/handlers/order_scope.go`、`backend/handlers/warehouse.go`、`backend/handlers/order_visibility_3757_test.go`、`scripts/verify-3757.sh` | `bash scripts/verify-3757.sh r3`（`cd backend && go build ./...` + 定向 `go test ./handlers -run` 既有用例） | fix commit 后干净工作树；既有 5 个相关测试（2621、3515、3732 prefix、warehouse status CSV、warehouse list） | backend | `BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_TEST_EXIT=0` `BACKEND_REGRESSION_TEST_PASS=1`；既有断言无翻转、无回归 | `bash scripts/verify-3757.sh r3` → `docs/evidence/3757/R3-regression-build.txt` |
| R4 核心文档可见性口径同步（`api.md` + `permissions.md`） | `docs/spec/api/api.md`、`docs/spec/permissions.md`、`scripts/verify-3757.sh` | `bash scripts/verify-3757.sh r4`（静态 grep 断言） | fix commit 后干净工作树；文档先于代码更新 | docs/static | api.md 含商户直属员工商户子树口径、网点级隔离、空 oid fail-closed、列表/详情一致；permissions.md 含订单可见性说明；旧 strict 短语不存在；tokens `DOC_API_MERCHANT_ROOT_SCOPE=1` `DOC_API_SITE_ISOLATION=1` `DOC_API_EMPTY_ORG_FAIL_CLOSED=1` `DOC_API_LIST_DETAIL_CONSISTENCY=1` `DOC_PERMISSIONS_ORDER_SCOPE=1` `DOC_OLD_STRICT_PREDICATE_ABSENT=1` `R4_DOCS_EXIT=0` | `bash scripts/verify-3757.sh r4` → `docs/evidence/3757/R4-docs-static.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | integration | 生产路由级 Go 集成测试（真实 handler + DB fixture，商户根员工列表/详情/日志/协议/merchant list 一致性 + 跨租户负例） |
| R2 | integration | 生产路由级 Go 集成测试（网点级隔离负例、空 `oid` fail-closed、跨租户 404、merchant_admin 不回归） |
| R3 | static | `go build ./...` + 定向既有测试退出码（无新行为声称；新行为由 R1/R2 承担） |
| R4 | static | 核心文档静态 grep 断言（口径同步与旧短语移除） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `tenantID` 商户根 + `siteOrgA/siteOrgB` 两网点；`orderA.org_id=siteOrgA`、`orderB.org_id=siteOrgB`、`otherTenantOrder.tenant_id=otherTenantID`；actor `TenantID=tenantID OrgID=tenantID Role=STAFF`（业务角色 site_member） | `bash scripts/verify-3757.sh r1`（`go test ./handlers -run '^TestOrderVisibility3757MerchantRoot$'`，router 注册 `GetOrder`/`GetOrderLogs`/`GetOrderAgreement`/`ListMerchantOrders`/`ListOrders`） | `docs/evidence/3757/R1-merchant-root-visibility.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MERCHANT_ROOT_LIST_COUNT=2` `MERCHANT_ROOT_LIST_HAS_BOTH_SITES=1` `MERCHANT_ROOT_DETAIL_A_OK=1` `MERCHANT_ROOT_DETAIL_B_OK=1` `MERCHANT_ROOT_LOGS_OK=1` `MERCHANT_ROOT_AGREEMENT_OK=1` `MERCHANT_ROOT_MERCHANT_LIST_COUNT=2` `MERCHANT_ROOT_OTHER_TENANT_HIDDEN=1` `R1_TEST_EXIT=0`；列表 ID 集合 = {A,B}，详情 A/B HTTP 200，跨租户订单不出现且详情 404 | 旧谓词下 detail A/B 404 或 merchant list 不含 A/B → token 非期望；列表包含 otherTenantOrder 或详情 otherTenantOrder 200 → `MERCHANT_ROOT_OTHER_TENANT_HIDDEN=0`；logs/agreement 404 → 对应 token=0 |
| R2 | 同 R1 fixture；actor：网点级 `OrgID=siteOrgA`、空 `OrgID=""`、跨租户 `TenantID=otherTenantID OrgID=otherTenantID`、`OWNER`（`OrgID=tenantID`） | `bash scripts/verify-3757.sh r2`（`go test ./handlers -run '^TestOrderVisibility3757SiteIsolationNegative$'`） | `docs/evidence/3757/R2-site-isolation-negative.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`SITE_LIST_HAS_OWN_SITE=1` `SITE_LIST_HIDES_OTHER_SITE=1` `SITE_DETAIL_OWN_OK=1` `SITE_DETAIL_CROSS_404=1` `SITE_LOGS_CROSS_404=1` `SITE_AGREEMENT_CROSS_404=1` `EMPTY_ORG_LIST_COUNT=0` `EMPTY_ORG_DETAIL_404=1` `CROSS_TENANT_DETAIL_404=1` `MERCHANT_ADMIN_UNCHANGED=1` `R2_TEST_EXIT=0`；网点级列表 ID 集合 = {A}；空 org 列表长度 0 | 网点级列表包含 B 或详情 B 200（隔离被放大）；空 org 列表非空（fail-open）；跨租户详情 200；merchant_admin 不满足 → 对应 token 非期望值 |
| R3 | fix commit 后干净工作树；既有测试文件 `order_visibility_2621_test.go`、`order_detail_scope_3515_test.go`、`warehouse_order_prefix_3732_test.go`、`warehouse_test.go` | `bash scripts/verify-3757.sh r3`（`go build ./...` + 定向 `go test ./handlers -run '^(TestOrderVisibility2621|TestOrderDetailScope3515|TestListWarehouseOrdersOrderPrefix|TestListWarehouseOrdersStatusCSV|TestListWarehouseOrders)$'`） | `docs/evidence/3757/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_TEST_EXIT=0` `BACKEND_REGRESSION_TEST_PASS=1`；5 个既有顶层测试均 `--- PASS:` | 编译失败；任一既有测试失败/缺失（含 #3515 网点隔离、#2621 列表隔离、#3732 前缀搜索、warehouse status CSV/list）→ 对应 token 非期望值 |
| R4 | fix commit 后干净工作树；文档 `docs/spec/api/api.md`、`docs/spec/permissions.md` 已提交 | `bash scripts/verify-3757.sh r4`（grep/awk 静态断言） | `docs/evidence/3757/R4-docs-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_MERCHANT_ROOT_SCOPE=1` `DOC_API_SITE_ISOLATION=1` `DOC_API_EMPTY_ORG_FAIL_CLOSED=1` `DOC_API_LIST_DETAIL_CONSISTENCY=1` `DOC_PERMISSIONS_ORDER_SCOPE=1` `DOC_OLD_STRICT_PREDICATE_ABSENT=1` `R4_DOCS_EXIT=0` | api.md 仍保留旧短语「`site_admin`/`site_member` 仅可见 `tenant_id = JWT tid AND org_id = JWT oid`」；缺少商户直属员工/网点级/空 oid 口径；permissions.md 缺订单可见性说明 → 对应 token=0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3757`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 9 token；R2 11 token；R3 3 token；R4 7 token（与 Evidence Contract 逐字一致）。
- ID set negative：R1 跨租户订单 ID 不出现在列表/不返回 200；R2 网点级列表不含 orderB、空 org 列表为空、跨租户 404；R4 旧 strict 谓词短语不得出现。
- language：文档使用中文口径；新增代码注释英文/中文与仓库一致（英文注释为主，引用 issue 号）。
- derived values：列表计数由响应 `data.total`/`len(list)` 与期望相等；详情/logs/agreement HTTP 状态断言；`evidence.json.checks_applied` 含 selector 返回的 5 个模块 basename。
- provenance：全部产物由 fix commit 之后干净工作树生成（dirty 仅统计 tracked 产品文件，排除 `docs/evidence/3757` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`evidence.json.build` 匹配 `^1\.0\.[0-9a-f]{7,40}$`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3757/R1-merchant-root-visibility.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3757/R2-site-isolation-negative.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3757/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3757/R4-docs-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3757.sh r1` | `docs/evidence/3757/R1-merchant-root-visibility.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MERCHANT_ROOT_LIST_COUNT=2` `MERCHANT_ROOT_LIST_HAS_BOTH_SITES=1` `MERCHANT_ROOT_DETAIL_A_OK=1` `MERCHANT_ROOT_DETAIL_B_OK=1` `MERCHANT_ROOT_LOGS_OK=1` `MERCHANT_ROOT_AGREEMENT_OK=1` `MERCHANT_ROOT_MERCHANT_LIST_COUNT=2` `MERCHANT_ROOT_OTHER_TENANT_HIDDEN=1` `R1_TEST_EXIT=0` | 9 个 token 取断言列值 | 旧谓词下 detail A/B 404 或 merchant list=0；列表含跨租户订单或跨租户详情 200；logs/agreement 非 200；任一 token 反向 | dev |
| R2 | `bash scripts/verify-3757.sh r2` | `docs/evidence/3757/R2-site-isolation-negative.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`SITE_LIST_HAS_OWN_SITE=1` `SITE_LIST_HIDES_OTHER_SITE=1` `SITE_DETAIL_OWN_OK=1` `SITE_DETAIL_CROSS_404=1` `SITE_LOGS_CROSS_404=1` `SITE_AGREEMENT_CROSS_404=1` `EMPTY_ORG_LIST_COUNT=0` `EMPTY_ORG_DETAIL_404=1` `CROSS_TENANT_DETAIL_404=1` `MERCHANT_ADMIN_UNCHANGED=1` `R2_TEST_EXIT=0` | 11 个 token 取断言列值 | 网点级列表含其他网点订单或跨网点详情 200；空 org 列表非空（fail-open）；跨租户详情 200；merchant_admin 回归；任一 token 反向 | dev |
| R3 | `bash scripts/verify-3757.sh r3` | `docs/evidence/3757/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_TEST_EXIT=0` `BACKEND_REGRESSION_TEST_PASS=1` | 3 个 token 取断言列值 | `go build ./...` 非 0；既有 5 个相关测试任一失败/缺失；既有断言被翻转或回归；任一 token 非 0 | dev |
| R4 | `bash scripts/verify-3757.sh r4` | `docs/evidence/3757/R4-docs-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_MERCHANT_ROOT_SCOPE=1` `DOC_API_SITE_ISOLATION=1` `DOC_API_EMPTY_ORG_FAIL_CLOSED=1` `DOC_API_LIST_DETAIL_CONSISTENCY=1` `DOC_PERMISSIONS_ORDER_SCOPE=1` `DOC_OLD_STRICT_PREDICATE_ABSENT=1` `R4_DOCS_EXIT=0` | 7 个 token 取断言列值 | api.md 残留旧 strict 谓词短语；缺商户直属员工/网点级/空 oid/列表详情一致口径；permissions.md 缺订单可见性说明；任一 token 反向 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3757 正文（现象、根因方向、验收建议）；② 当前实现：`backend/handlers/order_scope.go:22-33`、`backend/handlers/warehouse.go:73-99`、`backend/handlers/order.go:520-560,1700-1740`、`backend/handlers/agreement.go:695-725`、`backend/handlers/merchant_order.go:18-30`、`backend/handlers/order_amount_3516.go:155-175`；③ 业务角色判定：`backend/middleware/iam.go:624-678`（`STAFF/WORKER` → `site_member`；`tid==oid` 非管理员凭据 #2681/#2687）与 `GetVisibleOrgIDs` 商户子树口径 `backend/middleware/iam.go:696-730`；④ 核心文档：`docs/spec/permissions.md:214-228`（商户直属员工 `oid == tid` 商户子树；网点级 `oid != tid` 当前组织；订单同口径）、`docs/spec/api/api.md:3965,4139,4149,4400-4412`（旧 #3515 谓词描述，需修订）；⑤ 既有测试与 fixture：`order_detail_scope_3515_test.go`、`order_visibility_2621_test.go`、`warehouse_order_prefix_3732_test.go`、`warehouse_test.go`。
- **差异核对**：`git fetch origin --prune`；baseline `origin/develop` = `0e80b5bdd`；同文件无未提交产品改动冲突。`/work` 发现基线漂移或同文件冲突 → `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule；本单不新增/不改端点，仅复用既有路由）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/warehouse/orders` | `backend/main.go:737`；`handlers.(*WarehouseHandler).ListOrders` | 列表改用 `applyOrderVisibilityScope`，与详情同口径 |
| `GET /api/orders/:id` | `backend/main.go:785`；`handlers.GetOrder` | 复用既有 helper，新增商户直属员工分支后详情 200 |
| `GET /api/orders/:id/logs` | `backend/main.go:786`；`handlers.GetOrderLogs` | 复用同一 helper（一致性验证） |
| `GET /api/orders/:id/agreement` | `backend/main.go:797`；`handlers.GetOrderAgreement` | 复用同一 helper（一致性验证） |
| `PUT /api/orders/:id/amounts` | `backend/main.go:431`；`handlers.UpdateOrderAmounts` | 复用同一 helper（一致性验证，不改金额逻辑） |
| `GET /api/merchant/orders` | `backend/main.go:458`；`handlers.ListMerchantOrders` | 复用同一 helper，商户直属员工可见本商户订单 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3757/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`/`contract-tokens --lint-plan`），未运行 Go 编译/测试/全量 pre-ready/未创建 worktree；运行期证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 执行。盲区：Go 路由测试使用 `testutil.TestActor` 直接注入 JWT claims（覆盖 handler/DB 查询/响应，不经过 IAM 发放 token/真实网络）；`GetOrderAgreement` 在无模板 fixture 下走既有 not_uploaded 200 分支；真实预生产登录点切换由验收阶段人工确认（见 Out of Scope）。
- **执行顺序**：先改核心文档 `api.md` / `permissions.md` → 新增 `order_visibility_3757_test.go` 并在未修代码上运行确认红样（记录 `tmp/red-3757.log`）→ 修改 `order_scope.go` + `warehouse.go` → 新增 `scripts/verify-3757.sh` → fix commit 后干净 worktree 执行 `bash scripts/verify-3757.sh all` → 生成 `docs/evidence/3757/evidence.json` 与 `docs/evidence/3757/pre-ready-3757.json`（evidence 由 `/work` 运行 pre-ready 生成并更新）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 商户直属员工订单可见范围 = 商户子树（`orders.tenant_id = tid`，覆盖全部网点），与 permissions.md #3234 D1 表、`GetVisibleOrgIDs` 及 ListOrders 历史行为一致 | Architect（Issue 验收建议 + permissions.md） | 已锁定：R1 商户根员工列表/详情/日志/协议/merchant list 一致；`oid == tid` 是结构判据非管理员凭据（#2687） | 若改反方向（限制列表为空）将违背权限矩阵且破坏商户直属员工工作流，回 Architect |
| D2 网点级 `site_admin`/`site_member`（`oid != tid`）保持 `tenant_id = tid AND org_id = orgID` 严格隔离，不因本单放大到租户 | Architect（Issue 验收建议 + #3515） | 已锁定：R2 网点级列表/详情/logs/agreement 跨网点 404；R3 既有 3515/2621 测试通过 | 无 |
| D3 空 `oid` 的 `site_admin`/`site_member` 列表与详情统一 fail-closed（`WHERE 1 = 0` / 空列表） | Architect（#2621 D9 与 #3515 既有 helper 语义） | 已锁定：ListOrders 复用 helper；R2 `EMPTY_ORG_LIST_COUNT=0`、`EMPTY_ORG_DETAIL_404=1` | 无 |
| D4 单一谓词纪律：`GetOrder` / `GetOrderLogs` / `loadAgreementOrder` / `ListMerchantOrders` / `UpdateOrderAmounts` / `ListOrders` 共用 `applyOrderVisibilityScope`；不改 `GetOrders`（`GET /api/orders`，顾客 MyLeases 与 #2621 既有员工分支） | Architect（#3515 D-1 + #2621） | 已锁定：helper 为唯一员工订单可见性判定；`GET /api/orders` 保持 #2621 既有行为并由 R3 `TestOrderVisibility2621` 守护 | 若发现 `GET /api/orders` 员工分支需同步另立 follow-up，不在本单静默扩张 |
| D5 核心文档先改：`docs/spec/api/api.md` §6.5/§6.5.1/§6.5.2/§6.13 与 `docs/spec/permissions.md` §3.2；`docs/spec/features.md` / `docs/spec/ui/ui.md` / `README.md` 核对无相关冲突不改 | Architect（core-doc-check 只读核对；precedent #3721/#3727 以 `[Core Update Required]` 处理） | 已锁定：R4 静态断言文档口径与旧短语移除 | 若其他核心文档发现冲突 → 回 Architect 补 Core Update |
| D6 测试夹具契约：新测试仅用 `testfixtures.SetupTestDB` / `testutil.SetDB` / `Seed*`，不写局部 DDL/连接；证据 runner 遵循 #3046（verify-lib、provenance、RESULT、token 唯一源为本文合同） | Architect（AGENTS.md 测试夹具契约 + #3046） | 已锁定：R1/R2/R3/R4 runner 对账；`check-test-fixtures.sh` 通过 | 无 |
| D7 标签与检查模块登记：`Tags: bug, code:go` 均在 selector 索引内，无 `WARN:CHECK_UNKNOWN_TAG`；selector 返回 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`；`checks_applied` 按此 5 模块写入；drop 模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED` | Architect | 已登记；无未知业务标签阻塞 | 无 |

## Out of Scope

- 不改 `backend/handlers/order.go` 的 `GetOrders`（`GET /api/orders`）员工分支、不改顾客 `MyLeases` 路径；不改 #2621 既有 `GET /api/orders` 行为与测试（仅由 R3 回归守护）。
- 不改 `GetBusinessRole` / `GetVisibleOrgIDs` / IAM 组织关系写入逻辑；不新增 IAM 调用或缓存。
- 不改 `warehouse.go` 的 `UpdateShipping` / `ConfirmDelivery` / `InspectReturn` / `AssessDamage` / `StaffCancelOrder` 等写操作业务逻辑（仅 `ListOrders` 复用可见性 helper）与任何金额/状态机/结算计算。
- 不改数据库 schema/migration、不新增字段/索引；不改前端（H5/weapp/PC）代码。
- 不运行全量 `go test ./...` / 全量 pre-ready / 全量 gate（analyze 只读；行级只跑定向测试与 `go build ./...`，全量回归由批次 gate 承担）。
- 不处理预生产真实登录点手工验收（由验收阶段人工确认）；不改历史证据目录或其他 Issue 文件。


*Model: DeepSeek V4.1 Flash 1214*

