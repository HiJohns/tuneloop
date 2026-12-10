## Accepted Plan (Rev 1)

Issue: #3243 — [P3] 登录页身份选择样式统一（PC 选择组织页 / 移动端身份选择页）
Checks-Index: v1

> 选定检查模块（`scripts/select-checks.sh --tags "status:todo" --files ... --list`）：
> `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`api-path-check.md`、`frontend-diag.md`。
> 选择器输出 `WARN:CHECK_UNKNOWN_TAG status:todo`（Issue 只有状态标签）→ 已按 baseline 三件套 + 两个内容相关模块执行，不视为遗漏。

---

## 现状核查（只读，可复现）

| # | 事实 | 位置 | 结论 |
|---|------|------|------|
| F1 | PC 后台的「选择组织页」不在本仓 | `frontend-pc/src/services/authCallbackFailure.js:53-60`（多组织 → 回 IAM 身份中心选组织）；IAM 侧 `ui/src/pages/SelectOrg.tsx`（beaconiam 仓库） | PC 端渲染由 IAM 负责，本仓改不到 |
| F2 | PC 主文本 = IAM 组织名 | beaconiam `internal/auth/login_contexts.go:31-59`：`Label = org.Name`（`is_primary` → 「平台总部」） | PC 身份主文本 = `org_name` |
| F3 | PC 副标题 = **原始关系角色码** | 同上 `Role: r.Role` + beaconiam `ui/src/pages/SelectOrg.tsx`（渲染 `org.role`） | 与移动端中文职位不一致 |
| F4 | PC 顺序 = IAM 返回序，无 ORDER BY | beaconiam `internal/auth/login_contexts.go:64-70`（`db.Where(user_id, is_active).Find(&rels)`） | 顺序不稳定，无法与移动端对齐 |
| F5 | 移动端身份选择页 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:38-72`（`contextItems` 直接 `forEach`，无排序）、`:216-247`（列表渲染） | 渲染服务端顺序，无分组、无当前身份标识 |
| F6 | 移动端 label 由服务端组合 | `backend/handlers/auth.go:1006-1050`（`wxIdentityLabel2455` / `enrichWxContexts2455`）→ `商户名 · 网点名` | 与 PC（`org_name`）不同源 |
| F7 | 移动端副标题已是中文职位 | `frontend-mobile/src/utils/identity.js:63-68`（`identityRoleText`，`role` ∪ `fn_roles`，#2849） | 只需回归，不需新增 |
| F8 | 切换入口只在小程序「我的」 | `frontend-mobile/src/pages-weapp/Profile.jsx:227-237`、`:441-459`（`login_contexts.length > 1 || isStaff` → 「切换身份」） | 入口已存在，本单只固化为规格 |
| F9 | 当前身份记录已落盘 | 登录成功写 `login_context = {type, context}`（`AccountSelect.jsx:131-135`），登出清理（`Profile.jsx:344-347`） | 页面可直接读取，无需新接口 |
| F10 | H5 无身份选择页 | `frontend-mobile/src/pages/account-select/index.tsx:4-7`（占位「请使用网页版登录」） | 本单「移动端」= weapp；H5 差异已登记 `docs/cases/h5-weapp-differences.md:49`（A23） |
| F11 | 维修师当前与员工并列渲染 | `frontend-mobile/scripts/page-smoke/account-select-2849.test.jsx`（`MERGED_ITEM=0`） | 已满足「不叠加成员工兼技师」，本单补回归断言 |

**结论**：Issue 的 5 个维度中，副标题中文职位（移动端已实现）、维修师并列（已实现）、切换入口（已实现）属规格固化；真正缺失的是 **label 同源**、**确定性排序**、**当前身份标识**。PC 侧副标题与排序属 beaconiam（另立 `HiJohns/beaconiam#534` 跟踪，见 Out of Scope）。

---

## 统一规则（本单唯一口径）

### D1 label 组成（`label` = 唯一展示口径）

