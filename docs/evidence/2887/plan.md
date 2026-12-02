## Accepted Plan — #2887 表达式闸取值放宽到顶层分隔符（方案 ①）并修掉现存 3 处泄漏

### 0. 裁定（回应 Follow-up 的 ①/② 二选一）

**选 ①（放宽取值 + 脏净夹具），并顺手修掉现存 3 处泄漏**，理由与边界：

| 项 | 裁定 |
|----|------|
| 取值方式 | 不再用 `[^,}]*` 正则截断；改为**分隔符感知**取值：从 `"message":` 后的值起点，跟踪圆/方/花括号深度与字符串字面量（含转义与反引号），止于**顶层** `,` `)` `]` `}`。逗号在字符串内部或被嵌套调用包住时不得截断 |
| 风险判定 | 先构造 `code_view`（把字符串/字符字面量替换为空串后再匹配），再匹配 `\.Error\b` 或 `string\(` 或 `\berrs?\b`；`bindmsg.Message(...)` / `bindmsg.MessageScoped(...)`（唯一认可的中文出口）豁免 |
| 现存 3 处 | **直接修**（改中文可行动文案 + 错误详情只进日志），不登记进基线。这样：① 用户不再看到 `Failed to add member …`；② 表达式基线保持 #2866 冻结的 49/25 不动（合同零漂移）；③ 「被排除在清理债单之外」的问题由「已修」直接消解，不产生新的 deferral |
| 验收形态 | 双证：**修前快照**（宽口径 + 旧文案）必红 `NEW_EXPR=3`；**修后**必绿 `NEW_EXPR=0`；再叠加**注入回归**（旧闸漏判 vs 新闸判红）与**脏净夹具** |

### 0.1 实测基线（`develop` @ `1163deae9`，只读原型验证）

| token | 修前快照（宽口径 + 旧文案） | 修后（本单终态） | 说明 |
|-------|------------------------------|------------------|------|
| `EXPR_TOTAL` | 52 | 49 | 表达式命中次数；差值 3 = 现存 3 处 Sprintf 泄漏 |
| `EXPR_KEYS` | 28 | 25 | 唯一 `(file, expr)` 数 |
| `EXPR_BASELINE_ROWS` | 25 | 25 | 基线文件数据行（**不变**，即不 re-baseline） |
| `NEW_EXPR` | 3 | 0 | 修前红因就是这 3 个新键 |
| `NEW_ASCII` | 0 | 0 | 字面量侧不回归 |
| `CHECK_EXIT` | 1 | 0 | `--check` 退出码 |

修前新增的 3 个键（原型实测，修后应为 0）：

```text
backend/handlers/merchant_member.go	fmt.Sprintf("Failed to add member %s: %s", userID, result.Error.Error())
backend/handlers/report.go	fmt.Sprintf("Failed to generate report: %v", err)
backend/handlers/site_member_common.go	fmt.Sprintf("Failed to add member %s: %s", userID, result.Error.Error())
```

> 决策依据：`\berrs?\b` 只匹配**整词** `err` / `errs`，因此 `perr.Message`、`transferErr.Message`（本地中文业务错误对象）不会被误报——实测这两处 `.Message` 全是中文（`所有人不能清空，只能转让所有权` 等）。若改用 `[A-Za-z_]*[Ee]rr` 之类的宽标识符规则，会误报这 2 处中文文案，故**明确不采用**。

## 1. Input Truth & Tool Preflight

