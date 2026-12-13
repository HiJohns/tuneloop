## Accepted Plan (Rev 2)

Issue: #3243 — [P3] 登录点选择样式统一（PC 选择组织页 / 移动端登录点选择页）
Checks-Index: v1

> 选定检查模块（`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,needMore,size:L" --files "<本单 Files>" --list`）：
> `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`api-path-check.md`、`frontend-diag.md`。
> 选择器输出 `WARN:CHECK_UNKNOWN_TAG status:accepted` / `needMore` / `size:L`（Issue 只带状态与体量标签）→ 已按 baseline 三件套 + 两个内容相关模块执行，未识别标签记录于 Decision Lock D-G，不视为遗漏。

---

## 修订说明（Rev 1 → Rev 2）

Rev 1 以「身份」模型出计划（员工 0 / 维修师 1 / 顾客 2 三档排序、维修师为独立一条身份）。Owner 2026-12-12 口径重定基（Issue 正文 + comment #8）：**登录时选择的是登录点，不是身份**；同一组织的多种角色**一次登录一并生效**，只产生**一个**登录点，角色是它的徽标。因此 Rev 2 作废 Rev 1 的以下结论：

| Rev 1 | Rev 2（本计划） |
|-------|-----------------|
| 排序分三档（员工 0 / 维修师 1 / 顾客 2） | 排序只分两组：组织登录点 0 / 顾客 1；组内按服务端 `label` 稳定序 |
| 维修师 = 独立一条身份（D5） | 维修师 = 同组织登录点上的一个徽标（`functional_roles` 承载，#3257/#3258） |
| 排序只做「响应级消歧 + 服务端重排 contexts」 | 新增机器可读 `rank` + `role_badges`；跨账户的全局序由共享比较器产出（Issue 正文阻塞项选型 (b)，见 D-A） |
| legacy `is_customer=false` 且 `org_id` 空 → 写「顾客」 | 只有 `type=customer` 才写「顾客」；legacy 员工回退商户/网点基名（前两轮驳回项 2） |
| 文档只改 3 份 | 追加 `docs/topics/iam/iam-notes.md`（前两轮驳回项 3） |

前两轮驳回的三条遗留均在本 Rev 2 有对应行：响应级排序契约（D-A / R2 / R4）、legacy label（D2 / R1 / R4）、文档同批同步（Core Update / R8）。

---

## 现状核查（只读，可复现）

| # | 事实 | 位置（develop） | 结论 |
|---|------|-----------------|------|
| F1 | 移动端登录点页把**全部账户的 contexts 平铺**成一个列表 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:36-69` | 用户看到的是跨账户的平铺序列 |
| F2 | 前端按 `contexts[]` 原序渲染，无排序 | 同文件 `:236`（`contextItems.map`） | 顺序 = 服务端/IAM 原序 |
| F3 | 徽标取 `identityRoleText(role ∪ functional_roles)` | 同文件 `:248`；`frontend-mobile/src/utils/identity.js:74-78` | 只读 role/fn，无「网点角色」合并语义，且不做 `site_admin` 隐含 `site_member` |
| F4 | contexts 由 IAM 派生：**每个非 `member` 关系一条** | beaconiam `internal/auth/login_contexts.go:31-59`（`BuildLoginContexts`） | 同一组织的关系若重复，会出两条同 `org_id` 的上下文（无唯一约束：`internal/models/user_org_relation.go` 仅普通 index） |
| F5 | IAM 主文本 = `org.Name`，primary 组织覆盖为「平台总部」 | 同上 `:47-52` | 基名应优先采用 IAM 覆盖值 |
| F6 | 服务端 label 目前固定「商户名 · 网点名」式组合 | `backend/handlers/auth.go:1034-1049`（`wxIdentityLabel2455`） | 与 PC 的 `org_name` 不同源；冲突才该升级 |
| F7 | **legacy 分支把非顾客 + 空 `org_id` 写成「顾客」** | `backend/handlers/auth.go:1069-1076`（`enrichWxContexts2455`） | 前两轮驳回项 2：员工 legacy 条目被显示成「顾客」 |
| F8 | `WxAccounts` 逐账户构造 `accounts[]`，无 `rank` / 徽标字段 | `backend/handlers/auth.go:926-995` | 无机器可读排序键，跨账户顺序不可表达 |
| F9 | 当前登录点已落盘 `login_context = {type, context}` | `AccountSelect.jsx:135`、`:203`；清除见 `Profile.jsx:348` / `services/api.js:306-308` | 页面可直接比对，无需新接口 |
| F10 | 切换入口条件 = `login_contexts.length > 1 \|\| isStaff` | `frontend-mobile/src/pages-weapp/Profile.jsx:227-237`、`:447-459` | 条件不变，只改文案 |
| F11 | H5 无登录点页（占位「请使用网页版登录」） | `frontend-mobile/src/pages/account-select/index.tsx:4-7`；差异已登记 `docs/cases/h5-weapp-differences.md`（A23） | 本单「移动端」= weapp |
| F12 | PC「选择组织页」由 IAM 渲染（本仓无渲染点） | beaconiam `ui/src/pages/SelectOrg.tsx` + `internal/auth/login_contexts.go`（跨仓跟进单 `HiJohns/beaconiam#534` 已 OPEN） | 本仓改不到，见 Out of Scope |
| F13 | 预取缓存只存 `accounts`（不含其它顶层键） | `frontend-mobile/src/services/api.js:187-192`；消费于 `AccountSelect.jsx:80-98` | 决定了排序契约不能用「新增顶层平铺数组」（会丢预取路径），见 D-A |
| F14 | 既有回归基线：`#2849` 页面 smoke（3 条上下文、不合并） | `frontend-mobile/scripts/page-smoke/account-select-2849.test.jsx` | Rev 2 必须保持绿（R5 同时跑） |

