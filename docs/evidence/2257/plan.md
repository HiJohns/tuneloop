## Accepted Plan — #2257 P5 收尾：Epic 验收报告 + 残留分桶登记 + 零未登记残留门禁（Rev.1，2026-11-30）

> **本单此前没有任何 `## Accepted Plan`**（`docs/evidence/2257/` 不存在），`/work` 首轮即以 `E_PLAN_STALE: plan-snapshot-missing` 判红并把计划缺口上报（`root_cause: plan_gap`）。本轮由 Architect 补齐计划并**重定验收口径**。
>
> **重定边界的事实依据**（基线 `origin/develop@47030de5d`，本轮实测）：
>
> | 口径 | 实测 | 说明 |
> |---|---:|---|
> | `backend/**` `tenant_id` 字面量（非测试） | 602 行 / 95 文件 | 另 `TenantID` 788 处；`backend/models/*.go` 有 52 个模型持 `column:tenant_id` |
> | `backend/models` 的 `json:"tenant_id"` | 41 张未处置表仍在返回 | 前端读的是**真实响应字段**，不是残留脏代码 |
> | `docs/spec/api/api.md` / `database.md` / `ui.md` / `cases/**` / `topics/**` | 72 / 46 / 4 / 27 / 12 行 | 描述的都是**当前真实列** |
> | `frontend-pc/src` + `frontend-mobile/src` | 25 行 / 34 token | `InvoiceConfirm` 按 `o.tenant_id` 分组、`Cart`/`Checkout`/`Detail` 读 `item.tenant_id` |
> | P4 进度 | 批 1 已 rename **12** 表（迁移 `20261128002`）；**41** 表仅有裁定（#2660），B2–B5 零执行 | `#2256` 已被脚本自动关闭，出口条件 0/5 |
>
> 结论：body 原验收「docs / 前端 / backend `tenant_id` ≈ 0」**在 P4 完成前不可满足**——现在清零等于让文档描述不存在的列、让前端停读仍存在的响应字段。
>
> **本单交付**：Epic 验收报告 + 残留分桶登记 + 确定性门禁（零未登记残留）。
> **逐表结构清理**（列 rename/drop、文档列口径、前端字段读取、结构件同步）随 P4 批 2 起由 **#2717**（`status:holdon`，deps `#2664`）分批承接；`bak_2211_*` 不可逆 DROP 的授权与执行回执由 **#2718**（`waitForConfirm`，无 `status:*`）承接。
>
> 依据：`#2245` 目标 1–4 + 约束；`#2660` §2 逐表裁定（41 行，单一来源）；`#2642`/`#2643` 批 1（12 表）；`#2664` 三环境只读回执。

### 交付物结构（报告与脚本的机器可解析契约）

`docs/ops/tenant-id-migration-report.md` 必须含以下固定标题与表头（`scripts/verify-2257.sh` 逐字解析，缺列即判红）：

| 章节标题（逐字） | 表头（逐字） | 行数 |
|---|---|---|
| `## 1. 53 表处置状态矩阵` | `table \| class \| 裁定 \| 批次 \| 承接单 \| 当前列状态 \| identity_refs \| doc_refs` | 53 |
| `## 2. A5 隔离矩阵复核` | `ISO \| 角色 \| 场景 \| 测试名 \| 本次结果` | 18 |
| `## 3. 残留分桶登记` | `bucket \| 范围 \| 命中数 \| 承接单 \| 清零条件` | ≥ 12 |
| `## 4. 环境 replay 汇总` | `环境 \| 方法 \| 命令 \| 结果 \| 承接单` | 3 |
| `## 5. Epic 目标核销` | `ID \| 目标 \| 状态 \| 依据 \| 承接单` | 5 |

