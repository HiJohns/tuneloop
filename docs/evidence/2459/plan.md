## Accepted Plan — #2459 v6（商户改名先写 IAM + 平台与商户自助**双通道** + namespace 内唯一 + 半态一致性）｜Rev.6（G0 R19–R21 与矩阵/合同同义 + R14 22 行 + 结构锚点对齐 #2546）

> **Rev.6.1（2026-11-29，实施期补登，不改任何验收口径）**：Rev.6 的 `### Files` 漏登了 R12 断言翻转的承载文件
> `backend/handlers/merchant_ownership_2546_test.go`（`TestUpdateMerchantCombinedFields_2546` 的 name 断言翻转），
> 本轮补登该文件并在「语义变更：被翻转的既有断言」表补一行；矩阵 / G0 / Evidence Contract 行与 22 行口径**完全不变**。
>
> **Rev.6.2（2026-11-29，实施期补登，不改任何验收口径）**：`### Files` 补登 `docs/evidence/2459/summary.md`
> （Work Summary 的持久化副本，与 Issue 评论同源；此前未登记导致 `--changed-files` 可绕开 P6），并同步刷新其内容到 Rev.6.1 口径。
>
> **Rev.6 说明（修 #2459 v5 plan_gap 5 项 + 结构锚点漂移）**：
> ① **Gap 1（阻塞）G0 R20 整行替换**为「self 通道跨商户拒绝」（`R20-self-cross-tenant.txt`、`STATUS=403`/`CODE=40301`/`IAM_CALLS=0`）；删除旧稿「IAM 全 namespace 分页 / `R20-iam-pagination.txt` / `PAGINATION_USED` / `FETCHED_ALL`」——分页语义已由 **R18** 覆盖。
> ② **Gap 2（阻塞）G0 R21 整行替换**为「半态一致性（admin 失败不回滚名称）」（`R21-half-state.txt`、`NAME_UPDATED=1`/`IAM_NAME_MATCH=1`）；删除旧稿「同名冲突 / `R21-conflict.txt` / `CONFLICT=409`」——冲突语义已由 **R13/R17** 覆盖。
> ③ **Gap 3（阻塞）**：R14 的 `REBUILT_ROWS` 在**矩阵 / G0 / Evidence Contract / `scripts/verify-2459.sh r14` 四处**统一为 **22**（覆盖 `R1–R22`，22 份 artifact 必须在 fix commit 之后重生成）；负例改为 `<22`。
> ④ **Gap 4（非阻塞）G0 R19 entry 改为真实路由**，并把 `ROUTE_MIDDLEWARE` 拆成两个可判定 token：`ROUTE_REGISTERED=1`（`backend/main.go` 注册行断言，precedent #2586 `backend/instrument_route_guard_2586_test.go`）+ `MW_EXECUTED=1`（真实 `ExplicitTenantScope` + `RequireSysPerm(SysPermOrganizationView=10)` 执行：无 bit 10 的 actor 命中 `403/40303` 且 `IAM_CALLS=0`）。**JWT 校验（`IAMInterceptor`）不在 R19 覆盖范围**，由既有 `backend/middleware/iam_interceptor_test.go` + 部署侧回执覆盖 → 写入 **D15**，禁止把 handler 直调结果冒充中间件证据。
> ⑤ **Gap 5（非阻塞）**：矩阵 R10 期望由「三项」改为**四项**（IAM 优先 / 镜像 / 失败不落库 / **502 错误映射**），与 G0 R10 及合同 `DOC_TOKENS=4` 同义。
> ⑥ **结构锚点对齐 #2546（必需，否则计划不可执行）**：`UpdateMerchant` 已在 #2546 重写为「普通字段 `map Updates` + 独立 `transferMerchantOwnership`」，**不再有 `db.Save`**。Rev.6 把变更点 1 重写为与该结构一致的**有序写入**（预检 → IAM 改名 → 单次普通字段 UPDATE → 所有权转让），并修正背景表行号；D14 半态语义据此定义。
> ⑦ **D16（新增）**：服务凭据升级的授权条件**按通道**判定（平台路由 = 本地 `SysPermTenantUpdate=8`；self 路由 = 已校验 `business_role=merchant_admin` 且 `jwt.oid == merchant.org_id`）——否则商户管理员（无 bit 8）在 self 通道被 IAM 403 后既不能升级也无法改名，双通道之一不可达。
> ⑧ **`scripts/verify-2459.sh` 需新增 `r19`–`r22` 子命令**（现存脚本仅 `r1..r18`），否则 R19–R22 合同命令不可执行。

> **v5 说明（修 G1/G2/G3/G5）**：
> ① **G1 R12 口径统一为 v4 语义**（平台/系统管理员改名 → `200`；**IAM 先改**；`merchants.name` 同步）；负例翻转为「仍按 v3 门控返回 `403/40301` → FAIL」；商户管理员负例经测试路由的真实 `RequireSysPerm(8)` 产生 `40303`；
> ② **G2**：G0 增 R19–R22 四行（fixture / entry / artifact / assertions / negative），R22 标 `evidence_type: static` + Owner 豁免（D6）；
> ③ **G3**：Workload/Basis 口径更新（新增 `PUT /api/merchant/self` 路由与 `MerchantProfile.jsx`，证据行 22）。

> **v4 说明（修 Round 2 审计阻断项 A/B）**：
> - **阻断项 A（可达性）**：v3 的 D7 只放行 `merchant_admin`，而路由 `PUT /merchants/:id` 要求 `SysPermTenantUpdate=8`（商户管理员 sys_perm 只有 bit 10–29）→ **actor 交集为空，改名在生产不可达**。Owner 2026-11-25 裁定：**平台管理员与商户管理员都应能改名** → v4 改为双通道：平台/系统管理员走既有 `PUT /merchants/:id`（bit 8），商户管理员走新增 `PUT /api/merchant/self`（自己组织绑定）。
> - **阻断项 B（半态漂移）**：IAM 改名成功后若所有权补偿分支早退会跳过本地写入 → IAM 名=B、本地名=A。v4 新增 D14：**IAM 改名成功即先持久化 `merchants.name`**，所有权事务失败不得回滚名称（响应显式说明）。
> - 受影响的既有断言已在下文「语义变更：被翻转的既有断言」登记（R12 由「平台管理员 403」翻转为「平台管理员 200」）。

> **v3 说明（回应 Investigation Packet + 审计 Round 1）**：
> ① **R2 状态码**：IAM 失败默认分支由 `500` 改为 **`502`**（`code=50000`），与 #2457（`site.go:687-692`）逐字同构，满足 Issue 期望 3「与 #2457 对齐」；负例补 `STATUS=500 → FAIL`（D11）。
> ② **R13 验收扩面**：新增 R15（跨商户重名，`LIST_AUTH=service`）、R16（SelfOnly 用户令牌不得再触发 502）、R17（本地 `merchants` 兜底）、R18（IAM 组织列表分页取全 + 既有调用方回归）——审计阻断项 A 的 4 条建议全部登记为矩阵行。
> ③ **### Files** 补齐 `backend/services/iam_client.go` 与 `backend/services/iam_client_list_orgs_pagination_2459_test.go`（P6 需要）。
> ④ 新增 **D10/D11/D12**（预检读列表一律服务凭据 / 默认 502 / 预检失败 fail-closed）。
> ⑤ 所有 artifact 必须在新 fix commit 之后**重生成**（v3 口径为 18 行；Rev.6 起统一为 22 行），禁止只改 `build` 字段。

