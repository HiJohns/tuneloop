## Accepted Plan — #2643 P4-S2 批 1：12 张零引用表 `tenant_id` 列改名（Rev.2，取代 2026-11-28T17:31 旧计划）

Parent: #2256（P4）。本单是 **rename 阶段**（`tenant_id → tenant_id_deprecated`），不是 drop 阶段：删列 / 删模型字段 / `DROP TABLE` 属父任务终批。

### Rev.2 修订说明（为什么重发）

旧计划的事实基座是 S1 **Rev.4**。S1 已于 2026-11-28 发布 **Rev.5**（`origin/issue-2642@4924964f1`），归属规则整体重写（六序「行内自证」），`sql_refs`/`field_refs` 降为诊断列，门禁唯一口径改为 `gate_refs = identity_refs + test_identity_refs`。因此旧计划的批 1 清单（13 表）与逐行断言（`sql_refs=0`/`field_refs=0`）**全部失效**（来源：#2643 Escalation Packet，2026-11-28T21:50）。

| 旧计划 | Rev.2 | 依据 |
|---|---|---|
| 13 表（3 `bak_*` + 10） | **12 表（3 `bak_*` + 9）** | S1 Rev.5 inventory §4（机械规则 `class ∈ {backup,redundant,metadata} ∧ gate_refs == 0`） |
| `clients` / `payment_sessions` 在批 1 | **移出 → §5 `anchor-candidate`**（`identity_refs=1` raw SQL 活引用） | 同上；`docs/evidence/2642/R6-rawsql-attribution.txt` |
| `order_payment_allocations` 在批 1 | **移出**（`gate_refs=1`，1 处测试夹具） | 同上 |
| 不含 `maintenance_sessions` / `maintenance_workers` | **移入**（`gate_refs=0`，旧口径因 `test_refs` 非零被误排除） | 同上 |
| 修 `backend/handlers/system.go:28` raw 字面量 | **本单不改**（`clients` 已不在批 1，其 raw SQL 属后续语义裁定批次） | 见 Out of Scope |
| 事实 #8/#9（扫描器漏检 `clients`、`tenant_id_deprecated` 被子串计入） | **删除**（S1 Rev.5 已修复：`clients` 现为 `identity_refs=1`；deprecated 按词边界剔除） | `docs/evidence/2642/R6-rawsql-attribution.txt`、`R7-deprecated-not-counted.txt` |
| 逐表 `sql_refs=0 ∧ field_refs=0` 放行 | 门禁改为 `gate_refs`：基线 12 表 `gate_refs=0` + 修后逐表 `--require-zero` 仍为 0 | 同上 |

### 事实核对（只读实测，2026-11-28，HEAD `ad6e1a507`；S1 交付物在 `origin/issue-2642`）

| # | 事实 | 依据 |
|---|---|---|
| 1 | S1 交付物已在 `origin/issue-2642`：`docs/ops/tenant-id-p4-inventory.md`（§2 52 行矩阵 + §3 post-snapshot + §4 批 1 输入 12 行 + §4.1 auto-scope-only 9 行 + §5 anchor 24 行）、`docs/ops/tenant-id-p4-tables.txt`（53 行 live universe）、`scripts/tenant-id-refscan.sh`、`docs/evidence/2642/R1-inventory.tsv`；**尚未合入 `origin/develop`** | `git show origin/issue-2642:...`（三份文件均存在，TSV 78 行含 12 个 `#` 汇总 token） |
| 2 | 批 1 规则是机械的：`class ∈ {backup, redundant, metadata} ∧ gate_refs == 0`，实测 **12 表**（`BATCH1=3 backup + 4 metadata + 5 redundant`）；与 §5 的 24 张 `anchor-candidate` **零交集** | inventory §4 / TSV `# CLASS_*` token |
| 3 | `gate_refs` 为唯一门禁列；`sql_refs`/`field_refs` 是诊断列，不参与 class 与放行 | inventory §1.5 |
| 4 | 9 张 rename 表在 Go 侧零显式引用；`bak_2211_*` 无模型（`source=backup-only`） | TSV：12 行 `identity_refs=0`、`gate_refs=0`、`test_identity_refs=0` |
| 5 | 9 张 rename 表全部 `plumbing_dep=auto-scope`：`addTenantScope`（`backend/database/db.go:103`）对任何含 `TenantID` 的模型注入列名**硬编码** `"tenant_id"`（`:118-120`）；另有 2 个零调用辅助函数 `WithTenantScope`/`WithTenantContext`（`db.go:878/886`）同样硬编码 | `grep -n 'tenant_id' backend/database/db.go`；`grep -rn 'WithTenantScope\|WithTenantContext' --include=*.go .` → 仅 `tmp/` 快照命中，真实代码 0 调用 |
| 6 | 9 张 rename 表的模型全部已在 `modelsToValidate`（启动校验强制表存在）→ dev/pre/prod 任一经由 bootstrap 启动的环境都必须已有这 9 张表 | `backend/database/db.go:640-712` |
| 7 | `validateModelColumns` 支持 `column:` tag 覆盖（用于 gorm tag 改名），且**表缺失即 FATAL**；`verifyArtifacts` 只在 `schema_migrations.version ≥ a.Version` 时断言存在 | `db.go:554-625`、`db.go:496-520` |
| 8 | `bak_2211_*` 是 **pre-only**（prod 49 表无 `bak_`）；若为它们登记工件断言，dev/prod 会在 `version ≥ 20261128002` 后启动 FATAL | TSV `env=pre-only` + `verifyArtifacts` 短路语义（事实 7） |
| 9 | 测试模板真实构建序是 **迁移链整链重放 → `AutoMigrateMissingTables`（只建缺表）**：新 gorm tag 不会与历史迁移的 `CREATE TABLE ... tenant_id` 冲突，历史迁移仍按 `tenant_id` 执行 | `backend/handlers/testfixtures/template.go:270-295`、`:252-268` |
| 10 | 最新迁移版本 `20261128001` → 本单取 `20261128002` | `ls backend/database/migrations` |
| 11 | 4 张 rename 表带列 `DEFAULT`（`inventory_transfers`/`maintenance_tickets`/`ownership_certificates`/`site_images` = zero-uuid），9 张各有 1 个 `tenant_id` 索引；`RENAME COLUMN` 保留 DEFAULT/NOT NULL/索引/FK（索引名不变） | TSV `db_default`/`index_names` 列 |
| 12 | 演练载体与既有先例：`backend/database/settlement_model_2360_test.go` 用 `CREATE SCHEMA` + DSN `search_path` + `CREATE TABLE s.t (LIKE ...)` 做单迁移 up/down/up；并登记了「`information_schema` 是跨 schema 全局视图，必须带 schema 过滤」的实测教训 | `settlement_model_2360_test.go:88-120,150-160` |
| 13 | 本机 `127.0.0.1:15433`（`tuneloop-test-pg-15433`，`tuneloop_user`/`trust`）可用于演练；`tuneloop` 库含 9 张 rename 表（`bak_*` 需夹具合成） | 沿用旧计划事实 13 的实测结论（`docker ps` + `information_schema`）；Rev.2 演练只用随机 scratch schema，不碰 public |
| 14 | 仓库内存在被跟踪的历史垃圾文件 `backend/models/models.go.orig`（含旧 `tenant_id` tag，未参与编译、不在 `*.go` 扫描范围） | `git ls-files backend/models/models.go.orig`（develop 上已存在，非本单引入） |

