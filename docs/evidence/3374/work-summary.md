## Work Summary

### Build & Gate

- evidence: `docs/evidence/3374/evidence.json`
- build: 1.0.76cdc3ee5420
- commit: 76cdc3ee54208376815cbe76fd61530684aceed0
- dirty: false
- gate: PASS (pre-ready-3374.json @ 20261213-191001)
- evidence rows: 7/7 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3374/R1-tech-list.txt |
| R2 | PASS | docs/evidence/3374/R2-tech-detail.txt |
| R3 | PASS | docs/evidence/3374/R3-tech-workbench.txt |
| R4 | PASS | docs/evidence/3374/R4-weapp-shell.txt |
| R5 | PASS | docs/evidence/3374/R5-neutral.txt |
| R6 | PASS | docs/evidence/3374/R6-smoke-3227.txt |
| R7 | PASS | docs/evidence/3374/R7-eslint.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 容器缺 `overflowY` → `TECH_LIST_SCROLL_OVERFLOW_AUTO` 变 0；缺 `minHeight:0` → `TECH_LIST_SCROLL_MIN_HEIGHT_0` 变 0；`flex:1` 未写成 `1 1 0%` → `TECH_LIST_SCROLL_FLEX_BASIS_0` 变 0；testid/样式挂到根层或卡片子容器 → `TECH_LIST_LAST_ACTION_IN_SCROLL` / `TECH_LIST_ROOT_BOUNDED` 变 0；头部或底栏被卷进容器 → `TECH_LIST_HEADER_OUTSIDE` / `TECH_LIST_NAV_OUTSIDE` 变 0；末位 CTA 点击不跳详情 → `TECH_LIST_LAST_ACTION_CLICK_OK` 变 0；守卫恒真 → 两条 `_RED` 变 0；vitest 失败 → `TECH_LIST_VITEST_EXIT` 非 0; observed: red baseline (unmodified product code, log tmp/red-green-3374.log) measured TECH_LIST_SCROLL_PRESENT=0 / FLEX_BASIS_0=0 / MIN_HEIGHT_0=0 / OVERFLOW_AUTO=0 / LAST_ACTION_IN_SCROLL=0 / HEADER_OUTSIDE=0 / ROOT_BOUNDED=0 and the run failed (4/4 failed); after the fix the two self-falsification negatives (drop overflowY / drop minHeight:0) stay 1
- R2: PASS; negative: 缺 `overflowY` → `TECH_DETAIL_SCROLL_OVERFLOW_AUTO` 变 0；缺 `minHeight:0` → `TECH_DETAIL_SCROLL_MIN_HEIGHT_0` 变 0；把 CTA 移进滚动容器 → `TECH_DETAIL_CTA_OUTSIDE` / `TECH_DETAIL_LAST_ACTION_OUTSIDE` 变 0；CTA 点击目标错误 → `TECH_DETAIL_CTA_CLICK_OK` 变 0；H5 页首被卷进容器 → `TECH_DETAIL_HEADER_OUTSIDE` 变 0；守卫恒真 → 两条 `_RED` 变 0；vitest 失败 → `TECH_DETAIL_VITEST_EXIT` 非 0; observed: red baseline: TECH_DETAIL_SCROLL_PRESENT=0 / FLEX_BASIS_0=0 / MIN_HEIGHT_0=0 / OVERFLOW_AUTO=0 before the fix (test failed on the scroll guard); CTA_OUTSIDE/LAST_ACTION_OUTSIDE/HEADER_OUTSIDE already held pre-fix because the container was not yet a scroller — after the fix they still hold, so the fix did not pull the fixed CTA or header into the scroller
- R3: PASS; negative: 缺 `overflowY` → `TECH_WORKBENCH_SCROLL_OVERFLOW_AUTO` 变 0；缺 `minHeight:0` → `TECH_WORKBENCH_SCROLL_MIN_HEIGHT_0` 变 0；卡片按钮被移出容器（或容器内无按钮）→ `TECH_WORKBENCH_LAST_ACTION_IN_SCROLL` 变 0；点击不展开报价面板（无 `提交报价`）→ `TECH_WORKBENCH_LAST_ACTION_CLICK_OK` 变 0；H5 页首被卷进容器 → `TECH_WORKBENCH_HEADER_OUTSIDE` 变 0；守卫恒真 → 两条 `_RED` 变 0；vitest 失败 → `TECH_WORKBENCH_VITEST_EXIT` 非 0; observed: red baseline: TECH_WORKBENCH_SCROLL_PRESENT=0 / FLEX_BASIS_0=0 / MIN_HEIGHT_0=0 / OVERFLOW_AUTO=0 / LAST_ACTION_IN_SCROLL=0 before the fix; after the fix the guard still rejects a container that keeps overflowY but drops minHeight:0 (TECH_WORKBENCH_NO_MIN_HEIGHT_RED=1)
- R4: PASS; negative: 薄壳无法渲染共用页（关键控件或缺滚动容器 testid 缺失）→ 对应 `WEAPP_SHELL_*_RENDER` 变 0；薄壳 import 路径被改成 weapp 独立副本 → 同上；vitest 失败 → `WEAPP_SHELL_VITEST_EXIT` 非 0; observed: red baseline: all three WEAPP_SHELL_*_RENDER=0 before the fix because the shared containers had no testid yet (the shells themselves already rendered the shared pages); after the fix all three are 1 and the shells' element assertions pass
- R5: PASS; negative: fix range 触碰 `frontend-mobile/src/pages-weapp/**`（哪怕加同一行样式）→ `WEAPP_FILES_CHANGED` 大于 0；改写既有夹具 → `SMOKE_3227_MODIFIED` 大于 0；新用例未新增 → `SMOKE_3374_ADDED` 变 0；runner 未新增 → `VERIFY_SCRIPT_ADDED` 变 0; observed: measured WEAPP_FILES_CHANGED=0 / SMOKE_3227_MODIFIED=0 on the fix range; the two positive presence checks are 1 only because both files were added in this commit (a missing file makes the same grep miss → 0)
- R6: PASS; negative: 改动页面结构/文案/testid 导致 #3227 夹具失败 → `SMOKE3227_VITEST_EXIT` 非 0（修前基线若已红则 `PRECONDITION_FAIL`，不得改夹具）; observed: baseline measured on the untouched tree: 5 passed (exit 0, tmp/r6-baseline.log); a structural change would turn the same command non-zero — R5's SMOKE_3227_MODIFIED=0 proves the fixture was not edited to make it green
- R7: PASS; negative: 引入未定义标识符 → `ESLINT_NOUNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；漏 lint 某个改动文件 → `ESLINT_FILES` 小于 3; observed: ESLINT_FILES is computed from the same 3-path array the fix touched (dropping a path → 2); a no-undef violation makes eslint exit non-zero and the grep count > 0, which the runner turns into ASSERT_FAIL

### Matrix n/n

- R1 维修师列表：滚动容器三件套 + 最后一张卡 CTA 为容器内末位控件且可点（跳详情）+ 头部/底栏在容器外 + 根层限高 + 两条自证伪负例（jsdom 真实 render( + fireEvent + screen + DOM） — PASS (docs/evidence/3374/R1-tech-list.txt)
- R2 维修师详情：滚动容器三件套 + 固定「创建维修订单」为容器外末位控件且可点（跳创建页）+ H5 页首在容器外 + 两条负例（jsdom render( + fireEvent + screen） — PASS (docs/evidence/3374/R2-tech-detail.txt)
- R3 维修师工作台：滚动容器三件套 + 卡片内「填写报价」为容器内末位控件且可点（展开报价面板）+ H5 页首在容器外 + 两条负例（jsdom render( + fireEvent + screen） — PASS (docs/evidence/3374/R3-tech-workbench.txt)
- R4 weapp 薄壳仍能渲染同一共用页（3 个薄壳 × 关键控件 / 滚动容器 testid 在场；jsdom render(） — PASS (docs/evidence/3374/R4-weapp-shell.txt)
- R5 weapp 副本零改动 + 既有夹具零改写 + 新用例/runner 已新增（evidence_type: static，静态结构断言） — PASS (docs/evidence/3374/R5-neutral.txt)
- R6 既有 #3227 渲染夹具全绿（原文件未改，jsdom render( 套件单文件运行） — PASS (docs/evidence/3374/R6-smoke-3227.txt)
- R7 变更产品文件 ESLint no-undef 0（evidence_type: static，静态断言） — PASS (docs/evidence/3374/R7-eslint.txt)
- total: 7/7 rows PASS

### Provenance

- build: 1.0.76cdc3ee5420
- commit: 76cdc3ee54208376815cbe76fd61530684aceed0
- dirty: false
- plan_sha256: 9c999329ac0514147476123d470b65b6eeae85dd9c9fc8e57d6ba045ffd17228
- head: 3c889e98c7f61568fd49c4336ae417a5067ef735

### Conclusion

- 结论：3 个技师端共用页的滚动容器补齐唯一契约（flex `1 1 0%` + `minHeight:0` + `overflowY:auto` + 唯一 testid），H5 由容器自身纵滚，页首标题条/底栏/详情固定操作区留在容器外，与 weapp 原生 `scroll-view` 行为对齐；改动 3 行样式，零结构/文案/字段变更，`pages-weapp/**` 零改动。
- 证据：R1–R3 为 jsdom 真实渲染（末位控件归属 + 点击跳转/展开探针 + 每页两条等价容器负例），R4 证 weapp 薄壳仍渲染同一共用页，R5 静态证网络中性，R6 既有 #3227 夹具原样 5/5，R7 `no-undef=0`；红绿实证见 `tmp/red-green-3374.log`（修前 4/4 失败，`*_SCROLL_*` 全 0）。
- 风险：jsdom 不做布局，像素级「能滚到并点」由验收人力回执承接（Decision Lock D9）；weapp 真机滚动表现未变（原生 `scroll-view` 本已滚动，本单只加同一 inline 三件套）。
- 未决项：无。同族其它子单（#3373/#3375/#3376/#3377）与 `Checkout.jsx`（#3369）按计划排除；全量 `npm run smoke` / `go test ./...` 由父/批次 gate 承担（P5 判 N/A）。

*Model: DeepSeek V4.1 Flash 1017*
