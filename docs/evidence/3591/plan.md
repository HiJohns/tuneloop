## Accepted Plan (Rev 1)

Issue: #3591 — [Bug] 邀请/查找用户按手机号或邮箱查询未过滤 deleted_at/status：复用手机号后可能命中旧软删行
Checks-Index: v1
Tags: bug, code:go

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug" --files "backend/handlers/member_invite_2114.go,backend/handlers/staff_invite.go,backend/handlers/invite_deleted_filter_3591_test.go,docs/evidence/3591/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。
> * `WARN:CHECK_CAP dropped=core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,evidence-provenance.md`（逐项登记，不静默忽略）。
> * `WARN:CHECK_UNKNOWN_TAG`：无。
> * 未选中模块按内联最小步骤承担并登记：`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit`（本单不改 API/功能/UI 契约，仅修正既有查询过滤，无核心文档冲突、无需 Core Update）；`SKIP:CHECK_NOT_SELECTED design-doc-coverage`（不新增设计文档条目）；`SKIP:CHECK_NOT_SELECTED db-migration-check`（无模型/DDL/迁移改动）；`SKIP:CHECK_NOT_SELECTED evidence-provenance`（`scripts/verify-3591.sh` 使用 `scripts/verify-lib.sh` provenance 与 `evidence.json`）；`SKIP:CHECK_NOT_SELECTED frontend-diag`（非前端运行时报错类任务，无 Console JS error）；`SKIP:CHECK_NOT_SELECTED enum-validation`（不新增硬编码枚举值；复用既有 `status` 字符串 `deleted`）。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / selector / plan-lint；未运行 `go build/test`、`npm`、`make`、全量 pre-ready、不创建 worktree、不连库。重命令与证据在 `/work` 由 heavy 结点生成。

---

### 0. 目标（一句话）

修复邀请/查找用户按手机号或邮箱查本地 `users` 时未排除软删/注销行的问题：`findUserByIdentifier` 与 `SendStaffInvite` 的内联查询统一走同一 live-user predicate（`deleted_at IS NULL AND status <> 'deleted'`）并确定性排序，确保复用手机号/邮箱后邀请落到新 active 账号、仅 deleted 行时返回未找到。

---

### 1. 现状核对（Analyze 只读扫描 `HEAD`）

| # | 事实 | 位置 / 命令 | 结论 |
|---|------|-------------|------|
| 1 | `findUserByIdentifier(db, identifier)` 仅判断 `strings.TrimSpace(identifier) == ""`，随后 `db.Where("phone = ? OR email = ?", identifier, identifier).First(&u)`；无 `deleted_at IS NULL` / `status` 过滤，也无 `Order` | `backend/handlers/member_invite_2114.go:28-37` | 复用手机号/邮箱后 `First` 可能命中旧软删 `users` 行；多行时无确定顺序 |
| 2 | `SendStaffInvite` 内联查询 `db.Where("phone = ? OR email = ?", identifier, identifier).First(&invitee)`；同样无过滤/排序，未找到返回 40404 | `backend/handlers/staff_invite.go:645-650` | 与 `findUserByIdentifier` 同缺陷，且两处 predicate 各写一份 |
| 3 | `models.User.DeletedAt` 是普通 `*time.Time`（非 `gorm.DeletedAt`），GORM 不会自动追加 `deleted_at IS NULL`；注销流程同时写 `deleted_at=now()` 与 `status='deleted'` | `backend/models/models.go:54`；`backend/handlers/user_account_cancel.go:52,433-437` | 必须显式过滤；只过滤 `deleted_at` 不足以防 `status='deleted'` 脏数据 |
| 4 | `findUserByIdentifier` 的调用方：`ApplySiteMembership`、`InviteToMerchant`、`InvitePlatformStaff` 均通过该 helper 解析 `invitee` 并写 `StaffInvite.InviteeUserID` / 通知目标 | `backend/handlers/member_invite_2114.go:160,436,507` | 修复 helper 同时覆盖三条成员邀请入口 |
| 5 | 相关邻居已过滤：`registration_session.go:71-75` 按 `status='init'`；`user_staff.go:66-71` 按 `tenant_id` + `deleted_at IS NULL` + `status IN visibleUserStatuses`；`CheckUserExists` 用 `deleted_at IS NULL AND (...)` | `backend/handlers/user_staff.go:56-70,2573-2590`；`backend/handlers/registration_session.go:71-75` | 本单只改 Issue 点名的两处，不动已正确过滤的邻居 |
| 6 | 既有邀请测试夹具的 user 均为 active 且不与 deleted 同标识符；`TestAcceptInvite_Guards`/`TestMemberInvite2114_*` 等未覆盖「deleted + active 同手机号/邮箱」与「仅 deleted 行」 | `backend/handlers/member_invite_2114_test.go:86-180`；`backend/handlers/staff_invite_test.go:26-60` | 需新增缺陷定向 Go 测试（含负例），并以仅 deleted 行做确定性红绿 |
| 7 | 端点均在 `backend/main.go` 注册：`POST /api/admin/merchants/:id/invites`（498）、`POST /api/sites/:id/members/apply`（526）、`POST /api/sites/:id/invites/send`（529）、`POST /api/admin/platform-staff/invites`（392） | `backend/main.go:392,498,526,529` | 无新增/修改端点，不改请求/响应契约 |

