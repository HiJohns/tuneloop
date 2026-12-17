## Accepted Plan (Rev 1)

Issue: #3590 — [Bug] 推荐关系/奖励按 ref_code 查询未过滤 deleted/status：旧软删账号的邀请码仍可用
Checks-Index: v1
Tags: bug, code:go

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go" --files "backend/handlers/registration_helpers.go,backend/handlers/auth.go,backend/handlers/referral_deleted_filter_3590_test.go,scripts/verify-3590.sh,docs/evidence/3590/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。
> * `WARN:CHECK_CAP` dropped（按 selector 上限丢弃，逐项登记、不静默忽略）：`import-removal.md`、`reachability.md`、`silent-error-check.md`、`test-and-audit-card.md`、`contract-check.md`、`external-api-check.md`、`e2e-replay-assertion.md`、`replay-equivalence.md`、`core-doc-check.md`、`core-update-audit.md`、`design-doc-coverage.md`、`db-migration-check.md`、`migration-audit.md`、`evidence-provenance.md`、`multi-node-collaboration.md`。
> * `WARN:CHECK_UNKNOWN_TAG`：无（标签仅 `bug` / `code:go`；`status:todo` 为状态标签，不作为 task tag 传入 selector）。
> * 未选中模块按内联最小步骤承担并登记：`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit`（本单仅修正既有推荐人查询过滤，不改 API/功能/UI 契约，核心文档无冲突、无 Core Update）；`SKIP:CHECK_NOT_SELECTED design-doc-coverage`（不新增设计文档条目）；`SKIP:CHECK_NOT_SELECTED db-migration-check`（无模型/DDL/迁移改动）；`SKIP:CHECK_NOT_SELECTED contract-check`（无结构性契约/模型结构/API 契约变更）；`SKIP:CHECK_NOT_SELECTED external-api-check`（无外部 API 调用变更）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（不新增外部调用或错误分支，沿用既有错误处理）；`SKIP:CHECK_NOT_SELECTED evidence-provenance`（`scripts/verify-3590.sh` 使用 `scripts/verify-lib.sh` provenance 与 `evidence.json`）；`SKIP:CHECK_NOT_SELECTED frontend-diag`（非前端运行时报错类任务，无 Console JS error）；`SKIP:CHECK_NOT_SELECTED enum-validation`（不新增硬编码枚举值；复用既有 `status` 字符串 `deleted`）；`SKIP:CHECK_NOT_SELECTED reachability`（纯查询谓词修复，新增 helper 由两条已存在注册路径直接调用，无新增不可达入口）。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / selector / plan-lint；未运行 `go build/test`、`npm`、`make`、全量 pre-ready、不创建 worktree、不连库。重命令与证据在 `/work` 由 heavy 结点生成。

---

### 0. 目标（一句话）

修复推荐关系/推荐奖励按 `ref_code` 查推荐人时未排除软删/注销账号的问题：`grantRegistrationRewards` 与 `PostRegister` 两处注册路径统一走同一 live-referrer helper（`deleted_at IS NULL AND status <> 'deleted'`），确保旧 `deleted` 账号的 `ref_code` 不再建立 `Referral`、不再发放推荐奖励批次/积分流水，正常 active 推荐人行为不变。

---

### 1. 现状核对（Analyze 只读扫描 `HEAD`）

| # | 事实 | 位置 / 命令 | 结论 |
|---|------|-------------|------|
| 1 | `grantRegistrationRewards` 在 `form.Ref != ""` 时执行 `db.Where("ref_code = ?", form.Ref).First(&referrer)`，无 `deleted_at IS NULL` / `status` 过滤；命中后创建 `Referral`、`CreatePointsBatch(..., referrer.ID, ...)` 与 `PointsTransaction{UserID: referrer.ID}` | `backend/handlers/registration_helpers.go:193-221` | 旧 deleted 账号的 `ref_code` 仍可被解析为推荐人并领取推荐奖励 |
| 2 | `PostRegister` 内联重复同一查询 `h.db.Where("ref_code = ?", req.Ref).First(&referrer)`，同样无过滤，命中后建 `Referral` + 奖励批次 + 积分流水 | `backend/handlers/auth.go:671-697` | 与 `grantRegistrationRewards` 同缺陷，且两处 predicate 各写一份 |
| 3 | `models.User.DeletedAt` 是普通 `*time.Time`（非 `gorm.DeletedAt`），GORM 默认作用域不会自动追加 `deleted_at IS NULL`；自助注销同时写 `deleted_at=now()` 与 `status='deleted'`，且保留原 `ref_code` | `backend/models/models.go:53-54`；`backend/handlers/user_account_cancel.go:52,432-438` | 必须显式过滤；只过滤 `deleted_at` 不足以防 `status='deleted'` 但 `deleted_at IS NULL` 的脏行，只过滤 `status` 不足以防仅写 `deleted_at` 的历史软删行 |
| 4 | 推荐码列存在部分唯一索引 `idx_users_ref_code ON users(ref_code) WHERE ref_code IS NOT NULL AND ref_code <> ''` | `backend/database/migrations/20260711001_create_referrals_table.up.sql:1-2` | 同一非空 `ref_code` 在库中至多一行，不需要额外排序；但仍需同时校验两个 live 条件以覆盖脏数据 |
| 5 | `grantRegistrationRewards` 调用方：`syncLocalUserAndRewards`（两阶段注册建户）与 `activateReservedLocalUser`（预占用户激活），二者由 `completeRegistrationFromSession`（支付回调）驱动 | `backend/handlers/registration_helpers.go:137,144-169,241,414-473`；`backend/handlers/wechatpay_callback.go:370` | 修复 helper 同时覆盖两阶段注册建户与预占激活两条路径 |
| 6 | `PostRegister` 路由为 `POST /api/auth/register` | `backend/main.go:188` | 无新增/修改端点，不改请求/响应契约 |
| 7 | 既有测试 `TestPostRegister_RefConsumption` 与 `TestGiftRegistration` 的推荐人均为 active 且无 deleted 行；未覆盖「deleted 用户持 ref_code + 新用户用该 ref 注册」 | `backend/handlers/auth_test.go:280-360`；`backend/handlers/gift_registration_test.go:26-140` | 需新增缺陷定向 Go 测试（含 status-only / deleted_at-only 负例），并以 deleted 推荐人做确定性红绿 |
| 8 | 相关邻居已按 live predicate 过滤（如 `iam_proxy.go`、`user_staff.go`、`user_account_cancel.go:235`）；`referral.go` 的 `GetPromoQR` / `ListReferrals` 按 `iam_sub` 查本人，不参与按 `ref_code` 解析推荐人 | `backend/handlers/referral.go:32-110`；`backend/handlers/iam_proxy.go:1095` | 本单只改 Issue 点名的两处 `ref_code` 推荐人解析，不动其他邻居 |

