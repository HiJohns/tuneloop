## Accepted Plan (Rev 3)

Issue: #3243 — [P3] 登录点选择样式统一（PC 选择组织页 / 移动端登录点选择页）
Checks-Index: v1

> 选定检查模块（`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,needMore,size:L" --files "<本单 Files>" --list`）：
> `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`api-path-check.md`、`contract-check.md`。
> 选择器同时输出 `WARN:CHECK_UNKNOWN_TAG status:accepted` / `needMore` / `size:L`（状态与体量标签，非检查模块）与
> `WARN:CHECK_CAP dropped=frontend-diag.md,...`（可选模块被丢弃）→ 记录于 Decision Lock D-G，不视为遗漏。
> 与 Rev 2 的差异：Rev 2 的 `checks_applied` 含 `frontend-diag`，Rev 3 以本行清单为准（P21 按本轮 evidence.json 校验）。

---

## 修订说明（Rev 2 → Rev 3）

输入：Round 3 审计（2026-12-13T05:47Z，REJECT）+ Investigation Packet（2026-12-13T06:24Z，`root_cause: plan_gap`，`recommendation: 选项 1`）。
本 Rev 3 **采纳 Packet 选项 1**（保持绝对唯一承诺 + 实现侧第 4 级区分 + 文案纳入本单），并同时回答 Packet 的 `open_questions`：(a) PC 合并提示同批纳入 Files（D-I）；(b) `rank: null` 同批修正（D3 + R5）。

Rev 2 实现已落地（fix `97aa571b`）+ Round 3 审计 REJECT。Rev 3 只做 **三处收口 + 一处观察项**，不推翻 D1/D3/D4：

| 来源 | Rev 2 现状 | Rev 3（本计划） |
|------|-----------|-----------------|
| Round 3 Bug 1（High，Round 2 Bug 4 未闭环） | D2 只到第 3 级 `基名 · #<org_id:6>`；跨账户同 `org_id` 在「同 openid 多 user」兼容期产出**两条完全相同的 label**，而计划/三份规格写了绝对唯一 | **选型 (a)**：D2 升到**第 4 级** `基名 · #<user_id 前 4 位>`，并追加**确定性兜底**（仍重名时按 `(user_id, account)` 稳定序追加 ` · #<序数>`）→ 绝对唯一有实现保证；R1 增「两账户各一条同一 `org_id`」fixture（沿用 R1 行，不新增行） |
| Round 3 Bug 2（Medium） | 本单把 `Profile.jsx` 入口名改成「切换登录点」，但 `Bind.jsx:198` 合并成功页仍让用户去找「切换身份」；`### Files` 不含该文件 → P6 scope guard 使 `/work` 无法在本轮修 | 把 `frontend-mobile/src/pages-weapp/bind/Bind.jsx`（1 行文案）+ 6 份在用文档纳入 Files；并按 Round 3 `open_questions (a)` **同批纳入** PC 合并提示 `frontend-pc/src/components/WechatBinding.jsx:65`（同一入口名，1 行），避免 PC 提示继续指向已废弃文案 |
| Round 3 Bug 3（Low） | D2 末级回退实现返回裸短码 `org12345`，三份规格写 `#<org_id 前 8 位>` | **定稿为规格口径**：实现补 `#` 前缀（`#org12345`），用例断言按 `"#" + org_id[:8]` 计算（不写字面量），R8 增 `DOC_FALLBACK` 锚点把「文档口径 ↔ 实现」绑在一行 |
| Round 3 观察项 1 | `Number(item.rank)` 对 `rank: null` 得 `0` → 顾客被判成组织档 | 改为 `item.rank == null` 判空后再 `Number.isFinite`；R5 增纯函数断言 `UI_RANK_NULL_FALLBACK=1` |
| Round 3 观察项 2 | R5 只覆盖单账户 4 条 | R5 **新增一个用例**（不改主 fixture 的 `UI_ITEMS=4`）：两账户平铺 + 乱序 → `UI_CROSS_ACCOUNT_ORDER=1` |

Rev 2 沿用不变：D1（一组织一条登录点）、D3（`rank` 0/1 + 三级全序）、D4（`role_badges`）、D5（当前登录点）、D6（切换入口条件 #2081）。

---

## 现状核查（只读，可复现）

| # | 事实 | 位置（`origin/issue-3243`，Rev 2 实现） | 结论 |
|---|------|------------------------------------------|------|
| F1 | 移动端登录点页把**全部账户的 contexts 平铺**成一个列表 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`（`buildLoginPoints(accounts)` + `sortLoginPoints`） | 平铺 + 全局序已实现（R5 主 fixture 为单账户） |
| F2 | 合并键**含 Account** → 跨账户同 `org_id` 不合并（有意：不同用户） | `backend/handlers/wx_identity_display.go`（`mergeSameOrgWxIdentityPoints` 的 `mergeKey{Account, OrgID}`） | 与 D1 一致，不改 |
| F3 | 消歧**只有 3 级**，第 3 级 = `基名 · #<org_id:6>`；同 org 的两条得同一串，循环结束即放弃 | 同文件（`disambiguateWxIdentityLabels` 的 `for level := 1; level <= 3`；`wxIdentityCandidate` case 3） | **Bug 1 根因**，Rev 3 升到 4 级 + 兜底 |
| F4 | 末级基名返回**裸短码**（无 `#`） | 同文件（`wxIdentityLabelBase` 的 `return short`） | **Bug 3**：规格口径为 `#<org_id 前 8 位>` |
| F5 | 本仓已有既有断言「合并成功页含『切换身份』」 | `frontend-mobile/scripts/page-smoke/bind-needs-merge.test.jsx`（`expect(...).toContain('切换身份')`） | **必须翻转**（见「语义翻转登记」） |
| F6 | PC 合并提示仍写「重新登录并切换身份」 | `frontend-pc/src/components/WechatBinding.jsx:65` | 同一入口名，同批改「切换登录点」 |
| F7 | `rank` 判档用 `Number(item.rank)` | `frontend-mobile/src/utils/accountSelect.mjs`（`loginPointRank`） | `Number(null) === 0` → 顾客误判组织档 |
| F8 | 排序比较器 = `rank → label → user_id`（三级全序） | 同文件（`compareLoginPoints`）；服务端 `compareWxIdentityPoints` | 与 D3 同源，不改 |
| F9 | 徽标 = 服务端 `role_badges`，缺失回退 `identityRoleText` | `AccountSelect.jsx`；`frontend-mobile/src/utils/identity.js` | 不改 |
| F10 | 当前登录点 = 本地 `login_context` 比对（`org:<org_id>` / `customer:customer`） | `accountSelect.mjs`（`currentLoginPointKey` / `isCurrentLoginPoint`）；页内点击 no-op | 不改 |
| F11 | IAM 每非 `member` 关系派生一条上下文、主文本 `org.Name`（primary 覆盖「平台总部」） | beaconiam `internal/auth/login_contexts.go`（只读引用） | 跨仓，本单不改 |
| F12 | PC 选择组织页由 IAM 渲染 | beaconiam `ui/src/pages/SelectOrg.tsx`；跟进单 `HiJohns/beaconiam#534` 仍 OPEN | Out of Scope |
| F13 | 用例文档仍在写「切换身份」 | `docs/cases/cases.md:1332,1366`、`navigation.md:37,72`、`organization.md:365`、`profile.md:142,145`、`h5-weapp-differences.md:49` | Rev 3 纳入 Files |
| F14 | 规格/主题文档仍在写「切换身份」 | `docs/spec/ui/ui.md:892,906,908`（`:1765` 为「原名…已废弃」历史说明，保留）、`docs/spec/api/api.md:633`、`docs/topics/iam/iam-notes.md:48`、`docs/topics/wechat/wechat-login.md:52,229`、`docs/delete_user.md:168`、`docs/ops/account-lifecycle.md:96` | Rev 3 纳入 Files（`:1765` 保留） |
| F15 | 既有证据基线与 fixture | `docs/evidence/3243/R1-label.txt` 的冲突对用**不同** `org_id`；`R4` 两条 org 也不同 | 对「同 org 跨账户」不敏感 → R1 补 fixture |
| F16 | `docs/ops/i18n-inventory.{csv,md}` 为脚本从**未入库**的工作副本重建的生成物 | `scripts/i18n-inventory-build.mjs`（`--notes` 首次从工作副本导入）；`i18n-inventory-verify.mjs` 不被任何 gate 调用 | 重建会丢人工列 → Out of Scope（见 D-I） |

