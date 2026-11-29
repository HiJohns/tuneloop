# `tenant_id` P4 剩余 41 表逐表裁定（#2660 / P4-S3 批 2 前置）

> 父任务：#2256（P4）。本单**只读**：零 DDL、零 DML、零业务代码改动、零迁移文件、不连任何库。
> 输入（冻结）：`docs/ops/tenant-id-p4-inventory.md`（S1 清点，§2 矩阵 + §3 post-snapshot + §5 语义候选）、
> `docs/ops/tenant-id-p4-tables.txt`（53 行 live universe）、`docs/ops/tenant-id-backfill-p2.md` §3（P2 逐表实测）、
> `scripts/tenant-id-refscan.sh`（确定性扫描器，无 DB/网络）。
> 本文件是 §2 裁定的**单一来源**：`docs/ops/tenant-id-p4-inventory.md` 的既有行不回写（D5），
> 两处口径冲突时以本文件为准并在 §4 留痕。
> 被裁定集合 = live 53 − 批 1 已处置 12（#2643，迁移 `20261128002`）= **41**。

## 1. 裁定规则

### 1.1 四类语义序（沿用 inventory §5 口径）

| 语义 | 含义 | 典型表 |
|---|---|---|
| 平台租户 | `tenant_id` 表示平台/服务商租户，或零值代表「无租户（顾客/平台默认）」 | `clients`、`system_settings`、`points_transactions`、`notifications`、`merchants` |
| 商户 org 锚 | `tenant_id` 已回填为商户 org（P2），删除/改名后方可统一到 `org_id` | `orders`、`instruments`、`merchant_members`、`repair_requests` |
| 本地租户作用域 | `tenant_id` 与网点/成员/缓存三元组绑定，承载本地（网点）作用域 | `site_members`、`users`、`payment_sessions` |
| 创建者元数据 | `tenant_id` 记录**创建者**归属，不是访问范围（平台共享资源） | `banners`、`categories`、`properties`、`property_options`、`roles`、`audit_logs` |

### 1.2 四值裁定值域（D1，逐表必选其一）

| 裁定 | 适用语义 | 后续批次动作（本单不执行） |
|---|---|---|
| `rename-org-anchor` | 商户 org 锚，P2 已回填为商户 org，且**尚未**有 `org_id` | `rename tenant_id → org_id` + 模型 gorm tag + 代码同批改 + 工件登记 |
| `keep-with-reason` | 平台租户 / 创建者元数据 / 本地缓存三元组：列语义正确，删列会丢语义或篡改事实 | 保留列；在 §2「依据」登记豁免理由；`auto-scope` 退出租户过滤的替代方案另批（inventory §4.1） |
| `drop-candidate` | （a）空表：无数据、无回填价值；（b）`redundant` 表：`org_id` 已承载 org 锚，`tenant_id` 冗余 | 先 `rename tenant_id → tenant_id_deprecated`（批 1 模式），观察期后 `DROP COLUMN`（不可逆，Owner 授权） |
| `owner-decision` | 语义冲突 / 跨表耦合 / 不可单独裁定 | **阻塞**：Owner 裁定前不得进入任何批次（§4） |

> **口径细化（不新增取值，D1 不变）**：`drop-candidate` 覆盖两个子形态——空表（a）与
> `redundant` 冗余列（b）。两者的 DDL 动作相同（rename → 观察期 → DROP），差别只在依据：
> (a) 无数据可丢，(b) `org_id` 已覆盖同一归属、保留会形成双锚。

### 1.3 批次编号

| 批次 | 含义 | 准入条件（由 #2256 下次 `/analyze` 立项时执行） |
|---|---|---|
| `B2` | org 锚 rename 段（`rename-org-anchor`）+ 空表 rename 段（`drop-candidate` 子形态 a） | 同一代码改动面可同批；高引用表（`identity_refs ≥ 30`）单表一批 |
| `B3` | `redundant` 冗余列清理（`drop-candidate` 子形态 b） | 依赖 B2 的代码改动模式；`instruments` / `orders` / `sites` / `users` 单表一批 |
| `B4` | 保留类（`keep-with-reason`）：登记豁免 + `auto-scope` 替代过滤设计 | 与 B3 并行；删列动作不在本批 |
| `B5` | `owner-decision` 阻塞项 | Owner 裁定落地后才分配批次（§4） |

## 2. 逐表裁定矩阵（41 行）

