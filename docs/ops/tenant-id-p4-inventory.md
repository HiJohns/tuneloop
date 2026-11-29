# `tenant_id` P4 清点与逐表分类（#2642 / P4-S1，只读）

> 父任务：#2256（P4）。本单**只读**：不执行任何 DDL/DML，不改列名，不改业务代码。
> 生成器：`scripts/tenant-id-refscan.sh`（无 DB、无网络、确定性）；证据：`docs/evidence/2642/`。
> 权威表清单：`docs/ops/tenant-id-p4-tables.txt`（53 行 live universe，单一来源）。
> 口径版本：Accepted Plan **Rev.5**（D2 归属规则；行号不作断言）。
> 行号基座：`origin/develop@ad6e1a507`（开工 rebase 目标；计划标注 `633e18ac7`，行号仅记录、不参与断言）。

## 1. 口径与规则

### 1.1 双口径（为什么不是单一 52）

| 口径 | 值 | 含义 |
|---|---:|---|
| `INV_SNAPSHOT` | 52 | P2 预生产快照表数（`docs/ops/tenant-id-backfill-p2.md` §3，含 3 张 `bak_2211_*`） |
| `INV_PRE_ONLY` | 3 | 仅存在于预生产（prod 无 `bak_2211_*`） |
| `POST_SNAPSHOT_TABLES` | 1 | 快照之后由可执行迁移新建且带 `tenant_id` 的表（`order_payment_allocations`，`20261116001`） |
| `INV_LIVE` | 53 | 当前 live 全量 = `INV_SNAPSHOT + POST_SNAPSHOT_TABLES - DROPPED_IN_SNAPSHOT` |

TSV 与本文档共用 **live 口径（53 行）**：§2 是 52 行快照矩阵，§3 单列 1 行 post-snapshot，
两者合计 `DOC_TABLES + DOC_POST_SNAPSHOT = DOC_LIVE_TOTAL = 53`。

### 1.2 模型三方校验

| 项 | 值 | 判据 |
|---|---:|---|
| `MODEL_STRUCTS` | 52 | `backend/models/*.go` 中声明 `TenantID` 的 struct |
| `MODEL_TABLE_ROWS` | 49 | 解析到的表出现在 P2 快照清单中 |
| `MODEL_NO_TABLE` | 2 | `Label` / `ConfirmationSession`：从未建表 |
| `MODEL_POST_SNAPSHOT` | 1 | `OrderPaymentAllocation`（`order_payment_allocations`） |
| `ORGID_MODEL_ROWS` | 21 | 含 `OrgID` 的模型（22）扣除 1 个无表模型（`ConfirmationSession`） |

恒等式：`MODEL_STRUCTS = MODEL_TABLE_ROWS + MODEL_NO_TABLE + MODEL_POST_SNAPSHOT`（52 = 49 + 2 + 1）。

`Label` / `ConfirmationSession` 判「无表」的依据：`backend/database/db.go` 的持久化模型清单注明
"ConfirmationSession, Label — no table ever created"；`labels` 只出现在
`backend/database/migrations/20260404_add_labels_and_metadata.sql`，而该文件**没有 `.up.sql` 后缀**
（迁移器只消费 `*.up.sql`），从未被执行。`order_payment_allocations` 由
`20261116001_settlement_ledger_2360.up.sql` 正规建表，故列为 post-snapshot。

非 `TableName()` 覆写的模型按「候选集 + 表全集」解析：snake_case 基形及其复数候选必须**恰好一个**
落在（P2 快照 ∪ 可执行迁移建表）全集内；0 个即判「无表」，多个则 `exit 2` 拒绝运行——不重写 GORM
复数规则，也不维护表名白名单。模型表名与迁移 `CREATE TABLE` 交叉核对，冲突数记 `TABLE_MAP_MISMATCH`（当前 0）。

### 1.3 归属规则（Rev.5 D2：六序「行内自证」，已废除 ±3/±5 固定窗口）

一行 `tenant_id` / `TenantID` **最多归属一张表**，按以下优先级取首个命中：

| 序 | 身份载体 | 判定 |
|---|---|---|
| 1 | 引号表名 | 该行或其**语句区间**内出现 `"<table>"`（精确整名） |
| 2 | `Model` / `Table` | 语句区间内出现 `Model(&models.X{})` / `Model(models.X{})` / `Table("<table>")` |
| 3 | 同行结构体字面量 | 该行出现 `models.X{` |
| 4 | 外层结构体字面量 | 该行位于 brace 匹配的最近 `models.X{ … }` 容器内（覆盖多行字面量） |
| 5 | 接收变量类型 | 该行出现 `&v` / `v.` / `v[` / `Model(&v)`，且 `v` 在**同一函数作用域**内被声明或传参为 `models.X` |
| 6 | 未归属 | 无以上载体 → 计入 `UNATTRIBUTED_LINES`（诊断，**不得**按邻域猜测归属） |

