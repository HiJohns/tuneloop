## Accepted Plan — #2642 P4-S1：`tenant_id` 引用/DB 依赖清点 + 逐表机械分类 + 零引用门禁（只读）｜Rev.5

> **Rev.5 说明（回应 18:39 Packet，采纳其 option 1 + 「行号不再作断言」）**
> ① **事实行号修正**：`resources/webhook.go` 上 `system_settings` 的接收变量形态位于 `:109`（`var s models.SystemSetting`）+ `:110`/`:115`（`…First(&s)`）；`:114` 是 merchants 回退分支（`First(&m)`），按 D2 归属 `merchants`，**不可能**归属 `system_settings`。事实核对 #8 与 §5 代码依据、R6（矩阵/G0/合同三处）一并更正。
> ② **R6 命中行改为「内容锚点」判定**（行号只记录、不断言）：`HIT_ANCHORS_MATCHED=3`（三张表各 ≥1 命中行，且该行内容分别含 `Model(&models.Client{})`、`First(&session)`、`First(&s)`），artifact 打印 `R6_LINE_BASE=<sha>` 与逐命中 `file:line`。这样 rebase / 代码移位不会再让 R6 变假（本轮返工的直接根因），同时仍锁住「确实命中生产那行代码」。
> ③ **D2 增补同序内 tie-break**：一行内共存 `&v`（`First/Find/Take/Scan(&v)`）与 `v.Field` 时，`&v` 优先且不与 `v.Field` 竞争 → `webhook.go:114` 归 `merchants`（`&m`）、`:115` 归 `system_settings`（`&s`）；否则 R6 与 D2 仍会互相矛盾。
> ④ **事实核对 #7/#10 更正并补行号基座**：行号以 `origin/develop@633e18ac7` 为准（分支基座 `f11ce2be1` 上测试文件 +1 行、`db.go` −2 行），开工前必须 rebase；`tenant_id` 索引名 = gorm tag **3 个**（`idx_payment_sessions_tenant`/`idx_payment_tenant`/`idx_mm_tenant`）+ 迁移 DDL 提供的其余（001/004/…），Rev.4 的「迁移无 `CREATE INDEX …tenant…`」为误述。
> ⑤ **锁定可推导的确定性 token**：`AUTOSCOPE_TABLES=50`（52 模型 − 2 无表）、`CLASS_METADATA+CLASS_ANCHOR=29`（53 − 3 `bak_` − 21 `has_org_id`）；`CLASS_METADATA`/`CLASS_ANCHOR` 逐个值只记录（预演实测 5/24），不作等值断言（其拆分依赖归属结果，避免再制造一次「计划数字 vs 实现」冲突）。
> **Rev.4 说明（回应 18:14 Escalation Packet + Round 1 审计 4 项次要观察）**
> Rev.3 的 R6 与 D2 互斥已实测确认：`payment_sessions`（`order.go:1784`）与 `system_settings`（`webhook.go:110`）**形态完全对等**（`db.Where("<含 tenant_id 的 SQL>").First(&var)`，`var` 的 `models.X` 类型声明在上一行）。严格「同行自证」→ 两者皆 0，R6 的 `PAYMENT_SESSIONS…>0` 不成立；放宽到「接收变量类型推断」→ 两者皆 ≥1，R6 的 `SYSTEM_SETTINGS…=0` 不成立。
> 本版采纳 Packet **option B**（机械可判、无表名语义白名单），并一次性收敛审计的 4 项次要观察：
> ① 归属规则改为「行内自证 + 语句续行 + 结构体字面量 + 函数内接收变量类型」，**取消固定 ±N 窗口**（窗口既漏计也造引用）；
> ② R6 三项改 `>0`，「假阳性收敛」样本换成 Round 1 实测的窗口外溢（`orders_by_trade_no_2261_test.go` 31–34/38 行被旧规则算成 `payment_sessions`）；
> ③ `--require-zero` 唯一口径 = `gate_refs`（`identity_refs` + 测试侧 `identity_refs`），删除 sql+field+test 三者拼接；
> ④ 双口径行数固定：`INV_SNAPSHOT=52`、`INV_LIVE=53`，文档覆盖断言改为 `DOC_TABLES=52` + `DOC_POST_SNAPSHOT=1` + `DOC_LIVE_TOTAL=53`（消除 Rev.2/Rev.3 的「R2 写 52、备注写 53」冲突）。
> **另修一处会让下游误信的错误推论**：Rev.3 D1 称「删 `TenantID` 字段可编译 ⇒ 该表列可删」，但 `backend/database/db.go:103` 的 `addTenantScope` 对**每个含 `TenantID` 字段的模型**自动注入 `tenant_id = ?`（`db.go:118`）——字段删除能编译、列删除后启动校验也通过，代价是**自动租户作用域静默失效**。本版新增 `plumbing_dep`（`auto-scope` / `none`）列与 §4.1「auto-scope-only」清单，把这一维度变成显式机器输入，并把 D1 改成四要件。

### 事实核对（代码为据，2026-11-28；审计基座 `origin/develop@633e18ac7`，本单分支 `origin/issue-2642@950497398`）

