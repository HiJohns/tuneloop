## Accepted Plan (Rev 1)

Issue: #3396 — [Follow-up] GET /api/user/instruments 列表在 DB 故障时仍返回 200 空列表（Count/Find 错误被丢弃）
Checks-Index: v1
Tags: bug, code:go, api-contract, doc

> **Analyze 上下文（light 节点，只读）**：本轮未执行 `go build/test`、`npm build/lint`、`pre-ready`，未创建 worktree；只读 `git show origin/develop:<file>`、`gh issue view`、`grep`、`bash scripts/api-endpoint-check.sh --check`、`contract-tokens.sh --lint-plan`。
>
> **检查模块选择（selector 唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,api-contract,doc,followup:acceptance" --files "backend/handlers/user_rental.go,backend/handlers/user_instruments_3396_test.go,docs/spec/api/api.md,scripts/verify-3396.sh,docs/evidence/3396/plan.md" --list`
> → `light-heavy`、`verification-matrix`、`plan-completeness`（3 baseline）、`api-path-check`、`contract-check`。
> `WARN:CHECK_UNKNOWN_TAG followup:acceptance`（非管线标签，记录于此）；`WARN:CHECK_CAP dropped=external-api-check.md,frontend-diag.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,e2e-replay-assertion.md,replay-equivalence.md,db-migration-check.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`。
> 未选中模块不得打开，按内联最小步骤记录：`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联判据：本单正是「`log.Printf` 后继续 → HTTP 200」的反例收口，判据即 R1/R2 的 `500` + `data` 缺席断言）；`SKIP:CHECK_NOT_SELECTED enum-validation`（不新增枚举/状态字面量，仅新增两个错误文案字面量）；`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：见 `## Core Update`，`docs/spec/api/api.md` 为唯一受影响核心文档，任务与其它核心文档无冲突）；`SKIP:CHECK_NOT_SELECTED test-and-audit-card`（内联：新增定向测试 + 红绿 canary，见 §1.2 与 `## Bug Reflection Matrix`）；`SKIP:CHECK_NOT_SELECTED evidence-provenance`（内联：`## Artifact Provenance` 按首行模板声明）。
> `contract-check` 部分适用：本单新增 5xx 错误响应（API 契约新增分支），按三层（`backend/handlers/user_rental.go` → `docs/spec/api/api.md` §6.0 → 前端 `resolveErrorMessage`）逐层核对，见 §1.4；`api-path-check` 不适用（无前端请求路径改动）→ `SKIP:NOT_APPLICABLE api-path-check`。

## 0. 现状核对（只读，基于 `origin/develop` @ `124837a39`）

| # | 事实 | 证据（可复现命令） |
|---|------|--------------------|
| 1 | `Count` 丢弃 error（修前形态） | `git show origin/develop:backend/handlers/user_rental.go` → `272: query.Session(&gorm.Session{}).Count(&total)`（无 `.Error`） |
| 2 | `Find` 丢弃 error（修前形态） | 同文件 `280: query.Offset(offset).Limit(pageSize).Find(&instruments)`（无 `.Error`） |
| 3 | 两者之后直接 200 | 同文件 `ListInstruments` 尾部 `c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": response, "total": total, ...}})`；DB 故障时 `response` 为 `nil`、`total` 为 `0` |
| 4 | 同族**已收口**基准（本单对齐对象） | `backend/handlers/public.go`：`272: query.Session(&gorm.Session{}).Count(&total).Error` → `500`/`50000`/「统计乐器数量失败」；`:309 listQuery...Find(&rows).Error` → `500`/`50000`/「查询乐器列表失败」 |
| 5 | 5xx 文案约束（#2560） | `docs/spec/api/api.md:38`：`code >= 50000` 的 `message` 必须是**固定字面量**，**禁止**拼接 `err.Error()`，诊断只进日志 |
| 6 | 前端消费形态（无需改动） | `frontend-mobile/src/services/errorMessageResolution.mjs`：含 CJK 且非内部诊断形态 → L2 `human_message` 原样透传；两个新文案均为纯中文固定串 → 用户直接看到「统计乐器数量失败」/「查询乐器列表失败」；`code_map[50000]`（「服务器开小差了，请稍后再试」）只在 L2 未命中时兜底 |
| 7 | 前端 500 分支既有契约 | `docs/spec/api/api.md:51` §「PC 客户端非 2xx 契约」：`5xx` → 抛 `ApiError`，`code`/`status` 挂到 `error` 上，文案由 `resolveErrorMessage` 解析 → 本单不改前端 |
| 8 | 父单状态（无依赖） | `gh issue view 3222 --json state,labels` → `OPEN`，`followup:acceptance,status:waitForConfirm`；#3222 已合入 `origin/develop`（`124837a39 Merge pull request #3398 from HiJohns/issue-3222`），本单不声明依赖 |
| 9 | 端点存在性（Endpoint Table Rule） | `bash scripts/api-endpoint-check.sh --extract` → 含 `GET /api/user/instruments`；本计划 `--check` 结论见 §1.5 |
| 10 | 同族未收口规模（**不在本单扩张**） | `grep -rnE '\.Count\(&total\)$' backend/handlers/*.go` → 19 处；`grep -rnE '\.Find\(&[A-Za-z]+\)\s*$' backend/handlers/*.go` → 30+ 处。清单与裁决见 `## Decision Lock` D4 与 `## Out of Scope` |
| 11 | 无既有断言锁定「DB 故障仍 200」 | `grep -rn 'total=0\|空列表' backend/handlers/user_rental*_test.go backend/handlers/user_instruments_*_test.go` → 无「DB 故障 ⇒ 200」断言；#3222 的 40002 断言（`user_instruments_params_3222_test.go`）只覆盖非法 UUID 输入，不涉及 DB error 路径 → 本单无「被翻转的既有断言」 |

