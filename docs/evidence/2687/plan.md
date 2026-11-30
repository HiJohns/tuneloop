## Accepted Plan — #2687 [Follow-up] 商户根组织下的 `repair_technician` / `member` 仍被判 `merchant_admin`

Tags: code:go bug data-replay

Parent/来源：`#2681` 的验收缺口 Follow-up（`#2681` 已 `status:done`，fix `4f6093da1`，merge `fd36647ff` 在 `origin/develop`）。`#2686` 承接前端镜像与 `SyncOrganizations` 门控，本单只做**后端判定 + 绑定写入**。

### 现象与根因（代码 + 数据为据）

| # | 事实 | 依据（`origin/develop`，2026-11-29 核对） |
|---|---|---|
| 1 | `#2681` 只把 `role ∈ {STAFF, WORKER}` 前移到 `tid == oid` 之前，**`tid == oid ⇒ merchant_admin` 兜底仍在，且不区分角色码** | `backend/middleware/iam.go:656-661` |
| 2 | 商户直属成员（`users.org_id` = `merchants.org_id`）的 JWT `tid`（oid 所属租户根组织）就等于该商户 org → `tid == oid` 恒真；只要 `role` 不是 `STAFF/WORKER`，一律被升格为 `merchant_admin` | `backend/middleware/iam.go:624-661`；beaconiam `internal/auth/jwt.go:27-28`（`tid` = oid 所属租户根组织） |
| 3 | 商户级「维修师」邀请把 `repair_technician` 原样绑定到商户根组织 | `backend/handlers/member_invite_2114.go:399-407`（kind `repair_technician` → `role="repair_technician"`）、`backend/handlers/staff_invite.go:329-334`（`toIAMRole(invite.Role)` → bind 到 `invite.OrgID`） |
| 4 | 商户默认邀请 `role="member"`（未归一）同样写入 IAM 关系角色 | `backend/handlers/member_invite_2114.go:399-410`、`backend/services/role_templates.go:147-156`（未知码原样返回）、`backend/handlers/staff_invite.go:329`（**未**经 `NormalizeIAMRelationRole`） |
| 5 | beaconiam 侧 `BindUser` 把 `req.Role` 原样落库，不归一 | `../beaconiam/internal/handler/org_handler.go`（`BindUser`） |
| 6 | **预生产快照实测**（只读）：商户根组织的 `user_org_relations.role` 分布 = `member` 64 行/53 人、`repair_technician` 3 行/3 人、`STAFF` 7、`ADMIN` 3、`OWNER` 3 —— 前两者当前全部被判 `merchant_admin` | 见 `## Input Truth` 的 SQL 与结果 |

**结论**：越权面 = 商户根组织下 `role ∉ {OWNER, ADMIN}` 的全部成员（本次实测 67 行 / 56 人）。修复 = 把 `merchant_admin` 收敛为**只认 IAM 关系角色 `OWNER`/`ADMIN`**，其余（`STAFF`/`WORKER` 已由 `#2681` 判 `site_member`；`repair_technician`、`member`、任意未知码）一律不返回 `merchant_admin`；同时把「写入 IAM 的关系角色」在 `bindInvitee` 处归一，避免继续产生非白名单行。

### 变更点

1. **判定白名单（唯一判据）** `backend/middleware/iam.go` `GetBusinessRole`：
   - 把 `if tid == oid { return merchant_admin }` 改为 **`if tid == oid && (role == "OWNER" || role == "ADMIN") { return merchant_admin }`**（保留既有 `STAFF/WORKER → site_member`、`ADMIN + tid!=oid → site_admin`、`NAMESPACE_ADMIN`/`tid==""`/`PLATFORM_ROOT_ORG_ID`/`USER`/空 role 全部前置分支）。
   - 注释写明：`tid == oid` 只是「商户根组织」的结构特征，**不是**管理员凭据；`member`/`repair_technician`/未知码在根组织下落入最终 `site_member`。
