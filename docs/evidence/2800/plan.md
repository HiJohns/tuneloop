## Accepted Plan — #2800 [Follow-up] 单用户创建 `POST /api/users` 邀请分支：pending 账号角色分配顺延（不再产生假 `role_errors`）

Tags: bug, code:go, code:test, code:doc

> **Follow-up of #2788**（`followup:acceptance`，fingerprint `ac7d04265d5b`）。#2788 的 D2/D4 只覆盖**三个成员创建端点**
> （`/sites/:id/members`、`/admin/transit-sites/:id/members`、`/admin/merchants/:id/members`），**单用户创建 `POST /api/users`
> 未同步**：邀请模式（无密码 + 邮箱）创建的 pending 账号，IAM bind 只入队，代码仍继续调角色模板分配 → IAM 404 →
> 响应 `role_errors` → PC「已创建，但部分角色权限分配失败」。这是 #2788 现象② 的**同根因假失败信号**，属冻结矩阵外的遗漏。

### 1. 结论与范围

1. `CreateUser` 的 bind 改用 `BindUserToOrganizationWithTokenDetailed`；`queued == true` 时记 `deferred_roles` +
   WARN 日志，**不调用** `AssignRoleTemplateToUserWithToken`，`role_errors` 只保留真实失败（与 #2788 D2 完全同口径）。
2. 响应 `data` 新增 `deferred_roles[{user_id, template_code, reason}]`（形状与三个成员端点**逐字段一致**）。
3. 新增定向测试：邀请分支顺延（assign 计数 0 / `role_errors` 缺失 / 本地 `status=pending`）+ 直接激活分支负例对照
   （证明门闩不过度触发）+ 既有 4 个 CreateUser 用例回归；**红绿实证**（base 树必红、修后必绿）。
4. `docs/spec/api/api.md` §10.18.1 补 `deferred_roles` 契约与 pending 语义。
5. 证据执行器 `scripts/verify-2800.sh`（r1–r5）+ 5 份产物 + `evidence.json`。

**明确不做**：不改三个成员端点（#2788 已交付）；不改前端 `StaffManagement.jsx`（邀请分支已有 `Modal.info`「激活前不可登录」，
假 `role_errors` 消除后即无缺陷，且 ui.md 未对该页承诺 deferred 提示）；不改 IAM（根因单 HiJohns/beaconiam#522 与本单无关）。

### 2. 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | `CreateUser` 用 `BindUserToOrganizationWithToken`（**无** `queued` 信号），bind 成功后无条件走模板分配 | `backend/handlers/user_staff.go:474`、`:496-505` |
| 2 | 该 bind 包装只是 `Detailed` 的丢弃返回值版本（`_, err := c.BindUserToOrganizationWithTokenDetailed(...)`） | `backend/services/iam_client.go:1598-1601` |
| 3 | `Detailed` 已把「响应含 `queued`」识别为「pending 账号、关系未建立」 | `backend/services/iam_client.go:1638-1643` |
| 4 | pending 账号分配模板必然 404（IAM 无 active 关系）→ 写 `role_errors` | beaconiam `internal/handler/permission_handler.go:209-212`（Issue 引用） |
| 5 | 邀请模式 = 无 `auto_generate` 且无 `password`（此时邮箱必填），IAM 创建出 pending 账号 | `backend/handlers/user_staff.go:401-435`（`hasPassword` 三分支 + `!hasPassword && email=="" → 40002`） |
| 6 | 直接激活模式（`auto_generate` 或 `password`）→ `SkipActivation=true`、`hasPassword=true`、本地 `status=active` | `backend/handlers/user_staff.go:414-427`、`:452-462` |
| 7 | 兄弟端点已用 `Detailed` + `deferred_roles`，可逐行对照 | `backend/handlers/site_member_common.go:354-372`、`merchant_member.go:399-420` |
| 8 | 前端把 `role_errors` 显示为「已创建，但部分角色权限分配失败，可在成员详情中重新分配」 | `frontend-pc/src/pages/StaffManagement.jsx:338-341` |
| 9 | 既有 CreateUser 用例的 fake bind 响应**不含** `queued` → 改用 `Detailed` 后行为不变（无需翻转断言） | `backend/handlers/create_user_2068_test.go:31-46`、`all_users_bio_2073_test.go:60-70`、`create_technician_2679_test.go:55-65` |

