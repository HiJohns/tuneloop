## Accepted Plan (Rev 1)

Issue: #3397 — [Follow-up] POST /api/rental/calculate 的 gift_points_max 基数含押金/物流费，与支付页上限口径不一致
Checks-Index: v1
Tags: code:go, api-contract, doc
[Core Update Required]

> **Analyze 上下文（light 节点，只读扫描 `origin/develop` @ `124837a392b8`）**
>
> `bash scripts/select-checks.sh --tags "code:go,api-contract,doc" --files "backend/handlers/gift_pay_ratio.go backend/handlers/user_rental.go backend/handlers/payment_calculate.go backend/handlers/gift_cap_3397_test.go docs/spec/api/api.md scripts/verify-3397.sh" --list`
> → `light-heavy`、`verification-matrix`、`plan-completeness`（3 baseline）、`api-path-check`、`contract-check`。
> `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md`（无 `WARN:CHECK_UNKNOWN_TAG`）。
> 未选中模块按「内联最小步骤」执行并显式记录：
> - `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：本单不改任何外部调用分支；`GetUserPointsBalance` 已在调用点返回 500/忽略，沿用既有语义，见 `## Out of Scope` 第 5 条）；
> - `SKIP:CHECK_NOT_SELECTED reachability`（内联：两个变更点都在已注册的生产路由 `POST /api/rental/calculate`、`POST /api/pay/calculate` 上，由 httptest 挂真实 handler 断言）；
> - `SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：见 `## Core Update`，逐文档列目标/现状/改动/原因）。
>
> 本轮未执行 `go build/test`、`npm build/lint`、`pre-ready`，未创建 worktree。

## 0. 现状核对（只读扫描 `origin/develop` @ `124837a392b8`）

Issue 正文的**端点名与支付页基数**都需要按代码修正；结论仍是「双端上限口径分裂」，但分裂量与分裂点与正文不同：

| # | 正文/推断（来源） | 代码现状（以 `origin/develop` 为据） | 判定 |
|---|---|---|---|
| 1 | 支付页端点正文写作 `payment/calculate` | 实际注册为 `POST /api/pay/calculate`（`backend/main.go:786`，`userOptionalAuth`）；`payment/calculate` 在注册表中不存在 | 正文端点名需修正 → 已在分析阶段更正正文（纯元数据，见 D10） |
| 2 | 「支付页基数为订单租金 `total_amount`，不含押金」（正文 evidence 引 `payment_calculate.go:155-165`） | `loadRentPayment` 先取 `pricing_breakdown.total_amount`（分），**再** `resp.Amount += float64(order.Deposit + order.ShippingFee)`（`payment_calculate.go:167-173`，#1758）；随后 `MaxGiftAmount = floor(resp.Amount × ratio × 100)/100`（`:106`）。即支付页基数是「租金 + 押金 + 订单实收物流费」，而新单 `shippingFee := 0.0`（`user_rental.go:691-694`，#1621）→ 支付页实际基数 = 租金 + 押金 | 正文「不含押金」判断不成立，缺口在**物流费**与**比例解析** |
| 3 | 报价侧基数含押金/物流费 → 与支付页不一致 | `giftCapBaseYuan := totalRent + depositYuan + shippingFee`（`user_rental.go:1847`，`shippingFee := float64(50)` @ `:1744`）→ 基数比分单实收多 50 元；按 `pay_ratio=0.3` 即多出 15 元上限（示例夹具：多 1500 分） | 缺陷成立（物流费部分） |
| 4 | 两侧「上限」算法只需基数一致 | **比例解析链也不同**：报价侧只读 `gift_policies`，无行则 `gift_points_max=0`，`pay_ratio=0` 时反而放行全部余额（`user_rental.go:1848-1858`）；支付页是 `gift_policies` → 旧 `points_policies`（site → merchant → system，`user_rental.go:1672-1690`）→ 兜底 `0.3`（`payment_calculate.go:125-134`） | 缺陷成立（同一算式还差比例链） |
| 5 | （未提及）第三个上限 | `POST /api/user/orders` 的 `gift_points_used` 校验（`user_rental.go:790-830`，#2362 Rev.2）以**券后租金**为基数、`points_policies` 优先，且比例未解析时拒绝使用乐币。当前**无前端发送该字段**（`grep -rn gift_points_used frontend-pc/src frontend-mobile/src` = 0 命中） | 属未使用的历史客户端路径 → `## Out of Scope` 第 2 条 |
| 6 | 「顾客会看到两个不同的上限」 | PC 确认框（`frontend-pc/src/pages/InstrumentDetailUser.jsx:299-320`）只渲染 `total_rent + deposit`，**未渲染** `gift_points_max`；移动支付页只读 `/api/pay/calculate`（`Payment.jsx:145`） | 目前是**契约级**分裂（无 UI 数值并排），一旦任何端渲染报价字段即暴露 → 本单按契约收口 |
| 7 | 既有断言 | `grep -rn gift_points_max backend/handlers/*_test.go` = 0 命中（无测试锁定旧上限）；`scripts/verify-2414.sh:52` 只要求文档出现 `gift_points_max` 字样；`docs/spec/api/api.md` §8.12 明写「基数仍为 `total_rent + deposit + shipping_fee`（#3222）」 | 旧口径只在文档与实现中，需显式翻转（见 §3） |