---

### 2. 口径设计（实现前锁定）

#### D1 统一 live-referrer helper

在 `backend/handlers/registration_helpers.go` 新增唯一查询出口：

```go
// findActiveReferrerByRefCode returns the live referrer holding refCode, or nil.
// #3590: models.User.DeletedAt is a plain *time.Time (not gorm.DeletedAt), so
// GORM does not add deleted_at IS NULL automatically; both registration paths
// must use this helper instead of inline ref_code queries.
func findActiveReferrerByRefCode(db *gorm.DB, refCode string) *models.User {
	if refCode == "" {
		return nil
	}
	var referrer models.User
	if err := db.Where("ref_code = ? AND deleted_at IS NULL AND status <> ?", refCode, "deleted").
		First(&referrer).Error; err == nil {
		return &referrer
	}
	return nil
}
```

- predicate 固定为 `ref_code = ? AND deleted_at IS NULL AND status <> 'deleted'`，同时覆盖：软删行（`deleted_at` + `status='deleted'`）、仅 `status='deleted'` 的脏行、仅写 `deleted_at` 的历史软删行。
- `refCode == ""` 返回 nil，与两处调用方的 `Ref != ""` 前置判断一致；DB 查询失败返回 nil（维持原 `First(...).Error == nil` 的「查无推荐人则跳过」语义，不涉及外部 API 静默吞错）。
- `backend/handlers/auth.go` 的 `PostRegister` 与 `backend/handlers/registration_helpers.go` 的 `grantRegistrationRewards` 都改为调用该 helper；其他逻辑（`Referral` 字段、奖励金额、`PointsTransaction`、描述文案）保持不变。

#### D2 注销流程不清理 `ref_code`（Out of Scope）

Issue 的「可选：注销时清空/随机化 `ref_code`」不在本单实现，已在 `Out of Scope` 与 Decision Lock 明确：推荐人解析的权威修复在查询层 helper；清空/轮换 `ref_code` 会改动 `#3168` 自助注销的本地写入契约（`user_account_cancel.go:432-438` 的更新字段集合与既有验收断言），需独立 Issue 评估。修复后旧码即使保留也无法解析为推荐人（同时 `referral.go` 的本人展示接口要求已注销账号无法登录访问）。

#### D3 范围边界

- 不新增/修改 HTTP 端点、请求/响应 schema、DB 模型/列、迁移、权限或前端。
- 不改变 `obsolete` / `disabled` / `inactive` 等其他用户状态的推荐人可用性语义（Issue 只点名 `deleted_at` 与 `status='deleted'`；若需收紧另立 Issue）。
- 不修改 `referral.go`、`iam_proxy.go`、`user_staff.go`、`user_account_cancel.go` 等邻居。
- 不改核心文档（`docs/spec/api/api.md`、`features.md`、`ui.md` 未定义该内部查询过滤，无 `[Core Update Required]`）。

#### D4 测试与红绿要求

新增 `backend/handlers/referral_deleted_filter_3590_test.go`（`testfixtures.SetupTestDB(t)` + `testutil.SetDB(t, db)`，禁止裸 `gorm.Open`/`sql.Open`、禁止局部 DDL/TRUNCATE，遵循测试夹具契约 `scripts/check-test-fixtures.sh`；夹具辅助函数按 `seed*` / `setup*` 命名并使用 `t.Cleanup` 语义的安全写法；不使用 `//go:build` 绕过）：

