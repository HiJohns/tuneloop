## Accepted Plan (Rev 1)

Issue: #3176 — [Follow-up of #3175] 确认流 executeAction 以本地 users.id 充当 IAM 主体（商户管理员确认 bind/权限/回滚全 404）
Checks-Index: v1
Tags: bug, code:go

> selector（`scripts/select-checks.sh --tags "bug,backend,iam"`）返回 `light-heavy`、`verification-matrix`、
> `plan-completeness`、`frontend-diag`；其中 `WARN:CHECK_UNKNOWN_TAG backend` / `WARN:CHECK_UNKNOWN_TAG iam`
> 记于本段（不使用未登记标签）。
> `SKIP:CHECK_NOT_SELECTED frontend-diag`（本单无前端改动，Issue 不含 JS runtime error 关键词）。
> `SKIP:CHECK_NOT_SELECTED core-doc-check` → 内联执行：核心文档一致性按 `## Core Update` 逐行核对
> （`docs/spec/api/api.md` 只补一条既有口径的显式声明，无契约变更）。
> `SKIP:CHECK_NOT_SELECTED db-migration-check` → 内联核对 D5：本单**无** schema/迁移变更。

## 现状核对（Analyze 只读扫描，无构建/测试）

| 能力 | 现状 | 位置 |
|---|---|---|
| 会话加载本地用户行 | `db.Where("id = ?", session.UserID).First(&user)`；`session.UserID` 是**本地** `users.id`（`Create` 端点 `db.Where("id = ? AND tenant_id = ?")` 校验后写入 `UserID: req.UserID`） | `backend/handlers/confirmation_session.go:509-512`、`:107-118` |
| `merchant_admin` 三处 IAM 写 | bind / 客户权限位 / 回滚 unbind **全部传 `session.UserID`（本地 id）** | `confirmation_session.go:533`、`:538`、`:545` |
| IAM 客户端主体位置 | 主体在 **URL path**：`/api/v1/organizations/{org}/users/{subject}/bind`、`.../customer-permissions` | `backend/services/iam_client.go:1843-1846`、`:1962-1965`、`:2365-2368` |
| 既有单一解析助手 | `resolveIAMSub(db, localUserID) string`：按 `users.id` 查 `iam_sub`，查不到回退原值；被 4 条路径使用 | `backend/handlers/member_invite_2114.go:87-95` |
| 已正确使用 `iam_sub` 的同类路径 | 网点改角色/移除、商户改角色/移除、中转改角色、`SetUserRole`、`POST /api/users` | `site_member.go:252/372`、`merchant_member.go:638/771`、`transit_site_admin.go:528`、`permission_manage.go:174-198`、`user_staff.go:500` |
| 三个执行入口共用同一 `executeAction` | `POST /api/confirmation-sessions/:id/confirm`、`GET /api/iam/confirmation-callback`（`result=accept`）、`GET /api/confirmation/callback/sms`（`reply=Y`） | `confirmation_session.go:252`、`:421`、`:615` |
| 失败语义（冻结口径） | bind 失败 → 直接失败；客户权限位失败 → 回滚 unbind（**不** purge）后失败；会话 `failed` 可重试 | `docs/spec/api/api.md` §「`merchant_admin` 动作的执行语义」 |
| 既有用例的用户形态 | `merchant_admin_confirm_role_2540_test.go` 种子 `IAMSub=UniqueIAMSub("m2540")`、`confirmation_session_2542_test.go` 种子 `IAMSub=uuid.NewString()`；两处**均未断言 IAM 路径主体** | `backend/handlers/merchant_admin_confirm_role_2540_test.go:33-42`、`backend/handlers/confirmation_session_2542_test.go:185-190` |

**缺陷闭环（为何「商户管理员确认」会整体失败）**：`session.UserID` 是 tuneloop 本地 UUID。自注册 / 历史 / pending
账号的 `users.id != users.iam_sub`，于是：

1. `BindUserToOrganization(local_id, merchant.OrgID, OWNER, "")` → IAM `404 user or organization not found` →
   `executeAction` 直接返回 `IAM bind failed` → `Confirm` 返回 `500/50000`，会话 `failed`，管理员**永远无法完成确认**；
2. 即使 bind 侥幸成功，`SetUserCustomerPermissions(merchant.OrgID, local_id, …)` 同样 404 → 走回滚分支，
   而回滚 `UnbindUserFromOrganization(local_id, …)` **也** 404 → 留下「bind 成功、权限位未写、unbind 失败」的半装配状态，
   日志只有 `CRITICAL: rollback unbind failed`；
