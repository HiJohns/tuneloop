## Accepted Plan (Rev 1)

Issue: #3612 — 注销账号入口从平台规则迁移至会员中心
Checks-Index: v1

Tags: code:js, frontend-ux, docs

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,size:S" --files "frontend-mobile/src/pages/MembershipCenter.jsx,frontend-mobile/src/pages/Setting.jsx,frontend-mobile/src/platform/navigation.js,docs/spec/ui/ui.md,docs/cases/profile.md,docs/cases/membership.md,frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx,scripts/verify-3169.sh" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG size:S` 为流程/规模标签，非任务特征（登记于 Decision Lock D5）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（不打开未选模块，记录 `SKIP:CHECK_NOT_SELECTED`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码与测试阅读），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；运行时/渲染/构建证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单与 `docs/spec/ui/ui.md` §2.21 / §2.26、`docs/cases/profile.md`、`docs/cases/membership.md`。现行 §2.26 仍把注销入口写在「我的 → 设置 → 注销账号」，与本单 Owner 决定「迁移到会员中心、协议页恢复纯协议列表」冲突；本计划标记 `[Core Update Required]`，先按 `## Core Update` 修订文档，再改代码与测试。

## 0. 事实口径（只读核对，baseline `origin/develop` @ `0975fa26a`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 会员中心是 H5 + weapp 共享页，入口为个人中心「会员中心」菜单（仅顾客 `!isStaff`） | `frontend-mobile/src/pages/MembershipCenter.jsx`；`frontend-mobile/src/pages/Profile.jsx:487-495` | 本单只在会员中心增加值入口，不新增「设置」入口、不改个人中心菜单顺序 |
| F2 | 会员中心 `nav()` 在 H5 走 `react-router` `navigate(to)`，weapp 走 `toWeappRoute(to)` 映射，映射缺失会弹「该功能请在 H5 端使用」并静默不跳转 | `frontend-mobile/src/pages/MembershipCenter.jsx:36-43`；`frontend-mobile/src/platform/navigation.js:7-51,58-77` | 必须在 `ROUTE_MAP` 增加 `/account-cancel` → `/pages-weapp/account-cancel/index` |
| F3 | 现有注销入口位于 `Setting.jsx` 协议卡片之外的独立危险区块（`account-cancel-entry-danger` / `account-cancel-entry`），并在 weapp `nav()` 白名单里有 `/account-cancel` | `frontend-mobile/src/pages/Setting.jsx:15-21,56-72` | 需整块移除、恢复纯协议列表，并清理 `/account-cancel` 白名单与旧注释 |
| F4 | 注销确认页已存在且两端可达：H5 `/account-cancel`、weapp `pages-weapp/account-cancel/index`（薄壳 + `PageShell` + `useIdentityGuard`） | `frontend-mobile/src/pages/AccountCancel.jsx`；`frontend-mobile/src/App-H5.jsx:334`；`frontend-mobile/src/app.config.ts:62,112`；`pages/account-cancel/index.tsx`；`pages-weapp/account-cancel/index.tsx` | 确认页交互/文案与后端契约不变，仅入口位置迁移 |
| F5 | 会员中心既有 `h5-scroll-contract-3377.test.jsx` 断言「DOM 顺序最后一个可交互控件 = 会员规则与权益手册折叠条」 | `frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx:89-180` | 新危险区块放在推广二维码卡之后、会员手册卡之前，保持手册卡仍为页面最后可交互控件，不翻转 #3377 既有断言 |
| F6 | 既有 #3169 渲染测试 R1 断言「我 → 设置页危险入口」存在并跳 `/account-cancel`；`scripts/verify-3169.sh r1` 提取 `R1_ENTRY_PRESENT` / `R1_ENTRY_NAV` / `R1_AGREEMENT_ROWS` | `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx:160-190`；`scripts/verify-3169.sh:208-218` | 同步把 R1 改为「会员中心入口 + 协议页无入口」并保留同一组 token 语义；确认页 确认页 2–6 组用例 不改不翻转 |
| F7 | `docs/spec/ui/ui.md` §2.26 标题/入口写「我的 → 设置 → 注销账号」，§2.21 会员中心结构未列注销入口；`docs/cases/profile.md` 与 `docs/cases/membership.md` 未写入口位置 | `docs/spec/ui/ui.md:1800-1810,2063-2067`；`docs/cases/profile.md:79-86`；`docs/cases/membership.md:29-33` | 三份文档需同步新入口口径 |
| F8 | 后端端点 `POST /api/user/account/cancel` 已注册，本单不改 API/后端/DB/migration | `bash scripts/api-endpoint-check.sh --extract` 命中；端点表校验 `OK=1 UNKNOWN=0 TOTAL=1` | 纯前端入口迁移 + 文档同步 |