## 1. 变更设计

### 1.1 产品代码：`backend/handlers/user_rental.go`（2 处 `.Error` 检查）

修前（`origin/develop` `272`/`280`）：

```go
	var total int64
	query.Session(&gorm.Session{}).Count(&total)
	...
	query.Offset(offset).Limit(pageSize).Find(&instruments)
```

修后（保持既有 `priceOrder` 逻辑与成功响应结构**逐字节不变**，只把 DB 错误从「静默」改为 fail-closed）：

```go
	// #3396: a DB read failure must fail closed. Discarding Count/Find errors makes
	// the customer see "this store has no instruments" (200 + empty list + total=0),
	// the same defect class #3222 closed for malformed input.
	var total int64
	if err := query.Session(&gorm.Session{}).Count(&total).Error; err != nil {
		log.Printf("[UserInstruments] ERROR: count instruments failed tenant=%s search=%q status=%q page=%d pageSize=%d: %v",
			tenantID, search, status, page, pageSize, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "统计乐器数量失败"})
		return
	}
	...
	if err := query.Offset(offset).Limit(pageSize).Find(&instruments).Error; err != nil {
		log.Printf("[UserInstruments] ERROR: query instruments failed tenant=%s search=%q status=%q page=%d pageSize=%d: %v",
			tenantID, search, status, page, pageSize, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询乐器列表失败"})
		return
	}
```

约束（review 逐条可判）：

1. 文案**逐字**为「统计乐器数量失败」/「查询乐器列表失败」（与 `public.go` 同族基准一致，避免同一语义两套文案）。
2. `message` 必须是**字面量**，禁止 `fmt.Sprintf(...err.Error())` / 字符串拼接（#2560 规则 3；R4 的 `R4_IMPL_ERR_CONCAT=0` 断言）。
3. 诊断只进日志：日志必须含 `tenant_id` 与查询参数（`search`/`status`/`page`/`pageSize`）。
4. 不改 `loadMerchantPricingConfigJSON` 的既有降级语义（#3202 D7：配置读失败仍 WARN + 内置模板），只在 Count/Find 上 fail-closed。
5. 不改成功响应字段/排序/金额口径（`daily_rent` 等读时计算逻辑原样保留）。

### 1.2 新增定向测试：`backend/handlers/user_instruments_3396_test.go`

| 用例 | 注入方式 | 断言（token） |
|------|----------|----------------|
| `TestUserInstruments3396CountFail` | `sqlmock`（`postgres.New(postgres.Config{Conn: sqlDB})`，与既有 `backend/handlers/instrument_import_test.go:24` 同装配）+ `testutil.SetDB` 替换全局 DB：`merchant_pricing_configs` 查询失败（容忍，WARN 降级）→ `Count` 查询失败 | `R1_COUNT_HTTP=500`、`R1_COUNT_CODE=50000`、`R1_COUNT_MSG_HIT=1`（`message` **等于**「统计乐器数量失败」）、`R1_COUNT_LIST_ABSENT=1`（响应体不含 `"list"`/`"data"`）、`R1_COUNT_LOG_TENANT=1`（捕获 `log` 输出含 `tenant=<tenantID>` 且含 `count instruments failed`）、`R1_COUNT_LEGACY_200_EMPTY=1`（canary 见下） |
| `TestUserInstruments3396FindFail` | 同上；`Count` 成功（返回 `total=3`）→ `Find` 返回 error | `R2_FIND_HTTP=500`、`R2_FIND_CODE=50000`、`R2_FIND_MSG_HIT=1`（**等于**「查询乐器列表失败」）、`R2_FIND_LIST_ABSENT=1`、`R2_FIND_LOG_TENANT=1`、`R2_COUNT_OK=1`（`sqlmock.ExpectationsWereMet()` 证明失败点确实在 `Find`，不是 Count） |
| `TestUserInstruments3396HappyPath` | 真实一次性测试库（`testfixtures.SetupTestDB` + `SeedTenantFK`，与 `user_instruments_3204_test.go` 同装配）：种 1 件 `stock_status='available'` 乐器 | `R3_HAPPY_HTTP=200`、`R3_HAPPY_CODE=20000`、`R3_HAPPY_LIST_LEN=1`、`R3_HAPPY_TOTAL=1`（负例：错误分支写成无条件 500 → `R3_HAPPY_HTTP` 变 500） |