3. 会话首次便 `failed`，重试仍用同一错主体 → 该路径对 `users.id != iam_sub` 的账号**完全不可用**（不是降级）。

## 变更设计（实现前锁定）

### D1 单一解析助手：复用 `resolveIAMSub`，不写第二处回退逻辑

Issue 建议「`iamSub := user.IAMSub`，为空时回退 `session.UserID` 并 WARN」。本计划**不内联实现该回退**，而是复用仓内唯一
resolver：

```go
// #3176: IAM 主体 = users.iam_sub（本地 users.id 只用于本地写入）；
// 与网点/商户成员路径、SetUserRole 共用同一 resolver，禁止第二处回退实现。
iamSubject := resolveIAMSub(db, session.UserID)
log.Printf("[Confirm] IAM subject resolved: local=%s iam=%s org=%s action=%s",
    session.UserID, iamSubject, orgIDForLog(merchant), session.ActionType)
```

- 语义与 Issue 建议**等价**：命中 `iam_sub` 即用；历史行 `iam_sub` 为空 → 回退本地 id（= 今日行为，无回归）。
- `iam_sub` 为空时的 WARN 由 resolver 内部承担（#3175 D1 的同一致增强）。**本单契约不要求该 WARN**
  （避免跨单证据依赖）：即使 #3175 尚未合入，R1–R4 也全绿。
- 不采用 `user.IAMSub` 内联读取：`user` 行虽已加载，但会形成「第二个回退实现」，正是 #3175/#2826 反复出现的成因类型。

### D2 三处 IAM 写统一改用 `iamSubject`

`case "merchant_admin"` 分支内：

```go
iamClient.BindUserToOrganization(iamSubject, merchant.OrgID, toIAMRole("merchant_admin"), "")
...
iamClient.SetUserCustomerPermissions(merchant.OrgID, iamSubject, cusPerm, cusPermExt)
...
iamClient.UnbindUserFromOrganization(iamSubject, merchant.OrgID, "")   // 回滚
```

CRITICAL 日志同时带 `local=` 与 `iam=`，排障时能判断实际主体（日志不再是单 id）：

```go
log.Printf("[Confirm] CRITICAL: rollback unbind failed local=%s iam=%s org=%s: %v (action error: %v)",
    session.UserID, iamSubject, merchant.OrgID, unbindErr, err)
```

`resolveIAMSub` 只在 `merchant.OrgID != ""` 分支内解析一次（`session.UserID` 为空/商户无 OrgID 时不查库），
与「一次确认 = 一组 IAM 写」的粒度一致。

### D3 本地写入与响应一律保持本地 id（冻结契约，不改）

- `users.status: pending → active`、`site_manager`/`site_staff` 的 `site_members` 行仍用**本地** `users.id`（无 IAM 调用）；
- 会话 `user_id`、`tenant_id`、`org_id`、响应体 `20000 successfully confirmed and action executed` 形状不变；
- 只有 **IAM 调用主体**变为 `iam_sub`。

### D4 `site_manager` / `site_staff` 分支不动

该分支不调用 IAM（只写 `site_members`），无主体解析需求；不为其引入 `resolveIAMSub`（增加无收益查库）。

### D5 无 schema / 无迁移 / 无 API 契约变更

不改表、不迁移、不新增端点；`docs/spec/api/api.md` 只补一条既有口径的**显式声明**（见 `## Core Update`）。

### D6 邻居检查（本单只修 `executeAction`，其余已判定的调用点不动）

