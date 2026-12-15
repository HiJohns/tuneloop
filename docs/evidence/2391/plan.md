## Accepted Plan (Rev 5)

Issue: #2391 — [Sub-task of #2384] S1: 人员管理 IA 壳（Tab「直属成员 / 全体成员」+ 聚合数据源 + 平台管理员只读）
Checks-Index: v1
Tags: code:go, code:js, api-contract, doc

## Rev 5 范围（仅依赖元数据；实现与验收契约逐字沿用 Rev.4）

> **本修订不改变任何实现步骤、Verification Matrix、Evidence Contract、G0 与 Files**。
> Rev.4 仍是实现与验收基线；Rev.5 只修「依赖元数据」并记录本轮只读复核。

- **触发**：2026-12-13 11:42Z `/work 2391` 被依赖门禁判 `HOLD 2392 blocked-dependency`。
  根因：`scripts/work_deps.sh` 读取 Issue body **加全部评论**且无计划版本过滤，被取代的 Rev.1
  计划评论在依赖小节里写了「下游 #2392、#2393」→ 被解析成本单**前置**依赖 → 本单与两下游互相 HOLD。
- **本轮动作（元数据归一，零代码）**：
  1. Rev.1 计划评论的依赖小节标题改为 `## Peer & Downstream Issues`，下游行改写为「#2392、#2393
     是本单的**下游**（它们依赖本单）」，Rev.1 其余原文逐字保留；
  2. Rev.3 修订评论的 `### 依赖与顺序` 改为 `### 实施顺序与下游 Issue（非依赖声明）`，消除
     `WARN:未识别的依赖小节标题` 噪音与潜在误解析面；
  3. 复验：`bash scripts/work_deps.sh --list-deps <body+comments>` 仅输出 `2386`（`status:done`），
     `bash scripts/work_deps.sh 2391` → `PROCEED`。
- **根因下沉**：工具侧「评论历史无版本过滤 + 下游行被当边」缺口另立上游 Issue
  `HiJohns/opencode#492`（本单不含工具改动，见 D12）。
- **实现起点**：`origin/issue-2391` 上留有 Rev.1/Rev.2 时代的旧实现（`859b0933`：`App.jsx`
  菜单收敛 + 旧路由重定向 + `StaffManagement` Tab 雏形）。Rev.4 已把菜单/重定向移出本单
  （Out of Scope 明确不动 `App.jsx`），**/work 必须从当前 `develop` 重新实现，不得以该提交作为
  完成依据，也不得沿用其 `App.jsx` 改动**。

### 本轮只读复核（2026-12-13，light 节点）

| # | 复核事实 | 命令 | 结果 |
|---|---|---|---|
| C1 | `GET /api/staff/members` 仍注册 | `grep -n "staff/members" backend/main.go` | `backend/main.go:254` ✅ |
| C2 | 前端对聚合端点零消费 | `grep -rn "staff/members" frontend-pc/src` | 0 命中 ✅ |
| C3 | 无 `staffMembersView.js` / `staffMembersApi` | `grep -rn "staffMembersApi" frontend-pc/src` | 0 命中 ✅ |
| C4 | `/staff` 仍读 `personnelApi.list` | `grep -n "personnelApi.list" frontend-pc/src/pages/StaffManagement.jsx` | `:146` ✅ |
| C5 | 平台管理员仍下发创建入口 | `grep -n "techRoleAllowed" frontend-pc/src/pages/StaffManagement.jsx` | `:692` 含 `businessRole === 'system_admin'` ✅ |
| C6 | `api.md` 未登记该端点 | `grep -n "staff/members" docs/spec/api/api.md` | 0 命中 ✅ |
| C7 | `ui.md` D7 引用行未漂移 | `grep -n "2247" docs/spec/ui/ui.md` | `:2810` ✅ |

