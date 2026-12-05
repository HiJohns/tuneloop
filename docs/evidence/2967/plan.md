## Accepted Plan — #2967 乐器详情页「识别码」全文可读（H5 + weapp）+ 文档口径对齐 (Rev 3)

**Tags**: code:frontend, code:cross-platform, ui-evidence, doc

> **Rev 3（2026-12-03，取代刚发布但尚未被消费的 Rev 2）**：不改实现与 R1–R3，只把 **R4 的全量 smoke 门禁从「绝对 `SMOKE_EXIT=0`」改为「失败集差分 + 已知既存红登记」**。原因见 §0.1：develop 上 `cart-item-nav-2963.test.jsx` 的既存红与本单无关，却会让 R4 永远不可满足。
>
> Rev 3 对 Rev 2 的唯一更正：R7（#2964 侧）与 R4（本单）原先要求「`base` 上重跑该用例取红样」（`BASE_CART_2963_EXIT`）——那需要为一条对照复制整棵前端依赖，成本不合理；改为**夹具行数断言** `CART_2963_FIXTURE_LINES=3`（3 个 `describe` 都必须显式设身份），红样证据引用 escalation 评论里已有的实测记录。
>
> **状态说明**：本修订由 Architect 在 `status:accepted` 上直接发布（`accept` 脚本不接受「已 accepted 且非 needMore」的二次发布），**状态与 `size:*` 标签不变**；`/work` 以本 Issue 的**最新一条** `## Accepted Plan` 评论为准（`scripts/plan-source.sh --issue 2967 --fresh`）。Rev 1 的 R1–R3 与 `### Files` 原样保留。

### 0. 结论与范围

**Follow-up 事实核对（逐条可复现，见 §1）**：`#2963` 只把「全文可读」落在**购物车标题列**，详情页仍单行省略：

| 位置 | 现状 |
|------|------|
| `frontend-mobile/src/pages-weapp/Detail.jsx:272` | `<Text style={{... overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap'}}>{instrument.name \|\| instrument.sn}</Text>` → 单行省略 |
| `frontend-mobile/src/pages/Detail.jsx:294` | `<Text className="block text-2xl font-black text-black tracking-wide truncate">{instrument.name \|\| instrument.sn}</Text>` → `truncate` |
| `backend/handlers/public.go:313-334` | 公开详情响应**无 `name` 字段** → 顾客端标题实际渲染 `sn`，长识别码必然被截断 |
| `docs/cases/cart.md:59`（C-01 `seq: 4` `displays`） | 已写「乐器详情页（识别码全文、图片、价格）」——**口径超前于实现** |

**本单的判定（唯一，用户可见契约）**：详情页信息卡新增**只读「识别码」行**，展示完整 `sn`
（`whiteSpace:'normal'` + `wordBreak:'break-all'`，H5 与 weapp 各自实现同口径）；标题保持现状单行省略
（**不回退 #1842「标题与押金不交叠」**）。

**为什么选「独立识别码字段」而不是「标题允许 2 行」**：`#1842` 的修复前提是「标题独占/受限宽度、押金
`flex-shrink:0`」；H5 标题仍与押金同行（`flex justify-between` + `flex-1 min-w-0 pr-4`），把标题放宽到 2 行会
让长标题在窄屏重新挤压押金列，需要重做该行布局并回归 #1842。独立字段**零布局风险**，且在标题真是乐器名
（`name` 存在时的 staff/内部路径）时也能读到识别码。两方案均由 Follow-up 的 `proposed_acceptance` ①允许。

**本单不做**：不改公开接口响应字段（不新增 `name`，见 `## Out of Scope`）；不动购物车（#2963 已收口）；
不改 `#2963` 的冻结证据；不改后端任何逻辑。

**为什么单 Issue、不拆分**：同一用户可见语义的**最后一处**（详情页）缺口语义单点 + 2 处文档口径；改动落在
2 个页面文件 + 1 个 render 用例 + 1 个执行器 + 2 份文档（见 `### Workload`）。


### 0.1 Rev 2 补丁（跨单一致性：全量 smoke 的既存红）

`develop@38917fe` 上 `npm run smoke` **已经是红的**，且与本单无关：

| 判据 | 事实（可复现） |
|------|----------------|
| 根因 | `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx` 从未声明身份前提；`setup.js:44-50` 的默认 token 是员工（`makeToken()`：`role: STAFF` + `oid`/`tid`），而 `frontend-mobile/src/pages/Cart.jsx:355,379` 自 #2962 起对员工只渲染 `cart-staff-blocked` → 该文件 11 条用例全红（`Expected 2 + Received 0`） |
| 时序 | `git log -- frontend-mobile/src/pages/Cart.jsx` → `2fc02e9a2 fix(issue-2962)`（14:11）早于 `0a3c4fbbc feat(issue-2963)`（14:35，含该用例）；`142201ad6 merge: origin/develop into issue-2963`（15:00）只解了 docs 冲突 |
| 影响面 | 本单 R4 原写死 `SMOKE_EXIT=0` → 在 develop 上**不可满足**（与本单改动无关） |
| 红样证据 | #2967 escalation 评论已记录：`npm run smoke` 在 base 与 HEAD 上均为 `Test Files 1 failed / 31 passed (32)`、`Tests 11 failed / 177 passed (188)`（不在本单重跑 base 树，见上一条更正） |
| 归属 | 该夹具由 **#2964 Rev 2**（D11）接管修复；本单**不碰** `cart-item-nav-2963.test.jsx`（避免两个 Issue 同改一文件产生合并冲突） |

