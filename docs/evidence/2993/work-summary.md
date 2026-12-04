# Work Summary — #2993 首页价格排序取数瘦身 + 实例缓存

**Issue**: #2993
**Branch**: issue-2993（worktree /tmp/opencode/tuneloop/wt-2993，base origin/develop @ 8bb46ef05）
**Fix commit**: eb37b65c0（full: eb37b65c0a45d15b4a9e8d288a36dd14d1978ea6；Round 3 修复提交；Round 2 = fc6b6d9d9，Round 1 = f2f654052）
**Plan**: Accepted Plan Rev 4，plan_sha256=9c9fe3e679b0207c3a378aec85788197e8bfb2dc6a73c1b678dd33031d1cc383

## 修改内容

| # | 文件 | 变更 |
|---|------|------|
| C1 | frontend-mobile/src/utils/homeSort.js | 新增 HOME_CARD_FIELDS（11 键）、trimHomeInstrument / trimHomeInstruments（images ≤1）、planPriceFetchPages（首屏页后剩余页 + truncated）；既有 9 个导出逻辑一字未动 |
| C2 | frontend-mobile/src/utils/homeListCache.js（新增） | homeListCacheKey（tenant\|category_id 组合键）、createHomeListCache（TTL 60s / LRU 3 / 可注入时钟；get 命中刷新 LRU 序、过期删除返回 null） |
| C3 | frontend-mobile/src/utils/homePerf.js（新增） | isHomePerfEnabled(storageRef) + createHomePerfMeter(enabled)：默认空操作；开启后 4 个 mark + 单条 home-perf 日志（不落 storage、不上报） |
| C4 | frontend-mobile/src/pages/Home.jsx | fetchAllSorted：缓存命中 0 请求 → 第 1 页串行（取 total）→ planPriceFetchPages + Promise.all 并发余页 → 去重/过滤 → 裁剪 → 写缓存；fetchDefaultPage 成功即 clear()；handleSortToggle 接入 t0–t3 计时点 |
| C5 | frontend-mobile/src/pages-weapp/Home.jsx | 同 C4；另在 useDidShow 非首次分支 clear() 先于 fetchInstruments() |
| C6 | frontend-mobile/scripts/page-smoke/home-sort.test.jsx | 追加 R1/R2/R3/R4/R6 用例 + planPriceFetchPages 纯函数用例（既有 11 例全保留） |
| C7 | frontend-mobile/scripts/page-smoke/home-list-cache.test.jsx（新增） | R5（TTL/LRU/key/clear）+ R7（计时点开关）纯函数用例 |
| C8 | frontend-mobile/scripts/page-smoke/taro-stub.js | useDidShow 改为「注册 + 首挂载即调用 + 卸载注销」，新增 Taro.__fireDidShow() |
| C9 | scripts/verify-2993.sh（新增） | 证据 runner r1..r9：provenance 首行 + RESULT 末行；Node 22 校验（exit 2）；树脏校验（exit 3）；重命令经 scripts/heavy-run.sh；r8 只跑定向两文件 + 6 文件 eslint，并断言 baseline-red 排除集合为**空集**（D11） |
| C10 | docs/topics/frontpage.md | §2.6 增补「并发取数 / 卡片载荷白名单 / 实例缓存与失效 / 计时点」四段，三态/口径/回顶/失败回退原文保持 |
| C11 | docs/cases/h5-weapp-differences.md | §2.1 新增「首页价格排序实例缓存与失效」两端等价登记行 |

未改：docs/spec/ui/ui.md（用户可见契约不变，D3）、backend 全部（D1）、getHomeDisplayPrice / sortHomeInstruments / shouldFetchNextPage / normalizeHomeInstrumentPages 逻辑、默认模式 50 条/页无限滚动、banner/菜单 Z 轴与滚动不变量。

## 验证层级（#70 / #2651 / D12）

- 本单为 Gate Scope: local + Gate-Board: #2450（前端-only）：本地只跑定向 vitest（home-sort.test.jsx + home-list-cache.test.jsx，共 20 例）+ 6 个改动文件 eslint。
- 全量 npm run smoke / npm run build / build:weapp / 后端全量由批次波次 #2450 承担（本单未执行，符合 D12；不静默跳过）。
- 开工基线复核：定向冒烟改前全绿（11/11）。Rev 2 曾登记唯一基线红文件 cart-item-nav-2963.test.jsx（#2994）；#2994 已 CLOSED、修复已合入 develop，故 Rev 4 / D11 起 **R8 排除集合为空**，定向套件出现任何红文件即 FAIL（runner 已删去 `BASELINE_RED_FILES`/`#2994` 登记断言）。

