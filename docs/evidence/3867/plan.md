## Accepted Plan (Rev 1)

Issue: #3867 — [gate-wave] tuneloop-backend/handlers failure at 4c53032
Checks-Index: v1
Tags: bug, status:todo, from:gate

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,from:gate" --files "backend/database/db.go,backend/database/migrations/20261230003_settlement_receiver_auth.up.sql,backend/database/migrations/20261230003_settlement_receiver_auth.down.sql,backend/database/migrations/20261230002_settlement_receiver_auth.up.sql,backend/database/migrations/20261230002_settlement_receiver_auth.down.sql,scripts/verify-3817.sh,scripts/verify-3867.sh,docs/evidence/3867/plan.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo` / `from:gate`（流程标签，非 checks 模块名；登记于 Decision Lock D4，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`：`db-migration-check` / `migration-audit` 由 R1 的版本/文件/工件静态断言与 R2 的整目录 iofs 解析回归承担；`frontend-diag` / `core-doc-check` / `ux-walkthrough` / `presentation-contract` 与本次纯迁移版本号修复无关（无前端/UI/核心文档改动），记录 `SKIP:CHECK_NOT_SELECTED`。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `make` / 全量 pre-ready，未创建 worktree；运行期证据由 `/work` 在 heavy 结点经 `scripts/heavy-run.sh --scope host` 生成（经 `scripts/verify-3867.sh`）。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读 `docs/blog.md` 近期上下文（#3827、#3817 于 2026-12-31 批量合并，无与本次版本冲突修复相反的裁定）。
> * `[Core Update Required]`：否（不改核心文档；迁移文件名/版本号与 `defaultMigrationArtifacts` 登记同步，属于实现层修复）。