**红绿实证形态（legacy canary，Decision Lock D3）**：`TestUserInstruments3396CountFail` 内用同一 sqlmock DB 复刻修前两句（`Count`/`Find` 丢弃 error）→ 断言得到 `200` + `total=0` + 空列表，token `R1_COUNT_LEGACY_200_EMPTY=1`。它证明「本单的断言集能判别修前形态」，**不**替代正式修复路径证据（正式路径由 handler 经真实路由 `GET /api/user/instruments` 返回 500）。

token 唯一源是 `## Evidence Contract`；测试用 `t.Logf("USER3396_TOKEN %s=%v", name, got)` 输出，runner 用 `contract-tokens.sh --checklist` 取 token 名照抄（禁止手打）。

### 1.3 核心文档：`docs/spec/api/api.md` §6.0「错误码」表新增 2 行 + 1 段注记

插入位置：`site_id` 不是合法 UUID 行之后、「除上述四个 UUID 参数外的其它参数」行之前。

```markdown
| 列表计数失败（`Count` 查询错误：DB 不可用 / 超时 / 连接中断） | 500 | `50000` | 消息固定「统计乐器数量失败」；**fail-closed**（#3396），禁止退化为 `200 + 空列表 + total=0` |
| 列表查询失败（`Find` 查询错误：列缺失 / 连接中断 / 超时） | 500 | `50000` | 消息固定「查询乐器列表失败」；**fail-closed**（#3396），禁止退化为 `200 + 空列表 + total=0` |
```

并在 UUID 规范化注记后追加：

```markdown
> **DB 错误语义（#3396）**：`Count` / `Find` 的 error **不得丢弃**。任一失败即 `500` + `code=50000` + 固定文案（诊断信息只进服务端日志，含 `tenant_id` 与查询参数）。修前形态（丢弃 error 后继续返回 `200` + 空列表 + `total=0`）会把「数据源故障」伪装成「没有数据」，与 #3222 收口的「参数写错伪装成空列表」同型，禁止回归。
```

### 1.4 三层契约核对（contract-check 内联）

| 层 | 事实 | 结论 |
|----|------|------|
| 上游（DB → handler） | `Count`/`Find` 的 `.Error` 由 GORM 返回；`loadMerchantPricingConfigJSON` 的降级**不**变 | 只新增两个 fail-closed 分支，不改变查询语义 |
| 契约（api.md） | §6.0 新增 2 行 5xx + 1 段注记；`HTTP/code/message` 三元组与实现逐字一致，由 `scripts/check-api-doc-messages.sh`（CJK → `SKIP_CJK`，不断红）与 R4 静态断言双向锁 | 契约文档先于/同批落库 |
| 下游（前端） | `resolveErrorMessage` L2 透传 CJK 固定文案；5xx 抛 `ApiError`（§「PC 客户端非 2xx 契约」）；列表页已有失败态提示路径（非本单新增） | 前端零改动 |

### 1.5 端点与工具预检

- `bash scripts/api-endpoint-check.sh --check docs/evidence/3396/plan.md` → 期望 `OK=1 UNKNOWN=0 TOTAL=1`（唯一端点引用 `GET /api/user/instruments`，注册于 `backend/main.go` 的 `authRequired.GET("/user/instruments", userRentalHandler.ListInstruments)`）。
- `bash scripts/contract-tokens.sh --plan docs/evidence/3396/plan.md --lint-plan` → 期望 `LINT: PASS`；`--checklist` 输出用于编写 runner，禁止手打 token。
- 测试库：R3 使用一次性库 `tuneloop_test_3396`（`POSTGRES_PORT=15433`，与 #3204 runner 同口径）；库不存在时 runner 先 `psql -d postgres -c 'CREATE DATABASE "tuneloop_test_3396"'`（幂等失败视为已存在），不触碰开发库/预生产库。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md` 属 `AGENTS.md` §Core Documents 的 API 接口文档。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §6.0 错误码表只有 3 条 `400/40002`（非法 UUID）与 1 条「其它参数不校验」；DB 读失败语义**未登记**，读者会按「列表为空」理解 `200 + total=0` | 新增 2 行 `500/50000`（「统计乐器数量失败」/「查询乐器列表失败」）+ 1 段「DB 错误语义（#3396）」注记（见 §1.3） | #3396 把 `Count`/`Find` 的静默吞错改为 fail-closed，响应契约出现**新的错误分支**；不登记则文档与实现相反（#2560 要求 5xx 文案为固定字面量，文档必须逐字对齐） |

