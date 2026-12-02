## Accepted Plan — #2866 类级闸补盲：`"message": <expr>.Error()` 形态纳入扫描（Rev.1）

### 0. 结论与范围

**缺陷链（已逐行只读核对，`develop` @ `1416c6e8c`）**

1. `scripts/scan-ascii-messages.sh` 的 `PATTERN='"message": *"[^"]*"'` **只匹配字符串字面量**：`collect()` 用 `sed -E 's/.*"message": *"([^"]*)".*/\1/'` 反解文案，命中后再用 `has_cjk` 判定纯 ASCII。
2. 因此 `"message": err.Error()` 这类**表达式形态**既不进 `CURRENT_TOTAL`、也不进基线比对 → `--check` 输出 `NEW_ASCII=0`、退出 0 = 完全盲区（#2771 R4 的 `NEW_ASCII=0` 正是如此得来的）。
3. 盲区里的现存形态（本机统计，排除 `*_test.go`，扫描根 `backend/handlers` + `backend/middleware`）：`"message": <expr>` 且 expr 含 `.Error()` 或 `string(` 共 **49 处 / 25 个唯一 `(file, expr)` / 23 个文件**；其中 `err.Error()` 45 处（与 #2771 审计口径一致），另有 `verr.Error()` 2、`result.Error.Error()` 1、`string(body)` 1。
4. 结论：只冻结字面量等于给表达式形态留后门——新增一处 `"message": err.Error()` 不会被任何闸判红，DB/驱动英文原文仍可回给用户（#2497/#2560/#2592 的历史缺陷形态）。

**本单做三件事（同一机制）**

- **补盲**：扫描器增加「表达式形态」第二次采集，口径 = `"message": <非字面量>` 且表达式含 `.Error()` 或 `string(`（**只覆盖可静态判定的“上游文本直出”形态**，不是全部 201 个非字面量）。
- **冻结 + 增量禁止**：新增 `docs/ops/ascii-message-expr-baseline.txt`（`file<TAB>expr<TAB>count`，25 行），`--check` 对**计数增加或新键**判红（`NEW_EXPR>0` → exit 1），删除/减少放行（清理可逐步进行）。
- **可选清理落盘**：49 处存量按 `docs/ops/ascii-message-expr-baseline.txt` 头注释登记为清理债（批次归属见 §Out of Scope），本单不改业务代码。

