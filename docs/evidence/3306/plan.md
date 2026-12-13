## Accepted Plan (Rev 1)

Issue: #3306 — [Phase 1A] 处理 main 历史基线：1.0.130 site_type_enum_3256 清单
Checks-Index: v1

Tags: doc, migration

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "doc,migration" --files "docs/ops/releases/1.0.130/data-migration.md,docs/ops/releases/1.0.130/data-migrations.yaml,scripts/verify-3306.sh,docs/evidence/3306/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `core-doc-check` / `core-update-audit`。
> → `WARN:CHECK_CAP dropped=design-doc-coverage.md,db-migration-check.md,migration-audit.md,contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,evidence-provenance.md,multi-node-collaboration.md`。
> 丢弃模块按 `SKIP:CHECK_NOT_SELECTED` 处理，并在 `## Decision Lock` D12 以内联最小步骤承担：
> * `db-migration-check` / `migration-audit`（本单最相关，必须内联）：本单**不新增迁移**，只对存量 `20261209001` 做登记；M1（up/down 成对）→ R4 `DOWN_FILE_PRESENT=1`；M2/M3（启动执行/工件断言）→ 由既有 `BootstrapDatabase` + `defaultMigrationArtifacts` 承担，且迁移注释已说明本步骤无表/列变更故不登记工件（既有 D-7）；M4（预生产验证）→ R5 只读证据。
> * `external-api-check`：无外部 API 调用。
> * `import-removal`：不删任何 import/符号 → `N/A`。
> * `reachability`：本单唯一“运行时入口”是 `scripts/release-data-migration-check.sh`（#3304 合入），R1 直接跑它，不造平行入口。
> * `silent-error-check`：不新增运行代码（runner 为验收脚本，失败一律非 0 退出 + `RESULT: FAIL`）。
> * `evidence-provenance`：由 `scripts/verify-lib.sh` 的 `verify_lib_provenance` / `verify_lib_finish` 机械承担（R1–R5 共用）。
> * `core-doc-check` / `core-update-audit`：本单不修改 `AGENTS.md` §Core Documents 清单内任何文档（`docs/ops/releases/**` 不在清单内）→ `## Core Update` 无。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|diff|ls-tree|cat-file` / `grep` / `sed` / `sha256sum` / `select-checks.sh` / `work_deps.sh --lint-decl`，以及对**预生产快照库的只读 `SELECT`**（`ssh cadenza` + `psql -Atc`；无写入、无 `m.Up()`、无 `pg_dump`）。未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。R1–R5 证据由 `/work` 生成。

## 0. 事实口径（只读核对，2026-12-11）

| 事实 | 可复现证据 |
|---|---|
| 版本目录由 `VERSION` 决定 | `cat VERSION` → `1.0.130`；`git show origin/main:VERSION` → `1.0.130`；门禁默认 `MANIFEST=docs/ops/releases/$VERSION/data-migration.md`（`scripts/release-data-migration-check.sh` 头部与 `VERSION` 解析段） |
| 相对 `origin/main` 只有 1 个改动迁移 | `git diff --name-only origin/main...HEAD -- 'backend/database/migrations/*.up.sql'` → 仅 `backend/database/migrations/20261209001_site_type_enum_3256.up.sql` |
| 该迁移不在 `origin/main` | `git cat-file -e origin/main:backend/database/migrations/20261209001_site_type_enum_3256.up.sql` → `fatal: ... but not in 'origin/main'`（=> 这是“相对 main 基线待发布”的历史债，不是已在 main 应用的迁移） |
| 工件身份（sha256） | `sha256sum backend/database/migrations/20261209001_site_type_enum_3256.up.sql` → `5bf4a979013a7ce5dba9841a2e75c832a661c7cdb445b3cfd3e8ce89ad3694a8`；down → `6f6a8ceef29d8553ae44a6b92f06cf73981beb7d85f68ce81d4c56e26fc1ca43` |
| 迁移语义（登记依据） | `backend/database/migrations/20261209001_site_type_enum_3256.up.sql`：NULL/空串/`直营店`→`direct`；`加盟店`→`franchise`；其余非枚举值 → 聚合 `RAISE EXCEPTION` fail-fast；只做等值 UPDATE（幂等）；无 DDL（不改表/列/约束），故不登记 `defaultMigrationArtifacts`（注释 D-6/D-7） |
| 门禁规则（本单必须满足的判定） | 同脚本：DML 集合须全部登记为 `legacy_schema_dml: true` + `migration_file` 路径前缀 `backend/database/migrations/` + `execution.mode: schema_embedded` + `applied_evidence: schema_embedded` + 整数 `migration_version`；`checksum`/`artifact.sha256` 非空且不得为 `<...>`；`required_data_migrations` 非空且每个名字在 `data_changes` 中有定义；每条 change 需 `consistency_strategy` / 结构化 `verification` / `recovery`；顶层需 `disaster_recovery{required,method,rpo,rto}`；清单需 7 个固定章节、`影响行数/幂等/回滚/验证` 与 `数据版本/步进` token、`## 预演`/`## 回滚`/`## 验证` 非空 |
| 设计与模板尚未入库 | `git ls-tree -r --name-only origin/develop \| grep -E 'release-data\|ops/releases/'` → 空；设计在 `origin/feat/release-data-migration-check` @ `6a0385cb8`（`git log --oneline -1`）。`gh issue view 3304 --json labels` → `status:todo` |
| 预生产已真实执行本迁移（快照库） | 预生产 `curl localhost:5563/api/config` → `version=1.0.130`, `build=d3ad16a9c`；`git merge-base --is-ancestor c32cef877 d3ad16a9c` → yes；`git show d3ad16a9c:<up.sql> \| sha256sum` → `5bf4a979...`（与 develop 同）；库 `tuneloop_pre_snapshot`：`schema_migrations` 单行 `version=20261209001, dirty=false`；`sites` 共 9 行（`direct` 7 / `transit` 2）、`UNKNOWN=0`、`ENUMSUM=9= TOTAL`、`NULLROWS=0` |
| 生产仍是旧版本（1.0.130 未提升） | 生产 `curl localhost:5558/api/config` → `version=1.0.78`；`git log` 的 `chore(release): bump VERSION to 1.0.130` 已在 `origin/main` |
| Issue 正文依赖声明格式不合法 | `bash ~/.config/opencode/scripts/work_deps.sh --lint-decl <body>` → `E_DEPENDENCY_PARSE: prose dependency line: Depends on: #3304`；accept 前改为 `## Depends on` + `- #3304`（D13，仅格式） |