**Rev 2 的 R4 口径（可在两种合入顺序下满足）**：

```
DETAIL_TEST_EXIT=0                                   # 本单用例文件单独全绿（硬判据）
SMOKE_KNOWN_RED_FILES=cart-item-nav-2963.test.jsx    # 既存红：逐字登记，且只允许这一个
SMOKE_UNEXPECTED_RED_FILES=0                         # 除已知既存红外，任何失败文件 = 本单引入 → FAIL
RECORDED_SMOKE_EXIT=<0|1>                            # 记录实测（#2964 落地后应为 0），不作判据
```

即「HEAD 的 smoke 失败文件集 ⊆ {`cart-item-nav-2963.test.jsx`}」；一旦 #2964 合入，该集合变空，`RECORDED_SMOKE_EXIT=0` 自然成立。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对，可在仓库内复现） |
|----|------------------|
| 数据来源权威 | 详情页三段并行请求（`pages/Detail.jsx:137-139` / `pages-weapp/Detail.jsx:128-130`）：`/api/public/instruments/<id>` + `/display-media` + `/pricing-v2`；标题取 `instrument.name \|\| instrument.sn`，而公开详情响应（`public.go:313-334`）**不返回 `name`** → 生产顾客端标题 = `sn` |
| 「识别码」在全站的既有口径 | 购物车（#2963）：`data-testid="cart-item-sn"` + `whiteSpace:'normal'` + `wordBreak:'break-all'`，并由 `scripts/page-smoke/cart-item-nav-2963.test.jsx` 的 `fullCodeVisible()` helper 断言「无 truncate + 可换行」；UI 规格登记在 `docs/spec/ui/ui.md:1127` |
| 用例口径 | `docs/cases/cart.md:59`（C-01 `seq: 4` `displays`）=「乐器详情页（识别码全文、图片、价格）」；`:90-94` 「条目点击与识别码全文（#2963）」小节 |
| 规格口径 | `docs/spec/ui/ui.md` §2.8（`:1129`「乐器详情页加入购物车」）只写按钮/身份可见性/交互，**无标题与识别码展示口径** |
| 跨端一致性 | `pages/Detail.jsx` 与 `pages-weapp/Detail.jsx` 是两份独立实现（非共享源），本单**两端同改**，不产生新的 H5↔weapp 差异 → `docs/cases/h5-weapp-differences.md` 无需新增条目（本单不改该文档） |
| 测试基建 | `npm run smoke` = `vitest run --config vitest.config.js`，`include: scripts/page-smoke/**/*.test.jsx`，`environment: jsdom` + `src/taro-shim.js`（`@tarojs/components` → HTML 元素）→ **真实 render 可用**；既有范式：`scripts/page-smoke/cart-item-nav-2963.test.jsx`（`render` + `fireEvent` + `waitFor` + `container.querySelector('[data-testid=...]')` + `process.stdout` emit token，`setup.js` 已 mock `console.log`） |
| fetch 打桩 | `scripts/page-smoke/mock-platform.js` 的 `installFetchMock` 对 `/public/instruments/` 返回 `fixtures.instrument`（含 `name`）；生产契约无 `name` → 本单用例必须 `vi.stubGlobal('fetch', ...)` 返回**无 `name` 且长 `sn`** 的乐器，才能复现缺陷路径（否则断言被 fixture 的 `name` 掩盖） |
| weapp 硬约束 | 产物 `dist-weapp/**/*.wxml`（`base.wxml` 除外）不得含原生 HTML 标签；新增行不得引入 weapp 禁区类（space-x/y、分数类、变体/透明度/任意值类，`AGENTS.md` §weapp 样式禁区）；weapp 页面用 Taro `View/Text` |
| node 版本 | 构建/vitest 链需 **node 22**（`$HOME/.nvm/versions/node/v22.*/bin`）；`verify-2963.sh:60-70` 同款探测，缺失 → `RISK:no-node-v22` exit 3（不假绿） |
| 重命令 | `npm run smoke` / `npm run build:weapp` 经 `scripts/heavy-run.sh`（host 锁，#2651）；`vitest` 单文件定向跑亦经 heavy-run |
| 损坏输入拒绝 | 用例若渲染不到 `[data-testid="detail-sn"]` → `waitFor` 超时 → `VITEST_EXIT!=0` → 证据 FAIL；产物目录先 `rm -rf dist-weapp` 再构建（脏产物会让产物断言恒真，`#2963 r4` 同款） |
| 盲区登记 | （1）jsdom 无真实排版，断言的是「DOM 文本 + 样式契约（无 truncate / `wordBreak:break-all`）」，不是像素级换行；（2）真机长码可读性由 pre-ready 后的部署侧走查承担（不阻塞 ready）；（3）`taro-shim` 把 `Text`/`View` 映射为 `span`/`div`，weapp 形态的断言复用同一渲染管线（与 #2963 同口径） |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧行为/断言 | 新行为/断言 | 理由 |
|------|-------------|-------------|------|
| `pages/Detail.jsx:294` / `pages-weapp/Detail.jsx:272`（生产行为，无既有断言覆盖） | 标题单行省略；详情页没有任何「识别码」字段 → 长 `sn` 读不全 | 信息卡新增只读「识别码」行（`data-testid="detail-sn"`，`wordBreak:break-all` + `whiteSpace:normal`），标题行为不变 | Follow-up 的用户可见缺口；标题放宽会与 #1842 的布局前提冲突 |
| `scripts/page-smoke/**` 既有 39 个用例 | 全部通过（`npm run smoke`） | **保持不变**；本单新增 1 个用例文件，不修改任何既有用例 | 详情页标题/信息卡改动不影响其它页；若 `smoke` 变红即本单引入回归 |
| `docs/cases/cart.md:59` | 「乐器详情页（识别码全文、图片、价格）」（口径超前） | 「乐器详情页（标题单行省略；信息卡「识别码」全文可读 + 图片 + 价格）」 | 文档必须与实现同语义（#2963 已用同一写法登记购物车口径） |
| `docs/spec/ui/ui.md` §2.8 | 无标题/识别码展示口径 | 新增「信息卡展示（#2967）」小节：标题 = `name \|\| sn` 单行省略（#1842 保持）；`sn` 在信息卡以只读行全文展示 | 规格缺这一条正是本轮缺口能在文档层隐身的原因 |