**明确不做**：不改任何 `backend/**` 业务代码或断言；不改既有字面量口径与 `docs/ops/ascii-message-baseline.txt`；不把 201 个非字面量全部判红（`"message": msg` 等变量形态无法静态判定 CJK，会误伤正确实现）；不并入 #2778 的分批实现。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对，只读） |
|----|----------------------|
| 扫描器现状 | `scripts/scan-ascii-messages.sh`：`TARGETS=("backend/handlers" "backend/middleware")`、`PATTERN='"message": *"[^"]*"'`、基线 `docs/ops/ascii-message-baseline.txt`（键 = `file<TAB>message`，`--check` 只比键集合） |
| 现有出口 | `--check`（`NEW=new` → exit 1）、`--report`、`--update-baseline`、`--self-test`；基线缺失/无数据行 → exit 2（不静默当 0） |
| 盲区形态统计 | `"message": <expr>` 且 expr 含 `.Error()` 或 `string(` → **49 处 / 25 键 / 23 文件**（明细见 §3.2 基线内容）；`"message": <其它非字面量>` 另有 152 处（`bindmsg.Message(err)` 79、`msg` 23、`message` 7、`reason` 4、`fmt.Sprintf(...)` 等），**不进本闸** |
| 消费方 | `scripts/verify-2771.sh`（R4：以 `ASCII_SCAN_ROOT` + `ASCII_BASELINE` 覆盖生成两份基线再 `--check` / `--self-test`）。本单必须保证其既有断言（`NEW_ASCII=`、exit 码、self-test 夹具）语义不变 |
| 测试库 | 不需要（纯静态扫描 + `bash -n`），无重命令 |
| 抽取/扫描工具前置 | 新增采集与既有 `collect()` 同源（同一个 `grep -oE --with-filename --line-number` + `has_cjk` 思路）；只解析单行 `"message":` 形态；多行 `gin.H{` 换行写法（`"message":` 与值不同行）**不覆盖**（登记为盲区，见 Decision Lock D5） |
| 损坏输入拒绝 | 表达式基线缺失/无数据行 → exit 2（沿用既有口径，不静默 0）；基线行格式非法（非 3 列 / count 非数字）→ exit 2 |
| 盲区登记 | ① 跨行 `"message":` 值；② `"message": msg` 等变量形态（无法静态判定是否 CJK）；③ `backend/service/**`、`backend/services/**`（不在 `TARGETS`，与既有闸同范围） |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧口径 | 新口径 | 理由 |
|------|--------|--------|------|
| `scripts/scan-ascii-messages.sh --check` 退出语义 | 仅 `NEW>0` → exit 1 | `NEW>0` **或** `NEW_EXPR>0` → exit 1 | 表达式形态（上游文本直出）与纯 ASCII 字面量同属“用户可见英文原文”，同一闸必须覆盖两侧 |
| `--report` / `--check` 输出 | `CURRENT_TOTAL/CURRENT_ROWS/BASELINE_ROWS/NEW/REMOVED/NEW_ASCII` | 以上全部**保持原样**，**追加** `EXPR_TOTAL/EXPR_KEYS/EXPR_BASELINE_ROWS/NEW_EXPR` | 既有消费方（`verify-2771.sh`）按 `NEW_ASCII=` 等 token 断言，禁止破坏 |
| `--self-test` | 字面量脏/净两夹具 | 保持两条，**追加** 表达式脏（`"message": err.Error()`）与表达式净（`"message": bindmsg.Message(err)`）两夹具 | 新形态必须有“脏必红、净不误报”的自检证据 |
| `--update-baseline` | 只写字面量基线 | 同时写表达式基线（路径可被 `ASCII_EXPR_BASELINE` 覆盖；`ASCII_BASELINE` 被覆盖时默认写到其同级目录，避免污染仓库） | `verify-2771.sh` 用临时基线路径，必须仍然隔离 |
| `docs/spec/api/api.md` §1.3 类级闸说明 | 只写「拒绝新增纯 ASCII 文案由 `scan-ascii-messages.sh` + 字面量基线保证」 | 补明「`"message": <expr>.Error()` / `string(...)` 表达式形态同样纳入（表达式基线），存量 49 处冻结、清理另计」 | 文档声明的闸覆盖面必须与实现一致，否则再次“文档说无例外、实现有例外” |

**合计翻转：1 处**（`--check` 退出语义扩面）；其余输出与夹具**保持**。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §1.3（错误文案类级闸段） | 只声明字面量基线 `docs/ops/ascii-message-baseline.txt` 保证「拒绝接入新的纯 ASCII 文案」 | 追加一句：类级闸同时覆盖 `"message": <expr>.Error()` / `"message": string(...)` 表达式形态，冻结于 `docs/ops/ascii-message-expr-baseline.txt`（增量禁止：键新增或同键计数增加即判红），存量清理另计 | `docs/spec/api/api.md` 是核心文档；闸门覆盖范围变更必须同步（否则 §1.3 的“保证”仍是半句） |

## 3. 实现要点（逐项，含验证方式）

### 3.1 扫描器补盲（`scripts/scan-ascii-messages.sh`）

