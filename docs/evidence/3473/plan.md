## Accepted Plan (Rev 2)

Issue: #3473 — [Follow-up] #3431 的静态守卫 `scripts/tests/test_verify_heavy_lock_dir.sh` 没有自动调用点
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo" --files "scripts/run-static-guards.sh,scripts/tests/test_run_static_guards.sh,scripts/gate.sh,Makefile,.opencode-full-gate,scripts/verify-3473.sh,docs/ops/static-guards.md,AGENTS.md,docs/evidence/3473/plan.md,scripts/tests/test_verify_runners_use_lib.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（只读这 5 个；Rev 2 重跑选择器输出不变）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`：`status:todo` 不在 `prompts/checks/index.tsv`，按 #3259/#3263/#3426/#3431 先例在本节显式登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`：被截断模块本单不读取；`silent-error-check` 的意图（失败必须显式、禁止按 0 放行）内联为「守卫/聚合器失败必须 exit 1」「gate 阶段失败必须 `RESULT: FAIL`」，由 DL-3 与 R1/R2 固定。
> - `contract-check`：无 API / 模型 / 枚举 / 迁移变更（只改脚本 + Makefile + 文档 + 证据 runner），按内联最小步骤核对（DL-8）。
> - `external-api-check`：不新增外部 API；新增调用全部是本仓脚本（`scripts/run-static-guards.sh`、`scripts/gate.sh`、`scripts/verify-3473.sh`）。
> - light 边界：只读 `gh issue view`、`git show/ls-tree/log/status/grep`，只执行两个现存静态守卫与 `bash scripts/gate.sh --selftest` / `--print`（均为离线秒级；`--static-only` 是本单待实现的新 flag，本轮不存在）；**未**跑 `go build/test`、`npm build/test`、`make release`、全量 pre-ready；**未**建 worktree；**未**改代码。重命令与证据由 `/work` 在 heavy 侧生成。
> - 基线（Rev 2 重定）：`origin/develop` @ `7b100347b`（`git rev-parse --short origin/develop`；#3357 的 `3effcecb9` / `25938072e` / `8775eee04` 已改写 `scripts/gate.sh` 并新增 `scripts/verify-request.sh`；Rev 1 的 `6fe3bc9f7` 为其祖先）。下文行号与事实均以 `7b100347b` 实测为准。
> - Rev 2 响应 `PRECONDITION_FAIL — plan baseline stale after #3357` 的四项修订：① 现状核对与行号按 `7b100347b` 重定（含 #3357 的 gate.sh 分层/锁/决策/证据结构）；② 基线红 `test_verify_runners_use_lib.sh` 采 DL-7 选项 (b)：在守卫内加**精确路径豁免** `scripts/verify-request.sh`（#3357 的生产 CLI，非证据 runner）+ 自证不扩大豁免面，`scripts/verify-request.sh` 本身与 allowlist 均不改，Files 增加 `scripts/tests/test_verify_runners_use_lib.sh`；③ gate.sh 静态阶段插入点改到 `--selftest`/`--print` 提前退出之后、LOG/决策/scope/lock 之前，`--print` 声明 `STATIC_GUARDS_ENABLED`，selftest 嵌套执行例 5/6 显式 `GATE_STATIC_GUARDS=0` 保持离线；④ R5 夹具改用 `tmp/` 内 bare remote（满足 P13 artifacts-on-origin-ref）并用 `--baseline <fix>`，只断言 `FAIL P5` / `PASS P5` 与守卫 tail token。

## Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `AGENTS.md` | `#2651` 第 5 条只说 `scripts/gate.sh` 定义 `go build` + `go test`；「证据 runner 与合同 token」节未提生产 CLI 豁免；强制验证清单无静态守卫行 | ① #2651 第 5 条括注同步为「gate.sh 另含静态守卫前置阶段（`scripts/run-static-guards.sh`，`GATE_STATIC_GUARDS=0` 显式跳过）」；② 强制验证清单新增「静态守卫」行（`make gate-static` / `bash scripts/run-static-guards.sh`）；③ 证据 runner 节补一句 `scripts/verify-request.sh` 是生产 CLI，不在 runner 采用约束内（守卫精确路径豁免） | 文档与脚本口径同步（DL-6）；不改变并行度/超时/唯一入口结论 |

## 现状核对（只读，本轮 @ `7b100347b`）

