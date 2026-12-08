## Accepted Plan (Rev 1)

Issue: #3207 — [Follow-up] `membershipAttributionOrg` 在多成员关系/跨租户场景下的组织取值未经验证
Checks-Index: v1
Tags: code:go, api-contract, doc
[Core Update Required]

> **Analyze 上下文（本轮 selector 输出）**：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,scope:backend" --files "backend/handlers/user_staff.go backend/handlers/user_site_transfer_attribution_3207_test.go backend/handlers/user_site_transfer_attribution_3180_test.go scripts/verify-3207.sh docs/spec/api/api.md docs/evidence/3207/plan.md" --list`
> → `light-heavy`、`verification-matrix`、`plan-completeness`、`enum-validation`、`import-removal`（5 个，含 3 个 baseline）。
> `WARN:CHECK_CAP dropped=reachability.md,silent-error-check.md,test-and-audit-card.md,contract-check.md,external-api-check.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`。
> `WARN:CHECK_UNKNOWN_TAG scope:backend`：该 tag 不是已知标签族（本仓 `scope:*` 是业务分区而非检查族），记录在此，不静默忽略。
> 未选中的模块按「内联最小步骤」执行并显式记录：
> `SKIP:CHECK_NOT_SELECTED reachability`（内联：`membershipAttributionOrg` 的 4 个调用点全部由 R9/R10/R11/R13 覆盖，无新增入口）；
> `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：两段 SQL 的查询错误继续 `fmt.Errorf` 上抛 → 调用方 500，禁止把 DB 故障伪装成「归属缺失」）；
> `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`docs/spec/api/api.md` §10.18.8 的核心契约段按 `## Core Update` 显式登记，见该节）。
> 本单在 light 节点只做只读核对，未执行 `go build/test`、`npm build/test`、全量 pre-ready。

## 现状核对（只读扫描 origin/develop，无构建/测试）

| 能力 | 现状 | 位置 |
|---|---|---|
| 归属判定的站点段 | `ORDER BY sm.created_at ASC`（只按成员行创建时间），且 **无租户过滤**（`ExplicitTenantScopeOnly` 只关闭自动作用域、不追加条件） | `backend/handlers/user_staff.go:1004-1011`（`ORDER BY` 在 `:1010`） |
| 归属判定的商户段 | `merchant_members` 只按 `user_id` 过滤，**无 `tenant_id` 过滤**；`status='active'` + 直属角色谓词已在位 | `backend/handlers/user_staff.go:1024-1031`（`ORDER BY` 在 `:1030`） |
| 主行判定（调动迁移的那一行） | `WHERE site_members.user_id=? AND site_members.tenant_id=?` + `ORDER BY sites.created_at ASC, site_members.created_at ASC` | `backend/handlers/user_staff.go:897-927`（`ORDER BY` 在 `:906`） |
| 调动 IAM 组织来源 | `membershipAttributionOrg` 的派生值 → `iam.UnbindUserFromOrganization(sub, oldOrg, "")` | `backend/handlers/user_staff.go:1107`、`:1134` |
| 本地迁移对象 | 被迁移的是**主行**（`primaryRow`），跨组织时才做 IAM unbind/bind | `backend/handlers/user_staff.go:1074`、`:1214-1240` |
| 清空归属网点（同根因第二入口） | 也用 `membershipAttributionOrg` 的派生组织 unbind | `backend/handlers/user_staff.go:1663-1682` |
| `effectiveOrgID` 调用点 | 激活 `:748`、技师域守卫 `:1617`、角色同步 `:1756`、权限写入 `permission_manage.go:163/171` | `backend/handlers/user_staff.go`、`backend/handlers/permission_manage.go` |
| IAM 侧关系模型 | `user_org_relations` 是 **N:N**（同一用户可同时是多组织成员），`unbind` 只解绑一个组织 | `~/beaconiam/internal/models/user_org_relation.go:11-21`、`backend/services/iam_client.go:1962-1988` |
| 组织锚语义 | `sites.tenant_id` = 商户 org（`sites.org_id` = 网点 org，`sites.id ≠ sites.org_id`）；`merchant_members.tenant_id` 已由迁移归一化为 `merchants.org_id` | `backend/handlers/site.go:310-315`、`:375`、`:570`；`backend/database/migrations/20261020002_merchant_members_anchor_org_2250.up.sql`；`docs/spec/api/api.md:737` |
| 请求租户口径 | `middleware.GetTenantID(ctx)` 把 JWT `tid` 沿组织父链上溯到**根组织**后写入 ctx；商户 org 即根（站点 org 的 parent = 商户 org） | `backend/middleware/iam.go:256-273`、`backend/handlers/site.go:375` |
| 站点成员状态 | 代码中没有任何写入非 `active` 的路径（移除 = 删除行） | `grep -rn 'models.SiteMember{}' backend/handlers/*.go`（`site_member.go:381`、`user_staff.go:1218` 等均为 `Delete`） |
| 既有用例形态 | #3180 的 R1–R6 夹具全部是**单成员行**；#2466/#2527 夹具成员行的 `tenant_id` 与请求租户一致 | `backend/handlers/user_site_transfer_attribution_3180_test.go`、`backend/handlers/user_site_transfer_2466_test.go:130-176`、`backend/handlers/reset_password_scope_2527_test.go:200-215` |
| 契约文档（本次需同步） | 明写「按 `created_at` 取最早一条有 org 的行」，未写排序与作用域口径 | `docs/spec/api/api.md:7682`（§10.18.8「IAM 归属推导」） |

