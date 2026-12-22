## Accepted Plan (Rev 1)

Issue: #3679 — [Bug][weapp] 个人中心「维修中/待报价/已完成」入口未指定分组，进入工作台默认落到其他非空状态组
Checks-Index: v1

Tags: bug, code:js, ui, doc

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "frontend-mobile/src/pages/Profile.jsx,frontend-mobile/src/pages-weapp/Profile.jsx,frontend-mobile/src/pages/MyRepairs.jsx,frontend-mobile/src/components/TechRepairSections.jsx,frontend-mobile/scripts/page-smoke/profile-repair-group-3679.test.jsx,docs/spec/ui/ui.md,docs/cases/repair-service.md,docs/cases/navigation.md,scripts/verify-3679.sh,docs/evidence/3679/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` 为流程/规模标签（登记于 Decision Lock D5）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、前后端契约、迁移、i18n、呈现契约等由本文只读核对与 R1–R3 证据覆盖）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint`），未运行 `npm`、`vitest`、`eslint`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。
> **frontend-diag 应用**：本单不是 Console 运行时错误（无 `ReferenceError`/`TypeError`/白屏），根因已由源码定位为「入口未携带 group 参数 + 工作台默认首个非空组」；不新增 `console.log`/`alert` 诊断代码，`diag-feasibility` 未被 selector 选中（`SKIP:CHECK_NOT_SELECTED diag-feasibility.md`）。
> **api-path-check 应用**：本单不新增/不修改任何请求工具调用、不改 `apiFetch` / `env.apiBaseUrl` / 后端路由，仅修改客户端页面导航 query 字符串（`/my-repairs?tab=service&group=...` 与 `/pages-weapp/my-repairs/index?tab=service&group=...`）；不存在双前缀/缺前缀路径。端点表：无（本单无 API 端点变更或引用）。

> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/ui/ui.md`（金刚区 / §2.9.1 `/my-repairs` / §3.25 维修师工作台）、`docs/spec/features.md`（无相关条目）、`docs/spec/api/api.md`（本单不改 API，无需修改）、`docs/cases/h5-weapp-differences.md`（现有 C3 双实现页记录已覆盖 Profile 双实现；本单两端结果等价，不新增可接受差异）。现状冲突：`docs/spec/ui/ui.md` 金刚区仍写三个入口同目标 `/my-repairs?tab=service`，§2.9.1 未定义 `group` 参数，§3.25 仅写「默认选中首个非空组」；Issue 正文无 `## Core Update` / `## 核心修改`，按 `[Core Update Required]` 处理：先修订 `docs/spec/ui/ui.md` 与案例文档（`docs/cases/repair-service.md`、`docs/cases/navigation.md`），再改代码。

## 0. 现状与根因（只读核对，baseline `origin/develop` `6bd782e16`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | H5 共享个人中心纯维修师「待报价 / 维修中 / 已完成」三个入口 onClick 全为 `navigate('/my-repairs?tab=service')`，未带 group；员工兼师傅「待报价」入口同目标同问题 | `frontend-mobile/src/pages/Profile.jsx:371,378,384,432` | 进入维修页只能靠工作台默认分组，无法表达用户点击的是哪个入口 |
| F2 | weapp 个人中心是独立实现，纯维修师三个入口 onClick 全为 `nav('/pages-weapp/my-repairs/index?tab=service')`；员工兼师傅「待报价」同目标同问题 | `frontend-mobile/src/pages-weapp/Profile.jsx:486,493,499,540` | 仅改 H5 会复发 #1665 式跨端漂移；必须两端同批修改 |
| F3 | 工作台 `TechRepairSections` 首次加载（`fetchLists` 成功且 `userPickedRef.current === false`）按固定顺序 `pending_quote → pending_payment → shipping → working → pending_return → done` 选第一个非空组；无任何初始分组入参 | `frontend-mobile/src/components/TechRepairSections.jsx:67-68,110-115,387-395,418-424` | 存在 shipping 单 `CF8295` 时点「维修中」也落到「已寄出·待收货」；点「待报价」「已完成」同样落到首个非空组 |
| F4 | 用户手动点击状态格时已置 `userPickedRef.current = true`，之后 `fetchLists`（刷新/排序/操作后重取）不再自动切换 | `frontend-mobile/src/components/TechRepairSections.jsx:68,110,422` | 该保护必须保留；新增初始分组逻辑也必须在 `!userPickedRef.current` 内执行，且不能覆盖用户点选 |
| F5 | `MyRepairs` 已通过 `useSearchParams()` 读取 query（现有 `tab` 处理），并在 `serviceSection` 内渲染 `<TechRepairSections />` 未传 props；weapp 页面壳复用同一 `MyRepairs`，weapp 的 `react-router-dom` stub `useSearchParams` 读取 Taro router params | `frontend-mobile/src/pages/MyRepairs.jsx:3,87,214,394`；`frontend-mobile/src/stubs/react-router-dom.js:39-54` | 唯一跨端 query 入口是 `useSearchParams().get('group')`；H5 Editor Router 与 weapp 参数均可用 |
| F6 | H5 `Profile.jsx` 的 `nav(to)` 与 weapp `toWeappRoute` 均保留 query 字符串（`path`/`query` 拆分后原样拼接）；weapp `Profile.jsx` 的 `nav(url)` 直接 `Taro.navigateTo({url})` | `frontend-mobile/src/pages/Profile.jsx:147-161`；`frontend-mobile/src/platform/navigation.js:56-78`；`frontend-mobile/src/pages-weapp/Profile.jsx:89-95` | 只要入口 URL 携带 `&group=<key>`，两端都能完整传到 `/my-repairs` 页面参数 |
| F7 | 现有测试无「多组同时非空 + 从个人中心各入口进入断言初始分组」覆盖；`repair-visibility-3656` 的纯技师夹具只让 `pending_quote` 非空，无法暴露 shipping 优先问题 | `frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx`；`frontend-mobile/scripts/page-smoke/repair-merchant-tech-3613.test.jsx` | 需要新增多组同时非空的真实 render 测试，覆盖 H5/weapp 入口与工作台选组/手动点选/无参数回退/非法参数回退 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 个人中心「待报价」「维修中」「已完成」入口只跳 `/my-repairs?tab=service`，未指定目标状态分组 | H5 `Profile.jsx` 与 weapp `pages-weapp/Profile.jsx` 两端纯维修师三个入口分别改为携带 `group=pending_quote` / `group=working` / `group=done`；员工兼师傅的「待报价」入口同步携带 `group=pending_quote` |
| 2. 工作台首次加载自动选中「第一个非空组」，存在 shipping 单时「维修中」落到「已寄出·待收货」 | `TechRepairSections` 新增 `initialGroup` prop；首次加载（`!userPickedRef.current`）若 `initialGroup` 在六组白名单内则选中该组（即使该组为空），否则保留既有首个非空组逻辑；`MyRepairs` 从 `useSearchParams().get('group')` 传入 |
| 3. 通过路由参数（如 `/my-repairs?tab=service&group=working`）传递初始分组，H5/weapp 共享；直接进入 `/my-repairs`（无 group）仍保留首个非空组默认逻辑 | 查询参数统一命名为 `group`，白名单 `pending_quote` / `pending_payment` / `shipping` / `working` / `pending_return` / `done`；H5 与 weapp 共用 `MyRepairs` + `TechRepairSections`（weapp 页面壳仅注入守卫/PageShell），weapp `useSearchParams` stub 已读取 Taro params；无 group 或非法 group 走原首个非空逻辑 |
| 4. 用户手动点击其他状态格后不再被自动切换覆盖 | 保留 `userPickedRef` 守卫：仅在 `!userPickedRef.current` 时应用 `initialGroup` / 首个非空组；手动点击状态格置 true 后，后续刷新、排序、重取（`fetchLists`）不再改回 `initialGroup` 或首个非空组；新增真实点击 + 刷新回归断言 |
| 5. 补测试：多组同时非空时从个人中心各入口进入，断言默认选中对应分组 | 新增 `profile-repair-group-3679.test.jsx`：六组同时非空夹具 + 真实 `render(` / `fireEvent`；断言 H5/weapp 个人中心各入口跳转 URL 携带对应 `group`，断言 `MyRepairs` 在 `group=pending_quote|working|done` 下选中对应组列表、旧的首个非空行为不再发生（负例）、无 group/非法 group 回退首个非空组、手动点选后刷新不被覆盖 |