> **v2 变更（采纳 2026-11-24 Plan Gap + Owner 裁定）**：
> ① **Gap 1**：原 R12「预生产改名回执（运维执行）」从 `Verification Matrix / Evidence Contract / G0 / Files` **移出**，改为 `### Deployment-side Follow-ups`；
> ② **Gap 2 / Owner O1=A**：前置 #2457 先审后合并；合并前允许 stacked base（`--base origin/issue-2457`）开发，**合并顺序 #2457 → #2459**，最终证据在合并后的 develop 基线重跑；
> ③ **Owner O3**：商户名在 **namespace 内唯一**（tuneloop 预检 409）；改名权限按 D7 双通道执行；
> ④ 新增 R12（权限门控）、R13（命名空间唯一预检）、R14（gate 读校验）。R1–R11 语义不变。

### 背景与现状核对（代码为据，行号按 `origin/develop` 现状）

| 事实 | 位置 |
|---|---|
| `UpdateMerchant` 把 `input.Name` 直接塞进普通字段 `updates` map，随后单次 `db.Model(...).Updates(updates)` 落库，**全程无 IAM 组织改名** | `backend/handlers/merchant.go:580-582`、`:601-611` |
| 所有权转让在普通字段之后**独立**执行（`transferMerchantOwnership`；IAM 失败 → `502/50200`；非类型化错误仍回 `502/50200`）——#2546 已落地，`db.Save` 不复存在 | `backend/handlers/merchant.go:612-668` |
| 函数内对 `admin_uid` 只判 `null`/空 → `40002`，比较在本地 `users.id` 空间 | `backend/handlers/merchant.go:614-640` |
| `merchants.org_id` 为 NOT NULL，直接对应 IAM 组织 | `backend/models/models.go:1054-1057` |
| IAM 侧 `PUT /api/v1/organizations/:id` 已存在（可改 `name`） | `beaconiam/cmd/api/main.go:286`、`internal/handler/org_handler.go:586-646` |
| #2457 已合入：`UpdateOrganizationName` / `UpdateOrganizationNameWithToken` 可用，错误映射为 40301 / 40400 / 40900 / 502（`code=50000`） | `backend/services/iam_client.go:589-649`、`backend/handlers/site.go:650-697` |
| 当前 `ListOrganizations` / `ListOrganizationsWithToken` **均为单页** `page_size=1000`（无 `total` 翻页） | `backend/services/iam_client.go:483`、`:543` |
| 下游展示依赖商户名（员工上下文「商户/组织名 + 网点名」） | #2455 需求 2 |

与 #2457 同模式；本单**复用** #2457 引入的 `UpdateOrganizationName*` 客户端方法，不另写 HTTP 调用。

### 变更点

1. `backend/handlers/merchant.go`：抽出 `updateMerchantNameCore(c, db, merchant, requestedName, allowServiceEscalation) (status, code, message, err)`，`UpdateMerchant` 与新增 `UpdateSelfMerchant` 共用。`UpdateMerchant` 的写入顺序改为（对齐 #2546 结构，**禁止回退到 `db.Save`**）：
   1. **归一与短路**：`origName := merchant.Name`；`newName := strings.TrimSpace(input.Name)`；`newName == ""` → **不改名、不写 name 字段、返回 200**（D2/R7）；`newName == origName` → 跳过 IAM（R3）。
   2. **权限门控（D7）**：路由层 `RequireSysPerm(SysPermTenantUpdate=8)` 保证平台/系统管理员可达；handler 内**跨商户**（`merchant_admin` 且 `jwt.oid != merchant.OrgID`）→ `403/40301`（R12 负例）。
   3. **namespace 内唯一预检（D10/D12）**：名称变化时用**服务凭据** `ListOrganizations()`（Rev.6 起按 `total` 翻页取全，`iamOrgListPageSize=1000`、`iamOrgListMaxPages=100`）列出同 namespace 组织，排除自身 `org_id` 后按 `lower(trim(name))` 比较；命中 → `409/40900`「商户名在命名空间内已存在」，**不调 IAM 改名、不写本地**（R13/R15/R16/R18）。IAM 列表取不到时用本地 `merchants` 兜底（R17）；两者都失败 → **fail-closed** 5xx 且不改名（D12）。
   4. **IAM 改名（D4/D11/D16）**：`UpdateOrganizationNameWithToken(userToken, merchant.OrgID, newName)`；`ErrIAMForbidden` 且 `allowServiceEscalation` → 服务凭据 `UpdateOrganizationName(...)` 重试一次并记日志（R4）。失败映射与 #2457 逐字对齐：403→`403/40301`、404→`404/40400`、409→`409/40900`、其它→**`502/50000`**（D11，R2/R5/R6）；失败时**不执行任何本地写入**（含 `phone`/`address`/`admin_uid`，D3）。
   5. **IAM 成功 → 单次普通字段 UPDATE**：把已校验的 `updates`（含 `updates["name"] = newName`）一次性 `db.Model(&models.Merchant{}).Where("id = ? AND tenant_id = ?", ...).Updates(updates)` 落库（D14：名称先持久化）；本地失败 → `500/50000` + 「IAM 已改名，本地同步失败，请重试」（同名重试幂等）。
   6. **再转让所有权**（沿用 #2546 顺序）：转让失败 → 名称**不回滚**，响应文案明确「名称已更新，管理员变更失败：…」（D14，R21）。
