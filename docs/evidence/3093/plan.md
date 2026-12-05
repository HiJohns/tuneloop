## Accepted Plan (Rev 1)

Issue: #3093 — [Debt] pin verify-2827.sh r5 冻结清单计数到 #2827 fix commit（消除随时间漂移）
Checks-Index: v1

> **Architect 裁定摘要（只读核对：`origin/develop` @ `9bc62c133`）**
>
> 1. **缺陷已复现（读源码 + 只读复算）**：`scripts/verify-2827.sh` 的 `row_r5()` 以 `scan_rows "" "$TMP/r5-rows.txt"` 调扫描器；`scan_rows()` 把空串传给 `ASCII_SCAN_ROOT`，`scripts/scan-ascii-messages.sh` 的 `SCAN_ROOT="${ASCII_SCAN_ROOT:-$ROOT}"` 因此回落到**工作树**。断言写死 `FROZEN_RECALC_UNIQUE=246` / `FROZEN_RECALC_OCC=345`，而文档 `docs/ops/ascii-message-scope.md` §2 明确「计数时点 = #2827 fix commit `427b66f09`，逐文件可复算」——脚本口径与文档口径不一致。
> 2. **两个时点的实测（复算命令见 §0）**：
>    - pin 时点 `427b66f09`：15 个冻结文件合计 **246 unique / 345 occ**（与文档 §2 逐文件表一致：`user_staff.go` 46/77、`repair_request.go` 49/67、`instrument_media.go` 34/51、`technician_profile.go` 23/28 …）；
>    - 当前 `origin/develop` 工作树：**231 unique / 327 occ** → `r5` 今天已经是红的，早于 #3091/#3092。
>    - 冻结文件在 `427b66f09..c50378aad`（文档改写计数的提交）之间**零改动**（`git diff --stat` 为空），在 `c50378aad..HEAD` 之间 8 个文件被改动（`user_staff.go` +97/−…、`repair_request.go` 27 行、`technician_profile.go` 13 行…），漂移来源确认。
> 3. **唯一实现口径 = pin 到 fix commit 快照，不重写扫描器**：`git archive <pin> backend/handlers backend/middleware | tar -x -C <tmp>` 物化只读树，以该树为 `ASCII_SCAN_ROOT` 调**同一个** `scan_rows()`；扫描器保持唯一计数权威（禁止另写一套逐文件解析，禁止改扫描器语义/基线语义）。pin 值来自常量 `427b66f09a6aeaed133529399da45719924f6ad0`（`FROZEN_PIN_COMMIT` 可覆盖，必须 `git rev-parse --verify` 成功，否则 **fail-closed**：显式 `FAIL:` + 非 0，**禁止回落工作树**）。
> 4. **不断言弱化**：`SCOPE_DOC_P2_ALL` / `SCOPE_DOC_FROZEN` / `SCOPE_DOC_ZERO_HITS` / `FROZEN_RECALC_MATCH` / `FROZEN_RECALC_UNIQUE=246` / `FROZEN_RECALC_OCC=345` 逐条保留，另加 `FROZEN_PIN_MATCH=1`（pin 身份自证）。R4 用 `PIN_ASSERT_LINES=10` 反向守护这些断言行仍在。
> 5. **r4 的时间耦合同样 pin**：`row_r4()` 的 `$new` 当前取工作树基线文件，`EXEMPT_ROWS_PRESENT=9` 因此随未来批次变化。改为 `git show <pin>:docs/ops/ascii-message-baseline.txt` 后：`BASELINE_ADDED_ROWS=0`、`removed`（实测 136，断言 ≥122）、`EXEMPT_ROWS_PRESENT=9` 全部成为不可变的历史快照。**实时「只删不增」不因此减弱**：它由 `scan-ascii-messages.sh --check`（r1 的 `SCAN_EXIT=0`）与本仓既有闸承担。
> 6. **红绿实证用「探针」而非依赖当天漂移量**：R2 在干净树上把 `backend/handlers/site.go` 的首条纯 ASCII `"message": "…"` 改成中文（该文件现有 28 条），然后 ① 回放**修前脚本**（`git show <首个 fix commit>^:scripts/verify-2827.sh`，仅把证据目录重定向到本单，断言与输入零改动）必须 `RESULT: FAIL` 且 `FROZEN_RECALC_UNIQUE != 246`；② 修后 `r5` 在同一被改动的工作树上仍 `RESULT: PASS` 且 `FROZEN_RECALC_UNIQUE=246` / `FROZEN_RECALC_OCC=345`。这样红/绿是**确定性**的，不会因为将来别家批次把工作树计数改到 246 而凭空变绿。
> 7. **证据目录重定向**：新增 `EDIR="${EVIDENCE_DIR:-docs/evidence/$ISSUE}"`，让本单可以复用 #2827 的 r4/r5 逻辑而**不覆盖** `docs/evidence/2827/` 的既有产物（默认行为不变）。
> 8. **零业务代码 / 零 API / 零 DB / 零 migration / 零前端**：只改 2 个仓内脚本（1 改 1 新）+ 4 条证据行。

