## Accepted Plan — #2766 网点管理员创建「商户直属员工」必失败：绑定目标组织前置校验 + 创建类型按角色派生（Rev.1）

### 0. 结论与范围

**缺陷链（已在代码中逐行核对）**

1. `frontend-pc/src/pages/StaffManagement.jsx` 创建表单在 #2390/#2401 后**只**创建商户直属员工：`user_type` 硬编码 `merchant_direct`（`:32` 状态初值、`:219` payload、`:186` 重置）。
2. 后端 `backend/handlers/user_staff.go:320-327` 对 `merchant_direct` / `repair_technician` 固定把 `orgID = merchantOrg`（商户根组织），`:470-493` 用操作者 token 调 `BindUserToOrganizationWithToken`。
3. 网点管理员 JWT `oid` = 网点组织；IAM 对 `ADMIN` 的可见范围只含 `oid + 子孙`，**不含父组织（商户根）** → 绑定 404。
4. `user_staff.go:477-492` 把 404 映射成 `500`，回滚 `PurgeUser` 又被 IAM 拒绝（仅 namespace admin 可 purge 他人）→ 留下 active 孤儿 + 占用邮箱。

**本单做两件事（互为兜底，同一验收面）**

- **后端（权威）**：在 `iamClient.CreateUser` **之前**校验「绑定目标组织 ∈ 操作者可见组织」（唯一判据 `middleware.GetVisibleOrgIDs`）；越界返回 `403 / 40301` + 固定中文，**不创建 IAM 账号**（因此不再产生孤儿）。同时把「绑定失败」的 500 message 从拼接 IAM 英文串改为固定中文（err 只进日志）。
- **前端（可用性）**：把「创建类型 + 归属」从硬编码改为**按 `business_role` 派生**（纯函数单一出口）：`site_admin` → `site_staff`（归属网点锁定 `/users/me` 的 `site_id`）；其余 → `merchant_direct` 不变。这样网点管理员点「创建员工」是**能成功**的路径，而不是被 403 挡住后无路可走。

**明确不做**：不改 IAM（beaconiam）可见性语义、不改 `GetVisibleOrgIDs`、不改 `PUT /users/:id` 的调动路径、不改 `POST /admin/platform-staff`、不改邀请接受（`member_invite_2114.go`）、不清理存量孤儿账号（ops）、不扩「IAM 孤儿面板」（另立 #2773）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 后端入口 | `POST /users` → `UserStaffHandler.CreateUser`（`backend/main.go:571`，`RequireSysPerm(SysPermUserCreate)`） |
| 目标组织派生 | `site_staff` → `site.OrgID`（空则回退 JWT `tid`）；`merchant_direct`/`repair_technician` → `merchantOrg`（`user_staff.go:320-349`） |
| 可见组织语义 | `middleware.GetVisibleOrgIDs`（`backend/middleware/iam.go:673-681`）：`system_admin`/`platform_staff` → `nil,nil`（不受限）；`site_member` → `[oid]`；其余（含 `merchant_admin`/`site_admin`）→ `oid + 子孙`；`ListOrganizations` 失败时降级 `[oid]`（`getOrgDescendants`） |
| 既有同类先例 | `member_invite_2114.go:385-397`、`user_settlement.go:1825-1840` 均以 `GetVisibleOrgIDs` 做「锚点是否在可见范围」判定（本单复用同口径，不新造谓词） |
| 前端角色来源 | `readCachedBusinessRole()`（`localStorage.user_business_role`，由 `/users/me` 落盘，#2686）+ `/users/me` 的 `business_role`/`site_id`/`site_name`（`user_staff.go:1640-1700`） |
| 页面门控 | `/staff` 路由需 `sysPerm[15]` + `instrument:create/read`；`site_admin` 有 bit15-17 → 可达；`site_member` 无 sys_perm → 不可达（`frontend-pc/src/App.jsx:746`） |
| 网点管理门控 | `/organization/sites` 需 `sysPerm[10]`，`site_admin` **无** → 网点管理入口是死链（#2447），故本单必须让 `/staff` 对 `site_admin` 可用 |
| 损坏输入拒绝 | 单测 fake IAM 缺路由 / 测试库不可达 → `testfixtures.SetupTestDB` 直接 `t.Fatalf`（未设 `TUNELOOP_TEST_ALLOW_SKIP`）→ token 缺失 → 执行器 FAIL，**不会假绿** |
| 重命令 | `go build ./...` / `go test` / `npm run build` 一律经 `scripts/heavy-run.sh`（host 锁，#2651）；`node --test` 与 `npx eslint` 为秒级轻命令 |
| 工具前置 | `$HOME/.nvm/versions/node/v22.22.3/bin` 需前置到 `PATH`（`node` 不在默认 PATH）；`frontend-pc/node_modules` 在 worktree 内若缺失先 `npm ci`（经 heavy-run）；测试库 `127.0.0.1:15433/tuneloop_test_local`（已存在，`psql` 可连） |
| 盲区登记 | 真实 IAM 的可见性过滤逻辑在 beaconiam（light 节点不可运行）→ 单测用 fake IAM 对「商户根组织绑定」返回 404 复现观测行为；真实浏览器渲染与 site_admin 真机点击归部署侧回评（D6） |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧口径 | 新口径 | 理由 |
|------|--------|--------|------|
| `docs/spec/ui/ui.md` §3.10.2（约 L2677「表单只创建商户直属员工」） | 创建表单**只**创建商户直属员工（#2390/#2401） | 创建类型**按 `business_role` 派生**：`merchant_admin`/`system_admin` → 商户直属员工；`site_admin` → 本网点员工（归属网点锁定）；表单仍**无**类型选择器 | 站点管理员所有网点级入口均不可达（#2447），保留单一「只建直属员工」口径等于让该角色 100% 失败 |
| `frontend-pc/src/pages/StaffManagement.jsx:219`（#2401「payload 固定 merchant_direct」） | `user_type: 'merchant_direct'` 硬编码 | 取值来自 `resolveStaffCreateMode(...).userType` | 同上；硬编码是本次 500 的触发点 |
| `frontend-pc/tests/staffCreateIntent.test.mjs:33-37`（`createIntentState().userType === 'merchant_direct'`） | 断言该意图字段 | **保持不动**（页面只消费 `CREATE_INTENT_OPEN`，`userType` 字段未被读取；`/staff/direct` 仅商户管理员可达） | 不在本单制造无关翻转；已在 Out of Scope 登记 |
| 既有 `CreateUser` 单测（`create_user_2068_test.go` / `iam_orphan_2364_test.go` / `bind_error_*`） | 操作者 `tid == oid`（商户管理员 / 组织=租户） | **保持通过**：`merchantOrg == oid`，可见集合命中 | 新守卫只拦「目标组织不在可见范围」；商户管理员正向路径不受影响（R2 有正向回归行） |

