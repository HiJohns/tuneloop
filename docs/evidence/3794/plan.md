## Accepted Plan (Rev 1)

Issue: #3794 — [Follow-up of #3762] [Enhancement][H5/weapp] 乐器管理“新建乐器”按钮应固定在屏幕右下角或顶栏
Checks-Index: v1
Tags: enhancement, code:js, ui, scope:mobile

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,code:js,ui,scope:mobile" --files "frontend-mobile/src/pages/StaffInstruments.jsx,frontend-mobile/scripts/page-smoke/staff-instruments-fab-3794.test.jsx,scripts/verify-3794.sh,docs/evidence/3794/plan.md,docs/evidence/3794/R1-staff-instruments-fab.txt,docs/evidence/3794/R2-regression-build.txt,docs/evidence/3794/evidence.json,docs/evidence/3794/pre-ready-3794.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG scope:mobile`（Issue 标签/范围标签，不是 checks 模块，登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤并记录：`frontend-ui-interaction-check` / `render-smoke-check` 由 R1 真实 `render(` + `fireEvent` + `screen` + `waitFor` 承担；`i18n-scan` 不新增文案；`presentation-contract` 无 section/locale/export 体系变更；`api-path-check` / `contract-check` 本单不新增/不修改 API 路径、请求/响应结构与后端文件；`frontend-diag` 本单为静态布局/样式缺陷而非运行时错误诊断；`diag-feasibility` 已核对：本单不新增 `console.*` 诊断日志，不适用 WebView console 丢失问题（仅保留既有 `console.error` 错误处理）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `vitest` / `eslint` / `make` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期完成记录（含 #3762 员工乐器管理搜索/触底追加/媒体预览上线上下文），无与 #3794 冲突的既有结论。

`[Core Update Required]`：无。已只读核对核心文档 `docs/spec/ui/ui.md`（仅列出 `StaffInstruments` 路由与 #3571 角色边界，无新建按钮定位口径）与 `docs/cases/instrument.md`（PC 端新建入口口径），本单不与其冲突，不修改核心文档。

## 0. 现状核对（只读，baseline `origin/develop` @ `75a0761a5`）

| # | 事实（可复现） | 位置（baseline） | 判定 |
|---|---|---|---|
| F1 | `StaffInstruments.jsx` 的「新建乐器」悬浮按钮外层仅用 Tailwind 类 `fixed bottom-6 right-6` 定位，内层 `Button` 也仅用工具类设尺寸/圆角/背景；仅内联了 `zIndex: 20`，无安全区补偿、无显式 `position`/`right`/`bottom` 内联定位 | `frontend-mobile/src/pages/StaffInstruments.jsx:359-374` | H5/weapp 定位完全依赖构建期工具类 CSS；缺少跨端可靠的内联 fixed + 安全区偏移，且 z-index 仅 20 |
| F2 | 页面根为 `height: 100vh` flex 纵向布局（`data-testid="staff-instruments-root"`）；标题/筛选/搜索固定在滚动区外；列表在 `ScrollView` 内（`flex:'1 1 0%'`、`minHeight:0`、`overflowY:auto`、`WebkitOverflowScrolling: touch`）；FAB 位于 `ScrollView` 之后、根节点内（滚动区外） | `frontend-mobile/src/pages/StaffInstruments.jsx:211-214,237,295-357,359` | 布局骨架正确，FAB 必须保持在滚动区外（负例断言）；滚动 / #3762 契约不得破坏 |
| F3 | `Layout root` 的滚动内容底部内边距为固定 `padding: '12px 16px 96px'`，未叠加底部安全区；当底部安全区存在（如经典三键导航 48px）且 FAB 底部抬高时，最后一行可能被 FAB 遮挡 | `frontend-mobile/src/pages/StaffInstruments.jsx:304` | 需与 FAB bottom 同步使用安全区 helper：`paddingBottom: safeBottomPadding(96)` |
| F4 | 共享安全区 helper 已存在：`safeBottomPadding(basePx)` 返回 `calc(<base>px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))`；weapp `PageShell` 下发 `--safe-area-bottom`（`getSafeAreaBottomInset()`），H5 回退 `env(safe-area-inset-bottom)` | `frontend-mobile/src/utils/safeArea.js:39-43`；`frontend-mobile/src/components/PageShell.jsx:8-14`；`frontend-mobile/src/platform/browser.js:46-47`；`frontend-mobile/src/platform/index.weapp.js:363-366` | 唯一安全区口径；本单复用 `safeBottomPadding`，禁止硬编码机型像素 |
| F5 | `.safe-area-pb` 类只定义在 `src/index.css` / `src/app.css`（`app.css` 在 `app.tsx` 中位于 `#ifdef H5` 内）；weapp 构建产物 `dist-weapp/app.wxss` 不含该规则 | `frontend-mobile/src/index.css:31-37`；`frontend-mobile/src/app.css:14-19`；`frontend-mobile/src/app.tsx:11-15` | 本单必须用内联 `safeBottomPadding()` 而非 `.safe-area-pb` 类，保证 weapp 生效 |
| F6 | 仓库跨端固定元素已知良好模式为内联 `style={{ position:'fixed', bottom: <int + safeBottom>, right: 16, zIndex: ... }}`（weapp `Home.jsx` 购物车、`Detail.jsx` 购物车；H5 `TechDetail`/`ContentPage`/`Invoice` 底栏用内联 fixed） | `frontend-mobile/src/pages-weapp/Home.jsx:695`；`frontend-mobile/src/pages-weapp/Detail.jsx:441`；`frontend-mobile/src/pages/TechDetail.jsx:108`；`frontend-mobile/src/pages/ContentPage.jsx:151`；`frontend-mobile/src/pages/Invoice.jsx:104` | 统一改为显式内联 fixed 定位 + 安全区，停止依赖 Tailwind `fixed`/`bottom-6`/`right-6` 做悬浮关键定位 |
| F7 | 权限门控从 `storage` 同步读取 `permission_mapping['instrument:create']` 位与 `user_cus_perm`：`bit !== undefined && (cusPerm & (1 << bit)) !== 0`；点击跳转 H5 `/staff/instrument/new`、weapp `/pages-weapp/staff-instrument-form/index` | `frontend-mobile/src/pages/StaffInstruments.jsx:360-372` | 门控与跳转语义必须原样保留（无权限不渲染、两端路由不变） |
| F8 | 既有测试基线：`staff-instruments-search-scroll-3762.test.jsx` 断言根 `100vh` flex column / ScrollView `flexBasis 0%` / `minHeight 0` / `overflowY auto` / 搜索 / 触底追加；`staff-instrument-role-3571.test.jsx` 断言管理角色「丢失 / 恢复」入口与非管理隐藏；`vitest.config.js` 配置 `css: false`（jsdom 不加载 Tailwind CSS） | `frontend-mobile/scripts/page-smoke/staff-instruments-search-scroll-3762.test.jsx:350-530`；`frontend-mobile/scripts/page-smoke/staff-instrument-role-3571.test.jsx:211-239`；`frontend-mobile/vitest.config.js` | 新 FAB 样式必须内联才能被 jsdom 确定性断言；不得破坏 #3762 滚动契约与 #3571 角色断言 |

### Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 验收建议 | 具体处置步骤 |
|---|---|
| H5 与 weapp 均固定屏幕右下角，安全区 padding，不随列表滚动 | 采用方案 1（优先固定悬浮）：FAB 外层改为显式内联 `position:'fixed', right:'16px', bottom: safeBottomPadding(16), zIndex: 40`；不依赖 `fixed bottom-6 right-6` 工具类；保持根节点内、`ScrollView` 外、DOM 顺序在 `ScrollView` 之后（D1） |
| 保留 `instrument:create` 权限门控（无权限不显示） | 门控判定逻辑保持逐字等价（`mapping['instrument:create']` bit + `user_cus_perm`）；无权限时不渲染 FAB 容器（测试负例断言 `queryByTestId('staff-instruments-fab')` 为空）（D1/R1） |
| 点击进入新建页正常 | H5 `navigate('/staff/instrument/new')`、weapp `Taro.navigateTo({ url: '/pages-weapp/staff-instrument-form/index' })` 保持不变；R1 真实渲染 + 点击断言路由/Taro 调用（D1/R1） |
| 列表 20+/219 条时无需滚动即可看到并可点击新建 | FAB 固定视口（fixed）且渲染不依赖列表长度/分页状态；R1 用 45 条 fixture 首屏 20 条 + 触底追加后断言同一 DOM 节点、样式不变、仍在滚动区外；滚动位置不改变 FAB（D1/R1） |
| 滚动列表时按钮位置不随内容移动 | R1 捕获 FAB 节点引用与 style 字符串，触底 page2 前后恒等且 `position: fixed` 保持；负例：FAB 若被放入 ScrollView 或每次滚动重挂载则 token 归零（D1/R1） |
| 核对 H5/weapp 编译与实际定位，改为跨端可靠的显式 fixed 定位（含 safe-area） | D1 显式 inline fixed + `safeBottomPadding(16)`（复用 #3700 唯一 helper）；R2 做 Vite H5 生产构建 + Taro weapp 构建 + wxml 原生 HTML 探针 + 静态断言源码不再保留旧工具类 FAB；`safe-area-pb` 类不被采用（F5） |

## 变更设计（实现前锁定）

### D1 `frontend-mobile/src/pages/StaffInstruments.jsx`：显式内联固定 FAB + 安全区