2. **绑定写入归一** `backend/handlers/staff_invite.go` `bindInvitee`：
   - `iamRole := toIAMRole(invite.Role)` → **`iamRole := services.NormalizeIAMRelationRole(toIAMRole(invite.Role))`**（商户级与网点级两条 bind 路径共用同一变量，均生效）。
   - 结果：`member`/`user`/`merchant_member` 等业务码 → `STAFF`；`merchant_admin` → `OWNER`；`site_admin` → `ADMIN`；`repair_technician` 保持。
3. **回归护栏** `backend/middleware/business_role_2687_test.go`（新）：
   - R1 负例矩阵：`role=member` / `repair_technician` / `merchant_admin` / `tenant_admin` / `unknown_code` 且 `tid==oid` → `site_member`，并硬断言 `got != merchant_admin`；
   - R2 正例/回归矩阵：`OWNER`/`ADMIN` + `tid==oid` → `merchant_admin`；`STAFF`/`WORKER` + `tid==oid` → `site_member`（`#2681` 不回归）；`ADMIN`/`STAFF`/`OWNER` + `tid!=oid` → `site_admin`/`site_member`/`site_member`；`NAMESPACE_ADMIN`、`fn namespace_admin`、`tid==""`、`PLATFORM_ROOT_ORG_ID`、`USER`、空 role 逐一回归。
4. **绑定 payload 断言** `backend/handlers/staff_invite_role_2687_test.go`（新）：复用 `installFakeIAM2540`（`backend/handlers/user_activate_role_2540_test.go:118`）捕获真实 bind body，逐个邀请角色断言 `role ∈ {OWNER, ADMIN, STAFF, repair_technician}`，负例：任一次 bind 出现 `member`/`user`/`merchant_admin` → FAIL。
5. **证据生成器** `scripts/verify-2687.sh`（r1–r5）+ 关系角色存量盘点 fixture `scripts/fixtures/iam-relation-roles-2687.psv`（预生产快照只读查询结果，含查询与 provenance 注释）。

