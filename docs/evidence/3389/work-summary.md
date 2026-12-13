## Work Summary

### Build & Gate

- evidence: `docs/evidence/3389/evidence.json`
- build: 1.0.774e19453bb9
- commit: 774e19453bb9a2e3f577551afb82332d030bba67
- dirty: false
- gate: PASS (pre-ready-3389.json @ 20261213-143611)
- evidence rows: 7/7 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3389/R1-path-param-render.txt |
| R2 | PASS | docs/evidence/3389/R2-missing-id.txt |
| R3 | PASS | docs/evidence/3389/R3-query-form.txt |
| R4 | PASS | docs/evidence/3389/R4-eslint.txt |
| R5 | PASS | docs/evidence/3389/R5-h5-build.txt |
| R6 | PASS | docs/evidence/3389/R6-smoke.txt |
| R7 | PASS | docs/evidence/3389/R7-weapp-probe.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 修前形态（`:id` 直挂组件）→ `R1_DETAIL_RENDERED` 变 `0`；接线丢失 → `R1_ROUTE_WIRED` 变 `0`；负例不再判红 → `R1_NAIVE_PATH_FORM_RED` 变 `0`; observed: 常驻负例 R1_NAIVE_PATH_FORM_RED=1：同一夹具、同一路径下修前形态（`:id` 直挂组件）请求数为 0、DOM 无 SN（落到终止态而非详情），证明正向断言依赖路由层兼容而非恒真
- R2: PASS; negative: 恢复修前 `if (!id) return` → `R2_NO_SPINNER` 变 `0`；负例不再转圈 → `R2_NAIVE_SPINNER_RED` 变 `0`; observed: 常驻负例 R2_NAIVE_SPINNER_RED=1：修前 effect 形态（早退 + loading 恒 true）在同一入口仍转圈且不出现「乐器不存在」，证明终止态断言由本次修复产生
- R3: PASS; negative: canonical 路由被改成重定向 → `R3_CANONICAL_NOT_REDIRECT` 变 `0`；`/staff/instrument/new` 接线被改 → `R3_NEW_ROUTE_IS_FORM` 变 `0`；query 形态失效 → `R3_QUERY_FORM_LOADS` 变 `0`; observed: 三个断言均取自真实路由表（`frontend-mobile/src/App-H5.jsx`）解析结果与真实渲染：去掉 canonical 路由或改挂重定向会直接使 R3_CANONICAL_NOT_REDIRECT/R3_QUERY_FORM_LOADS 变 0（`discoverH5Routes()` 不带任何默认值）
- R4: PASS; negative: 漏 import → `R4_ESLINT_NO_UNDEF` 非 `0`；少 lint 一文件 → `R4_ESLINT_FILES` 变 `2`; observed: 文件数由 JSON 输出里 `"filePath"` 出现次数计得（3），少传一个路径即判红；`no-undef` 为 error 级（eslint.config.mjs），漏导入必然命中
- R5: PASS; negative: 构建失败 → `R5_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22）; observed: 退出码直接取自 `npm run build`；另打印 `R5_DIST_INDEX` 证明产物真实生成，避免「空跑 exit 0」被当作通过
- R6: PASS; negative: 既有用例回归 → `R6_SMOKE_EXIT` 非 `0`；新用例未收录 → `R6_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；出现 failed → `R6_SMOKE_FAILED_TOKENS` 非 `0`; observed: 通过文件数取汇总行 `Test Files N passed` 的 N（71 > 0），失败数取 `N failed` 求和（0）；两者都由真实汇总解析，不是常量
- R7: PASS; negative: 引入原生 `div/img/button` → `R7_WEAPP_NATIVE_TAGS` 非 `0`；页面未进构建 → `R7_WEAPP_PAGE_BUNDLE` 变 `0`; observed: 探针在本次构建产物上执行（非缓存目录比对）；页面产物存在性按绝对路径 `-f` 判定，默认 0（缺失即判红）

### Matrix n/n

- R1 路径参数形态 /staff/instrument/<id> 经路由层兼容后加载出该乐器详情；App-H5 接线指向 PathParamRedirect — PASS (docs/evidence/3389/R1-path-param-render.txt)
- R2 缺 id 不再永久加载：/staff/instrument（无 query）与 /staff/instrument/（空段）落到终止态 — PASS (docs/evidence/3389/R2-missing-id.txt)
- R3 唯一 query 形态不回退：?id= 仍加载详情；/staff/instrument/new 仍映射表单（静态段未被 :id 抢占）；canonical 路由仍是组件本体（不是重定向） — PASS (docs/evidence/3389/R3-query-form.txt)
- R4 三个改动源文件 ESLint no-undef 为 0 — PASS (docs/evidence/3389/R4-eslint.txt)
- R5 H5 生产构建（Vite npm run build）通过：main.jsx → App-H5.jsx 路由表可编译 — PASS (docs/evidence/3389/R5-h5-build.txt)
- R6 冒烟全量回归通过（jsdom render( 全量用例，含本单新增用例） — PASS (docs/evidence/3389/R6-smoke.txt)
- R7 weapp 构建通过、产物无原生 HTML 交互标签、staff-instrument-detail 产物存在（共享 jsx 的 Taro 编译不回退） — PASS (docs/evidence/3389/R7-weapp-probe.txt)
- total: 7/7 rows PASS

### Provenance

- build: 1.0.774e19453bb9
- commit: 774e19453bb9a2e3f577551afb82332d030bba67
- dirty: false
- plan_sha256: da0ef75cbc689d7d4515fc81025c2ef5249caa38c95ec618f6bb2dc4b78a668a
- head: 26d36343cbbc1568103f1ed99101eb2307198d6b

### Conclusion

- 结论：`/staff/instrument/:id` 不再停留「加载中...」——路径参数由 H5 路由层 `PathParamRedirect` 归一为唯一 query 形态（`?id=`），缺 id 入口落到既有「乐器不存在」终止态；应用内 query 跳转与 `/staff/instrument/new` 静态段零回退。
- 风险：weapp 侧只做构建 + 产物探针（D6），真机视觉/手势不在本单；其余 7 条同类路径参数路由由 #3390 承接（D5），未在本单扩面。
- 未决项：无。后端零改动，无迁移、无新增端点，`docs/spec/ui/ui.md` 路由集合不变（D7）。
- 全量 gate：`bash scripts/gate.sh` 在干净 worktree 运行，HEAD 失败集是 `origin/develop` 基线的子集（均为既有环境失败，非本单引入）。

### 契约三向核对

- Plan/API 契约：本单**不新增、不修改任何端点**，前端仅消费既有 `GET /api/instruments/:id` 与 `GET /api/instruments/:id/activity-log`（计划 Input Truth 已用 `scripts/api-endpoint-check.sh` 核对 `OK=2 UNKNOWN=0`），`backend/**` 零 diff。
- 文档侧：`docs/spec/ui/ui.md`（:191/:223）已把 `/staff/instrument/:id` 登记为该页路由，本单保留该路由并使其真正可用，故文档无需变更（D7）；`docs/cases/h5-weapp-differences.md` 无需新增差异条目（weapp 参数形态与环境未变）。
- handler/前端侧：改动只落在 H5 路由层与共享页面缺参终止态，契约字段（`id` 读取来源）由 `useSearchParams` 扩展为「路由层先归一」，对 weapp 端与既有调用方保持同一契约。
