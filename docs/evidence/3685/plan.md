## Accepted Plan (Rev 1)

Issue: #3685 — [Bug][PC] 网点管理员访问人员管理报 403「你不在任何网点中」：staff/members 用 IAM sub 直查本地 site_members.user_id
Checks-Index: v1

Tags: bug, code:go

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S,agent:node-opencode-s16-p16-cab4e0" --files "backend/handlers/staff_members.go,backend/handlers/staff_members_iam_sub_3685_test.go,scripts/verify-3685.sh,docs/evidence/3685/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` / `agent:node-opencode-s16-p16-cab4e0` 为流程/规模/占用标签（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、API 路径、迁移等由本文只读核对与 R1–R2 证据覆盖）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `go`、`npm`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/api/api.md` §10.18.9（`GET /api/staff/members` 权限矩阵明确「网点管理员 / 网点员工：`scope=all` 本人所在网点」）、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/cases/h5-weapp-differences.md`。本单修复后端身份解析使实现与既有契约一致，不改接口字段/页面/模型/权限规则；Issue 正文无 `## Core Update` / `## 核心修改`，且与核心文档无冲突，不触发 `[Core Update Required]`。`docs/topics/iam/iam.md` 为外部 symlink 不改；`docs/cases/h5-weapp-differences.md` 无新增跨端差异；`README.md` 无相关描述，无需同步。

## 0. 现状与根因（只读核对，baseline `origin/develop` `d033df78c`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | `StaffMembersHandler.List` 在 `BusinessRoleSiteAdmin / BusinessRoleSiteMember` 分支把 `middleware.GetUserID(ctx)`（JWT `sub` = IAM 主体）直接作为 `site_members.user_id` 查询；本地 `site_members.user_id` 存的是本地 `users.id`，二者不相等时查不到行 → 返回 `403 {"code":40300,"message":"你不在任何网点中"}` | `backend/handlers/staff_members.go:107-152` | Issue 直接现象：163 的 JWT sub `22bfb6d9-...` ≠ 本地 users.id `3332ac1f-...`，站点角色已落库仍 403 |
| F2 | 同包已有统一身份解析 helper `resolveLocalUserIDForScope(ctx, db, sub)`：先按 `users.iam_sub = sub` 查本地 `users.id`，未命中再回退 `users.id = sub`；`database.IdentityCtx(ctx)` 避免租户作用域干扰身份映射 | `backend/handlers/repair_visibility.go:118-133` | 本次修复复用该 helper，不另写一份解析逻辑 |
| F3 | 既有 `staff_members_2386_test.go` / `staff_members_direct_2391_test.go` 的 actor `UserID` 均传本地 `users.id`（`admin.ID` / `u1.ID`），而 `f.user` 生成的 `IAMSub` 是另一个随机 UUID；测试从未用真实 JWT sub 作为 actor 调用该接口 | `backend/handlers/staff_members_2386_test.go:32-59,85-99,153-176`；`backend/handlers/staff_members_direct_2391_test.go:132` | 测试盲区：夹具正好把本地 id 当 JWT sub，掩盖了「sub → 本地 id」缺失 |
| F4 | 同族 `site_members` 读取路径核对：`resolveOperatorSiteMemberships`（`backend/handlers/repair.go:624-662`）先从 `iam_sub` 解析本地 id；`permission_manage.go:49-58,224-230` 用 `COALESCE` 同时兼容本地 id / 历史 iam_sub；`instrument.go:117-122` 以 `users.iam_sub = ?` JOIN；`permission_manage.go:283-285` 有 `site_members → users.iam_sub` 回退。仅 `staff_members.go:148` 拿 JWT sub 直查本地 `site_members.user_id` 且无解析 | `grep -rn 'site_members' backend/handlers/*.go`（排除 `_test.go`） | Check the Neighbors：同族其他路径已解析/兼容，本单只修遗漏点，不扩面改其他 handler |
| F5 | `List` 的后续查询仍以 `sm.user_id IN/=`（`sm.user_id = users.id`）为口径，`scopedSiteIDs` 解析后现有 JOIN 与响应结构不变；错误文案 `你不在任何网点中` 为用户面既有契约 | `backend/handlers/staff_members.go:145-186,271-283` | 修复只替换 `scopedSiteIDs` 查询左侧的 identity 解析，不改变响应/权限矩阵 |
| F6 | 路由已存在：`GET /api/staff/members` 注册于 `authRequired` 组 | `backend/main.go:254`；`bash scripts/api-endpoint-check.sh --extract` 命中 `GET /api/staff/members` | 不新增/修改路由 |
| F7 | 既有断言无需翻转：旧测试传本地 id，helper `iam_sub` 未命中后回退 `id = sub` 仍解析到同一本地 id，行为保持 | `backend/handlers/repair_visibility.go:118-133`；既有 `staff_members_*_test.go` | 见「被翻转的既有断言」= 无 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. `staff_members.List` 在查 `site_members` 前先将当前 JWT sub 解析为本地 `users.id`（先 `users.iam_sub = sub`，再回退 `id = sub`，复用统一 helper） | `backend/handlers/staff_members.go` 的 `BusinessRoleSiteAdmin / BusinessRoleSiteMember` 分支：保留 `callerID == ""` 的 403 `no caller identity`；调用 `localUserID := resolveLocalUserIDForScope(ctx, db, callerID)`；`localUserID == ""` 时返回既有 `403 40300 你不在任何网点中`；以 `localUserID` 查询 `site_members.user_id` 得到 `scopedSiteIDs`（其余逻辑不变）。见 §1.1 |
| 2. 163 作为卡丹萨西铁营 `site_admin` 访问 `GET /api/staff/members?scope=all` 应 200 并返回本网点成员 | 新增 `TestStaffMembersIamSub3685`：`site_admin` 夹具本地 id 与 `iam_sub` 不同，actor `UserID = admin.IAMSub` 调真实路由 `GET /api/staff/members?scope=all` → 200，列表含本人与本网点员工、不含其他网点成员。见 §1.2 / R1 |
| 3. 补回归测试覆盖「JWT sub ≠ 本地 users.id」的网点管理员/员工场景（避免只在新建账号 id 相同的夹具上通过） | `TestStaffMembersIamSub3685` 同时覆盖：`site_admin`（ADMIN）+ `site_member`（STAFF）均以 `IAMSub` 调用 → 200；本地 id 回退仍 200；无网点用户与未知 sub → 403 `你不在任何网点中`；并断言原始 `site_members.user_id = IAMSub` 命中行数为 0（可证伪负例）。另 R2 跑既有 8 个 staff/members 回归用例保证本地 id 兼容。见 §1.2 / R1–R2 |

