## Accepted Plan (Rev 2)

Issue: #3181 — [Task] Compute instrument pricing from base rate and merchant config at read time
Checks-Index: v1
Tags: code:go, api-contract, doc, data-replay
[Core Update Required]

> **Rev 2 变更（needMore 补计划，root_cause: plan_gap）**：仅改 Evidence Contract 的 token 命名，**不改语义、不改期望值、不改矩阵行集合**。
> 原因：`scripts/contract-tokens.sh::granularity_conflict` 把「某 token 名是另一 token 名的前缀」判为聚合/分端混用，
> Rev 1 的 R4 / R10 命名撞前缀 → `INCONSISTENT_GRANULARITY`，`--lint-plan` / `--verify` 恒 FAIL（值本身全部正确：`VERIFY_MISS=0`/`VERIFY_MISMATCH=0`）。
>
> | 行 | Rev 1 名称 | Rev 2 名称 | 值（不变） |
> |---|---|---|---|
> | R4 | `CONFIG_HOT_EFFECT_BEFORE` | `CONFIG_HOT_BEFORE` | 1200 |
> | R10 | `PC_HINT_HOT` | `PC_HOT_EFFECT` | 1 |
> | R10 | `PC_HINT_ORDER_FROZEN` | `PC_ORDER_FROZEN` | 1 |
>
> 改名后各行 token 集合内无前缀关系（R4：`CONFIG_HOT_BEFORE` / `CONFIG_HOT_EFFECT` / `INSTRUMENT_ROW_TOUCHED`；
> R10：`PC_HINT` / `PC_HOT_EFFECT` / `PC_ORDER_FROZEN` / `PC_BUILD_EXIT` / `PC_ESLINT_EXIT`），`--lint-plan` 与 `--verify` 均可通过。
> `/work` 侧需同步改 `scripts/verify-3181.sh` r10 与 `backend/handlers/public_instruments_pricing_3181_test.go` 的 3 处 token 名并重跑 r1–r11；实现代码（backend / docs / PC）无需改动。

> **Analyze 上下文**（本轮 selector 输出）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,api-contract,doc,data-replay" --files "<本单 Files>" --list`
> → `light-heavy`、`verification-matrix`、`plan-completeness`、`api-path-check`、`contract-check`（5 个，含 3 个 baseline）。
> `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md`（无 `WARN:CHECK_UNKNOWN_TAG`）。
> 未选中的模块按「内联最小步骤」执行并显式记录：
> `SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：本单 `## Core Update` 逐文档列目标/现状/改动/原因，见下节）；
> `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：读时计算失败一律**回退默认模板**并 `log.Printf`，不得静默伪造价格；不可解析 → `pricing` 为 `{}`，禁止 500）；
> `SKIP:CHECK_NOT_SELECTED reachability`（内联：新逻辑入口只有 `GetPublicInstruments` / `GetPublicInstrumentByID` 两个公开路由，R1/R2/R4 均从生产路由出发断言）；
> `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：数据面行 R1/R8 用「预生产形态 fixture → 生产路由 → 行级值断言」覆盖，不引入 session/.rpt）。
> 本单在 light 节点只做只读核对，未执行 `go build/test`、`npm build/test`、全量 pre-ready。

## 现状核对（只读扫描 origin/develop 94d93eeba）

| 能力 | 现状 | 位置 |
|---|---|---|
| 列表读价 | `responseInstruments` 直接透出 `"pricing": instrument.Pricing`（**存量快照原文**，含冻结的旧 tiers） | `backend/handlers/public.go:289` |
| 详情读价 | 同样透出 `"pricing": instrument.Pricing` 快照 | `backend/handlers/public.go:420` |
| 详情展示价（对照） | `/pricing-v2` **已实时计算**：`resolveDailyRateCents` → `CalculatePricing(base, total, config, overrides, pricing)` | `backend/handlers/public.go:573-621`、`backend/handlers/pricing.go:557` |
| 计算链唯一实现 | `CalculatePricing`：override 生效 `daily_rent` → tiers 由 config×生效 base 派生 → deposit/shipping/overdue 回落 `pricing` JSONB | `backend/services/pricing.go:175-268` |
| 配置解析唯一实现 | `loadMerchantPricingConfigJSON`：缺行 → `defaultMerchantPricingConfigJSON`（内置 0/20/40% 模板） | `backend/handlers/pricing.go:440-458` |
| 已有列表侧读价链（未用于公共列表） | `instrumentListPriceFields(ctx, inst, configCache)`：pricing-v2 同链，但只投影 `resolved_daily_rate`/`deposit`/`deposit_reduced`/`overdue_daily_fee`（分），**不含 tiers** | `backend/handlers/pricing.go:460-545`；调用点 `backend/handlers/api.go:548`、`backend/handlers/instrument_import.go:254` |
| 首页卡片取价 | `getHomeDisplayPrice` → `getMinTierDailyRateYuan`：取 `pricing.tiers[].daily_rate`（元）最小正值，缺失回退 `daily_rate_cents/100` | `frontend-mobile/src/utils/pricing.js:6-19`、`frontend-mobile/src/utils/homeSort.js:90-100` |
| 排序价（SQL） | `ORDER BY` 的展示价同样取 **`pricing.tiers` 快照**最小值 → 修列表不改排序会立刻违反 #2355「显示价 == 排序价」 | `backend/handlers/public.go:87-135`、`:188` |
| 排序夹具 | 单租户、价格来源=`pricing.tiers` 快照；`display_price_yuan`/`sort_modes` 按快照序 | `backend/testdata/public_instruments_price_sort.json`、`backend/handlers/public_instruments_sort_3047_test.go` |
| 响应键集合锁 | 列表条目恰好 21 键，且断言 `daily_rate_cents == base_daily_rate` | `backend/handlers/public_instruments_n1_2451_test.go:229-265` |
| 单位契约锁 | `daily_rate_cents`（分）为展示权威；`pricing` JSONB 元语义 | `docs/spec/api/api.md:1770-1788` |
| 商户配置页 | `MerchantPricingConfig.jsx` 无「改动即时影响在售展示价」提示 | `frontend-pc/src/pages/admin/pricing/MerchantPricingConfig.jsx` |
| 另一条同族读路径（本单不做） | PC 顾客端 `/user/instruments` 从快照取 `daily_rent` 并按 `pricing->>'daily_rent'` 排序 | `backend/handlers/user_rental.go:149-220`、`:183` |

