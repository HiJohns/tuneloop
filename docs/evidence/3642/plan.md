## Accepted Plan (Rev 1)

Issue: #3642 — [Bug][ops] 新增 verify-3567/3574/3585 runner 未 pin fix commit，导致 check-evidence-pins 回归 FAIL（#3436 验收）
Checks-Index: v1

Tags: bug,status:todo,size:S

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "scripts/verify-3567.sh,scripts/verify-3574.sh,scripts/verify-3584.sh,scripts/verify-3585.sh,scripts/verify-3631.sh,scripts/verify-3642.sh,scripts/tests/test_verify_runners_use_lib.sh,docs/ops/static-guards.md,docs/evidence/3642/plan.md,docs/evidence/3642/R1-pins-guard.txt,docs/evidence/3642/R2-guard-selftest.txt" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `contract-check.md`（5 模块；`evidence.json.checks_applied` 写入这 5 个 basename）。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` 为流程/规模标签，不映射检查模块；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（`SKIP:CHECK_NOT_SELECTED`）。
> light 边界：本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / `bash scripts/check-evidence-pins.sh` 只读扫描 / `plan-lint.sh`），未跑 go/npm/make、未运行任一 `scripts/verify-*.sh`、未创建 worktree、未改任何代码；运行时证据由 `/work` 在 fix commit 之后生成。

> 核心文档一致性：已读 `AGENTS.md` `## Core Documents`；本单只改仓库级 evidence runner 与测试守卫（脚本/文档 `docs/ops/static-guards.md`），不触碰功能规格、API、权限、UI、数据模型，无冲突，无需 `## Core Update`。

## 0. 事实口径（只读核对，baseline `origin/develop` @ `022b1195d`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | `bash scripts/check-evidence-pins.sh` 当前 FAIL：`DERIVE_VIOLATIONS` 为 5，5 个未 pin runner | 实测输出：`VIOLATION:UNPINNED_DERIVE scripts/verify-3567.sh`、`scripts/verify-3574.sh`、`scripts/verify-3584.sh`、`scripts/verify-3585.sh`、`scripts/verify-3631.sh`；`PINNED=264` `ALLOWLISTED=0` `RESULT: FAIL` | 故障存在且可复现 |
| F2 | Issue 正文列的 3 个是上轮时点；之后合入的新 runner 又回归了同一缺陷 | `scripts/verify-3584.sh:85-88`（#3584 @ `a52c9be3ad`）、`scripts/verify-3631.sh:69-72`（#3631 @ `4cc1513fbd`，PR #3641 已入 develop） | 为满足「`DERIVE_VIOLATIONS=0` + 反推文件数=1」必须一并收敛为 5 个；见 D2 |
| F3 | 5 个 runner 都用同一形态从 `git log` 反推 fix commit：`if [ -z "${FIX_REF:-}" ]; then FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 ...)"; fi` 后 `export FIX_REF="${FIX_REF:-HEAD}"` | `scripts/verify-3567.sh:68-71`、`scripts/verify-3574.sh:78-81`、`scripts/verify-3584.sh:85-88`、`scripts/verify-3585.sh:75-78`、`scripts/verify-3631.sh:69-72` | 每文件仅此 1 处历史反推，删除即可 |
| F4 | 每个 runner 的权威 pin 值 = 自己 `docs/evidence/<N>/` provenance 众数（全部唯一且 `dirty=false`） | 3567：4/4 `0327bc637865e86b5d34661a8a516d77f2e727c6`；3574：4/4 `9b8b2b0f09dcae236e074cb1fbc54c6bf523af93`；3584：5/5 `a52c9be3ad245482662a7812598663e06ed8141c`；3585：4/4 `c0e8c5fa4b4989719c55c4f93d12f3d52072f91e`；3631：6/6 `4cc1513fbdfb1ad2ee48a9a6a5f99f2125af24a3` | pin 值直接取自证据产物首行 `# commit=` |
| F5 | 5 个 pin 均为 `HEAD`/`origin/develop` 祖先且 `git rev-parse --verify <pin>^{commit}` 成功 | 5/5 `git merge-base --is-ancestor <pin> HEAD` 成功；对应 subject 均为各自 `fix(issue-<N>)` | pin 可解析、可复现 |
| F6 | 唯一允许保留历史反推的文件是 `scripts/verify-3433.sh` 的负例/守卫模式串（行内 `# hist-derive:allow reason=...` 豁免） | `bash scripts/check-evidence-pins.sh --list` 当前输出 5 文件；修后应仅剩 `scripts/verify-3433.sh`（2 行）；`git grep -lE 'git log.*(--grep=\|--format=%H -- )' -- 'scripts/verify-*.sh'` 修后 = 1 | 与 Issue 期望一致，不改 `verify-3433.sh` |
| F7 | 守卫本身已有可证伪自测，但 `check-evidence-pins.sh` 未被任何自动门禁调用 | `scripts/tests/test_check_evidence_pins.sh`（F1–F5）；`grep -rn check-evidence-pins scripts/ Makefile` 仅命中测试/历史 runner；`scripts/run-static-guards.sh` 当前只含 2 个守卫（`test_verify_heavy_lock_dir.sh`、`test_verify_runners_use_lib.sh`） | 需把 pin 守卫接入已注册的静态守卫，防止新 runner 再次回归；不新增第 3 个守卫以免打破 #3473 的历史断言（`GUARDS_RUN=2`） |
| F8 | 本单零产品改动面：只涉及 `scripts/verify-*.sh`、`scripts/tests/test_verify_runners_use_lib.sh`、`docs/ops/static-guards.md` | `git diff --stat origin/develop -- backend frontend-pc frontend-mobile docs/spec` 为空 | 无业务回归、无 API/migration/UI/核心文档变更 |

