## Accepted Plan (Rev 1)

Issue: #3177 — [Follow-up of #3176] 中转网点移除成员 unbind 以本地 users.id 作 IAM 主体（注释声称同口径但未实现）
Checks-Index: v1
Tags: bug, code:go

> selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go" --files "backend/handlers/transit_site_admin.go,backend/handlers/iam_sub_unbind_3177_test.go,scripts/verify-3177.sh,docs/spec/api/api.md" --list`
> 返回 `light-heavy`、`verification-matrix`、`plan-completeness`、`frontend-diag`、`enum-validation`；
> `WARN:CHECK_CAP dropped=...silent-error-check.md...`（cap=5）→ 内联最小步骤：本单**保留** best-effort
> 失败语义（`#1935` 冻结口径，不因 unbind 失败拒绝删本地行），只把「静默」改为「带双 id 的 WARN 日志」，
> 见 D3/D4 与 Decision Lock D3；无新增硬编码业务枚举（`enum-validation` 覆盖：本单不新增字符串字面量状态值）。
> `frontend-diag` 命中但本单无前端改动（无 JS runtime error 关键词、无 `frontend-*/src` 文件）→
> 记录 `SKIP:CHECK_NOT_SELECTED frontend-diag` 之后不适用面；迁移/核心文档模块未被 selector 选中 →
> 按「零 schema 变更 + `## Core Update` 逐行核对」内联执行。

## 现状核对（Analyze 只读扫描 origin/develop 5daef4c57）

| 能力 | 现状 | 位置 |
|---|---|---|
| 中转成员移除入口 | `DELETE` 路由挂 `RemoveTransitSiteMember`，路径参数名 `:user_id` | `backend/main.go:712` |
| 移除实现（缺陷点） | unbind 第二实参 = **本地** `member.UserID`；失败只 `log.Printf` 后继续删本地行（best-effort） | `backend/handlers/transit_site_admin.go:563-593`（unbind 在 `:583`） |
| 同文件改角色（已正确） | `iamSub := resolveIAMSub(db, member.UserID)`，并用它做 role-update 与模板分配 | `backend/handlers/transit_site_admin.go:526-539` |
| 注释矛盾 | `:526` 注释自称「IAM 主体取 users.iam_sub（与 RemoveTransitSiteMember 同口径）」——移除侧实际未解析 | `backend/handlers/transit_site_admin.go:526-527` |
| 解析助手（单一权威） | `resolveIAMSub(db *gorm.DB, localUserID string) string`：按 `users.id` 查 `iam_sub`，查不到**回退本地 id**（无日志） | `backend/handlers/member_invite_2114.go:89-95` |
| 已正确使用助手的同类路径 | 网点移除 `site_member.go:373`、商户移除 `merchant_member.go:774`、中转改角色 `transit_site_admin.go:528`、P1 成员校验 `site_member_common.go:337` | 4 处 |
| 接口文档的既有断言 | 「`IAM 主体 = users.iam_sub`（与 `DELETE` 同口径）」——文档声称 DELETE 已同口径，但 DELETE 的 IAM 主体取值**从未在文档中单列** | `docs/spec/api/api.md:509` |
| 删除语义文档 | 「网点移除成员：IAM `BindUser action=unbind`（单 relation）」，未声明主体取值与失败语义 | `docs/spec/api/api.md:633` |
| unbind 客户端契约 | IAM 组织关系端点 `organizations/{org}/users/{user}/bind`（HTTP 方法 PUT，body `{action:"unbind", operator_id}`）；404 → `user or organization not found` | `backend/services/iam_client.go:2196-2216` |
| 既有测试夹具 | 既有中转用例种子用户 `ID == IAMSub`（`SeedUserFK` 写 `IAMSub: userID`），因此既有断言对「本地 id ≠ iam_sub」形态零覆盖 | `backend/handlers/testfixtures/seed.go:57`、`transit_site_admin_2552_test.go:423-426` |

**缺陷闭环**：本地 id ≠ `iam_sub`（自注册 / 历史 / pending 账号）时，unbind 打到
`/api/v1/organizations/{org}/users/{local_id}/bind` → IAM 404 → 该错误被 best-effort 分支吞掉并只打日志，
本地 `site_members` 行照常删除 ⇒ **IAM 侧组织关系残留**：账号仍持有中转网点 JWT 角色（越权面），
且成员列表已看不到该行，无法再通过界面重新解绑。