- §1 的 `批次` 取值域 = `done` / `B2` / `B3` / `B4` / `B5`；`done` 恰 12 行（= 迁移 `20261128002` 的表清单），其余 41 行必须与 `#2660` §2 的逐表 `批次` 完全一致；
- §1 的 `当前列状态` 取值域 = `tenant_id_deprecated`（12 行）/ `tenant_id`（41 行）/ `backup-only`（3 行 `bak_2211_*`，同时属于这 53 行 universe）；
- §3 的 bucket 至少覆盖：`backend-snake`、`backend-camel`、`backend-model-tag`、`docs-spec-api`、`docs-spec-database`、`docs-spec-ui`、`docs-cases`、`docs-topics`、`docs-ops-structural`、`docs-ops-authoritative`、`frontend-pc`、`frontend-mobile`、`docs-archive-evidence`；
- §5 的 `状态` 取值域 = `met` / `partial` / `pending`；`partial`/`pending` 必须带承接单号。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 报告 53 表矩阵闭合：表集合与权威 universe 一致、12 已处置 + 41 待处置、无无主行 | `docs/ops/tenant-id-migration-report.md`；`scripts/verify-2257.sh` | `bash scripts/verify-2257.sh r1` | 修后清洁树（解析报告 §1 与权威清单、迁移表清单） | CLI（bash + python3） | `REPORT_ROWS=53`、`UNIVERSE_MATCH=1`、`DONE_BATCH1=12`、`PENDING_B2_B5=41`、`SUM_OK=1`、`RETIRED_STATE_MATCH=12`、`OWNERLESS=0`、`EXIT=0` | `docs/evidence/2257/R1-report-closure.txt` |
| R2 残留分桶登记完整：报告 §3 计数 == 现场重算，且无未映射文件；反掩盖不变量（有残留时 Epic 删列目标不得为 met） | `docs/ops/tenant-id-migration-report.md`；`scripts/verify-2257.sh` | `bash scripts/verify-2257.sh r2` | 修后清洁树（grep/refscan 现场重算 backend、docs、frontend 三类命中） | CLI（bash + python3 + grep） | `REGISTRY_MATCH=1`、`UNMAPPED_FILES=0`、`FALSE_MET=0`、`BACKEND_SNAKE_LINES>=1`、`EXIT=0` | `docs/evidence/2257/R2-residual-registry.txt` |
| R3 批次裁定一致性：报告 §1 的 41 行批次/裁定与 `#2660` §2 逐表一致 | `docs/ops/tenant-id-migration-report.md`；`scripts/verify-2257.sh` | `bash scripts/verify-2257.sh r3` | 修后清洁树（解析裁定文档 41 行与报告 41 行，做逐表比对） | CLI（bash + python3） | `ADJ_ROWS=41`、`BATCH_MATCH=41`、`BATCH_MISMATCH=0`、`OWNER_DECISION_ROWS=4`、`EXIT=0` | `docs/evidence/2257/R3-batch-consistency.txt` |
| R4 A5 矩阵覆盖：18 条 ISO 全部登记且每个具名测试能在仓库解析到 `func Test…` | `docs/ops/tenant-id-migration-report.md`；`scripts/verify-2257.sh` | `bash scripts/verify-2257.sh r4` | 修后清洁树（解析审计文档 §A5 与报告 §2） | CLI（bash + python3 + grep） | `ISO_ROWS=18`、`ISO_TESTS=38`、`ISO_TESTS_RESOLVED=38`、`ISO_REPORTED=18`、`ISO_MISSING=0`、`EXIT=0` | `docs/evidence/2257/R4-iso-coverage.txt` |
| R5 A5 行级实跑：18 条 ISO 的 38 个具名测试本次实际运行全绿 | `scripts/verify-2257.sh` | `bash scripts/verify-2257.sh r5` | 修后清洁树（scratch PG `127.0.0.1:15433`，定向 `-run` 正则由 §A5 解析生成） | CLI（bash + go test） | `ISO_TEST_RUN=38`、`ISO_TEST_PASS=38`、`ISO_TEST_FAIL=0`、`EXIT=0` | `docs/evidence/2257/R5-iso-tests.txt` |
| R6 批 1 迁移回放：一次性 PG scratch schema 上 up → down → up 幂等，12 表列状态与报告 §1 无矛盾 | `scripts/verify-2257.sh` | `bash scripts/verify-2257.sh r6` | 修后清洁树（一次性 PostgreSQL，随机 scratch schema，结束 `DROP SCHEMA CASCADE`） | CLI（bash + psql） | `REPLAY_TABLES_RENAMED=12`、`REPLAY_UP_DOWN_UP_OK=1`、`REPLAY_CONTRADICTIONS=0`、`EXIT=0` | `docs/evidence/2257/R6-migration-replay.txt` |
| R7 只读边界：本单零 DDL、零 backend 业务代码改动，改动文件不越出 Files | `scripts/verify-2257.sh` | `bash scripts/verify-2257.sh r7` | 修后清洁树（对比 `BASE_REF=origin/develop`） | CLI（git + grep） | `CHANGED_FILES_ALLOWED=1`、`DDL_HITS=0`、`BACKEND_DIFF_LINES=0`、`EXIT=0` | `docs/evidence/2257/R7-readonly-boundary.txt` |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威，禁止二次手写）**
  - 表全集 = `docs/ops/tenant-id-p4-tables.txt`（`INV_LIVE=53`）；逐表裁定/批次 = `docs/ops/tenant-id-p4-adjudication.md` §2（41 行）；
  - 批 1 已处置 12 表 = `backend/database/migrations/20261128002_tenant_id_p4_batch1.up.sql` 的 `batch1 text[]`（脚本解析该数组，**不得**在报告里手抄第二份）；
  - 引用计数 = `bash scripts/tenant-id-refscan.sh --tsv`（确定性、无 DB、无网络；token 块给出 `INV_LIVE=53`、`LIVE_LITERAL_BASE`、`FRONTEND_REFS_GLOBAL`）；
  - ISO 用例 = `docs/ops/tenant-id-audit.md` §A5（18 行、38 个具名测试）。
