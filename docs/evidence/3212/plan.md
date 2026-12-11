## Accepted Plan (Rev 2)

Issue: #3212 — [Bug] trunk 自检红：verify-runners-use-lib 在 develop 上命中 scripts/verify-2949.sh 未 source verify-lib
Checks-Index: v1
Tags: bug,scripts,verification

### 目标（一句话）

把 `scripts/verify-2949.sh` 改造为 #3046 契约形态（`source scripts/verify-lib.sh` + `verify_lib_provenance` / `verify_lib_finish` + `selfcheck` 接线自检），使 trunk 守卫 `scripts/tests/test_verify_runners_use_lib.sh` 在 `origin/develop` 上恢复绿色，并证明该守卫仍能抓出「删掉 source 行」的违规 runner。

### Rev 2 变更（相对 Rev 1：只改合同 token 名 + 新增一条不变量，实现 delta < 20 行）

Rev 1 已实施（fix commit `b70c188238a3` on `origin/issue-3212`），R1 / R2 / R4 实测全部满足；**R3 结构性不可满足**，由 `## Investigation Packet`（comment #2，`root_cause: plan_gap`）上报。Rev 2 只修这一处合同缺陷，并把它固化成机器断言。

- **根因（合同层，非实现层）**：`scripts/verify-lib.sh:123-125` 的 `verify_lib_finish` 无条件把 `contract-tokens.sh --verify` 的输出打印到 stdout，其中含摘要 `VERIFY_HIT=` / `VERIFY_MISS=` / `VERIFY_MISMATCH=` / `VERIFY_MANUAL=`。r3 的产物同时 `cat` 了 #2949 自己的对账输出（同一批字段名，`VERIFY_HIT=38`），末尾又被 `verify_lib_finish 3212` 追加一段 3212 自身的摘要（`VERIFY_HIT=<3212 命中数>`，随落盘进度漂移 23/27/28）。`scripts/contract-tokens.sh:340-349` 的 `actuals` 对同名 token 收集**全部**取值（`sort -u`），任一不等于期望即 `VALUE_MISMATCH` → 只要 lib 对账生效，R3 的 `VERIFY_HIT` 必然出现第二个取值。
- **处置（Option 1，已锁定 D8）**：R3 三条测量 token 改名为 `CONTRACT2949_HIT` / `CONTRACT2949_MISS` / `CONTRACT2949_MISMATCH`。断言强度不变：仍断言「#2949 原合同 38 命中 / 0 miss / 0 mismatch」这个同一测量，只是换成不会被 lib 摘要占用的名字。
- **防复发（新增机器断言）**：把「本单合同的 token 名不得取用 lib 摘要保留名」写成 R3 的静态不变量 `RESERVED_TOKEN_CLASH=0`（扫描 `docs/evidence/3212/plan.md` 的 `### Evidence Contract` 段）。这样下次任何人把保留名写回合同表，本行立即转红，而不是等到 `VALUE_MISMATCH` 才暴露。
- **不选 Option 2/3 的理由**：Option 2（R3 不落 lib 对账块）会让产物失去自证明细，与 #3072 / #3125 的惯例相反；Option 3（在 runner 里 `sed` 给 lib 摘要加前缀）要在每个调用点包管道并自己保退出码（`pipefail` 依赖），把工具链语义复制到 runner 里。对照既有单子（#3125 用 `VERIFY_MISS_TOTAL`、#3005 用 `PAYMENT_FACE_VERIFY_HITS`）可知改名是既定做法。
- **产物作废**：Rev 1 期间生成的 4 份产物按 Rev 2 合同重生成（从零跑两遍），不保留旧值。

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

自身遵守 #3046 契约：`. "$REPO/scripts/verify-lib.sh"`、首行 `verify_lib_provenance 3212`、每次运行末尾 `verify_lib_finish 3212 >> "$OUT"`（退出码取 lib 返回码）；不做任何产品代码 go / PG 重命令；`TMPDIR`/临时目录全部落在仓库 `tmp/`。

**token 命名红线（Rev 2）**：本单 `## Evidence Contract` 的 token 名一律**不得**取用 `verify_lib_finish` 打印的保留名 `VERIFY_HIT` / `VERIFY_MISS` / `VERIFY_MISMATCH` / `VERIFY_MANUAL`（`scripts/verify-lib.sh:123-125` 无条件打印，`scripts/contract-tokens.sh:340-349` 会把同名 token 的全部取值并集判等）。需要引用的测量一律加限定前缀（本单为 `CONTRACT2949_*`）。