**结论**：可交付修复 = ① 单点接线（`Detailed` + `queued` 门闩，与兄弟端点同形）；② 响应字段与三端点同构；
③ 定向测试 + 负例对照 + 红绿实证；④ `api.md` 契约同步。**不动本地 `users` 派生**（`role/roles` 仍由
`DeriveRoles` 写入，`status` 取 IAM 真值 pending，与 #2788 D2 一致）。

### 3. 变更点

**B1. `backend/handlers/user_staff.go`：bind 换 `Detailed` + `queued` 门闩**

- `CreateUser` 中（`:470-510`）：
  ```go
  queued, err := iamClient.BindUserToOrganizationWithTokenDetailed(userToken, user.IAMSub, orgID, iamRole, operatorID)
  if err != nil { /* 既有 rollback/purge 50000 分支，逐字保留 */ }
  if queued {
      log.Printf("[CreateUser] WARN role assignment deferred: pending activation user=%s org=%s code=%s", user.IAMSub, orgID, resolvedRole)
      deferredRoles = append(deferredRoles, gin.H{
          "user_id":       user.ID,
          "template_code": resolvedRole,
          "reason":        "pending_activation",
      })
  } else {
      /* 既有 ListRoleTemplates + AssignRoleTemplateToUserWithToken 分支，逐字保留 */
  }
  ```
- 新增局部切片 `deferredRoles := make([]gin.H, 0)`（与 `roleErrors` 并列，**不得**把顺延塞进 `roleErrors`）。
- 失败路径不变：`err != nil` 仍走既有 orphan/purge + `50000`（不因新签名改变错误语义）。
- 本地落库事务不变（pending 账号仍建 `users` 行 + 归属行，`users.status` 由 `iamResp.Status` 决定，`:452-462`）。

**B2. 响应透出 `data.deferred_roles`**

- 在 `respData` 组装处（`:601-612`）追加：
  ```go
  if len(deferredRoles) > 0 { respData["deferred_roles"] = deferredRoles }
  ```
- 形状 `{user_id, template_code, reason}` 与 `site_member_common.go:367-371` 逐字段一致（`user_id` = 本地 `users.id`）。

**B3. 新增测试 `backend/handlers/create_user_invite_deferred_2800_test.go`**

- 复用 #2788 的 fake IAM 手法（`member_password_modes_2788_test.go:56-180`：`/api/v1/users` 建号、bind 返回 `queued`、
  `/roles` 计数并 404），自带独立 fake（不改 #2788 文件）。
- `TestCreateUser2800_InviteDefersRoles`：邀请模式（无密码 + email）→ 200/20000；`deferred_roles` 长度 1、
  `template_code=site_member`、`reason=pending_activation`、`role_errors` 缺失、assign 调用计数 **0**、本地 `users.status=pending`。
- `TestCreateUser2800_DirectActivationAssigns`（负例对照，防门闩过度触发）：`auto_generate=true` → bind 返回非 queued →
  assign 调用计数 **1**、`deferred_roles` 缺失、`role_errors` 缺失、本地 `status=active`。
- 断言同时 `t.Logf` 机器可判定 token（供 `verify-2800.sh` 抓取）。

**B4. `docs/spec/api/api.md`（核心）§10.18.1 创建用户**

- 响应示例/字段说明补 `deferred_roles[]`；补 pending 语义（邀请模式 bind 只入队 → 角色分配顺延、不进 `role_errors`、
  账号激活后由 IAM 关系恢复），并与 §成员创建端点的 `deferred_roles` 说明互相引用。

**B5. `scripts/verify-2800.sh`（r1–r5 证据生成器）**

