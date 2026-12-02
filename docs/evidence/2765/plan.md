## Accepted Plan — #2765 地址写入必填校验：空 body 不再落库全空地址

### 0. 结论与范围

`POST /api/user/addresses` 目前只做 `ShouldBindJSON`，没有任何业务必填判定：`{}` 绑定成功（全部字段为 Go 零值）→
`user_addresses` 落一条 `recipient_name/phone/province/city/detail` 全空的记录（迁移 058 的列是
`NOT NULL DEFAULT ''`，数据库层不会拦空串）。`PUT /api/user/addresses/:id` 用**全字段覆盖**的
`Updates(map[string]interface{})`，同一个缺口更严重：`{}` 会把已有地址就地清空（同一缺陷类，§3.3 一并处理）。

本单交付：

1. `CreateAddress` / `UpdateAddress` 共用**一条**必填判定（收件人、手机号、省份、城市、详细地址），
   空白串（`"   "`）同样拒绝；失败返回 `400 + code=40002`，文案走既有唯一 owner `bindmsg` 的字段称呼
   （`参数不合法：收件人不能为空`），**只报第一个缺失字段**、顺序固定。
2. 新增 handler 用例覆盖 Issue 要求的三类（空 body / 缺字段 / 类型错误）+ 空白串 + 直辖市（`district` 可空）
   + `PUT {}` 不清空既有行；同步修正 2 处既有夹具（§2）。
3. `docs/spec/api/api.md` §8.10.2/§8.10.3 补「必填字段 + 40002 失败形态」（当前文档只给全字段示例，未声明必填集合）。
4. 证据执行器 `scripts/verify-2765.sh`（r1–r4）+ 4 份产物 + `evidence.json`。

**明确不做**：不改数据库约束、不改 `district`/`postal_code` 的格式校验、不改前端（H5/weapp/PC）、
不改 List/SetDefault/Delete 三个端点、不做历史脏数据清理（D5/D7）。

### 1. Input Truth & Tool Preflight

- **Source of truth（被测行为）**：仓库代码 —— `backend/handlers/user_address.go`（`CreateAddress` :90-164、
  `UpdateAddress` :167-231）、`backend/bindmsg/bindmsg.go`（`Message` / `FieldLabel` 单一文案 owner）、
  `backend/database/migrations/058_create_user_addresses.up.sql`（列全为 `NOT NULL DEFAULT ''`，故必须应用层拦）。
- **Issue 正文核对**：报障 `POST {} → 201/20000` 与代码一致（`ShouldBindJSON` 成功 + 无必填判定）；
  正文「省市区」需按数据形态收窄（见 D2），其余描述与本单范围一致，无路径偏差。
- **必填集合的数据依据（关键输入核对）**：
  - `frontend-mobile/src/data/regions.json`：34 个省级项；直辖市/特别行政区（北京/天津/上海/重庆/台湾/香港/澳门）
    的 `children` **没有下级**（`城市` 层级实际是区），因此 `district` 恒为空 → **`district` 不可设必填**。
  - `frontend-mobile/src/pages/Register.jsx:143`：注册落地址的守卫是 `if (province && city && detail)`
    （**不含 district**），与本单必填集合逐项一致。
  - `frontend-mobile/src/components/AddressManager.jsx:43-45`：必填只校验收货人/手机号，邮编仅 6 位格式 → 与 D4 一致。
- **损坏输入拒绝规则**：`go test` 失败 → 执行器 `GO_TEST_EXIT≠0` → `require_tokens` 缺 token → 产物 `RESULT: FAIL`（不假绿）；
  handler 测试依赖本地 Postgres（`testfixtures.SetupTestDB` 走 `database.LoadConfig` + `TUNELOOP_TEST_DB`），
  库不可用时 `GetTestDB` 直接 `t.Fatalf`（未设 `TUNELOOP_TEST_ALLOW_SKIP=1`）→ 判红而不是 skip。