## 1. 实现设计

### 1.0 先文档（[Core Update Required]）

先按 `## Core Update` 修订 `docs/spec/ui/ui.md`（§2.26 标题/入口 + §2.21 会员中心结构）、`docs/cases/profile.md`、`docs/cases/membership.md`，把「我的 → 会员中心 → 注销账号；平台规则/协议页不再出现注销入口」定为唯一口径，再改代码与测试。

### 1.1 后端/API/数据库：无改动

不改 `POST /api/user/account/cancel`、不改 `AccountCancel.jsx` 交互/文案/成功清理逻辑、不改 `docs/spec/api/api.md`、不建 migration。

### 1.2 前端共享页：`frontend-mobile/src/pages/MembershipCenter.jsx`

1. 在推广二维码卡之后、`会员规则与权益手册` 卡（`mb-8`）之前，新增独立危险区块：
   - 外层 `View`：`className="mx-4 mt-4 bg-white rounded-2xl shadow-sm p-4"`，`data-testid="account-cancel-entry-danger"`；
   - 内部入口行 `View`：`className="flex justify-between items-center py-3.5"`，`data-testid="account-cancel-entry"`，`onClick={() => nav('/account-cancel')}`；
   - 左侧图标 `⚠️` + 红色文案 `<Text className="text-base font-bold" style={{ color: '#ef4444' }}>注销账号</Text>`，右侧 `❯`；
   - 只使用 Taro `View` / `Text`，不用原生 HTML 交互标签。
2. 放在手册卡之前而不是页面最底，保留 #3377「最后可交互控件 = 会员手册折叠条」既有契约；不改其他卡片/顺序/接口调用。
3. 不改顾客身份限制：入口位于会员中心页内，随个人中心「会员中心」菜单既有 `!isStaff` 门控（游客既有 `isGuest` 门控）生效。

### 1.3 跨端路由表：`frontend-mobile/src/platform/navigation.js`

在 `ROUTE_MAP` 增加一行：
`{ match: '/account-cancel', type: 'navigateTo', url: '/pages-weapp/account-cancel/index' },`
使会员中心 `nav('/account-cancel')` 在 weapp 端调用 `Taro.navigateTo({ url: '/pages-weapp/account-cancel/index' })`；H5 端保持 `navigate('/account-cancel')`。

### 1.4 协议页清理：`frontend-mobile/src/pages/Setting.jsx`

1. 删除 `account-cancel-entry-danger` / `account-cancel-entry` 整个危险区块及「我的 → 设置 → 注销账号」旧注释。
2. `nav()` weapp 白名单恢复只含 `'/content'`（移除 `'/account-cancel'`）并删除 #3169 相关注释；保留协议列表 8 行及跳转不变。
3. 页面恢复纯协议列表（`data-testid="agreement-list"` 仍在）。

### 1.5 测试

#### 1.5.1 新增 `frontend-mobile/scripts/page-smoke/account-cancel-entry-3612.test.jsx`

- 复用 vitest/jsdom `render(` + `fireEvent` + `screen` + `@testing-library/react`；平台 mock 可走真实 `src/platform`（需 `toWeappRoute`）或显式 mock 提供 `toWeappRoute`、`env`、`dialog`、`navigation`、`storage`、`session`；`MembershipCenter` 的 `/users/me` 等请求走 `installFetchMock()` 桩或最小响应。
- `describe('AC3612-H5 ...')`：
  - `render(` MembershipCenter（`MemoryRouter initialEntries=['/membership']`，路由 `/membership` + `/account-cancel` 桩）；
  - 断言 `[data-testid="account-cancel-entry"]` 存在、文案含「注销账号」、红色内联色 `#ef4444`、位于 `[data-testid="account-cancel-entry-danger"]` 独立区块且不在协议卡 `[data-testid="agreement-list"]` 内；
  - `fireEvent.click` 后等待 `ACCOUNT_CANCEL_STUB` 出现，证明 H5 可达；
  - 另 `render(` Setting（`/setting`）断言协议 `agreement-list` 8 行、`queryByTestId('account-cancel-entry')` 为 null、body 不含「注销账号」。
- `describe('AC3612-WEAPP ...')`：
  - `Object.defineProperty(env, 'isMiniProgram', { get: () => true, configurable: true })`（afterEach 恢复），`vi.spyOn(Taro, 'navigateTo')`；
  - 直接断言 `toWeappRoute('/account-cancel')` 等于 `{ type: 'navigateTo', url: '/pages-weapp/account-cancel/index' }`；
  - `render(` MembershipCenter 后点击入口，断言 `Taro.navigateTo` 调用 `{ url: '/pages-weapp/account-cancel/index' }`（证明 weapp 可达，而不是仅路由表存在）。