**结论**：真正缺失的是 **label 基名（F6）**、**可跨账户表达的排序键（F8）**、**徽标合并口径与同组织去重（F3/F4）**、**当前登录点标识（F9 未用）**、**legacy 误写「顾客」（F7）**。副标题中文职位（F3）与切换入口（F10）属口径固化 / 文案对齐；PC 侧（F12）跨仓。

---

## 统一规则（本单唯一口径）

### D1 登录点模型（一组织 = 一个登录点）

- 一个登录点 = 一个组织上下文（IAM `org_id`）或「顾客」。
- **同一账户内 `org_id` 相同的多条上下文合并为一条登录点**（`BuildLoginContexts` 逐关系生成，关系无唯一约束 → 必须去重）：`role_badges` 取并集、`functional_roles` 取并集、`label` 基名取首条可解析值、保留一条 `org_id`。合并时打 `log.Printf("[wxAuth] #3243 merged same-org contexts org_id=%s count=%d")`（可观测，失败不静默）。
- 禁止按角色拆出多个选项：`role` / `functional_roles` 只作为**徽标输入**，不产生额外条目。
- 登录行为不变：选择仍按 `context`（=`org_id` 或 `customer`）→ `POST /api/auth/wx-login-select`；`role` / `functional_roles` / `label` / `rank` / `role_badges` 均为展示字段。

### D2 label（服务端唯一展示口径）

基名按序回退：IAM 覆盖 label（`ct.label` 非空且 ≠ `org_name`，如「平台总部」）→ `org_name` → `site_name` → `merchant_name` → `#<org_id 前 8 位>`。

- 顾客上下文：`type=customer` → IAM label（缺失则 `顾客`）。
- legacy 账户（无 `contexts`）：`is_customer=true` → `顾客`；否则基名 = `site_name` → `merchant_name` → `name` → `nickname` → `员工登录点`，**永不为「顾客」**。
- 响应级消歧（一次响应内所有非顾客登录点参与）：同基名成组时整体升级 `商户名 · 基名` → `商户名 · 网点名` → `基名 · #<org_id 前 6 位>`；与输入顺序无关、幂等；同一响应内非顾客 label 互不相同（保住 #2455 跨商户同名网点可辨识）。
- 前端**不得自拼** label（禁止 `sites.name` / `merchant + ' · ' + site`）。

### D3 排序（机器可读键 + 共享比较器）

服务端下发 `rank`（int）：组织登录点 `0`，顾客 `1`。规范序 = **`rank` 升序 → `label` 码点序升序 → `user_id` 升序**（三级全序，故幂等且与输入顺序无关）。

- 服务端在每个账户内按该比较器排 `contexts[]`（数组顺序稳定、可断言）。
- 跨账户的全局序由共享比较器产出：`frontend-mobile/src/utils/accountSelect.mjs` 的 `compareLoginPoints` / `sortLoginPoints`（纯函数、单测幂等）；前端只按服务端 `rank` 与 `label` 排序，不读 `sites` 表、不拼文本。
- 该比较器是两端（移动端现状 / PC via beaconiam#534）与 api.md 契约的共同定义。

### D4 角色徽标（`role_badges`）

- 服务端组合，前端只渲染：`codes = normalize(role) ∪ normalize(functional_roles[])`；归一表与前端 `JWT_ROLE_CODES` 同口径（`ADMIN→site_admin`、`OWNER→merchant_admin`、`STAFF/WORKER→site_member`、`repair_technician` 原样）。
- `site_admin` 隐含 `site_member`（出现 `site_admin` 时丢弃 `site_member`），其余以 ` · ` 连接。
- 展示序固定：`网点管理员`、`员工`、`维修师傅`、`商户管理员`、`商户员工`；未知 code 丢弃；组织登录点无已知 code → `员工`；顾客 → `顾客`。
- Owner 示例落点：商户 B 直属员工 + 技师 → `员工 · 维修师傅`；网点 C 管理员 → `网点管理员`。

### D5 当前登录点标识（weapp）

读取 `login_context`（`{type, context}`）与登录点比对（`org:<org_id>` / `customer:customer`）：命中行显示「当前登录点」徽标、右侧按钮文案「当前」且点击**不发起登录**；无记录 → 不显示、行为与今天一致。

### D6 切换入口（规格固化 + 文案对齐）

小程序「我的 → **切换登录点**」为唯一入口，触发条件沿用 #2081（`login_contexts.length > 1 || isStaff`）；PC 一次 OAuth 会话只绑定一个组织，无会话内切换语义，不做。

---

## 实施步骤

