# Work Summary — #3048 首页价格模式切换服务端排序 + 50/页无限滚动 + 口径文档

- **Round**: Rev 1（首轮实现）→ Round 2 fixreview（审计 Bug 1–4）→ Round 3 fixreview（审计 Round 2 的 Bug 1–3）→ Round 4 fixreview（审计 Round 3 的 2 个卡点）
- **fix commit（round 4，本单最新）**: 02a80576347f6bb91fd0ade9f0fee2182b939393（merge commit，parents = 001c06a95 + e7580721f）
- **round 3 fix commit**: b0737213cf60e00d2d33b4e3b44a78599f7c1741
- **round 2 fix commit**: 3a08dadffe7432570787ddbba64ec11f5d12274a
- **round 1 fix commit**: 2076da747b4c68d64b680ce64905b11331fb5a42
- **branch / worktree**: issue-3048（本轮已并入 origin/develop = e7580721f，含 #3056 的 half-up 口径与 17→22 行夹具）；隔离 worktree；工具链 Node v22.23.5
- **Remote**: origin/issue-3048（fix + 证据均已 push；P13 结果见下方 gate 报告）

## Round 4（/fixreview：审计 Round 3 的 2 个卡点，2/2）

| 审计卡点（Round 3 Audit — REJECTED 2026-12-04T15:51Z） | 处置 | 证据 |
|---|---|---|
| 1. 分支未与已合入的依赖 #3056 集成（`git merge-tree` 报 `frontend-mobile/src/utils/homeSort.js` 内容冲突） | `git merge --no-edit origin/develop`（e7580721f），唯一冲突文件按「采纳 develop 的 pricing.js import + roundYuanHalfUpTwo 用法；保留本单 D1 的删除意图（stableTuple / compareStable / sortHomeInstruments 不恢复，`SORT_PAGE_SIZE` 仍 50，planPriceFetchPages 仍删除）」解决；merge commit = 02a805763 | 下方「冲突解决明细」 |
| 2. 合并后冻结断言 `PRICE_MISMATCH=0` 实测 2（SN-015 1.005→1.00、SN-016 2.675→2.67） | 不改合同：改用 #3056 的十进制 half-up `roundYuanHalfUpTwo`（= PG `ROUND(numeric,2)`），并用 develop 合入的 22 行夹具重生成产物 → `PRICE_MISMATCH=0`、`FIXTURE_ROWS=22` | docs/evidence/3048/R2-js-contract.txt |

**价格口径采用方式（Owner 2026-12-05 裁定：以 #3056 为准）**

- 取整实现：frontend-mobile/src/utils/homeSort.js 第 97 行（`frontend-mobile/src/utils/homeSort.js`）的
  getHomeDisplayPrice 由 Number(raw.toFixed(2)) 改为 roundYuanHalfUpTwo(raw)；第 6 行 import 引入
  roundYuanHalfUpTwo（来源 `frontend-mobile/src/utils/pricing.js`）。
- **只有一处实现**：H5（frontend-mobile/src/pages/Home.jsx 第 45 行）与 weapp
  （frontend-mobile/src/pages-weapp/Home.jsx 第 79 行）都调用同一模块的 getHomeDisplayPrice，
  两份 Home 文件内均无第二份取整（grep toFixed(2) 于两文件为空）。
- 计价**语义**未变（阶梯最小日均价 / daily_rate_cents 回退 / 保留 2 位），只把「2 位」的取整方式从
  二进制 toFixed 换成十进制 half-up —— 这正是 #3056 的 D1 口径，#3048 消费它。

**冲突解决明细（`frontend-mobile/src/utils/homeSort.js`）**