- 负例（可证伪）：同文件内联修前形态 `LegacySettingEntry`（复刻旧 Setting 危险区块）渲染后断言 body 命中「注销账号」→ 证明「Setting 无入口」断言不是恒真；另断言 `toWeappRoute('/not-mapped-3612')` 为 null。
- 所有 token 经 `process.stdout.write` 输出，由 `scripts/verify-3612.sh` 提取。

#### 1.5.2 同步更新 `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx` 与 `scripts/verify-3169.sh`

- R1 用例改为：`render(` MembershipCenter（平台 mock 增加 `toWeappRoute`）断言 `account-cancel-entry` 存在且点击后到达 `/account-cancel` 桩；同时 `render(` Setting 断言 `agreement-list` 8 行且 `account-cancel-entry` 不在该页；继续输出原四个 token `R1_RENDER_ERRORS` / `R1_ENTRY_PRESENT` / `R1_ENTRY_NAV` / `R1_AGREEMENT_ROWS`，`verify-3169.sh` R1 期望值不变。
- 确认页 确认页 2–6 组用例 用例与断言保持不变（本单不改 `AccountCancel.jsx`）。
- `scripts/verify-3169.sh` 仅同步 R1 的描述/注释（入口位置由设置页改为会员中心），不改 token 契约与提取逻辑；`bash -n` 语法有效。

### 1.6 新增证据 runner：`scripts/verify-3612.sh`

- `source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3612`，末行 `verify_lib_finish 3612`；支持 `r1..r4` 与 `all`；重命令（vitest / eslint / build）逐条经 `heavy-run.sh --scope host`，Node 22；provenance dirty 排除 `docs/evidence/3612` 与 `tmp`。
- `r1`：vitest 运行 `account-cancel-entry-3612.test.jsx -t AC3612`，提取 `H5_MEMBERSHIP_ENTRY` / `H5_MEMBERSHIP_NAV` / `H5_SETTING_NO_ENTRY` / `WEAPP_MEMBERSHIP_ROUTE` / `WEAPP_MEMBERSHIP_NAV` / `R1_NEGATIVE_RED` / `R1_VITEST_EXIT`。
- `r2`：vitest 运行更新后的 `account-cancel-3169.test.jsx`（覆盖 R1 新入口 + 确认页 确认页 2–6 组用例）与 `h5-scroll-contract-3377.test.jsx -t '#3377-MEMBERSHIP'`，输出 `LEGACY_ACCOUNT_CANCEL_EXIT` / `MEMBERSHIP_SCROLL_EXIT` / `MOBILE_REGRESSION_EXIT`。
- `r3`：ESLint（`src/pages/MembershipCenter.jsx`、`src/pages/Setting.jsx`、`src/platform/navigation.js`、测试文件，`no-undef=0`）+ fresh `npm run build:h5` + fresh `npm run build:weapp` + wxml 原生 HTML 探针 + weapp bundle 存在性（`dist-weapp/pages-weapp/membership/index.js`、`dist-weapp/pages-weapp/account-cancel/index.js`），输出 `MOBILE_ESLINT_EXIT` / `MOBILE_ESLINT_UNDEF` / `MOBILE_H5_BUILD_EXIT` / `MOBILE_WEAPP_BUILD_EXIT` / `WEAPP_RAW_HTML_COUNT` / `WEAPP_MEMBERSHIP_BUNDLE` / `WEAPP_ACCOUNT_CANCEL_BUNDLE`。
- `r4`：文档静态断言 `docs/spec/ui/ui.md` §2.26/§2.21、`docs/cases/profile.md`、`docs/cases/membership.md` 新入口口径与「协议页不再提供注销入口」，输出 `DOC_UI_ENTRY` / `DOC_UI_SETTING_REMOVED` / `DOC_PROFILE_ENTRY` / `DOC_MEMBERSHIP_ENTRY`。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §2.26（L2063-2067） | 标题「我的 → 设置 → 注销账号（#3169）」；入口写「我的 → 设置（`/setting`）→ 协议列表卡片之外的独立危险区块」 | 标题改为「我的 → 会员中心 → 注销账号（#3169 / #3612）」；入口改为「我的 → 会员中心（`/membership`；weapp `pages-weapp/membership/index`）→ 推广二维码卡之后、会员规则与权益手册卡之前的独立危险区块，红色文案「注销账号」；协议页（`/setting`）不再提供注销入口」 | #3612 Owner 决定：注销是用户账户操作，归会员中心；协议页恢复纯协议列表 |
| `docs/spec/ui/ui.md` §2.21 移动端会员中心（L1800-1810） | 页面结构未列注销入口 | 增加「注销账号危险入口（#3612）：推广二维码卡之后、会员规则与权益手册卡之前，独立危险区块 + 红色文案「注销账号」，跳转 H5 `/account-cancel` / weapp `/pages-weapp/account-cancel/index`；随会员中心顾客门控；协议页不提供」 | 核心 UI 文档须与代码/测试同批对齐 |
| `docs/cases/profile.md` 会员中心说明（L79-86 附近） | 只写收货地址归属，未写注销入口 | 增加「会员中心入口（#3612）：我的 → 会员中心 → 注销账号 → `/account-cancel`（H5）/ `pages-weapp/account-cancel/index`（weapp）；顾客可见（会员中心菜单 `!isStaff`）；平台规则页 `/setting` 不再提供注销入口」 | 同步个人中心/会员中心用例说明 |
| `docs/cases/membership.md` 页面边界（L29-33） | 未提注销入口 | 增加条目「注销账号入口（#3612）：会员中心 → 注销账号（H5 `/account-cancel` / weapp `pages-weapp/account-cancel/index`）；平台规则页不提供」 | 会员与会员中心页面边界同步 |

