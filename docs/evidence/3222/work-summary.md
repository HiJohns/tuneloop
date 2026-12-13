## Work Summary

### Build & Gate

- evidence: `docs/evidence/3222/evidence.json`
- build: 1.0.c88cecddcad4
- commit: c88cecddcad483aa93b8dd8f91a9bd919c628492
- dirty: false
- plan_sha256: ee80a762ab24ed9ad8206e04c40c71d2f38673310b74b704d85c7b08af3a3c76
- gate: PASS (`docs/evidence/3222/pre-ready-3222.json`, rerun after the round-1 fixes)
- evidence rows: 6/6 PASS

### Round 1 audit fixes（`/fixreview`）

审计报告：「Round 1 Audit — REJECTED」（#3222 第 3 条评论，2026-12-13T10:22:44Z @HiJohns audit）。三条 finding 逐条收口：

| 审计项 | 矩阵行 | 修复 | 修复后证据 |
|---|---|---|---|
| Bug 1（Medium）`docs/spec/ui/ui.md` §3.32 仍写「`discount_percent` 恒 0，语义修正另立 Issue」——两个事实均已失效（本单就是那次修正） | R4（文档同步，Acceptance Freeze 下按缺陷修复，不新增合同行） | 该单元格改为「#3222 已将该字段语义修正为「该段实际生效折扣」，与 `effective_rate` 逐值同源，不再恒为 0；确认框展示仍以 `effective_rate` × `days_in_tier` → `subtotal` 为准」 | `grep -nF '当前实现该字段恒 0' docs/spec/ui/ui.md` → 无命中（GONE_OK）；`scripts/verify-3204.sh r8` 的四条 grep 逐条复核仍在场：`POST /api/rental/calculate`=2、`禁止`=45 且 `日租 × 天数`=1、`合计 = total_rent + deposit`=1、`价格计算失败，请重试`=1/`不得`=75/`回落`=9 |
| Bug 2（Medium）`CalculatePricing` 未 clamp `discount_percent`：负值被原样透传（`DiscountPercent=-10`）而下游 `ComputeTierSegments` 仍按负折扣加价（因子大于 1，实收为基准确 1.1 倍）；`>100` 产生负费率 | R1 / R5 | `backend/services/pricing.go`：取到 `discount` 后先 clamp 到 `0-100`（与 `MaxTierDiscountPercent` 同区间），再派生 `rate` 与 `DiscountPercent`，两者恒同源；`backend/services/pricing_tier_discount_3222_test.go` 增非 token 断言（负值 → `0`/基准价；`>100` → `100`/`0` 费率） | 红绿见下；`Q5_UNIT_EXIT=0`、`Q5_TIER_MISSING_DISCOUNT=0`（`docs/evidence/3222/R5-build-unit.txt`） |
| Bug 3（Low）`scripts/verify-2414.sh` r6 用 `grep -q "cash_to_pay == total_rent + deposit"`，而旧不变量 `… + shipping_fee` 也包含该子串 → 文档回退不会判红 | R6（门禁自检脚本） | 改为 `grep -qF` **且** `! grep -qF 'cash_to_pay == total_rent + deposit + shipping_fee'`，与 `scripts/verify-3222.sh r4` 同形态 | 红绿见下 |

### 红绿实证（修复类必填）

**Bug 2 — 计费反向（本单 diff 引入的可观察行为变化）**

```
# RED: pricing.go = 修复前（HEAD），test = 新断言
$ go test ./services -count=1 -run '^TestCalculatePricingCarriesTierDiscount3222$'
    Error: Not equal: expected: 0   actual: -10   Messages: negative configured discount must be clamped to 0, never surfaced as-is
    Error: Not equal: expected: 100 actual: 150   Messages: discount above 100 clamps to 100
    Error: Max difference between 0 and -50 allowed is 1e-09, but difference was 50
FAIL	 tuneloop-backend/services	0.018s

# GREEN: pricing.go = 修复后
$ go test ./services -count=1 -run '^TestCalculatePricingCarriesTierDiscount3222$'
    USER3222_TOKEN Q5_TIER_DISCOUNT_CARRIED=3
    USER3222_TOKEN Q5_TIER_MISSING_DISCOUNT=0
    USER3222_TOKEN Q5_OK=1
--- PASS: TestCalculatePricingCarriesTierDiscount3222 (0.00s)
```