| # | 事实 | 命令 / 位置 |
|---|---|---|
| 1 | 含 `TenantID` 的模型 struct = **52**；其中同时含 `OrgID` = **22**；模型可映射表名 = **52** | 结构体解析 `backend/models/*.go`（非测试） |
| 2 | 三方集合关系：模型表 ∩ P2 快照 = **49**；模型表不在 P2 = `labels`、`confirmation_sessions`（`db.go:732` 注明「no table ever created」）、`order_payment_allocations`（`20261116001_settlement_ledger_2360`，晚于 P2 快照） | `docs/ops/tenant-id-backfill-p2.md` §3 + `backend/models/settlement_ledger.go:42` |
| 3 | 恒等式成立：**52 = 49 + 2 + 1**（`MODEL_TABLE_ROWS` + `MODEL_NO_TABLE` + `MODEL_POST_SNAPSHOT`）；P2 快照 52 = 49 模型表 + 3 `bak_*`（`bak_2211_order_payment_records` / `bak_2211_points_transactions` / `bak_2211_users`） | P2 §3（52 行，实测 `grep -c '^\| `'` = 52） |
| 4 | 表名映射必须用 GORM 命名（snake + inflection），**不能**用朴素 `+s`：`InstrumentMedia` 无 `TableName()` 覆写，GORM 解析为 `instrument_media`（朴素实现会得到 `instrument_medias`）；15 个模型有 `TableName()` 覆写（含 `OrderPaymentAllocation → order_payment_allocations`、`MerchantMember → merchant_members`） | `grep -rn "func .*TableName" backend/models/*.go`；`backend/models/models.go:1237` |
| 5 | **auto-scope 是全表级消费者**：`addTenantScope` 对任何含 `TenantID` 字段的 schema 注入 `tenant_id = ?`；`setTenantIDFromContext` 在 Create/Update 写入 | `backend/database/db.go:76`、`:103`、`:118` |
| 6 | 启动列校验存在但不是「可删证明」：`validateModelColumns`（`db.go:556`）覆盖 `validateDatabaseSchema`（`db.go:726`）的持久化模型清单，`ConfirmationSession`/`Label` 豁免 | `backend/database/db.go:556`、`:726`、`:732` |
| 7 | 旧窗口规则（±3/±5）**既漏计也造引用**：漏 —— `backend/handlers/system.go:28` `db.Model(&models.Client{}).Where("tenant_id = ?", tenantID)` 无引号表名，`clients` 记 0；造 —— `backend/handlers/orders_by_trade_no_2261_test.go` 在基座 `origin/develop@633e18ac7` 上 `:31/:32` = `models.User`、`:33/:34` = `models.Instrument`、`:38` = `testutil.TestActor`，旧规则因 `:35/:36`（`models.PaymentSession`）落在 ±5 窗口内把该表 `test_refs` 计成 7 | 实测复现见 Round 1 审计与 18:14 Packet |
| 8 | 三处必须被新规则归入 `payment_sessions` / `system_settings` / `clients` 的形态（基座 `origin/develop@633e18ac7`）：`order.go:1783 var session models.PaymentSession` + `:1784 …First(&session)`；`services/webhook.go:109 var s models.SystemSetting` + `:110`（`merchantOrgID`）/`:115`（`m.TenantID`）`…First(&s)`（另 `:157/:158`、`:169/:170` 同形态）；`system.go:28` 同行 `Model(&models.Client{})` | `git show origin/develop:backend/handlers/order.go \| sed -n '1783,1785p'`；`git show origin/develop:backend/services/webhook.go \| grep -n 'var s models.SystemSetting'`（实测 `:109/:157/:169`） |
| 8b | **`webhook.go:114` 不是 `system_settings`**：该行是 merchants 回退分支（`:113 var m models.Merchant` + `:114 …First(&m)`，同行另有 `m.TenantID`），按 D2 的「`&v` 优先」归属 `merchants`；Rev.4 把 `:114` 写成 `system_settings` 命中行是事实错误（18:39 Packet 已实测） | `git show origin/develop:backend/services/webhook.go \| sed -n '112,116p'` |
| 9 | `bak_2211_*` 在 `backend/**` Go 中零引用（`grep -rn bak_2211 backend --include=*.go` = 0）→ 稳定的「绿灯」样本；`brand_configs` 在模型文件外无 `tenant_id`/`TenantID` 引用（仅 `db.go:656` 注册）→ 稳定的 `metadata` 样本 | grep 实测 |
| 10 | `tenant_id` 索引名 = gorm tag **3 个**（`idx_payment_sessions_tenant`、`idx_payment_tenant`、`idx_mm_tenant`）+ **迁移 DDL 提供的其余**（`001_initial_schema.up.sql:15 idx_users_tenant`、`004_add_tenant_isolation.up.sql:9/17/25/33/40` 等）；`index_names` 列 = 两者并集 | `git grep -n 'index:' origin/develop -- 'backend/models/*.go' \| grep -i tenant`；`grep -rn 'CREATE INDEX' backend/database/migrations \| grep -i tenant` |
| 11 | **行号基座**：本计划所有 `file:line` 以 `origin/develop@633e18ac7` 为准；本单分支基座 `f11ce2be1` 上测试文件整体 +1 行、`db.go` 比 develop 少 2 行 → 开工前必须 `git rebase origin/develop`；R6 的判定**不用行号**（见 D14），行号只写入 artifact 供人工核对 | `git rev-parse origin/develop`；`git diff --stat f11ce2be1 origin/develop -- backend/handlers/orders_by_trade_no_2261_test.go backend/database/db.go` |

**结论**：本单交付的判定必须同时满足「不漏计活引用」（审计 Bug 1）与「不造引用」（窗口外溢），并且必须把 auto-scope 这一全表级消费者显式化——否则「零字面量 = 可删列」会把静默的租户作用域失效带进 P4。

### 变更点

#### 1. 权威表清单 `docs/ops/tenant-id-p4-tables.txt`（53 行 universe；快照子集 52 行）

格式：`<table>|<source>|<env>`，`source ∈ {model, backup-only}`，`env ∈ {pre, pre-only, post-snapshot}`。

- `env=pre`：P2 快照内、有模型的表（49）；
- `env=pre-only`：P2 快照内的 3 张 `bak_2211_*`（`source=backup-only`，prod 无此表）；
- `env=post-snapshot`：`order_payment_allocations`（1）。

脚本必须交叉校验（任一不满足 → `exit 2`，禁止静默跳过）：

- **行数与集合**：`env ∈ {pre, pre-only}` 的 52 行与 `docs/ops/tenant-id-backfill-p2.md` §3 逐行相等（差集非空 → `exit 2` 并打印差集）；
- **模型恒等式**：`MODEL_STRUCTS = MODEL_TABLE_ROWS + MODEL_NO_TABLE + MODEL_POST_SNAPSHOT`（52 = 49 + 2 + 1），且 2 个无表模型与 1 个 post-snapshot 模型逐条登记（名称 + 依据文件行）；
- **表名映射**：每行表名必须由模型经 GORM 命名（含 inflection）或 `TableName()` 得到，并与迁移 `CREATE TABLE` 名交叉核对；不一致 → `TABLE_MAP_MISMATCH>0` 且 `exit 2`；
- **`bak_*` 全标 `backup-only`**。

#### 2. 扫描器 `scripts/tenant-id-refscan.sh`（只读、无 DB、确定性）

TSV 列（顺序固定）：

```
table  source  model  has_org_id  identity_refs  gate_refs  test_identity_refs  sql_refs  field_refs  plumbing_dep  frontend_refs  doc_refs  db_default  index_names  class  env
```

**归属规则（Rev.4 唯一口径，写入脚本头部注释；禁止表名白名单、禁止固定 ±N 窗口）**

一行计一次归属，按下列**优先级取首个命中**（一行最多归属一张表）：

| 序 | 身份载体 | 判定 |
|---|---|---|
| 1 | 引号表名 | 该行或其**语句区间**内出现 `"<table>"`（精确整名） |
| 2 | `Model` / `Table` | 语句区间内出现 `Model(&models.X{})` / `Model(models.X{})` / `Table("<table>")` |
| 3 | 同行结构体字面量 | 该行出现 `models.X{` |
| 4 | 外层结构体字面量 | 该行位于 brace 匹配的最近 `models.X{ … }` 容器内（覆盖多行字面量，如 `backend/testutil/seed.go:19–25`） |
| 5 | 接收变量类型 | 该行出现 `&v` / `v.` / `v[` / `Model(&v)`，且 `v` 在**同一函数作用域**内被声明或传参为 `models.X`（`var v models.X`、`v := models.X{…}`、参数/接收者 `v *models.X`） |
| 6 | 未归属 | 无以上载体 → 计入 `UNATTRIBUTED_LINES`（诊断，**不得**按邻域猜测归属） |