- **Tool Preflight（盲区登记）**：
  - 证据只输出 `TOKEN=VALUE` 与 `--- PASS:` 行，**不打印裸 `go test` 命令行**，避免 P20 把行级定向测试误判为本地全量；
  - 行级命令一律带 `-run`（R1/R2 新用例、R3 既有 5 个套件、R4 `-run '^$'` 编译冒烟），全量 `go test ./...` 不在本单（§Gate Scope）；
  - `t.Logf` 输出的 token 由 `grep -F` 断言，token 值区分大小写与全角标点（文案含 `：`/`，`）；
  - 唯一外部条件＝本地 Postgres 测试库；缺失时失败而非跳过，`/work` 需先确认 `psql -d "$TUNELOOP_TEST_DB" -c 'select 1'`。
- **核心文档一致性**：`docs/spec/api/api.md` 是核心文档。当前 §8.10.2 只给全字段示例、**未声明必填集合**，
  与本单「补必填校验」**不冲突**（无「字段可空」的反向声明），因此按 §8 Step 4 属正常计划（非 `[Core Update Required]`）；
  §3.6 仍需同步文档，避免 review §7.4「spec 过期」判红。

### 2. 语义变更：被翻转的既有断言

| 位置 | 旧断言 / 旧夹具 | 新预期 | 理由 |
|---|---|---|---|
| `backend/handlers/user_address_test.go:105-107` | `PUT` body 只有 `recipient_name/phone/detail`，断言 200 | body 增补 `province`/`city`，仍断言 200 | 更新语义＝全字段覆盖且必填（api.md「同新增地址」），缺字段现在应 40002 |
| `backend/handlers/user_address_test.go:125-128` | shadow 用户 `POST` body 只有 `recipient_name/phone/detail`，断言 201 | body 增补 `province`/`city`，仍断言 201 | 同上；shadow 建档路径不应被必填校验误伤 |
| `backend/handlers/user_address_test.go:71` | 匿名 `validBody={recipient_name,phone,detail}`（401 用例） | **保持不动** | 匿名守卫在 `ShouldBindJSON`/必填判定**之前**，仍应 401/40001 |
| `backend/handlers/bind_error_2604_test.go:140-141` | `address.Create` body `{"province":123}` → `40002 参数不合法：省份类型不正确`；`address.Update` body `{"phone":123}` → 同上形态 | **保持不动**（断言值不变） | 解码期类型错误先于必填判定（D3 顺序锁定），文案 owner 不变 |

合计翻转既有夹具 **2 处**；另有 **2 处显式保持**（上表后两行），审计需核对「保持」项确实未被改动。

### 3. 实现要点（逐项，含验证方式）

#### 3.1 `backend/handlers/user_address.go` —— 必填判定单点

```go
// addressWriteRequest is the shared payload of CreateAddress / UpdateAddress
// (api.md §8.10.2: 更新请求体同新增). Extracted so both endpoints share one
// required-field predicate (#2765).
type addressWriteRequest struct { /* 原匿名结构体 8 个字段，json tag 逐字不变 */ }

// firstBlankAddressField returns the first required field that is blank after
// trimming, in the locked order recipient_name → phone → province → city → detail.
// district is intentionally absent: regions.json has no district level for
// 直辖市/特别行政区, so the field is legitimately "" (Decision Lock D2).
func firstBlankAddressField(req addressWriteRequest) string

// addressValidationMessage renders the 40002 message through bindmsg's single
// label owner (never concatenates raw Go field names).
func addressValidationMessage(req addressWriteRequest) string
```

- 判定顺序与文案单点：`strings.TrimSpace` 后为空 → `"参数不合法：" + bindmsg.FieldLabel(field) + "不能为空"`
  （`bindmsg` 全局表已含 `recipient_name=收件人`、`phone=手机号`、`province=省份`、`city=城市`、`detail=详细地址`）。
- 不改任何持久化值（不做 trim 回写），避免改变既有存储语义（D6）。
- **验证**：R1/R2 用例覆盖 5 个字段各自缺失 + 空白串 + 首字段优先。

#### 3.2 `CreateAddress` 接线（顺序锁定）

