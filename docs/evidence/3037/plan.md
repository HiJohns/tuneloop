## Accepted Plan — #3037（Rev 1）`scan-bind-code.sh --write-baseline` 支持终态快照再生成（+ `--rebuild-anchors` + self-test 夹具）

**Tags**: code:bash
**依赖**: 无

> **Architect 裁定摘要**
>
> 1. 问题属实：落盘分支 `if mode != 'check' and bootstrap and not baseline_rows and live_handwritten:` 只在「**还没有基线文件** 且 **仍有未迁移站点**」时生效。S2–S5 迁移完成后 `live_handwritten == []`，该分支恒不进入（`BASELINE_WRITTEN=0`），**没有任何受支持的终态再生成路径**。
> 2. 本单只改一个脚本：`scripts/scan-bind-code.sh`。这是**脚本 owner 单**（S1=#2877 的产物），因此允许改闸门；但**判红口径一个字都不改**（`VIOLATION` / `BASELINE_MISS` / `HANDWRITTEN_NEW` / `UNRESOLVED` / `ANCHOR_MISS` 语义、退出码 0/1/2、既有 token 名称与取值全部保持）。
> 3. 默认**不吸收锚点漂移**：终态再生成只改 `class`/`code`/`line` 三列，**行集合（锚点集）保持不变**；锚点集需要重建时必须显式 `--rebuild-anchors`，否则 `BASELINE_WRITTEN=0` 且 `--check` 维持 `BASELINE_MISS`/`HANDWRITTEN_NEW` 判红。
> 4. 头注模板里的硬编码 `88` / `HANDWRITTEN_OK=88`（S1 时点数字，已被 #2951 的「站点消失」变成 87）改为**由本次写入的行与实测指标派生**，禁止写死绝对值。
> 5. 本单**不改** `docs/ops/bind-handwritten-baseline.txt` 本身（终态快照由 #2882 交付），**不改** 任何 `backend/handlers/*.go`，**不改** `backend/bindmsg`。

### 0. 现状核对（`origin/develop` @ 2026-12-04，只读）

| # | 位置 | 现状 | 处置 |
|---|---|---|---|
| 1 | `scripts/scan-bind-code.sh` 落盘分支 | `if mode != 'check' and bootstrap and not baseline_rows and live_handwritten:` → 终态 `live_handwritten == []`，`BASELINE_WRITTEN=0`，文件不产生 | 新增 `terminal` 写盘分支（行集合不变，列取实测） |
| 2 | 同上，头注模板 | 硬编码 `# 冻结基线（#2877 S1）；终态 HANDWRITTEN_OK=88` | 改为按本次写入结果派生（`BIND_SITES` / `OK` / `ALLOWLISTED`），不再写死 |
| 3 | 同上，`live_handwritten` 只含 `VIOLATION_*` | 锚点漂移（`baseline_missing` / `handwritten_new`）没有显式重建入口 | 新增 `--rebuild-anchors`（仅 `--write-baseline` 可用） |
| 4 | `scripts/scan-bind-code.sh --self-test` | 8 个夹具（pure/clean/mixed/discard/reversed/falseattach/exitcode/allclean），无「终态重写」「漂移不写」「显式重建」夹具 | 新增 3 个夹具 + 对应 token（既有 token 不变） |
| 5 | `--help` / 文件头用法 | 只列 `--check/--report/--self-test/--write-baseline` | 同步 `--rebuild-anchors` |

### 1. Input Truth & Tool Preflight

