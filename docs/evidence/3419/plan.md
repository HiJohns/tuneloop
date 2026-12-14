## Accepted Plan (Rev 1)

Issue: #3419 — [Follow-up] `docs/spec/api/api.md` §8.12（#3397 新增段）自相矛盾：等价性声明与示例不可复现
Checks-Index: v1
Tags: doc, api-contract, code:go, followup:acceptance
[Core Update Required]

> **Analyze 上下文（light 节点，只读扫描 `origin/develop` @ `b60cc6c1f`，即 #3397 的合并提交）**
>
> 检查模块选择（唯一权威）：
> `bash scripts/select-checks.sh --tags "code:go,doc,api-contract,followup:acceptance" --files "docs/spec/api/api.md backend/handlers/gift_cap_3419_test.go scripts/verify-3419.sh docs/evidence/3419/plan.md" --list`
> → `light-heavy`、`verification-matrix`、`plan-completeness`（3 baseline）、`api-path-check`、`contract-check`。
> `WARN:CHECK_UNKNOWN_TAG followup:acceptance`（非标签库成员，按「需求层来源标记」处理，不映射到任何检查模块）。
> `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md`
> 未选中模块按「内联最小步骤」执行并显式记录：
> - `SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：见 `## Core Update`，逐文档列目标/现状/改动/原因）；
> - `SKIP:CHECK_NOT_SELECTED reachability`（内联：两个端点 `POST /api/rental/calculate`、`POST /api/pay/calculate` 均已注册（`backend/main.go`），新用例用 httptest 挂真实 handler 断言，不存在不可达分支）；
> - `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：本单不改任何 handler 代码，零外部调用分支）；
> - `SKIP:CHECK_NOT_SELECTED enum-validation`（内联：不新增字段/枚举）。
>
> 本轮未执行 `go build`/`go test`、`npm`、`make`、`pre-ready`，未创建 worktree（light-heavy 边界）。

## 0. 现状核对（只读扫描 `origin/develop` @ `b60cc6c1f`）

Issue 正文的**结论成立**（§8.12 等价性声明与示例均不可复现）；另有正文未覆盖的两个反例（余额夹取只在报价侧、旧单实收物流费只进支付侧基数）需一并写清。本单以代码为准写可判定措辞。

| # | 正文/推断 | 代码与文档现状（`origin/develop` @ `b60cc6c1f`） | 判定 |
|---|---|---|---|
| 1 | §8.12 写「两处在「100 分 = 1 元」换算后**逐值相等**」 | `docs/spec/api/api.md:6041` 原文确实如此（#3397 引入） | 缺陷成立 |
| 2 | 报价侧是 `floor(上限分/100)` 元，支付侧是分 | `backend/handlers/user_rental.go:1868`：`math.Floor(giftPointsMaxCents / 100)`（`gift_points_max` 字段）；`backend/handlers/payment_calculate.go:106`：`MaxGiftAmount = math.Floor(resp.Amount*resp.Wallet.MaxGiftRatio*100) / 100`（分，不取整元） | 缺陷成立：只有上限分为 100 整数倍时等式成立 |
| 3 | 示例 `total_rent=6800`、`deposit=2000`、`cash_to_pay=8800`、文档 `gift_points_max=44` | `8800 × 0.3 = 2640` 分 → `floor(2640/100) = 26` 元；`44` 只在 `pay_ratio=0.5` 下成立，而文档记录的兜底比例是 `0.3`（`backend/handlers/gift_pay_ratio.go:11`）且示例未声明比例 | 缺陷成立：示例不可复现 |
| 4 | （正文未提）「逐值相等」的**第二个反例**：余额夹取只发生在报价侧 | 报价侧：`if giftPointsBalance < giftPointsMaxCents { giftPointsMaxCents = giftPointsBalance }`（`user_rental.go:1850-1852`）；支付侧 `getWalletInfo` 的 `MaxGiftAmount` **不夹余额**，余额只在 `wallet.promo_points` 单独给出（`payment_calculate.go:135-137`），前端自己夹：`Math.min(wallet.promo_points, wallet.max_gift_amount)`（`frontend-mobile/src/pages/Payment.jsx:156`） | 缺陷成立（等价性声明的第二个破例） |
| 5 | （正文未提）基数在「旧单实收过物流费」时也会分裂 | 报价基数 = `totalRentCents + depositCents`（`user_rental.go:1847`）；支付基数 = 订单 `pricing_breakdown.total_amount` + `order.Deposit` + `order.ShippingFee`（`payment_calculate.go:160-166`）。新单 `ShippingFee=0`（#1621）→ 两侧相等；历史单实际收过物流费 → 支付侧基数更大 | 需在文档写清「差异的唯一来源」，否则下一轮又会被当成缺陷 |
| 6 | 既有测试是否锁定了错误的等价断言 | `git grep -n 'gift_points_max' origin/develop -- 'backend/handlers/*_test.go'` 仅命中 `gift_cap_3397_test.go`（5 处），三个用例的上限分别是 `96000`/`128000`/`0`（分），**全部是 100 的整数倍**，等式在这些夹具下成立 | 断言为真值 → 保持不动（见 §3 F3），无需翻转 |

**结论**：本单**不改任何 handler 代码、不改字段单位**（`#2180`：报价元 / 支付分），只做两件事：① 把 §8.12 的等价性声明改成可判定措辞（整元粒度不等式 + 余额夹取位置 + 基数差异来源），并让示例可复现（`gift_points_max: 26`、显式 `pay_ratio=0.3`）；② 补一条**非整百基数**的契约用例，把「严格相等必须判红」固化为机器断言（正文 `proposed_acceptance` 第 1、2、3 条）。

