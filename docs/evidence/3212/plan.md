## Accepted Plan (Rev 1)

Issue: #3212 — [Bug] trunk 自检红：verify-runners-use-lib 在 develop 上命中 scripts/verify-2949.sh 未 source verify-lib
Checks-Index: v1
Tags: bug,scripts,verification

### 目标（一句话）

把 `scripts/verify-2949.sh` 改造为 #3046 契约形态（`source scripts/verify-lib.sh` + `verify_lib_provenance` / `verify_lib_finish` + `selfcheck` 接线自检），使 trunk 守卫 `scripts/tests/test_verify_runners_use_lib.sh` 在 `origin/develop` 上恢复绿色，并证明该守卫仍能抓出「删掉 source 行」的违规 runner。

### 根因与范围（Input Truth 结论）

- **根因**：#2949 的证据 runner `scripts/verify-2949.sh`（2026-12-06 合入）晚于 #3046 的守卫规则，仍用旧范式（自拼 provenance + 自写 `# RESULT: PASS (rN)`），且未进 `scripts/tests/verify-runners-allowlist.txt`。allowlist 政策「只减不增」（#3046 D3）→ 补 allowlist 不是合法修法。
- **analyze 只读实测（本节点，`git rev-parse --short HEAD` = `00b339c04d69`）**：
  - `bash scripts/tests/test_verify_runners_use_lib.sh` → `FAIL: runners missing 'source scripts/verify-lib.sh': scripts/verify-2949.sh`、`RUNNERS_NONCOMPLIANT=1`、`ALLOWLIST_BASELINE=252`、`ALLOWLIST_COUNT=252`、`ALLOWLIST_SHRINK_OK=1`、`UNLISTED_FAIL=1`、`SELFTEST_EXIT=1`、`RESULT: FAIL`（exit 1）。非合规 runner **恰好 1 个**（`git ls-files 'scripts/verify-*.sh'` 共 302 个）。
  - `bash scripts/contract-tokens.sh --plan docs/evidence/2949/plan.md --lint-plan` → `LINT: PASS`。
  - `bash scripts/contract-tokens.sh --plan docs/evidence/2949/plan.md --issue 2949 --verify` → `VERIFY_HIT=38`、`VERIFY_MISS=0`、`VERIFY_MISMATCH=0`、`VERIFY: PASS`（既有 8 份产物仍满足 #2949 原合同）。
  - `. scripts/verify-lib.sh && verify_lib_provenance 2949 && verify_lib_finish 2949` → 首行 `# build=1.0.<12 位短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`，exit 0（证明改造后 `selfcheck` 可确定性 exit 0）。
- **处置选择**：Issue 给出二选一。选 **方案 1（改造 runner）**，不选删除：`scripts/verify-2949.sh` 仍是 `docs/evidence/2949/` 8 条合同行（r1–r8）的唯一可复现生成器；删除会让已关闭 Issue 的证据链失去重放入口，而 #2949 的计划仍被 `docs/evidence/2949/plan.md` 引用。
- **不重跑 #2949 业务模式**：r1–r4 需要 PostgreSQL 15433 + go 工具链、r7 会重跑 #2949 自己的 pre-ready，与「接线改造」无关，且会改写已关闭 Issue 的证据链（build/commit/provenance 全变）。既有 8 份产物当前 `VERIFY: PASS`，本单用 `selfcheck`（真实执行 provenance + 合同对账）证明新接线可运行（口径同 #3125 D4）。

### 变更清单（逐项可执行）

#### A. `scripts/verify-2949.sh` 机械改造（单个文件，同一套改动）

1. **接线**：在 `REPO="$(git rev-parse --show-toplevel)"` + `cd "$REPO"` + `ISSUE=2949` 之后、`FIX_SHA` 解析与 `mkdir -p "$EVIDENCE_DIR" "$CLEANUP_DIR"` 之前插入
   ```bash
   # shellcheck source=scripts/verify-lib.sh
   . "$REPO/scripts/verify-lib.sh"
   ```
