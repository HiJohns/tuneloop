## Accepted Plan (Rev 2)

Issue: #3255 — feat(role): Owner 与 Admin 拆分（owner ⊃ admin）+ 改删守卫 + 网点级负责人转让
Checks-Index: v1

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo" --files "backend/handlers/site_member.go,backend/handlers/merchant_member.go,backend/handlers/owner_guard.go,backend/middleware/iam.go,backend/services/role_derive.go,scripts/owner-compliance-report.sh,scripts/verify-3255.sh,docs/spec/permissions.md,docs/spec/api/api.md,docs/evidence/3255/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（baseline 三项齐全）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`：该标签未登记在 `prompts/checks/index.tsv`，按 D-8 记录，不改变检查集。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `awk` / `ls` / `wc`、读取 evidence/artifact，并执行 **1 条只读 `ssh cadenza … psql` 查询**（仅 `SELECT`，核对组织级别派生口径与真实存量，无 `BEGIN READ WRITE`、无 DDL/DML）；**未**运行 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。运行期证据由 `/work` 在 heavy 结点生成。

> **范围拆分（Rev 1 的架构裁定，Rev 2 不变）**：正文第 4 条「网点级（加盟店）补对应入口」**上游不可交付**，拆为 #3282（`Dependencies: #3256`，见 D-9 与 `## Out of Scope`）。本单交付：owner 判定收口、`owner ⊃ admin` 继承、网点改删守卫、`owner ⇒ admin` 写入不变量、存量 OWNER 只读巡检、文档。

## Rev 2 变更摘要（Round 1 Audit 修复）

> 来源：`## Round 1 Audit — REJECTED`（Bug 1–6）+ `## Investigation Packet`（`root_cause: plan_gap`，option A）。Rev 2 只修正**合同/证据面**与由合同驱动的实现缺陷，不扩张功能范围。

| 缺陷 | 根因 | Rev 2 处置（本计划的落点） |
|---|---|---|
| Bug 1（Critical）`--dsn` 读不了真实库：`organizations.type` 全空 + `IFS=$'\t' read` 折叠空列 → exit 2；`functional_roles::text`（`["merchant_admin"]`）经 `tr ',' ' '` 分词 → 合规行恒判不合格 | 实现未按真实数据形态 | D6 重写：级别由 `is_primary` / `parent_id` 派生（**禁用** `organizations.type`）；`functional_roles` 由 `jsonb_array_elements_text` 输出、shell 侧再做 JSON 归一；行解析改 `awk -F'\t'` + 非空白分隔符（空中间列不塌缩）。R4 增加静态反证 token（`TYPE_COLUMN_USED=0`、`JSONB_ELEMENTS_SQL=1`、`IFS_TAB_READ_USED=0`） |
| Bug 2（Critical）R4 期望值与真实存量不符；fixture 中 `tuneloop-pilot` 预生产不存在（为凑出「1 条不合格」手写） | 输入未核对（正文「3 条全部商户级」被当事实） | R4 改为**真实只读 DB 通道**，期望值按真实快照校正为 `OWNER_ROWS=2 / ADMIN_COMPLIANT=2 / ADMIN_NON_COMPLIANT=0 / PLATFORM_OWNER_ROWS=1 / SITE_OWNER_ROWS=0`（D-12、D-14）；fixture 只作**分类器负例**（`NEG_LEGACY_*`），不得替代存量巡检 |
| Bug 3（Medium）`--report` 与 D6「连库只读」语义不一致（空转 flag） | 模式语义漂移 | D6 写死：`--report` = **明细输出修饰**（默认 on），模式唯一来源是 `--fixture` / `--dsn` / `--prerelease`；三者皆无 → exit 2（usage） |
| Bug 4（Medium）负例只是绿色值重述，无缺陷版实测 | 验收未覆盖 | D-13：每行 rN 在同一个 artifact 内附**缺陷版实测段**（`docs/evidence/3255/negatives/R<n>.patch` + 独立 worktree 回退后真实运行），token 统一加 `NEG_` 前缀防止与绿色值冲突；`evidence.json.negative_result` 只允许写实测值 |
| Bug 5（Medium）`merchant_ownership_2546_test.go:848` 翻转后退化为恒真（目标转让前已是 `merchant_admin`） | 测试保真 | D-15：删除恒真 `ROLE_UNCHANGED`，改用「事务内先写 `merchants.admin_uid` → promote 失败必须回滚」的真实回滚判据 `ROLLBACK_ADMIN_UID_UNCHANGED`，并加注入命中计数 `PROMOTE_ATTEMPTED_AT_LEAST_ONE`；negative 用 `R6.patch`（吞掉 promote 错误）实测 `NEG_ROLLBACK_ADMIN_UID_UNCHANGED=0` |
| Bug 6（Low）`NON_COMPLIANT_LISTED` 硬编码 1 | 实现缺陷 | D6：由实际 `NON_COMPLIANT_ROW=` 行数与 `NON_COMPLIANT_ROWS` 推导（无不合格行 → `1` 且 `NON_COMPLIANT_ROWS=0`；漏行 → `0`） |
| gate 证据面缺口：P5/P20 均 N/A，P4 只有 3 个包的 `-run` 定向用例，无 `go build ./...` / 编译冒烟 | 未按 #2651 单 Issue 口径登记 | 新增 `### Gate`：P4 必须包含 `go build ./...` + `go test ./... -run '^$'` + 各行定向 `-run`；`--no-full-gate` 仍保留但 Work Summary 必须写明「全量回归由 develop 波次/批次 gate 承担」 |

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
| **真实存量 OWNER（Rev 2 校正，只读查询）** | 预生产 `beaconiam_pre_snapshot`（2026-12-10）：`user_org_relations` active `role='OWNER'` 共 **3** 行 —— `cadenza`（商户级，`["merchant_admin"]`）、`卡丹萨`（商户级，`["merchant_admin"]`）、`tuneloop`（平台根，`is_primary=true`，`["namespace_admin"]`） | 按 D-10 口径：`OWNER_ROWS=2`、`ADMIN_COMPLIANT=2`、`ADMIN_NON_COMPLIANT=0`、`PLATFORM_OWNER_ROWS=1`、`SITE_OWNER_ROWS=0`。正文「3 条，全部在商户级」为 `historical_baseline`（D-12） |
| **真实库数据形态** | `organizations.type` 预生产 **17/18 为空**（`复验中转-1126` 唯一有值）；`organizations.is_primary=true` 唯一定位平台根（`tuneloop`）；`parent_id` 为空 = 商户根、非空 = 网点子树；`user_org_relations.functional_roles` 是 `jsonb`（`::text` 形态 `["merchant_admin"]`） | 级别**不得**取 `organizations.type`；合规判定**不得**用 `::text` + 逗号分词（Bug 1 根因） |
| 关系角色白名单另有他单 | `backend/services/role_templates.go:123-160`（`IAMRelationRoles` / `ToIAMRole`） | #3257（`status:accepted`）改白名单；本单**不动**该文件（D-4） |

