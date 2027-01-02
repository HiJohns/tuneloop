## Accepted Plan (Rev 1)

Issue: #3886 — [Bug][Backend] GET /api/users/check 被自动租户作用域过滤，跨租户/零租户已注册用户恒返回 exists=false
Checks-Index: v1
Tags: bug, status:todo, size:S

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "backend/handlers/user_staff.go,backend/handlers/user_check_scope_3886_test.go,scripts/verify-3886.sh" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:S`（流程/工作量类别标签，不是 checks 模块；登记于 Decision Lock D6，不静默忽略）。
> * `frontend-diag.md` / `enum-validation.md`：本单无前端页面/组件改动，也无新增/修改枚举值，按内联最小步骤核对后记录 `SKIP:CHECK_NOT_SELECTED frontend-diag`（无前端 diff）与 `SKIP:CHECK_NOT_SELECTED enum-validation`（无新枚举/字段）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `sed` / `grep` / selector / `api-endpoint-check.sh` / `plan-lint.sh` / `contract-tokens.sh`），未运行 `go build/test/vet` / 全量 pre-ready，未创建 worktree，未修改任何业务代码。运行期/测试证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 尾部近期上下文（无与 #3886 相反裁定）。
> * **Core Update Required**：否。本单修复 `GET /api/users/check` 的自动租户作用域缺陷，与 #2428「平台级全局查重」既有口径一致；核心文档（`AGENTS.md` / `docs/spec/{features,api/api,ui/ui,permissions}.md`）均未定义该接口的租户过滤契约，不需要改核心文档。
> * **不拆分**：单一后端 handler 缺陷 + 1 个回归测试文件 + 1 个宽 2 行证据 runner，远小于拆分阈值。

## 0. 现状核对（只读，baseline `c1bf1a4cf`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | `CheckUserExists` 取 `tenantID := middleware.GetTenantID(ctx)`，用 `db := database.GetDB().WithContext(ctx)` 执行 `db.Where("deleted_at IS NULL AND (phone = ? OR email = ? OR username = ?)").Find(&users)` | `backend/handlers/user_staff.go:3132-3167` | 生产路由 `authRequired.GET("/users/check", staffHandler.CheckUserExists)` 经 `IAMInterceptor` 给 ctx 写入 `database.SetTenantID(ctx, tenantID)`，GORM `addTenantScope` 自动追加 `users.tenant_id = <请求租户>`，导致跨租户/零租户用户查不到 |
| F2 | `addTenantScope` 在 `db.Statement.Context` 带 `TenantIDKey` 时自动追加 `clause.Eq{Column: users.tenant_id, Value: tenantID}`；`ExplicitTenantScopeOnly(ctx)` 可让该回调跳过注入；`middleware.GetTenantID(ctx)` 读的是 `middleware.ContextKeyTenantID`（独立键） | `backend/database/db.go:72,103-130,143-153`；`backend/middleware/iam.go:272-273,372-373,470-475` | handler 注释写「本地不再按 tenant 过滤」但未调用 `ExplicitTenantScopeOnly`，注释与实现不符 |
| F3 | 自动作用域生效时 `same_tenant` 判定（`u.TenantID == tenantID`）依赖原始请求租户，不能直接清掉 `ContextKeyTenantID`；`resolveMerchantNameByScope` 查 `merchants` 用 `db.Table("merchants")`（无 schema → 当前不被 `addTenantScope` 注入），但为防未来回归应显式传显式作用域 DB | `backend/handlers/user_staff.go:3170-3185`；`backend/handlers/merchant_name_resolve.go:21-51` | 修复需保留请求租户用于 `same_tenant`，仅对本地 `users` 查询（及商户名解析）关闭自动租户过滤 |
| F4 | 既有单测 `checkUser2428` 只在请求 ctx 写入 `middleware.ContextKeyTenantID`，**未**调用 `database.SetTenantID`；测试库 `SetupTestDB` 已注册生产租户回调，但没有 database tenant key 时 `addTenantScope` 直接 return，因此测试绿灯掩盖缺陷 | `backend/handlers/user_check_conflict_2428_test.go:18-37`；`backend/handlers/testfixtures/db.go:300-326` | 需新增测试上下文同时写入 middleware 与 database 两套 key（镜像生产 `IAMInterceptor`），并在用例内断言自动作用域确已激活 |
| F5 | `#2734` 用例 `TestCheckUserExists2734_MerchantNameByOrg` 使用 `testutil.TestActor.InjectContext`（同时写 middleware + database 两套 key），但其 actor 租户 = 冲突用户租户（`merchantOrg`），同租户查询不会被 auto-scope 过滤，故未暴露本缺陷 | `backend/handlers/merchant_name_resolve_2734_test.go:244-286`；`backend/testutil/role_factory.go:80-99` | 该用例在修复后必须继续通过（同租户行为不变），纳入 R2 回归 |
| F6 | 预生产只读核对（Issue 正文）：系统管理员 `tid=3cfa99da-...` 查 `13900003224`（`tenant_id=零 UUID`）与 `linwx1978@163.com`（`tenant_id=bd6bfa4b-...`）均返回 `exists:false`；IAM fallback `ListUsers()` 只取到前 20 条仍未命中 | Issue #3886 正文 | 本次修复后本地查询即可命中同租户/跨租户/零租户用户；IAM 分页兜底不在本单范围 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| `GET /api/users/check` 执行平台级全局查重，不受请求租户自动作用域限制：使用 `database.ExplicitTenantScopeOnly(ctx)`（或等价）后再 `Find` | D1：`CheckUserExists` 用 `database.GetDB().WithContext(database.ExplicitTenantScopeOnly(ctx))` 作为本地用户查询句柄，`Where(deleted_at IS NULL AND (phone/email/username ...))` 保持平台级全局过滤 |
| 保留原始请求租户用于 `same_tenant` 判定，不破坏 `middleware.GetTenantID(ctx)` | D1：`tenantID := middleware.GetTenantID(ctx)` 保持不变；仅构造显式作用域 DB 句柄用于查询，`same_tenant` 仍比较 `u.TenantID == tenantID` |
| 同租户、跨租户、零租户已注册用户均返回 `exists:true`，`same_tenant` / `merchant_name` / 掩码字段正确 | D2：新增 `TestCheckUserExistsAutoScope3886` 覆盖同租户（`same_tenant=true`）、跨租户（`same_tenant=false` 且 `merchant_name` 命中商户 B）、零租户自注册 USER（`exists=true`，`same_tenant=false`）、不存在账号（`exists=false`），并断言掩码字段不含明文 |
| 补回归测试：测试上下文必须激活 GORM auto-scope（`database.SetTenantID(ctx, tenantA)`） | D2：测试 middleware 同时设置 `database.SetTenantID(ctx, tenantID)` 与 `middleware.ContextKeyTenantID`，并在调用 handler 前用一次普通 `db.WithContext(SetTenantID(...))` 计数断言 auto-scope 真的生效（只命中 tenantA 的 1 行而非全表 3 行）；同时保留既有 `#2428`/`#2734` 测试不翻转 |
| 不存在的账号仍返回 `exists=false` | D2：用例断言不存在手机号返回 `exists=false`（并保证 IAM fallback 不误命中） |
| 缺陷同时影响商户「添加管理员」与网点「添加成员」；修复部署后需重新走查 #3809 两处人工验收流程 | Out of Scope：本单只修后端接口与回归测试；#3809 的前端重复检测已在代码中，端到端人工验收属 acceptance/部署侧流程，不在 `/work` 本地执行 |

