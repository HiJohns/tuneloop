## Accepted Plan — #2764 `POST /api/instruments/:id/media` 的 batch_type 枚举分支改为中文业务文案

### 0. 结论与范围

`backend/handlers/instrument_media.go:81-84` 的枚举校验是**绑定之后**的业务分支：

```go
if !validBatchTypes[req.BatchType] {
    c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "invalid batch_type: " + req.BatchType})
    return
}
```

`{"batch_type":"bogus"}` / `{}` 都把英文串（甚至空值）直出给用户；前端 `resolveErrorCore` 的 L2 只透传**含 CJK**
的文案，纯 ASCII 会被判「无具体原因」并降级为 `ERROR_CODE_MAP` 通用兜底，用户看不到可纠正的原因（#2639 口径）。

本单交付：

1. 该分支改为中文业务文案：空/空白值 → `批次类型不能为空`；非法枚举值 → `批次类型取值不正确`；
   **HTTP 400 与业务码 `40003` 保持不变**，分支顺序不变，**不再回显原始值**（`invalid batch_type: <v>` 消失）。
2. 新增 handler 用例（`backend/handlers/instrument_media_2764_test.go`）：空/空白/非法值/原始值不回显/无 ASCII+
   含 CJK、合法枚举不被误拒（前进到 40004 分支）、类型错误仍是绑定分支 `40002` 文案。
3. `docs/spec/api/api.md` §5.10.2 补该端点的错误码口径（`40002` 绑定失败 / `40003` 两条中文枚举文案）。
4. 证据执行器 `scripts/verify-2764.sh`（r1–r4）+ 4 份产物 + `evidence.json`。

**明确不做**：同一函数内其余英文 400 文案（`instrument id is required` / `at least one file is required` /
`at most 1 video per batch`）、已废弃的 ZIP 上传端点 `instrument_photo.go:66`、`instrument.go:969` 的
`invalid stock_status`（见 §Out of Scope，均为**存量**、不由本修复引入）。不改 `validBatchTypes` 集合、不改前端。

### 1. Input Truth & Tool Preflight

- **Source of truth（被测行为）**：`backend/handlers/instrument_media.go:58-164`（`CreateInstrumentMedia`）、
  `backend/main.go:471`（路由与权限组）、`docs/spec/api/api.md:39`（#2639 的 400 族文案规则）、
  `docs/spec/api/api.md:2513-2524`（§5.10.2 端点契约）。
- **上位契约（优先级高于 Issue 的示例文案）**：api.md §1.3 明确 —— 非绑定失败的 `400xx` 分支 message 必须是
  **中文业务原因**；禁止英文常量；需要点名某项时唯一出口是 `backend/bindmsg`（`FieldLabel`/`Message`）；
  **不得在 handler 内复制 bindmsg 模板**（`参数不合法：<称呼>…`）；HTTP 状态与业务 code 维持修前基线。
  → Issue 正文建议的 `参数不合法：批次类型取值不正确` 会构成「handler 内复制 bindmsg 模板」，本单按 §1.3 收口为
  纯中文业务文案（D1），语义与用户可读性目标不变。
- **差异核对（现状实测口径）**：`git grep -n "invalid batch_type" backend` 目前命中 2 处 —— 本单目标
  `instrument_media.go:82` 与废弃端点 `instrument_photo.go:66`（后者见 Out of Scope）；本单只改前者。
- **既有断言核对**：`git grep -n "invalid batch_type\|at least one file is required\|at most 1 video per batch" backend -- '*_test.go'`
  → **0 命中**，即本单**无既有断言需要翻转**；`bind_error_2604_test.go:154`（`instrumentmedia.Create` 的
  `{"files":"x"}` → `40002 参数不合法：文件列表类型不正确`）**保持**（绑定失败先于枚举分支）。
- **损坏输入拒绝规则**：`go test` 非 0 → 执行器 `GO_TEST_EXIT≠0` → `require_tokens` 缺 token → 产物 `RESULT: FAIL`
  （不假绿）；r1/r2 只跑不依赖数据库的分支（`CreateInstrumentMedia` 的 guard 分支在 `database.GetDB()` 之前返回），
  r3 才依赖本地 Postgres（`TUNELOOP_TEST_DB`）。