1. **后端口径单点**：新增 `backend/handlers/wx_identity_display.go`（包内纯函数）：`wxIdentityLabelBase`、`disambiguateWxIdentityLabels`、`normalizeWxIdentityRoleCodes`、`wxIdentityRoleBadges`、`wxIdentityRank`、`compareWxIdentityPoints`、`finalizeWxIdentityResponse`（响应级消歧 → 同账户同 `org_id` 合并 → 每账户排序）。不新增顶层响应键，不改 `wx-login-select`。
2. **接线 `WxAccounts`**：`backend/handlers/auth.go` 的 `WxAccounts` 改为「先收集全部 entry（contexts + legacy 账户级）→ `finalizeWxIdentityResponse` 一次 → 回填 `accounts[]`」；每条 context 增加 `rank` / `role_badges`；legacy 账户增加 account 级 `rank` / `role_badges` 且修掉「顾客」误写（F7）；保留 `org_name` / `merchant_name` / `site_name` / `label` / `contexts` 全部既有字段。
3. **前端纯函数**：`frontend-mobile/src/utils/accountSelect.mjs` 新增 `loginPointRank` / `compareLoginPoints` / `sortLoginPoints` / `buildLoginPoints(accounts)` / `currentLoginPointKey(loginContext)` / `isCurrentLoginPoint(item, key)`（保留既有 #2425 函数不变）。
4. **登录点页**：`AccountSelect.jsx` 用 `sortLoginPoints(buildLoginPoints(accounts))` 渲染；徽标优先 `role_badges.join(' · ')`，缺失回退 `identityRoleText`（legacy 响应）；命中当前登录点 → 徽标「当前登录点」+ 按钮「当前」+ 点击 no-op；文案改为「选择登录点」「该微信关联了 N 个登录点」；`login_contexts` 落盘内容与 `handleContextLogin` 请求体**保持不变**。
5. **切换入口文案**：`Profile.jsx:453`「切换身份」→「切换登录点」（仅文案与注释，条件不变）。
6. **语义翻转（强制登记）**：
   - `backend/handlers/wx_accounts_context_label_2455_test.go:112`（LABEL_A `cadenza · 卡丹萨乐器`）→ `海淀店`（基名 = `org_name`）；`:113`（LABEL_B）→ `卡丹萨西铁营`；`:126`（LEGACY_LABEL `卡丹萨 · 卡丹萨乐器`）→ `卡丹萨乐器`（基名 = `site_name`）；`:210`（SYNCED_LABEL）→ `卡丹萨乐器`。新增同 `org_name` 跨商户冲突用例，断言升级为「商户名 · 基名」（`#2455` 可辨识性不回归）。
   - `docs/spec/ui/ui.md:1707-1720`（§2.24）与 `:1091-1095`（§2.6.4a）、`docs/topics/iam/iam-notes.md:64-65`、`docs/spec/api/api.md:324-350` 与 `:1733`：旧「组织名 + 角色标签」「固定 商户名 · 网点名」「维修师傅独立标签」表述统一改写为 D1–D6。
   - `frontend-mobile/scripts/page-smoke/account-select-2849.test.jsx` **不翻转**：其 fixture 为两个不同组织 + 顾客，D3 下仍为 3 行且不合并（R5 同跑以证不回归）。
7. **文档同批同步**（Core Update）：ui.md §2.24 + §2.6.4a、api.md（wx-accounts 的 `label` / `rank` / `role_badges` / 排序与合并契约 + `:1733` 冲突说明）、`docs/cases/account-select.md`（P-05 seq 5 展示与验收）、`docs/topics/iam/iam-notes.md`（技师由 fn 承载、登录点口径）。
8. **证据执行器**：`scripts/verify-3243.sh <r1..r8|selfcheck>`，`source scripts/verify-lib.sh`，产物首行 `verify_lib_provenance 3243`、末行 `verify_lib_finish 3243`；重命令经 `scripts/heavy-run.sh`（host 锁）；R5 同时跑 `account-select-3243` 与 `account-select-2849` 两个用例文件。
9. **测试**：新增 `backend/handlers/wx_identity_display_3243_test.go`（`TestWxIdentityLabel3243`、`TestWxIdentityOrder3243`、`TestWxIdentityMergeBadges3243`、`TestWxAccountsLoginPointsPayload3243`）与 `frontend-mobile/scripts/page-smoke/account-select-3243.test.jsx`（jsdom `render` + DOM 断言 + 比较器幂等）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 label 基名 / IAM 覆盖 / 冲突升级 / legacy 修复 | `backend/handlers/wx_identity_display.go` | `wxIdentityLabelBase` + `disambiguateWxIdentityLabels`（`WxAccounts` 实际调用路径） | 三组 fixture：唯一基名 + IAM 覆盖（平台总部）+ 同 `org_name` 跨商户冲突 + 全字段缺失；legacy 员工（有/无 `org_id`） | 服务端 | 基名 = `org_name`；IAM 覆盖优先；冲突组整体升级为「商户名 · 基名」；缺失回退 `#<org_id:8>`；legacy 员工为网点/商户基名且**不是**「顾客」；非顾客 label 互不相同 | `bash scripts/verify-3243.sh r1` → `docs/evidence/3243/R1-label.txt` |
| R2 排序契约（rank 0/1 + 三级全序 + 幂等） | `backend/handlers/wx_identity_display.go` | `wxIdentityRank` + `compareWxIdentityPoints` | 5 条混合登录点（组织 ×3、顾客 ×2）打乱后重放 | 服务端 | rank 序列 `0,0,0,1,1`；顾客恒在最后；逐对严格递增（全序）；逆序重放结果一致（幂等）；同名顾客按 `user_id` 稳定 | `bash scripts/verify-3243.sh r2` → `docs/evidence/3243/R2-order.txt` |
| R3 同组织多角色 = 一个登录点 + 徽标并集 | `backend/handlers/wx_identity_display.go` | `finalizeWxIdentityResponse`（同账户同 `org_id` 合并）+ `wxIdentityRoleBadges` | 同一账户 2 条同 `org_id` 上下文（`ADMIN` 与 `STAFF` + `functional_roles=[repair_technician]`）+ 1 顾客 | 服务端 | 合并为 1 条登录点；徽标 `网点管理员 · 维修师傅`（`site_admin` 隐含 `site_member`，不出现「员工」）；顾客徽标 `顾客`；`role_badges` 非空 | `bash scripts/verify-3243.sh r3` → `docs/evidence/3243/R3-badges.txt` |
| R4 端点契约（rank / 徽标 / label 同源 / 字段保留 / legacy） | `backend/handlers/auth.go` | `GET /api/auth/wx-accounts` | IAM mock：账户 A 3 条上下文（组织/组织/顾客）、账户 B 1 条组织、账户 C legacy 员工 | 服务端 | 每账户 `contexts[]` 按 rank+label+user_id 排好；每条含 `rank` / `role_badges`；`label` 基名 = `org_name`；`org_name`/`merchant_name`/`site_name`/`context` 全部保留；legacy 账户 `label` 非「顾客」且 rank=0 | `bash scripts/verify-3243.sh r4` → `docs/evidence/3243/R4-payload.txt` |
| R5 登录点页 render：排序 / 徽标 / 当前登录点 / 不重入 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx` | `/pages-weapp/account-select/index`（jsdom `render` + `fireEvent` + `screen` DOM 断言） | 4 条登录点（顾客置首、组织乱序，其中 1 条无 `role_badges`）+ `login_context={type:'org',context:'org-C'}` | weapp | 渲染顺序 = 规范序（顾客最后）；徽标渲染 `role_badges`，缺失回退 `identityRoleText`；当前行有「当前登录点」徽标 + 按钮「当前」；点击当前行不发请求；比较器幂等；`#2849` 用例保持绿 | `bash scripts/verify-3243.sh r5` → `docs/evidence/3243/R5-render.txt` |
| R6 前端 lint（no-undef=0） | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx` / `frontend-mobile/src/utils/accountSelect.mjs` / `frontend-mobile/src/pages-weapp/Profile.jsx` | `npx eslint`（3 个改动文件） | Node 22 | weapp/H5 共享源 | 退出码 0 且 `no-undef` 计数为 0；覆盖文件数 = 3 | `bash scripts/verify-3243.sh r6` → `docs/evidence/3243/R6-eslint.txt` |
| R7 后端编译冒烟 | `backend/handlers/auth.go` / `backend/handlers/wx_identity_display.go` | `cd backend && go build ./...` | 全包编译 | 服务端 | 退出码 0 | `bash scripts/verify-3243.sh r7` → `docs/evidence/3243/R7-build.txt` |
| R8 规格与用例文档口径 | `docs/spec/ui/ui.md` / `docs/spec/api/api.md` / `docs/cases/account-select.md` / `docs/topics/iam/iam-notes.md` | 文档断言（grep 锚点） | 静态 | 服务端 + weapp + PC 规格 | 四份文档含 D1–D6 口径锚点（登录点模型 / label 规则 / 排序契约 / 徽标规则 / 当前登录点 / 冲突消解 / 技师由 fn 承载 / PC 跟进单） | `bash scripts/verify-3243.sh r8` → `docs/evidence/3243/R8-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R5 | render | jsdom `render` + `fireEvent` + `screen` DOM 断言（页面级入口） |