## 1. Input Truth & Tool Preflight

**Source of truth（唯一权威）**

1. 端点注册表 = `backend/main.go`：`POST /api/rental/calculate`、`POST /api/pay/calculate`（本计划引用已用 `bash scripts/api-endpoint-check.sh --extract` 核对）。
2. 报价侧口径 = `backend/handlers/user_rental.go:1845-1868`（`giftPointsMaxCents` 计算、余额 `min`、`math.Floor(cents/100)` 返回元）。
3. 支付侧口径 = `backend/handlers/payment_calculate.go:106`（`MaxGiftAmount` 分）+ `:117-137`（`getWalletInfo` 不夹余额）+ `:160-166`（`loadRentPayment` 基数 = `total_amount` + `Deposit` + `ShippingFee`）。
4. 比例唯一解析 = `backend/handlers/gift_pay_ratio.go:23-30`（`gift_policies` → 旧 `points_policies` → `0.3`）。
5. 前端夹取 = `frontend-mobile/src/pages/Payment.jsx:156`（`min(promo_points, max_gift_amount)`）。
6. 文档唯一权威 = `docs/spec/api/api.md` §8.12（`:6004-6048`）+ §8.11.1 `wallet` 行（`:5383`）。

**开工基线复核**（任一不符 → `PRECONDITION_FAIL`，回 Architect 重出计划；以下命令在 worktree 根执行，基线 = `origin/develop` @ `b60cc6c1f`）

1. `grep -c 'math.Floor(giftPointsMaxCents / 100)' backend/handlers/user_rental.go` = **1**
2. `grep -c 'math.Floor(resp.Amount\*resp.Wallet.MaxGiftRatio\*100) / 100' backend/handlers/payment_calculate.go` = **1**
3. `grep -c 'func resolveGiftPayRatio' backend/handlers/gift_pay_ratio.go` = **1**
4. `grep -c '"gift_points_max": 44' docs/spec/api/api.md` = **1**
5. `grep -c '因此两处在「100 分 = 1 元」换算后逐值相等' docs/spec/api/api.md` = **1**
6. `grep -c 'Math.min(wallet.promo_points || 0, wallet.max_gift_amount || 0)' frontend-mobile/src/pages/Payment.jsx` = **1**
7. `git ls-files --error-unmatch backend/handlers/gift_cap_3419_test.go` 失败（新文件尚不存在）
8. `grep -c 'verify-3419' scripts/tests/verify-runners-allowlist.txt` = **0**（新 runner 必须 source `scripts/verify-lib.sh`，不得进 allowlist）

**损坏输入拒绝规则（不得改断言收场）**

1. 夹具自证：`total_rent=6800`、`deposit=2000`、`shipping_fee=5000`、`cash_to_pay=8800`、支付 `amount=8800`；任一偏离 → 判红（禁止把期望值改成实际值）。
2. 严格等式必须判红：`Q2_STRICT_EQUAL` 必须为 `0`；变成 `1` 说明要么回退成整百分夹具（夹具失效），要么实现改成取整元（属破坏性变更，另立 Issue）。
3. 整元粒度等式必须成立：`Q2_QUOTE_TIMES100_CENTS == 2600` 且 `Q2_PAY_MAX_GIFT_CENTS - Q2_QUOTE_TIMES100_CENTS == 40`（`< 100`）。
4. 余额夹取只在报价侧：子例 B 余额 `1000` 分时报价 `10` 元而支付仍 `2640` 分；两侧同时被夹 → 判红（说明理解错实现）。
5. 禁止修改 `gift_points_max`（元）/ `max_gift_amount`（分）的单位（#2180）：单位统一是破坏性变更，需 Owner 走 `needs-owner` 另立单。

