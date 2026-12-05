## Accepted Plan (Rev 1) — #3080 首页分类行去掉「全部」并默认落第一个一级分类

Issue: #3080 — [Task] Home category bar: drop All tab, default to first category
Checks-Index: v1

**Tags**: code:js, doc
**依赖**: #3048

> **Architect 裁定摘要（`origin/develop` @ `2c54a6953`，只读核对）**
>
> 1. 现状：首页分类行首项是前端硬编码的「全部」（`frontend-mobile/src/pages/Home.jsx:567`、`frontend-mobile/src/pages-weapp/Home.jsx:647`，`{ id: null, name: '全部' }`）；`selectedCategory` 初值取 URL 的 `category_id`（H5 `Home.jsx:90/97`，weapp `:136/143`），为空时不带 `category_id` 请求 `GET /api/public/instruments`（`Home.jsx:178`、weapp `:296`）→ 默认视图永远是全库。
> 2. 分类接口已由服务端按 `sort ASC, created_at ASC` 排序（`backend/handlers/public.go:519`），因此 `categories.filter(c => !c.parent_id)` **保序**即为「按 sort 升序」，`topCategories[0]` 就是默认分类 —— 前端**不再二次排序**（二次排序会与运营侧排序口径分叉）。
> 3. 当前 mount effect 把 `fetchCategories()` 与 `fetchInstruments()` 并发触发（`Home.jsx:255-258`、weapp `:373-378`），且该 effect 的依赖里含 `fetchInstruments`（随 `selectedCategory` 变身份）→ 每次切分类都会**重复拉分类**。本单拆成「分类一次」「列表按已解析分类」两个 effect，同时满足 D2 门控。
> 4. `Home.jsx` 与 `pages-weapp/Home.jsx` 是两份独立实现，任何单侧改动都会造成未登记的跨端差异（`docs/cases/h5-weapp-differences.md` 强制登记）；本单**必须同批改两端**，因此不拆成两个子 Issue（拆分会把「两端一致」拆成第三个返工单）。
> 5. 文档目前**没有**描述首页分类行首项（`docs/spec/ui/ui.md` 只在 381 行写了价格胶囊；`docs/topics/frontpage.md` §2.6 只写排序），所以本单是**补规格 + 改行为**同批提交，不是「改一条已有规则」。

### 0. 现状核对（`origin/develop` @ `2c54a6953`，只读）

| # | 位置 | 现状 | 处置 |
|---|---|---|---|
| 1 | `frontend-mobile/src/pages/Home.jsx:567` | 顶部分类行 `items = [{ id: null, name: '全部' }, ...topCategories]` | 改为 `items = topCategories`；二级菜单的「全部」（`:572`）**保留** |
| 2 | `frontend-mobile/src/pages/Home.jsx:90/97` | `selectedCategory` 初值直接取 URL，无默认分类解析 | 新增 `categoryState: loading/ready/empty/failed` 与 `activeCategoryId` 推导 |
| 3 | `frontend-mobile/src/pages/Home.jsx:255-258` | 分类与乐器并发取数（先拉全库再切分类的闪现根因） | 列表 effect 门控在 `categoryState !== 'loading'` |
| 4 | `frontend-mobile/src/pages/Home.jsx:162-170` | `fetchCategories` 静默吞错（`catch {}`），无法区分失败/空 | 区分 `failed`（回退全库 + 提示）与 `empty`（空态，不请求） |
| 5 | `frontend-mobile/src/pages/Home.jsx:281-286` | `handleCategoryChange(null)` 会 `params.delete('category_id')` | 顶栏已无「全部」，该分支仅保留兼容；主动点击一律写 `?category_id=` |
| 6 | `frontend-mobile/src/pages/Home.jsx:529` | 空列表文案固定「暂无乐器」 | 三种文案：`暂无分类` / `该分类暂无可用乐器` / `暂无乐器` |
| 7 | `frontend-mobile/src/pages-weapp/Home.jsx:647` | 与 H5 同构硬编码「全部」 | 同步改；`HomeInstrumentList`（`:848-879`）新增 `emptyText` |
| 8 | `frontend-mobile/src/pages-weapp/Home.jsx:373-378` | 同上并发取数 | 同步门控；`useDidShow`（`:388-413`）refetch 用已解析分类 |
| 9 | `frontend-mobile/src/pages-weapp/Home.jsx:438-440` | `handleCategoryChange` 只写 state（无 URL） | 保持；机制差异登记到差异清单 |
| 10 | `frontend-mobile/scripts/page-smoke/home-sort.test.jsx:143/152/179/185/828/856` | fetch mock 用「任何 category 都过滤成 1 条」表达分类切换 | 默认分类语义变更后**必须翻转夹具**（见 §2 F1–F4） |
| 11 | `docs/spec/ui/ui.md:381` / `docs/topics/frontpage.md:192` / `docs/cases/h5-weapp-differences.md:47` | 无分类行首项/默认落点规格；差异清单无对应行 | 补规格 + 新增差异行（见 §3 B7） |

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  - 分类条目与顺序：`GET /api/public/categories` 响应（服务端 `sort ASC, created_at ASC`，`backend/handlers/public.go:519`），前端只消费**不重排**；默认分类 = 该响应里 `parent_id == null` 的第一条。
  - 请求形状（是否带 `category_id`、`pageSize`、`sort`）：`frontend-mobile/scripts/page-smoke/*.test.jsx` 的 fetch mock 捕获到的真实 URL，不是源码 grep。
  - 用户可见文案：渲染后的 DOM（`screen` / `document.querySelectorAll`）。