`ShouldBindJSON`（失败 → `40002` + `bindmsg.Message`，保持现状）→ **必填判定**（失败 → `400 + 40002`）→ 重复地址检查 → 事务写入。
必填判定必须在重复检查与事务之前，保证被拒请求**零写入**（无 `is_default` 重置副作用）。

- **验证**：R1 断言 `CREATE_ROWS_AFTER_REJECT=0`（被拒请求后 `user_addresses` 计数为 0）。

#### 3.3 `UpdateAddress`（同缺陷类邻居，一并收口）

同一 `addressWriteRequest` + `addressValidationMessage`；判定位置在 `ShouldBindJSON` 之后、`First(&addr)` 之前。

- 理由：`Updates(map)` 是全字段覆盖，`PUT {}` 会把既有行的 5 个必填列清空（与 Issue 报障同一「空值入口」类），
  且 api.md §8.10.3 明确「请求 Body: 同新增地址」——不修等于把脏数据入口留在写路径上。
- **验证**：R2 断言 `PUT {}` → 400/40002 且既有行逐字段不变；合法 `PUT` 仍 200 且生效。

#### 3.4 新增测试 `backend/handlers/user_address_required_2765_test.go`

复用同包既有夹具 `setupUserAddressTest(t, iamSub)` / `addrCall(...)`（不改其签名），三条用例 + `t.Logf` token：

- `TestUserAddressRequired2765Create`（表驱动）：
  `{}`、无 body、分别缺 5 个必填字段、`recipient_name="   "`、`detail="  "`、`{"province":123,...}` 类型错误；
  每个 case 断言 `status/code/message`；末尾断言 `user_addresses` 计数为 0。
- `TestUserAddressRequired2765DistrictOptional`：`province=北京市,city=东城区,district="",postal_code=""` → 201，
  且落库 `detail` 正确（直辖市形态不得被误拒）。
- `TestUserAddressRequired2765Update`：先建合法行 → `PUT {}` 400/40002 且回查 5 字段不变 → `PUT` 缺 detail 40002 →
  `PUT` 合法 200 且回查为新值。
- token 清单见 §Evidence Contract R1/R2（`CREATE_*` / `UPDATE_*`）。

#### 3.5 既有夹具同步：见 §2 前两行（仅增补 `province`/`city`，不改断言值）。

#### 3.6 `docs/spec/api/api.md` §8.10.2 / §8.10.3

在 §8.10.2 请求 Body 后补：**必填字段** = `recipient_name` / `phone` / `province` / `city` / `detail`
（`district` 在直辖市/特别行政区可为空；`postal_code` 可选，非空时前端校验 6 位数字）；
**校验失败** = `400` + `{"code":40002,"message":"参数不合法：<字段称呼>不能为空"}`（只报第一个缺失字段）；
§8.10.3 补「更新请求体同新增，同样执行必填校验」。

- **验证**：R4 断言 §8.10.2 小节文本含 `必填`、`district`、`40002`、`参数不合法`。

#### 3.7 `scripts/verify-2765.sh`（证据执行器）

