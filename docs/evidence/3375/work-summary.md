## Work Summary

### Build & Gate

- evidence: `docs/evidence/3375/evidence.json`
- build: 1.0.a3b110afb895
- commit: a3b110afb895c3e836d03d74bec7232a306a00b6
- dirty: false
- gate: PASS (pre-ready-3375.json @ 20261213-130150)
- evidence rows: 7/7 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3375/R1-loss-manage.txt |
| R2 | PASS | docs/evidence/3375/R2-loss-detail.txt |
| R3 | PASS | docs/evidence/3375/R3-loss-register.txt |
| R4 | PASS | docs/evidence/3375/R4-weapp-shell.txt |
| R5 | PASS | docs/evidence/3375/R5-neutral.txt |
| R6 | PASS | docs/evidence/3375/R6-smoke-2615.txt |
| R7 | PASS | docs/evidence/3375/R7-eslint.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 容器缺 `overflowY` → `LOSS_MANAGE_SCROLL_OVERFLOW_AUTO` 变 0；缺 `minHeight:0` → `LOSS_MANAGE_SCROLL_MIN_HEIGHT_0` 变 0；`flex:1` 未写成 `1 1 0%` → `LOSS_MANAGE_SCROLL_FLEX_BASIS_0` 变 0；样式/testid 挂到根层或列表子容器 → `LOSS_MANAGE_LAST_ACTION_IN_SCROLL` 变 0；页首被卷进容器 → `LOSS_MANAGE_HEADER_OUTSIDE` 变 0；末位行点击不跳详情 → `LOSS_MANAGE_LAST_ACTION_CLICK_OK` 变 0；守卫恒真 → `LOSS_MANAGE_NO_OVERFLOW_RED` / `LOSS_MANAGE_NO_MIN_HEIGHT_RED` 变 0；vitest 失败 → `LOSS_MANAGE_VITEST_EXIT` 非 0; observed: red baseline (unmodified product code) measured LOSS_MANAGE_SCROLL_PRESENT=0 / FLEX_BASIS_0=0 / MIN_HEIGHT_0=0 / OVERFLOW_AUTO=0 / LAST_ACTION_IN_SCROLL=0 / HEADER_OUTSIDE=0 (red/green log captured locally before the fix, not committed); the two self-falsification negatives stay 1 after the fix
- R2: PASS; negative: 缺 `overflowY` → `LOSS_DETAIL_SCROLL_OVERFLOW_AUTO` 变 0；「恢复上架」不在容器内 → `LOSS_DETAIL_LAST_ACTION_IN_SCROLL` 变 0；点击不展开恢复表单 → `LOSS_DETAIL_LAST_ACTION_CLICK_OK` 变 0；页首被卷进容器 → `LOSS_DETAIL_HEADER_OUTSIDE` 变 0；守卫恒真 → `LOSS_DETAIL_NO_OVERFLOW_RED` / `LOSS_DETAIL_NO_MIN_HEIGHT_RED` 变 0；vitest 失败 → `LOSS_DETAIL_VITEST_EXIT` 非 0; observed: red baseline: LOSS_DETAIL_SCROLL_*=0 and LOSS_DETAIL_LAST_ACTION_IN_SCROLL=0 before the fix; self-falsification negatives (drop overflowY / drop minHeight:0) both judged false by the same guard
- R3: PASS; negative: 缺 `minHeight:0` → `LOSS_REGISTER_SCROLL_MIN_HEIGHT_0` 变 0；提交按钮被移出容器 → `LOSS_REGISTER_LAST_ACTION_IN_SCROLL` 变 0；点击未触发「请选择丢失的乐器」校验（或误发 `POST /api/instruments/:id/lost`）→ `LOSS_REGISTER_LAST_ACTION_CLICK_OK` 变 0；页首被卷进容器 → `LOSS_REGISTER_HEADER_OUTSIDE` 变 0；守卫恒真 → 两条负例 token 变 0；vitest 失败 → `LOSS_REGISTER_VITEST_EXIT` 非 0; observed: red baseline: LOSS_REGISTER_SCROLL_*=0 before the fix; the guard rejects a container that keeps overflowY but drops minHeight:0 (LOSS_REGISTER_NO_MIN_HEIGHT_RED=1)
- R4: PASS; negative: 薄壳无法渲染共用页（关键控件缺失）→ 对应 `WEAPP_SHELL_*_RENDER` 变 0；薄壳 import 路径被改成 weapp 独立副本 → 同上；vitest 失败 → `WEAPP_SHELL_VITEST_EXIT` 非 0; observed: red baseline: WEAPP_SHELL_*_RENDER=0 while the containers were missing (the shells still compiled, proving the token tracks the shared page contract, not shell existence)
- R5: PASS; negative: fix range 触碰 `frontend-mobile/src/pages-weapp/**`（哪怕加同一行样式）→ `WEAPP_FILES_CHANGED` 大于 0；改写既有夹具 → `SMOKE_2615_MODIFIED` 大于 0；新用例未新增 → `SMOKE_3375_ADDED` 变 0；runner 未新增 → `VERIFY_SCRIPT_ADDED` 变 0; observed: static diff is falsifiable: touching pages-weapp/** would make WEAPP_FILES_CHANGED>0 and editing the #2615 fixture would make SMOKE_2615_MODIFIED>0 (both measured 0 here)
- R6: PASS; negative: 改动页面结构/文案/testid 导致 #2615 夹具失败 → `SMOKE2615_VITEST_EXIT` 非 0（修前基线若已红则 `PRECONDITION_FAIL`，不得改夹具）; observed: the fixture is not modified in the fix range (SMOKE_2615_MODIFIED=0 in R5), so a green R6 cannot come from weakening the assertions
- R7: PASS; negative: 引入未定义标识符 → `ESLINT_NOUNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；漏 lint 某个改动文件 → `ESLINT_FILES` 小于 3; observed: ESLINT_NOUNDEF counts no-undef occurrences only; a missing file or an undefined identifier flips it above 0 and ESLINT_EXIT non-zero

### Matrix n/n

- R1 丢失记录列表：滚动容器三件套 + 记录行末位可点 + 页首在容器外 + 两条自证伪负例（jsdom 真实 render( + fireEvent + screen + DOM） — PASS (docs/evidence/3375/R1-loss-manage.txt)
- R2 丢失记录详情：滚动容器三件套 + 「恢复上架」末位可点（点击展开恢复表单）+ 页首在容器外 + 两条负例（jsdom render( + fireEvent + screen） — PASS (docs/evidence/3375/R2-loss-detail.txt)
- R3 登记丢失：滚动容器三件套 + 「提交丢失登记」末位可点（点击触发就地校验）+ 页首在容器外 + 两条负例（jsdom render( + fireEvent + screen） — PASS (docs/evidence/3375/R3-loss-register.txt)
- R4 weapp 薄壳仍能渲染同一共用页（3 个薄壳 × 关键控件在场 + 容器 testid 在场；jsdom render(） — PASS (docs/evidence/3375/R4-weapp-shell.txt)
- R5 weapp 副本零改动 + 既有夹具零改写 + 新用例/runner 已新增（evidence_type: static） — PASS (docs/evidence/3375/R5-neutral.txt)
- R6 既有 #2615 渲染夹具全绿（原文件未改，jsdom render( 套件单文件运行） — PASS (docs/evidence/3375/R6-smoke-2615.txt)
- R7 变更产品文件 ESLint no-undef 0（evidence_type: static） — PASS (docs/evidence/3375/R7-eslint.txt)
- total: 7/7 rows PASS

### Provenance

- build: 1.0.a3b110afb895
- commit: a3b110afb895c3e836d03d74bec7232a306a00b6
- dirty: false
- plan_sha256: 3a61bbe7e265c4fbbef1eb4a19f32b00f8a08227e6bfd9ac61751b720cbb1197
- head: 35d8b188f50c888d9db5a5e1ef26b0028ac1c8a3

### Conclusion

- 结论：3 个乐器报损页的滚动容器补齐显式三件套（`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`，另加 `WebkitOverflowScrolling:'touch'`）与唯一 `data-testid`；页首标题条、根层 `100vh`、卡片/文案/字段/顺序、`scrollY`/`onScrollToLower` 逐字未动。
- 红绿实证：先在未改产品代码的树上跑新用例 → 3 页 `*_SCROLL_*`/`*_LAST_ACTION_*`/`*_HEADER_OUTSIDE` 全 0（红绿日志本地留存，未入库）；改后全 1，且每页两条等价容器负例常驻判假。
- weapp 中性：`git diff --name-only <merge-base>..HEAD -- frontend-mobile/src/pages-weapp` 为 0，3 个薄壳仍能渲染同一共用页（R4）；既有的 `frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx` 未改且全绿（R5/R6）。
- 编译冒烟：`backend/` 下 `go build ./...` exit 0（本单无后端改动）。
- 风险：jsdom 不做布局，像素级「能滚到并点」由验收阶段的人力回执承接（Decision Lock D9）；`onScrollToLower` 在 H5 不触发属 #3372，本单未触碰。
- 未决项：无。全量 `go test ./...` / 全量 `npm run smoke` / `npm run build:weapp` 由 Gate-Board #2450 批次承担（D6）。