## Core Update（[Core Update Required]，先文档后代码）

1. `docs/spec/ui/ui.md`：
   - 金刚区纯维修师条目（约 L762）：三个入口目标改为 `/my-repairs?tab=service&group=pending_quote`、`/my-repairs?tab=service&group=working`、`/my-repairs?tab=service&group=done`；员工兼师傅「待报价」改为 `/my-repairs?tab=service&group=pending_quote`；补充说明 H5/weapp 共用 `group` 查询参数白名单与无参数/非法参数回退首个非空组；
   - §2.9.1 `/my-repairs`（约 L1370-1395）：补充「工作台初始分组」规则：显式 `?group=<key>`（白名单六组）优先并于首次加载选中该组（可为空组）；无 `group` 或非法值保持第一个非空组默认逻辑；用户手动点选状态格后不再自动切换（含刷新/排序重取）；
   - §3.25 维修师工作台（约 L3625）：将「默认选中首个非空组，用户点选后不再自动切换」补充为「有 `?group=` 时按白名单选中指定初始组，无/非法时默认首个非空组；用户点选后不再自动切换」。
2. `docs/cases/repair-service.md`：
   - RS-02 `TechRepairSections` 状态网格看板条目（约 L75）：补充 `group` 初始分组参数与个人中心入口映射（待报价→`pending_quote`、维修中→`working`、已完成→`done`），无参数保留首个非空组；
   - 分状态列表「技师工作台分组」段落（约 L268）：补充六组白名单、显式 group 优先、无/非法 group 回退首个非空组、手动点选锁定。
3. `docs/cases/navigation.md`：
   - 关键规则「个人中心金刚区按角色适配（#2089）」（约 L73）：补充纯维修师三入口/员工兼师傅待报价入口携带的 `group` 目标值，H5 与 weapp 一致。

> `docs/spec/features.md` 无相关条目不改；`docs/spec/api/api.md` 无 API 变更不改；`docs/topics/iam/iam.md` 为外部 symlink 不改；`docs/cases/h5-weapp-differences.md` 无需新增条目（H5 共享 `Profile.jsx` 与 weapp `pages-weapp/Profile.jsx` 同批传同样 `group` 参数，`MyRepairs`/`TechRepairSections` 共享同一 `.jsx`，两端用户可见行为等价；现有 C3 双实现页记录保持）。

## 1. 实现设计（实现前锁定）

### 1.1 共享工作台初始分组（`frontend-mobile/src/components/TechRepairSections.jsx`，H5 + weapp）

- 组件签名改为 `export default function TechRepairSections({ initialGroup = '' } = {})`（`TechRepairWorkbench.jsx` 无 props 调用默认 `''`，行为与现状完全一致）。
- 定义与六组 chips 一致的常量白名单（模块级或组件内常量）：`const REPAIR_GROUP_KEYS = ['pending_quote', 'pending_payment', 'shipping', 'working', 'pending_return', 'done']`。
- `fetchLists` 成功分支保留原有 `if (!userPickedRef.current)` 守卫，内部改为：
  - `const requested = typeof initialGroup === 'string' ? initialGroup.trim() : ''`；
  - 若 `REPAIR_GROUP_KEYS.includes(requested)` → `setActiveGroup(requested)`（即使该组当前 `items.length === 0` 也选它，由下方空态文案呈现，不回退到其他非空组）；
  - 否则执行既有 `firstNonEmpty` 顺序 `[['pending_quote', ...], ['pending_payment', ...], ['shipping', ...], ['working', ...], ['pending_return', ...], ['done', ...]]`，命中则选该 key，全部为空仍回退 `pending_quote`。
- 手动点击状态格逻辑保持不变：`onClick={() => { userPickedRef.current = true; setActiveGroup(g.key) }}`；`userPickedRef.current === true` 后，刷新/排序/操作后重新 `fetchLists` 不再应用 `initialGroup` 或首个非空组（`#2148` 语义保持并覆盖修正后的初始分组）。
- 不改 `groupDefs` 键名/标签/顺序、不改列表请求与渲染逻辑、不新增原生 HTML 标签（仅既有 Taro `View`/`Text` 等）。

### 1.2 `/my-repairs` 透传 query（`frontend-mobile/src/pages/MyRepairs.jsx`，H5 + weapp 共用）

- 在 `serviceSection` 的维修师工作台内联处（现 `<TechRepairSections />`，约 L394）改为：
  `<TechRepairSections initialGroup={(searchParams.get('group') || '').trim()} />`。
- `MyRepairs` 已使用 `useSearchParams()` 读取 `tab`（L87/L214），weapp 通过 `frontend-mobile/src/stubs/react-router-dom.js` 的 `useSearchParams()` 读取 Taro 页面参数（由 weapp `Profile` 的完整 URL query 传入），H5 通过 react-router 读取 URL query；无需改动 weapp 页面壳 `frontend-mobile/src/pages-weapp/my-repairs/index.tsx`。
- 不改 `tab` 选择逻辑（`#3613`/`#3656` 的 `?tab=service|legacy` 行为保持）；`group` 仅作用于维修师工作台初始分组。