## G0 Golden Acceptance

| 行 | fixture（精确输入） | entry（生产入口） | artifact | assertions | negative |
|----|--------------------|-------------------|----------|------------|----------|
| R1 | `{org_name:"海淀店", site:"卡丹萨乐器", merchant:"cadenza"}`；`{org_name:"平台总部组织", label:"平台总部"}`；两条 `org_name="卡丹萨乐器"` 分属 `cadenza`/`卡丹萨`；`{org_id:"org12345-aaaa"}` 全缺；legacy 员工 A（`org_id`=西铁营网点）/ B（`org_id` 空、`tenant`=cadenza） | `wxIdentityLabelBase` + `disambiguateWxIdentityLabels`（`WxAccounts` 调用） | `docs/evidence/3243/R1-label.txt` | `LBL_ORG_BASE_OK=1`、`LBL_PRIMARY_OVERRIDE=1`、`LBL_COLLISION_PAIR=2`、`LBL_FALLBACK_OK=1`、`LBL_LEGACY_SITE=1`、`LBL_LEGACY_MERCHANT=1`、`LBL_LEGACY_NOT_CUSTOMER=1`、`LBL_UNIQUE_OK=1`、`RESULT: PASS` | 关掉消歧 → `LBL_UNIQUE_OK=0`；legacy 走旧分支 → `LBL_LEGACY_NOT_CUSTOMER=0`；基名改取 `site_name` → `LBL_ORG_BASE_OK=0` |
| R2 | 5 条登录点：组织 A/B/C + 顾客 u1/u2，输入序 `[customer-u2, orgB, customer-u1, orgA, orgC]`；再以逆序重放 | `wxIdentityRank` + `compareWxIdentityPoints` + `sortWxIdentityContexts` | `docs/evidence/3243/R2-order.txt` | `ORD_COUNT=5`、`ORD_RANKS_OK=1`、`ORD_CUSTOMER_LAST=1`、`ORD_IDEMPOTENT=1`、`ORD_TIE_USER=1`、`RESULT: PASS` | 顾客 rank 归 0 → `ORD_CUSTOMER_LAST=0`；去掉 `user_id` 兜底 → `ORD_TIE_USER=0`；比较器只比 label → `ORD_RANKS_OK=0` |
| R3 | 账户 A：ctx1 `{org_id:X, role:ADMIN}`、ctx2 `{org_id:X, role:STAFF, functional_roles:[repair_technician]}`、ctx3 `{type:customer}` | `finalizeWxIdentityResponse` + `wxIdentityRoleBadges` | `docs/evidence/3243/R3-badges.txt` | `MRG_POINTS=1`、`MRG_BADGE_COUNT=2`、`MRG_ADMIN_IMPLIES=1`、`MRG_CUSTOMER_BADGE=1`、`RESULT: PASS` | 不合并 → `MRG_POINTS=2`；不丢 `site_member` → `MRG_ADMIN_IMPLIES=0`；按角色拆行 → `MRG_BADGE_COUNT=1` |
| R4 | IAM mock：A=3 contexts（2 组织 + 顾客）、B=1 组织、C=legacy 员工（`is_customer=false, org_id=""`）；本地 sites/merchants 行齐备 | `GET /api/auth/wx-accounts` | `docs/evidence/3243/R4-payload.txt` | `PAY_CONTEXTS=4`、`PAY_RANKS_OK=1`、`PAY_BADGES=1`、`PAY_LABEL_ORG=1`、`PAY_FIELDS_KEPT=1`、`PAY_LEGACY_NOT_CUSTOMER=1`、`PAY_CONTEXT_KEYS_KEPT=1`、`RESULT: PASS` | 删 `site_name` → `PAY_FIELDS_KEPT=0`；label 回退旧组合 → `PAY_LABEL_ORG=0`；legacy 仍写「顾客」→ `PAY_LEGACY_NOT_CUSTOMER=0` |
| R5 | 4 条登录点（序为 `customer, org-C(无 role_badges), org-A(role_badges=[员工,维修师傅]), org-B`）+ `login_context={type:'org',context:'org-C'}` | `/pages-weapp/account-select/index`（`AccountSelect`） | `docs/evidence/3243/R5-render.txt` | `UI_ITEMS=4`、`UI_CUSTOMER_LAST=1`、`UI_CURRENT_BADGE=1`、`UI_CURRENT_BUTTON=1`、`UI_CURRENT_NOOP=1`、`UI_BADGE_TEXT=1`、`UI_BADGE_FALLBACK=1`、`UI_COMPARATOR_IDEMPOTENT=1`、`UI_REGRESSION=1`、`RESULT: PASS` | 去掉排序 → `UI_CUSTOMER_LAST=0`；去掉当前登录点判定 → `UI_CURRENT_BADGE=0`；当前行仍可点（发请求）→ `UI_CURRENT_NOOP=0` |
| R6 | 本单 3 个前端改动文件 | `npx eslint` | `docs/evidence/3243/R6-eslint.txt` | `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILE_COUNT=3`、`RESULT: PASS` | 漏 import `storage` → `LINT_NO_UNDEF` 非 0；只 lint 2 个文件 → `LINT_FILE_COUNT=2` |
| R7 | `backend` 模块全包 | `cd backend && go build ./...` | `docs/evidence/3243/R7-build.txt` | `BUILD_EXIT=0`、`RESULT: PASS` | 引入未使用符号 → `BUILD_EXIT` 非 0 |
| R8 | 四份文档 | 文档锚点断言（grep） | `docs/evidence/3243/R8-docs.txt` | `DOC_UI_POINT=1`、`DOC_UI_LABEL=1`、`DOC_UI_ORDER=1`、`DOC_UI_BADGE=1`、`DOC_UI_CURRENT=1`、`DOC_API_LABEL=1`、`DOC_API_RANK=1`、`DOC_API_BADGE=1`、`DOC_API_COLLISION=1`、`DOC_CASE=1`、`DOC_IAM=1`、`DOC_PC=1`、`RESULT: PASS` | 漏写排序契约 → `DOC_API_RANK=0`；漏写 PC 跟进 → `DOC_PC=0`；漏改 iam-notes → `DOC_IAM=0` |

