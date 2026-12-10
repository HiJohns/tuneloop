## Accepted Plan (Rev 3)

Issue: #3257 — fix(iam): 关系角色只允许 OWNER/ADMIN/STAFF/member，禁止 customer role 写入（存量 5 行）
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,doc,migration,workflow" --files "backend/services/role_templates.go,backend/services/iam_client.go,backend/services/technician_scope.go,backend/middleware/iam.go,backend/handlers/repair.go,backend/handlers/permission_manage.go,backend/handlers/staff_invite.go,backend/handlers/user_staff.go,backend/services/bulk_import_accounts.go,backend/services/transit_site_org_backfill.go,backend/testutil/role_factory.go,backend/services/technician_scope_test.go,backend/services/technician_scope_fn_3257_test.go,backend/middleware/visible_org_2849_test.go,backend/middleware/visible_org_fn_3257_test.go,backend/handlers/technician_scope_2849_test.go,backend/handlers/user_role_assign_2375_test.go,backend/handlers/user_role_migration_3257_test.go,scripts/check-iam-relation-roles.sh,scripts/verify-3257.sh,docs/ops/user-cache-reconcile.md,docs/evidence/3257/plan.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`（cap 后保留；baseline `contract-check` 由本计划的 `## Evidence Contract` + `scripts/contract-tokens.sh --lint-plan` 直接覆盖）。
> - `WARN:CHECK_CAP` 丢弃的模块中，本单**手工执行**并写入本计划：`silent-error-check`（写入口拒绝即返回错误，禁止 log-and-continue）、`db-migration-check`（本单无 DDL/模型变更，D-8）、`core-doc-check` / `core-update-audit`（本单不改核心文档，见「Core Document 一致性扫描」）、`evidence-provenance`（`## Artifact Provenance`）、`golden-acceptance`（`## G0 Golden Acceptance`）。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `ls` / `awk` / `cat`、只读代码阅读，以及**只读**脚本/离线 fixture 试算（`scripts/reconcile-user-cache.sh --iam-fixture --local-fixture`、`psql` 的 `select`）；未运行 `go build/test`、`make`、全量 pre-ready，未创建 worktree。运行期证据由 `/work` 生成。

## Rev 3 增量（相对 Rev 2；Rev 2 的 D1–D10 全部保持）

来源：Owner 裁定「方案 A（商户直属 + 功能角色）」（评论 #4 设计文档存档）+ 评论 #6 的 Plan Delta。
Rev 2 已实现并提交在 `origin/issue-3257@94ec616e1`（**不回退**）；Rev 3 只新增/补登下列增量。

| 增量 | 处置 |
|---|---|
| **D-11（D-2 升级为显式约束）** 存量技师关系角色目标 = `STAFF`，**禁止 `member`** | 已与 Rev 2 D-2 一致（`repair_technician` 映射 → `STAFF`）；Rev 3 把它变成**可判定的巡检断言**：`check-iam-relation-roles.sh` 新增 `TECH_MEMBER_RELATIONS`（active 关系 role=`member` 且 fn 含 `repair_technician` → 计违规），`--expect-none` 同时校验该指标（R4） |
| **D-12（新增，必须同批）** `IsMerchantLevelTechnician` 改按 **功能角色** 判定（fn 含 `repair_technician` 且 `oid==tid`），不再判关系角色 | 见「D12 判定入口」。缺此改动时，迁移把关系角色改成 `STAFF` 后，`merchantTechnicianCoversSite`（`backend/handlers/repair.go:620`）与商户子树可见范围（`backend/middleware/iam.go:708`）会**同时静默回归**。新增 R7 / R8 |
| **D-13（裁决：拆分）** `technician_profiles.status='active'` ⇔ fn 含 `repair_technician` 的一致性契约登记在本单；**读取路径过滤**（`backend/handlers/user_cache.go:93-97`、`backend/handlers/personnel.go:192`）归 **#3258** | 本单只做关系侧可判定部分（D-11 的 `TECH_MEMBER_RELATIONS`）。理由：`user_cache.go`/`personnel.go` 是本地派生/人员列表语义（#3258 的「本地缓存回写路径」范围），同批做会让本单越过 L 边界；`## Out of Scope` 显式登记并交叉引用 #3258 |
| **D-14（已由 Rev 2 满足）** 写侧 fail-closed 覆盖批量导入与绑定收口，删除 `NormalizeIAMRelationRole` | Rev 2 D3/D4 已实现（`ResolveIAMRelationRole` + 4 写入口 + 调用点收口），Rev 3 **不新增代码**；由 R2（写入口）/ R3（CSV 导入）/ R5（`SCAN_NORMALIZE_LEFT=0`）继续覆盖 |
| **D-15（新增裁决）** T12「迁移幂等」落点 = **迁移 API 幂等用例**（同一目标角色连续两次 `PUT` → 关系值一致、无重复关系行），真实环境二次执行由 Ops Follow-up 跟踪单承接 | 不在本仓交付 `--apply` 迁移脚本：D-5 已定「预生产写操作归 Ops」（红线：AI 不得改预生产数据），而只出 `--dry-run` 计划器无法证明真实写路径幂等；改用 handler 级幂等用例（R9） |
| **D-16（新增裁决）** `#2849` 既有用例**原位补 fn**，token 值保持不变；新增负例放**新文件** | 若原位把 8 例扩成 10 例，历史一次性证据 runner `scripts/verify-2849.sh` 的 `SCOPE_CASES=8` 会判红（把已验证证据变成假回归）。做法：既有用例只补 fn 入参（结果不变），fn 语义的负例写进 `technician_scope_fn_3257_test.go`（R7）与两个新 post-migration 用例（R8） |
| **GAP-1 / GAP-2（Rev 2 已登记，仍未实现）** `user_role_assign_2375_test.go` 断言翻转、`permission_manage.go:346-349` 注释口径 | Rev 3 继续保留为必做项（`## 语义变更` 表 + R3 ③ + R5 `SCAN_STALE_COMMENT_REFS=0`）。Rev 2 评论下发后未再提交，实测 `git show origin/issue-3257:backend/handlers/user_role_assign_2375_test.go` 仍断言 `repair_technician` |
| **GAP-3 / GAP-4（裁决保持）** 核心文档 `docs/spec/api/api.md` 口径漂移、一次性历史 runner `verify-2690.sh` / `verify-2540.sh` | 本单不改（D-7 / D-10），由 **#3265**（accepted）承接 |
| **新增矩阵行** | R7（判定入口 fn）/ R8（迁移后权限面回归）/ R9（迁移 API 幂等）/ R10（对账回归）；R4、R5 扩 token |
| **Gate 纪律** | 实现已存在，Rev 3 的 R1/R2/R4/R6 可复用旧产物但 provenance 必须指向最终 fix commit；**R3、R5、R7、R8、R9、R10 必须重新生成**（两遍采集，第二遍全绿） |

## 现状核对（只读）