## 变更设计

### D1 owner 判定收口（`backend/handlers/owner_guard.go`，已实现，Rev 2 不变）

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

### D2 网点改/删接线（`backend/handlers/site_member.go`，已实现，Rev 2 不变）

1. `UpdateMemberRole`：在 `hasSiteAccess` 与角色归一化之后、**任何 IAM 调用之前**插入 `guardSiteOwnerTarget(...)`；命中 → 直接 `return`（0 IAM 写、0 本地写）。
2. `RemoveMember`：在 `hasSiteAccess` 之后、`UnbindUserFromOrganizationWithToken` 之前插入同一守卫。
3. 命中响应固定为 `403 / 40303` + `该成员是本组织负责人，请先完成负责人移交`（正文验收口径）。
4. `AddMember` 不加该守卫：新增成员不可能已是本组织 OWNER（本地无行 + `isOwnerRoleRequest` 已在成员写入路径拦截 OWNER 业务码）。

### D3 商户转让 `owner ⇒ admin` 不变量（`backend/handlers/merchant_member.go`，已实现，Rev 2 不变）

在 `transferMerchantOwnership` 的目标成员查询（`:985-1000`）之后、IAM `TransferOwnershipWithToken` 之前：

1. `merchant_members.role` ≠ `merchant_admin`（该表无 `roles` 列，见 `backend/models/models.go:1167-1177`）→ `400 / 40002` + `目标用户必须已是商户管理员`。
2. 拒绝路径：**0 次 IAM 调用、本地 0 写入**（`admin_uid` 不变）。
3. 既有 owner 守卫（改角色 400 / 移除 403 + 指针判定）保持原码值与文案不变（`docs/spec/permissions.md` §5.3 已登记）。

### D4 `owner ⊃ admin` 继承（`backend/middleware/iam.go`，已实现，Rev 2 不变）

在 `GetBusinessRole` 的商户分支（`:662-664`）之后、`role == "ADMIN"`（`:666`）之前插入：

```go
// #3255：网点/加盟级 OWNER 是 admin 的超集（owner ⊃ admin），不得落到 site_member。
if role == "OWNER" {
    return BusinessRoleSiteAdmin
}
```

- 商户级 OWNER 不变（仍 `merchant_admin`）；`tid == ""` / `NAMESPACE_ADMIN` / 平台组织分支均在其前，不受影响。
- 不新增 `owner` 业务角色返回值：会打断 `owner ⊃ admin` 的继承面（前端菜单、数据面 `GetVisibleOrgIDs`、`RequireSysPermOrRole` 全部按 admin 值判定）。owner-only 语义由 `IsOrgOwner`/`RequireOwner` 谓词承载（D-9）。

### D5 镜像派生按级别（`backend/services/role_derive.go`，已实现，Rev 2 不变）

`deriveByRelation` 的 `IAMRoleOwner` 分支改为：

```go
case IAMRoleOwner:
    if level == OrgLevelSite || level == OrgLevelFranchise {
        return RoleSiteAdmin
    }
    return RoleMerchantAdmin // merchant / namespace 保持现状（平台组织 OWNER 语义见 Out of Scope）
```

### D6 存量 OWNER 只读巡检（`scripts/owner-compliance-report.sh`，Rev 2 重写 DB 通道）

**模式（唯一来源，三者选一；`--report` 不再是模式）**

| 模式 | 语义 |
|---|---|
| `--fixture <tsv>` | 离线分类器（确定性；只用于负例/单测，**不得**替代存量巡检） |
| `--dsn <conninfo>` | 直连 IAM 库，只读事务（`BEGIN TRANSACTION READ ONLY; … COMMIT;`） |
| `--prerelease` | 经 `ssh ${OWNER_AUDIT_SSH_HOST:-cadenza}` → `docker exec <container> psql` 读预生产 IAM 库；库名取 `/opt/tuneloop-pre/apps/beaconiam/.env` 的 `BEACONIAM_DB`，用户 `beaconiam_user`，容器名由 `docker ps` 现查（不硬编码） |

- `--report` = **明细输出修饰（默认 on）**：控制是否打印 `NON_COMPLIANT_ROW=` 行。与上述三者任一配合；单独使用 → exit 2 + usage（Bug 3 的语义漂移在此写死）。
- **级别派生（禁止 `organizations.type`）**：`is_primary=true` → `platform`；`parent_id IS NULL` → `merchant`；`parent_id IS NOT NULL` → `site`。由 SQL 直接输出该列（`CASE WHEN … END`）。
- **合规判定（禁止 `::text` + 逗号分词）**：SQL 侧用 `COALESCE(array_to_string(ARRAY(SELECT jsonb_array_elements_text(r.functional_roles)), ','), '')` 输出干净列表；shell 侧再做一次 JSON 归一（去 `[`/`]`/`"`）后按逗号/空格精确匹配 `merchant_admin`。
- **行解析（禁止 `IFS=$'\t' read`）**：`psql -F $'\t'` 输出后由 `awk -F'\t'` 切列（单个非空白分隔符，空中间列不塌缩），再以非空白分隔符喂给分类器；列数 ≠ 5 或枚举非法 → exit 2 并打印真实列数与列值（不得误报 `missing column`）。
- **输出 token**：`OWNER_ROWS`（仅商户级）、`ADMIN_COMPLIANT`、`ADMIN_NON_COMPLIANT`、`PLATFORM_OWNER_ROWS`、`SITE_OWNER_ROWS`、`NON_COMPLIANT_ROWS`（实际不合格行数）、`NON_COMPLIANT_LISTED`（由实际 `NON_COMPLIANT_ROW=` 行数 == `NON_COMPLIANT_ROWS` 推导：相等 → 1，漏行 → 0；`NON_COMPLIANT_ROWS=0` → 1）、`ROWS_READ`（读到的 OWNER 关系总数）、`READONLY=1`、`DB_WRITES=0`。
- 数据 shape 坏输入（缺列、非法 `relation_role`、`functional_roles` 非法 JSON 形态）→ exit 2，不默认归类。
- 无 `--apply`，无任何写语句；DB 通道额外 `SET default_transaction_read_only = on`。
- **静态反证 token（实现侧，r4 直接对脚本源码断言）**：`TYPE_COLUMN_USED` = `grep -c 'o\.type' scripts/owner-compliance-report.sh` 的取值（必须 0）；`JSONB_ELEMENTS_SQL` = 源码同时出现 `jsonb_array_elements_text`（或 `functional_roles ?`）时取 1；`IFS_TAB_READ_USED` = `grep -c "IFS=\\$'\\\\t'" scripts/owner-compliance-report.sh` 的取值（必须 0）。注释里提到这些名字不计入匹配。
- **fixture 的定位（Rev 2）**：`docs/evidence/3255/owners-fixture.tsv` 改为 **DB 同形输入**（3 行商户级 OWNER：2 行 `["merchant_admin"]` jsonb 形态、1 行仅 `["site_admin"]`），仅用于(a) 新分类器的 jsonb 归一正例、(b) legacy 脚本的缺陷复现；**不得**替代真实存量巡检。r4 同时跑 `--fixture`（token 加 `FIXTURE_` 前缀）与真实库通道。

