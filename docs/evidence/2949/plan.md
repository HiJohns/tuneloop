## Accepted Plan (Rev 4) — #2949 收敛 `backend/{handlers,services,database}` 残留既有失败（批次 gate 恢复 0 FAIL）

Tags: bug, code:go, code:test

### Rev 4 变更说明（2026-12-06，Owner 裁定 A）

- **触发**：对齐 `origin/develop` 后 `merge-base` 已包含 `#2883`（fix 链 `24612fb36`→`2f0aa72f8`）对**同一夹具**
  （`backend/handlers/bind_migration_2879_test.go` 的 `SEND_STAFF_INVITE` actor）的修复，红段必然为绿，
  与 R8 的「父树红」前提相反（实测 `RED_EXIT=0` / `RED_BIND_FAILURE=PASS`）。
- **变更**：R8 的「父树」由 `merge-base(origin/develop, FIX_SHA)` 统一为 **claim base
  `aca24053315949e86c9ee1096e6b86c6b7cf644d`**（`docs/evidence/2949/claim-base.json` 的 `base_sha`，
  与 §1 item 5/6 的前提核对同源）。runner 的 R8 红段基线默认改为：优先读 claim-base.json 的
  `base_sha`（`R8_BASE_SHA`），缺失时回落 `merge-base`。
  **作用域限定**：R1–R4 的红段树与 R6/R7 的作用域 diff **仍用 `merge-base`**——若把全局
  `BASE_SHA` 一起切到 claim base，trunk 自 claim 以来的改动会整批计入 `NON_TEST_CHANGED`
  （实测该区间有 880 条非测试路径），R6 的 10 文件集断言立即失效。
- **未改动**：R8 的 20 个 token 名称与期望值、R1–R7 全部 token、实现文件集（10 个测试文件 + `scripts/verify-2949.sh`）、矩阵行数。
- **附带（非合同，P6 必需）**：`### Files` 的**证据产物**清单补登 `docs/evidence/2949/claim-base.json`——该文件由 claim
  工作流生成、在本分支已 tracked；本轮 fix 提交位于证据提交之后，未登记会让 pre-ready P6 报
  「changed files not declared in the plan」。此项只登记既有产物，**不增删实现文件、不改任何 token/期望/负例**。
- **归因记录（Decision Lock）**：F7 的「actor 换成商户管理员」修订**已由 `#2883` 在 trunk 落地**；
  本单在该文件只保留 3 行注释、两处 `t.Logf`（产出 `BIND_SEND_INVITE_*`）与
  `TestBindMigration2879_SiteAdminDoor` 反向守卫。R8 的红段因此只能在 claim base 上取证。

> **Rev 3 说明（回应第 2 份 `## Escalation Packet` 的 3 项请求 + 1 项新变更点的验收补齐）**
>
> | # | 缺口 | 裁定 | 落点 |
> |---|---|---|---|
> | A | `### Files` 漏 `backend/handlers/bind_migration_2879_test.go`，而 R6 把 `TEST_GO_CHANGED` 钉死为 9 | **接受**：Files 增列该文件（→ 10 个 `_test.go` + 1 个脚本）；R6/G0/§5 的 `TEST_GO_CHANGED` 改为 `10`，负例改为「非 10」/「预期文件集缺失或多余」 | §2.1 F7、§3 R6/R8、§4 R6/R8、§5 R6/R8、§9 D11/D13、`### Files` |
> | B | §6 的 `BASELINE_FAIL_COUNT 至少 11` 与批次实测（7）矛盾：`KEEP_TEST_DB=1` + handlers 先克隆模板库后，`TestBulkImportIAMRole2540` / `TestWarningWebhookRouting` 在 baseline 段反而通过 | **接受**：判定改为 `BASELINE_FAIL_COUNT=实测值`（本轮 7），**不再**要求「至少 11」；真正的判据是 `FULL_SUITE_EXIT=0` / `FAIL_COUNT=0` / `FULL_GATE_NEW_FAILURES=0`。理由：baseline 计数受测试库生命周期影响，把它当阈值等于把本单要消除的环境噪声重新钉成验收面 | §6 |
> | C | 2879 两条 `SEND_STAFF_INVITE` 子用例（`BindFailure` + `BusinessBranch`）红在 `#2934` 的 business_role 门控（403/40301），属 D10「夹具形状过期」 | **接受在本单内修，且判为 F7（新变更点）**：**把 actor 换成商户管理员口径**（`tenant==org` + `OWNER`，见 D12），**断言一字不改**（仍要 400/40002/bindmsg 文案）。**不**选「按 #2934 断言 403/40301」：那会让 `SendStaffInvite` 的绑定分支在本仓彻底失去覆盖（该 403 已由 `backend/handlers/site_member_2934_test.go:274-281` CASE 3 覆盖），等于用降覆盖换绿证 | §0 第 9 行、§2.1 F7、§3 R8、§4 R8、§5 R8、§9 D12 |
> | D | （Architect 主动补齐）C 新增了一个变更点，但原计划只有 R1–R7，没有该变更点的行级红/绿证据 | **新增 R8**：父树红 / HEAD 绿的定向回放 + `SEND_STAFF_INVITE` 的实际 400/40002 token + **反向守卫**「site_admin 仍被 #2934 挡在绑定之前（403/40301）」，证明 actor 切换是修正夹具形状而非放宽验收 | §3 R8、§4 R8、§5 R8、§7、§8、§2.1 F7 |
>
> **claim base 更新（Rev 3 实测）**：`git merge-base origin/develop origin/issue-2949` = `aca24053315949e86c9ee1096e6b86c6b7cf644d`
> （Rev 2 记的 `e040636f1` 已被 `#2934` / `#2951` / `#2971` 等合入刷新；本单分支已包含这些合入，
> `backend/handlers/bind_migration_2879_test.go` 的 `#2951` 重构也在其中）。§1 的开工基线复核按新 base 表述。
>
> **实现起点提醒（Rev 3）**：本轮**有**遗留分支——`origin/issue-2949` @ `227426c5d` 已含 F1/F1b/F2/F3/F4/F5/F6 与
> `scripts/verify-2949.sh` 的 r1–r6。`/work` 必须先 `plan-source.sh --issue 2949 --fresh` 对齐 Rev 3，然后：
> (1) 在既有分支上补 F7 + r8；(2) 把 r6 的 `TEST_GO_CHANGED` 改 10；(3) 重跑 r1–r8；(4) 跑批次 gate 回填 `source_tree`；
> (5) 生成 `evidence.json` / `work-summary.md` / `baseline-diff.md` 并跑 r7。**不要**重跑已绿的 F1–F6 实现。

> **Rev 2 说明（回应第 1 份 `## Escalation Packet` 的 3 项 plan_gap，逐项裁定；Rev 3 保持有效）**
>
> | # | 缺口 | 裁定 | 落点 |
> |---|---|---|---|
> | A | `### Files` 漏 `backend/services/webhook_1909_test.go`，导致 R3 的 `WEBHOOK_SENT` 无产出点、R6 的 `TEST_GO_CHANGED` 期望值（8）自相矛盾 | **接受**：Files 增列该文件；R6/G0 期望改为 9（`SCRIPT_ADDED=1` 不变；**Rev 3 再改为 10**，见上表 A），负例改为「非 8→9 的漂移」 | §2.1 F5、§3 R3/R6、§4 R3/R6、§5 R3/R6、`### Files` |
> | B | `TestAccountMergeSiteVariant_2794/missing_site_row` 是**计划未登记的既有红**：`require.NoError(migrateMergedAccountLocal(...))` 与 #2747 的「损坏输入拒绝」冲突，与 F1「`missing_site_row` 逐字不动」互斥 | **选 A（测试口径过期，翻转为 fail-closed 断言）**，不改生产代码。理由见 §2.1 F1b：`#2747` 计划已明文裁定「`site_members` 行指向不存在的 `sites` 行 → `resolveUserCache` 仍返回错误（不猜归属）」，因此「合并必须成功并保留孤儿行」的旧断言过期；翻转后仍钉住「孤儿行留在退役账号、Y 未迁移、X 未 obsolete」四条不变量，不放宽 | §0 第 8 行、§2.0 第 4 行、§2.1 F1b、§3 R1、§4 R1、§5 R1 |
> | C | D5 的「`RunMigrations` 整链重放」在空库上必失败（`20260630003_add_appeal_fields` 先 `ALTER TABLE appeals`，而 `appeals` 由更晚的 `20260706002_add_appeals_table` 创建；与 #2342 同源） | **接受** dev 已取证的「先 `AutoMigrate(&models.Appeal{})` 再 `RunMigrations`」前置，但**加两道守卫**：`DRILL_APPEALS_COLUMNS_MISSING=0`（对齐 `20260706002_add_appeals_table.up.sql` 声明的 26 列）+ `DRILL_SCHEMA_VERSION_MATCHES_DIR=1`（`schema_migrations` 最高版本 == 迁移目录最高版本），并登记 `DRILL_PRECREATE_TABLES=appeals`。不接受「抽共享 shim 包」（Rule of Three + `package database` ↔ `handlers/testfixtures` 导入环），理由与证据见 D5b | §2.1 F6、§3 R4、§4 R4、§5 R4、§9 D5b |
>
> **实现起点提醒（Rev 2 时期的历史记录，已被上文 Rev 3 的起点提醒取代）**：Rev 2 发布时无遗留分支（`git branch -a --list '*2949*'` 为空）；Rev 3 起 `origin/issue-2949` 已存在且含 F1–F6，请以上文 Rev 3 起点提示为准。

