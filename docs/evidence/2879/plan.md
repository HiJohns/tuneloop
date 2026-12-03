## Accepted Plan — #2879 S3 身份/账号/商户员工族迁移：15 处手写 `ShouldBindJSON` 分支 → `bindmsg` + `40002`

Tags: code:go, code:test

> **Architect 裁定摘要**
>
> 1. 本单是 #2863 按拓扑序拆出的 **S3**（身份 / 账号 / 商户员工族，15 处 / 8 文件）。父单的判定表、验收口径、`Out of Scope` 全部沿用，本单不再重述理由，只把**逐站点判定**落到具体代码形态。
> 2. **前置（硬）**：#2877（S1 闸门先行）必须已在 `develop` 上落地——本单的验收证据依赖其 `--report` 的 `HANDWRITTEN_*` 指标与 `OK: <file>:<line> <func> 40002` 站点行。S1 的 Accepted Plan 已冻结这些 token（`HANDWRITTEN_BIND_SITES` / `HANDWRITTEN_OK` / `HANDWRITTEN_ALLOWLISTED` / `VIOLATION` / `UNRESOLVED`）。开工自检：`bash scripts/scan-bind-code.sh --report` 必须出现 `HANDWRITTEN_BIND_SITES=`，否则按 `root_cause: dependency_blocked` 停放（`deps: #2877`），**禁止**自造第二套闸口径。
> 3. 判定只按「`err != nil` 分支实际引用了什么」：引用 `err` / `err.Error()` → 绑定失败（`400` + `40002` + `bindmsg`）；只引用本地业务字段 → **保持修前码** + 中文可行动文案；混合 `err != nil || <业务条件>` → **拆两支**。本族 15 处里 **7 处纯绑定、7 处混合、1 处 `_ =` 静默吞错**。
> 4. `member_invite_2114.go:329`（`RejectInvite`）现状是 `_ = c.ShouldBindJSON(&req)`（**静默吞错**），没有 `err` 分支。裁定：**空 body（`io.EOF`）视为「未填写原因」，保持当前 200/404xx 业务流**；**非空但不可解析的请求体**必须 `40002` + `bindmsg`（SyntaxMessage）。这条不是为过闸而加的豁免，而是消除红线「静默吞错」的最小语义修正。
> 5. 本族迁移后，`bindmsg` 称呼表对 4 个字段（`sub`/`tenant_id`/`org_id`/`new_password`/`to`）**未登记**、对 2 个字段（`ids`=乐器列表、`code`=优惠码）**语义错配**。`backend/bindmsg/bindmsg.go` 是唯一 owner，父单 `Out of Scope` 明令「新增字段称呼另立 Issue」→ 本单**不改** `bindmsg.go`，缺口登记为 Follow-up **#2883**，本单的绑定失败断言用 `bindmsg.FieldLabel(...)` **派生**期望值（随称呼表更新自动跟随，不写死 ASCII 串）。

### 0. 站点判定表（15 处，`develop` @ `1163deae9` 代码为据）