### D7 证据 runner（`scripts/verify-3255.sh`，Rev 2 增补）

- 子命令 `r1`–`r6` + `selfcheck`；`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3255`、末行 `verify_lib_finish 3255`（#3046 对账）；后端命令经 `~/.config/opencode/scripts/heavy-run.sh`；只用 `go test <pkg> -run <regex>` 定向用例（P20 边界，禁止全量）。
- **每个 `rN` 同时产出绿色段与缺陷版段（同一 artifact）**：绿色段在 fix 提交上跑断言；缺陷版段把 `docs/evidence/3255/negatives/R<n>.patch` 应用到 `tmp/wt-3255-neg-<n>`（detached worktree @ HEAD），跑同一组定向用例/脚本，抽取 token 并统一加 `NEG_` 前缀（R4 的 legacy 段加 `NEG_LEGACY_` 前缀），随后删除 worktree。patch 失败 / 无法应用 → exit 2（不得伪造）。
- `r4`：优先 `--dsn "${OWNER_AUDIT_DSN:-}"`，否则 `--prerelease`；两者都不可用 → exit 2（**不产出 PASS**）。同一 artifact 内含三段：真实库绿色段、fixture 分类器段（token 加 `FIXTURE_` 前缀 + `FIXTURE_DETAIL_LINES` 由实际 `NON_COMPLIANT_ROW=` 行数计）、legacy 缺陷段（token 加 `NEG_LEGACY_` 前缀）。
- 新增测试统一「先 log token、后断言」（`t.Logf` 移到断言之前），保证缺陷版运行时也能产出缺陷 token。
- `evidence.json.negative_result` 只写**实测**缺陷 token；未实测项必须显式写「未实测 + 理由」。

### D8 检查器未知标签登记

`status:todo` 未在 `prompts/checks/index.tsv` 登记 → 记录 `WARN:CHECK_UNKNOWN_TAG`，不改变检查集（同 #3260 D-13）。

### D9 拆分裁定：网点级转让另立 #3282

正文第 4 条在加盟店建店开放（`franchise` 当前恒 `400/40002`）与网点负责人指针（`owner_user_id` 零命中）确定之前**无可操作对象**，实现即返工 → 拆为 #3282（`Dependencies: #3256`），本单只交付守卫与不变量地基。`RequireOwner()` 从 `OWNER||ADMIN` 收口为真 owner-only 的动作随 #3282（那里才有 owner-only 路由可接线）。

### D10 事务回滚断言（`backend/handlers/merchant_ownership_2546_test.go`，Rev 2 修正）

`TestTransferOwnershipLocalSyncFailure_2546` 的目标已是 `merchant_admin`（不变量要求），原 `ROLE_UNCHANGED` 断言恒真。改为：