## 1. 交付设计

交付面 = **2 个新增文档（机器合同 + 人工清单）+ 1 个证据 runner**。不新增/不修改迁移，不改门禁脚本，不改 `VERSION`。

### 1.1 `docs/ops/releases/1.0.130/data-migrations.yaml`（机器合同）

逐字段（值按 2026-12-11 观测；开工时按 §1.4 步骤 3 复核 `schema_version`）：

```yaml
release: "1.0.130"
release_id: "release-1.0.130"
schema_version: 20261209001        # = 发版包内最新 up.sql 编号（R2 断言与 HEAD 最大值一致）

required_data_migrations:
  - site_type_enum_3256

data_changes:
  - name: site_type_enum_3256
    data_version: 1
    type: data
    legacy_schema_dml: true
    applied_evidence: schema_embedded
    migration_version: 20261209001
    migration_file: backend/database/migrations/20261209001_site_type_enum_3256.up.sql
    execution:
      mode: schema_embedded
      consistency_strategy: maintenance_window
    artifact:
      path: backend/database/migrations/20261209001_site_type_enum_3256.up.sql
      sha256: "5bf4a979013a7ce5dba9841a2e75c832a661c7cdb445b3cfd3e8ce89ad3694a8"
    executor:
      version: "1.0.130"
      digest: "schema_embedded:m.Up"       # 语义执行者身份（见 D6，非 build digest）
    checksum: "sha256:<按 §1.3 r2 的规范化算法生成>"   # 由 runner 计算并回填，禁止手填
    depends_on: []
    compatibility:
      components:
        api:
          min_version: "1.0.130"
          old_version_supported: false
    verification:
      - id: unknown_site_type_zero
        description: "未知 sites.type 为 0（显式覆盖 NULL）"
        severity: blocking
        assertion:
          type: sql_scalar
          query: "SELECT COUNT(*) FROM sites WHERE type IS NULL OR type NOT IN ('direct','franchise','transit');"
          expected: 0
      - id: site_type_count_conserved
        description: "同一快照内 sites 总行数 == direct+franchise+transit 之和（差 0）"
        severity: blocking
        assertion:
          type: sql_scalar
          query: "SELECT (SELECT COUNT(*) FROM sites) - (SELECT COUNT(*) FROM sites WHERE type IN ('direct','franchise','transit'));"
          expected: 0
    recovery:
      data_change_strategy: reverse_sql
      compensation_required: true
      compensation_definition: "backend/database/migrations/20261209001_site_type_enum_3256.down.sql（有损：''/NULL/直营店 统一回 '直营店'）"

disaster_recovery:
  required: true
  method: pitr
  rpo: "15m"
  rto: "1h"
```

硬约束（均由 R2 机械断言）：

1. **唯一数据步骤**：`data_changes` 恰好 1 条，`required_data_migrations` 恰好 1 项，且该步骤 `legacy_schema_dml: true` + `mode: schema_embedded` —— 同一迁移不得再登记为独立执行步骤（禁止双重执行）。
2. **Applied Evidence**：`applied_evidence: schema_embedded` + `migration_version: 20261209001` + 非占位 `artifact.sha256`；不要求 `data_migration_runs.execution_id`。
3. **验证**：≥1 条 `severity: blocking`；NULL 分支与总量守恒各一条 `sql_scalar`，`expected: 0`。
4. **恢复**：`data_change_strategy ∈ {forward_fix, reverse_sql}`，`compensation_required` 为 bool，为 true 时必须给 `compensation_definition`；PITR 只出现在 `disaster_recovery`。
5. **无占位残留**：合同内任何标量不得匹配 `<[A-Za-z0-9_-]+>`（模板占位符）。
6. **checksum**：按 D5 的规范化算法生成，写入 `sha256:<hex>`；R2 重算比对。

### 1.2 `docs/ops/releases/1.0.130/data-migration.md`（人工清单）

必须包含门禁要求的 7 个二级章节（逐字）：`## 变更清单`、`## 数据版本与步进`、`## 数据迁移`、`## 重算`、`## 预演`、`## 回滚`、`## 验证`；另含 `## 兼容矩阵`、`## 启动校验`。内容要点：