模式：

- `r1` 守卫真实扫描：跑 `bash scripts/tests/test_verify_runners_use_lib.sh`，原样收录输出并转出 `GUARD_EXIT` / `RUNNERS_NONCOMPLIANT` / `ALLOWLIST_BASELINE` / `ALLOWLIST_COUNT` / `ALLOWLIST_SHRINK_OK` / `UNLISTED_FAIL` / `SELFTEST_EXIT`。
- `r2` 改造形态 + 接线自检：静态断言 `scripts/verify-2949.sh` 含 `source|.` + `verify-lib.sh` 行、`verify_lib_provenance`、`verify_lib_finish`、`selfcheck`（`SHAPE_CHECKS=4` / `SHAPE_BAD=0`）；真实执行 `bash scripts/verify-2949.sh selfcheck`（`SELFCHECK_EXIT=0`、stdout 含 provenance 行 → `WIRING_PROVENANCE=1`、含 `RESULT: PASS` → `WIRING_RESULT=1`）；负例（真实执行）：`tmp/` 副本删掉 `verify-lib.sh` 行后 `selfcheck` 必须非 0 → `SELFCHECK_NEG_NONZERO=1`。
- `r3` #2949 原合同对账（Rev 2 改名）：跑 `bash scripts/contract-tokens.sh --plan docs/evidence/2949/plan.md --issue 2949 --verify`，原样 `cat` 其输出进产物（含 #2949 自己的 `VERIFY_HIT=38` 摘要），转出 **`CONTRACT2949_HIT` / `CONTRACT2949_MISS` / `CONTRACT2949_MISMATCH`**（取自该输出；**禁止**再用保留名 `VERIFY_HIT`/`VERIFY_MISS`/`VERIFY_MISMATCH` 作合同 token）；逐份检查 8 个 `docs/evidence/2949/R*.txt` 首行 provenance 与末行 `RESULT:`（`EXISTING_PROV` / `EXISTING_RESULT`）；新增静态不变量：扫描 `docs/evidence/3212/plan.md` 的 `### Evidence Contract` 段（该标题 → 下一个标题之间）内 `VERIFY_(HIT|MISS|MISMATCH|MANUAL)=<n>` 的**出现次数**（`grep -oE ... | wc -l`）→ `RESERVED_TOKEN_CLASH=0`；两条负例（均真实执行）：① 把 `docs/evidence/2949/` 复制到 `tmp/` 后删掉 `R1` 副本里的一条 token → `--verify --dir <副本根>` 必须 `CONTRACT2949_MISS>=1`（`NEG_CONTRACT2949_MISS` 取自该负例对账输出）→ `DRIFT_DETECTED=1`；② 把 `docs/evidence/3212/plan.md` 复制到 `tmp/` 并在合同段注入一条 `VERIFY_HIT=38` → 同一扫描必须给出 `RESERVED_TOKEN_CLASH_NEG=1`（证明该不变量不是恒定 0）。
- `r4` 守卫负例（红→绿）：备份 `scripts/verify-2949.sh` → 删掉其中 `verify-lib.sh` 相关行 → 跑守卫（必须 `RUNNERS_NONCOMPLIANT=1` 且点名该文件）→ 无论成败由 `trap` + `git checkout --` 恢复 → 再跑守卫必须回绿；转出 `NEG_GUARD_RC` / `NEG_NONCOMPLIANT` / `NEG_LISTED` / `CLEAN_GUARD_RC` / `CLEAN_NONCOMPLIANT`，并自证恢复干净（`git diff --quiet -- scripts/verify-2949.sh`）。

`FIX_REF` 解析：优先环境变量，其次 `git log --grep="^fix(issue-3212)" -1`，缺失回落 `HEAD`（与 #3125 一致；因此本单 fix commit 的提交信息必须以 `fix(issue-3212):` 开头）。