- **Source of truth**：闸门的**机器输出**（`BASELINE_WRITTEN=` / `BASELINE_DIFF=` / `BASELINE_MISS=` / `SCAN_EXIT=`）与**落盘文件本身**（`awk -F'\t'` 读 `<anchor>\t<class>\tcode=<n>\tline=<n>`）。计划、Issue 正文与历史证据中的数字都不是本单的事实来源。
- **修前快照**：`git show origin/develop:scripts/scan-bind-code.sh`；`--self-test` 修前输出（`SELF_TEST_*` 8 项 + `SELFTEST_EXIT=0`）作为不回归基线。
- **兼容性硬约束（修前必须记录、修后逐项相等）**：`--self-test` 既有 token 取值 `SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELF_TEST_MIXED_RED=1`、`SELF_TEST_UNHANDLED_RED=2`、`SELF_TEST_FALSE_ATTACH=0`、`SELF_TEST_EXIT_VIOLATION=1`、`SELF_TEST_BINDMSG_OK=1`、`SELF_TEST_CLEAN_FIXTURE_EXIT=0`、`SELFTEST_EXIT=0`；`--check` 在真实仓库仍 `SCAN_EXIT=0`。
- **损坏输入拒绝**：脚本不可读 / `--self-test` 缺失既有 token / 真实仓库 `--check` 非 0 → `PRECONDITION_FAIL=1` 并 FAIL（不得判绿）。
- **工具盲区**：
  1. 闸门只扫 `backend/handlers`（`BIND_SCAN_ROOT` 可覆盖）；本单不扩面；
  2. `line=` 仅参考，不参与任何断言；
  3. `BASELINE_DIFF` 不是判红项（只在报告里打印），因此本单必须**显式断言** `BASELINE_DIFF=0`，不允许以「退出码 0」代替；
  4. 红绿实证用 `tmp/` 下的脚本副本做条件回退（`sed` 替换落盘条件），**不改仓库文件**以造假红。
- **隔离**：本单**不写**真实基线文件；R2 用 `BIND_BASELINE_FILE` 指向 `tmp/` 下的副本，并断言仓库内基线未被改动。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 断言 | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | 终态 `--write-baseline` | `BASELINE_WRITTEN=0`（no-op） | `BASELINE_WRITTEN=1`，行集合不变，`class`/`code`/`line` 取实测 | 本单 |
| F2 | 头注数字 | 硬编码 `HANDWRITTEN_OK=88` | 派生自本次写入（`BIND_SITES` / `OK` / `ALLOWLISTED`） | #2951 + 本单 |
| F3 | 锚点漂移 | 无入口 | 默认不写（`BASELINE_WRITTEN=0`，`--check` 维持红）；显式 `--rebuild-anchors` 才重建 | 本单 D3 |
| F4 | 判红口径（`VIOLATION` / `BASELINE_MISS` / `HANDWRITTEN_NEW` / `UNRESOLVED` / `ANCHOR_MISS`、退出码） | — | **保持不变**（本单不收窄、不放松） | 本单 D2 |
| F5 | 既有 `--self-test` token 与 `SELFTEST_EXIT=0` | 8 夹具 | 8 + 3 夹具，既有 token 取值逐项不变 | 本单 D4 |

### 3. 变更点（逐项，含验证方式）

- **B1 落盘分支新增 `terminal` 写盘**：把条件改为
  - `freeze`：`not baseline_rows and live_handwritten`（既有首次冻结，行为不变）；
  - `terminal`：`baseline_rows and not live_handwritten and not baseline_missing`（**新增**）——按 `baseline_order` 顺序取 `by_anchor[a]` 的 `class`/`code`/`line` 生成行，行集合与顺序不变；
  - 其余情形不写（`BASELINE_WRITTEN=0`）。验证：R1（`SELF_TEST_TERMINAL_WRITE`）、R2。
- **B2 头注模板去硬编码**：写入时头注按本次写入派生（`HANDWRITTEN_BIND_SITES` / `HANDWRITTEN_OK` / `HANDWRITTEN_ALLOWLISTED` 等实测值），删除 `88`；`freeze` 与 `terminal` 共用同一模板。验证：R1（`SELF_TEST_HEADER_NO_HARDCODE`）。
- **B3 新增 `--rebuild-anchors`（仅与 `--write-baseline` 组合有效）**：命中 `baseline_missing` 或 `handwritten_new` 时，若未传该参数 → 不写、`BASELINE_WRITTEN=0`；传了 → 行集合 = `live_handwritten`（排序同 `freeze`），输出 `BASELINE_REBUILT=1`；重建结果为空 → 只写头注 + `WARN:REBUILD_EMPTY`。验证：R1（`SELF_TEST_DRIFT_NO_WRITE` / `SELF_TEST_REBUILD`）。
- **B4 `--self-test` 新增 3 夹具**：
  1. `terminal`：clean handler（`bindmsg`+`40002`）+ 已有基线 1 行 `class=VIOLATION_PURE` → `--write-baseline` 后该行 `class` 变为 `COMPLIANT_BINDMSG`，重跑 `--check` exit 0；
  2. `drift`：基线含一个已消失锚点 → `--write-baseline`（无 flag）`BASELINE_WRITTEN=0` 且 `--check` exit 1；
  3. `rebuild`：同一 `drift` 夹具 + `--rebuild-anchors` → `BASELINE_REBUILT=1`，重建文件行集合 == 实时手写锚点。
  验证：R1。