2. **模式白名单 + `selfcheck` 分支**：顶层 `case "$MODE"` 追加 `selfcheck`；用法注释追加一行
   `#   selfcheck   只做接线自检（provenance + 合同对账），不跑 go / PG`；接线之后立即插入
   ```bash
   if [ "$MODE" = "selfcheck" ]; then
     verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
     verify_lib_finish "$ISSUE"
     exit $?
   fi
   ```
   该分支不写任何产物（stdout 由调用方收集），不触发 go / PG / `heavy-run.sh`，不污染 `docs/evidence/2949/`。
3. **首行 provenance 改用 lib**：`provenance_head()` 内删除自拼 `dirty` 检测，首行改为
   `FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE" || return 2`；保留原有 `GENERATED_AT_HEAD=<FIX_SHA>`、`BASE_TREE=<BASE_SHA>`、`MODE=<mode>` 三行（#2949 计划 §7 依赖这三行）。
4. **末行 RESULT 改用 lib 对账**（替换文件末尾的 `printf '# RESULT: PASS (%s)\n'` / `printf '# RESULT: FAIL (%s)\n'`）：
   ```bash
   if [ "${RESULT_FAILED:-0}" = "0" ]; then
     verify_lib_finish "$ISSUE"
     exit $?
   fi
   verify_lib_result fail
   exit 1
   ```
   断言失败路径必须写 `RESULT: FAIL`，**不得**由合同对账追加 `RESULT: PASS`（#3125 修复轮教训）。
5. **头部注释**追加一行：`# #3046/#3212：source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账；selfcheck 只做接线自检。`

**保持不变（红线）**：r1–r8 的 token 名称/期望值、`-run` 选择器、`res`/`overall`/`tok`/`skips`、per-row 测试库名与 `drop_db`、红段基线树（`BASE_SHA` / `R8_BASE_SHA` / `claim-base.json`）、`heavy-run.sh` 取锁；`docs/evidence/2949/**` 零改动；`scripts/tests/verify-runners-allowlist.txt` 与 `scripts/tests/test_verify_runners_use_lib.sh` 一行不改。

#### B. 新增 `scripts/verify-3212.sh`（本单证据执行器，4 个模式）

自身遵守 #3046 契约：`. "$REPO/scripts/verify-lib.sh"`、首行 `verify_lib_provenance 3212`、每次运行末尾 `verify_lib_finish 3212 >> "$OUT"`（退出码取 lib 返回码）；不做任何产品代码 go / PG 重命令；`TMPDIR`/临时目录全部落在仓库 `tmp/`。模式：

