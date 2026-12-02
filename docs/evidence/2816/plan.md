## Accepted Plan

**Issue**: #2816 — 人员管理改角色 / 角色设置对 pending 账号仍产生假 `role_errors` 或硬失败
**来源**: #2788（成员创建）→ #2800（单用户创建）→ #2815（三个成员改角色）→ 本单（人员编辑 + 角色设置）。
**结论**: 缺陷成立，与 #2815 同一根因（pending 账号在 IAM 侧只有排队 bind，没有 active 关系 → update-role / assign 必然 404）。`#2815` 已把「顺延」判定与条目构造收敛为共享 helper，本单只做两处接线。

### 根因与现状（只读证据）

| 入口 | 现状 | 症状 |
|---|---|---|
| `PUT /api/users/:id`（`roleChanged` 分支，`backend/handlers/user_staff.go:1491-1540`） | 先 `UpdateUserRoleInOrgWithToken` 再 `AssignRoleTemplateToUserWithToken`，两者失败都进 `role_errors` | pending 成员改角色 → 200 携带**两条**假 `role_errors` |
| `PUT /api/admin/users/:id/roles`（`backend/handlers/permission_manage.go:213-216`） | `UpdateUserRoleInOrgWithToken` 失败 → `50000` | pending 成员改角色 → HTTP 500「failed to update role」 |

依赖（前置）：`#2815` 交付的 `pendingActivationGuard(iamClient, iamSub) bool` 与 `deferredRoleEntry(userID, templateCode string) gin.H`（`backend/handlers/site_member_common.go`）。

### 实现步骤

**D1 — 人员编辑**（`backend/handlers/user_staff.go` `UpdateUser` 的 `roleChanged` 分支）
- 在派生 `orgID` 之后、调用 IAM 之前插入 `pendingActivationGuard(iamClient, existingUser.IAMSub)`：
  - `true` → append `deferredRoleEntry(userID, newRole)` + WARN，**不调用** `UpdateUserRoleInOrgWithToken`、**不调用** assign；
  - `false` → 保持既有「失败进 `role_errors`、不阻断本地更新」契约（含 unknown 态，见 D4）。
- 响应 `data.deferred_roles`（非空才加，与 `data.role_errors` 同层）。
- 本地写入（`users.role` 镜像、`site_members` / `merchant_members` 同步、审计日志）保持既有行为不变。

**D2 — 角色设置**（`backend/handlers/permission_manage.go` `SetUserRole`）
- 解析 `iamUserID` 之后插入 `pendingActivationGuard(h.iamClient, iamUserID)`：
  - `true` → 跳过 IAM update-role（不再 500），本地 `site_members.role/roles` 更新照旧，响应 `20000` + `data {role_code, deferred_roles[]}`；
  - `false` → 保持既有 `500` fail-fast 契约。
- 响应新增 `data` 字段属追加式变更；`message` 文案不变（避免影响既有前端提示）。

**D3 — 定向测试**（`backend/handlers/pending_role_change_2816_test.go`）
fake IAM 供 IAM 用户详情 `status`（pending/active/不可判定三态）、统计 `roleCalls / tmplCalls / lastRole`。用例见矩阵 R1–R4。

**D4 — 未知态语义保持不变**
`pendingActivationGuard` 的内部约定（#2815 D2）：只有「IAM 明确 `status=pending`」才顺延；不可判定 → WARN + 既有写路径。本单两处接线必须复用该 helper，**不得**自写 `status` 判断。

**D5 — 既有用例语义重定位**（`backend/handlers/user_role_assign_2375_test.go`）
`TestUpdateUserPendingRoleErrors_2375` 的 fixture 用**不可判定**的用户详情响应（mock 的 `/api/v1/users/` 对 GET 返回 `{"code":20000}`）来模拟 pending，本单后它实际覆盖的是「未知态 → 既有 `role_errors` 路径」。处理：
- 重命名为 `TestUpdateUserUnknownStatusKeepsRoleErrors_2375`，注释改为「IAM 用户详情不可判定 → 保持既有 role_errors 路径」；
- **断言逐条不变**（HTTP 200、`role_errors` ≥1、`roleCalls == 1`、本地 role 已更新）。
- 新增 faithful pending 用例（R1）覆盖真正的顺延语义。