## 1. 实现设计（实现前锁定）

### 1.1 后端修复（`backend/handlers/staff_members.go`）

`List` 的权限分支替换为（保持既有校验顺序与文案）：

```go
case middleware.BusinessRoleSiteAdmin, middleware.BusinessRoleSiteMember:
    if callerID == "" {
        c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "no caller identity"})
        return
    }
    // #3685：JWT sub 是 IAM 主体，site_members.user_id 存本地 users.id；
    // 复用统一 helper 先按 users.iam_sub 解析，再回退 users.id。
    localUserID := resolveLocalUserIDForScope(ctx, db, callerID)
    if localUserID == "" {
        c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "你不在任何网点中"})
        return
    }
    db.Table("site_members").Where("user_id = ?", localUserID).Pluck("site_id", &scopedSiteIDs)
    if len(scopedSiteIDs) == 0 {
        c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "你不在任何网点中"})
        return
    }
```

- 不新增 helper、不改 `resolveLocalUserIDForScope` 实现、不改 `db`/`ctx` 构造、不改响应结构与后续查询；不修改其他 handler。
- `localUserID == ""`（sub 无对应用户）按 fail-closed 返回既有 `403 40300 你不在任何网点中`（不返回 200 空列表）。

### 1.2 回归测试（新增 `backend/handlers/staff_members_iam_sub_3685_test.go`）

复用同包既有夹具 `newStaffFixture2386` / `f.user` / `f.siteMember` / `staffRouter2386` / `getStaffMembers2386`（遵守测试夹具契约：统一 `testfixtures`/`testutil`，无自建连接/DDL/TRUNCATE），定义测试内 `intFlag3685(bool) int` 输出合同 token（先输出 token 再断言，保证修前红时 token 可读）：