**结论**：#3207 正文的两条缺口在当前代码上**都成立**。

1. **排序口径分叉**：`primarySiteMemberForUser` 按 `sites.created_at ASC, site_members.created_at ASC` 选主行并迁移它；`membershipAttributionOrg` 按 `sm.created_at ASC` 选组织。同一用户在两个网点（各自独立 IAM org）都有 active 成员、且「网点更早」与「成员行更早」指向不同网点时，**被迁移的行与 unbind 的组织不是同一个网点** → IAM 解绑了仍应保留的组织、却把已迁走的组织关系留在 IAM（`user_org_relations` 是 N:N，不会被自动清理）。
2. **商户段无租户过滤**：跨商户成员（#2405 F1 明确允许同一 user 多商户，`merchant_members` 的 `idx_mm_unique` 只是普通索引）会把**他商户 org** 派生为归属；该值被用于 `unbind` → 用户在他商户的权限关系被摘除，或 IAM 返回 404 → 502「切换网点失败」。

## 变更设计（实现前锁定）

### D1 归属判定加**显式作用域**并统一排序（唯一判定）

```go
// membershipAttributionOrg 返回归属权威组织（#2067/#2249/#3180），作用域 = 商户 org（#3207）。
// tenantID 为空/nil UUID → 直接 ("", false, nil)：没有作用域就不猜（fail-closed，
// 禁止跨租户派生出他商户组织）。
func membershipAttributionOrg(db *gorm.DB, ctx context.Context, userID, tenantID string) (string, bool, error)
```

- 站点段：

```sql
SELECT s.org_id AS org_id
FROM site_members sm
JOIN sites s ON s.id = sm.site_id
WHERE sm.user_id = ?
  AND sm.tenant_id = ?                                  -- D1 作用域（R10）
  AND (sm.status = 'active' OR sm.status = '' OR sm.status IS NULL)
ORDER BY s.created_at ASC, sm.created_at ASC             -- D2 与主行口径逐字一致
```

- 商户段：`WHERE mm.user_id = ? AND mm.tenant_id = ? AND mm.status = 'active' AND LOWER(mm.role) IN ?`（保留 `status='active'` 与 `DirectMerchantRoles()` 谓词，影子行 `member`/`site_member`/`site_admin` 仍不算归属，#2747），`ORDER BY mm.created_at ASC`。
- 查询错误照旧 `fmt.Errorf` 上抛（调用方 500），禁止把 DB 故障伪装成 `found=false`。

### D2 排序唯一来源：主行口径 = `sites.created_at ASC, site_members.created_at ASC`

调动迁移的是**主行**（`primarySiteMemberForUser` 的排序），因此 IAM 解绑必须打到同一网点的 org。两段 SQL 必须与主行判定**逐字同序**，并由 R12 结构断言把「两处字符串一致」钉死，避免下一次漂移。

### D3 作用域解析（`effectiveOrgID` 与 handler 入口同源）

- 调动（`performSiteTransfer`）与清空归属网点分支：直接用 handler 的 `tenantID`（= `middleware.GetTenantID(ctx)`）作为作用域；
- `effectiveOrgID(db, ctx, user)`：作用域 = `middleware.GetTenantID(ctx)` → 非 nil UUID 的 `user.TenantID` → 空串（空串由 D1 变成 `found=false`，随后走既有 legacy 回退 `users.org_id`）。
  - 这样 `permission_manage.go:163/171`（#3178）、激活 `:748`、技师守卫 `:1617`、角色同步 `:1756` 的签名与语义都不变，只把派生收窄到当前商户。

### D4 status 过滤差异保留（显式决策）

归属只认 active/空/NULL 成员；`primarySiteMemberForUser` 不过滤 status（#2466 现状）。代码中**不存在**写入非 `active` 站点成员的路径（移除即删行，见现状核对），因此真实数据上两者等价；若未来引入 disabled 成员行导致「主行 ≠ 归属」，另立 Issue（见 Out of Scope），本单不扩大范围。

### D5 不改补偿语义 / 不改响应形状 / 不加迁移

`compensateSiteTransfer` 的 404 判定（#3180 D5）保持；`PUT /api/users/:id` 的 `{code,message,data}` 形状不变；无 schema、无 migration、无端点、无前端改动。

### D6 邻居检查（同一根因面）

| 位置 | 现状 | 本单处理 |
|---|---|---|
| `membershipAttributionOrg` 站点段 | 无作用域 + 只按成员行时间排序 | **改为作用域 + 主行同序**（D1/D2）→ R9/R11 |
| `membershipAttributionOrg` 商户段 | 无作用域 | **加 `mm.tenant_id` 过滤**（D1）→ R10/R11 |
| `performSiteTransfer:1107` | 用派生组织 unbind | 传 handler `tenantID`（D3）→ R9/R10 |
| 清空归属网点 `:1663` | 同上 | 传 handler `tenantID`（D3）→ R11/R13 |
| `effectiveOrgID:1051` | 直接调无作用域判定 | 解析作用域后调用（D3）→ R11 |
| `loadStaffMerchantMembership`（读侧展示 #2904） | 只按 `user_id` 读 `merchant_members`（不写 IAM） | **不动**（Out of Scope，另立 Issue） |
| `BatchDeleteUsers` | 用 `users.org_id`（#2527 既有决策） | **不动** |