## 变更设计（实现前锁定）

### D1 复用既有 `resolveIAMSub`，不新增第二个 resolver

Issue 建议 `iamSub := resolveIAMSub(db, member.UserID)`。仓内该助手已是唯一权威（4 个调用方，#2114/#2815 沉淀），
本单**不新增**助手、不修改其签名、不改其回退语义（`iam_sub` 为空 → 回退本地 id，保持 #3175 已合入形态）。

### D2 unbind 主体改用解析结果；本地删除条件不变

```go
if site.OrgID != "" && member.UserID != "" {
    iamClient := services.NewIAMClient()
    memberToken := services.ExtractUserToken(c)
    operatorID := middleware.GetUserID(c.Request.Context())
    // #3177：IAM 主体取 users.iam_sub（与同文件改角色同口径）。
    // 本地 id ≠ iam_sub 时旧实现把本地 UUID 当 IAM 主体 → IAM 404 → 静默残留组织关系。
    iamSubject := resolveIAMSub(db, member.UserID)
    log.Printf("[RemoveTransitSiteMember] IAM unbind: local=%s iam=%s org=%s", member.UserID, iamSubject, site.OrgID)
    if err := iamClient.UnbindUserFromOrganizationWithToken(memberToken, iamSubject, site.OrgID, operatorID); err != nil {
        log.Printf("[RemoveTransitSiteMember] IAM UnbindUser failed: local=%s iam=%s org=%s: %v", member.UserID, iamSubject, site.OrgID, err)
    }
}

if err := db.Where("user_id = ? AND site_id = ?", userID, siteID).Delete(&models.SiteMember{}).Error; err != nil { ... }
```

- **本地删除条件**仍为「路径参数 `user_id` + 站点归属 `site_id`」（#1935 Bug2 跨站防护不变），删除的是本地 id 行；
- 响应契约零变化：成功 `200` + `code=20000` + `message=removed`；`site`/`member` 不存在仍分别 `404/40400`；
- 函数注释同步：把「unbind 失败按 site_member.go 同构策略 log 后继续」补上「主体 = `users.iam_sub`」。

### D3 best-effort 语义保持不变（不改成失败即 500）

`#1935` 与本函数注释冻结的口径是「unbind 失败不阻塞本地成员移除」；`site_member.go:373` 与
`merchant_member.go:774` 的「失败即 500」是不同端点的口径，本单**不统一**（会造成中转移除的行为回归）。
本单只把「静默」改为「可排障」：成功与失败两条日志都带 `local=` 与 `iam=` 两个 id。

### D4 失败/异常分支判定

| 触发状态 | 行为 |
|---|---|
| `users` 行存在且 `iam_sub` 非空 | unbind 主体 = `iam_sub`（本单核心） |
| `users.iam_sub` 为空或 `users` 行缺失 | `resolveIAMSub` 回退本地 id → 行为与修前一致；日志留下 `local==iam` 便于识别历史行（不新增 404 分支、不回填数据） |
| IAM unbind 返回 404 / 5xx / 网络错误 | 打 WARN（含双 id）后继续删本地行，响应仍 `200/20000`（best-effort 保持） |
| `site.OrgID` 为空或 `member.UserID` 为空 | 跳过 IAM 调用（既有分支条件不变） |
| `site` 不是 `type=transit` / 成员不属于该站 | 保持 `404/40400`（#1935 Bug2 不变） |

### D5 全仓同类调用点扫描（Issue「邻居检查第 5 处」）

判定式：`UnbindUserFromOrganizationWithToken(` / `UnbindUserFromOrganization(` 的 user 实参不得是未解析的本地 `users.id`。

| 调用点 | 实参 | 判定 |
|---|---|---|
| `backend/handlers/transit_site_admin.go:583` | `member.UserID`（本地） | **本单修复** → `iamSubject` |
| `backend/handlers/site_member.go:373` | `iamSub` | 正确 |
| `backend/handlers/merchant_member.go:774` | `iamSub` | 正确 |
| `backend/handlers/platform_staff.go:271` | `user.IAMSub` | 正确 |
| `backend/handlers/confirmation_session.go:545` | `session.UserID`（本地） | **同类缺陷，本单不改** → 已另立 #3176 |
| `backend/handlers/merchant.go:1034`、`user_staff.go:621/813/852/880/955/1074/1616/2469`、`services/bulk_import_accounts.go:324/340`、`services/transit_site_org_backfill.go:252` | `IAMSub` / `iamResp.UserID` / `sub`（IAM 返回值） | 正确 |