**结论**：按 Issue `proposed_acceptance` 第 1 条「与支付页一致」收口。支付页基数是**本单实收**（新单 = 租金 + 押金），因此唯一权威基数 = `cash_to_pay`；报价侧去掉「预计物流费」，比例解析与支付页同源（单一函数），`pay_ratio=0` 语义统一为「禁止抵扣」。不改支付页金额与字段单位（`#2180`：报价 `gift_points_max` 元，支付页 `max_gift_amount` 分）。

## 1. Input Truth & Tool Preflight

**Source of truth（唯一权威）**

1. 端点注册表 = `backend/main.go`：`POST /api/rental/calculate`（`:756`）、`POST /api/pay/calculate`（`:786`）、`POST /api/user/orders`（`:741`）。本计划端点已用 `bash scripts/api-endpoint-check.sh --extract` 核对。
2. 报价侧口径 = `backend/handlers/user_rental.go`：`custom deposit`/定价（`:1704-1760`）、租金（`:1779`）、押金分（`:1731`）、`cash_to_pay`（`:1862`）、响应字段（`:1865-1878`）。
3. 支付页口径 = `backend/handlers/payment_calculate.go`：`loadRentPayment`（`:156-190`）、`MaxGiftAmount`（`:106`）、比例链（`:125-134`）。
4. 下单实收口径 = `user_rental.go:691-694`（物流费不在下单收取，#1621）+ `:752`（`amount = 租金 + 押金`）+ `:1862`（`cash_to_pay` 同口径，#3222）。
5. 单位契约 = `docs/spec/api/api.md` §8.12「#2180 使用单位」（`gift_points_max` 元）与 §8.11.1 `wallet` 行（`promo_points`/`max_gift_amount` 分）。
6. 会员等级 → 礼品策略回落 = `backend/services/membership_engine.go:133-147`（等级行缺省回落 level 0）。

**开工基线复核**（任一不符 → `PRECONDITION_FAIL`，回 Architect 重出计划）

1. `grep -c 'giftCapBaseYuan := totalRent + depositYuan + shippingFee' backend/handlers/user_rental.go` = **1**；
2. `grep -c 'shippingFee := float64(50)' backend/handlers/user_rental.go` = **1**，且 `grep -c 'shippingFee := 0.0' backend/handlers/user_rental.go` = **2**（下单 + 批量）；
3. `grep -c 'maxGiftRatio := 0.3' backend/handlers/payment_calculate.go` = **1**；
4. `grep -c 'func queryApplicablePointsPolicies' backend/handlers/user_rental.go` = **1**，且 `grep -c 'func policyPriority' backend/handlers/user_rental.go` = **1**；
5. `grep -c '基数仍为' docs/spec/api/api.md` = **1**；
6. `grep -c 'gift_points_max' backend/handlers/*_test.go` = **0**（无既有断言锁定旧上限）；
7. `git ls-files --error-unmatch backend/handlers/gift_pay_ratio.go` 失败（新文件尚不存在）。

**损坏输入拒绝规则（不得改断言收场）**

1. 「本单实收相同」的同一夹具下，报价 `gift_points_max × 100` 必须等于 `floor(min(promo_points, max_gift_amount))`；任一偏离 → 判红，禁止只改期望值。
2. 物流费不得进入赠点上限基数：新单 `shipping_fee=0`，报价夹具的 `shipping_fee=5000`（预计值）必须**不**使上限增加 1500 分；产物出现 975 元（含物流费）→ 判红。
3. 比例解析必须两侧同链：任何一侧单独解析（例如报价只读 `gift_policies`）→ 判红。
4. `pay_ratio=0` 必须两侧都为 0（0 = 禁止抵扣，禁止解释为「不设上限」）。
5. 禁止修改 `gift_points_max` / `max_gift_amount` 的单位（元 / 分，#2180）：相等性只在换算后成立，改单位是破坏性变更。

**工具盲区（显式登记）**

1. `go test` 依赖测试库（`backend/handlers/testfixtures/db.go:107-138` 读 `POSTGRES_*`/`TUNELOOP_TEST_DB`；不可达即 `t.Fatalf`，禁止 `TUNELOOP_TEST_ALLOW_SKIP=1` 假绿）。本单 runner 用一次性库 `127.0.0.1:15433` / `tuneloop_test_3397`。
2. 促销/优惠码组合不进期望值：`testfixtures.allTables` 未建 `promo_plan_details`；本单夹具无促销、无优惠码，只断言「无促销时上限」。
3. 无前端改动 → 无 weapp 渲染行、无 UI 证据行。
4. 支付页的实际扣减入口 `POST /api/pay/prepay` 只把 `gift_used` 落到支付记录（`wechatpay_prepay.go:186-189`），**不校验**上限；本单只统一「上限的展示/契约」，不新增扣减侧校验（`## Out of Scope` 第 3 条）。

## 2. 变更设计（实现前锁定）

### 2.1 B1 新增 `backend/handlers/gift_pay_ratio.go`：比例唯一解析

