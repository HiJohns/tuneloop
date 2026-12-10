## Accepted Plan (Rev 2)

Issue: #3245 — [P2] 测试协议缺口：TestMain 强制 simple protocol 掩盖 pgx 类型推断错误
Checks-Index: v1

> Rev 2 来源：`## Investigation Packet`（comment #6，`root_cause: plan_gap`）。采纳其 **option 1**（DSN 用 pgx 合法取值 `cache_statement`）与 **R3 的 (b)** 方向（不为 #3047 追加假 token），并按仓库既有 evidence-runner 约定（`scripts/verify-lib.sh`）补齐“每个 token 都有真实生产者”。
>
> selector（Rev 2 重新选择）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,needMore,size:S" --files "backend/testutil/extended_protocol.go,backend/handlers/extended_protocol_3245_test.go,backend/handlers/public_instruments_discount_sql_3244_test.go,docs/ops/test-protocol.md,scripts/verify-3245.sh" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `core-doc-check`。
> `WARN:CHECK_UNKNOWN_TAG status:accepted` / `needMore` / `size:S`：三者不在 `prompts/checks/index.tsv`，按 D7 登记，不静默忽略。
> `WARN:CHECK_CAP dropped=core-update-audit.md,design-doc-coverage.md,db-migration-check.md`：本单零模型/枚举/迁移改动，`enum-validation`、`core-doc-check` 按内联最小步骤执行（不新增枚举；不改 `AGENTS.md` 的 Core Documents 条目）。
> light 边界：本阶段只跑 `gh issue view` / `grep` / `git log` / `ls` / `plan-lint`，未运行 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。

## 现状核对（只读，Rev 2 重查）

| 事实 | 位置 | Rev 2 结论 |
|---|---|---|
| 测试强制 simple protocol | `backend/handlers/main_test.go:147` | `os.Setenv("TUNELOOP_DB_SIMPLE_PROTOCOL", "1")`，未变 |
| DSN 拼接规则 | `backend/database/db.go:188-196` | env=1 → 追加 ` default_query_exec_mode=simple_protocol`；未改动 |
| pgx 合法取值 | `github.com/jackc/pgx/v5@v5.6.0/conn.go:174-189` | 只接受 `cache_statement` / `cache_describe` / `describe_exec` / `exec` / `simple_protocol`；`extended` 走 `default:` 分支直接报 `invalid default_query_exec_mode: extended`，**无版本支持** |
| pgx 依赖形态 | `backend/go.mod:44` | `github.com/jackc/pgx/v5 v5.6.0 // indirect`；本方案不直接 import pgx（走 gorm + 显式 DSN），**go.mod/go.sum 无需改动** |
| #3244 已合入 | `git log -1 e28442709`（2026-12-09 20:30Z） | `status:done` / CLOSED；`backend/handlers/public_instruments_discount_sql_3244_test.go` 自带 per-issue 扩展协议 helper（`extendedDSN3244` / `openExtended3244`，取值 `cache_statement`） |
| 无共享档位 helper | `ls backend/testutil/`（role_factory / seed / state_assert） | 无 `extended_protocol.go`；扩展协议逻辑只在 #3244 单个测试文件里 |
| 无文档口径 | `docs/ops/` 无 test-protocol 文档 | 需要新增 |
| 无扩展档运行器 | `ls scripts/verify-3245.sh` | 不存在；既有约定见 `scripts/verify-3244.sh` + `scripts/verify-lib.sh` |
| `SIMPLE_SORT_SUITE_PASS` 无生产者 | `grep -rn SIMPLE_SORT_SUITE_PASS` → 0 命中 | Rev 1 的 R3 断言不可满足；Rev 2 删除该 token，改由 runner 产出 `SIMPLE3047_TEST_EXIT=0` |
| 其它包的 simple 档 DSN | `backend/services/settlement_executor_2361_test.go:74`、`backend/database/tenant_id_p4_batch1_2643_test.go:103` 等 | 各包自拼 `default_query_exec_mode=simple_protocol`；本单只覆盖 SQL 最密集的 `backend/handlers`，其余列入 Out of Scope |
| 测试库可达性 | 本机 `ss -ltn` → `127.0.0.1:15433` LISTEN | runner 默认 `POSTGRES_PORT=15433`、`TUNELOOP_TEST_DB=tuneloop_test_3245`（与 #3244 runner 同款隔离规则） |