> 本单 Issue 正文无字面 `## Core Update` 标题，但其 `proposed_acceptance` 第 3 条逐项给出了目标文档（`docs/spec/api/api.md` §6.0）、修改内容（新增该 5xx 行）与原因（fail-closed 收口），与本节等价；本节为流程要求的机器可读形态。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `Count` 查询失败 → fail-closed 500（禁止 200 空列表）；日志含 `tenant_id` + 查询参数 | `backend/handlers/user_rental.go`、`backend/handlers/user_instruments_3396_test.go` | `bash scripts/verify-3396.sh r1`（真实 gin 路由 `GET /api/user/instruments` + sqlmock 注入 `Count` 失败） | sqlmock：pricing config 查询失败（降级）→ `Count` 返回 error | backend（Go 测试，httptest） | `R1_COUNT_HTTP=500`、`R1_COUNT_CODE=50000`、`R1_COUNT_MSG_HIT=1`、`R1_COUNT_LIST_ABSENT=1`、`R1_COUNT_LOG_TENANT=1`、`R1_COUNT_LEGACY_200_EMPTY=1`；修前形态（canary）为 `200 + total=0 + 空列表` | `docs/evidence/3396/R1-count-fail.txt` |
| R2 `Find` 查询失败 → fail-closed 500（`Count` 成功时失败点仍定位于 `Find`） | `backend/handlers/user_rental.go`、`backend/handlers/user_instruments_3396_test.go` | `bash scripts/verify-3396.sh r2`（同路由；`Count` 返回 `total=3`、`Find` 注入 error） | sqlmock：`Count` 成功 → `Find` 返回 error | backend（Go 测试，httptest） | `R2_FIND_HTTP=500`、`R2_FIND_CODE=50000`、`R2_FIND_MSG_HIT=1`、`R2_FIND_LIST_ABSENT=1`、`R2_FIND_LOG_TENANT=1`、`R2_COUNT_OK=1` | `docs/evidence/3396/R2-find-fail.txt` |
| R3 正常路径不回归：错误处理不得误伤成功分支（`200` + `list` + `total` 原样） | `backend/handlers/user_rental.go`、`backend/handlers/user_instruments_3396_test.go` | `bash scripts/verify-3396.sh r3`（真实一次性测试库 `tuneloop_test_3396`，同 `GET /api/user/instruments` 路由） | 种 1 件 `stock_status='available'` 乐器，无故障注入 | backend（Go 测试，真实 PG） | `R3_HAPPY_HTTP=200`、`R3_HAPPY_CODE=20000`、`R3_HAPPY_LIST_LEN=1`、`R3_HAPPY_TOTAL=1` | `docs/evidence/3396/R3-happy-path.txt` |
| R4 `docs/spec/api/api.md` §6.0 登记 2 行 5xx（文案与实现逐字一致）且实现内 `message` 不拼 `err.Error()` | `docs/spec/api/api.md`、`backend/handlers/user_rental.go`、`scripts/verify-3396.sh` | `bash scripts/verify-3396.sh r4`（静态断言 + `scripts/check-api-doc-messages.sh --report`） | 修后工作树 | 文档 + backend 源（静态） | `R4_DOC_COUNT_MSG=1`、`R4_DOC_FIND_MSG=1`、`R4_DOC_5XX_ROWS=2`、`R4_DOC_GATE_VIOLATION=0`、`R4_IMPL_ERR_CONCAT=0` | `docs/evidence/3396/R4-docs-api.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `sqlmock`：`merchant_pricing_configs` → `WillReturnError`；`SELECT count(*) FROM "instruments"` → `WillReturnError`；请求 `GET /api/user/instruments?page=1&pageSize=10&sort=price&search=violin`；租户上下文 `tenant=<uuid>`；同一 mock 上复刻修前形态的 legacy canary | `router.GET("/api/user/instruments", handler.ListInstruments)` + 租户中间件（与生产 `authRequired` 组同装配） | `docs/evidence/3396/R1-count-fail.txt`（文本） |
| R2 | `sqlmock`：`Count` → `NewRows(["count"]).AddRow(3)`；`SELECT * FROM "instruments" ... LIMIT ... OFFSET ...` → `WillReturnError`；同一条请求 URL | 同上 | `docs/evidence/3396/R2-find-fail.txt`（文本） |
| R3 | 一次性测试库 `tuneloop_test_3396`：`testfixtures.SetupTestDB` + `SeedTenantFK(tenant)` + 1 件 `instruments` 行（`stock_status='available'`） | 同上（真实 PG，无 mock） | `docs/evidence/3396/R3-happy-path.txt`（文本） |
| R4 | 仓库内 `docs/spec/api/api.md` 真身 + `backend/handlers/user_rental.go` 真身；`check-api-doc-messages.sh --report` 读取同一真身 | `bash scripts/verify-3396.sh r4`（`grep -cF` / `awk` 段内计数 + 文档平价闸） | `docs/evidence/3396/R4-docs-api.txt`（文本） |

### Assertions

- headers：4 条产物首行严格为 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`（`verify_lib_provenance` 生成，`contract-tokens.sh --verify` 断言）。
- row count：4 条产物各恰好 1 条 `RESULT:` 尾行；R1 断言集 6 个 token、R2 6 个、R3 4 个、R4 5 个。
- ID set：R1 `{R1_COUNT_HTTP, R1_COUNT_CODE, R1_COUNT_MSG_HIT, R1_COUNT_LIST_ABSENT, R1_COUNT_LOG_TENANT, R1_COUNT_LEGACY_200_EMPTY}`；R2 `{R2_FIND_HTTP, R2_FIND_CODE, R2_FIND_MSG_HIT, R2_FIND_LIST_ABSENT, R2_FIND_LOG_TENANT, R2_COUNT_OK}`；R3 `{R3_HAPPY_HTTP, R3_HAPPY_CODE, R3_HAPPY_LIST_LEN, R3_HAPPY_TOTAL}`；R4 `{R4_DOC_COUNT_MSG, R4_DOC_FIND_MSG, R4_DOC_5XX_ROWS, R4_DOC_GATE_VIOLATION, R4_IMPL_ERR_CONCAT}`；不得出现计划外 token。
- language：产物内说明行中英均可；token 行与 `RESULT:` 行必须逐字一致；两个错误文案必须是纯中文固定串（无 ASCII 尾串，避免被判为 `isInternalDiagnosticMessage`）。
- derived values：`R1_COUNT_MSG_HIT` = `message` 与「统计乐器数量失败」**完全相等**（非包含）；`R2_FIND_MSG_HIT` 同理；`R1_COUNT_LIST_ABSENT` = 响应体既无 `"list"` 也无 `"data"` 键；`R4_DOC_5XX_ROWS` = §6.0 错误码表中 `| 500 |` 且 `50000` 的行数（恰好 2）。
- provenance：产物必须由 fix commit 之后的干净 tracked 工作树生成（`dirty=false` 只看 tracked）。
- negative：`R1_COUNT_LEGACY_200_EMPTY=1` 必须证明 canary（丢弃 error）得到 `200 + total=0 + 空列表`；`R2_COUNT_OK=1` 必须证明失败点不在 Count；`R4_IMPL_ERR_CONCAT=0` 必须证明 5xx 文案未拼 `err.Error()`；任一 `RESULT: FAIL` 不得被吞成 PASS。

