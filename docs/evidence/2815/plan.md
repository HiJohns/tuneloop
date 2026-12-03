## Accepted Plan

**Issue**: #2815 — 成员改角色路径对 pending 成员仍同步角色模板（假 `role_errors` / 硬失败）
**来源**: #2788（成员创建）→ #2800（单用户创建）→ 本单（成员改角色）；同一根因、同一顺延语义。
**结论**: 缺陷成立。pending（未激活）账号在 IAM 侧只有 `user_task_queues` 里的排队 bind，`user_org_relations` 没有 active 行；改角色入口仍按「关系已存在」做真实写，于是 404 被当成「权限同步失败」报给管理员。

### 根因与现状（只读证据）

| 入口 | 现状 | 症状 |
|---|---|---|
| `PUT /api/sites/:id/members/:uid` | 主角色 `site_admin` → `BindUserToOrganizationWithToken`（无 queued 信号）后照旧 assign；其他角色 → `UpdateUserRoleInOrgWithToken` | 前者 200 + 假 `role_errors`；后者 404 → 502 |
| `PUT /api/admin/merchants/:id/members/:uid` | 同上（`merchant_admin` → bind，其余 update-role），任一步失败即 500 | pending 成员改角色直接失败 |
| `PUT /api/admin/transit-sites/:id/members/:user_id` | 恒 `UpdateUserRoleInOrgWithToken` + `assignTransitRoleTemplate` | 404 → 502；模板失败 → 假 `role_errors` |

已落地的可复用能力（不改动）：`services.BindUserToOrganizationWithTokenDetailed`（返回 `queued`，#2788）、`resolveIAMSub(db, localUserID)`（#2114，本地 `users.id` → IAM sub）、`addMemberResult.DeferredRoles`（#2788 响应形状）。

### 实现步骤

**D1 — IAM 真值读取（单一入口）**
`backend/services/iam_client.go` 新增：
- `func (c *IAMClient) IsUserPending(userID string) (bool, error)`：走 `GetUser`（IAM 用户详情），仅当 `status == "pending"` 返回 `true`；错误原样返回（调用方决定降级策略）。

**D2 — 顺延语义单一实现**
`backend/handlers/site_member_common.go` 新增两个 helper（该文件已是成员域的共享层）：
- `deferredRoleEntry(userID, templateCode string) gin.H` → `{user_id, template_code, reason: "pending_activation"}`（`user_id` = 本地 `users.id`，与三个创建端点逐字段一致）；
- `pendingActivationGuard(iamClient *services.IAMClient, iamSub string) bool`：`true` = IAM 明确 `status=pending`（本次顺延）；`false` = 非 pending **或** 无法判定。无法判定时必须 `log.Printf` 一条 WARN（`pending check unavailable`）并**沿用既有写路径**——禁止把「未知」当 pending（那会静默漏同步），也禁止把「未知」当失败（那会引入新的假告警）。
- 既有 2 处创建路径的 `deferred_roles` 字面量（`backend/handlers/site_member_common.go:367`、`backend/handlers/merchant_member.go:410`）改为调用 `deferredRoleEntry`，行为保持不变（既有 `TestAddMember2788_*` 断言不改，作为回归证据）。

**D3 — 网点成员改角色**（`backend/handlers/site_member.go` `UpdateMemberRole`）
- `site_admin` 分支改用 `BindUserToOrganizationWithTokenDetailed`：`err != nil` → 既有 502（不变）；`queued == true` → 对 `allRoles` 每个角色 append `deferredRoleEntry(userID, code)` + WARN，**跳过** 模板分配循环；
- 非 `site_admin` 分支：先 `iamSub := iamUser.IAMSub` 后 `pendingActivationGuard` → `true` 时对 `allRoles` 每个角色 append 顺延条目 + WARN，**不调用** `UpdateUserRoleInOrgWithToken`、**不调用** assign；`false` 时保持既有 update-role → assign 流程（含 502 fail-fast 与 `role_errors` 可见）；
- 响应 `data.deferred_roles`（非空才加），本地 `site_members.role/roles` 更新保持既有行为。

