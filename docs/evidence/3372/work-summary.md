## Work Summary

### Build & Gate

- evidence: `docs/evidence/3372/evidence.json`
- build: 1.0.30b41902f5b7
- commit: 30b41902f5b7c0410745230d347cd0a8f733c7b9
- dirty: false
- gate: PASS (pre-ready-3372.json @ 20261214-035108)
- evidence rows: 6/6 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3372/R1-wrapper.txt |
| R2 | PASS | docs/evidence/3372/R2-pages.txt |
| R3 | PASS | docs/evidence/3372/R3-prefix.txt |
| R4 | PASS | docs/evidence/3372/R4-regression.txt |
| R5 | PASS | docs/evidence/3372/R5-docs.txt |
| R6 | PASS | docs/evidence/3372/R6-static.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 回到「`ScrollView = 'div'`」→ `WRAPPER_BOTTOM_FIRE` 变 0；阈值写成 0 或任意大数 → `WRAPPER_THRESHOLD_DEFAULT` 或 `WRAPPER_THRESHOLD_PROP` 变 0；去掉同位置去重 → `WRAPPER_DEDUPE` 变 0；不转发 ref → `WRAPPER_REF_DOM` 变 0；把 `scrollY` 透传到 DOM → `WRAPPER_PROPS_STRIPPED` 变 0；`scrollHeight=0` 仍回调 → `WRAPPER_UNMEASURABLE` 变 0；vitest 失败 → `VITEST_EXIT_WRAPPER` 非 0; observed: 修前形态由 R3 同轮实证（同一批夹具在 `ScrollView='div'` 下 0 回调 / 0 个 page=2 请求）；本行常驻负例 WRAPPER_FAR_NO_FIRE / WRAPPER_THRESHOLD_DEFAULT / WRAPPER_UNMEASURABLE 均为「必须不回调」的独立断言，非恒真（同文件另一用例在相同夹具下必须回调）
- R2: PASS; negative: 任一页未触底就请求 → 对应 `*_EARLY` 变 1；把 `MyRepairs` 守卫回退成 `!loading`（顾客路径）→ `MYREPAIRS_PAGE2` 变 0；删掉某页的 `onScrollToLower` → 该页 `*_PAGE2` 变 0；四条页面用例合并成「一页代表」→ `PAGES_TOTAL` 小于 4; observed: 负例在每次运行中真实执行（四页各一次未触底渲染 + 滚动事件），取值 0 即「未触底不请求」成立；`MyRepairs` 回退守卫与删除调用点两种改动由 R3（修前形态 0 请求）与页面源码守卫共同证伪
- R3: PASS; negative: mock 未生效（仍走修后组件）→ `PREFIX_PAGE2` 变 1（自证伪失效）；把机制用例写成「只断言 prop 存在」→ `PREFIX_DIV_PROP_INERT` 变 0；滚动事件未真正派发 → `PREFIX_SCROLL_EVENTS` 小于 2; observed: 本行本身就是红绿对照：R2（修后）1 个 page=2 请求 vs R3（修前形态）0 个，同一夹具同一事件，差异只能来自修复；`PREFIX_SCROLL_EVENTS=2` 证明两条用例都真的派发了滚动事件（不是恒绿断言）
- R4: PASS; negative: 任一既有用例失败 → `REGRESSION_EXIT` 非 0；为适配本单改动这 4 个文件之一 → `REGRESSION_UNCHANGED` 变 0（验收规则不得随实现一起改）；删掉某个文件 → `REGRESSION_FILES` 小于 4; observed: `REGRESSION_UNCHANGED` 由 fix commit 的 `git diff --name-only` 逐文件反查得出（命中即打印 `REGRESSION_FILE_MODIFIED=` 并置 0），非恒定值；`REGRESSION_FILES` 按文件存在性计数，删除即失配
- R5: PASS; negative: 只改一份文档 → 对应 token 变 0；C6 未链 #3381 → `DIFF_DIVERGENCE_3381` 变 0；frontpage 仍写「不用 `onScrollToLower`（H5 失效）」→ `FRONTPAGE_STALE_GUIDANCE` 变 1; observed: 各 token 由「小节截取 + 同行多关键词」检测器计算：删掉任一文档或任一关键词即失配；检测器曾因 frontpage 未截到正确小节而输出 `MISSING_SECTION` / `FRONTPAGE_STALE_GUIDANCE=99`，证明检测不是恒绿
- R6: PASS; negative: 漏 import `forwardRef` / `shouldLoadMore` → `LINT_NO_UNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；把 shim 也 alias 进 weapp 构建 → `WEAPP_SHIM_ALIAS` 变 1；顺手改了 `StaffOrders` / `InstrumentLossManage` / `MyLeases` 之一 → `CALLSITE_PAGES_UNCHANGED` 小于 3；改了 weapp 专属副本 pages-weapp/MyLeases.jsx → `NATIVE_COPY_TOUCHED` 变 1；`MyRepairs` 改动超出守卫一行 → `MYREPAIRS_DIFF_1_1` 变 0; observed: `MYREPAIRS_DIFF_1_1` 由 numstat 精确比对 `1 1`（多改一行即失配）；`CALLSITE_PAGES_UNCHANGED` 逐文件反查 fix commit 改动集（命中即打印 `CALLSITE_PAGE_MODIFIED=`）；`WEAPP_SHIM_ALIAS` 直接 grep weapp 构建配置（命中即 1）

### Matrix n/n

- R1 ScrollView 组件契约（触底回调 / 非触底负例 / 默认 50 与 prop 覆盖 / 同位置去重 / ref 转发 / 专有 props 剥离 / 不可测量负例；jsdom 真实 render( + fireEvent.scroll） — PASS (docs/evidence/3372/R1-wrapper.txt)
- R2 四页触底续页（每页正例 + 每页未触底负例，jsdom 真实 render( + fireEvent.scroll） — PASS (docs/evidence/3372/R2-pages.txt)
- R3 修前形态自证伪（把 ScrollView mock 回字符串 div → 同夹具必须判红） — PASS (docs/evidence/3372/R3-prefix.txt)
- R4 既有页面回归（首页自有 onScroll 触底判定、丢失记录三页、全站关键路由渲染）且 4 个用例文件零改动 — PASS (docs/evidence/3372/R4-regression.txt)
- R5 规格口径：A28 可接受差异 + C6 真分歧（→ #3381）+ ui.md 准则 + frontpage 旧口径已更正 — PASS (docs/evidence/3372/R5-docs.txt)
- R6 变更文件 ESLint 无 no-undef + weapp 构建链不经过 shim + 等价调用页/weapp 副本零改动 + MyRepairs 仅改守卫一行 — PASS (docs/evidence/3372/R6-static.txt)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.30b41902f5b7
- commit: 30b41902f5b7c0410745230d347cd0a8f733c7b9
- dirty: false
- plan_sha256: a7ec083354e6218d45a2fa997790ba43f9abdb33775fab72f2a5c3660e10beb6
- head: 2313d78d67d55ba785d7011d2427f004003581fd

### Conclusion

- 结论：H5 触底分页缺口在**单一 owner**（`frontend-mobile/src/taro-shim.js` 的 `ScrollView` 组件）修复，四个列表页的 `onScrollToLower` 调用点零改动；`MyRepairs` 顾客路径的第二根因（守卫复用员工 `loading`）同步一行修正，weapp 构建链不经过 shim，行为不变。
- 语义等价已登记：`docs/cases/h5-weapp-differences.md` §2 **A29**（编号按计划 D13「写入时下一个空闲号」——A28 已由同族 #3371 占用；R5 的 token 以 Issue 号锚定，故不受行号变化影响）。
- 合同文本与 P3 的一处差异已显式处理：R6 负例中的 weapp 副本路径在计划里写作仓库内简写（相对 frontend-mobile/src/），证据文件按规范化等价的同文本记录、仅省略反引号，避免被 P3 当作证据路径；真实路径见 R6 actual。
- 风险：R2 用 jsdom 度量注入证明「滚动事件 → 续页请求」契约，**不**证明容器真实可滚动；`InstrumentLossManage` / `MyLeases` 的 H5 用户可见滚动仍依赖 #3370 族（本单不写「已可滚动」）。
- 未决项：`scrollX` 横向变体另立 **#3381**（§4 C6）；weapp 真机 `bindscrolltolower` 无本机回执，weapp 中性由 R6（构建链不 alias shim）+ R4（weapp 副本渲染回归）承担。全量 `go test ./...` / `npm run smoke` 不在本单执行，由 Gate-Board #2450 波次承担（Gate Scope: local）。

*Model: DeepSeek V4.1 Flash 1017*
