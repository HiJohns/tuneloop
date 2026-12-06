# Work Summary — #2882（#2863 S6 文档收口）

- **Issue**: #2882 `[Sub-task of #2863] S6 文档收口：api.md §1.3 删除手写分支例外段 + §5.5.1 待收敛标注`
- **Accepted Plan**: Rev 3（comment `IC_kwDORm6ATM8AAAABudBSew`，`plan_sha256=f82e3fc9921b30249812f0044948de7ca83f8f552c8546109be200c39b79e1bc`）
- **fix commit**: `3061855d1b3a2f9f7025f90071be3604604529b0`（`docs(issue-2882)`）
- **分支/worktree**: `issue-2882` @ `/tmp/opencode/tuneloop/wt-2882`（base `origin/develop` 3b104f227）
- **Model**: DeepSeek V4.1 Flash 1017

## 修改内容

| # | 文件 | 变更 |
|---|------|------|
| B1 | `docs/spec/api/api.md` §1.3 | 删除「**尚未迁移到 `bindmsg` 的手写绑定分支** … 是**已知存量例外**，其收敛归 #2863」整句；改为「该族已由 #2863 收口：全仓手写绑定分支归零，由 `scripts/scan-bind-code.sh` 的 `HANDWRITTEN_OK` / `VIOLATION` 指标持续保证（新增手写分支即判红）」，保留「一律 `400` + `code=40002`（无例外）」与 `40002` 白名单原句 |
| B2 | `docs/spec/api/api.md` §5.5.1 | 创建乐器绑定失败示例由 `40001` + `Field validation for 'CategoryID'` 英文原文，改为 `{ "code": 40002, "message": "参数不合法：分类不能为空" }`（文案 = 称呼表 `category_id → 分类`（#3028）+「不能为空」），删除「待 #2863 收敛」注释；同块业务校验示例 `level_id is required`（40001）保持不动 |
| B3 | `docs/spec/api/api.md` §14.4 | `40001` 行收窄为「仅**非绑定**业务校验」（删除「未迁移手写分支现仍用本码/收敛归 #2863」括注）；`40002` 行删除「手写绑定分支的例外与收敛见 #2863」，保留「一律 `400` + `40002`，无例外」 |
| B4 | `docs/ops/bind-handwritten-baseline.txt` | 改写为**终态快照**：行集合 = `origin/develop` 冻结基线（87 行锚点，顺序不变）；class 全 `COMPLIANT_BINDMSG`，`code`/`line` 取 `--report` 的 `OK:` 行派生；头注改为终态说明（实测 87/87/0/0/0/0/VIOLATION=0、「新增手写分支判红」、派生方式与 #3037 缺口） |
| B5 | `scripts/verify-2882.sh` | 新增证据执行器：`gen-baseline`（终态基线派生，幂等）+ `r1`..`r4`（每子命令只跑本行证据、打印 token、`RESULT: PASS|FAIL`） |

## 验证层级（Issue #70）

- 本单**不改 Go / 前端代码**，不跑 `go build` / `go test`（Gate Scope: local + Gate-Board #2450，P5 由 gate wave 承担）。
- 行级验证：`bash scripts/verify-2882.sh r1 r2 r3 r4` → 4 行全 PASS（见 Evidence Contract）。
- 闸门（前置 + 终态）：`bash scripts/scan-bind-code.sh --check` → `SCAN_EXIT=0`、`VIOLATION=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`BASELINE_DIFF=0`。
- ASCII 闸不回归：本单只改文档与 ops 基线，未新增 `message` 文案；`bash scripts/scan-ascii-messages.sh --check` → `NEW=0`、`NEW_ASCII=0`、`NEW_EXPR=0`、`PARSE_ERROR=0`、exit 0。

## Evidence Contract

| 行 | 命令 | 产物 | 结果 |
|----|------|------|------|
| R1 | `bash scripts/verify-2882.sh r1` | `docs/evidence/2882/R1-section-1.3.txt`（+ `docs/evidence/2882/api-md-before.txt`） | PASS：`EXCEPTION_SENTENCES=0`、`NO_EXCEPTION_CLAIM=1`、`CLOSURE_REF=1`、`GATE_METRICS_NAMED=1`、`DIFF_REMOVED_LINES=4`、`DIFF_REMOVED_OUTSIDE_SCOPE=0`、`DIFF_ADDED_LINES_OK=1` |
| R2 | `bash scripts/verify-2882.sh r2` | `docs/evidence/2882/R2-section-5.5.1.txt` | PASS：`PRECONDITION_FAIL=0`、`CREATE_INSTRUMENT_40001_EXAMPLE=0`、`CREATE_INSTRUMENT_EXAMPLE_40002=1`、`PENDING_2863_COMMENT=0`、`EXAMPLE_EQUALS_TABLE=1`、`CATEGORY_LABEL_ASCII=0` |
| R3 | `bash scripts/verify-2882.sh r3` | `docs/evidence/2882/R3-section-14.4.txt` | PASS：`ROW_40001_BINDING_MENTION=0`、`ROW_40001_NONBINDING_CLAIM=1`、`ROW_40002_EXCEPTION_MENTION=0`、`ROW_40002_NO_EXCEPTION=1`、`ROW_COUNT_40001_40002=2` |
| R4 | `bash scripts/verify-2882.sh r4` | `docs/evidence/2882/R4-baseline-terminal.txt`（+ `docs/evidence/2882/baseline-before.txt`） | PASS：`PRECONDITION_FAIL=0`、`VIOLATION=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`BASELINE_DIFF=0`、`BASELINE_ROWS=87`、`HANDWRITTEN_BIND_SITES=87`、`IDENTITY_OK=1`、`BASELINE_HEADER_TERMINAL=1`、`BASELINE_CLASS_TERMINAL=1`、`BASELINE_ANCHORS_FROZEN=1`、`BASELINE_REGEN_DIFF=0`、`NO_REPORT_PASTE=1`、`PRODUCT_DOC_RESIDUE=0`、`RESIDUE_SCOPE=product-docs`、`NEG_BASELINE_MISS_RC=1`、`NEG_CLASS_DRIFT_DIFF=1`、`SCAN_EXIT=0` |

