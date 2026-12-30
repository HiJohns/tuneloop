## Accepted Plan (Rev 1)

Issue: #3839 — [UX][PC] 首次登录强制修改密码页按 H5 手机窄卡片（maxWidth 480）渲染，不适合 PC 大屏
Checks-Index: v1
Tags: enhancement, status:todo, size:S, ui, frontend, code:js

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:S,ui,frontend,code:js" --files "frontend-pc/src/pages/ChangePassword.jsx,frontend-pc/tests/changePasswordLayout-3839.test.mjs,scripts/verify-3839-ui.mjs,scripts/verify-3839.sh,docs/spec/ui/ui.md,docs/evidence/3839/plan.md,docs/evidence/3839/evidence.json,docs/evidence/3839/pre-ready-3839.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:S`、`WARN:CHECK_UNKNOWN_TAG frontend`（流程/规模/框架标签，不是 checks 模块，登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`：`frontend-ui-interaction-check` / `render-smoke-check` 由 R1/R2 真实 headless Chromium DOM `render`（真实 `ChangePassword.jsx` + MemoryRouter + 点击/输入/导航）承担；`core-doc-check` / `core-update-audit` 由 `## Core Update` 与 R3 文档断言承担；`i18n-scan` 不新增文案键（复用既有中文常量）；`presentation-contract` 不新增 section/locale/export 体系；`api-path-check` / `contract-check` / `external-api-check` 不改 API/请求体/响应处理/后端文件；`diag-feasibility` 不新增 console 诊断；其余未选模块按不触发处理。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `grep` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `node` / `npm` / `eslint` / `vite build` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期上下文（最近批次至 #3836/#3835 等，无与 #3839 冲突结论）。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/ui/ui.md` 的「修改密码页面」章节，锁定首次登录强制改密模式的 PC 桌面端双栏布局与普通模式回归边界，详见 `## Core Update`。

## 0. 现状核对（只读，baseline `origin/develop` @ `bcec60e3f`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | 首次登录强制改密模式复用单卡片布局：根容器 `maxWidth: 480`、`margin: '0 auto'`、`minHeight: '100vh'`、`background: '#f0f2f5'`，卡片宽度仅 480，在 PC 大屏上呈窄条居中表单 | `frontend-pc/src/pages/ChangePassword.jsx:39-48` | 本 Issue 缺陷本体（H5 手机窄卡片直接用于 PC 大屏） |
| F2 | `App.jsx` 在首次登录顶部拦截 `isFirstLogin`（`location.pathname === '/user/change-password' && searchParams.get('first_login') === '1'`），直接返回 `<ChangePassword />`（无侧边栏/顶栏）；普通模式在 `MainLayout` 的 `Content`（`p-6 bg-gray-100`）内渲染并保留侧边栏/顶栏 | `frontend-pc/src/App.jsx:142,641-643,679-747,804` | 两种模式渲染上下文不同：首次登录必须自建全屏 PC 认证页壳；普通模式必须保持既有页面内卡片不变 |
| F3 | PC 管理后台既有视觉令牌：主色 `#002140`（`App.jsx` `BRAND_COLOR` 侧边栏 + `main.jsx` ConfigProvider `colorPrimary`）；主内容背景 `bg-gray-100`（`#f0f2f5`）；页面容器 `p-6`、白色卡片/顶栏 | `frontend-pc/src/App.jsx:92,679-747`；`frontend-pc/src/main.jsx:12-22` | PC 首次登录页应采用 `#002140` 品牌栏 + `#f0f2f5` 桌面背景 + 白色桌面容器的 PC 认证页布局，不再套用 H5 480px 单卡片 |
| F4 | `ChangePassword` 行为保持不变：`POST /api/user/change-password` body `{ new_password }`；成功 `code === 20000` 后 `isFirstLogin` 跳转 `/`，否则 `navigate(-1)`；首次登录显示黄色 Alert「首次登录需修改密码」+「确认修改」，普通模式无 Alert、有「取消」按钮、按钮「修改密码」 | `frontend-pc/src/pages/ChangePassword.jsx:13-37,50-58,100-108` | 本单只改首次登录布局（并共享同一表单体），不改 API、校验规则、成功跳转与普通模式交互 |
| F5 | `docs/spec/ui/ui.md`「修改密码页面」已记录两种模式与首次登录全屏锁定态，但 ASCII 布局只有单卡片、未定义 PC 桌面端容器/品牌栏/宽度，也未禁止复用 480 窄卡片 | `docs/spec/ui/ui.md:4036-4068` | 核心 UI 规格需同步 #3839 桌面布局口径，防止回退 |
| F6 | 既有 `frontend-pc` 测试体系：`node --test` 源码/纯函数守卫（如 `frontend-pc/tests/staffOrderPcWiring-3783.test.mjs` 的注入负例模式）；真实 PC 页面 DOM 渲染可用仓库既有 esbuild + headless Chromium 模式（`scripts/verify-3818-ui.mjs`：真实 `vite/esbuild` bundle + `--dump-dom` + 几何/交互断言 + Chromium 缺失 exit 2） | `frontend-pc/package.json`；`frontend-pc/tests/staffOrderPcWiring-3783.test.mjs:1-20`；`scripts/verify-3818-ui.mjs:1-80,400-470` | R1/R2 使用真实 headless Chromium DOM（非源码 grep、非 build exit 0 替代）；R3 使用 node --test 注入负例；R4 使用 ESLint + fresh `vite build` |
| F7 | 既有 `ChangePassword` 无任何测试（`grep ChangePassword frontend-pc/tests` 为空），首次登录布局/跳转与普通模式均无回归守卫 | `frontend-pc/tests`（99 个测试文件，无 ChangePassword 相关） | 测试盲区：需新增黑盒 DOM 渲染 + 静态守卫 + 注入负例 |
| F8 | 核心文档检查：`docs/spec/features.md`、`docs/topics/iam/iam.md` 与本次 PC 首次登录布局无冲突；仅需同步 `docs/spec/ui/ui.md` 修改密码页面章节 | `docs/spec/ui/ui.md:4036-4068` | 无其它核心文档冲突，无新增 `## Core Update` 之外文档 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| 提供 PC 桌面端专用的首次登录改密布局（符合 PC 管理后台桌面端容器/卡片/背景规范），不要复用 H5 的 480px 移动卡片 | D1：`ChangePassword.jsx` 首次登录分支改为 PC 桌面认证页双栏壳：全屏 `minHeight:100vh` + `#f0f2f5` 背景 + 居中桌面容器 `maxWidth:1080`、`minHeight:520`、白色圆角阴影；左侧 340px `#002140` 品牌说明栏（与 PC 后台主色一致），右侧 `flex:1` 自适应表单区（表单内容 `maxWidth:420`）；根容器不再有 `maxWidth:480`；R1 真实 DOM 断宽/几何/品牌色/无溢出 |
| 在宽屏上合理利用空间并保持视觉一致 | D1：1440x900 视口下 shell 宽 ≥900px 且 ≤1120px，品牌栏在表单栏左侧（`left < form.left`，宽 ≥320px），根容器宽等于视口宽；布局令牌沿用 `#002140` / `#f0f2f5` / 白色卡片；R1 真实几何断言 + 无水平滚动 |
| 修改成功后跳转逻辑不变（`isFirstLogin` → 首页） | D2：保持 `handleSubmit` 的 `POST /api/user/change-password`、`code === 20000` 判定与 `if (isFirstLogin) navigate('/') else navigate(-1)` 不变；R1 真实填写两密码并点击「确认修改」断言请求体与路由到 `/` |
| 普通个人中心改密页不回归 | D2：普通模式渲染分支保持既有 `maxWidth: 480`、`padding: 24`、透明背景、无 Alert、显示「取消」按钮且 `navigate(-1)`、按钮文案「修改密码」；R2 真实 DOM 断言 + 点击取消回上一页 |
| 可先同步 UI 规格文档再补 PC 渲染/截图验收 | D3：先更新 `docs/spec/ui/ui.md` 修改密码页面章节（#3839：PC 首次登录双栏布局、宽度/品牌色/Alert/按钮/无 480 窄卡片；普通模式保持 480 卡片与取消按钮）；R3 静态断言文档已含新口径；R1/R2 以真实 Chromium DOM 几何与交互替代人工截图 |
| 不引入其它回归/错误 | D2：不改后端/API/路由表/其它页面；表单校验规则与文案保持；R3 注入旧 480 根布局/品牌色错误/文档未同步负例判红；R4 ESLint `no-undef=0` + fresh PC build |

