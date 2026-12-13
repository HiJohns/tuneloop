## Accepted Plan (Rev 1)

Issue: #3363 — [Follow-up of #3358] registration_address_3313_test.go 夹具契约违规收敛（Migrator().DropTable）
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,size:S" --files "backend/handlers/registration_address_3313_test.go,scripts/verify-3363.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `core-doc-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:S`：状态/规模标签不在 `prompts/checks/index.tsv`，按 Decision Lock **D8** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=core-update-audit.md,design-doc-coverage.md,db-migration-check.md,evidence-provenance.md`：被 cap 丢弃的模块按「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：零模型/迁移改动，本单只改 `_test.go` 夹具，无 `backend/models`、无 `database/migrations` diff）、
>   `SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：核心文档零改动，见「核心文档一致性」）、
>   `SKIP:CHECK_NOT_SELECTED design-doc-coverage`（内联：无设计文档面，契约文档已由 #3316 落库）、
>   `SKIP:CHECK_NOT_SELECTED evidence-provenance`（内联：provenance 仍由 `scripts/verify-lib.sh` 的 `verify_lib_provenance` 统一生成，见 `## Artifact Provenance`）。
> - 本轮只读：未运行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据由 `/work` 在 heavy 侧生成。

## 现状核对（只读）

| 对象 | 现状 | 位置（origin/develop 树） |
|---|---|---|
| 违规点 1（守卫命中） | `require.NoError(t, db.Migrator().DropTable(&models.UserAddress{}))` —— R4 用「删表」注入地址写库失败 | `backend/handlers/registration_address_3313_test.go:268` |
| 违规点 2（同源，守卫未覆盖） | `t.Cleanup` 里 `db.AutoMigrate(&models.UserAddress{})` 重建表 —— 同属局部 DDL，且把「重建」责任留给运行顺序 | `backend/handlers/registration_address_3313_test.go:269-271` |
| 旧注入实际打到哪条语句 | `DropTable` 后 `persistRegistrationAddress` 的**前置查询** `First(&existing)` 先失败（`relation "user_addresses" does not exist`），地址 `INSERT` 从未执行 —— R4 名义测「写库失败」，实际测的是「前置查询失败」 | `backend/handlers/registration_helpers.go:334-346`（`First` → `Count` → `Create`）、`:355-392`（savepoint 路径） |
| 守卫判据 | `ddl` = `Migrator()\.(DropTable\|CreateTable)`；`conn` = `(gorm\|sql)\.Open\(`；`truncate` = `TRUNCATE ...`；grandfather = 7 条（禁止新增） | `scripts/check-test-fixtures.sh` |
| 守卫扫描面 | `backend/handlers/*_test.go`（单层）；`origin/develop` 实测 426 个（Issue 正文的 424 是其 claim base 读数，之后新增 2 个测试文件） | 同上 |
| 本单前守卫状态 | **红**：`DDL` 计数 1、违规数 1、`RESULT: FAIL`（唯一未豁免命中即本文件） | 复现：`bash scripts/check-test-fixtures.sh` |
| 同类扫描（`Migrator().(DropTable\|CreateTable)`） | 仅 2 处：本文件 `:268` + grandfather 的 `handlers/pc_idle_2456_test.go:39`（`CreateTable`，已登记，本单不动） | `git grep -n -E 'Migrator\(\)\.(DropTable\|CreateTable)' origin/develop -- 'backend/handlers/*_test.go'` |
| 既有「无 DDL 失败注入」范式 | GORM `Create` 回调 + `t.Cleanup(Remove)`：`merchant_create_atomic_3318_test.go:339-351`（`AddError`）、`user_staff_rollback_2309_test.go:168-183`（`AddError` + 命中计数） | 同左 |
| audit 留痕内容 | `writeAuditLog` 把 `map{"error": err.Error(), "source": ...}` marshal 进 `audit_logs.details`（jsonb）→ 失败根因可被测试只读断言 | `backend/handlers/audit_helper.go:22-49`、`registration_helpers.go:386-388` |
| 测试库列类型 | `models.UserAddress.Detail` = `varchar(500)`；`testfixtures.SetupTestDB` 按模型 tag 建表 | `backend/models/models.go:1273`、`backend/handlers/testfixtures/db.go:141` |
| 下游证据 | #3313 已进入 `status:waitForConfirm`（`acceptance:v1 mode=code build=4537ff68fb0b`），其 `docs/evidence/3313/*` 绑定该受理 build；token 契约 = `REG_ADDR_FAIL_BLOCKED=0`、`REG_ADDR_FAIL_AUDIT_ROWS=1` | `gh issue view 3313 --json labels`、`docs/evidence/3313/R4-failure-isolated.txt` |
| 既有断言需翻转的面 | 无：本次保留全部 R1…R5 token 名称与期望值；只新增一条 DB 侧失败来源断言（`REG_ADDR_FAIL_DB_ERROR`，additive，不进入 #3313 合同） | 同上 |