| 调用点 | 主体实参 | 判定 |
|---|---|---|
| `confirmation_session.go:533/538/545` | `session.UserID`（本地） | **本单修复** |
| `site_member_common.go:422/439`、`merchant_member.go:466/483` | `userID`（本地） | #3175 范围（`status:accepted`），本单不改 |
| `permission_manage.go:137`（`SetUserPermissions`） | `c.Param("id")`（本地） | 同类缺陷，**另立 #3178**，本单不改 |
| `transit_site_admin.go:583`（`RemoveTransitSiteMember` unbind） | `member.UserID`（本地） | 同类缺陷，**另立 #3177**，本单不改 |
| `merchant.go:424/472`、`site.go:468`、`user_staff.go:500/801`、`staff_invite.go:433/449`、`platform_staff.go:201`、`services/bulk_import_accounts.go:308`、`services/transit_site_org_backfill.go:245` | IAM sub / IAM 返回值 | 正确 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 确认流（`Confirm` 入口）商户管理员确认，**本地 id ≠ iam_sub**：bind 与客户权限位主体都是 iam_sub | `backend/handlers/confirmation_session.go`、`backend/handlers/confirm_iam_subject_3176_test.go` | `POST /api/confirmation-sessions/:id/confirm`；命令 `bash scripts/verify-3176.sh r1` | 定向用例 `TestConfirm3176MerchantAdminBindsIAMSub`：种子 `users{ID: localUUID, IAMSub: iamUUID, Status: pending}` + merchant(`OrgID`) + `waiting` 会话 | backend | `200/20000`；fake IAM 的 bind 路径主体 = `iam_sub`（本地 id 0 次）；customer-permissions 路径主体 = `iam_sub`（本地 id 0 次）；**无** unbind 调用；会话 `confirmed`；`users.status=active`（本地写入未改） | `bash scripts/verify-3176.sh r1` 产出 `docs/evidence/3176/R1-confirm-bind-subject.txt` |
| R2 失败回滚 unbind 主体 = iam_sub（不是本地 id），且不 purge | `backend/handlers/confirmation_session.go`、`backend/handlers/confirm_iam_subject_3176_test.go` | 同上（fake IAM 令 customer-permissions 返回 500）；命令 `bash scripts/verify-3176.sh r2` | 定向用例 `TestConfirm3176RollbackUnbindUsesIAMSub` | backend | `500/50000`；bind 主体 = `iam_sub`；unbind 路径主体 = `iam_sub`（本地 id 0 次）；DELETE/purge 调用 0 次；会话 `failed`（可重试语义不变） | `bash scripts/verify-3176.sh r2` 产出 `docs/evidence/3176/R2-rollback-unbind-subject.txt` |
| R3 IAM 回调入口（`result=accept`）走同一主体解析：不是只在 `Confirm` 里改一处 | `backend/handlers/confirmation_session.go`、`backend/handlers/confirm_iam_subject_3176_test.go` | `GET /api/iam/confirmation-callback`；命令 `bash scripts/verify-3176.sh r3` | 定向用例 `TestIAMCallback3176BindsIAMSub`：`waiting` 会话 + 本地 id ≠ iam_sub | backend | 302 且 `status=success`（不含 `status=failed`/`error`）；bind 主体 = `iam_sub`；customer-permissions 主体 = `iam_sub`；会话 `confirmed` | `bash scripts/verify-3176.sh r3` 产出 `docs/evidence/3176/R3-iam-callback-subject.txt` |
| R4 边界与回归：`iam_sub == 本地 id` 时主体不变；`iam_sub` 为空（历史行）时回退本地 id 且仍成功 | `backend/handlers/confirmation_session.go`、`backend/handlers/confirm_iam_subject_3176_test.go` | `POST /api/confirmation-sessions/:id/confirm`；命令 `bash scripts/verify-3176.sh r4` | 定向用例 `TestConfirm3176SubjectFallback`（两子例：相等 / 空 `iam_sub`） | backend | 两子例均 `200/20000`；相等子例 bind 主体 = 该 id（无额外 id）；空 `iam_sub` 子例 bind 主体 = 本地 id（旧行为保持） | `bash scripts/verify-3176.sh r4` 产出 `docs/evidence/3176/R4-equal-and-empty-fallback.txt` |
| R5 既有确认流用例族回归（#2540 OWNER 角色 + #2542 失败语义 + #2575/#2576 状态守卫 + 基础 Confirm） | `backend/handlers/confirmation_session.go`、`backend/handlers/confirm_iam_subject_3176_test.go` | 既有用例族（`-run` 定向）；命令 `bash scripts/verify-3176.sh r5` | `cd backend` 内 `-run 'TestMerchantAdminConfirmBindsOwner2540\|TestConfirmationSession2542_\|TestConfirmSessionStatusGuard2576\|TestConfirmSessionCallback2576\|TestConfirmationSessionHandler_Confirm\|TestRejectConfirmationSession_2575\|TestIAMCallbackReject_2575'` | backend | 退出码 0；全部子例 PASS；OWNER 角色断言与 #2542 的 unbind/purge 计数断言不变 | `bash scripts/verify-3176.sh r5` 产出 `docs/evidence/3176/R5-regression-existing-suite.txt` |
| R6 残留扫描：`executeAction` 内不再有「本地 id 作 IAM 主体」的调用式 | `backend/handlers/confirmation_session.go`、`scripts/verify-3176.sh` | 静态扫描（只读）；命令 `bash scripts/verify-3176.sh r6` | `grep -F` 三个调用式于 `confirmation_session.go` | backend | `BindUserToOrganization(session.UserID` 0 命中；`SetUserCustomerPermissions(merchant.OrgID, session.UserID` 0 命中；`UnbindUserFromOrganization(session.UserID` 0 命中 | `bash scripts/verify-3176.sh r6` 产出 `docs/evidence/3176/R6-residual-scan.txt` |
| R7 编译与编译冒烟 | `backend/handlers/confirm_iam_subject_3176_test.go` | 命令 `bash scripts/verify-3176.sh r7`（runner 内部 `cd backend` 后执行全包构建 + `-run '^$'` 编译冒烟，经 `scripts/heavy-run.sh`） | 修后工作树 `backend` 模块 | backend | 两条命令退出码均为 0 | `bash scripts/verify-3176.sh r7` 产出 `docs/evidence/3176/R7-build-compile-smoke.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | tenant FK seed + `users{ID: localUUID, IAMSub: iamUUID, Status: pending, TenantID/OrgID}` + `merchants{OrgID}` + `confirmation_sessions{status:"waiting", action_type:"merchant_admin", token}`；fake IAM（路径记录 + 全 200） | `ConfirmationSessionHandler.Confirm`（`POST /api/confirmation-sessions/:id/confirm`） | `docs/evidence/3176/R1-confirm-bind-subject.txt` |
| R2 | 同 R1，fake IAM 令 `/customer-permissions` 返回 500 | 同 R1（回滚分支） | `docs/evidence/3176/R2-rollback-unbind-subject.txt` |
| R3 | 同 R1（会话 `waiting`），走 IAM 回调 | `ConfirmationSessionHandler.IAMConfirmationCallback`（`GET /api/iam/confirmation-callback?result=accept`） | `docs/evidence/3176/R3-iam-callback-subject.txt` |
| R4 | 子例 A：`users{ID == IAMSub}`；子例 B：`users{IAMSub: ""}`（历史行，`Status: active` 避免额外状态写入） | 同 R1 | `docs/evidence/3176/R4-equal-and-empty-fallback.txt` |
| R5 | 既有夹具（`installFakeIAM2540` / `setupConfirmFixture2542` / #2576 夹具） | 既有用例入口 | `docs/evidence/3176/R5-regression-existing-suite.txt` |
| R6 | 修后工作树的 `backend/handlers/confirmation_session.go` | 源码扫描（无运行时入口） | `docs/evidence/3176/R6-residual-scan.txt` |
| R7 | 修后工作树 `backend` 模块 | `go build ./...` / `go test ./... -run '^$'` | `docs/evidence/3176/R7-build-compile-smoke.txt` |

### Assertions

- R1：`R1_STATUS=200`、`R1_CODE=20000`、`R1_BIND_SUB=1`、`R1_BIND_LOCAL=0`、`R1_PERM_SUB=1`、`R1_PERM_LOCAL=0`、
  `R1_UNBIND=0`、`R1_SESSION_CONFIRMED=1`、`R1_USER_ACTIVE=1`。
  负例：bind 或 customer-permissions 路径主体出现本地 id（任一计数非 0）→ 本行判红。
- R2：`R2_STATUS=500`、`R2_CODE=50000`、`R2_UNBIND_SUB=1`、`R2_UNBIND_LOCAL=0`、`R2_PURGE=0`、`R2_SESSION_FAILED=1`。
  负例：回滚 unbind 主体 = 本地 id，或出现 DELETE/purge 调用，或响应 `200/20000` → 判红。
- R3：`R3_REDIRECT_FAILED=0`、`R3_BIND_SUB=1`、`R3_PERM_SUB=1`、`R3_SESSION_CONFIRMED=1`。
  负例：重定向含 `status=failed`，或两个 IAM 写主体仍为本地 id → 判红。
- R4：`R4_EQUAL_STATUS=200`、`R4_EQUAL_SUBJECT_IS_EXPECTED=1`、`R4_EMPTY_STATUS=200`、`R4_EMPTY_FALLBACK_LOCAL=1`。
  负例：相等子例主体被改成别的值，或空 `iam_sub` 子例返回非 200 / 主体为空串 → 判红。
- R5：`R5_EXIT=0`。负例：#2540/#2542/#2576/#2575 任一用例被新逻辑打断（非 0）→ 判红。
- R6：`R6_BIND_HITS=0`、`R6_PERM_HITS=0`、`R6_UNBIND_HITS=0`。负例：任一计数 > 0（仍有直传本地 id）→ 判红。
- R7：`R7_BUILD_EXIT=0`、`R7_SMOKE_EXIT=0`。负例：任一非 0 → 判红。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`
  （`verify_lib_finish` 对账）；证据生成顺序 r1→r7 跑两遍（首遍兄弟 artifact 未落盘时对账 FAIL 属预期）。