---

### 2. 口径设计（实现前锁定）

#### D1 统一 live-user predicate 与确定性排序

`backend/handlers/member_invite_2114.go` 的 `findUserByIdentifier` 改为唯一查询出口：

```go
func findUserByIdentifier(db *gorm.DB, identifier string) *models.User {
    identifier = strings.TrimSpace(identifier)
    if identifier == "" {
        return nil
    }
    var u models.User
    if err := db.Where("deleted_at IS NULL AND status <> ?", "deleted").
        Where("(phone = ? OR email = ?)", identifier, identifier).
        Order("created_at DESC, id DESC").
        First(&u).Error; err == nil {
        return &u
    }
    return nil
}
```

- OR 条件必须用显式括号包住，避免 GORM 拼接时被外层 `AND` 优先级破坏（参考 `findLocalUserForSync` 的写法）。
- `deleted_at IS NULL AND status <> 'deleted'` 同时覆盖：注销软删行（两者皆写）与仅写 `status='deleted'` 的存量脏行。
- `Order("created_at DESC, id DESC")` 在异常多 active 重复行时确定性取最新账号（`id` 作为同时间戳兜底）。
- `identifier` 在 helper 内 trim 后使用，与既有空值检查一致；调用方传入的原始 `invitee_identifier` 落库逻辑不变。

#### D2 `SendStaffInvite` 复用同一 helper

`backend/handlers/staff_invite.go` 的 `SendStaffInvite` 删除内联 `phone = ? OR email = ?` 查询，改为：

```go
invitee := findUserByIdentifier(db, identifier)
if invitee == nil {
    c.JSON(http.StatusNotFound, gin.H{"code": 40404, "message": "未找到该手机号/邮箱对应的账户"})
    return
}
```

后续 `invitee.ID` / `invitee.Name`（成员查重 `existing`、`StaffInvite.InviteeUserID`、`Notify(..., invitee.ID, ...)`、响应 `invitee_name`）沿用既有语义；不改变 `StaffInvite` 字段、状态机、通知模板或 HTTP 响应码（仅 `invitee` 为 nil 时同样 404/40404）。

#### D3 范围边界

- 不新增/修改 HTTP 端点、请求/响应 schema、DB 模型/列、迁移、权限或通知模板。
- 不修改 `registration_session.go` / `user_staff.go` / `CheckUserExists` 等已过滤邻居。
- 不改变 `obsolete` / `disabled` / `inactive` 等其他用户状态的可邀请语义（Issue 只点名 deleted_at 与 `status='deleted'`；这些状态若需收紧另立 Issue）。
- 不修改前端；无 UI 交互行；不改核心文档（`docs/spec/api/api.md`、`features.md`、`ui.md` 未定义该内部查询过滤，按现状无需 Core Update）。

#### D4 测试与红绿要求

新增 `backend/handlers/invite_deleted_filter_3591_test.go`（`testfixtures.SetupTestDB(t)` + `testutil.SetDB(t, db)`，禁止裸 `gorm.Open`/`sql.Open`、禁止局部 DDL/TRUNCATE，遵循测试夹具契约 `scripts/check-test-fixtures.sh`）：

- `TestInviteDeletedFilter3591`（helper + 成员邀请入口；stdout/t.Logf 输出 R1 tokens）：
  1. 仅 deleted 手机号行（`Status:"deleted"` + `DeletedAt:&now`）→ `findUserByIdentifier` 返回 `nil`（基线上返回该行 → 确定性红）；仅 deleted 邮箱行同理。
  2. deleted 旧行 + active 新行共用同一手机号 → 返回 active 行 ID；共用同一邮箱 → 返回 active 行 ID（两种 OR 分支均覆盖）。
  3. 两条 active 同手机号、`created_at` 不同 → 返回 `created_at` 较新的行（验证确定性排序）。
  4. `POST /api/admin/merchants/:id/invites`（`InviteToMerchant`）与 `POST /api/sites/:id/members/apply`（`ApplySiteMembership`）分别以「deleted 旧行 + active 新行同标识」调用：响应 201；落库 `staff_invites.invitee_user_id == active.ID`、`invitee_name == active.Name`，不是 deleted.ID；对应通知 `user_id == active.ID`（若该路径发送通知）。