- **实测基线（本轮，`origin/develop@47030de5d`；报告 §0 必须逐项复现命令与数值）**
  - `grep -rn "tenant_id" backend --include="*.go" --exclude="*_test.go" | wc -l` → 602；`grep -rln … | wc -l` → 95；
  - `grep -rn "TenantID" backend --include="*.go" --exclude="*_test.go" | wc -l` → 788；`grep -rn "column:tenant_id" backend/models/*.go | wc -l` → 9（另 41 处 `json:"tenant_id"` 无 `column:` 前缀形态）；
  - `grep -rn "tenant_id" frontend-pc/src frontend-mobile/src | wc -l` → 25；`tenant-id-refscan.sh --tsv` 的 `FRONTEND_REFS_GLOBAL` → 34；
  - docs（不含 `docs/evidence/**`、`docs/archive/**`）：api 72 / database 46 / ui 4 / cases 27 / topics 12 / ops 334（其中 312 属权威迁移记录）/ en 16。
- **差异核对与拒绝规则**
  - 报告 §1 表集合 ≠ `tenant-id-p4-tables.txt` → `UNIVERSE_MATCH=0`，`exit 1`（不得自行选口径）；
  - 报告 §1 的 41 行批次与 `#2660` §2 不一致 → `BATCH_MISMATCH>0`，`exit 1`；
  - §A5 解析出的测试名在仓库找不到 `func Test…(` → `ISO_TESTS_RESOLVED<38`，`exit 1`（防测试改名后报告空转）；
  - `tenant-id-refscan.sh` 返回非 0（输入损坏）→ `exit 2` 并把 stderr 原样写入证据，**不得**降级为告警。
- **工具盲区（报告 §6 必须登记，不得假设已覆盖）**
  - 静态扫描器看不到 DB 侧 DEFAULT / 索引名 / 约束 / 触发器（`#2660` §5 已登记，归 `#2664` 只读回执）；
  - 无表名 raw SQL / 反射字段 / 动态列名不在 refscan 覆盖面（`#2642` inventory §8 已登记）；
  - `frontend_refs` 在 refscan 中是**全局 token 计数**而非逐表归属，报告 §1 不得把它当逐表依据。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | 验收口径由「全仓 `tenant_id` ≈ 0」改为「分桶计数 + 零未登记残留」；结构清零随 `#2717`（B2→B5）分批 | Architect | 本计划锁定（事实依据见文首实测表） | 若 Owner 要求恢复「≈ 0」口径 → 回 Architect 并把本单按 `dependency_blocked` 停放至 P4 完成（不改本计划的矩阵） |
