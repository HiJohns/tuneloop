## Accepted Plan (Rev 1)

Issue: #3202 — [Follow-up] `GET /api/user/instruments` 与 `GET /api/user/instruments/:id` 读价改为读时计算（PC 顾客端）
Checks-Index: v1
Tags: code:go, api-contract, doc, data-replay
[Core Update Required]

> **Analyze 上下文**（本轮 selector 输出）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,api-contract,doc,data-replay" --files "backend/handlers/user_rental.go backend/handlers/pricing.go backend/handlers/user_instruments_pricing_3202_test.go backend/handlers/user_rental_test.go docs/spec/api/api.md scripts/verify-3202.sh" --list`
> → `light-heavy`、`verification-matrix`、`plan-completeness`、`api-path-check`、`contract-check`（5 个，含 3 个 baseline）。
> `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md`（无 `WARN:CHECK_UNKNOWN_TAG`）。
> 未选中的模块按「内联最小步骤」执行并显式记录：
> `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：配置读取失败 → 回退内置默认模板 + `log.Printf` WARN，禁止 500 / 禁止伪造价格）；
> `SKIP:CHECK_NOT_SELECTED reachability`（内联：新逻辑入口只有 `UserRentalHandler.ListInstruments` / `GetInstrument` 两个已注册路由，R1–R7 全部从生产路由出发断言）；
> `SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：见 `## Core Update`，逐文档列目标/现状/改动/原因）；
> `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：数据面行 R1/R3/R5 用「预生产形态 fixture → 生产路由 → 行级值断言」覆盖，不引入 session/.rpt）。
> 本轮在 light 节点只做只读核对（`gh issue view`、`git show/log/diff`、`grep`、`sed`、`api-endpoint-check.sh`），未执行 `go build/test`、`npm build/test`、全量 pre-ready、未创建 worktree。

## 现状核对（只读扫描 origin/develop，当前 HEAD `c4efa1967`）

| 能力 | 现状 | 位置 |
|---|---|---|
| 顾客端列表读价 | `services.ParseInstrumentPricing(inst.Pricing)` 直接取**存量快照** `daily_rent`/`deposit`；`pricing` 字段透出快照原文 | `backend/handlers/user_rental.go:150-231`（解析 `:196-215`） |
| 顾客端列表排序 | `ORDER BY pricing->>'daily_rent' ASC`（快照列级排序，`sort` 缺省 `price`） | `backend/handlers/user_rental.go:177-190` |
| 顾客端详情读价 | 同源快照解析，`daily_rent`/`weekly_rent`/`monthly_rent`/`deposit` 四个字段 | `backend/handlers/user_rental.go:235-278` |
| 周/月租派生 | 硬编码折扣：`daily*7*0.9` / `daily*30*0.8`，与商户配置无关 | `backend/handlers/user_rental.go:207-208`、`:265-266` |
| 公共列表/详情读价（已收口） | `instrumentPricingView` → `CalculatePricing(生效 base, 当前商户配置)`，`pricing` 为读时计算产物 | `backend/handlers/pricing.go:636-687` |
| 公共排序价 | `ROUND(生效base×(100-maxDisc)/100,2)`，折扣由 Go 解析配置后绑定注入 | `backend/handlers/public.go:155-195`、`backend/services/pricing.go:206-233` |
| 配置解析权威 | `loadMerchantPricingConfigJSON`：缺行 → 内置 0/20/40% 模板 | `backend/handlers/pricing.go:574-583` |
| 路由注册 | `authRequired.GET("/user/instruments")` / `("/user/instruments/:id")` | `backend/main.go:725-726` |
| PC 消费方 | 列表 `instrument.daily_rent` / `weekly_rent` / `monthly_rent`；详情同四字段 | `frontend-pc/src/pages/InstrumentListUser.jsx:212-219`、`frontend-pc/src/pages/InstrumentDetailUser.jsx:180-188` |
| #3181 明确排除本路径 | 「另一条同族读路径（本单不做）」+ Out of Scope | `docs/evidence/3181/plan.md:49`、`:268`、`:275` |

**结论**：Issue 正文 finding 成立且根因唯一——顾客端（PC）读路径仍把**派生值快照**当业务数据源，而公共列表/详情/排序已在 #3181 收口为「`base_daily_rate` + 当前商户配置」单一计算链。本单把该遗留读路径并入同一条链，**不新增第二套公式**。

## 变更设计（实现前锁定）

### U1 读路径单一实现：`instrumentPricingView` 拆出可复用「部件」

`backend/handlers/pricing.go` 新增结构体与函数（`instrumentPricingView` 退化为薄封装，公共路由输出**逐字节不变**）：

```go
// instrumentPricingParts_ 是读时计算的完整产物：canonical JSON + 派生字段。
type instrumentPricingParts_ struct {
    JSON               string // canonical pricing JSON（元语义，JSON 字符串）
    EffectiveBaseCents int64  // 生效基准日租（分）
    BaseDailyRate      float64 // 生效 base（元）
    Tiers              []services.TierPrice
    Deposit            float64
    DepositMode        string
    OverdueDailyFee    float64
    ShippingFee        float64
}

