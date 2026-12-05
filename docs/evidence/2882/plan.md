## Accepted Plan — #2882 S6 文档收口（Rev 3）：`api.md` §1.3 删除手写分支例外段 + §5.5.1 示例 + §14.4 口径收窄 + 闸门 baseline 终态（派生式）

**Tags**: doc
**[Core Update Required]**

**依赖**: #3028

> **Rev 3 说明（响应 `/work` 的第二个 Investigation Packet，2026-12-04，`root_cause: plan_gap`）**
>
> 反馈要点：B4 指定的 `BIND_BASELINE_FILE=<临时> bash scripts/scan-bind-code.sh --write-baseline` 在**终态为 no-op**（`live_handwritten == []` → 写盘分支不进入，`BASELINE_WRITTEN=0`，文件不产生），因此 R4 的 `BASELINE_ROWS_EQUAL_OK=1` / `BASELINE_DIFF=0` 失去可重放的生成结果。
>
> **裁定：采用 Option B（派生式终态基线），不采用 Option A（改闸门）。** 逐条处置：
>
> | 反馈 | 处置 | 本计划位置 |
> |---|---|---|
> | B4 生成路径不可执行（M6） | 改为**派生式**：行集合取 `origin/develop` 冻结基线（87 行，锚点集不变）；`class`/`code`/`line` 取自 `scan-bind-code.sh --report` 的 `OK:` 行。映射表逐字段固定，禁止粘贴 `OK:` 原文（`NO_REPORT_PASTE=1`）。派生器为本单 `scripts/verify-2882.sh` 的 `gen-baseline` 子命令 | §3 B4、§4 R4 |
> | 为什么不改闸门（Option A） | 修改 `scripts/scan-bind-code.sh`（验收工具）以适配本单，违反 acceptance-tooling independence（规则见 `prompts/instructions.md` §7.2 Step 6.5-2）；闸门能力缺口另立 **#3037**，本单不复用其未合入改动 | D8、Out of Scope |
> | R4 断言的独立性 | 语义判定仍由**闸门**承担：`--check` 必须 `SCAN_EXIT=0`，且 `BASELINE_DIFF=0` / `BASELINE_MISS=0` 由闸门把 committed 基线与实时扫描逐行比对得出（不是派生器自证）；派生器只做 `BASELINE_REGEN_DIFF=0`（确定性重放） | §4 R4、§6 G0 |
> | 负例可判定性 | 用闸门的 `BIND_BASELINE_FILE` 覆写做两条负例：删 1 行 → `BASELINE_MISS=1` / exit 1；改 1 行 class → `BASELINE_DIFF=1` | §4 R4 |
> | Rev 2 其余口径（M1–M5） | 保持不变（实测 87、产品文档残留范围、示例文案由称呼表派生、内容锚定） | §0、§4 |

> **Architect 裁定摘要**
>
> 1. 本单是 #2863 的**最后一环（S6，纯文档 + 证据执行器）**：S1 交付闸门、S2–S5 把 87 处手写绑定分支迁到 `bindmsg`，本单把「文档声明无例外」与代码实态对齐。**顺序不可倒置**：`scan-bind-code.sh --check` 未 `SCAN_EXIT=0` 之前改文档 = 把「实现有例外」写成「无例外」。
> 2. 前置只认实态：`--check` 必须 `SCAN_EXIT=0`（`VIOLATION=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`）；`status:ready` 不算满足。
> 3. 四处必须同时收口：§1.3 例外句、§5.5.1 示例、§14.4 `40001`/`40002` 两行、`docs/ops/bind-handwritten-baseline.txt` 终态快照。
> 4. 终态数字一律取**实测**，禁止写死断言希望值：`VIOLATION=0` 且 `HANDWRITTEN_OK + HANDWRITTEN_ALLOWLISTED = HANDWRITTEN_BIND_SITES`（当前 87 + 0 = 87）；Issue 正文的 `88` 已被 #2951（站点消失）取代，本计划不采用。
> 5. 本单**不改** `backend/bindmsg/bindmsg.go`（称呼表唯一 owner，`category_id` 已由 #3028 登记）、不改 `scripts/scan-bind-code.sh`（缺口见 #3037）、不改前端码表。

### 0. 现状核对（内容锚定；行号为 2026-12-04 本机实测参考，不参与断言语义）

