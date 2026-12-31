## Accepted Plan (Rev 1)

Issue: #3866 — [gate-wave] tuneloop-backend/database failure at 4c53032
Checks-Index: v1
Tags: bug, status:todo, from:gate, code:go

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,from:gate,code:go,tests,docs" --files "backend/database/migrations/20261230002_settlement_receiver_auth.up.sql,backend/database/migrations/20261230002_settlement_receiver_auth.down.sql,backend/database/migrations/20261230003_settlement_receiver_auth.up.sql,backend/database/migrations/20261230003_settlement_receiver_auth.down.sql,backend/database/db.go,scripts/verify-3817.sh,scripts/verify-3866.sh,docs/evidence/3866/plan.md,docs/evidence/3866/R1-migration-gate-tests.txt,docs/evidence/3866/R2-migration-version-unique-static.txt,docs/evidence/3866/R3-go-build.txt" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`。
> * `WARN:CHECK_UNKNOWN_TAG from:gate`、`WARN:CHECK_UNKNOWN_TAG tests`、`WARN:CHECK_UNKNOWN_TAG docs`（流程/领域标签，不是 checks 模块名；登记于 Decision Lock D5，不静默忽略）。
> * `WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,contract-check.md,external-api-check.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`；本单涉及 migration 文件名/版本号唯一性（非结构 SQL 语义变更），已只读核对 `AGENTS.md` 迁移纪律与 `backend/database/db.go` 工件登记，migration 结构正确性由既有 `TestMigrationVersionsUnique3299` 与 `TestTenantIDP4Batch1*` 回归承担。
> * 已选 `frontend-diag.md` 与 `enum-validation.md` 的适用性判定：本单不触碰前端文件，无浏览器/Console 错误（frontend-diag 不适用）；不新增硬编码业务枚举字符串，仅迁移文件名与整数版本常量（enum-validation 不适用，R2 静态核对仍确认版本号唯一且一致）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `ls` / selector / `contract-tokens.sh --lint-plan` / `plan-lint.sh`），未运行 `go build/test` / `npm` / `make` / 全量 pre-ready，未创建 worktree；重命令证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期上下文（最新批量完成含 #3827、#3817，无与 #3866 冲突的既有结论）。
> * `[Core Update Required]`：无（`AGENTS.md` 已明确规定迁移版本成对/不得与已占版本冲突、模型/工件登记与启动校验；本单修复与该口径一致，不改核心文档）。

## 0. 现状核对（只读，baseline `origin/develop` @ `4c5303292`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | 迁移目录同时存在两组版本 `20261230002` 文件：`20261230002_identity_media_purge_3827.{up,down}.sql`（#3827）与 `20261230002_settlement_receiver_auth.{up,down}.sql`（#3817）；`golang-migrate` 的 `source/iofs` 对同 `(version, direction)` 解析报 `duplicate migration file: 20261230002_settlement_receiver_auth.down.sql` | `backend/database/migrations/`（`ls`）；`git log --oneline -- .../20261230002_identity_media_purge_3827.up.sql .../20261230002_settlement_receiver_auth.up.sql` | 迁移目录无法被生产同款 runner 解析，启动/演练回放直接失败 |
| F2 | 合并顺序：`6729b6930`（Merge PR #3863 / issue-3827，2026-12-30 19:06 -0500）先合入 #3827 的 `20261230002`；`492c77b95`（#3817）把本单迁移从 `20261230001` 改名为 `20261230002`（文档理由为避开 #3824 已占用的 `20261230001`），但未考虑此后/同时合入的 #3827 也占用了 `20261230002`；`b5b00454e` 随后合入 #3817 | `git show --stat 492c77b95`；`git show --stat 6729b6930`；`git log --oneline -15` | 后者合入的 #3817 必须顺延到下一个未占用版本，不能复用已合并的 #3827 版本 |
| F3 | gate-wave 失败测试：`TestTenantIDP4Batch1MigrationUp` / `MigrationDown` / `DriftFailsFast` / `StartupValidation` / `TenantScope` 均在 `DRILL_DB_BUILD=FAIL`（回放迁移链时 duplicate）；`TestMigrationVersionsUnique3299` 在 `iofs.New` 上因 duplicate 失败 | `tenant_id_p4_batch1_2643_test.go:539,607,660,675,750`；`tenant_user_profiles_3299_test.go:186` | 修复后整目录可解析，5 个 P4 批 1 测试与整目录唯一性测试均通过 |
| F4 | `defaultMigrationArtifacts` 中 #3817 的三条工件断言使用版本 `20261230002`（表 `settlement_receiver_auths` + 列 `merchant_settlement_configs.receiver_name` / `receiver_account_masked`）；#3827 的 2 条身份媒体工件也使用 `20261230002`（表 `identity_media_purge_tasks` + 列 `media_assets.content_sha256`） | `backend/database/db.go:502-504`（#3817）、`:539-540`（#3827） | 重命名 #3817 迁移后必须同步这 3 条工件版本到新版本，且保持 #3827 的 2 条仍为 `20261230002` |
| F5 | 可执行校验脚本 `scripts/verify-3817.sh` 的 `r2` 子命令硬编码旧迁移路径 `20261230002_settlement_receiver_auth.{up,down}.sql` 及 3 条 `grep '{20261230002, ...'` | `scripts/verify-3817.sh:231-247` | 不更新则 #3817 的 R2 校验脚本在新基线必然失败 |
| F6 | 当前迁移目录最大版本为 `20261230002`，`20261230003` 尚未被占用（`ls backend/database/migrations/ | grep 20261230003` 为空）；除 `db.go`/`verify-3817.sh` 外，无其它 `backend`/`scripts` 代码引用 `20261230002_settlement_receiver_auth` | `backend/database/migrations/`；`git grep -n 20261230002 -- backend scripts` | 采用 `20261230003` 作为 #3817 迁移新版本，严格大于当前最大值且无冲突 |
| F7 | 历史 #3817 的冻结计划与证据快照（`docs/evidence/3817/plan.md`、`R1-backend-auth.txt`、`R2-migration-registration.txt`、`evidence.json`）中仍记录当时版本 `20261230002` | `git grep -n 20261230002 -- docs/evidence/3817` | 冻结历史计划/证据不重写（保持审计快照与 plan-source 历史一致性）；本单只更新可执行脚本与当前实现并在 `Out of Scope` 登记 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| 修复 gate-wave `tuneloop-backend/database` test 失败：迁移目录不得有重复 `(version, direction)` | D1：将后合入的 #3817 迁移对由 `20261230002_settlement_receiver_auth.{up,down}.sql` 改名为 `20261230003_settlement_receiver_auth.{up,down}.sql`（SQL 内容不变，`git mv`），保留 #3827 已合并的 `20261230002_identity_media_purge_3827.{up,down}.sql` 不动 |
| 启动校验/工件断言与迁移版本保持一致 | D2：`backend/database/db.go` 仅把 #3817 的 3 条工件版本 `20261230002` → `20261230003`；#3827 的 2 条身份媒体工件保持 `20261230002` |
| #3817 可执行回归脚本不因改名失效 | D3：`scripts/verify-3817.sh` 的 `r2` 路径与 3 条 grep 断言改为 `20261230003_settlement_receiver_auth` / `{20261230003, ...`；其余既有行 token 不变 |
| 验证失败测试修复（红→绿）且不引入回归 | D4：新增 `scripts/verify-3866.sh`：R1 运行 `cd backend && go test ./database -run 'TestMigrationVersionsUnique3299' -count=1` 与 `cd backend && go test ./database -run 'TestTenantIDP4Batch1' -count=1`（强制 `TENANT_ID_DRILL_STRICT=1` 防止跳过），断言唯一性 token 与 P4 5 个测试实际 PASS / 钻取库回放成功；R2 静态断言新旧文件/工件版本/verify 脚本/目录唯一性与最大版本；R3 `go build ./...` 编译通过 |
| 不扩大范围、不破坏已合并迁移 | 仅重命名 #3817 后合入迁移，不改 #3824 / #3827 迁移；不改 SQL 结构；不改历史冻结证据快照；全量 gate 由批次/父级承担，本单不跑全量 `go test ./...` |