1. 注入 callback 内累加命中计数 → `PROMOTE_ATTEMPTED_AT_LEAST_ONE`（命中 ≥1 → 1，否则 0），证明 promote 语句确实在事务里执行过。
2. 事务内先写 `merchants.admin_uid`，promote 失败必须整体回滚 → 断言响应后 `merchant.AdminUID == f.ownerID` → `ROLLBACK_ADMIN_UID_UNCHANGED`（这是**唯一**能区分「回滚 / 不回滚」的量；不回滚时该值必然等于 `adminID`）。
3. 删除恒真 `ROLE_UNCHANGED` 断言（保留 `merchant_admin` 作为夹具有效性前置 `require`，不计作回滚证据）。
4. 保留 `500/50000` 与固定文案断言。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 商户转让前置 `owner ⇒ admin`：目标非 `merchant_admin` → 400/40002 且 IAM 0 次、本地 0 写；目标 `merchant_admin` → 200 且所有人指针切换；**缺陷版**（`R1.patch` 去掉前置校验）实测放行 | `backend/handlers/merchant_member.go`、`backend/handlers/owner_guard.go` | `POST /api/merchants/:id/transfer-ownership`；`bash scripts/verify-3255.sh r1` | 目标 = `merchant_staff` / `merchant_admin`；缺陷版同输入 | linux（一次性测试库 + fake IAM） | `TRANSFER_TARGET_NOT_ADMIN_STATUS=400`、`TRANSFER_TARGET_NOT_ADMIN_CODE=40002`、`TRANSFER_TARGET_NOT_ADMIN_IAM=0`、`TRANSFER_TARGET_NOT_ADMIN_LOCAL_UNCHANGED=1`、`TRANSFER_TARGET_ADMIN_STATUS=200`、`TRANSFER_TARGET_ADMIN_OWNER_MOVED=1`、`NEG_TRANSFER_TARGET_NOT_ADMIN_STATUS=200`、`NEG_TRANSFER_TARGET_NOT_ADMIN_IAM=1`，末行 `RESULT: PASS` | `docs/evidence/3255/R1-transfer-invariant.txt` |
| R2 网点改/删目标守卫：目标为本组织 OWNER → 403/40303 + 中文，IAM 0 写、本地 0 改；非 admin 目标零 IAM 查询；**缺陷版**（`R2.patch` 守卫恒 true）实测 200 + IAM 写 1 | `backend/handlers/site_member.go`、`backend/handlers/owner_guard.go` | `PUT /api/sites/:id/members/:uid`、`DELETE /api/sites/:id/members/:uid`；`bash scripts/verify-3255.sh r2` | 目标关系角色 = OWNER / 非 OWNER；目标本地角色 = `site_admin` / `site_member` | linux（一次性测试库 + fake IAM） | `SITE_UPDATE_OWNER_STATUS=403`、`SITE_UPDATE_OWNER_CODE=40303`、`SITE_UPDATE_OWNER_MSG_OK=1`、`SITE_UPDATE_OWNER_IAM_WRITES=0`、`SITE_UPDATE_OWNER_LOCAL_UNCHANGED=1`、`SITE_REMOVE_OWNER_STATUS=403`、`SITE_REMOVE_OWNER_IAM_UNBIND=0`、`SITE_REMOVE_OWNER_LOCAL_UNCHANGED=1`、`SITE_OWNER_LOOKUP_SKIPPED_FOR_NON_ADMIN=1`、`NEG_SITE_UPDATE_OWNER_STATUS=200`、`NEG_SITE_UPDATE_OWNER_IAM_WRITES=1`，末行 `RESULT: PASS` | `docs/evidence/3255/R2-site-owner-guard.txt` |
| R3 `owner ⊃ admin` 继承：网点/加盟级 OWNER → `site_admin`；商户级 OWNER 仍 `merchant_admin`；镜像派生按级别；**缺陷版**（`R3.patch` 回退两处插入）实测继承断裂 | `backend/middleware/iam.go`、`backend/services/role_derive.go` | `GetBusinessRole` / `DeriveRoles`（`bash scripts/verify-3255.sh r3`） | JWT `role=OWNER` × {支行网点, 加盟组织, 商户根组织} | linux | `OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=1`、`OWNER_MERCHANT_BUSINESS_ROLE_MERCHANT_ADMIN=1`、`OWNER_IS_ADMIN_SUBSET=1`、`DERIVE_OWNER_SITE_SITE_ADMIN=1`、`DERIVE_OWNER_FRANCHISE_SITE_ADMIN=1`、`DERIVE_OWNER_MERCHANT_MERCHANT_ADMIN=1`、`NEG_OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=0`、`NEG_DERIVE_OWNER_SITE_SITE_ADMIN=0`，末行 `RESULT: PASS` | `docs/evidence/3255/R3-owner-admin-derive.txt` |
| R4 存量 OWNER **真实只读 DB 巡检**：预生产 IAM 库（`beaconiam_pre_snapshot`）的 3 条 active OWNER 按 `is_primary`/`parent_id` 分级、商户级全部合规、平台单列、零写；分类器在 DB 同形 fixture（jsonb 形态 + 1 条缺 `merchant_admin`）上判对；**缺陷版**（Rev 1 legacy 脚本）实测空列塌缩 exit 2 + jsonb 分词致合规行判不合格 | `scripts/owner-compliance-report.sh` | `bash scripts/verify-3255.sh r4`（`--dsn "$OWNER_AUDIT_DSN"` 或 `--prerelease`） | 真实预生产快照（2026-12-10）：2 商户 OWNER + 1 平台 OWNER；fixture 3 商户行（2 合规 / 1 不合格） | linux（SSH 只读 + `BEGIN TRANSACTION READ ONLY`） | `OWNER_ROWS=2`、`ADMIN_COMPLIANT=2`、`ADMIN_NON_COMPLIANT=0`、`PLATFORM_OWNER_ROWS=1`、`SITE_OWNER_ROWS=0`、`NON_COMPLIANT_ROWS=0`、`NON_COMPLIANT_LISTED=1`、`ROWS_READ=3`、`READONLY=1`、`DB_WRITES=0`、`FIXTURE_OWNER_ROWS=3`、`FIXTURE_ADMIN_COMPLIANT=2`、`FIXTURE_ADMIN_NON_COMPLIANT=1`、`FIXTURE_NON_COMPLIANT_ROWS=1`、`FIXTURE_NON_COMPLIANT_LISTED=1`、`FIXTURE_DETAIL_LINES=1`、`TYPE_COLUMN_USED=0`、`JSONB_ELEMENTS_SQL=1`、`IFS_TAB_READ_USED=0`、`NEG_LEGACY_EMPTY_LEVEL_EXIT=2`、`NEG_LEGACY_JSONB_ADMIN_COMPLIANT=0`，末行 `RESULT: PASS` | `docs/evidence/3255/R4-owner-inventory.txt` |
| R5 文档与实现一致：`owner ⊃ admin` 口径、网点改删 403 文案、商户转让目标 admin 前提；**缺陷版**（`R5.patch` 删除前置条件段）实测 `NEG_DOC_TRANSFER_TARGET_ADMIN=0` | `docs/spec/permissions.md`、`docs/spec/api/api.md` | `bash scripts/verify-3255.sh r5` | 仓库静态文本 | linux | `DOC_OWNER_IMPLIES_ADMIN=1`、`DOC_OWNER_GUARD_403=1`、`DOC_TRANSFER_TARGET_ADMIN=1`、`DOC_SITE_OWNER_MSG=1`、`NEG_DOC_TRANSFER_TARGET_ADMIN=0`，末行 `RESULT: PASS` | `docs/evidence/3255/R5-docs.txt` |
| R6 回归 + 回滚判据：既有商户 owner 改/删码值不变；普通网点成员改/删仍 200；本地同步失败必须**真回滚**（`admin_uid` 不变 + promote 命中计数）；**缺陷版**（`R6.patch` 吞掉 promote 错误）实测 `NEG_ROLLBACK_ADMIN_UID_UNCHANGED=0` 且 `NEG_PROMOTE_FAIL_STATUS=200` | `backend/handlers/merchant_member.go`、`backend/handlers/site_member.go`、`backend/handlers/merchant_ownership_2546_test.go` | `PUT /api/admin/merchants/:id/members/:uid`、`DELETE /api/admin/merchants/:id/members/:uid`、`PUT /api/sites/:id/members/:uid`、`DELETE /api/sites/:id/members/:uid`、`POST /api/merchants/:id/transfer-ownership`；`bash scripts/verify-3255.sh r6` | 目标 = 商户 OWNER；目标 = 普通网点成员；注入 `merchant_members` UPDATE 失败 | linux（一次性测试库） | `MERCHANT_OWNER_UPDATE_STATUS=400`、`MERCHANT_OWNER_REMOVE_STATUS=403`、`SITE_PLAIN_UPDATE_STATUS=200`、`SITE_PLAIN_REMOVE_STATUS=200`、`ROLLBACK_ADMIN_UID_UNCHANGED=1`、`PROMOTE_ATTEMPTED_AT_LEAST_ONE=1`、`PROMOTE_FAIL_STATUS=500`、`PROMOTE_FAIL_CODE=50000`、`NEG_ROLLBACK_ADMIN_UID_UNCHANGED=0`、`NEG_PROMOTE_FAIL_STATUS=200`，末行 `RESULT: PASS` | `docs/evidence/3255/R6-regression.txt` |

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
| **真实存量与级别信号**（Rev 2） | 预生产 `beaconiam_pre_snapshot` 只读查询（2026-12-10）：`user_org_relations`（`role` varchar、`functional_roles` jsonb）+ `organizations`（`is_primary`、`parent_id`；`type` 17/18 空） | 真实 3 行 OWNER：2 商户 + 1 平台；级别只能由 `is_primary` / `parent_id` 派生（D-12 / D-14） |
| 存量巡检输出契约 | #3255 正文验收写「3 条 OWNER、合规 2 或 3」（平台组织单独归类） | 该数字为 `historical_baseline`（正文把平台组织算进商户级）；本单 `target_semantics` = D-10 商户桶（2 条）+ 平台单列（1 条），见 D-12 |

**差异核对与损坏输入拒绝**

