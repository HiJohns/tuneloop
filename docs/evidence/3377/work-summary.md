## Work Summary

### Build & Gate

- evidence: `docs/evidence/3377/evidence.json`
- build: 1.0.0815726a8a4d
- commit: 0815726a8a4d3b8f992177362abc2207726f9525
- dirty: false
- gate: PASS (pre-ready-3377.json @ 20261213-122306)
- evidence rows: 6/6 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3377/R1-membership.txt |
| R2 | PASS | docs/evidence/3377/R2-register.txt |
| R3 | PASS | docs/evidence/3377/R3-invoice.txt |
| R4 | PASS | docs/evidence/3377/R4-weapp-neutral.txt |
| R5 | PASS | docs/evidence/3377/R5-eslint.txt |
| R6 | PASS | docs/evidence/3377/R6-docs.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 容器缺 overflowY → MEMBERSHIP_OVERFLOW_AUTO 变 0；把 overflowY 写到内层卡片而非根容器 → MEMBERSHIP_ROOT_CONTAINER 变 0；改 h-screen / 背景色 → MEMBERSHIP_HSCREEN_KEPT / MEMBERSHIP_BG_KEPT 变 0；折叠条移出容器 → MEMBERSHIP_BOTTOM_CARD_IN_SCROLL 变 0；折叠条不可点（受控 state 不切换）→ MEMBERSHIP_HANDBOOK_CLICKABLE 变 0；守卫恒真（对去 overflowY 的等价容器仍判真）→ MEMBERSHIP_NO_OVERFLOW_RED 变 0；用例未真正执行 → MEMBERSHIP_CASES_PASS 变 0; observed: 修前红（同用例在未改产品代码的树上 7/7 全红，tmp/red-green-3377.log），修后常驻负例 MEMBERSHIP_NO_OVERFLOW_RED=1（真容器 auto / 克隆容器 visible 对照），守卫非恒真
- R2: PASS; negative: 容器缺 overflowY → REGISTER_OVERFLOW_AUTO 变 0；style 写到内层 View → REGISTER_ROOT_CONTAINER 变 0；删 h-screen → REGISTER_HSCREEN_KEPT 变 0；邮编输入移出容器 → REGISTER_BOTTOM_INPUT_IN_SCROLL 变 0；受控值不更新 → REGISTER_BOTTOM_INPUT_EDITABLE 变 0；协议前置被破坏导致按钮仍 disabled → REGISTER_SUBMIT_CLICKABLE 变 0；既有 2 个用例被删/改 → REGISTER_EXISTING_FILES 或 REGISTER_EXISTING_UNCHANGED 失配；任一既有用例失败 → REGISTER_EXISTING_EXIT 非 0; observed: 修前红（缺 data-testid/overflowY，7/7 全红）；修后 REGISTER_NO_OVERFLOW_RED=1 常驻对照；REGISTER_EXISTING_UNCHANGED=1 由 merge-base..fix diff 证明两文件零改动
- R3: PASS; negative: 任一 Tab 容器缺 overflowY → 对应 *_OVERFLOW_AUTO 变 0；改 `calc(100vh - Npx)` 字面量 → 对应 *_HEIGHT_KEPT 变 0；两个容器复用同一 data-testid → INVOICE_APPLIED_PRESENT 变 0 或证据混淆；列表项不可点（底条不出现）→ INVOICE_ITEM_CLICKABLE 变 0；底条移进滚动容器 → INVOICE_BAR_OUTSIDE_SCROLL 变 0 且 INVOICE_BAR_INSIDE_RED 失配；「查看发票」不触发 window.open → INVOICE_VIEW_INVOICE_CLICKABLE 变 0; observed: 修前红；修后两条常驻负例同轮成立：INVOICE_NO_OVERFLOW_RED=1（克隆容器去 overflowY 判假）与 INVOICE_BAR_INSIDE_RED=1（底条搬进 overflowY:auto 包装层后「在容器外」判假）
- R4: PASS; negative: diff 触碰 `frontend-mobile/src/pages-weapp/**` → WEAPP_PAGES_UNTOUCHED 变 0、WEAPP_CHANGED_FILES 非 0；改了本单外的产品页 → PRODUCT_FILES_CHANGED 不等于 3；测试文件未随 fix 提交 → TEST_FILE_CHANGED 变 0；weapp 入口改为独立实现（不再 import 共享 .jsx）→ 对应 WEAPP_*_IMPORTS_SHARED 变 0; observed: 同轮 diff 列出 7 个文件（3 产品 + 1 用例 + 1 runner + 2 文档），weapp 计数为 0，证明作用域可证伪（多改一个文件即失配）
- R5: PASS; negative: 引入未定义变量 → ESLINT_NOUNDEF 大于 0；语法/配置错误 → ESLINT_PARSE_ERRORS 大于 0；漏跑某变更文件 → ESLINT_FILES 小于 4；eslint 非 0 退出 → ESLINT_EXIT 非 0; observed: ESLINT_FILES=4 由 4 个 filePath 条目计数得出（少传一个文件即失配）
- R6: PASS; negative: ui.md 未加行 → DOC_UI_3377 变 0；行内缺平台成因（taro-shim / 定高 / overflowY 任一）→ DOC_UI_SCROLL_CONTRACT 变 0；h5-weapp-differences.md 无 #3377 行 → DOC_H5WEAPP_3377 变 0; observed: 两行原文打印进产物（ui_row / diff_row），缺任一关键词即该行不再命中