| D2 | 结构件（`AGENTS.md` 数据模型/隔离段、`docs/ops/account-lifecycle.md`）归属 = `#2717` 批次（与代码同批），本单只登记不修改 | Architect | 本计划锁定 | 若要求本单同步结构件 → 回 Architect（会造成文档描述超前于列状态） |
| D3 | `bak_2211_*` 3 张预生产备份表的 DROP 属不可逆 DDL：本单不写 DROP 迁移、不执行；授权与回执归 `#2718` | Architect + Owner（授权） | 本计划锁定；`#2718` 已创建（`waitForConfirm`，无 `status:*`） | 未获授权前该 3 行在报告 §1/§6 标 `backup-only`，不得写成已清理 |
| D4 | pre / prod 环境 replay 由 ops 承担（`#2664` 只读回执）；本单 dev 侧以「一次性 PG scratch schema 回放批 1 迁移」等价证明，**不连** pre/prod、不连共享 dev 库 | Architect | 本计划锁定（报告 §4 三行：dev=replay、pre/prod=pending+承接单） | 若要求本单连 pre/prod → RED LINE 拒绝（AI 不得操作生产环境数据），改由 ops 回执 |
| D5 | 计数口径唯一权威 = 现场 `grep` 行数 + `tenant-id-refscan.sh` token；报告记录命令与基线 commit。§5 的 Epic 目标状态使用 `target_semantics`，§3 的残留计数使用 `historical_baseline`，两者不得混行断言 | Architect | 本计划锁定 | 口径漂移（develop 前进导致计数变化）→ 重跑脚本并更新报告 §3，禁止沿用旧数 |
| D6 | Epic「5 条目标」= 正文目标 1–4 + 约束「每阶段可独立回滚 / 删列前保留 `tenant_id_deprecated`」，逐条核销状态 ∈ `met/partial/pending` | Architect | 本计划锁定 | 若 Owner 定义不同拆分 → 回 Architect 调整 §5 行 |
| D7 | 本单**不**把 P4 剩余 41 表的实施、文档/前端逐表清理、结构件同步纳入矩阵或 Files；这些不在本单实现面内，承接单 `#2717` | Architect | 本计划锁定 | 若要求本单承担逐表清理 → 回 Architect（会把收尾单变成 41 表实施单，重现 `#2256` 空转） |

## Out of Scope

- 41 张表的 `ALTER TABLE` / `RENAME COLUMN` / `DROP COLUMN` / 索引与约束变更及对应迁移文件（承接 `#2717`，B2→B5 分批）；
- `backend/**` 业务代码、模型 gorm/json tag、测试夹具的 `tenant_id` 收敛（随对应批次同批，承接 `#2717`）；
- `docs/spec/api/api.md`、`docs/spec/database/database.md`、`docs/spec/ui/ui.md`、`docs/cases/**`、`docs/topics/**` 的逐表列口径改写（承接 `#2717`，与列状态同批）；
- `frontend-pc/src`、`frontend-mobile/src` 的 25 行 payload/分组字段读取收敛（承接 `#2717`）；
- `AGENTS.md`、`docs/ops/account-lifecycle.md` 结构件同步（承接 `#2717`）；
- `bak_2211_*` 的 DROP 迁移与执行（承接 `#2718`，需 Owner 书面授权 + 运维回执）；
- pre / prod 环境的只读回执与 live replay（承接 `#2664`）；
- 权威迁移记录的回写：`docs/ops/tenant-id-audit.md`、`docs/ops/tenant-id-p4-inventory.md`、`docs/ops/tenant-id-p4-adjudication.md`、`docs/ops/tenant-id-backfill-p2.md`、`docs/ops/tenant-payload-audit-2262.md`（保留原口径，报告只做索引与计数）；
- `docs/archive/**`、`docs/evidence/**` 历史记录的改写；
- Epic `#2245` 的最终关闭（父任务验收分支，不在本单）。

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 修后报告 §1 + `docs/ops/tenant-id-p4-tables.txt`（53 行）+ 迁移 `20261128002` 的 `batch1 text[]`（12 表） | `bash scripts/verify-2257.sh r1`（解析三处输入做集合比对与计数闭合） | `docs/evidence/2257/R1-report-closure.txt` |
| R2 | 修后报告 §3 + 现场 `grep` / `tenant-id-refscan.sh` 重算的 13 个 bucket | `bash scripts/verify-2257.sh r2` | `docs/evidence/2257/R2-residual-registry.txt` |
| R3 | 修后报告 §1 的 41 行 + `docs/ops/tenant-id-p4-adjudication.md` §2 的 41 行 | `bash scripts/verify-2257.sh r3` | `docs/evidence/2257/R3-batch-consistency.txt` |
| R4 | `docs/ops/tenant-id-audit.md` §A5（18 行 / 38 测试）+ 修后报告 §2 | `bash scripts/verify-2257.sh r4` | `docs/evidence/2257/R4-iso-coverage.txt` |
| R5 | 从 §A5 解析出的 38 个测试名；scratch PG `127.0.0.1:15433`、库 `tuneloop_test_local` | `bash scripts/verify-2257.sh r5`（内部 `cd backend && go test ./handlers/... ./database/... -run '<解析出的正则>' -count=1`） | `docs/evidence/2257/R5-iso-tests.txt` |
| R6 | 一次性 PostgreSQL + 随机 scratch schema；迁移 `20261128002` up/down 各一次、再 up 一次 | `bash scripts/verify-2257.sh r6` | `docs/evidence/2257/R6-migration-replay.txt` |
| R7 | 修后清洁树 vs `BASE_REF=origin/develop`（`git diff --name-only` + DDL 关键字扫描） | `bash scripts/verify-2257.sh r7` | `docs/evidence/2257/R7-readonly-boundary.txt` |

