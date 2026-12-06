## Accepted Plan (Rev 1)

Issue: #3125 — [Bug] trunk 自检红：verify-runners-use-lib 在 develop 上有未登记 runner 未 source verify-lib
Checks-Index: v1
Tags: bug,scripts,verification

### 目标（一句话）

把 develop 上「未 source `scripts/verify-lib.sh` 且未冻结在 allowlist」的证据 runner 全部**改造**为 #3046 契约形态，使 trunk 守卫 `scripts/tests/test_verify_runners_use_lib.sh` 恢复绿色，并证明守卫仍能抓出违规 runner。

### 根因与范围修正（Input Truth 结论）

- 根因：这 5 个 runner 在 #3046 规则落地后新增/修改时没有 `source scripts/verify-lib.sh`，也未被 `scripts/tests/verify-runners-allowlist.txt` 冻结；守卫只被人工调用，不在任何 gate 路径上，所以红灯只在人工执行时才暴露。
- **范围修正（4 → 5）**：Issue 正文列 4 个（2839/2849/3042/3047）；本次在 `origin/develop`（`4e28dc7cc8`）实测守卫输出为 5 个非合规 runner，第 5 个是 `scripts/verify-2992.sh`（由 #2992 的 fixreview 提交 `a10becda8` 引入，同样未 source lib、不在 allowlist）。
  验收以「非合规计数为 0」为准，因此本单收口 **5 个** runner。
- 5 个 runner 的 `docs/evidence/<N>/plan.md` 合同表均 `LINT: PASS`，既有产物均 `VERIFY: PASS`（`VERIFY_MISS=0`、`VERIFY_MISMATCH=0`），因此改造后仍可对账，不需要改任何业务断言。

### 处置决定：全部改造，不冻结

- allowlist 头注政策为「**只减不增**」「新增/修改的 runner 必须 source lib」；冻结这 5 个需要把它们追加进 allowlist 并抬高 `# baseline_count:`，属于政策例外，Architect 不批。
- 5 个 runner 都属本周期（2026-12-04/05）产物、都有已入库合同与产物、都可能被再次执行，改造后保持可复现。
- allowlist 保持 252 条：条目数 == `# baseline_count:` → 只减不增判定为真。

### 变更清单（逐项可执行）

#### A. 五个历史 runner 的机械改造（每个文件同一套改动）

对 `scripts/verify-2839.sh`、`scripts/verify-2849.sh`、`scripts/verify-2992.sh`、`scripts/verify-3042.sh`、`scripts/verify-3047.sh` 逐文件执行：

1. **接线**：在 `REPO`/`ROOT` 解析并 `cd` 到仓库根之后、任何重命令/工具链前置检查之前，加入
   `. "$REPO/scripts/verify-lib.sh"`（写 `# shellcheck source=scripts/verify-lib.sh` 注释；若该 runner 用 `ROOT` 变量则用 `ROOT`）。
2. **模式白名单**：把顶层 `case "$MODE"` 的模式集合追加 `selfcheck`（用法提示同步为 `r1..rN|selfcheck`）。
3. **`selfcheck` 分支**（紧随接线、在 go/PG/node/工具链前置检查之前）：
   ```bash
   # #3125：接线自检 —— 不执行重命令，只验证 verify-lib 接线（provenance + 合同对账）。
   if [ "${MODE:-}" = "selfcheck" ]; then
     verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
     verify_lib_finish "$ISSUE"
     exit $?
   fi
   ```
   该模式**不写**任何产物（stdout 由调用方收集），因此不污染历史证据目录。
4. **首行 provenance 改用 lib**：把各 runner 自己拼的 provenance 行替换为 `FIX_REF="<该 runner 已解析的 fix commit>" verify_lib_provenance "$ISSUE"`：
   - 2839：`header()` 内改为 `FIX_REF="$COMMIT" verify_lib_provenance "$ISSUE" > "$1"`；
   - 2849 / 2992：`header()` 改为先输出 `FIX_REF="$COMMIT" verify_lib_provenance "$ISSUE"`，随后照旧追加 `# tree=<HEAD sha>`（2992 还照旧追加 `BASE_REF=`）；
   - 3042：删除 `PROV="..."` 变量，改为 `prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }`，所有 `printf '%s\n' "$PROV"` 改为 `prov`；
   - 3047：删除 `PROV=...` 变量，改为 `prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }`，`finish()` 内 `printf '%s\n' "$PROV"` 改为 `prov`。
   固定 `FIX_REF` 的目的是保持「provenance 的 commit = 该 Issue 的 fix commit」语义（lib 缺省取 HEAD）。