下游加价链路重放（`ComputeTierSegments`，临时用例，采集后已删除；base 100 元/天 × 30 天 = 3000 元）：

```
REPLAY discount_percent=-10 -> segment_factor=1.10 total_rent=3300 (base*30=3000)   ← 修复前的危险输入
REPLAY discount_percent=30  -> segment_factor=0.70 total_rent=2100 (base*30=3000)
```

修复后 `CalculatePricing` 不再产出负的 `DiscountPercent`，这条加价路径在报价侧不可达（负值被 clamp 为 0 → 因子 1.0 → 3000 元）。

**Bug 3 — 断言弱化（旧口径回退必须判红）**

```
# RED: 把 api.md 的不变量回退为旧口径 `cash_to_pay == total_rent + deposit + shipping_fee`
$ bash scripts/verify-2414.sh r6
DOC_MISSING: §8.12 units/invariants
R6_RED_EXIT=1

# GREEN: 还原为 `cash_to_pay == total_rent + deposit`
$ bash scripts/verify-2414.sh r6
DOC_OK: §8.12 units and invariants present
R6_GREEN_EXIT=0
```

（`docs/evidence/2414/R6-doc.txt` 按计划不重跑，已还原为原产物；上为 `tmp/` 临时注入演示。）

### Auditor 原命令复跑

| 命令 | 修复前 | 修复后 |
|---|---|---|
| `bash scripts/verify-3222.sh r1` | PASS（旧产物） | PASS，`Q1_TEST_EXIT=0`、`Q1_T2_DISCOUNT_PERCENT=30`（新 provenance `commit=c88cecdd… dirty=false`） |
| `bash scripts/verify-3222.sh r2` | PASS | PASS，`Q2_CASH_TO_PAY=355000`、`Q2_CASH_EQUALS_CHARGE=1` |
| `bash scripts/verify-3222.sh r3` | PASS | PASS，`Q3_BAD_*_HTTP=400`/`CODE=40002`、`Q3_BAD_PARAM_SILENT_EMPTY=0` |
| `bash scripts/verify-3222.sh r4` | PASS | PASS，五个 `Q4_DOC_*` = 1 |
| `bash scripts/verify-3222.sh r5` | PASS | PASS，`Q5_BUILD_EXIT=0`/`Q5_UNIT_EXIT=0`（含新 clamp 断言） |
| `bash scripts/verify-2414.sh r6` | 旧断言论红能力缺失 | 旧口径注入 → `DOC_MISSING`/exit 1；正常文档 → `DOC_OK`/exit 0 |
| `go build ./...` | 0 | 0 |
| `go test ./handlers -run '^(TestRentalQuoteDiscountPercent3222|TestRentalQuoteCashToPay3222|TestUserInstrumentsParamValidation3222|TestCalculateRentalDeposit.*2414|TestUserInstruments.*3204.*|TestRentalCalculate.*2414.*)$'` | ok 6.4s | ok 6.4s |
| `go test ./... -run '^$'`（编译冒烟） | 0 | 0（`ok` 12 包） |

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3222/R1-quote-discount.txt |
| R2 | PASS | docs/evidence/3222/R2-cash-to-pay.txt |
| R3 | PASS | docs/evidence/3222/R3-list-param-validation.txt |
| R4 | PASS | docs/evidence/3222/R4-docs-api.txt |
| R5 | PASS | docs/evidence/3222/R5-build-unit.txt |
| R6 | PASS | docs/evidence/3222/pre-ready-3222.json |

### G0 Golden Acceptance

