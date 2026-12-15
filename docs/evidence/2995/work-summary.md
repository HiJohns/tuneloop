## Work Summary

### Build & Gate

- evidence: `docs/evidence/2995/evidence.json`
- build: 1.0.2f422cc2ce38
- commit: 2f422cc2ce381065781d1820edf4cbab314beb5e
- dirty: false
- gate: not recorded (docs/evidence/2995/pre-ready-2995.json absent)
- evidence rows: 5/5 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/2995/R1-summary-projection.txt |
| R2 | PASS | docs/evidence/2995/R2-gzip-public.txt |
| R3 | PASS | docs/evidence/2995/R3-home-fields-summary.txt |
| R4 | PASS | docs/evidence/2995/R4-doc-contract.txt |
| R5 | PASS | docs/evidence/2995/R5-quality.txt |

### G0 Golden Acceptance

- R1: PASS; negative: summary 混入 description 或非卡片字段 → `SUMMARY_FIELDS_ABSENT=0`；images 超过 1 张 → `SUMMARY_IMAGES_MAX1=0`；summary 顺序或价格与 full 不一致 → `SUMMARY_SORT_ORDER_MATCH=0` 或 `SUMMARY_PRICE_MATCH=0`；坏 images 导致 500 → `SUMMARY_BAD_IMAGES_OK=0`; observed: 负例判据已固化在 TestPublicInstrumentsSummary2995：summary 混入禁止键 → SUMMARY_FIELDS_ABSENT=0；images >1 → SUMMARY_IMAGES_MAX1=0；序列/价格漂移 → SUMMARY_SORT_ORDER_MATCH/SUMMARY_PRICE_MATCH=0；坏 images 500 → SUMMARY_BAD_IMAGES_OK=0。本轮全部 token 为期望值，RESULT: PASS。
- R2: PASS; negative: 浏览器声明 gzip 但响应未压缩 → `GZIP_ENCODING=0`；解压后与明文不一致 → `GZIP_ROUNDTRIP_MATCH=0`；`gzip;q=0` 仍压缩 → `GZIP_Q0_PLAIN=0`；压缩后不小于原始 50% → `GZIP_RATIO_OK=0`; observed: 负例判据已固化在 TestGzip2995 + TestPublicInstrumentsSummaryGzip2995：声明 gzip 却明文 → GZIP_ENCODING=0；往返不等 → GZIP_ROUNDTRIP_MATCH=0；q=0 仍压缩 → GZIP_Q0_PLAIN=0；压缩后不小于原始 50% → GZIP_RATIO_OK=0。本轮全部 token 为期望值，RESULT: PASS。
- R3: PASS; negative: 首屏缺 `fields=summary` → `FIELDS_SUMMARY_FIRST=0`；loadMore 缺 `fields=summary` → `FIELDS_SUMMARY_LOADMORE=0`；weapp 未同步 → `WEAPP_FIELDS_SUMMARY=0`；测试退化源码 grep 无 render/fireEvent/screen → `RENDER_TOKENS=0`；既有排序/回滚回归 → 对应 token 非期望值; observed: 负例判据已固化在 home-sort.test.jsx：首屏缺 fields=summary → FIELDS_SUMMARY_FIRST=0；loadMore 缺 → FIELDS_SUMMARY_LOADMORE=0；weapp 未同步 → WEAPP_FIELDS_SUMMARY=0；测试无 render/fireEvent/screen → RENDER_TOKENS=0；既有排序/回滚回归 → 对应 token 非期望值。本轮全部 token 为期望值，RESULT: PASS。
- R4: PASS; negative: api.md 缺 `fields=summary` → `API_DOC_FIELDS=0` 或 `API_DOC_SUMMARY=0`；缺 gzip 说明 → `API_DOC_GZIP=0`；frontpage/ui 未同步 → 对应 token=0；任一文档残留「无投影」旧口径 → `DOC_STALE=1`；文档写成新端点或改方法 → `ENDPOINT_REGISTRY_OK=0`; observed: 负例判据已固化在 verify-2995.sh r4：api.md 缺 fields/summary/gzip 锚点 → API_DOC_*=0；frontpage/ui 未同步 → 对应 token=0；残留旧口径 → DOC_STALE=1；文档新增/改端点 → ENDPOINT_REGISTRY_OK=0。本轮全部 token 为期望值，RESULT: PASS。
- R5: PASS; negative: 后端编译失败 → `GO_BUILD_EXIT` 非 0；前端引入未定义引用 → `ESLINT_NO_UNDEF>0` 或 `ESLINT_EXIT` 非 0; observed: 负例判据已固化在 verify-2995.sh r5：编译失败 → GO_BUILD_EXIT 非 0；未定义引用 → ESLINT_NO_UNDEF>0 且 ESLINT_EXIT 非 0。本轮全部 token 为期望值，RESULT: PASS。

### Matrix n/n

| 变更点 | 状态 | 证据 |
|--------|------|------|
| B1+B2 fields=summary 投影与排序/价格一致性 | PASS | docs/evidence/2995/R1-summary-projection.txt |
| B3 publicGroup 透明 gzip | PASS | docs/evidence/2995/R2-gzip-public.txt |
| B4+B5 H5/weapp 列表请求带 fields=summary 且既有排序契约保持 | PASS | docs/evidence/2995/R3-home-fields-summary.txt |
| B6 口径文档登记 | PASS | docs/evidence/2995/R4-doc-contract.txt |
| B1–B5 编译与静态质量 | PASS | docs/evidence/2995/R5-quality.txt |

- total: 5/5 rows PASS

### Provenance

- build: 1.0.2f422cc2ce38
- commit: 2f422cc2ce381065781d1820edf4cbab314beb5e
- dirty: false
- plan_sha256: e7478da738132f35cf72b3316ef8bf3661e20dd54eda043e542642a50a202f90
- head: 2f422cc2ce381065781d1820edf4cbab314beb5e

### Conclusion

- 结论：公共乐器列表新增可选 `fields=summary`（10 键卡片投影、images ≤1、坏数据降级），publicGroup 增加透明 gzip；首页 H5/weapp 默认/排序/loadMore 统一追加 `fields=summary`，既有三态胶囊、排序 owner、缓存、回退与 50/页无限滚动契约全部保持；三份口径文档同批更新。
- 证据：R1–R5 全部 RESULT: PASS，contract-tokens 对账 36 hit / 0 miss / 0 mismatch；evidence.json 5/5 PASS。
- 风险：真机预发布首屏/全量时延按 Decision Lock D7 由 Owner/Ops 在合并部署 prewx 后回评，本单以响应体积、gzip 压缩比、请求数、渲染断言作为机器可验代理。
- 未决项：无（未改共享夹具、未新增端点/表/迁移/静默错误路径）。
*Model: DeepSeek V4.1 Flash 1214*