## Artifact Provenance

每份产物首行由 `verify_lib_provenance 3243` 生成，末行由 `verify_lib_finish 3243` 写入 `RESULT: PASS|FAIL`；`dirty=true` 判失败。

- 首行形态：`# build=1.0.<fix 短码> # commit=<fix 完整 sha> # dirty=false`（工具生成，不手填）

| artifact | 生产者 |
|----------|--------|
| `docs/evidence/3243/R1-label.txt` | `bash scripts/verify-3243.sh r1` |
| `docs/evidence/3243/R2-order.txt` | `bash scripts/verify-3243.sh r2` |
| `docs/evidence/3243/R3-badges.txt` | `bash scripts/verify-3243.sh r3` |
| `docs/evidence/3243/R4-payload.txt` | `bash scripts/verify-3243.sh r4` |
| `docs/evidence/3243/R5-render.txt` | `bash scripts/verify-3243.sh r5` |
| `docs/evidence/3243/R6-eslint.txt` | `bash scripts/verify-3243.sh r6` |
| `docs/evidence/3243/R7-build.txt` | `bash scripts/verify-3243.sh r7` |
| `docs/evidence/3243/R8-docs.txt` | `bash scripts/verify-3243.sh r8` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3243.sh r1` | `docs/evidence/3243/R1-label.txt` | exit 0；首行 provenance；定向单测 `-run 'TestWxIdentityLabel3243'` 输出 `LBL_ORG_BASE_OK=1`、`LBL_PRIMARY_OVERRIDE=1`、`LBL_COLLISION_PAIR=2`、`LBL_FALLBACK_OK=1`、`LBL_LEGACY_SITE=1`、`LBL_LEGACY_MERCHANT=1`、`LBL_LEGACY_NOT_CUSTOMER=1`、`LBL_UNIQUE_OK=1`；末行 `RESULT: PASS` | `LBL_ORG_BASE_OK=1`、`LBL_PRIMARY_OVERRIDE=1`、`LBL_COLLISION_PAIR=2`、`LBL_FALLBACK_OK=1`、`LBL_LEGACY_SITE=1`、`LBL_LEGACY_MERCHANT=1`、`LBL_LEGACY_NOT_CUSTOMER=1`、`LBL_UNIQUE_OK=1` | 关掉消歧 → `LBL_UNIQUE_OK=0`；基名改取 `site_name` → `LBL_ORG_BASE_OK=0`；legacy 走旧分支 → `LBL_LEGACY_NOT_CUSTOMER=0` | dev |
| R2 | `bash scripts/verify-3243.sh r2` | `docs/evidence/3243/R2-order.txt` | exit 0；首行 provenance；定向单测 `-run 'TestWxIdentityOrder3243'` 输出 `ORD_COUNT=5`、`ORD_RANKS_OK=1`、`ORD_CUSTOMER_LAST=1`、`ORD_IDEMPOTENT=1`、`ORD_TIE_USER=1`；末行 `RESULT: PASS` | `ORD_COUNT=5`、`ORD_RANKS_OK=1`、`ORD_CUSTOMER_LAST=1`、`ORD_IDEMPOTENT=1`、`ORD_TIE_USER=1` | 顾客 rank 归 0 → `ORD_CUSTOMER_LAST=0`；只比 label → `ORD_RANKS_OK=0`；去掉 `user_id` 兜底 → `ORD_TIE_USER=0` | dev |
| R3 | `bash scripts/verify-3243.sh r3` | `docs/evidence/3243/R3-badges.txt` | exit 0；首行 provenance；定向单测 `-run 'TestWxIdentityMergeBadges3243'` 输出 `MRG_POINTS=1`、`MRG_BADGE_COUNT=2`、`MRG_ADMIN_IMPLIES=1`、`MRG_CUSTOMER_BADGE=1`；末行 `RESULT: PASS` | `MRG_POINTS=1`、`MRG_BADGE_COUNT=2`、`MRG_ADMIN_IMPLIES=1`、`MRG_CUSTOMER_BADGE=1` | 不合并 → `MRG_POINTS=2`；不丢 `site_member` → `MRG_ADMIN_IMPLIES=0` | dev |
| R4 | `bash scripts/verify-3243.sh r4` | `docs/evidence/3243/R4-payload.txt` | exit 0；首行 provenance；定向单测 `-run 'TestWxAccountsLoginPointsPayload3243'` 输出 `PAY_CONTEXTS=4`、`PAY_RANKS_OK=1`、`PAY_BADGES=1`、`PAY_LABEL_ORG=1`、`PAY_FIELDS_KEPT=1`、`PAY_LEGACY_NOT_CUSTOMER=1`、`PAY_CONTEXT_KEYS_KEPT=1`；末行 `RESULT: PASS` | `PAY_CONTEXTS=4`、`PAY_RANKS_OK=1`、`PAY_BADGES=1`、`PAY_LABEL_ORG=1`、`PAY_FIELDS_KEPT=1`、`PAY_LEGACY_NOT_CUSTOMER=1`、`PAY_CONTEXT_KEYS_KEPT=1` | 删 `site_name` → `PAY_FIELDS_KEPT=0`；label 回退旧组合 → `PAY_LABEL_ORG=0`；legacy 仍写「顾客」→ `PAY_LEGACY_NOT_CUSTOMER=0` | dev |
| R5 | `bash scripts/verify-3243.sh r5` | `docs/evidence/3243/R5-render.txt` | exit 0；首行 provenance；jsdom `render` + `fireEvent` + `screen` DOM 断言（单文件 `vitest run` 3243 与 2849 两个用例）输出 `UI_ITEMS=4`、`UI_CUSTOMER_LAST=1`、`UI_CURRENT_BADGE=1`、`UI_CURRENT_BUTTON=1`、`UI_CURRENT_NOOP=1`、`UI_BADGE_TEXT=1`、`UI_BADGE_FALLBACK=1`、`UI_COMPARATOR_IDEMPOTENT=1`、`UI_REGRESSION=1`；末行 `RESULT: PASS` | `UI_ITEMS=4`、`UI_CUSTOMER_LAST=1`、`UI_CURRENT_BADGE=1`、`UI_CURRENT_BUTTON=1`、`UI_CURRENT_NOOP=1`、`UI_BADGE_TEXT=1`、`UI_BADGE_FALLBACK=1`、`UI_COMPARATOR_IDEMPOTENT=1`、`UI_REGRESSION=1` | 去掉排序 → `UI_CUSTOMER_LAST=0`；去掉当前登录点判定 → `UI_CURRENT_BADGE=0`；当前行仍可点 → `UI_CURRENT_NOOP=0` | dev |
| R6 | `bash scripts/verify-3243.sh r6` | `docs/evidence/3243/R6-eslint.txt` | exit 0；首行 provenance；`npx eslint` 退出码与 `no-undef` 计数 `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILE_COUNT=3`；末行 `RESULT: PASS` | `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILE_COUNT=3` | 漏 import `storage` → `LINT_NO_UNDEF` 非 0；只 lint 2 个文件 → `LINT_FILE_COUNT=2` | dev |
| R7 | `bash scripts/verify-3243.sh r7` | `docs/evidence/3243/R7-build.txt` | exit 0；首行 provenance；`cd backend` 后 `go build ./...` 退出码 `BUILD_EXIT=0`；末行 `RESULT: PASS` | `BUILD_EXIT=0` | 引入类型错误 → `BUILD_EXIT` 非 0 | dev |
| R8 | `bash scripts/verify-3243.sh r8` | `docs/evidence/3243/R8-docs.txt` | exit 0；首行 provenance；文档锚点 `DOC_UI_POINT=1`、`DOC_UI_LABEL=1`、`DOC_UI_ORDER=1`、`DOC_UI_BADGE=1`、`DOC_UI_CURRENT=1`、`DOC_API_LABEL=1`、`DOC_API_RANK=1`、`DOC_API_BADGE=1`、`DOC_API_COLLISION=1`、`DOC_CASE=1`、`DOC_IAM=1`、`DOC_PC=1`；末行 `RESULT: PASS` | `DOC_UI_POINT=1`、`DOC_UI_LABEL=1`、`DOC_UI_ORDER=1`、`DOC_UI_BADGE=1`、`DOC_UI_CURRENT=1`、`DOC_API_LABEL=1`、`DOC_API_RANK=1`、`DOC_API_BADGE=1`、`DOC_API_COLLISION=1`、`DOC_CASE=1`、`DOC_IAM=1`、`DOC_PC=1` | 漏写排序契约 → `DOC_API_RANK=0`；漏改 iam-notes → `DOC_IAM=0`；漏写 PC 跟进 → `DOC_PC=0` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| IAM 登录点派生（每非 `member` 关系一条；primary 覆盖「平台总部」） | beaconiam `internal/auth/login_contexts.go:31-59` | 已读：`Role`/`FunctionalRoles`/`Label` 字段与覆盖逻辑 |
| 关系表无 (user_id, org_id) 唯一约束 | beaconiam `internal/models/user_org_relation.go:10-23` | 已读：只有 `index`；同组织多关系可存在 → D1 必须去重 |
| 透传结构 | `backend/services/iam.go:86-105`（`WxContext` / `WxAccount` / `WxAccountsResult`） | 已读：`type/org_id/org_name/role/functional_roles/label` |
| 端点注册表 | `backend/main.go:190`、`:191` | `bash scripts/api-endpoint-check.sh --check <本计划>` → `OK=2 UNKNOWN=0`（`GET /api/auth/wx-accounts`、`POST /api/auth/wx-login-select`） |
| 移动端页面与纯函数 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/utils/accountSelect.mjs` | 已读：平铺顺序、徽标来源、`login_context` 写入点 |
| 页面 smoke 框架 | `frontend-mobile/vitest.config.js`（include `scripts/page-smoke/**/*.test.jsx`，alias `taro-shim`） | jsdom `render` + DOM 断言可复现 |
| 证据 runner 规范 | `scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/verify-2849.sh` | provenance + `verify_lib_finish` 对账；token 仅 `NAME=<int>` |
| 既有文档口径 | `docs/spec/ui/ui.md:1707-1720`、`docs/spec/api/api.md:324-350`、`docs/cases/account-select.md`（P-05 seq 5）、`docs/topics/iam/iam-notes.md:64-65` | 均已读，翻转点见「实施步骤 6」 |