### 0. 现状判定（逐条，内容锚定）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|------|------|------|
| 1 | `scripts/verify-2827.sh` → `row_r5()` 内 `scan_rows "" "$TMP/r5-rows.txt"` | 空 `ASCII_SCAN_ROOT` → 扫描器回落 `$ROOT`（工作树） | **本单改**：改为扫描 pin 快照树 |
| 2 | 同文件 `scan_rows()` | `ASCII_SCAN_ROOT="$1"` 直接透传，空值时无任何判红 | **本单不改**（r1 有意用它取「当前树」）；r5 侧改为显式传入物化树 |
| 3 | 同文件 `row_r5()` 断言块 | `token_is FROZEN_RECALC_UNIQUE 246` / `… OCC 345` / `…_MATCH 1` / `SCOPE_DOC_FROZEN 1` / `SCOPE_DOC_P2_ALL 1` / `SCOPE_DOC_ZERO_HITS 1` | **保持**（不断言弱化） |
| 4 | 同文件 `row_r4()` 的 `grep -v '^#' "$BASELINE" > "$new"` | `$new` = 工作树基线（时间耦合）；`EXEMPT_ROWS_PRESENT=9` 依赖其当前内容 | **本单改**：`$new` 取 pin 提交的基线 |
| 5 | 同文件 `EDIR="docs/evidence/$ISSUE"` | 硬编码，无法被调用方重定向 | **本单改**：`${EVIDENCE_DIR:-…}`（默认不变） |
| 6 | `docs/ops/ascii-message-scope.md` §2 | 已写「合计 246 unique / 345 occ；计数时点 = #2827 fix commit `427b66f09`」+ 15 行逐文件表 + 「扩围需新 Owner 决策」 | **本单不改**（历史时点快照）；R4 的 `SCOPE_DOC_TOUCHED=0` 守护 |
| 7 | `scripts/scan-ascii-messages.sh` | 字面量/表达式/中文前缀拼接三形态；`--update-baseline` 原子写盘 | **本单不改**（R4 的 `SCANNER_TOUCHED=0`） |
| 8 | `scripts/tests/verify-runners-use-lib`（`scripts/tests/test_verify_runners_use_lib.sh`） | 新 runner 必须 `source scripts/verify-lib.sh`；allowlist 只减不增 | **本单合规**：新增 runner source lib，allowlist 零改动（`ALLOWLIST_TOUCHED=0`） |

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 计数值时点：`docs/ops/ascii-message-scope.md` §2（`427b66f09` + 15 行逐文件表）；
  2. 计数权威工具：`scripts/scan-ascii-messages.sh`（`--update-baseline` 输出 `file<TAB>message<TAB>count`）；
  3. 冻结文件清单：`scripts/verify-2827.sh` 的 `FROZEN_FILES=( … )`（15 个）——本单不新增第二份清单，新 runner 从该块解析并断言 `FROZEN_FILES_COUNT=15`；
  4. 基线文件：`docs/ops/ascii-message-baseline.txt`（pin 提交版本 + `PREFIX_COMMIT^` 版本）；
  5. 共享 runner 约定：`scripts/verify-lib.sh`（provenance / token / `verify_lib_finish`）与 `scripts/contract-tokens.sh`。
- **只读复算（§0 数字的来源，可复现）**
  ```bash
  mkdir -p tmp/3093/tree && git archive 427b66f09 backend/handlers backend/middleware | tar -x -C tmp/3093/tree
  ASCII_SCAN_ROOT=tmp/3093/tree ASCII_BASELINE=tmp/3093/pin.txt bash scripts/scan-ascii-messages.sh --update-baseline
  # 按 FROZEN_FILES 汇总 tmp/3093/pin.txt → 246 unique / 345 occ
  ```
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect / HOLD）**
  1. `git cat-file -e 427b66f09a6aeaed133529399da45719924f6ad0^{commit}` 成功，且 `git merge-base --is-ancestor` 它到 `origin/develop` 成立；
  2. `grep -cE '^\s+token_is "?\$artifact"? FROZEN_RECALC_UNIQUE 246' scripts/verify-2827.sh` = 1（修前断言形态）；
  3. `git status --porcelain -- backend/handlers/site.go` 为空（R2 探针前置：探针文件必须干净，否则拒绝执行）；
  4. `grep -cE '"message": *"[A-Za-z]' backend/handlers/site.go` > 0（当前 28；为 0 时 R2 必须 `PROBE_APPLIED=0` 并判红，不得静默跳过）；
  5. `git show "$(git log --format=%H --reverse --grep='^fix(issue-3093)' | head -1)^:scripts/verify-2827.sh"` 可读（R2 的修前回放输入）；
  6. `test ! -f scripts/verify-3093.sh`（修前不存在）。
- **损坏输入拒绝规则（负例设计依据）**
  1. pin 提交不存在 / 不是 commit → r5 必须 `FAIL:` + 非 0，**不得**回落工作树（R2 的 `BAD_PIN_*` 三项）；
  2. `git archive` 产出的树缺 `backend/handlers` 或 `*.go` 少于 400 个 → `FAIL:`（防止空树扫描得到 0/0 却被当成"匹配"）；
  3. 探针未真正改动冻结文件（`git diff --quiet` 仍为 0）→ `PROBE_APPLIED=0` 判红；
  4. 探针后工作树计数未变化 → `LIVE_TOTAL_CHANGED=0` 判红（防"探针空转 + 断言恒真"）；
  5. 修前脚本回放未红（`RESULT: PASS` 或被跳过）→ `PREFIX_REPLAY_RED=0` 判红。