**结论**：本单**不翻转任何既有断言**；新增两条「旧行为不再发生」的负例（`NAIVE_TRUNCATE_RED=1` 证明
「truncate+nowrap」必判假；`ARTIFACT_DETAIL_SN` 在产物层证明识别码行真的进了 weapp 包）。

### 3. 实现要点（逐项，含验证方式）

#### 3.1 H5（`frontend-mobile/src/pages/Detail.jsx`）

在信息卡 Card A 的价格行（`:305-313`）之后、网点信息分隔块（`:314`）之前插入：

```jsx
{/* #2967: 识别码全文只读行（标题单行省略保持 #1842；公开详情接口无 name，标题即识别码） */}
<View className="flex items-start text-xs text-zinc-500 font-bold" style={{ gap: 8, marginTop: 8 }}>
  <Text className="flex-shrink-0">识别码</Text>
  <Text data-testid="detail-sn" className="flex-1 min-w-0" style={{ whiteSpace: 'normal', wordBreak: 'break-all' }}>
    {instrument.sn || '—'}
  </Text>
</View>
```

标题行追加 `data-testid="detail-title"`（仅测试锚点，样式与 `truncate` 原样保留 → #1842 不回退）。

#### 3.2 weapp（`frontend-mobile/src/pages-weapp/Detail.jsx`）

同位置（价格行 `:281-288` 之后）插入**内联样式**版本（weapp 禁用 Tailwind 软/硬禁区类）：

```jsx
{/* #2967: 识别码全文只读行 */}
<View style={{ display: 'flex', alignItems: 'flex-start', marginTop: 8, gap: 8 }}>
  <Text style={{ fontSize: 12, color: '#71717a', fontWeight: 700, flexShrink: 0 }}>识别码</Text>
  <Text data-testid="detail-sn" style={{ fontSize: 12, color: '#71717a', fontWeight: 700, flex: 1, minWidth: 0, whiteSpace: 'normal', wordBreak: 'break-all' }}>
    {instrument.sn || '—'}
  </Text>
</View>
```

标题 `Text`（`:272`）追加 `data-testid="detail-title"`，**样式原样保留**（`whiteSpace:'nowrap'` + `textOverflow:'ellipsis'`）。

#### 3.3 render 用例（新增 `frontend-mobile/scripts/page-smoke/detail-sn-fulltext-2967.test.jsx`）