### Matrix n/n

- R1 会员中心根容器滚动契约 + 底部控件可达可点 + 一条等价容器负例（jsdom 真实 render( + fireEvent + screen + DOM） — PASS (docs/evidence/3377/R1-membership.txt)
- R2 注册页根容器滚动契约 + 最底部输入可编辑 + 提交按钮可点 + 等价容器负例 + 既有 2 个 Register 用例零改动且全绿 — PASS (docs/evidence/3377/R2-register.txt)
- R3 发票两个 Tab 容器滚动契约 + 列表项可点 + 底条在容器外 + 底条移入容器负例 + 等价容器负例（jsdom 真实 render( + fireEvent） — PASS (docs/evidence/3377/R3-invoice.txt)
- R4 weapp 中性：fix range 不含 frontend-mobile/src/pages-weapp/，产品文件恰好 3 个，weapp 入口仍 import 共享 .jsx — PASS (docs/evidence/3377/R4-weapp-neutral.txt)
- R5 变更文件 ESLint：no-undef 0、解析错误 0、文件数 4（evidence_type: static） — PASS (docs/evidence/3377/R5-eslint.txt)
- R6 规格与跨端差异口径：ui.md §2.1a 新增定高 ScrollView 行；h5-weapp-differences.md §2 新增 #3377 行（evidence_type: static） — PASS (docs/evidence/3377/R6-docs.txt)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.0815726a8a4d
- commit: 0815726a8a4d3b8f992177362abc2207726f9525
- dirty: false
- plan_sha256: b0a5e931fc03156daeaae41861b7ffe5ae241467a37720dc29604cda516e7c34
- head: a8945dc210805d76d2dc420cbcca76215886396f

### Conclusion


- 结论：4 处定高容器（会员中心 / 注册 / 发票两个 Tab）补 overflowY:'auto' + WebkitOverflowScrolling:'touch'，h-screen / calc(100vh - Npx) / 底色 / Tab 条 / 固定底条位置逐字保留；frontend-mobile/src/pages-weapp 下零改动（共用 .jsx 自动生效，weapp 原生 ScrollView 中性）。
- 红绿：同一 jsdom 用例在未改产品代码的树上 7/7 全红（tmp/red-green-3377.log），修后 7/7 全绿；4 条常驻负例（每页 1 条等价容器 + 发票底条移入容器）保证守卫可证伪。
- 风险/工具盲区：① frontend-mobile/eslint.config.mjs 第 70 行把测试文件（后缀 .test.jsx）全局 ignore，因此 R5 的 ESLINT_NOUNDEF=0 对新用例是「以 ignore 条目计数」，该文件正确性由 vitest 7/7 实际执行承担，不靠 lint；② jsdom css:false 无布局，几何观感（真能滚到底、底条不随内容滚走）走计划 D8 的验收人力回执。
- 未决项：无；h-screen 与 calc 字面量、底条位置由 R1/R3 结构断言守住，后续改动若触碰会立即判红。
- checks：applied = prompts/checks/light-heavy.md、prompts/checks/verification-matrix.md、prompts/checks/plan-completeness.md、prompts/checks/frontend-diag.md、prompts/checks/api-path-check.md；WARN:CHECK_UNKNOWN_TAG size:S（size:S 非检查模块标签）；WARN:CHECK_CAP 丢弃 21 个可选模块（contract-check / external-api-check / import-removal / reachability / silent-error-check / test-and-audit-card / diag-feasibility / fn-contract-check / e2e-replay-assertion / replay-equivalence / core-doc-check / core-update-audit / design-doc-coverage / migration-audit / frontend-ui-interaction-check / i18n-scan / presentation-contract / render-smoke-check / rich-content-check / ux-walkthrough / multi-node-collaboration），均未读取。
- 同类路径对称扫描（有范围）：在 frontend-mobile/src/pages 搜 ScrollView scrollY style → 6 命中，全部是 flex 子项形态（flex:1 + minHeight:0，属 #3374/#3375 范围），无第三处「容器自身定高」遗漏；在 pages 与 pages-weapp 两目录统计 overflowY → 修前本单三文件 0 命中，修后仅本单 4 处（发票 2 / 会员中心 1 / 注册 1），其余为存量未改。

*Model: DeepSeek V4.1 Flash 1017*
