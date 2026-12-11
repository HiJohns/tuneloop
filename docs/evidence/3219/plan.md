## Accepted Plan (Rev 1)

Issue: #3219 — [Follow-up] handlers 包全量 go test 因 users.iam_sub 唯一约束冲突而红：reset_password
Checks-Index: v1

Tags: code:go, code:test, followup:acceptance

Rev 1 依据：Follow-up 正文（`## Follow-up of #3207`，fingerprint `e8150dda01e2`）+ 本单只读核对（origin/develop 测试夹具与测试库生命周期）。本单只修**测试夹具隔离**（空 `iam_sub` 是全局唯一槽位），不改产品语义、不改迁移、不改唯一索引。

### 0. 事实口径（只读核对，2026-12-08）

| 事实 | 证据（可复现） |
|------|----------------|
| `users.iam_sub` 上存在**唯一**索引：空串 `''` 是一个值，会占唯一槽位 | `backend/database/migrations/038_add_users_iam_sub.up.sql:2`（`CREATE UNIQUE INDEX users_iam_sub_key ON users(iam_sub)`）；`backend/database/migrations/001_initial_schema.up.sql:3`（`iam_sub VARCHAR(255) UNIQUE NOT NULL`） |
| 产品语义：`IAMSub == ""` = 「尚未与 IAM 同步（未激活）」，该分支有独立业务结果 | `backend/handlers/user_staff.go:737-740`（`if user.IAMSub != ""` → 40001 already activated），`:750-762`（归属缺失 → 40002） |
| 测试库 = 模板库克隆 + 逐用例 `TRUNCATE`；`SetupTestDB` 会清库，`GetTestDB` / `setupUserStaffTest` 不清 | `backend/handlers/main_test.go:160-200`；`backend/handlers/testfixtures/db.go:140-228`；`backend/handlers/user_staff_test.go:24-36` |
| 2527 的 `setup2527` 走 `SetupTestDB`，但夹具每次都留一个 `iam_sub=''` 的 activatable 行 → 永久占用空槽 | `backend/handlers/reset_password_scope_2527_test.go:228-236`（`IAMSub: ""`） |
| 3180 R4 走**不** reset 的 `setupUserStaffTest`，并把另一用户 `iam_sub` 改成 `''` → 抢同一槽位 | `backend/handlers/user_site_transfer_attribution_3180_test.go:300-305`（`Updates(map[string]interface{}{"iam_sub": ""})`） |
| 同进程顺序（2527 先、3180 R4 后）→ `users_iam_sub_key` 23505，R4 失败 | Issue 正文实测（2026-12-08 #3207 fixreview，`TUNELOOP_TEST_DB=tuneloop_test_3207`） |
| 同包用例串行执行（无 `t.Parallel()`），空槽可被单用例独占 | `grep -rn 't.Parallel()' backend/handlers` → 无命中 |
| 既有全量基线全绿（说明当前只有 3180 R4 这一处新增写入形成第二行空 sub） | `docs/evidence/batch/2026-12-03-2949/full-gate.txt`（`FULL_SUITE_EXIT=0 FAIL_COUNT=0 PANIC_COUNT=0`） |

### 1. 修复设计（单一 owner：空 sub 槽协议）

**不新增迁移、不改 `users_iam_sub_key`、不改测试库模板构建**。空串槽按「唯一资源」处理，由 `testfixtures` 提供唯一取用出口：

1. 新增 `backend/handlers/testfixtures/empty_iam_sub.go`
   - `ClaimEmptyIAMSub(t, db, userID) (restore func())`：
     1. 查 `COALESCE(iam_sub,'') = ''` 且 `id <> userID` 的遗留行，逐行停放到 `iam-parked-<uuid>`（Go 侧 `uuid.NewString()` 生成，唯一且非空）→ 释放槽位；
     2. `UPDATE users SET iam_sub = '' WHERE id = ?` 取槽；
     3. 断言全库空槽行**恰好 1 行**（否则 `t.Fatalf`，不静默、不继续）；
     4. 返回**幂等** `restore()`：把目标行恢复为取槽前原值；原值本身为 `''` 时改为唯一占位（避免「归还」后又占槽）。
   - `UseEmptyIAMSub(t, db, userID)`：`t.Cleanup(ClaimEmptyIAMSub(...))` 薄封装（用例一行接入）。
   - 函数注释写清前提与禁令：同包串行执行；只用于「未激活」语义，不得用停放替代产品修复。