- `TestSendStaffInviteDeletedFilter3591`（`POST /api/sites/:id/invites/send` 生产入口路径；输出 R2 tokens）：
  1. deleted 旧行 + active 新行共用手机号 → 201；`staff_invites.invitee_user_id == active.ID`；通知 `user_id == active.ID`；deleted 行不产生任何成员/邀请关联。
  2. deleted 旧行 + active 新行共用邮箱 → 201 且落 active.ID（email OR 分支）。
  3. 仅 deleted 行（手机号/邮箱）→ 404 / `code=40404`；`staff_invites` 不新增任何行（基线上会为 deleted id 创建 invite → 确定性红）。
- 测试夹具使用随机手机号/邮箱（uuid 前缀）避免共享测试库唯一索引冲突；`SeedTenantFK`/`SeedSiteFK`/`merchant`/`admin user` 按既有邀请测试模式创建。
- 红绿实证：在未修改的生产代码（基线）上运行新测试，`仅 deleted` 子用例必须 FAIL（`R1_DELETED_PHONE_MISS=0` / `R2_DELETED_ONLY_404=0`），修复后全绿。

#### D5 证据 runner 与合同

- 新增 `scripts/verify-3591.sh`：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3591`，末行 `verify_lib_finish 3591`；支持 `r1`、`r2`、`r3`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3591/R*.txt`。
  - `r1`：`cd backend && go test ./handlers -run '^TestInviteDeletedFilter3591$' -count=1 -v`；断言并输出 R1 tokens；产物 `docs/evidence/3591/R1-invite-deleted-filter.txt`。
  - `r2`：`cd backend && go test ./handlers -run '^TestSendStaffInviteDeletedFilter3591$' -count=1 -v`；断言并输出 R2 tokens；产物 `docs/evidence/3591/R2-staff-invite-deleted-filter.txt`。
  - `r3`：`cd backend && go build ./...` + 定向既有邀请回归测试（`TestInviteRoleLabel3061`、`TestInviteToMerchantMerchantScopeFixed_2403`、`TestMemberInvite2114_ApplyCreatesPendingApprovalAndNotifies`、`TestMemberInvite2114_DirectMerchantInvite`、`TestAcceptInvite_Guards`）+ 源码静态守护（`member_invite_2114.go` 含 `deleted_at IS NULL`/`status <>`/`created_at DESC`；`staff_invite.go` 不再含内联 `phone = ? OR email = ?` 且包含 `findUserByIdentifier`）；产物 `docs/evidence/3591/R3-build-regression.txt`。
- 不在行级合同运行 `go test ./...`（全量由批次/父 gate 承担）；行级只用 `go build ./...` + 定向 `-run`。

