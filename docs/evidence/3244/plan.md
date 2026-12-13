## Accepted Plan (Rev 2)

Issue: #3244 — [Follow-up of #3181] 读时定价回归：价格排序 SQL 的商户折扣以未加类型的绑定参数注入，pgx extended protocol 推断为 text，绑定 int 失败
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,needMore" --files "backend/handlers/public.go,backend/handlers/public_instruments_discount_sql_3244_test.go,scripts/verify-3244.sh,docs/evidence/3244/sql-bind-audit.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（cap 后保留 5 个，baseline 三项齐全）。
> - `WARN:CHECK_UNKNOWN_TAG status:accepted` / `WARN:CHECK_UNKNOWN_TAG needMore`：两个标签不在 `prompts/checks/index.tsv`，按 D9 登记，不改变检查集。
> - Rev 2 来源：`/work` 的 Investigation Packet（`root_cause: plan_gap`，2026-12-09T19:03:30Z）。Rev 1 的两处计划缺陷：① R4（预生产 curl，责任人 ops）与 pre-ready P12「每行必须 pass=true」互为前置（预生产部署发生在 merge 之后）；② `default_query_exec_mode=extended` 不是 pgx 合法值（R2 会以连接错误红，而不是断言红）。本 Rev 采纳 packet 方案 1：预生产端到端移入 `## Ops Follow-up`，合同 R4 改为 dev 侧 handler 端到端行，扩展协议模式统一为 `cache_statement`。
> - light 边界：本轮只读 `gh` / `grep` / `git` / `ls` / `sed` / `wc` 与代码阅读；未运行 `go build/test`、`make`、全量 pre-ready，未创建 worktree。运行期证据由 `/work` 生成。

## 现状核对（只读）

| 事实 | 位置 | 说明 |
|---|---|---|
| 折扣 CASE 生成 | `backend/handlers/public.go:129-149` | 生成 `(CASE instruments.tenant_id WHEN ? THEN ? ELSE ? END)::numeric`；`THEN/ELSE` 值参数无 cast（缺陷点） |
| 空集分支缺失 | `backend/handlers/public.go:129-149` | `len(discounts) == 0` 时仍输出 `(CASE instruments.tenant_id ELSE ? END)` —— 没有 WHEN 的非法 CASE；`public.go:283` 配置读取失败正是该分支 |
| 排序表达式 | `backend/handlers/public.go:155-160`、`182-191` | display = `(CASE WHEN base > 0 THEN ROUND(base * (100 - discount) / 100, 2) END)`；order = class 0/1/2 ASC + 价格方向 + 稳定序 (sn, id) |
| 两个调用方 | `backend/handlers/public.go:289`、`backend/handlers/user_rental.go:225` | public 列表（`sort=price_asc` / `price_desc`）与用户端列表（默认 `sort=price`）共用同一表达式 |
| 测试协议盲区 | `backend/handlers/main_test.go:151` | `TestMain` 全局 `TUNELOOP_DB_SIMPLE_PROTOCOL=1` → 参数按文本发送，类型推断缺陷不可见（#3181 的 `TestPublicInstrumentsPriceSort3047` 因此本地绿） |
| 生产协议 | `backend/database/db.go:193-195` | 只有 env=1 时才追加 `default_query_exec_mode=simple_protocol`；默认即 pgx `cache_statement`（生产使用的 extended protocol 模式） |
| pgx 合法取值 | `go.mod:44`（pgx v5.6.0）与 `conn.go:171-188` | 仅 `cache_statement` / `cache_describe` / `describe_exec` / `exec` / `simple_protocol`；`extended` 非法 → Rev 1 的 R2 会连接失败 |
| 同类清点 | 4 条清点命令（见 D4） | `THEN ?` 与 `ELSE ?` 仅 `public.go:140` / `143`；`clause.Expr{SQL:` 2 处（`public.go:290`、`user_rental.go:226`）；`Raw/Exec` 含 `?` 33 处；已有 `?::` cast 10 处 |
| 可复用夹具 | `backend/handlers/public_instruments_sort_3047_test.go:400`（`sort3047Setup`） | 播种 4 租户定价配置 + 20 台以上乐器，返回只挂 public 路由的 gin 引擎；期望顺序由夹具独立推导（`sort3181Order`），禁止按实测回填 |
| 可复用换库钩子 | `backend/testutil/seed.go:78`（`SetDB`） | 用例内换入任意 gorm 连接并在 `t.Cleanup` 还原（#2264 同款），因此可以只对本用例使用扩展协议连接 |
| 可复用用户端路由 | `backend/handlers/user_instruments_3204_test.go:53-70` | 注入 `middleware.ContextKeyTenantID` 并挂 `GET /api/user/instruments` 的既有 setup 模式，可照搬 |