- negative：artifact 内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=`（P20 反向校验）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3176/R1-confirm-bind-subject.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3176/R2-rollback-unbind-subject.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3176/R3-iam-callback-subject.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3176/R4-equal-and-empty-fallback.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3176/R5-regression-existing-suite.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3176/R6-residual-scan.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3176/R7-build-compile-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 商户管理员点「确认」→ `500/50000 failed to execute action: IAM bind failed` | `merchant_admin` 会话的确认用户 `users.id != iam_sub`（自注册/历史/pending） | `BindUserToOrganization(session.UserID, …)` 把本地 id 当 IAM 主体 → IAM 404 | 既有用例（`merchant_admin_confirm_role_2540_test.go`、`confirmation_session_2542_test.go`）种子了 `IAMSub`，但**从不断言 IAM 路径主体**，差异分支永不被观察 | `confirmation_session.go:533` | `executeAction` 调用点（改用解析后的 iam_sub） | 新用例 R1 修前红（bind 主体 = 本地 id）→ 修后绿 | R1 固定「本地 id ≠ iam_sub」形态 + R6 静态残留扫描 |
| 权限位写失败后回滚 unbind 也 404，留下半装配管理员 | 同上，`SetUserCustomerPermissions` 404 | `UnbindUserFromOrganization(session.UserID, …)` 同样用本地 id | #2542 只断言「unbind 被调用 + 不 purge」，不校验主体 | `confirmation_session.go:545` | 同一分支的回滚调用点 | R2 修前红（unbind 主体 = 本地 id）→ 修后绿 | 回滚 unbind 与 bind 共用同一个 `iamSubject` 变量 |
| 只在 `Confirm` 修一处，回调入口仍坏 | 用户点邮件/短信链接（IAM 回调 / SMS 回调） | `executeAction` 被三个入口共用；若有人在入口层各自拼主体就会漏 | 无「入口无关」断言 | `confirmation_session.go:252/421/615` | `executeAction`（唯一执行层） | R3 断言回调入口主体 = iam_sub | 主体解析放在 `executeAction`，三个入口零改动 |
| 排障时只知道「unbind 失败」，不知道用的是哪个主体 | 任意失败 | CRITICAL 日志只打 `user=%s`（本地 id） | 无日志内容断言 | 回滚 unbind 日志 | 日志同时打 `local=` 与 `iam=` | R1/R2 artifact 采 `[Confirm] IAM subject resolved: local=… iam=…` | IAM 写前统一打印解析结果 |
| 修复漂移成第二个 resolver | 后续再有人需要解析 iam_sub | 若在此处内联 `user.IAMSub` 回退，仓内就有第二套回退语义 | 无「单 resolver」断言 | `existing resolveIAMSub` + 新内联逻辑 | 复用 `resolveIAMSub`（D1） | R4 断言回退行为与 resolver 一致；R6 断言无本地 id 直传 | 计划锁定「单 resolver」，新增解析逻辑必须扩展该函数 |
| 历史行（`iam_sub` 为空）被新逻辑打断 | 早期账号确认 | 若强制要求 `iam_sub` 非空，历史账号无法确认 | 无空 `iam_sub` 用例 | `resolveIAMSub` 回退分支 | resolver 回退（本地 id） | R4 子例 B 修前（若实现成报错）红 → 修后绿 | R4 固化「空 iam_sub 仍成功」的兼容语义 |
| 本地写入被误改成 iam_sub | 有人把 `users.status` 或 `site_members` 也换成 iam_sub | 混淆「IAM 主体」与「本地主键」 | 无本地写入断言 | `executeAction` 的 `db.Save(&user)`、`site_members.FirstOrCreate` | 不修改（D3 冻结） | R1 断言 `users.status=active` 仍按本地 id 生效；R5 断言 `site_members` 用例仍绿 | 计划显式区分「IAM 主体」与「本地主键」 |
| 同类缺陷在第四/第五处继续复现 | 权限位写入、中转移除 unbid | 两处仍传本地 id（本单扫描发现） | 均无用例断言主体 | `permission_manage.go:137`、`transit_site_admin.go:583` | **不在本单**（另立 #3178 / #3177） | N/A（本单不修） | 邻居检查表 D6 逐条判定，禁止「只修一处」 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3176.sh r1` | `docs/evidence/3176/R1-confirm-bind-subject.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等）+ 定向用例 PASS | `R1_STATUS=200`、`R1_CODE=20000`、`R1_BIND_SUB=1`、`R1_BIND_LOCAL=0`、`R1_PERM_SUB=1`、`R1_PERM_LOCAL=0`、`R1_UNBIND=0`、`R1_SESSION_CONFIRMED=1`、`R1_USER_ACTIVE=1` | bind/权限位主体出现本地 id，或出现 unbind 调用，或会话未 confirmed → FAIL | dev |
| R2 | `bash scripts/verify-3176.sh r2` | `docs/evidence/3176/R2-rollback-unbind-subject.txt` | exit 0 + token 值相等 + 定向用例 PASS | `R2_STATUS=500`、`R2_CODE=50000`、`R2_UNBIND_SUB=1`、`R2_UNBIND_LOCAL=0`、`R2_PURGE=0`、`R2_SESSION_FAILED=1` | 回滚 unbind 主体 = 本地 id，或发生 purge，或返回 200 → FAIL | dev |
| R3 | `bash scripts/verify-3176.sh r3` | `docs/evidence/3176/R3-iam-callback-subject.txt` | exit 0 + token 值相等 + 定向用例 PASS | `R3_REDIRECT_FAILED=0`、`R3_BIND_SUB=1`、`R3_PERM_SUB=1`、`R3_SESSION_CONFIRMED=1` | 回调入口主体仍为本地 id，或重定向带 `status=failed` → FAIL | dev |
| R4 | `bash scripts/verify-3176.sh r4` | `docs/evidence/3176/R4-equal-and-empty-fallback.txt` | exit 0 + token 值相等 + 两个子例 PASS | `R4_EQUAL_STATUS=200`、`R4_EQUAL_SUBJECT_IS_EXPECTED=1`、`R4_EMPTY_STATUS=200`、`R4_EMPTY_FALLBACK_LOCAL=1` | 相等子例主体取值异常，或空 `iam_sub` 子例失败/主体为空 → FAIL | dev |
| R5 | `bash scripts/verify-3176.sh r5` | `docs/evidence/3176/R5-regression-existing-suite.txt` | exit 0 + 用例族 PASS | `R5_EXIT=0` | 既有确认流用例被新逻辑打断（非 0）→ FAIL | dev |
| R6 | `bash scripts/verify-3176.sh r6` | `docs/evidence/3176/R6-residual-scan.txt` | exit 0 + 三组命中计数相等 | `R6_BIND_HITS=0`、`R6_PERM_HITS=0`、`R6_UNBIND_HITS=0` | 任一命中 > 0（仍直传本地 id）→ FAIL | dev |
| R7 | `bash scripts/verify-3176.sh r7` | `docs/evidence/3176/R7-build-compile-smoke.txt` | exit 0 + 两条命令退出码相等 | `R7_BUILD_EXIT=0`、`R7_SMOKE_EXIT=0` | 编译或编译冒烟非 0 → FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | 定向 Go 用例（真实测试库 + httptest fake IAM，生产 handler 入口 `Confirm`） |
| R2 | backend | 同上（权限位失败注入 → 回滚分支） |
| R3 | backend | 同上（生产入口 `IAMConfirmationCallback`，证明三入口共用执行层） |
| R4 | backend | 同上（相等 / 空 `iam_sub` 两个边界子例） |
| R5 | backend | 既有用例族回归（`-run` 定向） |
| R6 | static | 源码只读扫描（`grep -F` 命中计数）；非 UI 行，不涉及 `E_UI_EVIDENCE` |
| R7 | backend | 编译 + 编译冒烟（`-run '^$'`） |

### 实现要点（供 /work 直接执行）

1. `backend/handlers/confirmation_session.go`：`executeAction` 的 `merchant.OrgID != ""` 分支内解析一次
   `iamSubject := resolveIAMSub(db, session.UserID)`，三处 IAM 写（bind / 客户权限位 / 回滚 unbind）改用该变量；
   解构日志与 CRITICAL 日志带 `local=` 与 `iam=`（D2）。**不动** `users.status` 更新与 `site_members` 写入（D3）。
2. `backend/handlers/confirm_iam_subject_3176_test.go`（新文件）：本地 fake IAM（记录 method/path/body；
   `/customer-permissions` 可注入 500；`/bind` 依 body `action` 区分 bind/unbind；`DELETE`/`purge` 计数），
   复用 `testfixtures.SetupTestDB` / `SeedTenantFK` / `UniqueIAMSub`、`installCusPermRegistry2540`、
   `services.SetIAMInternalURLForTesting`；用既有 `confirmRouter2542`（同包）挂 `Confirm` 与
   `IAMConfirmationCallback`。测试内 `fmt.Printf` 输出契约 token。
3. `scripts/verify-3176.sh`（新文件）：`source scripts/verify-lib.sh`，`verify_lib_provenance 3176` 首行、
   `verify_lib_finish 3176` 收尾；重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh`；只跑 `-run` 定向与
   `-run '^$'` 编译冒烟；测试库由环境提供（`POSTGRES_*` / `TUNELOOP_TEST_DB`），不可达即非 0（禁 skip）。