1. import 块：合并为 `import { getMinTierDailyRateYuan, roundYuanHalfUpTwo } from './pricing.js'`，注释同时标注两个 `node --test` 入口。
2. getHomeDisplayPrice：采用 develop 侧实现（half-up），本单不保留 toFixed。
3. 文件尾：develop 侧新增的 stableTuple / compareStable / sortHomeInstruments **不恢复**（本单 D1：排序唯一 owner = 服务端 #3047）。
   develop 的 frontend-mobile/src/utils/homeSort3056.test.mjs 以 typeof 守卫探测该符号并在缺席时降级（SORT_HELPER_PRESENT=0），
   因此删除不会破坏 #3056 的证据脚本。
4. `SORT_PAGE_SIZE` 保持 50（develop 侧仍为 100，属依赖方未改；本单 D4 不变）。

**`DEAD_HELPERS` 判定范围收敛（`frontend-mobile/src/utils/homeSort3048.test.mjs`）**

- 现象：合并后 `DEAD_HELPERS=1`，命中项只有 develop 新增的 homeSort3056.test.mjs（3 处 homeSort.sortHomeInstruments() 的**守卫式探测**）。
- 处置：扫描跳过 test/spec 后缀文件（探针允许探测已退役的可选符号）；**生产源码**（Home.jsx / homeSort.js / homeListCache.js 等）
  的调用/导入/导出仍逐文件扫描并判红；模块导出检查（typeof homeSort[name] === 'function'）保持无条件。
- 合同 token 与期望值**未变**（`DEAD_HELPERS=0`），仅判定范围收敛；红绿见下节 N2a/N2b。

**红绿实证（本轮）**

```
# 红：把 getHomeDisplayPrice 退回 Number(raw.toFixed(2)) 并恢复两个死 helper 导出
bash scripts/verify-3048.sh r2 > docs/evidence/3048/R2-js-contract.txt
TEST_EXIT=1
FIXTURE_ROWS=22  FIXTURE_INTEGRITY=0  PRICE_MISMATCH=2  CACHE_KEY_MODE=1  DEAD_HELPERS=1
VALUE_MISMATCH:R2:FIXTURE_INTEGRITY expected=1 actual=0
VALUE_MISMATCH:R2:PRICE_MISMATCH expected=0 actual=2
VALUE_MISMATCH:R2:DEAD_HELPERS expected=0 actual=1
RESULT: FAIL

# 绿：还原为 half-up + 删除死 helper（本提交状态）
bash scripts/verify-3048.sh r2 > docs/evidence/3048/R2-js-contract.txt
FIXTURE_ROWS=22  FIXTURE_INTEGRITY=1  PRICE_MISMATCH=0  CACHE_KEY_MODE=1  DEAD_HELPERS=0
RESULT: PASS
```

（`PRICE_MISMATCH=2` 与 Round 3 审计报的两行完全一致：SN-015 1.005、SN-016 2.675；22 行夹具含 SN-017 1.004 → 1.0 作非进位对照。）

**产物重生成与 provenance**

- 四行均在 fix commit `02a80576347f6bb91fd0ade9f0fee2182b939393` 的**干净工作树**上重生成：首行
  `# build=1.0.02a80576347f # commit=02a80576347f… # dirty=false`，`GENERATED_AT_HEAD=02a80576347f…`，末行 RESULT: PASS。
- 受本轮代码变更影响的产物：R2（价格口径 + 夹具 17→22 行）、R1/R3/R4（同一 fix commit 重生成；R3 用例数 17→19，
  因 #3056 侧新增的 R2b 回归用例随分支一并存在）。
- `scripts/contract-tokens.sh --plan docs/evidence/3048/plan.md --issue 3048 --verify` → `VERIFY_HIT=23 / MISS=0 / MISMATCH=0 / VERIFY: PASS`。

## 审计意见 → 修复项（n/n，4/4）

