## Accepted Plan — #2734 [Bug] /api/users/me 未返回 tenant_name → 员工身份徽标永远缺商户名段

Tags: bug, code:go, code:test, code:doc

> **Architect 裁定摘要**：Issue 的根因描述（「后端从未返回 `tenant_name`」）与代码不符——`GetCurrentUser` 自 #2117 起就有该字段，但**解析键错了**：它按 `merchants.tenant_id` 查商户，而真实数据里本地业务 `tenant_id` 维度是 `merchants.org_id`，`merchants.tenant_id` 是**多商户共享的平台级 IAM 租户**。因此组织级登录（JWT `tid` = 网点组织）恒查不到 → 字段缺失；若 `tid` 恰好是共享平台租户，则可能取到**别的商户**的名字（歧义）。修复落在解析层（唯一解析器），`/users/me` 与同文件 `/users/check` 同批接入；订单/发票两处同模式调用点另立 #2736（依赖本单解析器）。

### 背景与现状核对（代码 + 预生产/生产只读实测为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | `GetCurrentUser` 已输出 `tenant_name`，但唯一解析键是 `merchants.tenant_id` | `backend/handlers/user_staff.go:1779-1785`（`tenantForMerchant` → `db.Table("merchants").Select("name").Where("tenant_id = ?")`） |
| 2 | 真实数据：`merchants.tenant_id` = 平台级 IAM 租户，且**多商户共享** | 预生产：`tenant_id=3cfa99da…` → 3 行（cadenza / 卡丹萨 / 发发发）；生产：`tenant_id=3cfa99da…` → 2 行（cadenza / 卡丹萨） |
| 3 | 本地业务 `tenant_id` 维度 = `merchants.org_id`（商户组织锚） | 预生产：`merchants.org_id=bfce6c6d…`→cadenza、`bd6bfa4b…`→卡丹萨；`instruments.tenant_id`=bd6bfa4b…（219 行）、`orders.tenant_id`=bd6bfa4b…（108 行）；生产 `instruments.tenant_id`=bd6bfa4b…（214 行） |
| 4 | 网点实体：`sites.tenant_id` = 商户 org，`sites.org_id` = 网点组织 | 预生产 海淀店：`tenant_id=bfce6c6d…`（cadenza org）、`org_id=76d46658…` |
| 5 | 复现实测账号形态：用户 `tenant_id`=商户 org，`org_id`=网点组织；组织级登录 JWT `tid`=所选组织自身 | 预生产 `haidian_admin@tuneloop.com`：`users.tenant_id=bfce6c6d…`、`users.org_id=76d46658…`；`middleware` 仅在 tid 空时回退 oid，`userOptionalAuth` 不做根组织追溯（`backend/middleware/iam.go:234-239`、`:356-362`） |
| 6 | 组织均为顶级组织时 `tid == oid`（组织自身），不是商户 org | `backend/handlers/repair_service.go:170-179`（#2134 实测记录） |
| 7 | 既有测试用「错误拓扑」夹具，绿灯掩盖了缺陷 | `backend/handlers/user_me_tenant_name_2117_test.go:32-36`：`Merchant{TenantID: staffTenant, OrgID: uuid.New()}` + JWT `tid=staffTenant` → 只验证「两键相同」的理想形态 |
| 8 | 同仓已有三级回退解析器，但 `tenant_id` 命中多商户时无歧义守卫（取任意行） | `backend/handlers/staff_invite.go:149-169`（`resolveMerchantNameForSite`，#2222） |
| 9 | 前端两端已统一口径，只消费 `user?.tenant_name`；显示层无缺陷 | `frontend-mobile/src/utils/identity.js:25-27`；`frontend-mobile/src/pages/Profile.jsx:338`；`frontend-mobile/src/pages-weapp/Profile.jsx:424` |
| 10 | 文档现写「按 JWT `tid` 解析 `merchants.name`」，与实测拓扑不符（缺锚链与歧义口径） | `docs/spec/api/api.md:624`、`docs/spec/ui/ui.md:679` |
| 11 | 同类模式还有两处（本单不夹带）：`GetOrder` 与发票申请详情 | `backend/handlers/order.go:733`、`backend/handlers/invoice.go:440` → 另立 #2736（依赖本单解析器） |
| 12 | 显示层已有双端渲染用例（可直接复用为证据，不改前端） | `frontend-mobile/scripts/page-smoke/profile-identity-badge-2502.test.jsx`（@testing-library 渲染 H5 + weapp，`BADGE_TEXT` / `PARITY` 机器行） |

