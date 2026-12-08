## Accepted Plan (Rev 1)

Issue: #3180 — [Bug] performSiteTransfer 仍优先用 users.org_id：归属缺失账号改网点绕过 40002 守卫 → 500 + CRITICAL 回滚失败
Checks-Index: v1
Tags: bug, code:go
[Core Update Required]

> 选择器（本仓无 `scripts/select-checks.sh`，用配置仓版本）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,scope:backend" --files "backend/handlers/user_staff.go,backend/handlers/user_site_transfer_attribution_3180_test.go,scripts/verify-3180.sh,docs/evidence/3180/plan.md" --list`
> 返回 `light-heavy`、`verification-matrix`、`plan-completeness`、`frontend-diag`、`enum-validation`（被 cap 丢弃：`core-doc-check.md`、`core-update-audit.md`、`design-doc-coverage.md`、`db-migration-check.md`、`evidence-provenance.md`、`silent-error-check.md` 等 16 个模块）。
> `WARN:CHECK_UNKNOWN_TAG scope:backend`：该 tag 不是已知标签族（本仓 `scope:*` 是业务分区而非检查族），已记录在此处，不静默忽略。
> `SKIP:CHECK_NOT_SELECTED frontend-diag`：本单零前端代码改动（PC 只在 `StaffEdit.jsx` 消费既有 `message`，契约不变）。
> `SKIP:CHECK_NOT_SELECTED enum-validation`：不新增/修改枚举、常量码或命名约束（`40002` 文案沿用 #2527）。
> `core-doc-check` 被 cap 丢弃 → 内联执行：本单触碰 `docs/spec/api/api.md` 的核心契约段，按 `## Core Update` 显式登记。

## 现状核对（Analyze 只读扫描，无构建/测试）

| 能力 | 现状 | 位置 |
|---|---|---|
| `effectiveOrgID` 取组织顺序 | **先取 `users.org_id`**（非空且非 nil UUID 即原样返回），取不到才按 `site_members → sites.org_id` 派生 | `backend/handlers/user_staff.go:989`（函数）、`:993`（短路返回）、`:1002-1008`（派生回退） |
| 调动入口 | `UpdateUser` 收到非 nil `site_id` → 查目标网点 → `performSiteTransfer` | `backend/handlers/user_staff.go:1626-1634`（调用 `:1633`） |
| 归属缺失守卫 | `oldOrg == ""` 才拒绝；**归属缺失但 `users.org_id` 有值**的行永不触发 | `backend/handlers/user_staff.go:1026`（取 `oldOrg`）、`:1031-1038`（守卫） |
| 无成员行分支 | `primaryRow == nil` → 直接按 `users.role` 在目标网点插入成员行（「直属员工误设」路径，必须在修复后继续可用） | `backend/handlers/user_staff.go:1134-1146` |
| IAM 写路径 | `unbind(oldOrg)` → `bind(targetOrg)` → `SetUserCustomerPermissions` → `AssignRoleTemplateToUserWithToken`，任一失败走 `compensateSiteTransfer` | `backend/handlers/user_staff.go:1071-1120`；补偿 `:1082-1104`、`:1108-1119`；组织参数进 URL `backend/services/iam_client.go:1844`（bind）、`:2000`（role） |
| 失败语义 | 补偿失败打 `[CRITICAL] #2466 ... rollback failed` 并返回 500「切换网点失败且 IAM 回滚失败」 | `backend/handlers/user_staff.go:1088-1091`、`:1098-1101`、`:1108-1111`、`:1117-1120` |
| 空归属守卫文案 | 既有口径「账号归属缺失，请先补全成员关系」用于调动；「…后再清空归属网点」用于清空 | `backend/handlers/user_staff.go:1033`、`:1614` |
| 其他 `effectiveOrgID` 调用点 | 激活 `:748`、技师域守卫 `:1557`、清空归属网点 `:1602`、角色同步 `:1692` | `backend/handlers/user_staff.go` |
| 契约文档（漂移） | 文档明写「`users.org_id` 非空且非 nil UUID → 原样使用；否则按 membership 派生」= 正是本次要改掉的顺序 | `docs/spec/api/api.md:7566`、`:7581-7583`、`:8917-8926` |
| 既有 2466 用例 | 8 条用例的夹具同时设 `users.org_id = orgA` **且** 建 `site_members(site=A → orgA)`，membership 与缓存一致 → 改顺序后取值不变 | `backend/handlers/user_site_transfer_2466_test.go:196`（`seedSiteTransferFixture`） |
| #2849 用例 R7b | 商户级技师无成员行，期望「网点转移被技师守卫拒绝」的**专有文案** | `backend/handlers/technician_scope_2849_test.go:399-412` |
| 角色同步用例 | `user_role_assign_2375_test.go:312` 断言 `org_id = existingUser.OrgID`（该夹具**无成员行**）→ 必须保留 legacy 回退 | `backend/handlers/user_role_assign_2375_test.go:283-319` |

**结论**：`effectiveOrgID` 的「缓存优先」顺序是 #2527 R6 注释所禁止、但实现未翻过来的残留（`user_staff.go:1024-1026` 的注释已写「不能再直接消费 users.org_id」，代码却仍由 `effectiveOrgID` 先取它）。修复必须同时满足两件互相拉扯的事：① 调动以 membership 为**唯一权威**；② 激活/角色同步/技师守卫保留 `users.org_id` 的 **legacy 回退**（否则 `user_role_assign_2375` R6 与待激活邀请流会回归）。

## 变更设计（实现前锁定）

### D1 归属权威：新增 `membershipAttributionOrg`，`effectiveOrgID` 改为「membership 优先 + legacy 回退」

```go
// membershipAttributionOrg 返回归属权威组织（#2067/#2249：membership 是权威，users.org_id 只是缓存）。
// 顺序：site_members → sites.org_id；其次 merchant_members（仅直属角色）→ tenant_id（商户组织即其 tenant）。
// found=false 表示「无任何成员关系」= 归属缺失；此时调用方不得再用 users.org_id 冒充组织。
func membershipAttributionOrg(db *gorm.DB, ctx context.Context, userID string) (org string, found bool, err error)
```