**语句区间**（仅用于序 1–2）由词法续行确定，不是固定窗口：向上下扩展，当且仅当上一行以 `.` `,` `(` `&&` `||` 或运算符结尾，或下一行以 `.` 开头。

**通道与列口径**

| 列 | 规则 |
|---|---|
| `identity_refs` | 非测试 Go 中，归属（行, 表）去重计数（`tenant_id` 与 `TenantID` 两通道并集）；`class` 与「可立即处置」的**语义**依据 |
| `test_identity_refs` | `*_test.go` 同上规则 |
| `gate_refs` | `identity_refs + test_identity_refs`；`--require-zero` 的**唯一**判定列（测试夹具同样阻塞编译） |
| `sql_refs` / `field_refs` | 同归属结果按通道拆分，**诊断列，不作门禁、不作 class 依据** |
| `plumbing_dep` | `auto-scope`（该表模型含 `TenantID` ⇒ `addTenantScope` 生效）/ `none`（`bak_*`）。`gate_refs == 0 ∧ plumbing_dep == auto-scope` 的表列入 §4.1「auto-scope-only」 |
| `plumbing_refs` | 全局单值（`backend/database/db.go`、`backend/middleware/*`、`backend/models/*` 的机制引用），不归属任何表 |
| 排除 | `backend/models/**` 整目录不计归属（机制层）；`tenant_id_deprecated` 在所有通道按词边界剔除（`(^\|[^A-Za-z0-9_])tenant_id([^A-Za-z0-9_]\|$)` 等价判定） |

分类 `class`（固定四桶；`backup` 优先，其余只看 `identity_refs`）：

| class | 判定 |
|---|---|
| `backup` | `source=backup-only` |
| `redundant` | `has_org_id=true` |
| `metadata` | `has_org_id=false` ∧ `identity_refs == 0` |
| `anchor-candidate` | `has_org_id=false` ∧ `identity_refs > 0` |

模式：

| 模式 | 行为 |
|---|---|
| `--tsv`（默认） | 53 行数据 + `# KEY=VALUE` token 段：`INV_SNAPSHOT`、`INV_PRE_ONLY`、`INV_LIVE`、`POST_SNAPSHOT_TABLES`、`DROPPED_IN_SNAPSHOT`、`MODEL_STRUCTS`、`MODEL_TABLE_ROWS`、`MODEL_NO_TABLE`、`MODEL_POST_SNAPSHOT`、`ORGID_MODEL_ROWS`、`CLASS_BACKUP`、`CLASS_REDUNDANT`、`CLASS_METADATA`、`CLASS_ANCHOR`、`CLASS_SUM_CHECK`、`AUTOSCOPE_TABLES`、`AUTOSCOPE_ONLY_TABLES`、`TABLE_MAP_MISMATCH`、`PLUMBING_REFS`、`UNATTRIBUTED_LINES`、`LIVE_LITERAL_BASE` |
| `--json` | 同上语义的 JSON |
| `--explain <table> [--include-tests]` | 逐条打印归属明细 `file:line:channel:identity`（审计/抽样复核用） |
| `--table <T> --require-zero` | `gate_refs == 0` 才 `exit 0`；否则 `exit 1` 并打印命中行 |
| `--assert-no-live-literal` | 全仓活字面量门禁；allowlist = `tenant_id_deprecated`、`backend/database/migrations/**`、`docs/**`、本组脚本；其余命中 → `exit 1`；打印 `LIVE_LITERAL_BASE` |
| `--check-doc <path>` | 文档覆盖断言（见变更点 3 的 token） |

#### 3. 清单文档 `docs/ops/tenant-id-p4-inventory.md`

保留现有章节骨架（§1 口径 / §2 快照矩阵 / §3 post-snapshot / §4 批处理输入 / §5 语义裁定 / §6 DB 待实测 / §7 口径校验 / §8 盲区 / §9 复跑），按下表更新：

| 章节 | 更新内容 |
|---|---|
| §1.3 | 换成 Rev.4 归属规则（6 序表 + 语句区间定义 + 排除项）；明说「旧 ±3/±5 窗口已废除」及两处实测反例（漏 `clients`、造 `payment_sessions` 7 条） |
| §1.5 | class 只看 `identity_refs`；`gate_refs` 才是门禁；`sql_refs`/`field_refs` 降为诊断 |
| §2 | 52 行矩阵列改为 TSV 全列（含 `identity_refs`/`gate_refs`/`plumbing_dep`），逐行重算 class |
| §3 | 1 行 post-snapshot；合计口径 `DOC_TABLES + DOC_POST_SNAPSHOT = DOC_LIVE_TOTAL` |
| §4 | 改名「批处理输入（排序，不是 DROP 放行）」；规则 = `class ∈ {backup, redundant, metadata} ∧ gate_refs == 0`；**必须**剔除 `clients`、`payment_sessions`、`system_settings`；每行标注 `plumbing_dep` 与处置前置（`auto-scope` 行需先给出替代过滤方案） |
| §4.1（新） | 「auto-scope-only」清单 = `gate_refs == 0 ∧ plumbing_dep == auto-scope`；说明这些表的列只被自动作用域使用，直接删列会让租户过滤静默消失 |
| §5 | `anchor-candidate` 全量；`clients`/`payment_sessions`/`system_settings` 必须有语义候选与代码依据（`system.go:28`、`order.go:1784`、`webhook.go:110`；`:115` 同属 `system_settings`，`:114` 属 `merchants`） |
| §7 | 抽样表 = `brand_configs`（零引用）、`clients`、`payment_sessions`、`system_settings`、`bak_2211_users`；用**独立实现**（不复用扫描器窗口/归属代码）比对；结论必须包含 3 张 raw SQL 表 >0 |
| §8 | 盲区表**新增 3 行**：①无引号表名/raw SQL（含 `Where("tenant_id = ?")` 实测反例 `system.go:28`）；②非模型 tenant 载体（`testutil.TestActor{TenantID:…}`）；③auto-scope（`db.go:103/118`）——并**删除**「删字段可编译 ⇒ 列可删」的等价推论；另补一行「`&v` 优先于 `v.Field`」（`webhook.go:114` 归 `merchants`、`:115` 归 `system_settings`），并登记行号基座 `origin/develop@633e18ac7` |
| §8 | 追加已知缺陷登记：`labels` / `confirmation_sessions` 无表但 handler 有查询（`backend/handlers/label.go:37`、`confirmation_session.go:126`），处置不属 P4（非 tenant 语义），仅登记 |
| §9 | 增补 `--explain` 与 §4.1 复跑命令 |

#### 4. 证据生成器 `scripts/verify-2642.sh`