### 批 1 清单（逐表抄录 S1 Rev.5 inventory §4，禁止按表名手写或扩充）

| # | table | class | env | identity_refs | gate_refs | plumbing_dep | db_default | 本单处置 | 迁移 |
|---|---|---|---:|---:|---:|---|---|---|---|
| 1 | `bak_2211_order_payment_records` | backup | pre-only | 0 | 0 | none | none | rename 列（无模型/无工件；表 DROP 移至终批，见 D2） | 20261128002 |
| 2 | `bak_2211_points_transactions` | backup | pre-only | 0 | 0 | none | none | 同上 | 20261128002 |
| 3 | `bak_2211_users` | backup | pre-only | 0 | 0 | none | none | 同上 | 20261128002 |
| 4 | `brand_configs` | metadata | pre | 0 | 0 | auto-scope | none | rename + gorm tag + 工件 | 20261128002 |
| 5 | `instrument_photo_specs` | metadata | pre | 0 | 0 | auto-scope | none | 同上 | 20261128002 |
| 6 | `inventory_transfers` | redundant | pre | 0 | 0 | auto-scope | zero-uuid | 同上 | 20261128002 |
| 7 | `maintenance_session_records` | metadata | pre | 0 | 0 | auto-scope | none | 同上 | 20261128002 |
| 8 | `maintenance_sessions` | redundant | pre | 0 | 0 | auto-scope | none | 同上 | 20261128002 |
| 9 | `maintenance_tickets` | redundant | pre | 0 | 0 | auto-scope | zero-uuid | 同上 | 20261128002 |
| 10 | `maintenance_workers` | redundant | pre | 0 | 0 | auto-scope | none | 同上 | 20261128002 |
| 11 | `ownership_certificates` | redundant | pre | 0 | 0 | auto-scope | zero-uuid | 同上 | 20261128002 |
| 12 | `site_images` | metadata | pre | 0 | 0 | auto-scope | zero-uuid | 同上 | 20261128002 |

合计 `BATCH1_TABLES=12` / `BATCH1_RENAME=9` / `BATCH1_BACKUP=3` / `BATCH1_CLASS_METADATA=4` / `BATCH1_CLASS_REDUNDANT=5` / `BATCH1_ARTIFACT_ROWS=9` / `BATCH1_DEFAULT_PRESERVE=4`。

### 变更点

**1. 迁移（up/down 成对，幂等、环境容错、漂移 fail-fast）**
`backend/database/migrations/20261128002_tenant_id_p4_batch1.{up,down}.sql`

- 单条 `DO $$ … $$` 循环 12 张表（表名内联常量数组，不查目录），逐表三态判定（`table_schema = current_schema()` + `information_schema.columns`）：
  - 表不存在 → `RAISE NOTICE 'SKIPPED_TABLE_MISSING: <t>'` 并继续（dev/prod 无 `bak_2211_*`）；
  - 有 `tenant_id` 且无 `tenant_id_deprecated` → `ALTER TABLE %I RENAME COLUMN tenant_id TO tenant_id_deprecated`（保留 DEFAULT/NOT NULL/索引/FK，索引名不改）；
  - 两列并存 → `RAISE EXCEPTION 'SCHEMA_DRIFT: <t>'`（禁止猜）；
  - 表存在但两列都不存在 → `RAISE NOTICE 'SKIPPED_COLUMN_ABSENT: <t>'` 并继续（已改名或历史形态）。
