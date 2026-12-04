## Accepted Plan — #2971 IAM 账户操作面收口：`PUT /api/iam/users/:id` 门控 + `search`/`lookup` 隔离 (Rev 1)

**Tags**: code:go, api-contract, doc, security

### 0. 结论与范围

**Follow-up 事实核对（逐条可复现，见 §1）**：#2958 收口了 `POST /api/iam/users`（建号），但同一
`authRequired` 组内的相邻账户操作端点仍是裸奔：

| 端点 | 注册（`backend/main.go`） | 实现 | 现状 |
|------|--------------------------|------|------|
| `PUT /api/iam/users/:id` | `:319`（**无中间件**） | `iam_proxy.go:580 UpdateIAMUser` | 无任何门控：可改 name/email/phone/**password**，且以**服务端 IAM 客户端凭据**调 `iamClient.UpdateUser`（`iam_proxy.go:611,621`）——IAM 侧看不到调用方身份，`site_admin`（bit15-17）甚至 `site_member`（无位图）都能改任意用户的邮箱/密码 |
| `GET /api/iam/users/search` | `:314`（**无中间件**） | `iam_proxy.go:129 SearchUsers` | `db := database.GetDB()`（`iam_proxy.go:160`，**无 ctx、无租户过滤**）+ 注释明写 "across all tenants" → 任意登录员工可按关键字枚举**全平台** name/email/phone |
| `GET /api/iam/users/lookup` | `:313`（**无中间件**） | `iam_proxy.go:38 LookupUser` | 无门控；且 `fmt.Sprintf("%s/api/v1/users/lookup?email=%s", h.baseURL, identifier)`（`:49`）**未做 URL 转义** → `identifier` 含 `&` 时参数被截断 |

对照：同组 `:318` `POST /api/iam/users/sync` 有 `RequireSysPerm(SysPermUserCreate)`、`:317` 有
`RequireSysPerm(SysPermOrganizationCreate)`；#2934/#2958 已收口的创建面有 handler 内严格判定。

**本单唯一判定（handler 内，早于任何 IAM 调用 / DB 写）**：

```
# 写面（PUT /api/iam/users/:id）
iamUpdateUserDenied(ctx) =
      (business_role ∈ {system_admin, platform_staff})       → 否（系统级角色豁免，#1964 口径）
  或  (business_role == site_admin)                          → 是
  或  (sys_perm & (1<<18 user:update) == 0)                  → 是   # 位图缺失 fail-closed

# 读面（search / lookup）
iamAccountReadDenied(ctx) = business_role ∉ {merchant_admin, system_admin, platform_staff}
```

命中 → `403` + code `40301` + 固定中文「仅商户管理员可操作用户账户，请提交申请」+ `data.need_apply=true`。

**为什么写面要「业务角色 + 位图」两个条件（缺一即漏）**：

| 调用方（生产形态） | `sys_perm` | 仅业务角色谓词 | 仅 `RequireSysPerm(bit18)` | 本单判据 |
|---|---|---|---|---|
| `site_admin` | bit 15-17（**无 18**） | 拦 ✅ | 拦 ✅ | 拦 ✅ |
| `site_member` | **无 sys_perm（=0）** | 放行 ❌ | **放行**（`sys_perm==0` legacy 直通，`permissions.go:136-142`） | 拦 ✅ |
| `merchant_admin` | bit 10-29（含 18） | 放行 | 放行 | 放行 |
| `system_admin` / `platform_staff` | 位图不确定（`namespace_admin` 为 15-19） | 放行 | 可能误拦 ❌ | 放行（#1964 系统级豁免） |

**本单不做**：不改 beaconiam（IAM）语义；不改全局 `RequireSysPerm` / `RequireCusPerm` 的 `sys_perm==0`
直通（`docs/spec/permissions.md:272` 保持）；不动 #2934/#2958 已收口的创建面；不改前端（见
`## Out of Scope`：三个端点均无活跃 UI 调用方，PC 侧 `updateIAMUser` 仅 `StaffEdit.jsx` 在**首步
`PUT /api/users/:id` 已 403** 后才可能触达）。

**为什么单 Issue、不拆分**：这是**同一条权限规则**（#2934「网点管理员不得直接操作用户账户，只能申请」）
在 API 层的**同一处缺口群**；拆开会让「改号/改密」与「检索」两条路径停留在不同批次，权限边界继续可绕过
（本单正是上一轮同样缺口分流而来）。改动集中在 1 个产品文件 + 1 个新测试文件 + 3 个既有测试的 actor
适配，见 `### Workload`（L：>5 文件 / 触碰 API 契约）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对，可在仓库内复现） |
|----|------------------|
| 端点注册权威（唯一） | `backend/main.go:313` `GET /api/iam/users/lookup`、`:314` `GET /api/iam/users/search`、`:315` `POST /api/iam/users`（#2958 已收口）、`:318` `POST /api/iam/users/sync`（有 `RequireSysPerm`）、`:319` `PUT /api/iam/users/:id`；全部位于 `authRequired` 组（`main.go:298-302`：`IAMInterceptor` + `NoCache` + `AuditLogger` + `RequirePasswordNotForceChange`） |
| 端点清单（Method 完整路径，可校验） | `PUT /api/iam/users/:id`、`GET /api/iam/users/search`、`GET /api/iam/users/lookup`、`POST /api/iam/users`；`bash scripts/api-endpoint-check.sh --check tmp/ep-2971.txt` → `OK=4 UNKNOWN=0 TOTAL=4` |
| 角色判定权威 | `middleware.GetBusinessRole`（`backend/middleware/iam.go:624`）：`role==""` 或 `USER` → `customer`；`NAMESPACE_ADMIN` / `tid==""` / functional_roles 含 `namespace_admin` → `system_admin`；`oid==PLATFORM_ROOT_ORG_ID`（配置时）→ `platform_staff`；`STAFF`/`WORKER` → `site_member`；`tid==oid && (OWNER|ADMIN)` → `merchant_admin`；其余 `ADMIN` → `site_admin` |
| sys_perm 权威 | `docs/spec/permissions.md:50-54`：`namespace_admin` bit 5-9/15-19、`merchant_admin` bit 10-29、`site_admin` bit **15-17**、`site_member`/`repair_technician` **无 sys_perm**；位定义 `backend/middleware/permissions.go:42`（`SysPermUserUpdate = 18`）、`:41`（`SysPermUserCreate = 17`）；`:272` 记录 `RequireSysPerm` 的 `sys_perm==0` 直通「保持不变」 |
| 系统级角色豁免依据 | `permissions.go:195` / `:229`（`isSystemLevelRole` 在 `RequireCusPerm`/`RequireAnyCusPerm` 前放行，#1964），`iam.go:681-687`（`GetVisibleOrgIDs` 对 `system_admin`/`platform_staff` 返回 `nil` = 全量） |
| 写面调用链（危险点） | `iam_proxy.go:604-628`：`ctx := c.Request.Context()` → `services.NewIAMClient()`（**服务端凭据**，`iam_client.go:162-195`）→ `iamClient.UpdateUser`（`iam_client.go:1626`，上行请求 IAM 的 `/api/v1/users/{id}`）；之后才 `database.GetDB().WithContext(ctx)`（`:630`）写本地缓存（按 `iam_sub`，**不按 tenant 过滤**，`#2249` 语义保持） |
| 读面调用链 | `SearchUsers`：`iam_proxy.go:160` `db := database.GetDB()`（无 ctx → GORM `addTenantScope` 不注入）→ `:164-172` `ILIKE` + `Limit` → 返回 `id/name/email/phone/matched_field/associated`；`LookupUser`：`:49` 拼接 URL（未转义）→ `:62-64` 转发 `c.Cookie("token")` 为 `Authorization` |
| 前端调用点 | `grep -rn "iam/users" frontend-pc/src frontend-mobile/src` → 仅 `frontend-pc/src/services/api.js:487`（`POST /api/iam/users/sync`）、`:511`（`PUT /api/iam/users/:id`）；`:511` 的唯一调用方 `frontend-pc/src/pages/StaffEdit.jsx:95` 仅在 `staffApi.updateUser`（`PUT /api/users/:id`，`main.go:580` 带 `RequireSysPerm(bit18)`）**成功且邮箱变更**后才调用 → `site_admin` 在首步即 403，本单门控**不打断任何 UI 主流程**；`search`/`lookup` **无任何调用方** |
| 既有测试影响面（逐条核对，见 §2） | `iam_proxy_update_2249_test.go:24`（actor `merchant_admin` 但 `SysPerm=0` → 新判据会拒，**需补 bit18**）；`iam_integration_test.go:306-315`（ctx 无 Role，断言在 `if w.Code == OK` 内 → 静默跳过，**需注入 actor 才继续有意义**）；`iam_integration_test.go:629-665`（断言 `200` + `updateCalled` → **需注入 actor**）；`iam_proxy_test.go:176/218/325/373`（`LookupUser` 直调，ctx 无 actor → 新读面门控会 403，**需注入 actor**）；`bind_error_2603_test.go:144`（错误体 → `40002`，门控置于 bind 之后 → **保持不变**） |
| 测试基建 | `backend/testutil/role_factory.go:9 TestActor{TenantID,OrgID,UserID,Role,SysPerm,CusPerm}`（`SysPerm==0` 不写 key = 「无位图」，正是 legacy 直通面）；`testfixtures.SetupTestDB(t)`（一次性 PG，`testfixtures/db.go:140`）+ `GetTestDB` 设置全局 DB；fake IAM 用 `httptest` + `services.SetIAMInternalURLForTesting`（`#2249`/`#2766` 同款） |
| 损坏输入拒绝 | 一次性 PG 不可用 → `SetupTestDB` 直接 `t.Fatalf`（不静默 skip、不连 dev 库）；fake IAM 未命中路由 → 计数 token 缺失 → 证据 FAIL（不假绿）；`verify-2971.sh` 任一 token 缺失 → `# RESULT=FAIL` + exit 1 |
| 重命令 | `go build` / `go test` 一律经 `scripts/heavy-run.sh`（host 锁，#2651）；`grep` / `gofmt -l` / `api-endpoint-check.sh` 为秒级轻命令 |
| 工具前置 | `PATH` 含 `/usr/local/go/bin`；PG `127.0.0.1:15433`（`tuneloop_test_2971`，与 #2934/#2958 同口径）；`IAM_NAMESPACE=test-ns`、`IAM_SECRET=test-secret-2971`；`GOCACHE`/`TMPDIR` 落 `tmp/` |
| 盲区登记 | （1）fake IAM 只证明「是否发生 IAM 调用」与「转发/转义是否正确」，不验证 IAM 侧真实授权语义；（2）`lookup` 的**数据面**隔离依赖转发 token 后的 IAM 侧 scope（真实 IAM 不在单测内），本单只断言「拒绝早于调用」+「token 原样转发」+「参数转义」，并在 §Decision Lock D5 显式登记该残余面；（3）三端点无 UI 调用方 → 无真机/浏览器走查面，预生产退化为「带角色令牌调 API 的 403 契约」 |
| 文档现状 | `docs/spec/api/api.md:755` §2.6.1 已登记 `lookup`（参数名写作 `query`，**与代码 `identifier` 不符**，本单顺带纠正）；**§2.6.x 完全没有 `search` 与 `PUT /api/iam/users/:id` 的条目**；`:7096` §10.18.1「业务角色门控（#2934）」表只有创建类 4 行；`docs/spec/permissions.md:273` §4.3 只有 `POST /api/iam/users` 一条例外 |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧行为/断言 | 新行为/断言 | 理由 |
|------|-------------|-------------|------|
| `iam_proxy.go:580 UpdateIAMUser`（生产行为，无既有断言覆盖） | `site_admin`（bit15-17）、`site_member`（无位图）→ `200` + 调 IAM 改号/改密 + 写本地缓存 | → `403` + `40301` + 固定中文 + `need_apply=true`，`IAM_UPDATE_CALLS=0`、无本地写入 | #2934 同一规则在「改号/改密」路径的补齐；服务端凭据调 IAM 使 IAM 侧无法拦截 |
| `iam_proxy.go:129 SearchUsers`（生产行为） | 任意登录员工可按关键字枚举**全平台**用户（跨租户 PII） | `site_admin`/`site_member`/`customer` → `403`；`merchant_admin` 结果集按 `GetVisibleOrgIDs` 过滤（`tenant_id`/`org_id` 双列）；系统级角色全量不变 | 跨租户 PII 泄漏；与 #2386 `staff_members.go:117-142` 同一「角色 → 范围」口径 |
| `iam_proxy.go:38 LookupUser`（生产行为） | 无门控；`identifier` 未转义 | `site_admin`/`site_member`/`customer` → `403`（拒绝早于 IAM 调用）；`identifier` 经 `url.QueryEscape` | 同规则；转义缺陷在同函数同参数行，顺带收口（避免二次改同一行） |
| `iam_proxy_update_2249_test.go:24`（既有） | actor `{TenantID: merchantOrg, OrgID: merchantOrg, Role: "ADMIN"}`（`SysPerm=0`）→ 断言 `200` + 本地缓存被更新 | **actor 补 `SysPerm: 1<<18`**；断言不变（仍 `200` + `新名字`） | 用例意图是「本地缓存不按 tenant 过滤（#2249）」，不是「无位图可改号」；补位后仍到达被测代码，语义未被削弱 |
| `iam_integration_test.go:306-315`（既有） | ctx 只有 `TenantID`/`UserID`（无 Role）→ 断言外包 `if w.Code == http.StatusOK`（实际静默跳过） | 注入 `Role: "ADMIN"` + `OrgID: tenantID` + `SysPerm: 1<<18`；断言结构不变 | 无条件断言会让该用例在新门控下永久空转（假绿）；补 actor 后恢复「邮箱变更 → `email_confirmation=pending`」的可验证性 |
| `iam_integration_test.go:629-665`（既有） | ctx 只有 `TenantID`/`UserID` → 断言 `updateCalled==true` + `200` | 注入 `Role: "ADMIN"` + `OrgID: tenantID` + `SysPerm: 1<<18`；断言不变 | 同上：否则断言与新语义直接冲突（必须同批修改，不得保留相反断言） |
| `iam_proxy_test.go:176/218/325/373`（既有 4 处 `LookupUser` 直调） | 无 actor ctx → 断言 IAM 响应映射（`20000`/`40400`/`data.id`） | 每处补 `c.Request = c.Request.WithContext(merchant_admin actor)` 一行；断言不变 | 用例测的是「IAM 响应 → 统一格式」映射契约，不是「无角色可查」；新门控下必须给合法 actor 才能到达映射代码 |
| `bind_error_2603_test.go:144`（既有） | 非法 body → `40002` + 固定中文 | **保持不变**（门控置于 `ShouldBindJSON` 之后） | 参数校验错误面优先于权限面，既有契约不翻转 |
| 全局 `RequireSysPerm` / `RequireCusPerm` 的 `sys_perm==0` / `cus_perm==0` 直通（`permissions.md:272`） | 直通 | **保持不变**（只在本三端点 handler 内严格） | 改全局会让所有旧 token 面同时变色，超出本单 |

**结论**：本单**不翻转任何语义期望**，但有 **7 处既有测试的 actor/fixture 必须同批适配**（上表逐条列出
文件:行 → 旧 actor → 新 actor），否则新门控会让它们静默变成假绿或失败；此外新增负例断言「旧行为不再发生」
（`CASE_UPDATE_SM_LEGACY_CALLS=0`、`CASE_SEARCH_MA_CROSS_TENANT=0`、`CASE_LOOKUP_ESCAPE_OK=1`）。

### 3. 实现要点（逐项，含验证方式）

#### 3.1 门控谓词与错误面（`backend/handlers/iam_proxy.go`，与 `#2958` 同文件）

```go
// #2971: IAM 账户操作面（改号/改密、跨租户检索）的业务角色 + 权限位判据。
// 系统级角色按 #1964 口径豁免（permissions.go:195/229、iam.go:681-687）。
const iamAccountOpDenialMessage = "仅商户管理员可操作用户账户，请提交申请"

func respondIAMAccountOpDenied(c *gin.Context) {
	c.JSON(http.StatusForbidden, gin.H{
		"code":    40301,
		"message": iamAccountOpDenialMessage,
		"data":    gin.H{"need_apply": true},
	})
}

func isIAMSystemLevelRole(ctx context.Context) bool {
	switch middleware.GetBusinessRole(ctx) {
	case middleware.BusinessRoleSystemAdmin, middleware.BusinessRolePlatformStaff:
		return true
	}
	return false
}

// 写面：site_admin 一律拒；其余角色按 user:update(bit18) fail-closed。
func iamUpdateUserDenied(ctx context.Context) bool {
	if isIAMSystemLevelRole(ctx) {
		return false
	}
	if middleware.GetBusinessRole(ctx) == middleware.BusinessRoleSiteAdmin {
		return true
	}
	return middleware.GetSysPerm(ctx)&(1<<middleware.SysPermUserUpdate) == 0
}

// 读面：仅 merchant_admin + 系统级角色可检索。
func iamAccountReadDenied(ctx context.Context) bool {
	if middleware.GetBusinessRole(ctx) == middleware.BusinessRoleMerchantAdmin {
		return false
	}
	return !isIAMSystemLevelRole(ctx)
}
```

#### 3.2 接线位置（三个 handler，均在**任何 IAM 调用 / DB 读之前**）

| handler | 插入点 | 顺序约束（为什么） |
|---|---|---|
| `UpdateIAMUser`（`:580`） | `ShouldBindJSON` 之后、`callbackURL`/`NewIAMClient`/`:621 UpdateUser` 之前；并新增 `tenantID := middleware.GetTenantID(ctx); if tenantID == "" → 401/40100`（与 `CreateUser:299-308` 同口径，D3） | 保留 `40002`（`bind_error_2603_test.go:144` 不翻转）、保留 `401` 先于 `403`（#2958 矩阵 CASE 6 同口径） |
| `SearchUsers`（`:129`） | `tenantID == "" → 401` 之后、`db := database.GetDB()`（`:160`）之前 | 认证层语义先于角色层 |
| `LookupUser`（`:38`） | `identifier == "" → 40002` 之后、`http.NewRequest`（`:50`）之前 | 同 `bind_error` 逻辑：参数校验优先 |

#### 3.3 `SearchUsers` 租户隔离（唯一的范围判定）

```go
ctx := c.Request.Context()
db := database.GetDB().WithContext(database.ExplicitTenantScopeOnly(ctx)) // #2261：跳过单列自动注入，改显式范围
visibleOrgs, _ := middleware.GetVisibleOrgIDs(ctx)                        // nil = 系统级角色全量
if visibleOrgs != nil {
	query = query.Where("(tenant_id IN ? OR org_id IN ?)", visibleOrgs, visibleOrgs)
}
```

判定依据：`GetVisibleOrgIDs`（`iam.go:673-691`）对 `system_admin`/`platform_staff` 返回 `nil`、`site_member`
返回 `{oid}`、其余返回 `oid + 后代`；与 `#2386`（`staff_members.go:117-142`）的「角色 → 范围」同源。
`OR tenant_id` 分支的理由：`users.tenant_id` 是商户归属的唯一稳定列（`#2249` 已记录 `org_id`/`tenant_id`
存在 nil UUID 存量行），仅按 `org_id` 会让存量行漏筛。

#### 3.4 `LookupUser` 转义（同函数同参数行）

`url := fmt.Sprintf("%s/api/v1/users/lookup?email=%s", h.baseURL, url.QueryEscape(identifier))`
（`net/url` 已在 `iam_proxy.go` 导入？否 → 需新增 import，计划已计入 Files）。

#### 3.5 测试（新增 `backend/handlers/iam_account_ops_2971_test.go`）

复用 `testfixtures.SetupTestDB` + 专用 fake IAM（`/api/v1/auth/token` + `/api/v1/users/{id}` 改号计数 +
`/api/v1/users/lookup` 记录 `email`/`Authorization`）。router 只挂生产同款路由（门控在 handler 内）。

| 用例 | fixture | 期望 |
|------|---------|------|
| `TestIAMAccountOps2971_UpdateSiteAdminDenied`（红绿靶） | actor `{TenantID: merchantOrg, OrgID: siteOrg, Role: "ADMIN", SysPerm: bit15-17}`（生产 site_admin 位图） | `403` / `40301` / 固定中文 / `need_apply=true` / `IAM_UPDATE_CALLS=0` |
| `TestIAMAccountOps2971_UpdateRoleBitMatrix` | 6 组：site_admin(bits15-17)、site_member(`SysPerm:0`)、site_member(bit16)、merchant_admin(bit18)、system_admin(`NAMESPACE_ADMIN`,`SysPerm:0`)、`NAMESPACE_ADMIN` + 空 tenant | 403/0、403/0、403/0、200/1、200/1、401/0 |
| `TestIAMAccountOps2971_SearchIsolation` | PG 种子：`u1`（`tenant_id=merchantOrg`、name 含 `样本2971`）、`u2`（`tenant_id=otherMerchantOrg`、name 含 `样本2971`） | merchant_admin → `rows=1`、`cross_tenant=0`；system_admin → `rows=2`；site_admin/site_member/customer → `403` |
| `TestIAMAccountOps2971_LookupGateAndEscape` | fake IAM 记录 `email` + `Authorization`；`identifier=a&b@example.com`；cookie `token=tok2971` | site_admin → `403` + `IAM_LOOKUP_CALLS=0`；merchant_admin → `200` + `IAM_LOOKUP_CALLS=1` + `email` 原样 + `Authorization: Bearer tok2971` |

输出 token 一律走 stdout（`fmt.Printf`，与 `#2958` 同款），供 `scripts/verify-2971.sh` 断言。

#### 3.6 证据执行器（新增 `scripts/verify-2971.sh`）

模式 `r1|r2|r3|r4|r5|r6`，产物写 `docs/evidence/2971/`；首行 provenance
`# build=1.0.<fix短码> # commit=<fix 40 位> # dirty=false`，次行 `GENERATED_AT_HEAD=<sha>`，末行
`# RESULT=PASS|FAIL`；只打印 `TOKEN=VALUE` 与 `--- PASS/FAIL`（不打印裸 `go test` 命令行，P20）。

- `r1`（红绿）：HEAD 跑 `TestIAMAccountOps2971_UpdateSiteAdminDenied` → `GREEN_TEST_EXIT=0`；随后在**工作树内**用
  python 正则删除 `if iamUpdateUserDenied(ctx) { ... }` 三行（红样），重跑必须 **FAIL**（`RED_TEST_EXIT=1`），
  立即 `git checkout --` 还原并断言 `GATE_RESTORED=1`（`trap` 覆盖所有退出路径）。
- `r2`（写面矩阵）：`TestIAMAccountOps2971_UpdateRoleBitMatrix`。
- `r3`（读面-搜索）：`TestIAMAccountOps2971_SearchIsolation`。
- `r4`（读面-查询）：`TestIAMAccountOps2971_LookupGateAndEscape`。
- `r5`（文档）：`docs/spec/api/api.md`（§2.6.1 / §2.6.6 / §2.6.7 / §10.18.1）与 `docs/spec/permissions.md`（§4.3）token 断言。
- `r6`（构建）：`go build ./...`、`go test ./handlers -run '^$' -count=1`（编译冒烟）、`go test ./handlers -run 'TestIAMAccountOps2971' -count=1`（定向合计）、`gofmt -l` 改动文件、`scripts/api-endpoint-check.sh --check`（4 端点）、`go vet ./handlers`。
- 环境固定：`POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_2971 IAM_NAMESPACE=test-ns IAM_SECRET=test-secret-2971`；重命令经 `scripts/heavy-run.sh`。
- **提交约定**：实现 + 测试 + 执行器提交以 `fix(issue-2971): …` 开头；证据产物另用 `docs(evidence): issue-2971 …` 提交（不带 `fix(issue-2971)` 前缀，避免 `git log --grep` 取到证据提交导致红绿基线错位）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §2.6.1「查询 IAM 用户」（`:755`） | 只有接口/参数/响应；参数名写作 `query`（代码读 `identifier`）；**无权限行** | ① 参数名纠正为 `identifier`；② 新增「权限与门控（#2971）」：仅 `merchant_admin` / `system_admin` / `platform_staff` 可调，其余 → `403` + `40301` + 固定中文 + `data.need_apply=true`，且在 IAM 调用之前；③ 声明 `identifier` 经 `url.QueryEscape` 转发；④ 声明数据面隔离由转发 token 的 IAM 侧 scope 承担（tuneloop 侧只做角色门控） | 权限契约必须在 API 文档登记（#2766/#2934/#2958 同一登记义务）；参数名与代码不一致会让下一位读者按错名调用 |
| `docs/spec/api/api.md` 新增 §2.6.6「搜索用户」（`GET /api/iam/users/search`） | **无该端点条目** | 新增：请求参数（`q` / `limit` 1-50 默认 10 / `merchant_id` 可选）、响应字段（`id/name/email/phone/matched_field/associated`）、权限与门控（仅 `merchant_admin` + 系统级角色；其余 403/40301）、**范围隔离**（`GetVisibleOrgIDs` → `tenant_id` 或 `org_id` ∈ 可见范围；系统级全量） | 该端点是跨租户 PII 面且完全未登记；不登记则「同一规则是否覆盖检索」在文档层不可见 |
| `docs/spec/api/api.md` 新增 §2.6.7「更新 IAM 用户」（`PUT /api/iam/users/:id`） | **无该端点条目** | 新增：请求 body（`name`/`email`/`phone`/`password`）、响应（`id`/`status`、邮箱变更 `email_confirmation=pending`）、权限与门控（`site_admin` 一律拒；缺 `sys_perm user:update`(bit18) 拒（位图缺失 = 拒绝）；系统级角色豁免；`403`/`40301`/固定中文/`need_apply`，在任何 IAM 调用之前；`tid==""` → `401`/`40100`） | 该端点是「服务端凭据改任意用户密码」的最高危入口，文档层零记录 |
| `docs/spec/api/api.md` §10.18.1「业务角色门控（#2934）」表（`:7096`） | 仅 4 行创建类端点 | 新增 2 行：`PUT /api/iam/users/:id`（改号/改密）、`GET /api/iam/users/search` + `GET /api/iam/users/lookup`（检索），均写 `403`/`40301`/固定中文/`need_apply`、拒绝早于 IAM 调用、及其位/角色判据 | Follow-up 的 `proposed_acceptance` ③ 明确要求在该表登记 |
| `docs/spec/permissions.md` §4.3（`:273`） | 只有 `POST /api/iam/users`(#2958) 一条例外 | 追加一条例外（#2971）：`PUT /api/iam/users/:id` 在 handler 内按 `user:update`(bit18) **严格**判定 + `site_admin` 一律拒绝；`GET /api/iam/users/search` / `lookup` 仅 `merchant_admin` + 系统级角色，且 `search` 结果集按 `GetVisibleOrgIDs` 过滤；**全局中间件语义不变** | 权限总表若只写「直通不变」+ 建号例外，会让读者以为「改号/检索仍按直通」 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 写面门控红绿：`site_admin` 持 bit15-17 仍被拒；去掉门控后用例必红 | `backend/handlers/iam_proxy.go`、`backend/handlers/iam_account_ops_2971_test.go` | `bash scripts/verify-2971.sh r1` | actor = site_admin（`tid=merchantOrg`/`oid=siteOrg`/`Role=ADMIN`/`SysPerm=bit15-17`）；body `{"password":"x2971"}`；HEAD vs 红样（临时删除门控） | 后端 | `GREEN_TEST_EXIT=0`、`CASE_SA_UPDATE_HTTP=403`、`CASE_SA_UPDATE_CODE=40301`、`CASE_SA_UPDATE_NEED_APPLY=1`、`CASE_SA_UPDATE_IAM_CALLS=0`、`CASE_SA_UPDATE_MSG_ZH=1`、`RED_TEST_EXIT=1`、`GATE_RESTORED=1`、`R1_OK=1` | R1 |
| R2 写面角色 × 位图矩阵（6 用例：含 legacy 直通面、系统级豁免、401 优先） | `backend/handlers/iam_proxy.go`、`backend/handlers/iam_account_ops_2971_test.go` | `bash scripts/verify-2971.sh r2` | fake IAM httptest + 一次性 PG；6 组 actor | 后端 | `MATRIX_CASES=6`、`MATRIX_FAIL=0`、`CASE_UPDATE_SA_HTTP=403`、`CASE_UPDATE_SA_CALLS=0`、`CASE_UPDATE_SM_LEGACY_HTTP=403`、`CASE_UPDATE_SM_LEGACY_CALLS=0`、`CASE_UPDATE_SM_OTHERBIT_HTTP=403`、`CASE_UPDATE_MA_HTTP=200`、`CASE_UPDATE_MA_CALLS=1`、`CASE_UPDATE_NSA_HTTP=200`、`CASE_UPDATE_NOTENANT_HTTP=401`、`R2_OK=1` | R2 |
| R3 读面-搜索：角色门控 + 跨租户结果集排除 | `backend/handlers/iam_proxy.go`、`backend/handlers/iam_account_ops_2971_test.go` | `bash scripts/verify-2971.sh r3` | PG 种子 `u1`(merchantOrg) / `u2`(otherMerchantOrg) 均含 `样本2971`；`q=样本2971`；5 组 actor | 后端 | `READ_MATRIX_CASES=5`、`READ_MATRIX_FAIL=0`、`CASE_SEARCH_SA_HTTP=403`、`CASE_SEARCH_SA_NEED_APPLY=1`、`CASE_SEARCH_SM_HTTP=403`、`CASE_SEARCH_CUSTOMER_HTTP=403`、`CASE_SEARCH_MA_ROWS=1`、`CASE_SEARCH_MA_CROSS_TENANT=0`、`CASE_SEARCH_NSA_ROWS=2`、`R3_OK=1` | R3 |
| R4 读面-查询：拒绝早于 IAM 调用 + `identifier` 转义 + token 转发 | `backend/handlers/iam_proxy.go`、`backend/handlers/iam_account_ops_2971_test.go` | `bash scripts/verify-2971.sh r4` | fake IAM 记录 `email`/`Authorization`；`identifier=a&b@example.com`；cookie `token=tok2971` | 后端 | `CASE_LOOKUP_SA_HTTP=403`、`CASE_LOOKUP_SA_IAM_CALLS=0`、`CASE_LOOKUP_MA_HTTP=200`、`CASE_LOOKUP_MA_IAM_CALLS=1`、`CASE_LOOKUP_ESCAPE_OK=1`、`CASE_LOOKUP_TOKEN_FORWARDED=1`、`R4_OK=1` | R4 |
| R5 文档口径（§2.6.1 / §2.6.6 / §2.6.7 / §10.18.1 / permissions §4.3） | `docs/spec/api/api.md`、`docs/spec/permissions.md` | `bash scripts/verify-2971.sh r5` | 修后文档只读 token 断言 | 文档 | `DOC_API_LOOKUP_GATE=1`、`DOC_API_SEARCH_GATE=1`、`DOC_API_UPDATE_GATE=1`、`DOC_API_GATE_ROW=1`、`DOC_PERM_EXCEPTION=1`、`DOCS_EXIT=0`、`R5_OK=1` | R5 |
| R6 编译 / 定向测试 / 编译冒烟 / 格式化 / vet / 端点注册 | `backend/handlers/iam_proxy.go`、`backend/handlers/iam_account_ops_2971_test.go`、`backend/handlers/iam_proxy_test.go`、`backend/handlers/iam_integration_test.go`、`backend/handlers/iam_proxy_update_2249_test.go`、`scripts/verify-2971.sh` | `bash scripts/verify-2971.sh r6` | 修后干净工作树（重命令经 `scripts/heavy-run.sh`）；端点清单 = 4 条 | 后端 | `BUILD_EXIT=0`、`TARGETED_TEST_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`VET_EXIT=0`、`ENDPOINT_UNKNOWN=0`、`ENDPOINT_TOTAL=4`、`ENDPOINT_OK=1`、`R6_OK=1` | R6 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | PG 种子 `User{id:local1, iam_sub:sub1, name:"旧名", tenant_id:"00000000-0000-0000-0000-000000000000", org_id:同上, status:"active"}`；actor `{TenantID:merchantOrg, OrgID:siteOrg, UserID:op1, Role:"ADMIN", SysPerm:1<<15｜1<<16｜1<<17}`；请求 `PUT /api/iam/users/:id`（路径参数 `id=sub1`）body `{"password":"p2971"}`；fake IAM 对 `/api/v1/users/{id}` 改号请求计数 | `PUT /api/iam/users/:id`（`IAMProxyHandler.UpdateIAMUser`，生产注册 `backend/main.go:319`） | `docs/evidence/2971/R1-redgreen.txt` | 首行 provenance；`GREEN_TEST_EXIT=0`、`CASE_SA_UPDATE_HTTP=403`、`CASE_SA_UPDATE_CODE=40301`、`CASE_SA_UPDATE_NEED_APPLY=1`、`CASE_SA_UPDATE_IAM_CALLS=0`、`CASE_SA_UPDATE_MSG_ZH=1`；红样段 `RED_TEST_EXIT=1`、`GATE_RESTORED=1`；`R1_OK=1`；末行 `# RESULT=PASS` | 红样仍绿（`RED_TEST_EXIT=0` = 断言测不到门控）；`GATE_RESTORED` 非 1（源码未还原）；`CASE_SA_UPDATE_IAM_CALLS` 非 0（先改号后拒绝）；403 文案非逐字中文 → FAIL |
| R2 | 同 R1 现场，6 组 actor：site_admin(bits15-17) / site_member(`SysPerm:0`) / site_member(`1<<16`) / merchant_admin(`1<<18`) / system_admin(`NAMESPACE_ADMIN`,`SysPerm:0`) / `NAMESPACE_ADMIN`+空 tenant | 同 R1 | `docs/evidence/2971/R2-role-matrix.txt` | `MATRIX_CASES=6`、`MATRIX_FAIL=0`、`CASE_UPDATE_SA_HTTP=403`、`CASE_UPDATE_SA_CALLS=0`、`CASE_UPDATE_SM_LEGACY_HTTP=403`、`CASE_UPDATE_SM_LEGACY_CALLS=0`、`CASE_UPDATE_SM_OTHERBIT_HTTP=403`、`CASE_UPDATE_MA_HTTP=200`、`CASE_UPDATE_MA_CALLS=1`、`CASE_UPDATE_NSA_HTTP=200`、`CASE_UPDATE_NOTENANT_HTTP=401`、`R2_OK=1` | `site_member`(`SysPerm:0`) 仍 200（legacy 直通未收口）；`merchant_admin`/系统级角色被误拒；空 tenant 变 403（401 被门控吃掉）→ FAIL |
| R3 | PG 种子 `u1{tenant_id:merchantOrg, org_id:merchantOrg, name:"租户内样本2971", email:"in2971@example.com"}`、`u2{tenant_id:otherMerchantOrg, org_id:otherMerchantOrg, name:"跨租户样本2971", email:"out2971@example.com"}`；`GET /api/iam/users/search?q=样本2971`；5 组 actor（site_admin / site_member / customer / merchant_admin / system_admin） | `GET /api/iam/users/search`（`IAMProxyHandler.SearchUsers`，`backend/main.go:314`） | `docs/evidence/2971/R3-search-scope.txt` | `READ_MATRIX_CASES=5`、`READ_MATRIX_FAIL=0`、`CASE_SEARCH_SA_HTTP=403`、`CASE_SEARCH_SA_NEED_APPLY=1`、`CASE_SEARCH_SM_HTTP=403`、`CASE_SEARCH_CUSTOMER_HTTP=403`、`CASE_SEARCH_MA_ROWS=1`、`CASE_SEARCH_MA_CROSS_TENANT=0`、`CASE_SEARCH_NSA_ROWS=2`、`R3_OK=1` | `site_admin`/`site_member` 仍 200（角色门控缺失）；`merchant_admin` 行数=2 或 `CROSS_TENANT`=1（跨租户泄漏未收口）；系统级角色被误限（`NSA_ROWS`≠2）→ FAIL |
| R4 | fake IAM：`/api/v1/users/lookup` 记录 `r.URL.Query().Get("email")` + `Authorization` + 调用次数；`identifier=a&b@example.com`；cookie `token=tok2971`；actor site_admin 与 merchant_admin 各一次 | `GET /api/iam/users/lookup`（`IAMProxyHandler.LookupUser`，`backend/main.go:313`） | `docs/evidence/2971/R4-lookup-gate.txt` | `CASE_LOOKUP_SA_HTTP=403`、`CASE_LOOKUP_SA_IAM_CALLS=0`、`CASE_LOOKUP_MA_HTTP=200`、`CASE_LOOKUP_MA_IAM_CALLS=1`、`CASE_LOOKUP_ESCAPE_OK=1`（收到的 `email` 逐字等于 `a&b@example.com`）、`CASE_LOOKUP_TOKEN_FORWARDED=1`（`Authorization: Bearer tok2971`）、`R4_OK=1` | 拒绝发生在 IAM 调用之后（`LOOKUP_SA_IAM_CALLS`≠0）；转义未修（收到 `a`，`ESCAPE_OK`=0）；token 未转发（`TOKEN_FORWARDED`=0）；合法角色被误拒 → FAIL |
| R5 | 修后 `docs/spec/api/api.md`（§2.6.1 / §2.6.6 / §2.6.7 / §10.18.1）与 `docs/spec/permissions.md`（§4.3） | `bash scripts/verify-2971.sh r5` | `docs/evidence/2971/R5-docs.txt` | `DOC_API_LOOKUP_GATE=1`、`DOC_API_SEARCH_GATE=1`、`DOC_API_UPDATE_GATE=1`、`DOC_API_GATE_ROW=1`、`DOC_PERM_EXCEPTION=1`、`DOCS_EXIT=0`、`R5_OK=1` | §2.6.1 仍无角色门控行；§2.6.6/§2.6.7 缺端点条目；§10.18.1 缺 2 行；§4.3 缺例外登记 → FAIL |
| R6 | 修后干净工作树（1 产品文件 + 1 新测试 + 3 既有测试适配 + 1 执行器）；端点清单 `PUT /api/iam/users/:id` / `GET /api/iam/users/search` / `GET /api/iam/users/lookup` / `POST /api/iam/users` | `bash scripts/verify-2971.sh r6` | `docs/evidence/2971/R6-build.txt` | `BUILD_EXIT=0`、`TARGETED_TEST_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`VET_EXIT=0`、`ENDPOINT_OK=1`、`ENDPOINT_UNKNOWN=0`、`ENDPOINT_TOTAL=4`、`R6_OK=1` | 编译失败；定向测试失败；`gofmt` 差异；`vet` 报错；`ENDPOINT_UNKNOWN`≠0 或 `ENDPOINT_TOTAL`≠4（端点门禁空转）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：6 份 artifact 首行 `# build=1.0.<7+ 位短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单
  `fix(issue-2971)` 提交；`docs/evidence/2971/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **section order**：R1 段序固定 `GREEN_*` → `RED_TEST_EXIT` → `GATE_RESTORED` → `R1_OK`；R2 段序固定
  `CASE_UPDATE_SA_*` → `CASE_UPDATE_SM_LEGACY_*` → `CASE_UPDATE_SM_OTHERBIT_*` → `CASE_UPDATE_MA_*` →
  `CASE_UPDATE_NSA_*` → `CASE_UPDATE_NOTENANT_*` → `MATRIX_*` → `R2_OK`；R3 段序固定 `CASE_SEARCH_SA_*` →
  `CASE_SEARCH_SM_*` → `CASE_SEARCH_CUSTOMER_*` → `CASE_SEARCH_MA_*` → `CASE_SEARCH_NSA_*` → `READ_MATRIX_*` → `R3_OK`。
- **row count**：R1 = 8 行 token；R2 = 13；R3 = 10；R4 = 7；R5 = 7；R6 = 9。
- **ID set**：`CASE_SA_UPDATE_CODE` 与 `CASE_UPDATE_*` 的 403 分支必须是 `40301`（不是 `40303`：本三端点统一
  「角色禁止 + 请申请」契约）；`CASE_UPDATE_NOTENANT_HTTP` 必须是 `401`（认证层优先）。
- **language**：token 名全大写英文；值只允许 `0/1/整数/固定枚举`；403 文案必须 CJK 且逐字等于
  「仅商户管理员可操作用户账户，请提交申请」。
- **derived values**：`CASE_*_CALLS` 来自 fake IAM 对 `/api/v1/users/{id}` 改号 / `/api/v1/users/lookup` 查询
  的调用计数；`CASE_SEARCH_MA_ROWS` 来自真实 PG 查询结果的 JSON `data.users` 长度；`CASE_SEARCH_MA_CROSS_TENANT`
  由「结果集中 `u2.id` 出现次数」派生——三者均不得由断言文本推断。
- **negative**：见 G0 各行 negative 列，每条以 token 形式固定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 写面判据 = 系统级角色豁免；`site_admin` 一律拒；其余按 `user:update`(bit18) fail-closed | Architect（依据 `permissions.md:50-54` + #2934/#2958 口径） | 本计划接受即锁定 | 只留业务角色 → `site_member`（无位图）仍可改号/改密（本单核心漏口）；只留 `RequireSysPerm` → ①`site_member` 直通 ②系统级角色可能被误拦 ③错误码撕裂为 `40303` |
| D2 门控放 **handler 内**（不新增路由中间件） | Architect | 本计划接受即锁定 | 路由层 `RequireSysPerm` 的 `sys_perm==0` 直通对 `site_member` 无效，且 `40303` 与 #2934 的 `40301` 契约不一致 |
| D3 `UpdateIAMUser` 新增 `tid=="" → 401/40100`，顺序 = body 校验(40002) → tenant(401) → 角色位图(403) → IAM 调用 | Architect | 本计划接受即锁定 | 不加 tenant 守卫时「空 tid + role=ADMIN」会落到 `system_admin` 分支被豁免（fail-open）；顺序颠倒会翻转 `bind_error_2603_test.go:144` 的 `40002` 契约 |
| D4 错误面 = `403` + `40301` + **新固定中文**「仅商户管理员可操作用户账户，请提交申请」+ `data.need_apply=true`（单一 owner：`iam_proxy.go` 常量 `iamAccountOpDenialMessage`） | Architect | 本计划接受即锁定 | 复用 #2934 的「创建/邀请」文案会让「改号失败」提示「请提交创建申请」（文案与操作不符）；另建多个常量会让文案多 owner |
| D5 读面数据隔离口径：`merchant_admin` 用 `GetVisibleOrgIDs` 过滤 `tenant_id`/`org_id` 双列；`lookup` 的**数据面**隔离由转发 token 的 IAM 侧 scope 承担（tuneloop 只做角色门控 + 原样转发），本单只断言「拒绝早于调用 + 转义 + token 转发」 | Architect | 本计划接受即锁定 | 若要求 tuneloop 侧自证 lookup 的跨租户隔离，需要 IAM 侧成员关系接口（跨仓改动）→ 超出本单，必须另立 Issue（不得静默降级为 RISK 行） |
| D6 `SearchUsers` 使用 `WithContext(ExplicitTenantScopeOnly(ctx))` + 显式范围过滤 | Architect | 本计划接受即锁定 | 直接 `WithContext(ctx)` 会让 GORM 只按单列 `tenant_id` 自动注入 → `org_id` 口径漏筛 + `namespace_admin` 全量归零（`users.tenant_id` 是商户 org，不是命名空间 org） |
| D7 三端点保留（不下线）、不改前端、不改 IAM | Architect | 本计划接受即锁定 | 下线需确认外部集成方（仓库内不可证）；前端无调用方/`StaffEdit` 首步即 403，改前端无收益 |
| D8 全量 `go test ./...` 不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单只跑 `go build ./...` + 定向单测 + 编译冒烟 + `go vet ./handlers` | Architect + Owner | Gate Scope 绑定 #2450（已核验：OPEN + `type:batch`） | 若 #2450 关闭/换波，`/work` 必须重新绑定后再跑 gate（否则 `E_GATE_SCOPE_UNBOUND`） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2971 --summary-file docs/evidence/2971/work-summary.md --changed-files docs/evidence/2971/changed-files.txt --evidence-file docs/evidence/2971/evidence.json --report docs/evidence/2971/pre-ready-2971.json`
- 行级验证：`bash scripts/verify-2971.sh r1` … `r6`（逐行 PASS/FAIL，产物落 `docs/evidence/2971/`）。
- 全量 `go test ./...` 不在本单行级执行（#2651）：`go build ./...` + 定向单测 + 编译冒烟 + `go vet ./handlers` 在本单，全量由 develop 批次看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧（不阻塞本单 ready）：以 `site_admin` / `site_member` 令牌分别调 `PUT /api/iam/users/:id`、`GET /api/iam/users/search`，期望 `403/40301`；以 `merchant_admin` 调 `search` 期望仅本商户行。执行与回评归部署侧。

## Out of Scope

- `POST /api/iam/users` 与 #2934 已收口的三个创建端点（`POST /api/users`、`POST /api/admin/bulk-import/accounts`、`POST /api/sites/:id/invites/send`）及其证据（`docs/evidence/2934|2958/`）：不回改。
- `POST /api/iam/organizations/sync`、`POST /api/iam/users/sync`（已有 `RequireSysPerm`）：不改。
- `api.POST("/iam/users/:user_id/invite", ...)`（`main.go:265`）：实现为桩（直接返回 20000，无 IAM 调用），不构成旁路。
- 全局 `RequireSysPerm` / `RequireCusPerm` 的 `sys_perm==0` / `cus_perm==0` 直通语义（`permissions.md:272`）：保持，不在本单统一收紧。
- `PUT /api/users/:id`（`main.go:580`，`RequireSysPerm(bit18)` 的 legacy 直通面对 `site_member` 仍放行）：属另一条链路（本地用户 + 域表 + IAM 角色同步），本单不动；如 Owner 要求一并收紧，另立 Issue。
- beaconiam（IAM）侧授权语义、`api/v1/users/{id}` 与 `users/lookup` 的命名空间可见性：不改、不跨仓（D5）。
- 前端 PC/移动端/weapp：三端点无活跃调用方，`StaffEdit.jsx:95` 在首步 `PUT /api/users/:id` 已 403，本单不改 UI、无真机走查；若后续出现调用方，按 `40301 + need_apply` 做提示（另立 Issue）。
- `GET /api/users/check`（`main.go:583`，PC 在用）与 `GET /api/staff/members`（`main.go:312`，#2386 已有角色/范围门控）：不在本单。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2971.sh r1` | `docs/evidence/2971/R1-redgreen.txt` | exit 0 且含 `GREEN_TEST_EXIT=0`、`CASE_SA_UPDATE_HTTP=403`、`CASE_SA_UPDATE_CODE=40301`、`CASE_SA_UPDATE_NEED_APPLY=1`、`CASE_SA_UPDATE_IAM_CALLS=0`、`CASE_SA_UPDATE_MSG_ZH=1`、`RED_TEST_EXIT=1`、`GATE_RESTORED=1`、`R1_OK=1` | PASS（9 项 token 全为期望值） | 红样仍绿（`RED_TEST_EXIT=0`）；源码未还原（`GATE_RESTORED`≠1）；先调 IAM 再拒绝（`CASE_SA_UPDATE_IAM_CALLS`≠0）→ FAIL | dev |
| R2 | `bash scripts/verify-2971.sh r2` | `docs/evidence/2971/R2-role-matrix.txt` | exit 0 且含 `MATRIX_CASES=6`、`MATRIX_FAIL=0`、`CASE_UPDATE_SA_HTTP=403`、`CASE_UPDATE_SA_CALLS=0`、`CASE_UPDATE_SM_LEGACY_HTTP=403`、`CASE_UPDATE_SM_LEGACY_CALLS=0`、`CASE_UPDATE_SM_OTHERBIT_HTTP=403`、`CASE_UPDATE_MA_HTTP=200`、`CASE_UPDATE_MA_CALLS=1`、`CASE_UPDATE_NSA_HTTP=200`、`CASE_UPDATE_NOTENANT_HTTP=401`、`R2_OK=1` | PASS（12 项 token 全为期望值） | `site_member`(`SysPerm:0`) 仍 200；`merchant_admin`/`system_admin` 被误拒；空 tenant 变 403 → FAIL | dev |
| R3 | `bash scripts/verify-2971.sh r3` | `docs/evidence/2971/R3-search-scope.txt` | exit 0 且含 `READ_MATRIX_CASES=5`、`READ_MATRIX_FAIL=0`、`CASE_SEARCH_SA_HTTP=403`、`CASE_SEARCH_SA_NEED_APPLY=1`、`CASE_SEARCH_SM_HTTP=403`、`CASE_SEARCH_CUSTOMER_HTTP=403`、`CASE_SEARCH_MA_ROWS=1`、`CASE_SEARCH_MA_CROSS_TENANT=0`、`CASE_SEARCH_NSA_ROWS=2`、`R3_OK=1` | PASS（10 项 token 全为期望值） | 只加角色门控不加范围过滤（`MA_ROWS`=2 / `CROSS_TENANT`=1）；系统级角色被误限（`NSA_ROWS`≠2）→ FAIL | dev |
| R4 | `bash scripts/verify-2971.sh r4` | `docs/evidence/2971/R4-lookup-gate.txt` | exit 0 且含 `CASE_LOOKUP_SA_HTTP=403`、`CASE_LOOKUP_SA_IAM_CALLS=0`、`CASE_LOOKUP_MA_HTTP=200`、`CASE_LOOKUP_MA_IAM_CALLS=1`、`CASE_LOOKUP_ESCAPE_OK=1`、`CASE_LOOKUP_TOKEN_FORWARDED=1`、`R4_OK=1` | PASS（7 项 token 全为期望值） | 拒绝晚于 IAM 调用；`identifier` 未转义（`ESCAPE_OK`=0）；token 未转发 → FAIL | dev |
| R5 | `bash scripts/verify-2971.sh r5` | `docs/evidence/2971/R5-docs.txt` | exit 0 且含 `DOC_API_LOOKUP_GATE=1`、`DOC_API_SEARCH_GATE=1`、`DOC_API_UPDATE_GATE=1`、`DOC_API_GATE_ROW=1`、`DOC_PERM_EXCEPTION=1`、`DOCS_EXIT=0`、`R5_OK=1` | PASS（7 项 token 全为期望值） | §2.6.1/§2.6.6/§2.6.7/§10.18.1/§4.3 任一缺登记 → FAIL | dev |
| R6 | `bash scripts/verify-2971.sh r6` | `docs/evidence/2971/R6-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`TARGETED_TEST_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`VET_EXIT=0`、`ENDPOINT_OK=1`、`ENDPOINT_UNKNOWN=0`、`ENDPOINT_TOTAL=4`、`R6_OK=1` | PASS（9 项 token 全为期望值） | 编译失败、定向/冒烟测试失败、`gofmt`/`vet` 差异、端点 registry 缺路径或门禁空转 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/iam_proxy.go`
- `backend/handlers/iam_account_ops_2971_test.go`
- `backend/handlers/iam_proxy_test.go`
- `backend/handlers/iam_integration_test.go`
- `backend/handlers/iam_proxy_update_2249_test.go`
- `scripts/verify-2971.sh`
- `docs/spec/api/api.md`
- `docs/spec/permissions.md`
- `docs/evidence/2971/plan.md`
- `docs/evidence/2971/R1-redgreen.txt`
- `docs/evidence/2971/R2-role-matrix.txt`
- `docs/evidence/2971/R3-search-scope.txt`
- `docs/evidence/2971/R4-lookup-gate.txt`
- `docs/evidence/2971/R5-docs.txt`
- `docs/evidence/2971/R6-build.txt`
- `docs/evidence/2971/evidence.json`
- `docs/evidence/2971/changed-files.txt`
- `docs/evidence/2971/work-summary.md`
- `docs/evidence/2971/pre-ready-2971.json`

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | Go 定向单测（HEAD 绿 + 工作树红样必红） |
| R2 | runtime | Go 定向单测（写面角色 × 位图矩阵） |
| R3 | runtime | Go 定向单测（读面角色门控 + 真实 PG 跨租户结果集） |
| R4 | runtime | Go 定向单测（拒绝早于 IAM 调用 + 转义 + token 转发） |
| R5 | static | 文档口径 token |
| R6 | runtime | `go build` / 定向测试 / 编译冒烟 / `gofmt` / `go vet` / 端点 registry |

### Workload

- Size: L
- Basis: 8 个非证据文件（1 产品文件 + 1 新测试 + 3 既有测试适配 + 1 执行器 + 2 文档）、6 条证据行、触碰 API 契约（3 端点权限面）与权限文档；无 migration、无跨仓依赖、无前端改动
- Confidence: high（判据、fake IAM、一次性 PG、证据执行器骨架均已在 #2249/#2766/#2934/#2958 落地；风险集中在 7 处既有测试 actor 适配，已在 §2 逐条列出）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2971/R1-redgreen.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2971/R2-role-matrix.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2971/R3-search-scope.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2971/R4-lookup-gate.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2971/R5-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2971/R6-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*