---

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 复用手机号后，管理员按手机号邀请/查找用户落到旧软删 `user_id`，新账号收不到邀请 | 旧账号注销（`deleted_at` + `status='deleted'`）后新账号用同手机号注册，调用 `findUserByIdentifier` | 查询未加 `deleted_at IS NULL`/`status` 过滤，GORM 默认 `*time.Time` 不做软删过滤 | 既有邀请测试的标识符唯一且无 deleted 行，未断言 deleted+active 同标识 | `member_invite_2114.go:28-37` 的 3 个调用方；`staff_invite.go:645-650` | 查询层统一 predicate（helper） | 仅 deleted 行时基线返回旧行（`R1_DELETED_PHONE_MISS=0`），修后 `=1` | R1/R2 fixture 覆盖仅 deleted 与 deleted+active；R3 静态守护禁止内联无过滤查询 |
| 复用邮箱后按邮箱查找用户落到旧软删行 | 同上，使用 email 分支 | 同 `phone = ? OR email = ?` 无过滤 | 测试未覆盖 email 分支与 deleted 组合 | `member_invite_2114.go`、`staff_invite.go` 的 OR 查询 | 同一 helper + 显式括号 OR | 基线 `R1_DELETED_EMAIL_MISS=0`；修后 `=1`，且 `R1_ACTIVE_WINS_EMAIL=1` | R1/R2 同时断言手机号与邮箱分支 |
| 只有 deleted 行时仍解析出 `invitee_user_id` 并创建邀请 | 手机号/邮箱仅存在已注销用户时调用 `ApplySiteMembership`/`InviteToMerchant`/`SendStaffInvite` | 无 `deleted_at`/status 过滤，`First` 命中 deleted 行 | 无「仅 deleted 行」负例测试 | 三个成员邀请入口 + SendStaffInvite | 查询层 helper 返回 nil，各调用方按既有「未找到」分支处理 | 基线 `SendStaffInvite` 创建邀请而 `R2_DELETED_ONLY_404=0`，修后 404 且无行 | R2 负例断言 404/40404 且 `staff_invites` 行数 0 |
| 多行同名标识符时 `First` 无排序，命中行随机 | 存量脏数据存在多条 active/deleted 同标识记录 | `First` 无 `Order` | 既有测试只建单行 | `findUserByIdentifier` 及 `SendStaffInvite` 内联查询 | helper 加 `Order("created_at DESC, id DESC")` | 基线多 active 用例结果不稳定/可能非最新；修后确定性最新 | R1 `R1_NEWEST_ACTIVE_WINS=1` 断言 `created_at` 最新行 |
| 只修 `findUserByIdentifier` 而漏修 `staff_invite.go` 内联查询，网点邀请仍命中软删行 | 两个文件各自维护查询谓词，修一半 | 查询逻辑重复、无单一出口 | `staff_invite.go` 内联查询没有被 member_invite 测试覆盖 | `SendStaffInvite` | 删除内联查询并复用 `findUserByIdentifier` | 只修 helper 时 R2 仍红；复用后 `R2_ACTIVE_INVITE_LINKED=1` | R2 独立生产入口测试 + R3 静态断言 `staff_invite.go` 不再含内联查询 |
| 通知/成员关系写入指向 deleted id，旧账号被动接收邀请 | 解析到 deleted 行后 `InviteeUserID` 与 `Notify` 使用其 ID | 同上（根因在查询结果选择） | 既有测试未断送 `Notification.user_id`/`StaffInvite.InviteeUserID` 与 active 一致 | `InviteToMerchant`/`InvitePlatformStaff`/`ApplySiteMembership`/`SendStaffInvite` 的 `Notify` 调用 | 查询层修复后下游自然落到 active | 基线 `invitee_user_id` 指向 deleted；修后 `R1_APPLY_LINK_ACTIVE=1`、`R2_NOTIFY_ACTIVE=1` | R1/R2 直接断言落库 `invitee_user_id` 与通知 `user_id` |
| 给本单 filter 补 `deleted_at IS NULL` 却漏 `status <> 'deleted'`，只写状态不写时间的脏行仍命中 | 存量/测试数据仅设 `Status:"deleted"` 且 `DeletedAt` 为 nil | predicate 不完整 | 没有仅 status=deleted 的用例 | 两处用户查询 | 统一使用完整 predicate 并加测试 | 若只加 deleted_at，R1/R2 的仅 deleted 行用例仍失败 | R1/R2 夹具用 `Status:"deleted"` + `DeletedAt` 双写，必要时补 status-only 行断言 |
| 修复误扩到 `registration_session.go`/`user_staff.go` 等已过滤邻居导致行为回归 | 全仓批量替换查询 | 未区分 Issue 点名范围与已正确过滤邻居 | 既有邻居测试不在本次定向回归集合 | 邻居查询（已过滤） | 只改 Issue 点名两处，邻居保持不动 | R3 既有邀请回归全绿；不改邻居 | Out of Scope 明确边界；R3 回归集合 |