- down 为对称反向（`deprecated → tenant_id`），同样三态与漂移异常；down 后旧包可直接启动。
- **回滚载体**：发布包内同时含 up/down；回退旧包前先对新包执行 down（旧 binary 期望 `tenant_id`），发布快照保留至观察期结束。pre/prod 的 DDL 由发布 bootstrap 执行（本单不执行，见 D8）。

**2. 模型 gorm tag（9 表，Go 字段名不变）**
`backend/models/models.go` 的 9 个 struct（`BrandConfig`、`InstrumentPhotoSpec`、`InventoryTransfer`、`MaintenanceSessionRecord`、`MaintenanceSession`、`MaintenanceTicket`、`MaintenanceWorker`、`OwnershipCertificate`、`SiteImage`）：`TenantID` 字段 tag **追加** `column:tenant_id_deprecated`，保留 `type:uuid` / `index` / `not null` / `json:"tenant_id"`（API 契约不变，见 D7）。Go 字段名 `TenantID` 不变 → 测试夹具（`models.X{TenantID: …}`）零改动。

**3. 租户作用域列名派生（消除硬编码 landmine，§4.1 的 rename 期替代方案）**
`backend/database/db.go`：
- `addTenantScope`（`:103-125`）改为 `Name: field.DBName`（由 gorm tag 决定）——单一列名来源，改名列上的自动作用域继续命中新列；
- 删除零调用的 `WithTenantScope` / `WithTenantContext`（`grep` 全仓 0 调用，硬编码列名）；
- `TenantIDKey contextKey = "tenant_id"` **保持不变**（上下文键，非 DB 列，见 D7）。

**4. 工件登记（数据驱动，9 行）**
`defaultMigrationArtifacts` 追加 `20261128002` 的 **9 条**列断言（`{20261128002, "<rename 表>", "tenant_id_deprecated", "tenant_id P4 批 1 改名（#2643）"}`），以「表名列表 + 单一循环」生成，避免 9 条近似字面量。`bak_*` **不登记**（pre-only，登记会令 dev/prod 启动 FATAL，见 D4）。

**5. 演练（一次性 scratch schema，不触碰共享库 public）**
`backend/database/tenant_id_p4_batch1_2643_test.go`（沿用 `settlement_model_2360_test.go` 的 scratch schema + `search_path` 先例）：
- fixture：随机 schema `p4b1_<uuid8>`；9 张 rename 表用 `CREATE TABLE <schema>.<t> (LIKE public.<t> INCLUDING ALL)` 复制真实列集/默认值/索引；3 张 `bak_*` 用等价合成 DDL + **1 行合成数据**（不使用真实行，避免 PII 入库）；缺失 `public.<t>` 时 `t.Fatalf`（禁止 skip 出绿证）；
- up → 断言 12 表 `<schema>` 内 `tenant_id_deprecated` 存在 / `tenant_id` 不存在 / 4 张 zero-uuid 表的 `column_default` 仍在 / `bak_*` 行数仍为 1；再跑一次 up（幂等）；
- down → 断言 12 列还原、deprecated 归零、`bak_*` 行数仍 1；再 up → 通过（红绿可逆）；
- **实现约束（D11）**：测试内循环用变量传表名，**禁止**在含 `tenant_id` 字面量的同一行/语句区间出现字面量表名，否则 `--require-zero` 会把测试夹具计入 `gate_refs`，使 R6 失去意义。

### 计划偏差登记（相对 Issue 正文验收项，逐条可核）