## 变更设计

### D1 折扣 CASE 显式类型（`backend/handlers/public.go`）

`publicInstrumentDiscountCaseSQL` 每个分支改为 `WHEN ?::uuid THEN ?::numeric`，末尾 `ELSE ?::numeric END`（外层 `)::numeric` 保留）。参数顺序与数量不变（tenant, discount, default），两个调用方零改动。

### D2 空折扣集分支

`len(discounts) == 0` 时直接返回 `(?::numeric)` + 默认档折扣参数（恰好 1 个 var），不再生成没有 WHEN 的非法 `CASE`。触发路径：`public.go:283`（配置读取失败时 `discounts = map[string]int{}`）以及新环境/无 `merchant_pricing_configs` 行的租户集合。

### D3 扩展协议回归测试（新增 `backend/handlers/public_instruments_discount_sql_3244_test.go`）

| 用例 | 内容 | 断言与 token |
|---|---|---|
| `TestDiscountCaseSQLText3244` | 非空 map 生成的 SQL 文本；空 map 生成的 SQL 文本 | 含 `WHEN ?::uuid THEN ?::numeric` 两处与 `ELSE ?::numeric`（`SQL_CAST_OK=1`）；空 map 输出 `(?::numeric)` 且不含 `CASE`（`SQL_EMPTY_OK=1`） |
| `TestDiscountCaseSQLRuntime3244` | 直连 pgx（`default_query_exec_mode=cache_statement`，不继承 simple 协议）执行 `SELECT <折扣表达式> FROM instruments LIMIT 0`，覆盖空 map 与非空 map | 无 encode 错误（`EXT_EMPTY_OK=1`、`EXT_NONEMPTY_OK=1`）；同一连接执行未 cast 的旧表达式必须报 `unable to encode`（`EXT_UNTYPED_FAILS=1`，红证明） |
| `TestPublicInstrumentsPriceSort3244` | 复用 `sort3047Setup` 播种后用 `testutil.SetDB(t, ext)` 换入扩展协议连接，走真实 handler | public 两向 id 序列 == `sort3181Order(fx, price, direction)`（`HANDLER_ASC_OK=1`、`HANDLER_DESC_OK=1`）；用户端不传 sort 返回 `code=20000` 且 total 不小于夹具该租户 available 行数（`HANDLER_USER_OK=1`）；同连接执行 handler ORDER BY 的未 cast 变体必须 encode 失败（`HANDLER_UNTYPED_FAILS=1`） |

连接 helper `openExtended3244(t)`：从 `database.LoadConfig()` 取 host/port/user/password/dbname/sslmode 拼 DSN，追加 `default_query_exec_mode=cache_statement`（= 生产默认；pgx v5.6.0 没有 `extended` 字面值），`gorm.Open(postgres.Open(dsn))` 后 `t.Cleanup` 关闭；断言生效模式并输出 `TEST_PG_MODE=cache_statement`。

### D4 同类审计（`docs/evidence/3244/sql-bind-audit.md`）