**合计翻转：2 处**（ui.md 创建表单范围口径、页面 payload 硬编码）；其余既有断言保持。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.10.2「人员管理·创建用户（#2068）」 | 写「表单只创建商户直属员工」，未记录按角色的派生与 `site_admin` 的归属网点锁定 | 改写为「创建类型按 `business_role` 派生」表：`merchant_admin`/`system_admin` → 商户直属员工（职位字段）；`site_admin` → 网点员工（归属网点锁定为 `/users/me.site_id`，无可选网点、无类型 Radio）；并写明 `site_admin` 无归属网点时提交按钮禁用 + 提示文案、以及 `site_admin` 不再渲染「前往网点管理」死链 | ui.md 是核心文档，页面入口/控件口径变更必须同步 |
| `docs/spec/api/api.md` §10.18.1「创建用户」 | 只有 `user_type` 归属表与「平台管理员 40310」限制 | 新增「归属范围前置校验」段：目标组织 = `site_staff`→`site.OrgID`、`merchant_direct`/`repair_technician`→商户根 org；目标组织必须 ∈ 操作者可见组织，否则 `403 / 40301` + 固定中文，且**在创建 IAM 账号之前拦截**（不产生孤儿）；补「绑定失败」返回固定中文 message（原始错误只进日志，状态仍 500） | api.md 是核心文档，新增 403 契约与错误面变更必须登记 |

## 3. 实现要点（逐项，含验证方式）

### 3.1 后端守卫（唯一判据：#2766）

新增 `backend/handlers/user_scope_2766.go`：

```go
// createUserScopeViolation 返回「操作者不得把新员工绑定到 targetOrg」的中文原因；
// 空串表示放行。判据唯一：targetOrg ∈ middleware.GetVisibleOrgIDs(ctx)——
// 与 IAM BindUser 的可见性过滤同源（可见集合为空 = 平台级不受限）。
func createUserScopeViolation(ctx context.Context, userType, targetOrg string) string
```

- `targetOrg == ""` → `""`（不产生绑定，交给后续既有逻辑）。
- `GetVisibleOrgIDs` 报错 → 降级 `[]string{middleware.GetOrgID(ctx)}`（与 `user_settlement.go` 兜底一致）。
- `len(visible) == 0` → `""`（system/platform 级）。
- `slices.Contains(visible, targetOrg)` → `""`。
- 否则按 `userType` 返回固定中文：
  - `merchant_direct` → 「当前账号无权创建商户直属员工，请由商户管理员创建」
  - `repair_technician` → 「当前账号无权创建维修师傅，请由商户管理员创建」
  - 其它（`site_staff`）→ 「当前账号无权在该网点创建员工，请确认归属网点在您的管理范围内」

接线（`backend/handlers/user_staff.go`，位置在 `resolvedRole`/`site_admin` 权限校验之后、`iamClient := services.NewIAMClient()` 之前）：

```go
	// #2766：目标组织必须在操作者可见组织内，否则 IAM 以 404 拒绝并留下孤儿。
	// 必须在 CreateUser 之前拦截：失败即 403，不产生 IAM 账号。
	if msg := createUserScopeViolation(c.Request.Context(), userType, orgID); msg != "" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": msg})
		return
	}
```

- **验证**：R1（红绿）+ R2（角色×类型×范围矩阵，含 `repair_technician` 与兄弟网点负例）。

### 3.2 绑定失败文案（英文串外溢 → 固定中文）

`user_staff.go:483`（绑定失败分支）：

```go
		log.Printf("[CreateUser] bind failed for iam_user=%s org=%s: %v", user.IAMSub, orgID, err)
		resp := gin.H{"code": 50000, "message": "创建员工失败：未能加入目标组织，请联系系统管理员核对 IAM 组织关系"}
```

- 状态码保持 `500`（上游失败语义不变）；`data.orphan` / `iam_user_id` 标记与 `create_user_orphan` 日志保持（#2369 契约）。
- 固定中文不含内部诊断形态（无 `：<ASCII tail>`），前端 L2 `human_message` 会原样透传（`frontend-pc/src/services/errorMessages.js:147-152`）。
- **验证**：R2 的 `CASE_BIND_FAIL_*` token（`MSG_CJK=1`、`ASCII_LEAK=0`）。

### 3.3 前端纯函数（单一出口，可 `node --test` 覆盖）

新增 `frontend-pc/src/utils/staffCreateMode.js`：

