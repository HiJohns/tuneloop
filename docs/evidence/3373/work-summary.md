## Work Summary

### Build & Gate

- evidence: `docs/evidence/3373/evidence.json`
- build: 1.0.85b29616bc48
- commit: 85b29616bc48bcb139cfea9e4131675131546368
- dirty: false
- gate: FAIL (pre-ready-3373.json @ 20261213-132536)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3373/R1-cart-h5-scroll.txt |
| R2 | PASS | docs/evidence/3373/R2-profile-h5-scroll.txt |
| R3 | PASS | docs/evidence/3373/R3-lint-regression.txt |
| R4 | PASS | docs/evidence/3373/R4-docs.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 容器缺 `overflowY` → `R1_OVERFLOW_AUTO` 变 0；缺 `minHeight: 0` → `R1_MIN_HEIGHT_0` 变 0；样式写到根层 → `R1_OVERFLOW_AUTO` 与 `R1_NOT_ON_ROOT` 变 0；底栏卷进容器 → `R1_BAR_OUTSIDE_SCROLL` 变 0；改 `pb-24` → `R1_PADDING_KEPT` 变 0；步进失效 → `R1_LAST_ITEM_CLICKABLE` 变 0；守卫恒真（对缺 `overflow`/缺 `minHeight` 的等价容器仍判可滚）→ `R1_NO_OVERFLOW_RED` / `R1_NO_MIN_HEIGHT_RED` 变 0; observed: 实测红（fix commit 前、未改产品代码）：同一文件 Tests 2 failed | 3 passed，container.querySelector 取不到 cart-scroll 容器，R1 正例 token 全部缺席，仅两条合成负例输出 R1_NO_OVERFLOW_RED=1 与 R1_NO_MIN_HEIGHT_RED=1（守卫可证伪）；日志见 tmp/red-green-3373.log（本地复核物，不入证据）
- R2: PASS; negative: 容器仍无 `style` → `R2_OVERFLOW_AUTO` / `R2_FLEX_BASIS_0` / `R2_MIN_HEIGHT_0` 变 0；只加 `overflowY` → `R2_MIN_HEIGHT_0` 与 `R2_NO_MIN_HEIGHT_RED` 变 0；`BottomNav` 卷进容器 → `R2_BOTTOMNAV_OUTSIDE` 变 0；改 `pb-36` → `R2_PADDING_KEPT` 变 0；「关于」不进容器 → `R2_ABOUT_IN_SCROLL` 变 0；版本号未渲染 → `R2_VERSION_IN_SCROLL` 变 0; observed: 实测红（fix commit 前）：同一文件取不到 profile-scroll 容器，R2 正例 token 全部缺席，仅 R2_NO_OVERFLOW_RED=1 与 R2_NO_MIN_HEIGHT_RED=1 输出（守卫可证伪）；日志见 tmp/red-green-3373.log
- R3: PASS; negative: eslint 报 `no-undef` → `R3_ESLINT_NOUNDEF` 大于 0；任一既有用例失败 → `R3_REGRESSION_EXIT` 非 0；为「适配本单」改既有用例 → `R3_REGRESSION_UNCHANGED` 变 0；删用例文件 → `R3_REGRESSION_FILES` 小于 11；顺手改 `pages-weapp/**` → `R3_WEAPP_COPY_UNTOUCHED` 变 0；weapp 薄壳渲染崩 → `R3_WEAPP_SHELL_EXIT` 非 0; observed: 未翻转任何既有断言（计划 §2 已核对 11 个文件对 overflow / h-screen / pb-24 / pb-36 / 100vh / cart-scroll / profile-scroll 全 0 命中）：11 个文件全部保持原样且 65/65 通过；weapp 副本零改动由 git diff --name-only 断言成立，不是人工声明
- R4: PASS; negative: `docs/spec/ui/ui.md` 未加条款 → `R4_UI_DOC_CONTRACT` 变 0；条款未写平台成因（`taro-shim` / `div` / `scrollY`）→ `R4_UI_DOC_REASON` 变 0；未指向 #3370 → `R4_UI_DOC_FAMILY` 变 0；§7 缺失或非最后一节 → `R4_H5WEAPP_S7_ROW` / `R4_H5WEAPP_S7_LAST` 变 0；改了 A 行表格 → `R4_A25_UNTOUCHED` 变 0；删 `scrollY`/`showScrollbar`/weapp 三件套 → 对应 token 变 0; observed: 首轮实测红：把 A25 判定写成「diff 任意行含 A25」时，§7 的散文「A25 由 #3369 认领」被误判为改动，合同对账输出 VALUE_MISMATCH:R4:R4_A25_UNTOUCHED expected=1 actual=0；改为只判定以竖线开头的表格行后 PASS（证明该断言可证伪，不是恒真）

