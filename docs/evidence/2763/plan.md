## Accepted Plan — #2763 积分政策三级端点 scope 解析剥离 `/api` 前缀（恢复可用 + 商户锚真正生效）

### 0. 结论与范围

`backend/handlers/points_policy.go:15-28` 的 `scopeTypeFromPath` 用 `strings.HasPrefix(path, "/admin/")` 等判定
scope，但路由注册在 `r.Group("/api", …)`（`main.go:81`）下，真实请求路径是 `/api/admin/points-policies` →
三个 `HasPrefix` 全部不匹配 → `scopeType=""` → `ListPointsPolicies` / `CreatePointsPolicy` 在绑定前直接
`40002 请求地址不正确`。生产上 `/api/{admin,merchant,site}/points-policies` 全部不可用；`UpdatePointsPolicy`
因为 `scopeType != "merchant"` **静默跳过商户锚过滤**，等于放开了跨商户按 id 改写（安全面）。

本单交付：

1. `scopeTypeFromPath` 改为**段式精确解析**（剥离单个 `api` 首段），同时保留无 `/api` 的旧形态（直调测试/历史路由）；
   `/api/adminx/…`、`/apix/…` 等不得误匹配。
2. 新增 `requestScopePath(c)`：优先 `c.FullPath()`（路由模板，稳定且不受 query/编码影响），为空时回退
   `c.Request.URL.Path`（直调 handler 的测试形态）；3 个调用点统一改用它。
3. 新增用例：纯函数解析矩阵 + **生产形态路由**（`r.Group("/api")`）下 admin/merchant/site 的 List/Create 正常、
   绑定错误不再被 scope 错误抢占、商户跨租户 `PUT` 返回 404。
4. 证据执行器 `scripts/verify-2763.sh`（r1–r4）+ 4 份产物 + `evidence.json`。

**明确不做**：不改三端点路由注册/权限码、不改 `UpdatePointsPolicy` 的校验顺序（id → bind → scope）、
不改 `PointsPolicy` 模型/迁移、不改前端、不改 `api.md`（本次是**恢复**文档已声明的可用行为，见 D5）。

### 1. Input Truth & Tool Preflight

- **Source of truth（被测行为）**：`backend/handlers/points_policy.go`（`scopeTypeFromPath` :15-28、3 个调用点
  :29 / :59 / :121）、`backend/main.go:81`（`r.Group("/api", middleware.RequireDatabase())`）、
  `backend/main.go:397-411`（9 条路由）、`docs/spec/api/api.md:7888-7918`（§12.9 三级点数政策端点契约）。
- **生产路径形态**：`Group("/api")` + `GET("/admin/points-policies")` → `c.Request.URL.Path` 与 `c.FullPath()`
  均为 `/api/admin/points-policies`；因此**两种路径来源都必须能解析**，只改 `FullPath` 或只改 `URL.Path` 都不够（D1/D2）。
- **既有断言的差异核对**：
  - `backend/handlers/merchant_config_scope_2251_test.go:66-68` 把三条路由注册成 `/merchant/points-policies`
    （**无 `/api` 前缀**）→ 这就是「测试绿、生产 400」的盲区；修复后该形态仍需解析为 merchant（D3 显式保持）。
  - `backend/handlers/error_message_2639_test.go:163/200-202` 用 `/t/points-policies` 断言
    `40002 请求地址不正确` / `编号不正确`；`/t/…` 首段不是 `api|admin|merchant|site` → 修复后仍为未知 scope，
    **断言逐字保持**（§2）。
  - 全仓同模式扫描：`git grep -n "scopeTypeFromPath\|HasPrefix(.*URL.Path" backend -- '*.go'` → 仅
    `points_policy.go`（1 处定义 + 3 处调用）；`middleware/iam.go:171` 的 `URL.Path` 仅用于 `isPublicRoute`
    白名单（列表本身带 `/api` 前缀，形态一致），不属本缺陷类。
- **损坏输入拒绝规则**：`go test` 非 0 → 执行器 `GO_TEST_EXIT≠0` → 缺 token → `RESULT: FAIL`（不假绿）；
  r1 纯函数不依赖数据库；r2/r3 依赖本地 Postgres（`testfixtures.SetupTestDB` + `TUNELOOP_TEST_DB`）。