| 事实 | 位置 | 说明 |
|---|---|---|
| 关系角色白名单已收口 4 值 | `backend/services/role_templates.go`（`IAMRelationRoles`） | `origin/issue-3257@94ec616e1` 已实现：`{OWNER, ADMIN, STAFF, member}`；`IAMRoleRepairTechnician` 常量保留为**存量读兼容** |
| 映射与 fail-closed 校验已实现 | `backend/services/role_templates.go`（`ToIAMRole` / `ResolveIAMRelationRole`）、`backend/services/iam_client.go`（4 个写入口） | 未知业务码 → `""`；非法关系角色 → `ErrInvalidIAMRelationRole`，`doRequest` 之前返回（零 HTTP） |
| 调用点收口已实现 | `backend/handlers/staff_invite.go`、`backend/handlers/user_staff.go`、`backend/services/bulk_import_accounts.go`、`backend/services/transit_site_org_backfill.go` | 中转回填对无法映射的本地角色跳过并计数（`TransitBackfillResult.Skipped`） |
| **判定入口仍按关系角色（D-12 根因）** | `backend/services/technician_scope.go:34` `IsMerchantLevelTechnician(role, orgID, tenantID)` → `role` 逐字等于 `repair_technician` 且 `oid==tid` | 迁移后关系角色变 `STAFF` → 谓词恒假 → 跨网点接手 + 商户子树可见范围同时失效 |
| 判定入口调用点（恰 2 处生产 + 1 处单测） | `backend/middleware/iam.go:708`（`GetVisibleOrgIDs`）、`backend/handlers/repair.go:620`（`merchantTechnicianCoversSite`）、`backend/services/technician_scope_test.go:97` | 无第 4 处（`git grep -n IsMerchantLevelTechnician` 现场取得） |
| fn 的来源 | `backend/middleware/iam.go:31`（`fn_roles` claim）、`:511` `GetFunctionalRoles(ctx)` | 生产 JWT 恒带 `fn_roles`；测试夹具未注入 → D-16 需要在 `backend/testutil/role_factory.go` 补字段 |
| **D-12 前置事实（不回归的充分条件）** | 存量 4 条 `repair_technician` 关系的 fn 全部含 `repair_technician`（Issue 正文：#1 `[merchant_staff, repair_technician]`，其余 3 条 `[repair_technician]`） | 因此无论「代码先上线」还是「迁移先执行」，谓词都为真；`## Ops Follow-up` 要求迁移前后复核该事实 |
| 存量违规行（预生产，active） | `member 66 / STAFF 11 / ADMIN 7 / repair_technician 4 / OWNER 3 / staff 1` | 非法 5 行：4 条 `repair_technician`（商户级）+ 1 条 `staff`（网点级，`8278bc17`） |
| 巡检脚本已实现，缺 D-11 指标 | `scripts/check-iam-relation-roles.sh`（fixture / 真实库，`SET default_transaction_read_only = on`） | 现输出 4 token（`ACTIVE_RELATION_ROWS` / `ILLEGAL_RELATION_ROLES` / `ILLEGAL_ROLE_KINDS` / `INACTIVE_IGNORED`），无「技师关系角色为 `member`」判定 |
| 对账口径已就绪（#3259 done） | `scripts/reconcile-user-cache.sh` `allowed_local_roles`：`merchant:STAFF` → `merchant_staff`，再并 fn 已知功能角色码 | 因此「关系 `STAFF` + fn `repair_technician` + 本地 `repair_technician`」判**一致**；离线 `--iam-fixture/--local-fixture` 可复现（本轮已实测 all-zero，见 R10 期望值来源） |
| 既有 2849 用例的 fn 缺口（D-16） | `backend/middleware/visible_org_2849_test.go:96`（fn 置 `[]string(nil)`）、`backend/handlers/technician_scope_2849_test.go:260`（`TestActor` 无 fn）、`backend/services/technician_scope_test.go:97`（签名无 fn） | D-12 不改这三处 → `VIS_MERCHANT_TECH_ORGS=1`（应 4）、`TAKEOVER_SAME_MERCHANT_*` 403、编译失败 |
| 注释口径失真（GAP-2 + D-12） | `backend/handlers/permission_manage.go:346-349`（引用已删除的 `NormalizeIAMRelationRole`）；`backend/services/technician_scope.go:15`、`backend/middleware/iam.go:704-707`（`relation role=repair_technician`） | Rev 3 同批改写（零行为变更） |
| 迁移可走的 API | `PUT /api/admin/users/:id/roles`（`backend/main.go:890` → `permission_manage.go:245` `SetUserRole`）、`DELETE /api/sites/:id/members/:uid`（`backend/main.go:521`） | `SetUserRole` 只改 IAM 关系 `role`（fn 保留）+ 本地 `site_members` 同步，见 `## Input Truth & Tool Preflight` |
| 核心文档口径漂移（GAP-3） | `docs/spec/api/api.md:7752`、`:7819` | 归 #3265（accepted） |

## 变更设计

### D1–D7（Rev 2 已实现，Rev 3 保持，语义以本节为准）

| # | 语义（现状即目标） | 文件 |
|---|---|---|
| D1 | 写侧关系角色白名单**恰好** 4 值 `{OWNER, ADMIN, STAFF, member}`；`IAMRoleRepairTechnician` 仅存量读兼容（`role_derive.deriveByRelation` 唯一引用） | `backend/services/role_templates.go` |
| D2 | `ToIAMRole`：`merchant_admin→OWNER`、`site_admin→ADMIN`、`site_member/merchant_staff/member/user/merchant_member/repair_technician/""→STAFF`、未知码 → `""`（不再原样透传） | 同上 |
| D3 | `ResolveIAMRelationRole(role) (string, error)`：只接受规范 4 值（大小写敏感）；其余 9 类输入（`staff`/`Staff`/`owner`/`repair_technician`/`merchant_admin`/`site_member`/`user`/`""`/`WORKER`）→ `ErrInvalidIAMRelationRole`；4 个写入口在 `doRequest*` **之前**拒绝 | `backend/services/role_templates.go`、`backend/services/iam_client.go` |
| D4 | 调用点只做映射不做兜底（邀请 / 激活 / CSV 导入）；中转回填无法映射 → 跳过并计数 | `backend/handlers/staff_invite.go`、`backend/handlers/user_staff.go`、`backend/services/bulk_import_accounts.go`、`backend/services/transit_site_org_backfill.go` |
| D4b | `toIAMRole` doc comment 改为「映射唯一在 `services.ToIAMRole`；未知码返回空串；写入口 `ResolveIAMRelationRole` fail-closed」 | `backend/handlers/permission_manage.go:346-349` |
| D5 | 只读巡检脚本（fixture / 真实库；`DB_WRITES=0`；`--expect-none` = 例行对账前置） | `scripts/check-iam-relation-roles.sh` |
| D6 | 文档：§3.2 口径同步（4 值 + `repair_technician → STAFF`）+ §3.3 存量迁移 runbook（5 行表，走 API，禁止裸 `UPDATE`）+ §9.5 前置检查 | `docs/ops/user-cache-reconcile.md` |
| D7 | 证据执行器 `r1`–`r6` + `selfcheck`；`source scripts/verify-lib.sh`；`verify_lib_provenance` / `verify_lib_finish` 对账；重命令经 `heavy-run.sh` | `scripts/verify-3257.sh` |

### D12 判定入口改为功能角色判定（Rev 3 新增实现）

```go
// backend/services/technician_scope.go
// 商户级技师 = fn_roles 含 repair_technician 且 oid == tid（本组织即租户根组织）。
// 关系角色（OWNER/ADMIN/STAFF/member）只表达"能否登录/属于哪个组织"，不承载技师能力。
func IsMerchantLevelTechnician(funcRoles []string, orgID, tenantID string) bool
```

- 逐字比较（`EqualFold` + `TrimSpace`，与 `ContainsTechnicianRole` 同口径）。
- `oid`/`tid` 任一为空 → `false`（与现状一致）。
- 存量网点技师（`tid`=商户、`oid`=网点）→ `false`（不扩面，`#2849` D6 语义保持）。
- 调用点同批更新（**不许留一处按关系角色判定**）：
  - `backend/middleware/iam.go:708` → `services.IsMerchantLevelTechnician(GetFunctionalRoles(ctx), orgID, GetTenantID(ctx))`，并改写 `:704-707` 注释（`relation role=repair_technician` → `fn 含 repair_technician`）。
  - `backend/handlers/repair.go:620` → `services.IsMerchantLevelTechnician(middleware.GetFunctionalRoles(ctx), middleware.GetOrgID(ctx), middleware.GetTenantID(ctx))`。
- `ContainsTechnicianRole`（网点域写入拒绝）**不改**：它判的是本地 `site_members`/入参角色码，与关系角色列无关。
- 不动 `GetBusinessRole`（`backend/middleware/iam.go:623-676`）：技师业务角色仍是 `site_member`（`#2849` D6 锁定），R8 断言 `FN_VIS_BUSINESS_ROLE_IS_SITE_MEMBER=1`。

### D13 一致性契约（登记；实现归 #3258）

- 契约：`technician_profiles.status='active'` ⇔ fn 含 `repair_technician`；漂移必须由只读巡检**报告**，读取路径**不得猜测**。
- 本单只交付关系侧可判定部分（`TECH_MEMBER_RELATIONS`）；`user_cache.go` / `personnel.go` 的 `status` 过滤（T9/T10）→ #3258（`## Out of Scope` 登记）。

### D5 扩展 巡检指标（Rev 3）

`scripts/check-iam-relation-roles.sh` 增加一个判定维度（同一趟 awk，零新增连接）：

| 能力 | 语义 |
|---|---|
| `TECH_MEMBER_RELATIONS=<n>` | `is_active=1` 且 `role` 逐字 `member` 且 `functional_roles` 含 `repair_technician` 的行数（技师失去登录上下文的形态） |
| `--expect-none` | 非法行 > 0 **或** `TECH_MEMBER_RELATIONS > 0` → exit 1 |

### D15 迁移幂等（Rev 3 落点）

- 判定：对同一 `user_id` 连续两次 `PUT /api/admin/users/:id/roles {"role_code":"merchant_staff"}` → 两次都 200；下发的 IAM 关系角色恒为 `STAFF`；fake IAM 侧该用户最终**只有一条**关系（`DUPLICATE_RELATIONS=0`），`functional_roles` 不变（`SetUserRole` 不写 fn）。
- 真实环境「第二次执行 0 变更」的复核归 Ops Follow-up 跟踪单（`ILLEGAL_RELATION_ROLES=0` 复跑）。

### D7 扩展 证据执行器行（Rev 3）

`scripts/verify-3257.sh` 增加 `r7` / `r8` / `r9` / `r10`（子命令清单同步到脚本头注释与 case 分支）：