5. **末行 RESULT 改用 lib 对账**：
   - 2839 / 2849（`finish()`）：通过路径先写 `<ROW>_OK=1`，再 `verify_lib_finish "$ISSUE" | tee -a "$artifact"`，以 `${PIPESTATUS[0]}` 作为返回码；失败路径写 `verify_lib_result fail | tee -a "$artifact"` 并 `return 1`。原 `# RESULT=PASS` / `# RESULT=FAIL` 手写行删除。
   - 2992（`finish()` / `fail()`）：同上（`finish()` 写 `<ROW>_OK=1` 后 `verify_lib_finish "$ISSUE" | tee -a "$artifact"`；`fail()` 写原因行后 `verify_lib_result fail | tee -a "$artifact"`）。
   - 3042：删除 `printf 'RESULT: PASS|FAIL' >> "$LOG"` 分支，改为在产物落盘后 `verify_lib_finish "$ISSUE" >> "$ARTIFACT"`，退出码取 lib 的返回码（0 → exit 0，非 0 → exit 1）。
   - 3047：`finish()` 内删除 `note "RESULT: PASS|FAIL"`，改为产物落盘后 `verify_lib_finish "$ISSUE" | tee -a "$art"`，退出码取 `${PIPESTATUS[0]}`。
6. 各 runner 头部注释补一行：`# #3046/#3125：source scripts/verify-lib.sh；产物首行 verify_lib_provenance、末行 verify_lib_finish 对账；selfcheck 只做接线自检。`

保留不动：各 runner 的断言 token、测试选择器、`dirty_flag()`（证据目录排除的更严格口径）、allowlist、守卫脚本 `scripts/tests/test_verify_runners_use_lib.sh`。

#### B. 新增 `scripts/verify-3125.sh`（本单证据执行器，6 个模式）

新 runner 自身遵守 #3046 契约：`source scripts/verify-lib.sh`、首行 `verify_lib_provenance 3125`、末行 `verify_lib_finish 3125`；不写入 allowlist。模式：