- **B5 用法/帮助同步**：文件头用法块与 `--help` 增加 `--rebuild-anchors`。验证：R1（`USAGE_FLAG=1`）。
- **B6 `scripts/verify-3037.sh`（本单证据执行器）**：`r1`（self-test）、`r2`（真实仓库终态写 + 校验，副本隔离）、`r3`（红绿：脚本副本回退落盘条件 → `BASELINE_WRITTEN=0`，原版 → `BASELINE_WRITTEN=1`）；首行 provenance、末行 `RESULT: PASS|FAIL`。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 self-test 11 夹具全绿，既有 token 不回归，新增终态/漂移/重建 | `scripts/scan-bind-code.sh` | `bash scripts/verify-3037.sh r1` | 脚本内联夹具（`tmp/`，`BIND_SCAN_ROOT` 覆写） | bash + python3 | `SELFTEST_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELF_TEST_TERMINAL_WRITE=1`、`SELF_TEST_TERMINAL_CHECK=0`、`SELF_TEST_DRIFT_NO_WRITE=1`、`SELF_TEST_DRIFT_RED=1`、`SELF_TEST_REBUILD=1`、`SELF_TEST_HEADER_NO_HARDCODE=1`、`USAGE_FLAG=1` | R1 |
| R2 真实仓库终态再生成（副本隔离）+ 幂等 | `scripts/scan-bind-code.sh` | `bash scripts/verify-3037.sh r2` | 真实 `backend/handlers`，`BIND_BASELINE_FILE` 指向 `tmp/` 副本 | bash + python3 | `PRECONDITION_FAIL=0`、`WRITE_EXIT=0`、`BASELINE_WRITTEN=1`、`BASELINE_ROWS=87`、`ROWS_EQUAL=1`、`CHECK_EXIT=0`、`BASELINE_DIFF=0`、`REGEN_IDEMPOTENT=1`、`REAL_BASELINE_UNTOUCHED=1` | R2 |
| R3 红绿实证：回退落盘条件即失效 | `scripts/scan-bind-code.sh` | `bash scripts/verify-3037.sh r3` | `tmp/` 下脚本副本（`sed` 回退条件）vs 原版 | bash + python3 | `RED_BASELINE_WRITTEN=0`、`GREEN_BASELINE_WRITTEN=1`、`RED_CHECK_EXIT=1`、`GREEN_CHECK_EXIT=0` | R3 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3037.sh r1 > docs/evidence/3037/R1-self-test.txt` | `docs/evidence/3037/R1-self-test.txt` | exit 0；首行 provenance；含 `SELFTEST_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELF_TEST_TERMINAL_WRITE=1`、`SELF_TEST_TERMINAL_CHECK=0`、`SELF_TEST_DRIFT_NO_WRITE=1`、`SELF_TEST_DRIFT_RED=1`、`SELF_TEST_REBUILD=1`、`SELF_TEST_HEADER_NO_HARDCODE=1`、`USAGE_FLAG=1`；末行 `RESULT: PASS` | 9 token 全为期望值 | 不新增 `terminal` 分支 → `SELF_TEST_TERMINAL_WRITE=0` 行红；重建默认生效（未加 flag 也吸收漂移）→ `SELF_TEST_DRIFT_NO_WRITE=0` 行红；头注仍写死数字 → `SELF_TEST_HEADER_NO_HARDCODE=0` 行红；旧夹具语义被改 → `SELF_TEST_HANDWRITTEN_RED≠1` 或 `SELFTEST_EXIT≠0` 行红 | dev |
| R2 | `bash scripts/verify-3037.sh r2 > docs/evidence/3037/R2-real-repo.txt` | `docs/evidence/3037/R2-real-repo.txt` | exit 0；首行 provenance；含 `PRECONDITION_FAIL=0`、`WRITE_EXIT=0`、`BASELINE_WRITTEN=1`、`BASELINE_ROWS=87`、`ROWS_EQUAL=1`、`CHECK_EXIT=0`、`BASELINE_DIFF=0`、`REGEN_IDEMPOTENT=1`、`REAL_BASELINE_UNTOUCHED=1`；末行 `RESULT: PASS` | 9 token 全为期望值 | 写盘 no-op → `BASELINE_WRITTEN=0` 行红；行集合被改（多写/少写）→ `ROWS_EQUAL=0` 或 `BASELINE_ROWS≠87` 行红；把真实基线改脏 → `REAL_BASELINE_UNTOUCHED=0` 行红；二次写不一致 → `REGEN_IDEMPOTENT=0` 行红 | dev |
| R3 | `bash scripts/verify-3037.sh r3 > docs/evidence/3037/R3-red-green.txt` | `docs/evidence/3037/R3-red-green.txt` | exit 0；首行 provenance；含 `RED_BASELINE_WRITTEN=0`、`GREEN_BASELINE_WRITTEN=1`、`RED_CHECK_EXIT=1`、`GREEN_CHECK_EXIT=0`；末行 `RESULT: PASS` | 4 token 全为期望值 | 回退条件后仍写盘 → `RED_BASELINE_WRITTEN=1` 行红（说明红绿实证未指向落盘分支）；原版不写 → `GREEN_BASELINE_WRITTEN=0` 行红 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 11 个内联夹具目录（8 既有 + 3 新增），每个含 `backend/handlers/sample.go`；新增夹具另含 1 行基线文件 | `bash scripts/verify-3037.sh r1` | `docs/evidence/3037/R1-self-test.txt` | 既有 10 个 token 逐项等于修前基线；`SELF_TEST_TERMINAL_WRITE=1`、`SELF_TEST_TERMINAL_CHECK=0`（重跑 `--check` exit 0）、`SELF_TEST_DRIFT_NO_WRITE=1`、`SELF_TEST_DRIFT_RED=1`、`SELF_TEST_REBUILD=1`、`SELF_TEST_HEADER_NO_HARDCODE=1`、`USAGE_FLAG=1`、`RESULT: PASS` | 缺 `terminal` 分支 → FAIL；`--rebuild-anchors` 未实现或默认生效 → FAIL；头注含 `88` → FAIL；旧夹具 token 变化 → FAIL |
| R2 | 真实仓库 `backend/handlers` + `tmp/` 下的真实基线副本（87 行） | `bash scripts/verify-3037.sh r2` | `docs/evidence/3037/R2-real-repo.txt` | `PRECONDITION_FAIL=0`、`WRITE_EXIT=0`、`BASELINE_WRITTEN=1`、`BASELINE_ROWS=87`、`ROWS_EQUAL=1`（写前锚点集 == 写后锚点集）、`CHECK_EXIT=0`、`BASELINE_DIFF=0`、`REGEN_IDEMPOTENT=1`、`REAL_BASELINE_UNTOUCHED=1`、`RESULT: PASS` | 写盘 no-op → FAIL；行集合改变 → FAIL；真实基线被改 → FAIL；`--check` 非 0 → FAIL |
| R3 | `tmp/` 下脚本副本（落盘条件 `sed` 回退为修前形态）vs 原脚本，同一 `drift`+`terminal` 夹具 | `bash scripts/verify-3037.sh r3` | `docs/evidence/3037/R3-red-green.txt` | `RED_BASELINE_WRITTEN=0`、`GREEN_BASELINE_WRITTEN=1`、`RED_CHECK_EXIT=1`、`GREEN_CHECK_EXIT=0`、`RESULT: PASS` | 回退版也写盘（说明红因不在落盘分支）→ FAIL；原版不写 → FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=<版本> # commit=<40 位 sha> # dirty=false`（commit = 本单 `fix(issue-3037)` 提交）。
- **title/section order**：artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；`*_EXIT` 在计数 token 之后。
- **ID set**：R1 的 token 集合 = 既有 10 项 + 新增 9 项，**不得增删既有项**；R2/R3 的 token 集合逐项固定。
- **language**：token 名全大写英文；取值只允许整数 / `0|1` / 固定枚举。
- **derived values**：R2 的 `BASELINE_ROWS` 取写入文件的非注释行数（实测），`ROWS_EQUAL` 由「写前锚点集 == 写后锚点集」集合比较得出；不写死 `88`。
- **semantic rubric（R3，评审角色 = Auditor）**：红绿必须**指向落盘分支**——回退版 `BASELINE_WRITTEN=0` 且 `--check` 仍红，原版 `BASELINE_WRITTEN=1` 且 `--check` 绿；只搬动无关行不算红绿。
- **negative**：见 G0 各行 negative 列。