## 1. 实现设计

### 1.1 5 个 runner 收敛为显式 `FIX_COMMIT_PIN`（B1）

对 `scripts/verify-3567.sh`、`scripts/verify-3574.sh`、`scripts/verify-3584.sh`、`scripts/verify-3585.sh`、`scripts/verify-3631.sh` 逐文件替换（**不做跨文件批量 `sed`**，每文件按 F3 行号先 `grep -n` 确认原文一致再改）：删除

```bash
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
export FIX_REF="${FIX_REF:-HEAD}"
```

替换为（注释不得包含历史反推正则，避免被 `git grep` 计入）：

```bash
# #3434: fix commit 是不可变 pin，禁止由历史反推（值取自 docs/evidence/<N>/ provenance）。
FIX_COMMIT_PIN="<PIN>"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || {
  echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2
  exit 2
}
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
```

`<PIN>` 按 F4 取值：`3567=0327bc637865e86b5d34661a8a516d77f2e727c6`、`3574=9b8b2b0f09dcae236e074cb1fbc54c6bf523af93`、`3584=a52c9be3ad245482662a7812598663e06ed8141c`、`3585=c0e8c5fa4b4989719c55c4f93d12f3d52072f91e`、`3631=4cc1513fbdfb1ad2ee48a9a6a5f99f2125af24a3`。保留调用方 `FIX_REF` 显式覆盖语义（`${FIX_REF:-$FIX_COMMIT_PIN}`）；不改各 runner 其余 mode/断言/产物逻辑。

### 1.2 把 pin 守卫接入已注册静态守卫（B2）

修改 `scripts/tests/test_verify_runners_use_lib.sh`：在真实扫描段之后、allowlist 段附近新增「evidence runner fix-commit pin guard」检查：调用 `bash "$ROOT/scripts/check-evidence-pins.sh"` 捕获输出与退出码；仅当 rc=0 且输出含 `RESULT: PASS` 时 `EVIDENCE_PINS_PASS=1`，否则 `fail "check-evidence-pins.sh failed ..."` 并输出 `EVIDENCE_PINS_PASS` 为 0。打印 `EVIDENCE_PINS_PASS=<0|1>`。该脚本已注册于 `scripts/run-static-guards.sh`（经 `gate.sh` P5 前置阶段与 `make gate-static` 自动执行），因此任何新增未 pin runner 会在全量 gate/pre-ready 前被拦下。不修改 `scripts/run-static-guards.sh` 的守卫数量（保持 2），不改 `scripts/check-evidence-pins.sh` 判定逻辑。

同步更新 `docs/ops/static-guards.md` 中 `test_verify_runners_use_lib.sh` 行的 Purpose 描述，补充「must pass `scripts/check-evidence-pins.sh`（no history-derived fix commit）」；不改守卫计数/调用点/扩展说明，保持 `verify-3473.sh` 依赖的文档锚点。

### 1.3 新增证据 runner `scripts/verify-3642.sh`（B3）

- `source scripts/verify-lib.sh`；`verify_lib_provenance 3642`；末行由 `verify_lib_finish 3642` 对账后输出 `RESULT: PASS|FAIL`；支持 `r1` / `r2` / `all`；只写 `docs/evidence/3642/R1-pins-guard.txt`、`docs/evidence/3642/R2-guard-selftest.txt`；`FIX_REF` 默认 `HEAD`（新 runner 不写 pin，也不含 `git log` 反推；`check-evidence-pins.sh` 对无 pin 且无反推的 runner 不报违规）；不跑 go/npm/全量套件。
- `r1`（pin 收敛 + 守卫全绿 + 反推仅余豁免负例）：
  - 运行 `bash scripts/check-evidence-pins.sh` 采集 rc 与输出，生成 `GUARD_EXIT`、`GUARD_RESULT_PASS`、`GUARD_DERIVE_VIOLATIONS`、`GUARD_ALLOWLISTED`、`GUARD_ALLOWLIST_BASELINE`、`GUARD_ALLOWLIST_STALE`、`GUARD_ALLOWLIST_GROWTH`、`GUARD_BASELINE_MISMATCH`、`GUARD_PIN_UNRESOLVED`；
  - 对 5 个 runner 逐一断言：含精确 `FIX_COMMIT_PIN="<PIN>"`、含 `export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"`、含 `git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}"`、`bash -n` 通过，汇总 `PIN_MATCH_TOTAL`、`PIN_REF_WIRING_TOTAL`、`PIN_SELFCHECK_TOTAL`、`BASH_N_PASS`；
  - 用守卫唯一权威 `bash scripts/check-evidence-pins.sh --list` 取 `cut -d: -f1 | sort -u` 统计 `DERIVE_GREP_FILES`，并断言唯一文件为 `scripts/verify-3433.sh`（`DERIVE_GREP_ONLY_EXEMPT`）。