| 子命令 | 产物 | 内容 |
|---|---|---|
| `r7` | `docs/evidence/3257/R7-predicate-fn.txt` | `go test ./services -run '^(TestTechnicianScope2849|TestTechnicianScopeFn3257)$'`（fn 语义 + 8 例翻转回归） |
| `r8` | `docs/evidence/3257/R8-post-migration-scope.txt` | `go test ./middleware -run '^TestVisibleOrgIDsTechnicianFn3257$'` + `go test ./handlers -run '^TestMerchantTechnicianFn3257$'`（迁移后形态：关系 `STAFF` + fn） |
| `r9` | `docs/evidence/3257/R9-migration-idempotency.txt` | `go test ./handlers -run '^TestSetUserRoleMigrationIdempotent3257$'` |
| `r10` | `docs/evidence/3257/R10-reconcile-regression.txt` | `scripts/reconcile-user-cache.sh --json --iam-fixture …/iam-clean.tsv --local-fixture …/post-migration-local.tsv` 正例 + 负例（一行改成 `site_admin` → `ROLE_MISMATCH=1`） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 关系角色模型：白名单 4 值 / `ToIAMRole` 表 / `ResolveIAMRelationRole` 正负例（含 `TestToIAMRoleMapping2540` 断言翻转回归） | `backend/services/role_templates.go`、`backend/services/role_templates_3257_test.go`、`backend/services/role_templates_2690_test.go`、`backend/services/bulk_import_accounts_2540_test.go` | `bash scripts/verify-3257.sh r1` | 业务码与关系角色表驱动输入（含 `repair_technician`、`staff`、`owner`、`merchant_admin`、`""`） | linux（Go 单测，无外部依赖） | `WHITELIST_SIZE=4`、`WHITELIST_TECH_WRITE_LEGAL=0`、`WHITELIST_MEMBER_WRITE_LEGAL=1`、`TO_IAM_ROLE_TECH_LEGAL=1`、`TO_IAM_ROLE_TECH_STAFF=1`、`TO_IAM_ROLE_TABLE_LEGAL=9`、`TO_IAM_ROLE_UNKNOWN_EMPTY=1`、`RESOLVE_CANONICAL_ACCEPT=4`、`RESOLVE_ILLEGAL_REJECT=9`，末行 `RESULT: PASS` | `docs/evidence/3257/R1-role-model.txt` |
| R2 4 个写入口 fail-closed：非法码拒绝且零 HTTP；合法码规范下发 | `backend/services/iam_client.go`、`backend/services/iam_client_relation_role_3257_test.go` | `bash scripts/verify-3257.sh r2` | fake IAM 捕获 `PUT …/bind` 与 `PUT …/role` 请求体 | linux（httptest fake IAM） | `ENTRYPOINTS=4`、`LEGAL_ACCEPTED=16`、`LEGAL_PAYLOAD_CANONICAL=16`、`ILLEGAL_REJECTED=36`、`ILLEGAL_HTTP_CALLS=0`，末行 `RESULT: PASS` | `docs/evidence/3257/R2-write-failclosed.txt` |
| R3 调用点收口：邀请 / 激活 / 管理员改角色 / CSV 导入 / 中转回填产出合法关系角色 | `backend/handlers/staff_invite.go`、`backend/handlers/user_staff.go`、`backend/services/bulk_import_accounts.go`、`backend/services/transit_site_org_backfill.go`、`backend/handlers/staff_invite_role_2687_test.go`、`backend/handlers/user_activate_role_2540_test.go`、`backend/handlers/user_role_assign_2375_test.go`、`backend/services/bulk_import_accounts_2540_test.go`、`backend/services/transit_site_org_backfill_3257_test.go` | `bash scripts/verify-3257.sh r3` | 商户级技师邀请 / 技师激活 / 管理员改角色 / CSV 导入三行 / 中转回填 5 类本地角色 | linux（postgres 测试库 + fake IAM） | `R3_INVITE_EXIT=0`、`BIND_NON_WHITELIST=0`、`R3_ACTIVATE_EXIT=0`、`ILLEGAL_ROLE_COUNT=0`、`R3_TRANSIT_EXIT=0`、`TRANSIT_BACKFILL_LEGAL=4`、`TRANSIT_BACKFILL_SKIPPED=1`、`CALLSITE_LEGAL_PAYLOADS=2`、`CALLSITE_ILLEGAL_PAYLOADS=0`、`ROLE_ASSIGN_EXIT=0`、`ROLE_ASSIGN_TECH_ROLE_IS_STAFF=1`、`BULK_IMPORT_EXIT=0`、`BULK_IMPORT_BUSINESS_ROLE_AS_IAM=0`、`BULK_IMPORT_LEGACY_IS_STAFF=1`，末行 `RESULT: PASS` | `docs/evidence/3257/R3-callsite.txt` |
| R4 只读巡检：非法关系角色 + D-11 技师关系非 `member` 判定（含 `--expect-none` 正负例） | `scripts/check-iam-relation-roles.sh`、`docs/evidence/3257/fixture/iam.tsv`、`docs/evidence/3257/fixture/iam-clean.tsv`、`docs/evidence/3257/fixture/iam-tech-member.tsv` | `bash scripts/verify-3257.sh r4` | fixture：9 条 active（5 非法 / 4 合法）+ 1 条 inactive 非法；专项 fixture：1 条 `member` + fn 含技师 | linux（fixture 模式，零 DB 连接） | `DIRTY_ACTIVE_RELATION_ROWS=9`、`DIRTY_ILLEGAL_RELATION_ROLES=5`、`DIRTY_ROLE_KINDS=2`、`INACTIVE_IGNORED=1`、`DIRTY_TECH_MEMBER=0`、`DIRTY_EXPECT_RC=1`、`CLEAN_ILLEGAL_RELATION_ROLES=0`、`CLEAN_TECH_MEMBER=0`、`CLEAN_EXPECT_RC=0`、`TECHMEMBER_TECH_MEMBER=1`、`TECHMEMBER_EXPECT_RC=1`、`DB_WRITES=0`，末行 `RESULT: PASS` | `docs/evidence/3257/R4-scan.txt` |
| R5 文档口径同步 + 静态审计（旧兜底归零、legacy 读引用唯一、注释无残留、文档明示技师目标 `STAFF`） | `docs/ops/user-cache-reconcile.md`、`backend/services/role_templates.go`、`backend/handlers/permission_manage.go`、`backend/services/technician_scope.go`、`backend/middleware/iam.go` | `bash scripts/verify-3257.sh r5` | 仓库静态清点（当前 HEAD 源码 + 文档） | linux | `SCAN_NORMALIZE_LEFT=0`、`SCAN_STALE_COMMENT_REFS=0`、`SCAN_STALE_PREDICATE_COMMENT=0`、`SCAN_LEGACY_READ_REFS=1`、`SCAN_WHITELIST_TECH=0`、`DOC_CALIBER_FILES=1`、`DOC_RUNBOOK_ROWS=5`、`DOC_TECH_STAFF_TARGET=1`，末行 `RESULT: PASS` | `docs/evidence/3257/R5-docs-static.txt` |
| R6 编译冒烟 | `backend/`（整模块） | `bash scripts/verify-3257.sh r6` | `cd backend && go build ./...` | linux | `BUILD_RC=0`，末行 `RESULT: PASS` | `docs/evidence/3257/R6-build.txt` |
| R7 判定入口按 fn 生效（D-12）：关系角色 `STAFF` + fn 技师 → 商户级；只有关系角色无 fn → 非商户级；fn 技师但 `oid!=tid` → 非商户级 | `backend/services/technician_scope.go`、`backend/services/technician_scope_test.go`、`backend/services/technician_scope_fn_3257_test.go` | `bash scripts/verify-3257.sh r7` | `IsMerchantLevelTechnician` 表驱动输入（fn × oid/tid） | linux（Go 单测 + 事务回滚 DB） | `FN_TECH_CASES=4`、`FN_TECH_MISMATCH=0`、`FN_MERCHANT_TECH_TRUE=1`、`FN_RELATION_ONLY_FALSE=1`、`FN_SITE_TECH_FALSE=1`、`FN_EMPTY_FN_FALSE=1`，末行 `RESULT: PASS` | `docs/evidence/3257/R7-predicate-fn.txt` |
| R8 迁移后权限面不回退：关系 `STAFF` + fn 技师的商户子树可见范围与跨网点接手/受理；他商户拒绝；存量网点技师不变 | `backend/middleware/iam.go`、`backend/handlers/repair.go`、`backend/middleware/visible_org_2849_test.go`、`backend/middleware/visible_org_fn_3257_test.go`、`backend/handlers/technician_scope_2849_test.go`、`backend/handlers/merchant_technician_fn_3257_test.go`、`backend/testutil/role_factory.go` | `bash scripts/verify-3257.sh r8` | JWT：`role=STAFF`、`fn_roles=[repair_technician]`、`oid==tid==商户根`；网点/他商户对照 | linux（httptest IAM 组织树 + postgres 测试库） | `R8_VIS_EXIT=0`、`FN_VIS_MERCHANT_TECH_ORGS=4`、`FN_VIS_CROSS_MERCHANT=0`、`FN_VIS_BUSINESS_ROLE_IS_SITE_MEMBER=1`、`FN_VIS_MISMATCH=0`、`R8_HANDLER_EXIT=0`、`FN_TECH_TAKEOVER_SAME_MERCHANT_ALLOW=1`、`FN_TECH_TAKEOVER_CROSS_MERCHANT_DENY=1`、`FN_TECH_ACCEPT_CROSS_MERCHANT_DENY=1`、`FN_TECH_LEGACY_SITE_ALLOW=1`、`FN_TECH_MISMATCH=0`，末行 `RESULT: PASS` | `docs/evidence/3257/R8-post-migration-scope.txt` |
| R9 迁移 API 幂等（D-15）：同一目标角色连续两次 `PUT /api/admin/users/:id/roles` → 关系值一致、无重复关系、fn 不变 | `backend/handlers/permission_manage.go`、`backend/handlers/user_role_migration_3257_test.go` | `bash scripts/verify-3257.sh r9` | 有状态 fake IAM（记录每用户最终关系集合与 fn） | linux（postgres 测试库 + fake IAM） | `MIGRATION_IDEMPOTENT_PUTS=2`、`MIGRATION_FINAL_RELATION_ROLE_IS_STAFF=1`、`MIGRATION_DUPLICATE_RELATIONS=0`、`MIGRATION_FAILED_CALLS=0`、`MIGRATION_MISMATCH=0`，末行 `RESULT: PASS` | `docs/evidence/3257/R9-migration-idempotency.txt` |
| R10 对账回归（迁移后形态）：关系 `STAFF` + fn 技师的本地 `repair_technician` 不报 `ROLE_MISMATCH`；负例（本地改成 `site_admin`）必须报 | `scripts/reconcile-user-cache.sh`、`docs/evidence/3257/fixture/iam-clean.tsv`、`docs/evidence/3257/fixture/post-migration-local.tsv` | `bash scripts/verify-3257.sh r10` | 离线 fixture（8 条本地 × 9 条 IAM active） | linux（fixture 模式，零 DB 连接） | `RECONCILE_EXIT=0`、`RECONCILE_ROLE_MISMATCH=0`、`RECONCILE_TENANT_MISMATCH=0`、`RECONCILE_ORG_MISMATCH=0`、`RECONCILE_NIL_UUID=0`、`RECONCILE_ROLE_UNVERIFIED=0`、`RECONCILE_DB_WRITES=0`、`RECONCILE_NEG_ROLE_MISMATCH=1`，末行 `RESULT: PASS` | `docs/evidence/3257/R10-reconcile-regression.txt` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 关系角色白名单（唯一写侧判定） | `backend/services/role_templates.go` | 4 值；`ResolveIAMRelationRole` 为唯一校验点 |
| 业务码映射（唯一映射点） | `backend/services/role_templates.go`（`ToIAMRole`） | 未知码 → `""` |
| 写入口（调用方给角色） | `backend/services/iam_client.go`（`BindUserToOrganization*` / `UpdateUserRoleInOrg*`） | 恰 4 个；`Unbind*` 不带 role |
| 技师判定入口（唯一谓词） | `backend/services/technician_scope.go:34` | D-12 改为 fn 判定；调用点恰 2 处（`middleware/iam.go:708`、`handlers/repair.go:620`） |
| fn claim 来源 | `backend/middleware/iam.go:31`、`:511` | JWT `fn_roles` → ctx `functional_roles` |
| `member` 语义（D-11 依据） | `docs/topics/iam/iam-notes.md:39`；beaconiam `internal/auth/login_contexts.go:38-40`、`internal/service/permission_calc.go:22-24` | `member` 不产生登录上下文、`cus_perm=0` |
| 巡检脚本 | `scripts/check-iam-relation-roles.sh` | 现 4 token；Rev 3 增 `TECH_MEMBER_RELATIONS` |
| 对账脚本与口径 | `scripts/reconcile-user-cache.sh`（`allowed_local_roles`）、`docs/ops/user-cache-reconcile.md` §3.2 | #3259 已收口；离线 fixture 可复现（R10） |
| 端点表 | `backend/main.go:890`、`:521` | 见下「端点核对」 |