- `r1` 守卫真实扫描：跑 `bash scripts/tests/test_verify_runners_use_lib.sh`，原样收录输出并转出 `GUARD_EXIT` / `RUNNERS_NONCOMPLIANT` / `ALLOWLIST_BASELINE` / `ALLOWLIST_COUNT` / `ALLOWLIST_SHRINK_OK` / `UNLISTED_FAIL` / `SELFTEST_EXIT`。
- `r2` 改造形态 + 接线自检：静态断言 `scripts/verify-2949.sh` 含 `source|.` + `verify-lib.sh` 行、`verify_lib_provenance`、`verify_lib_finish`、`selfcheck`（`SHAPE_CHECKS=4` / `SHAPE_BAD=0`）；真实执行 `bash scripts/verify-2949.sh selfcheck`（`SELFCHECK_EXIT=0`、stdout 含 provenance 行 → `WIRING_PROVENANCE=1`、含 `RESULT: PASS` → `WIRING_RESULT=1`）；负例（真实执行）：`tmp/` 副本删掉 `verify-lib.sh` 行后 `selfcheck` 必须非 0 → `SELFCHECK_NEG_NONZERO=1`。
- `r3` #2949 原合同对账：跑 `bash scripts/contract-tokens.sh --plan docs/evidence/2949/plan.md --issue 2949 --verify`，转出 `VERIFY_HIT` / `VERIFY_MISS` / `VERIFY_MISMATCH`；逐份检查 8 个 `docs/evidence/2949/R*.txt` 首行 provenance 与末行 `RESULT:`（`EXISTING_PROV` / `EXISTING_RESULT`）；负例（真实执行）：把 `docs/evidence/2949/` 复制到 `tmp/` 后删掉 `R1` 副本里的一条 token → `--verify --dir <副本根>` 必须 `VERIFY_MISS>=1` → `DRIFT_DETECTED=1`（证明对账不是恒绿）。
- `r4` 守卫负例（红→绿）：备份 `scripts/verify-2949.sh` → 删掉其中 `verify-lib.sh` 相关行 → 跑守卫（必须 `RUNNERS_NONCOMPLIANT=1` 且点名该文件）→ 无论成败由 `trap` + `git checkout --` 恢复 → 再跑守卫必须回绿；转出 `NEG_GUARD_RC` / `NEG_NONCOMPLIANT` / `NEG_LISTED` / `CLEAN_GUARD_RC` / `CLEAN_NONCOMPLIANT`，并自证恢复干净（`git diff --quiet -- scripts/verify-2949.sh`）。

`FIX_REF` 解析：优先环境变量，其次 `git log --grep="^fix(issue-3212)" -1`，缺失回落 `HEAD`（与 #3125 一致；因此本单 fix commit 的提交信息必须以 `fix(issue-3212):` 开头）。

**两遍口径**：`verify_lib_finish` 按合同对账**全部 4 行**，首次通跑时后续产物尚未落盘 → `r1`/`r2` 会是 `RESULT: FAIL`（预期）。按 `r1→r2→r3→r4` 落盘一遍后再跑一遍，以**第二遍**（产物齐备）的 `exit 0` / `RESULT: PASS` 作为验收值（同 #3125 多行 runner 口径）；`evidence.json` 记录计划合同原文的命令与第二遍的 exit 0。

#### C. 执行顺序（/work）

