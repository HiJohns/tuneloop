## Work Summary

### Build & Gate

- evidence: `docs/evidence/3381/evidence.json`
- build: 1.0.ff1d7404dcae
- commit: ff1d7404dcaed4fdd52bfbc856862003212737f3
- dirty: false
- gate: PASS (pre-ready-3381.json @ 20261214-124304)
- evidence rows: 6/6 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3381/R1-contract.txt |
| R2 | PASS | docs/evidence/3381/R2-layout.txt |
| R3 | PASS | docs/evidence/3381/R3-negative.txt |
| R4 | PASS | docs/evidence/3381/R4-regression.txt |
| R5 | PASS | docs/evidence/3381/R5-docs.txt |
| R6 | PASS | docs/evidence/3381/R6-static.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 判定条件去掉 `scrollX`（纵向也注入）→ `WRAPPER_SCROLLY_UNAFFECTED` 失配；把契约写进调用页 → R1 各项为 0；合并顺序颠倒 → 覆盖态取值失配; observed: R1 用例内建三态负例/中性对照：scrollY 路径无 overflowX 且非 maxWidth:100%、调用方显式 overflowX:scroll 覆盖契约、无 scrollX/scrollY 不注入；若判定去掉 scrollX 或合并顺序颠倒，对应 token 失配
- R2: PASS; negative: 页面被撑宽 → `PAGE_OVERFLOW_PX` 非 0；容器不可横滑 → `CHIPS_SCROLLED` 失配；chips 少渲染 → `CHIPS_COUNT` 失配；chip 点击未改筛 → `CHIP_CLICK_REQUESTS` 失配; observed: 同一夹具剥离契约的 R3 负例实测判红：PLANT_PAGE_OVERFLOW_GT0=1、PLANT_CHIPS_SCROLLED=0；夹具退化或契约未生效时 R2 的 PAGE_OVERFLOW_PX/CHIPS_SCROLLED/CHIPS_COUNT/CHIP_CLICK_REQUESTS 失配
- R3: PASS; negative: plant 未生效（仍走修后 shim）→ `PLANT_PAGE_OVERFLOW_GT0` 失配；锚点缺失 → exit 2（不得判负例成立）；夹具退化（chips 只剩 1 项）→ 溢出量 0 → 判红; observed: 锚点缺失时 layout 脚本 exit 2（PLANT_ANCHOR_MISSING），runner 输出 HARNESS_PLANT_EXIT=2 并返回非 0；plant 未生效（仍走修后 shim）时 PLANT_PAGE_OVERFLOW_GT0=0 判红
- R4: PASS; negative: 任一既有用例失败 → `REGRESSION_EXIT` 非 0；为适配本单改动既有用例 → `REGRESSION_UNCHANGED` 失配；少跑一个文件 → `REGRESSION_FILES` 失配; observed: 任一既有用例失败 → REGRESSION_EXIT 非 0；为适配本单改动任一既有用例文件 → REGRESSION_UNCHANGED=0；少文件 → REGRESSION_FILES 失配
- R5: PASS; negative: 只改一份文档 → 对应 token 失配；C6 未链 #3381 或未标收敛 → `DIFF_C6_RESOLVED` 失配；§2.1a 未写禁止页面手写 overflowX → `UI_SPEC_SCROLL_X` 失配; observed: 只改一份文档 → 对应 token 失配；C6 未链 #3381 或未标收敛 → DIFF_C6_RESOLVED=0；§2.1a 未含 scrollX+taro-shim+禁止 → UI_SPEC_SCROLL_X=0
- R6: PASS; negative: 漏 import / 用未定义变量 → `LINT_NO_UNDEF` 非 0；把 shim alias 进 weapp → `WEAPP_SHIM_ALIAS` 非 0；顺手改调用点或 weapp 副本 → 对应 token 失配；把契约写进调用页 → `PAGE_LEVEL_OVERFLOWX` 非 0; observed: 漏 import/未定义变量 → LINT_NO_UNDEF>0 且 ESLINT_EXIT 非 0；weapp 配置 alias shim → WEAPP_SHIM_ALIAS>0；改动调用点或 weapp 副本 → 对应 *_UNCHANGED=0；页面层手写 overflowX → PAGE_LEVEL_OVERFLOWX>0