## Remote

remote: origin/issue-2993；fix=eb37b65c0 pushed=yes；evidence 提交见本节末（pre-ready 报告随该次 evidence 提交推送）

## 红绿实证

本单为新增能力（并发取数 / 裁剪 / 缓存；plan §3 的 F7–F9 语义变更行无相反旧断言，已登记），不涉及缺陷修复，故无「缺陷版 FAIL → 修复版 PASS」红绿样本；每条验收行以精确 token 断言替代（任一 token 偏离即用例失败），负例方向见 Evidence Contract 的 negative 列与 evidence.json 的 negative_result 字段。

## Accepted Plan 对照（11/11）

| 计划项 | 状态 |
|---|---|
| C1 homeSort.js 新增白名单/裁剪/页规划（既有导出保持） | ✅ 完成 |
| C2 homeListCache.js 新增 | ✅ 完成 |
| C3 homePerf.js 新增 | ✅ 完成 |
| C4 H5 Home.jsx 并发/裁剪/缓存/计时点 | ✅ 完成 |
| C5 weapp Home.jsx 同上 + useDidShow 失效 | ✅ 完成 |
| C6 home-sort.test.jsx 追加 R1/R2/R3/R4/R6 | ✅ 完成 |
| C7 home-list-cache.test.jsx 新增 R5/R7 | ✅ 完成 |
| C8 taro-stub.js __fireDidShow() | ✅ 完成 |
| C9 scripts/verify-2993.sh r1..r9 | ✅ 完成 |
| C10 frontpage.md §2.6 | ✅ 完成 |
| C11 h5-weapp-differences.md §2.1 | ✅ 完成 |

## Evidence Contract（10/10 PASS）

| 行 | 结果 | 产物 |
|---|---|---|
| R1 取数改「首屏页串行 + 其余页并发」：221 件 = 3 请求、**2 轮**、最大并发 2 | PASS | docs/evidence/2993/R1-parallel.txt |
| R2 任一并发页失败：不提交部分结果、模式与列表回退、toast | PASS | docs/evidence/2993/R2-failure.txt |
| R3 卡片载荷白名单：键集固定、images ≤1、pricing/daily_rate_cents/stock_status 保留、字节比 ≤0.75 | PASS | docs/evidence/2993/R3-trim.txt |
| R4 分类级实例缓存：回切同分类排序 **0 请求**，且回切后 **DOM 顺序** == 首次 asc 的 DOM 顺序 == ASC 期望序列 | PASS | docs/evidence/2993/R4-cache-hit.txt |
| R5 缓存 TTL 60s / LRU 3 / key 组合 | PASS | docs/evidence/2993/R5-cache-unit.txt |
| R6 返回页面即失效：weapp useDidShow 清缓存后重取；H5 重挂载不复用旧缓存 | PASS | docs/evidence/2993/R6-invalidation.txt |
| R7 计时点默认关闭零副作用；开启时 4 个 mark，且 t3_rendered **来自提交后路径**（打点时 DOM 已是新顺序，t3 > t2） | PASS | docs/evidence/2993/R7-perf-meter.txt（另含 R7_T3_AFTER_COMMIT=1 / R7_DOM_ORDER_SENSITIVE_NEG=1） |
| R8 强制验证：定向页面冒烟（本单 2 个用例文件）+ 改动文件 lint + **排除集合为空** | PASS | docs/evidence/2993/R8-verify.txt |
| R9 文档口径：并发取数 / 载荷白名单 / 缓存 TTL 与失效 / 两端等价登记 | PASS | docs/evidence/2993/R9-doc.txt |
| R10 pre-ready 门禁（静态 + 证据 + 门禁） | PASS | docs/evidence/2993/pre-ready-2993.json |

## Round 2（回应 Round 1 Audit · 2 个返工项）

Fix commit: `fc6b6d9d9`（full `fc6b6d9d921a4789d6cdccf04c35ecd4afb5934e`）

