## Accepted Plan — #2686 [Bug] 收敛「tid==oid ⇒ 商户管理员」的前端镜像与 SyncOrganizations 门控

Tags: code:go code:js

Parent: #2384（人员/身份判定口径收口；本单承接 #2681 D4 排除的 4 处同根镜像）

**来源**：#2681 已把 `middleware.GetBusinessRole` 的判定顺序改为「IAM 关系角色 STAFF/WORKER 先于 `tid == oid` 兜底」
（fix `4f6093da1`，分支 `origin/issue-2681`，`status:ready` 未合入 develop）。本单收敛其 D4 明确排除的
4 处同根镜像（前端 3 处 + `SyncOrganizations` 越权门控 1 处）+ 2 处文档口径 + 1 处注释措辞。

### 根因（代码为据，2026-11-29 核对 origin/develop + origin/issue-2681）

| # | 位置 | 现状 | 后果 |
|---|---|---|---|
| M1 | `frontend-pc/src/App.jsx:264-274`（写 `localStorage.user_business_role`，驱动徽标 `App.jsx:686-691` 与全站 7 处 `user_business_role` 读取） | 前端**本地**重算：`else if (tid === oid) businessRole = 'merchant_admin'`，且 `roles.includes('namespace_admin')` 先判系统管理员；**不读**后端 `business_role`（`/users/me` 只有 `!name && !email` 时才调） | 商户直属员工（`tid == oid`、IAM 角色 STAFF）顶栏仍显示「管理员」，并看到仅商户管理员可见的入口 |
| M2 | `frontend-pc/src/pages/StaffManagement.jsx:66-76` | `setIsMerchantAdmin(info.tid && info.tid === info.oid)`（读 `user_info`） | 人员管理页的商户管理员分支对直属员工可见（与 #2679 的入口门控叠加放大） |
| M3 | `frontend-pc/src/pages/SiteManagement.jsx:69-80` | `const merchantAdmin = Boolean(info.tid && info.tid === info.oid)` | 网点管理页「平台代建商户」下拉判定错误 |
| M4 | `backend/handlers/iam_proxy.go:707-717`（`SyncOrganizations`） | `if tid != oid || tid == "" { 403 }`——把 `tid == oid` 当管理员凭据 | **后端越权面**：直属员工可通过路由层 `RequireSysPerm(organization:create)` 后直接触发机构同步（写 `sites`），与修正后的 `GetBusinessRole` 不一致 |
| C1 | `backend/handlers/warehouse.go:88-91` | 注释仍写「merchant_admin（tid == oid）不追加 org 过滤」 | 行为按 `business_role` 分支，仅措辞误导后续维护者 |
| D1 | `docs/spec/api/api.md:684-690` §2.6.3 | 权限写作「ADMIN, OWNER」 | 未记录 `business_role=merchant_admin` 门控口径 |
| D2 | `docs/spec/ui/ui.md:3879` | 「入口的显示判断复用 `StaffManagement.jsx` 的 `isMerchantAdmin`（`user_info.tid === oid`）」 | 文档把缺陷口径固化为规格 |

权威判据（#2681 后的 `middleware.GetBusinessRole`，`backend/middleware/iam.go:624-661`）：
`role/USER → customer`；`NAMESPACE_ADMIN 或 tid=="" → system_admin`；`oid == PLATFORM_ROOT_ORG_ID → platform_staff`；
**`role == STAFF/WORKER → site_member`**；`tid == oid → merchant_admin`；`role == ADMIN → site_admin`；其余 `site_member`。

### 变更点

**Phase A（后端越权面）**
1. `SyncOrganizations`：删除 `tid != oid || tid == ""` 推断，改为
   `middleware.GetBusinessRole(ctx) != middleware.BusinessRoleMerchantAdmin → 403 / 40300`（沿用既有错误码，不改文案）。
   路由层 `RequireSysPerm(SysPermOrganizationCreate)` 保持不变（双重门控：权限位 + 业务角色）。
2. 新增回归用例 `backend/handlers/iam_proxy_sync_role_2686_test.go`：
   `role=STAFF`+`tid==oid` → 403（develop 上的红样本）；`role=OWNER`+`tid==oid` → 200 且真实写 `sites`；
   `role=ADMIN`+`tid==oid` → 200（商户根组织管理员语义不变）；`tid != oid`（site_admin）→ 403；无 role → 403。
