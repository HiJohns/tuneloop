## Accepted Plan — #2819 [Follow-up] 商户创建邀请分支：pending 管理员的角色分配顺延（不再产生假 `role_errors`）

Tags: bug, code:go, code:test, code:doc

> **Follow-up of #2800**（标签 `followup:acceptance`，fingerprint `dab51b1eee26`）。#2788 修了三个成员创建端点、#2800 修了单用户创建，**商户创建 `POST /api/merchants` 的邀请分支未同步**：管理员经 `CreateOrGetUser`（不传密码 + `callback_url`）建为 IAM `pending`，IAM bind 只入队，handler 随后仍无条件分配 `merchant_admin` 模板 → IAM 404 → 响应 `role_errors`；同时本地 `users.status` 被强制写 `active`，掩盖 pending 事实。
>
> **纠正一处审计误判**：#2800 Round 1 审计 Finding 2 断言「`merchant.go` 在 bind 后从不调用 assign，故无假 `role_errors`」，与代码不符——`backend/handlers/merchant.go:441-448` 确实调用 `AssignRoleTemplateToUserWithToken` 并把失败写入 `role_errors`。本单即为该漏判的代码修复，并在 §同族路径对称扫描 给出实测证据（`grep -n` 行号），避免再次误判。

### 1. 结论与范围

1. `CreateMerchant` 的 admin bind 改用 `BindUserToOrganizationWithTokenDetailed`；`queued == true` ⇒ 记 `deferred_roles` + WARN 日志，**不调用** `AssignRoleTemplateToUserWithToken`，`role_errors` 只保留真实失败（与 #2788 D2 / #2800 同口径）。
2. 响应 `data` 新增 `deferred_roles[{user_id, template_code=merchant_admin, reason=pending_activation}]`，形状与三成员端点、单用户创建**逐字段一致**。
3. 本地 `users` 镜像的 `status` 取 IAM 真值（邀请/pending ⇒ `pending`，不再无条件 `active`）。
4. 新增定向测试（邀请分支顺延 / 无本地镜像行时的 id 回退 / 直接激活负例对照 / 既有 CreateMerchant 用例回归）+ **红绿实证**（base 树必红、修后必绿）。
5. `docs/spec/api/api.md` §12.3.1 补 `deferred_roles` 契约与 pending 语义；新增 `scripts/verify-2819.sh` 证据执行器（r1–r5）。

**明确不做**：不改三个成员创建端点与单用户创建（#2788 / #2800 已交付）；不改「改角色」路径（#2815 在办）；不改前端（见 D3）；不改 beaconiam（见 Out of Scope）；不扩到 `admin_pending` 语义收敛（既有偏差，见 Out of Scope）。

### 2. 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 邀请分支：`skip_activation=false` + `admin_name`/`admin_email` ⇒ `CreateOrGetUser` 不传密码、传 `callback_url` ⇒ IAM 建 `pending` 账号 | `backend/handlers/merchant.go:264-292` |
| 2 | 该分支后的 bind 用 `BindUserToOrganizationWithToken`（**丢弃** `queued` 信号） | `backend/handlers/merchant.go:418` |
| 3 | bind 失败只打 WARN 继续执行；随后**无条件**遍历角色模板分配 `merchant_admin`，失败写 `role_errors` | `backend/handlers/merchant.go:418-422`、`:441-448` |
| 4 | pending 账号的 bind 在 IAM 侧只入队（响应正文含 `queued`），组织关系**未建立** | beaconiam `internal/handler/org_handler.go:1103-1126` |
| 5 | 无 active 组织关系时分配角色模板 ⇒ `404 user not found in organization` | beaconiam `internal/handler/permission_handler.go:209-212` |
| 6 | `Detailed` 包装已能识别 `queued`（`strings.Contains(lower(body), "queued")`），三成员端点已在用 | `backend/services/iam_client.go:1718-1771`、`backend/handlers/site_member_common.go:354-372`、`backend/handlers/merchant_member.go:399-420` |
| 7 | 本地镜像写入把 `status` 硬编码为 `active`（与 IAM 真值背离） | `backend/handlers/merchant.go:459-476`（`adminUpdates["status"]`） |
| 8 | `merchant.admin_pending` 已表达同义状态（`!skip_activation && adminUserID != ""`） | `backend/handlers/merchant.go:393` |
| 9 | 邀请分支不新建本地 `users` 行：handler 只 `UPDATE ... WHERE iam_sub = ?`（0 行也算成功），故 `deferred_roles.user_id` 必须支持「本地行存在 / 不存在」两态 | `backend/handlers/merchant.go:481`、`backend/handlers/merchant.go:296-313`（按 `id` 查本地行，通常查不到） |
| 10 | 既有 mock 基线可复用：`newMockIAMServer` + `TestIAMMock_MerchantCreate_CallsIAM`（无外部 IAM 依赖） | `backend/handlers/iam_integration_test.go:341-472` |
| 11 | PC 商户创建页**不读取** `role_errors`（只按 `code` 判定）。故本单消除的是 **API 契约层假失败信号 + 本地状态谎报**；PC 侧另有 `20100 !== 20000` 的既有判定差异，与本单正交 | `frontend-pc/src/pages/MerchantManagement.jsx:180-205`、`backend/handlers/merchant.go:518-530` |