列口径：`class` / `identity_refs` / `plumbing_dep` 逐字取自 inventory（§2 快照矩阵 + §3 post-snapshot）；
`裁定` ∈ §1.2 四值；`批次` ∈ §1.3；`语义` ∈ §1.1 四类。计数闭合：`24 + 16 + 1 = 41`、`41 + 12 = 53 = INV_LIVE`。

| table | class | identity_refs | plumbing_dep | 裁定 | 依据 | 批次 | 语义 |
|---|---|---:|---|---|---|---|---|
| `banners` | `anchor-candidate` | 1 | auto-scope | `keep-with-reason` | P2 §3「平台级/创建者元数据（tenant 非访问范围）→ 不回填」；4 行全部 amb，tenant 不是访问范围 | B4 | 创建者元数据 |
| `categories` | `anchor-candidate` | 4 | auto-scope | `keep-with-reason` | P2 §3 同上（32 行全部 amb）；平台级共享资源，写权限按 cus_perm 而非 tenant | B4 | 创建者元数据 |
| `clients` | `anchor-candidate` | 1 | auto-scope | `keep-with-reason` | P2 §3「平台级/创建者元数据（tenant 非访问范围）→ 不回填」；inventory §5 语义候选「平台级（服务商客户档案）」；raw SQL 活引用 backend/handlers/system.go:28（Model(&models.Client{}) + tenant_id） | B4 | 平台租户 |
| `deposits` | `anchor-candidate` | 3 | auto-scope | `drop-candidate` | P2 §3 空表（0 行，无回填价值）；空表→先 rename 为 tenant_id_deprecated，DROP 留观察期后终批 | B2 | 商户 org 锚 |
| `instrument_loss_records` | `anchor-candidate` | 1 | auto-scope | `drop-candidate` | P2 §3 空表（#1948 丢失台账）；空表→先 rename，DROP 留观察期后终批 | B2 | 商户 org 锚 |
| `instrument_promo_overrides` | `anchor-candidate` | 3 | auto-scope | `drop-candidate` | P2 §3 空表；空表→先 rename，DROP 留观察期后终批 | B2 | 商户 org 锚 |
| `instrument_properties` | `anchor-candidate` | 3 | auto-scope | `rename-org-anchor` | P2 §3「已一致（全部商户 org）」244/244；rename tenant_id → org_id | B2 | 商户 org 锚 |
| `invoice_applications` | `anchor-candidate` | 7 | auto-scope | `rename-org-anchor` | P2 §3「已一致（全部商户 org）」2/2；rename tenant_id → org_id | B2 | 商户 org 锚 |
| `leases` | `anchor-candidate` | 5 | auto-scope | `drop-candidate` | P2 §3 空表；空表→先 rename，DROP 留观察期后终批 | B2 | 商户 org 锚 |
| `merchant_members` | `anchor-candidate` | 14 | auto-scope | `rename-org-anchor` | 迁移 20261020002 回填为 merchants.org_id（8 行全部由迁移覆盖，待部署）；rename tenant_id → org_id | B2 | 商户 org 锚 |
| `merchant_pricing_configs` | `anchor-candidate` | 10 | auto-scope | `owner-decision` | P2 §3「歧义/孤儿行保持不可见（#2251 决策）→ 不回填」：4 行中 2 org / 1 amb / 1 other，孤儿行归属无法由列值或外键推导 | B5 | 商户 org 锚 |
| `merchant_settlement_configs` | `anchor-candidate` | 4 | auto-scope | `drop-candidate` | P2 §3 空表；空表→先 rename，DROP 留观察期后终批 | B2 | 商户 org 锚 |
| `order_refund_records` | `anchor-candidate` | 6 | auto-scope | `rename-org-anchor` | P2 §3「已一致（全部商户 org）」29/29；rename tenant_id → org_id | B2 | 商户 org 锚 |
| `payment_sessions` | `anchor-candidate` | 1 | auto-scope | `owner-decision` | P2 §3 空表但列语义二分：商户会话带 org、顾客会话零租户（backend/handlers/order.go:1805-1806 raw SQL `var session models.PaymentSession` + `First(&session)`）——同列两义，不可单独裁定 | B5 | 本地租户作用域 |
| `pending_orders` | `anchor-candidate` | 1 | auto-scope | `drop-candidate` | P2 §3 空表（顾客结算前暂存，落库时由乐器推导商户 org）；空表→先 rename，DROP 留观察期后终批 | B2 | 商户 org 锚 |
| `points_transactions` | `anchor-candidate` | 9 | auto-scope | `keep-with-reason` | P2 §3「顾客乐币流水（零租户语义正确）→ 不回填」：15/15 行 zero，零值=平台默认租户，保留列并登记豁免 | B4 | 平台租户 |
| `properties` | `anchor-candidate` | 2 | auto-scope | `keep-with-reason` | P2 §3「平台级/创建者元数据（tenant 非访问范围）→ 不回填」；平台级共享资源 | B4 | 创建者元数据 |
| `property_options` | `anchor-candidate` | 5 | auto-scope | `keep-with-reason` | P2 §3「平台级/创建者元数据（tenant 非访问范围）→ 不回填」（103 行：35 zero / 68 amb）；平台级共享资源，写权限按 cus_perm 而非 tenant | B4 | 创建者元数据 |
| `repair_requests` | `anchor-candidate` | 37 | auto-scope | `rename-org-anchor` | 迁移 20261020003 回填为商户 org（8 行：5 amb / 3 uniq 由迁移覆盖，待部署）；rename tenant_id → org_id | B2 | 商户 org 锚 |
| `roles` | `anchor-candidate` | 3 | auto-scope | `keep-with-reason` | P2 §3「平台级/创建者元数据（tenant 非访问范围）→ 不回填」：36 行中 12 org / 24 other，角色模板为平台资源 | B4 | 创建者元数据 |
| `settlement_calculations` | `anchor-candidate` | 3 | auto-scope | `rename-org-anchor` | P2 §3「已一致（全部商户 org）」18/18；rename tenant_id → org_id | B2 | 商户 org 锚 |
| `site_members` | `anchor-candidate` | 26 | auto-scope | `owner-decision` | D2 硬约束：普通网点 tenant_id=商户 org，但中转网点必须=平台租户（#2552/#2554、AGENTS.md 隔离规则 8）；同一列两种语义，禁止判 drop | B5 | 本地租户作用域 |
| `system_settings` | `anchor-candidate` | 39 | auto-scope | `keep-with-reason` | P2 §3「平台级/创建者元数据（tenant 非访问范围）→ 不回填」（含商户 webhook 覆盖行）：21 行中 12 zero / 2 org / 1 amb / 6 other；raw SQL backend/services/webhook.go:110 | B4 | 平台租户 |
| `technician_profiles` | `anchor-candidate` | 15 | auto-scope | `rename-org-anchor` | 迁移 20261020001 回填为商户 org（4 行：1 org / 3 amb 由迁移覆盖，待部署）；rename tenant_id → org_id | B2 | 商户 org 锚 |
| `appeals` | `redundant` | 7 | auto-scope | `drop-candidate` | P2 §3 空表；class=redundant 已含 org_id → tenant_id 为冗余列，rename 后留观察期再 DROP | B3 | 商户 org 锚 |
| `audit_logs` | `redundant` | 6 | auto-scope | `keep-with-reason` | P2 §3「审计历史记录（操作者当时的 tenant 事实）→ 不回填（回填会篡改审计事实）」：1529 行，列本身是审计事实，删列即篡改历史 | B4 | 创建者元数据 |
| `damage_reports` | `redundant` | 4 | auto-scope | `drop-candidate` | P2 §3「已一致（全部商户 org）」25/25 且已含 org_id → tenant_id 冗余 | B3 | 商户 org 锚 |
| `electronic_contracts` | `redundant` | 2 | auto-scope | `drop-candidate` | P2 §3「已一致（全部商户 org）」103/103 且已含 org_id → tenant_id 冗余 | B3 | 商户 org 锚 |
| `forwarding_sessions` | `redundant` | 7 | auto-scope | `drop-candidate` | P2 §3 空表且已含 org_id → tenant_id 冗余 | B3 | 商户 org 锚 |
| `instrument_media` | `redundant` | 16 | auto-scope | `drop-candidate` | P2 §3「已一致（全部商户 org）」2350/2350 且已含 org_id → tenant_id 冗余（16 identity_refs，需同批改代码） | B3 | 商户 org 锚 |
| `instruments` | `redundant` | 60 | auto-scope | `drop-candidate` | P2 §3「已一致（全部商户 org）」218/218 且已含 org_id；identity_refs=60 / gate_refs=234 → 必须单批（高引用表） | B3 | 商户 org 锚 |
| `merchants` | `redundant` | 29 | auto-scope | `owner-decision` | P2 §3「锚源表（org_id 为归属锚）；tenant 为商户自身/共享 tenant → 不回填」：4 行中 3 amb / 1 uniq（共享 tenant），改列或删列都需 Owner 先定义「商户自身 vs 共享 tenant」口径 | B5 | 平台租户 |
| `notifications` | `redundant` | 20 | auto-scope | `keep-with-reason` | P2 §3「通知元数据；零租户=顾客/平台 → 不回填」：107 行中 25 zero / 79 org / 3 uniq，列承载三类收件人语义 | B4 | 平台租户 |
| `order_payment_records` | `redundant` | 10 | auto-scope | `drop-candidate` | P2 §3「零租户=顾客预支付流水（order_id 全 NULL）→ 不回填；org 行已一致」：176 行中 32 zero / 144 org；已含 org_id，零租户行无锚无需补偿 | B3 | 商户 org 锚 |
| `order_status_history` | `redundant` | 14 | auto-scope | `drop-candidate` | P2 §3「已一致（全部商户 org）」162/162 且已含 org_id → tenant_id 冗余 | B3 | 商户 org 锚 |
| `orders` | `redundant` | 39 | auto-scope | `drop-candidate` | P2 §3「已一致（全部商户 org）」83/83 且已含 org_id；identity_refs=39 / gate_refs=288 → 必须单批（高引用表） | B3 | 商户 org 锚 |
| `sites` | `redundant` | 34 | auto-scope | `drop-candidate` | P2 §3 已一致（预生产 1 行「北京中转站」tenant=org=3cfa99da，值碰撞非偏差）且已含 org_id；网点仍是本地作用域载体（应用 org_id/site_id 过滤） | B3 | 商户 org 锚 |
| `staff_invites` | `redundant` | 11 | auto-scope | `drop-candidate` | P2 §3 空表且已含 org_id → tenant_id 冗余（唯一约束 uniq_staff_invites_pending_2114 含 tenant_id，删列前须先重建约束） | B3 | 商户 org 锚 |
| `technicians` | `redundant` | 1 | auto-scope | `drop-candidate` | P2 §3 空表且已含 org_id → tenant_id 冗余 | B3 | 商户 org 锚 |
| `users` | `redundant` | 63 | auto-scope | `keep-with-reason` | P2 §3「本地缓存（S1 不可靠）；membership 为权威 → 不回填（P3 停止依赖）」；#2567 起 users.{role,tenant_id,org_id} 为成员关系缓存三元组，保留列、退出租户过滤另批 | B4 | 本地租户作用域 |
| `order_payment_allocations` | `metadata` | 0 | auto-scope | `drop-candidate` | D6：class=metadata（无 org_id、identity_refs=0，gate_refs=1 仅为测试夹具）→ drop-candidate，但依据列须写明「测试夹具随字段改动同批修正」 | B3 | 创建者元数据 |

