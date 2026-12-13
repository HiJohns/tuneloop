## Work Summary

### Build & Gate

- evidence: `docs/evidence/3371/evidence.json`
- build: 1.0.1485b1c5e7c2
- commit: 1485b1c5e7c28946f43226c0f6db5d3ab23afd01
- dirty: false
- gate: not recorded (docs/evidence/3371/pre-ready-3371.json absent)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3371/R1-batch-clearance.txt |
| R2 | PASS | docs/evidence/3371/R2-single-clearance.txt |
| R3 | PASS | docs/evidence/3371/R3-lint-regression.txt |
| R4 | PASS | docs/evidence/3371/R4-docs.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 留白写死常量 → BATCH_MEASURED_CLEARANCE 变 0；spacer 不在滚动容器末尾 → BATCH_SPACER_LAST_IN_SCROLL 变 0；实测 0 时低于下限 → BATCH_ZERO_MEASURE_KEEPS_FLOOR 变 0；底栏改流内/去掉 zIndex → BATCH_BAR_OVERLAY_SPEC 变 0；+ 使用新地址 失效 → BATCH_NEW_ADDR_ENTRY 变 0；字段不在滚动容器内 → BATCH_FORM_FIELDS_IN_SCROLL 变 0；vitest 失败 → BATCH_VITEST_EXIT 非 0; observed: 实测红（fix commit 前、未改产品代码运行同一用例）：Tests 9 failed | 1 passed，BATCH_FLOOR_CLEARANCE / BATCH_MEASURED_CLEARANCE / BATCH_CLEARANCE_EXCEEDS_BAR / BATCH_ZERO_MEASURE_KEEPS_FLOOR / BATCH_SPACER_LAST_IN_SCROLL / BATCH_BAR_OUTSIDE_SCROLL / BATCH_BAR_OVERLAY_SPEC 全部缺席，BATCH_FORM_FIELDS_IN_SCROLL=0（没有 data-testid 锚点）；仅 BATCH_NEW_ADDR_ENTRY=1（jsdom 无遮挡层，证明该 token 单独不足以判题，必须配合 spacer/字段归属）；日志 tmp/red-green-3371.log（本地复核物，不入证据）
- R2: PASS; negative: 根容器仍 176 → SINGLE_MEASURED_CLEARANCE 变 0；测量无守卫（stub 无 API）→ SINGLE_VITEST_EXIT 非 0；表单字段缺失 → SINGLE_FORM_FIELDS 变 0；底栏改 static → SINGLE_BAR_FIXED_SPEC 变 0; observed: 实测红（同一次运行）：单件 5 条中 4 条失败——根容器无 data-testid、paddingBottom 恒 176，SINGLE_MEASURED_CLEARANCE / SINGLE_CLEARANCE_EXCEEDS_BAR / SINGLE_BAR_FIXED_SPEC 缺席；仅 SINGLE_FORM_FIELDS=1（字段本就存在，缺陷是**不可达**，故该 token 不单独判题）；日志 tmp/red-green-3371.log
- R3: PASS; negative: 引入未定义标识符 → ESLINT_NOUNDEF 大于 0；既有用例红 → CHECKOUT_REGRESSION_EXIT 非 0；改写既有用例 → CHECKOUT_REGRESSION_UNCHANGED 变 0；改 H5 副本 → H5_COPY_UNTOUCHED 变 0; observed: 既有 6 个用例全部原样保留（fix range 零 M/D/R）且 26/26 通过；H5 副本不在 fix range；未翻转任何既有断言——计划 §0 第 19 条已核对这 6 个文件对 paddingBottom / position / spacer 修前 0 命中
- R4: PASS; negative: 未写规格 → DOC_UI_CLEARANCE_SPEC 变 0；公式缺 +16 或下限 → DOC_UI_MEASURED_FORMULA 变 0；差异未登记 → DOC_H5WEAPP_3371 变 0; observed: 文档断言可证伪：开工基线第 10 条实测 ui.md 与 h5-weapp-differences.md 对 #3371 均 0 命中，故 DOC_UI_CLEARANCE_SPEC / DOC_UI_MEASURED_FORMULA / DOC_H5WEAPP_3371 修前均为 0

### Matrix n/n

- R1 批量结算：内容末尾 spacer 高度 = max(实测底栏高+16, 144)；+ 使用新地址 可点、表单字段是滚动容器后代；底栏仍在容器外且保持 absolute + zIndex≥50（jsdom 真实 render( + fireEvent + screen + DOM） — PASS (docs/evidence/3371/R1-batch-clearance.txt)
- R2 单件结算：根容器 paddingBottom = max(实测底栏高+16, 176)；+ 使用新地址 后「详细地址」「邮编」在场；底栏保持 fixed（jsdom render( + fireEvent + screen） — PASS (docs/evidence/3371/R2-single-clearance.txt)
- R3 变更文件 ESLint no-undef 0 + 既有 6 个 checkout 用例全绿且零改写 + H5 副本零改动（evidence_type: static） — PASS (docs/evidence/3371/R3-lint-regression.txt)
- R4 规格口径：ui.md §2.22 新增「留白 ≥ 实测底栏高 + 16、下限 176/144」+ h5-weapp-differences.md 登记 #3371 差异行（evidence_type: static） — PASS (docs/evidence/3371/R4-docs.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.1485b1c5e7c2
- commit: 1485b1c5e7c28946f43226c0f6db5d3ab23afd01
- dirty: false
- plan_sha256: af19cec38ab246041ceb053b2f18dc9f72855e0ae1e060290b3e3545869f6bbc
- head: 1485b1c5e7c28946f43226c0f6db5d3ab23afd01

### Conclusion

_Model: add 3-5 lines of conclusion / risk / open items here._