`docs/evidence/2882/evidence.json`（schema v1，`dirty=false`，`commit=3061855d1`，`plan_sha256=f82e3fc9…`）逐行登记上述 4 行，`pass=true`，产物全部落地。

## 红绿实证（探针后立即还原，未提交）

| 行 | 负例（红） | 关键输出 | 修复态（绿） |
|----|-----------|---------|-------------|
| R1 | 回填「**尚未迁移到 `bindmsg` 的手写绑定分支** 是**已知存量例外**」 | `EXCEPTION_SENTENCES=1` → `FAIL: EXCEPTION_SENTENCES expected=0 actual=1` → `RESULT: FAIL` | `EXCEPTION_SENTENCES=0` → PASS |
| R1 | 删除 §14.4 表外 `\| 40000 \|` 行（越界） | `DIFF_REMOVED_LINES=5`、`DIFF_REMOVED_OUTSIDE_SCOPE=1` → FAIL | 4/0 → PASS |
| R1 | 收口句改成「由闸门持续保证」（无指标名） | `GATE_METRICS_NAMED=0` → FAIL | 1 → PASS |
| R2 | 示例回退 `40001` + `Field validation for 'CategoryID'` | `CREATE_INSTRUMENT_40001_EXAMPLE=1`、`CREATE_INSTRUMENT_EXAMPLE_40002=0` → FAIL | 0/1 → PASS |
| R2 | 示例写成 `参数不合法：category_id不能为空`（手写字段名） | `EXAMPLE_EQUALS_TABLE=0` → FAIL | 1 → PASS |
| R2 | 临时删除 `backend/bindmsg/bindmsg.go` 的 `"category_id":` 行（模拟 #3028 未合入） | `PRECONDITION_FAIL=1`、`EXAMPLE_EQUALS_TABLE=0` → FAIL | 0/1 → PASS |
| R3 | 40002 行回填「。手写绑定分支的例外与收敛见 #2863」 | `ROW_40002_EXCEPTION_MENTION=2` → FAIL | 0 → PASS |
| R4 | 基线换回修前版本（class 全 `VIOLATION_*`） | `BASELINE_DIFF=87`、`BASELINE_HEADER_TERMINAL=0`、`BASELINE_CLASS_TERMINAL=0` → FAIL | 0/1/1 → PASS |
| R4 | 产品文档追加一行「已知存量例外」 | `PRODUCT_DOC_RESIDUE=1` → FAIL | 0 → PASS |
| R4 | 删 1 行扫描根副本使站点消失（内嵌负例） | `BASELINE_MISS=1`、`RED: BASELINE_MISS`、exit 1 → `NEG_BASELINE_MISS_RC=1` | 复现成立 |
| R4 | 基线副本改 1 行 class（内嵌负例） | `BASELINE_DIFF=1` → `NEG_CLASS_DRIFT_DIFF=1` | 复现成立 |

