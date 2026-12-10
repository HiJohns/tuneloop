## Accepted Plan (Rev 1)

Issue: #3257 — fix(iam): 关系角色只允许 OWNER/ADMIN/STAFF/member，禁止 customer role 写入（存量 5 行）
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,doc,migration,workflow" --files "backend/services/role_templates.go,backend/services/iam_client.go,backend/services/role_templates_3257_test.go,backend/services/iam_client_relation_role_3257_test.go,scripts/check-iam-relation-roles.sh,scripts/verify-3257.sh,docs/ops/user-cache-reconcile.md,docs/evidence/3257/plan.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`（cap 后保留；baseline `contract-check` 由本计划的 `## Evidence Contract` + `scripts/contract-tokens.sh --lint-plan` 直接覆盖）。
> - `WARN:CHECK_CAP` 丢弃的模块中，本单**手工执行**并写入本计划：`silent-error-check`（写入口拒绝即返回错误，禁止 log-and-continue）、`db-migration-check`（本单无 DDL/模型变更，D-8）、`core-doc-check` / `core-update-audit`（本单不改核心文档，见「Core Document 一致性扫描」）、`evidence-provenance`（`## Artifact Provenance`）、`golden-acceptance`（`## G0 Golden Acceptance`）。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `ls` / `awk`、只读代码阅读，以及**只读** SQL（`beaconiam_debug` 的 `select`，无写入）；未运行 `go build/test`、`make`、全量 pre-ready，未创建 worktree。运行期证据由 `/work` 生成。

## 现状核对（只读）

| 事实 | 位置 | 说明 |
|---|---|---|
| 关系角色白名单含 customer role | `backend/services/role_templates.go:121-134` | `IAMRelationRoles = {OWNER, ADMIN, STAFF, repair_technician}`；`IAMRoleRepairTechnician` 定义在 `:125` |
| 业务码 → 关系角色映射 | `backend/services/role_templates.go:141-156` | `case "repair_technician": return IAMRoleRepairTechnician` ← 非法行根因 |
| 静默降级兜底 | `backend/services/role_templates.go:166-183` | `NormalizeIAMRelationRole`：白名单外一律回落 `STAFF`（含 `member`/`user`/`merchant_admin`/空） |
| 写入口（`role` 由调用方给） | `backend/services/iam_client.go:1866`、`:1930`/`:1944`、`:2022`、`:2243` | 4 个入口都做 `NormalizeIAMRelationRole(role)` 后下发；非法码被静默改写而非拒绝 |
| 20 个调用点 | `merchant.go:424`、`staff_invite.go:433/449`、`site_member_common.go:425`、`transit_site_admin.go:534`、`confirmation_session.go:540`、`site_member.go:252/266`、`merchant_member.go:468/640/649`、`permission_manage.go:310`、`user_staff.go:500/801/960/1157/1790`、`bulk_import_accounts.go:308`、`transit_site_org_backfill.go:245`、`iam_client.go:1931` | 其中 `transit_site_org_backfill.go:262-271` 的 `transitBackfillIAMRole` 对未知码**原样透传**（小写 `staff` 的写入来源之一） |
| 派生的读兼容分支 | `backend/services/role_derive.go:242` | `deriveByRelation` 仍识别 `IAMRoleRepairTechnician`（存量行为；本单保留为只读兼容） |
| 既有断言（将被翻转） | `role_templates_2690_test.go:35`、`iam_client_bind_role_2690_test.go:120`、`staff_invite_role_2687_test.go:35/101`、`user_activate_role_2540_test.go:303`、`bulk_import_accounts_2540_test.go:124/209` | 见「语义变更：被翻转的既有断言」 |
| `member` 的 IAM 语义 | `docs/topics/iam/iam-notes.md:39`；`~/beaconiam/internal/auth/handler.go:293-306`（`resolveUserOrg` 过滤 `role=="member"`）、`internal/auth/login_contexts.go:29-31`（同）、`internal/service/permission_calc.go:22-24`（`member → cus_perm=0`） | `member` = 零权限影子：不给 JWT 带 `tid`/`oid`、不产生 org 权限、不可作为登录上下文 |
| 技师现状实测（只读 `beaconiam_debug`） | `select role,count(*) from user_org_relations where is_active group by role` → `member 27 / OWNER 12 / STAFF 7 / repair_technician 3 / ADMIN 3` | dev 也存在 3 条非法行；技师关系 `cus_perm=402653218`（repair 位），`users.org_id` 为 NULL |
| 技师权限门控 | `backend/main.go:580-611`（`maintRequired` + `RequireAnyCusPerm`）、`backend/handlers/repair.go:267`（`WHERE tenant_id = ?`）、`:283-288`（`merchantTechnicianCoversSite`） | 技师链路依赖 JWT `tid` + `cus_perm`；`RequireAnyCusPerm` 在 `cusPerm==0` 时放行（`backend/middleware/permissions.go:250`），但 `tid` 为空会让 `repair.go:267` 直接 404 |
| 巡检/对账现状 | `scripts/reconcile-user-cache.sh:355-392`（硬编码映射与 allow 集合）、`docs/ops/user-cache-reconcile.md` §3.2 | 无「非法关系角色行数」巡检；对账口径改造归 #3259（accepted） |
| 迁移可走的 API | `PUT /api/admin/users/:id/roles`（`backend/main.go:890` → `permission_manage.go:245`）、`DELETE /api/sites/:id/members/:uid`（`backend/main.go:521`） | 端点表核对见 `## Input Truth & Tool Preflight`（`scripts/api-endpoint-check.sh`） |