1. 把最新 Accepted Plan 评论逐字写入 `docs/evidence/3212/plan.md`（用 `plan-source.sh --issue 3212 --fresh` 自检）。
2. 实施 A（`scripts/verify-2949.sh` 改造）与 B（新增 `scripts/verify-3212.sh`），提交 `fix(issue-3212): ...`。
3. 在干净树、fix commit 之上按 `r1→r2→r3→r4` 跑两遍；以第二遍的产物与 `RESULT: PASS` 为准。
4. 生成 `docs/evidence/3212/evidence.json`（`checks_applied` 非空且含 baseline 模块）并提交，再跑 `pre-ready-check.sh 3212` 产出 `docs/evidence/3212/pre-ready-3212.json`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 守卫真实扫描转绿（trunk 不变量） | scripts/tests/test_verify_runners_use_lib.sh（只读，不改） | `bash scripts/verify-3212.sh r1` | issue-3212 干净树 + `scripts/verify-2949.sh` 已改造 | Linux host（纯 bash + git） | `GUARD_EXIT=0`、`RUNNERS_NONCOMPLIANT=0`、`ALLOWLIST_BASELINE=252`、`ALLOWLIST_COUNT=252`、`ALLOWLIST_SHRINK_OK=1`、`UNLISTED_FAIL=1`、`SELFTEST_EXIT=0`、`RESULT: PASS` | R1 |
| R2 runner 改造形态 + 接线可执行 | `scripts/verify-2949.sh` | `bash scripts/verify-3212.sh r2` | 改造后（`selfcheck` 真实执行） | Linux host | `SOURCES_LIB=1`、`PROVENANCE_LIB=1`、`FINISH_LIB=1`、`SELFCHECK_MODE=1`、`SHAPE_CHECKS=4`、`SHAPE_BAD=0`、`SELFCHECK_EXIT=0`、`WIRING_PROVENANCE=1`、`WIRING_RESULT=1`、`SELFCHECK_NEG_NONZERO=1` | R2 |
| R3 #2949 既有证据链仍满足原计划合同 | docs/evidence/2949/plan.md（只读）+ 8 份既有产物 | `bash scripts/verify-3212.sh r3` | 改造后（不重跑 r1–r8 业务模式） | Linux host | `VERIFY_HIT=38`、`VERIFY_MISS=0`、`VERIFY_MISMATCH=0`、`EXISTING_PROV=8`、`EXISTING_RESULT=8`、`DRIFT_DETECTED=1` | R3 |
| R4 守卫负例：删 source 行必判红，恢复后回绿 | `scripts/verify-2949.sh` + scripts/tests/test_verify_runners_use_lib.sh（只读） | `bash scripts/verify-3212.sh r4` | 临时删掉 `verify-lib.sh` 行 → 恢复 | Linux host | `NEG_GUARD_RC=1`、`NEG_NONCOMPLIANT=1`、`NEG_LISTED=1`、`CLEAN_GUARD_RC=0`、`CLEAN_NONCOMPLIANT=0` | R4 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 守卫扫描 | issue-3212 fix commit 干净树 + 302 个 tracked runner + allowlist 252 条（baseline 252） | `bash scripts/verify-3212.sh r1`（内部调 `bash scripts/tests/test_verify_runners_use_lib.sh`） | `docs/evidence/3212/R1-guard.txt`（文本 token） |
| R2 改造形态 | `scripts/verify-2949.sh` 实体 + `tmp/` 无 lib 副本（负例） | `bash scripts/verify-3212.sh r2`（内部执行 `bash scripts/verify-2949.sh selfcheck`） | `docs/evidence/3212/R2-runner-shape.txt`（文本 token） |
| R3 合同对账 | `docs/evidence/2949/plan.md` + 8 份既有产物 + `tmp/` 删 token 副本（负例） | `bash scripts/verify-3212.sh r3`（内部调 `bash scripts/contract-tokens.sh --verify`） | `docs/evidence/3212/R3-contract-2949.txt`（文本 token） |
| R4 守卫负例 | 同一 fix commit 工作树，`scripts/verify-2949.sh` 临时去掉 `verify-lib.sh` 行（由 `trap` 恢复） | `bash scripts/verify-3212.sh r4`（内部两次调守卫） | `docs/evidence/3212/R4-negative.txt`（文本 token） |

### Assertions