| 审计项 | 判定 | 修复 |
|---|---|---|
| Bug 1（High）append 响应不做序号校验 → 旧分页混入新列表 | 实现缺陷 | 两份 Home 组件（H5 与 weapp）：恢复**无条件**序号校验（序号落后即 return），并新增列表身份校验（列表键 = tenant\|category_id\|sort，append 只在身份未变时合并）；缓存命中的排序切换也推进同一序号（它不发请求但换了可见列表）。两份文件同构。 |
| Bug 2（Medium）frontpage 文档仍把已删除的客户端排序写成实现 | 文档残留与 D1 相反 | 排序口径段改为「服务端 owns 分段 + 稳定序，前端只做卡片展示价」；导出树删除 sortHomeInstruments()、补 SORT_QUERY / SORT_PAGE_SIZE / trimHomeInstruments()；卡片价格注记同步为 #2355/#3048。 |
| Bug 3（Medium）weapp 构建与产物探针无证据，承接方是过期波次看板 | 证据缺口 | 本单内执行一次定向 build:weapp 与 wxml 产物探针，输出落盘（见「weapp 构建与产物探针」）。 |
| Bug 4（Medium）R2_ROLLBACK 未断言 toast 文案 | 验证保真 | 用例断言 window.alert 首个入参逐字等于 t('排序失败，请重试')，新增 R2_TOAST_EXACT 并纳入 R2_ROLLBACK 判定。 |

另按审计建议把 scripts/verify-3048.sh r1 的 stale 扫描扩展到 sortHomeInstruments() 导出条目与「卡片与排序统一调用」旧口径（**不新增合同 token**，只增强既有 FRONTPAGE_DOC_STALE 的区分力）。

## 矩阵 n/n（对照计划 §4 Verification Matrix，行键逐字一致）

| 变更点 | 状态 | 证据 |
|---|---|---|
| B1 口径文档翻转 | PASS | docs/evidence/3048/R1-doc-contract.txt |
| B2+B3 契约层收敛（删死 helper、价展示对齐夹具、缓存键含 mode） | PASS | docs/evidence/3048/R2-js-contract.txt |
| B4+B5+B6 H5/weapp 交互与渲染（价格模式 1 请求、排序切换、缓存、回滚、回顶） | PASS | docs/evidence/3048/R3-ui-home-sort.txt |
| B2+B4+B5 静态质量 | PASS | docs/evidence/3048/R4-eslint.txt |

与审计项的对应：Bug 1 → 第三行（新增两个 R2b 回归用例）；Bug 2 → 第一行（stale 扫描扩展）；Bug 3 → 第四行之外的构建证据（见下一节，不改冻结矩阵行）；Bug 4 → 第三行（toast 文案精确断言）。

## 红绿实证（修复类必填）

### R2b — 旧分页响应必须被丢弃（Bug 1 回归用例）

用例位于 frontend-mobile/scripts/page-smoke/home-sort.test.jsx 的 `#3048 R2b stale page append is dropped`：把第 1 页 total 设为 120（hasMore=true）→ 触底滚动发出第 2 页请求并**挂起** → 响应未返回时切换排序（用例 1）/ 切换分类（用例 2）→ 再放行第 2 页，断言 DOM 仍逐位等于新列表，且第 2 页独有的「旧页琴」不得出现。

- 缺陷版（原实现的 `if (!append && seq !== requestSeqRef.current) return`）：

```
node node_modules/vitest/vitest.mjs run scripts/page-smoke/home-sort.test.jsx -t 'R2b'
R2B_H5_STALE_CATEGORY=0
R2B_WEAPP_STALE_CATEGORY=0
× R2b drops an in-flight page append when the sort mode changes mid-flight
× R2b drops an in-flight page append when the category changes mid-flight
Tests  2 failed | 15 skipped (17)
```

- 修复版（同一命令）：

```
R2B_H5_STALE_APPEND=1  R2B_WEAPP_STALE_APPEND=1
R2B_H5_STALE_CATEGORY=1  R2B_WEAPP_STALE_CATEGORY=1
Tests  17 passed (17)
```

- 文件全量（合同 R3 的入口命令，见 docs/evidence/3048/R3-ui-home-sort.txt）：Round 3 起为 **19 passed**（原 17 + 两个 R2c 回归用例），VITEST_EXIT=0。
- 页面冒烟（移动端强制）：npm run smoke → Test Files 40 passed (40)、Tests 222 passed (222)。