- **工具盲区（登记，逐条给替代）**
  1. **pin 的是源树、不是扫描器版本**：扫描器语义取当前版本（#2866 / #2887 / #2942 之后有演进）。因此 R1 追加交叉校验 `PINNED_BASELINE_ROWS_MATCH=1`（pin 树扫描出的数据行数 == 该提交自身基线文件的非注释行数，实测 929），扫描器语义漂移会立刻暴露；真出现语义演进时按 `root_cause: plan_gap` 回 Architect，不在本单改扫描器。
  2. **`git archive` 需要本地对象**：浅克隆/对象缺失时 r5 判红（fail-closed），不降级。
  3. **`scan_rows` 会写 `$TMP/*.raw` 与基线**：本单只用 `ASCII_BASELINE` 指向 `tmp/` 的覆盖路径，仓库基线零写入（R4 的 `BASELINE_TOUCHED=0`）。
  4. **R2 会临时改动一个 tracked 文件**：`trap` 恢复 + 收尾断言 `PROBE_RESTORED=1` / `TREE_CLEAN_AFTER=1`；`git status --porcelain` 在恢复后必须为空（仅 `tmp/` 与 untracked 证据除外）。
  5. **已知既有红（与本单无关，登记不绕过）**：`bash scripts/tests/test_verify_runners_use_lib.sh` 在当前 `origin/develop` 上报 `RUNNERS_NONCOMPLIANT=3`（`scripts/verify-2839.sh` / `verify-3042.sh` / `verify-3047.sh` 未 source lib），本单**不修改 allowlist**、不把这 3 个文件纳入范围，也不把它当成"已通过"；见 Out of Scope。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | r5 重算输入 | 工作树（HEAD 内容） | **翻转**：pin 提交 `427b66f09` 的物化树 | Issue 要求 1 + 文档 §2 |
| F2 | r5 断言的三个数值 | 246 / 345 / MATCH=1 | **保持**（数值不变，输入变为不可变快照） | Issue 验收 1 |
| F3 | r5 其余断言（P2 全集 / 冻结行数 / 零命中） | 静态文档比对，与时间无关 | **保持** | 无耦合 |
| F4 | r4 的 `$old`（pre-fix 基线） | `git show $PREFIX_COMMIT^:$BASELINE` | **保持** | 已 pin |
| F5 | r4 的 `$new`（当前基线） | 工作树文件 | **翻转**：pin 提交的基线 | Issue 要求 2 |
| F6 | r4 的 `EXEMPT_ROWS_PRESENT=9` | 依赖工作树基线内容 | **保持数值**，来源变为 pin 快照 | Issue 要求 2 |
| F7 | r1/r2/r3 行为（含 r1 的 `AFTER_*` = 当前树、`SCAN_EXIT=0` 实时闸） | 实时增量闸 | **保持**（本单不动） | 实时「只删不增」必须留在 `--check` 侧 |
| F8 | `docs/ops/ascii-message-scope.md` §2 数字 | 246 / 345 + 逐文件表 | **保持逐字不变** | Issue 要求 4 |
| F9 | 扫描器语义 / 两份基线语义 | 字面量 + 表达式 + 中文前缀 | **保持** | Issue 要求 4 |

- **被翻转的既有断言：无产品断言**（本单只动证据 runner）。新增的期望值只有 `FROZEN_PIN_MATCH=1` 与 `BASELINE_PINNED=1`，均为本单引入的身份 token，不存在"旧期望 → 新期望"的产品语义翻转。
- **必须保持的跨单断言**：`r5` 的 6 条 + `r4` 的 3 条（R4 行的 `PIN_ASSERT_LINES=10` 守护）；`docs/evidence/2827/` 的既有产物不被覆盖（`EVIDENCE_DIR` 默认不变）。

### 3. 变更点（逐文件，含验证方式）

**B1 `scripts/verify-2827.sh`（改）**
1. `EDIR="${EVIDENCE_DIR:-docs/evidence/$ISSUE}"`（默认行为不变；只影响落盘目录）。
2. 新增 pin 常量与解析（放在 `FROZEN_FILES=( … )` 之后）：
   ```bash
   # 冻结快照时点（#3093）：r5/r4 的重算输入固定到 #2827 fix commit，不随工作树漂移。
   # 文档口径：docs/ops/ascii-message-scope.md §2「计数时点 = #2827 fix commit 427b66f09」。
   FROZEN_PIN_PREFIX="427b66f09"
   FROZEN_PIN_COMMIT="${FROZEN_PIN_COMMIT:-427b66f09a6aeaed133529399da45719924f6ad0}"
   ```
3. 新增 helper（fail-closed，禁止回落工作树）：
   ```bash
   # frozen_tree <dir> — 从 $FROZEN_PIN_COMMIT 物化 backend/{handlers,middleware} 只读快照。
   frozen_tree() {
     local dir="$1" pin
     pin="$(git rev-parse --verify --quiet "${FROZEN_PIN_COMMIT}^{commit}" 2>/dev/null)" || return 1
     rm -rf "$dir" && mkdir -p "$dir" || return 1
     git archive "$pin" backend/handlers backend/middleware 2>/dev/null | tar -x -C "$dir" || return 1
     [ -d "$dir/backend/handlers" ] || return 1
     [ "$(find "$dir/backend/handlers" -maxdepth 1 -name '*.go' | wc -l)" -ge 400 ] || return 1
   }
   ```
4. `row_r5()`：把 `scan_rows "" "$TMP/r5-rows.txt"` 改为
   `frozen_tree "$TMP/frozen-tree" || { echo "FAIL: cannot materialise #2827 fix commit tree (FROZEN_PIN_COMMIT=$FROZEN_PIN_COMMIT)" >> "$artifact"; return 1; }` +
   `scan_rows "$TMP/frozen-tree" "$TMP/r5-rows.txt" || { echo "FAIL: r5 pinned scan failed" >> "$artifact"; return 1; }`；
   artifact 追加 `FROZEN_PIN_COMMIT: <40hex>`（信息行）、`FROZEN_PIN_MATCH=<1|0>`（resolved 提交以 `FROZEN_PIN_PREFIX` 开头）；
   断言追加 `token_is "$artifact" FROZEN_PIN_MATCH 1 || return 1`（原有 6 条全部保留）。