**D4 — 商户成员改角色**（`backend/handlers/merchant_member.go` `UpdateMemberRole`）
- `merchant_admin` 分支：`BindUserToOrganizationWithTokenDetailed` → `queued` 时顺延（单角色 `template_code = normalizedRole`）+ 跳过模板分配；
- 其他分支：`pendingActivationGuard` → 顺延时跳过 update-role 与模板分配（禁止 500）；
- 响应 `data.deferred_roles`；active 路径的「任一步失败即 500」契约不变。

**D5 — 中转网点成员改角色**（`backend/handlers/transit_site_admin.go` `UpdateTransitSiteMemberRole`）
- 先解析 IAM 主体：`iamSub := resolveIAMSub(db, member.UserID)`，`UpdateUserRoleInOrgWithToken` 与 `assignTransitRoleTemplate` 均改用 `iamSub`（现状把本地 `users.id` 当 IAM 主体传，与 `RemoveMember` 等邻居不一致，属同一代码块内的邻居缺陷）；
- `pendingActivationGuard(iamClient, iamSub)` → `true` 时 append 顺延条目 + 跳过 update-role 与模板分配；
- 响应在**顶层** `deferred_roles`（与同 handler 既有顶层 `role_errors` 同层，`data` 仍是 member 对象，不改其形状）。

**D6 — 定向测试**（`backend/handlers/member_role_change_pending_2815_test.go`）
fake IAM 按 beaconiam 真实行为：pending 账号 bind 返回 `queued`、角色模板 404、用户详情返回 `status=pending`；统计 `bindCalls / updateRoleCalls / assignCalls / lastRoleUserID`。用例逐条对应矩阵 R1 / R2 / R3 / R4。

**D7 — 证据执行器**（`scripts/verify-2815.sh`，模式 `r1`–`r7` 与 `red`）
首行 provenance（`# build=1.0.<短码> # commit=<40 位> # dirty=false`）、`BASE_REF`/`FIX_REF` 可覆盖、重命令经 `scripts/heavy-run.sh`、一次性 PG（`testfixtures.SetupTestDB`，`127.0.0.1:15433`）、证据只落 `docs/evidence/2815/`。

