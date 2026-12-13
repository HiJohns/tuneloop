## Work Summary

### Build & Gate

- evidence: `docs/evidence/3222/evidence.json`
- build: 1.0.f3defcde10a3
- commit: f3defcde10a309504c8f5d329e2704550a28963b
- dirty: false
- gate: PASS (pre-ready-3222.json @ 20261213-100913)
- evidence rows: 6/6 PASS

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

- R1: PASS; negative: discount_percent 仍恒 0（Q1_T2_DISCOUNT_PERCENT ≠ 30 或 Q1_ZERO_DISCOUNT_WITH_DISCOUNTED_RATE ≠ 0）→ 失败; observed: not_triggered（产物内直接计算负例计数）：Q1_ZERO_DISCOUNT_WITH_DISCOUNTED_RATE=0，即不存在「discount_percent=0 而 effective_rate<base」的段；若回退为旧行为（DiscountPercent 恒置 0）该计数 >0 且 Q1_T2_DISCOUNT_PERCENT≠30，行判红
- R2: PASS; negative: cash_to_pay 仍含 50 元物流费（Q2_CASH_TO_PAY ≠ 355000 或 Q2_CASH_INCLUDES_SHIPPING ≠ 0）或与下单 amount 不等（Q2_CASH_EQUALS_CHARGE ≠ 1）→ 失败; observed: not_triggered（产物内负例计数）：Q2_CASH_INCLUDES_SHIPPING=0 且 Q2_CASH_EQUALS_CHARGE=1；若 cash_to_pay 仍加物流费则为 360000（≠355000）且 Q2_CASH_INCLUDES_SHIPPING=1；下单金额与报价不等则 Q2_CASH_EQUALS_CHARGE=0
- R3: PASS; negative: 非法 UUID 仍 200 + 空列表（Q3_BAD_PARAM_SILENT_EMPTY ≠ 0）或合法值不过滤（Q3_VALID_CATEGORY_TOTAL ≠ 2）→ 失败; observed: not_triggered（产物内负例计数）：Q3_BAD_PARAM_SILENT_EMPTY=0；若非法 UUID 仍退化为 200+空列表，该计数 >0 且 Q3_BAD_*_HTTP=200（旧行为），合法值过滤失效则 Q3_VALID_*_TOTAL≠2
- R4: PASS; negative: 文档仍写旧不变量或仍缺 category_id/site_id 错误行（任一 Q4_DOC_* = 0）→ 失败; observed: not_triggered（文档 grep 计数）：五个 Q4_DOC_* 全为 1；若 api.md 仍写旧不变量 cash_to_pay == total_rent + deposit + shipping_fee 或缺少 category_id/site_id 错误行，对应 Q4_DOC_* 变 0 判红
- R5: PASS; negative: TierPrice 未携带折扣（Q5_TIER_MISSING_DISCOUNT ≠ 0）或 go build ./... 非 0 → 失败; observed: not_triggered（产物内负例计数）：Q5_TIER_MISSING_DISCOUNT=0，即三档均携带与 DailyRate 同源的 DiscountPercent；若 TierPrice 未透传折扣则该计数 =3 且 Q5_UNIT_EXIT≠0；go build ./... 失败则 Q5_BUILD_EXIT≠0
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

- build: 1.0.f3defcde10a3
- commit: f3defcde10a309504c8f5d329e2704550a28963b
- dirty: false
- plan_sha256: ee80a762ab24ed9ad8206e04c40c71d2f38673310b74b704d85c7b08af3a3c76
- head: ef239c78415fe9220c8910867fc0536f7de33d88

### 契约三向核对

| 方向 | 核对内容 | 结论 |
|------|----------|------|
| Plan/API ↔ docs | `docs/spec/api/api.md` §8.12 不变量改为 `cash_to_pay == total_rent + deposit`，新增 tiers[].discount_percent 语义行与「物流费仅披露不计入」，§6.0 补 `category_id`/`site_id` 两行非法 UUID 错误（400 + 40002）；与计划 §12 Core Update 逐字一致 | 一致（R4 的五个 `Q4_DOC_*` 全为 1） |
| docs ↔ handler | `backend/handlers/user_rental.go` 的 cashToPayCents = totalRentCents + depositCents 与 §8.12 新不变量一致；parseUUIDQueryParam 的 400 + 40002 与 §6.0 错误码表一致；`shipping_fee` 仍以「分」返回但不进应付 | 一致（R2 `Q2_CASH_*`、R3 `Q3_BAD_*`） |
| handler ↔ 前端 | 前端零改动（D7）：git grep -n rental/calculate -- frontend-pc frontend-mobile 只有 `frontend-pc/src/pages/InstrumentDetailUser.jsx` 一处调用点（第 38 行），`cash_to_pay` 无前端消费方，PC 合计仍按 `total_rent + deposit` 展示 | 契约不变（零前端 diff） |

### Conclusion

- 三条 finding 全部收口：tiers[].discount_percent 与 effective_rate 同源（不再恒 0）、cash_to_pay = 下单实收（不含物流费）、`category_id`/`site_id` 非法 UUID 400 + 40002 fail-closed；R1–R5 与 gate 全 PASS。
- 语义翻转按 AGENTS §语义变更执行：`rental_calculate_2414_test`、`user_instruments_3204_test`、`scripts/verify-2414.sh` r6、`docs/spec/api/api.md` 的 cash 不变量同批翻转（D4），负例由 R2 的 `Q2_CASH_INCLUDES_SHIPPING=0` 承担。
- 风险：gift_points_max 仍以含物流费为基数（F6）、促销/优惠码组合未进测试期望（D8）、Count/Find 的 DB 错误仍被丢弃（D5）——三项均按 Out of Scope 另立 Issue。
- 未决/边界：全量 `go test ./...` 由 `Gate Scope: local` + Gate-Board #2450 承担；本单只跑 `go build ./...` + 定向用例。证据在合并 `origin/develop`（`5b27cb7`）后的树上重跑，provenance 指向 fix commit `f3defcde1`。