**契约依据**（AGENTS.md `## 🧪 测试夹具契约`，来源 #3316 / #2271 / #2264）：统一句柄 `testfixtures.GetTestDB/SetupTestDB/ResetTestDB`（或 `testutil.SetDB`）；禁止局部 DDL/清表（`DropTable`/`CreateTable`/`TRUNCATE`）；缺结构时扩展 `testfixtures`；用例自包含。

## 变更设计（实现前锁定）

### D1 用「Postgres 侧真实失败」替代「删表」，而不是加豁免

Issue 给了两条路：① 收敛到 `testfixtures`；② 保留 DDL 但加 `fixture-guard:allow-ddl: <reason>`。本单选 **①**，理由可验收：

- 删表注入会**破坏共享测试库结构**，`t.Cleanup` 的重建把「下一用例能否跑」耦合到本用例是否正常退出（#2271/#3316 要消灭的正是这类顺序耦合）；
- 删表后失败点在**前置查询**而非地址 `INSERT`（见现状核对），R4 的「写库失败」名义与实测不符；
- 收敛后 R4 仍必须保住「真实 DB 错误 → 事务 aborted → savepoint 回滚后审计写入成功」这条**红绿**：若注入退化为 GORM 层 `AddError`（不动 DB），事务不会 aborted，去掉 savepoint 也不会失败 → R4 失去守卫力。因此注入必须落在 Postgres 侧。

### D2 注入机制：`user_addresses` 的 `INSERT` 违反 `varchar(500)`

新增 import：`strings`、`sync/atomic`；同时把 R4 用例内「删表注入」的注释替换为新机制说明（D3）。

新增文件内夹具助手（沿用 #3318/#2309 的「Create 回调 + `t.Cleanup(Remove)`」范式，仅命中 `user_addresses`）：

```go
// regAddrInjectAddressWriteFailure 让 user_addresses 的 INSERT 在 Postgres 侧真实失败
// （detail 越过 varchar(500) → SQLSTATE 22001），使事务进入 aborted 态 —— 这正是
// savepoint 隔离必须生效的场景。禁用局部 DDL（#3316）：不删表、不重建。
func regAddrInjectAddressWriteFailure(t *testing.T, db *gorm.DB) func() int32 {
	t.Helper()
	var fires int32
	const cbName = "test:inject3313_user_address_write"
	require.NoError(t, db.Callback().Create().Before("gorm:create").Register(cbName, func(tx *gorm.DB) {
		if tx.Statement == nil || tx.Statement.Schema == nil || tx.Statement.Schema.Table != "user_addresses" {
			return
		}
		addr, ok := tx.Statement.Dest.(*models.UserAddress)
		if !ok {
			return
		}
		atomic.AddInt32(&fires, 1)
		addr.Detail = strings.Repeat("x", 501) // varchar(500) 越界 → 22001（value too long）
	}))
	t.Cleanup(func() { _ = db.Callback().Create().Remove(cbName) })
	return func() int32 { return atomic.LoadInt32(&fires) }
}
```

R4 用例改为：