**结论**：用户可见缺陷 = 员工徽标恒缺商户名段（`海淀店 · 管理员`）；隐藏缺陷 = 共享平台租户下可能取到**他人商户名**。可交付修复 =
① 新增唯一解析器「先 `merchants.org_id` 锚、再唯一 `tenant_id`、歧义返回空」；
② `/users/me` 采集站点 `tenant_id`/`org_id` 纳入锚集合，员工上下文恒定输出 `tenant_name`（解析不到为空串），顾客上下文不输出；
③ 同文件 `/users/check` 冲突清单商户名接入同一解析器；既有 `resolveMerchantNameForSite` 改为委托（消灭第二份实现）；
④ 文档写清锚链与歧义口径。

### 变更点

B1. 新增唯一解析器 `backend/handlers/merchant_name_resolve.go`：

```go
// resolveMerchantNameByScope 解析某租户/组织锚对应的商户展示名（展示用，非授权）。
// 数据形态（预生产/生产实测）：sites.tenant_id = merchants.org_id（商户组织锚），
// merchants.tenant_id 是平台级 IAM 租户，可被多个商户共享。
// 顺序：① 各 scope 的 merchants.org_id 命中 → ② 各 scope 的 tenants 唯一命中。
// 0 行 = 未知、≥2 行 = 歧义（#2248/#2338），一律返回 ""，绝不返回任意商户名。
func resolveMerchantNameByScope(db *gorm.DB, scopes ...string) string
```

- 内部唯一查询点 `uniqueMerchantName(db, clause, value)`：`db.Table("merchants").Where(<clause>, value).Limit(2).Pluck("name", &names)`，`len(names) != 1 → ""`；
- 使用 `Table("merchants")`（不带 Model schema）避免自动租户作用域把 `merchants.tenant_id` 再按请求租户过滤（`backend/database/db.go:103-128`）；
- 空字符串 scope 跳过；不改品牌名/改名流程（`merchant.go` 的写路径不在本单）。

B2. `backend/handlers/user_staff.go` 的 `GetCurrentUser`：

- 站点解析结构体补 `SiteTenantID` / `SiteOrgID`（`Select("site_members.site_id, sites.name as site_name, sites.tenant_id as site_tenant_id, sites.org_id as site_org_id")`），`loadSite` 的两条调用（`oid` 精确匹配 / 唯一站点兜底）保持不变；
- 商户名解析改为锚集合：`JWT tid`、`user.TenantID`、`memberSite.SiteTenantID`、`memberSite.SiteOrgID`、`JWT oid`（去空）→ `resolveMerchantNameByScope`；
- 输出语义：员工上下文（`middleware.GetBusinessRole(ctx) != "customer"`）**恒定**输出 `tenant_name`（解析不到为 `""`）；顾客上下文不输出该键（保持既有契约与既有用例）；
- 「本地无用户行」早退分支同样按 `JWT tid`/`JWT oid` + 该分支解析到的站点租户解析，避免同类症状在影子用户上复现；
- 不改 `site_id`/`site_name` 语义、不改 IAM shadow 同步、`promo_points`/证件等字段。

B3. `backend/handlers/user_staff.go` 的 `CheckUserExists`（`/api/users/check` 冲突清单 `merchant_name`）：`db.Table("merchants").Where("tenant_id = ?", u.TenantID).Limit(1)` 改为 `resolveMerchantNameByScope(db, u.TenantID, u.OrgID)`，消除「多商户共享租户取任意行」的误导信息。