- **Tool Preflight（盲区登记）**：
  - 本单**不改** `bindmsg` 包，因此不新增绑定文案分支用例；绑定分支仍由既有 `bind_error_2604_test.go` 覆盖；
  - 行级命令一律带 `-run`；全量 `go test ./...` 不在本单（§Gate Scope，由看板 #2450 承担）；
  - 证据只输出 `TOKEN=VALUE` 与 `--- PASS:` 行，不打印裸 `go test`（避免 P20 误判本地全量）；
  - 枚举集合以 `validBatchTypes`（`instrument_media.go:32-41`，含 `repair`）为准；api.md §5.10.2 的枚举列表缺
    `repair` 属**存量文档漂移**，本单不改（Out of Scope），fixture 只用集合内确定值（`shipping`）。
- **核心文档一致性**：`docs/spec/api/api.md` 是核心文档。本单方向与 §1.3 的既有规则**一致**（不是冲突），
  且为 §5.10.2 补齐错误码口径，属 §8 Step 4 的正常计划（非 `[Core Update Required]`）。

### 2. 语义变更：被翻转的既有断言

| 位置 | 旧断言 / 旧夹具 | 新预期 | 理由 |
|---|---|---|---|
| （无） | — | — | `git grep` 确认**没有**任何测试断言 `invalid batch_type: `、`at least one file is required`、`at most 1 video per batch`（`backend/**/*_test.go` 0 命中），本单无需翻转既有断言 |
| `backend/handlers/bind_error_2604_test.go:154` | `instrumentmedia.Create` body `{"files":"x"}` → `40002`、`参数不合法：文件列表类型不正确` | **保持不动** | 绑定失败分支先于枚举分支（D2 顺序锁定），文案 owner 不变 |
| `backend/handlers/instruments_media_2276_test.go` | 只覆盖 `GET`/`DELETE` 媒体（显式租户隔离） | **保持不动** | 本单只改 `CreateInstrumentMedia` 的 40003 分支，读/删路径无改动 |

新增断言（非翻转）：`批次类型不能为空` / `批次类型取值不正确` 两条文案 + 「原始值不回显」+「业务码仍 40003」。

### 3. 实现要点（逐项，含验证方式）

#### 3.1 `backend/handlers/instrument_media.go` —— 40003 分支文案（保持码与顺序）

```go
// batchTypeMessage renders the 40003 message for a post-bind enum failure.
// #2764: the branch used to echo the raw value in English ("invalid batch_type: x"),
// which the clients downgrade to the generic fallback (#2639 / api.md §1.3).
// It stays a Chinese business reason and never re-states the submitted value.
func batchTypeMessage(value string) string {
	if strings.TrimSpace(value) == "" {
		return "批次类型不能为空"
	}
	return "批次类型取值不正确"
}
```

```go
	if !validBatchTypes[req.BatchType] {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": batchTypeMessage(req.BatchType)})
		return
	}
```

- 不改 `validBatchTypes`、不改 `code`（仍 `40003`）、不改 HTTP 状态（仍 `400`）、不调整分支顺序（D2/D3）。
- **验证**：R1 覆盖空/空白/非法值三类 + 原始值不回显；R2 覆盖合法值前进与绑定分支回归。

#### 3.2 新增测试 `backend/handlers/instrument_media_2764_test.go`

最小 harness（无需数据库）：`gin.New()` → `POST /instruments/:id/media` 挂 `CreateInstrumentMedia`，请求体经
`httptest`；`:id` 用固定 UUID 字符串。两条用例 + `t.Logf` token：

- `TestInstrumentMediaBatchType2764`（表驱动，R1）：`{"batch_type":"bogus"}`、`{}`、`{"batch_type":""}`、
  `{"batch_type":"   "}`、`{"batch_type":"BOGUS"}`；每个 case 断言 `400`/`40003`/期望文案，并断言
  `message` 不含 `bogus`（原始值不回显）、无 ASCII 字母、含 CJK。