- **头部元数据**：`目标数据版本：1`；`当前数据版本：—（1.0.130 首次登记；本步骤随 m.Up() 执行，无 data_migration_runs 记录）`；`Schema 目标版本：<与 YAML 一致>`；`Required Set：site_type_enum_3256`；`inventory：schema_changes: 1 / data_changes: 1 / recalc_changes: 0`。
- **变更清单**：表格列出 `git diff --name-only origin/main...HEAD -- 'backend/database/migrations/*.up.sql'` 的**全部**文件（当前仅 `20261209001_site_type_enum_3256.up.sql`，类型 `data`、`legacy_schema_dml=是`）；若 diff 中另有 schema-only 迁移，逐条登记为 `type=schema`（不由 migrate-data 执行）。另加规则句：schema-only 迁移不进入 `data_changes`。
- **数据版本与步进**：`step=1 / data_version=1 / name=site_type_enum_3256 / depends_on=— / applied_evidence=schema_embedded / consistency_strategy=maintenance_window / verify=两条 blocking assertion / recovery=reverse_sql(down.sql，有损) / status=pending`。
- **数据迁移**：表头含 `影响行数（scanned/affected/skipped）`、`幂等`、`回滚/补偿`、`验证`；行内容：影响行数=`待 #3311 受控副本回填（本单不写库）`，幂等=`是（等值 UPDATE + 只读校验；重复 m.Up() 不产生变更）`，锁/耗时/超时=`schema_embedded 随启动窗口，无 single 四项限制`，回滚/补偿=`down.sql（有损）`，status/verification=`pending / pending`（1.0.130 未发布）。
- **执行边界**：`legacy_schema_dml: true` → 由 `m.Up()` 执行，登记后不得再由 `migrate-data` 执行；不要求 `data_migration_runs.execution_id`。
- **Applied Evidence**：给出可复现命令与判据 ——
  `SELECT version, dirty FROM schema_migrations WHERE version >= 20261209001;`（判据：存在且 `dirty=false`）+ `sha256sum <up.sql>`（判据：等于合同 `artifact.sha256`）；并写明“版本号本身不证明执行的是哪份 SQL，必须同时核对工件身份”。
- **发布顺序**：路径 A（旧应用运行 → 部署 1.0.130 触发 `m.Up()` → 业务验证 → 新应用可服务）；fail-closed 语义；`api` 旧版本可用性 = 否（旧写入仍会产生 `直营店/加盟店`，破坏归一枚举）。
- **重算**：本版本无 `type=recalc`，`algorithm_version/policy_version/input_revision/calculation_run_id` 不适用。
- **兼容矩阵**：`api` 行（`min_version 1.0.130` / 旧版本不可用 / 支持 schema `20261209001` / step `site_type_enum_3256`）；`worker` 行写“本仓库无独立 worker 进程 → 不适用”。
- **预演**（真实记录，非占位）：库 `tuneloop_pre_snapshot`（预生产快照库）、执行来源=预生产 1.0.130（build `d3ad16a9c`）部署时 `m.Up()`、只读核对结果=`schema_migrations=20261209001/dirty=false`、`sites` 9 行（direct 7 / transit 2）、`unknown=0`、`ENUMSUM=TOTAL`；同时显式写覆盖缺口（该快照无 `franchise` 行 → `加盟店` 映射分支未被真实数据覆盖；未单独重放 up/down）与补强责任单 `#3311`。**不得**填写未观测的耗时/affected 数值。
- **回滚**：单步骤（`reverse_sql` + down.sql 有损说明 + 补偿后验证口径）、应用回滚（上一发布包，路径 A 无长期双写窗口）、灾难恢复（PITR / RPO 15m / RTO 1h 标注为**目标值**，发布记录最终确认；演练属 Phase 2）。
- **验证**：结构（无 DDL 变更）、数据（NULL 分支 + 守恒 + 行数）、业务不变量（两条 assertion）、Required Set ⊆ Applied Evidence（`schema_migrations` + 工件 sha）、双状态分离（`status=applied` / `verification_status=failed` 不得重跑已成功 SQL）、`data_version=1`、监控（release-checklist §6 观察窗口）。
- **启动校验**：程序版本 Required Set 已 applied 否则 fail-closed；旧代码兼容窗口说明。
- **Provenance**：记录 diff 文件集合的生成命令与时点 commit。

### 1.3 `scripts/verify-3306.sh`（证据 runner，5 模式）

- `source scripts/verify-lib.sh`；每个模式首行 `verify_lib_provenance 3306`、末段 `verify_lib_finish 3306`；token 只从 `docs/evidence/3306/plan.md` 合同生成（禁止手打），落地前先跑 `bash scripts/contract-tokens.sh --plan docs/evidence/3306/plan.md --checklist`。
- 两遍收敛（与 #3245 同约定）：第一遍生成全部 R1–R5 产物，第二遍让每个产物末行都是 `RESULT: PASS`（runner 幂等）。
- 无 DB 写入、无 `go`/`npm`/`make`；只读 `git`、`python3`（PyYAML 6.0.1 已装）、`sha256sum`，以及 R5 的**只读** `ssh cadenza` + `psql -Atc`。
- 模式：
  - `r1` 门禁：`bash scripts/release-data-migration-check.sh --base origin/main --head HEAD`（默认 manifest/contract 由 `VERSION` 推导）→ 断言 `RESULT: PASS`、`DML_FILES=1`、`MANIFEST`/`CONTRACT` 指向 `docs/ops/releases/1.0.130/*`；另跑两条负例（缺失清单、`legacy_schema_dml: false`）必须判红。
  - `r2` 合同语义：PyYAML 解析 → 断言 §1.1 的 6 条硬约束、checksum 重算、`artifact.sha256` 与实际文件一致、无占位符、无独立重复登记；负例：篡改 checksum、插入非 legacy 重复条目 → 必须被检出。
  - `r3` 清单文档：断言 7 章节齐全、`## 数据迁移` 4 token、`## 数据版本与步进` 2 token、`## 预演`/`## 回滚`/`## 验证` 非空、NULL 分支与守恒 SQL 存在、预演为已观测记录（非 pending 占位）、无未观测的结果数值（伪造）→ 负例：清空 `## 预演`、在预演节塞入伪造耗时/行数 → 必须被检出。
  - `r4` 跨源一致：`VERSION` 目录名 == `1.0.130`；YAML `schema_version` == HEAD 最新迁移编号；YAML↔清单的 name/version/path/sha 三处一致；`down.sql` 存在；设计文档与模板存在（#3304 合并后）；负例：临时副本改迁移字节 / 改 VERSION 副本 → sha 或目录不一致必须被检出。
  - `r5` 快照证据：只读查询预生产快照库 —— `current_database()='tuneloop_pre_snapshot'`、存在 `version>=20261209001` 且 `dirty=false`、`schema_migrations` 单行、`unknown=0`、`ENUMSUM=TOTAL`、`artifact.sha256` == HEAD 文件 sha == 预生产构建 commit 内文件 sha（`/api/config` 的 `build` 短码 → `git rev-parse`）；并断言清单记录的观测数值与本次查询一致（防伪造）。预生产不可达 → 红（禁止以 pending 冒充）。