**结论**：Issue 正文三处不一致全部成立且根因唯一——**公共读路径把「派生值快照」当业务数据源**。详情页（`pricing-v2`）已是实时计算，列表（`pricing` 原文）不是；而**排序价**又是第三个消费者，同读快照。三者必须同批改成「`base_daily_rate` 列 + 当前商户配置」单一计算链，否则修完展示即刻出现「展示价 ≠ 排序价」新缺陷。

## 变更设计（实现前锁定）

### U1 读时计算：`pricing` 响应字段改为「按当前配置计算」

**新增读路径唯一入口**（`backend/handlers/pricing.go`，与 `instrumentListPriceFields` 共用同一计算链）：

```go
// batchMerchantPricingConfigs 一次 IN 查询取回本页 tenant 的配置；缺行回落内置默认模板。
func batchMerchantPricingConfigs(ctx context.Context, tenantIDs []string) (map[string]string, error)

// allMerchantPricingConfigs 一次全量查询（一行/商户，规模有界），供 sort 模式取每租户折扣。
func allMerchantPricingConfigs(ctx context.Context) (map[string]string, error)

// instrumentPricingView 读时计算的唯一实现：返回 canonical pricing JSON（元）与生效基准日租（分）。
func instrumentPricingView(inst *models.Instrument, configJSON string) (pricingJSON string, effectiveBaseCents int64)
```

`instrumentPricingView` 行为（顺序固定）：

1. `rate := resolveDailyRateCents(inst)`（`base_daily_rate` 列优先，其次 `pricing.daily_rent` 元语义）——与 `/pricing-v2` 同函数；
2. `rate <= 0` → 返回 `"{}"`（**不伪造价格**；卡片走 `daily_rate_cents=0` 的无价分支）；
3. `result := services.CalculatePricing(ToYuan(rate), totalPrice, configJSON, inst.PricingOverrides, inst.Pricing)`；
4. `instruments.deposit` 非 nil 即权威（含显式 `0`，口径同 #2437，与 `pricingResponseWithInstrument` 一致）；
5. 序列化为 **canonical 键集**（元语义，与 #3182 写入侧 canonical 键一致）：
   `base_daily_rate`（= 生效 base）、`daily_rent`（= 生效 base）、`tiers[]{days_max,daily_rate}`、`deposit`、`deposit_mode`、`overdue_daily_fee`、`shipping_fee`（仅 >0）；
6. `effectiveBaseCents = round(生效 base × 100)`。

**接线**：
- `GetPublicInstruments`：本页 tenant 去重后 **一次**批量取配置（`batchMerchantPricingConfigs`），逐行 `instrumentPricingView`，响应 `pricing` 写计算结果字符串；键集合与字段**不增不减**（仍 21 键）。
- `GetPublicInstrumentByID`：单行取配置（同一 batch helper，`tenantIDs=[tenant]`）→ 同一函数 → 与列表**逐字节相同**的 `pricing`。
- `instrumentListPriceFields` 改为消费 `services.CalculatePricing` 后同一投影（输出字段不变），保证 PC 库存列表 / 导出仍走同一条链。

`daily_rate_cents` / `base_daily_rate` 两个既有字段的**单位与来源不变**（分；前者 `resolveDailyRateCents`，后者列为原值），避免动 #1750/#2451 契约。

### U2 排序价同源：`ORDER BY` 用「生效 base × 租户折扣」

新增 `services.MaxTierDiscountPercent(configJSON string) int`（纯函数，与 `CalculatePricing` 的 tiers 解析同源，含 `config.defaults` 合并，clamp 0..100）。

`backend/handlers/public.go` 的排序片段由「快照 tiers 取最小」改为：

```
生效 base（元） = COALESCE(overrides.daily_rent>0, base_daily_rate/100, pricing.daily_rent>0)
折扣           = CASE tenant_id WHEN <t1> THEN <d1> ... ELSE <默认模板折扣=40> END
展示价（元）    = ROUND(生效 base × (100 - 折扣) / 100, 2)      -- 无 base → NULL（= 类 1 无价）
```

- 折扣值由 **Go 侧配置解析**（单一来源）得出，以绑定参数（`clause.OrderBy{Expression: clause.Expr{SQL, Vars}}`）注入，**不在 SQL 里重复解析 JSON 配置**；`ELSE` 分支 = 内置默认模板的 40%（缺配置行）。
- 数值守卫与 Go 对齐：`pricing.daily_rent` / `pricing_overrides.daily_rent` 只接受 **JSON number**（`jsonb_typeof(...)='number'`），不接受数字字符串（Go 的 `getFloat`/`getOverrideFloat` 同样只认 number）。
- 三段分段（类 0 有价可租 / 类 1 无价可租 / 类 2 非可租）与稳定序 `(sn,id)` **保持不变**；`sort` 缺省仍 `created_at DESC`、不过滤。
- 若 R8 出现「SQL 排序价与响应 payload 推导价 1 分偏差」，唯一允许的修法是让 `CalculatePricing` 的档位价改用数学等价的 `base*(100-d)/100`，**不得**放宽 SQL 的十进制 `ROUND(...,2)` 口径。