**工具盲区（显式登记）**

1. `go test` 依赖测试库（`backend/handlers/testfixtures/db.go` 读 `POSTGRES_*`/`TUNELOOP_TEST_DB`；不可达即 `t.Fatalf`，禁止 `TUNELOOP_TEST_ALLOW_SKIP=1` 假绿）。本单 runner 用一次性库 `127.0.0.1:15433` / `tuneloop_test_3419`。
2. 促销/优惠码组合不进期望值：本单夹具无促销、无优惠码；`tiers[].discount_percent` 恒 0。
3. 无前端改动 → 无 weapp 渲染行、无 UI 证据行；`Payment.jsx` 的 `Math.min` 只作为文档断言的只读依据（不改代码）。
4. 文档断言（R1）是**字符串级**断言，不做语义解析；语义判定由人工评审 + R2 的机器断言共同承担（`assert_type` 见 §6）。

## 2. 变更设计（实现前锁定）

### 2.1 B1 `docs/spec/api/api.md` §8.12（核心文档，唯一实现改动面）

三处改动，逐字如下（`/work` 照抄，不得改写用词，R1 用 `grep -F` 断言这些字面量）。

**(a) 示例可复现**：`"gift_points_max": 44,` → `"gift_points_max": 26,`（其余行不动）。

**(b) 示例后新增一行复现口径**（插在示例 JSON 代码块之后、`> **字段语义（#3222）**` 之前）：

```text
> **示例复现口径（#3419）**：`total_rent=6800`、`deposit=2000` → `cash_to_pay=8800`（分）；按兜底 `pay_ratio=0.3`，支付侧 `wallet.max_gift_amount=2640` 分、报价侧 `gift_points_max=26` 元（`floor(2640/100)`）；`shipping_fee=5000` 分仅披露、不进基数。
```

**(c) 等价性声明替换**：删除原文这一行

```text
> - **本单实收** = `cash_to_pay` = `total_rent + deposit`（预计物流费不计入：新单 `shipping_fee` 仅披露，下单不收取，#1621/#3222）。`POST /api/pay/calculate` 的 `wallet.max_gift_amount`（分）以同一**本单实收**为基数、按同一 `pay_ratio` 计算，因此两处在「100 分 = 1 元」换算后逐值相等。
```

替换为下面四行

```text
> - **本单实收** = `cash_to_pay` = `total_rent + deposit`（预计物流费不计入：新单 `shipping_fee` 仅披露，下单不收取，#1621/#3222）。
> - **两端口径关系（#3419 修订 #3397）**：`POST /api/pay/calculate` 的 `wallet.max_gift_amount`（分）以同一**本单实收**为基数、按同一 `pay_ratio` 计算并返回**分**（`floor(本单实收分 × pay_ratio)`，不取整元）；报价侧 `gift_points_max` 返回**元**（`floor(上限分 / 100)`）。因此两者只在**整元粒度**上一致：`gift_points_max × 100 <= max_gift_amount < gift_points_max × 100 + 100`（差值恒小于 1 元），**仅当**上限分恰为 100 的整数倍时严格相等。**禁止**以 `gift_points_max × 100 == max_gift_amount` 作验收断言：本段示例 `本单实收 = 8800` 分、`pay_ratio = 0.3` → 支付侧 `2640` 分、报价侧 `26` 元（`2600` 分），断言相等必判红。
> - **余额夹取位置不同**：报价侧 `gift_points_max` 已对余额取 `min`（先 `min(余额分, 上限分)` 再取整元）；支付侧 `wallet.max_gift_amount` **不含**余额夹取，余额在 `wallet.promo_points`（分）单独给出，前端按 `min(promo_points, max_gift_amount)` 计算可抵扣上限（`frontend-mobile/src/pages/Payment.jsx`）。
> - **基数差异的唯一来源**：支付侧 `amount` = 订单 `pricing_breakdown.total_amount` + `order.deposit` + 订单**实际收取**的物流费（新单为 0）；报价发生在下单之前，故除「订单实际收取过物流费」外两侧基数逐值相等。
```

- 单位契约不动：`gift_points_max` 仍为元、`max_gift_amount` 仍为分（#2180）。
- §8.11.1 的 `wallet` 行（`:5383`）只陈述支付侧公式与「与 §8.12 同源」，无相等性断言，**保持不变**（见 §9 D3）。
- `docs/en/` 无本节镜像（`git grep -c 'rental/calculate' -- docs/en` = 0），无需英文同步。

### 2.2 B2 新增 `backend/handlers/gift_cap_3419_test.go`（契约用例）