---

## 统一规则（本单唯一口径）

### D1 登录点模型（一组织 = 一个登录点）

- 一个登录点 = 一个组织上下文（IAM `org_id`）或「顾客」。
- **同一账户内 `org_id` 相同的多条上下文合并为一条**（`role_badges` 取并集），打 `log.Printf("[wxAuth] #3243 merged same-org contexts …")`。
- **禁止**按角色拆出多个选项；`role` / `functional_roles` 只作为徽标输入。
- 选择仍按 `context`（=`org_id` / `customer`）→ `POST /api/auth/wx-login-select`，签发路径不变。

### D2 label（服务端唯一展示口径；Rev 3 修订第 4 级与末级格式）

基名按序回退：IAM 覆盖 label（`ct.label` 非空且 ≠ `org_name`）→ `org_name` → `site_name` → `merchant_name` → **`#<org_id 前 8 位>`**（含 `#`，与规格逐字一致；org_id 为空时返回空串由调用方兜底，不伪造）。

冲突消解（**同一响应内**全部非顾客登录点参与，冲突组整体升级，与输入顺序无关、幂等）：

1. `商户名 · 基名`
2. `商户名 · 网点名`
3. `基名 · #<org_id 前 6 位>`
4. **`基名 · #<user_id 前 4 位>`**（跨账户同一 `org_id`：两个不同用户的同一组织靠 user_id 前缀区分）
5. **兜底（保证绝对唯一）**：4 级后仍重名 → 按 `(user_id, account)` 升序，从第 2 条起追加 ` · #<序数>`（序数从 2 起），并打 `log.Printf("[wxAuth] #3243 label ordinal fallback key=%s ordinal=%d")`。

- 不变量：**同一响应内非顾客登录点 label 严格互不相同**（第 5 级保证，不依赖 fixture 巧合）。
- 顾客：`type=customer` → IAM label（缺失则「顾客」），不参与消歧。
- legacy 账户（无 `contexts`）：`is_customer=true` → 「顾客」；否则基名 = `site_name` → `merchant_name` → `name` → `nickname` → 「员工登录点」，**永不为「顾客」**。
- 前端**不得自拼** label（禁止 `sites.name` / `商户名 + ' · ' + 网点名`）。

### D3 排序（机器可读键 + 共享比较器）

服务端下发 `rank`（组织 0 / 顾客 1）；规范序 = `rank` 升序 → `label` 码点序 → `user_id` 升序（三级全序、幂等）。

- 服务端在每个账户内按该比较器排 `contexts[]`；`accounts[]` 元素顺序沿用 IAM 返回序。
- 跨账户全局序由共享比较器产出：`frontend-mobile/src/utils/accountSelect.mjs` 的 `compareLoginPoints` / `sortLoginPoints`；页面只按它渲染。
- `rank` 缺失语义（Rev 3 收紧）：仅 **`item.rank == null`（`null`/`undefined`）** 才按 `type` 回退（组织 0 / 顾客 1）；非空值走 `Number(...)` + `Number.isFinite`，非法值同样按 `type` 回退。禁止 `Number(null) → 0` 把顾客判成组织档。

### D4 角色徽标（`role_badges`）

- 服务端组合：`codes = normalize(role) ∪ normalize(functional_roles[])`（`ADMIN→site_admin`、`OWNER→merchant_admin`、`STAFF/WORKER→site_member`、`repair_technician` 原样）。
- `site_admin` 隐含 `site_member`（丢弃 `site_member`），其余以 ` · ` 连接；展示序固定：网点管理员 → 员工 → 维修师傅 → 商户管理员 → 商户员工；未知 code 丢弃；组织登录点无已知 code → 员工；顾客 → 顾客。
- 前端只渲染 `role_badges.join(' · ')`；字段缺失（旧服务端 / legacy）回退 `identityRoleText`。

### D5 当前登录点标识（weapp）

读 `login_context`（`{type, context}`）与登录点比对（`org:<org_id>` / `customer:customer`）：命中行显示「当前登录点」徽标 + 右侧按钮「当前」且点击**不发起登录**；无记录 → 不显示。

### D6 切换入口与入口名（唯一文案）

- 小程序「我的 → **切换登录点**」为唯一入口，触发条件沿用 #2081（`login_contexts.length > 1 || isStaff`）；PC 一次 OAuth 会话只绑定一个组织，无会话内切换语义。
- **入口名全仓统一为「切换登录点」**，本单同批覆盖四处用户可见落点：`Profile.jsx`（已改）、`bind/Bind.jsx` 合并成功页、`frontend-pc/src/components/WechatBinding.jsx` 合并提示、6 份在用文档（F13/F14）。
- 唯一保留「切换身份」的地方：`docs/spec/ui/ui.md` §2.24 的「按钮原名『切换账户』/『切换身份』已废弃」历史说明。