- 新增常量：`EXPR_PATTERN='"message"[[:space:]]*:[[:space:]]*[^"[:space:]][^,}]*'`，并只用 `EXPR_RISK='\.Error\(\)|string\('` 过滤（命中即风险形态）。
- 新增 `collect_expr <dir...>`：与 `collect()` 同法取 `file:line`，从命中行截取 expr 文本、`tr -s '[:space:]'` 归一化，输出 `file<TAB>expr<TAB>count`（同一 `(file,expr)` 合并计数）。
- 新增基线：`EXPR_BASELINE` 解析顺序 `ASCII_EXPR_BASELINE` → （`ASCII_BASELINE` 非空时）`$(dirname "$ASCII_BASELINE")/ascii-message-expr-baseline.txt` → `docs/ops/ascii-message-expr-baseline.txt`。
- `--check`：先跑既有字面量比对（原样），再比对表达式——对当前每个 `(file,expr)`：基线缺键 → `NEW_EXPR++`；`count > baseline_count` → `NEW_EXPR++`；`count <= baseline` 放行。任一 `NEW>0` 或 `NEW_EXPR>0` → exit 1（并逐条打印 `NEW_EXPR: <file>|<expr>`）。
- `--report`：追加 `EXPR_TOTAL`、`EXPR_KEYS`、`EXPR_BASELINE_ROWS`、`NEW_EXPR`（仍 exit 0）。
- `--update-baseline`：先写字面量基线（不变），再原子写表达式基线（头注释 + 按 `file<TAB>expr<TAB>count` 排序）。
- `--self-test`：既有两夹具不变；追加 `dirty_expr/sample.go`（`gin.H{"code": 50000, "message": err.Error()}`）必须命中、`clean_expr/sample.go`（`gin.H{"code": 40002, "message": bindmsg.Message(err)}`）必须 0 命中，输出 `SELF_TEST_EXPR_DETECTED`、`SELF_TEST_EXPR_CLEAN`。
- **验证**：R1（篡改判红）、R2（self-test）、R5（字面量路径不回归）。

### 3.2 基线文件 `docs/ops/ascii-message-expr-baseline.txt`

- 头注释：口径（`.Error()` / `string(` 表达式形态）、增量冻结语义（键新增或计数增加判红）、存量清理归属（另立批次）。
- 数据行 = 25 行（本单 §1 统计）：`discount.go err.Error() 4`、`gift_policies.go err.Error() 7`、`instrument_promo_override.go err.Error() 3`、`membership_benefits.go err.Error() 3`、`membership_level.go err.Error() 4`、`webhook_config.go err.Error() 4`、`order.go verr.Error() 1` 等（其余 `err.Error() 1/2` 若干，共 49 计数）。
- **验证**：R3（`--report` 与基线逐字一致：`EXPR_TOTAL=49`、`EXPR_KEYS=25`、`EXPR_BASELINE_ROWS=25`、`NEW_EXPR=0`）。

### 3.3 证据执行器 `scripts/verify-2866.sh`