2. **新增 self 通道（D13/D16）**：`backend/handlers/merchant.go` 新增 `UpdateSelfMerchant`（`PUT /api/merchant/self`），按 `jwt.oid` 定位商户（`merchants.org_id = jwt.oid`）后调用同一 `updateMerchantNameCore(..., allowServiceEscalation = 已校验的 self 归属)`；`backend/main.go` 注册 `authRequired.PUT("/merchant/self", middleware.ExplicitTenantScope(), middleware.RequireSysPerm(middleware.SysPermOrganizationView), merchantHandler.UpdateSelfMerchant)`。路由层（`RequireSysPerm(10)` 真实执行）与注册行均在 R19 断言。
3. `backend/services/site_name_drift.go`（由 #2457 创建）：新增 `ComputeMerchantNameDrift(local []MerchantNameRef, iam []OrgNameRef) []DriftRow`，复用同一比较核心（同一循环/同一 `DriftRow`），不复制第二套比对逻辑。
4. `backend/main.go`：`--site-name-drift` 报告同时输出 `MERCHANT_DRIFT` 段（仍为只读 dry-run）。
5. `backend/services/iam_client.go`：`ListOrganizations` / `ListOrganizationsWithToken` 按 `total` 翻页取全（`iamOrgListPageSize=1000`、`iamOrgListMaxPages=100`，超限即报错不静默截断），既有调用方（`SyncOrganizations`、预检）行为不变（R18）。
6. 测试：`backend/handlers/merchant_update_iam_first_2459_test.go`（fake IAM，R1–R7 + R12 权限 + R13/R15/R16/R17 预检）、`backend/handlers/merchant_self_route_2459_test.go`（R19/R20：真实 `ExplicitTenantScope` + `RequireSysPerm(10)` 测试路由 + `main.go` 注册行断言）、`backend/services/merchant_name_drift_2459_test.go`（R9）、`backend/services/iam_client_list_orgs_pagination_2459_test.go`（R18）。
7. **前端入口**：新增 `frontend-pc/src/pages/merchant/MerchantProfile.jsx`（`/merchant/profile`，`sysPermBits:[10]`）+ `App.jsx` 路由与菜单项 + `services/api.js` 的 `merchantApi.updateSelf`；平台管理员沿用既有 `MerchantManagement.jsx`。
8. **文档**：`docs/spec/api/api.md`（L6590 起 `PUT /api/merchants/:id`）补「名称变更先写 IAM 组织名；`merchants.name` 是 IAM 组织名镜像；IAM 失败不落库；IAM 其它失败 → 502」；新增 `PUT /api/merchant/self` 段落与两通道权限表述（R10）。
9. **IAM 侧唯一性缺口（跟随跟踪）**：beaconiam `UpdateOrg` 无重名校验、也无 `(namespace_id, lower(name))` 唯一索引 → tuneloop 预检只能覆盖常规路径（并发仍可绕过）。按 Owner O3，已另立 `HiJohns/beaconiam#501`（幂等迁移 + 唯一索引 + 冲突 409），本单不阻塞但必须跟踪。
10. **验证脚本**：`scripts/verify-2459.sh` 由 `r1..r18` 扩到 `r1..r22`；`r14` 的 `REBUILT_ROWS` 期望与统计统一为 22。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| 改名 IAM 优先 | `backend/handlers/merchant.go` | `PUT /api/merchants/:id` | name 变化、IAM 200 | 后端 | IAM 先调用且 body 为新名，随后本地改名 | R1 |
| IAM 失败不落库 | `backend/handlers/merchant.go` | 同上 | IAM 500 且同时请求 `admin_uid` | 后端 | 返回 **502 / code=50000**（与 #2457 默认分支同构，D11）；`merchants.name` 与 `admin_uid` 均未变 | R2 |
| 同名幂等 | `backend/handlers/merchant.go` | 同上 | name 未变、phone 变化 | 后端 | IAM 0 次；phone 落库 | R3 |
| 403 服务凭据升级 | `backend/handlers/merchant.go` | 同上 | 用户 token 403、服务凭据 200 | 后端 | IAM 调用 2 次、第二次非用户 token、最终 200 | R4 |
| IAM 重名映射 | `backend/handlers/merchant.go` | 同上 | IAM 409 | 后端 | 409/40900；本地不变 | R5 |
| IAM 组织不存在 | `backend/handlers/merchant.go` | 同上 | IAM 404 | 后端 | 404/40400；本地不变 | R6 |
| 空名称兼容 | `backend/handlers/merchant.go` | 同上 | name 为 `""` 或空白 | 后端 | 不改名、返回 200、IAM 0 次 | R7 |
| 复用客户端 | `backend/handlers/merchant.go` | grep | — | 后端 | 引用 `UpdateOrganizationName` 系列；无新增裸 http 请求 | R8 |
| 商户漂移清单 | `backend/services/site_name_drift.go` | 单元测试 | 2 条不一致 / 0 条 | 后端 | 2 行（org_id + 两侧名）/ 0 行 | R9 |
| 文档同步 | `docs/spec/api/api.md` | grep | — | 文档 | 含 IAM 优先、镜像、失败不落库、502 错误映射**四项** | R10 |
| 构建与静态检查 | `backend` | `go build ./...` + `go vet` | — | 后端 | exit 0 | R11 |
| 平台/系统管理员可改名（v4 翻转） | `backend/handlers/merchant.go`、`backend/main.go` | `PUT /api/merchants/:id` | 系统级角色发起 `name` 变更；另：商户管理员 actor 走同一路由（真实 `RequireSysPerm(8)`） | 后端 | 平台管理员：`200`；IAM 先改；`merchants.name` 同步。商户管理员：`403/40303`、`IAM_CALLS=0` | R12 |
| 商户管理员自助改名（真实路由 + 真实中间件） | `backend/handlers/merchant.go`、`backend/main.go` | `PUT /api/merchant/self` | `business_role=merchant_admin` 且 `jwt.oid=自身 org` | 后端 | `200`；`IAM_CALLS=1`；`ORDER=iam_before_local`；`ROUTE_REGISTERED=1`；`MW_EXECUTED=1`（JWT 校验不在本行覆盖，D15） | R19 |
| self 通道跨商户拒绝 | `backend/handlers/merchant.go`、`backend/main.go` | `PUT /api/merchant/self` | `jwt.oid != 目标 org`（或 body 尝试指定他人组织） | 后端 | `403/40301`；`IAM_CALLS=0` | R20 |
| 半态一致性（admin 失败不回滚名称） | `backend/handlers/merchant.go` | `PUT /api/merchants/:id` | IAM 改名成功 + 所有权转让（`admin_uid`）失败 | 后端 | `merchants.name` = 新名；IAM 名一致；响应文案含「名称已更新」 | R21 |
| 前端接线（静态） | `frontend-pc/src/App.jsx`、`frontend-pc/src/pages/merchant/MerchantProfile.jsx`、`frontend-pc/src/services/api.js` | 路由/菜单/API 调用 | — | PC | `ROUTE_OK=1`、`MENU_BIT=10`、`API_CALL=1`（evidence_type: static，Owner 豁免 D6；浏览器走 ops follow-up） | R22 |
| 命名空间内商户名唯一预检（同商户） | `backend/handlers/merchant.go` | 同上 | 同 namespace 已有组织用该名（大小写/空白不同） | 后端 | `409/40900`；IAM 改名 0 次；本地不变；列表读取 `LIST_AUTH=service` | R13 |
| 跨商户重名必须拦截（用户令牌不可见对方） | `backend/handlers/merchant.go`、`backend/handlers/merchant_update_iam_first_2459_test.go` | 同上 | 商户管理员令牌只能看到本商户子树（模拟 IAM `GetVisibilityScope`）；另一商户已用该名 | 后端 | `409/40900`；`CROSS_MERCHANT=1`；`IAM_CALLS=0`；`LIST_AUTH=service` | R15 |
| SelfOnly 用户令牌不得阻断改名 | `backend/handlers/merchant.go` | 同上 | 用户令牌读组织列表返回 403（SelfOnly） | 后端 | `STATUS=200`；`SELF_ONLY=1`；`LIST_AUTH=service`；不出现 502 | R16 |
| 本地跨商户兜底 | `backend/handlers/merchant.go` | 同上 | fake IAM 列表漏掉重名组织（模拟 IAM 不可用/漏项），本地 `merchants` 有同名 | 后端 | `409/40900`；`LOCAL_CONFLICT=1`；`IAM_CALLS=0` | R17 |
| IAM 组织列表分页取全 + 既有调用方回归 | `backend/services/iam_client.go`、`backend/services/iam_client_list_orgs_pagination_2459_test.go` | 单元测试 | namespace 组织数 > 单页上限（1002 条） | 后端 | `PAGES=2`、`TOTAL_ORGS=1002`；既有 `ListOrganizations`/`ListOrganizationsWithToken` 调用方（`SyncOrganizations`、预检）行为不变 | R18 |
| gate 四源一致 + 全量套件（读校验） | `docs/evidence/2459/pre-ready-2459.json`、`docs/evidence/2459/plan.md` | `/work` 以 `--full-gate-cmd` 跑一次 pre-ready（`cd backend && go test ./handlers -count=1 -timeout 15m` 与 `./services`），随后 `plan-source.sh --issue 2459` | 修后树（干净） | 后端 | gate `result=PASS` 且含 `FULL_SUITE_EXIT=0 FAIL_COUNT=0 PANIC_COUNT=0`（P5 不得为 N/A）；`PLAN_SOURCE: PASS`；`REBUILT_ROWS=22`（R1–R22 全部为新 fix commit 生成） | R14 |