## 1. 实现设计（实现前锁定）

### D1 `CheckUserExists` 关闭自动租户作用域（`backend/handlers/user_staff.go`）

- 保留 `ctx := c.Request.Context()` 与 `tenantID := middleware.GetTenantID(ctx)`。
- 将本地查询句柄改为：
  - `db := database.GetDB().WithContext(ctx)`（保留原句柄用于不涉租户过滤的读取）；
  - `scopeDB := database.GetDB().WithContext(database.ExplicitTenantScopeOnly(ctx))`；
  - `scopeDB.Where(query, args...).Find(&users)`（`query` 仍是 `deleted_at IS NULL AND (...)`，不加 `tenant_id` 条件）。
- 在 `conflictList` 循环中把 `resolveMerchantNameByScope(db, u.TenantID, u.OrgID)` 改为 `resolveMerchantNameByScope(scopeDB, u.TenantID, u.OrgID)`：`merchants` 当前用 `Table("merchants")` 本就不被 schema 作用域过滤，传 `scopeDB` 是显式化防未来回归（#2734 语义不变：按 org 锚解析，歧义返回空串）。
- IAM fallback、响应 JSON 结构、`same_tenant` 计算（`u.TenantID == tenantID`）、`matched_fields`、掩码函数全部保持原样；`middleware.ContextKeyTenantID` 未被修改，`middleware.GetTenantID(ctx)` 行为不变。
- 在注释中补充 `#3886` 说明：本接口按 #2428 为平台级全局查重，必须用 `ExplicitTenantScopeOnly` 跳过自动租户过滤，否则 `IAMInterceptor` 写入的 `database.TenantIDKey` 会让跨租户/零租户用户被过滤成 0 行。

### D2 新增回归测试（`backend/handlers/user_check_scope_3886_test.go`）

- 复用 `testfixtures.SetupTestDB(t)`（遵守测试夹具契约：不自建连接、不做局部 DDL/TRUNCATE）；全部走真实 gin 路由 `GET /api/users/check` → `(&UserStaffHandler{}).CheckUserExists`。
- helper `checkUser3886(t, db, tenantID, query)`：
  - middleware 镜像生产 `IAMInterceptor`：先 `database.SetTenantID(c.Request.Context(), tenantID)`，再 `context.WithValue(..., middleware.ContextKeyTenantID, tenantID)`；
  - 返回 `data` map，并用 `t.Logf` 输出契约 token（值均为整数，匹配 `verify_lib_emit`）。
