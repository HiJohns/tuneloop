## Accepted Plan (Rev 1)

Issue: #3121 — [Bug] trunk 基线红：develop 的 scan-ascii-messages --check NEW=3（#2849 引入 3 条 user_staff 文案未登记基线）

Checks-Index: v1

## 结论与范围

本单只做一件事：把 develop 上**已经存在**的 3 条纯 ASCII 用户可见文案登记进字面量基线，使类级闸的新增计数归零、退出码回到 0（`NEW`/`NEW_ASCII` 均为 0）。

- 不翻译、不改写业务 handler 的任何 message（中文家族归 #2778 的后续批次）。
- 不改 `scripts/scan-ascii-messages.sh` 的扫描/判定行为。
- 不更新表达式基线（`docs/ops/ascii-message-expr-baseline.txt`）：本轮实测重生成会带入无关 churn，见下文「本轮实测」第 4 条。

## 本轮实测（可复现，均为只读命令）

| # | 命令 | 输出 |
|---|------|------|
| 1 | `bash scripts/scan-ascii-messages.sh --check` | `BASELINE_ROWS=707`、`CURRENT_ROWS=710`、`NEW=3`、`REMOVED=0`、`NEW_EXPR=0`、`NEW_ASCII=3`、`PARSE_ERROR=0`、exit 1；3 条 `NEW_ASCII` 全部来自 `user_staff`（`failed to derive target organization: `/`failed to resolve target organization domain`/`failed to resolve target organization domain: `） |
| 2 | `git show origin/develop:backend/handlers/user_staff.go` + `grep` | 3 条文案在 `origin/develop`（`88a77da8f`）的 1061/1560/1568 行**依然存在**，与 Issue 描述一致 |
| 3 | `sha256sum docs/ops/ascii-message-baseline.txt` vs `git show origin/develop:...` | 两侧同为 `58a2d6d5d99b229944684cf91f784187466cb3a923fab8f84eadc37eb3f0525e`（713 行 = 6 行头 + 707 条数据），说明本机复现结果对 `origin/develop` 成立 |
| 4 | 干跑重生成（`ASCII_BASELINE=tmp/... ASCII_EXPR_BASELINE=tmp/... bash scripts/scan-ascii-messages.sh --update-baseline` 后 `diff -u`） | 字面量基线：**+3 行 / −0 行**，且 3 行正是上述文案；表达式基线：工具会一并重写两份，实测带入 header 漂移（旧 6 行盲区说明 → 新 13 行）+ 删除 `backend/handlers/instrument.go` 的 `err.Error()` 行（当前扫描已无该风险表达式） |
| 5 | 终态模拟（新字面量基线 + 未改动的表达式基线再跑 `--check`） | `NEW=0`、`NEW_EXPR=0`、`PARSE_ERROR=0`、exit 0 |

**推论**：`--update-baseline` 是唯一正确的写入口（勿手改），但它同时重写表达式基线；本单必须在生成后把表达式基线回退到 `origin/develop` 版本，否则 `git diff` 会跨入第二个文件、超出本单范围（Issue 的验收明确要求「只有 1 个产品文件」）。

## 变更点（实现步骤）

### 1. 在工作树内生成并回退无关基线

1. 由 `scripts/worktree-create.sh --project tuneloop --issue 3121` 创建分支（base `origin/develop`），进入工作树根目录。
2. `bash scripts/scan-ascii-messages.sh --update-baseline`（在**工作树根**执行，工具会原子写两份基线）。
3. 立即回退表达式基线：`git restore --source=origin/develop -- docs/ops/ascii-message-expr-baseline.txt`。
4. 自检：`git diff --numstat origin/develop -- docs/ops/ascii-message-baseline.txt` 必须是 `3<TAB>0<TAB>docs/ops/ascii-message-baseline.txt`；3 条新增行必须逐字为
   - `backend/handlers/user_staff.go<TAB>failed to derive target organization: <TAB>1`
   - `backend/handlers/user_staff.go<TAB>failed to resolve target organization domain<TAB>1`
   - `backend/handlers/user_staff.go<TAB>failed to resolve target organization domain: <TAB>1`
   （`<TAB>` 为真实制表符；两处带冒号+空格的键尾空格是词条的一部分，不得 trim。）
