## Accepted Plan (Rev 3)

Issue: #3315 — [Follow-up of #2651] batch-gate 的 -p 2 与仓库 -p 1 约定不一致：共享测试库并发冲突仍可能发生
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,size:M,needMore" --files "scripts/gate.sh,scripts/batch-gate.sh,scripts/verify-3315.sh,AGENTS.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:accepted` / `size:M` / `needMore`：三个标签只标注状态/工作量/队列，不在 `prompts/checks/index.tsv` 内，按 **D8** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：selector 的 5 个上限丢弃了 `silent-error-check.md` / `test-and-audit-card.md` / `multi-node-collaboration.md` 等；按命令文件「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED contract-check §A–D`（内联：本单零 API/模型/DB/前端改动，无请求/响应/持久化契约；`§Contract S` 内联见 `## Input Truth` 的「结构性契约兼容性」一行——只改 `batch-gate.sh` 的命令字符串，P15 消费的产物字段名与语义不变）、`SKIP:CHECK_NOT_SELECTED external-api-check`（内联：`git diff` 零外部 API 调用点，无 IAM/支付/微信调用）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：不改数据/报表/执行链路，结果正确性不依赖数据回放）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：核心文档只动 `AGENTS.md` 的验证清单段，见 `## Core Update`）。
> - 本轮未运行 `go build` / 全量套件 / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy 阶段生成。
> - 本机 `heavy-exec.sh --check` → `MODE=local`（heavy 命令在本机执行，经 `heavy-run.sh` 持 host 锁）。

## 变更记录（Rev 1 → Rev 2）

> 触发：Rev 1 的 R4 要求「两轮全量 exit 0 / 失败数为 0」，执行侧实测该判据在本节点不可达（13 个环境红在基线同样存在），以 `root_cause: fixture_mismatch` 升级（#3315 评论 2026-12-11T09:06:57Z）。

- **R4 判据改为基线差分**：期望值改为 `GATE_RUNS=2` + `BASELINE_RUNS=1` + `FULL_GATE_NEW_FAILURES=0` + `PANIC_COUNT=0` + `SQLSTATE_57P01=0` + `TEST_DB_SHARED=1`；`FULL_SUITE_EXIT` / `FAIL_COUNT` / `BASELINE_FAIL_COUNT` 降为**信息项**（不再断言为 0）。
- **R4 新增基线轮**：`scripts/verify-3315.sh r4` 自带基线（`docs/evidence/3315/claim-base.json` 的 `base_sha`，缺省回落 `git merge-base HEAD origin/develop`），在 `<repo>/tmp/` 下的 detached worktree 内跑一轮基线全量并记录失败集。
- **D6 重写**（判据口径）+ 新增 **D10**（节点环境限制：无 beaconiam / 无 `tuneloop` 库 / 无远端 heavy）与 **D11**（evidence 目录的运行时与快照文件纳入 Files）。
- **Files 增补**：`docs/evidence/3315/claim-base.json`、`docs/evidence/3315/escalation-3315.md`。
- **不变项**：R1–R3 行、实现代码（`scripts/gate.sh` / `scripts/batch-gate.sh` / `AGENTS.md`，已在 `issue-3315` 完成）、Out of Scope。

## 变更记录（Rev 2 → Rev 3）

> 触发：`/work` 执行 Rev 2 后 `pre-ready` 仅 P3 判红：`evidence paths do not exist: gate.sh`（见 Issue 评论「## Plan Gap（第 2 次，仅通知）」）。

- **唯一改动**：Evidence Contract / G0 的 R1 负例里 `` `gate.sh` `` → `` `scripts/gate.sh` ``（同一处冻结文本；含空格或路径形式才不会被 P3 当作仓库路径校验）。
- R4 基线差分口径、期望值、Files、D 系列决策、R2/R3 行**全部不变**；`/work` 只需回填 evidence 的 R1 `negative` 并重跑 gate。

## 现状核对（只读）

