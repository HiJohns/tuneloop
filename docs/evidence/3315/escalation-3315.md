## Plan Gap（执行阻塞）：R4「全量两次全绿」在本节点环境不可达

root_cause: fixture_mismatch
plan_delta: 把 R4 的判据从「两轮全量 exit 0 / FAIL_COUNT 0」改为基线差分口径（`FULL_GATE_NEW_FAILURES=0` + `BASELINE_FAIL_COUNT`）+ 双轮稳定与无 `SQLSTATE 57P01`/无 panic，或由 Owner/Ops 先给本节点 provisioning 后维持绿全量；两种方案的选择权在 Architect/Owner。

### 已完成的实现（本地 + 已 push 分支 `issue-3315`）

- `c871282fd` fix(issue-3315)：新增 `scripts/gate.sh`（全量唯一入口，`go build ./... && go test ./... -count=1 -timeout 30m -p 1`）+ `batch-gate.sh` 默认委托 `bash scripts/gate.sh`（不再自带 `-p 2`）+ 外层 timeout 20m→45m + `rerun_flaky` 定义上移 + `AGENTS.md` 口径 + `scripts/verify-3315.sh`。
- `59d132f34` fix(issue-3315)：`verify-3315.sh` 把 R4 每轮记录改为单行 token（首版 `COMMIT=`/`RUN=` 分行导致 `GATE_RUNS`/`FAIL_COUNT`/`DURATION_SEC` 恒为 0）。

### R1–R3 已按计划期望产出（红绿自证）

- R1：`R1_P2_HITS=0`、`R1_GATE_DEFAULT_PARALLEL=1`、`R1_GATE_CMD_P1=1`、`R1_BATCH_DELEGATES=1`、`R1_BATCH_DRYRUN_GATE=1`、`R1_VERIFY_P1=4`、`R1_PLANT_P2_DETECTED=1`、`R1_PLANT_NONDELEGATE_DETECTED=1`。
- R2：`R2_DEF_BEFORE_CALL=1`、`R2_LEGACY_SHAPE_FLAKY_EMPTY=1`（旧序夹具实测 `rerun_flaky: command not found` + `FLAKY=[]`）、`R2_FIXED_SHAPE_FLAKY_HIT=1`、`R2_PLANT_REVERSED_DETECTED=1`、`R2_BASH_SYNTAX=0`。
- R3：`R3_DOC_GATE_ENTRY=1`、`R3_DOC_P1=1`、`R3_DOC_BATCH_ROW=1`、`R3_DOC_P5_HINT=1`、`R3_DOC_OLD_P2_GONE=1`。

### R4 实测（修后 commit，经 heavy 锁，`-p 1`）

```
FULL_GATE_CMD=cd backend && go build ./... && go test ./... -count=1 -timeout 30m -p 1
GATE_PARALLEL=1
TEST_DB_TARGET=tuneloop_test_local
FULL_SUITE_EXIT=1
FAIL_COUNT=13
PANIC_COUNT=0
SQLSTATE_57P01=0
DURATION_SEC=160
```

13 个失败全部是**本节点环境缺口**，与本次改动无关：

| 类别 | 数量 | 根因（日志原文） |
|---|---|---|
| handlers（维修师档案/邀请/角色同步/冲突复制） | 7 | `[TechnicianProfile.Create] assign functional role failed ... Post "/api/v1/auth/token": unsupported protocol scheme ""` → 本机 `env` 无 `BEACONIAM_*`，`ss -ltn` 无 `:5561`（beaconiam 未运行） |
| services / database | 6 | `failed to connect to user=tuneloop_user database=tuneloop: ... FATAL: database "tuneloop" does not exist (SQLSTATE 3D000)`（services 走 `TUNELOOP_DB`，本机无该库） |

**基线对照（先红后红）**：在 claim base `d3ad16a9c`（无本单任何改动）用完全相同的 env 跑 `go test ./handlers -run '^(TestTechnicianProfile_CRUD|TestInviteNotificationLabels3061)$'`，得到与 HEAD 一致的 `expected 200 / actual 500「授予维修师权限失败」`。即 R4 的红不是本单引入的。

**节点事实**：`heavy-exec.sh --check` → `MODE=local`；`ssh work` 在本机 `Could not resolve hostname work`（无远端 heavy 可切）；`ss -ltn` 无 `:5561`；`env` 无 `BEACONIAM_INTERNAL_URL`。

### 计划缺口

Accepted Plan 的 R4 期望值（`FULL_SUITE_EXIT=0`、`FAIL_COUNT=0`）预设了一个**已 provision 的 gate 节点**（beaconiam 在 5561 且 namespace/secret 与 `handlers/main_test.go` 的 `test-ns`/`test-secret-1489` 匹配、存在 `tuneloop` 库）。本节点不具备该前置，且 Developer 无权限补（建库/改库属红线，需 Owner 授权）。

### 可选方案（各含负例）

**O1（推荐）R4 改为基线差分口径**
- 判据：`FULL_GATE_NEW_FAILURES=0` + `BASELINE_FAIL_COUNT=<n>` + `PANIC_COUNT=0` + `SQLSTATE_57P01=0` + `GATE_RUNS=2`；用 `bash scripts/batch-gate.sh --baseline <claim-base>` 产出（HEAD + baseline 各一轮全量，`-p 1`）。
- 优点：与本仓既有批次 gate 口径一致（`docs/evidence/batch/2026-12-03-*` 都是 baseline 模式），跨节点鲁棒。
- 负例：若 HEAD 出现基线没有的新失败 → `FULL_GATE_NEW_FAILURES` 非 0，判红；若基线缺库/缺 IAM 导致同样失败，则 NEW=0 可能掩盖真实新失败 → 必须同时断言失败集对称差为 0（`UNSTABLE_TESTS` 之外再加 `NEW_FAILURES` 逐条列出）。

**O2 维持绿全量，但先 provisioning 本节点**
- 由 Owner/Ops：①启动 beaconiam（5561，namespace/secret 对齐测试值）；②创建 `tuneloop` 库（**需 Owner 授权**，红线）。然后重跑 R4 两轮。
- 负例：未 provisioning 直接重跑 → 仍是同样 13 红；若只建库不起 IAM → handlers 仍 7 红。

**O3 换到已 provision 的 heavy 节点执行**
- 本机 `ssh work` 解析失败、`heavy.local` = 1，需要先修 host-local 的 heavy/ssh 配置（跨机器、跨本单范围）。
- 负例：不改配置就宣称"在 heavy 上跑过" = 虚假证据；把节点名写进计划正文也违反「禁止本机专属状态入库」。

### 需要的决策

请 Architect 选择 O1 / O2 / O3 并出 Rev 2（O1 需要改 R4 行的命令、期望值、负例与 G0 记录；O2/O3 只需在 Decision Lock 记录前置条件）。实现侧已就绪：`scripts/gate.sh` 与 `scripts/verify-3315.sh` 可直接接受 O1 的 baseline 模式扩展。

*Model: opencode-go/deepseek-v4.1-flash*