| # | 站点（文件:行 / 函数） | 现状分支形态 | 现状码 / message | 判定 | 目标形态 |
|---|---|---|---|---|---|
| 1 | `backend/handlers/user.go:34` `SyncUser` | `if err := ShouldBindJSON; err != nil` | `40002` / `invalid parameters` | 纯绑定 | `40002` + `bindmsg.Message(err)` |
| 2 | `backend/handlers/user_change_password.go:50` `ChangePasswordSelf` | 同上 | `40001` / `缺失新密码` | 纯绑定 | `40002` + `bindmsg`（**码翻转**） |
| 3 | `backend/handlers/client_error.go:59` `ClientError` | 同上 | `40001` / `invalid client error payload` | 纯绑定 | `40002` + `bindmsg`（**码翻转**） |
| 4 | `backend/handlers/smtp_config.go:104` `TestSMTPConfig` | 同上 | `40002` / `收件邮箱必填` | 纯绑定 | `40002` + `bindmsg`（码不变） |
| 5 | `backend/handlers/staff_invite.go:182` `AcceptInvite` | 同上 | `40002` / `缺少邀请码` | 纯绑定 | `40002` + `bindmsg` |
| 6 | `backend/handlers/technician_profile.go:136` `Create` | 同上 | `40002` / `user_id is required` | 纯绑定 | `40002` + `bindmsg` |
| 7 | `backend/handlers/technician_profile.go:198` `Update` | 同上 | `40002` / `invalid request` | 纯绑定 | `40002` + `bindmsg` |
| 8 | `backend/handlers/member_invite_2114.go:131` `ApplySiteMembership` | `err != nil \|\| Identifier==""` | `40002` / `缺少被邀请人手机号/邮箱` | 混合 | 拆两支：绑定支 `40002`+`bindmsg`；业务支 `40002`+`请填写被邀请人的手机号或邮箱` |
| 9 | `backend/handlers/member_invite_2114.go:329` `RejectInvite` | `_ = ShouldBindJSON`（吞错） | —（坏 JSON 也照常走业务） | 静默吞错 | `err != nil && !errors.Is(err, io.EOF)` → `40002`+`bindmsg`；EOF 保持业务流 |
| 10 | `backend/handlers/member_invite_2114.go:371` `InviteToMerchant` | `err != nil \|\| Identifier==""` | `40002` / `缺少被邀请人手机号/邮箱` | 混合 | 同 #8 |
| 11 | `backend/handlers/member_invite_2114.go:469` `InvitePlatformStaff` | `err != nil \|\| Identifier==""` | `40002` / `缺少被邀请人手机号/邮箱` | 混合 | 同 #8 |
| 12 | `backend/handlers/staff_invite.go:453` `SendStaffInvite` | `err != nil \|\| Identifier==""` | `40002` / `缺少手机号/邮箱` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`请填写被邀请人的手机号或邮箱` |
| 13 | `backend/handlers/user_staff.go:2257` `BatchDeleteUsers` | `err != nil \|\| len(IDs)==0` | `40001` / `ids is required and must not be empty` | 混合 | 绑定支 `40002`+`bindmsg`（**码翻转**）；业务支 `40001`+`请至少选择一名用户` |
| 14 | `backend/handlers/user_staff.go:2317` `ResetPassword` | `err != nil \|\| len(UserIDs)==0` | `40001` / `user_ids is required and must not be empty` | 混合 | 绑定支 `40002`+`bindmsg`（**码翻转**）；业务支 `40001`+`请至少选择一名待重置密码的用户` |
| 15 | `backend/handlers/technician_profile.go:247` `SetStatus` | `err != nil \|\| Status∉{active,inactive}` | `40002` / `status must be active or inactive` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`状态只能设置为启用或停用` |

合计：纯绑定 **7**（#1–#7）+ 混合 **7**（#8、#10–#15）+ 静默吞错 **1**（#9）= **15**，与父单 S3 范围一致，无重复、无遗漏。

`SyncUser` 可达性说明：`grep -n "SyncUser" backend/main.go` 无命中（路由未注册，仅 `IAMProxyHandler.SyncUsers` 同名不同函数）→ 该 handler 是未接线的 mock，本单仍按要求迁移（闸门按文件扫描），测试通过 test-only router 驱动；删除/接线另立 Issue（见 Out of Scope）。

### 1. Input Truth & Tool Preflight

- **Source of truth**：`backend/handlers/*.go` 的真实代码 + `docs/spec/api/api.md` §1.3（绑定失败一律 `400`+`40002`+`bindmsg`；`40001` 仅非绑定业务校验）+ 父单 #2863 判定表。本计划不含任何「按行为名猜端点」的结论，15 处均为 `grep -n ShouldBind` 实测行号。
- **差异核对（开工第一步，必须复跑并登记）**：
  - `grep -n "ShouldBind" backend/handlers/{user,user_change_password,client_error,smtp_config,member_invite_2114,staff_invite,user_staff,technician_profile}.go` → 应得 15 处目标站点 + `smtp_config.go:71` / `user_staff.go:207,1398,1941,2581,2642` 共 6 处**已在 bindmsg 出口**（只作 R3 的 OK 基线，不改）。
  - `bash scripts/scan-bind-code.sh --report` 逐项对齐；`BIND_SITES`/`UNRESOLVED`/`ANCHOR_MISS` 任一变化 → 证据里写明原因，不得静默沿用旧数字。