| 用例 | fixture | 断言 |
|------|---------|------|
| `R1-1`（H5，红绿靶） | `vi.stubGlobal('fetch', ...)`：`/public/instruments/inst-long` → `{ id:'inst-long', sn:LONG_SN }`（**无 `name`**，对齐 `public.go` 真实契约）；`MemoryRouter initialEntries=['/instrument?id=inst-long']` | `waitFor` 到 `[data-testid="detail-sn"]`；`textContent === LONG_SN`（逐字全码）；`className` 不含 `truncate`；`style.whiteSpace === 'normal'`；`style.wordBreak === 'break-all'`；emit `H5_SN_FULL_TEXT=1`、`H5_SN_NO_TRUNCATE=1`、`H5_SN_WORD_BREAK=break-all` |
| `R1-2`（#1842 不回退） | 同上 | `[data-testid="detail-title"]` 仍在（与 `detail-sn` 不是同一节点）、`className` 含 `truncate`、`container.textContent` 含 `押金 ¥`；emit `H5_TITLE_SINGLE_LINE=1`、`H5_DEPOSIT_PRESENT=1` |
| `R1-3`（旧形态负例，防断言自证真） | 手工建 `span{ className:'truncate', style.whiteSpace:'nowrap' }` | `fullCodeVisible(el) === false`，去掉 `truncate` 且置 `whiteSpace:normal`+`wordBreak:break-all` 后 `=== true`；emit `NAIVE_TRUNCATE_RED=1` |
| `R2-1`（weapp 形态） | 同 R1-1，但按 `cart-item-nav-2963.test.jsx` 写法 `vi.mock('../../src/platform')` 取 `index.weapp` 实现并置 `miniProgram=true` | `detail-sn` 文本全码 + `style.wordBreak==='break-all'` + `whiteSpace==='normal'`；`detail-title` 仍 `whiteSpace:'nowrap'` 且 `textOverflow:'ellipsis'`；emit `WEAPP_SN_FULL_TEXT=1`、`WEAPP_SN_WORD_BREAK=break-all`、`WEAPP_TITLE_ELLIPSIS_KEPT=1`、`WEAPP_DEPOSIT_PRESENT=1` |

`LONG_SN = 'TL-2026-0001234567890-ABCDEFG'`（无可断点长码，与 #2963 同一 fixture，保证「即便无断点也折行」的语义被真实覆盖）。
token 一律 `process.stdout.write`（`setup.js` 已 mock `console.log`，沿用 #2963 的 `emit`）。

#### 3.4 证据执行器（新增 `scripts/verify-2967.sh`）

模式 `r1|r2|r3|r4`，产物落 `docs/evidence/2967/`；首行
`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=<true|false>`，末行 `# RESULT=PASS|FAIL`；`dirty=true` 判 FAIL；
只输出 `NAME=VALUE` token（原始 vitest/build 日志留 `TMPDIR`，退出清理）。