## Bug Reflection Matrix

| # | 缺陷面 | 触发条件 | 根因 | 修复点 | 覆盖行 | 负例断言 |
|---|---|---|---|---|---|---|
| B1 | 商户改名后 IAM 组织名陈旧 | 任何商户改名 | UpdateMerchant 不回写 IAM | 变更点 1 | R1 | 只在本地改名 → R1 失败 |
| B2 | IAM 失败仍落库（含 admin_uid 半更新） | IAM 5xx | 无 IAM 分支 | 变更点 1 错误映射 | R2 | 返回 5xx 但本地已变 → R2 失败 |
| B3 | 同名保存触发无谓 IAM 调用 | 原样保存表单 | 无同名短路 | 变更点 1 同一名分支 | R3 | IAM 被调用 → R3 失败 |
| B4 | 商户管理员被 IAM 403 卡死 | 操作者 IAM 角色不足 | 无降级策略 | 变更点 1 服务凭据升级（D16） | R4 | 403 直接失败 → R4 失败 |
| B5 | IAM 重名被当 500 | 目标名已存在 | 无 409 映射 | 变更点 1 错误映射 | R5 | 500 → R5 失败 |
| B6 | IAM 组织缺失被静默忽略 | 数据不一致（org_id 指向已删组织） | 无 404 分支 | 变更点 1 错误映射 | R6 | 200 且本地改名 → R6 失败 |
| B7 | 空名称把商户名清空 | 前端部分更新 | 未定义空值语义 | 变更点 1 空名分支 | R7 | IAM 收到空名 → R7 失败 |
| B8 | 网点/商户两处各写一套 IAM 调用 | 并行开发 | 无共享客户端方法 | 变更点 1 复用 #2457 方法 | R8 | 出现第二套裸 http 请求 → R8 失败 |
| B9 | 商户名漂移不可见 | 存量数据 | 报告只覆盖网点 | 变更点 3/4 | R9 | 2 条输入返回 0 行 → R9 失败 |
| B10 | 文档仍写「只改本地」/ 缺 502 口径 | 后续实现回退 | 语义未落文档 | 变更点 8 | R10 | 缺 IAM 优先或 502 表述 → R10 失败 |
| B11 | **跨商户同名被放行**（审计 Round 1 阻断项 A） | 商户管理员改名 | 预检用调用者令牌 → IAM `ListOrgs` 按 `GetVisibilityScope` 裁剪，只看到本商户子树 | 变更点 1 预检令牌（D10） | R15 | 跨商户 200 → R15 失败 |
| B12 | 预检在 SelfOnly 角色下 502 卡死改名 | 用户令牌读列表 403 | 预检失败未降级/未改用服务凭据 | 变更点 1 预检令牌（D10） | R16 | `STATUS=502` → R16 失败 |
| B13 | IAM 列表漏项时重名放行 | IAM 不可用/分页漏组织 | 无本地兜底 | 变更点 1 本地兜底（D12） | R17 | 200 → R17 失败 |
| B14 | 组织数超单页时预检不完整 | namespace > 1000 组织 | 单页 `page_size=1000` 无翻页 | 变更点 5 分页 | R18 | 只取 1000 → R18 失败 |
| B15 | IAM 5xx 语义与 #2457 不一致（500 vs 502） | IAM 改名失败 | 默认分支各自实现 | 变更点 1 错误映射（D11） | R2 | `STATUS=500` → R2 失败 |
| B16 | **self 通道成为绕过跨商户边界的后门** | 商户管理员指定他人组织 | 只按 `jwt.oid` 定位而未拒绝 body/路径指定 | 变更点 2（D13） | R20 | `STATUS=200` → R20 失败 |
| B17 | IAM 改名成功但所有权失败时名称回滚（半态） | 所有权转让失败 | 名称与所有权同一事务/同一早退分支 | 变更点 1 步骤 5/6（D14） | R21 | 名称被回滚 → R21 失败 |
| B18 | 路由注册了但中间件没挂（40303 失效） | 新路由接线 | 只看 handler 单测 | 变更点 2 + 变更点 10 | R19 | `ROUTE_REGISTERED=0` 或 `MW_EXECUTED=0` → R19 失败 |

## Input Truth & Tool Preflight

- **Source of truth**：IAM `organizations.name`；`merchants.name` 与 `sites.name` 同为镜像（与 #2457 D1 一致）。
- **差异核对**：`grep -rn 'updates\["name"\]\|merchant.Name = \|merchants.name' backend --include=*.go` 确认写 `merchants.name` 只有 `UpdateMerchant`（`merchant.go:580-582`）与 `CreateMerchant`（建时同步）；`grep -rn 'db.Save' backend/handlers/merchant.go` 必须为空（#2546 后已无 `Save` 回写，禁止引入）。
- **损坏输入拒绝**：空白 name = 不改名（保持现状，避免部分更新清空商户名）；OrgID 缺失 → 400/40002。
- **工具盲区**：fake IAM 验证不了真实 IAM 的完整可见性算法 → 本单**用 fake 模拟两种真实形态**（用户令牌只见本商户子树 / SelfOnly 403），并以 `LIST_AUTH` 断言预检实际用的凭据；**JWT 签名校验不在 R19 覆盖**（D15），真实 IAM 的最终行为由 `### Deployment-side Follow-ups` 预生产回执覆盖。
- **预检数据源基线**：`ListOrganizations()` 必须按 `total` 翻页取全（`iamOrgListPageSize=1000`、`iamOrgListMaxPages=100`），单页 `page_size=1000` 会在组织数超限时漏项（当前 `iam_client.go:483`/`:543` 即单页）。
- **脚手架 dry-run**：`bash scripts/verify-2459.sh`（无参数）先打印 `usage: <r1..r22>`；`r19`–`r22` 未实现前返回非 0，禁止把空产物当 PASS。