4. `docs/spec/api/api.md`：按 `## Core Update` 补一条显式声明。

## Decision Lock

| ID | 决策 | 决策者 | 理由 | 状态 |
|---|---|---|---|---|
| **D1** 复用 `resolveIAMSub`，不内联第二套回退 | Architect | 仓内已有唯一 resolver（4 个调用方）；内联 `user.IAMSub` 回退会形成两个实现，重演 #3175/#2826 的成因 | 已锁定；`iam_sub` 空的 WARN 由 resolver 承担（#3175），本单契约不依赖它 |
| **D2** 三处 IAM 写共用 `iamSubject` 变量 | Architect | bind / 权限位 / 回滚必须是同一主体，否则回滚打错对象 | 已锁定：禁止各取各的 id |
| **D3** 本地写入与响应仍用本地 id | Architect | `docs/spec/api/api.md` 已冻结响应形状；本地表主键是 `users.id` | 已锁定：R1/R5 断言 |
| **D4** `site_manager`/`site_staff` 分支不动 | Architect | 无 IAM 调用，引入解析只会多一次查库 | 已锁定 |
| **D5** 无 schema/迁移/端点变更 | Architect | 缺陷是「取错 id」，不涉及数据模型 | 已锁定：Files 无 migration 路径 |
| **D6** 只修 `executeAction`，#3177/#3178/#3175 不动 | Architect | 逐个 Issue 独立验收面；同轮混修会让证据无法归因 | 已锁定：`## Out of Scope` 指向具体 Issue 号 |
| **D7** R6 为 `static` 源码扫描（非 UI 行） | Architect | 扫描对象是 Go 调用式，不是界面控件；不涉及 `E_UI_EVIDENCE` | 已锁定：无需 Owner 静态豁免 |
| **D8** 合并顺序：无前置，与 #3175 互不阻塞 | Architect | 不同文件（`confirmation_session.go` vs `site_member_common.go`/`merchant_member.go`）；`resolveIAMSub` 已存在于 `develop` | 已锁定：见 `## Dependencies` |