- `r1`：`npx vitest run --config vitest.config.js <新测试文件> -t 'R1-'`（经 `heavy-run`）→ `VITEST_EXIT=0` + 7 个 token（含 `NAIVE_TRUNCATE_RED=1`）。
- `r2`：同文件 `-t 'R2-'` → `WEAPP_*` 4 token。
- `r3`：文档 token（`docs/spec/ui/ui.md` 含「信息卡展示（#2967）」「识别码」+ `wordBreak: break-all`；`docs/cases/cart.md` `seq: 4` 行含「识别码」+「全文」）。
- `r4`（回归 + 产物）：① `npm run smoke` 全量（既有文件 + 新文件）→ 解析 vitest 的 `FAIL  <file>` 行得到失败文件集，断言 `SMOKE_UNEXPECTED_RED_FILES=0`（仅允许已知既存红 `cart-item-nav-2963.test.jsx`，见 §0.1），并记录 `RECORDED_SMOKE_EXIT`；本单用例文件单独跑 `DETAIL_TEST_EXIT=0`；② `rm -rf dist-weapp` → `npm run build:weapp` → `WEAPP_BUILD_EXIT=0`，`dist-weapp/pages-weapp/detail/index.js` 含 `detail-sn` 与 `break-all`（`ARTIFACT_DETAIL_SN=1`、`ARTIFACT_BREAK_ALL=1`）；③ `dist-weapp/**/*.wxml`（除 `base.wxml`）原生 HTML 标签数 = 0（`WXML_NATIVE_TAG=0`）；④ 新增行不得引入 weapp 禁区类（diff 提取 `className` → `FORBIDDEN_CLASS_ADDED=0`）；⑤ `npx eslint src/pages/Detail.jsx src/pages-weapp/Detail.jsx <新测试文件>` → `ESLINT_ERRORS=0`。
- node 22 探测失败 → `RISK:no-node-v22` exit 3（不产生 PASS 产物）。
- **提交约定**：实现 + 用例 + 执行器提交以 `fix(issue-2967): …` 开头；证据另用 `docs(evidence): issue-2967 …` 提交（不带 `fix(issue-2967)` 前缀）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §2.8「乐器详情页加入购物车」（`:1129`） | 只有「按钮 / 身份可见性（#2962）/ 交互」，**无标题与识别码展示口径** | 新增小节「**信息卡展示（#2967）**」：① 标题 = `instrument.name \|\| instrument.sn`，**单行省略**（`truncate` / `whiteSpace:nowrap`），保持 #1842「标题与押金不交叠」；② 信息卡新增只读「识别码」行展示完整 `sn`：`whiteSpace:'normal'` + `wordBreak:'break-all'`，H5 与 weapp 同口径（`data-testid="detail-sn"`）；③ 公开详情接口 `/api/public/instruments/<id>` **不返回 `name`** → 顾客端标题即识别码，故该行是读全码的唯一路径；④ 长码即便无可断点也必须折行展示全文 | 规格缺这一条正是本轮缺口能在文档层隐身的原因（用户可见契约必须可验收） |
| `docs/cases/cart.md` C-01 `seq: 4` `displays`（`:59`） | 「乐器详情页（识别码全文、图片、价格）」——口径超前于实现 | 改为「乐器详情页（标题单行省略；信息卡「识别码」全文可读、图片、价格）」 | 用例 `displays` 必须与实现逐项对应；超前口径会让审计误判「已实现」 |
| `docs/cases/cart.md` §「条目点击与识别码全文（#2963）」（`:90-94`） | 只登记购物车标题列口径 | 追加一条：详情页识别码全文由信息卡只读行承担（`wordBreak: 'break-all'`），购物车与详情页同一语义、不同落点 | 同一用户语义的跨页口径需要在同一小节可见，避免「改了购物车仍未读全码」的重演 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 详情页识别码全文渲染（红绿靶）+ #1842 不回退 + 旧形态负例 | `frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/scripts/page-smoke/detail-sn-fulltext-2967.test.jsx` | `bash scripts/verify-2967.sh r1` | `MemoryRouter /instrument?id=inst-long`；fetch 返回 `{id:'inst-long', sn:'TL-2026-0001234567890-ABCDEFG'}`（无 `name`）；真实 `render` + `waitFor` + `fireEvent`（DOM 查询） | H5（jsdom 真实渲染） | `VITEST_EXIT=0`、`H5_SN_FULL_TEXT=1`、`H5_SN_NO_TRUNCATE=1`、`H5_SN_WORD_BREAK=break-all`、`H5_TITLE_SINGLE_LINE=1`、`H5_DEPOSIT_PRESENT=1`、`NAIVE_TRUNCATE_RED=1` | R1 |
| R2 weapp 详情页识别码全文渲染（同一渲染管线，`miniProgram=true`）+ 标题省略保留 | `frontend-mobile/src/pages-weapp/Detail.jsx`、`frontend-mobile/scripts/page-smoke/detail-sn-fulltext-2967.test.jsx` | `bash scripts/verify-2967.sh r2` | 同 R1 fixture；`vi.mock('../../src/platform')` 取 `index.weapp` 并置 `miniProgram=true`；真实 `render` + `DOM` 断言 | weapp（taro-shim jsdom 渲染） | `VITEST_EXIT=0`、`WEAPP_SN_FULL_TEXT=1`、`WEAPP_SN_WORD_BREAK=break-all`、`WEAPP_TITLE_ELLIPSIS_KEPT=1`、`WEAPP_DEPOSIT_PRESENT=1` | R2 |
| R3 文档口径（ui.md §2.8 信息卡展示 / cart.md C-01 seq 4 / #2963 小节补充） | `docs/spec/ui/ui.md`、`docs/cases/cart.md` | `bash scripts/verify-2967.sh r3` | 修后文档只读 token 断言 | 文档 | `DOC_UI_DETAIL_SN=1`、`DOC_UI_BREAK_ALL=1`、`DOC_CASES_SEQ4=1`、`DOC_CASES_SN=1`、`DOCS_EXIT=0` | R3 |
| R4 既有 smoke 全量回归 + weapp 产物锚点 / wxml 原生标签 / 禁区类 + 定向 eslint | `frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/src/pages-weapp/Detail.jsx`、`frontend-mobile/scripts/page-smoke/detail-sn-fulltext-2967.test.jsx`、`scripts/verify-2967.sh` | `bash scripts/verify-2967.sh r4` | 修后干净工作树；先 `rm -rf dist-weapp` 再构建（不复用旧产物）；全量 smoke 与 §0.1 的既存红做失败集差分；重命令经 `scripts/heavy-run.sh` | H5 + weapp 产物 | `DETAIL_TEST_EXIT=0`、`SMOKE_KNOWN_RED_FILES=cart-item-nav-2963.test.jsx`、`SMOKE_UNEXPECTED_RED_FILES=0`、`WEAPP_BUILD_EXIT=0`、`ARTIFACT_DETAIL_SN=1`、`ARTIFACT_BREAK_ALL=1`、`WXML_NATIVE_TAG=0`、`FORBIDDEN_CLASS_ADDED=0`、`ESLINT_ERRORS=0`（并记录 `RECORDED_SMOKE_EXIT`） | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `setup.js`（token=员工 → 用例内改用顾客 token）+ `vi.stubGlobal('fetch')`：`/public/instruments/inst-long` → `{id:'inst-long', sn:'TL-2026-0001234567890-ABCDEFG', stock_status:'available'}`（**无 `name`**）；`/pricing-v2` → `fixtures.pricingV2`；路由 `MemoryRouter initialEntries=['/instrument?id=inst-long']` | `render(<MemoryRouter><Routes><Route path="/instrument" element={<Detail/>}/></Routes></MemoryRouter>)`（生产组件 `frontend-mobile/src/pages/Detail.jsx`） | `docs/evidence/2967/R1-h5-sn-fulltext.txt` | 首行 provenance；`VITEST_EXIT=0`、`H5_SN_FULL_TEXT=1`（`detail-sn` 文本逐字等于长码）、`H5_SN_NO_TRUNCATE=1`（class 无 `truncate`）、`H5_SN_WORD_BREAK=break-all`、`H5_TITLE_SINGLE_LINE=1`、`H5_DEPOSIT_PRESENT=1`、`NAIVE_TRUNCATE_RED=1`；末行 `# RESULT=PASS` | `detail-sn` 节点不存在或文本被截断（`waitFor` 超时 → `VITEST_EXIT!=0`）；`detail-sn` 带 `truncate`（`H5_SN_NO_TRUNCATE=0`）；标题被改成多行（`H5_TITLE_SINGLE_LINE=0`）；负例未判假（`NAIVE_TRUNCATE_RED=0`）→ FAIL |
| R2 | 同 R1 fixture + `platform` mock 取 `index.weapp` 且 `__envState.miniProgram=true` | `render` 同一用例文件内的 weapp 形态（生产组件 `frontend-mobile/src/pages-weapp/Detail.jsx`） | `docs/evidence/2967/R2-weapp-sn-fulltext.txt` | `VITEST_EXIT=0`、`WEAPP_SN_FULL_TEXT=1`、`WEAPP_SN_WORD_BREAK=break-all`、`WEAPP_TITLE_ELLIPSIS_KEPT=1`（`detail-title` 仍 `nowrap`+`ellipsis`）、`WEAPP_DEPOSIT_PRESENT=1` | weapp 形态无识别码行；识别码行用原生 HTML 标签（不在产物渲染）；标题省略被移除（`WEAPP_TITLE_ELLIPSIS_KEPT=0`）→ FAIL |
| R3 | 修后 `docs/spec/ui/ui.md` §2.8 与 `docs/cases/cart.md`（C-01 `seq: 4` + #2963 小节） | `bash scripts/verify-2967.sh r3` | `docs/evidence/2967/R3-docs.txt` | `DOC_UI_DETAIL_SN=1`、`DOC_UI_BREAK_ALL=1`、`DOC_CASES_SEQ4=1`、`DOC_CASES_SN=1`、`DOCS_EXIT=0` | §2.8 仍无信息卡展示口径；`seq: 4` 仍写「识别码全文」而无落点说明 → FAIL |
| R4 | 修后干净工作树（2 页面 + 1 用例 + 1 执行器）；`dist-weapp` 先删除后重建；全量 smoke 失败文件集与 §0.1 既存红比对 | `bash scripts/verify-2967.sh r4` | `docs/evidence/2967/R4-smoke-artifact.txt` | `DETAIL_TEST_EXIT=0`、`SMOKE_KNOWN_RED_FILES=cart-item-nav-2963.test.jsx`、`SMOKE_UNEXPECTED_RED_FILES=0`、`WEAPP_BUILD_EXIT=0`、`ARTIFACT_DETAIL_SN=1`、`ARTIFACT_BREAK_ALL=1`、`WXML_NATIVE_TAG=0`、`FORBIDDEN_CLASS_ADDED=0`、`ESLINT_ERRORS=0`；`RECORDED_SMOKE_EXIT` 记录实测值 | 本单引入新的 smoke 失败（`SMOKE_UNEXPECTED_RED_FILES>0`）；本单用例文件不绿（`DETAIL_TEST_EXIT!=0`）；weapp 构建失败；产物无 `detail-sn`/`break-all`；wxml 出现原生标签；新增禁区类 → FAIL |

