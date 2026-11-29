## Accepted Plan — #2690 [Follow-up] IAM bind 关系角色未统一归一（bindInvitee 之外的调用点）

Tags: code:go bug

来源：`#2687` 的「同类扫描」遗留（`#2687` 已在 `bindInvitee` 补归一，并把判定白名单收敛为 `OWNER`/`ADMIN`；本单收口**写入侧**的其余调用点）。

### 根因（代码为据，`origin/develop` 2026-11-29）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 关系角色白名单唯一权威是 `services.IAMRelationRoles = {OWNER, ADMIN, STAFF, repair_technician}`，`ToIAMRole` 对未知码**原样返回** | `backend/services/role_templates.go:127-156` |
| 2 | `NormalizeIAMRelationRole` 存在，但只有 3 处调用（`#2687` 的 `bindInvitee`、`user_staff.go:734`、`bulk_import_accounts.go:307`），**多数写入口未用** | `grep -rn 'NormalizeIAMRelationRole' backend --include='*.go'` |
| 3 | 4 个 IAM 关系角色写入口（`BindUserToOrganization`、`BindUserToOrganizationWithToken`、`UpdateUserRoleInOrg`、`UpdateUserRoleInOrgWithToken`）**都把 `role` 原样下发** | `backend/services/iam_client.go:1408-1418`、`:1681-1691`、`:1538-1548`、`:1704-1714` |
| 4 | 调用方把**任意**角色码传入：`UpdateMemberRole` 的 `role`/`roles` 只做 `normalizeRole`（仅映射 `Manager`/`Staff`），随后 `toIAMRole` 原样返回；`AddMember`、`MerchantAddMember`、`transit_site_admin` 同理 | `backend/handlers/site_member.go:186-216`、`:414-423`、`site_member_common.go:326`、`merchant_member.go:380-392`、`:527-542`、`transit_site_admin.go:487` |
| 5 | 后果：`user_org_relations.role` 出现非白名单取值。预生产快照实测：非白名单 65 行（`member` 64 + 小写 `staff` 1）；`#2687` 已让判定 fail-safe（不再升格管理员），但数据仍被持续写入 | `#2687` Input Truth；`beaconiam_pre_snapshot` 只读盘点 |

**结论**：这是**同一根因的第二层** —— 判定层已收敛，写入层仍散落。修复 = 把归一收敛到 `services` 的**唯一写入口**（4 个 IAM 角色写方法），并让 `NormalizeIAMRelationRole` 对 IAM 关系角色做大小写规范化（IAM 侧 `roleToPermission` 本就大小写不敏感），未知码一律回落 `STAFF`（最小权限）。

### 变更点

1. **归一函数加固** `backend/services/role_templates.go` `NormalizeIAMRelationRole`：
   - `TrimSpace` 后先按 IAM 关系角色**大小写不敏感**规范化：`OWNER`/`ADMIN`/`STAFF` → 大写规范码，`repair_technician`（任意大小写）→ `repair_technician`；
   - **不做**业务码 → 管理员映射（`merchant_admin`/`tenant_admin`/`site_admin` 等仍回落 `STAFF`，映射是 `ToIAMRole` 的职责，避免在兜底处意外升权）；
   - 空值/未知码 → `STAFF`（保持现有语义）。
2. **写入口收口** `backend/services/iam_client.go`：4 个方法在构造请求体前统一 `role = NormalizeIAMRelationRole(role)`（`UpdateUserRoleInOrg*` 的 `UpdateUserRoleRequest.Role`、`BindUserRequest.Role`）。调用方**无需**再各自归一；`#2687` / `user_staff.go:734` / bulk import 的现有归一保持幂等。
3. **回归护栏**：
   - `backend/services/role_templates_2690_test.go`（新）：归一表驱动（规范码/大小写/业务码/空值/未知码）；
   - `backend/services/iam_client_bind_role_2690_test.go`（新）：fake IAM 捕获 4 个入口的 payload，断言 `role ∈ IAMRelationRoles`，负例：`member`/`user`/`merchant_admin` 原样下发 → FAIL；
   - `backend/handlers/site_member_role_normalize_2690_test.go`（新）：生产入口可达性 —— `PUT /api/sites/:id/members/:uid` 传 `role="member"` → IAM `/role` payload = `STAFF`，且**本地** `site_members.role` 仍是业务码 `member`（本地/关系角色语义分离，不误改本地）。
4. **证据生成器** `scripts/verify-2690.sh`（r1–r5）。