**差异核对与损坏输入拒绝**

- 不改登录协议：`POST /api/auth/wx-login-select` 请求体（`exchange_token` + `context` + 兼容 `user_id`）、token 签发、`login_context` 写入时机全部保持不变；新增字段纯展示。
- 选择判定仍按 `context`（`org_id` / `customer`），**禁止**改成按 `label` 匹配。
- 消歧与排序必须与输入顺序无关且幂等；实现成「按序覆盖」→ R1 `LBL_UNIQUE_OK` / R2 `ORD_IDEMPOTENT` 判红。
- legacy 员工（`is_customer=false`、`org_id` 空）**不得**再落「顾客」；任何回退都不得产生空 label。
- 若 `/work` 复核发现本仓出现可直接改的 PC 渲染点（与 F12 不符）→ 先回 Architect 扩矩阵，不得自行加改。

**工具预检（light 边界）**

- 本轮只读：`gh issue view`、`git show/log/diff`、`grep`、`sed`、`bash scripts/api-endpoint-check.sh --check`、`plan-lint.sh`。
- `/work` 重命令（`go test` / `go build` / `vitest` / `eslint`）一律经 `scripts/heavy-run.sh`（host 锁）；前端需 Node 22。
- 盲区：证据为 jsdom / 单测 / 编译层，**不覆盖真机像素与 PC 页面**（见 Out of Scope 与 D-E）。