## Bug Reflection Matrix

| # | symptom（现象） | trigger（触发） | root cause（根因） | test blind spot（测试盲区） | same-class paths（同族路径） | fix layer（修复层） | red-green（红绿） | prevention（防复发） |
|---|---|---|---|---|---|---|---|---|
| 1 | 顾客看到「店里没有这个乐器」，实际是 DB 故障 | PG 不可达 / 查询超时 / 列缺失 | `Count` 的 `.Error` 未检查，`total` 保持 0 | 既有用例只种正常数据，从不注入 DB error | `backend/handlers/user_rental.go:272` | handler（读路径 fail-closed） | canary（丢弃 error）→ 200+空；修后 R1 → 500 | 新增 sqlmock 注入用例（R1） |
| 2 | 同上，但行数据查询失败 | 表列缺失 / 连接中断 | `Find` 的 `.Error` 未检查，`instruments` 为 nil → `response` nil | 同上 | `backend/handlers/user_rental.go:280` | handler | canary → 200+空；修后 R2 → 500 | 新增 sqlmock 注入用例（R2），并用 `ExpectationsWereMet` 锁定失败点 |
| 3 | 前端把空列表渲染成「暂无乐器」，无重试提示 | 后端 200 + `total=0` | 契约层面「系统出错」与「没有数据」不可区分 | 前端只测成功/空数据，不测后端 5xx | `docs/spec/api/api.md` §6.0 | 契约文档 + 前端既有 5xx 分支 | R4 断言文档 2 行 5xx 存在 | 文档登记（R4）+ `check-api-doc-messages.sh` 平价闸 |
| 4 | 5xx 里回显 SQL 诊断串（潜在信息泄漏） | 开发者为「方便排查」拼 `err.Error()` | 5xx 文案无护栏 | 无静态断言 | 全仓 5xx 分支（#2560 已收口） | handler（文案字面量） | `R4_IMPL_ERR_CONCAT=0`；拼接后变 1 | 沿用 #2560 的 `scan-ascii-messages.sh` / 表达式基线 |
| 5 | 错误处理误伤成功路径（列表恒 500） | 新增分支写成无条件 500 / 顺序错误 | 缺少成功路径回归 | 新用例只测失败分支 | 同函数 `200` 分支 | handler | R3 成功路径 `200`+`list`+`total`；改坏后 `R3_HAPPY_HTTP` 变 500 | 每个 fail-closed 分支配一条成功路径断言 |
| 6 | 只修 `ListInstruments`，同族端点继续伪装空列表 | 清单/订单/维修等列表同样丢弃 `.Error` | 缺统一错误处理口径（#3222 D5 已裁定「另立 Issue」） | 无跨端点一致性用例 | `backend/handlers/*.go` 19 处 `Count`、30+ 处 `Find` 未检查 | 本单不扩张（Decision Lock D4） | 本单只锁本端点；同族清单已在本节与 §0 记录 | Owner 立项统一收口（Out of Scope 显式登记） |
| 7 | 修复后仍返回 200，但 `message` 与文档不一致，前端展示错文案 | 文档/实现各写一套字面量 | 文案无单一 owner | 文档与实现无绑定断言 | `docs/spec/api/api.md` §6.0 | 文档 + 静态断言 | R4 逐字比对两处文案；任一漂移变 0 | R4 同时断言文档与实现字面量 |
| 8 | 「可注入失败的 DB」不可复现，测试被跳过 | 依赖真实 DB 故障 | 缺少确定性注入手段 | 依赖环境状态 | 既有 handlers 测试（`instrument_import_test.go` 的 sqlmock 装配） | 测试层 | sqlmock 用例在无 DB 环境下也确定性失败/通过 | 复用仓库已有 sqlmock 装配，不引入新依赖 |