**D8 — 契约文档**（`docs/spec/api/api.md`）
见 `## Core Update`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 网点成员改角色：pending 顺延（两分支）+ 未知态不误顺延 | `backend/handlers/site_member.go`、`backend/handlers/site_member_common.go` | PUT /api/sites/:id/members/:uid | 本地 `site_members` 行存在、IAM 用户 `status=pending`；① 提到 `site_admin` ② 降到 `site_member` 且 `roles` 含 2 个角色 ③ 非管理员分支 + IAM 用户详情不可判定 | backend | ①②：HTTP 200、`data.deferred_roles` 条数 = 请求角色数、`reason=pending_activation`、无 `role_errors`、assign 调用 0、② update-role 调用 0，本地 role/roles 已更新；③：保持既有 502 + 无 `deferred_roles` | `bash scripts/verify-2815.sh r1` |
| R2 商户成员改角色：pending 顺延（两分支） | `backend/handlers/merchant_member.go` | PUT /api/admin/merchants/:id/members/:uid | IAM `status=pending`；① `merchant_admin` ② `merchant_staff` | backend | ①②：HTTP 200（非 500）、`data.deferred_roles` 1 条、`template_code` = 请求角色、assign 调用 0、② update-role 调用 0，本地 `merchant_members.role` 已更新 | `bash scripts/verify-2815.sh r2` |
| R3 中转网点成员改角色：pending 顺延 + IAM 主体取 sub | `backend/handlers/transit_site_admin.go` | PUT /api/admin/transit-sites/:id/members/:user_id | 本地 `users.id != users.iam_sub`，IAM `status=pending` | backend | HTTP 200、顶层 `deferred_roles` 1 条、无 `role_errors`、update-role/assign 调用 0；pending 判定与写调用所用主体均为 `iam_sub`（不是本地 id） | `bash scripts/verify-2815.sh r3` |
| R4 active 路径回归：不顺延、写调用保持 | `backend/handlers/site_member.go`、`backend/handlers/merchant_member.go`、`backend/handlers/transit_site_admin.go` | 三个改角色端点 | IAM `status=active`（本地 id ≠ sub 的中转成员） | backend | 三端点均 HTTP 200、**无** `deferred_roles`、assign 各 1 次、中转 update-role 1 次且主体 = `iam_sub`；既有成员/改角色测试集原样通过（断言零修改） | `bash scripts/verify-2815.sh r4` |
| R5 红绿实证 | `backend/handlers/member_role_change_pending_2815_test.go` | `bash scripts/verify-2815.sh r5`（内部先跑 base 树 `red` 再跑修后 `green`） | base 树（`git archive $BASE_REF`）+ 仅拷入新测试文件 | backend | RED：同一用例 FAIL（pending 顺延缺 `deferred_roles`、出现 `role_errors`）；GREEN：修后同用例 PASS | `bash scripts/verify-2815.sh r5` |
| R6 编译与静态检查 | `backend/services/iam_client.go`、`backend/handlers/` | `bash scripts/verify-2815.sh r6` | 修后干净树 | backend | `go build ./...`、`go vet ./handlers ./services`、`gofmt -l` 无差异、编译冒烟全包通过 | `bash scripts/verify-2815.sh r6` |
| R7 契约文档：三端点 `deferred_roles` 语义 | `docs/spec/api/api.md` | `bash scripts/verify-2815.sh r7` | 修后树 | docs | 三端点各自的响应字段与顺延语义均可检索，且与创建端点共享同一 `pending_activation` 口径 | `bash scripts/verify-2815.sh r7` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 一次性 PG：tenant + site（OrgID 非空）+ 本地成员行；fake IAM 用户详情 `status=pending`、bind 回 `queued`、模板 404 | `SiteMemberHandler.UpdateMemberRole` | `docs/evidence/2815/R1-site-pending.txt` |
| R2 | 同上，merchant + `merchant_members` 行 | `MerchantMemberHandler.UpdateMemberRole` | `docs/evidence/2815/R2-merchant-pending.txt` |
| R3 | 同上，transit site（`type=transit`）+ `users.id != iam_sub` | `UpdateTransitSiteMemberRole` | `docs/evidence/2815/R3-transit-pending.txt` |
| R4 | 三个 fixture 的 `status=active` 对照 + 既有改角色测试集 | 三个改角色端点 | `docs/evidence/2815/R4-active-regression.txt` |
| R5 | `$BASE_REF` 归档树 + 新测试文件 | 同 R1 入口 | `docs/evidence/2815/R5-redgreen.txt` |
| R6 | 修后干净树 | `go build` / `go vet` / `gofmt` / 编译冒烟 | `docs/evidence/2815/R6-build.txt` |
| R7 | 修后 `api.md` | 文本断言 | `docs/evidence/2815/R7-docs.txt` |

### Assertions