- R1: PASS; negative: discount_percent 仍恒 0（Q1_T2_DISCOUNT_PERCENT ≠ 30 或 Q1_ZERO_DISCOUNT_WITH_DISCOUNTED_RATE ≠ 0）→ 失败; observed: not_triggered（产物内直接计算负例计数）：Q1_ZERO_DISCOUNT_WITH_DISCOUNTED_RATE=0，即不存在「discount_percent=0 而 effective_rate<base」的段；若回退为旧行为（DiscountPercent 恒置 0）该计数 >0 且 Q1_T2_DISCOUNT_PERCENT≠30，行判红。Round 1 追加：越界配置（负值 / >100）由 clamp 收口，`DiscountPercent` 与 `DailyRate` 恒同源
- R2: PASS; negative: cash_to_pay 仍含 50 元物流费（Q2_CASH_TO_PAY ≠ 355000 或 Q2_CASH_INCLUDES_SHIPPING ≠ 0）或与下单 amount 不等（Q2_CASH_EQUALS_CHARGE ≠ 1）→ 失败; observed: not_triggered（产物内负例计数）：Q2_CASH_INCLUDES_SHIPPING=0 且 Q2_CASH_EQUALS_CHARGE=1；若 cash_to_pay 仍加物流费则为 360000（≠355000）且 Q2_CASH_INCLUDES_SHIPPING=1；下单金额与报价不等则 Q2_CASH_EQUALS_CHARGE=0
- R3: PASS; negative: 非法 UUID 仍 200 + 空列表（Q3_BAD_PARAM_SILENT_EMPTY ≠ 0）或合法值不过滤（Q3_VALID_CATEGORY_TOTAL ≠ 2）→ 失败; observed: not_triggered（产物内负例计数）：Q3_BAD_PARAM_SILENT_EMPTY=0；若非法 UUID 仍退化为 200+空列表，该计数 >0 且 Q3_BAD_*_HTTP=200（旧行为），合法值过滤失效则 Q3_VALID_*_TOTAL≠2
- R4: PASS; negative: 文档仍写旧不变量或仍缺 category_id/site_id 错误行（任一 Q4_DOC_* = 0）→ 失败; observed: not_triggered（文档 grep 计数）：五个 Q4_DOC_* 全为 1；若 api.md 仍写旧不变量 cash_to_pay == total_rent + deposit + shipping_fee 或缺少 category_id/site_id 错误行，对应 Q4_DOC_* 变 0 判红。Round 1 追加：ui.md §3.32 的「恒 0 / 另立 Issue」旧表述已删除（`grep -F '当前实现该字段恒 0'` 无命中）
- R5: PASS; negative: TierPrice 未携带折扣（Q5_TIER_MISSING_DISCOUNT ≠ 0）或 go build ./... 非 0 → 失败; observed: not_triggered（产物内负例计数）：Q5_TIER_MISSING_DISCOUNT=0，即三档均携带与 DailyRate 同源的 DiscountPercent；若 TierPrice 未透传折扣则该计数 =3 且 Q5_UNIT_EXIT≠0；go build ./... 失败则 Q5_BUILD_EXIT≠0。Round 1 追加：同用例断言负值 discount → 0/基准价、>100 → 100/0 费率
- R6: PASS; negative: 任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P17 计划来源不一致、P20 全量痕迹）→ 失败; observed: not_triggered：gate 报告 summary.result=PASS、summary.fail=0；若 P12 缺行、P13 未 push、P14 provenance 失配、P17 计划来源不一致或 P20 命中本地全量痕迹，任一 P 为 FAIL 即判红

### Matrix n/n

- R1 档位折扣百分比真实化（不双重折扣） — PASS (docs/evidence/3222/R1-quote-discount.txt)
- R2 cash_to_pay = 本单实收（不含物流费） — PASS (docs/evidence/3222/R2-cash-to-pay.txt)
- R3 列表 UUID 参数 fail-closed — PASS (docs/evidence/3222/R3-list-param-validation.txt)
- R4 API 文档同步（§6.0 错误码 + §8.12 字段/不变量） — PASS (docs/evidence/3222/R4-docs-api.txt)
- R5 档位折扣透传单测 + 编译 — PASS (docs/evidence/3222/R5-build-unit.txt)
- R6 pre-ready 门禁（静态 + 证据 + 门径） — PASS (docs/evidence/3222/pre-ready-3222.json)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.c88cecddcad4
- commit: c88cecddcad483aa93b8dd8f91a9bd919c628492
- dirty: false
- plan_sha256: ee80a762ab24ed9ad8206e04c40c71d2f38673310b74b704d85c7b08af3a3c76
- artifacts: R1–R5 首行 `# build=1.0.c88cecddcad4 # commit=c88cecddcad483aa93b8dd8f91a9bd919c628492 # dirty=false`（逐份一致）