- `r2`（静态门禁接入 + 可证伪自测）：
  - 静态断言 `scripts/tests/test_verify_runners_use_lib.sh` 含 `check-evidence-pins.sh` 调用，且 `bash scripts/run-static-guards.sh --list` 含该守卫路径 → `STATIC_GUARD_WIRED`；
  - 运行 `bash scripts/tests/test_check_evidence_pins.sh` 采集 rc 与 `FIXTURE_UNPINNED_RED`、`FIXTURE_PIN_AND_DERIVE_RED`、`FIXTURE_BASELINE_RED` → `CHECK_PINS_SELFTEST_EXIT` + 3 个 fixture token；
  - 运行 `bash scripts/tests/test_verify_runners_use_lib.sh` 采集 rc、`RUNNERS_NONCOMPLIANT`、`EVIDENCE_PINS_PASS` → `RUNNERS_GUARD_EXIT`；
  - 运行 `bash scripts/run-static-guards.sh` 采集 rc 与 `GUARDS_RUN` / `GUARDS_FAILED` / `GUARDS_MISSING` → `STATIC_GUARDS_EXIT`、`STATIC_GUARDS_RUN`、`STATIC_GUARDS_FAILED`、`STATIC_GUARDS_MISSING`。
- `docs/evidence/3642/plan.md`、`docs/evidence/3642/evidence.json`、`docs/evidence/3642/pre-ready-3642.json` 在 fix commit 后由 `/work` 生成并持久化；`evidence.json.checks_applied` = `["light-heavy.md","verification-matrix.md","plan-completeness.md","frontend-diag.md","contract-check.md"]`。

## 被翻转的既有断言