- **修前快照**：`git show origin/develop:frontend-mobile/scripts/page-smoke/home-sort.test.jsx` 与 §2 列出的夹具/断言行号，作为翻转基线。
- **兼容性硬约束（修前记录、修后逐项相等）**：三态价格胶囊文案/尺寸/回顶、`SORT_QUERY` 与 `SORT_PAGE_SIZE=50`、`#3048` 的服务端排序取数、实例缓存键 `tenant|category_id|sort` 与失效规则、`trimHomeInstrument` 11 键白名单、二级菜单「← 返回 / 全部 / 子分类」与「点二级全部按父分类过滤」、`menuStick` 与 Z 轴布局、页脚「加载中… / 已全部加载」。
- **损坏输入拒绝**：
  - 分类响应 `code != 20000`、非 JSON、`list` 非数组 → 一律 `failed`（回退全库 + `分类加载失败`），不得当 `empty`；
  - `list` 为空数组，或过滤后**没有** `parent_id == null` 的条目 → `empty`（`暂无分类`，**不发乐器请求**）；
  - URL `category_id` 不在分类集合内 → 落默认分类（见 D8），不得带着失效 id 请求。
- **工具盲区（必须手工/独立验证的部分）**：
  1. vitest 只跑 `scripts/page-smoke/**/*.test.jsx`（`frontend-mobile/vitest.config.js` 的 `include`），`@tarojs/components` 由 `src/taro-shim.js`、`@tarojs/taro` 由 `scripts/page-smoke/taro-stub.js` 替身 → 断言的是「组件在 DOM 中的行为」，**不等于**真机 wxml 渲染；真机由 Owner 在预体验版回评（Out of Scope）。
  2. weapp 产物探针（编译后 wxml 无原生 HTML 标签）由批次 gate 承担，本单不跑 `npm run build:weapp`。
  3. `skeleton` 条数用 `data-testid` 计数，不依赖 CSS 计算宽度（jsdom 无布局）。