- `TestCheckUserExistsAutoScope3886` 流程：
  1. seed：`tenantA`、`tenantB`、`zeroTenant = 00000000-0000-0000-0000-000000000000`；
     - 同租户用户：`TenantID=tenantA, OrgID=tenantA, Username=same3886, Phone=13811110001, Name=同租户用户`；
     - 跨租户用户：`TenantID=tenantB, OrgID=tenantB, Username=cross3886, Phone=13811110002, Name=跨租户用户`；并 seed `Merchant{TenantID: tenantB, OrgID: tenantB, Name: "跨租户商户3886", Status: "active"}`；
     - 零租户用户：`TenantID=zeroTenant, OrgID=zeroTenant, Username=zero3886, Phone=13811110003, Name=零租户用户`。
  2. **auto-scope 激活自证**：`db.WithContext(database.SetTenantID(context.Background(), tenantA)).Model(&models.User{}).Count(&n)` → `n == 1`（若回调未注册会得到 3，测试显式失败）；输出 `R1_AUTOSCOPE_ACTIVE=1`。
  3. 以 `tenantA` 调 `GET /api/users/check?phone=13811110001` → `exists=true`、`same_tenant=true`、`phone_masked=138****0001`；输出 `R1_SAME_TENANT_EXISTS=1`、`R1_SAME_TENANT_FLAG=1`。
  4. 以 `tenantA` 调 `GET /api/users/check?phone=13811110002` → `exists=true`、`same_tenant=false`、`merchant_name=="跨租户商户3886"`、`phone_masked=138****0002`、响应体不含明文手机号；输出 `R1_CROSS_TENANT_EXISTS=1`、`R1_CROSS_TENANT_FLAG=0`、`R1_CROSS_MERCHANT_NAME_OK=1`。
  5. 以 `tenantA` 调 `GET /api/users/check?phone=13811110003`（零租户用户）→ `exists=true`、`same_tenant=false`；输出 `R1_ZERO_TENANT_EXISTS=1`、`R1_ZERO_TENANT_FLAG=0`。另以 `username=zero3886` 查询断言同样 `exists=true`。
  6. 以 `tenantA` 调 `GET /api/users/check?phone=19900003886` → `exists=false`；输出 `R1_MISSING_EXISTS=0`。
- 不修改既有测试文件（`user_check_conflict_2428_test.go`、`merchant_name_resolve_2734_test.go`）；既有断言不翻转：
  - `TestCheckUserExistsPlatformScope_2428`（同/跨租户与掩码）、`TestCheckUserExistsIAMFallback_2428`（IAM 兜底）保持；
  - `TestCheckUserExists2734_MerchantNameByOrg`（`same_tenant` 商户名按 org 锚）保持。

### D3 证据 runner `scripts/verify-3886.sh`（新增）

- 沿用 `scripts/verify-3808.sh` 结构：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3886`；末行 `verify_lib_finish 3886`；`verify_lib_dirty` 排除 `docs/evidence/3886` 与 `tmp`；支持 `r1|r2|all`；重命令经 `heavy-run.sh --scope host`。
- `r1` → `docs/evidence/3886/R1-autoscope-checks.txt`：`cd backend && go test ./handlers -run '^TestCheckUserExistsAutoScope3886$' -count=1 -v`，提取并断言 10 个 token（`R1_AUTOSCOPE_ACTIVE=1`、`R1_SAME_TENANT_EXISTS=1`、`R1_SAME_TENANT_FLAG=1`、`R1_CROSS_TENANT_EXISTS=1`、`R1_CROSS_TENANT_FLAG=0`、`R1_CROSS_MERCHANT_NAME_OK=1`、`R1_ZERO_TENANT_EXISTS=1`、`R1_ZERO_TENANT_FLAG=0`、`R1_MISSING_EXISTS=0`、`R1_GO_TEST_EXIT=0`），输出 `R1_GO_TEST_EXIT`。
- `r2` → `docs/evidence/3886/R2-regression-build.txt`：`cd backend && go build ./...` + `cd backend && go test ./handlers -run 'TestCheckUserExists' -count=1 -timeout 10m`；输出 `R2_GO_BUILD_EXIT=0`、`R2_REGRESSION_EXIT=0`。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3886.sh all` 生成 R1/R2 产物，独立重跑 `r1`/`r2` 确认 exit 0，并写 `docs/evidence/3886/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied=["light-heavy.md","verification-matrix.md","plan-completeness.md","frontend-diag.md","enum-validation.md"]`）与 `docs/evidence/3886/pre-ready-3886.json`。

## 被翻转的既有断言（语义变更强制清单）

本单无既有断言翻转；`#2428` / `#2734` 的同租户、跨租户、掩码与商户名断言均继续成立。保持不变清单如下：

| 文件:行 | 期望 | 理由 |
|---|---|---|
| `backend/handlers/user_check_conflict_2428_test.go:43-86` | 跨租户命中 `exists=true`、`same_tenant=false`、`merchant_name="B 商户"`、`phone_masked="********"`；同租户 `same_tenant=true`、`138****5678`；无冲突 `exists=false` | 修复后本地全局查重命中范围扩大但响应字段契约不变 |
| `backend/handlers/user_check_conflict_2428_test.go:88-112` | 本地无命中时 IAM fallback `source=iam`、`username_masked` 正确 | 未改 IAM fallback 分支 |
| `backend/handlers/merchant_name_resolve_2734_test.go:244-286` | 冲突清单按 org 锚解析 `merchant_name="cadenza"` | 仍以显式作用域句柄调用同一 `resolveMerchantNameByScope` |

## Dependencies

