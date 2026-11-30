# tenant_id P4 收尾验收报告（#2257 / P5）

> 生成口径：本文件的 §1/§2 由权威输入机械派生（universe 文件、inventory 矩阵、裁定文档、批 1 迁移数组、审计 §A5），§3 计数由 `scripts/verify-2257.sh` 现场重算比对。
> 权威来源：`docs/ops/tenant-id-p4-tables.txt`（53 行 live universe）、`docs/ops/tenant-id-p4-adjudication.md` §2（41 行裁定）、`backend/database/migrations/20261128002_tenant_id_p4_batch1.up.sql`（批 1 的 12 表）、`docs/ops/tenant-id-audit.md` §A5（18 条 / 38 个具名测试）。

## 0. 基线口径（现场可复现）

| 口径 | 命令 | 实测 |
|---|---|---:|
| backend `tenant_id` 字面量行 | `grep -rn "tenant_id" backend --include="*.go" --exclude="*_test.go" \| wc -l` | 602 |
| backend 命中文件数 | `grep -rln "tenant_id" backend --include="*.go" --exclude="*_test.go" \| wc -l` | 95 |
| backend `TenantID` 标识符行 | `grep -rn "TenantID" backend --include="*.go" --exclude="*_test.go" \| wc -l` | 788 |
| 模型 `json:"tenant_id"` 标签 | `grep -rn 'json:"tenant_id"' backend/models/*.go \| wc -l` | 52 |
| 前端 `tenant_id` 行（pc+mobile） | `grep -rn "tenant_id" frontend-pc/src frontend-mobile/src \| wc -l` | 25 |
| 前端 token（refscan 全局） | `bash scripts/tenant-id-refscan.sh --tsv` 的 `FRONTEND_REFS_GLOBAL` | 34 |

> 口径说明：§3 的残留计数是 **historical_baseline**（当前树实测）；§5 的 Epic 目标状态是 **target_semantics**（是否达成最终目标），两者不得混行断言（Decision Lock D5）。

## 1. 53 表处置状态矩阵

