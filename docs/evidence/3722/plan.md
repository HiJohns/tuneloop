## Accepted Plan (Rev 1)

Issue: #3722 — [Bug][weapp] 纯维修师首页底条显示 4 项含商城，我的/维修页为 3 项
Checks-Index: v1

Tags: bug, code:js, ui, doc

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "frontend-mobile/src/hooks/useSiteRoles.js,frontend-mobile/src/components-weapp/BottomNav.jsx,frontend-mobile/src/components/BottomNav.jsx,frontend-mobile/scripts/page-smoke/bottom-nav-roles-3722.test.jsx,frontend-mobile/scripts/page-smoke/taro-stub.js,scripts/verify-3722.sh,docs/spec/ui/ui.md,docs/cases/navigation.md,docs/evidence/3722/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` 为流程/规模标签（登记于 Decision Lock D7）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤处理并记录 `SKIP:CHECK_NOT_SELECTED`（核心文档一致性、前后端契约、迁移、i18n、呈现契约等由本文只读核对及 R1–R3 证据覆盖）。
> **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint`，未运行 `npm`、`vitest`、`eslint`、`go`、`make`、全量 pre-ready，未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。
> **frontend-diag 应用**：本单不是 Console 运行时错误（无 `ReferenceError`/`TypeError`/白屏），根因由源码定位为「`BottomNav` 仅在 mount 时拉一次角色且无 token 直接跳过，常驻 tab 页/登录后/切账号后不刷新角色」；不新增任何 `console.log`/`alert` 诊断代码。
> **api-path-check 应用**：本单不新增/不修改 API 调用路径或请求工具；复用现有 `apiFetch` + `env.apiBaseUrl` 访问既有 `GET /api/site-members/me`（`scripts/api-endpoint-check.sh --check` 实测 `OK=1 UNKNOWN=0 TOTAL=1`），无 `/api/api` 双前缀或缺失前缀风险。
> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/ui/ui.md`（§底部导航，L1392-1394）、`docs/cases/navigation.md`（前置条件/实现约定/关键规则/验收，L42/L64/L68/L84）、`docs/cases/h5-weapp-differences.md`（A5 生命周期刷新 / A15 平台层抽象，L31/L31-45）、`docs/spec/api/api.md`（不改 API）、`docs/spec/features.md`（无相关条目）、`docs/topics/iam/iam.md`（symlink）、`README.md`（无相关描述）。`docs/cases/navigation.md` 当前明确写「角色拉取在组件内完成（挂载时一次 `GET /api/site-members/me`；未登录跳过）」，与 Issue 期望「常驻 tab 页在登录/切换登录点/切换账号/复显后同步角色」冲突 → 按 **`[Core Update Required]`** 处理：先修订 `docs/spec/ui/ui.md` 与 `docs/cases/navigation.md`，再改代码。

## 0. 现状与根因（只读核对，baseline `origin/develop` @ `31db6c676`；当前 checkout `main` @ `14d0839fb`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | weapp `BottomNav` 的 `roles` state 初始 `null`，仅在 mount 的 `useEffect(..., [])` 内拉取 `GET /api/site-members/me`，且开头 `if (!getToken()) return`，无重试/事件订阅/页面复显刷新 | `frontend-mobile/src/components-weapp/BottomNav.jsx:14-28` | 未登录时 mount 的页面实例永久保留 `roles=null`；`isPureTech = roles ? isPureTechnician(roles) : false` → 显示「商城」 |
| F2 | H5 `BottomNav` 同一模式：mount 一次 `useEffect` + `if (!getToken()) return` + `roles=null` 默认显示商城 | `frontend-mobile/src/components/BottomNav.jsx:14-28` | 若 BottomNav 在登录/切号前已挂载且未 remount（visibility/pageshow/同页登录），同样保留旧/空角色 |
| F3 | 纯维修师判定口径 `isPureTechnician(roles)` = roles 含 `repair_technician` 且不含 `site_admin`/`site_member`；`roles` 权威来源 `GET /api/site-members/me`（网点角色 ∪ JWT `fn_roles`） | `frontend-mobile/src/utils/role.js:19-24`；`backend/main.go:879` | 角色数据源本身正确（#3679 个人中心已正确识别纯维修师），问题只在 `BottomNav` 拉取生命周期 |
| F4 | weapp 首页是 tab 页（`custom:true` 隐藏系统 tabBar，由 `BottomNav` 渲染底条）；`switchTab` 保留页面实例，仅触发 `useDidShow`，不重新 mount | `frontend-mobile/src/app.config.ts:118-140`；`frontend-mobile/src/pages-weapp/Home.jsx:450,704`；`frontend-mobile/src/custom-tab-bar/index.jsx:1-10` | 首页 `BottomNav` mount 后不会因切回重新执行 `useEffect`；进入「我的」/「维修」时新页面 mount 且此时已有 token，所以请求成功显示 3 项 |
| F5 | 平台层已提供对称的 `useDidShow`（weapp = `Taro.useDidShow`，H5 = 首次挂载 + `pageshow(persisted)` / `visibilitychange(visible)`）与 `eventBus`（weapp = `Taro.eventCenter`，H5 = `window` 事件） | `frontend-mobile/src/platform/index.weapp.js:15,273-277`；`frontend-mobile/src/platform/browser.js:6-26,203-207`；`frontend-mobile/src/components/PageShell.jsx:9`；`frontend-mobile/src/hooks/useIdentityGuard.js:28-40` | 可直接复用平台抽象，避免在 `BottomNav` 内硬编码 `@tarojs/taro` / `window`；`useIdentityGuard` 已是 `useEffect + useDidShow` 先例 |
| F6 | 登录/切换登录点/切换账号成功后多处会 `eventBus.emit('loginSuccess')`；`storeLoginToken` 统一发事件 | `frontend-mobile/src/services/api.js:142-156`；`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:288,341,388,462`；`frontend-mobile/src/pages-weapp/login/Login.jsx:42,123`；`frontend-mobile/src/pages-weapp/Profile.jsx:202-203` | `BottomNav` 当前未订阅 `loginSuccess`，页内/常驻组件不能感知身份变化 |
| F7 | 现有 page-smoke 测试桩 `taro-stub.js` 未提供 `Taro.eventCenter`（weapp 平台 `eventBus` 依赖它）；`safe-area-3700.test.jsx` R7 曾临时 `if (!Taro.eventCenter)` 补丁，R1 未补 | `frontend-mobile/scripts/page-smoke/taro-stub.js`；`frontend-mobile/scripts/page-smoke/safe-area-3700.test.jsx:473` | 引入 `eventBus.on('loginSuccess', ...)` 后，任何 mock/解析到 `index.weapp.js` 的既有测试渲染 `BottomNav`/Profile 需有 `eventCenter` 才能不抛错；应在测试桩补全固定实现 |
| F8 | 现有 `BottomNav` 无专属角色刷新 render 测试；`safe-area-3700.test.jsx` 只覆盖底栏安全区 padding/点击与 Profile 弹层；`cart-profile-scroll-3373` 只覆盖底栏位置 | `frontend-mobile/scripts/page-smoke/`（`grep -l BottomNav` 仅 `safe-area-3700` / 间接 `cart-profile-scroll-3373` / `weapp-profile-badge-3087`） | 缺少「未登录 mount → 登录/切号/复显后底条按新角色重算」「顾客/员工仍显示商城」「慢响应竞态」覆盖 |
| F9 | 文档 `navigation.md` 记录旧口径「挂载时一次 `GET /api/site-members/me`；未登录跳过」，且可见性矩阵/关键规则仍写「租赁」（现状/`ui.md` 已由 #2175 改为「商城」）；`ui.md` §底部导航要求按当前账户角色构造但未规定刷新生命周期 | `docs/cases/navigation.md:42,64,68,84`；`docs/spec/ui/ui.md:1392-1394` | 需 Core Update：补角色刷新生命周期契约、同步「商城」口径；`docs/cases/h5-weapp-differences.md` 已有 A5（生命周期刷新机制差异、刷新时机须语义等价）与 A15（平台层抽象），本单两端共用同一 hook，无需新增可接受差异条目 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 纯维修师点击底条「首页」显示 4 项（含商城），点「我的」/「维修」显示 3 项（首页、维修、我的） | 新增共享 `frontend-mobile/src/hooks/useSiteRoles.js`，按当前 token 拉取/缓存 `GET /api/site-members/me` 的 `roles`；weapp `components-weapp/BottomNav.jsx` 与 H5 `components/BottomNav.jsx` 均改为 `const roles = useSiteRoles()` 并沿用 `isPureTechnician(roles)` 判定，彻底移除组件内 mount-only `useEffect`；纯维修师在 `active=home/service/profile` 均渲染 3 项且无「商城」 |
| 2. 登录完成后、切换登录点/切换账号后，常驻 tab 页（如首页）的底条角色同步更新（复显时重拉、订阅登录变化或使用共享角色缓存） | `useSiteRoles` 在 mount + 平台 `useDidShow`（weapp tab `switchTab` 复显 / H5 `pageshow`/`visibilitychange`）+ `eventBus.on('loginSuccess')` 时刷新；token-keyed 共享缓存让重新 mount 免闪烁；`useDidShow` 保证常驻 tab 页复显重拉；`loginSuccess` 覆盖页内登录/切号 |
| 3. 顾客/网点员工仍正常显示「商城」，不能误隐藏 | 仅在 `isPureTechnician(roles)` 为真（含 `repair_technician` 且不含 `site_admin`/`site_member`）时隐藏商城；`roles=null`/空数组/员工兼师傅/顾客均显示商城；无 token 清空缓存与角色（游客显示商城）；R1/R2 负例与正向断言覆盖 |
| 4. 回归覆盖 weapp 与 H5 底条 | 新增 `frontend-mobile/scripts/page-smoke/bottom-nav-roles-3722.test.jsx`，真实 `render(` weapp/H5 `BottomNav`（含 weapp `Home` 集成）并 `fireEvent`/`act` 触发 `loginSuccess`/`pageshow`，断言 3/4 项、无商城/有商城、慢响应丢弃、登出复位；R3 再跑 ESLint、定向 vitest 回归、fresh `build:h5`/`build:weapp` 与 wxml 原生 HTML 探针 |
| 5. 根因清理：避免 H5/weapp 各自维护一份角色拉取逻辑再次漂移 | 两端 `BottomNav` 只调用共享 `useSiteRoles`（静态断言 `STATIC_HOOK_WIRED=1`），角色刷新/缓存/竞态处理只在 hook 一处；文档同步记录 `useSiteRoles` 生命周期 |