- `r1` 守卫真实扫描：执行 `scripts/tests/test_verify_runners_use_lib.sh`，转出 `RUNNERS_NONCOMPLIANT` / `ALLOWLIST_COUNT` / `ALLOWLIST_BASELINE` / `ALLOWLIST_SHRINK_OK` / `UNLISTED_FAIL` / `SELFTEST_EXIT`。
- `r2` allowlist 冻结：`ALLOWLIST_COUNT` / `ALLOWLIST_BASELINE` / `FROZEN_HITS`（5 个 runner 命中 allowlist 的次数）/ `ALLOWLIST_DIFF_LINES`（相对 `origin/develop` 的 diff 行数）。
- `r3` runner 形态：对 5 个 runner 逐一断言 `SOURCES_LIB_<N>` / `PROVENANCE_<N>` / `FINISH_<N>` / `SELFCHECK_<N>`，并汇总 `SHAPE_MISMATCH`。
- `r4` 合同对账：对 5 份 `docs/evidence/<N>/plan.md` 跑 `scripts/contract-tokens.sh --verify`，汇总 `VERIFY_PASS_<N>` / `VERIFY_MISS_TOTAL` / `VERIFY_MISMATCH_TOTAL`。
- `r5` 接线自检：依次跑 5 个 runner 的 `selfcheck`，断言退出码 0 且 stdout 含 provenance 行与 `RESULT: PASS`，汇总 `WIRING_<N>` / `WIRING_PROVENANCE` / `WIRING_FAIL`。
- `r6` 守卫负例：临时创建 tracked（`git add -N`，必要时 `git add`）且不 source lib 的 `scripts/verify-3125-probe.sh` → 守卫必须判红并指名该文件；随后 `git rm -f --cached` + 删除，再次跑守卫必须回绿。断言 `PROBE_TRACKED` / `GUARD_RC` / `PROBE_NONCOMPLIANT`（守卫输出解析出的非合规计数） / `PROBE_LISTED` / `PROBE_CLEANED` / `POST_CLEAN_GUARD_RC`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| 守卫真实扫描（trunk 不变量） | scripts/tests/test_verify_runners_use_lib.sh | `bash scripts/verify-3125.sh r1` | develop 干净树 + 5 个 runner 已改造 | Linux host（heavy） | `RUNNERS_NONCOMPLIANT=0`、`ALLOWLIST_SHRINK_OK=1`、`UNLISTED_FAIL=1`、`SELFTEST_EXIT=0`、`RESULT: PASS` | docs/evidence/3125/R1-guard.txt |
| allowlist 冻结未被放宽 | scripts/tests/verify-runners-allowlist.txt | `bash scripts/verify-3125.sh r2` | 改造后 | Linux host | `ALLOWLIST_COUNT=252`、`ALLOWLIST_BASELINE=252`、`FROZEN_HITS=0`、`ALLOWLIST_DIFF_LINES=0` | docs/evidence/3125/R2-allowlist.txt |
| 五个 runner 形态（source+provenance+finish+selfcheck） | `scripts/verify-2839.sh` `scripts/verify-2849.sh` `scripts/verify-2992.sh` `scripts/verify-3042.sh` `scripts/verify-3047.sh` | `bash scripts/verify-3125.sh r3` | 改造后 | Linux host | 5 个 runner 各 4 项均为 1，`SHAPE_MISMATCH=0` | docs/evidence/3125/R3-runner-shape.txt |
| 五份历史计划合同仍可对账 | docs/evidence/2839/plan.md docs/evidence/2849/plan.md docs/evidence/2992/plan.md docs/evidence/3042/plan.md docs/evidence/3047/plan.md | `bash scripts/verify-3125.sh r4` | 改造后（不重跑业务模式） | Linux host | 5 份均 `VERIFY: PASS`，`VERIFY_MISS_TOTAL=0`、`VERIFY_MISMATCH_TOTAL=0` | docs/evidence/3125/R4-contract-verify.txt |
| lib 接线可执行（每 runner selfcheck） | scripts/verify-lib.sh | `bash scripts/verify-3125.sh r5` | 干净树 | Linux host | 每 runner `selfcheck` 退出 0 且含 provenance 行与 `RESULT: PASS`；`WIRING_PROVENANCE=5`、`WIRING_FAIL=0` | docs/evidence/3125/R5-wiring.txt |
| 守卫负例（未 source lib 的 runner 必判红） | scripts/verify-3125.sh | `bash scripts/verify-3125.sh r6` | 探针 tracked 且未 source lib | Linux host | `PROBE_TRACKED=1`、`GUARD_RC=1`、`PROBE_NONCOMPLIANT=1`、`PROBE_LISTED=1`、`PROBE_CLEANED=1`、`POST_CLEAN_GUARD_RC=0` | docs/evidence/3125/R6-negative.txt |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| 守卫真实扫描 | `origin/develop` 工作树 + 5 个已改造 runner + 252 条 allowlist | `bash scripts/tests/test_verify_runners_use_lib.sh`（由 r1 调起） | docs/evidence/3125/R1-guard.txt（文本 token） |
| allowlist 冻结 | 同上工作树 + `git diff origin/develop -- scripts/tests/verify-runners-allowlist.txt` | `bash scripts/verify-3125.sh r2` | docs/evidence/3125/R2-allowlist.txt（文本 token） |
| runner 形态 | 5 个 runner 文件实体 | `bash scripts/verify-3125.sh r3` | docs/evidence/3125/R3-runner-shape.txt（文本 token） |
| 合同对账 | 5 份已入库 `plan.md` + 已入库产物 | `bash scripts/verify-3125.sh r4` | docs/evidence/3125/R4-contract-verify.txt（文本 token） |
| 接线自检 | 5 个 runner + 干净工作树 | `bash scripts/verify-3125.sh r5` | docs/evidence/3125/R5-wiring.txt（文本 token） |
| 守卫负例 | 临时 tracked 探针 `scripts/verify-3125-probe.sh`（无 lib） | `bash scripts/verify-3125.sh r6` | docs/evidence/3125/R6-negative.txt（文本 token） |