- `TestReferralDeletedFilter3590PostRegister`（`POST /api/auth/register` 真实 handler 入口；stdout/t.Logf 输出 R1 tokens）：
  1. deleted-both 推荐人（`Status:"deleted"` + `DeletedAt:&now`，`RefCode` 唯一）→ 新用户注册 200 / code 20000；新用户落库；`referrals` 中该 referee 行数 0；该 deleted 推荐人 `referral_reg` 积分流水 0 且余额 0（基线上会建 `Referral` + 奖励批次/流水 → 确定性红）。
  2. status-only deleted 推荐人（`Status:"deleted"`，`DeletedAt:nil`）→ 同上拒绝，证明 `status <> 'deleted'` 不可省。
  3. deleted_at-only 推荐人（`Status:"active"`，`DeletedAt:&now`）→ 同上拒绝，证明 `deleted_at IS NULL` 不可省。
  4. active 推荐人（`Status:"active"`，`DeletedAt:nil`）→ 正常建立 `Referral{ReferrerID: active.ID, RefereeID: newUser.ID, RefCode: ...}`，推荐人获得 `referral_reg` 流水 1 条与 5000 分（level 1 `GiftPolicy.ReferralRegPoints=50`），回归正向路径。
- `TestReferralDeletedFilter3590GrantRewards`（两阶段注册共用 helper 入口 `syncLocalUserAndRewards` → `grantRegistrationRewards`；输出 R2 tokens）：
  1. deleted 推荐人持 `ref_code`，新用户表单带该 `ref` 走 `syncLocalUserAndRewards` → 新用户正常创建；该 referee 无 `Referral` 行；deleted 推荐人无 `referral_reg` 流水且余额 0（基线确定性红）。
  2. active 推荐人持 `ref_code` → `Referral` 行与 `referral_reg` 流水正常建立、余额 5000。
- 每个用例独立 `SetupTestDB` 重置；注册请求使用随机手机号/邮箱后缀（`uuid` 片段）避免共享测试库唯一索引冲突；各推荐人 `ref_code` 使用不同随机 8 位码避免部分唯一索引冲突；断言直接查 `referrals`、`points_transactions`、`model.PointBatch` 余额与 `referral_reg` 金额。
- 红绿实证：在未修改的生产代码（基线）上运行新测试，deleted 推荐人子用例必须 FAIL（baseline 建出 `Referral`/奖励；R1/R2 对应拒绝 token 为 0），修复后全绿。

#### D5 证据 runner 与合同

- 新增 `scripts/verify-3590.sh`：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3590`，末行 `verify_lib_finish 3590`；支持 `r1`、`r2`、`r3`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3590/R*.txt`；`verify_lib_dirty` 排除 `docs/evidence/3590` 与 `tmp`（与既有 runner 口径一致）。
  - `r1`：`cd backend && go test ./handlers -run '^TestReferralDeletedFilter3590PostRegister$' -count=1 -v`；断言并输出 R1 tokens；产物 `docs/evidence/3590/R1-postregister-deleted-ref.txt`。
  - `r2`：`cd backend && go test ./handlers -run '^TestReferralDeletedFilter3590GrantRewards$' -count=1 -v`；断言并输出 R2 tokens；产物 `docs/evidence/3590/R2-grant-rewards-deleted-ref.txt`。
  - `r3`：`cd backend && go build ./...` + 定向既有推荐/注册回归测试（`TestPostRegister_RefConsumption`、`TestGiftRegistration`）+ `bash scripts/check-test-fixtures.sh` + 源码静态守护（`registration_helpers.go` 含 `findActiveReferrerByRefCode` 与 `deleted_at IS NULL`/`status <>`；`auth.go` 与 `grantRegistrationRewards` 均调用该 helper；`auth.go`/`registration_helpers.go` 无未过滤 `Where("ref_code = ?")`；负例副本去掉过滤后检测器必须判红）；产物 `docs/evidence/3590/R3-build-regression.txt`。
- 不在行级合同运行 `go test ./...`（全量由批次/父 gate 承担）；行级只用 `go build ./...` + 定向 `-run` 测试。

