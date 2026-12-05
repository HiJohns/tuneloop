## Work Summary

### Build & Gate

- evidence: `docs/evidence/3110/evidence.json`
- build: 1.0.c0677bb63160
- commit: c0677bb63160039fdf8c11bfd20187f366b691f8
- dirty: false
- gate: not recorded (docs/evidence/3110/pre-ready-3110.json absent)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3110/R1-render-legacy-snapshot.txt |
| R2 | PASS | docs/evidence/3110/R2-resolve-matrix.txt |
| R3 | PASS | docs/evidence/3110/R3-cart-checkout-regression.txt |
| R4 | PASS | docs/evidence/3110/R4-docs-eslint.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 去掉兜底（恢复 return cart.filter(...)）→ LEGACY_SNAPSHOT_WEAPP_ROWS 与 LEGACY_SNAPSHOT_H5_ROWS 变 0 且 LEGACY_SNAPSHOT_EMPTY_STATE 变 1；兜底写成"一律返回全量"→ C2/C3 的渲染行数变 2 行、TOTAL_SELECTED_ONLY 变 0；只在 H5 页面加兜底 → LEGACY_SNAPSHOT_WEAPP_ROWS 仍 0；夹具失去判别力 → LEGACY_SNAPSHOT_PREFIX_ROWS 与非零正向 token 相等；渲染抛错 → R1_RENDER_ERRORS 大于 0; observed: red run (module with the fix reverted, same fixture): C8 fails on both platforms with 'expected +0 to be 2' / 'expected [] to have a length of 2'; the fix is what turns LEGACY_SNAPSHOT_WEAPP_ROWS/H5_ROWS from 0 into 2 while LEGACY_SNAPSHOT_PREFIX_ROWS=0 proves the fixture still discriminates red from green. C2/C3 keep WEAPP_ROWS=1, H5_ROWS=1, TOTAL_SELECTED_ONLY=1 (the fallback is not applied to the legacy-intersection path).
- R2: PASS; negative: 兜底让"购物车真空"也造假行 → RESOLVE_EMPTY_CART 大于 0；兜底顺带放大旧格式交集 → RESOLVE_LEGACY_OVERLAP 变 2；兜底覆盖 v1 指纹分支 → RESOLVE_SIG_MISMATCH/RESOLVE_SIG_MATCH 失配；兜底写在页面而非模块 → MODULE_HAS_EMPTY_FALLBACK 变 0；用快照内条目副本当结算行 → MODULE_FILTERS_CURRENT_CART 变 0；用例失败 → R2_VITEST_EXIT 非 0; observed: RESOLVE_EMPTY_CART=0 (a fallback that fabricated rows for an empty cart would be > 0) and RESOLVE_LEGACY_OVERLAP=1 (a blanket 'legacy means full cart' implementation would be 2); MODULE_HAS_EMPTY_FALLBACK=1 comes from the module only (grep on pages finds nothing), so a page-level fallback would leave it 0.
- R3: PASS; negative: 任一既有用例失败 → REGRESSION_EXIT 非 0；为适配本单改动这 12 个文件之一 → REGRESSION_UNCHANGED 变 0（验收规则不得随实现一起改）；删掉某用例文件 → REGRESSION_FILES 小于 12; observed: REGRESSION_UNCHANGED=1 with CHANGED_IN_FIX listing only the fix files (docs/blog.md, docs/en/blog.md are unrelated HEAD content) - none of the 12 regression test files appear, so the acceptance rules were not adapted to the implementation.
- R4: PASS; negative: 文档仍只写两条回退 → DOC_CART_LEGACY_FALLBACK 或 DOC_UI_LEGACY_FALLBACK 变 0；文档写成"旧格式一律全量"（口径扩张）→ DOC_NO_EMPTY_STATE_PROMISE 变 0；漏 import 或改坏模块 → LINT_NO_UNDEF 大于 0 且 ESLINT_EXIT 非 0; observed: DOC_NO_EMPTY_STATE_PROMISE=1 only while neither doc line contains the expansion wording '一律' nor promises 购物车为空 for the legacy snapshot (cart.md states it must not be rendered; ui.md states 购物车本身为空时仍为空态); ESLINT_EXIT=0 with LINT_NO_UNDEF=0.

