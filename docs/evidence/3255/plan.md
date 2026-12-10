## Accepted Plan (Rev 1)

Issue: #3255 — feat(role): Owner 与 Admin 拆分（owner ⊃ admin）+ 改删守卫 + 网点级负责人转让
Checks-Index: v1

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo" --files "backend/handlers/site_member.go,backend/handlers/merchant_member.go,backend/handlers/owner_guard.go,backend/middleware/iam.go,backend/services/role_derive.go,scripts/owner-compliance-report.sh,scripts/verify-3255.sh,docs/spec/permissions.md,docs/spec/api/api.md,docs/evidence/3255/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（baseline 三项齐全）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`：该标签未登记在 `prompts/checks/index.tsv`，按 D-8 记录，不改变检查集。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `ls` / `wc` 与代码阅读；未运行 `go build/test`、`make`、全量 pre-ready，未创建 worktree。运行期证据由 `/work` 在 heavy 结点生成。

> **范围拆分（Rev 1 的架构裁定）**：正文第 4 条「网点级（加盟店）补对应入口」**上游不可交付**，拆为 #3282（`Dependencies: #3256`，见 D-9 与 `## Out of Scope`）。本单交付：owner 判定收口、`owner ⊃ admin` 继承、网点改删守卫、`owner ⇒ admin` 写入不变量、存量 OWNER 只读巡检、文档。

## 现状核对（只读）

| 事实 | 位置 | 说明 |
|---|---|---|
| **`RequireOwner()` 是幽灵守卫** | `backend/middleware/iam.go:437-453` | 判定为 `OWNER \|\| ADMIN`（= admin 级），**不是 owner-only**；含 `fmt.Printf` / `log.Printf` 调试输出；`grep -rn "RequireOwner"` 全仓 **0 个调用点** |
| **网点级 OWNER 被判成 `site_member`**（低于 admin） | `backend/middleware/iam.go:624-670`（`tid == oid && (OWNER \|\| ADMIN)` → `merchant_admin`；`role == "ADMIN"` → `site_admin`；其余落到 `site_member`） | 网点级 `OWNER` 既不满足 `tid == oid`、也不是 `ADMIN` → **`site_member`**。违反 `owner ⊃ admin` |
| 该行为的既有断言 | `backend/middleware/business_role_2687_test.go:61`（`P_OWNER_SITE` → `BusinessRoleSiteMember`） | 语义变更，本单翻转（见「被翻转的既有断言」） |
| `DeriveRoles` 不看组织级别 | `backend/services/role_derive.go:224-227`（`deriveByRelation`：`IAMRoleOwner → RoleMerchantAdmin` 无 level 分支） | 网点/加盟级 OWNER 的镜像主角色被派生为 `merchant_admin` |
| 网点改角色 **无 OWNER 判断** | `backend/handlers/site_member.go:182`（`UpdateMemberRole`） | `hasSiteAccess` 之后直接进 IAM `UpdateUserRoleInOrg` / `BindUserOrganization`，无目标身份校验 |
| 网点移除成员 **无 OWNER 判断** | `backend/handlers/site_member.go:352`（`RemoveMember`） | 直接 `UnbindUserFromOrganizationWithToken` + 删本地行 |
| 商户侧已有 owner 守卫（**指针口径**） | `backend/handlers/merchant_member.go:609-616`（改角色 400）、`:746-753`（移除 403） | 以 `merchants.admin_uid == target` 判定，已测；本单不改变其码值与文案 |
| 商户转让**未校验**目标已是 admin | `backend/handlers/merchant_member.go:985-1000` | 仅校验「同商户 active 成员 + 有 IAM 账号」→ 目标可以是 `merchant_staff`，IAM 后本地直接提升为 `merchant_admin`。缺 `owner ⇒ admin` 不变量 |
| OWNER 的**唯一写入路径** = 商户转让 | `backend/handlers/merchant_member.go:888-893`（`merchantMemberIAMRole`：`merchant_admin → "ADMIN"`，只有转让写 `OWNER`） | 故 `owner ⇒ admin` 校验点就在转让的前置校验里；成员的 add/改角色路径不可能写出 OWNER（`isOwnerRoleRequest` 已拦） |
| IAM 关系可读（组织 + role + functional_roles） | `backend/services/iam_client.go:1491-1516`（`UserOrgRelation` / `GetUserRelations`） | 提供「目标用户在**本组织**是否为 OWNER」的权威判定，无需新增本地 owner 列 |
| 网点本地负责人指针 | `backend/models/models.go:479`（`ManagerID`）、`:479-490`（`ManagerPending`） | `owner_user_id` 在 `backend/` **零命中**（#3260 D-1：加盟店负责人语义未定） |
| 加盟店建店**关闭中** | `backend/services/site_type_3256.go:15-22`（`SiteTypeFranchise` + `MsgSiteTypeFranchiseClosed`）、`docs/spec/api/api.md:1739-1746` | #3260（已合并）令 `franchise` → `400/40002` → 生产/预生产网点级 OWNER **恒 0 条** → 网点转让端点无可操作对象 |
| 存量 OWNER 分布 | #3255 正文：预生产 3 条，全部商户级；网点级 0 条 | 巡检基线：`OWNER_ROWS=3`、合规 2（`cadenza`、`卡丹萨` 均含 `merchant_admin`），第 3 条待巡检判定；平台组织（`tuneloop`/`namespace_admin`）单列 |
| 关系角色白名单另有他单 | `backend/services/role_templates.go:123-160`（`IAMRelationRoles` / `ToIAMRole`） | #3257（`status:accepted`）改白名单；本单**不动**该文件（D-4） |