func instrumentPricingParts_(inst *models.Instrument, configJSON string) instrumentPricingParts_
func instrumentPricingView(inst *models.Instrument, configJSON string) (string, int64) // 既有签名，内部调用上面
```

新增两个**纯函数**（无 DB、无外部依赖，可单测）：

```go
// 档位日租：某一租期适用的每档日租（元）。
// 语义：取 days_max >= days 的最小 days_max 档；days_max < 0 视为无上限兜底；
// 无档位（配置 tiers: []）→ 回退生效 base。
func instrumentTierDailyRate(tiers []services.TierPrice, effectiveBase float64, days int) float64

// 展示价（起价）：最小正档位日租；无档位 → 生效 base；
// math.Round(v*100)/100（half-up 两位，与 SQL ROUND(numeric,2) 同口径）。
func instrumentDisplayDailyRate(tiers []services.TierPrice, effectiveBase float64) float64
```

### U2 `ListInstruments` 接线（`backend/handlers/user_rental.go`）

1. 配置：`configJSON, err := loadMerchantPricingConfigJSON(ctx, tenantID)`；失败 → `log.Printf("[UserInstruments] WARN: ...")` + `defaultMerchantPricingConfigJSON`（同公共路由口径），**不 500、不伪造价格**。单租户请求只查 1 次配置（**不是**每行一次）。
2. 逐行：`parts := instrumentPricingParts_(&instruments[i], configJSON)`；把**响应副本**的 `Pricing` 覆盖为 `parts.JSON`（被 embed 的 `models.Instrument` 原字段不变，仅响应）。
3. 四个价格字段（全部由 `parts` 派生，删除硬编码 `0.9`/`0.8`）：
   - `DailyRent = instrumentDisplayDailyRate(parts.Tiers, parts.BaseDailyRate)`（= 最低档日租 = 公共列表卡片价 = 排序键）
   - `WeeklyRent = round2(instrumentTierDailyRate(parts.Tiers, parts.BaseDailyRate, 7) * 7)`
   - `MonthlyRent = round2(instrumentTierDailyRate(parts.Tiers, parts.BaseDailyRate, 30) * 30)`
   - `Deposit = parts.Deposit`（`instruments.deposit` 非 nil 即权威，含显式 0）
4. 排序（`sort=price`，缺省值）：`discounts := map[string]int{tenantID: services.MaxTierDiscountPercent(configJSON)}` →
   `orderSQL, vars := publicInstrumentPriceSortOrderSQLWith(discounts, PublicInstrumentSortPriceAsc)` →
   `query.Clauses(clause.OrderBy{Expression: clause.Expr{SQL: orderSQL, Vars: vars}})`。
   - 复用 #3181 的唯一表达式（三段分段 + 稳定序 `sn,id`），**不在 SQL 里重复解析配置 JSON**；
   - `Count` 必须在**未附加 ORDER BY** 的 session（`query.Session(&gorm.Session{})`）上先执行，避免聚合查询携带绑定序；
   - `sort=distance` / `sort=rating` 维持现状（无 ORDER BY），不新增 `sort` 取值。

### U3 `GetInstrument` 接线

同一 `parts`：`Pricing` 覆盖为 `parts.JSON`，`DailyRent` / `WeeklyRent` / `MonthlyRent` / `Deposit` 与 U2 **同一表达式**。列表与详情对同一乐器返回**逐字节相同**的 `pricing` 字符串（与公共列表/详情也逐字节相同）。

### U4 语义翻转：既有断言同批修改（强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/user_rental_test.go:118` | `daily_rent == 12.5`（快照原值直出） | `daily_rent == 7.5`（默认模板最低档 = 12.5×(100−40)/100） | `daily_rent` 语义从「快照价」翻转为「读时计算的最低档展示价」（D1） |
| `backend/handlers/user_rental_test.go:119` | `deposit == 600` | 保持 `600`（不翻转） | 手工值权威：`pricing.deposit=600` 经 `CalculatePricing` 回落仍为 600 |
| `backend/handlers/user_rental_test.go:22-84`（`TestListUserInstruments`） | 仅断言 `code/total/len` | 保持（无价格断言） | 无价格语义，无需翻转 |