## Input Truth & Tool Preflight

- **source of truth 三分**：
  - 归属关系 = 本地 `site_members`（→ `sites.org_id`）与 `merchant_members`（直属角色 → `tenant_id`）；`users.org_id` 只是缓存（#2067/#2249）；
  - 作用域 = 商户 org（`sites.tenant_id` / `merchant_members.tenant_id` / `middleware.GetTenantID(ctx)` 三处同锚，#2250/#2734）；
  - 组织身份 = IAM `user_org_relations`（N:N）；本单只用 fake IAM 观测「发了哪个 org」，不证明线上 IAM 现状。
- **Issue 现场事实**：本单由 #3180 的 `followup:acceptance` 拆出，#3180 已合入（`b4ff4143f`）；正文给出的两段 SQL 行号与排序在 `origin/develop` 上复核一致（见现状核对表）。
- **只读复核命令（供 /work 按需执行，不属本单 gate）**：
  - `grep -n "membershipAttributionOrg\|effectiveOrgID" backend/handlers/user_staff.go backend/handlers/permission_manage.go`（确认调用点集合与本计划的 6 处一致）；
  - `grep -rn "ORDER BY s.created_at ASC, site_members.created_at ASC" backend/handlers/user_staff.go`（确认主行同序字符串唯一）。
- **损坏输入拒绝规则**：
  - `membershipAttributionOrg` 查询失败 → 500（禁止静默按「无归属」处理）；
  - `tenantID` 空/nil UUID → `found=false`（fail-closed，**不得**退化成分跨租户查询）；
  - 成员行 `sites.org_id` 为 nil UUID/空 → 跳过该行继续找下一条有 org 的行（#2527/#3180 既有口径，保持不变）；`sites.org_id` 列可空，因此该跳过分支保留。
- **工具与盲区**：
  - 本单无抽取器/AST 工具；R12 用 `awk` 提取函数体 + `grep -Fc` 命中计数，只能证明「排序/作用域字符串在场」，**不能**证明取值正确 —— 取值正确性由 R9/R10（生产 handler 入口 + fake IAM）与 R11（唯一判定直调）覆盖；
  - 测试库需 PostgreSQL（`testfixtures.SetupTestDB`）；不可达时 runner 以非 0 结束（`TUNELOOP_TEST_ALLOW_SKIP=0`，禁止 skip 冒充 PASS）；
  - 夹具需要精确的 `created_at` 顺序：GORM 对非零 `CreatedAt` 原样写入，因此 R9/R10 夹具显式赋值时间戳（不依赖 `time.Now()` 的写入顺序）；
  - R11 的「无作用域」断言只覆盖直接调用层，不覆盖 HTTP 入口（真实入口必带租户）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R9 多网点成员：调动以**主行组织**为 unbind 目标（两处排序统一） | `backend/handlers/user_staff.go`、`backend/handlers/user_site_transfer_attribution_3207_test.go` | `PUT /api/users/:id`（`site_id` = 目标网点 C）；命令 `bash scripts/verify-3207.sh r9`（runner 内 `go test ./handlers -run 'TestSiteTransferAttribution3207R9' -count=1`） | 租户 T：网点 A（orgA，`sites.created_at` 最早）+ 网点 B（orgB，较晚）+ 网点 C（orgC，目标）；用户在 B 的成员行 `created_at` 最早、在 A 的成员行最晚，两行均 active；`users.org_id=orgStale` | backend | `200` + `code=20000`；IAM unbind 组织 = orgA（主行组织），**不得**出现 orgB；bind = orgC；主行（A）迁到 C、B 行原样保留；`users.org_id=orgC`；命合 token 全绿 | `bash scripts/verify-3207.sh r9` 产出 `docs/evidence/3207/R9-multi-membership-order.txt` |