3. `iam_proxy_test.go` 现有 3 处 sync fixture 只注入 `tid/oid` 未注入 role → 补 `ContextKeyRole=OWNER`
   （**fixture 补角色，不是断言翻转**；它们验证的是同步行为，不是权限判定）。
4. `warehouse.go` 注释改为 `business_role` 口径（**仅注释，无行为变更**）。

**Phase B（前端单一真值）**
5. 新增 `frontend-pc/src/utils/businessRole.js`（唯一判据 + 可测纯函数）：
   `BUSINESS_ROLES`、`normalizeBusinessRole(raw, fallback='site_member')`、`isMerchantAdminRole(role)`、
   `businessRoleLabel(role)`（保持既有徽标文案：system_admin→命名空间管理员；merchant_admin/site_admin→管理员；
   repair_technician→维修师傅；其余→员工）、`readCachedBusinessRole()`、`writeCachedBusinessRole(role)`。
6. `App.jsx`：**删除本地 `tid === oid` 推断链**；初始值只读缓存（`readCachedBusinessRole()`，缺省 `site_member` 最小权限）；
   在 token 解析后**无条件** `GET /users/me`，以 `data.business_role` 为权威值覆盖 state 与 `localStorage`
   （失败时保留缓存值，**不**回退为本地推断）；徽标改走 `businessRoleLabel`。
7. `StaffManagement.jsx` / `SiteManagement.jsx`：`isMerchantAdmin` 改读 `readCachedBusinessRole() === 'merchant_admin'`
   （即 `isMerchantAdminRole(readCachedBusinessRole())`），不再自行比较 `tid/oid`。

**文档（前置）**：`docs/spec/api/api.md` §2.6.3 权限、`docs/spec/ui/ui.md` §3.28.1 入口判定口径同步。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 SyncOrganizations 改用 GetBusinessRole，直属员工被拒 | `backend/handlers/iam_proxy.go` `backend/handlers/iam_proxy_sync_role_2686_test.go` | `POST /api/iam/organizations/sync`（handler 直连 fake IAM） | ① `role=STAFF`+`tid==oid` ② `role=OWNER`+`tid==oid` ③ `role=ADMIN`+`tid==oid` ④ `tid != oid` ⑤ 无 role | backend（集成，一次性 PG） | ① 403/40300；② 200 且真实写 sites；③ 200；④ 403；⑤ 403；且 #2681 fix 在树内（依赖前置成立） | R1 |
| R2 既有 sync 用例不回归（fixture 补 role=OWNER） | `backend/handlers/iam_proxy_test.go` | `go test ./handlers -run 'SyncOrganizations'` | 既有 3 处 sync fixture（改名冲突/纠正/建站） | backend（集成，一次性 PG） | 3 个用例全 PASS、0 FAIL、0 SKIP（断言与期望值不变） | R2 |
| R3 warehouse 注释口径更正（无行为变更） | `backend/handlers/warehouse.go` | 静态（注释行） | — | backend | 注释不再出现「merchant_admin（tid == oid）」；改指 `business_role` | R3 |
| R4 文档口径同步（api.md §2.6.3 / ui.md §3.28.1） | `docs/spec/api/api.md` `docs/spec/ui/ui.md` | 文档小节 | 静态 | docs（core documents） | api.md 权限写 merchant_admin + `sys_perm organization:create`；ui.md 入口判定写 `user_business_role === merchant_admin`（来源 `GET /users/me` 的 `business_role`）；两处不再出现 `tid == oid` 判据 | R4 |
| R5 前端业务角色纯函数（可测边界） | `frontend-pc/src/utils/businessRole.js` `frontend-pc/src/utils/businessRole.test.js` | `node --test`（ESM） | 合法/非法/缺失值、徽标映射、merchant_admin 判定 | PC（frontend-pc） | 6 条用例全 PASS：normalize 兜底 site_member、未知值不升格管理员、徽标 5 类映射、isMerchantAdminRole 仅对 merchant_admin 为真 | R5 |
| R6 App.jsx 与两页消费单一真值（M1/M2/M3） | `frontend-pc/src/App.jsx` `frontend-pc/src/pages/StaffManagement.jsx` `frontend-pc/src/pages/SiteManagement.jsx` | 登录/刷新 bootstrap + 两个页面初始化 | 静态结构断言（UI 静态豁免见 D9） | PC（frontend-pc） | 三文件无 `tid === oid` 推断；App.jsx 无条件读 `/users/me` 的 `business_role` 并写缓存；两页 `isMerchantAdmin` 来自 `readCachedBusinessRole()`；徽标走 `businessRoleLabel` | R6 |
| R7 构建与 lint | `frontend-pc`（vite + eslint） | `npm run build` + `npx eslint` 变更文件 | 修后树 | PC（frontend-pc） | build exit 0；eslint 0 error；无 no-undef | R7 |

