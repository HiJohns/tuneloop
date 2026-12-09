## Accepted Plan (Rev 1)

Issue: #3222 — [Follow-up] /api/rental/calculate 字段失真（discount_percent 恒 0、cash_to_pay 含物流费）与 /api/user/instruments site_id/category_id 参数校验
Checks-Index: v1
Tags: code:go, api-contract, doc
[Core Update Required]

> **Analyze 上下文（light 节点，只读）**
>
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,api-contract,doc" --files "backend/services/pricing.go backend/handlers/user_rental.go backend/handlers/rental_quote_3222_test.go backend/handlers/user_instruments_params_3222_test.go backend/handlers/rental_calculate_2414_test.go backend/handlers/user_instruments_3204_test.go docs/spec/api/api.md scripts/verify-3222.sh scripts/verify-2414.sh" --list`
> → `light-heavy`、`verification-matrix`、`plan-completeness`（3 baseline）、`api-path-check`、`contract-check`（2 触发）。
> `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md`（无 `WARN:CHECK_UNKNOWN_TAG`）。
> 未选中模块按「内联最小步骤」执行并显式记录：
> - `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：本单只把两个 UUID 查询参数改为 fail-closed；`Count`/`Find` 的 DB 错误吞掉属既有范围，见 `## Out of Scope` 第 5 条）；
> - `SKIP:CHECK_NOT_SELECTED reachability`（内联：三条变更都落在已注册的 `GET /api/user/instruments`、`POST /api/rental/calculate`、`POST /api/user/orders` 生产路由上，由 httptest 挂真实 handler 断言）；
> - `SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：见 `## Core Update`，逐文档列目标/现状/改动/原因）。
>
> 本轮未执行 `go build/test`、`npm build/lint`、`pre-ready`，未创建 worktree。

## 0. 现状核对（只读扫描 origin/develop @ `c6c21edf1`）

Issue 正文的三条 finding 在 body 里被 `ops-followup.sh` 折叠成单个 `evidence:` 行（`proposed_acceptance` 只剩第 1 条），所以以**标题 + business_rationale + #3204 冻结计划的 Out of Scope 第 2/8 条**为验收来源；三条全部纳入本单，逐条对照代码：

| # | finding（来源） | 现状（代码为据） | 判定 |
|---|---|---|---|
| 1 | `tiers[].discount_percent` 恒 0（标题；#3204 D7 / Out of Scope「`discount_percent` 恒 0 的契约修正」） | `CalculatePricing` 只把档位折扣折进 `TierPrice.DailyRate`（`backend/services/pricing.go:268-271`，`TierPrice` 只有 `days_max`/`daily_rate`，`backend/services/pricing.go:21-24`）；`CalculateRental` 组装 `PricingTierConfig` 时把 `DiscountPercent` **恒置 0**（`backend/handlers/user_rental.go:1735-1741`），`ComputeTierSegments` 因此得到 `seg.Discount = 1`（`backend/services/rent_calculator.go:102`），响应 `DiscountPercent = round((1 - seg.Discount) × 100)` 恒为 0（`backend/handlers/user_rental.go:1770`）——**与 `effective_rate` 已打折自相矛盾**，也与 `docs/spec/api/api.md:5873-5874` 示例（0 与 5）不符 | 缺陷成立 |
| 2 | `cash_to_pay` 含物流费（标题；#3204 Out of Scope「`shipping_fee` 硬编码 50 元与下单不收物流费的口径差异」） | 报价侧 `shippingFee := float64(50)`（`user_rental.go:1744`）并计入 `cash_to_pay = total_rent + deposit + shipping_fee`（`:1809`、`:1822`、`:1835`）；而**下单实收不含物流费**：`CreateOrder` 的 `shippingFee := 0.0`（`user_rental.go:691`）、`totalAmount := rentSubtotal + deposit + shippingFee`（`:752`），批量下单同（`:1333`、`:1361`）。即同一件商品的「应付」在报价里比实收多 50 元 | 缺陷成立 |
| 3 | `GET /api/user/instruments` 的 `site_id`/`category_id` 参数校验（标题；#3204 Out of Scope「非法 UUID 仍会 500，统一参数校验另立 Issue」） | `categoryID`/`siteID` 直接进 `Where`（`user_rental.go:155-156`、`:177-182`），未做 UUID 校验；PG 对 `uuid` 列收到非法字符串报 22P02，但 `Count`（`:236`）与 `Find`（`:244`）的 error 均被丢弃 → 响应 **200 + 空列表 + total=0**，把「参数写错」伪装成「店里没有这个乐器」（比 500 更难发现） | 缺陷成立 |
| 4 | 同函数同类的 hole | `uuid.Parse` 仍用**原始串**查询（`user_rental.go:183-186`）：`{uuid}` / `urn:uuid:uuid` 能通过 `uuid.Parse` 但 PG cast 失败 → 同样退化为空列表 | 一并收口（同 R3，不新增范围） |
| 5 | 既有断言 | `backend/handlers/rental_calculate_2414_test.go:142` 与 `backend/handlers/user_instruments_3204_test.go:435-439` 都断言「cash = rent + deposit + shipping」；`scripts/verify-2414.sh:50` 用文档 grep 锁同一不变量；`docs/spec/api/api.md:5888` 是它的文档载体 | 语义变更，必须显式翻转（见 §3） |