### U3 输入真值冲突裁定（Issue R3 → 目标语义）

Issue 验收建议 R3 写「施坦威（无 tiers 数据）列表价仍等于 base」。按决策 1/2 + 目标（派生值统一读时计算），「快照无 tiers」不再等于「展示无 tiers」：

- 只要有可解析 base，就按商户配置（缺配置行 → 内置默认模板）派生 tiers → 列表展示**最低档**（默认模板下 = base × 60%），与详情页档位表同源；
- 「无档位」只剩一种含义：**商户配置显式 `tiers: []`**（或 base 不可解析）。此时卡片回退 `daily_rate_cents/100`，价格 = base。

故 R3 的目标语义为 `target_semantics`：**无快照 tiers 的乐器也走同一计算链**（默认模板 → base×0.6），并额外用「配置 `tiers: []` → 回退 base」覆盖「回退分支仍存在」。此项写入 Decision Lock D2，`docs/topics/frontpage.md` 同步改口径。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §5.1 列表 / §5.1.1.1 排序 / §5.1.2 详情 | `pricing` 记为「JSONB 元语义，历史写入可能为分」；排序价第 1 条写「`pricing.tiers` 最小正值」 | 明确 `pricing` 是**读时计算产物**（canonical 键集 + 元语义 + `daily_rent`=生效 base），存量 JSONB 仅排查用途；排序价第 1 条改为「生效 base × 当前商户配置最大折扣」，并注明缺配置行 = 内置 0/20/40% 模板；详情与列表同源 | 价格语义是核心 API 契约，读源从「快照」变为「列+配置」 |
| `docs/topics/frontpage.md` §2.6 卡片价格语义 | 「卡片取 `pricing.tiers` 最小档」未说明 tiers 来源 | 补「tiers 由服务端读时按 `base_daily_rate` + 当前商户配置计算，配置变更即时生效；快照不参与」；同步排序价口径 | 首页价格口径文档 |
| `docs/spec/ui/ui.md` 首页卡片价格 / 定价策略页 | 未说明列表价与详情价同源、配置改动即时影响 | 补「列表最低档 = 详情档位表最低档（同源计算）」+「定价策略页提示：改动立即影响在售展示价，已创建订单价格冻结」 | UI 一致性口径 + 决策 2 的配置页提示 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 列表读时计算（预生产 CB-117 / CB-71 形态：base 2000 元 + 冻结旧 tiers） | `backend/handlers/public.go`、`backend/handlers/pricing.go`、`backend/handlers/public_instruments_pricing_3181_test.go` | `GET /api/public/instruments` | seed：`base_daily_rate=200000` 分、快照 tiers=135/114.75/101.25（CB-117）、205 系（CB-71）、配置 0/20/40% | backend | 两行响应 `pricing.tiers` 均为 `[{30,2000},{365,1600},{-1,1200}]`、`base_daily_rate=2000`、`daily_rent=2000`、卡片最低档=1200；`BASE_TIERS_MIN_YUAN=1200`、`SNAPSHOT_TIER_LEAK=0` | `bash scripts/verify-3181.sh r1` → `docs/evidence/3181/R1-list-computed.txt` |
| R2 详情与列表同源（同一乐器两个路由产出逐字节相同的 `pricing`） | `backend/handlers/public.go` | `GET /api/public/instruments`、`GET /api/public/instruments/:id` | 同一 fixture 乐器（R1 形态 + 手写 deposit 列） | backend | 两路由 `pricing` 字符串完全相等；`tiers`/`deposit`/`overdue_daily_fee` 三者相等；`DETAIL_LIST_PRICING_EQUAL=1` | `bash scripts/verify-3181.sh r2` → `docs/evidence/3181/R2-detail-same-source.txt` |
| R3 无快照 tiers 的乐器也走同一计算 + `tiers: []` 才回退 base（目标语义） | `backend/handlers/pricing.go`、`backend/handlers/public_instruments_pricing_3181_test.go` | `GET /api/public/instruments` | A：`pricing={"deposit":50000,"daily_rent":10000}`（施坦威形态）、无配置行；B：同 base，租户配置 `{"tiers":[]}` | backend | A：tiers=`[{30,100},{365,80},{-1,60}]`、卡片 60（= 详情档位表最低档）；B：tiers 为空、卡片=100（= base）；`NO_TIER_SNAPSHOT_COMPUTED=1`、`EMPTY_TIERS_FALLBACK_BASE=1` | `bash scripts/verify-3181.sh r3` → `docs/evidence/3181/R3-no-snapshot-tiers.txt` |
| R4 商户配置变更即时生效（乐器行零写入） | `backend/handlers/pricing.go`、`backend/handlers/public.go`、`backend/handlers/public_instruments_pricing_3181_test.go` | `GET /api/public/instruments` | 同一乐器 + `UPDATE merchant_pricing_configs` 把长期档 40%→30% | backend | 改后卡片最低档 1200→1400；乐器行 `base_daily_rate`/`pricing`/`updated_at` 三列与改前逐字节相同；`CONFIG_HOT_EFFECT=1400`、`INSTRUMENT_ROW_TOUCHED=0` | `bash scripts/verify-3181.sh r4` → `docs/evidence/3181/R4-config-hot.txt` |
| R5 手工值权威（deposit 列显式 0 / overrides 逾期 / pricing 运费） | `backend/handlers/pricing.go`、`backend/handlers/public_instruments_pricing_3181_test.go` | `GET /api/public/instruments/:id` | seed：`instruments.deposit=0`、`pricing_overrides={"overdue_daily_fee":33}`、`pricing={"shipping_fee":9,"overdue_daily_fee":7}` | backend | 响应 `pricing.deposit=0`（显式零押金）、`overdue_daily_fee=33`（override 优先）、`shipping_fee=9`；与同乐器 `/pricing-v2` 的三值一致（分制 0/3300/900）；`MANUAL_DEPOSIT=0`、`MANUAL_OVERDUE=33`、`MANUAL_SHIPPING=9`、`PV2_MATCH=1` | `bash scripts/verify-3181.sh r5` → `docs/evidence/3181/R5-manual-authority.txt` |
| R6 已创建订单价格冻结 | `backend/handlers/public.go`、`backend/handlers/public_instruments_pricing_3181_test.go` | `GET /api/public/instruments`（读）+ 订单行直读 | 先 seed 订单 `pricing_breakdown`，再改商户配置并访问列表 | backend | 订单 `pricing_breakdown` JSON 改前改后逐字节相同（`ORDER_SNAPSHOT_UNCHANGED=1`）；`ORDERS_WRITTEN_BY_READ_PATH=0` | `bash scripts/verify-3181.sh r6` → `docs/evidence/3181/R6-order-frozen.txt` |
| R7 负例：响应不得回吐存量快照 / 无 base 不伪造价格 | `backend/handlers/public.go`、`backend/handlers/public_instruments_pricing_3181_test.go` | `GET /api/public/instruments` | A：R1 形态（快照 101.25 vs 计算 1200）；B：无 base、`pricing={"tiers":[{"daily_rate":7}]}`（旧快照有价） | backend | A：响应内含 `1200` 且**不含** `101.25`/`114.75`/`135`；B：`pricing="{}"` 且 `daily_rate_cents=0`（不得借快照造出 7 元）；`SNAPSHOT_TIER_LEAK=0`、`FABRICATED_PRICE=0` | `bash scripts/verify-3181.sh r7` → `docs/evidence/3181/R7-negative-no-snapshot.txt` |
| R8 排序价与展示价同源（4 租户配置跨租户交错 + 快照不得影响排序） | `backend/handlers/public.go`、`backend/handlers/public_instruments_sort_3047_test.go`、`backend/testdata/public_instruments_price_sort.json` | `GET /api/public/instruments?sort=price_asc`、`?sort=price_desc` | 夹具租户：TA 无配置行（40%）、TB 0/5/10%（10%）、TC `tiers:[]`（0%）、TD `defaults.tiers` 40%；行含 override、冻结快照、无 base、archived | backend | 升/降序 id 序列逐字等于夹具 `sort_modes`（独立公式推导，不由实测回填）；逐件 SQL 排序价 == 响应 payload 推导价（`PRICE_MATCH=1`）；快照 tiers 与排序无关（`SNAPSHOT_SORT_LEAK=0`）；类 1/2 仍在尾段且不反序（`CLASS_SPLIT=1`、`STABLE_ORDER=1`） | `bash scripts/verify-3181.sh r8` → `docs/evidence/3181/R8-sort-same-source.txt` |
| R9 文档契约同步（api.md / frontpage.md / ui.md） | `docs/spec/api/api.md`、`docs/topics/frontpage.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-3181.sh r9` | 修后工作树文档快照 | 文档 | api.md 含「读时计算」「canonical 键集」「缺配置行=内置模板」「排序价=生效 base×配置折扣」；frontpage.md 含「配置变更即时生效 / 快照不参与」；ui.md 含「列表与详情同源」「定价策略页提示」；旧断言「`pricing` 历史写入可能为分——勿用于金额计算」不再作为展示口径（`DOC_STALE_CLAIM=0`） | `bash scripts/verify-3181.sh r9` → `docs/evidence/3181/R9-docs.txt` |
| R10 定价策略页提示（配置变更即时影响在售展示价） | `frontend-pc/src/pages/admin/pricing/MerchantPricingConfig.jsx` | `bash scripts/verify-3181.sh r10` | 页面源码结构断言 + PC 构建 + ESLint | PC | 页面含提示文案（「立即影响」+「在售」+「已创建订单」三要素），且**不**新增自写价格计算；`PC_HINT=1`、`PC_BUILD_EXIT=0`、`PC_ESLINT_EXIT=0` | `bash scripts/verify-3181.sh r10` → `docs/evidence/3181/R10-pc-hint.txt` |
| R11 回归与构建（既有 1750/2451/3047/2579 用例族 + 编译冒烟 + ESLint） | `backend/handlers/public_instruments_sort_3047_test.go`、`backend/handlers/public_instruments_pricing_3181_test.go`、`scripts/verify-3181.sh` | `bash scripts/verify-3181.sh r11` | 受影响用例族定向执行 + 仓编译冒烟 + PC/mobile lint | backend + PC + mobile | `REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`ESLINT_EXIT=0`、`JS_ROUND_PARITY=1`（`roundYuanHalfUpTwo` 与 SQL `ROUND(numeric,2)` 在夹具边界行一致） | `bash scripts/verify-3181.sh r11` → `docs/evidence/3181/R11-regression.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 租户 T1 配置 `{tiers:[{30,0},{365,20},{-1,40}]}`；乐器 CB117：`base_daily_rate=200000`、`pricing={"base_daily_rate":135,"daily_rent":135,"tiers":[{"days_max":30,"daily_rate":135},{"days_max":150,"daily_rate":114.75},{"days_max":-1,"daily_rate":101.25}]}`；乐器 CB71：`base_daily_rate=200000`、快照 tiers 205/184.5/164 | `GET /api/public/instruments?tenant=T1` | `docs/evidence/3181/R1-list-computed.txt` |
| R2 | 同 R1 的 CB117 + `instruments.deposit=30000`（分） | `GET /api/public/instruments` + `GET /api/public/instruments/:id` | `docs/evidence/3181/R2-detail-same-source.txt` |
| R3 | A：`base_daily_rate=10000`、`pricing={"deposit":50000,"daily_rent":10000}`、租户无配置行；B：`base_daily_rate=10000`、租户配置 `{"tiers":[]}` | `GET /api/public/instruments` | `docs/evidence/3181/R3-no-snapshot-tiers.txt` |
| R4 | 同 R1 的 CB117；先请求一次 → `UPDATE merchant_pricing_configs SET config` 长期档 30% → 再请求 | `GET /api/public/instruments` | `docs/evidence/3181/R4-config-hot.txt` |
| R5 | `instruments.deposit=0`、`pricing_overrides={"overdue_daily_fee":33}`、`pricing={"shipping_fee":9,"overdue_daily_fee":7}`、`base_daily_rate=12000` | `GET /api/public/instruments/:id` + `GET /api/public/instruments/:id/pricing-v2` | `docs/evidence/3181/R5-manual-authority.txt` |
| R6 | 订单行 `pricing_breakdown={"base_daily_rent":200000,"final_daily_rent":120000,...}` + 租户 T1 配置变更 | 列表路由读取（不写订单） | `docs/evidence/3181/R6-order-frozen.txt` |
| R7 | A：R1 形态；B：`base_daily_rate=NULL`、`pricing={"tiers":[{"daily_rate":7}]}` | `GET /api/public/instruments` | `docs/evidence/3181/R7-negative-no-snapshot.txt` |
| R8 | 夹具 20 行 × 4 租户（TA 缺配置行 / TB 10% / TC `tiers:[]` / TD `defaults.tiers` 40%）+ override 行 + 无 base 行 + archived 行 | `GET /api/public/instruments?sort=price_asc` 与 `?sort=price_desc` | `docs/evidence/3181/R8-sort-same-source.txt` |
| R9 | 修后工作树的三份文档 | 无运行时入口（grep 契约点） | `docs/evidence/3181/R9-docs.txt` |
| R10 | `MerchantPricingConfig.jsx` 修后快照 | PC「策略配置 → 定价策略」页 | `docs/evidence/3181/R10-pc-hint.txt` |
| R11 | 既有 #1750/#2451/#3047/#2579 夹具 + 新用例 | `scripts/verify-3181.sh r11` 内构建/编译冒烟/lint | `docs/evidence/3181/R11-regression.txt` |