重跑 4 条清点命令，逐条给出 `file:line` / 上下文 / 判定 / 修复；判据：`WHERE col = ?` / `SET col = ?` / `VALUES (?)` 类型由列决定 → 安全；CASE、COALESCE、函数参数、SELECT 列表、算术等表达式位置必须显式 cast。已知三个非比较点必须单独给结论：`backend/handlers/site.go:99`（子查询别名 `distance <= ?`，类型来自子查询 double precision）、`backend/handlers/permission_manage.go:196`（`cus_perm_codes = ?`，列类型 jsonb）、`backend/handlers/permission_manage.go:318`（已带 `?::text`）。审计表结论必须 `AUDIT_UNSAFE_LEFT=0`，不留「待定」。

### D5 证据 runner（新增 `scripts/verify-3244.sh`）

子命令 `r1`–`r4` 加 `selfcheck`；`source scripts/verify-lib.sh`；每个产物首行 `verify_lib_provenance`、末行 `verify_lib_finish`（#3046 契约对账）；token 用 `expect_token` 断言（与 `scripts/verify-3204.sh` 同款）。重命令经 `scripts/heavy-run.sh`（host 锁只包命令本身）。采集两遍：首遍生成全部产物（此时 `verify_lib_finish` 因其余行产物缺失会写 `RESULT: FAIL`），第二遍后每行均为 `RESULT: PASS`，两遍之后才生成 `evidence.json`。`r4` 额外断言审计表数据行数为 33 且无待定标记。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 折扣 CASE 显式 cast + 空集分支（文本、扩展协议表达式执行、红绿） | `backend/handlers/public.go`、`backend/handlers/public_instruments_discount_sql_3244_test.go` | `bash scripts/verify-3244.sh r1` | 折扣 map 非空 或 空 | linux（一次性测试库 127.0.0.1:15433） | `TEST_PG_MODE=cache_statement`、`SQL_CAST_OK=1`、`SQL_EMPTY_OK=1`、`EXT_EMPTY_OK=1`、`EXT_NONEMPTY_OK=1`、`EXT_UNTYPED_FAILS=1`，末行 `RESULT: PASS` | `docs/evidence/3244/R1-sql-cast.txt` |
| R2 既有 #3047 排序契约不回退 | `backend/handlers/public_instruments_sort_3047_test.go`（只读引用） | `bash scripts/verify-3244.sh r2` | simple 协议既有夹具 | linux（一次性测试库） | `EXISTING_SORT_PASS=1`、`EXISTING_SORT_EXIT=0`，末行 `RESULT: PASS` | `docs/evidence/3244/R2-existing-sort.txt` |
| R3 handler 端到端（扩展协议）：public 两向 + 用户端默认 sort=price | `backend/handlers/public.go`、`backend/handlers/public_instruments_discount_sql_3244_test.go` | `bash scripts/verify-3244.sh r3` — 调用 GET /api/public/instruments?sort=price_asc 与 GET /api/public/instruments?sort=price_desc 与 GET /api/user/instruments | 扩展协议连接 + 4 租户定价配置 | linux（一次性测试库） | `TEST_PG_MODE=cache_statement`、`HANDLER_ASC_OK=1`、`HANDLER_DESC_OK=1`、`HANDLER_USER_OK=1`、`HANDLER_UNTYPED_FAILS=1`，末行 `RESULT: PASS` | `docs/evidence/3244/R3-handler-extended.txt` |
| R4 同类审计（33 处 Raw/Exec + 2 处 clause.Expr + CASE 站点） | `docs/evidence/3244/sql-bind-audit.md`、`scripts/verify-3244.sh` | `bash scripts/verify-3244.sh r4` | 仓库静态清点 | linux | `AUDIT_CASE_UNCAST=0`、`AUDIT_CAST_SITES=1`、`AUDIT_EXPR_VARS=2`、`AUDIT_RAW_TOTAL=33`、`AUDIT_TABLE_ROWS=33`、`AUDIT_UNSAFE_LEFT=0`，末行 `RESULT: PASS` | `docs/evidence/3244/R4-audit.txt` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 折扣 CASE 生成 | `backend/handlers/public.go:129-149` | 单一生成点；参数顺序 tenant, discounts, default |
| 使用方 | `backend/handlers/public.go:289`、`backend/handlers/user_rental.go:225` | 两个端点共用同一 ORDER BY 片段 |
| 折扣解析 | `backend/services` 的 `MaxTierDiscountPercent` | 折扣为 int（0-100），由 Go 侧解析配置，SQL 不重算配置语义 |
| 空集来源 | `backend/handlers/public.go:283` | 配置读失败 → `discounts = map[string]int{}` → 旧代码生成非法 CASE |
| 协议模式 | `backend/database/db.go:193-195`、pgx `conn.go:171-188` | 生产默认 `cache_statement`；simple 只在测试 env 下启用 |
| 夹具 | `backend/testdata/public_instruments_price_sort.json`、`sort3047Setup` | 4 租户（含无配置行租户）+ 20 台以上乐器 + 两向期望序列 |
| 预生产现象 | Issue 正文日志（2026-12-09） | `failed to encode args[1]: unable to encode 0 into text format for text (OID 25)`，与 packet 实测的未 cast 表达式报错逐字一致 |

