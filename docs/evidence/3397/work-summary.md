## Work Summary

### Build & Gate

- evidence: `docs/evidence/3397/evidence.json`
- build: 1.0.4d7cd843af61
- commit: 4d7cd843af6102e9afa1107ca91c7a9ab445b7cb
- dirty: false
- gate: PASS (pre-ready-3397.json @ 20261213-191050)
- evidence rows: 6/6 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3397/R1-quote-vs-payment.txt |
| R2 | PASS | docs/evidence/3397/R2-ratio-resolution.txt |
| R3 | PASS | docs/evidence/3397/R3-zero-ratio.txt |
| R4 | PASS | docs/evidence/3397/R4-docs-api.txt |
| R5 | PASS | docs/evidence/3397/R5-build-unit.txt |
| R6 | PASS | docs/evidence/3397/pre-ready-3397.json |

### G0 Golden Acceptance

- R1: PASS; negative: 上限仍含 50 元预计物流费（`Q1_QUOTE_CAP_YUAN` = 975 或 `Q1_SHIPPING_INCLUDED` = 1）或两侧不相等（`Q1_EQUAL_AFTER_UNIT` = 0）→ 失败; observed: not_triggered：产物内直接计算旧口径基数 Q1_OLD_BASE_CAP_YUAN=975（含 50 元预计物流费）并与实际上限比较，Q1_SHIPPING_INCLUDED=0；若回退为旧基数，Q1_QUOTE_CAP_YUAN 会变成 975 且Q1_SHIPPING_INCLUDED=1、Q1_EQUAL_AFTER_UNIT=0，该行判红。
- R2: PASS; negative: 报价仍只读 `gift_policies`（旧策略/兜底两例报价 = 0）或与支付页不等 → 失败; observed: not_triggered：两个分支报价均与支付页逐值相等（1280/128000、960/96000）；若报价侧仍只读 gift_policies，两个分支的报价会是 0，Q2_LEGACY_QUOTE_YUAN/Q2_DEFAULT_QUOTE_YUAN 与 Q2_EQUAL_AFTER_UNIT 断言失败。
- R3: PASS; negative: `pay_ratio=0` 时报价放行全部余额（`Q3_QUOTE_EQUALS_BALANCE` = 1 或 `Q3_ZERO_QUOTE_YUAN` = 2000）→ 失败; observed: not_triggered：Q3_ZERO_QUOTE_YUAN=0 且 Q3_QUOTE_EQUALS_BALANCE=0；若回归旧语义（pay_ratio=0 视为不设上限），报价上限会等于余额 2000，两个 token 同时判红。
- R4: PASS; negative: 文档仍写旧基数（`Q4_DOC_OLD_BASE_REMOVED` = 0）、缺比例链（`Q4_DOC_UNIQUE_RATIO` = 0）或缺 `wallet` 公式（`Q4_DOC_PAY_WALLET_FORMULA` = 0）→ 失败; observed: not_triggered：旧句「基数仍为 `total_rent + deposit + shipping_fee`」已从 api.md 移除，同时存在唯一算式、比例链与 wallet 公式；若回退，Q4_DOC_OLD_BASE_REMOVED / Q4_DOC_SHARED_FORMULA / Q4_DOC_UNIQUE_RATIO 会变 0。
- R5: PASS; negative: `go build ./...` 非 0、定向契约用例失败、既有支付页上限回归失败、或比例解析存在第二处实现（调用点 ≠ 2）→ 失败; observed: not_triggered：定向契约与既有支付页上限回归均 exit 0，且 resolveGiftPayRatio 调用点为 2；若出现第二处比例实现（调用点 ≠ 2）或编译/用例失败，对应 token 判红。
- R6: PASS; negative: 任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P17 计划来源不一致、P20 全量痕迹）→ 失败; observed: not_triggered：报告 summary.fail=0；任一 P 行 FAIL 时该行为红。

### Matrix n/n

- R1 报价与支付页上限逐值相等（物流费不计入） — PASS (docs/evidence/3397/R1-quote-vs-payment.txt)
- R2 比例解析与支付页同链（旧策略 → 兜底 0.3） — PASS (docs/evidence/3397/R2-ratio-resolution.txt)
- R3 pay_ratio=0 语义统一为禁止抵扣 — PASS (docs/evidence/3397/R3-zero-ratio.txt)
- R4 API 文档唯一算式同步 — PASS (docs/evidence/3397/R4-docs-api.txt)
- R5 编译 + 定向契约/回归测试 + 单一解析调用点 — PASS (docs/evidence/3397/R5-build-unit.txt)
- R6 pre-ready 门禁（静态 + 证据 + 门径） — PASS (docs/evidence/3397/pre-ready-3397.json)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.4d7cd843af61
- commit: 4d7cd843af6102e9afa1107ca91c7a9ab445b7cb
- dirty: false
- plan_sha256: 3b6d7e7b44374d9afa6944e634508dede3341c235f3971652506f3ef66d6cc9f
- head: 76e978aa3afb6063cb1a359b49683a4ff13b29c0

### Conclusion

- 结论：报价端点 `POST /api/rental/calculate` 与支付页 `POST /api/pay/calculate` 现在共用单一比例解析 `resolveGiftPayRatio` 与「本单实收 = 租金 + 押金」基数，同一夹具下两侧上限在 100 分/元换算后逐值相等（R1/R2/R3 三组用例覆盖相等性、比例链、零比例边界）。
- 风险：报价侧预计物流费仍是硬编码 50 元（只披露、不进上限，真实来源属 Out of Scope），若后续接真实运费不影响本单上限口径。
- 未决项：`POST /api/user/orders` 的 `gift_points_used` 旧校验与 `/api/pay/prepay` 的扣减侧上限校验按计划分别另立 Issue（Decision Lock D5/D9），本单只统一上限的契约与展示。

### 契约三向核对

- Plan/API：计划 §2.3/§2.4 的改点 = `POST /api/rental/calculate` 的 `gift_points_max` 与 `POST /api/pay/calculate` 的 `wallet` 内 `max_gift_amount`；两端点均已在 `backend/main.go` 注册表中核对，未新增或改名端点。
- docs：`docs/spec/api/api.md` §8.12 写唯一算式、本单实收与比例链，§8.11.1 `wallet` 行补 `max_gift_amount` 公式与同源说明；示例 `shipping_fee` 修正为分（5000），旧「基数含物流费」句已删除并注明 #3397 修订 #3222。
- handler：`backend/handlers/user_rental.go` 的上限基数改为 `totalRentCents + depositCents`、比例改调 `resolveGiftPayRatio`；`backend/handlers/payment_calculate.go` 的 `getWalletInfo` 改调同一函数（行为等价，基线与公式不变）；两个调用点由 R5 的 `Q5_RESOLVER_CALLERS=2` 锁定。