5. **禁止** `git add` 任何业务 handler、扫描器脚本或第二份基线。

### 2. 新增证据 runner `scripts/verify-3121.sh`

约束（#3046）：首行 `#!/usr/bin/env bash`、`. scripts/verify-lib.sh`、首行产物 `verify_lib_provenance 3121`、末尾 `verify_lib_finish 3121`；不得写入 `scripts/tests/verify-runners-allowlist.txt`。`FIX_REF` 缺省取 `git log --grep="^fix(issue-3121)" -1`，取不到时 `HEAD`。四种模式各自 `tee` 到自己的产物（provenance 与 `RESULT:` 行必须落在同一文件内）：

- `r1` → `docs/evidence/3121/R1-scan-check.txt`：跑 `bash scripts/scan-ascii-messages.sh --check`，从其 stdout 解析并 `verify_lib_emit` 六个 token（`SCAN_EXIT` 取脚本 exit code；其余取对应键值）。
- `r2` → `docs/evidence/3121/R2-baseline-diff.txt`：`git diff --numstat origin/develop -- docs/ops/ascii-message-baseline.txt` 取 added/removed；再在 `git diff origin/develop -- …` 的新增行里逐条精确匹配（`grep -F` + 真实制表符）三条键，分别 emit 命中数（1/0）。
- `r3` → `docs/evidence/3121/R3-scope.txt`：产品面 diff 只统计 `backend frontend-pc frontend-mobile docs/ops docs/spec docs/cases`（排除 `docs/evidence/`、`scripts/verify-3121.sh`）；再单独统计 `backend` 与两个禁止触达文件的变更。
- `r4` → `docs/evidence/3121/R4-idempotent.txt`：把基线重生成到 `tmp/`（两个 `ASCII_*_BASELINE` 环境变量指向 `tmp/` 内文件），与已提交基线比对；再比对表达式基线与 `origin/develop` 的差异，并记录「表达式基线重生成确实有 churn」这一负例对照。

**执行顺序（关键）**：`verify_lib_finish` 会按合同对账**全部** 4 行，因此按 `r1`→`r2`→`r3`→`r4` 落盘一遍后**再跑一遍**，以第二遍的 exit code 记录证据（第一遍中先跑的模式会因后续产物未落盘而 `RESULT: FAIL`，属预期）。

### 3. 提交与证据

