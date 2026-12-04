## Work Summary — #2967 乐器详情页「识别码」全文可读（H5 + weapp）+ 文档口径对齐

### 修改内容

| 文件 | 改动 |
|------|------|
| `frontend-mobile/src/pages/Detail.jsx` | 信息卡（日租行之后、网点信息块之前）新增只读「识别码」行：`data-testid="detail-sn"`，`whiteSpace:'normal'` + `wordBreak:'break-all'`；标题追加 `data-testid="detail-title"`，`truncate` 原样保留（#1842 不回退） |
| `frontend-mobile/src/pages-weapp/Detail.jsx` | 同上（weapp 各自实现），识别码行用**内联样式**（`postcss wxsCompat` 会静默删除 Tailwind 任意值/变体类）；标题 `nowrap` + `textOverflow:'ellipsis'` 原样保留 |
| `frontend-mobile/scripts/page-smoke/detail-sn-fulltext-2967.test.jsx` | 新增 render 用例 4 例：R1-1 H5 识别码全文 / R1-2 #1842 标题单行省略不回退 / R1-3 旧形态负例 / R2-1 weapp 形态；fixture 用**无 `name`** 的长 `sn`（对齐 `public.go` 真实契约，D3） |
| `scripts/verify-2967.sh` | 新增证据执行器（`r1\|r2\|r3\|r4`），产物落 `docs/evidence/2967/`，首行 provenance + 末行 `# RESULT=`；重命令经 `heavy-run.sh` |
| `docs/spec/ui/ui.md` | §2.8 新增「**信息卡展示（#2967）**」：标题 = `name \|\| sn` 单行省略（#1842 保持）+ 识别码只读行全文口径 + 公开接口无 `name` 的事实 |
| `docs/cases/cart.md` | C-01 `seq: 4` `displays` 由「乐器详情页（识别码全文…）」（超前口径）改为与实现一致；新增「### 详情页识别码全文（#2967）」小节 |

### Commit / Remote

- fix commit：`5b812c0df178c3b7e2041fa7f3d655a4f0ce8a8d`（`fix(issue-2967): detail page shows the full instrument code (H5 + weapp)`）
- evidence commit：`docs(evidence): issue-2967 …`（本文件的提交）
- remote: `origin/issue-2967`（ready 前 push；`remote: origin/issue-2967@<sha>; fix=5b812c0df pushed=yes; evidence=<sha> pushed=yes`，见下方 Pre-ready gate 段落实际记录）

### 验证层级

- **本单（Gate Scope: local）**：定向 render 用例（`detail-sn-fulltext-2967.test.jsx`）+ 全量前端回归 `npm run smoke`（前端项目既有回归门）+ `npm run build:weapp` 产物探针 + 定向 eslint。
- **父任务/批次全量 gate**：不适用（独立 Issue、无后端改动；全量后端回归与本单无关，见 Decision Lock D8 绑定的批次看板 #2450）。

### 红绿实证（缺陷版 FAIL → 修复版 PASS）

**① 功能级（retrue，非断言自证）** —— 保留新用例、把两个页面文件还原到修前（`git checkout --`）：

```
$ npx vitest run --config vitest.config.js scripts/page-smoke/detail-sn-fulltext-2967.test.jsx
 ❯ scripts/page-smoke/detail-sn-fulltext-2967.test.jsx (4 tests | 3 failed) 3938ms
   × R1-1 长识别码全文可见：文本一致 + 无 truncate + 可换行
   × R1-2 #1842 不回退：标题仍是独立节点且单行省略，押金仍在信息卡
   × R2-1 weapp 详情页：识别码全文可读，标题单行省略保留，押金仍在
 Test Files  1 failed (1)      Tests  3 failed | 1 passed (4)
（R1-3 旧形态负例在修前也通过 —— 故它不单独承担「功能已修」判据）
```

修复后（同一命令，全量 smoke 中亦同）：`Test Files 1 passed (1) / Tests 4 passed (4)`。

**② 证据判据自身红样（本轮两次真实 FAIL → 修复后 PASS）**

- R3：首轮 ui.md 写成 `**信息卡展示**（#2967，…`（`**` 断开字面）→ `DOC_UI_DETAIL_SN=0`、`RESULT: FAIL`；改为 `**信息卡展示（#2967）**（…` → `RESULT: PASS`。
- R4：首轮差分用 `grep -v -x` 比较「失败全路径」与「登记基名」，恒不相等 → `SMOKE_UNEXPECTED_RED_FILES=1`、`RESULT: FAIL`；改为按基名比较（`awk -F/ '$NF != k'`）→ `SMOKE_UNEXPECTED_RED_FILES=0`、`RESULT: PASS`。