> **Architect 裁定摘要（Rev 1 保持有效）**
>
> 1. **本单是「用例/夹具口径未跟上生产语义 + 测试库/演练库自举缺失」，不是放宽断言，也不改生产代码。**
>    10 处残留失败分五类：(a) 中文文案（#2827）后的英文断言过期；(b) 角色派生（#2626 D4）后的主角色期望过期；
>    (c) 测试/夹具依赖「环境里恰好存在某个库/表/模板」而非自举（#2341 模板库、#2643 演练库）；
>    (d) 损坏输入拒绝（#2747）后的「合并必须成功」断言过期（Rev 2 新增）；
>    (e) 角色门控（#2934）先于绑定生效，而用例 actor 用了被门控拒的角色 → 拿不到想断言的 400/40002（Rev 3 新增）。
> 2. **`TestAccountMergeSiteVariant_2794/granted` 的期望必须是 `repair_technician`**：该子用例自己把
>    `site_members.roles` 播成 `["site_member","repair_technician"]`，而 #2626 D4 的优先级是
>    `merchant_admin > site_admin > repair_technician > merchant_staff > site_member`；`users.role` 是派生主角色，
>    当前实现（`handlers/user_cache.go:64-140` → `services.DeriveRoles`）必然给出 `repair_technician`。
> 3. **2116 / 2229 的英文文案断言是 #2827 之前的遗留**：生产文案现为「当前状态无法完成维修」
>    （`handlers/repair_service.go:1552`）与「请填写原因」（`:901`）。断言改为中文关键短语，**码值断言不动**（40900 / 400）。
> 4. **`TestSyncUsers_ScopeFilter` 的红是夹具形状，不是生产缺陷**：#2767 D1/D3 规定本地 tenant 由用户自己的组织派生，
>    网点 org 经 `sites.org_id → sites.tenant_id` 解析（`handlers/iam_proxy.go:955-975`）；本用例的 IAM 侧子网点 org
>    在本地没有 `sites` 行 → `derivedTenant(childOrg) != callerTenant` → 整行只读跳过（fail-closed）→ `synced=0`。
>    修法是补 1 行 `sites`（tenant=merchantOrg，org=childOrg）让夹具回到生产形状；**不改** `tenantIDForOrg` 与守卫。
> 5. **services 两条用例（2540 / 1909）必须自举测试库**：现状分别红在「库不存在」与「库在但缺 `merchants` 表」，
>    两者都是「环境/前序用例决定本用例能否跑」。修法：库缺失则建库（沿用 `#2360` / `#2361` 的 `CREATE DATABASE` 口径），
>    并把用例真正触达的表（`merchants` / `site_members` / `notifications`）纳入 `AutoMigrate`，**不跳过**。
> 6. **`database` 的 5 条 P4 批 1 演练用例必须自举「迁移链构建的演练库」**（Rev 2 落地方式见上表 C / D5b）。
> 7. **生产代码零改动**（R6 钉死）；本单交付物 = `docs/evidence/batch/2026-12-03-2949/full-gate.txt` 的
>    `FULL_SUITE_EXIT=0 FAIL_COUNT=0 PANIC_COUNT=0`，让看板 #2450 能产出 0 FAIL。
> 8. **若全量 gate 仍爆出与本单无关的既有失败**：同属「断言过期 / 测试库不自举」两类 → 本单内一并修；
>    需要改生产语义或产品决策 → `scripts/escalation_router.sh --cause plan_gap` 回 Architect，禁止把红写成本单通过。

### 0. 现状判定（Rev 3 claim base `aca24053315949e86c9ee1096e6b86c6b7cf644d`；Rev 2 时为 `e040636f18f74bcc9b20e31a1498bdcc8818680d`，逐行核对）

| # | 用例 | 位置 | 现状期望 | 实际 / 根因 |
|---|---|---|---|---|
| 1 | `TestAccountMergeSiteVariant_2794`（`granted`） | `backend/handlers/account_merge_2794_test.go:326` | `users.role == "site_member"` | `repair_technician`：夹具自播 `roles=["site_member","repair_technician"]`，`resolveUserCache` → `DeriveRoles` 按 #2626 D4 取 `repair_technician`（`services/role_derive.go:68-74,195-208`） |
| 2 | `TestComplete2116_ShippingDirectBlocked` | `backend/handlers/repair_service_receive_2116_test.go:139` | message 含 `current status` | 生产文案为「当前状态无法完成维修」（`handlers/repair_service.go:1552`，中文化于 #2827 `427b66f09`） |
| 3 | `TestReassignRepairService_2229_Validation`（step 1） | `backend/handlers/repair_service_reassign_2229_test.go:134` | message 含 `reason` | 生产文案为「请填写原因」（`handlers/repair_service.go:901`，同上 #2827） |
| 4 | `TestSyncUsers_ScopeFilter` | `backend/handlers/iam_proxy_test.go:657` | `synced == 1` | `synced=0`：`derivedTenant(childOrgID)=childOrgID`（本地无 `sites` 行）≠ `tenantID` → `skipped_out_of_tenant`（#2767 D1/D3） |
| 5 | `TestBulkImportIAMRole2540` | `backend/services/bulk_import_accounts_2540_test.go:124` | `InitDB` 成功 | `FATAL: database "tuneloop_test_2940" does not exist`（库由别处创建/删除，用例不自举） |
| 6 | `TestWarningWebhookRouting` | `backend/services/webhook_1909_test.go:57`（helper `services/email_1898_test.go:27`） | 建 `models.Merchant` 成功 | `relation "merchants" does not exist`：helper 只 `AutoMigrate(SystemSetting, Warning)`，却查询/写入 `merchants`、`site_members`、`notifications` |
| 7 | `TestTenantIDP4Batch1{MigrationUp,MigrationDown,DriftFailsFast,StartupValidation,TenantScope}` | `backend/database/tenant_id_p4_batch1_2643_test.go:216` | 从环境库 `public` 复制 9 表形态 | `drill fixture missing public.brand_configs — the test template must be built from the migration chain (TENANT_ID_DRILL_STRICT)`：环境库不是迁移链构建的 |
| 8 | `TestAccountMergeSiteVariant_2794`（`missing_site_row`，**Rev 2 新增登记**） | `backend/handlers/account_merge_2794_test.go:372` | `require.NoError(migrateMergedAccountLocal(...))` + 三条 `MISSING_SITE_*` 计数 | `site lookup <orphanSiteID> for user <X>: record not found`：#2747 明文裁定「成员行指向不存在的网点 → `resolveUserCache` 返回错误（不猜归属）」，`migrateMergedAccountLocal` 在 `reconcileUserCache(tx, fromUser.ID)` 处返回错误 → 事务回滚 → 合并整体失败；`migrateSiteMembers` 的 skip 分支（`account_merge.go:486-491`）不改变这一点 |
| 9 | `TestBindMigration2879_BindFailure/SEND_STAFF_INVITE` 与 `TestBindMigration2879_BusinessBranch/SEND_STAFF_INVITE`（**Rev 3 新增登记**） | `backend/handlers/bind_migration_2879_test.go:238-252`（BindFailure 断言行：`status != 400` / `code != 40002` / `message != want()`）、`:336-346`（BusinessBranch 同上） | actor = `bind2879FixtureData.admin`（`Role:"ADMIN"` + `site org ≠ tenant`）→ 期望 400 + 40002 + bindmsg / 业务文案 | 实际 403 + 40301 +「仅商户管理员可创建/邀请，请提交申请」：`handlers/staff_invite.go:440-449` 在任何 DB/IAM/绑定动作之前调用 `siteAdminDirectCreateDenied`（`handlers/user_role_2934.go:29-33`，#2934），而该 actor 的 business_role 由 `tid != oid && role == "ADMIN"` 派生为 `site_admin`（`middleware/iam.go:655-670`）→ 门控先于绑定，两条用例都拿不到 400。`#2934` 于 `origin/develop` 已合入（`8c2faf5dc`），故 baseline 同红 |

> 交叉事实：`scripts/verify-2643.sh:73-80` 把演练环境固定成 `TUNELOOP_DB=tuneloop_test_template`（迁移链构建的模板库），
> 说明 #2643 的设计前提就是「迁移链构建的库」，但**用例自身没有把该前提变成自举动作**；全量 `go test ./...` 一旦
> 继承 `TENANT_ID_DRILL_STRICT=1` 就 Fatal。本次把前提内化到用例（第 7 条 / F6）。
> 第 8 条的冲突来源：`migrateSiteMembers` 对缺站点的行是「跳过 + 留在退役账号」（#2794 B2.3），
> 但随后的 `reconcileUserCache(X)` 按 #2747 对该行硬失败。两者只在「物理缺行」时冲突，而生产 schema 有
> `site_members → sites` FK，物理缺行不可发生 → 属**损坏输入**分支，不构成本单的生产语义变更。
> 第 9 条**不是**生产语义问题：`#2934`（`8c2faf5dc`）是 Owner 在 #2810 的裁定「网点管理员只能申请、不能直建/直发邀请」
> （O-06），门控在 `SendStaffInvite` 内部、早于任何绑定动作，属**正确生产行为**；红的是 2879 的夹具 actor
> （用例想看「绑定失败走 40002」，却用一个会被角色门控先拒的 actor）。修法见 F7 / D12，断言不动。

### 1. Input Truth & Tool Preflight

- **Source of truth（生产语义，按此判定「谁过期」）**
  1. 角色派生唯一实现：`backend/services/role_derive.go`（#2626 D1/D4 优先级表）、`backend/handlers/user_cache.go:64-140`（`users.role` = 派生主角色）。
  2. 文案：`backend/handlers/repair_service.go:1552`（完成维修）、`:901`（转派原因），中文化提交 `427b66f09`（#2827）。
  3. 同步归属：`backend/handlers/iam_proxy.go:955-975`（`tenantIDForOrg`）、`:1011-1056`（#2767 D1/D2/D3）。
  4. 迁移链执行器：`backend/database/db.go:247-274`（`RunMigrations`，`MIGRATION_PATH` 可覆盖）；链内顺序缺陷与幂等 shim 见 D5b。
  5. 测试库生命周期：#2341 模板库（`backend/handlers/testfixtures/template.go`）、#2360/#2361 的 `CREATE DATABASE` 自举口径。
  6. 损坏输入拒绝：#2747 计划评论文本「`site_members` 行指向不存在的 `sites` 行 → `resolveUserCache` 仍返回错误（不猜归属）」+ `backend/handlers/user_cache.go:77-81`。
  7. 网点管理员门控（**Rev 3**）：判据唯一 `handlers/user_role_2934.go:29-33`（`middleware.GetBusinessRole(ctx) == BusinessRoleSiteAdmin`），
     拒绝点 `handlers/staff_invite.go:440-449`（早于 `hasSiteAccess` / 绑定 / IAM）；business_role 派生优先级
     `middleware/iam.go:655-670`（#2687：`tid == oid && (OWNER|ADMIN)` → `merchant_admin`；`tid != oid && ADMIN` → `site_admin`）。
     对应 403 已被 `backend/handlers/site_member_2934_test.go:274-281`（CASE 3）覆盖，**本单不重复该断言面**。