- provenance 首行 + `RESULT` 末行；重命令经 `~/.config/opencode/scripts/heavy-run.sh`；一次性 PG（`POSTGRES_PORT=15433`）。
- `r3` 红绿：`git archive <BASE_REF>` 出 base 树，只把新测试文件拷进去跑同一用例，必须 FAIL；修后树必须 PASS。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 邀请分支（pending）顺延：不 assign、不产生 `role_errors`、透出 `deferred_roles` | `backend/handlers/user_staff.go`、`backend/handlers/create_user_invite_deferred_2800_test.go` | `POST /api/users`（`bash scripts/verify-2800.sh r1`） | 邀请模式：无 `password`、无 `auto_generate`、有 email；fake IAM 建号返回 `status=pending`、bind 返回 `queued`、`/roles` 404 且计数 | backend（一次性 PG + fake IAM） | 200/20000；`deferred_roles` 长度 1、`template_code=site_member`、`reason=pending_activation`、`user_id` = 本地 users.id；`role_errors` 缺失；assign 调用 **0**；本地 `users.status=pending` | R1 |
| R2 直接激活分支不误伤 + 既有 CreateUser 用例回归 | `backend/handlers/user_staff.go`、`backend/handlers/create_user_invite_deferred_2800_test.go` | `POST /api/users`（`bash scripts/verify-2800.sh r2`） | ①`auto_generate=true`（bind 非 queued）②既有 4 用例：`TestCreateUser2068_TechnicianMergedAndConflict`、`TestCreateUser2073_BioAllTypesAndDualWrite`、`TestCreateTechnician2679_UserAndProfileThenUsernameConflictNoHalfState`、`TestCreateUserOrphanMark_2364` | backend | ①assign 调用 **1**、`deferred_roles` 缺失、`role_errors` 缺失、本地 `status=active`；②4 用例全绿（断言未改） | R2 |
| R3 红绿实证（base 树必红 → 修后必绿） | `backend/handlers/create_user_invite_deferred_2800_test.go`（仅此文件拷入 base 树） | `bash scripts/verify-2800.sh r3` | base = `BASE_REF`（修前 `develop` HEAD）；红样用例 = R1 用例 | backend（一次性 PG，两棵树） | `RED_EXIT=1`（`CASE_INVITE_ASSIGN=1` + `role_errors` 非空）、`GREEN_EXIT=0` | R3 |
| R4 编译/静态 | 后端包 | `bash scripts/verify-2800.sh r4`（`go build ./...`、`go vet ./handlers ./services`、`gofmt -l`、`go test ./... -run '^$'`） | 修后工作树 | backend | `BUILD_EXIT=0`、`VET_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | R4 |
| R5 文档契约（api.md §10.18.1） | `docs/spec/api/api.md` | `bash scripts/verify-2800.sh r5` | 修后文本 | 文档 | `API_DEFERRED_ROLES=1`、`API_PENDING_SEMANTICS=1`、`API_ROLE_ERRORS_REAL_ONLY=1`、`API_ENDPOINT_POST_USERS=1` | R5 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | `SeedTenantFK(T)` + site(S,T) + fake IAM：建号 `{user_id,status:"pending"}`、bind 正文含 `queued`、`/roles` 404 且计数；请求 `{username,name,email,role:site_member}`（无密码、无 auto_generate） | `UserStaffHandler.CreateUser`（`POST /api/users`） | `docs/evidence/2800/R1-invite-deferred.txt` |
| R2 | ①同 R1 但 `auto_generate=true` 且 bind 返回非 queued（`{"data":{}}`）②既有 4 用例（git 原样） | 同上 | `docs/evidence/2800/R2-direct-and-regression.txt` |
| R3 | `git archive <BASE_REF>` 干净树 + 仅拷入 `create_user_invite_deferred_2800_test.go` | 同上（base 树 handler 为修前实现） | `docs/evidence/2800/R3-redgreen.txt` |
| R4 | 修后工作树 + 一次性 PG 模板库 | `go build ./...` / `go vet ./handlers ./services` / `gofmt -l` / `go test ./... -run '^$'` | `docs/evidence/2800/R4-build.txt` |
| R5 | 修后 `docs/spec/api/api.md` | `bash scripts/verify-2800.sh r5`（文本断言） | `docs/evidence/2800/R5-docs.txt` |

### Assertions

- R1：`GO_TEST_EXIT=0`、`CASE_INVITE_DEFERRED=1`、`CASE_INVITE_REASON=pending_activation`、`CASE_INVITE_TEMPLATE=site_member`、`CASE_INVITE_USER_ID_MATCH=1`、`CASE_INVITE_ASSIGN=0`、`CASE_INVITE_ROLE_ERRORS=0`、`CASE_INVITE_LOCAL_STATUS=pending`。
- R2：`GO_TEST_EXIT=0`、`CASE_ACTIVE_ASSIGN=1`、`CASE_ACTIVE_DEFERRED=0`、`CASE_ACTIVE_ROLE_ERRORS=0`、`CASE_ACTIVE_LOCAL_STATUS=active`、`REGRESSION_CASES=4`、`REGRESSION_EXIT=0`。
- R3：`RED_EXIT=1`、`RED_INVITE_ASSIGN=1`、`RED_INVITE_ROLE_ERRORS=1`、`GREEN_EXIT=0`、`GREEN_INVITE_ASSIGN=0`。
- R4：`BUILD_EXIT=0`、`VET_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`。
- R5：`DOCS_EXIT=0`、`API_DEFERRED_ROLES=1`、`API_PENDING_SEMANTICS=1`、`API_ROLE_ERRORS_REAL_ONLY=1`、`API_ENDPOINT_POST_USERS=1`。
- 负例（必须判红，不得恒真）：
  - 保留 `BindUserToOrganizationWithToken`（不用 `Detailed`）→ R1 `CASE_INVITE_ASSIGN` 变 1、`CASE_INVITE_ROLE_ERRORS` 变 1 → 判红（即 base 树行为，R3 红样）；
  - 把 `queued` 分支也塞进 `roleErrors` → R1 `CASE_INVITE_ROLE_ERRORS` 变 1 → 判红；
  - 门闩写成「只要 bind 成功就顺延」（不看 `queued`）→ R2 `CASE_ACTIVE_ASSIGN` 变 0 → 判红；
  - `deferred_roles[].user_id` 填 IAM sub（非本地 id）→ R1 `CASE_INVITE_USER_ID_MATCH` 变 0 → 判红；
  - 不写 api.md → R5 `API_DEFERRED_ROLES` 变 0 → 判红。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2800.sh r1` | `docs/evidence/2800/R1-invite-deferred.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`CASE_INVITE_DEFERRED=1`、`CASE_INVITE_REASON=pending_activation`、`CASE_INVITE_TEMPLATE=site_member`、`CASE_INVITE_USER_ID_MATCH=1`、`CASE_INVITE_ASSIGN=0`、`CASE_INVITE_ROLE_ERRORS=0`、`CASE_INVITE_LOCAL_STATUS=pending` | PASS（8 个 token 全为期望值） | 仍调 assign / 顺延写进 `role_errors` / 缺 `deferred_roles` → FAIL | dev |
| R2 | `bash scripts/verify-2800.sh r2` | `docs/evidence/2800/R2-direct-and-regression.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`CASE_ACTIVE_ASSIGN=1`、`CASE_ACTIVE_DEFERRED=0`、`CASE_ACTIVE_ROLE_ERRORS=0`、`CASE_ACTIVE_LOCAL_STATUS=active`、`REGRESSION_CASES=4`、`REGRESSION_EXIT=0` | PASS（7 个 token 全为期望值） | 直接激活被误判顺延（assign 0）/ 既有 4 用例被改断言才过（`REGRESSION_CASES≠4`）→ FAIL | dev |
| R3 | `bash scripts/verify-2800.sh r3` | `docs/evidence/2800/R3-redgreen.txt` | 首行 provenance + exit 0；含 `RED_EXIT=1`、`RED_INVITE_ASSIGN=1`、`RED_INVITE_ROLE_ERRORS=1`、`GREEN_EXIT=0`、`GREEN_INVITE_ASSIGN=0` | PASS（5 个 token 全为期望值） | 红样不红（base 树也通过 = 用例没测到缺陷）→ FAIL | dev |
| R4 | `bash scripts/verify-2800.sh r4` | `docs/evidence/2800/R4-build.txt` | 首行 provenance + exit 0；含 `BUILD_EXIT=0`、`VET_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | PASS（4 个 token 全为期望值） | 编译/vet/gofmt 失败 → FAIL | dev |
| R5 | `bash scripts/verify-2800.sh r5` | `docs/evidence/2800/R5-docs.txt` | 首行 provenance + exit 0；含 `DOCS_EXIT=0`、`API_DEFERRED_ROLES=1`、`API_PENDING_SEMANTICS=1`、`API_ROLE_ERRORS_REAL_ONLY=1`、`API_ENDPOINT_POST_USERS=1` | PASS（5 个 token 全为期望值） | api.md 未登记 `deferred_roles` / 未写 pending 语义 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2800.sh`（`r1`–`r5`；首行 provenance、`BASE_REF`/`FIX_REF` 可覆盖、重命令经 `heavy-run.sh`、
  一次性 PG `127.0.0.1:15433`、`tmp/` 不作证据；`r3` 的 base 树只拷入新测试文件）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，其后 `GENERATED_AT_HEAD=<HEAD sha>` 与 `FIX_REF=<fix sha>`。