### Assertions（G0 通用口径）

- **headers**：4 份 artifact 首行 `# build=1.0.<7+ 位短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单
  `fix(issue-2967)` 提交；`docs/evidence/2967/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **section order**：R1 段序固定 `VITEST_EXIT` → `H5_SN_FULL_TEXT` → `H5_SN_NO_TRUNCATE` → `H5_SN_WORD_BREAK` →
  `H5_TITLE_SINGLE_LINE` → `H5_DEPOSIT_PRESENT` → `NAIVE_TRUNCATE_RED`；R2 段序固定 `VITEST_EXIT` → `WEAPP_SN_FULL_TEXT` →
  `WEAPP_SN_WORD_BREAK` → `WEAPP_TITLE_ELLIPSIS_KEPT` → `WEAPP_DEPOSIT_PRESENT`。
- **row count**：R1 = 7 行 token；R2 = 5；R3 = 5；R4 = 10（`DETAIL_TEST_EXIT`、`SMOKE_KNOWN_RED_FILES`、`SMOKE_UNEXPECTED_RED_FILES`、`RECORDED_SMOKE_EXIT`、`WEAPP_BUILD_EXIT`、`ARTIFACT_DETAIL_SN`、`ARTIFACT_BREAK_ALL`、`WXML_NATIVE_TAG`、`FORBIDDEN_CLASS_ADDED`、`ESLINT_ERRORS`）。
- **ID set**：`H5_SN_WORD_BREAK` / `WEAPP_SN_WORD_BREAK` 必须逐字 `break-all`（不接受 `break-word`）；
  `WXML_NATIVE_TAG` / `FORBIDDEN_CLASS_ADDED` / `ESLINT_ERRORS` 必须逐字 `0`。
- **language**：token 名全大写英文；值只允许 `0/1/整数/固定枚举`；断言文本必须来自 DOM（`textContent`/`className`/`style`），
  不得用源码 `grep` 代替 render 证据（产物行 `ARTIFACT_*` 属 weapp 包内容锚点，与 render 行分列不同 artifact）。