## 语义变更：被翻转的既有断言（AGENTS.md §语义变更强制）

| 位置 | 旧断言 | 新断言 | 理由 |
|---|---|---|---|
| 矩阵 R12 | 平台/系统管理员改名 → `403/40301`（仅商户管理员可改） | `200` + IAM 先改 | Owner 2026-11-25 裁定「平台与商户自助都可以改名」 |
| `backend/handlers/merchant_update_iam_first_2459_test.go`（R12 用例） | 断言平台管理员 403 | 断言平台管理员 200；商户管理员 `PUT /merchants/:id` → `403/40303`（真实 `RequireSysPerm(8)` 拦截，`IAM_CALLS=0`） | 同上；同时覆盖「商户管理员必须走 self 路由」 |
| `backend/handlers/merchant_ownership_2546_test.go`（`TestUpdateMerchantCombinedFields_2546`） | 同批提交 `{"name":"N2-2546","phone":…,"admin_uid":…}` 且断言 `NAME_PERSISTED=1` | 去掉 `name`（名称语义由 R1/R12 覆盖），改为断言「名称未被本请求改动 + 普通字段只写一次本地」 | R12 翻转后商户管理员不得经 `/merchants/:id` 改名，旧断言与新语义相反 |
| `docs/spec/api/api.md` 权限表述 | 仅商户管理员可改 | 平台管理员（`tenant_update`）+ 商户管理员（self，`organization_view`） | 同上 |
| 矩阵 R2 / G0 R2 / 合同 R2 | 断言 `STATUS=500` | 断言 `STATUS=502` 且 `CODE=50000` | 与 #2457 默认分支逐字同构（D11） |
| `scripts/verify-2459.sh r14` | `REBUILT_ROWS` 期望 18 | 期望 **22**（`R1–R22`） | Rev.6 起证据行为 22 条 |

## Decision Lock

| ID | 项 | 裁定 | authority |
|---|---|---|---|
| D1 | `merchants.name` 语义 | IAM `organizations.name` 的本地镜像，写路径 IAM 优先（与 #2457 D1 同口径） | target_semantics |
| D2 | 空名称 | **不改名、返回 200**（部分更新兼容）；与 #2457 的网点 D5（400）不同，理由是该接口按字段可选更新 | target_semantics |
| D3 | 失败原子性 | IAM 失败 → 不执行任何本地写入（含 `phone`/`address`/`admin_uid`），不做半更新 | target_semantics |
| D4 | 权限降级 | 用户 token 403 且**本通道已授权**（见 D16）→ 服务凭据重试一次并记日志（同 #2457 D3） | target_semantics |
| D5 | 复用边界 | 复用 #2457 的 `UpdateOrganizationName*`，禁止新写 HTTP 调用 | target_semantics |
| D6 | 运维行位置 + R22 证据形态（Owner 批准 Gap 1/G2） | 「预生产改名回执」不作为矩阵行，执行转入 `[Ops-Followup of #2459]`（`waitForConfirm`，无 `status:*`）；PC 前端接线行 R22 采用 `evidence_type: static` 结构断言（Owner 豁免，浏览器验证走 ops follow-up） | owner_approved |
| D7 | 改名权限（Owner 2026-11-25 二次裁定） | **双通道**：① 平台/系统管理员经 `PUT /merchants/:id`（`SysPermTenantUpdate=8`）可改名；② 商户管理员经 `PUT /api/merchant/self`（`business_role=merchant_admin` 且 `jwt.oid == merchants.org_id`）可改**自己**商户名；跨商户一律 403 | owner_approved |
| D13 | self 通道路由 | 新增 `PUT /api/merchant/self`：`authRequired` + `ExplicitTenantScope` + `RequireSysPerm(10)`（`organization_view`，商户管理员持有），handler 内再校验 `business_role` 与 `jwt.oid == 商户 org`；两通道共用同一改名核心 `updateMerchantNameCore`（IAM 优先 + 唯一预检 + 错误映射） | target_semantics |
| D14 | 半态一致性（阻断项 B） | IAM 改名成功后**立即**随普通字段单次 UPDATE 持久化 `merchants.name`，再处理所有权转让；转让失败 → 名称**不回滚**，响应 `403/502` 但文案明确「名称已更新，管理员变更失败：…」 | target_semantics |
| D8 | namespace 内唯一（Owner O3） | tuneloop 侧按 `lower(trim(name))` + 同 namespace 组织列表预检 → 409/40900；IAM 侧缺 DB 唯一索引 → 已另立 `HiJohns/beaconiam#501`（不阻塞本单） | owner_approved |
| D9 | 前置落地方式（Owner O1=A / O4） | #2457 先审后合并（**已 done 并合入 develop**）；本单直接以 `origin/develop` 为基线，合并顺序 #2457 → #2459 | owner_approved |
| D10 | 预检读列表的凭据 | **一律服务凭据（namespace 级）**：`ListOrganizations()`（内部分页取全）；用户令牌**只**用于真正的改名 PUT（D7 权限判定仍在 IAM）。禁止用调用者令牌读预检列表（会被 `GetVisibilityScope` 裁剪） | target_semantics（审计 Round 1 阻断项 A） |
| D11 | IAM 改名失败的默认错误映射 | IAM 非 403/404/409 的失败 → **502 Bad Gateway + code=50000**（与 #2457 `site.go:687-692` 同构），message 记录 IAM 原始错误；**禁止**返回 500（Issue 期望 3「不透传 500」） | target_semantics |
| D12 | 预检失败语义 | **fail-closed**：本地兜底与 IAM 列表均失败 → 5xx 且**不改名**（不降级放行）；IAM 列表失败但本地兜底命中 → 409（不放行） | target_semantics |
| D15 | G0 行归属 + R19 中间件覆盖边界（Rev.6） | 同一语义只允许一处主证：`R19 = self 通道真实路由/中间件`、`R20 = self 跨商户拒绝`、`R21 = 半态一致性`、分页 = `R18`、同名冲突 = `R13/R17`。R19 的 `MW_EXECUTED=1` 指真实 `ExplicitTenantScope` + `RequireSysPerm(10)` 执行（负例 actor 无 bit 10 → `403/40303`），**不含 JWT 签名校验**（`IAMInterceptor` 由既有 `backend/middleware/iam_interceptor_test.go` 与部署侧回执覆盖）；禁止用 handler 直调结果冒充中间件证据 | target_semantics |
| D16 | 服务凭据升级的授权条件（Rev.6） | 升级按通道判定：平台路由 → 本地 `SysPermTenantUpdate=8` 位已通过；self 路由 → handler 已校验 `business_role=merchant_admin` 且 `jwt.oid == merchant.org_id`。满足才允许服务凭据重试一次；不满足 → 直接按 403/40301 返回 | target_semantics |