- 网点段 SQL 与现 `effectiveOrgID` 完全一致（`site_members` join `sites`，`status in ('active','',NULL)`，`ORDER BY sm.created_at ASC`），保证 #2527 D3 的派生口径不变；
- 商户段：`merchant_members`，`status = 'active'`，`LOWER(role) IN services.DirectMerchantRoles()`（影子行 `member/site_member/site_admin` 不算归属，与 #2747 唯一谓词一致），`ORDER BY created_at ASC`，取 `tenant_id`（#2067/#2405：商户组织即其 tenant）；
- `effectiveOrgID` 改为：membership 派生命中 → 用派生值；否则回退 `users.org_id`（非 nil UUID）→ 否则空串。**只改顺序，不改 4 个既有调用点的容忍策略**（激活 `:748`、技师守卫 `:1557`、清空 `:1602`、角色同步 `:1692` 继续接受 legacy 回退）。

### D2 调动守卫：归属缺失（无任何成员关系）且账号有 IAM → 400 40002，先于任何 IAM 调用

- 判定条件改为 `membershipAttributionOrg` 的 `found`，**不再**依赖 `oldOrg == ""`（这正是本 bug：`users.org_id` 非空使守卫永不触发）；
- 文案沿用 #2527 R7 口径：`账号归属缺失，请先补全成员关系`；
- 有 IAM 账号（`iam_sub != ""`）时**一律拒绝**（含同 org 调动）：无成员关系的账号没有任何可核对的组织关系，任何 IAM 写都可能是错的；补全成员关系的入口是「网点成员管理 → 添加成员」，不是编辑页改网点；
- 无 IAM 账号（`iam_sub == ""`，从未激活的邀请行）→ 允许纯本地迁移（不产生 IAM 调用），保留今日 `oldOrg = tenantID` 的审计语义；
- `oldOrg` 被派生组织取代，同时记录 `WARN: attribution drift`（`users.org_id` 与派生值不一致时），使 #2527 R6 的注释与实现一致。

### D3 判定顺序（保持既有对外语义）

```
targetOrg → primarySiteMemberForUser（读主行） → 主网点未变则 0（no-op，不校验归属）
  → siteTransferRoles → #2849 技师域守卫（必须先于归属守卫：R7b 期望技师专有文案）
  → 归属守卫（D2） → orgChanged → IAM → 本地事务
```

`primarySiteMemberForUser` 的错误仍是 500；只在「主网点未变」之后才做归属拒绝，保证「保存未改网点」不会被误判为调动。

### D4 清空归属网点（同根因对称入口）：也用权威判定

`UpdateUser` 的 `*req.SiteID == uuid.Nil` 分支改用 `membershipAttributionOrg`：`found=false` 且 `iam_sub != ""` → 400 40002「账号归属缺失，请先补全成员关系后再清空归属网点」；`found=true` → 用派生组织 unbind（不再用可能漂移的 `users.org_id`）。既有实现只有 `oldOrgID == ""` 才拒绝，而 `users.org_id` 非空时该条件永不成立。

### D5 补偿路径不改（显式决策）

`compensateSiteTransfer` 的 404「user not found in organization」**保持现判定**（属补偿失败 → CRITICAL）。理由：若把「用户不在旧组织」当成功，等于把「IAM 侧无任何关系」的真实半态伪装成回滚成功，违反「静默吞错是红线」。D2 落地后，归属缺失账号在该路径不可达，Issue 建议 3 的「反复 CRITICAL」根因即被消除。

### D6 不改响应形状 / 不加迁移 / 不改前端

无 schema、无 migration、无端点新增；`PUT /api/users/:id` 的 `{code,data}` 形状不变；PC 端已按 `message` 展示错误、按 `role_errors` 提示（`frontend-pc/src/pages/StaffEdit.jsx:104-107`），零改动。

### D7 邻居检查（同一根因面）

| 位置 | 现状 | 本单处理 |
|---|---|---|
| `performSiteTransfer:1026`（IAM 迁移组织） | 缓存优先 | **改为权威判定 + 守卫**（D1/D2） |
| `UpdateUser:1602`（清空网点 unbind） | 缓存优先，守卫失效 | **改为权威判定**（D4） |
| `UpdateUser:1692`（角色同步） | 缓存优先 | 随 `effectiveOrgID` 变为 **membership 优先 + 回退**（D1），非阻断语义不变 |
| `ActivateUser:748`（创建 IAM 用户并绑组织） | 缓存优先 + nil UUID/租户兜底 | 随 D1 变为 membership 优先 + 回退，行为对无成员行不变（#2527 R10 用例保持） |
| `UpdateUser:1557`（技师域守卫目标组织） | 缓存优先 | 随 D1 变为 membership 优先 + 回退（守卫只会更贴近权威，不会放松：有成员行按成员组织判定） |
| `BatchDeleteUsers`（`:2465`） | 直接用 `users.org_id` | **不动**：删除用户先 `DeleteUser` 再 unbind，软删后组织关系已无意义（#2527 既有决策） |

## Input Truth & Tool Preflight

- **source of truth 三分**：
  - 归属关系 = 本地 `site_members`（→`sites.org_id`）与 `merchant_members`（直属角色 → `tenant_id`）；`users.org_id` / `users.tenant_id` 只是缓存（#2067/#2249）；
  - 组织身份 = IAM `user_org_relations`（本节只用 fake IAM 观测「发了哪个 org」，不证明线上 IAM 现状）；
  - 对外契约 = `docs/spec/api/api.md:7564-7573` 与 `:8917-8926`（本单使其与代码一致，见 `## Core Update`）。