| 对象 | 现状 | 位置 |
|---|---|---|
| batch gate 默认全量命令 | `-p 2`（包级 2 路并行） | `scripts/batch-gate.sh:18` |
| batch gate flaky 守卫 | 调用点（`FLAKY=$(rerun_flaky "$LOG")`）在函数定义之前 → `command not found`，`FLAKY` 恒为空（详见 D5） | `scripts/batch-gate.sh:67`（调用）、`:72`（定义） |
| verify-2497 全量命令 | `-p 1`，注释写明 handlers 会 DROP/CREATE 共享 run 库、services scratch 用例连同一库名 | `scripts/verify-2497.sh:443-447`、`:453` |
| verify-2361 全量命令 | `-p 1`，注释：handlers/database/services 共用同一测试库，包级并行会互相清表 | `scripts/verify-2361.sh:56-58` |
| verify-2470 全量命令 | `-p 1`（HEAD 与 baseline 都是） | `scripts/verify-2470.sh:207`、`:209`、`:228` |
| verify-2773 全量命令 | `-p 1` | `scripts/verify-2773.sh:218` |
| 全量唯一入口 | **不存在**：`scripts/gate.sh` 无命中（`ls scripts/gate*` → 空），并行度散落在各 runner | `scripts/` |
| 文档口径 | 批次行只写「全量 `go build ./... && go test ./...`」，#2651 块未声明并行度 | `AGENTS.md:2086`、`AGENTS.md:2089-2094` |
| 共享测试库根因 | handlers `TestMain` 克隆模板库 → 运行期 DROP 自己的 run 库；services 解析 `TUNELOOP_TEST_DB → TUNELOOP_DB → tuneloop` | `backend/handlers/main_test.go:22-60`、`backend/services/testdb_2949_test.go:54-64` |
| 共享库的钉住方式 | verify-2497 显式 `export TUNELOOP_TEST_DB=tuneloop_test_local` + `TUNELOOP_DB=tuneloop` + 独立 `GOCACHE`/`TMPDIR`，保证跨节点可复现 | `scripts/verify-2497.sh:44-58` |
| P15 消费的产物字段 | `source` / `source_tree` / `result` / `timeout` / `marker`；**不解析 `COMMAND=`** → 改命令字符串不会破坏 P15 | `~/.config/opencode/scripts/pre-ready-check.sh:1051-1105` |
| pre-ready P5 默认全量命令 | `go build ./... && go test ./...`（**无 `-p`**，即 Go 默认 `GOMAXPROCS` 并发）→ 跨仓缺口（opencode 仓库），见 D7 | `~/.config/opencode/scripts/pre-ready-check.sh:1401-1409` |
| 历史实测（决定 D1 的数据） | `-p 2` 973s（`2026-11-26-B`）；`-p 1` 925s / 996s（`2026-12-03-2949` / `2026-12-03-2940`）→ 串行与 2 路并行的墙钟同一量级 | `docs/evidence/batch/*/full-gate.txt` |
| 历史产物旁证 flaky 守卫失效 | 上述 4 份产物 `FLAKY_TESTS=` 恒为空字符串（其中两份的失败数为 3 与 14） | 同上 |
| 既有断言面 | `scripts/tests/` 无 batch-gate/gate 相关用例（`ls scripts/tests | grep -i gate` → 空）；无既有测试需要翻转 | `scripts/tests/` |
| **节点环境缺口（本轮实测）** | 无 beaconiam：`ss -ltn` 无 `:5561`、`env` 无 `BEACONIAM_*` → handlers 7 例以 `Post "/api/v1/auth/token": unsupported protocol scheme ""` 失败；无 `tuneloop` 库 → services/database 6 例 `FATAL: database "tuneloop" does not exist (SQLSTATE 3D000)` | 本机（`heavy-exec.sh --check` = `MODE=local`；`ssh work` → `Could not resolve hostname work`） |
| 修后全量实测（`-p 1`） | 退出码 1、失败 13 个、panic 0、`SQLSTATE 57P01` 0、耗时 160s（`FULL_SUITE_EXIT=1 FAIL_COUNT=13`，`-p 1` 本身工作正常） | 分支 `issue-3315` 的 `docs/evidence/3315/R4-full-gate.txt` |
| 基线先红后红 | claim base `d3ad16a9c` 上 `TestTechnicianProfile_CRUD` / `TestInviteNotificationLabels3061` 同样 500/403（同 env） | 升级评论（#3315 2026-12-11T09:06:57Z） |
| P5 口径 | `pre-ready-check.sh` P5 对 `merge-base HEAD origin/main` 做失败集 diff（`comm -13`），无新增失败即 PASS | `~/.config/opencode/scripts/pre-ready-check.sh:1497-1530` |

## 变更设计（实现前锁定）

### D1 方案选择：对齐 `-p 1`（Issue 建议 1）

数据（现状核对表末两行）：`-p 2` 973s vs `-p 1` 925–996s —— 2 路并行**没有可测收益**，而它带来的跨包共享库冲突（`SQLSTATE 57P01` / 互相清表）只表现为偶发红，无法稳定复现、无法在 gate 内归因。因此不采用「保留 2 路 + 写失败判定」的方案 2。

### D2 并行度单一来源：新增 `scripts/gate.sh`，`batch-gate.sh` 委托调用

- 新增 `scripts/gate.sh`：唯一持有「全量 = `cd backend && go build ./... && go test ./... -count=1 -timeout 30m -p 1`」这条命令的脚本；
- `scripts/batch-gate.sh:18` 默认值改为 `CMD="bash scripts/gate.sh"`（`--cmd` 覆盖能力保留，便于将来隔离库后切换）；
- 这样并行度只有一个定义点，AGENTS.md 与各计划只需引用 `bash scripts/gate.sh`，不再出现第二份 `-p` 字面量。

### D3 `scripts/gate.sh` 契约

```text
bash scripts/gate.sh --print        # 确定性输出，不跑测试；供静态/委托断言使用
bash scripts/gate.sh [--log FILE]   # 执行全量；stdout 输出机器可读 token
```