> 说明（M-类口径）：`NEG_BASELINE_MISS_RC` 的「删 1 行」实测为**扫描根副本删 1 行（站点消失）**——终态下从基线文件删 1 行不再产生 `BASELINE_MISS`（无手写站点，闸门只对「基线锚点在代码中消失」判红，实测 `BASELINE_MISS=0` / exit 0），故按 `BASELINE_MISS` 的真实语义取「站点消失」变异副本。

## G0 Golden Acceptance（矩阵 n/n）

| 行 | 入口 | artifact | 断言 | 负例 | 状态 |
|----|------|----------|------|------|------|
| R1 | `bash scripts/verify-2882.sh r1` | `docs/evidence/2882/R1-section-1.3.txt` | provenance 首行；`EXCEPTION_SENTENCES=0`/`NO_EXCEPTION_CLAIM=1`/`CLOSURE_REF=1`/`GATE_METRICS_NAMED=1`/`DIFF_REMOVED_LINES=4`/`DIFF_REMOVED_OUTSIDE_SCOPE=0`/`DIFF_ADDED_LINES_OK=1`；末行 `RESULT: PASS` | 例外句残留 / 越界删行 / 无闸门指标名 → FAIL（已实测） | **PASS** |
| R2 | `bash scripts/verify-2882.sh r2` | `docs/evidence/2882/R2-section-5.5.1.txt` | `PRECONDITION_FAIL=0`/`CREATE_INSTRUMENT_40001_EXAMPLE=0`/`CREATE_INSTRUMENT_EXAMPLE_40002=1`/`PENDING_2863_COMMENT=0`/`EXAMPLE_EQUALS_TABLE=1`/`CATEGORY_LABEL_ASCII=0` | 40001+英文 / 手写字段名 / 注释残留 / 称呼表缺条目 → FAIL（已实测） | **PASS** |
| R3 | `bash scripts/verify-2882.sh r3` | `docs/evidence/2882/R3-section-14.4.txt` | `ROW_40001_BINDING_MENTION=0`/`ROW_40001_NONBINDING_CLAIM=1`/`ROW_40002_EXCEPTION_MENTION=0`/`ROW_40002_NO_EXCEPTION=1`/`ROW_COUNT_40001_40002=2` | 两行仍含例外表述 / 表结构破坏 → FAIL（已实测） | **PASS** |
| R4 | `bash scripts/verify-2882.sh r4` | `docs/evidence/2882/R4-baseline-terminal.txt` | 19 token（含 `BASELINE_REGEN_DIFF=0`、`IDENTITY_OK=1`、`NEG_BASELINE_MISS_RC=1`、`NEG_CLASS_DRIFT_DIFF=1`、`SCAN_EXIT=0`） | 锚点集被改 / class 未迁 / 贴 `OK:` 原文 / 负例不复现 / 产品文档残留 → FAIL（已实测） | **PASS** |

## 矩阵 n/n（Accepted Plan §4 Verification Matrix 逐行）

| 变更点 | 状态 |
|--------|------|
| R1 §1.3 例外段删除 + 全量口径 + 收口说明 | PASS |
| R2 §5.5.1 示例改 40002 + 称呼表派生中文文案 | PASS |
| R3 §14.4 两行口径收窄 | PASS |
| R4 基线终态快照（派生）+ 闸门绿 + 产品文档无残留 | PASS |

矩阵：4/4 行 PASS（4 行全部有结果，无 N/A 行）。

### 契约三向核对

| 方向 | 计划 / API | 文档 | 实现 / handler-frontend |
|------|-----------|------|------------------------|
| 绑定失败口径 | §1.3：ShouldBindJSON 失败一律 `400` + `code=40002`（无例外），文案由 bindmsg 的 Message / MessageScoped 生成 | §1.3 删除「已知存量例外」句，改为 #2863 收口 + `HANDWRITTEN_OK` / `VIOLATION` 闸门；§14.4 `40001` 收窄为非绑定、`40002` 无例外 | `backend/handlers/*` 87 处手写分支已由 S2–S5 迁到 `bindmsg`（`scan-bind-code.sh --check` → `VIOLATION=0`、`HANDWRITTEN_OK=87`）；本单不改代码 |
| 创建乐器示例 | §5.5.1 绑定失败示例须为 `40002` + 称呼表派生中文文案 | 示例=`{ "code": 40002, "message": "参数不合法：分类不能为空" }` | backend/bindmsg/bindmsg.go 称呼表 `"category_id": "分类"`（#3028）+ `bindmsg.MessageScoped("instrument", err)`（backend/handlers/instrument.go:287）→ 逐字一致（`EXAMPLE_EQUALS_TABLE=1`） |
| 闸门基线 | 终态基线须与代码实态一致、锚点集不变 | `docs/ops/bind-handwritten-baseline.txt` = 87 行全 `COMPLIANT_BINDMSG`，头注为终态快照 | `scan-bind-code.sh --check` 读该基线：`BASELINE_MISS=0`、`BASELINE_DIFF=0`、`IDENTITY_OK=1`；重派生逐字节一致（`BASELINE_REGEN_DIFF=0`） |