**语句区间**（仅用于序 1–2）由词法续行确定，不是固定窗口：向上下扩展，当且仅当上一行以
`.` `,` `(` `&&` `||` 或运算符结尾，或下一行以 `.` 开头。

**序 5 的 tie-break**（Rev.5 增补）：同一行同时出现 `&v`（`First/Find/Take/Scan/Model(&v)` 的实参）
与 `v.Field` 时，`&v` 优先、`v.Field` 不参与竞争；多个 `&v` 时取最靠近 SQL 字符串实参者。
据此 `backend/services/webhook.go:114`（`First(&m)` + `m.TenantID`）归 `merchants`，
`:115`（`First(&s)` + `m.TenantID`）归 `system_settings`。

### 1.4 两处实测反例（旧窗口规则被废除的实证）

| 反例 | 现象 | 说明 |
|---|---|---|
| **漏计** | `backend/handlers/system.go:28` 的 `db.Model(&models.Client{}).Where("tenant_id = ?", tenantID)` 无引号表名 | 旧 ±3 窗口要求带引号表名 → `clients` 被记 0，门禁放绿灯（Round 1 审计 Bug 1） |
| **造引用** | `backend/handlers/orders_by_trade_no_2261_test.go` 的 `models.User` / `models.Instrument` / `testutil.TestActor` 行被旧 ±5 窗口算成 `payment_sessions`（7 条） | 邻域猜测必然外溢；新规则只认「行内自证」 |

同时**拒绝文件级归属**：`backend/database/db.go` 的 `LookUpField("TenantID")` / `setTenantIDFromContext` /
`addTenantScope` 与 middleware claim 传递属于通用租户机制，被「文件级提及」规则计入**每一张表**
（实测 `brand_configs` 文件级 51 处、表级 0 处）。该层单独汇总为 `plumbing_refs`（当前 130），
不归属任何表；`backend/models/**` 整目录不计归属。

### 1.5 分类四桶、门禁列与诊断列

| 列 | 口径 |
|---|---|
| `identity_refs` | 非测试 Go 中归属（行, 表）去重计数（`tenant_id` 与 `TenantID` 两通道并集）；`class` 与「可立即处置」的**语义**依据 |
| `test_identity_refs` | `*_test.go` 同规则 |
| `gate_refs` | `identity_refs + test_identity_refs`；`--require-zero` 的**唯一**判定列（测试夹具同样阻塞编译） |
| `sql_refs` / `field_refs` | 同归属结果按通道拆分；**诊断列，不作门禁、不作 class 依据** |
| `plumbing_dep` | `auto-scope`（模型含 `TenantID` ⇒ `addTenantScope` 注入 `tenant_id = ?`）/ `none`（`bak_*`） |
| `frontend_refs` | **全局**（34）：`frontend-pc/src` + `frontend-mobile/src` 的 `tenant_id` 次数，每行重复展示，**不可求和** |
| `doc_refs` | 每表：`docs/**` 中同时提到该表且含 `tenant_id` 的文件数（仅参考，不作门禁） |

| class | 判定 |
|---|---|
| `backup` | `source=backup-only`（`^bak_`） |
| `redundant` | 表同时存在 `org_id` 列（模型 `OrgID` 字段或可执行迁移 DDL 可判） |
| `metadata` | 无 `org_id` 且 `identity_refs == 0` |
| `anchor-candidate` | 无 `org_id` 且 `identity_refs > 0`（需语义裁定） |

## 2. 矩阵（52 张 P2 快照表）