## G0 Golden Acceptance

| 行 | fixture | entry（生产入口） | artifact | 断言 | 负例 |
|---|---|---|---|---|---|
| R1 | 一次性 PG + 5 个 context fixture（分别注入 STAFF/OWNER/ADMIN/异 org/无 role 的 tid+oid）+ fake IAM 组织列表（merchant 根 + 1 子组织） | `bash scripts/verify-2686.sh r1 > docs/evidence/2686/R1-sync-gate.txt` | `docs/evidence/2686/R1-sync-gate.txt` | `DEP_2681_ANCESTOR=1` `SYNC_STAFF_403=1` `SYNC_OWNER_200=1` `SYNC_ROOT_ADMIN_200=1` `SYNC_SITE_ADMIN_403=1` `SYNC_NO_ROLE_403=1` `NO_TID_OID_GATE=1` `GO_TEST_EXIT=0` | STAFF+tid==oid 返回 200（即修复前越权路径）、OWNER 被误拒、source 仍含 `tid != oid` 门控 → FAIL |
| R2 | 既有 3 个 sync fixture（tenant=merchant 根，补 `ContextKeyRole=OWNER`） | `bash scripts/verify-2686.sh r2 > docs/evidence/2686/R2-sync-regression.txt` | `docs/evidence/2686/R2-sync-regression.txt` | `EXISTING_SYNC_CASES=3` `EXISTING_SYNC_FAIL=0` `EXISTING_SYNC_OK=1` | 任一既有 sync 用例 FAIL/SKIP，或改写了其断言期望值 → FAIL |
| R3 | 修后树 | `bash scripts/verify-2686.sh r3 > docs/evidence/2686/R3-warehouse-comment.txt` | `docs/evidence/2686/R3-warehouse-comment.txt` | `WAREHOUSE_COMMENT_NO_TID_OID=1` | 注释仍写「tid == oid」判据 → FAIL |
| R4 | 修后树（两份核心文档已同步） | `bash scripts/verify-2686.sh r4 > docs/evidence/2686/R4-docs-sync.txt` | `docs/evidence/2686/R4-docs-sync.txt` | `DOCS_NO_TID_OID=1` `APIDOC_MERCHANT_ADMIN_GATE=1` `UIDOC_SINGLE_TRUTH=1` | 任一文档仍以 `tid == oid` 作判据、或 api.md 未写 business_role 门控 → FAIL |
| R5 | `frontend-pc/src/utils/businessRole.test.js`（node:test，无 DOM） | `bash scripts/verify-2686.sh r5 > docs/evidence/2686/R5-business-role-util.txt` | `docs/evidence/2686/R5-business-role-util.txt` | `NODE_TEST_EXIT=0` `UTIL_CASES=6` `UTIL_FAIL=0` | 任一纯函数用例失败，或未知角色被 normalize 成 merchant_admin → FAIL |
| R6 | 修后树（App.jsx + 两页） | `bash scripts/verify-2686.sh r6 > docs/evidence/2686/R6-frontend-single-truth.txt` | `docs/evidence/2686/R6-frontend-single-truth.txt` | `FRONTEND_NO_TID_OID=1` `APP_READS_API_ROLE=1` `STAFF_USES_CACHED_ROLE=1` `SITE_USES_CACHED_ROLE=1` `BADGE_USES_UTIL=1` | 三文件仍含 `tid === oid` 推断、App.jsx 未读 `/users/me` 的 business_role、或两页未走缓存读 → FAIL |
| R7 | 修后树（frontend-pc 依赖已安装） | `bash scripts/verify-2686.sh r7 > docs/evidence/2686/R7-build-lint.txt` | `docs/evidence/2686/R7-build-lint.txt` | `BUILD_EXIT=0` `ESLINT_EXIT=0` `ESLINT_ERRORS=0` `NO_UNDEF=0` | build 失败、eslint error、或 no-undef → FAIL |