## 变更设计

### D1 owner 判定收口（`backend/handlers/owner_guard.go`，新增）

单一 owner 判定源，全部走 IAM 关系（权威），不新增本地 `owner` 列：

```go
// siteMemberIsAdmin 判断网点成员行是否已具 admin 能力（owner ⇒ admin 的必要条件）。
func siteMemberIsAdmin(m models.SiteMember) bool // role == "site_admin" 或 roles 含 "site_admin"

// orgRelationIsOwner 返回 localUserID 在 orgID 上是否为 IAM 关系角色 OWNER。
// localUserID → IAM sub 用既有 resolveIAMSub；sub 为空 → (false, nil)（无 IAM 身份不可能是 OWNER）。
func orgRelationIsOwner(db *gorm.DB, localUserID, orgID string) (bool, error)

// guardSiteOwnerTarget 是网点改/删的目标侧守卫：命中即写响应并返回 false（调用方立即 return）。
// 顺序：本地行 → 非 site_admin 直接放行（owner ⇒ admin 短路，零 IAM 调用）→ IAM 关系 → OWNER 则 403。
func guardSiteOwnerTarget(c *gin.Context, db *gorm.DB, site models.Site, userID string) bool

// merchantMemberIsAdmin 判断目标商户成员行是否已具 admin 能力（merchant_members 只有单一 role 列）。
func merchantMemberIsAdmin(m models.MerchantMember) bool // m.Role == "merchant_admin"
```

- 短路依据 = 本单确立的 `owner ⇒ admin` 不变量：本地行不是 `site_admin` 的用户**不可能**是 OWNER，因此不必付 IAM 查询成本；这也让既有「普通成员改角色」路径零行为变化。
- IAM 查询失败 → **fail-closed** `502 / 50200` + 固定中文「读取成员角色失败，请稍后重试」（禁止静默放行，见 D-3）。
- 路由层 `RequireRole("ADMIN","OWNER","NAMESPACE_ADMIN")` 不变（那是 caller 门禁）；本守卫是 **target 侧**判定，只能落在 handler —— 与既有商户 owner 守卫同口径（`docs/spec/permissions.md` §3.2 注 1 追加说明）。

### D2 网点改/删接线（`backend/handlers/site_member.go`）

1. `UpdateMemberRole`：在 `hasSiteAccess` 与角色归一化之后、**任何 IAM 调用之前**插入 `guardSiteOwnerTarget(...)`；命中 → 直接 `return`（0 IAM 写、0 本地写）。
2. `RemoveMember`：在 `hasSiteAccess` 之后、`UnbindUserFromOrganizationWithToken` 之前插入同一守卫。
3. 命中响应固定为 `403 / 40303` + `该成员是本组织负责人，请先完成负责人移交`（正文验收口径）。
4. `AddMember` 不加该守卫：新增成员不可能已是本组织 OWNER（本地无行 + `isOwnerRoleRequest` 已在成员写入路径拦截 OWNER 业务码）。

### D3 商户转让 `owner ⇒ admin` 不变量（`backend/handlers/merchant_member.go`）

在 `transferMerchantOwnership` 的目标成员查询（`:985-1000`）之后、IAM `TransferOwnershipWithToken` 之前：

1. `merchant_members.role` ≠ `merchant_admin`（该表无 `roles` 列，见 `backend/models/models.go:1167-1177`）→ `400 / 40002` + `目标用户必须已是商户管理员`。
2. 拒绝路径：**0 次 IAM 调用、本地 0 写入**（`admin_uid` 不变）。
3. 既有 owner 守卫（改角色 400 / 移除 403 + 指针判定）保持原码值与文案不变（`docs/spec/permissions.md` §5.3 已登记）。

### D4 `owner ⊃ admin` 继承（`backend/middleware/iam.go`）

在 `GetBusinessRole` 的商户分支（`:662-664`）之后、`role == "ADMIN"`（`:666`）之前插入：

```go
// #3255：网点/加盟级 OWNER 是 admin 的超集（owner ⊃ admin），不得落到 site_member。
if role == "OWNER" {
    return BusinessRoleSiteAdmin
}
```

- 商户级 OWNER 不变（仍 `merchant_admin`）；`tid == ""` / `NAMESPACE_ADMIN` / 平台组织分支均在其前，不受影响。
- 不新增 `owner` 业务角色返回值：会打断 `owner ⊃ admin` 的继承面（前端菜单、数据面 `GetVisibleOrgIDs`、`RequireSysPermOrRole` 全部按 admin 值判定）。owner-only 语义由 `IsOrgOwner`/`RequireOwner` 谓词承载（D-9）。

### D5 镜像派生按级别（`backend/services/role_derive.go`）

`deriveByRelation` 的 `IAMRoleOwner` 分支改为：