2. `backend/handlers/reset_password_scope_2527_test.go`
   - 夹具 `activatable` 改用 `testfixtures.UniqueIAMSub("act2527")`（不再永久占用空槽），字段注释同步为「用例内显式置空」；
   - `TestNeighborPathsNoNilUUID_2527` 在 activate 请求前调用 `testfixtures.UseEmptyIAMSub(t, database.GetDB(), f.activatable)`：仍先命中 40001 检查之后的归属缺失 40002 分支，语义不变。
3. `backend/handlers/user_site_transfer_attribution_3180_test.go`
   - R4 的 `Updates({"iam_sub": ""})` 改为 `testfixtures.UseEmptyIAMSub(t, db, fx.userID)`（先停放遗留行再取槽，用例结束自动归还）。
4. 新增 `backend/handlers/empty_iam_sub_3219_test.go`：`TestEmptyIAMSubSlot3219`
   - fixture：1 个 tenant（`SeedTenantFK`）+ 2 个非空 sub 用户；
   - 断言 A（红 / 约束真实）：直接第二次写 `''` 必须被 `users_iam_sub_key` 拒绝（用 `logger.Discard` 会话抑制日志噪声）→ `DIRECT_SECOND_BLANK_CONFLICTS=1`；
   - 断言 B（绿 / 协议）：`ClaimEmptyIAMSub` 后目标行 = `''`、遗留行被停放为非空、全库空行 = 1 → `SLOT_PARKED=1`；
   - 断言 C（归还）：`restore()` 后目标行非空、全库空行 = 0 → `SLOT_RESTORED=1`；
   - 断言 D（未弱化索引）：`pg_indexes` 中 `users_iam_sub_key` 仍是 `UNIQUE INDEX` 且定义不含 `WHERE` → `UNIQUE_INDEX_INTACT=1`。
5. 新增 `scripts/verify-3219.sh`（证据 runner，遵循 #3046 约定）
   - `source scripts/verify-lib.sh`；artifact 首行 provenance、末行 `RESULT:`；token 只来自本计划 `### Evidence Contract`；
   - `r1` = Issue 最小复现对；`r2` = `TestEmptyIAMSubSlot3219`；`r3` = 更宽顺序窗口（2527 R10 + 2540 角色映射 6 子用例 + 3180 R4）；
   - 每个模式先断言顶层 `--- PASS:` 计数（零匹配 / 零用例即判红），`go test` 经 `scripts/heavy-run.sh`（host 锁只覆盖单条命令）；
   - 测试库由环境提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `TUNELOOP_TEST_DB`），库不可达直接非 0（禁 skip）。

### 2. 执行顺序（/work）