- **门禁环境契约（所有重命令共用；可覆盖，须在 Work Summary 记录实测值）**：
  `POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust`，
  `TUNELOOP_DB=TUNELOOP_TEST_DB=tuneloop_test_2949`（隔离测试库），批次 gate 额外 `KEEP_TEST_DB=1`（见 §6）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，先回 Architect）**
  1. `cd backend && TUNELOOP_TEST_DB=tuneloop_test_2949_base go test ./handlers -run '^(TestAccountMergeSiteVariant_2794|TestComplete2116_ShippingDirectBlocked|TestReassignRepairService_2229_Validation|TestSyncUsers_ScopeFilter)$' -count=1 -v` 在 claim base 上 4 FAIL（含 2794 的 `granted` 与 `missing_site_row` 两个子用例）。
  2. `cd backend && TUNELOOP_TEST_DB=tuneloop_test_2949_absent go test ./services -run '^TestBulkImportIAMRole2540$' -count=1 -v` 在 claim base 上 FAIL（库不存在）。
  3. `cd backend && TUNELOOP_TEST_DB=<已存在但无业务表的库> go test ./services -run '^TestWarningWebhookRouting$' -count=1 -v` 在 claim base 上 FAIL（`merchants` 不存在）。
  4. `cd backend && TENANT_ID_DRILL_STRICT=1 TUNELOOP_TEST_DB=<同上空库> go test ./database -run '^TestTenantIDP4Batch1' -count=1 -v` 在 claim base 上 5 FAIL（`drill fixture missing public.*`）。
  5. claim base 必须是 `aca24053315949e86c9ee1096e6b86c6b7cf644d`（`git merge-base origin/develop origin/issue-2949`，Rev 3 实测；Rev 2 记的 `e040636f1` 已被 #2934 等合入刷新）；若 `origin/develop` 再前移且改动了本单 10 个测试文件 → 先核对再动手，不匹配回 Architect。
  6. `cd backend && TUNELOOP_TEST_DB=tuneloop_test_2949_bind go test ./handlers -run '^(TestBindMigration2879_BindFailure|TestBindMigration2879_BusinessBranch)$' -count=1 -v` 在 claim base 上 2 FAIL（`SEND_STAFF_INVITE`：`HTTP 403, want 400` / `code 40301, want 40002`）。不红 → 说明 `#2934` 门控或 `SendStaffInvite` 已被改动，停止 F7 分支并回 Architect。
- **损坏输入拒绝**
  - claim base 上上述 4 组**不红** → 回 Architect（可能已被别的批次修掉）。
  - 生产文案已被改回英文 / `businessRolePriority` 的 `repair_technician` 优先级被改动 → 停止本单对应用例分支，回 Architect 重定口径。
  - `resolveUserCache` 对悬空 `site_members` 行不再返回错误（#2747 规则被改） → F1b 的前提失效，停止该子用例分支并回 Architect。
  - 演练库整链重放失败（`RunMigrations` 报某个迁移文件错误，且不是 `appeals` 建表序）→ 记录 `DRILL_DB_BUILD=FAIL:<file>` 并用 `escalation_router.sh --cause plan_gap` 回 Architect，**禁止**改成 skip 出绿证。
  - claim base 上 2879 两条**不红**（#2934 门控被移除，或 actor 已经是商户管理员口径）→ 停止 F7 分支并回 Architect，**禁止**把 F7 写成「顺手改一下再收口」。
- **工具盲区（显式登记）**
  1. 红/绿对照必须在**父提交树**（`git merge-base origin/develop HEAD`，Rev 3 即 `aca2405331`）跑：执行器用
     `git worktree add --detach tmp/verify-2949-base <merge-base>`，结束后 `git worktree remove --force`，不留脏树。
  2. `t.Logf` 仅在 `-v` 下出现 → 所有证据 run 带 `-v`；证据 token 用 `t.Logf`/`fmt.Printf` 双通道输出。
  3. 重命令（`go build` / `go test` / `RunMigrations` 触发的 DDL）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁）。
  4. 测试 DDL 只落在**一次性/专用测试库**：新建 `tuneloop_test_*` 与 `<base>_p4drill`，逐用例 scratch schema 结束即 `DROP SCHEMA ... CASCADE`；
     **不触碰** dev / 预生产 / 生产库定义（DB 写红线）。
  5. 全量套件必须 `-p 1` 串行（多包共用测试库名，并行会互相 drop 表）——与 #2940 证据口径一致。
  6. 演练库首次构建要重放 224 个迁移（一次性，`sync.Once` 进程内共享），耗时计入 gate 预算。
  7. `scripts/verify-2949.sh` 每次 run 使用 **per-row 唯一**测试库名（如 `tuneloop_test_2949_r1`），结束后 best-effort
     `DROP DATABASE`（失败只 WARN、不改变结论）；演练库 `<base>_p4drill` 按 D9 保留。
  8. `handlers/testfixtures` 的幂等迁移 shim（#2342）**无法**被 `package database` 的内测引用（`testfixtures` → `database` 导入环），
     故 F6 走「预建表 + 整链重放 + 形状守卫」路线（D5b），不复制 shim 规则。
  9. **R6 的作用域口径（Rev 3）**：`scripts/verify-2949.sh r6` 用 `git diff --name-only "$BASE_SHA".."$FIX_SHA"`，
     默认 `FIX_REF=HEAD`。证据提交一旦落在 HEAD，`docs/evidence/**` 会被误判成 `NON_TEST_CHANGED`。
     Rev 3 钉死两点：(a) `docs/evidence/2949/*` 与 `docs/evidence/batch/*` 归入 `EVIDENCE_CHANGED`（不参与 `NON_TEST_CHANGED`）；
     (b) 用**预期文件集**代替纯计数（见 F7/R6 的 `EXPECTED_TEST_FILES_MISSING` / `UNEXPECTED_TEST_CHANGED`）。
     这样 r6 在「fix 提交」或「fix + 证据提交」两种 HEAD 上都给出同一结论，不再依赖先跑 r6 后提交证据的顺序。
 10. **R8 的红段与绿段必须用不同测试库名**（`tuneloop_test_2949_r8red` / `tuneloop_test_2949_r8`），与 R1/R2 同口径
     （`bind2879Fixture` 会写 `sites` / `users` 行，共用库会互相污染）。

### 2. 逐用例修正（断言只升不降）

#### 2.0 被翻转的既有断言（强制清单，语义变更）

| 文件:行 | 旧期望（historical_baseline） | 新期望（target_semantics） | 理由 |
|---|---|---|---|
| `backend/handlers/account_merge_2794_test.go:326` | `gotY.Role == "site_member"` | `gotY.Role == "repair_technician"` | #2626 D4 优先级：`repair_technician > site_member`；夹具 `roles` 同时含两者 |
| `backend/handlers/repair_service_receive_2116_test.go:139` | message 含 `current status` | message 含 `当前状态无法完成维修` | 生产文案中文化（#2827 `427b66f09`，`repair_service.go:1552`） |
| `backend/handlers/repair_service_reassign_2229_test.go:134` | message 含 `reason` | message 含 `请填写原因` | 生产文案中文化（#2827，`repair_service.go:901`） |
| `backend/handlers/account_merge_2794_test.go:372`（**Rev 2**） | `require.NoError(migrateMergedAccountLocal(...))`（合并必须成功，孤儿行留在退役账号） | `require.Error(...)` + 错误串含 `site lookup`（损坏输入拒绝 → 事务回滚） | #2747 明文裁定「成员行指向不存在的网点 → 返回错误，不猜归属」；`migrateSiteMembers` 的 skip 分支之后仍会被 `reconcileUserCache(X)` 拒绝 |

> 除上表 4 处外，其余断言（码值 40900 / 400 / `GRANTED_ROLES_HAS_REPAIR_TECH` / `UNGRANTED_*` / `MISSING_SITE_MIGRATED` /
> `MISSING_SITE_ROWS_KEPT` / `MISSING_SITE_MERCHANT_KEPT` 等）**逐字保留**；本单不得以「放宽」方式让红转绿
> （例如把包含判断改成非空判断、把计数断言删掉）。

#### 2.0b 非断言翻转的夹具修正（Rev 3 / F7，**与本表区分**）

F7 **不改任何断言**：2879 的 14 条绑定分支仍要求「HTTP 400 + code 40002 + `bindmsg` 文案 + 无原始短语泄漏」，
8 条业务分支仍要求 `wantCode` / `wantMsg` 逐字相等。改的只是 `SEND_STAFF_INVITE` 两条用例的 **actor 口径**：
从「网点管理员」（`Role:"ADMIN"` + `site org ≠ tenant`，会被 #2934 在绑定前拒掉）换成「商户管理员」
（`Role:"OWNER"` + `org == tenant`，`#2687` 白名单口径 → `merchant_admin`），使用例真正落到它想验证的绑定分支。
若把 F7 写成「接受 403」「把断言改成 `status != 200`」，即属**放宽验收** → REJECT（见 R8 负例）。

#### 2.1 修正矩阵