## 变更设计（实现前锁定）

### D1 PC 首次登录桌面布局（`frontend-pc/src/pages/ChangePassword.jsx`）

- 在模块顶部新增 PC 桌面布局常量（与 `App.jsx` `BRAND_COLOR` / `main.jsx` `colorPrimary` 一致）：
  - `const FIRST_LOGIN_BRAND_COLOR = '#002140'`
  - `const FIRST_LOGIN_SHELL_MAX_WIDTH = 1080`
- 将现有 Alert + 标题 + Form + 提示文案 + 提交/取消按钮抽为组件内共享的 `formContent` JSX（表单逻辑、`antd` Form/Input 规则、`onFinish={handleSubmit}`、`Button` 文案与 `loading` 状态原样保留），使两种模式共用同一表单体，避免行为分叉。
- **首次登录分支（`isFirstLogin === true`）**在普通模式 return 之前独立返回：
  - 根容器 `data-testid="first-login-layout"`：`minHeight: '100vh'`、`width: '100%'`、`boxSizing: 'border-box'`、`padding: '48px 32px'`、`display: 'flex'`、`alignItems: 'center'`、`justifyContent: 'center'`、`background: '#f0f2f5'`；**禁止**在根容器写 `maxWidth: 480` / `maxWidth: 480px`。
  - 桌面壳 `data-testid="first-login-shell"`：`width: '100%'`、`maxWidth: FIRST_LOGIN_SHELL_MAX_WIDTH`（1080）、`minHeight: 520`、`display: 'flex'`、`overflow: 'hidden'`、`borderRadius: 12`、`background: '#fff'`、`boxShadow: '0 12px 32px rgba(0, 0, 0, 0.12)'`。
  - 左侧品牌栏 `<aside data-testid="first-login-brand">`：`width: 340`、`flexShrink: 0`、`padding: '48px 36px'`、`boxSizing: 'border-box'`、`background: FIRST_LOGIN_BRAND_COLOR`、`color: '#fff'`、`display: 'flex'`、`flexDirection: 'column'`、`justifyContent: 'center'`、`gap: 16`；文案包含「TuneLoop 管理后台」「首次登录安全设置」与说明「为保障账户安全，请在首次登录时设置新密码，完成后即可正常使用系统功能。」。
  - 右侧表单区 `<main data-testid="first-login-form-panel">`：`flex: '1 1 0%'`、`minWidth: 0`、`padding: '48px 56px'`、`boxSizing: 'border-box'`、`display: 'flex'`、`alignItems: 'center'`、`justifyContent: 'center'`、`background: '#fff'`；内部表单内容容器 `width: '100%'`、`maxWidth: 420`，渲染共享 `formContent`。
  - 保留 Alert 文案「首次登录需修改密码」/说明「系统要求您在首次登录时设置新密码，完成后即可正常使用系统功能。」、标题「修改密码」、密码要求提示、主按钮「确认修改」、无取消按钮。