1. **基名** = IAM 组织名 `org_name`；缺失 → `site_name` → `merchant_name` → `org_id` 前 8 位。PC 显示 IAM 组织名，因此无冲突时两端主文本完全相同。
2. **冲突消歧**（同一响应内两个以上非顾客上下文基名相同，按顺序升级）：`商户名 · 基名` → `商户名 · 网点名` → 追加 ` · #<org_id 前 6 位>`。保证同一次响应内 label 互不相同（`#2455` 的可辨识保证不回归）。
3. 顾客上下文固定 `顾客`。
4. 响应继续保留 `org_name` / `merchant_name` / `site_name`（排障与二级信息），前端**不得**自拼。

### D2 排序（服务端唯一实现，前端按序渲染）

`rank`：员工 = 0，维修师 = 1，顾客 = 2。

- `type == "customer"` → 2
- `role` ∪ `functional_roles` 归一后含 `site_admin|site_member|merchant_admin|merchant_staff` → 0（JWT 码 `ADMIN/OWNER/STAFF/WORKER` 先归一，沿用 `#2849`）
- 否则含 `repair_technician` → 1
- 其余未知员工上下文 → 0（不得因缺字段落到顾客之后）

组内按 `label` 字节序升序（`sort.SliceStable` + `strings.Compare`，跨语言可复现）；排序必须幂等（同一输入两次结果一致）。

### D3 当前身份标识（移动端）

读取 `login_context`（`{type, context}`），与列表项的 `(type, context|org_id)` 比对：命中行显示「当前身份」徽标，右侧按钮文案变「当前」且不可点击（不重复发起登录）。无 `login_context`（首次登录 / 历史会话）→ 不显示徽标，行为与今天一致。

### D4 切换入口（规格固化，不改触发条件）

小程序「我的 → 切换身份」为唯一入口（`login_contexts.length > 1 || isStaff`，`#2081`）。PC 一次 OAuth 会话只绑定一个组织，无会话内切换语义 → 不做。

### D5 维修师展示（回归固化）

维修师是**独立一条身份**（一个 context 一行），不合并成「员工兼技师」；副标题 = `role` ∪ `fn_roles` → 「维修师傅」；与员工同组时员工在前（D2）。

---

## 实施步骤

1. **后端口径与排序**：新增 `backend/handlers/wx_identity_display.go`，导出（包内）纯函数 `wxIdentityLabelBase`、`disambiguateWxIdentityLabels`、`wxIdentityRank`、`sortWxIdentityContexts`；在 `backend/handlers/auth.go` 的 `WxAccounts` 中接线（每账户 `contexts` 先消歧再排序；legacy 账户级 `label` 同规则），**不删除**既有 `merchant_name`/`site_name`/`org_name` 字段。
2. **移动端身份页**：`frontend-mobile/src/utils/accountSelect.mjs` 新增纯函数 `currentIdentityKey(loginContext)` / `isCurrentIdentity(item, key)`；`AccountSelect.jsx` 按服务端顺序渲染，命中当前身份的行加「当前身份」徽标、按钮改「当前」并禁用。
3. **语义翻转（强制登记）**：`backend/handlers/wx_accounts_context_label_2455_test.go`
   - `LABEL_A`：`cadenza · 卡丹萨乐器` → `海淀店`（基名 = `org_name`，PC 同源；该 fixture 两个 `org_name` 本就不同，无需消歧）
   - `LABEL_B`：`卡丹萨 · 卡丹萨乐器` → `卡丹萨西铁营`
   - `LEGACY_LABEL`：`卡丹萨 · 卡丹萨乐器` → `卡丹萨乐器`（legacy 无 `org_name` → 基名取 `site_name`）
   - 保留并新增断言：`DISTINCT=1` 不变；新增「同 `org_name` 冲突 → 商户前缀」用例（`LABEL_COLLIDE_A/B`），确保 `#2455` 的跨商户同名网点可辨识性不回归。