- 用法 `bash scripts/verify-2765.sh <r1|r2|r3|r4>`；首行 provenance
  `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`；`FIX_REF` 默认
  `git log --grep="^fix(issue-2765)" -1`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`（锁/资源口径）。
- r1：`cd backend && go test ./handlers -run '^TestUserAddressRequired2765(Create|DistrictOptional)$' -count=1 -v`；
  r2：`-run '^TestUserAddressRequired2765Update$'`；
  r3：`-run '^(TestUserAddress_Anonymous401|TestUserAddress_LoggedIn_CRUD|TestUserAddress_ShadowUserAutoCreated|TestBindErrorMessages2604|TestSelfQueryTenantScope2621)$'`，
  并统计顶层 `^--- PASS: ` 行数为 5、`^--- FAIL: ` 行数为 0；
  r4：`cd backend && go build ./...` + `gofmt -l` 三个 Go 文件 + `go test ./handlers -run '^$' -count=1`（编译冒烟）+
  api.md §8.10.2/§8.10.3 文本断言。
- 每行产物写入 `docs/evidence/2765/R<n>-*.txt`，`RESULT: PASS/FAIL` 由 token 断言决定。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 创建路径必填拒绝（空 body/缺字段/空白/类型错误），被拒零写入 | `backend/handlers/user_address.go`、`backend/handlers/user_address_required_2765_test.go` | `bash scripts/verify-2765.sh r1` | `POST /api/user/addresses`：`{}`、无 body、逐个缺 5 个必填字段、`recipient_name="   "`、`province` 为数字、以及直辖市 `district=""` 合法请求 | 后端（handler 集成，Postgres 测试库） | 前四类全部 `400`+`40002` 且 `message` 逐字段点名（`参数不合法：收件人不能为空` 等）；无 body → `参数不合法，请检查后重试`；类型错误仍是 `参数不合法：省份类型不正确`；被拒后 `user_addresses` 计数 0；直辖市请求 `201` | R1 |
| R2 更新路径必填拒绝且不清空既有行 | `backend/handlers/user_address.go`、`backend/handlers/user_address_required_2765_test.go` | `bash scripts/verify-2765.sh r2` | `PUT /api/user/addresses/:id`：`{}`、缺 `detail`、合法全字段 | 后端（handler 集成，Postgres 测试库） | `{}`/缺字段 → `400`+`40002` 且回查 5 个必填列与请求前逐字段相同；合法请求 → `200` 且回查为新值 | R2 |
| R3 既有地址/绑定文案套件回归（夹具有增补但断言不变） | `backend/handlers/user_address_test.go`、`backend/handlers/bind_error_2604_test.go`、`backend/handlers/self_query_tenant_scope_2621_test.go` | `bash scripts/verify-2765.sh r3` | 5 个既有套件（匿名 401、登录 CRUD、shadow 建档、绑定文案 2604、自查询租户范围 2621） | 后端（handler 集成，Postgres 测试库） | 顶层 `--- PASS` 恰 5 条、`--- FAIL` 0 条；401 语义与 `40002 参数不合法：省份类型不正确` 文案逐字不变 | R3 |
| R4 编译 / gofmt / 编译冒烟 / api.md 契约补全 | `backend/handlers/user_address.go`、`backend/handlers/user_address_required_2765_test.go`、`backend/handlers/user_address_test.go`、`docs/spec/api/api.md` | `bash scripts/verify-2765.sh r4` | 修后干净工作树（4 个实现/测试文件 + 文档） | 后端 + 文档 | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`；§8.10.2 文本含 `必填`/`district`/`40002`/`参数不合法` 四项 | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 登录态 `iam_sub` + 本地 `users` 行；请求体：`{}` / 无 body / 逐个缺 5 个必填字段 / `recipient_name="   "` / `{"province":123,...}` / 直辖市 `province=北京市,city=东城区,district=""` | `handlers.CreateAddress`（`main.go:839` 注册的 `POST /api/user/addresses`） | `docs/evidence/2765/R1-create-required.txt` | 首行 provenance 合法且 `dirty=false`；`CREATE_EMPTY_BODY_STATUS=400`、`CREATE_EMPTY_BODY_CODE=40002`、`CREATE_EMPTY_BODY_MSG=参数不合法：收件人不能为空`、`CREATE_MISSING_FIELD_CASES=5`、`CREATE_WHITESPACE_REJECTED=1`、`CREATE_TYPE_ERROR_MSG=参数不合法：省份类型不正确`、`CREATE_NO_BODY_MSG=参数不合法，请检查后重试`、`CREATE_ROWS_AFTER_REJECT=0`、`CREATE_DISTRICT_OPTIONAL=1`、`CREATE_VALID_STATUS=201`、`GO_TEST_EXIT=0` | 修前形态：`POST {}` → 201 且新增 1 行（`CREATE_EMPTY_BODY_CODE=20000`、`CREATE_ROWS_AFTER_REJECT=1`）；用 `validator` 的 `required` 直接判空 → 空白串被放行（`CREATE_WHITESPACE_REJECTED=0`）；把 `district` 误设必填 → 直辖市 400（`CREATE_DISTRICT_OPTIONAL=0`）→ 均 FAIL |
| R2 | 先建 1 条合法地址（含 `is_default=true`）；再发 `PUT {}`、`PUT` 缺 `detail`、`PUT` 合法全字段 | `handlers.UpdateAddress`（`main.go:840` 注册的 `PUT /api/user/addresses/:id`） | `docs/evidence/2765/R2-update-required.txt` | provenance 合法；`UPDATE_EMPTY_BODY_STATUS=400`、`UPDATE_EMPTY_BODY_CODE=40002`、`UPDATE_EMPTY_BODY_MSG=参数不合法：收件人不能为空`、`UPDATE_MISSING_FIELD_CASES=5`、`UPDATE_ROW_UNCHANGED=1`、`UPDATE_VALID_STATUS=200`、`UPDATE_VALID_PERSISTED=1`、`GO_TEST_EXIT=0` | 修前形态：`PUT {}` → 200 且 5 个必填列被清空（`UPDATE_EMPTY_BODY_CODE=20000`、`UPDATE_ROW_UNCHANGED=0`）；校验写在 `First(&addr)` 之前但 `Updates` 仍覆盖空值（`UPDATE_ROW_UNCHANGED=0`）→ FAIL |
| R3 | 既有夹具（含 §2 增补后的 `province`/`city`）+ 匿名/shadow 形态 | 5 个既有测试套件经 `handlers` 包入口 | `docs/evidence/2765/R3-regression.txt` | provenance 合法；`GO_TEST_EXIT=0`、`REGRESSION_PASSED=5`、`REGRESSION_FAILED=0`；产物含 `TestUserAddress_Anonymous401`、`TestBindErrorMessages2604` 的 PASS 行 | 401 被判 400/40002（匿名守卫被挪到校验之后）、或 2604 文案被改写（比如自拼 `省份不能为空`）→ `REGRESSION_FAILED>0` → FAIL |
| R4 | 修后干净工作树（`user_address.go`、两个测试文件、api.md） | `go build ./...` + `gofmt -l` + `go test ./handlers -run '^$'` + api.md 文本断言 | `docs/evidence/2765/R4-build-docs.txt` | provenance 合法；`BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_DOC_REQUIRED_FIELDS=1`、`API_DOC_DISTRICT_OPTIONAL=1`、`API_DOC_40002=1` | 编译失败（`BUILD_EXIT≠0`）、任一文件 gofmt 有差异（`GOFMT_DIFF>0`）、文档未写必填集合或把 district 列为必填（`API_DOC_*` 为 0）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：4 份产物首行 `# build=1.0.<7 位短码> # commit=<40 位 sha> # dirty=false`，`commit` 必须等于本单
  `fix(issue-2765)` 提交，并与 `docs/evidence/2765/evidence.json` 的 `build/commit/dirty` 逐字一致（P12/P14）。