- 逐条清单（全部位于 `docs/evidence/2800/`）：
  - `docs/evidence/2800/R1-invite-deferred.txt`
  - `docs/evidence/2800/R2-direct-and-regression.txt`
  - `docs/evidence/2800/R3-redgreen.txt`
  - `docs/evidence/2800/R4-build.txt`
  - `docs/evidence/2800/R5-docs.txt`
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | runtime | 一次性 PG + 真实 `CreateUser`（`POST /api/users`）+ fake IAM |
| R2 | runtime | 同 R1（直接激活对照 + 既有 4 用例原样回归） |
| R3 | runtime | base 树（`git archive <BASE_REF>`）跑同一用例必红 vs 修后必绿 |
| R4 | build | `go build ./...` / `go vet` / `gofmt` / 编译冒烟 |
| R5 | doc | `docs/spec/api/api.md` 文本断言 |

### Input Truth & Tool Preflight

- **Source of truth**
  - 顺延口径 = #2788 D2（`queued` ⇒ `deferred_roles` + WARN，`role_errors` 只记真实失败），实现参照
    `backend/handlers/site_member_common.go:354-372`；
  - 响应字段形状 = 三个成员端点（`user_id` / `template_code` / `reason=pending_activation`）；
  - 密码模式判定 = `backend/handlers/user_staff.go:401-435`（`auto_generate` / `password` / 邀请三分支）。