| Issue 验收项 | 本计划口径 | 理由 |
|---|---|---|
| `bak_*`：残留行导出证据 CSV（1 行/表）→ `DROP TABLE`，down 按证据重建 | **不 DROP、不导出 PII**；只改名其 `tenant_id` 列，表 DROP 移至终批 | 3 行是唯一副本（活表已无该 id），且 `bak_2211_users` 行含真实手机号/姓名；「导出即可重建」要求把 PII 写入 git 或制造不可逆丢失，二者均不可接受。改名同样达成「该表 `tenant_id` 列处置」，回滚为单条 rename（零数据移动）。Owner 若坚持本批 DROP，需另行授权（D2） |
| 逐表 `scripts/tenant-id-refscan.sh --table <T> --require-zero` 全部 exit 0 | **保留该门禁**，但基线口径改为 `gate_refs`（S1 Rev.5），且测试实现须满足 D11 | 旧计划以 `sql_refs`/`field_refs` 为放行条件已失效；`gate_refs` 是唯一门禁列 |
| 演练库启动日志含 `✓ Database schema validation passed` | 用 `validateModelColumns` + `verifyArtifacts` 直接断言（R4） | 等价断言且不依赖整包 bootstrap；完整 bootstrap 的可观测性属发布回执（Ops follow-up 单） |
| 逐表零引用基线 | 基线取 S1 TSV 的 12 行 `identity_refs=0 ∧ gate_refs=0`，修后逐表 `--require-zero` 复核（R6） | 事实 3 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 批 1 清单与 S1 Rev.5 §4 逐表一致（12 表；class/env/refs/plumbing/默认值/迁移版本） | `scripts/verify-2643.sh`、`docs/ops/tenant-id-p4-inventory.md` | `bash scripts/verify-2643.sh r1` | 修后工作树（纯静态，无 DB） | repo | `RECOMPUTED_TABLES=12`、`INVENTORY_DOC_TABLES=12`、`SCRIPT_EXPECTED_TABLES=12`、`LIST_MATCH=1`、`BATCH1_RENAME=9`、`BATCH1_BACKUP=3`、`BATCH1_CLASS_METADATA=4`、`BATCH1_CLASS_REDUNDANT=5`、`ANCHOR_MIXED=0` | R1 |
| R2 up 迁移把 12 表 `tenant_id` 改名为 `tenant_id_deprecated`（幂等、保留行/DEFAULT） | `backend/database/migrations/20261128002_tenant_id_p4_batch1.up.sql`、`backend/database/tenant_id_p4_batch1_2643_test.go` | `bash scripts/verify-2643.sh r2` | 一次性 scratch schema（`127.0.0.1:15433`），改名前的 12 表形态 | postgres 15 | `UP_RENAMED_TABLES=12`、`UP_DEPRECATED_COLUMNS=12`、`UP_OLD_COLUMNS=0`、`UP_IDEMPOTENT=1`、`UP_BAK_ROWS_PRESERVED=3`、`UP_DEFAULT_PRESERVED=4` | R2 |
| R3 down 回滚等价 + 二次 up | `backend/database/migrations/20261128002_tenant_id_p4_batch1.down.sql` | `bash scripts/verify-2643.sh r3` | 同一 scratch schema，up 之后 | postgres 15 | `DOWN_RESTORED=12`、`DOWN_DEPRECATED_LEFT=0`、`DOWN_BAK_ROWS=3`、`REUP_OK=1` | R3 |
| R4 模型 tag ↔ 列一致 + 工件登记 9 行（bak 不登记）+ 断言通道可触发 | `backend/models/models.go`、`backend/database/db.go` | `bash scripts/verify-2643.sh r4` | 迁移后的 scratch schema | backend | `MODEL_TAG_DEPRECATED=9`、`MODEL_TAG_OLD=0`、`EFFECTIVE_COLUMN_DEPRECATED=9`、`VALIDATE_MODELS_OK=9`、`ARTIFACT_ROWS=9`、`ARTIFACT_BAK_ROWS=0`、`VERIFY_ARTIFACTS_NEG=1` | R4 |
| R5 租户作用域列名派生（改名列上自动作用域仍生效；旧硬编码写法为红例） | `backend/database/db.go`、`backend/database/tenant_id_p4_batch1_2643_test.go` | `bash scripts/verify-2643.sh r5` | 改名列 + 注入租户键的真实查询 | backend | `SCOPE_HELPER_COLUMN=tenant_id_deprecated`、`SCOPE_GREEN_ROWS=1`、`SCOPE_FILTER_ROWS=1`、`SCOPE_OLD_LITERAL_ERR=42703`、`DB_GO_HARDCODED_COLUMN=0`、`ZERO_CALL_HELPERS=0` | R5 |
| R6 `gate_refs` 零引用基线 + 修后逐表 `--require-zero` + 迁移覆盖 12 表 | `scripts/verify-2643.sh` | `bash scripts/verify-2643.sh r6` | 修后工作树 vs `BASE_REF`（默认 `origin/issue-2642`） | repo | `TSV_GATE_REFS_ZERO=12`、`REQUIRE_ZERO_TABLES_OK=12`、`REQUIRE_ZERO_GATE_REFS=0`、`MIGRATION_TABLES=12`、`ADDED_QUOTED_TENANT_LITERAL=0` | R6 |
| R7 构建 + 定向测试 + 编译冒烟 + 越界改动为 0 | `scripts/verify-2643.sh`、`backend/models/models.go` | `bash scripts/verify-2643.sh r7` | 修后工作树（分支 `issue-2643`） | backend | `GO_BUILD_EXIT=0`、`TARGETED_TEST_EXIT=0`、`COMPILE_SWEEP_EXIT=0`、`DIFF_FILES_OUTSIDE_SCOPE=0` | R7 |