| # | 用例 | 修正 | 保持（不放宽） | 新增防线 |
|---|---|---|---|---|
| F1 | `TestAccountMergeSiteVariant_2794`（`granted`） | `GRANTED_Y_ROLE` 期望翻转（见 2.0），注释注明 #2626 D4 | 迁移行数、`users.roles` 含 `repair_technician`、`ungranted` 子用例逐字不动 | `t.Logf("GRANTED_ROLES=%v")` 记录完整镜像集（`GRANTED_Y_ROLE` token 已有） |
| F1b | `TestAccountMergeSiteVariant_2794`（`missing_site_row`，**Rev 2**） | `require.Error` + 断言错误串含 `site lookup`；保留三条 `MISSING_SITE_*` 计数断言；新增 `MISSING_SITE_X_STATUS` 断言（`X.status != "obsolete"`，证明事务回滚、未半提交） | `MISSING_SITE_MIGRATED=0`、`MISSING_SITE_ROWS_KEPT=1`、`MISSING_SITE_MERCHANT_KEPT=1` 与「无 panic / 无半迁移」语义 | `t.Logf("MISSING_SITE_MERGE_ERR=1")`、`t.Logf("MISSING_SITE_X_STATUS=%s")`；注释引用 #2747 裁定与 §9 D3b |
| F2 | `TestComplete2116_ShippingDirectBlocked` | 文案断言改中文（见 2.0） | `40900`、shipping 直达完成被拒 | 断言 message **不含** `success`（防止文案被改回英文而再次说谎）；`t.Logf("COMPLETE_SHIPPING_MSG=%s")` |
| F3 | `TestReassignRepairService_2229_Validation` | step 1 文案断言改中文（见 2.0） | step 2–6（403 / 40003 / 40003 / 40002 / 409）与 HTTP 码 | `t.Logf("REASSIGN_VALIDATION_HTTP=%d")`（step 1 实际码）+ 断言码值仍为 400 |
| F4 | `TestSyncUsers_ScopeFilter` | ① 先按固定 seed email 清理本用例自己的遗留 `users` 行（`inscope@test.com` / `outscope@test.com`，幂等）；② 在断言前 seed `tenants(merchantOrgID)` + `sites(id=uuid, tenant_id=merchantOrgID, org_id=childOrgID, name="child-site")`（`testfixtures.SeedTenantFK` + `db.Create(&models.Site{...})`） | `synced==1`、`skipped==1`、in-scope 用户落库、out-of-scope 用户不落库 | 新增断言：in-scope 用户 `site_members` 恰好 1 行且 `site_id` = 该 site（证明走的是网点派生而不是「恰好租户相同」） |
| F5 | `TestBulkImportIAMRole2540` + `TestWarningWebhookRouting` | 新增测试专用 helper `backend/services/testdb_2949_test.go`：`ensureServiceTestDB2949(t)` = 按 `TUNELOOP_TEST_DB`（回退 `TUNELOOP_DB`，再回退 `tuneloop`）解析库名 → 连 `postgres` 维护库 → 缺库则 `CREATE DATABASE`（`#2360`/`#2361` 同口径）→ `database.InitDB`；`setupWarningEmailTestDB` 改为调用它并把 `AutoMigrate` 扩到 `SystemSetting, Warning, Merchant, SiteMember, Notification`（用例真实触达的表：`services/webhook.go:216-238`、`services/warning_notification.go:69-90`）；`TestBulkImportIAMRole2540` 仅把 `database.InitDB(database.LoadConfig())` 换成该 helper。**`WEBHOOK_SENT` token 必须在 `backend/services/webhook_1909_test.go` 内由 `TestWarningWebhookRouting` 计算并打印**（Rev 2：该文件已登记进 `### Files`） | 2540 的 bind payload 断言（`STAFF/ADMIN`、`BUSINESS_ROLE_AS_IAM=0`）、1909 的「商户机器人优先 / 无配置不发」三段断言 | 两个用例都打印 `SVC_DB=<name>` + `SVC_DB_CREATED=<0或1>`；禁止把「缺库/缺表」当 skip（2540 原本已规定 skip 视为 FAIL）；只有 postgres 维护库本身连不上（基础设施不可用）才允许 skip，且 R3 的 `GREEN_SVC_BULK` / `GREEN_SVC_WEBHOOK` token 会拒收 skip |
| F6 | `TestTenantIDP4Batch1*`（5 条） | 新增 `p4EnsureDrillDB(t)`：库名 `<base>_p4drill`（`base` = `TUNELOOP_TEST_DB` → `TUNELOOP_DB` → `tuneloop`，非 `[a-z0-9_]` 归一，长度截断 63）→ 连 `postgres` 缺库则建库 → **Rev 2 前置**：`AutoMigrate(&models.Appeal{})` 后设 `MIGRATION_PATH` 为 `<abs>/migrations`（探针 `./migrations`、`../database/migrations`）→ `RunMigrations` 整链重放（`sync.Once` 进程内一次，失败保存错误供各用例 `t.Fatalf`）→ **Rev 2 守卫**：`schema_migrations` 最高版本必须等于迁移目录最高版本（`DRILL_SCHEMA_VERSION_MATCHES_DIR=1`），且 `public.appeals` 的列集合必须覆盖 `20260706002_add_appeals_table.up.sql` 声明的 26 列（`DRILL_APPEALS_COLUMNS_MISSING=0`）；`p4OpenScratch` 改为在该库建 scratch schema 并返回其句柄；打印 `DRILL_DB=<name>`、`DRILL_MIGRATIONS_APPLIED=1`、`DRILL_PRECREATE_TABLES=appeals`、`DRILL_DB_SUFFIX=_p4drill` | `p4SeedDrillFixture` 的「public 缺表 → `t.Fatalf`」**保留**（现在是自举后的不变量）；strict 语义（连不上即 Fatal）不变；5 条用例的 R2–R5 断言逐字不动 | 新增 token `DRILL_APPEALS_COLUMNS_MISSING=0`、`DRILL_SCHEMA_VERSION_MATCHES_DIR=1`、`DRILL_PRECREATE_TABLES=appeals`；库名解析收敛到 `p4DrillDBName()` 单点（禁止两处各写一份）；若整链重放再遇第二个顺序缺陷 → 允许新增预建项，但必须同步 `DRILL_PRECREATE_TABLES` 与 Work Summary（禁止静默加） |
| F7（**Rev 3**） | `TestBindMigration2879_BindFailure` / `_BusinessBranch`（`SEND_STAFF_INVITE` 两条） | ① 在 `bind2879FixtureData` 增 `merchantAdmin()`：`testutil.TestActor{TenantID: fx.tenantID, OrgID: fx.tenantID, UserID: fx.adminUser, Role: "OWNER", SysPerm: -1, CusPerm: -1}`，注释注明 #2687（`tid == oid && (OWNER|ADMIN)` → `merchant_admin`）与 #2934（门控只拒 `site_admin`）；② 把 `bind2879BindCases` / `bind2879BusinessCases` 里 `SEND_STAFF_INVITE` 的 `actor` 从 `bind2879FixtureData.admin` 换成 `bind2879FixtureData.merchantAdmin`（`BizCase` 里的局部 `admin` 变量同步）；③ 在这两条子用例内打印 `BIND_SEND_INVITE_HTTP/CODE`、`BIZ_SEND_INVITE_HTTP/CODE`（`t.Logf`，仅 `key == "SEND_STAFF_INVITE"` 时）；④ 新增 `TestBindMigration2879_SiteAdminDoor`：用 `fx.admin()`（site_admin）打同一路由，断言 `403 + 40301 + siteAdminDirectCreateDenialMessage`，打印 `BIND_SEND_INVITE_SA_HTTP/SA_CODE` | 14 条绑定分支的 `400 / 40002 / want()` / 无原始短语泄漏 / 有中文；8 条业务分支的 `wantCode` / `wantMsg` / `BIZ_BINDMSG_PREFIX=0`；`require.Len(cases, 14)` 与 `require.Len(biz, 8)`；`TestBindMigration2879_RejectInviteOptionalBody` 不动 | 新增反向守卫（`TestBindMigration2879_SiteAdminDoor`）：证明 #2934 门控仍在、actor 切换是修夹具而不是绕过门控；`BIND_400=14` / `BIND_40002=14` / `BIND_MSG_FROM_BINDMSG=14` / `BIZ_BASELINE_CODE=8` 里任一不足即说明「门控仍先拒」或「业务分支被 bindmsg 夺走」 |

### 3. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 handlers 文案/角色/损坏输入断言（F1–F3、F1b） | `backend/handlers/account_merge_2794_test.go` `backend/handlers/repair_service_receive_2116_test.go` `backend/handlers/repair_service_reassign_2229_test.go` `scripts/verify-2949.sh` | `bash scripts/verify-2949.sh r1` | 父树（`merge-base origin/develop HEAD`）= 红；修后 HEAD = 绿 | 后端（`backend` 模块，`go test ./handlers -run`） | 红段 4 条 FAIL，绿段 4 条 PASS；`GREEN_GRANTED_Y_ROLE=repair_technician`、`GREEN_COMPLETE_MSG=当前状态无法完成维修`、`GREEN_REASSIGN_MSG=请填写原因`、`GREEN_MISSING_SITE_MERGE_ERR=1`、`GREEN_MISSING_SITE_MIGRATED=0`、`GREEN_MISSING_SITE_X_STATUS=active` | R1 |
| R2 handlers 同步归属夹具（F4） | `backend/handlers/iam_proxy_test.go` | `bash scripts/verify-2949.sh r2` | 父树红 / HEAD 绿 | 后端 | `RED_SCOPE_SYNCUSERS=FAIL`、`GREEN_SCOPE_SYNCUSERS=PASS`、`SCOPE_SYNCED=1`、`SCOPE_SKIPPED=1`、`SCOPE_SITE_MEMBERS=1` | R2 |
| R3 services 测试库自举（F5） | `backend/services/testdb_2949_test.go` `backend/services/email_1898_test.go` `backend/services/webhook_1909_test.go` `backend/services/bulk_import_accounts_2540_test.go` | `bash scripts/verify-2949.sh r3` | 缺库（2540）/ 库在但无业务表（1909）两种敌对夹具 | 后端 | 父树两段 FAIL；HEAD 两段 PASS；`SVC_DB_CREATED=1`、`BULK_ROLES=STAFF,ADMIN`、`WEBHOOK_SENT=merchant` | R3 |
| R4 database 演练库自举（F6） | `backend/database/tenant_id_p4_batch1_2643_test.go` | `bash scripts/verify-2949.sh r4` | `TENANT_ID_DRILL_STRICT=1` + 空（非迁移链构建）环境库 | 后端（临时 PostgreSQL，一次性 schema） | 父树 5 条 FAIL（`drill fixture missing public`）；HEAD 5 条 PASS；`DRILL_DB_SUFFIX=_p4drill`、`DRILL_PRECREATE_TABLES=appeals`、`DRILL_APPEALS_COLUMNS_MISSING=0`、`DRILL_SCHEMA_VERSION_MATCHES_DIR=1`、`UP_RENAMED_TABLES=12`、`DOWN_RESTORED=12`、`MODEL_TAG_DEPRECATED=9` | R4 |
| R5 编译与编译冒烟 | `backend`（只读） | `bash scripts/verify-2949.sh r5` | 修后 HEAD | 后端 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R5 |
| R6 变更作用域（只改测试 + 本单脚本） | `scripts/verify-2949.sh` | `bash scripts/verify-2949.sh r6` | fix 提交（或 fix + 证据提交）vs `merge-base` | 仓库 | `NON_TEST_CHANGED=0`、`TEST_GO_CHANGED=10`、`EXPECTED_TEST_FILES_MISSING=0`、`UNEXPECTED_TEST_CHANGED=0`、`SCRIPT_ADDED=1` | R6 |
| R7 pre-ready 门禁 | `docs/evidence/2949/pre-ready-2949.json` | `bash scripts/verify-2949.sh r7` | 修后 HEAD（干净树、已 push `origin/issue-2949`） | 仓库 + 门禁 | `PRE_READY_RESULT=PASS`、`PRE_READY_FAIL=0`、`P12=PASS`、`P14=PASS`、`P15=PASS`、`P17=PASS`、`P19=PASS` | R7 |
| R8 2879 绑定分支门控夹具（F7，**Rev 3**） | `backend/handlers/bind_migration_2879_test.go` `scripts/verify-2949.sh` | `bash scripts/verify-2949.sh r8` | 父树（claim base `aca2405331`，见 `docs/evidence/2949/claim-base.json`）= 红（`SEND_STAFF_INVITE` 得 403/40301）；HEAD = 绿（同两条得 400/40002） | 后端（`go test ./handlers -run`，`bind2879Fixture` 真实 DB 夹具） | `RED_BIND_FAILURE=FAIL`、`RED_BIND_BUSINESS=FAIL`、`GREEN_BIND_FAILURE=PASS`、`GREEN_BIND_BUSINESS=PASS`、`GREEN_BIND_SA_DOOR=PASS`、`BIND_CASES=14`、`BIND_400=14`、`BIND_40002=14`、`BIND_MSG_FROM_BINDMSG=14`、`BIND_ERRTEXT_LEAK=0`、`BIND_SUBTESTS_FAIL=0`、`BIND_SEND_INVITE_HTTP=400`、`BIND_SEND_INVITE_CODE=40002`、`BIZ_CASES=8`、`BIZ_BASELINE_CODE=8`、`BIZ_SUBTESTS_FAIL=0`、`BIZ_SEND_INVITE_HTTP=400`、`BIZ_SEND_INVITE_CODE=40002`、`BIND_SEND_INVITE_SA_HTTP=403`、`BIND_SEND_INVITE_SA_CODE=40301` | R8 |

