## Accepted Plan (Rev 1)

Issue: #3571 — [Follow-up] 移动端员工入口未按 #3568 管理角色边界收口
Checks-Index: v1

Tags: code:js, frontend-ux, doc, followup:acceptance

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,followup:acceptance,size:M" --files "frontend-mobile/src/utils/businessRole.js,frontend-mobile/src/hooks/useInventoryManagerRole.js,frontend-mobile/src/pages/StaffInstruments.jsx,frontend-mobile/src/pages/StaffInstrumentForm.jsx,frontend-mobile/src/pages/StaffInstrumentDetail.jsx,frontend-mobile/src/pages/InstrumentLossManage.jsx,frontend-mobile/src/pages/InstrumentLossRegister.jsx,frontend-mobile/src/pages/InstrumentLossDetail.jsx,frontend-mobile/scripts/page-smoke/staff-instrument-role-3571.test.jsx,frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx,frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx,frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx,scripts/verify-3571.sh,docs/spec/permissions.md,docs/spec/ui/ui.md,docs/cases/instrument.md,docs/evidence/3571/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `followup:acceptance` / `size:M` 为流程/规模标签，非任务特征（登记于 Decision Lock D-5）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码阅读），未运行 go/npm/make/全量 pre-ready，未创建 worktree；渲染、构建与 ESLint 证据由 `/work` 在 heavy 结点生成。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/permissions.md`、`docs/spec/ui/ui.md` 与用例 `docs/cases/instrument.md`；详见 `## Core Update`。

