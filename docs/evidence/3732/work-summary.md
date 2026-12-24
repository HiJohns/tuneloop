## Work Summary

### Build & Gate

- evidence: `docs/evidence/3732/evidence.json`
- build: 1.0.fd21d450b717
- commit: fd21d450b71793bae599ea1fd177dec331474225
- dirty: false
- gate: not recorded (docs/evidence/3732/pre-ready-3732.json absent)
- evidence rows: 6/6 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3732/R1-backend-order-prefix.txt |
| R2 | PASS | docs/evidence/3732/R2-h5-search-list.txt |
| R3 | PASS | docs/evidence/3732/R3-weapp-layout-search.txt |
| R4 | PASS | docs/evidence/3732/R4-prefix-pagination.txt |
| R5 | PASS | docs/evidence/3732/R5-regression-build.txt |
| R6 | PASS | docs/evidence/3732/R6-docs-static.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 前缀被忽略/当子串返回中间匹配、通配符未转义匹配全量、order_no 前缀失效、page 重复/漏项、`status` 与 prefix 不协同、`keyword` 语义被改、go build 或测试非 0 → 对应 token 非期望值即 FAIL; observed: runner fails when prefix returns mid-string match or all rows, wildcards unescaped, order_no prefix/case fails, pagination duplicates/skips, status+prefix not combined, keyword semantics changed, or go build/test nonzero; none observed
- R2: PASS; negative: 搜索仍跳详情/详情探针出现、未发 order_prefix 请求、未过滤子串卡片、空输入发请求、清空未恢复列表、状态筛选丢失 order_prefix、vitest 非 0 → 对应 token 非期望值即 FAIL; observed: runner fails when search still navigates to detail, no order_prefix request, mid-string results leaked, blank input triggers request, clear does not restore, status filter loses order_prefix, or vitest nonzero; none observed
- R3: PASS; negative: 搜索栏行/输入容器/输入框/按钮 style 契约任一缺失（缺 flexShrink/minWidth/boxSizing/固定高度/内边距/黑底）、weapp 搜索调用 navigateTo 或未发 order_prefix 请求、空白触发请求、vitest 非 0 → 对应 token 非期望值即 FAIL; observed: runner fails when row/input-wrap/input/button inline style contract is missing (flexShrink/minWidth/boxSizing/height/padding/black bg), weapp search calls navigateTo or sends no order_prefix request, blank input requests, or vitest nonzero; none observed
- R4: PASS; negative: 首屏双发、后续页丢 order_prefix/status、分页重复或漏项、混入非前缀订单、vitest 非 0 → 对应 token 非期望值即 FAIL; observed: runner fails when first page double-fires, later pages drop order_prefix/status, pagination duplicates/skips, non-prefix orders leak, or vitest nonzero; none observed
- R5: PASS; negative: ESLint/no-undef 非 0、回归失败或少于 5 文件、H5/weapp 构建失败或复用旧 dist、页面 JS 缺失、wxml 含原生 HTML、旧 3702 详情导航断言残留、weapp confirm 接线缺失 → 对应 token 非期望值即 FAIL; observed: runner fails when ESLint/no-undef nonzero, regression fails or fewer than 5 files, H5/weapp build fails or reuses old dist, page JS missing, wxml raw HTML found, old 3702 nav assertions remain, or weapp confirm wiring missing; none observed
- R6: PASS; negative: 任一核心文档未同步（缺前缀匹配/不跳转详情/清空恢复/可收缩布局/order_prefix/keyword 兼容说明）、基线红样不成立、端点未注册 → 对应 token 非期望值即 FAIL; observed: runner fails when any core doc assertion is 0 (prefix/no-detail/clear-restore/shrinkable/order_prefix/keyword compat), baseline red sample not established, or endpoint not registered; none observed

### Matrix n/n