**结论**：三条 finding 相互独立，但都在 `POST /api/rental/calculate` / `GET /api/user/instruments` 的同族代码上；#3204 合入后 PC 顾客端「确认租赁」是 `POST /api/rental/calculate` 的唯一前端调用点，字段失真会直接变成顾客可见口径，必须同批收口。

## 1. Input Truth & Tool Preflight

**Source of truth（唯一权威）**

1. 端点注册表 = `backend/main.go`（`GET /api/user/instruments`、`POST /api/rental/calculate`、`POST /api/user/orders`）；handler 名不是端点。本计划端点已用 `bash scripts/api-endpoint-check.sh --check` 核对（`OK=3 UNKNOWN=0 TOTAL=3`）。
2. 档位折算链路 = `backend/services/pricing.go`（`CalculatePricing` 把 `discount_percent` 折进 `DailyRate`）+ `backend/services/rent_calculator.go`（`ComputeTierSegments` 用 `DiscountPercent` 生成 `seg.Discount`；`CalculatePricingBreakdown` 用 `Rate × Discount × Days` 求和）。
3. 下单实收口径 = `backend/handlers/user_rental.go:691`（下单 `shippingFee = 0`）、`:752`（`amount = 租金 + 押金`）、`:1333`/`:1361`（批量同），与 `docs/spec/api/api.md:3458-3462`（#1762）一致。
4. 金额单位 = `docs/spec/api/api.md:5886`：`total_rent`/`deposit`/`shipping_fee`/`cash_to_pay` 为**分**，`tiers[].effective_rate` 为元/天，`gift_points_max` 为元。
5. 参数校验口径 = 同函数内 `level_id` 的既有 fail-closed 形态（`user_rental.go:183-186`，`400` + `40002`），本单把 `category_id`/`site_id` 对齐到它。

**开工基线复核**（任一不符 → `PRECONDITION_FAIL`，回 Architect 重出计划）

1. `grep -c 'DiscountPercent: 0' backend/handlers/user_rental.go` = **2**（`:718` 下单路径、`:1739` 报价路径）；
2. `grep -c 'shippingFee := float64(50)' backend/handlers/user_rental.go` = **1**，且 `grep -c 'shippingFee := 0.0'` = **2**（下单 + 批量）；
3. `grep -c 'type TierPrice struct' backend/services/pricing.go` = **1** 且该 struct 内**没有** `DiscountPercent` 字段；
4. `grep -c 'cash_to_pay == total_rent + deposit + shipping_fee' docs/spec/api/api.md` = **1**（旧不变量仍在）；
5. `grep -c 'uuid.Parse(levelParam)' backend/handlers/user_rental.go` = **1**，且 `grep -c 'uuid.Parse(c.Query("category_id")'` = **0**（校验未实现）；
6. `git ls-files --error-unmatch backend/handlers/rental_quote_3222_test.go` 失败（新测试文件尚不存在），`backend/services/pricing_tier_discount_3222_test.go` 同样不存在。

**损坏输入拒绝规则（不得改断言收场）**

1. `category_id` / `site_id` / `level_id` / `level` 非 UUID（含空串以外的任意非法串）→ **fail-closed** `400` + `40002`；禁止「忽略非法值返回全量/空集」，禁止 500。
2. 校验通过后必须用**解析后的规范串**（`parsed.String()`）入 SQL：`{uuid}`、`urn:uuid:uuid`、无连字符 32 位 hex 都能被 `uuid.Parse` 接受，但前两者会让 PG 报 22P02。
3. 若某档位 `discount_percent` 配置为 0 却仍返回 `effective_rate < base_daily_rate`，或 `discount_percent` 与 `effective_rate` 不能由同一份档位配置推出 → 判红，回 Architect。
4. 若下单 `amount`（元→分）与报价 `cash_to_pay` 不相等 → 判红，不得用「前端不显示该字段」收场。

**工具盲区（显式登记）**

1. `go test` 依赖测试库（`backend/handlers/testfixtures/db.go:107-138` 读 `POSTGRES_*`/`TUNELOOP_TEST_DB`；不可达即 `t.Fatalf`，禁止 `TUNELOOP_TEST_ALLOW_SKIP=1` 假绿）。
2. 促销/优惠码折扣（`getPromoDiscounts`）需要 `promo_plans` + `promo_plan_details` 夹具，`testfixtures.allTables` 只建 `promo_plans`；本单不断言含促销的组合值，只断言「无促销时 `discount_percent` = 档位配置值」与不变量（组合语义在文档写明，不写测试期望值）。
3. 静态扫描无脚本可用；UI 无改动（PC 端已按 `total_rent + deposit` 展示，`frontend-pc/src/pages/InstrumentDetailUser.jsx` 不进 Files），故无 weapp/渲染行。

## 2. 变更设计（实现前锁定）

### 2.1 B1 `backend/services/pricing.go`：档位折扣随结果透传

1. `TierPrice` 增加字段：
   ```go
   type TierPrice struct {
       DaysMax         int     `json:"days_max"`
       DailyRate       float64 `json:"daily_rate"`
       DiscountPercent int     `json:"discount_percent"` // #3222：档位折扣原值（与 DailyRate 同源）
   }
   ```
2. `CalculatePricing` 在 `result.Tiers = append(...)` 处补 `DiscountPercent: discount`（`discount` 就是同一轮 `int(getFloat(t, "discount_percent"))`，与 `rate = base × (1 − discount/100)` 完全同源）。
3. 不改 `rate` 计算、不改 `MaxTierDiscountPercent`、不改 `FormatPricingResult`（后者用白名单 map 输出 `days_max`/`daily_rate`，新增字段不会进入 `GET /api/public/instruments` 的 `pricing` JSON）。