`r1`–`r8` 子命令；每产物首行 provenance `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`、次行 `GENERATED_AT_HEAD=<sha>`（`FIX_COMMIT` 可覆盖）；`r5` 经 `~/.config/opencode/scripts/heavy-run.sh` 取 host 锁执行 `cd backend && go build ./...`，并断言 `origin/develop..HEAD` 下 `backend/`、`frontend-pc/`、`frontend-mobile/` 改动文件数均为 0。`r6`/`r8` 调 `--explain`/`--require-zero` 并把命中行写入产物；`r7` 用双夹具（活字面量 / deprecated 字面量）分别断言红绿。

### 既有断言影响（按 AGENTS.md「语义变更必须翻转旧断言」逐条登记）

| # | 位置 | 旧断言/旧期望 | 新期望 | 理由 |
|---|---|---|---|---|
| F1 | `scripts/tests/test_tenant_id_refscan.sh`（gate 用例） | `REQUIRE_ZERO_REFS = sql + field + test` 拼接口径 | 单一 `GATE_REFS=0`（`identity_refs + test_identity_refs`） | Rev.3 次要观察 1；口径唯一化 |
| F2 | `docs/evidence/2642/R1-inventory.tsv` token `INV_TABLES` | `INV_TABLES=52` | `INV_SNAPSHOT=52` + `INV_LIVE=53` + `POST_SNAPSHOT_TABLES=1` | 双口径（Rev.2 已采纳，Rev.4 补齐 R2 侧） |
| F3 | `docs/ops/tenant-id-p4-inventory.md` §4 | 含 `clients`、`payment_sessions`（判 `metadata`、「编译器兜底」） | 二者移入 §5 `anchor-candidate`，§4 不再出现 | Round 1 Bug 1 |
| F4 | `docs/ops/tenant-id-p4-inventory.md` §8 | 「删字段可编译 ⇒ 该表列可删」 | 增加 `plumbing_dep=auto-scope` 维度，删除该等价推论 | 事实核对第 5/6 条 |
| F5 | `scripts/tenant-id-refscan.sh` 计数注释/实现 | ±3/±5 窗口归属 | 6 序「行内自证 + 语句续行 + 字面量 + 接收变量」 | 18:14 Packet option B |
| F6 | 下游 `#2643` Accepted Plan（**本单不修改**） | 批 1 = 13 表；`sql_refs=0`/`field_refs=0` 逐行断言；`BATCH1_TABLES=13` | 必须按 Rev.4 的 §4 与 TSV 重新推导（表集合与列口径均已变） | §4 判定口径变更；#2643 恢复时另出 Rev |
| F7 | `plan-lint`/`pre-ready` 等共享校验器 | — | **0 改动**（D9） | 验收规则不得在本单内自改 |
| F8 | R6 的命中行断言（矩阵/G0/合同） | 「命中行含 `system.go:28`、`order.go:1784`、`webhook.go:114`」（行号硬编码，且 `:114` 事实错误） | 改为内容锚点：`HIT_ANCHORS_MATCHED=3`（命中行内容含 `Model(&models.Client{})` / `First(&session)` / `First(&s)`）+ `R6_LINE_BASE` 记录行号基座 | 18:39 Packet：`:114` 属 `merchants`；行号会随 rebase 漂移（D14） |
| F9 | R1 的 `CLASS_METADATA` / `CLASS_ANCHOR` | Rev.4 未定值（预演实测 5/24，未锁定） | 只记录不判等；新增等值断言 `CLASS_METADATA+CLASS_ANCHOR=29`（规则可推导：53 − 3 − 21） | D15：拆分依赖归属结果，锁死会再造一次「计划数字 vs 实现」冲突 |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 53 行 universe 清点（双口径）+ TSV/token | `scripts/tenant-id-refscan.sh`、`docs/ops/tenant-id-p4-tables.txt` | `bash scripts/verify-2642.sh r1` | 修后工作树（只读仓库，无 DB） | repo（无 DB 连接） | 数据行 53；`INV_SNAPSHOT=52`、`INV_PRE_ONLY=3`、`INV_LIVE=53`、`POST_SNAPSHOT_TABLES=1`、`DROPPED_IN_SNAPSHOT=0`、`MODEL_STRUCTS=52`、`MODEL_TABLE_ROWS=49`、`MODEL_NO_TABLE=2`、`MODEL_POST_SNAPSHOT=1`、`ORGID_MODEL_ROWS=21`、`CLASS_BACKUP=3`、`CLASS_REDUNDANT=21`、`CLASS_SUM_CHECK=53`、`AUTOSCOPE_TABLES=50`、`AUTOSCOPE_ONLY_TABLES>=1`、`TABLE_MAP_MISMATCH=0`、`CLASS_METADATA+CLASS_ANCHOR=29`（两者各自只记录）、`PLUMBING_REFS>0`、`UNATTRIBUTED_LINES` 已记录、`LIVE_LITERAL_BASE>0`；每行 `class`/`env`/`plumbing_dep` 属枚举 | R1 |
| R2 文档覆盖 + 两类清单 + auto-scope 段 + 盲区 | `docs/ops/tenant-id-p4-inventory.md` | `bash scripts/verify-2642.sh r2` | 修后工作树 | 文档 | `DOC_TABLES=52`、`DOC_POST_SNAPSHOT=1`、`DOC_LIVE_TOTAL=53`、`DOC_MISSING=0`、`DOC_LISTS=2`、`DOC_CLASS_COVERED=1`、`DOC_DB_BACKLOG=1`、`DOC_AUTOSCOPE_SECTION=1`、`DOC_ACTIONABLE_RAW_SQL_TABLES=0`、`DOC_ANCHOR_RAW_SQL_TABLES=3`、`DOC_PLUMBING_DEP_COVERED=1`、`DOC_BLINDSPOT_RAW_SQL=1` | R2 |
| R3 确定性（两次运行逐字节一致） | `scripts/tenant-id-refscan.sh`、`scripts/tests/test_tenant_id_refscan.sh` | `bash scripts/tests/test_tenant_id_refscan.sh determinism` | 连续两次运行（无输入变化） | repo | `DETERMINISTIC=1`、`DIFF_LINES=0`、`OUTPUT_HAS_TIMESTAMP=0`、`OUTPUT_HAS_ABS_PATH=0` | R3 |
| R4 零引用门禁双夹具红绿 + 活字面量基线 | `scripts/tenant-id-refscan.sh`、`scripts/tests/test_tenant_id_refscan.sh` | `bash scripts/verify-2642.sh r4` | `tmp/refscan-fixture` 活字面量夹具 / deprecated 夹具 / 清理后 | repo（静态） | `GATE_RED_EXIT=1`、`GATE_GREEN_EXIT=0`、`DEPRECATED_EXIT=0`、`LIVE_LITERAL_RED_EXIT=1`、`FIXTURE_CLEANED=1`、`LIVE_LITERAL_BASE=` 与 R1 同值 | R4 |
| R5 构建通过 + 本单只读 | `scripts/verify-2642.sh` | `bash scripts/verify-2642.sh r5` | 修后工作树 vs `origin/develop` | backend / frontend-pc / frontend-mobile | `GO_BUILD_EXIT=0`、`BACKEND_DIFF_FILES=0`、`FRONTEND_DIFF_FILES=0`、`TABLES_FILE_LINES=53` | R5 |
| R6 raw SQL/接收变量归属 + 假阳性收敛（**内容锚点判定**） | `scripts/tenant-id-refscan.sh`、`docs/ops/tenant-id-p4-inventory.md` | `bash scripts/verify-2642.sh r6` | 修后工作树（静态） | repo | `CLIENTS_IDENTITY_REFS>0`（命中行内容含 `Model(&models.Client{})`）、`PAYMENT_SESSIONS_IDENTITY_REFS>0`（含 `First(&session)`）、`SYSTEM_SETTINGS_IDENTITY_REFS>0`（含 `First(&s)`）、`HIT_ANCHORS_MATCHED=3`、`REQUIRE_ZERO_CLIENTS_EXIT=1`、三表 `class=anchor-candidate`、`WINDOW_BLEED_LINES=0`（`orders_by_trade_no_2261_test.go` 中被归属到 `payment_sessions` 的行必须含 `PaymentSession`）、`R6_LINE_BASE` 已打印 | R6 |
| R7 deprecated 不计入任何通道 | `scripts/tenant-id-refscan.sh`、`scripts/tests/test_tenant_id_refscan.sh` | `bash scripts/verify-2642.sh r7` | 仅含 `tenant_id_deprecated` 的夹具 | repo（静态） | `DEPRECATED_EXCLUDED=1`、`DEPRECATED_IN_IDENTITY=0`、`DEPRECATED_REQUIRE_ZERO_EXIT=0` | R7 |
| R8 raw SQL 负例抽样（3 张表） | `scripts/tenant-id-refscan.sh`、`docs/ops/tenant-id-p4-inventory.md` | `bash scripts/verify-2642.sh r8` | `clients`/`payment_sessions`/`system_settings` | repo（静态） | `RAW_SQL_SAMPLES=3`、`RAW_SQL_ALL_EXIT1=1`、`SAMPLE_MISS=0` | R8 |