### Assertions

- R1：`REPORT_ROWS=53`、`UNIVERSE_MATCH=1`、`DONE_BATCH1=12`、`PENDING_B2_B5=41`、`SUM_OK=1`、`RETIRED_STATE_MATCH=12`、`OWNERLESS=0`、`EXIT=0`。
  - 负例：漏写一行（`REPORT_ROWS=52`）或写入 universe 之外的表（`UNIVERSE_MATCH=0`）→ FAIL；把批 1 的 12 张表状态写成 `tenant_id`（`RETIRED_STATE_MATCH<12`）→ FAIL。
- R2：`REGISTRY_MATCH=1`、`UNMAPPED_FILES=0`、`FALSE_MET=0`、`BACKEND_SNAKE_LINES>=1`、`EXIT=0`。
  - 负例：把 backend 残留口径写成旧基线 `576`（现场为 602）→ `REGISTRY_MATCH=0`；在 `BACKEND_SNAKE_LINES>0` 时把 §5 的删列目标写成 `met` → `FALSE_MET=1`。**这是本计划的反掩盖对照断言**：残留必须被登记，不得用口径变更冒充清零。
- R3：`ADJ_ROWS=41`、`BATCH_MATCH=41`、`BATCH_MISMATCH=0`、`OWNER_DECISION_ROWS=4`、`EXIT=0`。
  - 负例：把 `site_members` 的批次写成 `B2`（裁定为 `owner-decision`/B5）→ `BATCH_MISMATCH=1`；只抄 40 行 → `ADJ_ROWS=40` → FAIL。
- R4：`ISO_ROWS=18`、`ISO_TESTS=38`、`ISO_TESTS_RESOLVED=38`、`ISO_REPORTED=18`、`ISO_MISSING=0`、`EXIT=0`。
  - 负例：报告 §2 只登记 17 条 ISO → `ISO_REPORTED=17`；测试名拼错 → `ISO_TESTS_RESOLVED=37` → FAIL。
- R5：`ISO_TEST_RUN=38`、`ISO_TEST_PASS=38`、`ISO_TEST_FAIL=0`、`EXIT=0`；证据内保留逐测试 `--- PASS: TestX` 行。
  - 负例：任一测试 FAIL / panic → `ISO_TEST_FAIL>=1` → FAIL；用 `-run '^$'` 冒烟冒充（`ISO_TEST_RUN=0`）→ FAIL。
- R6：`REPLAY_TABLES_RENAMED=12`、`REPLAY_UP_DOWN_UP_OK=1`、`REPLAY_CONTRADICTIONS=0`、`EXIT=0`；证据内逐表输出 `table|tenant_id|tenant_id_deprecated`。
  - 负例：down 未把列名改回（`REPLAY_UP_DOWN_UP_OK=0`）→ FAIL；报告 §1 声称某表已 `tenant_id_deprecated` 而 replay 显示仍是 `tenant_id` → `REPLAY_CONTRADICTIONS>0` → FAIL。
- R7：`CHANGED_FILES_ALLOWED=1`、`DDL_HITS=0`、`BACKEND_DIFF_LINES=0`、`EXIT=0`。
  - 负例：顺手新增 `backend/database/migrations/*.up.sql` → `DDL_HITS>0`；改动 `backend/**` → `BACKEND_DIFF_LINES>0` → FAIL。