## 变更设计

### D1 关系角色白名单收口（`backend/services/role_templates.go`）

- 常量组改为 `IAMRoleOwner="OWNER"` / `IAMRoleAdmin="ADMIN"` / `IAMRoleStaff="STAFF"` / `IAMRoleMember="member"`；
  `IAMRelationRoles = {OWNER, ADMIN, STAFF, member}`（**写侧**合法集合，恰好 4 个）。
- `IAMRoleRepairTechnician = "repair_technician"` 常量**保留**，注释改为「存量读兼容，禁止作为关系角色写入」，
  仅 `role_derive.go:242` 的 `deriveByRelation` 继续引用（迁移归零前 IAM 侧仍可能存在旧行）。
- `WORKER` 不进入写侧白名单：仓内无任何写入方产出 `WORKER`（`grep -rn '"WORKER"' backend` 仅 3 处读侧判定），
  读侧 `GetBusinessRole` / `deriveByRelation` 保持宽容。

### D2 业务码 → 关系角色映射（`ToIAMRole`）

| 业务码 | 关系角色 | 变化 |
|---|---|---|
| `merchant_admin` | `OWNER` | 不变 |
| `site_admin` | `ADMIN` | 不变 |
| `site_member` | `STAFF` | 不变 |
| `merchant_staff` | `STAFF` | 不变 |
| `repair_technician` | **`STAFF`** | 由 `repair_technician` 改为 `STAFF`（技师身份只写 `functional_roles`） |
| `member` | `STAFF` | 同上（业务码 `member` = 商户级默认邀请，不是关系角色 `member`；见 D-2） |
| `merchant_member` | `STAFF` | 同上（`#3061` 的邀请种类码） |
| `user` | `STAFF` | 同上（历史默认邀请码） |
| 空串 | `STAFF` | 同上（无角色邀请/历史空值行必须仍可登录） |
| 其它未知码 | `""` | 由原样返回改为**空串**（fail-closed，不把业务码当关系角色） |

### D3 写侧 fail-closed 校验（新增 `ResolveIAMRelationRole`，删除 `NormalizeIAMRelationRole`）

```go
var ErrInvalidIAMRelationRole = errors.New("invalid iam relation role")

// 仅接受规范形式（trim 后逐字）：OWNER / ADMIN / STAFF / member。
func ResolveIAMRelationRole(role string) (string, error)
```

- 合法 → 返回规范值；非法（`staff`、`Staff`、`owner`、`repair_technician`、`merchant_admin`、`site_member`、
  `user`、`""`、`WORKER` —— 共 9 类负例）→ `fmt.Errorf("%w: %q", ErrInvalidIAMRelationRole, role)`。
- 大小写**敏感**：不再折叠 `owner`/`staff`（#2690 的案例不敏感折叠是未知码兜底的补丁，改为拒绝后不再需要）。
- 4 个写入口（`iam_client.go:1866` / `:1944` / `:2022` / `:2243`）在 `doRequest*` **之前**调用
  `ResolveIAMRelationRole`，失败即 `return err`（零 HTTP 调用、零写入）。`BindUserToOrganizationWithToken`
  （`:1930`）是 `:1944` 的薄包装，自动继承。

### D4 调用点收口（禁止调用点自造关系角色）

- 三处 `NormalizeIAMRelationRole(...)` 调用点改为 `ToIAMRole(...)` + 由写入口统一校验：
  `backend/handlers/staff_invite.go:428`、`backend/handlers/user_staff.go:800`、`backend/services/bulk_import_accounts.go:307`。
- `backend/handlers/permission_manage.go:297`（`iamRole := toIAMRole(req.RoleCode)`）保持经 `toIAMRole`，
  非法码由写入口返回错误 → 走**既有** `50000`「failed to update role: …」分支（不新增 4xx 码、不新增文案、不改 `docs/spec/api/api.md`）。
- `backend/services/transit_site_org_backfill.go:262-271`：`transitBackfillIAMRole` 改为
  `site_admin→ADMIN` / `site_member|merchant_staff→STAFF` / `merchant_admin→OWNER` / 其它 → `""`；
  调用点 `:245` 对 `""` **跳过该行并累计 `skipped`**（显式返回计数，禁止把非法码透传）。
- 其余 16 个调用点已通过 `toIAMRole` / `merchantMemberIAMRole` / 字面量 `OWNER`/`STAFF` 产出合法值，
  由 R5 的静态扫描 `SCAN_NORMALIZE_LEFT=0` + R3 的行为测试双重保证。
- R3 的 2 个 handler 行为用例（各捕获一次 fake IAM bind payload，断言 ∈ `IAMRelationRoles`）：
  ① `bindInvitee` 商户级技师邀请（`invite.Role=repair_technician`、`SiteID=nil`）→ `STAFF`；
  ② `ActivateUser`（`users.role=repair_technician`）→ `STAFF`（`resolveActivationRoleTemplate` 保留 `repair_technician` 模板，
  关系角色走 D2 映射）。CSV 导入路径由 R1 的 `TestBulkImportIAMRole2540` / `TestToIAMRoleMapping2540` 覆盖（同一 `ToIAMRole` 单点）。

### D5 只读巡检脚本（新增 `scripts/check-iam-relation-roles.sh`）