4. **新增测试**：`backend/handlers/wx_identity_display_3243_test.go`（`TestWxIdentityLabel3243`、`TestWxIdentityOrder3243`、`TestWxAccountsIdentityPayload3243`）；`frontend-mobile/scripts/page-smoke/account-select-3243.test.jsx`（jsdom 真实 `render`）。
5. **证据执行器**：`scripts/verify-3243.sh <r1..r7>`，`source scripts/verify-lib.sh`，每份产物首行 `verify_lib_provenance 3243`、末行 `verify_lib_finish 3243`（对账合同）。重命令经 `scripts/heavy-run.sh`。
6. **规格与用例同步**：`docs/spec/ui/ui.md` §2.24、`docs/spec/api/api.md`（`GET /api/auth/wx-accounts` 小节）、`docs/cases/account-select.md` 同步 D1–D5。

---

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 label 基名与冲突消歧（纯函数） | `backend/handlers/wx_identity_display.go` | `wxIdentityLabelBase` / `disambiguateWxIdentityLabels` | 三组 fixture：唯一基名、同 `org_name` 跨商户冲突、全字段缺失 | 服务端 | 无冲突 = `org_name`；同 `org_name` → `商户名 · 基名`；仍冲突 → `商户名 · 网点名`；缺失逐级回退且非空 | `bash scripts/verify-3243.sh r1` → `docs/evidence/3243/R1-label.txt` |
| R2 排序分组与稳定性 | `backend/handlers/wx_identity_display.go` | `wxIdentityRank` / `sortWxIdentityContexts` | 混合 fixture（员工 ×2、维修师 ×2、顾客 ×1）+ 打乱输入 | 服务端 | rank 序列 `0,0,1,1,2`；顾客恒最后；打乱输入后 label 序列一致（幂等） | `bash scripts/verify-3243.sh r2` → `docs/evidence/3243/R2-order.txt` |
| R3 端点契约（顺序 + label 同源 + 字段保留） | `backend/handlers/auth.go` | `GET /api/auth/wx-accounts` | IAM mock 返回 4 个上下文（员工/员工/维修师/顾客） | 服务端 | `contexts[]` 顺序 = 员工→维修师→顾客；label 基名 = `org_name`；`org_name`/`merchant_name`/`site_name` 仍在 | `bash scripts/verify-3243.sh r3` → `docs/evidence/3243/R3-payload.txt` |
| R4 身份页 render：顺序 + 当前身份徽标 + 维修师并列 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx` | `/pages-weapp/account-select/index`（jsdom `render` + DOM 断言） | `login_context={type:'org',context:'org-2'}` + 4 条上下文 | weapp | 4 行；`org-2` 行出现「当前身份」+ 按钮「当前」；维修师独立一行（`MERGED_ITEM=0`）；渲染顺序 = 服务端顺序 | `bash scripts/verify-3243.sh r4` → `docs/evidence/3243/R4-render.txt` |
| R5 前端 lint（无 no-undef） | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx` / `frontend-mobile/src/utils/accountSelect.mjs` | `npm run lint`（两支文件） | Node 22 | weapp/H5 共享源 | `ESLINT_EXIT=0` 且 `ESLINT_NO_UNDEF=0` | `bash scripts/verify-3243.sh r5` → `docs/evidence/3243/R5-eslint.txt` |
| R6 后端编译冒烟 | `backend/handlers/auth.go` / `backend/handlers/wx_identity_display.go` | `go build ./...`（backend 模块） | 全包编译 | 服务端 | `GO_BUILD_EXIT=0` | `bash scripts/verify-3243.sh r6` → `docs/evidence/3243/R6-build.txt` |
| R7 规格与用例文档口径 | `docs/spec/ui/ui.md` / `docs/spec/api/api.md` / `docs/cases/account-select.md` | 文档断言（label/排序/当前身份/切换入口/PC 跟进） | 静态 | 服务端+weapp+PC 规格 | 三份文档均含 D1–D5 口径 token，且标注 PC 侧由 beaconiam#534 落地 | `bash scripts/verify-3243.sh r7` → `docs/evidence/3243/R7-docs.txt` |