### 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `backend/services/bulk_import_accounts_2540_test.go:213-216` | `NormalizeIAMRelationRole(ToIAMRole("tenant_admin"))=="STAFF"`；`("")`/`("user")`→`STAFF`；`("ADMIN")`→`ADMIN` | **全部保持**（`tenant_admin`/`user`/空值仍 `STAFF`；`ADMIN` 仍 `ADMIN`） | 加固只增加大小写规范化与已有码的规范化，不改变这些取值 |
| `backend/handlers/user_activate_role_2540_test.go:301-307`、`merchant_admin_confirm_role_2540_test.go:79-95` | bind payload 角色 ∈ 白名单 / `==OWNER` | **保持**（已传规范码） | 归一幂等 |
| `backend/handlers/user_site_transfer_2466_test.go:236,253` | `bindRoles()==["STAFF"]` / `["ADMIN"]` | **保持** | 同上 |
| `backend/services/iam_client_role_contract_2461_test.go`（`STAFF`/`ADMIN` payload 断言） | 请求体 `role` 精确值 | **保持** | 规范码经归一无变化 |
| **合计翻转既有断言：0 处** | — | — | 新增表驱动才是新合同 |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 归一函数对 IAM 关系角色大小写规范化、业务码回落最小权限 | `backend/services/role_templates.go` `backend/services/role_templates_2690_test.go` | `services.NormalizeIAMRelationRole`（`go test ./services -run TestNormalizeIAMRelationRole_2690`） | `OWNER`/`owner`/`Owner`/`ADMIN`/`admin`/`STAFF`/`staff`/`repair_technician`/`REPAIR_TECHNICIAN`/`merchant_admin`/`tenant_admin`/`site_admin`/`user`/`""`/`"  STAFF  "` | backend（纯函数） | 前 4 类规范化到规范码；业务码/未知码/空值 → `STAFF`；`NORMALIZE_CASES` 全 `ok=1`、`NORMALIZE_FAIL=0` | R1 |
| R2 4 个 IAM 角色写入口统一归一后的 payload | `backend/services/iam_client.go` `backend/services/iam_client_bind_role_2690_test.go` | `BindUserToOrganization` / `BindUserToOrganizationWithToken` / `UpdateUserRoleInOrg` / `UpdateUserRoleInOrgWithToken`（fake IAM 捕获 `PUT …/bind`、`PUT …/role`） | `role ∈ {member, user, site_member, merchant_admin, owner, ADMIN, repair_technician, ""}` × 4 入口 | backend（services 集成，fake IAM） | 每个 payload `role ∈ IAMRelationRoles`；`ENTRYPOINTS=4`；`BIND_NON_WHITELIST=0`；`ROLE_WRITE_RAW_UNKNOWN=0` | R2 |
| R3 生产入口可达性：成员改角色不再把业务码写进 IAM | `backend/handlers/site_member_role_normalize_2690_test.go` | `PUT /api/sites/:id/members/:uid`（router + fake IAM + 一次性 PG） | `{"role":"member"}`（当前 `normalizeRole` 原样 → `toIAMRole` 原样） | backend（handler 集成） | IAM `/role` payload `role=STAFF`；`site_members.role` 本地仍为 `member`；`UPDATE_ROLE_HTTP=200`；`IAM_ROLE_PAYLOAD=STAFF` | R3 |
| R4 构建 / vet / 定向编译不回归 | `backend/services/role_templates.go` `backend/services/iam_client.go` | `bash scripts/verify-2690.sh r4` | 修后干净树（fix commit） | backend | `BUILD_EXIT=0`、`VET_EXIT=0`、`SERVICES_TEST_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`HANDLERS_TARGETED_EXIT=0` | R4 |
| R5 结构不变量：角色写 HTTP 路径只在 `services/iam_client.go` | `backend/services/iam_client.go` | `bash scripts/verify-2690.sh r5` | 静态扫描 `backend/`（排除 `_test.go`） | backend（static） | `CLIENT_ROLE_WRITE_PATHS=4`、`HANDLER_RAW_ROLE_WRITE_PATHS=0`、`NORMALIZE_AT_ENTRYPOINTS=4` | R5 |

### G0 Golden Acceptance

| 行 | fixture（精确输入） | entry（生产入口） | artifact | 断言（首行 provenance + token） | 负例 |
|---|---|---|---|---|---|
| R1 | 15 个角色字面量（见矩阵触发状态） | `services.NormalizeIAMRelationRole` | `docs/evidence/2690/R1-normalize-table.txt` | `# commit=<fix> # dirty=false`；`NORMALIZE_CASE=<input> got=<role> ok=<0|1>` 逐行；`NORMALIZE_FAIL=0`；`# RESULT=PASS` | 任一 `ok=0`（如 `owner→STAFF`、`merchant_admin→OWNER`）→ FAIL |
| R2 | fake IAM（`SetIAMInternalURLForTesting`）；`IAM 内部 URL` 指向 httptest；组织/用户为随机 UUID | 4 个 `IAMClient` 角色写方法 | `docs/evidence/2690/R2-iam-entrypoints.txt` | `ENTRYPOINT_CASE=<method> input=<in> payload=<role> in_whitelist=<0|1>` 逐行；`ENTRYPOINTS=4`；`PAYLOAD_ROWS` = 4×8；`BIND_NON_WHITELIST=0`；`# RESULT=PASS` | 任一 payload 为 `member`/`user`/`merchant_admin` 或 `in_whitelist=0` → FAIL |
| R3 | 一次性 PG（`127.0.0.1:15433`）+ fake IAM；tenant/site/`site_members(role=site_member)`/user(`iam_sub` 非空)，请求 body `{"role":"member"}` | `PUT /api/sites/:id/members/:uid` | `docs/evidence/2690/R3-handler-reachability.txt` | `UPDATE_ROLE_HTTP=200`；`IAM_ROLE_PATH_HIT=1`；`IAM_ROLE_PAYLOAD=STAFF`；`LOCAL_SITE_MEMBER_ROLE=member`；`# RESULT=PASS` | IAM payload 仍为 `member`、或本地角色被改成 `STAFF`（本地/关系角色混淆）→ FAIL |
| R4 | 修后干净树（fix commit 之上，`tmp/gobuild` + `tmp/gocache`） | `go build ./...` / `go vet ./services` / `go test ./services -run '2690'` / 编译冒烟 | `docs/evidence/2690/R4-build-test.txt` | `BUILD_EXIT=0`、`VET_EXIT=0`、`SERVICES_TEST_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`HANDLERS_TARGETED_EXIT=0` | 任一 `≠0` → FAIL |
| R5 | 修后源码树（`backend/**/*.go`，排除 `_test.go`） | `bash scripts/verify-2690.sh r5` | `docs/evidence/2690/R5-write-path-invariant.txt` | `CLIENT_ROLE_WRITE_PATHS=4`、`HANDLER_RAW_ROLE_WRITE_PATHS=0`、`NORMALIZE_AT_ENTRYPOINTS=4` | 任一入口未调用归一、或 handler 出现裸 path 写入 → FAIL |

### Input Truth & Tool Preflight

- **Source of truth**：`origin/develop`（`#2687` 未合入时也成立：本单只改 `services` 层与 handler 测试，不依赖 `GetBusinessRole` 顺序）。开工前 `git fetch origin --prune`。
- **写入口清单**：`backend/services/iam_client.go` 的 4 个角色写方法（`BindUserToOrganization`、`BindUserToOrganizationWithToken`、`UpdateUserRoleInOrg`、`UpdateUserRoleInOrgWithToken`）；HTTP 路径字面量仅出现在本文件（`grep -rn 'users/%s/bind\|users/%s/role' backend --include='*.go'` 实测 7 行、均在本文件，其中 4 行携带 role）。
- **角色码权威**：`services.IAMRelationRoles`（`role_templates.go:127-137`）；beaconiam `internal/middleware/permission.go:53-66` 的 `roleToPermission` 用 `strings.ToUpper` 后匹配 `OWNER/ADMIN/NAMESPACE_ADMIN/CLIENT` → **大写规范化不改变 IAM 侧权限语义**。
- **既有归一调用**：`bindInvitee`（`#2687`）、`user_staff.go:734`、`bulk_import_accounts.go:307` —— 加固后保持幂等（规范码输入 → 同值输出）。
- **存量数据（只读）**：`beaconiam_pre_snapshot` 非白名单关系角色 65 行（`member` 64 + 小写 `staff` 1）；本单**不做**任何 DB 写/backfill（红线），仅把后续写入收敛。
- **测试前置**：`backend/services` 测试无需 DB（fake IAM httptest）；R3 需要一次性 PG（`scripts/lib-2341-env.sh` 的 `require_pg`，`127.0.0.1:15433`）。`UpdateMemberRole` 的 fake IAM 需同时响应 `/auth/token`、`/role-templates`、`/customer-permissions`（复用 `installFakeIAM2540` 的 mock 结构）。
- **损坏输入拒绝**：`role=""` → `STAFF`（不得写入空角色）；`role="merchant_admin"` → `STAFF`（**不**升 `OWNER`，业务码映射只允许在 `ToIAMRole` 调用点显式完成）。
- **工具盲区（披露）**：① 结构扫描（R5）只能证明「无裸 path」，不能证明未来新增调用方；保障来自写入口归一本身；② 存量 65 行不会自动消失（backfill 需 Owner 授权，见 Out of Scope）；③ 无 UI 面。
- **重命令前置**：`go build ./...`、`go test ./services`、`go vet` 经 `heavy-run.sh --scope host`（AGENTS #2651）。