模式 `r1`–`r5`，产物落 `docs/evidence/2866/`，末行 `RESULT: PASS|FAIL`：
- `r1`：在 `tmp/` 造两份临时扫描根（clean 副本 vs 注入一处 `"message": err.Error()` 的副本），分别 `--check`，断言 `CLEAN_EXIT=0`、`INJECTED_EXIT=1`、`INJECTED_NEW_EXPR=1`。
- `r2`：`--self-test` 的四个夹具 token。
- `r3`：仓库 `--report` 的冻结一致性 token。
- `r4`：文档 token（api.md 含表达式形态说明）+ `bash -n scripts/scan-ascii-messages.sh` + `bash -n scripts/verify-2866.sh`。
- `r5`：字面量路径不回归——注入一处纯 ASCII 字面量（`"message": "legacy english copy"`）的临时根必须 `NEW_ASCII=1` 且 exit 1；未注入副本 exit 0。

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 表达式形态新增即判红 | `scripts/scan-ascii-messages.sh`、`scripts/verify-2866.sh` | `bash scripts/verify-2866.sh r1` | 临时扫描根：基线副本 vs 注入 `"message": err.Error()` | 仓库（bash） | `CLEAN_EXIT=0`、`INJECTED_EXIT=1`、`INJECTED_NEW_EXPR=1`、`INJECTED_NEW_ASCII=0` | R1 |
| R2 自检夹具（脏必红、净不误报） | `scripts/scan-ascii-messages.sh`、`scripts/verify-2866.sh` | `bash scripts/verify-2866.sh r2` | 合成夹具：字面量脏/净 + 表达式脏/净 | 仓库（bash） | `SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`SELF_TEST_EXPR_DETECTED=1`、`SELF_TEST_EXPR_CLEAN=0` | R2 |
| R3 冻结基线与现状一致 | `docs/ops/ascii-message-expr-baseline.txt`、`scripts/verify-2866.sh` | `bash scripts/verify-2866.sh r3` | 修后工作树 + 已提交基线 | 仓库（bash） | `EXPR_TOTAL=49`、`EXPR_KEYS=25`、`EXPR_BASELINE_ROWS=25`、`NEW_EXPR=0`、`NEW_ASCII=0` | R3 |
| R4 文档口径与脚本语法 | `docs/spec/api/api.md`、`scripts/scan-ascii-messages.sh`、`scripts/verify-2866.sh` | `bash scripts/verify-2866.sh r4` | 修后文档与脚本 | 文档（`evidence_type: static`）+ 仓库（bash） | `DOC_EXPR_COVERED=1`、`DOC_BASELINE_NAMED=1`、`BASH_N_EXIT=0` | R4 |
| R5 既有字面量路径不回归 | `scripts/scan-ascii-messages.sh`、`scripts/verify-2866.sh` | `bash scripts/verify-2866.sh r5` | 临时扫描根：注入纯 ASCII 字面量 vs 未注入 | 仓库（bash） | `LITERAL_CLEAN_EXIT=0`、`LITERAL_INJECTED_EXIT=1`、`LITERAL_NEW_ASCII=1` | R5 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 临时根 A = `backend/handlers` + `backend/middleware` 副本（未改）；临时根 B = A + `credit_gate.go` 追加一行 `func _probe2866() { _ = gin.H{"code": 50000, "message": err.Error()} }`；两次都用**已提交基线**（`ASCII_BASELINE`/`ASCII_EXPR_BASELINE` 指向仓库基线） | `bash scripts/verify-2866.sh r1`（`scan-ascii-messages.sh --check`） | `docs/evidence/2866/R1-expr-gate.txt` | `CLEAN_EXIT=0`、`INJECTED_EXIT=1`、`INJECTED_NEW_EXPR=1`、`INJECTED_NEW_ASCII=0`；`INJECTED_NEW_EXPR: backend/handlers/credit_gate.go|err.Error()` 逐字出现 | 注入后仍 exit 0（`INJECTED_EXIT` 非 1 或 `INJECTED_NEW_EXPR` 为 0）= 补盲无效 → FAIL |
| R2 | 合成夹具四份：`dirty/sample.go`（`"message": "legacy english copy"`）、`clean/sample.go`（`"message": "中文业务文案"`）、`dirty_expr/sample.go`（`"message": err.Error()`）、`clean_expr/sample.go`（`"message": bindmsg.Message(err)`） | `bash scripts/verify-2866.sh r2`（`--self-test`） | `docs/evidence/2866/R2-selftest.txt` | `SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`SELF_TEST_EXPR_DETECTED=1`、`SELF_TEST_EXPR_CLEAN=0`、自检 exit 0 | `clean_expr` 被误判（`SELF_TEST_EXPR_CLEAN` 非 0）→ 闸会误伤合法出口；`dirty_expr` 未检出 → FAIL |
| R3 | 修后 HEAD 的真实扫描（`backend/handlers` + `backend/middleware`，排除 `*_test.go`）+ 已提交 `docs/ops/ascii-message-expr-baseline.txt` | `bash scripts/verify-2866.sh r3`（`--report` + `--check`） | `docs/evidence/2866/R3-baseline-consistency.txt` | `EXPR_TOTAL=49`、`EXPR_KEYS=25`、`EXPR_BASELINE_ROWS=25`、`NEW_EXPR=0`、`NEW_ASCII=0`、`CHECK_EXIT=0` | 基线行数与现状不符（`EXPR_BASELINE_ROWS` 非 25）、`CHECK_EXIT` 非 0、`NEW_EXPR` 非 0 → FAIL |
| R4 | 修后 `docs/spec/api/api.md` §1.3 + 两个脚本 | `bash scripts/verify-2866.sh r4`（文档 token + `bash -n`，`evidence_type: static`） | `docs/evidence/2866/R4-docs-and-syntax.txt` | `DOC_EXPR_COVERED=1`（api.md 出现 `expr` 形态说明）、`DOC_BASELINE_NAMED=1`（出现 `docs/ops/ascii-message-expr-baseline.txt`）、`BASH_N_EXIT=0` | api.md 未提表达式形态（`DOC_EXPR_COVERED` 为 0）；脚本语法错误 → FAIL |
| R5 | 临时根 C = 副本（未改）；临时根 D = 副本 + `"message": "legacy english copy"` | `bash scripts/verify-2866.sh r5`（`--check`，仅字面量路径） | `docs/evidence/2866/R5-literal-regression.txt` | `LITERAL_CLEAN_EXIT=0`、`LITERAL_INJECTED_EXIT=1`、`LITERAL_NEW_ASCII=1` | 注入纯 ASCII 字面量后仍 exit 0（既有闸被改坏）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：5 份 artifact 首行 `# build=1.0.<短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2866)` 提交；`docs/evidence/2866/evidence.json` 与之逐字一致（P14）。
- **title/section order**：每份 artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；`R1/R5` 段序固定 `CLEAN_*` → `INJECTED_*`。
- **row count**：`R1` 的 `INJECTED_NEW_EXPR:` 明细行 = 1；`R2` 的自检 token 行 = 4。
- **ID set**：`R1` 明细行的文件路径必须逐字等于夹具注入文件；`R3` 的 `EXPR_BASELINE_ROWS` 必须等于基线数据行数。
- **language**：token 名全大写英文；断言值只允许 `0/1/<整数>/固定键`。
- **derived values**：`INJECTED_NEW_EXPR` 由 `--check` 的比对输出得出，不得由断言文本推断。
- **negative**：见 G0 各行 negative 列，均以 token/退出码固定。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 新增 `"message": err.Error()` 不被任何闸判红 | 新写 500 分支直出上游错误 | 扫描器只匹配字符串字面量 | `--check` 只断言 `NEW_ASCII=0` | `verr.Error()` / `result.Error.Error()` / `string(body)` | 扫描器补盲 + 表达式基线 | `INJECTED_NEW_EXPR=1`（修前 0） | R1 常驻 |
| 用户看到 DB/驱动英文原文 | 500 响应拼接 `err.Error()` | 后端把上游错误原文塞进 message | 无「表达式形态」断言 | 148 处其它表达式形态 | 闸门冻结 + 清理批次 | `EXPR_TOTAL=49` 冻结 | R3 |
| 补盲过度：合法出口被误伤 | `"message": bindmsg.Message(err)` / 中文变量 | 表达式无法静态判定 CJK | 无「净样本不误报」夹具 | 79 处 `bindmsg.Message(err)`、23 处 `msg` | 只匹配 `.Error()` / `string(` | `SELF_TEST_EXPR_CLEAN=0` | R2 |
| 破坏 #2771 既有闸 | 改动 `--check`/`--update-baseline` | 复用同一脚本与基线变量 | `verify-2771.sh r4` 断言 `NEW_ASCII=` | 字面量路径 | 保持既有输出/基线语义，只追加 | `LITERAL_NEW_ASCII=1` | R5 |
| 临时基线路径污染仓库 | `verify-2771.sh` 用临时 `ASCII_BASELINE` | 表达式基线未跟随覆盖 | 无「覆盖路径」断言 | 任意消费方 | `ASCII_EXPR_BASELINE` + 同级派生 | `EXPR_BASELINE_ROWS=25` 且工作树干净 | R3 |
| 基线键因行号漂移失效 | 代码行移动 | 若用 `file:line` 作键 | 无「行号无关」断言 | 全部表达式形态 | 键 = `(file, expr)` + 计数 | 同上 | R3 |
| 同键计数增加被放过 | 同文件再加一处 `err.Error()` | 只比键集合不比计数 | 无「计数增加判红」用例 | `discount.go`（4）、`gift_policies.go`（7） | 计数感知比对 | R1 注入用例（新键）+ R3 冻结计数 | R1/R3 |
| 多行 `"message":` 写法仍盲 | `gin.H{` 换行 | 单行解析 | 无跨行夹具 | 少量 | 登记盲区（D5） | 不适用（Out of Scope 登记） | Decision Lock D5 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 采用方案①（扩展扫描器）而非方案②（只登记不做闸）：补盲必须可执行判红 | Architect | 本计划接受即锁定 | 方案②会让“新增该形态”继续无闸；若 Owner 选②，本单退回 Architect 重写（改为文档 + #2778 扩范围） |
| D2 判定范围 = `"message": <expr>` 且 expr 含 `.Error()` 或 `string(`；**不**纳入全部 201 个非字面量 | Architect | 本计划接受即锁定 | 全量纳入会让 79 处 `bindmsg.Message(err)` 与 23 处 `msg` 误判红，闸不可用 |
| D3 基线键 = `(file, expr)` + 计数；新增键或计数增加判红，减少放行 | Architect | 本计划接受即锁定 | 用 `file:line` 会因行漂移误报；只比键集合会放过“同文件再加一处” |
| D4 既有字面量口径与 `docs/ops/ascii-message-baseline.txt` **零改动**；输出只追加不删改 | Architect | 本计划接受即锁定 | 破坏 `NEW_ASCII=` 等 token 会让 `verify-2771.sh` 与历史证据失效 |
| D5 跨行 `"message":`（值在下一行）不覆盖，登记为盲区 | Architect | 本计划接受即锁定 | 跨行解析需 AST，超出本单；如出现真实泄漏，按 Out of Scope 另立 |
| D6 49 处存量本单不清洗（只冻结）；清理归后续批次（`docs/ops/ascii-message-expr-baseline.txt` 头注释登记，#2778 及新批次按 Owner 排期） | Architect | 本计划接受即锁定 | 在本单清洗 23 个文件会变成跨模块大改（且需逐处判定是否业务文案），与“补盲”目标混杂 |
| D7 全量 `go test ./...` 不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单为纯脚本/文档改动，行级证据为 bash 扫描与 `bash -n` | Architect + Owner | Gate-Board #2450 必须 OPEN 且 `type:batch` | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2866 --summary-file tmp/pre-ready-2866-summary.md --changed-files tmp/pre-ready-2866-changed.txt --evidence-file docs/evidence/2866/evidence.json --report docs/evidence/2866/pre-ready-2866.json`
- 行级验证：`bash scripts/verify-2866.sh r1 r2 r3 r4 r5`（逐行 PASS/FAIL，产物落 `docs/evidence/2866/`）。
- 本单不产生 Go 代码改动：行级证据为静态扫描 + `bash -n`；全量回归由看板 #2450 承担。
- 部署侧：无。