## G0 Golden Acceptance

| 行 | fixture（精确输入） | entry（生产入口） | artifact | assertions | negative |
|----|--------------------|-------------------|----------|------------|----------|
| G0-R1 | 3 组 label 用例：`{merchant:"卡丹萨",site:"卡丹萨乐器",org:"卡丹萨乐器"}`×2 不同 merchant；`{org:"海淀店"}`；全空 `{}` | `wxIdentityLabelBase` + `disambiguateWxIdentityLabels`（`WxAccounts` 实际调用路径） | `docs/evidence/3243/R1-label.txt` | `LABEL_BASE=海淀店`、`LABEL_COLLIDE_A=cadenza · 卡丹萨乐器`、`LABEL_COLLIDE_B=卡丹萨 · 卡丹萨乐器`、`LABEL_FALLBACK=org12345`、`LABEL_UNIQUE=1`、`RESULT: PASS` | 关掉消歧 → `LABEL_UNIQUE=0`（同 label 两条） |
| G0-R2 | 5 条上下文：员工(site-org-1)、员工(site-org-2)、维修师(tech-org-1)、维修师(merchant-org-1)、顾客；再以逆序重放同一集合 | `sortWxIdentityContexts`（`WxAccounts` 实际调用路径） | `docs/evidence/3243/R2-order.txt` | `ORDER_RANKS=0,0,1,1,2`、`CUSTOMER_LAST=1`、`TECH_AFTER_STAFF=1`、`ORDER_IDEMPOTENT=1`、`RESULT: PASS` | rank 表把 technician 归 0 → `TECH_AFTER_STAFF=0`；去掉排序 → `ORDER_RANKS` 非 `0,0,1,1,2` |
| G0-R3 | IAM mock 4 上下文（`org_name` 与 `site_name` 同值；另一条同名 `org_name` 跨商户） | `GET /api/auth/wx-accounts` | `docs/evidence/3243/R3-payload.txt` | `CONTEXT_COUNT=4`、`CONTEXT_RANKS=0,0,1,2`、`LABEL_FROM_ORG_NAME=1`、`FIELDS_KEPT=1`、`RESULT: PASS` | 前端字段被删 → `FIELDS_KEPT=0`；label 回退旧组合 → `LABEL_FROM_ORG_NAME=0` |
| G0-R4 | 4 条 `contexts`（2 员工 + 1 维修师 + 1 顾客）+ `login_context={type:'org',context:'org-2'}` | `/pages-weapp/account-select/index`（`AccountSelect`） | `docs/evidence/3243/R4-render.txt` | `ITEMS=4`、`CURRENT_BADGE=1`、`CURRENT_ROW_LABEL=卡丹萨西铁营`、`CURRENT_BUTTON=当前`、`TECH_ITEM=1`、`MERGED_ITEM=0`、`RESULT: PASS` | 去掉当前身份判定 → `CURRENT_BADGE=0`；把维修师并进员工行 → `MERGED_ITEM=1` |
| G0-R5 | 本单改动的两个前端源文件 | `npm run lint` | `docs/evidence/3243/R5-eslint.txt` | `ESLINT_EXIT=0`、`ESLINT_NO_UNDEF=0`、`ESLINT_FILES=2`、`RESULT: PASS` | 漏 import `storage` → `ESLINT_NO_UNDEF` 非 `0` |
| G0-R6 | backend 模块全包 | `cd backend && go build ./...` | `docs/evidence/3243/R6-build.txt` | `GO_BUILD_EXIT=0`、`RESULT: PASS` | 引入未使用符号/类型错误 → `GO_BUILD_EXIT` 非 `0` |
| G0-R7 | 三份文档 | 文档断言（`grep`） | `docs/evidence/3243/R7-docs.txt` | `DOC_UI_LABEL_RULE=1`、`DOC_UI_ORDER_RULE=1`、`DOC_UI_CURRENT_BADGE=1`、`DOC_API_LABEL_RULE=1`、`DOC_API_ORDER_RULE=1`、`DOC_CASE_UPDATED=1`、`DOC_PC_FOLLOWUP=1`、`RESULT: PASS` | 漏写排序规则 → `DOC_UI_ORDER_RULE=0`；漏写 PC 跟进 → `DOC_PC_FOLLOWUP=0` |