- **损坏输入拒绝**：`backend/handlers` 缺失、分支括号不配平、`err` 分支内无 `"code"`、扫描器指标缺失 → **FAIL/`UNRESOLVED`**，不得当 0 或判绿。
- **工具盲区（登记在证据头）**：① 若 `ShouldBind` 的 `err` 分支被抽到 helper，闸门无法识别 → `UNRESOLVED`（本族 15 处均在本体内，无此形态）；② 闸门无法区分 decoder 错与业务错，业务分支靠**人工判定 + 本计划表**，闸门只保证「未豁免的 `err` 分支必须有 `bindmsg`+`40002`」；③ 只扫 `backend/handlers`，`backend/internal`、`backend/services` 不在范围。
- **本单不做的机械化动作**：禁止对 15 处做正则批量替换（7 处混合分支必须手写拆两支）；禁止新增 allowlist 条目（父单 S1 D2）。

### 2. 语义变更：被翻转 / 保持的既有断言

**已核对：本族 15 处站点上，没有任何既有测试断言过修前的 `code`/`message`**（依据：`client_error_test.go:109` 仅断言 `400`；`technician_profile_test.go:125` 仅断言 `400`；`reset_password_scope_2527_test.go:536` 传合法 `{"ids":[...]}`；`member_invite_2114_test.go` 各例传合法 body；`site_member_invite_2402_test.go:41` 断言的是 `hasSiteAccess` 的 `40001`（非绑定分支，行为不变））。因此**没有需要翻转的旧断言**，但下列行为翻转必须由新断言钉住：

| # | 端点 / 入口 | 旧行为 | 新行为 | 依据 |
|---|---|---|---|---|
| F1 | `POST /api/client-error` 请求体不可解析 / 类型错 | `400` + `40001` + `invalid client error payload` | `400` + `40002` + `bindmsg`（Syntax/Fallback/类型） | §1.3 无例外 |
| F2 | `POST /api/user/change-password` 缺 `new_password` | `400` + `40001` + `缺失新密码` | `400` + `40002` + `bindmsg` | 同上 |
| F3 | `DELETE /api/users/batch` 缺 `ids`（字段缺失/不可解析） | `400` + `40001` + 英文 | `400` + `40002` + `bindmsg` | 同上 |
| F4 | `POST /api/users/reset-password` 缺 `user_ids` | `400` + `40001` + 英文 | `400` + `40002` + `bindmsg` | 同上 |
| F5 | `POST /api/admin/invites/:id/reject` 请求体为坏 JSON | 照常按 `reason=""` 继续 | `400` + `40002` + `bindmsg`（Syntax） | 红线：禁止静默吞错 |
| F6 | `DELETE /api/users/batch` 传 `{"ids":[]}`（空数组，`required` 通过） | `40001` + 英文 | **保持** `40001` + `请至少选择一名用户` | 业务校验保基线码 |
| F7 | `POST /api/sites/:id/members/apply` 等 4 个邀请入口传 `{}` | `40002` + `缺少…` | **保持** `40002` + `请填写被邀请人的手机号或邮箱` | 同上 |
| F8 | `PUT /api/technician-profiles/:id/status` 传 `{"status":"xx"}` | `40002` + 英文 | **保持** `40002` + `状态只能设置为启用或停用` | 同上 |
| F9 | `POST /api/user/accept-invite` 传空 body | 继续业务流（`reason` 语义不适用，`code` 缺失） | **保持**继续业务流 | 空 body ≠ 坏 body（见裁定 4） |

### 3. 变更点（逐文件，含验证方式）

**B1 `backend/handlers/user.go`**（站点 #1）：补 `tuneloop-backend/bindmsg` 导入；`SyncUser` 的 `err` 分支改为 `gin.H{"code": 40002, "message": bindmsg.Message(err)}`。验证：R1 `SyncUser` 子例。

**B2 `backend/handlers/user_change_password.go`**（站点 #2）：补 `bindmsg` 导入；`ChangePasswordSelf` 绑定分支 `40001`→`40002` + `bindmsg.Message(err)`；后面的 `len(new_password) < 8` 与 `validatePassword` 两个**业务**分支保持不动（基线 `40002`）。验证：R1 + R2（业务分支）。

**B3 `backend/handlers/client_error.go`**（站点 #3）：补 `bindmsg` 导入；`ClientError` 绑定分支 `40001`→`40002` + `bindmsg`；`message==""` / 超长两个业务分支保持 `40001` + 现文案。验证：R1 + R2。