5. `row_r4()`：`$new` 改为
   `git show "$FROZEN_PIN_COMMIT:$BASELINE" 2>/dev/null | grep -v '^#' > "$new" || { echo "FAIL: cannot read baseline at FROZEN_PIN_COMMIT" >> "$artifact"; return 1; }`；
   artifact 追加 `BASELINE_PINNED=1`；断言保持 `BASELINE_ADDED_ROWS=0` / `removed >= 122` / `EXEMPT_ROWS_PRESENT=9`。

验证：R1（干净树 r5 绿 + pin 身份）、R2（解耦负例 + 修前回放红 + 坏 pin fail-closed）、R3（r4 pin 后绿）。

**B2 `scripts/verify-3093.sh`（新增，`source scripts/verify-lib.sh`，首行 provenance，末行 `verify_lib_finish 3093`）**
- `r1`（干净树）：`EVIDENCE_DIR=docs/evidence/3093/clean bash scripts/verify-2827.sh r5` → 采集 `R5_EXIT`、`FROZEN_RECALC_UNIQUE`、`FROZEN_RECALC_OCC`、`FROZEN_RECALC_MATCH`、`SCOPE_DOC_FROZEN`、`FROZEN_PIN_MATCH`；并交叉校验 pin 树扫描数据行数 == `git show <pin>:docs/ops/ascii-message-baseline.txt` 非注释行数（`PINNED_BASELINE_ROWS_MATCH`）。
- `r2`（解耦负例 + 红绿 + fail-closed）：
  1. 前置：`git status --porcelain -- backend/handlers/site.go` 为空，否则 `PRECONDITION_FAIL` 判红；
  2. 探针前工作树扫描（`ASCII_SCAN_ROOT=""`、`ASCII_BASELINE=tmp/…`）→ 15 文件 `(unique,occ)` 记为 before；
  3. 用 `python3` 把 `site.go` 首条纯 ASCII `"message": "…"` 的字面量改为中文（只改字符串内容，保持 Go 语法有效）→ `git diff --quiet` 必须为假（`PROBE_APPLIED=1`）；
  4. 探针后工作树扫描 → `(unique,occ)` 必须变化（`LIVE_TOTAL_CHANGED=1`）；
  5. 修前脚本回放：`git show "$(首个 fix commit)^:scripts/verify-2827.sh" > scripts/.prefix-2827-3093.sh`，仅 `sed` 把 `EDIR=` 重定向到 `docs/evidence/3093/prefix-red`（断言/输入零改动），执行 `r5` → 必须 `RESULT: FAIL` 且 `FROZEN_RECALC_UNIQUE != 246`；
  6. 修后 `r5`（同一被改动工作树）：`EVIDENCE_DIR=docs/evidence/3093/negative bash scripts/verify-2827.sh r5` → 必须 `PASS` 且 `246 / 345` 与 r1 完全一致；
  7. 恢复探针文件（`cp` 备份回写）+ 断言 `TREE_CLEAN_AFTER=1`；
  8. fail-closed：`FROZEN_PIN_COMMIT` 置为 40 个 `0`、`EVIDENCE_DIR=docs/evidence/3093/failclosed bash scripts/verify-2827.sh r5` → 必须非 0、artifact 含 `FAIL:`、且**不含** `RESULT: PASS`。
- `r3`（r4 pin）：`EVIDENCE_DIR=docs/evidence/3093/baseline-pin bash scripts/verify-2827.sh r4` → `R4_EXIT=0`、`EXEMPT_ROWS_PRESENT=9`、`BASELINE_ADDED_ROWS=0`、`BASELINE_PINNED=1`，并解析 `BASELINE_REMOVED_ROWS` ≥ 122。
- `r4`（输入未动 + 断言强度 + 合规）：以 `BASE="$(git merge-base origin/develop HEAD)"` 逐个断言 `SCOPE_DOC_TOUCHED=0` / `BASELINE_TOUCHED=0`（含 expr 基线）/ `SCANNER_TOUCHED=0` / `ALLOWLIST_TOUCHED=0`；`PIN_ASSERT_LINES=10`（10 条必须存在的断言行，见 §5 负例）；`NEW_RUNNER_SOURCES_LIB=1`；`DOC_PIN_PREFIX=1`（scope 文档仍含 `427b66f09`）。
- 产物生成顺序：4 条行先各跑一次（此时其余产物可能尚未落盘 → 末尾 `RESULT: FAIL` 属预期），再各跑一次 → 4 份产物均为 `RESULT: PASS`。重命令（无 go/npm）不经 `heavy-run`；两次工作树扫描 + 两次 r5 合计约 1–2 分钟。