**两遍口径**：`verify_lib_finish` 按合同对账**全部 4 行**，首次通跑时后续产物尚未落盘 → `r1`/`r2` 会是 `RESULT: FAIL`（预期）。按 `r1→r2→r3→r4` 落盘一遍后再跑一遍，以**第二遍**（产物齐备）的 `exit 0` / `RESULT: PASS` 作为验收值（同 #3125 多行 runner 口径）；`evidence.json` 记录计划合同原文的命令与第二遍的 exit 0。

#### C. 执行顺序（/work）

1. 把**本 Rev 2** 计划评论逐字写入 `docs/evidence/3212/plan.md`（覆盖分支上的 Rev 1 版本），用 `plan-source.sh --issue 3212 --fresh` 自检。
2. 在既有 fix commit `b70c188238a3` 之上实施 Rev 2 delta（r3 三条 token 改名 + `RESERVED_TOKEN_CLASH` 静态不变量；§A 与 R1/R2/R4 实现不变），提交信息仍以 `fix(issue-3212)` 开头（`FIX_REF` 取其最新一条）。
3. 在干净树、fix commit 之上按 `r1→r2→r3→r4` **从零**跑两遍（Rev 1 期间生成的 4 份产物作废）；以第二遍的产物与 `RESULT: PASS` 为准。
4. 生成 `docs/evidence/3212/evidence.json`（`checks_applied` 非空且含 baseline 模块）并提交，再跑 `pre-ready-check.sh 3212` 产出 `docs/evidence/3212/pre-ready-3212.json`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 守卫真实扫描转绿（trunk 不变量） | scripts/tests/test_verify_runners_use_lib.sh（只读，不改） | `bash scripts/verify-3212.sh r1` | issue-3212 干净树 + `scripts/verify-2949.sh` 已改造 | Linux host（纯 bash + git） | `GUARD_EXIT=0`、`RUNNERS_NONCOMPLIANT=0`、`ALLOWLIST_BASELINE=252`、`ALLOWLIST_COUNT=252`、`ALLOWLIST_SHRINK_OK=1`、`UNLISTED_FAIL=1`、`SELFTEST_EXIT=0`、`RESULT: PASS` | R1 |
| R2 runner 改造形态 + 接线可执行 | `scripts/verify-2949.sh` | `bash scripts/verify-3212.sh r2` | 改造后（`selfcheck` 真实执行） | Linux host | `SOURCES_LIB=1`、`PROVENANCE_LIB=1`、`FINISH_LIB=1`、`SELFCHECK_MODE=1`、`SHAPE_CHECKS=4`、`SHAPE_BAD=0`、`SELFCHECK_EXIT=0`、`WIRING_PROVENANCE=1`、`WIRING_RESULT=1`、`SELFCHECK_NEG_NONZERO=1` | R2 |
| R3 #2949 既有证据链仍满足原计划合同 | docs/evidence/2949/plan.md（只读）+ 8 份既有产物 | `bash scripts/verify-3212.sh r3` | 改造后（不重跑 r1–r8 业务模式） | Linux host | `CONTRACT2949_HIT=38`、`CONTRACT2949_MISS=0`、`CONTRACT2949_MISMATCH=0`、`EXISTING_PROV=8`、`EXISTING_RESULT=8`、`DRIFT_DETECTED=1`、`RESERVED_TOKEN_CLASH=0` | R3 |
| R4 守卫负例：删 source 行必判红，恢复后回绿 | `scripts/verify-2949.sh` + scripts/tests/test_verify_runners_use_lib.sh（只读） | `bash scripts/verify-3212.sh r4` | 临时删掉 `verify-lib.sh` 行 → 恢复 | Linux host | `NEG_GUARD_RC=1`、`NEG_NONCOMPLIANT=1`、`NEG_LISTED=1`、`CLEAN_GUARD_RC=0`、`CLEAN_NONCOMPLIANT=0` | R4 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 守卫扫描 | issue-3212 fix commit 干净树 + 302 个 tracked runner + allowlist 252 条（baseline 252） | `bash scripts/verify-3212.sh r1`（内部调 `bash scripts/tests/test_verify_runners_use_lib.sh`） | `docs/evidence/3212/R1-guard.txt`（文本 token） |
| R2 改造形态 | `scripts/verify-2949.sh` 实体 + `tmp/` 无 lib 副本（负例） | `bash scripts/verify-3212.sh r2`（内部执行 `bash scripts/verify-2949.sh selfcheck`） | `docs/evidence/3212/R2-runner-shape.txt`（文本 token） |
| R3 合同对账 | `docs/evidence/2949/plan.md` + 8 份既有产物 + `tmp/` 删 token 副本（负例 ①）+ `tmp/` 注入保留名的 plan 副本（负例 ②） | `bash scripts/verify-3212.sh r3`（内部调 `bash scripts/contract-tokens.sh --verify`） | `docs/evidence/3212/R3-contract-2949.txt`（文本 token） |
| R4 守卫负例 | 同一 fix commit 工作树，`scripts/verify-2949.sh` 临时去掉 `verify-lib.sh` 行（由 `trap` 恢复） | `bash scripts/verify-3212.sh r4`（内部两次调守卫） | `docs/evidence/3212/R4-negative.txt`（文本 token） |