## 被翻转的既有断言

- **既有自动化断言（必须同批更新）**：`frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx` R1（`#3169 R1 设置页危险入口`）原断言「Setting 页存在 `account-cancel-entry` 且点击跳转 `/account-cancel`」→ 新断言「MembershipCenter 存在该入口且点击跳转 `/account-cancel`；Setting 页 8 行协议且不存在该入口」。原因：#3612 迁移入口位置；`verify-3169.sh` R1 保留同 token 名与期望值（`R1_ENTRY_PRESENT=1` / `R1_ENTRY_NAV=1` / `R1_AGREEMENT_ROWS=8`）。
- **保持不变的既有断言**：`account-cancel-3169.test.jsx` 确认页 2–6 组用例（确认页渲染/拦截/阻断/错误/成功）保持；`h5-scroll-contract-3377.test.jsx` 会员中心「最后可交互控件 = 会员手册折叠条」保持（新入口放在手册卡之前）；`Setting` 协议 8 行与 `nav('/content?...')` 保持。
- **文档化契约翻转（需 Core Update）**：`docs/spec/ui/ui.md` §2.26「我的 → 设置 → 注销账号」→「我的 → 会员中心 → 注销账号；协议页不再提供注销入口」；依据 = #3612 Owner 决定。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 会员中心新增红色「注销账号」独立危险区块，H5 `render(` + `fireEvent` 点击可达确认页；weapp `nav` 经 `toWeappRoute` 调用 `Taro.navigateTo` 到 `pages-weapp/account-cancel/index`；协议页 Setting 不再出现注销入口且 8 行协议不变；含可证伪负例 | `frontend-mobile/src/pages/MembershipCenter.jsx`、`frontend-mobile/src/pages/Setting.jsx`、`frontend-mobile/src/platform/navigation.js`、`frontend-mobile/scripts/page-smoke/account-cancel-entry-3612.test.jsx` | `bash scripts/verify-3612.sh r1`（vitest jsdom `render(` + `fireEvent` + `screen`，H5 `/membership` → `/account-cancel`；weapp env + `Taro.navigateTo` spy） | `/users/me` 走 mock；H5 `env.isMiniProgram=false`；weapp `env.isMiniProgram=true`；Setting `/setting` 渲染 | mobile H5 + weapp（jsdom shim 渲染验证） | H5：`account-cancel-entry` 在 `account-cancel-entry-danger` 内、红色 `#ef4444`、点击后出现 `/account-cancel` 桩；Setting：`agreement-list` 8 行、无 `account-cancel-entry`、body 无「注销账号」；weapp：`toWeappRoute('/account-cancel')` = `/pages-weapp/account-cancel/index` 且点击调用 `Taro.navigateTo` 该 URL；负例 `LegacySettingEntry` 命中「注销账号」证明断言非恒真 | `bash scripts/verify-3612.sh r1` → `docs/evidence/3612/R1-entry-migration.txt` |
| R2 既有 #3169 用例（更新后的 R1 入口位置 + 确认页 确认页 2–6 组用例 渲染行为不变）与 #3377 会员中心滚动契约回归（`render(` + `fireEvent`） | `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx`、`scripts/verify-3612.sh` | `bash scripts/verify-3612.sh r2`（vitest jsdom `render(` + `fireEvent` + `screen` 回归，运行 `account-cancel-3169.test.jsx` 与 `h5-scroll-contract-3377.test.jsx -t '#3377-MEMBERSHIP'`） | 更新后的 R1：会员中心入口 + Setting 无入口；确认页 确认页 2–6 组用例 mock 各响应；#3377 会员中心渲染后检查最后可交互控件 | mobile H5（jsdom shim 渲染验证） | `account-cancel-3169.test.jsx` 1–6 组用例 全部 exit 0（4 条影响说明、逐字拦截、40921/40922、错误分支、成功清会话/回首页不回退）；`h5-scroll-contract-3377` MEMBERSHIP 用例 exit 0（手册折叠条仍为最后可交互控件，`MEMBERSHIP_BOTTOM_CARD_IN_SCROLL` 命中） | `bash scripts/verify-3612.sh r2` → `docs/evidence/3612/R2-regression-render.txt` |
| R3 变更源文件 ESLint + fresh H5/weapp 构建 + weapp wxml 原生 HTML 交互标签探针 + 页面 bundle 存在性（含 R1/R2 测试的 render 回归） | `scripts/verify-3612.sh`、`frontend-mobile/src/pages/MembershipCenter.jsx`、`frontend-mobile/src/pages/Setting.jsx`、`frontend-mobile/src/platform/navigation.js`、`frontend-mobile/scripts/page-smoke/account-cancel-entry-3612.test.jsx` | `bash scripts/verify-3612.sh r3`（Node 22：ESLint + `npm run build:h5` + `npm run build:weapp` + wxml 探针 + bundle 检查） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | H5 + weapp 构建与移动端产物 | ESLint exit 0 且 `no-undef=0`；H5 build exit 0；weapp build exit 0；`dist-weapp/**/*.wxml`（排除 `base.wxml`）原生 HTML 标签命中 0；`dist-weapp/pages-weapp/membership/index.js` 与 `dist-weapp/pages-weapp/account-cancel/index.js` 均存在 | `bash scripts/verify-3612.sh r3` → `docs/evidence/3612/R3-build-eslint.txt` |
| R4 核心 UI 文档与用例文档同步修订（静态 grep 断言） | `docs/spec/ui/ui.md`、`docs/cases/profile.md`、`docs/cases/membership.md` | `bash scripts/verify-3612.sh r4`（`grep -F` 命中计数） | fix commit 后工作树 | docs（Markdown 静态断言） | ui.md §2.26 标题/入口为「我的 → 会员中心 → 注销账号」且声明协议页 `/setting` 不再提供注销入口；profile.md 与 membership.md 均记录会员中心注销入口与新路径 | `bash scripts/verify-3612.sh r4` → `docs/evidence/3612/R4-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` 渲染 MembershipCenter/Setting（H5 + weapp env）+ 负例 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` 回归 #3169 确认页/入口与 #3377 会员中心滚动契约 |
| R3 | render+command | 定向 render 回归 + ESLint + fresh build:h5/build:weapp + wxml 探针 + bundle 存在性 |
| R4 | static | `docs/spec/ui/ui.md`、`docs/cases/profile.md`、`docs/cases/membership.md` 口径静态 grep 校验 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | H5 env（`isMiniProgram=false`）+ MemoryRouter `/membership` → `/account-cancel` 桩 + fetch mock `/users/me`；weapp env（`isMiniProgram=true`）+ `Taro.navigateTo` spy + `toWeappRoute` 真实现；Setting `/setting` 渲染；负例 `LegacySettingEntry` 内联修前形态与未映射路径 `/not-mapped-3612` | `bash scripts/verify-3612.sh r1`（vitest `account-cancel-entry-3612.test.jsx -t AC3612`） | `docs/evidence/3612/R1-entry-migration.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_MEMBERSHIP_ENTRY=1` `H5_MEMBERSHIP_NAV=1` `H5_SETTING_NO_ENTRY=1` `WEAPP_MEMBERSHIP_ROUTE=1` `WEAPP_MEMBERSHIP_NAV=1` `R1_NEGATIVE_RED=1` `R1_VITEST_EXIT=0` | MembershipCenter 无入口/非红色/点击未到 `/account-cancel` → 对应 token 归零；Setting 仍出现入口或协议行数非 8 → `H5_SETTING_NO_ENTRY` 归零；weapp 路由未映射或 `Taro.navigateTo` 未调用 → `WEAPP_MEMBERSHIP_*` 归零；`LegacySettingEntry` 未命中「注销账号」或未映射路径非 null → `R1_NEGATIVE_RED` 归零；vitest 非 0 → `R1_VITEST_EXIT` 归零 |
| R2 | 更新后的 `account-cancel-3169.test.jsx`（会员中心入口 + Setting 无入口 + AccountCancel 确认页 2–6 组用例 各响应 fixture）；`h5-scroll-contract-3377.test.jsx` 会员中心渲染 fixture（fetch `/users/me` + handbook 空/桩） | `bash scripts/verify-3612.sh r2`（vitest 运行 `account-cancel-3169.test.jsx` 与 `h5-scroll-contract-3377.test.jsx -t '#3377-MEMBERSHIP'`） | `docs/evidence/3612/R2-regression-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LEGACY_ACCOUNT_CANCEL_EXIT=0` `MEMBERSHIP_SCROLL_EXIT=0` `MOBILE_REGRESSION_EXIT=0` | #3169 R1 仍断言 Setting 入口或无入口时改错 → `LEGACY_ACCOUNT_CANCEL_EXIT` 归零；确认页 确认页 2–6 组用例 任一回退失败 → `LEGACY_ACCOUNT_CANCEL_EXIT` 归零；会员中心把入口放在手册卡之后导致最后可交互控件变化 → `MEMBERSHIP_SCROLL_EXIT` 归零 |
| R3 | fix commit 后干净工作树、Node 22、frontend-mobile 依赖；变更源文件 ESLint；fresh `dist-h5`/`dist-weapp` 构建；wxml 原生 HTML 探针；weapp 页面 bundle 检查 | `bash scripts/verify-3612.sh r3`（ESLint + `npm run build:h5` + `npm run build:weapp` + wxml 探针 + bundle 检查） | `docs/evidence/3612/R3-build-eslint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `WEAPP_MEMBERSHIP_BUNDLE=1` `WEAPP_ACCOUNT_CANCEL_BUNDLE=1` | ESLint 失败或 `no-undef>0` → 对应 token 归零；H5/weapp 构建失败 → 对应 `*_BUILD_EXIT` 归零；weapp wxml 含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT` 非 0；缺 membership/account-cancel bundle → 对应 bundle token 归零；跑全量 `npm run smoke`/`go test ./...` → P20 `E_LOCAL_FULL_SUITE` |
| R4 | 仓库内 `docs/spec/ui/ui.md`、`docs/cases/profile.md`、`docs/cases/membership.md` 真身文档 | `bash scripts/verify-3612.sh r4`（`grep -F` 命中计数，无网络无 DB） | `docs/evidence/3612/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_ENTRY=1` `DOC_UI_SETTING_REMOVED=1` `DOC_PROFILE_ENTRY=1` `DOC_MEMBERSHIP_ENTRY=1` | ui.md 仍写「我的 → 设置 → 注销账号」或缺「协议页不再提供注销入口」→ `DOC_UI_*` 归零；profile.md/membership.md 未记录会员中心注销入口 → 对应 token 归零 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3612`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 `{H5_MEMBERSHIP_ENTRY, H5_MEMBERSHIP_NAV, H5_SETTING_NO_ENTRY, WEAPP_MEMBERSHIP_ROUTE, WEAPP_MEMBERSHIP_NAV, R1_NEGATIVE_RED, R1_VITEST_EXIT}`；R2 `{LEGACY_ACCOUNT_CANCEL_EXIT, MEMBERSHIP_SCROLL_EXIT, MOBILE_REGRESSION_EXIT}`；R3 `{MOBILE_ESLINT_EXIT, MOBILE_ESLINT_UNDEF, MOBILE_H5_BUILD_EXIT, MOBILE_WEAPP_BUILD_EXIT, WEAPP_RAW_HTML_COUNT, WEAPP_MEMBERSHIP_BUNDLE, WEAPP_ACCOUNT_CANCEL_BUNDLE}`；R4 `{DOC_UI_ENTRY, DOC_UI_SETTING_REMOVED, DOC_PROFILE_ENTRY, DOC_MEMBERSHIP_ENTRY}`。
- language：用户文案逐字断言「注销账号」「⚠️」「❯」「会员规则与权益手册」「平台规则」；Setting body 不得含「注销账号」。
- derived values：布尔标志为 1；`*_EXIT=0`、`ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`、`WEAPP_*_BUNDLE=1`。
- title/section order：R1 断言入口在 `account-cancel-entry-danger` 内且不在 `agreement-list` 内；R2 断言会员手册折叠条仍是最后可交互控件（新入口位于其前）。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3612` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3612.sh r1` | `docs/evidence/3612/R1-entry-migration.txt` | `H5_MEMBERSHIP_ENTRY=1` `H5_MEMBERSHIP_NAV=1` `H5_SETTING_NO_ENTRY=1` `WEAPP_MEMBERSHIP_ROUTE=1` `WEAPP_MEMBERSHIP_NAV=1` `R1_NEGATIVE_RED=1` `R1_VITEST_EXIT=0` | 同左 | MembershipCenter 无入口/非红色/点击未到 `/account-cancel` 或 token 归零；Setting 仍有入口或协议非 8 行 `H5_SETTING_NO_ENTRY` 归零；weapp 路由未映射或未调用 `Taro.navigateTo('/pages-weapp/account-cancel/index')` `WEAPP_MEMBERSHIP_*` 归零；LegacySettingEntry 负例未出现「注销账号」或未映射路径非 null `R1_NEGATIVE_RED` 归零；vitest 非 0 `R1_VITEST_EXIT` 归零 | dev |
| R2 | `bash scripts/verify-3612.sh r2` | `docs/evidence/3612/R2-regression-render.txt` | `LEGACY_ACCOUNT_CANCEL_EXIT=0` `MEMBERSHIP_SCROLL_EXIT=0` `MOBILE_REGRESSION_EXIT=0` | 同左 | #3169 R1/确认页 2–6 组用例 任一失败 `LEGACY_ACCOUNT_CANCEL_EXIT` 非 0；#3377 会员中心滚动/最后可交互控件断言失败 `MEMBERSHIP_SCROLL_EXIT` 非 0；综合失败 `MOBILE_REGRESSION_EXIT` 非 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3612.sh r3` | `docs/evidence/3612/R3-build-eslint.txt` | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `WEAPP_MEMBERSHIP_BUNDLE=1` `WEAPP_ACCOUNT_CANCEL_BUNDLE=1` | 同左 | ESLint 失败或 `no-undef>0` 或 H5/weapp 构建失败 或 wxml 命中原生 HTML 标签或缺失页面 bundle 即任一 token 偏离期望值则 FAIL；跑全量套件命中 P20 `E_LOCAL_FULL_SUITE` | dev |
| R4 | `bash scripts/verify-3612.sh r4` | `docs/evidence/3612/R4-docs.txt` | `DOC_UI_ENTRY=1` `DOC_UI_SETTING_REMOVED=1` `DOC_PROFILE_ENTRY=1` `DOC_MEMBERSHIP_ENTRY=1` | 同左 | ui.md 仍写「我的 → 设置 → 注销账号」或缺「协议页不再提供注销入口」`DOC_UI_*` 归零；profile.md/membership.md 未写会员中心注销入口对应 token 归零即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3612/R1-entry-migration.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3612/R2-regression-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3612/R3-build-eslint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3612/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 入口页 = `frontend-mobile/src/pages/MembershipCenter.jsx`（H5 + weapp 共享 jsx，weapp 薄壳 `pages-weapp/membership/index.tsx` + `PageShell` + `useIdentityGuard`）；② 跨端路由唯一映射 = `frontend-mobile/src/platform/navigation.js::ROUTE_MAP`（当前无 `/account-cancel`，**必须新增**）；③ 协议页 = `frontend-mobile/src/pages/Setting.jsx`（当前有 `account-cancel-entry-danger` / `account-cancel-entry` + `/account-cancel` 白名单，需移除）；④ 确认页契约权威 = `docs/spec/ui/ui.md` §2.26 + `frontend-mobile/src/pages/AccountCancel.jsx`（本单不改交互/文案）；⑤ 顾客门控权威 = `Profile.jsx:487-495` 会员中心菜单 `!isStaff` 与 `docs/spec/ui/ui.md` §2.6.4（`!isStaff && !isGuest`），不新增/不放宽门控；⑥ 既有行为回归契约 = `account-cancel-3169.test.jsx`（R1 入口位置需翻转；确认页 2–6 组用例 保持）与 `h5-scroll-contract-3377.test.jsx`（会员手册折叠条为最后可交互控件，必须保持）。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n 'account-cancel-entry\|account-cancel' origin/develop -- frontend-mobile/src/pages frontend-mobile/src/platform docs/spec/ui/ui.md docs/cases`；确认当前仍如 F1–F8；若他人已迁移同区域，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/user/account/cancel` | `backend/main.go` 路由注册；`frontend-mobile/src/pages/AccountCancel.jsx` 既有调用 | 确认页既有后端契约（只读引用，不改） |

  `bash scripts/api-endpoint-check.sh --check`（上述端点文件）：`OK=1 UNKNOWN=0 TOTAL=1`。
