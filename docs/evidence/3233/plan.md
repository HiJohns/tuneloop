## Accepted Plan (Rev 3)

Issue: #3233 — [Sub-task of #3231] 跨商户身份禁止：写侧唯一谓词、读侧 tenant 过滤、只读巡检
Checks-Index: v1

Tags: code:go

> **Rev 3 变更摘要（plan_gap 补计划，#3233 comment #7）**：Rev 2 的 S2（读侧 `tenant_id` 作用域）缺了
> **`resolveOperatorSiteMemberships` 的调用方接线**：`AssessmentHandler.SubmitAssessment` 传的是
> `h.db`（无请求上下文），S2 生效后该调用点依 D3 fail-closed 得到空集，评估/定损主分支不再写操作者网点。
> Rev 3 的新增项（**不改任何语义判定**，只补接线与证据）：
>
> 1. **W7 接线点（生产侧）**：`backend/handlers/assessment.go:132` 改为
>    `resolveOperatorSiteID(h.db.WithContext(c.Request.Context()), …)`，同分支的
>    `resolveSiteIDByOrg` 复用同一带 ctx 的句柄（§2 D3「调用方接线」）。
> 2. **D3 补 `dbContext(db)` 定义**：Rev 2 引用了 `dbContext(db)` 但未定义；Rev 3 明确契约
>    （`db.Statement.Context` → 无则 `context.Background()`；不得据空上下文猜身份）。
> 3. **§3 新增 F4/F5**（`TestResolveOperatorSiteID`、`TestSubmitAssessment2532_*`）：不是放宽语义，
>    而是既有用例以裸 `*gorm.DB` 直调 S2 辅助函数，必须注入**租户上下文**；断言值全部不变。
> 4. **新增证据行 R11**（10 → 11 行）：`assessment.go` 是 S2 的真实生产调用方，子任务审计只跑定向
>    用例、不会顺带验证它，因此「主分支仍写操作者网点 / 回落分支仍走 order 站点」必须有独立可判定产物。
> 5. **Files 新增** `backend/handlers/assessment.go`、`backend/handlers/repair_site_1889_test.go`、
>    `backend/handlers/assessment_2532_test.go`、`docs/evidence/3233/R11-read-callers.txt`。
> 6. **§1 新增事实 17**：S2 生产调用方全量清点（20 处调用点，只有 `assessment.go` 缺 ctx）。
>
> §0 / D1 / D2 / D4 / D5 / D6 / D7 / D8 与 §4 的口径不变；R1–R10 的 token 与期望值不变。
>
> **实现基线说明（Rev 3 只读核对）**：`git ls-remote origin | grep 3233` 为空、comment #7 引用的
> `492fa0486` / `a4f5d29a4` 在本仓库不可达、`docs/evidence/3233/` 不存在。`/work` 起点先
> `git cat-file -e <sha>` 自证；分支若已丢失，按本计划从 `origin/develop` 全量实现（本计划自包含，
> 不依赖历史分支内容），**不得**把「分支已存在」当作前提。