---

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `findUserByIdentifier` 统一 live predicate + 成员邀请入口（ApplySiteMembership / InviteToMerchant）命中 active 而非 deleted | `backend/handlers/member_invite_2114.go`、`backend/handlers/invite_deleted_filter_3591_test.go`、`scripts/verify-3591.sh` | `bash scripts/verify-3591.sh r1`（`cd backend && go test ./handlers -run '^TestInviteDeletedFilter3591$' -count=1 -v`；经真实 `POST /api/admin/merchants/:id/invites` 与 `POST /api/sites/:id/members/apply`） | 仅 deleted 手机号/邮箱；deleted 旧行 + active 新行同手机号/邮箱；两条 active 同标识不同 `created_at`；成员邀请请求 | backend（Go handler，testfixtures DB） | `R1_DELETED_PHONE_MISS=1` `R1_DELETED_EMAIL_MISS=1` `R1_ACTIVE_WINS_PHONE=1` `R1_ACTIVE_WINS_EMAIL=1` `R1_NEWEST_ACTIVE_WINS=1` `R1_APPLY_LINK_ACTIVE=1` `R1_MERCHANT_INVITE_LINK_ACTIVE=1` `R1_GO_TEST_EXIT=0` `R1_OK=1`；负例：仅 deleted 行返回非 nil、邀请 `invitee_user_id` 指向 deleted、多 active 非最新 → 对应 token 0 | `bash scripts/verify-3591.sh r1` → `docs/evidence/3591/R1-invite-deleted-filter.txt` |
| R2 `SendStaffInvite` 复用统一 helper：deleted+active 落 active，仅 deleted 返回 404 且不建邀请 | `backend/handlers/staff_invite.go`、`backend/handlers/invite_deleted_filter_3591_test.go`、`scripts/verify-3591.sh` | `bash scripts/verify-3591.sh r2`（`cd backend && go test ./handlers -run '^TestSendStaffInviteDeletedFilter3591$' -count=1 -v`；经真实 `POST /api/sites/:id/invites/send`） | deleted 旧行 + active 新行同手机号/同邮箱；仅 deleted 行；商户管理员直发邀请 | backend（Go handler，testfixtures DB） | `R2_ACTIVE_INVITE_LINKED=1` `R2_EMAIL_ACTIVE_LINKED=1` `R2_DELETED_ONLY_404=1` `R2_DELETED_ONLY_NO_INVITE=1` `R2_NOTIFY_ACTIVE=1` `R2_GO_TEST_EXIT=0` `R2_OK=1`；负例：201 落到 deleted id、仅 deleted 仍创建邀请、通知指向 deleted → 对应 token 0 | `bash scripts/verify-3591.sh r2` → `docs/evidence/3591/R2-staff-invite-deleted-filter.txt` |
| R3 `go build ./...` + 既有邀请回归 + 两处查询静态守护（无内联未过滤查询、共享过滤存在） | `backend/handlers/member_invite_2114.go`、`backend/handlers/staff_invite.go`、`scripts/verify-3591.sh` | `bash scripts/verify-3591.sh r3`（`cd backend && go build ./...` + 定向 `go test ./handlers -run` 既有邀请回归 + 源码 grep 断言） | fix commit 后干净工作树、`backend/go.mod`、Go 依赖可用 | backend（Go 构建与静态） | `R3_BUILD_EXIT=0` `R3_REGRESSION_EXIT=0` `R3_SHARED_FILTER_PRESENT=1` `R3_UNFILTERED_INLINE_QUERY=0` `R3_OK=1`；负例：build 失败、既有邀请测试失败、member helper 缺 `deleted_at IS NULL`/`status <>`/`created_at DESC`、staff_invite 残留内联 `phone = ? OR email = ?` → 对应 token 反向 | `bash scripts/verify-3591.sh r3` → `docs/evidence/3591/R3-build-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | Go 定向 handler/helper 测试（testfixtures DB + 真实 handler 入口），覆盖 deleted-only 与 deleted+active 手机号/邮箱 |
| R2 | command | Go 定向 handler 测试（`POST /api/sites/:id/invites/send` 真实路由），覆盖落 active 与仅 deleted 404 |
| R3 | command | `go build ./...` + 既有邀请定向回归 + 源码静态守护 |

---

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | testfixtures DB：① 仅 deleted 行 `Status:"deleted"`, `DeletedAt:now`，phone 与 email 各一例；② 同手机号 deleted 旧行 + active 新行；同邮箱 deleted 旧行 + active 新行；③ 同手机号两条 active，`created_at` 一旧一新；④ merchant/site/admin 夹具用于 `InviteToMerchant`/`ApplySiteMembership`，请求 identifier 为共享手机号 | `findUserByIdentifier` + `POST /api/admin/merchants/:id/invites` + `POST /api/sites/:id/members/apply`（runner `bash scripts/verify-3591.sh r1`） | `docs/evidence/3591/R1-invite-deleted-filter.txt` | `R1_DELETED_PHONE_MISS=1` `R1_DELETED_EMAIL_MISS=1` `R1_ACTIVE_WINS_PHONE=1` `R1_ACTIVE_WINS_EMAIL=1` `R1_NEWEST_ACTIVE_WINS=1` `R1_APPLY_LINK_ACTIVE=1` `R1_MERCHANT_INVITE_LINK_ACTIVE=1` `R1_GO_TEST_EXIT=0` `R1_OK=1`；首行 provenance；末行 `RESULT: PASS` | 仅 deleted 行返回非 nil（`R1_DELETED_PHONE_MISS=0`/`R1_DELETED_EMAIL_MISS=0`）；邀请 `invitee_user_id` 指向 deleted（`R1_APPLY_LINK_ACTIVE=0`/`R1_MERCHANT_INVITE_LINK_ACTIVE=0`）；多 active 返回非最新（`R1_NEWEST_ACTIVE_WINS=0`） |
| R2 | testfixtures DB：site（`SeedTenantFK`+`SeedSiteFK`）、merchant 管理员 actor（`testutil.TestActor` 具 site 访问权且非 site_admin 直发拒绝）；deleted+active 同手机号/同邮箱；仅 deleted 行；调用 `POST /api/sites/:id/invites/send` | `SendStaffInvite` 真实 handler（runner `bash scripts/verify-3591.sh r2`） | `docs/evidence/3591/R2-staff-invite-deleted-filter.txt` | `R2_ACTIVE_INVITE_LINKED=1` `R2_EMAIL_ACTIVE_LINKED=1` `R2_DELETED_ONLY_404=1` `R2_DELETED_ONLY_NO_INVITE=1` `R2_NOTIFY_ACTIVE=1` `R2_GO_TEST_EXIT=0` `R2_OK=1`；首行 provenance；末行 `RESULT: PASS` | 201 后 `invitee_user_id` 指向 deleted（`R2_ACTIVE_INVITE_LINKED=0`/`R2_EMAIL_ACTIVE_LINKED=0`）；仅 deleted 行返回非 404 或新增 `staff_invites` 行（`R2_DELETED_ONLY_404=0`/`R2_DELETED_ONLY_NO_INVITE=0`）；通知 `user_id` 指向 deleted（`R2_NOTIFY_ACTIVE=0`） |
| R3 | fix commit 后干净工作树、`backend/go.mod`；既有邀请回归测试集；`backend/handlers/member_invite_2114.go` 与 `backend/handlers/staff_invite.go` 源码；负例为临时副本去掉 helper 过滤或在 staff_invite 恢复内联 `phone = ? OR email = ?` 时静态检测必须判红 | `bash scripts/verify-3591.sh r3`（`cd backend && go build ./...` + 定向 `go test -run` + 源码 grep） | `docs/evidence/3591/R3-build-regression.txt` | `R3_BUILD_EXIT=0` `R3_REGRESSION_EXIT=0` `R3_SHARED_FILTER_PRESENT=1` `R3_UNFILTERED_INLINE_QUERY=0` `R3_OK=1`；首行 provenance；末行 `RESULT: PASS` | `go build` 非 0（`R3_BUILD_EXIT` 非 0）；既有邀请定向测试非 0（`R3_REGRESSION_EXIT` 非 0）；member helper 缺 `deleted_at IS NULL`/`status <>`/`created_at DESC`（`R3_SHARED_FILTER_PRESENT=0`）；staff_invite 残留内联 `phone = ? OR email = ?`（`R3_UNFILTERED_INLINE_QUERY=1`） |

### Assertions

- headers：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`。
- title/section order：Verification Matrix → Evidence Types → G0 Golden Acceptance → Artifact Provenance → Evidence Contract → Input Truth & Tool Preflight → Decision Lock → Out of Scope → Files → Workload。
- row count：矩阵 3 行、合同 3 行（ID 恰为 `R1`..`R3`，1:1）。
- provenance：`commit` = 本单 fix commit；`dirty=false`（产物先写 `tmp/` 再 `cp` 到 `docs/evidence/3591/`；verify 脚本对 `docs/evidence/3591` 的重新生成不计 dirty）。
- negative：基线生产代码上新测试必须判红（仅 deleted 行返回非 nil / 创建邀请）；R3 静态检测的负例副本必须判红。
- 禁止出现：产物内 `RESULT: FAIL`、`MISMATCH`、`ERROR`（runner 自检异常必须使对应行 FAIL）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3591/R1-invite-deleted-filter.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3591/R2-staff-invite-deleted-filter.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3591/R3-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3591.sh r1` | `docs/evidence/3591/R1-invite-deleted-filter.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`verify_lib_finish` 对账；Go 定向测试输出 `R1_DELETED_PHONE_MISS=1` `R1_DELETED_EMAIL_MISS=1` `R1_ACTIVE_WINS_PHONE=1` `R1_ACTIVE_WINS_EMAIL=1` `R1_NEWEST_ACTIVE_WINS=1` `R1_APPLY_LINK_ACTIVE=1` `R1_MERCHANT_INVITE_LINK_ACTIVE=1` `R1_GO_TEST_EXIT=0` `R1_OK=1` | 9 个 token 取上述值 | 仅 deleted 行返回非 nil → `R1_DELETED_PHONE_MISS=0` 或 `R1_DELETED_EMAIL_MISS=0`；邀请 `invitee_user_id` 指向 deleted → `R1_APPLY_LINK_ACTIVE=0` 或 `R1_MERCHANT_INVITE_LINK_ACTIVE=0`；多 active 非最新 → `R1_NEWEST_ACTIVE_WINS=0`；测试非 0 → `R1_GO_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3591.sh r2` | `docs/evidence/3591/R2-staff-invite-deleted-filter.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`verify_lib_finish` 对账；Go 定向测试输出 `R2_ACTIVE_INVITE_LINKED=1` `R2_EMAIL_ACTIVE_LINKED=1` `R2_DELETED_ONLY_404=1` `R2_DELETED_ONLY_NO_INVITE=1` `R2_NOTIFY_ACTIVE=1` `R2_GO_TEST_EXIT=0` `R2_OK=1` | 7 个 token 取上述值 | 邀请落到 deleted → `R2_ACTIVE_INVITE_LINKED=0` 或 `R2_EMAIL_ACTIVE_LINKED=0`；仅 deleted 行仍返回 201/创建邀请 → `R2_DELETED_ONLY_404=0` 或 `R2_DELETED_ONLY_NO_INVITE=0`；通知指向 deleted → `R2_NOTIFY_ACTIVE=0`；测试非 0 → `R2_GO_TEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3591.sh r3` | `docs/evidence/3591/R3-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`verify_lib_finish` 对账；`R3_BUILD_EXIT=0` `R3_REGRESSION_EXIT=0` `R3_SHARED_FILTER_PRESENT=1` `R3_UNFILTERED_INLINE_QUERY=0` `R3_OK=1` | 5 个 token 取上述值 | `go build` 失败 → `R3_BUILD_EXIT` 非 0；既有邀请回归失败 → `R3_REGRESSION_EXIT` 非 0；helper 缺过滤或排序 → `R3_SHARED_FILTER_PRESENT=0`；staff_invite 残留内联查询 → `R3_UNFILTERED_INLINE_QUERY=1`；行级执行全量套件 → 不允许（P20 `E_LOCAL_FULL_SUITE`） | dev |