| table | class | 裁定 | 批次 | 承接单 | 当前列状态 | identity_refs | doc_refs |
|---|---|---|---|---|---|---:|---:|
| `appeals` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 7 | 11 |
| `audit_logs` | `redundant` | `keep-with-reason` | `B4` | #2717 | `tenant_id` | 6 | 9 |
| `bak_2211_order_payment_records` | `backup` | `batch1-renamed` | `done` | #2643 / #2718 | `tenant_id_deprecated` | 0 | 4 |
| `bak_2211_points_transactions` | `backup` | `batch1-renamed` | `done` | #2643 / #2718 | `tenant_id_deprecated` | 0 | 4 |
| `bak_2211_users` | `backup` | `batch1-renamed` | `done` | #2643 / #2718 | `tenant_id_deprecated` | 0 | 4 |
| `banners` | `anchor-candidate` | `keep-with-reason` | `B4` | #2717 | `tenant_id` | 1 | 5 |
| `brand_configs` | `metadata` | `batch1-renamed` | `done` | #2643 | `tenant_id_deprecated` | 0 | 5 |
| `categories` | `anchor-candidate` | `keep-with-reason` | `B4` | #2717 | `tenant_id` | 4 | 11 |
| `clients` | `anchor-candidate` | `keep-with-reason` | `B4` | #2717 | `tenant_id` | 1 | 9 |
| `damage_reports` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 4 | 8 |
| `deposits` | `anchor-candidate` | `drop-candidate` | `B2` | #2717 | `tenant_id` | 3 | 5 |
| `electronic_contracts` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 2 | 4 |
| `forwarding_sessions` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 7 | 4 |
| `instrument_loss_records` | `anchor-candidate` | `drop-candidate` | `B2` | #2717 | `tenant_id` | 1 | 3 |
| `instrument_media` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 16 | 11 |
| `instrument_photo_specs` | `metadata` | `batch1-renamed` | `done` | #2643 | `tenant_id_deprecated` | 0 | 3 |
| `instrument_promo_overrides` | `anchor-candidate` | `drop-candidate` | `B2` | #2717 | `tenant_id` | 3 | 4 |
| `instrument_properties` | `anchor-candidate` | `rename-org-anchor` | `B2` | #2717 | `tenant_id` | 3 | 6 |
| `instruments` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 60 | 23 |
| `inventory_transfers` | `redundant` | `batch1-renamed` | `done` | #2643 | `tenant_id_deprecated` | 0 | 5 |
| `invoice_applications` | `anchor-candidate` | `rename-org-anchor` | `B2` | #2717 | `tenant_id` | 7 | 5 |
| `leases` | `anchor-candidate` | `drop-candidate` | `B2` | #2717 | `tenant_id` | 5 | 7 |
| `maintenance_session_records` | `metadata` | `batch1-renamed` | `done` | #2643 | `tenant_id_deprecated` | 0 | 4 |
| `maintenance_sessions` | `redundant` | `batch1-renamed` | `done` | #2643 | `tenant_id_deprecated` | 0 | 4 |
| `maintenance_tickets` | `redundant` | `batch1-renamed` | `done` | #2643 | `tenant_id_deprecated` | 0 | 8 |
| `maintenance_workers` | `redundant` | `batch1-renamed` | `done` | #2643 | `tenant_id_deprecated` | 0 | 4 |
| `merchant_members` | `anchor-candidate` | `rename-org-anchor` | `B2` | #2717 | `tenant_id` | 14 | 17 |
| `merchant_pricing_configs` | `anchor-candidate` | `owner-decision` | `B5` | #2717 | `tenant_id` | 10 | 7 |
| `merchant_settlement_configs` | `anchor-candidate` | `drop-candidate` | `B2` | #2717 | `tenant_id` | 4 | 4 |
| `merchants` | `redundant` | `owner-decision` | `B5` | #2717 | `tenant_id` | 29 | 24 |
| `notifications` | `redundant` | `keep-with-reason` | `B4` | #2717 | `tenant_id` | 20 | 7 |
| `order_payment_allocations` | `metadata` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 0 | 2 |
| `order_payment_records` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 10 | 9 |
| `order_refund_records` | `anchor-candidate` | `rename-org-anchor` | `B2` | #2717 | `tenant_id` | 6 | 7 |
| `order_status_history` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 14 | 6 |
| `orders` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 39 | 21 |
| `ownership_certificates` | `redundant` | `batch1-renamed` | `done` | #2643 | `tenant_id_deprecated` | 0 | 6 |
| `payment_sessions` | `anchor-candidate` | `owner-decision` | `B5` | #2717 | `tenant_id` | 1 | 4 |
| `pending_orders` | `anchor-candidate` | `drop-candidate` | `B2` | #2717 | `tenant_id` | 1 | 5 |
| `points_transactions` | `anchor-candidate` | `keep-with-reason` | `B4` | #2717 | `tenant_id` | 9 | 8 |
| `properties` | `anchor-candidate` | `keep-with-reason` | `B4` | #2717 | `tenant_id` | 2 | 8 |
| `property_options` | `anchor-candidate` | `keep-with-reason` | `B4` | #2717 | `tenant_id` | 5 | 4 |
| `repair_requests` | `anchor-candidate` | `rename-org-anchor` | `B2` | #2717 | `tenant_id` | 37 | 11 |
| `roles` | `anchor-candidate` | `keep-with-reason` | `B4` | #2717 | `tenant_id` | 3 | 19 |
| `settlement_calculations` | `anchor-candidate` | `rename-org-anchor` | `B2` | #2717 | `tenant_id` | 3 | 5 |
| `site_images` | `metadata` | `batch1-renamed` | `done` | #2643 | `tenant_id_deprecated` | 0 | 5 |
| `site_members` | `anchor-candidate` | `owner-decision` | `B5` | #2717 | `tenant_id` | 26 | 31 |
| `sites` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 34 | 33 |
| `staff_invites` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 11 | 6 |
| `system_settings` | `anchor-candidate` | `keep-with-reason` | `B4` | #2717 | `tenant_id` | 39 | 9 |
| `technician_profiles` | `anchor-candidate` | `rename-org-anchor` | `B2` | #2717 | `tenant_id` | 15 | 14 |
| `technicians` | `redundant` | `drop-candidate` | `B3` | #2717 | `tenant_id` | 1 | 8 |
| `users` | `redundant` | `keep-with-reason` | `B4` | #2717 | `tenant_id` | 63 | 36 |

