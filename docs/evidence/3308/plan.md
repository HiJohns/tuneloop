## Accepted Plan (Rev 1)

Issue: #3308 — [Phase 1B] data_migration_definitions/runs/batches DDL 与约束
Checks-Index: v1

Tags: code:go, migration, doc

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,migration,doc,db-migration" --files "backend/database/migrations/20261211001_data_migration_ledger_3308.up.sql,backend/database/migrations/20261211001_data_migration_ledger_3308.down.sql,backend/models/data_migration_ledger.go,backend/database/db.go,backend/database/data_migration_ledger_3308_test.go,scripts/verify-3308.sh,docs/ops/release-data-migration.md,scripts/verify-lib.sh" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> → 同次输出 `WARN:CHECK_UNKNOWN_TAG db-migration` 与 `WARN:CHECK_CAP dropped=reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,migration-audit.md,contract-check.md,external-api-check.md,e2e-replay-assertion.md,replay-equivalence.md,multi-node-collaboration.md`。
> 被丢弃模块一律记 `SKIP:CHECK_NOT_SELECTED <module>`，并在 `## Decision Lock` D12 以内联最小步骤承担：
> * `db-migration-check` / `migration-audit`（本单最相关，必须内联）：M1 up/down 成对且版本唯一 → §1.1/§1.3；M2 启动执行 fail-fast 已由既有 `BootstrapDatabase` 承担且本单**不新增** bootstrap 逻辑；M3 工件登记覆盖 → D7 + R4；M4 预生产验证属部署侧（Out of Scope，由 `make release` 后的启动日志覆盖）。
> * `reachability`：本单唯一生产入口是「服务启动时的 `validateDatabaseSchema` + `verifyMigrationArtifacts`」（§0 事实行 5），R4 直接调用同一函数，不造平行入口。
> * `silent-error-check`：本单不新增 Go 运行路径（模型仅用于列校验），迁移内失败一律由 Postgres 抛错（触发器 `RAISE EXCEPTION`、FK/CHECK 拒绝），无「log 后继续」分支。
> * `enum-validation`：新增字面量只有两类，均可回溯唯一权威——① `status` / `verification_status` 取值（设计 §2.2/§2.5 冻结）；② 触发器 SQLSTATE `23514`（Postgres `check_violation` 标准码）。
> * `import-removal`：本单不删除任何既有 import/符号 → `N/A`。
> * `core-doc-check` / `core-update-audit`：`docs/ops/release-data-migration.md` **不在** `AGENTS.md` §Core Documents 清单 → 无 `## Core Update`。
> * 其余（`test-and-audit-card` / `design-doc-coverage` / `contract-check` / `external-api-check` / `e2e-replay-assertion` / `replay-equivalence` / `multi-node-collaboration`）与本单交付面（两向 DDL + 模型登记 + 文档注）无对应对象。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|grep|ls-tree` / `grep` / `sed` / `ls` / `ss` / `bash scripts/work_deps.sh --lint-decl` / `select-checks.sh`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree、未连库写数据。R1–R5 行为证据由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对）

| 事实 | 可复现证据 |
|---|---|
| 账本三表在 `develop` 上不存在 | `git grep -n "data_migration_definitions\|data_migration_runs\|data_migration_batches" origin/develop -- '*.go' '*.sql' '*.sh'` → 0 命中；本工作树 `grep -rn "data_migration" --include='*.go' --include='*.sql' backend/` → 0 命中 |
| 权威设计仍在分支，未合入 `develop` | `git ls-tree -r --name-only origin/develop -- docs/ops/release-data-migration.md` → 空；`git ls-tree -r --name-only 6a0385cb8 -- docs/ops/release-data-migration.md` → 命中；`gh issue view 3304 --json labels` → `status:todo` |
| DDL 冻结口径 | `git show 6a0385cb8:docs/ops/release-data-migration.md` §2.2（三表 DDL）、§2.5（双状态）、§3（权威关系：「已执行定义不可静默修改；同名不同 checksum → 拒绝；历史执行记录永久保留」） |
| 下游消费者已冻结（列清单是本单的硬约束） | `gh issue view 3309` 的 Accepted Plan §1.5 读/写 `data_migration_definitions(name,data_version,checksum,depends_on,artifact_path,artifact_sha256)`、§1.6 写 `data_migration_runs(execution_id,name,data_version,checksum,status,verification_status,started_at,completed_at,rows_scanned,rows_affected,rows_skipped,error_message,executor_version,git_commit,initiated_by)`；`gh issue view 3310` 的 Accepted Plan §1.1 读 `runs(name,status,verification_status,checksum,completed_at)` |
| 启动校验两处登记点 | `backend/database/db.go:419` `defaultMigrationArtifacts`（版本 ≥N 时表/列必须存在，缺失 FATAL）；`backend/database/db.go:675` `modelsToValidate`（`validateModelColumns` 校验 gorm 列存在） |
| 迁移版本现状 | `ls backend/database/migrations/*.up.sql \| wc -l` → 235；`ls backend/database/migrations \| tail -1` → `20261209001_site_type_enum_3256.up.sql`；`20261211001` 未被占用 |
| 迁移内可用 plpgsql + 触发器（既有先例） | `grep -rn "LANGUAGE plpgsql" backend/database/migrations/*.up.sql` → `022` / `025` / `026`（含 `CREATE TRIGGER ... EXECUTE FUNCTION`） |
| 测试库与 scratch 先例 | `ss -tlnp \| grep 15433` → `127.0.0.1:15433 LISTEN`；`backend/database/site_type_enum_3256_test.go:59-100`（一次性测试库 + 随机 schema + `readMigrationFile` + `default_query_exec_mode=simple_protocol` 执行含 `$$` 的迁移文件） |
| Issue 正文依赖声明格式不合法 | `bash ~/.config/opencode/scripts/work_deps.sh --lint-decl <body>` → `E_DEPENDENCY_PARSE: prose dependency line: Depends on: #3304`；accept 前把该行改为 `## Depends on` + `- #3304`（仅格式，语义不变，D15） |

## 1. 变更设计

### 1.1 账本三表（新迁移 up，列集合与设计 §2.2 逐字一致）

`backend/database/migrations/20261211001_data_migration_ledger_3308.up.sql`：

```sql
CREATE TABLE IF NOT EXISTS data_migration_definitions (
    name            VARCHAR(200) PRIMARY KEY,
    data_version    BIGINT NOT NULL,
    checksum        VARCHAR(128) NOT NULL,
    depends_on      JSONB NOT NULL DEFAULT '[]'::jsonb,
    artifact_path   TEXT,
    artifact_sha256 VARCHAR(128),
    registered_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS data_migration_runs (
    execution_id        UUID PRIMARY KEY,
    name                VARCHAR(200) NOT NULL REFERENCES data_migration_definitions(name),
    data_version        BIGINT NOT NULL,
    checksum            VARCHAR(128) NOT NULL,
    status              VARCHAR(20) NOT NULL,
    verification_status VARCHAR(20) NOT NULL DEFAULT 'pending',
    started_at          TIMESTAMPTZ NOT NULL,
    completed_at        TIMESTAMPTZ,
    rows_scanned        BIGINT,
    rows_affected       BIGINT,
    rows_skipped        BIGINT,
    error_message       TEXT,
    executor_version    VARCHAR(100),
    git_commit          VARCHAR(64),
    initiated_by        VARCHAR(200),
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT data_migration_runs_status_chk
        CHECK (status IN ('pending','running','applied','failed')),
    CONSTRAINT data_migration_runs_verification_chk
        CHECK (verification_status IN ('pending','running','passed','failed'))
);

CREATE INDEX IF NOT EXISTS idx_data_migration_runs_name ON data_migration_runs(name);

CREATE TABLE IF NOT EXISTS data_migration_batches (
    execution_id       UUID NOT NULL REFERENCES data_migration_runs(execution_id),
    batch_no           INTEGER NOT NULL,
    last_processed_key TEXT,
    rows_scanned       BIGINT,
    rows_affected      BIGINT,
    status             VARCHAR(20) NOT NULL,
    started_at         TIMESTAMPTZ,
    completed_at       TIMESTAMPTZ,
    PRIMARY KEY (execution_id, batch_no)
);
```

要点（逐条对应 Issue 正文范围）：

1. `definitions`：`name` PK、`data_version`、`checksum`、`depends_on`、`artifact_path`、`artifact_sha256`、`registered_at`；**无** `required` 字段（Required Set 由 YAML/应用决定，D1）。
2. `runs`：`execution_id` UUID PK；`name` FK → `definitions.name`；两个 CHECK；三个 `rows_*`；`executor_version / git_commit / initiated_by / started_at / completed_at / error_message`。`data_version` / `checksum` / `created_at` 是设计 §2.2 的既有列，且 `#3309` 的冻结计划逐列读写它们 → 必须保留（D2）。
3. `batches`：PK（`execution_id`,`batch_no`）+ FK → `runs`；`last_processed_key`、`rows_*`、`status`、时间。`status` **不加** CHECK（Phase 2 才定义值域，D5）。
4. 幂等：全部 `CREATE ... IF NOT EXISTS`（表/索引）；触发器前 `DROP TRIGGER IF EXISTS`；函数 `CREATE OR REPLACE`。
5. 无 `tenant_id` / `org_id`：账本是平台级发布治理数据，不属于任何租户（D6）。

### 1.2 定义不可变（DB 级，Issue 正文「trigger 或应用层 guard，需在迁移/代码中明确」）

同一迁移文件追加：

```sql
CREATE OR REPLACE FUNCTION dm_definitions_immutable_3308() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW IS NOT DISTINCT FROM OLD THEN
        RETURN NEW;             -- 完全等值 UPDATE 放行（幂等重放脚本）
    END IF;
    RAISE EXCEPTION
        'data_migration_definitions is immutable: % cannot be updated (register a new definition instead)',
        OLD.name
        USING ERRCODE = '23514';
END;
$$;

DROP TRIGGER IF EXISTS trg_dm_definitions_immutable_3308 ON data_migration_definitions;
CREATE TRIGGER trg_dm_definitions_immutable_3308
    BEFORE UPDATE ON data_migration_definitions
    FOR EACH ROW EXECUTE FUNCTION dm_definitions_immutable_3308();
```

- **为什么在 DB 层**：`#3308` 是本单唯一交付 DDL 的 Issue；把「同名不同 checksum 拒绝」放在 DB 层才能在本单被独立验证。`#3309` 的 `Register` 仍保留应用层 `ErrChecksumConflict`（exit 3，零写入）——应用层负责**可读错误**，触发器负责**不可绕过**（两层互补，D3）。
- **错误码 23514**（`check_violation`）：调用方按约束冲突处理，不引入自定义 SQLSTATE 类。
- **不阻断历史**：触发器只作用于 `definitions`；`runs` 由 FK RESTRICT 保护「仍被引用的定义不可删除」，写入生命周期属 `#3309`（Out of Scope，D4）。

### 1.3 down（可重复执行、只回滚本单工件）

`backend/database/migrations/20261211001_data_migration_ledger_3308.down.sql`：

```sql
DROP TABLE IF EXISTS data_migration_batches;
DROP TABLE IF EXISTS data_migration_runs;
DROP TABLE IF EXISTS data_migration_definitions;
DROP FUNCTION IF EXISTS dm_definitions_immutable_3308();
```

- 先删表 → 触发器随表自动删除（无需 `DROP TRIGGER ... ON <table>`，该语句在表不存在时会报错，破坏 down 幂等）。
- 头注声明 **down 有损**：删除三表即丢弃全部执行历史；只用于迁移回滚/重建，生产不单跑（与设计 §3「历史永久保留」不冲突：常规路径不使用 down）。

### 1.4 模型与启动校验登记

1. 新增 `backend/models/data_migration_ledger.go`：`DataMigrationDefinition` / `DataMigrationRun` / `DataMigrationBatch` 三个模型，字段与 §1.1 列一一对应（`depends_on` 用 `type:jsonb` 字符串字段；可空列用指针；`*time.Time` 保留以便 `validateModelColumns` 解析到 `col`）。每个模型带 `TableName()`。
2. `backend/database/db.go` 两处登记（**缺一即启动 FATAL**）：
   - `defaultMigrationArtifacts` 追加 3 条（`Version: 20261211001`，表级）：
     `data_migration_definitions` / `data_migration_runs` / `data_migration_batches`（`Desc` 引用本单）。
   - `modelsToValidate` 追加 3 个模型指针（注释引用 `#3308`；`validateModelColumns` 因此逐列校验账本表，列漂移 = FATAL）。
3. 不新增任何执行器/启动期逻辑：`BootstrapDatabase` 既有顺序（迁移 → 工件断言 → 模型列校验）本单不改。

### 1.5 文档同步（`docs/ops/release-data-migration.md` §2.2 追加实现注）

在 §2.2 的三段 DDL 之后追加（不改既有口径、不改列集合）：

```markdown
> **实现注（#3308）**：以上三表由 `backend/database/migrations/20261211001_data_migration_ledger_3308` 落地（up/down 成对，up 幂等）。
> `data_migration_definitions` 行级不可变由 `BEFORE UPDATE` 触发器 `trg_dm_definitions_immutable_3308` 强制：完全等值 UPDATE 放行，其余 `RAISE EXCEPTION ... ERRCODE 23514`（注册后修改 `checksum` / `artifact_*` / `data_version` 一律拒绝；修正只能新增定义名）。
> `data_migration_runs` 的两个 CHECK 约束名为 `data_migration_runs_status_chk` / `data_migration_runs_verification_chk`；`data_migration_batches.status` 的取值域由 Phase 2 批次执行器定义，本阶段不加 CHECK。
> 三表同时登记 `defaultMigrationArtifacts`（表级）与 `modelsToValidate`（模型列级），启动时缺表/缺列即 FATAL。
```

### 1.6 测试（`backend/database/data_migration_ledger_3308_test.go`，package `database`）

隔离：复用 `site_type_enum_3256_test.go` 的 scratch-schema 口径（一次性库 `TUNELOOP_TEST_DB` 默认 `tuneloop_test_3308`，随机 schema，`default_query_exec_mode=simple_protocol`，`migrations` 目录经既有 `readMigrationFile` 读取）。`DM3308_STRICT=1` 时连不上库 → `t.Fatalf`（**禁止** `t.Skip` 出绿证）。

| 用例 | 覆盖 | 关键断言 |
|---|---|---|
| `TestDataMigrationLedgerDDL_3308`（R1） | up/down 可重复执行 | 三表存在（`pg_class`+`current_schema()`）、触发器存在（`pg_trigger`）、二次 up 无错、down 后三表与函数消失、down 再跑一次仍成功、down→up 重建成功 |
| `TestDataMigrationLedgerConstraints_3308`（R2） | FK / CHECK 生效 | 未知 `name` 的 run 插入失败（23503）；未知 `execution_id` 的 batch 插入失败（23503）；`status='verified'` 失败（23514）；`verification_status='verified'` 失败（23514）；合法行写入成功；有 run 引用时 `DELETE` definition 失败（23503） |
| `TestDataMigrationLedgerImmutability_3308`（R3） | 定义不可变 + 历史保留 | 改 `checksum` / `artifact_sha256` / `data_version` 均失败且 SQLSTATE=23514；完全等值 UPDATE 成功；失败尝试后 `runs` 行数与列值不变 |
| `TestDataMigrationLedgerRegistration_3308`（R4） | 工件/模型登记 + 列校验 | `MigrationArtifactRegisteredForTest(20261211001, <3 表>, "")` 全 true；`ModelsToValidateForTest()` 含 3 模型；`validateModelColumns` 对 3 模型在 scratch schema 上返回 nil；负例：合成列未登记 → false，表名相同的私有测试模型多一个不存在列 → `validateModelColumns` 报错 |
| `TestDataMigrationLedgerDocConsistency_3308`（R5） | 文档 DDL ↔ 迁移 ↔ 模型 三方一致 | 解析设计文档 §2.2 的 ```sql 块与迁移文件，按表比较列集合（diff=0）；模型反射列 vs 迁移列（diff=0）；文档含触发器名与 `23514`；负例：文档副本追加一列 → 检测到 diff |

### 1.7 证据 runner `scripts/verify-3308.sh`

- `source scripts/verify-lib.sh`；每模式首行 `verify_lib_provenance 3308`、末段 `verify_lib_finish 3308`（`#3046` 自动对账）。
- 重命令（`go build ./...`、`go test -run`）经 `~/.config/opencode/scripts/heavy-run.sh -- <cmd>`（host 锁，只包命令本身）。
- 环境：`POSTGRES_HOST=127.0.0.1`、`POSTGRES_PORT=15433`、`POSTGRES_USER=tuneloop_user`、`TUNELOOP_TEST_DB=tuneloop_test_3308`、`DM3308_STRICT=1`、`unset TUNELOOP_TEST_ALLOW_SKIP`。
- 只用 `-run '^TestDataMigrationLedger<Case>_3308$'` 定向用例（全量 gate 不在本单，D11）；缺库/缺迁移/连不上 → 红。

### 1.8 开工前置（依赖）

1. `git fetch origin --prune` 后确认 `gh issue view 3304` ∈ `done|ready`，且 `test -f docs/ops/release-data-migration.md`、`grep -q 'CREATE TABLE IF NOT EXISTS data_migration_runs' docs/ops/release-data-migration.md`；任一不满足 → `bash ~/.config/opencode/scripts/holdon.sh hold 3308 --self-block --deps 3304`，**不**先写半套 DDL。
2. 合并后的 §2.2 是本单唯一权威：若列集合与本计划 §1.1 不同 → 以文档为准实现；若差异落在 `#3309` 冻结的列（D2 清单）→ 按 `root_cause: plan_gap` 升级（`escalation_router.sh`），不得自行改矩阵。
3. 开工时先 `ls backend/database/migrations | tail -3` 复核版本号；`20261211001` 被占用则顺延为下一个空号（严格递增，D8）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 三表 DDL 落地且 up/down 可重复执行（幂等 up、down 删除三表+函数、down 可重跑、down→up 重建） | `backend/database/migrations/20261211001_data_migration_ledger_3308.up.sql`、`backend/database/migrations/20261211001_data_migration_ledger_3308.down.sql` | `bash scripts/verify-3308.sh r1`（scratch schema） | 空 schema → up×2 → down×2 → up | linux / PostgreSQL（一次性测试库） | `DM3308_GO_BUILD=0`、`DM3308_TABLE_DEFINITIONS=1`、`DM3308_TABLE_RUNS=1`、`DM3308_TABLE_BATCHES=1`、`DM3308_TRIGGER_PRESENT=1`、`DM3308_UP_IDEMPOTENT=1`、`DM3308_DOWN_DROPPED=1`、`DM3308_UP_AFTER_DOWN=1`，末行 `RESULT: PASS` | `docs/evidence/3308/R1-ddl.txt` |
| R2 FK 与 CHECK 生效（未知 name / 未知 execution_id / 非法 status / 非法 verification_status 全拒绝；被引用定义不可删；合法行可写） | `backend/database/migrations/20261211001_data_migration_ledger_3308.up.sql` | `bash scripts/verify-3308.sh r2` | 6 组插入/删除：1 合法 + 5 违例 | linux / PostgreSQL（一次性测试库） | `DM3308_FK_RUN_UNKNOWN_NAME_BLOCKED=1`、`DM3308_FK_BATCH_UNKNOWN_RUN_BLOCKED=1`、`DM3308_FK_DEFINITION_DELETE_BLOCKED=1`、`DM3308_CHECK_RUN_STATUS_BLOCKED=1`、`DM3308_CHECK_VERIFICATION_STATUS_BLOCKED=1`、`DM3308_VALID_RUN_INSERTED=1`，末行 `RESULT: PASS` | `docs/evidence/3308/R2-constraints.txt` |
| R3 定义不可变（checksum / artifact_sha256 / data_version 修改一律拒绝，SQLSTATE 23514；等值 UPDATE 放行；历史 runs 保留） | `backend/database/migrations/20261211001_data_migration_ledger_3308.up.sql` | `bash scripts/verify-3308.sh r3` | 已登记定义 + 1 条 applied run → 3 次非法 UPDATE + 1 次等值 UPDATE | linux / PostgreSQL（一次性测试库） | `DM3308_UPDATE_CHECKSUM_BLOCKED=1`、`DM3308_UPDATE_ARTIFACT_SHA_BLOCKED=1`、`DM3308_UPDATE_DATA_VERSION_BLOCKED=1`、`DM3308_IMMUTABLE_ERRCODE_23514=1`、`DM3308_NOOP_UPDATE_ALLOWED=1`、`DM3308_HISTORY_RUNS_PRESERVED=1`，末行 `RESULT: PASS` | `docs/evidence/3308/R3-immutability.txt` |
| R4 工件与模型登记（3 张表进 `defaultMigrationArtifacts`、3 个模型进 `modelsToValidate`、`validateModelColumns` 全绿），负例可判红 | `backend/database/db.go`、`backend/models/data_migration_ledger.go` | `bash scripts/verify-3308.sh r4` | 迁移后 scratch schema 上的登记表 + 列校验；2 条合成负例 | linux / PostgreSQL（一次性测试库） | `DM3308_ARTIFACTS_REGISTERED=3`、`DM3308_MODELS_REGISTERED=3`、`DM3308_MODEL_COLUMNS_MATCH=3`、`DM3308_ARTIFACT_NEGATIVE_DETECTED=1`、`DM3308_MODEL_DRIFT_DETECTED=1`，末行 `RESULT: PASS` | `docs/evidence/3308/R4-schema-registration.txt` |
| R5 设计文档 DDL 与实际一致（文档 §2.2 列集合 == 迁移列集合 == 模型列集合；文档记录触发器与错误码；漂移负例可判红） | `docs/ops/release-data-migration.md`、`backend/models/data_migration_ledger.go` | `bash scripts/verify-3308.sh r5` | 仓库静态（文档 + 迁移 + 模型反射） | linux / 仓库静态 | `DM3308_DOC_TABLES=3`、`DM3308_DOC_DDL_COLUMN_DIFF=0`、`DM3308_MODEL_DDL_COLUMN_DIFF=0`、`DM3308_DOC_TRIGGER_DOCUMENTED=1`、`DM3308_DOC_DRIFT_DETECTED=1`，末行 `RESULT: PASS` | `docs/evidence/3308/R5-doc-consistency.txt` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 账本 DDL / 双状态 / 权威关系 | `git show 6a0385cb8:docs/ops/release-data-migration.md` §2.2 / §2.5 / §3 | 三表列集合逐字抄入 §1.1；`definitions` 不含 `required`；`runs` 保留 `data_version`/`checksum`/`created_at` |
| 下游已冻结的列契约 | #3309 Accepted Plan §1.5/§1.6、#3310 Accepted Plan §1.1 | 列名与类型必须逐字可用（D2）；本单不改语义，只落地 |
| 启动校验登记点 | `backend/database/db.go:419`（工件）、`:675`（模型清单）、`:595`（`validateModelColumns`） | 新增表/模型必须两处同时登记，否则「版本已记录但工件缺失」不会被发现（#1986/#1716 教训） |
| 迁移链与版本 | `backend/database/migrations/`（235 个 up，最大 `20261209001`） | 新版本 `20261211001` 未被占用；开工时复核（D8） |
| 迁移内 plpgsql/触发器可行性 | `backend/database/migrations/022_create_maintenance_tables.up.sql:80-95`、`025`、`026` | 既有迁移已用 `CREATE OR REPLACE FUNCTION ... $$ ... $$` + `CREATE TRIGGER`，`m.Up()` 与测试模板 shim 重放均可执行 |
| 测试模板重放不受影响 | `backend/handlers/testfixtures/migration_source.go`（shim：`CREATE TABLE` → `IF NOT EXISTS` 等）、`backend/handlers/main_test.go:171`（`Models: allTestModels`，**不是** `modelsToValidate`） | 本单新增模型不进 handlers 模板 `AutoMigrate` 清单；账本表由迁移链创建，不在测试夹具中写入 |
| scratch 测试先例 | `backend/database/site_type_enum_3256_test.go:36-140`（DSN `default_query_exec_mode=simple_protocol`、随机 schema、`readMigrationFile`） | 直接复用同一口径；`readMigrationFile` 是包内共享 helper（`settlement_model_2360_test.go:112`） |
| 测试库可达 | `ss -tlnp \| grep 15433` → `127.0.0.1:15433 LISTEN` | runner 固定 `POSTGRES_PORT=15433`；`DM3308_STRICT=1` 下连不上即红 |

**差异核对与损坏输入拒绝**

- Issue 正文 `runs` 清单未列 `data_version` / `checksum` / `created_at`，但设计 §2.2 有且 #3309 冻结计划逐列读写 → 正文「至少包含」允许超集，保留三列（D2）。
- 正文未规定 `batches.status` 值域；设计 §2.2 也未定义 → 不加 CHECK（D5），避免把 Phase 2 的口径提前写死。
- 正文要求「trigger 或应用层 guard，需在迁移/代码中明确」→ 选 DB 触发器（本单可自证），并在设计文档 §2.2 记录（D3/D10）。
- 设计文档尚未合入 `develop`（#3304 `status:todo`）→ 本单以 §1.8 的 HOLD 前置 + R5 的文档一致性断言双重兜底，禁止「按记忆写 DDL」。
- 迁移版本号并发风险：开工时复核，占用则顺延（D8）。

**工具预检（light 边界）**

- 本轮只读命令：`gh` / `git show|log|ls-tree|grep` / `grep` / `sed` / `ls` / `ss` / `work_deps.sh --lint-decl` / `select-checks.sh`。
- 未运行：`go build/test`、`npm`、`make`、`pre-ready-check.sh`、worktree 创建、任何 DB 连接或写入。
- accept 前本地跑 `plan-lint.sh --require-gate-artifact --issue 3308 docs/evidence/3308/plan.md`；实现前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3308/plan.md --checklist` 照抄 token（禁止手打）。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D1 DDL 权威与列集合 | 以合并后的设计 §2.2 为唯一权威；本计划 §1.1 逐字照抄，**不新增/不删除列**；唯一扩展是不可变触发器 | architect | 本计划 accept | 自行加列/删列 → 与 #3309/#3310 冻结契约冲突，R5 与下游全红 |
| D2 `runs` 保留 `data_version`/`checksum`/`created_at` | 三列必须存在（设计 §2.2 + #3309 `INSERT`/`SELECT` 逐列依赖） | architect | 本计划 accept | 按正文清单裁剪 → #3309 `Register`/`ExecuteSingle` 直接失败 |
| D3 不可变落在 DB 层 | `BEFORE UPDATE` 触发器，`NEW IS NOT DISTINCT FROM OLD` 放行，其余 `RAISE EXCEPTION ... ERRCODE 23514`；#3309 的应用层 `ErrChecksumConflict` 保留（互补） | architect | 本计划 accept | 只做应用层 guard → 本单无法独立验证「同名不同 checksum 被拒绝」 |
| D4 `runs`/`batches` 不加行级保护触发器 | 只在 `definitions` 强制不可变；`runs` 的写入/状态迁移属 #3309，删除受 FK RESTRICT 保护 | architect | 本计划 accept | 给 `runs` 加 UPDATE/DELETE 触发器 → 与 #3309 的 reconcile/失败落账冲突 |
| D5 `batches.status` 不加 CHECK | 值域由 Phase 2 批次执行器定义，本阶段只建表 | architect | 本计划 accept | 猜测值域加 CHECK → Phase 2 需再迁移修正，且当前无权威 |
| D6 账本无租户维度 | 不加 `tenant_id`/`org_id`；账本是平台级发布治理数据 | architect | 本计划 accept | 加租户列 → 与设计 §2.2 冲突，且 #3309/#3310 的查询不含租户过滤 |
| D7 双登记 | `defaultMigrationArtifacts` 3 条（表级）+ `modelsToValidate` 3 个模型（列级） | architect | 本计划 accept | 只登记其一 → 「版本已记录但表/列缺失」仍可能静默（#1986） |
| D8 迁移版本号 | `20261211001`；开工时 `ls \| tail -3` 复核，占用则顺延到下一个空号 | dev | 开工第一步 | 与并发迁移撞号 → `schema_migrations` 版本冲突，部署失败 |
| D9 测试隔离与严格模式 | scratch schema + 一次性库 `tuneloop_test_3308` + `DM3308_STRICT=1`；连不上即 `t.Fatalf`，禁止 `t.Skip` | architect | 本计划 accept | 允许 skip → 缺库时出绿证（假 PASS） |
| D10 文档同步范围 | 只在 §2.2 追加实现注（触发器/约束名/登记点），不改既有口径与列集合 | architect | 本计划 accept | 顺手改设计口径 → 越权修改 #3304 冻结内容 |
| D11 子任务边界 | 只跑 `go build ./...` + `-run` 定向用例；全量 `go test ./...` 由父单 #3303 的批次/末位子任务 gate 承担 | architect | 本计划 accept | 每单跑全量 → 吞吐瓶颈（#2651），且 P5 对子任务本为 N/A |
| D12 被丢弃检查模块 | 见计划头 `SKIP:CHECK_NOT_SELECTED` 清单；`db-migration-check`/`migration-audit` 以 §1.1/§1.3/D7 + R4 内联承担 | architect | 本计划 accept | 静默跳过 → 检查集不透明 |
| D13 语义权威 | `target_semantics`：本单矩阵以设计 §2.2 目标口径为准（「当前实现 = 三表不存在」仅作现状描述） | architect | 本计划 accept | 混用历史基线 → `E_SEMANTICS_AUTHORITY` |
| D14 不拆分 | 交付面 = 1 对迁移 + 1 个模型文件 + 2 处登记 + 1 个测试文件 + 1 个 runner + 1 段文档注；拆开会产生「表存在但未登记」的中间态 | architect | 本计划 accept | 拆成 DDL/登记两单 → 中间态启动 FATAL 风险 |
| D15 Issue 正文依赖格式归一 | 把 `Depends on: #3304` 行改为 `## Depends on` + `- #3304`（仅格式，语义不变） | architect | accept 前完成 | 保留散文行 → `work_deps.sh --lint-decl` 报 `E_DEPENDENCY_PARSE`（#3310 同类） |

## Out of Scope

- `migrate-data` 执行器、advisory lock、`execution_id` 生命周期、失败重试 → #3309。
- 统一 Applied Evidence（`schema_embedded` ∪ 独立 runs）与 Required Set 启动/readiness 校验 → #3310。
- 两个试点（`site_type_enum_3256` 的 schema_embedded 映射、新建 `single` 迁移端到端）→ #3311 / #3312。
- Phase 2：批次断点、限速、指标、PITR 演练、`batches.status` 值域与批次状态机。
- `runs`/`batches` 的行级历史保护触发器（D4）。
- 静态门禁接入 `make release`/CI、main 历史基线清单、门禁测试边界 → #3305 / #3306 / #3307。
- 存量 `backend/database/migrations` 中 DML（如 `20261209001`）的 `legacy_schema_dml` 登记 → #3306 / #3311。
- 全量 `go test ./...`（子任务边界，D11；由父单 #3303 的批次/末位子任务 gate 承担）。
- 预生产部署与启动日志验证（部署侧动作，由发布流程承担，不在本单证据内）。

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions（可执行断言 + 负例） | provenance |
|---|---|---|---|---|---|
| G0-R1 | 空 scratch schema（随机名，`tuneloop_test_3308` 内） | 迁移文件按 `m.Up()/m.Down()` 同序执行（`bash scripts/verify-3308.sh r1`） | `docs/evidence/3308/R1-ddl.txt`（文本） | 8 个 `DM3308_*` token 取期望值；`pg_class` 三表存在 + `pg_trigger` 触发器存在；二次 up 无变化；down 后三表与函数消失；down 重跑成功；down→up 重建成功；`RESULT: PASS` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| G0-R2 | 已登记 definition（`name=dm3308_fixture`）+ 1 条合法 run + 1 条 batch | 同 R1（scratch schema） | `docs/evidence/3308/R2-constraints.txt` | 6 个 token；5 条违例错误码分别为 23503/23503/23503/23514/23514；合法行落库；**负例来源**：去掉 `REFERENCES` → `FK_RUN_UNKNOWN_NAME_BLOCKED=0`，去掉 CHECK → `CHECK_RUN_STATUS_BLOCKED=0` | 同上 |
| G0-R3 | 已登记 definition + 1 条 `applied` run | 同 R1（scratch schema） | `docs/evidence/3308/R3-immutability.txt` | 6 个 token；3 次非法 UPDATE 全部 23514；等值 UPDATE 成功；随后 `runs` 行数与 `status`/`checksum` 快照不变 | 同上 |
| G0-R4 | 迁移后的 scratch schema + 仓库登记的工件/模型清单 | 启动校验同源函数：`MigrationArtifactRegisteredForTest` / `ModelsToValidateForTest` / `validateModelColumns`（`bash scripts/verify-3308.sh r4`） | `docs/evidence/3308/R4-schema-registration.txt` | 5 个 token；3 表工件 true、3 模型在清单、3 次列校验 nil；负例：合成列 → false，合成模型多一列 → 报 `missing column` | 同上 |
| G0-R5 | 仓库 `docs/ops/release-data-migration.md` §2.2 sql 块 + 迁移 up 文件 + 3 个模型 struct | `bash scripts/verify-3308.sh r5` | `docs/evidence/3308/R5-doc-consistency.txt` | 5 个 token；三方列集合 diff=0；文档含 `trg_dm_definitions_immutable_3308` 与 `23514`；负例：文档副本追加 `drift_probe_col` → `DOC_DRIFT_DETECTED=1` | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3308.sh r1 > docs/evidence/3308/R1-ddl.txt 2>&1` | `docs/evidence/3308/R1-ddl.txt` | exit 0；首行 provenance；`DM3308_GO_BUILD=0`、`DM3308_TABLE_DEFINITIONS=1`、`DM3308_TABLE_RUNS=1`、`DM3308_TABLE_BATCHES=1`、`DM3308_TRIGGER_PRESENT=1`、`DM3308_UP_IDEMPOTENT=1`、`DM3308_DOWN_DROPPED=1`、`DM3308_UP_AFTER_DOWN=1`；末行 `RESULT: PASS` | 上述 8 个 token 取所列值 | 把 up 改成非幂等（去 `IF NOT EXISTS`）→ `DM3308_UP_IDEMPOTENT=0`；down 漏删 `data_migration_batches` → `DM3308_DOWN_DROPPED=0` | dev |
| R2 | `bash scripts/verify-3308.sh r2 > docs/evidence/3308/R2-constraints.txt 2>&1` | `docs/evidence/3308/R2-constraints.txt` | exit 0；首行 provenance；`DM3308_FK_RUN_UNKNOWN_NAME_BLOCKED=1`、`DM3308_FK_BATCH_UNKNOWN_RUN_BLOCKED=1`、`DM3308_FK_DEFINITION_DELETE_BLOCKED=1`、`DM3308_CHECK_RUN_STATUS_BLOCKED=1`、`DM3308_CHECK_VERIFICATION_STATUS_BLOCKED=1`、`DM3308_VALID_RUN_INSERTED=1`；末行 `RESULT: PASS` | 上述 6 个 token 取所列值 | 去掉 `REFERENCES data_migration_definitions(name)` → `DM3308_FK_RUN_UNKNOWN_NAME_BLOCKED=0`；把 CHK 值域改成含 `verified` → `DM3308_CHECK_RUN_STATUS_BLOCKED=0` | dev |
| R3 | `bash scripts/verify-3308.sh r3 > docs/evidence/3308/R3-immutability.txt 2>&1` | `docs/evidence/3308/R3-immutability.txt` | exit 0；首行 provenance；`DM3308_UPDATE_CHECKSUM_BLOCKED=1`、`DM3308_UPDATE_ARTIFACT_SHA_BLOCKED=1`、`DM3308_UPDATE_DATA_VERSION_BLOCKED=1`、`DM3308_IMMUTABLE_ERRCODE_23514=1`、`DM3308_NOOP_UPDATE_ALLOWED=1`、`DM3308_HISTORY_RUNS_PRESERVED=1`；末行 `RESULT: PASS` | 上述 6 个 token 取所列值 | 删除触发器 → 三个 `*_BLOCKED` 全 0；把触发器改成无条件拒绝 → `DM3308_NOOP_UPDATE_ALLOWED=0` | dev |
| R4 | `bash scripts/verify-3308.sh r4 > docs/evidence/3308/R4-schema-registration.txt 2>&1` | `docs/evidence/3308/R4-schema-registration.txt` | exit 0；首行 provenance；`DM3308_ARTIFACTS_REGISTERED=3`、`DM3308_MODELS_REGISTERED=3`、`DM3308_MODEL_COLUMNS_MATCH=3`、`DM3308_ARTIFACT_NEGATIVE_DETECTED=1`、`DM3308_MODEL_DRIFT_DETECTED=1`；末行 `RESULT: PASS` | 上述 5 个 token 取所列值 | 从 `defaultMigrationArtifacts` 删一行 → `DM3308_ARTIFACTS_REGISTERED=2`；从 `modelsToValidate` 删一个模型 → `DM3308_MODELS_REGISTERED=2` | dev |
| R5 | `bash scripts/verify-3308.sh r5 > docs/evidence/3308/R5-doc-consistency.txt 2>&1` | `docs/evidence/3308/R5-doc-consistency.txt` | exit 0；首行 provenance；`DM3308_DOC_TABLES=3`、`DM3308_DOC_DDL_COLUMN_DIFF=0`、`DM3308_MODEL_DDL_COLUMN_DIFF=0`、`DM3308_DOC_TRIGGER_DOCUMENTED=1`、`DM3308_DOC_DRIFT_DETECTED=1`；末行 `RESULT: PASS` | 上述 5 个 token 取所列值 | 删掉文档实现注（触发器名）→ `DM3308_DOC_TRIGGER_DOCUMENTED=0`；把迁移里 `rows_skipped` 改名而不改文档 → `DM3308_DOC_DDL_COLUMN_DIFF` 非 0 | dev |

> 注：合同 token 以 `scripts/contract-tokens.sh --plan docs/evidence/3308/plan.md --checklist` 的输出为唯一源；runner 不得手打 token。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3308/R1-ddl.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3308/R2-constraints.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3308/R3-immutability.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3308/R4-schema-registration.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3308/R5-doc-consistency.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 被翻转的既有断言（语义变更说明）

无。本单只新增表、模型与登记项，不修改任何既有断言/既有模型的列。已核对：`backend/database/db_validate_test.go`、`backend/database/settlement_model_2360_test.go`、`backend/handlers/main_test.go:171`（`Models: allTestModels`，与 `modelsToValidate` 是两张独立清单）均无「工件/模型清单长度」断言，新增登记不会翻转既有结论。

## Dependencies

- #3304

## Core Update

无（`docs/ops/release-data-migration.md` 不在 `AGENTS.md` §Core Documents 清单；本单只追加实现注，不改既有口径）。

### Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 迁移 up | `backend/database/migrations/20261211001_data_migration_ledger_3308.up.sql` |
| 迁移 down | `backend/database/migrations/20261211001_data_migration_ledger_3308.down.sql` |
| 账本模型（新） | `backend/models/data_migration_ledger.go` |
| 启动校验登记 | `backend/database/db.go` |
| 新增测试 | `backend/database/data_migration_ledger_3308_test.go` |
| 证据 runner | `scripts/verify-3308.sh` |
| 文档（§2.2 实现注） | `docs/ops/release-data-migration.md` |
| 计划快照 | `docs/evidence/3308/plan.md` |
| 证据 | `docs/evidence/3308/R1-ddl.txt`、`docs/evidence/3308/R2-constraints.txt`、`docs/evidence/3308/R3-immutability.txt`、`docs/evidence/3308/R4-schema-registration.txt`、`docs/evidence/3308/R5-doc-consistency.txt` |
| 证据元数据 | `docs/evidence/3308/evidence.json` |
| gate 报告 | `docs/evidence/3308/pre-ready-3308.json` |

### Workload

- Size: M
- Basis: 1 对迁移（3 表 + 1 触发器 + 索引 + 注释）、1 个模型文件（3 个模型）、2 处启动校验登记、1 个测试文件（5 个用例，含 scratch schema 建库）、1 个 5 模式 runner、1 段文档注；无业务 handler/API/前端改动。
- Confidence: high（DDL 由设计 §2.2 冻结，下游列契约已由 #3309/#3310 的 Accepted Plan 固定；测试与 runner 有 3260 的 scratch-schema 先例可循）。

### Gate Scope

- 本单是子任务（`Parent: #3303`）：只跑 `go build ./...` + `-run` 定向用例（P20 边界）；全量 `go test ./...` 由父单 #3303 的批次或末位子任务 gate 承担（D11），本计划不引用未生成的批次产物。

*Model: deepseek/deepseek-flash*