**③ flaky 修正（诚实登记）**：R1-1 在全量 smoke 的并行 worker 下曾因 `@testing-library` `waitFor` 默认 1s 超时偶发失败（单独跑 ~1.06s，已踩线）；已把用例等待上限显式放宽到 15s，之后 `DETAIL_TEST_EXIT=0` 且全量 smoke 失败集只剩已登记既存红。

### Accepted Plan 对照（Rev 3，9/9 完成）

| # | 计划项 | 状态 |
|---|--------|:---:|
| 1 | §3.1 H5 信息卡识别码行 + 标题锚点（样式不变） | ✅ |
| 2 | §3.2 weapp 同口径内联样式版 + 标题锚点（省略保留） | ✅ |
| 3 | §3.3 render 用例 4 例（含无 `name` fixture、旧形态负例、#1842 回归） | ✅ |
| 4 | §3.4 证据执行器 `scripts/verify-2967.sh`（r1–r4） | ✅ |
| 5 | `## Core Update`：ui.md §2.8「信息卡展示（#2967）」 | ✅ |
| 6 | `## Core Update`：cart.md C-01 `seq: 4` displays 口径纠正 | ✅ |
| 7 | `## Core Update`：cart.md #2963 小节追加详情页落点 | ✅ |
| 8 | Gate Scope local + Gate-Board #2450 | ✅（#2450 OPEN + `type:batch`） |
| 9 | Out of Scope 遵守（后端/购物车/标题排版/其他页面均未触碰） | ✅ |

### Verification Matrix（4/4 PASS，禁止 RISK）

| 行 | 变更点 | 状态 | 证据路径 |
|----|--------|:---:|----------|
| R1 | H5 详情页识别码全文渲染 + #1842 不回退 + 旧形态负例 | PASS | `docs/evidence/2967/R1-h5-sn-fulltext.txt` |
| R2 | weapp 详情页识别码全文渲染 + 标题省略保留 | PASS | `docs/evidence/2967/R2-weapp-sn-fulltext.txt` |
| R3 | 文档口径（ui.md §2.8 / cart.md seq:4 / #2967 小节） | PASS | `docs/evidence/2967/R3-docs.txt` |
| R4 | 全量 smoke 差分 + weapp 产物锚点 + wxml/禁区类 + eslint | PASS | `docs/evidence/2967/R4-smoke-artifact.txt` |

### Evidence Contract（4/4 PASS）

| 行 | 命令 | 结果 | 产物 |
|----|------|:---:|------|
| R1 | `bash scripts/verify-2967.sh r1` | PASS（7 token） | `docs/evidence/2967/R1-h5-sn-fulltext.txt` |
| R2 | `bash scripts/verify-2967.sh r2` | PASS（5 token） | `docs/evidence/2967/R2-weapp-sn-fulltext.txt` |
| R3 | `bash scripts/verify-2967.sh r3` | PASS（5 token） | `docs/evidence/2967/R3-docs.txt` |
| R4 | `bash scripts/verify-2967.sh r4` | PASS（10 token） | `docs/evidence/2967/R4-smoke-artifact.txt` |

`docs/evidence/2967/evidence.json`：schema v1，4 行、全部 `pass=true`，`commit=5b812c0df…`、`dirty=false`、`build=1.0.5b812c0df1`，与 4 份产物首行逐字一致（P14）。

### G0 Golden Acceptance（逐行 artifact + 可执行断言 + 负例）