| R10 跨商户成员：商户段归属只取本租户组织 | `backend/handlers/user_staff.go`、`backend/handlers/user_site_transfer_attribution_3207_test.go` | `PUT /api/users/:id`（`site_id` = 目标网点）；命令 `bash scripts/verify-3207.sh r10`（runner 内 `go test ./handlers -run 'TestSiteTransferAttribution3207R10' -count=1`） | 租户 T：用户无 `site_members`；`merchant_members` 两行均为 `role=merchant_staff,status=active` —— 他商户 T2（`created_at` 最早）+ 本商户 T（较晚）；目标网点属 T | backend | `200` + `code=20000`；unbind 组织 = T（本商户 org），**零**调用 T2；bind = 目标网点 org；目标网点新增成员行 | `bash scripts/verify-3207.sh r10` 产出 `docs/evidence/3207/R10-cross-merchant-scope.txt` |
| R11 归属判定单元语义：主行同序、跨租户站点成员忽略、跨商户行忽略、无作用域 fail-closed、`effectiveOrgID` 回退 | `backend/handlers/user_staff.go`、`backend/handlers/user_site_transfer_attribution_3207_test.go` | 包内直调 `membershipAttributionOrg` / `effectiveOrgID`；命令 `bash scripts/verify-3207.sh r11`（runner 内 `go test ./handlers -run 'TestSiteTransferAttribution3207R11' -count=1`） | 六个夹具：① 站点 A/B 顺序分叉 ② 只有他租户 T2 站点成员 ③ 商户行 T2（早）+ T ④ 只有他租户 T2 商户行 ⑤ 仅影子行 `site_member`（本租户）⑥ 作用域为空 | backend | ① 返回 orgA（主行）② found=false ③ 返回 T ④ found=false ⑤ found=false ⑥ found=false；⑥同形账号的 `effectiveOrgID` 回退到 `users.org_id` | `bash scripts/verify-3207.sh r11` 产出 `docs/evidence/3207/R11-attribution-scope-unit.txt` |
| R12 结构断言 + 编译：两处排序字符串一致、两段都带作用域；`go build` 与编译冒烟 | `backend/handlers/user_staff.go`、`scripts/verify-3207.sh` | 源码只读扫描（`awk` 提取函数体 + `grep -Fc`）+ `cd backend` 后 `go build ./...` + `go test ./handlers -run '^$'`；命令 `bash scripts/verify-3207.sh r12` | 修后工作树 | backend | `membershipAttributionOrg` 体内统一排序 1 次、`sm.tenant_id = ?` 1 次、`mm.tenant_id = ?` 1 次；`primarySiteMemberForUser` 体内同序字符串 1 次；两条命令退出码 0 | `bash scripts/verify-3207.sh r12` 产出 `docs/evidence/3207/R12-structure-and-build.txt` |
| R13 既有行为回归（只读既有用例）：2466 调动 8 例、3180 R1–R6、2849 技师域、2375 角色同步、2527 R6 派生组织调动 | `backend/handlers`（既有用例，本单不改其断言） | 定向执行 `go test ./handlers -run 'TestSiteTransfer_|TestSiteTransferAttribution3180|TestTechnicianScope2849Handlers|TestTechnicianWritePath2849|TestUpdateUserRoleIAMPayload_2375|TestUpdateUserRole_2375|TestSiteTransferUsesDerivedOrg_2527' -count=1`；命令 `bash scripts/verify-3207.sh r13` | 修后工作树 | backend | 五组定向命令退出码均为 0；无 `--- FAIL`；无 panic | `bash scripts/verify-3207.sh r13` 产出 `docs/evidence/3207/R13-existing-regression.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R9 | `testfixtures.SetupTestDB` + `tenants{T}` + `sites{A(orgA, created 2026-01-01), B(orgB, created 2026-01-02), C(orgC, created 2026-01-03)}` + `users{TenantID=T, OrgID=orgStale, IAMSub=sub, Role=site_member}` + `site_members{T,B,created 2026-02-01}` + `site_members{T,A,created 2026-02-02}` | `UserStaffHandler.UpdateUser`（`PUT /api/users/:id`，gin 路由 + ctx tenant=T/actor=admin，请求体 `site_id=C`） | `docs/evidence/3207/R9-multi-membership-order.txt` |
| R10 | 同上 + `sites{C(orgC)}`（无 A/B 成员行）+ `merchant_members{TenantID=T2, merchant=m2, role=merchant_staff, status=active, created 2026-02-01}` + `merchant_members{TenantID=T, merchant=m1, role=merchant_staff, status=active, created 2026-02-02}` + `users{TenantID=T, OrgID=T}`（无 `site_members`） | 同 R9（请求体 `site_id=C`） | `docs/evidence/3207/R10-cross-merchant-scope.txt` |
| R11 | 六个独立用户行（顺序分叉站点 / 仅他租户站点 / 商户 T2+T / 仅他租户商户 / 本租户影子行 / 空作用域调用） | 包内直调 `membershipAttributionOrg`（含显式 tenantID 实参）与 `effectiveOrgID` | `docs/evidence/3207/R11-attribution-scope-unit.txt` |
| R12 | 修后工作树的 `backend/handlers/user_staff.go` | `awk` 提取 `membershipAttributionOrg` 与 `primarySiteMemberForUser` 函数体 + `grep -Fc`；`go build ./...` + `go test ./handlers -run '^$'`（runner 内，host 锁） | `docs/evidence/3207/R12-structure-and-build.txt` |
| R13 | 修后工作树（既有夹具不动） | 五组定向 `go test ./handlers -run '<既有用例正则>' -count=1` | `docs/evidence/3207/R13-existing-regression.txt` |

### Assertions

- R9：`R9_HTTP=200`、`R9_CODE=20000`、`R9_UNBIND_PRIMARY_ORG=1`、`R9_UNBIND_OTHER_ORG=0`、`R9_BIND_TARGET_ORG=1`、`R9_PRIMARY_ROW_MOVED=1`、`R9_SECONDARY_ROW_KEPT=1`、`R9_USERS_ORG=1`、`R9_OK=1`。
  负例（修前即此形）：unbind 发往 orgB（主行以外的成员组织）→ `R9_UNBIND_PRIMARY_ORG` 变 0；或主行未迁移 / B 行被删 → 判红。
- R10：`R10_HTTP=200`、`R10_CODE=20000`、`R10_UNBIND_SCOPE_ORG=1`、`R10_UNBIND_FOREIGN_ORG=0`、`R10_BIND_TARGET_ORG=1`、`R10_OK=1`。
  负例：unbind 发往他商户 T2 → `R10_UNBIND_FOREIGN_ORG` 变 1（修前红）；或本商户组织未参与 unbind → 判红。
- R11：`R11_SITE_PRIMARY_ORDER=1`、`R11_FOREIGN_SITE_IGNORED=1`、`R11_MERCHANT_SCOPE=1`、`R11_MERCHANT_FOREIGN_IGNORED=1`、`R11_SHADOW_IGNORED=1`、`R11_SCOPE_MISSING=1`、`R11_EFFECTIVE_FALLBACK=1`、`R11_OK=1`。
  负例：他租户站点/商户行被当作归属、影子行被计入、空作用域退回跨租户查询、`effectiveOrgID` 返回他租户组织 → 判红。
- R12：`R12_STATIC_SITE_ORDER=1`、`R12_STATIC_PRIMARY_ORDER=1`、`R12_STATIC_SITE_SCOPE=1`、`R12_STATIC_MERCHANT_SCOPE=1`、`R12_BUILD_EXIT=0`、`R12_SMOKE_EXIT=0`、`R12_OK=1`。
  负例：两处排序字符串不再一致（任一为 0）、任一 SQL 缺 `tenant_id` 过滤、编译或冒烟非 0 → 判红。
- R13：`R13_2466_EXIT=0`、`R13_3180_EXIT=0`、`R13_2849_EXIT=0`、`R13_2375_EXIT=0`、`R13_2527_EXIT=0`、`R13_OK=1`。
  负例：任一既有用例组非 0（如 2527 R6 的 zero-tenant 成员行被作用域过滤掉）→ 判红。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS|FAIL`（`verify_lib_finish` 对账）；证据必须在 fix commit 之后生成。