验证：R1–R4 各自产物。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 干净树上 `r5` 绿：重算输入 = `427b66f09` 快照，三数值不变，pin 身份自证，pin 树扫描行数 == 该提交基线行数 | `scripts/verify-2827.sh`、`scripts/verify-3093.sh`、`docs/ops/ascii-message-scope.md` | `bash scripts/verify-3093.sh r1` | 干净树（fix commit）；`FROZEN_PIN_COMMIT` 默认 = `427b66f09a6…` | 仓库脚本（无平台分支） | `PIN_R5_EXIT=0`、`FROZEN_PIN_MATCH=1`、`FROZEN_RECALC_UNIQUE=246`、`FROZEN_RECALC_OCC=345`、`FROZEN_RECALC_MATCH=1`、`SCOPE_DOC_FROZEN=1`、`PINNED_BASELINE_ROWS_MATCH=1` | `docs/evidence/3093/R1-pinned-clean.txt` |
| R2 解耦负例：改动冻结文件后工作树计数变化、修前脚本回放红、修后 `r5` 数值不变；坏 pin 必须 fail-closed 且不回落工作树 | `scripts/verify-2827.sh`、`scripts/verify-3093.sh`、`backend/handlers/site.go`（探针，临时改动后恢复） | `bash scripts/verify-3093.sh r2` | 探针态（`site.go` 一条 ASCII message 改中文）；bad-pin 态（`FROZEN_PIN_COMMIT` 置为 40 个 `0`） | 仓库脚本（无平台分支） | `PROBE_APPLIED=1`、`LIVE_TOTAL_CHANGED=1`、`PREFIX_REPLAY_EXIT=1`、`PREFIX_REPLAY_RED=1`、`PREFIX_UNIQUE_NE_246=1`、`PINNED_UNDER_PROBE_EXIT=0`、`PINNED_UNCHANGED=1`、`PROBE_RESTORED=1`、`TREE_CLEAN_AFTER=1`、`BAD_PIN_EXIT=1`、`BAD_PIN_FAILCLOSED=1`、`BAD_PIN_FALLBACK=0` | `docs/evidence/3093/R2-decoupling-negative.txt` |
| R3 `r4` 基线 pin：`$new` 取 `427b66f09` 基线后 `EXEMPT_ROWS_PRESENT=9` / `BASELINE_ADDED_ROWS=0` / `removed ≥ 122` 全绿 | `scripts/verify-2827.sh`、`docs/ops/ascii-message-baseline.txt` | `bash scripts/verify-3093.sh r3` | 干净树（fix commit）；pin = `427b66f09` | 仓库脚本（无平台分支） | `R4_EXIT=0`、`EXEMPT_ROWS_PRESENT=9`、`BASELINE_ADDED_ROWS=0`、`BASELINE_PINNED=1`、`BASELINE_REMOVED_MIN_OK=1` | `docs/evidence/3093/R3-baseline-pin.txt` |
| R4 输入与验收强度未受影响：scope 文档 / 两份基线 / 扫描器 / runner allowlist 均未被本单改动；10 条既有断言仍在；新 runner source lib；文档 pin 前缀仍在 | `scripts/verify-2827.sh`、`scripts/verify-3093.sh`、`docs/ops/ascii-message-scope.md`、`docs/ops/ascii-message-baseline.txt`、`scripts/scan-ascii-messages.sh`、`scripts/tests/verify-runners-allowlist.txt` | `bash scripts/verify-3093.sh r4` | 干净树；`BASE = git merge-base origin/develop HEAD` | 仓库脚本（无平台分支） | `SCOPE_DOC_TOUCHED=0`、`BASELINE_TOUCHED=0`、`SCANNER_TOUCHED=0`、`ALLOWLIST_TOUCHED=0`、`PIN_ASSERT_LINES=10`、`NEW_RUNNER_SOURCES_LIB=1`、`DOC_PIN_PREFIX=1` | `docs/evidence/3093/R4-inputs-untouched.txt` |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3093.sh r1 > docs/evidence/3093/R1-pinned-clean.txt` | `docs/evidence/3093/R1-pinned-clean.txt` | exit 0；首行 provenance；含 `PIN_R5_EXIT=0`、`FROZEN_PIN_MATCH=1`、`FROZEN_RECALC_UNIQUE=246`、`FROZEN_RECALC_OCC=345`、`FROZEN_RECALC_MATCH=1`、`SCOPE_DOC_FROZEN=1`、`PINNED_BASELINE_ROWS_MATCH=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | 仍扫描工作树（`scan_rows ""`）→ 修前漂移态下 `FROZEN_RECALC_UNIQUE` 变 231（≠246）且 `FROZEN_RECALC_MATCH` 变 0；pin 提交写错但 `git archive` 成功 → `FROZEN_PIN_MATCH` 变 0；`git archive` 空树 → r5 `FAIL:` 且 `PIN_R5_EXIT` 非 0；扫描器语义漂移 → `PINNED_BASELINE_ROWS_MATCH` 变 0；文档被改动 → `SCOPE_DOC_FROZEN` 变 0 | dev |
| R2 | `bash scripts/verify-3093.sh r2 > docs/evidence/3093/R2-decoupling-negative.txt` | `docs/evidence/3093/R2-decoupling-negative.txt` | exit 0；首行 provenance；含 `PROBE_APPLIED=1`、`LIVE_TOTAL_CHANGED=1`、`PREFIX_REPLAY_EXIT=1`、`PREFIX_REPLAY_RED=1`、`PREFIX_UNIQUE_NE_246=1`、`PINNED_UNDER_PROBE_EXIT=0`、`PINNED_UNCHANGED=1`、`PROBE_RESTORED=1`、`TREE_CLEAN_AFTER=1`、`BAD_PIN_EXIT=1`、`BAD_PIN_FAILCLOSED=1`、`BAD_PIN_FALLBACK=0`；末行 `RESULT: PASS` | 12 个 token 全为期望值 | 探针未生效（`site.go` 无纯 ASCII message）→ `PROBE_APPLIED` 变 0；探针改了非冻结文件 → `LIVE_TOTAL_CHANGED` 变 0；修复被回退（r5 仍扫工作树）→ `PREFIX_REPLAY_RED` 变 0（旧脚本在探针态反而 PASS 是不可能的）/`PINNED_UNCHANGED` 变 0；pin 失效时静默回落工作树 → `BAD_PIN_FAILCLOSED` 变 0 且 `BAD_PIN_FALLBACK` 变 1；恢复失败 → `PROBE_RESTORED`/`TREE_CLEAN_AFTER` 变 0 | dev |
| R3 | `bash scripts/verify-3093.sh r3 > docs/evidence/3093/R3-baseline-pin.txt` | `docs/evidence/3093/R3-baseline-pin.txt` | exit 0；首行 provenance；含 `R4_EXIT=0`、`EXEMPT_ROWS_PRESENT=9`、`BASELINE_ADDED_ROWS=0`、`BASELINE_PINNED=1`、`BASELINE_REMOVED_MIN_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | `$new` 仍取工作树基线且未来批次删掉任一豁免键 → `EXEMPT_ROWS_PRESENT` < 9；pin 后 `removed` 实测 136 < 122 → `BASELINE_REMOVED_MIN_OK` 变 0；基线在 pin 提交里新增行 → `BASELINE_ADDED_ROWS` 非 0；未真正 pin（`BASELINE_PINNED` 未置 1）→ `BASELINE_PINNED` 变 0 | dev |
| R4 | `bash scripts/verify-3093.sh r4 > docs/evidence/3093/R4-inputs-untouched.txt` | `docs/evidence/3093/R4-inputs-untouched.txt` | exit 0；首行 provenance；含 `SCOPE_DOC_TOUCHED=0`、`BASELINE_TOUCHED=0`、`SCANNER_TOUCHED=0`、`ALLOWLIST_TOUCHED=0`、`PIN_ASSERT_LINES=10`、`NEW_RUNNER_SOURCES_LIB=1`、`DOC_PIN_PREFIX=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | 顺手改 §2 数字 → `SCOPE_DOC_TOUCHED` 变 1；改扫描器/基线语义 → `SCANNER_TOUCHED`/`BASELINE_TOUCHED` 变 1；通过扩 allowlist 绕过 runner 守卫 → `ALLOWLIST_TOUCHED` 变 1；删弱任一断言（如把 246 改成 231）→ `PIN_ASSERT_LINES` < 10；新 runner 未 source lib → `NEW_RUNNER_SOURCES_LIB` 变 0；文档 pin 前缀被改 → `DOC_PIN_PREFIX` 变 0 | dev |