## 现状核对（只读，baseline `origin/develop` @ `316070f92`；#3568 方案位于未合并分支 `origin/issue-3568`）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | 移动端员工乐器列表 `StaffInstruments.jsx` 的「丢失 / 恢复」按钮无任何角色门控，直接跳 `/instrument-loss-manage`（H5）或 `/pages-weapp/instrument-loss-manage/index`（weapp）；仅右下角新增按钮按 `permission_mapping` 的 `instrument:create` 位门控 | `frontend-mobile/src/pages/StaffInstruments.jsx:113-124,198-214` |
| 2 | `StaffInstrumentForm.jsx` 渲染「租金设置」块（第一阶梯日均价、物流费、押金、逾期日费）且提交 `base_daily_rate` 与 `pricing`（由四个价格字段构造）到 `POST /api/instruments`；`loadData` 已调用 `GET /api/users/me` 取 `site_id`，但未使用返回的 `business_role` | `frontend-mobile/src/pages/StaffInstrumentForm.jsx:30-39,42-59,165-183,328-350` |
| 3 | `StaffInstrumentDetail.jsx` 始终渲染「租赁设置」价格块，`pricingInfo.daily_rent || instrument.base_daily_rate || 0` 在非管理角色响应省略价格字段时回落显示 `¥0.00`；详情动作条仍按既有 `permission_mapping` 门控 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx:287-320,412-477` |
| 4 | 丢失三页（管理列表 / 登记 / 详情）无角色门，直接进入即请求 `GET /api/instrument-loss`、`POST /api/instruments/:id/lost`、`GET /api/instrument-loss/:id`、`POST /api/instruments/:id/restore`；无权限时只有后端 403，前端无明确无权限态 | `frontend-mobile/src/pages/InstrumentLossManage.jsx:58-90,98-106`；`frontend-mobile/src/pages/InstrumentLossRegister.jsx:101-132,208-230`；`frontend-mobile/src/pages/InstrumentLossDetail.jsx:61-115,220-263` |
| 5 | 移动端没有业务角色判据/缓存/请求 hook（无 `business_role` 引用），现有门控只读 `user_cus_perm` 位图；后端 `GET /api/users/me` 已返回权威 `business_role`（`middleware.GetBusinessRole`），PC 端唯一定义见 `frontend-pc/src/utils/businessRole.js` | `git grep -n business_role -- frontend-mobile/src` 无命中；`backend/handlers/user_staff.go:1918-1923,1970-1975`；`frontend-pc/src/utils/businessRole.js:1-115` |
| 6 | #3568 已在 `origin/issue-3568` 收口后端：`RequireRole("ADMIN","OWNER","site_admin")` 加在丢失/恢复/台账/定价/导入/库存管理路由；`CreateInstrument`/`UpdateInstrument` 对非管理角色携带价格字段返回 `403/40300`；列表/详情对非管理省略价格字段；但该分支尚未合并到 `origin/develop`（`status:rejected`，待 fixreview），本单为依赖它的移动端后续验收缺口 | `git show origin/issue-3568:backend/main.go`（404-408 行守卫）；`git show origin/issue-3568:backend/handlers/instrument.go`（300、624 行价格写守卫）；`git show origin/issue-3568:backend/middleware/inventory_role.go`；#3568 Round 1 Audit 的 `Acceptance Gaps (split out)` |
| 7 | 修改 `/users/me` 角色判定会影响既有 page-smoke 夹具：`instrument-loss-2615.test.jsx`、`h5-scroll-loss-3375.test.jsx`、`scroll-pagination-3372.test.jsx` 的 fetch stub 对 `/users/me` 返回通用空对象，无 `business_role`，新守卫下会被判非管理角色 → 必须以 `business_role: "site_admin"` 适配；`staff-instrument-detail-3229.test.jsx`、`staff-instrument-path-param-3389.test.jsx`、`h5-path-param-routes-3390.test.jsx` 的 `/users/me` 桩无业务角色但不涉及价格块断言，回归即可 | `frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx:68-80,94-100`；`frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx:112-122,129-140`；`frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx:76-90,218-238`；`frontend-mobile/scripts/page-smoke/staff-instrument-detail-3229.test.jsx:59-67`；`frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx:66-75` |
| 8 | 移动端路由注册已存在：H5 `App-H5.jsx` 注册 `/staff/instruments`、`/staff/instrument/new`、`/staff/instrument`、`/instrument-loss-manage`、`/instrument-loss-register`、`/instrument-loss-detail`；weapp `app.config.ts` 注册对应 `pages-weapp/*` 与 `pages/*` 薄壳；本次不新增路由 | `frontend-mobile/src/App-H5.jsx:303-320`；`frontend-mobile/src/app.config.ts:53-55,93-95`；`frontend-mobile/src/pages-weapp/{staff-instruments,staff-instrument-form,staff-instrument-detail,instrument-loss-manage,instrument-loss-register,instrument-loss-detail}/index.tsx` |
| 9 | 移动端现有 page-smoke 使用 vitest + jsdom + `@testing-library/react`，`frontend-mobile/vitest.config.js` include `scripts/page-smoke/**/*.test.jsx`；`taro-shim.js` 将 `View/Text/Button/Input/Image` 映射为 DOM 元素，可用真实 `render(`/`fireEvent`/`waitFor` 验证类型条件与表单提交载荷 | `frontend-mobile/vitest.config.js:17-27`；`frontend-mobile/src/taro-shim.js:4-9,100-137`；`frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx:11-18` |

## 变更设计（实现前锁定）

### D1 移动端业务角色判据与权威来源（单一 owner，fail-closed）

- 新增 `frontend-mobile/src/utils/businessRole.js`：
  - `INVENTORY_MANAGER_ROLES = Object.freeze(['merchant_admin', 'site_admin'])`（唯一白名单，与 #3568 后端 `middleware.InventoryManagerRoles` / PC `INVENTORY_MANAGER_ROLES` 对偶）。
  - `normalizeBusinessRole(raw)`：仅字符串才处理，trim + lowercase；其余返回 `''`。
  - `isInventoryManagerRole(raw)`：严格白名单命中才 `true`；空、`null`/`undefined`、未知值、`site_member`、`merchant_staff`、`repair_technician`、`customer`、`system_admin`、`platform_staff` 一律 `false`（fail-closed）。
  - 页面禁止各自比较 `merchant_admin` / `site_admin` 字面量，必须复用该模块。
- 新增 `frontend-mobile/src/hooks/useInventoryManagerRole.js`：
  - 在 `useEffect` 中调用 `GET /api/users/me`（`apiFetch(`${env.apiBaseUrl}/users/me`)`），仅在 `result.code === 20000` 时取 `result.data?.business_role`；网络异常/非 20000/字段缺失 → `role = ''`（fail-closed，不是管理员）。
  - 返回 `{ role, loading, isInventoryManager }`；初始 `role = null`、`loading = true`、`isInventoryManager = false`（未解析前按非管理角色隐藏）；卸载后忽略异步结果。
  - **禁止**用 JWT `role`/`oid`/`tid`/`fn_roles` 或 `user_cus_perm` 位图本地推导业务角色（#2686 D1/D2：权威只来自 `GET /api/users/me` 的 `business_role`）；**禁止**跨会话缓存业务角色到 storage/localStorage（避免账号切换后旧管理员角色残留）。

### D2 员工乐器入口与丢失三页收口

- `frontend-mobile/src/pages/StaffInstruments.jsx`：使用 `useInventoryManagerRole()`；仅 `isInventoryManager === true` 渲染「丢失 / 恢复」按钮并允许跳转到丢失台账；非管理角色不渲染该按钮、无对应点击入口。分类筛选与右下角新增按钮（`instrument:create` 位图门控）语义保持不变。
- `frontend-mobile/src/pages/InstrumentLossManage.jsx`、`InstrumentLossRegister.jsx`、`InstrumentLossDetail.jsx`：均使用 `useInventoryManagerRole()`：
  - `loading === true`：显示既有加载态，不发起丢失相关业务请求。
  - `isInventoryManager === false`：渲染终止态 `无权限访问该页面`（`data-testid="loss-no-permission"`），不渲染表单/台账/恢复控件，且**不发起** `GET /api/instrument-loss`、`GET /api/instrument-loss/:id`、`POST /api/instruments/:id/lost`、`POST /api/instruments/:id/restore` 或 `/instruments?sn=` 搜索请求。
  - `isInventoryManager === true`：保持既有行为（列表 `useDidShow` 刷新与触底分页、登记页 SN 检索+校验+提交、详情页展示+恢复表单+已恢复留痕）。角色解析后由 effect 触发首次加载，避免 `useDidShow` 首帧捕获 loading 而永不加载。
- 既有 back/nav 行为与文案不变；非管理角色不显示「该功能请在 H5 端使用」等错误替代，而是统一明确无权限终止态。

### D3 新建乐器表单价格输入与提交载荷门控

- `frontend-mobile/src/pages/StaffInstrumentForm.jsx`：使用 `useInventoryManagerRole()`：
  - 仅 `isInventoryManager === true` 渲染「租金设置」整块（第一阶梯日均价、物流费、押金、逾期日费四个输入控件）；非管理角色整块不渲染（DOM 无该区块与价格占位符）。
  - `handleSubmit` 构造请求体时，仅管理角色包含 `base_daily_rate` 与 `pricing`（`pricing` 仅当存在价格字段时构造）；非管理角色请求体**不得包含** `base_daily_rate`、`pricing`、`deposit`、`shipping_fee`、`overdue_daily_fee` 任一价格键，且保留 `sn`/`name`/`category_id`/`site_id`/`level_id`/`description`/`images`/`poster`/`properties` 等非价格字段不变。
  - 管理角色提交行为与既有完全一致（价格字段仍可落库）；表单初始化、图片上传、SN 校验等不变。

### D4 员工乐器详情租赁设置门控

- `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`：使用 `useInventoryManagerRole()`；仅 `isInventoryManager === true` 渲染「租赁设置」价格块（日租金/押金/物流费/逾期日费）；非管理角色整块不渲染，不计算/不显示 `¥0.00` 兜底价格。
- 基础信息、图片、`LeaseInfo`、操作记录、动作条（既有 cusPerm 门控）、无权限/不存在/加载态保持既有行为；管理角色详情展示保持与旧版一致。

### D5 测试与证据（render 为主，静态仅限文档与路由接线）

- 新增 `frontend-mobile/scripts/page-smoke/staff-instrument-role-3571.test.jsx`（vitest jsdom，真实 `render(` + `fireEvent` + `waitFor`/`screen`，token 走 `process.stdout`）：
  - R1：`INVENTORY_MANAGER_ROLES` 恰为两项；`isInventoryManagerRole` 真值表（大小写/空格、`site_member`/`merchant_staff`/`repair_technician`/`customer`/`system_admin`/`platform_staff`/空/未知 → false）；hook 权威测试：JWT `role=ADMIN`/`OWNER` 但 `/users/me` 返回 `business_role=site_member` → 判非管理；JWT `role=STAFF` 但 `/users/me` 返回 `business_role=site_admin` → 判管理（证明不靠 JWT 推导）。
  - R2：`StaffInstruments` 非管理无「丢失 / 恢复」按钮、管理有；丢失三页非管理渲染 `loss-no-permission` 且 forbidden API 请求计数 0；管理渲染列表行/登记表单/详情恢复入口且对应 API 被调用。
  - R3：`StaffInstrumentForm` 非管理无「租金设置」/无价格输入；填写 SN+选择分类并点击「创建乐器」后捕获 `POST /api/instruments` 请求体，断言 `FORM_MEMBER_SUBMIT_POSTED=1` 且无 `base_daily_rate`/`pricing`；管理可见价格块。
  - R4：`StaffInstrumentDetail` 非管理（即使夹具包含价格字段）无「租赁设置」、无 `¥0.00` 兜底且基础信息/SN 正常渲染；管理可见「租赁设置」并显示价格；测试内置可证伪负例（naive 恒显示控件/naive 恒提交价格字段）确保断言非恒真。
- 更新既有夹具（只补 `/users/me` 的权威 `business_role: "site_admin"` 响应，不改原断言语义）：`frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx`、`frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`（仅丢失记录测试 stub）。
- 新增 `scripts/verify-3571.sh`（source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3571`，末行 `verify_lib_finish 3571`，支持 `r1..r6`，重命令经 `heavy-run.sh --scope host` 单条持锁，产物仅写 `docs/evidence/3571/R*.txt`）：
  - r1：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/staff-instrument-role-3571.test.jsx -t "R1"`（或同文件过滤执行）+ token 断言；r2/r3/r4 同理按 describe 过滤或同一新测试文件分 token 段；实现上允许 r1-r4 各自运行指定测试用例并只断言对应 token。
  - r5：静态结构断言（路由注册、页面 shell 存在、源码守卫接线、hook/util 接线、文档锚点）与负例（缺守卫/旧未限定文案 → 0）。
  - r6：Node 22 运行变更文件 ESLint（`no-undef=0` 且 exit 0）、`build:h5`、`build:weapp` + weapp 原生 HTML 探针、定向 vitest（新测试 + 3 个更新夹具 + 既有员工乐器详情回归 `staff-instrument-detail-3229.test.jsx`、`staff-instrument-path-param-3389.test.jsx`）；不跑全量 `npm run smoke` / 全量后端口径（由 Gate-Board #2450 承担）。
- 证据产物固定：R1 `docs/evidence/3571/R1-role-authority.txt`、R2 `docs/evidence/3571/R2-staff-loss-role-guards.txt`、R3 `docs/evidence/3571/R3-form-price-gate.txt`、R4 `docs/evidence/3571/R4-detail-price-gate.txt`、R5 `docs/evidence/3571/R5-docs-routes-static.txt`、R6 `docs/evidence/3571/R6-mobile-build-regression.txt`；`docs/evidence/3571/evidence.json` 与 `docs/evidence/3571/pre-ready-3571.json` 由 `/work` 生成。

### D6 文档口径同步（Core Update）

见 `## Core Update`；统一写明移动端按 #3568 管理角色边界收口：丢失/恢复入口与丢失台账仅 `merchant_admin`/`site_admin`，非管理角色直达显示无权限；新建乐器表单非管理隐藏价格输入且不提交价格字段；员工乐器详情非管理隐藏租赁设置价格块；角色来源为 `GET /api/users/me` 的 `business_role`。

## Core Update

[Core Update Required] —— 本单是 #3568 管理角色边界在移动端的闭环，同步权限矩阵、UI 规格与乐器用例；不改变 #3568 后端/PC 口径。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/permissions.md` | §4.4 仅记录库存监控 PC 白名单与迁移；未说明移动端员工入口的丢失/价格门控 | 在权限矩阵/端点权限与 §4.4（若 #3568 已合入则追加在其后）补充移动端口径：员工端 `StaffInstruments` 仅 `merchant_admin`/`site_admin` 显示「丢失 / 恢复」；丢失三页（`/instrument-loss-manage`、`/instrument-loss-register`、`/instrument-loss-detail`）非管理角色直达显示「无权限访问该页面」且不发丢失 API 请求；`StaffInstrumentForm` 非管理隐藏租金设置且 `POST /api/instruments` 不提交 `base_daily_rate`/`pricing`；`StaffInstrumentDetail` 非管理隐藏租赁设置价格块不显示 `¥0.00`；业务角色权威来源 `GET /api/users/me` 的 `business_role`，可管理白名单 `merchant_admin`/`site_admin` | 权限文档与移动端可观察行为一致，防止后续回退 |
| `docs/spec/ui/ui.md` | §3.26 丢失三页与移动端员工页面未注明管理角色限制；§2.5a/员工乐器页仅有路由清单 | 在员工乐器页面说明（`StaffInstruments.jsx`/`StaffInstrumentForm.jsx`/`StaffInstrumentDetail.jsx`）与 §3.26 丢失三页补充：① 丢失入口与丢失三页仅管理角色可见/可用，非管理直达显示「无权限访问该页面」（testid `loss-no-permission`）且不调用丢失 API；② 非管理新建表单隐藏「租金设置」且不提交价格字段；③ 非管理详情隐藏「租赁设置」价格块（不渲染 ¥0.00 兜底）；④ 角色判据唯一来源为 `utils/businessRole.js::isInventoryManagerRole` + `hooks/useInventoryManagerRole.js`（`GET /api/users/me` 的 `business_role`，fail-closed，无本地持久化） | UI 规格对移动端角色边界可判定 |
| `docs/cases/instrument.md` | I-00 记录 PC 管理入口/字段可见性，未记录移动端员工端收口 | 在 I-00 或移动端员工乐器相关段落补充：移动端员工端仅管理角色（`merchant_admin`/`site_admin`）可见丢失/恢复入口与台账、价格输入/租赁设置；非管理角色在丢失页得到明确无权限提示，新建乐器不提交价格字段，详情不显示价格块 | 用例文档与 UI/权限口径同步，覆盖角色×页面矩阵 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 移动端业务角色白名单与权威来源（`GET /api/users/me` 的 `business_role`，非 JWT/位图推导，fail-closed） | `frontend-mobile/src/utils/businessRole.js`、`frontend-mobile/src/hooks/useInventoryManagerRole.js`、`frontend-mobile/scripts/page-smoke/staff-instrument-role-3571.test.jsx` | `bash scripts/verify-3571.sh r1`（vitest jsdom `render(` 页面 + 纯函数表驱动） | `/users/me` 返回 `merchant_admin`/`site_admin`/`site_member`/未知/空；JWT `role` 与 `business_role` 不一致 | H5/weapp 共享模块（jsdom） | 白名单恰为 `merchant_admin`/`site_admin`；两管理角色 true，其余角色/空/未知 false；页面以 `/users/me` 的 `business_role` 为权威（JWT 冲突时按 `/users/me`）；`/users/me` 被调用 | `bash scripts/verify-3571.sh r1` → `docs/evidence/3571/R1-role-authority.txt` |
| R2 员工乐器列表丢失入口 + 丢失三页非管理角色无权限收口（直达不发丢失请求，管理角色保持可用） | `frontend-mobile/src/pages/StaffInstruments.jsx`、`frontend-mobile/src/pages/InstrumentLossManage.jsx`、`frontend-mobile/src/pages/InstrumentLossRegister.jsx`、`frontend-mobile/src/pages/InstrumentLossDetail.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-role-3571.test.jsx` | `bash scripts/verify-3571.sh r2`（vitest jsdom `render(` + `fireEvent` + `waitFor`） | `/users/me` 返回 `site_member` vs `site_admin`；H5 路由与 weapp 页面壳直接进入丢失三页 | H5/weapp 共享页（jsdom） | 非管理：列表无「丢失 / 恢复」；三页显示「无权限访问该页面」(`loss-no-permission`)，`GET /api/instrument-loss`、`GET /api/instrument-loss/:id` 与 `POST /api/instruments/:id/lost`、`POST /api/instruments/:id/restore` 请求数 0；管理：入口可见、三页正常渲染且对应 API 被调用 | `bash scripts/verify-3571.sh r2` → `docs/evidence/3571/R2-staff-loss-role-guards.txt` |
| R3 新建乐器表单非管理隐藏价格输入且提交载荷不含价格字段，管理角色保持原行为 | `frontend-mobile/src/pages/StaffInstrumentForm.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-role-3571.test.jsx` | `bash scripts/verify-3571.sh r3`（vitest jsdom `render(` + `fireEvent` 提交 DOM 表单） | `/users/me` 返回 `site_member` vs `site_admin`；填写 SN/分类后点击「创建乐器」 | H5/weapp 共享表单（jsdom） | 非管理无「租金设置」与价格输入；`POST /api/instruments` 请求体含 `sn`/`category_id` 且无 `base_daily_rate`/`pricing`/`deposit`/`shipping_fee`/`overdue_daily_fee`；管理可见租金设置块 | `bash scripts/verify-3571.sh r3` → `docs/evidence/3571/R3-form-price-gate.txt` |
| R4 员工乐器详情非管理隐藏租赁设置价格块且不回落 ¥0.00，管理角色继续展示 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-role-3571.test.jsx` | `bash scripts/verify-3571.sh r4`（vitest jsdom `render(` + `waitFor`） | `/users/me` 返回 `site_member` vs `site_admin`；详情响应含价格字段（非管理仍须隐藏）与缺价格字段（不显示 ¥0.00） | H5/weapp 共享页（jsdom） | 非管理无「租赁设置」文本/价格标签、无 `¥0.00` 兜底，基础信息与 SN 正常渲染；管理渲染「租赁设置」并显示日租金/押金/物流费/逾期日费 | `bash scripts/verify-3571.sh r4` → `docs/evidence/3571/R4-detail-price-gate.txt` |
| R5 路由可达性、源码接线与文档口径静态结构断言（Owner static exemption 见 D-6） | `docs/spec/permissions.md`、`docs/spec/ui/ui.md`、`docs/cases/instrument.md`、`frontend-mobile/src/pages/StaffInstruments.jsx`、`frontend-mobile/src/pages/StaffInstrumentForm.jsx`、`frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`frontend-mobile/src/pages/InstrumentLossManage.jsx`、`frontend-mobile/src/pages/InstrumentLossRegister.jsx`、`frontend-mobile/src/pages/InstrumentLossDetail.jsx`、`scripts/verify-3571.sh` | `bash scripts/verify-3571.sh r5`（静态结构断言 grep + node 自检，不跑浏览器） | 修后工作树（fix commit 后） | 文档 + 源码/路由接线（静态） | H5 六条路由与 weapp 页面注册/薄壳仍在；源码使用 `useInventoryManagerRole`/`isInventoryManagerRole` 门控丢失入口、丢失页、表单价格块/载荷、详情价格块；三份文档含移动端管理角色边界锚点且旧未限定丢失页表述已收口 | `bash scripts/verify-3571.sh r5` → `docs/evidence/3571/R5-docs-routes-static.txt` |
| R6 移动端 ESLint / H5 构建 / weapp 构建与原生 HTML 探针 / 定向回归 | `scripts/verify-3571.sh`、`frontend-mobile/src/utils/businessRole.js`、`frontend-mobile/src/hooks/useInventoryManagerRole.js`、`frontend-mobile/src/pages/StaffInstruments.jsx`、`frontend-mobile/src/pages/StaffInstrumentForm.jsx`、`frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`frontend-mobile/src/pages/InstrumentLossManage.jsx`、`frontend-mobile/src/pages/InstrumentLossRegister.jsx`、`frontend-mobile/src/pages/InstrumentLossDetail.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-role-3571.test.jsx`、`frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx`、`frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx` | `bash scripts/verify-3571.sh r6`（Node 22：ESLint + vitest 定向 + `build:h5` + `build:weapp` + weapp wxml 探针） | fix commit 后干净工作树；Node 22；移动依赖可用 | 移动端 H5/weapp 构建与回归 | 变更文件 ESLint exit 0 且 `no-undef=0`；`build:h5` exit 0；`build:weapp` exit 0；weapp 产物 wxml 原生 HTML 交互标签命中 0；新测试 + 更新的 3 个丢失测试 + 既有员工乐器详情回归测试全部 exit 0 | `bash scripts/verify-3571.sh r6` → `docs/evidence/3571/R6-mobile-build-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` 页面与纯函数断言；角色来源 `/users/me` 权威 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor`（丢失入口/丢失三页角色门控） |
| R3 | render | vitest jsdom 真实 `render(` + `fireEvent` 表单提交并检查请求体 |
| R4 | render | vitest jsdom 真实 `render(` 详情价格块门控 |
| R5 | static | 源码/路由接线与文档静态结构断言（Owner 豁免 / UI static exemption，见 Decision Lock D-6） |
| R6 | command | Node 22 ESLint + vitest 定向回归 + H5/weapp 构建 + weapp wxml 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | `/users/me` 响应 `data.business_role` 分别取 `merchant_admin`、`site_admin`、`site_member`、`merchant_staff`、`repair_technician`、`customer`、`system_admin`、`platform_staff`、未知、空串；另构造 JWT `role=OWNER/ADMIN` 与 `/users/me` `site_member` 冲突、JWT `role=STAFF` 与 `/users/me` `site_admin` 冲突的页面夹具 | `bash scripts/verify-3571.sh r1`（vitest `staff-instrument-role-3571.test.jsx` R1 用例，经 `render(` 真实页面 + 纯函数） | `docs/evidence/3571/R1-role-authority.txt`（文本：provenance + token + RESULT） | `ROLE_WHITELIST_SIZE=2`、`ROLE_SITE_MEMBER_IS_MANAGER=0`、`ROLE_SITE_ADMIN_IS_MANAGER=1`、`ROLE_MERCHANT_ADMIN_IS_MANAGER=1`、`ROLE_UNKNOWN_IS_MANAGER=0`、`ROLE_API_AUTHORITY_WINS=1`、`ROLE_ME_ENDPOINT_CALLED=1`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | 白名单含 `site_member` 或大小为 3 → `ROLE_WHITELIST_SIZE` 失配；`site_member` 被判 true → `ROLE_SITE_MEMBER_IS_MANAGER=1`；JWT 与 `/users/me` 冲突时按 JWT 判定 → `ROLE_API_AUTHORITY_WINS=0`；未调用 `/users/me` → `ROLE_ME_ENDPOINT_CALLED=0` |
| R2 | `/users/me` 返回 `business_role=site_member` 与 `site_admin`；`GET /api/instruments` 返回 1 条仪器；丢失列表/详情/恢复夹具；逐页直接 `render(` 路由组件；记录所有 fetch URL | `bash scripts/verify-3571.sh r2`（vitest jsdom `render(` + `fireEvent` + `waitFor`：`StaffInstruments`、`InstrumentLossManage`、`InstrumentLossRegister`、`InstrumentLossDetail`） | `docs/evidence/3571/R2-staff-loss-role-guards.txt` | `STAFF_INSTRUMENTS_MEMBER_LOSS_ENTRY=0`、`STAFF_INSTRUMENTS_ADMIN_LOSS_ENTRY=1`、`LOSS_MANAGE_MEMBER_DENIED=1`、`LOSS_MANAGE_MEMBER_FORBIDDEN_CALLS=0`、`LOSS_MANAGE_ADMIN_RENDERED=1`、`LOSS_REGISTER_MEMBER_DENIED=1`、`LOSS_REGISTER_MEMBER_FORBIDDEN_CALLS=0`、`LOSS_REGISTER_ADMIN_RENDERED=1`、`LOSS_DETAIL_MEMBER_DENIED=1`、`LOSS_DETAIL_MEMBER_FORBIDDEN_CALLS=0`、`LOSS_DETAIL_ADMIN_RENDERED=1`、`R2_VITEST_EXIT=0`；末行 `RESULT: PASS` | 非管理仍见「丢失 / 恢复」→ `STAFF_INSTRUMENTS_MEMBER_LOSS_ENTRY=1`；非管理直达丢失页无无权限文案 → `LOSS_*_MEMBER_DENIED=0`；非管理发出 `/instrument-loss` 或 `/lost`/`/restore` 请求 → 对应 `FORBIDDEN_CALLS>0`；管理端页面不渲染 → `LOSS_*_ADMIN_RENDERED=0`；naive 恒显示入口夹具检测不到 → `NEGATIVE_NAIVE_ENTRY_VISIBLE=1`（测试内置负例，见断言） |
| R3 | StaffInstrumentForm 夹具：`/users/me` 返回 `site_member` vs `site_admin`；`/categories`、`/common/sites`、`/instruments/levels`、`/properties` 返回最小选项；填 SN + 选择分类后点击「创建乐器」；捕获 `POST /api/instruments` JSON body | `bash scripts/verify-3571.sh r3`（vitest jsdom `render(` + `fireEvent`，真实表单提交） | `docs/evidence/3571/R3-form-price-gate.txt` | `FORM_MEMBER_PRICE_BLOCK=0`、`FORM_MEMBER_PRICE_INPUTS=0`、`FORM_MEMBER_SUBMIT_POSTED=1`、`FORM_MEMBER_PAYLOAD_HAS_BASE_RATE=0`、`FORM_MEMBER_PAYLOAD_HAS_PRICING=0`、`FORM_MEMBER_PAYLOAD_HAS_SN=1`、`FORM_ADMIN_PRICE_BLOCK=1`、`R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | 非管理仍渲染「租金设置」/价格输入 → `FORM_MEMBER_PRICE_BLOCK=1` 或 `FORM_MEMBER_PRICE_INPUTS=1`；未提交成功（空断言）→ `FORM_MEMBER_SUBMIT_POSTED=0` 或 `FORM_MEMBER_PAYLOAD_HAS_SN=0`；请求体含 `base_daily_rate`/`pricing` → 对应 token 1；管理看不到价格块 → `FORM_ADMIN_PRICE_BLOCK=0` |
| R4 | StaffInstrumentDetail 夹具：`/users/me` 返回 `site_member` vs `site_admin`；`/instruments/inst-1` 分别返回含价格字段（base_daily_rate/pricing/deposit/shipping_fee/overdue_daily_fee）与省略价格字段两种响应；`/instruments/inst-1/activity-log` 返回空 sessions | `bash scripts/verify-3571.sh r4`（vitest jsdom `render(` + `waitFor`） | `docs/evidence/3571/R4-detail-price-gate.txt` | `DETAIL_MEMBER_RENTAL_BLOCK=0`、`DETAIL_MEMBER_ZERO_YUAN=0`、`DETAIL_MEMBER_BASIC_RENDERED=1`、`DETAIL_ADMIN_RENTAL_BLOCK=1`、`DETAIL_ADMIN_PRICE_SHOWN=1`、`R4_VITEST_EXIT=0`；末行 `RESULT: PASS` | 非管理仍渲染「租赁设置」→ `DETAIL_MEMBER_RENTAL_BLOCK=1`；非管理页面出现 `¥0.00` → `DETAIL_MEMBER_ZERO_YUAN=1`；基础信息/SN 未渲染 → `DETAIL_MEMBER_BASIC_RENDERED=0`；管理价格块缺失或价格未显示 → 对应 token 0 |
| R5 | 修后仓库文件：`frontend-mobile/src/App-H5.jsx`、`frontend-mobile/src/app.config.ts`、六条路由薄壳、8 个实现文件、3 份文档；`scripts/verify-3571.sh r5` 静态锚点断言 | `bash scripts/verify-3571.sh r5`（grep/sed 静态结构断言 + node 语法自检） | `docs/evidence/3571/R5-docs-routes-static.txt` | `ROUTE_H5_STAFF_LOSS_WIRED=1`、`ROUTE_WEAPP_STAFF_LOSS_WIRED=1`、`SRC_USE_BUSINESS_ROLE_HOOK=1`、`SRC_LOSS_ENTRY_GATED=1`、`SRC_LOSS_PAGES_GUARDED=1`、`SRC_FORM_PRICE_GATED=1`、`SRC_FORM_PAYLOAD_PRICE_OMITTED=1`、`SRC_DETAIL_PRICE_GATED=1`、`DOC_PERMISSIONS_MOBILE=1`、`DOC_UI_MOBILE=1`、`DOC_CASE_MOBILE=1`、`R5_STATIC_EXIT=0`；末行 `RESULT: PASS` | H5/weapp 路由或薄壳缺失 → 对应 `ROUTE_*` 0；页面未使用 `useInventoryManagerRole`/`isInventoryManagerRole` → 对应 `SRC_*` 0；表单源码仍无条件提交 `pricing`/`base_daily_rate` → `SRC_FORM_PAYLOAD_PRICE_OMITTED=0`；任一文档缺移动端边界锚点 → 对应 `DOC_*` 0 |
| R6 | fix commit 后干净工作树、Node 22、frontend-mobile 依赖；变更文件 ESLint；vitest 定向集合（新 `staff-instrument-role-3571.test.jsx` + `instrument-loss-2615.test.jsx` + `h5-scroll-loss-3375.test.jsx` + `scroll-pagination-3372.test.jsx` + `staff-instrument-detail-3229.test.jsx` + `staff-instrument-path-param-3389.test.jsx`）；fresh `dist-h5`/`dist-weapp` 构建 | `bash scripts/verify-3571.sh r6`（ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3571/R6-mobile-build-regression.txt` | `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`、`MOBILE_VITEST_EXIT=0`；末行 `RESULT: PASS` | ESLint 报错/`no-undef>0` → 对应 token 非 0；H5 或 weapp 构建失败 → `MOBILE_*_BUILD_EXIT` 非 0；weapp 产物含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT>0`；定向 vitest 任一失败 → `MOBILE_VITEST_EXIT` 非 0；跑全量 `npm run smoke`/全量 go suite → P20 `E_LOCAL_FULL_SUITE` |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3571.sh r1` | `docs/evidence/3571/R1-role-authority.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`ROLE_WHITELIST_SIZE=2` `ROLE_SITE_MEMBER_IS_MANAGER=0` `ROLE_SITE_ADMIN_IS_MANAGER=1` `ROLE_MERCHANT_ADMIN_IS_MANAGER=1` `ROLE_UNKNOWN_IS_MANAGER=0` `ROLE_API_AUTHORITY_WINS=1` `ROLE_ME_ENDPOINT_CALLED=1` `R1_VITEST_EXIT=0` | 8 个 token 取上述值 | 白名单大小非 2 或含 site_member → `ROLE_WHITELIST_SIZE` 失配/`ROLE_SITE_MEMBER_IS_MANAGER=1`；按 JWT 推导而非 `/users/me` → `ROLE_API_AUTHORITY_WINS=0`；未调用 `/users/me` → `ROLE_ME_ENDPOINT_CALLED=0` | dev |
| R2 | `bash scripts/verify-3571.sh r2` | `docs/evidence/3571/R2-staff-loss-role-guards.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`STAFF_INSTRUMENTS_MEMBER_LOSS_ENTRY=0` `STAFF_INSTRUMENTS_ADMIN_LOSS_ENTRY=1` `LOSS_MANAGE_MEMBER_DENIED=1` `LOSS_MANAGE_MEMBER_FORBIDDEN_CALLS=0` `LOSS_MANAGE_ADMIN_RENDERED=1` `LOSS_REGISTER_MEMBER_DENIED=1` `LOSS_REGISTER_MEMBER_FORBIDDEN_CALLS=0` `LOSS_REGISTER_ADMIN_RENDERED=1` `LOSS_DETAIL_MEMBER_DENIED=1` `LOSS_DETAIL_MEMBER_FORBIDDEN_CALLS=0` `LOSS_DETAIL_ADMIN_RENDERED=1` `R2_VITEST_EXIT=0` | 12 个 token 取上述值 | 非管理见丢失入口 → `STAFF_INSTRUMENTS_MEMBER_LOSS_ENTRY=1`；丢失页无无权限态 → `LOSS_*_MEMBER_DENIED=0`；非管理发起丢失/恢复 API → `FORBIDDEN_CALLS>0`；管理页不渲染 → `LOSS_*_ADMIN_RENDERED=0` | dev |
| R3 | `bash scripts/verify-3571.sh r3` | `docs/evidence/3571/R3-form-price-gate.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`FORM_MEMBER_PRICE_BLOCK=0` `FORM_MEMBER_PRICE_INPUTS=0` `FORM_MEMBER_SUBMIT_POSTED=1` `FORM_MEMBER_PAYLOAD_HAS_BASE_RATE=0` `FORM_MEMBER_PAYLOAD_HAS_PRICING=0` `FORM_MEMBER_PAYLOAD_HAS_SN=1` `FORM_ADMIN_PRICE_BLOCK=1` `R3_VITEST_EXIT=0` | 8 个 token 取上述值 | 非管理显示价格块/输入 → `FORM_MEMBER_PRICE_BLOCK=1`/`FORM_MEMBER_PRICE_INPUTS=1`；未成功提交 → `FORM_MEMBER_SUBMIT_POSTED=0`；请求体含价格键 → `FORM_MEMBER_PAYLOAD_HAS_BASE_RATE=1` 或 `FORM_MEMBER_PAYLOAD_HAS_PRICING=1`；管理无价格块 → `FORM_ADMIN_PRICE_BLOCK=0` | dev |
| R4 | `bash scripts/verify-3571.sh r4` | `docs/evidence/3571/R4-detail-price-gate.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DETAIL_MEMBER_RENTAL_BLOCK=0` `DETAIL_MEMBER_ZERO_YUAN=0` `DETAIL_MEMBER_BASIC_RENDERED=1` `DETAIL_ADMIN_RENTAL_BLOCK=1` `DETAIL_ADMIN_PRICE_SHOWN=1` `R4_VITEST_EXIT=0` | 6 个 token 取上述值 | 非管理仍渲染租赁设置 → `DETAIL_MEMBER_RENTAL_BLOCK=1`；出现 ¥0.00 → `DETAIL_MEMBER_ZERO_YUAN=1`；基础信息缺失 → `DETAIL_MEMBER_BASIC_RENDERED=0`；管理价格块/价格缺失 → `DETAIL_ADMIN_RENTAL_BLOCK=0` 或 `DETAIL_ADMIN_PRICE_SHOWN=0` | dev |
| R5 | `bash scripts/verify-3571.sh r5` | `docs/evidence/3571/R5-docs-routes-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`ROUTE_H5_STAFF_LOSS_WIRED=1` `ROUTE_WEAPP_STAFF_LOSS_WIRED=1` `SRC_USE_BUSINESS_ROLE_HOOK=1` `SRC_LOSS_ENTRY_GATED=1` `SRC_LOSS_PAGES_GUARDED=1` `SRC_FORM_PRICE_GATED=1` `SRC_FORM_PAYLOAD_PRICE_OMITTED=1` `SRC_DETAIL_PRICE_GATED=1` `DOC_PERMISSIONS_MOBILE=1` `DOC_UI_MOBILE=1` `DOC_CASE_MOBILE=1` `R5_STATIC_EXIT=0` | 12 个 token 取上述值 | 路由/薄壳缺失 → `ROUTE_H5_STAFF_LOSS_WIRED=0` 或 `ROUTE_WEAPP_STAFF_LOSS_WIRED=0`；缺少业务角色 hook/门控接线 → 对应 `SRC_*` 0；表单仍无条件提交价格键 → `SRC_FORM_PAYLOAD_PRICE_OMITTED=0`；任一文档缺移动端边界 → 对应 `DOC_*` 0 | dev |
| R6 | `bash scripts/verify-3571.sh r6` | `docs/evidence/3571/R6-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `MOBILE_VITEST_EXIT=0` | 6 个 token 取上述值 | ESLint 失败或 `no-undef>0` → 对应 token 非 0；H5/weapp 构建失败 → `MOBILE_*_BUILD_EXIT` 非 0；weapp wxml 含原生 HTML 标签 → `WEAPP_RAW_HTML_COUNT>0`；定向测试失败 → `MOBILE_VITEST_EXIT` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3571/R1-role-authority.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3571/R2-staff-loss-role-guards.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3571/R3-form-price-gate.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3571/R4-detail-price-gate.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3571/R5-docs-routes-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3571/R6-mobile-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3571/pre-ready-3571.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth（只读核对，baseline `origin/develop` @ `316070f92`；后端契约以 #3568 Accepted Plan/分支为准）**

| 输入 | 位置 | 核对方式 |
|---|---|---|
| 角色边界需求 | Issue #3571 正文（followup:v1 origin=#3568 fingerprint=d83ccb5dcb13）与 #3568 Accepted Plan / Round 1 Audit | `gh issue view 3571`；`gh issue view 3568 --json comments`；确认白名单 `merchant_admin`/`site_admin` 与三条移动端收口项 |
| 移动端现有实现 | `frontend-mobile/src/pages/StaffInstruments.jsx`、`StaffInstrumentForm.jsx`、`StaffInstrumentDetail.jsx`、`InstrumentLossManage.jsx`、`InstrumentLossRegister.jsx`、`InstrumentLossDetail.jsx` | 逐行核对现状表 1-4 行号；确认无现有角色 gate |
| 业务角色权威 | `GET /api/users/me`（`backend/handlers/user_staff.go:1918-1923,1970-1975` 返回 `business_role`）；`backend/middleware/iam.go:624-677` `GetBusinessRole` | 复用 #2686 口径：前端只读 `business_role`，禁止 JWT/位图推导；移动端新增唯一 util+hook |
| 后端 #3568 守卫契约 | `origin/issue-3568` 的 `backend/middleware/inventory_role.go`、`backend/main.go` 404-408/563-569 路由、`backend/handlers/instrument.go` 300/624 写守卫、`backend/handlers/api.go` 价格字段省略 | `git show origin/issue-3568:...` 只读复核；本单仅消费该契约，不改后端 |
| 端点权威 | `backend/main.go`；`bash scripts/api-endpoint-check.sh --extract` | 端点表见下；`api-endpoint-check.sh --check` 对本计划必须 `UNKNOWN=0` 且 `TOTAL>0` |
| 路由与薄壳 | `frontend-mobile/src/App-H5.jsx:303-320`、`frontend-mobile/src/app.config.ts:53-55,93-95`、`frontend-mobile/src/pages-weapp/*/index.tsx`、`frontend-mobile/src/platform/navigation.js:16-18` | 逐条确认既有路由/跳转目标；本单不新增/不删除路由 |
| 测试夹具 | `frontend-mobile/vitest.config.js`、`frontend-mobile/scripts/page-smoke/{fixtures,mock-platform,setup}.js`、现有 loss/staff 测试文件 | 新测试使用真实 `@testing-library/react` render + fetch stub；更新 3 个既有丢失测试的 `/users/me` 桩；不新增 playwright/Chromium 依赖 |
| 文档权威 | `docs/spec/permissions.md`、`docs/spec/ui/ui.md`、`docs/cases/instrument.md`（并与 #3568 分支同名文件比对，避免合并冲突） | 逐段读取；本单只追加移动端边界，不翻转 #3568 既有 PC/后端结论 |

**端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/users/me` | `backend/handlers/user_staff.go`（`GetCurrentUser`；`backend/main.go` 既有注册） | 移动端业务角色权威来源（读 `data.business_role`） |
| `GET /api/instruments` | `backend/main.go:367` | 员工乐器列表数据源（非管理价格键由 #3568 省略；本单不展示价格） |
| `GET /api/instruments/:id` | `backend/main.go:371` | 员工乐器详情数据源（非管理省略价格键；本单隐藏租赁设置块） |
| `POST /api/instruments` | `backend/main.go:400` | 新建乐器提交；非管理角色请求体不含 `base_daily_rate`/`pricing` |
| `GET /api/instrument-loss` | `backend/main.go:406` | 丢失记录列表；仅管理角色请求 |
| `GET /api/instrument-loss/:id` | `backend/main.go:408` | 丢失记录详情；仅管理角色请求 |
| `POST /api/instruments/:id/lost` | `backend/main.go:404` | 丢失登记；非管理页面不可达且不发请求 |
| `POST /api/instruments/:id/restore` | `backend/main.go:405` | 恢复上架；非管理页面不可达且不发请求 |
| `GET /api/categories` | `backend/main.go`（route registry） | 丢失登记/新建表单分类选项（既有，本单不改） |
| `GET /api/common/sites` | `backend/main.go`（route registry） | 新建表单网点选项（既有，本单不改） |
| `GET /api/instruments/levels` | `backend/main.go`（route registry） | 新建表单分级选项（既有，本单不改） |
| `GET /api/properties` | `backend/main.go`（route registry） | 新建表单属性（既有，本单不改） |
| `GET /api/instruments/check` | `backend/main.go`（route registry） | 新建表单 SN 唯一性校验（既有，本单不改） |

`bash scripts/api-endpoint-check.sh --check docs/evidence/3571/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。

**差异核对与损坏输入拒绝**

- 角色判据唯一性：移动端 `INVENTORY_MANAGER_ROLES` 恰为 `merchant_admin`/`site_admin`，与 #3568 后端 `InventoryManagerRoles`/PC `INVENTORY_MANAGER_ROLES` 一致；未知/空/非字符串/解析失败一律 fail-closed。
- 请求失败降级：`GET /api/users/me` 网络失败、非 20000、缺 `business_role` → 视为非管理角色：隐藏丢失入口与价格块、丢失页显示无权限；不得因角色请求失败而显示价格或放行丢失入口。
- 账号切换：不把角色写入 storage/localStorage；每次页面挂载重新取 `/users/me`，避免旧管理员角色残留在下一位员工上下文。
- 非管理丢失请求：丢失三页在 `isInventoryManager !== true` 时不得调用 `/instrument-loss`、`/instruments/:id/lost`、`/instruments/:id/restore`、`/instruments?sn=`；管理员路径行为不变。
- 表单载荷：非管理提交 `POST /api/instruments` 的 JSON 不得出现价格键（`base_daily_rate`、`pricing`、`deposit`、`shipping_fee`、`overdue_daily_fee`）；`sn`/`category_id` 等非价格字段缺失仍按既有前端校验提示。
- 证据命令任一失败、token 缺失或取值不符、provenance 缺失/自检失败 → `RESULT: FAIL`；缺少 Node 22/依赖/前端构建环境 → exit 2 基础设施错误，不得当 PASS。
- 开工先 `git fetch origin --prune`；若 #3568 后端守卫/文档尚未进入当前分支，因 `## Dependencies` 声明，`/work` 应 HOLD 而非在本单补后端或在计划外 workaround。

**工具预检（盲区与手工步骤）**

- 本轮 `/analyze` 只读，未运行 npm/node/vitest/build/make/pre-ready、未创建 worktree；R1–R6 证据全部由 `/work` 在 heavy 结点生成。
- `scripts/verify-3571.sh` 的 r1-r4 只跑新增 page-smoke 用例的对应片段（或整文件后按 token 断言），使用 Node 22 + vitest，不跑全量 `npm run smoke`；r5 为静态 grep/node 自检；r6 为变更文件 ESLint、定向 vitest、`build:h5`、`build:weapp` 与 wxml 探针（重命令经 `heavy-run.sh --scope host` 单条持锁）。
- 移动端测试盲区：jsdom 不模拟微信运行时布局，仅验证 React 组件真实渲染/条件分支/表单请求体；weapp 真机交互由构建产物 wxml 探针 + 既有真机验收流程兜底（本单不新增原生 HTML 控件，且新增 UI 仅条件隐藏与终止态）。R5 的源码/路由静态断言与文档检查不替代 R2-R4 的 render 证据。
- 未选模块内联最小步骤：`SKIP:CHECK_NOT_SELECTED i18n-scan`（无新增用户可见英文文案，错误态沿用既有中文「无权限访问该页面」）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（角色请求失败 fail-closed，不吞错为管理员；异步清理 active 标志防止卸载后 setState）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（R2-R4 用真实 render/fireEvent；weapp 无新增原生 HTML 控件，R6 探针验证）；`SKIP:CHECK_NOT_SELECTED ux-walkthrough`（D-2 角色×页面矩阵：site_member 隐藏入口/直达无权限/无价格；管理员可见可操作）；`SKIP:CHECK_NOT_SELECTED reachability`（路由均为既有 `/staff/*` 与 `/instrument-loss-*`，R5 静态断言接线；入口门控 R2/R3/R4 render 验证）；`SKIP:CHECK_NOT_SELECTED db-migration-check`/`migration-audit`（无模型/DDL/迁移）；`SKIP:CHECK_NOT_SELECTED presentation-contract`（无新增 section/label/locale/export；仅条件渲染既有区块）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 角色权威来源 | Architect + Owner #3568/#2686 | 移动端唯一读取 `GET /api/users/me` 的 `data.business_role`（`normalizeBusinessRole` 归一）；禁止 JWT 角色/组织特征/cus_perm 位图推导；请求失败/缺字段 fail-closed 为非管理 | 若发现需读另一来源 → 回 Architect 修订计划与测试；不得在页面自写推导 |
| D-2 管理角色白名单 | Architect + Owner #3568 | 固定 `merchant_admin` / `site_admin`；`site_member`、`merchant_staff`、`repair_technician`、`customer`、`system_admin`、`platform_staff` 在移动端员工页均按非管理处理（`system_admin`/`platform_staff` 仅保留既有 PC/后端读旁路，不在移动端员工页放开价格/丢失） | 若要求系统级角色在移动端有读旁路 → 先改 #3568 口径并另立变更，不在本单扩大 |
| D-3 角色缓存策略 | Architect | 不写入 storage/localStorage，页面挂载时查询 `/users/me`；避免账号切换残留旧管理员角色 | 若性能要求缓存 → 必须同步在退出/切号清理并加负例测试，当前锁定为不缓存 |
| D-4 丢失三页直达行为 | Architect + Owner #3571 proposed_acceptance | 非管理角色直达 `/instrument-loss-manage`、`/instrument-loss-register`、`/instrument-loss-detail`（含 weapp 页面壳）渲染明确「无权限访问该页面」终止态，不渲染表单/列表/恢复控件、不发丢失相关 API 请求；不新增重定向回退循环 | 若要求跳回首页/展示 Toast 而非终止态 → 需回 Architect 更新 R2 断言后再实现 |
| D-5 selector 未知标签与模块上限 | Architect | `status:todo`/`followup:acceptance`/`size:M` 为流程/规模标签，非任务特征；已选 5 个模块（baseline 3 + api-path-check + contract-check），`WARN:CHECK_CAP` 丢弃项按内联最小步骤登记 | 不阻塞；若后续标签变化按 selector 重选并登记 |
| D-6 UI static exemption（R5） | Architect + Owner 豁免 | R5 仅做文档/路由/源码静态结构断言（无浏览器交互断言）；R2/R3/R4 已覆盖真实 `render(` 行为证据；R5 矩阵行明示「静态结构断言」与 `evidence_type: static` | 若 R5 含未经 render 的交互声明 → 按 E_UI_EVIDENCE 拒绝，必须改为 render 或拆行 |
| D-7 依赖顺序 | Architect | 本单依赖 `#3568`（后端管理角色守卫 + 父文档 §4.4 需先合入）；`## Dependencies` 显式声明 `- #3568`，未满足时 `/work` HOLD，禁止在本单改后端/角色模板/迁移或回退前端门控 | 若 #3568 变更范围导致文档/契约冲突 → `escalation_router.sh` `plan_gap`/`plan_stale` 回 Architect，不覆盖他人改动 |
| D-8 语义权威 | Architect | **target_semantics**：#3568 管理角色边界（丢失/恢复/价格/价格写入仅 `merchant_admin`/`site_admin`）；**historical_baseline**：移动端旧的无角色门控入口与 `¥0.00` 回落仅作为缺陷现状/负例，不作为现行行为 | 任一行混用口径时以 target_semantics 为准；旧行为只允许出现在负例/现状核对 |
| D-9 全量 gate 归属 | Architect | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向 vitest/构建/探针，不跑全量 `npm run smoke` 或全量 go suite | 若 #2450 关闭 → 重新确认看板后再 accept |
| D-10 Gate 合同 | Architect | 6 条合同行一一对应 R1-R6；证据只写 `docs/evidence/3571/R*.txt`，不写 `tmp/`；runner 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3571` 收尾 | 缺行/缺负例/产物落 tmp → P12/P6 FAIL，不得 accept |

## Out of Scope

- 不改后端任何文件/路由/权限中间件/角色模板/数据库迁移（#3568 负责）；不在本单修改 `backend/main.go`、`backend/handlers/*`、`backend/middleware/*`、`backend/services/*`。
- 不改 PC 管理端页面/路由/菜单（`frontend-pc/**`）；不改 `/site/stock` 与 `/warehouse` 既有权限行为。
- 不新增/删除移动端路由、页面壳、app.config 注册；不重构 `StaffInstruments`/`StaffInstrumentDetail` 的既有操作按钮（发货/接收/维修/上架）与 `LeaseInfo` 行为。
- 不改丢失三页的数据结构、登记/恢复表单字段、触发流程或后端错误码；非管理角色只显示无权限终止态，不提供新的只读台账/只读价格页面。
- 不改 `InstrumentLossManage` 触底分页、`InstrumentLossRegister` SN 搜索、`InstrumentLossDetail` 照片预览等既有功能（管理角色保持原样）。
- 不改造 `GET /api/users/me`、不发新端点、不改 API 响应形状；不修改 `frontend-mobile/src/services/api.js`（除非计划外必需，否则按 plan_gap 回 Architect）。
- 不跑全量 `npm run smoke`、全量 `go test ./...`、不执行预生产/生产部署与真机验收（全量由 Gate-Board #2450 与验收流程承担）。
- 不修改 `docs/cases/h5-weapp-differences.md`（本次 H5/weapp 共享同一 .jsx 与同一角色门控逻辑，不引入新差异；若实现发现差异必须先更新该文档并回 Architect）。

## 依赖

- #3568

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 vitest/ESLint/前端构建与静态断言；全量套件由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: M
- Basis: 8 个移动端实现文件（2 新 util/hook + 6 页面修改）+ 1 个新 page-smoke 测试（R1-R4 render 断言）+ 3 个既有丢失测试夹具适配 + 1 个 verify runner + 3 份文档 + 6 条合同行；无后端/无迁移/无新端点/无新依赖
- Confidence: high

### Files（变更文件清单）

实现（移动端）：

- `frontend-mobile/src/utils/businessRole.js`
- `frontend-mobile/src/hooks/useInventoryManagerRole.js`
- `frontend-mobile/src/pages/StaffInstruments.jsx`
- `frontend-mobile/src/pages/StaffInstrumentForm.jsx`
- `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`
- `frontend-mobile/src/pages/InstrumentLossManage.jsx`
- `frontend-mobile/src/pages/InstrumentLossRegister.jsx`
- `frontend-mobile/src/pages/InstrumentLossDetail.jsx`

测试：

- `frontend-mobile/scripts/page-smoke/staff-instrument-role-3571.test.jsx`
- `frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx`
- `frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx`
- `frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`

脚本与文档：

- `scripts/verify-3571.sh`
- `docs/spec/permissions.md`
- `docs/spec/ui/ui.md`
- `docs/cases/instrument.md`

证据与簿记：

- `docs/evidence/3571/plan.md`
- `docs/evidence/3571/R1-role-authority.txt`
- `docs/evidence/3571/R2-staff-loss-role-guards.txt`
- `docs/evidence/3571/R3-form-price-gate.txt`
- `docs/evidence/3571/R4-detail-price-gate.txt`
- `docs/evidence/3571/R5-docs-routes-static.txt`
- `docs/evidence/3571/R6-mobile-build-regression.txt`
- `docs/evidence/3571/evidence.json`
- `docs/evidence/3571/pre-ready-3571.json`

## Replay Availability

- 全部证据仓库内可复跑：R1-R4 为 `frontend-mobile/scripts/page-smoke/staff-instrument-role-3571.test.jsx` 的 vitest jsdom 真实 render/fireEvent 断言（fetch stub 内联夹具，不依赖真实账号/后端）；R5 为源码/路由/文档静态结构断言；R6 为 Node 22 定向 vitest/ESLint/H5+weapp 构建与 wxml 探针。不引用 session/`.rpt`/`.dat`，无需外部 Seafile，不触碰开发/预生产数据库。
- 产物均为文本（每个 < 1 MiB），首行 provenance，末行 `RESULT: PASS/FAIL`；`evidence.json` 的 `checks_applied` 写入本计划所读 selector 5 模块（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`api-path-check.md`、`contract-check.md`）。

*Model: DeepSeek V4.1 Flash 1214*

