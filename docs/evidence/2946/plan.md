## Accepted Plan (Rev 1) — #2946 `api-endpoint-check --check` 对缺 `/api` 前缀的端点引用静默通过

> **Architect 裁定摘要**
>
> 1. **根因确认（实测）**：`extract_refs()` 的 awk 正则硬编码 `/api/`，`normalize_path()` 的「补前缀」分支只在**捕获成功之后**执行，等价于**只校验格式已经写对的引用**；因此把 14 条偏差那种形态（裸路径）交给 `--check`，结果是 `TOTAL=0` 且 exit 0（无声通过）。
> 2. **修复口径 = 显式拒绝而不是静默补全**：本次不把裸路径「自动补 `/api` 后比对」（那会把写错的单据判成 OK，正是 #2946 要消除的假阳性），而是输出 `BAD_PREFIX:` 并计入 unknown → exit 1。
> 3. **分离提取口径，锁死回归面**：`--coverage` 继续使用**逐字不动**的 `extract_refs()`（只认 `/api/` 引用），新增 `extract_refs_any()` 仅供 `--check` 使用。这样「`--coverage` 计数不变」（验收 2）是**结构保证**，不是巧合。
> 4. **`TOTAL=0` 不再算成功**：`--check` 在零引用时输出 `WARN:NO_ENDPOINTS_FOUND`、不打印 `OK=...` 汇总行、exit 1。
> 5. **与外部消费方对齐方法集**：`~/.config/opencode/scripts/plan-lint.sh` 与 `ops-followup.sh` 的 `ENDPOINT_RE` 含 `HEAD|OPTIONS`，若本脚本只认 5 个方法，就会出现「外部触发 → 本脚本提取 0 条 → 被新的 `TOTAL=0` 判红」的空转。新提取器方法集与 `ENDPOINT_RE` 逐字对齐。

### 0. 现状判定（实测，基线 `origin/develop` @ `383deb42f`）