### 契约三向核对

| 方向 | 核对内容 | 结论 |
|------|----------|------|
| Plan/API ↔ docs | `docs/spec/api/api.md` §8.12 不变量改为 `cash_to_pay == total_rent + deposit`，新增 tiers[].discount_percent 语义行与「物流费仅披露不计入」，§6.0 补 `category_id`/`site_id` 两行非法 UUID 错误（400 + 40002）；与计划 §12 Core Update 逐字一致 | 一致（R4 的五个 `Q4_DOC_*` 全为 1） |
| docs ↔ handler | `backend/handlers/user_rental.go` 的 cashToPayCents = totalRentCents + depositCents 与 §8.12 新不变量一致；parseUUIDQueryParam 的 400 + 40002 与 §6.0 错误码表一致；`shipping_fee` 仍以「分」返回但不进应付；`backend/services/pricing.go` 的 clamp 保证 tiers[].discount_percent 与 `effective_rate` 同源 | 一致（R2 `Q2_CASH_*`、R3 `Q3_BAD_*`、R5 clamp 断言） |
| handler ↔ 前端 | 前端零改动（D7）：`git grep -n rental/calculate -- frontend-pc frontend-mobile` 只有 `frontend-pc/src/pages/InstrumentDetailUser.jsx` 一处调用点（第 38 行），`cash_to_pay` 无前端消费方，PC 合计仍按 `total_rent + deposit` 展示；`docs/spec/ui/ui.md` §3.32 仅措辞修正，展示口径（`effective_rate` × `days_in_tier`）不变 | 契约不变（零前端 diff） |

### 根因分类

- [x] 执行（三条 finding 均为实现/证据层缺陷，非计划/输入/工具缺口）
- 计划缺口：无（未改 Verification Matrix / Evidence Contract / `### Files`；`docs/spec/ui/ui.md` 与 `scripts/verify-2414.sh` 的改动由审计 Round 1 Bug 1/Bug 3 直接指定，`scripts/verify-2414.sh` 本就在计划 Files 内，`docs/spec/ui/ui.md` 以 `--allow-file` 声明并在本文件与 gate 命令中记录来源）

### 暂存待办（非部署侧，收口轮落盘）

审计「暂存待办」中的 D5 / F6 本轮按审计指示**不建单**（避免每轮拒绝产生重复条目），收口轮以 `scripts/escalation_router.sh --cause acceptance_gap` 落盘后补入本节：

- **D5**：`ListInstruments` 的 `Count`/`Find` 丢弃 DB error（`backend/handlers/user_rental.go` 内 `Count`/`Find` 调用点），DB 故障时仍 `200 + 空列表` → 拟另立「列表查询错误处理统一」单
- **F6**：`gift_points_max` 基数仍含 `shipping_fee`（`backend/handlers/user_rental.go`（第 1848-1856 行）），与结算侧 cap 基数（不含押金/物流）不同口径 → 拟另立「赠点上限基数对齐」单
- **D8**：促销/优惠码组合语义未进测试期望值（计划显式声明只写文档语义），非缺陷，无需建单

### 范围声明

仅修复审计 Round 1 的三条 finding（Bug 1/2/3）及其证据重生成；未引入新功能，未改验收口径，未新增矩阵行/合同行。

### Conclusion

- 三条 finding 全部收口：ui.md §3.32 措辞与新语义一致（Bug 1）；档位折扣越界输入被 clamp，`discount_percent` 与 `effective_rate` 在所有输入下同源、不再出现「负折扣加价 / >100 负费率」（Bug 2，含红绿）；`verify-2414.sh r6` 旧口径回退可判红（Bug 3，含红绿）。R1–R5 与 gate 全 PASS。

*Model: DeepSeek V4.1 Flash 1017 (deepseek/deepseek-flash)*