## 0. 现状核对（只读，baseline `origin/develop` @ 4c53032）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | 迁移目录存在同版本号 `20261230002` 两组文件：`20261230002_identity_media_purge_3827.{up,down}.sql`（#3827）与 `20261230002_settlement_receiver_auth.{up,down}.sql`（#3817）；`golang-migrate` 的 `source/iofs` Init 直接报 `duplicate migration file: 20261230002_settlement_receiver_auth.down.sql` | `backend/database/migrations/20261230002_settlement_receiver_auth.up.sql`、`backend/database/migrations/20261230002_settlement_receiver_auth.down.sql`、`backend/database/migrations/20261230002_identity_media_purge_3827.{up,down}.sql` | 同一 `(version, direction)` 被两个 Issue 占用，迁移源无法初始化 |
| F2 | 历史顺序：#3827 提交 `d2aedaa7e`（2026-12-30 20:27 UTC）先合入；#3817 的版本改名提交 `492c77b95`（2026-12-30 20:38 UTC）随后把原 `20261230001` 改为 `20261230002`，PR #3865（`b5b00454e`）后合入 | `git log --oneline -- backend/database/migrations/20261230002_settlement_receiver_auth.up.sql` | #3817 的改名未避开 #3827 已占用的 `20261230002`，是本次冲突根因 |
| F3 | `defaultMigrationArtifacts` 中 #3817 的三条工件断言（`settlement_receiver_auths`、`merchant_settlement_configs.receiver_name`、`receiver_account_masked`）与 #3827 的两条工件断言都登记为 `20261230002` | `backend/database/db.go:502-504`、`backend/database/db.go:539-540` | 登记版本必须跟随 #3817 迁移后移，避免同号 |
| F4 | `scripts/verify-3817.sh r2` 硬编码 `20261230002_settlement_receiver_auth.{up,down}.sql` 与 `{20261230002, ...}` 工件断言 | `scripts/verify-3817.sh:231-247` | 迁移改名后该验证行必须同步 |
| F5 | 整目录版本唯一回归已存在：`TestMigrationVersionsUnique3299` 用与生产相同的 `iofs.New(os.DirFS("."), "migrations")` 解析路径，任何 `(version, direction)` 重复即 FAIL；但 handlers 包 `TestMain` 的 `prepare run database` 在任何 handler 用例之前就因 `iofs` Init 失败，导致整包失败 | `backend/database/tenant_user_profiles_3299_test.go:184-204`、`backend/handlers/main_test.go:220-232` | 修复后需以 R2（database 整目录解析）与 R3（handlers TestMain prepare + 定向用例）双证回归 |
| F6 | 当前迁移目录最大版本为 `20261230002`，`20261230003` 无任何文件/代码/文档引用 | `ls backend/database/migrations/ \| tail`（无 20261230003/20261230004） | #3817 迁移应顺延为下一个空闲版本 `20261230003` |
| F7 | #3827 迁移/测试/文档均以 `20261230002` 为契约：`identity_media_purge_3827_test.go` 检查 `base := "20261230002_identity_media_purge_3827"` 与 `MigrationArtifactRegisteredForTest(20261230002, ...)`；`docs/cases/id-photos.md:482` 写明版本 `20261230002` | `backend/database/identity_media_purge_3827_test.go:15-52`、`docs/cases/id-photos.md:482` | 不得改动 #3827 已合并迁移/测试/文档；只移动后合入且与 #3827 冲突的 #3817 |
| F8 | #3817 的历史 Accepted Plan 与历史证据（`docs/evidence/3817/plan.md`、`docs/evidence/3817/R2-migration-registration.txt`）记录当时的 `20261230002` 文件名；对应 Issue 已 done | `docs/evidence/3817/plan.md`、`docs/evidence/3817/R2-migration-registration.txt` | 冻结的历史证据不重写；在 #3867 计划 Decision Lock 记录 supersedes 关系，仅更新可重跑的 `scripts/verify-3817.sh` 路径/版本断言 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 | 具体处置步骤 |
|---|---|
| handlers 包 gate-wave 失败：`FATAL: prepare run database: template: build failed: migration source: iofs: failed to init driver with path .: duplicate migration file: 20261230002_settlement_receiver_auth.down.sql` | D1 将 #3817 迁移 up/down 改名为 `20261230003_settlement_receiver_auth.{up,down}.sql`（不改 SQL 内容）；D2 同步 `defaultMigrationArtifacts` 三条 #3817 工件版本为 `20261230003`；D3 同步 `scripts/verify-3817.sh r2`；R1/R2/R3 红绿验证 |
| bug 标签任务必须包含回归测试 / 红绿实证 | 复用现有整目录唯一性回归 `TestMigrationVersionsUnique3299`（修复前 FAIL duplicate、修复后 PASS）+ handlers 包 `TestDatabaseIsolation`（修复前 TestMain prepare FATAL、修复后 PASS）；R2/R3 记录红绿证据 |
| 不得引入新冲突或破坏已落地迁移工件 | 保留 #3827 的 `20261230002` 迁移与工件不动；#3817 迁移仅改名/升版本，SQL 语义不变；R1 断言 `20261230002` 仅属 #3827、无重复版本、三条 #3817 工件都在 `20261230003` |

## 变更设计（实现前锁定）

### D1 迁移版本顺延（#3817 独占）

- `git mv backend/database/migrations/20261230002_settlement_receiver_auth.up.sql backend/database/migrations/20261230003_settlement_receiver_auth.up.sql`
- `git mv backend/database/migrations/20261230002_settlement_receiver_auth.down.sql backend/database/migrations/20261230003_settlement_receiver_auth.down.sql`
- **不修改**任何 SQL 语句/注释/索引名；**不触碰** `20261230002_identity_media_purge_3827.{up,down}.sql`。
- 权威依据：#3827 于 2026-12-30 20:27 UTC 先合入且其计划明确占用 `20261230002`；#3817 的 `492c77b95` 于 20:38 UTC 才改为 `20261230002` 且 PR 后合入；生产/预生产若已在 #3827 合并窗口应用过 `20261230002`，改 #3827 会破坏迁移不可变性与已落库 `schema_migrations=20261230002` 状态的工件校验。`20261230003` 是当前迁移目录最大版本 `20261230002` 的下一个空闲版本。