- **工具预检**：页面 smoke 使用 vitest + jsdom shim（`@tarojs/components` → `src/taro-shim.js`；`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`），**盲区**：不执行真实微信原生跳转/真实浏览器路由，由 R1 断言 MemoryRouter 到达 `/account-cancel` 桩、weapp `Taro.navigateTo` spy 传入 `/pages-weapp/account-cancel/index`、`toWeappRoute` 真实现返回值，R3 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针 + bundle 存在性补充；真机/预生产复测不在本单范围。`select-checks.sh` 输出见头部；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（不打开未选模块），记录 `SKIP:CHECK_NOT_SELECTED` 于 Decision Lock。
- **数据初始化/执行顺序**：先按 `## Core Update` 更新文档 → 修改 `MembershipCenter.jsx` / `Setting.jsx` / `platform/navigation.js` → 新增 `account-cancel-entry-3612.test.jsx`、更新 `account-cancel-3169.test.jsx` 与 `scripts/verify-3169.sh` 描述 → 新增 `scripts/verify-3612.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3612.sh all` 生成 R1–R4 产物 → 生成 `docs/evidence/3612/evidence.json` 与 `pre-ready-3612.json`（`/work` 通过 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 不新增「设置」入口；注销入口唯一落位 = 会员中心（推广二维码卡之后、会员规则与权益手册卡之前的独立危险区块，红色文案「注销账号」）；协议页恢复纯协议列表 | Architect（#3612 Owner 决定） | 已锁定：代码/测试/文档均以此为准，R1/R4 双向断言 | 无 |
| D2 入口保持独立白色圆角区块（`account-cancel-entry-danger`）与入口行（`account-cancel-entry`），点击调用会员中心既有 `nav('/account-cancel')`；H5 跳 `/account-cancel`，weapp 经 `platform/navigation.js` 映射跳 `/pages-weapp/account-cancel/index` | Architect | 已锁定：`ROUTE_MAP` 增加 `/account-cancel` → `pages-weapp/account-cancel/index`；R1 断言 H5 与 weapp 双可达 | 无 |
| D3 新入口放在会员手册卡之前而非页面最底，避免翻转 #3377 既有「最后可交互控件 = 手册折叠条」契约 | Architect（依据 #3377 既有断言） | 已锁定：R2 运行 #3377-MEMBERSHIP 回归；R1 断言手册卡仍存在 | 无 |
| D4 `AccountCancel.jsx` 交互/文案/后端契约不变；`scripts/verify-3169.sh` 只同步 R1 描述、保留 token 契约；`account-cancel-3169.test.jsx` R1 翻转、确认页 2–6 组用例 保持 | Architect | 已锁定：R2 回归覆盖确认页 确认页 2–6 组用例；Files 列出两个脚本/测试文件 | 无 |
| D5 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` 为流程/规模标签，非任务特征；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤（`SKIP:CHECK_NOT_SELECTED`）；已选并读取 `light-heavy`/`verification-matrix`/`plan-completeness`/`api-path-check`/`contract-check` | Architect | 已登记；无未知业务标签 | 无 |
| D6 核心文档冲突处理：本计划 `[Core Update Required]`，先按 `## Core Update` 修订 `docs/spec/ui/ui.md`、`docs/cases/profile.md`、`docs/cases/membership.md` 再改代码；前置无外部依赖 | Architect | 已锁定，文档变更纳入 Files/矩阵 R4 | 无 |