### 2.2 B2 `backend/handlers/user_rental.go`：报价字段 + 列表参数校验

1. **档位折扣不再恒 0**（`CalculateRental`，`:1735-1741`）：
   ```go
   pricingTiers = append(pricingTiers, services.PricingTierConfig{
       DaysMax:         t.DaysMax,
       DailyRate:       pricingResult.BaseDailyRate, // 未打折基准
       DiscountPercent: t.DiscountPercent,           // 折扣只由折扣因子承载
   })
   ```
   - **禁止**把 `DailyRate` 继续写成 `t.DailyRate` 同时设 `DiscountPercent`：`CalculatePricingBreakdown` 会再乘一次 `(1 − d)` → 双重折扣（本行断言会红）。
   - 金额不变：`base × (1 − d) × days` 与旧「折后 rate × 1 × days」逐值相等；`tierDetails[].DiscountPercent = round((1 − seg.Discount) × 100)` 保持既有表达式，现在得到真实值。
   - 促销/优惠码仍由 `CalculatePricingBreakdown` 乘进 `seg.Discount`，因此该字段是「该段实际生效折扣」（无促销时 = 档位配置值）。
2. **`cash_to_pay` = 本单实收**（`:1809-1835`）：
   ```go
   // #3222：cash_to_pay 是本单实收（租金 + 押金），与 POST /api/user/orders 的 amount 同源；
   // 物流费不在下单收取（#1621），仅作预计值单独披露。
   cashToPayCents := totalRentCents + depositCents
   giftCapBaseYuan := totalRent + depositYuan + shippingFee // 既有赠点上限基数，本单不改
   ```
   响应 `"cash_to_pay": cashToPayCents`；`shipping_fee` 保持 `5000`（预计物流费，仅披露）。
3. **列表参数校验**（`ListInstruments`，`:155-190`）：
   ```go
   // parseUUIDQueryParam 返回规范 UUID；非法值必须由调用方 fail-closed，
   // 否则非法串会以 22P02 落到 PG，而 Count/Find 的 error 被丢弃 → 200 + 空列表。
   func parseUUIDQueryParam(raw string) (string, bool) {
       if raw == "" { return "", true }
       parsed, err := uuid.Parse(raw)
       if err != nil { return "", false }
       return parsed.String(), true
   }
   ```
   - `category_id` 非法 → `400` + `40002` + 「分类筛选参数不合法」；`site_id` 非法 → `400` + `40002` + 「网点筛选参数不合法」；`level_id`/`level` 保持「级别筛选参数不合法」。
   - 三者都用解析后的规范串进 `Where`（修 §0 第 4 行的同族 hole）。
   - 不改排序、分页、`status` 语义，不改 `Count`/`Find` 的错误处理（见 Out of Scope 第 5 条）。

### 2.3 B3 `docs/spec/api/api.md`（核心文档）

1. `### 6.0 顾客端乐器浏览（#3204）`
   - 参数表 `category_id` / `site_id` 行：把「本单不改校验口径」改为「UUID；非法值 fail-closed `400`/`40002`（消息「分类筛选参数不合法」/「网点筛选参数不合法」）」，并写明「服务端按 `uuid.Parse` 规范化后入查询」。
   - 错误码表：新增 `category_id` / `site_id` 非法 UUID 两行；把「其他参数非法（`site_id`/`category_id`）— 不在本接口契约内」改为「除 `level_id`/`level`/`category_id`/`site_id` 外不校验（`status`/`sort`/`page`/`pageSize` 保持既有行为）」。
2. `### 8.12 租金计算（v3 阶梯累加）`
   - 示例 `cash_to_pay` 改 `8800`（6800 + 2000，不含 50 元物流费）。
   - 新增字段说明：`tiers[].discount_percent` = 该段**实际生效折扣百分比**（`round((1 − 该段折扣因子) × 100)`；无促销/优惠码时等于商户档位配置的 `discount_percent`），不再恒为 0；`effective_rate` 与它同源（整数四舍五入的近似）。
   - 不变量改为：`cash_to_pay == total_rent + deposit`（本单实收，与 `POST /api/user/orders` 的 `amount` 同源）与 `sum(tiers[].subtotal) == total_rent`；并写明 `shipping_fee` 是**预计**物流费，不计入 `cash_to_pay`，在归还验收时结算（#1621），以及历史口径「#2414 D5 的 `cash_to_pay == total_rent + deposit + shipping_fee` 已由 #3222 修订」。
   - `gift_points_max` 行改为显式公式：`min(用户赠点余额, (total_rent + deposit + shipping_fee) × pay_ratio)`（保持既有实现，避免与 `cash_to_pay` 混为一谈）。

### 2.4 B4 测试

1. 新增 `backend/services/pricing_tier_discount_3222_test.go`：纯函数单测（不碰 DB）。
   - `TestCalculatePricingCarriesTierDiscount3222`：config `{"tiers":[{"days_max":30,"discount_percent":0},{"days_max":180,"discount_percent":5},{"days_max":-1,"discount_percent":30}]}`、base=100 → `Tiers[0].DiscountPercent=0`、`Tiers[1].DiscountPercent=5`、`Tiers[2].DiscountPercent=30` 且 `Tiers[2].DailyRate=70`；负例计数 `Q5_TIER_MISSING_DISCOUNT`（`DiscountPercent` 为 0 却 `DailyRate < base` 的档位数）必须为 0。