## Input Truth & Tool Preflight

- **Source of truth**：① 端点与装配以 `backend/main.go`（`authRequired.GET("/user/instruments", ...)`）为准；② 修前形态以 `origin/develop` 的 `backend/handlers/user_rental.go:272`/`:280` 为准；③ 同族基准文案以 `backend/handlers/public.go:272`/`:309` 为准；④ 5xx 文案约束以 `docs/spec/api/api.md:38`（#2560）为准；⑤ 前端消费顺序以 `frontend-mobile/src/services/errorMessageResolution.mjs` 为准。
- **差异核对**：开工先在 worktree 内 `git fetch origin --prune`，再 `git show origin/develop:backend/handlers/user_rental.go | grep -n 'Count(&total)\|Find(&instruments)'`；若行号/形态与 §0 表不一致（例如 #3222 后续提交已改该函数）→ 停止并按 `plan_gap` 回 Architect，**不猜**。
- **损坏输入拒绝**：`grep` 计数为 0 不当作「干净」；R4 先断言两处文案**存在**（各 1），再断言 5xx 行数 = 2；`check-api-doc-messages.sh` 不可执行 → 直接非 0（不 `|| true`）。
- **工具预检**：`sqlmock` 已在 `backend/go.mod`（`github.com/DATA-DOG/go-sqlmock v1.5.2`）且 `backend/handlers/instrument_import_test.go:24` 已有 `postgres.New(postgres.Config{Conn: sqlDB})` 装配，**不新增依赖**；runner 的 go 命令一律走 `heavy-run.sh`（host 锁只覆盖单条命令）；`go test -run` 选择器在实现期先用 `-list` 确认非空（零匹配判红）。
- **盲区与手工步骤**：sqlmock 只覆盖 `Count`/`Find` 两条语句，不覆盖 GORM 生成 SQL 的全部变体（排序/搜索参数形态）——由 R3 真实库成功路径兜底；真实 DB 故障（网络中断）不做集成演练，由 #2560 已收口的「诊断串不外泄」静态断言覆盖。
- **核心文档一致性**：命中 `docs/spec/api/api.md` → 已在 `## Core Update` 逐条登记；`docs/spec/ui/ui.md` / `docs/cases.md` / `docs/spec/features.md` 不涉及本端点错误语义 → 无冲突、无改动。
- **检查模块**：见文首 selector 输出（含 `WARN:CHECK_UNKNOWN_TAG followup:acceptance`、`WARN:CHECK_CAP dropped=...`），未选中模块按内联最小步骤记录。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 = **target_semantics**：DB 读失败必须 `500`，禁止 `200 + 空列表`。修前形态仅作为被禁对象（`historical_baseline`），不作验收依据 | Architect（本单） | 本单正文 `proposed_acceptance` 第 1 条 + #3222 立项理由（「系统出错」不得伪装成「没有数据」） | 若 Owner 认为应保留 200（例如前端离线优先）→ 回 Architect 重写合同，本单 abort |
| D2 文案取值 = 与 `public.go` 同族基准逐字一致（「统计乐器数量失败」/「查询乐器列表失败」） | Architect（本单） | #2560：5xx 文案为固定字面量；同语义不得两套文案 | 若 Owner 要求更可行动的文案（如「乐器列表加载失败，请稍后重试」）→ 需同时改 `public.go` 与文档，回 Architect 增行 |
| D3 红绿实证 = 同测试内 legacy canary（复刻丢弃 error 的两句），并显式声明它不替代正式修复路径证据 | Architect（本单） | 仓库无跨版本双二进制比对设施；canary 可在确定性注入下复现修前结果 | 若审计要求「真·修前 commit 复跑」→ 改为 `git worktree` + `git show` 打补丁的双构建取证（重命令，须 Architect 追加行与降级其它行） |
| D4 同族未收口端点**不在本单扩张**（19 处 `Count`、30+ 处 `Find`）；仅在本单记录清单与复现命令 | Architect + Owner | #3222 冻结计划 Out of Scope 第 5 条 / D5 已裁定「统一错误处理另立 Issue」；本单是那一条的**定点**收口，不是统一收口单 | 若 Owner 决定本单扩面 → 必须重新 baseline（矩阵行数、Files、证据全部重写），或另立统一收口单并把本单降级为其中一行 |
| D5 全量回归归属：本单是独立 Issue（正文无 `Parent:`），`go build ./...` + `go test ./...` 由 pre-ready **P5** 承担；合同行只跑 `-run` 定向用例与静态清点 | Architect（本单） | `pre-ready-check.sh` 的 P5 定义 | 合同行不得出现全量套件命令（P20 反向校验）；P5 失败按 `plan_gap` 回 Architect |
| D6 测试库 = 一次性库 `tuneloop_test_3396`（`POSTGRES_PORT=15433`），禁止指向开发库/预生产库 | Architect（本单） | #2341/#2288 测试库生命周期口径；#3204 runner 同形 | 若该端口 PG 不可达 → `/work` 报 `INFRA-BLOCKED` 并 `holdon`（reason `test-db-unavailable`），不得改用开发库取证 |
| D7 合同证据需**两轮**生成：`verify_lib_finish` 对账的是整张合同，首轮兄弟产物缺失会判 `RESULT: FAIL` | Architect（本单） | `verify_lib_finish` → `contract-tokens.sh --verify` | 若只跑一轮即红 → 按 §2 第 4 步整体复跑；仍红则按 `MISS:`/`VALUE_MISMATCH:` 定位，不得手改产物 |