> **Rev 2 变更摘要（plan_gap 补计划，#3233 comment #3）**：Rev 1 把写入身份三表的 HTTP 授予入口记为「5 条」，
> 漏了 `POST /api/merchant/sites`（`CreateSite` 的 `manager_id` 绑定，`backend/handlers/site.go:626-636`，
> 路由 `backend/main.go:508`）。Rev 2 新增 **W6** 接线点、**R10** 证据行（含同商户正例对照，防过度拦截）、
> `### Files` 的 `backend/handlers/site.go` + 新测试文件、以及 §1 事实 1 的入口计数（5 → 6）与事实 13
>（端点 6 → 7）。§0 / D1 / D3 / D4 / D5 / D7 的语义不变；实现进度（W1–W5 + S1–S3 + D4 + F1–F3 已在
> `issue-3233` 分支 `1ee88b46e` 落地）由 `/work` 按本计划继续补 W6 并**重生成 R1–R10 全部产物**。

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go" --files "backend/handlers/cross_merchant_identity.go,backend/handlers/site_member_common.go,backend/handlers/merchant_member.go,backend/handlers/staff_invite.go,backend/handlers/technician_profile.go,backend/handlers/confirmation_session.go,backend/handlers/site.go,backend/handlers/assessment.go,backend/handlers/role.go,backend/handlers/repair.go,backend/handlers/user_staff.go,backend/handlers/cross_merchant_identity_3233_test.go,backend/handlers/cross_merchant_site_create_3233_test.go,backend/handlers/membership_tenant_scope_3233_test.go,backend/handlers/repair_site_1889_test.go,backend/handlers/assessment_2532_test.go,scripts/check-cross-merchant-identities.sh,scripts/verify-3233.sh,docs/evidence/3233/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`（cap 后保留 5 个，baseline 三项齐全；Rev 3 复跑同一选择器，结果不变）。
> `WARN:CHECK_CAP` 丢弃的模块按「未选中即不读」处理；本单用内联最小步骤代替：可达性由 R2–R7 + R10 + R11 的真实路由（`POST /api/sites/:id/members` 等 7 条授予入口 + 3 个读函数 + 1 个读侧调用方）覆盖；静默吞错见 §2 D1（查询失败必须 500，禁止放行）与 Out of Scope；核心文档一致性见 §2 D5（本单不改 `docs/` 下的核心文档）。
> 本轮只读：`gh` / `git` / `grep` / `sed` / `awk` / `wc` / `ls` / 代码阅读 / 预生产只读 SQL 聚合查询 / `scripts/api-endpoint-check.sh --check` / `scripts/select-checks.sh`。**未运行** `go build` / `go test` / `make` / 全量 pre-ready，**未创建** worktree。

---

## 0. 口径重定基（父单 abort 后的权威链）

父单 #3231（维修师 = 独立「维修师组织」+ IAM 关系角色 `repair_technician`）已于 2026-12-09 由 Owner
指示 `status:abort`（#3231 comment #2），其组织拓扑契约作废；Owner 在 2026-12-10 的方案评审（#3231 comment #3 §6）
明确：在「方案 A（维修师 = 商户直属 + 功能角色）」下，本单的「写侧唯一谓词 + 读侧 `tenant_id` 过滤」**仍属真缺口**。
本子单逐条处置如下（子单正文的「契约以父单正文为准」只对下列「保留」项继续成立）：

| 本子单正文条目 | 处置 | 权威 |
|---|---|---|
| ① 写侧唯一谓词：账号在其它商户已有 active 身份 → 409 + 文案 + 审计 | **保留**。判定改为「目标商户 org 之外的 active 身份」，授予路径按方案 A 的**现行 HTTP 入口**重列（见 §1 事实 1） | 子单正文；Owner 2026-12-10 #3231 comment #3 §6「跨商户身份写侧唯一谓词与读侧 `tenant_id` 过滤 —— 真缺口」 |
| ② 授予路径：网点成员添加（含绑定已有账号）、邀请接受、IAM callback、新增维修师身份 | **保留，按原文执行** | 子单正文 |
| ③ 授予路径：换网点、回归直属 | **作废并重列**：二者是 #3236「身份动作」模型里的独立动作，随父单模型一起 abort；方案 A 下由「删除网点成员 / 添加商户直属成员」组合完成 —— 后者已由 ② 覆盖，删除侧不产生身份、无需守卫 | #3236 `status:abort`；#3258「维修师 = 商户直属」 |
| ④ 读侧补 `tenant_id` 过滤：`/site-members/me`、`resolveOperatorSiteMemberships`、`loadStaffMerchantMembership` | **保留，按原文执行** | 子单正文 |
| ⑤ 只读巡检输出：跨商户账号清单 | **保留**（默认只读报告，不做任何写库） | 子单正文 |

结论：本单交付 ①「跨商户身份」的**一个**写侧谓词（`otherMerchantIdentities`）+ 6 条现行授予入口接线、
②「成员关系读取」的**一个** tenant 作用域（`membershipScopeTenant`）+ 3 处读函数接线、③ 一个只读巡检脚本。
不新增路由、不改表结构、不改 IAM 侧。

---

## 1. 现状核对（只读，baseline `origin/main` = `e45753bd2`，Rev 2 复跑 `origin/develop` = `1b8f52316`；Rev 3 复跑 `origin/develop` = `e9ba037f1`，本单相关文件在 `HEAD` 与 `origin/develop` 之间无差异：`git diff --stat HEAD origin/develop -- backend/handlers/{assessment,repair,warehouse,role,user_staff,site}.go backend/handlers/{repair_site_1889,assessment_2532}_test.go` 为空）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 写入身份三张表（`merchant_members` / `site_members` / `technician_profiles`）的**现行 HTTP 授予入口**共 **6** 条：`POST /api/sites/:id/members`（网点成员添加，含 `user_ids` / `new_users`；中转网点加成员复用同一 `addMembersCore`）、`POST /api/admin/merchants/:id/members`（商户直属成员添加，含 `user_ids` / `new_users`）、`POST /api/user/accept-invite` + `POST /api/user/invitations/:id/accept`（邀请接受，共用一个 `bindInvitee`）、`POST /api/technician-profiles`（新增维修师身份）、`POST /api/confirmation-sessions`（+ `/:id/confirm` 会话确认，可落 `site_members` 或商户 `OWNER` 关系）、**`POST /api/merchant/sites`（建网点时把 `manager_id` 绑成该网点 `manager`，见事实 14）** | `grep -rn "models.MerchantMember{\|models.SiteMember{\|models.TechnicianProfile{" backend/handlers --include=*.go`（去掉 `_test`）→ `site_member_common.go:462`、`staff_invite.go:450/397/383`、`technician_profile.go:229`、`confirmation_session.go:570`、**`site.go:627`**、`iam_proxy.go:1362`（镜像，见事实 4）、`account_merge.go:553/597`（合并，见事实 4）；`db.Create`/`FirstOrCreate` 复核 → `iam_proxy.go:1373`、`staff_invite.go:383/397/450`、`site.go:634`、`confirmation_session.go:579`、**`site.go:627`**、`user_staff.go:583`（仅本次新建账号，见事实 3） |
| 2 | 邀请接受与 IAM callback **共用单一落库函数** `bindInvitee`（守卫放这里即可覆盖两条入口，且天然早于任何 IAM 调用） | `backend/handlers/staff_invite.go:414`；调用点 `staff_invite.go:307`（`/staff-invites/accept`）、`staff_invite.go:687`（`/user/invitations/:id/accept`）、`iam_callback.go:190`（IAM 激活回调） |
| 3 | `POST /api/users`（`CreateUser`）**不能**挂接已有账号：同租户 username/phone/email 冲突 → 40900；IAM 侧冲突 → 40910（文案「该手机号/邮箱/用户名已在平台注册…」）。因此它不是跨商户授予路径，本单不接线，只增加负例断言 | `backend/handlers/user_staff.go:262-312`（40900）、`:464` → `:3014-3044`（`respondIAMCreateConflict` → 40910） |
| 4 | `iam_proxy.ensureSiteMember` 是 IAM → 本地**镜像**路径（由 IAM 关系反推 `site_members`），不是操作者发起的授予；拦截会让本地缓存与 IAM 真值漂移，故明确不接线 | `backend/handlers/iam_proxy.go:1331-1375` |
| 5 | 网点成员添加当前只判「已是本网点成员」（幂等成功，#3152）与「是否本商户成员」（#2114 P1），**没有**跨商户判定 | `backend/handlers/site_member_common.go:368-400`（幂等）、`:400-420`（P1）、无跨商户查询 |
| 6 | 商户直属成员添加对显式 `user_id` / `user_ids` 直接进入 `usersToProcess` 并绑定，**没有**跨商户判定（同一账号可被第二个商户 `POST /api/admin/merchants/:id/members {user_id}` 挂上） | `backend/handlers/merchant_member.go:153-160`、`:401`（循环无目标租户校验） |
| 7 | 维修师档案创建只校验目标用户的 `users.tenant_id` / `users.org_id` 属于本商户；`users` 行是**单行缓存**，被后续加入改写后该校验不再等价于「无其他商户身份」 | `backend/handlers/technician_profile.go:214-219` |
| 8 | 会话确认的 `site_manager` / `site_staff` 分支直接 `FirstOrCreate` 一条 `site_members`，`merchant_admin` 分支直接把用户 bind 成商户 `OWNER` —— 同样是跨商户授予面 | `backend/handlers/confirmation_session.go:521-586` |
| 9 | 三处读函数**都没有** `tenant_id` 过滤：`GetMyRoles` 的 `roles` 并集与 `sites` 列表按 `user_id` 全量返回；`resolveOperatorSiteMemberships` 按 `user_id` 全量返回；`loadStaffMerchantMembership` 按 `user_id AND status='active'` 全量返回 | `backend/handlers/role.go:44-62`、`backend/handlers/repair.go:589-620`、`backend/handlers/user_staff.go:1296-1325` |
| 10 | 预生产实测：**恰有 1 个账号**在两个商户都持有 active 身份（`users.id=3332ac1f-…`，`林维训`，`phone=456789`，`role=repair_technician`；`site_members` = 卡丹萨西铁营 `tenant=bd6bfa4b…` + 海淀店 `tenant=bfce6c6d…`）；`merchant_members` 跨商户 0 个、`technician_profiles` 跨商户 0 个 | 预生产只读：`SELECT count(*) FROM (SELECT user_id FROM site_members GROUP BY user_id HAVING count(DISTINCT tenant_id)>1) x` → `1`；另两条同形查询 → `0` / `0` |
| 11 | 商户可共享同一平台 tenant：`merchants` 的 `卡丹萨`（`org_id=bd6bfa4b…`）与 `cadenza`（`org_id=bfce6c6d…`）都是 `tenant_id=3cfa99da…`；而 `sites.tenant_id` / `site_members.tenant_id` / `merchant_members.tenant_id` / `technician_profiles.tenant_id` 存的都是**商户 org** —— 因此「跨商户」必须以**商户 org** 为键，不能用平台 tenant | 预生产只读：`SELECT id,name,tenant_id,org_id FROM merchants`、`SELECT id,name,tenant_id,org_id FROM sites`；`backend/handlers/staff_invite.go:367-369`（`TenantID = merchant.OrgID`） |
| 12 | 既有测试把「同一账号可在两个商户各持一份成员/档案」写成期望，本单必须翻转（见 §3） | `backend/handlers/staff_invite_2405_test.go:122-141`（`TestAcceptInviteCrossMerchant_2405`）、:149-175（`TestAcceptInviteCrossTenantTechnician_2405`） |
| 13 | 端点均已注册，本单**不新增路由** | `bash scripts/api-endpoint-check.sh --check`（`POST /api/sites/:id/members`、`POST /api/admin/merchants/:id/members`、`POST /api/user/accept-invite`、`POST /api/user/invitations/:id/accept`、`POST /api/technician-profiles`、`POST /api/confirmation-sessions`、`POST /api/merchant/sites`）→ `OK=7 UNKNOWN=0 TOTAL=7` |
| 14 | **建网点时的负责人绑定是第 6 条跨商户授予面**：`POST /api/merchant/sites`（`CreateSite`）只把 `manager_id` 做 UUID 解析（`site.go:360-371`），**不校验**该账号是否已属于其它商户；用户已存在时跳过本地 `users` 创建（`site.go:524-545`，不改归属），随后 `site.go:626-636` 直接 `db.Create(&models.SiteMember{... TenantID: anchorOrgID, Role: "manager"})` → 目标账号在第二个商户拿到 active `site_members` 行；IAM 侧同时以该账号为 `AdminInfo` 建网点组织并 `AssignRoleTemplate site_admin`（`site.go:405` 之后的 `AdminInfo` 分支）。绑定失败只 `log.Printf`（`site.go:635`，不返回错误） | `backend/handlers/site.go:236`（`CreateSite`）、`:331`（`anchorOrgID = merchant.OrgID`，即目标商户 org）、`:360-371`（`manager_id` 解析）、`:377-395`（`adminInfo` 解析）、`:405`（`CreateOrganizationWithToken`）、`:626-636`（`site_members` 写入，`:634` 为 `db.Create`）；路由 `backend/main.go:508`（`ExplicitTenantScope` + `RequireSysPerm(SysPermOrganizationCreate)`） |
| 15 | 该入口的拒绝必须**早于** `CreateOrganizationWithToken`：IAM 组织先建后被拒会留下孤儿组织（现有补偿只在本地 `sites` 落库失败时触发，`compensateSiteOrg2649`，`site.go:608`） | `backend/handlers/site.go:405`（IAM 调用）早于 `:626`（成员写入）；`compensateSiteOrg2649` 仅覆盖 `db.Create(&site)` 失败分支 |
| 16 | 相邻写入点复核（一次性判定，避免下一轮再扫）：`user_staff.go:576-604`（`POST /api/users`）只对**本次新建**账号落身份行（事实 3）；`iam_proxy.go:1362-1373`（镜像）与 `account_merge.go:505-620` / `account_merge_replay.go:85-87`（合并）由 D5 显式排除；`backend/tools/merge_duplicate_accounts/main.go:272` 是运维一次性工具（非 HTTP）；`user_staff.go:1217-1246`（`performSiteTransfer` 换网点）以 `tenant_id = 操作者 tenant` 建/移行，要求用户已在同一 tenant，不产生**新商户**身份；`site.go:980` / `site_member.go:321/488/498` / `merchant_member.go:254/679/759/1064` / `role_manage.go:238` / `transit_site_admin.go:370-380` 均为读/更新/角色变更 | 逐点代码阅读（`grep -rn "db.Create(&models\.\|Table(\"site_members\")" backend/handlers --include=*.go` 后人工归类）；`user_staff.go:1088`（`performSiteTransfer` 签名带 `tenantID`） |
| 17 | **S2 生产调用方全量清点（Rev 3）**：`resolveOperatorSiteMemberships` 共 **20** 处调用点（`grep -rn` 21 行含定义行 `repair.go:620`），**只有 `assessment.go:132` 的 `resolveOperatorSiteID(h.db, …)` 拿不到请求上下文**。其余调用方的 `db` 都来自 `database.GetDB().WithContext(ctx)`（`repair.go` 6 个 handler 共 8 处、`repair_request.go` 7 个 handler 共 7 处、`quote.go:47/119`、`repair_service.go:909`、`repair_service_admin_2129.go:24`、`api.go:419/688`），或被这些带 ctx 的 `db` 派生（`instrument.go:569→582`、`:1246/1274→1250/1292`、`:1320` 的 `db.Begin()→tx`、`api.go:413 applyInstrumentListScope`、`repair_request.go:246/436 → canViewRepairRequest(ctx, db, …)`、`repair_service.go:857 siteAdminMerchantTenants`）。`warehouse.go:735/911` 的 `db` 也是 `:514+:40` / `:869+:36` 的 `WithContext(ctx)` | `grep -rn "resolveOperatorSiteMemberships(" backend --include=*.go` 逐处 `awk` 定位所在函数与 `db :=` 行；`assessment.go:132` 直用 `h.db`（`NewAssessmentHandler(database.GetDB())`，无 ctx） |

---

## 2. 变更设计

### D1 写侧唯一谓词（新增 `backend/handlers/cross_merchant_identity.go`）

```go
// crossMerchantIdentity 一条「其他商户」的 active 身份事实。
type crossMerchantIdentity struct {
    Kind         string // merchant_member / site_member / technician_profile
    MerchantOrg  string // 该身份所属商户 org（= 三张表的 tenant_id）
    MerchantName string // 展示用（merchants.name，解析不到时回落 org id）
    Role         string
}

// otherMerchantIdentities 返回 userID 在 merchantOrgs（本次授予的目标商户 org 集合）之外的
// active 身份（三表 UNION ALL）。查询失败必须上抛（调用方 500），禁止当作「没有跨商户身份」放行。
// Rev 2 注：实现取 org **集合**（同一商户的 tenant/org 历史漂移时传两个锚点），单商户入口传单元素集合。
func otherMerchantIdentities(db *gorm.DB, merchantOrgs []string, userID string) ([]crossMerchantIdentity, error)