## Investigation Packet 处置（Rev 2）

| Packet 项 | Rev 1 问题 | Rev 2 处置 |
|---|---|---|
| D1 DSN 取值 | `default_query_exec_mode=extended` 非法，helper 必 `t.Fatalf` | 改为 `cache_statement`（= extended protocol，见 D-5） |
| R4 文档 token | 命中串随取值失效 | 稳定为 `default_query_exec_mode=cache_statement`，由 runner 生成 `DOC_EXTENDED_MODE_MENTION=1`；文档另加“`extended` 不是合法字面值”反例段 |
| R3 token 生产者 | `SIMPLE_SORT_SUITE_PASS=1` 无人生产，且 `### Files` 声明 #3047 测试只读 | 采用 (b)：删除该 token，断言 `exit 0` + runner 产出的 `SIMPLE3047_TEST_EXIT=0`；#3047 测试文件保持只读 |
| open_question：go.mod | 直接 import pgx 会把 `// indirect` 变直接依赖 | 本方案经 `gorm.Open` + 显式 DSN 实现（不直接 import pgx）→ `backend/go.mod` / `go.sum` 不动 |

## 变更设计

### D1 共享 helper（唯一 DSN 生产者）

新增 `backend/testutil/extended_protocol.go`（package `testutil`）：

- `const ExtendedQueryExecMode = "cache_statement"` —— pgx v5 的 extended protocol 取值；注释引用 `#3244` 与 `pgx/v5@v5.6.0/conn.go` 的取值表，并写明 `extended` 非法。
- `func ExtendedDSN(t *testing.T) string`
  - `cfg := database.LoadConfig()`（测试进程内 `TUNELOOP_DB` 已由 `TestMain` 指向隔离库）；
  - 拼 `host=... port=... user=... password=... dbname=... sslmode=... default_query_exec_mode=cache_statement`；
  - 断言 `dbname` 非空、DSN **不含** `simple_protocol`（`t.Fatalf`），不读取/不修改 `TUNELOOP_DB_SIMPLE_PROTOCOL`。
- `func OpenExtendedDB(t *testing.T) *gorm.DB`
  - `gorm.Open(postgres.Open(ExtendedDSN(t)), &gorm.Config{})`；
  - 失败 → `t.Fatalf`（**禁止 `t.Skip`**，否则档位静默失效）；
  - `sqlDB.SetMaxOpenConns(2)` / `SetMaxIdleConns(1)`，`t.Cleanup` 关闭。
- 不注册 tenant 回调（与 #3244 现状一致）；需要回调的用例走 `database.InitDB`，不在本 helper 职责内。
- 与 Issue 的 option 2 措辞对齐：Issue 以 `pgx.Connect` 举例；本单用 `gorm.Open` 建**同等的独立连接池**（协议档位由显式 DSN 决定，与 `pgx.Connect` 等价），同时复用 #3244 已验收的 `.Raw().Scan()` 用法，并避免把 `github.com/jackc/pgx/v5` 从 indirect 提升为直接依赖（`backend/go.mod` / `go.sum` 不动）。

### D2 红绿守卫用例

新增 `backend/handlers/extended_protocol_3245_test.go`（package `handlers`，token 前缀 `EXT3245_TOKEN `）：