- **Issue 现场事实（来自 #3180 正文，#2562 走查实测，本节点不重连预生产 DB）**：目标账号 `users.org_id` = `bfce6c6d…`（cadenza，真实 UUID）、`site_members` 0 行、`iam_sub` 存在、IAM 仅剩平台组织关系；失败响应 500 + `[CRITICAL] #2466 template rollback failed ... status 404 user not found in organization`。
- **只读复核命令（供 /work 或部署侧按需执行，不属本单 gate）**：
  - `grep -n "effectiveOrgID\|membershipAttributionOrg" backend/handlers/user_staff.go`（确认调用点集合）；
  - `grep -rn "memberAttributionOrg\|membershipAttributionOrg" backend/`（确认无历史同名实现，避免重名/重复实现）。
- **损坏输入拒绝规则**：
  - `membershipAttributionOrg` 查询失败 → 500（禁止静默按「无归属」处理，否则 DB 故障会伪装成 40002）；
  - 成员行 `sites.org_id` 为 nil UUID/空 → 跳过该行继续找下一条（与 `effectiveOrgID` 现口径一致）；
  - `userID` 为空/nil UUID → 视为无成员关系（`found=false`），不再发起查询。
- **工具与盲区**：
  - 本单无抽取器/AST 工具，静态断言用 `grep -F` 命中计数（R8），只能证明「调用形状改变」，不能证明「取值正确」——取值正确性由 R1–R6 的真实 handler 入口 + fake IAM 观测覆盖；
  - 测试库需 PostgreSQL（`testfixtures.SetupTestDB`）；不可达时必须 fail-closed（禁止 skip 冒充 PASS），runner 以 `TUNELOOP_TEST_ALLOW_SKIP=0` 运行；
  - `log` 全局输出被 R1 临时接管（`log.SetOutput` + `t.Cleanup`）以断言「无 CRITICAL」；断言窗口仅覆盖本次请求，不覆盖进程其他协程（盲区已知并接受）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 归属缺失（`users.org_id` 非空 + 无任何成员关系 + 有 `iam_sub`）改网点 → 显式 40002，IAM 0 写、本地不变、无 CRITICAL | `backend/handlers/user_staff.go`、`backend/handlers/user_site_transfer_attribution_3180_test.go` | `PUT /api/users/:id`（`site_id` = 目标网点）；命令 `bash scripts/verify-3180.sh r1` | 租户 T 的用户 `org_id=orgStale`（真实 UUID）、`iam_sub` 非空、`site_members` 0 行、`merchant_members` 0 行；目标网点属于另一 org | backend | `400` + `code=40002` + 文案含「账号归属缺失，请先补全成员关系」；IAM bind/unbind/role/permissions 写调用 0 次；`users.org_id` 与 `site_members` 均不变；日志无 `[CRITICAL]` | `bash scripts/verify-3180.sh r1` 产出 `docs/evidence/3180/R1-attribution-missing.txt` |
