## Accepted Plan (Rev 1)

Issue: #3686 — [Bug][PC] 网点管理员进入人员管理仍无条件请求商户审批 pending-count，产生 40305 报错
Checks-Index: v1

Tags: bug, code:js, frontend, ui

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S,code:js,frontend,ui" --files "frontend-pc/src/pages/StaffManagement.jsx,frontend-pc/tests/staffPendingCountGate-3686.test.mjs,scripts/verify-3686-pc.mjs,scripts/verify-3686.sh,docs/evidence/3686/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> `WARN:CHECK_UNKNOWN_TAG`：`status:todo` / `size:S` / `frontend` 为流程/规模/宽泛标签（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、API 路径、迁移、前端交互等由本文只读核对与 R1–R3 证据覆盖）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`、`node --test`、`go`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` → `## 核心文档 (Core Documents)`，核对 `docs/spec/ui/ui.md` §3.28.1/§3.28.2/§3.28 角色入口表（L4367、L4470-4477、L4482：申请/邀请管理入口与待审批徽标属于商户管理员，平台管理员只读、无入口）、`docs/spec/api/api.md`（L571、L685：两个 pending-count 端点由 `member:invite` 门控，商户管理员待办数）、`docs/cases/h5-weapp-differences.md`（本单仅 PC，移动端不涉及）。现有文档已把徽标限定在商户管理员入口下，Bug 是 PC 实现未遵守该角色门控，文档与任务不冲突，无需 `## Core Update` / `## 核心修改`；`README.md` 无相关描述，无需同步；不改 `docs/topics/iam/iam.md`（symlink）。

## 0. 现状与根因（只读核对，baseline `origin/develop` `4c56d240b`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 人员管理挂载 effect 对所有角色无条件并发调用 `invitesApi.pendingCount()` 与 `transferApi.pendingCount()`，仅 `.then(...).catch(() => {})`；无 `canManageInvites` / 角色门控，且依赖数组只有 `[location]` | `frontend-pc/src/pages/StaffManagement.jsx:140-151` | Issue 直接现象：`site_admin` 进入 `/staff` 时 `GET /api/admin/member-transfer-requests/pending-count` 返回 403/40305，Network/日志产生噪音 |
| F2 | 两个 pending-count 后端端点均由 `RequireCusPerm("member:invite")` 门控：`/admin/invites/pending-count` 与 `/admin/member-transfer-requests/pending-count`；`site_admin` / `site_member` 无权限属预期，返回 `403 / 40305` | `backend/main.go:496,502`；`backend/handlers/member_invite_2114.go:283`；`backend/handlers/site_member_transfer.go:656` | 前端应避免无权限角色发起请求；`invitesApi.pendingCount` 与 transfer 同缺陷需一并门控 |
| F3 | 页面已存在唯一角色门控 `canManageInvites`：`siteEntries.canManageInvites && canManageInvitesOnStaffPage(businessRole)`；渲染入口/徽标已用 `{canManageInvites && (...)}`，徽标展示 `invitePending + transferPending` | `frontend-pc/src/pages/StaffManagement.jsx:752,779-785`；`frontend-pc/src/utils/siteMemberEntry.js:47-151`；`frontend-pc/src/utils/staffMembersView.js:115-135` | 角色真值表：`merchant_admin` 为真（唯一）；`site_admin` / `site_member` / `system_admin` / `platform_staff` / 空角色均为假；`canManageInvitesOnStaffPage` 已排除平台只读角色（#2391 D4/D8） |
| F4 | `effectiveBusinessRole` 来自 `/users/me` 权威值优先，localStorage 缓存兜底：`meContext.businessRole \|\| readCachedBusinessRole()`；`siteEntries` / `scopePolicy` 已在顶部派生 | `frontend-pc/src/pages/StaffManagement.jsx:70-79,98-114`；`frontend-pc/src/utils/businessRole.js:20-168` | 请求门控应与入口/徽标同源（`canManageInvites`）；缓存缺失时 `/users/me` 返回后角色更新需触发一次计数请求（effect 依赖 `canManageInvites`） |
| F5 | 后端不修改：两个端点仍以 `member:invite` 为权威；未知/无权限角色即使被前端请求也返回 403/40305 | `backend/main.go:496,502`；`docs/spec/api/api.md:571,685` | 纯前端门控修复；后端保持权威兜底 |
| F6 | 测试盲区：`frontend-pc` 无 jsdom/vitest 组件运行器，现有 `frontend-pc/tests/*.test.mjs` 均为 `node --test` 纯函数/静态接线；`#3492` 的 Chromium 渲染 harness 对 `site_admin` 场景 stub `pending-count=200` 且未断言调用次数，无法发现无条件请求 | `frontend-pc/package.json:6-12`；`frontend-pc/tests/siteMemberIA-3492.test.mjs:35-80`；`scripts/verify-3492-ui.mjs:215-330` | 需补真实 DOM 渲染断言（按角色记录 fetch 调用次数）+ Node 静态接线守卫，满足 Issue「补前端测试覆盖 site_admin 不请求、merchant_admin 请求两个端点」 |
| F7 | 既有 PC 真实 DOM 证据模式：`verify-3492-ui.mjs` 用 esbuild 打包真实组件 + headless Chromium `--dump-dom` 读取页面结果；证据 runner 结构用 `scripts/verify-lib.sh` + `verify_lib_provenance` / `verify_lib_finish` | `scripts/verify-3492-ui.mjs:1-60,205-340`；`scripts/verify-3680.sh`；`scripts/verify-lib.sh` | 沿用既有模式，新增 `scripts/verify-3686-pc.mjs` 与 `scripts/verify-3686.sh`；Chromium 缺失 exit 2 判 FAIL 不得 SKIP |
| F8 | 既有断言影响：移动/其他页面不涉及；`frontend-pc/tests/siteMemberIA-3492.test.mjs` 检查源码含 `siteEntries.canManageInvites` 与唯一 `{INVITE_MANAGE_LABEL}`；`staffMembersView.test.js` 已锁定 `canManageInvitesOnStaffPage` 角色真值表（merchant_admin true，其余 false） | `frontend-pc/tests/siteMemberIA-3492.test.mjs:45-55`；`frontend-pc/src/utils/staffMembersView.test.js:60-75` | 计划保留 `siteEntries.canManageInvites` 字符串与入口渲染不变；不翻转既有断言 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 网点管理员/员工/平台只读账号不发起商户审批计数请求，不再出现 40305 噪音 | 在 `StaffManagement.jsx` 顶部把 `canManageInvites` 派生提前为单一门控；将两个 `pendingCount()` 移到独立 effect，首行 `if (!canManageInvites) { setInvitePending(0); setTransferPending(0); return }`，非商户管理员完全不调用 `invitesApi.pendingCount` / `transferApi.pendingCount`；R1 Chromium harness 断言 `site_admin` / `site_member` / `system_admin` 调用次数为 0 且无 runtime error |
| 2. 仅在商户管理员/具备 `member:invite` 或等价 `canManageInvites` 判定时请求；`invitesApi.pendingCount` 一并检查 | 复用既有 `canManageInvites = siteEntries.canManageInvites && canManageInvitesOnStaffPage(effectiveBusinessRole)`（唯一为真的角色是 `merchant_admin`，与入口/徽标同源）；后端 `member:invite` 仍为权威；R2 角色真值表 + 静态接线守卫覆盖两处调用同一门控 |
| 3. 保留商户管理员徽标计数行为不变（含转出待审批数合计） | 保留两个并发请求与 `invitePending + transferPending` 徽标合计不变；effect 依赖 `[location, canManageInvites]`，保留 location 切换刷新；`/users/me` 返回商户管理员时（含缓存缺失场景）依赖变化触发一次请求；R1 断言 `merchant_admin` 两个端点各请求一次、徽标合计为 `2 + 3 = 5`，并覆盖缓存缺失商户管理员场景 |
| 4. 补前端测试覆盖 site_admin 不请求 pending-count、merchant_admin 请求两个端点 | 新增 `scripts/verify-3686-pc.mjs`（esbuild + headless Chromium 真实渲染 `StaffManagement`，按场景记录 fetch 调用次数/徽标文案/runtime errors，含无条件请求 naive 负例）与 `frontend-pc/tests/staffPendingCountGate-3686.test.mjs`（`node --test`：角色真值表 + 源码静态门控/依赖断言 + 旧形态负例）；R1/R2 分别产出独立证据产物 |

