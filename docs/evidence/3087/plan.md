## Accepted Plan (Rev 2)

Issue: #3087 — [Sub-task of #3067] S1 邀请展示合并、计数与「我的」tab 角标
Checks-Index: v1
Core Update: [Core Update Required] — 见 `## Core Update`（`docs/spec/api/api.md`、`docs/spec/ui/ui.md`）

> **Rev 2 变更（仅 R4 期望值算术修正，范围/公式/fixture 全部不变）**
>
> 来源：`## Plan Gap Packet (from /work)`（评论 #3，`root_cause: fixture_mismatch`）。
> 按 Decision Lock D5 公式 `unread + pendingInviteCount + (isStaff && isTech ? pendingQuoteCount : 0) + (!isStaff ? orderCounts.reserved + orderCounts.in_lease : 0)` 复算 R4 用例①（`isStaff:false`、`unreadCount:2`、`pendingInviteCount:1`、`pendingQuoteCount:5`、`orderCounts:{reserved:3,in_lease:2,returning:4,completed:9}`）= `2 + 1 + 0 + (3 + 2)` = **8**，Rev 1 写 `9` 为算术笔误（`pendingQuoteCount` 在顾客分支不计、`returning`/`completed` 按 D5 不计入），且与 G0 R5 同形态顾客 fixture 的 `H5_NAV_BADGE=8` 冲突。
>
> 本 Rev 2 只改三处期望值 + 一处负例推导（采用 Plan Gap 的「方案 A」，fixture 与 D5 公式不动）：
> 1. `## Verification Matrix` R4 行期望结果：`BADGE_CUSTOMER=9` → `BADGE_CUSTOMER=8`；
> 2. `## G0 Golden Acceptance` R4 行用例①：`→ 9` → `→ 8`，负例「未读被漏加 → 组①得 7」→「组①得 6」；
> 3. `### Evidence Contract` R4 行断言文本：`BADGE_CUSTOMER=9` → `BADGE_CUSTOMER=8`，负例「漏未读 → `BADGE_CUSTOMER` 变 7」→「变 6」（同行「9 个 token 全为期望值」是 **token 计数**，仍为 9，不改）。
>
> 其余 8 个 R4 token（`BADGE_CASES=6` / `BADGE_FAIL=0` / `BADGE_STAFF=5` / `BADGE_PURE_TECH=3` / `BADGE_ZERO=0` / `BADGE_INVALID_SAFE=1` / `BADGE_ENTRY_COUNT=1` / `NODE_TEST_EXIT=0`）与 R1/R2/R3/R5/R6/R7 全部行、`### Files`、Workload、Gate Scope 均不变；D5 语义、fixture、负例方向（漏未读必判红）保持不变。

> **Architect 裁定摘要（只读核对：`origin/develop` @ `9bc62c133` + 源码逐行）**
>
> 1. **合并的唯一判定必须是 `merchant_id`，不是 `merchant_name`**：`backend/handlers/staff_invite.go:145/157` 现在的商户名走 `uniqueMerchantName`（`merchant_name_resolve.go:35-47`，fail-closed：0 行或 ≥2 行返回 `""`）。评论 #1 明确禁止按名字分组（重名/歧义空串会错分或分裂）。本单把「网点/商户 → 商户行」的解析收敛为**一个导出函数** `ResolveMerchantForInvite`（返回 `merchants.id` + `merchants.org_id`），与 `resolveMerchantNameForSite`（`staff_invite.go:187-195`）**同源同序**（`org_id=site.tenant_id` → `tenant_id=site.tenant_id` → `org_id=site.org_id`；商户级 `org_id=invite.org_id`），并让后者改为消费同一实现，避免出现第二份查询/第二套顺序。该函数同时供 #3088（S2 sibling 选择）复用。
> 2. **「从属条目」的判定只覆盖 `merchant_member`**（Owner D1 原文：「商户级 `merchant_member` 作为从属关系，不再单独占一条」）。`merchant_staff`、`repair_technician`、`platform_staff` 各自承载不同角色/能力（`InviteToMerchant` 的三种 `kind` + `InvitePlatformStaff`），把它们一并抑制会隐藏真实的角色授予，因此**不抑制**、仍各自占一条（同组 `group_count` 计入，符合 Owner D2「按合并后的条目数计」）。判定收敛为一个导出谓词 `IsSubordinateMerchantInvite`，S2 的 sibling 选择直接复用，不得再写第二份。
> 3. **fail-closed 行为**：商户无法唯一解析（0 行 / ≥2 行 / 商户名为空）或邀请指向不存在的网点（`site_id` 悬空）→ `merchant_id=""`、`group_key="invite:<id>"`、不参与任何合并。宁可不合并，也不把两个不同商户并成一条（重名商户必须仍显示 2 条 —— 见 R1 负例）。
> 4. **计数口径 = 合并后的条目数**（Owner D2）：`data.count` 与每个条目的 `group_count` 都以「展示条目」计数，不是 `staff_invites` 行数。1 条网点级 + 1 条商户级 → `group_count=1`、列表长度 1、角标 1。
> 5. **角标口径 = 个人中心可见数字徽标之和**（Owner D3）：`我的` tab 数字由 `Profile` 页实际渲染的数字徽标求和得出（未读 + 待处理邀请 + 待报价 + 待支付 + 服务中），两端（H5 `pages/Profile.jsx` / weapp `pages-weapp/Profile.jsx`）**共用同一个纯函数** `profileBadgeTotal`，禁止各写一份。这同时修正现存漂移：两端当前都写死 `badges={{ profile: isStaff ? 0 : unreadCount }}`（员工恒为 0），与 `docs/spec/ui/ui.md` §2.20「Profile 取未读数传给 profile Tab」及 Owner D3 都不一致。
> 6. **中文化不新增实现**：`role_label` 的后端唯一出口 `inviteRoleLabel`（`staff_invite.go:61-75`，#3061）已保证中文；本单只删掉前端 `invite.role_label || invite.role` 的**英文兜底**（改为 `'成员'`），使「不得显示英文 `member`」在 API 缺失 `role_label` 的旧响应下也成立。
> 7. **不改接受行为**（S2 范围）：`group_invite_ids` 只作**下发字段**（同组底层邀请 id，供 #3088 选择 sibling），本单不新增端点、不改 `/accept`、不改邀请创建入口。
> 8. **零 DB / 零 migration / 零 IAM 变更**：纯读路径聚合 + 前端展示 + 两份核心文档 + 证据。