B4. `backend/handlers/staff_invite.go` 的 `resolveMerchantNameForSite` 改为委托 B1（保留函数签名与既有顺序语义：`org_id=siteTenant → tenant_id=siteTenant → org_id=siteOrg`），歧义守卫由 B1 统一提供；全仓不得出现第二份商户名解析实现。

B5. 测试（Go，定向）：新增 `backend/handlers/merchant_name_resolve_2734_test.go`，复用 `testfixtures.SetupTestDB` / `setupIdPhotoTestDB` / `testutil.TestActor`：

- 真实形态（红→绿）：`merchant{tenant_id=平台租户, org_id=商户org}`、`site{tenant_id=商户org, org_id=网点org}`、`user{tenant_id=商户org, org_id=网点org}`、JWT `{tid=网点org, oid=网点org, role=STAFF}` → 断言 `tenant_name` 解析到商户名（修前该形态取不到）；
- 零租户自注册员工（#2117 回归）：`user.tenant_id=00000000…`、JWT `tid=网点org`、仅站点租户可锚 → 仍解析；
- 共享租户歧义负例：`tenant_id` 同一值挂 2 个商户、无 org 锚 → 员工上下文 `tenant_name == ""`（既不是 A 也不是 B）；
- 顾客上下文：`role=USER` + 指向无商户 → 响应无 `tenant_name` 键；
- 早退分支（本地无用户行）：JWT `tid` 可锚 → 输出商户名；
- `CheckUserExists`：命中用户的 `merchant_name` 按 org 锚解析；
- 既有 `TestListMyPendingInvitations`（#2222）与 #2117 两个用例必须继续通过（委托不得改语义）。

B6. 文档同步（见 `### Core Doc Sync`）：`docs/spec/api/api.md` §2.4.1、`docs/spec/ui/ui.md` §2.5a。

B7. 新增 `scripts/verify-2734.sh`（`r1`–`r4`，沿用 `scripts/verify-2729.sh` 结构：首行 provenance、node 22 探测、重命令经 `heavy-run.sh`、`FIX_REF` 锚定 fix commit、`BASE_REF` 红样锚点、`tmp/` 不作证据）。