自包含夹具（不复用 `gift_cap_3397_test.go` 的用例函数，两张单的验收合同互不牵连；`seedPointsBatch` 是共享 seed 工具，可直接调用）：

- 夹具参数化：`setupGiftCap3419(t, balanceCents)`，返回 `router / db / userID / instrumentID / orderID / tenantID`。
- 租户 `T` + `merchant_pricing_configs.config = {"tiers":[{"days_max":-1,"discount_percent":0}],"deposit_mode":"custom"}`（`testfixtures.SeedTenantFK` + `SeedPricingTemplateFK`）。
- 乐器 `X`：`base_daily_rate = models.FromYuan(68)`、`deposit = models.FromYuan(20)`（显式 → 覆盖定价）、`stock_status=available`。
- 用户 `U`：`id = iam_sub = U`、`tenant_id=T`、无会员等级（→ level 0 策略）；乐币余额 = 入参（`seedPointsBatch`）。
- 订单 `O`：`pricing_breakdown = {"total_amount":6800}`、`Deposit = models.Cents(2000)`、`ShippingFee = 0`（`testfixtures.SeedOrderParents` 后再 `Create`）。
- 策略：先 `db.Where("1 = 1").Delete(&models.GiftPolicy{})` / `Delete(&models.PointsPolicy{})`，再建 `gift_policies(level 0, pay_ratio=0.3)`（兜底同值，分支确定）。
- 路由：一个 `gin.Engine` 同挂 `POST /api/rental/calculate`（`NewUserRentalHandler().CalculateRental`）与 `POST /api/pay/calculate`（`CalculatePayment`）；上下文 `testutil.MakeOrderingCustomer(U)`。
- 测试库句柄一律 `testfixtures.SetupTestDB(t)` + `testutil.SetDB(t, db)`（禁止自建连接 / 局部 DDL，遵守测试夹具契约）。

用例 `TestGiftCapWholeYuanGranularity3419`：

- 子例 A（非整百基数，余额充足）：余额 `200000` 分；请求报价 `{instrument_id: X, days: 1}` → `total_rent=6800`、`deposit=2000`、`shipping_fee=5000`、`cash_to_pay=8800`；请求支付 `{type:"rent", id: O}` → `amount=8800`。
  - 断言：`quote = 26`、`max_gift_amount = 2640`、`quote × 100 = 2600 = 2640 − 2640 % 100`、严格相等 `0`、粒度相等 `1`、差值 `40 < 100`。
- 子例 B（余额夹取只在报价侧）：余额 `1000` 分 → 报价 `min(1000, 2640) = 1000` → `10` 元；支付 `max_gift_amount` 仍 `2640` 分（`2640 > 1000`）。
- token 一律 `t.Logf("USER3419_TOKEN %s=%v", k, v)`（runner 用 `sed` 提取），断言口径与 §5 合同逐字一致。

### 2.3 B3 新增 `scripts/verify-3419.sh`（证据 runner）

形态照 `scripts/verify-3397.sh`：`r1|r2|r3|selfcheck`；`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3419`、末行 `verify_lib_finish 3419` 对账；`go build`/`go test` 经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只包命令）；测试库 `127.0.0.1:15433` / `tuneloop_test_3419`；产物只写 `docs/evidence/3419/`；只跑 `-run` 定向（禁止全量，P20）。

- `r1`：文档 `grep -F` 断言（逐字如下，`hit=1` 时输出 `Qn=1`）：
  - `Q1_DOC_EXAMPLE_YUAN_26`：`grep -qF '"gift_points_max": 26' docs/spec/api/api.md`
  - `Q1_DOC_GRANULARITY`：`grep -qF '两端口径关系（#3419 修订 #3397）'` 且 `grep -qF 'gift_points_max × 100 <= max_gift_amount < gift_points_max × 100 + 100'`
  - `Q1_DOC_FORBID_EQUALITY_ASSERT`：`grep -qF '作验收断言'` 且 `grep -qF 'gift_points_max × 100 == max_gift_amount'`
  - `Q1_DOC_BALANCE_CLAMP`：`grep -qF '余额夹取位置不同'`
  - `Q1_DOC_BASE_DIFF`：`grep -qF '基数差异的唯一来源'`
  - 负例 `Q1_DOC_OLD_CLAIM_REMOVED`：`! grep -qF '因此两处在「100 分 = 1 元」换算后逐值相等'`
  - 负例 `Q1_DOC_OLD_EXAMPLE_REMOVED`：`! grep -qF '"gift_points_max": 44'`