### 0. 现状判定（逐条，内容锚定）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|---|---|---|
| 1 | `backend/handlers/staff_invite.go:149-177`（`ListMyPendingInvitations` 的 `out` 组装循环） | 1 条 `staff_invites` 行 = 1 个条目；仅下发 `id/kind/site_id/name/merchant_name/role/role_label/created_at`，无任何分组字段 | **本单改**：加组键、同商户合并、`merchant_id`/`group_key`/`group_count`/`group_invite_ids` + `data.count` |
| 2 | `backend/handlers/staff_invite.go:187-195`（`resolveMerchantNameForSite`） | 三步查询（`org_id=siteTenant` → `tenant_id=siteTenant` → `org_id=siteOrg`），每步委托 `uniqueMerchantName` fail-closed | **本单改**：改为消费 `merchantForSite`（返回 id/org_id/name 的同一实现），**顺序与 fail-closed 语义不变** |
| 3 | `backend/handlers/merchant_name_resolve.go:17-47`（`resolveMerchantNameByScope` / `uniqueMerchantName`） | 名字唯一查询点；`Table("merchants")` 规避租户 scope | **本单改**：新增 `uniqueMerchantRow` / `merchantForSite` / `ResolveMerchantForInvite` / `IsSubordinateMerchantInvite`；`uniqueMerchantName` 与 `resolveMerchantNameByScope` **保持原样**（其它 3 个调用点 `user_staff.go:1784/1924/2257` 不受影响） |
| 4 | `backend/handlers/invite_role_label_3061_test.go:103-243`（`TestListMyPendingInvitations3061`） | 同一商户 4 条商户级（`merchant_member`/`merchant_staff`/`repair_technician`/`platform_staff`）+ 1 条网点级 → 断言 `PENDING_ROWS=5`，逐邀请 id 校验 `role_label` | **本单翻转**（见 §2 F1）：→ `PENDING_ROWS=4`（`merchant_member` 被抑制），其余 4 条标签断言逐字保留，另加 `PENDING_MERCHANT_MEMBER_SUPPRESSED=1` / `PENDING_MERCHANT_ID_SET=1` |
| 5 | `backend/handlers/staff_invite_test.go:196-282`（`TestListMyPendingInvitations`） | 4 条可见邀请；其中 3 条的 `site_id` 是**悬空** uuid（无 `sites` 行） | **保持**（不翻转）：悬空网点 → 商户不可解析 → 不合并，仍 4 条；`invSite` 单独一条。该用例顺带成为「fail-closed 不误合并」的现存守卫 |
| 6 | `frontend-mobile/src/components/JoinSiteModal.jsx:68-81` | 逐条渲染：标题 `merchant_name`；副标题 `name · role_label`；`key={invite.id}`；兜底 `invite.role_label \|\| invite.role`（旧响应会渲染英文 `member`） | **本单改**：`key={invite.group_key \|\| invite.id}`、兜底改 `'成员'`；两行结构与其余样式不动（保证 #3061 既有渲染用例不回归） |
| 7 | `frontend-mobile/src/pages/Profile.jsx:522-530`（「加入商户」行）与 `:564`（`BottomNav badges`） | 行尾只有 `›`，无数量；`badges={{ profile: isStaff ? 0 : unreadCount }}` | **本单改**：行尾加合并条目数角标；`badges` 改 `profileBadgeTotal({...})` |
| 8 | `frontend-mobile/src/pages-weapp/Profile.jsx:651-660`（「加入商户」行）与 `:729`（`BottomNav badges`） | 与 H5 同形态的漂移（员工恒 0、无数量角标） | **本单改**：同 7（消费同一纯函数） |
| 9 | `frontend-mobile/src/utils/`（纯函数目录，`.mjs` + `node:test` 先例：`pendingOrder.test.mjs`） | 无角标求和函数 | **本单新增** `profileBadge.mjs` + `profileBadge.test.mjs` |
| 10 | `docs/spec/api/api.md:539`（`GET /api/user/invitations/pending` 行） | 只写 `merchant_name`（#2222），无分组/合并口径 | **本单改**（Core Update）：补 `merchant_id`/`group_key`/`group_count`/`group_invite_ids`/`data.count` + 合并规则 |
| 11 | `docs/spec/ui/ui.md:1585-1596`（§2.20）与 `:1053-1075`（§2.6.4） | §2.20 只说「未读数传给 profile Tab」；§2.6.4 只说「加入商户」显隐与条目文案，无数量角标/合并口径 | **本单改**（Core Update）：§2.20 改为「tab 数字 = 个人中心可见数字徽标之和」；§2.6.4 补「合并条目 + 数量角标」 |

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 数据模型：`models.StaffInvite`（`site_id` NULL = 商户/平台级）与 `models.Merchant`（`org_id` = 商户组织锚，`tenant_id` = 平台租户，可被多商户共享）——口径见 `backend/handlers/merchant_name_resolve.go:7-16` 注释；
  2. 商户解析唯一实现：`uniqueMerchantName`（`merchant_name_resolve.go:35-47`）与顺序语义 `resolveMerchantNameForSite`（`staff_invite.go:180-195`）；
  3. 角色中文标签唯一出口：`inviteRoleLabel`（`staff_invite.go:61-75`，#3061）；
  4. 前端角标契约：`docs/spec/ui/ui.md` §2.20（本单改写）+ `frontend-mobile/src/components/BottomNav.jsx:44-58` / `components-weapp/BottomNav.jsx:68-78`（`badges[tabKey]`，>99 显示 `99+`）；
  5. 路由注册：`backend/main.go:796` `userOptionalAuth.GET("/user/invitations/pending", handlers.ListMyPendingInvitations)`（端点存在性已按 `scripts/api-endpoint-check.sh --extract` 口径核对；本单不新增端点）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect / HOLD）**
  1. `git cat-file -e 9bc62c133^{commit}` 成功；
  2. `grep -c 'func ListMyPendingInvitations' backend/handlers/staff_invite.go` = 1；
  3. `grep -c '"merchant_name": merchantName' backend/handlers/staff_invite.go` = 1（修前无分组字段的形态）；
  4. `grep -c 'PENDING_ROWS' backend/handlers/invite_role_label_3061_test.go` = 1（被翻转的断言源仍在）；
  5. `grep -c 'badges={{ profile: isStaff ? 0 : unreadCount }}' frontend-mobile/src/pages/Profile.jsx frontend-mobile/src/pages-weapp/Profile.jsx` 两个文件各 1（修前硬编码形态）；
  6. `test ! -f scripts/verify-3087.sh`（修前不存在）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 同一商户名对应 2 个 `merchants` 行（重名不同 id）→ 必须仍 2 条（禁按名字分组）；
  2. 同一 `tenant_id` 下 2 个 `merchants` 行且无 `org_id` 命中 → 解析必须返回空（禁取任意一行）；
  3. 邀请 `site_id` 悬空（无 `sites` 行）→ `merchant_id=""`、`group_key="invite:<id>"`、不合并；
  4. `role_label` 缺失（旧响应形态）→ 前端必须渲染「成员」，不得渲染英文码；
  5. 角标入参为 `undefined`/`NaN`/负数 → 求和不得产出 `NaN` 或负数字符串。
- **工具盲区（登记，逐条给替代）**
  1. **jsdom ≠ 真机 wxml**：R5/R6 断言的是 jsdom 中渲染出的 DOM 文本（`render(` + `screen`），不等于微信真机渲染；本单不新增原生 HTML 交互标签（沿用既有 `View`/`Text`），真机视觉由 Owner 在预体验版回评（Out of Scope）。
  2. **`node --test` 只覆盖纯函数**：不做组件装配断言；装配行为由 R5/R6 的 `render(` 承担。
  3. **vitest `include` 仅 `scripts/page-smoke/**/*.test.jsx`**（`frontend-mobile/vitest.config.js`）：新增渲染用例必须落在该目录，否则不会被 `npm run smoke` 发现（R5/R6 逐文件直跑，同一配置）。
  4. **GORM 租户 scope**：`merchants` 查询必须沿用 `Table("merchants")`（带 schema 会被 `addTenantScope` 吞成 0 行）；新增的 `uniqueMerchantRow` 同样用 `Table(...)`，`merchant_name_resolve.go:31-34` 注释已记录该陷阱。
  5. **selector 告警登记**：`select-checks.sh` 本次返回 `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check` 5 个模块；被 cap 丢弃的模块以 `SKIP:CHECK_NOT_SELECTED` 记录，不静默忽略（见 Decision Lock D11）。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 既有行为 / 断言 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `TestListMyPendingInvitations3061` 的 `PENDING_ROWS` 与逐邀请 `want` 映射 | 5 条（每条 `staff_invites` 行 = 一条），含被抑制的 `merchant_member` | **翻转**：`PENDING_ROWS=4`；`merchant_member` 条目从 `list` 消失，其 id 出现在同组条目的 `group_invite_ids`；其余 4 条 `role_label` 断言逐字保留 | Owner D1/D2 |