| 能力 | 语义 |
|---|---|
| 数据源 | `--iam-fixture <tsv>`（6 列：`user_id org_id role functional_roles is_active org_parent_id`，`#` 注释/空行忽略）或真实库（`BEACONIAM_DB_*`，连接后立即 `SET default_transaction_read_only = on`） |
| 判定 | `is_active=1` 且 `role` **不是**逐字 `OWNER`/`ADMIN`/`STAFF`/`member` → 非法行（大小写敏感，`staff` ≠ `STAFF`） |
| 输出（逐字锁定） | `ACTIVE_RELATION_ROWS=<n>`、`ILLEGAL_RELATION_ROLES=<n>`、`ILLEGAL_ROLE_KINDS=<n>`、`INACTIVE_IGNORED=<n>`、`DB_WRITES=0`、`DETAIL role=<..> count=<n>`（按 role 升序）、`RESULT: PASS` |
| `--expect-none` | 非法行 > 0 → 退出码 1（例行对账前置检查 / 迁移后验收）；= 0 → 0 |
| 退出码 | 0 正常；1 `--expect-none` 命中非法行；2 参数/env/连接错误；3 fixture 损坏 |

### D6 迁移 runbook（`docs/ops/user-cache-reconcile.md` 新增 §3.3）

- 口径：§3.2 映射表同步 D1/D2（`repair_technician → STAFF`、白名单 4 值、`member` 仅影子），并标注
  「`scripts/reconcile-user-cache.sh` 仍按 legacy 关系角色判定存量行，脚本改造归 #3259」。
- 5 行迁移表（目标态见 D-2 的偏离说明；**全部经 tuneloop API，无裸 UPDATE**）：

| user_id（前缀） | 现 | 目标 | API 动作 |
|---|---|---|---|
| `ff38af5e` | 商户级 `repair_technician`，fn `[merchant_staff, repair_technician]` | 商户级 `STAFF`，fn 不变 | `PUT /api/admin/users/:id/roles {"role_code":"merchant_staff"}` |
| `b4786cbb` | 商户级 `repair_technician`，fn `[repair_technician]` | 商户级 `STAFF`，fn 不变 | 同上 |
| `52218b9b` | 同上 | 同上 | 同上 |
| `067ba4cb` | 同上 | 同上 | 同上 |
| `8278bc17` | 网点级 `staff`（小写），fn `[]` | 解除网点关系 + 商户级 `STAFF`（fn 由 #3258 补 `repair_technician`） | `DELETE /api/sites/:id/members/:uid` → `PUT /api/admin/users/:id/roles {"role_code":"merchant_staff"}` |

- 迁移后判据：`bash scripts/check-iam-relation-roles.sh --expect-none` → `ILLEGAL_RELATION_ROLES=0`；
  每行 `functional_roles` 与 `cus_perm` 不变（`UpdateUserRoleInOrg` 只改 `role`，见 beaconiam `org_handler.go:1001-1004`）。
- 前置检查接入：§8/§9 的例行对账 runbook 第一步加入上述 `--expect-none` 命令（宿主 cron 副本的接线归 Ops-Followup，见 Out of Scope）。

### D7 证据执行器（新增 `scripts/verify-3257.sh`）