### 1.3 H5 个人中心入口（`frontend-mobile/src/pages/Profile.jsx`）

- 纯维修师（`isPureTech`）三个入口（约 L371/L378/L384）：
  - 待报价 → `navigate('/my-repairs?tab=service&group=pending_quote')`
  - 维修中 → `navigate('/my-repairs?tab=service&group=working')`
  - 已完成 → `navigate('/my-repairs?tab=service&group=done')`
- 员工兼师傅「待报价」入口（约 L432）：`navigate('/my-repairs?tab=service&group=pending_quote')`。
- 其余入口（系统通知、顾客「维修记录」`/my-repairs`、门店员工项等）不改；`nav()` 对 weapp 的 page 映射保留 query（现有 `query` 拼接逻辑不变）。

### 1.4 weapp 个人中心入口（`frontend-mobile/src/pages-weapp/Profile.jsx`）

- 纯维修师三个入口（约 L486/L493/L499）：
  - 待报价 → `nav('/pages-weapp/my-repairs/index?tab=service&group=pending_quote')`
  - 维修中 → `nav('/pages-weapp/my-repairs/index?tab=service&group=working')`
  - 已完成 → `nav('/pages-weapp/my-repairs/index?tab=service&group=done')`
- 员工兼师傅「待报价」入口（约 L540）：`nav('/pages-weapp/my-repairs/index?tab=service&group=pending_quote')`。
- 与 H5 同参数名、同目标分组、同样保留 `tab=service`；顾客「维修记录」入口不改。

### 1.5 测试（新增 `frontend-mobile/scripts/page-smoke/profile-repair-group-3679.test.jsx`）

- 使用 vitest + jsdom + `@testing-library/react` 真实 `render(` / `fireEvent` / `waitFor` / `screen`，`process.stdout.write` 输出合同 token；`afterEach` 执行 `cleanup()` + 还原 `globalThis.fetch` 与 `vi.restoreAllMocks()`。
- 共用多组同时非空夹具：维修师 token（`role: 'STAFF', fn_roles: ['repair_technician'], oid: 'merchant-a', tid: 'merchant-a'`）；`/site-members/me` 返回 `{ roles: ['repair_technician'], sites: [], repair_access: { context:'merchant', roles:['repair_technician'], tabs:['service','warranty'], default_tab:'service', work_scopes:['mine','unassigned'], default_work_scope:'mine', service_scopes:['mine'], default_service_scope:'mine', can_claim:true } }`；`/repair-services?scope=mine...&status=...` 六组均返回 1 条唯一 code 的列表：`pending_quote` → `R-PQ`、`pending_payment` → `R-PP`、`shipping` → `R-SHIP`、`pending_repair,repairing,adjust_pending` → `R-WORK`（`status:'repairing'`）、`done_repair` → `R-PRET`、`closed` → `R-DONE`；其余 `/repair/mine`、`/repair/pending`、`/repair/acceptance`、`/users/me`、`/user/invitations/pending`、`/notifications/unread-count`、`/user/orders/counts` 返回 20000 空数据/用户对象。
- 用例 1（H5 Profile 纯维修师三入口映射）：`MemoryRouter initialEntries=['/profile']`，路由 `/profile` 渲染 `Profile`、`/my-repairs` 渲染读取 `useLocation().search` 的回显元素；等待「待报价」等入口出现，依次点击并断言落地 search 为 `/my-repairs?tab=service&group=pending_quote` / `...group=working` / `...group=done`；输出 `PROFILE_H5_GROUP_PENDING_QUOTE=1`、`PROFILE_H5_GROUP_WORKING=1`、`PROFILE_H5_GROUP_DONE=1`。同一文件用例断言员工兼技师（`/site-members/me` 返回 `roles:['site_member','repair_technician']`、含站点）点击「待报价」落地 `group=pending_quote`，输出 `PROFILE_H5_EMPLOYEE_TECH_PENDING_QUOTE=1`。
- 用例 2（weapp Profile 四入口映射）：设置维修师 token，`vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})`（`getCurrentPages()` 默认 `[]` 走 navigateTo 分支），真实渲染 `pages-weapp/Profile.jsx`，依次点击纯维修师「待报价 / 维修中 / 已完成」并断言 `Taro.navigateTo` 收到的 url 分别包含 `?tab=service&group=pending_quote|working|done`；再用员工兼技师夹具点击「待报价」断言 `group=pending_quote`；输出 `PROFILE_WEAPP_GROUP_PENDING_QUOTE=1`、`PROFILE_WEAPP_GROUP_WORKING=1`、`PROFILE_WEAPP_GROUP_DONE=1`、`PROFILE_WEAPP_EMPLOYEE_TECH_PENDING_QUOTE=1`。
- 用例 3（`MyRepairs` 多组非空按 group 选中且旧首选不生效）：对 `/my-repairs?tab=service&group=pending_quote`、`...group=working`、`...group=done` 分别渲染 `MyRepairs`（MemoryRouter `Route path="/my-repairs"`），等待六组计数加载后断言仅对应组 code 可见（`R-PQ` / `R-WORK` / `R-DONE`）且其他组 code 不在文本中；输出 `MYREPAIRS_GROUP_PENDING_QUOTE_SELECTED=1`、`MYREPAIRS_GROUP_WORKING_SELECTED=1`、`MYREPAIRS_GROUP_DONE_SELECTED=1`。负例：在 `group=working` 且六组均非空时断言 `R-WORK` 可见且旧逻辑会选中的 `R-PQ` 与 `R-SHIP` 均不可见（旧实现必然显示 `R-PQ` → 断言红），输出 `NEGATIVE_OLD_FIRST_NONEMPTY=1`。
- 用例 4（无 group 保留首个非空逻辑）：`/site-members/me` 同维修师 access，但夹具令 `pending_quote` 与 `pending_payment` 为空、`shipping` 返回 `R-SHIP`、`working` 返回 `R-WORK`；渲染 `/my-repairs?tab=service`（无 group）等待并断言 `R-SHIP` 可见且 `R-WORK` 不可见；输出 `NO_GROUP_FIRST_NONEMPTY_PRESERVED=1`。
- 用例 5（非法 group 回退首个非空）：同用例 4 夹具渲染 `/my-repairs?tab=service&group=bogus`，断言 `R-SHIP` 可见且 `R-WORK` 不可见；输出 `INVALID_GROUP_FALLBACK_FIRST_NONEMPTY=1`。
- 用例 6（用户手动点选不被刷新覆盖）：六组同时非空渲染 `/my-repairs?tab=service&group=working`，等待 `R-WORK` 可见；点击状态格「已完成」→ 等待 `R-DONE` 可见；点击「刷新」（触发 `fetchLists`）后等待列表重载稳定，断言仍渲染 `R-DONE` 且 `R-WORK` 不在文本中；输出 `MANUAL_PICK_NOT_OVERRIDDEN=1`。
- 测试进程退出码 0/非 0 决定 `GROUP_RENDER_TEST_EXIT=0/1`（由 runner 捕获）。