```go
case IAMRoleOwner:
    if level == OrgLevelSite || level == OrgLevelFranchise {
        return RoleSiteAdmin
    }
    return RoleMerchantAdmin // merchant / namespace 保持现状（平台组织 OWNER 语义见 Out of Scope）
```

### D6 存量 OWNER 只读巡检（`scripts/owner-compliance-report.sh`，新增）

- 模式：`--fixture <tsv>`（离线、确定性，供证据用）/ `--report`（连库**只读**，`READONLY=1`、`DB_WRITES=0`）/ `--dsn`。
- 输入列：`org_name, org_level, user_id, relation_role, functional_roles`。
- 输出 token：`OWNER_ROWS`（**仅商户级** OWNER 关系数）、`ADMIN_COMPLIANT`、`ADMIN_NON_COMPLIANT`、`PLATFORM_OWNER_ROWS`（平台组织单列）、`SITE_OWNER_ROWS`、`NON_COMPLIANT_LISTED`（逐行明细）、`READONLY`、`DB_WRITES`。
- 合规判据：商户级 OWNER 的 `functional_roles` 必须含 `merchant_admin`；缺则计入 `ADMIN_NON_COMPLIANT` 并逐行列出（不静默归类）。
- 无 `--apply`，不做任何写操作。

### D7 证据 runner（`scripts/verify-3255.sh`，新增）

子命令 `r1`–`r6` + `selfcheck`；`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3255`、末行 `verify_lib_finish 3255`（#3046 对账）；后端命令经 `~/.config/opencode/scripts/heavy-run.sh`；只用 `go test <pkg> -run <regex>` 定向用例（P20 边界，禁止全量）。

### D8 检查器未知标签登记

`status:todo` 未在 `prompts/checks/index.tsv` 登记 → 记录 `WARN:CHECK_UNKNOWN_TAG`，不改变检查集（同 #3260 D-13）。

### D9 拆分裁定：网点级转让另立 #3282