1. `fires := regAddrInjectAddressWriteFailure(t, db)`；
2. 事务内 `applySideEffects` 照旧；
3. 断言（在既有三条件之外新增，防「注入静默失效」——#2940 F1 教训）：
   - `require.Equal(t, int32(1), fires(), "注入必须命中恰一次")`；
   - `assert.Empty(t, regAddrRows(t, db, sc.LocalUserID), "地址行不得落库")`（证明写库真的失败，而非注入没生效却刚好无行）；
   - 只读 `audit_logs.details` 断言失败来自 Postgres：`assert.Contains(t, details, "SQLSTATE 22001", ...)`；
   - 既有：`require.NoError(t, err)`（注册不被阻断）、`registration_sessions.status=completed`、审计恰 1 行。

### D3 token：保留 #3313 合同，新增一条 additive 证据

- 保留 `REG_ADDR_FAIL_BLOCKED`、`REG_ADDR_FAIL_AUDIT_ROWS` 及其期望值（`0` / `1`），#3313 的 Evidence Contract 保持不变；
- 新增 `REG_ADDR_FAIL_DB_ERROR`（`1` = 审计 details 含 `SQLSTATE 22001`），只进入本单合同，用于证明「失败来自 Postgres 而非 GORM 层」；
- 在测试文件头注释补充 R4 的注入机制说明（原注释写的是「删表」）。

### D4 不重跑、不改 #3313 的证据

`docs/evidence/3313/*` 与 `docs/evidence/3313/evidence.json` 绑定 #3313 的受理 build（`4537ff68fb0b`，`status:waitForConfirm`）。本单只改测试实现，token 与期望值不变，故**不重生成** #3313 产物（否则会产出与新受理记录不一致的 provenance）。本单用 R3 回归行证明 R1…R5 token 仍逐字符合 #3313 合同。

### D5 证据 runner

新增 `scripts/verify-3363.sh`（`source scripts/verify-lib.sh` + `go-test-guard.sh`，末行 `verify_lib_finish`），4 个模式 `r1..r4` 各自产出一个仓库可见产物；重命令一律经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁执行，不包住整批。

## 核心文档一致性