- **普通模式分支（`isFirstLogin === false`）**保持既有包装：`data-testid="change-password-inline-layout"` 根容器样式 `padding: 24`、`maxWidth: 480`、`margin: '0 auto'`、`display: 'flex'`、`alignItems: 'center'`、`minHeight: 'auto'`、`background: 'transparent'`；`<Card style={{ width: '100%' }}>{formContent}</Card>`；保留无 Alert、有「取消」（`navigate(-1)`）、按钮「修改密码」。
- 不修改 `handleSubmit`、`api.post('/user/change-password', { new_password: values.new_password })`、校验规则（8 位+大小写+数字）、错误提示、`isFirstLogin` 判定与路由；不改 `App.jsx`、后端 handler、其它页面、依赖或 locale 文件。

### D2 测试与证据（详见 D4）

- 新增 `frontend-pc/tests/changePasswordLayout-3839.test.mjs`（Node 22 `node --test`，无外部依赖）：
  - 读取 `frontend-pc/src/pages/ChangePassword.jsx` 与 `docs/spec/ui/ui.md`，用与注入负例共享的判定函数断言：首次登录分支存在 `first-login-layout` / `first-login-shell` / `first-login-brand` / `first-login-form-panel`，`FIRST_LOGIN_SHELL_MAX_WIDTH >= 900`（实际 1080），`FIRST_LOGIN_BRAND_COLOR === '#002140'`，首次登录分支中无 `maxWidth: 480` 根容器，品牌栏/表单区存在，普通模式仍保留 `change-password-inline-layout`、`maxWidth: 480`、取消按钮与「修改密码」文案，API 路径 `/user/change-password` 与 `navigate('/')` 保留；文档章节含 `#3839`、`maxWidth:1080`（或 `FIRST_LOGIN_SHELL_MAX_WIDTH` 同值说明）、`#002140`、双栏/PC 桌面布局及普通模式保持 480 的条款。
  - 注入负例（必须判红）：① 把 `FIRST_LOGIN_SHELL_MAX_WIDTH` 改为 480（旧 H5 窄卡片回归）→ 判定函数返回 false；② 把 `FIRST_LOGIN_BRAND_COLOR` 改为非 `#002140` → 返回 false；③ 从 `docs/spec/ui/ui.md` 删除 `#3839` 文档条款 → 返回 false；④ 删除普通模式 `maxWidth: 480`/取消按钮 → 返回 false。
  - 输出 token：`T3839_WIRING_GUARDS=1` `T3839_NORMAL_MODE_PRESERVED=1` `T3839_DOCS_SYNCED=1` `T3839_NEGATIVE_OLD_MOBILE_ROOT_RED=1` `T3839_NEGATIVE_BRAND_COLOR_RED=1` `T3839_NEGATIVE_DOC_STALE_RED=1`。
- 新增 `scripts/verify-3839-ui.mjs`（沿用 `scripts/verify-3818-ui.mjs` 的真实 DOM 模式：esbuild bundle 真实 `ChangePassword.jsx` + MemoryRouter + mock fetch + headless Chromium `--dump-dom`；Chromium 缺失 `CHROMIUM_NOT_FOUND` exit 2）：
  - 参数 `first-login`（R1）：MemoryRouter 初始 `/user/change-password?first_login=1`；mock `POST /api/user/change-password` 返回 `{ code: 20000, data: {} }`；设置有效 token/expiry；断言根容器/桌面壳/品牌栏/表单区可见与几何（1440x900 视口下根宽 ≥ 视口宽-2、shell 宽 900..1120、品牌栏宽 ≥320 且 `brand.left < form.left`、品牌栏 computed background 为 `rgb(0, 33, 64)`）、Alert「首次登录需修改密码」可见、两个密码输入框可见可点、提交按钮「确认修改」可见；用原生 setter + input 事件填入 `Passw0rdA` / `Passw0rdA` 后点击「确认修改」，等待路由到 `/`，断言 fetch 收到 `POST /api/user/change-password` 且 body `{ new_password: 'Passw0rdA' }`；断言 `document.documentElement.scrollWidth <= window.innerWidth + 1` 与无 JS 错误；负例：同一桌面判定函数对旧 `{viewportWidth:1440, rootWidth:480, shellWidth:480, brandVisible:false}` 返回 false（token `UI3839_NEGATIVE_LEGACY_MOBILE_CARD_REJECTED=1`）。
  - 参数 `normal`（R2）：MemoryRouter 初始 `['/profile','/user/change-password']`（index 1）；断言普通包装 `change-password-inline-layout` 存在且 computed `maxWidth` 为 `480px`、`padding` 为 `24px`、背景透明，无 Alert「首次登录需修改密码」，按钮文案为「修改密码」，存在「取消」；点击「取消」后路由回 `/profile`；断言无 `first-login-brand`、无 JS 错误。
  - 输出 R1/R2 对应 token（见 Evidence Contract）。
