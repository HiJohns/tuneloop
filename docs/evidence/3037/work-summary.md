## Work Summary — #3037 scan-bind-code.sh `--write-baseline` 终态快照再生成

### 修改内容

| 文件 | 改动 |
|------|------|
| `scripts/scan-bind-code.sh` | ① 落盘分支拆成 3 种模式：`freeze`（既有：尚无基线且 `live_handwritten` 非空）、`terminal`（**新增**：基线存在且 `live_handwritten==[]`、无锚点漂移 → 按 `baseline_order` 重写 `class`/`code`/`line`，行集合与顺序不变）、`rebuild`（**新增**：显式 `--rebuild-anchors` 且有漂移 → 行集合 = `live_handwritten`，输出 `BASELINE_REBUILT=1`；重建结果为空时只写头注 + `WARN:REBUILD_EMPTY`）；② 未传 `--rebuild-anchors` 时漂移一律不写盘（`BASELINE_WRITTEN=0`），`--check` 继续 `BASELINE_MISS`/`HANDWRITTEN_NEW` 判红；③ 头注数字改为本次写入派生（`HANDWRITTEN_BIND_SITES` / `HANDWRITTEN_OK` / `HANDWRITTEN_ALLOWLISTED`），删除写死的 `88`；④ `--self-test` 新增 `terminal` / `drift` / `rebuild` 三个夹具与 6 个新 token + `USAGE_FLAG`；⑤ 用法块与 `--help` 同步 `--rebuild-anchors`；⑥ 参数解析改为循环（`--rebuild-anchors` 只能与 `--write-baseline` 组合，否则 exit 2）。**判红口径未改**（`VIOLATION` / `BASELINE_MISS` / `HANDWRITTEN_NEW` / `UNRESOLVED` / `ANCHOR_MISS` 语义、退出码 0/1/2、既有 token 名称与取值全部保持）。 |
| `scripts/verify-3037.sh` | 新增证据执行器：`r1`（`--self-test` 11 夹具，既有 10 token 不回归 + 6 新 token + `USAGE_FLAG`）、`r2`（真实 `backend/handlers` 终态再生成，`BIND_BASELINE_FILE` 指向 tmp 目录下的副本，断言行集合相等 / 幂等 / 真实基线未被改动 / `--check` 绿）、`r3`（红绿：把落盘条件回退为修前形态的脚本副本 `BASELINE_WRITTEN=0` + `--check` 仍红 vs 原脚本 `BASELINE_WRITTEN=1` + `--check` 绿）。产物首行 provenance、末行 `RESULT: PASS|FAIL`，`dirty=true` 直接 FAIL。 |

未改：`docs/ops/bind-handwritten-baseline.txt`（终态快照归 #2882，本单只提供再生成能力，真实基线 sha256 未变）、任何 `backend/**`（`backend/handlers`、`backend/bindmsg`）、判红口径与既有 8 个 self-test 夹具期望值、扫描范围（仍只扫 `backend/handlers`）。

### Commit / Remote

- fix commit：`83f696930`（fix(issue-3037): 闸门支持终态基线快照再生成与显式 --rebuild-anchors）
- evidence commit：docs(evidence): issue-3037（R1–R3 产物 + evidence.json + work-summary + changed-files）
- remote：`origin/issue-3037`（fix 与证据均已 push，见 P13）

### 根因与修法（红绿实证）

**根因（与计划 §0、Issue 现象一致）**：落盘分支 `if mode != 'check' and bootstrap and not baseline_rows and live_handwritten:`。S2–S5 迁移完成后 `live_handwritten`（只收 `VIOLATION_MIXED/PURE/UNHANDLED`）恒为空 → 该分支恒不进入 → 终态 `--write-baseline` 是 no-op（`BASELINE_WRITTEN=0`），锚点漂移没有任何受支持的再生成路径。

**红绿实证（同一真实基线副本 87 行）**：