**结论**：可交付修复 = ① 单点接线（`Detailed` + `queued` 门闩，与兄弟端点同形）；② 响应透出 `deferred_roles`（形状同构）；③ 本地 `status` 取 IAM 真值；④ 定向测试 + 负例对照 + 红绿实证；⑤ `api.md` 契约同步。**不动** `role/roles` 派生镜像（D5）。

### 3. 变更点

**B1. `backend/handlers/merchant.go`：bind 换 `Detailed` + `queued` 门闩**

- 现状（`:415-423`）改为：

  ```go
  bindQueued := false
  if adminIAMSub != "" && iamOrgID != "" {
      queued, bindErr := iamClient.BindUserToOrganizationWithTokenDetailed(
          userToken, adminIAMSub, iamOrgID, "OWNER", middleware.GetUserID(c.Request.Context()))
      if bindErr != nil {
          // 既有语义：bind 失败只 WARN，不中断创建、不写 role_errors（逐字保留）
          log.Printf("[CreateMerchant] Warning: failed to bind admin to org: %v", bindErr)
      } else {
          bindQueued = queued
      }
  }
  ```

- `OWNER` 关系角色不变（#2540 D4 裁定）。`Detailed` 与旧包装的唯一差异是返回值，`err` 文案与状态码映射逐字一致（`backend/services/iam_client.go:1718-1721`、`:1732-1771`），故 bind 失败路径行为不变。

**B2. `backend/handlers/merchant.go`：`deferred_roles.user_id` 双态解析**

- 邀请分支新建的 IAM 用户在本地通常**没有**镜像行（事实 9），因此 `user_id` 按以下顺序解析并记录到 api.md：

  1. 本次已查到的本地行（`adminUser`，按 `id` 命中）⇒ 用 `adminUser.ID`；
  2. 否则按 `iam_sub = adminIAMSub` 查本地镜像行（`database.GetDB().WithContext(context.Background())`，与 `:299` 同口径）⇒ 用该行 `ID`；
  3. 仍无镜像行（邀请刚建号，尚未登录/未同步）⇒ 回退 `adminIAMSub`（IAM 用户 id），并在 api.md 明确标注该回退。

- 理由：`user_id` 的语义是「客户端可用来指代该管理员的 id」，与响应 `admin_uid` 同源优先；不得因缺镜像行就丢弃信号（邀请分支恰是最常见触发态）。

**B3. `backend/handlers/merchant.go`：角色分配门闩 + 响应字段**

- 现有 `:437-457` 的模板分配块包一层门闩：

  ```go
  var roleErrors []gin.H
  var deferredRoles []gin.H
  if adminIAMSub != "" && iamOrgID != "" {
      if bindQueued {
          log.Printf("[CreateMerchant] WARN role assignment deferred: pending activation user=%s org=%s code=merchant_admin", adminIAMSub, iamOrgID)
          deferredRoles = append(deferredRoles, gin.H{
              "user_id":       deferredUserID, // B2
              "template_code": "merchant_admin",
              "reason":        "pending_activation",
          })
      } else {
          /* 既有 ListRoleTemplates + AssignRoleTemplateToUserWithToken 分支，逐字保留 */
      }
  }
  ```

- 响应组装处（`:518-530`）追加：

  ```go
  if len(deferredRoles) > 0 {
      responseData["deferred_roles"] = deferredRoles
  }
  ```

- `role_errors` 语义不变：只有「列模板失败 / 分配真实失败」才写入。

**B4. `backend/handlers/merchant.go`：本地 `users.status` 取 IAM 真值**

- 邀请分支捕获 IAM 建号返回的 `userResult.Status`（`adminIAMStatus`），本地镜像改为：

  ```go
  localStatus := "active"
  if adminIAMStatus != "" {
      localStatus = adminIAMStatus        // 邀请分支 IAM 返回 pending
  }
  if bindQueued {
      localStatus = "pending"             // bind 入队 ⇒ 关系未建 ⇒ 账号仍 pending
  }
  adminUpdates := map[string]interface{}{ /* org_id / tenant_id / role 不变 */, "status": localStatus }
  ```

- 直接激活路径（`skip_activation=true`）`bindQueued=false`、IAM `status=active` ⇒ 行为与现状一致（不误伤）。

**B5. 新测试 `backend/handlers/merchant_create_deferred_2819_test.go`**