**端点核对（Endpoint Table Rule）**

| 端点（完整 `METHOD /api/path`） | 注册位置 | 用途 |
|---|---|---|
| `PUT /api/admin/users/:id/roles` | `backend/main.go:890` → `backend/handlers/permission_manage.go:245` `SetUserRole` | 存量 5 行关系角色改为合法值（只改 IAM `role`，fn/cus_perm 保留；R9 幂等用例） |
| `DELETE /api/sites/:id/members/:uid` | `backend/main.go:521` → `backend/handlers/site_member.go` `RemoveMember` | 解除 `8278bc17` 的网点关系（Ops Follow-up 执行） |

- 交付前自查：`bash scripts/api-endpoint-check.sh --check docs/evidence/3257/plan.md` 必须 `OK=n UNKNOWN=0` 且 `TOTAL>0`。
  本表只登记本仓端点（beaconiam 侧路径不登记：它不是 `backend/main.go` 的路由）。

**差异核对与损坏输入拒绝**

- `IAMRelationRoles` 必须**恰好** 4 个元素且不含 `repair_technician`（`WHITELIST_SIZE` / `WHITELIST_TECH_WRITE_LEGAL`）。
- `ToIAMRole` 未知码返回 `""`；`ResolveIAMRelationRole("")` 必须报错（不得回落 `STAFF`）。
- 写入口拒绝必须发生在 `doRequest*` 之前：`ILLEGAL_HTTP_CALLS=0`（不是「先发再回滚」）。
- 巡检脚本 `is_active=0` 的行永不计数；`role` 逐字比较（`staff` 非法、`STAFF` 合法）；`TECH_MEMBER_RELATIONS` 只在 active 行、`role=="member"` 且 fn 含 `repair_technician` 时计数。
- **D-12 输入前提**：迁移（关系 → `STAFF`）与代码上线的先后不影响判定，前提是 4 条存量行的 fn 含 `repair_technician`（Issue 正文已列）。若 Ops 实测出现 `role=repair_technician` 但 fn 不含技师的行 → **停止上线并回架构师**（该行升级后会失去商户子树范围）。
- R10 fixture 的 `local.tsv` 第 3 列（`tenant_id`）必须等于 IAM 侧推导的租户根（`iam-clean.tsv` 中 `u-lower-0009` 的 `org_parent_id` 为 `org-kadansa-xy`）→ 否则误报 `TENANT_MISMATCH`（本轮已实测）。
- 迁移 runbook 的 5 行目标若与实测分布不符（行数 ≠ 5 / 出现新非法值）→ 执行前停下回架构师，不在执行期改口径。

**工具预检（light 边界）**

- 本轮只用 `gh` / `git` / `grep` / `sed` / `ls` / `awk` / `cat` 与只读代码阅读；未运行 `go`、`make`、全量 pre-ready，未创建 worktree。
- 只读复算：`bash scripts/reconcile-user-cache.sh --json --iam-fixture tmp/… --local-fixture tmp/…`（fixture 模式，`DB_WRITES=0`），用于确定 R10 的期望值（正例全 0 / 负例 `ROLE_MISMATCH=1`）。
- 行号与命令输出由本机只读命令现场取得，`/work` 必须重跑同一命令并以输出为准。

**Core Document 一致性扫描**