**B4 `backend/handlers/smtp_config.go`**（站点 #4）：`TestSMTPConfig` 绑定分支 `message` 改 `bindmsg.Message(err)`（`bindmsg` 已导入）；`mail.ParseAddress` 业务分支保持 `40002` + `收件邮箱格式不正确`。**不改** `UpdateSMTPConfig`（`:71` 已是 bindmsg 出口）。验证：R1 + R2。

**B5 `backend/handlers/member_invite_2114.go`**（站点 #8/#9/#10/#11）：
- 补 `errors`、`io`、`tuneloop-backend/bindmsg` 导入。
- `ApplySiteMembership` / `InviteToMerchant` / `InvitePlatformStaff`：把 `if err := c.ShouldBindJSON(&req); err != nil || strings.TrimSpace(req.Identifier) == ""` 拆成两支——先 `if err := c.ShouldBindJSON(&req); err != nil { 40002 + bindmsg.Message(err) }`，再 `if strings.TrimSpace(req.Identifier) == "" { 40002 + 请填写被邀请人的手机号或邮箱 }`。
- `RejectInvite`：`_ = c.ShouldBindJSON(&req)` 改为 `if err := c.ShouldBindJSON(&req); err != nil && !errors.Is(err, io.EOF) { 40002 + bindmsg.Message(err) }`，后续 40404 / 40910 业务分支原样保留。
验证：R1（3 处绑定支 + RejectInvite 坏 JSON）+ R2（3 处业务支 + RejectInvite 空 body）。

**B6 `backend/handlers/staff_invite.go`**（站点 #5/#12）：补 `bindmsg` 导入；`AcceptInvite` 绑定分支 `message` 改 `bindmsg`（码 `40002` 不变），其后的 `邀请码无效` `40404` 业务分支不动；`SendStaffInvite` 拆两支（同 B5）。验证：R1 + R2。

**B7 `backend/handlers/user_staff.go`**（站点 #13/#14）：补 `bindmsg` 导入；`BatchDeleteUsers` / `ResetPassword` 各拆两支：绑定支 `40002` + `bindmsg.Message(err)`，业务支保持 `40001` + 中文（`请至少选择一名用户` / `请至少选择一名待重置密码的用户`）。**不动** `:207,:1398,:1941,:2581,:2642` 五处已 bindmsg 出口。验证：R1（`{}` 缺字段）+ R2（`{"ids":[]}` / `{"user_ids":[]}`）。

**B8 `backend/handlers/technician_profile.go`**（站点 #6/#7/#15）：补 `bindmsg` 导入；`Create`/`Update` 绑定分支 `message` 改 `bindmsg`（码不变）；`SetStatus` 拆两支（业务支 `40002` + `状态只能设置为启用或停用`）。验证：R1 + R2。

**B9 `backend/handlers/bind_migration_2879_test.go`（新增，唯一测试落点）**：
- `TestBindMigration2879_BindFailure`：表驱动 15 子例（每个站点一条），断言 `status=400`、`code=40002`、`message == "参数不合法：" + bindmsg.FieldLabel(<Go 字段名>) + <tag 后缀>`（期望值由 `bindmsg` 派生，不写死 ASCII），并断言 `message` 含 CJK、不含 `err.Error()` 特征串（`invalid character` / `cannot unmarshal` / `Field validation`）。
- `TestBindMigration2879_BusinessBranch`：表驱动 8 子例（#8/#10/#11/#12 的 `{}`、#13/#14 的空数组、#15 的非法枚举、`ChangePasswordSelf` 的短密码），断言「修前基线码 + 中文业务文案 + 不是 bindmsg 前缀」。
- `TestBindMigration2879_RejectInviteOptionalBody`：空 body → 继续业务（40404，邀请不存在）；坏 JSON → `40002` + `请求体格式不正确，请检查后重试`。
- 复用现有 fixture（`testfixtures.SetupTestDB` / `setupMemberInvite2114` / `testutil.TestActor`），不新增全局夹具。