- **Tool Preflight（盲区登记）**：
  - 行级命令一律带 `-run`；全量 `go test ./...` 不在本单（§Gate Scope，交给看板 #2450）；
  - 证据只输出 `TOKEN=VALUE` 与 `--- PASS:` 行，不打印裸 `go test`（避免 P20 误判本地全量）；
  - `PointsPolicy` 模型无 `tenant_id` 列，商户级 `List` 走 `scope_id = 商户 org`；夹具必须 seed 两条不同 org 的
    `merchants` 行（`resolveOperatorMerchant2247` 的 org 分支才能命中），否则「跨商户 PUT 404」会因
    `40300 merchant scope not found` 而假绿 → R2 额外断言 `MERCHANT_CROSS_PUT_STATUS=404`（不是 403）。
- **核心文档一致性**：`docs/spec/api/api.md` §12.9 已声明三级端点可用；本单是恢复该契约，**无冲突、无需 Core Update**。

### 2. 语义变更：被翻转的既有断言

| 位置 | 旧断言 / 旧夹具 | 新预期 | 理由 |
|---|---|---|---|
| （无） | — | — | 本单**不翻转**任何既有断言：`error_message_2639_test.go:200-202` 用 `/t/points-policies`（未知 scope）继续断言 `请求地址不正确`；`merchant_config_scope_2251_test.go` 用无 `/api` 形态继续断言 200/404 |
| `merchant_config_scope_2251_test.go:66-68` | 路由注册为 `/merchant/points-policies`（无 `/api`） | **保持不动**（测试继续覆盖旧形态）；另在 2763 新增 `/api` 形态用例 | 改动冻结单的夹具属越权；用新用例覆盖生产形态更安全 |
| `backend/handlers/points_policy.go:29/59/121` | `scopeTypeFromPath(c.Request.URL.Path)` | `scopeTypeFromPath(requestScopePath(c))` | 路径来源单一化（D2）；语义对 `/api/...` 从「未知」改为正确 scope，对 `/t/...` 保持未知 |

新增断言（非翻转）：`/api/{admin,merchant,site}/points-policies` 进入正常分支、绑定错误不被抢占、跨商户 `PUT` 404。

### 3. 实现要点（逐项，含验证方式）

#### 3.1 `backend/handlers/points_policy.go` —— 段式精确解析 + 路径来源单点

```go
// scopeTypeFromPath derives the config scope from a request path.
//
// Routes are registered under the /api group (main.go:81), so a production path
// looks like /api/admin/points-policies; the bare form (/admin/...) is still
// accepted because tests and older direct invocations use it. Segments are
// matched exactly, so /api/adminx/... or /apix/admin/... never resolve (#2763).
func scopeTypeFromPath(path string) string {
	segments := strings.Split(strings.Trim(path, "/"), "/")
	if len(segments) > 0 && segments[0] == "api" {
		segments = segments[1:]
	}
	if len(segments) == 0 {
		return ""
	}
	switch segments[0] {
	case "admin":
		return "system"
	case "merchant":
		return "merchant"
	case "site":
		return "site"
	}
	return ""
}

// requestScopePath prefers the matched route template (stable: no query string,
// no client-controlled encoding); a handler invoked without a route falls back
// to the raw URL path.
func requestScopePath(c *gin.Context) string {
	if fp := c.FullPath(); fp != "" {
		return fp
	}
	return c.Request.URL.Path
}
```

- 三个调用点改为 `scopeTypeFromPath(requestScopePath(c))`，其余逻辑（merchant 锚 / site org 过滤）零改动。
- `UpdatePointsPolicy` 的校验顺序（uuid → bind → scope）保持不变；修复后 merchant 分支**真正生效**（D4）。
- **验证**：R1 覆盖 12 条路径矩阵；R2 覆盖生产形态 9 条路由中的 6 条（List×3、Create admin、PUT merchant 跨租户）。

#### 3.2 新增测试 `backend/handlers/points_policy_scope_2763_test.go`