### Assertions

- R1：`BASE_TIERS_MIN_YUAN=1200`、`BASE_TIERS_FULL=2000,1600,1200`、`CB71_TIERS_FULL=2000,1600,1200`、`SNAPSHOT_TIER_LEAK=0`。
  负例：响应出现 `101.25`/`114.75`/`135`/`205` 任一 → 判红。
- R2：`DETAIL_LIST_PRICING_EQUAL=1`、`DETAIL_DEPOSIT_YUAN=300`、`LIST_DEPOSIT_YUAN=300`。
  负例：两路由 `pricing` 字符串不相等 → 判红。
- R3：`NO_TIER_SNAPSHOT_COMPUTED=1`、`NO_TIER_SNAPSHOT_MIN=60`、`EMPTY_TIERS_FALLBACK_BASE=1`、`EMPTY_TIERS_MIN=100`。
  负例：无快照 tiers 的乐器仍展示 base（100）→ 判红（旧语义复活）；`tiers:[]` 租户被强行造出档位 → 判红。
- R4：`CONFIG_HOT_EFFECT=1400`、`CONFIG_HOT_BEFORE=1200`、`INSTRUMENT_ROW_TOUCHED=0`。
  负例：改配置后列表价不变 → 判红；乐器行三列任一变化 → 判红（违反决策 4「不做数据修复」）。