2. 新增 `backend/handlers/rental_quote_3222_test.go`（入口级，挂真实 handler + 测试库）：
   - `TestRentalQuoteDiscountPercent3222`：R1 夹具（商户 `tiers=[{15,0},{-1,30}]`、base=100 元/天、`total_price=1000` 元、`deposit` NULL、`deposit_ratio=1.0`、`days=30`）→ 断言两段 `discount_percent` 0/30、`effective_rate` 100/70、`subtotal` 150000/105000、`total_rent=255000`，并统计「`discount_percent=0` 却 `effective_rate < base`」的行数必须为 0（旧行为守护）。
   - `TestRentalQuoteCashToPay3222`：同一夹具 → 先 `POST /api/rental/calculate`，再 `POST /api/user/orders`（`rent_days=30`，`testutil.SeedVerifiedCustomer` + `SeedSiteFK`，形状照 `user_instruments_3204_test.go:470-560` 自建，不复用其 helper）→ 断言 `cash_to_pay=355000`、`total_rent+deposit=355000`、下单 `amount`（元）×100 与 `cash_to_pay` 相等、`shipping_fee=5000` 且**未**进入 `cash_to_pay`。
3. 新增 `backend/handlers/user_instruments_params_3222_test.go`：`TestUserInstrumentsParamValidation3222` → 建 2 个分类/2 个网点 + 3 件 `available` 乐器（2 件在 C1/S1、1 件在 C2/S2）；`?category_id=<C1>` → total 2；`?site_id=<S1>` → total 2；`?category_id=not-a-uuid` / `?site_id=not-a-uuid` → `400` + `40002`；统计「非法参数返回 200 且 total=0」的次数必须为 0。
4. **翻转既有断言**（见 §3）：
   - `backend/handlers/rental_calculate_2414_test.go:142`：`cash == totalRent + deposit + shipping` → `cash == totalRent + deposit`，并补 `assert.NotEqual(totalRent+deposit+shipping, cash)`。
   - `backend/handlers/user_instruments_3204_test.go:435-439`：`L4_CASH_INVARIANT` 判据改为 `cash == totalRent+deposit`（token 名不变，`scripts/verify-3204.sh r4` 的期望值仍为 1）。
5. 不改 `backend/handlers/user_rental_test.go`、`backend/handlers/user_instruments_3204_test.go` 的其它行（R1–R3、R5 与档位金额/天数无关）。

### 2.5 B5 证据 runner

1. 新增 `scripts/verify-3222.sh`（形态照 `scripts/verify-3204.sh`）：`r1..r5|selfcheck`；source `scripts/verify-lib.sh`；首行 `verify_lib_provenance 3222`、末行由 `verify_lib_finish 3222` 对账；`go build`/`go test` 经 `~/.config/opencode/scripts/heavy-run.sh`；测试库 `127.0.0.1:15433` / `tuneloop_test_3222`；产物只写 `docs/evidence/3222/`；只跑 `-run` 定向（禁止全量，P20）。
2. 更新 `scripts/verify-2414.sh` 的 r6：文档 grep 由旧不变量改为新不变量 `cash_to_pay == total_rent + deposit`（并保留 `sum(tiers[].subtotal) == total_rent`、`gift_points_max` 两条）。这是**契约变更驱动的断言同步**（不是为了让实现通过而改规则），在 `## Decision Lock` D4 与 §3 显式登记；历史产物 `docs/evidence/2414/R6-doc.txt` 不重跑。

## 3. 语义变更：保持 / 翻转