### Assertions

- headers：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`
- title/section order：本计划顺序为 Verification Matrix → G0 Golden Acceptance → Evidence Contract → Bug Reflection Matrix → Artifact Provenance → Input Truth → Decision Lock → Out of Scope → Files → Workload
- row count：矩阵 4 行、合同 4 行（1:1，R1–R4）
- ID set：合同行 ID 恰好 `R1`..`R4`，无重复、无缺失
- derived values：`RUNNERS_NONCOMPLIANT` 与 `CLEAN_NONCOMPLIANT` 必须为 0；`NEG_NONCOMPLIANT` 必须为 1；`NEG_GUARD_RC` 必须为 1；`CLEAN_GUARD_RC` 必须为 0；`SHAPE_BAD` 必须为 0；`DRIFT_DETECTED` 必须为 1；`CONTRACT2949_MISS` 与 `RESERVED_TOKEN_CLASH` 必须为 0
- provenance：`commit` 为本单 fix commit，`dirty=false`（证据在 fix commit 之后、干净树上生成）
- negative：R4 必须同时出现 `NEG_GUARD_RC=1`（守卫仍能抓违规）与 `CLEAN_GUARD_RC=0`（恢复后回绿）；R3 必须出现 `DRIFT_DETECTED=1`（`tmp/` 副本删掉一条 #2949 合同 token 后 `CONTRACT2949_MISS>=1`，对账转红）与 `RESERVED_TOKEN_CLASH_NEG=1`（注入保留名的 plan 副本被抓）；`RESERVED_TOKEN_CLASH` 若 ≥1 说明合同表又写回 lib 保留名，本行判红；任一缺失即判红

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3212.sh r1 > docs/evidence/3212/R1-guard.txt` | `docs/evidence/3212/R1-guard.txt` | exit 0 且含 `GUARD_EXIT=0` `RUNNERS_NONCOMPLIANT=0` `ALLOWLIST_BASELINE=252` `ALLOWLIST_COUNT=252` `ALLOWLIST_SHRINK_OK=1` `UNLISTED_FAIL=1` `SELFTEST_EXIT=0` | 7 个 token 全为期望值且末行 `RESULT: PASS` | 任一 runner 未 source lib → `RUNNERS_NONCOMPLIANT>=1` 且 `RESULT: FAIL`（R4 即该负例的真实执行）；把 runner 追加进 allowlist → `ALLOWLIST_COUNT>252`、`ALLOWLIST_SHRINK_OK=0` | dev |
| R2 | `bash scripts/verify-3212.sh r2 > docs/evidence/3212/R2-runner-shape.txt` | `docs/evidence/3212/R2-runner-shape.txt` | exit 0 且含 `SOURCES_LIB=1` `PROVENANCE_LIB=1` `FINISH_LIB=1` `SELFCHECK_MODE=1` `SHAPE_CHECKS=4` `SHAPE_BAD=0` `SELFCHECK_EXIT=0` `WIRING_PROVENANCE=1` `WIRING_RESULT=1` `SELFCHECK_NEG_NONZERO=1` | 10 个 token 全为期望值 | 删掉 `verify-2949.sh` 的 lib source 行（`tmp/` 副本）→ 该副本 `selfcheck` 非 0（`SELFCHECK_NEG_NONZERO=1`）；只 grep 调用存在而未执行 `selfcheck` → `SELFCHECK_EXIT` 缺失 | dev |
| R3 | `bash scripts/verify-3212.sh r3 > docs/evidence/3212/R3-contract-2949.txt` | `docs/evidence/3212/R3-contract-2949.txt` | exit 0 且含 `CONTRACT2949_HIT=38` `CONTRACT2949_MISS=0` `CONTRACT2949_MISMATCH=0` `EXISTING_PROV=8` `EXISTING_RESULT=8` `DRIFT_DETECTED=1` `RESERVED_TOKEN_CLASH=0` | 7 个 token 全为期望值 | 在 `tmp/` 产物副本里删掉一条 #2949 合同 token → `CONTRACT2949_MISS>=1`（`DRIFT_DETECTED=1`），证明对账非恒绿；任一既有产物首行不是 provenance → `EXISTING_PROV<8`；把 `tmp/` 的 plan 副本合同段注入保留名 → `RESERVED_TOKEN_CLASH_NEG=1`（证明扫描非恒定），真 plan 命中即 `RESERVED_TOKEN_CLASH>=1` 判红 | dev |
| R4 | `bash scripts/verify-3212.sh r4 > docs/evidence/3212/R4-negative.txt` | `docs/evidence/3212/R4-negative.txt` | exit 0 且含 `NEG_GUARD_RC=1` `NEG_NONCOMPLIANT=1` `NEG_LISTED=1` `CLEAN_GUARD_RC=0` `CLEAN_NONCOMPLIANT=0` | 5 个 token 全为期望值 | 若守卫只靠「删扫描面变绿」（不点名该文件）→ `NEG_LISTED=0`；若恢复失败（文件仍缺 lib 行）→ `CLEAN_GUARD_RC!=0`，本行判红 | dev |

