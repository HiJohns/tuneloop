## Work Summary

### Build & Gate

- evidence: `docs/evidence/3419/evidence.json`
- build: 1.0.2e3886009d1f
- commit: 2e3886009d1f99bd0cfd24aa84706abde5807fd4
- dirty: false
- gate: PASS (pre-ready-3419.json @ 20261213-234922)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3419/R1-docs-granularity.txt |
| R2 | PASS | docs/evidence/3419/R2-whole-yuan-test.txt |
| R3 | PASS | docs/evidence/3419/R3-build-regression.txt |
| R4 | PASS | docs/evidence/3419/pre-ready-3419.json |

### G0 Golden Acceptance

- R1: PASS; negative: 文档仍写「换算后逐值相等」（`Q1_DOC_OLD_CLAIM_REMOVED` 取 0）或示例仍为 44（`Q1_DOC_OLD_EXAMPLE_REMOVED` 取 0）或缺任一口径串 → 失败; observed: not_triggered：两条负例均成立——旧句「因此两处在「100 分 = 1 元」换算后逐值相等」与示例 `"gift_points_max": 44` 均已从 api.md 消失（Q1_DOC_OLD_CLAIM_REMOVED=1、Q1_DOC_OLD_EXAMPLE_REMOVED=1）；若文档回退，两者取 0 且该行判红。
- R2: PASS; negative: 严格相等成立（`Q2_STRICT_EQUAL` 取 1）或报价未按整元向下取整（`Q2_QUOTE_CAP_YUAN` 非 26）或子例 B 支付侧被余额夹取（`Q2_PAY_IGNORES_BALANCE` 取 0）→ 失败; observed: not_triggered：Q2_STRICT_EQUAL=0（2600 ≠ 2640）、Q2_QUOTE_CAP_YUAN=26（整元向下取整）、Q2_PAY_IGNORES_BALANCE=1；若实现改成取整元或夹具退回整百基数，Q2_STRICT_EQUAL 会变成 1；若支付侧被余额夹取，Q2_BALANCE_PAY_CENTS 会变成 1000 且 Q2_PAY_IGNORES_BALANCE=0。修复轮补充负例 Q2_BALANCE_BOUND_HOLDS=0（余额夹取 10 × 100 = 1000 ≰ 2640，差值 1640 分）：该不等式只在余额 ≥ 基数上限分时成立，文档已按此限定前置条件
- R3: PASS; negative: `go build ./...` 非 0、新用例失败、或 `#3397` 三用例失败（断言被误翻转）→ 失败; observed: not_triggered：三个命令均 exit 0；若 go build 失败、本单用例失败或 #3397 三用例断言被误翻转，对应 token 非 0 且该行判红。
- R4: PASS; negative: 任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P17 计划来源不一致、P20 全量痕迹）→ 失败; observed: not_triggered：gate 报告 docs/evidence/3419/pre-ready-3419.json 为 0 FAIL；若任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P17 计划来源不一致、P20 全量痕迹）该行判红。

### Matrix n/n

- R1 §8.12 精度口径与示例可复现 — PASS (docs/evidence/3419/R1-docs-granularity.txt)
- R2 非整百基数契约用例（含余额夹取子例） — PASS (docs/evidence/3419/R2-whole-yuan-test.txt)
- R3 编译 + 定向契约与 #3397 回归 — PASS (docs/evidence/3419/R3-build-regression.txt)
- R4 pre-ready 门禁（静态 + 证据 + 门径） — PASS (docs/evidence/3419/pre-ready-3419.json)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.2e3886009d1f
- commit: 2e3886009d1f99bd0cfd24aa84706abde5807fd4
- dirty: false
- plan_sha256: 312bdc18da99a0e2b2efde8736bbd7de1d2baf0a25ac8dd86d4c815e1a8b2bc4
- head: 4f8f19839e205baf0b3667b05e2285d853eae2b2

### 契约三向核对

| 维度 | 内容 | 结论 |
|---|---|---|
| Plan/API | §8.12 报价侧 gift_points_max（元，floor(上限分/100)）与 §8.11.1 支付侧 wallet.max_gift_amount（分，floor(金额×ratio×100)/100）的换算关系 | 等价性改为可判定的整元粒度不等式（差值恒 < 1 元）；单位不变（#2180），不做破坏性统一 |
| docs | `docs/spec/api/api.md` §8.12（核心文档） | 示例 `gift_points_max` 44→26 + 示例复现口径行；四条口径（整元粒度，**前置条件为余额 ≥ 基数上限分** / 禁止相等断言（整百上限历史夹具为例外）/ 余额夹取只在报价侧 / 基数差异唯一来源）；余额夹取时的实际关系（差值 = `max_gift_amount − floor(余额分/100)×100`，可远大于 1 元）；两条负例断言旧句与旧示例已消失 |
| handler/frontend | `backend/handlers/user_rental.go`、`backend/handlers/payment_calculate.go`、`frontend-mobile/src/pages/Payment.jsx` | 零代码改动；新增用例经真实 handler 断言 8800×0.3→26 元/2640 分、余额 1000 分→报价 10 元而支付仍 2640 分，与文档口径逐值一致 |

### Conclusion

- 结论：§8.12 的「100 分 = 1 元换算后逐值相等」是只在整百基数下成立的错误等价声明，已改为可判定的整元粒度不等式（`gift_points_max × 100 <= max_gift_amount < gift_points_max × 100 + 100`）并明确禁止严格相等断言；示例改为按代码兜底 pay_ratio=0.3 可复现的 26 元。
- 结论（Round 1 审计 Bug 1）：该不等式**只在赠点余额 ≥ 基数上限分（余额不夹取）时有保证**；余额夹取生效时报价侧被夹到 `floor(余额分/100)` 元，差值可远大于 1 元（示例 1640 分），文档已补写该前置条件与实际关系，并用子例 B 的机器负例 `Q2_BALANCE_BOUND_HOLDS=0` 固化；整百上限的历史夹具 `backend/handlers/gift_cap_3397_test.go` 已在文档中限定为例外（D4 不改该文件）。
- 结论：新增非整百基数契约用例把「严格相等必须判红」固化（子例 A：报价 26 元 / 支付 2640 分 / 差值 40 < 100），并锁定余额只在报价侧夹取（子例 B：余额 1000 分 → 报价 10 元、支付仍 2640 分）。
- 风险：文档 R1 是字面量断言，语义正确性仍依赖评审；字段单位统一（报价改分）属破坏性契约变更，按 Decision Lock D1 另立 Issue 由 Owner 决策。
- 未决项：无（`#3397` 三用例夹具上限均为 100 整数倍，等式在其夹具下为真，按 D4 保持不动）。
- 基础设施：本机对 origin 的 fetch 偶发超过默认 60 秒（同一命令实测 0.97s / 134.95s 波动），gate 以 --fetch-timeout 180 运行以满足 P13 远端可达性检查；不改变任何被判定项。