| # | 既有行为 / 断言 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `POST /api/rental/calculate` 的 `tiers[].discount_percent` 恒 0（折扣只在 `effective_rate`） | 缺陷 | **翻转**为「该段实际生效折扣百分比」，无促销时 = 档位配置值 | 本单 finding 1；`docs/spec/api/api.md:5873-5874` 示例 |
| F2 | `cash_to_pay == total_rent + deposit + shipping_fee`（`docs/spec/api/api.md:5888`、`backend/handlers/rental_calculate_2414_test.go:142`、`backend/handlers/user_instruments_3204_test.go:435-439`、`scripts/verify-2414.sh:50`） | #2414 D5 当时的「总支付额」口径 | **翻转**为 `cash_to_pay == total_rent + deposit`（= 下单实收）；`shipping_fee` 降级为「预计物流费，不计入」 | 本单 finding 2；`backend/handlers/user_rental.go:691`/`:752`（下单不收物流费，#1621） |
| F3 | `GET /api/user/instruments?category_id=<非 UUID>` / `?site_id=<非 UUID>` → 200 + 空列表 + total=0 | 缺陷（22P02 被丢弃） | **翻转**为 `400` + `40002` fail-closed | 本单 finding 3 |
| F4 | `GET /api/user/instruments?level_id`/`?level` 校验用原始串入 SQL | 校验已存在但未规范化 | **保持** fail-closed，补规范串（`{uuid}`/`urn:uuid:uuid` 不再退化为空列表） | 同族 hole（§0 第 4 行） |
| F5 | `POST /api/user/orders` / `/batch` 的 `pricing_breakdown` 快照里 `tier_segments[].discount` 恒 1（折扣由 `rate` 承载） | 内部审计快照，自洽（`subtotal = rate × discount × days`） | **保持不动**（本单只修对外报价字段） | 见 Out of Scope 第 3 条 |
| F6 | `gift_points_max` 基数 = `total_rent + deposit + shipping_fee` | 既有口径 | **保持不动**（仅文档写明公式） | 见 Out of Scope 第 4 条 |
| F7 | `scripts/verify-2414.sh` r6 的文档不变量 grep | 随 F2 失效 | **翻转**为 grep 新不变量（历史产物不重跑） | §3 F2；Decision Lock D4 |

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 档位折扣百分比真实化（不双重折扣） | `backend/handlers/user_rental.go`、`backend/handlers/rental_quote_3222_test.go` | `POST /api/rental/calculate` | 商户 `tiers=[{15,0},{-1,30}]`、base=100 元/天、`days=30`、无促销 | Go httptest + 测试库 | 两段 `discount_percent` = 0/30，`effective_rate` = 100/70，`subtotal` = 150000/105000，`total_rent` = 255000；「折扣为 0 但费率已折」行数 = 0 | `bash scripts/verify-3222.sh r1` |
| R2 `cash_to_pay` = 本单实收（不含物流费） | `backend/handlers/user_rental.go`、`backend/handlers/rental_quote_3222_test.go` | `POST /api/rental/calculate` + `POST /api/user/orders` | 同 R1 夹具（押金 ratio 1.0 × 1000 元），先报价后下单 | Go httptest + 测试库 | `cash_to_pay=355000` 分 = `total_rent + deposit` = 下单 `amount`(3550 元)×100；`shipping_fee=5000` 不计入 | `bash scripts/verify-3222.sh r2` |
| R3 列表 UUID 参数 fail-closed | `backend/handlers/user_rental.go`、`backend/handlers/user_instruments_params_3222_test.go` | `GET /api/user/instruments` | 2 分类 / 2 网点 / 3 件 `available` 乐器；分别用合法与非法 `category_id`、`site_id` | Go httptest + 测试库 | 合法 → total 2（过滤生效）；非法 → `400` + `40002`；「非法仍 200 且 total=0」次数 = 0 | `bash scripts/verify-3222.sh r3` |
| R4 API 文档同步（§6.0 错误码 + §8.12 字段/不变量） | `docs/spec/api/api.md` | 文档 | 修后文档 | 文档 | §6.0 有 `category_id`/`site_id` 非法错误行；§8.12 有 `cash_to_pay == total_rent + deposit`、`discount_percent` 语义、物流费不计入 | `bash scripts/verify-3222.sh r4` |
| R5 档位折扣透传单测 + 编译 | `backend/services/pricing.go`、`backend/services/pricing_tier_discount_3222_test.go` | `go build ./...` + `go test ./services -run TestCalculatePricingCarriesTierDiscount3222` | 修后工作树（Go 1.25 工具链，测试库不参与） | Go | `go build ./...` exit 0；三档 `DiscountPercent` = 0/5/30，「缺折扣」档位数 = 0 | `bash scripts/verify-3222.sh r5` |
| R6 pre-ready 门禁（静态 + 证据 + 门径） | `docs/evidence/3222/pre-ready-3222.json` | `pre-ready-check.sh 3222` | 修后 HEAD、干净树、已 push `origin/issue-3222` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P12/P13/P14/P17/P20/P21 PASS；P5 由 Gate Scope 承担（D6） | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3222 --summary-file docs/evidence/3222/work-summary.md --changed-files docs/evidence/3222/changed-files.txt --evidence-file docs/evidence/3222/evidence.json --report docs/evidence/3222/pre-ready-3222.json` |

## 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3222.sh r1` | `docs/evidence/3222/R1-quote-discount.txt` | exit 0；首行 provenance；含 `Q1_TEST_EXIT=0`、`Q1_TIER_ROWS=2`、`Q1_T1_DISCOUNT_PERCENT=0`、`Q1_T1_EFFECTIVE_RATE=100`、`Q1_T1_SUBTOTAL=150000`、`Q1_T2_DISCOUNT_PERCENT=30`、`Q1_T2_EFFECTIVE_RATE=70`、`Q1_T2_SUBTOTAL=105000`、`Q1_TOTAL_RENT=255000`、`Q1_ZERO_DISCOUNT_WITH_DISCOUNTED_RATE=0`、`Q1_OK=1`；末行 `RESULT: PASS` | 11 个 token 全为期望值 | `discount_percent` 仍恒 0（`Q1_T2_DISCOUNT_PERCENT` ≠ 30 或 `Q1_ZERO_DISCOUNT_WITH_DISCOUNTED_RATE` ≠ 0）→ 失败 | dev |
| R2 | `bash scripts/verify-3222.sh r2` | `docs/evidence/3222/R2-cash-to-pay.txt` | exit 0；首行 provenance；含 `Q2_TEST_EXIT=0`、`Q2_TOTAL_RENT=255000`、`Q2_DEPOSIT=100000`、`Q2_SHIPPING_FEE=5000`、`Q2_CASH_TO_PAY=355000`、`Q2_ORDER_AMOUNT_YUAN=3550`、`Q2_CASH_EQUALS_CHARGE=1`、`Q2_CASH_INCLUDES_SHIPPING=0`、`Q2_OK=1`；末行 `RESULT: PASS` | 9 个 token 全为期望值 | `cash_to_pay` 仍含 50 元物流费（`Q2_CASH_TO_PAY` ≠ 355000 或 `Q2_CASH_INCLUDES_SHIPPING` ≠ 0）或与下单 amount 不等（`Q2_CASH_EQUALS_CHARGE` ≠ 1）→ 失败 | dev |
| R3 | `bash scripts/verify-3222.sh r3` | `docs/evidence/3222/R3-list-param-validation.txt` | exit 0；首行 provenance；含 `Q3_TEST_EXIT=0`、`Q3_VALID_CATEGORY_TOTAL=2`、`Q3_VALID_SITE_TOTAL=2`、`Q3_BAD_CATEGORY_HTTP=400`、`Q3_BAD_CATEGORY_CODE=40002`、`Q3_BAD_SITE_HTTP=400`、`Q3_BAD_SITE_CODE=40002`、`Q3_BAD_PARAM_SILENT_EMPTY=0`、`Q3_OK=1`；末行 `RESULT: PASS` | 9 个 token 全为期望值 | 非法 UUID 仍 200 + 空列表（`Q3_BAD_PARAM_SILENT_EMPTY` ≠ 0）或合法值不过滤（`Q3_VALID_CATEGORY_TOTAL` ≠ 2）→ 失败 | dev |
| R4 | `bash scripts/verify-3222.sh r4` | `docs/evidence/3222/R4-docs-api.txt` | exit 0；首行 provenance；含 `Q4_DOC_EXIT=0`、`Q4_DOC_CASH_INVARIANT=1`、`Q4_DOC_SHIPPING_NOT_INCLUDED=1`、`Q4_DOC_DISCOUNT_PERCENT_SEMANTICS=1`、`Q4_DOC_CATEGORY_PARAM_ERROR=1`、`Q4_DOC_SITE_PARAM_ERROR=1`、`Q4_OK=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | 文档仍写旧不变量或仍缺 `category_id`/`site_id` 错误行（任一 `Q4_DOC_*` = 0）→ 失败 | dev |
| R5 | `bash scripts/verify-3222.sh r5` | `docs/evidence/3222/R5-build-unit.txt` | exit 0；首行 provenance；含 `Q5_BUILD_EXIT=0`、`Q5_UNIT_EXIT=0`、`Q5_TIER_DISCOUNT_CARRIED=3`、`Q5_TIER_MISSING_DISCOUNT=0`、`Q5_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | `TierPrice` 未携带折扣（`Q5_TIER_MISSING_DISCOUNT` ≠ 0）或 `go build ./...` 非 0 → 失败 | dev |
| R6 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3222 --summary-file docs/evidence/3222/work-summary.md --changed-files docs/evidence/3222/changed-files.txt --evidence-file docs/evidence/3222/evidence.json --report docs/evidence/3222/pre-ready-3222.json` | `docs/evidence/3222/pre-ready-3222.json` | assert_type: prose — 人工判定行：`jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17/P20/P21 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P17 计划来源不一致、P20 全量痕迹）→ 失败 | dev |