### 1.6 证据 runner（新增 `scripts/verify-3679.sh`）

- 结构复用 `scripts/verify-3661.sh` / `scripts/verify-3656.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3679`；末尾 `verify_lib_finish 3679`；`verify_lib_dirty` 排除 `docs/evidence/3679` 与 `tmp`；支持 `r1` / `r2` / `r3` / `all`；重命令（vitest/eslint/build）经 `HEAVY_RUN`（`heavy-run.sh --scope host`）单条持锁；Node 22 检测缺失 exit 2 不得 PASS。
  - `r1`：`cd frontend-mobile` Node 22 运行 `./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/profile-repair-group-3679.test.jsx`；提取/校验 token：`PROFILE_H5_GROUP_PENDING_QUOTE`、`PROFILE_H5_GROUP_WORKING`、`PROFILE_H5_GROUP_DONE`、`PROFILE_H5_EMPLOYEE_TECH_PENDING_QUOTE`、`PROFILE_WEAPP_GROUP_PENDING_QUOTE`、`PROFILE_WEAPP_GROUP_WORKING`、`PROFILE_WEAPP_GROUP_DONE`、`PROFILE_WEAPP_EMPLOYEE_TECH_PENDING_QUOTE`、`MYREPAIRS_GROUP_PENDING_QUOTE_SELECTED`、`MYREPAIRS_GROUP_WORKING_SELECTED`、`MYREPAIRS_GROUP_DONE_SELECTED`、`NEGATIVE_OLD_FIRST_NONEMPTY`、`NO_GROUP_FIRST_NONEMPTY_PRESERVED`、`INVALID_GROUP_FALLBACK_FIRST_NONEMPTY`、`MANUAL_PICK_NOT_OVERRIDDEN` 均期望 `1`；`GROUP_RENDER_TEST_EXIT` 期望 `0`；写 `docs/evidence/3679/R1-profile-repair-group-render.txt`。
  - `r2`：Node 22 ESLint `--no-ignore -f json` 检查变更源文件（`frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`）统计 `no-undef` 计数；定向 vitest 回归（新 3679 + `scripts/page-smoke/repair-visibility-3656.test.jsx`、`repair-merchant-tech-3613.test.jsx`、`repair-service-complete-photo-3673.test.jsx`、`invite-merge-badge-3087.test.jsx`、`weapp-profile-badge-3087.test.jsx`）；fresh `npm run build:h5` 与 `npm run build:weapp`；wxml 原生 HTML 探针 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 计数必须 0；输出 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`；写 `docs/evidence/3679/R2-mobile-regression-builds.txt`。
  - `r3`：文档静态断言（`grep -q`）：`docs/spec/ui/ui.md` 同时含 `group=pending_quote`、`group=working`、`group=done` 且含 `初始分组`/`首个非空` 语义说明（token `DOC_UI_PROFILE_GROUPS=1`、`DOC_UI_MYREPAIRS_GROUP=1`）；`docs/cases/repair-service.md` 含 `group` 白名单/初始分组与个人中心入口映射（token `DOC_CASE_WORKBENCH_GROUP=1`）；`docs/cases/navigation.md` 含 `group=pending_quote`/`group=working`/`group=done`（token `DOC_NAV_PROFILE_GROUPS=1`）；`DOCS_CHECK_EXIT=0`；写 `docs/evidence/3679/R3-docs-sync.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3679/plan.md`（与本计划评论一致）、`docs/evidence/3679/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`）与 `docs/evidence/3679/pre-ready-3679.json`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 个人中心入口携带目标分组（H5/weapp 纯维修师待报价→pending_quote、维修中→working、已完成→done；员工兼师傅待报价→pending_quote）；`/my-repairs?tab=service&group=...` 多组同时非空时选中对应组；无 group/非法 group 保持首个非空组；用户手动点选后刷新不被覆盖 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/scripts/page-smoke/profile-repair-group-3679.test.jsx` | `bash scripts/verify-3679.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` 渲染 Profile H5 / Profile weapp / MyRepairs） | 六组维修服务单同时非空（R-PQ/R-PP/R-SHIP/R-WORK/R-PRET/R-DONE）；维修师 token + repair_access；路径 `?tab=service&group=pending_quote|working|done`、无 group、`group=bogus`；手动点击「已完成」后点「刷新」；员工兼技师夹具 | 移动端 H5 + weapp 共享 `.jsx`（jsdom 渲染；Profile 双实现分别验证） | H5/weapp 四入口 URL 含对应 `group`；`group=pending_quote|working|done` 时仅显示对应组 code（`R-PQ`/`R-WORK`/`R-DONE`），旧逻辑会选的 `R-PQ`/`R-SHIP` 不可见；无 group 与 `group=bogus` 均显示首个非空组 `R-SHIP`（pending_quote/pending_payment 为空时）；手动点选后刷新仍显示 `R-DONE` 且 `R-WORK` 不可见；15 个行为 token 全为 1，vitest exit 0 | `bash scripts/verify-3679.sh r1` → `docs/evidence/3679/R1-profile-repair-group-render.txt` |