- **Selector 结果（`WARN:CHECK_UNKNOWN_TAG status:todo`）**：`status:todo` 是状态标签不是任务特征标签，无法映射 checks 模块 → 记录于此，不静默忽略。
- **未选中的模块（`SKIP:CHECK_NOT_SELECTED <module>`）**：`frontend-ui-interaction-check`、`render-smoke-check`、`i18n-scan`、`ux-walkthrough`、`presentation-contract`、`core-doc-check`、`diag-feasibility` 未返回 → 改为内联最小步骤：角色×状态沙盘（访客/顾客单一角色，无新增控件类别）、`captureRender` 零 fatal console、新增文案沿用「中文源串即 key」既有写法（不进 `zh-CN.json`，与 `暂无乐器` 一致）。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 断言（文件:行 / 用例） | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | `home-sort.test.jsx:143-158` `installHomeFetch` | `const visible = category ? list.filter(item => item.id === 'high') : list`（任何分类都变成 1 条） | 只有 `category === 'cat-piano'` 才过滤；默认分类 `cat-guitar` 返回完整序列 | 默认落点从「无分类」变成「第一个一级分类」，旧夹具会把默认视图误判成「分类内 1 条」 |
| F2 | `home-sort.test.jsx:172-199` `installHeldAppendFetch` | `if (category) list = list.filter(...)`；挂起分支 `if (!category && !sort)` | 过滤仅 `cat-piano`；挂起分支改 `if (category !== 'cat-piano' && !sort)` | 同上；否则 R2b 的「挂起第 2 页」永不放行 |
| F3 | `home-sort.test.jsx:825-845` `installFailSortAppendFetch` | `if (category) list = list.filter(...)` | 过滤仅 `cat-piano` | 同上 |
| F4 | `home-sort.test.jsx:850-869` `installHeldSortFetch` | `if (category) list = list.filter(...)` | 过滤仅 `cat-piano` | 同上 |
| F5 | `home-sort.test.jsx:355-357` `R1 switches to the server order in ONE paginated request` | 首屏请求 URL 不含 `category_id`；`instrumentRequests.length === 1` | **必须仍为 1 个请求**，且 URL 含 `category_id=cat-guitar` + `pageSize=50` | 门控 + 默认分类；请求数不得因解析默认分类而 +1 |
| F6 | `home-sort.test.jsx:676-724` `R7`、`:564-660` `R4`、`:724-820` `R2b`、`:872-960` `R2c` | 以「默认 = 全库」构造（首屏顺序 = `DEFAULT_ORDER`） | **顺序断言不变**（F1–F4 让默认分类返回同一序列），分类切换断言（点「钢琴」→ 只剩 `高价琴`）不变 | 只翻转夹具语义，不翻转业务期望 |
| F7 | `home-sort.test.jsx` 全文件 `renderHome(...)` 后立即断言 `instrumentRequests.length` | 分类响应与乐器请求并发 | 仍为 1 次（分类 mock 同步返回，门控在同一 tick 内解除） | 门控不得引入第二次请求/重复分类拉取 |
| F8 | `home-sort.test.jsx` 既有 19 个用例（18 个 + 布局） | 分类栏含「全部」但不参与断言 | 用例**不改断言语义**；新语义只由 `home-default-category-3080.test.jsx` 覆盖 | 避免把 #3048 的排序契约与 #3080 的默认分类契约混在一个文件 |
| F9 | `docs/spec/ui/ui.md:381` / `docs/topics/frontpage.md:192` / `docs/cases/h5-weapp-differences.md:47` | 未描述分类行首项；差异清单无默认分类行 | 补规格 + 新增 A22 行（URL vs 页面实例 state 机制差异，用户可见语义两端相同） | AGENTS.md 跨端差异登记强制 |
| F10 | 二级菜单「全部」（`Home.jsx:572` / weapp `:650`） | 保留 | **保持**（D4） | 需求明确二级「全部」不删 |
| F11 | 「暂无乐器」文案（`Home.jsx:529` / weapp `:874`） | 唯一空态 | **保持**给「回退全库且为空」；另外新增两种文案（D5/D6） | 不得把所有空态合并成一句 |

### 3. 变更点（逐项，含验证方式）

- **B1 分类状态机与默认解析（H5 `frontend-mobile/src/pages/Home.jsx`）**：
  - 新增 `categoryState`（`loading` / `ready` / `empty` / `failed`）；`fetchCategories` 按 code/异常分流（不再 `catch {}` 静默）。
  - 新增 `activeCategoryId` = 显式选择（URL/state，且在分类集合内）→ 否则 `ready` 时 `topCategories[0].id` → 否则 `null`（仅 `failed` 回退路径为 `null`）。
  - 列表取数改用 `activeCategoryId`（`buildListUrl` / 缓存键 / `handleSortToggle` 的键全部同源）。
  - mount effect 拆分：分类 + banner 各一次；列表 effect 依赖 `[categoryState, activeCategoryId]`，`loading` 与 `empty` 时**不发请求**（`empty` 还要把 `loading` 置 false 以退出骨架）。
  - URL：无参 = 默认分类且**不写 URL**；主动点击（含第一个分类）写 `?category_id=`；返回/后退导致无参时回落到默认分类；`category_id` 在集合内但为二级分类 → 直接作为过滤条件（不覆盖）。
  - 验证：R2（`H5_*` 全部 token）。
- **B2 分类栏与空态（H5 同一文件）**：
  - `MenuContent` 的 `items` 去掉硬编码「全部」，改为 `topCategories`；二级 `displayItems` 保持 `← 返回 / 全部 / 子分类…`。
  - 新增 `categoryState` prop：`loading` → 视口内渲染 4 个 `72×16` 灰条（`data-testid="home-category-skeleton"` 容器 + 每根 `data-testid="home-category-skeleton-bar"`），容器高度/内边距/胶囊位置**不变**（48px、`pointer-events` 不变，禁用 `&&` 改变外层高度 → 防回弹）。
  - `failed` → 视口内渲染 `分类加载失败`（内联 style，`fontSize: 12`，`rgba(255,255,255,0.85)`），不遮挡 52×32 价格胶囊（胶囊在 `availWidth` 之外）。
  - 列表空态三分支：`categoryState === 'empty'` → `暂无分类`；否则 `activeCategoryId` 为真 → `该分类暂无可用乐器`；否则 `暂无乐器`。
  - 验证：R2（`H5_NO_ALL_TAB` / `H5_SKELETON_BARS` / `H5_FAIL_HINT` / `H5_EMPTY_CATEGORY_TEXT` / `H5_EMPTY_CATEGORY_INSTRUMENTS_TEXT`）。