裁定分布：`rename-org-anchor`=7、`keep-with-reason`=11、`drop-candidate`=19、`owner-decision`=4（合计 41）。
语义分布：创建者元数据=7, 商户 org 锚=26, 平台租户=5, 本地租户作用域=3。
class 分布：`anchor-candidate`=24、`redundant`=16、`metadata`=1（合计 41）。

## 3. 批次拓扑

```
B2 rename 段（org 锚 → org_id；空表 → tenant_id_deprecated）
  └─ B3 redundant 清理（已含 org_id → 冗余列 rename，复用 B2 的代码改动模式）
       └─ B4 keep-with-reason（登记豁免 + auto-scope 替代过滤设计；独立前置，可与 B3 并行）
B5 owner-decision（阻塞，需 Owner 裁定 → 裁定后再分配批次）
```

### Dependencies

- **B3 依赖 B2**：`redundant` 表虽已含 `org_id`，但 `tenant_id` 仍被 `addTenantScope`
  （`backend/database/db.go`）自动注入；rename 方法与工件登记必须先由 B2 建立（批 1 `20261128002`
  已验证 rename 后 `DBName` 由 gorm tag 单点决定，作用域不静默失效）。
- **B4 独立于 B3**，但 `keep-with-reason` 的最终形态（保留列 + 显式过滤）需要 B2/B3 的过滤模式；
  B4 可以先做「登记 + 只读回执」，不做删列。