1. **导入共享 helper**：`import { safeBottomPadding } from '../utils/safeArea'`（复用既有 `safeBottomPadding(basePx)`，不新增第二套 safe-area 计算；不硬编码机型像素）。
2. **权限判定**：在组件渲染中保留现有唯一判定（`const mapping = storage.getJSON('permission_mapping', {})`、`const cusPerm = parseInt(storage.getItem('user_cus_perm') || '0', 10)`、`const bit = mapping['instrument:create']`、`const canCreate = bit !== undefined && (cusPerm & (1 << bit)) !== 0`；可保留 IIFE 或提前计算，语义/短路逻辑与 F7 等价），不改变字段名/位运算/无权限隐藏行为，不新增角色判据（不使用 `useInventoryManagerRole` 替换 `instrument:create` 权限门控）。
3. **FAB 容器**（替换 `:359` 的 `<View className="fixed bottom-6 right-6" style={{ zIndex: 20 }}>`）：
   - 仅当 `canCreate` 为真时渲染；`<View data-testid="staff-instruments-fab" style={{ position: 'fixed', right: '16px', bottom: safeBottomPadding(16), zIndex: 40, display: 'flex', alignItems: 'center', justifyContent: 'center', boxSizing: 'border-box' }}>`；
   - 不使用 `className`（彻底移除 `fixed bottom-6 right-6` 与对工具类定位的依赖）；
   - 保持位置：根 `View` 内、`ScrollView` 之后、`OptionSheet` 之前；`zIndex: 40` 低于 `OptionSheet` 的 `z-50`（50）避免遮挡分类弹层，高于滚动内容层（weapp scroll-view 合成层/ iOS fixed 层级更可靠）；
   - `right: '16px'` 固定屏幕右下角（Issue 首选项；框 `#root` 桌面居中列对齐不在本单范围，见 Out of Scope）；`bottom: safeBottomPadding(16)` 输出 `calc(16px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))`，weapp 由 `PageShell` 下发字号变量、H5 回退 `env(safe-area-inset-bottom)`。
4. **FAB 按钮**（替换内层 `<Button>`）：
   - 保留点击处理 `onClick={() => env.isMiniProgram ? Taro.navigateTo({ url: '/pages-weapp/staff-instrument-form/index' }) : navigate('/staff/instrument/new')}` 与子节点文本 `+`；
   - 新增 `data-testid="staff-instruments-fab-button"`；
   - 改用显式内联样式（不用 `w-14 h-14 bg-black text-white rounded-full shadow-lg flex items-center justify-center text-2xl` 工具类）：`{ width: '56px', height: '56px', margin: 0, padding: 0, borderRadius: '28px', backgroundColor: '#000000', color: '#FFFFFF', display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: '28px', fontWeight: 'bold', lineHeight: '28px', border: 'none', boxShadow: '0 4px 12px rgba(0, 0, 0, 0.25)', boxSizing: 'border-box' }`；
   - 注意 `lineHeight` 必须为 `'28px'` 字符串（禁止数字倍数陷阱，AGENTS §lineHeight）；`margin: 0` 抵消 weapp 原生 `button` 默认 margin，固定 56×56 可点区。
5. **滚动内容底部留白**：滚动区首容器 `:304` 的 `padding: '12px 16px 96px'` 改为 `{ paddingTop: '12px', paddingRight: '16px', paddingLeft: '16px', paddingBottom: safeBottomPadding(96), boxSizing: 'border-box' }`，使最后一项在安全区 + 56px FAB 下不被遮挡（手势态 96px、经典三键 144px）。
6. **不变项**：根 `View` 的 `height: 100vh` / flex column / `data-testid="staff-instruments-root"`、H5 页首 `H5PageHeader`、筛选区、搜索区、`ScrollView` 的 `flex/minHeight/overflowY/WebkitOverflowScrolling`、触底加载状态机、`OptionSheet`、管理角色「丢失 / 恢复」入口均不改；不新增后端/API 调用；不新增原生 HTML 标签（只用 Taro `View`/`Button`）；不新增 weapp 禁区类（移除旧的 `fixed/bottom-6/right-6` 关键定位，无 `space-y`、分数类、变体类、透明度类、任意值类新增）。

### D2 测试：`frontend-mobile/scripts/page-smoke/staff-instruments-fab-3794.test.jsx`

vitest jsdom + `@testing-library/react` 真实 `render(` + `fireEvent` + `screen` + `waitFor`；沿用 #3762 的 token 双写方式（stdout + `VERIFY_TOKEN_FILE`）；设置员工 token/`token_expiry`、`permission_mapping={"instrument:create":0}`、`user_cus_perm="1"`；fetch stub 覆盖 `/categories`、`/instruments?`（45 条 fixture，pageSize=20，page2 含全部剩余 item）、`/users/me`（非管理/管理均不阻塞 FAB 断言）；`MemoryRouter` 挂 `/staff/instruments`、`/staff/instrument/new` 探针。