- R1 后端 GET /api/warehouse/orders 新增 order_prefix 头部前缀匹配（id/order_no、大小写不敏感、通配符转义）、total 与分页同口径、状态协同、既有 keyword 语义不变 — PASS (docs/evidence/3732/R1-backend-order-prefix.txt)
- R2 H5 搜索按 order_prefix 请求列表且不跳详情：按钮/Enter 均触发、结果仅显示匹配订单、空白不触发、清空恢复原状态列表、状态子筛与关键字协同 — PASS (docs/evidence/3732/R2-h5-search-list.txt)
- R3 weapp 搜索栏布局契约（行 flex/输入容器可收缩/输入框 border-box/按钮固定高度不收缩黑底完整）+ 按钮搜索前缀请求且不 navigateTo + 空白不触发 — PASS (docs/evidence/3732/R3-weapp-layout-search.txt)
- R4 前缀搜索结果触底分页协同：首屏单发、page1→page2→page3 均携带同一 order_prefix 与 active 状态集合、45 条唯一不重复、无子串混入 — PASS (docs/evidence/3732/R4-prefix-pagination.txt)
- R5 回归与构建：变更文件 ESLint no-undef=0；新测试+被翻转 3702 测试+既有 3 个员工订单测试全部通过；旧 3702 详情导航断言清除；weapp confirm 接线保留；fresh build:h5/build:weapp 成功；weapp 页面产物存在且 wxml 无原生 HTML 标签 — PASS (docs/evidence/3732/R5-regression-build.txt)
- R6 核心文档同步：ui.md 搜索栏/样式契约、api.md order_prefix 参数与 keyword 兼容说明；基线旧口径红样与端点注册表断言 — PASS (docs/evidence/3732/R6-docs-static.txt)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.fd21d450b717
- commit: fd21d450b71793bae599ea1fd177dec331474225
- dirty: false
- plan_sha256: b4943b16c288de96d0d28a4c5b64790f81bd30747470ea14ba8bbeb6c5a10a45
- head: fd21d450b71793bae599ea1fd177dec331474225

### 契约三向核对

- Plan/API：Accepted Plan 锁定 `GET /api/warehouse/orders` 新增 `order_prefix`（`orders.id::text` 与 `orders.order_no` 头部匹配、大小写不敏感、`%`/`_`/`\` 字面量转义、空值忽略、与 `status`/`keyword` 同时出现 AND）；已同步 `docs/spec/api/api.md` §6.13，保留既有 `keyword` 包含匹配语义不变。
- Handler：`backend/handlers/warehouse.go` 的 `ListOrders` 在 `keyword` 过滤之后、`Count` 之前追加 `order_prefix` 过滤，作用于 total 与分页 list；不新增/修改路由、权限组或响应结构。
- Frontend/UI：`frontend-mobile/src/pages/StaffOrders.jsx` 维护 `activeKeyword`、`buildOrdersUrl` 携带 `order_prefix`、`useEffect`/`loadMore` 依赖同步；搜索按钮/Enter/子筛协同、空输入不请求、清空恢复、剥离开头可选 `#`；搜索栏行/输入容器/输入框/按钮用显式 inline style 锁定布局；`docs/spec/ui/ui.md` §3.12 同步前缀匹配、不跳详情、清空恢复与可收缩布局口径。
- 核对结果：Plan / API 文档 / handler / frontend / UI 文档口径一致，由 R1（Go 定向测试）、R2–R4（jsdom render 交互/分页）、R5（回归/构建/wxml 探针/旧断言清除）、R6（文档与端点静态断言）覆盖。

### Conclusion

- 结论：`GET /api/warehouse/orders` 新增 `order_prefix` 头部前缀匹配（id/order_no、大小写不敏感、通配符字面量转义）且保留 `keyword` 语义；员工订单管理搜索栏按前缀请求列表、不跳详情、空值不提交、清空恢复、与状态筛选/触底分页协同，并以显式 inline style 修复 weapp/H5 排版。
- 风险：R3 为 jsdom inline style 契约断言（不主张真机像素截图），weapp 真机视觉由验收阶段人工确认；R5 为静态/构建证据（Owner 豁免 D7），不替代 R2/R3/R4 的真实 `render(` 交互证据。
- 未决项：无（真机视觉确认属 Out of Scope 的人工验收项）。
- 检查模块：selector 返回并读取 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`；`WARN:CHECK_UNKNOWN_TAG api` 与 `WARN:CHECK_CAP dropped=...` 为选择器诊断（端点表已内联校验）。