- `r2`：`go test ./handlers -count=1 -v -run '^TestGiftCapWholeYuanGranularity3419$'` + token 断言。
- `r3`：`go build ./...` + 新用例 + `#3397` 三用例回归（`-run '^TestGiftCap(QuoteMatchesPayment|RatioResolution|ZeroRatio)3397$'`）。

## 3. 语义变更：保持 / 翻转

| # | 既有行为 / 断言 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 文档「两处在 100 分/元换算后逐值相等」（`api.md:6041`） | 只在整百分基数下成立 | **翻转**为整元粒度不等式 + 「禁止断言相等」 | §0 第 2/3 行 |
| F2 | 文档示例 `gift_points_max: 44`（未声明比例） | 仅 `pay_ratio=0.5` 可复现 | **翻转**为 `26` + 示例复现口径行（`pay_ratio=0.3`） | §0 第 3 行 |
| F3 | `gift_cap_3397_test.go` 的 3 个用例断言（`96000` / `128000` / `0`） | 夹具上限均为 100 整数倍，等式在该夹具下**为真** | **保持不动**（不改该文件）：与新语义不冲突（新语义 = 「非整百时不得断言相等」），其文件头注释的泛化措辞由本单 §8.12 文档限定，机器判定由 R2 负例承担 | §0 第 6 行 |
| F4 | 报价/支付两侧的字段单位（元 / 分，#2180） | 本单权威 | **保持不动**（改单位是破坏性变更，需 Owner 另立单） | `## Out of Scope` |
| F5 | handler 计算逻辑（`user_rental.go` / `payment_calculate.go` / `gift_pay_ratio.go`） | 与本单文档目标一致（floor 到元 + 分上限 + 余额夹取） | **保持不动**（零代码改动） | §0 第 4/5 行 |
| F6 | `scripts/verify-2414.sh` r6 的 `grep -q "gift_points_max"` | 只要求字样存在 | **保持**（不删字段） | `scripts/verify-2414.sh:52` |

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 §8.12 精度口径与示例可复现 | `docs/spec/api/api.md` | 文档 §8.12 | 修后文档 | 文档 | 示例 `gift_points_max: 26`；含整元粒度不等式串、禁止相等断言串、余额夹取串、基数差异串；旧句「换算后逐值相等」与 `44` 已消失 | `bash scripts/verify-3419.sh r1` |
| R2 非整百基数契约用例（含余额夹取子例） | `backend/handlers/gift_cap_3419_test.go` | `POST /api/rental/calculate` + `POST /api/pay/calculate` | 夹具：租金 6800 分、押金 2000 分、预计物流费 5000 分、`pay_ratio=0.3`、1 天；子例 A 余额 200000 分、子例 B 余额 1000 分 | Go httptest + 测试库 | A：报价 26 元、支付 2640 分、`26 × 100 = 2600`、严格相等 0、差值 40；B：报价 10 元、支付仍 2640 分 | `bash scripts/verify-3419.sh r2` |
| R3 编译 + 定向契约与 #3397 回归 | `backend/handlers/gift_cap_3419_test.go`（本单）/ `#3397` 三用例只读回归（不改该文件） | `go build ./...`；`go test ./handlers -run ...` | 修后工作树（Go 工具链 + 测试库） | Go | `go build ./...` exit 0；`TestGiftCapWholeYuanGranularity3419` exit 0；`#3397` 三用例 exit 0（断言未翻转） | `bash scripts/verify-3419.sh r3` |
| R4 pre-ready 门禁（静态 + 证据 + 门径） | `docs/evidence/3419/pre-ready-3419.json` | `pre-ready-check.sh 3419` | 修后 HEAD、干净树、已 push `origin/issue-3419` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`；P12/P13/P14/P17/P20/P21 PASS；全量由 Gate Scope 承担（D6） | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3419 --summary-file docs/evidence/3419/work-summary.md --changed-files docs/evidence/3419/changed-files.txt --evidence-file docs/evidence/3419/evidence.json --report docs/evidence/3419/pre-ready-3419.json` |