### Core Doc Sync

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §2.4.1（`:624`） | `tenant_name` 行写「员工上下文按 JWT `tid` 解析 `merchants.name`（#2117）；顾客上下文不返回」 | 改为锚链口径：员工上下文按组织锚解析 `merchants.name`——JWT `tid`/`oid` 与站点 `sites.tenant_id`/`org_id` 依次匹配 `merchants.org_id`，再匹配唯一 `merchants.tenant_id`；同一租户对应多商户（歧义）不解析；员工上下文取不到时为 `""`，顾客上下文不返回 | 事实 2/3/4/6/10：现口径与实测拓扑矛盾，是本次「按 tid 查不到」的成文依据 |
| `docs/spec/ui/ui.md` §2.5a（`:679`） | 数据源写「`tenant_name`（JWT `tid` → `merchants.name`，#2117）」 | 数据源改为「`/users/me` 的 `tenant_name`（后端按组织锚解析，锚链见 api.md §2.4.1）」；展示/回退/双端一致规则不变 | 同上；前端不得因文档口径自行拼装组织查询 |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 商户名解析锚链 + `/users/me` 输出 | `backend/handlers/merchant_name_resolve.go`、`backend/handlers/user_staff.go`、`backend/handlers/merchant_name_resolve_2734_test.go` | `bash scripts/verify-2734.sh r1` | 组织级登录 JWT `tid`=网点组织（实测 76d46658…）；`users.tenant_id`=商户 org（bfce6c6d…）；零租户自注册；共享租户 3 商户 | 后端 | 真实形态解析到 `cadenza`；零租户员工仍解析；共享租户歧义为 `""`（不得是任一商户名）；顾客上下文无该键；本地无用户行早退分支同样解析；`go build ./...` 0 退出 | R1 |
| R2 同文件调用点与既有解析器统一 | `backend/handlers/user_staff.go`、`backend/handlers/staff_invite.go`、`backend/handlers/merchant_name_resolve_2734_test.go` | `bash scripts/verify-2734.sh r2` | `/users/check` 冲突清单；`/api/user/invitations/pending`（#2222 网点级邀请） | 后端 | 冲突清单 `merchant_name` 按 org 锚解析；邀请列表仍为「示例商户铭牌」（委托不改语义）；全仓仅一份解析实现（`grep -c` 唯一） | R2 |
| R3 徽标双端一致与回退（前端不改） | scripts/page-smoke/profile-identity-badge-2502.test.jsx（frontend-mobile 内既有 @testing-library 渲染用例） | `bash scripts/verify-2734.sh r3` | `/users/me` 返回 `tenant_name=cadenza` + `site_name`；缺段；顾客 token | H5 + weapp | H5 与 weapp 均渲染 `cadenza · 卡丹萨乐器 · 管理员`；缺一段回退单项、两者都缺只显示职位；不出现 `undefined`/`null`/前导 ` · `；顾客两端不渲染组织名 | R3 |
| R4 文档口径（锚链 + 歧义 + 空串） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-2734.sh r4` | 修后文档 | 文档 | api.md §2.4.1 写出锚链（JWT `tid`/`oid` 与 `sites.tenant_id`/`org_id` → `merchants.org_id`，再唯一 `merchants.tenant_id`）、歧义不解析、员工取不到为 `""`、顾客不返回；ui.md §2.5a 数据源同步且展示规则不变；两份文档不再残留「只按 JWT `tid` 解析」口径 | R4 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 商户 A：`{tenant_id=平台租户X, org_id=商户orgA}`；商户 B/C 共享 `平台租户X`；站点：`{tenant_id=商户orgA, org_id=网点orgS}`；用户：`{tenant_id=商户orgA, org_id=网点orgS}`；JWT：`{tid=网点orgS, oid=网点orgS, role=STAFF}`；零租户变体 `tenant_id=00000000-0000-0000-0000-000000000000`；顾客变体 `role=USER`；早退变体（本地无 users 行） | `cd backend && go test ./handlers -run 'TestGetCurrentUser2734' -count=1`（包装于 `scripts/verify-2734.sh r1`） | `docs/evidence/2734/R1-users-me-tenant-name.txt` |
| R2 | 冲突用户 `{tenant_id=商户orgA}` + 商户 A（平台租户/org 锚分离）；#2222 邀请夹具（单商户 `org_id=merchantOrg`） | `cd backend && go test ./handlers -run 'TestCheckUserExists2734|TestListMyPendingInvitations' -count=1`（包装于 `scripts/verify-2734.sh r2`） | `docs/evidence/2734/R2-resolver-callers.txt` |
| R3 | 既有 #2502 渲染用例：`STAFF_FIXTURE={tenant_name:'cadenza', site_name:'卡丹萨乐器'}`、`STAFF_MEMBER={roles:['site_admin']}`、staff/customer/legacy token | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/profile-identity-badge-2502.test.jsx --reporter=verbose`（包装于 `scripts/verify-2734.sh r3`） | `docs/evidence/2734/R3-profile-render.txt` |
| R4 | 修后 `docs/spec/api/api.md` §2.4.1 + `docs/spec/ui/ui.md` §2.5a | `bash scripts/verify-2734.sh r4` | `docs/evidence/2734/R4-docs.txt` |

### Assertions