1. plan 落盘：`bash scripts/plan-source.sh --issue 3121 --fresh` 生成 `docs/evidence/3121/plan.md`。
2. 先提交产品改动（fix commit：只含 `docs/ops/ascii-message-baseline.txt`），再在 fix commit 之后生成 4 份产物与 `docs/evidence/3121/evidence.json`，最后跑 `pre-ready-check.sh` 落 `docs/evidence/3121/pre-ready-3121.json`。
3. `evidence.json` 每行的 `command`/`assert`/`expected`/`negative` 必须与本计划合同**逐字一致**，`dirty=false`，`commit` = fix commit。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 三条既有文案登记进字面量基线后类级闸转绿 | `docs/ops/ascii-message-baseline.txt` | `bash scripts/verify-3121.sh r1` | 修后、干净工作树、基线取自 `origin/develop` | 仓库基线文件（静态） | `SCAN_EXIT=0`、`SCAN_NEW_KEYS=0`、`SCAN_NEW_ASCII=0`、`SCAN_NEW_EXPR=0`、`SCAN_REMOVED_KEYS=0`、`SCAN_PARSE_ERR=0` | R1（`docs/evidence/3121/R1-scan-check.txt`） |
| R2 基线 diff 恰好新增 3 行、0 删除、0 计数改写，且三条键逐字命中 | `docs/ops/ascii-message-baseline.txt` | `bash scripts/verify-3121.sh r2` | 修后、相对 `origin/develop` | 仓库基线文件（静态） | `BASELINE_ADDED_LINES=3`、`BASELINE_REMOVED_LINES=0`、`BASELINE_KEY_DERIVE=1`、`BASELINE_KEY_RESOLVE_PLAIN=1`、`BASELINE_KEY_RESOLVE_WITHERR=1` | R2（`docs/evidence/3121/R2-baseline-diff.txt`） |
| R3 产品面只动 1 个文件；业务 handler 与扫描器零改动 | `scripts/verify-3121.sh` | `bash scripts/verify-3121.sh r3` | 修后、相对 `origin/develop` | 仓库范围断言（静态） | `PRODUCT_FILES_CHANGED=1`、`BACKEND_FILES_CHANGED=0`、`USER_STAFF_CHANGED_FILES=0`、`SCANNER_TOOL_CHANGED_FILES=0` | R3（`docs/evidence/3121/R3-scope.txt`） |
| R4 基线重生成幂等，且表达式基线保持在 `origin/develop` 版本 | `docs/ops/ascii-message-baseline.txt` | `bash scripts/verify-3121.sh r4` | 修后、`tmp/` 内重生成对照 | 仓库基线文件（静态） | `UPDATE_RERUN_DIFF_LINES=0`、`EXPR_BASELINE_DIFF_FILES=0`、`EXPR_RERUN_CHURN_POSITIVE=1` | R4（`docs/evidence/3121/R4-idempotent.txt`） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 修后基线文件 + 当前 `backend/handlers`、`backend/middleware` 源码树 | `scripts/scan-ascii-messages.sh --check`（类级闸的正式入口） | `docs/evidence/3121/R1-scan-check.txt`（文本，逐行 token） |
| R2 | `origin/develop` 的基线文件与修后基线文件 | `git diff --numstat origin/develop -- docs/ops/ascii-message-baseline.txt` | `docs/evidence/3121/R2-baseline-diff.txt` |
| R3 | `origin/develop` ↔ 修后 HEAD 的产品面 diff | `git diff --name-only`（限定 backend/frontend/docs 产品路径） | `docs/evidence/3121/R3-scope.txt` |
| R4 | `tmp/` 内重生成的两份基线 + 已提交的两份基线 | `scripts/scan-ascii-messages.sh --update-baseline`（`ASCII_*_BASELINE` 指向 `tmp/`） | `docs/evidence/3121/R4-idempotent.txt` |

### Assertions