| # | 事实 | 位置 / 命令输出（`origin/develop` @ `7b100347b`） | 判定 |
|---|------|------|------|
| 1 | `test_verify_heavy_lock_dir.sh` 已存在且自证可证伪 | `scripts/tests/test_verify_heavy_lock_dir.sh`；本轮实测 `bash scripts/tests/test_verify_heavy_lock_dir.sh` → `RESULT: PASS`（`RUNNERS_SCANNED=388`、`HEAVY_DIR_VIOLATIONS=0`、`NEGATIVE_FLAGGED=2`、`POSITIVE_FLAGGED=0`） | 守卫本身正确 |
| 2 | 该守卫只有一个调用点（#3431 的证据 runner），且人工触发 | `git grep -ln 'test_verify_heavy_lock_dir' -- scripts Makefile` → `scripts/tests/test_verify_heavy_lock_dir.sh`、`scripts/verify-3431.sh`（后者仅 `r1` 分支使用） | **无自动调用点**（本单根因） |
| 3 | `test_verify_runners_use_lib.sh` 同为人工/证据 runner 调用，且基线上被 #3357 新增的生产 CLI `scripts/verify-request.sh` 打红 | `git grep -ln 'test_verify_runners_use_lib' -- scripts Makefile` → 自身 + `scripts/verify-3125.sh`、`scripts/verify-3201.sh`、`scripts/verify-3212.sh`、`scripts/verify-3423.sh`；本轮实测 `bash scripts/tests/test_verify_runners_use_lib.sh` → `FAIL: runners missing 'source scripts/verify-lib.sh': scripts/verify-request.sh`、`RUNNERS_NONCOMPLIANT=1`、`ALLOWLIST_BASELINE=252`、`ALLOWLIST_COUNT=252`、`ALLOWLIST_SHRINK_OK=1`、`UNLISTED_FAIL=1`、`RESULT: FAIL`（exit 1） | 无自动调用点；另存在基线红，须按 DL-7 处理 |
| 4 | `scripts/verify-request.sh` 是 #3357 的 verification_decision 生产者（生产 CLI），不是证据 runner | `git show --stat 3effcecb9` 新增 `scripts/verify-request.sh`（237 行）；`git ls-files 'scripts/verify-*.sh'` 共 389 个，仅 `scripts/verify-lib.sh` 与 `scripts/verify-request.sh` 非 `verify-<数字>*.sh`；`grep -c verify-lib.sh scripts/verify-request.sh` = 0；它由 `scripts/gate.sh:34,477,1418` 与 `scripts/verify-3357.sh` 消费 | 命名碰撞；不应改其加测试 lib 耦合（DL-7） |
| 5 | `scripts/gate.sh` 已被 #3357 重写为 1830 行，保留 `--print` / `--selftest` 契约并新增 scope/TIA/锁/Join/decision/evidence 层 | 参数解析 `:125-139`；`--print` 计划体 `print_plan` `:1179-1188`、分支 `:1347-1368`；`--selftest` 函数 `:1191-1340`、分支 `:1342-1345`；执行路径 `:1370` 起（LOG `:1373-1379`、decision/override 校验 `:1381-1398`、scope 规划 `:1400-1442`、repo 锁/Join `:1449-1511`、执行 `:1524-1557`、最终 token `:1788-1829`） | 静态阶段插入点 = `:1368` 之后、`:1373` 之前，早于决策/锁/证据 |
| 6 | gate.sh 自带离线自测（9 例）与 `--print` 离线计划当前均不需要 Go/DB；selftest 的 case 5/6 会嵌套调用执行路径 | `scripts/gate.sh:1255-1339`（9 例）；case 5/6 在 `:1286-1301` 以 `GO_BIN="$fake"` 嵌套 `bash "$0" --log ...`（无 `--print`/`--selftest`）；本轮实测 `bash scripts/gate.sh --selftest` → `SELFTEST_CASES_RUN=9`、`SELFTEST_CASES_FAIL=0`、`RESULT: PASS`；`bash scripts/gate.sh --print` → rc=0，含 `FULL_GATE_CMD=cd backend && go build ./... && go test ./... -count=1 -timeout 30m -p 1`、`GATE_SCOPE_REQUESTED=all`、`GATE_LEVEL=L3`、`GATE_CMD=...`、`RESULT: PASS` | 接入不得破坏两者；case 5/6 需显式 `GATE_STATIC_GUARDS=0` 才能保持离线/与仓库守卫解耦 |
| 7 | `batch-gate.sh` 逐字委托 `bash scripts/gate.sh --stream` | `git grep -n 'bash scripts/gate.sh --stream' -- scripts/batch-gate.sh` → 第 30 行 `CMD='bash scripts/gate.sh --stream'`（共 1 处） | 接入 gate.sh 即覆盖批次 gate |
| 8 | 仓库根**没有** `.opencode-full-gate`，pre-ready P5 走 detect_full_gate 的后备分支 | `test ! -f .opencode-full-gate` 为真；opencode 侧 `scripts/pre-ready-check.sh:1414-1431` 的 `detect_full_gate` 顺序：`--full-gate-cmd` → `OPENCODE_FULL_GATE_CMD` → `$REPO_ROOT/.opencode-full-gate` → 宿主 `local/full-gate-*.cmd` → `go.mod`/`package.json` 默认 | **缺仓库级 gate 声明**：不传 `--full-gate-cmd` 的计划不会跑 gate.sh |
| 9 | P5 判定为「HEAD 失败集 ⊆ baseline 失败集」；HEAD 非 0 且无可解析失败时显式判红 | opencode 侧 `scripts/pre-ready-check.sh:1510-1573`（判红分支 `:1552-1558`）；`scripts/gate-run.sh:340-360`（`--log` 落盘 → adapter parse，结果含 `log_tail`） | 守卫失败（gate.sh exit 1、无 `--- FAIL:`）会以「rc≠0 无失败集」判红，不静默放行 |
| 10 | `Makefile` 无 `gate` / `check` / 静态守卫目标；默认目标为 `weapp-check` | `Makefile:1`（`.PHONY` 列表）、`:6`（`weapp-check`）；`grep -c 'gate-static' Makefile` = 0；`grep -c 'run-static-guards' Makefile scripts/gate.sh` = 0 | 需新增显式目标 |
| 11 | AGENTS 的 gate 口径只提 `go build` + `go test`，未含静态守卫阶段 | `AGENTS.md:2096`（批次验收行）、`:2104`（#2651 第 5 条「全量命令只有一处定义」）、`:2150-2158`（证据 runner 与合同 token） | 接入后需同步口径（DL-6） |
| 12 | 守卫在干净 worktree 下是 hermetic 的：`runners_use_lib` 的 contract 对账使用仓库内夹具 `scripts/tests/fixtures/contract-tokens/{plan-ok.md,artifact-ok.txt}`，不读本 Issue 的 `docs/evidence/*` | 夹具文件已入库；`scripts/verify-lib.sh:97-150`（`verify_lib_finish`）；`test_verify_heavy_lock_dir.sh:30,144` 只用 `tmp/selftest-3431-heavydir` 夹具 | 可在 P5 的 detached 干净 worktree 内运行 |
| 13 | 两个守卫都是 `set -uo pipefail` + `mapfile`，与 gate.sh 平台面一致 | `scripts/tests/test_verify_heavy_lock_dir.sh:23,168`、`scripts/tests/test_verify_runners_use_lib.sh:15,62`、`scripts/gate.sh:87,566` | 本单不额外扩大平台面（DL-7） |
| 14 | `--print` 现有输出被 #3357 的 verify 与 selftest 精确 grep 特定行，不依赖行数/全量 diff | `scripts/gate.sh:1303-1314`（case 7/8 用 `grep -qx` / `grep -qxF`）；`git grep -n -- '--print' scripts/verify-3357.sh` 仅运行 `gate_run ... --print` 后判 `.err`/rc，不比对完整 stdout | 新增 `STATIC_GUARDS_ENABLED` 行不破坏既有 grep |

## 根因与修法（一句话）