- headers: 每条 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`；随后 `GENERATED_AT_HEAD=<HEAD sha>`、`FIX_REF=<fix sha>`。
- 响应形状（R1/R2/R3）：`deferred_roles[]`（网点/商户在 `data` 内，中转在顶层）条目键集合 = `{user_id, template_code, reason}`，`user_id` ∈ 该端点响应 `user_id` 同一 ID 空间（本地 `users.id`），`reason` 恒 `pending_activation`。
- 调用计数（R1/R2/R3）：pending 场景 `assignCalls == 0`、非管理员分支 `updateRoleCalls == 0`；active 场景（R4）`assignCalls == 1`、`updateRoleCalls == 1`。
- ID 集合/派生值（R3/R4）：传给 IAM 的主体 == fixture 的 `users.iam_sub`（≠ 本地 `users.id`）。
- row count：pending 顺延条目数 == 请求角色数（R1 多角色用例为 2）。
- language：错误文案为固定中文/既有英文混排，不新增面向用户的英文泄漏；WARN 日志统一 `WARN role assignment deferred` 前缀。
- provenance：fix commit 是 HEAD 祖先，artifact 在干净树生成。
- negative：pending 场景**不得**出现 `role_errors`、不得返回 502/500；active 场景**不得**出现 `deferred_roles`；未知态**不得**顺延（R1 ③ 必须仍是既有 502 且无 `deferred_roles`）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2815.sh r1` | `docs/evidence/2815/R1-site-pending.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`SITE_ADMIN_HTTP=200`、`SITE_ADMIN_DEFERRED=1`、`SITE_ADMIN_ASSIGN=0`、`SITE_ADMIN_ROLE_ERRORS=0`、`SITE_MEMBER_HTTP=200`、`SITE_MEMBER_DEFERRED=2`、`SITE_MEMBER_UPDATE_ROLE=0`、`SITE_MEMBER_ASSIGN=0`、`SITE_UNKNOWN_HTTP=502`、`SITE_UNKNOWN_DEFERRED=0` | PASS（11 个 token 全为期望值） | pending 仍报 `role_errors` / 仍调 assign / 未知态被当 pending 顺延 → FAIL | dev |
| R2 | `bash scripts/verify-2815.sh r2` | `docs/evidence/2815/R2-merchant-pending.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`MERCHANT_ADMIN_HTTP=200`、`MERCHANT_ADMIN_DEFERRED=1`、`MERCHANT_ADMIN_ASSIGN=0`、`MERCHANT_STAFF_HTTP=200`、`MERCHANT_STAFF_DEFERRED=1`、`MERCHANT_STAFF_UPDATE_ROLE=0`、`MERCHANT_STAFF_ASSIGN=0` | PASS（8 个 token 全为期望值） | pending 返回 500 / 缺 `deferred_roles` / 仍调 assign → FAIL | dev |
| R3 | `bash scripts/verify-2815.sh r3` | `docs/evidence/2815/R3-transit-pending.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`TRANSIT_HTTP=200`、`TRANSIT_DEFERRED=1`、`TRANSIT_ROLE_ERRORS=0`、`TRANSIT_UPDATE_ROLE=0`、`TRANSIT_ASSIGN=0`、`TRANSIT_IAM_SUB_USED=1` | PASS（7 个 token 全为期望值） | 仍返回 502 / 仍用本地 id 调 IAM / 假 `role_errors` → FAIL | dev |
| R4 | `bash scripts/verify-2815.sh r4` | `docs/evidence/2815/R4-active-regression.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`SITE_ACTIVE_DEFERRED=0`、`SITE_ACTIVE_ASSIGN=1`、`MERCHANT_ACTIVE_DEFERRED=0`、`MERCHANT_ACTIVE_ASSIGN=1`、`TRANSIT_ACTIVE_DEFERRED=0`、`TRANSIT_ACTIVE_UPDATE_ROLE=1`、`EXISTING_ROLE_TESTS_EXIT=0`、`EXISTING_ROLE_TESTS_CASES=14`（以 TestUpdateMemberRole / TestUpdateMerchantMemberRole / TestTransitSiteMemberRole / TestMerchantMemberRole 四个前缀计数的顶层用例数） | PASS（9 个 token 全为期望值） | active 被误判顺延（assign 0）/ 既有改角色用例需要改断言才过（CASES≠14）→ FAIL | dev |
| R5 | `bash scripts/verify-2815.sh r5` | `docs/evidence/2815/R5-redgreen.txt` | 首行 provenance + exit 0；含 `RED_EXIT=1`、`RED_SITE_ADMIN_DEFERRED=0`、`RED_SITE_ADMIN_ROLE_ERRORS=1`、`GREEN_EXIT=0`、`GREEN_SITE_ADMIN_DEFERRED=1` | PASS（5 个 token 全为期望值） | base 树也绿（用例没测到缺陷）/ 修后仍红 → FAIL | dev |
| R6 | `bash scripts/verify-2815.sh r6` | `docs/evidence/2815/R6-build.txt` | 首行 provenance + exit 0；含 `BUILD_EXIT=0`、`VET_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | PASS（4 个 token 全为期望值） | 编译/vet/gofmt/编译冒烟失败 → FAIL | dev |
| R7 | `bash scripts/verify-2815.sh r7` | `docs/evidence/2815/R7-docs.txt` | 首行 provenance + exit 0；含 `DOCS_EXIT=0`、`API_SITES_DEFERRED=1`、`API_MERCHANT_DEFERRED=1`、`API_TRANSIT_DEFERRED=1`、`API_PENDING_ACTIVATION_SHARED=1`、`API_DEFERRED_FIELDS=1` | PASS（6 个 token 全为期望值） | 任一端点未登记 `deferred_roles` / 未与创建端点共享同一口径 → FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2815/R1-site-pending.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2815/R2-merchant-pending.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2815/R3-transit-pending.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2815/R4-active-regression.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2815/R5-redgreen.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2815/R6-build.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2815/R7-docs.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |

- 生成器：`scripts/verify-2815.sh`（`r1`–`r7` + `red`；`BASE_REF`/`FIX_REF` 可覆盖；一次性 PG `127.0.0.1:15433`；重命令经 `scripts/heavy-run.sh`；`tmp/` 不作证据）。
- 逐条清单（全部位于 `docs/evidence/2815/`）：`R1-site-pending.txt`、`R2-merchant-pending.txt`、`R3-transit-pending.txt`、`R4-active-regression.txt`、`R5-redgreen.txt`、`R6-build.txt`、`R7-docs.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | runtime | 一次性 PG + 真实 `UpdateMemberRole` + fake IAM（queued/404/不可判定三态） |
| R2 | runtime | 同 R1，商户端点 |
| R3 | runtime | 同 R1，中转端点 + IAM 主体 ID 断言 |
| R4 | runtime | active 对照 + 既有改角色测试集原样回归 |
| R5 | runtime | base 树（`git archive $BASE_REF`）必须红 / 修后必须绿 |
| R6 | build | `go build ./...` / `go vet` / `gofmt -l` / 编译冒烟 |
| R7 | static | `docs/spec/api/api.md` 文本断言 |