> 该 fixture 的 `Pricing` 无 `base_daily_rate`，`resolveDailyRateCents` 回退 `pricing.daily_rent=12.5` → 默认模板 0/20/40% 档位 `12.5 / 10 / 7.5` → 最低档 7.5。翻转后的期望值由同一计算链推导，**不是**按实测回填。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md`（新增 §5.1.5「顾客端乐器浏览（PC 顾客域）」） | 全文**没有** `GET /api/user/instruments` 条目（`grep -rn "user/instruments" docs/spec/` 无命中）；仅 `docs/cases/lease.md:180-181` 作为关联 API 列出 | 新增接口条目：查询参数（`category_id`/`site_id`/`level`/`status`/`sort`/`page`/`pageSize`）；响应字段 `pricing`（**读时计算产物**，canonical 键集同 §5.1.1 #3181 口径）、`daily_rent`（**最低档日租 = 展示价，元**，与 `GET /api/public/instruments` 卡片价及 `sort=price` 排序键同值）、`weekly_rent`（7 天档日租×7）、`monthly_rent`（30 天档日租×30）、`deposit`（元，手工值权威）、`base_daily_rate`（分，列原值）；明确「`instruments.pricing` 快照仅排查用途，不得作为读源」「缺配置行 = 内置 0/20/40% 模板」「已创建订单按 `pricing_breakdown` 冻结」 | 该路由读价语义从快照改为读时计算，属核心 API 契约变更；文档当前完全缺失，不补则实现无处对账 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 列表读时计算（预生产 CB-117 / CB-71 形态：`base_daily_rate=200000` 分 + 冻结旧 tiers 135 / 205 系） | `backend/handlers/user_rental.go`、`backend/handlers/pricing.go`、`backend/handlers/user_instruments_pricing_3202_test.go` | `GET /api/user/instruments` | 租户 T1 无配置行（内置 0/20/40%）；两行乐器快照 tiers 分别为 135/114.75/101.25 与 205/184.5/164 | backend | 两行 `daily_rent` 均为 1200（整数元，不再是快照 135 / 205），`pricing.tiers` 为 1200/1600/2000；`LIST_CB117_DAILY=1200`、`LIST_CB71_DAILY=1200`、`LIST_TIER_MIN=1200`、`LIST_TIER_MID=1600`、`LIST_TIER_MAX=2000`、`LIST_SNAPSHOT_LEAK=0` | `bash scripts/verify-3202.sh r1` → `docs/evidence/3202/R1-list-computed.txt` |
| R2 三条读路径同源（顾客端列表 / 顾客端详情 / 公共列表 / 公共详情） | `backend/handlers/user_rental.go`、`backend/handlers/pricing.go` | `GET /api/user/instruments`、`GET /api/user/instruments/:id`、`GET /api/public/instruments`（`tenant=T1`）、`GET /api/public/instruments/:id` | 同一 fixture 乐器（CB-117 形态 + `instruments.deposit=30000` 分） | backend | 四个响应中 `pricing` 字符串两两相等；顾客端 `daily_rent` == 公共列表最低档 1200；`DETAIL_LIST_PRICING_EQUAL=1`、`USER_PUBLIC_PRICING_EQUAL=1`、`USER_DAILY_EQ_PUBLIC_MIN=1`、`PUBLIC_MIN_TIER=1200` | `bash scripts/verify-3202.sh r2` → `docs/evidence/3202/R2-same-source.txt` |
| R3 排序价与展示价同源（快照序与计算序刻意相反） | `backend/handlers/user_rental.go`、`backend/handlers/user_instruments_pricing_3202_test.go` | `GET /api/user/instruments?sort=price` | 三行：`sort-a` base 1000 元/快照 900；`sort-b` base 2000 元/快照 205；`sort-n` 无 base、快照仅 tiers（不可解析 base） | backend | 位置序为 `sort-a`(0, 600) → `sort-b`(1, 1200) → `sort-n`(2, 无价排尾)；按快照推导的序（b 先于 a）判红；`SORT_POS_A=0`、`SORT_POS_B=1`、`SORT_POS_N=2`、`SNAPSHOT_SORT_LEAK=0`、`NO_PRICE_LAST=1` | `bash scripts/verify-3202.sh r3` → `docs/evidence/3202/R3-sort-same-source.txt` |
| R4 商户配置变更即时生效（乐器行零写入） | `backend/handlers/user_rental.go`、`backend/handlers/pricing.go` | `GET /api/user/instruments`、`GET /api/user/instruments/:id` | 同一乐器 + `UPDATE merchant_pricing_configs` 把长期档 40% → 30% | backend | 改后最低档 1200 → 1400（列表与详情同时生效）；乐器行 `base_daily_rate`/`pricing`/`updated_at` 前后逐字节相同；`CONFIG_HOT_BEFORE=1200`、`CONFIG_HOT_AFTER=1400`、`INSTRUMENT_ROW_TOUCHED=0` | `bash scripts/verify-3202.sh r4` → `docs/evidence/3202/R4-config-hot.txt` |
| R5 手工值权威 + 周/月租按档位派生（删除硬编码 0.9/0.8） | `backend/handlers/user_rental.go`、`backend/handlers/pricing.go`、`backend/handlers/user_instruments_pricing_3202_test.go` | `GET /api/user/instruments/:id` | `instruments.deposit=0`（显式零押金）、`pricing_overrides={"overdue_daily_fee":33}`、`pricing={"shipping_fee":9,"overdue_daily_fee":7}`、`base_daily_rate=200000`、配置 0/20/40% | backend | `pricing.deposit=0`、`overdue_daily_fee=33`、`shipping_fee=9`；`weekly_rent=14000`（7 天档 2000×7）、`monthly_rent=60000`（30 天档 2000×30）；源码不再含 0.9 / 0.8 折扣常数；`MANUAL_DEPOSIT=0`、`MANUAL_OVERDUE=33`、`MANUAL_SHIPPING=9`、`TIER_WEEKLY=14000`、`TIER_MONTHLY=60000`、`RAW_RATIO_LEFTOVER=0` | `bash scripts/verify-3202.sh r5` → `docs/evidence/3202/R5-manual-tier.txt` |
| R6 已创建订单价格冻结 / 读路径不写订单 | `backend/handlers/user_rental.go`、`backend/handlers/user_instruments_pricing_3202_test.go` | `GET /api/user/instruments`（读）+ 订单行直读 | 先 seed 订单 `pricing_breakdown`，再改商户配置并访问列表与详情 | backend | 订单 `pricing_breakdown` 与 `updated_at` 前后逐字节相同；订单行数不变；`ORDER_SNAPSHOT_UNCHANGED=1`、`ORDERS_WRITTEN=0` | `bash scripts/verify-3202.sh r6` → `docs/evidence/3202/R6-order-frozen.txt` |
| R7 负例：无 base 不借快照造价 / 响应不回吐快照值 | `backend/handlers/user_rental.go`、`backend/handlers/pricing.go` | `GET /api/user/instruments`、`GET /api/user/instruments/:id` | A：无 `base_daily_rate`、`pricing={"tiers":[{"days_max":30,"daily_rate":7}]}`（旧快照有价）；B：R1 的 CB-117 快照值 | backend | A：`daily_rent=0`、`pricing="{}"`（不得借快照造出 7 元 / 7×7 周租）；B：两响应体不含 135 / 114.75 / 101.25 / 205；`NO_BASE_DAILY=0`、`NO_BASE_PRICING_EMPTY=1`、`SNAPSHOT_PRICE_LEAK=0` | `bash scripts/verify-3202.sh r7` → `docs/evidence/3202/R7-negative-no-snapshot.txt` |
| R8 回归与构建（既有顾客端用例族 + 编译冒烟 + `go build ./...`） | `backend/handlers/user_rental_test.go`、`backend/handlers/user_instruments_pricing_3202_test.go`、`scripts/verify-3202.sh` | `bash scripts/verify-3202.sh r8` | 定向用例族（`TestListUserInstruments` / `TestGetUserInstrumentDetail` / `TestCreateRentalOrder` / `TestIntegration_Scenario1_RentalClosedLoop`）+ `go build ./...` + 全包编译冒烟 | backend | 三个退出码全 0（含 U4 翻转后的 `TestGetUserInstrumentDetail`）；`REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | `bash scripts/verify-3202.sh r8` → `docs/evidence/3202/R8-regression.txt` |
| R9 文档契约同步（`api.md` 新增顾客端读价条目） | `docs/spec/api/api.md` | `bash scripts/verify-3202.sh r9` | 修后工作树文档快照 | 文档 | §5.1.5 含「读时计算」「`daily_rent` = 最低档展示价」「`weekly_rent`/`monthly_rent` 按 7/30 天档位派生」「`sort=price` 与展示价同源」；不再出现「快照即读源」的旧表述；`DOC_USER_READ_TIME=1`、`DOC_DAILY_IS_DISPLAY=1`、`DOC_TIER_WEEKLY=1`、`DOC_SORT_FORMULA=1`、`DOC_STALE_CLAIM=0` | `bash scripts/verify-3202.sh r9` → `docs/evidence/3202/R9-docs.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 租户 T1（`merchant_pricing_configs` 无行 → 内置 0/20/40%）；`CB-117`：`base_daily_rate=200000`、`pricing={"base_daily_rate":135,"daily_rent":135,"tiers":[{"days_max":30,"daily_rate":135},{"days_max":150,"daily_rate":114.75},{"days_max":-1,"daily_rate":101.25}]}`；`CB-71`：`base_daily_rate=200000`、快照 tiers 205/184.5/164 | `GET /api/user/instruments?page=1&pageSize=10&sort=price` | `docs/evidence/3202/R1-list-computed.txt` |
| R2 | 同 R1 的 `CB-117` + `instruments.deposit=30000`（分） | `GET /api/user/instruments`、`GET /api/user/instruments/:id`、`GET /api/public/instruments?tenant=T1`、`GET /api/public/instruments/:id` | `docs/evidence/3202/R2-same-source.txt` |
| R3 | 三行：`sort-a`（`base_daily_rate=100000`、快照 `daily_rent=900`）、`sort-b`（`base_daily_rate=200000`、快照 `daily_rent=205`）、`sort-n`（`base_daily_rate=NULL`、`pricing={"tiers":[{"days_max":30,"daily_rate":7}]}`）；均 `stock_status=available`、同租户 T1 | `GET /api/user/instruments?sort=price` | `docs/evidence/3202/R3-sort-same-source.txt` |
| R4 | 同 R1 的 `CB-117`；先请求一次 → `UPDATE merchant_pricing_configs SET config`（长期档 30%）→ 再请求列表与详情 | `GET /api/user/instruments` + `GET /api/user/instruments/:id` | `docs/evidence/3202/R4-config-hot.txt` |
| R5 | `base_daily_rate=200000`、`instruments.deposit=0`、`pricing_overrides={"overdue_daily_fee":33}`、`pricing={"shipping_fee":9,"overdue_daily_fee":7}`、配置 0/20/40% | `GET /api/user/instruments/:id` | `docs/evidence/3202/R5-manual-tier.txt` |
| R6 | R1 的 `CB-117` + 订单行 `pricing_breakdown={"base_daily_rent":200000,"final_daily_rent":120000,"total_rent":120000}` + 配置变更 | 读路由（列表 + 详情）触发，不写订单 | `docs/evidence/3202/R6-order-frozen.txt` |
| R7 | A：`base_daily_rate=NULL`、`pricing={"tiers":[{"days_max":30,"daily_rate":7}]}`；B：R1 的 `CB-117` | `GET /api/user/instruments` + `GET /api/user/instruments/:id` | `docs/evidence/3202/R7-negative-no-snapshot.txt` |
| R8 | 既有顾客端用例族（`TestListUserInstruments` / `TestGetUserInstrumentDetail`（U4 翻转后）/ `TestCreateRentalOrder` / `TestIntegration_Scenario1_RentalClosedLoop`）+ 仓编译冒烟 | `scripts/verify-3202.sh r8` 内的定向测试 / 构建 / 冒烟 | `docs/evidence/3202/R8-regression.txt` |
| R9 | 修后工作树的 `docs/spec/api/api.md` | 无运行时入口（grep 契约点） | `docs/evidence/3202/R9-docs.txt` |

### Assertions

- R1：`LIST_CB117_DAILY=1200`、`LIST_CB71_DAILY=1200`、`LIST_TIER_MIN=1200`、`LIST_TIER_MID=1600`、`LIST_TIER_MAX=2000`、`LIST_SNAPSHOT_LEAK=0`。
  负例：响应出现 135 / 114.75 / 101.25 / 205 任一快照档位 → 判红；`daily_rent` 等于生效 base（2000）而非最低档（1200）→ 判红（D1）。
- R2：`DETAIL_LIST_PRICING_EQUAL=1`、`USER_PUBLIC_PRICING_EQUAL=1`、`USER_DAILY_EQ_PUBLIC_MIN=1`、`PUBLIC_MIN_TIER=1200`。
  负例：四响应中任一 `pricing` 字符串不相等 → 判红；顾客端 `daily_rent` ≠ 公共列表最低档 → 判红。
- R3：`SORT_POS_A=0`、`SORT_POS_B=1`、`SORT_POS_N=2`、`SNAPSHOT_SORT_LEAK=0`、`NO_PRICE_LAST=1`。
  负例：返回顺序等于按快照 `daily_rent`（205 → 900）推导的序（`sort-b` 在位置 0）→ 判红；无价行不在末位 → 判红。
- R4：`CONFIG_HOT_BEFORE=1200`、`CONFIG_HOT_AFTER=1400`、`INSTRUMENT_ROW_TOUCHED=0`。
  负例：改配置后列表或详情价不变 → 判红；乐器行三列任一变化 → 判红。
- R5：`MANUAL_DEPOSIT=0`、`MANUAL_OVERDUE=33`、`MANUAL_SHIPPING=9`、`TIER_WEEKLY=14000`、`TIER_MONTHLY=60000`、`RAW_RATIO_LEFTOVER=0`。
  负例：显式零押金被派生值覆盖成正数 → 判红；`overdue_daily_fee` 取快照 7 而非 override 33 → 判红；`weekly_rent` 仍等于 `daily×7×0.9`（7560）→ 判红。
- R6：`ORDER_SNAPSHOT_UNCHANGED=1`、`ORDERS_WRITTEN=0`。
  负例：读列表/详情后订单 `pricing_breakdown` 或 `updated_at` 变化 → 判红。
- R7：`NO_BASE_DAILY=0`、`NO_BASE_PRICING_EMPTY=1`、`SNAPSHOT_PRICE_LEAK=0`。
  负例：无 base 乐器响应 `pricing` 非 `{}` 或 `daily_rent` 大于 0（借快照造价）→ 判红。
- R8：`REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`。
  负例：任一用例族非 0（尤其 U4 翻转后的 `TestGetUserInstrumentDetail` 仍断言 12.5）→ 判红。
- R9：`DOC_USER_READ_TIME=1`、`DOC_DAILY_IS_DISPLAY=1`、`DOC_TIER_WEEKLY=1`、`DOC_SORT_FORMULA=1`、`DOC_STALE_CLAIM=0`。
  负例：文档仍写「`pricing` 即 `instruments.pricing` 快照」或未说明 `daily_rent` 为最低档展示价 → 判红。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative：artifact 内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=`（P20）。

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | 生产路由 + 一次性测试库：固定 fixture → 响应 JSON 行级断言（预生产 CB-117/CB-71 形态） |
| R2 | backend | 同上，四路由响应逐字节对比 |
| R3 | backend | 同上（夹具驱动排序契约，期望序由公式独立推导） |
| R4 | backend | 同上 + 配置行 UPDATE 前后 + 乐器行列值快照对比 |
| R5 | backend | 同上 + 源码结构断言（硬编码折扣常数已删除） |
| R6 | backend | 同上 + 订单行 `pricing_breakdown` / `updated_at` 前后相等 |
| R7 | backend | 负例总括：无 base 形态 + 响应体 grep 快照值 |
| R8 | backend | 受影响用例族定向执行 + `go build ./...` + 编译冒烟 |
| R9 | static | 文档契约点 grep（无运行时入口） |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3202.sh r1` | `docs/evidence/3202/R1-list-computed.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等） | `LIST_CB117_DAILY=1200`、`LIST_CB71_DAILY=1200`、`LIST_TIER_MIN=1200`、`LIST_TIER_MID=1600`、`LIST_TIER_MAX=2000`、`LIST_SNAPSHOT_LEAK=0` | 响应残留快照档位（135/114.75/101.25/205）或 `daily_rent` 等于生效 base → FAIL | dev |
| R2 | `bash scripts/verify-3202.sh r2` | `docs/evidence/3202/R2-same-source.txt` | exit 0 + token 值相等 + 四路由 `pricing` 字符串相等 | `DETAIL_LIST_PRICING_EQUAL=1`、`USER_PUBLIC_PRICING_EQUAL=1`、`USER_DAILY_EQ_PUBLIC_MIN=1`、`PUBLIC_MIN_TIER=1200` | 顾客端与公共路由 `pricing` 不一致 → FAIL | dev |
| R3 | `bash scripts/verify-3202.sh r3` | `docs/evidence/3202/R3-sort-same-source.txt` | exit 0 + token 值相等 + 位置序断言 | `SORT_POS_A=0`、`SORT_POS_B=1`、`SORT_POS_N=2`、`SNAPSHOT_SORT_LEAK=0`、`NO_PRICE_LAST=1` | 顺序由快照 `daily_rent` 决定（`SORT_POS_B` 变 0）或无价行不在末位 → FAIL | dev |
| R4 | `bash scripts/verify-3202.sh r4` | `docs/evidence/3202/R4-config-hot.txt` | exit 0 + token 值相等 + 乐器行列值前后对比 | `CONFIG_HOT_BEFORE=1200`、`CONFIG_HOT_AFTER=1400`、`INSTRUMENT_ROW_TOUCHED=0` | 配置改动对顾客端价不生效或乐器行被写入 → FAIL | dev |
| R5 | `bash scripts/verify-3202.sh r5` | `docs/evidence/3202/R5-manual-tier.txt` | exit 0 + token 值相等 + 源码无硬编码折扣 | `MANUAL_DEPOSIT=0`、`MANUAL_OVERDUE=33`、`MANUAL_SHIPPING=9`、`TIER_WEEKLY=14000`、`TIER_MONTHLY=60000`、`RAW_RATIO_LEFTOVER=0` | 手工值被派生值覆盖，或周/月租仍用 0.9/0.8 常数 → FAIL | dev |
| R6 | `bash scripts/verify-3202.sh r6` | `docs/evidence/3202/R6-order-frozen.txt` | exit 0 + token 值相等 + 订单行前后 JSON 相等 | `ORDER_SNAPSHOT_UNCHANGED=1`、`ORDERS_WRITTEN=0` | 读路由改写订单 `pricing_breakdown` 或新增订单行 → FAIL | dev |
| R7 | `bash scripts/verify-3202.sh r7` | `docs/evidence/3202/R7-negative-no-snapshot.txt` | exit 0 + token 值相等 + 响应体 grep 负例 | `NO_BASE_DAILY=0`、`NO_BASE_PRICING_EMPTY=1`、`SNAPSHOT_PRICE_LEAK=0` | 无 base 仍造出价格或回吐快照值 → FAIL | dev |
| R8 | `bash scripts/verify-3202.sh r8` | `docs/evidence/3202/R8-regression.txt` | exit 0 + token 值相等 + 三个退出码 0 | `REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 既有用例族（含 U4 翻转）非 0 或构建失败 → FAIL | dev |
| R9 | `bash scripts/verify-3202.sh r9` | `docs/evidence/3202/R9-docs.txt` | exit 0 + token 值相等（文档 grep 命中数） | `DOC_USER_READ_TIME=1`、`DOC_DAILY_IS_DISPLAY=1`、`DOC_TIER_WEEKLY=1`、`DOC_SORT_FORMULA=1`、`DOC_STALE_CLAIM=0` | 文档缺失或仍把快照当读源 → FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3202/R1-list-computed.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3202/R2-same-source.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3202/R3-sort-same-source.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3202/R4-config-hot.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3202/R5-manual-tier.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3202/R6-order-frozen.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3202/R7-negative-no-snapshot.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3202/R8-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3202/R9-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|---|---|---|
| 端点注册（不新增/不改路由） | `backend/main.go:725-726`（`/user/instruments`、`/user/instruments/:id`） | `bash scripts/api-endpoint-check.sh --check docs/evidence/3202/plan.md` → `OK=29 UNKNOWN=0 TOTAL=29` |
| 计算链权威 | `backend/services/pricing.go:236-322`（`CalculatePricing`） | 本单**不新增**折扣/押金公式；`instrumentPricingParts_` 复用 #3181 的 `instrumentPricingView` 计算体 |
| 配置权威 | `backend/handlers/pricing.go:574-583`（`loadMerchantPricingConfigJSON`）+ `defaultMerchantPricingConfigJSON` | 缺配置行 = 内置 0/20/40% 模板；配置读取失败 → WARN + 默认模板，不 500 |
| 排序表达式权威 | `backend/handlers/public.go:155-195`（`publicInstrumentDisplayPriceYuanSQLWith` / `publicInstrumentPriceSortOrderSQLWith`） | 复用同一 SQL 片段，折扣由 `services.MaxTierDiscountPercent`（`backend/services/pricing.go:206-233`）解析后绑定注入 |
| 快照解析口径 | `backend/handlers/public.go:470-484`（`resolveDailyRateCents`） | `daily_rent` 回退链与公共路由一致（`base_daily_rate` → `pricing.daily_rent`） |
| 消费方契约 | `frontend-pc/src/pages/InstrumentListUser.jsx:212-219`、`frontend-pc/src/pages/InstrumentDetailUser.jsx:180-188,260` | 前端**零改动**：仍读 `daily_rent`/`weekly_rent`/`monthly_rent`/`deposit` 四字段（语义由本单改为读时计算值） |
| 既有断言 | `backend/handlers/user_rental_test.go:22-126` | U4 列出的翻转行已在本计划显式登记（`daily_rent` 12.5 → 7.5） |

**差异核对与损坏输入拒绝**

- `pricing` JSONB 非对象/为空/`null`/历史数组形态 → 仅影响 `daily_rent` 回退与手工值回落，**不得** 500（沿用 `ParseInstrumentPricing` 的容忍路径）。
- `pricing_overrides.daily_rent` 非 number（字符串/对象/布尔）→ Go 侧不生效；SQL 侧同样只认 `jsonb_typeof='number'`（#3181 已锁，本单复用，不新增口径）。
- 商户配置 tier `discount_percent` 越界或非数值 → clamp 0..100 且与 `CalculatePricing` 的 `int(getFloat(...))` 截断一致（`MaxTierDiscountPercent`）。
- 配置行 `config` 非法 JSON → 回退内置默认模板 + `log.Printf` WARN（不得静默伪造价格，不得中断列表）。
- 夹具损坏（缺键/悬空 tenant/外键缺种子）→ 用例判红（`require`），不得跳过。

**工具盲区**

- 排序价在 SQL、展示价在 Go：一致性只能靠夹具逐件比对（R3），运行期不存在自动对齐机制。
- 列表 `pricing` 与详情 `pricing` 走同一函数，但响应装配代码不同（embed + 字段覆盖）→ R2 用四路由字符串对比兜住。
- `go build`/`go test` 在 light 节点禁止执行；R1–R8 全部由 heavy worker 的 `scripts/verify-3202.sh` 产出。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|----------|----------|----------------|
| **D1** 顾客端 `daily_rent` = **最低档日租（展示价/起价）**，不是生效 base。语义权威 = `target_semantics`（Issue #3202 proposed_acceptance (a) 明确「列表 `daily_rent` = 1200（不再是快照 135/205）」） | Architect（#3202 正文 + #3181「同一乐器同价」目标） | `CalculatePricing` 逐档派生：最低档 = 生效 base×(100−maxDisc)/100，恰等于 `sort=price` 排序键与公共列表卡片价 | 已锁定：R1 断言 1200（若取生效 base 会得 2000 → 判红）；R2 断言 `daily_rent` == 公共最低档 |
| **D2** `weekly_rent` / `monthly_rent` 由档位派生（`tierRate(7)×7` / `tierRate(30)×30`；档位选取 = `days_max >= 租期` 的最小 `days_max`，`days_max<0` 为无上限兜底，无档位回退生效 base），**删除硬编码 0.9/0.8** | Architect（Issue finding「硬编码派生值与已统一的读时计算分叉」同类） | 默认模板 0/20/40% 下 7 天与 30 天均落在 0% 档 → 14000 / 60000，与下单档位计价同源 | 已锁定：R5 断言两个值 + `RAW_RATIO_LEFTOVER=0`；保留 0.9/0.8 则 R5 判红 |
| **D3** `sort=price` 复用 #3181 的 SQL 排序片段（三段分段 + 稳定序 `sn,id`，折扣由 Go 绑定注入）；**不新增** `sort` 取值，`distance`/`rating` 维持现状（无 ORDER BY） | Architect（#2355「显示价 == 排序价」红线 + 单一表达式） | 顾客端查询固定单租户，折扣 map 只含该租户，无需全量配置扫描 | 已锁定：R3 断言计算序且 `SNAPSHOT_SORT_LEAK=0` |
| **D4** `pricing` 字段 wire type 与 canonical 键集**不变**（JSON 字符串；`base_daily_rate`/`daily_rent`/`tiers[]`/`deposit`/`deposit_mode`/`overdue_daily_fee`/`shipping_fee`），仅内容改为读时计算；与公共路由逐字节相同 | Architect（#3181 D1 口径复用） | 与公共路由共用 `instrumentPricingParts_`，无第二条 JSON 装配路径 | 已锁定：R2 四路由字符串相等 |
| **D5** 响应字段集合**不新增、不删除**（不新增 `daily_rate_cents`；`base_daily_rate`（分）/`pricing_overrides`/`total_price` 等沿用 embed 原值） | Architect（避免新契约面 + PC 零改动） | 现有 PC 消费方只读四个价格字段与 `pricing` | 已锁定：R2 断言既有字段语义；`### Files` 不含 PC 源文件 |
| **D6** 不在本单修：① 参数契约（PC 发送 `level_id`/`search`，后端只读 `level` 且无 `search`）② PC 详情「总计 = 日租×天数」未按档位计价 → 已另立 Follow-up **#3204** | Architect（属另一缺陷类别，不属本单读价范围） | #3204 已创建（`status:todo` + `followup:acceptance`，内容含证据与验收要求） | 已落地，不得写成本单待办 |
| **D7** 配置读取失败按「回退默认模板 + WARN 日志」处理（不 500，不伪造价格） | Architect（沿用 #3181 列表侧 D7 口径） | 读路径失败仍返回结构完整响应，价格字段退化为默认模板结果 | 已锁定：R7 负例覆盖「无 base」；配置坏数据容忍由 #3181 用例族回归（R8） |