- 默认 `GATE_GO_PARALLEL=1`、`GATE_TIMEOUT=30m`（见 D4）；`GATE_GO_PARALLEL` 仅作诊断覆盖，非 1 时仍打印实际值供审计拒绝。
- **不加锁**：调用方（`heavy-run.sh` / `gate-run.sh`（P5）/ `batch-gate.sh` 的 `--timeout` 外层）负责 host 锁。理由：`heavy-run.sh` 无重入标记，脚本自锁会在已被锁包裹时等到超时（`heavy-run.sh:1-45`；P5 经 `gate-run.sh` 已持锁）。
- 输出 token：`FULL_GATE_CMD=` / `GATE_PARALLEL=` / `GATE_TIMEOUT=` / `TEST_DB_TARGET=`（只读回显 `TUNELOOP_TEST_DB`，不修改 env）/ `FULL_SUITE_EXIT=` / `DURATION_SEC=` / 末行 `RESULT: PASS|FAIL`；退出码 = 被测命令退出码。
- 参数非法（`GATE_GO_PARALLEL` 非整数或 <1）→ `ERROR:` + exit 2（fail-closed，不静默回退）。

### D4 超时：20m → 30m（脚本内）/ 45m（batch gate 外层）

实测全量墙钟 925–996s（15.4–16.6 min），原 `-timeout 20m` 只剩 ~20% 余量，`-p 1` 下更易触顶被判红。故 `gate.sh` 用 `-timeout 30m`，`batch-gate.sh` 的 `TIMEOUT` 默认值 20m → 45m（外层 `timeout` 是兜底，≥ 30m + build）。

### D5 `rerun_flaky` 定义顺序修复（纳入本单，可在审计时剔除）

`scripts/batch-gate.sh:67` 在 `:72` 定义之前调用 `rerun_flaky`，实测 bash 行为为 `command not found` + `FLAKY` 空（本机以最小脚本复现同一结构）。后果：flaky 隔离从未生效，`NEW_FAILURES` 不会剔除重跑通过的用例 —— 而「失败如何判定」正是本 Issue 建议 2 要求说清的事。修复 = 仅把函数定义块上移到调用之前（不改函数体）。若审计认为超出「并行度」范围，回 Architect 拆单，Developer 不得自行删除该修复。

### D6 证明边界（禁止把偶发现象当判据）

`-p 2` 的失败是调度相关的偶发红，本计划**不**以「57P01 是否复现/消失」作为验收判据（不可确定性复现）。验收 = ①口径统一且单一来源（静态，可红绿）；②判据自身有区分力（植入反例被捕获，红绿）；③`-p 1` 下连续两轮全量实测，两轮日志 `SQLSTATE 57P01` 计数为 0、panic 计数为 0、失败集稳定。

### D7 跨仓缺口：pre-ready P5 的默认命令无 `-p`