## Out of Scope

- 不改 `CreateMerchant`/`DeleteMerchant`；不改 IAM（beaconiam）代码。
- 不做商户倒闭/合并等批量迁移；不做 `merchants.name` 多语言/别名。
- 存量商户名漂移的实际修改（Owner 已授权方向 IAM→本地）由 ops 在预生产执行 → `### Deployment-side Follow-ups`，代码只出只读清单。
- 网点侧改名（#2457）与唯一约束/UI（#2455）不在本单。
- R22 的浏览器端交互验证不在本单（`evidence_type: static` + Owner 豁免 D6，真机/浏览器走 ops follow-up）。

## G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 商户 `org_id=ORG1` 旧名 A，请求 B | `PUT /api/merchants/:id` | `docs/evidence/2459/R1-iam-first.txt` | IAM 1 次、body `{"name":"B"}`；本地 name=B | IAM 0 次 → FAIL |
| R2 | 同上 + `admin_uid` 同时变更，IAM 500 | 同上 | `docs/evidence/2459/R2-iam-fail.txt` | `STATUS=502`；`CODE=50000`；`LOCAL_UNCHANGED=1`；name 与 admin_uid 均未变 | `STATUS=500` 或任一字段被改 → FAIL |
| R3 | 请求 name=A、phone 变更 | 同上 | `docs/evidence/2459/R3-idempotent.txt` | IAM 0 次；phone 已更新 | IAM 被调 → FAIL |
| R4 | 用户 token 403、服务凭据 200 | 同上 | `docs/evidence/2459/R4-escalate.txt` | IAM 2 次；`ESCALATED=1`；200 | 返回 403 → FAIL |
| R5 | IAM 409 | 同上 | `docs/evidence/2459/R5-conflict.txt` | 409/40900；本地不变 | 500 → FAIL |
| R6 | IAM 404 | 同上 | `docs/evidence/2459/R6-not-found.txt` | 404/40400；本地不变 | 200 → FAIL |
| R7 | name=`""` 与 `"   "` | 同上 | `docs/evidence/2459/R7-empty-name.txt` | 200；IAM 0 次；name 仍 A | 商户名被清空 → FAIL |
| R8 | 源码 grep | grep | `docs/evidence/2459/R8-reuse.txt` | 命中 `UpdateOrganizationNameWithToken` 与 `UpdateOrganizationName(`；无 `UpdateOrganizationName` 之外的裸 http 调用 | 出现第二套实现 → FAIL |
| R9 | 商户 2 条不一致 + 0 条一致 | `services` 单测 | `docs/evidence/2459/R9-drift.txt` | 不一致组 2 行、一致组 0 行 | 2 条输入 0 行 → FAIL |
| R10 | `docs/spec/api/api.md` | grep | `docs/evidence/2459/R10-doc.txt` | 命中「先更新 IAM」「镜像」「不落库」与 **502 错误映射** 四项（`DOC_TOKENS=4`） | 少于 4 项 → FAIL |
| R11 | HEAD 源码 | build/vet | `docs/evidence/2459/R11-build.txt` | `go build ./...` 与 `go vet ./handlers ./services` 均 exit 0 | 非 0 → FAIL |
| R12 | 平台管理员 actor（`business_role=system_admin`）+ body `{name:"新名"}`；另：商户管理员 actor 走同一路由（真实 `RequireSysPerm(8)`） | `PUT /api/merchants/:id` | `docs/evidence/2459/R12-perm.txt` | 平台管理员：`STATUS=200`、`IAM_CALLS=1`、`ORDER=iam_before_local`、`DB_NAME=新名`；商户管理员：`STATUS=403`、`CODE=40303`、`IAM_CALLS=0`、`MERCHANT_ADMIN_40303=1` | 平台管理员仍 403/40301（v3 门控未翻）、或商户管理员能改名 → 任一即 FAIL |
| R13 | 同 namespace 已有组织名 `卡丹萨`；商户当前 `旧名`；body `{name:" 卡丹萨 "}` | 同上 | `docs/evidence/2459/R13-unique.txt` | `STATUS=409`、`CODE=40900`、`IAM_CALLS=0`、`DB_NAME` 不变、`LIST_AUTH=service` | 改成功或 IAM 被调 → FAIL |
| R14 | 修后干净树 + `--full-gate-cmd` 产出的 gate 报告 + 22 份 artifact | 读校验（`plan-source.sh` + gate 解析） | `docs/evidence/2459/R14-gate.txt` | `FULL_SUITE_EXIT=0`、`FAIL_COUNT=0`、`PANIC_COUNT=0`、`PLAN_SOURCE=PASS`、`GATE_PLAN_SHA_MATCH=1`、`P5!=NA`、`REBUILT_ROWS=22` | P5=NA、sha 不一致或 `REBUILT_ROWS<22` → FAIL |
| R15 | 商户管理员令牌仅可见本商户；另一商户已用名 `卡丹萨` | 同上 | `docs/evidence/2459/R15-cross-merchant.txt` | `STATUS=409`、`CODE=40900`、`IAM_CALLS=0`、`CROSS_MERCHANT=1`、`LIST_AUTH=service` | `STATUS=200`（跨商户被放行）→ FAIL |
| R16 | 用户令牌读组织列表 403（SelfOnly） | 同上 | `docs/evidence/2459/R16-self-only.txt` | `STATUS=200`、`SELF_ONLY=1`、`LIST_AUTH=service` | `STATUS=502` → FAIL |
| R17 | fake IAM 列表漏项 + 本地 `merchants` 同名 | 同上 | `docs/evidence/2459/R17-local-conflict.txt` | `STATUS=409`、`CODE=40900`、`LOCAL_CONFLICT=1`、`IAM_CALLS=0` | `STATUS=200` → FAIL |
| R18 | namespace 组织 1002 条（两页） | `services` 单测（`ListOrganizations`） | `docs/evidence/2459/R18-pagination.txt` | `PAGES=2`、`TOTAL_ORGS=1002`；既有调用方回归 PASS | 只取首页（1000）→ FAIL |
| R19 | 商户管理员 actor + body `{name:"新名"}`；负例 actor 无 bit 10 | `PUT /api/merchant/self`（真实路由：`backend/main.go` 注册行断言 + 测试路由挂真实 `ExplicitTenantScope` + `RequireSysPerm(10)`） | `docs/evidence/2459/R19-self-route.txt` | `STATUS=200`、`IAM_CALLS=1`、`ORDER=iam_before_local`、`ROUTE_REGISTERED=1`、`MW_EXECUTED=1` | 无 bit 10 actor 被放行、`ROUTE_REGISTERED=0` 或 `MW_EXECUTED=0` → FAIL |
| R20 | 商户管理员（`jwt.oid=自身 org`）经 self 通道请求改名为另一商户已用名；跨商户（`jwt.oid != 目标 org`）请求同名 | `PUT /api/merchant/self` | `docs/evidence/2459/R20-self-cross-tenant.txt` | `STATUS=403`、`CODE=40301`、`IAM_CALLS=0` | `STATUS=200` → FAIL |
| R21 | IAM 改名成功 + `admin_uid` 补偿分支失败 | `PUT /api/merchants/:id` | `docs/evidence/2459/R21-half-state.txt` | `NAME_UPDATED=1`、`IAM_NAME_MATCH=1`、响应文案含「名称已更新」 | 名称被回滚（`merchants.name` 仍为旧名）→ FAIL |
| R22 | PC 商户资料页接线（static + Owner 豁免 D6） | `bash scripts/verify-2459.sh r22` | `docs/evidence/2459/R22-frontend-wiring.txt` | `ROUTE_OK=1`、`MENU_BIT=10`、`API_CALL=1` | 缺接线 → FAIL |

## Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2459.sh r1` | docs/evidence/2459/R1-iam-first.txt | exit 0；含 `IAM_CALLS=1` 与 `ORDER=iam_before_local` | PASS | IAM 0 次 → FAIL | dev |
| R2 | `bash scripts/verify-2459.sh r2` | docs/evidence/2459/R2-iam-fail.txt | exit 0；含 `STATUS=502`、`CODE=50000` 与 `LOCAL_UNCHANGED=1` | PASS | `STATUS=500` 或本地被改 → FAIL | dev |
| R3 | `bash scripts/verify-2459.sh r3` | docs/evidence/2459/R3-idempotent.txt | exit 0；含 `IAM_CALLS=0` 与 `PHONE=updated` | PASS | IAM 被调 → FAIL | dev |
| R4 | `bash scripts/verify-2459.sh r4` | docs/evidence/2459/R4-escalate.txt | exit 0；含 `IAM_CALLS=2` 与 `ESCALATED=1` | PASS | 未重试 → FAIL | dev |
| R5 | `bash scripts/verify-2459.sh r5` | docs/evidence/2459/R5-conflict.txt | exit 0；含 `STATUS=409` 与 `CODE=40900` | PASS | 500 → FAIL | dev |
| R6 | `bash scripts/verify-2459.sh r6` | docs/evidence/2459/R6-not-found.txt | exit 0；含 `STATUS=404` 与 `CODE=40400` | PASS | 200 → FAIL | dev |
| R7 | `bash scripts/verify-2459.sh r7` | docs/evidence/2459/R7-empty-name.txt | exit 0；含 `IAM_CALLS=0` 与 `NAME=unchanged` | PASS | 名称被清空 → FAIL | dev |
| R8 | `bash scripts/verify-2459.sh r8` | docs/evidence/2459/R8-reuse.txt | exit 0；含 `REUSE_HITS=2` 与 `NEW_HTTP=0` | PASS | 新写 HTTP → FAIL | dev |
| R9 | `bash scripts/verify-2459.sh r9` | docs/evidence/2459/R9-drift.txt | exit 0；含 `MERCHANT_DRIFT_ROWS=2` 与 `MERCHANT_DRIFT_EMPTY=0` | PASS | 计数不符 → FAIL | dev |
| R10 | `bash scripts/verify-2459.sh r10` | docs/evidence/2459/R10-doc.txt | exit 0；含 `DOC_TOKENS=4` | PASS | 少于 4 → FAIL | dev |
| R11 | `bash scripts/verify-2459.sh r11` | docs/evidence/2459/R11-build.txt | exit 0；含 `BUILD_OK` 与 `VET_OK` | PASS | 构建失败 → FAIL | dev |
| R12 | `bash scripts/verify-2459.sh r12` | docs/evidence/2459/R12-perm.txt | exit 0 且含 `STATUS=200` `IAM_CALLS=1` `ORDER=iam_before_local` `DB_NAME=新名` `MERCHANT_ADMIN_40303=1` | PASS（5 项 token） | 平台管理员仍 403 / 商户管理员可改名 → FAIL | dev |
| R13 | `bash scripts/verify-2459.sh r13` | docs/evidence/2459/R13-unique.txt | exit 0；含 `STATUS=409`、`CODE=40900`、`IAM_CALLS=0` | PASS | `STATUS=200` → FAIL | dev |
| R14 | `bash scripts/verify-2459.sh r14` | docs/evidence/2459/R14-gate.txt | exit 0；含 `FULL_SUITE_EXIT=0`、`PLAN_SOURCE=PASS`、`REBUILT_ROWS=22` | PASS | `P5=NA`、sha 不一致或 `REBUILT_ROWS<22` → FAIL | dev |
| R15 | `bash scripts/verify-2459.sh r15` | docs/evidence/2459/R15-cross-merchant.txt | exit 0；含 `CROSS_MERCHANT=1`、`STATUS=409`、`LIST_AUTH=service` | PASS | `STATUS=200` → FAIL | dev |
| R16 | `bash scripts/verify-2459.sh r16` | docs/evidence/2459/R16-self-only.txt | exit 0；含 `SELF_ONLY=1`、`STATUS=200`、`LIST_AUTH=service` | PASS | `STATUS=502` → FAIL | dev |
| R17 | `bash scripts/verify-2459.sh r17` | docs/evidence/2459/R17-local-conflict.txt | exit 0；含 `LOCAL_CONFLICT=1`、`STATUS=409`、`IAM_CALLS=0` | PASS | `STATUS=200` → FAIL | dev |
| R18 | `bash scripts/verify-2459.sh r18` | docs/evidence/2459/R18-pagination.txt | exit 0；含 `PAGES=2`、`TOTAL_ORGS=1002` | PASS | `TOTAL_ORGS=1000` → FAIL | dev |
| R19 | `bash scripts/verify-2459.sh r19` | docs/evidence/2459/R19-self-route.txt | exit 0；含 `STATUS=200`、`ROUTE_REGISTERED=1`、`MW_EXECUTED=1`、`IAM_CALLS=1` | PASS | 路由未注册（`ROUTE_REGISTERED=0`）、中间件未执行（`MW_EXECUTED=0`）或无 bit 10 actor 被放行 → FAIL | dev |
| R20 | `bash scripts/verify-2459.sh r20` | docs/evidence/2459/R20-self-cross-tenant.txt | exit 0；含 `STATUS=403`、`CODE=40301`、`IAM_CALLS=0` | PASS | `STATUS=200` → FAIL | dev |
| R21 | `bash scripts/verify-2459.sh r21` | docs/evidence/2459/R21-half-state.txt | exit 0；含 `NAME_UPDATED=1`、`IAM_NAME_MATCH=1` | PASS | 名称被回滚 → FAIL | dev |
| R22 | `bash scripts/verify-2459.sh r22` | docs/evidence/2459/R22-frontend-wiring.txt | exit 0；含 `ROUTE_OK=1`、`MENU_BIT=10`、`API_CALL=1` | PASS | 缺接线 → FAIL | dev |