### Matrix n/n

- R1 H5 购物车滚动容器契约 + 容器内最后交互元素可点 + 底栏在外 + 两条自证伪负例（jsdom 真实 render( + fireEvent + screen + DOM） — PASS (docs/evidence/3373/R1-cart-h5-scroll.txt)
- R2 H5「我的」滚动容器契约 + 「关于」/版本号在容器内且可点 + BottomNav 在外 + 两条自证伪负例（jsdom 真实 render( + fireEvent + screen + DOM） — PASS (docs/evidence/3373/R2-profile-h5-scroll.txt)
- R3 变更文件 ESLint（no-undef 0）+ 11 个既有用例回归全绿且文件未被改动 + weapp 中性（共享 Cart 薄壳渲染成功、pages-weapp/ 零改动）（jsdom render(） — PASS (docs/evidence/3373/R3-lint-regression.txt)
- R4 规格口径：ui.md §1.5 新条款 + h5-weapp-differences.md §7 差异登记（含平台成因、族单一来源）+ 结构未回退（scrollY/showScrollbar/weapp 侧三件套/A 行表格）（evidence_type: static） — PASS (docs/evidence/3373/R4-docs.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.85b29616bc48
- commit: 85b29616bc48bcb139cfea9e4131675131546368
- dirty: false
- plan_sha256: 2704675a04f065e0f86138c97da1ecec6448bd56aacf4d413aca203f28d90e23
- head: 80f235e482fe6dc4322a0deda355ab6239d0cbc2

### Conclusion

- **结论**：两页（`/cart` 顾客态、`/profile`）都只是**滚动容器缺少显式可滚动契约**——不是内容缺失：容器自身补 `flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`（+ `data-testid`）后，视口外条目/菜单可滚可达；根层 `h-screen overflow-hidden`、底栏/BottomNav、`pb-24`/`pb-36`、文案与字段全部逐字保留，零 `pages-weapp/**` 改动。
- **红绿可证伪**：fix commit 前同一用例 `Tests 2 failed | 3 passed`（正例 token 全缺席，仅负例输出）；修后 5/5 PASS，R1 12/12、R2 11/11、R3 8/8、R4 9/9 token 全部命中；R3 另有 11 个既有用例 65/65 全绿且文件零改动。
- **风险（D8 人力回执）**：jsdom 不做布局，本单证明的是「可滚动所需的显式契约 + 容器内最后交互元素可点 + 底栏在外」，**不是像素观感**；H5 真机/浏览器「能滚到并点」的确认在验收阶段由 Owner 复核。
- **流程备注**：select-checks.sh 返回 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（`WARN:CHECK_UNKNOWN_TAG size:M`、`WARN:CHECK_UNKNOWN_TAG frontend`；`WARN:CHECK_CAP` 丢弃 21 个可选模块），`checks_applied` 按选择器实际输出登记（与计划 §9 举例的 `frontend-ui-interaction-check` 不同——选择器是唯一权威）。
- **流程备注（可复现）**：`gh issue view 3376 --json labels` 显示 #3376（同父单 #3370）带 `status:wip` + `agent:node-ip-172-31-5--run-31e6a7e7`，`scripts/group_state.sh --busy 3373` 返回 `3370 agent:node-ip-172-31-5--run-31e6a7e7`；本单 claim 在 `find_issue.sh --group-exclusive` 的后置竞争判定中按既定规则（`LC_ALL=C` 字典序回滚较大者）保留，未触碰 #3376 的标签。