`~/.config/opencode/scripts/pre-ready-check.sh:1401-1409` 的 `detect_full_gate` 默认返回 `go build ./... && go test ./...`（Go 默认按 `GOMAXPROCS` 并发跑包）。该文件属 opencode 仓库，**本单不修改**：本单在 `AGENTS.md` 写明「全量必须经 `bash scripts/gate.sh`，pre-ready 以 `--full-gate-cmd 'bash scripts/gate.sh'` 调用」，并在 Issue 收尾时建议另立 opencode 单把默认值改为 `scripts/gate.sh`。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `AGENTS.md` | 强制验证清单「批次验收」行（:2086）只写全量命令，无并行度；#2651 块（:2089-2094）4 条未声明并行度与唯一入口 | ①批次行命令改为 `bash scripts/batch-gate.sh --batch <id>`（其默认委托 `bash scripts/gate.sh`），并在行内补「全量唯一入口 `scripts/gate.sh`（固定包串行 `-p 1`）」；②#2651 块新增第 5 条：「全量命令只有一处定义（`scripts/gate.sh`，`-p 1` + `-timeout 30m`）；pre-ready 以 `--full-gate-cmd 'bash scripts/gate.sh'` 调用；禁止在计划/脚本里重写 `-p`」 | `AGENTS.md` 属本仓 `## Core Documents`；Issue「验收」要求「文档与脚本口径一致（verify-2497/2361/2470/2773 与 batch-gate 不再互相矛盾）」，不写清唯一入口则下一轮仍会漂移 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 并行度单一来源 + batch gate 委托：仓库内不再有 `-p 2`；`scripts/gate.sh` 默认串行；`batch-gate.sh --dry-run` 的命令委托给 `gate.sh`；4 个既有 runner 仍为串行；判据对植入反例有区分力 | `scripts/gate.sh`、`scripts/batch-gate.sh`、`scripts/verify-3315.sh` | `bash scripts/verify-3315.sh r1` | 修后工作树；判据同时跑真实树与 `tmp/` 植入副本（`-p 2` 版本 / 非委托版本） | Linux shell（gate 工具链） | 真实树违规数 0；`gate.sh --print` 的 `GATE_PARALLEL` 为 1 且命令含 `-p 1`；`batch-gate.sh --dry-run` 的 `COMMAND` 为 `bash scripts/gate.sh`；植入 `-p 2` 与非委托副本各被捕获 1 次 | `bash scripts/verify-3315.sh r1 > docs/evidence/3315/R1-parallel-contract.txt` |
| R2 flaky 守卫修复：定义先于调用；旧结构（调用在前）实测得到空的 flaky 集合，新结构得到非空集合；判据对逆序植入有区分力 | `scripts/batch-gate.sh`、`scripts/verify-3315.sh` | `bash scripts/verify-3315.sh r2` | 修后工作树；`PATH` 注入桩 `go`（输出 `--- PASS: TestFlaky`）以确定性复现重跑判定 | Linux shell | 定义行号 < 首次调用行号；旧结构夹具 flaky 集合为空；新结构夹具 flaky 集合命中桩用例；逆序植入被捕获；`bash -n` 语法检查通过 | `bash scripts/verify-3315.sh r2 > docs/evidence/3315/R2-flaky-order.txt` |
| R3 文档口径同步：AGENTS.md 声明唯一入口与串行、批次行指向 `batch-gate.sh`、给出 P5 调用方式，旧的无并行度表述被替换 | `AGENTS.md`、`scripts/verify-3315.sh` | `bash scripts/verify-3315.sh r3` | 修后工作树 | 文档 | 5 个特征断言全中：唯一入口段、`-p 1`、批次行委托、P5 `--full-gate-cmd` 提示、旧表述（批次行内的裸全量命令）不再命中 | `bash scripts/verify-3315.sh r3 > docs/evidence/3315/R3-docs.txt` |
| R4 串行全量基线差分实测：连续两轮 HEAD 全量 + 一轮基线全量；HEAD 相对基线无新增失败、无 `57P01`、无 panic；运行使用共享测试库配置（即冲突场景本身） | `scripts/gate.sh`、`scripts/verify-3315.sh` | `bash scripts/verify-3315.sh r4`（heavy：`heavy-run.sh` 逐命令持锁） | 修后 fix commit；基线 = `docs/evidence/3315/claim-base.json` 的 `base_sha`（缺省回落 `git merge-base HEAD origin/develop`）；`TUNELOOP_TEST_DB=tuneloop_test_local`、`TUNELOOP_DB=tuneloop`、独立 `GOCACHE`/`TMPDIR`（同 verify-2497 口径） | Linux + PostgreSQL（本机 15433 可达） | 连续 2 轮 HEAD + 1 轮基线；`FULL_GATE_NEW_FAILURES` 为 0；`SQLSTATE 57P01` 命中 0；panic 命中 0；基线失败集成功取得并记录 `BASELINE_FAIL_COUNT`；产物记录 `TEST_DB_TARGET=tuneloop_test_local` | `bash scripts/verify-3315.sh r4 > docs/evidence/3315/R4-full-gate.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | 修后 fix commit 工作树；`tmp/plant-3315-p2/`（把 `batch-gate.sh` 的默认命令改写为 `-p 2` 原值）、`tmp/plant-3315-raw/`（默认命令改回裸全量、不委托 `scripts/gate.sh`） | `bash scripts/gate.sh --print`；`bash scripts/batch-gate.sh --dry-run`；判据函数对真实树与两个植入目录各跑一次 | `docs/evidence/3315/R1-parallel-contract.txt` | 见 Assertions R1 | 把默认命令改回 `-p 2` → 植入副本被捕获数 0 或真实树违规数非 0；默认命令不委托 `gate.sh` → 委托断言为 0；`gate.sh` 默认并行度改成 2 → 命令断言为 0；`scripts/` 内新增任何 `-p 2` → 违规数非 0 |
| R2 | 修后工作树 + 结构夹具两份（旧序：调用在定义前；新序：定义在调用前）+ `PATH` 桩 `go`（`--- PASS: TestFlaky`）；逆序植入副本一份 | `bash scripts/verify-3315.sh r2` 内部：行号判据 + 结构夹具执行 + 逆序植入判据 | `docs/evidence/3315/R2-flaky-order.txt` | 见 Assertions R2 | 把定义块移回调用之后 → 逆序植入未被捕获或行号断言为 0；桩 `go` 失效导致新结构也拿不到命中 → 新结构命中数为 0；`bash -n` 报错 → 语法断言非 0 |
| R3 | 修后 fix commit 工作树中的 `AGENTS.md` | `grep -F` 特征串（文档结构断言；Owner 口径见 D6 与 `## Input Truth` 的静态行说明） | `docs/evidence/3315/R3-docs.txt` | 见 Assertions R3 | 未写唯一入口 → 入口断言为 0；未写串行 → `-p 1` 断言为 0；批次行未指向 `batch-gate.sh` → 批次断言为 0；未写 P5 调用方式 → 提示断言为 0；旧表述仍存在 → 旧表述消失断言为 0 |
| R4 | 修后 fix commit；基线 = claim-base `base_sha`（`d3ad16a`）；环境钉住 `TUNELOOP_TEST_DB=tuneloop_test_local` + `TUNELOOP_DB=tuneloop` + 独立 `GOCACHE`/`TMPDIR`（共享 run 库配置，即冲突场景）；本节点无 beaconiam、无 `tuneloop` 库 → HEAD 与基线各存在同一组 13 个环境红 | 连续两次 HEAD `bash scripts/gate.sh`（经 `heavy-run.sh` 逐命令持锁）+ 一次基线 `bash scripts/gate.sh`（在 `<repo>/tmp/` 下的 detached worktree 内） | `docs/evidence/3315/R4-full-gate.txt` | 见 Assertions R4 | HEAD 出现基线没有的新失败 → `FULL_GATE_NEW_FAILURES` 非 `0`；基线失败集取不到（worktree/DB 失败）→ 运行直接判红，不得记为 0 新失败；出现 `SQLSTATE 57P01` → 计数非 `0`；出现 panic → 计数非 `0`；只跑 1 轮 HEAD → `GATE_RUNS` 变 `1`；未钉共享库 → `TEST_DB_SHARED` 变 `0` |