## Decision Lock

口径权威：**target_semantics**（本计划 D1–D6 为目标口径；`docs/spec/ui/ui.md` 现行表述为历史基线，本轮同批改写）。

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D-A 响应级排序契约选型**：取 Issue 候选 (b) —— 服务端下发机器可读 `rank`，前端按 `rank → label → user_id` 稳定排序 | Architect | 候选 (a) 新增顶层平铺数组会改变预取路径（`services/api.js:187-192` 只缓存 `accounts`，`AccountSelect.jsx:80-98` 只消费 `pf.accounts`），需额外改缓存契约；候选 (c) per-account 直接违反「同一账号一致顺序」；故取 (b) | 已锁定。`rank` 缺失（legacy/旧服务端）→ 前端按 `type` 回退 0/1 并保持输入序（不破坏旧响应） |
| **D-B 徽标 owner**：`role_badges`（服务端组合）为唯一展示口径；前端 `identityRoleText` 仅作字段缺失时回退 | Architect | 两端一致性需要可复制的单一文本契约；`site_admin` 隐含 `site_member` 只在服务端实现一次 | 已锁定。PC 侧由 `HiJohns/beaconiam#534` 消费同一契约（Out of Scope） |
| **D-C label 基名收敛**：基名 = IAM 覆盖 label → `org_name` → `site_name` → `merchant_name` → `#org_id`，冲突才升级「商户名 · …」 | Architect + Owner | Issue「条目文本（服务端 label 为唯一口径）」+「PC 与移动端一致」；PC 主文本 = IAM 组织名且 IAM 不改 → 只有基名取 `org_name` 才能两端同文 | 已锁定。若 Owner 改为「两端都固定显示 `商户名 · 网点名`」，需 IAM 侧改主文本（beaconiam#534 扩项），届时本单 D2 回退 |
| **D-D 当前登录点来源**：读本地 `login_context`，不新增接口 | Architect | 记录已在登录成功时落盘（F9）；新增接口属「登录协议/接口改动」（正文排除） | 已锁定 |
| **D-E 截图留档**：PC 页与 weapp 真机截图无法在流水线内产出 | Owner/ops | 需 PC 登录态 + 体验版真机；agent 无该环境 | 收口时经 `scripts/ops-followup.sh` 建 `waitForConfirm` 跟踪单（PC 选择组织页 + weapp 登录点页各 1 张对照图）。未产出前不把「截图留档」当作 PASS 条件，也不伪造截图 |
| **D-F 同组织多关系合并**：同一账户内 `org_id` 相同 → 一条登录点（徽标并集） | Architect | Issue 验收「同一组织多角色恰一条登录点」；底层无唯一约束（F4），不合并就可能出现两条同组织选项 | 已锁定。合并仅影响展示字段；选择仍按 `org_id`，签发路径不变 |
| **D-G 选择器未识别标签** | Architect | `WARN:CHECK_UNKNOWN_TAG status:accepted` / `needMore` / `size:L` 为状态与体量标签，非检查模块 | 已记录；按 baseline 三件套 + 内容模块执行，不视为遗漏 |

## Out of Scope