## Out of Scope

- **网点/商户 AddMember**（`site_member_common.go`、`merchant_member.go`）→ #3175（`status:accepted`）。
- **`PUT /api/admin/users/:id/permissions` 客户权限位主体**（`permission_manage.go:137`）→ 已另立 **#3178**。
- **中转网点移除成员 unbind 主体**（`transit_site_admin.go:583`，注释声称同口径但未实现）→ 已另立 **#3177**。
- **失败文案分类**：`IAM bind failed` → `500/50000` 的既有出口不变（api.md 已冻结）；把 IAM 404 与真故障分流属独立改进。
- **`iam_sub` 为空的历史行回填**：本单只保证不回归（D1 回退），不做数据修复。
- **`executeAction` 的用户查询租户作用域**（`db.Where("id = ?", session.UserID)` 未带 `tenant_id`）：`session.UserID`
  已在 `POST /api/confirmation-sessions` 入口按租户校验，本单不改该查询（改动会扩大验收面与风险）。
- **前端**：PC/移动端零改动。
- **预生产/生产真实验证**：需要真实 `users.id != iam_sub` 账号执行确认，属部署侧，由 `/review` 通过后按需另立
  `waitForConfirm` 跟踪单，不写入本单矩阵。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §「`merchant_admin` 动作的执行语义」只描述 bind/customer-permissions/unbind 的顺序与失败语义，未声明 IAM 主体取值 | 在该段追加一条：**确认流执行 `merchant_admin` 动作时，IAM 主体一律取 `users.iam_sub`**（本地 `users.id` ≠ `iam_sub` 的自注册/pending/历史账号不得把本地 id 传给 beaconiam；`iam_sub` 缺失时回退本地 id）；同时声明 `users.status`、`site_members` 等**本地写入仍用本地 id** | 该取值是接口的隐含前提（写错表现为 500「IAM bind failed」且回滚也 404），不写进契约会导致下一个调用点重复踩坑（本单正是邻居检查漏项，#3177/#3178 是同批残留） |