- R1：`GO_BUILD=0`、`HANDLER_TEST_EXIT=0`、`ORG_ANCHOR_NAME=cadenza`、`SELF_REGISTERED_STAFF_NAME=cadenza`、`SHARED_TENANT_AMBIGUOUS_EMPTY=1`、`CUSTOMER_KEY_ABSENT=1`、`EARLY_RETURN_NAME=cadenza`、`BASE_TENANT_ONLY_LOOKUP=1`、`BASE_NO_ORG_ANCHOR=1`、`HEAD_HAS_ORG_ANCHOR=1`。
- R2：`HANDLER_TEST_EXIT=0`、`CHECK_USER_MERCHANT_NAME=cadenza`、`INVITE_MERCHANT_NAME=示例商户铭牌`、`SINGLE_RESOLVER_IMPL=1`。
- R3：`VITEST_EXIT=0`、`BADGE_TEXT=cadenza · 卡丹萨乐器 · 管理员`、`H5_BADGE_TEXT=cadenza · 卡丹萨乐器 · 管理员`、`PARITY=1`、`NO_UNDEFINED=1`、`NO_LEADING_SEP=1`、`CUSTOMER_BADGE_ABSENT=1`。
- R4：`DOCS_EXIT=0`、`API_ANCHOR_CHAIN=1`、`API_AMBIGUOUS_EMPTY=1`、`API_CUSTOMER_ABSENT=1`、`UI_DATASOURCE_SYNC=1`、`STALE_TID_ONLY_CLAIM=0`。
- 负例（必须判红，不得恒真）：共享租户（2 商户）无 org 锚 → 若返回任一商户名则 `SHARED_TENANT_AMBIGUOUS_EMPTY=0`；顾客上下文返回 `tenant_name` 键 → `CUSTOMER_KEY_ABSENT=0`；`resolveMerchantNameByScope` 被第二份实现替代（`grep -c` 非 1）→ `SINGLE_RESOLVER_IMPL=0`；文档残留「只按 JWT tid 解析」→ `STALE_TID_ONLY_CLAIM=1`；顾客渲染出组织名 → `CUSTOMER_BADGE_ABSENT=0`。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2734.sh r1 > docs/evidence/2734/R1-users-me-tenant-name.txt` | `docs/evidence/2734/R1-users-me-tenant-name.txt` | exit 0 且含 `GO_BUILD=0` `HANDLER_TEST_EXIT=0` `ORG_ANCHOR_NAME=cadenza` `SELF_REGISTERED_STAFF_NAME=cadenza` `SHARED_TENANT_AMBIGUOUS_EMPTY=1` `CUSTOMER_KEY_ABSENT=1` `EARLY_RETURN_NAME=cadenza` `BASE_TENANT_ONLY_LOOKUP=1` `BASE_NO_ORG_ANCHOR=1` `HEAD_HAS_ORG_ANCHOR=1` | PASS（10 项 token 全为期望值） | 任一 token 偏离（歧义返回商户名、顾客出现该键、org 锚未生效、基线红样缺失）→ FAIL | dev |
| R2 | `bash scripts/verify-2734.sh r2 > docs/evidence/2734/R2-resolver-callers.txt` | `docs/evidence/2734/R2-resolver-callers.txt` | exit 0 且含 `HANDLER_TEST_EXIT=0` `CHECK_USER_MERCHANT_NAME=cadenza` `INVITE_MERCHANT_NAME=示例商户铭牌` `SINGLE_RESOLVER_IMPL=1` | PASS（4 项 token 全为期望值） | 邀请列表商户名回归为空、冲突清单取到他人商户、解析实现出现两份 → FAIL | dev |
| R3 | `bash scripts/verify-2734.sh r3 > docs/evidence/2734/R3-profile-render.txt` | `docs/evidence/2734/R3-profile-render.txt` | exit 0 且含 `VITEST_EXIT=0` `BADGE_TEXT=cadenza · 卡丹萨乐器 · 管理员` `H5_BADGE_TEXT=cadenza · 卡丹萨乐器 · 管理员` `PARITY=1` `NO_UNDEFINED=1` `NO_LEADING_SEP=1` `CUSTOMER_BADGE_ABSENT=1` | PASS（7 项 token 全为期望值） | 两端文案不一致、出现 undefined/null/前导分隔符、顾客渲染组织名、vitest 非 0 → FAIL | dev |
| R4 | `bash scripts/verify-2734.sh r4 > docs/evidence/2734/R4-docs.txt` | `docs/evidence/2734/R4-docs.txt` | exit 0 且含 `DOCS_EXIT=0` `API_ANCHOR_CHAIN=1` `API_AMBIGUOUS_EMPTY=1` `API_CUSTOMER_ABSENT=1` `UI_DATASOURCE_SYNC=1` `STALE_TID_ONLY_CLAIM=0` | PASS（6 项 token 全为期望值） | 文档仍写「只按 JWT tid 解析」、缺歧义或空串口径、ui.md 未同步 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2734.sh`（`r1`–`r4`；首行 provenance、node 22 探测（缺失记 `RISK:no-node-v22` 并非 0 退出）、`FIX_REF` 可覆盖锚点、`go build`/`go test`/`vitest` 经 `~/.config/opencode/scripts/heavy-run.sh` 取锁、`tmp/` 不作证据）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成（默认锚点 `git log --grep="^fix(issue-2734)"`）。
- 逐条清单（全部位于 `docs/evidence/2734/`）：
  - `docs/evidence/2734/R1-users-me-tenant-name.txt`
  - `docs/evidence/2734/R2-resolver-callers.txt`
  - `docs/evidence/2734/R3-profile-render.txt`
  - `docs/evidence/2734/R4-docs.txt`