// rejectCrossMerchantIdentity 命中即写审计 + 直接写 409 响应；未命中返回 false（调用方继续）。
func rejectCrossMerchantIdentity(c *gin.Context, db *gorm.DB, merchantOrgID, userID string) bool
```

- 判定口径：目标商户 org 为**本次授予的商户**（网点添加取 `site.TenantID`、商户成员添加取
  `merchant.OrgID`、邀请接受取 `invite.TenantID`、维修师档案取 `profileTenant`、会话确认取 `session.TenantID`、
  **建网点的负责人绑定取 `anchorOrgID` = 被创建网点所属商户 org，见事实 14/15**），
  不是调用者 JWT 的 `tid`（两者在共享平台 tenant 的商户间可能不同，见 §1 事实 11）。
- SQL：三张表各自 `user_id = ? AND tenant_id <> ? AND (status IS NULL OR status = '' OR status = 'active')`
  的 `UNION ALL`；`merchant_members.status='active'`、`technician_profiles.status='active'` 语义已有约束，
  `site_members.status` 允许空（存量行），空值按 active 处理（宁可多拦，不静默放行）。商户名单独一次
  `SELECT org_id, name FROM merchants WHERE org_id IN (…) ORDER BY created_at ASC` 解析，避免 JOIN 放大行数。
- 命中响应：`HTTP 409` + `{"code": 40904, "message": "该账号已在其他商户（<商户名>）拥有在职身份，不能同时加入本商户；请先退出其他商户，或使用独立账号", "data": {"cross_merchant": [{kind, merchant_org, merchant_name, role}]}}`（`40904` 当前未被占用）。
- 审计：命中时 `writeAuditLog(db, merchantOrgID, middleware.GetUserID(ctx), "cross_merchant_identity_rejected", "user", userID, details)`（fire-and-forget，既有口径）。**唯一允许的写入是审计行**；`merchant_members` / `site_members` / `technician_profiles` / IAM 关系零写入。
- 目标用户未知（`userID == ""`，例如 `new_users` 新建账号）→ 谓词不适用，跳过（新账号不可能有其他商户身份）。

### D2 授予路径接线（6 处，各自「早于任何 IAM 调用」拦截）

| # | 入口 | 接线点 | 目标用户来源 |
|---|---|---|---|
| W1 | `POST /api/sites/:id/members` | `addMembersCore`（`site_member_common.go`）在 `usersToProcess` 循环内、「已是本网点成员」判定**之后**、任何 `iamClient` 调用**之前**（中转网点加成员走同一函数，自动覆盖） | `userEntry["user_id"]` |
| W2 | `POST /api/admin/merchants/:id/members` | `MerchantMemberHandler.AddMember`（`merchant_member.go`）在 `usersToProcess` 循环内、绑定之前 | `userEntry["user_id"]` |
| W3 | `POST /api/user/accept-invite`、`POST /api/user/invitations/:id/accept`、IAM callback 激活 | `bindInvitee`（`staff_invite.go`）函数体最前（`#2849` 哨兵判定之后、`iamClient` 之前），返回哨兵错误 `ErrCrossMerchantIdentity` | `user.ID`，商户 org = `invite.TenantID`（空则回落 `invite.OrgID`） |
| W4 | `POST /api/technician-profiles` | `TechnicianProfileHandler.Create`（`technician_profile.go`）在既有「user is not in this merchant」校验之后、唯一性查询之前 | `body.UserID`，商户 org = `profileTenant` |
| W5 | `POST /api/confirmation-sessions/:id/confirm` | 确认执行函数 `ConfirmationSessionHandler.executeAction`（`confirmation_session.go:507`）在 `switch session.ActionType` **之前**统一判定一次，命中返回哨兵错误 `ErrCrossMerchantIdentity`；调用方 `Confirm` 在 `failSession` 之前映射为 `409 + 40904` | `session.UserID`，商户 org = `session.TenantID` |
| **W6** | **`POST /api/merchant/sites`**（建网点 + `manager_id` 负责人绑定） | `SiteHandler.CreateSite`（`site.go`）在 `manager_id` UUID 解析之后（`:360-371`）、`adminInfo` 解析与 `CreateOrganizationWithToken`（`:405`）**之前**——用 `rejectCrossMerchantIdentity(c, db, anchorOrgID, managerUUID.String())`，命中即 409 并 `return`（不建 IAM 组织、不建 `sites` 行、不建 `site_members` 行） | `req.ManagerID`（`managerUUID`），商户 org = `anchorOrgID`（被创建网点所属商户 org，`:331` 处解析）。`manager_id` 为空 / 非 UUID / 指向本地尚不存在的新账号 → 谓词返回空集，正常放行 |

错误映射（不静默吞错、不产生半成品）：