- `TestScopeTypeFromPath2763`（纯函数，无数据库）：`/api/admin/points-policies`→`system`、
  `/api/merchant/points-policies`→`merchant`、`/api/site/points-policies`→`site`、`/admin/points-policies`→`system`、
  `/merchant/points-policies`→`merchant`、`/site/points-policies`→`site`、`/api/adminx/points-policies`→``、
  `/apix/admin/points-policies`→``、`/api`→``、`/`→``、`/health`→``、`/t/points-policies`→``（2639 形态）。
- `TestPointsPolicyScopeRoutes2763`（生产形态：`api := r.Group("/api")`，`testutil.TestActor` 注入 tenant/org，
  `testfixtures.SetupTestDB`）：
  1. `GET /api/admin/points-policies` → `200`/`20000`；
  2. `POST /api/admin/points-policies {"max_pay_ratio":0.5,"valid_days":30,"is_active":true}` → `200`，回读
     `scope_type=system`；
  3. `POST /api/admin/points-policies {"valid_days":"abc"}` → `40002` + `参数不合法：有效天数类型不正确`
     （证明绑定错误不再被 scope 错误抢占）；
  4. seed 两个商户（org A / org B 各一条 `merchants`），actor=商户 A：`GET /api/merchant/points-policies` → `200`
     且只看到 A 的策略；`PUT /api/merchant/points-policies/<A 的策略 id>` 以商户 B 身份 → `404`（锚过滤真正生效，
     不是 `403`）；
  5. `GET /api/site/points-policies`（actor org=A）→ `200`。

#### 3.3 `scripts/verify-2763.sh`（证据执行器）