#3431 把「工作目录当锁目录」的写法用静态守卫钉死了，但守卫**没有任何自动调用点**——只有人记得跑 `scripts/verify-3431.sh r1` 才会执行，于是 `#3229 → #3359` 的同类复发仍可能第三次出现。修法 = 新增**单一聚合入口** `scripts/run-static-guards.sh`（守卫清单 + fail-closed 语义 + 机器可读 token），并把聚合入口接到**仓库唯一全量 gate** `scripts/gate.sh` 的执行前置阶段（早于 LOG/决策/锁/Go 测试）；同时在仓库根新增 `.opencode-full-gate`（单行 `bash scripts/gate.sh`），使 pre-ready P5 的 `detect_full_gate` 默认命中 gate.sh；同时修复基线红：在 `scripts/tests/test_verify_runners_use_lib.sh` 对 #3357 的生产 CLI `scripts/verify-request.sh` 加**精确路径豁免**并自证豁免不扩大（不改生产脚本、不改 allowlist）。另补 `make gate-static` 作为人工入口，并把口径同步到 `docs/ops/static-guards.md` 与 `AGENTS.md`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志） |
|--------|-----------|-----------|----------|----------|----------|------------------|
| R1 聚合入口 + runner 守卫基线修复 + 自证（负例必红） | `scripts/run-static-guards.sh`、`scripts/tests/test_run_static_guards.sh`、`scripts/tests/test_verify_runners_use_lib.sh` | `bash scripts/verify-3473.sh r1` | 干净 worktree；守卫各自耗时 < 2s | 宿主 shell（无 UI） | `--list` 恰好 2 个守卫；真实运行 `GUARDS_RUN_REAL=2`、`GUARDS_FAILED_REAL=0`；heavy 守卫 `HEAVY_DIR_VIOLATIONS=0`；runner 守卫 `RUNNERS_NONCOMPLIANT=0` 且新自证 `EXEMPT_CLI_OK=1`（精确路径豁免生效、lookalike 仍被标记）；聚合器自测 4 例全绿（含「任一守卫退出 1 → 聚合器 exit 1」「守卫文件缺失 → 缺失计数 + exit 1」） | `docs/evidence/3473/R1-static-guards.txt` |
| R2 gate.sh 前置阶段红绿 + 逃生门 + 参数非法 | `scripts/gate.sh` | `bash scripts/verify-3473.sh r2` | 干净 worktree；缺陷探针只入索引/临时存在（不入库、不提交） | 宿主 shell（无 UI） | 注入「工作目录当锁目录」探针 runner → `bash scripts/gate.sh --static-only` exit 1 且 `STATIC_GUARDS_ENABLED=1`、`STATIC_GUARDS_RUN=2`、`STATIC_GUARDS_FAILED=1`；移除后 exit 0 且 `STATIC_GUARDS_RUN=2`、`STATIC_GUARDS_FAILED=0`；`--print` 只声明 `STATIC_GUARDS_ENABLED=1` 且不执行（无 `STATIC_GUARDS_RUN`/`GUARDS_RUN` 行）；`GATE_STATIC_GUARDS=0 --static-only` 打印 `STATIC_GUARDS_ENABLED=0` 且 exit 0 跳过（显式逃生门）；`GATE_STATIC_GUARDS=2 --static-only` → `ERROR:GATE_STATIC_GUARDS_INVALID` + exit 2；探针清理后索引/工作树干净 | `docs/evidence/3473/R2-gate-red-green.txt` |
| R3 gate.sh 既有契约不回归（含 selftest 隔离） | `scripts/gate.sh` | `bash scripts/verify-3473.sh r3` | 干净 worktree；离线（不连 DB、不跑 Go 套件） | 宿主 shell（无 UI） | `--selftest` 仍 9/9（case 5/6 显式 `GATE_STATIC_GUARDS=0`，不依赖仓库守卫）；`--print` 的串行 `FULL_GATE_CMD` 逐字不变（verifier 按 `^FULL_GATE_CMD=cd backend && go build \./\.\.\. && .+-count=1 -timeout 30m -p 1$` 断言）且 exit 0、`RESULT: PASS` | `docs/evidence/3473/R3-gate-contract.txt` |
| R4 自动调用点契约（pre-ready / batch / 人工） | `.opencode-full-gate`、`Makefile`、`docs/ops/static-guards.md`、`AGENTS.md`、batch-gate（只读核对，不改） | `bash scripts/verify-3473.sh r4` | 干净 worktree | 宿主 shell（无 UI） | `.opencode-full-gate` 恰好 1 行且逐字为 `bash scripts/gate.sh`；`make gate-static` exit 0 且 `GUARDS_FAILED=0`；`batch-gate.sh:30` 仍委托 `bash scripts/gate.sh --stream`；`docs/ops/static-guards.md` 存在且写明三个调用点与扩展方式；`AGENTS.md` 含静态守卫行且 #2651 口径已同步 | `docs/evidence/3473/R4-wiring.txt` |
| R5 pre-ready P5 真实红绿（隔离克隆夹具） | `scripts/verify-3473.sh`、`docs/evidence/3473/plan.md`、`docs/evidence/3473/evidence.json` | `bash scripts/verify-3473.sh r5` | 干净 worktree；`tmp/` 内 bare remote + 两个 clone（不改主仓/push 主仓） | 宿主 shell（无 UI） | 缺陷提交态（探针 runner）pre-ready P5 判红（输出含 `FAIL P5` 且失败 tail 含 `STATIC_GUARDS_FAILED=1`）；同一基线 `fix` commit 的干净提交态 pre-ready P5 判绿（输出含 `PASS P5`）；两夹具均用 `--full-gate-cmd 'bash scripts/gate.sh --static-only'` 与 `--baseline <fix>` | `docs/evidence/3473/R5-pre-ready-p5.txt` |

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 真实守卫集合（2 个）+ `scripts/tests/test_run_static_guards.sh` 的 4 个临时根（正常 2 守卫 / 一守卫 exit 1 / 缺守卫 / 清单数） | `bash scripts/verify-3473.sh r1` | `docs/evidence/3473/R1-static-guards.txt` | `GUARD_LIST_COUNT=2`、`GUARDS_RUN_REAL=2`、`GUARDS_FAILED_REAL=0`、`GUARD_SELFTEST_CASES_RUN=4`、`GUARD_SELFTEST_CASES_FAIL=0`、`RUNNERS_NONCOMPLIANT=0`、`EXEMPT_CLI_OK=1`、`HEAVY_DIR_VIOLATIONS=0`、末行 `RESULT: PASS` | 聚合器把「守卫 exit 1」当成 PASS（`|| true`）→ `GUARD_SELFTEST_CASES_FAIL` 非期望值；守卫文件缺失时静默跳过 → 缺失夹具案例红；清单写死 1 个 → `GUARD_LIST_COUNT` 非 2；豁免过宽（按 basename/glob 或豁免任意 verify-*.sh）→ `EXEMPT_CLI_OK` 非 1（lookalike 未被标记） | `# build=` / `# commit=` / `# dirty=false`（`verify_lib_provenance 3473` 首行） |
| G0-R2 | 探针 runner `scripts/verify-3473-probe.sh`（source `verify-lib.sh` 以满足 runner 守卫，仅含一行 `heavy-run.sh --dir "$PWD/frontend-mobile"` 违反 heavy 锁目录守卫），仅 `git add` 入索引后立即清理；另测 `GATE_STATIC_GUARDS=0` 与 `=2` | `bash scripts/verify-3473.sh r2` | `docs/evidence/3473/R2-gate-red-green.txt` | `DEFECT_GATE_EXIT=1`、`DEFECT_GUARDS_FAILED=1`、`CLEAN_GATE_EXIT=0`、`CLEAN_GUARDS_FAILED=0`、`CLEAN_GUARDS_RUN=2`、`PRINT_GUARDS_ENABLED=1`、`PRINT_RUN_TOKEN_PRESENT=0`、`OPTOUT_GUARDS_ENABLED=0`、`OPTOUT_GATE_EXIT=0`、`INVALID_GUARDS_EXIT=2`、`PROBE_CLEAN=1` | gate.sh 只告警不放行 → `DEFECT_GATE_EXIT` 变成 0；`--print` 也执行守卫 → `PRINT_RUN_TOKEN_PRESENT` 非期望值；逃生门无 token → `OPTOUT_GUARDS_ENABLED` 缺失；非法 env 值不拒绝 → `INVALID_GUARDS_EXIT` 非 2；探针未清理 → `PROBE_CLEAN` 非期望值 | 同上 |
| G0-R3 | gate.sh 自带 fake `GO_BIN` 与分片夹具（无真实 Go/DB） | `bash scripts/verify-3473.sh r3` | `docs/evidence/3473/R3-gate-contract.txt` | `GATE_SELFTEST_RUN=9`、`GATE_SELFTEST_FAIL=0`、`GATE_PRINT_FULL_CMD_OK=1`、`GATE_PRINT_EXIT=0` | 静态阶段插到 `--selftest`/`--print` 分支之前 → 自测/print 依赖真实仓库守卫（案例红或 `PRINT_EXIT` 非 0）；selftest case 5/6 未隔离守卫 → 仓库守卫失败会污染 selftest；改动了串行 gate 字符串 → `GATE_PRINT_FULL_CMD_OK` 非期望值 | 同上 |
| G0-R4 | 仓库真实 `.opencode-full-gate`、`Makefile`、`scripts/batch-gate.sh`、`docs/ops/static-guards.md`、`AGENTS.md` | `bash scripts/verify-3473.sh r4` | `docs/evidence/3473/R4-wiring.txt` | `FULL_GATE_FILE_LINES=1`、`FULL_GATE_CMD_MATCH=1`、`MAKE_TARGET_EXIT=0`、`MAKE_TARGET_GUARDS_FAILED=0`、`BATCH_GATE_DELEGATES_STREAM=1`、`DOC_WIRING_POINTS=3`、`AGENTS_GATE_ROW=1` | 文件多行/带注释 → `FULL_GATE_FILE_LINES`、`FULL_GATE_CMD_MATCH` 非期望；`make` 目标缺失或未委托聚合器 → `MAKE_TARGET_*` 非期望；batch-gate 改掉 `--stream` → `BATCH_GATE_DELEGATES_STREAM=0`；文档漏写调用点 → `DOC_WIRING_POINTS` 非 3；AGENTS 未同步静态守卫行或 #2651 口径 → `AGENTS_GATE_ROW=0` | 同上 |
| G0-R5 | `tmp/r5-3473/`：bare remote（由 fix commit 起点）+ 两个 clone；夹具内复制/提交 `docs/evidence/3473/plan.md`、`evidence.json`（若已有）、`R5-pre-ready-p5.txt`（首行 provenance 占位，避免 P12 artifact-not-found）与 `tmp/work-summary-3473.md`/`tmp/changed-3473.txt`；red fixture 在 `issue-3473` 上追加探针 runner 提交，green fixture HEAD 为干净 fixtures 提交；均 `--baseline <fix>`、`--full-gate-cmd 'bash scripts/gate.sh --static-only'`、`--report tmp/pre-ready-<color>-3473.json` | `bash scripts/verify-3473.sh r5` | `docs/evidence/3473/R5-pre-ready-p5.txt` | `DEFECT_P5_FAIL=1`、`DEFECT_P5_TAIL_GUARD=1`、`CLEAN_P5_PASS=1` | 探针未提交进 red clone HEAD（仅工作区）→ 干净 worktree 看不到缺陷，`DEFECT_P5_FAIL=0`；P5 tail 不含 `STATIC_GUARDS_FAILED=1` → `DEFECT_P5_TAIL_GUARD=0`；red/green 未使用 `--baseline <fix>` → baseline 跑不到新 flag 产生噪声；未建隔离 bare remote/未提交 artifacts → P13 或 P12 噪声导致 green 无法出现 `PASS P5` | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3473.sh r1 > docs/evidence/3473/R1-static-guards.txt 2>&1` | `docs/evidence/3473/R1-static-guards.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `GUARD_LIST_COUNT=2`、`GUARDS_RUN_REAL=2`、`GUARDS_FAILED_REAL=0`、`GUARD_SELFTEST_CASES_RUN=4`、`GUARD_SELFTEST_CASES_FAIL=0`、`RUNNERS_NONCOMPLIANT=0`、`EXEMPT_CLI_OK=1`、`HEAVY_DIR_VIOLATIONS=0` | 8 个 token 全为期望值 | 聚合器吞掉守卫退出码 → `GUARD_SELFTEST_CASES_FAIL` 非期望值或 `GUARDS_FAILED_REAL` 仍为 0 而缺陷夹具未红；清单漏项 → `GUARD_LIST_COUNT` 非 2；守卫文件缺失被跳过 → 缺失案例红；豁免失效仍红 → `RUNNERS_NONCOMPLIANT` 非 0；豁免过宽 → `EXEMPT_CLI_OK` 非 1 | dev |
| R2 | `bash scripts/verify-3473.sh r2 > docs/evidence/3473/R2-gate-red-green.txt 2>&1` | `docs/evidence/3473/R2-gate-red-green.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `DEFECT_GATE_EXIT=1`、`DEFECT_GUARDS_FAILED=1`、`CLEAN_GATE_EXIT=0`、`CLEAN_GUARDS_FAILED=0`、`CLEAN_GUARDS_RUN=2`、`PRINT_GUARDS_ENABLED=1`、`PRINT_RUN_TOKEN_PRESENT=0`、`OPTOUT_GUARDS_ENABLED=0`、`OPTOUT_GATE_EXIT=0`、`INVALID_GUARDS_EXIT=2`、`PROBE_CLEAN=1` | 11 个 token 全为期望值 | 探针没进索引（`git ls-files` 看不到）→ `DEFECT_GUARDS_FAILED` 仍为 0、`DEFECT_GATE_EXIT` 变成 0；`--print` 执行了守卫 → `PRINT_RUN_TOKEN_PRESENT` 非期望值；逃生门静默跳过不打印 → `OPTOUT_GUARDS_ENABLED` 缺失；非法值未拒绝 → `INVALID_GUARDS_EXIT` 非 2；异常退出未清理探针 → `PROBE_CLEAN=0` | dev |
| R3 | `bash scripts/verify-3473.sh r3 > docs/evidence/3473/R3-gate-contract.txt 2>&1` | `docs/evidence/3473/R3-gate-contract.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `GATE_SELFTEST_RUN=9`、`GATE_SELFTEST_FAIL=0`、`GATE_PRINT_FULL_CMD_OK=1`、`GATE_PRINT_EXIT=0` | 4 个 token 全为期望值 | 守卫阶段插到 `--selftest` 之前 → 自测依赖真实 Go/仓库（`GATE_SELFTEST_FAIL` 非 0）；selftest 未隔离守卫 → 守卫红污染 selftest；改动串行 `FULL_GATE_CMD` 字符串 → `GATE_PRINT_FULL_CMD_OK` 非期望值 | dev |
| R4 | `bash scripts/verify-3473.sh r4 > docs/evidence/3473/R4-wiring.txt 2>&1` | `docs/evidence/3473/R4-wiring.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `FULL_GATE_FILE_LINES=1`、`FULL_GATE_CMD_MATCH=1`、`MAKE_TARGET_EXIT=0`、`MAKE_TARGET_GUARDS_FAILED=0`、`BATCH_GATE_DELEGATES_STREAM=1`、`DOC_WIRING_POINTS=3`、`AGENTS_GATE_ROW=1` | 7 个 token 全为期望值 | `.opencode-full-gate` 写成多行/带注释 → 行数或逐字匹配失败；`make gate-static` 目标缺失或未委托聚合器 → `MAKE_TARGET_*` 非期望；`batch-gate.sh:30` 被改成不带 `--stream` → `BATCH_GATE_DELEGATES_STREAM=0`；文档/AGENTS 漏同步 → `DOC_WIRING_POINTS`/`AGENTS_GATE_ROW` 非期望 | dev |
| R5 | `bash scripts/verify-3473.sh r5 > docs/evidence/3473/R5-pre-ready-p5.txt 2>&1` | `docs/evidence/3473/R5-pre-ready-p5.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `DEFECT_P5_FAIL=1`、`DEFECT_P5_TAIL_GUARD=1`、`CLEAN_P5_PASS=1` | 3 个 token 全为期望值 | 缺陷未提交到 red clone HEAD（探针只在工作区）→ 干净 worktree 看不到缺陷，`DEFECT_P5_FAIL=0`；red tail 不含 `STATIC_GUARDS_FAILED=1` → `DEFECT_P5_TAIL_GUARD=0`；未用 `--baseline <fix>` → baseline 执行旧版不支持 `--static-only` 产生噪声；未建隔离 bare remote 或未把 artifacts 提交到 origin/issue-3473 → P13 噪声；green 不出现 `PASS P5` → `CLEAN_P5_PASS=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3473/R1-static-guards.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3473/R2-gate-red-green.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3473/R3-gate-contract.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3473/R4-wiring.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3473/R5-pre-ready-p5.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- 五份产物首行由 `verify_lib_provenance 3473` 打印，必须与 `docs/evidence/3473/evidence.json` 的 `build` / `commit` 一致（`dirty=false` 只允许在 fix 提交后重跑得到；产物本身是 untracked，不计入 dirty）。
- `docs/evidence/3473/pre-ready-3473.json` 是最终 gate 报告（`RESULT: PASS`），由执行顺序第 9 步生成；如 pre-ready 要求该报告入库，按 `docs/evidence` 提交惯例补 `docs(evidence)` 提交（不改 fix commit）。

## Input Truth & Tool Preflight

### Source of truth

| 输入 | 位置 | 本轮只读核对 |
|---|---|---|
| 全量 gate 唯一入口 | `scripts/gate.sh`（`AGENTS.md:2096`、`:2104` #2651 第 5 条） | 1830 行；参数 `:125-139`；`--selftest` `:1191-1345`；`--print` `:1179-1188`/`:1347-1368`；执行路径 `:1370` 起；静态阶段插入点 `:1368` 后、`:1373` 前 |
| #3357 gate 分层语义 | `scripts/gate.sh:24-45`（scope/TIA/decision/evidence/lock/join）、`:1449-1511`（repo 锁/Join）、`:1629-1753`（gate-evidence-v1） | 静态阶段不改变这些语义：在 decision 校验/lock/scope 规划之前短路失败；`--static-only` 不取锁/不需要 decision/go/DB |
| 批次委托 | `scripts/batch-gate.sh:30` `CMD='bash scripts/gate.sh --stream'` | 改 gate.sh 即覆盖批次 gate，无需改 batch-gate |
| pre-ready P5 的 gate 命令探测 | opencode `scripts/pre-ready-check.sh:1414-1431`（跨仓只读） | 分支顺序：`--full-gate-cmd` → `OPENCODE_FULL_GATE_CMD` → `$REPO_ROOT/.opencode-full-gate` → 宿主文件 → go 默认 |
| P5 判红口径 | opencode `scripts/pre-ready-check.sh:1479-1574`（判红 `:1552-1558`）；`scripts/gate-run.sh:340-360` | `rc≠0` 且无 `--- FAIL:`/`FAIL <pkg>` 解析结果 ⇒ 显式 `FAIL P5`（不静默） |
| 守卫契约 | `scripts/tests/test_verify_heavy_lock_dir.sh`（`git ls-files 'scripts/verify-*.sh'`、自证 2 坏/2 好、`RUNNERS_SCANNED=388`）、`scripts/tests/test_verify_runners_use_lib.sh`（allowlist 252 → 252 + 仅减不增 + 负例；本轮基线 `RUNNERS_NONCOMPLIANT=1` 指向 `scripts/verify-request.sh`） | 判定口径本单只做 DL-7 的精确路径生产 CLI 豁免；不改 heavy 守卫、不改 allowlist |
| token 契约 | `scripts/contract-tokens.sh:15-32`（`[A-Z][A-Z0-9_]*=<整数>`）、`scripts/verify-lib.sh:62-150`（provenance / emit / finish） | 新增 token 一律整数形态；runner 必须 `verify_lib_finish 3473` 收尾 |
| 既有平台面 | `scripts/gate.sh:87,566`（`mapfile`）、两个守卫同样用 `mapfile` | 不因本单新增平台限制（DL-7） |

### 开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划）

1. `origin/develop` @ `7b100347b`（或 `git merge-base --is-ancestor 7b100347b HEAD` 为真，且下表行号事实仍在当前 worktree 复核一致）。
2. `test ! -f .opencode-full-gate`。
3. `grep -c 'gate-static' Makefile` = `0`；`grep -c 'run-static-guards' scripts/gate.sh` = `0`；`grep -c 'GATE_STATIC_GUARDS' scripts/gate.sh` = `0`。
4. `bash scripts/tests/test_verify_heavy_lock_dir.sh` 末行 = `RESULT: PASS`，且 `HEAVY_DIR_VIOLATIONS=0 NEGATIVE_FLAGGED=2 POSITIVE_FLAGGED=0`。
5. `bash scripts/tests/test_verify_runners_use_lib.sh` 在基线上**精确复现既有红**：输出含 `RUNNERS_NONCOMPLIANT=1` 且 `FAIL:` 指名 `scripts/verify-request.sh`，`ALLOWLIST_COUNT=252` = `ALLOWLIST_BASELINE=252`，`RESULT: FAIL`；若为 0（已被他人修好）或 >1（新破坏）→ 回 Architect。同时 `grep -c 'verify-lib.sh' scripts/verify-request.sh` = 0 且它不在 allowlist 中。
6. `bash scripts/gate.sh --selftest` 含 `SELFTEST_CASES_RUN=9` 与 `SELFTEST_CASES_FAIL=0` 且 `RESULT: PASS`。
7. `bash scripts/gate.sh --print` 含 `FULL_GATE_CMD=cd backend && go build ./... && go test ./... -count=1 -timeout 30m -p 1` 与 `RESULT: PASS`，且当前无 `STATIC_GUARDS_ENABLED`。
8. `git grep -n 'bash scripts/gate.sh --stream' -- scripts/batch-gate.sh` 命中 1 处（第 30 行）。
9. `test -r ~/.config/opencode/scripts/pre-ready-check.sh` 且其 `detect_full_gate` 读 `.opencode-full-gate`（本机/重节点证据环境要求，见 DL-9）。

### 损坏输入拒绝规则（负例设计依据）

1. 聚合器必须 fail-closed：任一守卫非 0 或缺失 → `RESULT: FAIL` + `exit 1`；禁止 `|| true`、禁止「先告警后放行」。缺失守卫必须报告缺失（计数/标记）而不是静默跳过。
2. gate.sh 前置阶段失败必须是**硬失败**（`STATIC_GUARDS_FAILED>=1` + `RESULT: FAIL` + `exit 1`）；不得降级为 WARN。
3. `--print` / `--selftest` 必须保持**离线不执行**语义；任何计划内验证都不得要求它们连库/跑 Go/执行仓库守卫。`--print` 只声明 `STATIC_GUARDS_ENABLED`；selftest case 5/6 显式 `GATE_STATIC_GUARDS=0`。
4. 逃生门只允许显式 `GATE_STATIC_GUARDS=0`，且必须打印 `STATIC_GUARDS_ENABLED=0`；非法值（如 `2` 或非 0/1）→ `ERROR:GATE_STATIC_GUARDS_INVALID` + exit 2（`--print`/`--selftest` 之前同样校验）。
5. 红绿缺陷注入只允许发生在 `tmp/`（克隆仓或索引内探针），且清理后 `git status --porcelain` 与索引不得残留 `scripts/verify-3473-probe.sh`；禁止把缺陷提交进本 Issue 分支。
6. 生产 CLI 豁免必须是**精确路径** `scripts/verify-request.sh`，禁止 basename/glob 豁免；豁免不得改变 allowlist（`ALLOWLIST_COUNT=252`、`ALLOWLIST_SHRINK_OK=1`）；守卫自证必须证明 `tmp/.../verify-request.sh` 之类 lookalike 仍会被标记（`EXEMPT_CLI_OK=1`）。

### 工具盲区（登记）

1. 静态守卫只看 shell 文本，看不到运行时拼接（如 `--dir "$(echo /x)"`）；运行时残留断言仍由 #3431 的 R2/R3 承担，本单不重跑、不重复。
2. `git ls-files` 只覆盖索引/已跟踪文件：未跟踪的 runner 不会被扫（与 #3431 口径一致，本单不改）；这也是 R2 必须 `git add` 探针的原因。
3. `.opencode-full-gate` 只影响 pre-ready P5 的命令探测；显式 `--full-gate-cmd` 优先，`Gate Scope: local` 的计划 P5 直接 N/A（由 batch/wave 承担，而 wave 与 batch 都走 gate.sh）。
4. macOS 自带 bash 3.2 无 `mapfile`：`gate.sh` 与两个守卫**本单之前**就已使用 `mapfile`，本单不改变该平台面（如需改造另立单，本单不做）。
5. R5 克隆夹具依赖本机 `gh` 可读 #3473、opencode 侧 `pre-ready-check.sh` 可执行、`git` 可建 tmp bare remote；缺环境时 `/work` 走 `root_cause: input_gap`，不得用「跳过 R5」凑绿。

## Decision Lock

| # | 决策 | Owner | 备选与否决理由 |
|---|---|---|---|
| **DL-1** | 自动调用点 = `scripts/gate.sh` 执行前置阶段（仓库唯一全量 gate）+ 仓库根 `.opencode-full-gate`（让 pre-ready P5 默认探测到 gate.sh） | Architect | ① 只改 `~/.config/opencode/scripts/pre-ready-check.sh` 新增 P 检查 → 跨仓（opencode 仓）且本单文件清单不含该仓库；② 只加 `Makefile` 目标 → 仍靠人记得跑，正是本 Gap；③ 只写 `.opencode-full-gate` 不改 gate.sh → 探测到的是 `go build && go test`，守卫仍不执行 |
| **DL-2** | 本单**不修改** opencode 仓任何文件（pre-ready / gate-run / gate-wave / lock-dir 一行不改）；跨仓边界由 `.opencode-full-gate`（本仓文件，pre-ready 主动读取）闭合 | Architect | 跨仓混改违反 `## Cross-Repo Boundary` 与 #3315 D7 先例 |
| **DL-3** | 守卫失败 = 硬失败（fail-closed）：聚合器 `exit 1`、gate.sh 阶段 `STATIC_GUARDS_FAILED>=1` + `RESULT: FAIL` + 非 0 | Architect | 与 `silent-error-check` 意图一致；「先告警后放行」会让 Gap 复发 |
| **DL-4** | gate.sh 语义边界（Rev 2 重定基线后）：`--print` / `--selftest` **不执行**守卫；静态阶段位于 `--selftest`/`--print` 提前退出之后、LOG 创建/decision 校验/scope 规划/repo 锁之前（`:1368` 后、`:1373` 前），对正常执行与 `--static-only` 均生效；新增 `--static-only` 只执行静态阶段并打印 `RESULT: PASS\|FAIL`；`GATE_STATIC_GUARDS`（默认 `1`，仅接受 `0\|1`，非法 → `ERROR:GATE_STATIC_GUARDS_INVALID` + exit 2）作为显式逃生门；`--print` 的 `print_plan` 增 `STATIC_GUARDS_ENABLED=<0\|1>`；selftest case 5/6 显式 `GATE_STATIC_GUARDS=0` 保持离线 hermetic；不改变 #3357 的 scope/TIA/decision/evidence/lock/Join 语义 | Architect | 保持 `--print` 的「离线确定性计划」与 `--selftest` 的「fake GO_BIN 离线自测」契约（R3 固定）；静态失败不得占锁或写正式证据；`--static-only` 不要求 decision/Go/DB |
| **DL-5** | 守卫清单固定为 #3473 点名的两个（`heavy-lock-dir`、`runners-use-lib`），聚合器内以一行一条登记；扩展方式写进 `docs/ops/static-guards.md` | Architect | 其它守卫（如 `scripts/check-test-fixtures.sh`）不在本单范围；不在本单顺手接入，避免扩大回归面 |
| **DL-6** | `AGENTS.md` 属核心文档，本单只做**口径同步**：① `#2651` 第 5 条括注 gate.sh 含静态守卫前置阶段与 `GATE_STATIC_GUARDS=0`；② 强制验证清单新增「静态守卫」行；③ 证据 runner 节注明 `scripts/verify-request.sh` 是生产 CLI 豁免（见 DL-7）；不改变 gate 的并行度/超时/唯一入口结论 | Architect | 不改 = 文档与脚本漂移（`:2104` 说 gate.sh 只跑 go build/test） |
| **DL-7** | Rev 2 修订：两个守卫的判定口径基本不变——heavy 守卫扫描面/自证逐字不变；**仅**在 `scripts/tests/test_verify_runners_use_lib.sh` 增加精确路径生产 CLI 豁免 `scripts/verify-request.sh`（#3357 的 verification_decision 生产者，非证据 runner）并自证豁免不扩大（`EXEMPT_CLI_OK`）；不修改 `scripts/verify-request.sh`、不修改 `scripts/tests/verify-runners-allowlist.txt`（仍 252/252 只减不增）；不做 bash 3.2 兼容改造 | Architect | 备选 (a) 改 `verify-request.sh` source `verify-lib.sh` → 生产 CLI 与测试 lib 语义耦合、文件属 #3357 且不在本单范围，拒绝；(c) 让守卫继续红或放宽扫描 → 上游红阻塞自动调用点、或掩盖真实未 source lib 的 runner，拒绝。(b) 精确豁免 + 自证是唯一不改变真实约束面的闭合方式 |
| **DL-8** | contract-check 走最小内联核对：无 API/模型/枚举/迁移变更；`docs/ops/static-guards.md` 只描述脚本契约 | Architect | Issue 无 API 面；`api-endpoint-check.sh --check` 对本单文件不适用（无端点） |
| **DL-9** | R5 克隆夹具的证据环境要求显式登记：需要 `gh` 可读 #3473、需要 opencode 侧 pre-ready 可执行、需要 `git` 可建 tmp bare remote；缺失时 `/work` 以 `root_cause: input_gap` 走 `escalation_router.sh`，**不得**用「跳过 R5」凑绿 | Architect | 证据形态必须可复现；缺环境 = 输入缺口，不是通过 |
| **DL-10** | `docs/evidence/3473/` 产物顺序固定（Rev 2）：R1 → R2 → R3 → R4 → R5 → `evidence.json` → 最终 `pre-ready-3473.json`（R1–R4 与 R5 均在 HEAD=fix commit 时生成 provenance；R5 夹具从工作树复制当前证据并提交到 tmp bare remote；evidence.json 记录最终真实 token；pre-ready 最后生成报告）。Rev 1 的「evidence.json 先于 R5」不必要且会造成 R5 实际值手写漂移 | Architect | 避免 P3/P12 因产物缺失误判；R5 自身只断言 P5 行，不依赖 evidence.json 已存在（若存在则复制到夹具以降低噪声） |