## G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | S1 Rev.5 inventory §4（12 行）+ 2642 TSV 的 12 表行 + 计划「批 1 清单」 | `bash scripts/verify-2643.sh r1`（解析 inventory 文档 + TSV + 脚本内 `EXPECTED_BATCH1`，纯静态） | `docs/evidence/2643/R1-batch1-list.txt` | 三个来源表名集合逐字相等；12 行 class ∈ {backup,metadata,redundant} 且计数 3/4/5；env ∈ {pre, pre-only}；3 张 `bak_*` class=backup 且 env=pre-only；9 张 rename 表 `plumbing_dep=auto-scope`；4 张 `db_default=zero-uuid` | 清单少/多一表；出现 §5 的 `clients`/`payment_sessions`/`system_settings`/`order_payment_allocations`；class 自由文本；`bak_*` 被标为非 backup → FAIL |
| R2 | scratch schema：9 张 `LIKE public.<t> INCLUDING ALL` + 3 张合成 `bak_*`（各 1 行合成数据） | `bash scripts/verify-2643.sh r2`（Go 测试，`127.0.0.1:15433`） | `docs/evidence/2643/R2-migration-up.txt` | 12 表在 `<schema>` 内 `tenant_id_deprecated` 存在、`tenant_id` 不存在；4 张 zero-uuid 表 `column_default` 保留；`bak_*` 行数 1；第二次 up 幂等；无 `42703`/`FATAL` | 任一表仍留 `tenant_id`；DEFAULT 丢失；`bak_*` 行数变化；二次 up 报错；表缺失却静默跳过（应 NOTICE 且计入 SKIPPED） → FAIL |
| R3 | 同 R2（up 之后） | `bash scripts/verify-2643.sh r3` | `docs/evidence/2643/R3-migration-down.txt` | down 后 12 表 `tenant_id` 回归、`tenant_id_deprecated` 为 0；`bak_*` 行数仍 1；再 up 通过 | down 后仍残留 deprecated 列；行数变化；再 up 失败（不可逆） → FAIL |
| R4 | 迁移后的 scratch schema + 9 个模型 struct + `defaultMigrationArtifacts` | `bash scripts/verify-2643.sh r4` | `docs/evidence/2643/R4-startup-validation.txt` | 9 个 `TenantID` tag 含 `column:tenant_id_deprecated`；gorm `LookUpField("TenantID").DBName == tenant_id_deprecated` 且该列在 `<schema>` 内存在；`validateModelColumns` 对 9 模型 nil；工件表 9 行（全部 version=20261128002、column=`tenant_id_deprecated`）、`bak_*` 行 0；复制工件切片把列名改错后 `verifyArtifacts` 必须返回错误 | 任一 tag 仍为旧列名；effective 列与 scratch 实际列不一致；工件缺行/多行；登记了 `bak_*`；负例未报错 → FAIL |
| R5 | scratch schema 内 `brand_configs` 副本 + 2 行（租户 T1 / T2，值写 `tenant_id_deprecated`） | `bash scripts/verify-2643.sh r5` | `docs/evidence/2643/R5-tenant-scope.txt` | `addTenantScope` 注入列名 = `tenant_id_deprecated`；带租户键查询命中 1 行（T1），证明过滤仍生效；同一连接上 `Where("tenant_id = ?")` 报 42703；静态：`db.go` 无 `Name: "tenant_id"` 字面量、`WithTenantScope`/`WithTenantContext` 计数 0 | helper 仍注入旧列名；带租户键查询 0 行或 2 行（作用域失效）；旧写法不报错（改名未生效）；零调用辅助函数残留 → FAIL |
| R6 | 2642 TSV 的 12 表行 + 本单 `git diff <BASE_REF>`（默认 `origin/issue-2642`，本单堆叠基座）+ 迁移文件 | `bash scripts/verify-2643.sh r6` | `docs/evidence/2643/R6-refscan-gate.txt` | 12 行 `identity_refs=0` 且 `gate_refs=0`；修后逐表 `--table <T> --require-zero` exit 0 且 `REQUIRE_ZERO_GATE_REFS=0`（12/12）；迁移 DDL 覆盖 12 表；非测试 Go 新增行中含引号 `tenant_id` 字面量（非 `_deprecated`）的行数 = 0 | 任一行 refs≠0；某个 rename 表 `--require-zero` 非 0（如测试夹具把表名写成字面量）；迁移漏表；新增活字面量 → FAIL |
| R7 | 修后工作树（分支 `issue-2643`，`BASE_REF` 默认 `origin/issue-2642`） | `bash scripts/verify-2643.sh r7`（`go build` 经 `heavy-run.sh` 取锁） | `docs/evidence/2643/R7-build.txt` | `cd backend && go build ./...` exit 0；`cd backend && go test ./database -run '2643|P4Batch1' -count=1` exit 0；`cd backend && go test ./... -run '^$' -timeout 20m` exit 0；`git diff --name-only <BASE_REF>` 中不属于 `### Files` 实现/文档清单的路径数 = 0（`docs/evidence/**` 除外） | 构建失败；定向测试失败；编译冒烟失败；改动越界（含 `frontend-*`、`AGENTS.md`、`backend/handlers/system.go`） → FAIL |

## Input Truth & Tool Preflight

- **唯一输入（按优先级）**：① S1 Rev.5 `docs/ops/tenant-id-p4-inventory.md` §4（12 表「可立即处置」清单，本单逐表抄录，不按表名手写、不扩充）+ §2/§3（class/env 来源）+ §4.1（auto-scope-only 9 表）+ §5（24 张 anchor，本单禁入）；② `docs/evidence/2642/R1-inventory.tsv`（逐表 `identity_refs`/`gate_refs`/`test_identity_refs`/`plumbing_dep`/`db_default`/`index_names`，机器数据）；③ `docs/ops/tenant-id-p4-tables.txt`（53 行 live universe）；④ `backend/models/*.go` 的现行 gorm tag + `backend/database/db.go` 的 `validateModelColumns`/`defaultMigrationArtifacts`/`addTenantScope`。
- **差异核对（冲突即停，不猜）**：
  - TSV 机械化重算的批 1 集合（`class ∈ {backup,redundant,metadata} ∧ gate_refs == 0`）≠ §4 的 12 行 → **停止，回报 Architect/父任务重新划批**（Issue 前置 2）；
  - 任一批 1 表出现在 §5 → 类目冲突 → 停止；
  - 9 张 rename 表在演练库里缺 `public.<t>` → **显式失败**（禁止 skip 后出绿证）；
  - `models.go` 中 9 个 `TenantID` tag 与计划表集合不一致 → 停止（禁止顺手改别的表）。