- R5：`MANUAL_DEPOSIT=0`、`MANUAL_OVERDUE=33`、`MANUAL_SHIPPING=9`、`PV2_MATCH=1`。
  负例：显式零押金被派生值覆盖成正数 → 判红；override 逾期被 `pricing` JSONB（7）压过 → 判红。
- R6：`ORDER_SNAPSHOT_UNCHANGED=1`、`ORDERS_WRITTEN_BY_READ_PATH=0`。
  负例：读列表后订单 `pricing_breakdown` 任一字节变化 → 判红。
- R7：`SNAPSHOT_TIER_LEAK=0`、`FABRICATED_PRICE=0`、`NO_BASE_PRICING_EMPTY=1`。
  负例：无 base 乐器响应仍带 `tiers`（借快照造价）→ 判红。
- R8：`PRICE_MATCH=1`、`SNAPSHOT_SORT_LEAK=0`、`CLASS_SPLIT=1`、`STABLE_ORDER=1`、`ASC_MATCH=1`、`DESC_MATCH=1`、`FIXTURE_TENANTS=4`。
  负例：任一行的排序位置等于「快照 tiers 最小价」推导的位置（而非计算价）→ 判红；`price_desc` 反转了类 1/2 → 判红。
- R9：`DOC_READ_TIME=1`、`DOC_CANONICAL_KEYS=1`、`DOC_SORT_FORMULA=1`、`DOC_FRONTPAGE_HOT=1`、`DOC_UI_SAME_SOURCE=1`、`DOC_UI_HINT=1`、`DOC_STALE_CLAIM=0`。
  负例：文档仍写「展示价 = `pricing.tiers` 最小正值」而未说明 tiers 为读时计算 → 判红。
- R10：`PC_HINT=1`、`PC_HOT_EFFECT=1`、`PC_ORDER_FROZEN=1`、`PC_BUILD_EXIT=0`、`PC_ESLINT_EXIT=0`。
  负例：提示文案缺「已创建订单不受影响」→ 判红；页面新增自写价格计算（`Math.round`/`tiers` 拼接）→ 判红。