## Files（变更文件清单）

- `backend/handlers/confirmation_session.go`
- `backend/handlers/confirm_iam_subject_3176_test.go`
- `scripts/verify-3176.sh`
- `docs/spec/api/api.md`
- `docs/evidence/3176/plan.md`
- `docs/evidence/3176/evidence.json`
- `docs/evidence/3176/pre-ready-3176.json`
- `docs/evidence/3176/R1-confirm-bind-subject.txt`
- `docs/evidence/3176/R2-rollback-unbind-subject.txt`
- `docs/evidence/3176/R3-iam-callback-subject.txt`
- `docs/evidence/3176/R4-equal-and-empty-fallback.txt`
- `docs/evidence/3176/R5-regression-existing-suite.txt`
- `docs/evidence/3176/R6-residual-scan.txt`
- `docs/evidence/3176/R7-build-compile-smoke.txt`

## 既有断言翻转清单（语义变更强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| —（无） | — | — | 本单**不翻转**任何既有断言的期望值。既有确认流用例（`merchant_admin_confirm_role_2540_test.go:26`、`confirmation_session_2542_test.go:237/271/320/363`、`confirmation_session_confirm_2576_test.go:181/316`、`confirmation_session_reject_2575_test.go:133/244`、`confirmation_session_test.go:242`）种子用户的 `IAMSub` 非空，修复后 IAM 路径主体由本地 id 变为 `iam_sub`，但这些用例**只断言角色/位图/调用计数/状态码**，不校验路径主体 → 期望值不变（R5 证明）。若 R5 暴露「顺带断言 IAM 请求主体」的既有用例，必须在 Work Summary 逐条列出并补期望（禁止放松为不校验）。`bind_error_2604_test.go:97` 的 `IAMSub: userID` 属相等形态，语义不变。 |

