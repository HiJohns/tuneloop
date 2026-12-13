## Work Summary

### Build & Gate

- evidence: `docs/evidence/3376/evidence.json`
- build: 1.0.b1d30e9f565d
- commit: b1d30e9f565d881265f291104123b9292b53546f
- dirty: false
- gate: not recorded (docs/evidence/3376/pre-ready-3376.json absent)
- evidence rows: 6/6 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3376/R1-my-leases.txt |
| R2 | PASS | docs/evidence/3376/R2-search.txt |
| R3 | PASS | docs/evidence/3376/R3-repair-quote.txt |
| R4 | PASS | docs/evidence/3376/R4-repair-request.txt |
| R5 | PASS | docs/evidence/3376/R5-weapp-neutral.txt |
| R6 | PASS | docs/evidence/3376/R6-eslint.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 滚动容器缺 `overflowY` → `MYLEASES_SCROLL_OVERFLOW_AUTO` 变 0；缺 `minHeight:0` → `MYLEASES_SCROLL_MIN_HEIGHT_0` 变 0；缺 `flex:'1 1 0%'` → `MYLEASES_SCROLL_FLEX_BASIS_0` 变 0；把 testid/样式挂到根层或子筛选横向容器 → `MYLEASES_LAST_ACTION_IN_SCROLL` 变 0；页首/Tab 被卷进容器 → `MYLEASES_HEADER_OUTSIDE` / `MYLEASES_TABS_OUTSIDE` 变 0；守卫恒真（对缺 `overflowY` 或缺 `minHeight` 的等价容器仍判可滚）→ `MYLEASES_NO_OVERFLOW_RED` / `MYLEASES_NO_MIN_HEIGHT_RED` 变 0；vitest 失败 → `MYLEASES_VITEST_EXIT` 非 0; observed: self-falsification: the shared guard returns false for the equivalent container without overflowY (MYLEASES_NO_OVERFLOW_RED=1) and without minHeight (MYLEASES_NO_MIN_HEIGHT_RED=1); on the pre-fix tree the spec failed at the missing [data-testid] container for all 4 pages (4 failed / 4)
- R2: PASS; negative: 缺 `minHeight:0` → `SEARCH_SCROLL_MIN_HEIGHT_0` 与 `SEARCH_NO_MIN_HEIGHT_RED` 失配；历史项被挤出容器（无 testid 命中）→ `SEARCH_LAST_ITEM_IN_SCROLL` 变 0；点击不触发搜索（fetch 探针未命中 `q=泰勒`）→ `SEARCH_LAST_ITEM_CLICK_OK` 变 0；页首输入框被卷进容器 → `SEARCH_HEADER_OUTSIDE` 变 0；vitest 失败 → `SEARCH_VITEST_EXIT` 非 0; observed: self-falsification: guard returns false on the no-overflowY and no-minHeight equivalents (SEARCH_NO_OVERFLOW_RED=1 / SEARCH_NO_MIN_HEIGHT_RED=1); pre-fix tree: spec failed because the scroll container had no contract and no testid
- R3: PASS; negative: 缺 `overflowY` → `RQUOTE_SCROLL_OVERFLOW_AUTO` 变 0；「确认支付」不在容器内 → `RQUOTE_LAST_ACTION_IN_SCROLL` 变 0；点击不跳支付 → `RQUOTE_LAST_ACTION_CLICK_OK` 变 0；页首被卷进容器 → `RQUOTE_HEADER_OUTSIDE` 变 0；vitest 失败 → `RQUOTE_VITEST_EXIT` 非 0; observed: self-falsification: RQUOTE_NO_OVERFLOW_RED=1 / RQUOTE_NO_MIN_HEIGHT_RED=1 while the real container passes all three axes; pre-fix tree: spec failed (no testid / no style)
- R4: PASS; negative: 缺 `overflowY` → `RREQ_SCROLL_OVERFLOW_AUTO` 变 0；「去支付」不在容器内 → `RREQ_LAST_ACTION_IN_SCROLL` 变 0；点击不跳报价页 → `RREQ_LAST_ACTION_CLICK_OK` 变 0；页首被卷进容器 → `RREQ_HEADER_OUTSIDE` 变 0；vitest 失败 → `RREQ_VITEST_EXIT` 非 0; observed: self-falsification: RREQ_NO_OVERFLOW_RED=1 / RREQ_NO_MIN_HEIGHT_RED=1 while the real container passes all three axes; pre-fix tree: spec failed (no testid / no style)
- R5: PASS; negative: fix range 触碰 `pages-weapp/**`（哪怕加同一行 `overflowY`）→ `WEAPP_FILES_CHANGED` 大于 0；直接改 `frontend-mobile/src/pages-weapp/MyLeases.jsx` → `WEAPP_LEASES_UNCHANGED` 变 0；为通过而改写既有用例 → `SMOKE_EXISTING_MODIFIED` 大于 0；用例文件未新增 → `SMOKE_NEW_ADDED` 变 0; observed: negative path: touching frontend-mobile/src/pages-weapp/** would raise WEAPP_FILES_CHANGED above 0 and editing an existing page-smoke case would raise SMOKE_EXISTING_MODIFIED above 0 (both measured 0 here)
- R6: PASS; negative: 引入未定义标识符 → `ESLINT_NOUNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；漏 lint 某个改动文件 → `ESLINT_FILES` 小于 4; observed: negative path: an undefined identifier would make no-undef > 0 and exit non-zero, and dropping a file from the lint list would push ESLINT_FILES below 4

### Matrix n/n

- R1 我的租赁：滚动容器三件套 + 「归还」为容器内最后一个可点控件 + 页首/主 Tab 在容器外 + 两条自证伪负例（jsdom 真实 render( + fireEvent + screen + DOM） — PASS (docs/evidence/3376/R1-my-leases.txt)
- R2 乐器搜索：滚动容器三件套 + 最后一项历史搜索项在容器内且可点 + 页首在容器外 + 两条负例（jsdom render( + fireEvent + screen） — PASS (docs/evidence/3376/R2-search.txt)
- R3 维修报价：滚动容器三件套 + 「确认支付」为容器内最后一个可点控件 + 页首在容器外 + 两条负例（jsdom render( + fireEvent + screen） — PASS (docs/evidence/3376/R3-repair-quote.txt)
- R4 维修工单详情：滚动容器三件套 + 「去支付」为容器内最后一个可点控件 + 页首在容器外 + 两条负例（jsdom render( + fireEvent + screen） — PASS (docs/evidence/3376/R4-repair-request.txt)
- R5 weapp 中性 + 既有用例零改写（evidence_type: static） — PASS (docs/evidence/3376/R5-weapp-neutral.txt)
- R6 变更产品文件 ESLint no-undef 0（evidence_type: static） — PASS (docs/evidence/3376/R6-eslint.txt)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.b1d30e9f565d
- commit: b1d30e9f565d881265f291104123b9292b53546f
- dirty: false
- plan_sha256: 6d60e98123ad2851a22fcb48c38ada947f69d3360509b1d88e7ed4db3a3a7cd5
- head: b1d30e9f565d881265f291104123b9292b53546f

### Conclusion

_Model: add 3-5 lines of conclusion / risk / open items here._

### Conclusion

- 4 个纵向滚动容器各补 `data-testid` + inline 三件套（`flex:'1 1 0%'` / `minHeight:0` / `overflowY:'auto'`），`className`、`scrollY`、`onScrollToLower`、`lowerThreshold`、`enableBackToTop` 逐字保留；根层 `h-screen`、页首、主 Tab、子筛选横向容器、`maxWidth:480`、文案与字段顺序零改动，`frontend-mobile/src/pages-weapp/**` 零 diff。
- 红绿实证：修前同一份 jsdom 用例 4/4 失败（容器无 testid / 无 overflow 契约），修后 4/4 通过并逐条产出合同 token；每页两条等价容器负例（缺 `overflowY` / 缺 `minHeight`）被同一守卫判假，守卫可证伪。
- Checks：select-checks.sh（harness 工具） 返回 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`；本单无 API 调用与运行时 JS 报错，`frontend-diag` 与 `api-path-check` 判为 N/A（无 diff 面）。`WARN:CHECK_UNKNOWN_TAG code:frontend`、`WARN:CHECK_UNKNOWN_TAG scope:mobile`、`WARN:CHECK_UNKNOWN_TAG sub-task` 为标签未登记，已按规则记录不静默忽略；`WARN:CHECK_CAP` 丢弃的可选模块见 selector 输出。
- 未决项：H5 真机/浏览器的「能滚到并点」像素级回执属验收阶段人力清单（计划 D9）；`onScrollToLower` / `scrollX` 在 H5 不触发归 #3372，`frontend-mobile/src/pages/Checkout.jsx` 归 #3369，本单不涉及。
- 全量 `go test ./...` 与全量 `npm run smoke` 按计划 D6 / `### Gate Scope`（Gate Scope: local + Gate-Board #2450 OPEN + type:batch）由批次波次承担，本单只跑行级证据命令与 `go build ./...` 编译冒烟。