- R11：`REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`ESLINT_EXIT=0`、`JS_ROUND_PARITY=1`。
  负例：任一既有用例族非 0（含 #2451 的 21 键锁、#2579 导出金额、#1750 分契约）→ 判红。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative：artifact 内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=`（P20）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3181.sh r1` | `docs/evidence/3181/R1-list-computed.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等） | `BASE_TIERS_MIN_YUAN=1200`、`BASE_TIERS_FULL=2000,1600,1200`、`CB71_TIERS_FULL=2000,1600,1200`、`SNAPSHOT_TIER_LEAK=0` | 响应残留快照档位（101.25/135/205）→ FAIL | dev |
| R2 | `bash scripts/verify-3181.sh r2` | `docs/evidence/3181/R2-detail-same-source.txt` | exit 0 + token 值相等 + 两路由 `pricing` 字符串相等 | `DETAIL_LIST_PRICING_EQUAL=1`、`DETAIL_DEPOSIT_YUAN=300`、`LIST_DEPOSIT_YUAN=300` | 详情与列表 `pricing` 不一致 → FAIL | dev |
| R3 | `bash scripts/verify-3181.sh r3` | `docs/evidence/3181/R3-no-snapshot-tiers.txt` | exit 0 + token 值相等 | `NO_TIER_SNAPSHOT_COMPUTED=1`、`NO_TIER_SNAPSHOT_MIN=60`、`EMPTY_TIERS_FALLBACK_BASE=1`、`EMPTY_TIERS_MIN=100` | 无快照 tiers 仍展示 base，或 `tiers:[]` 被造出档位 → FAIL | dev |
| R4 | `bash scripts/verify-3181.sh r4` | `docs/evidence/3181/R4-config-hot.txt` | exit 0 + token 值相等 + 乐器行列值前后快照对比 | `CONFIG_HOT_BEFORE=1200`、`CONFIG_HOT_EFFECT=1400`、`INSTRUMENT_ROW_TOUCHED=0` | 配置改动对列表价不生效，或乐器行被写入 → FAIL | dev |
| R5 | `bash scripts/verify-3181.sh r5` | `docs/evidence/3181/R5-manual-authority.txt` | exit 0 + token 值相等 + 与 `/pricing-v2` 三值一致 | `MANUAL_DEPOSIT=0`、`MANUAL_OVERDUE=33`、`MANUAL_SHIPPING=9`、`PV2_MATCH=1` | 手工值被派生值覆盖 → FAIL | dev |
| R6 | `bash scripts/verify-3181.sh r6` | `docs/evidence/3181/R6-order-frozen.txt` | exit 0 + token 值相等 + 订单 `pricing_breakdown` 前后 JSON 相等 | `ORDER_SNAPSHOT_UNCHANGED=1`、`ORDERS_WRITTEN_BY_READ_PATH=0` | 读列表写回订单快照 → FAIL | dev |
| R7 | `bash scripts/verify-3181.sh r7` | `docs/evidence/3181/R7-negative-no-snapshot.txt` | exit 0 + token 值相等 + 响应体 grep 负例 | `SNAPSHOT_TIER_LEAK=0`、`FABRICATED_PRICE=0`、`NO_BASE_PRICING_EMPTY=1` | 借快照造价或回吐快照档位 → FAIL | dev |
| R8 | `bash scripts/verify-3181.sh r8` | `docs/evidence/3181/R8-sort-same-source.txt` | exit 0 + token 值相等 + 夹具序列逐字匹配 | `PRICE_MATCH=1`、`SNAPSHOT_SORT_LEAK=0`、`CLASS_SPLIT=1`、`STABLE_ORDER=1`、`ASC_MATCH=1`、`DESC_MATCH=1`、`FIXTURE_TENANTS=4` | 排序价仍由快照 tiers 决定 → FAIL | dev |
| R9 | `bash scripts/verify-3181.sh r9` | `docs/evidence/3181/R9-docs.txt` | exit 0 + token 值相等（文档 grep 命中数） | `DOC_READ_TIME=1`、`DOC_CANONICAL_KEYS=1`、`DOC_SORT_FORMULA=1`、`DOC_FRONTPAGE_HOT=1`、`DOC_UI_SAME_SOURCE=1`、`DOC_UI_HINT=1`、`DOC_STALE_CLAIM=0` | 文档仍把「`pricing.tiers` 最小正值」当唯一取价口径且不提读时计算 → FAIL | dev |
| R10 | `bash scripts/verify-3181.sh r10` | `docs/evidence/3181/R10-pc-hint.txt` | exit 0 + token 值相等 + PC 构建/ESLint 退出码 0 | `PC_HINT=1`、`PC_HOT_EFFECT=1`、`PC_ORDER_FROZEN=1`、`PC_BUILD_EXIT=0`、`PC_ESLINT_EXIT=0` | 提示缺失或 PC 构建/ESLint 非 0 → FAIL | dev |
| R11 | `bash scripts/verify-3181.sh r11` | `docs/evidence/3181/R11-regression.txt` | exit 0 + token 值相等 + 用例族/构建/冒烟/lint 退出码 0 | `REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`ESLINT_EXIT=0`、`JS_ROUND_PARITY=1` | 既有 #2451 键锁 / #1750 分契约 / #2579 导出金额回归 → FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | 生产路由 + 真实测试库：固定 fixture → 响应 JSON 行级断言（预生产 CB-117/CB-71 形态） |
| R2 | backend | 同上，两路由响应逐字节对比 |
| R3 | backend | 同上（无快照 tiers / `tiers:[]` 两形态） |
| R4 | backend | 同上 + 配置行 UPDATE 前后 + 乐器行列值快照对比 |
| R5 | backend | 同上 + `/pricing-v2` 交叉校验（分制） |
| R6 | backend | 同上 + 订单行 `pricing_breakdown` 前后 JSON 相等 |
| R7 | backend | 负例总括：响应体 grep 快照值 + 无 base 形态 |
| R8 | backend | 夹具驱动排序契约（4 租户配置 + 独立公式推导的期望序列） |
| R9 | static | 文档契约点 grep |
| R10 | static | frontend-pc 无组件测试运行器（`package.json` 无 vitest/@testing-library），页面源码结构断言 + 构建 + ESLint；Owner 静态豁免见 Decision Lock D7 |
| R11 | backend | 受影响用例族定向执行 + 仓编译冒烟 + ESLint |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3181/R1-list-computed.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3181/R2-detail-same-source.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3181/R3-no-snapshot-tiers.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3181/R4-config-hot.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3181/R5-manual-authority.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3181/R6-order-frozen.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3181/R7-negative-no-snapshot.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3181/R8-sort-same-source.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3181/R9-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3181/R10-pc-hint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3181/R11-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|---|---|---|
| 端点注册（不新增/不改路由） | `backend/main.go:272-276`（`/public/instruments`、`/public/instruments/:id`、`/public/instruments/:id/pricing-v2`） | `bash scripts/api-endpoint-check.sh --check docs/evidence/3181/plan.md` → `UNKNOWN=0` |
| 计算链权威 | `backend/services/pricing.go:175-268`（`CalculatePricing`）、`:151-173`（`ParseInstrumentPricing`，元语义） | 本单不新增第二套折扣/押金公式；`MaxTierDiscountPercent` 与 `CalculatePricing` 的 tiers 解析同源（含 `defaults` 合并、`int()` 截断） |
| 配置权威 | `backend/handlers/pricing.go:440-458`（`loadMerchantPricingConfigJSON` + `defaultMerchantPricingConfigJSON`） | 缺配置行 = 内置 0/20/40% 模板；本单新增的批量读取必须复用同一默认值 |
| 既有契约锁 | `backend/handlers/public_instruments_n1_2451_test.go:229-265`（21 键 + `daily_rate_cents==base_daily_rate`）、`backend/handlers/instrument_price_contract_test.go:44-82`（#1750 分契约） | 本单**不**新增/删除响应键，`daily_rate_cents`/`base_daily_rate` 来源不变 → 两锁保持 |
| 排序夹具与用例 | `backend/testdata/public_instruments_price_sort.json`、`backend/handlers/public_instruments_sort_3047_test.go` | 夹具语义随本单翻转：价格来源从「快照 tiers」改为「生效 base × 租户折扣」；期望值由公式独立推导（禁止按实测回填） |
| 前端取价 | `frontend-mobile/src/utils/pricing.js:6-19`、`homeSort.js:90-100` | 前端零改动：仍读 `pricing.tiers[].daily_rate`（元）+ `daily_rate_cents/100` 回退，内容变为计算值 |
| Issue 实测样本 | Issue #3181 正文（预生产 CB-117：base 200000 分、快照 135/114.75/101.25；CB-71：205 系；施坦威：`pricing` 无 tiers） | 三形态逐条落成 R1/R1/R3 的 fixture 常量，断言值由公式推导（2000/1600/1200、100/80/60） |

**差异核对与损坏输入拒绝**

- `pricing` JSONB 非对象/为空/`null` → 仅影响 `daily_rent` 回退与手工值回落，**不得** 500；`instrumentPricingView` 走 `CalculatePricing` 的既有容忍路径。
- `pricing_overrides` 中 `daily_rent` 非 number（字符串/对象/布尔）→ Go 侧不生效；SQL 侧必须用 `jsonb_typeof(...)='number'` 同一判定，禁止「SQL 认字符串、Go 不认」的双口径。
- 商户配置 tier 的 `discount_percent` 越界（<0 或 >100）或非数值 → clamp 0..100 且与 `CalculatePricing` 的 `int(getFloat(...))` 截断一致；畸形 tiers 非数组 → 视为无档位。
- 配置行损坏（`config` 非法 JSON）→ 回退内置默认模板并 `log.Printf("[PublicInstruments] WARN: pricing config unreadable tenant=%s: %v")`，不静默伪造价格、不中断列表。
- 夹具损坏（缺键/未知 tenant/悬空 id）→ 用例判红（`FIXTURE_INTEGRITY=0`），不得跳过。

**工具盲区**

- 排序价在 SQL、展示价在 Go：两者一致性只能靠夹具逐件比对（R8）。运行期不存在「自动对齐」机制，故 R8 必须覆盖 4 种租户配置形态 + override + 无 base + 归档行。
- `go build`/`go test`/`npm build` 在 light 节点禁止执行；本单这些证据全部由 heavy worker 的 runner 产出。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|----------|----------|----------------|
| **D1** `pricing` 响应字段改为读时计算产物，canonical 键集 = `base_daily_rate` / `daily_rent`（=生效 base）/ `tiers[]{days_max,daily_rate}` / `deposit` / `deposit_mode` / `overdue_daily_fee` / `shipping_fee`（仅 >0），**元语义、JSON 字符串**（维持既有 wire type） | Architect（Issue 目标 + 决策 5） | 前端 `getMinTierDailyRateYuan` 同时接受字符串与对象；本单保持字符串可获得零客户端改造 | 已锁定：R1/R2/R7 同时断言内容与类型 |
| **D2** 语义权威 = `target_semantics`：只要有可解析 base 就派生 tiers（缺配置行 = 内置模板 40%），**「快照无 tiers」不再意味着「展示无 tiers」**（覆盖 Issue R3 的字面期望）；回退 base 仅发生在「配置显式 `tiers: []`」或 base 不可解析 | Architect（Issue 目标「派生值统一读时计算」+ 决策 1「列表展示最低档」） | 详情页 `pricing-v2` 现状已对无配置行乐器给出档位表（默认模板），列表若不派生就与详情永久分叉 | 已锁定：R3 两形态（默认模板 60 / `tiers:[]` 100）；R9 文档同步该口径 |
| **D3** 排序价 = `ROUND(生效 base × (100 - 租户最大折扣) / 100, 2)`；折扣由 Go 解析配置后以绑定参数注入 SQL；缺配置行 = 40%，配置 `tiers:[]` = 0% | Architect（#2355 红线「显示价 == 排序价」） | 展示价 tiers 的最小值恰为 `base×(100-maxDisc)/100`（`CalculatePricing` 逐档派生），故排序键与卡片价同源 | 未锁定则必须改为「SQL 全量解析配置 JSONB」，双口径风险更高 → 记录为已选定方案 |
| **D4** N+1 约束：列表页配置读取 = **一次** `IN` 查询；`sort` 模式额外**一次**全量配置查询（一行/商户，规模有界） | Architect（Issue 改动清单第 2 条） | 配置表 `tenant_id` 为唯一索引，全量扫描行数 = 商户数 | 已锁定：R11 断言查询次数不随 pageSize 线性增长（≤2 次配置查询/请求） |
| **D5** `daily_rate_cents`（= `resolveDailyRateCents`，分）与 `base_daily_rate`（列原值，分）**来源与单位不变** | Architect（#1750 / #2451 契约） | 有 base 时 tiers 恒存在 → 卡片不会走到 `daily_rate_cents` 回退；两字段仅作契约保留 | 已锁定：R11 中 #2451 的 21 键与 `daily_rate_cents==base_daily_rate` 断言必须保持绿 |
| **D6** 管理端（`GET /api/instruments` / `GET /api/instruments/:id`）**继续返回存量 `pricing` 原文** | Architect（Issue 非目标：不改写路径） | PC 乐器表单需读回存量 JSONB 才能原样回写；若改为计算值，保存会把派生值写回快照 | 已锁定：`## Out of Scope` 显式排除 |
| **D7** R10 采用 `evidence_type: static` 的 **UI static exemption（Owner 豁免）** | Architect（沿用 #3183 D7 / #2456 口径） | frontend-pc 无组件测试运行器（`package.json` 无 vitest/@testing-library）；本单只加一行提示文案，不新增控件与计算 | 未豁免则需先引入 PC 组件测试基建 → 会阻塞本单 |
| **D8** 不做：写路径统一/健壮性（#3182 / #3183）、存量数据回填、`/user/instruments`（PC 顾客端遗留路由）读路径、订单价格计算 | Architect（Issue 非目标 1/2/4） | 三条均已在本批其他 Issue 或明确排除项中 | 已锁定：见 `## Out of Scope` |