## Out of Scope

- **49 处存量表达式形态的实际清洗**（23 个文件）：本单只冻结（基线条目即债单），清洗需逐处判定业务文案、另立批次（`docs/ops/ascii-message-expr-baseline.txt` 头注释指向）。
- **其余 152 处非字面量 message 形态**（`bindmsg.Message(err)` 79、`msg` 23、`message` 7、`reason` 4、`fmt.Sprintf(...)` 若干）：无法静态判定 CJK，不纳入闸；其中纯 ASCII 的 `fmt.Sprintf`（如 `"File too large. Max size is %dMB"`）属文案清理范畴，不在本单。
- **跨行 `"message":` 解析**（AST 级）：登记盲区（D5）。
- **`backend/service/**`、`backend/services/**`**：与既有闸同范围（`TARGETS` 只含 handlers/middleware），不扩面。
- **`docs/spec/api/api.md` 其它章节**：只改 §1.3 类级闸说明，其余不改。
- **前端 `ERROR_MESSAGE_MAP` L1 映射**：无改动（本单只改后端闸的覆盖面）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2866.sh r1` | `docs/evidence/2866/R1-expr-gate.txt` | exit 0 且含 `CLEAN_EXIT=0`、`INJECTED_EXIT=1`、`INJECTED_NEW_EXPR=1`、`INJECTED_NEW_ASCII=0`、`RESULT: PASS` | PASS（4 项 token 全为期望值） | 注入后仍 exit 0 或 `INJECTED_NEW_EXPR=0`（补盲无效）→ FAIL | dev |
| R2 | `bash scripts/verify-2866.sh r2` | `docs/evidence/2866/R2-selftest.txt` | exit 0 且含 `SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`SELF_TEST_EXPR_DETECTED=1`、`SELF_TEST_EXPR_CLEAN=0` | PASS（4 项 token 全为期望值） | `clean_expr` 误报或 `dirty_expr` 未检出 → FAIL | dev |
| R3 | `bash scripts/verify-2866.sh r3` | `docs/evidence/2866/R3-baseline-consistency.txt` | exit 0 且含 `EXPR_TOTAL=49`、`EXPR_KEYS=25`、`EXPR_BASELINE_ROWS=25`、`NEW_EXPR=0`、`NEW_ASCII=0`、`CHECK_EXIT=0` | PASS（6 项 token 全为期望值） | 基线行数与现状不符或 `CHECK_EXIT` 非 0 → FAIL | dev |
| R4 | `bash scripts/verify-2866.sh r4` | `docs/evidence/2866/R4-docs-and-syntax.txt` | exit 0 且含 `DOC_EXPR_COVERED=1`、`DOC_BASELINE_NAMED=1`、`BASH_N_EXIT=0`、`RESULT: PASS` | PASS（4 项 token 全为期望值） | api.md 未提表达式形态；脚本语法错误 → FAIL | dev |
| R5 | `bash scripts/verify-2866.sh r5` | `docs/evidence/2866/R5-literal-regression.txt` | exit 0 且含 `LITERAL_CLEAN_EXIT=0`、`LITERAL_INJECTED_EXIT=1`、`LITERAL_NEW_ASCII=1`、`RESULT: PASS` | PASS（4 项 token 全为期望值） | 注入纯 ASCII 字面量后仍 exit 0（既有闸被改坏）→ FAIL | dev |