| table | source | model | has_org_id | identity_refs | gate_refs | test_identity_refs | sql_refs | field_refs | plumbing_dep | frontend_refs | doc_refs | db_default | index_names | class | env |
|---|---|---|---|---:|---:|---:|---:|---:|---|---:|---:|---|---|---|---|
| `appeals` | model | Appeal | yes | 7 | 14 | 7 | 5 | 2 | auto-scope | 34 | 11 | none | idx_appeals_tenant | redundant | pre |
| `audit_logs` | model | AuditLog | yes | 6 | 9 | 3 | 0 | 6 | auto-scope | 34 | 9 | none | idx_audit_logs_tenant_id | redundant | pre |
| `bak_2211_order_payment_records` | backup-only | - | unknown | 0 | 0 | 0 | 0 | 0 | none | 34 | 4 | none | - | backup | pre-only |
| `bak_2211_points_transactions` | backup-only | - | unknown | 0 | 0 | 0 | 0 | 0 | none | 34 | 4 | none | - | backup | pre-only |
| `bak_2211_users` | backup-only | - | unknown | 0 | 0 | 0 | 0 | 0 | none | 34 | 4 | none | - | backup | pre-only |
| `banners` | model | Banner | no | 1 | 3 | 2 | 0 | 1 | auto-scope | 34 | 5 | none | idx_banners_tenant | anchor-candidate | pre |
| `brand_configs` | model | BrandConfig | no | 0 | 0 | 0 | 0 | 0 | auto-scope | 34 | 5 | none | idx_brand_configs_tenant | metadata | pre |
| `categories` | model | Category | no | 4 | 11 | 7 | 2 | 2 | auto-scope | 34 | 11 | zero-uuid | idx_categories_tenant | anchor-candidate | pre |
| `clients` | model | Client | no | 1 | 1 | 0 | 1 | 0 | auto-scope | 34 | 9 | zero-uuid | idx_clients_tenant | anchor-candidate | pre |
| `damage_reports` | model | DamageReport | yes | 4 | 25 | 21 | 1 | 4 | auto-scope | 34 | 8 | none | idx_damage_reports_tenant | redundant | pre |
| `deposits` | model | Deposit | no | 3 | 3 | 0 | 2 | 1 | auto-scope | 34 | 5 | none | idx_deposits_tenant | anchor-candidate | pre |
| `electronic_contracts` | model | ElectronicContract | yes | 2 | 3 | 1 | 0 | 2 | auto-scope | 34 | 4 | none | idx_electronic_contracts_tenant_id | redundant | pre |
| `forwarding_sessions` | model | ForwardingSession | yes | 7 | 9 | 2 | 7 | 0 | auto-scope | 34 | 4 | none | idx_fs_tenant | redundant | pre |
| `instrument_loss_records` | model | InstrumentLossRecord | no | 1 | 1 | 0 | 0 | 1 | auto-scope | 34 | 3 | none | idx_instrument_loss_tenant | anchor-candidate | pre |
| `instrument_media` | model | InstrumentMedia | yes | 16 | 19 | 3 | 4 | 12 | auto-scope | 34 | 11 | none | idx_media_tenant | redundant | pre |
| `instrument_photo_specs` | model | InstrumentPhotoSpec | no | 0 | 0 | 0 | 0 | 0 | auto-scope | 34 | 3 | none | idx_instrument_photo_specs_tenant_id | metadata | pre |
| `instrument_promo_overrides` | model | InstrumentPromoOverride | no | 3 | 7 | 4 | 1 | 2 | auto-scope | 34 | 4 | none | - | anchor-candidate | pre |
| `instrument_properties` | model | InstrumentProperty | no | 3 | 4 | 1 | 2 | 1 | auto-scope | 34 | 6 | none | idx_instrument_properties_property_name | anchor-candidate | pre |
| `instruments` | model | Instrument | yes | 60 | 234 | 174 | 30 | 34 | auto-scope | 34 | 23 | none | idx_instruments_tenant | redundant | pre |
| `inventory_transfers` | model | InventoryTransfer | yes | 0 | 0 | 0 | 0 | 0 | auto-scope | 34 | 5 | zero-uuid | idx_inventory_transfers_tenant | redundant | pre |
| `invoice_applications` | model | InvoiceApplication | no | 7 | 11 | 4 | 6 | 4 | auto-scope | 34 | 5 | none | idx_invoice_app_tenant | anchor-candidate | pre |
| `leases` | model | Lease | no | 5 | 5 | 0 | 4 | 1 | auto-scope | 34 | 7 | none | idx_leases_tenant | anchor-candidate | pre |
| `maintenance_session_records` | model | MaintenanceSessionRecord | no | 0 | 0 | 0 | 0 | 0 | auto-scope | 34 | 4 | none | idx_maintenance_session_records_tenant_id | metadata | pre |
| `maintenance_sessions` | model | MaintenanceSession | yes | 0 | 0 | 0 | 0 | 0 | auto-scope | 34 | 4 | none | idx_maintenance_sessions_tenant_id | redundant | pre |
| `maintenance_tickets` | model | MaintenanceTicket | yes | 0 | 0 | 0 | 0 | 0 | auto-scope | 34 | 8 | zero-uuid | idx_maintenance_tenant | redundant | pre |
| `maintenance_workers` | model | MaintenanceWorker | yes | 0 | 0 | 0 | 0 | 0 | auto-scope | 34 | 4 | none | idx_maintenance_workers_tenant_id | redundant | pre |
| `merchant_members` | model | MerchantMember | no | 14 | 38 | 24 | 11 | 3 | auto-scope | 34 | 17 | none | idx_mm_tenant | anchor-candidate | pre |
| `merchant_pricing_configs` | model | MerchantPricingConfig | no | 10 | 13 | 3 | 9 | 5 | auto-scope | 34 | 7 | none | - | anchor-candidate | pre |
| `merchant_settlement_configs` | model | MerchantSettlementConfig | no | 4 | 8 | 4 | 3 | 1 | auto-scope | 34 | 4 | none | idx_settlement_configs_tenant | anchor-candidate | pre |
| `merchants` | model | Merchant | yes | 29 | 126 | 97 | 20 | 18 | auto-scope | 34 | 24 | none | idx_merchants_tenant | redundant | pre |
| `notifications` | model | Notification | yes | 20 | 27 | 7 | 0 | 20 | auto-scope | 34 | 7 | none | idx_notifications_tenant | redundant | pre |
| `order_payment_records` | model | OrderPaymentRecord | yes | 10 | 115 | 105 | 2 | 8 | auto-scope | 34 | 9 | none | idx_payment_records_tenant,idx_payment_tenant | redundant | pre |
| `order_refund_records` | model | OrderRefundRecord | no | 6 | 21 | 15 | 0 | 6 | auto-scope | 34 | 7 | none | - | anchor-candidate | pre |
| `order_status_history` | model | OrderStatusHistory | yes | 14 | 16 | 2 | 0 | 14 | auto-scope | 34 | 6 | none | idx_order_status_history_tenant_id | redundant | pre |
| `orders` | model | Order | yes | 39 | 287 | 248 | 23 | 21 | auto-scope | 34 | 21 | zero-uuid | idx_orders_tenant | redundant | pre |
| `ownership_certificates` | model | OwnershipCertificate | yes | 0 | 0 | 0 | 0 | 0 | auto-scope | 34 | 6 | zero-uuid | idx_certificates_tenant | redundant | pre |
| `payment_sessions` | model | PaymentSession | no | 1 | 3 | 2 | 1 | 0 | auto-scope | 34 | 4 | none | idx_payment_sessions_tenant | anchor-candidate | pre |
| `pending_orders` | model | PendingOrder | no | 1 | 5 | 4 | 0 | 1 | auto-scope | 34 | 5 | none | - | anchor-candidate | pre |
| `points_transactions` | model | PointsTransaction | no | 9 | 10 | 1 | 0 | 9 | auto-scope | 34 | 8 | none | idx_points_transactions_tenant_id | anchor-candidate | pre |
| `properties` | model | Property | no | 2 | 3 | 1 | 0 | 2 | auto-scope | 34 | 8 | none | idx_properties_tenant | anchor-candidate | pre |
| `property_options` | model | PropertyOption | no | 5 | 5 | 0 | 0 | 5 | auto-scope | 34 | 4 | none | idx_property_options_property_name | anchor-candidate | pre |
| `repair_requests` | model | RepairRequest | no | 37 | 67 | 30 | 18 | 21 | auto-scope | 34 | 11 | none | idx_repair_requests_tenant | anchor-candidate | pre |
| `roles` | model | Role | no | 3 | 3 | 0 | 2 | 2 | auto-scope | 34 | 19 | none | - | anchor-candidate | pre |
| `settlement_calculations` | model | SettlementCalculation | no | 3 | 3 | 0 | 0 | 3 | auto-scope | 34 | 5 | none | idx_sc_tenant_id | anchor-candidate | pre |
| `site_images` | model | SiteImage | no | 0 | 0 | 0 | 0 | 0 | auto-scope | 34 | 5 | zero-uuid | idx_site_images_tenant | metadata | pre |
| `site_members` | model | SiteMember | no | 26 | 89 | 63 | 15 | 12 | auto-scope | 34 | 31 | none | idx_site_members_tenant | anchor-candidate | pre |
| `sites` | model | Site | yes | 34 | 153 | 119 | 18 | 16 | auto-scope | 34 | 33 | zero-uuid | idx_sites_tenant,idx_sites_tenant_id | redundant | pre |
| `staff_invites` | model | StaffInvite | yes | 11 | 29 | 18 | 6 | 5 | auto-scope | 34 | 6 | none | idx_staff_invites_tenant,idx_staff_invites_tenant_status,uniq_staff_invites_pending_2114 | redundant | pre |
| `system_settings` | model | SystemSetting | no | 39 | 51 | 12 | 28 | 12 | auto-scope | 34 | 9 | none | idx_settings_tenant | anchor-candidate | pre |
| `technician_profiles` | model | TechnicianProfile | no | 15 | 34 | 19 | 10 | 7 | auto-scope | 34 | 14 | none | idx_technician_profiles_tenant,idx_technician_profiles_user_tenant | anchor-candidate | pre |
| `technicians` | model | Technician | yes | 1 | 1 | 0 | 0 | 1 | auto-scope | 34 | 8 | zero-uuid | idx_technicians_tenant | redundant | pre |
| `users` | model | User | yes | 63 | 388 | 325 | 17 | 47 | auto-scope | 34 | 36 | none | idx_users_tenant,idx_users_wx_unionid_tenant_unique | redundant | pre |