- 通用 provenance：每个 artifact 首行 `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`，第二行 `# tree=<HEAD>`。

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2257/R1-report-closure.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2257/R2-residual-registry.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2257/R3-batch-consistency.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2257/R4-iso-coverage.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2257/R5-iso-tests.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2257/R6-migration-replay.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2257/R7-readonly-boundary.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2257.sh r1` | `docs/evidence/2257/R1-report-closure.txt` | exit 0；grep `REPORT_ROWS=53`、`UNIVERSE_MATCH=1`、`DONE_BATCH1=12`、`PENDING_B2_B5=41`、`SUM_OK=1`、`RETIRED_STATE_MATCH=12`、`OWNERLESS=0` | PASS | 漏写一行（`REPORT_ROWS=52`）或写入 universe 外表（`UNIVERSE_MATCH=0`）或批 1 表状态写错（`RETIRED_STATE_MATCH<12`）→ FAIL | dev |
| R2 | `bash scripts/verify-2257.sh r2` | `docs/evidence/2257/R2-residual-registry.txt` | exit 0；grep `REGISTRY_MATCH=1`、`UNMAPPED_FILES=0`、`FALSE_MET=0`、`BACKEND_SNAKE_LINES>=1` | PASS | 沿用旧基线 576（现场 602）→ `REGISTRY_MATCH=0`；残留大于 0 却把删列目标标 `met` → `FALSE_MET=1` → FAIL | dev |
| R3 | `bash scripts/verify-2257.sh r3` | `docs/evidence/2257/R3-batch-consistency.txt` | exit 0；grep `ADJ_ROWS=41`、`BATCH_MATCH=41`、`BATCH_MISMATCH=0`、`OWNER_DECISION_ROWS=4` | PASS | 批次与 `#2660` §2 不一致（`BATCH_MISMATCH>0`）或只抄 40 行（`ADJ_ROWS=40`）→ FAIL | dev |
| R4 | `bash scripts/verify-2257.sh r4` | `docs/evidence/2257/R4-iso-coverage.txt` | exit 0；grep `ISO_ROWS=18`、`ISO_TESTS=38`、`ISO_TESTS_RESOLVED=38`、`ISO_REPORTED=18`、`ISO_MISSING=0` | PASS | 报告只登记 17 条（`ISO_REPORTED=17`）或测试名解析失败（`ISO_TESTS_RESOLVED<38`）→ FAIL | dev |
| R5 | `bash scripts/verify-2257.sh r5` | `docs/evidence/2257/R5-iso-tests.txt` | exit 0；grep `ISO_TEST_RUN=38`、`ISO_TEST_PASS=38`、`ISO_TEST_FAIL=0`，且含逐测试 `--- PASS: Test` 行 | PASS | 任一测试 FAIL/panic（`ISO_TEST_FAIL>=1`）或用 `-run '^$'` 冒烟冒充（`ISO_TEST_RUN=0`）→ FAIL | dev |
| R6 | `bash scripts/verify-2257.sh r6` | `docs/evidence/2257/R6-migration-replay.txt` | exit 0；grep `REPLAY_TABLES_RENAMED=12`、`REPLAY_UP_DOWN_UP_OK=1`、`REPLAY_CONTRADICTIONS=0` | PASS | down 未改回列名（`REPLAY_UP_DOWN_UP_OK=0`）或报告声称状态与 replay 矛盾（`REPLAY_CONTRADICTIONS>0`）→ FAIL | dev |
| R7 | `bash scripts/verify-2257.sh r7` | `docs/evidence/2257/R7-readonly-boundary.txt` | exit 0；grep `CHANGED_FILES_ALLOWED=1`、`DDL_HITS=0`、`BACKEND_DIFF_LINES=0` | PASS | 新增迁移文件（`DDL_HITS>0`）或改动 `backend/**`（`BACKEND_DIFF_LINES>0`）→ FAIL | dev |

### Workload

- Size: M
- Basis: 1 个新报告（5 张表 / 53+18+13+3+5 行）+ 1 个确定性校验脚本（r1–r7）+ 7 条证据行 + 1 次一次性 PG 回放；零 DDL 到任何共享/生产库、零 backend 业务代码、零前端代码
- Confidence: high（全部输入为已冻结的 universe / 裁定文档 / 审计 §A5 / 现有迁移；计数可现场重算）

### Files（变更文件清单）

- `docs/ops/tenant-id-migration-report.md`
- `scripts/verify-2257.sh`
- `docs/evidence/2257/plan.md`
- `docs/evidence/2257/R1-report-closure.txt`
- `docs/evidence/2257/R2-residual-registry.txt`
- `docs/evidence/2257/R3-batch-consistency.txt`
- `docs/evidence/2257/R4-iso-coverage.txt`
- `docs/evidence/2257/R5-iso-tests.txt`
- `docs/evidence/2257/R6-migration-replay.txt`
- `docs/evidence/2257/R7-readonly-boundary.txt`
- `docs/evidence/2257/evidence.json`
- `docs/evidence/2257/pre-ready-2257.json`

## Dependencies

- #2256
- #2660

*Model: DeepSeek V4.1 Flash 1017*