`PIN_ASSERT_LINES=10` 的判定集合（逐条以正则匹配 `scripts/verify-2827.sh`，缺一即扣减）：`token_is` × 6（`SCOPE_DOC_P2_ALL 1`、`SCOPE_DOC_FROZEN 1`、`SCOPE_DOC_ZERO_HITS 1`、`FROZEN_RECALC_MATCH 1`、`FROZEN_RECALC_UNIQUE 246`、`FROZEN_RECALC_OCC 345`）+ 新增 `FROZEN_PIN_MATCH 1` + `BASELINE_ADDED_ROWS 0` + `EXEMPT_ROWS_PRESENT 9` + r4 的 `removed` ≥ 122 数值守卫 = 10。

### 6. Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 脚本执行产物 + 数值断言（非 UI；无渲染面） |
| R2 | static | 脚本执行产物 + 探针/回放/恢复断言（非 UI） |
| R3 | static | 脚本执行产物 + 基线快照断言（非 UI） |
| R4 | static | `git diff` 派生断言 + 源码断言行计数（非 UI） |

### 7. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `FROZEN_PIN_COMMIT=427b66f09a6aeaed133529399da45719924f6ad0`；`FROZEN_FILES` 15 项（从 `scripts/verify-2827.sh` 解析，断言 15）；`docs/ops/ascii-message-scope.md` §2 的 15 行逐文件表 | `bash scripts/verify-3093.sh r1`（内部 `EVIDENCE_DIR=docs/evidence/3093/clean bash scripts/verify-2827.sh r5`） | `docs/evidence/3093/R1-pinned-clean.txt`（辅助：`docs/evidence/3093/clean/R5-scope-doc.txt`） | `r5` exit 0；`FROZEN_RECALC_UNIQUE=246`、`FROZEN_RECALC_OCC=345`、`FROZEN_RECALC_MATCH=1`（逐文件与文档一致）、`SCOPE_DOC_FROZEN=1`、`SCOPE_DOC_P2_ALL=1`、`FROZEN_PIN_MATCH=1`；pin 树扫描数据行数 == pin 提交基线非注释行数（929） | 恢复 `scan_rows ""` → 231/327 且 MATCH=0；pin 前缀不匹配 → `FROZEN_PIN_MATCH=0`；空树 → `FAIL:`；删 §2 某行 → `SCOPE_DOC_FROZEN=0` |
| R2 | 探针：`backend/handlers/site.go` 首条纯 ASCII `"message": "…"` 字面量改为中文（保持 Go 语法有效）；工作树其余部分干净；修前脚本 = `git show <首个 fix commit>^:scripts/verify-2827.sh`（仅 `EDIR=` 重定向）；坏 pin = 40 个 `0` | `bash scripts/verify-3093.sh r2` | `docs/evidence/3093/R2-decoupling-negative.txt`（辅助：`docs/evidence/3093/negative/R5-scope-doc.txt`、`docs/evidence/3093/prefix-red/R5-scope-doc.txt`、`docs/evidence/3093/failclosed/R5-scope-doc.txt`） | 探针生效（`PROBE_APPLIED=1` + 工作树 15 文件 `(unique,occ)` 变化）；修前回放 `RESULT: FAIL` 且 `FROZEN_RECALC_UNIQUE != 246`；修后同一工作树 `PASS` 且 `246/345` 与 R1 完全一致；恢复后 `git status --porcelain -- backend/handlers/site.go` 为空；坏 pin → 非 0 + `FAIL:` + 无 `RESULT: PASS` | 修复未落地（r5 仍扫工作树）→ 修后值随探针改变（`PINNED_UNCHANGED=0`）；pin 失效静默回落 → `BAD_PIN_FALLBACK=1`；探针空转 → `LIVE_TOTAL_CHANGED=0`；未恢复 → `TREE_CLEAN_AFTER=0` |
| R3 | `$old = git show <首个 fix commit>^:docs/ops/ascii-message-baseline.txt`；`$new = git show 427b66f09:docs/ops/ascii-message-baseline.txt`；9 个 L1 豁免键 | `bash scripts/verify-3093.sh r3`（内部 `EVIDENCE_DIR=docs/evidence/3093/baseline-pin bash scripts/verify-2827.sh r4`） | `docs/evidence/3093/R3-baseline-pin.txt`（辅助：`docs/evidence/3093/baseline-pin/R4-baseline.txt`） | `BASELINE_ADDED_ROWS=0`；`removed` 实测 136 ≥ 122；`EXEMPT_ROWS_PRESENT=9`（等于 pin 快照的 9 个豁免键）；`BASELINE_PINNED=1` | `$new` 仍取工作树 → 未来删豁免键即 <9；pin 拿错提交（如 `PREFIX_COMMIT^`）→ `BASELINE_ADDED_ROWS` 非 0 |
| R4 | `BASE = git merge-base origin/develop HEAD`；本单 fix commit 的变更集合；`scripts/verify-2827.sh` 的 10 条断言行；`scripts/verify-3093.sh` 的 lib source 行；scope 文档的 `427b66f09` | `bash scripts/verify-3093.sh r4` | `docs/evidence/3093/R4-inputs-untouched.txt` | 4 个"未触碰"计数为 0；`PIN_ASSERT_LINES=10`；`NEW_RUNNER_SOURCES_LIB=1`；`DOC_PIN_PREFIX=1` | 改 §2 数字/扫描器/基线/allowlist → 对应计数变 1；删弱断言 → `PIN_ASSERT_LINES` < 10；新 runner 未 source lib → `NEW_RUNNER_SOURCES_LIB=0` |

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3093/R1-pinned-clean.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3093/R2-decoupling-negative.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3093/R3-baseline-pin.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3093/R4-inputs-untouched.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3093/pre-ready-3093.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3093/evidence.json`：`schema_version=1`、`issue=3093`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md`（selector 唯一返回的三个模块）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **pin 值为常量** `427b66f09a6aeaed133529399da45719924f6ad0`（`FROZEN_PIN_COMMIT` 环境变量可覆盖用于负例）；解析失败必须 **fail-closed**，禁止回落工作树 | Issue 要求 1 + 文档 §2「计数时点」 |
| D2 | **不新写第二套计数逻辑**：复用 `scan_rows()` + 权威扫描器，只换 `ASCII_SCAN_ROOT` 为 `git archive` 物化树 | 「同一语义一个 owner」+ Issue 要求 4 |
| D3 | **r4 的 `$new` 一并 pin**；实时「只删不增」留给 `scan-ascii-messages.sh --check`（r1 `SCAN_EXIT=0`）。因此 r4 是**历史快照断言**，不是实时闸 | Issue 要求 2；避免 9 键/新增行两类未来漂移 |
| D4 | **不断言弱化**：r5 的 6 条、r4 的 3 条断言逐条保留；新增 `FROZEN_PIN_MATCH` / `BASELINE_PINNED` 只是身份 token | Issue 要求 1「不断言弱化」；R4 的 `PIN_ASSERT_LINES=10` 守护 |
| D5 | **残余耦合（登记）**：pin 的是源树，扫描器语义取当前版本。R1 以「pin 树扫描行数 == 该提交基线数据行数」交叉校验；语义演进导致不一致时按 `plan_gap` 回 Architect | 本计划锁定 |
| D6 | **口径权威**：`target_semantics` = pin 提交 `427b66f09` 的 246/345（唯一进正向断言）；`historical_baseline` = 工作树/HEAD 的计数（如今天 231/327，随批次漂移），只用于 R2 负例证明漂移 | 本计划锁定（避免两套口径混用） |
| D7 | **红绿实证形态**：R2 用探针 + 修前脚本回放，红/绿均为确定性，不依赖"当天漂移量 231" | 本计划锁定（避免新引入时间耦合） |
| D8 | **`EVIDENCE_DIR` 只改落盘目录**：默认 `docs/evidence/2827` 不变；本单用它避免覆盖 #2827 的既有产物 | 跨单产物隔离 |
| D9 | **selector 告警登记**：`WARN:CHECK_UNKNOWN_TAG status:todo` / `debt` / `script` / `baseline` 均为非检查模块标签（选择器已返回 baseline 三件套）；未选中模块以 `SKIP:CHECK_NOT_SELECTED` 记录，不静默忽略 | checks index 规则 |
| D10 | **无 UI 行**：本单不触碰前端，`UI static exemption` 不适用；Evidence Types 全 `static` | 本计划锁定 |
| D11 | **不写本机状态**：计划内所有路径/提交/数值均可由 `git show` / `git archive` 复现，不含单机目录、进程或私有脚本 | AGENTS.md 禁令 |