### Assertions

- headers: 每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`
- title/section order: 本计划顺序为 Verification Matrix → G0 Golden Acceptance → Evidence Contract → Bug Reflection Matrix → Artifact Provenance → Files（由 plan-lint 顺序校验，不依赖产物）
- row count: 矩阵 6 行、合同 6 行（1:1）
- ID set: 合同行 ID 恰好 `R1`..`R6`，无重复、无缺失
- language: 产物 token 名为 ASCII 大写，正文可为中文注释；不得出现 `RESULT: FAIL`
- derived values: `RUNNERS_NONCOMPLIANT` 必须等于 0；`FROZEN_HITS` 必须等于 0；`SHAPE_MISMATCH` 必须等于 0；`WIRING_FAIL` 必须等于 0；`PROBE_CLEANED` 必须等于 1
- provenance: `commit` 为本单 fix commit，`dirty=false`（证据在 fix commit 之后、干净树上生成）
- negative: R6 产物必须出现 `GUARD_RC=1` 与 `PROBE_NONCOMPLIANT=1`（证明守卫仍能抓违规），且 `POST_CLEAN_GUARD_RC=0`（清理后回绿）；任一缺失即判红

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3125.sh r1 > docs/evidence/3125/R1-guard.txt` | `docs/evidence/3125/R1-guard.txt` | exit 0 且含 `RUNNERS_NONCOMPLIANT=0` `ALLOWLIST_SHRINK_OK=1` `UNLISTED_FAIL=1` `SELFTEST_EXIT=0` `RESULT: PASS` | 5 项均为期望值 | 任一 runner 未 source lib → 非合规计数非 0 且 `RESULT: FAIL`（R6 探针即该负例） | dev |
| R2 | `bash scripts/verify-3125.sh r2 > docs/evidence/3125/R2-allowlist.txt` | `docs/evidence/3125/R2-allowlist.txt` | exit 0 且含 `ALLOWLIST_COUNT=252` `ALLOWLIST_BASELINE=252` `FROZEN_HITS=0` `ALLOWLIST_DIFF_LINES=0` | 4 项均为期望值 | 向 allowlist 追加任一 runner → 条目数超过 baseline，守卫只减不增判定转假 | dev |
| R3 | `bash scripts/verify-3125.sh r3 > docs/evidence/3125/R3-runner-shape.txt` | `docs/evidence/3125/R3-runner-shape.txt` | exit 0 且含 5 个 runner 的 `SOURCES_LIB_<N>=1` `PROVENANCE_<N>=1` `FINISH_<N>=1` `SELFCHECK_<N>=1`，以及 `SHAPE_MISMATCH=0` | 21 项均为期望值 | 从任一 runner 副本删掉 source 行（tmp 副本）→ 该 runner `SOURCES_LIB_<N>=0` 且 `SHAPE_MISMATCH>=1` | dev |
| R4 | `bash scripts/verify-3125.sh r4 > docs/evidence/3125/R4-contract-verify.txt` | `docs/evidence/3125/R4-contract-verify.txt` | exit 0 且含 `VERIFY_PASS_2839=1` `VERIFY_PASS_2849=1` `VERIFY_PASS_2992=1` `VERIFY_PASS_3042=1` `VERIFY_PASS_3047=1` `VERIFY_MISS_TOTAL=0` `VERIFY_MISMATCH_TOTAL=0` | 7 项均为期望值 | 在产物副本里删掉一个合同 token 后对账 → 出现 `MISS:` 且 `VERIFY_PASS_<N>=0`（r4 用 tmp 副本自证） | dev |
| R5 | `bash scripts/verify-3125.sh r5 > docs/evidence/3125/R5-wiring.txt` | `docs/evidence/3125/R5-wiring.txt` | exit 0 且含 `WIRING_2839=1` `WIRING_2849=1` `WIRING_2992=1` `WIRING_3042=1` `WIRING_3047=1` `WIRING_PROVENANCE=5` `WIRING_FAIL=0` | 7 项均为期望值 | 去掉某 runner 的 lib source 后其 `selfcheck` 非 0（`verify_lib_finish: command not found`）→ 该 `WIRING_<N>=0` 且 `WIRING_FAIL>=1` | dev |
| R6 | `bash scripts/verify-3125.sh r6 > docs/evidence/3125/R6-negative.txt` | `docs/evidence/3125/R6-negative.txt` | exit 0 且含 `PROBE_TRACKED=1` `GUARD_RC=1` `PROBE_NONCOMPLIANT=1` `PROBE_LISTED=1` `PROBE_CLEANED=1` `POST_CLEAN_GUARD_RC=0` | 6 项均为期望值 | 探针清理失败（残留探针文件或 index 残留）→ 清理断言不成立，本行判红 | dev |