**B10 `scripts/verify-2879.sh`（新增证据执行器）**：`r1`..`r5` 子命令，每个只跑本行证据、断言 token 并 `exit 0/1`；首行 provenance（`# build=… # commit=… # dirty=false`），末行 `RESULT: PASS|FAIL`。`r3` 内部固定先做前置自检：`--report` 无 `HANDWRITTEN_BIND_SITES=` → 打印 `GATE_METRICS_MISSING` 非 0 的告警并 FAIL（不得判绿）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 7 处纯绑定 + 7 处混合的绑定支 + RejectInvite 坏 JSON 全部走 `bindmsg`+`40002` | `backend/handlers/user.go`、`backend/handlers/user_change_password.go`、`backend/handlers/client_error.go`、`backend/handlers/smtp_config.go`、`backend/handlers/member_invite_2114.go`、`backend/handlers/staff_invite.go`、`backend/handlers/user_staff.go`、`backend/handlers/technician_profile.go`、`backend/handlers/bind_migration_2879_test.go` | `POST /api/client-error`、`POST /api/user/change-password`、`POST /api/admin/smtp-config/test`、`POST /api/user/accept-invite`、`POST /api/sites/:id/members/apply`、`POST /api/admin/invites/:id/reject`、`POST /api/admin/merchants/:id/invites`、`POST /api/admin/platform-staff/invites`、`POST /api/sites/:id/invites/send`、`DELETE /api/users/batch`、`POST /api/users/reset-password`、`POST /api/technician-profiles`、`PUT /api/technician-profiles/:id`、`PUT /api/technician-profiles/:id/status` | 修后 HEAD + 隔离 PG（`testfixtures.SetupTestDB`） | Go handler（gin） | `BIND_CASES=15`、`BIND_400=15`、`BIND_40002=15`、`BIND_MSG_FROM_BINDMSG=15`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=15` | R1 |
| R2 业务校验分支保持修前码 + 中文可行动文案（混合分支的另一侧成立） | 同 R1（业务支）+ `backend/handlers/technician_profile.go` | 同 R1 中 4 个邀请入口 + `DELETE /api/users/batch` + `POST /api/users/reset-password` + `PUT /api/technician-profiles/:id/status` + `POST /api/user/change-password` | 修后 HEAD + 隔离 PG | Go handler（gin） | `BIZ_CASES=8`、`BIZ_BASELINE_CODE=8`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_CJK=8`、`REJECT_EMPTY_BODY_BIZ=1` | R2 |
| R3 闸门：本族 8 文件的站点全 `OK`，无 allowlist、无违规，手写迁移数按本单站点递增 | S1 闸门产物（#2877 交付的 `--report` 指标与 baseline 文件）、本单 8 个 handler 文件 | `bash scripts/scan-bind-code.sh --report` | 修后 HEAD | 仓库脚本（bash+python3） | `SCOPE_OK=21`、`SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`DELTA_HANDWRITTEN_OK=15`、`GATE_METRICS_MISSING=0` | R3 |
| R4 红绿实证：修前树必红、修后必绿；闸门手写分支夹具必判红 | 修前 base 树（develop 上的修前 commit）+ 新增测试文件 + S1 闸门 self-test 夹具 | `bash scripts/verify-2879.sh r4` | 修前 base 树 / 修后 HEAD | Go test + 仓库脚本 | `RED_EXIT=1`、`RED_FAIL_SUBTESTS>=10`、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0` | R4 |
| R5 编译冒烟 + ASCII 闸不回归 + 同族既有用例回归 | 后端全包编译冒烟、ASCII 文案闸、既有 handlers 用例集合 | `bash scripts/verify-2879.sh r5` | 修后 HEAD | Go 工具链 + 仓库脚本 | `BUILD_EXIT=0`、`ASCII_NEW=0`、`REGRESSION_EXIT=0`、`REGRESSION_CASES>=20` | R5 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `testfixtures.SetupTestDB`（隔离 PG）+ 每子例：①缺必填字段或坏 JSON；②`TestActor`（`ChangePasswordSelf` 用新 userID 规避限流；`TestSMTPConfig` 用 `Role=SYSTEM_ADMIN`；邀请类用 `setupMemberInvite2114` 的 tid/org/site/admin） | `go test ./handlers -run '^TestBindMigration2879_BindFailure$' -count=1 -v` | `docs/evidence/2879/R1-bind-failures.txt` | provenance 首行；`BIND_CASES=15`、`BIND_400=15`、`BIND_40002=15`、`BIND_MSG_FROM_BINDMSG=15`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=15`、`BIND_SUBTESTS_FAIL=0`；末行 `RESULT: PASS` | 任一站仍 `40001`（`BIND_40002<15`）→ FAIL；任一站 message 含 `invalid character` / `Field validation`（`BIND_ERRTEXT_LEAK>0`）→ FAIL；message 与 `bindmsg.FieldLabel` 派生值不符（说明 handler 自建文案表）→ FAIL |
| R2 | 同 R1 的 fixture，输入换成**合法 JSON 但业务非法**：4 个邀请入口 `{}`；`{"ids":[]}`；`{"user_ids":[]}`；`{"status":"xx"}`；`{"new_password":"short"}` | `go test ./handlers -run '^TestBindMigration2879_BusinessBranch$' -count=1 -v` | `docs/evidence/2879/R2-business-branches.txt` | `BIZ_CASES=8`、`BIZ_BASELINE_CODE=8`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_CJK=8`、`BIZ_SUBTESTS_FAIL=0`、`RESULT: PASS` | 业务分支被改成 `40002`+`bindmsg`（`BIZ_BINDMSG_PREFIX>0`）→ FAIL；业务文案仍是英文（`BIZ_CJK<8`）→ FAIL；`{"ids":[]}` 被判成绑定失败（码变 40002）→ FAIL |
| R3 | 修后 HEAD 的 8 个 handler 文件 + S1 提交的 `docs/ops/bind-exit-anchors.txt` / `docs/ops/bind-handwritten-baseline.txt` | `bash scripts/scan-bind-code.sh --report` | `docs/evidence/2879/R3-gate-report.txt` | `HANDWRITTEN_BIND_SITES=88`、`SCOPE_OK=21`、`SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`DELTA_HANDWRITTEN_OK=15`、`GATE_METRICS_MISSING=0`、`RESULT: PASS` | 本族任一站点仍 `HANDWRITTEN:`/`VIOLATION:`（`SCOPE_OK<21`）→ FAIL；为过闸新增 allowlist 条目（`SCOPE_ALLOWLISTED>0`）→ FAIL；`UNRESOLVED>0`（解析失败当绿）→ FAIL；S1 未落地（`GATE_METRICS_MISSING` 非 0）→ FAIL（不得自造指标） |
| R4 | base 树 = 修前 `origin/develop` commit 的 `git archive` + 仅拷入 `backend/handlers/bind_migration_2879_test.go`；另用 `--self-test` 的手写分支夹具 | `bash scripts/verify-2879.sh r4` | `docs/evidence/2879/R4-red-green.txt` | `RED_EXIT=1`、`RED_FAIL_SUBTESTS>=10`、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0`、`REDGREEN_DECISIVE=1`、`RESULT: PASS` | base 树也绿（用例没钉住旧行为，`RED_EXIT` 为 0）→ FAIL；修后树红（`GREEN_EXIT!=0`）→ FAIL；`SELF_TEST_HANDWRITTEN_RED` 为 0（闸门扩面没生效）→ FAIL |
| R5 | 修后 HEAD + 隔离 PG + 既有同族用例集合（`TestMemberInvite2114_*` / `TestTechnicianProfile_*` / `TestClientError_*` / `TestResetPassword*` / `TestNeighborPathsNoNilUUID_2527`） | `bash scripts/verify-2879.sh r5` | `docs/evidence/2879/R5-regression-build.txt` | `BUILD_EXIT=0`、`ASCII_NEW=0`、`ASCII_SCAN_EXIT=0`、`REGRESSION_EXIT=0`、`REGRESSION_CASES>=20`、`REGRESSION_FAILS=0`、`RESULT: PASS` | 编译失败（`BUILD_EXIT!=0`）→ FAIL；ASCII 闸新增纯 ASCII 文案（`ASCII_NEW>0`）→ FAIL；既有用例回归红（`REGRESSION_FAILS>0`）→ FAIL；用例集合匹配 0 例（`REGRESSION_CASES<20`）→ FAIL（不得用 exit 0 冒充全绿） |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=<版本> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2879)` 提交。
- **title/section order**：artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；`*_EXIT` token 在计数 token 之后。
- **ID set**：R1 的 15 个 `CASE_*` 名称与 §0 站点行一一对应（`CASE_USER_SYNC` … `CASE_TECH_SETSTATUS`），不得合并或省略；R2 的 8 个 `BIZ_*` 同理。
- **language**：token 名全大写英文；值只允许整数 / `0|1` / 固定路径枚举；用户面断言只断言中文文案，不得断言英文。
- **derived values**：`BIND_MSG_FROM_BINDMSG` 由 `bindmsg.FieldLabel` 派生期望值后比较得出，不得由断言文本推断；`DELTA_HANDWRITTEN_OK` 由 `--report` 实测值减 baseline 文件实测值得出，不得写死。
- **negative**：见 G0 各行 negative 列，均以 token 形式固定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 判定表（§0）为唯一口径：绑定失败 → `400`+`40002`+`bindmsg`；纯业务 → 保持修前码 + 中文；混合 → 拆两支；绑定后业务 404 → 保持基线码 | Architect | 本计划接受即锁定 | 临时改判（把业务分支塞 `40002`、或绑定失败留 `40001`）属合同变更，`/work` 必须走 `plan_gap` 回 Architect |
| D2 不修改 `backend/bindmsg/bindmsg.go`（称呼表/文案模板唯一 owner）；本族 6 处称呼缺口与 2 处语义错配登记 Follow-up **#2883**，`/work` **不得**顺手补称呼 | Architect + Owner | 本计划接受即锁定（#2883 已开） | 若 `/work` 顺手改 `bindmsg.go` → 越界（S6 与其它族会冲突），审计 REJECT |
| D3 `RejectInvite`（`member_invite_2114.go:329`）以 `errors.Is(err, io.EOF)` 区分「空 body」与「坏 body」：空 body 保持业务流，坏 JSON → `40002`+`bindmsg` | Architect | 本计划接受即锁定 | 若改为「空 body 也 40002」→ 前端 `api.post(..., {reason})` 之外的调用方（无 body 的 reject）会被打断，属行为回归 → 必须回 Architect |
| D4 不得为过闸新增 `BUSINESS_BRANCH_ALLOWLIST` 条目（S1 D2 的延伸）；本族 15 处必须全部走 `HANDWRITTEN_OK` | Architect | 本计划接受即锁定 | 新增豁免等于把绑定失败洗成业务分支 → 审计 REJECT |
| D5 未接线的 mock handler `SyncUser`（`user.go`）随本族一并迁移，**不删除、不接线**（删除/接线另立 Issue） | Architect | 本计划接受即锁定 | 删除会扩大范围并与闸门基线冲突；接线属功能变更，需产品决策 |
| D6 全量 Go 回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450 | Architect + Owner | `#2450` 必须 OPEN 且含 `type:batch`（实测已满足） | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D7 本单不改 `docs/spec/api/api.md`（§1.3 例外段、§14.4、§5.5.1 归 S6 #2882） | Architect | 本计划接受即锁定 | 改了会与 S6 计划冲突 → REJECT |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2879 --summary-file tmp/pre-ready-2879-summary.md --changed-files tmp/pre-ready-2879-changed.txt --evidence-file docs/evidence/2879/evidence.json --report docs/evidence/2879/pre-ready-2879.json`
- 行级验证：`bash scripts/verify-2879.sh r1 r2 r3 r4 r5`
- 编译冒烟：`go build ./...`
- 部署侧：无（纯后端 handler 分支 + 测试/脚本；不改 DB、不改契约文档、不碰预生产/生产）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2879.sh r1` | `docs/evidence/2879/R1-bind-failures.txt` | exit 0 且含 `BIND_CASES=15`、`BIND_400=15`、`BIND_40002=15`、`BIND_MSG_FROM_BINDMSG=15`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=15`、`BIND_SUBTESTS_FAIL=0` | PASS（7 token） | 任一站仍 40001 / message 含 err 原文 / 与 FieldLabel 派生值不符 → FAIL | dev |
| R2 | `bash scripts/verify-2879.sh r2` | `docs/evidence/2879/R2-business-branches.txt` | exit 0 且含 `BIZ_CASES=8`、`BIZ_BASELINE_CODE=8`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_CJK=8`、`REJECT_EMPTY_BODY_BIZ=1` | PASS（5 token） | 业务支被改成 40002+bindmsg / 文案仍英文 / 空 body 被拒 → FAIL | dev |
| R3 | `bash scripts/verify-2879.sh r3` | `docs/evidence/2879/R3-gate-report.txt` | exit 0 且含 `HANDWRITTEN_BIND_SITES=88`、`SCOPE_OK=21`、`SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`DELTA_HANDWRITTEN_OK=15`、`GATE_METRICS_MISSING=0` | PASS（8 token） | 本族站点未全 OK / 新增 allowlist / UNRESOLVED>0 / S1 指标缺失 → FAIL | dev |
| R4 | `bash scripts/verify-2879.sh r4` | `docs/evidence/2879/R4-red-green.txt` | exit 0 且含 `RED_EXIT=1`、`RED_FAIL_SUBTESTS>=10`(token `RED_DECISIVE=1`)、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0` | PASS（5 token） | base 树也绿 / 修后树红 / 闸门手写夹具判绿 → FAIL | dev |
| R5 | `bash scripts/verify-2879.sh r5` | `docs/evidence/2879/R5-regression-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`ASCII_NEW=0`、`REGRESSION_EXIT=0`、`REGRESSION_CASES>=20`、`REGRESSION_FAILS=0` | PASS（5 token） | 编译失败 / ASCII 新增 / 既有用例回归红 / 集合匹配 0 例 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/user.go`
- `backend/handlers/user_change_password.go`
- `backend/handlers/client_error.go`
- `backend/handlers/smtp_config.go`
- `backend/handlers/member_invite_2114.go`
- `backend/handlers/staff_invite.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/technician_profile.go`
- `backend/handlers/bind_migration_2879_test.go`
- `scripts/verify-2879.sh`
- `docs/evidence/2879/plan.md`
- `docs/evidence/2879/R1-bind-failures.txt`
- `docs/evidence/2879/R2-business-branches.txt`
- `docs/evidence/2879/R3-gate-report.txt`
- `docs/evidence/2879/R4-red-green.txt`
- `docs/evidence/2879/R5-regression-build.txt`
- `docs/evidence/2879/evidence.json`
- `docs/evidence/2879/pre-ready-2879.json`

### Workload

- Size: M
- Basis: 8 个 handler 文件（15 处站点，其中 7 处混合分支需拆两支）+ 1 个新测试文件（23 子例）+ 1 个证据执行器 + 6 份证据产物；无 migration、无 API 契约变更、无前端改动
- Confidence: high（15 处站点已逐条读代码判定；既有同族用例可作回归护栏；闸门指标由 S1 冻结）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2879/R1-bind-failures.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2879/R2-business-branches.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2879/R3-gate-report.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2879/R4-red-green.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2879/R5-regression-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

- #2877

## 前置条件（开工自检）

S3 的验收证据（`HANDWRITTEN_*` 指标 + 逐站点 `OK:` 行）由 S1（`#2877`）交付。`/work` 起手必须先确认 `bash scripts/scan-bind-code.sh --report` 在本分支基线上已输出 `HANDWRITTEN_BIND_SITES=`；缺失 → 按 `root_cause: dependency_blocked` 停放（deps 指向 S1），**禁止**自造指标或改闸口。

## Out of Scope

- **不改 `backend/bindmsg/bindmsg.go`** 的字段称呼表 / 文案模板 / scope 定义（唯一 owner；缺口见 Follow-up #2883）。
- **不做 S2 / S4 / S5 的文件**（`instrument.go`、`repair_*`、`transit_*`、`order.go`、`user_rental.go`、`auth.go`、`wechat_bind.go`、`assessment.go`、`settings.go`、`user_settlement.go`、`public.go` 等归 #2878 / #2880 / #2881）。
- **不改 `docs/spec/api/api.md`**（§1.3 例外段、§14.4、§5.5.1 归 #2882）。
- **不动 `smtp_config.go:71` / `user_staff.go:207,1398,1941,2581,2642`** 六处已 bindmsg 出口（只作 R3 基线）。
- **不新增 allowlist 豁免**；**不新增 CI/hook 挂载**（闸门是否纳入 CI 由 Owner 决策）。
- **不删除、不接线未路由的 mock handler `SyncUser`**（删除/接线另立 Issue，见 D5）。
- **不改前端** `errorMessages.js` / `ERROR_CODE_MAP` / `formConflict.js`。
- **不跑全量 `go test ./...`**（#2651 批次 gate 承担，见 Gate Scope）。