子命令 `r1`–`r6` + `selfcheck`；`source scripts/verify-lib.sh`；每条产物首行 `verify_lib_provenance 3257`、
末行 `verify_lib_finish 3257`（契约对账，#3046）。重命令（`go build` / `go test`）经 `scripts/heavy-run.sh`
（host 锁只包命令本身）。按 #3244 同款**两遍采集**：首遍生成全部产物，第二遍全绿。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 关系角色模型：白名单 4 值 / `ToIAMRole` 表 / `ResolveIAMRelationRole` 正负例（含 `TestToIAMRoleMapping2540` / `TestBulkImportIAMRole2540` 的断言翻转回归） | `backend/services/role_templates.go`、`backend/services/role_templates_3257_test.go`、`backend/services/role_templates_2690_test.go`、`backend/services/bulk_import_accounts_2540_test.go` | `bash scripts/verify-3257.sh r1` | 业务码与关系角色表驱动输入（含 `repair_technician`、`staff`、`owner`、`merchant_admin`、`""`） | linux（Go 单测，无外部依赖） | `WHITELIST_SIZE=4`、`WHITELIST_TECH_WRITE_LEGAL=0`、`WHITELIST_MEMBER_WRITE_LEGAL=1`、`TO_IAM_ROLE_TECH_LEGAL=1`、`TO_IAM_ROLE_TECH_STAFF=1`、`TO_IAM_ROLE_TABLE_LEGAL=9`、`TO_IAM_ROLE_UNKNOWN_EMPTY=1`、`RESOLVE_CANONICAL_ACCEPT=4`、`RESOLVE_ILLEGAL_REJECT=9`，末行 `RESULT: PASS` | `docs/evidence/3257/R1-role-model.txt` |
| R2 4 个写入口 fail-closed：非法码拒绝且零 HTTP；合法码规范下发 | `backend/services/iam_client.go`、`backend/services/iam_client_relation_role_3257_test.go` | `bash scripts/verify-3257.sh r2` | fake IAM 捕获 `PUT …/bind` 与 `PUT …/role` 请求体 | linux（httptest fake IAM，无真实 IAM） | `ENTRYPOINTS=4`、`LEGAL_ACCEPTED=16`、`LEGAL_PAYLOAD_CANONICAL=16`、`ILLEGAL_REJECTED=36`、`ILLEGAL_HTTP_CALLS=0`，末行 `RESULT: PASS` | `docs/evidence/3257/R2-write-failclosed.txt` |
| R3 调用点收口：邀请/激活/中转回填产出合法关系角色 | `backend/handlers/staff_invite.go`、`backend/handlers/user_staff.go`、`backend/services/transit_site_org_backfill.go`、`backend/handlers/staff_invite_role_2687_test.go`、`backend/handlers/user_activate_role_2540_test.go`、`backend/services/transit_site_org_backfill_3257_test.go` | `bash scripts/verify-3257.sh r3` | 商户级技师邀请（`repair_technician`）/ 技师激活 / 中转回填 5 类本地角色 | linux（sqlite 夹具 + fake IAM） | `CALLSITE_LEGAL_PAYLOADS=2`、`CALLSITE_ILLEGAL_PAYLOADS=0`、`TRANSIT_BACKFILL_LEGAL=4`、`TRANSIT_BACKFILL_SKIPPED=1`，末行 `RESULT: PASS` | `docs/evidence/3257/R3-callsite.txt` |
| R4 只读巡检脚本：非法行计数 + `--expect-none` 正负例 | `scripts/check-iam-relation-roles.sh`、`docs/evidence/3257/fixture/iam.tsv`、`docs/evidence/3257/fixture/iam-clean.tsv` | `bash scripts/verify-3257.sh r4` | fixture：9 条 active（5 非法 / 4 合法）+ 1 条 inactive 非法 | linux（fixture 模式，零 DB 连接） | `DIRTY_ACTIVE_RELATION_ROWS=9`、`DIRTY_ILLEGAL_RELATION_ROLES=5`、`DIRTY_ROLE_KINDS=2`、`INACTIVE_IGNORED=1`、`DIRTY_EXPECT_RC=1`、`CLEAN_ILLEGAL_RELATION_ROLES=0`、`CLEAN_EXPECT_RC=0`、`DB_WRITES=0`，末行 `RESULT: PASS` | `docs/evidence/3257/R4-scan.txt` |
| R5 文档口径同步 + 静态审计（旧兜底归零、legacy 读引用唯一） | `docs/ops/user-cache-reconcile.md`、`backend/services/role_templates.go` | `bash scripts/verify-3257.sh r5` | 仓库静态清点（当前 HEAD 源码 + 文档） | linux | `SCAN_NORMALIZE_LEFT=0`、`SCAN_LEGACY_READ_REFS=1`、`SCAN_WHITELIST_TECH=0`、`DOC_CALIBER_FILES=1`、`DOC_RUNBOOK_ROWS=5`，末行 `RESULT: PASS` | `docs/evidence/3257/R5-docs-static.txt` |
| R6 编译冒烟 | `backend/`（整模块） | `bash scripts/verify-3257.sh r6` | `cd backend && go build ./...` | linux | `BUILD_RC=0`，末行 `RESULT: PASS` | `docs/evidence/3257/R6-build.txt` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 关系角色白名单 | `backend/services/role_templates.go:121-134` | 单一写入判定点；4 个写入口共用 |
| 业务码映射 | `backend/services/role_templates.go:141-156` | 单一映射点；调用点不得内联关系角色字面量（`#2626 R2` 已有静态扫描口径） |
| 写入口 | `backend/services/iam_client.go:1866`、`:1944`、`:2022`、`:2243` | 「调用方给角色」的入口恰为 4 个（`Unbind*` 不带 role） |
| 调用点清单 | 见「现状核对」第 5 行（20 处） | `grep -rn "BindUserToOrganization\|UpdateUserRoleInOrg" backend --include=*.go` 现场取得 |
| `member` 语义 | `docs/topics/iam/iam-notes.md:39` + beaconiam `internal/auth/{handler.go,login_contexts.go}`、`internal/service/permission_calc.go:22-24` | 决定 D-2：`member` 不能承载技师身份 |
| 技师链路门控 | `backend/main.go:580-611`、`backend/handlers/repair.go:136-170/255-288`、`backend/middleware/permissions.go:196-260` | 技师能力 = `cus_perm`（repair:*）+ JWT `tid`；`cusPerm==0` 放行 |
| 对账口径 | `scripts/reconcile-user-cache.sh:355-392`、`docs/ops/user-cache-reconcile.md` §3.2 | 脚本改造归 #3259（accepted）；本单只同步文档口径 |
| 端点表 | `backend/main.go:890`（`PUT /api/admin/users/:id/roles`）、`:521`（`DELETE /api/sites/:id/members/:uid`） | 见下「端点核对」 |

**端点核对（Endpoint Table Rule）**

| 端点（完整 `METHOD /api/path`） | 注册位置 | 用途 |
|---|---|---|
| `PUT /api/admin/users/:id/roles` | `backend/main.go:890` → `backend/handlers/permission_manage.go:245` | 关系角色改为合法值（只改 `role`，保留 fn/cus_perm） |
| `DELETE /api/sites/:id/members/:uid` | `backend/main.go:521` → `backend/handlers/site_member.go:RemoveMember` | 解除 8278bc17 的网点关系 |

- 交付前自查：`bash scripts/api-endpoint-check.sh --check docs/evidence/3257/plan.md` 必须 `OK=n UNKNOWN=0` 且 `TOTAL>0`。
  本表只登记本仓端点（beaconiam 侧路径不登记：它不是 `backend/main.go` 的路由）。

**差异核对与损坏输入拒绝**