```go
package handlers

// DefaultGiftPayRatio 兜底抵扣比例（与支付页历史实现一致）。
const DefaultGiftPayRatio = 0.3

// resolveGiftPayRatio 是「赠点抵扣比例」的唯一解析入口（#3397）：
// 报价端点 POST /api/rental/calculate 与支付页端点 POST /api/pay/calculate
// 必须逐值同源。
//
// 顺序：gift_policies 按会员等级（缺行回落 level 0）→ 旧 points_policies
// （site > merchant > system）→ DefaultGiftPayRatio。
func resolveGiftPayRatio(db *gorm.DB, levelID int, tenantID, orgID string) float64 {
	if policy := services.GetGiftPolicyByLevel(db, levelID); policy != nil {
		return policy.PayRatio
	}
	if policies, err := queryApplicablePointsPolicies(db, tenantID, orgID); err == nil && len(policies) > 0 {
		return policies[0].MaxPayRatio
	}
	return DefaultGiftPayRatio
}
```

- `queryApplicablePointsPolicies` / `policyPriority` 保留在原文件（`user_rental.go:1672-1690`），不搬包、不改排序语义。
- 该函数只做取值，不做「0 = 不设上限」特判：`0` 原样返回，由调用方乘出 0 上限。

### 2.2 B2 `backend/handlers/payment_calculate.go`：改调唯一解析（行为等价）

`getWalletInfo`（`:125-134`）替换为：

```go
maxGiftRatio := resolveGiftPayRatio(db, levelIDOrZero(user.MembershipLevelID), tenantID, "")
```

- **行为不变**：策略存在 → 取 `PayRatio`；否则旧 `points_policies`；否则 `0.3`。
- `MaxGiftAmount` 公式（`:106`）不动（`floor(amount × ratio × 100)/100`，分）。

### 2.3 B3 `backend/handlers/user_rental.go`：报价上限 = 同一算式

`CalculateRental` 的赠点上限块（`:1842-1858`）替换为：

```go
// #3397：赠点上限与 POST /api/pay/calculate 同一算式：
//   cap_cents = 本单实收(分) × pay_ratio；本单实收 = total_rent + deposit
//   （预计物流费不计入，#3222/#1621）。
giftPointsMaxCents := float64(0)
if localUser.ID != "" {
	giftCapBaseCents := totalRentCents + depositCents
	ratio := resolveGiftPayRatio(db, levelIDOrZero(localUser.MembershipLevelID), middleware.GetTenantID(ctx), "")
	giftPointsMaxCents = math.Floor(float64(giftCapBaseCents) * ratio)
	if giftPointsBalance < giftPointsMaxCents {
		giftPointsMaxCents = giftPointsBalance
	}
}
```

响应行 `:1871` 改为 `"gift_points_max": math.Floor(giftPointsMaxCents / 100)`。

- 基数用**分**（`totalRentCents + depositCents`）而不是元浮点，避免二次舍入；`shippingFee`/`shippingFeeCents` 保持 5000（仅披露），`cash_to_pay`（`:1862`）不动。
- 未登录（`localUser.ID == ""`）→ 上限 0（保持既有语义）。
- 不再需要 `giftPointsBalance` 之外的最小值判断（余额上限保留）。

### 2.4 B4 `docs/spec/api/api.md`（核心文档）

1. `### 8.12 租金计算（v3 阶梯累加）`
   - 示例：`"shipping_fee": 50` → `"shipping_fee": 5000`（分，预计物流费 50 元，修 `:6029` 的单位笔误）；`"gift_points_max": 100` → `44`。
   - 赠点上限说明改为**唯一算式**（替换 `:6039` 的 `min(用户赠点余额, 总支付额 × PointsPolicy.MaxPayRatio)` 与「现金 = 总支付额 − 赠点」的模糊表述）：
     `赠点上限（#3397）= min(用户赠点余额, 本单实收 × pay_ratio)`，以分计算后按 `math.Floor(cents / 100)` 返回**元**（#2180）。
   - 新增两行口径：
     - `本单实收 = cash_to_pay = total_rent + deposit`（预计物流费不计入，新单 `shipping_fee` 仅披露）；`POST /api/pay/calculate` 的 `wallet.max_gift_amount`（分）= `floor(amount × pay_ratio)`、`amount` 同为本单实收，故两处在「100 分/元」换算后逐值相等。
     - `pay_ratio` 唯一解析（两侧同源）= `gift_policies` 按会员等级（缺行回落 `level_id=0`）→ 旧 `points_policies`（`site` > `merchant` > `system`）→ `0.3`；`0` 表示**禁止**赠点抵扣（上限 0）。
   - 删除 `:6043` 旧句「`gift_points_max` 的基数仍为 `total_rent + deposit + shipping_fee`（赠点上限口径，与应付不同）」，改为「基数与 `cash_to_pay` 一致（#3397 修订 #3222）」。
   - 保留 `cash_to_pay == total_rent + deposit`、`sum(tiers[].subtotal) == total_rent` 两条不变量（#3222）。
2. `### 8.11.1 支付计算`
   - `wallet` 行（`:5383`）补公式与来源：`max_gift_amount = floor(amount × max_gift_ratio × 100)/100`（分），`amount` = 本单实收（租金 + 押金 + 订单实际收取的物流费），`max_gift_ratio` 解析与 §8.12 同源（#3397）。

### 2.5 B5 测试 `backend/handlers/gift_cap_3397_test.go`（新增）

夹具（每个用例自建，互不牵连；提交 token 用 `t.Logf("USER3397_TOKEN %s=%d", k, v)`）：