- 修前红样锚点：`BASE_REF`（默认 `origin/develop` 的 merge-base）用于 `git show <base>:backend/handlers/user_staff.go`，只作红绿对照（`BASE_TENANT_ONLY_LOOKUP=1`、`BASE_NO_ORG_ANCHOR=1`），不复制旧实现进证据；`BASE_REF` 不可读 → `INFRA-BLOCKED`（exit 2），不得伪造。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2734 --summary-file tmp/pre-ready-2734-summary.md --changed-files tmp/pre-ready-2734-changed.txt --evidence-file docs/evidence/2734/evidence.json --report docs/evidence/2734/pre-ready-2734.json`

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 商户名展示解析的唯一实现 = 本单新增 `resolveMerchantNameByScope`（`backend/handlers/merchant_name_resolve.go`）；
  - 数据形态（本地 tenant 维度 = 商户 org）= 预生产/生产只读实测（见背景事实 2/3/4），叠加既有实测记录 `backend/handlers/repair_service.go:170-179`、`backend/handlers/staff_invite.go:146-152`；
  - 徽标口径 = `frontend-mobile/src/utils/identity.js`（#2502 单一 owner）+ api.md §2.4.1 / ui.md §2.5a。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -n 'Table("merchants")' backend/handlers/user_staff.go` → 修前 2 处（`user_staff.go:1783`、`:2114`），修后 0 处（改走解析器）；
  - `grep -rn 'Table("merchants")' backend --include=*.go`（排除 `_test.go`）→ 修后仅 `merchant_name_resolve.go` 1 处（订单/发票两处见 #2736）；
  - `grep -c 'func resolveMerchantNameForSite' backend/handlers/staff_invite.go` → 修后 1（委托实现，签名不变）；
  - `grep -n 'tenantForMerchant' backend/handlers/user_staff.go` → 修后 0（旧单键变量被锚集合取代）。
- **损坏输入拒绝规则（R1/R2 必须覆盖）**：
  - 共享租户 + 无 org 锚 → 必须返回 `""`（不得回落任意商户名）；
  - scope 为空串 / 未知 UUID → 返回 `""`，不得 panic、不得全表兜底；
  - 顾客上下文（`business_role=customer`）→ 不得输出 `tenant_name` 键（即使其 `tid` 恰好命中某商户 org）；
  - 站点解析失败（无 `site_members`）→ 仅靠 JWT/用户锚，仍可解析或为空，不得 500。