## Input Truth & Tool Preflight

- **Source of truth**
  - 顺延口径 = #2788 D2（`queued` / pending ⇒ `deferred_roles` + WARN，`role_errors` 只记真实失败），实现参照 `backend/handlers/site_member_common.go:354-372`；
  - 响应字段形状 = 三个成员创建端点（`{user_id, template_code, reason=pending_activation}`）；
  - IAM 侧事实 = beaconiam `internal/handler/org_handler.go:1101-1126`（pending 只入队、正文含 `queued`）与 `internal/handler/permission_handler.go`（无 active 关系时角色写入 404）；
  - 本地 id ↔ IAM sub 解析 = `resolveIAMSub`（`backend/handlers/member_invite_2114.go:86-92`），`RemoveMember` 已按该口径传参。
- **实施前差异核对（结果写进 Work Summary）**
  - `grep -rn "BindUserToOrganizationWithToken(" backend/handlers/site_member.go backend/handlers/merchant_member.go` → 实施前各 1 处、实施后 0 处；
  - `grep -rn "pendingActivationGuard\|deferredRoleEntry" backend/handlers` → 实施前 0，实施后每个入口 1 处；
  - `grep -n "member.UserID" backend/handlers/transit_site_admin.go` → 实施后 IAM 调用点不再出现（改用 `iamSub`）；
  - `git diff --stat` 只应出现 `### Files` 列出的路径。
- **损坏输入拒绝规则**
  - IAM 用户详情返回不可解析/非 2xx：视为**不可判定** → WARN + 既有写路径（不得顺延、不得改变错误码）；
  - IAM 明确 `status=pending` 才顺延；`queued` 与 HTTP 200 同时出现才算排队（正文不含 `queued` = 关系已建立，照常 assign）；
  - 用户无 `iam_sub`（空）→ 不进 IAM 分支（既有行为不变）。