---

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 新用户用旧 deleted 账号的 `ref_code` 注册，推荐关系与奖励落到已注销账号 | 旧账号注销（`deleted_at` + `status='deleted'`）保留 `ref_code`，新账号 `PostRegister` 填该 `ref` | 查询 `Where("ref_code = ?")` 未加 `deleted_at IS NULL`/`status <> 'deleted'`；`DeletedAt` 是 `*time.Time` 不是 `gorm.DeletedAt`，GORM 不自动过滤 | 既有 `TestPostRegister_RefConsumption` / `TestGiftRegistration` 推荐人均 active，无 deleted 行 | `auth.go:673`；`registration_helpers.go:195` | 查询层统一 helper predicate | 基线 deleted-both 用例建出推荐行/流水（R1 拒绝 token 为 0），修复后全拒绝 | R1/R2 fixture 覆盖 deleted-both、status-only、deleted_at-only 与 active；R3 静态守护禁止内联无过滤查询 |
| 两阶段注册（支付回调建户/预占激活）同样把奖励发给 deleted 推荐人 | 用户走 `POST /api/auth/registration-sessions` 并在回调完成注册，表单 `ref` 为旧 deleted 码 | `grantRegistrationRewards` 内联查询同样无过滤 | 两阶段注册相关测试只验证地址/建户，不覆盖 deleted 推荐人 | `registration_helpers.go:195`（经 `syncLocalUserAndRewards:137` / `activateReservedLocalUser:241`） | 同一 helper + `grantRegistrationRewards` 调用 | 基线 R2 deleted 子用例失败；修后 `R2_DELETED_REF_REJECTED=1` | R2 直接经 `syncLocalUserAndRewards` 真实入口测试；R3 静态断言 helper 在两处被调用 |
| 只过滤 `deleted_at IS NULL` 时，仅 `status='deleted'` 的脏行仍可当推荐人 | 存量数据只写 `status='deleted'` 而 `deleted_at` 为空 | predicate 缺少 `status <> 'deleted'` | 无 status-only deleted 夹具 | 两处 `ref_code` 查询 | predicate 同时含两个条件并加测试 | 若漏 `status` 条件，R1 status-only 子用例仍失败 | R1 夹具显式构造 `Status:"deleted", DeletedAt:nil` |
| 只过滤 `status <> 'deleted'` 时，`deleted_at` 已写但 `status` 仍为 active 的历史软删行仍可当推荐人 | 历史软删只写 `deleted_at`，或注销写入部分失败留下状态不一致 | predicate 缺少 `deleted_at IS NULL` | 无 deleted_at-only 夹具 | 两处 `ref_code` 查询 | predicate 同时含两个条件并加测试 | 若漏 `deleted_at` 条件，R1 deleted_at-only 子用例仍失败 | R1 夹具显式构造 `Status:"active", DeletedAt:&now` |
| deleted 推荐人继续产生 `referral_reg` 积分批次与 `PointsTransaction` | 查询命中 deleted 行后 `CreatePointsBatch` / `PointsTransaction` 使用 `referrer.ID` | 同上（查询结果选择错误） | 既有测试只断言 active 推荐人收到奖励，未断言 deleted 推荐人余额不变 | `registration_helpers.go:200-218`；`auth.go:680-695` | 查询层修复后下游跳过整段奖励 | 基线 deleted 推荐人余额变为 5000；修后 `pointsBalance=0` 且流水 0 | R1/R2 直接断言 `referrals` 行数、`referral_reg` 流水数、余额为 0 |
| 只修 `grantRegistrationRewards` 漏修 `auth.go` 的 legacy 注册路径，旧码仍可经 `/api/auth/register` 使用 | 两个文件各自维护查询，修一半 | 查询谓词重复、无单一出口 | 两处没有共享断言，只测 helper 不会覆盖 legacy 入口 | `auth.go:673` 与 `registration_helpers.go:195` | 删除内联查询，两处都调用 `findActiveReferrerByRefCode` | 只修 helper 时 R1 仍红；两处复用后 R1/R2 全绿 | R1 走真实 `POST /api/auth/register`；R2 走 helper 路径；R3 静态断言两处调用且无裸 `Where("ref_code = ?")` |
| active 推荐人路径被过滤条件误伤，正常推荐关系/奖励失效 | 新增过滤 predicate 写错（如漏括号/条件过严）影响 active 行 | 过滤条件错误或 helper 调用逻辑回归 | 既有 `TestPostRegister_RefConsumption` / `TestGiftRegistration` 可跑但新测试需显式断言 active | 两处 `ref_code` 查询 | helper 仅排除 deleted，不放宽/收紧其他状态；R1/R2/R3 正向断言 | 若误伤 active，R1/R2 active 子用例失败且既有回归失败 | R1/R2 正向 active 用例 + R3 定向既有回归 `TestPostRegister_RefConsumption` / `TestGiftRegistration` |
| 修复范围误扩到注销流程（清空 `ref_code`）破坏 `#3168` 既有契约 | 顺手修改 `user_account_cancel.go` 更新字段 | 将 Issue 可选建议当必做，扩大跨契约变更 | 注销测试断言更新字段/响应，但非本单目标 | `user_account_cancel.go:432-438` | 本单不修改注销流程，查询层已阻断旧码解析 | 不修改 `user_account_cancel.go`；R3 回归集合保持绿 | Out of Scope 与 D2 明确记录，需另行 Issue 评估 |
| 共享测试库中重复手机号/邮箱或 `ref_code` 唯一索引导致测试互相污染 | 新测试夹具使用固定常量或与其余用例同库并行 | 测试夹具隔离不足 | 既有测试使用固定 UUID/手机号且串行执行 | 新测试文件夹具 | 每个用例独立 `SetupTestDB` + 随机后缀/唯一 ref_code | 修复后 R1/R2 重复执行均稳定绿 | `testfixtures.SetupTestDB(t)` 重置 + 随机 `uuid` 后缀；遵循 `scripts/check-test-fixtures.sh` |