## Core Update

无（本单不改 `AGENTS.md` 定义的核心文档；`scripts/scan-bind-code.sh` 不属核心文档）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 只改 `scripts/scan-bind-code.sh`（+ 本单证据脚本与证据产物） | Architect | 本计划接受即锁定 | 越界改 handler / bindmsg / 基线文件 → P6 changed-files FAIL + 审计 REJECT |
| D2 判红口径不变：`VIOLATION` / `BASELINE_MISS` / `HANDWRITTEN_NEW` / `UNRESOLVED` / `ANCHOR_MISS` 与退出码 0/1/2 语义、既有 token 名称与取值全部保持 | Architect | 本计划接受即锁定 | 收窄或放松判红 = 验收规则退化 → REJECT |
| D3 默认不吸收锚点漂移：`terminal` 只改 `class`/`code`/`line`；重建行集合必须显式 `--rebuild-anchors` | Architect | 本计划接受即锁定 | 默认吸收漂移 → `SELF_TEST_DRIFT_NO_WRITE=0` FAIL（漂移必须可见） |
| D4 既有 `--self-test` 8 夹具语义与 token 不变，只新增 3 夹具 | Architect | 本计划接受即锁定 | 改旧夹具期望值 = 用新实现重写历史断言 → REJECT |
| D5 头注禁止硬编码绝对值（`88` 等），必须由本次写入派生 | Architect | 本计划接受即锁定 | 硬编码 → `SELF_TEST_HEADER_NO_HARDCODE=0` FAIL |
| D6 本单不写真实 `docs/ops/bind-handwritten-baseline.txt`（终态快照归 #2882），R2 一律用副本 | Architect | 本计划接受即锁定 | 改真实基线 → `REAL_BASELINE_UNTOUCHED=0` FAIL |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3037 --summary-file docs/evidence/3037/work-summary.md --changed-files docs/evidence/3037/changed-files.txt --evidence-file docs/evidence/3037/evidence.json --report docs/evidence/3037/pre-ready-3037.json`
- 行级验证：`bash scripts/verify-3037.sh r1 r2 r3`（均为秒级：self-test 夹具 + 真实仓库 3 次扫描）
- 编译冒烟：本单不改 Go 代码，不执行 `go build`；如仓库 gate 强制要求，执行编译冒烟并登记 `BUILD_SKIPPED=script-only`。
- 部署侧：无（仓库脚本 + 证据）。