| 步骤 | SQL（对外层包一层 count，避免 numeric 扫描类型问题） | 连接 | 断言 | token |
|---|---|---|---|---|
| 1 | `SELECT count(*) FROM (SELECT (CASE $1::uuid WHEN $2::uuid THEN $3 END)::numeric AS v) s`，参数 `(tenant, tenant, 0)` | `testutil.OpenExtendedDB(t)` | 报错且含 `unable to encode` | `EXT3245_UNTYPED_FAILS=1` |
| 2 | 同 SQL，`THEN $3::numeric` | 同上 | 执行成功、`count=1` | `EXT3245_CAST_OK=1` |
| 3 | 步骤 1 的同一未类型化 SQL | `database.GetDB()`（`TestMain` 的 simple 档全局池） | 执行成功、`count=1` | `SIMPLE3245_UNTYPED_OK=1` |

- 用例名 `TestExtendedProtocol3245`，`-run '^TestExtendedProtocol3245$'` 可单独选中。
- 步骤 3 是步骤 1 的**对照**：同一 SQL 在 simple 档成功，证明失败原因来自协议档位而不是 SQL 本身写错（R1 的负例即由此成对断言）。
- 不修改 `TestMain`、不 `SetDB` 全局单例（本用例只用局部连接）。

### D3 #3244 helper 收敛（邻居检查）

`backend/handlers/public_instruments_discount_sql_3244_test.go`：

- 删除本地 `extendedDSN3244`，`openExtended3244` 改为委托 `testutil.OpenExtendedDB(t)`（或直接把调用点换成 `testutil.OpenExtendedDB(t)` 并删除包装）；
- 移除因此不再使用的 import（`fmt` / `gormPostgres` / `gorm` / `database`），保留 `extendedQueryExecMode3244` 常量（其值仍是 `cache_statement`，`TEST_PG_MODE` token 不变）；
- 该文件的 token（`TEST_PG_MODE` / `EXT_UNTYPED_FAILS` / `HANDLER_UNTYPED_FAILS`）与断言语义**不得改变**，使 #3244 已合入证据仍可复现。

### D4 文档

新增 `docs/ops/test-protocol.md`：

1. 两档差异（simple_protocol：参数按文本内联、无类型推断；cache_statement：Parse/Bind、按 OID 编码）；
2. 为什么 `TestMain` 必须 simple（`#2288`：共享池 + 测试间 DDL 会让 prepared statement 缓存失效）；
3. pgx v5 合法取值清单（五值）与反例：**`default_query_exec_mode=extended` 不是合法字面值**（会被 `pgx.Connect`/`gorm.Open` 拒绝）；
4. helper 用法：`testutil.ExtendedDSN` / `testutil.OpenExtendedDB`；失败即 `t.Fatalf`，禁止 `t.Skip`；
5. 何时必须过扩展档：`backend/handlers` 内 `Raw`/`Exec`/`clause.Expr` 绑定参数、`CASE`/`COALESCE`/函数参数等**无类型上下文的值槽**；
6. 本地与 gate 运行命令（`bash scripts/verify-3245.sh r1` 等），并说明 `backend/handlers` 包测试与 P5 全量 `go test ./...` 会自动执行 `TestExtendedProtocol3245`。

### D5 evidence runner

新增 `scripts/verify-3245.sh`（`source scripts/verify-lib.sh`；重命令经 `heavy-run.sh`；每行产物首行 `verify_lib_provenance`、末行 `verify_lib_finish`）：