- **Source of truth**：`backend/handlers/*.go` 与 `backend/middleware/*.go` 的真实代码 + `docs/ops/ascii-message-expr-baseline.txt`（#2866 冻结基线）。
- **差异核对**：开工第一步跑 `bash scripts/scan-ascii-messages.sh --report`，确认字面量侧 `NEW=0`、`NEW_ASCII=0`、表达式侧 `EXPR_TOTAL=49`、`EXPR_KEYS=25`、`EXPR_BASELINE_ROWS=25`；与本节不一致 → 证据里登记原因（并发合并导致）后再继续。
- **损坏输入拒绝**：基线文件缺失/无数据行/行格式非法 → exit 2（现有行为，保留）；取值时括号不闭合、字符串未闭合 → 该文件判 `PARSE_ERROR>0` 并 exit 2，禁止静默跳过。
- **工具盲区（必须写进脚本头注释与基线文件头）**：
  1. `code_view` 只抹字符串/字符字面量，不做类型推导；`transferErr.Message` / `perr.Message` 这类**本地中文业务错误对象字段**按设计不匹配（`\berr(s)?\b` 是整词匹配），属「变量形态」既有盲区；
  2. 整词 `err` / `errs` 之外的上游文本（如 `resp.Body`）不静态判定；
  3. 跨行 `"message":` 现已覆盖（取值可跨行），但**注释块内**的同形文本仍可能被计入（与 #2866 一致，不新增解析器）；
  4. 只扫 `backend/handlers` + `backend/middleware`（`ASCII_SCAN_ROOT` 可覆盖）。
- **抽取方式**：python3 内联实现（与 `scripts/scan-bind-code.sh` 同风格），bash 侧只负责基线与计数，保持 `--check/--report/--self-test/--update-baseline` 语义不变。

## 2. 语义变更：被翻转 / 保持的既有断言

| # | 断言 | 旧期望 | 新期望 | 理由 |
|---|------|--------|--------|------|
| F1 | `EXPR_PATTERN` 取值 | `[^,}]*`（首逗号截断） | 分隔符感知取值至顶层 `,` `)` `]` `}` | 本 Follow-up 的核心缺陷：`fmt.Sprintf(...)` 被截断后看不到 `.Error()` |
| F2 | 风险正则 | `\.Error\(\)|string\(` | `code_view` 上匹配 `\.Error\b|string\(|\berrs?\b`，且 `bindmsg.Message*` 豁免 | 需要覆盖 `.Error` 字段与 `%v` 直出 `err`；`.Error()` 仍被 `\.Error\b` 覆盖（不丢原语义） |
| F3 | `EXPR_TOTAL` / `EXPR_KEYS` 基线 | 49 / 25 | **保持 49 / 25 不变**（现存 3 处改为修复，而非 re-baseline） | 避免「改闸口径即抬基线」把新泄漏洗成存量债 |
| F4 | `--self-test` token 集 | 4 个（`DETECTED` / `CLEAN` / `EXPR_DETECTED` / `EXPR_CLEAN`） | 追加 `SELF_TEST_EXPR_SPRINTF_RED=1`、`SELF_TEST_EXPR_ERR_ARG_RED=1`、`SELF_TEST_EXPR_COMMA_IN_STRING_RED=1`、`SELF_TEST_EXPR_FMT_CLEAN=0`、`SELF_TEST_EXPR_TYPEDMSG_CLEAN=0` | 脏净双侧夹具，含「纯 `%d` 不得误报」与「中文业务错误对象不得误报」 |
| F5 | `--update-baseline` 覆盖面 | 同时重写字面量基线 + 表达式基线 | **保持**（本单不调用它）；本单不产生任何基线文件改动 | 调用它会顺带把字面量基线从 1065 行降到 1050 行，属范围外变更 |
| F6 | 3 处泄漏站点 | `Failed to add member %s: %s`（含 `result.Error.Error()`）、`Failed to generate report: %v`（含 `err`） | 中文可行动文案；错误详情 `log.Printf` 落日志 | 上游英文原文直出用户（本族红线），且这 3 处正是新口径能抓到、旧口径漏掉的站点 |

## 3. 口径（唯一权威，写进 `scripts/scan-ascii-messages.sh` 头注释）

### 3.1 取值算法（`extract_value`）