- **derived values**：`H5_SN_FULL_TEXT`/`WEAPP_SN_FULL_TEXT` 由 `detail-sn` 节点的 `textContent` 与 `LONG_SN` 逐字比较派生；
  `ARTIFACT_*` 由 `dist-weapp/pages-weapp/detail/index.js` 内容派生——不得由断言文本推断。
- **negative**：见 G0 各行 negative 列，每条以 token 形式固定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 采用「信息卡新增只读识别码行（`wordBreak:break-all`）」，**不**把标题放宽为 2 行 | Architect（依据 Follow-up `proposed_acceptance` ① 的二选一 + #1842 既有约束） | 本计划接受即锁定 | 改标题为 2 行需重做 H5「标题 + 押金」同行布局并回归 #1842，风险与收益不成比例；若 Owner 要求标题也全码，需另立 Issue 重做该行布局 |
| D2 标题行为**原样保留**（H5 `truncate` / weapp `nowrap+ellipsis`），仅追加 `data-testid="detail-title"` | Architect | 本计划接受即锁定 | 放宽标题会同时破坏 #1842 的「不交叠」契约，且本单无该布局改动需求 |
| D3 用例必须用「**无 `name`** 的长 `sn` 乐器」打桩（对齐 `public.go` 真实契约），不得依赖 `fixtures.instrument` 的 `name` | Architect | 本计划接受即锁定 | 用默认 fixture 会渲染 `name` 而掩盖缺陷路径（断言恒真）——这正是本轮缺口在 #2963 未暴露的原因 |
| D4 识别码行两端各自实现（weapp 用内联样式避免 Tailwind 禁区类），H5 用 className + 内联 `wordBreak` | Architect | 本计划接受即锁定 | 复用 H5 className 会让 weapp 端 `wordBreak` 类规则被 `postcss wxsCompat` 删除（静默失效） |
| D5 公开详情接口**不新增 `name` 字段** | Architect | 本计划接受即锁定 | 新增 `name` 属公开数据面/命名可见性决策（可能暴露商户内部命名），需产品裁定 → 另立 Issue（不在本单静默扩张） |
| D6 UI 证据必须 `render` + DOM 断言（`textContent`/`className`/`style`），**不用**源码 grep 代替 | Architect（`prompts/checks/verification-matrix.md`） | 本计划接受即锁定 | grep 只能证明字符在源码里，不能证明「控件渲染出来且不省略」——#2122 教训 |
| D7 weapp 产物锚点（`ARTIFACT_*`）作为补充，不与 render 行共用 artifact | Architect + Owner（`evidence_type: static` 仅用于该补充行） | 本计划接受即锁定 | 若审计认为产物锚点越界，可仅保留 render 行；但会丢失「识别码行真的进了 weapp 包」的证据 |
| D8 全量后端 `go test ./...` 与本单无关（纯前端 + 文档）：Gate Scope local，全量回归由 `npm run smoke`（前端）+ develop 批次看板 #2450 承担 | Architect + Owner | Gate Scope 绑定 #2450（已核验：OPEN + `type:batch`） | 若 #2450 关闭/换波，`/work` 必须重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D9（Rev 2）全量 smoke 门禁 = 「失败文件集 ⊆ {`cart-item-nav-2963.test.jsx`}」+ `DETAIL_TEST_EXIT=0`，**不写**绝对 `SMOKE_EXIT=0` | Architect（依据 §0.1 基线事实） | 本计划接受即锁定 | 绝对 `SMOKE_EXIT=0` 在 develop 上不可满足（既存红与本单无关），会让本单永远到不了 ready；登记唯一允许的既存红，既守住「不得引入新红」，又能在 #2964 合入后自动收敛 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2967 --summary-file docs/evidence/2967/work-summary.md --changed-files docs/evidence/2967/changed-files.txt --evidence-file docs/evidence/2967/evidence.json --report docs/evidence/2967/pre-ready-2967.json`
- 行级验证：`bash scripts/verify-2967.sh r1` … `r4`（逐行 PASS/FAIL，产物落 `docs/evidence/2967/`）。
- 前端回归：`npm run smoke`（page-smoke 全量，含本单新增用例）在本单执行一次（前端无「批次」概念，这是本项目既有回归门）。
- 部署侧（不阻塞本单 ready）：预生产真机走查「购物车点进详情 → 信息卡识别码全文可读（含长码无断点）」；执行与回评归部署侧。

## Out of Scope