- `TestInstrumentMediaBatchTypeBoundary2764`（R2）：`{"batch_type":"shipping"}`（无 files）→ `400`/`40004`
  （合法枚举**不被**误拒、分支顺序不变）；`{"batch_type":123}` → `400`/`40002`/`参数不合法：批次类型类型不正确`
  （绑定分支文案不回归）；并断言 `bogus` 场景码仍为 `40003`（未借文案收敛改码）。

#### 3.3 `docs/spec/api/api.md` §5.10.2（batch_type 枚举行之后）

补一行错误码口径：

```
**错误**: `40002`（请求体绑定失败，字段点名）/ `40003`（`批次类型不能为空` / `批次类型取值不正确`）
```

- **验证**：R4 断言 §5.10.2 段落文本含 `40003`、`批次类型不能为空`、`批次类型取值不正确`。

#### 3.4 `scripts/verify-2764.sh`（证据执行器）

- 用法 `bash scripts/verify-2764.sh <r1|r2|r3|r4>`；首行 provenance
  `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`；`FIX_REF` 默认
  `git log --grep="^fix(issue-2764)" -1`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`。
- r1：`cd backend && go test ./handlers -run '^TestInstrumentMediaBatchType2764$' -count=1 -v`（无 DB 依赖）；
- r2：`-run '^TestInstrumentMediaBatchTypeBoundary2764$'`（无 DB 依赖）；
- r3：`-run '^(TestInstrumentMedia_ExplicitScope_2276|TestBindErrorMessages2604)$'`，统计顶层 `^--- PASS: ` 行数=2、
  `^--- FAIL: ` 行数=0（依赖本地 Postgres 测试库）；
- r4：`cd backend && go build ./...` + `gofmt -l` 两个 Go 文件 + `go test ./handlers -run '^$' -count=1`（编译冒烟）+
  api.md §5.10.2 文本断言。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 枚举分支中文文案（空/空白/非法值 + 原始值不回显 + 无 ASCII/含 CJK） | `backend/handlers/instrument_media.go`、`backend/handlers/instrument_media_2764_test.go` | `bash scripts/verify-2764.sh r1` | `POST /api/instruments/:id/media`：`{"batch_type":"bogus"}`、`{}`、`""`、`"   "`、`"BOGUS"` | 后端（handler 直调，无数据库） | 全部 `400`+`40003`；空/空白 → `批次类型不能为空`；非空非法值 → `批次类型取值不正确`；`message` 不含提交值、无 ASCII 字母、含 CJK | R1 |
| R2 合法枚举不被误拒 + 绑定分支文案回归 + 业务码未变 | `backend/handlers/instrument_media.go`、`backend/handlers/instrument_media_2764_test.go` | `bash scripts/verify-2764.sh r2` | `{"batch_type":"shipping"}`（无 files）、`{"batch_type":123}` | 后端（handler 直调，无数据库） | `shipping` → `400`+`40004`（前进到 files 分支）；`123` → `400`+`40002`+`参数不合法：批次类型类型不正确`；`bogus` 仍 `40003`（未改码） | R2 |
| R3 既有媒体/绑定套件回归（本单零翻转，断言逐字不变） | `backend/handlers/instruments_media_2276_test.go`、`backend/handlers/bind_error_2604_test.go` | `bash scripts/verify-2764.sh r3` | 2 个既有套件（媒体显式租户隔离、绑定文案 2604） | 后端（handler 集成，Postgres 测试库） | 顶层 `--- PASS` 恰 2 条、`--- FAIL` 0 条；`2604` 的 `参数不合法：文件列表类型不正确` 逐字不变 | R3 |
| R4 编译 / gofmt / 编译冒烟 / api.md §5.10.2 错误码口径 | `backend/handlers/instrument_media.go`、`backend/handlers/instrument_media_2764_test.go`、`docs/spec/api/api.md` | `bash scripts/verify-2764.sh r4` | 修后干净工作树（1 个 handler + 1 个新测试 + 文档） | 后端 + 文档 | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`；§5.10.2 段落含 `40003`、`批次类型不能为空`、`批次类型取值不正确` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 固定 `:id` = `11111111-1111-1111-1111-111111111111`；请求体 5 例：`{"batch_type":"bogus"}`、`{}`、`{"batch_type":""}`、`{"batch_type":"   "}`、`{"batch_type":"BOGUS"}` | `handlers.CreateInstrumentMedia`（`main.go:471` 注册的 `POST /api/instruments/:id/media`，权限 `instrument:media_upload`） | `docs/evidence/2764/R1-enum-message.txt` | 首行 provenance 合法且 `dirty=false`；`GO_TEST_EXIT=0`、`ENUM_INVALID_STATUS=400`、`ENUM_INVALID_CODE=40003`、`ENUM_INVALID_MSG=批次类型取值不正确`、`ENUM_EMPTY_MSG=批次类型不能为空`、`ENUM_BLANK_MSG=批次类型不能为空`、`ENUM_RAW_VALUE_ECHOED=0`、`ENUM_MSG_ASCII=0`、`ENUM_MSG_CJK=1` | 修前形态：`invalid batch_type: bogus` / `invalid batch_type: `（英文、回显原始值）→ `ENUM_INVALID_MSG` 不符、`ENUM_RAW_VALUE_ECHOED=1`、`ENUM_MSG_ASCII=1`、`ENUM_MSG_CJK=0` → FAIL |
| R2 | 同上 `:id`；请求体：`{"batch_type":"shipping"}`（无 `files`）、`{"batch_type":123}` | 同一 handler 入口 | `docs/evidence/2764/R2-boundary.txt` | provenance 合法；`VALID_ENUM_STATUS=400`、`VALID_ENUM_CODE=40004`、`VALID_ENUM_NOT_REJECTED=1`、`TYPE_ERROR_CODE=40002`、`TYPE_ERROR_MSG=参数不合法：批次类型类型不正确`、`ENUM_CODE_UNCHANGED=1`、`GO_TEST_EXIT=0` | 把枚举校验前置到绑定之前（`123` 变 `40003`）、或把合法值 `shipping` 也判非法（`VALID_ENUM_CODE=40003`）、或借文案收敛把码改成 `40002`（`ENUM_CODE_UNCHANGED=0`）→ FAIL |
| R3 | 既有夹具（`testfixtures` Postgres 测试库）：媒体读/删显式租户隔离 + 2604 绑定文案 35 例 | 2 个既有测试套件经 `handlers` 包入口 | `docs/evidence/2764/R3-regression.txt` | provenance 合法；`GO_TEST_EXIT=0`、`REGRESSION_PASSED=2`、`REGRESSION_FAILED=0`；产物含 `--- PASS: TestInstrumentMedia_ExplicitScope_2276` 与 `--- PASS: TestBindErrorMessages2604` | 绑定分支被改写成业务文案（`40002` 文案漂移）或媒体读/删被波及（`REGRESSION_FAILED>0`）→ FAIL |
| R4 | 修后干净工作树（`instrument_media.go`、`instrument_media_2764_test.go`、api.md） | `go build ./...` + `gofmt -l` + `go test ./handlers -run '^$'` + api.md §5.10.2 文本断言 | `docs/evidence/2764/R4-build-docs.txt` | provenance 合法；`BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_DOC_ERROR_CODE=1`、`API_DOC_EMPTY_MSG=1`、`API_DOC_INVALID_MSG=1` | 编译失败（`BUILD_EXIT≠0`）、gofmt 有差异（`GOFMT_DIFF>0`）、api.md 未写 `40003` 或两条文案（`API_DOC_*` 为 0）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：4 份产物首行 `# build=1.0.<7 位短码> # commit=<40 位 sha> # dirty=false`，`commit` 必须等于本单
  `fix(issue-2764)` 提交，并与 `docs/evidence/2764/evidence.json` 的 `build/commit/dirty` 逐字一致（P12/P14）。