---

## 实施步骤

1. **后端 D2 收口**（`backend/handlers/wx_identity_display.go`）：
   - `wxIdentityLabelBase` 末级改为 `"#" + wxIdentityShortOrgID(orgID, 8)`；
   - `wxIdentityCandidate` 增 `case 4`：`基名 · #<user_id 前 4 位>`（`e.UserID != "" && base != ""`）；
   - `disambiguateWxIdentityLabels` 循环上限 `3 → 4`；
   - 新增 `ensureUniqueWxIdentityLabels(entries)`：4 级后仍重名的组按 `(user_id, account)` 升序追加 ` · #<序数>`（从 2 起）并打兜底日志；由 `finalizeWxIdentityResponse` 在消歧后调用。**不新增响应顶层键、不改 `wx-login-select`**。
2. **后端用例**（`backend/handlers/wx_identity_display_3243_test.go`）：
   - `TestWxIdentityLabel3243`：末级断言改为 `"#"+orgID[:8]`（按 fixture 计算，不写字面量）；新增「两账户各一条同一 `org_id`、user_id 前缀不同」与「同前缀 user_id → 走兜底序数」两组 fixture，断言非顾客 label 数 == 去重后数量；
   - 其余用例（`Order` / `MergeBadges` / `LoginPointsPayload`）保持。
3. **前端判档收紧**（`frontend-mobile/src/utils/accountSelect.mjs`）：`loginPointRank` 改 `item.rank == null` 判空（D3）。
4. **合并成功页文案**（`frontend-mobile/src/pages-weapp/bind/Bind.jsx`）：`:198`「在「我的」页点击「切换身份」」→「切换登录点」；`:132` 注释同步。
5. **PC 合并提示文案**（`frontend-pc/src/components/WechatBinding.jsx:65`）：「请员工在小程序重新登录并切换身份」→「切换登录点」。
6. **页面注释同步**（`AccountSelect.jsx`、`Profile.jsx`）：仅注释里的「切换身份」→「切换登录点」，逻辑分支不动。
7. **前端用例**：
   - `account-select-3243.test.jsx` 新增两个用例：① 两账户平铺乱序 → 全局规范序（`UI_CROSS_ACCOUNT_ORDER`）；② `loginPointRank({rank:null,type:'customer'})===1` 与 `{rank:null,type:'org'}===0`（`UI_RANK_NULL_FALLBACK`）；既有 3 个用例保持不变；
   - `bind-needs-merge.test.jsx`：**翻转** `toContain('切换身份')` → 断言含「切换登录点」且不含「切换身份」（`UI_BIND_COPY`）。
8. **文档同批同步**（Core Update）：`docs/spec/ui/ui.md`（D2 第 4 级 + 末级 `#` + 入口名 3 处）、`docs/spec/api/api.md`（D2 第 4 级/兜底/末级格式 + `:633` 入口名）、`docs/cases/account-select.md`（唯一性第 4 级 + 入口名）、`docs/cases/{cases,navigation,organization,profile,h5-weapp-differences}.md`（入口名）、`docs/topics/iam/iam-notes.md`（技师由 fn 承载 + 入口名 + 第 4 级）、`docs/topics/wechat/wechat-login.md`、`docs/delete_user.md`、`docs/ops/account-lifecycle.md`（入口名）。
9. **证据执行器**（`scripts/verify-3243.sh`）：R1 增 `LBL_SAME_ORG_UNIQUE` 断言；R5 的 vitest 增至 3 个用例文件（`account-select-3243` / `account-select-2849` / `bind-needs-merge`）并增 `UI_BIND_COPY` / `UI_RANK_NULL_FALLBACK` / `UI_CROSS_ACCOUNT_ORDER`；R6 文件数 3 → 4（增 `src/pages-weapp/bind/Bind.jsx`）；R8 增 `DOC_FALLBACK` / `DOC_SAME_ORG` / `DOC_ENTRY_CASES` / `DOC_ENTRY_SPEC` / `DOC_ENTRY_PC`。命令仍走 `scripts/heavy-run.sh`（host 锁）、Node 22。
10. **计划与证据同批**：`docs/evidence/3243/plan.md` 与本计划评论逐字一致；8 份 artifact + `evidence.json`（`build` 含新短码、`dirty=false`、`plan_sha256` 同步）+ `pre-ready-3243.json` 重跑。

---

## 语义翻转登记（强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| `frontend-mobile/scripts/page-smoke/bind-needs-merge.test.jsx`（`toContain('切换身份')`） | 合并成功页含「切换身份」 | 含「切换登录点」且**不含**「切换身份」 | #2992 断言的旧入口名已被本单 D6 废弃；保留旧断言等于把缺陷固化 |
| `backend/handlers/wx_identity_display_3243_test.go`（末级回退断言） | `org12345`（裸短码） | `#org12345`（= `"#" + orgID[:8]`） | D2 定稿与三份规格逐字一致（Bug 3） |
| `frontend-mobile/src/utils/accountSelect.mjs`（`loginPointRank`） | `Number(rank)`：`null → 0`（顾客当组织档） | `rank == null` → 按 `type` 回退 | 观察项 1；D3 语义收紧 |
| `backend/handlers/wx_accounts_context_label_2455_test.go`（Rev 1→Rev 2 已翻转） | 旧「商户名 · 网点名」固定组合 | 基名 = `org_name`（海淀店 / 卡丹萨西铁营 / 卡丹萨乐器） | 保持 Rev 2 口径，本轮**不再翻**，仅复核 |