```js
export function resolveStaffCreateMode({ businessRole, siteId } = {})
// → { userType, requiresSite, siteId, blockedReason }
//   site_admin  → { userType: 'site_staff', requiresSite: true, blockedReason: siteId ? '' : 'no-site' }
//   site_member → { userType: 'site_staff', requiresSite: true, blockedReason: 'role' }（无创建权限，前端直接阻断）
//   其它/未知   → { userType: 'merchant_direct', requiresSite: false, blockedReason: '' }

export function buildStaffCreatePayload(values, mode, { autoGenerate, forcePasswordChange } = {})
// user_type 只由 mode 决定；requiresSite 时 site_id 取 form/mode；否则删除 site_id；
// username/email trim（email 空则删除）；autoGenerate 时删除 password。
```

新增 `frontend-pc/tests/staffCreateMode.test.mjs`（`node --test`，打印大写 token）。

- **验证**：R3。

### 3.4 页面接线（`frontend-pc/src/pages/StaffManagement.jsx`）

1. `/users/me` 结果落 `meContext{businessRole,siteId,siteName}`（保留既有 `site_id` → 表单回填 + `lockedSiteId`）。
2. `const createMode = resolveStaffCreateMode({ businessRole: meContext.businessRole || readCachedBusinessRole(), siteId: meContext.siteId || lockedSiteId || '' })`；**删除** `userType` state 与其 `setUserType` 调用（类型不再有第二来源）。
3. `handleCreateUser`：`payload = buildStaffCreatePayload(values, createMode, { autoGenerate: createAutoGenerate, forcePasswordChange: createForcePasswordChange })`；`createMode.blockedReason` 非空时 `message.error` 并 return；冲突分支里所有 `userType` → `createMode.userType`。
4. 渲染：`requiresSite` 时显示网点选择（`lockedSiteId` 存在则 disabled）与角色选择（既有控件）；`merchant_direct` 时显示职位字段。
5. 提示（替换 `:830` 的单一条 Alert，保持 #2447 语义）：
   - `site_admin` 正常态：`Alert type="info"`「您正在为「{siteName}」创建网点员工（归属网点已锁定）；商户直属员工请由商户管理员创建。」
   - `blockedReason === 'no-site'`：`Alert type="warning"`「未找到您的归属网点，无法创建员工。请让商户管理员在「网点管理 → 成员」中核对您的网点归属。」
   - `merchant_direct` 且 `canManageSites`：保留原「网点员工请在「网点管理 → 成员」中创建」+ 跳转按钮。
6. 提交按钮 `disabled={!!createMode.blockedReason}`。
- **验证**：R4（源码结构断言）+ R3（payload 语义）。

### 3.5 证据执行器 `scripts/verify-2766.sh`

模式 `r1|r2|r3|r4|r5|r6`，产物写入 `docs/evidence/2766/`，首行 provenance `# build=1.0.<fix短码> # commit=<fix 40 位> # dirty=<bool>`，末行 `# RESULT=PASS|FAIL`。

- `r1`：`git worktree add --detach tmp/wt-2766-red <FIX>^`（throwaway，结束 remove+prune）→ 把 `backend/handlers/create_user_2766_test.go` 拷入 → 在 **red** 树跑 `go test ./handlers -run '^TestCreateUser2766_ScopeGuardRedGreen$'`；再在 HEAD 跑同一用例作为 green。
- `r2`：HEAD 跑 `go test ./handlers -run '^TestCreateUser2766_' -count=1 -v`（矩阵 + 绑定失败文案）。
- `r3`：`node --test frontend-pc/tests/staffCreateMode.test.mjs`（PATH 前置 nvm v22）。
- `r4`：对 `StaffManagement.jsx` 做只读结构断言 + `npx eslint` 两个改动前端文件。
- `r5`：`docs/spec/api/api.md` / `docs/spec/ui/ui.md` 口径 token。
- `r6`：`go build ./...` + `go test ./... -run '^$' -count=1`（编译冒烟）+ `gofmt -l` 改动 Go 文件 + `cd frontend-pc && npm run build`（均经 `scripts/heavy-run.sh`）。

环境（执行器内固定）：`POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_local IAM_SECRET=test-secret-1489`；`GOCACHE`/`TMPDIR` 落 `$HOME/.cache/ocbuild-2766`。产物只打印 `TOKEN=VALUE` 与 `--- PASS/FAIL` 行，**不打印裸 `go test` 命令行**（P20）。