## Out of Scope

- 不接入其它静态守卫（`scripts/check-test-fixtures.sh`、`scripts/check-test-skips.sh`、`scripts/check-doc-*.sh` 等）；本单只覆盖 #3473 点名的两个，扩展方式写进 `docs/ops/static-guards.md`（DL-5）。
- 不修改 opencode 仓（`~/.config/opencode/**`）：不新增 pre-ready P 检查项、不改 `gate-run.sh` / `gate-wave.sh` / `lock-dir.sh`（DL-2）。
- 不修改 `scripts/verify-request.sh`（#3357 的生产 decision CLI，仅在 runner 守卫里精确路径豁免，DL-7）；不修改 `scripts/tests/verify-runners-allowlist.txt`。
- 不修改 `scripts/tests/test_verify_heavy_lock_dir.sh` 的判定口径/扫描面/自证逻辑（DL-7）。
- 不改 `gate.sh` 的 #3357 scope / TIA / decision / evidence / repo-lock / Join 语义与 Go 测试编排、分片、预算、超时、`--stream` 语义；不改 `FULL_GATE_CMD` 字符串（R3 固定）。
- 不做 bash 3.2 兼容改造、不新增 CI 服务（本仓无 CI）。
- 不重跑 #3431 的 R2/R3/R4 运行时证据（本单只关心「守卫有自动调用点」）。