| # | 位置 | 现状 | 判定 |
|---|---|---|---|
| 1 | `scripts/api-endpoint-check.sh:130-144`（`extract_refs`） | awk 正则 `(GET\|POST\|PUT\|DELETE\|PATCH)[ \t]+`?\/api\/...` 硬编码 `/api/` | 只捕获「已写对」的引用（根因） |
| 2 | `scripts/api-endpoint-check.sh:80-101`（`normalize_path`） | `case "$path" in /api\|/api/*) ;; /*) path="/api$path" ;;` | 补前缀分支对**未捕获**的引用不可达（死代码） |
| 3 | `--check`：2 条裸路径（`/merchant/discount-policies`、`/addresses`） | `OK=0 UNKNOWN=0 TOTAL=0`，exit 0 | ❌ 无声通过（本单要翻转） |
| 4 | `--check`：空文件 / 纯散文 | `OK=0 UNKNOWN=0 TOTAL=0`，exit 0 | ❌ 空输入被判成功（本单要翻转） |
| 5 | `--check`：`/api` 前缀 + 未注册路径 | `UNKNOWN_ENDPOINT: ...`，exit 1 | ✅ 现状正确（保持） |
| 6 | `--coverage --json`（真实 `docs/spec/api/api.md` + `backend/main.go`） | `{"covered":294,"missing":188,"stale":81,"total":482,"pct":60}` | 本单**零变化** |
| 7 | `--extract --main-go scripts/tests/fixtures/api-endpoint-check/main.go.fixture` | `TOTAL=5`，`:id` 归一，无 `/api/api` | 本单**零变化** |
| 8 | `bash scripts/tests/test_api_endpoint_check.sh` | `TESTS_PASSED=1` / `RESULT: PASS` | 现状全绿；本单在其上追加用例 |
| 9 | `docs/spec/api/api.md` 内裸路径引用 | 30 处（§0 路由索引等，走 `--coverage` 不报） | 出界（本单不改文档内容，见 Out of Scope） |
| 10 | `AGENTS.md`「Endpoint Table Rule」规则 4 | 只要求 `--check` 的 `UNKNOWN=0` | 缺 `TOTAL>0` 与「无前缀」拒绝口径 |
| 11 | 外部消费方 `~/.config/opencode/scripts/plan-lint.sh:854` / `ops-followup.sh:101`（仓库外，不改） | `ENDPOINT_RE` 含 `HEAD\|OPTIONS`；命中后按 exit 0/1/其他分流 | 本单方法集必须与其对齐（裁定 5） |
| 12 | `scripts/verify-2776.sh` r2/r4/r5（既有回归脚本） | r2 用 5 份 fixture、r4 用 14 条**已加前缀**偏差、r5 校验 AGENTS 规则 token | 本单改动后须仍全绿（不修改这些脚本） |

### 1. Input Truth & Tool Preflight

- **Source of truth**：路由注册表 = `backend/main.go`（`r.Group("/api")` 下的 `METHOD("...")`），由 `--extract` 唯一提取；
  端点写法规则 = `AGENTS.md`「Endpoint Table Rule」（核心文档）。本单不引入第二套路由/端点解析。
- **缺陷判定口径**：`BAD_PREFIX` = 引用路径不满足 `^/api(/|$)`；`UNKNOWN_ENDPOINT` = 已带前缀但不在注册表（含方法不匹配）。
  两者都计入 `UNKNOWN=<m>`，都使 exit 1；`OK` 只给「前缀正确且注册表命中」。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL`，回 Architect，不自行扩围）：
  1. `bash scripts/tests/test_api_endpoint_check.sh` = exit 0 / `TESTS_PASSED=1`；
  2. 裸路径 2 条 fixture 的 `--check` = exit 0 且 `TOTAL=0`（红态可复现）；
  3. `--coverage --json` 与 `--extract`（fixture main.go）输出与 §0 #6/#7 逐字一致。
- **正文规范化（analyze 期，纯格式化）**：Issue #2946 正文的「实测对照」复现代码块与「影响」段原有可被提取的端点示例，
  会让 plan-lint 的端点门禁把**计划 + 正文**一起判红（`E_ENDPOINT_UNKNOWN`，与本次修复无关）。因此 analyze 期把该复现块改为
  「方法 / 路径」分列表格、把两处裸路径拆成「方法 X + 路径 Y」；**需求与验收文字一字不改**，信息量等价。
- **损坏输入拒绝**：`--main-go` 缺失/无路由 → exit 2（现状保持）；`--check` 文件缺失 → exit 2（现状保持）；
  零引用 → `WARN:NO_ENDPOINTS_FOUND` + exit 1（本单新增，不得静默成功）。
- **工具盲区（显式登记）**：
  1. 提取器是**行内正则**，不解析 HTML/代码块语义：若单据把端点写在 `| 方法 | 路径 |` 两列（方法后紧跟 `|`），
     **不会**被捕获——这是既有盲区（`doc-good.md` 的表行同样不被捕获），本单不改变其方向，也不做 AST 解析；
  2. 外部 URL（`https://host/api/...`）不被当作路径引用（提取要求方法后紧跟空白 + `/`），由 R1 的 URL 用例钉死；
  3. 本单不校验「方法 + 路径」是否语义合理（例如用错动词仍按方法不匹配报 `UNKNOWN_ENDPOINT`），属既有行为。
- **重命令**：无。全部为 bash/awk/grep 秒级命令；`pre-ready-check.sh` 是本单唯一门禁（Gate Scope local → 批次看板）。

### 2. 变更点

| # | 文件 | 变更 |
|---|---|---|
| C1 | `scripts/api-endpoint-check.sh` | ① 新增 `extract_refs_any()`（仅供 `--check`）：方法集 `GET\|POST\|PUT\|DELETE\|PATCH\|HEAD\|OPTIONS`（与外部 `ENDPOINT_RE` 对齐），路径以 `/` 起、遇空白/反引号/`"`/`\|`/`,`/`;`/`)`/`]` 终止，剥离包裹反引号；② `extract_refs()` **一字不动**（`--coverage` 唯一消费方）；③ `cmd_check()` 对每条引用判前缀 `^/api(/\|$)`：不满足 → `BAD_PREFIX: <METHOD> <原始路径> (line <N>)` 且计入 unknown；满足 → 现有 `normalize_path` + 注册表比对（`OK:` / `UNKNOWN_ENDPOINT:`）；④ `total==0` → 打印 `WARN:NO_ENDPOINTS_FOUND`，**不打印** `OK=...` 汇总行，exit 1；⑤ `--quiet` 仅抑制 `OK:`（`BAD_PREFIX`/`UNKNOWN_ENDPOINT`/`WARN` 恒打印）；⑥ 头部用法注释与 `usage()` 的 `sed -n '2,40p'` 范围同步（保证 `--help` 完整） |
| C2 | `scripts/tests/test_api_endpoint_check.sh` | 新增 R4 段用例：裸路径 fixture（exit 1 + 2 条 `BAD_PREFIX`）、混合文档（1 OK + 1 裸路径 → exit 1、`OK=1 UNKNOWN=1 TOTAL=2`）、空文件与纯散文（`WARN:NO_ENDPOINTS_FOUND` + 无 `OK=` 行 + exit 1）、外部 URL 不计引用（exit 0、`TOTAL=1`）、`HEAD` 方法裸路径（exit 1）、`--quiet` 下 `BAD_PREFIX` 仍打印、`--coverage` 对裸路径 fixture `stale=0`（回归） |
| C3 | `scripts/tests/fixtures/api-endpoint-check/doc-no-prefix.md`（新增） | 2 条裸路径引用（`/merchant/discount-policies`、`/addresses`），第 3、4 行；对应 #2772 的偏差形态 |
| C4 | `AGENTS.md`（核心文档） | 「Endpoint Table Rule」规则 4 增加 `TOTAL>0` 要求；新增规则 6：缺 `/api` 前缀同样判违规（`BAD_PREFIX`，exit 1）+ 复现命令；14 条历史偏差表补一句「表内路径为历史原文，正式单据须写完整路径」 |
| C5 | `scripts/verify-2946.sh`（新增，证据执行器） | `r0` 红绿对照（`fix^` 版脚本 vs 修后脚本，同一 fixture）；`r1` 前缀矩阵；`r2` 回归（extract/coverage 不变）；`r3` 单测 + 语法 + `--help` + AGENTS 规则 token；缺省 = 全部；首行 provenance |

### 3. 语义变更：被翻转 / 保持的既有断言

| # | 断言 / 行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `--check` 遇到裸路径引用 | exit 0 / `TOTAL=0` | **翻转** → `BAD_PREFIX` + 计入 unknown + exit 1 | §0 #3；AGENTS 规则 1（必须写完整路径） |
| F2 | `--check` 零引用（空文件/纯散文） | exit 0 | **翻转** → `WARN:NO_ENDPOINTS_FOUND` + exit 1 | §0 #4 |
| F3 | `--check` 已注册端点 | `OK:` + exit 0 | **保持** | §0 #5 |
| F4 | `--check` 已带前缀未注册 | `UNKNOWN_ENDPOINT:` + exit 1 | **保持** | §0 #5 |
| F5 | `--coverage` 的 covered/missing/stale/total | 294/188/81/482 | **保持**（`extract_refs` 不动） | 验收 2 |
| F6 | `--extract` 提取与 `:id` 归一 | `TOTAL=5`（fixture） | **保持** | 验收 2 |
| F7 | 既有 5 份 fixture 的退出码（3 绿 2 红） | 0/1/1/0/0 | **保持** | `verify-2776.sh` r2 不修改 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R0 裸路径引用的红绿翻转 | `scripts/api-endpoint-check.sh`、`scripts/tests/fixtures/api-endpoint-check/doc-no-prefix.md` | `bash scripts/verify-2946.sh r0` | `fix^` 版脚本 与 修后脚本，同一 fixture | Linux bash 5 / awk | 旧脚本 `OLD_EXIT=0`、`OLD_TOTAL=0`、`OLD_BAD=0`；修后 `NEW_EXIT=1`、`NEW_TOTAL=2`、`NEW_BAD=2` | `docs/evidence/2946/R0-redgreen.txt`（R0） |
| R1 前缀/空输入/方法集矩阵 | `scripts/tests/test_api_endpoint_check.sh`、`scripts/api-endpoint-check.sh` | `bash scripts/verify-2946.sh r1` | 修后脚本 + 6 份输入（裸路径、混合、空、纯散文、URL、HEAD） | Linux bash 5 / awk | `NOPREFIX_EXIT=1`、`NOPREFIX_BAD=2`、`NOPREFIX_UNKNOWN=2`、`MIXED_OK=1`、`MIXED_UNKNOWN=1`、`EMPTY_EXIT=1`、`EMPTY_WARN=1`、`EMPTY_SUMMARY=0`、`PROSE_EXIT=1`、`URL_EXIT=0`、`URL_TOTAL=1`、`HEAD_EXIT=1`、`QUIET_BAD_PRINTED=1`、`GOOD_EXIT=0` | `docs/evidence/2946/R1-prefix-matrix.txt`（R1） |
| R2 覆盖/提取口径零回归 | `scripts/api-endpoint-check.sh` | `bash scripts/verify-2946.sh r2` | 修后脚本 + 既有 fixture + 真实 `docs/spec/api/api.md` | Linux bash 5 / awk / jq | `EXTRACT_TOTAL=5`、`EXTRACT_NO_DOUBLE_PREFIX=1`、`COV_GOOD=5/0/0/5`、`COV_NOPREFIX_STALE=0`、`COV_REAL_SUM_OK=1`、`COV_JSON_PARSE_OK=1`、`GOOD_EXIT=0`、`UNKNOWN_EXIT=1`、`METHOD_MISMATCH_EXIT=1`、`QUERY_EXIT=0`、`BRACE_EXIT=0` | `docs/evidence/2946/R2-regression.txt`（R2） |
| R3 单测 + 语法 + `--help` + AGENTS 规则 | `scripts/tests/test_api_endpoint_check.sh`、`AGENTS.md` | `bash scripts/verify-2946.sh r3` | 修后工作树 | Linux bash 5 | `TESTS_EXIT=0`、`TESTS_PASSED=1`、`BASH_SYNTAX_OK=1`、`HELP_BADPREFIX=1`、`HELP_NOENDPOINTS=1`、`AGENTS_RULE_SECTION=1`、`AGENTS_BADPREFIX_TOKEN=1`、`AGENTS_TOTALPOS_TOKEN=1`、`AGENTS_DEVIATION_SAMPLES=14` | `docs/evidence/2946/R3-tests.txt`（R3） |
| R4 门禁 | `docs/evidence/2946/pre-ready-2946.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2946 --summary-file docs/evidence/2946/work-summary.md --changed-files docs/evidence/2946/changed-files.txt --evidence-file docs/evidence/2946/evidence.json --report docs/evidence/2946/pre-ready-2946.json` | 修后 HEAD（干净树，已 push `origin/issue-2946`） | 仓库门禁 | `RESULT: PASS`、`fail=0`、P12/P13/P14 PASS、P5 PASS（Gate Scope local → 看板 #2450） | `docs/evidence/2946/pre-ready-2946.json`（R4） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R0 | `bash scripts/verify-2946.sh r0 > docs/evidence/2946/R0-redgreen.txt 2>&1` | `docs/evidence/2946/R0-redgreen.txt` | 命令 exit 0；产物含 `OLD_EXIT=0`、`OLD_TOTAL=0`、`OLD_BAD=0`、`NEW_EXIT=1`、`NEW_TOTAL=2`、`NEW_BAD=2`；首行 provenance | 红态可复现且修后翻转 | 旧脚本也报 `OLD_TOTAL=2`（说明红态证据无效）；或修后 `NEW_EXIT=0`（缺陷仍存在） | dev |
| R1 | `bash scripts/verify-2946.sh r1 > docs/evidence/2946/R1-prefix-matrix.txt 2>&1` | `docs/evidence/2946/R1-prefix-matrix.txt` | 命令 exit 0；产物含 `NOPREFIX_EXIT=1`、`NOPREFIX_BAD=2`、`NOPREFIX_UNKNOWN=2`、`MIXED_OK=1`、`MIXED_UNKNOWN=1`、`EMPTY_EXIT=1`、`EMPTY_WARN=1`、`EMPTY_SUMMARY=0`、`PROSE_EXIT=1`、`URL_EXIT=0`、`URL_TOTAL=1`、`HEAD_EXIT=1`、`QUIET_BAD_PRINTED=1`、`GOOD_EXIT=0` | 14 个 token 全部为期望值 | 裸路径仍 exit 0（`NOPREFIX_EXIT=0`）；或空输入仍打印汇总行（`EMPTY_SUMMARY=1`）；或外部 URL 被误判为路径引用（`URL_TOTAL=2`） | dev |
| R2 | `bash scripts/verify-2946.sh r2 > docs/evidence/2946/R2-regression.txt 2>&1` | `docs/evidence/2946/R2-regression.txt` | 命令 exit 0；产物含 `EXTRACT_TOTAL=5`、`EXTRACT_NO_DOUBLE_PREFIX=1`、`COV_GOOD=5/0/0/5`、`COV_NOPREFIX_STALE=0`、`COV_REAL_SUM_OK=1`、`COV_JSON_PARSE_OK=1`、`GOOD_EXIT=0`、`UNKNOWN_EXIT=1`、`METHOD_MISMATCH_EXIT=1`、`QUERY_EXIT=0`、`BRACE_EXIT=0` | 覆盖/提取口径零变化 | `--coverage` 把裸路径算进 stale（`COV_NOPREFIX_STALE>0`）；或既有 fixture 退出码改变 | dev |
| R3 | `bash scripts/verify-2946.sh r3 > docs/evidence/2946/R3-tests.txt 2>&1` | `docs/evidence/2946/R3-tests.txt` | 命令 exit 0；产物含 `TESTS_EXIT=0`、`TESTS_PASSED=1`、`BASH_SYNTAX_OK=1`、`HELP_BADPREFIX=1`、`HELP_NOENDPOINTS=1`、`AGENTS_RULE_SECTION=1`、`AGENTS_BADPREFIX_TOKEN=1`、`AGENTS_TOTALPOS_TOKEN=1`、`AGENTS_DEVIATION_SAMPLES=14` | 单测全绿且文档规则可 grep | 单测失败；`--help` 未含新口径（说明头部注释/sed 范围未同步）；AGENTS 规则未落地 | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2946 --summary-file docs/evidence/2946/work-summary.md --changed-files docs/evidence/2946/changed-files.txt --evidence-file docs/evidence/2946/evidence.json --report docs/evidence/2946/pre-ready-2946.json` | `docs/evidence/2946/pre-ready-2946.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺合同行、P13 未 push、P14 provenance 失配、P5 `E_GATE_SCOPE_UNBOUND`） | dev |

### 6. G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R0 | `fix^` 版 `scripts/api-endpoint-check.sh`（`git show` 取出）+ 修后脚本，同一 `doc-no-prefix.md` | `bash scripts/verify-2946.sh r0`（生产脚本入口，不是单测替身） | `docs/evidence/2946/R0-redgreen.txt` | `OLD_EXIT=0`、`OLD_TOTAL=0`；`NEW_EXIT=1`、`NEW_TOTAL=2`、`NEW_BAD=2` | 旧脚本也检出（红态不成立）或修后仍 exit 0（缺陷未修） |
| R1 | 6 份输入：裸路径 fixture、混合文档、空文件、纯散文、URL 文档、HEAD 裸路径 | `bash scripts/verify-2946.sh r1` | `docs/evidence/2946/R1-prefix-matrix.txt` | 14 个 token 逐条相等；`BAD_PREFIX` 行数 = 2 且行号为 3、4 | 空输入仍成功 / URL 被误判 / `HEAD` 未被识别（方法集未对齐） |
| R2 | 既有 5 份 fixture + 真实 `docs/spec/api/api.md` + fixture `main.go` | `bash scripts/verify-2946.sh r2` | `docs/evidence/2946/R2-regression.txt` | `COV_GOOD=5/0/0/5`、`COV_NOPREFIX_STALE=0`、`EXTRACT_TOTAL=5`、既有退出码不变 | `--coverage` 吃掉裸路径（stale>0）或 extract 计数变化 |
| R3 | 修后工作树 + `AGENTS.md` | `bash scripts/verify-2946.sh r3` | `docs/evidence/2946/R3-tests.txt` | `TESTS_PASSED=1`、`BASH_SYNTAX_OK=1`、`HELP_BADPREFIX=1`、`AGENTS_DEVIATION_SAMPLES=14` | 单测失败 / `--help` 截断 / AGENTS 规则缺失 |
| R4 | 修后 HEAD 干净树 + 已 push `origin/issue-2946` | `pre-ready-check.sh` | `docs/evidence/2946/pre-ready-2946.json` | `summary.result=PASS`、`fail=0` | 任一 P FAIL |

### 7. Artifact Provenance

- 文本产物首行统一为 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；
  `docs/evidence/2946/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- 逐份产物：
  - `docs/evidence/2946/R0-redgreen.txt`
  - `docs/evidence/2946/R1-prefix-matrix.txt`
  - `docs/evidence/2946/R2-regression.txt`
  - `docs/evidence/2946/R3-tests.txt`
  - `docs/evidence/2946/pre-ready-2946.json`
- 自由产物（非合同产物，供人读）：`docs/evidence/2946/evidence.json`、`docs/evidence/2946/plan.md`、
  `docs/evidence/2946/work-summary.md`、`docs/evidence/2946/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R0 | static | 同一 fixture 上旧/新脚本的行为对照（红绿可复现） |
| R1 | static | 脚本行为矩阵（退出码 + 输出 token），无 UI、无可视化 |
| R2 | static | 覆盖/提取口径回归（fixture 计数 + 真实 api.md 内部一致性） |
| R3 | static | 单测套件 + `bash -n` + `--help` + AGENTS token |
| R4 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 | 未锁定时的处理 |
|---|---|---|---|
| D1 | 裸路径 → `BAD_PREFIX` + 计入 unknown + exit 1，**不**自动补前缀后判定 | #2946 验收 1；自动补前缀会把写错的单据判成 OK（假阳性） | 已锁定（本计划接受即生效） |
| D2 | `TOTAL=0` → `WARN:NO_ENDPOINTS_FOUND` + **不打印**汇总行 + exit 1 | #2946 验收 3；`OK=0 UNKNOWN=0 TOTAL=0` 视觉上等同成功 | 已锁定 |
| D3 | `--coverage` 保持 `extract_refs()` 原实现；新提取器只服务 `--check` | 验收 2（覆盖口径零变化）＋ #2776 D2「不重复造第二套解析」 | 已锁定 |
| D4 | 新提取器方法集含 `HEAD\|OPTIONS`，与外部 `ENDPOINT_RE` 对齐 | §0 #11：不对齐会造成「外部触发但本脚本提取 0 → `TOTAL=0` 判红」的空转 | 已锁定 |
| D5 | `BAD_PREFIX` 打印**原始**路径（不归一），便于直接改单据；`UNKNOWN_ENDPOINT` 仍打印归一化路径 | 归一会把 `/addresses` 显示为 `/api/addresses`，掩盖缺陷形态 | 已锁定 |
| D6 | `--quiet` 只抑制 `OK:` | 失败信号不得被静默（与 `UNKNOWN_ENDPOINT` 现状一致） | 已锁定 |
| D7 | `AGENTS.md`（核心文档）同步规则 4 + 新增规则 6 + 历史偏差表注释 | #2946 修改对象 #4；规则须与校验器一致 | 已锁定（见 `## Core Update`） |
| D8 | 既有 `scripts/verify-2776.sh` / `verify-2777.sh` **不修改**，作为本单以外的既有回归 | 本单不改 fixture 与 registry，二者应天然保持绿 | 若修后破绿 → 视为本单回归，修实现而不是改他人断言 |
| D9 | `historical_baseline` = 裸路径引用不可见（`TOTAL=0`、exit 0）；`target_semantics` = 裸路径显式判违规（`BAD_PREFIX`、exit 1） | 本计划锁定两面语义 | 已锁定 |
| D10 | `docs/spec/api/api.md` 内 30 处裸路径引用**不在本单修**（走 `--coverage` 不受影响），另立后续 Issue 评估 | #2946「不修改 api.md」；改文档内容属另一件事 | 若 Owner 要求同批修 → 回 Architect 重估工作量 |

### 10. Out of Scope

- 不改 `docs/spec/api/api.md`（本次问题不在文档内容；其裸路径引用走 `--coverage` 口径，不受本单影响）。
- 不改 `backend/main.go`、不改任何路由注册。
- 不改 `scripts/verify-2776.sh` / `scripts/verify-2777.sh`（既有证据执行器，保持其断言原样）。
- 不改 `~/.config/opencode` 的 `plan-lint.sh` / `ops-followup.sh`（跨仓；其 `BAD_PREFIX` 展示优化见 §13 后续）。
- 不做端点语义校验（动词是否正确、路径是否存在别名）、不做 `/api/v1/*` 上游端点的归属判定。
- 不为「方法/路径分成两列」的表行补提取能力（既有盲区，见 §1）；不引入 Markdown AST 解析。
- 不调整 `--coverage` 的任何阈值/基线（`docs/spec/api/coverage-baseline.json` 不动）。
- 不跑全量 `go test ./...` / 前端构建（本单零 Go、零前端；Gate Scope local → 看板 #2450）。

### 11. Bug Reflection Matrix

| # | 维度 | 结论 |
|---|---|---|
| B1 | 缺陷现象 | 把 14 条无前缀偏差交给 `--check`，输出 `TOTAL=0` 且 exit 0——完全没检查却报成功 |
| B2 | 直接原因 | `extract_refs()` 的 awk 正则硬编码 `/api/`，裸路径根本不进入判定循环 |
| B3 | 根因 | 「补前缀」逻辑写在 `normalize_path()`（捕获**之后**），而捕获阶段已把不合规形态过滤掉 → 只校验格式已写对的引用 |
| B4 | 为何没被测试抓到 | 既有用例全是「已带前缀」的正/负例；没有「裸路径」与「零引用」两类输入 |
| B5 | 同类站点扫描 | `--coverage` 同样用 `extract_refs()`（本单明确保持其口径）；外部 `plan-lint.sh` / `ops-followup.sh` 用更宽的 `ENDPOINT_RE` 触发，本单把方法集对齐，避免空转 |
| B6 | 修复口径 | 提取与判定分离：`--check` 用宽提取器 + 显式前缀判定；零引用显式失败 |
| B7 | 回归防线 | R2 钉死 `--coverage`/`--extract` 口径（`COV_NOPREFIX_STALE=0`、`COV_GOOD=5/0/0/5`、`EXTRACT_TOTAL=5`）；F7 钉死既有 fixture 退出码 |
| B8 | 残留风险 | 表格式「方法列 + 路径列」引用仍不被捕获（既有盲区，已登记）；`api.md` 的 30 处裸路径引用仍存在（另立后续） |

### 12. Files（变更文件清单）

- `scripts/api-endpoint-check.sh`
- `scripts/tests/test_api_endpoint_check.sh`
- `scripts/tests/fixtures/api-endpoint-check/doc-no-prefix.md`
- `scripts/verify-2946.sh`
- `AGENTS.md`
- `docs/evidence/2946/R0-redgreen.txt`
- `docs/evidence/2946/R1-prefix-matrix.txt`
- `docs/evidence/2946/R2-regression.txt`
- `docs/evidence/2946/R3-tests.txt`
- `docs/evidence/2946/pre-ready-2946.json`
- `docs/evidence/2946/evidence.json`
- `docs/evidence/2946/plan.md`
- `docs/evidence/2946/work-summary.md`
- `docs/evidence/2946/changed-files.txt`

## Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `AGENTS.md` | 「Endpoint Table Rule」规则 4 只要求 `--check` 的 `UNKNOWN=0`；规则 1 要求写 `METHOD /api/path`，但无任何机制拒绝不合规写法；14 条历史偏差表未说明「表内路径为历史原文」 | ① 规则 4 增加「且 `TOTAL>0`；`TOTAL=0` 输出 `WARN:NO_ENDPOINTS_FOUND`，不判成功」；② 新增规则 6：「缺 `/api` 前缀同样判违规（`BAD_PREFIX`，exit 1）」，附复现命令 `bash scripts/api-endpoint-check.sh --check <文件>`；③ 14 条偏差表下方补一句「表内路径为 #2772 历史原文，正式单据须写完整 `/api/...` 路径」 | 规则与校验器必须同口径；否则护栏对历史单据形态零覆盖（#2946 根因），且 `TOTAL=0` 会被当成成功 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

> 本单零 Go、零前端构建，行级证据由 `scripts/verify-2946.sh` 承担；全量回归随批次波次（#2450，`type:batch`）执行。
> 若 #2450 在 `/work` 前关闭或换波，`/work` 需重新绑定看板后再跑门禁，不静默跳过。

### Workload

- Size: M
- Basis: 5 个非证据文件（实现脚本 1 + 单测 1 + fixture 1 + 证据执行器 1 + 核心文档 1）+ 5 份合同产物 + evidence.json；零 Go、零前端、零 migration、无外部依赖
- Confidence: high（缺陷已实测复现；红绿对照由 `fix^` 版本脚本直接产生，不依赖人工回忆；覆盖口径回归用 fixture 精确断言）

## Dependencies

- 无

### 13. 部署侧与后续

- 纯脚本 + 规则文档改动，无部署侧回评需求（随下一次合并生效）。
- 后续（建议另立 Issue，由 Owner 决定）：`~/.config/opencode/scripts/ops-followup.sh` 在 exit 1 分支只 grep `UNKNOWN_ENDPOINT:`，
  修后遇到 `BAD_PREFIX` 会落到兜底消息；建议该仓同步展示 `BAD_PREFIX:` 行（本仓不改跨仓脚本）。
- 后续（建议另立 Issue）：`docs/spec/api/api.md` §0 等 30 处裸路径引用是否统一改成完整路径（本单不动文档内容）。

*Model: DeepSeek V4.1 Flash 1017*