**提交约定（执行器按此解析 `FIX_COMMIT`）**：实现 + 测试 + 执行器的提交信息必须以 `fix(issue-2766): …` 开头（`Model:` footer 照常）；证据产物另用 `docs(evidence): issue-2766 …` 提交，**不得**带 `fix(issue-2766)` 前缀，否则 `git log --grep` 会把证据提交当成 fix commit，red 基线错位。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 守卫红绿（修前 500+孤儿 → 修后 403 且不建 IAM 账号） | `backend/handlers/create_user_2766_test.go`、`backend/handlers/user_scope_2766.go`、`backend/handlers/user_staff.go` | `bash scripts/verify-2766.sh r1` | 修前 worktree（`<fix>^`，拷入新用例）vs 修后 HEAD；`site_admin`(oid=siteOrg, tid=merchantOrg) + `merchant_direct`，fake IAM 对商户根绑定返回 404、purge 返回 403 | 后端 | 修前：`RED_GUARD_HTTP=500`、`RED_IAM_CREATE_CALLS=1`、`RED_ORPHAN_FLAG=1`、用例 FAIL；修后：`GREEN_GUARD_HTTP=403`、`GREEN_IAM_CREATE_CALLS=0`、`GREEN_ORPHAN_FLAG=0`、用例 PASS | R1 |
| R2 角色×类型×范围矩阵 + 绑定失败文案 | `backend/handlers/create_user_2766_test.go`、`backend/handlers/user_scope_2766.go`、`backend/handlers/user_staff.go` | `bash scripts/verify-2766.sh r2` | 5 个创建矩阵用例 + 1 个绑定失败用例（fake IAM httptest + 临时 PG schema 由 `testfixtures` 管理） | 后端 | `MATRIX_CASES=6`、`MATRIX_FAIL=0`；`CASE_SA_DIRECT_HTTP=403`/`CASE_SA_DIRECT_CREATES=0`、`CASE_SA_TECH_HTTP=403`/`CASE_SA_TECH_CREATES=0`、`CASE_SA_SITE_STAFF_HTTP=200`/`CASE_SA_SITE_STAFF_BIND_OWN_ORG=1`/`CASE_SA_SITE_STAFF_MEMBERS=1`、`CASE_SA_SIBLING_HTTP=403`/`CASE_SA_SIBLING_CREATES=0`、`CASE_MA_DIRECT_HTTP=200`/`CASE_MA_DIRECT_MEMBERS=1`、`CASE_BIND_FAIL_HTTP=500`/`CASE_BIND_FAIL_MSG_CJK=1`/`CASE_BIND_FAIL_ASCII_LEAK=0` | R2 |
| R3 前端派生与 payload 语义（纯函数运行时） | `frontend-pc/src/utils/staffCreateMode.js`、`frontend-pc/tests/staffCreateMode.test.mjs` | `bash scripts/verify-2766.sh r3` | 7 组 mode 输入 + 6 组 payload 输入（site_admin / merchant_admin / system_admin / site_member / 未知角色 / 无网点 / 大写角色） | PC（Node 运行时） | `MODE_SITE_ADMIN_TYPE=site_staff`、`MODE_SITE_ADMIN_LOCKED=1`、`MODE_SITE_ADMIN_NO_SITE_BLOCKED=no-site`、`MODE_SITE_MEMBER_BLOCKED=role`、`MODE_MERCHANT_ADMIN_TYPE=merchant_direct`、`MODE_SYSTEM_ADMIN_TYPE=merchant_direct`、`MODE_UNKNOWN_DEFAULT=merchant_direct`、`PAYLOAD_SITE_TYPE=site_staff`、`PAYLOAD_SITE_KEEPS_SITE=1`、`PAYLOAD_DIRECT_DROPS_SITE=1`、`PAYLOAD_AUTOGEN_DROPS_PASSWORD=1`、`PAYLOAD_MANUAL_KEEPS_PASSWORD=1`、`PAYLOAD_EMAIL_TRIMMED=1`、`PAYLOAD_EMPTY_EMAIL_DROPPED=1` | R3 |
| R4 页面接线（类型单一来源、提交阻断、网点锁定、提示） | `frontend-pc/src/pages/StaffManagement.jsx` | `bash scripts/verify-2766.sh r4` | 修后源码；只读结构断言 + ESLint | PC（源码结构断言，`evidence_type: static`） | `IMPORT_MODE_HELPER=1`、`PAGE_USES_MODE=1`、`HARDCODED_MERCHANT_DIRECT=0`、`BLOCKED_SUBMIT_GUARD=1`、`SITE_LOCKED_SELECT=1`、`NO_SITE_HINT=1`、`ESLINT_EXIT=0` | R4 |
| R5 核心文档口径（创建类型派生 + 403 归属范围契约） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-2766.sh r5` | 修后文档 | 文档 | `API_SCOPE_RULE=1`、`API_NO_ORPHAN_RULE=1`、`API_IAM_BIND_COPY=1`、`UI_ROLE_DERIVED=1`、`UI_SITE_ADMIN_PATH=1`、`DOCS_EXIT=0` | R5 |
| R6 构建 / 编译冒烟 / 格式化 | `backend/handlers/user_staff.go`、`backend/handlers/user_scope_2766.go`、`backend/handlers/create_user_2766_test.go`、`frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/src/utils/staffCreateMode.js` | `bash scripts/verify-2766.sh r6` | 修后干净工作树（重命令经 `scripts/heavy-run.sh`） | 后端 + PC | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`PC_BUILD=0` | R6 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `tenant=merchantOrg`；`Merchant{TenantID:merchantOrg, OrgID:merchantOrg}`；`Site{ID:s1, TenantID:merchantOrg, OrgID:siteOrg}`；操作者 `Role=ADMIN, oid=siteOrg, tid=merchantOrg`（business_role=site_admin）；fake IAM：bind on `merchantOrg` → 404、purge → 403 | `POST /users`（`UserStaffHandler.CreateUser`） | `docs/evidence/2766/R1-redgreen.txt` | 首行 provenance；`RED_*` 段来自 `<fix>^` worktree（`RED_GUARD_HTTP=500`、`RED_IAM_CREATE_CALLS=1`、`RED_ORPHAN_FLAG=1`、`RED_FAIL=1`）；`GREEN_*` 段来自 HEAD（`GREEN_GUARD_HTTP=403`、`GREEN_IAM_CREATE_CALLS=0`、`GREEN_ORPHAN_FLAG=0`、`GREEN_FAIL=0`）；末行 `# RESULT=PASS` | 修前用例也 PASS（`RED_FAIL` 不为 1，说明用例没测到守卫）；或修后 `GREEN_IAM_CREATE_CALLS` 大于 0（先建再回滚，仍会产生孤儿）；或 `RED_GUARD_HTTP` 为 403（说明 red 树不是修前状态）→ FAIL |
| R2 | 6 个用例：`site_admin×merchant_direct`、`site_admin×repair_technician`、`site_admin×site_staff(own)`、`site_admin×site_staff(sibling)`、`merchant_admin×merchant_direct`、`merchant_admin×merchant_direct` 且 fake IAM bind→404 + purge→403 | `POST /users` | `docs/evidence/2766/R2-scope-matrix.txt` | 6 组 token 全为期望值（见矩阵 R2）；`site_staff(own)` 的 IAM bind 目标 org 逐字等于 `site.OrgID` 且 `site_members` 落 1 行；`merchant_direct` 正向落 `merchant_members` 1 行；绑定失败响应 message 含 CJK 且不含 `IAM bind user to organization failed` | 兄弟网点被放行（`CASE_SA_SIBLING_HTTP` 非 403）；`repair_technician` 被漏掉（`CASE_SA_TECH_HTTP` 非 403）；商户管理员被新守卫误拒（`CASE_MA_DIRECT_HTTP` 非 200）；绑定失败仍返回英文原串（`CASE_BIND_FAIL_ASCII_LEAK` 非 0）→ FAIL |
| R3 | 纯函数输入：`{businessRole:'site_admin',siteId:'s1'}`、`{businessRole:'site_admin',siteId:''}`、`{businessRole:'site_member',siteId:'s1'}`、`{businessRole:'merchant_admin'}`、`{businessRole:'system_admin'}`、`{businessRole:'SITE_ADMIN',siteId:'s1'}`、`{}`；payload 输入：site 模式（含 role/position）、direct 模式（含多余 site_id）、autoGenerate=true/false、email 带空格/空串 | `node --test`（`resolveStaffCreateMode` / `buildStaffCreatePayload`） | `docs/evidence/2766/R3-frontend-pure.txt` | 7 组 `MODE_*` + 7 组 `PAYLOAD_*` token 全为期望值；`NODE_TEST_EXIT=0` | `site_admin` 被解析为 `merchant_direct`（`MODE_SITE_ADMIN_TYPE` 不符）；`merchant_direct` payload 仍带 `site_id`（`PAYLOAD_DIRECT_DROPS_SITE` 不成立）；autoGenerate 仍发 `password`（`PAYLOAD_AUTOGEN_DROPS_PASSWORD` 不成立）→ FAIL |
| R4 | 修后 `StaffManagement.jsx`（只读扫描）：import 语句、`buildStaffCreatePayload` 调用点、`blockedReason` 判定、`disabled` 属性、`lockedSiteId` 渲染、no-site 提示文案 | `bash scripts/verify-2766.sh r4`（静态结构断言，`evidence_type: static`） | `docs/evidence/2766/R4-wiring-static.txt` | 7 个结构 token（含 `ESLINT_EXIT=0`）；`grep -c "user_type: 'merchant_direct'"` = 0；`resolveStaffCreateMode` 在页面出现且只出现一次调用点 | 页面仍硬编码 `user_type: 'merchant_direct'`（`HARDCODED_MERCHANT_DIRECT` 非 0）；提交按钮无 `blockedReason` 阻断（`BLOCKED_SUBMIT_GUARD` 不成立）；ESLint 报错 → FAIL |
| R5 | 修后文档 | `bash scripts/verify-2766.sh r5`（文档 token） | `docs/evidence/2766/R5-docs.txt` | `API_SCOPE_RULE=1`（api.md 含「可见组织」+ `403/40301` 段）、`API_NO_ORPHAN_RULE=1`（写明「创建 IAM 账号之前拦截」）、`API_IAM_BIND_COPY=1`（固定中文绑定失败文案）、`UI_ROLE_DERIVED=1`（ui.md 含按角色派生的表）、`UI_SITE_ADMIN_PATH=1`（ui.md 含 site_admin 归属网点锁定与提示） | 文档仍写「表单只创建商户直属员工」且无角色派生（`UI_ROLE_DERIVED` 不成立）；api.md 缺 403 归属范围契约（`API_SCOPE_RULE` 不成立）→ FAIL |
| R6 | 修后干净工作树（5 个实现文件 + 2 个测试/证据脚本 + 2 个文档） | `bash scripts/verify-2766.sh r6`（`go build ./...` + 编译冒烟 + `gofmt -l` + `npm run build`） | `docs/evidence/2766/R6-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`PC_BUILD=0`、`R6_OK=1` | 编译失败、任一改动文件 gofmt 有差异、PC 构建非 0 → FAIL |

### Assertions（G0 通用口径）

- **headers**：6 份 artifact 首行 `# build=1.0.<7+ 位短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2766)` 提交；`docs/evidence/2766/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **title/section order**：`R1` 段序固定 `RED_*` → `GREEN_*` → `R1_OK`；`R2` 段序固定 6 个 `CASE_*` 组 → `GO_TEST_EXIT` → `R2_OK`；乱序即读者口径失效 → FAIL。
- **row count**：`R2` 的 `CASE_*` 派生 token 行数 = 18；`R3` 的 `MODE_*`/`PAYLOAD_*` 行数 = 14。
- **ID set**：`R2` 的 `CASE_SA_SITE_STAFF_BIND_ORG` 必须逐字等于夹具 `site.OrgID`。
- **language**：token 名全大写英文；断言值只允许 `0/1/<整数>/<固定枚举>`；后端越界 message 必须是 CJK 且不含 `IAM bind user to organization failed`。
- **derived values**：`RED_IAM_CREATE_CALLS` 与 `GREEN_IAM_CREATE_CALLS` 分别来自 fake IAM 的 `POST /api/v1/users` 计数，不得由断言文本推断。
- **negative**：见 G0 各行 negative 列；每条都以 token 形式固定（不得只写在散文里）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 网点管理员创建员工 100% 500 + 英文 IAM 串 | `/staff` → 创建员工（默认类型） | 前端固定 `merchant_direct`；后端把用户绑到商户根组织；IAM 对 site_admin 的可见范围只含 `oid+子孙` → 404 | 既有 CreateUser 用例全是 `tid==oid`（商户管理员），无跨组织夹具 | `repair_technician`（同一锚点）、直调 API | 后端可见组织前置校验 + 前端按角色派生 | `RED_GUARD_HTTP=500` → `GREEN_GUARD_HTTP=403` | 角色×类型×范围矩阵常驻（R2） |
| 每次失败留 1 个 IAM 孤儿并占用邮箱 | 绑定 404 + purge 403 | 回滚用 service 身份，IAM 仅允许 namespace admin purge | #2364 只覆盖「本地事务失败」的孤儿，无「绑定失败」孤儿 | 任意 bind 失败路径 | 前置校验（不再创建）+ 面板补漏另立 #2773 | `RED_ORPHAN_FLAG=1` → `GREEN_ORPHAN_FLAG=0` | #2773 Follow-up 登记 |
| 用户看到英文技术串 | 500 message 拼接 `err.Error()` | 后端把 IAM 错误原文塞进 message | 无「5xx message 形态」断言 | 其它 500 分支 | `user_staff.go` 固定中文 + 日志留原文 | `CASE_BIND_FAIL_MSG_CJK=1`、`CASE_BIND_FAIL_ASCII_LEAK=0` | api.md 登记文案口径（R5） |
| #2447 隐藏提示后网点管理员无任何可用创建路径 | 隐藏「前往网点管理」死链 | 角色×页面矩阵缺 site_admin 分支 | #2447 只测「提示不显示」，无「创建是否可行」 | 其它按角色门控的入口 | 前端派生 `site_staff` 路径 | 修前 `HARDCODED_MERCHANT_DIRECT` 为 1 → 修后 0 | ui.md 角色×入口口径（R5） |
| 网点管理员可跨网点建员工 | 请求带兄弟网点 `site_id` | 后端只按 `tenant_id` 校验 site，未校验 org 可见性 | 无兄弟网点用例 | `site_staff` 分支 | 同一可见组织谓词 | `CASE_SA_SIBLING_HTTP=403`、`CREATES=0` | R2 常驻 |
| 商户管理员创建直属员工被新守卫误拒 | 商户管理员 `oid == merchantOrg` | 若用「角色白名单」而非可见集合会误伤子网点场景 | 无商户管理员回归行 | `merchant_direct`/`repair_technician` 正向 | 可见集合判据（`oid` 命中） | `CASE_MA_DIRECT_HTTP=200`、`MEMBERS=1` | R2 正向行 |
| 网点管理员无归属网点时表单仍提交 | `/users/me` 的 `site_id` 为空 | 旧代码不渲染 site 字段，必填校验从不生效 | 无 no-site 夹具 | `site_staff` 分支 | 前端阻断（`blockedReason=no-site`）+ 后端既有 40001 | `MODE_SITE_ADMIN_NO_SITE_BLOCKED=no-site` | R3 用例 |
| 旧前端缓存仍发 `merchant_direct` | 浏览器缓存旧 JS | 前端不是权威 | 无旧 payload 用例 | 任意直调 API | 后端 403 兜底 | R1 的 `RED_*` 即该形态 | 后端守卫常驻 |
| 只修 `merchant_direct` 漏掉 `repair_technician` | 按类型打补丁 | 判据未与类型解耦 | 无 technician 用例 | `repair_technician` | 谓词与 `user_type` 无关（仅消息分支） | `CASE_SA_TECH_HTTP=403` | R2 含 technician |
| 孤儿面板漏扫（本单不修） | bind 失败留下 active + 组织关系 | `isEligibleOrphan` 要求 pending + 无 org | 无该形态夹具 | `GET /admin/iam-orphans` | 另立 #2773 | 不适用（Out of Scope） | #2773 登记 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 后端唯一判据 = 目标组织 ∈ `middleware.GetVisibleOrgIDs`（与 IAM `BindUser` 同源），**不**新增 `business_role × user_type` 硬编码矩阵 | Architect | 本计划接受即锁定 | 若改成角色白名单，商户管理员为子网点创建 `site_staff`（`orgID` 为子孙 org）会被误拒 → R2 正向行失效，回 Architect |
| D2 越界响应 = HTTP `403` + code `40301` + 固定中文（按 `user_type` 三条文案），禁止 `500`/英文/`data.orphan` | Architect | 本计划接受即锁定 | 返回 500 会让前端落到「服务器开小差」，用户仍无自助路径；返回 400 会与「参数错误」语义混淆 |
| D3 守卫必须在 `iamClient.CreateUser` **之前**执行 | Architect + dev | 本计划接受即锁定 | 放在之后（先建后校验）仍会留下孤儿 → `GREEN_IAM_CREATE_CALLS` 不为 0，R1 判红 |
| D4 `site_admin` 的创建类型 = `site_staff`，归属网点锁定 `/users/me.site_id`；不新增「用户类型」选择器；`merchant_admin`/`system_admin` 保持 `merchant_direct` | Architect（Owner 可在执行前推翻） | 本计划接受即锁定 | 若 Owner 选择「一律禁止网点管理员创建员工」，则 R3/R4 改为「隐藏创建入口 + 中文说明」，后端 D1–D3 不变；需回 Architect 重写计划 |
| D5 `site_admin` 无归属网点（`site_id` 为空）→ 前端阻断提交（`blockedReason=no-site`）+ 后端既有 40001；**不得**回退到 `merchant_direct` | Architect | 本计划接受即锁定 | 回退会重新触发 500/孤儿；静默失败会让用户以为创建成功 |
| D6 R4（页面接线）采用源码结构断言（`evidence_type: static`）—— **Owner 豁免（UI static exemption）**：`frontend-pc` `devDependencies` 无 vitest/@testing-library；真实浏览器渲染与 site_admin 真机点击归部署侧回评 | Architect + Owner | 本计划接受即锁定 | 若无豁免则必须引入组件测试运行器（另立 Issue，不在本单扩张） |
| D7 **不拆分**本单：单一用户可见缺陷、同一 `POST /users` 契约；拆分会让 `site_admin` 停在「被 403 拦截但无可用创建路径」的中间态 | Architect | 本计划接受即锁定 | 若审计要求拆分，需给出「前端先行 + 后端守卫同批」以外的验收面 |
| D8 绑定失败 message 改固定中文，HTTP 状态保持 `500`；`data.orphan` / `iam_user_id` / `create_user_orphan` 日志保持不变（#2369 契约） | Architect | 本计划接受即锁定 | 改为 4xx 会误导「用户可自助修复」；丢弃 orphan 标记会破坏既有面板/日志检索 |
| D9 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单只跑 `go build ./...` + 定向单测 + 编译冒烟 + PC 构建 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`） | 若 #2450 关闭/换波，`/work` 必须重新绑定后再跑 gate（否则 `E_GATE_SCOPE_UNBOUND`） |
| D10 孤儿面板/台账扩面另立 #2773（Out of Scope），本单只阻断「产生路径」 | Architect | 本计划接受即锁定 | 若把面板改造塞进本单，需新增 IAM 候选语义与清理权限验收面 → 超出单 Issue 容量 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2766 --summary-file tmp/pre-ready-2766-summary.md --changed-files tmp/pre-ready-2766-changed.txt --evidence-file docs/evidence/2766/evidence.json --report docs/evidence/2766/pre-ready-2766.json`
- 行级验证：`bash scripts/verify-2766.sh r1 r2 r3 r4 r5 r6`（逐行 PASS/FAIL，产物落 `docs/evidence/2766/`）。
- 全量 `go test ./...` 不在本单行级执行（#2651）：`go build ./...` + 定向单测 + 编译冒烟在本单，全量由 develop 批次日看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧：修复合入后需在预生产用 `haidian_admin@tuneloop.com` 走查「人员管理 → 创建员工」成功建 1 名网点员工（本单只做代码/证据，不改预生产数据）。