正文第 4 条在加盟店建店开放（`franchise` 当前恒 `400/40002`）与网点负责人指针（`owner_user_id` 零命中）确定之前**无可操作对象**，实现即返工 → 拆为 #3282（`Dependencies: #3256`），本单只交付守卫与不变量地基。`RequireOwner()` 从 `OWNER||ADMIN` 收口为真 owner-only 的动作随 #3282（那里才有 owner-only 路由可接线）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 商户转让前置 `owner ⇒ admin`：目标非 `merchant_admin` → 400/40002 且 IAM 0 次、本地 0 写；目标 `merchant_admin` → 200 且所有人指针切换 | `backend/handlers/merchant_member.go`、`backend/handlers/owner_guard.go` | `POST /api/merchants/:id/transfer-ownership`；`bash scripts/verify-3255.sh r1` | 目标 = `merchant_staff` / `merchant_admin` | linux（一次性测试库 + fake IAM） | `TRANSFER_TARGET_NOT_ADMIN_STATUS=400`、`TRANSFER_TARGET_NOT_ADMIN_CODE=40002`、`TRANSFER_TARGET_NOT_ADMIN_IAM=0`、`TRANSFER_TARGET_NOT_ADMIN_LOCAL_UNCHANGED=1`、`TRANSFER_TARGET_ADMIN_STATUS=200`、`TRANSFER_TARGET_ADMIN_OWNER_MOVED=1`，末行 `RESULT: PASS` | `docs/evidence/3255/R1-transfer-invariant.txt` |
| R2 网点改/删目标守卫：目标为本组织 OWNER → 403/40303 + 中文，IAM 0 写、本地 0 改；非 admin 目标零 IAM 查询；普通成员改/删不受影响 | `backend/handlers/site_member.go`、`backend/handlers/owner_guard.go` | `PUT /api/sites/:id/members/:uid`、`DELETE /api/sites/:id/members/:uid`；`bash scripts/verify-3255.sh r2` | 目标关系角色 = OWNER / 非 OWNER；目标本地角色 = `site_admin` / `site_member` | linux（一次性测试库 + fake IAM） | `SITE_UPDATE_OWNER_STATUS=403`、`SITE_UPDATE_OWNER_CODE=40303`、`SITE_UPDATE_OWNER_MSG_OK=1`、`SITE_UPDATE_OWNER_IAM_WRITES=0`、`SITE_UPDATE_OWNER_LOCAL_UNCHANGED=1`、`SITE_REMOVE_OWNER_STATUS=403`、`SITE_REMOVE_OWNER_IAM_UNBIND=0`、`SITE_REMOVE_OWNER_LOCAL_UNCHANGED=1`、`SITE_OWNER_LOOKUP_SKIPPED_FOR_NON_ADMIN=1`，末行 `RESULT: PASS` | `docs/evidence/3255/R2-site-owner-guard.txt` |
| R3 `owner ⊃ admin` 继承：网点/加盟级 OWNER → `site_admin`；商户级 OWNER 仍 `merchant_admin`；镜像派生按级别 | `backend/middleware/iam.go`、`backend/services/role_derive.go` | `GetBusinessRole` / `DeriveRoles`（`bash scripts/verify-3255.sh r3`） | JWT `role=OWNER` × {支行网点, 加盟组织, 商户根组织} | linux | `OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=1`、`OWNER_MERCHANT_BUSINESS_ROLE_MERCHANT_ADMIN=1`、`OWNER_IS_ADMIN_SUBSET=1`、`DERIVE_OWNER_SITE_SITE_ADMIN=1`、`DERIVE_OWNER_FRANCHISE_SITE_ADMIN=1`、`DERIVE_OWNER_MERCHANT_MERCHANT_ADMIN=1`，末行 `RESULT: PASS` | `docs/evidence/3255/R3-owner-admin-derive.txt` |
| R4 存量 OWNER 只读巡检：商户级 `OWNER_ROWS`/合规数、平台组织单列、不合格行逐行列出、零写 | `scripts/owner-compliance-report.sh` | `bash scripts/verify-3255.sh r4`（fixture 模式，不触库） | fixture 4 行：2 条合规商户 OWNER、1 条缺 `merchant_admin` 的商户 OWNER、1 条平台组织 OWNER | linux | `OWNER_ROWS=3`、`ADMIN_COMPLIANT=2`、`ADMIN_NON_COMPLIANT=1`、`PLATFORM_OWNER_ROWS=1`、`NON_COMPLIANT_LISTED=1`、`READONLY=1`、`DB_WRITES=0`，末行 `RESULT: PASS` | `docs/evidence/3255/R4-owner-inventory.txt` |
| R5 文档与实现一致：`owner ⊃ admin` 口径、网点改删 403 文案、商户转让目标 admin 前提 | `docs/spec/permissions.md`、`docs/spec/api/api.md` | `bash scripts/verify-3255.sh r5` | 仓库静态文本 | linux | `DOC_OWNER_IMPLIES_ADMIN=1`、`DOC_OWNER_GUARD_403=1`、`DOC_TRANSFER_TARGET_ADMIN=1`、`DOC_SITE_OWNER_MSG=1`，末行 `RESULT: PASS` | `docs/evidence/3255/R5-docs.txt` |
| R6 回归：既有商户 owner 改/删守卫码值与文案不变；普通网点成员改/删仍 200 | `backend/handlers/merchant_member.go`、`backend/handlers/site_member.go` | `PUT /api/admin/merchants/:id/members/:uid`、`DELETE /api/admin/merchants/:id/members/:uid`、`PUT`/`DELETE /api/sites/:id/members/:uid`；`bash scripts/verify-3255.sh r6` | 目标 = 商户 OWNER；目标 = 普通网点成员 | linux（一次性测试库） | `MERCHANT_OWNER_UPDATE_STATUS=400`、`MERCHANT_OWNER_REMOVE_STATUS=403`、`SITE_PLAIN_UPDATE_STATUS=200`、`SITE_PLAIN_REMOVE_STATUS=200`，末行 `RESULT: PASS` | `docs/evidence/3255/R6-regression.txt` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| `owner ⊃ admin` | IAM 权限位（beaconiam `internal/middleware/permission.go:13-15`：`PermissionOwner=3`、`PermissionAdmin=2`）+ #3255 正文目标规则 1/2 | 权限位已包含；tuneloop 侧只缺「派生/判定」 |
| 组织角色 / 功能角色口径 | `docs/spec/permissions.md:36-42`（#2626 唯一口径） | `OWNER/ADMIN/STAFF/WORKER/member` 是**关系角色**；`merchant_admin/site_admin/...` 是**功能角色** |
| OWNER 唯一写入路径 | `backend/handlers/merchant_member.go:888-893`（`merchantMemberIAMRole`）+ `:601-604`（`isOwnerRoleRequest` 拦 OWNER 业务码） | 只有转让写 `OWNER` → 不变量校验点 = 转让前置 |
| 目标身份权威 | `backend/services/iam_client.go:1491-1516`（`GetUserRelations`） | 关系角色 + 功能角色均来自 IAM；本地仅为镜像 |
| 端点登记（api-endpoint-check） | `bash scripts/api-endpoint-check.sh --extract` | `POST /api/merchants/:id/transfer-ownership`（`backend/main.go:474`）、`GET /api/sites/:id/members`（`:513`）、`POST /api/sites/:id/members`（`:514`）、`PUT /api/sites/:id/members/:uid`（`:520`）、`DELETE /api/sites/:id/members/:uid`（`:521`）、`PUT`/`DELETE /api/admin/merchants/:id/members/:uid`（`:478`/`:479`）均存在（本单**不新增**端点） |
| 审计路由表 | `backend/middleware/audit_logger.go:35-40` | 网点成员增/改/删与商户转让已在表内（`CRITICAL`），本单不改 |
| 存量巡检输出契约 | #3255 正文验收：`OWNER_ROWS=3` 且 `ADMIN_COMPLIANT=2` 或 `3`（平台组织单独归类） | 本单把「平台组织单列」固化为 `PLATFORM_OWNER_ROWS`，`OWNER_ROWS` 只计商户级（D-10） |

**差异核对与损坏输入拒绝**