- negative（P20 反向）：artifact 内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=` / `FULL_GATE_NEW_FAILURES=` / `PANIC_COUNT=`；不得出现无 `-run` 的 `go test` 行。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3207/R9-multi-membership-order.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3207/R10-cross-merchant-scope.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3207/R11-attribution-scope-unit.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3207/R12-structure-and-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3207/R13-existing-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 调动把用户从「仍应保留」的网点组织解绑 | 同一用户在同一商户的多个网点都有 active 成员，且「网点创建更早」与「成员行创建更早」指向不同网点 | 归属判定按 `sm.created_at` 排序，主行判定按 `sites.created_at, sm.created_at` 排序，两套口径分叉 | #3180 R1–R6 夹具全部单成员行，无「多网点且两套顺序相反」形态 | `performSiteTransfer`、清空归属网点、`effectiveOrgID` | 归属判定排序（D2） | R9 修前红（unbind=orgB）→ 修后绿（unbind=orgA） | R12 断言两处排序字符串一致，禁止再分叉 |
| 调动后 IAM 仍保留已迁走网点的组织关系 | 同上（IAM `user_org_relations` 是 N:N，另一条关系不会被自动清理） | 同上 | 无「本地成员集合 vs IAM 关系集合」一致性断言 | 同上 | 同 D2 | R9 同时断言 `R9_SECONDARY_ROW_KEPT=1`（B 行保留）与 unbind=orgA，使两侧一致 | R11 ① 固化「归属 = 主行网点 org」 |
| 跨商户成员的调动摘掉他在他商户的权限关系 | 同一 user 在 T 与 T2 两个商户都有 `merchant_members` 直属行，T2 行更早 | 商户段只按 `user_id` 过滤，无 `tenant_id` 作用域 | 无「跨商户成员」夹具 | `membershipAttributionOrg` 商户段；`effectiveOrgID`；`loadStaffMerchantMembership`（读侧，另立） | 归属判定作用域（D1/D3） | R10 修前红（unbind=T2）→ 修后绿（unbind=T） | R11 ③④ 固化作用域；R10 用 fake IAM 断言「零调用 T2」 |
| 对他商户组织 unbind → IAM 404 → 502「切换网点失败」 | 同上（IAM 侧该组织本无此用户关系或调用者无权） | 同上 | 无 404 观测用例 | 同上 | 同 D1 | R10 断言 `R10_HTTP=200`（修前走 404 分支） | 作用域收窄后该路径不可达 |
| 「本租户无成员、他租户有成员」账号被判为有归属，绕过 40002 守卫 | 用户仅在 T2 有成员关系，管理员在 T 调用调动 | 无作用域的查询把 T2 行当成本次调用者的归属 | 无「仅他租户成员」夹具 | 调动守卫、清空归属网点守卫 | 归属判定作用域 | R11 ②④（found=false）→ 守卫按 #3180 D2 拒绝 | R11 固化 fail-closed |
| 角色同步 / 激活 / 技师守卫把 IAM 写到他租户组织 | 有成员行但成员在他商户 | `effectiveOrgID` 的派生同样无作用域 | 无跨商户角色同步用例 | `:748`、`:1617`、`:1756`、`permission_manage.go:163/171` | D3 作用域解析 | R11 ⑥ 与 R13 回归共同覆盖 | 作用域只在一处解析（D3），下游不再自拼 |
| 清空归属网点用他租户组织 unbind | 同上（#3180 D4 的同根因第二入口） | 同上一行 | #3180 R6 只有单商户形态 | `:1663-1682` | D3（调用点传 tenantID） | R11 ⑤⑥ + R13（3180 R6 保持绿） | 同一判定 + 同一作用域来源 |
| 下一次改动再次让排序/作用域漂移 | 后续 Issue 只改一处 SQL | 口径散落在两处 SQL 字符串，无结构断言 | 无结构级断言 | 两段 SQL 与主行判定 | 结构断言（R12） | R12 修前无断言 → 修后固化 | R12 逐字比对两处 ORDER BY 与两段 tenant 过滤 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R9 | `bash scripts/verify-3207.sh r9` | `docs/evidence/3207/R9-multi-membership-order.txt` | 退出码 0 + `verify_lib_finish` 对账 + 定向用例 PASS；产物含 `R9_HTTP=200`、`R9_CODE=20000`、`R9_UNBIND_PRIMARY_ORG=1`、`R9_UNBIND_OTHER_ORG=0`、`R9_BIND_TARGET_ORG=1`、`R9_PRIMARY_ROW_MOVED=1`、`R9_SECONDARY_ROW_KEPT=1`、`R9_USERS_ORG=1`、`R9_OK=1` | `R9_HTTP=200`、`R9_CODE=20000`、`R9_UNBIND_PRIMARY_ORG=1`、`R9_UNBIND_OTHER_ORG=0`、`R9_BIND_TARGET_ORG=1`、`R9_PRIMARY_ROW_MOVED=1`、`R9_SECONDARY_ROW_KEPT=1`、`R9_USERS_ORG=1`、`R9_OK=1` | unbind 发往 orgB、或主行未迁移、或 B 行被删 → FAIL | dev |
| R10 | `bash scripts/verify-3207.sh r10` | `docs/evidence/3207/R10-cross-merchant-scope.txt` | 退出码 0 + token 对账 + 定向用例 PASS；产物含 `R10_HTTP=200`、`R10_CODE=20000`、`R10_UNBIND_SCOPE_ORG=1`、`R10_UNBIND_FOREIGN_ORG=0`、`R10_BIND_TARGET_ORG=1`、`R10_OK=1` | `R10_HTTP=200`、`R10_CODE=20000`、`R10_UNBIND_SCOPE_ORG=1`、`R10_UNBIND_FOREIGN_ORG=0`、`R10_BIND_TARGET_ORG=1`、`R10_OK=1` | unbind 发往他商户 T2、或本商户组织未参与 → FAIL | dev |
| R11 | `bash scripts/verify-3207.sh r11` | `docs/evidence/3207/R11-attribution-scope-unit.txt` | 退出码 0 + token 对账 + 定向用例 PASS；产物含 `R11_SITE_PRIMARY_ORDER=1`、`R11_FOREIGN_SITE_IGNORED=1`、`R11_MERCHANT_SCOPE=1`、`R11_MERCHANT_FOREIGN_IGNORED=1`、`R11_SHADOW_IGNORED=1`、`R11_SCOPE_MISSING=1`、`R11_EFFECTIVE_FALLBACK=1`、`R11_OK=1` | `R11_SITE_PRIMARY_ORDER=1`、`R11_FOREIGN_SITE_IGNORED=1`、`R11_MERCHANT_SCOPE=1`、`R11_MERCHANT_FOREIGN_IGNORED=1`、`R11_SHADOW_IGNORED=1`、`R11_SCOPE_MISSING=1`、`R11_EFFECTIVE_FALLBACK=1`、`R11_OK=1` | 他租户行被当归属、影子行被计入、空作用域跨租户查询、`effectiveOrgID` 返回他租户组织 → FAIL | dev |
| R12 | `bash scripts/verify-3207.sh r12` | `docs/evidence/3207/R12-structure-and-build.txt` | 退出码 0 + token 对账 + 两条命令退出码相等；产物含 `R12_STATIC_SITE_ORDER=1`、`R12_STATIC_PRIMARY_ORDER=1`、`R12_STATIC_SITE_SCOPE=1`、`R12_STATIC_MERCHANT_SCOPE=1`、`R12_BUILD_EXIT=0`、`R12_SMOKE_EXIT=0`、`R12_OK=1` | `R12_STATIC_SITE_ORDER=1`、`R12_STATIC_PRIMARY_ORDER=1`、`R12_STATIC_SITE_SCOPE=1`、`R12_STATIC_MERCHANT_SCOPE=1`、`R12_BUILD_EXIT=0`、`R12_SMOKE_EXIT=0`、`R12_OK=1` | 两处排序字符串不一致、任一 SQL 缺作用域、编译或冒烟非 0 → FAIL | dev |
| R13 | `bash scripts/verify-3207.sh r13` | `docs/evidence/3207/R13-existing-regression.txt` | 退出码 0 + token 对账 + 五组定向命令退出码记录；产物含 `R13_2466_EXIT=0`、`R13_3180_EXIT=0`、`R13_2849_EXIT=0`、`R13_2375_EXIT=0`、`R13_2527_EXIT=0`、`R13_OK=1` | `R13_2466_EXIT=0`、`R13_3180_EXIT=0`、`R13_2849_EXIT=0`、`R13_2375_EXIT=0`、`R13_2527_EXIT=0`、`R13_OK=1` | 任一既有用例组非 0 → FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R9 | backend | 定向 Go 用例（真实测试库 + gin 路由 + 生产 handler `UpdateUser` → `performSiteTransfer` + fake IAM 观测 org 参数） |
| R10 | backend | 同 R9（跨商户成员形态） |
| R11 | backend | 包内单元用例（唯一判定 `membershipAttributionOrg` + `effectiveOrgID`，六夹具） |
| R12 | static | 源码只读扫描（`awk` 提取函数体 + `grep -Fc` 计数）+ `go build ./...` + 编译冒烟；非用户面行，不涉及 UI 控件（无 `E_UI_EVIDENCE` 适用面） |
| R13 | backend | 既有用例定向回归（不改断言，只证明未回归） |

### 实现要点（供 /work 直接执行）

1. `backend/handlers/user_staff.go`
   - `membershipAttributionOrg(db, ctx, userID, tenantID string)`：开头 `if isNilAttribution(userID) || isNilAttribution(tenantID) { return "", false, nil }`；站点段 SQL 增加 `AND sm.tenant_id = ?` 并把 `ORDER BY` 改为 `s.created_at ASC, sm.created_at ASC`；商户段增加 `AND mm.tenant_id = ?`；两段查询错误继续上抛。
   - `effectiveOrgID`：作用域 = `middleware.GetTenantID(ctx)`（`isNilAttribution` 时回退 `user.TenantID`，再回退空串），把作用域传给 `membershipAttributionOrg`；函数注释补「作用域 = 当前商户 org（#3207）」。
   - `performSiteTransfer`（`:1107`）与清空归属网点分支（`:1663`）传 `tenantID` 实参。
   - 注释同步：两段 SQL 的排序注释写明「与 `primarySiteMemberForUser` 同序（#3207 D2）」。
2. `backend/handlers/user_site_transfer_attribution_3207_test.go`（新文件，package `handlers`）
   - 复用 `setupUserStaffTest` / `testfixtures.SetupTestDB` / `testfixtures.SeedTenantFK` / `installFakeIAM2466` / `putSiteTransfer` / `fakeIAM2466.orgsFromIAMCalls`；
   - 夹具显式写 `CreatedAt`（`2026-01-01` / `2026-01-02` / `2026-01-03` / `2026-02-01` / `2026-02-02` UTC），不依赖插入顺序；
   - 每个用例 `fmt.Printf("#3207 R<n>_TOKEN=%d\n", ...)` 输出合同 token（runner 用 `grep -E '^#3207 '` 采集并去掉前缀）；
   - R11 直调 `membershipAttributionOrg(db, ctx, userID, tenantID)` 与 `effectiveOrgID`，覆盖六夹具。
3. `backend/handlers/user_site_transfer_attribution_3180_test.go`：R5 的 4 处 `membershipAttributionOrg` 调用补 `fx.tenantID` 实参（断言与期望值**不变**）。
4. `scripts/verify-3207.sh`（新文件）：仿 `scripts/verify-3180.sh`；`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3207`、末行 `verify_lib_finish 3207`；模式 `r9`–`r13`；重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`；测试库不可达必须非 0（`TUNELOOP_TEST_ALLOW_SKIP=0`）；R12 用 `awk` 提取函数体后 `grep -Fc`；R13 逐组记录退出码。
5. `docs/spec/api/api.md` §10.18.8：按 `## Core Update` 段同步口径。