---

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 label 基名 / IAM 覆盖 / 冲突升级 / **第 4 级 + 兜底唯一** / 末级 `#` 格式 / legacy 修复 | `backend/handlers/wx_identity_display.go` | `wxIdentityLabelBase` + `disambiguateWxIdentityLabels` + `ensureUniqueWxIdentityLabels`（`WxAccounts` 实际调用路径） | 唯一基名 + IAM 覆盖；同 `org_name` 跨商户冲突；全字段缺失；legacy 员工（有/无 `org_id`）；**两账户各一条同一 `org_id`**（user_id 前缀不同 / 相同两种） | 服务端 | 基名 = `org_name`；IAM 覆盖优先；冲突整体升级；末级 = `#<org_id 前 8 位>`；两账户同 org → label 不同（前缀不同走第 4 级，前缀相同走兜底序数）；非顾客 label 严格互不相同 | `bash scripts/verify-3243.sh r1` → `docs/evidence/3243/R1-label.txt` |
| R2 排序契约（rank 0/1 + 三级全序 + 幂等） | `backend/handlers/wx_identity_display.go` | `wxIdentityRank` + `compareWxIdentityPoints` | 5 条混合登录点打乱后重放 | 服务端 | rank 序列 `0,0,0,1,1`；顾客恒最后；逐对严格递增；逆序重放一致；同名顾客按 `user_id` 稳定 | `bash scripts/verify-3243.sh r2` → `docs/evidence/3243/R2-order.txt` |
| R3 同组织多角色 = 一个登录点 + 徽标并集 | `backend/handlers/wx_identity_display.go` | `finalizeWxIdentityResponse` + `wxIdentityRoleBadges` | 同账户 2 条同 `org_id`（`ADMIN` / `STAFF`+`repair_technician`）+ 1 顾客 | 服务端 | 合并为 1 条；徽标 `网点管理员 · 维修师傅`（`site_admin` 隐含 `site_member`）；顾客徽标「顾客」 | `bash scripts/verify-3243.sh r3` → `docs/evidence/3243/R3-badges.txt` |
| R4 端点契约（rank / 徽标 / label 同源 / 字段保留 / legacy） | `backend/handlers/auth.go` | `GET /api/auth/wx-accounts` | IAM mock：A=3 contexts、B=1 组织、C=legacy 员工 | 服务端 | 每账户 `contexts[]` 按 rank+label+user_id 排好；每条含 `rank` / `role_badges`；`label` 基名 = `org_name`；既有键全部保留；legacy 非「顾客」且 rank=0 | `bash scripts/verify-3243.sh r4` → `docs/evidence/3243/R4-payload.txt` |
| R5 登录点页 render：排序 / 徽标 / 当前登录点 / 不重入 / **跨账户平铺序** / **rank 判空** / **合并成功页文案** / #2849 与 #2992 回归 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/pages-weapp/bind/Bind.jsx` | `/pages-weapp/account-select/index`、`/pages-weapp/bind/index`（jsdom `render` + `fireEvent` + `screen` DOM 断言） | 主 fixture：4 条登录点（顾客置首）+ `login_context={type:'org',context:'org-C'}`；新增：两账户平铺乱序；`rank:null` 顾客/组织；合并成功态（stub `wechat-bind/merge`） | weapp | 渲染顺序 = 规范序（顾客最后）；徽标渲染 `role_badges`、缺失回退；当前行有徽标 + 按钮「当前」且点击不发请求；跨账户平铺仍按全局规范序；`rank:null` 顾客判 1；合并成功页含「切换登录点」且不含「切换身份」；`#2849` / `#2992` 用例保持绿 | `bash scripts/verify-3243.sh r5` → `docs/evidence/3243/R5-render.txt` |
| R6 前端 lint（no-undef=0） | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/utils/accountSelect.mjs`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/pages-weapp/bind/Bind.jsx` | `npx eslint`（4 个改动文件） | Node 22 | weapp/H5 共享源 | 退出码 0 且 `no-undef` 计数 0；覆盖文件数 = 4 | `bash scripts/verify-3243.sh r6` → `docs/evidence/3243/R6-eslint.txt` |
| R7 后端编译冒烟 | `backend/handlers/auth.go`、`backend/handlers/wx_identity_display.go` | `cd backend && go build ./...` | 全包编译 | 服务端 | 退出码 0 | `bash scripts/verify-3243.sh r7` → `docs/evidence/3243/R7-build.txt` |
| R8 规格 / 用例文档 + 入口文案口径（静态锚点） | `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/account-select.md`、`docs/topics/iam/iam-notes.md` | 文档与文案锚点断言（grep） | 静态 | 服务端 + weapp + PC 规格 | 四份主文档含 D1–D6 口径；`#<org_id 前 8 位>` 与「`user_id` 前 4 位」在 ui.md / api.md 同文；6 份用例文档无「切换身份」残留；规格类文档仅 ui.md 的「已废弃」历史行保留旧名；PC 合并提示已改「切换登录点」 | `bash scripts/verify-3243.sh r8` → `docs/evidence/3243/R8-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R5 | render | jsdom `render` + `fireEvent` + `screen` DOM 断言（页面级入口，含合并成功态） |
| R8 | static | 文档 + 文案锚点（grep 命中/计数），非 UI 渲染证据；R5 已覆盖页面渲染 |

---

## G0 Golden Acceptance

| 行 | fixture（精确输入） | entry（生产入口） | artifact | assertions | negative |
|----|--------------------|-------------------|----------|------------|----------|
| R1 | `{org_name:"海淀店", site:"卡丹萨乐器", merchant:"cadenza"}`；`{org_name:"平台总部组织", label:"平台总部"}`；两条 `org_name="卡丹萨乐器"` 分属 `cadenza`/`卡丹萨`；`{org_id:"org12345-aaaa"}` 全缺；legacy 员工 A（`org_id`=西铁营）/ B（`org_id` 空）；**account0/user`user-aaaa1111` 与 account1/user`user-bbbb2222` 同 `org_id="org-shared"`**；**account2/user`user-c1` 与 account3/user`user-c2` 同 `org_id="org-shared2"`（前 4 位不同）** | `finalizeWxIdentityResponse` → `wxIdentityLabelBase` + `disambiguateWxIdentityLabels` + `ensureUniqueWxIdentityLabels` | `docs/evidence/3243/R1-label.txt` | `LBL_ORG_BASE_OK=1`、`LBL_PRIMARY_OVERRIDE=1`、`LBL_COLLISION_PAIR=2`、`LBL_FALLBACK_OK=1`、`LBL_LEGACY_SITE=1`、`LBL_LEGACY_MERCHANT=1`、`LBL_LEGACY_NOT_CUSTOMER=1`、`LBL_UNIQUE_OK=1`、`LBL_SAME_ORG_UNIQUE=1`、`RESULT: PASS` | 去掉第 4 级 → `LBL_SAME_ORG_UNIQUE=0`；末级改回裸短码 → `LBL_FALLBACK_OK=0`；关掉消歧 → `LBL_UNIQUE_OK=0` |
| R2 | 5 条登录点：组织 A/B/C + 顾客 u1/u2，输入序 `[customer-u2, orgB, customer-u1, orgA, orgC]`；逆序重放 | `wxIdentityRank` + `compareWxIdentityPoints` + `sortWxIdentityContexts` | `docs/evidence/3243/R2-order.txt` | `ORD_COUNT=5`、`ORD_RANKS_OK=1`、`ORD_CUSTOMER_LAST=1`、`ORD_IDEMPOTENT=1`、`ORD_TIE_USER=1`、`RESULT: PASS` | 顾客 rank 归 0 → `ORD_CUSTOMER_LAST=0`；去掉 `user_id` 兜底 → `ORD_TIE_USER=0` |
| R3 | 账户 A：ctx1 `{org_id:X, role:ADMIN}`、ctx2 `{org_id:X, role:STAFF, functional_roles:[repair_technician]}`、ctx3 `{type:customer}` | `finalizeWxIdentityResponse` + `wxIdentityRoleBadges` | `docs/evidence/3243/R3-badges.txt` | `MRG_POINTS=1`、`MRG_BADGE_COUNT=2`、`MRG_ADMIN_IMPLIES=1`、`MRG_CUSTOMER_BADGE=1`、`RESULT: PASS` | 不合并 → `MRG_POINTS=2`；不丢 `site_member` → `MRG_ADMIN_IMPLIES=0` |
| R4 | IAM mock：A=3 contexts（2 组织 + 顾客）、B=1 组织、C=legacy 员工；本地 sites/merchants 齐备 | `GET /api/auth/wx-accounts` | `docs/evidence/3243/R4-payload.txt` | `PAY_CONTEXTS=4`、`PAY_RANKS_OK=1`、`PAY_BADGES=1`、`PAY_LABEL_ORG=1`、`PAY_FIELDS_KEPT=1`、`PAY_LEGACY_NOT_CUSTOMER=1`、`PAY_CONTEXT_KEYS_KEPT=1`、`RESULT: PASS` | 删 `site_name` → `PAY_FIELDS_KEPT=0`；legacy 仍写「顾客」→ `PAY_LEGACY_NOT_CUSTOMER=0` |
| R5 | ① 主 fixture 4 条登录点 + `login_context={type:'org',context:'org-C'}`；② 两账户平铺乱序（账户块序与规范序相反）；③ `loginPointRank({rank:null,type:'customer'})`；④ 合并成功态（`/wechat-bind/merge` stub） | `/pages-weapp/account-select/index`、`/pages-weapp/bind/index` | `docs/evidence/3243/R5-render.txt` | `UI_ITEMS=4`、`UI_CUSTOMER_LAST=1`、`UI_CURRENT_BADGE=1`、`UI_CURRENT_BUTTON=1`、`UI_CURRENT_NOOP=1`、`UI_BADGE_TEXT=1`、`UI_BADGE_FALLBACK=1`、`UI_COMPARATOR_IDEMPOTENT=1`、`UI_REGRESSION=1`、`UI_CROSS_ACCOUNT_ORDER=1`、`UI_RANK_NULL_FALLBACK=1`、`UI_BIND_COPY=1`、`RESULT: PASS` | 去掉排序 → `UI_CUSTOMER_LAST=0`；去掉当前判定 → `UI_CURRENT_BADGE=0`；`Number(rank)` → `UI_RANK_NULL_FALLBACK=0`；页面按账户块渲染 → `UI_CROSS_ACCOUNT_ORDER=0`；`Bind.jsx` 保留旧文案 → `UI_BIND_COPY=0` |
| R6 | 本单 4 个前端源文件 | `npx eslint` | `docs/evidence/3243/R6-eslint.txt` | `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILE_COUNT=4`、`RESULT: PASS` | 漏 import `storage` → `LINT_NO_UNDEF` 非 0；只 lint 3 个文件 → `LINT_FILE_COUNT=3` |
| R7 | `backend` 模块全包 | `cd backend && go build ./...` | `docs/evidence/3243/R7-build.txt` | `BUILD_EXIT=0`、`RESULT: PASS` | 引入未使用符号 → `BUILD_EXIT` 非 0 |
| R8 | 4 份主文档 + 6 份用例文档 + PC 提示源文件 | 文档/文案锚点（grep） | `docs/evidence/3243/R8-docs.txt` | `DOC_UI_POINT=1`、`DOC_UI_LABEL=1`、`DOC_UI_ORDER=1`、`DOC_UI_BADGE=1`、`DOC_UI_CURRENT=1`、`DOC_API_LABEL=1`、`DOC_API_RANK=1`、`DOC_API_BADGE=1`、`DOC_API_COLLISION=1`、`DOC_CASE=1`、`DOC_IAM=1`、`DOC_PC=1`、`DOC_FALLBACK=1`、`DOC_SAME_ORG=1`、`DOC_ENTRY_CASES=1`、`DOC_ENTRY_SPEC=1`、`DOC_ENTRY_PC=1`、`RESULT: PASS` | 漏写第 4 级 → `DOC_SAME_ORG=0`；末级写回裸短码 → `DOC_FALLBACK=0`；用例文档残留「切换身份」→ `DOC_ENTRY_CASES=0`；PC 提示未改 → `DOC_ENTRY_PC=0` |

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
| R1 | `bash scripts/verify-3243.sh r1` | `docs/evidence/3243/R1-label.txt` | exit 0；首行 provenance；定向单测 `-run 'TestWxIdentityLabel3243'` 输出 `LBL_ORG_BASE_OK=1`、`LBL_PRIMARY_OVERRIDE=1`、`LBL_COLLISION_PAIR=2`、`LBL_FALLBACK_OK=1`、`LBL_LEGACY_SITE=1`、`LBL_LEGACY_MERCHANT=1`、`LBL_LEGACY_NOT_CUSTOMER=1`、`LBL_UNIQUE_OK=1`、`LBL_SAME_ORG_UNIQUE=1`；末行 `RESULT: PASS` | `LBL_ORG_BASE_OK=1`、`LBL_PRIMARY_OVERRIDE=1`、`LBL_COLLISION_PAIR=2`、`LBL_FALLBACK_OK=1`、`LBL_LEGACY_SITE=1`、`LBL_LEGACY_MERCHANT=1`、`LBL_LEGACY_NOT_CUSTOMER=1`、`LBL_UNIQUE_OK=1`、`LBL_SAME_ORG_UNIQUE=1` | 去掉第 4 级 → `LBL_SAME_ORG_UNIQUE=0`；末级改回裸短码 → `LBL_FALLBACK_OK=0`；关掉消歧 → `LBL_UNIQUE_OK=0` | dev |
| R2 | `bash scripts/verify-3243.sh r2` | `docs/evidence/3243/R2-order.txt` | exit 0；首行 provenance；定向单测 `-run 'TestWxIdentityOrder3243'` 输出 `ORD_COUNT=5`、`ORD_RANKS_OK=1`、`ORD_CUSTOMER_LAST=1`、`ORD_IDEMPOTENT=1`、`ORD_TIE_USER=1`；末行 `RESULT: PASS` | `ORD_COUNT=5`、`ORD_RANKS_OK=1`、`ORD_CUSTOMER_LAST=1`、`ORD_IDEMPOTENT=1`、`ORD_TIE_USER=1` | 顾客 rank 归 0 → `ORD_CUSTOMER_LAST=0`；去掉 `user_id` 兜底 → `ORD_TIE_USER=0` | dev |
| R3 | `bash scripts/verify-3243.sh r3` | `docs/evidence/3243/R3-badges.txt` | exit 0；首行 provenance；定向单测 `-run 'TestWxIdentityMergeBadges3243'` 输出 `MRG_POINTS=1`、`MRG_BADGE_COUNT=2`、`MRG_ADMIN_IMPLIES=1`、`MRG_CUSTOMER_BADGE=1`；末行 `RESULT: PASS` | `MRG_POINTS=1`、`MRG_BADGE_COUNT=2`、`MRG_ADMIN_IMPLIES=1`、`MRG_CUSTOMER_BADGE=1` | 不合并 → `MRG_POINTS=2`；不丢 `site_member` → `MRG_ADMIN_IMPLIES=0` | dev |
| R4 | `bash scripts/verify-3243.sh r4` | `docs/evidence/3243/R4-payload.txt` | exit 0；首行 provenance；定向单测 `-run 'TestWxAccountsLoginPointsPayload3243'` 输出 `PAY_CONTEXTS=4`、`PAY_RANKS_OK=1`、`PAY_BADGES=1`、`PAY_LABEL_ORG=1`、`PAY_FIELDS_KEPT=1`、`PAY_LEGACY_NOT_CUSTOMER=1`、`PAY_CONTEXT_KEYS_KEPT=1`；末行 `RESULT: PASS` | `PAY_CONTEXTS=4`、`PAY_RANKS_OK=1`、`PAY_BADGES=1`、`PAY_LABEL_ORG=1`、`PAY_FIELDS_KEPT=1`、`PAY_LEGACY_NOT_CUSTOMER=1`、`PAY_CONTEXT_KEYS_KEPT=1` | 删 `site_name` → `PAY_FIELDS_KEPT=0`；legacy 仍写「顾客」→ `PAY_LEGACY_NOT_CUSTOMER=0` | dev |
| R5 | `bash scripts/verify-3243.sh r5` | `docs/evidence/3243/R5-render.txt` | exit 0；首行 provenance；jsdom `render` + `fireEvent` + `screen` DOM 断言（单次 `vitest run` 三个用例文件）输出 `UI_ITEMS=4`、`UI_CUSTOMER_LAST=1`、`UI_CURRENT_BADGE=1`、`UI_CURRENT_BUTTON=1`、`UI_CURRENT_NOOP=1`、`UI_BADGE_TEXT=1`、`UI_BADGE_FALLBACK=1`、`UI_COMPARATOR_IDEMPOTENT=1`、`UI_REGRESSION=1`、`UI_CROSS_ACCOUNT_ORDER=1`、`UI_RANK_NULL_FALLBACK=1`、`UI_BIND_COPY=1`；末行 `RESULT: PASS` | `UI_ITEMS=4`、`UI_CUSTOMER_LAST=1`、`UI_CURRENT_BADGE=1`、`UI_CURRENT_BUTTON=1`、`UI_CURRENT_NOOP=1`、`UI_BADGE_TEXT=1`、`UI_BADGE_FALLBACK=1`、`UI_COMPARATOR_IDEMPOTENT=1`、`UI_REGRESSION=1`、`UI_CROSS_ACCOUNT_ORDER=1`、`UI_RANK_NULL_FALLBACK=1`、`UI_BIND_COPY=1` | 去掉排序 → `UI_CUSTOMER_LAST=0`；去掉当前判定 → `UI_CURRENT_BADGE=0`；`Number(rank)` → `UI_RANK_NULL_FALLBACK=0`；`Bind.jsx` 保留旧文案 → `UI_BIND_COPY=0` | dev |
| R6 | `bash scripts/verify-3243.sh r6` | `docs/evidence/3243/R6-eslint.txt` | exit 0；首行 provenance；`npx eslint` 退出码与 `no-undef` 计数 `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILE_COUNT=4`；末行 `RESULT: PASS` | `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILE_COUNT=4` | 漏 import `storage` → `LINT_NO_UNDEF` 非 0；只 lint 3 个文件 → `LINT_FILE_COUNT=3` | dev |
| R7 | `bash scripts/verify-3243.sh r7` | `docs/evidence/3243/R7-build.txt` | exit 0；首行 provenance；`cd backend` 后 `go build ./...` 退出码 `BUILD_EXIT=0`；末行 `RESULT: PASS` | `BUILD_EXIT=0` | 引入类型错误 → `BUILD_EXIT` 非 0 | dev |
| R8 | `bash scripts/verify-3243.sh r8` | `docs/evidence/3243/R8-docs.txt` | exit 0；首行 provenance；文档/文案锚点 `DOC_UI_POINT=1`、`DOC_UI_LABEL=1`、`DOC_UI_ORDER=1`、`DOC_UI_BADGE=1`、`DOC_UI_CURRENT=1`、`DOC_API_LABEL=1`、`DOC_API_RANK=1`、`DOC_API_BADGE=1`、`DOC_API_COLLISION=1`、`DOC_CASE=1`、`DOC_IAM=1`、`DOC_PC=1`、`DOC_FALLBACK=1`、`DOC_SAME_ORG=1`、`DOC_ENTRY_CASES=1`、`DOC_ENTRY_SPEC=1`、`DOC_ENTRY_PC=1`；末行 `RESULT: PASS` | `DOC_UI_POINT=1`、`DOC_UI_LABEL=1`、`DOC_UI_ORDER=1`、`DOC_UI_BADGE=1`、`DOC_UI_CURRENT=1`、`DOC_API_LABEL=1`、`DOC_API_RANK=1`、`DOC_API_BADGE=1`、`DOC_API_COLLISION=1`、`DOC_CASE=1`、`DOC_IAM=1`、`DOC_PC=1`、`DOC_FALLBACK=1`、`DOC_SAME_ORG=1`、`DOC_ENTRY_CASES=1`、`DOC_ENTRY_SPEC=1`、`DOC_ENTRY_PC=1` | 漏写第 4 级 → `DOC_SAME_ORG=0`；末级写回裸短码 → `DOC_FALLBACK=0`；用例文档残留「切换身份」→ `DOC_ENTRY_CASES=0`；PC 提示未改 → `DOC_ENTRY_PC=0` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| IAM 登录点派生（每非 `member` 关系一条；primary 覆盖「平台总部」） | beaconiam `internal/auth/login_contexts.go` | 已读：`Role`/`FunctionalRoles`/`Label` 与覆盖逻辑 |
| 关系表无 (user_id, org_id) 唯一约束 | beaconiam `internal/models/user_org_relation.go` | 已读：只有普通 index → D1 必须去重 |
| Rev 2 实现的合并键与消歧级数 | `backend/handlers/wx_identity_display.go`（分支） | 已读：`mergeKey{Account, OrgID}`、`level <= 3`、末级裸短码 |
| 既有断言需翻转点 | `frontend-mobile/scripts/page-smoke/bind-needs-merge.test.jsx` | 已读：`toContain('切换身份')` |
| 端点注册表 | `backend/main.go` | `bash scripts/api-endpoint-check.sh --check <本计划>` → `OK=2 UNKNOWN=0`（`GET /api/auth/wx-accounts`、`POST /api/auth/wx-login-select`） |
| 证据 runner 规范 | `scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/verify-3243.sh` | provenance + `verify_lib_finish` 对账；token 仅 `NAME=<int>` |
| 在用文档口径 | ui.md / api.md / 6 份 cases / iam-notes / wechat-login / delete_user / ops | 均已读；`切换身份` 计数：cases.md 2、navigation.md 2、organization.md 1、profile.md 2、h5-weapp-differences.md 1、ui.md 4（其中 1 处为「已废弃」历史行 → 保留）、api.md 1、iam-notes.md 1、wechat-login.md 2、delete_user.md 1、account-lifecycle.md 1 |

**差异核对与损坏输入拒绝**

- 不改登录协议：`POST /api/auth/wx-login-select` 请求体（`exchange_token` + `context` + 兼容 `user_id`）、token 签发、`login_context` 写入时机全部不变；新增字段纯展示。
- 选择判定仍按 `context`（`org_id` / `customer`），**禁止**改成按 `label` 匹配。
- 消歧（1–4 级 + 兜底序数）必须与输入顺序无关且幂等；实现成「按序覆盖」→ R1 `LBL_UNIQUE_OK` / `LBL_SAME_ORG_UNIQUE` 判红。
- legacy 员工（`is_customer=false`、`org_id` 空）**不得**再落「顾客」；任何回退都不得产生空 label。
- 若 `/work` 复核发现本仓出现可直接改的 PC 选择组织页渲染点（与 F12 不符）→ 先回 Architect 扩矩阵，不得自行加改。
- `docs/evidence/**` 的历史快照（2455 / 2502 / 2992 / 2323 等）**禁止**因本次改名而修改（历史证据不可改写）；`docs/ops/i18n-inventory.*` 见 D-I。

**工具预检（light 边界）**

- 本轮只读：`gh issue view`、`git show/log/diff`、`grep`、`sed`、`bash scripts/api-endpoint-check.sh --check`、`select-checks.sh`、`plan-lint.sh`。
- `/work` 重命令（`go test` / `go build` / `vitest` / `eslint`）一律经 `scripts/heavy-run.sh`（host 锁）；前端需 Node 22。
- 盲区：证据为 jsdom / 单测 / 编译层，**不覆盖真机像素与 PC 选择组织页**（见 Out of Scope 与 D-E）。

## Decision Lock

口径权威：**target_semantics**（本计划 D1–D6 为目标口径；`docs/spec/ui/ui.md` / `api.md` 的旧「固定 `商户名 · 网点名`」表述为历史基线，本轮同批改写）。

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D-A 响应级排序契约** | Architect | 取 Issue 候选 (b)：服务端下发机器可读 `rank`，前端按 `rank → label → user_id` 稳定排序（候选 (a) 会改变预取缓存契约 `services/api.js` 只缓存 `accounts`；候选 (c) per-account 直接违反「同一账号一致顺序」） | 已锁定；`rank` 缺失（legacy/旧服务端）→ 按 `type` 回退 0/1 |
| **D-B 徽标 owner** | Architect | `role_badges`（服务端组合）为唯一展示口径；前端 `identityRoleText` 仅作字段缺失回退 | 已锁定；PC 侧由 `beaconiam#534` 消费同一契约（Out of Scope） |
| **D-C label 基名收敛** | Architect + Owner | 基名 = IAM 覆盖 label → `org_name` → `site_name` → `merchant_name` → `#<org_id:8>`；冲突才升级 | 已锁定；若 Owner 改「两端固定 `商户名 · 网点名`」，需 IAM 侧改主文本（beaconiam#534 扩项），届时 D2 回退 |
| **D-D 当前登录点来源** | Architect | 读本地 `login_context`，不新增接口 | 已锁定 |
| **D-E 截图留档** | Owner/ops | 需 PC 登录态 + 体验版真机，agent 无该环境 | 收口时经 `scripts/ops-followup.sh` 建验收清单项（PC 选择组织页 + weapp 登录点页各 1 张对照图）；未产出前不把「截图留档」当 PASS 条件，也不伪造截图 |
| **D-F 同组织多关系合并** | Architect | 同账户同 `org_id` → 一条登录点（徽标并集）；跨账户不合并（不同用户） | 已锁定；合并仅影响展示字段，签发路径不变 |
| **D-G 选择器未识别标签** | Architect | `WARN:CHECK_UNKNOWN_TAG status:accepted` / `needMore` / `size:L` 为状态与体量标签；`WARN:CHECK_CAP` 丢弃 `frontend-diag` 等可选模块 | 已记录；按 baseline 三件套 + 内容模块（api-path-check / contract-check）执行 |
| **D-H 唯一性选型（Rev 3 新增）** | Architect | **保持绝对唯一承诺**（Round 3 Bug 1 选型 (a)）：D2 第 4 级 `基名 · #<user_id 前 4 位>` + `(user_id, account)` 兜底序数；不改文档为「范围内唯一」 | 已锁定。若 /work 发现第 4 级与兜底都无法产出互不相同的 label（`user_id` 全空）→ 回 Architect（`plan_gap`），不得自行降级文档 |
| **D-I 入口名 sweep 边界（Rev 3 新增）** | Architect | 覆盖：`Profile.jsx` / `Bind.jsx` / PC `WechatBinding.jsx` / ui.md / api.md / 6 份 cases / iam-notes / wechat-login / delete_user / account-lifecycle。**排除**：`docs/evidence/**`（历史快照不可改写）、`docs/ops/i18n-inventory.{csv,md}`（由 `scripts/i18n-inventory-build.mjs` 从**未入库**的工作副本重建，重建会丢弃人工列；且 `i18n-inventory-verify.mjs` 不在任何 gate 中，非用户可见） | 已锁定 |

## Out of Scope

- **IAM 侧代码改动**：PC 选择组织页（beaconiam `ui/src/pages/SelectOrg.tsx` + `internal/auth/login_contexts.go`）的副标题职位、排序分组与徽标渲染由 `HiJohns/beaconiam#534` 跟踪；本单只在 ui.md / api.md 写清对齐契约。
- 登录协议/接口改动：`POST /api/auth/wx-login-select` 请求体、OAuth 授权码、token 语义、`login_context` 写入时机一律不动；不新增端点。
- H5 登录点页（占位「请使用网页版登录」，`docs/cases/h5-weapp-differences.md` A23 已登记可接受差异）。
- 组织名/数据迁移（IAM 组织名仍是网点名；不改 `sites.name` 镜像关系）。
- 真机截图与像素级样式（D-E，部署侧回执）。
- 其他登录入口（PC OAuth、H5、用户名密码直登）的 label 口径：本单只覆盖 `/auth/wx-accounts` 的登录点列表与其渲染页。
- 维修师身份模型（技师组织、relation 归属）本身：本单只消费现有 `role` / `functional_roles`。
- `docs/evidence/**` 历史证据快照与 `docs/ops/i18n-inventory.{csv,md}` 生成物（D-I 理由）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §2.24 | D1–D6 已写入；冲突升级只到第 3 级；末级已写 `#<org_id 前 8 位>` | 冲突升级补**第 4 级**（`基名 · #<user_id 前 4 位>`）+ 兜底序数 + 「非顾客 label 严格互不相同」的实现保证；`:906` 合并成功页文案、`:908` PC 轮询提示、`:892` 合并后可见入口改为「切换登录点」（`:1765`「原名…已废弃」保留） | Bug 1 唯一性承诺需要可实现的第 4 级；入口名统一 |
| `docs/spec/ui/ui.md` §2.6.4a | 已写「切换登录点」 | 不变 | Rev 2 已改 |
| `docs/spec/api/api.md`（`GET /api/auth/wx-accounts`） | D2 只到第 3 级 | 补第 4 级 + 兜底序数 + 末级格式确定；`:633` 合并后入口名改「切换登录点」 | 契约与实现同文；Bug 1 / Bug 3 |
| `docs/cases/account-select.md`（P-05 seq 5） | 已含登录点模型 / rank 0/1 / 徽标 / 当前登录点 | 补「跨账户同 org 的第 4 级区分 + 严格唯一」，displays 增「入口名『切换登录点』」 | 用例是回归基线 |
| `docs/cases/cases.md` / `navigation.md` / `organization.md` / `profile.md` / `h5-weapp-differences.md` | 仍写「切换身份」 | 统一为「切换登录点」（含 PC 提示行与 #2081 入口引用） | 入口名唯一（Bug 2） |
| `docs/topics/iam/iam-notes.md` | 已写技师由 fn 承载；`:48` 仍写「切换身份」 | 入口名改「切换登录点」；补第 4 级区分说明 | 与 D1/D2 及 #3257/#3258 采纳模型一致 |
| `docs/topics/wechat/wechat-login.md` / `docs/delete_user.md` / `docs/ops/account-lifecycle.md` | 仍写「切换身份」 | 入口名统一「切换登录点」 | 同一词汇全仓一致（D-I） |

### Files（变更文件清单）

- `backend/handlers/wx_identity_display.go`（D2 第 4 级 + 兜底唯一 + 末级 `#`）
- `backend/handlers/auth.go`（`WxAccounts` 接线；legacy label）
- `backend/handlers/wx_identity_display_3243_test.go`（R1 新 fixture + 末级格式断言）
- `backend/handlers/wx_accounts_context_label_2455_test.go`（Rev 2 语义翻转，保持不变）
- `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`（渲染 + 注释）
- `frontend-mobile/src/utils/accountSelect.mjs`（比较器 / 扁平化 / 当前登录点 / **rank 判空**）
- `frontend-mobile/src/pages-weapp/Profile.jsx`（入口名）
- `frontend-mobile/src/pages-weapp/bind/Bind.jsx`（合并成功页入口名 + 注释）
- `frontend-pc/src/components/WechatBinding.jsx`（PC 合并提示入口名）
- `frontend-mobile/scripts/page-smoke/account-select-3243.test.jsx`（render + 跨账户序 + rank 判空）
- `frontend-mobile/scripts/page-smoke/bind-needs-merge.test.jsx`（翻转入口名断言）
- `scripts/verify-3243.sh`（R1/R5/R6/R8 断言更新）
- `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/account-select.md`、`docs/cases/cases.md`、`docs/cases/navigation.md`、`docs/cases/organization.md`、`docs/cases/profile.md`、`docs/cases/h5-weapp-differences.md`、`docs/topics/iam/iam-notes.md`、`docs/topics/wechat/wechat-login.md`、`docs/delete_user.md`、`docs/ops/account-lifecycle.md`
- `docs/evidence/3243/plan.md`（与本计划逐字一致）
- `docs/evidence/3243/evidence.json`
- `docs/evidence/3243/R1-label.txt`
- `docs/evidence/3243/R2-order.txt`
- `docs/evidence/3243/R3-badges.txt`
- `docs/evidence/3243/R4-payload.txt`
- `docs/evidence/3243/R5-render.txt`
- `docs/evidence/3243/R6-eslint.txt`
- `docs/evidence/3243/R7-build.txt`
- `docs/evidence/3243/R8-docs.txt`
- `docs/evidence/3243/claim-base.json`
- `docs/evidence/3243/pre-ready-3243.json`

### Workload

- Size: L
- Basis: 4 个后端文件 + 7 个前端文件（含 1 个 PC 提示）+ 1 个证据执行器 + 12 份文档 + 12 份证据产物；8 条证据行（3 条重命令：go test / go build / vitest+eslint）；无 migration、无外部依赖
- Confidence: high

---

*Model: DeepSeek V4.1 Flash 1017*