## 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 租户 T：`merchant_pricing_configs.config = {"tiers":[{"days_max":15,"discount_percent":0},{"days_max":-1,"discount_percent":30}],"deposit_mode":"ratio","deposit_ratio":1.0}`；乐器 X：`base_daily_rate=10000`（分）、`total_price=100000`（分）、`deposit=NULL`、`stock_status=available`；请求 `{instrument_id:X, days:30}` | `POST /api/rental/calculate`（`CalculateRental`，httptest 挂真实 handler） | `docs/evidence/3222/R1-quote-discount.txt` |
| R2 | 同 R1 夹具 + 已核身顾客（`testutil.SeedVerifiedCustomer`）+ 网点（`SeedSiteFK`）；请求 `{instrument_id:X, days:30}` 与 `{instrument_id:X, start_date:"2024-03-01", end_date:"2024-03-30", rent_days:30}` | `POST /api/rental/calculate` + `POST /api/user/orders` | `docs/evidence/3222/R2-cash-to-pay.txt` |
| R3 | 租户 T：分类 C1/C2、网点 S1/S2；乐器 A/B 属 C1+S1、乐器 C 属 C2+S2，均 `available`；请求 `?category_id=<C1>`、`?site_id=<S1>`、`?category_id=not-a-uuid`、`?site_id=not-a-uuid` | `GET /api/user/instruments`（`ListInstruments`） | `docs/evidence/3222/R3-list-param-validation.txt` |
| R4 | 修后 `docs/spec/api/api.md`（§6.0 错误码 + §8.12 字段/不变量） | `bash scripts/verify-3222.sh r4` | `docs/evidence/3222/R4-docs-api.txt` |
| R5 | `services.CalculatePricing(100, 50000, config)`，config 三档 0/5/30 + 修后 `backend` 全包 | `go build ./...` + `go test ./services -run TestCalculatePricingCarriesTierDiscount3222` | `docs/evidence/3222/R5-build-unit.txt` |
| R6 | 修后 HEAD（干净树、已 push `origin/issue-3222`） | `pre-ready-check.sh 3222` | `docs/evidence/3222/pre-ready-3222.json` |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）；证据必须在 fix commit **之后**生成。
- **自检结论**：每份文本产物末行 `RESULT: PASS`（由 `verify_lib_finish` 对账产出），且 `<Qn>_OK=1` 存在。
- **R1**：`tiers[0]` = 15 天 × 100 元 = 150000 分、`discount_percent=0`；`tiers[1]` = 15 天 × 70 元 = 105000 分、`discount_percent=30`、`effective_rate=70`；`total_rent=255000`；负例：任一「`discount_percent=0` 但 `effective_rate < base`」的行（旧行为）使 `Q1_ZERO_DISCOUNT_WITH_DISCOUNTED_RATE` ≠ 0。
- **R2**：`cash_to_pay = 255000 + 100000 = 355000` 分；下单 `amount` = 3550 元 → ×100 = 355000；`shipping_fee=5000` 存在但**不**进入 `cash_to_pay`（负例：`Q2_CASH_INCLUDES_SHIPPING` 非 0 判红）。
- **R3**：合法 UUID 过滤后 total=2；非法 UUID 必须 `400`/`40002`（负例：`Q3_BAD_PARAM_SILENT_EMPTY` 非 0 判红）。
- **R4**：§8.12 同时含新不变量 `cash_to_pay == total_rent + deposit`、`discount_percent` 语义行、物流费不计入说明；§6.0 含两条参数错误行（`Q4_DOC_*` 任一为 0 判红）。
- **R5**：`CalculatePricing` 返回三档 `DiscountPercent` 与配置一致、`DailyRate` 折后值不变；负例：`DiscountPercent` 全 0 而 `DailyRate < base` 的档位数必须为 0。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红（本单只跑 `-run` 定向 + `go build`，不跑全量）。