## 变更设计（实现前锁定）

### D1 迁移文件改名（#3817 → `20261230003`）

1. `git mv backend/database/migrations/20261230002_settlement_receiver_auth.up.sql backend/database/migrations/20261230003_settlement_receiver_auth.up.sql`
2. `git mv backend/database/migrations/20261230002_settlement_receiver_auth.down.sql backend/database/migrations/20261230003_settlement_receiver_auth.down.sql`
3. 文件内容保持逐字节不变（up：`CREATE TABLE IF NOT EXISTS settlement_receiver_auths` + 两个索引 + `merchant_settlement_configs` 两列；down：删索引/删表/删两列）。必须 up/down 成对改名，否则仅改 up 仍会因 down 同名版本触发 duplicate。
4. 不修改 #3824 `20261230001_notification_audience_3824.{up,down}.sql`、#3827 `20261230002_identity_media_purge_3827.{up,down}.sql` 及其已有迁移。

### D2 `backend/database/db.go`：工件版本同步

- 将 `defaultMigrationArtifacts` 中 #3817 的 3 条：
  - `{20261230002, "settlement_receiver_auths", "", "分账接收方扫码授权会话表"}`
  - `{20261230002, "merchant_settlement_configs", "receiver_name", "分账接收方名称列"}`
  - `{20261230002, "merchant_settlement_configs", "receiver_account_masked", "分账接收方脱敏标识列"}`
  
  全部改为版本 `20261230003`。
- 保持 #3827 的 `{20261230002, "identity_media_purge_tasks", "", ...}` 与 `{20261230002, "media_assets", "content_sha256", ...}` 不动；不改 `modelsToValidate` / 模型定义。

### D3 `scripts/verify-3817.sh`：`r2` 可执行回归同步

- `r2)` 分支 `local up/down` 路径改为 `20261230003_settlement_receiver_auth.{up,down}.sql`。
- 三条 grep 工件断言改为匹配 `{20261230003, "settlement_receiver_auths"`、`{20261230003, "merchant_settlement_configs", "receiver_name"`、`{20261230003, "merchant_settlement_configs", "receiver_account_masked"`。
- 其余 `R2_*` token、行/列内容断言与除 `r2` 外的既有行分支不变。

### D4 新增证据 runner `scripts/verify-3866.sh`（3 行合同）