- **row count**：R1 的 `ENUM_*`/`GO_TEST_EXIT` token 行 9 条；R2 7 条；R3 3 条；R4 6 条。
- **ID set / 值集合**：R1 的 5 个 fixture 必须覆盖「空」「纯空白」「非空非法」三类，且 `ENUM_INVALID_MSG` /
  `ENUM_EMPTY_MSG` / `ENUM_BLANK_MSG` 三条文案**互不相同地**对上各自类别（负例：三类共用一条文案 → `ENUM_EMPTY_MSG`
  与 `ENUM_INVALID_MSG` 至少一条不成立 → FAIL）。
- **language**：message 全部为中文业务文案，**无 ASCII 字母、无 `_`**（JSON 字段名不得出现在用户文案里，api.md §1.3），
  且**不含提交的原始值**。
- **derived values**：`ENUM_RAW_VALUE_ECHOED` 由「message 中是否包含请求体的 `batch_type` 原文」推导；
  `ENUM_CODE_UNCHANGED` 由实际响应 code 与修前基线（`40003`）比较推导，均不得写死。
- **provenance**：见 headers；`dirty` 以 `git status --porcelain --untracked-files=no -- . ':(exclude)docs/evidence/2764'` 推导。
- **negative**：见 G0 各行 negative 列，均以 token 固定，不写在散文里。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 非法枚举回传 `invalid batch_type: bogus` | `{"batch_type":"bogus"}` | 40003 分支直接拼接英文常量与原始值 | `CreateInstrumentMedia` 无任何 400xx 用例（#2276 只覆盖读/删） | 同函数其余英文 400 文案（Out of Scope） | `backend/handlers/instrument_media.go:81-84` | 修前 `ENUM_MSG_ASCII=1`/`ENUM_RAW_VALUE_ECHOED=1`；修后 `ENUM_INVALID_MSG=批次类型取值不正确` | 分支文案集中为 `batchTypeMessage` 单点 + 常驻用例 |
| 空 body 回传 `invalid batch_type: `（空值英文串） | `{}` 或 `""` | 同一分支未区分空值与非法值 | 同上 | 同左 | 同左 | 修前 `ENUM_EMPTY_MSG` 不符；修后 `批次类型不能为空` | 空/非法分流，两类各有 token |
| 前端把英文文案降级成通用兜底 | `resolveErrorCore` L2 只透传 CJK | 文案无 CJK | 前端无该端点用例 | #2639 全量 400 族 | handler 文案 | 修后 `ENUM_MSG_CJK=1` | api.md §1.3 规则 + R1 CJK 断言 |
| 原始值回显（潜在注入/信息泄漏） | 任意非法字符串 | message 拼 `+ req.BatchType` | 无回显断言 | — | 同左 | 修后 `ENUM_RAW_VALUE_ECHOED=0` | 断言「message 不含提交值」 |
| 合法枚举被误拒 | `batch_type=shipping` 且未传 files | 若把判定改成 `oneof` 绑定标签而漏 `repair` 等集合项 | 无合法值前进断言 | `validBatchTypes`（含 `repair`） | 不改集合（D3） | 修后 `VALID_ENUM_CODE=40004` | 合法值前进断言 + 集合零改动 |
| 绑定失败文案被顺手改写 | `{"batch_type":123}` | 想「统一」文案时把绑定分支也改 | 2604 已覆盖但本单易踩 | `bind_error_2604_test.go:154` | 不改绑定分支 | 修后 `TYPE_ERROR_MSG=参数不合法：批次类型类型不正确`、R3 PASS | Out of Scope + R3 回归 |
| 借文案收敛改业务码 | 想把 40003 并入 40002 | #2639 明确「码维持修前基线」 | 无用例断言码不变 | 同函数其他 40004/40005 | 只改 message | 修后 `ENUM_CODE_UNCHANGED=1` | 计划锁定 D2 + 用例断言码 |
| 已废弃 ZIP 端点仍回英文 | `POST /api/instruments/:id/photos/upload` | 同源缺陷（`instrument_photo.go:66`） | 无该端点 400 用例 | `instrument_photo.go`（Deprecated） | Out of Scope（登记） | 不适用（本单不改，存量） | Out of Scope 明示，避免审计误判为本单范围 |
| 枚举集合文档漂移（缺 `repair`） | 读 api.md §5.10.2 | 文档与 `validBatchTypes` 不同步 | 无文档一致性用例 | `docs/spec/api/api.md:2524` | Out of Scope（本单只补错误码行） | 不适用（D5） | 若要求收敛，另立文档单，不夹带 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|---|---|---|---|
| D1 文案形态：纯中文业务文案 `批次类型不能为空` / `批次类型取值不正确`，**不加** `参数不合法：` 前缀 | Architect | 本计划接受即锁定（依据 api.md §1.3「不得在 handler 内复制 bindmsg 模板」+ 既有先例 `warning.go:161`「预警状态取值不正确」） | 若改回 `参数不合法：<称呼>…` 形态，需把模板下沉进 `bindmsg`（新增导出函数）——那是另一单的范围；直接在本单拼前缀 → §1.3 违规，review REJECT |
| D2 HTTP 状态保持 `400`、业务码保持 `40003`，分支顺序不变 | Architect | 本计划接受即锁定（api.md §1.3「码维持修前基线」） | 若改码到 `40002`，会与前端的 `40003` 语义/文案映射错位，且违反 §1.3 → 不接受 |
| D3 `validBatchTypes` 集合零改动（含 `repair`） | Architect | 本计划接受即锁定 | 改成 `binding:"oneof=..."` 会让 `repair` 等集合项漏判，并把码变 `40002` → 违反 D2 |
| D4 空值与非法值文案分流（`不能为空` vs `取值不正确`） | Architect | 本计划接受即锁定 | 若共用一条文案，R1 的 `ENUM_EMPTY_MSG`/`ENUM_INVALID_MSG` 区分断言失效 → 回 Architect |
| D5 api.md 只补 §5.10.2 的错误码行，不修 §5.10.2 的枚举列表（缺 `repair`） | Architect | 本计划接受即锁定 | 若要求同步枚举列表，属文档一致性单独立项（避免把文档修订夹带进 bug 修复） |
| D6 同函数其余英文 400 文案与废弃端点 `instrument_photo.go:66` **不在本单** | Architect + Owner | 本计划接受即锁定（存量，非本修复引入；`instrument_photo.go` 文件头已标 `Deprecated` 待 v2 移除） | 若 Owner 要求一次收口，另立 sweep 单一并处理（本单不静默扩张） |
| D7 口径权威：本单以 `target_semantics`（Issue #2764：枚举失败必须中文且不回显原值）为准；历史英文文案仅作回退对照 | Architect | 本计划接受即锁定 | 若把英文文案当基线保留，R1 断言恒真 → review 判「测试固化缺陷」 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450（已核验：OPEN，标签 `type:batch`）

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2764 --summary-file tmp/pre-ready-2764-summary.md --changed-files tmp/pre-ready-2764-changed.txt --evidence-file docs/evidence/2764/evidence.json --report docs/evidence/2764/pre-ready-2764.json`
- 行级验证：`bash scripts/verify-2764.sh r1`、`r2`、`r3`、`r4`（逐行可单独重跑）。
- 全量 `go test ./...` 不在本单行级执行（#2651）：本单跑 `go build ./...` + 定向用例 + 编译冒烟，全量由 develop 波次看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧：无（本单不改数据、不改 schema、不连预生产库）。

## Out of Scope

- `CreateInstrumentMedia` 内其余英文 400 文案：`instrument id is required`（`instrument_media.go:61`，路由保证不可达）、
  `at least one file is required`（:87）、`at most 1 video per batch`（:124）——存量文案，属 400 族 sweep，
  由 Owner 另立（本单不夹带，D6）。
- 已废弃端点 `POST /api/instruments/:id/photos/upload`（`backend/handlers/instrument_photo.go:66`
  `invalid batch_type. Valid: outbound, return, maintenance`）：文件头已标 `Deprecated` 待 v2 移除，且枚举集合
  与 media 端点不同，不并入本单（D6）。
- `backend/handlers/instrument.go:969`（`invalid stock_status. Valid values: …`）与 #2606 的 Go 原文分支：不同端点，独立单。
- `validBatchTypes` 集合调整（新增/删除枚举）与 api.md §5.10.2 枚举列表补 `repair`：属契约变更，需独立 Issue 做结构性契约推导（D5）。
- 前端（PC/H5/weapp）：不改错误提示与 `ERROR_CODE_MAP`；本单只保证后端回 CJK 文案。
- `bindmsg` 包与绑定失败分支：本单零改动（D1/D2）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2764.sh r1` | `docs/evidence/2764/R1-enum-message.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`ENUM_INVALID_STATUS=400`、`ENUM_INVALID_CODE=40003`、`ENUM_INVALID_MSG=批次类型取值不正确`、`ENUM_EMPTY_MSG=批次类型不能为空`、`ENUM_BLANK_MSG=批次类型不能为空`、`ENUM_RAW_VALUE_ECHOED=0`、`ENUM_MSG_ASCII=0`、`ENUM_MSG_CJK=1` | PASS（9 项 token 全为期望值） | 修前英文文案且回显原值（`ENUM_INVALID_MSG` 不符、`ENUM_RAW_VALUE_ECHOED=1`、`ENUM_MSG_ASCII=1`、`ENUM_MSG_CJK=0`）；三类 fixture 共用一条文案（`ENUM_EMPTY_MSG` 或 `ENUM_BLANK_MSG` 不成立）→ FAIL | dev |
| R2 | `bash scripts/verify-2764.sh r2` | `docs/evidence/2764/R2-boundary.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`VALID_ENUM_STATUS=400`、`VALID_ENUM_CODE=40004`、`VALID_ENUM_NOT_REJECTED=1`、`TYPE_ERROR_CODE=40002`、`TYPE_ERROR_MSG=参数不合法：批次类型类型不正确`、`ENUM_CODE_UNCHANGED=1` | PASS（7 项 token 全为期望值） | 枚举校验前置到绑定之前（`TYPE_ERROR_CODE=40003`）、合法值 `shipping` 被误拒（`VALID_ENUM_CODE=40003`）、借文案收敛改码（`ENUM_CODE_UNCHANGED=0`）→ FAIL | dev |
| R3 | `bash scripts/verify-2764.sh r3` | `docs/evidence/2764/R3-regression.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`REGRESSION_PASSED=2`、`REGRESSION_FAILED=0`，并含 `--- PASS: TestInstrumentMedia_ExplicitScope_2276` 与 `--- PASS: TestBindErrorMessages2604` 两行 | PASS（3 项 token 全为期望值 + 2 条 PASS 行） | 绑定分支文案被改写、或媒体读/删路径被波及（`REGRESSION_FAILED>0`）→ FAIL | dev |
| R4 | `bash scripts/verify-2764.sh r4` | `docs/evidence/2764/R4-build-docs.txt` | exit 0 且含 `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_DOC_ERROR_CODE=1`、`API_DOC_EMPTY_MSG=1`、`API_DOC_INVALID_MSG=1` | PASS（6 项 token 全为期望值） | 编译失败（`BUILD_EXIT` 非 0）、gofmt 有差异（`GOFMT_DIFF>0`）、api.md §5.10.2 未写 `40003` 或两条文案（`API_DOC_*` 为 0）→ FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/instrument_media.go`
- `backend/handlers/instrument_media_2764_test.go`
- `backend/handlers/bind_error_2604_test.go`（**不修改**，仅 R3 回归引用其既有断言）
- `backend/handlers/instruments_media_2276_test.go`（**不修改**，仅 R3 回归引用其既有断言）
- `docs/spec/api/api.md`
- `scripts/verify-2764.sh`
- `docs/evidence/2764/plan.md`
- `docs/evidence/2764/R1-enum-message.txt`
- `docs/evidence/2764/R2-boundary.txt`
- `docs/evidence/2764/R3-regression.txt`
- `docs/evidence/2764/R4-build-docs.txt`
- `docs/evidence/2764/evidence.json`
- `docs/evidence/2764/pre-ready-2764.json`

### Workload

- Size: M
- Basis: 1 个 handler（1 个 helper + 1 行分支改动）+ 1 个新测试文件 + 1 个 core doc 小节 + 1 个证据执行器 + 4 个证据行；无 migration、无前端、无跨仓依赖
- Confidence: high（分支与文案在仓库内可读，枚举集合来自 `validBatchTypes`；r1/r2 不依赖数据库，唯一外部条件是 r3 的本地 Postgres 测试库）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2764/R1-enum-message.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2764/R2-boundary.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2764/R3-regression.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2764/R4-build-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*