- `IAMRelationRoles` 必须**恰好** 4 个元素且不含 `repair_technician`；多一个少一个都判红（`WHITELIST_SIZE`/`WHITELIST_TECH_WRITE_LEGAL`）。
- `ToIAMRole` 对未知码返回 `""`（不得原样返回）；`ResolveIAMRelationRole("")` 必须报错（不得回落 `STAFF`）。
- 写入口的拒绝必须发生在 `doRequest*` 之前：fake IAM 侧 `ILLEGAL_HTTP_CALLS` 必须为 0（不是「先发再回滚」）。
- 巡检脚本 `is_active=0` 的行**永不**计入（`INACTIVE_IGNORED` 单独计量），`role` 逐字比较（`staff` 计非法、`STAFF` 计合法）。
- 迁移 runbook 的 5 行目标若与本仓库实测分布不符（行数 ≠ 5 / 出现新非法值），执行前停下并回架构师，不在执行期改口径。
- 技师权限不回退：迁移目标 `STAFF`（而非 `member`）是**判据**，不是偏好；理由见 D-2 与 Decision Lock D-2。

**工具预检（light 边界）**

- 本轮只用 `gh` / `git` / `grep` / `sed` / `ls` / `awk` 与只读代码阅读；未运行 `go`、`make`、全量 pre-ready，未创建 worktree。
- 只读 SQL：`PGPASSWORD=… psql -h localhost -U iam_user -d beaconiam_debug -c "select role,count(*) from user_org_relations where is_active group by role"`（仅 `select`，无写入；结果见「现状核对」）。
- 数量与行号由本机只读命令现场取得，`/work` 必须重跑同一命令并以输出为准。

**Core Document 一致性扫描**

- `AGENTS.md` 的 `## Core Documents` 包含 `docs/spec/permissions.md`、`docs/topics/iam/iam-notes.md`、`docs/spec/api/api.md`。
- 本单**不修改**任何核心文档：`docs/spec/permissions.md:38` 描述的是 beaconiam 侧合法值集合（含 `WORKER`），本单只收窄
  tuneloop 的**写侧**白名单，不改变该事实；`docs/spec/api/api.md` 的 `PUT /api/admin/users/:id/roles` 成功契约与 `role_code`
  取值不变（非法码走既有 `50000` 分支，不新增状态码/文案）。
- 因此本计划不声明 `[Core Update Required]`；若 Owner 希望同批更新核心文档措辞，需先在 Issue 正文补 `## Core Update`（见 Out of Scope）。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 写侧白名单 | 恰好 `{OWNER, ADMIN, STAFF, member}`；`WORKER` 仅读兼容（仓内无写入方） | architect | 本计划 accept | 保留 `repair_technician` → R1 `WHITELIST_TECH_WRITE_LEGAL=1` 判红 |
| D-2 技师关系角色（**偏离 Issue 原文**） | `repair_technician → STAFF`（不是 `member`） | architect | 本计划 accept + Owner 复核（本轮非交互，按推荐值落计划） | 改回 `member`：`resolveUserOrg`/`BuildLoginContexts` 跳过 `member`（beaconiam `handler.go:293-306`、`login_contexts.go:29-31`），`permission_calc.go:22-24` 归零 `cus_perm` → JWT 无 `tid`/`oid` → `repair.go:267` 404，「技师权限不回退」不可能满足 |
| D-3 写侧校验形态 | 新增 `ResolveIAMRelationRole`（fail-closed，严格规范形式、大小写敏感），删除 `NormalizeIAMRelationRole` | architect | 本计划 accept | 保留静默降级 → R2 `ILLEGAL_REJECTED=0`/`ILLEGAL_HTTP_CALLS>0` 判红 |
| D-4 单点收口 | 映射唯一在 `ToIAMRole`、校验唯一在 4 个写入口；调用点只做映射不做默认值猜测 | architect | 本计划 accept | 调用点各自兜底 → 白名单分裂，R5 `SCAN_NORMALIZE_LEFT>0` |
| D-5 存量迁移执行 | 本单交付只读巡检脚本 + runbook；预生产执行归 `## Ops Follow-up`（`waitForConfirm` 跟踪单） | ops | 本计划 accept | 写回合同行 → 预生产写操作与 merge 互为前置（红线：AI 不得改预生产数据） |
| D-6 对账脚本口径 | `scripts/reconcile-user-cache.sh` **不改**，文档标注 legacy 判定，改造归 #3259 | architect | #3259 = accepted | 同批改脚本 → 与 #3259 冲突，且越过本单 Scope |
| D-7 核心文档 | 不改 `docs/spec/permissions.md` / `docs/topics/iam/iam-notes.md` / `docs/spec/api/api.md` | architect | 本计划 accept | 需要时先补 Issue 正文 `## Core Update` 再重开分析 |
| D-8 模型/枚举/迁移 | 零 DDL、零 `database/migrations/` 变更、零持久化模型字段变更 | architect | 已核对（改动面见 `### Files`） | 触碰迁移 → `db-migration-check` 转强制并重写计划 |
| D-9 不新增用户可见文案 | 非法码复用既有 `50000`/成员端点既有失败分支 | architect | 本计划 accept | 新增 4xx 码 → `docs/spec/api/api.md`（核心文档）漂移 |

## Out of Scope

- `scripts/reconcile-user-cache.sh` 的对账口径改造（映射表/allow 集合/白名单外分类）→ #3259（accepted）。
- 维修师分配/邀请链路**补写** `functional_roles=repair_technician`（含 8278bc17）→ #3258（todo）。
- 技师身份 org 化模型与预生产身份迁移（`--provision-technician-orgs` 等三个命令、runbook）→ #3231 / #3240。
  本单的 5 行关系角色迁移必须在与 #3240 排序确认后执行（见 `## Ops Follow-up`）。
- 核心文档更新（`docs/spec/permissions.md`、`docs/topics/iam/iam-notes.md`、`docs/spec/api/api.md`）：需 Issue 正文
  `## Core Update`，本单不改。