**D6 — 证据执行器**（`scripts/verify-2816.sh`，`r1`–`r7` + `red`）：首行 provenance、`BASE_REF`/`FIX_REF` 可覆盖、重命令经 `scripts/heavy-run.sh`、一次性 PG、证据只落 `docs/evidence/2816/`。

**D7 — 契约文档**（`docs/spec/api/api.md`）：见 `## Core Update`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 人员编辑改角色：pending 顺延 | `backend/handlers/user_staff.go` | PUT /api/users/:id | 本地 `users` 行 `iam_sub` 非空、IAM `status=pending`、请求 `{role}` 与既有不同 | backend | HTTP 200、`data.deferred_roles` 1 条（`reason=pending_activation`、`template_code`=新角色）、`role_errors` 缺省、IAM update-role 调用 0、模板调用 0、本地 `users.role` 与新角色一致 | `bash scripts/verify-2816.sh r1` |
| R2 角色设置：pending 顺延 | `backend/handlers/permission_manage.go` | PUT /api/admin/users/:id/roles | 同上（`{role_code}`） | backend | HTTP 200（非 500）、`data.deferred_roles` 1 条、IAM update-role 调用 0、本地 `site_members.role` 已更新 | `bash scripts/verify-2816.sh r2` |
| R3 active 路径回归：不顺延、既有契约不变 | `backend/handlers/user_staff.go`、`backend/handlers/permission_manage.go` | 两个端点 | IAM `status=active`；以及 active + IAM 500 | backend | 无 `deferred_roles`；人员编辑 `roleCalls == 1`、`role_errors` 缺省；角色设置 IAM 500 仍返回 500（fail-fast 不变）；既有改角色/角色分配用例原样通过（断言零修改） | `bash scripts/verify-2816.sh r3` |
| R4 未知态不误顺延 | 复用 #2815 的 pendingActivationGuard helper、两个端点 | 两个端点 | IAM 用户详情不可判定（非 2xx / 不可解析） | backend | 人员编辑仍返回 200 + `role_errors` ≥1；角色设置仍返回 500；两者均无 `deferred_roles` | `bash scripts/verify-2816.sh r4` |
| R5 红绿实证 | `backend/handlers/pending_role_change_2816_test.go` | `bash scripts/verify-2816.sh r5` | base 树（`git archive $BASE_REF`）+ 仅拷入新测试文件 | backend | RED：pending 用例 FAIL（缺 `deferred_roles` / 出现 `role_errors` / roleCalls>0）；GREEN：修后 PASS | `bash scripts/verify-2816.sh r5` |
| R6 编译与静态检查 | `backend/handlers/user_staff.go`、`backend/handlers/permission_manage.go` | `bash scripts/verify-2816.sh r6` | 修后干净树 | backend | `go build ./...`、`go vet ./handlers`、`gofmt -l` 无差异、编译冒烟全包通过 | `bash scripts/verify-2816.sh r6` |
| R7 契约文档：两端点 `deferred_roles` 语义 | `docs/spec/api/api.md` | `bash scripts/verify-2816.sh r7` | 修后树 | docs | 两个端点各自登记响应字段与顺延语义，并与 #2815 的成员端点共用同一 `pending_activation` 口径 | `bash scripts/verify-2816.sh r7` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 一次性 PG：tenant + `users` 行（`iam_sub` 非空）+ fake IAM 用户详情 `status=pending` | `UserStaffHandler.UpdateUser` | `docs/evidence/2816/R1-user-edit-pending.txt` |
| R2 | 同上 + `site_members` 行 + 注入 `PermissionManageHandler` | `PermissionManageHandler.SetUserRole` | `docs/evidence/2816/R2-set-role-pending.txt` |
| R3 | 同 fixture 的 `status=active` 对照 + IAM 500 对照 + 既有测试集 | 两个端点 | `docs/evidence/2816/R3-active-regression.txt` |
| R4 | fake IAM 用户详情返回 500 / 非法 JSON | 两个端点 | `docs/evidence/2816/R4-unknown-status.txt` |
| R5 | `$BASE_REF` 归档树 + 新测试文件 | 同 R1 入口 | `docs/evidence/2816/R5-redgreen.txt` |
| R6 | 修后干净树 | `go build` / `go vet` / `gofmt` / 编译冒烟 | `docs/evidence/2816/R6-build.txt` |
| R7 | 修后 `api.md` | 文本断言 | `docs/evidence/2816/R7-docs.txt` |

### Assertions