- **工具盲区（Work Summary 必须记录）**
  - fake IAM 无法证明预生产 pending 账号分布；真实机器验证属部署侧只读复验（单独列出，不写成已完成）；
  - 激活后模板补发不在本单能力内（beaconiam `AcceptTasks` 只落地关系角色）；已在 #2368 跟踪；
  - `analyze` 阶段只读代码/文档，不跑 `go build/test`（轻节点口径）。

## Decision Lock

| ID | 项 | 裁定 | 状态 |
|---|---|---|---|
| D1 | pending 判定来源 | IAM 用户详情 `status`（`IsUserPending`），**不**用本地 `users.status`：本地状态在受邀激活后不会回写 `active`（`handleUserActivated` 只处理邀请绑定），用它判定会把活跃账号误判为 pending → 静默漏同步 | 本计划锁定 |
| D2 | 不可判定时的行为 | 「明确 pending → 顺延」；「不可判定 → WARN + 既有写路径」。禁止把未知当 pending（静默漏同步），也禁止把未知当失败（新增假告警）。后续写失败仍按既有 502/500 显式返回 | 本计划锁定（Architect） |
| D3 | 响应字段位置 | 网点/商户：`data.deferred_roles`（与创建端点一致）；中转：顶层 `deferred_roles`（与该 handler 既有顶层 `role_errors` 同层，`data` 仍为 member 对象、形状不变） | 本计划锁定 |
| D4 | `deferredRoleEntry` 单一实现 | 新建 helper 并回填既有 2 处创建路径字面量（行为不变，`TestAddMember2788_*` 断言不改） | 本计划锁定 |
| D5 | 前端是否同改 | **不改**：消除假失败后改角色成功态文案（`角色已更新`）仍成立；`deferred_roles` 在改角色响应中的用户提示涉及新的产品文案（创建路径文案「已添加，激活后自动分配权限」不适用于改角色），属可选增强，不在本单 | Architect |
| D6 | 中转端点 ID 空间 | 同一 handler 内改用 `resolveIAMSub`（与 `RemoveMember` 一致），属邻居对齐；未改其它端点既有 ID 传参口径 | 本计划锁定 |
| D7 | 激活后模板补发 | 不在本单：`AcceptTasks` 只落地关系角色，模板补发由 #2368 跟踪（跨仓、需 beaconiam 变更） | 已跟踪 #2368 |

## Out of Scope