| 审计项 | 根因分类 | 修复 | 证据 |
|---|---|---|---|
| **Bug 1：`R4_*_ORDER_STABLE` 用已排序集合替代顺序断言** | 执行（实现/证据形态） | `frontend-mobile/scripts/page-smoke/home-sort.test.jsx` 新增 renderedItemNamesInDomOrder（不排序）（不排序、保 `querySelectorAll` 顺序）；R4 期望序列改为 `sortHomeInstruments(fixture, ASC)` 的逐位序列，DOM 序须逐位相等且回切后仍相等；新增逆序负例 `R4_ORDER_SENSITIVE_NEG` | `docs/evidence/2993/R4-cache-hit.txt`（含 `ORDER_SENSITIVE_NEG（H5）=1`、`ORDER_SENSITIVE_NEG（weapp）=1`） |
| **Bug 2：t3_rendered 在提交前同块打点，无法测渲染** | **计划**（C4 与 Issue 正文矛盾；已走 `plan_gap` → Rev 3/Rev 4） | `frontend-mobile/src/utils/homePerf.js` 时钟改为可注入（默认 performance 的高分辨时钟）+ 新增纯谓词 isRenderMarkValid（纯谓词）；H5 t3 移到 `useEffect` + `requestAnimationFrame`；weapp 移到 Taro 的 nextTick（无则 `setTimeout(0)`）；R7 新增 `T3_GT_T2` / `T3_SAME_TICK_NEG` / `T3_MISSING_NEG` / `CLOCK_INJECTABLE` | `docs/evidence/2993/R7-perf-meter.txt` |
| 建议：R6 token 语义倒置 | 已有（Rev 3 处理） | 保持 `H5_REMOUNT_CACHE_REUSED`（期望 0） | `docs/evidence/2993/R6-invalidation.txt` |

**红绿实证**：
- R4 顺序断言：修复前 `renderedItemNames()` 已 （数组原地排序），把回切序列 `reverse()` 后仍判通过（顺序不敏感）；修复后 `ORDER_SENSITIVE_NEG=1` 且 `ORDER_STABLE` 仅在 DOM 序 == 期望 ASC 序时为 1。
- R7 计时点：修复前 t3 与 t2 同块（`t2===t3`）；修复后 `isRenderMarkValid(10,10)=false`（`T3_SAME_TICK_NEG=1`）、`isRenderMarkValid(10,11)=true`（`T3_GT_T2=1`）。

**定向套件（修后树）**：`frontend-mobile/scripts/page-smoke/home-sort.test.jsx` 17/17、`frontend-mobile/scripts/page-smoke/home-list-cache.test.jsx` 2/2；证据由 `scripts/verify-2993.sh r1..r9` 在 fix commit 之后重跑（首行 `build 行 = 1.0 加 fix 短码`、`dirty=false`）。


## Round 3（回应 Round 2 Audit · Bug 1–5 + 合同 token 全量对账）

Fix commit: `eb37b65c0`（full `eb37b65c0a45d15b4a9e8d288a36dd14d1978ea6`，`origin/issue-2993` 已推送）

| 审计项 | 根因分类 | 本轮修复 | 修复后证据 |
|---|---|---|---|
| **Bug 1（High）**：R4/R6/R7/R8 四行 evidence 与冻结合同 token 不符，`pass=true` 无据 | 验收未覆盖 / 证据形态 | runner 与用例改为逐 token 产出合同名：`R4_ORDER_SENSITIVE_NEG`（两端聚合，分端 token 保留）、`R6_H5_REMOUNT_CACHE_REUSED`、`R7_T3_AFTER_COMMIT`、`R8_BASELINE_EXCLUDED=0` | `docs/evidence/2993/R4-cache-hit.txt` / `docs/evidence/2993/R6-invalidation.txt` / `docs/evidence/2993/R7-perf-meter.txt` / `docs/evidence/2993/R8-verify.txt` |
| **Bug 2（High）**：`R7_T3_AFTER_COMMIT` 未实现，`isRenderMarkValid` 语义被收窄 | 执行（实现/证据形态） | `frontend-mobile/src/utils/homePerf.js` 恢复三字段语义 `isRenderMarkValid({t2Ms,t3Ms,committedBeforeT3})`；新增页面级用例：H5/weapp 均在 `[home-perf]` **dump 时刻**读取列表 DOM 顺序并与 `sortHomeInstruments(fixture, ASC)` 逐位比对；可执行负例＝同一判据评估**排序前** DOM（fixture 价格递减，旧顺序必须不成立）；同步返回时 dumps 必须为空（`R7_T3_NOT_IN_SYNC_CLICK`） | `docs/evidence/2993/R7-perf-meter.txt`（`R7_T3_AFTER_COMMIT=1`、`R7_DOM_ORDER_SENSITIVE_NEG=1`） |
| **Bug 3（High）**：R8 仍在执行已被 Rev 3/Rev 4 废除的排除集口径（`frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx` + `#2994` + 对 plan 快照的 grep） | 验收规则未翻转（旧口径固化） | runner 删除 `BASELINE_RED_FILES`/`BASELINE_RED_REF`/`R8_BASELINE_RED_NOT_IN_TARGETED` 与两处对 plan 快照的硬编码文件名 / `#2994` 断言；改为空集 + `任何定向红文件 ⇒ RC=1` | `docs/evidence/2993/R8-verify.txt`（`R8_BASELINE_EXCLUDED=0`，无 `#2994` 残留） |
| **Bug 4（Medium）**：R6 token 更名未落地 | 执行 | 用例与 runner 同步改为 `R6_H5_REMOUNT_CACHE_REUSED`（1 = 复用缓存 = 失败） | `docs/evidence/2993/R6-invalidation.txt` |
| **Bug 5（Low）**：R4 负例 token 名与合同不一致（按端拆分） | 执行 | 追加合同聚合 token `R4_ORDER_SENSITIVE_NEG`（两端都为 1 才为 1），分端 token 作细分保留 | `docs/evidence/2993/R4-cache-hit.txt` |
| 建议：`R8_BASELINE_RED_NOT_IN_TARGETED` / `EXCLUDED_FILE` / `EXCLUDED_REF` 空集下无意义 | — | 随 Bug 3 一并删除，避免旧口径残留 | `docs/evidence/2993/R8-verify.txt` |