## 1. 实现设计（实现前锁定）

### 1.1 `frontend-pc/src/pages/StaffManagement.jsx`

- 在 `siteEntries` 派生之后（约 L77，`effectiveBusinessRole` 已定义）提前定义唯一门控：
  ```js
  // #3686：商户审批计数端点为 member:invite 商户级权限，请求与入口/徽标同源门控。
  const canManageInvites = siteEntries.canManageInvites && canManageInvitesOnStaffPage(effectiveBusinessRole)
  ```
- 删除约 L752 的重复声明，保留原有注释语义（`#2934` / `#2391 D4` / `#3492`），渲染 `{canManageInvites && (...)}` 与徽标 `count={invitePending + transferPending}` 不变。
- 拆分挂载 effect：
  ```js
  useEffect(() => {
    fetchStaffList()
    fetchSiteTree()
  }, [location])

  // #3686：待审批计数只在商户管理员（canManageInvites）下发起；网点管理员/员工/
  // 平台只读账号不请求商户审批端点（后端 member:invite 会返回 403/40305）。
  useEffect(() => {
    if (!canManageInvites) {
      setInvitePending(0)
      setTransferPending(0)
      return
    }
    // #2114: 待审批徽标（失败不影响页面；商户管理员场景）
    invitesApi.pendingCount().then(res => {
      if (res.code === 20000) setInvitePending(res.data?.count || 0)
    }).catch(() => {})
    // #3623: 转出申请待审批徽标（与邀请待审批并发；失败不影响邀请徽标）
    transferApi.pendingCount().then(res => {
      if (res.code === 20000) setTransferPending(res.data?.count || 0)
    }).catch(() => {})
  }, [location, canManageInvites])
  ```
- 不改 `isMerchantAdmin` state、`meContext`、列表/网点/创建/成员管理/邀请弹窗逻辑；不改任何 API 客户端与后端契约。

### 1.2 角色真值表（不改 utils，仅消费现有单一出口）

| business_role | `siteEntries.canManageInvites` | `canManageInvitesOnStaffPage` | 页面 `canManageInvites` | 是否请求两个 pending-count |
|---|---|---|---|---|
| `merchant_admin` | true | true | true | 是（两个端点，合并徽标） |
| `system_admin` | true | false（平台只读 #2391 D4） | false | 否 |
| `platform_staff` | false | false | false | 否 |
| `site_admin` | false | false | false | 否 |
| `site_member` | false | false | false | 否 |
| 空 / 未知 | false | false | false | 否 |

### 1.3 测试与证据