### Workload

- Size: M
- Basis: 实现面 8 个文件（聚合器 + 聚合器自测 + gate.sh 接线 + `.opencode-full-gate` + Makefile + 守卫精确路径豁免 + 文档 + AGENTS 口径），均为脚本/文档接线、无业务逻辑；证据面 1 个 runner（r1–r5）+ 5 份产物 + 1 份 gate 报告。R5 需要一次隔离克隆夹具内的真实 pre-ready P5 红绿（秒级，静态阶段），最终 gate 为一次常规全量（独立 Issue，P5 baseline 差分）。
- Confidence: high

## Files（变更文件清单）

新增：
- `scripts/run-static-guards.sh`
- `scripts/tests/test_run_static_guards.sh`
- `.opencode-full-gate`
- `docs/ops/static-guards.md`
- `scripts/verify-3473.sh`
- `docs/evidence/3473/plan.md`
- `docs/evidence/3473/evidence.json`
- `docs/evidence/3473/R1-static-guards.txt`
- `docs/evidence/3473/R2-gate-red-green.txt`
- `docs/evidence/3473/R3-gate-contract.txt`
- `docs/evidence/3473/R4-wiring.txt`
- `docs/evidence/3473/R5-pre-ready-p5.txt`
- `docs/evidence/3473/pre-ready-3473.json`