| 阶段 | 命令 | 结果 |
|------|------|------|
| 修前（`git show origin/develop:scripts/scan-bind-code.sh`，同一 tmp 目录副本） | `BIND_SCAN_ROOT=$PWD BIND_BASELINE_FILE=tmp/neg/r2/baseline.txt bash tmp/neg/scan-prefix.sh --write-baseline` | `BASELINE_WRITTEN=0`（no-op）、`BASELINE_DIFF=87`、文件仍 87 行 |
| 修后（本单脚本，同一副本） | `BIND_BASELINE_FILE=<tmp 副本> bash scripts/scan-bind-code.sh --write-baseline` | `BASELINE_WRITTEN=1`、`BASELINE_ROWS=87`、`ROWS_EQUAL=1`、`CHECK_EXIT=0`、`BASELINE_DIFF=0` |
| 回退对照（`r3`，脚本副本落盘条件退回修前形态） | `bash scripts/verify-3037.sh r3` | `RED_BASELINE_WRITTEN=0` / `RED_CHECK_EXIT=1`；原脚本 `GREEN_BASELINE_WRITTEN=1` / `GREEN_CHECK_EXIT=0` |

`--self-test` 新增断言的红样（tmp 目录下的脚本副本，只保留 `freeze` 落盘条件）：`SELF_TEST_TERMINAL_WRITE=0`、`SELF_TEST_DRIFT_NO_WRITE=0`、`SELF_TEST_REBUILD=0`、`SELF_TEST_HEADER_NO_HARDCODE=0`、`USAGE_FLAG=0`、`SELFTEST_EXIT=1`；旧 8 个 token 取值不变（红因落在新增能力，不是改写旧夹具）。

### Accepted Plan 对照（7/7）

| 计划项 | 状态 |
|--------|------|
| B1 `terminal` 写盘分支（行集合不变，列取实测） | 完成（`write_kind='terminal'`，按 `baseline_order` 重写） |
| B2 头注去硬编码（派生 `BIND_SITES`/`OK`/`ALLOWLISTED`） | 完成（`hdr_sites`/`hdr_ok`/`hdr_allow` 派生；无 `88`） |
| B3 `--rebuild-anchors`（仅 `--write-baseline`；未传不写；空重建只写头注 + `WARN:REBUILD_EMPTY`） | 完成 |
| B4 `--self-test` 新增 `terminal`/`drift`/`rebuild` 夹具 | 完成（11 夹具，`SELFTEST_EXIT=0`） |
| B5 用法/`--help` 同步 | 完成（`USAGE_FLAG=1`；`--rebuild-anchors` 无 `--write-baseline` 时 exit 2） |
| B6 `scripts/verify-3037.sh`（r1/r2/r3，provenance + `RESULT:`） | 完成 |
| 判红口径/既有夹具不变（D2/D4） | 完成（旧 10 个 token 逐项相等） |

### Verification Matrix（3/3）

| 行 | 状态 | 证据 |
|----|------|------|
| R1 self-test 11 夹具全绿，既有 token 不回归，新增终态/漂移/重建 | PASS | `docs/evidence/3037/R1-self-test.txt`（`SELFTEST_EXIT=0`、`SELF_TEST_TERMINAL_WRITE=1`、`SELF_TEST_TERMINAL_CHECK=0`、`SELF_TEST_DRIFT_NO_WRITE=1`、`SELF_TEST_DRIFT_RED=1`、`SELF_TEST_REBUILD=1`、`SELF_TEST_HEADER_NO_HARDCODE=1`、`USAGE_FLAG=1`） |
| R2 真实仓库终态再生成（副本隔离）+ 幂等 | PASS | `docs/evidence/3037/R2-real-repo.txt`（`BASELINE_WRITTEN=1`、`BASELINE_ROWS=87`、`ROWS_EQUAL=1`、`CHECK_EXIT=0`、`BASELINE_DIFF=0`、`REGEN_IDEMPOTENT=1`、`REAL_BASELINE_UNTOUCHED=1`） |
| R3 红绿实证：回退落盘条件即失效 | PASS | `docs/evidence/3037/R3-red-green.txt`（`RED_BASELINE_WRITTEN=0`、`RED_CHECK_EXIT=1`、`GREEN_BASELINE_WRITTEN=1`、`GREEN_CHECK_EXIT=0`） |