### 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `backend/middleware/iam.go:659` 行为面（无既有单测断言 `role=member/repair_technician + tid==oid`） | 任意非 `STAFF/WORKER` 角色 + `tid==oid` → `merchant_admin` | 仅 `OWNER`/`ADMIN` → `merchant_admin`；`member`/`repair_technician`/未知码 → `site_member` | 本单根因（`tid==oid` 兜底升格任意角色码） |
| `backend/middleware/business_role_2681_test.go` R1–R5 | `STAFF/WORKER` root→site_member；`OWNER/ADMIN` root→merchant_admin；`ADMIN` site→site_admin；`STAFF/WORKER` site→site_member；系统/平台/顾客语义 | **保持不变**（R2 在本单新矩阵中重复校验） | 本单只收紧 `tid==oid` 的非 `OWNER/ADMIN` 面 |
| `backend/handlers/platform_staff_1795_test.go`、`backend/handlers/instrument_loss_2515_test.go`（`role=ADMIN` + `tid==oid`） | `merchant_admin` / 全量可见 | **保持不变** | `ADMIN` 仍在白名单内 |
| `backend/handlers/dashboard_stats_2005_test.go:142`（`role=ADMIN` + `tid==oid`） | `merchant_admin` | **保持不变** | 同上 |
| `backend/handlers/repair_service_reassign_2229_test.go:215`、`repair_service_test.go:448`、`repair_service_receive_2116_test.go:205`、`repair_service_2513_test.go:137,146`（fixture `Role:"merchant_admin"`） | 期望不变 | **期望值不变**：其中 2229:215 为 `tid==oid`，`business_role` 变 `site_member`，但该路径（`repair_service_admin_2129.go`）不读 `GetBusinessRole`，靠 `oid → merchants.org_id` 解析商户；其余均为 `tid!=oid`（`NewTenantIDs` 的 tenant/org 不同），改动前后同为 `site_member` | 审计已逐个核对，无需翻转；R2/R4 运行既有用例确认 |
| **合计翻转既有断言：0 处**（新增矩阵才是新合同） | — | — | — |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 商户根组织非管理员角色不再升格为 `merchant_admin` | `backend/middleware/iam.go` `backend/middleware/business_role_2687_test.go` | `middleware.GetBusinessRole(ctx)`（claims 经上下文键注入；`go test ./middleware -run TestGetBusinessRole_2687`） | `tid==oid==商户根 org`；`role ∈ {member, repair_technician, merchant_admin, tenant_admin, unknown_code}`；`fn_roles=nil`；`PLATFORM_ROOT_ORG_ID` 不含该 org | backend（纯函数） | 5 个负例全部 `site_member`；`NON_ADMIN_ROLE_HITS=0`（无一行 `merchant_admin`） | R1 |
| R2 商户管理员白名单与既有语义不回归 | `backend/middleware/business_role_2687_test.go`（并复跑 #2681 既有矩阵） | `bash scripts/verify-2687.sh r2`（内部 `go test ./middleware -run TestGetBusinessRole -count=1 -v`） | `OWNER`/`ADMIN` + `tid==oid`；`STAFF`/`WORKER` + `tid==oid`；`ADMIN`+`tid!=oid`；`STAFF`/`OWNER`+`tid!=oid`；`NAMESPACE_ADMIN`；`fn namespace_admin`；`tid==""`；`oid=PLATFORM_ROOT_ORG_ID`；`USER`；空 role | backend（纯函数） | `P_OWNER_ROOT=merchant_admin`、`P_ADMIN_ROOT=merchant_admin`、`REG_*=期望值`、`MATRIX_FAIL=0`、既有 `#2681` 矩阵 13 例全 PASS | R2 |
| R3 `bindInvitee` 写入 IAM 的关系角色落在白名单 | `backend/handlers/staff_invite.go` `backend/handlers/staff_invite_role_2687_test.go` | `bindInvitee(db, invite, user, opts)`（商户级 `SiteID=nil`；fake IAM 捕获 `PUT …/bind` body） | 邀请 `Role ∈ {member, merchant_member, merchant_staff, repair_technician, merchant_admin, site_admin, user}` | backend（集成，一次性 PG + fake IAM） | `BIND_member=STAFF`、`BIND_merchant_member=STAFF`、`BIND_merchant_staff=STAFF`、`BIND_repair_technician=repair_technician`、`BIND_merchant_admin=OWNER`、`BIND_site_admin=ADMIN`、`BIND_user=STAFF`、`BIND_NON_WHITELIST=0` | R3 |
| R4 构建 / vet / 定向编译不回归 | `backend/middleware/iam.go` `backend/handlers/staff_invite.go` | `bash scripts/verify-2687.sh r4` | 修后干净树（fix commit） | backend | `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`MIDDLEWARE_TEST_EXIT=0`、`HANDLERS_TARGETED_EXIT=0` | R4 |
| R5 关系角色存量盘点（受影响行数）与白名单一致 | `scripts/fixtures/iam-relation-roles-2687.psv` `scripts/verify-2687.sh` | `bash scripts/verify-2687.sh r5` | 预生产快照只读盘点（`user_org_relations` × `merchants.org_id`） | data（只读快照） | `PROVENANCE_OK=1`、`QUERY_PRESENT=1`、`ADMIN_ROLES=OWNER,ADMIN`、`ADMIN_RELATIONS_CONSISTENT=1`、`NO_ADMIN_IN_AFFECTED=1`、`AFFECTED_RELATIONS_GT_0=1`、`MATRIX_CONSISTENT=1` | R5 |

### G0 Golden Acceptance

| 行 | fixture（精确输入） | entry（生产入口） | artifact | 断言（首行 provenance + token） | 负例 |
|---|---|---|---|---|---|
| R1 | 上下文键 `role/tid/oid/fn_roles`；`tid=oid=bd6b…01`（商户根），`PLATFORM_ROOT_ORG_ID` 未指向它；5 个非管理员角色 | `middleware.GetBusinessRole(ctx)` | `docs/evidence/2687/R1-merchant-root-negative.txt` | `# commit=<fix> # dirty=false`；`BR2687_CASE=N_* got=site_member`；`NON_ADMIN_ROLE_HITS=0`；`# RESULT=PASS` | 任一 `N_* got=merchant_admin` 或 `NON_ADMIN_ROLE_HITS>0` → FAIL；修复前同一用例全部 `merchant_admin`（`R1-red-prefix.txt`）故非恒真 |
| R2 | 同上；`OWNER`/`ADMIN`/`STAFF`/`WORKER`/系统/平台/顾客组合 | 同上（并复跑 `#2681` 矩阵） | `docs/evidence/2687/R2-merchant-admin-regression.txt` | `P_OWNER_ROOT=merchant_admin`；`P_ADMIN_ROOT=merchant_admin`；`REG_STAFF_ROOT=site_member`；`REG_WORKER_ROOT=site_member`；`REG_ADMIN_SITE=site_admin`；`REG_STAFF_SITE=site_member`；`MATRIX_FAIL=0`；`#2681` 矩阵 `BR_CASE` 13 例 `ok=1` | 任一 `P_*≠merchant_admin`、任一 `REG_*` 与期望不符、或 `#2681` 任一 `ok=0` → FAIL |
| R3 | 一次性 PG（`127.0.0.1:15433`）+ fake IAM；`merchants(org_id=…)` + `users` + 7 个商户级 `staff_invites`（`SiteID=nil`，`OrgID=merchant org`） | `bindInvitee` → `PUT /api/v1/organizations/:org/users/:user/bind` | `docs/evidence/2687/R3-bind-role-normalization.txt` | `BIND_CASE=<invite.role> bind=<role> in_whitelist=<0|1>` 逐行；`BIND_NON_WHITELIST=0`；`BIND_TOTAL=7`；`# RESULT=PASS` | 任一 bind body `role="member"`/`"user"`/`"merchant_admin"` 或 `in_whitelist=0` → FAIL |
| R4 | 修后干净树（fix commit 之上，`tmp/gobuild` + `tmp/gocache`） | `go build ./...` / `go vet ./middleware` / `go test ./... -run '^$'`（编译冒烟）/ 定向测试 | `docs/evidence/2687/R4-build-test.txt` | `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`MIDDLEWARE_TEST_EXIT=0`、`HANDLERS_TARGETED_EXIT=0` | 任一 `≠0` → FAIL |
| R5 | `scripts/fixtures/iam-relation-roles-2687.psv`（预生产快照只读盘点，含 SQL 与 `captured_at`） | `bash scripts/verify-2687.sh r5` | `docs/evidence/2687/R5-relation-role-inventory.txt` | `PROVENANCE_OK=1`、`QUERY_PRESENT=1`、`ADMIN_ROLES=OWNER,ADMIN`、`ADMIN_RELATIONS_CONSISTENT=1`、`NO_ADMIN_IN_AFFECTED=1`、`AFFECTED_RELATIONS_GT_0=1`、`MATRIX_CONSISTENT=1`、`# RESULT=PASS` | fixture 缺 provenance/SQL、`merchant_root_relations > relations`、`NO_ADMIN_IN_AFFECTED` 非 1（即受影响集合混入 `OWNER`/`ADMIN`）→ FAIL |