## 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3419.sh r1` | `docs/evidence/3419/R1-docs-granularity.txt` | exit 0；首行 provenance；含 `Q1_DOC_EXAMPLE_YUAN_26=1`、`Q1_DOC_GRANULARITY=1`、`Q1_DOC_FORBID_EQUALITY_ASSERT=1`、`Q1_DOC_BALANCE_CLAMP=1`、`Q1_DOC_BASE_DIFF=1`、`Q1_DOC_OLD_CLAIM_REMOVED=1`、`Q1_DOC_OLD_EXAMPLE_REMOVED=1`、`Q1_OK=1`；末行 `RESULT: PASS` | 8 个 token 全为期望值 | 文档仍写「换算后逐值相等」（`Q1_DOC_OLD_CLAIM_REMOVED` 取 0）或示例仍为 44（`Q1_DOC_OLD_EXAMPLE_REMOVED` 取 0）或缺任一口径串 → 失败 | dev |
| R2 | `bash scripts/verify-3419.sh r2` | `docs/evidence/3419/R2-whole-yuan-test.txt` | exit 0；首行 provenance；含 `Q2_TEST_EXIT=0`、`Q2_TOTAL_RENT_CENTS=6800`、`Q2_DEPOSIT_CENTS=2000`、`Q2_SHIPPING_FEE_CENTS=5000`、`Q2_CASH_TO_PAY_CENTS=8800`、`Q2_PAY_AMOUNT_CENTS=8800`、`Q2_QUOTE_CAP_YUAN=26`、`Q2_PAY_MAX_GIFT_CENTS=2640`、`Q2_QUOTE_TIMES100_CENTS=2600`、`Q2_STRICT_EQUAL=0`、`Q2_GRANULAR_EQUAL=1`、`Q2_DIFF_CENTS=40`、`Q2_BALANCE_CENTS=1000`、`Q2_BALANCE_QUOTE_YUAN=10`、`Q2_BALANCE_PAY_CENTS=2640`、`Q2_PAY_IGNORES_BALANCE=1`、`Q2_OK=1`；末行 `RESULT: PASS` | 17 个 token 全为期望值 | 严格相等成立（`Q2_STRICT_EQUAL` 取 1）或报价未按整元向下取整（`Q2_QUOTE_CAP_YUAN` 非 26）或子例 B 支付侧被余额夹取（`Q2_PAY_IGNORES_BALANCE` 取 0）→ 失败 | dev |
| R3 | `bash scripts/verify-3419.sh r3` | `docs/evidence/3419/R3-build-regression.txt` | exit 0；首行 provenance；含 `Q3_BUILD_EXIT=0`、`Q3_NEW_TEST_EXIT=0`、`Q3_REGRESSION_3397_EXIT=0`、`Q3_OK=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | `go build ./...` 非 0、新用例失败、或 `#3397` 三用例失败（断言被误翻转）→ 失败 | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3419 --summary-file docs/evidence/3419/work-summary.md --changed-files docs/evidence/3419/changed-files.txt --evidence-file docs/evidence/3419/evidence.json --report docs/evidence/3419/pre-ready-3419.json` | `docs/evidence/3419/pre-ready-3419.json` | assert_type: prose — 人工判定行：`jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17/P20/P21 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P17 计划来源不一致、P20 全量痕迹）→ 失败 | dev |

## 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 修后 `docs/spec/api/api.md` §8.12（示例 26 + 四行口径） | `bash scripts/verify-3419.sh r1`（`grep -F` 字面量断言） | `docs/evidence/3419/R1-docs-granularity.txt` |
| R2 | 租户 T + 定价 `{"tiers":[{"days_max":-1,"discount_percent":0}],"deposit_mode":"custom"}`；乐器 X：`base_daily_rate=6800` 分、`deposit=2000` 分；用户 U（无会员等级，子例 A 余额 200000 分 / 子例 B 余额 1000 分）；`gift_policies(level 0, pay_ratio=0.3)`；订单 O：`pricing_breakdown.total_amount=6800`、`Deposit=2000`、`ShippingFee=0`；请求 `{instrument_id:X, days:1}` 与 `{type:"rent", id:O}` | `POST /api/rental/calculate` + `POST /api/pay/calculate`（httptest 挂真实 handler） | `docs/evidence/3419/R2-whole-yuan-test.txt` |
| R3 | 修后 `backend` 全包 + `handlers` 定向用例（本单 + `#3397`） | `go build ./...` + `go test ./handlers -run '^TestGiftCapWholeYuanGranularity3419$'` + `-run '^TestGiftCap(QuoteMatchesPayment|RatioResolution|ZeroRatio)3397$'` | `docs/evidence/3419/R3-build-regression.txt` |
| R4 | 修后 HEAD（干净树、已 push `origin/issue-3419`） | `pre-ready-check.sh 3419` | `docs/evidence/3419/pre-ready-3419.json` |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）；证据必须在 fix commit **之后**生成。
- **自检结论**：每份文本产物末行 `RESULT: PASS`（`verify_lib_finish` 对账产出），且 `<Qn>_OK=1` 存在。
- **R1**：文档同时含「整元粒度不等式」「禁止相等断言」「余额夹取位置」「基数差异来源」四个口径，且旧句 `因此两处在「100 分 = 1 元」换算后逐值相等` 与示例 `"gift_points_max": 44` 均消失（两条负例）。
- **R2**：子例 A 报价 `26` 元 = `floor(2640/100)`，支付 `2640` 分，`26 × 100 = 2600`，差 `40 < 100`，严格相等 `0`（负例：相等为 1 判红）；子例 B 余额 `1000` 分 → 报价 `10` 元、支付 `2640` 分（负例：支付侧被夹取判红）。
- **R3**：`go build ./...` exit 0；新用例 exit 0；`#3397` 三用例 exit 0（证明未翻转既有断言）。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红（本单只跑 `-run` 定向 + `go build`，不跑全量）。