- fixture：`admin := f.user(t, "siteadmin", "ADMIN")`、`member := f.user(t, "sitemember", "site_member")`、`other := f.user(t, "othersite", "site_member")`、`noSite := f.user(t, "nosite", "site_member")`；`f.siteMember` 将 `admin`（`site_admin`, `["site_admin"]`）与 `member`（`site_member`, `["site_member"]`）加入 `f.siteA`，`other` 仅加入 `f.siteB`；`noSite` 无任何 `site_members` 行。
- 先断言/输出前置事实：`admin.ID != admin.IAMSub`（`IAM_SUB_DIFFERS_LOCAL_ID=1`）；直接 SQL `site_members.user_id = admin.IAMSub` 的计数为 0（`NEGATIVE_RAW_SUB_LOOKUP_EMPTY=1`）；调用 `resolveLocalUserIDForScope(context.Background(), f.db, admin.IAMSub) == admin.ID`（`RESOLVED_LOCAL_ID_MATCH=1`）。
- `site_admin`（actor `UserID=admin.IAMSub`, `Role="ADMIN"`, `OrgID=f.siteA.OrgID`, `TenantID=f.tenantID`）调 `GET /api/staff/members?scope=all&page_size=50`：期望 200（`SITE_ADMIN_IAMSUB_200=1`）、`data.total == 2`（`SITE_ADMIN_TOTAL=2`）、列表含 `admin.ID` 与 `member.ID`（`SITE_ADMIN_SELF_VISIBLE=1`、`SITE_MEMBER_VISIBLE=1`）、不含 `other.ID`（`CROSS_SITE_HIDDEN=1`）。
- `site_member`（actor `UserID=member.IAMSub`, `Role="STAFF"`, `OrgID=f.siteA.OrgID`, `TenantID=f.tenantID`）同 URL：期望 200（`SITE_MEMBER_IAMSUB_200=1`）。
- 本地 id 回退：actor `UserID=admin.ID`, `Role="ADMIN"`, `OrgID=f.siteA.OrgID` → 200（`LOCAL_ID_FALLBACK_200=1`）。
- 无网点用户：actor `UserID=noSite.IAMSub`, `Role="ADMIN"`, `OrgID=f.siteA.OrgID` → 403 且 `code=40300`、`message=你不在任何网点中`（`NO_SITE_403=1`）。
- 未知 sub：actor `UserID=uuid.New().String()`, `Role="ADMIN"`, `OrgID=f.siteA.OrgID` → 403 且 `code=40300`、`message=你不在任何网点中`（`UNKNOWN_SUB_403=1`）。
- 负例承载：若实现仍直接以 `callerID` 查 `site_members.user_id`，`site_admin`/`site_member`/本地回退均应返回 403，R1 的 200/成员可见 token 立即变 0 失败；`NEGATIVE_RAW_SUB_LOOKUP_EMPTY=1` 证明原查询确实命中 0 行。

### 1.3 证据 runner（新增 `scripts/verify-3685.sh`）

结构复用 `scripts/verify-3678.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3685`；末行 `verify_lib_finish 3685`；`verify_lib_dirty` 只统计 tracked 产品文件并排除 `docs/evidence/3685` 与 `tmp`；支持 `r1` / `r2` / `all`；重命令经 `heavy-run.sh --scope host --timeout ...` 单条持锁；产物只写 `docs/evidence/3685/R*.txt`；测试 PG 默认 `POSTGRES_HOST=127.0.0.1` / `POSTGRES_PORT=15433` / `POSTGRES_USER=tuneloop_user` / `POSTGRES_PASSWORD=trust`；基础设施缺失 exit 2 不得 PASS；每个合同 token 做 `expect`，不符则该行失败并最终输出 `RESULT: FAIL`。
- `r1`：`cd backend && go build ./...`（`BACKEND_BUILD_EXIT=0`）+ `go test ./handlers -run '^TestStaffMembersIamSub3685$' -count=1 -v`（`BACKEND_TESTS_EXIT=0`）；从 `-v` 日志提取并校验 R1 全部 token，写 `docs/evidence/3685/R1-staff-members-iam-sub-fix.txt`。
- `r2`：`cd backend && go test ./handlers -run '^TestStaffMembers(Aggregate_2386|Scope_2386|Platform_2386|DefaultScope_2386|IdentityRoles_2386|MerchantRole_2386|DirectIsolation_2386|Shadow2391)$' -count=1 -v`，断言 8 个既有用例均 PASS（`REGRESSION_TESTS_EXIT=0`、`REGRESSION_CASE_COUNT=8`、`REGRESSION_STAFF_MEMBERS_PASS=1`），写 `docs/evidence/3685/R2-staff-members-regression.txt`。
- `all`：顺序执行 `r1`、`r2`，统一对账并写入各产物 `RESULT:` 行。

### 1.4 证据产物