- W1/W2/W4/**W6**：命中 → 直接 `409 + 40904`，不进入任何 IAM 调用。
- W3：`bindInvitee` 返回 `services.ErrCrossMerchantIdentity`（与既有 `ErrSiteScopeTechnician` 同形哨兵）；
  `AcceptInvite` / `AcceptInvitation` 映射为 `409 + 40904`；IAM callback 视作**永久拒绝**（`blocked++`，
  不返回 500，避免 IAM 无限重试），与 #2849 的 `ErrSiteScopeTechnician` 处理完全同构。
- W5：`executeAction` 返回哨兵；`Confirm`（JSON 面）映射 `409 + 40904` 且**不写** `confirmed`/`failed` 终态
  （会话保持 `waiting`，便于人工改走正确商户）；`SMSCallback` / `IAMConfirmationCallback` 两个不可返回 409 的
  面保留既有失败回执（`failSession`），但 `session.Message` 使用同一中文文案（不静默、不误报成功）。
- W5 审计：`executeAction` 无 gin 上下文，审计以 `session.UserID` 为 `user_id` 写入，details 含
  `session_id` / `action_type` / 命中的跨商户身份列表（`cross_merchant_identity_rejected`）。
- W6 顺序与副作用：守卫**必须**在 `CreateOrganizationWithToken`（`site.go:405`）之前——IAM 组织先建后被拒
  会留下孤儿组织（现有补偿 `compensateSiteOrg2649` 只覆盖本地 `sites` 落库失败）。命中时：IAM 组织 **0** 次创建、
  `sites` 行 **0**、`site_members` 行 **0**、审计行 **1**（`merchantOrgID = anchorOrgID`，
  `actorID = middleware.GetUserID`，`userID = manager_id`，details 含 `entry: "POST /api/merchant/sites"`）。
  谓词查询失败 → `500 + 50000`（`crossMerchantRejection` 已有语义），同样不落任何身份行。
  既有「manager 绑定失败只 `log.Printf`」（`site.go:635`）属本单之外的既有缺陷，见 Out of Scope。

### D3 读侧 tenant 作用域（并入新增的 `backend/handlers/cross_merchant_identity.go`，不另建文件）

```go
// membershipScopeTenant 返回成员关系读取必须限定的商户 org；platformWide=true 时调用方不加限定。
// 平台级角色（system_admin / platform_staff）沿用既有「无租户过滤」语义；
// 其余角色一律按 JWT tid（= 商户 org）限定；tid 为空时 fail-closed（返回空集，不是全量）。
func membershipScopeTenant(ctx context.Context) (tenantID string, platformWide bool)

// dbContext（Rev 3 补定义）返回该 GORM 句柄携带的请求上下文：
//   - db == nil 或 db.Statement == nil → context.Background()
//   - db.Statement.Context == nil      → context.Background()
//   - 否则返回 db.Statement.Context
// 只做「取上下文」，不得据空上下文推断身份（空 tid 一律走 D3 fail-closed）。
func dbContext(db *gorm.DB) context.Context
```

接线（三处，语义一致）：

| # | 函数 | 改法 |
|---|---|---|
| S1 | `GetMyRoles`（`role.go`） | `members` 与 `sites` 两个查询都加 `JOIN sites s`（`sites` 已有）+ `COALESCE(s.tenant_id, sm.tenant_id) = ?`；作用域内无租户 → `roles` 只保留 JWT fn 角色、`sites` 返回空数组（保持 200 响应结构与 #1884 兼容） |
| S2 | `resolveOperatorSiteMemberships`（`repair.go`） | 追加 `site_id IN (SELECT id FROM sites WHERE tenant_id = ?)`；`tid` 为空 → 返回 `nil`（与「无成员关系」同构）；`site_members` 行的 `Roles` 解析路径不变 |
| S3 | `loadStaffMerchantMembership`（`user_staff.go`） | `merchant_members` 查询加 `tenant_id = ?`（平台级角色不加）；`HasAny` 取**过滤后**的行集；查询错误保持上抛（既有 `fmt.Errorf` 语义不变） |

**调用方接线（Rev 3 新增，S2 的必需前置 W7）**：S2 从 `dbContext(db)` 取 tid，因此**凡是持有请求
上下文却传裸 `*gorm.DB` 的调用方都必须补 ctx**。Rev 3 已按 §1 事实 17 全量清点，只有一处：

| # | 调用方 | 改法 |
|---|---|---|
| W7 | `AssessmentHandler.SubmitAssessment`（`backend/handlers/assessment.go:132`，路由 `POST /api/orders/:id/assessment`） | 在 `if req.HasDamage {` 分支内先取一次带 ctx 的句柄：`opDB := h.db.WithContext(c.Request.Context())`，随后 `resolveOperatorSiteID(opDB, middleware.GetUserID(c.Request.Context()))` 与同分支回落的 `resolveSiteIDByOrg(opDB, order.OrgID)` 都用 `opDB`。**不**改 handler 其余查询（`h.db.Table("orders")…` 等）以免扩大 diff；也不改 `resolveOperatorSiteID` 签名 |

同一请求内的行为对照（必须一致，由 R11 断言）：`InspectReturn`（`warehouse.go:735`）与 `AssessDamage`
（`warehouse.go:911`）已经是带 ctx 的 `db`，三者「操作者网点优先 → 回落 order 站点 → 都解析不到则 WARN」
语义必须一致；W7 只是把 `SubmitAssessment` 拉回同一口径，**不新增任何跨商户放行**。

平台级豁免只覆盖 `BusinessRoleSystemAdmin` / `BusinessRolePlatformStaff`（`middleware.GetBusinessRole`），
与 `GetVisibleOrgIDs` 的「平台可见」口径同源，不新增第二套判定。

### D4 只读巡检（新增 `scripts/check-cross-merchant-identities.sh`）

- `--fixture <csv>`：用合成行复算，供 R8 在无数据库环境可复现；
- 默认（无 `--fixture`）：只读 `psql`，输出 `merchant_members` / `site_members` / `technician_profiles`
  三表的跨商户账号清单与计数，末尾 `READONLY=1`、`DB_WRITES=0`；
- 输出固定 token：`XC_SCAN_ACCOUNTS=<n>`、`XC_SCAN_ROWS=<n>`、`XC_SCAN_MERCHANTS=<n>`、`XC_SCAN_READONLY=1`、`XC_SCAN_DB_WRITES=0`；
- 只报告、不写库、不自动修复（存量清理需 Owner 授权，见 Out of Scope）。

### D5 不做的事（边界）

不改表结构 / 不新增迁移（`merchant_technician_orgs` 随父单作废，本单不建表）；不改 IAM 角色模板与
关系角色白名单（#3257）；不改 `docs/` 下核心文档（本单是既有语义的执行缺口，不引入新口径文档条款）；
不改验收工具链（`plan-lint.sh` / `pre-ready-check.sh` / `verify-lib.sh` / `contract-tokens.sh` 零改动）。

### D6 测试策略

- `backend/handlers/cross_merchant_identity_3233_test.go`：谓词单测（R1）+ 5 条授予入口（R2–R6）。
  每个入口断言四件事：HTTP 状态/码、三表行数增量 0、IAM 调用次数 0、审计行存在。
  IAM 用既有 stub 手法（`services.SetIAMInternalURLForTesting` + `httptest`，与 `iam_integration_test.go` 同法），
  并用计数器断言「零调用」而不是断言返回体。
- `backend/handlers/cross_merchant_site_create_3233_test.go`：建网点负责人绑定（R10，新增）。
  用例 `TestCrossMerchant3233SiteCreate`，两组子场景：
  1. **拒绝面**：操作者 = 商户 A 的 OWNER/ADMIN（`testutil.MakeSiteAdmin` 或等价 actor 注入），
     `manager_id` = 一个已在商户 B 持 active `merchant_members` + `site_members` 的账号 →
     期望 `409 / 40904`、新增 `sites` **0**、新增 `site_members` **0**、IAM 组织创建计数 **0**、审计行 **1**；
  2. **正例对照（防过度拦截）**：同一商户的 manager → 期望 `201 / 20000`、`site_members` **1**、IAM 组织创建计数 **1**。
  IAM stub 复用 `site_create_anchor_2266_test.go:46-66` 的 httptest 计数器写法（计数 `…/organizations` 的创建请求），
  商户 / tenant / 网点 FK 用 `testfixtures.SeedTenantFK` 等既有夹具。
- `backend/handlers/membership_tenant_scope_3233_test.go`：读侧三个函数（R7），fixture = 同一账号在
  商户 A / 商户 B 各有成员行，JWT 分别以 A / B / 平台员工 / 空 tid 运行。
- 复用既有夹具：`testfixtures.SetupTestDB` / `NewTenantIDs` / `SeedTenantFK`、`testutil.MakeSiteMember` /
  `MakeMerchantAdmin`（如缺失则在测试文件内用 `middleware.ContextKey*` 注入，与 `business_role_2681_test.go` 同法）。
- 不 mock 被测 handler；路由镜像生产注册（`backend/main.go` 的同一路径）。
- **R11（Rev 3）：既有用例的调用方 ctx 注入**（不改断言值，见 §3 F4/F5）：
  - `repair_site_1889_test.go:113` `TestResolveOperatorSiteID` 的三次直调改为
    `db.WithContext(tenantCtx1889(f.tenantID))`；`tenantCtx1889` 用
    `context.WithValue(context.Background(), middleware.ContextKeyTenantID, tenantID)` 构造
    ——**只**注入 middleware 键，**不**调用 `database.SetTenantID`，让断言验证的是 S2 的显式
    `site_id IN (SELECT id FROM sites WHERE tenant_id = ?)`，而不是 GORM 的 `addTenantScope` 自动作用域
    （否则负例（跨商户行）会被自动作用域提前过滤，证据变成「自动作用域通过」而非「S2 通过」）。
  - `assessment_2532_test.go:154`（fallback 用例的 `require.Nil(operatorSite)`）与 `:206`（primary 用例的
    `require.NotNil(operatorSite)`）同样走该 ctx；`:154` 的目的是**非空洞化**（否则 fail-closed 会无理由地
    满足「operator 解析为 nil」），`:206` 是真正的红→绿。
  - 这两条用例只断言「辅助函数在给定 tenant 下能解析出本商户网点 / 无成员返回 nil」，不新增跨商户放行。

### D7 证据 runner

新增 `scripts/verify-3233.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3233`；
末行 `verify_lib_finish 3233`；`go` 重命令经 `~/.config/opencode/scripts/heavy-run.sh`；只跑 `-run` 定向用例，
不跑全量套件，见 #2651）。token 唯一源 = 本计划 `## Evidence Contract`；`/work` 用
`bash scripts/contract-tokens.sh --plan docs/evidence/3233/plan.md --checklist` 反查，不手抄。
Rev 2 追加子命令 `r10`（`SELECTOR='^TestCrossMerchant3233SiteCreate$'`，
产物 `docs/evidence/3233/R10-site-create.txt`）。
**Rev 3 追加子命令 `r11`**：
`SELECTOR='^(TestResolveOperatorSiteID|TestInspectReturn_Damaged_SetsCurrentSiteID|TestAssessDamage_SetsCurrentSiteID|TestSubmitAssessment_Damaged_SetsCurrentSiteID|TestSubmitAssessment2532_.*)$'`，
产物 `docs/evidence/3233/R11-read-callers.txt`；脚本按 `go test` 退出码计算 `XC_SITE_SCOPE_CALLERS`
（`0 → 1`，非 0 → `0`，**不得写死**），并透传既有用例打印的 `RED_CONFIRMED` / `PRIMARY_EQUALS_OPERATOR_SITE`
token。Rev 3 需**重生成 R1–R11 全部产物**（行数 10 → 11）。

---

## 3. 语义变更：被翻转的既有断言（强制清单）

| # | 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|---|
| F1 | `backend/handlers/staff_invite_2405_test.go:122-141`（`TestAcceptInviteCrossMerchant_2405`） | 接受商户 A 的商户级邀请后，`merchant_members` 共 **2** 行（B 保留 + A 新增） | `bindInvitee` 返回 `ErrCrossMerchantIdentity`；`merchant_members` 仍 **1** 行（B 未变），A 行 **0**，IAM bind 调用 **0** | 子单正文 ①；Owner 2026-12-10 #3231 comment #3 §6 |
| F2 | `backend/handlers/staff_invite_2405_test.go:149-175`（`TestAcceptInviteCrossTenantTechnician_2405`） | 跨商户技师邀请接受后新增 `technician_profiles` 行 | 返回 `ErrCrossMerchantIdentity`；`technician_profiles` 增量 **0** | 同上 |
| F3 | `backend/handlers/staff_invite.go:395` 注释 | 「档案幂等键 = (user_id, tenant_id)，**允许跨租户各建一份**」 | 改为「键仍为 (user_id, tenant_id)（同商户幂等）；跨商户授予在 `bindInvitee` 被 `ErrCrossMerchantIdentity` 拦下」——**只改注释，不改幂等键** | #2405 F1 的实现说明被本单收窄，注释必须与实现一致 |

守卫（不需翻转、必须保持绿的既有断言）：`iam_integration_test.go:777/851`（已注册账号不得由管理员挂接）、
`member_already_3152_test.go`（同网点幂等 2xx）、`my_roles_1884_test.go`（同租户多网点仍全返回）、
`technician_profile_2379_test.go` / `technician_scope_2849_test.go`（技师范围不回归）。

**Rev 2 补充：W6（建网点负责人绑定）的既有断言已逐一核对，无需翻转，但必须保持绿**：

| # | 文件:行 | 内容 | 为何不受影响 |
|---|---|---|---|
| G1 | `backend/handlers/org_management_test.go:175` | 建网点后 `site_members` 恰 **1** 行（来自显式加成员） | 该用例建网点时**不带** `manager_id` → 谓词不触发 |
| G2 | `backend/handlers/site_create_admin_guard_2479_test.go:333-345` / `:382-392` | 无负责人 / `manager_id` 指向本地不存在账号时 `site_members` 与 `sites.manager_id` 为 **0/NULL** | 目标账号在任一商户都无身份行 → 谓词返回空集，放行 |
| G3 | `backend/handlers/site_create_deferred_roles_2842_test.go:395-445` | `manager_id` + `manager_name`（pending 激活）→ 201 且补建本地镜像行 | 同上（账号本地不存在、无跨商户身份） |
| G4 | `backend/handlers/site_create_anchor_2266_test.go:25-100` | `anchorOrgID = merchant.OrgID`（含平台代建 `merchant_id`） | 只用 `anchorOrgID` 作豁免锚点，归属口径不变 |
| G5 | `backend/handlers/site_create_conflict_2581_test.go` / `site_create_forbidden_2602_test.go` / `site_type_create_3260_test.go` | 拒绝都发生在 `CreateOrganization` 之前（40900/40300/40002） | W6 守卫同样前置，错误码优先级不变（`manager_id` 格式 40002 → 跨商户 40904 → IAM 40900/40300） |

> 若 `/work` 实施后发现上述任一用例变红，说明守卫放了过宽/过窄：**不得**删改这些断言，先报告
> `fixture_mismatch` / `plan_stale` 由 Architect 修订。

**Rev 3 补充：S2 的既有用例接线（F4/F5，不是语义放宽）**：S2 依 D3 从 `dbContext(db)` 取 tid，
而下面两条用例以裸 `*gorm.DB` 直调辅助函数（无 ctx → 空 tid → fail-closed）。**断言的期望值一个都不改**，
只把调用改为带租户 ctx 的句柄：

| # | 文件:行 | 现状 | Rev 3 改法 | 断言是否变化 |
|---|---|---|---|---|
| F4 | `backend/handlers/repair_site_1889_test.go:117/121/129`（`TestResolveOperatorSiteID`） | 三次 `resolveOperatorSiteID(db, …)` 直调裸句柄；S2 后恒为 `nil` → 第一条 `require.NotNil` 红 | 用 `ctx := context.WithValue(context.Background(), middleware.ContextKeyTenantID, f.tenantID)`，三次调用改 `db.WithContext(ctx)`（**只用 middleware 键**，见 D6/R11 的理由） | **不变**：成员 → `f.siteID`；unknown user → `nil`；无成员 → `nil` |
| F5 | `backend/handlers/assessment_2532_test.go:154`（`TestSubmitAssessment2532_FallbackWritesSiteNotOrg`）与 `:206`（`TestSubmitAssessment2532_PrimaryBranchUnchanged`） | 同上（裸 `db` 直调 `resolveOperatorSiteID`）；`:206` 的 `require.NotNil` 红，`:154` 恒真（空洞） | 同上（`:154` 注入 `f.tenantID`；`:206` 注入 `f.tenantID`），并新增注释说明「ctx 缺失会让该断言空洞化」 | **不变**：`:206` 操作者网点存在且被写入；`:154` 无成员 → 走 order 站点回落 |

> F4/F5 的正确性由 R11 承担（`XC_SITE_SCOPE_CALLERS=1` + 既有用例打印的 `RED_CONFIRMED=1` /
> `PRIMARY_EQUALS_OPERATOR_SITE=1`）。若 `/work` 发现除这两条外还有用例因 S2 fail-closed 变红，
> **不得**用「放宽 D3（空 tid → 全量）」修复，先报告 `fixture_mismatch` + 该用例清单。

---

## 4. 影响面

| 面 | 改动前 | 改动后 | 验收行 |
|---|---|---|---|
| 网点成员添加（跨商户账号） | 静默追加第二个商户的 `site_members` + IAM bind | 409 + 40904，零身份写入 | R2 |
| 商户直属成员添加（跨商户账号） | 同上（`merchant_members`） | 409 + 40904 | R3 |
| 邀请接受 / IAM 激活回调 | 同上（`merchant_members` / `technician_profiles` / `site_members`） | 409（接受端）/ 永久拒绝并保持 pending（回调） | R4 |
| 维修师档案创建（跨商户账号） | 依赖 `users` 单行缓存，可能放行 | 409 + 40904 | R5 |
| 会话确认授予（`site_manager` / `site_staff` / `merchant_admin`） | 直接落行 / 直接 bind OWNER | 409 + 40904 | R6 |
| **建网点 + 负责人绑定（跨商户账号）** | **静默写入第二个商户的 `site_members`（`manager`）+ 以该账号为 `AdminInfo` 建 IAM 网点组织并授 `site_admin`** | **409 + 40904；`sites` / `site_members` / IAM 组织零写入；同商户负责人仍 201** | **R10** |
| `/site-members/me` | 返回跨商户 `sites` 与跨商户角色 | 只返回本商户；平台级角色不变 | R7 |
| **`POST /api/orders/:id/assessment`（评估落 `current_site_id`）** | **直用 `h.db`（无请求上下文），S2 上线后按 D3 解析不到操作者网点 → 恒走 order 站点回落** | **与 `InspectReturn` / `AssessDamage` 同口径：操作者网点优先，回落 order 站点**（W7 接线；行为只回归到「本商户内」） | **R11** |
| `resolveOperatorSiteMemberships`（维修域门禁） | 跨商户 `site_members` 行参与 `hasSiteRole` | 只含本商户网点 | R7 |
| `loadStaffMerchantMembership`（PC 员工详情） | 可能显示他商户的商户归属 | 只显示本商户 | R7 |
| IAM → 本地镜像（`iam_proxy.SyncUsers`）、账号合并、批量导入 | — | **不变**（镜像路径不拦，见 D5/Out of Scope） | 负例由 R7 的平台豁免行守护 |

---

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 跨商户谓词（命中 / 同商户多路径不命中 / 非 active 不命中 / 查询失败上抛） | `backend/handlers/cross_merchant_identity.go`、`backend/handlers/cross_merchant_identity_3233_test.go` | `bash scripts/verify-3233.sh r1` | 4 组 fixture：他商户 active / 同商户三表各一行 / 他商户 inactive / 坏 DB | linux（真实 DB 夹具，无 IAM） | `XC_OTHER_MERCHANT_HITS=1`、`XC_SAME_MERCHANT_HITS=0`、`XC_INACTIVE_HITS=0`、`XC_QUERY_ERROR_RAISED=1` | `docs/evidence/3233/R1-predicate.txt` |
| R2 网点成员添加跨商户 → 409 | `backend/handlers/site_member_common.go` | `bash scripts/verify-3233.sh r2` | `POST /api/sites/:id/members`，目标账号在商户 B 有 active `site_members` | linux（真实 handler + 真实库 + IAM stub） | `XC_SITE_STATUS=409`、`XC_SITE_CODE=40904`、`XC_SITE_ROWS_ADDED=0`、`XC_SITE_IAM_BINDS=0`、`XC_SITE_AUDIT=1` | `docs/evidence/3233/R2-site-members.txt` |
| R3 商户直属成员添加跨商户 → 409 | `backend/handlers/merchant_member.go` | `bash scripts/verify-3233.sh r3` | `POST /api/admin/merchants/:id/members`，目标账号在商户 B 有 active `merchant_members` | linux（真实 handler + 真实库 + IAM stub） | `XC_MM_STATUS=409`、`XC_MM_ROWS_ADDED=0`、`XC_MM_IAM_BINDS=0`、`XC_MM_AUDIT=1` | `docs/evidence/3233/R3-merchant-members.txt` |
| R4 邀请接受与 IAM 回调跨商户 → 拒绝且零写入 | `backend/handlers/staff_invite.go`、`backend/handlers/iam_callback.go` | `bash scripts/verify-3233.sh r4` | `POST /api/user/accept-invite` + IAM 激活回调，目标账号在商户 B 有 active 身份 | linux（真实 handler + 真实库 + IAM stub） | `XC_INVITE_STATUS=409`、`XC_INVITE_ROWS_ADDED=0`、`XC_INVITE_IAM_BINDS=0`、`XC_CALLBACK_STATUS=200`、`XC_CALLBACK_BINDS=0`、`XC_CALLBACK_INVITE_PENDING=1` | `docs/evidence/3233/R4-invite-accept.txt` |
| R5 维修师档案创建跨商户 → 409 | `backend/handlers/technician_profile.go` | `bash scripts/verify-3233.sh r5` | `POST /api/technician-profiles`，目标账号在商户 B 有 active `technician_profiles` | linux（真实 handler + 真实库） | `XC_TECH_STATUS=409`、`XC_TECH_ROWS_ADDED=0`、`XC_TECH_AUDIT=1` | `docs/evidence/3233/R5-technician-profile.txt` |
| R6 会话确认授予跨商户 → 409 | `backend/handlers/confirmation_session.go` | `bash scripts/verify-3233.sh r6` | `POST /api/confirmation-sessions/:id/confirm`，`action_type=site_staff` 与 `merchant_admin` 各一次 | linux（真实 handler + 真实库 + IAM stub） | `XC_CONFIRM_STATUS=409`、`XC_CONFIRM_SITE_ROWS=0`、`XC_CONFIRM_MM_ROWS=0`、`XC_CONFIRM_IAM_BINDS=0` | `docs/evidence/3233/R6-confirmation-session.txt` |
| R7 读侧 tenant 过滤（本商户可见 / 跨商户 0 / 平台级豁免 / 空 tid 空集） | `backend/handlers/role.go`、`backend/handlers/repair.go`、`backend/handlers/user_staff.go` | `bash scripts/verify-3233.sh r7` | 同一账号在商户 A/B 各有 `site_members` + `merchant_members`；JWT 以 A、B、平台员工、空 tid 运行 | linux（真实 handler + 真实库） | `SCOPE_MYROLES_SITES=1`、`SCOPE_MYROLES_CROSS_ROLES=0`、`SCOPE_OPERATOR_MEMBERSHIPS=1`、`SCOPE_OPERATOR_CROSS=0`、`SCOPE_STAFF_MERCHANT_ROWS=1`、`SCOPE_PLATFORM_SITES=2`、`SCOPE_EMPTY_TENANT_SITES=0` | `docs/evidence/3233/R7-read-scope.txt` |
| R8 只读巡检脚本（跨商户账号清单可复现、零写库） | `scripts/check-cross-merchant-identities.sh` | `bash scripts/verify-3233.sh r8` | 合成 fixture（2 账号 / 3 行 / 2 商户） | linux（脚本 + fixture，不触库） | `XC_SCAN_ACCOUNTS=2`、`XC_SCAN_ROWS=3`、`XC_SCAN_MERCHANTS=2`、`XC_SCAN_READONLY=1`、`XC_SCAN_DB_WRITES=0`、`XC_SCAN_EXIT=0` | `docs/evidence/3233/R8-inspection-report.txt` |
| R9 构建与编译冒烟 | `backend/handlers/cross_merchant_identity.go`、`backend/handlers/staff_invite.go`、`backend/handlers/confirmation_session.go`、`backend/handlers/site.go` | `bash scripts/verify-3233.sh r9` | 仓库 HEAD 干净树 | linux（`cd backend`） | `R9_BUILD_EXIT=0`、`R9_COMPILE_SMOKE_EXIT=0` | `docs/evidence/3233/R9-build-smoke.txt` |
| R10 建网点负责人绑定跨商户 → 409（且同商户仍 201） | `backend/handlers/site.go`、`backend/handlers/cross_merchant_site_create_3233_test.go` | `bash scripts/verify-3233.sh r10` | `POST /api/merchant/sites` 两次：`manager_id` 指向在商户 B 有 active 身份的账号（拒绝面）；`manager_id` 指向本商户成员（正例对照） | linux（真实 handler + 真实库 + IAM stub 计数） | `XC_SITE_CREATE_STATUS=409`、`XC_SITE_CREATE_CODE=40904`、`XC_SITE_CREATE_SITES=0`、`XC_SITE_CREATE_MEMBERS=0`、`XC_SITE_CREATE_ORGS=0`、`XC_SITE_CREATE_AUDIT=1`、`XC_SITE_CREATE_OK_STATUS=201`、`XC_SITE_CREATE_OK_MEMBERS=1`、`XC_SITE_CREATE_OK_ORGS=1` | `docs/evidence/3233/R10-site-create.txt` |
| R11 读侧调用方接线（评估主分支仍写操作者网点 / 回落分支仍走 order 站点） | `backend/handlers/assessment.go`、`backend/handlers/repair_site_1889_test.go`、`backend/handlers/assessment_2532_test.go` | `bash scripts/verify-3233.sh r11` | 既有五个用例的定向运行：`TestResolveOperatorSiteID`（带本商户 ctx）、`TestInspectReturn_Damaged_SetsCurrentSiteID`、`TestAssessDamage_SetsCurrentSiteID`、`TestSubmitAssessment_Damaged_SetsCurrentSiteID`、`TestSubmitAssessment2532_*` | linux（真实 handler + 真实库） | `XC_SITE_SCOPE_CALLERS=1`、`RED_CONFIRMED=1`、`PRIMARY_EQUALS_OPERATOR_SITE=1` | `docs/evidence/3233/R11-read-callers.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 商户 A（org `mA`）/ 商户 B（org `mB`）；用户 U 在 `mB` 有 active `merchant_members` + `site_members` + `technician_profiles` 各一行；另一商户 `mC` 只有 inactive 行；第三个 fixture 用关闭的 `*gorm.DB` 触发查询错误 | `otherMerchantIdentities`（握手 `backend/handlers/cross_merchant_identity.go`，被 6 条授予入口复用） | `docs/evidence/3233/R1-predicate.txt` |
| R2 | 商户 A 网点 A1（`tenant_id=mA`）；用户 U 在 `mB` 有 active `site_members`；操作者 = 商户 A 管理员 | `POST /api/sites/:id/members`（`backend/main.go` 注册；`backend/handlers/site_member.go` → `addMembersCore`） | `docs/evidence/3233/R2-site-members.txt` |
| R3 | 商户 A（`org_id=mA`）；用户 U 在 `mB` 有 active `merchant_members`；操作者 = 商户 A 管理员 | `POST /api/admin/merchants/:id/members`（`backend/handlers/merchant_member.go:127`） | `docs/evidence/3233/R3-merchant-members.txt` |
| R4 | 商户 A 的商户级邀请（`site_id IS NULL`，`role=merchant_staff`）；受邀人 U 在 `mB` 有 active 身份；同一邀请用于 IAM 激活回调 | `POST /api/user/accept-invite`（`backend/handlers/staff_invite.go`）、`POST /api/iam/callback`（`backend/handlers/iam_callback.go:36`） | `docs/evidence/3233/R4-invite-accept.txt` |
| R5 | 商户 A（`org_id=mA`）；用户 U 的 `users` 行已被改写成 `tenant_id=mA`，但其 `technician_profiles` 在 `mB` 仍 active | `POST /api/technician-profiles`（`backend/handlers/technician_profile.go:181`） | `docs/evidence/3233/R5-technician-profile.txt` |
| R6 | 商户 A（`tenant_id=mA`）；用户 U 在 `mB` 有 active `merchant_members`；两条 session：`action_type=site_staff`（`action_target_id=A1`）与 `merchant_admin` | `POST /api/confirmation-sessions/:id/confirm`（`backend/handlers/confirmation_session.go`） | `docs/evidence/3233/R6-confirmation-session.txt` |
| R7 | 用户 U：`site_members` 在网点 A1（`tenant_id=mA`）与 B1（`tenant_id=mB`）各一行、`merchant_members` 同构各一行；四个身份：A 网点员工、B 网点员工、平台员工、空 tid 顾客 | `GET /api/site-members/me`（`backend/handlers/role.go:16`）、`resolveOperatorSiteMemberships`（`backend/handlers/repair.go:589`）、`loadStaffMerchantMembership`（`backend/handlers/user_staff.go:1296`） | `docs/evidence/3233/R7-read-scope.txt` |
| R8 | fixture CSV：`3332ac1f…`（2 商户 3 行）、`aaaa…`（单商户 1 行，不计入跨商户账号） | `bash scripts/check-cross-merchant-identities.sh --fixture <csv>` | `docs/evidence/3233/R8-inspection-report.txt` |
| R9 | 干净树（`dirty=false`）、fix commit 锚定 | `cd backend && go build ./...` + `go test ./... -run '^$'`（编译冒烟） | `docs/evidence/3233/R9-build-smoke.txt` |
| R10 | 商户 A（`org_id=mA`，操作者 JWT tenant/org）；商户 B（`org_id=mB`）内已有用户 U 的 active `merchant_members` + `site_members`；拒绝面请求 `{"name":"…","manager_id":U}`；正例对照请求 `{"name":"…","manager_id":U2}`（U2 仅属商户 A） | `POST /api/merchant/sites`（`backend/main.go:508`；`backend/handlers/site.go:236` → `CreateSite`） | `docs/evidence/3233/R10-site-create.txt` |
| R11 | 既有夹具：`newFixture1889` / `newFixture2532`（`sites.tenant_id = tenantID`、操作者 `site_members.tenant_id = tenantID`）；ctx 用 `context.WithValue(context.Background(), middleware.ContextKeyTenantID, tenantID)`（只注 middleware 键）；一条**无成员**上下文（fallback 面）与一条**本商户成员**上下文（primary 面） | `AssessmentHandler.SubmitAssessment`（`backend/handlers/assessment.go:94`，路由 `POST /api/orders/:id/assessment`）+ `WarehouseHandler.InspectReturn` / `AssessDamage` 同一读侧谓词 | `docs/evidence/3233/R11-read-callers.txt` |

### Assertions

- provenance：每个 artifact 首行严格匹配 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`（`verify_lib_provenance` 产出）。
- 末行：每个 artifact 以 `RESULT: PASS` 结尾（`verify_lib_finish` 对账通过；对账失败必须落 `RESULT: FAIL` 并 exit 1）。
- 行数：`docs/evidence/3233/R*.txt` 恰为 **11** 个；`evidence.json.rows` 恰为 **11** 条，`id` 集合 = `{R1..R11}`，逐条 `pass=true`、`exit=0`、`negative_result` 非空。
- 取值：R1–R8、R10、R11 的 token 必须**逐字等于**上表期望值；`*_ROWS_ADDED` / `*_BINDS` / `*_CROSS` / `XC_SITE_CREATE_*` / `XC_SITE_SCOPE_CALLERS` 必须由测试或 runner **显式计算**（前后计数差、stub 计数器、`go test` 退出码），不得写死 0/1。
- 负例（必须出现在 artifact 中）：`XC_SAME_MERCHANT_HITS=0`、`XC_INACTIVE_HITS=0`、`XC_SITE_ROWS_ADDED=0`、`XC_SITE_IAM_BINDS=0`、`XC_MM_ROWS_ADDED=0`、`XC_MM_IAM_BINDS=0`、`XC_INVITE_ROWS_ADDED=0`、`XC_INVITE_IAM_BINDS=0`、`XC_CALLBACK_BINDS=0`、`XC_TECH_ROWS_ADDED=0`、`XC_CONFIRM_SITE_ROWS=0`、`XC_CONFIRM_MM_ROWS=0`、`XC_CONFIRM_IAM_BINDS=0`、`XC_SITE_CREATE_SITES=0`、`XC_SITE_CREATE_MEMBERS=0`、`XC_SITE_CREATE_ORGS=0`、`SCOPE_MYROLES_CROSS_ROLES=0`、`SCOPE_OPERATOR_CROSS=0`、`SCOPE_EMPTY_TENANT_SITES=0`、`XC_SCAN_DB_WRITES=0`。
- 反向证据（旧行为必须不再发生）：`XC_SITE_ROWS_ADDED=0`（旧实现为 1）、`XC_MM_ROWS_ADDED=0`（旧实现为 1）、`XC_INVITE_ROWS_ADDED=0`（旧实现 ≥1）、`SCOPE_MYROLES_SITES=1`（旧实现为 2）、`XC_SITE_CREATE_MEMBERS=0` / `XC_SITE_CREATE_SITES=0` / `XC_SITE_CREATE_ORGS=0`（旧实现分别为 1 / 1 / 1）。
- R11 的**接线**反向证据（Rev 3）：`XC_SITE_SCOPE_CALLERS=1` 必须与 `PRIMARY_EQUALS_OPERATOR_SITE=1` **同时**成立——
  只把 ctx 补上而漏 `assessment.go` 接线时，`TestSubmitAssessment2532_PrimaryBranchUnchanged` 在
  `require.NotNil(operatorSite)` 处失败 → runner 按 `go test` 非 0 退出计算失败取值，且
  `PRIMARY_EQUALS_OPERATOR_SITE` 缺失（`MISS:`）。R11 不得以「P5 gate 已跑过」替代（子任务审计只跑定向用例）。
- 正例对照不得被当作放宽：R10 必须同时断言 `XC_SITE_CREATE_OK_STATUS=201`、`XC_SITE_CREATE_OK_MEMBERS=1`、`XC_SITE_CREATE_OK_ORGS=1`（同商户负责人仍能建网点并绑定），否则守卫可能「全拦」而假绿。
- 平台豁免不得被当作放宽：R7 必须同时断言 `SCOPE_PLATFORM_SITES=2`（平台级仍可见）**与** `SCOPE_EMPTY_TENANT_SITES=0`（空 tid fail-closed）。
- 语义 rubric（无渲染语义，仅为接口返回集合/状态码断言）：可接受 = 状态码与 token 精确匹配；拒绝 = 「409 但 IAM 调用非 0」（半成品）、「200 且行数 +1」（旧行为）。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 / R2 / R3 / R4 / R5 / R6 / R7 / R10 / R11 | harness | 真实 handler + 真实测试库；IAM 仅用 stub 替代外部系统，并计数其调用次数。R11 只跑既有用例（handler 面 + 辅助函数面），不断言渲染语义 |
| R8 | static | 脚本 + fixture 的确定性输出（含 `READONLY=1` / `DB_WRITES=0`），不冒充数据库证据 |
| R9 | static | 构建/编译冒烟退出码（无渲染语义） |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 身份三表写入点 | `grep -rn "models.MerchantMember{\|models.SiteMember{\|models.TechnicianProfile{" backend/handlers --include=*.go` + `grep -rn "db.Create(&models\.\|db.Create(&member" backend/handlers --include=*.go` | 非测试构造点：`site_member_common.go:462`、`staff_invite.go:383/397/450`、`technician_profile.go:229`、`confirmation_session.go:570`、`site.go:627`、`user_staff.go:576/583`（仅新建账号）、`iam_proxy.go:1362`（镜像）、`account_merge.go:505-620` / `account_merge_replay.go:85-87`（合并）；写入点复核：`iam_proxy.go:1373`、`staff_invite.go:383/397/450`、`confirmation_session.go:579`、`site.go:634`、`user_staff.go:583`。归类见 §1 事实 1/16：**6 条 HTTP 授予入口**（W1–W6）+ 3 类排除（新建账号 / 镜像 / 合并） |
| 建网点负责人绑定 | `backend/handlers/site.go:626-636`（`db.Create(&siteMember)`）、`:331-348`（`anchorOrgID`）、`:361-371`（`manager_id` 解析）、`:405`（IAM `CreateOrganization`） | Rev 2 新增事实 14/15：`manager_id` 无跨商户校验，绑定直接落 `site_members`，且 IAM 组织在绑定之前创建 |
| 邀请共用落库 | `backend/handlers/staff_invite.go:414`（`bindInvitee`） | 三个调用点：`:307`、`:687`、`iam_callback.go:190` |
| 现有 409 码占用 | `grep -rn "4090[0-9]\|40910" backend --include=*.go` | `40900/40901/40902/40903/40910` 已占用；`40904`、`40905` 未占用 → 本单用 `40904` |
| 读侧三函数 | `role.go:16`、`repair.go:589`、`user_staff.go:1296` | 均无 `tenant_id` 限定（§1 事实 9） |
| 商户 org 与平台 tenant 的区别 | `merchants` / `sites` 实表 | 预生产：两商户共享 `tenant_id=3cfa99da…`，各自 `org_id` 不同（§1 事实 11） |
| 存量跨商户账号 | 预生产只读聚合 | 1 个（§1 事实 10）；只登记，不清理 |
| 端点注册 | `backend/main.go` | `bash scripts/api-endpoint-check.sh --check` → `OK=7 UNKNOWN=0 TOTAL=7`（含 `POST /api/merchant/sites`）；本单不新增路由 |
| 基线 | `origin/main` = `e45753bd2…`（Rev 2 基线）；`origin/develop` = `e9ba037f1…`（Rev 3 复核）；Rev 2 引用过的 `origin/issue-3233` = `1ee88b46e` 与 comment #7 的 `492fa0486` / `a4f5d29a4` 在 Rev 3 时**不在 `origin`**（`git ls-remote origin` 无 3233 分支，本仓库不可达这两个对象） | 本单涉及的既有 Go 文件与 2 个脚本在 `HEAD` 与 `origin/develop` 之间无差异（`git diff --stat HEAD origin/develop -- <本单文件>` 为空）；`docs/evidence/3233/` 不存在，故 R1–R11 必须全量重生成 |

**差异核对与损坏输入拒绝**

- `/work` 起点若 `origin/main` 已改动 `bindInvitee` / `addMembersCore` / `AddMember` / `Create` / `applyAction`
  的签名或「已在本网点成员」判定顺序，行号漂移允许（按函数名定位），但**判定顺序**（跨商户守卫必须早于任何 IAM 调用）不得与本计划冲突；冲突 → `root_cause: plan_stale` + `REFRESH:`，回 `/analyze`。
- 若测试库中 `site_members.tenant_id` 与 `sites.tenant_id` 不一致（历史漂移），R2/R7 的集合断言会偏离；
  **不得**为了让断言变绿而放宽为「≥1」——先报告 `fixture_mismatch`，由 Architect 修订。
- 存量行 `site_members.status` 可能为空串：谓词把这些行视为 active（宁可多拦）；若测试库因此出现
  `XC_OTHER_MERCHANT_HITS` 多于预期，先核对 fixture 是否误建了 inactive 空串行，不得改判定放宽。

**工具预检**

- 本轮只读命令：`gh issue view`、`git log/diff/rev-parse/ls-remote/cat-file`、`grep`、`sed`、`awk`、`wc`、
  `bash scripts/api-endpoint-check.sh --check`、`bash ~/.config/opencode/scripts/select-checks.sh`、
  预生产 `psql -c 'SELECT …'`（只读聚合计数，无写）。
- `/work` 的重命令（`go build` / `go test`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）。
- **P5 基线（Rev 3 提示）**：`pre-ready-check.sh` 默认 `BASELINE="$(git merge-base HEAD origin/main)"`；
  #3340 把 handlers 测试库分片后，`TestResolveTestDBName_2288` 在**旧 merge-base** 基线上会假红
  （`TUNELOOP_TEST_WORKER=1` → 期望 `tuneloop_test_w1`）。`/work` 应显式 `--baseline origin/develop`
  （同 #3243 用法）；该条**不是**本单改动导致，也**不需要**新增矩阵行或翻转断言。
- `scripts/verify-3233.sh` 的**对账收敛**：`verify_lib_finish` 校验收合同**全部**产物；首轮 r1..r11 会因其余产物尚不存在而落 `RESULT: FAIL`，按 r1..r11 **复跑一轮**使全部产物为 `RESULT: PASS`（第二轮即收敛）。
- 测试库由环境提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` / `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`）；不可达即非 0 退出，**禁止 skip 判绿**。
- 盲区：本单不验证前端交互（无前端改动）；IAM 侧真实行为由 stub 替代（本单只断言「零调用/有调用」，
  不断言 IAM 内部语义）；`assessment.go` 的 ctx 接线只由 R11 的五个既有用例覆盖，不新增跨商户放行面。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 跨商户身份 = **禁止**（写侧 409），不是「允许 + 只做读侧过滤」 | architect | 子单正文 ①；Owner 2026-12-10 #3231 comment #3 §6（「写侧唯一谓词 … 真缺口」）；预生产存量仅 1 个测试账号（`phone=456789`） | 若 Owner 裁定改为「允许跨商户、只做读侧过滤」→ 本单 R2–R6 全部回退为负例（不断言 409），重出计划；读侧 R7 与巡检 R8 不变 |
| **D2** 语义权威 = `target_semantics`：一个账号在同一商户内可有多条身份路径（`merchant_members` + `site_members` + `technician_profiles`），跨商户一律拒绝 | architect | Owner 2026-12-09 规则（技师 = 商户直属，员工与技师能力可在同商户共存）+ #3258 | 若要求「技师可服务多商户」→ 属 D1 的反向裁定，必须同批重出计划 |
| **D3** 判定键 = **商户 org**（三表 `tenant_id`），不是平台 tenant | architect | §1 事实 11（两商户共享平台 tenant） | 若改用平台 tenant → 会把同一平台下不同商户误判为「同一商户」，本单全部负例失效，需重出计划 |
| **D4** 存量 1 个跨商户账号**不清理**（无写库授权），只由 R8 巡检报告 | architect | 仓库红线（AI 不得改 DB）；子单正文只要求「只读巡检输出」 | 若要求清理 → Owner 授权 + 另立迁移单（走 #3240 的 runbook） |
| **D5** IAM → 本地镜像（`iam_proxy.ensureSiteMember`）、账号合并（account_merge）、批量导入**不接线** | architect | 前两者是「镜像/合并既有真值」，拦截会造成本地与 IAM 漂移；批量导入不写身份三表（services/bulk_import_accounts.go 只写 `users` + IAM bind） | 若审计要求覆盖批量导入 → 需另立单并定义 IAM 冲突时的回滚语义（`DeleteUser` + `Unbind` 已在，但跨商户判定属新增面） |
| **D6** 平台级角色（`system_admin` / `platform_staff`）读侧不加 tenant 限定 | architect | 与 `GetVisibleOrgIDs` 的平台可见口径同源 | 若要求平台角色也限定 → 与既有「平台全用户可见」冲突，需 Owner 裁定 |
| **D7** 翻转 #2405 的两条跨商户断言（F1/F2）、改注释（F3） | architect | 本单 D1/D2 的直接后果；断言由「2 行」改为「1 行 + 哨兵错误 + IAM 0 调用」，是**加强**（新增零写入与零 IAM 断言） | 若审计判定「同单改验收断言」→ 提供替代：R4 只断言新口径，F1/F2 标记 superseded（不推荐，会留下与实现相反的历史用例） |
| **D8** `40904` 作为新错误码 | architect | `40900/40901/40902/40903/40910` 已占用，`40904` 未占用（可 grep 复核）；`bindmsg` 文案层未按码分支，无需同步 | 若与他人抢用 → 改 `40905` 并同批改 5 处映射与 R2–R6 期望值 |
| **D9**（Rev 3）S2 的调用方接线 = **补 ctx**，不是 **放宽 fail-closed** | architect | 子单正文 ④「读侧补 `tenant_id` 过滤」要求「本商户结果」；D3 已锁定空 tid fail-closed。把空 ctx 当「全量/平台级」会让跨商户 `site_members` 重新进入 `hasSiteRole` 门禁，等于取消 S2 | 若改为「空 ctx → 全量」→ 本单 R7 的 `SCOPE_EMPTY_TENANT_SITES=0` / `SCOPE_OPERATOR_CROSS=0` 失效，须重出计划并说明为何放弃 fail-closed |
| **D10**（Rev 3）`assessment.go` 只改**读侧句柄**（`h.db.WithContext`），不改 handler 的其他查询，也不改 `resolveOperatorSiteID` 签名 | architect | §1 事实 17（20 处调用点只有此处缺 ctx）+ D9；签名改动会波及 20 处调用点，超出本单范围 | 若审计要求统一「辅助函数显式收 ctx」→ 另立重构单（机械改动、无业务语义），本单不扩面 |

## Out of Scope

- **维修师独立组织拓扑（父单 #3231）**：已 `status:abort`，本单不建组织、不建 `merchant_technician_orgs`、不写 IAM 关系角色。
- **身份动作（转换 / 回归直属 / 解耦）**：#3236 已 `status:abort`；本单只覆盖「添加」类授予入口，删除侧不产生身份。
- **存量 1 个跨商户账号的清理/迁移**：需 Owner 授权与迁移 runbook（D4）；本单只输出巡检清单。
- **IAM → 本地镜像、账号合并、批量导入接线**：D5。
- **`POST /api/users` 的跨商户面**：该入口不能挂接已有账号（40900/40910，§1 事实 3），只在 R7/R2 的负例面内被覆盖，不加守卫。
- **`business_role` / 关系角色白名单 / 技师 fn 补写**：#3257、#3258；本单不读取、不改写角色码。
- **可见范围粒度（商户子树 / 当前登录网点）**：#3234；本单只做**tenants 维度**的收窄，不改组织粒度。
- **前端改动**：无（错误码 40904 由既有错误提示层按 `message` 展示；不新增前端分支）。
- **`docs/` 核心文档**：本单不新增口径条款（`AGENTS.md` 的 Core Documents 未被本单改写）；如需把
  「跨商户身份禁止」写入核心文档，另立文档单。
- **验收工具链**：`scripts/plan-lint.sh`、`scripts/pre-ready-check.sh`、`scripts/verify-lib.sh`、
  `scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh`、`scripts/tests/**` 零改动。
- **`CreateSite` 负责人绑定失败的静默日志（既有缺陷，非本单引入）**：`site.go:635` 目前只
  `log.Printf` 而不返回错误（本地 `site_members` 写入失败时仍 201）。本单只新增「跨商户拒绝」前置守卫，
  不改变该写入路径的既有语义；如需改为显式失败，**另立单**（本单不扩面）。
- **`resolveOperatorSiteID` / `resolveOperatorSiteMemberships` 的签名改成显式收 `ctx`（Rev 3，D10）**：
  20 处调用点的机械重构，与本单语义无关；本单只补 `assessment.go` 那一个缺 ctx 的生产调用方。
- **P5 基线上的 `TestResolveTestDBName_2288`**：属 #3340 测试库分片与旧 `merge-base` 基线的既有漂移，
  与 S2 无关；本单不修、不翻断言，`/work` 用 `--baseline origin/develop` 规避。

## Dependencies

- 无前置：本单是原子约束（1 个写侧谓词 + 6 条入口接线 + 1 个读侧作用域 + 3 处读函数 + 1 个只读巡检），不依赖其他单的实施。

文件级重叠提示（非依赖）：关系角色收口单同时改 `repair.go` 的技师可见范围判定与 `user_staff.go`
的其他函数；本单不改这两处判定，`/work` 起点若发现它已合并，按函数名定位即可，无需改本计划。

### Workload

- Size: L
- Basis: 12 个实现文件（1 新增谓词/作用域文件 + 6 条授予入口接线含 `site.go` + 3 个读侧文件（`role.go` / `repair.go` / `user_staff.go`）+ 1 个读侧调用方 `assessment.go` + `iam_callback.go` 错误映射）+ 6 个测试文件（Rev 3 新增 `repair_site_1889_test.go` / `assessment_2532_test.go` 的接线修正）+ 2 个脚本 + 11 条证据行；无 migration、无新路由、无前端改动、无跨仓依赖
- Confidence: medium

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3233/R1-predicate.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3233/R2-site-members.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3233/R3-merchant-members.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3233/R4-invite-accept.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3233/R5-technician-profile.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3233/R6-confirmation-session.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3233/R7-read-scope.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3233/R8-inspection-report.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3233/R9-build-smoke.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3233/R10-site-create.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3233/R11-read-callers.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3233.sh r1` | `docs/evidence/3233/R1-predicate.txt` | exit 0；首行 provenance；`-run TestCrossMerchant3233Predicate` 输出 token 与末行 `RESULT: PASS` | `XC_OTHER_MERCHANT_HITS=1`、`XC_SAME_MERCHANT_HITS=0`、`XC_INACTIVE_HITS=0`、`XC_QUERY_ERROR_RAISED=1` | 谓词漏掉 `technician_profiles` → `XC_OTHER_MERCHANT_HITS` 变 0；把同商户多路径算作跨商户 → `XC_SAME_MERCHANT_HITS` 变 3；把查询错误当「无跨商户」→ `XC_QUERY_ERROR_RAISED` 变 0 | dev |
| R2 | `bash scripts/verify-3233.sh r2` | `docs/evidence/3233/R2-site-members.txt` | exit 0；首行 provenance；`-run TestCrossMerchant3233SiteMembers` 输出 token 与末行 `RESULT: PASS` | `XC_SITE_STATUS=409`、`XC_SITE_CODE=40904`、`XC_SITE_ROWS_ADDED=0`、`XC_SITE_IAM_BINDS=0`、`XC_SITE_AUDIT=1` | 不接 W1 → `XC_SITE_ROWS_ADDED` 变 1；守卫放在 IAM 调用之后 → `XC_SITE_IAM_BINDS` 变 1；漏审计 → `XC_SITE_AUDIT` 变 0 | dev |
| R3 | `bash scripts/verify-3233.sh r3` | `docs/evidence/3233/R3-merchant-members.txt` | exit 0；首行 provenance；`-run TestCrossMerchant3233MerchantMembers` 输出 token 与末行 `RESULT: PASS` | `XC_MM_STATUS=409`、`XC_MM_ROWS_ADDED=0`、`XC_MM_IAM_BINDS=0`、`XC_MM_AUDIT=1` | 不接 W2 → `XC_MM_ROWS_ADDED` 变 1；只拦 `new_users` 漏 `user_ids` → `XC_MM_ROWS_ADDED` 变 1 | dev |
| R4 | `bash scripts/verify-3233.sh r4` | `docs/evidence/3233/R4-invite-accept.txt` | exit 0；首行 provenance；`-run TestCrossMerchant3233Invite` 输出 token 与末行 `RESULT: PASS` | `XC_INVITE_STATUS=409`、`XC_INVITE_ROWS_ADDED=0`、`XC_INVITE_IAM_BINDS=0`、`XC_CALLBACK_STATUS=200`、`XC_CALLBACK_BINDS=0`、`XC_CALLBACK_INVITE_PENDING=1` | 不接 W3 → `XC_INVITE_ROWS_ADDED` 变 1 且 `XC_INVITE_IAM_BINDS` 变 1；回调当 500 → `XC_CALLBACK_STATUS` 变 500；回调误标 accepted → `XC_CALLBACK_INVITE_PENDING` 变 0 | dev |
| R5 | `bash scripts/verify-3233.sh r5` | `docs/evidence/3233/R5-technician-profile.txt` | exit 0；首行 provenance；`-run TestCrossMerchant3233TechnicianProfile` 输出 token 与末行 `RESULT: PASS` | `XC_TECH_STATUS=409`、`XC_TECH_ROWS_ADDED=0`、`XC_TECH_AUDIT=1` | 依赖 `users` 单行缓存而不查跨商户 → `XC_TECH_STATUS` 变 200 且 `XC_TECH_ROWS_ADDED` 变 1 | dev |
| R6 | `bash scripts/verify-3233.sh r6` | `docs/evidence/3233/R6-confirmation-session.txt` | exit 0；首行 provenance；`-run TestCrossMerchant3233Confirmation` 输出 token 与末行 `RESULT: PASS` | `XC_CONFIRM_STATUS=409`、`XC_CONFIRM_SITE_ROWS=0`、`XC_CONFIRM_MM_ROWS=0`、`XC_CONFIRM_IAM_BINDS=0` | 只接 `site_staff` 分支漏 `merchant_admin` → `XC_CONFIRM_MM_ROWS` 变 1；先 bind 再判 → `XC_CONFIRM_IAM_BINDS` 变 1 | dev |
| R7 | `bash scripts/verify-3233.sh r7` | `docs/evidence/3233/R7-read-scope.txt` | exit 0；首行 provenance；`-run TestMembershipTenantScope3233` 输出 token 与末行 `RESULT: PASS` | `SCOPE_MYROLES_SITES=1`、`SCOPE_MYROLES_CROSS_ROLES=0`、`SCOPE_OPERATOR_MEMBERSHIPS=1`、`SCOPE_OPERATOR_CROSS=0`、`SCOPE_STAFF_MERCHANT_ROWS=1`、`SCOPE_PLATFORM_SITES=2`、`SCOPE_EMPTY_TENANT_SITES=0` | 不加 tenant 过滤 → `SCOPE_MYROLES_SITES` 变 2、`SCOPE_OPERATOR_CROSS` 变 1；把平台角色也过滤 → `SCOPE_PLATFORM_SITES` 变 1；空 tid 放行全量 → `SCOPE_EMPTY_TENANT_SITES` 变 2 | dev |
| R8 | `bash scripts/verify-3233.sh r8` | `docs/evidence/3233/R8-inspection-report.txt` | exit 0；首行 provenance；脚本 `--fixture` 模式输出 token 与末行 `RESULT: PASS` | `XC_SCAN_ACCOUNTS=2`、`XC_SCAN_ROWS=3`、`XC_SCAN_MERCHANTS=2`、`XC_SCAN_READONLY=1`、`XC_SCAN_DB_WRITES=0`、`XC_SCAN_EXIT=0` | 只扫 `site_members` → `XC_SCAN_ROWS` 变 2；把单商户账号计入 → `XC_SCAN_ACCOUNTS` 变 3；脚本含写语句 → `XC_SCAN_DB_WRITES` 变 1 | dev |
| R9 | `bash scripts/verify-3233.sh r9` | `docs/evidence/3233/R9-build-smoke.txt` | exit 0；首行 provenance；`cd backend` 后构建与「全包编译、不执行用例」的编译冒烟退出码与末行 `RESULT: PASS` | `R9_BUILD_EXIT=0`、`R9_COMPILE_SMOKE_EXIT=0` | 新文件漏 import → 构建非 0；测试文件引用未定义符号 → 编译冒烟非 0 | dev |
| R10 | `bash scripts/verify-3233.sh r10` | `docs/evidence/3233/R10-site-create.txt` | exit 0；首行 provenance；`-run TestCrossMerchant3233SiteCreate` 输出 token 与末行 `RESULT: PASS` | `XC_SITE_CREATE_STATUS=409`、`XC_SITE_CREATE_CODE=40904`、`XC_SITE_CREATE_SITES=0`、`XC_SITE_CREATE_MEMBERS=0`、`XC_SITE_CREATE_ORGS=0`、`XC_SITE_CREATE_AUDIT=1`、`XC_SITE_CREATE_OK_STATUS=201`、`XC_SITE_CREATE_OK_MEMBERS=1`、`XC_SITE_CREATE_OK_ORGS=1` | 不接 W6 → `XC_SITE_CREATE_STATUS` 变 201 且 `XC_SITE_CREATE_MEMBERS` 变 1；守卫放在 `CreateOrganization` 之后 → `XC_SITE_CREATE_ORGS` 变 1（孤儿组织）；守卫过宽（同商户也拦）→ `XC_SITE_CREATE_OK_STATUS` 变 409；漏审计 → `XC_SITE_CREATE_AUDIT` 变 0 | dev |
| R11 | `bash scripts/verify-3233.sh r11` | `docs/evidence/3233/R11-read-callers.txt` | exit 0；首行 provenance；`r11` 定向运行五个既有用例（`TestResolveOperatorSiteID`、`TestInspectReturn_Damaged_SetsCurrentSiteID`、`TestAssessDamage_SetsCurrentSiteID`、`TestSubmitAssessment_Damaged_SetsCurrentSiteID`、`TestSubmitAssessment2532_*`），输出 token 与末行 `RESULT: PASS` | `XC_SITE_SCOPE_CALLERS=1`、`RED_CONFIRMED=1`、`PRIMARY_EQUALS_OPERATOR_SITE=1` | 漏 `assessment.go` 接线（保留 `h.db`）→ `TestSubmitAssessment2532_PrimaryBranchUnchanged` 红 → runner 按 `go test` 非 0 退出计算失败取值，且 `PRIMARY_EQUALS_OPERATOR_SITE` 缺失；用例仍用裸 `db`（F4/F5 未改）→ 同形红色；把 ctx 注入成 `database.SetTenantID` → 断言退化为 GORM 自动作用域（负例不再区分 S2），审计判红 | dev |

### Files（变更文件清单）

- `backend/handlers/cross_merchant_identity.go`
- `backend/handlers/site_member_common.go`
- `backend/handlers/merchant_member.go`
- `backend/handlers/staff_invite.go`
- `backend/handlers/iam_callback.go`
- `backend/handlers/technician_profile.go`
- `backend/handlers/confirmation_session.go`
- `backend/handlers/site.go`
- `backend/handlers/assessment.go`
- `backend/handlers/role.go`
- `backend/handlers/repair.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/cross_merchant_identity_3233_test.go`
- `backend/handlers/cross_merchant_site_create_3233_test.go`
- `backend/handlers/membership_tenant_scope_3233_test.go`
- `backend/handlers/staff_invite_2405_test.go`
- `backend/handlers/repair_site_1889_test.go`
- `backend/handlers/assessment_2532_test.go`
- `scripts/check-cross-merchant-identities.sh`
- `scripts/verify-3233.sh`
- `docs/evidence/3233/plan.md`
- `docs/evidence/3233/evidence.json`
- `docs/evidence/3233/R1-predicate.txt`
- `docs/evidence/3233/R2-site-members.txt`
- `docs/evidence/3233/R3-merchant-members.txt`
- `docs/evidence/3233/R4-invite-accept.txt`
- `docs/evidence/3233/R5-technician-profile.txt`
- `docs/evidence/3233/R6-confirmation-session.txt`
- `docs/evidence/3233/R7-read-scope.txt`
- `docs/evidence/3233/R8-inspection-report.txt`
- `docs/evidence/3233/R9-build-smoke.txt`
- `docs/evidence/3233/R10-site-create.txt`
- `docs/evidence/3233/R11-read-callers.txt`
- `docs/evidence/3233/pre-ready-3233.json`

*Model: DeepSeek V4.1 Flash 1017*