> 闭合：`12 done + 41 pending = 53`；`done` 的 12 表来自迁移 `20261128002` 的 `batch1 text[]`（其中 3 张 `bak_2211_*` 为 `class=backup` 的预生产备份表，同样已 rename）。
>
> **`backup-only`（Decision Lock D3）**：`bak_2211_users` / `bak_2211_points_transactions` / `bak_2211_order_payment_records` 三行为 `backup-only` —— 列已 rename 为 `tenant_id_deprecated`，但**不可逆 DROP 未获授权、未执行**（需 Owner 书面授权后在预生产执行，承接 `#2718`）；`tenant_id_deprecated` 观察期结束且获授权前不得 DROP。行级 `当前列状态` 仍记为物理列状态 `tenant_id_deprecated`（`r1` 的 `RETIRED_STATE_MATCH=12` 依赖该列取值），DROP 状态只由本注脚与 §6 登记，不写入该列。

## 2. A5 隔离矩阵复核

| ISO | 角色 | 场景 | 测试名 | 本次结果 |
|---|---|---|---|---|
| ISO-01 | 商户 A 管理员 | 维修服务单列表（共享 tenant） | `TestListMerchantRepairServices_SharedTenantNoLeak_2248` | PASS |
| ISO-02 | 商户 A 管理员 | 新建维修服务单 → 列表 → 员工可操作 | `TestCreateRepairService_WriteAnchoredToMerchantOrg_2248` | PASS |
| ISO-03 | 商户 B 管理员 | 删除 A 的直属成员 | `TestRemoveMember_SharedTenant_OrgAnchorAndIAMUnbind_2250` | PASS |
| ISO-04 | 商户 A 管理员 | 删除本商户成员（共享 tenant） | `TestRemoveMember_SharedTenant_OrgAnchorAndIAMUnbind_2250`（同上，同 ISO-03） | PASS |
| ISO-05 | 商户 A/B 管理员 | 定价配置读取/写入（共享 tenant） | `TestMerchantPricingConfig_SharedTenantIsolation_2251` | PASS |
| ISO-06 | 商户 A/B 管理员 | 维修设置（检查费/运费/赠点开关） | `TestRepairSettings_SharedTenantIsolation_2251` | PASS |
| ISO-07 | 商户 A/B 管理员 | 乐币策略列表/创建/跨商户更新 | `TestPointsPolicies_SharedTenantIsolation_2251` | PASS |
| ISO-08 | 商户 A/B 管理员 | 返点开关读取/写入 | `TestMerchantRebate_SharedTenantIsolation_2251` | PASS |
| ISO-09 | 商户 A/B 管理员 | 平台级 home_menu_config 写入/读取 | `TestHomeMenuConfig_PlatformLevel_2251` | PASS |
| ISO-10 | 平台管理员 | 创建商户员工/维修师 | `TestCreateUser_PlatformAdminRejected_2247` | PASS |
| ISO-11 | 商户管理员 | 创建维修师 | `TestCreateUser_MerchantAdminProfileAnchored_2247` | PASS |
| ISO-12 | 商户管理员 | 关联非 active / 非本商户用户为维修师 | `TestTechnicianProfileCreate_InactiveUserRejected_2247` | PASS |
| ISO-13 | 商户 A 管理员 | 跨商户维修服务单详情 / 转派 / 收货 / 结算 | `TestRepairService_LeafOrgScope_Isolation_2134`、`TestReassignRepairService_2229_Validation`、`TestAcceptRepair_OtherSite_Forbidden` | PASS |
| ISO-14 | 网点管理员 | 跨网点订单/乐器详情 | `TestIsolationMatrix_OrderDetail_CrossMerchant_ISO14` | PASS |
| ISO-15 | 顾客（零租户） | 下单/读取/我的订单 | `TestIsolationMatrix_CustomerZeroTenant_Chain_ISO15` | PASS |
| ISO-16 | 顾客 | 发票申请：伪造 `tenant_id=B`；跨商户订单合并 | `TestInvoiceSubmit_TenantDerivedFromOrders_2262` | PASS |
| ISO-17 | 商户 A/B 管理员 | 共享 tenant 下各自 webhook 配置 | `TestMerchantWebhook_LegacyKeyFallbackUnderScopedCtx_2262`、`TestMerchantWebhook_SharedTenantIsolation_2262` | PASS |
| ISO-18 | 商户/网点管理员、顾客 | B3 显式模式下的 repair / orders-instruments / membership 路由 | `TestRepairWrite_ExplicitScope_2276`、`TestRepairMoreWrites_ExplicitScope_2276`、`TestRepairAppeal_ExplicitScope_2276`、`TestInstrumentDetail_ExplicitScope_2276`、`TestInstrumentsWrite_ExplicitScope_2276`、`TestInstrumentMedia_ExplicitScope_2276`、`TestInstrumentMisc_ExplicitScope_2276`、`TestInstrumentsLeftovers_ExplicitScope_2276`、`TestInstrumentsLeftovers_MoreRoutes_2276`、`TestOrdersPickupAdmin_ExplicitScope_2276`、`TestOutboundAssessment_ExplicitScope_2276`、`TestOrdersByTradeNo_ExplicitScopeIsolation_2261`、`TestOrdersInstrumentsDelete_ExplicitScope_2261`、`TestMembershipWrite_ExplicitScope_2276`、`TestMerchantAdmin_SharedTenantOrgScope_2276`、`TestCreateSite_ExplicitScope_2276`、`TestSiteInvite_ExplicitScope_2276`、`TestMerchantList_PlatformAdmin_2276`、`TestExplicitTenantScopeOnly_2261` | PASS |