## Bug Reflection Matrix

| 项 | 结论 |
|----|------|
| symptom（症状） | 在 `origin/develop`（`4e28dc7cc8`）上执行 `bash scripts/tests/test_verify_runners_use_lib.sh` → `RESULT: FAIL`，非合规计数为 5，指名 `scripts/verify-2839.sh`、`scripts/verify-2849.sh`、`scripts/verify-2992.sh`、`scripts/verify-3042.sh`、`scripts/verify-3047.sh` |
| trigger（触发条件） | 任何以 develop 为基线的分支/节点执行该守卫；与分支自身改动无关（trunk 不变量红） |
| root cause（根因） | 5 个证据 runner 在 #3046 规则（新增/修改 runner 必须 `source scripts/verify-lib.sh`）之后创建或修改，仍沿用自拼 provenance + 自拼 RESULT 的旧形态，且未被 allowlist 冻结 |
| test blind spot（测试盲点） | 守卫存在但不在 pre-ready / 批次 gate / 任何 hook 的调用链上，只在人工执行时暴露；runner 新增无人核对 |
| same-class paths（同类路径） | 其余 274 个 tracked runner 均已合规（`git ls-files 'scripts/verify-*.sh'` 279 个）；allowlist 252 条冻结项按政策豁免，本单不动；`scripts/verify-3030.sh` 被 `verify-3042.sh r4` 间接调用，属冻结项，不改 |
| fix layer（修复层） | runner 层（`scripts/verify-*.sh`）与新增本单 runner；不改守卫断言、不改 allowlist、不改业务代码 |
| red-green（红绿实证） | 修前：守卫红，非合规计数为 5（见 Issue 正文与本次 analyze 实测）；修后：非合规计数为 0 + `RESULT: PASS`；R6 探针再次把守卫打红，清理后回绿 |
| prevention（防复发） | 新 runner 一律 source lib（守卫可判定）；5 个 runner 增加 `selfcheck` 模式，任何节点可用一条命令核对接线与合同对账；把守卫接入 gate 属全局工具链变更，见 Out of Scope |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3125/R1-guard.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3125/R2-allowlist.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3125/R3-runner-shape.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3125/R4-contract-verify.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3125/R5-wiring.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3125/R6-negative.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：`git ls-files 'scripts/verify-*.sh'`（279 个，`origin/develop` = `4e28dc7cc8`）、`scripts/tests/verify-runners-allowlist.txt`（252 条 + `# baseline_count: 252`）、守卫脚本 `scripts/tests/test_verify_runners_use_lib.sh`（唯一判定，`scan_runners` + `is_allowlisted` + `sources_lib`）。
- **差异核对**：Issue 正文列 4 个 vs 实测 5 个（多出 `scripts/verify-2992.sh`，`git log --diff-filter=A -- scripts/verify-2992.sh` → `a10becda8`，且 `git merge-base --is-ancestor a10becda8 origin/develop` 成功）。以守卫输出为唯一口径。
- **前置校验（analyze 只读实测）**：5 份 `docs/evidence/<N>/plan.md` 均 `contract-tokens --lint-plan` → `LINT: PASS`；5 份产物 `--verify` → `VERIFY: PASS`（`VERIFY_MISS=0`/`VERIFY_MISMATCH=0`）。
- **拒绝规则**：若某 runner 缺少可读的 `docs/evidence/<N>/plan.md` 或合同 lint 失败 → 不得改造为「完成态」，必须先补计划（本单不接管该情形，回 Architect）。
- **工具盲区**：守卫用静态 grep 判定（`^[[:space:]]*(\.[[:space:]]|source[[:space:]])[^#]*verify-lib\.sh`），不校验 provenance/finish 是否被真正调用 → 由 R3 形态断言 + R5 `selfcheck` 执行证据补足；`git ls-files` 只扫描 tracked 文件 → R6 用 `git add -N` 显式制造 tracked 探针（必要时 `git add`），并在断言里自证 `PROBE_TRACKED=1`。
- **环境前提**：全部证据命令为纯 bash + git，无 go / PG / node 重命令；`selfcheck` 模式不触发各 runner 的工具链前置检查。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 处置方式：5 个 runner 全部改造（不冻结、不动 allowlist） | architect | 已锁定：allowlist 政策「只减不增」+ 5 份合同均可对账 | 已锁定，无阻塞 |
| D2 范围由正文 4 个修正为 5 个（含 `scripts/verify-2992.sh`） | architect | 已锁定：以守卫非合规计数为 0 作为验收口径 | 已锁定，无阻塞 |
| D3 provenance 用 `verify_lib_provenance` 且 `FIX_REF` 固定为各 runner 已解析的 fix commit；保留各 runner 的 `dirty_flag()`（证据目录排除）作为更严格门 | architect | 已锁定：不改变 provenance 语义（commit = fix commit），dirty 仍以「非证据文件」为准 | 已锁定，无阻塞 |
| D4 不在本单重跑 5 个 runner 的 21 个业务模式（历史证据仍对账 PASS），改用新增 `selfcheck` 证明接线可执行 | architect | 已锁定：改动面仅为接线，零业务断言变更 | 若 review 要求业务模式重跑 → 由 Architect 增补计划（不得就地加行） |
| D5 守卫脚本与 allowlist 一行不改（验收规则不自改） | architect | 已锁定 | 已锁定，无阻塞 |
| D6 标签与 Workload：Size=M（6 个脚本 + 6 证据行） | architect | 已锁定 | 已锁定，无阻塞 |