### Evidence Contract

| 行 | 结果 | 产物 |
|----|------|------|
| R1 | PASS | `docs/evidence/3037/R1-self-test.txt` |
| R2 | PASS | `docs/evidence/3037/R2-real-repo.txt` |
| R3 | PASS | `docs/evidence/3037/R3-red-green.txt` |

清单：`docs/evidence/3037/evidence.json`（schema v1，3 行各恰好一条记录、`pass=true`、`dirty=false`）。

### G0 Golden Acceptance

| 行 | artifact | assertions |
|----|----------|-----------|
| R1 | `docs/evidence/3037/R1-self-test.txt` | 11 夹具；既有 10 token 与修前基线逐项相等；`SELF_TEST_TERMINAL_WRITE=1`、`SELF_TEST_TERMINAL_CHECK=0`、`SELF_TEST_DRIFT_NO_WRITE=1`、`SELF_TEST_DRIFT_RED=1`、`SELF_TEST_REBUILD=1`、`SELF_TEST_HEADER_NO_HARDCODE=1`、`USAGE_FLAG=1`；末行 `RESULT: PASS` |
| R2 | `docs/evidence/3037/R2-real-repo.txt` | `PRECONDITION_FAIL=0`、`WRITE_EXIT=0`、`BASELINE_WRITTEN=1`、`BASELINE_ROWS=87`、`ROWS_EQUAL=1`、`CHECK_EXIT=0`、`BASELINE_DIFF=0`、`REGEN_IDEMPOTENT=1`、`REAL_BASELINE_UNTOUCHED=1`；末行 `RESULT: PASS` |
| R3 | `docs/evidence/3037/R3-red-green.txt` | `RED_BASELINE_WRITTEN=0`、`GREEN_BASELINE_WRITTEN=1`、`RED_CHECK_EXIT=1`、`GREEN_CHECK_EXIT=0`；末行 `RESULT: PASS` |

### 验证层级

- 本单只改 bash + inline python3 脚本，**未改 Go / 前端**：不执行 `go build` / `go test` / `npm build`（按计划 §Gate：`BUILD_SKIPPED=script-only`）。
- 定向验证：`bash scripts/scan-bind-code.sh --self-test`（11 夹具）+ 真实仓库 `--check`（`SCAN_EXIT=0`）+ 真实仓库副本 `--write-baseline`（`BASELINE_WRITTEN=1`）。
- 判定口径不变，因此真实仓库 `--check` 仍需 `SCAN_EXIT=0`（已核）。

### Dependency Order / 验收规则

- 无前置层依赖（计划 `## Dependencies`：无）。
- 未修改任何验收工具/规则口径（`VIOLATION` / `BASELINE_MISS` / `HANDWRITTEN_NEW` / `UNRESOLVED` / `ANCHOR_MISS`、退出码、既有 token 全部保持）；`docs/ops/bind-handwritten-baseline.txt` 未改。
- 无延期项、无 `waitForConfirm` 侧待办。

### 证据真实性 / 持久化

- 三份产物均在 `docs/evidence/3037/`（仓库可见、非 tmp 目录），首行 provenance 指向 fix commit 83f696930b18bbb5ac48231e2cb8bdd52dfff0f4 且 dirty=false。
- R2 不写真实基线（`REAL_BASELINE_UNTOUCHED=1`，`git status` 干净）；R3 只在 tmp 目录副本上做回退对照。

*Model: DeepSeek V4.1 Flash 1017*