## Decision Lock

| ID | 决策 | 决策者 | 理由 | 状态 |
|---|---|---|---|---|
| **D1** 归属判定加显式 `tenantID` 作用域，空/nil 作用域 → `found=false`（fail-closed） | Architect | 跨商户行派生出他商户组织是本单缺陷之一；空作用域只出现在无租户的单元/遗留上下文，真实 handler 入口必带租户（`middleware.GetTenantID`），fail-closed 不会再放回 #3180 的「缓存冒充」路径 | 已锁定：R10/R11（`R11_SCOPE_MISSING=1`） |
| **D2** 站点段排序统一为 `sites.created_at ASC, site_members.created_at ASC`（与主行判定逐字一致） | Architect | 调动迁移的是主行，IAM 解绑必须打到同一网点 org；这是本单第二条验收（R9） | 已锁定：R9/R12（`R12_STATIC_PRIMARY_ORDER=1`） |
| **D3** 作用域解析只在 `effectiveOrgID` 一处：请求租户 → `users.tenant_id` → 空串；handler 入口直接用 `tenantID` | Architect | 单一判定/单一作用域来源，避免各入口自拼（#3180 D1 的同类纪律） | 已锁定：R11/R13 |
| **D4** `status` 过滤差异保留（归属只认 active，主行不过滤） | Architect | 代码中无任何写入非 active 站点成员的路径（移除即删行）；引入「主行只取 active」会改变 #2466 迁移语义，超出本单 | 已锁定：现状核对表「站点成员状态」行 |
| **D5** 补偿 404 语义、响应形状、schema/迁移/端点/前端均不改 | Architect | 缺陷只在组织参数取值与作用域，不动数据模型与契约形状（沿用 #3180 D5/D6） | 已锁定：Files |
| **D6** `loadStaffMerchantMembership`（读侧展示 #2904）不在本单 | Architect | 只展示不写 IAM；跨商户展示属独立用户可见问题，另立 Issue | 已锁定：Out of Scope |
| **D7** `docs/spec/api/api.md` §10.18.8 同步（`[Core Update Required]`） | Architect | 文档未写排序与作用域口径，下一个调用点会照抄「任意租户最早一条」 | 已锁定：`## Core Update` |
| **D8** R12 为 `static` 结构断言（非用户面行） | Architect | 扫描对象是 Go 的 SQL 字符串与调用形态，不涉及界面控件 | 已锁定：Evidence Types |
| **D9** 合并顺序：无前置（#3180 已合入 `b4ff4143f`） | Architect | 本单是 #3180 的验收补齐，向后兼容，不翻转既有断言 | 已锁定：`## Dependencies` |
| **D10** `WARN:CHECK_UNKNOWN_TAG scope:backend` 记录 | Architect | 该 tag 非已知检查族，仅用于分区描述 | 已锁定：本行 |