### Matrix n/n

- R1 ScrollView 横向契约组件级（overflowX/overflowY/webkit/maxWidth + style 合并 + 标记 + 纵向不受影响 + 调用方覆盖；jsdom render(） — PASS (docs/evidence/3381/R1-contract.txt)
- R2 真实布局正例：chips 条可横滑、页面不被撑宽、chip 可点且改筛（真实 Chromium + 真实 Tailwind CSS + 真实页面组件，调用点零改动） — PASS (docs/evidence/3381/R2-layout.txt)
- R3 负例：剥离横向契约锚点块 → 同一夹具页面被撑宽且容器不可横滑（红绿可证） — PASS (docs/evidence/3381/R3-negative.txt)
- R4 既有用例回归（shim 属共享层，必须证明未回归且既有用例零改动） — PASS (docs/evidence/3381/R4-regression.txt)
- R5 文档口径（evidence_type: static）：§2 新增横向滚动行（下一可用 A 编号）、C6 收敛、§2.1a 新准则 — PASS (docs/evidence/3381/R5-docs.txt)
- R6 静态隔离（evidence_type: static）：ESLint 零 no-undef、weapp 构建链无 shim alias、调用点与 weapp 副本零改动、页面层零 overflowX — PASS (docs/evidence/3381/R6-static.txt)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.ff1d7404dcae
- commit: ff1d7404dcaed4fdd52bfbc856862003212737f3
- dirty: false
- plan_sha256: 35cd1131c3cc6a769e45adc8af434b7acbe941202610883b52475b88281c1839
- head: cfd6a7f33ae19892e99573f3de13a00109e33109

### Conclusion

- 结论：`scrollX` 横向滚动契约落在唯一 owner `frontend-mobile/src/taro-shim.js` 的 `ScrollView`（`overflowX:auto` / `overflowY:hidden` / `WebkitOverflowScrolling:touch` / `maxWidth:100%`），调用点 `frontend-mobile/src/pages/MyLeases.jsx`、weapp 副本与后端零改动；真实 Chromium 375×667 布局证据证实页面 `scrollWidth - innerWidth == 0`、chips 条可横滑且点击「租赁中」改筛发出 `status=in_lease`。
- 红绿：同一真实夹具在剥离契约锚点块后实测 `pageOverflow=5`（380 > 375）且 `scrollLeft` 回读 0（R3）；R1 三态 jsdom 契约与 R4 三个既有用例回归全绿，R6 静态证明单一 owner / weapp 中性。
- 风险/工具盲区：无 CJK 字体结点上度量偏窄，已按 Rev 2 固定 375×667 并用 R3 反向自证判别性；`-webkit-overflow-scrolling` 惯性、`showScrollbar={false}` 外观与 weapp 真机不在本机自动化范围（D10/D11）。
- 未决项：纵向 `overflowY` 仍归 #3370，触底事件归 #3372；本单只交付横向契约与 A30/C6 文档口径。
- checks：applied = light-heavy.md、verification-matrix.md、plan-completeness.md、frontend-diag.md、diag-feasibility.md；WARN:CHECK_UNKNOWN_TAG scope:mobile；WARN:CHECK_CAP dropped 22 个可选模块（均未读取）。
- 同类路径对称扫描：全仓 `scrollX` 仅 `frontend-mobile/src/pages/MyLeases.jsx` 第 177 行一处（不改调用点）；`overflowX` 在 `frontend-mobile/src/pages/*.jsx` 命中 0；weapp `frontend-mobile/config/index.js` 无 `@tarojs/components` alias。

*Model: DeepSeek V4.1 Flash 1017*