计数 token（与 `docs/evidence/2642/R1-inventory.tsv` 逐字一致）：`INV_SNAPSHOT=52`、`INV_PRE_ONLY=3`、
`INV_LIVE=53`、`CLASS_SUM_CHECK=53`；`CLASS_BACKUP=3`、`CLASS_REDUNDANT=21`、`CLASS_METADATA=5`、
`CLASS_ANCHOR=24`（后两者只记录不判等，等值断言为两者之和 `=29`）、
`AUTOSCOPE_TABLES=50`、`AUTOSCOPE_ONLY_TABLES=9`、`TABLE_MAP_MISMATCH=0`、`UNATTRIBUTED_LINES=348`。

## 3. post-snapshot 表（不在 52 行快照方案内，但属 live）

| table | source | model | has_org_id | identity_refs | gate_refs | test_identity_refs | sql_refs | field_refs | plumbing_dep | frontend_refs | doc_refs | db_default | index_names | class | env |
|---|---|---|---|---:|---:|---:|---:|---:|---|---:|---:|---|---|---|---|
| `order_payment_allocations` | model | OrderPaymentAllocation | no | 0 | 1 | 1 | 0 | 0 | auto-scope | 34 | 2 | none | - | metadata | post-snapshot |

合计口径：`DOC_TABLES(52) + DOC_POST_SNAPSHOT(1) = DOC_LIVE_TOTAL(53)`。