## Artifact Provenance

每份产物的首行由 `verify_lib_provenance 3243` 生成，末行由 `verify_lib_finish 3243` 写入 `RESULT: PASS|FAIL`；`dirty=true` 判失败。

- 首行形态：`# build=1.0.<fix 短码> # commit=<fix 完整 sha> # dirty=false`（tool 生成，不手填）

| artifact | 生产者 |
|----------|--------|
| `docs/evidence/3243/R1-label.txt` | `bash scripts/verify-3243.sh r1` |
| `docs/evidence/3243/R2-order.txt` | `bash scripts/verify-3243.sh r2` |
| `docs/evidence/3243/R3-payload.txt` | `bash scripts/verify-3243.sh r3` |
| `docs/evidence/3243/R4-render.txt` | `bash scripts/verify-3243.sh r4` |
| `docs/evidence/3243/R5-eslint.txt` | `bash scripts/verify-3243.sh r5` |
| `docs/evidence/3243/R6-build.txt` | `bash scripts/verify-3243.sh r6` |
| `docs/evidence/3243/R7-docs.txt` | `bash scripts/verify-3243.sh r7` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3243.sh r1` | `docs/evidence/3243/R1-label.txt` | exit 0；首行 provenance；定向单测（`-run 'TestWxIdentityLabel3243'`） 输出 `LABEL_BASE=海淀店`、`LABEL_COLLIDE_A=cadenza · 卡丹萨乐器`、`LABEL_COLLIDE_B=卡丹萨 · 卡丹萨乐器`、`LABEL_FALLBACK=org12345`、`LABEL_UNIQUE=1`；末行 `RESULT: PASS` | `LABEL_BASE=海淀店`、`LABEL_COLLIDE_A=cadenza · 卡丹萨乐器`、`LABEL_COLLIDE_B=卡丹萨 · 卡丹萨乐器`、`LABEL_FALLBACK=org12345`、`LABEL_UNIQUE=1` | 关掉消歧 → `LABEL_UNIQUE=0`；基名回退成 `site_name` → `LABEL_BASE` 非 `海淀店` | dev |
| R2 | `bash scripts/verify-3243.sh r2` | `docs/evidence/3243/R2-order.txt` | exit 0；首行 provenance；定向单测（`-run 'TestWxIdentityOrder3243'`） 输出 `ORDER_RANKS=0,0,1,1,2`、`CUSTOMER_LAST=1`、`TECH_AFTER_STAFF=1`、`ORDER_IDEMPOTENT=1`；末行 `RESULT: PASS` | `ORDER_RANKS=0,0,1,1,2`、`CUSTOMER_LAST=1`、`TECH_AFTER_STAFF=1`、`ORDER_IDEMPOTENT=1` | technician 归 0 → `TECH_AFTER_STAFF=0`；不排序 → `ORDER_RANKS` 非 `0,0,1,1,2` | dev |
| R3 | `bash scripts/verify-3243.sh r3` | `docs/evidence/3243/R3-payload.txt` | exit 0；首行 provenance；定向单测（`-run 'TestWxAccountsIdentityPayload3243'`） 输出 `CONTEXT_COUNT=4`、`CONTEXT_RANKS=0,0,1,2`、`LABEL_FROM_ORG_NAME=1`、`FIELDS_KEPT=1`；末行 `RESULT: PASS` | `CONTEXT_COUNT=4`、`CONTEXT_RANKS=0,0,1,2`、`LABEL_FROM_ORG_NAME=1`、`FIELDS_KEPT=1` | 删掉 `site_name` 字段 → `FIELDS_KEPT=0`；label 用旧组合 → `LABEL_FROM_ORG_NAME=0` | dev |
| R4 | `bash scripts/verify-3243.sh r4` | `docs/evidence/3243/R4-render.txt` | exit 0；首行 provenance；单文件 `vitest run -t "3243"`（jsdom `render` + DOM 断言）输出 `ITEMS=4`、`CURRENT_BADGE=1`、`CURRENT_ROW_LABEL=卡丹萨西铁营`、`CURRENT_BUTTON=当前`、`TECH_ITEM=1`、`MERGED_ITEM=0`；末行 `RESULT: PASS` | `ITEMS=4`、`CURRENT_BADGE=1`、`CURRENT_ROW_LABEL=卡丹萨西铁营`、`CURRENT_BUTTON=当前`、`TECH_ITEM=1`、`MERGED_ITEM=0` | 去掉当前身份判定 → `CURRENT_BADGE=0`；维修师并进员工行 → `MERGED_ITEM=1` | dev |
| R5 | `bash scripts/verify-3243.sh r5` | `docs/evidence/3243/R5-eslint.txt` | exit 0；首行 provenance；`npx eslint` 退出码与 `no-undef` 计数 `ESLINT_EXIT=0`、`ESLINT_NO_UNDEF=0`、`ESLINT_FILES=2`；末行 `RESULT: PASS` | `ESLINT_EXIT=0`、`ESLINT_NO_UNDEF=0`、`ESLINT_FILES=2` | 漏 import `storage` → `ESLINT_NO_UNDEF` 非 `0`；只 lint 一个文件 → `ESLINT_FILES` 非 `2` | dev |
| R6 | `bash scripts/verify-3243.sh r6` | `docs/evidence/3243/R6-build.txt` | exit 0；首行 provenance；`cd backend` 后 `go build ./...` 退出码 `GO_BUILD_EXIT=0`；末行 `RESULT: PASS` | `GO_BUILD_EXIT=0` | 引入类型错误 → `GO_BUILD_EXIT` 非 `0` | dev |
| R7 | `bash scripts/verify-3243.sh r7` | `docs/evidence/3243/R7-docs.txt` | exit 0；首行 provenance；文档断言 `DOC_UI_LABEL_RULE=1`、`DOC_UI_ORDER_RULE=1`、`DOC_UI_CURRENT_BADGE=1`、`DOC_API_LABEL_RULE=1`、`DOC_API_ORDER_RULE=1`、`DOC_CASE_UPDATED=1`、`DOC_PC_FOLLOWUP=1`；末行 `RESULT: PASS` | `DOC_UI_LABEL_RULE=1`、`DOC_UI_ORDER_RULE=1`、`DOC_UI_CURRENT_BADGE=1`、`DOC_API_LABEL_RULE=1`、`DOC_API_ORDER_RULE=1`、`DOC_CASE_UPDATED=1`、`DOC_PC_FOLLOWUP=1` | 漏写排序规则 → `DOC_UI_ORDER_RULE=0`；漏写 PC 跟进 → `DOC_PC_FOLLOWUP=0` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 移动端 label 组合 | `backend/handlers/auth.go:1006-1050` | `wxIdentityLabel2455` 是唯一 owner；前端不拼 |
| 移动端身份页 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:38-72`、`:216-247` | 顺序 = 服务端序；无当前身份标识 |
| 副标题职位 | `frontend-mobile/src/utils/identity.js:31-68` | `role` ∪ `fn_roles`，中文职位（#2849） |
| 当前身份记录 | `AccountSelect.jsx:131-135` 写、`Profile.jsx:344-347` 清 | 键 `login_context` |
| 切换入口 | `frontend-mobile/src/pages-weapp/Profile.jsx:227-237`、`:441-459` | `login_contexts.length > 1 || isStaff` |
| PC 选择组织页 | beaconiam `internal/auth/login_contexts.go:31-70`、`ui/src/pages/SelectOrg.tsx` | 主文本 `org.Name`、副标题原始角色码、无 ORDER BY |
| 端点注册表 | `backend/main.go:190`、`:191` | `bash scripts/api-endpoint-check.sh --check`：`GET /api/auth/wx-accounts`、`POST /api/auth/wx-login-select` → `OK=2 UNKNOWN=0` |
| 页面 smoke 框架 | `frontend-mobile/vitest.config.js`（include `scripts/page-smoke/**/*.test.jsx`，alias `taro-shim`）、`scripts/page-smoke/account-select-2849.test.jsx` | jsdom 下 `render` + DOM 断言可复现 |
| 证据 runner 规范 | `scripts/verify-lib.sh`、`scripts/verify-2849.sh` | provenance + `verify_lib_finish` 对账 |