> R5 断言的是一致性关系（根组织行 ≤ IAM 全量行、管理员行只来自 `OWNER`/`ADMIN`、受影响行数 > 0），数字本身随 fixture 记录，不写死在脚本逻辑里。2026-11-29 本次 capture 的派生值：`ADMIN_RELATIONS=6`、`AFFECTED_ROLES=member,repair_technician`、`AFFECTED_RELATIONS=67`（56 人）。

### Input Truth & Tool Preflight

- **Source of truth**：`origin/develop`。开工前 `git fetch origin --prune`；`git merge-base --is-ancestor fd36647ff HEAD` 必须为真（`#2681` 判定顺序已在树内），否则 `/work` HOLD（`dependency_blocked`），禁止用旧顺序取证。
- **判定点**：`backend/middleware/iam.go:624-661`（`GetBusinessRole` 唯一判定）；claims 注入键 `ContextKeyRole`/`ContextKeyTenantID`/`ContextKeyOrgID`/`ContextKeyFunctionalRoles`（同文件 `:39-53`、`:469-516`）。
- **JWT 语义**：`tid` = oid 所属**租户根组织**（beaconiam `internal/auth/jwt.go:27-28`），`role` = IAM 关系角色。商户 org 为根组织时 `tid==oid` 恒真 —— 这正是本缺陷的触发结构。
- **角色取值权威**：`services.IAMRelationRoles = {OWNER, ADMIN, STAFF, repair_technician}`（`backend/services/role_templates.go:127-137`）；`ToIAMRole` 对未知码原样返回（`:140-156`），故写入前必须 `NormalizeIAMRelationRole`（`:158-166`，未知码回落 `STAFF`）。
- **存量数据（预生产快照，只读，2026-11-29 capture）**：
  - 商户根 org 列表：`tuneloop_pre_snapshot` → `SELECT org_id FROM merchants`（4 行：`bfce6c6d…`, `bd6bfa4b…`, `3cfa99da…`, `04bfefad…`；四者 `parent_id IS NULL`，即租户根组织 → `tid==oid`）。
  - `beaconiam_pre_snapshot`：`SELECT role, count(*), count(DISTINCT user_id) FROM user_org_relations WHERE is_active AND org_id IN (<merchants.org_id>) GROUP BY role` → `member 64/53`、`STAFF 7/7`、`ADMIN 3/3`、`OWNER 3/3`、`repair_technician 3/3`。
  - 全库分布（对照）：`member 64`、`STAFF 13`、`ADMIN 7`、`repair_technician 3`、`OWNER 3`、`staff`(小写) 1；非白名单合计 65 行。
  - 开发库（`dev`）不可用于本盘点：`beaconiam_debug` 仅 20 个 org，与 `tuneloop_debug.merchants.org_id`（63 行）无交集（join 结果 0 行，疑似测试数据），故 R5 fixture 以预生产快照为准；**若预生产不可达 → `/work` 以 `input_gap` 升级，禁止编造数字**。