- 结构沿用 `scripts/verify-3817.sh` / `scripts/verify-3819.sh`：repo-local `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3866`；末行 `verify_lib_finish 3866`；支持 `r1` / `r2` / `r3` / `all`；重命令（`go test` / `go build`）经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3866/R*.txt`；不跑全量 `go test ./...` 与全量 pre-ready。
- `r1` → `docs/evidence/3866/R1-migration-gate-tests.txt`：以 `TENANT_ID_DRILL_STRICT=1` 运行 `cd backend && go test ./database -run 'TestMigrationVersionsUnique3299' -count=1 -v`，再 `cd backend && go test ./database -run 'TestTenantIDP4Batch1' -count=1 -v`（覆盖 `TestTenantIDP4Batch1MigrationUp` / `Down` / `DriftFailsFast` / `StartupValidation` / `TenantScope` 与整目录唯一性）；断言测试退出码 0、日志含唯一性通过结论（`R3_VERSIONS_UNIQUE=1` 来自测试本身）、日志不含 `DRILL_DB_BUILD=FAIL` 且含 `DRILL_MIGRATIONS_APPLIED=1`、5 个 `--- PASS: TestTenantIDP4Batch1` 结果（无 `--- SKIP`）；输出 `R1_GO_TEST_EXIT=0`、`R1_VERSIONS_UNIQUE=1`、`R1_P4_DRILL_REPLAY_OK=1`、`R1_P4_TESTS_PASSED=5`。
- `r2` → `docs/evidence/3866/R2-migration-version-unique-static.txt`：只读静态核对：
  - 新迁移对 `20261230003_settlement_receiver_auth.{up,down}.sql` 非空且内容含建表/两列/删表/删列关键字 → `R2_NEW_PAIR_EXIT=0`、`R2_UP_DOWN_CONTENT=1`；
  - 旧文件 `20261230002_settlement_receiver_auth.{up,down}.sql` 均不存在 → `R2_OLD_FILES_ABSENT=1`；
  - `db.go` 中 settlement 3 条工件版本均为 `20261230003` 且旧 `20261230002` settlement 工件为 0 条，identity 2 条仍为 `20261230002` → `R2_DB_ARTIFACTS_NEW=1`、`R2_DB_ARTIFACTS_OLD=0`、`R2_IDENTITY_ARTIFACTS_INTACT=1`；
  - `verify-3817.sh` 不再引用 `20261230002_settlement` / `{20261230002, "settlement...` 且已引用 `20261230003` 路径与 3 条 grep → `R2_VERIFY_SCRIPT_UPDATED=1`；
  - 迁移目录 `(version, direction)` 全目录无重复且当前最大版本为 `20261230003` → `R2_DIR_VERSIONS_UNIQUE=1`、`R2_MAX_VERSION_OK=1`。
- `r3` → `docs/evidence/3866/R3-go-build.txt`：运行 `cd backend && go build ./...` 经 heavy-run，输出 `R3_GO_BUILD_EXIT=0`。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3866.sh all` 生成 R1–R3 产物，并写 `docs/evidence/3866/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`）与 `docs/evidence/3866/pre-ready-3866.json`。
- 不新增 Go 测试文件：`TestMigrationVersionsUnique3299` 已是对整目录 `(version, direction)` 唯一性的既有守卫；R1 直接复跑 gate 失败测试作为红绿实证，R2 提供新旧路径/工件版本一致性静态断言。

## 被翻转的既有断言（语义变更强制清单）

本单不改动既有测试断言：`TestMigrationVersionsUnique3299`、`TestTenantIDP4Batch1*`、`identity_media_purge_3827_test.go`、`db_artifacts_3824_test.go` 的期望语义保持不变（唯一性/回放/工件登记语义本就正确，只是 #3817 迁移版本与之冲突）。`scripts/verify-3817.sh r2` 仅同步文件路径与工件版本字面值，其 8 个 `R2_*` token 期望值不变。

| 文件:行 | 期望（保持） | 理由 |
|---|---|---|
| `backend/database/tenant_user_profiles_3299_test.go:178-202` | 整目录 `(version, direction)` 唯一 | 既有守卫，R1 复跑 |
| `backend/database/tenant_id_p4_batch1_2643_test.go:538-760` | 弹射库回放迁移链并执行 5 个 P4 批 1 测试 | 既有回归，R1 复跑 |
| `backend/database/identity_media_purge_3827_test.go:15-52` | #3827 迁移名 `20261230002_identity_media_purge_3827` 且工件版本 `20261230002` | 本单不改 #3827 |
| `scripts/verify-3817.sh:228-260` | `R2_MIGRATION_PAIR_EXIT=0` 等 8 个 token | 仅版本/路径字面值更新，语义不变 |

## Dependencies

无

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| gate-wave `tuneloop-backend/database` 失败：`TestTenantIDP4Batch1*` 5 项与 `TestMigrationVersionsUnique3299` 均报 `duplicate migration file: 20261230002_settlement_receiver_auth.down.sql` | 合并 #3817（`b5b00454e`）到已含 #3827（`6729b6930`）的 `develop` 后运行 database 测试/服务启动 | #3817 的 `492c77b95` 把迁移版本从被 #3824 占用的 `20261230001` 改成 `20261230002`，但该版本已被先后合并的 #3827 迁移占用，未做全目录最大版本核对 | #3817 的 `verify-3817.sh r2` 只检查自家迁移文件名与 SQL 关键字，未解析整目录 `(version, direction)` 唯一性；其计划未纳入既有的 `TestMigrationVersionsUnique3299` | 任何并发开发/顺延版本的 migration（#3824 `20261230001`、#3827 `20261230002`、本单 `20261230003`）；所有新增 migration 的 up/down 对 | 后合并的 #3817 迁移对改名到下一个未占用版本 `20261230003`（`backend/database/migrations/`） | 红：gate 失败日志含 `duplicate migration file`（`TestMigrationVersionsUnique3299` 与 P4 演练）；绿：R1 重跑同组测试退出 0 且唯一性 token 为通过 | 选择版本前先扫描目录最大版本（`ls migrations` + `sort` + `tail`）并运行 `TestMigrationVersionsUnique3299`；R2 静态断言目录唯一与 max=`20261230003` |
| 服务启动 `RunMigrationsWithLogging` / `RunMigrations` 解析迁移失败（不限于测试） | 部署包含 #3817 与 #3827 的构建并启动后端 | 同根因：golang-migrate `source/iofs.Init` → `source.Migrations.Append` 对同版本同方向文件返回 `ErrDuplicateMigration` | 单测若只读本单迁移对会误判通过；gate 以包级测试才暴露 | dev/pre/prod 启动、P4 drill DB、任何 `migrate.NewWithDatabaseInstance` 调用 | 迁移目录文件名（不改 SQL 语义） | R1 通过 `RunMigrations` 同路径的 P4 演练（`DRILL_MIGRATIONS_APPLIED=1`、无 `DRILL_DB_BUILD=FAIL`）与 `iofs.New` 唯一性测试证实整目录可解析 | 计划/验收合同固定加入整目录唯一性断言 R1；未来重命名迁移必须重跑 |
| 只改 `up.sql` 不改 `down.sql`，仍报 duplicate（错误实际指向 `.down.sql`） | 手动 mv 只处理 up 文件 | up/down 共享同一 version，`source/iofs` 分别按 direction 检查；任一方向重复都使 Init 失败 | 只检查 up 文件名/内容会漏掉 down 冲突 | 所有 up/down 成对迁移（#3817/#3827/#3824 及历史迁移） | 迁移文件成对 `git mv`（D1） | R2 断言新旧 up/down 对成对与目录 `(version,direction)` 唯一 | R2 token `R2_NEW_PAIR_EXIT` 与 `R2_OLD_FILES_ABSENT` 同时约束成对改名 |
| 迁移改名后 `defaultMigrationArtifacts` 仍挂 `20261230002`，启动校验工件版本不匹配 | 只做 `git mv` 未同步 `db.go` | 版本号同时是迁移文件名与工件断言版本；两处需一致 | 仅跑 `TestMigrationVersionsUnique3299` 不会检查工件版本与迁移文件名对应 | `db.go` 中 #3817 三条工件（表+两列）；未来任何带工件登记的新迁移 | `backend/database/db.go` 3 条 #3817 工件版本改 `20261230003`（D2） | R2 静态断言新版本 3 条存在、旧 settlement 0 条、identity 2 条仍 `20261230002` | R2 token `R2_DB_ARTIFACTS_NEW`/`R2_DB_ARTIFACTS_OLD`/`R2_IDENTITY_ARTIFACTS_INTACT` |
| 误改 #3827 已合并迁移/工件（把 `20261230002_identity_media_purge_3827` 也改名） | 见冲突后想统一改早先合并的 #3827 | 未按合并顺序选“后合入者顺延”；已合并迁移不可变，#3827 已有冻结计划/证据/测试 | 只检查本单新文件会漏掉对 #3827 工件的破坏 | #3827 `identity_media_purge_3827_test.go`、`defaultMigrationArtifacts` identity 两条、`verify-3827.sh` | 保留 #3827 全部 `20261230002` 不动，仅移动 #3817（D1/D2） | R2 `R2_IDENTITY_ARTIFACTS_INTACT=1`；既有 #3827 测试保持 greppable | Decision Lock D1 锁定后合入者顺延；Out of Scope 明确不修改 #3827 |
| 更新 `verify-3817.sh r2` 遗漏，导致 #3817 可执行回归脚本找不到迁移文件/工件 | 只改迁移文件与 `db.go`，未改旧脚本字面值 | `verify-3817.sh` 的 `r2` 硬编码旧路径与 `{20261230002, "settlement...` grep | 既有 gate 只跑 `go test`，不会运行 `verify-3817.sh r2`（脚本属 #3817 证据链） | `scripts/verify-3817.sh` 的 `r2` 迁移路径与 3 条工件 grep | 同步 D3 改 `20261230003` 路径/版本 | R2 `R2_VERIFY_SCRIPT_UPDATED=1`（旧引用为 0、新引用齐备） | 计划 D3 与 Files 纳入同一 fix commit；R2 静态验证脚本字面值 |
| 历史证据快照被误重写，破坏 #3817 冻结计划/证据哈希 | 直接把 `docs/evidence/3817/*` 的 `20261230002` 批量替换为 `20261230003` | 混淆“历史审计快照”与“当前可执行实现”；改历史 plan/evidence 会使 `plan_sha256` 与 comment 不一致 | 只关注 grep 全仓库的旧版本残留，会误伤历史冻结文件 | `docs/evidence/3817/plan.md`、`R1-backend-auth.txt`、`R2-migration-registration.txt`、`evidence.json` | 只改当前实现与可执行脚本；历史快照保持原样并在 Out of Scope 明示（D7/F7） | 计划 Out of Scope 明确排除 `docs/evidence/3817/*`；R2 只断言当前实现与脚本 | Decision Lock D3 锁定历史冻结证据不重写 |
| 修复后迁移版本 `20261230003` 与目录最大值/后续并发版本再次冲突 | 未来另一个 Issue 在旧基线选择同一版本或本单未取到 max+1 | 并发分支各自按旧基线选版本 | 若只在单测中检查自家迁移名，不检查全目录 max/重复 | 未来所有新增 migration；`20261230003` 之后的版本分配 | 计划固定选 `20261230003`（当前 max `20261230002` +1），R2 断言 max 与目录唯一 | R2 `R2_DIR_VERSIONS_UNIQUE=1` 与 `R2_MAX_VERSION_OK=1`；R1 整目录解析唯一边界测试 | 提交前运行 `TestMigrationVersionsUnique3299`；R2 永久校验 max 与唯一性 |
| 改动引入编译错误或未运行受影响包测试 | 改名与 `db.go` 编辑后未编译/未跑包测试 | 变更跨迁移文件与 Go 源文件，需 `go build ./...` 与受影响的 database 测试 | 仅静态 grep 不能证明 Go 包可编译 | `backend/database` 包及所有依赖 `db.go` 的包 | 修复文件编辑 + R1 定向测试 + R3 `go build ./...` | R1 `R1_GO_TEST_EXIT=0` 且 `R1_P4_TESTS_PASSED=5`；R3 `R3_GO_BUILD_EXIT=0` | Evidence Contract 三行（R1 测试 / R2 静态唯一与版本 / R3 编译）全量覆盖本单改动面 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 修复 gate-wave database 失败测试：整目录 `(version,direction)` 唯一 + P4 批 1 演练库回放与 5 个测试通过 | `backend/database/migrations/20261230003_settlement_receiver_auth.up.sql`、`backend/database/migrations/20261230003_settlement_receiver_auth.down.sql`、`backend/database/db.go`、`backend/database/tenant_id_p4_batch1_2643_test.go`、`backend/database/tenant_user_profiles_3299_test.go`、`scripts/verify-3866.sh` | `bash scripts/verify-3866.sh r1`（`TENANT_ID_DRILL_STRICT=1`；`cd backend && go test ./database -run 'TestMigrationVersionsUnique3299' -count=1 -v`，再 `cd backend && go test ./database -run 'TestTenantIDP4Batch1' -count=1 -v`） | fix commit 后干净工作树；重命令经 `heavy-run.sh --scope host`；Postgres 可用 | 后端 Go / database 包（测试 DB 演练） | 测试退出 0；`TestMigrationVersionsUnique3299` 唯一性通过；5 个 `TestTenantIDP4Batch1*` 实际 PASS（非 SKIP）；钻取库回放成功（无 `DRILL_DB_BUILD=FAIL`、有 `DRILL_MIGRATIONS_APPLIED=1`）；`R1_GO_TEST_EXIT=0` `R1_VERSIONS_UNIQUE=1` `R1_P4_DRILL_REPLAY_OK=1` `R1_P4_TESTS_PASSED=5` | `bash scripts/verify-3866.sh r1` → `docs/evidence/3866/R1-migration-gate-tests.txt` |
| R2 迁移版本目录唯一性与新旧路径/工件/校验脚本一致性静态断言 | `backend/database/migrations/20261230002_settlement_receiver_auth.up.sql`、`backend/database/migrations/20261230002_settlement_receiver_auth.down.sql`、`backend/database/migrations/20261230003_settlement_receiver_auth.up.sql`、`backend/database/migrations/20261230003_settlement_receiver_auth.down.sql`、`backend/database/db.go`、`scripts/verify-3817.sh`、`scripts/verify-3866.sh` | `bash scripts/verify-3866.sh r2`（只读 `ls` / `grep` / `awk` 目录版本对与 `db.go` / `verify-3817.sh` 字面值） | fix commit 后干净工作树 | 后端迁移目录与静态一致性 | 新 `20261230003` up/down 成对且内容完整；旧 `20261230002_settlement_receiver_auth.{up,down}.sql` 不存在；`db.go` #3817 3 条工件版本 `20261230003`、旧 settlement 0 条、#3827 identity 2 条仍 `20261230002`；`verify-3817.sh` 引用新版本；目录 `(version,direction)` 唯一且 max=`20261230003`；`R2_NEW_PAIR_EXIT=0` `R2_UP_DOWN_CONTENT=1` `R2_OLD_FILES_ABSENT=1` `R2_DB_ARTIFACTS_NEW=1` `R2_DB_ARTIFACTS_OLD=0` `R2_IDENTITY_ARTIFACTS_INTACT=1` `R2_VERIFY_SCRIPT_UPDATED=1` `R2_DIR_VERSIONS_UNIQUE=1` `R2_MAX_VERSION_OK=1` | `bash scripts/verify-3866.sh r2` → `docs/evidence/3866/R2-migration-version-unique-static.txt` |
| R3 后端全模块编译冒烟 | `backend/database/db.go`、`scripts/verify-3866.sh` | `bash scripts/verify-3866.sh r3`（`cd backend && go build ./...`） | fix commit 后干净工作树；重命令经 `heavy-run.sh --scope host` | 后端 Go 全模块 | 编译退出 0；`R3_GO_BUILD_EXIT=0` | `bash scripts/verify-3866.sh r3` → `docs/evidence/3866/R3-go-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | test | `go test ./database -run ...` 真实运行既有唯一性守卫与 P4 批 1 演练库测试（红→绿实证） |
| R2 | static | 只读静态断言迁移对新旧文件、`db.go` 工件版本、`verify-3817.sh` 引用、目录 `(version,direction)` 唯一性与 max 版本 |
| R3 | static | `go build ./...` 编译退出码 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | fix commit 后干净工作树；迁移目录含 #3817 新 `20261230003_settlement_receiver_auth.{up,down}.sql` 与 #3827 `20261230002_identity_media_purge_3827.{up,down}.sql`；临时演练库 `tuneloop_p4drill` 通过生产同款 `RunMigrations` 回放全链；`TENANT_ID_DRILL_STRICT=1` | `bash scripts/verify-3866.sh r1`（`cd backend && go test ./database -run 'TestMigrationVersionsUnique3299' -count=1 -v`，再 `cd backend && go test ./database -run 'TestTenantIDP4Batch1' -count=1 -v`） | `docs/evidence/3866/R1-migration-gate-tests.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_GO_TEST_EXIT=0` `R1_VERSIONS_UNIQUE=1` `R1_P4_DRILL_REPLAY_OK=1` `R1_P4_TESTS_PASSED=5` | 旧重复版本仍在或仅改 up 未改 down → `iofs` 报 duplicate、测试退出非 0（`R1_VERSIONS_UNIQUE` 归零/`R1_GO_TEST_EXIT` 非 0）；钻取库回放失败 → 出现 `DRILL_DB_BUILD=FAIL`（`R1_P4_DRILL_REPLAY_OK` 归零）；P4 测试被 skip → `R1_P4_TESTS_PASSED` 小于 5；测试日志无唯一性通过结论 → `R1_VERSIONS_UNIQUE` 归零 |
| R2 | fix commit 后干净工作树；新迁移 `20261230003_settlement_receiver_auth.{up,down}.sql` 存在、旧 `20261230002_settlement_receiver_auth.{up,down}.sql` 不存在；`db.go` 中 #3817 工件 3 条版本 `20261230003`、#3827 identity 工件 2 条版本 `20261230002`；`verify-3817.sh` 引用新版本；`migrations/` 全部文件名 | `bash scripts/verify-3866.sh r2`（目录 `(version,direction)` 去重 + 文件/`db.go`/脚本字面值静态断言） | `docs/evidence/3866/R2-migration-version-unique-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_NEW_PAIR_EXIT=0` `R2_UP_DOWN_CONTENT=1` `R2_OLD_FILES_ABSENT=1` `R2_DB_ARTIFACTS_NEW=1` `R2_DB_ARTIFACTS_OLD=0` `R2_IDENTITY_ARTIFACTS_INTACT=1` `R2_VERIFY_SCRIPT_UPDATED=1` `R2_DIR_VERSIONS_UNIQUE=1` `R2_MAX_VERSION_OK=1` | 旧 migration 文件残留或新 up/down 缺一条 → `R2_OLD_FILES_ABSENT`/`R2_NEW_PAIR_EXIT` 失败；SQL 关键字缺失 → `R2_UP_DOWN_CONTENT` 归零；`db.go` 仍含旧 settlement 工件或漏同步新版本或误改 identity 工件 → `R2_DB_ARTIFACTS_NEW`/`R2_DB_ARTIFACTS_OLD`/`R2_IDENTITY_ARTIFACTS_INTACT` 不符；`verify-3817.sh` 仍引用旧路径/旧 grep → `R2_VERIFY_SCRIPT_UPDATED` 归零；目录存在重复 `(version,direction)` 或 max 非 `20261230003` → `R2_DIR_VERSIONS_UNIQUE`/`R2_MAX_VERSION_OK` 归零 |
| R3 | fix commit 后干净工作树；Go 工具链与模块依赖可用；`backend/` 全模块 | `bash scripts/verify-3866.sh r3`（`cd backend && go build ./...`） | `docs/evidence/3866/R3-go-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_GO_BUILD_EXIT=0` | 代码/`db.go` 改动导致任何包编译失败 → `R3_GO_BUILD_EXIT` 非 0 |

### Assertions

- **R1**：`R1_GO_TEST_EXIT=0`、`R1_VERSIONS_UNIQUE=1`、`R1_P4_DRILL_REPLAY_OK=1`、`R1_P4_TESTS_PASSED=5`。语义：修复后整目录迁移 `(version,direction)` 唯一可解析；P4 批 1 5 个测试在强制 DB 模式下实际通过；演练库由生产同款 `RunMigrations` 回放成功。
- **R2**：`R2_NEW_PAIR_EXIT=0`、`R2_UP_DOWN_CONTENT=1`、`R2_OLD_FILES_ABSENT=1`、`R2_DB_ARTIFACTS_NEW=1`、`R2_DB_ARTIFACTS_OLD=0`、`R2_IDENTITY_ARTIFACTS_INTACT=1`、`R2_VERIFY_SCRIPT_UPDATED=1`、`R2_DIR_VERSIONS_UNIQUE=1`、`R2_MAX_VERSION_OK=1`。语义：#3817 迁移对与工件/可执行脚本统一为 `20261230003`；#3827 的 `20261230002` 不受影响；目录无重复且最大版本为 `20261230003`。
- **R3**：`R3_GO_BUILD_EXIT=0`。语义：后端全部包可编译。
- **provenance**：3 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3866` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`FULL_SUITE_EXIT=`；不得使用 `tmp/` 或仓库外路径作为产物；不得用全量 `go test ./...` 代替 R1 定向测试。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3866/R1-migration-gate-tests.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3866/R2-migration-version-unique-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3866/R3-go-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3866/pre-ready-3866.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3866.sh r1` | `docs/evidence/3866/R1-migration-gate-tests.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_GO_TEST_EXIT=0` `R1_VERSIONS_UNIQUE=1` `R1_P4_DRILL_REPLAY_OK=1` `R1_P4_TESTS_PASSED=5` | 4 个 token 取断言列值 | 旧重复版本仍在/仅改 up → 测试失败退出非 0，`R1_GO_TEST_EXIT` 非 0 且 `R1_VERSIONS_UNIQUE` 归零；演练库回放失败出现 `DRILL_DB_BUILD=FAIL` → `R1_P4_DRILL_REPLAY_OK` 归零；测试被 skip → `R1_P4_TESTS_PASSED` 小于 5 | dev |
| R2 | `bash scripts/verify-3866.sh r2` | `docs/evidence/3866/R2-migration-version-unique-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_NEW_PAIR_EXIT=0` `R2_UP_DOWN_CONTENT=1` `R2_OLD_FILES_ABSENT=1` `R2_DB_ARTIFACTS_NEW=1` `R2_DB_ARTIFACTS_OLD=0` `R2_IDENTITY_ARTIFACTS_INTACT=1` `R2_VERIFY_SCRIPT_UPDATED=1` `R2_DIR_VERSIONS_UNIQUE=1` `R2_MAX_VERSION_OK=1` | 9 个 token 取断言列值 | 旧迁移文件残留或新 up/down 缺条 → `R2_OLD_FILES_ABSENT`/`R2_NEW_PAIR_EXIT` 不符；SQL 建/删表列关键字缺失 → `R2_UP_DOWN_CONTENT` 归零；`db.go` 漏改新版本或旧 settlement 残留或误改 identity 工件 → 对应 artifact token 不符；`verify-3817.sh` 仍引用旧路径/旧 grep → `R2_VERIFY_SCRIPT_UPDATED` 归零；目录重复 `(version,direction)` 或 max 非 `20261230003` → `R2_DIR_VERSIONS_UNIQUE`/`R2_MAX_VERSION_OK` 归零 | dev |
| R3 | `bash scripts/verify-3866.sh r3` | `docs/evidence/3866/R3-go-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_GO_BUILD_EXIT=0` | 1 个 token 取断言列值 | 后端任一包编译失败 → `R3_GO_BUILD_EXIT` 非 0 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3866 正文（gate-wave failure）：`wave commit=4c5303292546b6ce2b9eaadb627cfbe3c19b8574`；失败包 `tuneloop-backend/database`；失败测试 `TestTenantIDP4Batch1MigrationUp/Down`、`DriftFailsFast`、`StartupValidation`、`TenantScope`、`TestMigrationVersionsUnique3299`；错误 `failed to open source, ...: duplicate migration file: 20261230002_settlement_receiver_auth.down.sql`。
  2. 迁移目录真值：`backend/database/migrations/` 同时存在 `20261230002_identity_media_purge_3827.{up,down}.sql` 与 `20261230002_settlement_receiver_auth.{up,down}.sql`；当前 max=`20261230002`，下一可用版本=`20261230003`。
  3. 工件/脚本真值：`backend/database/db.go:502-504`（#3817 三条 `20261230002`）、`:539-540`（#3827 两条 `20261230002`）；`scripts/verify-3817.sh:231-247` 硬编码旧路径/旧 grep。
  4. 既有守卫：`backend/database/tenant_user_profiles_3299_test.go:178-202`（整目录 `(version,direction)` 唯一）；`backend/database/tenant_id_p4_batch1_2643_test.go:538-760`（5 个 P4 批 1 测试，`p4EnsureDrillDB` 用生产 `RunMigrations` 回放全链）。
  5. 迁移纪律：`AGENTS.md`（模型变更配 migration、启动校验、预生产验证、禁止直接在生产服修改/编译）；本单不改 SQL 语义/模型，无需 Core Update。
- **差异核对（只读）**：F1–F7 用 `ls` / `git log` / `git show` / `git grep` 核对；差异集中在 #3817 迁移版本冲突造成的文件名/工件/脚本字面值，不在业务逻辑。若 `/work` 前基线漂移（出现 `20261230003` 已被占用或 #3817 迁移内容变化），按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **损坏输入/边界拒绝规则**
  - 新版本必须严格大于目录当前最大版本且无任何 `(version, direction)` 重复；仅改 up 不改 down → 拒绝（仍 duplicate）。
  - `db.go` 已注册工件版本必须与迁移文件名版本一致；不得把 #3827 的 `20261230002` identity 工件误改为 `20261230003`。
  - 历史冻结证据 `docs/evidence/3817/*` 不得批量替换版本字面值。
  - 迁移 SQL 内容保持原样，不增删表/列/索引。
- **工具预检 / 盲区**
  1. 本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `ls` / selector / `contract-tokens.sh --lint-plan` / `plan-lint.sh`），未运行 `go build/test` / `make` / 全量 pre-ready，未创建 worktree；重命令由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 执行。
  2. R1 依赖 Postgres 测试环境（与 gate-wave 相同）；设 `TENANT_ID_DRILL_STRICT=1` 保证 DB 不可用时测试 `t.Fatalf` 而非 skip，runner 以 `--- PASS` 数与 `DRILL_MIGRATIONS_APPLIED=1` 验证实际执行。若 heavy 结点无 DB 连接，runner 应报 infra 失败（非静默通过），由 heavy 环境配置解决。
  3. R2 为静态字面值/目录解析断言，覆盖文件改名、工件版本与 `verify-3817.sh` 一致性；不能替代 R1 的真实 `RunMigrations` 解析与测试执行。
  4. 无前端/UI 行，无需 render/build:weapp 证据；无新增 API/端点。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 迁移冲突裁决与版本分配 | Architect | 保留先合并的 #3827 `20261230002_identity_media_purge_3827` 不动；后合并的 #3817 迁移对顺延到下一个未占用版本 `20261230003`（`git mv` up/down 成对）；不改 SQL 内容 | 已锁定，R1/R2 断言 |
| D2 工件版本与可执行脚本同步 | Architect | `backend/database/db.go` 仅 #3817 三条工件版本改 `20261230003`；`scripts/verify-3817.sh r2` 路径与 3 条 grep 改 `20261230003`；其余 #3817/#3827 代码/测试不动 | 已锁定，R2 token |
| D3 历史冻结证据边界 | Architect | 不改写 `docs/evidence/3817/*` 历史快照（冻结计划/证据/`evidence.json`）；仅更新当前可执行实现与 `scripts/verify-3817.sh` | 记录于 Out of Scope，不阻塞本单 |
| D4 测试与证据形态 | Architect | 不新增 Go 测试；以既有 `TestMigrationVersionsUnique3299` + `TestTenantIDP4Batch1*` 作为红绿实证（R1），静态一致性 R2，编译 R3；全部重命令经 heavy-run；不跑全量 `go test ./...`，全量 gate 由批次承担 | 已锁定，R1–R3 合同行 |
| D5 selector 告警与标签登记 | Architect | `WARN:CHECK_UNKNOWN_TAG from:gate/tests/docs` 为流程/领域标签；已选 5 模块（`light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`frontend-diag.md`/`enum-validation.md`）；`checks_applied` 按此写入；未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED` | 已登记，不静默忽略 |
| D6 范围/文档边界 | Architect | 不改核心文档（无 Core Update）、不改前端/API/模型/权限/路由；不改 #3824/#3827 迁移与测试；不改 SQL 语义；不修改历史实现行为 | 已锁定，Out of Scope 登记 |
| D7 数据库执行边界 | Architect | R1 只在测试用 drill DB（`tuneloop_p4drill`，测试自建/重置）上经 `RunMigrations` 回放；不在 dev/pre/prod 库手工执行 DDL/DML；线上部署验证留 acceptance/发布流程 | 已锁定，Out of Scope 登记 |

## Out of Scope

- 不修改 #3824 `20261230001_notification_audience_3824.{up,down}.sql` 与 #3827 `20261230002_identity_media_purge_3827.{up,down}.sql` 及其测试/工件（`identity_media_purge_3827_test.go` 保持 `20261230002`）。
- 不修改 `docs/evidence/3817/plan.md`、`R1-backend-auth.txt`、`R2-migration-registration.txt`、`evidence.json` 等历史冻结审计快照；不重写旧 Issue 的 Accepted Plan 评论。
- 不改 SQL 结构语义（`settlement_receiver_auths` 表、索引、`merchant_settlement_configs` 两列定义不变）；不改模型定义、`modelsToValidate`、路由/API/权限/前端代码。
- 不修改 `docs/spec/**`、`docs/cases/**`、`docs/topics/**`、`README.md`、`AGENTS.md`（无核心文档冲突，无 Core Update）。
- 不在 dev/pre/prod 数据库执行手工 DDL/DML 或部署命令；真实环境迁移执行与发布后监控由发布/acceptance 流程承担。
- 不运行全量 `go test ./...` / 全量 pre-ready；全量回归由批次/父级 gate 承担。

### Workload

- Size: S
- Basis: 2 个迁移文件成对改名（`git mv`）+ 2 个源文件小改（`backend/database/db.go` 3 行、`scripts/verify-3817.sh` 路径/版本字面值）+ 1 个新证据 runner（3 行合同/R1–R3 产物）+ 6 个证据/计划元数据文件；不新增单测/类型/API/外部依赖；重命令仅 database 定向测试与 `go build ./...`。
- Confidence: high（根因单一，gate 日志给出精确重复文件名；迁移目录最大版本/引用已只读核对；既有守卫测试直接覆盖）。

### Files（变更文件清单）

实现：

- `backend/database/migrations/20261230002_settlement_receiver_auth.up.sql`
- `backend/database/migrations/20261230002_settlement_receiver_auth.down.sql`
- `backend/database/migrations/20261230003_settlement_receiver_auth.up.sql`
- `backend/database/migrations/20261230003_settlement_receiver_auth.down.sql`
- `backend/database/db.go`
- `scripts/verify-3817.sh`
- `scripts/verify-3866.sh`

既有回归测试（只读/被 R1 运行）：

- `backend/database/tenant_id_p4_batch1_2643_test.go`
- `backend/database/tenant_user_profiles_3299_test.go`

证据产物：

- `docs/evidence/3866/plan.md`
- `docs/evidence/3866/R1-migration-gate-tests.txt`
- `docs/evidence/3866/R2-migration-version-unique-static.txt`
- `docs/evidence/3866/R3-go-build.txt`
- `docs/evidence/3866/evidence.json`
- `docs/evidence/3866/pre-ready-3866.json`


---

*Model: DeepSeek V4.1 Flash 1214*