- headers: 每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`。
- row count: R1 = 6 个合同 token；R2 = 5；R3 = 4；R4 = 3（逐行 `NAME=VALUE`，值取合同「期望值」列）。
- ID set: `SCAN_EXIT`、`SCAN_NEW_KEYS`、`SCAN_NEW_ASCII`、`SCAN_NEW_EXPR`、`SCAN_REMOVED_KEYS`、`SCAN_PARSE_ERR`、`BASELINE_ADDED_LINES`、`BASELINE_REMOVED_LINES`、`BASELINE_KEY_DERIVE`、`BASELINE_KEY_RESOLVE_PLAIN`、`BASELINE_KEY_RESOLVE_WITHERR`、`PRODUCT_FILES_CHANGED`、`BACKEND_FILES_CHANGED`、`USER_STAFF_CHANGED_FILES`、`SCANNER_TOOL_CHANGED_FILES`、`UPDATE_RERUN_DIFF_LINES`、`EXPR_BASELINE_DIFF_FILES`、`EXPR_RERUN_CHURN_POSITIVE`。
- language: 产物内 token 名全大写英文；值全为整数（`verify_lib_emit` 只接受 `NAME=<整数>`）。
- derived values: `SCAN_EXIT` 取扫描器 exit code；`UPD+REM` 与 `BASELINE_ADDED_LINES` 必须自洽（3+0=3）；`EXPR_RERUN_CHURN_POSITIVE` 由 `diff -q` 是否有差异推导（1=有差异）。
- provenance: `# commit=` 必须是本单 fix commit（`FIX_REF` 缺省由 `fix(issue-3121)` 提交解析），且 `dirty=false`。
- negative（必须出现的「不该发生」证据）：
  - `BASELINE_REMOVED_LINES=0` 且 `BASELINE_ADDED_LINES=3`——证明没有计数改写或误删（只有新增 3 行）。
  - `BACKEND_FILES_CHANGED=0`、`USER_STAFF_CHANGED_FILES=0`、`SCANNER_TOOL_CHANGED_FILES=0`——证明没有越界改业务代码/扫描器。
  - `EXPR_RERUN_CHURN_POSITIVE=1`——证明「回退表达式基线」不是空操作，而是真实拦下了工具带入的无关 churn。
  - `SCAN_PARSE_ERR=0`——证明不是把解析失败静默当成 0 后的假绿。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3121.sh r1` | `docs/evidence/3121/R1-scan-check.txt` | exit 0 + `verify_lib_finish` 对账通过（token 值相等） | `SCAN_EXIT=0`、`SCAN_NEW_KEYS=0`、`SCAN_NEW_ASCII=0`、`SCAN_NEW_EXPR=0`、`SCAN_REMOVED_KEYS=0`、`SCAN_PARSE_ERR=0` | 在业务 handler 里新增一条未登记基线的纯 ASCII message → `SCAN_NEW_ASCII` 非 0、`SCAN_EXIT` 非 0 → 本行必须判红 | dev |
| R2 | `bash scripts/verify-3121.sh r2` | `docs/evidence/3121/R2-baseline-diff.txt` | exit 0 + `verify_lib_finish` 对账通过 | `BASELINE_ADDED_LINES=3`、`BASELINE_REMOVED_LINES=0`、`BASELINE_KEY_DERIVE=1`、`BASELINE_KEY_RESOLVE_PLAIN=1`、`BASELINE_KEY_RESOLVE_WITHERR=1` | 若基线被改写既有行计数或删行 → `BASELINE_REMOVED_LINES` 非 0 或 `BASELINE_ADDED_LINES` 不为 3 → 本行必须判红 | dev |
| R3 | `bash scripts/verify-3121.sh r3` | `docs/evidence/3121/R3-scope.txt` | exit 0 + `verify_lib_finish` 对账通过 | `PRODUCT_FILES_CHANGED=1`、`BACKEND_FILES_CHANGED=0`、`USER_STAFF_CHANGED_FILES=0`、`SCANNER_TOOL_CHANGED_FILES=0` | 误改业务 handler（例如顺手把 ASCII 文案翻成中文）或改扫描器 → `BACKEND_FILES_CHANGED` 与 `USER_STAFF_CHANGED_FILES` 非 0 → 本行必须判红 | dev |
| R4 | `bash scripts/verify-3121.sh r4` | `docs/evidence/3121/R4-idempotent.txt` | exit 0 + `verify_lib_finish` 对账通过 | `UPDATE_RERUN_DIFF_LINES=0`、`EXPR_BASELINE_DIFF_FILES=0`、`EXPR_RERUN_CHURN_POSITIVE=1` | 只跑生成器不回退表达式基线 → `EXPR_BASELINE_DIFF_FILES` 非 0 → 本行必须判红；若回退后重生成无差异（负例对照失效）→ `EXPR_RERUN_CHURN_POSITIVE` 为 0 同样判红 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 类级闸扫描器 + 基线比对的静态判定，无页面/交互 |
| R2 | static | `git diff` 行数/逐条键匹配的静态断言 |
| R3 | static | 变更范围（`git diff --name-only`）静态断言 |
| R4 | static | 基线重生成幂等性与 diff 对照的静态断言 |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---------|---------|------------|-----------------|------------------|-----------|-----------|------------|
| `origin/develop` 上 `--check` 恒为 `NEW=3 / exit 1` | 任何基于 develop 的分支跑类级闸 | #2849 的 fix 提交只改了 handler 文案，没有同批更新字面量基线 | 该闸不在单 Issue 的本地 gate 里，合并前无人执行；基线闸只在「新增 key」时红，无人对账 | 表达式基线 `ascii-message-expr-baseline.txt` 与其它「生成物型」基线闸 | 基线数据层（不改业务代码） | 修前 `NEW=3 / exit 1` → 修后 `NEW=0 / exit 0`（R1） | 把类级闸纳入 trunk 巡检（另立 Issue） |
| 下游 Issue（#3092）的 R1 合同不可达 | 在 develop 基线跑下游验收 | 同上：基线缺行污染 trunk | 下游合同假定 trunk 是绿的，但没有任何断言保护这个前提 | 所有要求 `SCAN_CHECK_EXIT=0` 的下游合同 | 基线数据层 | 本单修后下游 R1 的 `ASCII_NEW_KEY=0` 可达 | 下游计划引用本分支基线并显式声明上游前置 |
| 基线与当前扫描集合长期漂移，无人发现 | `--update-baseline` 长期未跑 | 基线是生成物，却没有「基线==当前扫描」的 trunk 断言 | 只看 `NEW=0` 无法发现基线自身过期 | 表达式基线已实测漂移（header 旧、含 1 条已消失的风险表达式） | 基线数据层 | `UPDATE_RERUN_DIFF_LINES=0`（R4）证明字面量基线与生成物一致 | 定期重生成巡检（另立 Issue） |
| 重生成基线顺带改写无关文件 | 直接执行 `--update-baseline` | 工具一次原子写两份基线 | Issue 验收只盯字面量基线，容易漏掉第二份文件被改 | 任何后续需要改基线的单 | 工具使用约定 | R2/R3 断言产品面只有 1 个文件变化 | 计划显式写「生成后回退无关基线」步骤（本单） |
| 表达式基线 header 与生成器漂移 | 执行 `--update-baseline` | 生成器 header 已扩写（分隔符感知/盲区清单），仓库文件仍是旧 header | 无人比对 header 与生成器 | 同上 | 表达式基线文件 | `EXPR_RERUN_CHURN_POSITIVE=1`（R4）把 churn 记录为负例对照 | 单独 Issue 统一表达式基线（本单不做） |
| 把「登记基线」做成「翻译文案」 | 执行者顺手改业务 message | 两类动作同一语义域（文案与基线） | 无 diff scope 断言时极易越界 | 业务 handler 文案 | 范围断言 | `BACKEND_FILES_CHANGED=0`、`USER_STAFF_CHANGED_FILES=0`（R3） | Out of Scope + 负例（本单） |
| 基线计数改写被误当作「新增」 | 生成器重新计数 | 行格式 `file<TAB>msg<TAB>count`，计数变化表现为 1 增 1 删 | 只断言 added=3 会漏掉被删行 | 全部字面量基线行 | 断言成对 | `BASELINE_ADDED_LINES=3` 且 `BASELINE_REMOVED_LINES=0`（R2） | 断言必须成对（本单） |
| 扫描器取值解析失败被静默当成 0 | 源码出现未闭合字符串/括号 | `require_parse_ok` 只在 `PARSE_ERROR>0` 时 exit 2 | 只看 `NEW=0` 会漏 `PARSE_ERROR>0` | 表达式取值状态机 | 断言 | `SCAN_PARSE_ERR=0`（R1） | 断言必须含 `PARSE_ERROR`（本单） |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|------|------|----------|
| 类级闸判定 | `scripts/scan-ascii-messages.sh`（`--check`） | 直接执行：`NEW=3`、`NEW_EXPR=0`、`PARSE_ERROR=0`、exit 1，与 Issue 描述逐项一致 |
| 字面量基线 | `docs/ops/ascii-message-baseline.txt` | 713 行（6 行头 + 707 条）；与 `origin/develop` 版本的 sha256 相同 |
| 表达式基线 | `docs/ops/ascii-message-expr-baseline.txt` | 本单不改；`origin/develop` 版本即当前仓库版本 |
| 待登记文案 | `backend/handlers/user_staff.go`（`origin/develop`） | 1061/1560/1568 行三处，与 Issue 表格一致 |
| 基线行格式 | 基线文件头注释 | `file<TAB>message<TAB>count`，按 `(file, message)` 排序；两处键尾空格属词条本身 |

**差异核对**

- Issue 的 `BASELINE_ROWS=707 / NEW=3 / REMOVED=0 / NEW_EXPR=0 / PARSE_ERROR=0` 与本轮只读复现完全一致；不采用任何未经核对的数字。
- 干跑重生成确认：字面量基线 `+3 / −0`；表达式基线会产生无关 churn（header 重写 + 删除 1 行），已在步骤 1.3 显式回退。

**工具盲区（执行期不得假定已覆盖）**

1. 扫描范围仅 `backend/handlers` + `backend/middleware`（排除 `_test.go`），其它目录的 ASCII 文案不在本闸口径内。
2. 字面量基线只统计 `"message": "<字面量>"` 且整串不含 CJK 的形态；变量/拼接形态走表达式基线，本单不处理。
3. 表达式基线语义是「新增键或同键计数增加才红，删除/减少放行」：因此表达式基线中已消失的行**不会**让闸变红，本单据此才可安全回退它。
4. `--update-baseline` 会同时写两份基线；只看第一份文件的 diff 不能证明第二份没被改。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 只更新字面量基线，表达式基线保持 `origin/develop` 版本 | architect | 本轮实测：重生成会带入 header 漂移与 1 行删除，超出「登记 3 条缺行」范围；Issue 也明确要求只做基线缺行 | 已锁定；若执行期发现字面量基线 diff 不为 `+3/−0` → 按 plan_gap 回 Architect，不得自行扩大修改面 |
| D2 不翻译、不改写任何业务 message | architect | 中文家族收敛归 #2778 的后续批次，本单只登记既有文案 | 已锁定；执行期如需要改业务代码 → 越界，HOLD 并回 Architect |
| D3 证据形态全部为 static | architect | 本单不触碰页面、控件或渲染路径，无 UI 行为可渲染 | UI static exemption：`### Evidence Types` 已逐行标注 `static`，不适用 `render(` 形状要求 |
| D4 检查模块选择器告警登记 | architect | `select-checks.sh` 输出 `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:S`，并丢弃了 `core-doc-check.md`、`migration-audit.md` 等模块（`WARN:CHECK_CAP`） | 已登记，不静默忽略；未选中的模块按 `SKIP:CHECK_NOT_SELECTED` 处理 |
| D5 证据层文件不计入产品面 diff 计数 | architect | `docs/evidence/3121/` 与 `scripts/verify-3121.sh` 是 #3046 强制的证据层；`PRODUCT_FILES_CHANGED` 只统计 backend/frontend/docs 产品路径 | 已锁定；如审计要求「全仓 diff 只有 1 个文件」，则与 #3046 冲突，回 Architect 裁决 |
| D6 类级闸的 trunk 接线 | architect | 本单不把类级闸接入 pre-ready/gate-run（属门禁接线变更，需独立评审） | 列为 Out of Scope；如要推进另立 Issue，不在本单夹带 |