## Out of Scope

- **重跑 5 个 runner 的业务模式并刷新历史产物**（2839 r1-r3、2849 r1-r8、2992 r1-r4 与 r6、3042 r1-r2 与 r4、3047 r1-r2，共 21 个重模式，依赖 PG 15433 / vitest / weapp build）：本单只改接线，业务断言零改动，且 5 份合同仍 `VERIFY: PASS`；历史产物中 `# RESULT=PASS` 与 `RESULT: PASS` 的格式差异，等下次业务模式重跑时自然收敛。
- **把守卫接入 pre-ready / 批次 gate / watcher 调用链**：`pre-ready-check.sh` 属 `~/.config/opencode` 全局工具链，跨项目口径变更需在 opencode 仓库另立 Issue（建议标题「把 test_verify_runners_use_lib 接入 pre-ready P 行」），不在本单静默扩张。
- **AGENTS.md / README 文档更新**：规则（`#3046` 第 3/4/8 条）已存在且本单完全遵循，不需要核心文档变更（因此不触发 `[Core Update Required]`）。
- **新增或删除 allowlist 条目**（含抬高 `# baseline_count:`），以及修改守卫断言。
- **修复 `scripts/verify-3030.sh`**：它在 allowlist 冻结项内，政策豁免，本单不动。

### Files（变更文件清单）

- `scripts/verify-2839.sh`
- `scripts/verify-2849.sh`
- `scripts/verify-2992.sh`
- `scripts/verify-3042.sh`
- `scripts/verify-3047.sh`
- `scripts/verify-3125.sh`
- `docs/evidence/3125/plan.md`
- `docs/evidence/3125/evidence.json`
- `docs/evidence/3125/pre-ready-3125.json`
- `docs/evidence/3125/R1-guard.txt`
- `docs/evidence/3125/R2-allowlist.txt`
- `docs/evidence/3125/R3-runner-shape.txt`
- `docs/evidence/3125/R4-contract-verify.txt`
- `docs/evidence/3125/R5-wiring.txt`
- `docs/evidence/3125/R6-negative.txt`

### Workload

- Size: M
- Basis: 5 个历史 runner 改造（同一机械改造）+ 1 个新 runner（6 模式）+ 6 条证据行；无 migration、无产品代码、无 DB；每个证据命令 < 1 分钟（纯 bash/git）
- Confidence: high

Model: DeepSeek V4.1 Flash 1017