- **损坏输入拒绝**：`role==""`/`USER` 仍 `customer`；`tid==""` → `system_admin`（`tid==oid` 不成立）；`role="staff"`（小写，存量 1 行且在网点 org）仍 `site_member`，不得升格；`role="merchant_admin"` 等业务码**不再**是管理员别名。
- **测试前置**：一次性 PostgreSQL `127.0.0.1:15433`（`scripts/lib-2341-env.sh` 的 `require_pg`），`TUNELOOP_TEST_DB=tuneloop_test_local`；fake IAM 用 `services.SetIAMInternalURLForTesting`（复用 `installFakeIAM2540`，`backend/handlers/user_activate_role_2540_test.go:118-151`）。
- **工具盲区（披露）**：① 纯函数测试不覆盖 HTTP 中间件装配（`#2681` 已同口径，本单沿用）；② R5 是**只读盘点快照**，预生产后续新增邀请不会自动反映 —— 脚本断言一致性关系，capture 时间与 SQL 记录在 fixture 头部；③ 无 UI/前端面（`#2686` 负责），本单无渲染证据需求。
- **重命令前置**：`go build ./...`、`go test`、`go vet` 经 `heavy-run.sh --scope host`（AGENTS #2651）；单 Issue 只跑定向测试 + 编译冒烟，全量由批次 gate 承担。