## Input Truth & Tool Preflight

| 项 | 真实输入（2026-11-29 核对） | 来源 |
|---|---|---|
| 后端权威判定 | `GetBusinessRole`（develop）为 `tid == oid → merchant_admin` 在 STAFF/WORKER 分支之前；#2681 已改为 STAFF/WORKER 先判 | `backend/middleware/iam.go:624-661`；`git show 4f6093da1 -- backend/middleware/iam.go` |
| 依赖状态 | #2681 `status:ready`（fix `4f6093da1` 在 `origin/issue-2681`，**不在 develop**） | `gh issue view 2681`；`git branch -r --contains 4f6093da1` |
| 前端镜像 | `App.jsx` 本地推导 businessRole；`StaffManagement.jsx:66-76`、`SiteManagement.jsx:69-80` 各自比较 `tid/oid`；`user_business_role` 全仓 7 处读取 | `grep -rn user_business_role frontend-pc/src` |
| 后端权威字段 | `GET /api/users/me`（`userOptionalAuth`）返回 `business_role = middleware.GetBusinessRole(ctx)` | `backend/main.go:813`；`backend/handlers/user_staff.go:1605` |
| 越权面 | 路由已挂 `RequireSysPerm(SysPermOrganizationCreate)`；handler 仍以 `tid == oid` 二次判定 | `backend/main.go:301`；`backend/handlers/iam_proxy.go:707-717` |
| 既有用例 | `iam_proxy_test.go` 有 3 处 sync router 只注入 `tenant/org/user`，未注入 role → 新门控下会 403 | `grep -n 'organizations/sync' backend/handlers/iam_proxy_test.go` |
| 测试库前置 | 一次性 PostgreSQL `127.0.0.1:15433`（`scripts/lib-2341-env.sh` 的 `require_pg`），`TUNELOOP_TEST_DB=tuneloop_test_2686`；**禁止**指向 dev 的 `jobmaster-postgres`；不可达 → 按 `input_gap` 回 Architect | `scripts/lib-2341-env.sh` |
| 前端工具前置 | `frontend-pc` 为 ESM（`"type": "module"`）；纯函数测试用 `node --test`（仓库既有 `src/utils/*.test.js` 同法）；构建 `npm run build`（vite）约 6-6.5 分钟 | `frontend-pc/package.json`；`src/utils/personnelQuery.test.js` |
| 重命令前置 | `go test ./handlers` / `npm run build` / `npx eslint` 经 `~/.config/opencode/scripts/heavy-run.sh` 的 host 锁 | `AGENTS.md`（#2651） |
| 工具盲区（披露） | ① 静态 grep 不能证明运行期徽标渲染 → R6 用源码结构断言并声明 UI 静态豁免（D9）；② 平台员工（`platform_staff`，`oid == PLATFORM_ROOT_ORG_ID`）前端无法本地判定 → 前端**不做**本地推断，一律取后端 `business_role`；③ 前端无 DOM 测试栈（无 vitest/testing-library），确定性逻辑以 `node:test` 纯函数覆盖 | 本表 + D1/D9 |
| 损坏输入拒绝规则 | 若树内不含 `4f6093da1`（#2681）→ R1 红绿不成立，脚本 `exit 1`，写 `root_cause: dependency_blocked` 回 holdon；若 `/users/me` 不再返回 `business_role` → 停止，按 `plan_gap` 回 Architect | 本文 + 脚本实现 |

## Decision Lock

- **D1 单一真值方向**：`business_role` 的唯一权威是后端 `middleware.GetBusinessRole`（经 `GET /users/me` 暴露）；
  前端**不再**用 `tid == oid`、`roles.includes('namespace_admin')` 等在本地推导商户管理员/系统管理员。
- **D2 过渡缓存策略（bootstrap）**：token 解析后先读 `localStorage.user_business_role`（`normalizeBusinessRole` 兜底
  `site_member`，最小权限），随后无条件 `GET /users/me` 以 `data.business_role` 覆盖 state 与缓存；
  API 失败时**保留缓存值**，禁止回退为本地推断（`merchant_admin` 不得由本地线索产生）。