- headers: 每条 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`；随后 `GENERATED_AT_HEAD=<HEAD sha>`、`FIX_REF=<fix sha>`。
- 响应形状（R1/R2）：`data.deferred_roles[]` 条目键集合 = `{user_id, template_code, reason}`，`user_id` == 被测本地 `users.id`，`reason` 恒 `pending_activation`。
- 调用计数（R1/R2）：pending 场景 IAM update-role 0 次、模板 0 次；active（R3）：update-role 1 次、无 `deferred_roles`。
- 本地真值（R1/R2）：`users.role`（R1）与 `site_members.role`（R2）在响应返回前已更新为新角色。
- row count：每个 pending 场景 `deferred_roles` 恰好 1 条（单角色端点）。
- language：不新增面向用户的英文文案；WARN 日志沿用 `WARN role assignment deferred` 前缀。
- provenance：fix commit 是 HEAD 祖先，artifact 在干净树生成。
- negative：pending 场景**不得**出现 `role_errors`（R1）或 500（R2）；active/未知态**不得**出现 `deferred_roles`；未知态**不得**改变既有错误码。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2816.sh r1` | `docs/evidence/2816/R1-user-edit-pending.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`USER_EDIT_HTTP=200`、`USER_EDIT_DEFERRED=1`、`USER_EDIT_REASON=pending_activation`、`USER_EDIT_ROLE_ERRORS=0`、`USER_EDIT_ROLE_CALLS=0`、`USER_EDIT_TMPL_CALLS=0`、`USER_EDIT_LOCAL_ROLE=1` | PASS（8 个 token 全为期望值） | 仍报 `role_errors` / 仍调 update-role 或模板 / 本地未更新 → FAIL | dev |
| R2 | `bash scripts/verify-2816.sh r2` | `docs/evidence/2816/R2-set-role-pending.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`SETROLE_HTTP=200`、`SETROLE_DEFERRED=1`、`SETROLE_ROLE_CALLS=0`、`SETROLE_LOCAL_ROLE=1` | PASS（5 个 token 全为期望值） | 返回 500 / 缺 `deferred_roles` / 仍调 update-role → FAIL | dev |
| R3 | `bash scripts/verify-2816.sh r3` | `docs/evidence/2816/R3-active-regression.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`ACTIVE_USER_EDIT_DEFERRED=0`、`ACTIVE_USER_EDIT_ROLE_CALLS=1`、`ACTIVE_USER_EDIT_ROLE_ERRORS=0`、`ACTIVE_SETROLE_ROLE_CALLS=1`、`ACTIVE_SETROLE_FAILFAST_HTTP=500`、`EXISTING_ROLE_TESTS_EXIT=0`、`EXISTING_ROLE_TESTS_CASES=19` | PASS（8 个 token 全为期望值） | active 被误顺延 / fail-fast 被改成 200 / 既有用例需改断言才过（CASES≠19）→ FAIL | dev |
| R4 | `bash scripts/verify-2816.sh r4` | `docs/evidence/2816/R4-unknown-status.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`UNKNOWN_USER_EDIT_HTTP=200`、`UNKNOWN_USER_EDIT_ROLE_ERRORS=1`、`UNKNOWN_USER_EDIT_DEFERRED=0`、`UNKNOWN_SETROLE_HTTP=500`、`UNKNOWN_SETROLE_DEFERRED=0` | PASS（6 个 token 全为期望值） | 未知态被当 pending 顺延 / 未知态改变既有错误码 → FAIL | dev |
| R5 | `bash scripts/verify-2816.sh r5` | `docs/evidence/2816/R5-redgreen.txt` | 首行 provenance + exit 0；含 `RED_EXIT=1`、`RED_USER_EDIT_DEFERRED=0`、`RED_USER_EDIT_ROLE_ERRORS=1`、`GREEN_EXIT=0`、`GREEN_USER_EDIT_DEFERRED=1` | PASS（5 个 token 全为期望值） | base 树也绿（用例没测到缺陷）/ 修后仍红 → FAIL | dev |
| R6 | `bash scripts/verify-2816.sh r6` | `docs/evidence/2816/R6-build.txt` | 首行 provenance + exit 0；含 `BUILD_EXIT=0`、`VET_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | PASS（4 个 token 全为期望值） | 编译/vet/gofmt/编译冒烟失败 → FAIL | dev |
| R7 | `bash scripts/verify-2816.sh r7` | `docs/evidence/2816/R7-docs.txt` | 首行 provenance + exit 0；含 `DOCS_EXIT=0`、`API_USER_EDIT_DEFERRED=1`、`API_SET_ROLE_DEFERRED=1`、`API_PENDING_ACTIVATION_SHARED=1`、`API_DEFERRED_FIELDS=1` | PASS（5 个 token 全为期望值） | 任一端点未登记 / 未与成员端点共享口径 → FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2816/R1-user-edit-pending.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2816/R2-set-role-pending.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2816/R3-active-regression.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2816/R4-unknown-status.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2816/R5-redgreen.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2816/R6-build.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/2816/R7-docs.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |

- 生成器：`scripts/verify-2816.sh`（`r1`–`r7` + `red`；一次性 PG `127.0.0.1:15433`；重命令经 `scripts/heavy-run.sh`；`tmp/` 不作证据）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | runtime | 一次性 PG + 真实 `UpdateUser` + fake IAM（status=pending） |
| R2 | runtime | 一次性 PG + 真实 `SetUserRole` + 注入 IAM client |
| R3 | runtime | active / IAM-500 对照 + 既有测试集原样回归 |
| R4 | runtime | 不可判定响应下的既有路径保持 |
| R5 | runtime | base 树（`git archive $BASE_REF`）必须红 / 修后必须绿 |
| R6 | build | `go build ./...` / `go vet` / `gofmt -l` / 编译冒烟 |
| R7 | static | `docs/spec/api/api.md` 文本断言 |

## Input Truth & Tool Preflight

- **Source of truth**
  - 顺延口径与 helper 形状 = #2815 Accepted Plan（D1/D2）与 `backend/handlers/site_member_common.go` 中的 `pendingActivationGuard` / `deferredRoleEntry`；
  - 现行失败语义 = `backend/handlers/user_staff.go:1530-1536`（role_errors 非阻断）与 `backend/handlers/permission_manage.go:213-216`（500 fail-fast）；
  - IAM 事实 = beaconiam pending 账号 bind 只入队、无 active 关系时角色写入 404。
- **实施前差异核对（结果写进 Work Summary）**
  - `grep -rn "pendingActivationGuard(" backend/handlers` → 实施前 = #2815 交付的 3 处，实施后 5 处；
  - `grep -n "deferred_roles" backend/handlers/user_staff.go backend/handlers/permission_manage.go` → 实施前 0，实施后各 1；
  - `grep -n "TestUpdateUserPendingRoleErrors_2375" backend/handlers` → 实施前 1 处定义、0 处引用，实施后旧名 0 处；
  - `git diff --stat` 只应出现 `### Files` 列出的路径。