## G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 父提交树（`aca2405331`）与 HEAD 各跑同一 `-run` 集合（4 用例），执行器自定 per-row 库名 | `scripts/verify-2949.sh r1`（内部 `git worktree --detach` + `go test -v`） | `docs/evidence/2949/R1-handlers-stale.txt` | `RED_2794=FAIL`、`RED_2116=FAIL`、`RED_2229=FAIL`、`GREEN_2794=PASS`、`GREEN_2116=PASS`、`GREEN_2229=PASS`、`GREEN_GRANTED_Y_ROLE=repair_technician`、`GREEN_COMPLETE_MSG=当前状态无法完成维修`、`GREEN_REASSIGN_MSG=请填写原因`、`GREEN_MISSING_SITE_MERGE_ERR=1`、`GREEN_MISSING_SITE_MIGRATED=0`、`GREEN_MISSING_SITE_ROWS_KEPT=1`、`GREEN_MISSING_SITE_MERCHANT_KEPT=1`、`GREEN_MISSING_SITE_X_STATUS=active` 逐条相等 | 红段不红（前提失效）/绿段不绿/`GREEN_GRANTED_Y_ROLE` 非 `repair_technician`/中文文案 token 缺失/`MISSING_SITE_ROWS_KEPT` 非 1（把孤儿行迁移走）/`MISSING_SITE_X_STATUS` 为 `obsolete`（半提交） |
| R2 | 同 R1 双树，`-run '^TestSyncUsers_ScopeFilter$'`，含新 `sites` 播点 | `scripts/verify-2949.sh r2` | `docs/evidence/2949/R2-handlers-scope.txt` | `RED_SCOPE_SYNCUSERS=FAIL`、`GREEN_SCOPE_SYNCUSERS=PASS`、`SCOPE_SYNCED=1`、`SCOPE_SKIPPED=1`、`SCOPE_SITE_MEMBERS=1` | 只把 `synced` 断言放宽而没播 `sites`（`SCOPE_SYNCED` 非 1）/`SCOPE_SITE_MEMBERS` 非 1/红段不红 |
| R3 | 两个敌对夹具：① 不存在的库（2540）② 已存在但无业务表的库（1909） | `scripts/verify-2949.sh r3` | `docs/evidence/2949/R3-services-db.txt` | `RED_SVC_BULK=FAIL`、`RED_SVC_WEBHOOK=FAIL`、`GREEN_SVC_BULK=PASS`、`GREEN_SVC_WEBHOOK=PASS`、`SVC_DB_CREATED=1`、`BULK_ROLES=STAFF,ADMIN`、`WEBHOOK_SENT=merchant` | 任一段 skip（`SVC_SKIP=1`）/绿段失败/`BULK_ROLES` 漂移/`WEBHOOK_SENT` 非 `merchant`（例如在脚本里自合成该 token） |
| R4 | `TENANT_ID_DRILL_STRICT=1` + 空库（无迁移链形态） | `scripts/verify-2949.sh r4` | `docs/evidence/2949/R4-drill-db.txt` | `RED_DRILL=FAIL`、`GREEN_DRILL=PASS`、`DRILL_DB_SUFFIX=_p4drill`、`DRILL_PRECREATE_TABLES=appeals`、`DRILL_APPEALS_COLUMNS_MISSING=0`、`DRILL_SCHEMA_VERSION_MATCHES_DIR=1`、`UP_RENAMED_TABLES=12`、`UP_OLD_COLUMNS=0`、`DOWN_RESTORED=12`、`MODEL_TAG_DEPRECATED=9`、`DRILL_SKIP=0` | 出现 `SKIP`（strict 被绕成绿证）/`UP_RENAMED_TABLES` 小于 12/仍 Fatal `drill fixture missing public`/`DRILL_SCHEMA_VERSION_MATCHES_DIR` 非 1（链没跑完）/`DRILL_APPEALS_COLUMNS_MISSING` 非 0（预建表形状不完整） |
| R5 | 修后 `backend` 模块 | `scripts/verify-2949.sh r5`（`go build ./...` + `go test ./... -run '^$'`） | `docs/evidence/2949/R5-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 任一非 0（脚本 `&&` 短路 → token 缺失） |
| R6 | 修后 HEAD（含或不含证据提交）与 `merge-base` 的 `git diff --name-only` | `scripts/verify-2949.sh r6` | `docs/evidence/2949/R6-scope.txt` | `NON_TEST_CHANGED=0`、`TEST_GO_CHANGED=10`、`EXPECTED_TEST_FILES_MISSING=0`、`UNEXPECTED_TEST_CHANGED=0`、`SCRIPT_ADDED=1`，并逐行列出变更路径 | 任一生产文件（非 `_test.go`、非本单脚本、非 `docs/evidence/**`）被改；`TEST_GO_CHANGED` 非 10；预期 10 个测试文件缺一（`EXPECTED_TEST_FILES_MISSING` 非 0）；多改别的 `_test.go`（`UNEXPECTED_TEST_CHANGED` 非 0） |
| R7 | 修后 HEAD 干净树 + 已 push + batch 引用可用 | `scripts/verify-2949.sh r7`（内部 `pre-ready-check.sh`，`--fix-commit` 取 batch 产物的 `GENERATED_AT_HEAD`） | `docs/evidence/2949/R7-gate.txt` | `PRE_READY_RESULT=PASS`、`PRE_READY_FAIL=0`、`P12=PASS`、`P14=PASS`、`P15=PASS`、`P17=PASS`、`P19=PASS` | 任一 P FAIL（P12 缺行 / P14 provenance 失配 / P15 `E_BATCH_GATE_SOURCE` / P19 claim-base 失配） |
| R8 | 双树各跑同一 `-run`（`TestBindMigration2879_BindFailure` + `_BusinessBranch` + `_SiteAdminDoor`），per-row 库名；夹具 `bind2879Fixture` 自建 tenant/org/site/user | `scripts/verify-2949.sh r8`（内部 `git worktree --detach` + `go test -v`） | `docs/evidence/2949/R8-bind-2879.txt` | `RED_BIND_FAILURE=FAIL`、`RED_BIND_BUSINESS=FAIL`、`GREEN_BIND_FAILURE=PASS`、`GREEN_BIND_BUSINESS=PASS`、`GREEN_BIND_SA_DOOR=PASS`、`BIND_CASES=14`、`BIND_400=14`、`BIND_40002=14`、`BIND_MSG_FROM_BINDMSG=14`、`BIND_ERRTEXT_LEAK=0`、`BIND_SUBTESTS_FAIL=0`、`BIND_SEND_INVITE_HTTP=400`、`BIND_SEND_INVITE_CODE=40002`、`BIZ_CASES=8`、`BIZ_BASELINE_CODE=8`、`BIZ_SUBTESTS_FAIL=0`、`BIZ_SEND_INVITE_HTTP=400`、`BIZ_SEND_INVITE_CODE=40002`、`BIND_SEND_INVITE_SA_HTTP=403`、`BIND_SEND_INVITE_SA_CODE=40301` 逐条相等 | 绿段仍是 403/40301（actor 没换对 / 被别的门控拦）；`BIND_400` 或 `BIND_40002` 非 14（少一条绑定分支）；`BIZ_BASELINE_CODE` 非 8（业务分支被 bindmsg 夺走）；`BIND_SEND_INVITE_SA_HTTP` 非 403（#2934 门控被移除却当成修复）；红段不红（前提失效） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2949.sh r1 > docs/evidence/2949/R1-handlers-stale.txt 2>&1` | `docs/evidence/2949/R1-handlers-stale.txt` | exit 0；产物含 `RED_2794=FAIL` `RED_2116=FAIL` `RED_2229=FAIL` `GREEN_2794=PASS` `GREEN_2116=PASS` `GREEN_2229=PASS` `GREEN_GRANTED_Y_ROLE=repair_technician` `GREEN_COMPLETE_MSG=当前状态无法完成维修` `GREEN_REASSIGN_MSG=请填写原因` `GREEN_MISSING_SITE_MERGE_ERR=1` `GREEN_MISSING_SITE_MIGRATED=0` `GREEN_MISSING_SITE_ROWS_KEPT=1` `GREEN_MISSING_SITE_MERCHANT_KEPT=1` `GREEN_MISSING_SITE_X_STATUS=active` | 14 个 token 全部为期望值 | 红段任一条非 FAIL（父树不红 → 前提失效）、绿段任一条非 PASS、`GREEN_GRANTED_Y_ROLE` 仍为 `site_member`、中文文案 token 缺失、`MISSING_SITE_ROWS_KEPT` 非 1、`MISSING_SITE_X_STATUS` 为 `obsolete` | dev |
| R2 | `bash scripts/verify-2949.sh r2 > docs/evidence/2949/R2-handlers-scope.txt 2>&1` | `docs/evidence/2949/R2-handlers-scope.txt` | exit 0；产物含 `RED_SCOPE_SYNCUSERS=FAIL` `GREEN_SCOPE_SYNCUSERS=PASS` `SCOPE_SYNCED=1` `SCOPE_SKIPPED=1` `SCOPE_SITE_MEMBERS=1` | 5 个 token 全部为期望值 | 绿段只放宽 `synced` 断言而未播 `sites`、`SCOPE_SITE_MEMBERS` 非 1、红段不红 | dev |
| R3 | `bash scripts/verify-2949.sh r3 > docs/evidence/2949/R3-services-db.txt 2>&1` | `docs/evidence/2949/R3-services-db.txt` | exit 0；产物含 `RED_SVC_BULK=FAIL` `RED_SVC_WEBHOOK=FAIL` `GREEN_SVC_BULK=PASS` `GREEN_SVC_WEBHOOK=PASS` `SVC_DB_CREATED=1` `BULK_ROLES=STAFF,ADMIN` `WEBHOOK_SENT=merchant` | 7 个 token 全部为期望值 | 任一段出现 `SKIP`、绿段失败、`BULK_ROLES` 含业务角色字面量、`WEBHOOK_SENT` 非 `merchant`（含脚本自合成 token） | dev |
| R4 | `bash scripts/verify-2949.sh r4 > docs/evidence/2949/R4-drill-db.txt 2>&1` | `docs/evidence/2949/R4-drill-db.txt` | exit 0；产物含 `RED_DRILL=FAIL` `GREEN_DRILL=PASS` `DRILL_DB_SUFFIX=_p4drill` `DRILL_PRECREATE_TABLES=appeals` `DRILL_APPEALS_COLUMNS_MISSING=0` `DRILL_SCHEMA_VERSION_MATCHES_DIR=1` `UP_RENAMED_TABLES=12` `UP_OLD_COLUMNS=0` `DOWN_RESTORED=12` `MODEL_TAG_DEPRECATED=9` `DRILL_SKIP=0` | 11 个 token 全部为期望值 | 出现 SKIP（strict 变成绿证）、`UP_RENAMED_TABLES` 小于 12、仍报 `drill fixture missing public`、`DRILL_SCHEMA_VERSION_MATCHES_DIR` 非 1、`DRILL_APPEALS_COLUMNS_MISSING` 非 0 | dev |
| R5 | `bash scripts/verify-2949.sh r5 > docs/evidence/2949/R5-build.txt 2>&1` | `docs/evidence/2949/R5-build.txt` | exit 0；产物含 `BUILD_EXIT=0` `COMPILE_SMOKE_EXIT=0` | 编译与全包编译冒烟通过 | 任一 EXIT 非 0（脚本 `&&` 短路会直接缺 token） | dev |
| R6 | `bash scripts/verify-2949.sh r6 > docs/evidence/2949/R6-scope.txt 2>&1` | `docs/evidence/2949/R6-scope.txt` | exit 0；产物含 `NON_TEST_CHANGED=0` `TEST_GO_CHANGED=10` `EXPECTED_TEST_FILES_MISSING=0` `UNEXPECTED_TEST_CHANGED=0` `SCRIPT_ADDED=1`，并逐行列出变更路径 | 生产代码零改动，且测试文件集恰好是预期的 10 个 | `NON_TEST_CHANGED` 非 0（改了生产代码）、`TEST_GO_CHANGED` 非 10（多改/漏改）、`EXPECTED_TEST_FILES_MISSING` 非 0（预期文件未改）、`UNEXPECTED_TEST_CHANGED` 非 0（顺手改了别处） | dev |
| R7 | `bash scripts/verify-2949.sh r7 > docs/evidence/2949/R7-gate.txt 2>&1` | `docs/evidence/2949/R7-gate.txt` | exit 0；产物含 `PRE_READY_RESULT=PASS` `PRE_READY_FAIL=0` `P12=PASS` `P14=PASS` `P15=PASS` `P17=PASS` `P19=PASS` | 门禁 0 FAIL | 任一 P FAIL（P12 缺行、P14 provenance 失配、P15 `E_BATCH_GATE_SOURCE`、P19 claim-base 失配） | dev |
| R8 | `bash scripts/verify-2949.sh r8 > docs/evidence/2949/R8-bind-2879.txt 2>&1` | `docs/evidence/2949/R8-bind-2879.txt` | exit 0；产物含 `RED_BIND_FAILURE=FAIL` `RED_BIND_BUSINESS=FAIL` `GREEN_BIND_FAILURE=PASS` `GREEN_BIND_BUSINESS=PASS` `GREEN_BIND_SA_DOOR=PASS` `BIND_CASES=14` `BIND_400=14` `BIND_40002=14` `BIND_MSG_FROM_BINDMSG=14` `BIND_ERRTEXT_LEAK=0` `BIND_SUBTESTS_FAIL=0` `BIND_SEND_INVITE_HTTP=400` `BIND_SEND_INVITE_CODE=40002` `BIZ_CASES=8` `BIZ_BASELINE_CODE=8` `BIZ_SUBTESTS_FAIL=0` `BIZ_SEND_INVITE_HTTP=400` `BIZ_SEND_INVITE_CODE=40002` `BIND_SEND_INVITE_SA_HTTP=403` `BIND_SEND_INVITE_SA_CODE=40301` | 20 个 token 全部为期望值 | 绿段仍是 `403`/`40301`（actor 未换对）、`BIND_400`/`BIND_40002` 非 14、`BIZ_BASELINE_CODE` 非 8、`BIND_SEND_INVITE_SA_HTTP` 非 403（门控被移除）、红段不红 | dev |

### 6. 批次 gate 交付物（本单核心验收，非合同行）

- 环境（沿用 `scripts/verify-2643.sh:73-77` 的宿主默认，可覆盖；**不触碰** dev/预生产/生产库定义）：
  ```
  export POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust
  export TUNELOOP_DB=tuneloop_test_2949 TUNELOOP_TEST_DB=tuneloop_test_2949 KEEP_TEST_DB=1
  ```
  `KEEP_TEST_DB=1` 的理由：`handlers` TestMain 默认在套件结束时 drop run 库（#2341），而 `services` 包在同一次
  `go test ./...` 里仍要连同一个库；保留 run 库消除「后跑的包被先跑的包删库」这类环境噪声。本单用例**在库缺失时
  也必须自举**（R3 的敌对夹具就在缺库/缺表下取证），因此该变量只降低噪声、不掩盖缺陷。
- 命令（经 `heavy-run.sh`，在**干净树**上执行）：
  ```
  bash scripts/batch-gate.sh --batch 2026-12-03-2949 --baseline origin/develop \
    --cmd 'cd backend && go build ./... && go test ./... -count=1 -timeout 40m -p 1' --timeout 45m
  ```
- 产物：`docs/evidence/batch/2026-12-03-2949/full-gate.txt`（首行 provenance）+ `full-gate.log` / `full-gate-baseline.log`。
- 必须满足：`FULL_SUITE_EXIT=0`、`FAIL_COUNT=0`、`PANIC_COUNT=0`、`FULL_GATE_NEW_FAILURES=0`、
  `BASELINE_FAIL_COUNT=实测值`（Rev 3：**不再要求「至少 11」**；本轮实测 7 = handlers 6 条失败 + 1 条 PKG 行）、
  `FLAKY_TESTS=` 为空（flaky 不算通过，必须查根因）。
  > 为什么 baseline 计数不能当阈值：批次环境是 `KEEP_TEST_DB=1` 且 handlers 先克隆模板库，于是本单正文登记的
  > `TestBulkImportIAMRole2540` / `TestWarningWebhookRouting` 在 **baseline 段反而通过**——这正是本单要消除的
  > 「环境/前序用例决定本单能否跑」。把它钉成下限等于把环境噪声重新写进验收面。判据只保留：全量 0 FAIL/0 panic、
  > 无新增失败、无 flaky。
- 说明：行级证据禁止包级/全量套件（E_SUBTASK_GATE），且带 `FULL_SUITE_EXIT=` 的产物若落在 `docs/evidence/2949/`
  会触发 pre-ready P20（`E_LOCAL_FULL_SUITE`）——因此全量产物固定放 `docs/evidence/batch/`，本单只引用它。
- 若全量仍红：按 §0 分类处置（断言过期/测试库不自举 → 本单修；语义/产品 → `escalation_router.sh --cause plan_gap` 回
  Architect）。禁止把红写成「与本单无关」后收口。
- 人读版差集（供审计对照 #2949 正文的残留失败清单）：`docs/evidence/2949/baseline-diff.md`（只列 `--- FAIL:` 名称，不含全量 token）。

### 7. Artifact Provenance

- 文本产物首行统一 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，次行 `GENERATED_AT_HEAD=<sha>`；
  `docs/evidence/2949/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- 逐份产物：`docs/evidence/2949/R1-handlers-stale.txt`、`docs/evidence/2949/R2-handlers-scope.txt`、`docs/evidence/2949/R3-services-db.txt`、
  `docs/evidence/2949/R4-drill-db.txt`、`docs/evidence/2949/R5-build.txt`、`docs/evidence/2949/R6-scope.txt`、
  `docs/evidence/2949/R7-gate.txt`、`docs/evidence/2949/R8-bind-2879.txt`、`docs/evidence/2949/pre-ready-2949.json`。
- 自由产物（人读，非合同产物）：`docs/evidence/2949/evidence.json`、`docs/evidence/2949/plan.md`、`docs/evidence/2949/work-summary.md`、
  `docs/evidence/2949/changed-files.txt`、`docs/evidence/2949/baseline-diff.md`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$；`dirty=false`；每个合同行恰好一条 `pass=true` 记录。

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | runtime | 父树红 / HEAD 绿的真实 `go test -run` 回放 + `t.Logf` 语义 token（含损坏输入分支） |
| R2 | runtime | 同上（同步归属夹具） |
| R3 | runtime | 两个敌对夹具（缺库 / 缺表）下的定向回放 |
| R4 | runtime | `TENANT_ID_DRILL_STRICT=1` + 空环境库下的演练回放（一次性 scratch schema + 链版本/列集守卫） |
| R5 | build | `go build ./...` + 全包编译冒烟（`-run '^$'`） |
| R6 | static | `git diff --name-only` 作用域（预期文件集 + 证据路径白名单） |
| R7 | gate | pre-ready 门禁 JSON |
| R8 | runtime | 父树红 / HEAD 绿的真实 `go test -run` 回放（`bind2879Fixture` 真实 DB 夹具）+ `SEND_STAFF_INVITE` 的 400/40002 token + `site_admin` 403/40301 反向守卫 |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| `TestAccountMergeSiteVariant_2794/granted` 断言主角色 `site_member`，实际 `repair_technician` | 跑 `go test ./handlers` 即触发（与该单无关） | 夹具自播 `site_members.roles=["site_member","repair_technician"]`，断言仍按 #2626 之前的「取单值 role」口径 | 期望值未覆盖「同一网点多角色」形态，`users.role` 是派生主角色的语义无人断言 | 人员管理列表 / 回填计划 / 扫码绑定重算点（都依赖 `DeriveRoles.Primary`） | `backend/handlers/account_merge_2794_test.go`（只改期望 + 追加镜像 token） | 修前断言 `site_member` vs 实际 `repair_technician` → FAIL；修后 PASS 且 `GRANTED_ROLES_HAS_REPAIR_TECH=1` | 断言引用 `services.DeriveRoles` 的优先级顺序，以后改优先级只需改一处 |
| `missing_site_row` 断言「合并成功」，实际 `site lookup ... record not found` | X 的 `site_members` 行指向不存在的网点 | #2747 的「损坏输入拒绝」在 `reconcileUserCache(X)` 处硬失败，而 #2794 B2.3 的 skip 分支只覆盖迁移阶段 | 该子用例断言的是「合并成功的形状」，没覆盖「缓存重算拒绝」这一下游环节 | `migrateMergedAccountLocal` 的其它 after-migration 步骤（roles mirror / audit / todo 关闭） | `backend/handlers/account_merge_2794_test.go`（翻转为 fail-closed 断言 + 回滚断言） | 修前 FAIL；修后 PASS 且 `MISSING_SITE_X_STATUS=active`（事务整体回滚） | 断言改为「拒绝 + 未半提交」两件套，语义变更时先 grep 该文件的 `require.NoError` |
| 「完成维修」被拒文案断言英文 `current status`，实际中文「当前状态无法完成维修」 | shipping 直接 `/complete` 触发 40900 | #2827 中文化（`427b66f09`）只改生产文案，未同步该用例 | 断言的是「英文词」而非「业务语义 + 码值」，中文化后无人扫描 | 同批中文化的其它 handler 文案（`repair_service.go:901` 等） | `backend/handlers/repair_service_receive_2116_test.go` | 修前 FAIL（`does not contain "current status"`）；修后 PASS 且码值仍 40900 | 断言中文关键短语 + 反例断言不含 `success` |
| 「转派缺原因」被拒文案断言英文 `reason`，实际中文「请填写原因」 | 缺 `reason` 调 `/repair-services/:id/reassign` | 同上（#2827 中文化遗留） | 同一 Issue 的 6 个校验分支里只有 step 1 断言了文案 | 同文件 step 2–6 的码值断言（未过期） | `backend/handlers/repair_service_reassign_2229_test.go` | 修前 FAIL；修后 PASS 且 `REASSIGN_VALIDATION_HTTP=400` | 校验矩阵按「码值 + 中文短语 + 不落库」三件套断言 |
| `TestSyncUsers_ScopeFilter` 期望 `synced` 为 1，实际 0 | IAM 侧子网点 org 在本地无 `sites` 行 | #2767 D1/D3 改为「按用户自身组织派生 tenant，网点经 `sites.org_id` 解析」，夹具没有网点行 → `skipped_out_of_tenant`（fail-closed） | 夹具只造 IAM 组织树，没造生产必然存在的 `sites` 行；失效以「计数不符」呈现，掩盖真实原因 | `TestSyncUsers_SiteMember`（已有 `sites` 行，故绿）、`/iam/organizations/sync` 网点纠正路径 | `backend/handlers/iam_proxy_test.go`（补夹具 + 网点成员断言） | 修前 `SCOPE_SYNCED` 为 0 → FAIL；修后 `SCOPE_SYNCED=1`、`SCOPE_SKIPPED=1`、`SCOPE_SITE_MEMBERS=1` | 夹具按「组织树 + sites 行 + tenant 种子」成对构造 |
| `TestBulkImportIAMRole2540` 红在 `database "tuneloop_test_2940" does not exist` | 同批其它包（handlers TestMain）结束后 drop 了同名库 | 用例 `database.InitDB(database.LoadConfig())` 直接假设库已存在，不自举 | 「库生命周期」无人为服务层用例负责，失败被写成「环境问题」长期挂账 | `services/settlement_executor_2361_test.go`、`services/transit_site_org_backfill_2552_test.go`、`services/iam_orphan_orgs_cli_2749_test.go`（均已自举） | `backend/services/bulk_import_accounts_2540_test.go` + 新增 `backend/services/testdb_2949_test.go` | 修前缺库即 FAIL；修后 `SVC_DB_CREATED=1` + PASS，`BULK_ROLES=STAFF,ADMIN` 不变 | 服务层用例统一走同一 helper，禁止裸 `InitDB(LoadConfig())` |
| `TestWarningWebhookRouting` 红在 `relation "merchants" does not exist` | 建 `models.Merchant` 行以验证商户机器人优先 | 共享 helper 只 `AutoMigrate(SystemSetting, Warning)`，用例却触达 `merchants` / `site_members` / `notifications` | 「helper 迁移集 = 用例实际触达表」没有断言，缺表只在特定环境暴露 | 同 helper 的 `TestWarningNotifyConfigValidation` / `secrets_1910`（只碰 system_settings，故一直绿） | `backend/services/email_1898_test.go`（helper 迁移集 + 自举库）+ `backend/services/webhook_1909_test.go`（`WEBHOOK_SENT` token） | 修前 `relation merchants does not exist` → FAIL；修后 `WEBHOOK_SENT=merchant` + PASS | helper 的迁移集按「被测函数实际查询的表」登记在注释里，新增触达表必须同步 |
| `TestTenantIDP4Batch1*` 5 条红在 `drill fixture missing public.brand_configs` | `TENANT_ID_DRILL_STRICT=1` + 环境库不是迁移链构建的 | 演练夹具从「环境库 public」复制形态，而 #2643 的前提是「迁移链构建的库」，用例没把前提内化 | strict 只校验「连得上」，不校验「库形态」，把环境差异当用例失败 | 同包 `settlement_model_2360_test.go`（迁移演练同族） | `backend/database/tenant_id_p4_batch1_2643_test.go`（新增 `p4EnsureDrillDB` + 预建表 + `RunMigrations` + 链版本/列集守卫） | 修前 5 FAIL；修后 5 PASS 且 `DRILL_PRECREATE_TABLES=appeals`、`DRILL_SCHEMA_VERSION_MATCHES_DIR=1`、`UP_RENAMED_TABLES=12` | 演练库自举 + 「public 缺表 Fatal」保留为不变量；链版本/列集守卫拒绝「半链库」冒充 |
| `TestBindMigration2879_BindFailure/SEND_STAFF_INVITE` 与 `_BusinessBranch` 同一子用例期望 400/40002，实际 403/40301（**Rev 3**） | `go test ./handlers -run TestBindMigration2879` | `#2934`（Owner 在 #2810 的 O-06 裁定）在 `SendStaffInvite` 内、**早于绑定**按 business_role 收口；用例 actor 是 `Role:"ADMIN"` + `site org ≠ tenant` → `site_admin`，注定在绑定前被拒 | 用户想测「绑定失败走 40002」，却用一个会被角色门控先拒的 actor；夹具只播了 `sites` 行，没有商户直属关系（`org == tenant`） | `POST /api/users`、`POST /api/admin/bulk-import/accounts`、`POST /api/sites/:id/members`（`new_users` 分支）（同一门控的三条兄弟路径，已由 #2934 的 CASE 1/2/4 覆盖） | `backend/handlers/bind_migration_2879_test.go`（actor 换 `merchantAdmin()` + 新增 site_admin 反向守卫） | 修前 403/40301 → FAIL；修后 400/40002 + PASS，且 `BIND_SEND_INVITE_SA_HTTP=403`（门控仍在） | 用例里凡是「断言业务/绑定错误码」的 actor，必须与**门控所在的 business_role** 匹配；同一路由的门控断言由门控 owner（#2934 测试）负责，别的用例不重复也不绕过 |
| 同族盲区：其它 `_test.go` 可能仍断言英文文案 / 仍裸用 `InitDB(LoadConfig())` | 中文化或库生命周期变更 | #2827 / #2341 均未做全仓断言/自举扫描 | 无「断言文案语言」「测试库自举」静态扫描 | `backend/handlers` 的 `assert.Contains(..., english)`；`backend/services` 的 `_test.go` | 本单只修被证实的 4+2+2 条；其余若全量 gate 复现 → 同类修复（D10） | R5/R6 + 批次 gate 的 `FAIL_COUNT=0` 兜底 | 全量 gate 是唯一兜底；后续文案/库生命周期改动必须同批 grep |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | `GRANTED_Y_ROLE` 期望 `site_member → repair_technician`（historical_baseline=旧期望，target_semantics=#2626 D4 派生主角色） | `services/role_derive.go:68-74,195-208`；夹具自播双角色 |
| D2 | 2116 / 2229 文案断言改中文（historical_baseline=英文子串，target_semantics=#2827 中文文案） | `handlers/repair_service.go:1552,901` |
| D3 | `TestSyncUsers_ScopeFilter` 只补 `sites` 夹具，**不改** `tenantIDForOrg` / #2767 守卫 | `handlers/iam_proxy.go:955-975`；fail-closed 是既有语义 |
| D3b | `missing_site_row` 翻转为 fail-closed 断言（historical_baseline=「合并必须成功」，target_semantics=#2747 损坏输入拒绝）。**不生产代码修复**：物理缺行受 `site_members → sites` FK 保护，属损坏输入分支；若 Owner 日后裁定「悬空网点行不应阻断合并」，那是生产语义变更，须另立 Issue（本单 R6 禁止改生产代码） | #2747 计划评论「`site_members` 行指向不存在的 `sites` 行 → `resolveUserCache` 仍返回错误（不猜归属）」；`user_cache.go:77-81`；`account_merge.go:213-218` |
| D4 | services 两条用例改为自举测试库（缺库建库 + 补齐触达表），禁止 `Skip` | `#2360` / `#2361` 同口径；Issue 期望 1 |
| D5 | database 演练库自举为 `<base>_p4drill` 并整链重放迁移（`database.RunMigrations`），schema 仍一次性、结束即 DROP；`public` 缺表 Fatal 与 strict 语义保留 | `#2643` / `scripts/verify-2643.sh:73-80` 的设计前提内化到用例 |
| D5b | 演练库的**唯一**允许前置是 `AutoMigrate(&models.Appeal{})`（链内 `20260630003_add_appeal_fields` 先 `ALTER TABLE appeals`，`appeals` 由更晚的 `20260706002_add_appeals_table` 创建，与 #2342 同源）。两道守卫防「半链/缺列冒充迁移链库」：`DRILL_SCHEMA_VERSION_MATCHES_DIR=1` 与 `DRILL_APPEALS_COLUMNS_MISSING=0`；预建集合必须打印为 `DRILL_PRECREATE_TABLES`。**不抽 #2342 shim 成共享包**：`handlers/testfixtures` 已 `import tuneloop-backend/database`，`package database` 的内测引用会成导入环；且当前只有 1 个消费者（Rule of Three），抽取属超范围重构（R6/D6）。若整链再遇第二个顺序缺陷 → 允许新增预建项但必须同步 token 与 Work Summary | 迁移文件版本序实测（`20260630003` < `20260706002`）；`backend/handlers/testfixtures/migration_source.go:1-20` 的 #2342 裁定；本单 R4 守卫 |
| D6 | 生产代码零改动（R6 钉死）；若发现必须改生产代码 → 停止并回 Architect（另立 Issue） | 本单是「恢复 gate」不是「改语义」 |
| D7 | 门禁命令固定 `-p 1` 串行 + `KEEP_TEST_DB=1`；行级证据只跑 `-run` 定向用例，全量只由批次 gate 承担 | #2651 吞吐规则 + 多包共用 run 库的既有约束（#2341 套件结束 drop）；本单用例仍须在缺库时自举（R3 敌对夹具已钉死） |
| D8 | pre-ready 必须显式 `--fix-commit <batch 产物 GENERATED_AT_HEAD>`，避免后续证据提交被 `git log --grep issue-2949` 当作 fix commit 而触发 P15 | `pre-ready-check.sh` 的 P15 逻辑 |
| D9 | 演练库/模板库为**保留型测试 fixture**（同 `tuneloop_test_template`），本单不新增清理任务；清理由宿主既有 cleanup 口径负责 | 避免 `sync.Once` 语义被破坏 |
| D10 | 若全量 gate 仍出现同类既有失败（断言过期 / 测试库不自举 / 损坏输入断言过期） → 本单内一并修；语义/产品类 → `escalation_router.sh --cause plan_gap` 回 Architect | 禁止把红写成通过 |
| D11 | 本单文件集固定为 **10 个 `_test.go` + 1 个脚本**（R6 `TEST_GO_CHANGED=10`、`SCRIPT_ADDED=1`）；`backend/services/webhook_1909_test.go`（R3 的 `WEBHOOK_SENT` 唯一产出点）与 `backend/handlers/bind_migration_2879_test.go`（R8 的 F7 承载点）必须在内 | Rev 2 / Rev 3：R6 与 R3/R8 的自洽性 |
| D12（**Rev 3**） | 2879 两条 `SEND_STAFF_INVITE` 的修法是**换 actor 到商户管理员口径**（`TenantID == OrgID` + `Role:"OWNER"` → `merchant_admin`，`#2687` 白名单），**不改任何断言**、**不改 `#2934` 门控**、**不把 403 当期望**。理由：2879 的验收面是「绑定失败走 `bindmsg` 40002」，site_admin 403 已由 `site_member_2934_test.go:274-281` 覆盖；把 403 写进 2879 会让 `SendStaffInvite` 的绑定分支在本仓失去覆盖（降覆盖换绿证）。反向守卫 `TestBindMigration2879_SiteAdminDoor` 钉住「门控仍在」，防止日后有人靠移除门控让测试变绿 | `handlers/user_role_2934.go:29-33`；`handlers/staff_invite.go:440-449`；`middleware/iam.go:655-670`（#2687）；`site_member_2934_test.go:274-281` |
| D13（**Rev 3**） | R6 的 `NON_TEST_CHANGED` 只统计「非测试、非本单脚本、非 `docs/evidence/**`」的路径；并用预期文件集（`EXPECTED_TEST_FILES_MISSING=0` / `UNEXPECTED_TEST_CHANGED=0`）代替纯计数，使 r6 在「fix 提交」与「fix + 证据提交」两种 HEAD 上结论一致（消除「必须先跑 r6 再提交证据」的顺序陷阱） | 工具盲区第 9 条；Rev 3 实测教训（证据提交会被旧口径误判为生产代码变更） |
| D14（**Rev 4**） | R8 的红基线一律取 **claim base `aca24053315949e86c9ee1096e6b86c6b7cf644d`**（`docs/evidence/2949/claim-base.json` 的 `base_sha`），不再取 `merge-base(origin/develop, FIX_SHA)`（**仅限 R8 红段树**：R1–R4 红段树与 R6/R7 的作用域 diff 仍取 merge-base，否则 trunk 改动会污染 `NON_TEST_CHANGED`）。归因：F7 的「actor 换成商户管理员」修订已由 `#2883`（fix 链 `24612fb36`→`2f0aa72f8`）在 trunk 落地，对齐 develop 后 `merge-base` 本身已含该修复，红段必然为绿（实测 `RED_EXIT=0` / `RED_BIND_FAILURE=PASS`），与本行「父树红」前提相反；claim base 是唯一仍然红、且与 §1 item 5/6 前提核对同源的口径。该口径统一**不放宽任何断言**：20 个 token 名称与期望值、负例语义零改动 | Owner 裁定 A（2026-12-06）；`docs/evidence/2949/claim-base.json`；r8 实测 `RED_EXIT=0`（merge-base）vs `exit=0 / 20 token 全达`（claim base） |

### 10. Out of Scope

- 不改任何生产代码：`backend/handlers` / `backend/services` / `backend/database` 下的非 `_test.go` 文件。
- 不回退 #2827 中文文案、#2626/#2747 角色派生与损坏输入拒绝、#2767 归属派生、#2643 迁移与工件登记。
- 不重构 #2341 模板库生命周期（`handlers/main_test.go` / `testfixtures/template.go` 不改）。
- 不把 #2342 的幂等迁移 shim 抽成共享包（理由见 D5b：导入环 + 单一消费者）。
- 不新增 CI / watcher / timer 集成；不做前端（H5 / weapp）验证。
- 不新增演练库/模板库清理任务（见 D9）。
- **不把 `#2934` 的「网点管理员不能直发邀请」判成缺陷**，也不为了修 2879 而放宽/移除该门控（O-06 是 Owner 裁定；见 D12）；
  若 Owner 日后变更该裁定，那是生产语义变更，须另立 Issue（本单 R6 禁止改生产代码）。
- 不处理本单 §0 之外的其它基线失败（若出现，按 D10 分流，不得静默忽略）。

### Files（变更文件清单）

实现文件（10 个测试文件 + 1 个脚本）：

- `backend/handlers/account_merge_2794_test.go`
- `backend/handlers/repair_service_receive_2116_test.go`
- `backend/handlers/repair_service_reassign_2229_test.go`
- `backend/handlers/iam_proxy_test.go`
- `backend/handlers/bind_migration_2879_test.go`（**Rev 3**：F7 actor 修正 + `TestBindMigration2879_SiteAdminDoor` 反向守卫）
- `backend/services/email_1898_test.go`
- `backend/services/webhook_1909_test.go`
- `backend/services/bulk_import_accounts_2540_test.go`
- `backend/services/testdb_2949_test.go`（新增）
- `backend/database/tenant_id_p4_batch1_2643_test.go`
- `scripts/verify-2949.sh`（新增，证据执行器 r1–r8）

证据产物（合同行）：

- `docs/evidence/2949/R1-handlers-stale.txt`
- `docs/evidence/2949/R2-handlers-scope.txt`
- `docs/evidence/2949/R3-services-db.txt`
- `docs/evidence/2949/R4-drill-db.txt`
- `docs/evidence/2949/R5-build.txt`
- `docs/evidence/2949/R6-scope.txt`
- `docs/evidence/2949/R7-gate.txt`
- `docs/evidence/2949/R8-bind-2879.txt`
- `docs/evidence/2949/pre-ready-2949.json`

证据产物（人读 / 门禁输入）：

- `docs/evidence/2949/evidence.json`
- `docs/evidence/2949/plan.md`
- `docs/evidence/2949/work-summary.md`
- `docs/evidence/2949/changed-files.txt`
- `docs/evidence/2949/baseline-diff.md`
- `docs/evidence/2949/claim-base.json`（claim 时由工作流生成；Rev 4 起同时是 R8 红基线的权威来源，见 D14）

批次 gate 交付物（§6，非合同行）：

- `docs/evidence/batch/2026-12-03-2949/full-gate.txt`
- `docs/evidence/batch/2026-12-03-2949/full-gate.log`
- `docs/evidence/batch/2026-12-03-2949/full-gate-baseline.log`

## Dependencies

none

本单独立收口，无代码前置。批次看板仅作为全量 gate 的消费方（§6），不是实现前置；上一批次的登记单已合入
`origin/develop`（Rev 3 claim base `aca2405331`）。

### Workload

- Size: L
- Basis: 11 个源文件（10 个 `_test.go` + 新增 1 个证据脚本）、8 条合同行、3 处测试库/演练库自举改造 + 1 处角色门控夹具修正、1 个批次 gate 交付物、224 个迁移文件重放（运行时）
- Confidence: medium

### Batch Gate Reference

batch: 2026-12-03-2949
source: docs/evidence/batch/2026-12-03-2949/full-gate.txt
source_tree: d0a4d8f63c2e38ea7a392b6a77d414aebb93f772
result: FULL_SUITE_EXIT=0 FAIL_COUNT=0 PANIC_COUNT=0 FULL_GATE_NEW_FAILURES=0 BASELINE_FAIL_COUNT=5 NEW_PANIC_COUNT=0
timeout: 45m
marker: BATCH_GATE_REF_OK

> 说明：`source_tree` 与 `BASELINE_FAIL_COUNT` 在批次 gate 产出后按实际值回填；回填只允许替换这两个实测字段，
> `result` 中 `FULL_SUITE_EXIT=0 FAIL_COUNT=0 PANIC_COUNT=0` 不得改动。

*Model: DeepSeek V4.1 Flash 1017*