### Files（变更文件清单）

- `scripts/scan-ascii-messages.sh`
- `scripts/verify-2866.sh`
- `docs/ops/ascii-message-expr-baseline.txt`
- `docs/spec/api/api.md`
- `docs/evidence/2866/plan.md`
- `docs/evidence/2866/R1-expr-gate.txt`
- `docs/evidence/2866/R2-selftest.txt`
- `docs/evidence/2866/R3-baseline-consistency.txt`
- `docs/evidence/2866/R4-docs-and-syntax.txt`
- `docs/evidence/2866/R5-literal-regression.txt`
- `docs/evidence/2866/evidence.json`
- `docs/evidence/2866/pre-ready-2866.json`

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 临时扫描根 + 真实 `--check`（注入/未注入各一次） |
| R2 | runtime | `--self-test` 四夹具 |
| R3 | runtime | 真实仓库扫描 `--report` + `--check` |
| R4 | static | 文档 token + `bash -n` |
| R5 | runtime | 字面量路径注入回归 |

### Workload

- Size: S
- Basis: 1 个扫描器改造 + 1 个新证据执行器 + 1 个新基线文件（25 行）+ 1 处核心文档章节 + 5 份证据产物；无 Go 代码、无 migration、无跨仓依赖
- Confidence: high（口径与计数已在本机逐条统计；扫描器结构与既有 self-test 模式可直接复用）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2866/R1-expr-gate.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2866/R2-selftest.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2866/R3-baseline-consistency.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2866/R4-docs-and-syntax.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2866/R5-literal-regression.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

Model: DeepSeek V4.1 Flash 1017