- `AGENTS.md` 的 `## Core Documents` 含 `docs/spec/permissions.md`、`docs/topics/iam/iam-notes.md`、`docs/spec/api/api.md`。
- 本单**不修改**任何核心文档：`docs/spec/permissions.md:38` 描述 beaconiam 侧合法值集合（含 `WORKER`），本单只收窄 tuneloop 写侧白名单；`PUT /api/admin/users/:id/roles` 成功契约与 `role_code` 取值不变（非法码走既有 `50000` 分支）。
- 因此不声明 `[Core Update Required]`；`docs/spec/api/api.md:7752`/`:7819` 的旧口径漂移（GAP-3）由 **#3265**（accepted）承接（D-7）。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 写侧白名单 | 恰好 `{OWNER, ADMIN, STAFF, member}`；`WORKER` 仅读兼容 | architect | 本计划 accept | 保留 `repair_technician` → R1 `WHITELIST_TECH_WRITE_LEGAL=1` 判红 |
| D-2 业务码映射 | `repair_technician`/`member`/`user`/`merchant_member`/`merchant_staff`/`site_member` → `STAFF`；未知码 `""` | architect | 本计划 accept | 未知码原样透传 → R1 `TO_IAM_ROLE_UNKNOWN_EMPTY=0` |
| D-3 写侧校验形态 | `ResolveIAMRelationRole`（fail-closed、大小写敏感），删除 `NormalizeIAMRelationRole` | architect | 本计划 accept | 保留静默降级 → R2 `ILLEGAL_REJECTED=0` |
| D-4 单点收口 | 映射唯一在 `ToIAMRole`、校验唯一在 4 个写入口；调用点不自造关系角色 | architect | 本计划 accept | 调用点各自兜底 → R5 `SCAN_NORMALIZE_LEFT>0` |
| D-5 存量迁移执行 | 本单交付巡检 + runbook；预生产写操作归 Ops Follow-up（`waitForConfirm` 跟踪单） | ops | 本计划 accept | 写回合同行 → 预生产写操作与 merge 互为前置（红线） |
| D-6 对账脚本 | `scripts/reconcile-user-cache.sh` 不改（口径已由 #3259 收口），本单只做回归 | architect | 本计划 accept | 同批改脚本 → 与 #3259 冲突 |
| D-7 核心文档 | `api.md` 口径漂移本单不改，由 **#3265** 承接 | architect | #3265 accepted | 本单直改核心文档 → 越过 `## Core Update` 流程 |
| D-8 模型/枚举/迁移 | 零 DDL、零 `database/migrations/` 变更、零持久化模型字段变更 | architect | 已核对（`### Files` 无模型/迁移文件） | 触碰迁移 → `db-migration-check` 转强制并重写计划 |
| D-9 不新增用户可见文案 | 非法码复用既有 `50000`/成员端点既有失败分支 | architect | 本计划 accept | 新增 4xx 码 → `api.md` 漂移 |
| D-10 一次性历史证据 runner | `verify-2690.sh`、`verify-2540.sh` 不改写、不复跑；可复跑性并入 #3265 | architect | #3265 accepted | 本单改写 → 与历史证据快照冲突 |
| **D-11 技师关系角色目标** | `STAFF`（**禁止 `member`**）；巡检 `TECH_MEMBER_RELATIONS=0` | architect | 本计划 accept | 改成 `member` → 技师失去登录上下文（`login_contexts.go:38-40`），R4 `TECHMEMBER_*` 与 R8 双重判红 |
| **D-12 技师判定入口** | `IsMerchantLevelTechnician` 按 **fn** 判定；调用点同批；`GetBusinessRole` 不动 | architect | 本计划 accept | 仍按关系角色 → 迁移后 R8 `FN_VIS_MERCHANT_TECH_ORGS=1`、`FN_TECH_TAKEOVER_SAME_MERCHANT_ALLOW=0` |
| **D-13 profile 一致性契约** | 契约登记在本单；`user_cache.go` / `personnel.go` 的 `status` 过滤归 **#3258** | architect | #3258 = todo（已登记 Out of Scope） | 本单同批改读取路径 → 越过 L 边界且与 #3258 重复 |
| **D-14 fail-closed 覆盖面** | 由 Rev 2 D3/D4 已满足，Rev 3 不新增代码，只由 R2/R3/R5 覆盖 | architect | 实现已提交（`94ec616e1`） | 回退任一处 → R2/R3 判红 |
| **D-15 T12 落点** | 迁移 API 幂等用例（R9）；真实环境二次执行归 Ops Follow-up | architect | 本计划 accept | 无幂等证据 → T12 缺口，`## Ops Follow-up` 无判据 |
| **D-16 2849 用例处理** | 既有用例原位补 fn（token 不变）；负例写新文件 | architect | 本计划 accept | 原位扩例 → `verify-2849.sh` 的 `SCOPE_CASES=8` 变成假回归 |

## Out of Scope

- `scripts/reconcile-user-cache.sh` 的对账口径改造 → #3259（done）。
- 维修师分配/邀请链路**补写** `functional_roles=repair_technician`（含 `8278bc17`）→ **#3258**（todo）。
- **D-13 的读取路径实现**：`backend/handlers/user_cache.go:93-97`（profile 未过滤 `status` → 停用技师仍产出技师候选）与 `backend/handlers/personnel.go:192`（`is_technician` 未过滤 `status='active'`）→ **#3258**（其范围已含「本地缓存回写路径」与「判定入口清点」）。本单只登记契约 + 关系侧巡检。
- 技师身份 org 化模型与预生产身份迁移（`--provision-technician-orgs` 等三个命令、runbook）→ #3231（abort）/ #3240（accepted）。
- 核心文档更新（`docs/spec/permissions.md`、`docs/topics/iam/iam-notes.md`、`docs/spec/api/api.md`）→ 需 Issue 正文 `## Core Update`，本单不改；`api.md` §10.18.4/§10.18.7 口径漂移由 **#3265** 承接（GAP-3）。
- 一次性历史证据 runner 的可复跑性（`scripts/verify-2690.sh:120`、`scripts/verify-2540.sh:150-183`）→ #3265 待办 2（GAP-4 / D-10）。
- 预生产/生产环境的实际写操作（红线：AI 不得自行改预生产数据）→ `## Ops Follow-up`。
- 宿主 cron/unit 副本的接线（`scripts/reconcile-user-cache-cron.sh` 前置调用巡检）：宿主安装副本与本仓脚本需同批升级（#2630），归 Ops-Followup。

## G0 Golden Acceptance