- `owner_user_id` 在文档存在、代码零命中 → 本单**不引入**本地 owner 列（D-5），owner 判定一律走 IAM 关系。
- `sites.manager_id` 语义 = 网点管理员（`backend/handlers/site.go:601`），**不是** OWNER → 本单不把它当 owner 指针（D-5 / #3260 D-1 一致）。
- 网点级 OWNER 生产行数 = 0（加盟店建店关闭）→ R2 的正向分支只能由 fixture 证明，属**数据前提**而非死代码；登记为 D-6 的 RISK 说明。
- IAM 不可达时守卫必须 fail-closed（502 固定中文），不得回落「放行」；否则守卫在故障窗口静默失效。
- 巡检输入缺列 / `relation_role` 非法值 → 脚本必须 exit 2 并报列名，不得默认归类。
- `RequireOwner()` 现状（`OWNER||ADMIN`、0 调用点）**不得**在本单被当作既有能力引用；它的收口随 #3282。

**工具预检（light 边界）**

- 本轮只用 `gh` / `git` / `grep` / `sed` / `ls` / `wc`；未运行 `go`、`make`、全量 pre-ready。
- `plan-lint.sh` / `contract-tokens.sh` 在 accept 前本地跑通；`api-endpoint-check.sh --extract` 已核对端点。
- 证据 runner 采用 #3046 契约（token 只来自本合同表）；实现前先跑 `bash scripts/contract-tokens.sh --plan docs/evidence/3255/plan.md --checklist` 照抄 token。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 `owner` 的表示 | 不新增 `owner` 业务角色返回值、不新增 `owner` 功能角色模板；`owner ⊃ admin` 由「OWNER 继承 admin businessRole」实现，owner-only 语义由谓词 / `RequireOwner` 承载 | architect | 本计划 accept | 新增 `owner` 返回值 → 前端菜单/`GetVisibleOrgIDs`/`RequireSysPermOrRole` 全按 admin 值判定的面断链（越权或掉权） |
| D-2 网点 OWNER → `site_admin` | `GetBusinessRole` 在商户分支后、`ADMIN` 分支前插入 `role == "OWNER" → site_admin`；`deriveByRelation` 同步按 level 派生 | architect | 本计划 accept | 保持 `site_member` → 网点 OWNER 权限低于其管理员，`owner ⊃ admin` 直接不成立 |
| D-3 守卫失败语义 | IAM 关系查询失败 → `502/50200` + 固定中文；**fail-closed** | architect | 本计划 accept | 静默放行 → IAM 故障窗口内网点管理员可改删负责人（守卫失效） |
| D-4 不动关系角色白名单 | `backend/services/role_templates.go`（`IAMRelationRoles`/`ToIAMRole`）**本单不改** | architect | 本计划 accept | 同批改白名单与 #3257（`status:accepted`）冲突，产生两份白名单口径 |
| D-5 owner 判定唯一权威 | 目标是否 OWNER = IAM `GetUserRelations` 在本组织的 `role == "OWNER"`；不引入本地 owner 列、不复用 `sites.manager_id` | architect | 本计划 accept | 复用 `manager_id` → 把网点管理员误判为负责人；新增列 → 与 #3256 `owner_user_id` 双写漂移 |
| D-6 网点 OWNER 生产行数为 0 | R2 正向分支由 fixture 证明，生产 precondition 暂为 0（加盟店建店关闭）；登记为已知 RISK，随 #3282 解除 | architect | 本计划 accept | 当作「不可达死代码」直接 REJECT → 守卫延后到加盟店开放后才落地，窗口内无保护 |
| D-7 短路判据 | 目标本地行非 `site_admin` → 直接放行（零 IAM 查询），依据 `owner ⇒ admin` 不变量 | architect | 本计划 accept | 每次都查 IAM → 普通成员改角色的延迟与 IAM 依赖面扩大 |
| D-8 检查器未知标签 | `status:todo` 未登记 → 按 WARN 记录（D-8） | architect | 本计划 accept | 静默忽略 → 检查集不透明 |
| D-9 网点级转让另立 | 正文第 4 条拆为 #3282（`Dependencies: #3256`）；本单不注册网点转让端点（路径 `sites/:id/transfer-ownership`，见 #3282） | architect | 本计划 accept | 现在实现 → 加盟店建店关闭（`franchise` 恒 400）导致端点无对象 + 负责人指针与 #3256 冲突（实现即返工） |
| D-10 巡检计数口径 | `OWNER_ROWS` 只计**商户级** OWNER；平台组织计 `PLATFORM_OWNER_ROWS`；网点级计 `SITE_OWNER_ROWS`；合规 = `functional_roles` 含 `merchant_admin` | architect | 本计划 accept | 平台组织并入商户桶 → `OWNER_ROWS=4` 与正文验收 `=3` 矛盾；不合格行不列出 → 掩盖存量缺陷 |
| D-11 语义权威 | `target_semantics`：矩阵以 #3255 目标规则为准；`## 现状核对` 仅作现状描述 | architect | 本计划 accept | 混用历史基线与目标口径 → `E_SEMANTICS_AUTHORITY` |

## Out of Scope