### 10. Out of Scope

- **不改** `docs/ops/ascii-message-scope.md`（§2 数字是历史时点快照，Owner 已定口径）；不改 `docs/ops/ascii-message-baseline.txt` / `docs/ops/ascii-message-expr-baseline.txt`。
- **不改** `scripts/scan-ascii-messages.sh` 的任何语义（三形态识别、`--check` 判据、`--update-baseline` 写盘语义）。
- **不改** `scripts/verify-2827.sh` 的 `r1` / `r2` / `r3`：r1 的 `AFTER_NON_EXEMPT_*` 与 `SCAN_EXIT` 是**当前树**实时闸，必须留在实时侧；r1 的 `BEFORE_*` 已 pin 到 `PREFIX_COMMIT^`，无漂移。
- **不改** `docs/evidence/2827/` 的既有产物（`EVIDENCE_DIR` 默认不变）。
- **不修** 既有红 `scripts/tests/test_verify_runners_use_lib.sh`（`RUNNERS_NONCOMPLIANT=3`：`scripts/verify-2839.sh` / `scripts/verify-3042.sh` / `scripts/verify-3047.sh` 未 source lib）：既不在 allowlist 里删条目，也不把三个文件纳入本单；已登记，由 Owner 决定是否另立 Follow-up Issue。
- **不做** 冻结清单本身的收敛（15 个文件的英文文案仍冻结，扩围需新 Owner 决策）。
- **不跑** 全量套件：仓库根无 `go.mod` / `package.json`，全量 gate 不适用；本单只跑 4 条证据行 + `bash -n` 语法检查 + `scripts/tests/test_contract_tokens.sh`。
- **不创建** worktree / 不部署：纯仓内脚本与证据。