### Input Truth & Tool Preflight

- Source of truth：Issue #3591 正文 + `HEAD` 源码（`backend/handlers/member_invite_2114.go:28-37`、`backend/handlers/staff_invite.go:645-650`、`backend/models/models.go:54`、`backend/handlers/user_account_cancel.go:52,433-437`）。
- 差异核对（只读，analyze 已执行）：
  - `rg -n "phone = \\? OR email = \\?" backend/handlers` → 命中 `member_invite_2114.go:33` 与 `staff_invite.go:646` 两处；其他 `user_staff.go` 等带 `deleted_at IS NULL` 或 `status` 过滤，不在本单范围。
  - `sed -n '25,40p' backend/handlers/member_invite_2114.go`、`sed -n '640,660p' backend/handlers/staff_invite.go` → 确认无过滤、无 `Order`；`sendStaffInvite` 40404 分支已存在。
  - `bash scripts/api-endpoint-check.sh --check docs/evidence/3591/plan.md` → `UNKNOWN=0` 且 `TOTAL>0`（端点均在 `backend/main.go:392,498,526,529` 注册）。
  - 核心文档一致性：`AGENTS.md ## Core Documents` 中的 `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md` 等未定义邀请查询的内部 deleted 过滤；本单不改 API/UI/权限契约，无冲突、无 `[Core Update Required]`。