## 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3222/R1-quote-discount.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3222/R2-cash-to-pay.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3222/R3-list-param-validation.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3222/R4-docs-api.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3222/R5-build-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3222/pre-ready-3222.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3222/evidence.json`：`schema_version=1`、`issue=3222`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致，且每行带 `exit=0`、`pass=true`、`negative_result` 与实际运行说明。
- 自由产物（非合同产物）：`docs/evidence/3222/plan.md`、`docs/evidence/3222/work-summary.md`、`docs/evidence/3222/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | integration | httptest 挂真实 `CalculateRental` + 测试库夹具（档位折扣真值表 + 旧行为负例） |
| R2 | integration | `POST /api/rental/calculate` + `POST /api/user/orders` 串联：应付 == 实收，物流费不进应付 |
| R3 | integration | httptest 挂真实 `ListInstruments`（合法过滤真值 + 非法 fail-closed 负例） |
| R4 | doc | `docs/spec/api/api.md` §6.0/§8.12 字段与错误码断言 |
| R5 | unit+build | `services.CalculatePricing` 纯函数单测 + `go build ./...` |
| R6 | gate | pre-ready 门禁 JSON（人工判定，`assert_type: prose`） |

## 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| **D1** | `discount_percent` 选「**修正**」而不是「移除」：保留字段，语义 = 该段实际生效折扣百分比（`round((1 − seg.Discount) × 100)`，含促销累计；无促销时 = 档位配置值）。实现方式是 `TierPrice` 透传折扣 + 报价用「基准价 + 折扣因子」，而非「折后价 + 折扣因子」（后者会双重折扣） | 字段已存在于 §8.12 示例（0 与 5），移除是破坏性变更；修正后 `effective_rate` 与 `discount_percent` 同源，可被契约测试锁定。`historical_baseline` = 恒 0，`target_semantics` = 实际生效折扣 |
| **D2** | `cash_to_pay` 改为 `total_rent + deposit`（本单实收，与 `POST /api/user/orders` 的 `amount` 同源）；`shipping_fee` 保留为「预计物流费，仅披露，不计入 `cash_to_pay`」 | 下单不收物流费（`user_rental.go:691`/`:752`，#1621）；不改字段名避免破坏调用方；不把 `shipping_fee` 置 0 以免丢失预计值（掩盖而非修正） |
| **D3** | `category_id`/`site_id`/`level_id`/`level` 统一走 `uuid.Parse` → 用规范串入查询；非法值 `400` + `40002` fail-closed | 与 `level_id` 既有口径一致（`user_rental.go:183-186`）；用规范串防 `{uuid}`/`urn:uuid:uuid` 这类「parse 通过但 PG cast 失败」的同族 hole |
| **D4** | **显式翻转**下列断言（`historical_baseline` → `target_semantics`）：`backend/handlers/rental_calculate_2414_test.go:142`、`backend/handlers/user_instruments_3204_test.go:435-439`、`scripts/verify-2414.sh:50`、`docs/spec/api/api.md:5888`。`scripts/verify-2414.sh` 的 r6 grep 随之同步（契约变更驱动，不是为通过实现而放宽规则）；历史产物 `docs/evidence/2414/R6-doc.txt` 不重跑 | AGENTS §语义变更：翻转清单 + 负例断言 + 审计判定；负例由 R2 的 `Q2_CASH_INCLUDES_SHIPPING=0` 承担 |
| **D5** | 不改 `Count`/`Find` 的错误吞掉（DB 故障仍可能 200 空列表） | 超出本单 finding 范围（本单只收口「参数写错」）；统一错误处理另立 Issue（Out of Scope 第 5 条） |
| **D6** | 全量 `go test ./...` 交给 develop 波次（`### Gate Scope` + `Gate-Board: #2450`）；本单 gate 只跑 `go build ./...` + `-run` 定向 | #170 / #2651 吞吐规则；R5 只做定向 + 编译 |
| **D7** | 前端零改动：PC 端合计已按 `total_rent + deposit` 展示（#3204），`cash_to_pay` 无消费方；不新增调用点 | `git grep rental/calculate` 只有 PC 详情页 1 处调用（#3204 D4）；本单只改后端字段与文档 |
| **D8** | 促销/优惠码组合不进测试期望值（只进文档语义） | `testfixtures.allTables` 未建 `promo_plan_details`，造夹具成本高且本单不是促销口径 Issue（§1 工具盲区 2） |