- **损坏输入拒绝规则**
  - IAM 用户详情非 2xx / 不可解析 → 不可判定 → 既有写路径（不得顺延、不得改错误码）；
  - `role_code` / `role` 为空 → 既有 400 分支不变；
  - 用户 `iam_sub` 为空 → 不进 IAM 分支（既有行为不变）。
- **工具盲区（Work Summary 必须记录）**
  - fake IAM 无法证明预生产 pending 账号分布；机器复验属部署侧（单独列出，不写成已完成）；
  - `analyze` 阶段只读代码/文档，不跑 `go build/test`。

## Decision Lock

| ID | 项 | 裁定 | 状态 |
|---|---|---|---|
| D1 | pending 判定 | 复用 #2815 `pendingActivationGuard`（IAM 用户详情 `status`），禁止自写判定或使用本地 `users.status` | 本计划锁定 |
| D2 | 未知态 | 保持既有路径：人员编辑仍进 `role_errors`、角色设置仍 500；不得顺延（静默漏同步）、不得新增错误码 | 本计划锁定（Architect） |
| D3 | 响应位置 | 两个端点均放 `data.deferred_roles`（`user_staff` 已有 `data`；`permission_manage` 新增 `data{role_code, deferred_roles}`，`message` 不变） | 本计划锁定 |
| D4 | 既有用例 | `TestUpdateUserPendingRoleErrors_2375` 仅重命名 + 注释重定位（断言逐条不变），不新增「pending 应报 role_errors」的固化断言 | 本计划锁定 |
| D5 | 前端 | 不改：`PUT /api/users/:id` 与角色设置的 PC 消费方对新增字段向后兼容；改角色顺延的用户提示属新产品文案，另议 | Architect |

## Out of Scope