- **损坏输入拒绝**：drill fixture 归一化后仍同时存在 `tenant_id` 与 `tenant_id_deprecated` → `t.Fatalf`（不当绿）；迁移遇到同库两列并存 → `RAISE EXCEPTION`；`--require-zero`/`--assert-no-live-literal` 返回 2（输入损坏）→ 视为基础设施错误，不得降级为 WARN。
- **工具预检（dry-run/report 义务）**：`scripts/verify-2643.sh --dry-run` 先打印将执行的 SQL/命令与目标 DSN（不执行 DDL）；`r1`/`r6` 为纯静态，可先在未建库环境跑通。扫描器语义差异（`sql_refs`/`field_refs` 仅诊断）写入脚本注释与 Core Update，不静默。
- **已知盲区（登记，不静默）**：动态拼列名（`fmt.Sprintf`）、反射 `LookUpField`、JSON tag、DB 侧 DEFAULT/触发器/视图、其他仓库、非模型 tenant 载体（`testutil.TestActor`）、auto-scope 隐式消费（`db.go:103-125`）。另有仓库既有文件 `backend/models/models.go.orig`（被跟踪、含旧 tag、不参与编译）：静态断言一律限定 `backend/models/*.go`，不得把 `.orig` 计入 `MODEL_TAG_OLD`。
- **跨 schema 陷阱（实测先例）**：`information_schema` 是跨 schema 全局视图（`settlement_model_2360_test.go` 已登记该教训）→ R2/R3/R4/R5 的所有列/表/默认值断言**必须带 `table_schema = <scratch>`**；`validateModelColumns`/`verifyArtifacts` 本身不含 schema 过滤，因此 R4 的**主证据**是 schema 限定的 `EFFECTIVE_COLUMN_DEPRECATED` 与 `ARTIFACT_*` 断言，`VALIDATE_MODELS_OK`/`VERIFY_ARTIFACTS_NEG` 只作为「启动路径同样通过 + 断言通道可触发」的补充。
- **演练环境（严格，不 skip）**：`scripts/verify-2643.sh` 固定导出 `POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_DB=tuneloop TENANT_ID_DRILL_STRICT=1`；Go 测试在该开关下**连不上库即 `t.Fatalf`**（禁止 `t.Skip`），并在 simple protocol 下执行整份迁移文件（沿用 #2360 口径）。
- **手工步骤**：无。演练固定 `127.0.0.1:15433`，不连 pre/prod，不修改共享库定义（AGENTS 红线：DB 定义变更需 Owner 授权）。
- **全量回归归属**：本单作为子任务只跑定向测试 + 编译冒烟（`go test ./... -run '^$' -timeout 20m`）；全量 `go test ./...` 由批次/父任务 gate 承担（#2651 吞吐规则），不在本单重复。测试模板会因 `model_hash` 变化自动重建（`template.go:200-215`）并在克隆库中重放含本单迁移的整链，故批次 gate 会真实覆盖改名后的 schema。
- **依赖满足路径**：R1/R6 依赖 S1 产物（#2642，`status:ready`）；`origin/develop` 尚未含 #2642 交付物 → worktree 以 `--base origin/issue-2642` 堆叠，合并顺序 `2642 → develop → 2643`。

## Decision Lock

| # | 决策 | 责任人 | 锁定条件 | 未锁定时处理 |
|---|---|---|---|---|
| D1 | 本单只做 **rename**（`tenant_id → tenant_id_deprecated`），不删列、不删模型字段、不删表 | architect | 本计划 | 实现改为删列/删字段 → 审计 REJECT |
| D2 | `bak_2211_*` **不 DROP**（只改名其 `tenant_id` 列），表 DROP 移至父任务终批 | architect + owner | 本计划；Owner 若坚持本批 DROP，需显式授权「把含 PII 的行写入仓库」或「接受不可逆数据丢弃」并重开计划 | 未获授权时按本计划 rename；实现 DROP → 审计 REJECT |
| D3 | 门禁唯一列是 `gate_refs`：基线 12 表 `gate_refs=0`（S1 TSV）+ 修后逐表 `--require-zero` 仍为 0；`sql_refs`/`field_refs` 仅诊断 | architect | 本计划 | 用 `sql_refs=0` 当放行 → 计划缺陷，回 Architect |
| D4 | 工件断言只登记 9 张 rename 表；`bak_*` 不登记（pre-only，登记会令 dev/prod 启动 FATAL） | dev | 实现时 | 登记 `bak_*` → R4 FAIL |
| D5 | 索引名不重命名；`DEFAULT`/`NOT NULL`/FK 随 `RENAME COLUMN` 自动保留（4 张 zero-uuid 表 DEFAULT 必须仍在） | architect | 本计划 | 重命名索引或重建列 → 审计 REJECT |
| D6 | 租户作用域列名改为 schema 派生（`field.DBName`）；删除零调用 `WithTenantScope`/`WithTenantContext` | architect | 本计划 | 保留硬编码列名 → 改名列上查询 42703（R5 红例） |
| D7 | `json:"tenant_id"` 与 `TenantIDKey contextKey = "tenant_id"` 保持不变（API/上下文契约零变更） | architect | 本计划 | 改 JSON/上下文字段名 → 越界，审计 REJECT |
| D8 | 本单不在 pre/prod 执行任何 DDL/DML；发布 bootstrap 执行，完成判定时按 Step 5.5 建 `waitForConfirm` 运维跟踪单 | ops | 完成判定时 | 在 pre/prod 手跑 → 红线违规 |
| D9 | 不修改共享校验器（`plan-lint.sh`、`pre-ready-check.sh`、`tenant-id-refscan.sh` 等） | architect | 本计划 | 违规 → 审计 REJECT |
| D10 | rename 观察期内 auto-scope **继续写入/过滤 `tenant_id_deprecated`**；「删列前的替代过滤方案」（inventory §4.1 义务）由 **DROP 批次**承担，本单只保证改名后不静默失效 | architect | 本计划 | 本单擅自删列/删字段 → D1 违规 |
| D11 | drill 测试内表名必须经变量传递：**禁止**在含 `tenant_id` 字面量的行/语句区间出现字面量表名 | dev | 实现时 | 违反 → R6 `--require-zero` 非 0（测试夹具污染门禁），修复测试而非放宽门禁 |