扫描证据：`git grep -n "UnbindUserFromOrganizationWithToken(\|UnbindUserFromOrganization(" origin/develop -- backend/`（共 20 条命中，1 处本单修复 + 1 处 #3176）。

### D6 无 schema / 无迁移 / 无端点变更

不改表、不迁移、不新增/改路由；`docs/spec/api/api.md` 只补一条既有隐含口径的**显式声明**（见 `## Core Update`）。

### D7 测试夹具复用（不新造第二套 fake IAM）

复用 `backend/handlers/transit_site_admin_2552_test.go` 的 `transitIAMRecorder` / `installTransitIAM` /
`transitActorRouter2552` / `doTransitJSON2552` / `seedTransitSite2552`（同包 `handlers`，已在仓库跟踪）。
唯一增量：给 `transitIAMRecorder` 增加 `unbindStatus int` 字段（默认 `0` = 现状 200），仅当非 0 时让
`action=unbind` 返回该状态码——用于 R2 的「IAM 失败仍删本地行」best-effort 覆盖；默认值不改变任何既有用例行为。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 unbind 主体 = `users.iam_sub`（本地 id ≠ iam_sub）+ 本地行删除 | `backend/handlers/transit_site_admin.go`、`backend/handlers/iam_sub_unbind_3177_test.go` | `bash scripts/verify-3177.sh r1` | 定向用例 `TestRemoveTransitMemberUnbind3177UsesIAMSub`：`users.ID=localUUID`、`users.IAMSub=iamUUID`、`site_members.user_id=localUUID` | backend | `200/20000`；fake IAM 记录的 unbind 路径 user 段 = `iamUUID`（命中 1）；`localUUID` 作为 unbind 主体命中 0；`site_members` 该 (site, local) 行数 = 0；日志同时含 `local=` 与 `iam=` | `bash scripts/verify-3177.sh r1` 产出 `docs/evidence/3177/R1-unbind-iam-sub.txt` |
| R2 best-effort：IAM unbind 失败仍删本地行且留双 id 日志 | `backend/handlers/transit_site_admin.go`、`backend/handlers/iam_sub_unbind_3177_test.go` | `bash scripts/verify-3177.sh r2` | 定向用例 `TestRemoveTransitMemberUnbind3177BestEffort`：fake IAM 对 `action=unbind` 返回 `404 user or organization not found` | backend | 响应仍 `200/20000`；未重试、恰好 1 次 unbind 尝试；本地行数 = 0；日志含 `UnbindUser failed` 且同时含 `local=`/`iam=` | `bash scripts/verify-3177.sh r2` 产出 `docs/evidence/3177/R2-best-effort.txt` |
| R3 回归：同文件改角色与既有移除语义不变 | `backend/handlers/transit_site_admin.go`、`backend/handlers/transit_site_admin_2552_test.go`、`backend/handlers/transit_site_admin_test.go` | `bash scripts/verify-3177.sh r3` | 既有用例族 `-run '^(TestTransitSiteMemberIAMSync\|TestTransitMemberOrgPaths2552_RoleAndUnbind\|TestTransitSiteMemberRoleTemplateErrorReported)$'`（3 例） | backend | 退出码 0；3 例全 PASS；改角色仍走 `organizations/{site.OrgID}/users/{iamSub}/role`；跨站移除仍 `404` 且行保留 | `bash scripts/verify-3177.sh r3` 产出 `docs/evidence/3177/R3-regression.txt` |
| R4 残留扫描：移除路径不再直传本地 id | `backend/handlers/transit_site_admin.go`、`scripts/verify-3177.sh` | `bash scripts/verify-3177.sh r4` | 只读源码扫描（同一文件内） | backend | `UnbindUserFromOrganizationWithToken(memberToken, member.UserID` 命中 0；`UnbindUserFromOrganizationWithToken(memberToken, iamSubject` 命中 1；`iamSubject := resolveIAMSub(db, member.UserID)` 命中 1 | `bash scripts/verify-3177.sh r4` 产出 `docs/evidence/3177/R4-residual-scan.txt` |
| R5 编译 + 编译冒烟 | `backend/handlers/iam_sub_unbind_3177_test.go` | `bash scripts/verify-3177.sh r5` | `cd backend` 内全包构建 + 全包空跑编译冒烟（用例筛选串 `-run '^$'`，由 runner 内部执行） | backend | 两条命令退出码均为 0 | `bash scripts/verify-3177.sh r5` 产出 `docs/evidence/3177/R5-build-compile-smoke.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | tenant + `seedTransitSite2552`（`sites.org_id` ≠ 租户）+ 成员用户 `{ID: localUUID, IAMSub: iamUUID, Status: active, TenantID: tenant, OrgID: site.OrgID}` + `site_members{site_id, user_id: localUUID}`；fake IAM 记录组织关系端点 `organizations/{org}/users/{user}/bind` 的 org/user 段与 body.action | `DELETE /api/admin/transit-sites/:id/members/:user_id`（`RemoveTransitSiteMember`） | `docs/evidence/3177/R1-unbind-iam-sub.txt` |
| R2 | 同 R1 夹具，但 `transitIAMRecorder.unbindStatus=404` | 同 R1 入口 | `docs/evidence/3177/R2-best-effort.txt` |
| R3 | 既有夹具（`setup1935Test` / `transitIAMRecorder`，种子用户 `ID == IAMSub`） | 既有 `PUT` 改角色 / `DELETE` 移除 / 模板失败入口 | `docs/evidence/3177/R3-regression.txt` |
| R4 | 修后工作树 `backend/handlers/transit_site_admin.go` | 源码扫描（无运行时入口） | `docs/evidence/3177/R4-residual-scan.txt` |
| R5 | 修后工作树 `backend` 模块（含新测试文件） | `go build ./...` + `go test ./... -run '^$' -count=1` | `docs/evidence/3177/R5-build-compile-smoke.txt` |

### Assertions

- R1：`REMOVE_STATUS=200`、`REMOVE_CODE=20000`、`UNBIND_SUB_HITS=1`、`UNBIND_LOCAL_HITS=0`、
  `LOCAL_ROWS_AFTER=0`、`LOG_LOCAL=1`、`LOG_IAM=1`。负例：unbind 主体里出现本地 id（`UNBIND_LOCAL_HITS`
  非 0）、或 `site_members` 仍残留该行、或日志缺少任一 id → 本行判红。
- R2：`BESTEFFORT_STATUS=200`、`BESTEFFORT_CODE=20000`、`BESTEFFORT_UNBIND_ATTEMPTS=1`、
  `BESTEFFORT_ROWS_AFTER=0`、`BESTEFFORT_FAIL_LOGGED=1`。负例：IAM 404 被升级为 `5xx`（阻塞移除）、
  或本地行未删除、或失败日志缺双 id → 判红。
- R3：`REG_ROLE_EXIT=0`、`REG_ROLE_PASS=3`。负例：改角色/移除契约被本单改变（任一用例 FAIL 或计数 < 3）→ 判红。
- R4：`RESIDUAL_LOCAL_UNBIND=0`、`UNBIND_USE_SUBJECT=1`、`RESOLVER_CALL=1`。负例：残留直传本地 id
  （`RESIDUAL_LOCAL_UNBIND` > 0）或未调用 `resolveIAMSub`（`RESOLVER_CALL` ≠ 1）→ 判红。
- R5：`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`。负例：任一非 0 → 判红（禁 skip 充 PASS）。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行
  `RESULT: PASS`（`verify_lib_finish` 对账）；artifact 内不得出现 `RESULT: FAIL` / `MISMATCH`
  未被 `check` 计数的情形；不得出现 `FULL_SUITE_EXIT=`。

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | 定向 Go 用例（真实测试库 + httptest fake IAM，生产 handler 路由入口） |
| R2 | backend | 同上，失败路径（IAM 404） |
| R3 | backend | 既有用例族回归（3 例） |
| R4 | static | Go 源码只读扫描（命中计数），非 UI 行，无需 Owner 静态豁免 |
| R5 | backend | 编译 + 编译冒烟（`-run '^$'`） |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3177.sh r1` | `docs/evidence/3177/R1-unbind-iam-sub.txt` | exit 0 + `verify_lib_finish` 对账 + 定向用例 PASS + token 值相等：`REMOVE_STATUS=200` `REMOVE_CODE=20000` `UNBIND_SUB_HITS=1` `UNBIND_LOCAL_HITS=0` `LOCAL_ROWS_AFTER=0` `LOG_LOCAL=1` `LOG_IAM=1` | 移除成功且 unbind 主体=iam_sub、本地行已删、双 id 日志 | unbind 主体育为本地 id、或本地行残留、或日志缺 id → 本行 FAIL | dev |
| R2 | `bash scripts/verify-3177.sh r2` | `docs/evidence/3177/R2-best-effort.txt` | exit 0 + 对账 + token 值相等：`BESTEFFORT_STATUS=200` `BESTEFFORT_CODE=20000` `BESTEFFORT_UNBIND_ATTEMPTS=1` `BESTEFFORT_ROWS_AFTER=0` `BESTEFFORT_FAIL_LOGGED=1` | IAM unbind 404 时移除仍成功、本地行已删、失败日志含双 id | 404 被升级为阻塞错误、或未删本地行、或无失败日志 → FAIL | dev |
| R3 | `bash scripts/verify-3177.sh r3` | `docs/evidence/3177/R3-regression.txt` | exit 0 + 对账 + token 值相等：`REG_ROLE_EXIT=0` `REG_ROLE_PASS=3` | 改角色与既有移除语义零变化（3 例 PASS） | 任一既有用例 FAIL 或通过数 < 3 → FAIL | dev |
| R4 | `bash scripts/verify-3177.sh r4` | `docs/evidence/3177/R4-residual-scan.txt` | exit 0 + 对账 + token 值相等：`RESIDUAL_LOCAL_UNBIND=0` `UNBIND_USE_SUBJECT=1` `RESOLVER_CALL=1` | 移除路径只以 iamSubject 调用 unbind | 文件内仍有 `member.UserID` 作为 unbind 主体 → FAIL | dev |
| R5 | `bash scripts/verify-3177.sh r5` | `docs/evidence/3177/R5-build-compile-smoke.txt` | exit 0 + 对账 + token 值相等：`BUILD_EXIT=0` `COMPILE_SMOKE_EXIT=0` | 构建与编译冒烟均通过 | 任一非 0 → FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3177/R1-unbind-iam-sub.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3177/R2-best-effort.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3177/R3-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3177/R4-residual-scan.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3177/R5-build-compile-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 中转网点移除成员后，该账号仍能用中转网点角色访问 | 成员 `users.id != iam_sub`（自注册/pending/历史账号）被 `DELETE /api/admin/transit-sites/:id/members/:user_id` 移除 | unbind 把本地 `users.id` 当 IAM 主体 → IAM 404 `user or organization not found` | 既有中转用例种子用户 `ID == IAMSub`（`testfixtures.SeedUserFK`），差异分支永不进入 | `transit_site_admin.go:583` | handler 调用点（改用 `resolveIAMSub` 结果） | R1 修前红（unbind 主体 = 本地 id）→ 修后绿 | 新用例固定「本地 id ≠ iam_sub」形态 |
| 静默脏数据：本地已移除、IAM 仍有关系 | 同上，且 unbind 失败被 best-effort 吞掉（只有一行日志且不含 iam 主体） | 日志只打本地 id，无法判断「主体是否解析失败」还是「IAM 真故障」 | 无「双 id 日志」断言 | 所有 IAM 写调用点 | 调用点日志 + 失败日志 | R1/R2 断言 `local=`/`iam=` 同时出现 | 每次 IAM 写前打印 `local=` 与 `iam=`（与 #3175 同口径） |
| 越权面无法自愈：成员列表已看不到该行，无法重新解绑 | 同上 | 本地行删除不可逆，IAM 残留无界面入口清理 | 无 | — | 本单仅修复根因；已残留数据需运维侧对账（Out of Scope） | N/A（历史数据不在本单） | 修复后不再产生新的残留；历史残留另立对账单 |
| 注释与实现不一致，误导后续维护者 | 阅读 `transit_site_admin.go:526` 注释「与 RemoveTransitSiteMember 同口径」 | 改角色已迁到 `iam_sub`，移除未同步迁移，注释先行 | 无注释/实现一致性的机械校验 | `transit_site_admin.go:526-527` | 注释 + 实现同提交对齐 | R1/R4 覆盖实现；注释在 diff 内核对 | 同文件同语义的注释与实现必须同提交；邻居检查逐条判定 |
| 「同源缺口」被多次修复仍漏 | #2815 → #2826 → #3175 → #3176 → #3177 | 修复按「发现一处改一处」，缺少调用点全集清单 | 每个单只覆盖自己入口 | 见 D5 表（20 条 unbind 命中） | D5 表格化为唯一清单 | R4 以源码扫描锁定本文件残留=0 | 计划必须带调用点全集判定表；新增调用点回填该表 |
| 移除操作被误改为「IAM 失败即 500」，破坏既有体验 | 有人把 `site_member.go` 的口径套到中转 | 三个端点失败语义不同（中转/网点/商户） | 既有用例只覆盖成功路径与跨站 404 | `site_member.go:373`、`merchant_member.go:774` vs `transit_site_admin.go:583` | 保持 best-effort（D3） | R2 断言 404 时仍 `200/20000` 且删行 | 计划显式锁定失败语义，禁「顺手统一」 |
| `iam_sub` 为空的历史行回退后仍失败，被误判为回归 | 历史行（`iam_sub` 空）被移除 | `resolveIAMSub` 回退本地 id（既有语义） | 无回退用例 | 4 个助手调用方 | 解析助手（不改） | R1/R2 只断言有 `iam_sub` 的主路径；回退由日志暴露 | 回退路径必须留 `local==iam` 日志；数据回填另立 |
| 新测试与既有 fake IAM 重复，导致双份响应语义漂移 | 新增测试自行实现 fake IAM | 未复用 `transitIAMRecorder` | — | `transit_site_admin_2552_test.go:52-240` | 复用 recorder + 仅加 `unbindStatus` | R2/R3 共用同一 recorder（默认 0 不改变既有断言） | Decision Lock D7 锁定「单 fake」；新增能力以可选字段扩展 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|---|---|---|
| unbind 调用点全集 | `git grep -n "UnbindUserFromOrganizationWithToken(\|UnbindUserFromOrganization(" origin/develop -- backend/` | 20 条命中，逐条判定见 D5（1 处本单修复、1 处 #3176、其余正确） |
| 解析助手定义 | `backend/handlers/member_invite_2114.go:89-95` @ `origin/develop` 5daef4c57 | 签名 `func(db *gorm.DB, localUserID string) string`；4 个调用方；回退本地 id 且无日志 |
| 端点注册 | `backend/main.go:706-713` | `bash scripts/api-endpoint-check.sh --check` → `OK=3 UNKNOWN=0 TOTAL=3`（`/api/admin/transit-sites/:id/members` 与 `/api/admin/transit-sites/:id/members/:user_id` 两条路径的 DELETE、PUT、GET 方法） |
| IAM 客户端路径契约 | `backend/services/iam_client.go:2196-2216` | IAM 组织关系端点 `organizations/{org}/users/{user}/bind`（HTTP 方法 PUT）+ `{action:"unbind"}`；404 映射为 `user or organization not found` |
| 失败语义冻结口径 | `backend/handlers/transit_site_admin.go:560-562` 注释、`#1935` 审计结论 | unbind 失败只记录、继续删本地行；本单不改 |
| 测试夹具 | `backend/handlers/testfixtures/seed.go:51-65`、`backend/handlers/transit_site_admin_2552_test.go:52-297`、`backend/handlers/main_test.go:1-40` | fake IAM 走 `httptest` + `SetIAMInternalURLForTesting`；测试库由 `TUNELOOP_TEST_DB`（`^tuneloop_test(_[a-z0-9_]+)?$`）提供；`SeedUserFK` 写 `IAMSub == ID` |
| 现状夹具盲区 | `backend/handlers/transit_site_admin_2552_test.go:423-426` | 既有 role/unbind 断言按 `call.User == userID` 过滤，且夹具 `IAMSub == ID` → 修后等价，**无需翻转** |