## Accepted Plan 对照（Rev 3）

| 计划项 | 状态 |
|--------|------|
| B1 §1.3 例外段删除 + 全量口径 + 收口说明（含 `HANDWRITTEN_OK`/`VIOLATION`） | ✅ |
| B2 §5.5.1 示例改 `40002` + 称呼表派生文案，删除「待 #2863 收敛」 | ✅ |
| B3 §14.4 `40001` 仅非绑定 / `40002` 无例外 | ✅ |
| B4 baseline 终态快照（派生式：行集合冻结 + `OK:` 派生 class/code/line） | ✅ |
| B5 `scripts/verify-2882.sh`（gen-baseline / r1..r4） | ✅ |
| D5 不新增文档校验器（判红仍由 grep / 闸门承担，`gen-baseline` 只做派生） | ✅ |
| D8 不改 `scripts/scan-bind-code.sh`（#3037 另立） | ✅ |
| D9 基线锚点集不变（`BASELINE_ANCHORS_FROZEN=1`、`BASELINE_ROWS=87`） | ✅ |
| Out of Scope 遵守（不改 `backend/bindmsg/bindmsg.go` / handlers / 前端码表 / api.md 其它章节） | ✅（`git diff --stat` 仅 3 个文件） |

## 前置条件（开工自检，实测）

- `bash scripts/scan-bind-code.sh --check` → `SCAN_EXIT=0`（`VIOLATION=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`）✅
- `grep -E '^\s*"category_id":\s*"[^"]+"' backend/bindmsg/bindmsg.go` → `542: "category_id": "分类"`（#3028 已合入）✅
- `git merge-base --is-ancestor origin/develop HEAD` → OK ✅
- `git show origin/develop:docs/ops/bind-handwritten-baseline.txt` 数据行 = 87 ✅

## 人工/部署侧

- 无（纯文档 + ops 基线 + 证据脚本；无 migration、无部署动作）。

## Pre-ready gate

```
P1 PASS  plan has Verification Matrix / Input Truth & Tool Preflight / Decision Lock / Out of Scope
P2 PASS  Work Summary covers all 4 matrix rows with PASS/N/A
P3 PASS  all referenced evidence paths exist and are durable
P4 WARN  no --affected-cmd supplied; affected-package tests were not run
P12 PASS Evidence Contract complete: 4 row(s) match the plan and have durable artifacts
P14 PASS artifact provenance matches evidence (6 artifacts)
P18 PASS tooling_commit matches the running scripts (ddd308ed6eef2bc6895bbc1d711a21434be46e36)
P15 N/A  no batch gate reference in the plan
P16 N/A  no UI render rows in the plan
P17 PASS plan snapshot and Accepted Plan comment match the gated plan
P19 PASS claim-time base 3b104f2 is an ancestor of HEAD
P20 PASS no local full-suite trace in the evidence artifacts
P5  N/A  sub-task: full gate belongs to the parent/batch gate
P6  PASS all changed files are declared in the Accepted Plan
P7  PASS contract three-way section present
P8  N/A  no panel/clarify files changed
P9  N/A  no rpt/dat evidence referenced
P10 N/A  no external audit report reference
P11 PASS fix commit(s) are ancestors of HEAD; canonical worktree /tmp/opencode/tuneloop/wt-2882; worktree guard: PASS isolated worktree=/tmp/opencode/tuneloop/wt-2882
P13 PASS fix commit and evidence artifacts are on origin/issue-2882
REPORT: docs/evidence/2882/pre-ready-2882.json
RESULT: PASS
```

- `plan_sha256`: `f82e3fc9921b30249812f0044948de7ca83f8f552c8546109be200c39b79e1bc`（Accepted Plan Rev 3 comment `IC_kwDORm6ATM8AAAABudBSew`）
- 报告路径：`docs/evidence/2882/pre-ready-2882.json`
- 重命令：本单无（纯文档 + 秒级只读闸门/派生命令），未触发 host 锁排队。

## Remote

- `remote: origin/issue-2882; fix=3061855d1 pushed=yes; evidence pushed=yes`（最终 HEAD sha 以 `git rev-parse origin/issue-2882` 为准，避免 summary 自指 stale）