- 租户 `T`：`merchant_pricing_configs.config = {"tiers":[{"days_max":-1,"discount_percent":0}],"deposit_mode":"custom"}`（`SeedPricingTemplateFK`）。
- 乐器 `X`：`base_daily_rate=10000` 分（100 元/天）、`deposit=20000` 分（200 元，显式 → 覆盖定价）、`stock_status=available`。
- 用户 `U`：`id = iam_sub = U`、`tenant_id=T`、无会员等级（→ level 0 策略）。
- 乐币余额：`seedPointsBatch(t, db, U, 200000)`（2000 元）。
- 订单 `O`：`pricing_breakdown={"total_amount":300000}`（租金 3000 元）、`Deposit=20000`、`ShippingFee=0`（`testfixtures.SeedOrderParents` 后再 `Create`）。
- 路由：一个 `gin.Engine` 同时挂 `POST /api/rental/calculate` + `POST /api/pay/calculate`；上下文用 `testutil.MakeOrderingCustomer(U)`（顾客 JWT，tid 为空）。
- 请求：报价 `{instrument_id: X, days: 30}` → `total_rent=300000` 分、`deposit=20000` 分、`shipping_fee=5000` 分、本单实收 320000 分；支付 `{type:"rent", id: O}` → `amount=320000` 分。

用例：

1. `TestGiftCapQuoteMatchesPayment3397`（先 `Delete(&models.GiftPolicy{})`、`Delete(&models.PointsPolicy{})`，再建 `gift_policies(level 0, pay_ratio=0.3)`）
   - 节点：报价 `gift_points_max` = `min(200000, floor(320000×0.3)) / 100` = **960** 元；支付 `max_gift_amount` = **96000** 分。
   - 断言：`quote*100 == floor(min(promo_points, max_gift_amount))`；且 `quote` ≠ 975（975 = 旧「含 50 元物流费」基数 `(320000+5000)×0.3`）。四个 token：`Q1_QUOTE_CAP_YUAN=960`、`Q1_PAY_MAX_GIFT_CENTS=96000`、`Q1_EQUAL_AFTER_UNIT=1`、`Q1_OLD_BASE_CAP_YUAN=975`、`Q1_SHIPPING_INCLUDED=0`。
2. `TestGiftCapRatioResolution3397`（先 `Delete(&models.GiftPolicy{})`、`Delete(&models.PointsPolicy{})`，保证分支确定）
   - 子例 A：`points_policies(scope_type=system, max_pay_ratio=0.4)`，无 `gift_policies` → 报价 **1280** 元、支付 **128000** 分（旧实现报价为 0）。
   - 子例 B：两侧无策略 → 兜底 `0.3` → 报价 **960** 元、支付 **96000** 分（旧实现报价为 0）。
   - token：`Q2_LEGACY_QUOTE_YUAN=1280`、`Q2_LEGACY_PAY_CENTS=128000`、`Q2_DEFAULT_QUOTE_YUAN=960`、`Q2_DEFAULT_PAY_CENTS=96000`、`Q2_EQUAL_AFTER_UNIT=1`。
3. `TestGiftCapZeroRatio3397`（先清空两侧策略，再建 `gift_policies(level 0, pay_ratio=0)`）
   - 断言：两侧上限均为 **0**；旧实现报价 = 余额 2000 元。token：`Q3_ZERO_QUOTE_YUAN=0`、`Q3_ZERO_PAY_CENTS=0`、`Q3_BALANCE_YUAN=2000`、`Q3_QUOTE_EQUALS_BALANCE=0`。

### 2.6 B6 证据 runner `scripts/verify-3397.sh`（新增）

形态照 `scripts/verify-3222.sh`：`r1..r5|selfcheck`；source `scripts/verify-lib.sh`；首行 `verify_lib_provenance 3397`、末行由 `verify_lib_finish 3397` 对账；`go build`/`go test` 经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只包命令）；测试库 `127.0.0.1:15433` / `tuneloop_test_3397`；产物只写 `docs/evidence/3397/`；只跑 `-run` 定向（禁止全量，P20）。

- `r4`：文档断言（grep 新算式 / 旧句消失 / `wallet` 公式 / `shipping_fee` 单位）。
- `r5`：`go build ./...` + `go test ./handlers -run '^TestGiftCap(QuoteMatchesPayment|RatioResolution|ZeroRatio)3397$' -count=1` + 既有支付页上限回归 `go test ./handlers -run '^(TestGiftPolicyAffectsPaymentCalculate|TestWalletInfo_PromoPointsCents)$' -count=1` + 单一解析调用点计数。

## 3. 语义变更：保持 / 翻转

| # | 既有行为 / 断言 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 报价 `gift_points_max` 基数 = `total_rent + deposit + shipping_fee`（`user_rental.go:1847`；文档 `api.md:6043` 明文「基数仍含物流费」） | 多 50 元预计物流费 → 上限多 15 元（示例夹具 1500 分） | **翻转**为本单实收（`total_rent + deposit`），物流费不计入 | §0 第 2/3 行；#3222 已把 `cash_to_pay` 收口为本单实收 |
| F2 | 报价比例只读 `gift_policies`，无行 → 上限 0 | 与支付页（旧策略 → 0.3）不一致 | **翻转**为调用 `resolveGiftPayRatio`（与支付页同链） | §0 第 4 行 |
| F3 | 报价 `pay_ratio=0` → 上限 = 全部余额（`if policy.PayRatio > 0` 才乘） | 0 = 不设上限的隐含语义 | **翻转**为 `0` → 上限 0（= 禁止抵扣，与支付页一致） | 同上；`gift_policies.go:159-166` 允许配置 0 |
| F4 | 文档「基数仍为 `total_rent + deposit + shipping_fee`」及 `min(…, 总支付额 × MaxPayRatio)` 模糊表述 | 旧口径载体 | **翻转**为唯一算式 + 比例解析链（§2.4） | §3 F1/F2 |
| F5 | 支付页 `max_gift_amount` 的基数、比例优先级、兜底 0.3 | 本单权威 | **保持不动**（仅把比例解析抽成函数，行为等价） | 本单以支付页为唯一权威 |
| F6 | `POST /api/user/orders` 的 `gift_points_used` 校验（券后租金基数、`points_policies` 优先） | 无前端调用（`grep` = 0） | **保持不动**（`## Out of Scope` 第 2 条） | #2362 Rev.2 是历史下单路径 |
| F7 | `scripts/verify-2414.sh` r6 的 `grep -q "gift_points_max"` | 只要求字样存在 | **保持**（不失效）：本单不删该字段 | `scripts/verify-2414.sh:52` |