### 1.4 开工前置（依赖 #3304）与 HOLD

1. `git fetch origin --prune` 后确认：`gh issue view 3304 --json labels` ∈ `done|ready`，且 `test -f docs/ops/release-data-migration.md`、`test -f docs/ops/releases/_template/data-migration.md`、`test -f scripts/release-data-migration-check.sh`、`python3 -c 'import yaml'`。任一不满足 → `bash ~/.config/opencode/scripts/holdon.sh hold 3306 --self-block --deps 3304`，**不**先写半套合同。
2. 合并后的 `docs/ops/release-data-migration.md` + `_template/*` + 门禁脚本是唯一权威。若与 §1.1/§1.2 字段或判定冲突 → 以合并后文件为准；若冲突落在本单矩阵/合同口径 → 按 `root_cause: plan_gap` 升级（`escalation_router.sh`），不得自行改矩阵。
3. 开工时复核 `schema_version` = `ls backend/database/migrations/*.up.sql` 的最大编号（若 #3308 的 `20261211001` 已合入则填它）；同时复核 `git diff --name-only origin/main...HEAD -- 'backend/database/migrations/*.up.sql'`，**全部**文件必须进 `## 变更清单`。
4. 若 diff 中出现**第二个 DML** 迁移（非本单登记对象）→ HOLD + `plan_gap` 升级，不得替它补登记。
5. 禁止修改 `scripts/release-data-migration-check.sh`（门禁工具，归 #3304/#3305）；发现规则缺陷 → 升级，不就地改规则（审计规则独立性）。

### 1.5 Issue 正文依赖格式归一

把正文散文行 `Depends on: #3304` 改为：

```markdown
## Depends on

- #3304
```

仅格式，语义不变（`work_deps.sh --lint-decl` 现报 `E_DEPENDENCY_PARSE`）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 静态门禁在 `origin/main` 基线下 PASS，且对「缺清单」「legacy 标缺失」判红 | `docs/ops/releases/1.0.130/data-migration.md`、`docs/ops/releases/1.0.130/data-migrations.yaml` | `bash scripts/verify-3306.sh r1` | 门禁默认参数（`--base origin/main --head HEAD`）+ 2 条负例 | linux / 仓库静态 | 正例 `RESULT: PASS`、`DML_FILES=1`、清单/合同路径由 `VERSION` 推导；两条负例 exit 1 且分别命中 `E_DATA_MIGRATION_MANIFEST_MISSING` / `E_DATA_CONTRACT_LEGACY_FLAG_MISSING` | `docs/evidence/3306/R1-gate.txt` |
| R2 合同语义：唯一 legacy + `schema_embedded` 步骤、版本/工件/校验和一致、结构化验证与恢复、无独立重复登记 | `docs/ops/releases/1.0.130/data-migrations.yaml` | `bash scripts/verify-3306.sh r2` | PyYAML 解析 + 规范化重算 + 2 条篡改负例 | linux / 仓库静态 | 步骤数 1、Required Set 1、legacy=true、mode/applied_evidence=schema_embedded、`migration_version=20261209001`、artifact sha 与文件一致、checksum 重算一致、blocking 验证 2 条、NULL 分支与守恒存在、reverse_sql + 补偿定义、DR 四字段齐备、无占位符；篡改 checksum / 重复独立条目被检出 | `docs/evidence/3306/R2-contract.txt` |
| R3 人工清单结构齐全、业务验证 SQL 含 NULL 分支与总量守恒、预演为已观测记录且无伪造数值 | `docs/ops/releases/1.0.130/data-migration.md` | `bash scripts/verify-3306.sh r3` | 静态解析 + 2 条伪造/缺失负例 | linux / 仓库静态 | 7 章节齐全、数据迁移 4 token、数据版本与步进 2 token、预演/回滚/验证非空、`type IS NULL` 与守恒 SQL 存在、预演含 `tuneloop_pre_snapshot` 与观测计数、`schema_migrations`/工件 sha 判据存在、无 `data_migration_runs.execution_id` 要求；清空预演/塞入未观测数值被检出 | `docs/evidence/3306/R3-manifest.txt` |
| R4 跨源一致：`VERSION` 目录、YAML `schema_version` = HEAD 最新迁移、YAML↔清单三处一致、down.sql 与设计/模板存在 | `docs/ops/releases/1.0.130/data-migration.md`、`docs/ops/releases/1.0.130/data-migrations.yaml`、`backend/database/migrations/20261209001_site_type_enum_3256.up.sql` | `bash scripts/verify-3306.sh r4` | 仓库静态比对 + 2 条漂移负例 | linux / 仓库静态 | 目录名==`VERSION`、`schema_version`==HEAD 最新编号、name/version/path/sha 三处一致、down.sql 存在、设计文档与模板存在；改迁移字节/改 VERSION 副本被检出 | `docs/evidence/3306/R4-consistency.txt` |
| R5 生产快照副本 Applied Evidence 与业务验证（只读），且与清单记录一致 | `backend/database/migrations/20261209001_site_type_enum_3256.up.sql`、`docs/ops/releases/1.0.130/data-migration.md` | `bash scripts/verify-3306.sh r5` | 预生产快照库只读查询（`SELECT` only） | linux + 预生产快照库 `tuneloop_pre_snapshot` | 库名=`tuneloop_pre_snapshot`、`schema_migrations` 单行且 `version>=20261209001`/`dirty=false`、`unknown=0`、`ENUMSUM=TOTAL`、工件 sha 与预生产构建内文件一致、清单记录数值与查询一致 | `docs/evidence/3306/R5-preprod.txt` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 合同字段与判定语义 | `origin/feat/release-data-migration-check` @ `6a0385cb8`：`docs/ops/release-data-migration.md` §2.4/§4.1/§4.2/§9.4/§11、`docs/ops/releases/_template/{data-migration.md,data-migrations.yaml}` | 逐字段抄入 §1.1/§1.2；Applied Evidence 两路、双状态、`single` 限制、DR 分离口径一致 |
| 门禁实际判定（不是文档口径） | `scripts/release-data-migration-check.sh`（分支版本，全文已读） | 本单 R1/R2 的断言直接来自脚本的 error token 与字段校验，不凭记忆 |
| 迁移内容与工件身份 | `backend/database/migrations/20261209001_site_type_enum_3256.{up,down}.sql` | up 仅等值 UPDATE + 只读校验；down 有损；sha256 见 §0 |
| 基线范围 | `origin/main`（`VERSION=1.0.130`，最新迁移 `20261202001`）vs `HEAD`（`develop`） | 3-dot diff 仅 1 个 up.sql → 清单只需登记 1 条数据步骤 |
| 预生产快照实况 | `ssh cadenza` → `docker exec <pg> psql -U tuneloop_user -d tuneloop_pre_snapshot -Atc "SELECT ..."` | `schema_migrations=20261209001/dirty=false`、单行；`sites` 9（direct 7 / transit 2）、unknown 0、守恒成立、NULL 0 |
| 预生产构建与工件同一 | `/api/config` → `build=d3ad16a9c`；`git show d3ad16a9c:<up.sql> \| sha256sum` = `5bf4a979...` | 证明“已应用版本 + 工件身份”可核对（不只靠版本号） |
| 依赖产物缺失 | `origin/develop` 无 `docs/ops/release-data-migration.md` / `_template/` / 门禁脚本；#3304 `status:todo` | §1.4 的 HOLD 前置，禁止按记忆写合同 |