## Out of Scope

- 24 张 `anchor-candidate` 表的语义裁定与处置（含 `clients` / `payment_sessions` / `system_settings` 三张 raw SQL 活引用表；其 raw 字面量修复属后续语义裁定批次，本单**不改** `backend/handlers/system.go`）
- `order_payment_allocations`（`gate_refs=1`，1 处测试夹具）→ 由后续批次按 `gate_refs` 规则重新划分
- 任何 `DROP COLUMN` / 删除模型 `TenantID` 字段 / `DROP TABLE`（含 `bak_*`，属终批；见 D2）
- `docs/spec/*` 与 `AGENTS.md` 数据模型段落同步（父任务 #2256 出口条件统一处理）
- API/前端 JSON 字段改名（`tenant_id` 对外契约不变）
- 本地 dev 库 `tuneloop_debug` 的 schema 修复（`schema_migrations` dirty，属 #2347）
- pre/prod 的实际迁移执行与发布后监控（Ops follow-up 单，见 D8）
- `backend/models/models.go.orig`（被跟踪的历史垃圾文件，非本单引入）的删除 —— 需另立清理 Issue，本单不扩大范围
- beaconiam 仓库扫描与改造

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2643.sh r1 > docs/evidence/2643/R1-batch1-list.txt` | `docs/evidence/2643/R1-batch1-list.txt` | exit 0 且含 `RECOMPUTED_TABLES=12`、`INVENTORY_DOC_TABLES=12`、`SCRIPT_EXPECTED_TABLES=12`、`LIST_MATCH=1`、`BATCH1_RENAME=9`、`BATCH1_BACKUP=3`、`BATCH1_CLASS_METADATA=4`、`BATCH1_CLASS_REDUNDANT=5`、`ANCHOR_MIXED=0` | 九项 token 全为期望值 | 表数≠12；三源集合不一致；class 越界；§5 表混入 → FAIL | dev |
| R2 | `bash scripts/verify-2643.sh r2 > docs/evidence/2643/R2-migration-up.txt` | `docs/evidence/2643/R2-migration-up.txt` | exit 0 且含 `UP_RENAMED_TABLES=12`、`UP_DEPRECATED_COLUMNS=12`、`UP_OLD_COLUMNS=0`、`UP_IDEMPOTENT=1`、`UP_BAK_ROWS_PRESERVED=3`、`UP_DEFAULT_PRESERVED=4` | 六项全为期望值 | 残留旧列；幂等失败；DEFAULT 丢失；`bak_*` 行数变化 → FAIL | dev |
| R3 | `bash scripts/verify-2643.sh r3 > docs/evidence/2643/R3-migration-down.txt` | `docs/evidence/2643/R3-migration-down.txt` | exit 0 且含 `DOWN_RESTORED=12`、`DOWN_DEPRECATED_LEFT=0`、`DOWN_BAK_ROWS=3`、`REUP_OK=1` | 四项全为期望值 | down 不可逆；残留 deprecated 列；二次 up 失败 → FAIL | dev |
| R4 | `bash scripts/verify-2643.sh r4 > docs/evidence/2643/R4-startup-validation.txt` | `docs/evidence/2643/R4-startup-validation.txt` | exit 0 且含 `MODEL_TAG_DEPRECATED=9`、`MODEL_TAG_OLD=0`、`EFFECTIVE_COLUMN_DEPRECATED=9`、`VALIDATE_MODELS_OK=9`、`ARTIFACT_ROWS=9`、`ARTIFACT_BAK_ROWS=0`、`VERIFY_ARTIFACTS_NEG=1` | 七项全为期望值 | tag 仍旧；effective 列不匹配；工件缺行；登记 `bak_*`；负例未报错 → FAIL | dev |
| R5 | `bash scripts/verify-2643.sh r5 > docs/evidence/2643/R5-tenant-scope.txt` | `docs/evidence/2643/R5-tenant-scope.txt` | exit 0 且含 `SCOPE_HELPER_COLUMN=tenant_id_deprecated`、`SCOPE_GREEN_ROWS=1`、`SCOPE_FILTER_ROWS=1`、`SCOPE_OLD_LITERAL_ERR=42703`、`DB_GO_HARDCODED_COLUMN=0`、`ZERO_CALL_HELPERS=0` | 六项全为期望值 | helper 返回旧列名；作用域失效；旧写法不报错；辅助函数残留 → FAIL | dev |
| R6 | `bash scripts/verify-2643.sh r6 > docs/evidence/2643/R6-refscan-gate.txt` | `docs/evidence/2643/R6-refscan-gate.txt` | exit 0 且含 `TSV_GATE_REFS_ZERO=12`、`REQUIRE_ZERO_TABLES_OK=12`、`REQUIRE_ZERO_GATE_REFS=0`、`MIGRATION_TABLES=12`、`ADDED_QUOTED_TENANT_LITERAL=0` | 五项全为期望值 | 引用非零；逐表门禁非 0；迁移漏表；新增活字面量 → FAIL | dev |
| R7 | `bash scripts/verify-2643.sh r7 > docs/evidence/2643/R7-build.txt` | `docs/evidence/2643/R7-build.txt` | exit 0 且含 `GO_BUILD_EXIT=0`、`TARGETED_TEST_EXIT=0`、`COMPILE_SWEEP_EXIT=0`、`DIFF_FILES_OUTSIDE_SCOPE=0` | 四项全为期望值 | 构建/测试失败；改动越界 → FAIL | dev |

### Artifact Provenance

- 生成器：`scripts/verify-2643.sh`（`r1`–`r7`）；重命令（`cd backend && go build ./...` / 定向 `go test` / 编译冒烟 `go test ./... -run '^$' -timeout 20m`）经 `~/.config/opencode/scripts/heavy-run.sh` 取锁执行；DB 演练固定 `127.0.0.1:15433`（随机 scratch schema，结束即 `DROP SCHEMA ... CASCADE`）。
- 每个产物首行必须为 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，次行 `GENERATED_AT_HEAD=<40 位 sha>`；锚点为本单 fix commit（`FIX_COMMIT` 可覆盖），证据必须在 fix commit **之后**生成。
- 逐条清单（全部位于 `docs/evidence/2643/`）：
  - `docs/evidence/2643/R1-batch1-list.txt`
  - `docs/evidence/2643/R2-migration-up.txt`
  - `docs/evidence/2643/R3-migration-down.txt`
  - `docs/evidence/2643/R4-startup-validation.txt`
  - `docs/evidence/2643/R5-tenant-scope.txt`
  - `docs/evidence/2643/R6-refscan-gate.txt`
  - `docs/evidence/2643/R7-build.txt`
  - `docs/evidence/2643/evidence.json`
  - `docs/evidence/2643/pre-ready-2643.json`
  - `docs/evidence/2643/plan.md`（由 `plan-source.sh --fresh` 的 `REFRESH:` 命令从 Accepted Plan 评论生成，保证逐字节一致）
- `evidence.json` 必含键：`schema_version`、`issue`、`build`、`commit`、`dirty`、`plan_sha256`、`environment`、`rows[]`（`id`/`command`/`exit`/`artifacts`/`assert`/`actual`/`expected`/`negative`/`negative_result`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Files（变更文件清单）

- `backend/database/migrations/20261128002_tenant_id_p4_batch1.up.sql`
- `backend/database/migrations/20261128002_tenant_id_p4_batch1.down.sql`
- `backend/database/db.go`
- `backend/database/tenant_id_p4_batch1_2643_test.go`
- `backend/models/models.go`
- `scripts/verify-2643.sh`
- `docs/ops/tenant-id-p4-inventory.md`
- `docs/ops/tenant-id-audit.md`
- `docs/evidence/2643/R1-batch1-list.txt`
- `docs/evidence/2643/R2-migration-up.txt`
- `docs/evidence/2643/R3-migration-down.txt`
- `docs/evidence/2643/R4-startup-validation.txt`
- `docs/evidence/2643/R5-tenant-scope.txt`
- `docs/evidence/2643/R6-refscan-gate.txt`
- `docs/evidence/2643/R7-build.txt`
- `docs/evidence/2643/evidence.json`
- `docs/evidence/2643/pre-ready-2643.json`
- `docs/evidence/2643/plan.md`

### Workload

- Size: L
- Basis: 8 个实现/文档文件（迁移对 2 + `db.go` + 模型 + drill 测试 + 证据生成器 + 2 文档）+ 7 条证据行 + 2 个 DB 断言面（迁移 up/down/up 演练、租户作用域红绿）+ 跨环境表集差异（`bak_*` 仅 pre）
- Confidence: high

### Core Update

| 文档 | 当前状态 → | 修改内容 | 原因 |
|---|---|---|---|
| `docs/ops/tenant-id-audit.md` | §3 表清单「判定（待审）」栏 12 行为 `☐` | 批 1 的 12 行填入 `renamed → tenant_id_deprecated (20261128002)`；`bak_*` 3 行注明「表 drop 移至终批」 | 该表是 P4 审计基线，逐批收敛后由后续批次复用，避免半程口径 |
| `docs/ops/tenant-id-p4-inventory.md` | §4 12 行无处置结论；§4.1 只声明「删列前必须给替代过滤方案」；§8 未登记 `models.go.orig` 与 gate 口径变更 | §4 每行追加「已处置 + 迁移版本 + 实际处置（rename / 表 drop 延后）」；§4.1 增补「rename 期的替代方案 = gorm `column:` tag + `addTenantScope` 改用 `field.DBName`；真正的替代过滤属 DROP 批次义务（D10）」；§8 追加两条盲区：① `backend/models/models.go.orig` 被跟踪且含旧 tag（静态断言须限定 `*.go`）；② `information_schema` 无 schema 过滤（drill 断言必须带 `table_schema`） | inventory 是跨批次单一进度视图；盲区实测反例可防后续批次误判 |

## Dependencies

- #2642

*Model: DeepSeek V4.1 Flash 1017*