### R1 stale 扫描（Bug 2 回归）

- 修复后：scripts/verify-3048.sh r1 → FRONTPAGE_DOC_NEW=1、FRONTPAGE_DOC_STALE=0。
- 负例（可执行）：向 docs/topics/frontpage.md 追加一行 `└── sortHomeInstruments()` → 同一命令输出 FRONTPAGE_DOC_STALE=1（判红）；删除后回到 0。

### R2 toast 文案（Bug 4）

- 用例断言 window.alert 的首个入参逐字等于 t('排序失败，请重试')（H5 未挂载 DialogHost → dialog.toast 走 nativeAlert(t(msg))）；回滚判定从「alert 被调过」升级为「文案精确匹配」：R2_ROLLBACK=1、R2_TOAST_EXACT=1。
- 负例（可执行）：把 toast 文案改成任意其它字符串 → R2_TOAST_EXACT=0 使 R2_ROLLBACK=0（判红）。

### R4 静态质量

- 定向 ESLint（homeSort.js / homeListCache.js / 两个 Home 组件）→ ESLINT_NO_UNDEF=0、ESLINT_ERRORS=0、ESLINT_WARNINGS=10（均为既有 i18n 提示，与 round 1 一致）。

## Round 3（/fixreview：Round 2 审计返工）

审计（Round 2，REJECTED）给出 2 个实现缺陷 + 1 项证据 provenance，以及清单第 3 项（两个回归用例）与第 4 项（重跑 r1–r4 + gate）。

| 审计项 | 矩阵行 | 修复 | 修复后证据 |
|---|---|---|---|
| Bug 1（High）非 append 请求失败后 listKeyRef 不回滚 → 该列表后续分页被静默丢弃 | B4+B5+B6（H5/weapp 交互） | 两份 Home 组件把 listKeyRef 的赋值从**请求前**移到**序号/身份守卫通过、即将应用响应时**（与 cache.set 同处）。失败或丢弃的首屏不再改写可见列表的身份 | 新用例 R2c①「首屏失败后仍能续页」：缺陷版 DOM = 高价琴,租赁琴,低价琴,无价琴,同价琴（缺第 2 页「旧页琴」）；修复版 = 追加「旧页琴」。H5 与 weapp 同断言 |
| Bug 2（Medium）排序响应被序号守卫丢弃后仍提交 sortMode/回顶/计时点 | B4+B5+B6（H5/weapp 交互） | await fetchInstruments(...) 之后校验本次响应确实占用了目标列表身份（listKeyRef == 目标键），未应用则直接 return（finally 仍复位 sortLoading） | 新用例 R2c②「切排序在途 + 切分类不提交标签」：缺陷版胶囊标签变 asc；修复版保持 default，列表仍为新分类「高价琴」。H5 与 weapp 同断言 |
| Bug 3（Low）artifact 次行 GENERATED_AT_HEAD 不可解析 | R1–R4 | R1–R4 全部在**已提交的** fix commit HEAD 上重跑，跑完不再 amend；GENERATED_AT_HEAD == fix commit | 四份产物次行 GENERATED_AT_HEAD=b0737213cf60e00d2d33b4e3b44a78599f7c1741（= 本单 fix commit，已 push） |
| 清单 3 两个回归用例，不新增合同 token | B4+B5+B6 | frontend-mobile/scripts/page-smoke/home-sort.test.jsx 新增 `#3048 R2c ...`（两个用例，H5 + weapp 各跑一遍，共 4 次断言组）；红绿由既有 VITEST_EXIT 承载 | 全文件 19 passed（19）；合同 token 集合仍为 6/5/11/2，未增删 |
| 清单 4 重跑 r1–r4 + pre-ready | R1–R4 | 四份 artifact 在 Round 3 fix commit 上重生成，evidence.json provenance 同步 | 四份均为 RESULT: PASS、VERIFY_HIT=23 / MISS=0 / MISMATCH=0；pre-ready 见下节 |