### D2 启动校验工件登记同步

`backend/database/db.go` 中 #3817 的三条 `defaultMigrationArtifacts` 版本 `20261230002` → `20261230003`：
- `{20261230003, "settlement_receiver_auths", "", "分账接收方扫码授权会话表"}`
- `{20261230003, "merchant_settlement_configs", "receiver_name", "分账接收方名称列"}`
- `{20261230003, "merchant_settlement_configs", "receiver_account_masked", "分账接收方脱敏标识列"}`

#3827 的两条（`identity_media_purge_tasks`、`media_assets.content_sha256`）保持 `20261230002` 不动。

### D3 验证脚本同步

- `scripts/verify-3817.sh` 的 `r2` 子命令：迁移路径改为 `20261230003_settlement_receiver_auth.up.sql` / `.down.sql`；三条 `grep -q '{20261230002, ...'` 改为 `{20261230003, ...`。其余 R1–R7 token 与合同（`docs/evidence/3817/plan.md`）不变。
- 新增 `scripts/verify-3867.sh`（#3046 规范）：source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3867`，末行 `verify_lib_finish 3867` 对账；支持 `r1`/`r2`/`r3`/`all`。重命令（`go test`）经 `heavy-run.sh --scope host` 单条持锁执行；输出 token 与本文 `### Evidence Contract` 逐字一致。

### D4 不改动历史冻结证据

- 不重写 `docs/evidence/3817/plan.md`、`docs/evidence/3817/R2-migration-registration.txt`、`docs/evidence/3817/evidence.json` 等已关闭 Issue 的冻结合同/证据；本次修复的 supersede 说明与证据统一落在 `docs/evidence/3867/`。
- 不修改 `docs/cases/id-photos.md`（其描述的是 #3827 正确的 `20261230002` 迁移）。

## Input Truth & Tool Preflight