- 三个成员改角色端点（`#2815`）与成员创建端点（`#2788` / `#2800`）：已由各自 Issue 覆盖。
- 激活后角色模板补发（跨仓，`#2368`）。
- 本地 `users.status` 在受邀激活后不回写 `active` 的问题（独立缺陷）。
- 前端提示与 `docs/spec/ui/ui.md`（见 D5）。
- 任何数据库迁移、任何 IAM/beaconiam 代码改动。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §人员详情 / 保存（`PUT /api/users/:id`） | 只写「IAM 同步失败进 `role_errors`」 | 补 `data.deferred_roles[{user_id,template_code,reason=pending_activation}]`：pending 成员改角色时顺延、不写 `role_errors`、不调 update-role/assign | 新增响应字段与失败语义变化 |
| `docs/spec/api/api.md` 角色设置（`PUT /api/admin/users/:id/roles`） | 未登记响应字段 | 新增小节：pending → `20000` + `data{role_code, deferred_roles}`（不再 500）；active 仍 fail-fast 500；本地 `site_members` 同步照旧 | 端点行为变化必须可查 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2816 --summary-file tmp/pre-ready-2816-summary.md --changed-files tmp/pre-ready-2816-changed.txt --evidence-file docs/evidence/2816/evidence.json --report docs/evidence/2816/pre-ready-2816.json`
- 行级验证：`bash scripts/verify-2816.sh r1 r2 r3 r4 r5 r6 r7`。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担。
- 部署侧：见「部署侧复验（需 Owner 授权，不在代码范围）」。

## Dependencies

- #2815

### Existing Assertions（既有断言翻转 / 重定位清单）

| 用例 | 位置 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|---|
| `TestUpdateUserPendingRoleErrors_2375` → `TestUpdateUserUnknownStatusKeepsRoleErrors_2375` | `backend/handlers/user_role_assign_2375_test.go:239` | 名字暗示「pending → role_errors」；mock 用户详情不可判定 | 同一断言（200 + `role_errors` ≥1 + `roleCalls=1` + 本地已更新），语义重定位为「不可判定 → 既有路径」 | 真正的 pending 语义改由 R1 覆盖；保留旧名会让「pending 必须报错」固化成契约 |
| `TestPermissionManageSetUserRoleFailFast_2461` | `backend/handlers/role_failfast_regression_2461_test.go:86` | active + IAM 500 → 500 | 不变 | 本单只改 pending 分支 |

- 判定：若上述用例必须改断言（而非重命名/注释）才能通过 → 视为语义回归，STOP 并按 `root_cause: plan_gap` 升级。

### Files（变更文件清单）

- `backend/handlers/user_staff.go`
- `backend/handlers/permission_manage.go`
- `backend/handlers/user_role_assign_2375_test.go`
- `backend/handlers/pending_role_change_2816_test.go`
- `scripts/verify-2816.sh`
- `docs/spec/api/api.md`
- `docs/evidence/2816/plan.md`
- `docs/evidence/2816/R1-user-edit-pending.txt`
- `docs/evidence/2816/R2-set-role-pending.txt`
- `docs/evidence/2816/R3-active-regression.txt`
- `docs/evidence/2816/R4-unknown-status.txt`
- `docs/evidence/2816/R5-redgreen.txt`
- `docs/evidence/2816/R6-build.txt`
- `docs/evidence/2816/R7-docs.txt`
- `docs/evidence/2816/evidence.json`
- `docs/evidence/2816/pre-ready-2816.json`

### Workload

- Size: S
- Basis: 2 个 handler 各约 10 行接线（复用 #2815 helper）+ 1 处既有用例重命名/注释 + 1 个新增测试文件（4 组用例）+ 1 个证据执行器（r1–r7 + red）+ 1 份核心文档（2 处）+ 7 份证据产物；零 migration、零前端改动、零新依赖
- Confidence: high（判定与条目构造已在 #2815 收敛为单一实现；本单只接线 + 保持既有错误契约）

### 部署侧复验（需 Owner 授权，不在代码范围）

1. 预生产（preweb）用 pending 成员在「人员管理」改一次角色：期望无「部分角色权限分配失败」告警，响应含 `deferred_roles`。
2. 预生产对同一 pending 成员调用角色设置端点：期望 200（不再 500）。
3. 上述由 `/review` PASS 收口时经 `scripts/ops-followup.sh` 建 `waitForConfirm` 追踪单；本单不预建。

*Model: DeepSeek V4.1 Flash 1017*