- headers：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`
- title/section order：本计划顺序为 Verification Matrix → G0 Golden Acceptance → Evidence Contract → Bug Reflection Matrix → Artifact Provenance → Input Truth → Decision Lock → Out of Scope → Files → Workload
- row count：矩阵 4 行、合同 4 行（1:1，R1–R4）
- ID set：合同行 ID 恰好 `R1`..`R4`，无重复、无缺失
- derived values：`RUNNERS_NONCOMPLIANT` 与 `CLEAN_NONCOMPLIANT` 必须为 0；`NEG_NONCOMPLIANT` 必须为 1；`NEG_GUARD_RC` 必须为 1；`CLEAN_GUARD_RC` 必须为 0；`SHAPE_BAD` 必须为 0；`DRIFT_DETECTED` 必须为 1
- provenance：`commit` 为本单 fix commit，`dirty=false`（证据在 fix commit 之后、干净树上生成）
- negative：R4 必须同时出现 `NEG_GUARD_RC=1`（守卫仍能抓违规）与 `CLEAN_GUARD_RC=0`（恢复后回绿）；R3 必须出现 `DRIFT_DETECTED=1`（删 token 后对账转红）；任一缺失即判红

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3212.sh r1 > docs/evidence/3212/R1-guard.txt` | `docs/evidence/3212/R1-guard.txt` | exit 0 且含 `GUARD_EXIT=0` `RUNNERS_NONCOMPLIANT=0` `ALLOWLIST_BASELINE=252` `ALLOWLIST_COUNT=252` `ALLOWLIST_SHRINK_OK=1` `UNLISTED_FAIL=1` `SELFTEST_EXIT=0` | 7 个 token 全为期望值且末行 `RESULT: PASS` | 任一 runner 未 source lib → `RUNNERS_NONCOMPLIANT>=1` 且 `RESULT: FAIL`（R4 即该负例的真实执行）；把 runner 追加进 allowlist → `ALLOWLIST_COUNT>252`、`ALLOWLIST_SHRINK_OK=0` | dev |
| R2 | `bash scripts/verify-3212.sh r2 > docs/evidence/3212/R2-runner-shape.txt` | `docs/evidence/3212/R2-runner-shape.txt` | exit 0 且含 `SOURCES_LIB=1` `PROVENANCE_LIB=1` `FINISH_LIB=1` `SELFCHECK_MODE=1` `SHAPE_CHECKS=4` `SHAPE_BAD=0` `SELFCHECK_EXIT=0` `WIRING_PROVENANCE=1` `WIRING_RESULT=1` `SELFCHECK_NEG_NONZERO=1` | 10 个 token 全为期望值 | 删掉 `verify-2949.sh` 的 lib source 行（`tmp/` 副本）→ 该副本 `selfcheck` 非 0（`SELFCHECK_NEG_NONZERO=1`）；只 grep 调用存在而未执行 `selfcheck` → `SELFCHECK_EXIT` 缺失 | dev |
| R3 | `bash scripts/verify-3212.sh r3 > docs/evidence/3212/R3-contract-2949.txt` | `docs/evidence/3212/R3-contract-2949.txt` | exit 0 且含 `VERIFY_HIT=38` `VERIFY_MISS=0` `VERIFY_MISMATCH=0` `EXISTING_PROV=8` `EXISTING_RESULT=8` `DRIFT_DETECTED=1` | 6 个 token 全为期望值 | 在 `tmp/` 产物副本里删掉一条合同 token → `VERIFY_MISS>=1`（`DRIFT_DETECTED=1`），证明对账非恒绿；任一既有产物首行不是 provenance → `EXISTING_PROV<8` | dev |
| R4 | `bash scripts/verify-3212.sh r4 > docs/evidence/3212/R4-negative.txt` | `docs/evidence/3212/R4-negative.txt` | exit 0 且含 `NEG_GUARD_RC=1` `NEG_NONCOMPLIANT=1` `NEG_LISTED=1` `CLEAN_GUARD_RC=0` `CLEAN_NONCOMPLIANT=0` | 5 个 token 全为期望值 | 若守卫只靠「删扫描面变绿」（不点名该文件）→ `NEG_LISTED=0`；若恢复失败（文件仍缺 lib 行）→ `CLEAN_GUARD_RC!=0`，本行判红 | dev |

## Bug Reflection Matrix