- **Source of truth**：`backend/database/migrations/` 目录（真实文件名/版本前缀）+ `backend/database/db.go` 的 `defaultMigrationArtifacts` + `scripts/verify-3817.sh r2`；差异核对命令：`ls backend/database/migrations/`、`git grep -n '20261230002' -- backend scripts docs ':!docs/evidence'`。
- **损坏输入拒绝**：up/down 必须成对且非空；同一 `(version, direction)` 全目录唯一；`defaultMigrationArtifacts` 中 #3817 三条必须全部在 `20261230003` 且旧版本不再出现 `settlement_receiver_auths`；任一不满足 → 验证脚本非 0，不得 pass。
- **工具盲区**：静态 grep 无法证明 `iofs` 初始化成功，因此 R2 使用生产同路径 `iofs.New(os.DirFS("."), "migrations")` 的 `TestMigrationVersionsUnique3299` 实测；handlers 包 `TestMain` 需要 PG 测试库（`tuneloop_test`）与模板构建，因此 R3 以 `TestDatabaseIsolation` 触发真实 `prepare run database` 路径；PG/模板不可用属于基础设施失败（exit 2 / FAIL），不得降级为 PASS。
- **Core doc scan**：`AGENTS.md` 核心文档与本次迁移版本号修复无冲突；无 `## Core Update` 需求。
- **重命令边界**：`go test` 经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`；本轮 `/analyze` 未执行任何 go/node/npm/make 命令。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 #3817 迁移改号为 `20261230003`、旧文件不存在、三条工件断言改到新版本、#3827 保持 `20261230002`、`verify-3817.sh r2` 同步、全目录无重复版本 | `backend/database/migrations/20261230003_settlement_receiver_auth.up.sql`、`backend/database/migrations/20261230003_settlement_receiver_auth.down.sql`、`backend/database/migrations/20261230002_settlement_receiver_auth.up.sql`、`backend/database/migrations/20261230002_settlement_receiver_auth.down.sql`、`backend/database/db.go`、`scripts/verify-3817.sh` | `bash scripts/verify-3867.sh r1` | 修后工作树（静态核对迁移文件/工件/验证脚本） | 迁移/启动校验静态 | up/down 成对且内容含建表/两列/删表/删列；旧名 `20261230002_settlement_receiver_auth.*` 不存在；`db.go` 含三条 `{20261230003, ...}` 且无 `{20261230002, "settlement_receiver_auths"`；#3827 两条仍为 `20261230002` 且文件仍在；`verify-3817.sh` 指向新路径/版本且无旧路径；迁移目录同版本号重复数=0；`R1_UP_DOWN_PAIR_EXIT=0` `R1_UP_HAS_TABLE=1` `R1_UP_HAS_COLUMNS=1` `R1_DOWN_DROPS=1` `R1_OLD_FILES_ABSENT=1` `R1_DB_ARTIFACTS_NEW=1` `R1_DB_ARTIFACTS_OLD_ABSENT=1` `R1_VERIFY_3817_UPDATED=1` `R1_3827_INTACT=1` `R1_DUPLICATE_VERSION_COUNT=0` | `bash scripts/verify-3867.sh r1` → `docs/evidence/3867/R1-migration-version.txt` |
| R2 整目录迁移源（生产同路径 `iofs`）版本唯一性回归 | `backend/database/tenant_user_profiles_3299_test.go`、`backend/database/migrations/20261230003_settlement_receiver_auth.up.sql`、`backend/database/migrations/20261230003_settlement_receiver_auth.down.sql` | `bash scripts/verify-3867.sh r2`（`cd backend && go test ./database -run '^TestMigrationVersionsUnique3299$' -count=1 -v`） | 修后工作树；负例为重复版本目录（修复前） | Go（无 DB，真实 iofs 解析） | 测试 exit 0、`R3_VERSIONS_UNIQUE=1` 出现在输出、无 `duplicate migration file` 错误；`R2_DATABASE_TEST_EXIT=0` `R2_DATABASE_TEST_RAN=1` `R2_VERSIONS_UNIQUE=1` `R2_DUPLICATE_ERROR_ABSENT=1` | `bash scripts/verify-3867.sh r2` → `docs/evidence/3867/R2-migration-source-unique.txt` |
| R3 handlers 包 `TestMain` prepare 路径恢复（原失败面） | `backend/handlers/main_test.go`、`backend/database/migrations/20261230003_settlement_receiver_auth.up.sql`、`backend/database/migrations/20261230003_settlement_receiver_auth.down.sql` | `bash scripts/verify-3867.sh r3`（`cd backend && go test ./handlers -run '^TestDatabaseIsolation$' -count=1 -v`） | 修后工作树；负例为重复版本时 `FATAL: prepare run database ... duplicate migration file` | Go（handlers TestMain + PG 测试库模板） | 测试 exit 0、输出 `--- PASS: TestDatabaseIsolation`、无 `FATAL: prepare run database` 与 `duplicate migration file`；`R3_HANDLERS_TEST_EXIT=0` `R3_HANDLERS_TEST_RAN=1` `R3_HANDLERS_PREPARE_OK=1` `R3_DUPLICATE_ERROR_ABSENT=1` | `bash scripts/verify-3867.sh r3` → `docs/evidence/3867/R3-handlers-prepare.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | 迁移文件/工件登记/验证脚本静态核对 + 全目录版本重复扫描（只读） |
| R2 | test | Go 定向回归（`iofs` 生产同路径解析整目录，无 DB 依赖） |
| R3 | test | Go 定向回归（handlers `TestMain` 真实 `prepare run database` 路径） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 修后迁移目录（含 `20261230003_settlement_receiver_auth.{up,down}.sql` 与 `20261230002_identity_media_purge_3827.{up,down}.sql`）、`db.go`、`scripts/verify-3817.sh` | `bash scripts/verify-3867.sh r1`（只读静态核对与版本扫描） | `docs/evidence/3867/R1-migration-version.txt`（文本：provenance + token + RESULT） |
| R2 | 真实迁移目录（修复后单号），负例 fixture = 修复前同号 `20261230002` 目录；测试 `TestMigrationVersionsUnique3299` | `bash scripts/verify-3867.sh r2`（`go test ./database -run '^TestMigrationVersionsUnique3299$' -count=1 -v`） | `docs/evidence/3867/R2-migration-source-unique.txt`（文本） |
| R3 | 真实迁移目录 + 可用 PG 测试库模板（`tuneloop_test`），测试 `TestDatabaseIsolation` 强制触发 handlers `TestMain` prepare | `bash scripts/verify-3867.sh r3`（`go test ./handlers -run '^TestDatabaseIsolation$' -count=1 -v`） | `docs/evidence/3867/R3-handlers-prepare.txt`（文本） |

### Assertions

- **provenance**：每份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3867`）；`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3867 --dir docs/evidence/3867` 调用 `contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **R1**：`20261230003_settlement_receiver_auth.{up,down}.sql` 存在且非空；up 含 `CREATE TABLE IF NOT EXISTS settlement_receiver_auths` 与 `receiver_name`/`receiver_account_masked`；down 含 `DROP TABLE IF EXISTS settlement_receiver_auths` 与两列 `DROP COLUMN IF EXISTS`；旧名 `20261230002_settlement_receiver_auth.{up,down}.sql` 不存在；`db.go` 三条 #3817 工件为 `20261230003` 且无旧版本 `settlement_receiver_auths` 断言；#3827 文件与 `db.go` 两条 `20261230002` 工件不变；`verify-3817.sh` 含新路径与 `{20261230003,` 三条 grep、不含 `20261230002_settlement_receiver_auth`；全部迁移 up/down 按版本计数无任何版本 >2 个方向文件或同方向重复（`R1_DUPLICATE_VERSION_COUNT=0`）。
- **R2**：`TestMigrationVersionsUnique3299` PASS 且 `R3_VERSIONS_UNIQUE=1`；输出无 `duplicate migration file` / `ErrDuplicateMigration`；负例：修复前目录含两个 `20261230002` 同名方向文件时该命令必 FAIL（红绿）。
- **R3**：`TestDatabaseIsolation` PASS；输出无 `FATAL: prepare run database` / `duplicate migration file`；负例：修复前 handlers 包 `TestMain` 直接 FATAL（红绿）。
- **negative（全局）**：任何产物出现 `duplicate migration file`、`FATAL: prepare run database`、`FULL_SUITE_EXIT=`、`PANIC_COUNT=` → 判红（本单不跑全量套件）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3867/R1-migration-version.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3867/R2-migration-source-unique.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3867/R3-handlers-prepare.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3867.sh r1` | `docs/evidence/3867/R1-migration-version.txt` | exit 0；首行 provenance；`R1_UP_DOWN_PAIR_EXIT=0` `R1_UP_HAS_TABLE=1` `R1_UP_HAS_COLUMNS=1` `R1_DOWN_DROPS=1` `R1_OLD_FILES_ABSENT=1` `R1_DB_ARTIFACTS_NEW=1` `R1_DB_ARTIFACTS_OLD_ABSENT=1` `R1_VERIFY_3817_UPDATED=1` `R1_3827_INTACT=1` `R1_DUPLICATE_VERSION_COUNT=0`；末行 `RESULT: PASS` | 10 个 token 取断言列值 | 迁移未改名或旧文件残留 → `R1_OLD_FILES_ABSENT=0`；`db.go` 缺任一新版本工件或仍有旧版本断言 → `R1_DB_ARTIFACTS_NEW=0`/`R1_DB_ARTIFACTS_OLD_ABSENT=0`；`verify-3817.sh` 仍指旧名或未改 grep → `R1_VERIFY_3817_UPDATED=0`；#3827 被改动/删改 20261230002 → `R1_3827_INTACT=0`；仍存在重复版本迁移 → `R1_DUPLICATE_VERSION_COUNT` 非 0 | dev |
| R2 | `bash scripts/verify-3867.sh r2` | `docs/evidence/3867/R2-migration-source-unique.txt` | exit 0；首行 provenance；`R2_DATABASE_TEST_EXIT=0` `R2_DATABASE_TEST_RAN=1` `R2_VERSIONS_UNIQUE=1` `R2_DUPLICATE_ERROR_ABSENT=1`；末行 `RESULT: PASS` | 4 个 token 取断言列值 | 重复版本未修复 → 测试 exit 非 0 且 `R2_DUPLICATE_ERROR_ABSENT=0`；测试未执行 → `R2_DATABASE_TEST_RAN=0`；`R3_VERSIONS_UNIQUE` 缺失/非 1 → `R2_VERSIONS_UNIQUE=0` | dev |
| R3 | `bash scripts/verify-3867.sh r3` | `docs/evidence/3867/R3-handlers-prepare.txt` | exit 0；首行 provenance；`R3_HANDLERS_TEST_EXIT=0` `R3_HANDLERS_TEST_RAN=1` `R3_HANDLERS_PREPARE_OK=1` `R3_DUPLICATE_ERROR_ABSENT=1`；末行 `RESULT: PASS` | 4 个 token 取断言列值 | handlers `TestMain` prepare 仍 FATAL → exit 非 0、`R3_HANDLERS_PREPARE_OK=0`、`R3_DUPLICATE_ERROR_ABSENT=0`；未执行用例 → `R3_HANDLERS_TEST_RAN=0`；PG/模板基础设施失败 → exit 非 0 且不得伪装 PASS | dev |

## Bug Reflection Matrix

| 字段 | 内容 |
|---|---|
| symptom | gate wave `tuneloop-backend/handlers` 失败：`FATAL: prepare run database: template: build failed: migration source: iofs: failed to init driver with path .: duplicate migration file: 20261230002_settlement_receiver_auth.down.sql` |
| trigger | gate wave 在 `4c53032` 运行 `go test ./handlers`，`TestMain` 调用 `prepare run database` 初始化迁移源 |
| root cause | #3817 的 Rev 3（`492c77b95`）把迁移从 `20261230001` 改到 `20261230002`，但 #3827（`d2aedaa7e`）已先合入占用 `20261230002`，两个 up/down 对同号 |
| test blind spot | 两个 Issue 的单测只校验自己的迁移文件对与工件；整目录 `iofs` 唯一性测试（`TestMigrationVersionsUnique3299`）在 database 包，handlers 波次只暴露为 `TestMain` FATAL，合并前无跨分支版本占用检查 |
| same-class paths | `backend/database/migrations/` 其余同号碰撞、`backend/database/db.go` 的 `defaultMigrationArtifacts` 同版本跨 Issue 登记、`scripts/verify-3817.sh r2` 硬编码旧版本断言、handlers/database 两个包的迁移解析入口 |
| fix layer | 迁移文件命名（版本号空间）+ 启动校验工件登记 `db.go` + 验证脚本 `scripts/verify-3817.sh`；不做应用层 workaround |
| red-green | 红：修复前 `go test ./database -run '^TestMigrationVersionsUnique3299$'` 报 duplicate 失败，`go test ./handlers -run '^TestDatabaseIsolation$'` 在 `TestMain` FATAL；绿：改名/改登记后两者均 PASS（R2/R3 产物） |
| prevention | 新迁移必须取 `backend/database/migrations/` 当前最大版本的下一号码并避开同窗口其他 Issue 的计划占位；合并前由 `TestMigrationVersionsUnique3299`（真实 `iofs` 解析）与 `verify-3867.sh r1` 版本扫描兜底；不得为腾号改写已合并迁移（#3827 保持 `20261230002`） |

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|------|---------------|
| D1 | 冲突处理方向：#3817 顺延到 `20261230003`，#3827 保持 `20261230002` 不动（#3827 先合入且其计划已占用 `20261230002`；迁移不可变；避免破坏已落库 `schema_migrations=20261230002` 环境的工件校验） | Architect 已锁定 |
| D2 | 历史冻结证据不改写：`docs/evidence/3817/plan.md` 与 R2 历史产物保持原样；#3867 记录 supersede，`scripts/verify-3817.sh r2` 更新为新路径/版本且其 token 集合不变 | Architect 已锁定 |
| D3 | 只改版本号/文件名/登记，不改 SQL 语义、表结构、索引名、down 顺序；不触碰 #3827 迁移、测试、`docs/cases/id-photos.md` | Architect 已锁定 |
| D4 | selector 告警登记：`WARN:CHECK_UNKNOWN_TAG status:todo` / `from:gate` 为流程标签；selector 返回 5 模块（`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `contract-check.md`）；`checks_applied` 按此写入；未选模块不打开，记录 `SKIP:CHECK_NOT_SELECTED` | Architect 已锁定 |
| D5 | 本单为 `bug`，必须包含 `## Bug Reflection Matrix` 并复用现有整目录唯一性回归作为红绿实证；不新增重复测试文件 | Architect 已锁定 |
| D6 | `TestDatabaseIsolation` 仅作为 handlers `TestMain` prepare 可达性触发器（非业务逻辑验收）；真实 PG 测试库不可用属基础设施失败，不得判 PASS | Architect 已锁定 |

## Out of Scope

- 不修改 `20261230002_identity_media_purge_3827.{up,down}.sql`、`backend/database/identity_media_purge_3827_test.go`、`scripts/verify-3827.sh`、`docs/cases/id-photos.md` 等 #3827 相关文件。
- 不改变 #3817/#3827 迁移的 SQL 语义、列类型、索引名或 down 语句内容；不新增/删除业务表列。
- 不重写 `docs/evidence/3817/` 下冻结的 Accepted Plan 与历史证据产物。
- 不修改 `scripts/contract-tokens.sh`、`scripts/verify-lib.sh`、`scripts/plan-lint.sh` 等共享验证器（无需 affected-suite 合同行）。
- 不运行全量 `go test ./...` / 全量 pre-ready；全量 gate 由单独批次 gate 承担。
- 不执行预生产/生产部署或数据库操作；本单不触碰任何真实环境数据库。

### Workload

- Size: S
- Basis: 2 个迁移文件改名（不改 SQL 内容）+ `db.go` 3 条工件版本常量 + `scripts/verify-3817.sh` 5 处路径/断言 + 新增 1 个证据 runner `scripts/verify-3867.sh` + 3 份证据产物；无前端、无表结构语义变化、无外部依赖。
- Confidence: high（冲突根因、合并时序、工件登记与既有回归测试均已只读核对至 `4c53032`；`TestMigrationVersionsUnique3299` 为首个可红绿验证的既有回归）。

### Files（变更文件清单）

迁移与实现：

- `backend/database/migrations/20261230003_settlement_receiver_auth.up.sql`
- `backend/database/migrations/20261230003_settlement_receiver_auth.down.sql`
- `backend/database/migrations/20261230002_settlement_receiver_auth.up.sql`
- `backend/database/migrations/20261230002_settlement_receiver_auth.down.sql`
- `backend/database/db.go`
- `backend/database/tenant_user_profiles_3299_test.go`
- `backend/handlers/main_test.go`
- `scripts/verify-3817.sh`
- `scripts/verify-3867.sh`

证据产物：

- `docs/evidence/3867/plan.md`
- `docs/evidence/3867/R1-migration-version.txt`
- `docs/evidence/3867/R2-migration-source-unique.txt`
- `docs/evidence/3867/R3-handlers-prepare.txt`
- `docs/evidence/3867/evidence.json`
- `docs/evidence/3867/pre-ready-3867.json`

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1214*