- **实施前差异核对（先跑，结果写进 Work Summary）**
  - `grep -n "BindUserToOrganizationWithToken(" backend/handlers/user_staff.go` → 实施前 1 处（`:474`），实施后 0 处；
  - `grep -n "BindUserToOrganizationWithTokenDetailed" backend/handlers/user_staff.go` → 实施前 0，实施后 1；
  - `grep -rn "role_errors" backend/handlers/create_user_2068_test.go backend/handlers/iam_orphan_2364_test.go` → 均为 0（既有断言不涉及该字段，无需翻转）；
  - `git diff --stat <fix>` 只应出现：`backend/handlers/user_staff.go`、1 个新测试文件、`docs/spec/api/api.md`、`scripts/verify-2800.sh`、`docs/evidence/2800/*`。
- **损坏输入拒绝规则**
  - fake/真实 IAM bind 返回非 200 → 走既有 `50000` + orphan 标记（不降级为顺延）；
  - `queued` 与 HTTP 200 同时出现才顺延；正文不含 `queued` → 视为关系已建立，照常 assign；
  - 本地 `users.status` 取 IAM 真值；IAM 缺省 → `pending`（既有 `:457-461` 逻辑不改）。
- **工具盲区（必须由 Work Summary 记录）**
  - 一次性 PG + fake IAM 不能证明预生产 IAM 的真实 queued 分布（哪些邀请账号 pending）→ 属部署侧只读复验，不在本单合同行；
  - `analyze` 阶段只读代码与文档，不跑 `go build/test`（轻节点口径，#123）。