## Bug Reflection Matrix

| 项 | 结论 |
|----|------|
| symptom（症状） | 在 `origin/develop` 上执行 `bash scripts/tests/test_verify_runners_use_lib.sh` → `RESULT: FAIL`，指名 `scripts/verify-2949.sh`（`RUNNERS_NONCOMPLIANT=1`） |
| trigger（触发条件） | 任何以 develop 为基线的分支/节点执行该守卫；与分支自身改动无关（trunk 不变量红）；把该守卫写进验收行的 Issue 会在实现完成时仍拿 `RESULT: FAIL`（#3201 R5 即因此改判 `fixture_mismatch`） |
| root cause（根因） | `scripts/verify-2949.sh` 在 #3046 规则（新增/修改 runner 必须 `source scripts/verify-lib.sh` 且以 `verify_lib_finish` 收尾）之后合入，沿用旧范式（自拼 provenance + 自写 `# RESULT: PASS (rN)`），且未被 allowlist 冻结 |
| test blind spot（测试盲点） | 守卫存在但不在 pre-ready / 批次 gate / watcher 的任何调用链上，只在人工执行时暴露；runner 新增无人核对。合同层另有一处盲点（Rev 2 补）：`contract-tokens` 只做「同名 token 取值并集判等」，没有「合同 token 名不得撞 lib 摘要保留名」的检查，Rev 1 的 R3 因此结构性不可满足 |
| contract-layer defect（Rev 2 补记） | Rev 1 的 R3 用 `VERIFY_HIT` / `VERIFY_MISS` / `VERIFY_MISMATCH` 作合同 token，而 `scripts/verify-lib.sh:123-125` 每条产物末尾都会打印这三个名字（3212 自身对账摘要）→ `scripts/contract-tokens.sh:340-349` 收集到 38 与 23/27/28 两个取值 → `VALUE_MISMATCH:R3:VERIFY_HIT`。处置：改名 `CONTRACT2949_*` + 新增 `RESERVED_TOKEN_CLASH=0` 静态不变量（Rev 2） |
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
- **Rev 2 只读实测（本节点，`git rev-parse --short HEAD` = `0048a7d71`）**：`bash scripts/tests/test_verify_runners_use_lib.sh` → `FAIL: runners missing 'source scripts/verify-lib.sh': scripts/verify-2949.sh`、`RUNNERS_NONCOMPLIANT=1`、`ALLOWLIST_BASELINE=252`、`ALLOWLIST_COUNT=252`、`ALLOWLIST_SHRINK_OK=1`、`UNLISTED_FAIL=1`、`SELFTEST_EXIT=1`、`RESULT: FAIL`；`bash scripts/contract-tokens.sh --plan docs/evidence/2949/plan.md --issue 2949 --verify` → `VERIFY_HIT=38`、`VERIFY_MISS=0`、`VERIFY_MISMATCH=0`、`VERIFY: PASS`（既有 8 份产物未被本轮改造破坏）。
- **Rev 2 冲突的静态证据**：`scripts/verify-lib.sh:99-125`（`verify_lib_finish` 无条件 `printf '%s\n' "$out"`）+ `scripts/contract-tokens.sh:337-349`（`actuals` 用 `grep -oE` 收全部同名取值 → `sort -u` → 任一不等于 expected 即 `VALUE_MISMATCH`）。两者叠加即 Rev 1 R3 不可满足；Rev 2 用限定前缀规避，并把该不变量写成 `RESERVED_TOKEN_CLASH`。`origin/issue-3212` 上的 Rev 1 fix commit `b70c188238a3` 未提交任何 3212 产物（只有 `plan.md` + 两个 runner），改名不影响既有产物。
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
| D8 Rev 2 处置：采用 Investigation Packet 的 **Option 1**（R3 三条 token 改名 `CONTRACT2949_*`），不采用 Option 2（R3 不落 lib 对账块）与 Option 3（runner 里给 lib 摘要加前缀）；拒绝改 `scripts/verify-lib.sh` 的摘要格式 | architect | 已锁定：Rev 1 R3 结构性不可满足已由 comment #2 实测证明；改名保持同一测量与同一期望值，Option 2/3 分别牺牲产物自证与工具链不变性 | 已锁定，无阻塞 |
| D9 「合同 token 名不得撞 lib 摘要保留名」升级为机器断言 `RESERVED_TOKEN_CLASH=0`（Rev 2 新增，扫描 `docs/evidence/3212/plan.md` 的 `### Evidence Contract` 段）；保留名只能在合同段之外的散文里出现 | architect | 已锁定：这是 Rev 2 缺陷的同类防复发，属新增断言（不放宽任何既有断言） | 若实现侧无法稳定给出该 token → 回 Architect，不得静默删除该断言 |