| 记录 | fixture | entry | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 9 个业务码 × 映射 + 4 个规范关系角色 + 9 类非法输入 | `bash scripts/verify-3257.sh r1` | `docs/evidence/3257/R1-role-model.txt` | 9 个 token 符合期望；`RESULT: PASS` | 白名单加回 `repair_technician` → `WHITELIST_TECH_WRITE_LEGAL=1`；`Resolve("")` 回落 STAFF → `RESOLVE_ILLEGAL_REJECT=8` | 首行 `# build=` / `# commit=` / `# dirty=false` |
| G0-R2 | 4 入口 × (4 合法 + 9 非法) = 52 次调用 | `bash scripts/verify-3257.sh r2` | `docs/evidence/3257/R2-write-failclosed.txt` | 5 个 token 符合期望；fake IAM 记录与断言逐条对应 | 去掉写入口校验 → `ILLEGAL_REJECTED=0`、`ILLEGAL_HTTP_CALLS=36` | 同上 |
| G0-R3 | 技师邀请 / 技师激活 / 管理员改角色（2375）/ CSV 导入（2540）/ 中转回填 5 类本地角色 | `bash scripts/verify-3257.sh r3` | `docs/evidence/3257/R3-callsite.txt` | 14 个 token 符合期望；捕获 payload 全在 `IAMRelationRoles` 内 | 回填恢复原样透传 → `TRANSIT_BACKFILL_SKIPPED=0`；2375 断言不翻转 → `ROLE_ASSIGN_EXIT` 非 0、`ROLE_ASSIGN_TECH_ROLE_IS_STAFF=0` | 同上 |
| G0-R4 | `iam.tsv`（9 active：5 非法 + 4 合法；1 inactive）+ `iam-clean.tsv` + `iam-tech-member.tsv`（1 条 `member` + fn 技师） | `bash scripts/verify-3257.sh r4` | `docs/evidence/3257/R4-scan.txt` | 12 个 token 符合期望；三次 `--expect-none` 退出码 1/0/1 | 把 inactive 行计入 → `DIRTY_ILLEGAL_RELATION_ROLES=6`；判定改大小写不敏感 → `DIRTY_ILLEGAL_RELATION_ROLES=4`；`TECH_MEMBER_RELATIONS` 不参与 `--expect-none` → `TECHMEMBER_EXPECT_RC=0` | 同上 |
| G0-R5 | 当前 HEAD 源码 + `docs/ops/user-cache-reconcile.md` + 3 个注释口径文件 | `bash scripts/verify-3257.sh r5` | `docs/evidence/3257/R5-docs-static.txt` | 8 个 token 符合期望 | 文档保留 `repair_technician → repair_technician` → `DOC_CALIBER_FILES=0`；文档未写技师目标 `STAFF` → `DOC_TECH_STAFF_TARGET=0`；`technician_scope.go`/`iam.go` 注释仍写 `role=repair_technician` → `SCAN_STALE_PREDICATE_COMMENT>0` | 同上 |
| G0-R6 | 无（编译） | `bash scripts/verify-3257.sh r6` | `docs/evidence/3257/R6-build.txt` | `BUILD_RC=0` | 引入类型错误 → `BUILD_RC` 非 0 | 同上 |
| G0-R7 | 4 组 (fn, oid, tid)：技师 fn@根 / 仅关系角色@根 / 技师 fn@网点 / 无 fn@根 | `bash scripts/verify-3257.sh r7` | `docs/evidence/3257/R7-predicate-fn.txt` | 6 个 token 符合期望；`SCOPE_CASES=8`/`SCOPE_MISMATCH=0` 回归不变 | 谓词回退成 `role==repair_technician` → `FN_RELATION_ONLY_FALSE=0`、`FN_MERCHANT_TECH_TRUE=0` | 同上 |
| G0-R8 | 组织树 M(4 orgs) + 他商户 O；JWT `STAFF` + fn 技师；本商户网点 / 他商户网点各 1 个维修工单 | `bash scripts/verify-3257.sh r8` | `docs/evidence/3257/R8-post-migration-scope.txt` | 11 个 token 符合期望；`TECH_BUSINESS_ROLE=site_member` 保持 | 谓词仍按关系角色 → `FN_VIS_MERCHANT_TECH_ORGS=1`、`FN_TECH_TAKEOVER_SAME_MERCHANT_ALLOW=0`；可见范围扩到他商户 → `FN_VIS_CROSS_MERCHANT=1` | 同上 |
| G0-R9 | 1 个商户级技师（本地 `users` + fake IAM 关系行），连续两次 `PUT` `role_code=merchant_staff` | `bash scripts/verify-3257.sh r9` | `docs/evidence/3257/R9-migration-idempotency.txt` | 5 个 token 符合期望 | 第二次 `PUT` 新建第二条关系 → `MIGRATION_DUPLICATE_RELATIONS=1`；映射回退到 `repair_technician` → `MIGRATION_FINAL_RELATION_ROLE_IS_STAFF=0` | 同上 |
| G0-R10 | `iam-clean.tsv`（迁移后 9 active）+ `post-migration-local.tsv`（8 本地行，3 技师本地 `repair_technician`）+ 负例副本（1 行改 `site_admin`） | `bash scripts/verify-3257.sh r10` | `docs/evidence/3257/R10-reconcile-regression.txt` | 8 个 token 符合期望（正例全 0、负例 1） | 允许集合去掉 fn 并集 → `RECONCILE_ROLE_MISMATCH` 非 0；本地 `tenant_id` 写错根组织 → `RECONCILE_TENANT_MISMATCH=1` | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3257.sh r1 > docs/evidence/3257/R1-role-model.txt 2>&1` | `docs/evidence/3257/R1-role-model.txt` | exit 0；首行 provenance；token `WHITELIST_SIZE`、`WHITELIST_TECH_WRITE_LEGAL`、`WHITELIST_MEMBER_WRITE_LEGAL`、`TO_IAM_ROLE_TECH_LEGAL`、`TO_IAM_ROLE_TECH_STAFF`、`TO_IAM_ROLE_TABLE_LEGAL`、`TO_IAM_ROLE_UNKNOWN_EMPTY`、`RESOLVE_CANONICAL_ACCEPT`、`RESOLVE_ILLEGAL_REJECT`；末行 `RESULT: PASS` | `WHITELIST_SIZE=4`、`WHITELIST_TECH_WRITE_LEGAL=0`、`WHITELIST_MEMBER_WRITE_LEGAL=1`、`TO_IAM_ROLE_TECH_LEGAL=1`、`TO_IAM_ROLE_TECH_STAFF=1`、`TO_IAM_ROLE_TABLE_LEGAL=9`、`TO_IAM_ROLE_UNKNOWN_EMPTY=1`、`RESOLVE_CANONICAL_ACCEPT=4`、`RESOLVE_ILLEGAL_REJECT=9` | 白名单加回 `repair_technician` → `WHITELIST_TECH_WRITE_LEGAL=1`；`Resolve("")` 回落 STAFF → `RESOLVE_ILLEGAL_REJECT=8` | dev |
| R2 | `bash scripts/verify-3257.sh r2 > docs/evidence/3257/R2-write-failclosed.txt 2>&1` | `docs/evidence/3257/R2-write-failclosed.txt` | exit 0；首行 provenance；token `ENTRYPOINTS`、`LEGAL_ACCEPTED`、`LEGAL_PAYLOAD_CANONICAL`、`ILLEGAL_REJECTED`、`ILLEGAL_HTTP_CALLS`；末行 `RESULT: PASS` | `ENTRYPOINTS=4`、`LEGAL_ACCEPTED=16`、`LEGAL_PAYLOAD_CANONICAL=16`、`ILLEGAL_REJECTED=36`、`ILLEGAL_HTTP_CALLS=0` | 写入口去掉校验 → `ILLEGAL_REJECTED=0`、`ILLEGAL_HTTP_CALLS=36` | dev |
| R3 | `bash scripts/verify-3257.sh r3 > docs/evidence/3257/R3-callsite.txt 2>&1` | `docs/evidence/3257/R3-callsite.txt` | exit 0；首行 provenance；token `R3_INVITE_EXIT`、`BIND_NON_WHITELIST`、`R3_ACTIVATE_EXIT`、`ILLEGAL_ROLE_COUNT`、`R3_TRANSIT_EXIT`、`TRANSIT_BACKFILL_LEGAL`、`TRANSIT_BACKFILL_SKIPPED`、`CALLSITE_LEGAL_PAYLOADS`、`CALLSITE_ILLEGAL_PAYLOADS`、`ROLE_ASSIGN_EXIT`、`ROLE_ASSIGN_TECH_ROLE_IS_STAFF`、`BULK_IMPORT_EXIT`、`BULK_IMPORT_BUSINESS_ROLE_AS_IAM`、`BULK_IMPORT_LEGACY_IS_STAFF`；末行 `RESULT: PASS` | `R3_INVITE_EXIT=0`、`BIND_NON_WHITELIST=0`、`R3_ACTIVATE_EXIT=0`、`ILLEGAL_ROLE_COUNT=0`、`R3_TRANSIT_EXIT=0`、`TRANSIT_BACKFILL_LEGAL=4`、`TRANSIT_BACKFILL_SKIPPED=1`、`CALLSITE_LEGAL_PAYLOADS=2`、`CALLSITE_ILLEGAL_PAYLOADS=0`、`ROLE_ASSIGN_EXIT=0`、`ROLE_ASSIGN_TECH_ROLE_IS_STAFF=1`、`BULK_IMPORT_EXIT=0`、`BULK_IMPORT_BUSINESS_ROLE_AS_IAM=0`、`BULK_IMPORT_LEGACY_IS_STAFF=1` | 回填保留原样透传 → `TRANSIT_BACKFILL_SKIPPED=0`；2375 断言不翻转 → `ROLE_ASSIGN_EXIT` 非 0 且 `ROLE_ASSIGN_TECH_ROLE_IS_STAFF=0` | dev |
| R4 | `bash scripts/verify-3257.sh r4 > docs/evidence/3257/R4-scan.txt 2>&1` | `docs/evidence/3257/R4-scan.txt` | exit 0；首行 provenance；token `DIRTY_ACTIVE_RELATION_ROWS`、`DIRTY_ILLEGAL_RELATION_ROLES`、`DIRTY_ROLE_KINDS`、`INACTIVE_IGNORED`、`DIRTY_TECH_MEMBER`、`DIRTY_EXPECT_RC`、`CLEAN_ILLEGAL_RELATION_ROLES`、`CLEAN_TECH_MEMBER`、`CLEAN_EXPECT_RC`、`TECHMEMBER_TECH_MEMBER`、`TECHMEMBER_EXPECT_RC`、`DB_WRITES`；末行 `RESULT: PASS` | `DIRTY_ACTIVE_RELATION_ROWS=9`、`DIRTY_ILLEGAL_RELATION_ROLES=5`、`DIRTY_ROLE_KINDS=2`、`INACTIVE_IGNORED=1`、`DIRTY_TECH_MEMBER=0`、`DIRTY_EXPECT_RC=1`、`CLEAN_ILLEGAL_RELATION_ROLES=0`、`CLEAN_TECH_MEMBER=0`、`CLEAN_EXPECT_RC=0`、`TECHMEMBER_TECH_MEMBER=1`、`TECHMEMBER_EXPECT_RC=1`、`DB_WRITES=0` | 判定改大小写不敏感 → `DIRTY_ILLEGAL_RELATION_ROLES=4`；inactive 计入 → `INACTIVE_IGNORED=0`；`TECH_MEMBER_RELATIONS` 不参与 `--expect-none` → `TECHMEMBER_EXPECT_RC=0` | dev |
| R5 | `bash scripts/verify-3257.sh r5 > docs/evidence/3257/R5-docs-static.txt 2>&1` | `docs/evidence/3257/R5-docs-static.txt` | exit 0；首行 provenance；token `SCAN_NORMALIZE_LEFT`、`SCAN_STALE_COMMENT_REFS`、`SCAN_STALE_PREDICATE_COMMENT`、`SCAN_LEGACY_READ_REFS`、`SCAN_WHITELIST_TECH`、`DOC_CALIBER_FILES`、`DOC_RUNBOOK_ROWS`、`DOC_TECH_STAFF_TARGET`；末行 `RESULT: PASS` | `SCAN_NORMALIZE_LEFT=0`、`SCAN_STALE_COMMENT_REFS=0`、`SCAN_STALE_PREDICATE_COMMENT=0`、`SCAN_LEGACY_READ_REFS=1`、`SCAN_WHITELIST_TECH=0`、`DOC_CALIBER_FILES=1`、`DOC_RUNBOOK_ROWS=5`、`DOC_TECH_STAFF_TARGET=1` | 文档未同步 → `DOC_CALIBER_FILES=0`；注释保留 `NormalizeIAMRelationRole` → `SCAN_STALE_COMMENT_REFS=1`；注释仍写 `role=repair_technician` → `SCAN_STALE_PREDICATE_COMMENT` 非 0 | dev |
| R6 | `bash scripts/verify-3257.sh r6 > docs/evidence/3257/R6-build.txt 2>&1` | `docs/evidence/3257/R6-build.txt` | exit 0；首行 provenance；token `BUILD_RC`；末行 `RESULT: PASS` | `BUILD_RC=0` | 制造编译错误 → `BUILD_RC` 非 0 | dev |
| R7 | `bash scripts/verify-3257.sh r7 > docs/evidence/3257/R7-predicate-fn.txt 2>&1` | `docs/evidence/3257/R7-predicate-fn.txt` | exit 0；首行 provenance；token `FN_TECH_CASES`、`FN_TECH_MISMATCH`、`FN_MERCHANT_TECH_TRUE`、`FN_RELATION_ONLY_FALSE`、`FN_SITE_TECH_FALSE`、`FN_EMPTY_FN_FALSE`；末行 `RESULT: PASS` | `FN_TECH_CASES=4`、`FN_TECH_MISMATCH=0`、`FN_MERCHANT_TECH_TRUE=1`、`FN_RELATION_ONLY_FALSE=1`、`FN_SITE_TECH_FALSE=1`、`FN_EMPTY_FN_FALSE=1` | 谓词回退成关系角色判定 → `FN_RELATION_ONLY_FALSE=0`；忽略 oid!=tid → `FN_SITE_TECH_FALSE=0` | dev |
| R8 | `bash scripts/verify-3257.sh r8 > docs/evidence/3257/R8-post-migration-scope.txt 2>&1` | `docs/evidence/3257/R8-post-migration-scope.txt` | exit 0；首行 provenance；token `R8_VIS_EXIT`、`FN_VIS_MERCHANT_TECH_ORGS`、`FN_VIS_CROSS_MERCHANT`、`FN_VIS_BUSINESS_ROLE_IS_SITE_MEMBER`、`FN_VIS_MISMATCH`、`R8_HANDLER_EXIT`、`FN_TECH_TAKEOVER_SAME_MERCHANT_ALLOW`、`FN_TECH_TAKEOVER_CROSS_MERCHANT_DENY`、`FN_TECH_ACCEPT_CROSS_MERCHANT_DENY`、`FN_TECH_LEGACY_SITE_ALLOW`、`FN_TECH_MISMATCH`；末行 `RESULT: PASS` | `R8_VIS_EXIT=0`、`FN_VIS_MERCHANT_TECH_ORGS=4`、`FN_VIS_CROSS_MERCHANT=0`、`FN_VIS_BUSINESS_ROLE_IS_SITE_MEMBER=1`、`FN_VIS_MISMATCH=0`、`R8_HANDLER_EXIT=0`、`FN_TECH_TAKEOVER_SAME_MERCHANT_ALLOW=1`、`FN_TECH_TAKEOVER_CROSS_MERCHANT_DENY=1`、`FN_TECH_ACCEPT_CROSS_MERCHANT_DENY=1`、`FN_TECH_LEGACY_SITE_ALLOW=1`、`FN_TECH_MISMATCH=0` | 谓词仍按关系角色 → `FN_VIS_MERCHANT_TECH_ORGS=1`、`FN_TECH_TAKEOVER_SAME_MERCHANT_ALLOW=0`；可见范围扩到他商户 → `FN_VIS_CROSS_MERCHANT=1` | dev |
| R9 | `bash scripts/verify-3257.sh r9 > docs/evidence/3257/R9-migration-idempotency.txt 2>&1` | `docs/evidence/3257/R9-migration-idempotency.txt` | exit 0；首行 provenance；token `MIGRATION_IDEMPOTENT_PUTS`、`MIGRATION_FINAL_RELATION_ROLE_IS_STAFF`、`MIGRATION_DUPLICATE_RELATIONS`、`MIGRATION_FAILED_CALLS`、`MIGRATION_MISMATCH`；末行 `RESULT: PASS` | `MIGRATION_IDEMPOTENT_PUTS=2`、`MIGRATION_FINAL_RELATION_ROLE_IS_STAFF=1`、`MIGRATION_DUPLICATE_RELATIONS=0`、`MIGRATION_FAILED_CALLS=0`、`MIGRATION_MISMATCH=0` | 第二次 `PUT` 新建关系 → `MIGRATION_DUPLICATE_RELATIONS=1`；映射回退 → `MIGRATION_FINAL_RELATION_ROLE_IS_STAFF=0` | dev |
| R10 | `bash scripts/verify-3257.sh r10 > docs/evidence/3257/R10-reconcile-regression.txt 2>&1` | `docs/evidence/3257/R10-reconcile-regression.txt` | exit 0；首行 provenance；token `RECONCILE_EXIT`、`RECONCILE_ROLE_MISMATCH`、`RECONCILE_TENANT_MISMATCH`、`RECONCILE_ORG_MISMATCH`、`RECONCILE_NIL_UUID`、`RECONCILE_ROLE_UNVERIFIED`、`RECONCILE_DB_WRITES`、`RECONCILE_NEG_ROLE_MISMATCH`；末行 `RESULT: PASS` | `RECONCILE_EXIT=0`、`RECONCILE_ROLE_MISMATCH=0`、`RECONCILE_TENANT_MISMATCH=0`、`RECONCILE_ORG_MISMATCH=0`、`RECONCILE_NIL_UUID=0`、`RECONCILE_ROLE_UNVERIFIED=0`、`RECONCILE_DB_WRITES=0`、`RECONCILE_NEG_ROLE_MISMATCH=1` | 允许集合去掉 fn 并集 → `RECONCILE_ROLE_MISMATCH` 非 0；本地 `tenant_id` 写错根组织 → `RECONCILE_TENANT_MISMATCH=1` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3257/R1-role-model.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R2-write-failclosed.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R3-callsite.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R4-scan.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R5-docs-static.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R6-build.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R7-predicate-fn.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R8-post-migration-scope.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R9-migration-idempotency.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3257/R10-reconcile-regression.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Ops Follow-up

- 待办（原文保留）：预生产（`preiam` / tuneloop-pre）按 `docs/ops/user-cache-reconcile.md` §3.3 的 5 行迁移表执行
  ```text
  PUT /api/admin/users/:id/roles  body {"role_code":"merchant_staff"}
  DELETE /api/sites/:id/members/:uid（仅 8278bc17）
  ```
  随后 `bash scripts/check-iam-relation-roles.sh --expect-none`（真实库模式，只读）复核。
- 验收口径：`ILLEGAL_RELATION_ROLES=0`、`TECH_MEMBER_RELATIONS=0`、`DB_WRITES=0`、`RESULT: PASS`；5 行 `functional_roles` 与 `cus_perm` 与迁移前一致；每个技师账号仍能执行「接手 / 开始 / 完成维修」（真机或 curl 回执）。
- **D-12 前置/后置复核（新增）**：迁移前后各跑一次只读 SQL，确认不存在「关系角色 `repair_technician` 但 fn 不含 `repair_technician`」的行；
  若存在，该行上线后会失去商户子树可见范围与跨网点接手 → 先由 #3258 补 fn，或在本跟踪单登记后暂缓上线。命令：
  ```bash
  bash scripts/check-iam-relation-roles.sh | sed -n 's/^DETAIL role=//p'
  ```
- 排序前提：与 #3240（技师身份 org 化迁移，accepted）**必须排序**——若 #3240 先落地，本单 5 行目标由 #3240 承接，本单只保留巡检与写侧/判定入口收口；执行前由 Owner 在该跟踪单上确认顺序。
- 承接方式：`/review` 关闭分支执行 `bash ~/.config/opencode/scripts/ops-followup.sh --origin 3257 --action ... --target ... --acceptance ... --apply`
  生成标题为 `[Ops-Followup of #3257]` 的跟踪单，仅带 `waitForConfirm`（无 `status:*`，不进入流水线）。
- 不阻塞：本单 `status:ready` 与合并不依赖该待办；「迁移后实测分布 = 0」由该跟踪单承接（同 #3244 D-4 模式）。

## Dependencies

dependencies: none

> 代码侧无前置；R1–R10 均在 dev 侧可复现。跨单协调项（非遗留依赖，不阻塞 claim / ready / merge）见
> `## Out of Scope` 与 `## Ops Follow-up`：技师功能角色补写、核心文档口径、预生产迁移排序（分别由后续单承接）。

## 语义变更：被翻转的既有断言

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/services/role_templates_2690_test.go:26-61` | `Normalize("repair_technician")=repair_technician`；`Normalize("merchant_admin")=STAFF`；`Normalize("")=STAFF` | 函数删除，改由 `ResolveIAMRelationRole` 表述：4 个规范值通过、其余输入返回 `ErrInvalidIAMRelationRole` | D-3（fail-closed） |
| `backend/services/iam_client_bind_role_2690_test.go:91-133` | 8 个输入全部 `NoError`，payload 在白名单内 | 合法 4 值 `NoError` + 规范 payload；非法输入返回错误且 fake IAM 零新增调用 | D-3 |
| `backend/handlers/staff_invite_role_2687_test.go:35` | `repair_technician` 邀请 → `IAMRoleRepairTechnician` | → `IAMRoleStaff` | D-2 |
| `backend/handlers/staff_invite_role_2687_test.go:101` | 断言不含 `member`/`user`/`merchant_admin`/`site_member` | 改为断言 `got ∈ IAMRelationRoles` | D-1（`member` 已是合法关系角色值） |
| `backend/handlers/user_activate_role_2540_test.go:303` | 白名单循环含 `IAMRoleRepairTechnician` | 换成 `IAMRoleMember` | D-1 |
| `backend/services/bulk_import_accounts_2540_test.go:124` | 非法 payload 白名单含 `IAMRoleRepairTechnician` | 换成 `IAMRoleMember` | D-1 |
| `backend/services/bulk_import_accounts_2540_test.go:209-222` | `repair_technician→repair_technician`；未知码原样返回 | `repair_technician→STAFF`；未知码 `""` | D-2 |
| `backend/handlers/user_role_assign_2375_test.go:284/310-313`（GAP-1，仍未实现） | 注释「`repair_technician`→`repair_technician`」；`assert.Equal(t, "repair_technician", rec.lastRole)` | 注释改为「技师 → `STAFF`」；`assert.Equal(t, "STAFF", rec.lastRole)`，并输出 `ROLE_ASSIGN_TECH_ROLE=<role>` 供 R3 ③ 断言 | D-2 |
| **`backend/services/technician_scope_test.go:89-97`（Rev 3）** | `IsMerchantLevelTechnician(c.role, c.orgID, c.tenantID)`，8 例按关系角色 | 签名改 `(funcRoles, orgID, tenantID)`；8 例补 `fnRoles`（技师行 `["repair_technician"]`，非技师行 nil），`SCOPE_CASES=8`/`SCOPE_MISMATCH=0` 与结果**保持不变** | D-12 + D-16 |
| **`backend/middleware/visible_org_2849_test.go:93-97,140`（Rev 3）** | `MERCHANT_TECH` 用例 `role=repair_technician` 且 `fn` 置 `nil`，期望 4 orgs | 用例补 `fn=["repair_technician"]`（关系角色保持 `repair_technician`），期望与 token（`VIS_MERCHANT_TECH_ORGS=4` 等）不变 | D-12 + D-16 |
| **`backend/handlers/technician_scope_2849_test.go:171-178,260-261`（Rev 3）** | `router2849` 只注入 `role`，商户级技师无 fn | `router2849` 增加 fn 参数（商户技师 `["repair_technician"]`、存量网点技师 nil）；`TestActor` 增 `FunctionalRoles` 并注入 `ContextKeyFunctionalRoles`（镜像生产 JWT） | D-12 + D-16 |

- 保留（显式说明「保持」）：`backend/services/role_derive.go:242`（`deriveByRelation` 读兼容旧关系行）、`backend/middleware/iam.go:623-676`（`GetBusinessRole`）、`backend/services/technician_scope.go` 的 `ContainsTechnicianRole`（网点域写入拒绝判本地角色集合）、`scripts/reconcile-user-cache.sh`（D-6）。

### Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 实现（白名单/映射/校验，已提交） | `backend/services/role_templates.go` |
| 实现（写入口 fail-closed，已提交） | `backend/services/iam_client.go` |
| 实现（调用点收口，已提交） | `backend/handlers/staff_invite.go`、`backend/handlers/user_staff.go`、`backend/services/bulk_import_accounts.go`、`backend/services/transit_site_org_backfill.go` |
| **实现（判定入口 D-12，Rev 3）** | `backend/services/technician_scope.go` |
| **实现（调用点 D-12，Rev 3）** | `backend/middleware/iam.go`、`backend/handlers/repair.go` |
| 实现（注释口径 D4b，Rev 2 起未实现） | `backend/handlers/permission_manage.go` |
| 测试基础设施（D-16） | `backend/testutil/role_factory.go` |
| 新增测试 | `backend/services/role_templates_3257_test.go`、`backend/services/iam_client_relation_role_3257_test.go`、`backend/services/transit_site_org_backfill_3257_test.go`、`backend/services/technician_scope_fn_3257_test.go`、`backend/middleware/visible_org_fn_3257_test.go`、`backend/handlers/merchant_technician_fn_3257_test.go`、`backend/handlers/user_role_migration_3257_test.go` |
| 既有测试（断言/夹具调整） | `backend/services/role_templates_2690_test.go`、`backend/services/iam_client_bind_role_2690_test.go`、`backend/services/bulk_import_accounts_2540_test.go`、`backend/handlers/staff_invite_role_2687_test.go`、`backend/handlers/user_activate_role_2540_test.go`、`backend/handlers/user_role_assign_2375_test.go`、`backend/services/technician_scope_test.go`、`backend/middleware/visible_org_2849_test.go`、`backend/handlers/technician_scope_2849_test.go` |
| 新增脚本（巡检） | `scripts/check-iam-relation-roles.sh` |
| 新增脚本（证据执行器） | `scripts/verify-3257.sh` |
| 文档（口径 + runbook） | `docs/ops/user-cache-reconcile.md` |
| 计划 | `docs/evidence/3257/plan.md` |
| 夹具 | `docs/evidence/3257/fixture/iam.tsv`、`docs/evidence/3257/fixture/iam-clean.tsv`、`docs/evidence/3257/fixture/iam-tech-member.tsv`、`docs/evidence/3257/fixture/post-migration-local.tsv` |
| 证据 | `docs/evidence/3257/R1-role-model.txt`、`docs/evidence/3257/R2-write-failclosed.txt`、`docs/evidence/3257/R3-callsite.txt`、`docs/evidence/3257/R4-scan.txt`、`docs/evidence/3257/R5-docs-static.txt`、`docs/evidence/3257/R6-build.txt`、`docs/evidence/3257/R7-predicate-fn.txt`、`docs/evidence/3257/R8-post-migration-scope.txt`、`docs/evidence/3257/R9-migration-idempotency.txt`、`docs/evidence/3257/R10-reconcile-regression.txt` |
| 证据元数据 | `docs/evidence/3257/evidence.json` |
| gate 报告 | `docs/evidence/3257/pre-ready-3257.json` |
| 只读引用（不改） | `backend/services/role_derive.go`、`backend/middleware/permissions.go`、`backend/main.go`、`scripts/reconcile-user-cache.sh`、`scripts/verify-lib.sh`、`docs/topics/iam/iam-notes.md`、`docs/spec/permissions.md`、`docs/spec/api/api.md`（GAP-3 归 #3265）、`scripts/verify-2690.sh` / `scripts/verify-2540.sh` / `scripts/verify-2849.sh`（一次性历史证据，D-10） |

### Workload

- Size: L
- Basis: Rev 2 的 8 个实现文件 + 3 个新测试 + 6 个既有断言翻转 + 2 个脚本 + 1 份文档 + 6 条证据行；Rev 3 增 3 个实现文件（判定入口 + 2 调用点）、1 个测试基础设施、4 个新测试文件、4 个既有测试补 fn、1 条巡检指标、4 条证据行（R7–R10，共 10 条产物）。
- 不拆分理由：写侧白名单（`IAMRelationRoles` / `ToIAMRole`）、判定入口（fn 谓词）与巡检/迁移 runbook 共用**同一身份口径**（技师 = 关系 `STAFF` + fn `repair_technician`）；拆单会让「迁移」与「判定入口」分两次上线，迁移一落地技师就静默失去跨网点接手（D-12 明令同批）。#3258 承接的 fn 补写与 profile 语义已明确划出。
- Confidence: high（映射/校验/谓词均为纯函数，可用 fake IAM 与表驱动断言；唯一不确定项是预生产执行与 #3240 排序，已移入 Ops Follow-up）。

*Model: deepseek-flash*