## 4. 批处理输入（排序，不是 DROP 放行）

规则：`class ∈ {backup, redundant, metadata} ∧ gate_refs == 0`，共 **12** 张。
本节是 P4-S2 批 1 的**排序输入**；`clients` / `payment_sessions` / `system_settings` 是三张
raw SQL 活引用表，**不得**出现在本清单，已全部移入 §5。每行必须同时看 `plumbing_dep`：
`auto-scope` 行在删列前必须先给出替代过滤方案（见 §4.1），否则租户过滤会静默失效。

| table | class | env | identity_refs | gate_refs | plumbing_dep |
|---|---|---|---:|---:|---|
| `bak_2211_order_payment_records` | backup | pre-only | 0 | 0 | none |
| `bak_2211_points_transactions` | backup | pre-only | 0 | 0 | none |
| `bak_2211_users` | backup | pre-only | 0 | 0 | none |
| `brand_configs` | metadata | pre | 0 | 0 | auto-scope |
| `instrument_photo_specs` | metadata | pre | 0 | 0 | auto-scope |
| `inventory_transfers` | redundant | pre | 0 | 0 | auto-scope |
| `maintenance_session_records` | metadata | pre | 0 | 0 | auto-scope |
| `maintenance_sessions` | redundant | pre | 0 | 0 | auto-scope |
| `maintenance_tickets` | redundant | pre | 0 | 0 | auto-scope |
| `maintenance_workers` | redundant | pre | 0 | 0 | auto-scope |
| `ownership_certificates` | redundant | pre | 0 | 0 | auto-scope |
| `site_images` | metadata | pre | 0 | 0 | auto-scope |

### 4.0 批 1 处置进度（#2643，迁移 `20261128002`）

本节 12 行由 #2643（P4-S2 批 1）执行 **rename**：`tenant_id → tenant_id_deprecated`。
证据：`docs/evidence/2643/`（R1 清单 / R2 up / R3 down / R4 启动校验 / R5 作用域 / R6 门禁 / R7 构建）。

| table | 实际处置 | 迁移 | 证据 |
|---|---|---|---|
| `bak_2211_order_payment_records` | renamed → `tenant_id_deprecated`（表 drop 延后到终批，D2） | 20261128002 | `docs/evidence/2643/R2-migration-up.txt` |
| `bak_2211_points_transactions` | renamed → `tenant_id_deprecated`（表 drop 延后到终批，D2） | 20261128002 | `docs/evidence/2643/R2-migration-up.txt` |
| `bak_2211_users` | renamed → `tenant_id_deprecated`（表 drop 延后到终批，D2） | 20261128002 | `docs/evidence/2643/R2-migration-up.txt` |
| `brand_configs` | renamed + model tag + 工件登记 | 20261128002 | `docs/evidence/2643/R4-startup-validation.txt` |
| `instrument_photo_specs` | renamed + model tag + 工件登记 | 20261128002 | `docs/evidence/2643/R4-startup-validation.txt` |
| `inventory_transfers` | renamed + model tag + 工件登记（DEFAULT 保留） | 20261128002 | `docs/evidence/2643/R2-migration-up.txt` |
| `maintenance_session_records` | renamed + model tag + 工件登记 | 20261128002 | `docs/evidence/2643/R4-startup-validation.txt` |
| `maintenance_sessions` | renamed + model tag + 工件登记 | 20261128002 | `docs/evidence/2643/R4-startup-validation.txt` |
| `maintenance_tickets` | renamed + model tag + 工件登记（DEFAULT 保留） | 20261128002 | `docs/evidence/2643/R2-migration-up.txt` |
| `maintenance_workers` | renamed + model tag + 工件登记 | 20261128002 | `docs/evidence/2643/R4-startup-validation.txt` |
| `ownership_certificates` | renamed + model tag + 工件登记（DEFAULT 保留） | 20261128002 | `docs/evidence/2643/R2-migration-up.txt` |
| `site_images` | renamed + model tag + 工件登记（DEFAULT 保留） | 20261128002 | `docs/evidence/2643/R2-migration-up.txt` |