### Decision Lock

| ID | 决策项 | 责任人 | 锁定值 | 未锁定/偏离时的处理 |
|---|---|---|---|---|
| D1 | `merchant_admin` 白名单 | Architect | 仅 IAM 关系角色 `OWNER`、`ADMIN`（**精确大写匹配**）；`STAFF`/`WORKER` 走 `site_member`；`member`/`repair_technician`/任意未知码走 `site_member` | 偏离 → 阻塞实现，回 Architect |
| D2 | 大小写与业务码别名 | Architect | 不引入 case-folding，不把 `merchant_admin`/`tenant_admin`/`organization_admin` 等业务码作为管理员别名（预生产存量无此类行；`user` 小写存量行必须仍是 `site_member`） | 若实现期发现预生产根组织存在非 `OWNER/ADMIN` 的**管理员语义**行 → `plan_gap`，另立 backfill/别名 Issue |
| D3 | `sys_perm` 显式授权兜底 | Architect | **不实现**（正文「或经 `RequireSysPerm` 等显式授权」为可选项）；`merchant_admin` 只由关系角色决定 | 需要的权限面 → 另立 Issue |
| D4 | 绑定写入归一位置 | Architect | 只在 `bindInvitee`（`NormalizeIAMRelationRole(toIAMRole(invite.Role))`）；**不**在 `IAMClient` 层全局归一（会影响 AddMember/站点转移/transit backfill 的既有语义与降权风险），其余调用点由 D1 白名单 fail-safe 兜底，数据卫生另立 `#2690` | 若审计要求全局收口 → 回 Architect 更新 Files/矩阵（或按 `#2690` 处理） |
| D5 | 可见面变化 | Architect | 商户根组织 `member`/`repair_technician` 由 `merchant_admin` 收敛为 `site_member`：`GetVisibleOrgIDs` 从 `{oid + 后代}` 收窄为 `{oid}`。与 `#2681` D3 同一取舍，**不改**任何 handler 门控 | 若某业务流程确需跨网点只读 → 另立 Issue（`merchant_staff` 取值，见 `#2681` D2） |
| D6 | 文档面 | Architect | 本单不改核心文档：`business_role` 判定表未在任何核心文档定义（`docs/spec/api/api.md` 只在 `:2669` 消费 `business_role`），前端口径由 `#2686` 更新 `api.md`/`ui.md` | 若审计认定需固化判定表 → 回 Architect 追加 Core Update |
| D7 | 证据形态 | Architect | 判定行为 `go test` 机器 token；绑定行为 fake IAM 捕获真实 payload；数据面为只读盘点 fixture + 派生一致性断言；红绿实证用「修前 `iam.go` + 新用例 → FAIL」留存 `R1-red-prefix.txt` | 阻塞实现 |

## Bug Reflection Matrix