| R2 回归与双端构建：变更源文件 ESLint `no-undef=0`；定向 vitest 回归（新测试 + 角色可见性/工单入口/完成照片/两端个人中心角标测试）通过；fresh `build:h5` 与 `build:weapp` 通过；weapp 产物无原生 HTML 交互/媒体标签 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/scripts/page-smoke/profile-repair-group-3679.test.jsx` | `bash scripts/verify-3679.sh r2`（Node 22：ESLint JSON 统计 `no-undef`；定向 vitest；`npm run build:h5`；`npm run build:weapp`；wxml grep 探针） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | mobile H5 + weapp 构建产物 | `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`；负例：任一非 0、`no-undef>0`、wxml 非 `base.wxml` 命中原生 HTML 标签即 FAIL | `bash scripts/verify-3679.sh r2` → `docs/evidence/3679/R2-mobile-regression-builds.txt` |
| R3 核心/案例文档同步（先文档后代码）：`docs/spec/ui/ui.md` 金刚区入口目标 + §2.9.1 `/my-repairs` 工作台初始分组 + §3.25 #2148 补充；`docs/cases/repair-service.md` 工作台分组/入口映射；`docs/cases/navigation.md` 个人中心金刚区 `group` 目标 | `docs/spec/ui/ui.md`、`docs/cases/repair-service.md`、`docs/cases/navigation.md` | `bash scripts/verify-3679.sh r3`（`grep -q` 静态契约断言） | fix commit 后文档工作树 | 文档（仓库文本） | `docs/spec/ui/ui.md` 含 `group=pending_quote`/`group=working`/`group=done` 与初始分组/首个非空回退语义；`docs/cases/repair-service.md` 含 group 白名单/入口映射/首个非空回退；`docs/cases/navigation.md` 含三入口 group 映射；`DOC_UI_PROFILE_GROUPS=1`、`DOC_UI_MYREPAIRS_GROUP=1`、`DOC_CASE_WORKBENCH_GROUP=1`、`DOC_NAV_PROFILE_GROUPS=1`、`DOCS_CHECK_EXIT=0`；负例：旧「三入口同目标 `/my-repairs?tab=service`、未带 group」描述仍残留或任一 grep 失败即 FAIL | `bash scripts/verify-3679.sh r3` → `docs/evidence/3679/R3-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` 断言 H5/weapp Profile 入口 URL、MyRepairs/TechRepairSections 选组、无/非法 group 回退、手动点选锁定 + 可证伪负例 |
| R2 | command+render | 定向 vitest `render(` 回归 + ESLint（no-undef=0）+ fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针 |
| R3 | command | 文档静态契约断言（`group` 参数、入口映射、回退语义在 ui.md/repair-service.md/navigation.md 同步） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 维修师 token + `repair_access`（service mine）；六组同时非空：pending_quote=`R-PQ`、pending_payment=`R-PP`、shipping=`R-SHIP`、working=`R-WORK`、pending_return=`R-PRET`、done=`R-DONE`；无 group/非法 group 场景使 pending_quote/pending_payment 为空；员工兼技师 roles=`['site_member','repair_technician']` | H5 `Profile`（`MemoryRouter /profile` 点击入口 → `/my-repairs?tab=service&group=...`）、weapp `pages-weapp/Profile`（点击入口断言 `Taro.navigateTo` url）、共享 `MyRepairs`（`MemoryRouter /my-repairs?tab=service&group=...` 渲染 `TechRepairSections`）；runner `bash scripts/verify-3679.sh r1` | `docs/evidence/3679/R1-profile-repair-group-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`GROUP_RENDER_TEST_EXIT=0`；`PROFILE_H5_GROUP_PENDING_QUOTE=1` `PROFILE_H5_GROUP_WORKING=1` `PROFILE_H5_GROUP_DONE=1` `PROFILE_H5_EMPLOYEE_TECH_PENDING_QUOTE=1` `PROFILE_WEAPP_GROUP_PENDING_QUOTE=1` `PROFILE_WEAPP_GROUP_WORKING=1` `PROFILE_WEAPP_GROUP_DONE=1` `PROFILE_WEAPP_EMPLOYEE_TECH_PENDING_QUOTE=1` `MYREPAIRS_GROUP_PENDING_QUOTE_SELECTED=1` `MYREPAIRS_GROUP_WORKING_SELECTED=1` `MYREPAIRS_GROUP_DONE_SELECTED=1` `NEGATIVE_OLD_FIRST_NONEMPTY=1` `NO_GROUP_FIRST_NONEMPTY_PRESERVED=1` `INVALID_GROUP_FALLBACK_FIRST_NONEMPTY=1` `MANUAL_PICK_NOT_OVERRIDDEN=1` | 入口仍跳无 `group` 的 `/my-repairs?tab=service`；`group=working` 时仍显示旧首选 `R-PQ` 或 `R-SHIP`；无 group 时不显示首个非空 `R-SHIP`；非法 group 崩溃/选错组；手动点选「已完成」后点刷新又切回 `R-WORK`；H5 改了 weapp 未改（weapp 对应 token 0）；vitest 非 0 → 对应 token 反向 |
| R2 | fix commit 后干净工作树；Node 22；4 个变更源文件；定向回归 6 个移动端测试；fresh `dist-h5`/`dist-weapp` | `bash scripts/verify-3679.sh r2`（ESLint JSON + 定向 vitest `render(` 回归 + `npm run build:h5` + `npm run build:weapp` + wxml grep 探针） | `docs/evidence/3679/R2-mobile-regression-builds.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/vitest/构建非 0；ESLint `no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke` 或全量后端测试作为行级命令 → 不允许（由批次 gate 承担）；任一 token 不符 |
| R3 | fix commit 后文档文本；`docs/spec/ui/ui.md` 金刚区/§2.9.1/§3.25、`docs/cases/repair-service.md` RS-02/分状态列表、`docs/cases/navigation.md` 关键规则 | `bash scripts/verify-3679.sh r3`（grep 静态契约断言） | `docs/evidence/3679/R3-docs-sync.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_PROFILE_GROUPS=1` `DOC_UI_MYREPAIRS_GROUP=1` `DOC_CASE_WORKBENCH_GROUP=1` `DOC_NAV_PROFILE_GROUPS=1` `DOCS_CHECK_EXIT=0` | ui.md 金刚区仍写三入口同目标无 group 或 §2.9.1/§3.25 缺初始分组/回退说明；repair-service.md 缺入口映射或白名单/回退；navigation.md 缺三入口 group 目标；任一 token 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3679`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 16 个 token；R2 6 个 token；R3 5 个 token）。
- ID set：R1 tokens = `GROUP_RENDER_TEST_EXIT`、`PROFILE_H5_GROUP_PENDING_QUOTE`、`PROFILE_H5_GROUP_WORKING`、`PROFILE_H5_GROUP_DONE`、`PROFILE_H5_EMPLOYEE_TECH_PENDING_QUOTE`、`PROFILE_WEAPP_GROUP_PENDING_QUOTE`、`PROFILE_WEAPP_GROUP_WORKING`、`PROFILE_WEAPP_GROUP_DONE`、`PROFILE_WEAPP_EMPLOYEE_TECH_PENDING_QUOTE`、`MYREPAIRS_GROUP_PENDING_QUOTE_SELECTED`、`MYREPAIRS_GROUP_WORKING_SELECTED`、`MYREPAIRS_GROUP_DONE_SELECTED`、`NEGATIVE_OLD_FIRST_NONEMPTY`、`NO_GROUP_FIRST_NONEMPTY_PRESERVED`、`INVALID_GROUP_FALLBACK_FIRST_NONEMPTY`、`MANUAL_PICK_NOT_OVERRIDDEN`；R2 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`；R3 tokens = `DOC_UI_PROFILE_GROUPS`、`DOC_UI_MYREPAIRS_GROUP`、`DOC_CASE_WORKBENCH_GROUP`、`DOC_NAV_PROFILE_GROUPS`、`DOCS_CHECK_EXIT`。
- language：用户/接口中文文案逐字断言「待报价」「维修中」「已完成」「已寄出·待收货」「未带 group 的旧入口」；文档断言使用中文/路径原词（`group=pending_quote` / `group=working` / `group=done` / `初始分组` / `首个非空`）。
- derived values：`group` 白名单六键 `pending_quote` / `pending_payment` / `shipping` / `working` / `pending_return` / `done`；选中组可见 code 精确为 `R-PQ`（pending_quote）、`R-WORK`（working）、`R-DONE`（done）；无/非法 group 且前两组为空时首个非空 code 为 `R-SHIP`；布尔 token 为 1/0；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：H5/weapp 个人中心入口与 MyRepairs 状态网格 chip 标签顺序保持既有；`R-WORK` 与 `R-DONE` 的手动点选+刷新断言成对出现。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3679` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3679.sh r1` | `docs/evidence/3679/R1-profile-repair-group-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`GROUP_RENDER_TEST_EXIT=0` `PROFILE_H5_GROUP_PENDING_QUOTE=1` `PROFILE_H5_GROUP_WORKING=1` `PROFILE_H5_GROUP_DONE=1` `PROFILE_H5_EMPLOYEE_TECH_PENDING_QUOTE=1` `PROFILE_WEAPP_GROUP_PENDING_QUOTE=1` `PROFILE_WEAPP_GROUP_WORKING=1` `PROFILE_WEAPP_GROUP_DONE=1` `PROFILE_WEAPP_EMPLOYEE_TECH_PENDING_QUOTE=1` `MYREPAIRS_GROUP_PENDING_QUOTE_SELECTED=1` `MYREPAIRS_GROUP_WORKING_SELECTED=1` `MYREPAIRS_GROUP_DONE_SELECTED=1` `NEGATIVE_OLD_FIRST_NONEMPTY=1` `NO_GROUP_FIRST_NONEMPTY_PRESERVED=1` `INVALID_GROUP_FALLBACK_FIRST_NONEMPTY=1` `MANUAL_PICK_NOT_OVERRIDDEN=1` | 同左 | 入口 URL 缺 `group`；`group=working` 仍选 `R-PQ`/`R-SHIP`；无/非法 group 不选首个非空 `R-SHIP`；手动点选后被刷新覆盖；仅改 H5 未改 weapp；vitest 非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3679.sh r2` | `docs/evidence/3679/R2-mobile-regression-builds.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | 任一 ESLint/vitest/构建非 0；`no-undef>0`；`dist-weapp` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke`/全量后端测试为行级命令 → 不允许（由批次 gate 承担）；任一 token 不符 | dev |
| R3 | `bash scripts/verify-3679.sh r3` | `docs/evidence/3679/R3-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_PROFILE_GROUPS=1` `DOC_UI_MYREPAIRS_GROUP=1` `DOC_CASE_WORKBENCH_GROUP=1` `DOC_NAV_PROFILE_GROUPS=1` `DOCS_CHECK_EXIT=0` | 同左 | ui.md 保留旧无 group 三入口同目标或缺少初始分组/回退说明；repair-service.md/navigation.md 缺映射；任一 token 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3679/R1-profile-repair-group-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3679/R2-mobile-regression-builds.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3679/R3-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 点个人中心「维修中」进入维修页却选中「已寄出·待收货」 | 存在 shipping 非空服务单（如 CF8295），当前入口 URL 未带目标 group | 入口硬编码 `/my-repairs?tab=service`；工作台默认选首个非空组且 shipping 先于 working | 既有测试只有 pending_quote 单组非空，未覆盖多组同时非空 | H5 `Profile.jsx` 与 weapp `pages-weapp/Profile.jsx` 全部维修入口；`MyRepairs` 内联工作台与 `TechRepairWorkbench` 独立页复用同一组件 | 共享组件 `TechRepairSections` 接受 `initialGroup` + 两端入口传 `group` 查询参数 | R1 `MYREPAIRS_GROUP_WORKING_SELECTED=1` 且 `NEGATIVE_OLD_FIRST_NONEMPTY=1`（旧实现得 0） | 多组同时非空 render 夹具固化；ui.md/repair-service.md/navigation.md 同步 group 语义 |
| 点「待报价」入口落到其他状态组（shipping/working） | pending_quote 为空或存在更靠前非空组 | 同上，待报价入口未带 `group=pending_quote` | 未断言入口 URL 与落地选中组的一致性 | H5/weapp `Profile.jsx` 纯维修师入口；员工兼师傅待报价入口 | H5/weapp 入口统一补 `group=pending_quote` | R1 `PROFILE_H5_GROUP_PENDING_QUOTE=1`、`PROFILE_WEAPP_GROUP_PENDING_QUOTE=1`、`MYREPAIRS_GROUP_PENDING_QUOTE_SELECTED=1` | 入口 URL 机器断言 + 两端同批测试 |
| 点「已完成」入口落到其他非空状态组 | done 非空但 pending_quote/shipping 也非空 | 入口未带 `group=done`，默认首个非空组覆盖用户入口意图 | 无多组同时非空 done 入口用例 | H5/weapp `Profile.jsx` 已完成入口；`MyRepairs` 状态网格 | 入口补 `group=done`；`TechRepairSections` 白名单识别 done | R1 `PROFILE_H5_GROUP_DONE=1`、`PROFILE_WEAPP_GROUP_DONE=1`、`MYREPAIRS_GROUP_DONE_SELECTED=1` | 入口→目标组映射 token 纳入合同 |
| 只修 H5 后 weapp 真机问题复发（双实现漂移） | H5 `Profile.jsx` 与 weapp `pages-weapp/Profile.jsx` 各自维护入口 | weapp 独立页未同步参数，测试只覆盖单端 | 无 weapp Profile 入口跳转 render 测试 | `pages-weapp/Profile.jsx`、`pages-weapp/my-repairs` 页面壳、weapp `useSearchParams` stub | 双端同批修改入口 URL；weapp 测试断言 Taro.navigateTo 完整 URL | R1 `PROFILE_WEAPP_GROUP_*` 四个 token 全 1 | 双端入口均纳入 R1 与 h5-weapp 差异核对记录 |
| 用户手动点「已完成」后被刷新/排序/操作后重取切回初始组 | 入口带 group=working，用户点选其它组后触发 `fetchLists` | 若不检查 `userPickedRef` 就在每次 fetchLists 重新套用 `initialGroup`，会覆盖用户点选 | 既有无「手动点选 + 刷新」断言 | `TechRepairSections` 所有触发 `fetchLists` 的路径（排序、刷新、报价/加价/完成成功后重取） | `initialGroup` 应用放在 `!userPickedRef.current` 守卫内，手动点选置 true | R1 `MANUAL_PICK_NOT_OVERRIDDEN=1`（旧/错误实现得 0） | 保持 `userPickedRef` 单点保护并新增刷新回归用例 |
| 直接进入 `/my-repairs`（无 group）回归为错误默认组 | 用户从底部维修 tab、消息通知、会员中心等进入且无 group 参数 | 若用空字符串覆盖首个非空逻辑或默认硬编码 pending_quote | 原有无参数默认测试只用 single pending_quote 夹具，未覆盖 shipping 先于 working | `BottomNav`、`MessageDetail`、`MembershipCenter`、顾客维修记录、`profile` 其它入口 | `TechRepairSections` 无/非法 group 回退原 `firstNonEmpty` 六组顺序 | R1 `NO_GROUP_FIRST_NONEMPTY_PRESERVED=1` 且 `INVALID_GROUP_FALLBACK_FIRST_NONEMPTY=1` | 明确无参数回退路径并用 shipping+working 夹具锁定 |
| 手写/旧深链传入未知 `group`（拼写错误或旧值）导致空白/异常 | URL `?group=bogus` 或 `group=` 空值 | 若直接 `setActiveGroup(requested)` 不做白名单校验，会选中不存在组并渲染空列表或 fallback 错误 | 无非法参数负例测试 | 外部分享链接、旧消息链接、手滑参数 | `REPAIR_GROUP_KEYS.includes(requested)` 白名单校验，非法回退首个非空组 | R1 `INVALID_GROUP_FALLBACK_FIRST_NONEMPTY=1` | 白名单常量与 groupDefs 键一致；非法值测试固化 |
| 员工兼师傅点击「待报价」仍落到首个非空组 | `site_member` + `repair_technician` 角色点击员工金刚区第 5 项「待报价」 | 该分支独立于 `isPureTech`，修改时易漏 | 既有 Profile 测试未断言员工兼师傅入口 URL | H5 `Profile.jsx:432` 与 weapp `pages-weapp/Profile.jsx:540` 员工兼师傅分支 | 两端该入口同步补 `group=pending_quote` | R1 `PROFILE_H5_EMPLOYEE_TECH_PENDING_QUOTE=1`、`PROFILE_WEAPP_EMPLOYEE_TECH_PENDING_QUOTE=1` | 两个实现分支都纳入入口 URL 参数化断言 |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3679 正文与 Owner 2026-12-21 预生产复测（1.0.142 / 小程序 `1.0.142-dev`，维修师 `tech1218`，shipping 服务单 `CF8295`）；② 入口实现 = `frontend-mobile/src/pages/Profile.jsx:371,378,384,432`（H5 共享）与 `frontend-mobile/src/pages-weapp/Profile.jsx:486,493,499,540`（weapp）；③ 工作台选组/手动点击守卫 = `frontend-mobile/src/components/TechRepairSections.jsx:67-68,110-115,387-395,418-424`；④ query 读取 = `frontend-mobile/src/pages/MyRepairs.jsx:3,87,214,394` 与 `frontend-mobile/src/stubs/react-router-dom.js:39-54`；⑤ 导航 query 保留 = `frontend-mobile/src/pages/Profile.jsx:147-161`、`frontend-mobile/src/platform/navigation.js:56-78`、`frontend-mobile/src/pages-weapp/Profile.jsx:89-95`；⑥ 文档真值 = `docs/spec/ui/ui.md:759-765,1370-1395,3625`、`docs/cases/repair-service.md:75,268`、`docs/cases/navigation.md:73`；⑦ 既有证据框架 = `scripts/verify-lib.sh`（provenance + contract reconciliation）与 `scripts/verify-3661.sh` / `scripts/verify-3656.sh` 的 runner 结构；⑧ 测试框架 = `frontend-mobile/vitest.config.js`（jsdom + `scripts/page-smoke/**/*.test.jsx`）。
- **差异核对（开工即做）**：`git fetch origin --prune`；核对 `git rev-parse HEAD` 与 `origin/develop` 一致（本轮基线 `6bd782e16`）；`git log --oneline -5 origin/develop -- frontend-mobile/src/pages/Profile.jsx frontend-mobile/src/pages-weapp/Profile.jsx frontend-mobile/src/pages/MyRepairs.jsx frontend-mobile/src/components/TechRepairSections.jsx`；`git grep -n "my-repairs?tab=service" origin/develop -- frontend-mobile/src/pages/Profile.jsx frontend-mobile/src/pages-weapp/Profile.jsx`；若同区域已被他人改动或基线与上述行号/结构不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/ui/ui.md` 金刚区/§2.9.1/§3.25 仍写无 group 目标与单一「首个非空组」默认（本单 R3 修订）；`docs/cases/repair-service.md` RS-02/分状态列表未写 `group` 初始分组（本单 R3 补）；`docs/cases/navigation.md` 金刚区规则未写 group 目标（本单 R3 补）；`docs/spec/api/api.md` 无 API 变化不改；`docs/spec/features.md` 无相关条目不改；`docs/cases/h5-weapp-differences.md` 核对后无需新增（H5/weapp 均传同样 `group` 参数，共享 `MyRepairs`/`TechRepairSections` 行为等价；现有 C3 双实现页记录保留）。
- **端点表（Endpoint Table Rule）**：本单不新增/不修改 API 调用或路由注册，无 `METHOD /api/...` 端点引用；`api-path-check` 内联核对：仅修改客户端导航 query 字符串，未触达 `apiFetch`/`env.apiBaseUrl`/后端 handler，无 `/api/api` 双前缀或缺失前缀风险。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint`），未运行 `node`、`npm`、`vitest`、`eslint`、`make`、全量 pre-ready、未创建 worktree；selector 输出见头部，未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 不执行真实微信原生渲染；R1 使用真实 `render(`/`fireEvent` 验证共享 JSX DOM 行为与跳转 URL，R2 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；真实真机/预生产复测归 accept 后人工验收清单（部署侧项，不在本单运行）。
- **数据初始化/执行顺序**：先更新文档（`docs/spec/ui/ui.md` → `docs/cases/repair-service.md` → `docs/cases/navigation.md`）→ 改共享 `TechRepairSections.jsx`（`initialGroup` + 白名单 + 守卫内选组）→ 改 `MyRepairs.jsx` 传 `initialGroup` → 改 H5 `Profile.jsx` 四入口 → 改 weapp `pages-weapp/Profile.jsx` 四入口 → 新增 `profile-repair-group-3679.test.jsx` → 新增 `scripts/verify-3679.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3679.sh all` 生成 R1–R3 产物 → 生成 `docs/evidence/3679/plan.md` / `evidence.json` / `pre-ready-3679.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 初始分组参数名固定 `group`（不是 `tab`/`status`），白名单六键 `pending_quote` / `pending_payment` / `shipping` / `working` / `pending_return` / `done`；显式白名单 group 首次加载选中该组（即使为空）；无 group、空值或非法值回退既有首个非空组顺序（`pending_quote → pending_payment → shipping → working → pending_return → done`，全空回退 `pending_quote`） | Architect（依据 Issue「通过路由参数（如 `/my-repairs?tab=service&group=working`）传递初始分组」与 #2148 既有行为保持） | 已锁定：R1 `MYREPAIRS_GROUP_*_SELECTED=1`、`NEGATIVE_OLD_FIRST_NONEMPTY=1`、`NO_GROUP_FIRST_NONEMPTY_PRESERVED=1`、`INVALID_GROUP_FALLBACK_FIRST_NONEMPTY=1` | 无 |
| D2 入口范围：H5 `Profile.jsx` 与 weapp `pages-weapp/Profile.jsx` 均更新纯维修师三入口（待报价→`pending_quote`、维修中→`working`、已完成→`done`）与员工兼师傅「待报价」入口（→`pending_quote`）；顾客「维修记录」/其它入口与 `BottomNav`/`TechList` 不改 | Architect（依据 Issue 根因定位与双端一致性要求） | 已锁定：R1 四个 H5 token、四个 weapp token 全为 1 | 无 |
| D3 用户手动点选状态格后不再被自动切换覆盖（含刷新、排序、操作后 `fetchLists` 重取）；`initialGroup` 仅作用于首次加载守卫内的初始选择 | Architect（依据 Issue「用户手动点击其他状态格后不再被自动切换覆盖」与 #2148 语义） | 已锁定：R1 `MANUAL_PICK_NOT_OVERRIDDEN=1` | 无 |
| D4 共享组件边界：`TechRepairSections` 新增可选 `initialGroup` prop 默认空串；`MyRepairs` 从共享 `useSearchParams()` 读取 `group` 传入；weapp 页面壳 `pages-weapp/my-repairs/index.tsx` 与 `TechRepairWorkbench` 独立页不改（后者无 prop 保持原行为）；不改 `tab` 选择逻辑、不改任何后端/API/DB/迁移 | Architect（依据 Issue「H5/weapp 共享」与最小改动范围） | 已锁定：Out of Scope 逐项列出；Files 只列受影响文件 | 无 |
| D5 标签/检查模块与证据运行方式：`WARN:CHECK_UNKNOWN_TAG status:todo`/`size:S` 登记为流程/规模标签；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`；被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；R1–R3 各自单行命令 `bash scripts/verify-3679.sh rN`，重命令经 `heavy-run.sh --scope host` 持锁；Node 22 缺失 exit 2 不得 PASS；analyze 阶段 light 边界 | Architect | 已登记；无未知业务标签 | 无 |
| D6 标注权威：本单无既有断言语义翻转（无 group 时历史首个非空组语义保持；新增 `group` 显式选择为 `target_semantics`，无 group 历史行为为 `historical_baseline` 且保持兼容）；不修改既有测试断言语义，仅新增 3679 测试文件 | Architect（依据 Issue 期望「直接进入 `/my-repairs`（无 group）仍保留当前首个非空组默认逻辑」） | 已锁定：R1 `NO_GROUP_FIRST_NONEMPTY_PRESERVED=1` 与 `MANUAL_PICK_NOT_OVERRIDDEN=1` | 无 |

## Out of Scope

- 不修改任何后端 Handler/Service/Model/路由/数据库表/迁移（`backend/**` 无变更）；不新增/修改 API 端点；不改 `POST/GET` 请求参数或响应结构。
- 不改 `TechRepairWorkbench` 独立页 `frontend-mobile/src/pages/TechRepairWorkbench.jsx`（不读取 `group` 参数，保持无 prop 原行为）；不改 `pages-weapp/my-repairs/index.tsx` 页面壳。
- 不改顾客入口（`Profile` 顾客「维修记录」`/my-repairs`）、`BottomNav`、`TechList`、`MessageDetail`、`MembershipCenter` 等其它 `/my-repairs` 链接；不改 `/my-repairs?tab=service|legacy` 的 Tab 归一化逻辑（#3613/#3656 保持）。
- 不改工作台六组 chip 标签/顺序/颜色/计数逻辑，不改服务单列表 API 查询（六组 `scope=mine&status=...` 请求不变），不改 `fetchLists` 错误/空态处理。
- 不新增原生 HTML 标签、不改 `ImageUploader`/`SegmentedTabs`/样式文件、不改 `tech-repair-workbench` 路由。
- 不改 `docs/cases/h5-weapp-differences.md`（无新增可接受差异；现存 C3 双实现页保持）；不改 `docs/topics/iam/iam.md`（symlink）；不改 `docs/spec/api/api.md` 与 `docs/spec/features.md`（无相关契约/功能变化）。
- 不运行全量 `npm run smoke` / 全量后端测试作为行级证据（全量回归由批次 gate 承担）；不执行预生产部署、真机/H5 人工复测（accept 后人工验收清单另行）；不修改与本单无关的既有测试断言。

### Workload

- Size: S
- Basis: 移动端 4 个源文件（`TechRepairSections.jsx` +1 prop/白名单，`MyRepairs.jsx` +1 prop 透传，H5/weapp `Profile.jsx` 各 4 处 URL 补齐）+ 1 个新 page-smoke 测试 + 1 个证据 runner（3 行合同）+ 3 个证据产物 + 3 份文档同步 + plan/evidence/pre-ready 文件；无后端改动、无迁移、无新增页面/端点/组件
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/components/TechRepairSections.jsx`
- `frontend-mobile/src/pages/MyRepairs.jsx`
- `frontend-mobile/src/pages/Profile.jsx`
- `frontend-mobile/src/pages-weapp/Profile.jsx`
- `frontend-mobile/scripts/page-smoke/profile-repair-group-3679.test.jsx`
- `scripts/verify-3679.sh`
- `docs/spec/ui/ui.md`
- `docs/cases/repair-service.md`
- `docs/cases/navigation.md`

证据产物：

- `docs/evidence/3679/plan.md`
- `docs/evidence/3679/R1-profile-repair-group-render.txt`
- `docs/evidence/3679/R2-mobile-regression-builds.txt`
- `docs/evidence/3679/R3-docs-sync.txt`
- `docs/evidence/3679/evidence.json`
- `docs/evidence/3679/pre-ready-3679.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