修改：
- `scripts/gate.sh`（静态守卫前置阶段 + `--static-only` + `GATE_STATIC_GUARDS` 校验/逃生门；`--print` 增加 `STATIC_GUARDS_ENABLED`；selftest case 5/6 隔离守卫）
- `scripts/tests/test_verify_runners_use_lib.sh`（对生产 CLI `scripts/verify-request.sh` 的精确路径豁免 + 不扩大豁免自证 `EXEMPT_CLI_OK`）
- `Makefile`（新增 `gate-static` 目标 + `.PHONY`）
- `AGENTS.md`（`#2651` 第 5 条括注 + 强制验证清单新增「静态守卫」行 + 证据 runner 节生产 CLI 豁免说明）

## 执行顺序（/work）

1. 基线复核（§开工基线复核 1–9 全绿；其中第 5 条应精确复现 `RUNNERS_NONCOMPLIANT=1` 既有红），`scripts/plan-source.sh --issue 3473 --fresh` 刷新并校验 plan 快照。
2. 写 `scripts/run-static-guards.sh`（清单 + `--list` + `--root` + fail-closed + token）与 `scripts/tests/test_run_static_guards.sh`（4 例：正常 2 守卫 / 任一守卫退出 1 必红 / 缺失守卫 fail-closed / `--list` 数）；本地跑通两脚本。
3. 改 `scripts/tests/test_verify_runners_use_lib.sh`：增加精确路径豁免 `scripts/verify-request.sh`、`EXEMPT_CLI_OK` 自证（精确路径被豁免、lookalike 仍标记），不得改 allowlist；跑通守卫 `RUNNERS_NONCOMPLIANT=0`、`EXEMPT_CLI_OK=1`、`RESULT: PASS`。
4. 改 `scripts/gate.sh`（按 DL-4）：解析 `--static-only`；校验 `GATE_STATIC_GUARDS`（默认 1，仅 0/1，非法 exit 2）；在 `--selftest`/`--print` 提前退出之后、LOG 创建之前插入静态阶段（调用聚合器、转发 token、打印 `STATIC_GUARDS_ENABLED`/`STATIC_GUARDS_RUN`/`STATIC_GUARDS_FAILED`；失败打印 `RESULT: FAIL` 并 exit 1；`--static-only` 结束退出）；`print_plan` 增 `STATIC_GUARDS_ENABLED`；selftest case 5/6 加 `GATE_STATIC_GUARDS=0`；更新脚本头部 usage/env 注释。确认 `--selftest` 9/9、`--print` 离线且含 `STATIC_GUARDS_ENABLED=1`、`--static-only` 通过。
5. 新增 `.opencode-full-gate`（单行 `bash scripts/gate.sh`，文件末尾一个换行）与 `Makefile` 的 `gate-static` 目标（`.PHONY` 同步）；`make gate-static` exit 0、`GUARDS_FAILED=0`。
6. 写 `scripts/verify-3473.sh`（r1–r5，`source scripts/verify-lib.sh`、`verify_lib_provenance 3473` 开头、`verify_lib_finish 3473` 收尾）；r1 增采 runner 守卫 token；r2 加非法值用例与探针清理；r5 用 tmp bare remote + 双 clone + `--baseline <fix>` + `--full-gate-cmd 'bash scripts/gate.sh --static-only'`，只断言 `FAIL P5`/`PASS P5` 与 tail token。
7. 写 `docs/ops/static-guards.md` + `AGENTS.md` 口径同步（见 Core Update）。
8. `scripts/work_branch_guard.sh 3473` → commit（含 `Model:` 署名）→ push `origin/issue-3473`（fix commit 含实现/文档/runner，不含 `docs/evidence/` 产物；plan.md 随后随 evidence 提交）。
9. 在 HEAD=fix commit 上生成 R1 → R2 → R3 → R4 → R5 产物（untracked 不计 dirty），再写 `docs/evidence/3473/evidence.json`（rows R1–R5 的 `pass=true`、真实 token、`commit`=fix commit、`dirty=false`、`checks_applied`=本轮 selector 实际读取的 5 个模块）；提交并 push `docs(evidence): issue-3473 ...`（含 `plan.md`、R1–R5、`evidence.json`）。
10. 跑最终 gate：`bash ~/.config/opencode/scripts/pre-ready-check.sh 3473 --summary-file tmp/work-summary-3473.md --changed-files tmp/changed-3473.txt --evidence-file docs/evidence/3473/evidence.json --full-gate-cmd 'bash scripts/gate.sh' --report docs/evidence/3473/pre-ready-3473.json` → `RESULT: PASS`（独立 Issue：P5 走 baseline 差分；耗时按既有 10–30 min 预算）。如报告需入库，按 `docs(evidence)` 提交并 push；不修改 fix commit。
11. 收口 Work Summary（覆盖 R1–R5 逐行真实 token 与产物路径、三个自动调用点证据口径、`--print`/`--selftest` 不回归、未改 opencode 仓、未改 `scripts/verify-request.sh`/allowlist），进入 ready 流程。

### Work Summary 必须覆盖

- R1–R5 每行的真实 token 与产物路径（逐行 `PASS`/`N/A`，禁止 `RISK`）。
- 三个自动调用点的证据口径：`pre-ready P5`（`.opencode-full-gate` 探测）、`batch-gate`（委托 `--stream`）、人工 `make gate-static`。
- gate.sh 接线边界：`--print`/`--selftest` 不执行守卫（`--print` 只有 `STATIC_GUARDS_ENABLED`），`--static-only` 不取锁/不需 decision，selftest case 5/6 已隔离。
- runner 守卫基线修复：精确路径豁免 `scripts/verify-request.sh` + `EXEMPT_CLI_OK=1`，allowlist 与 `scripts/verify-request.sh` 零改动。
- `--print` / `--selftest` 不回归的 9/9 与逐字 `FULL_GATE_CMD`。
- 本单未修改 opencode 仓任何文件（DL-2）。

*Model: deepseek/deepseek-flash*