> 18 条 ISO、38 个具名测试由 `scripts/verify-2257.sh r4` 解析并在 r5 实跑（逐测试 `--- PASS`）。

## 3. 残留分桶登记

| bucket | 范围 | 命中数 | 承接单 | 清零条件 |
|---|---|---:|---|---|
| `backend-snake` | backend/**/*.go（非测试）中 tenant_id 字面量行 | 602 | #2717 | P4 批 2 起逐表 rename/drop 后归零 |
| `backend-camel` | backend/**/*.go（非测试）中 TenantID 标识符行 | 788 | #2717 | 与 backend-snake 同批（模型 tag + 结构体字段） |
| `backend-model-tag` | backend/models/*.go 的 json:"tenant_id" 标签 | 52 | #2717 | 41 表 B2–B5 改列后同批改 tag |
| `docs-spec-api` | docs/spec/api/api.md | 72 | #2717 | 随列状态逐表改写 |
| `docs-spec-database` | docs/spec/database/database.md | 46 | #2717 | 随列状态逐表改写 |
| `docs-spec-ui` | docs/spec/ui/ui.md | 4 | #2717 | 随列状态逐表改写 |
| `docs-cases` | docs/cases/** | 27 | #2717 | 随列状态逐表改写 |
| `docs-topics` | docs/topics/** | 11 | #2717 | 随列状态逐表改写 |
| `docs-ops-structural` | docs/ops/*.md 中非权威迁移记录（排除 5 份权威文件） | 22 | #2717 | 结构件（AGENTS.md/account-lifecycle）随批次同步后归零 |
| `docs-ops-authoritative` | 5 份权威迁移记录（audit / inventory / adjudication / backfill-p2 / payload-audit） | 238 | — | 保留原口径（历史事实，不改写） |
| `frontend-pc` | frontend-pc/src/** | 4 | #2717 | 随列状态同批停读 |
| `frontend-mobile` | frontend-mobile/src/** | 21 | #2717 | 随列状态同批停读 |
| `docs-other` | docs/en/** + docs/page_design/** + docs/spec/permissions.md（其余文档） | 18 | #2717 | 随列状态逐文件改写 |
| `docs-archive-evidence` | docs/archive/** + docs/evidence/**（历史证据，只登记不改写） | 2664 | — | 历史记录永久保留（不参与清零） |

> `REGISTRY_MATCH`：上表命中数 == `scripts/verify-2257.sh r2` 现场重算值；`docs-ops-authoritative` 与 `docs-archive-evidence` 为**只登记不清零**（历史事实）。

## 4. 环境 replay 汇总

| 环境 | 方法 | 命令 | 结果 | 承接单 |
|---|---|---|---|---|
| dev | 一次性 PG scratch schema 回放批 1 迁移（up→down→up）+ 38 个 ISO 测试实跑 | `bash scripts/verify-2257.sh r6` / `r5` | PASS | — |
| pre | ops 只读回执（AI 不连预生产） | 承接 #2664 | pending | #2664 |
| prod | ops 只读回执（AI 不连生产） | 承接 #2664 | pending | #2664 |

## 5. Epic 目标核销

| ID | 目标 | 状态 | 依据 | 承接单 |
|---|---|---|---|---|
| G1 | 归属唯一锚：商户 org 或 membership（merchant_members / site_members / technician_profiles） | `partial` | 批 1 已 rename 12 表（迁移 20261128002）；41 表裁定已完成（#2660 §2），B2–B5 零执行 | #2717 |
| G2 | 新建/写入使用数据归属，不使用创建者 JWT tid | `partial` | P2 已回填/核对 52 表（#2254）；代码侧 tenant 过滤退出与读写改写随 B2–B5 分批 | #2717 |
| G3 | 逐步停用并最终删除 tenant_id 列与索引（分表迁移，先 rename deprecated) | `pending` | 12/53 表已 rename 为 tenant_id_deprecated；41 表待 B2–B5；3 张 bak_2211_* 的 DROP 需 Owner 授权 | #2717（B2–B5）/#2718（bak_* DROP） |
| G4 | 全程保持隔离正确性（跨商户 / 跨网点 / 顾客） | `met` | §2 A5 矩阵 18 条 / 38 个具名测试本次实跑全绿（R5） | — |
| G5 | 约束：每阶段可独立回滚；删列前保留 tenant_id_deprecated | `met` | 批 1 迁移 up → down → up 幂等回放通过（R6）；回退路径 = 迁移 `20261128002_tenant_id_p4_batch1.down.sql`（`tenant_id_deprecated` → `tenant_id`），观察期与 `bak_2211_*` DROP 策略见 §1 注脚与 §6 登记（DROP 需 Owner 授权，承接 `#2718`） | #2718（bak_* DROP） |

> 反掩盖：backend 残留 > 0 时「删列」目标不得标 `met`（§5 G3 = `pending`）。

## 6. 工具盲区登记

- 静态扫描器看不到 DB 侧 DEFAULT / 索引名 / 约束 / 触发器（`#2660` §5 已登记，归 `#2664` 只读回执）；
- 无表名 raw SQL / 反射字段 / 动态列名不在 refscan 覆盖面（`#2642` inventory §8 已登记）；
- `frontend_refs` 在 refscan 中是**全局 token 计数**而非逐表归属，§1 不得把它当逐表依据；
- pre / prod 的实际列状态以 ops 回执（`#2664`）为准，本报告 §4 只登记 pending。
- **`bak_2211_*` 3 张预生产备份表（`bak_2211_users` / `bak_2211_points_transactions` / `bak_2211_order_payment_records`）= `backup-only`**：列已 rename 为 `tenant_id_deprecated`，**DROP 未授权、未执行**（不可逆 DDL，需 Owner 书面授权后在预生产执行，承接 `#2718`）；观察期结束且获授权前不得 DROP。§1 的行级 `当前列状态` 记录物理列状态，DROP 维度只在本条与 §1 注脚登记，禁止用 rename 完成冒充清理完成。