**差异核对与损坏输入拒绝**

- 空折扣 map 必须走 D2 分支；若仍生成 `CASE` 且无 `WHEN` → `SQL_EMPTY_OK=0`，该行判红。
- `publicInstrumentPriceSortOrderSQLWith` 的 class 0/1/2 分段、`NULLS LAST`、稳定序 (sn, id) 语义不变；本单只改值参数类型与空集分支。
- 不允许用 simple 协议用例替代红证明：`EXT_UNTYPED_FAILS` / `HANDLER_UNTYPED_FAILS` 必须在扩展协议连接上得到 encode 错误。
- 夹具期望序列由公式独立推导（`sort3181Order`），禁止按实测回填；不一致即计划/夹具缺陷，回架构师。
- 生产与预生产的 `merchant_pricing_configs` 各 4 行（非空），R3 覆盖非空 map；空 map 由 R1 覆盖。

**工具预检（light 边界）**

- 本轮只用 `gh` / `grep` / `git` / `ls` / `sed` / `wc` 与只读代码阅读；未运行 `go`、`make`、全量 pre-ready。
- `default_query_exec_mode` 取值来源已核对到 pgx 源码行（`conn.go:171-188`），不依赖记忆。
- 清点数量（1 / 2 / 33 / 10）由本机只读 grep 现场取得，`/work` 必须重跑同一命令并以输出为准。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 修复方式 | SQL 显式 cast（不改绑定参数类型与调用方） | architect | 本计划 accept | 改为 Go 侧字符串化绑定需重写 D1/D2 与全部证据 |
| D-2 空集处理 | 直接返回 `(?::numeric)` + 默认档参数 | architect | 本计划 accept | 保留无 WHEN 的 CASE → R1 判红 |
| D-3 扩展协议模式 | `default_query_exec_mode=cache_statement`（生产默认；pgx v5.6.0 无 `extended` 字面值） | architect | 本计划 accept | 使用 `extended` → 连接失败，R1/R3 判红 |
| D-4 预生产端到端 | 移入 `## Ops Follow-up`，由 `/review` 关闭分支用 `scripts/ops-followup.sh` 建 `waitForConfirm` 跟踪单 | ops | 本计划 accept | 写回合同行 → pre-ready P12 与 merge 互为前置，再次死锁 |
| D-5 红绿证明位置 | 测试内断言「未 cast 表达式必须 encode 失败」（`EXT_UNTYPED_FAILS`、`HANDLER_UNTYPED_FAILS`） | architect | 本计划 accept | 用 simple 用例替代 → 不得 ready |
| D-6 换库方式 | 用例内 `testutil.SetDB(t, ext)` + `t.Cleanup` 还原，复用 #3047（public）与 #3204（用户端）夹具 | architect | 本计划 accept | 新建测试库/并行用例 → 全局单例竞争，R3 不稳定 |
| D-7 模型/枚举/迁移 | 本单零改动：无新模型、无新枚举、无 `database/migrations/` 变更 | architect | 已核对（改动面见 `### Files`） | 若触碰迁移 → `db-migration-check` 转为强制并重写计划 |