- `owner_user_id` 在文档存在、代码零命中 → 本单**不引入**本地 owner 列（D-5），owner 判定一律走 IAM 关系。
- `sites.manager_id` 语义 = 网点管理员（`backend/handlers/site.go:601`），**不是** OWNER → 本单不把它当 owner 指针（D-5 / #3260 D-1 一致）。
- 网点级 OWNER 生产行数 = 0（加盟店建店关闭）→ R2 的正向分支只能由 fixture 证明，属**数据前提**而非死代码；登记为 D-6 的 RISK 说明。
- IAM 不可达时守卫必须 fail-closed（502 固定中文），不得回落「放行」；否则守卫在故障窗口静默失效。
- 巡检输入缺列 / `relation_role` 非法值 / `functional_roles` 非法形态 → 脚本必须 exit 2 并报真实列序，不得默认归类（Rev 1 的 `missing column 'role'` 误报即此类）。
- 真实库级别信号缺失（`organizations.type` 全空）**不得**降级为「默认商户」：`is_primary`/`parent_id` 均不可判定时该行必须计入非合规明细，而不是静默归类。
- R4 的 DB 通道必须有可用的只读连接（`OWNER_AUDIT_DSN` 或 `ssh cadenza`）；不可用 → exit 2，**不得**用 fixture 冒充存量巡检（Round 1 Bug 2）。
- `RequireOwner()` 现状（`OWNER||ADMIN`、0 调用点）**不得**在本单被当作既有能力引用；它的收口随 #3282。

**工具预检（light 边界）**

- 本轮只用 `gh` / `git` / `grep` / `sed` / `awk` / `ls` / `wc`、读取 evidence/artifact，并执行 **1 条只读 `ssh cadenza … psql` 查询**（`SELECT o.name, o.type, o.is_primary, parent.name, n.name FROM organizations …`；无写语句、无事务写、无 DDL）。未运行 `go`、`npm`、`make`、全量 pre-ready，未创建 worktree。
- `plan-lint.sh` / `contract-tokens.sh --lint-plan` 在 accept 前本地跑通；`api-endpoint-check.sh --extract` 已核对端点。
- 证据 runner 采用 #3046 契约（token 只来自本合同表）；实现前先跑 `bash scripts/contract-tokens.sh --plan docs/evidence/3255/plan.md --checklist` 照抄 token。
- 缺陷版段使用 `git worktree add --detach tmp/wt-3255-neg-<n> HEAD` + `git apply docs/evidence/3255/negatives/R<n>.patch` + `git worktree remove --force`；该 worktree 只是证据内部临时产物，不作为 Issue worktree（不受 `worktree-create.sh` 布局约束），结束后立即删除。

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
| D-10 巡检计数口径 | `OWNER_ROWS` 只计**商户级** OWNER；平台组织计 `PLATFORM_OWNER_ROWS`；网点级计 `SITE_OWNER_ROWS`；合规 = `functional_roles` 含 `merchant_admin` | architect | 本计划 accept | 平台组织并入商户桶 → 与正文验收数字矛盾；不合格行不列出 → 掩盖存量缺陷 |
| D-11 语义权威 | `target_semantics`：矩阵以 #3255 **目标规则** + D-12 计数口径为准；`## 现状核对` 的 `historical_baseline` 行仅作现状描述，不据此判红 | architect | 本计划 accept | 混用历史基线与目标口径 → `E_SEMANTICS_AUTHORITY` |
| D-12 R4 计数权威（Rev 2） | `target_semantics` = D-10 商户级桶 + 平台单列；**真实快照** `OWNER_ROWS=2 / ADMIN_COMPLIANT=2 / ADMIN_NON_COMPLIANT=0 / PLATFORM_OWNER_ROWS=1 / SITE_OWNER_ROWS=0 / ROWS_READ=3`；正文的「3 条商户级」标为 `historical_baseline`（其中 1 条实为平台组织） | architect | 本计划 accept | 沿用正文数字 → 与真实存量矛盾（Round 1 Bug 2 Critical）；审计再次按正文数字判红 |
| D-13 负例红绿（Rev 2） | 每条 `rN` 在同一 artifact 内附缺陷版实测段：`docs/evidence/3255/negatives/R<n>.patch`（R4 用 `git log --reverse` 取首个引入脚本的提交）+ 临时 worktree 运行；缺陷 token 一律 `NEG_` 前缀（R4 legacy 用 `NEG_LEGACY_` 前缀） | architect | 本计划 accept | 只重述绿色值 → Round 1 Bug 4 复现；同一 artifact 用同名 token 会触发 `VALUE_MISMATCH` |
| D-14 R4 快照时点（Rev 2） | 期望值取自 2026-12-10 预生产快照（3 条 active OWNER）；artifact 记录 `QUERY_AT`。若巡检时真实存量漂移（新增/移除 OWNER），`RESULT: FAIL` 并回 Architect 修订，不得就地改断言 | architect | 本计划 accept | 实时数据漂移被当作实现缺陷 → 误返工；或用 fixture 冒充掩盖漂移 |
| D-15 回滚判据（Rev 2） | `ROLLBACK_ADMIN_UID_UNCHANGED`（事务内先写 `admin_uid`，promote 失败必须回滚）+ `PROMOTE_ATTEMPTED_AT_LEAST_ONE`（注入命中）；删除恒真 `ROLE_UNCHANGED` | architect | 本计划 accept | 保留恒真断言 → Round 1 Bug 5 复现（`ROLE_UNCHANGED=1` 不检测回滚） |
| D-16 R4 DB 通道来源（Rev 2） | `OWNER_AUDIT_DSN` 优先；否则 `--prerelease`（`ssh ${OWNER_AUDIT_SSH_HOST:-cadenza}` → `docker exec` → `psql`，`BEGIN TRANSACTION READ ONLY`）；凭据不入库 | architect | 本计划 accept | 在脚本里写死生产密码 → 泄漏；无通道时用 fixture 冒充 → Bug 2 复现 |

## Out of Scope

- **网点级负责人转让**（路径 `sites/:id/transfer-ownership`，本单不注册）、`RequireOwner()` 收口接线 → **#3282**（`Dependencies: #3256`；加盟店建店当前恒 `400/40002`，负责人指针 `owner_user_id` 零命中）。
- 加盟店建店 / 经营模式（`direct|franchise` 建店分叉）→ 父单 #3256。
- 关系角色白名单收口（`repair_technician` 等 5 行存量）→ #3257。
- 平台组织 OWNER 的语义（本单只保证不报错、单列统计）→ 随对账器口径单处理（#3255 正文已声明）。
- 商户侧 owner 改/删守卫的码值与文案调整（现为 400/40002、403/40303）→ 不夹带；本单只保证不退化（R6）。
- 前端「负责人」徽标 / 入口 / 菜单 → 前端另立（本单零前端改动）。
- 全量 `go test ./...`（#2651：本单 P4 只跑 `go build ./...` + 编译冒烟 `go test ./... -run '^$'` + 各行 `-run` 定向用例；全量回归由 develop 波次/批次 gate 承担）。
- 预生产/生产数据修复、OWNER 关系变更（运维动作）→ 本单只读巡检，不做任何写操作。