- `r1` → `docs/evidence/3245/R1-protocol-proof.txt`：跑 `TestExtendedProtocol3245`，转出 `EXT3245_TOKEN ...`，补 `EXT3245_TEST_EXIT=0`；
- `r2` → `docs/evidence/3245/R2-existing-suites.txt`：跑 `^TestPublicInstrumentsPriceSort3047$`（simple 档）与 `^(TestDiscountCaseSQLText3244|TestDiscountCaseSQLRuntime3244|TestPublicInstrumentsPriceSort3244)$`（扩展档邻接），产出 `SIMPLE3047_TEST_EXIT=0`、`EXT3244_TEST_EXIT=0`、`EXT3244_PG_MODE_CACHE_STATEMENT=1`；
- `r3` → `docs/evidence/3245/R3-helper-contract.txt`：静态断言 helper 契约（`t.Fatalf` 存在、`t.Skip` 计数 0、两个测试文件都引用 `testutil.OpenExtendedDB`），产出 `HELPER_FATAL_ON_CONNECT_FAIL=1`、`HELPER_SKIP_COUNT=0`、`HELPER_SHARED_BY_3244=1`；
- `r4` → `docs/evidence/3245/R4-doc.txt`：文档 grep（合法取值 ≥1 行、非法字面值反例 ≥1 行），产出 `DOC_EXTENDED_MODE_MENTION=1`、`DOC_ILLEGAL_LITERAL_NOTE=1`；
- `selfcheck`：只跑 `verify_lib_finish` 对账（不重跑测试）；
- 契约对账是全套产物齐备后才全绿（与 `verify-3244.sh` 一致）：先按 `r1 → r4` 生成全部产物，再按同一顺序重跑一次，使每个产物都带 `RESULT: PASS`；
- 运行时日志回显的测试命令**必须**带 `-run`（pre-ready P20 口径），禁止回显不带 `-run` 的整包命令。

### D6 gate 接入

- 扩展档用例是 `backend/handlers` 的普通测试，`go test ./handlers` 与 P5 全量 `go test ./...` **默认执行**，无需新增 gate 脚本（满足 Issue 的“gate 中跑一次扩展协议档位”）；
- 行级证据只跑 `-run` 定向用例（P20 口径），整套回归仍由 P5 baseline 差分承担。

## Issue 验收要点映射