| 行 | artifact | assertions（实测） | negative（实测判定） |
|----|----------|--------------------|----------------------|
| R1 | `R1-h5-sn-fulltext.txt` | `VITEST_EXIT=0`、`H5_SN_FULL_TEXT=1`、`H5_SN_NO_TRUNCATE=1`、`H5_SN_WORD_BREAK=break-all`、`H5_TITLE_SINGLE_LINE=1`、`H5_DEPOSIT_PRESENT=1`、`NAIVE_TRUNCATE_RED=1`（7 行） | 修前 3 failed（见红绿实证①），`detail-sn/detail-title` 不存在 |
| R2 | `R2-weapp-sn-fulltext.txt` | `VITEST_EXIT=0`、`WEAPP_SN_FULL_TEXT=1`、`WEAPP_SN_WORD_BREAK=break-all`、`WEAPP_TITLE_ELLIPSIS_KEPT=1`、`WEAPP_DEPOSIT_PRESENT=1`（5 行） | 修前 R2-1 failed，`WEAPP_*` 全 MISSING |
| R3 | `R3-docs.txt` | `DOC_UI_DETAIL_SN=1`、`DOC_UI_BREAK_ALL=1`、`DOC_CASES_SEQ4=1`、`DOC_CASES_SN=1`、`DOCS_EXIT=0`（5 行） | 首轮 `DOC_UI_DETAIL_SN=0` → FAIL（见红样②） |
| R4 | `R4-smoke-artifact.txt` | `DETAIL_TEST_EXIT=0`、`SMOKE_KNOWN_RED_FILES=cart-item-nav-2963.test.jsx`、`SMOKE_UNEXPECTED_RED_FILES=0`、`RECORDED_SMOKE_EXIT=1`、`WEAPP_BUILD_EXIT=0`、`ARTIFACT_DETAIL_SN=1`、`ARTIFACT_BREAK_ALL=1`、`WXML_NATIVE_TAG=0`、`FORBIDDEN_CLASS_ADDED=0`、`ESLINT_ERRORS=0`（10 行） | 首轮 `SMOKE_UNEXPECTED_RED_FILES=1` → FAIL（见红样②） |

- **headers**：4 份产物首行 `# build=1.0.5b812c0df1 # commit=5b812c0df178c3b7e2041fa7f3d655a4f0ce8a8d # dirty=false`，与 `evidence.json` 一致。
- **语言/取值**：token 名全大写英文；值为 `0/1/整数/固定枚举`；DOM 断言取自 `textContent`/`className`/`style`，未用源码 grep 代替 render 证据；`ARTIFACT_*` 单独来自 weapp 包内容（`dist-weapp/pages-weapp/detail/index.js`）。

### 同类路径对称扫描（work.md「同根修复全局扫描」）

`grep -rn "instrument\.sn\|instrument.name || instrument.sn" frontend-mobile/src/pages frontend-mobile/src/pages-weapp frontend-mobile/src/components`：

| 命中 | 结论 |
|------|------|
| `pages/Detail.jsx:295,317` / `pages-weapp/Detail.jsx:273,295` | 本单所属页（标题 + 新增识别码行） |
| `pages/Home.jsx:58`、`pages-weapp/Home.jsx:94` | **计划 Out of Scope**：首页卡片标题截断保持现状（列表卡片空间受限，不属「读全码」决策入口） |
| `pages-weapp/Checkout.jsx:480` | 计划 Out of Scope：结算页标题无 truncate（可换行），本单不改 |
| `StaffInstrumentDetail.jsx:253`、`RepairWorkflow.jsx:166,181`、`Renewal.jsx:130`、`pages-weapp/renewal/Renewal.jsx:140` | 计划 Out of Scope：员工端/内部页与订单类页面的 SN 展示，非顾客决策入口 |
| `frontend-mobile/src/pages/Cart.jsx`（#2963 已收口） | 未触碰（Out of Scope 明列） |

无计划外的同根缺陷需要在本单修复；未新增 H5↔weapp 差异（两端同口径），故 `docs/cases/h5-weapp-differences.md` 不需新增条目（计划已声明）。

### 死代码 / 调用方检查

- 新增的 `data-testid` 锚点被 render 用例与 `scripts/verify-2967.sh` 消费；识别码行是用户可见 UI，无「新代码无调用方」问题。
- 未新增环境变量 / 配置项。

### 测试保真

- render 用例走真实组件树（`@testing-library/react` + `src/taro-shim.js`），断言来自 DOM（`detail-sn` textContent 与 34 字符长码逐字比较、`className` 无 `truncate`、`style.whiteSpace`/`wordBreak`），非源码 grep。
- fetch 打桩返回**无 `name`** 的乐器（对齐 `backend/handlers/public.go` 真实契约），避免被 `fixtures.instrument.name` 掩盖缺陷路径（D3）。

### 人工 / 部署侧（不由 Developer 完成）

- 预生产真机走查：购物车 → 点进详情 → 信息卡「识别码」全文可读（含无断点长码折行）。执行与回评归部署侧；不阻塞本 Issue ready（计划 `### Gate` 已声明）。

### Pre-ready gate

（下方由 gate 运行结果填充：`RESULT: PASS` + 报告路径 + `plan_sha256`）

### plan 快照

- `plan_sha256=0c1a585c69fc64df9e6411a51cff52673fa690204a34a5e3d5ea37a3229051b3`（`docs/evidence/2967/plan.md`，取自最新一条 `## Accepted Plan`（Rev 3）评论）
- plan-source：`PLAN_SOURCE: FRESH`

*Model: DeepSeek V4.1 Flash 1017*