既有测试无一断言旧上限（`grep -rn gift_points_max backend/handlers/*_test.go` = 0），因此本单**无需翻转测试断言**，只需新增契约测试；旧口径的翻转面是代码 + 文档。

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 报价与支付页上限逐值相等（物流费不计入） | `backend/handlers/user_rental.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/gift_cap_3397_test.go` | `POST /api/rental/calculate` + `POST /api/pay/calculate` | 夹具：租金 300000 分、押金 20000 分、预计物流费 5000 分、`pay_ratio=0.3`、余额 200000 分；30 天 | Go httptest + 测试库 | 报价 `gift_points_max=960` 元；支付 `max_gift_amount=96000` 分；`quote*100 == floor(min(balance, pay))`；旧基数（975）不出现 | `bash scripts/verify-3397.sh r1` |
| R2 比例解析与支付页同链（旧策略 → 兜底 0.3） | `backend/handlers/gift_pay_ratio.go`、`backend/handlers/user_rental.go`、`backend/handlers/gift_cap_3397_test.go` | 同上两个端点 | 同 R1 夹具；A：仅 `points_policies(system, 0.4)`；B：两侧无策略 | Go httptest + 测试库 | A：报价 1280 元 / 支付 128000 分；B：报价 960 元 / 支付 96000 分；旧实现报价 0 | `bash scripts/verify-3397.sh r2` |
| R3 `pay_ratio=0` 语义统一为禁止抵扣 | `backend/handlers/gift_pay_ratio.go`、`backend/handlers/gift_cap_3397_test.go` | 同上两个端点 | 同 R1 夹具；`gift_policies(level 0, pay_ratio=0)` | Go httptest + 测试库 | 两侧上限均为 0；报价不再等于余额 2000 元 | `bash scripts/verify-3397.sh r3` |
| R4 API 文档唯一算式同步 | `docs/spec/api/api.md` | 文档 | 修后文档 | 文档 | §8.12 含唯一算式 + 本单实收 + 比例链 + `POST /api/pay/calculate`；旧句消失；§8.11.1 `wallet` 含公式；示例 `shipping_fee=5000` | `bash scripts/verify-3397.sh r4` |
| R5 编译 + 定向契约/回归测试 + 单一解析调用点 | `backend/handlers/gift_pay_ratio.go`、`backend/handlers/user_rental.go`、`backend/handlers/payment_calculate.go` | `go build ./...`；`go test ./handlers -run ...` | 修后工作树（Go 工具链，测试库用于定向用例） | Go | `go build ./...` exit 0；三个 `TestGiftCap*3397` exit 0；既有支付页上限两用例 exit 0；`resolveGiftPayRatio` 调用点 = 2 | `bash scripts/verify-3397.sh r5` |
| R6 pre-ready 门禁（静态 + 证据 + 门径） | `docs/evidence/3397/pre-ready-3397.json` | `pre-ready-check.sh 3397` | 修后 HEAD、干净树、已 push `origin/issue-3397` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P12/P13/P14/P17/P20/P21 PASS；P5 由 Gate Scope 承担（D6） | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3397 --summary-file docs/evidence/3397/work-summary.md --changed-files docs/evidence/3397/changed-files.txt --evidence-file docs/evidence/3397/evidence.json --report docs/evidence/3397/pre-ready-3397.json` |

## 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3397.sh r1` | `docs/evidence/3397/R1-quote-vs-payment.txt` | exit 0；首行 provenance；含 `Q1_TEST_EXIT=0`、`Q1_QUOTE_CAP_YUAN=960`、`Q1_PAY_MAX_GIFT_CENTS=96000`、`Q1_EQUAL_AFTER_UNIT=1`、`Q1_OLD_BASE_CAP_YUAN=975`、`Q1_SHIPPING_INCLUDED=0`、`Q1_OK=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | 上限仍含 50 元预计物流费（`Q1_QUOTE_CAP_YUAN` = 975 或 `Q1_SHIPPING_INCLUDED` = 1）或两侧不相等（`Q1_EQUAL_AFTER_UNIT` = 0）→ 失败 | dev |
| R2 | `bash scripts/verify-3397.sh r2` | `docs/evidence/3397/R2-ratio-resolution.txt` | exit 0；首行 provenance；含 `Q2_TEST_EXIT=0`、`Q2_LEGACY_QUOTE_YUAN=1280`、`Q2_LEGACY_PAY_CENTS=128000`、`Q2_DEFAULT_QUOTE_YUAN=960`、`Q2_DEFAULT_PAY_CENTS=96000`、`Q2_EQUAL_AFTER_UNIT=1`、`Q2_OK=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | 报价仍只读 `gift_policies`（旧策略/兜底两例报价 = 0）或与支付页不等 → 失败 | dev |
| R3 | `bash scripts/verify-3397.sh r3` | `docs/evidence/3397/R3-zero-ratio.txt` | exit 0；首行 provenance；含 `Q3_TEST_EXIT=0`、`Q3_ZERO_QUOTE_YUAN=0`、`Q3_ZERO_PAY_CENTS=0`、`Q3_BALANCE_YUAN=2000`、`Q3_QUOTE_EQUALS_BALANCE=0`、`Q3_OK=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | `pay_ratio=0` 时报价放行全部余额（`Q3_QUOTE_EQUALS_BALANCE` = 1 或 `Q3_ZERO_QUOTE_YUAN` = 2000）→ 失败 | dev |
| R4 | `bash scripts/verify-3397.sh r4` | `docs/evidence/3397/R4-docs-api.txt` | exit 0；首行 provenance；含 `Q4_DOC_EXIT=0`、`Q4_DOC_SHARED_FORMULA=1`、`Q4_DOC_UNIQUE_RATIO=1`、`Q4_DOC_OLD_BASE_REMOVED=1`、`Q4_DOC_PAY_WALLET_FORMULA=1`、`Q4_DOC_SHIPPING_FEE_CENTS=1`、`Q4_OK=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | 文档仍写旧基数（`Q4_DOC_OLD_BASE_REMOVED` = 0）、缺比例链（`Q4_DOC_UNIQUE_RATIO` = 0）或缺 `wallet` 公式（`Q4_DOC_PAY_WALLET_FORMULA` = 0）→ 失败 | dev |
| R5 | `bash scripts/verify-3397.sh r5` | `docs/evidence/3397/R5-build-unit.txt` | exit 0；首行 provenance；含 `Q5_BUILD_EXIT=0`、`Q5_TEST_EXIT=0`、`Q5_REGRESSION_EXIT=0`、`Q5_RESOLVER_CALLERS=2`、`Q5_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | `go build ./...` 非 0、定向契约用例失败、既有支付页上限回归失败、或比例解析存在第二处实现（调用点 ≠ 2）→ 失败 | dev |
| R6 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3397 --summary-file docs/evidence/3397/work-summary.md --changed-files docs/evidence/3397/changed-files.txt --evidence-file docs/evidence/3397/evidence.json --report docs/evidence/3397/pre-ready-3397.json` | `docs/evidence/3397/pre-ready-3397.json` | assert_type: prose — 人工判定行：`jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17/P20/P21 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P17 计划来源不一致、P20 全量痕迹）→ 失败 | dev |

## 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 租户 T + 定价 `{"tiers":[{"days_max":-1,"discount_percent":0}],"deposit_mode":"custom"}`；乐器 X：`base_daily_rate=10000`、`deposit=20000`；用户 U（`iam_sub=U`，余额 200000 分）；`gift_policies(level 0, pay_ratio=0.3)`；订单 O：`pricing_breakdown.total_amount=300000`、`Deposit=20000`、`ShippingFee=0`；请求 `{instrument_id:X, days:30}` 与 `{type:"rent", id:O}` | `POST /api/rental/calculate` + `POST /api/pay/calculate`（httptest 挂真实 handler） | `docs/evidence/3397/R1-quote-vs-payment.txt` |
| R2 | 同 R1 夹具，删除两侧策略后：A 仅 `points_policies(scope_type=system, max_pay_ratio=0.4)`；B 两侧均无策略 | 同上两个端点 | `docs/evidence/3397/R2-ratio-resolution.txt` |
| R3 | 同 R1 夹具，`gift_policies(level 0, pay_ratio=0)`，删除旧策略 | 同上两个端点 | `docs/evidence/3397/R3-zero-ratio.txt` |
| R4 | 修后 `docs/spec/api/api.md`（§8.12 + §8.11.1） | `bash scripts/verify-3397.sh r4` | `docs/evidence/3397/R4-docs-api.txt` |
| R5 | 修后 `backend` 全包 + `handlers` 定向用例 | `go build ./...` + `go test ./handlers -run '^TestGiftCap(QuoteMatchesPayment|RatioResolution|ZeroRatio)3397$'` + 既有支付页上限两用例 | `docs/evidence/3397/R5-build-unit.txt` |
| R6 | 修后 HEAD（干净树、已 push `origin/issue-3397`） | `pre-ready-check.sh 3397` | `docs/evidence/3397/pre-ready-3397.json` |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）；证据必须在 fix commit **之后**生成。
- **自检结论**：每份文本产物末行 `RESULT: PASS`（由 `verify_lib_finish` 对账产出），且 `<Qn>_OK=1` 存在。
- **R1**：报价 960 元 = 支付 96000 分（100 分/元），且旧「含物流费」值 975 元不出现（负例 `Q1_SHIPPING_INCLUDED=0`）。
- **R2**：旧策略 0.4 → 1280 元 / 128000 分；兜底 0.3 → 960 元 / 96000 分；两例均相等（负例：报价 = 0 判红）。
- **R3**：`pay_ratio=0` → 两侧 0；余额 2000 元不得成为报价上限（负例 `Q3_QUOTE_EQUALS_BALANCE=0`）。
- **R4**：§8.12 同时含唯一算式、本单实收、比例链三要素，且旧句消失；§8.11.1 含 `max_gift_amount` 公式；示例 `shipping_fee` 为 5000（分）。
- **R5**：`go build ./...` exit 0；三个新用例与两个既有支付页用例 exit 0；`resolveGiftPayRatio` 调用点 = 2（单一实现，允许定义文件出现 `func resolveGiftPayRatio`）。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红（本单只跑 `-run` 定向 + `go build`，不跑全量）。

## 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3397/R1-quote-vs-payment.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3397/R2-ratio-resolution.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3397/R3-zero-ratio.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3397/R4-docs-api.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3397/R5-build-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3397/pre-ready-3397.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3397/evidence.json`：`schema_version=1`、`issue=3397`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致，且每行带 `exit=0`、`pass=true`。
- 自由产物（非合同产物）：`docs/evidence/3397/plan.md`、`docs/evidence/3397/work-summary.md`、`docs/evidence/3397/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | integration | 报价 + 支付页两端点串联：同一本单实收 → 上限逐值相等（含旧基数负例） |
| R2 | integration | 比例解析两分支（旧 `points_policies` / 兜底 0.3）在两端点同源 |
| R3 | integration | `pay_ratio=0` 边界：两侧 0，旧行为（余额）判红 |
| R4 | doc | `docs/spec/api/api.md` §8.12 / §8.11.1 唯一算式与单位断言 |
| R5 | unit+build | `go build ./...` + 定向契约/回归用例 + 单一解析调用点计数 |
| R6 | gate | pre-ready 门禁 JSON（人工判定，`assert_type: prose`） |

## 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| **D1** | 唯一权威基数 = **支付页「本单实收」** = `amount` = 租金 + 押金（+ 订单实际收取的物流费；新单为 0），即 `cash_to_pay`。报价侧去掉硬编码 50 元预计物流费；支付页基数不动 | #3222 已把 `cash_to_pay` 收口为本单实收；新单物流费=0（#1621）；Issue `proposed_acceptance` 第 1 条「与支付页一致」。`historical_baseline` = 报价含物流费、支付页按订单；`target_semantics` = 两侧同为本单实收 |
| **D2** | **不改字段单位**：报价 `gift_points_max` 仍为元（#2180），支付页 `wallet.max_gift_amount` 仍为分；契约相等性按 100 分/元换算后断言 | 改单位是破坏性变更；`#2180` 与 §8.11.1 已各自约定单位 |
| **D3** | 比例解析抽为 handlers 包内单一函数 `resolveGiftPayRatio`（策略 → 旧策略 → 0.3），支付页行为等价（refactor），不搬包、不改 `policyPriority` | 报告与支付页必须同源；搬包会扩大 diff 与回归面 |
| **D4** | **显式翻转**：报价基数（含物流费 → 不含）、比例链（仅 `gift_policies` → 同支付页）、`pay_ratio=0`（放行余额 → 0）、文档旧句（`api.md:6043`）。既有测试无旧断言（`grep gift_points_max backend/handlers/*_test.go` = 0），故只新增契约测试；`scripts/verify-2414.sh` r6 仍通过（只检查字样） | AGENTS §语义变更：翻转清单 + 负例由 R1/R2/R3 承担 |
| **D5** | 不改 `POST /api/user/orders` 的 `gift_points_used` 校验（券后租金基数、`points_policies` 优先） | 当前无前端发送该字段（`grep` = 0）；属历史客户端路径（#2362），另立 Issue |
| **D6** | 全量 `go test ./...` 交给 develop 波次（`### Gate Scope` + `Gate-Board: #2450`）；本单 gate 只跑 `go build ./...` + `-run` 定向 | #170 / #2651 吞吐规则 |
| **D7** | 前端零改动：PC 确认框不渲染 `gift_points_max`，支付页只读 `/api/pay/calculate` | `git grep rental/calculate` 仅 `frontend-pc/src/pages/InstrumentDetailUser.jsx:38`（#3204 D4），不展示该字段 |
| **D8** | `WARN:CHECK_CAP` 丢弃的模块按 §0 的 `SKIP:CHECK_NOT_SELECTED` 内联口径执行，不打开未选中模块 | analyze 检查模块选择协议 |
| **D9** | 不在本单新增「支付页扣减上限」的服务端校验（`/api/pay/prepay` 只落 `gift_used`，`wechatpay_prepay.go:186-189`）；本单只统一上限的**契约与展示** | 扣减侧校验属支付金额/风控口径，牵动 `prepay` 金额信任模型，另立 Issue |
| **D10** | 分析阶段更正 Issue 正文的端点名（`payment/calculate` → `pay/calculate`，`gh issue edit`）：该串是 `plan-lint` 的端点硬门（`E_ENDPOINT_UNKNOWN`），且注册表为唯一权威（`backend/main.go:786`） | 纯元数据修正，不改需求/验收；正文其余内容（含 `followup:v1` 标记）不动 |