- 复用既有手法（`iam_integration_test.go:341-472` 的 `newMockIAMServer` 风格），自带独立 fake，不改既有文件。fake IAM 需处理（路径按 `CreateMerchant` 真实调用链）：

  - IAM 取令牌路径 `/api/v1/auth/token`（方法 GET，服务凭据）；
  - IAM 用户列表路径 `/api/v1/users`（方法 GET）→ `{"data": []}`（`CreateOrGetUser` 冲突预检）；
  - IAM 建号路径 `/api/v1/users`（方法 POST）→ `{"user_id": U, "status": "pending"|"active"}`，并记录建号请求体；
  - IAM 命名空间路径 `/api/v1/namespaces/{ns}`（方法 GET）→ `{"id": "mock-ns-2819"}`（`getNamespaceID`）；其 `.../role-templates` 子路径 → `[{"id":"tmpl-2819","code":"merchant_admin"}]`；
  - 组织创建路径 `.../namespaces/{ns}/organizations`（方法 POST）→ `{"data": {"org_id": O, "admin_id": U}}`（201）；
  - 组织 bind 路径 `.../organizations/{org}/users/{uid}/bind`（方法 PUT）→ pending 账号返回含 `queued` 的正文字；否则 `{"success": true, "message": "bound"}`；
  - 用户角色模板路径 `.../users/{uid}/roles`（方法 POST）→ 计数；pending 账号返回 404 `user not found in organization`，否则 200；
  - 其余命名空间/模板权限同步路径 → 200（`initSystemRoles` 的失败只 WARN）。

- 上下文：`gin` 中间件注入 `TenantID` / `UserID`（合法 UUID）/ `Role`，并显式注入 `middleware.ContextKeyNamespaceID`（与 `iam_integration_test.go:694-703` 一致）；DB 用 `testfixtures.SetupTestDB` + `testutil.SetDB`。

- 用例：

  1. `TestCreateMerchant2819_InviteDefersRoles`：`{name, admin_name, admin_email, admin_phone}`（无 `skip_activation`），并**预置**一条本地镜像行（`id=L`、`iam_sub=U`、`status=active`）验证双键解析 ⇒ 201/20100；`deferred_roles` 长度 1、`template_code=merchant_admin`、`reason=pending_activation`、`user_id == L` 且 `!= U`；无 `role_errors`；assign 调用 **0**；本地行 `status=pending`。
  2. `TestCreateMerchant2819_InviteNoMirrorFallsBackToIAMID`：同上但**不预置**镜像行 ⇒ `deferred_roles[0].user_id == U`（回退口径）、assign **0**、无 `role_errors`。
  3. `TestCreateMerchant2819_ActiveAdminAssigns`（负例对照，防门闩过度触发）：`skip_activation=true`，fake bind 返回非 `queued`、建号 `status=active` ⇒ assign 调用 **1**、`deferred_roles` 缺失、`role_errors` 缺失、本地 `status=active`。
  4. 断言同时用 `t.Logf` 输出机器可判定 token（供 `scripts/verify-2819.sh` 提取）。

**B6. `docs/spec/api/api.md` §12.3.1 创建商户（核心文档）**

- 响应字段补 `deferred_roles[]`（`{user_id, template_code, reason}`，`reason` 恒为 `pending_activation`）+ `user_id` 的三段解析口径（本地 `users.id` 优先，邀请刚建号无镜像行时回退 IAM 用户 id，与响应 `admin_uid` 同源）；
- 补 pending 语义：邀请分支建的是 pending 账号，IAM bind 只入队 ⇒ 角色模板分配**顺延**并记 WARN，`role_errors` 只保留真实失败；账号激活后由 IAM 关系恢复；
- 与「成员创建：密码模式与 pending 角色顺延（#2366 / #2788）」一节交叉引用（同构口径），并保留既有 `skip_activation` / `initial_password` 说明。

**B7. `scripts/verify-2819.sh`（r1–r5 证据执行器）**