- **D3 M4 门控语义**：`SyncOrganizations` 允许当且仅当 `GetBusinessRole(ctx) == merchant_admin`（并保留路由层
  `sys_perm organization:create`）；`system_admin` / `namespace_admin`（`tid==""`）与 `site_admin`/`site_member` 一律 403/40300，
  与修复前对非 `tid==oid` 账号的拒绝语义一致；**不改**错误码与文案，不新增权限位。
- **D4 warehouse 注释**：仅改措辞为 `business_role` 口径，不改任何查询分支（行为冻结）。
- **D5 既有 fixture 调整（非断言翻转）**：`iam_proxy_test.go` 3 处 sync 用例补 `ContextKeyRole=OWNER`；
  它们的断言（synced/conflicts/tenant 纠正）**全部保持不变**；新增的 5 个角色用例才是新合同。
- **D6 依赖 #2681（硬前置）**：`git merge-base --is-ancestor 4f6093da1 HEAD` 必须为真；worktree 从 `origin/develop`
  创建后 `git merge --no-ff origin/issue-2681`（或等其合入 develop 再开工）。缺失 → `/work` 必须 HOLD，
  禁止用 develop 的旧 `GetBusinessRole` 生成「STAFF 200」假红/假绿。
- **D7 范围冻结**：H5 / 微信小程序端的 `business_role` 消费、`DirectMemberManagement.jsx:29`（已读缓存，正确）不在本单；
  `MerchantManagement.jsx` 等其余 4 处 `user_business_role` 读取沿用缓存，**不新增**本地推断。
- **D8 文档同步（核心文档）**：`docs/spec/api/api.md` §2.6.3 与 `docs/spec/ui/ui.md` §3.28.1 必须与本单同批更新，
  且不得扩散到其它小节（见 Out of Scope）。`[Core Update Required]`。
- **D9 UI 行静态证据 Owner 豁免（UI static exemption）**：R6 为 UI 行，采用**源码结构断言**（静态证据），
  责任角色 architect（Owner）；本单不引入 DOM 渲染测试（仓库无 vitest/testing-library 栈），
  确定性逻辑由 R5 的 `node:test` 纯函数覆盖。
- **D10 分阶段 gate（不拆单的理由）**：Phase A（后端越权面）与 Phase B（前端单一真值）共享同一根因与同一权威判据，
  但验收面独立（R1–R4 vs R5–R7）；同一提交内分段取证，任一阶段红即整体 `rejected`；不拆单以免同一口径两份计划漂移。
- **D11 既有断言翻转**：`iam_proxy_test.go` 三处 fixture 补角色属"补前置"，不是期望值翻转；
  除此之外本单**无**既有断言需要翻转（前端无既有 `user_business_role` 断言测试）。

## Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 单一真值 | 同一句「tid==oid ⇒ 商户管理员」被复制 4 处，后端已修而前端与门控仍旧 | 前端删除本地推断改读后端 `business_role`；M4 改用 `GetBusinessRole` |
| 越权面 | 路由层权限位被当成唯一门控，handler 内再用结构特征推断角色 | D3 明确业务角色门控 + 权限位双条件；R1 负例覆盖 STAFF 越权 |
| 权威来源 | 前端以 JWT 结构特征推断业务角色（JWT 无 `business_role` claim） | D1/D2 改取 `GET /users/me`；JWT 只提供权限位与身份 |
| 失败降级 | 推断失败时默认 `site_member` 但成功路径仍按 `tid==oid` 升格 | D2：失败保留缓存、缓存缺失默认 `site_member`，永不本地升格 |
| 测试替身 | 既有 sync 用例只注入 tid/oid，等于替生产补了"管理员"身份 | D5 显式补 `role=OWNER`；新增 5 角色用例区分语义 |
| 文档固化 | ui.md 把缺陷口径（`user_info.tid === oid`）写成规格 | D8 同步 api.md/ui.md，R4 断言 `tid == oid` 文档消失 |
| 同类扫描 | 修一处不扫同族 → 另外 3 处继续误判 | M1/M2/M3/M4 同批修；R6 静态断言三文件无 `tid === oid` |
| 依赖顺序 | 直接用 develop 的旧 `GetBusinessRole` 会让「STAFF 403」永远红 | D6 硬前置 #2681（`4f6093da1` ancestor 断言进 R1） |
| 可测边界 | 「徽标显示管理员」不可机械判定 | 抽出 `businessRoleLabel`/`normalizeBusinessRole` 纯函数，R5 `node:test` 覆盖 |