- 预生产/生产环境的实际写操作（红线：AI 不得自行改预生产数据）→ `## Ops Follow-up`。
- 宿主 cron/unit 副本的接线（`scripts/reconcile-user-cache-cron.sh` 前置调用巡检）：宿主安装副本与本仓脚本需同批升级（#2630），归 Ops-Followup。

## G0 Golden Acceptance

| 记录 | fixture | entry | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 9 个业务码 × 映射 + 4 个规范关系角色 + 9 类非法输入 | `bash scripts/verify-3257.sh r1` | `docs/evidence/3257/R1-role-model.txt` | 9 个 token 符合期望；`RESULT: PASS` | 白名单加回 `repair_technician` → `WHITELIST_TECH_WRITE_LEGAL=1`；`ToIAMRole("tenant_admin")` 原样返回 → `TO_IAM_ROLE_UNKNOWN_EMPTY=0`；`Resolve("")` 回落 STAFF → `RESOLVE_ILLEGAL_REJECT=8` | 首行 `# build=` / `# commit=` / `# dirty=false` |
| G0-R2 | 4 入口 × (4 合法 + 9 非法) = 52 次调用 | `bash scripts/verify-3257.sh r2` | `docs/evidence/3257/R2-write-failclosed.txt` | 5 个 token 符合期望；fake IAM 记录与断言逐条对应 | 去掉写入口校验（回到 `Normalize`）→ `ILLEGAL_REJECTED=0`、`ILLEGAL_HTTP_CALLS=36` | 同上 |
| G0-R3 | 商户级技师邀请 / 技师激活 / 中转回填 5 类本地角色 | `bash scripts/verify-3257.sh r3` | `docs/evidence/3257/R3-callsite.txt` | 4 个 token 符合期望；所有捕获 payload ∈ `IAMRelationRoles` | `transitBackfillIAMRole` 恢复原样透传 → `TRANSIT_BACKFILL_SKIPPED=0`；邀请路径回退到旧映射 → `CALLSITE_LEGAL_PAYLOADS=1` | 同上 |
| G0-R4 | `iam.tsv`（9 active：5 非法 + 4 合法；1 inactive 非法）+ `iam-clean.tsv`（同 9 行修复后） | `bash scripts/verify-3257.sh r4` | `docs/evidence/3257/R4-scan.txt` | 8 个 token 符合期望；两次 `--expect-none` 退出码 1/0 | 把 inactive 行计入 → `DIRTY_ILLEGAL_RELATION_ROLES=6`；判定改成大小写不敏感 → `DIRTY_ILLEGAL_RELATION_ROLES=4`、`DIRTY_ROLE_KINDS=1` | 同上 |
| G0-R5 | 当前 HEAD 源码 + `docs/ops/user-cache-reconcile.md` | `bash scripts/verify-3257.sh r5` | `docs/evidence/3257/R5-docs-static.txt` | 5 个 token 符合期望 | 文档保留 `repair_technician → repair_technician` 映射 → `DOC_CALIBER_FILES=0`；`deriveByRelation` 之外新增一处 legacy 引用 → `SCAN_LEGACY_READ_REFS=2` | 同上 |
| G0-R6 | 无（编译） | `bash scripts/verify-3257.sh r6` | `docs/evidence/3257/R6-build.txt` | `BUILD_RC=0` | 引入未使用常量/类型错误 → `BUILD_RC` 非 0 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3257.sh r1 > docs/evidence/3257/R1-role-model.txt 2>&1` | `docs/evidence/3257/R1-role-model.txt` | exit 0；首行 provenance；token `WHITELIST_SIZE`、`WHITELIST_TECH_WRITE_LEGAL`、`WHITELIST_MEMBER_WRITE_LEGAL`、`TO_IAM_ROLE_TECH_LEGAL`、`TO_IAM_ROLE_TECH_STAFF`、`TO_IAM_ROLE_TABLE_LEGAL`、`TO_IAM_ROLE_UNKNOWN_EMPTY`、`RESOLVE_CANONICAL_ACCEPT`、`RESOLVE_ILLEGAL_REJECT`；末行 `RESULT: PASS` | `WHITELIST_SIZE=4`、`WHITELIST_TECH_WRITE_LEGAL=0`、`WHITELIST_MEMBER_WRITE_LEGAL=1`、`TO_IAM_ROLE_TECH_LEGAL=1`、`TO_IAM_ROLE_TECH_STAFF=1`、`TO_IAM_ROLE_TABLE_LEGAL=9`、`TO_IAM_ROLE_UNKNOWN_EMPTY=1`、`RESOLVE_CANONICAL_ACCEPT=4`、`RESOLVE_ILLEGAL_REJECT=9` | 白名单加回 `repair_technician` → `WHITELIST_TECH_WRITE_LEGAL=1`；`Resolve("")` 回落 STAFF → `RESOLVE_ILLEGAL_REJECT=8` | dev |
| R2 | `bash scripts/verify-3257.sh r2 > docs/evidence/3257/R2-write-failclosed.txt 2>&1` | `docs/evidence/3257/R2-write-failclosed.txt` | exit 0；首行 provenance；token `ENTRYPOINTS`、`LEGAL_ACCEPTED`、`LEGAL_PAYLOAD_CANONICAL`、`ILLEGAL_REJECTED`、`ILLEGAL_HTTP_CALLS`；末行 `RESULT: PASS` | `ENTRYPOINTS=4`、`LEGAL_ACCEPTED=16`、`LEGAL_PAYLOAD_CANONICAL=16`、`ILLEGAL_REJECTED=36`、`ILLEGAL_HTTP_CALLS=0` | 写入口去掉校验 → `ILLEGAL_REJECTED=0`、`ILLEGAL_HTTP_CALLS=36` | dev |
| R3 | `bash scripts/verify-3257.sh r3 > docs/evidence/3257/R3-callsite.txt 2>&1` | `docs/evidence/3257/R3-callsite.txt` | exit 0；首行 provenance；token `CALLSITE_LEGAL_PAYLOADS`、`CALLSITE_ILLEGAL_PAYLOADS`、`TRANSIT_BACKFILL_LEGAL`、`TRANSIT_BACKFILL_SKIPPED`、`BULK_IMPORT_LEGAL`；末行 `RESULT: PASS` | `CALLSITE_LEGAL_PAYLOADS=2`、`CALLSITE_ILLEGAL_PAYLOADS=0`、`TRANSIT_BACKFILL_LEGAL=4`、`TRANSIT_BACKFILL_SKIPPED=1` | 回填函数保留原样透传 → `TRANSIT_BACKFILL_SKIPPED=0` | dev |
| R4 | `bash scripts/verify-3257.sh r4 > docs/evidence/3257/R4-scan.txt 2>&1` | `docs/evidence/3257/R4-scan.txt` | exit 0；首行 provenance；token `DIRTY_ACTIVE_RELATION_ROWS`、`DIRTY_ILLEGAL_RELATION_ROLES`、`DIRTY_ROLE_KINDS`、`INACTIVE_IGNORED`、`DIRTY_EXPECT_RC`、`CLEAN_ILLEGAL_RELATION_ROLES`、`CLEAN_EXPECT_RC`、`DB_WRITES`；末行 `RESULT: PASS` | `DIRTY_ACTIVE_RELATION_ROWS=9`、`DIRTY_ILLEGAL_RELATION_ROLES=5`、`DIRTY_ROLE_KINDS=2`、`INACTIVE_IGNORED=1`、`DIRTY_EXPECT_RC=1`、`CLEAN_ILLEGAL_RELATION_ROLES=0`、`CLEAN_EXPECT_RC=0`、`DB_WRITES=0` | 判定改大小写不敏感 → `DIRTY_ILLEGAL_RELATION_ROLES=4`；inactive 计入 → `INACTIVE_IGNORED=0` | dev |
| R5 | `bash scripts/verify-3257.sh r5 > docs/evidence/3257/R5-docs-static.txt 2>&1` | `docs/evidence/3257/R5-docs-static.txt` | exit 0；首行 provenance；token `SCAN_NORMALIZE_LEFT`、`SCAN_LEGACY_READ_REFS`、`SCAN_WHITELIST_TECH`、`DOC_CALIBER_FILES`、`DOC_RUNBOOK_ROWS`；末行 `RESULT: PASS` | `SCAN_NORMALIZE_LEFT=0`、`SCAN_LEGACY_READ_REFS=1`、`SCAN_WHITELIST_TECH=0`、`DOC_CALIBER_FILES=1`、`DOC_RUNBOOK_ROWS=5` | 文档未同步 → `DOC_CALIBER_FILES=0`；遗留 `NormalizeIAMRelationRole` 调用 → `SCAN_NORMALIZE_LEFT=1` | dev |
| R6 | `bash scripts/verify-3257.sh r6 > docs/evidence/3257/R6-build.txt 2>&1` | `docs/evidence/3257/R6-build.txt` | exit 0；首行 provenance；token `BUILD_RC`；末行 `RESULT: PASS` | `BUILD_RC=0` | 制造编译错误 → `BUILD_RC` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3257/R1-role-model.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R2-write-failclosed.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R3-callsite.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R4-scan.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R5-docs-static.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R6-build.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Ops Follow-up

- 待办（原文保留）：预生产（`preiam` / tuneloop-pre）按 `docs/ops/user-cache-reconcile.md` §3.3 的 5 行迁移表执行
  ```text
  PUT /api/admin/users/:id/roles  body {"role_code":"merchant_staff"}
  DELETE /api/sites/:id/members/:uid（仅 8278bc17）
  ```
  随后 `bash scripts/check-iam-relation-roles.sh --expect-none`（真实库模式，只读）复核。
- 验收口径：`ILLEGAL_RELATION_ROLES=0`、`DB_WRITES=0`、`RESULT: PASS`；5 行 `functional_roles` 与 `cus_perm` 与迁移前一致；
  每个技师账号仍能执行「接手 / 开始 / 完成维修」（真机或 curl 回执）。
- 排序前提：与 #3240（技师身份 org 化迁移，accepted）**必须排序**——若 #3240 先落地，本单 5 行目标由 #3240 承接，
  本单只保留巡检脚本与写侧收口；执行前由 Owner 在该跟踪单上确认顺序。
- 承接方式：`/review` 关闭分支执行 `bash ~/.config/opencode/scripts/ops-followup.sh --origin 3257 --action ... --target ... --acceptance ... --apply`
  生成标题为 `[Ops-Followup of #3257]` 的跟踪单，仅带 `waitForConfirm`（无 `status:*`，不进入流水线）。
- 不阻塞：本单 `status:ready` 与合并不依赖该待办；「迁移后实测分布 = 0」由该跟踪单承接（同 #3244 D-4 模式）。

## Dependencies

dependencies: none

> 代码侧无前置；R1–R6 均在 dev 侧可复现。跨单协调项（非遗留依赖，不阻塞 claim / ready / merge）见
> `## Out of Scope` 与 `## Ops Follow-up`：技师功能角色补写、对账脚本口径改造、预生产身份迁移排序。

## 语义变更：被翻转的既有断言

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/services/role_templates_2690_test.go:26-61`（`TestNormalizeIAMRelationRole_2690`） | `Normalize("repair_technician")=repair_technician`；`Normalize("merchant_admin")=STAFF`；`Normalize("")=STAFF` | 函数删除，改由 `ResolveIAMRelationRole` 表述：4 个规范值通过、其余 8 类输入返回 `ErrInvalidIAMRelationRole` | #3257 规则 1/2（fail-closed，禁止静默降级） |
| `backend/services/iam_client_bind_role_2690_test.go:91-133`（`TestIAMRoleWriteEntrypoints_2690`） | 8 个输入（含 `member`/`user`/`site_member`/`merchant_admin`/`repair_technician`/`""`）全部 `NoError`，payload 在白名单内 | 合法 4 值 `NoError` + 规范 payload；非法 8 类输入返回错误且 fake IAM **零新增调用** | 同上 |
| `backend/handlers/staff_invite_role_2687_test.go:35` | `repair_technician` 邀请 → `IAMRoleRepairTechnician` | → `IAMRoleStaff` | 技师身份只写 fn（D2） |
| `backend/handlers/staff_invite_role_2687_test.go:101` | `require.NotContains([]string{"member","user","merchant_admin","site_member"}, got)` | 改为断言 `got ∈ IAMRelationRoles`（`member` 已是合法关系角色值，不再可作为「业务码泄漏」的判据） | 白名单语义变更（D1） |
| `backend/handlers/user_activate_role_2540_test.go:303` | 白名单循环含 `IAMRoleRepairTechnician` | 换成 `IAMRoleMember` | 白名单 4 值（D1） |
| `backend/services/bulk_import_accounts_2540_test.go:124` | 非法 payload 白名单含 `IAMRoleRepairTechnician` | 换成 `IAMRoleMember` | 同上 |
| `backend/services/bulk_import_accounts_2540_test.go:209-222`（`TestToIAMRoleMapping2540`） | `repair_technician→repair_technician`；未知码原样返回 + `Normalize` 兜底 STAFF | `repair_technician→STAFF`；未知码 → `""`；`Resolve` 对 `""`/`user`/`tenant_admin` 报错 | D2/D3 |

- 保留（显式说明「保持」）：`backend/services/role_derive.go:242` 的 `IAMRoleRepairTechnician` 分支不改（存量读兼容，迁移归零后由后续 Issue 删除）；
  `backend/middleware/iam.go:647-670` 的 `GetBusinessRole` 判定不改；`scripts/reconcile-user-cache.sh` 不改（D-6）。

### Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 实现（白名单/映射/校验） | `backend/services/role_templates.go` |
| 实现（写入口 fail-closed） | `backend/services/iam_client.go` |
| 实现（调用点收口） | `backend/handlers/staff_invite.go`、`backend/handlers/user_staff.go`、`backend/services/bulk_import_accounts.go`、`backend/services/transit_site_org_backfill.go` |
| 新增测试 | `backend/services/role_templates_3257_test.go`、`backend/services/iam_client_relation_role_3257_test.go`、`backend/services/transit_site_org_backfill_3257_test.go` |
| 既有测试（断言翻转） | `backend/services/role_templates_2690_test.go`、`backend/services/iam_client_bind_role_2690_test.go`、`backend/services/bulk_import_accounts_2540_test.go`、`backend/handlers/staff_invite_role_2687_test.go`、`backend/handlers/user_activate_role_2540_test.go` |
| 新增脚本（巡检） | `scripts/check-iam-relation-roles.sh` |
| 新增脚本（证据执行器） | `scripts/verify-3257.sh` |
| 文档（口径 + runbook） | `docs/ops/user-cache-reconcile.md` |
| 计划 | `docs/evidence/3257/plan.md` |
| 夹具 | `docs/evidence/3257/fixture/iam.tsv`、`docs/evidence/3257/fixture/iam-clean.tsv` |
| 证据 | `docs/evidence/3257/R1-role-model.txt`、`docs/evidence/3257/R2-write-failclosed.txt`、`docs/evidence/3257/R3-callsite.txt`、`docs/evidence/3257/R4-scan.txt`、`docs/evidence/3257/R5-docs-static.txt`、`docs/evidence/3257/R6-build.txt` |
| 证据元数据 | `docs/evidence/3257/evidence.json` |
| gate 报告 | `docs/evidence/3257/pre-ready-3257.json` |
| 只读引用（不改） | `backend/services/role_derive.go`、`backend/middleware/iam.go`、`backend/handlers/repair.go`、`backend/main.go`、`scripts/reconcile-user-cache.sh`、`scripts/verify-lib.sh`、`docs/topics/iam/iam-notes.md`、`docs/spec/permissions.md`、`docs/spec/api/api.md` |

### Workload

- Size: L
- Basis: 7 个实现文件（1 映射层 + 1 写入口 + 4 调用点 + 1 回填函数）+ 3 个新测试 + 5 处既有断言翻转 + 2 个新脚本 + 1 份文档（口径 + 5 行 runbook）+ 6 条证据行 + 2 份夹具。
- 不拆分理由：写侧白名单（`IAMRelationRoles`/`ToIAMRole`）、巡检脚本判定与迁移 runbook 共用**同一判定**（4 值集合）；
  拆成两个 Issue 会产生两份白名单（违反「唯一判定」纪律，见 `AGENTS.md` 状态机方法论 §1）。
- Confidence: high（映射/校验为纯函数，行为可用 fake IAM 断言；唯一不确定项是预生产执行，已移入 Ops Follow-up）。

*Model: deepseek-flash*