| 维度 | 反思（本缺陷暴露的流程问题） | 本单落实 |
|---|---|---|
| 兜底即真相 | `#2681` 只前移了两个已知角色码，却把「`tid==oid` ⇒ 管理员」这一**结构性兜底**留作真相来源，导致任何新角色码自动继承管理员权限 | D1 把兜底改成**白名单**（`OWNER`/`ADMIN`），未知码默认最小权限；R1 用 5 个非管理员码做负例 |
| 代码与数据脱节 | 缺陷依据来自「角色码会是什么」的推测，而不是线上实际取值 | Input Truth 记录预生产只读盘点的真实分布（`member` 64/53、`repair_technician` 3/3、`OWNER` 3、`ADMIN` 3、`STAFF` 7）；R5 把盘点落成可复核 artifact |
| 写入口未归一 | 业务角色码被当关系角色写入 IAM（`member`），既污染数据又放大判定面 | D4 在 `bindInvitee` 补 `NormalizeIAMRelationRole`；R3 断言 fake IAM 捕获的真实 bind payload 落在白名单 |
| 同类只修一半 | 同类问题散落多处（前端镜像、`SyncOrganizations`、其它 bind 调用点） | 前端/门控归 `#2686`；其余 bind 调用点归 `#2690`（本单 D4 已 fail-safe 兜底），均在同日登记 |
| 测试替身失真 | 既有用例用业务码（`merchant_admin`）当 JWT 关系角色，掩盖了真实 claim 形态 | 新用例统一用 IAM 关系角色字面量（`OWNER`/`ADMIN`/`STAFF`/`member`/`repair_technician`），并对既有 fixture 逐个核对（翻转 0 处） |
| 数据面后果未声明 | 判定收紧会改变 `GetVisibleOrgIDs` 可见面 | D5 显式声明 `member`/`repair_technician` 由「商户根 + 后代」收窄为「商户根」，不改 handler 门控 |
| 验收面漂移 | `#2681` 的冻结合同只覆盖 `STAFF/WORKER`，缺口以 Follow-up 形式登记时若不写清判定表，下一单仍会各自发挥 | 本单 D1 给出完整判定表（角色 × tid/oid × 期望 `business_role`），R1/R2 双向覆盖 |
| 只测正路 | 历史用例只证明「管理员仍是管理员」，没有证明「非管理员不得是管理员」 | R1 以 5 个非管理员码做负例 + `NON_ADMIN_ROLE_HITS=0`，红样本（`R1-red-prefix.txt`）证明确曾命中 |

### Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2687/R1-merchant-root-negative.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false # issue=2687` |
| `docs/evidence/2687/R1-red-prefix.txt` | `# build=1.0.<base短码> # commit=<base完整哈希> # dirty=false` + 次行标注「修前复现」 |
| `docs/evidence/2687/R2-merchant-admin-regression.txt` | 同上（fix commit） |
| `docs/evidence/2687/R3-bind-role-normalization.txt` | 同上（fix commit） |
| `docs/evidence/2687/R4-build-test.txt` | 同上（fix commit） |
| `docs/evidence/2687/R5-relation-role-inventory.txt` | 同上（fix commit）+ `# source=preprod-snapshot` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Out of Scope