**差异核对与损坏输入拒绝**

- 本单不改登录协议：`POST /api/auth/wx-login-select` 的请求体、token 签发、`login_context` 写入时机全部保持不变（D3 只读本地记录）。
- label 语义翻转只影响**展示串**：`org_name`/`merchant_name`/`site_name` 字段与 `context`（org_id）不变，登录选择仍按 org_id 判定（不得改成按 label 匹配）。
- 消歧算法必须**幂等且与输入顺序无关**（同一集合不同顺序 → 同一组 label）；若实现成「按序覆盖」，R1 的 `LABEL_UNIQUE` 用例必须判红。
- 维修师判定必须覆盖「商户级技师 relation `role=repair_technician` 且 `fn_roles` 为空」（#2849 R4）；只读 `functional_roles` → R2 判红。
- 若 `/work` 复核发现 PC 端已有本仓可改的渲染点（与 F1 不符），必须先回 Architect 扩矩阵，不得自行加改。

**工具预检（light 边界）**

- 本轮只读：`gh issue view`、`grep`、`sed`、`git log`、`bash scripts/api-endpoint-check.sh --check`。
- `/work` 重命令（`go test`/`go build`/`vitest`/`eslint`）一律经 `scripts/heavy-run.sh`；前端需 Node 22（`nvm use 22`）；Go 测试库按 `docs/ops/test-db-lifecycle.md`（`POSTGRES_PORT` 默认 15433）。
- 盲区：证据全部是 jsdom/单测/编译层，**不覆盖真机样式像素**（见 Out of Scope 的截图回执）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D-A 收敛方向**：移动端 label 收敛到 IAM 组织名（PC 已显示该口径），冲突时才加商户前缀 | Architect + Owner | Issue 正文「不包含 IAM 侧代码改动」（#3243）→ IAM 主文本不可改；同时必须保住 `#2455` 的跨商户同名网点可辨识 | 已锁定为默认。**若 Owner 选择「两端都显示 `商户名 · 网点名`」，需 IAM 侧改主文本**（beaconiam#534 扩项），届时本单 D1 回退为维持现状、只做排序/当前身份 → 请评论 `needMore` 重新出计划 |
| **D-B 排序分组**：员工(0) → 维修师(1) → 顾客(2)，组内 label 字节序 | Architect | Issue「排序（员工 / 维修师 / 顾客）」明文 | 已锁定；PC 侧同序由 beaconiam#534 落地 |
| **D-C 当前身份来源**：读本地 `login_context`，不新增接口/不改登录 | Architect | 记录已在登录成功时落盘（F9）；新增接口属「登录协议改动」（正文排除） | 已锁定为默认；若要求服务端回传当前上下文，需另立后端字段（正文排除，须 Owner 改范围） |
| **D-D PC 侧副标题/排序**：不在本单 | Architect | 正文排除 IAM 改动；PC 页面在 beaconiam 仓库（F1/F3/F4） | 已锁定；跨仓跟进单 `HiJohns/beaconiam#534`（收口时链接进 Work Summary） |
| **D-E 截图留档**：PC 页与 weapp 真机截图无法在流水线内产出 | Owner/ops | 需浏览器登录态 + 真机/体验版；agent 无生产访问 | 收口时经 `scripts/ops-followup.sh` 建 `waitForConfirm` 跟踪单（PC 选择组织页 + weapp 身份选择页各 1 张对照图）。未产出前不把「截图留档」当作 PASS 条件，也不伪造截图 |