## Out of Scope

- 不翻译/改写 `user_staff`（业务 handler）里的任何 message；中文家族归 #2778 的后续批次。
- 不更新、不重排表达式基线（header 漂移与 1 行删除留给后续清理；其删除语义被闸门放行）。
- 不修改 `scripts/scan-ascii-messages.sh` 的扫描范围、基线语义或退出码。
- 不把类级闸接入 `pre-ready-check.sh` / `gate-run.sh` / trunk 巡检（另立 Issue）。
- 不承接下游 Issue 自身的实现；本单只解除其对绿色基线的阻塞。

## Dependencies

无

### Workload

- Size: S
- Basis: 1 个产品文件（基线数据）+ 1 个新证据 runner + 4 条合同行 + 证据账本；无 migration、无外部服务、无页面/交互
- Confidence: high

### Files（变更文件清单）

- `docs/ops/ascii-message-baseline.txt`
- `scripts/verify-3121.sh`
- `docs/evidence/3121/plan.md`
- `docs/evidence/3121/R1-scan-check.txt`
- `docs/evidence/3121/R2-baseline-diff.txt`
- `docs/evidence/3121/R3-scope.txt`
- `docs/evidence/3121/R4-idempotent.txt`
- `docs/evidence/3121/evidence.json`
- `docs/evidence/3121/pre-ready-3121.json`

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3121/R1-scan-check.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3121/R2-baseline-diff.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3121/R3-scope.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3121/R4-idempotent.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

*Model: DeepSeek V4.1 Flash 1017*