### 11. Files（变更文件清单）

- `scripts/verify-2827.sh`（rd4/r5 pin + `EVIDENCE_DIR` 重定向 + `frozen_tree()`）
- `scripts/verify-3093.sh`（新增：r1–r4 证据生成器，`source scripts/verify-lib.sh`）
- `docs/evidence/3093/plan.md`（本计划存档）
- `docs/evidence/3093/R1-pinned-clean.txt`
- `docs/evidence/3093/R2-decoupling-negative.txt`
- `docs/evidence/3093/R3-baseline-pin.txt`
- `docs/evidence/3093/R4-inputs-untouched.txt`
- `docs/evidence/3093/clean/R5-scope-doc.txt`（R1 的 r5 产物，`EVIDENCE_DIR` 重定向）
- `docs/evidence/3093/negative/R5-scope-doc.txt`（R2 探针态 r5 产物）
- `docs/evidence/3093/prefix-red/R5-scope-doc.txt`（R2 修前脚本回放的红证据）
- `docs/evidence/3093/failclosed/R5-scope-doc.txt`（R2 坏 pin 的 fail-closed 证据）
- `docs/evidence/3093/baseline-pin/R4-baseline.txt`（R3 的 r4 产物）
- `docs/evidence/3093/evidence.json`
- `docs/evidence/3093/changed-files.txt`
- `docs/evidence/3093/work-summary.md`
- `docs/evidence/3093/pre-ready-3093.json`

只读引用（本单**不修改**，仅被矩阵行引用为输入/守卫对象）：

- `docs/ops/ascii-message-scope.md`（§2 时点口径与 15 行冻结表）
- `docs/ops/ascii-message-baseline.txt`（pin 提交版本与 pre-fix 版本比对）
- `scripts/scan-ascii-messages.sh`（唯一计数权威，语义不改）
- `scripts/tests/verify-runners-allowlist.txt`（冻结清单，只减不增，本单零改动）
- `backend/handlers/site.go`（R2 探针文件，临时改动后由 runner 恢复）

### Dependencies

- 无（不改业务契约，不依赖其他 Issue；pin 提交 `427b66f09` 已在 `origin/develop` 历史中，`git merge-base --is-ancestor` 已验证）。

### Gate

- 行级：`bash scripts/verify-3093.sh r1|r2|r3|r4`（4 条产物；先生成一轮再重跑一轮以获得全绿，见 §3 B2）。
- 语料一致性：`bash scripts/contract-tokens.sh --plan docs/evidence/3093/plan.md --issue 3093 --verify`。
- 语法/守卫：`bash -n scripts/verify-2827.sh`、`bash -n scripts/verify-3093.sh`、`bash scripts/tests/test_contract_tokens.sh`。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3093 --summary-file docs/evidence/3093/work-summary.md --changed-files docs/evidence/3093/changed-files.txt --evidence-file docs/evidence/3093/evidence.json --report docs/evidence/3093/pre-ready-3093.json --affected-cmd "bash -n scripts/verify-2827.sh && bash -n scripts/verify-3093.sh" --affected-cmd "bash scripts/tests/test_contract_tokens.sh"`
- 全量：仓库根无 `go.mod` / `package.json` → P5「full gate not applicable」；本单不触碰 Go/前端源码。

### Workload

- Size: M
- Basis: 2 个实现文件（1 改 1 新）+ 4 条证据行 + 5 份辅助产物；零 migration / 零 API / 零 DB / 零前端 / 零跨仓依赖；单行运行时长 < 2 分钟。
- Confidence: high（pin 时点 246/345 已在本机只读复算，与文档 §2 逐文件一致；解耦负例与 fail-closed 均由同一 runner 可判定；runner 形态沿用 `scripts/verify-3081.sh` / `verify-lib.sh` 既有先例）。

*Model: DeepSeek V4.1 Flash 1017*