---

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `PostRegister` 路径的 `ref_code` 推荐人解析经统一 helper 过滤 live 用户；deleted（both / status-only / deleted_at-only）不建立推荐关系、不发奖励，active 正常建立 | `backend/handlers/auth.go`、`backend/handlers/registration_helpers.go`、`backend/handlers/referral_deleted_filter_3590_test.go`、`scripts/verify-3590.sh` | `bash scripts/verify-3590.sh r1`（`cd backend && go test ./handlers -run '^TestReferralDeletedFilter3590PostRegister$' -count=1 -v`；真实 `POST /api/auth/register`） | deleted-both/status-only/deleted_at-only 推荐人持唯一 `ref_code`；active 推荐人持 `ref_code`；新用户注册带 `ref` | backend（Go handler，testfixtures DB） | `R1_DELETED_BOTH_REJECTED=1` `R1_STATUS_ONLY_REJECTED=1` `R1_DELETED_AT_ONLY_REJECTED=1` `R1_ACTIVE_REF_ACCEPTED=1` `R1_GO_TEST_EXIT=0` `R1_OK=1`；负例：deleted 推荐人产生 `Referral`/`referral_reg` 流水/余额非 0，或 active 未建立推荐 → 对应 token 0 | `bash scripts/verify-3590.sh r1` → `docs/evidence/3590/R1-postregister-deleted-ref.txt` |
| R2 两阶段注册共用 helper 入口 `syncLocalUserAndRewards` → `grantRegistrationRewards`：deleted 推荐人拒绝，active 正常 | `backend/handlers/registration_helpers.go`、`backend/handlers/referral_deleted_filter_3590_test.go`、`scripts/verify-3590.sh` | `bash scripts/verify-3590.sh r2`（`cd backend && go test ./handlers -run '^TestReferralDeletedFilter3590GrantRewards$' -count=1 -v`；经 `syncLocalUserAndRewards` → `grantRegistrationRewards`） | deleted 推荐人（`Status:"deleted"` + `DeletedAt:&now`）与 active 推荐人各持唯一 `ref_code`；新用户表单 `Ref` 分别指向二者 | backend（Go handler，testfixtures DB） | `R2_DELETED_REF_REJECTED=1` `R2_ACTIVE_REF_ACCEPTED=1` `R2_GO_TEST_EXIT=0` `R2_OK=1`；负例：deleted 推荐人建立 `Referral`/收到奖励或 active 未建立推荐 → 对应 token 0 | `bash scripts/verify-3590.sh r2` → `docs/evidence/3590/R2-grant-rewards-deleted-ref.txt` |
| R3 `go build ./...` + 既有推荐/注册定向回归 + 测试夹具守卫 + 两处查询静态守护（helper 存在且双调用方复用、无未过滤 `Where("ref_code = ?")`） | `backend/handlers/auth.go`、`backend/handlers/registration_helpers.go`、`scripts/verify-3590.sh` | `bash scripts/verify-3590.sh r3`（`cd backend && go build ./...` + `cd backend && go test ./handlers -run` 定向回归 + `bash scripts/check-test-fixtures.sh` + 源码 grep 断言） | fix commit 后干净工作树、`backend/go.mod`、Go 依赖可用；负例为临时副本去掉 helper 过滤/恢复裸查询时静态检测必须判红 | backend（Go 构建、夹具守卫与静态） | `R3_BUILD_EXIT=0` `R3_REGRESSION_EXIT=0` `R3_FIXTURE_GUARD_EXIT=0` `R3_HELPER_FILTER_PRESENT=1` `R3_BOTH_CALLERS_USE_HELPER=1` `R3_UNFILTERED_REF_QUERY=0` `R3_NEG_DETECTOR=1` `R3_OK=1`；负例：build 失败、既有回归失败、夹具守卫失败、helper 缺过滤、任一调用方未用 helper、仍有裸查询或负例副本检测器未判红 → 对应 token 反向 | `bash scripts/verify-3590.sh r3` → `docs/evidence/3590/R3-build-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | Go 定向 handler 测试（testfixtures DB + 真实 `POST /api/auth/register`），覆盖 deleted-both/status-only/deleted_at-only/active |
| R2 | command | Go 定向 helper 测试（`syncLocalUserAndRewards` → `grantRegistrationRewards` 生产路径），覆盖 deleted 拒绝与 active 建立 |
| R3 | command | `go build ./...` + 既有推荐/注册定向回归 + `scripts/check-test-fixtures.sh` + 源码静态守护与负例检测 |

---

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | testfixtures DB 重置；`GiftPolicy{LevelID:1,ReferralRegPoints:50,IsActive:true}`；推荐人四类：deleted-both（`Status:"deleted"`, `DeletedAt:now`, 唯一 `RefCode`）、status-only（`Status:"deleted"`, `DeletedAt:nil`）、deleted_at-only（`Status:"active"`, `DeletedAt:now`）、active（`Status:"active"`, `DeletedAt:nil`），均带 `MembershipLevelID=1`；每个子用例独立 mock IAM 与新手机号/邮箱 | `POST /api/auth/register` 真实 `PostRegister`（runner `bash scripts/verify-3590.sh r1`） | `docs/evidence/3590/R1-postregister-deleted-ref.txt` | `R1_DELETED_BOTH_REJECTED=1` `R1_STATUS_ONLY_REJECTED=1` `R1_DELETED_AT_ONLY_REJECTED=1` `R1_ACTIVE_REF_ACCEPTED=1` `R1_GO_TEST_EXIT=0` `R1_OK=1`；首行 provenance；末行 `RESULT: PASS`；正向断言 deleted 推荐人 `referrals` 0 行 / `referral_reg` 流水 0 / 余额 0，active 推荐人 `referrals` 1 行 / 流水 1 条金额 5000 分 / 余额 5000 分 | deleted-both/status-only/deleted_at-only 任一命中并建 `Referral` 或奖励（对应 `*_REJECTED=0`）；active 未建立推荐（`R1_ACTIVE_REF_ACCEPTED=0`）；测试非 0（`R1_GO_TEST_EXIT` 非 0） |
| R2 | testfixtures DB 重置；`GiftPolicy{LevelID:1,ReferralRegPoints:50,IsActive:true}`；deleted 推荐人（`Status:"deleted"`, `DeletedAt:now`, 唯一 `RefCode`）与 active 推荐人（`Status:"active"`, `DeletedAt:nil`, 唯一 `RefCode`）；`registerForm` 带随机手机号/邮箱与对应 `Ref`，经 `syncLocalUserAndRewards(db, iamUserID, tenantID, orgID, openid, form)` | `syncLocalUserAndRewards` → `grantRegistrationRewards`（两阶段注册建户/预占激活共用路径；runner `bash scripts/verify-3590.sh r2`） | `docs/evidence/3590/R2-grant-rewards-deleted-ref.txt` | `R2_DELETED_REF_REJECTED=1` `R2_ACTIVE_REF_ACCEPTED=1` `R2_GO_TEST_EXIT=0` `R2_OK=1`；首行 provenance；末行 `RESULT: PASS`；deleted 推荐人 `referrals` 0 / 流水 0 / 余额 0，active 推荐人 `referrals` 1 / 流水 1 条金额 5000 分 / 余额 5000 分 | deleted 推荐人建立 `Referral` 或收到奖励（`R2_DELETED_REF_REJECTED=0`）；active 未建立（`R2_ACTIVE_REF_ACCEPTED=0`）；测试非 0（`R2_GO_TEST_EXIT` 非 0） |
| R3 | fix commit 后干净工作树、`backend/go.mod`；既有回归测试集 `TestPostRegister_RefConsumption`、`TestGiftRegistration`；`scripts/check-test-fixtures.sh`；源码 `backend/handlers/auth.go` 与 `backend/handlers/registration_helpers.go`；负例为临时副本把 helper 过滤去掉/恢复裸 `Where("ref_code = ?")` 时静态检测必须判红 | `bash scripts/verify-3590.sh r3`（`cd backend && go build ./...` + 定向 `go test ./handlers -run` + 夹具守卫 + 源码 grep） | `docs/evidence/3590/R3-build-regression.txt` | `R3_BUILD_EXIT=0` `R3_REGRESSION_EXIT=0` `R3_FIXTURE_GUARD_EXIT=0` `R3_HELPER_FILTER_PRESENT=1` `R3_BOTH_CALLERS_USE_HELPER=1` `R3_UNFILTERED_REF_QUERY=0` `R3_NEG_DETECTOR=1` `R3_OK=1`；首行 provenance；末行 `RESULT: PASS` | `go build` 非 0（`R3_BUILD_EXIT` 非 0）；既有回归非 0（`R3_REGRESSION_EXIT` 非 0）；夹具守卫非 0（`R3_FIXTURE_GUARD_EXIT` 非 0）；helper 缺 `deleted_at IS NULL`/`status <>`（`R3_HELPER_FILTER_PRESENT=0`）；任一调用方未复用 helper（`R3_BOTH_CALLERS_USE_HELPER=0`）；仍有裸查询（`R3_UNFILTERED_REF_QUERY=1`）；负例检测器未判红（`R3_NEG_DETECTOR=0`） |

### Assertions

- headers：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`。
- title/section order：Verification Matrix → Evidence Types → G0 Golden Acceptance → Artifact Provenance → Evidence Contract → Input Truth & Tool Preflight → Decision Lock → Out of Scope → Files → Workload。
- row count：矩阵 3 行、合同 3 行（ID 恰为 `R1`..`R3`，1:1）。
- provenance：`commit` = 本单 fix commit；`dirty=false`（产物先写 `tmp/` 再 `cp` 到 `docs/evidence/3590/`；verify 脚本对 `docs/evidence/3590` 的重新生成不计 dirty）。
- negative：基线生产代码上新测试必须判红（deleted 推荐人仍被解析、建立推荐/发奖励）；R3 静态检测的负例副本必须判红。
- 禁止出现：产物内 `RESULT: FAIL`、`MISMATCH`、`ERROR`（runner 自检异常必须使对应行 FAIL）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3590/R1-postregister-deleted-ref.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3590/R2-grant-rewards-deleted-ref.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3590/R3-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3590.sh r1` | `docs/evidence/3590/R1-postregister-deleted-ref.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`verify_lib_finish` 对账；Go 定向测试输出 `R1_DELETED_BOTH_REJECTED=1` `R1_STATUS_ONLY_REJECTED=1` `R1_DELETED_AT_ONLY_REJECTED=1` `R1_ACTIVE_REF_ACCEPTED=1` `R1_GO_TEST_EXIT=0` `R1_OK=1` | 6 个 token 取上述值 | deleted-both/status-only/deleted_at-only 任一命中 → 对应 `*_REJECTED=0`；active 未建立推荐 → `R1_ACTIVE_REF_ACCEPTED=0`；测试非 0 → `R1_GO_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3590.sh r2` | `docs/evidence/3590/R2-grant-rewards-deleted-ref.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`verify_lib_finish` 对账；Go 定向测试输出 `R2_DELETED_REF_REJECTED=1` `R2_ACTIVE_REF_ACCEPTED=1` `R2_GO_TEST_EXIT=0` `R2_OK=1` | 4 个 token 取上述值 | deleted 推荐人建立推荐或收到奖励 → `R2_DELETED_REF_REJECTED=0`；active 未建立推荐 → `R2_ACTIVE_REF_ACCEPTED=0`；测试非 0 → `R2_GO_TEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3590.sh r3` | `docs/evidence/3590/R3-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`verify_lib_finish` 对账；`R3_BUILD_EXIT=0` `R3_REGRESSION_EXIT=0` `R3_FIXTURE_GUARD_EXIT=0` `R3_HELPER_FILTER_PRESENT=1` `R3_BOTH_CALLERS_USE_HELPER=1` `R3_UNFILTERED_REF_QUERY=0` `R3_NEG_DETECTOR=1` `R3_OK=1` | 8 个 token 取上述值 | `go build` 失败 → `R3_BUILD_EXIT` 非 0；既有回归失败 → `R3_REGRESSION_EXIT` 非 0；夹具守卫失败 → `R3_FIXTURE_GUARD_EXIT` 非 0；helper 缺过滤 → `R3_HELPER_FILTER_PRESENT=0`；调用方未复用 → `R3_BOTH_CALLERS_USE_HELPER=0`；裸查询残留 → `R3_UNFILTERED_REF_QUERY=1`；负例检测器未判红 → `R3_NEG_DETECTOR=0`；行级执行全量套件 → 不允许（P20 `E_LOCAL_FULL_SUITE`） | dev |