## Input Truth & Tool Preflight

- **Source of truth（按优先级）**：① `backend/models/*.go`（52 个含 `TenantID` 的 struct：字段级权威）；② `backend/database/migrations/**/*.sql`（`org_id` 列、`DEFAULT`、约束、`CREATE TABLE` 表名）；③ `docs/ops/tenant-id-backfill-p2.md` §1/§3（pre 52 / prod 49 / dev 44 实测）；④ `docs/ops/tenant-id-audit.md` §3（人工基线，仅对照，不作计数来源）。
- **差异核对（必须先跑，冲突即停）**：
  - 快照子集（`env ∈ {pre, pre-only}`）与 P2 §3 逐行相等；差集非空 → `exit 2`；
  - `MODEL_STRUCTS = MODEL_TABLE_ROWS + MODEL_NO_TABLE + MODEL_POST_SNAPSHOT`（52 = 49 + 2 + 1）；2 个无表模型（`Label`、`ConfirmationSession`，依据 `db.go:732`）与 1 个 post-snapshot 模型（`OrderPaymentAllocation`，依据 `settlement_ledger.go:42`）逐条写入 §1.2；
  - `model TenantID+OrgID = 22`，其中无表 1 个 → `ORGID_MODEL_ROWS=21`；与 `tenant-id-audit.md` §3「含 org_id」23 张的差（含 2 张 `bak_`）在 §1.2 逐条说明，不得静默取其一。
- **损坏输入拒绝规则（显式 `exit 2`，禁止降级为警告）**：清单缺行/多行；表名无法由模型（GORM 命名/覆写）映射且非 `bak_*`；`TableName()` 与迁移 `CREATE TABLE` 不一致；P2 §3 解析失败；扫描器连库（出现 `psql`/`PGPASSWORD`）。
- **工具预检（dry-run/report 义务）**：首版先 `--json` 输出，用**独立实现**（不复用扫描器代码）复核 5 张表（`brand_configs`、`clients`、`payment_sessions`、`system_settings`、`bak_2211_users`）的 `identity_refs`，把逐行对照写入 §7；`--explain` 的命中原样入 R6 证据。
- **已知盲区（必须登记 §8，不得声称全覆盖）**：动态拼列名（`fmt.Sprintf`）、反射字段名（`LookUpField("TenantID")`）、JSON tag（`json:"tenant_id"`）、DB 侧对象（`DEFAULT`/触发器/视图）、其他仓库（beaconiam）、非模型 tenant 载体（`testutil.TestActor`），以及 **auto-scope 的隐式消费**。
- **手工步骤**：dev/pre(`tuneloop_pre_snapshot`)/prod(`tuneloop`) 的索引名、默认值、唯一约束差异由 ops 只读 SQL 补全（§6 模板）；本单不连库。

## Decision Lock