**差异核对与损坏输入拒绝**

- 既有用例期望值全部保持（种子用户 `ID == IAMSub`，解析结果与旧实参等价）；本单只新增「本地 id ≠ iam_sub」形态。
- 若目标 `users` 行不存在（历史脏数据）→ `resolveIAMSub` 回退本地 id，unbind 仍可能 404，但被 best-effort 捕获并留双 id 日志；不新增 404 分支、不静默。
- 若 `users.iam_sub` 为空字符串 → 同上（回退），不视为「本单回归」；数据回填不在本单（D6）。
- 证据产物只写 `docs/evidence/3177/`；`tmp/` 仅运行期中转，不作证据。

**Tool preflight（盲区）**

- 盲区 1：`contract-tokens.sh` / `verify_lib_finish` 只校验 token 文本与取值，不校验业务语义 → 语义由 Go 用例承担。
- 盲区 2：`go test ./handlers` 依赖环境提供的测试库；不可达即非 0（禁 skip 充 PASS）。
- 盲区 3：R4 的 `grep` 按调用式文本匹配；若后续把实参改名（非 `iamSubject`），扫描需同步（脚本内已按「同文件 + 两条调用式」精确限定，避免误伤改角色路径）。
- 盲区 4：fake IAM 只模拟 beaconiam 的 `bind/unbind/role`、`role-templates`、组织列表；不模拟真实 IAM 的排队/超时语义，断言仅基于 fake 响应。
- 盲区 5：本单不验证「历史残留关系清理」（需真实 IAM 对账），见 Out of Scope。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 复用既有 `resolveIAMSub`（不新增 resolver、不改其回退语义） | Architect（本计划） | 仓内单一解析助手 + 4 个调用方（#2114/#2815/#3175）；新增第二 resolver 会造成双口径漂移 | 已锁定：R1/R4 只测既有助手；新增第二 resolver → 计划作废 |
| **D2** 修复面 = unbind 主体（1 个调用点），本地删除条件与响应契约零变化 | Architect | 缺陷只取错主体；本地条件含站点归属（#1935 Bug2）与响应码已被既有用例与前端消费 | 已锁定：R1/R3 断言响应与删除行为 |
| **D3** 保留 best-effort（IAM 失败不阻塞移除），只加双 id 日志 | Architect | #1935 与本函数注释冻结；改成 500 会造成中转移除行为回归 | 已锁定：R2 断言 404 时仍 `200/20000` 且删行 |
| **D4** 不改 `users.iam_sub` 为空的历史行数据，不回填 | Architect | 缺陷是「取错 id」，非数据模型；回填需运维授权（红线：禁止自行改库） | 已锁定：Files 无 migration；回退路径由日志暴露 |
| **D5** `confirmation_session.go:545` 同类缺陷**不在本单**（已另立 #3176） | Architect | 不同流程（服务身份 bind + 权限位 + 回滚），需独立验收面 | 已锁定：`## Out of Scope` 指向 #3176 |
| **D6** 失败语义口径为 `historical_baseline`（中转移除 = best-effort，不统一到网点/商户的 500） | Architect | 三个端点历史语义不同，本单只改主体取值 | 已锁定：R2 与 R3 分别锁定「保持」与「不回退」 |
| **D7** 单 fake IAM：复用 `transitIAMRecorder`，新增可选字段 `unbindStatus`（默认 0 = 现状） | Architect | 新增第二套 fake 会造成响应语义漂移；默认值不改变既有用例 | 已锁定：R2 依赖该字段；若评审要求「不改既有测试文件」→ 计划需新 revision |
| **D8** `WARN:CHECK_CAP` 丢弃 `silent-error-check` 的内联替代：本单保留 best-effort 但必须带双 id WARN 日志（不得新增静默吞错） | Architect | selector 上限 5，模块未选中；红线是「外部 API 失败静默返回 200」的**未记录**形态，本单把日志补全并断言 | 已锁定：R1/R2 的 `LOG_*`、`BESTEFFORT_FAIL_LOGGED` 断言 |