- 用法 `bash scripts/verify-2763.sh <r1|r2|r3|r4>`；首行 provenance
  `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`；`FIX_REF` 默认
  `git log --grep="^fix(issue-2763)" -1`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`。
- r1：`cd backend && go test ./handlers -run '^TestScopeTypeFromPath2763$' -count=1 -v`（无 DB）；
- r2：`-run '^TestPointsPolicyScopeRoutes2763$'`（DB）；
- r3：`-run '^(TestPointsPolicies_SharedTenantIsolation_2251|TestErrorMessages2639)$'`，统计顶层 `^--- PASS: `=2、
  `^--- FAIL: `=0；
- r4：`cd backend && go build ./...` + `gofmt -l` 两个 Go 文件 + `go test ./handlers -run '^$' -count=1`（编译冒烟）+
  静态扫描（`scopeTypeFromPath` 定义 1 处、调用 3 处、仍用裸 `URL.Path` 调用的 0 处）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 scope 解析段式精确化（剥离单个 `api`，旧形态保留，假前缀拒绝） | `backend/handlers/points_policy.go`、`backend/handlers/points_policy_scope_2763_test.go` | `bash scripts/verify-2763.sh r1` | 12 条路径：`/api/{admin,merchant,site}/...`、无 `/api` 旧形态、`/api/adminx/...`、`/apix/admin/...`、`/api`、`/`、`/health`、`/t/points-policies` | 后端（纯函数，无数据库） | 前 6 条解析为 `system/merchant/site` 各自 scope；后 6 条为 `""`；`/t/points-policies` 仍未知（2639 形态不变） | R1 |
| R2 生产形态路由（`Group("/api")`）下三级端点正常 + 绑定错误不被抢占 + 商户锚生效 | `backend/handlers/points_policy.go`、`backend/handlers/points_policy_scope_2763_test.go` | `bash scripts/verify-2763.sh r2` | `GET /api/{admin,merchant,site}/points-policies`、`POST /api/admin/points-policies`（合法/`valid_days:"abc"`）、`PUT /api/merchant/points-policies/:id`（跨商户） | 后端（handler 集成，Postgres 测试库） | List×3 → `200`/`20000`；Create → `200` 且 `scope_type=system`；`valid_days:"abc"` → `40002 参数不合法：有效天数类型不正确`；跨商户 PUT → `404`（非 403，证明锚解析成功）；商户 List 只见本商户策略 | R2 |
| R3 既有 2251 商户隔离 / 2639 文案断言零回归 | `backend/handlers/merchant_config_scope_2251_test.go`、`backend/handlers/error_message_2639_test.go` | `bash scripts/verify-2763.sh r3` | `TestPointsPolicies_SharedTenantIsolation_2251`（无 `/api` 旧形态）+ `TestErrorMessages2639`（含 `/t/points-policies` 未知 scope 断言） | 后端（handler 集成，Postgres 测试库） | 顶层 `--- PASS` 恰 2 条、`--- FAIL` 0 条；`请求地址不正确`/`编号不正确` 断言逐字不变 | R3 |
| R4 编译 / gofmt / 编译冒烟 / 同类扫描（路径推导 scope 仅 1 处 3 调用，且无裸 `URL.Path` 调用残留） | `backend/handlers/points_policy.go`、`backend/handlers/points_policy_scope_2763_test.go` | `bash scripts/verify-2763.sh r4` | 修后干净工作树 | 后端 | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`SCOPE_FN_DEFS=1`、`SCOPE_CALLSITES=3`、`LEGACY_RAW_PATH_CALLS=0` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 12 条路径字面量（见矩阵 R1） | `handlers.scopeTypeFromPath`（`points_policy.go:15`，被 3 个端点调用） | `docs/evidence/2763/R1-path-parser.txt` | 首行 provenance 合法且 `dirty=false`；`SCOPE_PATH_CASES=12`、`SCOPE_PATH_FAILED=0`、`API_PREFIX_STRIPPED=1`、`FALSE_PREFIX_REJECTED=1`、`LEGACY_FORM_STILL_OK=1`、`GO_TEST_EXIT=0` | 修前形态：`/api/admin/points-policies` 解析为 `""`（`API_PREFIX_STRIPPED=0`）；简单 `TrimPrefix(path,"/api")` 会误剥 `/apix/admin/...`（`FALSE_PREFIX_REJECTED=0`）；只保留 `/api` 形态（`LEGACY_FORM_STILL_OK=0`）→ FAIL |
| R2 | Postgres 测试库：seed 2 个 `merchants`（org A / org B，同 tenant）+ 1 条 `scope_type=merchant, scope_id=orgA` 策略；`testutil.TestActor{TenantID, OrgID, UserID, Role:"OWNER"}` | `handlers.ListPointsPolicies` / `CreatePointsPolicy` / `UpdatePointsPolicy`（`main.go:397-411` 注册的 `/api/{admin,merchant,site}/points-policies`） | `docs/evidence/2763/R2-scope-routes.txt` | provenance 合法；`ADMIN_LIST_STATUS=200`、`ADMIN_LIST_CODE=20000`、`ADMIN_CREATE_STATUS=200`、`ADMIN_CREATE_SCOPE=system`、`BIND_AFTER_SCOPE_CODE=40002`、`BIND_AFTER_SCOPE_MSG=参数不合法：有效天数类型不正确`、`MERCHANT_LIST_ONLY_OWN=1`、`MERCHANT_CROSS_PUT_STATUS=404`、`SITE_LIST_STATUS=200`、`GO_TEST_EXIT=0` | 修前形态：三条 List 全部 `400`/`40002 请求地址不正确`（`ADMIN_LIST_STATUS=400`）；绑定错误被 scope 错误抢占（`BIND_AFTER_SCOPE_CODE=40002` 但文案为 `请求地址不正确`）；跨商户 PUT 返回 `200`（锚未生效）或 `403`（锚解析失败，假绿）→ FAIL |
| R3 | 既有夹具（`testfixtures` + `TestActor`，含 `merchants`/`PointsPolicy` seed） | 2 个既有测试套件经 `handlers` 包入口 | `docs/evidence/2763/R3-regression.txt` | provenance 合法；`GO_TEST_EXIT=0`、`REGRESSION_PASSED=2`、`REGRESSION_FAILED=0`；产物含 `--- PASS: TestPointsPolicies_SharedTenantIsolation_2251` 与 `--- PASS: TestErrorMessages2639` | 旧无 `/api` 形态被破坏（2251 商户隔离用例变红）、或 2639 的 `/t/…` 未知 scope 断言被改成 200（`REGRESSION_FAILED>0`）→ FAIL |
| R4 | 修后干净工作树（`points_policy.go` + 新测试） | `go build ./...` + `gofmt -l` + `go test ./handlers -run '^$'` + `git grep` 静态扫描 | `docs/evidence/2763/R4-build-scan.txt` | provenance 合法；`BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`SCOPE_FN_DEFS=1`、`SCOPE_CALLSITES=3`、`LEGACY_RAW_PATH_CALLS=0` | 编译失败、gofmt 有差异、仍有调用点直接用 `c.Request.URL.Path`（`LEGACY_RAW_PATH_CALLS>0`）、或出现第二个路径推导 scope 的实现（`SCOPE_FN_DEFS>1`）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：4 份产物首行 `# build=1.0.<7 位短码> # commit=<40 位 sha> # dirty=false`，`commit` 必须等于本单
  `fix(issue-2763)` 提交，并与 `docs/evidence/2763/evidence.json` 的 `build/commit/dirty` 逐字一致（P12/P14）。