- **IAM 侧代码改动**：PC 选择组织页（beaconiam `ui/src/pages/SelectOrg.tsx` + `internal/auth/login_contexts.go`）的副标题中文职位、排序分组与徽标渲染，由 `HiJohns/beaconiam#534` 跟踪；本单只在 `docs/spec/ui/ui.md` / `docs/spec/api/api.md` 写清对齐契约。
- 登录协议/接口改动：`POST /api/auth/wx-login-select` 的请求体、OAuth 授权码、token 语义、`login_context` 写入时机一律不动；不新增端点。
- H5 登录点页（占位「请使用网页版登录」，`docs/cases/h5-weapp-differences.md` A23 已登记可接受差异）。
- 组织名/数据迁移（IAM 组织名仍是网点名；不改 `sites.name` 镜像关系）。
- 真机截图与像素级样式（D-E，部署侧回执）。
- 其他登录入口（PC OAuth、H5、用户名密码直登）的 label 口径：本单只覆盖 `/auth/wx-accounts` 返回的登录点列表与其渲染页。
- 维修师身份模型（技师组织、relation 归属）本身：本单只消费现有 `role` / `functional_roles`。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §2.24（:1707-1720） | 写「组织名 + 角色标签」「维修师傅 → 标签『维修师傅』」「服务端组合 `商户名 · 网点名`」；无排序/当前登录点/徽标规则 | 重写为 D1–D6：登录点模型（一组织一条 + 徽标并集）、label 基名与冲突升级、排序 `rank → label → user_id`、`role_badges` 展示序与 `site_admin` 隐含 `site_member`、当前登录点徽标、切换入口条件（#2081 不变）、PC 对齐说明（beaconiam#534） | Issue 要求「统一展示规则」，规格是唯一口径来源；旧文与新模型冲突 |
| `docs/spec/ui/ui.md` §2.6.4a（:1091-1095） | 按钮文案「切换身份」 | 文案与标题改为「切换登录点」，可见条件不变 | Owner 口径为登录点；入口文案需与页面一致 |
| `docs/spec/api/api.md`（`GET /api/auth/wx-accounts`，:324-350） | `label` 说明为「商户名 · 网点名」；无 `rank` / `role_badges` / 合并规则 | 改为 D2 label 规则（含 IAM 覆盖与冲突升级）、新增 `rank`（0 组织 / 1 顾客）与 `role_badges` 字段契约、排序比较器（`rank → label → user_id`）、同账户同 `org_id` 合并规则、legacy label 规则 | 前端按服务端键排序/渲染，契约必须写进 API 规格 |
| `docs/spec/api/api.md`（:1733 注） | 「UI 靠『商户名 · 网点名』区分」 | 改为「同名冲突时由 `contexts[].label` 消歧升级为『商户名 · 网点名』/『商户名 · 基名』」 | 与 D2 冲突消解规则对齐 |
| `docs/cases/account-select.md`（P-05 seq 5） | displays 只有「组织名 + 角色标签」 | 补：登录点集合与顺序（顾客最后）、徽标并集与展示序、当前登录点标识、切换入口文案、截图回执说明 | 用例是回归基线，必须与实现同步 |
| `docs/topics/iam/iam-notes.md`（:64-65） | 「组织上下文显示 `{org_name} + {角色标签}`」「repair_technician→维修师傅」并列身份 | 改为：一个组织关系 = 一个登录点；徽标 = `role ∪ functional_roles`（`site_admin` 隐含 `site_member`）；维修师由 `functional_roles` 承载（#3257/#3258），不是独立身份/独立选项 | 与 #3257/#3258 采纳模型及 Owner 2026-12-12 口径一致 |

### Files（变更文件清单）

- `backend/handlers/wx_identity_display.go`（新增：label 基名/消歧、rank、徽标、合并、排序纯函数）
- `backend/handlers/auth.go`（接线 `WxAccounts`；修 legacy label）
- `backend/handlers/wx_identity_display_3243_test.go`（新增 4 个定向单测）
- `backend/handlers/wx_accounts_context_label_2455_test.go`（语义翻转 + 新增冲突用例）
- `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`（登录点渲染：排序 / 徽标 / 当前登录点 / 文案）
- `frontend-mobile/src/utils/accountSelect.mjs`（比较器 / 扁平化 / 当前登录点纯函数）
- `frontend-mobile/src/pages-weapp/Profile.jsx`（入口文案「切换登录点」）
- `frontend-mobile/scripts/page-smoke/account-select-3243.test.jsx`（新增 jsdom render 断言）
- `scripts/verify-3243.sh`（证据执行器 r1..r8）
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/cases/account-select.md`
- `docs/topics/iam/iam-notes.md`
- `docs/evidence/3243/plan.md`
- `docs/evidence/3243/R1-label.txt`
- `docs/evidence/3243/R2-order.txt`
- `docs/evidence/3243/R3-badges.txt`
- `docs/evidence/3243/R4-payload.txt`
- `docs/evidence/3243/R5-render.txt`
- `docs/evidence/3243/R6-eslint.txt`
- `docs/evidence/3243/R7-build.txt`
- `docs/evidence/3243/R8-docs.txt`
- `docs/evidence/3243/claim-base.json`
- `docs/evidence/3243/evidence.json`
- `docs/evidence/3243/pre-ready-3243.json`

## Dependencies

无

### Workload

- Size: L
- Basis: 2 个后端源文件（1 新增）+ 3 个前端源文件/测试（1 新增）+ 1 个证据执行器 + 4 份规格/用例文档 + 9 份证据产物；含 1 处响应契约语义变更（`GET /api/auth/wx-accounts` 的 `label` / 新增 `rank` / `role_badges` / 合并规则）、1 个既有测试的断言翻转（`wx_accounts_context_label_2455_test.go`）、跨端（服务端 + weapp）。
- Confidence: high

*Model: DeepSeek V4.1 Flash 1017*