## 10. Out of Scope

- **`frontend-pc` / `frontend-mobile` 零改动**：PC 确认框只展示 `total_rent + deposit`，未渲染 `gift_points_max`；移动支付页只读 `/api/pay/calculate`。
- **`POST /api/user/orders` 的 `gift_points_used` 校验（#2362 Rev.2）**：基数仍是券后租金、`points_policies` 优先；当前无前端发送该字段（`grep -rn gift_points_used frontend-pc/src frontend-mobile/src` = 0 命中），属历史客户端路径，本单不改。
- **`/api/pay/prepay` 的 `gift_used` 上限校验**：现状只把 `gift_used` 写入 `raw_response`（`wechatpay_prepay.go:186-189`），回调 FIFO 扣减不比对上限；属支付风控/金额信任模型，另立 Issue。
- **`users` 自查询的 `IdentityCtx`（#2621 同族）**：`CalculateRental` 的 `localUser` 用调用方 `db` 查询（`user_rental.go:1818-1824`），staff 上下文（JWT tid 非空）时可能查不到自身行 → 上限/预存上限/会员折扣为 0；该 hole 同时影响会员折扣计算，属 #2621 家族，另立 Issue。
- **`shipping_fee` 的真实来源**：报价仍硬编码 50 元预计值（未接 `instrument.pricing`/`pricing_overrides`）；本单只保证它不进入上限基数。
- **比例上限设置 `pay_ratio_max` 的运行时夹取**：既有 admin 侧校验（`gift_policies.go:148-166`）已限制 [0,1]，本单不改。
- **促销/优惠码组合的上限语义**：夹具无 `promo_plan_details`，不写组合期望值（§1 工具盲区 2）。
- **真实浏览器/真机验收**：无前端改动，不在本单合同内。