- 新增 `scripts/verify-3686-pc.mjs`（复用 `scripts/verify-3492-ui.mjs` 的 esbuild + headless Chromium 模式；Chromium 缺失 exit 2 判 FAIL 不得 SKIP）：
  - 打包真实 `frontend-pc/src/pages/StaffManagement.jsx`（`MemoryRouter` 包裹），`window.fetch` stub 记录所有请求 URL/method；按场景返回：
    - `/api/users/me`：场景角色（`site_admin` / `site_member` / `system_admin` / `merchant_admin` / 缓存缺失后的 `merchant_admin`）；
    - `/api/staff/members`：`{code:20000,data:{list:[],total:0}}`；
    - `/api/sites/tree`：`{code:20000,data:{list:[]}}`；
    - `/api/admin/invites/pending-count`：商户管理员返回 `count:2`；非商户角色若被请求返回真实后端形态 `403 {code:40305,message:'当前账号无权执行此操作'}`；
    - `/api/admin/member-transfer-requests/pending-count`：商户管理员返回 `count:3`；非商户角色若被请求返回 `403 {code:40305,message:'当前账号无权执行此操作'}`；
  - 场景与断言（每场景独立页面加载，等待 effect 完成后读取 `CALLS`、`ERRORS`、DOM 文本/`.ant-badge-count`）：
    1. `site_admin`（localStorage `user_business_role=site_admin` + `/users/me` 返回 `site_admin`）：两个 pending-count 端点调用次数均为 0；`申请/邀请管理` 入口不可见；runtime errors 为 0；
    2. `site_member`：两个端点调用次数合计 0；
    3. `system_admin`（平台只读）：两个端点调用次数合计 0；
    4. `merchant_admin`（缓存与 `/users/me` 均 `merchant_admin`）：`invites` 端点恰 1 次、`transfer` 端点恰 1 次；`申请/邀请管理` 入口可见；徽标合计文本为 `5`（2+3）；
    5. `merchant_admin_uncached`（localStorage 无 `user_business_role`，`/users/me` 返回 `merchant_admin`）：初始缓存兜底非商户管理员不请求；`/users/me` 返回后 effect 重跑，两端点各 1 次、徽标合计为 `5`；
    6. `naive_unguarded` 负例：内联 `NaivePendingCounts` 组件在 `site_admin` 下无门控调用两个端点，同一调用计数器必须记录到 2 次（证明检测器可证伪旧形态），且真实 `StaffManagement` 组件在同一场景为 0；
  - 输出合同 token（`K=V` 行，失败时 Node 进程非 0）：
    `PC_PENDING_RENDER_EXIT=0`、
    `UI_SITE_ADMIN_INVITES_CALLS=0`、`UI_SITE_ADMIN_TRANSFER_CALLS=0`、`UI_SITE_ADMIN_ENTRY_VISIBLE=0`、`UI_SITE_ADMIN_RUNTIME_ERRORS=0`、
    `UI_SITE_MEMBER_PENDING_CALLS=0`、`UI_SYSTEM_ADMIN_PENDING_CALLS=0`、
    `UI_MERCHANT_INVITES_CALLS=1`、`UI_MERCHANT_TRANSFER_CALLS=1`、`UI_MERCHANT_ENTRY_VISIBLE=1`、`UI_MERCHANT_BADGE_TOTAL=5`、
    `UI_MERCHANT_UNCACHED_INVITES_CALLS=1`、`UI_MERCHANT_UNCACHED_TRANSFER_CALLS=1`、
    `NEGATIVE_UNGUARDED_PENDING_CALLS=2`。
- 新增 `frontend-pc/tests/staffPendingCountGate-3686.test.mjs`（`node --test`，无 DOM，导入 `node:test`/`assert`/`fs`/`path`）：
  - 角色真值表：导入 `canManageInvitesOnStaffPage`，断言 `site_admin=0`、`site_member=0`、`system_admin=0`、`platform_staff=0`、`merchant_admin=1`、空角色 `0`；
  - 源码静态接线：读取 `StaffManagement.jsx`，定位包含 `invitesApi.pendingCount()` 的 effect 块；断言全文件 `invitesApi.pendingCount()` 恰 1 处、`transferApi.pendingCount()` 恰 1 处，且两者都位于同一 effect 块内并出现在 `if (!canManageInvites)` 守卫之后；断言 effect 依赖数组包含 `location` 与 `canManageInvites`；断言非 `canManageInvites` 分支重置两个 pending state；
  - 可证伪负例：内联旧形态 snippet（无门控 `useEffect(() => { invitesApi.pendingCount(); transferApi.pendingCount() }, [location])`）经同一守卫函数判定为未门控（`STATIC_NEGATIVE_OLD_GATE_RED=1`）；
  - 输出合同 token：`PC_STATIC_TEST_EXIT=0`、`GATE_SITE_ADMIN=0`、`GATE_SITE_MEMBER=0`、`GATE_MERCHANT_ADMIN=1`、`GATE_SYSTEM_ADMIN=0`、`GATE_PLATFORM_STAFF=0`、`STATIC_PENDING_TOTAL=2`、`STATIC_GUARDED_TOTAL=2`、`STATIC_EFFECT_DEPS_OK=1`、`STATIC_NEGATIVE_OLD_GATE_RED=1`。
- 新增 `scripts/verify-3686.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3686`；末行 `verify_lib_finish 3686`；支持 `r1`/`r2`/`r3`/`all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3686/R*.txt`；`dirty` 排除 `docs/evidence/3686` 与 `tmp`；Node 22/Chromium 缺失 exit 2 不得 PASS）：
  - `r1`：Node 22 执行 `node scripts/verify-3686-pc.mjs`（Chromium 渲染 `StaffManagement`），提取/校验 R1 token 写 `docs/evidence/3686/R1-pc-pending-count-render.txt`；
  - `r2`：Node 22 执行 `cd frontend-pc && node --test tests/staffPendingCountGate-3686.test.mjs`，提取/校验 R2 token 写 `docs/evidence/3686/R2-static-gate.txt`；
  - `r3`：Node 22：`cd frontend-pc` ESLint `src/pages/StaffManagement.jsx`（统计 `no-undef=0`）；定向 `node --test src/utils/staffMembersView.test.js src/utils/businessRole.test.js tests/siteMemberEntry.test.mjs tests/siteMemberIA-3492.test.mjs tests/staffPendingCountGate-3686.test.mjs`；fresh `npm run build`（先清除旧 `dist`）；写 `docs/evidence/3686/R3-regression-build.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3686/plan.md`（与本计划评论一致）、`docs/evidence/3686/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3686/pre-ready-3686.json`。

## 被翻转的既有断言（语义变更）