## G0 Golden Acceptance

| 记录 | fixture | entry | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 既有 `seedOwnershipFixture2546`（owner/admin/staff 三成员 + `merchants.admin_uid`）+ fake IAM；缺陷版同一 fixture | `POST /api/merchants/:id/transfer-ownership`（`bash scripts/verify-3255.sh r1`） | `docs/evidence/3255/R1-transfer-invariant.txt` | 6 个 `TRANSFER_*` token 取期望值；拒绝分支 IAM 调用计数 = 0、`admin_uid` 未变；成功分支指针切到目标；缺陷段 2 个 `NEG_TRANSFER_*` token 取缺陷值 | `R1.patch` 去掉 `merchantMemberIsAdmin` 前置校验 → 实测 `NEG_TRANSFER_TARGET_NOT_ADMIN_STATUS=200`、`NEG_TRANSFER_TARGET_NOT_ADMIN_IAM=1` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| G0-R2 | 网点 fixture（`sites` + `site_members` 目标行 `site_admin`/`site_member` 两种）+ fake IAM 关系（同组织 `role=OWNER` / `role=ADMIN`）；缺陷版同一 fixture | `PUT`/`DELETE /api/sites/:id/members/:uid`（`bash scripts/verify-3255.sh r2`） | `docs/evidence/3255/R2-site-owner-guard.txt` | 9 个 `SITE_*` token；OWNER 目标 403 + 固定中文 + IAM 写 0 + 本地行不变；非 admin 目标不触发 IAM 关系查询；缺陷段 2 个 `NEG_SITE_*` token | `R2.patch`（`guardSiteOwnerTarget` 恒 true）→ 实测 `NEG_SITE_UPDATE_OWNER_STATUS=200`、`NEG_SITE_UPDATE_OWNER_IAM_WRITES=1` | 同上 |
| G0-R3 | 三组 JWT claim：`role=OWNER` + {site org / franchise org / merchant root org}；`DeriveRoles` 三组 level×OWNER；缺陷版同一输入 | `GetBusinessRole` / `DeriveRoles`（`bash scripts/verify-3255.sh r3`） | `docs/evidence/3255/R3-owner-admin-derive.txt` | 6 个 `OWNER_*`/`DERIVE_*` token；三类组织的 admin 继承关系成立；缺陷段 2 个 `NEG_*` token = 0 | `R3.patch` 回退 `iam.go` 插入点与 `deriveByRelation` → 实测 `NEG_OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=0`、`NEG_DERIVE_OWNER_SITE_SITE_ADMIN=0` | 同上 |
| G0-R4 | 真实预生产 IAM 库（`beaconiam_pre_snapshot`）只读；分类器 fixture = `docs/evidence/3255/owners-fixture.tsv`（3 商户行，jsonb 形态，2 合规 / 1 仅 `site_admin`）；缺陷版 = Rev 1 legacy 脚本 + DB 同形 TSV（空 `org_level` 列 + `["merchant_admin"]`） | `bash scripts/owner-compliance-report.sh --dsn "$OWNER_AUDIT_DSN" --report` 或 `--prerelease --report`（经 `bash scripts/verify-3255.sh r4`） | `docs/evidence/3255/R4-owner-inventory.txt` | 10 个真实库巡检 token 取真实快照值（`OWNER_ROWS=2` … `ROWS_READ=3`）；6 个 `FIXTURE_*` 分类器 token；3 个静态反证 token（`TYPE_COLUMN_USED=0`、`JSONB_ELEMENTS_SQL=1`、`IFS_TAB_READ_USED=0`）；缺陷段 2 个 `NEG_LEGACY_*` token | legacy 脚本在 DB 同形输入上实测：`NEG_LEGACY_EMPTY_LEVEL_EXIT=2`（空列塌缩）、`NEG_LEGACY_JSONB_ADMIN_COMPLIANT=0`（jsonb 分词恒不匹配） | 同上 |
| G0-R5 | 当前 HEAD 的 `docs/spec/permissions.md` + `docs/spec/api/api.md`；缺陷版删掉转让前置段 | `bash scripts/verify-3255.sh r5` | `docs/evidence/3255/R5-docs.txt` | 4 个 `DOC_*` token 全 1；缺陷段 `NEG_DOC_TRANSFER_TARGET_ADMIN=0` | `R5.patch` 删除「目标必须已是 `merchant_admin`」段 → 实测 `NEG_DOC_TRANSFER_TARGET_ADMIN=0` | 同上 |
| G0-R6 | 既有商户 owner 守卫 fixture（owner 目标）+ 普通网点成员 fixture + 注入 `merchant_members` UPDATE 失败的事务 fixture；缺陷版吞掉 promote 错误 | 四条既有路由 + `POST /api/merchants/:id/transfer-ownership`（`bash scripts/verify-3255.sh r6`） | `docs/evidence/3255/R6-regression.txt` | 8 个 token：商户码值不退化、普通成员 200、`ROLLBACK_ADMIN_UID_UNCHANGED=1`、`PROMOTE_ATTEMPTED_AT_LEAST_ONE=1`、`PROMOTE_FAIL_STATUS=500`/`CODE=50000`；缺陷段 `NEG_ROLLBACK_ADMIN_UID_UNCHANGED=0`、`NEG_PROMOTE_FAIL_STATUS=200` | `R6.patch` 吞掉 promote 错误 → 事务不回滚，实测 `NEG_ROLLBACK_ADMIN_UID_UNCHANGED=0`、`NEG_PROMOTE_FAIL_STATUS=200` | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3255.sh r1 > docs/evidence/3255/R1-transfer-invariant.txt 2>&1` | `docs/evidence/3255/R1-transfer-invariant.txt` | exit 0；首行 provenance；`TRANSFER_TARGET_NOT_ADMIN_STATUS=400`、`TRANSFER_TARGET_NOT_ADMIN_CODE=40002`、`TRANSFER_TARGET_NOT_ADMIN_IAM=0`、`TRANSFER_TARGET_NOT_ADMIN_LOCAL_UNCHANGED=1`、`TRANSFER_TARGET_ADMIN_STATUS=200`、`TRANSFER_TARGET_ADMIN_OWNER_MOVED=1`、`NEG_TRANSFER_TARGET_NOT_ADMIN_STATUS=200`、`NEG_TRANSFER_TARGET_NOT_ADMIN_IAM=1`；末行 `RESULT: PASS` | 上述 8 个 token 取所列值 | 缺陷版 `docs/evidence/3255/negatives/R1.patch`（去掉 admin 前置校验）实测 `NEG_TRANSFER_TARGET_NOT_ADMIN_STATUS=200` 且 `NEG_TRANSFER_TARGET_NOT_ADMIN_IAM=1` | dev |
| R2 | `bash scripts/verify-3255.sh r2 > docs/evidence/3255/R2-site-owner-guard.txt 2>&1` | `docs/evidence/3255/R2-site-owner-guard.txt` | exit 0；首行 provenance；`SITE_UPDATE_OWNER_STATUS=403`、`SITE_UPDATE_OWNER_CODE=40303`、`SITE_UPDATE_OWNER_MSG_OK=1`、`SITE_UPDATE_OWNER_IAM_WRITES=0`、`SITE_UPDATE_OWNER_LOCAL_UNCHANGED=1`、`SITE_REMOVE_OWNER_STATUS=403`、`SITE_REMOVE_OWNER_IAM_UNBIND=0`、`SITE_REMOVE_OWNER_LOCAL_UNCHANGED=1`、`SITE_OWNER_LOOKUP_SKIPPED_FOR_NON_ADMIN=1`、`NEG_SITE_UPDATE_OWNER_STATUS=200`、`NEG_SITE_UPDATE_OWNER_IAM_WRITES=1`；末行 `RESULT: PASS` | 上述 11 个 token 取所列值 | 缺陷版 `docs/evidence/3255/negatives/R2.patch`（守卫恒 true）实测 `NEG_SITE_UPDATE_OWNER_STATUS=200` 且 `NEG_SITE_UPDATE_OWNER_IAM_WRITES=1` | dev |
| R3 | `bash scripts/verify-3255.sh r3 > docs/evidence/3255/R3-owner-admin-derive.txt 2>&1` | `docs/evidence/3255/R3-owner-admin-derive.txt` | exit 0；首行 provenance；`OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=1`、`OWNER_MERCHANT_BUSINESS_ROLE_MERCHANT_ADMIN=1`、`OWNER_IS_ADMIN_SUBSET=1`、`DERIVE_OWNER_SITE_SITE_ADMIN=1`、`DERIVE_OWNER_FRANCHISE_SITE_ADMIN=1`、`DERIVE_OWNER_MERCHANT_MERCHANT_ADMIN=1`、`NEG_OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=0`、`NEG_DERIVE_OWNER_SITE_SITE_ADMIN=0`；末行 `RESULT: PASS` | 上述 8 个 token 取所列值 | 缺陷版 `docs/evidence/3255/negatives/R3.patch`（回退两处插入）实测 `NEG_OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=0` 且 `NEG_DERIVE_OWNER_SITE_SITE_ADMIN=0` | dev |
| R4 | `bash scripts/verify-3255.sh r4 > docs/evidence/3255/R4-owner-inventory.txt 2>&1` | `docs/evidence/3255/R4-owner-inventory.txt` | exit 0；首行 provenance；`OWNER_ROWS=2`、`ADMIN_COMPLIANT=2`、`ADMIN_NON_COMPLIANT=0`、`PLATFORM_OWNER_ROWS=1`、`SITE_OWNER_ROWS=0`、`NON_COMPLIANT_ROWS=0`、`NON_COMPLIANT_LISTED=1`、`ROWS_READ=3`、`READONLY=1`、`DB_WRITES=0`、`FIXTURE_OWNER_ROWS=3`、`FIXTURE_ADMIN_COMPLIANT=2`、`FIXTURE_ADMIN_NON_COMPLIANT=1`、`FIXTURE_NON_COMPLIANT_ROWS=1`、`FIXTURE_NON_COMPLIANT_LISTED=1`、`FIXTURE_DETAIL_LINES=1`、`TYPE_COLUMN_USED=0`、`JSONB_ELEMENTS_SQL=1`、`IFS_TAB_READ_USED=0`、`NEG_LEGACY_EMPTY_LEVEL_EXIT=2`、`NEG_LEGACY_JSONB_ADMIN_COMPLIANT=0`；末行 `RESULT: PASS` | 上述 21 个 token 取所列值 | Rev 1 legacy 脚本在 DB 同形输入（空 `org_level` + `["merchant_admin"]`）上实测 `NEG_LEGACY_EMPTY_LEVEL_EXIT=2` 且 `NEG_LEGACY_JSONB_ADMIN_COMPLIANT=0`；fixture 分类器正例见 `FIXTURE_*` token | dev |
| R5 | `bash scripts/verify-3255.sh r5 > docs/evidence/3255/R5-docs.txt 2>&1` | `docs/evidence/3255/R5-docs.txt` | exit 0；首行 provenance；`DOC_OWNER_IMPLIES_ADMIN=1`、`DOC_OWNER_GUARD_403=1`、`DOC_TRANSFER_TARGET_ADMIN=1`、`DOC_SITE_OWNER_MSG=1`、`NEG_DOC_TRANSFER_TARGET_ADMIN=0`；末行 `RESULT: PASS` | 上述 5 个 token 取所列值 | 缺陷版 `docs/evidence/3255/negatives/R5.patch`（删除转让前置段）实测 `NEG_DOC_TRANSFER_TARGET_ADMIN=0` | dev |
| R6 | `bash scripts/verify-3255.sh r6 > docs/evidence/3255/R6-regression.txt 2>&1` | `docs/evidence/3255/R6-regression.txt` | exit 0；首行 provenance；`MERCHANT_OWNER_UPDATE_STATUS=400`、`MERCHANT_OWNER_REMOVE_STATUS=403`、`SITE_PLAIN_UPDATE_STATUS=200`、`SITE_PLAIN_REMOVE_STATUS=200`、`ROLLBACK_ADMIN_UID_UNCHANGED=1`、`PROMOTE_ATTEMPTED_AT_LEAST_ONE=1`、`PROMOTE_FAIL_STATUS=500`、`PROMOTE_FAIL_CODE=50000`、`NEG_ROLLBACK_ADMIN_UID_UNCHANGED=0`、`NEG_PROMOTE_FAIL_STATUS=200`；末行 `RESULT: PASS` | 上述 10 个 token 取所列值 | 缺陷版 `docs/evidence/3255/negatives/R6.patch`（吞掉 promote 错误）实测 `NEG_ROLLBACK_ADMIN_UID_UNCHANGED=0` 且 `NEG_PROMOTE_FAIL_STATUS=200` | dev |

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
| `backend/handlers/merchant_ownership_2546_test.go:830`（断言在 `:845-846`） | 目标 = `f.staffID`（`merchant_staff`），断言本地同步失败时 `staff.Role == "merchant_staff"` | 目标改 `f.adminID`；**删除恒真 `ROLE_UNCHANGED`**，改断言 `ROLLBACK_ADMIN_UID_UNCHANGED=1` + `PROMOTE_ATTEMPTED_AT_LEAST_ONE=1`（D-15 / R6） | 该用例的目的是「IAM 已转让但本地事务失败必须 500 且回滚」；目标已是 `merchant_admin` 时原 `ROLE_UNCHANGED` 恒真（Round 1 Bug 5） |
| `backend/handlers/merchant_member.go:985-1000`（生产断言，非测试） | 目标只需是同商户 active 成员即可被提升为 OWNER（本地事后 `role → merchant_admin`） | 目标必须**已是** `merchant_admin`，否则 `400/40002` | `owner ⇒ admin` 不变量（#3255 目标规则 2；D3 / R1） |

其余既有用例（`merchant_owner_entry_2546_test.go:115`、`merchant_error_sanitize_2592_test.go:202/223`、`member_role_iam_fail_2461_test.go:349/383`）转让目标均为 `merchant_admin`，在新不变量下保持通过，不动。

## Dependencies

none

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/permissions.md` | §1 有「组织角色 vs 功能角色」表（`:36-42`），但**没有** `owner ⊃ admin` 的继承口径、没有 target 侧 owner 守卫、没有转让前置条件 | ① 新增小节「Owner 与 Admin 分层（#3255）」：IAM 权限位 `OWNER ⊃ ADMIN`；`GetBusinessRole` 把网点/加盟级 OWNER 继承为 `site_admin`、商户级为 `merchant_admin`；不新增 `owner` 返回值/功能角色模板；② 网点成员改/删端点行追加「目标为组织 OWNER → `403/40303` + `该成员是本组织负责人，请先完成负责人移交`（target 侧判定，落在 handler，路由层 `RequireRole` 管 caller）」；③ §5.3 商户转让行追加「目标必须已是 `merchant_admin`（`owner ⇒ admin` 不变量），否则 `400/40002`」 | 文档与实现必须同口径；`owner ⊃ admin` 是新产品规则，现有矩阵未覆盖 |
| `docs/spec/api/api.md` | §商户转让（`POST /api/merchants/:id/transfer-ownership`）只写 IAM 转让，未写目标前提；网点成员端点未写 owner 保护 | ① 商户转让端点追加注：目标**必须已是** `merchant_admin`（`owner ⇒ admin`），否则 `400/40002`「目标用户必须已是商户管理员」，拒绝路径 0 IAM 调用；② 网点成员 `PUT`/`DELETE` 追加注：目标为组织负责人时 `403/40303` + 中文移交提示；③ 标注网点级转让端点另立 #3282（未上线） | 客户端与联调需要可预期的错误码与前提 |

