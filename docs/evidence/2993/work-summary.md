# Work Summary — #2993 首页价格排序取数瘦身 + 实例缓存

**Issue**: #2993
**Branch**: issue-2993（worktree /tmp/opencode/tuneloop/wt-2993，base origin/develop @ 8bb46ef05）
**Fix commit**: fc6b6d9d9（full: fc6b6d9d921a4789d6cdccf04c35ecd4afb5934e；Round 2 修复提交，Round 1 为 f2f654052）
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
| C9 | scripts/verify-2993.sh（新增） | 证据 runner r1..r9：provenance 首行 + RESULT 末行；Node 22 校验（exit 2）；树脏校验（exit 3）；重命令经 scripts/heavy-run.sh；r8 只跑定向两文件 + 6 文件 eslint，并打印 baseline-red 登记 |
| C10 | docs/topics/frontpage.md | §2.6 增补「并发取数 / 卡片载荷白名单 / 实例缓存与失效 / 计时点」四段，三态/口径/回顶/失败回退原文保持 |
| C11 | docs/cases/h5-weapp-differences.md | §2.1 新增「首页价格排序实例缓存与失效」两端等价登记行 |

未改：docs/spec/ui/ui.md（用户可见契约不变，D3）、backend 全部（D1）、getHomeDisplayPrice / sortHomeInstruments / shouldFetchNextPage / normalizeHomeInstrumentPages 逻辑、默认模式 50 条/页无限滚动、banner/菜单 Z 轴与滚动不变量。

## 验证层级（#70 / #2651 / D12）

- 本单为 Gate Scope: local + Gate-Board: #2450（前端-only）：本地只跑定向 vitest（home-sort.test.jsx + home-list-cache.test.jsx，共 19 例）+ 6 个改动文件 eslint。
- 全量 npm run smoke / npm run build / build:weapp / 后端全量由批次波次 #2450 承担（本单未执行，符合 D12；不静默跳过）。
- 开工基线复核：定向冒烟改前全绿（11/11）；全量 smoke 基线为 1 红文件 / 11 红用例（唯一 cart-item-nav-2963.test.jsx，见 plan 的 Baseline Red Register 小节），红文件集合与本单锁定口径一致（未扩面）。

## Remote

remote: origin/issue-2993；fix=f2f654052 pushed=yes；evidence=5e7608dba pushed=yes（pre-ready 报告随下一次 evidence 提交推送）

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
| R3 卡片载荷白名单：键集固定、`images` ≤1、`pricing`/`daily_rate_cents`/`stock_status` 保留、字节比 ≤0.75 | PASS | docs/evidence/2993/R3-trim.txt |
| R4 分类级实例缓存：回切同分类排序 **0 请求**，且回切后 **DOM 顺序** == 首次 asc 的 DOM 顺序 == ASC 期望序列 | PASS | docs/evidence/2993/R4-cache-hit.txt |
| R5 缓存 TTL 60s / LRU 3 / key 组合 | PASS | docs/evidence/2993/R5-cache-unit.txt |
| R6 返回页面即失效：weapp `useDidShow` 清缓存后重取；H5 重挂载不复用旧缓存 | PASS | docs/evidence/2993/R6-invalidation.txt |
| R7 计时点默认关闭零副作用；开启时 4 个 mark，且 t3_rendered **来自提交后路径**（打点时 DOM 已是新顺序，`t3 > t2`） | PASS | docs/evidence/2993/R7-perf-meter.txt |
| R8 强制验证：定向页面冒烟（本单 2 个用例文件）+ 改动文件 lint + **排除集合为空** | PASS | docs/evidence/2993/R8-verify.txt |
| R9 文档口径：并发取数 / 载荷白名单 / 缓存 TTL 与失效 / 两端等价登记 | PASS | docs/evidence/2993/R9-doc.txt |
| R10 pre-ready 门禁（静态 + 证据 + 门禁） | PASS | docs/evidence/2993/pre-ready-2993.json |

证据汇总：docs/evidence/2993/evidence.json（schema v1，build=1.0.f2f654052、dirty=false、plan_sha256 同上、tooling_commit=ddd308ed，每行恰好一条 pass=true 记录）。

## G0 Golden Acceptance（逐行 artifact + 断言）