### Input Truth & Tool Preflight

- Source of truth：Issue #3590 正文 + `HEAD` 源码（`backend/handlers/registration_helpers.go:193-221`、`backend/handlers/auth.go:671-697`、`backend/models/models.go:53-54`、`backend/handlers/user_account_cancel.go:52,432-438`、`backend/database/migrations/20260711001_create_referrals_table.up.sql:1-2`）。
- 差异核对（只读，analyze 已执行）：
  - `grep -rn "ref_code" backend/handlers --include='*.go'` → 生产代码引用：`auth.go:652,673,677`、`registration_helpers.go:171,195,199`、`referral.go:37,61,107`；本单只改两处按 `ref_code` 查推荐人的逻辑（`auth.go:673`、`registration_helpers.go:195`）。
  - `grep -rn 'Where("ref_code = ?"' backend/handlers` → 命中两处未过滤查询；修复后仅剩 helper 内的过滤查询。
  - `sed -n '185,225p' backend/handlers/registration_helpers.go`、`sed -n '665,705p' backend/handlers/auth.go` → 确认两处都在命中后创建 `Referral`/`CreatePointsBatch`/`PointsTransaction`。
  - `bash scripts/api-endpoint-check.sh --check docs/evidence/3590/plan.md` → `UNKNOWN=0` 且 `TOTAL>0`（端点 `POST /api/auth/register` 在 `backend/main.go:188` 注册）。
  - 核心文档一致性：`AGENTS.md ## Core Documents` 中的 `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/ui/ui.md` 等未定义推荐关系解析的内部 deleted 过滤；本单不改 API/UI/权限契约，无冲突、无 `[Core Update Required]`。