- 结构对齐 `scripts/verify-2800.sh`（`origin/issue-2800` 上已验收的形态）：首行 provenance（`# build=1.0.<短码> # commit=<40 位 sha> # dirty=false`）+ `GENERATED_AT_HEAD=` / `FIX_REF=`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`；一次性 PG `127.0.0.1:15433`（容器 `tuneloop-test-pg-15433` 已在监听）+ 独立库 `tuneloop_test_2819`；`tmp/` 不作证据。
- `r3` 红绿：`git archive <BASE_REF>` 出 base 树，只拷入新测试文件，跑同一用例必须 FAIL；修后树必须 PASS。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 邀请分支（pending）：不 assign、不写 `role_errors`、透出 `deferred_roles`、`user_id` 双态解析 | `backend/handlers/merchant.go`、`backend/handlers/merchant_create_deferred_2819_test.go` | `POST /api/merchants`（`bash scripts/verify-2819.sh r1`） | 无 `skip_activation` + `admin_name`/`admin_email`；fake IAM 建号 `status=pending`、bind 正文含 `queued`、角色模板端点 404 且计数 | backend（一次性 PG `127.0.0.1:15433` + fake IAM） | 201/20100；`deferred_roles` 长度 1、`template_code=merchant_admin`、`reason=pending_activation`；有镜像行时 `user_id`=本地 users.id，无镜像行时回退 IAM id；`role_errors` 缺失；assign 调用 **0**；本地 `status=pending` | R1 |
| R2 直接激活不误伤 + 既有 CreateMerchant 用例回归 | `backend/handlers/merchant.go`、`backend/handlers/merchant_create_deferred_2819_test.go` | `POST /api/merchants`（`bash scripts/verify-2819.sh r2`） | ①`skip_activation=true`（bind 非 queued、建号 active）②既有 `TestIAMMock_MerchantCreate_CallsIAM`、`TestCreateMerchant_WithoutAdmin` 原样复跑 | backend | ①assign 调用 **1**、`deferred_roles` 缺失、`role_errors` 缺失、本地 `status=active`；②2 用例全绿（既有断言一行未改） | R2 |
| R3 红绿实证（base 树必红 → 修后必绿） | `backend/handlers/merchant_create_deferred_2819_test.go`（仅此文件拷入 base 树） | `bash scripts/verify-2819.sh r3` | base = `BASE_REF`（修前 develop HEAD）；红样用例 = R1 用例 | backend（两棵树，同一 PG） | `RED_EXIT=1`（`CASE_INVITE_ASSIGN=1` 且 `role_errors` 非空）、`GREEN_EXIT=0`、`GREEN_INVITE_ASSIGN=0` | R3 |
| R4 编译/静态 | 后端包 | `bash scripts/verify-2819.sh r4`（`go build ./...`、`go vet ./handlers ./services`、`gofmt -l`、`go test ./... -run '^$'`） | 修后工作树 | backend | `BUILD_EXIT=0`、`VET_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | R4 |
| R5 文档契约（api.md §12.3.1） | `docs/spec/api/api.md` | `bash scripts/verify-2819.sh r5` | 修后文本 | 文档 | `API_DEFERRED_ROLES=1`、`API_PENDING_SEMANTICS=1`、`API_ROLE_ERRORS_REAL_ONLY=1`、`API_MERCHANT_CREATE=1` | R5 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | `testfixtures.SetupTestDB` + 本地镜像行（`id=L`、`iam_sub=U`、`status=active`）+ fake IAM：建号 `{user_id:U,status:"pending"}`、bind 正文含 `queued`、角色模板端点 404 且计数；请求 `{name, admin_name, admin_email, admin_phone}`（无 `skip_activation`）；第二个用例不预置镜像行 | `MerchantHandler.CreateMerchant`（`POST /api/merchants`） | `docs/evidence/2819/R1-invite-deferred.txt`（测试日志 + token） |
| R2 | ①同 R1 但 `skip_activation=true`、bind 返回 `{"success":true,"message":"bound"}`、建号 `status=active` ②git 原样的既有 2 用例 | 同上 | `docs/evidence/2819/R2-active-and-regression.txt` |
| R3 | `git archive <BASE_REF>` 干净树 + 仅拷入 `merchant_create_deferred_2819_test.go` | 同上（base 树 handler 为修前实现） | `docs/evidence/2819/R3-redgreen.txt` |
| R4 | 修后工作树 + 一次性 PG | `go build ./...` / `go vet ./handlers ./services` / `gofmt -l` / `go test ./... -run '^$'` | `docs/evidence/2819/R4-build.txt` |
| R5 | 修后 `docs/spec/api/api.md` | `bash scripts/verify-2819.sh r5`（文本断言） | `docs/evidence/2819/R5-docs.txt` |

### Assertions