- 人员管理编辑（`PUT /api/users/:id` 的 roleChanged 分支）与角色设置（`PUT /api/admin/users/:id/roles`）：同类假信号，已另立 **#2816**（复用本单 helper），不在本单实现。
- 前端提示与文案（`frontend-pc/src/components/SiteMemberManagement.jsx`、`MerchantMemberManagement.jsx`）与 `docs/spec/ui/ui.md`：见 D5。
- 激活后角色模板补发（跨仓，见 D7 / #2368）。
- 本地 `users.status` 在受邀激活后不回写 `active` 的问题：独立缺陷，不在本单（见 D1 依据）。
- 任何数据库迁移、任何 IAM/beaconiam 代码改动。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §网点成员角色（`PUT /api/sites/:id/members/:uid`） | 只写 `role_errors` 与主角色失败 502 语义 | 增加响应 `data.deferred_roles[{user_id,template_code,reason=pending_activation}]`：pending 成员改角色时每个请求角色一条、跳过模板分配、不写 `role_errors`；`site_admin` 分支以 bind `queued` 判定，其余分支以 IAM `status` 判定，不可判定时沿用既有写路径 | 新增响应字段与失败语义变化，契约必须先于实现可查 |
| `docs/spec/api/api.md` §12.3.5.3 修改商户成员角色（`PUT /api/admin/merchants/:id/members/:uid`） | 只有 40002/40400 错误码 | 同上：顺延语义 + 响应 `data.deferred_roles`；active 路径 500 契约不变 | 同上 |
| `docs/spec/api/api.md` 中转网点成员改角色（`PUT /api/admin/transit-sites/:id/members/:user_id`） | 未登记该端点契约 | 新增小节：请求 `{role}`、响应 `data`=成员对象 + 顶层 `role_errors`/`deferred_roles`；IAM 主体取 `users.iam_sub`（非本地 id） | 端点此前无契约，改动后必须可查 |
| `docs/spec/api/api.md` §成员创建：密码模式与 pending 角色顺延 | 仅覆盖三个创建端点 | 扩写为「pending 顺延」统一口径：创建 + 改角色四类端点共用 `{user_id,template_code,reason=pending_activation}` 与「`role_errors` 只保留真实失败」 | 避免下游按创建端点口径推断改角色端点 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2815 --summary-file tmp/pre-ready-2815-summary.md --changed-files tmp/pre-ready-2815-changed.txt --evidence-file docs/evidence/2815/evidence.json --report docs/evidence/2815/pre-ready-2815.json`
- 行级验证：`bash scripts/verify-2815.sh r1 r2 r3 r4 r5 r6 r7`。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担（本单只跑定向用例 + `go build ./...` + `go vet` + 编译冒烟）。
- 部署侧：见「部署侧复验（需 Owner 授权）」。

## Dependencies

- 无

### Existing Assertions（既有断言翻转清单）

- 本单**无需翻转**既有断言：pending 改角色此前无任何用例覆盖（`grep` 结果为空），active 路径断言语义不变。
- 需保持不变的回归面（R4 证明）：`TestUpdateMemberRole_MultiRoleSaveReadBack` / `TestUpdateMemberRole_NormalizesAndDedupes`（`site_member_test.go`）、`member_role_iam_fail_2461_test.go` 全部用例、`role_failfast_regression_2461_test.go`、`merchant_member_test.go`、`transit_site_admin_test.go`、`TestAddMember2788_*`（创建路径顺延形状）。
- 判定：若上述任一用例必须改断言才能通过 → 视为语义回归，STOP 并按 `root_cause: plan_gap` 升级，不得就地修改期望值。

### Files（变更文件清单）

- `backend/services/iam_client.go`
- `backend/handlers/site_member_common.go`
- `backend/handlers/site_member.go`
- `backend/handlers/merchant_member.go`
- `backend/handlers/transit_site_admin.go`
- `backend/handlers/member_role_change_pending_2815_test.go`
- `scripts/verify-2815.sh`
- `docs/spec/api/api.md`
- `docs/evidence/2815/plan.md`
- `docs/evidence/2815/R1-site-pending.txt`
- `docs/evidence/2815/R2-merchant-pending.txt`
- `docs/evidence/2815/R3-transit-pending.txt`
- `docs/evidence/2815/R4-active-regression.txt`
- `docs/evidence/2815/R5-redgreen.txt`
- `docs/evidence/2815/R6-build.txt`
- `docs/evidence/2815/R7-docs.txt`
- `docs/evidence/2815/evidence.json`
- `docs/evidence/2815/pre-ready-2815.json`

### Workload

- Size: M
- Basis: 5 个后端文件（IAM 读取 + 2 个共享 helper + 3 个改角色入口对称 + 中转 ID 空间邻居修复）+ 1 个新增测试文件（5 组用例）+ 1 个证据执行器（r1–r7 + red）+ 1 份核心文档（4 处）+ 7 份证据产物 + evidence.json；零 migration、零前端改动、零新依赖
- Confidence: high（与已验收的 #2788/#2800 逐行同形；三个端点结构对称；既有 active 路径不改语义）

### 部署侧复验（需 Owner 授权，不在代码范围）

1. 预生产（preweb）用 pending 成员执行一次改角色：期望成功提示、无「部分角色权限分配失败」告警、响应含 `deferred_roles`。
2. 预生产挑一个 `users.id != iam_sub` 的中转网点成员改角色：期望成功（此前 502）。
3. 上述两项由 `/review` PASS 收口时经 `scripts/ops-followup.sh` 建 `waitForConfirm` 追踪单（含回执要求）；本单不预建。

*Model: DeepSeek V4.1 Flash 1017*