### Decision Lock

| ID | 决策项 | 责任人 | 锁定值 | 偏离处理 |
|---|---|---|---|---|
| D1 | 收口位置 | Architect | `IAMClient` 的 4 个角色写方法（唯一收口）；调用点各自归一保留但成为冗余（幂等），**不新增**调用点归一义务 | 若要求继续按调用点归一 → 回 Architect |
| D2 | 业务码映射边界 | Architect | `NormalizeIAMRelationRole` **只**做 IAM 关系角色规范化 + 未知回落 `STAFF`；业务码→`OWNER`/`ADMIN` 映射仍只由 `ToIAMRole` 在调用点完成（避免兜底处升权） | 若要求归一函数兼做业务映射 → 另立 Issue（影响面大） |
| D3 | 大小写语义 | Architect | IAM 关系角色大小写不敏感规范化（与 beaconiam `roleToPermission` 一致）；小写 `user`/未知码仍 `STAFF` | 若要求严格大小写 → 回 Architect |
| D4 | 本地业务角色 | Architect | 本地 `site_members.role` / `users.role` / `merchant_members.role` **不改**（它们是业务码空间，与 IAM 关系角色分离） | 若要求本地也归一 → 另立 Issue（涉及前端/查询口径） |
| D5 | 存量清理 | Architect | 本单只读盘点，**不写库**；backfill 需 Owner 显式授权 + 独立 Issue（沿用 #2462 模式） | 越权写库 → 立即停止 |
| D6 | 证据形态 | Architect | 归一函数单测 + 4 入口 fake IAM payload + 1 条生产入口（`PUT …/members/:uid`）可达性 + 静态结构不变量；无 UI 行 | 阻塞实现 |

## Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 只在症状层修 | `#2687` 修了判定，写入侧仍持续生产脏关系角色 | D1 把归一收到 `IAMClient` 唯一写入口 |
| 兜底函数不兜底 | `NormalizeIAMRelationRole` 已存在但不是所有写入口都用 | R5 断言 4 个入口全部调用；R2 逐入口 payload 断言 |
| 兜底处升权 | 若归一函数把业务码映射成 `OWNER`，任何脏输入都会变管理员 | D2 明确归一函数不做业务映射；R1 负例 `merchant_admin → STAFF` |
| 大小写不一致 | IAM 侧大小写不敏感、tuneloop 侧严格匹配 → 同名角色两种结果 | D3 统一大小写规范化；R1 覆盖 `owner`/`ADMIN`/`REPAIR_TECHNICIAN` |
| 本地/关系角色混淆 | 本地业务码与 IAM 关系角色混为一谈（`site_member` vs `STAFF`） | D4 + R3 断言本地仍是 `member`、IAM 是 `STAFF` |
| 调用点各自发挥 | 各处 `toIAMRole(...)` 是否归一靠自觉 | D1 + R5 结构不变量（handler 不得自建写路径） |
| 数据未盘点 | 不知道脏行规模，无法判断影响 | Input Truth 记录非白名单 65 行；D5 明确不写库，backfill 另立 |
| 只有 happy path | 既有用例只覆盖规范码，无法发现原样下发 | R1/R2 负例覆盖业务码/空值/未知码 |

### Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2690/R1-normalize-table.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false # issue=2690` |
| `docs/evidence/2690/R2-iam-entrypoints.txt` | 同上 |
| `docs/evidence/2690/R3-handler-reachability.txt` | 同上 |
| `docs/evidence/2690/R4-build-test.txt` | 同上 |
| `docs/evidence/2690/R5-write-path-invariant.txt` | 同上 |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Out of Scope