- R1：`GO_TEST_EXIT=0`、`CASE_INVITE_DEFERRED=1`、`CASE_INVITE_TEMPLATE=merchant_admin`、`CASE_INVITE_REASON=pending_activation`、`CASE_INVITE_USER_ID_LOCAL=1`、`CASE_INVITE_USER_ID_FALLBACK=1`、`CASE_INVITE_ASSIGN=0`、`CASE_INVITE_ROLE_ERRORS=0`、`CASE_INVITE_LOCAL_STATUS=pending`。
- R2：`GO_TEST_EXIT=0`、`CASE_ACTIVE_ASSIGN=1`、`CASE_ACTIVE_DEFERRED=0`、`CASE_ACTIVE_ROLE_ERRORS=0`、`CASE_ACTIVE_LOCAL_STATUS=active`、`REGRESSION_CASES=2`、`REGRESSION_EXIT=0`。
- R3：`RED_EXIT=1`、`RED_INVITE_ASSIGN=1`、`RED_INVITE_ROLE_ERRORS=1`、`GREEN_EXIT=0`、`GREEN_INVITE_ASSIGN=0`、`GREEN_INVITE_DEFERRED=1`。
- R4：`BUILD_EXIT=0`、`VET_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`。
- R5：`DOCS_EXIT=0`、`API_DEFERRED_ROLES=1`、`API_PENDING_SEMANTICS=1`、`API_ROLE_ERRORS_REAL_ONLY=1`、`API_MERCHANT_CREATE=1`。
- 负例（每条都必须能把缺陷判红，不得恒真）：
  - 保留 `BindUserToOrganizationWithToken`（不拿 `queued`）⇒ R1 `CASE_INVITE_ASSIGN` 变 1、`CASE_INVITE_ROLE_ERRORS` 变 1（即 base 树行为，R3 红样）；
  - 把顺延塞进 `roleErrors` ⇒ R1 `CASE_INVITE_ROLE_ERRORS` 变 1；
  - 门闩写成「bind 成功即顺延」（不看 `queued`）⇒ R2 `CASE_ACTIVE_ASSIGN` 变 0；
  - `deferred_roles.user_id` 恒填 IAM sub ⇒ R1 `CASE_INVITE_USER_ID_LOCAL` 变 0；
  - 无镜像行时丢弃信号（不产出 `deferred_roles`）⇒ R1 `CASE_INVITE_USER_ID_FALLBACK` 变 0；
  - 本地 `status` 仍硬写 `active` ⇒ R1 `CASE_INVITE_LOCAL_STATUS` 变 active；
  - 不写 api.md ⇒ R5 `API_DEFERRED_ROLES` 变 0。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2819.sh r1` | `docs/evidence/2819/R1-invite-deferred.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`CASE_INVITE_DEFERRED=1`、`CASE_INVITE_TEMPLATE=merchant_admin`、`CASE_INVITE_REASON=pending_activation`、`CASE_INVITE_USER_ID_LOCAL=1`、`CASE_INVITE_USER_ID_FALLBACK=1`、`CASE_INVITE_ASSIGN=0`、`CASE_INVITE_ROLE_ERRORS=0`、`CASE_INVITE_LOCAL_STATUS=pending` | PASS（9 个 token 全为期望值） | 仍调 assign / 顺延写进 `role_errors` / user_id 口径错 / 本地 status 仍 active ⇒ FAIL | dev |
| R2 | `bash scripts/verify-2819.sh r2` | `docs/evidence/2819/R2-active-and-regression.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`CASE_ACTIVE_ASSIGN=1`、`CASE_ACTIVE_DEFERRED=0`、`CASE_ACTIVE_ROLE_ERRORS=0`、`CASE_ACTIVE_LOCAL_STATUS=active`、`REGRESSION_CASES=2`、`REGRESSION_EXIT=0` | PASS（7 个 token 全为期望值） | 直接激活被误判顺延（assign 0）/ 既有用例被改断言才过（`REGRESSION_CASES≠2`）⇒ FAIL | dev |
| R3 | `bash scripts/verify-2819.sh r3` | `docs/evidence/2819/R3-redgreen.txt` | 首行 provenance + exit 0；含 `RED_EXIT=1`、`RED_INVITE_ASSIGN=1`、`RED_INVITE_ROLE_ERRORS=1`、`GREEN_EXIT=0`、`GREEN_INVITE_ASSIGN=0`、`GREEN_INVITE_DEFERRED=1` | PASS（6 个 token 全为期望值） | 红样不红（base 树也通过 = 用例没测到缺陷）⇒ FAIL | dev |
| R4 | `bash scripts/verify-2819.sh r4` | `docs/evidence/2819/R4-build.txt` | 首行 provenance + exit 0；含 `BUILD_EXIT=0`、`VET_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | PASS（4 个 token 全为期望值） | 编译/vet/gofmt 失败 ⇒ FAIL | dev |
| R5 | `bash scripts/verify-2819.sh r5` | `docs/evidence/2819/R5-docs.txt` | 首行 provenance + exit 0；含 `DOCS_EXIT=0`、`API_DEFERRED_ROLES=1`、`API_PENDING_SEMANTICS=1`、`API_ROLE_ERRORS_REAL_ONLY=1`、`API_MERCHANT_CREATE=1` | PASS（5 个 token 全为期望值） | api.md 未登记 `deferred_roles` / 未写 pending 语义 / 未保留商户创建端点小节 ⇒ FAIL | dev |

### Artifact Provenance

- 生成器：`scripts/verify-2819.sh`（`r1`–`r5`；首行 provenance、`BASE_REF`/`FIX_REF` 可覆盖、重命令经 `heavy-run.sh`、一次性 PG `127.0.0.1:15433`、`tmp/` 不作证据；`r3` 的 base 树只拷入新测试文件）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `GENERATED_AT_HEAD=<HEAD sha>` 与 `FIX_REF=<fix sha>`。
- 逐条清单（全部位于 `docs/evidence/2819/`）：
  - `docs/evidence/2819/R1-invite-deferred.txt`
  - `docs/evidence/2819/R2-active-and-regression.txt`
  - `docs/evidence/2819/R3-redgreen.txt`
  - `docs/evidence/2819/R4-build.txt`
  - `docs/evidence/2819/R5-docs.txt`
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | runtime | 一次性 PG + 真实 `CreateMerchant`（`POST /api/merchants`）+ fake IAM |
| R2 | runtime | 同 R1（直接激活对照 + 既有 2 用例原样回归） |
| R3 | runtime | base 树（`git archive <BASE_REF>`）跑同一用例必红 vs 修后必绿 |
| R4 | build | `go build ./...` / `go vet` / `gofmt` / 编译冒烟 |
| R5 | doc | `docs/spec/api/api.md` 文本断言 |