### Assertions

- **R1**：`R1_P2_HITS=0`（`scripts/` 内 `-p` 非 1 的命中数）、`R1_GATE_DEFAULT_PARALLEL=1`（`gate.sh --print` 的 `GATE_PARALLEL`）、`R1_GATE_CMD_P1=1`（`--print` 命令含 `-p 1`）、`R1_BATCH_DELEGATES=1`（`batch-gate.sh` 默认 `CMD` 恰为 `bash scripts/gate.sh`）、`R1_BATCH_DRYRUN_GATE=1`（`--dry-run` 的 `COMMAND=` 值等于该委托命令）、`R1_VERIFY_P1=4`（verify-2361/2470/2497/2773 全量行均为 `-p 1` 的数量）、`R1_PLANT_P2_DETECTED=1`、`R1_PLANT_NONDELEGATE_DETECTED=1`（判据对植入副本的命中，证明区分力）。
  - 用户面语义：断言对象是**脚本的可执行契约**（`--print`/`--dry-run` 的真实输出与真实文件内容），不是注释文本；`-p` 命中用「`-p` 后跟非 1 数字」判定，注释里的解释文字不计。
- **R2**：`R2_DEF_BEFORE_CALL=1`（`batch-gate.sh` 内 `rerun_flaky` 定义行号 < 首次调用行号）、`R2_LEGACY_SHAPE_FLAKY_EMPTY=1`（旧序夹具：flaky 集合为空且 stderr 出现 `command not found`）、`R2_FIXED_SHAPE_FLAKY_HIT=1`（新序夹具：桩 `go` 下 flaky 集合命中 `TEST:TestFlaky`）、`R2_PLANT_REVERSED_DETECTED=1`、`R2_BASH_SYNTAX=0`（`bash -n` 退出码）。
- **R3**：`R3_DOC_GATE_ENTRY=1`、`R3_DOC_P1=1`、`R3_DOC_BATCH_ROW=1`、`R3_DOC_P5_HINT=1`、`R3_DOC_OLD_P2_GONE=1`（`AGENTS.md` 内旧「批次行 + 无并行度」表述消失；判据为「批次行内同时出现 `batch-gate.sh` 引用」）。
- **R4**：`GATE_RUNS=2`、`BASELINE_RUNS=1`、`FULL_GATE_NEW_FAILURES=0`、`PANIC_COUNT=0`（HEAD 两轮合计）、`SQLSTATE_57P01=0`（HEAD 两轮 + 基线合计）、`TEST_DB_SHARED=1`。附加信息 token（不入合同）：`FULL_SUITE_EXIT`、`FAIL_COUNT`、`BASELINE_FAIL_COUNT`、`FAIL_COUNT_RUN2`、`DURATION_SEC_RUN1`、`DURATION_SEC_RUN2`、`UNSTABLE_TESTS`（两轮 HEAD 失败集对称差，仅记录）。
  - 判定口径：本节点既有 13 个环境红（无 beaconiam → IAM URL 空；无 `tuneloop` 库）在基线同样存在 → **不以「全量 exit 0」为判据**，而以「HEAD 相对基线无新增失败 + 无 57P01 + 无 panic + 两轮运行稳定」为判据；与 `pre-ready` P5 的基线差分口径一致。