| # | 文件 · 内容锚（grep 串） | 实测行 | 现状原文（摘录） | 处置 |
|---|---|---|---|---|
| 1 | `docs/spec/api/api.md` · `**尚未迁移到 \`bindmsg\` 的手写绑定分支**` | 43 | 「（…）是**已知存量例外**，其收敛归 #2863（本类分支不得新增，也不得自行发明第三种码）」 | **整段删除**；保留「一律 `400` + `code=40002`（**无例外**）」；追加收口说明（含闸门指标 `HANDWRITTEN_OK` / `VIOLATION` 与 `#2863` 引用） |
| 2 | `docs/spec/api/api.md` · `Field validation for 'CategoryID'` | 2016 | `{ "code": 40001, "message": "Key: 'CreateInstrumentRequest.CategoryID' Error:Field validation for 'CategoryID' failed on the 'required' tag" }  // 手写绑定分支，待 #2863 收敛为 40002 + bindmsg 文案` | 改为 `{ "code": 40002, "message": "参数不合法：分类不能为空" }`（称呼取 `bindmsg.go` 的 `category_id` 条目，实测 `backend/bindmsg/bindmsg.go:542` → `分类`）；删除「待 #2863 收敛」注释 |
| 3 | `docs/spec/api/api.md` · `未迁移到 \`bindmsg\` 的手写绑定分支现仍用本码` | 8675 | `\| 40001 \| 通用错误（**非绑定**业务校验；…未迁移到 bindmsg 的手写绑定分支现仍用本码，收敛归 #2863） \|` | 删除括注后半句，保留「`40001` 仅用于**非绑定**业务校验」 |
| 4 | `docs/spec/api/api.md` · `手写绑定分支的例外与收敛见 #2863` | 8676 | `\| 40002 \| … 无例外；#2769。手写绑定分支的例外与收敛见 #2863 \|` | 删除该句，保留「一律 `400` + `40002`，无例外」 |
| 5 | `docs/ops/bind-handwritten-baseline.txt` · 头注 `冻结基线（#2877 S1）` | 3 | 头注「冻结基线；终态 `HANDWRITTEN_OK=14`」；正文 87 行仍为迁移前 class（`VIOLATION_MIXED=23` / `VIOLATION_PURE=56` / `VIOLATION_UNHANDLED=8`）→ 闸门报 `BASELINE_DIFF=87` | 改写为**终态快照**：行集合不变（87 行锚点），class 全部 `COMPLIANT_BINDMSG`，`code`/`line` 取实测；头注改写为终态说明（见 §3 B4） |
| 6 | `scripts/scan-bind-code.sh` · `if mode != 'check' and bootstrap and not baseline_rows and live_handwritten:` | 414 | 终态 `live_handwritten == []` → 写盘分支不进入（`BASELINE_WRITTEN=0`） | **本单不改**（验收工具独立性）；缺口另立 **#3037**；本单用派生式生成（§3 B4） |
| 7 | `backend/bindmsg/bindmsg.go` · `"category_id":` | 542 | `"category_id": "分类",`（#3028 已合入） | 只读引用；本单不改 |
| 8 | `bash scripts/scan-bind-code.sh --check` 实态 | — | `HANDWRITTEN_BIND_SITES=87`、`HANDWRITTEN_OK=87`、`HANDWRITTEN_ALLOWLISTED=0`、`VIOLATION=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`SCAN_EXIT=0`（`BASELINE_DIFF=87`） | 修前绿（`BASELINE_DIFF` 不判红，仅报告）；修后 `BASELINE_DIFF=0` |

### 1. Input Truth & Tool Preflight

- **Source of truth**（三份，互不替代）：
  1. **代码实态** = `bash scripts/scan-bind-code.sh --report` 的机器输出（不是本文档、不是 Issue 正文的数字）；
  2. **称呼表** = `backend/bindmsg/bindmsg.go` 的 `bindFieldLabels`（本单只读 `category_id` 条目）；
  3. **冻结行集合** = `git show origin/develop:docs/ops/bind-handwritten-baseline.txt` 的数据行锚点（`BASE = origin/develop`，脚本内固定，不使用 `HEAD~1` 等易漂移引用）。
- **修前/修后快照**：`api-md-before.txt`（`git show origin/develop:docs/spec/api/api.md`）、`baseline-before.txt`（行集合与 class 分布）。差异只允许覆盖 §0 的 4 处锚 + baseline；`DIFF_REMOVED_LINES=4`、`DIFF_REMOVED_OUTSIDE_SCOPE=0` 由 R1 断言。
- **损坏输入拒绝**（任一命中 → `PRECONDITION_FAIL=1` 并 FAIL，**不得判绿**）：
  1. `docs/spec/api/api.md` 缺失，或 `--report` 输出缺 `HANDWRITTEN_BIND_SITES=` / `HANDWRITTEN_OK=` / `HANDWRITTEN_ALLOWLISTED=`；
  2. 冻结行集合为空或行数 ≠ 87；
  3. 冻结锚点中有任一在 `--report` 的 `OK:` 行中缺失（说明该站点不是合规态 → 前置未满足，须 HOLD）；
  4. `bindmsg.go` 无 `category_id` 条目；
  5. `scan-bind-code.sh --check` 非 0。
- **工具盲区**：
  1. `grep` 只能证明「某串不再出现 / 某串出现」，语义达标由 §6 G0 的 rubric 承担（可接受/拒绝例子已固定）；
  2. `PRODUCT_DOC_RESIDUE` 的扫描范围**只含产品文档**（`docs/spec docs/ops docs/topics docs/cases README.md`）：`docs/evidence/**` 是冻结历史产物（`docs/evidence/2769/R5-docs.txt`、本单自己的 `plan.md`），纳入会恒不为 0；
  3. `BASELINE_DIFF` 不是闸门的判红项（只在 `red_classes` 之外打印），因此本单把它作为**显式 token 断言**（`BASELINE_DIFF=0`），不允许「闸门绿即通过」；
  4. baseline 的 `line=` 列仅参考、不参与语义断言；`--check` 只比较 class 与行集合；
  5. 本单不新增文档校验器（判红口径仍由 `grep` / 闸门承担）；`gen-baseline` 是**数据派生器**，不是第二套判定。
- **确定性重放**：`gen-baseline` 必须幂等（同输入两次输出逐字节相同），由 `BASELINE_REGEN_DIFF=0` 断言。

### 2. 语义变更：被翻转 / 保持的既有断言

本单不改代码，**翻转的是文档口径与基线快照**：

| # | 断言 | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | §1.3「手写分支属已知存量例外」 | 存在例外段 | 无例外段，全量口径 + 收口说明（含闸门指标） | #2863 全部迁移完成 |
| F2 | §5.5.1 创建乐器绑定失败示例 | `40001` + validator 英文原文 | `40002` + `参数不合法：分类不能为空`（= 称呼表派生） | §1.3 + #3028 |
| F3 | §14.4 `40001` | 含「手写绑定分支现仍用本码」 | 仅「非绑定业务校验」 | §1.3 |
| F4 | §14.4 `40002` | 含「手写绑定分支的例外与收敛见 #2863」 | 「一律 `400`+`40002`，无例外」 | #2769 + #2863 |
| F5 | baseline 头注 | 「冻结基线（迁移中）；终态 `HANDWRITTEN_OK=14`」 | 「终态快照（#2882 S6）」+ 实测 `BIND_SITES`/`OK`/`ALLOWLISTED` + 「新增手写分支判红」 | S1 D4 + 本单 D2 |
| F6 | baseline 正文 class | 87 行全为 `VIOLATION_*`（`BASELINE_DIFF=87`） | 87 行全为 `COMPLIANT_BINDMSG`（`BASELINE_DIFF=0`） | 终态实测 |

### 3. 变更点（逐项，含验证方式）

- **B1 `docs/spec/api/api.md` §1.3（锚 `**尚未迁移到 \`bindmsg\` 的手写绑定分支**`）**：删除例外整句；保留 `bindmsg` 单一出口、`40002` 白名单、`40001` 仅非绑定等原句；追加一句收口说明，须含 `#2863`、闸门指标名 `HANDWRITTEN_OK` 与「无例外」口径。验证：R1。
- **B2 `docs/spec/api/api.md` §5.5.1（锚 `Field validation for 'CategoryID'`）**：示例改为 `{ "code": 40002, "message": "参数不合法：分类不能为空" }`；删除「待 #2863 收敛」注释。验证：R2。
- **B3 `docs/spec/api/api.md` §14.4（锚 `未迁移到 \`bindmsg\` 的手写绑定分支现仍用本码` / `手写绑定分支的例外与收敛见 #2863`）**：按 §0 表删除两处例外括注；`40001` 行保留「`40001` 仅用于**非绑定**业务校验」，`40002` 行保留「无例外」。验证：R3。
- **B4 `docs/ops/bind-handwritten-baseline.txt` 终态快照（派生式，替代 Rev 2 的 `--write-baseline`）**：
  1. **行集合（冻结）**：取 `git show origin/develop:docs/ops/bind-handwritten-baseline.txt` 的非注释行锚点，逐行不变（87 行，顺序按 `<file:func>` 首次出现的 `line` 升序）；
  2. **取值（实测）**：运行 `bash scripts/scan-bind-code.sh --report`，解析 `^OK: (\S+) line=(\d+) code=(\d+)$`，得到 `anchor → (line, code)`；
  3. **映射（唯一允许形式）**：`<anchor>\tCOMPLIANT_BINDMSG\tcode=<code>\tline=<line>`；`OK:` 原文不得写入基线（`NO_REPORT_PASTE=1`）；
  4. **前置自检**：冻结锚点必须全部命中 `OK:` 行；否则 `PRECONDITION_FAIL=1` 且**不写文件**；
  5. **头注改写**为终态说明（含「终态快照」、实测 `HANDWRITTEN_BIND_SITES`/`HANDWRITTEN_OK`/`HANDWRITTEN_ALLOWLISTED`/`VIOLATION`、「新增手写分支由闸门判红」，并注明生成方式与 #3037 缺口）；原 S1 的格式说明与工具盲区注释保留；
  6. 由 `bash scripts/verify-2882.sh gen-baseline` 执行（写盘是副作用，产物文件为 `docs/ops/bind-handwritten-baseline.txt`）。验证：R4。
- **B5 `scripts/verify-2882.sh`（本单证据执行器）**：子命令 `gen-baseline` / `r1` / `r2` / `r3` / `r4`；每个 `r*` 只跑本行证据、打印 `TOKEN=值`、`exit 0/1`，首行 provenance（`# build=… # commit=… # dirty=false`），末行 `RESULT: PASS|FAIL`；`r2`/`r4` 前置自检失败时打印 `PRECONDITION_FAIL=1` 并 FAIL。`r4` 内含两条**闸门负例**（覆写 `BIND_BASELINE_FILE` 指向 `tmp/` 下的变异副本，不改仓库文件）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 §1.3 例外段删除 + 全量口径 + 收口说明 | `docs/spec/api/api.md` §1.3 | `bash scripts/verify-2882.sh r1` | 修后工作树 + `git show origin/develop` 修前快照 | Markdown 文档 | `EXCEPTION_SENTENCES=0`、`NO_EXCEPTION_CLAIM=1`、`CLOSURE_REF=1`、`GATE_METRICS_NAMED=1`、`DIFF_REMOVED_LINES=4`、`DIFF_REMOVED_OUTSIDE_SCOPE=0`、`DIFF_ADDED_LINES_OK=1` | R1 |
| R2 §5.5.1 示例改 `40002` + 称呼表派生中文文案 | `docs/spec/api/api.md` §5.5.1（称呼取自称呼表，只读） | `bash scripts/verify-2882.sh r2` | 修后工作树 | Markdown 文档 | `PRECONDITION_FAIL=0`、`CREATE_INSTRUMENT_40001_EXAMPLE=0`、`CREATE_INSTRUMENT_EXAMPLE_40002=1`、`PENDING_2863_COMMENT=0`、`EXAMPLE_EQUALS_TABLE=1`、`CATEGORY_LABEL_ASCII=0` | R2 |
| R3 §14.4 两行口径收窄 | `docs/spec/api/api.md` §14.4 | `bash scripts/verify-2882.sh r3` | 修后工作树 | Markdown 文档 | `ROW_40001_BINDING_MENTION=0`、`ROW_40001_NONBINDING_CLAIM=1`、`ROW_40002_EXCEPTION_MENTION=0`、`ROW_40002_NO_EXCEPTION=1`、`ROW_COUNT_40001_40002=2` | R3 |
| R4 基线终态快照（派生）+ 闸门绿 + 产品文档无残留 | `docs/ops/bind-handwritten-baseline.txt`、闸门（S1 产物，只读） | `bash scripts/verify-2882.sh r4` | 修后工作树（含 S1–S5 迁移）+ 实时 `--report` | 仓库脚本 + 文本 | `PRECONDITION_FAIL=0`、`SCAN_EXIT=0`、`VIOLATION=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`BASELINE_DIFF=0`、`BASELINE_ROWS=87`、`HANDWRITTEN_BIND_SITES=87`、`IDENTITY_OK=1`、`BASELINE_HEADER_TERMINAL=1`、`BASELINE_CLASS_TERMINAL=1`、`BASELINE_ANCHORS_FROZEN=1`、`BASELINE_REGEN_DIFF=0`、`NO_REPORT_PASTE=1`、`PRODUCT_DOC_RESIDUE=0`、`RESIDUE_SCOPE=product-docs`、`NEG_BASELINE_MISS_RC=1`、`NEG_CLASS_DRIFT_DIFF=1` | R4 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2882.sh r1 > docs/evidence/2882/R1-section-1.3.txt` | `docs/evidence/2882/R1-section-1.3.txt` | exit 0；首行 provenance；含 `EXCEPTION_SENTENCES=0`、`NO_EXCEPTION_CLAIM=1`、`CLOSURE_REF=1`、`GATE_METRICS_NAMED=1`、`DIFF_REMOVED_LINES=4`、`DIFF_REMOVED_OUTSIDE_SCOPE=0`、`DIFF_ADDED_LINES_OK=1`；末行 `RESULT: PASS` | 7 token 全为期望值 | 例外句仍存在 → `EXCEPTION_SENTENCES>0` 行红；删了别处正文（被删行不在 4 个锚内）→ `DIFF_REMOVED_OUTSIDE_SCOPE>0` 行红；只写「已收口」但无闸门指标名 → `GATE_METRICS_NAMED=0` 行红 | dev |
| R2 | `bash scripts/verify-2882.sh r2 > docs/evidence/2882/R2-section-5.5.1.txt` | `docs/evidence/2882/R2-section-5.5.1.txt` | exit 0；首行 provenance；含 `PRECONDITION_FAIL=0`、`CREATE_INSTRUMENT_40001_EXAMPLE=0`、`CREATE_INSTRUMENT_EXAMPLE_40002=1`、`PENDING_2863_COMMENT=0`、`EXAMPLE_EQUALS_TABLE=1`、`CATEGORY_LABEL_ASCII=0`；末行 `RESULT: PASS` | 6 token 全为期望值 | 称呼表无 `category_id` 条目 → `PRECONDITION_FAIL=1` 行红（须 HOLD）；示例仍 `40001` + `Field validation` → `CREATE_INSTRUMENT_40001_EXAMPLE>0` 行红；示例手写 `category_id` 或多空格（≠ 表派生句）→ `EXAMPLE_EQUALS_TABLE=0` 行红 | dev |
| R3 | `bash scripts/verify-2882.sh r3 > docs/evidence/2882/R3-section-14.4.txt` | `docs/evidence/2882/R3-section-14.4.txt` | exit 0；首行 provenance；含 `ROW_40001_BINDING_MENTION=0`、`ROW_40001_NONBINDING_CLAIM=1`、`ROW_40002_EXCEPTION_MENTION=0`、`ROW_40002_NO_EXCEPTION=1`、`ROW_COUNT_40001_40002=2`；末行 `RESULT: PASS` | 5 token 全为期望值 | `40001` 行仍写「手写绑定分支」→ 行红；`40002` 行仍写「例外/收敛」→ 行红；两行被合并或删除 → `ROW_COUNT_40001_40002≠2` 行红 | dev |
| R4 | `bash scripts/verify-2882.sh r4 > docs/evidence/2882/R4-baseline-terminal.txt` | `docs/evidence/2882/R4-baseline-terminal.txt` | exit 0；首行 provenance；含 `PRECONDITION_FAIL=0`、`SCAN_EXIT=0`、`VIOLATION=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`BASELINE_DIFF=0`、`BASELINE_ROWS=87`、`HANDWRITTEN_BIND_SITES=87`、`IDENTITY_OK=1`、`BASELINE_HEADER_TERMINAL=1`、`BASELINE_CLASS_TERMINAL=1`、`BASELINE_ANCHORS_FROZEN=1`、`BASELINE_REGEN_DIFF=0`、`NO_REPORT_PASTE=1`、`PRODUCT_DOC_RESIDUE=0`、`RESIDUE_SCOPE=product-docs`、`NEG_BASELINE_MISS_RC=1`、`NEG_CLASS_DRIFT_DIFF=1`；末行 `RESULT: PASS` | 19 token 全为期望值 | 基线锚点集被改（增减行）→ `BASELINE_ANCHORS_FROZEN=0` 或 `BASELINE_ROWS≠87` 行红；class 未迁为 `COMPLIANT_BINDMSG` → `BASELINE_DIFF>0` 行红；把 `--report` 的 `OK:` 行原文贴进基线 → `NO_REPORT_PASTE=0` 行红；闸门负例不复现（删行不判红 / 改 class 不变 diff）→ `NEG_BASELINE_MISS_RC≠1` 或 `NEG_CLASS_DRIFT_DIFF≠1` 行红；产品文档仍写「已知存量例外」→ `PRODUCT_DOC_RESIDUE>0` 行红 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 修前快照 `git show origin/develop:docs/spec/api/api.md` + 修后工作树同文件 | `bash scripts/verify-2882.sh r1` | `docs/evidence/2882/R1-section-1.3.txt` | provenance 首行；`EXCEPTION_SENTENCES=0`（`grep -c "已知存量例外"`）、`NO_EXCEPTION_CLAIM=1`（含「无例外」）、`CLOSURE_REF=1`（含 `#2863` 收口句）、`GATE_METRICS_NAMED=1`（含 `HANDWRITTEN_OK`）、`DIFF_REMOVED_LINES=4`、`DIFF_REMOVED_OUTSIDE_SCOPE=0`、`DIFF_ADDED_LINES_OK=1`、`RESULT: PASS` | 例外句残留 → FAIL；删除/改动 §0 四锚之外的正文行 → FAIL；新增行不含任何允许标记（`无例外`/`#2863`/`收口`/`HANDWRITTEN_OK`/`40001`/`40002`/`分类不能为空`/`非绑定`）→ FAIL |
| R2 | 修后 `api.md` §5.5.1 示例行 + `backend/bindmsg/bindmsg.go` 的 `category_id` 条目（#3028） | `bash scripts/verify-2882.sh r2` | `docs/evidence/2882/R2-section-5.5.1.txt` | `PRECONDITION_FAIL=0`、`CREATE_INSTRUMENT_40001_EXAMPLE=0`、`CREATE_INSTRUMENT_EXAMPLE_40002=1`、`PENDING_2863_COMMENT=0`、`EXAMPLE_EQUALS_TABLE=1`（示例 message 恰等于 `参数不合法：` + 表条目 + `不能为空`）、`CATEGORY_LABEL_ASCII=0`、`RESULT: PASS` | 示例仍 `40001`+英文 → FAIL；示例写 `category_id` 或与表派生句不一致 → FAIL；注释仍写「待 #2863 收敛」→ FAIL；表无条目 → `PRECONDITION_FAIL=1` FAIL（不得判绿） |
| R3 | 修后 `api.md` §14.4 错误码表 `40001` / `40002` 两行 | `bash scripts/verify-2882.sh r3` | `docs/evidence/2882/R3-section-14.4.txt` | `ROW_40001_BINDING_MENTION=0`、`ROW_40001_NONBINDING_CLAIM=1`、`ROW_40002_EXCEPTION_MENTION=0`、`ROW_40002_NO_EXCEPTION=1`、`ROW_COUNT_40001_40002=2`、`RESULT: PASS` | 两行仍含例外表述 → FAIL；表结构被破坏（行数≠2）→ FAIL |
| R4 | 冻结行集合 `git show origin/develop:docs/ops/bind-handwritten-baseline.txt`（87 行）+ 实时 `bash scripts/scan-bind-code.sh --report` 的 `OK:` 行 + 两条变异副本（`tmp/` 下，删 1 行 / 改 1 行 class） | `bash scripts/verify-2882.sh r4` | `docs/evidence/2882/R4-baseline-terminal.txt` | `PRECONDITION_FAIL=0`、`SCAN_EXIT=0`、`VIOLATION=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`BASELINE_DIFF=0`（闸门把 committed 基线与实时扫描逐行比对）、`BASELINE_ROWS=87`、`HANDWRITTEN_BIND_SITES=87`、`IDENTITY_OK=1`（`OK+ALLOWLISTED==BIND_SITES`，两份实测值）、`BASELINE_HEADER_TERMINAL=1`（头注含「终态快照」）、`BASELINE_CLASS_TERMINAL=1`（87 行 class 全为 `COMPLIANT_BINDMSG`）、`BASELINE_ANCHORS_FROZEN=1`（committed 锚点集 == 冻结集）、`BASELINE_REGEN_DIFF=0`（重派生逐字节一致）、`NO_REPORT_PASTE=1`（无 `OK:` 行）、`PRODUCT_DOC_RESIDUE=0`（产品文档范围）、`RESIDUE_SCOPE=product-docs`、`NEG_BASELINE_MISS_RC=1`（删 1 行的副本 → 闸门 exit 1）、`NEG_CLASS_DRIFT_DIFF=1`（改 1 行 class 的副本 → 闸门 `BASELINE_DIFF=1`）、`RESULT: PASS` | 基线锚点集被改 → FAIL；class 未迁移 → FAIL；贴 `OK:` 原文 → FAIL；两负例任一不复现 → FAIL；`--check` 非 0 → FAIL（前置未满足须 HOLD）；产品文档仍写「已知存量例外」→ FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=<版本> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `docs(issue-2882)` 提交。
- **title/section order**：artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；`*_EXIT` / `SCAN_EXIT` token 在计数 token 之后。
- **ID set / 范围**：`DIFF_*` token 的 diff 范围固定为 `git diff origin/develop -- docs/spec/api/api.md`（baseline 的整体重写不计入该 diff）。`api.md` 被删行集合必须**恰好**是 §0 的 4 个锚（`DIFF_REMOVED_LINES=4`）；新增行数 4–8（`DIFF_ADDED_LINES_OK=1`）且每行含允许标记之一（`无例外`/`#2863`/`收口`/`HANDWRITTEN_OK`/`40001`/`40002`/`分类不能为空`/`非绑定`）；集合外改动一律 FAIL。baseline 只允许改注释块与 `class`/`code`/`line` 三列，行集合（锚点集）不得变。
- **language**：token 名全大写英文；值只允许整数 / `0|1` / 固定枚举；文档正文为用户可见中文；示例 `message` 必须含 CJK 且不含 `[A-Za-z]`。
- **derived values**：R2 示例 message 由 `bindFieldLabels` 的 `category_id` 条目派生；R4 的 `BASELINE_ROWS` / `HANDWRITTEN_BIND_SITES` / `HANDWRITTEN_OK` / `HANDWRITTEN_ALLOWLISTED` / `BASELINE_DIFF` 全部取闸门实测输出；`IDENTITY_OK` 由两份实测值计算（**不写死绝对值**）。
- **semantic rubric（R1，评审角色 = Auditor）**：通过 = 读者只读 §1.3 即可知道「绑定失败只有一个出口 + 无例外 + 有闸门持续保证 + 新增字段须登记称呼」；不通过 = 删了例外句却没有闸门指标名，或同时弱化了 `40002` 白名单说明。
- **negative**：见 G0 各行 negative 列。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §1.3（锚 `**尚未迁移到 \`bindmsg\` 的手写绑定分支**`）把未迁移手写分支写成「已知存量例外，收敛归 #2863」；§5.5.1（锚 `Field validation for 'CategoryID'`）示例为 `40001` + validator 英文原文；§14.4（`40001`/`40002` 两行）含同类例外括注 | §1.3 删除例外句、保留「一律 `400`+`40002`（无例外）」并补收口说明（闸门指标 `HANDWRITTEN_OK` / `VIOLATION`）；§5.5.1 示例改 `40002` + `参数不合法：分类不能为空`；§14.4 `40001` 收窄为「仅非绑定业务校验」、`40002` 明确「无例外」 | #2863 把 87 处手写绑定分支全部迁到 `bindmsg` 后，文档若仍声明「存在例外」即与代码实态冲突 |
| `docs/ops/bind-handwritten-baseline.txt` | S1 建立的迁移中基线（`BASELINE_DIFF=87`，头注写 `HANDWRITTEN_OK=14`） | 改写为终态快照：行集合不变，`class` 全 `COMPLIANT_BINDMSG`、`code`/`line` 取实测；头注改写为终态说明（实测 `BIND_SITES`/`OK`/`ALLOWLISTED` + 「新增手写分支由闸门判红」+ 生成方式与 #3037 缺口） | 基线是「终态参照」，不能停留在迁移中途；后续新增手写分支必须由闸门判红 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 前置只认实态：`scan-bind-code.sh --check` 必须 `SCAN_EXIT=0`；`status:ready` 不算满足 | Architect + Owner | 本计划接受即锁定 | 未满足 → `/work` HOLD（`dependency_blocked`）；先改文档后补实现 → 审计 REJECT |
| D2 终态数字取**实测**：`VIOLATION=0` 且 `HANDWRITTEN_OK + HANDWRITTEN_ALLOWLISTED == HANDWRITTEN_BIND_SITES`；**禁止**写死 88 或任何绝对值 | Architect | 本计划接受即锁定 | 写死绝对值 → `IDENTITY_OK=0` → FAIL |
| D3 §5.5.1 示例文案必须与称呼表派生值逐字一致（`分类` 来自 `bindmsg.go` 的 `category_id` 条目） | Architect | 本计划接受即锁定 | 表条目缺失 → `PRECONDITION_FAIL=1` → HOLD；写成 ASCII 或手写字段名 → `EXAMPLE_EQUALS_TABLE=0` FAIL |
| D4 只改 §0 的 4 处 api.md 行 + baseline（含头注）+ 本单证据脚本；api.md 其它章节、`bindmsg.go`、前端码表一律不动 | Architect | 本计划接受即锁定 | 越界 → `DIFF_REMOVED_OUTSIDE_SCOPE>0` 或 P6 changed-files FAIL |
| D5 不新增文档校验器：api.md 的判红口径仍由 `grep` 承担；`gen-baseline` 仅作**数据派生**（输入 = 闸门 `--report` 的 `OK:` 行 + 冻结行集合），不得参与判红 | Architect | 本计划接受即锁定 | 把派生器当判定器（自证）→ 审计 REJECT（判红必须来自闸门/grep） |
| D6 例外残留扫描范围 = 产品文档（`docs/spec docs/ops docs/topics docs/cases README.md`），`docs/evidence/**` 是冻结历史产物不参与 | Architect | 本计划接受即锁定 | 范围放宽到 `docs/` 全量 → 恒不为 0（`docs/evidence/2769/R5-docs.txt` + 本单 plan 快照） |
| D7 `HANDWRITTEN_BIND_SITES` 以闸门实测为准（#2951 后为 87）；本单不采用 Issue 正文的 88 | Architect | 本计划接受即锁定 | 用 88 → `BASELINE_ROWS` / `IDENTITY_OK` FAIL |
| D8 **不改** `scripts/scan-bind-code.sh`（验收工具；`--write-baseline` 终态 no-op 属其能力缺口，另立 **#3037**）。本单用 `gen-baseline` 派生，行集合取自 `origin/develop` 冻结基线 | Architect | 本计划接受即锁定 | 在本单改闸门 → acceptance-tooling independence REJECT；`OK:` 原文贴入基线 → `NO_REPORT_PASTE=0` FAIL |
| D9 基线行集合（锚点集）**不得变**：只允许改 `class`/`code`/`line` 与注释块 | Architect | 本计划接受即锁定 | 增减锚点 → `BASELINE_ANCHORS_FROZEN=0` / `BASELINE_ROWS≠87` FAIL（锚点漂移必须另立 Issue 处理） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2882 --summary-file docs/evidence/2882/work-summary.md --changed-files docs/evidence/2882/changed-files.txt --evidence-file docs/evidence/2882/evidence.json --report docs/evidence/2882/pre-ready-2882.json`
- 行级验证：`bash scripts/verify-2882.sh r1 r2 r3 r4`（`r1`..`r3` 只读文档；`r4` 跑闸门 3 次：主基线 + 两条 `tmp/` 变异副本，均为秒级）
- 编译冒烟：本单不改 Go 代码，不执行 `go build`（R4 以闸门 `--check` 代替）；如仓库 gate 强制要求，执行编译冒烟并登记 `BUILD_SKIPPED=doc-only`。
- 部署侧：无（纯文档 + ops 基线 + 证据脚本）。

### Workload

- Size: M
- Basis: 2 份文档（1 份核心文档 4 处 + 1 份 ops 基线快照）+ 1 个证据执行器（含 `gen-baseline` 派生与 2 条闸门负例）+ 4 条证据行；无代码、无 migration、无前端
- Confidence: high（4 处锚与称呼表条目已 `grep -n` 实测；终态数字全部由闸门 `--report` / `--check` 判定）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2882/api-md-before.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2882/baseline-before.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2882/R1-section-1.3.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2882/R2-section-5.5.1.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2882/R3-section-14.4.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2882/R4-baseline-terminal.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Files（变更文件清单）

- `docs/spec/api/api.md`
- `docs/ops/bind-handwritten-baseline.txt`
- `scripts/verify-2882.sh`
- `docs/evidence/2882/plan.md`
- `docs/evidence/2882/api-md-before.txt`
- `docs/evidence/2882/baseline-before.txt`
- `docs/evidence/2882/R1-section-1.3.txt`
- `docs/evidence/2882/R2-section-5.5.1.txt`
- `docs/evidence/2882/R3-section-14.4.txt`
- `docs/evidence/2882/R4-baseline-terminal.txt`
- `docs/evidence/2882/evidence.json`
- `docs/evidence/2882/work-summary.md`
- `docs/evidence/2882/changed-files.txt`
- `docs/evidence/2882/pre-ready-2882.json`

## 前置条件（开工自检）

1. `bash scripts/scan-bind-code.sh --check` → `SCAN_EXIT=0`（`VIOLATION=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`）。
2. `grep -qE '^\s*"category_id":\s*"[^"]+"' backend/bindmsg/bindmsg.go` → 命中（#3028 已合入）。
3. `git merge-base --is-ancestor origin/develop HEAD`，且工作树基于最新 `origin/develop`。
4. `git show origin/develop:docs/ops/bind-handwritten-baseline.txt` 的数据行 = 87 行。

任一不满足 → `/work` 以 `root_cause: dependency_blocked` HOLD，**禁止**改示例迁就或先改文档。

## Dependencies

- #2877
- #2878
- #2879
- #2880
- #2881
- #3028

## Out of Scope

- **不改 `backend/bindmsg/bindmsg.go`**（称呼表/文案模板唯一 owner；`category_id` 已由 #3028 登记）。
- **不改任何 `backend/handlers/*.go`**（迁移归 S2–S5；本单只认其实态）。
- **不改 `scripts/scan-bind-code.sh`**（S1 唯一 owner，且属验收工具；`--write-baseline` 终态 no-op 由 **#3037** 独立修复）。
- **不改前端** `errorMessages.js` / `ERROR_CODE_MAP` / `formConflict.js`。
- **不改 `docs/spec/api/api.md` 其它章节**（§1.3 的 `bindmsg` 出口描述之外的段落、400 族业务文案段、`40002` 白名单段保持原样）。
- **不新增文档校验器 / CI 挂载**（D5）。
- **不重建基线锚点集**（D9；锚点漂移另立 Issue）。
- **不重写 `docs/evidence/**` 下的历史产物**（含 `docs/evidence/2769/R5-docs.txt`）。
- **不跑全量 `go test ./...`**（#2651 批次 gate 承担，见 Gate Scope）。

*Model: DeepSeek V4.1 Flash 1017*