### Workload

- Size: M
- Basis: 3 个实现/测试/脚本文件（1 个 handler + 1 个新测试文件 + 1 个证据 runner）+ 1 份接口文档显式声明 + 7 条证据行；
  无 migration、无 schema/API 契约变更；既有断言翻转 0 处；无外部依赖
- Confidence: high

## Dependencies

none

## Input Truth & Tool Preflight

- **代码基线**：本计划基于 `origin/develop` 的 `backend/handlers/confirmation_session.go`（`executeAction` 位于 506 行起，
  三处 IAM 写在 533/538/545）。`/work` 开工前用 `scripts/plan-source.sh --issue 3176 --fresh` 复核计划一致性。
- **测试库**：确认流用例走 `testfixtures.SetupTestDB`（Postgres，`TUNELOOP_TEST_DB` 白名单 `tuneloop_test*`）。
  库不可达时 `go test` 必须非 0（禁 skip）。
- **fake IAM**：`services.SetIAMInternalURLForTesting` 是既有注入点（#2540/#2542 已用）；`IAM_SECRET` / `IAM_NAMESPACE`
  由 `t.Setenv` 提供。
- **不跑全量**：R7 只做 `go build ./...` + `go test ./... -run '^$'` 编译冒烟；全量由父/批次 gate 承担（本单无 Parent，
  不声明 `Gate Scope`）。

*Model: DeepSeek V4.1 Flash 1017*