## 11. Dependencies

- none

## 12. Core Update

**[Core Update Required]** — `docs/spec/api/api.md` 是 `AGENTS.md` 定义的核心文档（`docs/spec/api/api.md`）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §8.12 写 `赠点上限 = min(用户赠点余额, 总支付额 × PointsPolicy.MaxPayRatio)`（「总支付额」未定义），示例 `shipping_fee: 50`（与「分」单位自相矛盾，实现返回 5000），末尾明写「`gift_points_max` 的基数仍为 `total_rent + deposit + shipping_fee`（赠点上限口径，与应付不同）」；§8.11.1 `wallet` 行只有「均为分」，无 `max_gift_amount` 公式与基数 | §8.12：示例 `shipping_fee` 改 `5000`、`gift_points_max` 改 `44`；把上限写成唯一算式 `min(用户赠点余额, 本单实收 × pay_ratio)`，定义 `本单实收 = cash_to_pay = total_rent + deposit`（预计物流费不计入），写明与 `POST /api/pay/calculate` 的 `wallet.max_gift_amount`（分）同基数、按 100 分/元换算后逐值相等；写明 `pay_ratio` 唯一解析链（`gift_policies` → 旧 `points_policies` → `0.3`；`0` = 禁止抵扣）；删除「基数仍含物流费」旧句并注明 #3222 口径由 #3397 修订。§8.11.1：`wallet` 行补 `max_gift_amount = floor(amount × max_gift_ratio × 100)/100`（分）与 `amount` 口径、比例解析同源引用 | 同一业务数值（赠点上限）在两份契约里必须只有一个权威算式；不写文档就会在下一轮再次漂移（#3222 已把旧口径写进文档，本单必须显式修订而非留白）。`docs/en/api.md` 未覆盖本节（527 行，无 `rental/calculate`/`gift_points_max`），无需英文同步 |