## Out of Scope

- **商户管理员确认流** `backend/handlers/confirmation_session.go:545`（`executeAction` 回滚 unbind 用本地 `session.UserID`）→ 同类缺陷，已另立 **#3176**，本单不修改该文件。
- **历史残留关系的对账/清理**（已产生的 IAM 残留 `user_org_relations`）→ 需运维侧按 IAM 权威做一次性对账，属部署/运维动作，不写入本单矩阵。
- **失败语义统一**：不把中转移除改成「IAM 失败即 500」；也不反向修改网点/商户移除（`site_member.go:373`、`merchant_member.go:774`）。
- **`resolveIAMSub` 增强**（如为空时返回 error 或加 WARN 日志）：属 #3175 的计划范围，本单不重复改动，避免两个 Issue 改同一函数造成 rebase 冲突。
- **数据回填**：不给 `iam_sub` 为空的历史 `users` 行补值（红线：禁止自行改库）。
- **前端**：PC/移动端零改动（移除端点响应不变）。
- **预生产真机/接口复测**：需要真实中转网点成员与发布动作，属部署侧；由 `/review` 通过后按 `scripts/ops-followup.sh` 生成 `waitForConfirm` 跟踪单，不写入本单矩阵。

## Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §「中转网点成员改角色（#2815）」（`:503-511`）只对 **PUT 改角色**声明 `IAM 主体 = users.iam_sub`，并在括号里断言「与 `DELETE` 同口径」；§「删除语义（D4）」（`:633`）只写「网点移除成员：IAM `BindUser action=unbind`（单 relation）」，两处都未单列中转移除的**主体取值**与**失败语义** | 在「中转网点成员改角色」小节后新增 `DELETE /api/admin/transit-sites/:id/members/:user_id` 的条目：**IAM 主体 = `users.iam_sub`**（本地 `users.id` ≠ `iam_sub` 的自注册/pending/历史账号不得把本地 id 传给 beaconiam unbind；`iam_sub` 缺失时回退本地 id 并留 `local==iam` 日志）；**best-effort**：unbind 失败（含 404）只记带 `local`/`iam` 的 WARN，**不阻塞**本地 `site_members` 删除，响应仍 `200/20000`；本地删除条件仍为「路径参数 `user_id` + 站点归属」 | 该取值是删除接口的隐含前提，文档当前只在改角色段落以括号断言，导致实现（本单缺陷）与注释互相「引用对方」而无单列契约；写清后才能防止下一个调用点重复踩坑（#3176/#3177 正是邻居检查漏项） |