`/work` 在 fix commit 后生成：`docs/evidence/3685/plan.md`（与本计划评论一致）、`docs/evidence/3685/R1-staff-members-iam-sub-fix.txt`、`docs/evidence/3685/R2-staff-members-regression.txt`、`docs/evidence/3685/evidence.json`（schema v1，`dirty=false`，`commit` 等于最新 fix commit，`build` 含该 commit 短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `contract-check.md`）与 `docs/evidence/3685/pre-ready-3685.json`（`/work` 调用 `pre-ready-check.sh` 生成的持久 gate 报告）。

## 被翻转的既有断言（语义变更）

无。修复后 `resolveLocalUserIDForScope` 先按 `iam_sub` 查找，未命中回退 `id = sub`，既有测试传本地 `users.id` 作为 actor `UserID` 仍解析到同一本地 id；既有 `staff_members_2386_test.go` 与 `staff_members_direct_2391_test.go` 全部断言保持不变，由 R2 回归证明。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 网点管理员进入 PC 人员管理报 `403 {"code":40300,"message":"你不在任何网点中"}` | JWT `sub`（IAM 主体）≠ 本地 `users.id` 的 `site_admin` 调 `GET /api/staff/members?scope=all` | `staff_members.go:148` 直接用 `middleware.GetUserID(ctx)`（IAM sub）查本地 `site_members.user_id` | 既有测试 actor `UserID` 传本地 `users.id`，从未用 JWT sub 调该接口 | 同族 `site_members` 读取已解析/兼容（`resolveOperatorSiteMemberships`、`permission_manage.go`、`instrument.go`），本处遗漏 | handler 层权限分支：调用 `resolveLocalUserIDForScope` 解析本地 id 后再查 `site_members` | R1 新测试修前 403、修后 200；`NEGATIVE_RAW_SUB_LOOKUP_EMPTY=1` 证明原查询为 0 行 | 新测试固定 actor `IAMSub` 且断言 `IAMSub != localID`；同族身份解析统一复用 helper |
| 网点员工（`role=STAFF`）以 IAM sub 调 `scope=all` 同样报 403 | `BusinessRoleSiteMember` 分支同一查询 | 同上 | 同上 | 同上 | 同 §1.1 单一分支同时覆盖 SiteAdmin/SiteMember | R1 `SITE_MEMBER_IAMSUB_200=1` 与成员可见断言 | 回归测试同时覆盖站点管理员与员工两个角色 |
| 既有「本地 id 作为调用者身份」的测试/调用方不要被修复破坏 | 修复引入 sub→本地 id 解析 | 若只查 `iam_sub` 不回退 `id = sub` 会破坏既有本地 id 语义 | 需要兼容性断言 | `resolveLocalUserIDForScope` 的两段回退是唯一权威 | 复用既有 helper（已实现 `iam_sub` → `id` 回退） | R1 `LOCAL_ID_FALLBACK_200=1`；R2 既有 8 用例全绿 | R1/R2 同时锁定新语义与旧兼容 |
| 无网点用户应继续得到 403 而不是 200 空列表 | `site_members` 无 active 行或无用户映射 | 修复后若跳过空解析会 fail-open | 原测试只覆盖有网点管理员 | `len(scopedSiteIDs)==0` 既有 fail-closed 分支 | 解析为空返回 `403 40300 你不在任何网点中`；查询后仍校验 `len(scopedSiteIDs)==0` | R1 `NO_SITE_403=1` | 负例覆盖无网点用户 + 未知 sub |
| 未知 JWT sub（本地无 `users` 行）应 403 而不是空列表 | 身份在本地缓存缺失/脏 token | `resolveLocalUserIDForScope` 返回空串 | 无未知 sub 测试 | 同包 helper 对未知 sub 返回空 | 空解析 fail-closed 复用既有 403 文案 | R1 `UNKNOWN_SUB_403=1` | 负例覆盖未知 sub |
| 网点管理员只看到本网点成员，不得因身份解析放大范围 | 修复 `scopedSiteIDs` 查询 | 若解析后范围仍按错误列比较会跨站点/为空 | 原 #2386/#2391 测试用本地 id 覆盖范围但未覆盖 sub | `scopedSiteIDs` 同时用于主查询 WHERE 与 sites 查询 WHERE | 只替换 identity 解析，`scopedSiteIDs` 过滤逻辑不变 | R1 `SITE_ADMIN_TOTAL=2`、`SITE_MEMBER_VISIBLE=1`、`CROSS_SITE_HIDDEN=1` | 测试放入其他网点成员作负例，断言不可见 |
| 未来新增 `site_members` 查询再次误把 JWT sub 当本地 `user_id` | 新 handler 直接写 `Where("user_id = ?", middleware.GetUserID(ctx))` | 身份键口径分散、缺少统一解析要求 | 现有回归夹具用本地 id 掩盖 | 本单已扫描所有 `site_members` 读取路径（F4） | 复用 `resolveLocalUserIDForScope` 作为 JWT sub→本地 id 唯一入口 | R1 断言 `RESOLVED_LOCAL_ID_MATCH=1` 且测试 actor 使用 `IAMSub` | 测试夹具约定 actor `UserID` 用 `IAMSub`；Code Review 对 `site_members.user_id` 查询核对 sub 解析 |
| 修复命中编译/其他 staff/members 行为回归 | 修改 handler 后未完整构建或定向回归 | 仅跑新测试可能遗漏既有 #2386/#2391 口径 | 旧计划只跑单文件 | 同包 8 个既有 staff/members 用例 | 最小 handler 改动 + 全量 `go build ./...` + 定向回归 | R1 `BACKEND_BUILD_EXIT=0`；R2 `REGRESSION_TESTS_EXIT=0`、`REGRESSION_CASE_COUNT=8` | R1/R2 合同行分别锁定构建与新/旧行为 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `staff_members.List` 在站点角色分支把 JWT sub 解析为本地 `users.id` 后再查 `site_members`；`site_admin`/`site_member` 以 IAM sub 访问返回本网点成员，本地 id 回退仍可用，无网点/未知 sub fail-closed 403；原始 sub 直查为空的可证伪负例 | `backend/handlers/staff_members.go`、`backend/handlers/staff_members_iam_sub_3685_test.go`、`scripts/verify-3685.sh` | `bash scripts/verify-3685.sh r1` | 夹具：`admin`（site_admin，本地 id ≠ iam_sub）、`member`（site_member）同属 siteA，`other` 属 siteB，`noSite` 无网点；actor `UserID=IAMSub`/`Role=ADMIN` 与 `Role=STAFF` 调 `/api/staff/members?scope=all&page_size=50`；本地 id 回退；未知 sub | Go 后端（PostgreSQL 测试库） | `BACKEND_BUILD_EXIT=0` `BACKEND_TESTS_EXIT=0` `IAM_SUB_DIFFERS_LOCAL_ID=1` `NEGATIVE_RAW_SUB_LOOKUP_EMPTY=1` `RESOLVED_LOCAL_ID_MATCH=1` `SITE_ADMIN_IAMSUB_200=1` `SITE_ADMIN_TOTAL=2` `SITE_ADMIN_SELF_VISIBLE=1` `SITE_MEMBER_VISIBLE=1` `CROSS_SITE_HIDDEN=1` `SITE_MEMBER_IAMSUB_200=1` `LOCAL_ID_FALLBACK_200=1` `NO_SITE_403=1` `UNKNOWN_SUB_403=1` | `bash scripts/verify-3685.sh r1` → `docs/evidence/3685/R1-staff-members-iam-sub-fix.txt` |
| R2 既有 staff/members 8 个回归用例（聚合/范围/平台/默认 scope/identity/merchant_role/直属隔离/影子）保持通过，本地 id 调用兼容 | `backend/handlers/staff_members.go`、`backend/handlers/staff_members_iam_sub_3685_test.go`、`scripts/verify-3685.sh` | `bash scripts/verify-3685.sh r2` | fix commit 后干净工作树；定向运行既有 8 个 `TestStaffMembers*` 用例（传入本地 id 作为 actor，命令见 §1.3） | Go 后端（PostgreSQL 测试库） | `REGRESSION_TESTS_EXIT=0` `REGRESSION_CASE_COUNT=8` `REGRESSION_STAFF_MEMBERS_PASS=1`；负例：任一既有用例失败或未运行到 8 个 → 判红 | `bash scripts/verify-3685.sh r2` → `docs/evidence/3685/R2-staff-members-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | 后端 `go build ./...` + 定向 handler 新测试（真实 HTTP 路由 + PostgreSQL 夹具）与负例 token |
| R2 | command | 后端定向回归既有 8 个 staff/members 用例 + 用例计数 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `staffFixture2386`：`admin`（`ID` ≠ `IAMSub`，siteA `site_admin`）、`member`（siteA `site_member`）、`other`（siteB `site_member`）、`noSite`（无 site_members）；actor 以 `IAMSub` 调用，`Role=ADMIN`/`STAFF`；另本地 id 回退、未知 uuid sub；直接 SQL `site_members.user_id=IAMSub` 计 0 | `GET /api/staff/members`（`StaffMembersHandler.List`）；runner `bash scripts/verify-3685.sh r1`（注册同包 handler 路由，真实 `getStaffMembers2386` 请求） | `docs/evidence/3685/R1-staff-members-iam-sub-fix.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_TESTS_EXIT=0` `IAM_SUB_DIFFERS_LOCAL_ID=1` `NEGATIVE_RAW_SUB_LOOKUP_EMPTY=1` `RESOLVED_LOCAL_ID_MATCH=1` `SITE_ADMIN_IAMSUB_200=1` `SITE_ADMIN_TOTAL=2` `SITE_ADMIN_SELF_VISIBLE=1` `SITE_MEMBER_VISIBLE=1` `CROSS_SITE_HIDDEN=1` `SITE_MEMBER_IAMSUB_200=1` `LOCAL_ID_FALLBACK_200=1` `NO_SITE_403=1` `UNKNOWN_SUB_403=1` | 实现仍以 IAM sub 直查 `site_members.user_id` → `SITE_ADMIN_IAMSUB_200=0`、`SITE_MEMBER_IAMSUB_200=0`、`LOCAL_ID_FALLBACK_200=0` 或成员不可见；解析后越权返回他网点 `other` → `CROSS_SITE_HIDDEN=0`/`SITE_ADMIN_TOTAL` 非 2；无网点或未知 sub 返回 200 → `NO_SITE_403=0`/`UNKNOWN_SUB_403=0`；编译/测试非 0 |
| R2 | fix commit 后干净工作树；既有 8 个 `TestStaffMembers*` 用例（`Aggregate_2386`/`Scope_2386`/`Platform_2386`/`DefaultScope_2386`/`IdentityRoles_2386`/`MerchantRole_2386`/`DirectIsolation_2386`/`Shadow2391`），actor 仍传本地 `users.id` | `bash scripts/verify-3685.sh r2`（定向运行 8 个既有 staff/members 用例，命令见 §1.3） | `docs/evidence/3685/R2-staff-members-regression.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`REGRESSION_TESTS_EXIT=0` `REGRESSION_CASE_COUNT=8` `REGRESSION_STAFF_MEMBERS_PASS=1` | 任一既有用例失败或未运行（`REGRESSION_TESTS_EXIT` 非 0 / `REGRESSION_CASE_COUNT` ≠ 8）；以全量后端测试套件作为行级命令（不允许，由批次 gate 承担） |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3685`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 14 个 token；R2 3 个 token）。
- ID set：R1 tokens = `BACKEND_BUILD_EXIT`、`BACKEND_TESTS_EXIT`、`IAM_SUB_DIFFERS_LOCAL_ID`、`NEGATIVE_RAW_SUB_LOOKUP_EMPTY`、`RESOLVED_LOCAL_ID_MATCH`、`SITE_ADMIN_IAMSUB_200`、`SITE_ADMIN_TOTAL`、`SITE_ADMIN_SELF_VISIBLE`、`SITE_MEMBER_VISIBLE`、`CROSS_SITE_HIDDEN`、`SITE_MEMBER_IAMSUB_200`、`LOCAL_ID_FALLBACK_200`、`NO_SITE_403`、`UNKNOWN_SUB_403`（其中 `SITE_ADMIN_TOTAL=2` 为计数值）；R2 tokens = `REGRESSION_TESTS_EXIT`、`REGRESSION_CASE_COUNT`、`REGRESSION_STAFF_MEMBERS_PASS`。
- language：用户面错误文案逐字断言 `你不在任何网点中`（`NO_SITE_403`/`UNKNOWN_SUB_403` 场景同时断言 `code=40300`）。
- derived values：`admin.ID != admin.IAMSub`；直接 SQL `site_members.user_id=IAMSub` 计数 0；解析结果 `resolveLocalUserIDForScope(...)=admin.ID`；`site_admin` 列表 `total=2` 且只含 siteA 的 2 人；`SITE_ADMIN_IAMSUB_200`/`SITE_MEMBER_IAMSUB_200`/`LOCAL_ID_FALLBACK_200` 为 1；布尔 token 为 1；退出码 token 为 0；R2 用例计数精确 8。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3685` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `contract-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3685.sh r1` | `docs/evidence/3685/R1-staff-members-iam-sub-fix.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_TESTS_EXIT=0` `IAM_SUB_DIFFERS_LOCAL_ID=1` `NEGATIVE_RAW_SUB_LOOKUP_EMPTY=1` `RESOLVED_LOCAL_ID_MATCH=1` `SITE_ADMIN_IAMSUB_200=1` `SITE_ADMIN_TOTAL=2` `SITE_ADMIN_SELF_VISIBLE=1` `SITE_MEMBER_VISIBLE=1` `CROSS_SITE_HIDDEN=1` `SITE_MEMBER_IAMSUB_200=1` `LOCAL_ID_FALLBACK_200=1` `NO_SITE_403=1` `UNKNOWN_SUB_403=1` | 同左 | 实现仍以 IAM sub 直查 `site_members.user_id`（`SITE_ADMIN_IAMSUB_200=0` 或成员不可见）；越权返回他网点（`CROSS_SITE_HIDDEN=0` 或 `SITE_ADMIN_TOTAL` 非 2）；无网点/未知 sub 返回 200（`NO_SITE_403=0`/`UNKNOWN_SUB_403=0`）；编译/测试非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3685.sh r2` | `docs/evidence/3685/R2-staff-members-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`REGRESSION_TESTS_EXIT=0` `REGRESSION_CASE_COUNT=8` `REGRESSION_STAFF_MEMBERS_PASS=1` | 同左 | 任一既有 staff/members 用例失败或未执行到 8 个（`REGRESSION_TESTS_EXIT` 非 0 / `REGRESSION_CASE_COUNT` ≠ 8）；以全量后端测试套件作为行级命令 → 不允许（由批次 gate 承担）→ 对应 token 反向 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3685/R1-staff-members-iam-sub-fix.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3685/R2-staff-members-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 待修 handler = `backend/handlers/staff_members.go:107-152`（`StaffMembersHandler.List` 的权限范围分支）；② 统一身份解析 helper = `backend/handlers/repair_visibility.go:118-133`（`resolveLocalUserIDForScope`：先 `users.iam_sub`，再回退 `users.id`）；③ 权限矩阵/API 契约 = `docs/spec/api/api.md` §10.18.9（网点管理员/员工 `scope=all` 收敛本人所在网点）；④ 路由注册 = `backend/main.go:254`；⑤ 既有测试夹具 = `backend/handlers/staff_members_2386_test.go:32-99`、`backend/handlers/staff_members_direct_2391_test.go:85-132`；⑥ 证据框架 = `scripts/verify-lib.sh` + `scripts/contract-tokens.sh`，runner 模式参照 `scripts/verify-3678.sh`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- backend/handlers/staff_members.go backend/handlers/repair_visibility.go`；`git grep -n 'resolveLocalUserIDForScope\|site_members.*Where("user_id' origin/develop -- backend/handlers`；确认 `staff_members.go:148` 仍是原始 `callerID` 直查、`resolveLocalUserIDForScope` 仍可用。若代码已被他单改动或与当前基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖、不重复改动；`docs/evidence/3685/` 当前不存在（无已接受旧计划）。
- **文档差异**：`docs/spec/api/api.md` §10.18.9 已定义网点角色「本人所在网点」口径，本单修复实现与契约一致，无需改文档；`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/cases/h5-weapp-differences.md`、`README.md` 无冲突或无需同步；`docs/topics/iam/iam.md`（symlink）不改。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不修改路由）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/staff/members` | `backend/main.go:254`；`NewStaffMembersHandler().List` | 修复站点管理员/员工身份解析；R1 新测试与 R2 回归的调用入口 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3685/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；accept 前复检。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `go`/`npm`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：定向 `go test -run` 仅覆盖受影响 handler 用例，不替代全量批次 gate（由父/批次 gate 承担）；R1/R2 均使用真实 PostgreSQL 测试夹具与真实 Gin 路由（非 mock），但真机/预生产复测不属本单（见 Out of Scope）。
- **数据初始化/执行顺序**：① 修改 `backend/handlers/staff_members.go` 权限分支复用 `resolveLocalUserIDForScope`；② 新增 `backend/handlers/staff_members_iam_sub_3685_test.go` 覆盖 IAM sub 差异化、本地 id 回退、无网点/未知 sub 负例；③ 新增 `scripts/verify-3685.sh`（r1/r2/all）；④ fix commit 后在干净 worktree 运行 `bash scripts/verify-3685.sh all` 生成 R1–R2 产物；⑤ 生成 `docs/evidence/3685/plan.md`、`evidence.json`（commit=最新 fix commit，合同行逐字对齐本计划，`pass=true`）与 `pre-ready-3685.json`（`/work` 调用 `pre-ready-check.sh`），提交证据并推送 `issue-3685`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 身份解析统一复用 `resolveLocalUserIDForScope(ctx, db, sub)`：先 `users.iam_sub = sub`，未命中回退 `users.id = sub`；不在 `staff_members.go` 另写一份解析 | Architect（依 Issue 期望与 F2） | 已锁定：R1 `IAM_SUB_DIFFERS_LOCAL_ID=1`、`RESOLVED_LOCAL_ID_MATCH=1`、`SITE_ADMIN_IAMSUB_200=1`、`SITE_MEMBER_IAMSUB_200=1`、`LOCAL_ID_FALLBACK_200=1` | 若发现 helper 语义不符 → 回 Architect 修订，不私改解析 |
| D2 fail-closed 边界：空 `callerID` 保留既有 `403 no caller identity`；解析为空或无 `site_members` 行返回既有 `403 40300 你不在任何网点中`；不返回 200 空列表 | Architect（依既有错误文案契约 F5） | 已锁定：R1 `NO_SITE_403=1`、`UNKNOWN_SUB_403=1` | 无 |
| D3 范围锁定：仅改 `staff_members.go` 权限分支与新增测试/runner；不改 `resolveLocalUserIDForScope`、不改其他 handler、不改响应字段/查询 JOIN/路由/模型/迁移 | Architect（依 Issue 根因与 F4 同族已兼容） | 已锁定：Out of Scope 显式列出；Files 仅含本单文件 | 发现同族阻塞缺陷回 Architect 另立 Issue |
| D4 核心文档与跨端差异：`docs/spec/api/api.md` §10.18.9 权限矩阵已与修复一致，不改核心文档；`docs/topics/iam/iam.md` 为 symlink 不改；`docs/cases/h5-weapp-differences.md` 无新增差异；不触发 `[Core Update Required]` | Architect（依 AGENTS `## Core Documents` 只读核对） | 已锁定：无 Core Update 章节；Out of Scope 列出不改文档 | 无 |
| D5 证据形态：R1 后端构建 + 新定向测试（`-run`）；R2 既有 8 个 staff/members 定向回归；均为真实 DB 夹具 + 真实路由，不把全量 `go test ./...` 当行级命令（由批次 gate 承担） | Architect（依 verification-matrix §9.2 与 light/heavy 边界） | 已锁定：R1/R2 合同 token 与 Evidence Types | 无 |
| D6 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo`/`size:S`/`agent:node-opencode-s16-p16-cab4e0` 为流程/规模/占用标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；已读取 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `contract-check.md`；analyze 阶段 light 只读 | Architect | 已登记；无未知业务标签 | 无 |

## Out of Scope

- 不修改 `resolveLocalUserIDForScope` / `resolveLocalUserIDAny` / `resolveOperatorSiteMemberships` / `permission_manage.go` / `instrument.go` 等 helper 或其他 handler（F4 同族路径已解析或兼容，不在本单扩面）。
- 不修改 `staff_members.go` 的查询字段、JOIN、分页/排序/筛选、响应结构、身份/角色去重逻辑或其他业务角色分支（MerchantAdmin/SystemAdmin/PlatformStaff/默认 403）。
- 不新增/修改 API 路由、模型、数据库迁移、回填脚本或生产/预生产数据库。
- 不修改核心文档（`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/cases/h5-weapp-differences.md`、`README.md`）与 `docs/topics/iam/iam.md`（symlink）。
- 不修改既有 `staff_members_2386_test.go` / `staff_members_direct_2391_test.go` 断言（R2 仅作为回归运行）。
- 不运行全量 `go test ./...` / 全量 pre-ready 作为行级证据（由批次 gate 承担）；不执行预生产部署或真实用户账号复测（部署侧/人工验收另走 `ops-followup.sh` 清单）。

### Workload

- Size: S
- Basis: 后端 1 个产品文件（`staff_members.go` 权限分支 identity 解析，数行改动）+ 1 个新 Go 测试文件（1 个测试函数覆盖 6 场景与负例）+ 1 个证据 runner（2 行合同、2 个证据产物）+ 3 个证据元文件（plan/evidence.json/pre-ready）；无前端、无迁移、无新增端点/依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/staff_members.go`
- `backend/handlers/staff_members_iam_sub_3685_test.go`
- `scripts/verify-3685.sh`

证据产物：

- `docs/evidence/3685/plan.md`
- `docs/evidence/3685/R1-staff-members-iam-sub-fix.txt`
- `docs/evidence/3685/R2-staff-members-regression.txt`
- `docs/evidence/3685/evidence.json`
- `docs/evidence/3685/pre-ready-3685.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