注：`bak_2211_*` 不登记工件断言——它们只存在于预生产，登记会让 dev/prod 在
`schema_migrations ≥ 20261128002` 后因表缺失启动 FATAL（#2643 Decision Lock D4）。


### 4.1 auto-scope-only 清单（删列前必须给替代过滤方案）

`gate_refs == 0 ∧ plumbing_dep == auto-scope` 的表共 **9** 张：这些表在 Go 侧没有任何显式
`tenant_id` 引用，但 `backend/database/db.go` 的 `addTenantScope`（`:103`）会对**任何含 `TenantID`
字段的模型**注入 `tenant_id = ?`（`:118`），`setTenantIDFromContext` 在 Create/Update 时写入。
因此「零字面量」**不等于**「可以安全删列」——删字段能编译、删列后启动列校验也通过，代价是
**自动租户作用域静默失效**。处置这些表前必须先落地替代过滤（显式 `org_id`/`site_id` 条件或显式
`tenant_id` 谓词）。

**rename 期（#2643 起）的过渡方案**：批 1 的 9 张表已改名 `tenant_id → tenant_id_deprecated`，
自动作用域不再硬编码列名——`addTenantScope` 注入 `clause.Column{Name: field.DBName}`，
`DBName` 由模型 gorm tag 的 `column:tenant_id_deprecated` 决定（单一列名来源，渲染期已实测
`SCOPE_HELPER_COLUMN=tenant_id_deprecated`，旧硬编码写法报 42703；见
`docs/evidence/2643/R5-tenant-scope.txt`）。因此 rename 期租户过滤**不会**静默失效。
真正的「删列前替代过滤方案」（显式 `org_id`/`site_id` 谓词）仍是 **DROP 批次**的义务
（#2643 Decision Lock D10），本批不删列、不删字段，故不承担该义务。

| table | class | env | identity_refs | gate_refs | test_identity_refs |
|---|---|---|---:|---:|---:|
| `brand_configs` | metadata | pre | 0 | 0 | 0 |
| `instrument_photo_specs` | metadata | pre | 0 | 0 | 0 |
| `inventory_transfers` | redundant | pre | 0 | 0 | 0 |
| `maintenance_session_records` | metadata | pre | 0 | 0 | 0 |
| `maintenance_sessions` | redundant | pre | 0 | 0 | 0 |
| `maintenance_tickets` | redundant | pre | 0 | 0 | 0 |
| `maintenance_workers` | redundant | pre | 0 | 0 | 0 |
| `ownership_certificates` | redundant | pre | 0 | 0 | 0 |
| `site_images` | metadata | pre | 0 | 0 | 0 |

## 5. 需语义裁定清单（anchor-candidate，本单不裁定）

规则：无 `org_id` 且 `identity_refs > 0` → 必须先由 Owner/Architect 裁定语义，再由后续批次处置。
共 **24** 张。三张 raw SQL 活引用表（`clients` / `payment_sessions` / `system_settings`）在本清单内，
Round 1 审计 Bug 1 的放绿灯问题由此收敛。