## 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3419/R1-docs-granularity.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3419/R2-whole-yuan-test.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3419/R3-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3419/pre-ready-3419.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3419/evidence.json`：`schema_version=1`、`issue=3419`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致，且每行带 `exit=0`、`pass=true`。
- 自由产物（非合同产物）：`docs/evidence/3419/plan.md`、`docs/evidence/3419/work-summary.md`、`docs/evidence/3419/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | doc | `docs/spec/api/api.md` §8.12 字面量断言（示例值 + 四行口径 + 两条负例） |
| R2 | integration | 报价 + 支付页端点串联：非整百基数下整元粒度相等、严格相等判红；余额夹取只在一侧 |
| R3 | unit+build | `go build ./...` + 本单定向用例 + `#3397` 三用例回归 |
| R4 | gate | pre-ready 门禁 JSON（人工判定，`assert_type: prose`） |

## 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| **D1** | **收口方向取正文 `proposed_acceptance` 第 1 条的 A 方案**：保持返回单位不动（报价元 / 支付分，#2180），把等价性写成可判定的整元粒度不等式；**不**改成统一返回分（那是破坏性契约变更，需 Owner 走 `needs-owner` 另立单） | 正文给了两条互斥选项，单位统一的破坏面覆盖前端支付页与小程序；本单是 follow-up 精度缺口，最小可逆面是文档措辞 + 负例断言。`historical_baseline` = 「换算后逐值相等」；`target_semantics` = 「整元粒度一致，差值 < 1 元」 | Architect |
| **D2** | 示例采用**兜底比例 `pay_ratio=0.3`** 并把 `gift_points_max` 改为 `26`（而非「显式标注 0.5」）：`0.3` 是代码兜底值（`gift_pay_ratio.go:11`），与「顾客默认看到什么」一致；`0.5` 会让读者以为是常态 | 正文给了两选一，取更接近真实默认的一侧 | Architect |
| **D3** | §8.11.1 `wallet` 行**不改**：它只陈述支付侧公式与「比例与 §8.12 同源」，无相等性断言，无缺陷 | 不制造无谓 diff；其正确性由 R3 回归与 §8.12 交叉引用保证 | Architect |
| **D4** | `gift_cap_3397_test.go` **不改**（保持其 3 个用例与注释）：其夹具上限均为 100 整数倍，等式为真；本单不翻转任何既有断言，只新增负例。若改为「断言不等式」反而弱化 `#3397` 已冻结的合同断言 | AGENTS §语义变更：只翻转与新语义**相反**的断言；此处相反的是**文档泛化声明**（已由 R1 负例覆盖），不是测试断言 | Architect |
| **D5** | 不改任何 handler 代码（`user_rental.go` / `payment_calculate.go` / `gift_pay_ratio.go`）：实现与目标口径一致，缺陷在文档与验收断言 | §0 第 2/4/5 行；零代码改动把回归面压到最小 | Architect |
| **D6** | 全量 `go test ./...` 交给 develop 波次（`Gate Scope: local` + `Gate-Board: #2450`，已核验 OPEN + `type:batch`）；本单 gate 只跑 `go build ./...` + `-run` 定向 | #170 / #2651 吞吐规则 | Architect |
| **D7** | 前端零改动：`Payment.jsx` 的 `Math.min` 仅作为文档事实的只读依据，不写进任何验收行 | 顾客可见面已一致（正文 evidence），本缺口是契约字段与文档口径 | Architect |
| **D8** | `WARN:CHECK_UNKNOWN_TAG followup:acceptance` 记录在 §0（非标签库成员，不映射检查模块）；`WARN:CHECK_CAP` 丢弃模块按 `SKIP:CHECK_NOT_SELECTED` 内联执行，不打开未选中模块 | analyze 检查模块选择协议 | Architect |
| **D9** | 新 runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish`；**不得**加入 `scripts/tests/verify-runners-allowlist.txt`（该表只减不增） | #3046 | dev |

## 10. Out of Scope

- **字段单位统一（报价改分）**：破坏性契约变更，涉及前端支付页与小程序展示、`#2180` 单位手册，需 Owner 决策，另立 Issue（不属本单 `proposed_acceptance` 的 A 方案）。
- **handler 计算逻辑**：`user_rental.go` / `payment_calculate.go` / `gift_pay_ratio.go` 零改动（D5）。
- **`docs/spec/api/api.md` §8.11.1**：无缺陷，不改（D3）。
- **`backend/handlers/gift_cap_3397_test.go`**：属 `#3397` 的冻结验收资产，本单只读（D4）。
- **前端代码与 UI**：`frontend-mobile/src/pages/Payment.jsx`、`frontend-pc` 零改动；无 weapp 构建行、无 UI 证据行。
- **`users` 自查询 `IdentityCtx`（#2621 同族）**：`CalculateRental` 的 `localUser` 用调用方 `db` 查询，staff 上下文可能查不到自身行 → 上限为 0；该 hole 同时影响会员折扣，属 #2621 家族，另立 Issue。
- **`/api/pay/prepay` 的 `gift_used` 上限校验**：现状只落 `raw_response`，不比对上限；属支付风控口径，另立 Issue。
- **促销/优惠码与上限的组合语义**：夹具无 `promo_plan_details`，不写组合期望值。
- **真实浏览器/真机验收**：无前端改动，不在本单合同内。