- **工具盲区（必须由 Work Summary 记录）**：
  - `db.Table("merchants")` 不带 Model schema，避免 `addTenantScope` 二次注入 `merchants.tenant_id` 过滤；实现若改成 `Model(&models.Merchant{})` 必须显式 `database.IdentityCtx`（否则 org 锚查询被租户过滤吞掉）；
  - R3 只跑既有渲染用例，不重建 weapp 产物（本单无前端改动；父/批次 gate 亦无需 `build:weapp`）；
  - `go build`/`go test`/`vitest` 为重命令 → 必须经 `heavy-run.sh`；测试库按节点隔离（`tuneloop_test_*`）。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 解析顺序 = 先 `merchants.org_id` 锚（全部 scope 依次）→ 再唯一 `merchants.tenant_id`；0 行或 ≥2 行一律 `""` | 本计划锁定（依据 #2248/#2338 歧义纪律） |
| D2 | `/users/me` 输出语义：员工上下文**恒定**输出 `tenant_name`（解析不到 = `""`，满足 Issue「取不到时返回空串」）；顾客上下文**不输出**该键（保持 api.md 既有契约与 #2117 既有用例） | 本计划锁定 |
| D3 | 唯一解析器 owner = `merchant_name_resolve.go`；`staff_invite.go` 的既有函数改为委托，签名/顺序语义不变；禁止第二份实现 | 本计划锁定 |
| D4 | `/users/check` 冲突清单 `merchant_name` 同批接入（同文件、同缺陷、同展示语义），不改变该接口其它字段 | 本计划锁定 |
| D5 | 订单 `GetOrder.merchant_name` 与发票申请详情两处同模式调用点**不夹带**进本单验收面，另立 #2736（`status:holdon`，deps #2734），本单只交付其可复用的解析器 | Architect（Out of Scope 已登记） |
| D6 | 前端零改动：两端已统一 `identityBadgeText`，本单只修数据层；R3 复跑既有 @testing-library 渲染用例（非新增/改写用例） | 本计划锁定 |
| D7 | 真机/浏览器抽样（网点员工/网点管理员/商户管理员各 1 在预生产核对徽标）属部署侧，收口时按需创建 `[Ops-Followup of #2734]`（`waitForConfirm`，无 `status:*`），**不作为合同行** | Architect / ops |
| D8 | 证据行 R1–R4 全部由 `scripts/verify-2734.sh` 生成；重命令经 `heavy-run.sh`；`tmp/` 不作证据 | 本计划锁定 |
| D9 | 全量回归由 pre-ready P5 baseline 差分与批次 gate 承担；合同行只做定向包测试 + 编译冒烟（`go build ./...` + `-run` 定向） | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | build | `go build ./...` + `go test ./handlers -run 'TestGetCurrentUser2734'`（定向包测试）+ 修前红样锚点 |
| R2 | build | `go test ./handlers -run 'TestCheckUserExists2734|TestListMyPendingInvitations'`（定向包测试，含委托回归） |
| R3 | render | 既有 @testing-library 渲染用例（H5 + weapp），`BADGE_TEXT`/`PARITY` 机器行 |
| R4 | doc | 两份文档口径断言 |

### Out of Scope

- `backend/handlers/order.go:733`（`GetOrder.merchant_name`）与 `backend/handlers/invoice.go:440`（发票申请详情商户名）同类修复 → 另立 #2736（依赖本单解析器，`status:holdon`）。
- 商户改名/唯一性/同步链路（`backend/handlers/merchant.go` 写路径、#2459 名称漂移审计）。
- 前端任何改动（`identity.js`、`Profile.jsx`、`pages-weapp/Profile.jsx`）——本单只验证不改动。
- `merchants.tenant_id` 语义迁移/数据回填（平台租户 vs 商户 org 归一），属 DDL/数据治理，不在本单。
- 预生产/生产真机抽样与浏览器截图确认（部署侧 Follow-up，D7）。
- 全量回归套件（由 P5 baseline 差分与批次 gate 承担）。

### Dependencies

