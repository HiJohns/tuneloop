## Work Summary

### Build & Gate

- evidence: `docs/evidence/3080/evidence.json`
- build: 1.0.0256212da21b
- commit: 0256212da21b22cac802db05b73be31f5d1d537c
- dirty: false
- gate: PASS (pre-ready-3080.json @ 20261205-030058)
- evidence rows: 3/3 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3080/R1-doc-contract.txt |
| R2 | PASS | docs/evidence/3080/R2-ui-default-category.txt |
| R3 | PASS | docs/evidence/3080/R3-eslint.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 任一份文档未写新口径 → 对应 token 非期望值判红；文档仍写「分类栏首项为「全部」」→ `DOC_STALE_ALL_TAB` 非期望值判红；删掉新段落副本后检测器仍为 1 → `R1_NEGATIVE_PROBE` 非期望值判红; observed: 负例探针实测：把 ui.md 的「首页分类行与默认分类（Home.jsx，#3080）」整段删到 tmp 副本后同一检测器返回 0（stripped=0），原文件返回 1 → R1_NEGATIVE_PROBE=1；DOC_STALE_ALL_TAB 扫描三份文档的 3 类旧口径写法命中 0
- R2: PASS; negative: 分类行仍渲染「全部」→ `H5_NO_ALL_TAB` 非期望值；分类未就绪就发乐器请求 → `H5_INSTRUMENTS_BEFORE_CATEGORIES` 大于 0；默认解析引入第二个请求 → `H5_ONLY_ONE_LIST_REQUEST` 非期望值；失败回退仍带 `category_id` → `H5_FAIL_FALLBACK_NO_CATEGORY` 非期望值；空分类仍请求全库 → `H5_EMPTY_CATEGORY_NO_REQUEST` 非期望值；点分类未写 URL → `H5_URL_CLICK_WRITTEN` 非期望值；weapp 未同步 → 任一 `WEAPP_*` 非期望值或 `PARITY_DIFFS` 大于 0; observed: 四组负例在同一 vitest 运行内驱动：分类响应挂起期间断言 instrumentRequests.length === 0（门控回归即 >0）；分类返回空数组时断言 0 个列表请求；分类 5xx 时断言首个请求不含 category_id 且列表非空；非法 ?category_id=cat-gone 时断言落回 category_id=cat-guitar。PARITY_DIFFS 由两端同一场景逐字段比较派生（候选差异 non-zero 即红），全为 0
- R3: PASS; negative: 引入未定义标识符（如漏 import `useMemo`）→ `ESLINT_NO_UNDEF` 大于 0 判红；eslint 配置错误 → `ESLINT_EXIT` 非 0 判红; observed: ESLint 以 error 级别统计 no-undef；实测 0 errors（仅 i18n/no-hardcoded-ui-string 既有 warning 类别，与计划 §1 的「中文源串即 key」写法一致），任一 no-undef 出现即计数 >0 → exit 1

### Matrix n/n

- R2 默认分类落点 + 取数门控 + 骨架 — PASS (docs/evidence/3080/R2-ui-default-category.txt)
- R2 失败回退 / 空分类 / 分类下无乐器 — PASS (docs/evidence/3080/R2-ui-default-category.txt)
- R2 二级「全部」保留 + URL 语义 + 失效 id 回落 — PASS (docs/evidence/3080/R2-ui-default-category.txt)
- R2 双端一致性 — PASS (docs/evidence/3080/R2-ui-default-category.txt)
- R1 口径文档同步 — PASS (docs/evidence/3080/R1-doc-contract.txt)
- R3 静态质量 — PASS (docs/evidence/3080/R3-eslint.txt)
- total: 3/3 rows PASS

### Provenance

- build: 1.0.0256212da21b
- commit: 0256212da21b22cac802db05b73be31f5d1d537c
- dirty: false
- plan_sha256: d215dc690c722f52fd6d1e7dba0a0c1e5d43d764724f503ce506853ebfa293f2
- head: aecf99eef61dea712c8c1b8b04614fae84c43b91

### Conclusion


### Conclusion

- 分类行首项改为第一个一级分类（服务端 `sort` 序，不重排），H5/weapp 两端同批改动；无参/失效 id 落到默认分类，主动点击才写 URL。
- 新增 `categoryState` 四态并据此门控列表请求：分类未就绪不发乐器请求（首屏仍恰好 1 个列表请求），失败回退全库 + `分类加载失败`，空集合显示 `暂无分类` 且不请求。
- weapp `useDidShow` 改为读取实时分类状态/取数器（页面生命周期只注册一次），避免返回页面用首次渲染的闭包重取。
- 既有 `frontend-mobile/scripts/page-smoke/home-sort.test.jsx` 的 4 处 fetch 夹具按新默认语义翻转并补 1 条默认落点断言；新增 `frontend-mobile/scripts/page-smoke/home-default-category-3080.test.jsx` 覆盖 R2 全部 29 token。
- 本地全量 `npm run smoke` 已跑通（47 文件 / 258 用例）；未做（计划 D11 明确转交）：真机 wxml 产物探针与 `npm run build:weapp` 由 Gate-Board #2450 波次承担，真机视觉回评由 Owner 在预生产体验版回评。

*Model: DeepSeek V4.1 Flash 1017*