## Out of Scope

- **写路径统一（#3182）与写路径健壮性（#3183）**：本单只读不写；`pricing` 快照仍由写路径产出，业务读路径不再消费；
- **存量数据回填/迁移**：不重写任何 `instruments.pricing`（决策 4），旧快照自然失效；
- **管理端接口的 `pricing` 契约**（`GET /api/instruments`、`GET /api/instruments/:id`）：继续返回存量原文（D6），避免 PC 表单保存回写派生值；
- **`/user/instruments`（PC 顾客端遗留路由，无菜单入口）**：同样从快照取 `daily_rent` 并按 `pricing->>'daily_rent'` 排序，属同族缺口，但不在本 Issue 声明的改动清单内 → 由 Owner 在本批合并后决定是否并入（若需要，另立 Follow-up 并把本单 D3 的排序公式复用过去）；
- **订单价格与 `pricing_breakdown` 计算**：不修改；R6 只断言读路径不写订单；
- **`warehouse.go` 的逾期费读取**（`overdue_daily_fee` 手工值）与 `overdue 1.5×` 回退：不改；
- **前端 `frontend-mobile`**：零改动（仍消费 `pricing.tiers` / `daily_rate_cents`），仅 R11 做回归；
- **预生产 CB-117 / CB-71 真机抽查**：属发布后验证（见 AGENTS「发布后监控」），本单验收以 fixture 复现的同形态数值为准，不作为阻塞行。