## Out of Scope

- **重跑 #2949 r1–r8 并刷新 `docs/evidence/2949/` 历史产物**：需要 PostgreSQL 15433 + go 工具链（r7 还会重跑 #2949 自己的 pre-ready），且会改写已关闭 Issue 的证据链（build/commit/provenance）。既有 8 份产物当前 `VERIFY: PASS`，格式差异（首行短码 9→12 位、末行 `# RESULT: PASS (rN)` → `RESULT: PASS`）在 #2949 下次重跑时自然收敛（同 #3125 D4）。
- **把守卫接入 pre-ready / 批次 gate / watcher 调用链**：`pre-ready-check.sh` 属 `~/.config/opencode` 全局工具链，跨项目口径变更需在 opencode 仓库另立 Issue，不在本单静默扩张。
- **新增或删除 allowlist 条目**（含抬高 `# baseline_count:`）、修改 `scripts/tests/test_verify_runners_use_lib.sh` 的断言或扫描面。
- **其它 301 个 runner**：守卫实测均合规（或为 allowlist 冻结项），本单不动。
- **修改 `scripts/verify-lib.sh` 的摘要格式**（例如把 `VERIFY_*` 摘要改成 `RECONCILE_*`，即 Packet 的 Option 3 的库层版本）：该文件是全仓 302 个 runner 的共享契约，改输出格式属跨项目工具链变更，需在 opencode 仓库另立 Issue；本单只在合同侧加限定前缀。
- **为其它历史 Issue 的合同做同名排查**：Rev 2 只覆盖本单合同；`grep` 其它 `docs/evidence/*/plan.md` 是否也占用保留名属于仓级治理，另立 Issue。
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
- Basis: 实现文件 2 个（改造 `scripts/verify-2949.sh` + 新增 `scripts/verify-3212.sh`）；合同 4 行；无产品代码、无迁移、无 DB、无外部依赖；证据命令均为纯 bash + git（单条 < 1 分钟）。`plan.md` / `evidence.json` / `pre-ready` 与证据产物属交付物，不计入实现文件数（同 #3125 口径）。Rev 2 delta 仅：r3 三条 token 改名 + 一条静态不变量（< 20 行），不改变 Size
- Confidence: high

Model: DeepSeek V4.1 Flash 1017