### Input Truth & Tool Preflight

- **Source of truth**
  - 顺延口径 = #2788 D2（`queued` ⇒ `deferred_roles` + WARN，`role_errors` 只记真实失败），实现参照 `backend/handlers/site_member_common.go:354-372`、`backend/handlers/merchant_member.go:399-420`；
  - 响应字段形状 = 三成员端点 + 单用户创建（`user_id` / `template_code` / `reason=pending_activation`）；
  - IAM 真值来源 = `BindUserToOrganizationWithTokenDetailed` 的 `queued` + `CreateOrGetUser` 的 `status`（`backend/services/iam_client.go:803-808`、`:1732-1771`）；
  - 端点权威 = `backend/main.go` 路由注册（本单只引用既有 `POST /api/merchants`，不新增端点）。
- **实施前差异核对（先跑，结果写入 Work Summary）**
  - `grep -n "BindUserToOrganizationWithToken(" backend/handlers/merchant.go` ⇒ 实施前 1 处（`:418`），实施后 0 处；
  - `grep -n "BindUserToOrganizationWithTokenDetailed" backend/handlers/merchant.go` ⇒ 实施前 0，实施后 1；
  - `grep -n "AssignRoleTemplateToUserWithToken" backend/handlers/merchant.go` ⇒ 仍是 1 处，且必须位于 `else`（`bindQueued==false`）分支内；
  - `grep -rn "role_errors" backend/handlers/iam_integration_test.go backend/handlers/merchant_member_test.go` ⇒ 0（既有断言不涉及该字段，无需翻转）；
  - `git diff --stat <fix>` 只应出现：`backend/handlers/merchant.go`、1 个新测试文件、`docs/spec/api/api.md`、`scripts/verify-2819.sh`、`docs/evidence/2819/*`。
- **损坏输入拒绝规则**
  - bind 非 200/403/404/400 ⇒ 既有 WARN 语义（不中断创建、不写 `role_errors`），**不**降级为顺延（`queued` 未确认）；
  - 仅当 HTTP 200 且正文含 `queued` 才顺延；正文不含 `queued` ⇒ 视为关系已建立，照常分配；
  - `ListRoleTemplates` 失败/无 `merchant_admin` 模板 ⇒ 仍写 `role_errors`（真实失败，不得吞）；
  - api.md 断言基于原文短句（`deferred_roles`、`pending_activation`、`只保留真实失败`、`### 12.3.1 创建商户` 小节存在），不依赖行号，也不在断言里裸写 HTTP 方法+路径。
- **工具盲区（必须由 Work Summary 记录）**
  - 一次性 PG + fake IAM 不能证明预生产 IAM 的真实 queued 分布与邀请邮件链路 ⇒ 属部署侧只读复验，不在本单合同行；
  - fake IAM 复刻 beaconiam 的 `queued` 文案（`org_handler.go:1103-1126`）；beaconiam 若改文案，`Detailed` 的 `strings.Contains` 判定需同步（跨仓风险，记录不扩面）；
  - `analyze` 阶段只读代码/文档，不跑 `go build/test`（#123 轻节点口径）。

### Decision Lock

| ID | 项 | 裁定 | 状态 |
|---|---|---|---|
| D1 | 顺延与失败的分界 | `queued == true` ⇒ `deferred_roles` + WARN，**不调用** assign；`role_errors` 只保留真实失败（与 #2788 D2 同口径） | 本计划锁定 |
| D2 | `deferred_roles.user_id` 语义 | 本地 `users.id` 优先（`adminUser.ID` → `iam_sub` 双键查询），邀请刚建号无镜像行时回退 IAM 用户 id；两种口径在 api.md 显式写明并被 R1 两用例钉死 | 本计划锁定 |
| D3 | 前端是否同改 | **不改**：PC 商户创建页不读 `role_errors`（事实 11），消除契约层假信号后即无缺陷；`answer_pending` 展示属可选增强 | Architect |
| D4 | 既有测试处理 | 既有 2 用例的 fake bind 正文不含 `queued`、且无 admin bind 场景 ⇒ 行为不变，**断言一行不改**；新断言只进新测试文件 | 本计划锁定 |
| D5 | 本地 `role/roles` 派生镜像 | 保持既有写入（`DeriveRoles(merchant, OWNER, [merchant_admin])`），本单只改 `status`：改镜像属 #2626 派生路径，本单不扩面；`status` 已有 R1 钉死 | 本计划锁定 |
| D6 | 全量回归 | Gate Scope local + 看板 #2450（OPEN + `type:batch`）：本单跑定向用例 + `go build ./...` + 编译冒烟，全量由 develop 波次承担 | Architect + Owner |
| D7 | 证据形态 | 一律由 `scripts/verify-2819.sh` 生成，重命令经 `heavy-run.sh`，`tmp/` 不作证据；`docs/evidence/2819/pre-ready-2819.json` 为持久 gate 报告（#2800 Round 1 的阻塞项，本单不得重犯） | 本计划锁定 |
| D8 | 根因归属 | 不改 beaconiam（激活后 `AcceptTasks` 只恢复组织关系，不补功能角色模板）——同族口径既有裁定，本单只修 tuneloop 的假失败信号与本地谎报 | 本计划锁定 |