- **网点级负责人转让**（路径 `sites/:id/transfer-ownership`，本单不注册）、`RequireOwner()` 收口接线 → **#3282**（`Dependencies: #3256`；加盟店建店当前恒 `400/40002`，负责人指针 `owner_user_id` 零命中）。
- 加盟店建店 / 经营模式（`direct|franchise` 建店分叉）→ 父单 #3256。
- 关系角色白名单收口（`repair_technician` 等 5 行存量）→ #3257。
- 平台组织 OWNER 的语义（本单只保证不报错、单列统计）→ 随对账器口径单处理（#3255 正文已声明）。
- 商户侧 owner 改/删守卫的码值与文案调整（现为 400/40002、403/40303）→ 不夹带；本单只保证不退化（R6）。
- 前端「负责人」徽标 / 入口 / 菜单 → 前端另立（本单零前端改动）。
- 全量 `go test ./...`（子任务边界，由批次 gate 承担；本单只用 `-run` 定向用例）。

## G0 Golden Acceptance

| 记录 | fixture | entry | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 既有 `seedOwnershipFixture2546`（owner/admin/staff 三成员 + `merchants.admin_uid`）+ fake IAM | `POST /api/merchants/:id/transfer-ownership`（`bash scripts/verify-3255.sh r1`） | `docs/evidence/3255/R1-transfer-invariant.txt` | 6 个 `TRANSFER_*` token 取期望值；拒绝分支 IAM 调用计数 = 0、`admin_uid` 未变；成功分支指针切到目标 | 去掉 admin 前置校验 → `TRANSFER_TARGET_NOT_ADMIN_STATUS=200`、`TRANSFER_TARGET_NOT_ADMIN_IAM=1` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| G0-R2 | 网点 fixture（`sites` + `site_members` 目标行 `site_admin`/`site_member` 两种）+ fake IAM 关系（同组织 `role=OWNER` / `role=ADMIN`） | `PUT`/`DELETE /api/sites/:id/members/:uid`（`bash scripts/verify-3255.sh r2`） | `docs/evidence/3255/R2-site-owner-guard.txt` | 9 个 `SITE_*` token；OWNER 目标 403 + 固定中文 + IAM 写 0 + 本地行不变；非 admin 目标不触发 IAM 关系查询 | 守卫放到 IAM 调用之后 → `SITE_UPDATE_OWNER_IAM_WRITES=1`；去掉短路 → `SITE_OWNER_LOOKUP_SKIPPED_FOR_NON_ADMIN=0` | 同上 |
| G0-R3 | 三组 JWT claim：`role=OWNER` + {site org / franchise org / merchant root org}；`DeriveRoles` 三组 level×OWNER | `GetBusinessRole` / `DeriveRoles`（`bash scripts/verify-3255.sh r3`） | `docs/evidence/3255/R3-owner-admin-derive.txt` | 6 个 `OWNER_*`/`DERIVE_*` token；三类组织的 admin 继承关系成立 | 回退 D4 插入点 → `OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=0`；回退 D5 → `DERIVE_OWNER_SITE_SITE_ADMIN=0` | 同上 |
| G0-R4 | `docs/evidence/3255/owners-fixture.tsv` 4 行（2 合规商户 OWNER、1 条缺 `merchant_admin`、1 条平台组织 OWNER） | `bash scripts/owner-compliance-report.sh --fixture <tsv> --report`（经 `bash scripts/verify-3255.sh r4`） | `docs/evidence/3255/R4-owner-inventory.txt` | 7 个 `OWNER_*`/`ADMIN_*`/`PLATFORM_*`/`NON_COMPLIANT_*`/`READONLY`/`DB_WRITES` token；不合格行逐行列出 | 把不合格行判为合规 → `ADMIN_COMPLIANT=3`；平台组织并入商户桶 → `OWNER_ROWS=4` | 同上 |
| G0-R5 | 当前 HEAD 的 `docs/spec/permissions.md` + `docs/spec/api/api.md` | `bash scripts/verify-3255.sh r5` | `docs/evidence/3255/R5-docs.txt` | 4 个 `DOC_*` token；`owner ⊃ admin`、403 文案、转让目标前提三段同时命中 | 删除「目标必须已是管理员」段 → `DOC_TRANSFER_TARGET_ADMIN=0` | 同上 |
| G0-R6 | 既有商户 owner 守卫 fixture（owner 目标）+ 普通网点成员 fixture | 四条既有路由（`bash scripts/verify-3255.sh r6`） | `docs/evidence/3255/R6-regression.txt` | 4 个状态 token；商户侧码值不退化、普通成员操作仍 200 | 副作用漂移到商户守卫（改角色变 403）→ `MERCHANT_OWNER_UPDATE_STATUS=403` | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3255.sh r1 > docs/evidence/3255/R1-transfer-invariant.txt 2>&1` | `docs/evidence/3255/R1-transfer-invariant.txt` | exit 0；首行 provenance；`TRANSFER_TARGET_NOT_ADMIN_STATUS=400`、`TRANSFER_TARGET_NOT_ADMIN_CODE=40002`、`TRANSFER_TARGET_NOT_ADMIN_IAM=0`、`TRANSFER_TARGET_NOT_ADMIN_LOCAL_UNCHANGED=1`、`TRANSFER_TARGET_ADMIN_STATUS=200`、`TRANSFER_TARGET_ADMIN_OWNER_MOVED=1`；末行 `RESULT: PASS` | 上述 6 个 token 取所列值 | 去掉 admin 前置校验 → `TRANSFER_TARGET_NOT_ADMIN_STATUS=200` 且 `TRANSFER_TARGET_NOT_ADMIN_IAM=1` | dev |
| R2 | `bash scripts/verify-3255.sh r2 > docs/evidence/3255/R2-site-owner-guard.txt 2>&1` | `docs/evidence/3255/R2-site-owner-guard.txt` | exit 0；首行 provenance；`SITE_UPDATE_OWNER_STATUS=403`、`SITE_UPDATE_OWNER_CODE=40303`、`SITE_UPDATE_OWNER_MSG_OK=1`、`SITE_UPDATE_OWNER_IAM_WRITES=0`、`SITE_UPDATE_OWNER_LOCAL_UNCHANGED=1`、`SITE_REMOVE_OWNER_STATUS=403`、`SITE_REMOVE_OWNER_IAM_UNBIND=0`、`SITE_REMOVE_OWNER_LOCAL_UNCHANGED=1`、`SITE_OWNER_LOOKUP_SKIPPED_FOR_NON_ADMIN=1`；末行 `RESULT: PASS` | 上述 9 个 token 取所列值 | 守卫移到 IAM 写之后 → `SITE_UPDATE_OWNER_IAM_WRITES=1`；去掉 admin 短路 → `SITE_OWNER_LOOKUP_SKIPPED_FOR_NON_ADMIN=0` | dev |
| R3 | `bash scripts/verify-3255.sh r3 > docs/evidence/3255/R3-owner-admin-derive.txt 2>&1` | `docs/evidence/3255/R3-owner-admin-derive.txt` | exit 0；首行 provenance；`OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=1`、`OWNER_MERCHANT_BUSINESS_ROLE_MERCHANT_ADMIN=1`、`OWNER_IS_ADMIN_SUBSET=1`、`DERIVE_OWNER_SITE_SITE_ADMIN=1`、`DERIVE_OWNER_FRANCHISE_SITE_ADMIN=1`、`DERIVE_OWNER_MERCHANT_MERCHANT_ADMIN=1`；末行 `RESULT: PASS` | 上述 6 个 token 取所列值 | 回退 `GetBusinessRole` 插入点 → `OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=0`；回退 `deriveByRelation` → `DERIVE_OWNER_SITE_SITE_ADMIN=0` | dev |
| R4 | `bash scripts/verify-3255.sh r4 > docs/evidence/3255/R4-owner-inventory.txt 2>&1` | `docs/evidence/3255/R4-owner-inventory.txt` | exit 0；首行 provenance；`OWNER_ROWS=3`、`ADMIN_COMPLIANT=2`、`ADMIN_NON_COMPLIANT=1`、`PLATFORM_OWNER_ROWS=1`、`NON_COMPLIANT_LISTED=1`、`READONLY=1`、`DB_WRITES=0`；末行 `RESULT: PASS` | 上述 7 个 token 取所列值 | 把缺 `merchant_admin` 的行判合规 → `ADMIN_COMPLIANT=3`；平台组织并入商户桶 → `OWNER_ROWS=4` | dev |
| R5 | `bash scripts/verify-3255.sh r5 > docs/evidence/3255/R5-docs.txt 2>&1` | `docs/evidence/3255/R5-docs.txt` | exit 0；首行 provenance；`DOC_OWNER_IMPLIES_ADMIN=1`、`DOC_OWNER_GUARD_403=1`、`DOC_TRANSFER_TARGET_ADMIN=1`、`DOC_SITE_OWNER_MSG=1`；末行 `RESULT: PASS` | 上述 4 个 token 取所列值 | 删除「目标必须已是商户管理员」段 → `DOC_TRANSFER_TARGET_ADMIN=0` | dev |
| R6 | `bash scripts/verify-3255.sh r6 > docs/evidence/3255/R6-regression.txt 2>&1` | `docs/evidence/3255/R6-regression.txt` | exit 0；首行 provenance；`MERCHANT_OWNER_UPDATE_STATUS=400`、`MERCHANT_OWNER_REMOVE_STATUS=403`、`SITE_PLAIN_UPDATE_STATUS=200`、`SITE_PLAIN_REMOVE_STATUS=200`；末行 `RESULT: PASS` | 上述 4 个 token 取所列值 | 商户守卫漂移为 403 → `MERCHANT_OWNER_UPDATE_STATUS=403`；普通成员被误拦 → `SITE_PLAIN_UPDATE_STATUS=403` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3255/R1-transfer-invariant.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3255/R2-site-owner-guard.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3255/R3-owner-admin-derive.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3255/R4-owner-inventory.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3255/R5-docs.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3255/R6-regression.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 被翻转的既有断言（语义变更，强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/middleware/business_role_2687_test.go:61` | `P_OWNER_SITE`（`tenant=merchantOrg, org=siteOrg, role=OWNER`）→ `BusinessRoleSiteMember` | → `BusinessRoleSiteAdmin` | #3255 目标规则 1/2：`owner ⊃ admin`；网点级 OWNER 不得低于其管理员（D-2 / R3） |
| `backend/handlers/merchant_endpoint_missing_2706_test.go:69` | 转让目标 = `f.staffID`（`merchant_staff`），断言 transport 404 → `500/50015` | 目标改 `f.adminID`（`merchant_admin`），断言不变 | 新前置校验会把 `merchant_staff` 提前拒成 `400/40002`，用例目的（IAM 缺路由诊断）无法达成（D3 / R1） |
| `backend/handlers/merchant_endpoint_missing_2706_test.go:175` | 转让目标 = `f.staffID`，断言业务 404 → `404/40400` | 目标改 `f.adminID`，断言不变 | 同上 |
| `backend/handlers/merchant_ownership_2546_test.go:830`（断言在 `:845-846`） | 目标 = `f.staffID`（`merchant_staff`），断言本地同步失败时 `staff.Role == "merchant_staff"` | 目标改 `f.adminID`；`ROLE_UNCHANGED` 断言改为 `merchant_admin` | 该用例的目的是「IAM 已转让但本地事务失败必须 500 且回滚」；`merchant_staff` 目标在新不变量下连 IAM 都不会调用（D3 / R1） |
| `backend/handlers/merchant_member.go:985-1000`（生产断言，非测试） | 目标只需是同商户 active 成员即可被提升为 OWNER（本地事后 `role → merchant_admin`） | 目标必须**已是** `merchant_admin`，否则 `400/40002` | `owner ⇒ admin` 不变量（#3255 目标规则 2；D3 / R1） |