[Core Update Required]

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,code:js,api-contract,doc" --files "backend/handlers/staff_members.go,backend/handlers/staff_members_2386_test.go,backend/handlers/staff_members_direct_2391_test.go,frontend-pc/src/services/api.js,frontend-pc/src/pages/StaffManagement.jsx,frontend-pc/src/utils/staffMembersView.js,frontend-pc/src/utils/staffMembersView.test.js,scripts/verify-2391.sh,scripts/verify-2391.mjs,docs/spec/ui/ui.md,docs/spec/features.md,docs/spec/api/api.md,docs/evidence/2391/plan.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> - `WARN:CHECK_CAP dropped=…`：以下模块按「未选中即禁止打开」执行内联最小步骤并登记——
>   `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md ## Core Documents` 逐项核对见下方「Core Document 一致性扫描」与 D8）、
>   `SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：核心文档三处改动由 R5 静态断言逐条覆盖）、
>   `SKIP:CHECK_NOT_SELECTED reachability`（内联：本单新增前端入口 = Tab 切换 + 三处按钮门控，全部落在 R4 真实 DOM 的点击/可见断言上；后端新增分支 = `scope=direct` 谓词，由 R2/R3 红绿双向覆盖）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：D9 规定列表失败必须回传后端中文 `message`，禁止空列表兜底）、
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：控件可见可点由 R4 的真实 DOM 渲染 + click 驱动承担，不以源码 grep 代替）、
>   `SKIP:CHECK_NOT_SELECTED evidence-provenance`（内联：`## Artifact Provenance` + runner `verify_lib_provenance` / `verify_lib_finish`）、
>   `SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：本单零 DDL、零模型变更，只读 `users.iam_sub` / `tenant_id` / `org_id` / `position` 四个既有列）、
>   `SKIP:CHECK_NOT_SELECTED enum-validation`（内联：新增取值仅 `scope=direct|all`（后端已存在并校验）与 `identity=admin|staff|technician`（复用 `identityRoles`），无新枚举写入）。
> - `WARN:CHECK_UNKNOWN_TAG`：无（本轮未传未索引的标签）。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `awk` / `ls`、只读代码阅读，以及 `select-checks.sh --list`、`work_deps.sh --list-deps`、`api-endpoint-check.sh --check`、`plan-lint.sh`、`contract-tokens.sh --lint-plan`；**未**运行 `go build/test`、`npm build/test`、`make`、全量 pre-ready，未创建 worktree。运行期证据由 `/work` 生成。

## Core Update（核心文档改动，[Core Update Required]）

> 对应 D8；实现顺序 = **文档先行**，随后代码。三份核心文档逐条登记「当前状态 → 修改内容 → 原因」。

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §3.28.1（约 :4029-4036） | 只写「邀请管理 / 直属成员管理」两个入口，无 Tab、无 `?scope=`、无平台管理员只读口径 | 增「直属成员（默认）/ 全体成员」Tab、数据源 `GET /api/staff/members`、`?scope=direct` 与 `?scope=all` 的 URL 同步（`replace` 不新增历史项，非法值回落默认）、平台管理员只读 | 入口收敛为单入口后，设计文档必须给出 Tab 与 URL 契约；#2393 的重定向落点（`?scope=`）依赖它 |
| `docs/spec/ui/ui.md` §3.31 入口表（约 :4089-4096） | 无平台管理员行；商户管理员行未写 Tab 口径 | 补「平台管理员 → 只读（无创建/批量导入/邀请）」；商户管理员行补「直属成员 / 全体成员」Tab 与默认 `direct` | D4 裁定（#2384 Rev.3 范围 4）取代 #2679 在本页的 `system_admin` 创建旁路 |
| `docs/spec/ui/ui.md` §3.28「创建维修师」（约 :2801-2810） | 门控写 `(merchant_admin || system_admin)`，并保留「已知限制（#2247）：平台管理员可见该入口但返回 40310」 | `/staff` 改为平台管理员**不可见**该入口（`/staff/direct` 口径不变）；改写该「已知限制」段 | 该入口对平台管理员本就是 `40310` 死路，D4 收敛为不下发 |
| `docs/spec/features.md:97` | 人员管理只写「按姓名和网点搜索」 | 补「直属成员（默认）/ 全体成员」Tab 与「身份（管理员 / 员工 / 维修师）」筛选 | 功能清单与 IA 对齐 |
| `docs/spec/api/api.md` §10.18.9（新增） | 无 `GET /api/staff/members` 章节（grep 0 命中） | 登记 query（`scope`/`identity`/`site_id`/`status`/`keyword`/`page`/`page_size`）、响应行（含新增 `has_iam`、`attribution_missing`、`position`）、权限矩阵、`scope=direct` 的真直属+商户级师傅口径（#2747 谓词）与可见性过滤 | F14/F17：端点已上线但未登记；三个派生字段属契约增补 |

## 现状核对（只读，可复现）

| # | 事实 | 位置 |
|---|------|------|
| F1 | `/staff` 当前数据源是 `personnelApi.list` → `GET /api/admin/personnel`；页面无 Tab，只有「只看直属员工（含维修师傅）」checkbox + 姓名/网点两个筛选 | `frontend-pc/src/services/api.js:498-500`；`frontend-pc/src/pages/StaffManagement.jsx:137-152`、`:805-825` |
| F2 | `GET /api/staff/members` 后端已就绪（#2386 已 done），**前端零消费** | `backend/main.go:254`；`backend/handlers/staff_members.go:92`；`grep -rn "staff/members" frontend-pc/src` = 0 命中 |
| F3 | 端点查询参数：`scope=direct|all`（默认 `direct`，非法值 400）、`identity=admin|staff|technician`、`site_id`、`status`、`keyword`、`page`、`page_size` | `backend/handlers/staff_members.go:99-113`、`:153-186` |
| F4 | 端点响应行字段：`user_id/username/name/phone/email/status/role/merchant_role/identities[]/sites[]{id,name,roles}/is_direct/joined_at`；**没有** `iam_sub`、`attribution_missing`、`position`、单值 `site_name` | `backend/handlers/staff_members.go:38-56`、`:240-256`、`:296-304` |
| F5 | `scope=direct` 现以 `mm.user_id IS NOT NULL` 判定，`merchant_members` JOIN **未加角色白名单** → `member`/`site_member`/`site_admin` 影子行被当成「直属」（#2747 的 Out of Scope 明写「若日后接线须复用 `services.DirectMerchantRoles()`」） | `backend/handlers/staff_members.go:145-165`；`backend/services/role_derive.go:47-84`；`docs/evidence/2747/plan.md:160-161` |
| F6 | `is_direct` / `merchant_role` 由第二条 `merchant_members` 查询得出，同样无角色白名单 → 网点成员若带影子行会被标成「直属」 | `backend/handlers/staff_members.go:207-218`、`:280-296` |
| F7 | 网点角色（site_admin/site_member）以 `sm.site_id IN (…本人网点…)` 收敛；若默认走 `scope=direct`，再加 `mm.user_id IS NOT NULL` → 只返回「既是网点成员又是商户直属」的人，默认页近乎空 | `backend/handlers/staff_members.go:129-140`、`:161` |
| F8 | 平台管理员在建商户员工/维修师上是**死路**：`POST /api/users` 对 `system_admin` 返回 `40310`「平台管理员仅可创建商户管理员」 | `backend/handlers/user_staff.go:247` |
| F9 | 但前端仍下发这两个入口：`resolveSiteMemberEntries('system_admin')` → `canCreateStaff: true`，且 `techRoleAllowed` 含 `system_admin` → 「创建员工」「批量导入」「创建维修师」三个按钮对平台管理员可见 | `frontend-pc/src/utils/siteMemberEntry.js:64-69`；`frontend-pc/src/pages/StaffManagement.jsx:692-694`、`:737-748`、`:773-777` |
| F10 | 表格行操作依赖 `record.id`（rowKey/编辑/重置密码/删除）、`record.iam_sub`（「未激活」标签 + 行高亮 + 「激活」按钮）、`record.site_name`、`attribution_missing`（「归属缺失」标签） | `frontend-pc/src/pages/StaffManagement.jsx:529-600`、`:838-864`、`:867-870` |
| F11 | 既有 #2386 用例把**影子角色**当直属 seed（`site_member`/`site_admin`），修复谓词后这些断言会红 → 必须同批翻转 | `backend/handlers/staff_members_2386_test.go:109`、`:110`、`:161`、`:182`、`:203`、`:243` |
| F12 | `buildPersonnelQuery` 只被 `/staff` 使用；`/staff/direct` 走内联参数（因此本单不动该模块，也不改 `/staff/direct`） | `frontend-pc/src/utils/personnelQuery.js`；`frontend-pc/src/pages/DirectMemberManagement.jsx:49-52` |
| F13 | core doc 现状：`ui.md` §3.28.1 只写「邀请管理 / 直属成员管理」两个入口，§3.31 的入口表没有平台管理员行；`features.md` 只写「按姓名和网点搜索」 | `docs/spec/ui/ui.md:4029-4036`、`:4089-4096`；`docs/spec/features.md:97` |
| F14 | `api.md` §10.18 无 `GET /api/staff/members` 章节（`grep -n "staff/members" docs/spec/api/api.md` = 0） | `docs/spec/api/api.md:7531-7562` |
| F15 | frontend-pc 无 vitest/jsdom；既有前端证据形态 = `node --test`（`src/utils/*.test.js`）+ esbuild 打包真实组件 + headless Chromium `--dump-dom` | `frontend-pc/package.json:6-11`；`scripts/verify-3266.mjs:1-20` |
| F16 | handlers 包测试需要一次性 PG：`TUNELOOP_TEST_DB` + `POSTGRES_HOST/PORT/USER/PASSWORD`；`TestMain` 负责建库/迁移；本机 `127.0.0.1:15433` 已有测试库实例 | `backend/handlers/main_test.go:30-47`、`:135-160`；`scripts/verify-3265.sh:50-57` |
| F17 | `#2386` Issue 契约明确「平台管理员…不可见创建入口（前端职责）」与响应字段清单；本次新增 `has_iam` / `attribution_missing` / `position` 属**契约增补**，须同步 `api.md` | `gh issue view 2386`（正文「权限（D4 口径）」「功能要求 1」） |
| F18 | **聚合端点漏维修师**：`POST /api/users {user_type:'repair_technician'}` 只建 `technician_profiles`，**不建** `merchant_members` 行；而聚合的 membership 谓词只有 `mm`/`sm` → 商户级维修师在 `direct` 与 `all` 两侧都不出现。对照：`/admin/personnel` 显式并入 `technician_profiles`（`direct=true` 时也含师傅） | `backend/handlers/user_staff.go:588-613`；`backend/handlers/staff_members.go:145-165`；`backend/handlers/personnel.go:190-210`、`:152-154` |
| F19 | **聚合端点无可见性过滤**：查询是 `db.Table("users")`（`models.User.DeletedAt` 是普通 `*time.Time`，GORM 软删不生效），既无 `deleted_at IS NULL` 也无 `status IN (active,pending)` → 停用/废止/已删账号会出现在新列表里（`/admin/personnel` 两者都有） | `backend/handlers/staff_members.go:145-186`；`backend/models/models.go:54`；`backend/handlers/user_cache.go:27-32`；`backend/handlers/personnel.go:217-219` |
| F20 | 聚合响应无 `position`（自由文本职位）→ 直接换数据源会丢掉「职位」列信息（`users.position` 存在且创建表单仍在写它） | `backend/handlers/staff_members.go:38-56`；`backend/handlers/user_staff.go`（创建表单写 `position`） |

## 变更设计

### D1 数据源唯一化：`GET /api/staff/members`

- `/staff` 列表数据源改为此端点；`scope` 由 Tab 决定（`direct` / `all`）。
- 删除「只看直属员工（含维修师傅）」checkbox（被 Tab 取代），保留姓名/网点筛选，并新增「身份」筛选（`identity=admin|staff|technician` 对应「管理员 / 员工 / 维修师」）。
- 查询参数唯一出口：`frontend-pc/src/utils/staffMembersView.js::buildStaffMembersQuery`（空值省略；`scope` 恒有值；`page`/`page_size` 原样）。
- 失败不得静默：`catch` 走 `userFacingErrorMessage(error, '加载人员列表失败')`，不得以空列表代替（沿用本页既有口径）。

### D2 角色 → Tab 策略（唯一判定 `resolveStaffScopePolicy`）

| businessRole | Tab | 默认 scope | 可切换 | 依据 |
|---|---|---|---|---|
| `merchant_admin` | 直属成员 / 全体成员 | `direct` | 是 | Rev.3 范围 1；D6 修复后 `direct` = 真直属 ∪ 商户级师傅（与今日「只看直属员工（含维修师傅）」同口径） |
| `system_admin` / `platform_staff` | 直属成员 / 全体成员 | `direct` | 是 | Rev.3 范围 4（可切 Tab，只读） |
| `site_admin` / `site_member` | 无 Tab（单一列表） | `all` | 否 | F7：网点角色 `direct` 近乎空；后端已把 `all` 收敛到本人网点 |
| 未知 / 空 | 直属成员 / 全体成员 | `direct` | 是 | 沿用 #2934 D5「`/users/me` 抖动不得锁死」，后端守卫是权威 |

### D3 Tab 状态与 URL `?scope=` 同步

- Tab 状态读写 `?scope=direct|all`（`useSearchParams` + `replace`，不新增历史项）；缺省/非法值 → 回落 D2 的默认 scope。
- 仅 D2 有 Tab 的角色读 `?scope=`；网点角色忽略该参数（恒 `all`）。
- 理由：Rev.3 把旧 URL 下线归 #2393，而 #2393 的重定向落点必须是本页可消费的 `?scope=`；本单先把落点做实，避免 #2393 落地时再造一次 Tab 状态。

### D4 平台管理员只读（Rev.3 范围 4，翻转 #2679 在 `/staff` 的旁路）

- `system_admin` / `platform_staff` 在本页**不下发**：`创建员工`、`批量导入`、`创建维修师`（三者对平台管理员均为 `40310` 死路，见 F8/F9）。Tab 仍可见、可切。
- 实现落点：新纯函数 `canCreateMemberOnStaffPage(businessRole)`（内部复用 `resolveSiteMemberEntries` + 平台角色排除）；页面用它门控上述三个按钮，`canCreateTechnician` 的 `system_admin` 旁路在本页改为 `!isPlatformAdmin && canCreateTechnician`。
- `resolveSiteMemberEntries` 本身**不改**（`site_admin` 的「网点成员管理 / 申请加入」与其它调用点语义保持不变），避免影响 #2934 的既有断言。

### D5 行字段适配（避免切换数据源后丢语义）

后端在 `staffMemberRow` 增量补三个**已存在于 `users` 表**的派生字段（无 DDL）：

| 字段 | 语义 | 来源 |
|---|---|---|
| `has_iam` (`bool`) | 是否存在 IAM 账号；`false` = 「未激活」 | `users.iam_sub <> ''`（`backend/handlers/user_staff.go:740-743` 同一判定） |
| `attribution_missing` (`bool`) | 商户/组织归属为 nil UUID（#2526 存量数据标记） | `isNilAttribution(users.tenant_id) \|\| isNilAttribution(users.org_id)`（复用 `backend/handlers/personnel.go:474-489`） |
| `position` (`string`) | 自由文本职位（F20，保住既有列信息） | `users.position` |

前端 `toStaffMemberRow` 做一次适配：`id ← user_id`（rowKey 与编辑/重置密码/删除/激活全部沿用 `id`）、`sites[].name` 聚合为「A、B」、`identities[]` 映射中文标签（去重保序）、上述三字段透传。列集合：姓名 / 身份 / 所属网点 / 职位 / 邮箱 / 手机号 / 状态 / 操作。

### D6 聚合口径与 `/admin/personnel` 对齐（否则换数据源就丢行/多行）

`backend/handlers/staff_members.go` 四处修正，均为「切换到该端点后不得出现可见回归」的必要条件：

| # | 修正 | 现状 → 目标 | 依据 |
|---|---|---|---|
| D6.1 | 直属角色白名单 | `mm` JOIN 与 `directs` 查询加 `LOWER(role) IN services.DirectMerchantRoles()` → 影子 `member`/`site_member`/`site_admin` 不再算直属，也不进 `all` | F5/F6；`docs/evidence/2747/plan.md:160-161` 的接线义务 |
| D6.2 | 维修师来源 | `technician_profiles` 并入 membership 谓词：`scope=direct` = 真直属 ∪ 师傅；`scope=all` = 真直属 ∪ 网点 ∪ 师傅；师傅行 `is_direct=true`、`merchant_role='repair_technician'`、`identities` 含 `repair_technician`、`joined_at` 并入 `tp.created_at` | F18 |
| D6.3 | 可见性过滤 | 追加 `users.deleted_at IS NULL` 与 `users.status IN ('active','pending')`（复用 `visibleUserStatuses`），与 `/admin/personnel` 同口径 | F19 |
| D6.4 | 展示字段 | 见 D5（`has_iam` / `attribution_missing` / `position`） | F4/F20 |

- 不改 `scope` 默认值、不改权限分支、不加写路由；`site_id` 筛选仍排除师傅（不属网点，与 `/admin/personnel` 一致）。
- `identity=technician` 追加 `OR tp.user_id IS NOT NULL`，使「身份=维修师」不再只依赖 `users.role`（F18 的同一判据）。

### D7 语义变更：翻转既有断言

| 文件:行 | 旧（现状） | 新（目标） | 理由 |
|---|---|---|---|
| `backend/handlers/staff_members_2386_test.go:109` | `f.direct(t, u1, "site_member", …)` | `"merchant_staff"` | D6：#2747 谓词下 `site_member` 是影子 |
| `backend/handlers/staff_members_2386_test.go:110` | `f.direct(t, u2, "site_admin", …)` | `"merchant_admin"` | 同上 |
| `backend/handlers/staff_members_2386_test.go:161` | `f.direct(t, u1, "site_member", …)` | `"merchant_staff"` | 同上（该行断言「跨网点不可见」，语义不变） |
| `backend/handlers/staff_members_2386_test.go:182` | `f.direct(t, u1, "site_member", …)` | `"merchant_staff"` | 同上（默认 scope=direct 必须命中 1 行） |
| `backend/handlers/staff_members_2386_test.go:203` | `f.direct(t, u1, "site_member", …)` | `"merchant_staff"` | 同上（平台管理员可读 ≥1 行） |
| `backend/handlers/staff_members_2386_test.go:243` + 断言 `:255` | `f.direct(t, u1, "site_admin", …)`；`assert.Equal("site_admin", merchant_role)` | `"merchant_staff"`；`assert.Equal("merchant_staff", merchant_role)` | 同上；影子形态改由 R2 新用例作负例 |
| `frontend-pc/src/pages/StaffManagement.jsx:692` | `techRoleAllowed = isMerchantAdmin \|\| businessRole === 'system_admin'` | 同式再与 `!isPlatformAdmin` 合取（D4） | #2384 Owner 裁定（2026-12-10）D4 取代 #2679 的 `system_admin` 旁路 |
| `docs/spec/ui/ui.md:2800-2810` | 「入口…门控 `(merchant_admin \|\| system_admin)`」「已知限制（#2247）：平台管理员可见该入口，但…40310」 | 平台管理员**不可见**该入口（`/staff`），`/staff/direct` 口径不变 | D4 |

其余与 #2386/#2747 语义一致的断言保持不动（`TestStaffMembersIdentityRoles_2386`、`TestStaffMembersDirectIsolation_2386` 使用 `merchant_staff` 已是新口径）。

新增（非翻转，D6.2/D6.3 的收益）：聚合端点开始包含商户级师傅、并过滤停用/废止/已删账号。`TestStaffMembersAggregate_2386` 的夹具没有 `technician_profiles` 行、用户状态全为 `active`，因此该用例计数仍为 5（不需要翻转）。

### D8 核心文档同步

| 文档 | 改动 |
|---|---|
| `docs/spec/ui/ui.md` §3.28.1 | 增「直属成员（默认）/ 全体成员」Tab、数据源 `GET /api/staff/members`、`?scope=` 同步、平台管理员只读 |
| `docs/spec/ui/ui.md` §3.31 | 入口表补「平台管理员 → 只读（无创建/批量导入/邀请）」；商户管理员行补 Tab 口径 |
| `docs/spec/ui/ui.md` §3.28「创建维修师」 | 翻转 `system_admin` 旁路与「已知限制（#2247）」段（D7） |
| `docs/spec/features.md:97` | 人员管理一行补 Tab + 身份筛选口径 |
| `docs/spec/api/api.md` §10.18.9（新增） | 登记 `GET /api/staff/members`：query（`scope/identity/site_id/status/keyword/page/page_size`）、响应行（含新增 `has_iam`、`attribution_missing`、`position`）、权限矩阵、`scope=direct` 的真直属+师傅口径（#2747 谓词）与可见性过滤 |

### D9 证据形态

| 行 | 形态 |
|---|---|
| R1 | `node --test`（纯函数）+ `node -e` 从真实导出取派生值 → 13 个 token |
| R2 | PG 测试库定向 `go test ./handlers -run`（含翻转后的 #2386 用例 + 新 `TestStaffMembersShadow2391`），token 由用例 `t.Logf` 输出，runner 从 `-v` 日志提取 |
| R3 | 红证据：runner 临时回退 JOIN 角色过滤（sed，`trap` 保证还原）→ 同一用例必须失败且 `SHADOW_IN_DIRECT=1` → 还原后 `git diff` 为空 |
| R4 | 真实 DOM：esbuild 打包真实 `StaffManagement`（`define: import.meta.env` → `{VITE_API_BASE_URL:'/api'}`，`.css` 用 `loader: empty`），拦截 `window.fetch` 用路由表返回固定 JSON（**真实 `services/api.js` 参与**，因此请求 URL 的 `scope`/`keyword`/`identity` 序列化本身被断言）+ headless Chromium 渲染三种角色并 `click` Tab 后读 DOM，断言 Tab 数/默认选中/请求 `scope`/按钮可见性。备选：仅当 fetch 拦截不可行时退回 esbuild alias stub（断言面不变，须在 `evidence.json.environment` 记录） |
| R5 | 文档静态断言（grep 计数），仅证明「文档写了什么」，不替代 R4 |
| R6/R7 | 构建与 lint 的 exit + 错误计数 |

两遍采集（沿用 #3257/#3265 惯例）：第一遍生成全部产物，第二遍复跑（`verify_lib_finish` 对整张合同对账后每行 `RESULT: PASS`）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 Tab 策略 / 创建门控 / 查询参数 / 行适配（纯函数） | `frontend-pc/src/utils/staffMembersView.js`、`frontend-pc/src/utils/staffMembersView.test.js` | `node --test` | 5 类 businessRole × 合法/非法 scope × 空值筛选 × 多网点行 | Node 运行时（无 DOM） | 13 个 token 全绿；末行 `RESULT: PASS` | `docs/evidence/2391/R1-view-units.txt` |
| R2 聚合口径（影子排除 / 师傅并入 / 可见性过滤 / 三个展示字段）+ 翻转后的 #2386 用例 | `backend/handlers/staff_members.go`、`backend/handlers/staff_members_2386_test.go`、`backend/handlers/staff_members_direct_2391_test.go` | `GET /api/staff/members` | 影子行 / 真直属 / 网点成员 / 商户级师傅 / 停用·废止·已删账号 / 无 IAM 账号 / nil 归属 | linux（一次性 PG 测试库） | 影子不进 direct 与 all；师傅两侧都在；停用/废止/已删不出现；三个展示字段正确；末行 `RESULT: PASS` | `docs/evidence/2391/R2-direct-predicate.txt` |
| R3 红证据：回退 JOIN 角色过滤必须被判红 | 同 R2 | 同一端点 | 回退后的同一夹具 | linux（一次性 PG 测试库） | `RED_EXIT=1`、`RED_SHADOW_IN_DIRECT=1`、还原后工作树干净 | `docs/evidence/2391/R3-red.txt` |
| R4 三种角色的 Tab 数量、默认选中、请求 `scope`、创建按钮可见性（真实 DOM + click，`window.fetch` 路由表） | `frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/src/services/api.js`、`scripts/verify-2391.mjs` | `/staff?scope=direct` | merchant_admin / system_admin / site_admin | PC（esbuild + headless Chromium DOM） | 商户 2 Tab 默认直属且首请求 `scope=direct`，点「全体成员」后请求 `scope=all`；平台 2 Tab + 0 个创建按钮；网点 0 Tab 且请求 `scope=all` | `docs/evidence/2391/R4-dom.txt` |
| R5 核心文档口径（Tab/默认/只读/端点登记） | `docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/spec/api/api.md` | — | — | — | 5 个 DOC token 命中 | `docs/evidence/2391/R5-docs.txt` |
| R6 PC 构建 | `frontend-pc` | `npm --prefix frontend-pc run build` | 修后工作树 | linux | `BUILD_RC=0`，产物含 "built in" | `docs/evidence/2391/R6-build.txt` |
| R7 改动文件 lint | `frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/src/services/api.js`、`frontend-pc/src/utils/staffMembersView.js` | `npx eslint` | 修后工作树 | linux | `ESLINT_ERRORS=0`、`ESLINT_EXIT=0` | `docs/evidence/2391/R7-eslint.txt` |

## Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 列表数据源 | **唯一** `GET /api/staff/members`；`/staff/direct` 的 `personnelApi` 与 `buildPersonnelQuery` 保持不动 |
| D2 | Tab 与角色策略 | 按 D2 表：商户/平台两 Tab（默认 `direct`），网点角色无 Tab（恒 `all`） |
| D3 | `?scope=` 同步 | Tab 读写 URL query（`replace`），非法值回落；为 #2393 的重定向落点提供唯一入口 |
| D4 | 平台管理员只读 | `/staff` 对 `system_admin`/`platform_staff` 隐藏「创建员工」「批量导入」「创建维修师」；Tab 保留。翻转 #2679 在本页的 `system_admin` 旁路（该入口本就是 `40310` 死路） |
| D5 | 行字段 | 后端增 `has_iam`、`attribution_missing`、`position`（只读派生，无 DDL）；前端 `id ← user_id` 适配；单值 `site_name` 由 `sites[]` 聚合替代 |
| D6 | 聚合口径 | 四处对齐（影子排除 / 师傅并入 / 可见性过滤 / 展示字段），全部复用既有权唯一判定（`services.DirectMerchantRoles`、`visibleUserStatuses`、`isNilAttribution`）；不改 `scope` 默认值与权限分支 |
| D7 | 既有断言 | D7 表逐行翻转；未列出的断言保持（尤其 `TestStaffMembersDirectIsolation_2386` 已是新口径） |
| D8 | 核心文档 | `ui.md`（3 处）+ `features.md`（1 处）+ `api.md`（新增 §10.18.9）；其余文档不改 |
| D9 | 证据形态 | 见 D9 表；UI 行以真实 DOM 为准，静态断言只用于文档行 |
| D10 | 分工边界 | 对话框（#2392）、成员详情/档案入口下线（#2393）不在本单；本单不删任何菜单项与路由 |
| D11 | 锁与工具 | 重命令（`go test`、`npm build`）经 `$HOME/.config/opencode/scripts/heavy-run.sh`（host 锁），runner 自身不持锁 |
| D12 | 依赖元数据（Rev 5） | 历史修订评论的依赖小节归并为**非声明标题**，下游 Issue 不再被解析为前置；实现/矩阵/合同/G0/Files 与 Rev.4 逐字一致；`work_deps.sh` 的评论解析缺口转上游 `HiJohns/opencode#492` |

## Out of Scope

- `#2392`（统一创建成员对话框）、`#2393`（成员详情 + `/technician-profiles` 菜单下线 + `/staff/direct` 删除）：本单**不排除**其后续工作，也不实现。
- 菜单/路由改动：本单**不动** `frontend-pc/src/App.jsx`（Rev.3 范围 3：`/technician-profiles` 菜单与 `/staff/direct` 页保留）。
- `/staff/direct` 页面与其 `personnelApi` 数据源（F12）；`buildPersonnelQuery` 模块保留不动（仍有既有单测）。
- 邀请管理（`/staff/invites`）、网点成员管理弹窗、申请加入弹窗、创建/批量导入表单本体：零改动。
- 跨商户聚合与 `merchant_id` 筛选（#2386 A2 已定本期不做）。
- 后端权限矩阵调整（`scope` 权限分支、写路由）：零改动。
- `/api/staff/members` 的性能指标（P95）与索引：沿用 #2386 结论，本单不重复测量。

## G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 5 类 businessRole + 多网点/多身份行 | `node --test` | `docs/evidence/2391/R1-view-units.txt` | 13 token 全绿 + `RESULT: PASS` | 网点角色默认 scope 改回 `direct` → `SCOPE_DEFAULT_SITE_ADMIN_ALL=0` |
| R2 | 影子/真直属/网点/商户级师傅/停用·废止·已删/无 IAM/nil 归属 8 类用户 | `GET /api/staff/members` | `docs/evidence/2391/R2-direct-predicate.txt` | `SHADOW_IN_DIRECT=0`、`SHADOW_IN_ALL=0`、`DIRECT_IN_DIRECT=1`、`TECH_IN_DIRECT=1`、`OBSOLETE_HIDDEN=1`、`HAS_IAM_TRUE=1` | 去掉 JOIN 角色过滤 → `SHADOW_IN_DIRECT=1`；去掉 `technician_profiles` 并集 → `TECH_IN_DIRECT=0`；去掉可见性过滤 → `OBSOLETE_HIDDEN=0` |
| R3 | 回退版 `staff_members.go` | `go test -run TestStaffMembersShadow2391` | `docs/evidence/2391/R3-red.txt` | `RED_EXIT=1` 且 `RED_SHADOW_IN_DIRECT=1` 且 `RESTORE_CLEAN=1` | 若回退后仍绿 → 判据无效，本行判红 |
| R4 | 三角色 + `window.fetch` 路由表 | `/staff?scope=direct`（DOM render + click） | `docs/evidence/2391/R4-dom.txt` | `DOM_TABS_MERCHANT=2`、`DOM_SWITCH_SCOPE_ALL=1`、`DOM_PLATFORM_CREATE_BUTTONS=0`、`DOM_SITE_TABS=0` | Tab 的 onChange 固定 `direct` → `DOM_SWITCH_SCOPE_ALL=0` |
| R5 | 修后三份文档 | grep | `docs/evidence/2391/R5-docs.txt` | 5 个 DOC token 命中 | 删掉 §3.28.1 的 Tab 段 → `DOC_UI_TAB=0` |
| R6 | 修后工作树 | `npm run build` | `docs/evidence/2391/R6-build.txt` | `BUILD_RC=0` | 引入未定义标识符 → 构建失败 |
| R7 | 三个改动源文件 | `npx eslint` | `docs/evidence/2391/R7-eslint.txt` | `ESLINT_ERRORS=0` | 加一个未定义变量 → `ESLINT_ERRORS>0` |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2391.sh r1 > docs/evidence/2391/R1-view-units.txt 2>&1` | `docs/evidence/2391/R1-view-units.txt` | `SCOPE_TABS_MERCHANT=1`、`SCOPE_DEFAULT_MERCHANT_DIRECT=1`、`SCOPE_TABS_SITE_ADMIN=0`、`SCOPE_DEFAULT_SITE_ADMIN_ALL=1`、`SCOPE_ACTIVE_INVALID_FALLBACK=1`、`CREATE_MERCHANT_ALLOWED=1`、`CREATE_PLATFORM_ALLOWED=0`、`QUERY_OMITS_BLANK=1`、`QUERY_SCOPE_ALL=1`、`ROW_ID_IS_USER_ID=1`、`ROW_SITE_NAMES=2`、`ROW_IDENTITY_LABELS=3`、`UNITS_FAIL=0` | `1` / `1` / `0` / `1` / `1` / `1` / `0` / `1` / `1` / `1` / `2` / `3` / `0` | 网点角色默认 scope 改回 direct → `SCOPE_DEFAULT_SITE_ADMIN_ALL` 变 0；平台管理员放行创建按钮 → `CREATE_PLATFORM_ALLOWED` 变 1 | dev |
| R2 | `bash scripts/verify-2391.sh r2 > docs/evidence/2391/R2-direct-predicate.txt 2>&1` | `docs/evidence/2391/R2-direct-predicate.txt` | `GO_TEST_EXIT=0`、`SHADOW_IN_DIRECT=0`、`SHADOW_IN_ALL=0`、`SHADOW_MERCHANT_ROLE_SET=0`、`DIRECT_IN_DIRECT=1`、`DIRECT_IN_ALL=1`、`TECH_IN_DIRECT=1`、`TECH_IN_ALL=1`、`OBSOLETE_HIDDEN=1`、`HAS_IAM_TRUE=1`、`HAS_IAM_FALSE=1`、`ATTRIBUTION_MISSING_FLAGGED=1`、`POSITION_PRESENT=1`、`LEGACY_CASES_PASS=1` | `0` / `0` / `0` / `0` / `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` | 去掉 JOIN 角色过滤 → `SHADOW_IN_DIRECT` 变 1；去掉师傅并集 → `TECH_IN_DIRECT` 变 0；去掉可见性过滤 → `OBSOLETE_HIDDEN` 变 0；不翻转 #2386 夹具 → `LEGACY_CASES_PASS` 变 0 | dev |
| R3 | `bash scripts/verify-2391.sh r3 > docs/evidence/2391/R3-red.txt 2>&1` | `docs/evidence/2391/R3-red.txt` | `RED_EXIT=1`、`RED_SHADOW_IN_DIRECT=1`、`RESTORE_CLEAN=1` | `1` / `1` / `1` | 回退后用例仍绿 → `RED_EXIT` 变 0（判据无效，本行 FAIL）；还原失败 → `RESTORE_CLEAN` 变 0 | dev |
| R4 | `bash scripts/verify-2391.sh r4 > docs/evidence/2391/R4-dom.txt 2>&1` | `docs/evidence/2391/R4-dom.txt` | `DOM_ERRORS=0`、`DOM_TABS_MERCHANT=2`、`DOM_ACTIVE_TAB_DEFAULT=1`、`DOM_REQ_SCOPE_DIRECT=1`、`DOM_SWITCH_SCOPE_ALL=1`、`DOM_ROWS_DIRECT=2`、`DOM_ROWS_ALL=3`、`DOM_PLATFORM_TABS=2`、`DOM_PLATFORM_CREATE_BUTTONS=0`、`DOM_MERCHANT_CREATE_BUTTONS=2`、`DOM_SITE_TABS=0`、`DOM_SITE_SCOPE_ALL=1` | `0` / `2` / `1` / `1` / `1` / `2` / `3` / `2` / `0` / `2` / `0` / `1` | Tab onChange 固定 direct → `DOM_SWITCH_SCOPE_ALL` 变 0；平台管理员也渲染创建按钮 → `DOM_PLATFORM_CREATE_BUTTONS` 变 2 | dev |
| R5 | `bash scripts/verify-2391.sh r5 > docs/evidence/2391/R5-docs.txt 2>&1` | `docs/evidence/2391/R5-docs.txt` | `DOC_UI_TAB=1`、`DOC_UI_DEFAULT_DIRECT=1`、`DOC_UI_PLATFORM_READONLY=1`、`DOC_FEATURES_TAB=1`、`DOC_API_SECTION=1` | `1` / `1` / `1` / `1` / `1` | 删 §3.28.1 Tab 段 → `DOC_UI_TAB` 变 0；删 api.md 章节 → `DOC_API_SECTION` 变 0 | dev |
| R6 | `bash scripts/verify-2391.sh r6 > docs/evidence/2391/R6-build.txt 2>&1` | `docs/evidence/2391/R6-build.txt` | `BUILD_RC=0`、`BUILD_INDEX_HTML=1` | `0` / `1` | 引入未定义标识符 → `BUILD_RC` 非 0 | dev |
| R7 | `bash scripts/verify-2391.sh r7 > docs/evidence/2391/R7-eslint.txt 2>&1` | `docs/evidence/2391/R7-eslint.txt` | `ESLINT_EXIT=0`、`ESLINT_ERRORS=0` | `0` / `0` | 加未定义变量 → `ESLINT_ERRORS` 大于 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2391/R1-view-units.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2391/R2-direct-predicate.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2391/R3-red.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2391/R4-dom.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2391/R5-docs.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2391/R6-build.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2391/R7-eslint.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Core Document 一致性扫描

`AGENTS.md ## Core Documents` 逐项核对（只列与本单相关的）：

| 核心文档 | 关系 | 处置 |
|---|---|---|
| `docs/spec/ui/ui.md` | 入口/Tab/只读口径 | 改（D8，R5 断言） |
| `docs/spec/features.md` | 人员管理一行描述 | 改（D8，R5 断言） |
| `docs/spec/api/api.md` | `GET /api/staff/members` 未登记 + 三个新字段 | 改（D8，R5 断言） |
| `docs/spec/permissions.md` | 权限-人员矩阵未涉及成员视图只读 | 不改（本单不改任何权限位或角色定义；D4 是入口可见性收敛） |
| `docs/ops/account-lifecycle.md` | 账户生命周期 | 不改（本单不写账号，`has_iam` 只读展示） |
| `docs/cases/h5-weapp-differences.md` | H5/weapp 差异 | 不改（纯 PC 后台） |
| `README.md` / `AGENTS.md` | 项目说明 | 不改 |

## Input Truth & Tool Preflight

- **Source of truth**：父单 #2384 Rev.3 范围 1–5（`gh issue view 2384 --comments` 最后一条）+ #2386 端点契约（已 done）+ #2747「接线时须复用 `DirectMerchantRoles()`」的欠账。
- **路由/入口核对**：`/staff` 路由与权限守卫 `frontend-pc/src/App.jsx:747`；`/staff/direct`、`/technician-profiles` 本单不动（Rev.3 范围 3）。
- **端点核对**：见下方「端点核对」；`GET /api/staff/members` 已在 `backend/main.go:254` 注册（`authRequired` 组，`/api` 前缀）。
- **数据契约核对**：F3/F4 的 query 与响应字段以 `backend/handlers/staff_members.go` 为准；三个新增字段只读派生自 `users` 既有列。
- **工具盲区**：Tab 切换 / 按钮可见性 / 请求参数属运行时 → 由 R4 真实 DOM 承担；纯函数与文档由 R1/R5；后端谓词由 R2/R3 红绿。
- **规则冲突规避**：构建用 `npm --prefix frontend-pc run build`；lint 只扫改动源文件（`frontend-pc/eslint.config.mjs` 忽略 `**/*.test.js`）；Go 命令必须 `cd backend &&`（仓库根无 `go.mod`）；重命令经 `heavy-run.sh`（D11）。
- **fixture → expected 推演**：R2 夹具 8 类用户（影子 `member` / 真直属 `merchant_staff` / 网点成员 / 商户级师傅（仅 `technician_profiles`）/ 停用 / 废止 / 已删 / nil 归属）→ 期望 `SHADOW_IN_DIRECT=0`、`DIRECT_IN_DIRECT=1`、`TECH_IN_DIRECT=1`、`OBSOLETE_HIDDEN=1`；R4 夹具三角色各一次渲染 → 期望 Tab 数 2/2/0、创建按钮 2/0/0。
- **负例可判定性**：R1/R2/R3/R4/R5/R6/R7 的负例均为「改一处源码/文档即翻转对应 token」，已在 `## G0 Golden Acceptance` 逐行给出。