无。本单只收窄非商户管理员角色的 pending-count 请求、补前端门控测试，不改变商户管理员请求/徽标合计行为、既有角色入口文案、API 契约或后端语义；`staffMembersView.test.js`（`canManageInvitesOnStaffPage` 真值表）与 `siteMemberIA-3492.test.mjs`（源码含 `siteEntries.canManageInvites`、唯一 `{INVITE_MANAGE_LABEL}`、`showAddButton={false}` 等）保持原断言并通过 R3 回归。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| `site_admin` 进入人员管理，转出 pending-count 返回 `403 / 40305` | `site_admin` 登录后打开 `/staff` | 挂载 effect 无条件调用 `transferApi.pendingCount()`，无角色门控 | `frontend-pc` 无组件运行器；#3492 Chromium harness 对 `site_admin` stub 200 且不检查调用次数 | `invitesApi.pendingCount()` 在同一 effect 同样无条件 | 在 `StaffManagement.jsx` 用 `canManageInvites` 门控并拆独立 effect | R1 `site_admin` 端点调用次数 0（修复前为 1，必红） | R1 Chromium 真实渲染按角色记录调用；R2 静态门控守卫 |
| `site_admin` 进入人员管理，邀请 pending-count 也被无条件请求（同缺陷） | 同上 | 同上 | 同上 | 两个 pending-count 调用点 | 同 1.1 同一 effect 守卫 | R1 `UI_SITE_ADMIN_INVITES_CALLS=0`（修复前 1，必红） | R2 断言全文件两处调用均在守卫内 |
| 商户管理员徽标计数/入口被误伤（漏请求或合计丢失） | `merchant_admin` 打开 `/staff` | 门控改错角色或删除并发请求、改坏 Badge 表达式 | 既有断言不校验商户管理员 pending-count 调用次数与徽标文案 | 两个端点合计 `invitePending + transferPending` | 保留既有并发调用与 `Badge count` 表达式，effect 依赖保留 `location` | R1 商户管理员两端点各 1 次、`UI_MERCHANT_BADGE_TOTAL=5`、入口可见 1 | R1 商户管理员场景 + R3 既有 PC 回归测试 |
| 平台只读账号（`system_admin` / `platform_staff`）仍发请求 | 平台管理员打开 `/staff` | 若仅用 `siteEntries.canManageInvites` 门控，`system_admin` 为 true（`resolveSiteMemberEntries` 旧语义） | 无平台角色网络调用断言 | `resolveSiteMemberEntries('system_admin').canManageInvites=true` | 用页面既有组合门控 `siteEntries.canManageInvites && canManageInvitesOnStaffPage(effectiveBusinessRole)` 排除平台角色 | R1 `UI_SYSTEM_ADMIN_PENDING_CALLS=0`；R2 `GATE_SYSTEM_ADMIN=0`、`GATE_PLATFORM_STAFF=0` | R2 角色真值表 + R1 DOM 场景 |
| 缓存缺失的商户管理员徽标永不加载（门控死代码） | localStorage 无 `user_business_role`，`/users/me` 返回 `merchant_admin` | 若 effect 仅依赖 `location`，首次渲染门控 false 后角色更新不会重跑请求 | 既有测试未覆盖缓存兜底到权威角色的切换 | `effectiveBusinessRole = meContext.businessRole \|\| readCachedBusinessRole()` | effect 依赖 `[location, canManageInvites]`，角色更新触发一次请求 | R1 `UI_MERCHANT_UNCACHED_INVITES_CALLS=1`、`UI_MERCHANT_UNCACHED_TRANSFER_CALLS=1` | R2 `STATIC_EFFECT_DEPS_OK=1` + R1 uncached 场景 |
| `location` 变化后商户管理员徽标不再刷新 | 商户管理员切换路由/查询参数触发 `location` 变化 | 若重写时丢掉 `location` 依赖或把请求移出 effect | 无 location 刷新断言 | 原挂载 effect `[location]` | 新 effect 依赖数组保留 `location` | R2 静态依赖断言覆盖 `location` 与 `canManageInvites` | R2 源码依赖检查 |
| 角色从商户管理员切到网点角色后残留旧计数 state | 同页角色更新为非商户管理员（如切换账号/缓存与权威值不一致） | 若 `!canManageInvites` 直接 return 不清 state，旧徽标值残留内存 | 无切换清理断言 | 两个 pending state | `!canManageInvites` 分支调用 `setInvitePending(0)` / `setTransferPending(0)` 后 return | R2 静态检查重置分支存在；R1 `site_admin` 入口不可见且无请求 | R2 源码守卫断言 |
| 测试无法检出「无条件请求」回归（测试盲区） | 未来再次删掉门控或改错角色判定 | 既有测试只做纯函数/结构断言，不驱动真实组件 fetch；stub 返回 200 掩盖 403 | `#3492` entries 场景未断言 pending-count 调用次数 | `site_admin` / `site_member` / `system_admin` / `merchant_admin` 四类角色 | 新增 Chromium DOM harness + `node --test` 静态守卫，含 naive 无门控负例 | R1 `NEGATIVE_UNGUARDED_PENDING_CALLS=2` 证明旧形态可检出；R2 `STATIC_NEGATIVE_OLD_GATE_RED=1` | 两个合同行纳入 `verify_lib_finish` 对账，R3 跑回归 |
| 拆分 effect/提前派生 `canManageInvites` 引入编译或 ESLint 错误（未定义变量、hook 顺序） | 修改 `StaffManagement.jsx` 后构建 | 派生变量移动位置或 JSX 引用变化可能触发 `no-undef`/构建失败 | 无构建/ESLint 证据则只能事后发现 | 同文件入口/徽标引用 `canManageInvites` | 只提前纯派生 const、保持 hooks 顶层且顺序稳定；R3 执行 ESLint 与 fresh build | R3 `PC_ESLINT_UNDEF=0`、`PC_BUILD_EXIT=0`（失败即红） | R3 合同行（ESLint JSON + `npm run build`）+ 既有 PC 测试回归 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 PC 人员管理角色化 pending-count 门控：`site_admin` / `site_member` / `system_admin` 不发两个请求且入口不可见；`merchant_admin` 两请求各 1 次且徽标合计 5；缓存缺失商户管理员经 `/users/me` 后请求一次；naive 无门控负例被检出（真实 Chromium DOM 渲染） | `frontend-pc/src/pages/StaffManagement.jsx`、`scripts/verify-3686-pc.mjs` | `bash scripts/verify-3686.sh r1`（Node 22 esbuild 打包真实 `StaffManagement.jsx` + headless Chromium 打开 `/staff` 场景，记录 fetch 调用、徽标 DOM 与 runtime errors） | 场景 `site_admin` / `site_member` / `system_admin` / `merchant_admin` / `merchant_admin_uncached` / `naive_unguarded`；localStorage 角色与 `/users/me` 权威角色一致或缺失缓存；pending-count 端点商户管理员返回 2 与 3，非商户返回 403/40305；`MemoryRouter` 挂载 | PC 浏览器（Chromium DOM 渲染） | `site_admin` 两端点调用为 0、入口不可见、runtime errors 0；`site_member` 与 `system_admin` 两请求合计 0；`merchant_admin` 两请求各 1 次、入口可见、徽标文本 5；uncached 两请求各 1 次；naive 负例总调用 2；token 见 Evidence Contract R1 | `bash scripts/verify-3686.sh r1` → `docs/evidence/3686/R1-pc-pending-count-render.txt` |
| R2 Node 静态接线守卫与角色真值表：`canManageInvitesOnStaffPage` 仅 merchant_admin 为真；两个 pendingCount 调用均在同一 effect 的 `canManageInvites` 守卫内且依赖含 `location`/`canManageInvites`；旧无门控形态负例被检出 | `frontend-pc/tests/staffPendingCountGate-3686.test.mjs`、`frontend-pc/src/pages/StaffManagement.jsx` | `bash scripts/verify-3686.sh r2`（Node 22 `node --test tests/staffPendingCountGate-3686.test.mjs`，无 DOM 静态接线/纯函数） | fix commit 后源码；角色真值表 6 个输入；源码 effect 块与依赖数组；内联旧形态 snippet 负例 | Node 22（静态结构断言，evidence_type static；真实 DOM 证据由 R1 承担） | 角色 token `GATE_SITE_ADMIN=0` `GATE_SITE_MEMBER=0` `GATE_SYSTEM_ADMIN=0` `GATE_PLATFORM_STAFF=0` `GATE_MERCHANT_ADMIN=1`；`STATIC_PENDING_TOTAL=2` `STATIC_GUARDED_TOTAL=2` `STATIC_EFFECT_DEPS_OK=1` `STATIC_NEGATIVE_OLD_GATE_RED=1` `PC_STATIC_TEST_EXIT=0` | `bash scripts/verify-3686.sh r2` → `docs/evidence/3686/R2-static-gate.txt` |
| R3 PC 回归与构建：变更源文件 ESLint `no-undef=0`；既有 PC 人员管理/角色/入口单测回归 + 新静态测试；fresh `npm run build` | `frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/tests/staffPendingCountGate-3686.test.mjs`、`scripts/verify-3686.sh` | `bash scripts/verify-3686.sh r3`（Node 22：`./node_modules/.bin/eslint --no-ignore -f json` 统计 `no-undef`；`node --test` 五个测试文件；`npm run build`） | fix commit 后干净工作树；Node 22；frontend-pc 依赖可用；先清理旧 `dist` 再构建 | PC 构建产物 + Node 单测 | `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_REGRESSION_EXIT=0` `PC_BUILD_EXIT=0` | `bash scripts/verify-3686.sh r3` → `docs/evidence/3686/R3-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | Chromium 真实 DOM 渲染 `StaffManagement`，按角色断言 fetch 调用次数/徽标合计/入口可见/runtime errors + naive 无门控负例 |
| R2 | static | Node `node --test` 角色真值表 + 源码门控/依赖结构断言 + 旧形态负例（evidence_type: static；UI static exemption approved by Architect；真实渲染由 R1 承担） |
| R3 | command | ESLint 变更源文件 `no-undef=0` + 定向 Node 回归 + fresh `npm run build`（不含 UI 行为断言） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 真实 `StaffManagement.jsx`；6 个 Chromium 场景：`site_admin`（cache/me=site_admin）、`site_member`、`system_admin`、`merchant_admin`（cache/me=merchant_admin）、`merchant_admin_uncached`（无缓存 + me=merchant_admin）、`naive_unguarded`（内联无门控组件）；fetch fixture 商户管理员 `invites/pending-count=2`、`transfer/pending-count=3`，非商户返回 403/40305；`/users/me`、`/staff/members`、`/sites/tree` stub | `bash scripts/verify-3686.sh r1`（`node scripts/verify-3686-pc.mjs`；Chromium 打开打包页面渲染真实 `StaffManagement` in `MemoryRouter`） | `docs/evidence/3686/R1-pc-pending-count-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_PENDING_RENDER_EXIT=0` `UI_SITE_ADMIN_INVITES_CALLS=0` `UI_SITE_ADMIN_TRANSFER_CALLS=0` `UI_SITE_ADMIN_ENTRY_VISIBLE=0` `UI_SITE_ADMIN_RUNTIME_ERRORS=0` `UI_SITE_MEMBER_PENDING_CALLS=0` `UI_SYSTEM_ADMIN_PENDING_CALLS=0` `UI_MERCHANT_INVITES_CALLS=1` `UI_MERCHANT_TRANSFER_CALLS=1` `UI_MERCHANT_ENTRY_VISIBLE=1` `UI_MERCHANT_BADGE_TOTAL=5` `UI_MERCHANT_UNCACHED_INVITES_CALLS=1` `UI_MERCHANT_UNCACHED_TRANSFER_CALLS=1` `NEGATIVE_UNGUARDED_PENDING_CALLS=2` | `site_admin` 仍请求任一端点（调用 >0）；`site_member`/`system_admin` 请求 >0；`merchant_admin` 漏请求任一（0）或徽标非 5 或入口不可见；uncached 商户管理员未触发请求；naive 负例未被计数检出；runtime errors >0；Chromium 缺失（exit 2 不得 SKIP）；任一 token 不符 |
| R2 | 真实 `StaffManagement.jsx` 源码 + `staffMembersView.js::canManageInvitesOnStaffPage`；角色输入 `site_admin`/`site_member`/`system_admin`/`platform_staff`/`merchant_admin`/空；内联旧无门控 `useEffect` snippet 负例 | `bash scripts/verify-3686.sh r2`（`cd frontend-pc && node --test tests/staffPendingCountGate-3686.test.mjs`） | `docs/evidence/3686/R2-static-gate.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_STATIC_TEST_EXIT=0` `GATE_SITE_ADMIN=0` `GATE_SITE_MEMBER=0` `GATE_MERCHANT_ADMIN=1` `GATE_SYSTEM_ADMIN=0` `GATE_PLATFORM_STAFF=0` `STATIC_PENDING_TOTAL=2` `STATIC_GUARDED_TOTAL=2` `STATIC_EFFECT_DEPS_OK=1` `STATIC_NEGATIVE_OLD_GATE_RED=1` | 任一角色真值不符；`pendingCount` 调用不在 `canManageInvites` 守卫内或调用总数非 2；依赖数组缺 `location`/`canManageInvites`；旧无门控负例未被判红；node 测试非 0；任一 token 不符 |
| R3 | fix commit 后干净工作树；Node 22；变更源文件 `StaffManagement.jsx`；定向回归 5 个 Node 测试文件；frontend-pc fresh `dist` | `bash scripts/verify-3686.sh r3`（Node 22 ESLint JSON + `node --test` 回归 + `npm run build`） | `docs/evidence/3686/R3-regression-build.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_REGRESSION_EXIT=0` `PC_BUILD_EXIT=0` | ESLint 非 0 或 `no-undef>0`；回归 Node 测试失败（含既有 `staffMembersView`/`businessRole`/`siteMemberEntry`/`siteMemberIA-3492`）；构建非 0；以全量后端测试或 `go test` 作为行级命令（不允许，由批次 gate 承担）；任一 token 不符 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3686`；`contract-tokens.sh --verify` 断言 provenance）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 tokens = `PC_PENDING_RENDER_EXIT`、`UI_SITE_ADMIN_INVITES_CALLS`、`UI_SITE_ADMIN_TRANSFER_CALLS`、`UI_SITE_ADMIN_ENTRY_VISIBLE`、`UI_SITE_ADMIN_RUNTIME_ERRORS`、`UI_SITE_MEMBER_PENDING_CALLS`、`UI_SYSTEM_ADMIN_PENDING_CALLS`、`UI_MERCHANT_INVITES_CALLS`、`UI_MERCHANT_TRANSFER_CALLS`、`UI_MERCHANT_ENTRY_VISIBLE`、`UI_MERCHANT_BADGE_TOTAL`、`UI_MERCHANT_UNCACHED_INVITES_CALLS`、`UI_MERCHANT_UNCACHED_TRANSFER_CALLS`、`NEGATIVE_UNGUARDED_PENDING_CALLS`；R2 tokens = `PC_STATIC_TEST_EXIT`、`GATE_SITE_ADMIN`、`GATE_SITE_MEMBER`、`GATE_MERCHANT_ADMIN`、`GATE_SYSTEM_ADMIN`、`GATE_PLATFORM_STAFF`、`STATIC_PENDING_TOTAL`、`STATIC_GUARDED_TOTAL`、`STATIC_EFFECT_DEPS_OK`、`STATIC_NEGATIVE_OLD_GATE_RED`；R3 tokens = `PC_ESLINT_EXIT`、`PC_ESLINT_UNDEF`、`PC_REGRESSION_EXIT`、`PC_BUILD_EXIT`。
- language：UI 断言使用既有文案 `申请/邀请管理` 与徽标数字 `5`；端点路径与后端注册一致；错误语义为后端真实 `403 / 40305` stub。
- derived values：徽标合计 `2 + 3 = 5`；非商户管理员两个端点调用次数均为 0；`.ant-badge-count` 文本包含 5；布尔 token 为 1/0，exit token 为 0。
- title/section order：R1 先加载场景页面并等待 effect（≥1200ms）后读取调用/DOM；R2 先跑角色真值表后跑静态接线与负例；R3 按 ESLint → 回归测试 → 构建顺序执行，任一失败该行失败。
- provenance：全部产物由 fix commit 之后的干净工作树生成；`evidence.json` 的 `commit` 等于最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3686.sh r1` | `docs/evidence/3686/R1-pc-pending-count-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_PENDING_RENDER_EXIT=0` `UI_SITE_ADMIN_INVITES_CALLS=0` `UI_SITE_ADMIN_TRANSFER_CALLS=0` `UI_SITE_ADMIN_ENTRY_VISIBLE=0` `UI_SITE_ADMIN_RUNTIME_ERRORS=0` `UI_SITE_MEMBER_PENDING_CALLS=0` `UI_SYSTEM_ADMIN_PENDING_CALLS=0` `UI_MERCHANT_INVITES_CALLS=1` `UI_MERCHANT_TRANSFER_CALLS=1` `UI_MERCHANT_ENTRY_VISIBLE=1` `UI_MERCHANT_BADGE_TOTAL=5` `UI_MERCHANT_UNCACHED_INVITES_CALLS=1` `UI_MERCHANT_UNCACHED_TRANSFER_CALLS=1` `NEGATIVE_UNGUARDED_PENDING_CALLS=2` | 同左 | `site_admin`/`site_member`/`system_admin` 任一端点调用 >0；`merchant_admin` 漏请求或徽标非 5 或入口不可见；uncached 场景未请求；naive 负例未检出；runtime errors >0；Chromium 缺失当 SKIP；任一 token 反向 | dev |
| R2 | `bash scripts/verify-3686.sh r2` | `docs/evidence/3686/R2-static-gate.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_STATIC_TEST_EXIT=0` `GATE_SITE_ADMIN=0` `GATE_SITE_MEMBER=0` `GATE_MERCHANT_ADMIN=1` `GATE_SYSTEM_ADMIN=0` `GATE_PLATFORM_STAFF=0` `STATIC_PENDING_TOTAL=2` `STATIC_GUARDED_TOTAL=2` `STATIC_EFFECT_DEPS_OK=1` `STATIC_NEGATIVE_OLD_GATE_RED=1` | 同左 | 角色真值不符；pendingCount 未受 `canManageInvites` 守卫或调用数非 2；依赖缺 `location`/`canManageInvites`；旧无门控负例未判红；node 测试非 0；任一 token 反向 | dev |
| R3 | `bash scripts/verify-3686.sh r3` | `docs/evidence/3686/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_REGRESSION_EXIT=0` `PC_BUILD_EXIT=0` | 同左 | ESLint 非 0 或 `no-undef>0`；既有定向 Node 回归失败；构建非 0；以全量后端测试或 `go test` 作为行级命令（不允许，由批次 gate 承担）；任一 token 反向 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3686/R1-pc-pending-count-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3686/R2-static-gate.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3686/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① PC 页面挂载请求与角色门控 = `frontend-pc/src/pages/StaffManagement.jsx:70-79,98-151,752,779-785`；② 后端权限与端点 = `backend/main.go:496,502`（`RequireCusPerm("member:invite")`）与 `backend/handlers/member_invite_2114.go:283` / `backend/handlers/site_member_transfer.go:656`；③ 角色派生唯一出口 = `frontend-pc/src/utils/siteMemberEntry.js:47-151` + `frontend-pc/src/utils/staffMembersView.js:115-135`（`canManageInvitesOnStaffPage`）；④ 业务角色缓存/权威值 = `frontend-pc/src/utils/businessRole.js:20-168` 与 `GET /api/users/me`；⑤ 现有 UI 规范 = `docs/spec/ui/ui.md` §3.28.1/§3.28.2/§3.28 角色入口表（L4367、L4385、L4470-4477、L4482）；⑥ API 规范 = `docs/spec/api/api.md:571,685`；⑦ 测试模式 = `scripts/verify-3492-ui.mjs`（esbuild + headless Chromium）与 `frontend-pc/tests/*.test.mjs`（`node --test`）；⑧ 证据框架 = `scripts/verify-lib.sh` + `scripts/contract-tokens.sh`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- frontend-pc/src/pages/StaffManagement.jsx`；`git grep -n 'pendingCount\|canManageInvites\|transferPending' origin/develop -- frontend-pc/src/pages/StaffManagement.jsx frontend-pc/src/services/api.js`；若同区域已被他人改动或与当前基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/ui/ui.md` 已把申请/邀请管理入口与徽标限定在商户管理员（L4367、L4470-4477、L4482），`docs/spec/api/api.md` 已记录两端点与权限（L571、L685）；本单实现收敛到文档语义，无 `## Core Update` / `## 核心修改` 需求；`docs/cases/h5-weapp-differences.md` 无新增差异（纯 PC）；`README.md` 无相关描述，无需同步。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/admin/invites/pending-count` | `backend/main.go:496`；`RequireCusPerm("member:invite")`；`MerchantInvitesPendingCount` | 商户管理员徽标请求（被门控）；非商户管理员不得请求 |
| `GET /api/admin/member-transfer-requests/pending-count` | `backend/main.go:502`；`RequireCusPerm("member:invite")`；`MerchantTransferPendingCount` | 商户管理员转出待审批计数（被门控）；Issue 40305 现象端点 |
| `GET /api/users/me` | `backend/main.go:818`；`staffHandler.GetCurrentUser` | 页面加载权威 business_role（缓存阻断时更新门控触发计数请求） |
| `GET /api/staff/members` | `backend/main.go:254`；`NewStaffMembersHandler().List` | 页面挂载人员列表（回归不被门控改动影响） |
| `GET /api/sites/tree` | `backend/main.go:528`；`siteHandler.GetSiteTree` | 页面挂载网点树（回归不被门控改动影响） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3686/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划端点引用均可在注册表命中。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`/`node --test`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。`frontend-diag` 触发关键词检查：Issue 为已定位的 Network/日志 40305 噪音，根因由 Issue 直接给出（`StaffManagement.jsx:140-151` 无条件请求），适用「直接修复捷径」，无需向用户索取 Console 截图或额外诊断日志。工具盲区：Chromium harness 的 `--dump-dom` 不执行真实微信原生渲染（本单纯 PC，不涉及 weapp）；fetch stub 覆盖页面挂载所需的 5 个端点，未覆盖的页面交互（创建/邀请弹窗）不在本单范围；Node 静态测试用源码结构扫描（effect 块/守卫/依赖），由 R1 真实 DOM 行为断言兜底；Chromium 缺失时 runner 判 FAIL exit 2 不得 SKIP；真实预生产账号复测（163 site_admin）归人工验收清单（部署侧/人工项，不在本单运行）。
- **数据初始化/执行顺序**：修改 `StaffManagement.jsx`（提前 `canManageInvites` + 拆分/门控 pending-count effect，移除 L752 重复声明） → 新增 `frontend-pc/tests/staffPendingCountGate-3686.test.mjs` 与 `scripts/verify-3686-pc.mjs` → 新增 `scripts/verify-3686.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3686.sh all` 生成 R1–R3 产物 → 生成 `docs/evidence/3686/plan.md` / `evidence.json` / `pre-ready-3686.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 请求门控复用现有唯一角色判定 `canManageInvites = siteEntries.canManageInvites && canManageInvitesOnStaffPage(effectiveBusinessRole)`（仅 `merchant_admin` 为真；排除 `system_admin`/`platform_staff` 平台只读、`site_admin`/`site_member`、空/未知）；后端 `RequireCusPerm("member:invite")` 仍为最终权威，不新增 localStorage 权限位判断 | Architect（依据 Issue 期望、`StaffManagement.jsx:752`、`staffMembersView.js:115-135`、`siteMemberEntry.js:47-151`、`docs/spec/ui/ui.md:4470-4477`） | 已锁定：R1 角色调用 token、R2 `GATE_*` 真值表 token | 无 |
| D2 effect 结构：`fetchStaffList`/`fetchSiteTree` 保持 `[location]`；pending-count 拆为独立 effect，首行 `if (!canManageInvites) { reset states; return }`，依赖 `[location, canManageInvites]`，保留两个并发请求与 `.catch` 忽略（不阻塞徽标；不改商户管理员行为） | Architect（依据 Issue「保留商户管理员徽标计数行为不变」与 React 闭包/依赖语义） | 已锁定：R2 `STATIC_GUARDED_TOTAL=2`、`STATIC_EFFECT_DEPS_OK=1`；R1 商户与 uncached 场景 | 无 |
| D3 角色来源采用现有 `effectiveBusinessRole = meContext.businessRole \|\| readCachedBusinessRole()`（缓存兜底 + `/users/me` 权威更新）；缓存缺失时初始不请求，权威值返回商户管理员后由 `canManageInvites` 依赖变化触发一次请求 | Architect（依据 `StaffManagement.jsx:70,98-114` 与 `businessRole.js` #2686 设计，避免 /users/me 抖动锁死商户管理员） | 已锁定：R1 `UI_MERCHANT_UNCACHED_INVITES_CALLS=1`、`UI_MERCHANT_UNCACHED_TRANSFER_CALLS=1` | 无 |
| D4 测试与证据形态：R1 用真实 Chromium DOM 渲染断言调用次数/徽标/入口/runtime errors + naive 无门控负例；R2 用 `node --test` 角色真值表 + 源码静态门控/依赖断言 + 旧形态负例（UI static exemption approved by Architect）；R3 用 ESLint `no-undef=0` + 定向回归 + fresh build；不把 build 通过当作 UI 行唯一证据 | Architect（依据 Issue「补前端测试覆盖」与 `verification-matrix.md` / 既有 #3492/#3680 证据模式） | 已锁定：R1 render tokens、R2 static tokens、R3 build tokens；Evidence Types 三行登记 | 无 |
| D5 文档/跨端边界：`docs/spec/ui/ui.md` §3.28 已规定徽标属于商户管理员入口，`docs/spec/api/api.md` 记录端点权限，本单实现对齐文档，不触发 `[Core Update Required]`；不改 `README.md` / 核心文档 / 移动端（纯 PC） | Architect（依据 AGENTS 核心文档只读核对） | 已锁定：无 Core Update 章节；Out of Scope 列出不改文档/移动端 | 无 |
| D6 标签/检查模块与运行边界：`WARN:CHECK_UNKNOWN_TAG` 对 `status:todo`/`size:S`/`frontend` 登记为流程/规模/宽泛标签；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`；被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；analyze 阶段保持 light 只读 | Architect | 已登记；无未知业务标签 | 无 |
| D7 计划工作量：Issue `size:S` 与本单实际匹配（1 个 PC 源文件 + 2 个测试/渲染脚本 + 1 个证据 runner + 3 个证据产物；无迁移/无新增端点/无新增页面），Workload 标 S | Architect（按仓库 Workload 口径） | 已在 `### Workload` 写入 `Size: S` | 无 |

## Out of Scope

- 不修改后端 handler / middleware / 路由 / 数据库 / 模型 / 迁移；两个 pending-count 端点仍由 `RequireCusPerm("member:invite")` 权威门控。
- 不修改移动端 `frontend-mobile`（H5/weapp）、不改 `docs/cases/h5-weapp-differences.md`（纯 PC 无跨端差异）。
- 不改变 `merchant_admin` 的徽标合计语义（`invitePending + transferPending`）、徽标样式/位置、两个并发请求失败互不阻塞的既有行为；不新增加载态或错误提示。
- 不修改 `siteEntries` / `canManageInvitesOnStaffPage` / `resolveSiteMemberEntries` 角色真值表与既有入口（创建员工/批量导入/网点成员管理/添加成员/直属成员管理）行为。
- 不修改核心文档（`docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md` 等）与 `README.md` / `docs/cases/repair-service.md`。
- 不运行全量 `go test ./...` / 全量 pre-ready 作为行级证据（由批次 gate 承担）；不执行预生产部署、163 账号真机/预生产人工复测（accept 后人工验收清单处理）；不修改与本单无关的既有测试断言。

### Workload

- Size: S
- Basis: 1 个产品源文件（`frontend-pc/src/pages/StaffManagement.jsx` 门控与 effect 拆分）+ 1 个 Node 静态测试 + 1 个 Chromium DOM 渲染脚本 + 1 个证据 runner（3 行合同：DOM render、静态守卫、ESLint/回归/构建）+ 3 个证据产物 + plan/evidence/pre-ready；纯 PC，无迁移、无新增端点、无新增页面
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-pc/src/pages/StaffManagement.jsx`
- `frontend-pc/tests/staffPendingCountGate-3686.test.mjs`
- `scripts/verify-3686-pc.mjs`
- `scripts/verify-3686.sh`

证据产物：

- `docs/evidence/3686/plan.md`
- `docs/evidence/3686/R1-pc-pending-count-render.txt`
- `docs/evidence/3686/R2-static-gate.txt`
- `docs/evidence/3686/R3-regression-build.txt`
- `docs/evidence/3686/evidence.json`
- `docs/evidence/3686/pre-ready-3686.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