## Out of Scope

- **非 active 主行的迁移口径**（D4）：若未来引入 disabled 站点成员行导致「主行 ≠ 归属」，另立 Issue 定义「主行只取 active」的迁移语义；本单不改 `primarySiteMemberForUser`。
- **`loadStaffMerchantMembership` 读侧跨商户展示**（#2904）：管理员能看到他商户的展示归属属独立用户可见问题，另立 Issue。
- **`BatchDeleteUsers` 的组织 unbind**：删除先软删再 unbind 无意义（#2527 既有决策），不动。
- **补偿失败改为可重试状态机**：#3180 D5 已说明不改 404 语义，属新机制，另立 Issue。
- **IAM 侧半态清理 / 数据回填**（`users.org_id`、`user_org_relations` 与 membership 对齐）：需 Owner 授权，本单只改代码路径。
- **历史脏数据清洗**（他租户 `merchant_members` / 多网点成员的存量行）：本单按作用域 fail-closed 判定，不清洗数据。
- **预生产真机/浏览器验证**：需真实商户管理员 + 多网点成员账号，属部署侧；如需跟踪按 `[Ops-Followup]` 另立 `waitForConfirm` 单，不写入本单矩阵。
- **规格/产品口径变更**：本单不引入新的产品规则（沿用 #2527/#3180 的 40002 文案与派生顺序）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §10.18.8「IAM 归属推导」（`docs/spec/api/api.md:7682`） | 只写「`site_members → sites.org_id`（`status='active'`，按 `created_at` 取最早一条有 org 的行）」，未写排序口径、未写租户作用域 | 改为：① 站点段排序 = `sites.created_at ASC, site_members.created_at ASC`（与主行 `primarySiteMemberForUser` 逐字一致，#3207 D2，理由：调动迁移的就是主行，unbind 必须打到同一网点组织）；② 两段（`site_members` / `merchant_members`）**均以当前请求租户（商户 org）为作用域**，跨租户/跨商户成员不参与派生（#3207 R10）；③ 作用域缺失（空/nil UUID）→ `found=false`，不跨租户猜 | 文档是后续调用点的唯一真值；保持旧文字会让下一个调用点复制「任意租户最早一条」，重演 #3207 |