## Out of Scope

- H5（`frontend-mobile`）与微信小程序端的业务角色徽标/门控（本单只做 PC）。
- `DirectMemberManagement.jsx` / `MerchantManagement.jsx` 等既有 `user_business_role` 读取点（已读缓存，语义正确）。
- 后端 `GetBusinessRole` 本身（#2681 的责任面）；本单只消费其结果。
- `SyncOrganizations` 的同步算法、冲突处理与迁移（#2671/#2455 合同），本单只改门控判定。
- 新增 API、新权限位、错误码文案变更。
- `docs/spec/*` 中与「tid==oid / business_role」无关的其它小节。
- 预生产/生产部署与真机复核（ops/发布侧）。

### Dependencies

**依赖**: #2681
（说明：该单为 `status:ready`，其 fix 提交必须在工作树内；缺失则 `/work` 必须 HOLD，不得以 develop 旧判据取证。）

### Workload

- Size: L
- Basis: 9 个实现/测试/文档文件（2 后端 + 1 注释 + 5 前端含 1 新增 util 与 1 新增测试文件 + 2 核心文档）+ 1 个证据脚本 + 7 个证据产物 + evidence.json + gate 报告；跨前后端与文档；无 migration、无跨仓依赖；重命令为 1 条定向 Go 测试 + 1 次 vite 构建
- Confidence: medium（前端 bootstrap 改动需注意「API 未返回时不升格」；后端门控语义需在 #2681 之上取证）

### Files

- `backend/handlers/iam_proxy.go`
- `backend/handlers/iam_proxy_sync_role_2686_test.go`
- `backend/handlers/iam_proxy_test.go`
- `backend/handlers/warehouse.go`
- `frontend-pc/src/utils/businessRole.js`
- `frontend-pc/src/utils/businessRole.test.js`
- `frontend-pc/src/App.jsx`
- `frontend-pc/src/pages/StaffManagement.jsx`
- `frontend-pc/src/pages/SiteManagement.jsx`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `scripts/verify-2686.sh`
- `docs/evidence/2686/plan.md`
- `docs/evidence/2686/claim-base.json`
- `docs/evidence/2686/R1-sync-gate.txt`
- `docs/evidence/2686/R2-sync-regression.txt`
- `docs/evidence/2686/R3-warehouse-comment.txt`
- `docs/evidence/2686/R4-docs-sync.txt`
- `docs/evidence/2686/R5-business-role-util.txt`
- `docs/evidence/2686/R6-frontend-single-truth.txt`
- `docs/evidence/2686/R7-build-lint.txt`
- `docs/evidence/2686/evidence.json`
- `docs/evidence/2686/pre-ready-2686.json`

## Core Update

`[Core Update Required]`

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §2.6.3「同步 IAM 组织」 | 权限写「ADMIN, OWNER」，未提业务角色门控 | 改为「`business_role=merchant_admin` 且持有 `sys_perm organization:create`；`tid == oid` 不再作为管理员判据（见 #2686）」 | M4 改变了授权判据，API 文档是契约来源 |
| `docs/spec/ui/ui.md` §3.28.1「人员管理入口（/staff）」 | 写「入口的显示判断复用 `StaffManagement.jsx` 的 `isMerchantAdmin`（`user_info.tid === oid`）」 | 改为「`isMerchantAdmin = (user_business_role === 'merchant_admin')`，其值来自 `GET /users/me` 的 `business_role`（#2686）」 | 该句把缺陷口径固化为规格，必须随实现改正 |

## Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | integration | Go handler + 一次性 PostgreSQL + fake IAM；5 个角色 fixture（含红样本） |
| R2 | regression | 既有 3 个 sync 用例（仅补 `role=OWNER` 前置） |
| R3 | static | 注释措辞断言 |
| R4 | static | 两份核心文档口径断言 |
| R5 | unit | `node --test` 纯函数用例（无 DOM） |
| R6 | static | 前端源码结构断言（Owner 静态豁免见 D9） |
| R7 | build | `npm run build` + `npx eslint` |

### Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2686.sh r1 > docs/evidence/2686/R1-sync-gate.txt` | `docs/evidence/2686/R1-sync-gate.txt` | exit 0 且含 DEP_2681_ANCESTOR=1 SYNC_STAFF_403=1 SYNC_OWNER_200=1 SYNC_ROOT_ADMIN_200=1 SYNC_SITE_ADMIN_403=1 SYNC_NO_ROLE_403=1 NO_TID_OID_GATE=1 GO_TEST_EXIT=0 | PASS | STAFF 返回 200（越权）、OWNER 被误拒、或源码仍含 tid != oid 门控 → FAIL | dev |
| R2 | `bash scripts/verify-2686.sh r2 > docs/evidence/2686/R2-sync-regression.txt` | `docs/evidence/2686/R2-sync-regression.txt` | exit 0 且含 EXISTING_SYNC_CASES=3 EXISTING_SYNC_FAIL=0 EXISTING_SYNC_OK=1 | PASS | 任一既有 sync 用例 FAIL 或 SKIP → FAIL | dev |
| R3 | `bash scripts/verify-2686.sh r3 > docs/evidence/2686/R3-warehouse-comment.txt` | `docs/evidence/2686/R3-warehouse-comment.txt` | exit 0 且含 WAREHOUSE_COMMENT_NO_TID_OID=1 | PASS | 注释仍以 tid == oid 判定 merchant_admin → FAIL | dev |
| R4 | `bash scripts/verify-2686.sh r4 > docs/evidence/2686/R4-docs-sync.txt` | `docs/evidence/2686/R4-docs-sync.txt` | exit 0 且含 DOCS_NO_TID_OID=1 APIDOC_MERCHANT_ADMIN_GATE=1 UIDOC_SINGLE_TRUTH=1 | PASS | 文档仍写 tid == oid 判据，或 api.md 未记录 business_role 门控 → FAIL | dev |
| R5 | `bash scripts/verify-2686.sh r5 > docs/evidence/2686/R5-business-role-util.txt` | `docs/evidence/2686/R5-business-role-util.txt` | exit 0 且含 NODE_TEST_EXIT=0 UTIL_CASES=6 UTIL_FAIL=0 | PASS | 未知角色被升格为 merchant_admin 或任一用例失败 → FAIL | dev |
| R6 | `bash scripts/verify-2686.sh r6 > docs/evidence/2686/R6-frontend-single-truth.txt` | `docs/evidence/2686/R6-frontend-single-truth.txt` | exit 0 且含 FRONTEND_NO_TID_OID=1 APP_READS_API_ROLE=1 STAFF_USES_CACHED_ROLE=1 SITE_USES_CACHED_ROLE=1 BADGE_USES_UTIL=1 | PASS | 三文件仍含 tid === oid 推断、App.jsx 未读 business_role、或两页未走缓存读 → FAIL | dev |
| R7 | `bash scripts/verify-2686.sh r7 > docs/evidence/2686/R7-build-lint.txt` | `docs/evidence/2686/R7-build-lint.txt` | exit 0 且含 BUILD_EXIT=0 ESLINT_EXIT=0 ESLINT_ERRORS=0 NO_UNDEF=0 | PASS | build 失败、eslint error、或 no-undef → FAIL | dev |

## Artifact Provenance

- 全部产物首行：`# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`
  （三个 token 必须逐字出现：`# build=1.0.` / `# commit=` / `# dirty=false`）
- `evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$`（`build` 含 fix 提交短码；`commit` = 最新 `fix(issue-2686)` 提交；`dirty=false`）
- 产物清单（与 Evidence Contract 一一对应）：
  - `docs/evidence/2686/R1-sync-gate.txt`
  - `docs/evidence/2686/R2-sync-regression.txt`
  - `docs/evidence/2686/R3-warehouse-comment.txt`
  - `docs/evidence/2686/R4-docs-sync.txt`
  - `docs/evidence/2686/R5-business-role-util.txt`
  - `docs/evidence/2686/R6-frontend-single-truth.txt`
  - `docs/evidence/2686/R7-build-lint.txt`
- `docs/evidence/2686/evidence.json`：`schema_version=1`、`issue=2686`、每行 `pass=true`/`exit=0`、
  `plan_sha256` = `docs/evidence/2686/plan.md` 的 sha256
- 证据必须在 fix 提交之后重新生成（禁止只改 `evidence.json` 元数据）

---
*Model: DeepSeek V4.1 Flash 1017*