- **B3 weapp 同步（`frontend-mobile/src/pages-weapp/Home.jsx`）**：与 B1/B2 同构；`HomeInstrumentList` 新增 `emptyText` prop（默认 `暂无乐器`，保持既有调用兼容）；`useDidShow` refetch 仅在 `categoryState === 'ready' | 'failed'` 时执行，且用已解析分类；`switchTab` 返回保留已选分类，`reLaunch` 重新解析默认。验证：R2（`WEAPP_*` + `PARITY_DIFFS`）。
- **B4 测试（新增 `frontend-mobile/scripts/page-smoke/home-default-category-3080.test.jsx`）**：用独立夹具（`吉他/电吉他/钢琴/三角钢琴`，含父子关系）覆盖 §4 矩阵 1–4 行；H5 与 weapp 两套用例在同一 vitest 运行内；所有 token 经 `emitTokens` 输出（并镜像 `VERIFY_TOKEN_FILE`，与 #3048/#2993 同约定）。验证：R2。
- **B5 夹具翻转（`frontend-mobile/scripts/page-smoke/home-sort.test.jsx`）**：按 §2 F1–F4 改 4 处 mock，按 F5 补 1 条「默认落点请求含 `category_id` 且仍只有 1 个请求」断言；其余断言逐条保持不变。验证：R2（`VITEST_EXIT=0` 覆盖该文件）+ R3。
- **B6 证据脚本（`scripts/verify-3080.sh`）**：`source scripts/verify-lib.sh`；一次调用产出全部三份 artifact（provenance 首行 + 本合同 token + 末行 `RESULT:`），重命令（vitest / eslint）经 `scripts/heavy-run.sh` 持 host 锁；末尾 `verify_lib_finish 3080`。验证：R1/R2/R3。
- **B7 文档（`docs/spec/ui/ui.md`、`docs/topics/frontpage.md`、`docs/cases/h5-weapp-differences.md`）**：见 `## Core Update`。验证：R1。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R2 默认分类落点 + 取数门控 + 骨架 | `frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx` | 首页 `/`（H5）、`/pages-weapp/home/index`（weapp） | 首次进入且无 `category_id`；分类响应先挂起再放行 | H5 + weapp | 分类行首项 = 第一个一级分类且无「全部」；分类未返回期间乐器请求计数 = 0；骨架条 4 根；放行后**恰好 1 个**乐器请求且 `category_id=<第一个分类>` | `render(` + `screen` + `fireEvent` 驱动的 vitest 产物 `docs/evidence/3080/R2-ui-default-category.txt`（H5_NO_ALL_TAB / H5_FIRST_ITEM_DEFAULT / H5_DEFAULT_REQUEST_HAS_CATEGORY / H5_ONLY_ONE_LIST_REQUEST / H5_INSTRUMENTS_BEFORE_CATEGORIES / H5_SKELETON_BARS 及 WEAPP_ 同名 token） |
| R2 失败回退 / 空分类 / 分类下无乐器 | 同上两文件 | 同上 | 分类接口 5xx；分类返回空数组；分类存在但该分类乐器为 0 | H5 + weapp | 失败 → 乐器请求**不带** `category_id`、出现 `分类加载失败`、列表非空；空分类 → `暂无分类` 且 0 个乐器请求；分类内无乐器 → `该分类暂无可用乐器` | 同 R2 artifact（`render(` + `screen` 渲染断言；H5_FAIL_FALLBACK_NO_CATEGORY / H5_FAIL_HINT / H5_FAIL_LIST_NONEMPTY / H5_EMPTY_CATEGORY_NO_REQUEST / H5_EMPTY_CATEGORY_TEXT / H5_EMPTY_CATEGORY_INSTRUMENTS_TEXT 及 WEAPP_ 同名 token） |
| R2 二级「全部」保留 + URL 语义 + 失效 id 回落 | `frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/scripts/page-smoke/home-default-category-3080.test.jsx` | H5 `/`、`/?category_id=<一级>`、`/?category_id=<已删除id>`；weapp 页面实例 | 进入二级菜单；用户点第二个一级分类；URL 带失效 id | H5 + weapp | 二级项 = `← 返回 / 全部 / 子分类…`，点「全部」仍按父分类过滤；H5 无参 URL 保持空、点分类后 URL 为 `?category_id=<第二分类>`、带参进入直接按该分类过滤（不先拉默认）；失效 id 回落默认分类 | `fireEvent` + `screen.getByTestId('loc')` 断言 `location.search`，产物同 R2（H5_SUBMENU_ALL_KEPT / H5_URL_DEFAULT_EMPTY / H5_URL_CLICK_WRITTEN / H5_URL_DEEP_LINK / H5_INVALID_URL_FALLS_BACK / WEAPP_SUBMENU_ALL_KEPT） |
| R2 双端一致性 | `frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx` | 两端同名场景逐行对照 | 上述三行的每个状态 | H5 + weapp | 同一状态下两端断言结果相同（差异 0），机制差异（H5 写 URL / weapp 用页面实例 state）登记到 `docs/cases/h5-weapp-differences.md` | 同 R2 artifact（同一 `render(` 运行内 PARITY_DIFFS=0）+ R1（H5WEAPP_DOC_ROW=1） |
| R1 口径文档同步 | `docs/spec/ui/ui.md`、`docs/topics/frontpage.md`、`docs/cases/h5-weapp-differences.md` | 静态口径扫描 | 修后 HEAD | 文档 | 三份文档命中新口径（首项 = 第一个一级分类、无「全部」、默认落点不写 URL、三种空态文案、失败回退全库 + 提示）；旧口径 0 命中；移除新段落的副本使检测器翻红（负例探针） | `docs/evidence/3080/R1-doc-contract.txt`（UI_DOC_CATEGORY_DEFAULT / FRONTPAGE_DOC_CATEGORY_DEFAULT / H5WEAPP_DOC_ROW / DOC_STALE_ALL_TAB / R1_NEGATIVE_PROBE） |
| R3 静态质量 | `frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/scripts/page-smoke/home-default-category-3080.test.jsx` | 定向 ESLint | 修后 HEAD | Node 22 + ESLint | 无 `no-undef` 错误，退出码 0 | `docs/evidence/3080/R3-eslint.txt`（ESLINT_NO_UNDEF / ESLINT_EXIT） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3080.sh` | `docs/evidence/3080/R1-doc-contract.txt` | exit 0；首行 provenance；含 `UI_DOC_CATEGORY_DEFAULT=1`、`FRONTPAGE_DOC_CATEGORY_DEFAULT=1`、`H5WEAPP_DOC_ROW=1`、`DOC_STALE_ALL_TAB=0`、`R1_NEGATIVE_PROBE=1`；末行 `RESULT: PASS` | 5 token 全为期望值 | 任一份文档未写新口径 → 对应 token 非期望值判红；文档仍写「分类栏首项为「全部」」→ `DOC_STALE_ALL_TAB` 非期望值判红；删掉新段落副本后检测器仍为 1 → `R1_NEGATIVE_PROBE` 非期望值判红 | dev |
| R2 | `bash scripts/verify-3080.sh` | `docs/evidence/3080/R2-ui-default-category.txt` | exit 0；首行 provenance；含 `H5_NO_ALL_TAB=1`、`H5_FIRST_ITEM_DEFAULT=1`、`H5_DEFAULT_REQUEST_HAS_CATEGORY=1`、`H5_ONLY_ONE_LIST_REQUEST=1`、`H5_INSTRUMENTS_BEFORE_CATEGORIES=0`、`H5_SKELETON_BARS=4`、`H5_FAIL_FALLBACK_NO_CATEGORY=1`、`H5_FAIL_HINT=1`、`H5_FAIL_LIST_NONEMPTY=1`、`H5_EMPTY_CATEGORY_NO_REQUEST=1`、`H5_EMPTY_CATEGORY_TEXT=1`、`H5_EMPTY_CATEGORY_INSTRUMENTS_TEXT=1`、`H5_SUBMENU_ALL_KEPT=1`、`H5_URL_DEFAULT_EMPTY=1`、`H5_URL_CLICK_WRITTEN=1`、`H5_URL_DEEP_LINK=1`、`H5_INVALID_URL_FALLS_BACK=1`、`WEAPP_NO_ALL_TAB=1`、`WEAPP_FIRST_ITEM_DEFAULT=1`、`WEAPP_DEFAULT_REQUEST_HAS_CATEGORY=1`、`WEAPP_INSTRUMENTS_BEFORE_CATEGORIES=0`、`WEAPP_SKELETON_BARS=4`、`WEAPP_FAIL_FALLBACK_NO_CATEGORY=1`、`WEAPP_FAIL_HINT=1`、`WEAPP_EMPTY_CATEGORY_TEXT=1`、`WEAPP_EMPTY_CATEGORY_NO_REQUEST=1`、`WEAPP_SUBMENU_ALL_KEPT=1`、`PARITY_DIFFS=0`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 29 token 全为期望值 | 分类行仍渲染「全部」→ `H5_NO_ALL_TAB` 非期望值；分类未就绪就发乐器请求 → `H5_INSTRUMENTS_BEFORE_CATEGORIES` 大于 0；默认解析引入第二个请求 → `H5_ONLY_ONE_LIST_REQUEST` 非期望值；失败回退仍带 `category_id` → `H5_FAIL_FALLBACK_NO_CATEGORY` 非期望值；空分类仍请求全库 → `H5_EMPTY_CATEGORY_NO_REQUEST` 非期望值；点分类未写 URL → `H5_URL_CLICK_WRITTEN` 非期望值；weapp 未同步 → 任一 `WEAPP_*` 非期望值或 `PARITY_DIFFS` 大于 0 | dev |
| R3 | `bash scripts/verify-3080.sh` | `docs/evidence/3080/R3-eslint.txt` | exit 0；首行 provenance；含 `ESLINT_NO_UNDEF=0`、`ESLINT_EXIT=0`；末行 `RESULT: PASS` | 2 token 全为期望值 | 引入未定义标识符（如漏 import `useMemo`）→ `ESLINT_NO_UNDEF` 大于 0 判红；eslint 配置错误 → `ESLINT_EXIT` 非 0 判红 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 三份文档的目标段落（`ui.md` 381 行邻域、`frontpage.md` §2.7 邻域、差异清单 A21 邻域） | `bash scripts/verify-3080.sh` | `docs/evidence/3080/R1-doc-contract.txt` | 新口径关键字 3 处命中、旧口径 0 命中、负例探针 1 | 任一文档未改 → 对应 token 0；删掉新段落副本后检测器仍绿 → 探针 0 |
| R2 | 分类夹具 `[{吉他,parent:null,sort:1},{电吉他,parent:吉他,sort:1},{钢琴,parent:null,sort:2},{三角钢琴,parent:钢琴,sort:1}]`；乐器夹具按分类返回；分类响应：正常 / 挂起 / 500 / 空数组 四种 | `bash scripts/verify-3080.sh` | `docs/evidence/3080/R2-ui-default-category.txt` | 首屏请求 URL 的 `category_id` == `吉他` 的 id 且请求数 == 1；分类挂起期间请求数 == 0；骨架条 == 4；失败场景请求 URL 无 `category_id` 且出现 `分类加载失败`；空分类场景请求数 == 0 且出现 `暂无分类`；分类内无乐器出现 `该分类暂无可用乐器`；二级面板含 `← 返回` 与 `全部`；`location.search` 三态（空 / `?category_id=<钢琴>` / 带失效 id 回落）正确；两端 token 逐项相等 | 去掉门控 → 分类挂起期间请求数大于 0；保留「全部」→ 首项 token 非期望值；失败回退带 `category_id` → 对应 token 非期望值；URL 写入默认值 → `H5_URL_DEFAULT_EMPTY` 非期望值 |
| R3 | 4 个源/测试文件（2 个页面 + 1 个新测试 + 1 个翻转测试） | `bash scripts/verify-3080.sh` | `docs/evidence/3080/R3-eslint.txt` | `ESLINT_NO_UNDEF=0`、`ESLINT_EXIT=0`、`RESULT: PASS` | 漏 import → `ESLINT_NO_UNDEF` 大于 0 |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，第二行 `GENERATED_AT_HEAD=<sha>`。
- **title/section order**：provenance → `GENERATED_AT_HEAD` → 本合同 token → `RESULT: PASS|FAIL`。
- **ID set**：R1 = 5 token；R2 = 29；R3 = 2；不得增删（`verify_lib_finish` 逐行对账）。
- **language**：token 名全大写英文，取值整数（`0/1` 或计数）。
- **derived values**：`H5_SKELETON_BARS` / `WEAPP_SKELETON_BARS` 由 `data-testid="home-category-skeleton-bar"` 的实际节点数派生；`H5_ONLY_ONE_LIST_REQUEST` 由 fetch mock 记录的乐器请求数组长度派生；不得手填。
- **semantic rubric（R2，评审角色 = Auditor）**：断言必须来自**渲染后的 DOM** 与 **fetch mock 捕获的真实 URL**，禁止用源码 grep、helper 单测或产物字符串替代；H5 与 weapp 两套用例必须出现在同一次 vitest 运行里。
- **negative**：见 G0 negative 列；`negative_result` 必须写入 `docs/evidence/3080/evidence.json`。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3080/R1-doc-contract.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3080/R2-ui-default-category.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3080/R3-eslint.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

并写 `commit` / `dirty:false` / `plan_sha256` / `tooling_commit`。

## Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | 首页只写了价格胶囊规格（381 行起），无分类行首项/默认落点/空态规格 | 新增「首页分类行与默认分类（#3080）」规格表：首项 = 第一个一级分类（无「全部」）、默认落点与 URL 语义、分类未就绪的骨架与门控、失败回退文案、三种空态文案、二级「全部」保留 | 行为变更必须有 UI 规格，否则后续会被当成缺陷回退 |
| `docs/topics/frontpage.md` | §2.6 只写价格排序；无默认分类与取数门控 | 新增 §2.7「首页分类行与默认分类」：默认分类解析、`categoryState` 四态、取数门控（分类未就绪不发列表请求）、失败回退全库 + `分类加载失败`、空分类不请求、空态三文案、URL 语义（默认不写、点击写入） | 首页取数口径文档必须与实现同源（#2993/#3048 同族约定） |
| `docs/cases/h5-weapp-differences.md` | 差异清单无首页默认分类行 | 新增 A22 行：机制差异 = H5 用 `?category_id=` 同步 URL（刷新/后退可恢复）vs weapp 无 URL 用页面实例 state（`switchTab` 保留、`reLaunch` 重解析）；用户可见语义两端一致（首项、默认落点、空态、失败回退） | AGENTS.md 强制登记跨端差异，禁止静默引入 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|---------------------------|
| D1 默认分类 = 分类响应中 `parent_id == null` 的第一条（服务端已按 `sort ASC, created_at ASC` 排序），前端不重排 | Architect | 本计划接受即锁定 | 前端二次排序 → 与运营侧排序口径分叉，R2 默认落点 token 判红 |
| D2 分类未就绪（`loading`）时不发乐器请求，分类栏 4 根 `72×16` 灰条 + 列表既有骨架 | Architect | 本计划接受即锁定 | 先拉全库再切分类的闪现回归 → `H5_INSTRUMENTS_BEFORE_CATEGORIES` 大于 0 判红 |
| D3 无参 URL = 默认分类且**不写 URL**；用户主动点击（含第一个分类）才写 `?category_id=` | Architect | 本计划接受即锁定 | 默认值写入 URL → `H5_URL_DEFAULT_EMPTY` 非期望值 判红（浏览器历史被污染） |
| D4 二级菜单内的「全部」（父分类）保留，进入二级自动选中父分类的既有行为不变 | Architect | 本计划接受即锁定 | 删除二级「全部」→ `H5_SUBMENU_ALL_KEPT` 非期望值 判红（越界） |
| D5 文案三分支：`暂无分类`（分类为空）/ `该分类暂无可用乐器`（分类内无乐器）/ `暂无乐器`（回退全库且为空） | Architect | 本计划接受即锁定 | 合并成一句 → 对应用例判红 |
| D6 分类**请求失败** → 回退全库（不带 `category_id`）+ `分类加载失败` 提示；分类**成功但为空** → `暂无分类` 且不发乐器请求。两条路径不得合并 | Architect | 本计划接受即锁定 | 失败也显示空态（用户无法浏览）→ `H5_FAIL_LIST_NONEMPTY` 非期望值；空分类回退全库 → `H5_EMPTY_CATEGORY_NO_REQUEST` 非期望值 |
| D7 分页与取数口径不变：`pageSize=SORT_PAGE_SIZE=50`、`sort=price_asc\|price_desc` 由服务端承担、缓存键 `tenant\|category_id\|sort` 与失效规则不变 | Architect | 本计划接受即锁定 | 改动取数口径 → #3048 契约回归（审计 REJECT） |
| D8 URL 的 `category_id` 在分类集合内且为**二级分类** → 直接作为过滤条件（不覆盖为默认）；不在集合内（已删除/非法）→ 落默认分类，state 清空但**不改写 URL**（刷新幂等）。依据：#3080 body「实现口径 1」首句与次句冲突，Architect 采信更具体的次句（保留深链），并把非法 id 归入首句的「不属于一级分类」场景 | Architect | 本计划接受即锁定 | 按首句字面执行会杀掉二级深链 → `H5_URL_DEEP_LINK` 非期望值；不做非法 id 回落 → `H5_INVALID_URL_FALLS_BACK` 非期望值 |
| D9 分类请求只在 mount（H5）/首次挂载（weapp）拉取一次，不再随分类切换重复拉取 | Architect | 本计划接受即锁定 | 重复拉取 → 每次切分类多 1 个请求（与 #2993/#3048 的请求预算冲突） |
| D10 不拆分为 H5/weapp 两个子 Issue：两端必须同批改，拆分本身会引入未登记的跨端差异 | Architect | 本计划接受即锁定 | 只改一侧 → `PARITY_DIFFS` 大于 0 判红 |
| D11 真机 wxml 探针、`npm run build:weapp`、真机视觉回评不在本单（批次 gate / Owner 承担） | Owner | 批次 gate 波次执行 | 以真机探针为由拒绝本单收口 = 与既有 #3048 口径冲突 |

## Out of Scope

- 不改后端（`GET /api/public/categories` 排序、`GET /api/public/instruments` 取数均不改）。
- 不新增「全库浏览」页面或入口；H5 无 `/instruments` 路由，本单不补。
- 不删除 `navigateToCategory` 死代码（`frontend-mobile/src/pages/Home.jsx:391`，无调用点；清理另立单）。
- 不改二级菜单结构/排序/自动选中父分类的行为；不改三态价格胶囊、分页、缓存键构成、`trimHomeInstrument` 白名单。
- 不跑 `npm run build:weapp` 与 weapp 产物探针（批次 gate 承担）；不做真机视觉回评（Owner 承担）。
- 不重写 `#3048` 的排序契约测试语义（只翻转 4 处 fetch mock 夹具 + 补 1 条默认落点断言）。