- 新增 `scripts/verify-3839.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3839`；末行 `verify_lib_finish 3839 --dir docs/evidence/3839`；支持 `r1 r2 r3 r4 all`；重命令（node/npm/eslint）经 `heavy-run.sh --scope host` 单条持锁；Node 22 探测缺失 exit 2；`verify_lib_dirty` 排除 `docs/evidence/3839` 与 `tmp`；产物写 `docs/evidence/3839/R*.txt`；不跑全量 Go 测试 / 全量 pre-ready / weapp 构建（非移动端）。
- `/work` 在 fix commit 后干净树执行 `bash scripts/verify-3839.sh all` 生成 R1–R4 产物，并写 `docs/evidence/3839/evidence.json`（schema v1，`dirty=false`，`commit`=最新 fix commit，`checks_applied` 记录本轮读取的 5 个模块）与 `docs/evidence/3839/pre-ready-3839.json`。

### D3 核心文档同步（`docs/spec/ui/ui.md`，先于代码变更）

- 在 `docs/spec/ui/ui.md`「修改密码页面」章节（约 `:4036-4068`）：
  - 首次登录强制改密模式补充 `#3839` 条款：PC 桌面端不使用 H5/手机 `maxWidth:480` 窄卡片；采用全屏锁定态 + `#f0f2f5` 桌面背景 + 居中桌面双栏认证壳（`maxWidth:1080`，最小高度 520px，白色圆角容器），左栏 340px 品牌说明栏（底色 `#002140`，与 PC 管理后台主色一致，白字「TuneLoop 管理后台」「首次登录安全设置」），右栏自适应表单区（表单内容 `maxWidth:420`）；保留黄色 Alert「首次登录需修改密码」、密码要求提示与「确认修改」主按钮，成功跳转首页，宽屏无水平溢出；无侧边栏/顶栏/返回按钮。
  - 普通模式条款明确保持不变：保留侧边栏和顶栏、`maxWidth:480` 居中卡片、无 Alert、有「取消」按钮返回上一页、提交按钮「修改密码」。
  - 更新章节中的 ASCII 布局示意为 PC 双栏示意（或补充双栏示意并保留普通模式说明），确保文档不再把首次登录描述成窄卡片。

## Core Update

[Core Update Required] —— 同步核心文档 `docs/spec/ui/ui.md` 的修改密码页面规格。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | 「修改密码页面」（约 `:4036-4068`）只有两种模式说明与单卡片 ASCII 图，未定义 PC 桌面端容器/品牌栏/宽度，也未禁止 480 窄卡片；普通模式未明确卡片边界 | 首次登录强制改密模式新增 `#3839`：PC 桌面双栏认证壳（`#f0f2f5` 背景、`maxWidth:1080`、最小高度 520、白色圆角容器、340px `#002140` 品牌栏、右侧自适应表单区 `maxWidth:420`、保留 Alert/密码要求/「确认修改」、成功跳转首页、无侧边栏/顶栏/返回、宽屏无水平溢出）；明确不再使用 H5 `maxWidth:480` 单卡片；普通模式明确保持 `maxWidth:480` 卡片、无 Alert、有「取消」与「修改密码」按钮；更新布局示意 | UI 规格是 PC 认证页布局与审计的唯一权威；旧描述不足以防止回归到 H5 窄卡片，Owner 要求先同步 UI 规格再补 PC 渲染验收 |

## Input Truth & Tool Preflight

- **Source of truth（代码/文档为据）**：
  1. 缺陷实现：`frontend-pc/src/pages/ChangePassword.jsx:1-113`（首次登录 39-48 行包装 + 50-58 Alert + 62-109 表单 + 100-108 按钮/取消 + 13-37 提交导航）。
  2. 路由与布局上下文：`frontend-pc/src/App.jsx:92`（`BRAND_COLOR = '#002140'`）、`142,641-643`（`isFirstLogin` 早返回 `<ChangePassword />`）、`679-747`（PC 侧边栏/白色 Header/`Content className="p-6 bg-gray-100"`）、`804`（普通模式路由）；`frontend-pc/src/main.jsx:12-22`（`colorPrimary: '#002140'`）。
  3. 核心文档：`docs/spec/ui/ui.md:4036-4068`（修改密码页面两种模式现状与布局）。
  4. 测试/证据基线：`scripts/verify-3818-ui.mjs`（esbuild + headless Chromium 真实 DOM、`CHROMIUM_NOT_FOUND` exit 2）、`scripts/verify-3818.sh`（`verify-lib.sh` provenance/token 对账、heavy-run 持锁）、`frontend-pc/tests/staffOrderPcWiring-3783.test.mjs`（node --test 源码守卫 + 注入负例模式）、`frontend-pc/package.json`（无 jsdom/vitest，`node --test` + vite build）、`frontend-pc/eslint.config.mjs`（`no-undef` error）。