1. helper + 回归测试；2. 2527 夹具与 R10；3. 3180 R4；4. verify runner；5. 按 r1 → r2 → r3 生成证据（再跑一遍验幂等）；6. 写 `docs/evidence/3219/evidence.json`；7. 跑 `~/.config/opencode/scripts/pre-ready-check.sh`（独立 Issue：P5 承担全量 `go test ./...`）；8. `status:ready`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 2527 夹具不再永久占用空 sub 槽；3180 R4 经 helper 取槽并在用例结束归还 | `backend/handlers/reset_password_scope_2527_test.go`、`backend/handlers/user_site_transfer_attribution_3180_test.go` | `bash scripts/verify-3219.sh r1` | 同进程顺序：2527 先跑，3180 R4 后跑（Issue 最小复现顺序） | backend / Go test / PostgreSQL 测试库 | 两条顶层用例 PASS；`users_iam_sub_key` 23505 计数 0；无 SKIP | `docs/evidence/3219/R1-pair.txt` |
| R2 空 sub 槽协议：停放遗留行、取槽、归还，且唯一索引未被弱化 | `backend/handlers/testfixtures/empty_iam_sub.go`、`backend/handlers/empty_iam_sub_3219_test.go` | `bash scripts/verify-3219.sh r2` | 先直接写空 sub 制造遗留行 → helper 取槽 → restore | backend / Go test / PostgreSQL 测试库 | DIRECT_SECOND_BLANK_CONFLICTS=1、SLOT_PARKED=1、SLOT_RESTORED=1、UNIQUE_INDEX_INTACT=1 | `docs/evidence/3219/R2-helper.txt` |
| R3 空槽不跨用例泄漏：2527 R10 的 claim/restore 循环 + 2540 连续 6 次空 sub 创建 | handlers 包 2527 / 2540 / 3180 用例（仅 2527、3180 改动） | `bash scripts/verify-3219.sh r3` | 同进程顺序：2527 R10 → 2540 角色映射（6 个子用例）→ 3180 R4 | backend / Go test / PostgreSQL 测试库 | 4 个顶层用例 PASS；23505 计数 0 | `docs/evidence/3219/R3-window.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 2527：tenant + siteA/siteB + activatable（`UniqueIAMSub("act2527")`，R10 内取空槽）；3180：`seedAttributionFixture3180` + R4 前 `UseEmptyIAMSub` | `cd backend && go test ./handlers -run` 选择器 `TestSiteTransferUsesDerivedOrg_2527 or TestSiteTransferAttribution3180R4`（由 runner 内部执行） | `docs/evidence/3219/R1-pair.txt`（文本，provenance + token + RESULT） |
| R2 | 1 tenant + 用户 A（遗留空槽）+ 用户 B（目标行）；事件序列：A 置空 → 直接 B 置空（预期冲突）→ `ClaimEmptyIAMSub(B)` → `restore()` | `cd backend && go test ./handlers -run` 选择器 `TestEmptyIAMSubSlot3219`（由 runner 内部执行） | `docs/evidence/3219/R2-helper.txt`（文本） |
| R3 | 2527 R10 / 2540 角色映射（6 子用例，每例一条空 sub 待激活行）/ 3180 R4，同进程顺序执行 | `cd backend && go test ./handlers -run` 选择器 `TestSiteTransferUsesDerivedOrg_2527 or TestNeighborPathsNoNilUUID_2527 or TestActivateUser2540_RoleMapping or TestSiteTransferAttribution3180R4`（由 runner 内部执行） | `docs/evidence/3219/R3-window.txt`（文本） |

### Assertions

- headers：每个 artifact 首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（provenance 断言由 contract-tokens 执行）。
- row count：R1 顶层 `--- PASS:` 恰好 2 条；R3 顶层 `--- PASS:` 恰好 4 条（子用例缩进行不计入）。
- ID set：R1 token 集 `{R1_PAIR_PASS_COUNT, R1_23505_COUNT, R1_PAIR_OK}`；R2 `{R2_DIRECT_SECOND_BLANK_CONFLICTS, R2_SLOT_PARKED, R2_SLOT_RESTORED, R2_UNIQUE_INDEX_INTACT, R2_HELPER_OK}`；R3 `{R3_TOP_LEVEL_PASS, R3_23505_COUNT, R3_WINDOW_OK}`；不得出现计划外 token。
- language：artifact 内说明行使用中文/英文均可，但 token 行与 `RESULT:` 行必须逐字一致。
- derived values：`R*_23505_COUNT` = artifact 中 `users_iam_sub_key` 冲突出现次数（0）；`R1_PAIR_PASS_COUNT` = 顶层 PASS 行数；`R3_TOP_LEVEL_PASS` = 顶层 PASS 行数（4）。
- provenance：artifact 由 fix commit 之后的干净工作树生成（`dirty=false` 只统计产品代码，排除 `docs/evidence/3219` 与 `tmp`）。
- negative：R2 必须证明约束真实存在（直接第二次写空 sub 必被拒绝）——若该断言为 0，说明测试库索引被弱化或模板退化，判红；R1/R3 不得出现 SKIP（`SKIP: test database unavailable` 视为失败）。

## Input Truth & Tool Preflight

- **Source of truth**：① 迁移定义（`001_initial_schema.up.sql:3`、`038_add_users_iam_sub.up.sql:2`）决定「空串占唯一槽位」；② 产品分支（`backend/handlers/user_staff.go:737` 的 `IAMSub != ""`）决定「空串 = 未激活」；③ Issue 正文实测复现（2026-12-08）决定缺陷入口。
- **差异核对**：`/work` 开工前执行 `git fetch origin --prune` 与 `git show origin/develop:backend/handlers/reset_password_scope_2527_test.go`、`git show origin/develop:backend/handlers/user_site_transfer_attribution_3180_test.go`，确认两处夹具与 issue 所引行一致；不一致 → 停止并按 `plan_gap` 回 Architect（不猜行号）。
- **损坏输入拒绝**：测试库不可达 / 模板库构建失败 → `go test` 必须非 0（runner 不使用 `|| true` 吞错，不把 SKIP 当 PASS）；`TUNELOOP_TEST_DB` 必须落在 `tuneloop_test` 命名空间（`main_test.go:27` 白名单），越界即失败。
- **工具预检**：`go test -run` 选择器先在本机 `-list` 确认匹配数（R1=2、R2=1、R3=4）；runner 以 `--- PASS:` 计数反向断言，零匹配即判红（防「零用例静默通过」）。`contract-tokens.sh --lint-plan` 与 `--checklist` 在写 runner 前执行，token 逐字照抄本计划合同，禁止手打。
- **核心文档一致性**：`AGENTS.md` 的 Core Documents 无冲突项——本单只改 `backend/handlers/**` 的测试夹具与证据 runner，不涉及 API / UI / 用例 / 迁移口径，无需 `## Core Update`。
- **检查模块选择**：`scripts/select-checks.sh` 返回 baseline 三模块（`light-heavy` / `verification-matrix` / `plan-completeness`）+ `frontend-diag` / `enum-validation`；后两者经内容判定不适用（无前端文件、无枚举/字段命名改动），记录 `SKIP:NOT_APPLICABLE frontend-diag`、`SKIP:NOT_APPLICABLE enum-validation`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 修复层：只改测试夹具与测试基建，不新增迁移、不改 `users_iam_sub_key` | Architect（本单） | Follow-up `proposed_acceptance` 明示「调整夹具使空 iam_sub 不与既有唯一索引冲突」 | 若审查认为必须改 schema（部分唯一索引 / 可空列）→ 停止实现，`scope_change` 回 Architect，另立 Issue |
| D2 空槽协议 owner：`backend/handlers/testfixtures` 单一出口 | Architect（本单） | 本计划 §1（`ClaimEmptyIAMSub` / `UseEmptyIAMSub`） | 出现第二份「各用例自写 parking」实现 → REJECT，回本计划 |
| D3 `WARN:CHECK_UNKNOWN_TAG followup:acceptance` | Architect（本单） | `scripts/select-checks.sh` 不认识 `followup:acceptance`（非管线标签）；按 baseline 三模块（light-heavy / verification-matrix / plan-completeness）执行 | 不因此扩张检查面；若 selector 后续支持该标签，不改本计划验收面 |
| D4 全量回归归属：本单为独立 Issue（正文无 `Parent:`），`go test ./...` 由 pre-ready **P5** 承担；合同行只跑 `-run` 定向用例 | Architect（本单） | pre-ready P5 定义（`pre-ready-check.sh`，`IS_SUBTASK=0` → 全量 gate） | 合同行不得出现全量套件命令（P20 / `E_SUBTASK_GATE`）；P5 失败按 `plan_gap` 回 Architect |
| D5 其余空 sub 写入点（2540 / 2703 / 3176 / 3178 / 2567）本单不改 | Architect（本单） | `docs/evidence/batch/2026-12-03-2949/full-gate.txt` 全绿：这些写入点在既有顺序下不冲突（2540 的激活会立刻回填非空 sub，2703/3176/3178 前有 `SetupTestDB` 清库） | 若 P5 暴露新的顺序冲突 → 按 `plan_gap` 回 Architect 扩面，不在本单静默扩写 |

## Out of Scope

- **不改 `users.iam_sub` 的迁移与唯一索引**（含「部分唯一索引」「列可空」方案）：那是产品 schema 口径变更，须另立 Issue 并由 Owner 决策，不在本单夹具修复内。
- **不改测试库模板构建**（`backend/handlers/testfixtures/template.go`、`main_test.go` 的模板/克隆逻辑）。
- **不改产品代码路径**（`ActivateUser`、站点转移等 handler）——空串语义保持不变。
- **不改 2540 / 2703 / 3176 / 3178 / 2567 的夹具**（理由见 D5）；它们可作为后续采用 helper 的候选，不在本单。
- **不跑全量 `go test ./...`** 作为合同行（D4：P5 承担）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3219.sh r1` | `docs/evidence/3219/R1-pair.txt` | `R1_PAIR_PASS_COUNT=2`、`R1_23505_COUNT=0`、`R1_PAIR_OK=1` | `2` / `0` / `1`（两条顶层用例 PASS，唯一约束冲突 0 次） | 把 3180 R4 改回直接 `Updates({"iam_sub": ""})` 后同命令复现 SQLSTATE 23505 → `R1_PAIR_PASS_COUNT` 降为 1、`R1_23505_COUNT` 变为 >=1、`R1_PAIR_OK` 变 0，`RESULT: FAIL` | dev |
| R2 | `bash scripts/verify-3219.sh r2` | `docs/evidence/3219/R2-helper.txt` | `R2_DIRECT_SECOND_BLANK_CONFLICTS=1`、`R2_SLOT_PARKED=1`、`R2_SLOT_RESTORED=1`、`R2_UNIQUE_INDEX_INTACT=1`、`R2_HELPER_OK=1` | 全 1（约束真实、停放生效、归还生效、索引未弱化） | 去掉停放步骤（只置空目标行）→ `R2_SLOT_PARKED` 变 0 且用例在 23505 处失败；把 `users_iam_sub_key` 改成部分索引 → `R2_UNIQUE_INDEX_INTACT` 变 0 | dev |
| R3 | `bash scripts/verify-3219.sh r3` | `docs/evidence/3219/R3-window.txt` | `R3_TOP_LEVEL_PASS=4`、`R3_23505_COUNT=0`、`R3_WINDOW_OK=1` | `4` / `0` / `1`（2527 R10 + 2540 六子用例 + 3180 R4 全部 PASS） | 2527 R10 改回夹具直接 `IAMSub: ""`（永久占槽）→ 2540 第二次空 sub 创建出现 23505，`R3_TOP_LEVEL_PASS` 降为 3、`R3_WINDOW_OK` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3219/R1-pair.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3219/R2-helper.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3219/R3-window.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Files（变更文件清单）

- `backend/handlers/testfixtures/empty_iam_sub.go`（新增：空 sub 槽协议唯一出口）
- `backend/handlers/empty_iam_sub_3219_test.go`（新增：协议回归测试 `TestEmptyIAMSubSlot3219`）
- `backend/handlers/reset_password_scope_2527_test.go`（夹具非空 sub + R10 取槽/归还）
- `backend/handlers/user_site_transfer_attribution_3180_test.go`（R4 经 helper 取槽）
- `scripts/verify-3219.sh`（新增：证据 runner r1/r2/r3）
- `docs/evidence/3219/plan.md`（本计划）
- `docs/evidence/3219/evidence.json`（合同证据账本，post-fix 生成）
- `docs/evidence/3219/R1-pair.txt`
- `docs/evidence/3219/R2-helper.txt`
- `docs/evidence/3219/R3-window.txt`
- `docs/evidence/3219/pre-ready-3219.json`（持久 gate 报告）

### Workload

- Size: M
- Basis: 5 个实现/脚本文件（1 helper + 1 回归测试 + 2 夹具 + 1 runner）+ 3 条合同行；无迁移、无 API 契约、无外部依赖
- Confidence: high

*Model: DeepSeek V4.1 Flash 1017*