## Files（变更文件清单）

- `backend/handlers/user_staff.go`
- `backend/handlers/user_site_transfer_attribution_3207_test.go`
- `backend/handlers/user_site_transfer_attribution_3180_test.go`
- `scripts/verify-3207.sh`
- `docs/spec/api/api.md`
- `docs/evidence/3207/plan.md`
- `docs/evidence/3207/evidence.json`
- `docs/evidence/3207/pre-ready-3207.json`
- `docs/evidence/3207/R9-multi-membership-order.txt`
- `docs/evidence/3207/R10-cross-merchant-scope.txt`
- `docs/evidence/3207/R11-attribution-scope-unit.txt`
- `docs/evidence/3207/R12-structure-and-build.txt`
- `docs/evidence/3207/R13-existing-regression.txt`

## 既有断言翻转清单（语义变更强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| `backend/handlers/user_site_transfer_attribution_3180_test.go:347/357/367/376` | `membershipAttributionOrg(db, ctx, userID)` | `membershipAttributionOrg(db, ctx, userID, fx.tenantID)` | 仅补作用域实参（签名变更），**断言与期望值不变**；夹具租户与成员行租户一致，派生结果不变 |
| —（其余无） | — | — | 本单**不翻转**任何语义断言。逐条核对：① `user_site_transfer_2466_test.go:130-176` 夹具成员行租户 = 请求租户且单成员行 → 排序/作用域变化后取值不变；② `technician_scope_2849_test.go:131-172` 成员行租户 = 商户 → 不变；③ `user_role_assign_2375_test.go:284-319` 无成员行 → legacy 回退不变；④ `reset_password_scope_2527_test.go:200-215`（R6）zero-tenant 用户的成员行 `tenant_id = f.tid` = 请求租户 → 作用域命中 → unbind orgA 不变；⑤ `permission_manage`（#3178）用例的成员行租户 = 请求租户 → 不变。若 `/work` 发现隐藏断言依赖「跨租户派生」，必须在 Work Summary 逐条列出并给出新期望（禁止放松为不校验）。 |

### Workload

- Size: M
- Basis: 1 个 handler 改动（函数签名 + 两段 SQL + 作用域解析 + 2 个调用点）+ 1 个新测试文件（R9–R11）+ 1 个既有测试文件签名适配（4 处）+ 1 个证据 runner（5 模式）+ `api.md` 一段；5 条证据行；无 migration/schema/端点/前端变更；既有语义断言翻转 0 处；无外部依赖
- Confidence: high

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1017*