### Workload

- Size: M
- Basis: 1 个脚本（落盘分支 + 头注模板 + 新 flag + 3 夹具 + 用法块）+ 1 个证据执行器 + 3 条证据行；无 Go/前端/migration
- Confidence: high（落盘分支位点与既有夹具结构已 `grep -n` 实测；终态 no-op 已由 #2882 Packet 实测复现）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3037/R1-self-test.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3037/R2-real-repo.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3037/R3-red-green.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Files（变更文件清单）

- `scripts/scan-bind-code.sh`
- `scripts/verify-3037.sh`
- `docs/evidence/3037/plan.md`
- `docs/evidence/3037/R1-self-test.txt`
- `docs/evidence/3037/R2-real-repo.txt`
- `docs/evidence/3037/R3-red-green.txt`
- `docs/evidence/3037/evidence.json`
- `docs/evidence/3037/work-summary.md`
- `docs/evidence/3037/changed-files.txt`
- `docs/evidence/3037/pre-ready-3037.json`

## 前置条件（开工自检）

1. `bash scripts/scan-bind-code.sh --self-test` → `SELFTEST_EXIT=0`（修前基线，8 夹具全绿）。
2. `bash scripts/scan-bind-code.sh --check` → `SCAN_EXIT=0`（真实仓库绿；若为红，先确认是否 #2882 未合入所致）。
3. `git show origin/develop:docs/ops/bind-handwritten-baseline.txt` 数据行可读（R2 副本来源）。

任一不满足 → `/work` 以 `root_cause: dependency_blocked` HOLD。

## Dependencies

- 无

## Out of Scope

- **不改** `docs/ops/bind-handwritten-baseline.txt`（终态快照由 #2882 交付；本单只提供再生成能力）。
- **不改** 任何 `backend/handlers/*.go` / `backend/bindmsg/*.go` / 前端码表。
- **不改** 判红口径与既有 `--self-test` 夹具期望值（D2/D4）。
- **不扩面**扫描范围（仍只扫 `backend/handlers`）。
- **不跑全量 `go test ./...`**（#2651 批次 gate 承担）。

*Model: DeepSeek V4.1 Flash 1017*