- 前端镜像与门控（`frontend-pc/src/App.jsx`、`StaffManagement.jsx`、`SiteManagement.jsx`）与后端 `SyncOrganizations` 的 `tid == oid` 门控 → `#2686`。
- `IAMClient.BindUserToOrganization*` 全局归一、其余 bind 调用点（AddMember / 站点转移 / transit backfill）的写入归一与存量关系行 backfill → `#2690`。
- 新增 `merchant_staff` 这一 `business_role` 取值（`#2681` D2）。
- `GetVisibleOrgIDs` / `ApplyOrgScope` 的可见面再设计（D5 只记录后果）。
- 预生产/生产部署与真机复核（ops/发布侧）。
- `user_org_relations` 任何写操作（本单只读盘点，红线：不得自行改库）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2687.sh r1` | `docs/evidence/2687/R1-merchant-root-negative.txt` | exit 0；grep `N_MEMBER_ROOT=site_member`、`N_REPAIR_TECH_ROOT=site_member`、`N_MERCHANT_ADMIN_CODE_ROOT=site_member`、`N_TENANT_ADMIN_CODE_ROOT=site_member`、`N_UNKNOWN_ROOT=site_member`、`NON_ADMIN_ROLE_HITS=0` | PASS | 任一 `N_*≠site_member` 或 `NON_ADMIN_ROLE_HITS>0` → FAIL | dev |
| R2 | `bash scripts/verify-2687.sh r2` | `docs/evidence/2687/R2-merchant-admin-regression.txt` | exit 0；grep `P_OWNER_ROOT=merchant_admin`、`P_ADMIN_ROOT=merchant_admin`、`REG_STAFF_ROOT=site_member`、`REG_WORKER_ROOT=site_member`、`REG_ADMIN_SITE=site_admin`、`REG_STAFF_SITE=site_member`、`REG_OWNER_SITE=site_member`、`MATRIX_FAIL=0`、`LEGACY_2681_FAIL=0` | PASS | 任一 token 与期望不符，或 `#2681` 矩阵出现 `ok=0` → FAIL | dev |
| R3 | `bash scripts/verify-2687.sh r3` | `docs/evidence/2687/R3-bind-role-normalization.txt` | exit 0；grep `BIND_member=STAFF`、`BIND_merchant_member=STAFF`、`BIND_merchant_staff=STAFF`、`BIND_repair_technician=repair_technician`、`BIND_merchant_admin=OWNER`、`BIND_site_admin=ADMIN`、`BIND_user=STAFF`、`BIND_NON_WHITELIST=0` | PASS | 任一 bind `role` 不属 `{OWNER, ADMIN, STAFF, repair_technician}`（含 `member`/`user`/`merchant_admin`）→ FAIL | dev |
| R4 | `bash scripts/verify-2687.sh r4` | `docs/evidence/2687/R4-build-test.txt` | exit 0；grep `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`MIDDLEWARE_TEST_EXIT=0`、`HANDLERS_TARGETED_EXIT=0` | PASS | 任一 `≠0` → FAIL | dev |
| R5 | `bash scripts/verify-2687.sh r5` | `docs/evidence/2687/R5-relation-role-inventory.txt` | exit 0；grep `PROVENANCE_OK=1`、`QUERY_PRESENT=1`、`ADMIN_ROLES=OWNER,ADMIN`、`ADMIN_RELATIONS_CONSISTENT=1`、`NO_ADMIN_IN_AFFECTED=1`、`AFFECTED_RELATIONS_GT_0=1`、`MATRIX_CONSISTENT=1` | PASS | fixture 缺 provenance/SQL、`merchant_root_relations>relations`、`NO_ADMIN_IN_AFFECTED` 非 1（即受影响集合混入 `OWNER`/`ADMIN`）→ FAIL | dev |

### Files（变更文件清单）

- `backend/middleware/iam.go`
- `backend/middleware/business_role_2687_test.go`
- `backend/handlers/staff_invite.go`
- `backend/handlers/staff_invite_role_2687_test.go`
- `scripts/verify-2687.sh`
- `scripts/fixtures/iam-relation-roles-2687.psv`
- `docs/evidence/2687/plan.md`
- `docs/evidence/2687/claim-base.json`
- `docs/evidence/2687/R1-merchant-root-negative.txt`
- `docs/evidence/2687/R1-red-prefix.txt`
- `docs/evidence/2687/R2-merchant-admin-regression.txt`
- `docs/evidence/2687/R3-bind-role-normalization.txt`
- `docs/evidence/2687/R4-build-test.txt`
- `docs/evidence/2687/R5-relation-role-inventory.txt`
- `docs/evidence/2687/evidence.json`
- `docs/evidence/2687/pre-ready-2687.json`

### Dependencies

无

（说明：无代码前置；判定顺序修正已合入 `origin/develop`，前端镜像/门控与其余 bind 调用点由后续 Issue 承担，均不阻塞本单。）

### Workload

- Size: M
- Basis: 2 个实现文件（middleware 判定 + invite 绑定）+ 2 个测试文件 + 1 个证据脚本 + 1 个盘点 fixture + 7 个证据产物 + evidence.json + gate 报告；无 migration、无跨仓依赖；重命令为 1 次 `go build ./...` + 定向 `go test`（middleware/handlers）
- Confidence: high（判定为纯函数；绑定路径有现成 fake IAM 捕获器可复用；数据盘点已完成）


*Model: DeepSeek V4.1 Flash 1017*