缺陷版红绿实证（两个用例都在缺陷版 FAIL，修复版 PASS）：

```
$ node node_modules/vitest/vitest.mjs run scripts/page-smoke/home-sort.test.jsx -t 'R2c'   # 缺陷版（git checkout HEAD~1 的两份 Home.jsx）
× R2c keeps paginating the visible list after the sort first page fails
  → expected '高价琴,租赁琴,低价琴,无价琴,同价琴' to be '高价琴,租赁琴,低价琴,无价琴,同价琴,旧页琴'
× R2c does not commit the sort label when the sort response is dropped
  → expected 'asc' to be 'default'
  Tests  2 failed | 17 skipped (19)

$ 同一命令（修复版）
✓ R2c keeps paginating the visible list after the sort first page fails
✓ R2c does not commit the sort label when the sort response is dropped
  Tests  2 passed | 17 skipped (19)

$ node node_modules/vitest/vitest.mjs run scripts/page-smoke/home-sort.test.jsx   # 全文件（修复版）
  Tests  19 passed (19)     # 见 docs/evidence/3048/R3-ui-home-sort.txt
```

## weapp 构建与产物探针（Round 2 Bug 3）

命令（Node v22.23.5；重命令经重命令包装器取 host 锁，锁只覆盖该命令）：

```
cd frontend-mobile && heavy-run.sh --scope host --timeout 1800 -- npm run build:weapp
```

结果（2026-12-04，worktree HEAD = fix commit 3a08dadff）：

```
Taro v4.2.0
✔ Webpack
  Compiled successfully in 47.45s
[heavy-lock] released scope=host slot=0 rc=0 hold_ms=55470
BUILD_EXIT=0
```

产物探针（原生 HTML 标签不得出现在 wxml 中，base.wxml 除外）：

```
grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' frontend-mobile/dist-weapp \
  --include='*.wxml' | grep -v '/base.wxml$'
→ PROBE_HITS=0（空输出 = 通过）
```

补充机器可判定读数：

- 产物 wxml 文件数 = 61；dist-weapp 体积 2.0M。
- frontend-mobile/dist-weapp/pages-weapp/home/index.js 中命中 price_asc 共 1 处 → 本单「服务端 sort= 取数」确实进了 weapp 产物，不只是改了源码。
- 构建日志摘要（319 行）sha256 = 0cae75ac47c0e61bd9ef2adb2b96fad9e0c2b5860f1215afc252c6e0e62312ed。

结论：weapp 端「控件可点 + 产物无原生 HTML 交互/媒体标签」在本轮有本单证据；build:weapp 不再依赖过期波次看板（#2450 属 2026-11-21 波次，其产物不可能包含本单 fix）。全量批次 gate 仍由所属波次看板承担（计划里 Gate Scope: local / Gate-Board: #2450 的登记不变，本单不重跑后端全量套件）。

## Evidence Contract（逐行）

| 行 | 结果 | 产物 | provenance |
|---|---|---|---|
| R1 | PASS | docs/evidence/3048/R1-doc-contract.txt | build=1.0.02a80576347f / commit=02a80576347f… / dirty=false |
| R2 | PASS | docs/evidence/3048/R2-js-contract.txt | 同上（FIXTURE_ROWS=22 / PRICE_MISMATCH=0 / DEAD_HELPERS=0） |
| R3 | PASS | docs/evidence/3048/R3-ui-home-sort.txt | 同上 |
| R4 | PASS | docs/evidence/3048/R4-eslint.txt | 同上 |

- scripts/contract-tokens.sh 对账：每份 artifact 末尾 VERIFY_HIT=23 / MISS=0 / MISMATCH=0 / VERIFY: PASS。
- docs/evidence/3048/evidence.json：4 行 pass=true、dirty=false、build=1.0.02a80576347f、commit=02a80576347f…、plan_sha256=bea9e136dbde…（Accepted Plan 未变）。