### Decision Lock

| ID | 项 | 裁定 | 状态 |
|---|---|---|---|
| D1 | 顺延与失败的分界 | `queued == true` ⇒ `deferred_roles` + WARN，**不调用** assign；`role_errors` 只保留真实失败（与 #2788 D2 同口径） | 本计划锁定 |
| D2 | 响应字段形状 | `deferred_roles[{user_id(本地 users.id), template_code, reason=pending_activation}]`，与三个成员端点逐字段一致 | 本计划锁定 |
| D3 | 前端是否同改 | **不改**：消除假 `role_errors` 后即无缺陷；邀请分支已用 `Modal.info` 说明「激活前不可登录」，ui.md 未对该页承诺 deferred 提示；新增提示属可选增强，不构成本单缺口 | Architect |
| D4 | 既有测试处理 | 既有 CreateUser 用例 fake bind 不含 `queued` ⇒ 行为不变，**断言一行不改**；新断言一律进 `create_user_invite_deferred_2800_test.go` | 本计划锁定 |
| D5 | 根因归属 | IAM 侧「同 org 冲突不升级角色」与本单无关；本单只修 tuneloop 的**假失败信号**，不在应用层做角色补偿（`AGENTS.md`《根因下沉预判》） | 本计划锁定 |
| D6 | 全量回归 | Gate Scope local + 看板 #2450（OPEN + `type:batch`）：本单跑定向用例 + `go build ./...` + 编译冒烟，全量由批次 gate 承担 | Architect + Owner |
| D7 | 证据一律由 `scripts/verify-2800.sh` 生成，重命令经 `heavy-run.sh`，`tmp/` 不作证据 | 一次性 PG `127.0.0.1:15433`，不可达 → `exit 2` | 本计划锁定 |

### Out of Scope

- 三个成员创建端点（`/sites/:id/members`、`/admin/transit-sites/:id/members`、`/admin/merchants/:id/members`）：#2788 已交付，本单不改。
- 前端 `StaffManagement.jsx` / `SiteMemberManagement.jsx`：本单不改（D3；后者由 #2801 处理 deferred 提示）。
- 预生产真实 pending 账号的只读复验（邀请邮件链路、激活后角色是否自动补齐）：部署侧，不在本单合同行。
- 全量 `go test ./...`：由批次看板 #2450 承担（D6）。
- IAM 侧行为（bind 入队语义、激活后补关系）：beaconiam 仓库，不在本单。

### Workload

- Size: S
- Basis: 1 个 handler（bind 换 Detailed + `queued` 门闩 + 响应字段，约 15 行）+ 1 个新测试文件（2 用例 + 4 用例回归）
  + 1 份核心文档（api.md 1 节）+ 1 个证据脚本（5 模式）+ 5 条证据行；无 migration、无新依赖、无前端改动