## 端点核对（api-endpoint-check）

本计划涉及的端点（完整 `METHOD /api/path`，来源 `backend/main.go`）：

- `GET /api/staff/members`（`backend/main.go:254`；handler `backend/handlers/staff_members.go:92`）
- `GET /api/users/me`（`backend/main.go:788`；页面读取 `business_role`）
- `POST /api/users`（`backend/main.go:527`；「创建员工」既有提交路径，本单不改）
- `POST /api/users/:id/activate`（`backend/main.go:534`；行内「激活」既有路径，本单只改可见条件）
- `GET /api/sites/tree`（`frontend-pc/src/services/api.js:482`；既有网点下拉）

前端不重复拼接 `/api` 前缀：`services/api.js` 的 `API_BASE_URL` 已含 `/api`，新增 `staffMembersApi.list` 只写 `/staff/members`（api-path-check 单一前缀）。

## Dependencies

**依赖**: 无

（前置聚合接口已 `status:done`；下游对话框与成员详情两单由父单编排，见 D10。）

### Files（变更文件清单）

- `backend/handlers/staff_members.go`（D5 三个展示字段 + D6 四处口径对齐）
- `backend/handlers/staff_members_2386_test.go`（D7 夹具与断言翻转）
- `backend/handlers/staff_members_direct_2391_test.go`（新增：影子/真直属/网点/商户级师傅/停用·废止·已删/`has_iam`/`position`/归属缺失）
- `frontend-pc/src/services/api.js`（新增 `staffMembersApi.list` → `GET /api/staff/members`）
- `frontend-pc/src/pages/StaffManagement.jsx`（D1 数据源 + D2 Tab + D3 URL 同步 + D4 门控 + D5 列/行适配）
- `frontend-pc/src/utils/staffMembersView.js`（新增纯函数：策略/门控/查询/行适配）
- `frontend-pc/src/utils/staffMembersView.test.js`（新增 `node --test` 用例）
- `scripts/verify-2391.sh`（证据 runner：r1–r7 + selfcheck，source `scripts/verify-lib.sh`）
- `scripts/verify-2391.mjs`（R4 真实 DOM 渲染/交互工具：esbuild + headless Chromium）
- `docs/spec/ui/ui.md`（§3.28.1 / §3.28「创建维修师」/ §3.31）
- `docs/spec/features.md`（人员管理一行）
- `docs/spec/api/api.md`（新增 §10.18.9 `GET /api/staff/members`）
- `docs/evidence/2391/plan.md`（本计划）
- `docs/evidence/2391/evidence.json`（合同证据账本）
- `docs/evidence/2391/pre-ready-2391.json`（pre-ready 门禁报告）
- `docs/evidence/2391/R1-view-units.txt`
- `docs/evidence/2391/R2-direct-predicate.txt`
- `docs/evidence/2391/R3-red.txt`
- `docs/evidence/2391/R4-dom.txt`
- `docs/evidence/2391/R5-docs.txt`
- `docs/evidence/2391/R6-build.txt`
- `docs/evidence/2391/R7-eslint.txt`

### Workload

- Size: L

### 规模与拆分判断

本单 12 个实现/文档文件 + 证据产物，属 size:L。**不建议拆分**：D1（Tab→`scope` 参数）与 D6（`scope=direct` 谓词）是同一条用户可见链路的两端，拆开后默认 Tab 会先带着「影子当直属」的错结果上线（#2747 已把该修复绑定到「接线时」）。父单 #2384 已按 S1/S2/S3 切片，本单是其中的 S1 整片。

*Model: DeepSeek V4.1 Flash 1017 (deepseek/deepseek-flash)*