## Core Update（`[Core Update Required]`，先文档后代码）

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md`（§底部导航，约 L1392-1394） | 只写「tabs 按当前账户角色构造 / roles 来自 `GET /api/site-members/me` / 纯维修师隐藏商城」，未定义角色刷新生命周期 | 在底部导航约定追加一条 `- **角色刷新（#3722）**：...`：`BottomNav` 角色由共享 `useSiteRoles` 拉取；挂载、页面重新显示（平台 `useDidShow`：weapp tab `switchTab` 复显 / H5 `pageshow`/`visibilitychange`）与 `loginSuccess`（登录/切换登录点/切换账号）时刷新；按当前 token 缓存角色，token 变化/清除时丢弃旧角色与在途过期响应；未登录/游客不拉取角色按顾客显示「商城」；纯维修师在首页/维修/我的底栏均为三项（首页/维修/我的）并隐藏「商城」 | 核心 UI 文档需记录底条角色刷新契约，防止常驻 tab 页再次保留登录前/切号前旧角色 |
| `docs/cases/navigation.md`（前置条件/实现约定/关键规则/验收/可见性矩阵/跳转语义） | 前置条件/实现约定写「角色拉取在组件内完成（挂载时一次 `GET /api/site-members/me`；未登录跳过）」；矩阵/关键规则/验收仍写「租赁」tab | 将「挂载时一次」改为共享 `useSiteRoles` 生命周期（挂载、`useDidShow` 复显、`loginSuccess` 登录/切号刷新；按 token 缓存并在 token 变化/清除时丢弃旧角色与过期响应；未登录/游客不拉取角色）；同步底条 tab 名称为「商城」（controls/矩阵/关键规则/验收的「租赁」→「商城」，保留「我的租赁」二级页语义与历史 `#1884` 引用） | 消除文档与 Issue 期望冲突，并与 `docs/spec/ui/ui.md` / #2175 商城口径一致 |

> `docs/cases/h5-weapp-differences.md` 核对后不新增条目：现有 A5「生命周期刷新（H5 visibility/pageshow vs weapp useDidShow，刷新时机须语义等价）」与 A15「平台层抽象（`browser.js` / `index.weapp.js` 导出对称）」已覆盖机制差异；本单两端共用同一 `useSiteRoles`（经平台 `useDidShow`/`eventBus`），用户可见结果等价。`docs/spec/api/api.md` 无 API 契约变更不改；`docs/spec/features.md` 无相关条目不改；`docs/topics/iam/iam.md` 为外部 symlink 不改；`README.md` 无相关描述不改。

## 1. 实现设计（实现前锁定）

### 1.1 共享角色 hook（新增 `frontend-mobile/src/hooks/useSiteRoles.js`）

导出 `useSiteRoles()`（默认导出不需要；命名导出）与 `resetSiteRolesCache()`（测试隔离用，清空模块缓存与在途记录）。

模块级状态：

- `roleCache = { token: null, roles: null }`（token-keyed 缓存；仅当 `roleCache.token === token` 且 `Array.isArray(roleCache.roles)` 时命中）
- `inflight = { token: null, promise: null }`（按 token 去重并发请求；不同 token 不复用）

`useSiteRoles()` 行为（按 hook 内实际实现落地，以下为契约）：

1. `useState(() => cachedRolesFor(getToken()))`：初始值只取**当前 token 命中**的缓存角色；`getToken()` 无 token 时为 `null`。
2. `refresh()`（`useCallback`，稳定引用）：
   - `const token = getToken()`；
   - 若 `!token`：清空 `roleCache` 与 `inflight`，`setRoles(null)`（游客/登出不得沿用上一账号角色）；
   - 若存在当前 token 的缓存角色：立即 `setRoles(cached)`；若之前渲染的是其他 token（通过 ref 比较）且未命中缓存，先 `setRoles(null)` 避免向新账号展示旧账号角色；
   - 复用同 token 的 `inflight.promise`，否则发起 `apiFetch(`${env.apiBaseUrl}/site-members/me`)` → `r.json()` → 仅 `res?.code === 20000` 时取 `Array.isArray(res.data?.roles) ? res.data.roles : []`，否则结果为 `null`（失败不伪造纯维修师角色、不清空已有缓存）；请求完成时清理对应 token 的 in-flight 记录；
   - `await` 后必须做 stale 校验：`if (getToken() !== token) return`（token 已变/被清除 → 丢弃旧 token 响应，不得覆盖新账号角色或写缓存）；`next === null` 丢弃；
   - 通过校验后写 `roleCache = { token, roles: next }`；仅当组件仍 mounted 且本次调用序号最新时 `setRoles(next)`。
3. 生命周期接线（唯一 owner）：
   - mount 时 `refresh()`（`useEffect`）；
   - `eventBus.on('loginSuccess', onLogin)`，cleanup `eventBus.off('loginSuccess', onLogin)`，`onLogin` 调用 `refresh()`；
   - `useDidShow(() => { refresh() })`（从 `../platform` 导入；weapp 为 `Taro.useDidShow`，覆盖 `switchTab` 常驻 tab 复显；H5 为浏览器 `useDidShow`，覆盖首次挂载/`pageshow(persisted)`/`visibilitychange(visible)`）。
   - 组件卸载后不得 `setState`（mounted ref 或请求序号守卫）。

### 1.2 两端 BottomNav 接入（`frontend-mobile/src/components-weapp/BottomNav.jsx`、`frontend-mobile/src/components/BottomNav.jsx`）

- 移除两文件内的 `useEffect`/`useState`、`apiFetch`/`getToken` 导入与 mount-only `/site-members/me` 请求；改为 `import { useSiteRoles } from '../hooks/useSiteRoles'`。
- `const roles = useSiteRoles()`；保留 `const isPureTech = roles ? isPureTechnician(roles) : false`（或等价的空安全判定，不得对 `null` 调用 `isPureTechnician`）。
- tabs 构造、`active`/`badges`/`tenant`/`navigate` 语义、图标/样式/安全区 padding、点击跳转全部不变；**不新增原生 HTML 标签**、不新增 weapp 样式禁区类。
- 覆盖范围：所有消费 `BottomNav` 的页面（weapp `Home`/`Profile`/`MyRepairs`/`Mall`/`TechList`/`StaffOrders` 与 H5 对应页）自动获得刷新能力，无需逐页改。