无

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| `GET /api/users/check` 对已注册的跨租户/零租户用户返回 `exists:false` | 管理员（请求租户 A）在商户/网点添加成员弹窗失焦查询 `phone`/`email`/`username`，目标用户 `tenant_id` 为零 UUID 或他租户 | `CheckUserExists` 使用带请求 ctx 的 DB，GORM `addTenantScope` 按 `database.TenantIDKey` 注入 `users.tenant_id = 请求租户`，与注释 #2428「平台级查重」相违背 | `checkUser2428` 只写 `middleware.ContextKeyTenantID` 未写 `database.SetTenantID`，`addTenantScope` 在测试中未激活，生产路径缺陷不可见 | 任何调用 `database.GetDB().WithContext(ctx)` 做平台级/跨租户查重的 handler（如 `personnel.go`、`user_staff.go:3311` 已用 `ExplicitTenantScopeOnly` 的正确样例） | `backend/handlers/user_staff.go` `CheckUserExists` 查询句柄显式调用 `database.ExplicitTenantScopeOnly(ctx)` | R1 跨租户/零租户用例修复前 `exists=false` → 修复后 `exists=true`（`R1_CROSS_TENANT_EXISTS=1`、`R1_ZERO_TENANT_EXISTS=1`） | 回归测试必须同时注入 middleware 与 database 两套租户 key，并自证 auto-scope 激活（计数=1 而非全表 3） |
| 同租户查重/`same_tenant` 判定可能被误伤 | 修复时若直接清空 ctx 的 `ContextKeyTenantID` 或改用无租户 ctx 丢失请求租户 | `same_tenant` 依赖 `middleware.GetTenantID(ctx)`；错误地清除 middleware 键会导致同租户标记恒 false | 若无同租户断言，跨租户修复可能破坏同租户展示 | `CheckUserExists` 内部 `same_tenant`、`matched_fields`、掩码输出 | 保留 `tenantID := middleware.GetTenantID(ctx)`，仅对数据库查询使用 `ExplicitTenantScopeOnly(ctx)` | R1 同租户用例断言 `R1_SAME_TENANT_FLAG=1`；修复前若误用空租户该 token 变 0 | 修复只关闭 GORM 自动作用域，不改 middleware 键；同/跨租户成对断言 |
| 跨租户命中后 `merchant_name` 可能被 auto-scope 吞成空串 | 跨租户用户命中后调用 `resolveMerchantNameByScope(db, ...)`，若未来 `merchants` 查询带上 schema/自动作用域 | 目前 `uniqueMerchantName` 用 `Table("merchants")` 无 schema 才未被过滤；传带请求租户的 `db` 是隐患 | 既有 `#2734` 测试 actor 租户与冲突用户同租户，未测跨租户商户名解析 | `resolveMerchantNameByScope` 的其他调用点依赖 `Table(...)` 免过滤 | 传入 `scopeDB`（显式作用域）并保留 org 锚优先语义 | R1 跨租户用例断言 `merchant_name=="跨租户商户3886"`（`R1_CROSS_MERCHANT_NAME_OK=1`）；若被过滤则变 0 | 平台级查重的展示字段统一用显式作用域 DB 句柄，避免依赖 `Table` 的无 schema 偶然性 |
| 零租户（自注册 USER）用户无法被管理员查重命中 | 目标用户 `users.tenant_id=00000000-...`，管理员请求租户为真实 UUID | 自动作用域把 `tenant_id = 请求租户` 强加上去，零 UUID 行被排除 | 既有测试的跨租户用户 `tenant_id=tenantB` 仍非零 UUID，未覆盖零租户形态 | 预生产 `13900003224` 即零租户自注册用户 | `ExplicitTenantScopeOnly(ctx)` 后仅按 `deleted_at IS NULL` 与标识字段匹配 | R1 零租户用例 seed `zeroTenant` 用户，修复前 `R1_ZERO_TENANT_EXISTS=0` → 修复后 1 | 回归夹具显式包含零 UUID 租户用户，覆盖生产常见自注册形态 |
| 回归测试再次出现「未激活 auto-scope」的假绿 | 后续维护把测试 helper 简化为只写 middleware key | `addTenantScope` 只在 `database.TenantIDKey` 存在时注入，测试不写则绕过生产行为 | 原 `checkUser2428` 正是该盲区 | 所有经 `ExplicitTenantScope` / `IAMInterceptor` 的 handler 测试 | D2 helper 同时写两套 key + 用例内 `Count` 自证 auto-scope 生效；输出 `R1_AUTOSCOPE_ACTIVE` | 若回调未注册，`R1_AUTOSCOPE_ACTIVE=0` 且用例失败，verify 输出 `RESULT: FAIL` | 回归测试自带「auto-scope 激活」断言，防止测试与生产上下文漂移 |
| 该缺陷导致 #3809 前端重复账号阻断端到端不可触发 | 前端在输入框失焦调用 `/users/check`，收到 `exists:false` 故不显示「该用户已注册」且不禁用确认按钮 | 根因同上（后端接口恒返回 false），前端逻辑本身正确 | #3809 前端验收依赖后端真实查重结果，前后端各自单测均未覆盖端到端 | 商户「添加管理员」与网点「添加成员」两个弹窗共用 `/users/check` | 后端 `CheckUserExists` 全局查重修复；前端不修改 | R1 断言跨租户/零租户返回 `exists=true`，为 #3809 前端阻断提供真实数据；部署后人工走查由 acceptance 侧执行 | 关联单验收需带真实预生产数据 walkthrough；本单 Out of Scope 显式登记两处人工走查 |
| 现有 `#2428`/`#2734` 测试若被改写可能掩盖回归 | 修复时顺手改旧测试 helper 的上下文 | 旧测试覆盖 IAM fallback、掩码、商户名 org 锚等契约 | 若删除或弱化旧断言会丢契约保护 | 同文件其他 `CheckUserExists` 相关测试 | 不改既有测试文件，新增独立测试文件 `user_check_scope_3886_test.go` 并纳入 R2 定向回归 | R2 跑三个既有用例，任一失败 `R2_REGRESSION_EXIT=1` | 新用例独立文件，既有断言零修改零翻转 |
| 编译或其它 handler 受改动影响 | `user_staff.go` 改动引入语法/类型错误或影响相邻逻辑 | 修改单函数但共享文件较大 | 只跑定向测试无法发现同包编译错误 | `BatchDeleteUsers`、`ResetPassword` 等相邻 handler | 只修改 `CheckUserExists` 局部查询句柄，不改共享 helper | R2 `go build ./...` 通过（`R2_GO_BUILD_EXIT=0`）且既有用例通过 | 证据合同固定 `go build ./...` + 定向回归，不做全量 `go test ./...`（遵守 #2651 吞吐规则） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 平台级查重：在 auto-scope 激活（请求租户 tenantA）下，同租户/跨租户/零租户用户均命中，`same_tenant` 与 `merchant_name` 正确，不存在账号 `exists=false` | `backend/handlers/user_staff.go`、`backend/handlers/user_check_scope_3886_test.go`、`scripts/verify-3886.sh` | `bash scripts/verify-3886.sh r1`（真实 gin 路由 `GET /api/users/check` → `CheckUserExists` + 一次性测试库；测试 middleware 写入 `database.SetTenantID` + `middleware.ContextKeyTenantID`） | 请求租户 tenantA；库内 seed 同租户（tenantA）、跨租户（tenantB + 商户「跨租户商户3886」）、零租户（zero UUID）用户各 1 行；另查不存在手机号 | backend Go（handlers） | auto-scope 自证普通查询仅命中 tenantA 1 行；same 命中 `exists=true,same_tenant=true`；cross 命中 `exists=true,same_tenant=false,merchant_name=跨租户商户3886`；zero 命中 `exists=true,same_tenant=false`；missing `exists=false`；token `R1_AUTOSCOPE_ACTIVE=1` `R1_SAME_TENANT_EXISTS=1` `R1_SAME_TENANT_FLAG=1` `R1_CROSS_TENANT_EXISTS=1` `R1_CROSS_TENANT_FLAG=0` `R1_CROSS_MERCHANT_NAME_OK=1` `R1_ZERO_TENANT_EXISTS=1` `R1_ZERO_TENANT_FLAG=0` `R1_MISSING_EXISTS=0` `R1_GO_TEST_EXIT=0` | `bash scripts/verify-3886.sh r1` → `docs/evidence/3886/R1-autoscope-checks.txt` |
| R2 编译与既有契约回归：`go build ./...` 通过；既有 `#2428`（平台级查重 + IAM fallback）与 `#2734`（商户名按 org 锚）断言不翻转 | `backend/handlers/user_staff.go`、`scripts/verify-3886.sh`（回归既有 #2428/#2734 测试，未修改） | `bash scripts/verify-3886.sh r2`（`cd backend && go build ./...` + `cd backend && go test ./handlers -run ... -count=1`） | fix commit 后干净工作树；依赖测试库可用 | backend Go（handlers） | `R2_GO_BUILD_EXIT=0` `R2_REGRESSION_EXIT=0` | `bash scripts/verify-3886.sh r2` → `docs/evidence/3886/R2-regression-build.txt` |

### Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | behavior | 真实 gin handler + 一次性测试库，断言 auto-scope 激活与 HTTP 响应字段 |
| R2 | static | `go build ./...` + 定向既有回归测试（无 UI 行） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 一次性测试库：tenantA/tenantB/zero UUID；seed 同租户用户（phone 13811110001）、跨租户用户（phone 13811110002，tenantB，orgB）+ 商户「跨租户商户3886」（tenantB/orgB）、零租户用户（phone 13811110003，zero UUID）；请求 ctx 由 middleware 同时写 `database.SetTenantID(ctx, tenantA)` 与 `middleware.ContextKeyTenantID=tenantA` | `bash scripts/verify-3886.sh r1`（`go test ./handlers -run '^TestCheckUserExistsAutoScope3886$'`，路由 `GET /api/users/check` → `CheckUserExists`） | `docs/evidence/3886/R1-autoscope-checks.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_AUTOSCOPE_ACTIVE=1` `R1_SAME_TENANT_EXISTS=1` `R1_SAME_TENANT_FLAG=1` `R1_CROSS_TENANT_EXISTS=1` `R1_CROSS_TENANT_FLAG=0` `R1_CROSS_MERCHANT_NAME_OK=1` `R1_ZERO_TENANT_EXISTS=1` `R1_ZERO_TENANT_FLAG=0` `R1_MISSING_EXISTS=0` `R1_GO_TEST_EXIT=0` | 修复前 handler 使用带请求 ctx 的 DB → 跨租户/零租户用例 `exists=false`（`R1_CROSS_TENANT_EXISTS=0`、`R1_ZERO_TENANT_EXISTS=0`）且 `R1_GO_TEST_EXIT=1`；若测试未激活 auto-scope → `R1_AUTOSCOPE_ACTIVE=0`；若误清 middleware 租户 → `R1_SAME_TENANT_FLAG=0`；若商户名被过滤 → `R1_CROSS_MERCHANT_NAME_OK=0` |
| R2 | fix commit 后干净工作树；`backend` Go module 依赖可用；保留既有 `user_check_conflict_2428_test.go`、`merchant_name_resolve_2734_test.go` | `bash scripts/verify-3886.sh r2`（`go build ./...` + 定向 `go test ./handlers -run ... -count=1`） | `docs/evidence/3886/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_GO_BUILD_EXIT=0` `R2_REGRESSION_EXIT=0` | 编译失败 → `R2_GO_BUILD_EXIT=1`；`#2428` 平台级查重/IAM fallback 或 `#2734` 商户名回归失败 → `R2_REGRESSION_EXIT=1` |