其余既有用例（`merchant_owner_entry_2546_test.go:115`、`merchant_error_sanitize_2592_test.go:202/223`、`member_role_iam_fail_2461_test.go:349/383`）转让目标均为 `merchant_admin`，在新不变量下保持通过，不动。

## Dependencies

none

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/permissions.md` | §1 有「组织角色 vs 功能角色」表（`:36-42`），但**没有** `owner ⊃ admin` 的继承口径、没有 target 侧 owner 守卫、没有转让前置条件 | ① 新增小节「Owner 与 Admin 分层（#3255）」：IAM 权限位 `OWNER ⊃ ADMIN`；`GetBusinessRole` 把网点/加盟级 OWNER 继承为 `site_admin`、商户级为 `merchant_admin`；不新增 `owner` 返回值/功能角色模板；② 网点成员改/删端点行追加「目标为组织 OWNER → `403/40303` + `该成员是本组织负责人，请先完成负责人移交`（target 侧判定，落在 handler，路由层 `RequireRole` 管 caller）」；③ §5.3 商户转让行追加「目标必须已是 `merchant_admin`（`owner ⇒ admin` 不变量），否则 `400/40002`」 | 文档与实现必须同口径；`owner ⊃ admin` 是新产品规则，现有矩阵未覆盖 |
| `docs/spec/api/api.md` | §商户转让（`POST /api/merchants/:id/transfer-ownership`）只写 IAM 转让，未写目标前提；网点成员端点未写 owner 保护 | ① 商户转让端点追加注：目标**必须已是** `merchant_admin`（`owner ⇒ admin`），否则 `400/40002`「目标用户必须已是商户管理员」，拒绝路径 0 IAM 调用；② 网点成员 `PUT`/`DELETE` 追加注：目标为组织负责人时 `403/40303` + 中文移交提示；③ 标注网点级转让端点另立 #3282（未上线） | 客户端与联调需要可预期的错误码与前提 |

### Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| owner 判定收口（新增） | `backend/handlers/owner_guard.go` |
| 网点改/删守卫 | `backend/handlers/site_member.go` |
| 商户转让不变量 | `backend/handlers/merchant_member.go` |
| `owner ⊃ admin` 继承 | `backend/middleware/iam.go` |
| 镜像派生按级别 | `backend/services/role_derive.go` |
| 只读巡检脚本（新增） | `scripts/owner-compliance-report.sh` |
| 证据 runner（新增） | `scripts/verify-3255.sh` |
| 新增测试 | `backend/handlers/site_member_owner_guard_3255_test.go`、`backend/handlers/merchant_owner_invariant_3255_test.go`、`backend/middleware/business_role_owner_3255_test.go`、`backend/services/role_derive_owner_3255_test.go` |
| 既有测试（断言翻转） | `backend/middleware/business_role_2687_test.go`、`backend/handlers/merchant_endpoint_missing_2706_test.go`、`backend/handlers/merchant_ownership_2546_test.go` |
| 文档 | `docs/spec/permissions.md`、`docs/spec/api/api.md` |
| 巡检输入 fixture | `docs/evidence/3255/owners-fixture.tsv` |
| 计划 | `docs/evidence/3255/plan.md` |
| 证据 | `docs/evidence/3255/R1-transfer-invariant.txt`、`docs/evidence/3255/R2-site-owner-guard.txt`、`docs/evidence/3255/R3-owner-admin-derive.txt`、`docs/evidence/3255/R4-owner-inventory.txt`、`docs/evidence/3255/R5-docs.txt`、`docs/evidence/3255/R6-regression.txt` |
| 证据元数据 | `docs/evidence/3255/evidence.json` |
| gate 报告 | `docs/evidence/3255/pre-ready-3255.json` |

### Workload

- Size: L
- Basis: 5 个生产文件（1 新增）+ 2 个脚本（均新增）+ 4 个新测试文件 + 3 个既有测试翻转 + 2 个核心文档 + 6 条证据行；无 migration、无新增端点、无跨仓代码依赖（#3282 已拆出）
- Confidence: medium

*Model: deepseek/flash*