- Confidence: high（兄弟端点同形实现可逐行对照；`Detailed` 已存在且有既有用例覆盖）

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 修一处漏同类 | #2788 只覆盖三个成员端点，单用户创建 handler 未同步 → 同一假信号在另一入口存活 | 本单补该入口；R1/R2 同时钉死「顺延」与「直接激活」两支 |
| 假失败信号 | pending 账号分配模板必 404，却被报成「权限分配失败」，误导管理员 | `queued` ⇒ `deferred_roles`；R1 `CASE_INVITE_ROLE_ERRORS=0` |
| 门闩过度触发 | 若「bind 成功即顺延」，直接激活账号会永远拿不到角色 | R2 负例对照 `CASE_ACTIVE_ASSIGN=1` |
| 字段形状分叉 | 四个创建入口若各写一套 deferred 形状，前端需多份解析 | D2 与三端点逐字段一致 + R1 `CASE_INVITE_TEMPLATE` / `USER_ID_MATCH` |
| 只测 happy path | 无红样则无法证明用例真的测到缺陷 | R3 红绿实证（base 树必红） |
| 用测试迁就实现 | 改既有断言最易造成假绿 | D4 既有断言不改，`REGRESSION_CASES=4` |
| 契约滞后 | 新响应字段不进 api.md，下游按旧口径把顺延当失败 | B4 同步 api.md + R5 四个 token |
| 本地缓存谎报 | 顺延后本地仍按 `active` 落库，前端以为账号可用 | 本地 `status` 取 IAM 真值（`:452-462` 不改）+ R1 `CASE_INVITE_LOCAL_STATUS=pending` |
| 回滚路径被新签名破坏 | 换 `Detailed` 时丢掉 `err` 分支的 orphan/purge 语义，失败时留孤儿 | B1 逐字保留 `err != nil` 分支（orphan 标记 + `50000`）+ R2 含 `TestCreateUserOrphanMark_2364` 回归 |

### 既有断言/夹具变更清单（语义变更必备）

| 位置 | 旧期望/旧输入 | 新期望/新输入 | 理由 |
|---|---|---|---|
| `backend/handlers/user_staff.go:474`（bind 调用） | `BindUserToOrganizationWithToken`（丢弃 `queued`） | `BindUserToOrganizationWithTokenDetailed`（`queued` 门闩） | 顺延语义需要 `queued` 信号 |
| `backend/handlers/user_staff.go:601-612`（响应组装） | 仅 `role_errors`（若有） | 追加 `deferred_roles`（若有） | 与三个成员端点同构 |
| 既有 CreateUser 用例（4 个） | fake bind 不含 `queued`，断言不变 | **断言不改**（仅本单复跑） | 行为在本单前后一致（非 queued ⇒ 直接 assign） |
| `docs/spec/api/api.md` §10.18.1 | 响应无 `deferred_roles`；未写 pending 语义 | 补 `deferred_roles[]` + 「pending 顺延、`role_errors` 只记真实失败」 | 契约新增字段必须先于代码可查 |

### Files（变更文件清单）

- `backend/handlers/user_staff.go`
- `backend/handlers/create_user_invite_deferred_2800_test.go`
- `docs/spec/api/api.md`
- `scripts/verify-2800.sh`
- `docs/evidence/2800/plan.md`
- `docs/evidence/2800/R1-invite-deferred.txt`
- `docs/evidence/2800/R2-direct-and-regression.txt`
- `docs/evidence/2800/R3-redgreen.txt`
- `docs/evidence/2800/R4-build.txt`
- `docs/evidence/2800/R5-docs.txt`
- `docs/evidence/2800/evidence.json`
- `docs/evidence/2800/pre-ready-2800.json`

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md`（核心）§10.18.1 创建用户 | 响应示例只有 `initial_password`；「创建用户后自动在 IAM 侧绑定组织、设置权限位图、分配角色模板」未区分 pending 账号；`role_errors` 未与成员端点统一说明 | ① 响应 `data` 增 `deferred_roles[{user_id,template_code,reason=pending_activation}]`；② 补 pending 语义：「邀请模式（无密码）创建的是 pending 账号，IAM bind 只入队 → 角色模板分配**顺延**并记 `deferred_roles` + WARN，账号激活后关系建立；`role_errors` 只保留真实失败」；③ 交叉引用 §成员创建端点的同名说明 | 新增响应字段与失败语义变化，契约必须先于实现可查（否则下游按旧口径把顺延当失败） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 全量 `go test ./...` 不在本单行级执行（#2651）：本单跑定向用例（R1/R2/R3）+ `go build ./...` + `go vet` + 编译冒烟（R4），全量由 develop 波次看板 #2450 承担（P5 按 Gate Scope 采信）。

## Dependencies

- 无