### 1.3 测试桩补全（`frontend-mobile/scripts/page-smoke/taro-stub.js`）

- 为 `Taro` stub 增加最小可用的 `eventCenter: { on(event, handler), off(event, handler), trigger(event, ...args) }`（内存 handler 集合；`off` 同引用移除；`trigger` 遍历副本调用）。
- 目的：weapp 平台 `eventBus`（`platform/index.weapp.js:273-277`）在 jsdom 下可用，使既有 `safe-area-3700.test.jsx`（spread `index.weapp` 渲染 BottomNav/Home/Profile）及新 hook 的 `eventBus.on('loginSuccess', ...)` 不因缺桩抛错；不改变现有测试断言。

### 1.4 状态推演与 fixture → 期望值（Plan Preflight）

| fixture（token / roles 响应 / 缓存） | 触发 | 期望底条（weapp 与 H5 同口径） |
|---|---|---|
| 无 token（localStorage/sessionStorage 清除），无缓存 | 首次 render（不触发任何角色请求） | 4 项：首页、商城、维修、我的（游客/顾客默认可见商城） |
| 纯维修师 token + `roles=['repair_technician']` | mount（weapp `Home` 集成与 `active=home/service/profile`） | 3 项：首页、维修、我的；无「商城」 |
| 无 token 先 render（4 项） | 写入纯维修师 token + `eventBus.emit('loginSuccess')` | 请求 `/site-members/me` 后 → 3 项；无「商城」 |
| 无 token 先 render（4 项） | 写入纯维修师 token + 平台 `useDidShow`（`pageshow(persisted=true)`） | 请求后 → 3 项；无「商城」 |
| 员工兼师傅 token + `roles=['site_member','repair_technician']` | mount | 4 项（含「商城」），不得误隐藏 |
| 顾客 token + `roles=[]` | mount | 4 项（含「商城」） |
| token A 顾客请求在途（挂起）→ 写 token B 纯维修师并 `loginSuccess`→ B 返回 `['repair_technician']`→ 再 resolve A 返回 `[]` | mount + loginSuccess + 延迟响应 | 先变 3 项；A 迟到响应被丢弃，仍为 3 项（无「商城」） |
| 纯维修师 token 已渲染 3 项 | 清除 token + 平台 `useDidShow`（`pageshow(persisted=true)`） | 角色清空 → 4 项（含「商城」） |

### 1.5 新增回归测试（`frontend-mobile/scripts/page-smoke/bottom-nav-roles-3722.test.jsx`）

使用 vitest + jsdom + `@testing-library/react` 真实 `render(` / `fireEvent` / `act` / `waitFor` / `screen`；`process.stdout.write` 输出合同 token；`beforeEach`/`afterEach` 清理 DOM、localStorage/sessionStorage、还原 `globalThis.fetch`、`vi.restoreAllMocks()`、调用 `resetSiteRolesCache()`。默认平台解析 `src/platform/index.js`（浏览器实现，具备 `useDidShow`/`eventBus`）；每个用例使用唯一 token 并 reset 缓存。

测试公共桩：`globalThis.fetch` 按 `Authorization: Bearer <token>` 映射返回 `/site-members/me` 的 `{ code: 20000, data: { roles } }`；其他路径（渲染 weapp `Home` 时）返回 `{ code: 20000, data: { list: [], total: 0 } }`；含可挂起 deferred 响应以测试竞态。事件触发：`act(() => window.dispatchEvent(new Event('loginSuccess')))`；`pageshow` 事件用 `Object.defineProperty(ev, 'persisted', { value: true })` 后 `window.dispatchEvent(ev)`。

- **describe `#3722 weapp BottomNav role refresh`**：
  1. 纯维修师 token 渲染真实 `pages-weapp/Home`（集成）与 `components-weapp/BottomNav`（`active="home" | "service" | "profile"` 三个页面态）：等待「首页」「维修」「我的」可见、`screen.queryByText('商城')` 为 null → 输出 `WEAPP_TECH_HOME_LABELS=3`、`WEAPP_TECH_HOME_MALL=0`（统计底栏内「商城」数量 0）、`WEAPP_TECH_ACTIVE_PAGES_OK=1`。
  2. 无 token 渲染 `BottomNav`（`active="home"`）→ 等待「商城」可见 → 输出 `WEAPP_GUEST_MALL=1`。
  3. 无 token 渲染 → 写入纯维修师 token + 触发 `loginSuccess` → 等待「商城」消失且 3 项可见 → 输出 `WEAPP_REFRESH_ON_LOGIN=1`。
  4. 无 token 渲染 → 写入纯维修师 token + 触发 `pageshow(persisted=true)`（平台 `useDidShow`）→ 等待「商城」消失 → 输出 `WEAPP_REFRESH_ON_SHOW=1`。
  5. 纯维修师 token 渲染（3 项）→ 删除 localStorage `token`/`token_expiry` 与 session token + 触发 `pageshow(persisted=true)` → 等待「商城」恢复为 4 项 → 输出 `WEAPP_LOGOUT_RESET=1`。
  6. 员工兼师傅 token（roles `['site_member','repair_technician']`）render → 等待「商城」可见（4 项）→ `WEAPP_STAFF_MALL=1`；顾客 token（roles `[]`）render → 等待「商城」可见 → `WEAPP_CUSTOMER_MALL=1`。
  7. 慢响应竞态：token A 顾客请求挂起（等待 fetch 已发出）→ 写 token B 纯维修师 + `loginSuccess` → 等待 B 返回并隐藏「商城」→ resolve A 返回顾客 `roles:[]` → 微任务/等待后断言仍无「商城」→ 输出 `WEAPP_STALE_RESPONSE_DROPPED=1`。
- **describe `#3722 H5 BottomNav role refresh`**：用 `components/BottomNav`（传 `navigate={vi.fn()}`）重复同等 1–7 场景，输出 H5 前缀 token：`H5_TECH_HOME_LABELS=3`、`H5_TECH_HOME_MALL=0`、`H5_TECH_ACTIVE_PAGES_OK=1`、`H5_GUEST_MALL=1`、`H5_REFRESH_ON_LOGIN=1`、`H5_REFRESH_ON_SHOW=1`、`H5_LOGOUT_RESET=1`、`H5_STAFF_MALL=1`、`H5_CUSTOMER_MALL=1`、`H5_STALE_RESPONSE_DROPPED=1`。
- 负例可证伪：旧实现（mount-only `useEffect` + `if (!getToken()) return`）在场景 3/4/5/7 中底条保持 4 项（商城仍在）或保留旧角色 → 断言必红；场景 6 若是错误地在 `roles=null`/员工/顾客时隐藏商城 → 断言必红。

### 1.6 证据 runner（新增 `scripts/verify-3722.sh`）

结构复用 `scripts/verify-3679.sh` / `scripts/verify-lib.sh`/`scripts/contract-tokens.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3722`；末尾 `verify_lib_finish 3722`；`verify_lib_dirty` 排除 `docs/evidence/3722` 与 `tmp`；支持 `r1` / `r2` / `r3` / `all`；重命令（vitest/eslint/build）经 `heavy-run.sh --scope host` 单条持锁；Node 22 探测缺失/依赖缺失 exit 2 不得 PASS；不运行全量 `npm run smoke`/后端测试。