## 11. Dependencies

- none

## 12. Core Update

**[Core Update Required]** — `docs/spec/api/api.md` 是 `AGENTS.md` 定义的核心文档。

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §8.12 示例 `gift_points_max: 44`（对应未声明的 `pay_ratio=0.5`，与代码兜底 `0.3` 及「示例按默认值可复现」约定冲突）；同一段 `:6041` 写「`POST /api/pay/calculate` … 因此两处在「100 分 = 1 元」换算后逐值相等」，与同段的 `floor(上限分/100)` 取整元规则自相矛盾，且忽略报价侧独有的余额 `min` 与「支付侧基数含订单实收物流费」两个差异 | (a) 示例 `gift_points_max` 改为 `26`；(b) 示例后新增「示例复现口径（#3419）」行（`8800 × 0.3 = 2640` 分 → `26` 元；`shipping_fee=5000` 不进基数）；(c) 用「本单实收」「两端口径关系（#3419 修订 #3397）」四行替换 `:6041`：写明整元粒度不等式 `gift_points_max × 100 <= max_gift_amount < gift_points_max × 100 + 100`、严格相等的充要条件（上限分为 100 整数倍）、**禁止**以 `gift_points_max × 100 == max_gift_amount` 作断言、余额夹取只在报价侧、支付侧基数含订单实际收取物流费 | 同一业务数值的等价性表述必须可判定：保留「逐值相等」会让下一轮实现/测试照文档写 `assert quote*100 == pay_cents`，在非整百基数下必然判红（`8800 × 0.3 = 2640` 分 vs 报价 `2600` 分）。文档不写清「差值恒 < 1 元」与两个破例（余额夹取、旧单物流费）就会持续漂移。`docs/en/` 无本节镜像（`git grep -c 'rental/calculate' -- docs/en` = 0），无需英文同步 |

### Workload

- Size: M
- Basis: 3 个文件（1 个核心文档 + 1 个新测试文件 + 1 个证据 runner）+ 4 条证据行；无 migration、无端点变更、无前端改动、无新增依赖
- Confidence: high（`go test` 依赖外部测试库，runner 已固定一次性库名；夹具与 #3397 同源且已实测过同类路径）

### Files（变更文件清单）

- `docs/spec/api/api.md`
- `backend/handlers/gift_cap_3419_test.go`
- `scripts/verify-3419.sh`
- `docs/evidence/3419/plan.md`
- `docs/evidence/3419/evidence.json`
- `docs/evidence/3419/work-summary.md`
- `docs/evidence/3419/changed-files.txt`
- `docs/evidence/3419/R1-docs-granularity.txt`
- `docs/evidence/3419/R2-whole-yuan-test.txt`
- `docs/evidence/3419/R3-build-regression.txt`
- `docs/evidence/3419/pre-ready-3419.json`

### Gate Scope

Gate Scope: local
Gate-Board: #2450

## Endpoints（来源：`bash scripts/api-endpoint-check.sh --extract`）

| 端点 | 用途 | 本单操作 |
|---|---|---|
| `POST /api/rental/calculate` | 租金报价（§8.12） | 不改代码；新用例断言 `gift_points_max = 26` 元（非整百基数向下取整） |
| `POST /api/pay/calculate` | 支付计算（§8.11.1） | 不改代码；新用例断言 `max_gift_amount = 2640` 分且不夹余额 |

*Model: DeepSeek V4.1 Flash 1017 (deepseek/deepseek-flash)*