| # | 决策 | 责任人 | 锁定条件 | 未锁定时处理 |
|---|---|---|---|---|
| D1 | 放行权威 = ① 编译器（字段级依赖）② `validateModelColumns` 启动列校验（缺列 FATAL）③ `--assert-no-live-literal` 活字面量门禁 ④ **auto-scope 处置决定**（`plumbing_dep=auto-scope` 的表必须先给出替代过滤方案）；静态矩阵只用于排序/分批 | architect | 本计划（Rev.4，Rev.5 沿用） | 已锁定 |
| D2 | 归属规则 = Rev.4 六序「行内自证 + 语句续行 + 结构体字面量 + 函数内接收变量类型」；**取消 ±3/±5 固定窗口**；一行最多归属一张表；未归属计入 `UNATTRIBUTED_LINES`；`tenant_id_deprecated` 按词边界剔除；禁止表名白名单。**Rev.5 增补序 5 内部 tie-break**：同一行同时出现 `&v`（`First/Find/Take/Scan(&v)` 的实参）与 `v.Field`（字段访问）时，**`&v` 优先且 `v.Field` 不参与竞争**；出现多个 `&v` 时取最靠近 SQL 字符串实参者。据此 `webhook.go:114`（`First(&m)` + `m.TenantID`）归 `merchants`，`webhook.go:115`（`First(&s)` + `m.TenantID`）归 `system_settings` | architect | 本计划（Rev.5） | 已锁定 |
| D3 | 分类四桶固定（`backup`/`redundant`/`metadata`/`anchor-candidate`），`class` 只看 `identity_refs` | architect | 本计划 | 已锁定 |
| D4 | 本单只读：不执行 DDL/DML，不改 `backend/**`、`frontend-*/**`、迁移 | architect | 本计划 | 已锁定 |
| D5 | 表清单以 `docs/ops/tenant-id-p4-tables.txt` 为单一来源，做快照集合 + 模型恒等式 + 表名映射三方交叉校验 | dev | 实现时 | 不一致 → `exit 2` |
| D6 | 三环境差异用 `env` 列标注（`pre`/`pre-only`/`post-snapshot`），不合并成 49 或 52 行 | dev | 实现时 | 漏标 → R1 FAIL |
| D7 | `--assert-no-live-literal` allowlist = `tenant_id_deprecated`、`backend/database/migrations/**`、`docs/**`、本组脚本；**不含** `backend/models/**` 与前端 | architect | 本计划 | 已锁定 |
| D8 | 本单不连 DB；索引/默认值/约束差异交 ops 只读模板（§6 交付） | ops | 文档交付时 | 缺失 → `DOC_DB_BACKLOG!=1` |
| D9 | 不修改任何共享校验器（`plan-lint.sh`、`pre-ready-check.sh`、`matrix_parser.sh`、`work_deps.sh` 等） | architect | 本计划 | 违规 → 审计 REJECT |
| D10 | `anchor-candidate` 逐表语义裁定不在本单（含 `site_members` 平台租户作用域、`merchant_members`/`repair_requests` org 锚、`clients`/`system_settings` 平台级判定） | architect | 本计划 | 本单若裁定 → 审计 REJECT |
| D11 | 门禁唯一口径 = `gate_refs`（含测试侧）；`sql_refs`/`field_refs` 为诊断列，不得用于 `--require-zero` 或 class | architect | 本计划（Rev.4，Rev.5 沿用） | 混用 → 审计 REJECT |
| D12 | 「可立即处置」= 排序输入，不是 DROP 放行；`plumbing_dep=auto-scope` 的行必须先有替代过滤方案；`clients`/`payment_sessions`/`system_settings` 不得出现在 §4 | architect | 本计划（Rev.4，Rev.5 沿用） | 违规 → R2/R6 FAIL |
| D13 | 下游 `#2643` 的批 1 输入须按 Rev.4 §4 与 TSV 重新推导；本单不修改其计划 | architect | #2643 恢复审议时 | 沿用 13 表 → 该单审计 FAIL |
| D14 | **行号不作断言**：R6/G0/合同的判定一律用「文件 + 内容锚点」（`Model(&models.Client{})` / `First(&session)` / `First(&s)`，`HIT_ANCHORS_MATCHED=3`）；artifact 必须打印 `R6_LINE_BASE=<git rev-parse HEAD>` 与逐命中 `file:line`，行号只用于人工核对。开工前须 `git rebase origin/develop`（本计划行号基座 `633e18ac7`）；若 rebase 后行号漂移 → 只更新文档记录，**不得**改断言、不得据行号判 FAIL | architect | 本计划（Rev.5） | 已锁定 |
| D15 | 确定性 token 分层：**规则可推导**者作等值断言（`INV_*`、`MODEL_*`、`CLASS_BACKUP=3`、`CLASS_REDUNDANT=21`、`AUTOSCOPE_TABLES=50`、`CLASS_SUM_CHECK=INV_LIVE`）；**依赖归属结果**者只记录不判等（`CLASS_METADATA`、`CLASS_ANCHOR`，预演实测 5/24；仅断言两者之和 `=29`） | architect | 本计划（Rev.5） | 把记录值写成等值断言 → 审计 REJECT |

## Out of Scope

- 任何 DDL/DML、迁移文件、`backend/**`、`frontend-pc/**`、`frontend-mobile/**` 改动（R5 断言三者 diff 为 0）
- `anchor-candidate` 表的语义裁定与处置（后续批次；本单只输出候选与依据）
- `bak_2211_*` 的实际 `DROP`、任何表 `RENAME` / `DROP COLUMN`（属 #2643 与后续批次）
- DB 实测（索引名/`DEFAULT`/约束/行数）——交 ops 只读模板，本单不连库
- `AGENTS.md` / `docs/spec/*` / `docs/ops/account-lifecycle.md` 的结构件同步（父任务 #2256 出口条件统一处理）
- `labels` / `confirmation_sessions` 无表模型的历史缺陷处置（仅登记 §8；不属 tenant_id 语义）
- 其他仓库（beaconiam）扫描
- 修改 `#2643` 的 Accepted Plan（由该单恢复时另行处理）