- **row count**：R1 token 行 6 条；R2 10 条；R3 3 条；R4 6 条。
- **ID set / 值集合**：R1 的 12 条 fixture 必须同时覆盖「带 `/api`」「不带 `/api`」「假前缀」「非配置路径」四类，
  且期望 scope 集合精确为 `{system, merchant, site, ""}`（负例：把 `/apix/admin/...` 解析成 `system` → `FALSE_PREFIX_REJECTED=0`）。
- **language**：token 名全大写 ASCII；响应断言沿用中文文案（`请求地址不正确` / `参数不合法：有效天数类型不正确`）。
- **derived values**：`MERCHANT_CROSS_PUT_STATUS` 由真实 HTTP 状态推导（必须 `404`；`403` 说明锚解析失败，不算通过）；
  `SCOPE_CALLSITES` / `LEGACY_RAW_PATH_CALLS` 由 `git grep -c` 推导，不得写死。
- **provenance**：见 headers；`dirty` 以 `git status --porcelain --untracked-files=no -- . ':(exclude)docs/evidence/2763'` 推导。
- **negative**：见 G0 各行 negative 列，均以 token 固定，不写在散文里。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 三级积分政策全部 `400 请求地址不正确` | 任意 `GET/POST /api/{admin,merchant,site}/points-policies` | `scopeTypeFromPath` 只认 `/admin/` 等前缀，真实路径带 `/api` | 既有测试把路由注册成 `/merchant/...`（无 `/api`），生产形态从未被覆盖 | 3 个调用点（List/Create/Update） | `backend/handlers/points_policy.go` | 修前 `ADMIN_LIST_STATUS=400`；修后 `200`/`20000` | 解析函数段式化 + 生产形态路由用例（`Group("/api")`） |
| 绑定错误被 scope 错误抢占 | `POST /api/admin/points-policies {"valid_days":"abc"}` | scope 判定在 bind 之前且解析失败 | 2639 用例只覆盖未知 scope 的预期 40002 | `CreatePointsPolicy` | 同左 | 修前返回 `请求地址不正确`；修后 `参数不合法：有效天数类型不正确` | 断言「bind 形态文案」而非只看 code |
| 商户跨租户按 id 改写未被拦 | `PUT /api/merchant/points-policies/:id`（他人策略） | `scopeType` 为空 → merchant 锚分支被静默跳过 | 2251 用例用无 `/api` 路径，锚分支生效 → 假绿 | `UpdatePointsPolicy` | 同左 | 修前跨商户 `PUT` 可达 `200`；修后 `404` | 生产形态下断言 `404`（且排除 `403` 假绿） |
| 前缀式判定会误匹配同前缀路径 | `/api/adminx/points-policies` | `strings.HasPrefix` 非段边界匹配 | 无该形态用例 | 同函数 | 段式 switch | 修后 `FALSE_PREFIX_REJECTED=1` | 12 条路径矩阵常驻 |
| 简单 `TrimPrefix(path,"/api")` 误剥 | `/apix/admin/...` | 前缀不是段 | 无 | 同函数 | 段式解析（`segments[0]=="api"`） | 修后 `""` | 同上 |
| 只修 `URL.Path` 漏掉路由模板来源 | 未来在中间件改写路径 | 路径来源不单点 | 无 | 3 个调用点 | `requestScopePath`（FullPath 优先，回退 URL.Path） | 修后 `LEGACY_RAW_PATH_CALLS=0` | 静态扫描 token |
| 只修 `/api` 形态破坏直调测试 | 测试/脚本直接挂 `/merchant/...` | 修复过度 | 2251 用例 | 同函数 | 两种形态都接受 | `LEGACY_FORM_STILL_OK=1` + R3 2251 PASS | 旧形态显式用例 |
| 路径推导 scope 的重复实现 | 其他 handler 复制该函数 | 无单一 helper 约定 | 静态扫描缺失 | 全仓（本次扫描仅 1 处） | 不新增第二份 | `SCOPE_FN_DEFS=1` | R4 静态扫描 token |
| 前端页面无法加载/保存策略 | PC「策略配置 → 积分政策」 | 后端 400 | 前端无该端点用例 | `/admin/points-policies` 页面 | 后端修复即可（前端不改） | R2 的 `200` 即前端可读 | api.md §12.9 已是文档口径，无需改前端 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|---|---|---|---|
| D1 解析方式：段式精确匹配（剥离单个 `api` 首段），不用 `strings.TrimPrefix(path,"/api")`、不用 `strings.Contains` | Architect | 本计划接受即锁定 | 前缀式实现会让 `/apix/admin/...` 误匹配 → R1 `FALSE_PREFIX_REJECTED=0` → 不接受 |
| D2 路径来源单点：`requestScopePath(c)` 优先 `c.FullPath()`，为空回退 `c.Request.URL.Path` | Architect | 本计划接受即锁定 | 只用 `URL.Path` 会让未来中间件改写/编码差异回归；只用 `FullPath` 会让直调 handler 的测试路径失效 |
| D3 同时接受 `/api/...` 与旧 `/{admin,merchant,site}/...` 形态 | Architect | 本计划接受即锁定（既有 2251/2639 用例依赖旧形态，属冻结断言） | 只支持 `/api` 形态 → 2251/2639 变红（`REGRESSION_FAILED>0`） |
| D4 `UpdatePointsPolicy` 的 merchant 锚分支修复后真正生效，校验顺序（uuid → bind → scope）不变 | Architect | 本计划接受即锁定 | 若改顺序会让 2639 的 `编号不正确` 断言漂移；若保持现状（不修 Update）则跨商户改写仍开放 → 不接受 |
| D5 不改 `docs/spec/api/api.md`：§12.9 已声明三级端点，本次是恢复而非改契约 | Architect | 本计划接受即锁定 | 若审计认为需补「scope 由路由决定」的说明，可另立文档单（不夹带进本修复） |
| D6 三端点路由注册、权限码、`PointsPolicy` 模型/迁移零改动 | Architect | 本计划接受即锁定 | 任何路由/模型改动都会扩大面，且与 bug 无关 |
| D7 口径权威：本单以 `target_semantics`（§12.9 三级端点可用 + 商户锚隔离）为准；历史 400 行为仅作回退对照 | Architect | 本计划接受即锁定 | 若把 400 行为当基线保留，R2 断言恒假/恒真 → 回 Architect |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450（已核验：OPEN，标签 `type:batch`）

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2763 --summary-file tmp/pre-ready-2763-summary.md --changed-files tmp/pre-ready-2763-changed.txt --evidence-file docs/evidence/2763/evidence.json --report docs/evidence/2763/pre-ready-2763.json`
- 行级验证：`bash scripts/verify-2763.sh r1`、`r2`、`r3`、`r4`（逐行可单独重跑）。
- 全量 `go test ./...` 不在本单行级执行（#2651）：本单跑 `go build ./...` + 定向用例 + 编译冒烟，全量由 develop 波次看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧：无（本单不改数据、不改 schema、不连预生产库）。

## Out of Scope

- 前端（PC `points-policies` 页面）：后端恢复 200 后即可用，不改前端错误提示/`ERROR_CODE_MAP`。
- `PointsPolicy` 模型/迁移：不加 `tenant_id`、不改 `scope_id` 语义。
- 三级端点的权限码（`points:manage`）与路由注册方式：不改。
- `docs/spec/api/api.md` §12.9 的字段名漂移（文档写 `cap_rate`，代码用 `max_pay_ratio`）：属存量文档问题，另立文档单（D5）。
- `PUT` 的跨 scope（admin/site）按 id 改写限制：现状未做，属独立安全议题（本单只保证 merchant 锚生效）。
- `middleware/iam.go:171` 的 `URL.Path` 用途（`isPublicRoute` 白名单）：形态一致，不属本缺陷类，不改。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2763.sh r1` | `docs/evidence/2763/R1-path-parser.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`SCOPE_PATH_CASES=12`、`SCOPE_PATH_FAILED=0`、`API_PREFIX_STRIPPED=1`、`FALSE_PREFIX_REJECTED=1`、`LEGACY_FORM_STILL_OK=1` | PASS（6 项 token 全为期望值） | 修前 `/api/admin/...` 解析为空（`API_PREFIX_STRIPPED=0`）；`TrimPrefix` 式实现误剥 `/apix/admin/...`（`FALSE_PREFIX_REJECTED=0`）；只支持一种形态（`LEGACY_FORM_STILL_OK=0`）→ FAIL | dev |
| R2 | `bash scripts/verify-2763.sh r2` | `docs/evidence/2763/R2-scope-routes.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`ADMIN_LIST_STATUS=200`、`ADMIN_LIST_CODE=20000`、`ADMIN_CREATE_STATUS=200`、`ADMIN_CREATE_SCOPE=system`、`BIND_AFTER_SCOPE_CODE=40002`、`BIND_AFTER_SCOPE_MSG=参数不合法：有效天数类型不正确`、`MERCHANT_LIST_ONLY_OWN=1`、`MERCHANT_CROSS_PUT_STATUS=404`、`SITE_LIST_STATUS=200` | PASS（10 项 token 全为期望值） | 修前 List 全 `400`（`ADMIN_LIST_STATUS=400`）；绑定错误被 scope 抢占（`BIND_AFTER_SCOPE_MSG=请求地址不正确`）；跨商户 PUT `200`（未拦）或 `403`（锚解析失败假绿，`MERCHANT_CROSS_PUT_STATUS≠404`）→ FAIL | dev |
| R3 | `bash scripts/verify-2763.sh r3` | `docs/evidence/2763/R3-regression.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`REGRESSION_PASSED=2`、`REGRESSION_FAILED=0`，并含 `--- PASS: TestPointsPolicies_SharedTenantIsolation_2251` 与 `--- PASS: TestErrorMessages2639` 两行 | PASS（3 项 token 全为期望值 + 2 条 PASS 行） | 旧形态被破坏或 2639 未知 scope 断言漂移（`REGRESSION_FAILED>0`）→ FAIL | dev |
| R4 | `bash scripts/verify-2763.sh r4` | `docs/evidence/2763/R4-build-scan.txt` | exit 0 且含 `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`SCOPE_FN_DEFS=1`、`SCOPE_CALLSITES=3`、`LEGACY_RAW_PATH_CALLS=0` | PASS（6 项 token 全为期望值） | 编译失败、gofmt 有差异、仍有裸 `URL.Path` 调用点（`LEGACY_RAW_PATH_CALLS>0`）、或重复实现解析函数（`SCOPE_FN_DEFS>1`）→ FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/points_policy.go`
- `backend/handlers/points_policy_scope_2763_test.go`
- `backend/handlers/merchant_config_scope_2251_test.go`（**不修改**，仅 R3 回归引用其既有断言）
- `backend/handlers/error_message_2639_test.go`（**不修改**，仅 R3 回归引用其既有断言）
- `scripts/verify-2763.sh`
- `docs/evidence/2763/plan.md`
- `docs/evidence/2763/R1-path-parser.txt`
- `docs/evidence/2763/R2-scope-routes.txt`
- `docs/evidence/2763/R3-regression.txt`
- `docs/evidence/2763/R4-build-scan.txt`
- `docs/evidence/2763/evidence.json`
- `docs/evidence/2763/pre-ready-2763.json`

### Workload

- Size: M
- Basis: 1 个 handler（1 个 helper + 1 个解析函数改写 + 3 个调用点）+ 1 个新测试文件（纯函数矩阵 + 生产形态路由）+ 1 个证据执行器 + 4 个证据行；无 migration、无前端、无跨仓依赖
- Confidence: high（根因与路径形态在仓库内可读；r1 不依赖数据库，唯一外部条件是 r2/r3 的本地 Postgres 测试库）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2763/R1-path-parser.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2763/R2-scope-routes.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2763/R3-regression.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2763/R4-build-scan.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*