- **差异核对（只读）**：F1–F8 为现状与期望差异；差异仅落在 `frontend-pc/src/pages/ChangePassword.jsx` 的首次登录/普通模式分支、`docs/spec/ui/ui.md` 修改密码页面章节、新增测试与证据 runner；不改后端/API/路由表/其它页面/依赖/locale。若 `/work` 前基线漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **损坏输入/边界拒绝规则**：
  - 首次登录模式：必须渲染桌面双栏壳且无 480 根容器；宽屏无水平溢出；Alert/两密码框/「确认修改」存在；提交成功后跳转 `/`；不得出现普通模式「取消」按钮。
  - 普通模式：必须保留 `maxWidth:480` 卡片、无首次登录 Alert、有「取消」并回退上一页、按钮文案「修改密码」；不得渲染首次登录品牌栏。
  - 宽屏/窄屏：R1 以 1440x900 视口断言桌面布局；不对移动端 PC 浏览器做像素级验收（见 Out of Scope）。
  - 密码提交：保留既有校验（8 位+大写+小写+数字、两次一致）；R1 使用合法密码 `Passw0rdA`；错误路径不改变（非本单范围）。
  - 缺失 Chromium/Node 22：runner exit 2（基础设施错误，不得写成 SKIP 或 PASS）。
  - 文档未同步（`#3839` 缺失）→ R3 `T3839_DOCS_SYNCED=0` 判红。
  - 旧 480 窄卡片回归 → R1 `UI3839_FIRST_LOGIN_DESKTOP_SHELL=0` 且 R3 `T3839_NEGATIVE_OLD_MOBILE_ROOT_RED`/`T3839_WIRING_GUARDS` 判红。

## Decision Lock

- **D1（布局，已锁定）**：采用 PC 桌面双栏认证页（`#f0f2f5` 全屏背景 + `maxWidth:1080` 白色桌面壳 + 340px `#002140` 品牌栏 + 右栏自适应表单区 `maxWidth:420`），不复用 H5 480 窄卡片。理由：与 PC 管理后台主色/背景/卡片规范一致，宽屏合理利用空间；锁定条件：无。
- **D2（行为，已锁定）**：只改首次登录布局包装与将表单体抽为共享 JSX；`POST /api/user/change-password` 请求体、校验规则、成功 `isFirstLogin → '/'` / 普通 `navigate(-1)`、普通模式 480 卡片与取消按钮全部保持。锁定条件：无。
- **D3（文档，已锁定）**：先同步 `docs/spec/ui/ui.md` 修改密码页面章节（#3839 桌面布局 + 普通模式边界），再实现代码；文档变更属 Core Update。锁定条件：无。
- **D4（证据形态，已锁定）**：R1/R2 必须为真实 headless Chromium DOM（真实页面 bundle + 几何/交互/路由/请求断言，禁止源码 grep 或 build exit 0 替代）；R3 为 node --test 源码结构断言 + 注入负例 + 文档断言（适用既有 #2998/#3783 UI static exemption / Owner 豁免，用户可见行为由 R1/R2 render 证据承担）；R4 为 ESLint + fresh `npm run build`；所有 artifact 经 `verify-lib.sh` provenance + token 对账。
- **D5（范围与拆分，已锁定）**：产品源文件仅 1 个（`ChangePassword.jsx`）+ 核心文档 1 个 + 新测试 1 个 + 2 个 verify 脚本；未超过 3 个产品文件，无需 `/split`；标签 `size:S` 保持。
- **D6（标签提示）**：`WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:S` / `frontend` 为流程/规模/框架标签，非 checks 模块；已登记，不静默忽略。未选模块按页首 `SKIP:CHECK_NOT_SELECTED` 内联覆盖。
- **D7（资源/环境）**：无新增依赖、无 DB/API/迁移改动；R1/R2 依赖仓库既有 `frontend-pc/node_modules`、Node 22、headless Chromium（`~/.cache/ms-playwright`）与 `esbuild`；缺失时基础设施 exit 2。

## Out of Scope

- PC 端移动/窄屏响应式精调（本单仅按 Issue 修复 PC 大屏首次登录桌面布局；窄屏 <900px 的 PC 浏览器可保留双栏自然收缩，不要求专门移动端像素级验收）。
- `Setup` 页、`LogoutPage`、`AuthCallback` 错误页、IAM OAuth 登录页等其它认证/初始化页面的布局改造。
- 修改密码后端 handler 行为、密码校验规则、限流、IAM 同步、API 字段或响应调整。
- 普通个人中心改密页的视觉改版（必须保持现状，不在此单优化）。
- 新增 locale/i18n 文案体系、主题令牌 Provider 或白标化接入（沿用既有中文常量与 `#002140`/`#f0f2f5` 视觉值）。
- 人工截图/真机验收（R1/R2 以真实 Chromium DOM 几何与交互作为机器证据；人工观感由后续常规验收覆盖）。

### Workload

- Size: S
- Basis: 产品实现 1 文件（`frontend-pc/src/pages/ChangePassword.jsx`）+ 核心文档 1 文件（`docs/spec/ui/ui.md`）+ 新测试 1 文件 + 2 个证据脚本 + 4 行证据产物与持久 pre-ready gate；无 migration、无新端点、无新依赖。
- Confidence: high（根因与两种模式上下文已由源码定位；PC 既有主色/背景/容器令牌明确；真实 Chromium DOM、node --test 与 verify-lib 模式在 #3818/#3783 有可复用先例）。

### Files（变更文件清单）

实现：

- `frontend-pc/src/pages/ChangePassword.jsx`

文档：

- `docs/spec/ui/ui.md`

测试：

- `frontend-pc/tests/changePasswordLayout-3839.test.mjs`
- `scripts/verify-3839-ui.mjs`
- `scripts/verify-3839.sh`

证据产物：