- **既有自动化断言**：无翻转。`scripts/tests/test_check_evidence_pins.sh`、`scripts/tests/test_verify_runners_use_lib.sh` 既有断言保持通过；`scripts/tests/test_verify_runners_use_lib.sh` 仅新增 `EVIDENCE_PINS_PASS` 与失败判定；不修改 `verify-3433.sh` 的豁免负例。
- **既有文档契约**：`docs/ops/static-guards.md` 仅补充 Purpose 描述，不翻转守卫数量/调用点/扩展步骤；无核心文档口径变更。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| `check-evidence-pins.sh` 报 `VIOLATION:UNPINNED_DERIVE`（5 个 runner） | 在 `origin/develop` 跑验收命令 `bash scripts/check-evidence-pins.sh` | 新 runner 沿用了旧的 `git log --format=%H --grep="^fix(issue-$ISSUE)"` 反推 fix commit | #3436 的收敛只覆盖当时存在的 198 个 runner，没有阻止后续新增 runner 再写反推 | 3567 / 3574 / 3584 / 3585 / 3631（以及任何后续新 runner） | 5 个 runner 收敛为显式 `FIX_COMMIT_PIN`（取自自身 provenance） | R1：修前 guard 5 个 `UNPINNED_DERIVE`；修后 `DERIVE_VIOLATIONS=0`、`GUARD_RESULT_PASS=1`、反推文件数=1 | `check-evidence-pins.sh` 接入 `test_verify_runners_use_lib.sh` → 静态守卫/gate 自动执行（R2） |
| 同一缺陷在 #3567/#3574/#3585 修完后又被 #3584/#3631 引入 | 合并新的 evidence runner PR | 守卫未被任何自动门禁调用，只能靠人工复跑 | 只有 `test_check_evidence_pins.sh` 自测守卫规则，没有「仓库当前状态必须通过守卫」的自动调用点 | 所有新建 `scripts/verify-*.sh` 的 Issue | `scripts/tests/test_verify_runners_use_lib.sh` 调用 `check-evidence-pins.sh` 并 fail-closed | R2：`EVIDENCE_PINS_PASS=1` 且 `run-static-guards.sh` 返回 PASS；移除调用则 `STATIC_GUARD_WIRED` 为 0 | 静态守卫在 `gate.sh` P5 / `make gate-static` 执行，阻断新增未 pin runner 合入 |
| pin 值取错提交或与证据 provenance 不一致 | 手写 pin 时抄错/取到后续提交 | 未以 `docs/evidence/<N>/` provenance 众数为唯一权威 | 只看 runner 有 `FIX_COMMIT_PIN` 不校验与产物 provenance 一致 | 任意 evidence runner pin | 5 个 pin 取自各自证据首行 `# commit=` 众数 | `check-evidence-pins.sh` 的 `BASELINE_MISMATCH=0` 与 `PIN_MATCH_TOTAL=5`；F5 fixture `FIXTURE_BASELINE_RED=1` | 守卫逐 runner 对比 provenance 众数，不一致即 FAIL |
| pin 改写破坏调用方 `FIX_REF` 覆盖（例如传 HEAD 调试） | 删除 `export FIX_REF="${FIX_REF:-HEAD}"` 但未保留 `${FIX_REF:-...}` 语义 | 替换块只写 `export FIX_REF="$FIX_COMMIT_PIN"` 会覆盖外部显式 `FIX_REF` | 只断言 pin 存在、未断言 `export` 形态 | 5 个 runner 的 provenance 归属逻辑 | 保留 `export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"` | `PIN_REF_WIRING_TOTAL=5` | 合同 token + 逐文件静态断言 |
| pin 不可解析（写错 SHA/对象不存在）导致 runner 运行时静默回退 HEAD | 常量拼写错误或短 SHA | 缺少 `git rev-parse --verify` 自检 | 运行正确路径时不容易触发错误分支 | 5 个 runner 的 provenance 归属 | 新增 `git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}"` 自检（不可解析 exit 2） | `PIN_SELFCHECK_TOTAL=5`、`GUARD_PIN_UNRESOLVED=0` | 合同 token + `check-evidence-pins.sh` `PIN_UNRESOLVED` 规则 |
| 编辑脚本引入 shell 语法错误 | 替换块缩进/引号错误 | 手工编辑多文件未做语法校验 | 静态 grep 不验证 bash 语法 | 5 个被改 runner | 每文件 `bash -n` | `BASH_N_PASS=5` | R1 合同 token + `/work` 提交前校验 |
| 误删/误改 `verify-3433.sh` 的豁免负例或降低反推断言 | 为达到 `git grep | wc -l = 1` 而改动负例 | 把负例当成同类缺陷清理 | 只看总数为 0 而不看豁免语义 | `scripts/verify-3433.sh` 的两处 marker 行 | 不改 `verify-3433.sh`；断言唯一剩余文件是它 | `DERIVE_GREP_FILES=1`、`DERIVE_GREP_ONLY_EXEMPT=1` | Out of Scope 明确禁止改 `verify-3433.sh` / allowlist |
| 用 allowlist 掩盖新违规而不是 pin | 为快速变绿往 `evidence-pins-allowlist.txt` 加条目 | 绕过 ratchet 而不是修根因 | 只看 `RESULT: PASS` 不检查 `ALLOWLISTED` | 所有新 runner | 不修改 allowlist（`ALLOWLIST_BASELINE=0` 保持）；5 个全部 pin | `GUARD_ALLOWLISTED=0`、`GUARD_ALLOWLIST_BASELINE=0`、`GUARD_ALLOWLIST_GROWTH=0` | 合同 token + Decision Lock 禁止新增 allowlist |
| 新增 `verify-3642.sh` 自身写出历史反推模式被守卫判红 | 在扫描代码里字面写入检测正则 | 新 runner 复制 guard 正则文本 | 只在修 5 个旧文件时跑守卫，未覆盖新 runner | 新 runner 自身 | `verify-3642.sh` 通过 `check-evidence-pins.sh --list` 取反推文件清单，不内嵌检测正则 | `GUARD_RESULT_PASS=1` 且 `DERIVE_GREP_FILES=1` | R1 守卫全量扫描包含新 runner + R2 静态守卫 |
| 为验证 pin 改动去重跑原 5 个重 UI runner 造成耗时/越界 | 想顺手复跑 #3567/#3574/#3585 原验收 | 混淆「引用点替换」与原 Issue 的 UI 验收范围 | 原验收产物已存在且行为保持；本单无需重跑原产品路径 | #3567/#3574/#3584/#3585/#3631 原产物 | 只做静态 shape 断言 + 语法校验 + 守卫自测 | R1/R2 全静态；`git diff` 无产品代码变更（F8） | Out of Scope 禁止修改/重跑原 Issue 产品测试与文档 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 5 个 runner 显式 `FIX_COMMIT_PIN`（与 provenance 一致）+ `export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"` + `git rev-parse --verify` 自检 + 删除 `git log` 反推；`check-evidence-pins.sh` 全绿且反推仅剩 `verify-3433.sh` 豁免负例；5 文件 `bash -n` 通过 | `scripts/verify-3567.sh`、`scripts/verify-3574.sh`、`scripts/verify-3584.sh`、`scripts/verify-3585.sh`、`scripts/verify-3631.sh`、`scripts/verify-3642.sh` | `bash scripts/verify-3642.sh r1`（静态：调用 `scripts/check-evidence-pins.sh` 与 `--list`，逐文件断言 pin/wiring/自检/`bash -n`） | fix commit 后干净工作树；仓库根执行 | linux（repo-local bash，无重命令） | guard rc=0 且 `RESULT: PASS`；`GUARD_DERIVE_VIOLATIONS=0`、`GUARD_ALLOWLISTED=0`、`GUARD_ALLOWLIST_BASELINE=0`、`GUARD_ALLOWLIST_STALE=0`、`GUARD_ALLOWLIST_GROWTH=0`、`GUARD_BASELINE_MISMATCH=0`、`GUARD_PIN_UNRESOLVED=0`；`PIN_MATCH_TOTAL=5`、`PIN_REF_WIRING_TOTAL=5`、`PIN_SELFCHECK_TOTAL=5`、`BASH_N_PASS=5`；`DERIVE_GREP_FILES=1`、`DERIVE_GREP_ONLY_EXEMPT=1` | `bash scripts/verify-3642.sh r1` → `docs/evidence/3642/R1-pins-guard.txt` |
| R2 pin 守卫接入 `test_verify_runners_use_lib.sh`（已注册静态守卫）并随 `run-static-guards.sh` 自动执行；`check-evidence-pins.sh` 自测 5 fixture 可证伪（含未 pin 判红、pin+反推判红、baseline 不符判红）；`test_verify_runners_use_lib.sh` 通过且 `run-static-guards.sh` 全绿 | `scripts/tests/test_verify_runners_use_lib.sh`、`docs/ops/static-guards.md`、`scripts/verify-3642.sh` | `bash scripts/verify-3642.sh r2`（静态断言接线 + 运行 `scripts/tests/test_check_evidence_pins.sh` + `scripts/tests/test_verify_runners_use_lib.sh` + `scripts/run-static-guards.sh`） | fix commit 后干净工作树；仓库根执行 | linux（repo-local bash，无重命令） | `STATIC_GUARD_WIRED=1`；`CHECK_PINS_SELFTEST_EXIT=0`、`FIXTURE_UNPINNED_RED=1`、`FIXTURE_PIN_AND_DERIVE_RED=1`、`FIXTURE_BASELINE_RED=1`；`RUNNERS_GUARD_EXIT=0`、`EVIDENCE_PINS_PASS=1`、`RUNNERS_NONCOMPLIANT=0`；`STATIC_GUARDS_EXIT=0`、`STATIC_GUARDS_RUN=2`、`STATIC_GUARDS_FAILED=0`、`STATIC_GUARDS_MISSING=0` | `bash scripts/verify-3642.sh r2` → `docs/evidence/3642/R2-guard-selftest.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 仓库级静态守卫 + 5 个 runner 的 pin/wiring/自检/`bash -n` 确定性断言 |
| R2 | static | 静态守卫接线断言 + 既有可证伪自测（F1/F3/F5 fixture）+ 真实 `run-static-guards.sh` 聚合执行 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | fix commit 后干净工作树；5 个 runner 的期望 pin 表（F4 精确 40-hex）；`check-evidence-pins.sh` 扫描全仓 `scripts/verify-*.sh` | `bash scripts/verify-3642.sh r1` → `bash scripts/check-evidence-pins.sh` + `--list` + 5 文件 pin 断言 + `bash -n` | `docs/evidence/3642/R1-pins-guard.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`GUARD_EXIT=0` `GUARD_RESULT_PASS=1` `GUARD_DERIVE_VIOLATIONS=0` `GUARD_ALLOWLISTED=0` `GUARD_ALLOWLIST_BASELINE=0` `GUARD_ALLOWLIST_STALE=0` `GUARD_ALLOWLIST_GROWTH=0` `GUARD_BASELINE_MISMATCH=0` `GUARD_PIN_UNRESOLVED=0` `PIN_MATCH_TOTAL=5` `PIN_REF_WIRING_TOTAL=5` `PIN_SELFCHECK_TOTAL=5` `BASH_N_PASS=5` `DERIVE_GREP_FILES=1` `DERIVE_GREP_ONLY_EXEMPT=1` | 任一 runner 仍保留 `git log` 反推 → `GUARD_DERIVE_VIOLATIONS` 非 0；pin 与 provenance 不符 → `GUARD_BASELINE_MISMATCH` 非 0；pin 不可解析 → `GUARD_PIN_UNRESOLVED` 非 0；缺 `export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"` 或自检 → `PIN_REF_WIRING_TOTAL` / `PIN_SELFCHECK_TOTAL` 小于 5；语法错误 → `BASH_N_PASS` 小于 5；反推文件非 1 或唯一文件不是 `verify-3433.sh` → `DERIVE_GREP_FILES` / `DERIVE_GREP_ONLY_EXEMPT` 偏离期望；向 allowlist 加条目 → `GUARD_ALLOWLISTED` / `GUARD_ALLOWLIST_GROWTH` 非 0 |
| R2 | fix commit 后干净工作树；`test_verify_runners_use_lib.sh` 已含 `check-evidence-pins.sh` 调用；`test_check_evidence_pins.sh` 的 F1–F5 临时 git 仓库 fixture；`run-static-guards.sh` 已注册的 2 个守卫 | `bash scripts/verify-3642.sh r2` → 静态接线断言 + `test_check_evidence_pins.sh` + `test_verify_runners_use_lib.sh` + `run-static-guards.sh` | `docs/evidence/3642/R2-guard-selftest.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`STATIC_GUARD_WIRED=1` `CHECK_PINS_SELFTEST_EXIT=0` `FIXTURE_UNPINNED_RED=1` `FIXTURE_PIN_AND_DERIVE_RED=1` `FIXTURE_BASELINE_RED=1` `RUNNERS_GUARD_EXIT=0` `EVIDENCE_PINS_PASS=1` `RUNNERS_NONCOMPLIANT=0` `STATIC_GUARDS_EXIT=0` `STATIC_GUARDS_RUN=2` `STATIC_GUARDS_FAILED=0` `STATIC_GUARDS_MISSING=0` | 未接入 `check-evidence-pins.sh` 调用 → `STATIC_GUARD_WIRED` 为 0 且 `EVIDENCE_PINS_PASS` 缺失；守卫规则被削软（F1/F3/F5 任一不再判红）→ 对应 `FIXTURE_*_RED` 为 0；存在未 pin 反推 runner → `test_verify_runners_use_lib.sh` 非 0 且 `run-static-guards.sh` FAILED 非 0；任一守卫缺失/失败 → `STATIC_GUARDS_FAILED` 非 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3642`）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（不重复 emit）。
- ID set：R1 15 个 token（`GUARD_EXIT`、`GUARD_RESULT_PASS`、`GUARD_DERIVE_VIOLATIONS`、`GUARD_ALLOWLISTED`、`GUARD_ALLOWLIST_BASELINE`、`GUARD_ALLOWLIST_STALE`、`GUARD_ALLOWLIST_GROWTH`、`GUARD_BASELINE_MISMATCH`、`GUARD_PIN_UNRESOLVED`、`PIN_MATCH_TOTAL`、`PIN_REF_WIRING_TOTAL`、`PIN_SELFCHECK_TOTAL`、`BASH_N_PASS`、`DERIVE_GREP_FILES`、`DERIVE_GREP_ONLY_EXEMPT`）；R2 12 个 token（`STATIC_GUARD_WIRED`、`CHECK_PINS_SELFTEST_EXIT`、`FIXTURE_UNPINNED_RED`、`FIXTURE_PIN_AND_DERIVE_RED`、`FIXTURE_BASELINE_RED`、`RUNNERS_GUARD_EXIT`、`EVIDENCE_PINS_PASS`、`RUNNERS_NONCOMPLIANT`、`STATIC_GUARDS_EXIT`、`STATIC_GUARDS_RUN`、`STATIC_GUARDS_FAILED`、`STATIC_GUARDS_MISSING`）。
- provenance：全部产物由 fix commit 之后的干净工作树生成（dirty 统计排除 `docs/evidence/3642` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3642.sh r1` | `docs/evidence/3642/R1-pins-guard.txt` | `GUARD_EXIT=0` `GUARD_RESULT_PASS=1` `GUARD_DERIVE_VIOLATIONS=0` `GUARD_ALLOWLISTED=0` `GUARD_ALLOWLIST_BASELINE=0` `GUARD_ALLOWLIST_STALE=0` `GUARD_ALLOWLIST_GROWTH=0` `GUARD_BASELINE_MISMATCH=0` `GUARD_PIN_UNRESOLVED=0` `PIN_MATCH_TOTAL=5` `PIN_REF_WIRING_TOTAL=5` `PIN_SELFCHECK_TOTAL=5` `BASH_N_PASS=5` `DERIVE_GREP_FILES=1` `DERIVE_GREP_ONLY_EXEMPT=1` | 同左 | 任一 runner 仍含 `git log` 反推 → guard 非 0 / `GUARD_DERIVE_VIOLATIONS` 非 0；pin 与 provenance 不符 → `GUARD_BASELINE_MISMATCH` 非 0；pin 不可解析 → `GUARD_PIN_UNRESOLVED` 非 0；缺 `export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"`/自检/语法错误 → 对应 total 小于 5；反推文件数非 1 或唯一文件非 `verify-3433.sh` → 对应 token 偏离；allowlist 增长 → `GUARD_ALLOWLISTED` 或 `GUARD_ALLOWLIST_GROWTH` 非 0 | dev |
| R2 | `bash scripts/verify-3642.sh r2` | `docs/evidence/3642/R2-guard-selftest.txt` | `STATIC_GUARD_WIRED=1` `CHECK_PINS_SELFTEST_EXIT=0` `FIXTURE_UNPINNED_RED=1` `FIXTURE_PIN_AND_DERIVE_RED=1` `FIXTURE_BASELINE_RED=1` `RUNNERS_GUARD_EXIT=0` `EVIDENCE_PINS_PASS=1` `RUNNERS_NONCOMPLIANT=0` `STATIC_GUARDS_EXIT=0` `STATIC_GUARDS_RUN=2` `STATIC_GUARDS_FAILED=0` `STATIC_GUARDS_MISSING=0` | 同左 | 未接入 `check-evidence-pins.sh` 调用 → `STATIC_GUARD_WIRED` 为 0 / `EVIDENCE_PINS_PASS` 缺失；guard 自测 fixture 不再判红 → 对应 `FIXTURE_*_RED` 为 0；存在未 pin 反推 runner → `RUNNERS_GUARD_EXIT` 非 0 且 `STATIC_GUARDS_FAILED` 非 0；守卫失败/缺失 → `STATIC_GUARDS_EXIT` 非 0 或 `STATIC_GUARDS_FAILED` / `STATIC_GUARDS_MISSING` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3642/R1-pins-guard.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3642/R2-guard-selftest.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① pin 规范与判定 = `scripts/check-evidence-pins.sh` + `scripts/evidence-pins-allowlist.txt`（`# baseline_count: 0`，只减不增）；② pin 值 = 各 runner 自身 `docs/evidence/<N>/` provenance 首行 `# build=... # commit=<40hex> # dirty=false` 的唯一众数（F4）；③ 静态守卫聚合入口 = `scripts/run-static-guards.sh`（当前 2 个守卫）与 `scripts/tests/test_verify_runners_use_lib.sh`（已注册，经 `gate.sh` P5 / `make gate-static` 调用）；④ 现有守卫自测 = `scripts/tests/test_check_evidence_pins.sh`（F1–F5）。
- **差异核对（开工即做）**：`git fetch origin --prune` 后 `bash scripts/check-evidence-pins.sh` 与 `bash scripts/check-evidence-pins.sh --list`；`grep -nE 'git log|FIX_REF' scripts/verify-3567.sh scripts/verify-3574.sh scripts/verify-3584.sh scripts/verify-3585.sh scripts/verify-3631.sh`；确认 5 文件 pin 与 F4 一致、无新增未 pin runner。若 start 时 `origin/develop` 又出现 **第 6 个** 未 pin runner（本单 F1–F6 口径漂移），按 D2 走 `root_cause: plan_stale` 回 Architect，不擅自扩大 Files。
- **端点表（Endpoint Table Rule）**：N/A — 本单无后端/前端 API 调用、无路由/模型/migration 变更（`git diff --stat origin/develop -- backend frontend-pc frontend-mobile docs/spec` 为空），不触发 `api-endpoint-check`。
- **三层合约校验**：已选 `contract-check.md`；本单无数据流/表单/持久化/API 契约边界（仅脚本常量与静态守卫），`SKIP:CHECK_NOT_SELECTED` 不适用项按内联最小步骤确认为 N/A，记录于 Decision Lock D6。
- **工具预检**：`check-evidence-pins.sh` 只扫描 `scripts/verify-*.sh` 的引用来源（不判 runner 业务 token），支持 `--root` / `--allowlist` / `--list` / `--json`；盲区：不覆盖 `scripts/verify-*` 之外的其他脚本，且本单不改其判定逻辑。`test_check_evidence_pins.sh` 在 `tmp/` 建临时 git 仓库自测 5 fixture；`verify-3642.sh` 不执行 go/npm/vitest，不触发 P20。
- **数据初始化/执行顺序**：改 5 个 runner 的 pin 块 → 在 `test_verify_runners_use_lib.sh` 增加 `check-evidence-pins.sh` 调用 → 更新 `docs/ops/static-guards.md` purpose → 新增 `scripts/verify-3642.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3642.sh all` 生成 R1/R2 产物 → 生成 `docs/evidence/3642/evidence.json` 与 `docs/evidence/3642/pre-ready-3642.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 唯一判定：本单验收以 `bash scripts/check-evidence-pins.sh` 为准（`RESULT: PASS`，`DERIVE_VIOLATIONS=0`、`ALLOWLISTED=0`、`ALLOWLIST_BASELINE=0`、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0`、`BASELINE_MISMATCH=0`、`PIN_UNRESOLVED=0`），反推文件数 = 1 且唯一文件为 `scripts/verify-3433.sh`；不改守卫判定逻辑 | Architect（#3434 / #3436 既有契约） | 已锁定：R1 合同 token 全量断言 | 无 |
| D2 scope 冻结为当前 5 个未 pin runner（3567 / 3574 / 3584 / 3585 / 3631）：Issue 正文 3 个 + 上轮后新合入的 3584/3631；若 fix 前 `origin/develop` 再新增未 pin runner，按 `plan_stale` 回 Architect 补计划，不静默扩大或写入 allowlist | Architect（`check-evidence-pins.sh` 当前实测） | 已锁定：`### Files` 精确列 5 个 + 新 runner | 第 6 个未 pin runner 出现 → `scripts/escalation_router.sh --cause plan_gap` 回分析 |
| D3 回归防护：将 `check-evidence-pins.sh` 接入既有已注册静态守卫 `scripts/tests/test_verify_runners_use_lib.sh`（不新增第 3 个守卫，保持 `run-static-guards.sh` 的 `GUARDS_RUN=2` 与 #3473 文档锚点），由 `gate.sh` P5 / `make gate-static` 自动阻断新未 pin runner | Architect（Issue 期望「守卫应防止再次回归」；F7） | 已锁定：R2 断言 `STATIC_GUARD_WIRED=1` 与真实 `run-static-guards.sh` PASS | 若无 `gate.sh` 调用点或守卫数断言冲突 → 改为新增独立守卫并同步更新 `test_run_static_guards.sh`（需回 Architect） |
| D4 禁止通过 `scripts/evidence-pins-allowlist.txt` 缓解（保持 `# baseline_count: 0`，不新增条目）；不改 `scripts/verify-3433.sh` 的豁免负例 | Architect（#3434 ratchet 只减不增） | 已锁定：`GUARD_ALLOWLISTED=0`、`GUARD_ALLOWLIST_GROWTH=0`、`DERIVE_GREP_ONLY_EXEMPT=1` | 任何需要放宽 allowlist 的情况 → 回 Architect，不允许 |
| D5 5 个 runner 只做「历史反推 → 显式 pin + 自检 + export」引用点替换，不改各自 mode/断言/产物路径/重命令封装，不重跑原 Issue 的重 UI/构建 runner（行为保持） | Architect（F3/F8；Issue「不改 208 验收单原本范围」） | 已锁定：R1 只做静态 shape/语法断言；`### Out of Scope` 排除原产品测试/文档 | 若发现原 runner 行为受 pin 影响（如 pin 非祖先）→ 回 Architect |
| D6 检查模块与标签：`Checks-Index: v1`；`evidence.json.checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `contract-check.md`；`status:todo` / `size:S` 为流程/规模标签、不映射检查模块；`contract-check` 本单无 API/数据流边界按内联最小步骤记录 N/A | Architect（selector 输出） | 已登记 | 无 |
| D7 证据形态按 #3046：`scripts/verify-3642.sh` `source scripts/verify-lib.sh`，产物写 `docs/evidence/3642/R*.txt`（非 tmp），首行 provenance 末行 `RESULT: PASS`，每行合同一个产物；`docs/evidence/3642/plan.md` 由 `/work` 写入并与本评论一致 | Architect | 已锁定：Evidence Contract / Artifact Provenance / Files 均按此声明 | 对账失败按 `verify_lib_finish` 返回 FAIL，不放行 |

## Out of Scope

- 不改 `scripts/check-evidence-pins.sh`、`scripts/evidence-pins-allowlist.txt`、`scripts/tests/test_check_evidence_pins.sh` 的判定逻辑/阈值/夹具（守卫已能捕获；本单只修数据与接入调用点）。
- 不改 `scripts/verify-3433.sh`（其历史反推是受 marker 豁免的负例/守卫模式串），不把 `DERIVE_GREP_FILES` 降为 0。
- 不改 `scripts/run-static-guards.sh` 的守卫列表/计数、`scripts/tests/test_run_static_guards.sh`、`docs/ops/static-guards.md` 的调用点/扩展说明（保持 #3473 既有契约）；不新增第 3 个静态守卫。
- 不修改 5 个 runner 的 mode 逻辑、断言 token、证据产物路径、heavy/lock 封装，不重跑 #3567 / #3574 / #3584 / #3585 / #3631 的原 UI/构建验收 runner，不修改它们的历史 `docs/evidence/<N>/` 产物。
- 不改任何产品代码（`backend/`、`frontend-pc/src/`、`frontend-mobile/src/`、`docs/spec/`），不改核心文档，不新增 API/migration/UI 行为，不涉及预生产部署或真机复测。
- 不删除/不收窄既有测试覆盖；不改 `scripts/tests/verify-runners-allowlist.txt`（`baseline_count: 252`）。

### Workload

- Size: S
- Basis: 5 个 evidence runner 的同形态 pin 替换 + 1 个既有静态守卫增加 `check-evidence-pins.sh` 调用 + 1 个说明行 + 1 个新证据 runner（2 条静态合同行）；无产品/API/DB/文档规格改动
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `scripts/verify-3567.sh`
- `scripts/verify-3574.sh`
- `scripts/verify-3584.sh`
- `scripts/verify-3585.sh`
- `scripts/verify-3631.sh`
- `scripts/tests/test_verify_runners_use_lib.sh`
- `scripts/verify-3642.sh`
- `docs/ops/static-guards.md`

证据产物：

- `docs/evidence/3642/plan.md`
- `docs/evidence/3642/R1-pins-guard.txt`
- `docs/evidence/3642/R2-guard-selftest.txt`
- `docs/evidence/3642/evidence.json`
- `docs/evidence/3642/pre-ready-3642.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