| 项 | 结论 |
|----|------|
| symptom（症状） | 在 `origin/develop` 上执行 `bash scripts/tests/test_verify_runners_use_lib.sh` → `RESULT: FAIL`，指名 `scripts/verify-2949.sh`（`RUNNERS_NONCOMPLIANT=1`） |
| trigger（触发条件） | 任何以 develop 为基线的分支/节点执行该守卫；与分支自身改动无关（trunk 不变量红）；把该守卫写进验收行的 Issue 会在实现完成时仍拿 `RESULT: FAIL`（#3201 R5 即因此改判 `fixture_mismatch`） |
| root cause（根因） | `scripts/verify-2949.sh` 在 #3046 规则（新增/修改 runner 必须 `source scripts/verify-lib.sh` 且以 `verify_lib_finish` 收尾）之后合入，沿用旧范式（自拼 provenance + 自写 `# RESULT: PASS (rN)`），且未被 allowlist 冻结 |
| test blind spot（测试盲点） | 守卫存在但不在 pre-ready / 批次 gate / watcher 的任何调用链上，只在人工执行时暴露；runner 新增无人核对 |
| same-class paths（同类路径） | `git ls-files 'scripts/verify-*.sh'` 共 302 个，守卫实测仅此 1 个非合规（#3125 已收口 2839/2849/2992/3042/3047）；allowlist 252 条冻结项按政策豁免，本单不动 |
| fix layer（修复层） | runner 层（`scripts/verify-2949.sh`）与新增本单证据执行器；不改守卫断言、不改 allowlist、不改产品代码 |
| red-green（红绿实证） | 修前：守卫红、`RUNNERS_NONCOMPLIANT=1`（本次 analyze 实测）；修后：`RUNNERS_NONCOMPLIANT=0` + `RESULT: PASS`（R1）；R4 再次删掉 source 行把守卫打红（`NEG_GUARD_RC=1`、`NEG_LISTED=1`），恢复后回绿（`CLEAN_GUARD_RC=0`） |
| prevention（防复发） | 新/改 runner 一律 source lib（守卫可判定）；`verify-2949.sh` 增加 `selfcheck` 模式，任何节点一条命令即可核对接线与合同对账；把守卫接入 pre-ready 属全局工具链变更，见 Out of Scope |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3212/R1-guard.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3212/R2-runner-shape.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3212/R3-contract-2949.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3212/R4-negative.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：`scripts/tests/test_verify_runners_use_lib.sh`（唯一判定：`scan_runners` + `is_allowlisted` + `sources_lib` 正则 `^[[:space:]]*(\.[[:space:]]|source[[:space:]])[^#]*verify-lib\.sh`）、`scripts/tests/verify-runners-allowlist.txt`（252 条 + `# baseline_count: 252`，只减不增）、`scripts/verify-lib.sh`（provenance/finish 语义）、`scripts/contract-tokens.sh`（合同 token 的唯一判定）。
- **差异核对**：Issue 正文的复现命令与本次 analyze 实测逐项一致（1 个非合规 runner、252/252、`UNLISTED_FAIL=1`、`SELFTEST_EXIT=1`）；`git ls-files 'scripts/verify-*.sh' | wc -l` = 302。
- **改造可行性预检（analyze 只读实测）**：`verify_lib_provenance 2949` + `verify_lib_finish 2949` 直接执行 → 首行 provenance + `VERIFY_HIT=38`/`VERIFY: PASS` + `RESULT: PASS`，exit 0；`docs/evidence/2949/plan.md` `LINT: PASS`、8 份产物 `VERIFY: PASS`。
- **工具盲区**：守卫是静态 grep，不校验 `verify_lib_finish` 是否真被调用 → 由 R2 的 `selfcheck` 真实执行 + 负例补足；`git ls-files` 只扫 tracked 文件 → R4 直接改 tracked 文件并恢复（不用未跟踪探针）；`contract-tokens --verify` 只校验「token 存在且取值一致」，不校验业务语义 → R3 另断言首行 provenance 与末行 `RESULT:`。
- **拒绝规则**：若 `scripts/verify-2949.sh` 改造后 `selfcheck` 无法 exit 0，或 `docs/evidence/2949/` 出现 `VERIFY_MISS>0`，说明接线破坏了对账 → 不得 ready，回 Architect。
- **环境前提**：全部证据命令为纯 bash + git（无 go / PG / node / npm），单条 < 1 分钟；临时目录与 `TMPDIR` 一律落在仓库 `tmp/`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 处置方式：改造 `scripts/verify-2949.sh`（方案 1），不删除 runner、不动 allowlist | architect | 已锁定：#2949 的 8 行合同仍需要可复现生成器；allowlist 政策只减不增 | 已锁定，无阻塞 |
| D2 provenance 用 `verify_lib_provenance`，`FIX_REF` 固定为该 runner 已解析的 fix commit（`FIX_SHA`），保留 `GENERATED_AT_HEAD`/`BASE_TREE`/`MODE` 三行 | architect | 已锁定：不改变 provenance 语义（commit = fix commit） | 已锁定，无阻塞 |
| D3 断言失败路径只写 `RESULT: FAIL`，不得由 `verify_lib_finish` 追加 `RESULT: PASS` | architect | 已锁定：#3125 修复轮已确立 | 已锁定，无阻塞 |
| D4 不在本单重跑 #2949 r1–r8 业务模式，改用 `selfcheck` + 既有产物对账证明接线 | architect | 已锁定：重跑需 PG + go 且会改写已关闭 Issue 的证据链（build/commit 全变）；口径同 #3125 D4 | 若 review 要求业务模式重跑 → 由 Architect 增补计划（不得就地加行） |
| D5 守卫脚本与 allowlist 一行不改（验收规则不自改） | architect | 已锁定 | 已锁定，无阻塞 |
| D6 检查模块：selector 返回 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `contract-check`，并告警 `WARN:CHECK_UNKNOWN_TAG scripts, verification`（本仓无该标签映射）；`frontend-diag`（无前端 JS 运行时错误）与 `contract-check`（无 API/数据流契约变更）判定不适用，执行内联最小步骤并记录 `SKIP:CHECK_NOT_APPLICABLE` | architect | 已锁定 | 已锁定，无阻塞 |
| D7 Workload：Size=M（2 个实现脚本 + 4 条证据行，无迁移/无产品代码/无外部依赖） | architect | 已锁定 | 已锁定，无阻塞 |