## Out of Scope

- **PC 前端源文件零改动**（`frontend-pc/src/pages/InstrumentListUser.jsx`、`frontend-pc/src/pages/InstrumentDetailUser.jsx`）：本单仅让后端字段携带正确值；
- **参数契约与前端计价缺陷**（`level_id`/`search` 未生效；详情「总计 = 日租×天数」未按档位计价）：已另立 **#3204**，不在本单矩阵内；
- **`sort=distance` / `sort=rating`**：维持现状（无 ORDER BY，注释里的 TODO 保留），不在本单实现；
- **管理端读路径**（`GET /api/instruments`、`GET /api/instruments/:id`）：继续返回存量 `pricing` 原文（#3181 D6），本单不改；
- **写路径**（#3182 / #3183）与 `instruments.pricing` 存量回填/迁移：不重写任何快照；
- **订单计价与 `pricing_breakdown` 计算**：不修改；R6 只断言读路径不写订单；
- **`warehouse.go` 逾期费读取**、`overdue 1.5×` 回退：不改；
- **`frontend-mobile`**：零改动；
- **预生产 CB-117 / CB-71 真机抽查**：属发布后验证（AGENTS「发布后监控」），本单以 fixture 复现同形态数值为准，不作为阻塞行。

### Workload

- Size: M
- Basis: 5 个实现/文档文件（`user_rental.go`、`pricing.go`、新测试、既有测试断言翻转、`api.md`）+ 1 个证据 runner；9 条证据行；无 migration；无新增响应字段；无前端改动
- Confidence: medium（排序价在 SQL、展示价在 Go 的一致性依赖夹具逐件比对；`daily_rent` 语义翻转需同批修改既有断言）

### Files（变更文件清单）

- `backend/handlers/user_rental.go`
- `backend/handlers/pricing.go`
- `backend/handlers/user_instruments_pricing_3202_test.go`
- `backend/handlers/user_rental_test.go`
- `docs/spec/api/api.md`
- `scripts/verify-3202.sh`
- `docs/evidence/3202/plan.md`
- `docs/evidence/3202/R1-list-computed.txt`
- `docs/evidence/3202/R2-same-source.txt`
- `docs/evidence/3202/R3-sort-same-source.txt`
- `docs/evidence/3202/R4-config-hot.txt`
- `docs/evidence/3202/R5-manual-tier.txt`
- `docs/evidence/3202/R6-order-frozen.txt`
- `docs/evidence/3202/R7-negative-no-snapshot.txt`
- `docs/evidence/3202/R8-regression.txt`
- `docs/evidence/3202/R9-docs.txt`
- `docs/evidence/3202/evidence.json`
- `docs/evidence/3202/pre-ready-3202.json`

*Model: DeepSeek V4.1 Flash 1017*

