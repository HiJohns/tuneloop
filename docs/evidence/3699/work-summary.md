## Work Summary

### Build & Gate

- evidence: `docs/evidence/3699/evidence.json`
- build: 1.0.d37d0d738edf
- commit: d37d0d738edf24ef1b1818ce7fffe47585c5f6c7
- dirty: false
- gate: not recorded (docs/evidence/3699/pre-ready-3699.json absent)
- evidence rows: 5/5 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3699/R1-backend-status-filter.txt |
| R2 | PASS | docs/evidence/3699/R2-frontend-pagination-render.txt |
| R3 | PASS | docs/evidence/3699/R3-regression-lint.txt |
| R4 | PASS | docs/evidence/3699/R4-weapp-build.txt |
| R5 | PASS | docs/evidence/3699/R5-docs-sync.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 多状态未过滤/total 非过滤后数量/单值不兼容/负例返回 paid/go build 或测试非 0 → 对应 token 非期望值即 FAIL; observed: runner fails when multi-state filter/total/single compatibility/negative case/build/test token differs from expected; none observed
- R2: PASS; negative: 无 status 或状态缺失/首屏重复请求/分页漏重/无完成全部 chip/竞态泄漏/失败后跳页/渲染错误/vitest 非 0 → 对应 token 非期望值即 FAIL; observed: runner fails on missing/wrong status param, duplicate page1, page dedupe fault, missing completed all chip, stale race leak, page3 skip, render error, or vitest nonzero; none observed
- R3: PASS; negative: ESLint 失败或 no-undef>0；既有 #3372/#3476 回归失败或未跑满 2 文件 → 对应 token 非期望值即 FAIL; observed: runner fails on ESLint nonzero, no-undef>0, regression nonzero, or regression file count != 2; none observed
- R4: PASS; negative: H5/weapp 构建失败或复用旧 dist；staff-orders 页面 JS 缺失；wxml 含原生 HTML 标签 → 对应 token 非期望值即 FAIL; observed: runner fails on H5/weapp build nonzero, missing staff-orders page JS, or weapp raw HTML count>0; none observed
- R5: PASS; negative: 任一核心文档未同步/路由未注册 → 对应 token 为 0 即 FAIL; observed: runner fails when api.md/ui.md doc assertions or endpoint registry assertion return 0; none observed

### Matrix n/n

- R1 后端 GET /api/warehouse/orders 支持逗号分隔多状态、单值兼容、total 同口径、分页稳定排序 — PASS (docs/evidence/3699/R1-backend-status-filter.txt)
- R2 员工订单 active 全状态 CSR 请求 + 分页去重 + 首屏单发 + 已完成全部 chip + 旧请求竞态/失败重试 — PASS (docs/evidence/3699/R2-frontend-pagination-render.txt)
- R3 变更文件 ESLint no-undef=0 + 既有员工订单 render 回归（#3372 触底分页 + #3476 chips scrollX） — PASS (docs/evidence/3699/R3-regression-lint.txt)
- R4 fresh H5 + weapp 构建成功、staff-orders 页面产物存在、weapp wxml 无原生 HTML 交互/媒体标签 — PASS (docs/evidence/3699/R4-weapp-build.txt)
- R5 核心文档同步（api.md 多状态口径、ui.md 状态范围）与端点注册表静态断言 — PASS (docs/evidence/3699/R5-docs-sync.txt)
- total: 5/5 rows PASS

### Provenance

- build: 1.0.d37d0d738edf
- commit: d37d0d738edf24ef1b1818ce7fffe47585c5f6c7
- dirty: false
- plan_sha256: 665a0a5fb1817a2023a050e3c5a4ee50bfef20e8f2c282f8cdc0c9960dd474b4
- head: d37d0d738edf24ef1b1818ce7fffe47585c5f6c7

### 契约三向核对

- Plan/API：Accepted Plan 锁定 `GET /api/warehouse/orders` 的 `status` 支持逗号分隔多状态、单值兼容、`total` 与分页 `data.list` 同口径、稳定排序 `updated_at DESC, id DESC`；已同步 `docs/spec/api/api.md` §6.13。
- Handler：`backend/handlers/warehouse.go` 的 `ListOrders` 实现 Trim/Split/过滤（单值 `status = ?`，多值 `status IN ?`，空片段忽略）并作用于 Count 与分页查询，排序补 `id DESC`。
- Frontend：`frontend-mobile/src/pages/StaffOrders.jsx` 的 `TAB_STATUSES`/`SUB_FILTERS`/`buildOrdersUrl` 始终按状态 CSV 请求，移除客户端二次过滤；`docs/spec/ui/ui.md` §3.12 同步进行中/已完成状态范围与「已完成·全部」。
- 核对结果：Plan / API 文档 / handler / frontend / UI 文档口径一致，由 R1（后端多状态测试）、R2（render 状态集合与分页/竞态/重试）、R3（回归）、R5（文档与端点静态断言）覆盖。

### Conclusion

- 结论：员工订单列表改为服务端多状态过滤 + 前端单 effect/seq/ref 分页状态机，active 全量状态（含定损申诉/押金退款中）与 completed「全部」可稳定触底加载并去重。
- 风险：jsdom 仅验证请求/分页/竞态逻辑，不主张真机滚动手感；weapp 真机体验由后续人工验收兜底，R4 已做 fresh H5/weapp 构建与 wxml 原生 HTML 探针。
- 未决项：无（Out of Scope 中的 MyLeases/PC 同类客户端过滤另立 Issue）。