| F2 | `TestListMyPendingInvitations`（`staff_invite_test.go`）4 条可见邀请 | 4 条 | **保持**（悬空 `site_id` → 不合并） | §0 #5 |
| F3 | `inviteRoleLabel` 与 `role_label` 的中文输出 | 中文（#3061） | **保持**（本单零改动） | #3061 |
| F4 | 前端 `invite.role_label \|\| invite.role` 兜底 | `role_label` 缺失时渲染英文业务码 | **翻转**：兜底 `'成员'`（英文码在任何响应形态下都不外泄） | Issue 验收「不得显示英文 `member`」 |
| F5 | `BottomNav` 的 profile 角标入参 | `isStaff ? 0 : unreadCount`（员工恒 0） | **翻转**：各角色「个人中心可见数字徽标之和」（员工含未读 + 待报价） | Owner D3 |
| F6 | 「加入商户」行右侧 | 只有 `›` | **翻转**：加合并条目数角标（= `pendingInvites.length` = `data.count`） | Issue 期望 2 |
| F7 | `/user/invitations/pending` 响应形状 | `data.list[]`（旧 8 字段） | **保持向后兼容**：旧字段逐个保留，只**新增** `merchant_id`/`group_key`/`group_count`/`group_invite_ids` 与 `data.count`（旧客户端读旧字段不受影响） | Issue 范围 1 |
| F8 | `merchant_name` 的解析顺序与 fail-closed | 三步 + 唯一命中 | **保持**（重构为同一实现的包装，R2 断言 name 与 id 同源同序） | 评论 #1 |
| F9 | `docs/evidence/3061/` 的历史证据产物 | `PENDING_ROWS=5` 快照 | **保持不改写**（历史快照）；本单只更新其**断言源测试**。若将来要重跑 `scripts/verify-3061.sh r3`，需 Owner 另立 Issue 重基线 | Plan Freeze / 冻结语料纪律 |

被翻转的既有断言清单（文件:行 → 旧期望 → 新期望）：
- `backend/handlers/invite_role_label_3061_test.go:192-199`（`want` 映射含 `invMerchant.ID → "商户成员"`）→ 移除该键；`PENDING_ROWS` 5 → 4；新增 `merchant_member` 被抑制与 `merchant_id` 非空的断言。
- `frontend-mobile/src/components/JoinSiteModal.jsx:72` 兜底表达式 → `'成员'`。
- `frontend-mobile/src/pages/Profile.jsx:564` 与 `frontend-mobile/src/pages-weapp/Profile.jsx:729` 的 `badges` 入参 → `profileBadgeTotal(...)`。

### 3. 变更点（逐项，含验证方式）

- **B1 商户解析单一实现（`backend/handlers/merchant_name_resolve.go`）**：新增
  `type merchantRow struct{ ID, OrgID, Name string }`、
  `uniqueMerchantRow(db, clause, value) (merchantRow, bool)`（`Table("merchants")` + `Limit(2)`；0 行 / ≥2 行 / 名称为空 → `false`）、
  `merchantForSite(db, siteOrgID, siteTenantID) (merchantRow, bool)`（顺序：`org_id=siteTenantID` → `tenant_id=siteTenantID` → `org_id=siteOrgID`）、
  `merchantForOrgAnchor(db, orgID) (merchantRow, bool)`（`org_id=orgID`）、
  **导出** `ResolveMerchantForInvite(db *gorm.DB, orgID string, siteID *string) (merchantID, merchantOrgID string)`（`siteID != nil` → 查 `sites` 取 `org_id/tenant_id` 后走 `merchantForSite`；否则走 `merchantForOrgAnchor`）、
  **导出** `IsSubordinateMerchantInvite(kind, role string) bool`（`kind=="merchant_member"`；或 `kind==""` 且 `role ∈ {"", "member", "merchant_member"}`）。
  验证：R2。
- **B2 合并与分组下发（`backend/handlers/staff_invite.go` `ListMyPendingInvitations`）**：
  1. 逐邀请解析 `(merchantID, merchantOrgID, merchantName)`（网点级走 `merchantForSite`，商户级走 `merchantForOrgAnchor`；沿用 `siteCache`，新增 `merchantCache map[string]merchantRow`）；
  2. 组装 `group_key`：`merchantID` 非空 → `merchantID`；否则 `"invite:" + inv.ID`（不合并）；
  3. 抑制规则：对 `site_id == nil` 且 `IsSubordinateMerchantInvite(kind, role)` 的条目——若同组存在任一 `site_id != nil` 条目 → 丢弃；否则同组只保留**第一条**（`created_at DESC` 下即最新）；
  4. `group_count` = 该 `group_key` **保留下来的条目数**；`group_invite_ids` = 该组**全部**底层邀请 id（含被抑制者，顺序同查询顺序）；
  5. `resolveMerchantNameForSite` 改为 `merchantForSite` 的薄包装（顺序/fail-closed 不变），`merchantNameOf` 改读 `merchantForOrgAnchor`；
  6. 响应：条目新增 `merchant_id`/`group_key`/`group_count`/`group_invite_ids`，`data.count = len(out)`，旧字段全保留。
  验证：R1（正向 8 例）+ R3（翻转断言）。
- **B3 后端测试（新增 `backend/handlers/staff_invite_pending_3087_test.go`）**：`testfixtures.SetupTestDB` + 直连 `ListMyPendingInvitations`（沿用 #3061 用例的 gin 上下文注入方式，请求走真实 handler），表驱动 8 例覆盖：①网点+`merchant_member`→1 条；②仅商户级→1 条；③同商户 2 条 `merchant_member`→1 条；④重名不同商户→2 条；⑤`merchant_staff`+网点→2 条；⑥同 `tenant_id` 歧义→2 条且 `merchant_id=""`；⑦两个网点各 1 条→2 条；⑧悬空 `site_id`→不合并。token 经 `t.Logf("I3087_TOKEN NAME=value")` 输出。验证：R1。
  另含 `TestResolveMerchantForInvite3087`（5 例：三步顺序、歧义、未知、商户级锚、与 `resolveMerchantNameForSite` 逐例一致）。验证：R2。
- **B4 翻转断言（`backend/handlers/invite_role_label_3061_test.go`）**：按 §2 F1 修改 `want` 与 `PENDING_ROWS`，新增 `PENDING_MERCHANT_MEMBER_SUPPRESSED` / `PENDING_MERCHANT_ID_SET` token。验证：R3。
- **B5 角标纯函数（新增 `frontend-mobile/src/utils/profileBadge.mjs`）**：
  ```js
  export function profileBadgeTotal({ isStaff, isTech, unreadCount, pendingInviteCount, pendingQuoteCount, orderCounts } = {}) { /* 见 D5 */ }
  ```
  规则：非负整数归一（`undefined`/`NaN`/负数 → 0）；`isStaff` → 计 `pendingQuoteCount` 当且仅当 `isTech`；`!isStaff` → 计 `orderCounts.reserved + orderCounts.in_lease`；始终计 `unreadCount + pendingInviteCount`。验证：R4。