**差异核对与损坏输入拒绝**

- 正文写「main 历史基线」，实测该迁移在 `develop`、不在 `origin/main` → 按「相对 main 的待发布基线债」登记：Applied Evidence 记录“1.0.130 启动触发 `m.Up()`”，当前证据取自预生产快照库（生产快照恢复库），不冒充生产已执行。
- 正文要求 `preview/预演` 可“明确待补”；实测预生产快照库已有真实执行记录 → 记录真实观测 + 明写覆盖缺口（无 `franchise` 行、未单独重放 up/down），缺口归 #3311；**禁止**把未观测的耗时/affected 写成数字。
- `single` 四项限制不适用于 `schema_embedded` → 合同不填（填了反而暗示独立执行器）。
- 损坏输入：`VERSION` ≠ 目录名 → R4 红；迁移字节变更 → artifact sha 不一致 → R2/R4 红；合同含 `<...>` 占位 → R2 红；清单声称预演数字但与快照查询不一致 → R5 红；无预演记录/空章节 → R3/R1 红。

**工具预检**

- `python3 -c 'import yaml'` → PyYAML 6.0.1；`bash scripts/contract-tokens.sh --help` 可用；`scripts/verify-lib.sh` 的 `verify_lib_emit` 只接受 `[A-Z][A-Z0-9_]*=<整数|->`，故本单 token 全部为整数。
- 首遍证据需“先生成全部产物、再跑一遍”才全绿（`verify_lib_finish` 对全套产物对账），已在 §1.3 写明。
- accept 前本地跑：`bash ~/.config/opencode/scripts/plan-lint.sh --issue 3306 --require-gate-artifact --require-validator-suites docs/evidence/3306/plan.md`。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D1 依赖与 HOLD 前置 | 先确认 #3304 已合入（设计文档 + 模板 + 门禁脚本 + PyYAML）；未合入 → `holdon.sh hold 3306 --self-block --deps 3304` | architect | 本计划 accept | 提前写半套合同 → 与合并后模板/脚本漂移，R1 恒红 |
| D2 清单目录由 `VERSION` 决定 | `docs/ops/releases/1.0.130/`（门禁默认路径）；若发布前 `VERSION` bump，目录必须同批改名 | architect | 本计划 accept | 目录与 `VERSION` 不一致 → 门禁读不到清单，R4 红 |
| D3 预演来源 | 复用预生产 1.0.130（build `d3ad16a9c`）在 `tuneloop_pre_snapshot` 上的真实执行记录 + 只读复核；**不**伪造独立副本结果；受控 up/down 与 `franchise` 分支覆盖归 #3311 | architect | 本计划 accept | 写“待补”空壳 → R3 红；编造数值 → R5 红 |
| D4 Applied Evidence 定义 | `schema_migrations` 版本 + 工件 sha256（工件身份），不要求 `data_migration_runs.execution_id` | architect | 本计划 accept | 要求 runs 行 → 与设计 §2.4 冲突，且 1.0.130 永远不满足 |
| D5 checksum 规范化 | 单条 `data_change` 去掉 `checksum` 后做 `json.dumps(..., sort_keys=True, separators=(",",":"), ensure_ascii=False)` 的 SHA-256，前缀 `sha256:`；顶层字段（`release`/`schema_version` 等）不进入 checksum | architect | 本计划 accept | 对整份 YAML 取哈希 → 改 `schema_version` 就 checksum 漂移，违反“同名不同 checksum 拒绝” |
| D6 `executor.digest` 取值 | `schema_embedded` 步骤用语义执行者身份 `schema_embedded:m.Up`；真实 build digest 无法在合同编写期确定且每次构建变化，会与 checksum 稳定性冲突（§2.4 的工件身份已由 `artifact.sha256` 承担） | architect | 本计划 accept | 填 `<immutable-build-digest>` 占位 → R2 红；填可变 commit → checksum 不可复现 |
| D7 `schema_version` 语义 | = 发版包内最新 `up.sql` 编号（开工时动态取），顶层字段不进入 checksum；清单同值 | architect | 本计划 accept | 硬写 20261209001 而 #3308 先合入 → R4 红 |
| D8 RPO/RTO | `15m`/`1h` 为**目标值**（设计模板口径），发布记录最终确认；清单标注“目标值” | ops | 发布记录确认 | 当已达成 → 证据失真（PITR 演练是 Phase 2） |
| D9 不引入 allowlist | 本单不用 allowlist；确需时必须限定具体 migration + 原因 + 到期，另立 Issue | architect | 本计划 accept | 永久跳过 → 违反设计 §9.4 |
| D10 子任务 gate 边界 | 本单是 `Parent: #3303` 子任务，无 Go/前端改动：只跑 runner R1–R5 + pre-ready；全量 gate 归父/批次 | architect | 本计划 accept | 每单跑全量 → 吞吐瓶颈（#2651）且 P5 对本单为 N/A |
| D11 文件集合漂移 | 清单必须覆盖 `origin/main...HEAD` 的全部改动迁移；新增**第二个 DML** → 不代登记，HOLD + `plan_gap` | engineer | 开工第一步 | 静默漏登记 → 门禁 `E_DATA_MIGRATION_FILE_UNLISTED` |
| D12 被丢弃检查模块 | 见计划头 `SKIP:CHECK_NOT_SELECTED` 清单；`db-migration-check`/`migration-audit` 由 R4 + 既有启动校验内联承担 | architect | 本计划 accept | 静默跳过 → 检查集不透明 |
| D13 Issue 正文依赖格式归一 | 正文 `Depends on: #3304` → `## Depends on` + `- #3304`（仅格式） | architect | accept 前完成 | 保留散文行 → `E_DEPENDENCY_PARSE`，P11/依赖解析失败 |
| D14 语义权威 | `target_semantics`：以设计文档（#3304 合入版）与门禁脚本为唯一口径；本单不保留历史口径分歧 | architect | 本计划 accept | 混用历史基线 → `E_SEMANTICS_AUTHORITY` |