- 无

### Workload

- Size: M
- Basis: 3 个实现文件（`merchant_name_resolve.go` 新增、`user_staff.go`、`staff_invite.go`）+ 1 个 Go 测试文件 + 1 个证据脚本 + 2 份文档 + 4 条证据行；无 migration、无 DB 结构变更、无跨仓阻塞；前端零改动
- Confidence: high

### Bug Reflection Matrix

| # | 维度 | 结论 | 证据 |
|---|---|---|---|
| 1 | 症状（symptom） | 员工「我的」徽标只显示 `网点名 · 职位`，商户名段永远缺失；预生产 `haidian_admin@tuneloop.com` 实测 `tenant_name` 缺失 | Issue 现象段；预生产 `GET /users/me` 实测（2026-12-01） |
| 2 | 触发条件（trigger） | 组织级登录（JWT `tid` = 所选组织自身，非商户 org）且无本地 `users.tenant_id = merchants.tenant_id` 的键对齐 | 事实 3/5/6；`middleware/iam.go:234-239` |
| 3 | 根因（root cause） | 解析键错误：`merchants.tenant_id`（平台级 IAM 租户，多商户共享）被当作本地 `tenant_id`（= `merchants.org_id`）使用 | `user_staff.go:1779-1785`；事实 2/3 |
| 4 | 隐藏风险（latent） | 当 `tid` 恰为共享平台租户时，`Scan(&merchantName)` 命中多行 → 取到任意/他人商户名（非崩溃，静默错名） | 事实 2；预生产共享租户 3 商户 |
| 5 | 测试盲点 | 既有 #2117 用例把 `Merchant.TenantID` 与 JWT `tid` 设成同值（`OrgID` 随机），只覆盖理想形态 | `user_me_tenant_name_2117_test.go:32-36` |
| 6 | 同类路径（same class） | `CheckUserExists`（同文件）、`resolveMerchantNameForSite`（无歧义守卫）、`GetOrder`、发票申请详情 | 事实 8/11；`user_staff.go:2114`、`order.go:733`、`invoice.go:440` |
| 7 | 修复层（fix layer） | 解析层（新增唯一解析器）+ 调用点接入；前端与展示规则零改动 | D1/D3/D6 |
| 8 | 红绿实证（red-green） | 修前：`BASE_NO_ORG_ANCHOR=1`、`BASE_TENANT_ONLY_LOOKUP=1`（基线只有单键查询）；修后：真实形态 `ORG_ANCHOR_NAME=cadenza`、零租户 `SELF_REGISTERED_STAFF_NAME=cadenza`；负例 `SHARED_TENANT_AMBIGUOUS_EMPTY=1`、`CUSTOMER_KEY_ABSENT=1` | R1 断言/负例 |
| 9 | 防复发（prevention） | ① 唯一解析器（`SINGLE_RESOLVER_IMPL=1`）；② 真实形态夹具替代「两键相同」夹具；③ 文档写清锚链与歧义口径（R4）；④ 同类调用点登记 #2736 不遗漏 | R1/R2/R4；#2736 |
| 10 | 诊断可见性 | 解析失败保持「查不到即空」，不引入新日志噪声；歧义场景由静态断言与文档口径守门（既有 `repairServiceTenantScope` 的共享租户告警不受影响） | D1；R2 负例 |

### Files（变更文件清单）

- `backend/handlers/merchant_name_resolve.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/staff_invite.go`
- `backend/handlers/merchant_name_resolve_2734_test.go`
- `scripts/verify-2734.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/2734/plan.md`
- `docs/evidence/2734/R1-users-me-tenant-name.txt`
- `docs/evidence/2734/R2-resolver-callers.txt`
- `docs/evidence/2734/R3-profile-render.txt`
- `docs/evidence/2734/R4-docs.txt`
- `docs/evidence/2734/evidence.json`
- `docs/evidence/2734/pre-ready-2734.json`

Model: DeepSeek V4.1 Flash 1017