## 10. Out of Scope

- **`frontend-pc` / `frontend-mobile` 零改动**：PC 已按 `total_rent + deposit` 展示；H5/weapp 无调用方。
- **`POST /api/user/orders` / `/batch` 的 `pricing_breakdown` 快照**：`tier_segments[].discount` 仍为 1（折扣由 `rate` 承载），消费方（结算/定损）只用 `rent_days`/`final_daily_rent`，与本单对外字段无关 → 不统一（F5）。
- **`gift_points_max` 的基数**：仍为 `total_rent + deposit + shipping_fee`，与结算侧 cap 基数（不含押金/物流，`user_rental_points_2362_test.go:60-70`）的差异另立 Issue（F6）。
- **`shipping_fee` 的来源**：报价仍硬编码 50 元，未接 `instrument.pricing`/`pricing_overrides` 的 `shipping_fee`；本单只保证它不计入应付。
- **`Count`/`Find` 的 DB 错误处理**：仍丢弃 error（D5）；统一错误处理另立 Issue。
- **其它查询参数校验**：`status`/`sort`/`page`/`pageSize` 保持既有行为（`page<=0` 仍可能空列表）；不扩为「统一参数校验」大改。
- **促销/优惠码组合语义的契约测试**：见 D8。
- **真实浏览器/真机验收**：无前端改动，不在本单合同内。

## 11. Dependencies

- none

## 12. Core Update

**[Core Update Required]** — `docs/spec/api/api.md` 是 `AGENTS.md` 定义的核心文档。

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §6.0 参数表把 `category_id`/`site_id` 写成「本单不改校验口径」，错误码表写「不在本接口契约内」；§8.12 的不变量是 `cash_to_pay == total_rent + deposit + shipping_fee`，示例 `cash_to_pay: 8850`，`discount_percent` 无字段说明 | §6.0：`category_id`/`site_id` 行改为 UUID + fail-closed `400`/`40002`（消息「分类筛选参数不合法」/「网点筛选参数不合法」），错误码表新增两行并把「其他参数非法」改为「除四个 UUID 参数外不校验」；§8.12：示例 `cash_to_pay` 改 `8800`，新增 `tiers[].discount_percent` 语义，不变量改为 `cash_to_pay == total_rent + deposit` + `sum(tiers[].subtotal) == total_rent`，写明 `shipping_fee` 为预计值不计入且归还验收时结算，`gift_points_max` 改为显式公式，并注明 #2414 D5 旧口径已由 #3222 修订 | 端点契约与顾客可见金额口径必须有唯一权威文档；#3204 的规避只做「前端不展示」，字段语义仍未收口，不写文档就会再次漂移 |

### Workload

- Size: M
- Basis: 3 个源码文件（`backend/services/pricing.go`、`backend/handlers/user_rental.go`、`docs/spec/api/api.md`）+ 3 个新测试文件 + 2 个既有测试断言翻转 + 2 个证据脚本（新增 `scripts/verify-3222.sh`、更新 `scripts/verify-2414.sh`）+ 6 条证据行；无 migration、无新增端点、无前端改动
- Confidence: medium（`go test` 依赖外部测试库；R2 的下单夹具需要 `SeedVerifiedCustomer`/`SeedSiteFK` 完整链路；促销组合语义不测，见 D8）

### Files（变更文件清单）

- `backend/services/pricing.go`
- `backend/services/pricing_tier_discount_3222_test.go`
- `backend/handlers/user_rental.go`
- `backend/handlers/rental_quote_3222_test.go`
- `backend/handlers/user_instruments_params_3222_test.go`
- `backend/handlers/rental_calculate_2414_test.go`
- `backend/handlers/user_instruments_3204_test.go`
- `docs/spec/api/api.md`
- `scripts/verify-3222.sh`
- `scripts/verify-2414.sh`
- `docs/evidence/3222/plan.md`
- `docs/evidence/3222/evidence.json`
- `docs/evidence/3222/work-summary.md`
- `docs/evidence/3222/changed-files.txt`
- `docs/evidence/3222/R1-quote-discount.txt`
- `docs/evidence/3222/R2-cash-to-pay.txt`
- `docs/evidence/3222/R3-list-param-validation.txt`
- `docs/evidence/3222/R4-docs-api.txt`
- `docs/evidence/3222/R5-build-unit.txt`
- `docs/evidence/3222/pre-ready-3222.json`

### Gate Scope

Gate Scope: local
Gate-Board: #2450

## Endpoints（来源：`bash scripts/api-endpoint-check.sh --extract`）

| 端点 | 用途 | 本单操作 |
|---|---|---|
| `POST /api/rental/calculate` | 档位报价（§8.12） | 改 `tiers[].discount_percent` 语义、`cash_to_pay` 口径 |
| `GET /api/user/instruments` | 顾客端乐器列表 | `category_id`/`site_id` 非法 UUID → `400`/`40002`；四个 UUID 参数用规范串入查询 |
| `POST /api/user/orders` | 创建订单 | 不改；R2 用它证明「报价 = 实收」 |

*Model: DeepSeek V4.1 Flash 1017 (deepseek/deepseek-flash)*