- **B5 前置**：§4 四条裁定未落地前，`B2/B3/B4` 均不得包含这 4 张表。
- 单批约束（同一批次内不得混入）：`instruments`（identity_refs=60）、`orders`（39）、`sites`（34）、
  `users`（63）必须各自单表一批；其余表可按代码改动面合并。

## 4. Owner 待决清单（B5 准入开关）

每条对应 §2 中 `owner-decision` 行，三列（责任人 / 锁定条件 / 阻塞批次）均非空；裁定落地前不得进入 B2/B3/B4。

| table | 责任人 | 锁定条件 | 阻塞的批次 | 冲突点 |
|---|---|---|---|---|
| `merchant_pricing_configs` | Owner（商户/财务域）+ Architect | 定义 4 行中 orphan/amb 行的归属口径（按 order_id 反查？按创建者？按「不可见」永久保留？），并确认是否允许这些行继续不可见（#2251） | B5 | 孤儿行归属无法由列值或外键推导（P2 §3：2 org / 1 amb / 1 other） |
| `payment_sessions` | Owner（支付域）+ Architect | 定义同一列「商户会话=org / 顾客会话=zero」的双语义是否允许（或拆列 / 改 nullable / 顾客段保持零租户并登记豁免） | B5 | 同列两义；任何单一 DDL 动作都会破坏其中一侧语义 |
| `site_members` | Owner（权限域）+ Architect | 确认中转网点 tenant_id=平台租户（#2552/#2554）与普通网点=商户 org 的双语义保留方案（keep-with-reason 或拆列），并给出反证方可判 drop（D2） | B5 | D2 硬约束：中转网点必须等于平台租户，禁止 drop；keep 需登记豁免理由 |
| `merchants` | Owner（商户域）+ Architect | 定义 merchants.tenant_id 的「商户自身 / 共享 tenant」口径（P2 §3：3 amb + 1 uniq），据此决定 drop（org_id 已为归属锚）或 keep-with-reason | B5 | 锚源表：tenant 与 org 关系未定义前，任何处置都会改变商户归属语义 |