### Matrix n/n

- R1 旧格式快照无交集 → 两端整体退回全量；同时 C1–C7 既有行为不回退（jsdom 真实 render( + fireEvent） — PASS (docs/evidence/3110/R1-render-legacy-snapshot.txt)
- R2 唯一判定的 8 种输入形态（纯函数单测，非 UI 行；evidence_type: static + Owner 豁免见 D8） — PASS (docs/evidence/3110/R2-resolve-matrix.txt)
- R3 既有 12 个 cart/checkout 渲染用例回归且未被本单改动（#3108 / #3109 / #3073 / #2962 / #2963 / #2735 / #2616 / #2774 / #2979 / #2436 / #3081 语义不回退） — PASS (docs/evidence/3110/R3-cart-checkout-regression.txt)
- R4 文档口径（docs/cases/cart.md + docs/spec/ui/ui.md 的旧格式回退条）+ 变更源文件 ESLint 无 no-undef — PASS (docs/evidence/3110/R4-docs-eslint.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.c0677bb63160
- commit: c0677bb63160039fdf8c11bfd20187f366b691f8
- dirty: false
- plan_sha256: ec2c34a5e2a8eca671967a2f48f8b4a266d86b76bfbab8b860f5abd67a012cc8
- head: c0677bb63160039fdf8c11bfd20187f366b691f8

### Conclusion

- 结论：`resolveCheckoutItems` 补「空结果 → 整体退回全量」兜底后，旧格式快照（只有 items、与当前购物车无交集）在 H5 与 weapp 两端都结算 2 件（合计 ¥608.00），不再误渲染「购物车为空」；兜底落在唯一判定模块，两个页面一行未改（D1）。
- 红绿实证：把模块恢复到修前表达式后，同一夹具下 C8 两端断言失败（`expected +0 to be 2` / `expected [] to have a length of 2`），R2 第 1 项亦失败；恢复修复后全绿，`LEGACY_SNAPSHOT_PREFIX_ROWS=0` 与两端 `2` 行并存，证明夹具能区分红绿（非恒绿）。
- 范围风险：旧格式快照**有交集**仍按交集结算（`RESOLVE_LEGACY_OVERLAP=1`），未按「无指纹即过期」一刀切；该口径扩张登记在计划 Out of Scope，需要时另立 Issue 由 Owner 裁定。
- 未决项：真机「升级瞬间 localStorage 仍旧格式」的真机取证不在本机能力内（不写成已完成）；若 Owner 需要，由 `/review` 阶段按 `scripts/ops-followup.sh --origin 3110` 生成 `waitForConfirm` 跟踪单。
- 全量 `go test ./...` / `npm run smoke` 由 Gate-Board #2450 波次承担（本单 Gate Scope: local）。

### Checks Index（selector 输出与读取记录）

- checks_applied（写入 evidence.json，P21 已校验）：light-heavy.md、verification-matrix.md、plan-completeness.md、frontend-diag.md、diag-feasibility.md。
- WARN:CHECK_UNKNOWN_TAG scope:mobile（既有非注册标签，不参与选择，显式登记不静默忽略）。
- WARN:CHECK_CAP dropped=fn-contract-check.md, api-path-check.md, frontend-ui-interaction-check.md, i18n-scan.md, presentation-contract.md, render-smoke-check.md, rich-content-check.md, ux-walkthrough.md。
- frontend-diag 与 diag-feasibility 已读取并判定不适用：本单无 Console 运行时错误（缺陷由唯一判定的静态分支 + 本机直调复现定位），且未新增任何 console 诊断语句。