- `r1`：`frontend-mobile` 下 Node 22 运行 `./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/bottom-nav-roles-3722.test.jsx -t '#3722 weapp'`；从日志提取 token 并 emit：`WEAPP_TECH_HOME_LABELS=3`、`WEAPP_TECH_HOME_MALL=0`、`WEAPP_TECH_ACTIVE_PAGES_OK=1`、`WEAPP_GUEST_MALL=1`、`WEAPP_REFRESH_ON_LOGIN=1`、`WEAPP_REFRESH_ON_SHOW=1`、`WEAPP_LOGOUT_RESET=1`、`WEAPP_STALE_RESPONSE_DROPPED=1`、`WEAPP_STAFF_MALL=1`、`WEAPP_CUSTOMER_MALL=1`；根据 vitest rc 输出 `WEAPP_ROLES_TEST_EXIT`（0/1 期望 0）；写 `docs/evidence/3722/R1-weapp-bottom-nav-roles.txt`。
- `r2`：Node 22 运行新测试 `-t '#3722 H5'`；提取/emit H5 前缀同构 token（`H5_TECH_HOME_LABELS=3`、`H5_TECH_HOME_MALL=0`、`H5_TECH_ACTIVE_PAGES_OK=1`、`H5_GUEST_MALL=1`、`H5_REFRESH_ON_LOGIN=1`、`H5_REFRESH_ON_SHOW=1`、`H5_LOGOUT_RESET=1`、`H5_STALE_RESPONSE_DROPPED=1`、`H5_STAFF_MALL=1`、`H5_CUSTOMER_MALL=1`、`H5_ROLES_TEST_EXIT=0`）；写 `docs/evidence/3722/R2-h5-bottom-nav-roles.txt`。
- `r3`：
  - ESLint `--no-ignore -f json -o <json>` 检查 `src/hooks/useSiteRoles.js`、`src/components-weapp/BottomNav.jsx`、`src/components/BottomNav.jsx`、`scripts/page-smoke/bottom-nav-roles-3722.test.jsx`、`scripts/page-smoke/taro-stub.js`（统计 `no-undef`）；输出 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`。
  - 定向 vitest 回归：新测试文件 + `scripts/page-smoke/safe-area-3700.test.jsx`、`scripts/page-smoke/cart-profile-scroll-3373.test.jsx`、`scripts/page-smoke/weapp-profile-badge-3087.test.jsx`、`scripts/page-smoke/identity-browse-3004.test.jsx`；输出 `MOBILE_REGRESSION_EXIT=0`。
  - `rm -rf dist-h5 dist-weapp` 后 fresh 运行 `npm run build:h5` 与 `npm run build:weapp`；输出 `MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`。
  - wxml 原生 HTML 探针：`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l` 期望 0 → `WEAPP_RAW_HTML_COUNT=0`。
  - 静态接线断言（`STATIC_HOOK_WIRED=1`）：`src/hooks/useSiteRoles.js` 存在且含 `useSiteRoles`、`useDidShow`、`loginSuccess`、`getToken() !== token`、`resetSiteRolesCache`；两端 `BottomNav` 均含 `useSiteRoles` 且不再含 `site-members/me` 请求/`apiFetch` 导入；`docs/cases/h5-weapp-differences.md` 未需新增（可选核对）；均满足置 1。
  - 基线红样静态断言（`STATIC_BASELINE_OLD_SHAPE=1`）：`BASE=$(git merge-base HEAD origin/develop 2>/dev/null || git merge-base HEAD origin/main)`；`git show "$BASE:frontend-mobile/src/components-weapp/BottomNav.jsx"` 与 `.../components/BottomNav.jsx` 均含 `site-members/me` 与 mount `useEffect`、且不含 `useSiteRoles`；`git cat-file -e "$BASE:frontend-mobile/src/hooks/useSiteRoles.js"` 不存在；满足置 1。
  - 文档静态契约断言：`docs/spec/ui/ui.md` 含 `#3722`、`useSiteRoles`、`useDidShow`、`loginSuccess`、`隐藏「商城」` → `DOC_UI_ROLE_REFRESH=1`；`docs/cases/navigation.md` 含 `useSiteRoles`、`useDidShow`、`loginSuccess`、`商城` 且不再含 `挂载时一次` → `DOC_NAV_ROLE_REFRESH=1`；全部通过 `DOCS_CHECK_EXIT=0`。
  - 写 `docs/evidence/3722/R3-regression-build-docs.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3722/plan.md`（与本计划评论一致）、`docs/evidence/3722/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`）与 `docs/evidence/3722/pre-ready-3722.json`。

## 被翻转的既有断言

- 无既有自动化断言语义翻转：既有 page-smoke 测试（含 `safe-area-3700`、`cart-profile-scroll-3373`、`weapp-profile-badge-3087` 等）仅因 `BottomNav` 角色来源统一为 hook 而继续通过（默认 token + roles `[]` 仍显示 4 项）；不修改既有测试断言/期望，仅补全 `taro-stub.js` 的 `eventCenter` 缺失并以新测试文件覆盖新行为。
- 文档口径翻转：`docs/cases/navigation.md`「挂载时一次拉取」旧契约 → `useSiteRoles` 生命周期刷新（R3 `DOC_NAV_ROLE_REFRESH=1` 同时断言旧短语消失）；「租赁」tab 文案 → 「商城」（对齐 `docs/spec/ui/ui.md` / #2175 现状）。

## 角色 × 页面底条沙盘（前端可达性）