- `backend/**` 任何改动（本单纯前端 + 文档）：公开详情响应字段（含 `name`）不新增（D5）。
- 购物车标题列（#2963 已收口）与 `scripts/page-smoke/cart-item-nav-2963.test.jsx`、`docs/evidence/2963/**`：不回改。
- 详情页标题排版重构（2 行换行、字号/行高调整、`#1842` 布局重做）：不在本单（D1/D2）。
- 员工端/内部后台的识别码展示（PC 员工详情与后台乐器详情）：不在本单。
- `docs/cases/h5-weapp-differences.md`：本单两端同口径，不新增差异条目（若后续只改一端，必须先补该文档）。
- 其他页面（Checkout / 订单详情 / 维修单）的识别码展示：不需读全码（非顾客决策入口），不在本单。
- 全量后端测试与迁移：不涉及（无后端改动）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2967.sh r1` | `docs/evidence/2967/R1-h5-sn-fulltext.txt` | exit 0 且含 `VITEST_EXIT=0`、`H5_SN_FULL_TEXT=1`、`H5_SN_NO_TRUNCATE=1`、`H5_SN_WORD_BREAK=break-all`、`H5_TITLE_SINGLE_LINE=1`、`H5_DEPOSIT_PRESENT=1`、`NAIVE_TRUNCATE_RED=1` | PASS（7 项 token 全为期望值） | `detail-sn` 缺失或文本被截断（`H5_SN_FULL_TEXT=0`）；`detail-sn` 仍 `truncate`；标题被改成多行；负例未判假 → FAIL | dev |
| R2 | `bash scripts/verify-2967.sh r2` | `docs/evidence/2967/R2-weapp-sn-fulltext.txt` | exit 0 且含 `VITEST_EXIT=0`、`WEAPP_SN_FULL_TEXT=1`、`WEAPP_SN_WORD_BREAK=break-all`、`WEAPP_TITLE_ELLIPSIS_KEPT=1`、`WEAPP_DEPOSIT_PRESENT=1` | PASS（5 项 token 全为期望值） | weapp 形态无识别码行 / 用了原生 HTML 标签 / 标题省略被移除 → FAIL | dev |
| R3 | `bash scripts/verify-2967.sh r3` | `docs/evidence/2967/R3-docs.txt` | exit 0 且含 `DOC_UI_DETAIL_SN=1`、`DOC_UI_BREAK_ALL=1`、`DOC_CASES_SEQ4=1`、`DOC_CASES_SN=1`、`DOCS_EXIT=0` | PASS（5 项 token 全为期望值） | §2.8 缺信息卡口径、`seq: 4` 未改、`#2963` 小节未补 → FAIL | dev |
| R4 | `bash scripts/verify-2967.sh r4` | `docs/evidence/2967/R4-smoke-artifact.txt` | exit 0 且含 `DETAIL_TEST_EXIT=0`、`SMOKE_KNOWN_RED_FILES=cart-item-nav-2963.test.jsx`、`SMOKE_UNEXPECTED_RED_FILES=0`、`WEAPP_BUILD_EXIT=0`、`ARTIFACT_DETAIL_SN=1`、`ARTIFACT_BREAK_ALL=1`、`WXML_NATIVE_TAG=0`、`FORBIDDEN_CLASS_ADDED=0`、`ESLINT_ERRORS=0`（并记录 `RECORDED_SMOKE_EXIT`） | PASS（9 项判据 token + 1 项记录；判据全为期望值） | 出现既存红以外的 smoke 失败文件、本单用例文件不绿、weapp 构建失败、产物缺锚点、wxml 原生标签、新增禁区类、eslint error → FAIL | dev |

### Files（变更文件清单）

- `frontend-mobile/src/pages/Detail.jsx`
- `frontend-mobile/src/pages-weapp/Detail.jsx`
- `frontend-mobile/scripts/page-smoke/detail-sn-fulltext-2967.test.jsx`
- `scripts/verify-2967.sh`
- `docs/spec/ui/ui.md`
- `docs/cases/cart.md`
- `docs/evidence/2967/plan.md`
- `docs/evidence/2967/R1-h5-sn-fulltext.txt`
- `docs/evidence/2967/R2-weapp-sn-fulltext.txt`
- `docs/evidence/2967/R3-docs.txt`
- `docs/evidence/2967/R4-smoke-artifact.txt`
- `docs/evidence/2967/evidence.json`
- `docs/evidence/2967/changed-files.txt`
- `docs/evidence/2967/work-summary.md`
- `docs/evidence/2967/pre-ready-2967.json`

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | vitest jsdom 真实 render（H5 形态），DOM 断言文本/class/style + 旧形态负例 |
| R2 | runtime | vitest jsdom 真实 render（weapp 形态，taro-shim + `miniProgram=true`） |
| R3 | static | 文档口径 token（规格/用例与实现同语义） |
| R4 | runtime | `npm run smoke` 全量回归 + `build:weapp` 产物锚点 + wxml/禁区类探针 + eslint（产物锚点属补充静态锚点） |

### Workload

- Size: L
- Basis: 6 个非证据文件（2 页面实现 + 1 render 用例 + 1 证据执行器 + 2 文档）、4 条证据行、触碰用户可见 UI 契约（详情页信息卡）与 UI 规格文档；无 migration/API/DB/跨仓依赖
- Confidence: high（render 基建与旧形态负例范式已在 #2963 落地；Rev 2 已把「全量 smoke 基线红」这一唯一不可满足项收敛为差分口径 + 登记既存红（§0.1 / D9））

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2967/R1-h5-sn-fulltext.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2967/R2-weapp-sn-fulltext.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2967/R3-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2967/R4-smoke-artifact.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*