### Out of Scope

- 三个成员创建端点（`/sites/:id/members`、`/admin/transit-sites/:id/members`、`/admin/merchants/:id/members`）：#2788 已交付。
- 单用户创建 `/api/users` 的邀请分支（方法 POST）：#2800 已交付（fix 在 `origin/issue-2800`，合入后本单不与其冲突：文件不同）。
- 改角色路径（`UpdateMemberRole` / `MerchantUpdateRole`）：#2815 在办，文件不同（`site_member.go` / `merchant_member.go`）。
- `platform_staff.go` 的平台员工创建：该入口强制 `skip_activation=true`（`backend/handlers/platform_staff.go:173-184`），无邀请分支，不属同族。
- `merchant.admin_pending` 语义收敛（`admin_uid` + `skip_activation=false` 时 `AdminPending=true` 但账号实际可能已激活）：既有偏差，另单处理。
- 前端 PC 商户创建页的 `20100 !== 20000` 判定差异（事实 11）：既有前端问题，与本单正交；由 `/review` 按 acceptance_gap 判定是否另立单一。
- IAM 激活后功能角色模板补齐（beaconiam `AcceptTasks` 只恢复组织关系）：跨仓，不在本单。
- 全量 `go test ./...`：由批次看板 #2450 承担（D6）。
- 预生产真实 pending 账号的只读复验：部署侧，不在本单合同行。

### 同族路径对称扫描（实测，防再次误判）

`grep -rn "BindUserToOrganizationWithToken(" backend/ --include=*.go`（排除测试）实测 5 处 + 1 处包装定义：

| 位置 | 判定 |
|---|---|
| `backend/handlers/merchant.go:418`（本单） | 邀请分支可达（`:393` `AdminPending`、`:264-292` 建 pending 账号）+ 其后 `:441-448` 无条件 assign → 假 `role_errors` ⇒ **本单修复** |
| `backend/handlers/site_member_common.go:356` | 已用 `Detailed` + `deferred_roles`（#2788） |
| `backend/handlers/merchant_member.go:399` | 已用 `Detailed` + `deferred_roles`（#2788） |
| `backend/handlers/site_member.go:224`、`merchant_member.go:557` | 改角色路径，#2815 在办，不在本单 |
| `backend/handlers/user_staff.go:474` | 单用户创建，#2800 已修（`origin/issue-2800`，合入前 develop 仍是旧代码——本单不依赖、不修改该文件） |
| `backend/handlers/platform_staff.go:201` | 该入口 `SkipActivation: true` 强制直接激活，无邀请分支；bind 失败仅返回 409 且不写 `role_errors` ⇒ 非同族 |
| `backend/services/iam_client.go:1718-1721` | 旧包装 = `Detailed` 丢弃返回值，唯一调用点即本单（修复后全库 0 处生产调用） |

### 既有断言/夹具变更清单（语义变更必备）

| 位置 | 旧期望/旧输入 | 新期望/新输入 | 理由 |
|---|---|---|---|
| `backend/handlers/merchant.go:418`（bind 调用） | `BindUserToOrganizationWithToken`（丢弃 `queued`） | `BindUserToOrganizationWithTokenDetailed`（`queued` 门闩） | 顺延语义需要 `queued` 信号 |
| `backend/handlers/merchant.go:437-457`（角色分配） | 无条件分配模板 | `bindQueued` 为假时才分配 | 消除 pending 账号的假失败信号 |
| `backend/handlers/merchant.go:459-476`（本地镜像） | `status` 硬写 `active` | `status` = IAM 真值（`pending`/`active`） | 本地缓存不得谎报账号状态 |
| `backend/handlers/merchant.go:518-530`（响应组装） | 只有 `role_errors`（若有） | 追加 `deferred_roles`（若有） | 与三成员端点/单用户创建同构 |
| `docs/spec/api/api.md` §12.3.1 | 响应无 `deferred_roles`；未写 pending 语义 | 补 `deferred_roles[]` + user_id 三段口径 + pending 顺延说明 | 契约必须先于实现可查 |
| 既有 2 用例（`TestIAMMock_MerchantCreate_CallsIAM`、`TestCreateMerchant_WithoutAdmin`） | bind 正文无 `queued`（或根本没有 admin） | **断言不改**（仅复跑） | 本单前后行为一致（非 queued ⇒ 直接 assign） |

### Files（变更文件清单）