| 角色 | 首页 `/` | 维修 `/my-repairs` 或 `/tech-list` | 我的 `/profile` | 可见控件/完成操作 |
|---|---|---|---|---|
| 纯维修师（`repair_technician` 且无 `site_admin`/`site_member`） | 3 项：首页/维修/我的（无商城） | 同左（active=service） | 同左（active=profile） | 既有 Taro `View`/`Text` 控件，点击「首页/维修/我的」仍走 `switchTab`/`navigateTo`/`navigate`；无新增原生 HTML |
| 网点员工 / 员工兼师傅 | 4 项：首页/商城/维修/我的 | 4 项 | 4 项 | 同左；商城可见可点 |
| 顾客 | 4 项 | 4 项（维修 → `/tech-list`） | 4 项 | 同左；商城可见可点 |
| 游客/未登录 | 4 项 | 4 项（维修 → `/tech-list`） | 4 项 | 同左；登录/切号后由 `loginSuccess`/`useDidShow` 刷新为新角色 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 weapp 底条角色刷新与显隐（真实 `render(` + `fireEvent`/`act`）：纯维修师首页/维修/我的均 3 项无商城；游客/顾客/员工兼师傅含商城；未登录 mount 后 `loginSuccess`/`useDidShow` 复显刷新；登出清 token 复位；慢响应旧 token 丢弃 | `frontend-mobile/src/hooks/useSiteRoles.js`、`frontend-mobile/src/components-weapp/BottomNav.jsx`、`frontend-mobile/scripts/page-smoke/bottom-nav-roles-3722.test.jsx`、`frontend-mobile/scripts/page-smoke/taro-stub.js` | `bash scripts/verify-3722.sh r1`（vitest jsdom 真实 `render(` `pages-weapp/Home` + `components-weapp/BottomNav`，`fireEvent`/`act`/`screen`/`waitFor`） | 纯维修师 token/roles `['repair_technician']`（active=home/service/profile）；无 token 游客；无 token→写 token+`loginSuccess`/`pageshow(persisted)`；纯维修师→删 token+`pageshow`；员工兼师傅 roles `['site_member','repair_technician']`；顾客 roles `[]`；token A 挂起响应→切 token B→A 迟到返回 `[]` | weapp 共享 `.jsx`（jsdom render shim；真实 `items` 标签断） | 纯维修师底栏标签恰为 首页/维修/我的（3 项）且无「商城」；游客/顾客/员工兼师傅 4 项含「商城」；loginSuccess 与 pageshow 后由 4 项变 3 项；删 token 后恢复 4 项；迟到旧 token 响应后仍 3 项无商城；vitest exit 0，全部 token 为期望值 | `bash scripts/verify-3722.sh r1` → `docs/evidence/3722/R1-weapp-bottom-nav-roles.txt` |
| R2 H5 底条角色刷新与显隐（真实 `render(` + `fireEvent`/`act`）：与 weapp 同口径覆盖纯维修师/游客/员工兼师傅/顾客、loginSuccess/pageshow 刷新、登出复位、慢响应丢弃 | `frontend-mobile/src/hooks/useSiteRoles.js`、`frontend-mobile/src/components/BottomNav.jsx`、`frontend-mobile/scripts/page-smoke/bottom-nav-roles-3722.test.jsx` | `bash scripts/verify-3722.sh r2`（vitest jsdom 真实 `render(` `components/BottomNav`，`fireEvent`/`act`/`screen`/`waitFor`） | 与 R1 同构：纯维修师 token（active=home/service/profile）；无 token 游客；guest→token+`loginSuccess`/`pageshow(persisted)`；纯维修师→删 token+`pageshow`；员工兼师傅/顾客 roles；token A 挂起→token B→A 迟到 | mobile H5（jsdom render shim；真实 `items` 标签断） | 纯维修师底栏恰为 首页/维修/我的 且无「商城」；游客/顾客/员工兼师傅 4 项含「商城」；刷新/登出/慢响应后结果同 R1；vitest exit 0，全部 H5 token 为期望值 | `bash scripts/verify-3722.sh r2` → `docs/evidence/3722/R2-h5-bottom-nav-roles.txt` |
| R3 回归与双端构建 + 静态接线/基线红样 + 文档契约（Owner 豁免 UI static exemption，见 D6） | `frontend-mobile/src/hooks/useSiteRoles.js`、`frontend-mobile/src/components-weapp/BottomNav.jsx`、`frontend-mobile/src/components/BottomNav.jsx`、`frontend-mobile/scripts/page-smoke/bottom-nav-roles-3722.test.jsx`、`frontend-mobile/scripts/page-smoke/taro-stub.js`、`scripts/verify-3722.sh`、`docs/spec/ui/ui.md`、`docs/cases/navigation.md` | `bash scripts/verify-3722.sh r3`（Node 22 ESLint JSON + 定向 vitest 回归 + fresh `npm run build:h5`/`npm run build:weapp` + wxml 探针 + grep/git show 静态断言） | fix commit 后干净工作树；Node 22；基线 `git merge-base HEAD origin/develop`；真实文件与文档 | mobile H5 + weapp 构建产物与源码/文档（静态） | ESLint exit 0 且 `no-undef=0`；定向 vitest 回归 exit 0；双端 fresh 构建 exit 0；wxml 原生 HTML 标签计数 0；hook 接线符合契约且基线为旧 mount-only 形态；ui.md/navigation.md 已同步角色刷新与商城契约；全部 token 为期望值 | `bash scripts/verify-3722.sh r3` → `docs/evidence/3722/R3-regression-build-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `act` + `screen` + `waitFor` 验证 weapp `Home`/`BottomNav` 角色刷新、显隐、登出复位、竞态负例 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `act` + `screen` + `waitFor` 验证 H5 `BottomNav` 同口径行为 |
| R3 | command+static | ESLint + 定向 vitest 回归（含 `render(` 回归）+ fresh H5/weapp 构建 + wxml 探针 + 源码/基线/文档静态结构断言（Owner 豁免 UI static exemption，见 D6） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | token 映射：pureTech token → roles `['repair_technician']`；staffTech token → `['site_member','repair_technician']`；customer token → `[]`；guest = 清空 localStorage/sessionStorage token；竞态场景 token A 请求挂起、token B pureTech 立即返回；事件 `loginSuccess`/`pageshow(persisted=true)` | weapp `pages-weapp/Home` 与 `components-weapp/BottomNav`（active=home/service/profile）；runner `bash scripts/verify-3722.sh r1` | `docs/evidence/3722/R1-weapp-bottom-nav-roles.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`WEAPP_ROLES_TEST_EXIT=0` `WEAPP_TECH_HOME_LABELS=3` `WEAPP_TECH_HOME_MALL=0` `WEAPP_TECH_ACTIVE_PAGES_OK=1` `WEAPP_GUEST_MALL=1` `WEAPP_REFRESH_ON_LOGIN=1` `WEAPP_REFRESH_ON_SHOW=1` `WEAPP_LOGOUT_RESET=1` `WEAPP_STALE_RESPONSE_DROPPED=1` `WEAPP_STAFF_MALL=1` `WEAPP_CUSTOMER_MALL=1`；`WEAPP_TECH_HOME_LABELS` 为底栏标签计数 3；`WEAPP_TECH_HOME_MALL` 为底栏「商城」计数 0 | 旧实现（mount-only 拉取）guest→login/show 后仍 4 项（`WEAPP_REFRESH_ON_LOGIN`/`WEAPP_REFRESH_ON_SHOW` 非 1）；纯维修师仍显示商城（`WEAPP_TECH_HOME_MALL` 非 0 / `WEAPP_TECH_HOME_LABELS` 非 3）；员工兼师傅或顾客被误隐藏商城；A 迟到响应覆盖 B 后商城复现（`WEAPP_STALE_RESPONSE_DROPPED` 非 1）；登出后仍 3 项；vitest 非 0 → 对应 token 反向 |
| R2 | 与 R1 同构的 H5 fixture（pureTech/staffTech/customer 唯一 token，guest 无 token，deferred A/B 竞态，`loginSuccess` 与 `pageshow(persisted=true)`，清 token 复位） | H5 `components/BottomNav`（active=home/service/profile，`navigate=vi.fn()`）；runner `bash scripts/verify-3722.sh r2` | `docs/evidence/3722/R2-h5-bottom-nav-roles.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_ROLES_TEST_EXIT=0` `H5_TECH_HOME_LABELS=3` `H5_TECH_HOME_MALL=0` `H5_TECH_ACTIVE_PAGES_OK=1` `H5_GUEST_MALL=1` `H5_REFRESH_ON_LOGIN=1` `H5_REFRESH_ON_SHOW=1` `H5_LOGOUT_RESET=1` `H5_STALE_RESPONSE_DROPPED=1` `H5_STAFF_MALL=1` `H5_CUSTOMER_MALL=1`；H5 底栏标签计数 3 / 商城计数 0 与 R1 同语义 | 仅改 weapp 未改 H5（H5_* 对应 token 0）；H5 未订阅 `loginSuccess`/`useDidShow` 导致 guest→login/show 仍 4 项；H5 员工/顾客误隐藏商城；旧 token 响应覆盖；登出仍隐藏；vitest 非 0 → 对应 token 反向 |
| R3 | fix commit 后干净工作树；Node 22；变更文件 ESLint 输入；定向回归 5 个测试文件；baseline merge-base `origin/develop` 的旧 BottomNav 源码；文档当前文本 | `bash scripts/verify-3722.sh r3`（ESLint JSON + 定向 vitest `render(` 回归 + fresh `npm run build:h5`/`npm run build:weapp` + wxml grep 探针 + static grep/git show） | `docs/evidence/3722/R3-regression-build-docs.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `STATIC_HOOK_WIRED=1` `STATIC_BASELINE_OLD_SHAPE=1` `DOC_UI_ROLE_REFRESH=1` `DOC_NAV_ROLE_REFRESH=1` `DOCS_CHECK_EXIT=0` | 任一 ESLint/vitest/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>`；任一端 BottomNav 仍手写 `/site-members/me` 或未接 `useSiteRoles`；hook 缺 `useDidShow`/`loginSuccess`/token 不一致丢弃；基线源码不含旧 mount-only 形态（基线红样不成立）；ui.md/navigation.md 缺角色刷新契约或残留「挂载时一次」；以全量 `npm run smoke` 或后端测试为行级命令 → 不允许（由批次 gate 承担） |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3722`；`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 11 个 token；R2 11 个 token；R3 11 个 token）。
- ID set：R1 tokens = `WEAPP_ROLES_TEST_EXIT`、`WEAPP_TECH_HOME_LABELS`、`WEAPP_TECH_HOME_MALL`、`WEAPP_TECH_ACTIVE_PAGES_OK`、`WEAPP_GUEST_MALL`、`WEAPP_REFRESH_ON_LOGIN`、`WEAPP_REFRESH_ON_SHOW`、`WEAPP_LOGOUT_RESET`、`WEAPP_STALE_RESPONSE_DROPPED`、`WEAPP_STAFF_MALL`、`WEAPP_CUSTOMER_MALL`；R2 tokens = `H5_ROLES_TEST_EXIT`、`H5_TECH_HOME_LABELS`、`H5_TECH_HOME_MALL`、`H5_TECH_ACTIVE_PAGES_OK`、`H5_GUEST_MALL`、`H5_REFRESH_ON_LOGIN`、`H5_REFRESH_ON_SHOW`、`H5_LOGOUT_RESET`、`H5_STALE_RESPONSE_DROPPED`、`H5_STAFF_MALL`、`H5_CUSTOMER_MALL`；R3 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`、`STATIC_HOOK_WIRED`、`STATIC_BASELINE_OLD_SHAPE`、`DOC_UI_ROLE_REFRESH`、`DOC_NAV_ROLE_REFRESH`、`DOCS_CHECK_EXIT`。
- language：用户可见中文标签逐字断言「首页」「商城」「维修」「我的」；文档断言使用中文/路径原词（`useSiteRoles` / `useDidShow` / `loginSuccess` / `隐藏「商城」` / `商城` / 不含 `挂载时一次`）。
- derived values：纯维修师底栏标签数 3、商城计数 0；游客/顾客/员工兼师傅底栏含商城计数 1；布尔 token 为 1/0；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`；`STATIC_HOOK_WIRED=1` 且 `STATIC_BASELINE_OLD_SHAPE=1`；文档 token 为 1。
- title/section order：底栏标签顺序保持既有 `首页 → [商城（非纯维修师）] → 维修 → 我的`；纯维修师顺序 `首页 → 维修 → 我的`；`loginSuccess`/`pageshow` 刷新与登出复位断言成对出现；慢响应竞态断言仅出现在 R1/R2 各自 render 行。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3722` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3722.sh r1` | `docs/evidence/3722/R1-weapp-bottom-nav-roles.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_ROLES_TEST_EXIT=0` `WEAPP_TECH_HOME_LABELS=3` `WEAPP_TECH_HOME_MALL=0` `WEAPP_TECH_ACTIVE_PAGES_OK=1` `WEAPP_GUEST_MALL=1` `WEAPP_REFRESH_ON_LOGIN=1` `WEAPP_REFRESH_ON_SHOW=1` `WEAPP_LOGOUT_RESET=1` `WEAPP_STALE_RESPONSE_DROPPED=1` `WEAPP_STAFF_MALL=1` `WEAPP_CUSTOMER_MALL=1` | 同左 | guest→login/show 后仍 4 项；纯维修师仍含商城或标签非 3；员工兼师傅/顾客被误隐藏商城；旧 token 迟到响应覆盖新账号；登出后仍隐藏商城；vitest 非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3722.sh r2` | `docs/evidence/3722/R2-h5-bottom-nav-roles.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_ROLES_TEST_EXIT=0` `H5_TECH_HOME_LABELS=3` `H5_TECH_HOME_MALL=0` `H5_TECH_ACTIVE_PAGES_OK=1` `H5_GUEST_MALL=1` `H5_REFRESH_ON_LOGIN=1` `H5_REFRESH_ON_SHOW=1` `H5_LOGOUT_RESET=1` `H5_STALE_RESPONSE_DROPPED=1` `H5_STAFF_MALL=1` `H5_CUSTOMER_MALL=1` | 同左 | 只修 weapp 未修 H5（H5 token 0）；H5 未按 `loginSuccess`/`useDidShow` 刷新仍 4 项；员工/顾客被误隐藏商城；旧 token 响应覆盖；登出后未复位；vitest 非 0 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3722.sh r3` | `docs/evidence/3722/R3-regression-build-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `STATIC_HOOK_WIRED=1` `STATIC_BASELINE_OLD_SHAPE=1` `DOC_UI_ROLE_REFRESH=1` `DOC_NAV_ROLE_REFRESH=1` `DOCS_CHECK_EXIT=0` | 同左 | 任一 ESLint/vitest/构建非 0；`no-undef>0`；weapp 产物含原生 HTML 交互/媒体标签；BottomNav 未接共享 hook/仍含 `apiFetch`；hook 缺 `useDidShow`/`loginSuccess`/token 比对；基线旧形态缺失；ui.md/navigation.md 未同步（含旧「挂载时一次」）；以全量 `npm run smoke`/后端测试为行级命令 → 不允许（由批次 gate 承担） | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3722/R1-weapp-bottom-nav-roles.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3722/R2-h5-bottom-nav-roles.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3722/R3-regression-build-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 纯维修师登录后点底条「首页」显示 4 项含商城，点「我的」/「维修」显示 3 项 | 首页 tab 页在未登录/登录前已 mount 并保留实例；登录后 `switchTab` 回首页不重新 mount | `components-weapp/BottomNav.jsx` mount 的 `useEffect` 开头 `if (!getToken()) return` 且无 `useDidShow`/`loginSuccess` 刷新 → `roles` 永远 `null` → `isPureTech=false` 显示商城 | 既有 page-smoke 无 BottomNav 角色生命周期 render 测试；`safe-area-3700` 只测 padding/点击；构建通过/文案存在不能发现 | H5 `components/BottomNav.jsx`；所有消费 BottomNav 的 tab/页面（Home/Profile/MyRepairs/Mall/TechList/StaffOrders） | 新增共享 `useSiteRoles`：mount + platform `useDidShow` + `loginSuccess` 刷新；两端 BottomNav 只消费 hook | R1/R2 `WEAPP_REFRESH_ON_LOGIN=1`/`WEAPP_REFRESH_ON_SHOW=1` 与 `H5_*` 同口径（旧 mount-only 实现得 0）；R3 `STATIC_BASELINE_OLD_SHAPE=1` 记录旧代码形态 | 组件内禁止 mount-only 角色拉取；共享 hook 统一生命周期；两端 render 测试固化 |
| 切换登录点/切换账号后，常驻 tab 页底条仍用上一账号角色（员工仍/不再显示商城） | AccountSelect/登录成功写新 token 并 `eventBus.emit('loginSuccess')`，但已挂载 BottomNav 无监听 | BottomNav 未订阅 `loginSuccess`，roles state 只初始化 null 且 fetch 一次 | 无「已挂载 guest/旧账号 → 切新账号」render 用例 | H5/weapp BottomNav；登录/切号全路径（AccountSelect 4 处 emit、Login、resolveLogin） | `useSiteRoles` 订阅 `eventBus.on('loginSuccess', refresh)` 并清理；token-keyed cache 防止新 token 命中旧账号角色 | R1/R2 `*.REFRESH_ON_LOGIN=1`；员工/顾客 roles 测试 `*_STAFF_MALL=1`/`*_CUSTOMER_MALL=1` | 共享 hook 唯一 owner；文档记录刷新时机 |
| 页面复显（weapp `switchTab` 返回/H5 bfcache/visibility）后底条不刷新 | weapp tab 页面持久实例只触发 onShow，不 remount；H5 同页/后退可见 | 无 `useDidShow` 调用；`useEffect(..., [])` 只在首次 mount 跑 | 既有测试无 `pageshow(persisted)`/复显触发后角色重取断言 | 所有 tab 页（首页/商城/我的/维修）与 BottomNav | 使用平台 `useDidShow`（weapp `Taro.useDidShow`，H5 `browser.js` pageshow/visibilitychange）触发 refresh | R1/R2 `*_REFRESH_ON_SHOW=1`；R3 `STATIC_HOOK_WIRED=1` 断言 hook 含 `useDidShow` | 复用平台对称 hook（A5/A15），不硬编码 Taro/window |
| 慢响应竞态：旧账号 `/site-members/me` 晚返回，覆盖新账号角色（员工被隐藏商城或反之） | 账号 A 请求在途，切账号 B 触发新请求，A 后返回 | 若只 `setRoles` 不做 token 校验，旧响应会覆盖新状态/缓存 | 无延迟响应竞态测试 | 所有共享角色缓存/异步请求切换点 | refresh await 后校验 `getToken() !== token` 丢弃；token-keyed cache 与 per-token inflight；组件卸载/序号守卫 | R1/R2 `*_STALE_RESPONSE_DROPPED=1`（A 迟到返回 `[]` 后仍无商城）；R3 静态断言 token 校验 | 共享 hook 内建 stale 校验；测试用 deferred 固化 |
| 登出/清除 token 后底条仍沿用上一账号隐藏商城（游客/顾客少一个 tab） | 登录态移除 token 后回首页或复显 | 若缓存/state 不随无 token 清除，roles 仍保留纯维修师 | 无 token 清除 render 断言 | BottomNav 所有角色消费路径；logout 流程（Profile handleLogout reLaunch） | `useSiteRoles` 在 `!token` 时清空 roleCache/inflight 并 `setRoles(null)`；复显/挂载触发 | R1/R2 `*_LOGOUT_RESET=1`；R1/R2 `*_GUEST_MALL=1` | 无 token 必清缓存；R1/R2 覆盖 |
| 顾客/网点员工/员工兼师傅被误隐藏「商城」 | roles 为空/尚在加载或 `site_member`+`repair_technician` | 错误地在 `roles=null` 默认 true 或仅凭 JWT `repair_technician` 隐藏；实际纯维修师需无 site 角色 | 既有测试只覆盖 default roles `[]`（4 项）未覆盖员工兼师傅/加载/切换 | H5/weapp BottomNav 所有角色分支 | 维持 `roles ? isPureTechnician(roles) : false`；只有 `repair_technician` 且无 `site_admin`/`site_member` 才隐藏；roles null/[] 显示商城 | R1/R2 `*_TECH_HOME_MALL=0` 且 `*_STAFF_MALL=1`/`*_CUSTOMER_MALL=1`/`*_GUEST_MALL=1` 同时为真；R3 静态断言未改 `isPureTechnician` | 保留 `utils/role.js` 唯一角色判定；正负 fixture 成对断言 |
| H5 与 weapp BottomNav 各自复制角色拉取逻辑，后续修复只改一端 | 两端独立文件维护相同逻辑 | 历史 #2083 统一组件后仍各自持有 state/effect；本次若不抽共享 hook 会重演漂移 | 无共享源码静态守卫；既有测试按端分散 | `components-weapp/BottomNav.jsx` 与 `components/BottomNav.jsx` | 新建单一 `hooks/useSiteRoles.js`，两端只 import 使用；静态断言两端无 `site-members/me` 请求代码 | R3 `STATIC_HOOK_WIRED=1`（两端含 `useSiteRoles`、无 `apiFetch`/`apiFetch` 路径）+ 两端 R1/R2 同口径 token | 共享 hook 单 owner；静态接线 + 双端 render 回归 |
| 新增 `eventBus.on('loginSuccess', ...)` 导致既有 weapp mock 平台测试因缺 `Taro.eventCenter` 抛错（测试桩盲区） | 既有测试 mock `src/platform` 为 `index.weapp.js` 并渲染 BottomNav/Profile，taro-stub 无 `eventCenter` | stub 缺 `Taro.eventCenter`（此前只有 safe-area R7 临时补丁） | 既有 R1/R2 用默认/浏览器平台；weapp 平台 mock 测试未统一 eventCenter | `taro-stub.js` 与所有 spread `index.weapp` 的 page-smoke 测试 | 在 `taro-stub.js` 增加最小 `eventCenter`（on/off/trigger 内存 handler），不改既有测试断言 | R3 定向回归含 `safe-area-3700.test.jsx`/`weapp-profile-badge-3087.test.jsx` 等 + ESLint/构建；`STATIC_HOOK_WIRED=1` | 测试桩补平台契约；R3 回归锁既有 BottomNav/Profile 测试 |
| 角色刷新改动破坏底栏安全区/图标/点击或 weapp 原生 HTML 约束 | 修改 BottomNav 导入/渲染结构时误删安全区逻辑或加入原生标签 | 编辑越大越易触碰既有 #3700/#2083 语义 | 新增 hook 后若只跑新测试不跑安全区/构建/wxml 探针 | `components-weapp/BottomNav.jsx`、`components/BottomNav.jsx`、`taro-stub.js` | 只替换角色来源为 hook，保留 tabs 构造/样式/padding/点击代码；不新增原生 HTML；R3 回归+构建+wxml 探针 | R3 `MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`、`MOBILE_REGRESSION_EXIT=0` | 最小改动边界；R3 回归 safe-area/scroll/profile 测试 + 双端构建 |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3722 正文与 Owner 2026-12-24 预生产复测（weapp `1.0.143-dev`，账号 `tech1218` 纯维修师：首页 4 项含商城，我的/维修 3 项；#3679 已验证个人中心角色正确）；② 缺陷实现 = `frontend-mobile/src/components-weapp/BottomNav.jsx:14-28` 与 `frontend-mobile/src/components/BottomNav.jsx:14-28`；③ 角色判定/数据源 = `frontend-mobile/src/utils/role.js:19-24`、`backend/main.go:879`（`GET /api/site-members/me`，endpoint check `OK=1 UNKNOWN=0 TOTAL=1`）；④ 常驻 tab/复显机制 = `frontend-mobile/src/app.config.ts:118-140`、`frontend-mobile/src/custom-tab-bar/index.jsx:1-10`、`frontend-mobile/src/pages-weapp/Home.jsx:450,704`、`frontend-mobile/src/pages-weapp/Profile.jsx:8,731`、`frontend-mobile/src/pages/MyRepairs.jsx:9,12,772,774`、`frontend-mobile/src/pages/StaffOrders.jsx:10,11,345,347`、`frontend-mobile/src/pages/TechList.jsx:10,11,175,177`、`frontend-mobile/src/pages/Mall.jsx:7,8,72,73`、`frontend-mobile/src/pages/Home.jsx:21,603`、`frontend-mobile/src/pages/Profile.jsx:11,573`；⑤ 平台抽象 = `frontend-mobile/src/platform/index.weapp.js:15,273-277`、`frontend-mobile/src/platform/browser.js:6-26,203-207`、`frontend-mobile/src/components/PageShell.jsx:9`、`frontend-mobile/src/hooks/useIdentityGuard.js:28-40`；⑥ 登录事件 = `frontend-mobile/src/services/api.js:142-156`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:288,341,388,462`、`frontend-mobile/src/pages-weapp/login/Login.jsx:42,123`、`frontend-mobile/src/pages-weapp/Profile.jsx:202-203`；⑦ 测试框架 = `frontend-mobile/vitest.config.js`（jsdom + `scripts/page-smoke/**/*.test.jsx` + setup 默认 token）、`frontend-mobile/scripts/page-smoke/taro-stub.js`、`frontend-mobile/scripts/page-smoke/mock-platform.js`、`frontend-mobile/scripts/page-smoke/safe-area-3700.test.jsx`（BottomNav/Home/Profile 渲染与 Taro 事件先例）；⑧ 证据框架 = `scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/verify-3679.sh` runner 结构；⑨ 文档真值 = `docs/spec/ui/ui.md:1392-1394`、`docs/cases/navigation.md:42,64,68,84`、`docs/cases/h5-weapp-differences.md:31`（A5/A15）；`README.md` 无相关描述。
- **差异核对（开工即做）**：`git fetch origin --prune`；核对 `git status` 与目标文件（`git log --oneline -5 origin/develop -- frontend-mobile/src/components-weapp/BottomNav.jsx frontend-mobile/src/components/BottomNav.jsx docs/cases/navigation.md docs/spec/ui/ui.md`；本轮 checkout `main` @ `14d0839fb` 包含 `origin/develop` @ `31db6c676`，目标文件与上述行号/结构一致；无关未跟踪 `docs/evidence/3710`、`docs/evidence/3723` 不触碰）；若同区域已被他人改动或基线与行号不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/cases/navigation.md` 旧口径「挂载时一次拉取」且仍写「租赁」tab（本单 R3 修订为 `useSiteRoles` 生命周期与「商城」）；`docs/spec/ui/ui.md` 缺角色刷新生命周期（本单 R3 补充）；`docs/cases/h5-weapp-differences.md` 现有 A5/A15 覆盖机制差异，本单不新增条目；`docs/spec/api/api.md` 无 API 变更不改；`docs/spec/features.md` 无相关条目不改；`docs/spec/permissions.md` 无权限规则变更不改；`docs/topics/iam/iam.md` 为外部 symlink 不改；`docs/topics/wechat/*` 无关不改。
- **Endpoint Table Rule**：本单不新增/不修改 API 路由或请求参数，仅消费既有 `GET /api/site-members/me`（`scripts/api-endpoint-check.sh --extract` 命中；`--check` 实测 `OK=1 UNKNOWN=0 TOTAL=1`）；无 `POST/PUT/DELETE/PATCH` 端点引用。
- **工具预检**：analyze 阶段只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`plan-lint`），未运行 `node`/`npm`/`vitest`/`eslint`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 不执行真实微信原生渲染/真机 `switchTab` 生命周期，R1/R2 用真实 `render(`/`fireEvent`/`act` 验证 hook 与组件 DOM 行为及平台 `pageshow` 触发，R3 用 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针 + 静态接入断言兜底；真实预生产/真机复测（Owner 账号 `tech1218` 首页底条 3 项）属部署/人工侧项，由 accept 阶段人工验收清单承接，不在 `/work` 运行。
- **数据初始化/执行顺序**：先文档（`docs/spec/ui/ui.md` → `docs/cases/navigation.md`）→ 新增 `hooks/useSiteRoles.js` → 补 `taro-stub.js` eventCenter → 改造 weapp/H5 `BottomNav.jsx` 接入 hook → 新增 `bottom-nav-roles-3722.test.jsx` → 新增 `scripts/verify-3722.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3722.sh all` 生成 R1–R3 产物 → 生成 `docs/evidence/3722/plan.md` / `evidence.json` / `pre-ready-3722.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 角色数据源仍为既有 `GET /api/site-members/me`（`roles` = 网点角色 ∪ JWT `fn_roles`），不改后端/API；纯维修师判定保持 `isPureTechnician(roles)`（`repair_technician` 且无 `site_admin`/`site_member`）；`roles=null`/空/错误响应默认显示商城（不得误隐藏） | Architect（依据 Issue 根因定位「角色数据本身正确」与 #1884/#2082/#3679） | 已锁定：R1/R2 `*_TECH_HOME_MALL=0`、`*_STAFF_MALL=1`、`*_CUSTOMER_MALL=1`、`*_GUEST_MALL=1`；R3 静态断言未改 `utils/role.js` 判定 | 无 |
| D2 刷新生命周期唯一 owner = 共享 `hooks/useSiteRoles.js`：mount + 平台 `useDidShow`（weapp `Taro.useDidShow` / H5 `browser.js` pageshow+visibility）+ `eventBus.on('loginSuccess')`；token-keyed 缓存与 per-token inflight；`getToken() !== token` 丢弃迟到响应；无 token 清缓存与角色；两端 BottomNav 删除本地 fetch/useEffect | Architect（依据 Issue 期望 2「复显时重拉、订阅登录变化或使用共享角色缓存」与平台 A5/A15 对称抽象） | 已锁定：R1/R2 `*_REFRESH_ON_LOGIN=1`、`*_REFRESH_ON_SHOW=1`、`*_LOGOUT_RESET=1`、`*_STALE_RESPONSE_DROPPED=1`；R3 `STATIC_HOOK_WIRED=1`、`STATIC_BASELINE_OLD_SHAPE=1` | 无 |
| D3 测试桩 `taro-stub.js` 补 `eventCenter`（on/off/trigger）以支撑 weapp mock 平台下 `eventBus`；不改既有测试期望/断言；新增测试文件真实 render 两端 BottomNav（weapp 另含 Home 集成） | Architect（依据 F7 与既有 `safe-area-3700` 先例） | 已锁定：R3 `MOBILE_REGRESSION_EXIT=0`（含 `safe-area-3700`/`cart-profile-scroll-3373`/`weapp-profile-badge-3087`/`identity-browse-3004`） | 无 |
| D4 Core Update：`docs/spec/ui/ui.md` §底部导航新增角色刷新生命周期（含 `useSiteRoles`/`useDidShow`/`loginSuccess`/`#3722`/`隐藏「商城」`）；`docs/cases/navigation.md` 替换「挂载时一次」旧口径并同步「租赁」→「商城」；`docs/cases/h5-weapp-differences.md` 不新增（A5/A15 已覆盖等价结果）；先文档后代码 | Architect（依据 AGENTS `## Core Documents` 与强制同步要求） | 已锁定：R3 `DOC_UI_ROLE_REFRESH=1`、`DOC_NAV_ROLE_REFRESH=1`、`DOCS_CHECK_EXIT=0` | 无 |
| D5 验证边界与证据：R1/R2 各为真实 `render(` + `fireEvent`/`act` 单行合同命令（vitest `-t` 分端）；R3 为规则+构建+静态/文档（ESLint no-undef=0、定向 vitest 回归、fresh `build:h5`/`build:weapp`、wxml 探针、static 断言）；全量 `npm run smoke`/后端测试由父/批次 gate 承担；真机/预生产复测归 accept 阶段人工验收清单 | Architect（依据 `verification-matrix.md` / #70 验证层级与 `light-heavy.md`） | 已锁定：3 行合同 token 见 Assertions 与 Evidence Contract；Evidence Types 已登记 | 无 |
| D6 静态行豁免与标注权威：R3 含源码/基线/文档静态断言，按 `evidence_type: static` 记录并获 **Owner 豁免（UI static exemption）**（静态结构/文档断言不替代 UI render，R1/R2 已提供真实 render 证据）；本单无既有断言语义翻转（旧 mount-only 行为为 `historical_baseline`，新生命周期为 `target_semantics`，旧既有测试不改） | Architect（依据 `verification-matrix.md` §9.1 与 #3679 模式） | 已锁定：Evidence Types R3 = `command+static`；Decision Lock 含 `Owner 豁免（UI static exemption）`；R1/R2 为 render | 无 |
| D7 标签/检查模块与运行边界：`WARN:CHECK_UNKNOWN_TAG status:todo`/`size:S` 登记为流程/规模标签；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`；被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；重命令经 `heavy-run.sh --scope host` 持锁；Node 22 缺失 exit 2 不得 PASS；analyze 阶段保持 light 只读 | Architect | 已登记；无未知业务模块标签 | 无 |
| D8 工作负载：`Size: M`（3 个产品源文件：新 hook + 两端 BottomNav；测试/桩 2 文件；runner 1；文档 2；3 条证据行；无 migration/API 契约/跨仓依赖） | Architect（依据 `workload-sizing.md` rubric） | 已写入 `### Workload` | 无 |

## Out of Scope

- 不修改任何后端 Handler/Service/Model/数据库表/迁移/路由/响应结构（`backend/**` 无变更）；不新增或修改任何 API 端点/请求参数（仅复用既有 `GET /api/site-members/me`）。
- 不改 `frontend-mobile/src/utils/role.js` 的 `isPureTechnician`/`isStaffRole` 语义与阈值；不改角色数据源合并口径（网点角色 ∪ JWT `fn_roles`）。
- 不改 `BottomNav` 的 tabs 顺序/图标/配色/安全区 padding/徽标/点击跳转语义；不改其他消费 `GET /api/site-members/me` 的页面（`pages-weapp/Profile.jsx`、`pages/Profile.jsx`、`pages/RepairWorkflow.jsx`、`pages/RepairRequestDetail.jsx`、`pages/RepairScan.jsx`、`pages/ReceivingRepairScan.jsx` 等各自已有生命周期，不纳入本单）。
- 不新增原生 HTML 交互/媒体标签、不改 weapp 样式禁区、不新增 Taro 页面/路由/薄壳。
- 不改既有 page-smoke 测试断言/期望文件（仅补 `taro-stub.js` 的 `eventCenter` 平台桩；新增测试文件独立）；不运行全量 `npm run smoke` 或后端 `go test ./...` 作为行级证据（全量回归由批次 gate 承担）。
- 不在 `/work` 执行预生产/生产部署、真机复测或人工验收（Owner 账号 `tech1218` 预生产 weapp 首页底条 3 项复测由 accept 阶段人工验收清单承接）。
- 不改 `docs/cases/h5-weapp-differences.md`（A5/A15 已覆盖机制差异且两端结果等价，无新增可接受差异）；不改 `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`README.md`。

### Workload

- Size: M
- Basis: 3 个产品源文件（新增共享 `hooks/useSiteRoles.js` + weapp/H5 `BottomNav.jsx` 接入）+ 测试与桩 2 文件（新 page-smoke + `taro-stub.js` eventCenter）+ 1 个证据 runner（3 行合同）+ 2 份文档 Core Update + 3 个证据产物 + plan/evidence/pre-ready 文件；无 migration/API 契约变更/跨仓依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/hooks/useSiteRoles.js`
- `frontend-mobile/src/components-weapp/BottomNav.jsx`
- `frontend-mobile/src/components/BottomNav.jsx`
- `frontend-mobile/scripts/page-smoke/bottom-nav-roles-3722.test.jsx`
- `frontend-mobile/scripts/page-smoke/taro-stub.js`
- `scripts/verify-3722.sh`

文档（Core Update）：

- `docs/spec/ui/ui.md`
- `docs/cases/navigation.md`

证据产物：

- `docs/evidence/3722/plan.md`
- `docs/evidence/3722/R1-weapp-bottom-nav-roles.txt`
- `docs/evidence/3722/R2-h5-bottom-nav-roles.txt`
- `docs/evidence/3722/R3-regression-build-docs.txt`
- `docs/evidence/3722/evidence.json`
- `docs/evidence/3722/pre-ready-3722.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