- `docs/evidence/3839/plan.md`
- `docs/evidence/3839/evidence.json`
- `docs/evidence/3839/pre-ready-3839.json`
- `docs/evidence/3839/R1-first-login-desktop-dom.txt`
- `docs/evidence/3839/R2-normal-mode-dom.txt`
- `docs/evidence/3839/R3-wiring-and-docs.txt`
- `docs/evidence/3839/R4-lint-build.txt`

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 PC 首次登录改密桌面双栏布局 + Alert/表单/提交成功跳转 `/` + 旧 480 负例判红 | `frontend-pc/src/pages/ChangePassword.jsx`、`scripts/verify-3839-ui.mjs` | `bash scripts/verify-3839.sh r1`（esbuild bundle 真实页面 + MemoryRouter `/user/change-password?first_login=1` + mock `POST /api/user/change-password` + headless Chromium 1440x900） | 首次登录强制改密（`first_login=1`）；填写合法新密码并点击「确认修改」；旧 480 窄卡片负例 | PC（headless Chromium 真实 DOM） | 根容器铺满视口且无 `maxWidth:480`；桌面壳宽 900..1120；左侧 `#002140` 品牌栏宽 ≥320 且位于表单左侧；右侧表单区含黄色 Alert「首次登录需修改密码」、两个密码输入框、按钮「确认修改」；提交发出 `POST /api/user/change-password` body `{new_password:'Passw0rdA'}` 后路由到 `/`；无水平溢出、无 JS 错误；旧 480 布局判定为 false | `bash scripts/verify-3839.sh r1` → `docs/evidence/3839/R1-first-login-desktop-dom.txt` |
| R2 普通个人中心改密模式不回归（480 卡片/无 Alert/取消返回/按钮文案） | `frontend-pc/src/pages/ChangePassword.jsx`、`scripts/verify-3839-ui.mjs` | `bash scripts/verify-3839.sh r2`（真实页面 + MemoryRouter `['/profile','/user/change-password']` + headless Chromium） | 普通模式（无 `first_login` 参数）；点击「取消」 | PC（headless Chromium 真实 DOM） | 普通包装 `change-password-inline-layout` 存在且 computed `maxWidth:480px`/`padding:24px`/背景透明；无 Alert「首次登录需修改密码」；按钮文案「修改密码」；存在「取消」且点击后路由回 `/profile`；不渲染首次登录品牌栏；无 JS 错误 | `bash scripts/verify-3839.sh r2` → `docs/evidence/3839/R2-normal-mode-dom.txt` |
| R3 接线守卫 + 注入负例 + UI 规格文档同步 | `frontend-pc/tests/changePasswordLayout-3839.test.mjs`、`frontend-pc/src/pages/ChangePassword.jsx`、`docs/spec/ui/ui.md` | `bash scripts/verify-3839.sh r3`（Node 22 `node --test`） | 源码结构断言/文档静态断言（evidence_type: static，Owner 豁免）；注入旧 480 根布局、错误品牌色、文档未同步负例 | PC（Node 纯静态 + 注入负例） | 首次登录桌面标记/常量/普通模式保留/API 与导航接线全真；`docs/spec/ui/ui.md` 修改密码页面含 `#3839`、PC 双栏布局与普通模式保持条款；旧 480 根布局/品牌色错误/文档缺 #3839 负例均判红 | `bash scripts/verify-3839.sh r3` → `docs/evidence/3839/R3-wiring-and-docs.txt` |
| R4 改动文件 ESLint（no-undef=0）+ fresh PC 构建 | `frontend-pc/src/pages/ChangePassword.jsx`、`scripts/verify-3839.sh` | `bash scripts/verify-3839.sh r4`（Node 22 ESLint + 清空 `frontend-pc/dist` 后 fresh `npm run build`） | fix commit 后干净工作树；Node 22 + `frontend-pc/node_modules` 可用 | PC（JS lint + Vite 生产构建） | `R4_ESLINT_EXIT=0`、`R4_ESLINT_UNDEF=0`、`R4_BUILD_EXIT=0` | `bash scripts/verify-3839.sh r4` → `docs/evidence/3839/R4-lint-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | headless Chromium 真实 DOM：真实 `ChangePassword.jsx` + MemoryRouter + 输入/点击/导航/几何/请求断言 |
| R2 | render | headless Chromium 真实 DOM：普通模式渲染、卡片样式、取消返回路由断言 |
| R3 | static | Node 22 `node --test`：源码/文档接线守卫 + 注入负例 |
| R4 | static | Node 22 ESLint（no-undef=0）+ fresh `vite build` 退出码 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | esbuild 真实页面 bundle + headless Chromium 1440x900；MemoryRouter 初始 `/user/change-password?first_login=1`；有效 token/expiry；mock `POST /api/user/change-password` 返回 `{code:20000,data:{}}`；原生 setter + input 事件填入 `Passw0rdA`/`Passw0rdA` 后点击「确认修改」；旧布局判定输入 `{viewportWidth:1440,rootWidth:480,shellWidth:480,brandVisible:false}` | `bash scripts/verify-3839.sh r1`（真实页面 render + DOM 交互/几何/路由/请求） | `docs/evidence/3839/R1-first-login-desktop-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_UI_EXIT=0` `UI3839_FIRST_LOGIN_DESKTOP_SHELL=1` `UI3839_FIRST_LOGIN_BRAND_LEFT=1` `UI3839_FIRST_LOGIN_FORM_VISIBLE=1` `UI3839_FIRST_LOGIN_SUBMIT_REDIRECT=1` `UI3839_FIRST_LOGIN_NO_OVERFLOW=1` `UI3839_FIRST_LOGIN_NO_JS_ERRORS=1` `UI3839_NEGATIVE_LEGACY_MOBILE_CARD_REJECTED=1` | 首次登录仍用 `maxWidth:480` 根容器 → `UI3839_FIRST_LOGIN_DESKTOP_SHELL=0`；品牌栏缺失/不在左侧/品牌色非 `rgb(0, 33, 64)` → `UI3839_FIRST_LOGIN_BRAND_LEFT=0`；Alert/密码框/提交按钮不可见 → `UI3839_FIRST_LOGIN_FORM_VISIBLE=0`；提交请求体/路由非 `/` → `UI3839_FIRST_LOGIN_SUBMIT_REDIRECT=0`；宽屏水平溢出 → `UI3839_FIRST_LOGIN_NO_OVERFLOW=0`；JS 错误 → `UI3839_FIRST_LOGIN_NO_JS_ERRORS=0`；负例判定不能拒绝旧 480 布局 → `UI3839_NEGATIVE_LEGACY_MOBILE_CARD_REJECTED=0`；Chromium 缺失/渲染失败 → `R1_UI_EXIT` 非 0 |
| R2 | esbuild 真实页面 bundle + headless Chromium；MemoryRouter 初始 `['/profile','/user/change-password']`（index 1）；mock fetch 通用成功；渲染后点击「取消」 | `bash scripts/verify-3839.sh r2`（真实页面 render + DOM 样式/路由断言） | `docs/evidence/3839/R2-normal-mode-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_UI_EXIT=0` `UI3839_NORMAL_MODE_CARD_MAX480=1` `UI3839_NORMAL_MODE_NO_FIRST_LOGIN_ALERT=1` `UI3839_NORMAL_MODE_CANCEL_BACK=1` `UI3839_NORMAL_MODE_SUBMIT_COPY=1` `UI3839_NORMAL_MODE_NO_JS_ERRORS=1` | 普通模式卡片不再 `maxWidth:480px`/padding 24/透明背景 → `UI3839_NORMAL_MODE_CARD_MAX480=0`；普通模式出现首次登录 Alert 或品牌栏 → `UI3839_NORMAL_MODE_NO_FIRST_LOGIN_ALERT=0`；取消按钮缺失或未回 `/profile` → `UI3839_NORMAL_MODE_CANCEL_BACK=0`；按钮文案非「修改密码」→ `UI3839_NORMAL_MODE_SUBMIT_COPY=0`；JS 错误 → `UI3839_NORMAL_MODE_NO_JS_ERRORS=0` |
| R3 | Node 22 `node --test`；真实 `ChangePassword.jsx` + `docs/spec/ui/ui.md`；注入负例 1（`FIRST_LOGIN_SHELL_MAX_WIDTH = 480`）、负例 2（品牌色改非 `#002140`）、负例 3（文档删除 `#3839` 条款）、负例 4（普通模式删 `maxWidth: 480`/取消按钮） | `bash scripts/verify-3839.sh r3`（node --test 守卫 + 注入负例） | `docs/evidence/3839/R3-wiring-and-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_NODE_TEST_EXIT=0` `T3839_WIRING_GUARDS=1` `T3839_NORMAL_MODE_PRESERVED=1` `T3839_DOCS_SYNCED=1` `T3839_NEGATIVE_OLD_MOBILE_ROOT_RED=1` `T3839_NEGATIVE_BRAND_COLOR_RED=1` `T3839_NEGATIVE_DOC_STALE_RED=1` | 首次登录缺少桌面标记/常量或保留 480 根容器 → `T3839_WIRING_GUARDS=0`；普通模式丢失 480/取消/文案 → `T3839_NORMAL_MODE_PRESERVED=0`；`docs/spec/ui/ui.md` 缺 `#3839` 桌面布局条款 → `T3839_DOCS_SYNCED=0`；任一注入负例未被判红 → 对应 `T3839_NEGATIVE_*_RED=0`；node --test 失败 → `R3_NODE_TEST_EXIT` 非 0 |
| R4 | fix commit 后干净工作树；Node 22 + `frontend-pc/node_modules`；ESLint 针对 `frontend-pc/src/pages/ChangePassword.jsx`；清空 `frontend-pc/dist` 后 fresh `npm run build` | `bash scripts/verify-3839.sh r4`（ESLint + fresh PC build） | `docs/evidence/3839/R4-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_ESLINT_EXIT=0` `R4_ESLINT_UNDEF=0` `R4_BUILD_EXIT=0` | ESLint 非 0 或 `no-undef>0` → `R4_ESLINT_EXIT`/`R4_ESLINT_UNDEF` 非期望值；PC 构建失败或复用旧 dist → `R4_BUILD_EXIT` 非 0；出现全量 Go 测试/全量 pre-ready 痕迹 → 对应断言失败 |