### 合同 token 全量对账（本轮新增，审计要求）

对 10 行冻结合同 `assert` 里的**每一个** `KEY=VALUE` token，逐条在该行产物中 grep（精确整行匹配）：

| 行 | 产物 | token 数 | 命中 | 缺失 |
|---|---|---|---|---|
| R1 | `docs/evidence/2993/R1-parallel.txt` | 5 | 5 | 0 |
| R2 | `docs/evidence/2993/R2-failure.txt` | 5 | 5 | 0 |
| R3 | `docs/evidence/2993/R3-trim.txt` | 6 | 6 | 0 |
| R4 | `docs/evidence/2993/R4-cache-hit.txt` | 6 | 6 | 0 |
| R5 | `docs/evidence/2993/R5-cache-unit.txt` | 7 | 7 | 0 |
| R6 | `docs/evidence/2993/R6-invalidation.txt` | 4 | 4 | 0 |
| R7 | `docs/evidence/2993/R7-perf-meter.txt` | 7 | 7 | 0 |
| R8 | `docs/evidence/2993/R8-verify.txt` | 5 | 5 | 0 |
| R9 | `docs/evidence/2993/R9-doc.txt` | 5 | 5 | 0 |
| R10 | `docs/evidence/2993/pre-ready-2993.json` | — | — | —（门禁断言，无 token） |

`TOTAL_TOKENS=50  TOTAL_HIT=50  TOTAL_MISS=0  RESULT=PASS`

逐 token 命中清单（与上表同源）：

```
R1: R1_REQUESTS=3 R1_ROUNDS=2 R1_MAX_INFLIGHT=2 R1_ITEMS=221 R1_OK=1
R2: R2_PRICE_REQUESTS=3 R2_ITEMS=50 R2_LABEL=default R2_TOAST=1 R2_OK=1
R3: R3_KEYS=11 R3_IMAGES_MAX=1 R3_PRICING_KEPT=1 R3_BYTES_RATIO_OK=1 R3_DROPPED=3 R3_OK=1
R4: R4_H5_HIT_REQUESTS=0 R4_WEAPP_HIT_REQUESTS=0 R4_H5_ORDER_STABLE=1 R4_WEAPP_ORDER_STABLE=1 R4_ORDER_SENSITIVE_NEG=1 R4_OK=1
R5: R5_TTL_HIT=1 R5_TTL_EXPIRED_MISS=1 R5_LRU_EVICTED=1 R5_KEY_TENANT=1 R5_KEY_EMPTY=1 R5_CLEAR_EMPTIES=1 R5_OK=1
R6: R6_WEAPP_DIDSHOW_REFETCH=3 R6_WEAPP_CACHE_CLEARED=1 R6_H5_REMOUNT_CACHE_REUSED=0 R6_OK=1
R7: R7_DISABLED_LOGS=0 R7_ENABLED_MARKS=4 R7_MARK_KEYS=4 R7_T3_AFTER_COMMIT=1 R7_T3_GT_T2=1 R7_T3_SAME_TICK_NEG=1 R7_OK=1
R8: R8_TARGETED_FILES=2 R8_TARGETED_FAILED=0 R8_ESLINT_ERRORS=0 R8_BASELINE_EXCLUDED=0 R8_OK=1
R9: R9_DOC_PARALLEL=1 R9_DOC_TRIM=1 R9_DOC_CACHE_TTL=1 R9_DOC_PARITY=1 R9_OK=1
```