### Gate

- gate 命令：`~/.config/opencode/scripts/pre-ready-check.sh 3255 --summary-file tmp/pre-ready-3255-summary.md --changed-files tmp/pre-ready-3255-changed.txt --evidence-file docs/evidence/3255/evidence.json --report docs/evidence/3255/pre-ready-3255.json --no-full-gate --affected-cmd 'go build ./...' --affected-cmd "go test ./... -run '^$' -count=1" --affected-cmd "go test ./handlers -run '^(TestTransferOwnershipTargetMustBeAdmin3255|TestMerchantOwnerGuardRegression3255|TestSitePlainMemberUnaffected3255|TestTransferOwnershipLocalSyncFailure_2546)$' -count=1" --affected-cmd "go test ./middleware -run '^(TestOwnerImpliesAdmin3255|TestBusinessRole.*)$' -count=1" --affected-cmd "go test ./services -run '^TestDeriveRolesOwnerByLevel3255$' -count=1"`
- P4 必须同时留下：`go build ./...`（全仓编译）+ `go test ./... -run '^$' -count=1`（编译冒烟，不跑用例）+ 上述各行定向 `-run`；`pre-ready-3255.json` 的 P4 detail 必须能逐条看到。
- `--no-full-gate` 保留，Work Summary 必须写明理由：「#2651 单 Issue 口径：全量 `go test ./...` 由 develop 波次/批次 gate 承担，本单 P4 已含全仓 `go build ./...` 与编译冒烟」。P20 不应命中全量痕迹（所有行均带 `-run`）。
- `--fix-commit <fix sha>` 必须登记，P13 校验 fix 与 evidence 提交都在远端 `origin/issue-3255`。

### Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| owner 判定收口（新增） | `backend/handlers/owner_guard.go` |
| 网点改/删守卫 | `backend/handlers/site_member.go` |
| 商户转让不变量 | `backend/handlers/merchant_member.go` |
| `owner ⊃ admin` 继承 | `backend/middleware/iam.go` |
| 镜像派生按级别 | `backend/services/role_derive.go` |
| 只读巡检脚本（重写 DB 通道） | `scripts/owner-compliance-report.sh` |
| 证据 runner（增补缺陷版段 + 真实库 r4） | `scripts/verify-3255.sh` |
| 新增测试（token 先 log 后断言） | `backend/handlers/site_member_owner_guard_3255_test.go`、`backend/handlers/merchant_owner_invariant_3255_test.go`、`backend/middleware/business_role_owner_3255_test.go`、`backend/services/role_derive_owner_3255_test.go` |
| 既有测试（断言翻转 / 回滚判据） | `backend/middleware/business_role_2687_test.go`、`backend/handlers/merchant_endpoint_missing_2706_test.go`、`backend/handlers/merchant_ownership_2546_test.go` |
| 文档 | `docs/spec/permissions.md`、`docs/spec/api/api.md` |
| 巡检输入 fixture（DB 同形分类器负例，不替代存量巡检） | `docs/evidence/3255/owners-fixture.tsv` |
| 缺陷版补丁 | `docs/evidence/3255/negatives/R1.patch`、`docs/evidence/3255/negatives/R2.patch`、`docs/evidence/3255/negatives/R3.patch`、`docs/evidence/3255/negatives/R5.patch`、`docs/evidence/3255/negatives/R6.patch`、`docs/evidence/3255/negatives/README.md` |
| 计划 | `docs/evidence/3255/plan.md` |
| 证据 | `docs/evidence/3255/R1-transfer-invariant.txt`、`docs/evidence/3255/R2-site-owner-guard.txt`、`docs/evidence/3255/R3-owner-admin-derive.txt`、`docs/evidence/3255/R4-owner-inventory.txt`、`docs/evidence/3255/R5-docs.txt`、`docs/evidence/3255/R6-regression.txt` |
| 证据元数据 | `docs/evidence/3255/evidence.json` |
| gate 报告 | `docs/evidence/3255/pre-ready-3255.json` |

### Workload

- Size: L
- Basis: 5 个生产文件（1 新增）+ 2 个脚本（巡检脚本 DB 通道重写、runner 增补红绿段）+ 4 个新测试文件（token 顺序调整）+ 3 个既有测试翻转/回滚判据 + 5 个缺陷版补丁 + 2 个核心文档 + 6 条证据行（每条含绿色段与缺陷版段）；无 migration、无新增端点、无跨仓代码依赖（#3282 已拆出）
- Confidence: medium

*Model: deepseek/flash*