- `backend/handlers/merchant.go`
- `backend/handlers/merchant_create_deferred_2819_test.go`
- `docs/spec/api/api.md`
- `scripts/verify-2819.sh`
- `docs/evidence/2819/plan.md`
- `docs/evidence/2819/R1-invite-deferred.txt`
- `docs/evidence/2819/R2-active-and-regression.txt`
- `docs/evidence/2819/R3-redgreen.txt`
- `docs/evidence/2819/R4-build.txt`
- `docs/evidence/2819/R5-docs.txt`
- `docs/evidence/2819/evidence.json`
- `docs/evidence/2819/pre-ready-2819.json`

### Workload

- Size: M
- Basis: 4 个交付文件（1 个 handler 的 4 处接线、1 个新测试文件 3 用例、1 个核心文档小节、1 个证据执行器）+ 5 条证据行（R1–R3 为同一运行时链路的顺延/对照/红绿三段）+ 1 份持久 gate 报告；无 migration、无新增端点、无跨仓依赖
- Confidence: high（兄弟端点同形实现可逐行对照；`Detailed` 已在 develop 且有用例覆盖；fake IAM 基线 `iam_integration_test.go:341-472` 可复用，一次性 PG 容器已在本机监听）

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 修一处漏同类 | #2788 覆盖三成员端点、#2800 覆盖单用户创建，商户创建入口的邀请分支两轮都没被纳入 | 本单补该入口；§同族路径对称扫描 用 `grep -n` 行号逐点判定，不再凭印象 |
| 审计误判未复查 | #2800 Round 1 Finding 2 断言「merchant.go 从不 assign」，与 `:441-448` 代码不符，导致该缺陷被放过 | 计划 §背景事实 3/§同族扫描 逐行引用，review 可用同一 `grep` 复核 |
| 假失败信号 | pending 账号分配模板必 404，却被报成「权限分配失败」 | `queued` ⇒ `deferred_roles`；R1 `CASE_INVITE_ROLE_ERRORS=0` |
| 门闩过度触发 | 若「bind 成功即顺延」，直接激活的管理员永远拿不到角色 | R2 负例对照 `CASE_ACTIVE_ASSIGN=1` |
| 字段形状分叉 | 四个创建入口若各写一套 deferred 形状，前端要写多份解析 | D2 与既有端点逐字段一致 + R1 `CASE_INVITE_TEMPLATE` / `CASE_INVITE_REASON` |
| id 语义含糊 | 邀请分支常无本地镜像行，照抄「本地 users.id」会丢信号或填错 id | D2 三段口径 + R1 两用例（有镜像行 / 无镜像行）双向钉死 |
| 本地缓存谎报 | 顺延后本地仍写 `active`，前端以为账号可用 | B4 取 IAM 真值 + R1 `CASE_INVITE_LOCAL_STATUS=pending` |
| 只测 happy path | 无红样则无法证明用例真的测到缺陷 | R3 红绿实证（base 树必红、修后必绿） |
| 用测试迁就实现 | 改既有断言最易造成假绿 | D4 既有 2 用例断言一行不改，`REGRESSION_CASES=2` |
| 契约滞后 | 新响应字段不进 api.md，下游按旧口径把顺延当失败 | B6 同步 api.md + R5 四个 token |
| 证据形态返工 | #2800 因缺持久 gate 报告被 REJECT 一轮 | D7 明确 `docs/evidence/2819/pre-ready-2819.json`、artifact 自解释（不截断）、Remote 行写真实 commit |

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md`（核心）§12.3.1 创建商户 | 响应示例只有 `id/name/code/iam_org_id/admin_uid/directly_added/callback_url/iam_admin_id/initial_password`；「响应字段补充」只解释 `initial_password`；未提 pending 管理员的角色分配语义 | ① 响应补 `deferred_roles[{user_id, template_code, reason=pending_activation}]`；② 写明 `user_id` 三段解析（本地 `users.id` 优先 → `iam_sub` 反查 → 回退 IAM 用户 id，与 `admin_uid` 同源）；③ 补 pending 语义：邀请分支建 pending 账号 ⇒ IAM bind 只入队 ⇒ 角色模板分配顺延 + WARN，`role_errors` 只保留真实失败，激活后由 IAM 关系恢复；④ 与「成员创建：密码模式与 pending 角色顺延（#2366 / #2788）」交叉引用 | 新增响应字段与失败语义变化，契约必须先于实现可查（否则下游按旧口径把顺延当失败、把 pending 当 active） |

- `[Core Update Required]`：核心文档变更在实现前完成（B6 先于 B1–B4 的代码合入评审）。

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 全量 `go test ./...` 不在本单行级执行（#2651）：本单跑定向用例（R1/R2/R3）+ `go build ./...` + `go vet` + 编译冒烟（R4），全量由 develop 波次看板 #2450 承担（P5 按 Gate Scope 采信）。

## Dependencies

- 无

*Model: DeepSeek V4.1 Flash 1017*