### Assertions

- **R1**：`R1_AUTOSCOPE_ACTIVE=1`、`R1_SAME_TENANT_EXISTS=1`、`R1_SAME_TENANT_FLAG=1`、`R1_CROSS_TENANT_EXISTS=1`、`R1_CROSS_TENANT_FLAG=0`、`R1_CROSS_MERCHANT_NAME_OK=1`、`R1_ZERO_TENANT_EXISTS=1`、`R1_ZERO_TENANT_FLAG=0`、`R1_MISSING_EXISTS=0`、`R1_GO_TEST_EXIT=0`。用户面语义：管理员输入已注册账号（同租户/跨租户/零租户）时前端收到 `exists=true` 且 `same_tenant`/`merchant_name`/掩码字段正确，未注册账号仍 `exists=false`。
- **R2**：`R2_GO_BUILD_EXIT=0`、`R2_REGRESSION_EXIT=0`。
- **provenance**：2 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3886` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、无 `-run` 的 `go test` 行；不得使用 `tmp/` 或仓库外路径作为产物；不得以静态 grep 代替 R1 的真实 handler/DB 行为断言。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3886/R1-autoscope-checks.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3886/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3886.sh r1` | `docs/evidence/3886/R1-autoscope-checks.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；定向用例 `-run ^TestCheckUserExistsAutoScope3886$` 输出 `R1_AUTOSCOPE_ACTIVE=1` `R1_SAME_TENANT_EXISTS=1` `R1_SAME_TENANT_FLAG=1` `R1_CROSS_TENANT_EXISTS=1` `R1_CROSS_TENANT_FLAG=0` `R1_CROSS_MERCHANT_NAME_OK=1` `R1_ZERO_TENANT_EXISTS=1` `R1_ZERO_TENANT_FLAG=0` `R1_MISSING_EXISTS=0` `R1_GO_TEST_EXIT=0` | `R1_AUTOSCOPE_ACTIVE=1` `R1_SAME_TENANT_EXISTS=1` `R1_SAME_TENANT_FLAG=1` `R1_CROSS_TENANT_EXISTS=1` `R1_CROSS_TENANT_FLAG=0` `R1_CROSS_MERCHANT_NAME_OK=1` `R1_ZERO_TENANT_EXISTS=1` `R1_ZERO_TENANT_FLAG=0` `R1_MISSING_EXISTS=0` `R1_GO_TEST_EXIT=0` | 修复前带请求 ctx 的 DB 查询被 auto-scope 过滤 → `R1_CROSS_TENANT_EXISTS=0` 或 `R1_ZERO_TENANT_EXISTS=0` 且 `R1_GO_TEST_EXIT=1`；测试未激活 auto-scope → `R1_AUTOSCOPE_ACTIVE=0`；清错 middleware 租户 → `R1_SAME_TENANT_FLAG=0`；商户名被过滤 → `R1_CROSS_MERCHANT_NAME_OK=0` | dev |
| R2 | `bash scripts/verify-3886.sh r2` | `docs/evidence/3886/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`cd backend && go build ./...` 与定向回归 `-run TestCheckUserExists` 输出 `R2_GO_BUILD_EXIT=0` `R2_REGRESSION_EXIT=0` | `R2_GO_BUILD_EXIT=0` `R2_REGRESSION_EXIT=0` | 编译失败 → `R2_GO_BUILD_EXIT=1`；`#2428` 平台级查重/IAM fallback 或 `#2734` 商户名 org 锚任一失败 → `R2_REGRESSION_EXIT=1` | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3886 正文：生产现象、预生产数据（`13900003224` 零租户、`linwx1978@163.com` 跨租户）、根因（`middleware/iam.go:272/372` `SetTenantID` → `database/db.go:103-130` `addTenantScope`）与期望（`ExplicitTenantScopeOnly` 保留 `same_tenant` 原租户；测试激活 auto-scope）。
  2. 实现真值（baseline `c1bf1a4cf`）：`backend/handlers/user_staff.go:3132-3215`（`CheckUserExists` 当前包含三段：本地 Find / IAM fallback / 响应）；`backend/database/db.go:103-153`；`backend/middleware/iam.go:272-273,372-373,470-475`；`backend/handlers/merchant_name_resolve.go:21-51`。
  3. 端点权威：`backend/main.go:557` 注册 `authRequired.GET("/users/check", staffHandler.CheckUserExists)`；本单不新增/不改路由；`bash scripts/api-endpoint-check.sh --check docs/evidence/3886/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
  4. 测试基线：`backend/handlers/user_check_conflict_2428_test.go`（`checkUser2428` 上下文盲区、平台级查重与 IAM fallback 断言）；`backend/handlers/merchant_name_resolve_2734_test.go:244-286`；`backend/testutil/role_factory.go:80-99`（`InjectContext` 同时写 middleware+database key）；`testfixtures.SetupTestDB` 统一夹具入口。
- **差异核对（只读，baseline `c1bf1a4cf`）**：F1–F6 为现状与 Issue 期望差异清单；差异仅落在 `CheckUserExists` 查询句柄、商户名解析句柄、新增回归测试与 verify runner；无迁移/新端点/前端改动。若 `/work` 前基线漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，来自 `backend/main.go` 注册；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/users/check` | `backend/main.go:557`；`backend/handlers/user_staff.go` `CheckUserExists` | 本单修复的 handler 入口：本地用户查询改用 `ExplicitTenantScopeOnly(ctx)` 句柄，保留请求租户用于 `same_tenant` |