## Dependencies

- #3048

本单复用其服务端排序取数、`SORT_PAGE_SIZE=50` 与实例缓存键；该前置已 `status:done` 并合入 `origin/develop`，未满足时 `/work` 必须 HOLD，禁止本地自造口径。

### Files

- `frontend-mobile/src/pages/Home.jsx`
- `frontend-mobile/src/pages-weapp/Home.jsx`
- `frontend-mobile/scripts/page-smoke/home-sort.test.jsx`
- `frontend-mobile/scripts/page-smoke/home-default-category-3080.test.jsx`
- `docs/spec/ui/ui.md`
- `docs/topics/frontpage.md`
- `docs/cases/h5-weapp-differences.md`
- `scripts/verify-3080.sh`
- `docs/evidence/3080/plan.md`
- `docs/evidence/3080/R1-doc-contract.txt`
- `docs/evidence/3080/R2-ui-default-category.txt`
- `docs/evidence/3080/R3-eslint.txt`
- `docs/evidence/3080/evidence.json`
- `docs/evidence/3080/work-summary.md`
- `docs/evidence/3080/changed-files.txt`
- `docs/evidence/3080/pre-ready-3080.json`

### Workload

- Size: L
- Basis: 2 个页面实现（H5 + weapp 双实现）+ 1 个新测试文件 + 1 个既有测试夹具翻转 + 3 份文档 + 1 个证据脚本；3 条证据行（1 条 UI 渲染行，29 token）；无 migration / 无后端改动
- Confidence: medium（`home-sort.test.jsx` 的 4 处 fetch mock 夹具翻转面较大，且默认语义变更会牵动 19 个既有用例的可见列表；已按 §2 F1–F7 逐条给出翻转口径）
- 备注：`select-checks.sh` 输出 `WARN:CHECK_UNKNOWN_TAG status:todo`（状态标签非任务特征标签，未映射 checks 模块）；未选中的模块按 `SKIP:CHECK_NOT_SELECTED` 内联最小步骤执行（见 §1）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3080.sh`（一次产出 R1/R2/R3 三份 artifact，并由 `verify_lib_finish 3080` 对账）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3080 --summary-file docs/evidence/3080/work-summary.md --changed-files docs/evidence/3080/changed-files.txt --evidence-file docs/evidence/3080/evidence.json --report docs/evidence/3080/pre-ready-3080.json`
- 全量：`go build ./...` + `go test ./...` 与 `npm run build:weapp` 由 Gate-Board #2450 波次承担（本单不改后端）。

*Model: DeepSeek V4.1 Flash 1017*