## Out of Scope

- 修改 `backend/database/migrations/20261209001_site_type_enum_3256.{up,down}.sql`（迁移不可变；变更须新步骤）。
- 修改设计文档 / 模板 / 门禁脚本（`docs/ops/release-data-migration.md`、`docs/ops/releases/_template/*`、`scripts/release-data-migration-check.sh`、`scripts/tests/test_release_data_migration_check.sh`）→ #3304 / #3305 / #3307。
- 接入 `make release`/CI、生产拒绝 `--warn-only` → #3305。
- 运行时 `definitions/runs` 账本与 `migrate-data` 执行器 → #3308 / #3309。
- 统一 Applied Evidence resolver / Required Set 启动与 readiness 校验 → #3310。
- 受控隔离副本上单独重放 up/down、`加盟店` 映射分支覆盖、唯一索引/PITR 演练 → #3311（两个试点之一）与 Phase 2。
- allowlist 方案（本单不使用；需要时另立 Issue 并写到期）。
- 修改 `VERSION`、执行 `make release`/`weapp-*`、任何数据库写入（含预生产/生产）。
- 前端/H5 侧站点类型展示回归（本单无前端改动）。
- 全量 `go test ./...` / `npm run build`（子任务边界，D10）。

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions（可执行断言 + 负例） | provenance |
|---|---|---|---|---|---|
| G0-R1 | 仓库工作树：`VERSION=1.0.130`；`docs/ops/releases/1.0.130/` 两文件；`origin/main` 已 fetch；迁移 diff 1 个 | 门禁生产入口 `bash scripts/release-data-migration-check.sh --base origin/main --head HEAD`（经 `bash scripts/verify-3306.sh r1`） | `docs/evidence/3306/R1-gate.txt`（文本） | exit 0；首行 provenance；`RDM_GATE_EXIT=0`、`RDM_GATE_RESULT_PASS=1`、`RDM_DML_FILES=1`、`RDM_UNLISTED_FILES=0`、`RDM_NEG_MISSING_MANIFEST_FAILED=1`、`RDM_NEG_LEGACY_FLAG_FAILED=1`；末行 `RESULT: PASS`；负例：`--manifest` 指向不存在文件 → exit 1 + `E_DATA_MIGRATION_MANIFEST_MISSING` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| G0-R2 | `data-migrations.yaml`（1 条 legacy schema_embedded 步骤，sha 与文件一致） | `bash scripts/verify-3306.sh r2` | `docs/evidence/3306/R2-contract.txt` | `RDM_STEPS=1`、`RDM_REQUIRED_SET=1`、`RDM_LEGACY_FLAG_TRUE=1`、`RDM_MODE_SCHEMA_EMBEDDED=1`、`RDM_APPLIED_EVIDENCE_SCHEMA_EMBEDDED=1`、`RDM_MIGRATION_VERSION_MATCH=1`、`RDM_MIGRATION_FILE_MATCH=1`、`RDM_NO_INDEPENDENT_DUPLICATE=1`、`RDM_VERIFICATION_BLOCKING=2`、`RDM_NULL_BRANCH=1`、`RDM_CONSERVATION=1`、`RDM_RECOVERY_REVERSE_SQL=1`、`RDM_COMPENSATION_DEFINED=1`、`RDM_DISASTER_RECOVERY=1`、`RDM_PLACEHOLDER_FREE=1`、`RDM_ARTIFACT_SHA_MATCH=1`、`RDM_CHECKSUM_MATCH=1`、`RDM_NEG_CHECKSUM_TAMPER_DETECTED=1`、`RDM_NEG_DUP_INDEPENDENT_DETECTED=1`；负例：改一个 checksum 字符 → `RDM_CHECKSUM_MATCH=0` | 同上 |
| G0-R3 | `data-migration.md`（7 章节 + 观测到的预演记录） | `bash scripts/verify-3306.sh r3` | `docs/evidence/3306/R3-manifest.txt` | `MAN_SECTIONS=7`、`MAN_MIGRATION_LISTED=1`、`MAN_DATA_TABLE_TOKENS=4`、`MAN_VERSION_TOKENS=2`、`MAN_APPLIED_EVIDENCE_SCHEMA=1`、`MAN_NO_RUNS_REQUIRED=1`、`MAN_NULL_BRANCH_SQL=1`、`MAN_CONSERVATION_SQL=1`、`MAN_REHEARSAL_RECORDED=1`、`MAN_REHEARSAL_DB_SNAPSHOT=1`、`MAN_INVENTORY_PRESENT=1`、`MAN_NEG_EMPTY_SECTION_DETECTED=1`、`MAN_NEG_FAKE_REHEARSAL_DETECTED=1`；负例：预演节塞入未观测的 `affected=37`/`耗时=1.2s` → `MAN_REHEARSAL_RECORDED=0` 且 fake 负例命中 | 同上 |
| G0-R4 | `VERSION`、HEAD 迁移列表、YAML、清单、`down.sql`、设计文档/模板 | `bash scripts/verify-3306.sh r4` | `docs/evidence/3306/R4-consistency.txt` | `VER_DIR_MATCH=1`、`RDM_SCHEMA_VERSION_IS_MAX=1`、`MAN_CONTRACT_STEP_MATCH=1`、`MAN_CONTRACT_SHA_MATCH=1`、`DOWN_FILE_PRESENT=1`、`DESIGN_DOC_PRESENT=1`、`TEMPLATE_PRESENT=1`、`NEG_MIGRATION_TAMPER_DETECTED=1`；负例：临时副本给 up.sql 追加一行注释 → sha 不一致被检出 | 同上 |
| G0-R5 | 预生产快照库 `tuneloop_pre_snapshot`（只读）+ 预生产构建 `d3ad16a9c` | `bash scripts/verify-3306.sh r5` | `docs/evidence/3306/R5-preprod.txt` | `REH_DB_SNAPSHOT=1`、`REH_SM_APPLIED=1`、`REH_SM_DIRTY=0`、`REH_SM_ROWS=1`、`REH_UNKNOWN=0`、`REH_ENUM_SUM_EQ_TOTAL=1`、`REH_ARTIFACT_SHA_MATCH=1`、`MAN_REHEARSAL_MATCH_LIVE=1`；负例：把清单预演计数改成 `total=8` → `MAN_REHEARSAL_MATCH_LIVE=0` | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3306.sh r1 > docs/evidence/3306/R1-gate.txt 2>&1` | `docs/evidence/3306/R1-gate.txt` | exit 0；首行 provenance；token `RDM_GATE_EXIT=0`、`RDM_GATE_RESULT_PASS=1`、`RDM_DML_FILES=1`、`RDM_UNLISTED_FILES=0`、`RDM_NEG_MISSING_MANIFEST_FAILED=1`、`RDM_NEG_LEGACY_FLAG_FAILED=1`；末行 `RESULT: PASS` | 上述 6 个 token 取所列值 | 移除清单（`--manifest` 指向不存在路径）→ exit 1 + `E_DATA_MIGRATION_MANIFEST_MISSING`；`legacy_schema_dml` 改 false → `E_DATA_CONTRACT_LEGACY_FLAG_MISSING` | dev |
| R2 | `bash scripts/verify-3306.sh r2 > docs/evidence/3306/R2-contract.txt 2>&1` | `docs/evidence/3306/R2-contract.txt` | exit 0；首行 provenance；token `RDM_STEPS=1`、`RDM_REQUIRED_SET=1`、`RDM_LEGACY_FLAG_TRUE=1`、`RDM_MODE_SCHEMA_EMBEDDED=1`、`RDM_APPLIED_EVIDENCE_SCHEMA_EMBEDDED=1`、`RDM_MIGRATION_VERSION_MATCH=1`、`RDM_MIGRATION_FILE_MATCH=1`、`RDM_NO_INDEPENDENT_DUPLICATE=1`、`RDM_VERIFICATION_BLOCKING=2`、`RDM_NULL_BRANCH=1`、`RDM_CONSERVATION=1`、`RDM_RECOVERY_REVERSE_SQL=1`、`RDM_COMPENSATION_DEFINED=1`、`RDM_DISASTER_RECOVERY=1`、`RDM_PLACEHOLDER_FREE=1`、`RDM_ARTIFACT_SHA_MATCH=1`、`RDM_CHECKSUM_MATCH=1`、`RDM_NEG_CHECKSUM_TAMPER_DETECTED=1`、`RDM_NEG_DUP_INDEPENDENT_DETECTED=1`；末行 `RESULT: PASS` | 上述 19 个 token 取所列值 | 篡改 `checksum` 一位 → `RDM_CHECKSUM_MATCH=0`；在临时合同副本追加一条非 legacy 且指向同一 migration 的条目 → `RDM_NO_INDEPENDENT_DUPLICATE=0` | dev |
| R3 | `bash scripts/verify-3306.sh r3 > docs/evidence/3306/R3-manifest.txt 2>&1` | `docs/evidence/3306/R3-manifest.txt` | exit 0；首行 provenance；token `MAN_SECTIONS=7`、`MAN_MIGRATION_LISTED=1`、`MAN_DATA_TABLE_TOKENS=4`、`MAN_VERSION_TOKENS=2`、`MAN_APPLIED_EVIDENCE_SCHEMA=1`、`MAN_NO_RUNS_REQUIRED=1`、`MAN_NULL_BRANCH_SQL=1`、`MAN_CONSERVATION_SQL=1`、`MAN_REHEARSAL_RECORDED=1`、`MAN_REHEARSAL_DB_SNAPSHOT=1`、`MAN_INVENTORY_PRESENT=1`、`MAN_NEG_EMPTY_SECTION_DETECTED=1`、`MAN_NEG_FAKE_REHEARSAL_DETECTED=1`；末行 `RESULT: PASS` | 上述 13 个 token 取所列值 | 清空 `## 预演` → `MAN_REHEARSAL_RECORDED=0`（门禁同时报 `E_DATA_MIGRATION_SECTION_EMPTY`）；预演节写入未观测的 `affected=37` 或 `耗时=1.2s` → `MAN_REHEARSAL_RECORDED=0` 且 fake 负例命中 | dev |
| R4 | `bash scripts/verify-3306.sh r4 > docs/evidence/3306/R4-consistency.txt 2>&1` | `docs/evidence/3306/R4-consistency.txt` | exit 0；首行 provenance；token `VER_DIR_MATCH=1`、`RDM_SCHEMA_VERSION_IS_MAX=1`、`MAN_CONTRACT_STEP_MATCH=1`、`MAN_CONTRACT_SHA_MATCH=1`、`DOWN_FILE_PRESENT=1`、`DESIGN_DOC_PRESENT=1`、`TEMPLATE_PRESENT=1`、`NEG_MIGRATION_TAMPER_DETECTED=1`；末行 `RESULT: PASS` | 上述 8 个 token 取所列值 | 临时副本给迁移追加一行注释 → sha 与合同不一致被检出；`VERSION` 副本改成 `1.0.131` → `VER_DIR_MATCH=0` | dev |
| R5 | `bash scripts/verify-3306.sh r5 > docs/evidence/3306/R5-preprod.txt 2>&1` | `docs/evidence/3306/R5-preprod.txt` | exit 0；首行 provenance；token `REH_DB_SNAPSHOT=1`、`REH_SM_APPLIED=1`、`REH_SM_DIRTY=0`、`REH_SM_ROWS=1`、`REH_UNKNOWN=0`、`REH_ENUM_SUM_EQ_TOTAL=1`、`REH_ARTIFACT_SHA_MATCH=1`、`MAN_REHEARSAL_MATCH_LIVE=1`；末行 `RESULT: PASS` | 上述 8 个 token 取所列值 | 清单预演计数改成与实际查询不一致（如 `total=8`）→ `MAN_REHEARSAL_MATCH_LIVE=0`；把 `sites.type` 造出非枚举值 → `REH_UNKNOWN` 非 0（不在本单执行，仅作为断言方向） | dev |