## Out of Scope

- 不新增「设置」菜单/页面；不改个人中心菜单顺序与入口数量；不改会员中心其他卡片（等级/权益/统计/历史/推广二维码/手册）的接口与展示。
- 不改 `AccountCancel.jsx`（含交互、提示文案、提交校验、成功清理、错误分支）；不改 `POST /api/user/account/cancel` 后端契约、handler、模型、DB/migration 与 `docs/spec/api/api.md`。
- 不改 `docs/spec/ui/ui.md` §2.21 中既有的收货地址历史残留描述（与 #3612 无关，不在本单扩面修正）；不改 `docs/cases/account-select.md`（登录点/切换登录语义，不含注销入口描述）。
- 不改 PC 管理后台 `frontend-pc`；不引入 H5↔weapp 新平台差异（两端同一 jsx + 路由表映射，不修改 `docs/cases/h5-weapp-differences.md`）。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 本地重复 gate（全量回归由批次 gate 承担；analyze 阶段不运行任何重命令）。
- 不包含预生产真机复测/小程序上传发布（部署侧验收由后续流程执行）。

### Workload

- Size: S
- Basis: 3 个前端源码文件（共享页 `MembershipCenter.jsx`、协议页 `Setting.jsx`、路由表 `platform/navigation.js`）+ 1 个新 page-smoke 测试 + 1 个既有测试与 1 个既有 runner 描述同步 + 1 个新证据 runner + 3 份文档 + 1 个静态/构建验证；无后端/迁移/外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/MembershipCenter.jsx`
- `frontend-mobile/src/pages/Setting.jsx`
- `frontend-mobile/src/platform/navigation.js`
- `frontend-mobile/scripts/page-smoke/account-cancel-entry-3612.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx`
- `scripts/verify-3612.sh`
- `scripts/verify-3169.sh`

文档：

- `docs/spec/ui/ui.md`
- `docs/cases/profile.md`
- `docs/cases/membership.md`

证据产物：

- `docs/evidence/3612/plan.md`
- `docs/evidence/3612/R1-entry-migration.txt`
- `docs/evidence/3612/R2-regression-render.txt`
- `docs/evidence/3612/R3-build-eslint.txt`
- `docs/evidence/3612/R4-docs.txt`
- `docs/evidence/3612/evidence.json`
- `docs/evidence/3612/pre-ready-3612.json`

*Model: DeepSeek V4.1 Flash 1214*