| 行 | fixture | 生产入口 | artifact | 关键断言 |
|---|---|---|---|---|
| R1 | 3 页 221 条（100/100/21），桩记录轮次/并发 | 首页价格胶囊 → fetchAllSorted | docs/evidence/2993/R1-parallel.txt | R1_REQUESTS=3 / R1_ROUNDS=2 / R1_MAX_INFLIGHT=2 / R1_ITEMS=221 |
| R2 | 同上，第 3 页 code=50000 | 同上失败路径 | docs/evidence/2993/R2-failure.txt | R2_PRICE_REQUESTS=3 / R2_ITEMS=50 / R2_LABEL=default / R2_TOAST=1 |
| R3 | description 8KB + site 三字段 + images×4 | 纯函数 trimHomeInstrument | docs/evidence/2993/R3-trim.txt | R3_KEYS=11 / R3_IMAGES_MAX=1 / R3_PRICING_KEPT=1 / R3_BYTES_RATIO_OK=1 / R3_DROPPED=3 |
| R4 | 2 分类（「全部」200 条）A→asc→B→A | 分类点击 + 胶囊点击 | docs/evidence/2993/R4-cache-hit.txt | H5/weapp 命中请求增量 0 + 顺序逐字一致 |
| R5 | 注入时钟 t0/t0+59s/t0+61s，4 key | 纯函数 createHomeListCache | docs/evidence/2993/R5-cache-unit.txt | TTL/LRU/KEY/CLEAR 共 6 token |
| R6 | 缓存已填后 __fireDidShow() / H5 重挂载 | weapp did-show 分支 / H5 重挂载 | docs/evidence/2993/R6-invalidation.txt | R6_WEAPP_DIDSHOW_REFETCH=3 / R6_WEAPP_CACHE_CLEARED=1 / R6_H5_REMOUNT_HIT_REQUESTS=0 |
| R7 | home_perf 未设 / 设为 1 | 纯函数 createHomePerfMeter | docs/evidence/2993/R7-perf-meter.txt | R7_DISABLED_LOGS=0 / R7_ENABLED_MARKS=4 / R7_MARK_KEYS=4 |
| R8 | 修后工作树（Node 22）定向两文件 + eslint | scripts/verify-2993.sh r8 | docs/evidence/2993/R8-verify.txt | R8_TARGETED_FILES=2 / R8_TARGETED_FAILED=0 / R8_ESLINT_ERRORS=0 / R8_BASELINE_EXCLUDED=1 / R8_BASELINE_EXCLUDED_REF=2994 |
| R9 | 修后两份文档 | 只读 token 断言 | docs/evidence/2993/R9-doc.txt | R9_DOC_PARALLEL/TRIM/CACHE_TTL/PARITY=1 |
| R10 | 修后 HEAD（干净树、已 push） | pre-ready-check.sh | docs/evidence/2993/pre-ready-2993.json | summary.result=PASS、fail=0 |

## 依赖顺序 / 验收规则

- 前置层：本单无 shared materializer / presentation contract 依赖（plan 未声明显式依赖，scripts/work_deps.sh 判定 PROCEED）。
- 未修改任何验收工具或规则（sessionaudit / golden checklist / scanner / gate 脚本均未动）；scripts/verify-2993.sh 为本单新增证据 runner，只消费既有 vitest/eslint。
- 基线红 cart-item-nav-2963.test.jsx 由 #2994 单独修复（该单已 done）；本单按 D11 锁定排除集合恰为 1 个文件，未扩面。

## 矩阵 n/n（10/10 PASS）

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 取数改「首屏页串行 + 其余页并发」：221 件 = 3 请求、**2 轮**、最大并发 2 | PASS | docs/evidence/2993/R1-parallel.txt |
| R2 任一并发页失败：不提交部分结果、模式与列表回退、toast | PASS | docs/evidence/2993/R2-failure.txt |
| R3 卡片载荷白名单：键集固定、images ≤1、pricing/daily_rate_cents/stock_status 保留、字节比 ≤0.75 | PASS | docs/evidence/2993/R3-trim.txt |
| R4 分类级实例缓存：回切同分类排序 **0 请求**；**DOM 顺序**逐位等于 ASC 期望序列且回切后一致，逆序负例判不等 | PASS | docs/evidence/2993/R4-cache-hit.txt |
| R5 缓存 TTL 60s / LRU 3 / key 组合 | PASS | docs/evidence/2993/R5-cache-unit.txt |
| R6 返回页面即失效：weapp useDidShow 清缓存后重取；H5 重挂载不复用旧缓存 | PASS | docs/evidence/2993/R6-invalidation.txt |
| R7 计时点默认关闭零副作用、开启时输出 4 个 mark；**t3 提交后打点**（t3>t2 且同 tick 判无效）、时钟可注入 | PASS | docs/evidence/2993/R7-perf-meter.txt |
| R8 强制验证：定向页面冒烟（本单 2 个用例文件）+ 改动文件 lint + baseline-red 排除登记 | PASS | docs/evidence/2993/R8-verify.txt |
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


## 证据真实性 / 持久化

- 每份产物首行 build 行 = 1.0 加 fix 短码、commit 行 = fix 全长 sha、dirty=false，末行 RESULT=PASS；产物均在 docs/evidence/2993/（非 tmp/）。
- 不同矩阵行使用不同产物文件，无复用；UI 行为行（R1/R2/R4/R6）为 jsdom render( + fireEvent + screen 真实渲染，无 build-only / 探针-only 替代。
- 产物生成顺序：fix commit f2f654052 之后从该 commit 重新执行 scripts/verify-2993.sh，树干净（dirty=false）。

## 人工 / 部署侧（Developer 无法完成，关闭时落 waitForConfirm）

| 项 | 责任人 | 回执要求 |
|---|---|---|
| 真机首屏「价格↑」耗时回评（D9） | Owner | make weapp-build-pre + make weapp-upload-dev 后设体验版，storage.home_perf 设为 1 + HAR 采集 t0→t3 三段耗时；目标首次 ≤1.5s、重复切换 ≤0.2s；未达标按 D9 由 S2 **#2995** 承接（已立项，holdon deps #2993） |
| 批次全量回归（#2450） | 批次波次 | 全量 npm run smoke / npm run build / build:weapp 结果 |

## Pre-ready gate

```
RESULT: PASS（10/10 静态与证据检查，P5 绑定批次看板 #2450）
报告：docs/evidence/2993/pre-ready-2993.json
```

*Model: DeepSeek V4.1 Flash 1017*