## Out of Scope

- **不扩张同族端点**：`backend/handlers/**` 其它列表端点的 `Count`/`Find` 静默吞错（§0 第 10 行清单）不在本单；统一收口按 #3222 D5 由 Owner 另立 Issue（D4）。
- **不改 `loadMerchantPricingConfigJSON` 的降级语义**（#3202 D7：配置读失败 WARN + 内置模板，不 fail-closed）——本单只收口 `Count`/`Find`。
- **不改前端**：`frontend-pc/**` / `frontend-mobile/**` 零改动（L2 已透传 CJK 固定文案）。
- **不改其它接口的错误语义**：`GET /api/user/instruments/:id`（`GetInstrument`）的 DB 错误语义不在本单（其 `First` 错误当前映射 404，属既有口径，另立）。
- **不改 `#3222` 已冻结的 40002 断言**（`user_instruments_params_3222_test.go`）：本单只新增 DB error 路径断言。
- **不新增迁移/模型字段**：无 DDL、无 `models/**` 改动。
- **不做真实网络中断演练**：DB 故障注入止于 sqlmock + 一次性测试库，生产侧演练不属本单。

## Dependencies

无

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3396.sh r1 > docs/evidence/3396/R1-count-fail.txt 2>&1` | `docs/evidence/3396/R1-count-fail.txt` | `R1_COUNT_HTTP=500`、`R1_COUNT_CODE=50000`、`R1_COUNT_MSG_HIT=1`、`R1_COUNT_LIST_ABSENT=1`、`R1_COUNT_LOG_TENANT=1`、`R1_COUNT_LEGACY_200_EMPTY=1` | `500` / `50000` / `1` / `1` / `1` / `1` | 把 `Count` 的 `.Error` 检查删掉（恢复修前形态）→ handler 返回 200 + `total=0` + 空列表，`R1_COUNT_HTTP` 变 200、`R1_COUNT_LIST_ABSENT` 变 0；把日志参数裁剪到只剩 error → `R1_COUNT_LOG_TENANT` 变 0 | dev |
| R2 | `bash scripts/verify-3396.sh r2 > docs/evidence/3396/R2-find-fail.txt 2>&1` | `docs/evidence/3396/R2-find-fail.txt` | `R2_FIND_HTTP=500`、`R2_FIND_CODE=50000`、`R2_FIND_MSG_HIT=1`、`R2_FIND_LIST_ABSENT=1`、`R2_FIND_LOG_TENANT=1`、`R2_COUNT_OK=1` | `500` / `50000` / `1` / `1` / `1` / `1` | 把 `Find` 改回无 `.Error` 检查 → 返回 200 + 空列表，`R2_FIND_HTTP` 变 200、`R2_FIND_LIST_ABSENT` 变 0；把 `Count` 也一并注入失败 → `R2_COUNT_OK` 变 0（证明失败点定位失效） | dev |
| R3 | `bash scripts/verify-3396.sh r3 > docs/evidence/3396/R3-happy-path.txt 2>&1` | `docs/evidence/3396/R3-happy-path.txt` | `R3_HAPPY_HTTP=200`、`R3_HAPPY_CODE=20000`、`R3_HAPPY_LIST_LEN=1`、`R3_HAPPY_TOTAL=1` | `200` / `20000` / `1` / `1` | 把错误分支写成无条件 500（或把 `Count` 检查放到成功返回之后仍 `return`）→ `R3_HAPPY_HTTP` 变 500；把种子的 `stock_status` 改成 `rented` → `R3_HAPPY_LIST_LEN` 变 0 | dev |
| R4 | `bash scripts/verify-3396.sh r4 > docs/evidence/3396/R4-docs-api.txt 2>&1` | `docs/evidence/3396/R4-docs-api.txt` | `R4_DOC_COUNT_MSG=1`、`R4_DOC_FIND_MSG=1`、`R4_DOC_5XX_ROWS=2`、`R4_DOC_GATE_VIOLATION=0`、`R4_IMPL_ERR_CONCAT=0` | `1` / `1` / `2` / `0` / `0` | 文档只加 1 行 5xx（漏 `Find`）→ `R4_DOC_5XX_ROWS` 变 1、`R4_DOC_FIND_MSG` 变 0；把实现文案改写成含 `err.Error()` 的拼接 → `R4_IMPL_ERR_CONCAT` 变 1 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3396/R1-count-fail.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3396/R2-find-fail.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3396/R3-happy-path.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3396/R4-docs-api.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 2. 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3396 --fresh`；worktree 内 `git fetch origin --prune` 并核对 §0 第 1–3 行的行号/形态（不一致 → `plan_gap`）；
1. 改 `backend/handlers/user_rental.go` 两处（§1.1）；
2. 新增 `backend/handlers/user_instruments_3396_test.go`（§1.2：三个用例 + legacy canary）；
3. 改 `docs/spec/api/api.md` §6.0（§1.3：2 行 + 1 段注记）；
4. 写 `scripts/verify-3396.sh`（`source scripts/verify-lib.sh`；`verify_lib_provenance 3396` 首行、`verify_lib_finish 3396` 收尾；r1–r4 + `selfcheck`；重命令经 `heavy-run.sh`；R3 前确保一次性库存在）；
5. 用 `bash scripts/contract-tokens.sh --plan docs/evidence/3396/plan.md --checklist` 照抄 token，禁止手打；
6. 生成证据：`for r in r1 r2 r3 r4; do bash scripts/verify-3396.sh $r > docs/evidence/3396/<artifact> 2>&1; done` —— **首轮**兄弟产物未齐会按合同对账输出 `RESULT: FAIL`（预期），再整体复跑一遍使四条产物均为 `RESULT: PASS`（幂等）；
7. 写 `docs/evidence/3396/evidence.json`（4 行 `pass=true`，`command`/`assert`/`expected`/`negative` 与合同逐字一致）；
8. 提交 fix commit 后重跑第 6、7 步（证据必须 post-fix，`dirty=false`）；
9. `~/.config/opencode/scripts/pre-ready-check.sh`（独立 Issue，P5 承担全量）→ `exit 0` 后 `status:ready`。

## Files（变更文件清单）

- `backend/handlers/user_rental.go`
- `backend/handlers/user_instruments_3396_test.go`
- `docs/spec/api/api.md`
- `scripts/verify-3396.sh`
- `docs/evidence/3396/plan.md`
- `docs/evidence/3396/evidence.json`
- `docs/evidence/3396/R1-count-fail.txt`
- `docs/evidence/3396/R2-find-fail.txt`
- `docs/evidence/3396/R3-happy-path.txt`
- `docs/evidence/3396/R4-docs-api.txt`
- `docs/evidence/3396/pre-ready-3396.json`

### Workload

- Size: M
- Basis: 4 个实现/工具文件（1 handler 修改 + 1 新测试文件 + 1 核心文档 + 1 新证据 runner）+ 4 条合同行；无迁移、无模型/字段变更、无新依赖（复用 `go-sqlmock` 与既有测试夹具）、无前端改动
- Confidence: high

*Model: DeepSeek V4.1 Flash 1017*

