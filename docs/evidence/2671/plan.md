## Accepted Plan — #2671（#2649/#2455 验收缺口：`SyncOrganizations` 在同 tenant 同名纠正场景的负例覆盖）

> **来源**：`acceptance_split` 由 #2649 拆出（fingerprint `dd8cc4500805`）：#2455 已合入的 `TestSyncOrganizations_SiteTenantID`（Rev.7）把第二子用例改名为 `test-site-2`，只覆盖「不冲突的正向纠正」；**同 tenant 同名纠正被 `uq_sites_tenant_name` 拒绝**的负例从未被覆盖。属**验收缺口**（未观察到生产缺陷：Owner #2455 D2 已锁定生产语义「记 conflict、`tenant_id` 不变」），按 AGENTS.md #183 三分法另立本单。
>
> **本单目标**：只补测试与证据，**不改生产代码**。用真实 `up.sql` 建立的唯一索引跑一个「目标 tenant 已有同名行」的纠正场景，断言 `conflicts>=1` 且该行 `tenant_id`/`name` 均不变；并用「删除索引后同一 fixture 会被纠正」的控制组证明该负例确实覆盖了新索引语义（红绿对照在同一 artifact 内）。

## 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| （无） | 本单**不翻转**任何既有断言 | 既有 `TestSyncOrganizations_SiteTenantID`（`CASES_TOTAL=2`、`CORRECTION_CASE_USES_DISTINCT_NAME=1`、`INDEX_PRESENT_IN_TEST=1`）保持原样；本单新增独立用例 `TestSyncOrganizations_SiteNameConflict_2671` | 缺口是「缺用例」而非「旧断言错」，不改动 #2455 已验收的用例 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| 同 tenant 同名纠正被唯一索引拒绝时的负例语义 | `backend/handlers/iam_proxy_test.go`（新增 `TestSyncOrganizations_SiteNameConflict_2671`；被测对象 `SyncOrganizations` 不改） | `IAMProxyHandler.SyncOrganizations`（`POST /api/iam/organizations/sync`，handler 直连 fake IAM） | 本地行 X（`org_id=siteOrgID`、`tenant_id=0000…`、`name=test-site`）待纠正；目标 tenant 已有同名行 Y（`tenant_id=merchantOrgID`、`name=test-site`）；用例内执行真实 `20261123002…up.sql`（索引在位） | 后端 | 同步返回 200/20000；`conflicts>=1`；行 X 按 `id` 断言**仍为** `tenant_id=0000…` 且 `name=test-site`（不被静默改写）；同一 `id` 恰好 1 行。控制组：删除索引后同一 fixture 的 X 被纠正为 `merchantOrgID`（证明负例覆盖的是索引语义而非恒真断言） | R1 |

## Input Truth & Tool Preflight

- **Source of truth**：
  - 唯一约束定义：`backend/database/migrations/20261123002_site_name_unique_2455.up.sql` → `CREATE UNIQUE INDEX IF NOT EXISTS uq_sites_tenant_name ON sites (tenant_id, lower(name)) WHERE deleted_at IS NULL`。
  - 被测生产语义（**不改**）：`backend/handlers/iam_proxy.go:784-800` —— `First(org_id)` 命中已存在 site 后 `Updates({name, tenant_id})`；失败时 `log.Printf` + `conflicts++` 且**不**改写该行。
  - 响应字段：`data.conflicts`（`iam_proxy.go:867-875`），可用作机器断言。
  - 复用而非复制：#2455 已在**同包**提供 `applySiteNameIndex2455(t, db)` / `dropSiteNameIndex2455(t, db)` / `siteNameIndex2455` / `siteNameMigrationUp2455`（`backend/handlers/site_name_unique_2455_test.go`）。本单只复用，禁止另写「建索引/读迁移」的第二套实现。
- **差异核对**：
  - `origin/develop:backend/handlers/iam_proxy_test.go` 的 `TestSyncOrganizations_SiteTenantID` 产出 `CASES_TOTAL` / `CASES_FAIL` / `CORRECTION_CASE_USES_DISTINCT_NAME` / `INDEX_PRESENT_IN_TEST` / `CORRECTION_SITE_NAME`，**无**同名冲突子用例 → 缺口成立。
  - `models.Site.DeletedAt` 是普通 `*time.Time`（`backend/models/models.go:491`），GORM 默认作用域**不**过滤软删；因此本用例一律按 `id` 定位被断言的行，不用 `First(org_id)` 取「某一行」。
- **损坏输入拒绝**：
  - 若 `applySiteNameIndex2455` / `siteNameIndex2455` / `siteNameMigrationUp2455` 在同包不存在或语义改变 → **停止并回 Architect**，不得自造等价 fixture 静默绕过。
  - 若 `data.conflicts` 字段被移除或改名 → 停止回 Architect（不得改用日志文本匹配代替响应断言）。
- **工具盲区**：
  - 测试库由 GORM `AutoMigrate` 建表，**不含**迁移原生索引 → 用例内必须显式执行 `up.sql` 并断言 `pg_indexes` 命中，否则是「无索引 schema 下的假绿」（#2455 Bug 1 的成因）。
  - 控制组必须先 `DROP INDEX` 再复用同一 fixture；两段之间不得重建行（会造成 UUID 顺序依赖）。
  - `go test` 必须 `-count=1`；同包用例串行（不 `t.Parallel`），`log` 断言（如需要）用 `log.SetOutput` 捕获后立即恢复。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | 生产代码**零改动**：`iam_proxy.go` 的冲突语义（记 conflict、`tenant_id` 不变）是 #2455 D2 的既定口径，本单只补测试 | Architect | 本计划锁定 | 若审计要求改生产语义 → abort 本合同，另立规格 Issue |