- **provenance**：4 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；对账由 `scripts/verify-lib.sh` 的 `verify_lib_finish` 完成，token 唯一源是本计划 `## Evidence Contract`。
- **全局负例**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`BAD_ARTIFACT:`、`EMIT_INVALID:`。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3315/R1-parallel-contract.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3315/R2-flaky-order.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3315/R3-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3315/R4-full-gate.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3315.sh r1 > docs/evidence/3315/R1-parallel-contract.txt` | `docs/evidence/3315/R1-parallel-contract.txt` | exit 0；首行 provenance；`scripts/` 内并行度违规计数、`gate.sh --print` 的并行度与命令、`batch-gate.sh` 默认命令与 `--dry-run` 输出、4 个既有 runner 的串行命中数、两个植入副本的捕获数；末行 `RESULT: PASS` | `R1_P2_HITS=0`、`R1_GATE_DEFAULT_PARALLEL=1`、`R1_GATE_CMD_P1=1`、`R1_BATCH_DELEGATES=1`、`R1_BATCH_DRYRUN_GATE=1`、`R1_VERIFY_P1=4`、`R1_PLANT_P2_DETECTED=1`、`R1_PLANT_NONDELEGATE_DETECTED=1` | 默认命令改回 2 路并行 → 植入捕获数变 `0` 或违规数非 `0`；默认命令不委托 → 委托断言变 `0`；`scripts/gate.sh` 默认并行度改 2 → 命令断言变 `0`；只保留 3 个串行 runner → 串行命中数变 `3` | dev |
| R2 | `bash scripts/verify-3315.sh r2 > docs/evidence/3315/R2-flaky-order.txt` | `docs/evidence/3315/R2-flaky-order.txt` | exit 0；首行 provenance；`rerun_flaky` 定义与首次调用的行号关系、旧序夹具与新序夹具的 flaky 集合、逆序植入捕获数、`bash -n` 退出码；末行 `RESULT: PASS` | `R2_DEF_BEFORE_CALL=1`、`R2_LEGACY_SHAPE_FLAKY_EMPTY=1`、`R2_FIXED_SHAPE_FLAKY_HIT=1`、`R2_PLANT_REVERSED_DETECTED=1`、`R2_BASH_SYNTAX=0` | 定义块移回调用之后 → 行号断言变 `0`；桩 `go` 缺失导致新序也拿不到命中 → 命中断言变 `0`；逆序植入未被判据捕获 → 捕获断言变 `0`；语法错误 → 语法断言非 `0` | dev |
| R3 | `bash scripts/verify-3315.sh r3 > docs/evidence/3315/R3-docs.txt` | `docs/evidence/3315/R3-docs.txt` | exit 0；首行 provenance；`AGENTS.md` 的 5 个文档特征断言；末行 `RESULT: PASS` | `R3_DOC_GATE_ENTRY=1`、`R3_DOC_P1=1`、`R3_DOC_BATCH_ROW=1`、`R3_DOC_P5_HINT=1`、`R3_DOC_OLD_P2_GONE=1` | 未写唯一入口 → 入口断言变 `0`；批次行仍指向裸全量命令 → `R3_DOC_OLD_P2_GONE` 变 `0`；未提 P5 调用方式 → 提示断言变 `0`；未提串行 → `-p` 断言变 `0` | dev |
| R4 | `bash scripts/verify-3315.sh r4 > docs/evidence/3315/R4-full-gate.txt` | `docs/evidence/3315/R4-full-gate.txt` | exit 0；首行 provenance；HEAD 两轮与基线一轮的轮次数、相对基线的新增失败数、panic 与 `SQLSTATE 57P01` 合计、共享测试库标记；末行 `RESULT: PASS` | `GATE_RUNS=2`、`BASELINE_RUNS=1`、`FULL_GATE_NEW_FAILURES=0`、`PANIC_COUNT=0`、`SQLSTATE_57P01=0`、`TEST_DB_SHARED=1` | HEAD 出现基线没有的新失败 → `FULL_GATE_NEW_FAILURES` 非 `0`；基线失败集取不到 → 判红（不得记 `0`）；只跑 1 轮 HEAD → `GATE_RUNS` 变 `1`；日志出现 `SQLSTATE 57P01` → 计数非 `0`；出现 panic → 计数非 `0`；未钉共享测试库 → 共享断言变 `0` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 并行度约定冲突 | `scripts/batch-gate.sh:18` vs `scripts/verify-2497.sh:447` / `verify-2361.sh:58` / `verify-2470.sh:207,209` / `verify-2773.sh:218` | 前者 `-p 2`，后者全为 `-p 1`；全仓 `grep -rn -- "-p 2" scripts docs/ops AGENTS.md` 仅命中 `batch-gate.sh:18` |
| 单一入口缺失 | `ls scripts/gate*` | 无命中；`git check-ignore scripts/gate.sh` 未忽略（可新增并入库） |
| flaky 守卫缺陷 | `scripts/batch-gate.sh:65-71`、`:72-87` | 调用（`:67`）先于定义（`:72`）；最小脚本复现同结构 → `f: command not found` 且变量为空 |
| P15 消费面 | `~/.config/opencode/scripts/pre-ready-check.sh:1051-1105` | 只解析 `source`/`source_tree`/`result`/`timeout`/`marker`，**不解析 `COMMAND=`** |
| P5 默认命令（跨仓） | `~/.config/opencode/scripts/pre-ready-check.sh:1401-1409`、`:155`（`--full-gate-cmd`） | 默认无 `-p`；本单以 `--full-gate-cmd 'bash scripts/gate.sh'` 调用，文件本身不改 |
| 共享测试库机制 | `backend/handlers/main_test.go:22-60`、`backend/services/testdb_2949_test.go:54-64` | handlers 解析 `TUNELOOP_TEST_DB > tuneloop_test_<node>_<hash>`；services 解析 `TUNELOOP_TEST_DB > TUNELOOP_DB > tuneloop` → 钉住 `TUNELOOP_TEST_DB` 时两者同库 |
| 可复现的钉住方式 | `scripts/verify-2497.sh:44-58` | `TUNELOOP_TEST_DB=tuneloop_test_local`、`TUNELOOP_DB=tuneloop`、`TMPDIR`/`GOCACHE` 落仓库 `tmp/` |
| 历史实测基线 | `docs/evidence/batch/2026-11-26-B|2026-11-27-2622|2026-12-03-2940|2026-12-03-2949/full-gate.txt` | 973s（`-p 2`）vs 925s/996s（`-p 1`）；`FLAKY_TESTS=` 恒空 |
| 本机 heavy 位置 | `bash ~/.config/opencode/scripts/heavy-exec.sh --check` | `MODE=local`（无远端委托） |
| 本机 PostgreSQL | `ss -ltn | grep -E ':5432|:15433'` | 两个端口均在监听（全量套件可本地执行） |

**差异核对与损坏输入拒绝**

- Issue 正文「`scripts/batch-gate.sh:18`」与当前文件一致（`-p 2` 仍在第 18 行），无需修正正文。
- 正文建议的 `scripts/gate.sh` 目前不存在 → 本单新增；若后续发现同名文件被并发引入，`/work` 先 HOLD 并回 Architect（不得覆盖他人文件）。
- `TUNELOOP_TEST_DB` 若被设成非 `tuneloop_test*` 名称，handlers 的 `validateTestDBName` 会硬失败 → R4 必须显式钉住 `tuneloop_test_local`，不得依赖节点 env。
- 全量套件若出现与本次改动无关的既有失败：**不得修改本计划的期望值**，按 `escalation_router.sh --cause plan_gap` 退回 Architect（附 `scripts/batch-gate.sh --baseline <claim-base>` 的差分产物），由 Architect 出 Rev 2 决定是否改用基线差分判据。

**工具预检（light 边界）**

- 本轮只用 `gh issue view` / `git log|grep|show` / `grep` / `sed` / `ls` / `ss` / `bash -n`（未执行的脚本仅静态阅读）；未运行 `go build`、全量套件、`make`、全量 pre-ready，未创建 worktree。
- `/work` 的重命令（`scripts/verify-3315.sh r4` 内含两轮全量）必须经 `~/.config/opencode/scripts/heavy-run.sh --` 逐命令持锁；`gate.sh` 自身不加锁（D3）。
- **产物对账需要两遍**：`contract-tokens.sh --verify` 校验的是**全部 4 行**，单行首次生成时其余产物尚不存在 → 首遍产物会含 `BAD_ARTIFACT:` 且末行 `RESULT: FAIL`。正确顺序：先按 R1→R4 各生成一次，再按同一顺序重跑一遍覆盖（第二遍对账时 4 份产物齐备）。最终提交的 4 份产物每份都必须以 `RESULT: PASS` 结尾。
- 静态行的适用范围（R1 的植入断言 / R2 的行号与夹具 / R3 的文档特征）：它们是**脚本结构断言**，不是业务行为证据；行为证据只由 R4（两轮真实全量）承担，禁止用 R1–R3 替代 R4。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 采用 Issue 建议 1：全量固定 `-p 1`（不保留 2 路并行） | Architect | 实测数据：`-p 2` 973s vs `-p 1` 925–996s（`docs/evidence/batch/*/full-gate.txt`）→ 并行无可测收益；冲突只表现为偶发红 | 若 Owner 要求保留 2 路：需给出可复现的失败判定规则，回 Architect 重写 R1/R4 |
| **D2** 并行度单一来源：`scripts/gate.sh`；`batch-gate.sh` 默认 `CMD="bash scripts/gate.sh"` | Architect | Issue「建议」第 2 段明确建议新增统一入口；只有一处字面量才能止住漂移 | 若不新增 gate.sh：R1 的委托断言与 R3 的唯一入口段失效，需回 Architect 降级为「仅改 batch-gate」 |
| **D3** `gate.sh` **不自锁**（不加 `heavy-run.sh`，不做重入检测） | Architect | `heavy-run.sh` 无重入标记；P5 经 `gate-run.sh` 已持锁，自锁会等到 3600s 超时（D3 证据：`heavy-run.sh` 头部与锁实现） | 若要求自锁：必须先给 `heavy-run.sh` 加重入标记，属另一单 |
| **D4** 超时：`gate.sh` 内部 `-timeout 30m`，`batch-gate.sh` 外层默认 45m | Architect | 实测 925–996s，20m 余量不足 25%；双层超时均为兜底 | 若坚持 20m：全量偶发超时被判红的风险由 Owner 承担，需在 Issue 记录 |
| **D5** `rerun_flaky` 定义顺序修复纳入本单 | Architect | 与本 Issue「失败如何判定」直接相关；改动仅函数定义位置，不改语义；有红绿证据（R2） | 若审计判为超范围：回 Architect 拆单，Developer 不得删该修复，也不得在未修复状态下宣称 flaky 守卫可用 |
| **D6** 验收判据 = 口径统一（静态 + 红绿）+ **基线差分**全量（R4：HEAD 两轮 vs claim base 一轮） | Architect | 本节点无 beaconiam / 无 `tuneloop` 库，13 个环境红在基线同样存在（先红后红，已实测）；`pre-ready` P5 也是基线差分口径，两者一致 | 若 Owner 要求「真绿全量」：先 provisioning（D10），Rev 3 再恢复绿判据；不得由 Developer 改判据 |
| **D7** pre-ready 的 P5 默认命令（opencode 仓库）不在本单修改；本单只写调用约定 `--full-gate-cmd 'bash scripts/gate.sh'` | Architect | 跨仓边界（修改的是 `~/.config/opencode/scripts/pre-ready-check.sh`），本单文件清单不含该文件 | 若要求本单一并修：回 Architect 拆出 opencode 单，避免跨仓混改 |
| **D8** `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` | Architect | 两个标签仅标注状态/工作量，不派生检查模块 | 已登记（本行），不静默忽略 |
| **D9** 历史 runner（`verify-2434.sh:141`、`verify-2445.sh:160`、`verify-2519.sh:295` 等）全量行仍无 `-p` | Architect | 这些是历史 Issue 的冻结证据执行器（`scripts/tests/verify-runners-allowlist.txt` 只减不增），改动会使历史产物无法重放；活跃路径只有 `batch-gate.sh` + P5 | 若要求全仓收敛：另立单，逐个评估产物重放影响 |
| **D10** 本节点（gate 执行机）无 beaconiam（`:5561` 未监听、无 `BEACONIAM_*`）、无 `tuneloop` 库、`ssh work` 不可解析 → 全量只能按基线差分判定 | Architect | 实测：`ss -ltn` 无 5561、`FATAL: database "tuneloop" does not exist`、`Could not resolve hostname work`、`heavy-exec.sh --check` = `MODE=local` | 需真绿 → Owner 授权建库 + 起 beaconiam（O2），另立 provisioning 单；本单不含 |
| **D11** `docs/evidence/3315/claim-base.json`（认领运行时产物）与 `docs/evidence/3315/escalation-3315.md`（升级说明快照）纳入 Files | Architect | 两者已在分支 `issue-3315` 的 evidence 目录内；不登记会被 pre-ready P6 判越界 | 若要求不入库：Dev 用 `git rm --cached` + `--allow-file` 处理，同时改 Files（需 Architect 改 Rev 3） |

## Out of Scope

- **不改 `backend/**`**：本单零 Go 代码/测试改动；共享测试库机制（`handlers/main_test.go`、`services/testdb_2949_test.go`）不动。
- **不做「按包隔离测试库」改造**（真正解除并行的前提）：另立单；本单只固定串行。
- **不改 `~/.config/opencode/**`**（pre-ready P5 默认命令、plan-lint、gate-run）：跨仓，见 D7。
- **不改历史证据执行器**（`verify-2434/2445/2519` 等无 `-p` 的全量行）：见 D9，历史产物需可重放。
- **不改 `docs/evidence/batch/**` 历史产物**：仅新增 `docs/evidence/3315/` 与（如需）新批次目录。
- **不新增 `scripts/tests/**` 用例**：本单验证由 `scripts/verify-3315.sh` 承担；若要求把判据纳入常驻测试，另立单。
- **不改限流/锁语义**：`heavy-run.sh`、`lock-dir.sh`、`gate-run.sh` 零 diff。
- **不处理 `-p 2` 时代历史产物中的 `FLAKY_TESTS=` 空值**：仅作为 D5 的旁证引用。

## Files（变更文件清单）

- `scripts/gate.sh`
- `scripts/batch-gate.sh`
- `scripts/verify-3315.sh`
- `AGENTS.md`
- `docs/evidence/3315/plan.md`
- `docs/evidence/3315/claim-base.json`
- `docs/evidence/3315/escalation-3315.md`
- `docs/evidence/3315/evidence.json`
- `docs/evidence/3315/pre-ready-3315.json`
- `docs/evidence/3315/R1-parallel-contract.txt`
- `docs/evidence/3315/R2-flaky-order.txt`
- `docs/evidence/3315/R3-docs.txt`
- `docs/evidence/3315/R4-full-gate.txt`

### Workload

- Size: M
- Basis: 4 个实现/文档文件（新增 `scripts/gate.sh`、改 `scripts/batch-gate.sh`、新增 `scripts/verify-3315.sh`、改 `AGENTS.md`）+ 4 条证据行；R4 由「两轮全绿」改为「HEAD 两轮 + 基线一轮的差分」，证据成本约 3 次全量（本机红态 ~160s/轮）；无 migration / 无 API / 无 DB schema 变更 / 无跨仓改动
- Confidence: medium

## Dependencies

无

*Model: opencode-go/deepseek-v4.1-flash*