| Issue 验收要点 | 本计划落点 | 判定 |
|---|---|---|
| 红绿可证：去掉修复中的 `::numeric` cast → 扩展档失败；恢复 cast → 通过 | R1（同一表达式形态：未类型化 `EXT3245_UNTYPED_FAILS=1` / 带 cast `EXT3245_CAST_OK=1`）＋ R2（#3244 产品级用例 exit 0；其内部仍断言未 cast 的红证明 `EXT_UNTYPED_FAILS=1`） | R1 与 R2 |
| 现有默认（simple protocol）测试通过率与耗时不变 | R2 抽样（#3047 simple 档 exit 0）＋ P5 全量仍走 simple 档 ＋ 本单不改 `TestMain`（D1/D-1） | R2 ＋ D6 |
| 文档说明两档差异与使用场景 | `docs/ops/test-protocol.md`：差异、合法取值、反例、helper 用法、何时必须过扩展档 | R4 |
| gate 中该档位有执行记录 | R1/R2 产物即执行记录；`TestExtendedProtocol3245` 随 `backend/handlers` 与 P5 全量默认执行，无需新增 gate 脚本 | R1、R2、D6 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 协议档位差异 | `backend/testutil/extended_protocol.go`、`backend/handlers/extended_protocol_3245_test.go` | `bash scripts/verify-3245.sh r1` | 新 helper + 扩展协议连接 | linux | 扩展档未类型化值槽 encode 失败（`EXT3245_UNTYPED_FAILS=1`）、显式 cast 成功（`EXT3245_CAST_OK=1`）、simple 档同 SQL 成功（`SIMPLE3245_UNTYPED_OK=1`） | `docs/evidence/3245/R1-protocol-proof.txt` |
| R2 既有档位与邻接用例不回退 | `backend/handlers/extended_protocol_3245_test.go`、`backend/handlers/public_instruments_discount_sql_3244_test.go` | `bash scripts/verify-3245.sh r2` | simple 档抽样 + #3244 收敛后 | linux | #3047 simple 档用例 exit 0（`SIMPLE3047_TEST_EXIT=0`）；#3244 三个扩展档用例 exit 0 且档位仍为 cache_statement（`EXT3244_TEST_EXIT=0`、`EXT3244_PG_MODE_CACHE_STATEMENT=1`） | `docs/evidence/3245/R2-existing-suites.txt` |
| R3 helper 契约（失败即 fatal、单点共享） | `backend/testutil/extended_protocol.go` | `bash scripts/verify-3245.sh r3` | 静态契约断言 | linux | helper 含 `t.Fatalf`、`t.Skip` 计数 0（`HELPER_FATAL_ON_CONNECT_FAIL=1`、`HELPER_SKIP_COUNT=0`）；#3244 测试引用共享 helper（`HELPER_SHARED_BY_3244=1`） | `docs/evidence/3245/R3-helper-contract.txt` |
| R4 文档口径 | `docs/ops/test-protocol.md` | `bash scripts/verify-3245.sh r4` | 文档 | linux | 文档含 `default_query_exec_mode=cache_statement`（`DOC_EXTENDED_MODE_MENTION=1`）与 `extended` 非法反例（`DOC_ILLEGAL_LITERAL_NOTE=1`） | `docs/evidence/3245/R4-doc.txt` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | Rev 2 核对（只读） |
|---|---|---|
| 测试协议开关 | `backend/handlers/main_test.go:147`、`backend/database/db.go:188-196` | env=1 拼 `simple_protocol`；测试全局设置；本方案不读该 env |
| pgx 合法取值 | `github.com/jackc/pgx/v5@v5.6.0/conn.go:174-189` | 仅五值；`extended` 报 `invalid default_query_exec_mode` |
| 连接参数 | `backend/database/db.go:165-179`（`LoadConfig`） | host/port/user/password/dbname/sslmode 六项；dbname 来自 `TUNELOOP_DB` |
| 测试库隔离 | `backend/handlers/main_test.go:30-60` | `TUNELOOP_TEST_DB` 覆盖优先，且过 `validateTestDBName` 白名单 |
| 全局池 | `backend/database/db.go:918-925`（`SetDB`/`GetDB`） | R1 步骤 3 的 simple 对照来源 |
| 既有邻接实现 | `backend/handlers/public_instruments_discount_sql_3244_test.go:40-91` | 本单把它收敛到 `testutil`，token 不变 |
| evidence 约定 | `scripts/verify-lib.sh`、`scripts/verify-3244.sh` | provenance + token + `verify_lib_finish` 对账 |

**差异核对与损坏输入拒绝**

- 同一 SQL 在 simple 档**不会**报错，因此 R1 必须成对断言（扩展失败 + simple 成功）；只断言扩展失败不足以证明档位差异。
- 测试库不可达/连接失败 → helper 必须 `t.Fatalf`（R3 静态断言 + R1 运行时断言），不得降级 skip 或改用全局池。
- DSN 中 `$1/$2` 必须带 `::uuid`，否则报错原因会混入 uuid 推断，无法归因到 `$3` 的类型。
- 禁止修改 `TestMain` 的全局 env；扩展档一律走独立连接（独立 `*sql.DB` 池）。
- go.mod/go.sum 不得因本单变化（不直接 import pgx）：若 `git diff` 出现 `backend/go.mod` → 该行必须判红，回退为 gorm 方案。

**工具预检（light 边界）**