| D2 | 复用 #2455 同包 helper（`applySiteNameIndex2455` / `dropSiteNameIndex2455`），禁止第二套索引/迁移读取实现 | Architect | 本计划锁定 | 阻塞实现 |
| D3 | 断言定位一律按 `id` + 行数（`ASSERT_BY_ID=1`），禁止 `First(org_id)` 取「某一行」（`DeletedAt` 非软删类型，多行时会随机命中） | Architect | 本计划锁定 | 阻塞实现 |
| D4 | 控制组**必须**存在（先有索引 → 拒绝纠正；删索引 → 纠正发生），用于证明负例非恒真；`CONTROL_TENANT_CORRECTED=1` 是期望值（控制组本来就该纠正） | Architect | 本计划锁定 | 若去掉控制组 → 负例可被「断言永不成立」掩盖，拒绝 accept |
| D5 | 证据单归属：artifact 写 `docs/evidence/2671/`；不改 #2455 的 `docs/evidence/2455/*` 与 `plan.md`（#2455 已 done） | Architect | 本计划锁定 | 阻塞实现 |

## Out of Scope

- `backend/handlers/iam_proxy.go` 生产代码任何改动（含「同名时自动改名/跳过」等新规格）。
- #2455 的既有用例 `TestSyncOrganizations_SiteTenantID` 与其 artifact / `plan.md`（已验收，保持原样）。
- #2649 的 R12/R2 合同与 `docs/evidence/2649/*`。
- 前端/UI 与 API 契约文档（无行为变更）。
- 全量 `go test ./...`（由批次 gate 承担；本单只跑定向用例）。

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 测试库 `testfixtures.SetupTestDB`（干净）+ 用例内执行真实 `20261123002…up.sql`（`applySiteNameIndex2455`）并断言 `pg_indexes` 命中；fake IAM：merchant org `merchantOrgID` + 子组织 `siteOrgID`（name `test-site`）；seed 行 X=`(id=XID, tenant=0000…, name=test-site, org_id=siteOrgID)`、行 Y=`(id=YID, tenant=merchantOrgID, name=test-site, org_id=otherOrgID)`；控制组阶段 `dropSiteNameIndex2455` 后重放同一请求 | `IAMProxyHandler.SyncOrganizations`（`POST /api/iam/organizations/sync`） | `docs/evidence/2671/R1-name-conflict.txt` |

### Assertions

- R1：`INDEX_APPLIED=1`、`HTTP=200`、`CODE=20000`、`DUP_DETAIL_CONFLICTS=1`、`DUP_CORRECTION_TENANT_UNCHANGED=1`、`NAME_STABLE=1`、`ASSERT_BY_ID=1`、`ROWS_WITH_ID=1`、`CONTROL_INDEX_ABSENT=1`、`CONTROL_TENANT_CORRECTED=1`。
  - 负例（任一即 FAIL）：`DUP_CORRECTION_TENANT_UNCHANGED=0`（同名纠正被静默放行/改写）；`DUP_DETAIL_CONFLICTS=0`（未记 conflict）；`NAME_STABLE=0`（纠正过程改写了名称）；`ASSERT_BY_ID=0`（断言未按主键定位）；`INDEX_APPLIED=0`（用例不在含索引 schema 上跑）；`CONTROL_TENANT_CORRECTED=0`（控制组未复现旧行为 → 负例可能恒真）。
- 通用 provenance：artifact 首行 `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`；同一 provenance 写入 `docs/evidence/2671/evidence.json`。

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2671/R1-name-conflict.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2671.sh r1` | `docs/evidence/2671/R1-name-conflict.txt` | exit 0；grep `INDEX_APPLIED=1`、`HTTP=200`、`CODE=20000`、`DUP_DETAIL_CONFLICTS=1`、`DUP_CORRECTION_TENANT_UNCHANGED=1`、`NAME_STABLE=1`、`ASSERT_BY_ID=1`、`ROWS_WITH_ID=1`、`CONTROL_INDEX_ABSENT=1`、`CONTROL_TENANT_CORRECTED=1` | PASS | `DUP_CORRECTION_TENANT_UNCHANGED=0` 或 `DUP_DETAIL_CONFLICTS=0` 或 `CONTROL_TENANT_CORRECTED=0` → FAIL | dev |

### Workload

- Size: S
- Basis: 1 个测试文件（新增 1 个用例，复用 #2455 同包 helper）+ 1 个新验证脚本 + 1 条证据行；无生产代码、无迁移、无前端。
- Confidence: high（fixture、helper 与生产语义均已在 `origin/develop` 核对；控制组用同包 `dropSiteNameIndex2455`）

### Files（变更文件清单）

- `backend/handlers/iam_proxy_test.go`
- `scripts/verify-2671.sh`
- `docs/evidence/2671/R1-name-conflict.txt`
- `docs/evidence/2671/evidence.json`
- `docs/evidence/2671/plan.md`
- `docs/evidence/2671/pre-ready-2671.json`

## Dependencies

- #2455

### 依赖与关联说明

- **前置 #2455**：已 `status:done` 并合入 `origin/develop`（`62af39f81`），提供唯一索引迁移与同包 helper（`applySiteNameIndex2455` / `dropSiteNameIndex2455` / `siteNameIndex2455`）→ 依赖已满足。
- **来源 #2649**（`followup:acceptance`，fingerprint `dd8cc4500805`）：#2649 的 R11 已由 Owner 范围裁定移出，其残留负例由本单承接；本单不改 #2649 合同。
- **部署侧**：无（纯测试与证据，无生产行为变更）。

*Model: DeepSeek V4.1 Flash 1017*

