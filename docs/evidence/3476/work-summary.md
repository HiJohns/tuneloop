## Work Summary

### Build & Gate

- evidence: `docs/evidence/3476/evidence.json`
- build: 1.0.15f0d486c169
- commit: 15f0d486c16910cf326bcfa94146b435e87dd828
- dirty: false
- gate: not recorded (docs/evidence/3476/pre-ready-3476.json absent)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3476/R1-static-guard.txt |
| R2 | PASS | docs/evidence/3476/R2-h5-render.txt |
| R3 | PASS | docs/evidence/3476/R3-weapp-build.txt |
| R4 | PASS | docs/evidence/3476/R4-regression.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 页面层残留 `overflowX` 或 `overflow-x-auto` → HITS/VIOLATIONS 非 0；守卫漏检旧写法或坏 root 不 exit 2 → selftest token 失配；基线 StaffOrders 本来合规 → BASE_GUARD_RED 失配; observed: 红夹具 tmp/r1-bad 同时含 legacy.jsx（overflow-x-auto）与 inline.jsx（overflowX: 'auto'），守卫实测 exit 1、OVERFLOWX_HITS=1、OVERFLOW_X_AUTO_HITS=1、PAGE_OVERFLOW_VIOLATIONS=2；坏 root 实测 exit 2；基线 origin/develop 的 StaffOrders.jsx 实测 exit 1 且 overflow-x-auto 命中 1；页面残留或守卫漏检会使对应 token 失配
- R2: PASS; negative: 容器回退为普通 View 或未带 `scrollX` → CONTAINER/CONTRACT 失配；chips 缺项或残留 `overflow-x-auto` → CHIPS_COUNT/PLAIN_OVERFLOW_X_AUTO 失配；点击 chip 未改筛 → CHIP_CLICK_REQUESTS 失配；渲染抛错 → RENDER_ERRORS 非 0; observed: 用例内断言 DOM 不含 overflow-x-auto（计数 0）、点击前后请求增量精确为 1 次 status=in_lease、chips 文案集合逐项等于 8 项且 window error/unhandledrejection/console.error 计数 0；任一条件不满足即 token 失配或 vitest 失败（RENDER_TEST_EXIT 非 0）
- R3: PASS; negative: `build:weapp` 失败或复用旧 dist → BUILD_EXIT/PAGE_JS_PRESENT 失配；产物仍为 `overflow-x-auto` 或无 `scrollX` → 对应 token 失配；weapp 构建链 alias shim 或出现原生 HTML 标签 → SHIM_ALIAS/NATIVE_HTML_WXML 非 0; observed: 构建前 rm -rf dist-weapp 强制 fresh build；页面 JS 缺失时 PAGE_JS_PRESENT=0 且 OVERFLOW_X_AUTO 兜底非 0；产物缺失/旧写法或无 scrollX 会使对应 token 失配；wxml 命中原生标签或 config alias 会输出非 0
- R4: PASS; negative: 既有触底分页或 scrollX 契约用例失败 → EXISTING_RENDER_EXIT 非 0；为适配本单改动既有用例 → UNCHANGED 失配；少跑一个文件 → TESTS 失配; observed: 既有用例失败时 EXISTING_RENDER_EXIT 非 0；git diff --name-only 命中任一既有用例文件时 EXISTING_RENDER_UNCHANGED=0；文件缺失/少跑时 EXISTING_RENDER_TESTS 失配

### Matrix n/n

- R1 页面层 overflowX / overflow-x-auto 静态守卫清零 + 红绿 selftest + 基线红样（evidence_type: static，Owner/Architect 豁免见 D3） — PASS (docs/evidence/3476/R1-static-guard.txt)
- R2 H5 渲染：StaffOrders 子筛选 chips 行由 <ScrollView scrollX> 承载，契约生效、8 chips 全渲染、点击「租赁中」改筛（jsdom render( + fireEvent + DOM） — PASS (docs/evidence/3476/R2-h5-render.txt)
- R3 weapp 构建产物：fresh build:weapp 成功、staff-orders 产物携带 scrollX、无 overflow-x-auto、无原生 HTML 标签（evidence_type: static，Owner/Architect 豁免见 D3） — PASS (docs/evidence/3476/R3-weapp-build.txt)
- R4 既有 jsdom render 用例回归（#3372 触底分页 + #3381 scrollX 契约），既有用例文件零改动 — PASS (docs/evidence/3476/R4-regression.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.15f0d486c169
- commit: 15f0d486c16910cf326bcfa94146b435e87dd828
- dirty: false
- plan_sha256: 6ca762ba6c0392e2d4bb684ae597aa82dc1149575eaea7dfbcf90535b6930c1f
- head: 15f0d486c16910cf326bcfa94146b435e87dd828

### Conclusion

- 结论：`frontend-mobile/src/pages/StaffOrders.jsx` 子筛选 chips 行已从 `<View className="flex gap-2 overflow-x-auto">` 迁移为 `<ScrollView scrollX>` + 内层 `<View className="flex gap-2 whitespace-nowrap">`，chips 文案/顺序/点击逻辑与纵向 `ScrollView scrollY` 不变；新增 `scripts/check-page-horizontal-overflow.sh` 守卫页面层 `overflowX` 与 `overflow-x-auto`/`overflow-x-scroll`（含注释剥离、红绿 selftest、坏 root exit 2）。
- 红绿与回归：真实页面目录 128 文件 0 违规；红夹具两类命中各 1 共 2 违规 exit 1、绿夹具 exit 0、坏 root exit 2、基线 `frontend-mobile/src/pages/StaffOrders.jsx` 命中 1 exit 1；H5 jsdom render 断言 `[data-scroll-x="1"]` 契约、8 chips、点击「租赁中」发出 `status=in_lease` 请求；weapp fresh build 产物含 `scrollX` 且无 `overflow-x-auto`、无原生 HTML 标签；既有 #3372/#3381 用例零改动全绿。
- 同类路径对称扫描：`git grep -n -E 'overflowX|overflow-x-(auto|scroll)' -- frontend-mobile/src/pages` 0 命中；`pages-weapp/**` 按计划 D2 明确不扫描/不改（无横向 chips 容器）。
- checks：applied = light-heavy.md、verification-matrix.md、plan-completeness.md、diag-feasibility.md、fn-contract-check.md；WARN:CHECK_UNKNOWN_TAG followup:acceptance、WARN:CHECK_UNKNOWN_TAG scope:mobile；WARN:CHECK_CAP dropped 18 个可选模块（均未读取）。
- 风险/未决项：静态守卫为行级词法扫描（动态拼接类名/CSS 文件不覆盖）；R3 只证明 fresh 构建产物，不主张 weapp 真机滚动观感；ESLint 对改动文件 0 error（StaffOrders 存量 warning 不影响 no-undef=0）。

*Model: DeepSeek V4.1 Flash 1214*
