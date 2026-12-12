# 发布数据变更治理（Release Data Change Management）

> 适用：tuneloop 生产/预生产大版本升级。
> 核心原则：**Release Data Migration 的完成条件不是迁移脚本执行成功，而是所有必需的数据变更均已执行、通过业务验证、满足应用兼容要求，并且具备明确的故障恢复路径。**

---

## 0. 三层产物模型（Owner 2026-12-11）

| # | 产物 | 内容 |
|---|---|---|
| 1 | **代码变更** | 业务逻辑、接口、测试、证据 |
| 2 | **数据库定义调整** | 新库初始化定义；现有库与目标定义的差分升级（up/down） |
| 3 | **数据调整** | 记录当前数据版本；初始化新表/新字段、业务规则变动后的新数据计算等，采用**步进升级**；每完成一步同步更新数据版本 |

第 1、2 层已有较完整机制；第 3 层缺 **数据版本 + 步进账本 + 独立执行器**。本文档定义三者的边界与 Phase 1 范围。

---

## 1. 执行边界：Schema Migration ≠ Data Migration（P0-1）

这是本设计的硬边界，不允许两套机制同时负责同一步骤。

### A. Schema Migration（自动执行）

```text
backend/database/migrations/*.up.sql
        ↓
      m.Up()（服务启动 BootstrapDatabase）
        ↓
  schema_migrations
```

**仅允许**：

- DDL（表/列/索引/约束）；
- 明确批准的轻量、事务性、无需独立数据治理的初始化（必须能在启动窗口内完成、可重复执行）。

**不允许**把需要独立预演、备份、批次控制、业务验证或补偿的数据变更混入自动启动的 Schema Migration。

### B. Data Migration（独立执行）

```text
YAML Contract
      ↓
 migrate-data / ops job
      ↓
data_migration_runs
      ↓
 Business Verification
```

所有需要独立治理的数据变更走这条路径：

- 新数据回填使用独立 SQL/程序工件（如 `scripts/data-migrations/<name>.sql`）；
- 执行器持有 advisory lock + `execution_id`；
- 服务启动只做 Required Set 校验，**不执行**数据回填。

### C. 存量 DML migration 的处理

现有 `backend/database/migrations/*.up.sql` 中的 DML（如 `site_type_enum_3256`）：

- 可以暂时保留在自动迁移链中；
- 必须在 YAML 合同中登记为 **`legacy_schema_dml: true`**，并标记 `execution.mode: schema_embedded`；
- **不得**再登记为「尚未执行的独立 Data Migration」，否则会造成重复执行；
- 迁移链之外的 `--migrate-*`：
  - 仅历史兼容 → 标记 legacy；
  - 实际修改数据 → 接入 `migrate-data` + ledger；
  - 仅检查 → 保留，但不承担数据迁移执行责任。

---

## 2. 版本模型与账本

### 2.1 版本分离

| 版本 | 记录位置 | 作用 |
|---|---|---|
| `schema_version` | `schema_migrations` | DDL 到哪一版 |
| `data_version` | `data_migration_runs` | 水位展示，不是唯一判定 |
| `algorithm_version` / `policy_version` | 行级字段 / recalc 合同 | 某行按哪版规则计算 |

### 2.2 三层账本（P0-2）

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
-- 注：是否「当前版本必需」由应用 Required Set 决定；这里不再保留 required 字段，
-- 避免与 YAML/应用声明形成第二个权威来源。已登记定义的 checksum/artifact 不可静默修改。