- **B6 两端消费（`frontend-mobile/src/pages/Profile.jsx` / `pages-weapp/Profile.jsx`）**：`badges={{ profile: profileBadgeTotal({ isStaff, isTech, unreadCount, pendingInviteCount: pendingInvites.length, pendingQuoteCount, orderCounts }) }}`；「加入商户」行右侧渲染数量角标（`pendingInvites.length`，沿用各页既有 `Badge` 组件样式），行仍以 `pendingInvites.length > 0` 门控。验证：R5（H5）、R6（weapp）。
- **B7 弹窗兜底与 key（`frontend-mobile/src/components/JoinSiteModal.jsx`）**：`key={invite.group_key || invite.id}`；`role_label || '成员'`；其余（标题=商户名、副标题=网点名 · 角色）不动。验证：R5。
- **B8 渲染用例（新增 2 个 `scripts/page-smoke/*.test.jsx`）**：H5 文件 `invite-merge-badge-3087.test.jsx`（`render(` H5 `Profile` + 共享 `JoinSiteModal`，`screen` 断言）；weapp 文件 `weapp-profile-badge-3087.test.jsx`（`render(` `pages-weapp/Profile.jsx`）。均输出 `KEY=value` 机器行并含「修前形态必红」的自证用例。验证：R5/R6。
- **B9 核心文档（`docs/spec/api/api.md` §邀请制加入 / `docs/spec/ui/ui.md` §2.20 + §2.6.4）**：见 `## Core Update`。验证：R7。
- **B10 证据执行器（新增 `scripts/verify-3087.sh`）**：`source scripts/verify-lib.sh`；`r1..r7` 各产出一份 artifact（首行 `verify_lib_provenance 3087`，末行 `verify_lib_finish 3087` 对账）；重命令（`go build` / `go test` / `vitest` / `eslint`）经 `~/.config/opencode/scripts/heavy-run.sh` 持 host 锁；Go 命令一律 `cd backend`。验证：R1–R7 的 command 列。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 同商户合并与计数：1 网点 + 1 商户 → 1 条岗位条目；仅商户级 → 1 条「商户成员」；重名商户不合并；`merchant_staff` 不被抑制；歧义/悬空 → 不合并；`group_count`/`data.count` 与展示条目一致 | `backend/handlers/staff_invite.go`、`backend/handlers/merchant_name_resolve.go`、`backend/handlers/staff_invite_pending_3087_test.go` | `GET /api/user/invitations/pending`（`backend/main.go:796`） | 8 组 fixture（见 §3 B4 / G0 R1） | 后端（sqlite 测试库） | `MERGE_CASES=8`、`MERGE_FAIL=0`、`MERGE_ROWS_SITE_AND_MERCHANT=1`、`MERGE_ROWS_MERCHANT_ONLY=1`、`MERGE_ROWS_DUP_MERCHANT=1`、`MERGE_ROWS_SAME_NAME=2`、`MERGE_ROWS_MERCHANT_STAFF=2`、`MERGE_ROWS_AMBIGUOUS=2`、`MERGE_ROWS_TWO_SITES=2`、`GROUP_COUNT_MATCH=1`、`SUPPRESSED_IN_GROUP_IDS=1`、`SUPPRESSED_NOT_IN_LIST=1`、`MERCHANT_ID_PRESENT=1`、`BUILD_EXIT=0`、`GO_TEST_EXIT=0` | `docs/evidence/3087/R1-merge.txt` |
| R2 商户解析单一实现：`ResolveMerchantForInvite` 与 `resolveMerchantNameForSite` 同源同序（`org_id=siteTenant` → `tenant_id=siteTenant` → `org_id=siteOrg`）；歧义/未知 fail-closed 返回空；商户级按 `org_id` 锚 | `backend/handlers/merchant_name_resolve.go`、`backend/handlers/staff_invite.go`、`backend/handlers/staff_invite_pending_3087_test.go` | `GET /api/user/invitations/pending` 的商户解析路径 + `#3088` 复用入口 | 5 组 fixture（三步命中 / 歧义 / 未知 / 商户级锚 / 悬空网点） | 后端（sqlite 测试库） | `RESOLVER_CASES=5`、`RESOLVER_FAIL=0`、`RESOLVER_ORG_WINS=1`、`RESOLVER_TENANT_FALLBACK=1`、`RESOLVER_SITE_ORG_FALLBACK=1`、`RESOLVER_AMBIGUOUS_EMPTY=1`、`RESOLVER_UNKNOWN_EMPTY=1`、`RESOLVER_MERCHANT_LEVEL=1`、`RESOLVER_NAME_SAME=1`、`GO_TEST_EXIT=0` | `docs/evidence/3087/R2-resolver.txt` |
| R3 翻转既有断言（`#3061` 端点用例）：同商户 4 条商户级 + 1 条网点级 → 4 条（`merchant_member` 被抑制），标签全中文、无业务码回显，被抑制 id 仍在 `group_invite_ids` | `backend/handlers/invite_role_label_3061_test.go`、`backend/handlers/staff_invite.go` | `GET /api/user/invitations/pending`（生产入口，gin 路由直测） | 5 条可见 + 2 条不可见（他人/过期） | 后端（sqlite 测试库） | `PENDING_ROWS=4`、`PENDING_LABELS_OK=1`、`PENDING_RAW_LEAK=0`、`PENDING_MERCHANT_MEMBER_SUPPRESSED=1`、`PENDING_MERCHANT_ID_SET=1`、`GO_TEST_EXIT=0` | `docs/evidence/3087/R3-label-flip.txt` |
| R4 角标求和纯函数：顾客=未读+邀请+待支付+服务中；员工/纯师傅=未读+邀请+(师傅的)待报价，不含订单计数；非法入参归零 | `frontend-mobile/src/utils/profileBadge.mjs`、`frontend-mobile/src/utils/profileBadge.test.mjs` | `node --test`（纯函数层） | 6 组状态（顾客混合 / 员工混合 / 纯师傅 / 全零 / 非法值 / 合并条目计数） | 跨端共用源码（H5 + weapp） | `BADGE_CASES=6`、`BADGE_FAIL=0`、`BADGE_CUSTOMER=8`、`BADGE_STAFF=5`、`BADGE_PURE_TECH=3`、`BADGE_ZERO=0`、`BADGE_INVALID_SAFE=1`、`BADGE_ENTRY_COUNT=1`、`NODE_TEST_EXIT=0` | `docs/evidence/3087/R4-badge-unit.txt` |
| R5 H5 渲染：`render(` `Profile` 与共享 `JoinSiteModal`——「加入商户」行角标 = 合并条目数，「我的」tab 角标 = 可见徽标之和，弹窗只有 1 条岗位条目且文案「卡丹萨」+「卡丹萨西铁营 · 网点员工」、无英文码 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/components/JoinSiteModal.jsx`、`frontend-mobile/src/utils/profileBadge.mjs`、`frontend-mobile/scripts/page-smoke/invite-merge-badge-3087.test.jsx` | H5 `/profile`（jsdom `render(` + `screen`） | 顾客 token；`pending` 列表 1 条合并条目；未读 2 / 待支付 3 / 服务中 2 → tab 角标 8 | H5（`@tarojs/components` → `taro-shim`） | `H5_INVITE_ROWS=1`、`H5_JOIN_ROW_BADGE=1`、`H5_NAV_BADGE=8`、`H5_MODAL_MERCHANT=1`、`H5_MODAL_SITE_ROLE=1`、`H5_MODAL_RAW_CODE=0`、`H5_RENDER_ERRORS=0`、`H5_PREFIX_RED=1`、`VITEST_EXIT=0` | `docs/evidence/3087/R5-h5-render.txt` |
| R6 weapp 渲染：`render(` `pages-weapp/Profile` 与其 `BottomNav`——「加入商户」行角标 = 1，「我的」tab 角标 = 未读+邀请+待报价 = 4，`pending` 列表 1 条 | `frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/utils/profileBadge.mjs`、`frontend-mobile/scripts/page-smoke/weapp-profile-badge-3087.test.jsx` | weapp `/pages-weapp/profile/index`（jsdom `render(` + `screen`） | 员工+师傅 token；未读 1 / 邀请 1 / 待报价 2 | weapp 源实现（jsdom 直渲染） | `WEAPP_INVITE_ROWS=1`、`WEAPP_JOIN_ROW_BADGE=1`、`WEAPP_NAV_BADGE=4`、`WEAPP_RENDER_ERRORS=0`、`WEAPP_PREFIX_RED=1`、`VITEST_EXIT=0` | `docs/evidence/3087/R6-weapp-render.txt` |
| R7 契约与文档一致 + 变更文件 lint：`api.md` 记录 4 个新字段与合并规则、`ui.md` §2.20 记录「tab 数字 = 徽标之和」、§2.6.4 记录合并条目与数量角标；实现下发的字段集与文档一致；ESLint 无 `no-undef` | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`backend/handlers/staff_invite.go`、`frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/utils/profileBadge.mjs` | `bash scripts/verify-3087.sh r7` | 修后 HEAD（干净树） | 仓库（文档 + 静态契约 + 5 个变更前端文件的 lint） | `API_DOC_FIELDS=1`、`API_DOC_GROUP_RULES=1`、`DOC_BADGE_SUM=1`、`DOC_JOIN_COUNT=1`、`CODE_DOC_FIELDS_MATCH=1`、`ESLINT_EXIT=0`、`LINT_NO_UNDEF=0` | `docs/evidence/3087/R7-contract-lint.txt` |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | sqlite 测试库；商户 A（`org_id=A_org`，`name=卡丹萨`）+ 商户 B（`name=卡丹萨`，不同 id）+ 网点 S1（`tenant_id=A_org`，`name=卡丹萨西铁营`）+ 网点 S2；受邀人 `myLocal`；8 组 `staff_invites`（见 §3 B3 ①②③④⑤⑥⑦⑧） | `cd backend && go test ./handlers -run TestListMyPendingInvitationsMerge3087 -v`（包装于 `scripts/verify-3087.sh r1`） | `docs/evidence/3087/R1-merge.txt` | 每组断言列表长度与字段值；`group_count` == 同组保留条目数；被抑制 `merchant_member` 的 id 出现在同组 `group_invite_ids` 且不在 `list[].id`；`merchant_id` == `merchants.id`；`data.count` == `len(list)`；token 见合同 R1 | 按 `merchant_name` 分组 → 组④变 1 条（`MERGE_ROWS_SAME_NAME` 失配）；把 `merchant_staff` 也抑制 → `MERGE_ROWS_MERCHANT_STAFF` 变 1；歧义时取任意一行 → `MERGE_ROWS_AMBIGUOUS` 变 1；用 `staff_invites` 行数当计数 → `GROUP_COUNT_MATCH` 变 0 |
| R2 | 同一测试库：商户 A1（`org_id=X`，`tenant_id=T1`）、商户 A2（`tenant_id=T1`，用于歧义）；网点 S1（`org_id=SO`，`tenant_id=X`）、S2（`org_id=SO2`，`tenant_id=T2` 且 `T2` 下有 2 商户）、S3（`org_id=SO3`，`tenant_id=TN`，商户 A1 `tenant_id=TN`） | `cd backend && go test ./handlers -run TestResolveMerchantForInvite3087 -v` | `docs/evidence/3087/R2-resolver.txt` | 5 例逐条：①`org_id=siteTenant` 命中优先；②回退 `tenant_id=siteTenant`；③回退 `org_id=siteOrg`；④≥2 行 → 空；⑤商户级按 `invite.org_id`；每例同时断言 `merchantForSite` 的名字与 `resolveMerchantNameForSite` 返回值逐字相等（同源同序） | 只按 `tenant_id` 查 → 组①拿到歧义商户（`RESOLVER_ORG_WINS` 变 0）；歧义时取 `Limit(1)` 任意行 → `RESOLVER_AMBIGUOUS_EMPTY` 变 0；商户级也走 `tenant_id` 回退 → `RESOLVER_MERCHANT_LEVEL` 变 0 |
| R3 | 5 可见（`merchant_member`/`merchant_staff`/`repair_technician`/`platform_staff` 均商户级 + 1 条网点级 `site_member`）+ 2 不可见（他人 / 已过期），全部同一商户 | `cd backend && go test ./handlers -run TestListMyPendingInvitations3061 -v` | `docs/evidence/3087/R3-label-flip.txt` | `PENDING_ROWS=4`；4 条 `role_label` 逐字（商户员工/维修师傅/平台员工/网点员工）；`PENDING_RAW_LEAK=0`；`merchant_member` id ∈ 某条 `group_invite_ids` 且 ∉ `list[].id`；网点条目 `merchant_id` 非空 | 不合并（保留 5 条）→ `PENDING_ROWS=5` 且 `PENDING_MERCHANT_MEMBER_SUPPRESSED=0`；`role_label` 回退英文 → `PENDING_RAW_LEAK` 大于 0；抑制了 `merchant_staff` → 4 条标签里缺「商户员工」→ `PENDING_LABELS_OK=0` |
| R4 | `profileBadgeTotal` 6 组入参：①`{isStaff:false, unreadCount:2, pendingInviteCount:1, pendingQuoteCount:5, orderCounts:{reserved:3,in_lease:2,returning:4,completed:9}}` → 8；②`{isStaff:true, isTech:true, unreadCount:2, pendingInviteCount:1, pendingQuoteCount:2, orderCounts:{reserved:3,in_lease:2}}` → 5；③`{isStaff:true, isTech:true, unreadCount:1, pendingInviteCount:0, pendingQuoteCount:2}` → 3；④全零 → 0；⑤`{unreadCount:undefined, pendingInviteCount:NaN, pendingQuoteCount:-3, orderCounts:{reserved:'x'}}` → 0；⑥`pendingInviteCount:1`（合并后 1 条目，底层 2 行不得计 2）→ 1 | `node --test frontend-mobile/src/utils/profileBadge.test.mjs`（包装于 `scripts/verify-3087.sh r4`） | `docs/evidence/3087/R4-badge-unit.txt` | 6 组逐条等于期望；返回值恒为整数且 `>= 0`；员工分支不含 `reserved`/`in_lease` | 员工分支也加订单计数 → 组②得 10（失配）；未读被漏加 → 组①得 6；`NaN` 透传 → 组⑤为 `NaN`（`BADGE_INVALID_SAFE=0`）；用底层邀请行数 → 组⑥得 2 |
| R5 | 顾客 token（`localStorage.token`）+ `apiFetch` 桩：`/user/invitations/pending` → `{list:[{id:'inv-site', group_key:'m-1', group_count:1, merchant_id:'m-1', kind:'site_member', site_id:'site-1', name:'卡丹萨西铁营', merchant_name:'卡丹萨', role:'site_member', role_label:'网点员工'}], count:1}`；`/users/me` → 顾客；`/notifications/unread-count` → `{count:2}`；`/user/orders/counts` → `{reserved:3,in_lease:2}`；`/site-members/me` → `{roles:[],sites:[]}` | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/invite-merge-badge-3087.test.jsx`（包装于 `scripts/verify-3087.sh r5`） | `docs/evidence/3087/R5-h5-render.txt` | 弹窗内邀请条目数 = 1；正文含「卡丹萨」与「卡丹萨西铁营 · 网点员工」；「加入商户」行右侧数字 = 1；底栏「我的」角标数字 = 8；`RAW_CODE_RE` 未命中；渲染期无 fatal console 错误；同文件内的「修前形态」自证用例必红（`H5_PREFIX_RED=1`） | 不合并（桩给 2 条）→ `H5_INVITE_ROWS=2`；角标仍写 `isStaff?0:unreadCount` → `H5_NAV_BADGE=2`；行角标缺失 → `H5_JOIN_ROW_BADGE=0`；前端兜底渲染英文码（桩给 `role_label:''`）→ `H5_MODAL_RAW_CODE=1` |
| R6 | 员工+师傅 token + `apiFetch` 桩：`/site-members/me` → `{roles:['site_member','repair_technician'],sites:[]}`；`/repair-services?scope=mine&status=pending_quote` → `{total:2}`；`/user/invitations/pending` → 1 条合并条目；`/notifications/unread-count` → `{count:1}`；`/users/me` → 员工 | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/weapp-profile-badge-3087.test.jsx`（包装于 `scripts/verify-3087.sh r6`） | `docs/evidence/3087/R6-weapp-render.txt` | 邀请条目数 = 1；「加入商户」行角标 = 1；底栏「我的」角标 = 4；渲染期无 fatal console 错误；修前形态自证用例必红（`WEAPP_PREFIX_RED=1`） | 员工仍恒 0 → `WEAPP_NAV_BADGE=0`；把订单计数也加进员工分支 → `WEAPP_NAV_BADGE=7`；行角标缺失 → `WEAPP_JOIN_ROW_BADGE=0` |
| R7 | 修后 `docs/spec/api/api.md`（`GET /api/user/invitations/pending` 行 + 说明段）、`docs/spec/ui/ui.md`（§2.20 段与 §2.6.4 行）、`backend/handlers/staff_invite.go` 的响应键集合、5 个前端变更文件 | `bash scripts/verify-3087.sh r7` | `docs/evidence/3087/R7-contract-lint.txt` | 文档含 `merchant_id`/`group_key`/`group_count`/`group_invite_ids`/`data.count` 与「合并」规则句；`ui.md` §2.20 含「徽标之和」语义、§2.6.4 含数量角标与合并条目；handler 下发的 4 个新键与文档集合逐一相等；ESLint exit 0 且 `no-undef` 0 | 只改代码不改文档 → `API_DOC_FIELDS=0`；文档写了未实现的字段（如 `group_role_ids`）→ `CODE_DOC_FIELDS_MATCH=0`；§2.20 仍写「未读数」→ `DOC_BADGE_SUM=0`；§2.6.4 未写数量角标 → `DOC_JOIN_COUNT=0`；漏 import `profileBadgeTotal` → `LINT_NO_UNDEF` 大于 0 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3087`）；`dirty=true` 视为证据无效，必须在 fix commit 后的干净树重跑。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 末行由 `verify_lib_finish 3087` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**：先 `r7 → r4 → r2 → r3 → r1 → r5 → r6`，再按任意顺序重跑一遍即全绿；中间态出现 `RESULT: FAIL` 属预期（兄弟产物尚未落盘），不得据此判红或跳过。
- **归属**：聚合/计数语义只由 R1 承担；解析器单一实现只由 R2；翻转后的标签语义只由 R3；角标求和规则只由 R4；H5 渲染只由 R5；weapp 渲染只由 R6；文档/契约/ lint 只由 R7。禁止用「Go 单测通过」替代 R5/R6 的 `render(` 证据，也禁止用「构建通过」替代任何一行。
- **用户面语义**：R5/R6 断言的是用户可见文本（「卡丹萨」「卡丹萨西铁营 · 网点员工」「加入商户」行数字、底栏数字），不是 `className`/实现细节。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 波次承担）。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 生产 handler 直测（gin 路由 + sqlite），断言响应 JSON 字段 |
| R2 | runtime | 生产解析函数直测（与展示名路径同源比对） |
| R3 | runtime | 生产 handler 直测（翻转后的端点语义） |
| R4 | static | 纯函数单测（`node --test`），无渲染面 |
| R5 | render | jsdom `render(` + `screen` 断言（H5） |
| R6 | render | jsdom `render(` + `screen` 断言（weapp 源实现） |
| R7 | static | 文档/契约字段集合比对 + ESLint 退出码 |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3087.sh r1 > docs/evidence/3087/R1-merge.txt` | `docs/evidence/3087/R1-merge.txt` | exit 0；首行 provenance；含 `MERGE_CASES=8`、`MERGE_FAIL=0`、`MERGE_ROWS_SITE_AND_MERCHANT=1`、`MERGE_ROWS_MERCHANT_ONLY=1`、`MERGE_ROWS_DUP_MERCHANT=1`、`MERGE_ROWS_SAME_NAME=2`、`MERGE_ROWS_MERCHANT_STAFF=2`、`MERGE_ROWS_AMBIGUOUS=2`、`MERGE_ROWS_TWO_SITES=2`、`GROUP_COUNT_MATCH=1`、`SUPPRESSED_IN_GROUP_IDS=1`、`SUPPRESSED_NOT_IN_LIST=1`、`MERCHANT_ID_PRESENT=1`、`BUILD_EXIT=0`、`GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 15 个 token 全为期望值 | 按商户名分组 → `MERGE_ROWS_SAME_NAME` 变 1；抑制 `merchant_staff` → `MERGE_ROWS_MERCHANT_STAFF` 变 1；歧义时取任意行 → `MERGE_ROWS_AMBIGUOUS` 变 1；用底层行数计数 → `GROUP_COUNT_MATCH` 变 0；被抑制 id 未进 `group_invite_ids` → `SUPPRESSED_IN_GROUP_IDS` 变 0；被抑制条目仍在 `list` → `SUPPRESSED_NOT_IN_LIST` 变 0；`merchant_id` 为空 → `MERCHANT_ID_PRESENT` 变 0；编译失败 → `BUILD_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3087.sh r2 > docs/evidence/3087/R2-resolver.txt` | `docs/evidence/3087/R2-resolver.txt` | exit 0；首行 provenance；含 `RESOLVER_CASES=5`、`RESOLVER_FAIL=0`、`RESOLVER_ORG_WINS=1`、`RESOLVER_TENANT_FALLBACK=1`、`RESOLVER_SITE_ORG_FALLBACK=1`、`RESOLVER_AMBIGUOUS_EMPTY=1`、`RESOLVER_UNKNOWN_EMPTY=1`、`RESOLVER_MERCHANT_LEVEL=1`、`RESOLVER_NAME_SAME=1`、`GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 只按 `tenant_id` 命中 → `RESOLVER_ORG_WINS` 变 0；歧义取任意行 → `RESOLVER_AMBIGUOUS_EMPTY` 变 0；缺 `org_id=siteOrg` 回退 → `RESOLVER_SITE_ORG_FALLBACK` 变 0；商户级走错锚 → `RESOLVER_MERCHANT_LEVEL` 变 0；id 与 name 顺序不一致 → `RESOLVER_NAME_SAME` 变 0 | dev |
| R3 | `bash scripts/verify-3087.sh r3 > docs/evidence/3087/R3-label-flip.txt` | `docs/evidence/3087/R3-label-flip.txt` | exit 0；首行 provenance；含 `PENDING_ROWS=4`、`PENDING_LABELS_OK=1`、`PENDING_RAW_LEAK=0`、`PENDING_MERCHANT_MEMBER_SUPPRESSED=1`、`PENDING_MERCHANT_ID_SET=1`、`GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | 未合并 → `PENDING_ROWS=5`；标签回退英文 → `PENDING_RAW_LEAK` 大于 0；抑制了 `merchant_staff` → `PENDING_LABELS_OK` 变 0；网点条目缺 `merchant_id` → `PENDING_MERCHANT_ID_SET` 变 0 | dev |
| R4 | `bash scripts/verify-3087.sh r4 > docs/evidence/3087/R4-badge-unit.txt` | `docs/evidence/3087/R4-badge-unit.txt` | exit 0；首行 provenance；含 `BADGE_CASES=6`、`BADGE_FAIL=0`、`BADGE_CUSTOMER=8`、`BADGE_STAFF=5`、`BADGE_PURE_TECH=3`、`BADGE_ZERO=0`、`BADGE_INVALID_SAFE=1`、`BADGE_ENTRY_COUNT=1`、`NODE_TEST_EXIT=0`；末行 `RESULT: PASS` | 9 个 token 全为期望值 | 员工分支加订单计数 → `BADGE_STAFF` 变 10；漏未读 → `BADGE_CUSTOMER` 变 6；`NaN` 透传 → `BADGE_INVALID_SAFE` 变 0；按底层邀请行数计 → `BADGE_ENTRY_COUNT` 变 0（用例⑥得 2） | dev |
| R5 | `bash scripts/verify-3087.sh r5 > docs/evidence/3087/R5-h5-render.txt` | `docs/evidence/3087/R5-h5-render.txt` | exit 0；首行 provenance；含 `H5_INVITE_ROWS=1`、`H5_JOIN_ROW_BADGE=1`、`H5_NAV_BADGE=8`、`H5_MODAL_MERCHANT=1`、`H5_MODAL_SITE_ROLE=1`、`H5_MODAL_RAW_CODE=0`、`H5_RENDER_ERRORS=0`、`H5_PREFIX_RED=1`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 9 个 token 全为期望值 | 不合并（桩 2 条）→ `H5_INVITE_ROWS` 变 2；角标仍用 `isStaff?0:unreadCount` → `H5_NAV_BADGE` 变 2；行角标缺失 → `H5_JOIN_ROW_BADGE` 变 0；渲染英文码 → `H5_MODAL_RAW_CODE` 变 1；渲染报错 → `H5_RENDER_ERRORS` 大于 0；修前形态自证失败（判定恒绿）→ `H5_PREFIX_RED` 变 0 | dev |
| R6 | `bash scripts/verify-3087.sh r6 > docs/evidence/3087/R6-weapp-render.txt` | `docs/evidence/3087/R6-weapp-render.txt` | exit 0；首行 provenance；含 `WEAPP_INVITE_ROWS=1`、`WEAPP_JOIN_ROW_BADGE=1`、`WEAPP_NAV_BADGE=4`、`WEAPP_RENDER_ERRORS=0`、`WEAPP_PREFIX_RED=1`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | 员工恒 0 → `WEAPP_NAV_BADGE` 变 0；员工分支加订单计数 → `WEAPP_NAV_BADGE` 变 7；行角标缺失 → `WEAPP_JOIN_ROW_BADGE` 变 0；渲染报错 → `WEAPP_RENDER_ERRORS` 大于 0 | dev |
| R7 | `bash scripts/verify-3087.sh r7 > docs/evidence/3087/R7-contract-lint.txt` | `docs/evidence/3087/R7-contract-lint.txt` | exit 0；首行 provenance；含 `API_DOC_FIELDS=1`、`API_DOC_GROUP_RULES=1`、`DOC_BADGE_SUM=1`、`DOC_JOIN_COUNT=1`、`CODE_DOC_FIELDS_MATCH=1`、`ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | 文档缺 4 字段之一 → `API_DOC_FIELDS` 变 0；文档写了未实现字段 → `CODE_DOC_FIELDS_MATCH` 变 0；§2.20 仍写「未读数」→ `DOC_BADGE_SUM` 变 0；§2.6.4 未写数量角标 → `DOC_JOIN_COUNT` 变 0；漏 import → `LINT_NO_UNDEF` 大于 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3087/R1-merge.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3087/R2-resolver.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3087/R3-label-flip.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3087/R4-badge-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3087/R5-h5-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3087/R6-weapp-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3087/R7-contract-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3087/pre-ready-3087.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3087/evidence.json`：`schema_version=1`、`issue=3087`、`build`/`commit`/`dirty=false`；每行的 `command`/`assert`/`expected`/`negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`（selector 本次返回的 5 个模块）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Decision Lock

| # | 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|---|---|---|---|---|
| D1 | **组键 = `merchant_id`**（`merchants.id`，经唯一解析器）；`group_key` 在未解析时回落 `invite:<id>`。禁止按 `merchant_name` 字符串分组 | Architect | 本计划接受即锁定 | 按名字分组会在重名/歧义空串时错分或分裂（评论 #1 明令禁止），并使 R1 的 `MERGE_ROWS_SAME_NAME=2` 失配 |
| D2 | **从属条目只限 `merchant_member`（及等价 `kind==""`+`role∈{"","member"}`）**；`merchant_staff`/`repair_technician`/`platform_staff` 不抑制 | Architect | 本计划接受即锁定 | 这三类承载不同角色/能力（`member_invite_2114.go:420-430` 的三种 `kind`、`platform_staff.go`），一并隐藏等于吞掉角色授予；R1 的 `MERGE_ROWS_MERCHANT_STAFF=2` 守护 |
| D3 | **fail-closed**：商户 0 行 / ≥2 行 / 名为空 / 网点悬空 → 不合并、`merchant_id=""`、`group_key="invite:<id>"` | Architect | 本计划接受即锁定 | 取「任意一行」会跨商户误合并（`#2248/#2338` 歧义纪律）；R2 的 `RESOLVER_AMBIGUOUS_EMPTY=1` 守护 |
| D4 | **计数 = 合并后条目数**（`group_count` / `data.count` / 角标），不是 `staff_invites` 行数 | Owner（D2）+ Architect | 本计划接受即锁定 | 用行数会让角标重新变 2（Issue 原始困惑）；R1 的 `GROUP_COUNT_MATCH`、R4 的 `BADGE_ENTRY_COUNT` 守护 |
| D5 | **`profileBadgeTotal` 语义**：`unread + pendingInviteCount + (isStaff && isTech ? pendingQuoteCount : 0) + (!isStaff ? orderCounts.reserved + orderCounts.in_lease : 0)`；非法值归零、返回非负整数 | Owner（D3）+ Architect | 本计划接受即锁定 | 口径漂移会让角标与页面徽标不一致（Owner D3 要求「以 Profile 页实际渲染的徽标为准」）；两端各写一份会再次分叉（#2083 同类事故） |
| D6 | **员工角标从恒 0 改为求和（含未读）**：属语义翻转 §2 F5，理由 = Owner D3 + `ui.md` §2.20 现文即「取未读数传给 profile Tab」 | Owner（D3）+ Architect | 本计划接受即锁定 | 保留 `isStaff ? 0` 会让员工永远看不到待处理邀请（本单核心诉求）；R6 的 `WEAPP_NAV_BADGE=4` 守护 |
| D7 | **不改接受行为**：`/accept` 与邀请创建入口零改动；`group_invite_ids` 仅为下发字段供 #3088 复用 | Architect | 本计划接受即锁定 | 在 S1 里顺手改接受会造成与 #3088 的职责重叠与并发冲突 |
| D8 | **向前兼容**：旧响应字段全保留，只新增字段；前端对缺失的分组字段有回退（`group_key || id`、`role_label || '成员'`） | Architect | 本计划接受即锁定 | 破坏旧字段会让 #3061 渲染用例与旧客户端回归 |
| D9 | **全量套件不在本单行级执行**（#2651）：行级只跑 `go build ./...` + 定向测试 + 前端定向用例；全量由 Gate-Board 波次承担 | Architect + Owner | Gate-Board #2450 必须 OPEN 且含 `type:batch`（已核对） | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D10 | **`docs/evidence/3061/` 历史产物不改写**：本单只更新其断言源测试；`scripts/verify-3061.sh r3` 若重跑会与历史快照不同，需 Owner 另立 Issue 重基线 | Architect | 本计划接受即锁定 | 静默改写他单证据 = 篡改历史快照；不登记则未来重跑者会误判为回归 |
| D11 | **selector 告警登记**：本次 selector 返回 `light-heavy`/`verification-matrix`/`plan-completeness`/`api-path-check`/`contract-check`；被 cap 丢弃的模块以 `SKIP:CHECK_NOT_SELECTED <module>` 记录（`frontend-ui-interaction-check`、`ux-walkthrough`、`core-doc-check`、`i18n-scan` 等），本单按内联最小步骤执行：H5/weapp 同步（D12）、核心文档（`## Core Update`） | Architect | 本计划接受即锁定 | 静默忽略未选模块 = 检查缺口 |
| D12 | **H5 ↔ weapp 不新增可接受差异**：两端消费同一 `profileBadge.mjs`、同一 `JoinSiteModal`、同一 API 字段；不新增 `docs/cases/h5-weapp-differences.md` 条目 | Architect | 本计划接受即锁定 | 若实现中出现两端差异，必须先更新该权威清单再继续（AGENTS.md 强制同步要求） |
| D13 | **口径唯一权威**：`target_semantics` = 本计划的合并/计数/角标口径（唯一进正向断言）；旧「每条邀请一行、角标=未读或 0」只作为 §2 的被翻转历史基线，不参与正向断言 | Architect | 本计划接受即锁定 | 两套口径混用 → `E_SEMANTICS_AUTHORITY` |

## Out of Scope

- **接受/拒绝行为**（S2 #3088）：一键接受同组多条、sibling 置 accepted、失败回滚、`#3066` 的 IAM 事务修复——本单零改动。
- **邀请创建入口**：`InviteToMerchant` / `InvitePlatformStaff` / `SendStaffInvite` / `ApplySiteMembership` 的 kind/role 写入与去重逻辑不改。
- **PC 管理后台**：`frontend-pc` 的邀请列表/角标不在本单（Issue 只提移动端 H5 + weapp）。
- **微信真机视觉验收**：R5/R6 是 jsdom 渲染证据；真机（预体验版）确认由 Owner 回评，不写成已完成（`evidence_type: manual` 的 ops 跟踪单本单不创建，因无部署侧待办）。
- **`scripts/verify-3061.sh` 与 `docs/evidence/3061/`**：不重跑、不改写（D10）。
- **全量 `go test ./...` / `npm run build` / `build:weapp`**：由 Gate-Board #2450 波次承担（D9）。
- **`docs/cases/h5-weapp-differences.md`**：不新增条目（无新差异，D12）。
- **DB 结构/迁移/数据回填**：无（本单只改读路径聚合，不落库）。

## Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | `GET /api/user/invitations/pending` 行（第 539 行）只描述 #2216 匹配口径与 #2222 的 `merchant_name`；说明段无分组/合并规则 | 该行补「#3087：响应新增 `merchant_id`（`merchants.id`，未解析为空）、`group_key`（合并组键）、`group_count`（合并后条目数）、`group_invite_ids`（同组底层邀请 id）、`data.count`（合并后条目总数）」；说明段追加 4 条合并规则（同商户有网点级条目时抑制 `merchant_member`；每网点级一条；仅商户级时保留 1 条；解析歧义/未知不合并） | 端点行为变更（新增字段 + 合并语义）必须与契约文档同步，否则前端/PC/后续 S2 消费方按文档读不到真实形状（Endpoint Table Rule + Contract B） |
| `docs/spec/ui/ui.md` | §2.20「移动端个人中心未读角标」只写「Profile 取未读数传给 BottomNav 的 profile Tab」；§2.6.4「个人中心菜单入口」只写「加入商户」显隐门控与条目文案 | §2.20 改为「`我的` tab 数字 = 个人中心页可见数字徽标之和（未读 + 待处理邀请 + 待报价 + 待支付 + 服务中），两端共用 `profileBadgeTotal`；员工同样计入（不再恒 0）」；§2.6.4 的「加入商户」行补「行尾显示合并条目数角标；弹窗按合并条目展示（1 条网点级 = 1 个岗位条目，商户级 `merchant_member` 不单独占条）」 | 两条口径都变了（角标语义、条目数与展示），不登记会延续「代码与 ui.md 漂移」（现状 `isStaff ? 0` 已与 §2.20 冲突） |

## Dependencies

- 无

### Files（变更文件清单）

- `backend/handlers/merchant_name_resolve.go`
- `backend/handlers/staff_invite.go`
- `backend/handlers/staff_invite_pending_3087_test.go`
- `backend/handlers/invite_role_label_3061_test.go`
- `frontend-mobile/src/utils/profileBadge.mjs`
- `frontend-mobile/src/utils/profileBadge.test.mjs`
- `frontend-mobile/src/pages/Profile.jsx`
- `frontend-mobile/src/pages-weapp/Profile.jsx`
- `frontend-mobile/src/components/JoinSiteModal.jsx`
- `frontend-mobile/scripts/page-smoke/invite-merge-badge-3087.test.jsx`
- `frontend-mobile/scripts/page-smoke/weapp-profile-badge-3087.test.jsx`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `scripts/verify-3087.sh`
- `docs/evidence/3087/plan.md`
- `docs/evidence/3087/R1-merge.txt`
- `docs/evidence/3087/R2-resolver.txt`
- `docs/evidence/3087/R3-label-flip.txt`
- `docs/evidence/3087/R4-badge-unit.txt`
- `docs/evidence/3087/R5-h5-render.txt`
- `docs/evidence/3087/R6-weapp-render.txt`
- `docs/evidence/3087/R7-contract-lint.txt`
- `docs/evidence/3087/evidence.json`
- `docs/evidence/3087/work-summary.md`
- `docs/evidence/3087/changed-files.txt`
- `docs/evidence/3087/pre-ready-3087.json`

只读引用（本单**不修改**，仅被矩阵行引用为输入/守卫对象）：

- `backend/main.go`（路由注册，端点存在性核对）
- `backend/handlers/merchant_name_resolve.go` 的 `uniqueMerchantName` / `resolveMerchantNameByScope` 语义（保持，另有 3 个调用点）
- `frontend-mobile/src/components/BottomNav.jsx`、`frontend-mobile/src/components-weapp/BottomNav.jsx`（`badges` 渲染契约，本单不改）
- `frontend-mobile/src/utils/pendingOrder.test.mjs`（`node --test` 先例）
- `frontend-mobile/scripts/page-smoke/join-invite-role-label-3061.test.jsx`（#3061 渲染回归，本单不改，须保持绿）
- `docs/evidence/3061/R3-guard.txt`（#3061 的历史证据快照，不改写，D10）

### Workload

- Size: M
- Basis: 5 个实现文件（后端 2 + 前端 3）+ 1 个新增纯函数 + 4 个测试文件（2 Go / 1 `node:test` / 2 渲染）+ 2 份核心文档 + 1 个证据执行器 + 7 条证据行；零 migration、零新端点、零 IAM 变更、零跨仓依赖
- Confidence: high（合并/计数/角标三处口径均由 Owner 决策固定；商户解析唯一实现与 fail-closed 已有 `uniqueMerchantName` 先例；渲染证据沿用 `scripts/page-smoke` 既有 `render(` 模式；被翻转断言已逐条定位）
- 备注：`select-checks.sh` 返回 5 个模块，其余模块按 `SKIP:CHECK_NOT_SELECTED` 记录（D11）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3087.sh r1 r2 r3 r4 r5 r6 r7`（一次产出 7 份 artifact，由 `verify_lib_finish 3087` 逐行对账）
- 语料一致性：`bash scripts/contract-tokens.sh --plan docs/evidence/3087/plan.md --issue 3087 --verify`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3087 --summary-file docs/evidence/3087/work-summary.md --changed-files docs/evidence/3087/changed-files.txt --evidence-file docs/evidence/3087/evidence.json --report docs/evidence/3087/pre-ready-3087.json --affected-cmd "cd backend && go build ./..." --affected-cmd "cd backend && go test ./handlers -run 'TestListMyPendingInvitations|TestResolveMerchantForInvite3087' -count=1"`
- 全量：`go test ./...` 由 Gate-Board #2450 波次承担（D9）。
- 部署侧：无（本单不改 DB/迁移/外部服务；真机视觉由 Owner 回评，不进本单 gate）。

*Model: DeepSeek V4.1 Flash 1017*