- 存量 `user_org_relations` 非白名单行的 backfill / 清理（需 Owner 显式授权 + 独立 Issue，D5）。
- 本地业务角色（`users.role`、`site_members.role(s)`、`merchant_members.role`）的归一与前端口径（D4）。
- `NormalizeIAMRelationRole` 兼做业务码映射（D2）。
- 判定层 `GetBusinessRole` 的进一步收敛（`#2687` 已完成，前端镜像归 `#2686`）。
- 预生产/生产部署与真机复核（ops/发布侧）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2690.sh r1` | `docs/evidence/2690/R1-normalize-table.txt` | exit 0；grep `NORMALIZE_FAIL=0`、`NORMALIZE_OWNER=OWNER`、`NORMALIZE_lower_owner=OWNER`、`NORMALIZE_ADMIN=ADMIN`、`NORMALIZE_STAFF_TRIMMED=STAFF`、`NORMALIZE_REPAIR_UPPER=repair_technician`、`NORMALIZE_MERCHANT_ADMIN_CODE=STAFF`、`NORMALIZE_EMPTY=STAFF` | PASS | 任一 `NORMALIZE_*` 与期望不符（尤其 `NORMALIZE_MERCHANT_ADMIN_CODE=OWNER` 或 `NORMALIZE_lower_owner=STAFF`）→ FAIL | dev |
| R2 | `bash scripts/verify-2690.sh r2` | `docs/evidence/2690/R2-iam-entrypoints.txt` | exit 0；grep `ENTRYPOINTS=4`、`PAYLOAD_ROWS=32`、`BIND_NON_WHITELIST=0`、`RAW_UNKNOWN_PAYLOAD=0` | PASS | 任一 payload 不属 `{OWNER, ADMIN, STAFF, repair_technician}` → FAIL | dev |
| R3 | `bash scripts/verify-2690.sh r3` | `docs/evidence/2690/R3-handler-reachability.txt` | exit 0；grep `UPDATE_ROLE_HTTP=200`、`IAM_ROLE_PATH_HIT=1`、`IAM_ROLE_PAYLOAD=STAFF`、`LOCAL_SITE_MEMBER_ROLE=member` | PASS | IAM payload 为 `member`（未归一）或本地角色被改写为 `STAFF` → FAIL | dev |
| R4 | `bash scripts/verify-2690.sh r4` | `docs/evidence/2690/R4-build-test.txt` | exit 0；grep `BUILD_EXIT=0`、`VET_EXIT=0`、`SERVICES_TEST_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`HANDLERS_TARGETED_EXIT=0` | PASS | 任一 `≠0` → FAIL | dev |
| R5 | `bash scripts/verify-2690.sh r5` | `docs/evidence/2690/R5-write-path-invariant.txt` | exit 0；grep `CLIENT_ROLE_WRITE_PATHS=4`、`HANDLER_RAW_ROLE_WRITE_PATHS=0`、`NORMALIZE_AT_ENTRYPOINTS=4` | PASS | 任一入口缺 `NormalizeIAMRelationRole`，或 handler 出现裸写路径 → FAIL | dev |

### Files（变更文件清单）

- `backend/services/role_templates.go`
- `backend/services/iam_client.go`
- `backend/services/role_templates_2690_test.go`
- `backend/services/iam_client_bind_role_2690_test.go`
- `backend/handlers/site_member_role_normalize_2690_test.go`
- `scripts/verify-2690.sh`
- `docs/evidence/2690/plan.md`
- `docs/evidence/2690/claim-base.json`
- `docs/evidence/2690/R1-normalize-table.txt`
- `docs/evidence/2690/R2-iam-entrypoints.txt`
- `docs/evidence/2690/R3-handler-reachability.txt`
- `docs/evidence/2690/R4-build-test.txt`
- `docs/evidence/2690/R5-write-path-invariant.txt`
- `docs/evidence/2690/evidence.json`
- `docs/evidence/2690/pre-ready-2690.json`

### Dependencies

无

（说明：无代码前置；判定层收敛与 `bindInvitee` 归一已由前一单完成，本单只收口写入层。）

### Workload

- Size: M
- Basis: 2 个实现文件（`services` 归一 + 写入口）+ 3 个测试文件 + 1 个证据脚本 + 5 个证据产物 + evidence.json + gate 报告；无 migration、无跨仓依赖；重命令为 1 次 `go build ./...` + 定向 `go test ./services` / `./handlers`
- Confidence: high（写入口收敛在单一文件，4 个入口可逐一定位；fake IAM 捕获器与 handler fixture 均可复用）


*Model: DeepSeek V4.1 Flash 1017*