-- runs 是一次执行，不是定义；name 不是主键，保留每次失败/重试历史。
CREATE TABLE IF NOT EXISTS data_migration_runs (
    execution_id        UUID PRIMARY KEY,
    name                VARCHAR(200) NOT NULL REFERENCES data_migration_definitions(name),
    data_version        BIGINT NOT NULL,
    checksum            VARCHAR(128) NOT NULL,
    status              VARCHAR(20) NOT NULL, -- pending/running/applied/failed
    verification_status VARCHAR(20) NOT NULL DEFAULT 'pending', -- pending/running/passed/failed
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

-- Phase 2：大批量步骤断点；Phase 1 可建表但不用。
CREATE TABLE IF NOT EXISTS data_migration_batches (
    execution_id      UUID NOT NULL REFERENCES data_migration_runs(execution_id),
    batch_no          INTEGER NOT NULL,
    last_processed_key TEXT,
    rows_scanned      BIGINT,
    rows_affected     BIGINT,
    status            VARCHAR(20) NOT NULL,
    started_at        TIMESTAMPTZ,
    completed_at      TIMESTAMPTZ,
    PRIMARY KEY (execution_id, batch_no)
);
```

> **实现注（#3308）**：以上三表由 `backend/database/migrations/20261211002_data_migration_ledger_3308` 落地（up/down 成对，up 幂等）；版本号取 20261211002——原计划的 20261211001 已被 `20261211001_face_capture_pending_per_kind_3328` 占用（#3308 Decision Lock D8：开工复核，占用即顺延到下一个空号）。列集合与本节的 DDL 逐字一致，未增删列。
> `data_migration_definitions` 行级不可变由 `BEFORE UPDATE` 触发器 `trg_dm_definitions_immutable_3308` 强制：完全等值 UPDATE 放行（幂等重放），其余 `RAISE EXCEPTION ... ERRCODE 23514`（注册后修改 `checksum` / `artifact_*` / `data_version` 一律拒绝；修正只能新增定义名）。应用层的 `ErrChecksumConflict`（#3309）提供可读错误，触发器负责不可绕过。
> `data_migration_runs` 的两个 CHECK 约束名为 `data_migration_runs_status_chk` / `data_migration_runs_verification_chk`；`data_migration_batches.status` 的取值域由 Phase 2 批次执行器定义，本阶段不加 CHECK。
> 三表同时登记 `defaultMigrationArtifacts`（表级）与 `modelsToValidate`（模型列级），启动时缺表/缺列即 FATAL。

### 2.3 完成判定（Required Set）

```text
Required Migration Set  ⊆  Applied Evidence
其中 Applied Evidence = schema_embedded（schema_migrations + 工件身份）
                      ∪ independent（data_migration_runs applied + checksum）
```

`data_version` 只用于展示水位与排序；最大版本号不等于所有步骤成功。

### 2.4 Applied Evidence（P0，统一两条执行路径）

Required Set 校验不能只查 `data_migration_runs`，必须查统一的逻辑证据集合：

| 执行模式 | 执行责任 | 完成证据 |
|---|---|---|
| `schema_embedded` | `m.Up()` | `schema_migrations` 对应版本成功完成，且发布合同中的工件身份（artifact sha256 / 不可变 migration 文件）匹配 |
| `single` | `migrate-data` | `data_migration_runs` 对应定义的 `status=applied`，checksum 匹配 |
| `batch` | Phase 2 执行器 | `data_migration_runs` + 全部批次完成 |

```text
Applied Evidence
    ├── schema_embedded → schema_migrations（版本 + 工件身份）
    └── independent     → data_migration_runs（applied + checksum）
```

特别说明：**`schema_migrations` 的版本号本身不能证明执行的是哪份 SQL**。对存量迁移必须：

- 保证已执行的 migration 文件不可变；
- 或由可信发布记录/包内 artifact sha256 证明其与合同一致。

首个试点按此调整：`site_type_enum_3256` 走 `schema_embedded`，验证 schema migration 执行证据 + 业务验证，**不要**要求它产生独立 `data_migration_runs.execution_id`；独立执行器另选一个新 `single` 迁移试点。

### 2.5 双状态模型（P1）

```text
execution status:    pending → running → applied | failed
verification status: pending → running → passed | failed
```

| Execution | Verification | 含义 |
|---|---|---|
| applied | passed | 执行与业务验证均成功 |
| applied | failed | 执行成功，业务结果不合格 |
| applied | pending | 执行成功，尚未验证 |
| failed | pending | 执行失败，尚未验证 |

- **不要**因为 verification failed 把 execution 改成 failed；
- 不要因为验证失败重跑已经成功的 SQL；
- Phase 1 可不实现完整状态机，但账本字段从第一天保留。

---

## 3. 权威关系（P0-3）

| 内容 | 权威来源 |
|---|---|
| 迁移定义与 checksum | 发布包中的不可变 YAML |
| DB 已登记定义 | YAML 注册后的持久化副本（`data_migration_definitions`） |
| 当前应用需要的集合 | 当前构建声明的 Required Set |
| 实际执行状态 | `data_migration_runs` |

规则：

- 启动校验比较「应用声明的 Required Set」与「DB 成功执行集合」；
- `required_data_migrations` 只列当前版本必需的步骤，不随版本无限累积；
- 已执行定义不可静默修改；同名不同 checksum → 拒绝；
- 历史执行记录永久保留，不能删除或覆盖；
- 旧版本不再要求某步骤时，只从 Required Set 移除，不删除历史记录。

---

## 4. 数据步骤合同（YAML）

执行器/校验器读取 YAML；Markdown 负责人类说明与审计证据。

```yaml
release: "1.0.130"
release_id: "release-1.0.130"
schema_version: 20261209001

required_data_migrations:
  - site_type_enum_3256

data_changes:
  - name: site_type_enum_3256
    data_version: 1
    type: data
    legacy_schema_dml: true       # 位于 backend/database/migrations，由 m.Up() 执行
    applied_evidence: schema_embedded
    migration_version: 20261209001
    migration_file: backend/database/migrations/20261209001_site_type_enum_3256.up.sql
    execution:
      mode: schema_embedded       # schema_embedded | single | batch(Phase 2)
      consistency_strategy: maintenance_window
      max_expected_rows: 10000
      max_duration_seconds: 60
      lock_timeout_seconds: 5
      statement_timeout_seconds: 60
    artifact:
      path: backend/database/migrations/20261209001_site_type_enum_3256.up.sql
      sha256: "<artifact-sha256>"
    executor:
      version: "1.0.130"
      digest: "<immutable-build-digest>"
    checksum: "<checksum>"
    depends_on: []
    compatibility:
      components:
        api:
          min_version: "1.0.130"
          old_version_supported: false
        worker:
          min_version: "1.0.125"
          old_version_supported: true
    verification:
      - id: unknown_site_type_zero
        description: "No unknown site types"
        severity: blocking
        assertion:
          type: sql_scalar
          query: "SELECT COUNT(*) FROM sites WHERE type NOT IN ('direct','franchise','transit')"
          expected: 0
    recovery:
      data_change_strategy: forward_fix   # forward_fix | reverse_sql
      compensation_required: true
      compensation_definition: "<SQL/step>"

disaster_recovery:
  required: true
  method: pitr
  rpo: "15m"
  rto: "1h"
```

### 4.1 字段要求

| 字段 | 要求 |
|---|---|
| `name` / `data_version` | 唯一步骤名；版本单调递增 |
| `type` | `schema` / `data` / `recalc` |
| `legacy_schema_dml` | 位于自动迁移链的 DML 必须为 `true`，且 `mode=schema_embedded` |
| `execution.mode` | Phase 1 支持 `schema_embedded` / `single`；`batch` 预留 |
| `single` 限制 | 必须给 `max_expected_rows / max_duration_seconds / lock_timeout_seconds / statement_timeout_seconds`；超限即停止 |
| `consistency_strategy` | `static_snapshot` / `dual_write` / `incremental_reconcile` / `maintenance_window` |
| `verification` | 结构化 `id/severity/assertion{type,query,expected}`；至少一条 blocking |
| `recovery` | 单步骤补偿策略（`forward_fix`/`reverse_sql`）；PITR 放 `disaster_recovery` |
| `compatibility` | 按组件（api/worker/…）声明；Phase 1 文档校验，不做自动判断 |
| `checksum` | 定义 + 工件 + 参数 + 执行器 digest 的规范化哈希（见 §4.2） |

### 4.2 Checksum 规范化

1. 对 YAML 做规范化序列化（键排序、去除空白差异），**排除 `checksum` 字段自身**；
2. 对 SQL/程序工件计算 SHA-256（`artifact.sha256`）；
3. 对参数做规范化序列化；
4. 对执行器不可变构建 digest 计算哈希（`executor.digest`，不要用可变 Git commit 代替）；
5. 上述内容按固定顺序拼接后取 SHA-256，写入 `checksum`。

同名步骤 checksum 变化 → 拒绝执行，要求新增步骤或走评审。

---

## 5. 执行与规模限制

### 5.1 发布顺序与 Required Set（P1）

Required Set 校验必须与发布顺序协调。明确两种发布路径：

**路径 A：迁移先于新版本应用**

```text
旧应用运行 → Schema Expand → Data Migration → Business Verification
→ 部署声明新 Required Set 的应用 → Cutover
```

**路径 B：兼容版本过渡**

```text
Schema Expand → 部署兼容版本（暂不要求新 Data Step）
→ Data Migration → Business Verification
→ 部署正式要求新 Data Step 的版本 → Cutover
```

fail-closed 的含义是：**不满足 Required Set 时，应用不得进入可服务状态**。可以退出进程，也可以进程运行但 readiness 不通过；由部署环境决定，不要把「启动失败」与「业务不可用」强行绑定。

### 5.2 执行与限制

- `schema_embedded`：随 `m.Up()` 执行；只用于 legacy 轻量 DML；完成证据见 §2.4；
- `single`：独立 `migrate-data` 单事务；
  - `max_expected_rows` 是业务规模预期，不是数据库硬限制；
  - `rows_scanned / rows_affected / rows_skipped` 独立统计；
  - `max_duration_seconds` 是整个执行过程总时限；
  - `statement_timeout_seconds` 是单条语句的数据库保护；
  - 超出限制必须在提交前中止；无法可靠中止的工件不得使用 `single`；
  - 必须明确是否支持多语句，以及是否强制单事务执行。
- `batch`（Phase 2）：keyset pagination + 批次断点；checkpoint 与数据同事务；
- 执行器获取 advisory lock + `execution_id`；失败写 `failed`，人工修复后新 `execution_id` 重试；客户端断连/提交结果未知时先读账本确认，不得盲目重试；
- 服务启动只做 Required Set 校验，不执行重数据步骤。

---

## 6. 恢复策略（P0-5）

| 范围 | 策略 |
|---|---|
| 单步骤数据修正 | `data_change_strategy: forward_fix / reverse_sql` + 补偿定义 |
| 应用版本回滚 | 部署旧包；数据库保持向前兼容（Expand/Contract） |
| 数据库级灾难 | `disaster_recovery`：PITR / 快照；RPO/RTO；恢复演练 |

`compensation_required: true` 的完成条件：

- 已提供补偿 SQL/步骤；
- 已在生产快照副本验证；
- 已明确执行权限与步骤；
- 已验证补偿后的业务不变量。

---

## 7. Expand / Contract 与兼容矩阵

```text
A Expand        加新字段/表/索引，旧代码可运行
B Compatibility 发布兼容版本（新旧读写/双写）
C Backfill      独立 migrate-data，分批回填并追平增量
D Cutover       切读，验证新旧结果一致
E Contract      旧版本/旧任务不再依赖后，独立发布删除旧结构
```

Contract 不得与新版本发布绑定。兼容矩阵按组件（api/worker/任务）声明；Phase 1 只做文档校验。

---

## 8. 规则重算（Recalc）

- Recalc 是 `data_changes` 的一种 `type: recalc`，不另建 `recalc_changes`；
- 必须携带 `algorithm_version / policy_version / input_revision / calculation_run_id / strategy`；
- 优先读时计算；落地重算走独立 job；
- 财务历史禁止静默覆盖：原结果 100 → 修正 95，生成修正/调整记录，保留原始记录；
- 不可追溯历史只标 `legacy_*`。

---

## 9. 静态门禁与 registry（Phase 1A）

### 9.1 保证范围（准确表述）

门禁保证的是：

```text
已知数据变更入口的发现集合  ==  Registry 登记集合
```

- Registry 是责任登记机制；
- 静态扫描是漏登记检测机制；
- **不是**对所有运行时 DML 的形式化证明（Go/Shell 间接入口仍可能漏检）。

### 9.2 规则

- 有 DML：YAML 合同 + Markdown 清单必需；
- `backend/database/migrations` 中的 DML 必须标 `legacy_schema_dml: true` 且不得重复登记为独立执行；
- Required Set 必须有对应定义；`depends_on` 不得成环；
- `data_changes` 内的 `name` 必须唯一：同名定义（含内容完全相同的重复登记）→ `E_DATA_CONTRACT_DUPLICATE_NAME`（#3307）；
- `single` 必须声明规模/耗时/锁/语句超时；
- `verification` 必须结构化；`recovery` 与 `disaster_recovery` 分离；
- `--warn-only` **只允许非生产试运行**；正式生产发布禁止使用；
- 发布入口机器强制（#3305）：`make release` / `make release-preflight` 以门禁为**第一个前置**，
  `RELEASE_ENV=production` 下 `--warn-only` / `WARN_ONLY=1` 一律 exit 2（`E_PRODUCTION_WARN_ONLY_REFUSED`），
  拒绝发生在门禁执行之前（详见 §9.5）。

### 9.3 每次发布 inventory

即使无数据迁移，也记录：

```text
schema_changes: N
data_changes: 0
recalc_changes: 0
```

### 9.4 Phase 1A 证据边界（评审 7.1–7.3）

当前提交只证明「治理定义 + 静态脚本」；不代表：

- **已接入发布入口（#3305）**：`make release` 的第一个前置是 `release-preflight`（`scripts/release-data-gate.sh`）；
  门禁失败即中止打包与部署。手工复核用 `make release-preflight`，CI/排障可直调
  `bash scripts/release-data-gate.sh --env production`。发布门禁自本单起视为「已生效」。
- **生产 `--warn-only` 已机器拒绝（#3305）**：`RELEASE_ENV=production` + `--warn-only` / `WARN_ONLY=1`
  → exit 2 + `E_PRODUCTION_WARN_ONLY_REFUSED`，且不执行门禁（不是只在 checklist 里写）。
- **main 历史债**：`1.0.130` 的 `site_type_enum_3256` 缺 manifest/contract，main 基线门禁会 FAIL。启用门禁前必须补历史清单（优先）或建立限定具体 migration 的 baseline allowlist，禁止永久跳过。
- **测试缺口**（勾选项由 `scripts/tests/test_release_data_migration_check.sh` 覆盖，`bash scripts/verify-3307.sh r1` 复跑）：
  - [x] 同名重复定义（`E_DATA_CONTRACT_DUPLICATE_NAME`）
  - [x] `schema_embedded` 缺 `applied_evidence`
  - [x] `schema_embedded` 缺 `migration_version`
  - [x] `single` 缺 `max_expected_rows / max_duration_seconds / lock_timeout_seconds / statement_timeout_seconds`
  - [x] `depends_on` 未知依赖 / 依赖环（互环 + 自环）
  - [x] `verification` 非结构化（缺 id/severity/assertion）
  - [x] Go/Shell 数据入口的静态边界（非 SQL 改动不计入发现集，PASS）
  - [ ] checksum 与实际工件字节比对 → Phase 1B（#3310）
  - [ ] `schema_embedded` × Required Set 运行时交叉校验 → Phase 1B（#3310）
  - [x] 生产 `--warn-only` 机器拒绝 → #3305（发布入口 `RELEASE_ENV=production` 机器拒绝，exit 2 + `E_PRODUCTION_WARN_ONLY_REFUSED`，见 §9.5）

### 9.5 发布入口（#3305）

入口表：

| target / 入口 | env（`RELEASE_ENV`） | 允许 `--warn-only` | 失败语义 |
|---|---|---|---|
| `make release` | `prerelease`（默认） | 仅 `WARN_ONLY=1` | 门禁非 0 → make 非 0，**不打包、不部署** |
| `make release-preflight` | `prerelease`（可显式覆盖） | 仅 `WARN_ONLY=1` | 非 0 中止 |
| `make release-preflight RELEASE_ENV=production` / `make release-prod-preflight` | `production`（固定） | **拒绝** | `E_PRODUCTION_WARN_ONLY_REFUSED`，exit 2 |
| `bash scripts/release-data-gate.sh --env production` | `production` | **拒绝** | 同上（CI 可直调） |

退出码：

| 退出码 | 含义 |
|---|---|
| 0 | 门禁 PASS（非生产 `WARN` 也算通过，需在发布记录说明） |
| 1 | 门禁 FAIL（DML 缺合同/清单等，输出含 `E_*` 与 `FIX:` 修复命令） |
| 2 | usage/策略/基础设施错误（未识别 env、非法 `WARN_ONLY`、生产 warn-only、缺门禁脚本、base ref 缺失）——fail-closed，不得当 PASS |

CI 直调示例：

```bash
bash scripts/release-data-gate.sh --env production --base origin/main --head HEAD
```

口径约束（Decision Lock D1–D4）：cadenza 上无 git 仓库，生产拒绝落在**仓库侧**入口；
拒绝判定只在 wrapper 内实现一次，Makefile 只转发 `--env` / `--warn-only`。

---

## 10. Phase 1A / 1B / 2 / 3

| 阶段 | 范围 | 验收 |
|---|---|---|
| **Phase 1A（当前）** | YAML 合同、Markdown 模板、静态门禁、发布清单、inventory | 合同结构/边界确定；静态门禁测试通过；历史基线处理方案确定；发布入口接入方案确定；明确不具备运行时治理能力 |
| **Phase 1B** | `definitions/runs` DDL、YAML 注册、`migrate-data`、`execution_id`、advisory lock、统一 Applied Evidence、Required Set 运行时校验、执行/验证记录 | 两个试点：① `site_type_enum_3256` 的 schema_embedded Applied Evidence 映射；② 一个新 `single` 迁移的执行器/失败重试/checksum 拒绝/断连/Required Set |
| **Phase 2** | batch checkpoint、自动恢复、限速、指标、PITR 演练、兼容自动检查 | 大规模回填可控 |
| **Phase 3** | Recalc 自动审计、Release Coordinator、跨库 Saga、业务不变量自动验证 | 跨系统数据演进 |

> Phase 1A 完成 ≠ 运行时能力完成。评审/发布必须区分「设计完成、静态门禁完成、运行时完成」。

---

## 11. 首个试点：site_type_enum_3256

走 `schema_embedded`，验收项：

1. 静态发现：门禁识别该 DML；
2. 合同登记：YAML + Markdown 完整（`legacy_schema_dml: true`）；
3. 预演：生产快照副本成功；
4. Applied Evidence：`schema_migrations` 对应版本成功 + 工件身份匹配（**不要求** `data_migration_runs.execution_id`）；
5. 幂等：重复执行 `m.Up()` 不重复改数据；
6. 业务验证：
   - 未知类型 0（必须包含 NULL）：
     `SELECT COUNT(*) FROM sites WHERE type IS NULL OR type NOT IN ('direct','franchise','transit');`
   - 分类计数守恒（同一快照）：
     `迁移前总数 = 迁移后 direct+franchise+transit 之和`；
7. 故障：连接断开不产生错误的 schema version / dirty 状态；
8. 历史债务：`1.0.130` 补 manifest/contract 后，main 基线门禁转 PASS。

独立的 `single` 执行器试点另选一个新数据迁移，验证 `execution_id`、失败重试、checksum 拒绝、连接中断与 Required Set；两条路径分别验收，不能混为同一条。

---

## 12. 发布流程（10 阶段）

1. Release Planning：YAML + Markdown，确定依赖与兼容窗口；
2. Static Validation：清单、checksum、依赖、入口；
3. Production-like Rehearsal：生产快照副本；
4. Backup & Recovery Readiness：备份/PITR/RPO/RTO；
5. Expand Deployment：向后兼容 Schema + 应用；
6. Data Migration Execution：独立执行器；
7. Data Verification：结构/数据/业务不变量；
8. Application Cutover：切换读写并观察；
9. Contract Deployment：兼容窗口后清理旧结构；
10. Release Closure：账本、验证、审计归档。

---

## 13. 评审决定（2026-12-11 第二轮）

| 问题 | 决定 |
|---|---|
| Phase 1 是否只做 definitions/runs | 同意；`runs` 必须 `execution_id` 主键 |
| Required Set 唯一完成标准 | 同意；加 checksum/定义一致性/依赖完整性 |
| Registry + 关键词交叉校验 | 同意；明确检测边界 |
| YAML 字段 | 增加执行限制、结构化验证、Recalc 统一、组件兼容 |
| site_type_enum_3256 试点 | 同意；先解决自动/独立执行冲突 |
| make release 接入 | 先接静态门禁；Phase 1B 后再接 Required Set；生产禁止 warn-only |

---

## 14. 非目标

- Phase 1A 不实现 `definitions/runs` DDL / `migrate-data` / PITR；
- 不引入完整 SQL Parser；
- 不做域级 `data_version`；
- 不做 Release Coordinator / 跨库 Saga。

---

## 15. 模板

- 人工清单：`docs/ops/releases/_template/data-migration.md`
- 机器合同：`docs/ops/releases/_template/data-migrations.yaml`
- 当前版本：`docs/ops/releases/<VERSION>/data-migration.md` + `data-migrations.yaml`