## Out of Scope

- **IAM 侧代码改动**：PC 选择组织页（beaconiam `ui/src/pages/SelectOrg.tsx` + `internal/auth/login_contexts.go`）的副标题中文职位与排序分组，由 `HiJohns/beaconiam#534` 跟踪；本单只在 `docs/spec/ui/ui.md` 写清对齐口径。
- 登录协议/接口改动：`POST /api/auth/wx-login-select`、OAuth 授权码、token 语义、`login_context` 写入时机一律不动。
- H5 身份选择页（占位「请使用网页版登录」，A23 已登记可接受差异）。
- 组织名/数据迁移（IAM 组织名仍是网点名；不改 `sites.name` 镜像关系）。
- 真机截图与像素级样式（D-E，部署侧回执）。
- 维修师身份模型（维修师组织、relation 归属）本身：本单只消费现有 `role`/`functional_roles` 判定，不改数据模型。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §2.24 | 只写「员工上下文 → `{商户名} · {网点名}`」，无排序/当前身份/PC 对齐 | 重写为 D1–D5：label 基名 = IAM 组织名 + 冲突消歧；排序 员工→维修师→顾客；当前身份徽标；切换入口条件（#2081 不变）；PC 对齐说明（beaconiam#534） | Issue 要求「统一展示规则」，规格是唯一口径来源 |
| `docs/spec/api/api.md`（`GET /api/auth/wx-accounts` 小节） | `label` 说明为「商户名 · 网点名」 | 改为「基名 = `org_name`；冲突时升级为 `商户名 · 基名` / `商户名 · 网点名`」，新增排序契约（rank 0/1/2 + 组内 label 升序 + 幂等） | 前端按服务端序渲染，契约必须写进 API 规格 |
| `docs/cases/account-select.md`（P-05 seq 5 与验收段） | 展示规则与验收未含排序/当前身份 | 补：身份排序、当前身份徽标、维修师独立行、label 口径、截图回执说明 | 用例是回归基线，必须与实现同步 |