## G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 仓库静态输入：53 行表清单 + 52 个含 `TenantID` 的模型 struct + `docs/ops/tenant-id-backfill-p2.md` §3（52 行） | `bash scripts/verify-2642.sh r1`（无 DB、无网络） | `docs/evidence/2642/R1-inventory.tsv` | 数据行 53；`INV_SNAPSHOT=52`；`INV_PRE_ONLY=3`；`INV_LIVE=53`；`POST_SNAPSHOT_TABLES=1`；`CLASS_SUM_CHECK=53`；`CLASS_BACKUP=3`；`CLASS_REDUNDANT=21`；`ORGID_MODEL_ROWS=21`；`MODEL_STRUCTS=52` 且 `=MODEL_TABLE_ROWS+MODEL_NO_TABLE+MODEL_POST_SNAPSHOT`；`AUTOSCOPE_TABLES=50`；`TABLE_MAP_MISMATCH=0`；每行 `class`/`env`/`plumbing_dep` 属枚举 | 行数≠53；`INV_SNAPSHOT≠52`；`CLASS_SUM_CHECK≠INV_LIVE`；`TABLE_MAP_MISMATCH>0`；某行 `class`/`env`/`plumbing_dep` 为空或自由文本；脚本连库 → 任一即 FAIL |
| R2 | R1 产物 + 更新后的 inventory 文档 | `bash scripts/verify-2642.sh r2` | `docs/evidence/2642/R2-doc-coverage.txt` | `DOC_TABLES=52`；`DOC_POST_SNAPSHOT=1`；`DOC_LIVE_TOTAL=53`；`DOC_MISSING=0`；`DOC_LISTS=2`；`DOC_CLASS_COVERED=1`；`DOC_DB_BACKLOG=1`；`DOC_AUTOSCOPE_SECTION=1`；`DOC_PLUMBING_DEP_COVERED=1`；`DOC_ACTIONABLE_RAW_SQL_TABLES=0`；`DOC_ANCHOR_RAW_SQL_TABLES=3`；`DOC_BLINDSPOT_RAW_SQL=1` | 文档缺表；缺 §4/§5/§4.1 段；`clients`/`payment_sessions`/`system_settings` 出现在 §4；§5 缺三者；§8 无 raw SQL 盲区行；无 ops 模板 → 任一即 FAIL |
| R3 | 同一工作树连续两次运行 | `bash scripts/tests/test_tenant_id_refscan.sh determinism` | `docs/evidence/2642/R3-determinism.txt` | `DETERMINISTIC=1`；`DIFF_LINES=0`；`OUTPUT_HAS_TIMESTAMP=0`；`OUTPUT_HAS_ABS_PATH=0` | 两次输出有差异；含时间戳/绝对路径/随机顺序 → 任一即 FAIL |
| R4 | `tmp/refscan-fixture/`：夹具 A 含 `Model(&models.BrandConfig{})` + `tenant_id`；夹具 B 仅含 `tenant_id_deprecated`；场景 C 清理后 | `bash scripts/verify-2642.sh r4` | `docs/evidence/2642/R4-gate-redgreen.txt` | `GATE_RED_EXIT=1`（夹具 A → `brand_configs` 门禁失败）；`DEPRECATED_EXIT=0`（夹具 B 不计引用）；`GATE_GREEN_EXIT=0`（清理后）；`LIVE_LITERAL_RED_EXIT=1`；`FIXTURE_CLEANED=1`；`LIVE_LITERAL_BASE` 与 R1 同值 | 夹具 A 仍 exit 0（门禁失灵）；夹具 B exit 1（deprecated 被计）；清理后仍 exit 1；夹具残留进工作树；基线漂移 → 任一即 FAIL |
| R5 | 修后工作树 vs `origin/develop`（分支 `issue-2642`） | `bash scripts/verify-2642.sh r5` | `docs/evidence/2642/R5-build.txt` | `GO_BUILD_EXIT=0`；`BACKEND_DIFF_FILES=0`；`FRONTEND_DIFF_FILES=0`；`TABLES_FILE_LINES=53` | 构建失败；`backend/` 或 `frontend-*/` 出现改动；清单数据行≠53 → 任一即 FAIL |
| R6 | 真实代码（基座 `origin/develop@633e18ac7`）：`backend/handlers/system.go:28`（`Model(&models.Client{})` + `tenant_id`）、`backend/handlers/order.go:1783–1784`（`var session models.PaymentSession` + `First(&session)`）、`backend/services/webhook.go:109–110` 与 `:115`（`models.SystemSetting` + `First(&s)`；`:114` 是 `First(&m)` → `merchants`）、`backend/handlers/orders_by_trade_no_2261_test.go:31–38` | `bash scripts/verify-2642.sh r6` | `docs/evidence/2642/R6-rawsql-attribution.txt` | `CLIENTS_IDENTITY_REFS>0` 且命中行内容含 `Model(&models.Client{})`；`PAYMENT_SESSIONS_IDENTITY_REFS>0` 且含 `First(&session)`；`SYSTEM_SETTINGS_IDENTITY_REFS>0` 且含 `First(&s)`；`HIT_ANCHORS_MATCHED=3`；`REQUIRE_ZERO_CLIENTS_EXIT=1`；三表 `class=anchor-candidate`；`WINDOW_BLEED_LINES=0`；artifact 打印 `R6_LINE_BASE` 与逐命中 `file:line` | 任一表仍 0/仍 `metadata`；命中行不含对应锚点；`payment_sessions` 被算 0（严格同行口径回归）；`orders_by_trade_no_2261_test.go` 中 `models.User`/`models.Instrument`/`TestActor` 行被计入 `payment_sessions`；把 `webhook.go:114` 计为 `system_settings` → 任一即 FAIL |
| R7 | 夹具仅含 `{"brand_configs": "tenant_id_deprecated"}`（无活字面量） | `bash scripts/verify-2642.sh r7` | `docs/evidence/2642/R7-deprecated-not-counted.txt` | `DEPRECATED_EXCLUDED=1`；`DEPRECATED_IN_IDENTITY=0`；`DEPRECATED_REQUIRE_ZERO_EXIT=0` | deprecated 计入 `identity_refs`/`sql_refs`/`gate_refs` 或门禁 exit 1 → FAIL |
| R8 | 3 张已知 raw SQL 表：`clients`/`payment_sessions`/`system_settings` | `bash scripts/verify-2642.sh r8` | `docs/evidence/2642/R8-negative-samples.txt` | `RAW_SQL_SAMPLES=3`；`RAW_SQL_ALL_EXIT1=1`；`SAMPLE_MISS=0` | 任一抽样表未触发门禁 exit 1；样本表在 TSV 中不存在 → FAIL |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2642.sh r1 > docs/evidence/2642/R1-inventory.tsv` | `docs/evidence/2642/R1-inventory.tsv` | exit 0；数据行 53；含 `INV_SNAPSHOT=52`、`INV_PRE_ONLY=3`、`INV_LIVE=53`、`POST_SNAPSHOT_TABLES=1`、`DROPPED_IN_SNAPSHOT=0`、`MODEL_STRUCTS=52`、`MODEL_TABLE_ROWS=49`、`MODEL_NO_TABLE=2`、`MODEL_POST_SNAPSHOT=1`、`ORGID_MODEL_ROWS=21`、`CLASS_BACKUP=3`、`CLASS_REDUNDANT=21`、`CLASS_SUM_CHECK=53`、`CLASS_METADATA+CLASS_ANCHOR=29`、`AUTOSCOPE_TABLES=50`、`AUTOSCOPE_ONLY_TABLES>=1`、`TABLE_MAP_MISMATCH=0`；`PLUMBING_REFS`、`UNATTRIBUTED_LINES`、`CLASS_METADATA`、`CLASS_ANCHOR` 与 `LIVE_LITERAL_BASE` 五个 token 存在（`CLASS_METADATA`/`CLASS_ANCHOR` 只记录不判等，见 D15） | 数据行 53；快照 52；四桶和 = 53；映射零冲突 | 行数≠53；`INV_LIVE≠INV_SNAPSHOT+POST_SNAPSHOT_TABLES`；映射冲突；分类空值；脚本连库 | dev |
| R2 | `bash scripts/verify-2642.sh r2 > docs/evidence/2642/R2-doc-coverage.txt` | `docs/evidence/2642/R2-doc-coverage.txt` | exit 0；含 `DOC_TABLES=52`、`DOC_POST_SNAPSHOT=1`、`DOC_LIVE_TOTAL=53`、`DOC_MISSING=0`、`DOC_LISTS=2`、`DOC_CLASS_COVERED=1`、`DOC_DB_BACKLOG=1`、`DOC_AUTOSCOPE_SECTION=1`、`DOC_PLUMBING_DEP_COVERED=1`、`DOC_ACTIONABLE_RAW_SQL_TABLES=0`、`DOC_ANCHOR_RAW_SQL_TABLES=3`、`DOC_BLINDSPOT_RAW_SQL=1` | 全部为期望值 | 文档缺表/缺段；三表仍在 §4；§5 缺三者；缺 §4.1 或 ops 模板 | dev |
| R3 | `bash scripts/verify-2642.sh r3 > docs/evidence/2642/R3-determinism.txt` | `docs/evidence/2642/R3-determinism.txt` | exit 0；含 `DETERMINISTIC=1`、`DIFF_LINES=0`、`OUTPUT_HAS_TIMESTAMP=0`、`OUTPUT_HAS_ABS_PATH=0` | 四项为期望值 | 输出抖动/含时间戳或绝对路径 | dev |
| R4 | `bash scripts/verify-2642.sh r4 > docs/evidence/2642/R4-gate-redgreen.txt` | `docs/evidence/2642/R4-gate-redgreen.txt` | exit 0；含 `GATE_RED_EXIT=1`、`DEPRECATED_EXIT=0`、`GATE_GREEN_EXIT=0`、`LIVE_LITERAL_RED_EXIT=1`、`FIXTURE_CLEANED=1`；`LIVE_LITERAL_BASE` 与 R1 同值 | 五项 + 基线一致 | 红绿颠倒；deprecated 触发红；夹具残留；基线漂移 | dev |
| R5 | `bash scripts/verify-2642.sh r5 > docs/evidence/2642/R5-build.txt` | `docs/evidence/2642/R5-build.txt` | exit 0；含 `GO_BUILD_EXIT=0`、`BACKEND_DIFF_FILES=0`、`FRONTEND_DIFF_FILES=0`、`TABLES_FILE_LINES=53` | 四项为期望值 | 构建失败；改动 backend/frontend；清单行数≠53 | dev |
| R6 | `bash scripts/verify-2642.sh r6 > docs/evidence/2642/R6-rawsql-attribution.txt` | `docs/evidence/2642/R6-rawsql-attribution.txt` | exit 0；含 `HIT_ANCHORS_MATCHED=3`、`REQUIRE_ZERO_CLIENTS_EXIT=1`、`WINDOW_BLEED_LINES=0`、`R6_LINE_BASE=`；三表 `class=anchor-candidate`；`CLIENTS_IDENTITY_REFS` 与 `PAYMENT_SESSIONS_IDENTITY_REFS` 与 `SYSTEM_SETTINGS_IDENTITY_REFS` 三者均 ≥ 1；三表命中行内容分别含 `Model(&models.Client{})` 与 `First(&session)` 与 `First(&s)` | 三表均 ≥1、锚点 3/3、门禁 exit 1、bleed 为 0、三表 anchor | 任一表为 0/仍 metadata；命中行不含锚点；`webhook.go:114` 被计为 `system_settings`；测试文件 User/Instrument/TestActor 行被计入 | dev |
| R7 | `bash scripts/verify-2642.sh r7 > docs/evidence/2642/R7-deprecated-not-counted.txt` | `docs/evidence/2642/R7-deprecated-not-counted.txt` | exit 0；含 `DEPRECATED_EXCLUDED=1`、`DEPRECATED_IN_IDENTITY=0`、`DEPRECATED_REQUIRE_ZERO_EXIT=0` | 三项为期望值 | deprecated 计入任一通道；门禁 exit 1 | dev |
| R8 | `bash scripts/verify-2642.sh r8 > docs/evidence/2642/R8-negative-samples.txt` | `docs/evidence/2642/R8-negative-samples.txt` | exit 0；含 `RAW_SQL_SAMPLES=3`、`RAW_SQL_ALL_EXIT1=1`、`SAMPLE_MISS=0` | 三项为期望值 | 抽样未触发 exit 1；样本表缺失 | dev |

### Artifact Provenance

- 生成器：`scripts/verify-2642.sh`（`r1`–`r8`；`r1`/`r3`/`r4`/`r6`/`r8` 调扫描器，`r5` 经 `~/.config/opencode/scripts/heavy-run.sh` 执行 `cd backend && go build ./...`）。
- 每个产物首行须为 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，次行 `GENERATED_AT_HEAD=<40 位 sha>`；锚点为本单 fix commit（`FIX_COMMIT` 可覆盖）；证据必须在 fix commit **之后**重新生成。
- 逐条清单（全部位于 `docs/evidence/2642/`）：
  - `docs/evidence/2642/R1-inventory.tsv`
  - `docs/evidence/2642/R2-doc-coverage.txt`
  - `docs/evidence/2642/R3-determinism.txt`
  - `docs/evidence/2642/R4-gate-redgreen.txt`
  - `docs/evidence/2642/R5-build.txt`
  - `docs/evidence/2642/R6-rawsql-attribution.txt`
  - `docs/evidence/2642/R7-deprecated-not-counted.txt`
  - `docs/evidence/2642/R8-negative-samples.txt`
  - `docs/evidence/2642/evidence.json`
  - `docs/evidence/2642/pre-ready-2642.json`
  - `docs/evidence/2642/plan.md`
- `evidence.json` 必含键：`schema_version`、`issue`、`build`、`commit`、`dirty`、`plan_sha256`、`environment`、`rows[]`（`id`/`command`/`exit`/`artifacts`/`assert`/`actual`/`expected`/`negative`/`negative_result`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Files（变更文件清单）

- `scripts/tenant-id-refscan.sh`
- `scripts/verify-2642.sh`
- `scripts/tests/test_tenant_id_refscan.sh`
- `docs/ops/tenant-id-p4-tables.txt`
- `docs/ops/tenant-id-p4-inventory.md`
- `docs/evidence/2642/R1-inventory.tsv`
- `docs/evidence/2642/R2-doc-coverage.txt`
- `docs/evidence/2642/R3-determinism.txt`
- `docs/evidence/2642/R4-gate-redgreen.txt`
- `docs/evidence/2642/R5-build.txt`
- `docs/evidence/2642/R6-rawsql-attribution.txt`
- `docs/evidence/2642/R7-deprecated-not-counted.txt`
- `docs/evidence/2642/R8-negative-samples.txt`
- `docs/evidence/2642/evidence.json`
- `docs/evidence/2642/pre-ready-2642.json`
- `docs/evidence/2642/plan.md`

### Workload

- Size: M
- Basis: 3 个脚本（扫描器规则重写 + 证据生成器 r1–r8 + 回归测试双夹具）+ 2 份文档（53 行 universe 清单 + 矩阵/§4/§4.1/§5/§7/§8 重写）+ 8 个证据产物；0 migration、0 业务代码、0 外部依赖、0 DB 访问
- Confidence: medium（归属规则涉及多行字面量与接收变量解析，需以 R6/R8 抽样实证收敛；R3 确定性随实现复杂度上升）

### Core Update

无（新增 ops 文档与只读脚本；`AGENTS.md` 结构件段落在父任务 #2256 出口条件中统一同步）

## Dependencies

- 无

## 下游集成影响（非依赖声明）

- `#2643`（P4-S2 批 1，当前 `status:holdon`，其 holdon 块 `deps: #2642`）按其 Accepted Plan 冻结「13 表 + 逐行零引用断言」。本单 Rev.4 改变归属口径与 §4 判定后，该清单与断言失效（见 F6/D13）：`#2643` 恢复时必须按 Rev.4 的 §4 与 `R1-inventory.tsv` 重新推导批 1，并按自身流程出 Rev；本单不修改其计划。

*Model: DeepSeek V4.1 Flash 1017*