## Out of Scope

- 测试协议 harness 的通用改造（#3245 跟踪）；
- 定价公式与折扣口径变更（#3181 已交付）；
- 前端排序交互（Home.jsx / 小程序列表）改动；
- 其余 `Raw/Exec` 调用点改写（本单只审计，不逐个改）；
- 预生产与生产的部署动作、部署后 curl（由 `## Ops Follow-up` 跟踪单承接）。

## G0 Golden Acceptance

| 记录 | fixture | entry | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 折扣 map 空 与 `{tenant: 0, tenant2: 25}` | `bash scripts/verify-3244.sh r1` | `docs/evidence/3244/R1-sql-cast.txt` | 六个 token 符合期望；`RESULT: PASS` | 去掉 `::numeric` → `SQL_CAST_OK=0`；空集保留 CASE → `SQL_EMPTY_OK=0`；改回 simple 协议 → `EXT_UNTYPED_FAILS=0` | 首行 `# build=` / `# commit=` / `# dirty=false` |
| G0-R2 | #3047 共享夹具（`backend/testdata/public_instruments_price_sort.json`） | `bash scripts/verify-3244.sh r2` | `docs/evidence/3244/R2-existing-sort.txt` | `EXISTING_SORT_PASS=1`、`EXISTING_SORT_EXIT=0` | 改坏排序键 → 用例 FAIL | 同上 |
| G0-R3 | `sort3047Setup` 播种的 4 租户 + 20 台以上乐器 | `bash scripts/verify-3244.sh r3` | `docs/evidence/3244/R3-handler-extended.txt` | 五个 token 符合期望；asc/desc 序列逐 id 相等；用户端 code=20000 | 折扣 CASE 回退未 cast → 端点 50000，`HANDLER_ASC_OK=0` | 同上 |
| G0-R4 | 仓库静态源码（当前 HEAD） | `bash scripts/verify-3244.sh r4` | `docs/evidence/3244/R4-audit.txt` | 六个 token 符合期望；审计表 33 行全部有判定 | 新增未 cast 的 `THEN ?` → `AUDIT_CASE_UNCAST` 变 1 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3244.sh r1 > docs/evidence/3244/R1-sql-cast.txt 2>&1` | `docs/evidence/3244/R1-sql-cast.txt` | exit 0；首行 provenance；token `TEST_PG_MODE=cache_statement`、`SQL_CAST_OK=1`、`SQL_EMPTY_OK=1`、`EXT_EMPTY_OK=1`、`EXT_NONEMPTY_OK=1`、`EXT_UNTYPED_FAILS=1`；末行 `RESULT: PASS` | 六个 token 取上述值 | 去掉 `::numeric` → `SQL_CAST_OK=0`；空集保留 CASE → `SQL_EMPTY_OK=0`；simple 协议连接 → `EXT_UNTYPED_FAILS=0` | dev |
| R2 | `bash scripts/verify-3244.sh r2 > docs/evidence/3244/R2-existing-sort.txt 2>&1` | `docs/evidence/3244/R2-existing-sort.txt` | exit 0；首行 provenance；token `EXISTING_SORT_PASS=1`、`EXISTING_SORT_EXIT=0`；末行 `RESULT: PASS` | 两个 token 取上述值 | 改坏排序表达式 → 用例 FAIL，`EXISTING_SORT_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3244.sh r3 > docs/evidence/3244/R3-handler-extended.txt 2>&1` | `docs/evidence/3244/R3-handler-extended.txt` | exit 0；首行 provenance；token `TEST_PG_MODE=cache_statement`、`HANDLER_ASC_OK=1`、`HANDLER_DESC_OK=1`、`HANDLER_USER_OK=1`、`HANDLER_UNTYPED_FAILS=1`；末行 `RESULT: PASS` | 五个 token 取上述值 | 折扣 CASE 回退未 cast → 端点 50000，`HANDLER_ASC_OK=0` | dev |
| R4 | `bash scripts/verify-3244.sh r4 > docs/evidence/3244/R4-audit.txt 2>&1` | `docs/evidence/3244/R4-audit.txt` | exit 0；首行 provenance；token `AUDIT_CASE_UNCAST=0`、`AUDIT_CAST_SITES=1`、`AUDIT_EXPR_VARS=2`、`AUDIT_RAW_TOTAL=33`、`AUDIT_TABLE_ROWS=33`、`AUDIT_UNSAFE_LEFT=0`；末行 `RESULT: PASS` | 六个 token 取上述值 | 新增未 cast 的 `THEN ?` → `AUDIT_CASE_UNCAST` 变 1 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3244/R1-sql-cast.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3244/R2-existing-sort.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3244/R3-handler-extended.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3244/R4-audit.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Ops Follow-up

- 待办（原文保留）：预生产部署 build 不低于本单 fix commit 后，执行
  - `curl 'http://localhost:5563/api/public/instruments?page=1&pageSize=3&sort=price_asc'`
  - `curl 'http://localhost:5563/api/public/instruments?page=1&pageSize=3&sort=price_desc'`
  - 已登录会话 `GET /api/user/instruments`（不传 sort）
- 验收口径：三请求均 `code=20000`；asc 价格非递减、desc 非递增（排除无价与非可租）。
- 承接方式：`/review` 关闭分支执行 `bash ~/.config/opencode/scripts/ops-followup.sh --origin 3244 --action ... --target ... --acceptance ... --apply` 生成标题为 `[Ops-Followup of #3244]` 的跟踪单，仅带 `waitForConfirm`（无 `status:*`，不进入流水线）。
- 不阻塞：本单 `status:ready` 与合并不依赖该待办；D-4 的「未执行不得 done」改由跟踪单承接。

## Dependencies

- dependencies: none

### Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 修复 | `backend/handlers/public.go` |
| 新增测试 | `backend/handlers/public_instruments_discount_sql_3244_test.go` |
| 新增脚本 | `scripts/verify-3244.sh` |
| 审计表 | `docs/evidence/3244/sql-bind-audit.md` |
| 计划 | `docs/evidence/3244/plan.md` |
| 证据 | `docs/evidence/3244/R1-sql-cast.txt`、`docs/evidence/3244/R2-existing-sort.txt`、`docs/evidence/3244/R3-handler-extended.txt`、`docs/evidence/3244/R4-audit.txt` |
| 证据元数据 | `docs/evidence/3244/evidence.json` |
| gate 报告 | `docs/evidence/3244/pre-ready-3244.json` |
| 既有测试（只读引用，不改） | `backend/handlers/public_instruments_sort_3047_test.go` |
| 既有夹具（只读引用，不改） | `backend/testdata/public_instruments_price_sort.json`、`backend/handlers/user_instruments_3204_test.go`、`backend/testutil/seed.go` |
| 审计引用（只读） | `backend/handlers/user_rental.go`、`backend/handlers/site.go`、`backend/handlers/permission_manage.go` |

### Workload

- Size: M
- Basis: 1 处 SQL 生成函数（D1/D2）+ 1 个测试文件（3 个用例）+ 1 个 verify 脚本 + 4 条证据行 + 1 份审计表；无 migration、无外部依赖
- Confidence: high