- `describe('#3794 FAB H5')`：
  1. **固定定位 + 安全区 + 滚动区外**：render H5（`env.isMiniProgram=false`），等待首屏 20 条；断言 `staff-instruments-fab` 存在、`fab.style.position === 'fixed'`、`window.getComputedStyle(fab).position === 'fixed'`、`fab.style.right === '16px'`、`fab.style.zIndex === '40'`、`fab.style.bottom === safeBottomPadding(16)`（从 `../../src/utils/safeArea` 导入期望值，等于 `calc(16px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))`）；断言 `scrollEl.contains(fab) === false` 且根子节点中 FAB 位于 `ScrollView` 之后；断言滚动内容首容器 `paddingBottom === safeBottomPadding(96)`；断言旧工具类定位不存在（`/fixed|bottom-6|right-6/` 不出现在 `fab.className` 与按钮 `className` 中）；断言按钮 `width/height === '56px'`、`margin === '0px'`（jsdom 归一化）或内联样式含 `margin: 0`、`lineHeight === '28px'`。emit `R1_H5_FAB_POSITION_FIXED=1`、`R1_H5_FAB_OUTSIDE_SCROLL=1`、`R1_H5_FAB_SAFE_BOTTOM=1`。
  2. **触底追加后 FAB 不随内容移动/不重挂载**：记录 `fabRef` 与 style 字符串；对 `staff-instruments-scroll` 注入 `scrollTop=600, clientHeight=600, scrollHeight=1200` 并 `fireEvent.scroll` 触发 page2；等待 `inst-0021` 渲染；断言 `document.querySelector('[data-testid="staff-instruments-fab"]') === fabRef`、style 字符串不变、仍不在 scroll 内、仍 fixed。emit `R1_H5_FAB_STAYS_AFTER_SCROLL=1`。
  3. **点击进入新建页**：点击 `staff-instruments-fab-button`，断言 `/staff/instrument/new` 探针可见（`navigate` 生效），不调用 `Taro.navigateTo`。emit `R1_H5_FAB_NAVIGATES_CREATE=1`。
  4. **负例：无权限不显示**：清空 `permission_mapping`（或 `user_cus_perm='0'`）重新 render，等待 20 条；断言 `queryByTestId('staff-instruments-fab') === null`（且旧 `+` 按钮不出现）。emit `R1_H5_FAB_HIDDEN_WITHOUT_PERMISSION=1`。
- `describe('#3794 FAB WEAPP')`：
  1. `Object.defineProperty(env, 'isMiniProgram', { value: true, ... })`；spy `Taro.navigateTo`；render 并等待首屏；断言 `fab.style.position === 'fixed'`、`fab.style.bottom === safeBottomPadding(16)`、`fab.style.zIndex === '40'`。emit `R1_WEAPP_FAB_POSITION_FIXED=1`、`R1_WEAPP_FAB_SAFE_BOTTOM=1`。
  2. 点击 FAB，断言 `Taro.navigateTo` 被调用且 `arg.url === '/pages-weapp/staff-instrument-form/index'`。emit `R1_WEAPP_FAB_NAVIGATES_CREATE=1`。
- 负例设计（守卫非恒真）：若实现仍只写 `className="fixed bottom-6 right-6"` 无内联 style → `fab.style.position` 为空 → `R1_H5_FAB_POSITION_FIXED`/`R1_WEAPP_FAB_POSITION_FIXED` 为 0；若把 FAB 放进 `ScrollView` 内 → `OUTSIDE_SCROLL` 为 0；若 bottom 不含 `--safe-area-bottom`/`env` → `SAFE_BOTTOM` 为 0；若未保留权限门控 → `HIDDEN_WITHOUT_PERMISSION` 为 0；若滚动/追加导致重挂载 → `STAYS_AFTER_SCROLL` 为 0。

### D3 证据 runner：`scripts/verify-3794.sh`

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3794`、末行 `verify_lib_finish 3794`（自动 contract-tokens 对账）；支持 `r1|r2|all`；产物写 `docs/evidence/3794/`（`tmp/` 仅作运行期日志）；dirty 排除 `docs/evidence/3794` 与 `tmp`。
- 重命令（vitest / eslint / Vite build / weapp build）逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host --timeout ...` 持锁；Node 22 探测失败或 `frontend-mobile/node_modules` 缺失 → exit 2（不降级 PASS）；`FIX_REF` 沿用 `verify_lib_provenance`。
- `r1` → `docs/evidence/3794/R1-staff-instruments-fab.txt`：运行 `staff-instruments-fab-3794.test.jsx`（全文件），采集 9 个行为 token + `R1_VITEST_EXIT=0`（退出码归零判定），emit/校验每条期望值；失败时 tail 日志并 exit 1。
- `r2` → `docs/evidence/3794/R2-regression-build.txt`：
  - Node 22 `./node_modules/.bin/eslint src/pages/StaffInstruments.jsx scripts/page-smoke/staff-instruments-fab-3794.test.jsx` 统计 `no-undef` 错误数 = 0 与退出码 0 → `R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`；
  - 定向回归既有 2 个文件：`staff-instruments-search-scroll-3762.test.jsx`、`staff-instrument-role-3571.test.jsx`（一次 vitest 运行，退出码 0）→ `R2_REGRESSION_TESTS=2`、`R2_REGRESSION_EXIT=0`；
  - 静态源码守卫（只读 Node/grep）：`StaffInstruments.jsx` 含 `position: 'fixed'`、`safeBottomPadding(16)`、`data-testid="staff-instruments-fab"`、`zIndex: 40`，且不含旧 FAB 类串 `fixed bottom-6 right-6` / 旧按钮类串 `w-14 h-14 bg-black` → 通过 `R2_STATIC_INLINE_FIXED=1`，否则 0；
  - fresh 构建：清理 `frontend-mobile/dist` 后 `npm run build`（Vite H5 生产构建，`--mode prerelease`）→ `R2_H5_BUILD_EXIT=0`；清理 `dist-weapp` 后 `npm run build:weapp` → `R2_WEAPP_BUILD_EXIT=0`；weapp wxml 原生 HTML 探针 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 输出为空 → `R2_WEAPP_RAW_HTML=0`（文件数=0）；探针/构建任一失败对应 token 非期望值并 exit 1。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3794.sh all` 生成 R1/R2 产物、`docs/evidence/3794/evidence.json`（schema v1，`dirty=false`，`commit`=最新 fix commit，`build` 含短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`）与 `docs/evidence/3794/pre-ready-3794.json`（`pre-ready-check.sh` 持久 gate 报告）。