### Files（变更文件清单）

- `backend/handlers/wx_identity_display.go`（新增：label 基名/消歧/rank/排序纯函数）
- `backend/handlers/auth.go`（接线 `WxAccounts`）
- `backend/handlers/wx_identity_display_3243_test.go`（新增单测 + 端点用例）
- `backend/handlers/wx_accounts_context_label_2455_test.go`（语义翻转 + 冲突用例）
- `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`（当前身份徽标 + 按服务端序渲染）
- `frontend-mobile/src/utils/accountSelect.mjs`（`currentIdentityKey` / `isCurrentIdentity`）
- `frontend-mobile/scripts/page-smoke/account-select-3243.test.jsx`（jsdom render 断言）
- `scripts/verify-3243.sh`（证据执行器 r1..r7）
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/cases/account-select.md`
- `docs/evidence/3243/plan.md`
- `docs/evidence/3243/R1-label.txt`
- `docs/evidence/3243/R2-order.txt`
- `docs/evidence/3243/R3-payload.txt`
- `docs/evidence/3243/R4-render.txt`
- `docs/evidence/3243/R5-eslint.txt`
- `docs/evidence/3243/R6-build.txt`
- `docs/evidence/3243/R7-docs.txt`
- `docs/evidence/3243/evidence.json`
- `docs/evidence/3243/pre-ready-3243.json`

### Workload

- Size: L
- Basis: 2 个后端源文件 + 3 个前端源文件/测试 + 1 个证据执行器 + 3 份规格文档 + 8 份证据产物；含 1 处响应契约（`GET /api/auth/wx-accounts` 的 `label`/排序）语义变更与 1 个既有测试的断言翻转；跨端（服务端 + weapp）。
- Confidence: high

*Model: deepseek-flash*