- **row count**：R1 的 `CREATE_*` token 行 10 条、R2 的 `UPDATE_*` token 行 6 条、R3 的 `--- PASS` 顶层行恰 5 条、R4 的 `*_EXIT`/`*_DIFF`/`API_DOC_*` 行 6 条。
- **ID set / 字段集合**：被缺字段 case 覆盖的字段集合必须**精确等于** `{recipient_name, phone, province, city, detail}`（5 个），
  且 `district` 不在其中（负例：把 `district` 加进必填集合 → R1/R2 的 `*_MISSING_FIELD_CASES` 与 `CREATE_DISTRICT_OPTIONAL` 同时不成立）。
- **language**：token 全大写 ASCII；`message` 断言保留全角 `：`/`，`；错误文案统一前缀 `参数不合法`。
- **derived values**：`CREATE_ROWS_AFTER_REJECT` 必须由 `db.Model(&models.UserAddress{}).Count` 推导（不得写死 0），
  `UPDATE_ROW_UNCHANGED` 必须由「请求前后逐字段比较」推导。
- **provenance**：见 headers；`dirty` 以 `git status --porcelain --untracked-files=no -- . ':(exclude)docs/evidence/2765'` 推导。
- **negative**：见 G0 各行 negative 列，均以 token 固定，不写在散文里。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| `POST {}` 建成全空地址 | 任意登录用户直接调接口 | `ShouldBindJSON` 只有解码，无业务必填判定；列 `NOT NULL DEFAULT ''` 兜不住空串 | 既有用例只发「合法全字段」与匿名 401，无空/缺字段用例 | `CreateAddress` | `backend/handlers/user_address.go` | 修前 `CREATE_EMPTY_BODY_CODE=20000`/`CREATE_ROWS_AFTER_REJECT=1`；修后 `40002`/`0` | 必填判定单点 + 空 body 用例常驻 |
| 只传 `recipient_name` 也能建半空地址 | 手写脚本/第三方客户端 | 同上（无逐字段判定） | 表驱动缺字段用例缺失 | `CreateAddress` | 同左 | 修前 201；修后 `CREATE_MISSING_FIELD_CASES=5` 全拒 | 逐字段 case 表驱动 |
| `"   "` 绕过判空 | 前端未 trim 或恶意请求 | 只用 `validator` 的 `required` 时空白串非零值 | 无空白串用例 | `CreateAddress`、`UpdateAddress` | 同左 | 修前 `CREATE_WHITESPACE_REJECTED=0`；修后 1 | 判定统一 `strings.TrimSpace` |
| `PUT {}` 把既有地址清空 | 任意客户端发空 body | 更新用全字段 `Updates(map)`，无必填判定 | 既有 CRUD 用合法全字段 `PUT`，空体不可见 | `UpdateAddress` | 同左 | 修前 `UPDATE_ROW_UNCHANGED=0`；修后 1 | 两入口共用同一判定函数 |
| 直辖市地址 `district` 恒空 | 用户选北京/上海等 | `regions.json` 省级项直接挂区、无下级 | 无直辖市夹具 | 前端 `AddressManager`、`Checkout`；`Register.jsx:143` | 判定集合（不加 district） | 修前无该用例；修后 `CREATE_DISTRICT_OPTIONAL=1` | Decision Lock D2 把集合与数据形态绑定 |
| 错误文案退化为 Go 字段名/英文 | 换成自拼字符串 | `bindmsg` 才是文案唯一 owner | 2604 用例只覆盖绑定期错误 | 所有 `40002` 响应 | `bindmsg.FieldLabel` 复用 | 修后 `CREATE_TYPE_ERROR_MSG=参数不合法：省份类型不正确` 与 2604 一致 | 禁止自拼字段称呼（计划锁定） |
| 匿名请求变成 400 而非 401 | 校验被放到 `addressGuard` 之前 | 守卫与校验顺序错误 | 401 用例 body 合法，掩盖顺序缺陷 | `CreateAddress`、`UpdateAddress` | 顺序：guard → bind → 必填 | `TestUserAddress_Anonymous401` 仍 PASS（R3） | 顺序写进计划与用例 |
| 重复地址检查在空值上命中/重置默认标志 | 空 body 先过重复检查 | 校验放在事务/重复检查之后 | 无「被拒后无写入」断言 | `CreateAddress` 事务段 | 校验前置到重复检查与事务之前 | `CREATE_ROWS_AFTER_REJECT=0` | 被拒零写入断言常驻 |
| 前端便捷建档静默丢地址 | Checkout 勾选「设置为我的收货地址」但省/市未选 | 前端只守卫 `recipient_name`，40002 被 `console.error` 吞掉 | 前端用例不覆盖 40002 | `frontend-mobile/src/pages/Checkout.jsx` 两处 | 本单不改（Out of Scope 登记，见 D7） | 不适用（下单 `deliveryAddress` 仍取表单值，用户侧结果不变） | 若 Owner 要求提示，另立前端 Issue |
| 历史脏地址仍可被列出 | 存量全空行 | 历史写入 | 无列表脏数据断言 | `ListAddresses` | 本单不改（数据清理属 ops） | 不适用（D5） | ops 清理另立，不静默改库 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|---|---|---|---|
| D1 必填集合锁定为 `recipient_name`、`phone`、`province`、`city`、`detail` 五字段，顺序即报错顺序 | Architect | 本计划接受即锁定 | 集合若变动，R1/R2 的 `*_MISSING_FIELD_CASES=5` 与 G0「字段集合精确相等」断言同时失效 → 回 Architect |
| D2 `district` **不**设必填（Issue 正文「省市区」按数据形态收窄） | Architect | 本计划接受即锁定（依据：`regions.json` 直辖市无下级、`Register.jsx:143` 只守 `province&&city&&detail`） | 设必填会让直辖市/港澳台地址 400，且注册落址静默失败 → 不可接受 |
| D3 校验顺序：`addressGuard` → `ShouldBindJSON` → 必填判定 → 重复检查 → 事务 | Architect | 本计划接受即锁定 | 顺序错误会让匿名请求从 401 变 400；R3 401 断言判红 |
| D4 `postal_code` 只保持可选（非空 6 位数字由前端校验），后端不新增格式校验 | Architect | 本计划接受即锁定 | 后端加格式校验会拒绝历史含空格/带 `-` 的邮编，属另一 Issue |
| D5 历史全空地址不做数据清理／不改数据库约束 | Owner + ops | 接受即锁定；如需清理另立 ops 行（不静默改库） | 若本单夹带 DDL/数据改写 → 违反红线，review 直接 REJECT |
| D6 不 trim 回写持久化值，只在判定时 trim | Architect | 本计划接受即锁定 | trim 回写会改变既有存储语义（与前端口径不一致），需另议 |
| D7 前端（Checkout 便捷建档的 40002 提示）不在本单：`deliveryAddress` 仍取表单值，用户下单结果不变 | Architect | 本计划接受即锁定 | 若 Owner 要求前端提示，另立前端 Issue；本单不静默扩张 |
| D8 口径权威：本单以 `target_semantics`（Issue #2765：空/缺字段必须被拒）为准；历史「静默入库」行为仅作回退对照，不再保留 | Architect | 本计划接受即锁定 | 若把历史行为当基线保留，`CREATE_*`/`UPDATE_*` 断言将恒真 → review 判「测试固化缺陷」 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450（已核验：OPEN，标签 `type:batch`）

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2765 --summary-file tmp/pre-ready-2765-summary.md --changed-files tmp/pre-ready-2765-changed.txt --evidence-file docs/evidence/2765/evidence.json --report docs/evidence/2765/pre-ready-2765.json`
- 行级验证：`bash scripts/verify-2765.sh r1`、`r2`、`r3`、`r4`（逐行可单独重跑）。
- 全量 `go test ./...` 不在本单行级执行（#2651）：本单跑 `go build ./...` + 定向用例 + 编译冒烟，全量由 develop 波次看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧：无（本单不改生产数据、不改 schema、不连预生产库）。

## Out of Scope

- 数据库约束（`CHECK`/`NOT NULL` 收紧）与存量脏地址清理：DDL 与数据改写属红线范围，如需处理由 ops 单独立项（D5）。
- `postal_code` / `phone` 的**格式**校验（6 位邮编、11 位手机号）：本单只做必填（D4）；前端已做邮编 6 位提示，后端格式校验另立。
- 前端三端（`frontend-mobile` H5/weapp、`frontend-pc`）：不改 `AddressManager`/`Checkout`/`Register` 的必填提示与错误展示（D7）。
- `ListAddresses` / `SetDefaultAddress` / `DeleteAddress` 三个端点：无空值写入路径，不改。
- `repair_request.go` / `repair_service.go` 中读取 `UserAddress` 的下单逻辑：只读，不受影响，不改。
- `PUT /api/user/addresses/:id` 的**部分更新**语义（PATCH 风格）：当前契约是全字段覆盖（api.md「同新增地址」），改语义需另立 Issue 并做结构性契约推导。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2765.sh r1` | `docs/evidence/2765/R1-create-required.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`CREATE_EMPTY_BODY_STATUS=400`、`CREATE_EMPTY_BODY_CODE=40002`、`CREATE_EMPTY_BODY_MSG=参数不合法：收件人不能为空`、`CREATE_MISSING_FIELD_CASES=5`、`CREATE_WHITESPACE_REJECTED=1`、`CREATE_TYPE_ERROR_MSG=参数不合法：省份类型不正确`、`CREATE_NO_BODY_MSG=参数不合法，请检查后重试`、`CREATE_ROWS_AFTER_REJECT=0`、`CREATE_DISTRICT_OPTIONAL=1`、`CREATE_VALID_STATUS=201` | PASS（11 项 token 全为期望值） | 修前 `POST {}` 201 且新增 1 行（`CREATE_EMPTY_BODY_CODE=20000`、`CREATE_ROWS_AFTER_REJECT=1`）；`required` 放行空白串（`CREATE_WHITESPACE_REJECTED=0`）；`district` 被误设必填（`CREATE_DISTRICT_OPTIONAL=0`）→ FAIL | dev |
| R2 | `bash scripts/verify-2765.sh r2` | `docs/evidence/2765/R2-update-required.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`UPDATE_EMPTY_BODY_STATUS=400`、`UPDATE_EMPTY_BODY_CODE=40002`、`UPDATE_EMPTY_BODY_MSG=参数不合法：收件人不能为空`、`UPDATE_MISSING_FIELD_CASES=5`、`UPDATE_ROW_UNCHANGED=1`、`UPDATE_VALID_STATUS=200`、`UPDATE_VALID_PERSISTED=1` | PASS（8 项 token 全为期望值） | 修前 `PUT {}` 200 且清空既有行（`UPDATE_EMPTY_BODY_CODE=20000`、`UPDATE_ROW_UNCHANGED=0`）；校验后置导致覆盖空值（`UPDATE_ROW_UNCHANGED=0`）→ FAIL | dev |
| R3 | `bash scripts/verify-2765.sh r3` | `docs/evidence/2765/R3-regression.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`REGRESSION_PASSED=5`、`REGRESSION_FAILED=0`，并含 `--- PASS: TestUserAddress_Anonymous401` 与 `--- PASS: TestBindErrorMessages2604` 两行 | PASS（3 项 token 全为期望值 + 2 条 PASS 行） | 匿名守卫被挪到必填判定之后（401 变 400/40002）、或 2604 文案被自拼字符串替换（`REGRESSION_FAILED>0`）→ FAIL | dev |
| R4 | `bash scripts/verify-2765.sh r4` | `docs/evidence/2765/R4-build-docs.txt` | exit 0 且含 `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_DOC_REQUIRED_FIELDS=1`、`API_DOC_DISTRICT_OPTIONAL=1`、`API_DOC_40002=1` | PASS（6 项 token 全为期望值） | 编译失败（`BUILD_EXIT` 非 0）、gofmt 有差异（`GOFMT_DIFF>0`）、api.md 未写必填集合或把 `district` 写成必填（`API_DOC_*` 为 0）→ FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/user_address.go`
- `backend/handlers/user_address_required_2765_test.go`
- `backend/handlers/user_address_test.go`
- `backend/handlers/bind_error_2604_test.go`（**不修改**，仅 R3 回归引用其既有断言）
- `backend/handlers/self_query_tenant_scope_2621_test.go`（**不修改**，仅 R3 回归引用其既有断言）
- `docs/spec/api/api.md`
- `scripts/verify-2765.sh`
- `docs/evidence/2765/plan.md`
- `docs/evidence/2765/R1-create-required.txt`
- `docs/evidence/2765/R2-update-required.txt`
- `docs/evidence/2765/R3-regression.txt`
- `docs/evidence/2765/R4-build-docs.txt`
- `docs/evidence/2765/evidence.json`
- `docs/evidence/2765/pre-ready-2765.json`

### Workload

- Size: M
- Basis: 3 个 Go 文件（1 个 handler 改造 + 1 个新测试 + 1 个既有夹具增补）+ 1 个 core doc（api.md 两小节）+ 1 个证据执行器 + 4 个证据行；无 migration、无前端、无跨仓依赖
- Confidence: high（缺陷与顺序在仓库内可读，字段集合由 `regions.json`/`Register.jsx` 直接推导；唯一外部条件是本地 Postgres 测试库）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2765/R1-create-required.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2765/R2-update-required.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2765/R3-regression.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2765/R4-build-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*