- 只读核对使用 `gh issue view` / `git log` / `grep` / `ls` / `ss -ltn` / `plan-lint`；未运行 `go`/`npm`/`make`/全量 pre-ready。
- 运行期证据（测试库、编译、gate）全部由 `/work` 在 heavy worker 生成。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 档位实现方式 | 独立 GORM 池 + 显式 `default_query_exec_mode=cache_statement`；不复用全局池、不改 `TestMain` | architect | 本计划 accept | 若改为子进程模式或直接 `pgx.Connect`，需重写 D2/D3/D5 与证据命令（RISK，回 Architect） |
| D-2 失败语义 | 连接/DSN 校验失败必须 `t.Fatalf` | architect | 本计划 accept | 出现 `t.Skip` 兜底 → R3 判红 |
| D-3 gate 接入 | 随 `backend/handlers` 默认执行（含 P5 全量），不新增 gate 脚本 | architect | 本计划 accept | 若要求独立 gate 脚本 → 另立 Issue |
| D-4 与 #3244 的关系 | #3244 已完成并合入（`e28442709`）；本单只做 helper 收敛 + 档位自证，不改其 token/断言语义 | architect | 已满足 | #3244 用例一旦变红 → 本单判红，不得只回退收敛 |
| D-5 pgx DSN 取值 | 只用 `cache_statement`；`extended` 仅作为文档反例 | architect | 本计划 accept | 若改用非法字面值 → helper 连接失败、R1 判红 |
| D-6 R3 token 生产者 | 由 runner 产出 `SIMPLE3047_TEST_EXIT=0`，不再要求测试自身输出 token | architect | 本计划 accept | 若要求测试内 token → 需改 #3047 测试（超出只读约束），回 Architect |
| D-7 未识别 tag | `status:accepted` / `needMore` / `size:S` 不在 `prompts/checks/index.tsv`，按 selector WARN 登记 | architect | 本计划 accept | 若需扩表 → 另立 opencode 配置 Issue |
| D-8 依赖满足 | #3244 已 `status:done`（CLOSED），依赖满足，不 holdon | architect | 已满足 | 依赖被重开 → /work HOLD |

## Out of Scope