| R2 有成员关系且缓存漂移（`users.org_id=orgStale`，成员行指向 orgA）→ 调动成功且 IAM 组织取**派生** orgA | `backend/handlers/user_staff.go`、`backend/handlers/user_site_transfer_attribution_3180_test.go` | `PUT /api/users/:id`（`site_id` = orgB 网点）；命令 `bash scripts/verify-3180.sh r2` | 租户 T：网点 A（orgA）+ 网点 B（orgB）+ `site_members(A, active)`；`users.org_id=orgStale`（≠orgA） | backend | `200` + `code=20000`；unbind 路径含 orgA、不含 orgStale；bind 路径含 orgB；主成员行迁到 B；`users.org_id=orgB` | `bash scripts/verify-3180.sh r2` 产出 `docs/evidence/3180/R2-membership-authority.txt` |
| R3 商户直属员工（无 `site_members`、有 `merchant_members`）改网点仍成功（#2466「无行→插入」分支不被误拦截） | `backend/handlers/user_staff.go`、`backend/handlers/user_site_transfer_attribution_3180_test.go` | `PUT /api/users/:id`；命令 `bash scripts/verify-3180.sh r3` | 租户 T（=商户组织）：用户 `org_id=T`、`iam_sub` 非空、`merchant_members(role=merchant_staff, active)`、无 `site_members`；目标网点 orgB | backend | `200`；unbind 路径含 T（商户组织）；目标网点新增 `site_members` 行；`users.org_id=orgB` | `bash scripts/verify-3180.sh r3` 产出 `docs/evidence/3180/R3-merchant-direct-staff.txt` |
| R4 归属缺失但**无** `iam_sub`（从未激活）→ 纯本地完成迁移，IAM 0 调用 | `backend/handlers/user_staff.go`、`backend/handlers/user_site_transfer_attribution_3180_test.go` | `PUT /api/users/:id`；命令 `bash scripts/verify-3180.sh r4` | 租户 T：`iam_sub=""`、`org_id=orgStale`、无成员行；目标网点 orgB | backend | `200`；IAM 写调用 0 次；目标网点新增成员行；`users.org_id=orgB` | `bash scripts/verify-3180.sh r4` 产出 `docs/evidence/3180/R4-not-activated-local.txt` |
| R5 归属判定单元语义：site/merchant 命中、影子行不算、缺失可区分；`effectiveOrgID` membership 优先 + legacy 回退 | `backend/handlers/user_staff.go`、`backend/handlers/user_site_transfer_attribution_3180_test.go` | 包内直调 `membershipAttributionOrg` / `effectiveOrgID`；命令 `bash scripts/verify-3180.sh r5` | 五种夹具：① `site_members(orgA)` ② `merchant_members(merchant_staff)` ③ 仅影子行 `site_member` ④ 仅 `users.org_id` ⑤ nil UUID | backend | ① found=true 且 org=orgA；② found=true 且 org=商户 tenant；③ found=false；④ found=false 但 `effectiveOrgID`=users.org_id；⑤ `effectiveOrgID`="" | `bash scripts/verify-3180.sh r5` 产出 `docs/evidence/3180/R5-attribution-unit.txt` |
| R6 清空归属网点（同根因入口）：归属缺失 → 40002；有成员关系 → 用派生组织 unbind | `backend/handlers/user_staff.go`、`backend/handlers/user_site_transfer_attribution_3180_test.go` | `PUT /api/users/:id`（`site_id` = `00000000-0000-0000-0000-000000000000`）；命令 `bash scripts/verify-3180.sh r6` | 子例 1：归属缺失 + `iam_sub` 非空（期望拒绝）；子例 2：`site_members(orgA)` + `users.org_id=orgStale`（期望 unbind orgA） | backend | 子例 1：`400` + `40002` + IAM 写 0 次 + `users.org_id` 不变；子例 2：unbind 路径含 orgA、不含 orgStale | `bash scripts/verify-3180.sh r6` 产出 `docs/evidence/3180/R6-clear-site.txt` |
| R7 编译与编译冒烟（行级 gate，不含全量） | `backend/handlers/user_staff.go`、`backend/handlers/user_site_transfer_attribution_3180_test.go` | 命令 `bash scripts/verify-3180.sh r7`（runner 内 `cd backend && go build ./...` + `go test ./handlers -run '^$'`，经 host 锁） | 修后工作树 `backend` 模块 | backend | 两条命令退出码均为 0 | `bash scripts/verify-3180.sh r7` 产出 `docs/evidence/3180/R7-build-smoke.txt` |
| R8 静态残留：调动不再消费 `effectiveOrgID`、改用权威判定且守卫在场 | `backend/handlers/user_staff.go`、`scripts/verify-3180.sh` | 只读源码扫描；命令 `bash scripts/verify-3180.sh r8` | 修后工作树 | backend | `performSiteTransfer` 函数体内 `effectiveOrgID(` 命中 0、`membershipAttributionOrg(` 命中 1；守卫文案「请先补全成员关系」在调动函数体内命中 1 | `bash scripts/verify-3180.sh r8` 产出 `docs/evidence/3180/R8-residual-scan.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `testfixtures.SetupTestDB` + `tenants{T}` + `sites{A(orgA), B(orgB)}` + `users{TenantID=T, OrgID=orgStale, IAMSub=sub, Role=site_member, Status=active}`（无 `site_members`、无 `merchant_members`） | `UserStaffHandler.UpdateUser`（`PUT /api/users/:id`，gin 路由 + ctx tenant=T/actor=admin） | `docs/evidence/3180/R1-attribution-missing.txt` |
| R2 | 同上 + `users.OrgID=orgStale` + `site_members{T, A, role=site_member, status=active}` | 同 R1（目标 `site_id=B`） | `docs/evidence/3180/R2-membership-authority.txt` |
| R3 | 同上 + `users.OrgID=T` + `merchant_members{TenantID=T, MerchantID=m, Role=merchant_staff, Status=active}`（无 `site_members`） | 同 R1 | `docs/evidence/3180/R3-merchant-direct-staff.txt` |
| R4 | 同上 + `users.IAMSub=""`、`OrgID=orgStale`、无成员行 | 同 R1 | `docs/evidence/3180/R4-not-activated-local.txt` |
| R5 | 五个独立用户行（site 成员 / 商户直属 / 影子行 / 仅 `users.org_id` / nil UUID） | 包内直调 `membershipAttributionOrg`（唯一判定）与 `effectiveOrgID` | `docs/evidence/3180/R5-attribution-unit.txt` |
| R6 | 子例 1 = R1 形态；子例 2 = R2 形态但请求体为 nil UUID | 同 R1（`site_id` = nil UUID 串） | `docs/evidence/3180/R6-clear-site.txt` |
| R7 | 修后工作树 `backend` 模块 | `go build ./...` + `go test ./handlers -run '^$'`（runner 内，host 锁） | `docs/evidence/3180/R7-build-smoke.txt` |
| R8 | 修后工作树的 `backend/handlers/user_staff.go` | 源码扫描（`awk` 提取 `performSiteTransfer` 函数体 + `grep -Fc` 计数） | `docs/evidence/3180/R8-residual-scan.txt` |

### Assertions

- R1：`R1_HTTP=400`、`R1_CODE=40002`、`R1_MSG=1`、`R1_IAM_WRITES=0`、`R1_LOCAL_UNCHANGED=1`、`R1_CRITICAL=0`、`R1_OK=1`。
  负例：仍返回 500 / `code=50000`，或 IAM 写调用 ≥1，或 `users.org_id` 被改写，或日志出现 `[CRITICAL]` → 本行判红。
- R2：`R2_HTTP=200`、`R2_SITE_MOVED=1`、`R2_UNBIND_ORG_MATCH=1`、`R2_UNBIND_STALE_ORG=0`、`R2_USERS_ORG=1`、`R2_OK=1`。
  负例：unbind 发往 `orgStale`（缓存优先回归），或本地未迁移，或 `users.org_id` 未更新 → 判红。
- R3：`R3_HTTP=200`、`R3_UNBIND_ORG_MERCHANT=1`、`R3_SITE_ROW=1`、`R3_OK=1`。
  负例：被误判为 40002（拦截了合法「直属员工设网点」），或未创建目标网点成员行 → 判红。
- R4：`R4_HTTP=200`、`R4_IAM_WRITES=0`、`R4_SITE_ROW=1`、`R4_USERS_ORG=1`、`R4_OK=1`。
  负例：对无 IAM 账号返回 40002（阻断首次成员行创建），或发起 IAM 调用 → 判红。
- R5：`R5_SITE_ORG=1`、`R5_MERCHANT_ORG=1`、`R5_SHADOW_IGNORED=1`、`R5_MISSING=1`、`R5_EFFECTIVE_MEMBERSHIP_FIRST=1`、`R5_EFFECTIVE_FALLBACK=1`、`R5_OK=1`。
  负例：影子行被判为归属、或 `effectiveOrgID` 仍返回 `users.org_id`（缓存优先回归）、或缺失被判成有归属 → 判红。
- R6：`R6_HTTP=400`、`R6_CODE=40002`、`R6_IAM_WRITES=0`、`R6_DERIVED_UNBIND=1`、`R6_OK=1`。
  负例：归属缺失仍去 unbind 缓存组织，或清理路径改用漂移缓存组织 → 判红。
- R7：`R7_BUILD_EXIT=0`、`R7_SMOKE_EXIT=0`、`R7_OK=1`。
  负例：任一命令非 0 → 判红。
- R8：`R8_TRANSFER_LEGACY_CALLS=0`、`R8_TRANSFER_MEMBERSHIP_CALLS=1`、`R8_GUARD_TOKEN=1`、`R8_OK=1`。
  负例：调动函数体内仍调用 `effectiveOrgID(`、或守卫文案缺失 → 判红。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS|FAIL`（`verify_lib_finish` 对账）；证据必须在 fix commit 之后生成。
- negative：artifact 内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=` / `FULL_GATE_NEW_FAILURES=` / `PANIC_COUNT=`（P20 反向校验）；不得出现无 `-run` 的 `go test` 行。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3180/R1-attribution-missing.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3180/R2-membership-authority.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3180/R3-merchant-direct-staff.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3180/R4-not-activated-local.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3180/R5-attribution-unit.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3180/R6-clear-site.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3180/R7-build-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3180/R8-residual-scan.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 改网点返回 500「切换网点失败且 IAM 回滚失败」 | 账号 `users.org_id` 为真实 UUID 但无任何成员关系 | `effectiveOrgID` 缓存优先 → `oldOrg != ""` → 40002 守卫不触发 → 对无关系组织做 IAM 迁移 | 2466 用例夹具全部同时有 `users.org_id` 与成员行，无「有缓存、无成员」形态 | `performSiteTransfer:1026`、`UpdateUser:1602`、`UpdateUser:1692`、`ActivateUser:748` | 归属判定（新 `membershipAttributionOrg`）+ 调动前置守卫 | R1 修前红（500/`code=50000`+CRITICAL）→ 修后绿（400/40002） | R1 固化「org_id 非空 + 无成员关系」形态；R8 断言调动函数体不再调用 `effectiveOrgID` |
| `[CRITICAL] #2466 template rollback failed ... 404 user not found in organization` | 迁移后模板分配失败，补偿时旧组织本就没有该用户 | IAM org 参数来自缓存而非权威 | 无「IAM 404 → 补偿」观测用例 | `compensateSiteTransfer:1082-1104` 的调用点 | 守卫前置（D2），补偿语义**不改**（D5） | R1 断言 `R1_CRITICAL=0`，修前因进入 IAM 路径必然打 CRITICAL | 决策 D5 明确「不得把 404 当成功」，避免把半态伪装成回滚成功 |
| 合法「商户直属员工设网点」被误拦截 | 无 `site_members`（只有 `merchant_members`） | 若把「无 site 成员行」直接等同「归属缺失」 | `primaryRow == nil` 分支无用例 | `user_staff.go:1134-1146` | 归属判定纳入商户直属成员（D1） | R3 修前若只认 site 成员 → 40002（红）→ 修后 200 | R3 锁住「直属员工→网点」既有语义 |
| 未激活邀请行（`iam_sub` 空）无法首次落到网点 | 归属缺失 + 无 IAM 账号 | 若守卫不区分有无 IAM | 无该形态用例 | `performSiteTransfer` | 守卫仅对 `iam_sub != ""` 生效（D2） | R4 修前若一刀切 40002 → 红 | R4 锁住「无 IAM 账号纯本地迁移」 |
| 清空归属网点仍可能 unbind 错误组织 | 同一「缓存优先」根因 | `UpdateUser:1602` 守卫只在派生为空时生效 | `TestUpdateUser_SiteIDClear` 长期 `t.Skip` | `UpdateUser:1599-1616` | 与 D1 同源判定（D4） | R6 子例 1/2 修前红 → 修后绿 | R6 同时断言「拒绝」与「派生组织 unbind」 |
| 角色同步 / 激活回归（把缓存一刀切掉） | 无成员行的存量账号 | 若把 `effectiveOrgID` 改成纯 membership | `user_role_assign_2375` R6 断言 `org_id=existingUser.OrgID` | `:748`、`:1557`、`:1692` | legacy 回退保留（D1） | R5 断言 `R5_EFFECTIVE_FALLBACK=1`；既有用例保持绿 | R5 + `既有断言翻转清单` 显式声明 0 处翻转 |
| 角色变更时把 IAM 角色写到漂移组织（幂等错位） | 有成员行但 `users.org_id` 指向旧组织 | `effectiveOrgID` 缓存优先 | 无「成员组织 ≠ 缓存组织」的角色同步用例 | `UpdateUser:1692` | 归属判定顺序（D1） | R5 断言 `R5_EFFECTIVE_MEMBERSHIP_FIRST=1`（修前红：返回缓存值） | 单一判定函数 + R8 结构扫描 |
| 同一「归属缺失」语义在多个入口各写一套 SQL/判断，修一处漏一处 | 新增入口或复制判定的开发者 | 缺单一判定出口（`effectiveOrgID` 兼作「权威」与「回退」两种语义） | 无跨入口一致性断言 | `:748`、`:1026`、`:1602`、`:1692` | 抽出 `membershipAttributionOrg` 作为唯一权威判定（D1） | R5 直测该函数三形态；R8 断言调动只调用它 | R8 断言 `R8_TRANSFER_MEMBERSHIP_CALLS=1` + `R8_TRANSFER_LEGACY_CALLS=0` |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3180.sh r1` | `docs/evidence/3180/R1-attribution-missing.txt` | 退出码 0 + `verify_lib_finish` 对账 + 定向用例 PASS；产物含 `R1_HTTP=400`、`R1_CODE=40002`、`R1_MSG=1`、`R1_IAM_WRITES=0`、`R1_LOCAL_UNCHANGED=1`、`R1_CRITICAL=0`、`R1_OK=1` | `R1_HTTP=400`、`R1_CODE=40002`、`R1_MSG=1`、`R1_IAM_WRITES=0`、`R1_LOCAL_UNCHANGED=1`、`R1_CRITICAL=0`、`R1_OK=1` | 仍 500/`code=50000`，或 IAM 写调用 ≥1，或本地被改写，或出现 `[CRITICAL]` → FAIL | dev |
| R2 | `bash scripts/verify-3180.sh r2` | `docs/evidence/3180/R2-membership-authority.txt` | 退出码 0 + token 对账 + 定向用例 PASS；产物含 `R2_HTTP=200`、`R2_SITE_MOVED=1`、`R2_UNBIND_ORG_MATCH=1`、`R2_UNBIND_STALE_ORG=0`、`R2_USERS_ORG=1`、`R2_OK=1` | `R2_HTTP=200`、`R2_SITE_MOVED=1`、`R2_UNBIND_ORG_MATCH=1`、`R2_UNBIND_STALE_ORG=0`、`R2_USERS_ORG=1`、`R2_OK=1` | unbind 发往漂移缓存组织、或本地未迁移 → FAIL | dev |
| R3 | `bash scripts/verify-3180.sh r3` | `docs/evidence/3180/R3-merchant-direct-staff.txt` | 退出码 0 + token 对账 + 定向用例 PASS；产物含 `R3_HTTP=200`、`R3_UNBIND_ORG_MERCHANT=1`、`R3_SITE_ROW=1`、`R3_OK=1` | `R3_HTTP=200`、`R3_UNBIND_ORG_MERCHANT=1`、`R3_SITE_ROW=1`、`R3_OK=1` | 合法直属员工设网点被 40002 拦截、或未建成员行 → FAIL | dev |
| R4 | `bash scripts/verify-3180.sh r4` | `docs/evidence/3180/R4-not-activated-local.txt` | 退出码 0 + token 对账 + 定向用例 PASS；产物含 `R4_HTTP=200`、`R4_IAM_WRITES=0`、`R4_SITE_ROW=1`、`R4_USERS_ORG=1`、`R4_OK=1` | `R4_HTTP=200`、`R4_IAM_WRITES=0`、`R4_SITE_ROW=1`、`R4_USERS_ORG=1`、`R4_OK=1` | 无 IAM 账号被 40002 阻断、或发起 IAM 调用 → FAIL | dev |
| R5 | `bash scripts/verify-3180.sh r5` | `docs/evidence/3180/R5-attribution-unit.txt` | 退出码 0 + token 对账 + 定向用例 PASS；产物含 `R5_SITE_ORG=1`、`R5_MERCHANT_ORG=1`、`R5_SHADOW_IGNORED=1`、`R5_MISSING=1`、`R5_EFFECTIVE_MEMBERSHIP_FIRST=1`、`R5_EFFECTIVE_FALLBACK=1`、`R5_OK=1` | `R5_SITE_ORG=1`、`R5_MERCHANT_ORG=1`、`R5_SHADOW_IGNORED=1`、`R5_MISSING=1`、`R5_EFFECTIVE_MEMBERSHIP_FIRST=1`、`R5_EFFECTIVE_FALLBACK=1`、`R5_OK=1` | 影子行被判归属、`effectiveOrgID` 仍缓存优先、缺失被判成有归属 → FAIL | dev |
| R6 | `bash scripts/verify-3180.sh r6` | `docs/evidence/3180/R6-clear-site.txt` | 退出码 0 + token 对账 + 定向用例 PASS；产物含 `R6_HTTP=400`、`R6_CODE=40002`、`R6_IAM_WRITES=0`、`R6_DERIVED_UNBIND=1`、`R6_OK=1` | `R6_HTTP=400`、`R6_CODE=40002`、`R6_IAM_WRITES=0`、`R6_DERIVED_UNBIND=1`、`R6_OK=1` | 归属缺失仍 unbind 缓存组织、或清空用漂移组织 → FAIL | dev |
| R7 | `bash scripts/verify-3180.sh r7` | `docs/evidence/3180/R7-build-smoke.txt` | 退出码 0 + 两条命令退出码相等；产物含 `R7_BUILD_EXIT=0`、`R7_SMOKE_EXIT=0`、`R7_OK=1` | `R7_BUILD_EXIT=0`、`R7_SMOKE_EXIT=0`、`R7_OK=1` | 编译或编译冒烟非 0 → FAIL | dev |
| R8 | `bash scripts/verify-3180.sh r8` | `docs/evidence/3180/R8-residual-scan.txt` | 退出码 0 + 三组命中计数相等；产物含 `R8_TRANSFER_LEGACY_CALLS=0`、`R8_TRANSFER_MEMBERSHIP_CALLS=1`、`R8_GUARD_TOKEN=1`、`R8_OK=1` | `R8_TRANSFER_LEGACY_CALLS=0`、`R8_TRANSFER_MEMBERSHIP_CALLS=1`、`R8_GUARD_TOKEN=1`、`R8_OK=1` | 调动仍调用 `effectiveOrgID(`、或守卫文案缺失 → FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | 定向 Go 用例（真实测试库 + gin 路由 + 生产 handler `UpdateUser` → `performSiteTransfer`） |
| R2 | backend | 同 R1（membership 权威 + 缓存漂移形态） |
| R3 | backend | 同 R1（`primaryRow == nil` + 商户直属成员形态） |
| R4 | backend | 同 R1（未激活账号纯本地迁移） |
| R5 | backend | 包内单元用例（唯一判定函数 + `effectiveOrgID` 顺序） |
| R6 | backend | 同 R1（`site_id` = nil UUID 的清空入口） |
| R7 | backend | 全包构建 + 包级编译冒烟（`-run '^$'`） |
| R8 | static | 源码只读扫描（`awk` 提取函数体 + `grep -Fc` 计数）；非用户面行，不涉及 `E_UI_EVIDENCE` |

### 实现要点（供 /work 直接执行）

1. `backend/handlers/user_staff.go`
   - 新增 `membershipAttributionOrg(db *gorm.DB, ctx context.Context, userID string) (string, bool, error)`：`userID` 空/nil UUID → `("", false, nil)`；网点段沿用现 `effectiveOrgID` 的 SQL（`ORDER BY sm.created_at ASC`）；商户段 `merchant_members`（`status='active'`、`LOWER(role) IN services.DirectMerchantRoles()`、`ORDER BY created_at ASC`，取 `tenant_id`）；查询错误必须上抛。
   - `effectiveOrgID` 改为「先 `membershipAttributionOrg`，未命中再回退 `users.org_id`（非 nil UUID），否则空串」；保留函数注释里的 #2527 D3 出处并补 #3180。
   - `performSiteTransfer`：把 `primarySiteMemberForUser` + no-op 判定提到归属判定之前；`#2849` 技师守卫保持在其后（守卫文案不变）；随后 `membershipAttributionOrg`：`found=false` 且 `user.IAMSub != ""` → `return http.StatusBadRequest, gin.H{"code": 40002, "message": "账号归属缺失，请先补全成员关系"}`（**在任何 IAM 调用/本地写入之前**）；`found=false` 且 `IAMSub==""` → `oldOrg = tenantID`（保持今日审计语义）；`found=true` → `oldOrg = 派生值`，若 `users.org_id` 非 nil 且与派生值不同则 `log.Printf("[UserStaff] WARN: attribution drift user=%s users_org=%s membership_org=%s (membership wins)")`。
   - 清空分支（`*req.SiteID == uuid.Nil`）：改用 `membershipAttributionOrg`；`found=false` 且 `iam_sub != ""` → 400 40002 既有文案「账号归属缺失，请先补全成员关系后再清空归属网点」；`found=true` → 用派生组织 unbind。
2. `backend/handlers/user_site_transfer_attribution_3180_test.go`（新文件，package `handlers`）
   - 复用 `setupUserStaffTest` / `testfixtures.SeedTenantFK` / `installFakeIAM2466`（同包既有 helper）与 `putSiteTransfer` 风格的自建 router（ctx 注入 `ContextKeyTenantID`/`ContextKeyUserID`）；
   - 每个用例用 `fmt.Printf("#3180 R<n>_TOKEN=%d\n", ...)` 输出契约 token（runner 采集并去掉 `#3180 ` 前缀）；R1 用 `log.SetOutput` 捕获 `[CRITICAL]`；
   - R5 直调 `membershipAttributionOrg` / `effectiveOrgID`，覆盖五形态。
3. `scripts/verify-3180.sh`（新文件）：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3180`、末行 `verify_lib_finish 3180`；模式 `r1`–`r8`；定向 `go test ./handlers -run 'TestSiteTransferAttribution3180' -count=1`（`-run` 必须在命令行，禁全量）；重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`；测试库不可达必须非 0（`TUNELOOP_TEST_ALLOW_SKIP=0`）；R8 用 `awk` 提取 `performSiteTransfer` 函数体后 `grep -Fc`。

## Decision Lock

| ID | 决策 | 决策者 | 理由 | 状态 |
|---|---|---|---|---|
| **D1** 新增 `membershipAttributionOrg`（site → merchant 直属）；`effectiveOrgID` 改为 membership 优先 + legacy 回退 | Architect | #2067/#2249 与 #2527 R6 注释已确定 membership 是权威；但 `user_role_assign_2375` R6、激活邀请流依赖 `users.org_id` 回退，一刀切会回归 | 已锁定：R2/R5 |
| **D2** 调动守卫以 `found=false` 判定，`iam_sub != ""` 一律 40002（含同 org） | Architect | Issue 验收第 1 条 + 「无成员关系时调动应显式拒绝」；补全成员关系的正确入口是网点成员管理，不是编辑页改网点 | 已锁定：R1/R4 |
| **D3** 判定顺序：no-op → 技师守卫 → 归属守卫 | Architect | `technician_scope_2849` R7b 依赖技师专有文案；no-op 不应因归属问题失败 | 已锁定：R2/R3（既有 2466/2849 用例保持绿） |
| **D4** 清空归属网点同为权威判定 | Architect | 同一「缓存优先」根因的第二处 IAM 写入口（邻居检查），成本 1 个用例 | 已锁定：R6 |
| **D5** 补偿路径 404 语义不改 | Architect | 把「用户不在旧组织」当成功会把真实半态伪装成回滚成功（红线：静默吞错）；守卫前置已消除该路径 | 已锁定：R1（`R1_CRITICAL=0`） |
| **D6** 无 schema/迁移/端点/前端改动 | Architect | 缺陷在组织参数取值与守卫判定，不动数据模型与契约形状 | 已锁定：Files |
| **D7** 商户归属只认直属角色（`services.DirectMerchantRoles`） | Architect | #2747 的影子行（`member/site_member/site_admin`）不代表归属，纳入会让「仅影子行」账号绕过守卫 | 已锁定：R5（`R5_SHADOW_IGNORED=1`） |
| **D8** 未激活账号（`iam_sub=""`）允许纯本地迁移 | Architect | 无 IAM 账号时不存在组织迁移风险；拒绝会阻断首次成员行创建 | 已锁定：R4 |
| **D9** `docs/spec/api/api.md` 同步（`[Core Update Required]`） | Architect | 文档 `:7566` 明写「`users.org_id` 非空 → 原样使用」，与本单行为相反，必须同步，否则下一个调用点照文档复用 bug | 已锁定：`## Core Update` |
| **D10** R8 为 `static` 源码扫描（非用户面行） | Architect | 扫描对象是 Go 调用式与文案常量，不涉及界面控件 | 已锁定：Evidence Types |
| **D11** 合并顺序：无前置 | Architect | 改动集中在 `user_staff.go` 与新增测试/runner；与 #2527/#2466/#2849 为向后兼容关系（不翻转断言） | 已锁定：`## Dependencies` |
| **D12** `WARN:CHECK_UNKNOWN_TAG scope:backend` 记录 | Architect | 该 tag 非已知检查族；仅用于分区描述，不影响选择结果 | 已锁定：本行 |

## Out of Scope

- **补偿失败改为可重试状态机**（Issue 建议 3 的后半段）：D5 已说明不改 404 语义；「重试队列」属新机制，另立 Issue。
- **`BatchDeleteUsers` 的组织 unbind**：删除先 `DeleteUser`，随后 unbind 无意义（#2527 既有决策），不动。
- **PC 端「无 site_id 时无法选择网点」**（`frontend-pc/src/pages/StaffEdit.jsx:87-89` 在 `editingUser.site_id` 为空时一律删除 `site_id`，导致归缺失账号无法从编辑页补网点）：属前端交互缺陷，且本单守卫要求改走「网点成员管理」，另立 Issue。
- **IAM 侧关系丢失（本地有成员行但 IAM 无 relation）**：本单只保证「无成员行即拒绝」；有成员行但 IAM 漂移仍按既有 502/500 处理，另立 Issue。
- **既有 IAM 半态清理/回填**（现场用户的 `users.org_id` 与 IAM 平台组织关系）：需 Owner 授权的数据修复，本单只改代码路径。
- **数据回填**（把 `users.org_id` 与 membership 对齐）：`#2527 D4` 明确不回写，仍需 Owner 授权。
- **预生产真机/浏览器验证**：需真实商户管理员 + 归属缺失账号，属部署侧；`/review` 通过后按需另立 `waitForConfirm` 跟踪单，不写入本单矩阵。
- **`merchant_members` 与非直属影子行的历史数据清洗**：本单按唯一谓词 fail-closed 判定，不清洗数据。
- **规格/产品口径变更**：本单不引入新的状态机或产品规则（沿用 #2527 R7 文案）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §「IAM 归属推导（`PUT /api/users/:id`）」（`:7564-7573`） | 明写「`users.org_id` 非空且非 nil UUID → 原样使用；否则按 membership 派生」，与本单实现相反 | 改为：**membership 权威优先**（`site_members → sites.org_id`，其次 `merchant_members` 直属角色 → `tenant_id`）；`users.org_id` 仅作为**非权威回退**（激活 / 角色同步 / 技师域守卫），且记录 drift WARN；调动与清空归属网点在归属缺失（无任何成员关系）且 `iam_sub` 非空时一律 `400 40002`「账号归属缺失，请先补全成员关系」/「…后再清空归属网点」 | 文档口径是前后端与后续调用点的唯一真值；保留旧文字会让下一个调用点照抄「缓存优先」，重演 #3180 |
| `docs/spec/api/api.md` §「`PUT /api/users/:id` 的 `site_id` 语义（#2466）」（`:8917-8926`） | 只描述「按 `site_members` 主行迁移」与 40001/50200/50000 错误码，未写归属缺失前置拒绝 | 追加一条错误码：`40002`（HTTP 400）「账号归属缺失，请先补全成员关系」——无任何成员关系（`site_members` 与 `merchant_members` 直属行皆无）且账号已激活（`iam_sub` 非空）时，迁移在**任何 IAM 调用之前**中止；无 `iam_sub` 的未激活行仍允许纯本地迁移 | 该前置条件是对外可观察行为（PC 直接展示 `message`），必须进契约 |

## Files（变更文件清单）

- `backend/handlers/user_staff.go`
- `backend/handlers/user_site_transfer_attribution_3180_test.go`
- `scripts/verify-3180.sh`
- `docs/spec/api/api.md`
- `docs/evidence/3180/plan.md`
- `docs/evidence/3180/evidence.json`
- `docs/evidence/3180/pre-ready-3180.json`
- `docs/evidence/3180/R1-attribution-missing.txt`
- `docs/evidence/3180/R2-membership-authority.txt`
- `docs/evidence/3180/R3-merchant-direct-staff.txt`
- `docs/evidence/3180/R4-not-activated-local.txt`
- `docs/evidence/3180/R5-attribution-unit.txt`
- `docs/evidence/3180/R6-clear-site.txt`
- `docs/evidence/3180/R7-build-smoke.txt`
- `docs/evidence/3180/R8-residual-scan.txt`

## 既有断言翻转清单（语义变更强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| —（无） | — | — | 本单**不翻转**任何既有断言。逐条核对：① `user_site_transfer_2466_test.go:196` 夹具同时设 `users.org_id=orgA` 与 `site_members(A→orgA)`，派生值与缓存一致 → 8 条用例取值不变；② `technician_scope_2849_test.go:399-412` 期望技师专有文案，判定顺序保持技师守卫优先 → 不变；③ `user_role_assign_2375_test.go:312` 期望 `org_id=existingUser.OrgID`，该夹具无成员行 → legacy 回退保留 → 不变；④ `pending_role_change_2816_test.go:166-170`、`user_role_domain_2462_test.go:195-205` 成员组织 == `users.org_id` → 不变；⑤ `user_roles_mirror_2647_test.go:32-45`、`user_staff_rollback_2309_test.go:292-299`（激活）无成员行 → 回退 → 不变。若 `/work` 发现隐藏断言依赖「缓存优先」，必须在 Work Summary 逐条列出并给出新期望（禁止放松为不校验）。 |

### Workload

- Size: M
- Basis: 2 个实现/测试文件（1 处 handler 改动 + 1 个新测试文件）+ 1 个证据 runner + 1 份接口文档两段 + 8 条证据行；无 migration/schema/端点变更；既有断言翻转 0 处；无外部依赖
- Confidence: high

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1017*