## Out of Scope

- **重跑 #2949 r1–r8 并刷新 `docs/evidence/2949/` 历史产物**：需要 PostgreSQL 15433 + go 工具链（r7 还会重跑 #2949 自己的 pre-ready），且会改写已关闭 Issue 的证据链（build/commit/provenance）。既有 8 份产物当前 `VERIFY: PASS`，格式差异（首行短码 9→12 位、末行 `# RESULT: PASS (rN)` → `RESULT: PASS`）在 #2949 下次重跑时自然收敛（同 #3125 D4）。
- **把守卫接入 pre-ready / 批次 gate / watcher 调用链**：`pre-ready-check.sh` 属 `~/.config/opencode` 全局工具链，跨项目口径变更需在 opencode 仓库另立 Issue，不在本单静默扩张。
- **新增或删除 allowlist 条目**（含抬高 `# baseline_count:`）、修改 `scripts/tests/test_verify_runners_use_lib.sh` 的断言或扫描面。
- **其它 301 个 runner**：守卫实测均合规（或为 allowlist 冻结项），本单不动。
- **AGENTS.md / README 文档更新**：规则（#3046 第 3/4/8 条）已存在且本单完全遵循，无需核心文档变更（因此不触发 `[Core Update Required]`）。

### Files（变更文件清单）

- `scripts/verify-2949.sh`
- `scripts/verify-3212.sh`
- `docs/evidence/3212/plan.md`
- `docs/evidence/3212/evidence.json`
- `docs/evidence/3212/pre-ready-3212.json`
- `docs/evidence/3212/R1-guard.txt`
- `docs/evidence/3212/R2-runner-shape.txt`
- `docs/evidence/3212/R3-contract-2949.txt`
- `docs/evidence/3212/R4-negative.txt`

### Workload

- Size: M
- Basis: 实现文件 2 个（改造 `scripts/verify-2949.sh` + 新增 `scripts/verify-3212.sh`）；合同 4 行；无产品代码、无迁移、无 DB、无外部依赖；证据命令均为纯 bash + git（单条 < 1 分钟）。`plan.md` / `evidence.json` / `pre-ready` 与证据产物属交付物，不计入实现文件数（同 #3125 口径）
- Confidence: high

Model: DeepSeek V4.1 Flash 1017