| table | env | identity_refs | gate_refs | test_identity_refs | plumbing_dep | 语义候选 | 依据 |
|---|---|---:|---:|---:|---|---|---|
| `banners` | pre | 1 | 3 | 2 | auto-scope | 创建者元数据（平台级） | P2 §3「平台级/创建者元数据→不回填」 |
| `categories` | pre | 4 | 11 | 7 | auto-scope | 创建者元数据（平台级） | P2 §3 同上 |
| `clients` | pre | 1 | 1 | 0 | auto-scope | 平台级（服务商客户档案） | `backend/handlers/system.go:28` raw SQL 活引用（`Model(&models.Client{})` + `tenant_id`） |
| `deposits` | pre | 3 | 3 | 0 | auto-scope | 无数据（空表） | P2 §3 空表 |
| `instrument_loss_records` | pre | 1 | 1 | 0 | auto-scope | 无数据（空表） | P2 §3 空表（#1948 丢失台账） |
| `instrument_promo_overrides` | pre | 3 | 7 | 4 | auto-scope | 无数据（空表） | P2 §3 空表 |
| `instrument_properties` | pre | 3 | 4 | 1 | auto-scope | 商户 org 锚 | P2 §3「已一致（全部商户 org）」 |
| `invoice_applications` | pre | 7 | 11 | 4 | auto-scope | 商户 org 锚 | P2 §3「已一致（全部商户 org）」 |
| `leases` | pre | 5 | 5 | 0 | auto-scope | 无数据（空表） | P2 §3 空表 |
| `merchant_members` | pre | 14 | 38 | 24 | auto-scope | 商户 org 锚 | 迁移 `20261020002` 回填为 `merchants.org_id` |
| `merchant_pricing_configs` | pre | 10 | 13 | 3 | auto-scope | 无归属（孤儿行，不猜测） | P2 §3「歧义/孤儿行保持不可见（#2251）」 |
| `merchant_settlement_configs` | pre | 4 | 8 | 4 | auto-scope | 无数据（空表） | P2 §3 空表 |
| `order_refund_records` | pre | 6 | 21 | 15 | auto-scope | 商户 org 锚 | P2 §3「已一致（全部商户 org）」 |
| `payment_sessions` | pre | 1 | 3 | 2 | auto-scope | 商户/顾客订单支付会话租户锚 | `backend/handlers/order.go:1784` raw SQL 活引用（`First(&session)`） |
| `pending_orders` | pre | 1 | 5 | 4 | auto-scope | 无数据（空表） | P2 §3 空表 |
| `points_transactions` | pre | 9 | 10 | 1 | auto-scope | 顾客零租户（`00000000…`） | P2 §3「顾客乐币流水（零租户语义正确）」 |
| `properties` | pre | 2 | 3 | 1 | auto-scope | 创建者元数据（平台级） | P2 §3「平台级/创建者元数据→不回填」 |
| `property_options` | pre | 5 | 5 | 0 | auto-scope | 创建者元数据（平台级） | P2 §3 同上 |
| `repair_requests` | pre | 37 | 67 | 30 | auto-scope | 商户 org 锚 | 迁移 `20261020003` 回填为商户 org |
| `roles` | pre | 3 | 3 | 0 | auto-scope | 创建者元数据（平台级） | P2 §3「平台级/创建者元数据→不回填」 |
| `settlement_calculations` | pre | 3 | 3 | 0 | auto-scope | 商户 org 锚 | P2 §3「已一致（全部商户 org）」 |
| `site_members` | pre | 26 | 89 | 63 | auto-scope | 商户 org 锚 / 平台租户（中转网点本地租户作用域） | P2 §3「已一致」；#2552/#2554、AGENTS.md 隔离规则 8 |
| `system_settings` | pre | 39 | 51 | 12 | auto-scope | 平台级（含商户 webhook 覆盖行） | `backend/services/webhook.go:110` raw SQL `First(&s)`（`:115` 同属本表；`:114` 属 `merchants`） |
| `technician_profiles` | pre | 15 | 34 | 19 | auto-scope | 商户 org 锚 | 迁移 `20261020001` 回填为商户 org |

## 6. DB 侧待实测项（ops 只读，本单不执行）

静态扫描只能看到「代码/DDL 里写了什么」。以下三项必须由 ops 在 dev / pre(`tuneloop_pre_snapshot`) /
prod(`tuneloop`) 只读查询补全——三环境表数与索引名可能不同（P2 §1：pre 52 / prod 49 / dev 44）：

- `tenant_id` 列与默认值（`db_default` 列的权威来源）
- 索引名集合（含 GORM 运行时创建、静态迁移中不存在的索引）
- `tenant_id` 参与的唯一约束 / 外键 / 触发器

```sql
-- 1) 每表 tenant_id 列与默认值（三环境分别执行）
SELECT table_name, column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE column_name = 'tenant_id' AND table_schema = 'public'
ORDER BY table_name;

-- 2) 索引：哪些索引包含 tenant_id
SELECT tablename, indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'public' AND indexdef ILIKE '%tenant_id%'
ORDER BY tablename, indexname;

-- 3) 唯一约束 / 外键 / 检查约束中是否涉及 tenant_id
SELECT conrelid::regclass AS table_name, conname, contype, pg_get_constraintdef(oid) AS definition
FROM pg_constraint
WHERE pg_get_constraintdef(oid) ILIKE '%tenant_id%'
ORDER BY 1, 2;
```

回执要求（部署侧，需用户授权）：把三份查询输出贴回本 Issue；与本文档 `index_names` / `db_default`
列不一致时，以 DB 实测为准，并在 P4-S2 计划中更新。

## 7. 口径校验（抽样 5 张表，独立实现交叉验证）

独立实现（`tmp` 下一次性脚本，**不 source/import 扫描器**，自带 brace walker、语句拼接与作用域收集）
与扫描器逐表比对（`identity_refs / test_identity_refs`）：

| table | 扫描器 | 独立实现 | 一致 |
|---|---|---|---|
| `brand_configs` | 0/0 | 0/0 | ✅ |
| `clients` | 1/0 | 1/0 | ✅ |
| `payment_sessions` | 1/2 | 1/2 | ✅ |
| `system_settings` | 39/12 | 39/12 | ✅ |
| `bak_2211_users` | 0/0 | 0/0 | ✅ |