## Files（变更文件清单）

- `backend/handlers/transit_site_admin.go`
- `backend/handlers/iam_sub_unbind_3177_test.go`
- `backend/handlers/transit_site_admin_2552_test.go`
- `backend/handlers/transit_site_admin_test.go`
- `scripts/verify-3177.sh`
- `docs/spec/api/api.md`
- `docs/evidence/3177/plan.md`
- `docs/evidence/3177/evidence.json`
- `docs/evidence/3177/pre-ready-3177.json`
- `docs/evidence/3177/R1-unbind-iam-sub.txt`
- `docs/evidence/3177/R2-best-effort.txt`
- `docs/evidence/3177/R3-regression.txt`
- `docs/evidence/3177/R4-residual-scan.txt`
- `docs/evidence/3177/R5-build-compile-smoke.txt`

## 既有断言翻转清单（语义变更强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| —（无） | — | — | 本单不改变任何既有断言的期望值：既有中转用例的种子用户 `ID == IAMSub`（`transit_site_admin_2552_test.go:423-426`、`transit_site_admin_test.go` 经 `testfixtures.SeedUserFK` 写入 `IAMSub: userID`），`resolveIAMSub` 解析结果与旧实参等价；`TestTransitMemberOrgPaths2552_RoleAndUnbind` 的 `call.User` 过滤值不变；响应码/文案/删除条件全部保持。R3 显式回归这三条用例，若出现「顺带断言 IAM 请求体 user id」的既有用例，在 Work Summary 逐条列出后补期望（禁止放松断言）。`transitIAMRecorder` 仅**新增可选字段** `unbindStatus`（默认 0 保持旧行为），未修改任何既有期望。 |

### Workload

- Size: M
- Basis: 5 个实质变更文件（1 handler + 1 新测试 + 1 测试夹具增量 + 1 证据 runner + 1 接口文档）+ 1 个只读回归夹具引用（`backend/handlers/transit_site_admin_test.go`，R3 的既有用例所在文件，本单不修改）+ 5 条证据行；无 migration、无 schema/API 契约破坏性变更（仅文档显式声明）；既有断言翻转 0 处；无外部依赖
- Confidence: high

## Dependencies

none