### Workload

- Size: L
- Basis: 11 个证据行；11 个实现/文档文件（后端 3、测试 2 + 夹具 1、PC 1、文档 3、runner 1）；翻转既有排序夹具语义（20 行 × 4 租户）；API 读契约变更（`pricing` 语义）+ 排序契约变更；无 migration
- Confidence: medium（排序↔展示的十进制一致性依赖夹具逐件比对；`defaults.tiers` 形态需与 `CalculatePricing` 的合并语义对齐）

### Files（变更文件清单）

- `backend/handlers/public.go`
- `backend/handlers/pricing.go`
- `backend/services/pricing.go`
- `backend/handlers/public_instruments_pricing_3181_test.go`
- `backend/handlers/public_instruments_sort_3047_test.go`
- `backend/testdata/public_instruments_price_sort.json`
- `frontend-pc/src/pages/admin/pricing/MerchantPricingConfig.jsx`
- `scripts/verify-3181.sh`
- `docs/spec/api/api.md`
- `docs/topics/frontpage.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/3181/plan.md`
- `docs/evidence/3181/R1-list-computed.txt`
- `docs/evidence/3181/R2-detail-same-source.txt`
- `docs/evidence/3181/R3-no-snapshot-tiers.txt`
- `docs/evidence/3181/R4-config-hot.txt`
- `docs/evidence/3181/R5-manual-authority.txt`
- `docs/evidence/3181/R6-order-frozen.txt`
- `docs/evidence/3181/R7-negative-no-snapshot.txt`
- `docs/evidence/3181/R8-sort-same-source.txt`
- `docs/evidence/3181/R9-docs.txt`
- `docs/evidence/3181/R10-pc-hint.txt`
- `docs/evidence/3181/R11-regression.txt`
- `docs/evidence/3181/evidence.json`
- `docs/evidence/3181/pre-ready-3181.json`

*Model: DeepSeek V4.1 Flash 1017*