结论：三张 raw SQL 表（`clients`/`payment_sessions`/`system_settings`）的 `identity_refs` 均为 **> 0**
（1 / 1 / 39）。旧窗口规则下 `clients` 与 `payment_sessions` 为 0——正是 Round 1 Bug 1 的放绿灯点。

## 8. 扫描盲区登记

| 盲区 | 影响 | 兜底 |
|---|---|---|
| **无引号表名 / raw SQL**（`Where("tenant_id = ?")`，实测 `backend/handlers/system.go:28`） | 依赖无表名时无法归属 | D2 序 1/2/5（`Model(&models.X{})`、接收变量类型）覆盖；未覆盖部分计入 `UNATTRIBUTED_LINES` |
| **非模型 tenant 载体**（`testutil.TestActor{TenantID:…}`） | 无表身份可归属 | 计入 `UNATTRIBUTED_LINES`（诊断），编译器 + `--assert-no-live-literal` 兜底 |
| **auto-scope 隐式消费**（`backend/database/db.go:103/118`） | 零字面量 ≠ 可删列 | `plumbing_dep` 列 + §4.1 清单；处置前必须给替代过滤方案 |
| **同行 `&v` 与 `v.Field` 并存** | 会同时命中两张表 | D2 序 5 tie-break（`&v` 优先）：`webhook.go:114` 归 `merchants`、`:115` 归 `system_settings` |
| 动态拼列名（`fmt.Sprintf("... %s", col)`） | 字面量扫描看不到 | 编译器：删除字段后 `go build ./...` 枚举全部字段级依赖 |
| 反射字段名（`LookUpField("TenantID")`） | 同上 | 同上 + `plumbing_refs` 单列监控 |
| JSON tag（`json:"tenant_id"`） | 契约外溢面（前端/文档） | `frontend_refs` 全局计数 + `--assert-no-live-literal` |
| DB 侧 DEFAULT / 触发器 / 视图 | 列级语义 | §6 ops 只读模板（本单不连库） |
| 其他仓库（beaconiam 等） | 跨仓引用 | 不扫描；跨仓依赖按 `external:` 依赖登记 |
| **被跟踪的历史垃圾文件** `backend/models/models.go.orig`（含旧 `tenant_id` tag，未参与编译） | 静态 tag 断言若扫全目录会把旧 tag 计入 | tag/字段断言一律限定 `backend/models/*.go`（编译单元），不得把 `.orig` 计入 `MODEL_TAG_OLD`；文件清理另立 Issue（#2643 Out of Scope） |
| **`information_schema` 是跨 schema 全局视图** | 同库其它 schema 的同名表会污染「列存在/列缺失/默认值」断言 | drill 断言一律带 `table_schema = <scratch>`；`validateModelColumns`/`verifyArtifacts` 本身无 schema 过滤，故以 schema 限定的 `EFFECTIVE_COLUMN_DEPRECATED`/`ARTIFACT_*` 为主证据（#2360 先例 + #2643 R2/R4 实测） |

**行号不作断言**（D14）：本文件与证据里的 `file:line` 以行号基座 `origin/develop@ad6e1a507` 为准，
只供人工核对；rebase 后行号漂移只更新记录，不得据此判 FAIL。R6 的判定用内容锚点
（`Model(&models.Client{})` / `First(&session)` / `First(&s)`，`HIT_ANCHORS_MATCHED=3`）。

**已登记但不在 P4 范围**：`labels` / `confirmation_sessions` 无表但 handler 仍有查询
（`backend/handlers/label.go`、`confirmation_session.go`），处置不属 tenant_id 语义，仅登记。

放行权威不是本矩阵，而是四要件（D1）：① 编译器（字段级依赖）② `validateModelColumns` 启动列校验
③ `--assert-no-live-literal` 活字面量门禁（当前基线 `LIVE_LITERAL_BASE=1031`，> 0 即拒绝）
④ auto-scope 处置决定。本矩阵只用于**排序与分批**，不作为 #2643 的放行依据。

## 9. 复跑

```bash
bash scripts/tenant-id-refscan.sh --tsv            # 53 行 + token 段
bash scripts/tenant-id-refscan.sh --json           # 同上 JSON
bash scripts/tenant-id-refscan.sh --explain clients
bash scripts/tenant-id-refscan.sh --explain payment_sessions --include-tests
bash scripts/tenant-id-refscan.sh --table brand_configs --require-zero
bash scripts/tenant-id-refscan.sh --assert-no-live-literal
bash scripts/tenant-id-refscan.sh --check-doc docs/ops/tenant-id-p4-inventory.md
bash scripts/tests/test_tenant_id_refscan.sh determinism
bash scripts/tests/test_tenant_id_refscan.sh gate
bash scripts/tests/test_tenant_id_refscan.sh deprecated
bash scripts/verify-2642.sh r1            # 证据各行：r1..r8
```