## 未改动的部分（避免越界）

- 未改 homeSort.js / homeListCache.js 的既有导出语义（SORT_PAGE_SIZE=50、SORT_QUERY、键含 mode 保持）。
- 未改三态胶囊 52×32、回顶、跨分类保留、重挂载恢复默认、11 键裁剪、默认模式 50 条/页无限滚动。
- 未改验收工具/规则（scripts/verify-lib.sh、scripts/contract-tokens.sh 未改）；Round 4 未改 scripts/verify-3048.sh；合同 token 集合与期望值不变（6/5/11/2 未增删，`PRICE_MISMATCH=0` 未放宽）。
- 未改 `getHomeDisplayPrice` 的计价语义（阶梯最小日均价 / daily_rate_cents 回退 / 保留 2 位），Round 4 只把取整方式换成 #3056 的十进制 half-up。
- 未改后端（sort 实现与夹具归 #3047/#3056）；未复制夹具（只读消费 backend/testdata/public_instruments_price_sort.json）。
- 未改 Accepted Plan 的 `## Evidence Contract` / `### 4. Verification Matrix` / `### Files`（plan.md 未改动，plan-source.sh --fresh 仍 FRESH）。

## Pre-ready gate

- 命令：pre-ready-check.sh 3048 --summary-file docs/evidence/3048/work-summary.md --changed-files docs/evidence/3048/changed-files.txt --evidence-file docs/evidence/3048/evidence.json --report docs/evidence/3048/pre-ready-3048.json
- 结果与各项 PASS/NA 明细：docs/evidence/3048/pre-ready-3048.json（提交前以 --dry-run 校过 P12/P6，静态项通过后才启动后续检查）。
- Round 3：RESULT: PASS（P1/P2/P3/P6/P11/P12/P13/P14/P17/P19/P20 PASS；P4 WARN 子任务未传 --affected-cmd；P5 N/A 子任务全量归父/批次 gate）。
- Round 4：RESULT: PASS（同项口径；P3 已按「摘要内反引号 token 必须为可解析路径」重写本轮引用；P13 先 push 后复跑）。

## 根因分类（必填）

- [x] 执行（实现 / 证据形态）
- 计划 / 输入 / 工具：不适用。Round 2 的 Bug 1 是重构时把无条件校验收窄为「仅非 append」的执行缺陷；Bug 4 是断言形态不保真；Bug 2 是文档同文件内残留；Bug 3 是证据承接方过期（证据形态）。Round 3 的 Bug 1/2 是状态机不完整（身份与提交的原子性：列表身份只在应用时更新、标签只在应用后提交），Bug 3 是产物 provenance 的生成时机（在未提交的树上生成后又被 amend）。Round 4 的 2 个卡点属依赖未集成（分支未并入已合入的 #3056）+ 价格口径承接（toFixed 二进制取整 vs #3056 十进制 half-up），Owner 已裁定以 #3056 为准。均未改 Accepted Plan / 矩阵 / 合同。

## 两轮升级（命中时必填）

- 同一验收行连续失败轮次：R2（B2+B3 契约层）连续 2 轮（Round 3 审计发现 `PRICE_MISMATCH=2` 后 Round 4 修复）；B4+B5+B6 交互行在 Round 1、Round 2 各失败一次。
- 是否已停止最小补丁并要求更新计划/矩阵：否 —— 两轮失败均由**实现状态机**引起（先少校验、后少回滚），合同/期望值/夹具口径自始未变且审计未要求改计划；Round 3 已把「身份只在应用时更新 + 只在应用后提交标签」写进实现，并以两个回归用例钉死（缺陷版必红）。若该行再次失败，将按 §8 走 `plan_gap` 回 Architect。Round 4 的修复不是放宽容差，而是承接依赖方口径（#3056 half-up）+ 用依赖方夹具重生成，故不触发计划更新。

## Acceptance Gaps (split out)

- none

*Model: DeepSeek V4.1 Flash 1017*