> 注：合同 token 以 `bash scripts/contract-tokens.sh --plan docs/evidence/3306/plan.md --checklist` 为唯一源；runner 不得手打 token。R5 的 SQL 全部为只读 `SELECT`，不写任何数据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3306/R1-gate.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3306/R2-contract.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3306/R3-manifest.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3306/R4-consistency.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3306/R5-preprod.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 被翻转的既有断言（语义变更说明）

无。本单只新增 2 个文档 + 1 个 runner，不修改任何既有测试/断言/脚本；`scripts/release-data-migration-check.sh` 与 `scripts/tests/test_release_data_migration_check.sh` 由 #3304 合入，本单**只读消费**（D14 同源）。已核对：`scripts/contract-tokens.sh`、`scripts/verify-lib.sh`、`docs/ops/release-checklist.md` 均无本单需要翻转的断言。

## Dependencies

- #3304

## Core Update

无。`AGENTS.md` §Core Documents 清单不含 `docs/ops/releases/**`；本单只新增发布数据迁移清单，不改任何核心文档。

## 部署侧待办（由 #3311 承担，不计入本单未完成项）

- 受控隔离副本上单独重放 `m.Up()`/`m.Down()`（含 `加盟店` 映射分支覆盖）→ #3311。
- 生产发布后回填 `data_migration_runs`/水位与真实 `affected/skipped`、耗时/锁实测 → #3311 + 发布记录（本单不写库）。
- PITR/RPO/RTO 最终确认与演练 → Phase 2。

### Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 机器合同（新增） | `docs/ops/releases/1.0.130/data-migrations.yaml` |
| 人工清单（新增） | `docs/ops/releases/1.0.130/data-migration.md` |
| 证据 runner（新增） | `scripts/verify-3306.sh` |
| 只读引用（不修改） | `backend/database/migrations/20261209001_site_type_enum_3256.up.sql` |
| 只读引用（不修改） | `backend/database/migrations/20261209001_site_type_enum_3256.down.sql` |
| 计划快照 | `docs/evidence/3306/plan.md` |
| 证据 | `docs/evidence/3306/R1-gate.txt`、`docs/evidence/3306/R2-contract.txt`、`docs/evidence/3306/R3-manifest.txt`、`docs/evidence/3306/R4-consistency.txt`、`docs/evidence/3306/R5-preprod.txt` |
| 证据元数据 | `docs/evidence/3306/evidence.json` |
| gate 报告 | `docs/evidence/3306/pre-ready-3306.json` |

### Workload

- Size: M
- Basis: 2 个新文档（机器合同 ~70 行 + 人工清单 ~100 行）+ 1 个 5 模式 runner（PyYAML 语义校验、checksum 规范化重算、5 类负例、预生产只读查询）+ 5 条证据产物；无 Go/前端/迁移/DB 写入改动。
- Confidence: high（合同字段与门禁判定逐条取自分支脚本原文；预演/Applied Evidence 已用预生产快照库只读核对，非推测）。

### Gate Scope

- 本单是子任务（`Parent: #3303`），无 Go/前端改动：`pre-ready` 的 P5 全量 gate 归父/批次，本单只跑 `scripts/verify-3306.sh r1..r5` + `pre-ready-check.sh`；不引用未生成的批次产物（D10）。

*Model: deepseek/deepseek-flash*