## 5. 剩余风险与 DB 实测待补（工具盲区）

- **DB 侧未实测**（本单不连库，inventory §6 沿用）：`tenant_id` 列默认值、索引名集合（含 GORM 运行时
  创建）、唯一约束/外键/触发器。上述三项必须由 ops 在 dev / pre(`tuneloop_pre_snapshot`) / prod(`tuneloop`)
  只读回执补全；**回执不阻塞本单，但阻塞对应批次的 DDL 实施**。
- **静态扫描盲区**（inventory §8）：无表名 raw SQL、反射字段、动态列名不在扫描面；本单不重复实现。
- **`identity_refs` 不是放行依据**：它只用于排序与单批约束（高引用表单批），不得作为「可删列」判据
  （inventory §8 末尾四要件）。
- **`auto-scope` 静默失效风险**：`keep-with-reason` 与 `drop-candidate` 表在删列/保留前都必须确认
  `addTenantScope` 的列名来源（模型 gorm tag），否则租户过滤会静默失效（inventory §4.1）。
- **P2 实测行数与 inventory `identity_refs` 的漂移**：本文件 `identity_refs` 取 inventory 冻结值；
  `scripts/tenant-id-refscan.sh --tsv` 在当前树重跑会得到略高计数（开发期新增引用），漂移不改变裁定。
- **inventory §5 代码行号漂移（口径冲突 + 处置）**：inventory §5 把 `payment_sessions` 的活引用记为
  `backend/handlers/order.go:1784`，该行号在 #2642 清点时点正确（`git show 9e54a9079:backend/handlers/order.go`
  → 1784 = `First(&session)`）；#2643 合入后同文件插入 `refundOrderPoints`（#1947/#1983）等代码使行号后移约
  21 行。本文件 §2 按当前 base（`origin/develop@6027f0774` 与当前 `origin/develop` 一致）校正为
  `backend/handlers/order.go:1805-1806`（`var session models.PaymentSession` +
  `db.Where("out_trade_no = ? AND tenant_id = ?", ...).First(&session)`）。
  inventory 既有行按 D5 **不回写**；下游批次以本文件行号为准。

## 6. 复现

```bash
bash scripts/verify-2660.sh r1   # 矩阵完整性（41 行、表集合与 inventory 对账）
bash scripts/verify-2660.sh r2   # 裁定值域 / 空单元 / anchor 覆盖 / 语义类别
bash scripts/verify-2660.sh r3   # Owner 待决清单与 owner-decision 行一一对应
bash scripts/verify-2660.sh r4   # 只读边界（零 DDL、零代码改动）
```

*Model: DeepSeek V4.1 Flash 1017*