- **损坏输入拒绝**
  - `tenantID` 为空（非 `authRequired` 或异常上下文）时行为保持既有：`same_tenant` 仅与请求租户比较，查询仍按平台级；不新增 panic 路径。
  - 查询数据库错误仍返回 `500/50000`（不静默吞错）；参数全空仍返回 `400/40001`。
  - 响应不泄漏完整 phone/email/username（沿用既有掩码与 `matched_fields`）。
- **工具预检 / 盲区**
  1. 本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check --extract` / `plan-lint` / `contract-tokens --lint-plan`），未运行 Go 编译/测试/全量 pre-ready/未创建 worktree。
  2. 测试使用一次性测试库（`testfixtures.SetupTestDB`）+ 真实 gin 路由，覆盖 GORM auto-scope 回调、`ExplicitTenantScopeOnly` 与响应字段；不模拟 handler 内部函数。盲区：不覆盖真实 IAM 服务（既有 `TestCheckUserExistsIAMFallback_2428` 用 httptest stub 覆盖）；不覆盖预生产真机/浏览器端到端走查（acceptance 阶段人工执行）。
  3. 测试夹具严格复用 `testfixtures`（遵守测试夹具契约），新增测试文件不引入 `gorm.Open`/局部 DDL/TRUNCATE。
  4. `verify-3886.sh` 只做定向 `go test -run` 与 `go build ./...`，不运行全量 `go test ./...`（#2651 吞吐规则）；重命令经 `heavy-run.sh --scope host`。

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|---|---|
| D1 | 修复层级：仅在 `CheckUserExists` 对本地 `users` 查询（及商户名解析句柄）使用 `database.ExplicitTenantScopeOnly(ctx)`；不修改 `database.SetTenantID`/`addTenantScope` 全局回调（避免影响所有租户隔离调用点）；不修改 `IAMInterceptor` | Architect 已锁定（Issue 期望 + #2428/#2261 口径） |
| D2 | 保留请求租户：`tenantID := middleware.GetTenantID(ctx)` 不变，`same_tenant = (u.TenantID == tenantID)` 语义不变；不清空 `middleware.ContextKeyTenantID` | Architect 已锁定（Issue 期望「保留原始请求租户用于 same_tenant」） |
| D3 | 测试上下文：新增独立测试文件 `backend/handlers/user_check_scope_3886_test.go`，helper 同时写 `database.SetTenantID` + `middleware.ContextKeyTenantID` 镜像生产 `IAMInterceptor`，并用普通查询计数自证 auto-scope 激活；不改既有 `#2428`/`#2734` 测试文件 | Architect 已锁定（Issue 明确要求测试激活 auto-scope；零翻转见上表） |
| D4 | 证据范围：R1 定向行为测试（同/跨/零/缺失租户 + 掩码 + 商户名 + auto-scope 自证）；R2 `go build ./...` + 既有 `#2428`/`#2734` 定向回归；不把全量 `go test ./...` 写入合同行 | Architect 已锁定（#2651 吞吐规则；证据合同行级命令含 `-run`） |
| D5 | IAM fallback 与分页问题不在本单：本地全局查重命中后不再走 IAM fallback；`ListUsers()` 仅 20 条的分页缺陷另立跟进，不改 `services/iam_client.go` | Architect 已锁定（避免跨单扩张；见 Out of Scope） |
| D6 | 选择器/标签登记：`WARN:CHECK_UNKNOWN_TAG status:todo`/`size:S` 为流程/工作量标签；selector 返回 5 模块（`light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`frontend-diag.md`/`enum-validation.md`），`checks_applied` 按此写入；未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED` | Architect 已锁定 |
| D7 | Core Update：无。核心文档未定义 `/api/users/check` 租户契约；本单行为与 #2428 既接口径一致，不改 `docs/spec/*` / `AGENTS.md` / `README.md` | Architect 已锁定 |

## Out of Scope