- 具体 SQL 缺陷修复（`#3244` 已合入，本单不重复修）；
- 测试数据库重建 / `testfixtures` 模板库流程改动；
- 新增全量 gate 脚本、修改 `pre-ready-check.sh` 的 P5 口径；
- `backend/database`、`backend/services` 等其它包的档位适配（如需要另立 Issue）；
- 枚举 / 模型 / 迁移变更（本单零业务模型改动 → `enum-validation`、`db-migration-check` 无适用行）；
- `backend/go.mod` / `backend/go.sum`（本方案不引入 pgx 直接依赖，若出现变化视为缺陷）。

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 测试隔离库 `tuneloop_test_3245`；同一未类型化 CASE SQL，参数 `(tenant, tenant, 0)` | `bash scripts/verify-3245.sh r1` | `docs/evidence/3245/R1-protocol-proof.txt` | 首行 provenance；`EXT3245_UNTYPED_FAILS=1`、`EXT3245_CAST_OK=1`、`SIMPLE3245_UNTYPED_OK=1`；末行 `RESULT: PASS` | 把 helper 换成全局 simple 池 → `EXT3245_UNTYPED_FAILS` 变 `0` | `# build=1.0.` + `# commit=` + `# dirty=false` |
| G0-R2 | 既有 #3047 夹具 + #3244 折扣夹具 | `bash scripts/verify-3245.sh r2` | `docs/evidence/3245/R2-existing-suites.txt` | `SIMPLE3047_TEST_EXIT=0`、`EXT3244_TEST_EXIT=0`、`EXT3244_PG_MODE_CACHE_STATEMENT=1`；末行 `RESULT: PASS` | 把 helper 退回 simple → #3244 的 `EXT_UNTYPED_FAILS` 变 `0`，R2 判红 | 同上 |
| G0-R3 | helper 源码 + 两个测试文件 | `bash scripts/verify-3245.sh r3` | `docs/evidence/3245/R3-helper-contract.txt` | `HELPER_FATAL_ON_CONNECT_FAIL=1`、`HELPER_SKIP_COUNT=0`、`HELPER_SHARED_BY_3244=1` | 把 `t.Fatalf` 改成 `t.Skip` → `HELPER_SKIP_COUNT` 非 `0`、R3 判红 | 同上 |
| G0-R4 | 文档文件 | `bash scripts/verify-3245.sh r4` | `docs/evidence/3245/R4-doc.txt` | `DOC_EXTENDED_MODE_MENTION=1`、`DOC_ILLEGAL_LITERAL_NOTE=1`；末行 `RESULT: PASS` | 文档删除 `cache_statement` 段 → grep 0 行、R4 判红 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3245.sh r1` | `docs/evidence/3245/R1-protocol-proof.txt` | exit 0；首行 provenance；token `EXT3245_UNTYPED_FAILS=1`、`EXT3245_CAST_OK=1`、`SIMPLE3245_UNTYPED_OK=1`、`EXT3245_TEST_EXIT=0`；末行 `RESULT: PASS` | `EXT3245_UNTYPED_FAILS=1` 与 `SIMPLE3245_UNTYPED_OK=1` | 把 helper 换成全局 simple 池 → `EXT3245_UNTYPED_FAILS` 变 `0` | dev |
| R2 | `bash scripts/verify-3245.sh r2` | `docs/evidence/3245/R2-existing-suites.txt` | exit 0；token `SIMPLE3047_TEST_EXIT=0`、`EXT3244_TEST_EXIT=0`、`EXT3244_PG_MODE_CACHE_STATEMENT=1`；末行 `RESULT: PASS` | `SIMPLE3047_TEST_EXIT=0` 与 `EXT3244_TEST_EXIT=0` | 收敛时改坏 #3244 断言 → `EXT3244_TEST_EXIT` 非 `0` | dev |
| R3 | `bash scripts/verify-3245.sh r3` | `docs/evidence/3245/R3-helper-contract.txt` | exit 0；token `HELPER_FATAL_ON_CONNECT_FAIL=1`、`HELPER_SKIP_COUNT=0`、`HELPER_SHARED_BY_3244=1` | `HELPER_SKIP_COUNT=0` | helper 改为 `t.Skip` → `HELPER_SKIP_COUNT` 非 `0` | dev |
| R4 | `bash scripts/verify-3245.sh r4` | `docs/evidence/3245/R4-doc.txt` | exit 0；token `DOC_EXTENDED_MODE_MENTION=1`、`DOC_ILLEGAL_LITERAL_NOTE=1` | `DOC_ILLEGAL_LITERAL_NOTE=1` | 文档只写 `extended` 不写合法值 → `DOC_EXTENDED_MODE_MENTION` 变 `0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3245/R1-protocol-proof.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3245/R2-existing-suites.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3245/R3-helper-contract.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3245/R4-doc.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- 每个 artifact 首行由 `verify_lib_provenance` 生成；末行由 `verify_lib_finish` 生成 `RESULT: PASS|FAIL`。
- `docs/evidence/3245/evidence.json` 的 `commit` 必须等于本单 fix commit，`dirty=false`，`checks_applied` 非空且含三个 baseline 模块。

## Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 新增 helper | `backend/testutil/extended_protocol.go` |
| 新增测试 | `backend/handlers/extended_protocol_3245_test.go` |
| 收敛既有测试 | `backend/handlers/public_instruments_discount_sql_3244_test.go` |
| 新增文档 | `docs/ops/test-protocol.md` |
| 新增 runner | `scripts/verify-3245.sh` |
| 计划 | `docs/evidence/3245/plan.md` |
| 证据 | `docs/evidence/3245/R1-protocol-proof.txt` |
| 证据 | `docs/evidence/3245/R2-existing-suites.txt` |
| 证据 | `docs/evidence/3245/R3-helper-contract.txt` |
| 证据 | `docs/evidence/3245/R4-doc.txt` |
| 证据元数据 | `docs/evidence/3245/evidence.json` |
| gate 报告 | `docs/evidence/3245/pre-ready-3245.json` |

### Workload

- Size: M
- Basis: 5 个实现/文档文件（helper + 新测试 + #3244 收敛 + 文档 + runner）+ 4 行证据 + 2 个证据元数据文件
- Confidence: high

## Dependencies

- #3244