## Artifact Provenance

- R1–R11（脚本生成，首行 provenance）：写 `# build=1.0.<短码>`、`# commit=<40 位 sha>`、`# dirty=false` 三个字段（`git rev-parse --short=8 HEAD` + `git rev-parse HEAD` + `git status --porcelain`），同一 provenance 写入 `docs/evidence/2459/evidence.json`。
  - docs/evidence/2459/R1-iam-first.txt
  - docs/evidence/2459/R2-iam-fail.txt
  - docs/evidence/2459/R3-idempotent.txt
  - docs/evidence/2459/R4-escalate.txt
  - docs/evidence/2459/R5-conflict.txt
  - docs/evidence/2459/R6-not-found.txt
  - docs/evidence/2459/R7-empty-name.txt
  - docs/evidence/2459/R8-reuse.txt
  - docs/evidence/2459/R9-drift.txt
  - docs/evidence/2459/R10-doc.txt
  - docs/evidence/2459/R11-build.txt
- R12/R13/R14（脚本生成，规则同 R1–R11）：`docs/evidence/2459/R12-perm.txt`、`docs/evidence/2459/R13-unique.txt`、`docs/evidence/2459/R14-gate.txt`，首行同样写 `# build=1.0.<短码> # commit=<40 位 sha> # dirty=false`。
- R15–R22（脚本生成，规则同 R1–R11）：`docs/evidence/2459/R15-cross-merchant.txt`、`docs/evidence/2459/R16-self-only.txt`、`docs/evidence/2459/R17-local-conflict.txt`、`docs/evidence/2459/R18-pagination.txt`、`docs/evidence/2459/R19-self-route.txt`、`docs/evidence/2459/R20-self-cross-tenant.txt`、`docs/evidence/2459/R21-half-state.txt`、`docs/evidence/2459/R22-frontend-wiring.txt`，首行同样写 `# build=1.0.<短码> # commit=<40 位 sha> # dirty=false`。
- `docs/evidence/2459/evidence.json` 的 `build` 字段须匹配 `evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$`。

## Dependencies

- #2457

### 依赖与关联说明（非硬依赖）

- **前置 #2457（Owner O1=A / O4）**：已 `status:done` 并合入 `origin/develop`；`UpdateOrganizationName*` 已在 `backend/services/iam_client.go:589-649` 可用。落地校验：`git merge-base --is-ancestor origin/issue-2457 origin/develop` 且 `grep -q 'func.*UpdateOrganizationName' backend/services/iam_client.go`。
- **下游 #2455**（员工上下文显示商户/组织名）消费 `merchants.name` 镜像语义。
- **beaconiam 唯一索引**：按 D8 已在 `HiJohns/beaconiam#501` 立项（`(namespace_id, lower(name))` 唯一索引 + `UpdateOrg`/`Create` 409 校验；含迁移 fail-fast 与启动断言）。本单只做客户端预检，不阻塞。

### Deployment-side Follow-ups（部署侧，不计入矩阵）

| 待办 | 责任人 | 前置 | 验收 |
|---|---|---|---|
| 预生产改名回执（原 R12） | ops / Owner | 本单合入并部署；beaconiam `UpdateOrg` 可用 | 回执列出「旧名 → 新名」、IAM 组织名与 `merchants.name` 一致、namespace 内无重复；`RESULT: PASS`；由 `[Ops-Followup of #2459]`（`waitForConfirm`）承载 |
| PC 商户资料页浏览器验证（R22 的运行时补充） | ops | 本单合入并部署 | 商户管理员登录 → `/merchant/profile` 改名成功、菜单可见；回执含截图与版本号 |
| 存量商户名漂移只读清单核对 | ops | 本单 `--site-name-drift` 的 `MERCHANT_DRIFT` 段 | 清单与实际一致；改名由 Owner 授权后执行 |

### Workload

- Size: L
- Basis: 1 个 handler 改造（权限门控 + 三路预检：本地兜底 / IAM 全 namespace / 分页取全）+ 1 个 IAM client 分页抽取（含既有调用方回归）+ 1 个漂移函数扩展 + 1 篇接口文档 + 4 个测试文件 + 1 个验证脚本（`r1..r22`）+ **22 条证据行（R1–R22）**；新增 1 条路由 `PUT /api/merchant/self` + 1 个前端页 `MerchantProfile.jsx`；无 migration。
- Confidence: medium（#2546 已重写 `UpdateMerchant` 写入路径，Rev.6 按其实际结构重排顺序；R19/R20 的中间件证据形态按 D15 收窄为「注册行 + 真实中间件执行」，JWT 校验不在 R19 覆盖）

### Files（变更文件清单）

- `backend/handlers/merchant.go`
- `backend/services/site_name_drift.go`
- `backend/services/iam_client.go`
- `backend/services/iam_client_list_orgs_pagination_2459_test.go`
- `backend/main.go`
- `backend/handlers/merchant_update_iam_first_2459_test.go`
- `backend/handlers/merchant_self_route_2459_test.go`
- `backend/handlers/merchant_ownership_2546_test.go`
- `frontend-pc/src/pages/merchant/MerchantProfile.jsx`
- `frontend-pc/src/App.jsx`
- `frontend-pc/src/services/api.js`
- `backend/services/merchant_name_drift_2459_test.go`
- `scripts/verify-2459.sh`
- `docs/spec/api/api.md`
- `docs/evidence/2459/R1-iam-first.txt`
- `docs/evidence/2459/R2-iam-fail.txt`
- `docs/evidence/2459/R3-idempotent.txt`
- `docs/evidence/2459/R4-escalate.txt`
- `docs/evidence/2459/R5-conflict.txt`
- `docs/evidence/2459/R6-not-found.txt`
- `docs/evidence/2459/R7-empty-name.txt`
- `docs/evidence/2459/R8-reuse.txt`
- `docs/evidence/2459/R9-drift.txt`
- `docs/evidence/2459/R10-doc.txt`
- `docs/evidence/2459/R11-build.txt`
- `docs/evidence/2459/R12-perm.txt`
- `docs/evidence/2459/R13-unique.txt`
- `docs/evidence/2459/R14-gate.txt`
- `docs/evidence/2459/R15-cross-merchant.txt`
- `docs/evidence/2459/R16-self-only.txt`
- `docs/evidence/2459/R17-local-conflict.txt`
- `docs/evidence/2459/R18-pagination.txt`
- `docs/evidence/2459/R19-self-route.txt`
- `docs/evidence/2459/R20-self-cross-tenant.txt`
- `docs/evidence/2459/R21-half-state.txt`
- `docs/evidence/2459/R22-frontend-wiring.txt`
- `docs/evidence/2459/pre-ready-2459.json`
- `docs/evidence/2459/summary.md`
- `docs/evidence/2459/plan.md`
- `docs/evidence/2459/evidence.json`

*Model: DeepSeek V4.1 Flash 1017*