- 不修改前端 `frontend-pc/src/components/MerchantMemberManagement.jsx`、`SiteMemberApplyModal.jsx`、`utils/memberDuplicateGuard.js`（#3809 前端阻断逻辑已存在，本单只修后端查重接口）；部署后两处人工走查归 acceptance/部署侧，不作为 `/work` 未完成项。
- 不修改 `services.NewIAMClient().ListUsers()` 的分页/截断逻辑或 IAM fallback 行为；不修改 `backend/database/db.go` 的全局 `addTenantScope` / `SetTenantID` 语义；不修改 `backend/middleware/iam.go`。
- 不修改 `backend/handlers/merchant.go`、`personnel.go`、`user_staff.go` 其他 handler（如 `ResetPassword` 已用 `ExplicitTenantScopeOnly` 的正确路径）。
- 不新增/修改 API 路由、错误码、DB 模型/迁移/SQL；不修改既有 `#2428`/`#2734` 测试断言。
- 不修改 `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`README.md`、`AGENTS.md` 与历史 `docs/evidence/**` 快照。
- 不运行全量 `go test ./...` / 全量 pre-ready / 预生产部署；真实预生产数据回评属部署侧，人工步骤由 acceptance 阶段确认。

### Workload

- Size: S
- Basis: 1 个后端 handler 文件局部修改（1 处查询句柄 + 1 处商户名解析句柄 + 注释）+ 1 个新增 Go 回归测试文件（1 个用例覆盖 5 类断言 + auto-scope 自证）+ 1 个 verify runner（2 行合同/R1–R2 产物）+ plan/evidence/pre-ready 元数据；无 DB 迁移/新端点/前端改动；重命令仅 `go build ./...` 与定向 `go test -run`。
- Confidence: high（缺陷根因、生产中间件上下文写入路径、既有测试盲区均已只读核对；新增用例可直接复用 `testfixtures.SetupTestDB` 与 `#2428` helper 模式）。

### Files（变更文件清单）

实现/测试/证据脚本：

- `backend/handlers/user_staff.go`
- `backend/handlers/user_check_scope_3886_test.go`
- `scripts/verify-3886.sh`

证据与计划元数据：

- `docs/evidence/3886/plan.md`
- `docs/evidence/3886/R1-autoscope-checks.txt`
- `docs/evidence/3886/R2-regression-build.txt`
- `docs/evidence/3886/evidence.json`
- `docs/evidence/3886/pre-ready-3886.json`

## 实施步骤（work 执行清单）

1. **修复 `backend/handlers/user_staff.go`（D1）**：在 `CheckUserExists` 中保留 `tenantID := middleware.GetTenantID(ctx)`；构造 `scopeDB := database.GetDB().WithContext(database.ExplicitTenantScopeOnly(ctx))`（并向 `database` 包已有导入使用）；本地用户查询改用 `scopeDB.Where(query, args...).Find(&users)`；`resolveMerchantNameByScope(scopeDB, u.TenantID, u.OrgID)`；补充 `#3886` 注释说明平台级查重与保留 middleware 租户的原因；不改 IAM fallback / 响应字段 / 掩码 / 相邻 handler。
2. **新增 `backend/handlers/user_check_scope_3886_test.go`（D2）**：按 D2 写 `checkUser3886` helper 与 `TestCheckUserExistsAutoScope3886`，先跑修复前对照确认红绿（预期修复前 auto-scope 激活下跨/零租户用例失败）；实现 `t.Logf` 输出 10 个 `R1_*` token（数值整数）。确认不修改既有测试文件。
3. **新增 `scripts/verify-3886.sh`（D3）**：可执行权限；source `scripts/verify-lib.sh`；支持 `r1|r2|all`（无参数/未知退出码 2）；`r1` 跑 `cd backend && go test ./handlers -run '^TestCheckUserExistsAutoScope3886$' -count=1 -v -timeout 10m`（经 `heavy` 包装）并断言 10 个 token；`r2` 跑 `cd backend && go build ./...` 与 `cd backend && go test ./handlers -run 'TestCheckUserExists' -count=1 -timeout 10m`；各自写 `docs/evidence/3886/R1-autoscope-checks.txt` / `R2-regression-build.txt`（首行 provenance、末行由 `verify_lib_finish 3886` 输出），临时文件写 `$REPO/tmp/verify-3886-*` 并 trap 清理；输出 token 与 Evidence Contract 逐字一致。
4. **生成证据（fix commit 之后、干净工作树）**：先 `git status --porcelain` 确认仅待提交变更；执行 `bash scripts/verify-3886.sh all` 生成 R1/R2 产物，确认首行 provenance `dirty=false` 且末行 `RESULT: PASS`；再独立运行 `bash scripts/verify-3886.sh r1` 与 `r2` 确认 exit 0。
5. **编写 `docs/evidence/3886/evidence.json`（schema_version=1）与同步 `docs/evidence/3886/plan.md`**：`plan.md` 与 Accepted Plan 评论逐字一致（`scripts/plan-source.sh --issue 3886 --fresh` PASS）；`evidence.json` 含 `issue=3886`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`checks_applied=["light-heavy.md","verification-matrix.md","plan-completeness.md","frontend-diag.md","enum-validation.md"]`，R1/R2 两行 `command/artifact/assert/expected/negative` 与计划合同逐字匹配，`exit=0`、`pass=true`、`negative_result` 非空；运行 `pre-ready-check.sh 3886` 生成并提交 `docs/evidence/3886/pre-ready-3886.json`（`RESULT: PASS` 后才可 `status:ready`）。
6. **交付与状态**：仅提交 Files 内文件（不提交 `tmp/`、`backend/.env.bak.*` 等无关文件）；提交署名 `Model: deepseek/deepseek-flash`；不触碰前端/迁移/规则脚本；进入 `/review` 流程。

*Model: deepseek/deepseek-flash*