### Assertions

- **R1**：8 个 token 取断言列值；真实桌面双栏布局（根宽 = 视口宽、shell 1080 范围内、品牌栏 `#002140` 在左、表单区在右）、首次登录 Alert/两密码框/「确认修改」可见可点、合法密码提交走 `POST /api/user/change-password` body 并跳转 `/`、无水平溢出与 JS 错误；旧 480 布局负例被同一判定函数拒绝。
- **R2**：6 个 token 取断言列值；普通模式保持 `maxWidth:480px`/`padding:24px`/透明背景卡片，无首次登录 Alert 与品牌栏，按钮「修改密码」与「取消」可用，取消回到上一页 `/profile`，无 JS 错误。
- **R3**：7 个 token 取断言列值；源码接线守卫全真、普通模式保留、`docs/spec/ui/ui.md` 已同步 #3839 桌面布局与普通模式边界；4 个注入负例（480 窄壳/品牌色错误/文档缺条款/普通模式回归）均判红。
- **R4**：3 个 token 取断言列值；改动文件 ESLint 0 错、`no-undef=0`，fresh PC 生产构建成功。
- **provenance**：4 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3839 --dir docs/evidence/3839` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`FULL_SUITE_EXIT=`、`PANIC_COUNT=`；不得使用 `tmp/` 或仓库外路径作为产物；不得以源码 grep 或 `build exit 0` 替代 R1/R2 真实渲染证据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3839/R1-first-login-desktop-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3839/R2-normal-mode-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3839/R3-wiring-and-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3839/R4-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3839/pre-ready-3839.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3839.sh r1` | `docs/evidence/3839/R1-first-login-desktop-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_UI_EXIT=0` `UI3839_FIRST_LOGIN_DESKTOP_SHELL=1` `UI3839_FIRST_LOGIN_BRAND_LEFT=1` `UI3839_FIRST_LOGIN_FORM_VISIBLE=1` `UI3839_FIRST_LOGIN_SUBMIT_REDIRECT=1` `UI3839_FIRST_LOGIN_NO_OVERFLOW=1` `UI3839_FIRST_LOGIN_NO_JS_ERRORS=1` `UI3839_NEGATIVE_LEGACY_MOBILE_CARD_REJECTED=1` | 8 个 token 取断言列值 | 首次登录仍用 `maxWidth:480` 根容器 → `UI3839_FIRST_LOGIN_DESKTOP_SHELL=0`；品牌栏缺失/非左侧/品牌色非 `rgb(0, 33, 64)` → `UI3839_FIRST_LOGIN_BRAND_LEFT=0`；Alert/密码框/提交按钮不可见 → `UI3839_FIRST_LOGIN_FORM_VISIBLE=0`；提交请求体/路由非 `/` → `UI3839_FIRST_LOGIN_SUBMIT_REDIRECT=0`；水平溢出 → `UI3839_FIRST_LOGIN_NO_OVERFLOW=0`；JS 错误 → `UI3839_FIRST_LOGIN_NO_JS_ERRORS=0`；旧 480 负例未被拒 → `UI3839_NEGATIVE_LEGACY_MOBILE_CARD_REJECTED=0`；Chromium 缺失/渲染失败 → `R1_UI_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3839.sh r2` | `docs/evidence/3839/R2-normal-mode-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_UI_EXIT=0` `UI3839_NORMAL_MODE_CARD_MAX480=1` `UI3839_NORMAL_MODE_NO_FIRST_LOGIN_ALERT=1` `UI3839_NORMAL_MODE_CANCEL_BACK=1` `UI3839_NORMAL_MODE_SUBMIT_COPY=1` `UI3839_NORMAL_MODE_NO_JS_ERRORS=1` | 6 个 token 取断言列值 | 普通模式卡片非 `maxWidth:480px`/`padding:24px`/透明背景 → `UI3839_NORMAL_MODE_CARD_MAX480=0`；出现首次登录 Alert/品牌栏 → `UI3839_NORMAL_MODE_NO_FIRST_LOGIN_ALERT=0`；取消缺失或未回 `/profile` → `UI3839_NORMAL_MODE_CANCEL_BACK=0`；按钮文案非「修改密码」→ `UI3839_NORMAL_MODE_SUBMIT_COPY=0`；JS 错误 → `UI3839_NORMAL_MODE_NO_JS_ERRORS=0` | dev |
| R3 | `bash scripts/verify-3839.sh r3` | `docs/evidence/3839/R3-wiring-and-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_NODE_TEST_EXIT=0` `T3839_WIRING_GUARDS=1` `T3839_NORMAL_MODE_PRESERVED=1` `T3839_DOCS_SYNCED=1` `T3839_NEGATIVE_OLD_MOBILE_ROOT_RED=1` `T3839_NEGATIVE_BRAND_COLOR_RED=1` `T3839_NEGATIVE_DOC_STALE_RED=1` | 7 个 token 取断言列值 | 首次登录缺桌面标记/常量或保留 480 根容器 → `T3839_WIRING_GUARDS=0`；普通模式丢失 480/取消/文案 → `T3839_NORMAL_MODE_PRESERVED=0`；`docs/spec/ui/ui.md` 缺 `#3839` 桌面布局条款 → `T3839_DOCS_SYNCED=0`；任一注入负例未判红 → 对应 `T3839_NEGATIVE_*_RED=0`；node --test 失败 → `R3_NODE_TEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3839.sh r4` | `docs/evidence/3839/R4-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_ESLINT_EXIT=0` `R4_ESLINT_UNDEF=0` `R4_BUILD_EXIT=0` | 3 个 token 取断言列值 | ESLint 非 0 或 `no-undef>0`；fresh PC 构建失败或复用旧 dist；出现全量 Go 测试/全量 pre-ready 痕迹 → 对应 token 非期望值 | dev |

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1214*