### 红绿实证（本轮）

- **R7 提交后判据**：修复前 dump 时刻无 DOM 判据（`R7_T3_AFTER_COMMIT` 不存在，token 缺失即 FAIL）；修复后用同一判据评估排序前 DOM 得 `R7_DOM_ORDER_SENSITIVE_NEG=1`（即「若 t3 在提交前打点，AFTER_COMMIT 必为 0」），且 dump 后 DOM 逐位等于 ASC 期望序列。
- **R8 口径翻转**：修复前 `R8_BASELINE_EXCLUDED=1` + `R8_BASELINE_EXCLUDED_REF=2994`（旧口径）；修复后 `R8_BASELINE_EXCLUDED=0` 且产物内无 `#2994`/文件名残留。
- **定向套件（修后树）**：`frontend-mobile/scripts/page-smoke/home-sort.test.jsx` 18/18、`frontend-mobile/scripts/page-smoke/home-list-cache.test.jsx` 2/2（合计 20 例全绿）。


## 变更集说明（P6）

- `docs/evidence/2993/claim-base.json` 由 `~/.config/opencode/scripts/claim-base.sh record` 在认领时生成（P19 的基线对齐标记），属**门禁/工作流产物**，不是本单实现变更，故不列入 `docs/evidence/2993/changed-files.txt`（Rev 4 §13 Files 冻结，未登记该文件）。
- 其余变更文件与 Rev 4 §13 Files 逐项一致。

## 证据真实性 / 持久化

- 每份产物首行 build 行 = 1.0 加 fix 短码、commit 行 = fix 全长 sha、dirty=false，末行 RESULT=PASS；产物均在 docs/evidence/2993/（非 tmp/）。
- 不同矩阵行使用不同产物文件，无复用；UI 行为行（R1/R2/R4/R6）为 jsdom render( + fireEvent + screen 真实渲染，无 build-only / 探针-only 替代。
- 产物生成顺序：fix commit **eb37b65c0** 之后从该 commit 重新执行 `scripts/verify-2993.sh r1..r9`，树干净（dirty=false）；`GENERATED_AT_HEAD` 与 evidence.json 的 `commit` 一致。

## 人工 / 部署侧（Developer 无法完成，关闭时落 waitForConfirm）

| 项 | 责任人 | 回执要求 |
|---|---|---|
| 真机首屏「价格↑」耗时回评（D9） | Owner | make weapp-build-pre + make weapp-upload-dev 后设体验版，storage.home_perf 设为 1 + HAR 采集 t0→t3 三段耗时；目标首次 ≤1.5s、重复切换 ≤0.2s；未达标按 D9 由 S2 **#2995** 承接（已立项，holdon deps #2993） |
| 批次全量回归（#2450） | 批次波次 | 全量 npm run smoke / npm run build / build:weapp 结果 |

## Pre-ready gate

```
$ ~/.config/opencode/scripts/pre-ready-check.sh 2993     --summary-file docs/evidence/2993/work-summary.md     --changed-files docs/evidence/2993/changed-files.txt     --evidence-file docs/evidence/2993/evidence.json     --plan-hash 9c9fe3e6… --affected-cmd "cd frontend-mobile && npx vitest run … home-sort.test.jsx home-list-cache.test.jsx"     --gate-adapter npm --gate-lock-scope host     --report docs/evidence/2993/pre-ready-2993.json

P1 PASS  P2 PASS  P3 PASS  P4 PASS（1 affected command 全通过）
P5 PASS（gate wave board #2450 / local scope）  P6 PASS  P12 PASS  P13 PASS
P14 PASS  P16 PASS  P17 PASS  P18 PASS  P19 PASS  P20 PASS
P7/P8/P9/P10/P15 N/A
RESULT: PASS  (overall=PASS, fail=0, config_sha=ddd308ed6, report=docs/evidence/2993/pre-ready-2993.json)
```

*Model: DeepSeek V4.1 Flash 1017*