- 工具前置：Go 模块目录 `backend`（`backend/go.mod`）；测试夹具 `backend/handlers/testfixtures.SetupTestDB`、`testutil.SetDB`；测试命令均经 `scripts/verify-3590.sh` 在 heavy 结点经 `heavy-run.sh --scope host` 执行；禁止裸连接/DDL/TRUNCATE（`scripts/check-test-fixtures.sh`）。缺 Go/依赖 → runner exit 2（基础设施错误，不得判 PASS）。
- 工具盲区：本单为后端查询层修复，不涉及 UI 渲染、迁移、端点 schema；`go test` 定向测试不跑全量 suite（全量由批次/父 gate 承担）；预生产/线上无实际触发数据（Issue 已记录 deleted 用户 3 个、同标识重复 0 组），行为由 testfixtures DB 夹具证明；测试库为共享测试库，夹具手机号/邮箱/ref_code 使用随机后缀避免唯一索引冲突。
- 损坏输入/失败出口：`ref` 为空或缺失 → 两处调用方既有 `Ref != ""` 判断跳过推荐逻辑；`ref` 仅命中 deleted 行 → helper 返回 nil，不创建 `Referral`/不建奖励批次/不写积分流水；`ref` 等于新用户自己的 `ref_code` → 既有 `Ref != refCode` 判断跳过；DB 查询错误沿用既有「未找到推荐人」跳过语义（不写任何推荐/奖励行）。

### Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 推荐人查询 predicate 统一为 `ref_code = ? AND deleted_at IS NULL AND status <> 'deleted'`；`findActiveReferrerByRefCode` 为唯一查询出口，`PostRegister` 与 `grantRegistrationRewards` 均复用之 | Architect | Issue #3590 建议修复 + 源码事实 1/2/3/4 | 若发现需排除 `obsolete`/`disabled`/`inactive` → 另立 Issue（见 Out of Scope），不在本单扩面 |
| D2 注销流程不新增 `ref_code` 清空/轮换；`user_account_cancel.go` 的本地更新字段集合保持不变 | Architect | Issue 将「注销时清空/随机化 ref_code」标为可选；D2 口径 + #3168 既有契约边界 | 若产品要求清理旧码展示/存储 → 另立 Issue 评估 `#3168` 契约，不阻塞本单查询层修复 |
| D3 不新增/修改 HTTP 端点、请求/响应 schema、DB 模型/列、迁移、权限、前端与核心文档；无 Core Update | Architect | 事实 5/6 + 核心文档扫描无冲突 | 若审计要求同步核心文档 → 回 Architect 补 `## Core Update`，不在实现中擅自扩面 |
| D4 红绿判据：deleted-both / status-only / deleted_at-only 推荐人用例在基线必然失败（基线无过滤会建 `Referral`/奖励），修复后全绿；不得仅用 active-only 断言 | Architect | 事实 7；`R1_*_REJECTED` / `R2_DELETED_REF_REJECTED` 为确定性负例 | 若新测试在基线仍全绿 → 视为测试无效，不得 accept |
| D5 证据合同 3 行（R1–R3）一一映射矩阵；产物仅 `docs/evidence/3590/R*.txt`；runner 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3590` 收尾；`evidence.json` 在 fix commit 后干净树生成并写入实际读取的 5 模块 `checks_applied`（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`enum-validation.md`） | Architect | verification-matrix §2.1/§2.3 + #3046 | 缺行/缺负例/产物落 tmp → P12/P6 FAIL，不得 accept |
| D6 行级只跑 `go build ./...` + 定向 `-run` 测试，不跑全量 `go test ./...`；全量回归由批次/父 gate 承担 | Architect | 轻/重边界与 #2651 吞吐规则 | 若审计要求全量 → 交父/批次 gate，不在本单行级执行 |
| D7 测试夹具遵循契约：`testfixtures.SetupTestDB(t)` + `testutil.SetDB(t, db)`，禁止 `gorm.Open`/`sql.Open`/局部 DDL/TRUNCATE；夹具辅助函数命名 `seed*`/`setup*` | Architect | 测试夹具契约（`scripts/check-test-fixtures.sh`） | 夹具守卫失败 → R3 非 0，不得 ready |

### Out of Scope

- 注销流程中清空/随机化 `ref_code`（`backend/handlers/user_account_cancel.go`）：Issue 标为可选；本单以查询层 helper 阻断旧码解析，另立 Issue 评估 `#3168` 契约变更。
- `obsolete` / `disabled` / `inactive` 等其他用户状态的推荐人可用性语义调整（若需收紧另立 Issue）。
- 修改推荐奖励金额/比例、积分批次规则或 `referral.go` 的本人推荐码/推荐列表接口逻辑。
- `iam_proxy.go`、`user_staff.go`、`user_account_cancel.go:235` 等已过滤邻居查询。
- 存量 deleted 用户数据修复、DB 写入/回填、批量删除/合并（红线禁止 AI 自行改库；本单只修代码查询）。
- HTTP 端点/schema、DB 模型、迁移文件、权限、前端页面与 `docs/spec/*` 核心文档（无 Core Update）。
- 预生产/线上数据复验、真机/部署侧验证（本单只提供 testfixtures DB + Go 定向测试证据；如后续需要线上数据核对，由验收/运维侧执行）。
- 未选中检查模块按内联最小步骤登记：`SKIP:CHECK_NOT_SELECTED frontend-diag`（无前端 runtime error）、`SKIP:CHECK_NOT_SELECTED enum-validation`（无新增枚举值）、`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` / `design-doc-coverage` / `db-migration-check` / `migration-audit` / `contract-check` / `external-api-check` / `silent-error-check` / `reachability` / `evidence-provenance` / `import-removal` / `test-and-audit-card` / `e2e-replay-assertion` / `replay-equivalence` / `multi-node-collaboration`（见头部说明）。

### Files（变更文件清单）

实现：

- `backend/handlers/registration_helpers.go`
- `backend/handlers/auth.go`

测试与脚本：

- `backend/handlers/referral_deleted_filter_3590_test.go`
- `scripts/verify-3590.sh`

证据：

- `docs/evidence/3590/plan.md`
- `docs/evidence/3590/R1-postregister-deleted-ref.txt`
- `docs/evidence/3590/R2-grant-rewards-deleted-ref.txt`
- `docs/evidence/3590/R3-build-regression.txt`
- `docs/evidence/3590/evidence.json`
- `docs/evidence/3590/pre-ready-3590.json`

### Workload

- Size: M
- Basis: 2 个后端 handler 文件查询修复 + 1 个定向 Go 测试文件 + 1 个 verify runner + 3 条 Evidence Contract 行（R1–R3）；无迁移/无新端点/无外部依赖；按 rubric「3–5 文件或 tests/docs，2–4 evidence rows」为 M
- Confidence: high

*Model: DeepSeek V4.1 Flash 1214*