### D4 被翻转/保持的既有断言

| 文件 | 旧期望 | 处理 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/staff-instruments-search-scroll-3762.test.jsx` | 根 `height:100vh` flex column；ScrollView flexBasis 0%/minHeight 0/overflowY auto；搜索/触底追加/去重/保留 scrollTop | 保持；D1 不改这些结构与逻辑，仅改滚动区内容 `paddingBottom` 值（非该测试断言对象） | #3762 契约不翻转 |
| `frontend-mobile/scripts/page-smoke/staff-instrument-role-3571.test.jsx` | 管理角色显示「丢失 / 恢复」，非管理隐藏 | 保持；D1 不改角色判定与入口 | #3571 契约不翻转 |
| 既有 FAB 断言（无） | 无直接 FAB 定位断言 | 新增 `staff-instruments-fab-3794.test.jsx` 覆盖 | 旧实现依赖 CSS 类在 jsdom 不可判定，新断言改为内联 style |
| `frontend-mobile/scripts/page-smoke/h5-page-header-3765.test.jsx` 等 | 标题栏契约 | 保持；不触碰 H5PageHeader | 无影响 |

### D5 测试/证据边界与排除

- 本单仅改 1 个产品文件 + 1 个新测试文件 + 1 个 verify runner；无后端、无 API、无迁移。
- 不跑全量 `npm run smoke` / 全量 `go test ./...`（全量由批次 gate 承担；R2 仅定向 2 个既有相关测试 + 构建 + lint）。
- H5 构建采用生产实际路径 Vite `npm run build`（preprod 部署 `frontend-mobile/dist`）；不额外运行 Taro `build:h5`（非生产路径；weapp 由 `build:weapp` 覆盖）。
- 真机像素/滚动观感与 iOS 安全区实机视觉由验收态人工复核（见 Acceptance Gaps / 人工验收清单口径：本计划 R1 承担 jsdom 真实 render + 内联样式确定性断言，R2 承担 fresh 双构建 + wxml 探针；不把 jsdom 当像素验证）。

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 显式内联固定 FAB + 安全区 + 滚动区外 + 权限门控 + 两端跳转 + 滚动态不变 | `frontend-mobile/src/pages/StaffInstruments.jsx`、`frontend-mobile/scripts/page-smoke/staff-instruments-fab-3794.test.jsx`、`scripts/verify-3794.sh` | `bash scripts/verify-3794.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`） | 有权限 H5/weapp 首屏 20 条 + 触底 page2；点击 FAB；无权限重渲染 | 移动端 H5 + weapp（共用唯一 `.jsx`） | FAB 外层 `position:fixed`、`right:16px`、`zIndex:40`、`bottom: calc(16px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))`；在根内且不在 ScrollView 内、位于 ScrollView 之后；滚动不重挂载/样式不变；无 `fixed/bottom-6/right-6` 类依赖；无权限不渲染；H5 点击进 `/staff/instrument/new`、weapp 调 `Taro.navigateTo('/pages-weapp/staff-instrument-form/index')` | `bash scripts/verify-3794.sh r1` → `docs/evidence/3794/R1-staff-instruments-fab.txt` |
| R2 ESLint + 定向既有回归 + Vite H5/weapp fresh 构建 + wxml 探针 + 源码内联 fixed 静态守卫 | `frontend-mobile/src/pages/StaffInstruments.jsx`、`frontend-mobile/scripts/page-smoke/staff-instruments-fab-3794.test.jsx`、`scripts/verify-3794.sh` | `bash scripts/verify-3794.sh r2`（Node 22 ESLint + vitest 既有 2 文件 + clean `npm run build` / `npm run build:weapp` + wxml grep 探针 + 静态源码检查） | fix commit 后干净工作树；Node 22；`frontend-mobile/node_modules` 可用 | 移动端 H5 构建 + weapp 构建/探针 + 既有回归 | `R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`、`R2_REGRESSION_TESTS=2`、`R2_REGRESSION_EXIT=0`、`R2_H5_BUILD_EXIT=0`、`R2_WEAPP_BUILD_EXIT=0`、`R2_WEAPP_RAW_HTML=0`、`R2_STATIC_INLINE_FIXED=1` | `bash scripts/verify-3794.sh r2` → `docs/evidence/3794/R2-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`：H5/weapp FAB 内联定位、安全区、滚动区外、权限门控、跳转、触底追加不变 |
| R2 | static | ESLint / 定向既有 vitest 退出码 / fresh Vite H5 + weapp 构建 / wxml 原生 HTML 探针 / 源码内联 fixed 结构断言；无新 UI 行为声称（UI 行为由 R1 真实 render 承担），属 UI static exemption（Decision Lock D5） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom + `MemoryRouter /staff/instruments` + 员工 token + `localStorage.permission_mapping={"instrument:create":0}`、`user_cus_perm="1"` + fetch stub 返回 45 条乐器（pageSize=20，page2 含 `inst-0021`）+ `/users/me` 桩；weapp 分支切换 `env.isMiniProgram=true` + spy `Taro.navigateTo`；无权限分支清空 mapping 或 `user_cus_perm="0"` | `bash scripts/verify-3794.sh r1` | `docs/evidence/3794/R1-staff-instruments-fab.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_FAB_POSITION_FIXED=1`、`R1_H5_FAB_OUTSIDE_SCROLL=1`、`R1_H5_FAB_SAFE_BOTTOM=1`、`R1_H5_FAB_STAYS_AFTER_SCROLL=1`、`R1_H5_FAB_HIDDEN_WITHOUT_PERMISSION=1`、`R1_H5_FAB_NAVIGATES_CREATE=1`、`R1_WEAPP_FAB_POSITION_FIXED=1`、`R1_WEAPP_FAB_SAFE_BOTTOM=1`、`R1_WEAPP_FAB_NAVIGATES_CREATE=1`、`R1_VITEST_EXIT=0` | 仍仅用 `fixed bottom-6 right-6` 类无内联 `position:fixed` → POSITION_FIXED=0；FAB 在 ScrollView 内 → OUTSIDE_SCROLL=0；bottom 不含 safe-area var/env → SAFE_BOTTOM=0；触底追加后 FAB 被重挂载/移出固定定位 → STAYS_AFTER_SCROLL=0；无权限仍渲染 FAB → HIDDEN_WITHOUT_PERMISSION=0；点击不导航或 weapp 路由错 → NAVIGATES_CREATE=0；vitest 失败 → `R1_VITEST_EXIT` 非 0 |
| R2 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；变更 1 个产品文件 + 新测试；定向既有 2 个测试文件；清空 `frontend-mobile/dist` 与 `frontend-mobile/dist-weapp` 后 fresh `npm run build`（`--mode prerelease`）与 `npm run build:weapp`；wxml 探针；源码静态守卫 | `bash scripts/verify-3794.sh r2` | `docs/evidence/3794/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`、`R2_REGRESSION_TESTS=2`、`R2_REGRESSION_EXIT=0`、`R2_H5_BUILD_EXIT=0`、`R2_WEAPP_BUILD_EXIT=0`、`R2_WEAPP_RAW_HTML=0`、`R2_STATIC_INLINE_FIXED=1` | ESLint 非 0 或 `no-undef>0`；任一既有回归测试失败或文件数非 2；Vite H5/weapp 构建失败或复用旧 dist；weapp wxml 命中 `<div|span|img|button|input|textarea|p|select|a>` 原生标签；源码仍含旧 `fixed bottom-6 right-6` 或缺少内联 `position:'fixed'`/`safeBottomPadding(16)` → 对应 token 非期望值或 exit 非 0 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3794`，dirty 排除 `docs/evidence/3794` 与 `tmp`）；`dirty=true` 无效，必须在 fix commit 之后的干净树重跑。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3794` 调用 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **derived values**：`R1_H5_FAB_SAFE_BOTTOM` / `R1_WEAPP_FAB_SAFE_BOTTOM` 由 `fab.style.bottom === safeBottomPadding(16)` 精确相等得出（期望 `calc(16px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))`）；`R1_H5_FAB_OUTSIDE_SCROLL` 由 `scrollEl.contains(fab) === false` 且 `fab` 在根子节点中位于 scroll 之后同时成立得出；`R2_REGRESSION_TESTS` 由实际运行的既有测试文件数得出（2）；`R2_WEAPP_RAW_HTML` 由 wxml grep 命中文件数 = 0 得出；`R2_STATIC_INLINE_FIXED` 由 4 个必备源码特征全命中且旧类串 0 命中得出。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不动后端；全量 Go gate 由批次 gate 承担）。
- **禁止替代证据**：R1 必须真实 `render(` + `fireEvent`，不得用源码 grep/构建通过替代；R2 不得复用旧 dist；R2 只作编译/回归/结构守卫，不替代 R1 渲染证据。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3794/R1-staff-instruments-fab.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3794/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3794/pre-ready-3794.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3794.sh r1` | `docs/evidence/3794/R1-staff-instruments-fab.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_FAB_POSITION_FIXED=1` `R1_H5_FAB_OUTSIDE_SCROLL=1` `R1_H5_FAB_SAFE_BOTTOM=1` `R1_H5_FAB_STAYS_AFTER_SCROLL=1` `R1_H5_FAB_HIDDEN_WITHOUT_PERMISSION=1` `R1_H5_FAB_NAVIGATES_CREATE=1` `R1_WEAPP_FAB_POSITION_FIXED=1` `R1_WEAPP_FAB_SAFE_BOTTOM=1` `R1_WEAPP_FAB_NAVIGATES_CREATE=1` `R1_VITEST_EXIT=0` | 10 个 token 取断言列值 | 仍仅用 Tailwind fixed 类无内联 position、FAB 被放进 ScrollView、bottom 缺 safe-area、滚动追加重挂载、无权限仍显示、点击不导航、weapp 路由错误 → 对应 token 归零；vitest 失败 → `R1_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3794.sh r2` | `docs/evidence/3794/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_REGRESSION_TESTS=2` `R2_REGRESSION_EXIT=0` `R2_H5_BUILD_EXIT=0` `R2_WEAPP_BUILD_EXIT=0` `R2_WEAPP_RAW_HTML=0` `R2_STATIC_INLINE_FIXED=1` | 8 个 token 取断言列值 | ESLint 非 0/no-undef>0、既有回归失败或测试数≠2、H5/weapp fresh 构建失败、wxml 命中原生 HTML 交互/媒体标签、源码仍含旧 `fixed bottom-6 right-6` 或缺内联 fixed/safe-area → 对应 token 非期望值或 exit 非 0 | dev |

## Input Truth & Tool Preflight

| 输入/工具 | 位置/命令 | 核对结果 |
|---|---|---|
| 需求原文 | Issue #3794 正文（Owner 2026-12-28 Block F 手动验收，Follow-up of #3762）+ 验收建议 | 已读：H5 停留在列表底部需滚动、weapp 容易看不到；要求固定屏幕右下角或顶栏（优先悬浮）；保留 `instrument:create` 门控；跨端显式 fixed + safe-area |
| 页面源码/布局 | `frontend-mobile/src/pages/StaffInstruments.jsx:54-386`（根 flex/ScrollView/FAB/permission）；weapp 薄壳 `pages-weapp/staff-instruments/index.tsx` 与 H5 薄壳 `pages/staff-instruments/index.tsx` 共用同一 `.jsx` | 已确认 FAB 为 `ScrollView` 兄弟、根内最后（OptionSheet 前）；权限门控/路由现状；两薄壳包裹 PageShell/直渲染 |
| 安全区真值 | `frontend-mobile/src/utils/safeArea.js:39-43`；`components/PageShell.jsx:8-14`；`platform/index.weapp.js:363-366`；`platform/browser.js:46-47`；`index.css:31-37`；`app.css:14-19`；`app.tsx:11-15` | 已核对 `safeBottomPadding` 唯一实现与 CSS 变量/`env()` 回退；`.safe-area-pb` 仅 H5 构建存在，weapp 需内联 helper |
| 既有测试/构建基线 | `frontend-mobile/vitest.config.js`（`css:false`）；`scripts/page-smoke/staff-instruments-search-scroll-3762.test.jsx`；`staff-instrument-role-3571.test.jsx`；`scripts/verify-3762.sh`；`scripts/verify-3765.sh` | 既有滚动/角色回归 2 文件；新 FAB 内联样式可在 jsdom 断言；runner 遵循 `verify-lib`、provenance、heavy-run、token 双写模式 |
| 构建/入口事实 | `Makefile:227`（H5 生产为 `npm run build -- --mode prerelease` → `frontend-mobile/dist`）；`frontend-mobile/package.json`（`build:weapp` = `taro build --type weapp`）；`frontend-mobile/config/index.js`（weapp outputRoot `dist-weapp`） | H5 生产构建路径为 Vite；weapp 构建路径为 Taro；R2 分别 fresh 构建并做 wxml 探针 |
| Tool Preflight / 盲区 | vitest jsdom + `@testing-library/react` 真实 `render(`；MemoryRouter；fetch stub；`window.getComputedStyle(fab).position`；ESLint；fresh builds；wxml probe；Node/grep 静态守卫 | 盲区：jsdom 无真实像素/滚动惯性/iOS WebView 合成层与安全区视觉 → R1 断言精确内联定位/安全区表达式/DOM 位置/交互，真机视觉归验收态人工复核；weapp 原生 HTML 由 fresh build + wxml 探针覆盖；动态 class/样式无隐藏分支 |
| 重命令位置 | `/work` heavy 结点经 `heavy-run.sh --scope host` | 本轮 `/analyze` 只读，不执行重命令 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 方案选择：固定右下角悬浮（方案 1）优于顶栏入口（方案 2） | Architect | 采用 Issue 建议首选项：FAB 固定屏幕右下角悬浮，不迁移到顶栏；保留 `instrument:create` 权限门控与既有点击目标 | 已锁定，R1 断言 `staff-instruments-fab` 固定定位与点击路由 |
| D2 样式口径与层级 | Architect | FAB 外层纯内联 `position:'fixed'`、`right:'16px'`、`bottom: safeBottomPadding(16)`、`zIndex: 40`，`ScrollView` 内底部留白 `safeBottomPadding(96)`；按钮内联 56×56、`margin:0`、`borderRadius:28px`、`lineHeight:'28px'`；不使用 `.safe-area-pb` 类（weapp 无定义）；`zIndex: 40 < OptionSheet z-50` 保证弹层在上 | 已锁定，R1/R2 断言精确值 |
| D3 FAB DOM 位置 | Architect | 保持 FAB 为根 flex 子节点、`ScrollView` 兄弟且位于其后、`OptionSheet` 之前（滚动区外）；不放入 ScrollView | 已锁定，R1 `contains`/顺序/滚动不变断言 |
| D4 构建/验证范围 | Architect | H5 走 Vite 生产构建 `npm run build -- --mode prerelease` + weapp `npm run build:weapp`；不跑全量 `npm run smoke`、不跑 Taro `build:h5`、不跑后端/全量 Go；既有定向回归 2 文件；真机像素/安全区视觉走验收态人工 | 已锁定；R2 仅上述范围 |
| D5 UI static exemption | Architect | R2 为 ESLint/既有回归/fresh 构建/wxml 探针/源码结构守卫（`evidence_type: static`），无新 UI 行为声称；新 UI 行为由 R1 真实 render+fireEvent 承担；给予 Architect 豁免（UI static exemption） | 已锁定，plan-lint 可验证 |
| D6 未识别标签 | Architect | `WARN:CHECK_UNKNOWN_TAG enhancement` 与 `scope:mobile` 为 Issue/范围标签而非 checks 模块，按本体记录，不静默忽略；选择器返回 5 个模块均已读取 | 已锁定 |
| D7 根因表述边界 | Architect | 现状核对为只读静态 + 既有测试基线；不将 H5/weapp 现象归为单一已实证浏览器缺陷；以「停止依赖工具类做悬浮关键定位 + 显式 inline fixed + 共享安全区 + 提高层级 + 保持滚动区外」作为可验证修复口径，R1/R2 机器可判定；真机视觉由验收态人工复核 | 已锁定；审计不得要求未列入矩阵的像素级截图证据 |

## Out of Scope

- 不迁移为顶栏入口（Decision Lock D1；Issue 建议优先固定悬浮）。
- 不改其它页面的悬浮按钮/底栏（`Home`/`Detail`/`StaffInstrumentDetail`/`ContentPage` 等各自已有内联 fixed 或安全区实现）；不把共享 `.safe-area-pb` 类补进 weapp（属于其它 #3700 遗留面，另立 Issue 处理）。
- 不改后端、API 路径、权限位定义、登录/角色判定；不改 `useInventoryManagerRole` 语义。
- 不改 `#3762` 搜索/触底追加/媒体预览逻辑与滚动契约；不改 H5 `#root` 480px 居中布局；桌面宽屏下 FAB 对齐应用列（非屏幕右下角）不在本单范围（Issue 明确要求屏幕右下角）。
- 不跑全量 `npm run smoke`、全量 `go test ./...`、Taro `build:h5`；全量 gate 由批次/父 gate 承担。
- 真机 iOS/Android 安全区像素级视觉与滚动手感仅由验收态人工复核（本单 jsdom 断言样式表达式与 DOM 结构 + fresh 构建/wxml 探针）。

### Workload

- Size: S
- Basis: 1 个产品文件（`StaffInstruments.jsx`）+ 1 个新测试文件 + 1 个 verify runner；2 条证据行；无后端/API/迁移；无新依赖
- Confidence: high

### Files（变更文件清单）

实现：

- `frontend-mobile/src/pages/StaffInstruments.jsx`

测试与证据 runner：

- `frontend-mobile/scripts/page-smoke/staff-instruments-fab-3794.test.jsx`
- `scripts/verify-3794.sh`

证据与报告：

- `docs/evidence/3794/plan.md`
- `docs/evidence/3794/R1-staff-instruments-fab.txt`
- `docs/evidence/3794/R2-regression-build.txt`
- `docs/evidence/3794/evidence.json`
- `docs/evidence/3794/pre-ready-3794.json`

*Model: DeepSeek V4.1 Flash 1214*