### Workload

- Size: M
- Basis: 3 个 Go 源文件（新增 `backend/handlers/gift_pay_ratio.go`，改 `backend/handlers/user_rental.go`、`backend/handlers/payment_calculate.go`）+ 1 个新测试文件 + 1 个核心文档 + 1 个证据脚本 + 6 条证据行；无 migration、无新增端点、无前端改动
- Confidence: medium（`go test` 依赖外部测试库；R2 需显式清空 `gift_policies`/`points_policies` 以保证分支确定；不涉促销组合，见 §1 工具盲区）

### Files（变更文件清单）

- `backend/handlers/gift_pay_ratio.go`
- `backend/handlers/user_rental.go`
- `backend/handlers/payment_calculate.go`
- `backend/handlers/gift_cap_3397_test.go`
- `docs/spec/api/api.md`
- `scripts/verify-3397.sh`
- `docs/evidence/3397/plan.md`
- `docs/evidence/3397/evidence.json`
- `docs/evidence/3397/work-summary.md`
- `docs/evidence/3397/changed-files.txt`
- `docs/evidence/3397/R1-quote-vs-payment.txt`
- `docs/evidence/3397/R2-ratio-resolution.txt`
- `docs/evidence/3397/R3-zero-ratio.txt`
- `docs/evidence/3397/R4-docs-api.txt`
- `docs/evidence/3397/R5-build-unit.txt`
- `docs/evidence/3397/pre-ready-3397.json`

### Gate Scope

Gate Scope: local
Gate-Board: #2450

## Endpoints（来源：`bash scripts/api-endpoint-check.sh --extract`）

| 端点 | 用途 | 本单操作 |
|---|---|---|
| `POST /api/rental/calculate` | 租金报价（§8.12） | 改 `gift_points_max` 基数（本单实收）与比例解析（同支付页） |
| `POST /api/pay/calculate` | 支付计算（§8.11.1） | 比例解析改调唯一函数（行为等价）；基数与 `max_gift_amount` 公式不变 |
| `POST /api/user/orders` | 创建订单 | 不改（`gift_points_used` 校验属历史路径，Out of Scope） |

*Model: DeepSeek V4.1 Flash 1017 (deepseek/deepseek-flash)*