- 工具前置：Go 模块目录 `backend`（`backend/go.mod`）；测试夹具 `backend/handlers/testfixtures.SetupTestDB`/`SeedTenantFK`/`SeedSiteFK`；`testutil.SetDB`/`TestActor`；测试命令均经 `scripts/verify-3591.sh` 在 heavy 结点经 `heavy-run.sh --scope host` 执行；禁止裸连接/DDL/TRUNCATE（`scripts/check-test-fixtures.sh`）。缺 Go/依赖 → runner exit 2（基础设施错误，不得判 PASS）。
- 工具盲区：本单为后端查询层修复，不涉及 UI 渲染、迁移、端点 schema；`go test` 定向测试不跑全量 suite（全量由批次/父 gate 承担）；预生产/线上无实际触发数据（Issue 已记录 deleted 用户 3 个、同标识重复 0 组），行为由 testfixtures DB 夹具证明；测试库为共享测试库，夹具标识符使用随机后缀避免唯一索引冲突。
- 损坏输入/失败出口：`identifier` 为空/空白 → `findUserByIdentifier` 返回 nil，调用方按既有 400/404 分支拒绝；仅 deleted 行 → `SendStaffInvite` 返回 404/40404、`ApplySiteMembership` 仍创建 identifier-only 待审申请（不指向 deleted user_id，符合既有 P3 未注册语义）；查询 DB 错误沿用既有 `err != nil` 返回 nil/404 分支（不静默写入邀请）。

### Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 查询 predicate 统一为 `deleted_at IS NULL AND status <> 'deleted'`，OR 条件显式括号，排序 `created_at DESC, id DESC`；`findUserByIdentifier` 为唯一查询出口，`SendStaffInvite` 复用之 | Architect | Issue #3591 建议修复 + 源码事实 1/2/3 | 若发现需排除 `obsolete`/`disabled`/`inactive` → 另立 Issue（见 Out of Scope），不在本单扩面 |
| D2 `SendStaffInvite` 未找到时保持既有 404 / `code=40404` 文案与 `StaffInvite` 字段/通知模板不变 | Architect | `staff_invite.go:646-650,663-690` 现状契约 | 若产品要求不同状态码/文案 → 另立 Issue，不阻塞本单 |
| D3 不改 API/DB 模型/迁移/前端/核心文档；无 Core Update | Architect | 事实 6/7 + 核心文档扫描无冲突 | 若审计要求同步核心文档 → 回 Architect 补 `## Core Update`，不在实现中擅自扩面 |
| D4 红绿判据：仅 deleted 行用例在基线必然失败（基线会返回/邀请 deleted 行），修复后全绿；不得仅用 deleted+active 顺序依赖物理行序 | Architect | 事实 6；`R1_DELETED_PHONE_MISS`/`R2_DELETED_ONLY_404` 为确定性负例 | 若新测试在基线仍全绿 → 视为测试无效，不得 accept |
| D5 证据合同 3 行（R1–R3）一一映射矩阵；产物仅 `docs/evidence/3591/R*.txt`；runner 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3591` 收尾；`evidence.json` 在 fix commit 后干净树生成并写入实际读取的 5 模块 `checks_applied`（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`enum-validation.md`） | Architect | verification-matrix §2.1/§2.3 + #3046 | 缺行/缺负例/产物落 tmp → P12/P6 FAIL，不得 accept |
| D6 行级只跑 `go build ./...` + 定向 `-run` 测试，不跑全量 `go test ./...`；全量回归由批次/父 gate 承担 | Architect | 轻/重边界与 #2651 吞吐规则 | 若审计要求全量 → 交父/批次 gate，不在本单行级执行 |

### Out of Scope

- `registration_session.go`、`user_staff.go`、`CheckUserExists`、`iam_proxy.go` 等已有过滤/不同语义的邻居查询（Issue 已核对为 OK；不改）。
- `obsolete` / `disabled` / `inactive` 等非 `deleted` 退休状态的可邀请语义调整（若需收紧另立 Issue）。
- 存量 deleted 用户数据修复、DB 写入/回填、批量删除/合并（红线禁止 AI 自行改库；本单只修代码查询）。
- HTTP 端点/schema、DB 模型、迁移文件、权限、通知模板、前端页面与 `docs/spec/*` 核心文档（无 Core Update）。
- 预生产/线上数据复验、真机/部署侧验证（本单只提供 testfixtures DB + Go 定向测试证据；如后续需要线上数据核对，由验收/运维侧执行）。
- 未选中检查模块按内联最小步骤登记：`SKIP:CHECK_NOT_SELECTED frontend-diag`（无前端 runtime error）、`SKIP:CHECK_NOT_SELECTED enum-validation`（无新增枚举值）、`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` / `design-doc-coverage` / `db-migration-check` / `evidence-provenance`（见头部说明）。

### Files（变更文件清单）

实现：

- `backend/handlers/member_invite_2114.go`
- `backend/handlers/staff_invite.go`

测试与脚本：

- `backend/handlers/invite_deleted_filter_3591_test.go`
- `scripts/verify-3591.sh`

证据：

- `docs/evidence/3591/plan.md`
- `docs/evidence/3591/R1-invite-deleted-filter.txt`
- `docs/evidence/3591/R2-staff-invite-deleted-filter.txt`
- `docs/evidence/3591/R3-build-regression.txt`
- `docs/evidence/3591/evidence.json`
- `docs/evidence/3591/pre-ready-3591.json`

### Workload

- Size: M
- Basis: 2 个后端 handler 文件查询修复 + 1 个定向 Go 测试文件 + 1 个 verify runner + 3 条 Evidence Contract 行（R1–R3）；无迁移/无新端点/无外部依赖；按 rubric「3–5 文件或 tests/docs，2–4 evidence rows」为 M
- Confidence: high

*Model: DeepSeek V4.1 Flash 1214*