## Out of Scope

- **IAM 孤儿面板/台账扩面**：另立 **#2773**（本单只阻断产生路径；面板对 `active + 组织关系` 的孤儿仍漏扫）。
- **存量孤儿账号清理**（预生产 `fe2c2249-2de5-4281-ac6d-848313f27be9`）：ops/系统管理员在 IAM 侧处理；本单不改数据库、不 purge。
- `frontend-mobile`（H5/weapp）：无该创建流程（`grep -rn "merchant_direct" frontend-mobile/src` 无命中）。
- `PUT /users/:id` 的角色/网点调动、`POST /admin/platform-staff`、`member_invite_2114.go` 的 404 文案：同族但不在本缺陷路径；如观察错误另立 Issue。
- `staffCreateIntent.createIntentState()` 的 `userType: 'merchant_direct'` 字段与其用例：页面只消费 `CREATE_INTENT_OPEN`，本单不改（见 §2）。
- `docs/spec/permissions.md`：角色权限矩阵不变（`site_admin` 本就持有 bit15-17），不修改。
- `system_admin`（平台级）通过 `POST /users` 创建商户员工的既有缺口（`merchantOrg` 解析为空 → 本地事务 500）：#2247/#2679 已登记，本单不扩面。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2766.sh r1` | `docs/evidence/2766/R1-redgreen.txt` | exit 0 且含 `RED_GUARD_HTTP=500`、`RED_IAM_CREATE_CALLS=1`、`RED_ORPHAN_FLAG=1`、`RED_FAIL=1`、`GREEN_GUARD_HTTP=403`、`GREEN_IAM_CREATE_CALLS=0`、`GREEN_ORPHAN_FLAG=0`、`GREEN_FAIL=0`、`R1_OK=1`；red 段必须来自 `<fix>^` worktree（`RED_TREE=` 与 fix 父提交一致） | PASS（9 项 token 全为期望值） | 修前用例也 PASS（`RED_FAIL` 不为 1）、修后仍先建 IAM 账号（`GREEN_IAM_CREATE_CALLS` 非 0）、red 树不是 fix 父提交 → FAIL | dev |
| R2 | `bash scripts/verify-2766.sh r2` | `docs/evidence/2766/R2-scope-matrix.txt` | exit 0 且含 `MATRIX_CASES=6`、`MATRIX_FAIL=0`、`CASE_SA_DIRECT_HTTP=403`、`CASE_SA_DIRECT_CREATES=0`、`CASE_SA_TECH_HTTP=403`、`CASE_SA_TECH_CREATES=0`、`CASE_SA_SITE_STAFF_HTTP=200`、`CASE_SA_SITE_STAFF_BIND_OWN_ORG=1`、`CASE_SA_SITE_STAFF_MEMBERS=1`、`CASE_SA_SIBLING_HTTP=403`、`CASE_SA_SIBLING_CREATES=0`、`CASE_MA_DIRECT_HTTP=200`、`CASE_MA_DIRECT_MEMBERS=1`、`CASE_BIND_FAIL_HTTP=500`、`CASE_BIND_FAIL_MSG_CJK=1`、`CASE_BIND_FAIL_ASCII_LEAK=0`、`GO_TEST_EXIT=0`、`R2_OK=1` | PASS（18 项 token 全为期望值） | 兄弟网点放行、technician 漏拦、商户管理员被误拒、绑定失败仍外溢英文（`ASCII_LEAK` 非 0）→ FAIL | dev |
| R3 | `bash scripts/verify-2766.sh r3` | `docs/evidence/2766/R3-frontend-pure.txt` | exit 0 且含 `MODE_SITE_ADMIN_TYPE=site_staff`、`MODE_SITE_ADMIN_LOCKED=1`、`MODE_SITE_ADMIN_NO_SITE_BLOCKED=no-site`、`MODE_SITE_MEMBER_BLOCKED=role`、`MODE_MERCHANT_ADMIN_TYPE=merchant_direct`、`MODE_SYSTEM_ADMIN_TYPE=merchant_direct`、`MODE_UNKNOWN_DEFAULT=merchant_direct`、`PAYLOAD_SITE_TYPE=site_staff`、`PAYLOAD_SITE_KEEPS_SITE=1`、`PAYLOAD_DIRECT_DROPS_SITE=1`、`PAYLOAD_AUTOGEN_DROPS_PASSWORD=1`、`PAYLOAD_MANUAL_KEEPS_PASSWORD=1`、`PAYLOAD_EMAIL_TRIMMED=1`、`PAYLOAD_EMPTY_EMAIL_DROPPED=1`、`NODE_TEST_EXIT=0`、`R3_OK=1` | PASS（16 项 token 全为期望值） | `site_admin` 解析成 `merchant_direct`、direct payload 仍带 `site_id`、autoGenerate 仍发 `password`、email 未 trim → FAIL | dev |
| R4 | `bash scripts/verify-2766.sh r4` | `docs/evidence/2766/R4-wiring-static.txt` | exit 0 且含 `IMPORT_MODE_HELPER=1`、`PAGE_USES_MODE=1`、`HARDCODED_MERCHANT_DIRECT=0`、`BLOCKED_SUBMIT_GUARD=1`、`SITE_LOCKED_SELECT=1`、`NO_SITE_HINT=1`、`ESLINT_EXIT=0`、`R4_OK=1` | PASS（8 项 token 全为期望值） | 页面仍硬编码 `user_type: 'merchant_direct'`、提交按钮无阻断、site 选择未锁定、ESLint 报错 → FAIL | dev |
| R5 | `bash scripts/verify-2766.sh r5` | `docs/evidence/2766/R5-docs.txt` | exit 0 且含 `API_SCOPE_RULE=1`、`API_NO_ORPHAN_RULE=1`、`API_IAM_BIND_COPY=1`、`UI_ROLE_DERIVED=1`、`UI_SITE_ADMIN_PATH=1`、`DOCS_EXIT=0`、`R5_OK=1` | PASS（7 项 token 全为期望值） | ui.md 仍写「只创建商户直属员工」、api.md 缺 403 归属范围契约 → FAIL | dev |
| R6 | `bash scripts/verify-2766.sh r6` | `docs/evidence/2766/R6-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`PC_BUILD=0`、`R6_OK=1` | PASS（5 项 token 全为期望值） | 编译失败、gofmt 有差异、PC 构建非 0 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/user_scope_2766.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/create_user_2766_test.go`
- `frontend-pc/src/utils/staffCreateMode.js`
- `frontend-pc/tests/staffCreateMode.test.mjs`
- `frontend-pc/src/pages/StaffManagement.jsx`
- `scripts/verify-2766.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/2766/plan.md`
- `docs/evidence/2766/R1-redgreen.txt`
- `docs/evidence/2766/R2-scope-matrix.txt`
- `docs/evidence/2766/R3-frontend-pure.txt`
- `docs/evidence/2766/R4-wiring-static.txt`
- `docs/evidence/2766/R5-docs.txt`
- `docs/evidence/2766/R6-build.txt`
- `docs/evidence/2766/evidence.json`
- `docs/evidence/2766/pre-ready-2766.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`（口径见 `prompts/checks/verification-matrix.md`）。PC 无组件测试运行器，页面接线行使用 `static` 并带 Owner 豁免（Decision Lock D6）。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | Go 定向单测（修前 worktree 红 / 修后绿） |
| R2 | runtime | Go 定向单测（角色×类型×范围矩阵 + 绑定失败文案） |
| R3 | runtime | `node --test` 纯函数（mode 派生 + payload 组装） |
| R4 | static | 页面源码结构断言 + ESLint（无 DOM 渲染证据；Owner 豁免见 D6） |
| R5 | static | 文档口径 token |
| R6 | runtime | `go build` / 编译冒烟 / gofmt / PC 构建 |

### Workload

- Size: M
- Basis: 3 个 Go 文件（1 个新守卫文件 + 1 处 handler 接线/文案 + 1 个新测试文件）+ 3 个前端文件（1 个新纯函数 + 1 个新测试 + 1 个页面接线）+ 1 个证据执行器 + 2 个核心文档 + 5 份证据产物 + evidence.json；无 migration、无 IAM 改动、无跨仓依赖
- Confidence: high（可见组织判据与 IAM 过滤同源已在仓库内可读；测试库与 fake IAM 均为既有基建）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2766/R1-redgreen.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2766/R2-scope-matrix.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2766/R3-frontend-pure.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2766/R4-wiring-static.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2766/R5-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2766/R6-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*