- `AGENTS.md`（核心文档）已含 `## 🧪 测试夹具契约（新增/修改测试，强制）`（#3316 落库），本单改动方向与该契约**一致**（消除局部 DDL），无需 `## Core Update`，`AGENTS.md` 零 diff。
- `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md` 与本单无关（纯测试夹具收敛，零用户面语义变化）。
- 无 README 表述抵触：README 未描述测试夹具实现细节。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 夹具契约守卫转绿且未走豁免：真实 `backend/handlers/*_test.go` 零 `ddl`/`conn`/`truncate` 违规，grandfather 仍为 7，本文件既无 `Migrator()`/`AutoMigrate` 也无 `fixture-guard:allow` 标记，同类扫描后仅剩 grandfather 的 1 处 | `backend/handlers/registration_address_3313_test.go`、`scripts/verify-3363.sh` | `bash scripts/verify-3363.sh r1` | 修后工作树（真实 `backend/`） | Linux shell（bash 守卫） | 守卫 exit 0、`VIOLATIONS=0`、`DDL=0`、`SCANNED>=420`、`GRANDFATHER=7`；本文件 DDL 命中 0、allow 标记 0；同类残留仅 `pc_idle_2456_test.go` | `bash scripts/verify-3363.sh r1 > docs/evidence/3363/R1-fixture-guard-green.txt` |
| R2 R4 失败注入仍在 Postgres 侧生效且 token 契约不变：`user_addresses` 的 INSERT 真实报错、注册不被阻断、审计恰 1 行且 details 含 `SQLSTATE 22001` | `backend/handlers/registration_address_3313_test.go`、`scripts/verify-3363.sh` | `bash scripts/verify-3363.sh r2` | 修后工作树；一次性测试库（`TUNELOOP_TEST_DB=tuneloop_test_3363`） | Linux + Go 工具链 + 真实 PostgreSQL | 目标用例 PASS；`REG_ADDR_FAIL_BLOCKED=0`、`REG_ADDR_FAIL_AUDIT_ROWS=1`、`REG_ADDR_FAIL_DB_ERROR=1` | `bash scripts/verify-3363.sh r2 > docs/evidence/3363/R2-r4-db-injection.txt` |
| R3 共享夹具零副作用：R1…R5 五个用例同轮全绿，R1/R2/R3/R5 的 token 与 #3313 合同逐字一致（回调清理生效，不污染后续 INSERT） | `backend/handlers/registration_address_3313_test.go`、`scripts/verify-3363.sh` | `bash scripts/verify-3363.sh r3` | 修后工作树；一次性测试库 | Linux + Go 工具链 + 真实 PostgreSQL | 5 个用例 PASS；`REG_ADDR_PERSISTED=1`、`REG_ADDR_IS_DEFAULT=1`、`REG_ADDR_REPLAY_ROWS=1`、`REG_ADDR_ABSENT_ROWS=0`、`REG_ADDR_FIRST_DEFAULT=1`、`REG_ADDR_SECOND_DEFAULT=0` | `bash scripts/verify-3363.sh r3 > docs/evidence/3363/R3-r1r5-regression.txt` |
| R4 编译与改动面：`go build ./...` 与 handlers 包编译冒烟通过；基线→HEAD 的生产代码（非 `_test.go`）改动数为 0，Go 改动仅 1 个测试文件 | `scripts/verify-3363.sh` | `bash scripts/verify-3363.sh r4`（内含 `go test ./handlers -run '^$' -count=1` 编译冒烟） | 修后工作树；基线 = `git merge-base HEAD origin/develop` 的提交 | Linux + Go 工具链 | `go build ./...` exit 0；`go test ./handlers -run '^$' -count=1` exit 0；生产代码改动 0、测试文件改动 1 | `bash scripts/verify-3363.sh r4 > docs/evidence/3363/R4-build-scope.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | 修后 fix commit 的真实 `backend/handlers/*_test.go`（426 个）+ 目标文件 `registration_address_3313_test.go` | `bash scripts/check-test-fixtures.sh`（默认 `--root backend`）与对目标文件的定点 grep | `docs/evidence/3363/R1-fixture-guard-green.txt` | 见 Assertions R1 | 只在文件里加 `fixture-guard:allow-ddl` 豁免 → `FILE_3363_ALLOW_MARKER` 变 `1` 判红；文件残留 `Migrator()`/`AutoMigrate` → `GUARD_3363_DDL` 变 `1`、`FILE_3363_DDL_HITS` 非 `0`；把本文件塞进 grandfather → `GUARD_3363_GRANDFATHER` 变 `8` |
| R2 | `form_data.address={province:"上海市",city:"徐汇区",detail:"五角场"}`；`user_addresses.detail` 由注入回调改为 501 字符（`varchar(500)` 越界） | `db.Transaction → applySideEffects → completeRegistrationFromSession → persistRegistrationAddressBestEffort`（真实 Postgres 事务 + savepoint） | `docs/evidence/3363/R2-r4-db-injection.txt` | 见 Assertions R2 | 把注入改成 GORM 层 `AddError`（无 DB abort）→ `REG_ADDR_FAIL_DB_ERROR` 变 `0`；去掉 savepoint/`ROLLBACK TO` → `REG_ADDR_FAIL_AUDIT_ROWS` 变 `0`；注入未命中 → `R4_3363_TEST_EXIT` 非 `0`（`fires!=1` 断言） |
| R3 | 同一测试库上 5 个用例连续执行（R1 落地址 / R2 重放与预置同地址 / R3 无地址 / R4 注入失败 / R5 双态默认） | `go test ./handlers -run '^TestRegistrationAddress3313R[1-5]' -count=1` | `docs/evidence/3363/R3-r1r5-regression.txt` | 见 Assertions R3 | 回调 `t.Cleanup(Remove)` 缺失 → 后续用例的 `user_addresses` INSERT 被改坏 → 用例 FAIL / `REG_ADDR_PERSISTED` 变 `0`；删表遗留使后续用例报 `relation does not exist` → 用例 FAIL |
| R4 | 修后 fix commit；基线 = `git merge-base HEAD origin/develop`；改动集 `git diff --name-only <base>..HEAD -- backend` | `cd backend && go build ./...` + `go test ./handlers -run '^$' -count=1`（编译冒烟） | `docs/evidence/3363/R4-build-scope.txt` | 见 Assertions R4 | 误改生产代码（`registration_helpers.go` 等）→ `R4_3363_PROD_FILES` 非 `0`；改动破坏编译 → `R4_3363_BUILD_EXIT` 非 `0`；顺带改了其他测试文件 → `R4_3363_TEST_FILES` 非 `1` |

### Assertions

- **R1**：`GUARD_3363_PASS=1`、`GUARD_3363_SCANNED_MIN_OK=1`（SCANNED ≥ 420，证明不是空扫）、`GUARD_3363_GRANDFATHER=7`、`GUARD_3363_DDL=0`、`GUARD_3363_VIOLATIONS=0`、`FILE_3363_DDL_HITS=0`、`FILE_3363_ALLOW_MARKER=0`、`SAME_CLASS_3363_REMAIN=1`（只剩 grandfather 的 `pc_idle_2456_test.go`）。
- **R2**：`REG_ADDR_FAIL_BLOCKED=0`、`REG_ADDR_FAIL_AUDIT_ROWS=1`、`REG_ADDR_FAIL_DB_ERROR=1`、`R4_3363_TEST_EXIT=0`。判定对象是**测试可执行行为**（Postgres 错误码经 `audit_logs.details` 只读断言），不是正则文本。
- **R3**：`R1R5_3363_EXIT=0`、`REG_ADDR_PERSISTED=1`、`REG_ADDR_IS_DEFAULT=1`、`REG_ADDR_REPLAY_ROWS=1`、`REG_ADDR_ABSENT_ROWS=0`、`REG_ADDR_FIRST_DEFAULT=1`、`REG_ADDR_SECOND_DEFAULT=0`。
- **R4**：`R4_3363_BUILD_EXIT=0`、`R4_3363_COMPILE_SMOKE_EXIT=0`、`R4_3363_PROD_FILES=0`、`R4_3363_TEST_FILES=1`。
- **provenance**：4 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；对账由 `scripts/verify-lib.sh` 的 `verify_lib_finish` 完成，token 唯一源是本计划 `## Evidence Contract`。
- **全局负例**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`BAD_ARTIFACT:`、`EMIT_INVALID:`、`ZERO_CASE_GUARD:`。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3363/R1-fixture-guard-green.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3363/R2-r4-db-injection.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3363/R3-r1r5-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3363/R4-build-scope.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3363.sh r1 > docs/evidence/3363/R1-fixture-guard-green.txt` | `docs/evidence/3363/R1-fixture-guard-green.txt` | exit 0；首行 provenance；守卫退出码/扫描数/grandfather 数/`DDL` 计数/违规数、目标文件 DDL 命中与 allow 标记计数、同类残留计数；末行 `RESULT: PASS` | `GUARD_3363_PASS=1`、`GUARD_3363_SCANNED_MIN_OK=1`、`GUARD_3363_GRANDFATHER=7`、`GUARD_3363_DDL=0`、`GUARD_3363_VIOLATIONS=0`、`FILE_3363_DDL_HITS=0`、`FILE_3363_ALLOW_MARKER=0`、`SAME_CLASS_3363_REMAIN=1` | 加 `fixture-guard:allow-ddl` 豁免 → `FILE_3363_ALLOW_MARKER` 变 `1`；文件残留局部 DDL → `GUARD_3363_DDL` 变 `1` 且 `FILE_3363_DDL_HITS` 非 `0` | dev |
| R2 | `bash scripts/verify-3363.sh r2 > docs/evidence/3363/R2-r4-db-injection.txt` | `docs/evidence/3363/R2-r4-db-injection.txt` | exit 0；首行 provenance；目标用例 PASS 与三个 token、用例退出码；末行 `RESULT: PASS` | `REG_ADDR_FAIL_BLOCKED=0`、`REG_ADDR_FAIL_AUDIT_ROWS=1`、`REG_ADDR_FAIL_DB_ERROR=1`、`R4_3363_TEST_EXIT=0` | 注入退化为 GORM 层 `AddError` → `REG_ADDR_FAIL_DB_ERROR` 变 `0`；savepoint 失效 → `REG_ADDR_FAIL_AUDIT_ROWS` 变 `0`；注入未命中 → `R4_3363_TEST_EXIT` 非 `0` | dev |
| R3 | `bash scripts/verify-3363.sh r3 > docs/evidence/3363/R3-r1r5-regression.txt` | `docs/evidence/3363/R3-r1r5-regression.txt` | exit 0；首行 provenance；R1…R5 用例 PASS 与 6 个既有 token；末行 `RESULT: PASS` | `R1R5_3363_EXIT=0`、`REG_ADDR_PERSISTED=1`、`REG_ADDR_IS_DEFAULT=1`、`REG_ADDR_REPLAY_ROWS=1`、`REG_ADDR_ABSENT_ROWS=0`、`REG_ADDR_FIRST_DEFAULT=1`、`REG_ADDR_SECOND_DEFAULT=0` | 回调未清理 → 后续用例 FAIL 且 `REG_ADDR_PERSISTED` 变 `0`；R5 双态退化 → `REG_ADDR_SECOND_DEFAULT` 变 `1` | dev |
| R4 | `bash scripts/verify-3363.sh r4 > docs/evidence/3363/R4-build-scope.txt` | `docs/evidence/3363/R4-build-scope.txt` | exit 0；首行 provenance；`go build ./...` 与 handlers 编译冒烟退出码、基线到 HEAD 的生产/测试 Go 改动计数；末行 `RESULT: PASS` | `R4_3363_BUILD_EXIT=0`、`R4_3363_COMPILE_SMOKE_EXIT=0`、`R4_3363_PROD_FILES=0`、`R4_3363_TEST_FILES=1` | 误改生产代码 → `R4_3363_PROD_FILES` 非 `0`；编译失败 → `R4_3363_BUILD_EXIT` 非 `0`；顺带改其他测试文件 → `R4_3363_TEST_FILES` 非 `1` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 违规代码 | `backend/handlers/registration_address_3313_test.go:268-271` | `DropTable` + `t.Cleanup(AutoMigrate)`；文件总 349 行，R1…R5 五用例 |
| 守卫判据与 grandfather | `scripts/check-test-fixtures.sh` | 7 条 grandfather；扫 `handlers/*_test.go`；含 `fixture-guard:allow` 即整文件放行 |
| 本单前守卫结果 | 复算 `git grep` 于 `origin/develop` | `ddl` 命中 2（本文件 + grandfather）、`conn` 命中 4（全 grandfather）、`truncate` 命中 2（`iam_orphan_ledger_2773_test.go`、`promo_override_1863_test.go`，均 grandfather）→ 守卫违规数为 1，唯一未豁免项即本文件 |
| 失败注入的可用位点 | `registration_helpers.go:334-346`（`First` → `Count` → `Create`）、`:353-392`（savepoint 探测/回滚/审计） | `First`/`Count` 在删表注入下先失败；收敛后失败点精确落在 `Create`（真实 INSERT） |
| 审计可读性 | `audit_helper.go:22-49`（`details` jsonb 存 `error`）；`registration_helpers.go:386` | 测试可只读 `audit_logs.details` 断言 `SQLSTATE 22001` |
| 列类型 | `models/models.go:1273`（`Detail varchar(500)`）；`testfixtures/db.go:141`（`CreateTable` 按 tag 建表） | 501 字符必触发 22001 |
| 测试库 | `backend/handlers/main_test.go`（`TUNELOOP_TEST_DB` 白名单 `^tuneloop_test(_[a-z0-9_]+)?$`） | runner 用 `TUNELOOP_TEST_DB=tuneloop_test_3363`，禁指向 dev/生产库 |
| 既有注入范式 | `merchant_create_atomic_3318_test.go:339`、`user_staff_rollback_2309_test.go:168` | 均为 `db.Callback().Create().Before("gorm:create")` + `t.Cleanup(Remove)`（#2336 清理要求） |
| 下游合同 | `docs/evidence/3313/R4-failure-isolated.txt`、`docs/evidence/3313/plan.md` R4 行 | token 期望 `REG_ADDR_FAIL_BLOCKED=0`、`REG_ADDR_FAIL_AUDIT_ROWS=1`；本单不改这两条 |

**差异核对与损坏输入拒绝**

- Issue 正文引用的守卫输出（`SCANNED=424`、`GRANDFATHER=7`、`DDL` 计数 1、违规数 1、`RESULT: FAIL`）与 `origin/develop` 实测一致（扫描面 = `handlers/*_test.go` 单层，Issue 记录 424，`origin/develop` 实测 426）；本机主工作树落后 `origin/develop` 249 个提交，所有行号/内容均按 `origin/develop` 树核对，`/work` 必须从 `origin/develop` 起 worktree。
- Issue 给的两条路（收敛 / 豁免）互斥：本单选收敛（D1 给可验收理由），因此**不得**出现 `fixture-guard:allow*` 标记；出现即 R1 判红。
- 失败注入若无法证明来自 Postgres（例如改成 GORM 层 `AddError`）→ 视为「契约收敛但守卫力退化」，R2 判红，回 Architect 而非放行。
- 测试库不可达时 runner 必须 `exit 2`（基础设施错误，fail-closed），不得把「连不上库」当 0 违规/0 失败。

**工具预检（light 边界）**

- 本轮只用 `gh`、`git grep/log/show`、`grep`、`wc` 等只读命令；未跑 `go build`/`go test`/`npm`/`make`/pre-ready，未创建 worktree。
- `/work` 重命令（`go build ./...`、`go test ./handlers`）经 `~/.config/opencode/scripts/heavy-run.sh --scope host --timeout …` 单条持锁；测试库为本机一次性 PostgreSQL（`POSTGRES_PORT=15433`），非 dev 共享库。
- `go-test-guard.sh` 防「零用例判绿」：`-run` 选择器零匹配时该行判红。
- 产物对账需两遍：首遍单行生成时其余产物可能尚不存在，`verify_lib_finish` 会含 `BAD_ARTIFACT:`；按 R1→R4 各生成一次后重跑一遍覆盖，最终 4 份产物均以 `RESULT: PASS` 结尾。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 选「收敛到无 DDL 注入」而非 `fixture-guard:allow-ddl` 豁免 | Architect | Issue「本单要做」第 1/2 条并列，第 1 条明写「缺结构时扩展 testfixtures，禁止测试内 DDL」，且豁免路径会保留 `AutoMigrate` 重建的顺序耦合 | 若 Owner 要求改走豁免：需在 Issue 说明理由并重写 R1（本单判红条件反转），回 Architect 出新 Rev |
| **D2** 注入必须在 Postgres 侧（`detail` 越界 → 22001），不接受 GORM 层 `AddError` | Architect | R4 的守卫力依赖「事务被 abort → 只有 savepoint 回滚后审计才写成功」；GORM 层错误不断事务，去掉 savepoint 也不会红 | 若审计认为「GORM 层注入即可」→ 需同时新增一条「无 savepoint 必须失败」的负例证据，本单无此预算，回 Architect |
| **D3** 保留 `REG_ADDR_FAIL_BLOCKED`/`REG_ADDR_FAIL_AUDIT_ROWS`，新增 additive token `REG_ADDR_FAIL_DB_ERROR` | Architect | 下游 #3313 合同冻结（`status:waitForConfirm`），新增 token 不进入其合同；新 token 只用于本单 R2 断言 | 若不接受任何新增 token：R2 改为纯 Go 断言（test exit 0），断言可见性下降，需 Owner 确认 |
| **D4** 不重生成 `docs/evidence/3313/*` | Architect | #3313 已受理（`acceptance:v1 build=4537ff68fb0b`），重生成会产生与受理记录不一致的 provenance | 若 Owner 要求重生成 → 需先由 #3313 的确认流程处理，避免本单污染其验收记录 |
| **D5** 只改 1 个测试文件，不抽共享注入助手到 `testfixtures` | Architect | Rule of Three 已到但 #3318/#2309 的注入助手各自带业务语义（`Merchant`/`users` 命中条件），抽取会改动另外两个 Issue 的 `### Files`；本单 `size:S` | 若审计要求抽助手 → 另立 Follow-up（本单 Out of Scope），不扩本单 |
| **D6** 证据 runner 用一次性测试库 `tuneloop_test_3363`（`POSTGRES_PORT=15433`） | Architect | `main_test.go` 白名单 `^tuneloop_test(_[a-z0-9_]+)?$`；dev 共享库禁止 | 测试库不可达 → runner `exit 2`（infra），由 `/work` 侧补齐环境后重跑，不判业务失败 |
| **D7** 不做全量套件 | Architect | #2651 吞吐规则：单 Issue = `go build ./...` + 定向测试 + 编译冒烟；本单改动面仅 1 个测试文件 | 若需全量 → 由批次 gate / P5 baseline 承担，不在本单 |
| **D8** `WARN:CHECK_UNKNOWN_TAG status:todo`、`size:S` | Architect | 标签只标注状态/规模，不派生检查模块 | 已登记（本行），不静默忽略 |
| **D9** 本单无 `bug` 标签 → 不含 `## Bug Reflection Matrix` | Architect | Issue 标签 `status:todo,size:S`，标题无 `[Bug]`；同类扫描与红绿要求已在 R1/R2 负例中体现 | 若审计按 bug 类要求补矩阵 → 回 Architect 增补（不阻塞实现） |

## Out of Scope

- **不做其他存量清理**：grandfather 7 条（含 `pc_idle_2456_test.go` 的 `CreateTable`）一律不动；迁移另立单。
- **不改生产代码**：`registration_helpers.go` / `audit_helper.go` 零 diff（R4 断言生产代码改动 0）；地址落库语义、savepoint 行为、审计动作名均不变。
- **不改 `scripts/check-test-fixtures.sh`**：守卫判据、grandfather 清单、扫描面均保持 #3316 现状。
- **不重生成 #3313 的证据产物**（D4）：`docs/evidence/3313/*`、`docs/evidence/3313/evidence.json` 零 diff。
- **不抽共享注入助手到 `testfixtures`**（D5），不改 `merchant_create_atomic_3318_test.go` / `user_staff_rollback_2309_test.go`。
- **不做全量套件 / weapp / 前端构建**（D7）：本单零前端、零 `frontend-*` diff。
- **不改 `AGENTS.md` 契约段**：契约文本已是权威，本单只让存量代码合规。

## Files（变更文件清单）

- `backend/handlers/registration_address_3313_test.go`
- `scripts/verify-3363.sh`
- `docs/evidence/3363/plan.md`
- `docs/evidence/3363/evidence.json`
- `docs/evidence/3363/pre-ready-3363.json`
- `docs/evidence/3363/R1-fixture-guard-green.txt`
- `docs/evidence/3363/R2-r4-db-injection.txt`
- `docs/evidence/3363/R3-r1r5-regression.txt`
- `docs/evidence/3363/R4-build-scope.txt`

### Workload

- Size: S
- Basis: 1 个测试文件改造（R4 注入机制 + 3 条新增断言 + 1 个 additive token）+ 1 个证据 runner（4 模式）+ 4 条证据行；零生产代码、零迁移、零 API、零前端、零跨仓依赖。不确定性集中在「注入必须保持 Postgres 侧失败」与测试库可用性（D2/D6 已锁定）
- Confidence: high

## Dependencies

无。发现来源、契约依据与测试文件业务来源均不构成前置实现依赖；本单只依赖 `origin/develop` 现状与一次性测试库。

*Model: opencode-go/deepseek-v4.1-flash*