1. 定位 `"message"\s*:`；跳过空白（允许跨行）。
2. 若下一个字符是 `"` → 字面量分支（保持现有 `collect()` 行为，不进入表达式判定）。
3. 否则从值起点扫描：`"` / `'` / `` ` `` 进入字符串（处理 `\` 转义，反引号不转义），`(` `[` `{` 深度加一，`)` `]` `}` 先判顶层终止再减深度，`,` 仅在深度 0 时终止。
4. 值做 `\s+ → 单空格` 归一（与旧 `tr -s '[:space:]' ' '` 一致），再取 `code_view`。

### 3.2 风险判定

```text
code_view = 值表达式中的字符串/字符字面量整体替换为 ""
risk      = code_view 匹配 /\.Error\b|string\(|\berrs?\b/
exempt    = 值表达式匹配 /^bindmsg\.(Message|MessageScoped)\(/
violation = risk 且 (非 exempt)
```

### 3.3 输出（在 #2866 现有 token 之外，新增 `PARSE_ERROR`）

```text
EXPR_TOTAL=<n> EXPR_KEYS=<n> EXPR_BASELINE_ROWS=<n> NEW_EXPR=<n> PARSE_ERROR=<n>
NEW_ASCII=<n> CHECK_EXIT=0|1|2
```

`PARSE_ERROR>0` → exit 2（不静默当 0）。

## 4. 实现要点（逐项，含验证方式）

- **B1 取值放宽**：实现 §3.1；用「逗号在字符串内」「逗号在嵌套调用内」「多行调用」三类输入验证不被截断。验证：R1（`SELF_TEST_EXPR_COMMA_IN_STRING_RED=1`）+ R2。
- **B2 风险判定**：实现 §3.2；`code_view` 先抹字面量，避免 `"no err here"` 之类误报。验证：R1（`SELF_TEST_EXPR_FMT_CLEAN=0`）。
- **B3 误报防线**：整词 `\berrs?\b`；`transferErr.Message` / `perr.Message` 形态必须不被判红。验证：R1（`SELF_TEST_EXPR_TYPEDMSG_CLEAN=0`）。
- **B4 self-test 扩面**：追加 5 个夹具（Sprintf 含 `.Error()`；Sprintf 含 `%v` + `err`；格式串内含逗号 + `err`；`fmt.Sprintf("order %d created", id)` 干净；typed business error `.Message` 干净）。验证：R1。
- **B5 修掉 3 处泄漏**：`site_member_common.go`、`merchant_member.go` 的加成员失败改为 `添加成员失败，请稍后重试`，并把 `userID` 与 `result.Error` 写 `log.Printf`；`report.go` 改为 `生成报告失败，请稍后重试`，并 `log.Printf` 记录 `err`（需新增 `log` 导入）。验证：R3（`OLD_TEXT_HITS=0`、`NEW_TEXT_HITS=3`、`go build` 通过、定向测试通过）。
- **B6 证据执行器 `scripts/verify-2887.sh`**：`r1`..`r4` 子命令，各自只跑本行证据、断言 token、`exit 0/1`；首行 provenance（`# build=… # commit=… # dirty=false`），末行 `RESULT: PASS|FAIL`。
  - `r2` 用 git 历史重建「修前快照」：对 3 个文件分别取「移除旧文案的提交」的父提交版本（`git log -1 --format=%H -S '<旧文案片段>' -- <file>` 后 `git show <sha>^:<file>`），拷入 `tmp/` 扫描根，**只**替换这 3 个文件，其余用当前树；再以当前基线跑 `--check`。
  - `r4` 注入回归：复制扫描根 → 新增一个 `fmt.Sprintf("...", err)` 站点 → 新闸 `NEW_EXPR=1`/exit 1；同一注入用「修前脚本」（`git show <移除外文案提交的父提交>:scripts/scan-ascii-messages.sh`）跑 → `NEW_EXPR=0`/exit 0（旧闸漏判实证 `OLD_GATE_MISS=1`）。

## 5. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 闸门取值与风险判定的脏净夹具（含逗号在字符串内、纯 %d、中文业务错误对象） | `scripts/scan-ascii-messages.sh`、`scripts/verify-2887.sh` | `bash scripts/verify-2887.sh r1` | 修后 HEAD 加 `tmp/` 夹具 | 仓库脚本（bash 加 python3） | `SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`SELF_TEST_EXPR_DETECTED=1`、`SELF_TEST_EXPR_CLEAN=0`、`SELF_TEST_EXPR_SPRINTF_RED=1`、`SELF_TEST_EXPR_ERR_ARG_RED=1`、`SELF_TEST_EXPR_COMMA_IN_STRING_RED=1`、`SELF_TEST_EXPR_FMT_CLEAN=0`、`SELF_TEST_EXPR_TYPEDMSG_CLEAN=0`、`SELFTEST_EXIT=0` | R1 |
| R2 修前快照必红（现存 3 处被新口径抓到） | `scripts/scan-ascii-messages.sh`、`backend/handlers/site_member_common.go`、`backend/handlers/merchant_member.go`、`backend/handlers/report.go`、`scripts/verify-2887.sh` | `bash scripts/verify-2887.sh r2` | 修前快照（宽口径加旧文案） | 仓库脚本 | `EXPR_TOTAL=52`、`EXPR_KEYS=28`、`EXPR_BASELINE_ROWS=25`、`NEW_EXPR=3`、`CHECK_EXIT=1`、`PARSE_ERROR=0`、`PREFIX_RED_DECISIVE=1` | R2 |
| R3 修后必绿（闸绿、构建绿、定向测试绿、文案已中文） | `scripts/scan-ascii-messages.sh`、`backend/handlers/site_member_common.go`、`backend/handlers/merchant_member.go`、`backend/handlers/report.go`、`scripts/verify-2887.sh` | `bash scripts/verify-2887.sh r3` | 修后 HEAD | 仓库脚本加 Go 构建 | `EXPR_TOTAL=49`、`EXPR_KEYS=25`、`EXPR_BASELINE_ROWS=25`、`NEW_EXPR=0`、`NEW_ASCII=0`、`OLD_TEXT_HITS=0`、`NEW_TEXT_HITS=3`、`BUILD_EXIT=0`、`TEST_EXIT=0`、`CHECK_EXIT=0` | R3 |
| R4 注入回归：新闸判红、旧闸漏判（红绿实证） | `scripts/scan-ascii-messages.sh`、`scripts/verify-2887.sh` | `bash scripts/verify-2887.sh r4` | 注入式夹具（临时扫描根） | 仓库脚本 | `INJECT_NEW_EXPR=1`、`INJECT_EXIT=1`、`OLD_GATE_MISS=1`、`OLD_GATE_EXIT=0`、`DECISIVE=1` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `tmp/` 下 9 个夹具包：字面量脏/净、`err.Error()` 脏、`bindmsg.Message(err)` 净、Sprintf 含 `.Error()` 脏、Sprintf 含 `%v` 加 `err` 脏、格式串内含逗号加 `err` 脏、`fmt.Sprintf("order %d created", id)` 净、`transferErr.Message` 净 | `bash scripts/verify-2887.sh r1` | `docs/evidence/2887/R1-self-test.txt` | provenance 首行；§R1 的 10 个 token；末行 `RESULT: PASS` | 任一脏夹具判绿（对应 `SELF_TEST_*_RED=0`）→ FAIL；净夹具被判红（`SELF_TEST_EXPR_FMT_CLEAN>0` 或 `SELF_TEST_EXPR_TYPEDMSG_CLEAN>0`）→ FAIL |
| R2 | 修前快照：当前树 + 3 个文件替换为「移除旧文案提交」的父提交版本；基线保持不变 | `bash scripts/verify-2887.sh r2` | `docs/evidence/2887/R2-prefix-red.txt` | `EXPR_TOTAL=52`、`EXPR_KEYS=28`、`EXPR_BASELINE_ROWS=25`、`NEW_EXPR=3`、`CHECK_EXIT=1`、`PARSE_ERROR=0`、`PREFIX_RED_DECISIVE=1`、逐条 `NEW_EXPR:` 3 行 | 修前快照判绿（`CHECK_EXIT=0` 或 `NEW_EXPR=0`）→ FAIL；`PARSE_ERROR>0`（解析失败冒充红线理由）→ FAIL |
| R3 | 修后 HEAD（3 处文案已改中文、错误详情只进日志） | `bash scripts/verify-2887.sh r3` | `docs/evidence/2887/R3-postfix-green.txt` | `EXPR_TOTAL=49`、`EXPR_KEYS=25`、`EXPR_BASELINE_ROWS=25`、`NEW_EXPR=0`、`NEW_ASCII=0`、`OLD_TEXT_HITS=0`、`NEW_TEXT_HITS=3`、`BUILD_EXIT=0`、`TEST_EXIT=0`、`CHECK_EXIT=0` | 基线被重写（`EXPR_BASELINE_ROWS` 不是 25）→ FAIL；旧英文文案仍命中（`OLD_TEXT_HITS>0`）→ FAIL；构建或定向测试非 0 → FAIL |
| R4 | 当前树副本 + 注入 `"message": fmt.Sprintf("boom %v", err)` 新站点 | `bash scripts/verify-2887.sh r4` | `docs/evidence/2887/R4-injection.txt` | `INJECT_NEW_EXPR=1`、`INJECT_EXIT=1`、`OLD_GATE_MISS=1`、`OLD_GATE_EXIT=0`、`DECISIVE=1` | 新闸对注入判绿（`INJECT_NEW_EXPR=0`）→ FAIL；旧闸也判红（`OLD_GATE_MISS=0`，说明对照无效）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=<版本> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2887)` 提交。
- **title/section order**：artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；指标块在断言行之前。
- **language**：token 名全大写英文；值只允许整数或 `0|1`。
- **derived values**：`EXPR_TOTAL` / `EXPR_KEYS` / `NEW_EXPR` / `OLD_TEXT_HITS` / `NEW_TEXT_HITS` 必须由扫描器与 grep 实测得出，禁止写死。
- **negative**：见各行 negative 列。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 选方案 ①（放宽取值）而非 ②（仅登记基线） | Architect | 本计划接受即锁定 | 选 ② 等于承认「类级闸对新式泄漏永久失效」，与 #2771/#2866 的类级目标相反 |
| D2 现存 3 处**修复**而非登记进基线 | Architect | 本计划接受即锁定 | 登记进基线会把用户可见英文洗成存量债，并让 49/25 口径发生漂移（改闸即抬债）；修复后基线保持 #2866 冻结值 |
| D3 风险正则用整词 `\berrs?\b`（不做宽标识符匹配） | Architect | 本计划接受即锁定 | 宽匹配会误报 `transferErr.Message` / `perr.Message` 这两处中文业务文案（实测），产生假红并迫使改业务代码 |
| D4 本单不调用 `--update-baseline`（不重写任何基线） | Architect | 本计划接受即锁定 | 该命令会顺带把字面量基线 1065 行改写成 1050 行，属 #2778 范围，混入会破坏契约独立性 |
| D5 不改 `docs/spec/api/api.md` | Architect | 本计划接受即锁定 | 该文件是项目核心文档，改动需 Issue 正文带 `## Core Update` 章节（本单没有）；闸口径写在脚本头注释与基线文件头即可 |
| D6 全量 Go 回归不在本单行级执行（#2651）：Gate Scope local 加看板 #2450 | Architect 加 Owner | `#2450` 必须 OPEN 且含 `type:batch`（已核验 OPEN） | 看板关闭或换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2887 --summary-file tmp/pre-ready-2887-summary.md --changed-files tmp/pre-ready-2887-changed.txt --evidence-file docs/evidence/2887/evidence.json --report docs/evidence/2887/pre-ready-2887.json`
- 行级验证：`bash scripts/verify-2887.sh r1 r2 r3 r4`
- 编译冒烟：`cd backend && go build ./...`
- 定向测试：`cd backend && go test ./handlers -run 'TestAddMember|TestAddMerchantMember' -count=1`
- 部署侧：无（只改仓库脚本与 3 处用户可见文案，不触碰预生产或生产）。

## Out of Scope

- **字面量基线（`docs/ops/ascii-message-baseline.txt`）的存量清理**：归 #2778，本单不重写该文件。
- **表达式基线里其余 25 条存量债的清理**：不在本单；本单只清除新口径能抓到的 3 条。
- **`docs/spec/api/api.md` §1.3 与 §14.4 的口径文字**：核心文档，改动需 `## Core Update` 章节，另立 Issue。
- **`perr.Message` / `transferErr.Message` 等本地类型化业务错误对象**：经实测为中文文案，按设计不纳入本闸（D3）。
- **闸门接入 CI 或 pre-commit hook**：本单不改流水线挂载。
- **其它扫描器（`scan-bind-code.sh` 等）**：不属于本单范围。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2887.sh r1` | `docs/evidence/2887/R1-self-test.txt` | exit 0 且含 `SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`SELF_TEST_EXPR_DETECTED=1`、`SELF_TEST_EXPR_CLEAN=0`、`SELF_TEST_EXPR_SPRINTF_RED=1`、`SELF_TEST_EXPR_ERR_ARG_RED=1`、`SELF_TEST_EXPR_COMMA_IN_STRING_RED=1`、`SELF_TEST_EXPR_FMT_CLEAN=0`、`SELF_TEST_EXPR_TYPEDMSG_CLEAN=0`、`SELFTEST_EXIT=0` | PASS（10 token） | 任一脏夹具判绿 / 净夹具判红 → FAIL | dev |
| R2 | `bash scripts/verify-2887.sh r2` | `docs/evidence/2887/R2-prefix-red.txt` | exit 0 且含 `EXPR_TOTAL=52`、`EXPR_KEYS=28`、`EXPR_BASELINE_ROWS=25`、`NEW_EXPR=3`、`CHECK_EXIT=1`、`PARSE_ERROR=0`、`PREFIX_RED_DECISIVE=1` | PASS（7 token） | 修前快照判绿 / 解析失败冒充红线 → FAIL | dev |
| R3 | `bash scripts/verify-2887.sh r3` | `docs/evidence/2887/R3-postfix-green.txt` | exit 0 且含 `EXPR_TOTAL=49`、`EXPR_KEYS=25`、`EXPR_BASELINE_ROWS=25`、`NEW_EXPR=0`、`NEW_ASCII=0`、`OLD_TEXT_HITS=0`、`NEW_TEXT_HITS=3`、`BUILD_EXIT=0`、`TEST_EXIT=0`、`CHECK_EXIT=0` | PASS（10 token） | 基线被重写 / 旧英文文案仍在 / 构建或测试非 0 → FAIL | dev |
| R4 | `bash scripts/verify-2887.sh r4` | `docs/evidence/2887/R4-injection.txt` | exit 0 且含 `INJECT_NEW_EXPR=1`、`INJECT_EXIT=1`、`OLD_GATE_MISS=1`、`OLD_GATE_EXIT=0`、`DECISIVE=1` | PASS（5 token） | 新闸对注入判绿 / 旧闸也判红 → FAIL | dev |

### Files（变更文件清单）

- `scripts/scan-ascii-messages.sh`
- `scripts/verify-2887.sh`
- `backend/handlers/site_member_common.go`
- `backend/handlers/merchant_member.go`
- `backend/handlers/report.go`
- `docs/evidence/2887/plan.md`
- `docs/evidence/2887/R1-self-test.txt`
- `docs/evidence/2887/R2-prefix-red.txt`
- `docs/evidence/2887/R3-postfix-green.txt`
- `docs/evidence/2887/R4-injection.txt`
- `docs/evidence/2887/evidence.json`
- `docs/evidence/2887/pre-ready-2887.json`

### Workload

- Size: M
- Basis: 5 个实现文件（1 个扫描器 + 3 处文案 + 1 个证据执行器）+ 4 份证据产物；无 migration、无 API 契约变更、无基线文件改动
- Confidence: high（修前 52/28 与修后 49/25 已在 `develop` @ `1163deae9` 用分隔符感知原型实测；3 个新键与误报防线均已验证）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2887/R1-self-test.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2887/R2-prefix-red.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2887/R3-postfix-green.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2887/R4-injection.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

- #2866

说明：origin Issue 已 `status:done`（其冻结合同的 5 行验收全部 PASS），本单只补该合同未覆盖的取值缺口。

Model: DeepSeek V4.1 Flash 1017

