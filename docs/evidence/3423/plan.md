## Accepted Plan (Rev 2)

Issue: #3423 — [Bug] trunk 自检红：scripts/verify-2363-settlement.sh 未 source scripts/verify-lib.sh（verify-runners-use-lib 守卫 FAIL）
Checks-Index: v1
Tags: bug,scripts,verification

### 目标（一句话）

把 `scripts/verify-2363-settlement.sh` 改造为 #3046 契约形态（`source scripts/verify-lib.sh` + 首行 `verify_lib_provenance` + 末行 `verify_lib_finish` 对账），使 trunk 守卫 `scripts/tests/test_verify_runners_use_lib.sh` 在 `origin/develop` 上恢复绿色（`ALLOWLIST_COUNT=252` 不变），并证明该守卫仍能抓出「删掉 source 行」的违规 runner。

### Rev 2 变更（相对 Rev 1：只改证据生成顺序 / 产物 staging，实现 delta < 25 行）

Rev 1（本 Issue 上一条 Accepted Plan 评论）在合同层有一处**结构性不可满足**，由 architect 在 preflight 复核中自查发现（不需人类决策，故不落 Investigation Packet）：

- **Rev 1 缺陷**：Rev 1 的 C 步骤与 `r3` 把 runner 的 stdout **直接重定向到 tracked 文件** `docs/evidence/2363/R2-scenarios-verify.txt`。shell 在 exec 脚本**之前**就截断该 tracked 文件，而 `verify_lib_provenance` 在脚本启动时调 `verify_lib_dirty`（`scripts/verify-lib.sh:55-63`，`git status --porcelain --untracked-files=no`）→ 必然读到 `dirty=true`；更糟的是该文件在随后两遍通跑期间始终保持 modified，使 R1–R4 四份产物的 provenance 也全部是 `dirty=true`。这与 G0 的 `dirty=false` 断言**结构性冲突**，`/work` 必然触发 `plan_gap` 返工。
- **Rev 2 处置（三点）**：
  1. **2363 产物改成 `tmp/` staging 后 `cp`**：`FIX_REF=<fix sha> bash scripts/verify-2363-settlement.sh scenarios > tmp/2363-scenarios.txt && cp tmp/2363-scenarios.txt docs/evidence/2363/R2-scenarios-verify.txt`。provenance 在被截断之前计算，且 `tmp/` 不被 `--untracked-files=no` 计入 → `dirty=false`。
  2. **提交顺序改为三段**：fix commit A（runner + 回执合同）→ 生成并提交回执产物（commit B）→ 再在**干净树**上跑 `r1..r4` 两遍并提交证据（commit C）。通跑期间 tracked 树干净，provenance 恒为 `dirty=false`。
  3. **`r3` 改为只校验不重写**：重生成只落 `tmp/`，与已提交产物逐字节比对后转出 `RECEIPT_REPRO`（1 = 一致）；`r3` 绝不写 tracked 文件，因此第二遍通跑与后续 review 重放都不再污染 provenance。
- **不选「接受 `dirty=true`」**：`dirty` 是证据可信度的核心字段，`dirty=true` 的产物无法证明「与提交内容一致」，G0 也随之失去意义；也不选「把该产物移出 tracked」——它是 #2363 R2 回执的唯一机器可读抽取产物，必须可复现、可追溯。
- **Rev 1 评论作废**：本 Rev 2 是唯一有效计划；Rev 1 期间未产生任何证据产物（analyze 阶段不运行证据命令）。

### 根因与范围（Input Truth 结论）

- **根因**：`scripts/verify-2363-settlement.sh` 由 `557f6214b`（#2363/#2458，2026-12 合入）引入，沿用旧范式（自拼 token 输出、无 provenance、无 `verify_lib_finish` 对账），且不在 `scripts/tests/verify-runners-allowlist.txt` 的 252 条冻结清单内。allowlist 政策「只减不增」（#3046 D3 / 规则 8）→ 追加 allowlist 不是合法修法。
- **analyze 只读实测**（本节点，`git rev-parse --short HEAD` = `03e49d6da7b0`，分支 `develop`；目标文件在 `HEAD` 与 `origin/develop@60fdd8e9c` 上一致，`git diff origin/develop HEAD -- scripts/verify-2363-settlement.sh` 为空）：
  - `bash scripts/tests/test_verify_runners_use_lib.sh` → `FAIL: runners missing 'source scripts/verify-lib.sh': scripts/verify-2363-settlement.sh`、`RUNNERS_NONCOMPLIANT=1`、`ALLOWLIST_BASELINE=252`、`ALLOWLIST_COUNT=252`、`ALLOWLIST_SHRINK_OK=1`、`UNLISTED_FAIL=1`、`SELFTEST_EXIT=1`、`RESULT: FAIL`（exit 1）。非合规 runner **恰好 1 个**（`git ls-files 'scripts/verify-*.sh'` 共 374 个）。
  - `grep -n 2363 scripts/tests/verify-runners-allowlist.txt` → 无输出（确认未冻结）。
  - `git show HEAD:scripts/verify-2363-settlement.sh | grep -n 'verify-lib\|verify_lib_finish'` → 无输出（确认未接线）。
- **处置选择**：采纳 Issue 的**首选方案**（改造 runner），不追加 allowlist、不改守卫断言、不删除 runner。理由：`verify-2363-settlement.sh` 是 `docs/evidence/2363/R2-scenarios-verify.txt` 的唯一可复现生成器（R2 回执 token 的确定性抽取器），删除会让既有回执证据链失去重放入口。
- **`verify_lib_finish` 的合同来源（关键设计点）**：`verify_lib_finish 2363` 默认读 `docs/evidence/2363/plan.md`，而该文件**不存在**（`docs/evidence/2363/` 仅有 `R2-owner-receipt.md` / `R2-scenarios.md` / `R2-scenarios-verify.txt`）。#2363 的 Accepted Plan 只存在于 GitHub 评论（Rev.2，且 2026-12-09 又追加了 R2 口径修订），其合同行引用的是**从未落盘**的其它产物。两种做法：
  - 写 `docs/evidence/2363/plan.md`（伪造成 Accepted Plan）→ 否决：会与 #2363 自身后续 `/analyze` 的 `plan.md` 写入冲突，且大量合同行必然 `BAD_ARTIFACT`。
  - **新增 `docs/evidence/2363/R2-contract.md`**（本单定义的回执 token 合同，显式声明「不是 #2363 的计划」），runner 以 `--plan docs/evidence/2363/R2-contract.md` 对账 → **采纳**。这与守卫自身的合规 fixture 用法一致（`scripts/tests/test_verify_runners_use_lib.sh` 内 `verify_lib_finish 3046 --plan scripts/tests/fixtures/contract-tokens/plan-ok.md`）。
- **工具可行性预检（analyze 只读实测，产物落 `tmp/`，已删除）**：
  - `bash scripts/contract-tokens.sh --plan tmp/3423-preflight/2363-contract.md --lint-plan` → `LINT: PASS`。
  - 同一合同对现有（无 provenance）产物 → 仅 `PROVENANCE_MISSING:R2:...` + `VERIFY_HIT=8` / `VERIFY_MISS=0` / `VERIFY_MISMATCH=0`，`VERIFY: FAIL`（exit 1）→ 证明 8 个 token 的取值已对齐，唯一缺口是首行 provenance。
  - 给 `tmp/` 副本补上 provenance 行后 `--verify --dir tmp/...` → `VERIFY: PASS`（exit 0）；再经 `verify_lib_finish 2363 --plan <合同> --dir <副本根>` → `RESULT: PASS`（exit 0）→ 证明改造后 `selfcheck` 可确定性 exit 0。
- **工具盲区**：守卫是**静态 grep**（`sources_lib` 正则匹配到即放过），不校验 `verify_lib_finish` 是否真被调用 → 由 R2 的 `selfcheck`（真实执行 provenance + 合同对账）+ R2 负例补足；`git ls-files` 只扫 tracked 文件 → R4 直接改 tracked 文件并用 `trap` + `git checkout --` 恢复。
- **不重跑 #2363 的 R2 业务模式**：R2 回执是预生产人工/ops 证据（`docs/evidence/2363/R2-owner-receipt.md` 已签署 12/12 PASS），本单只重生成**确定性 token 抽取产物**（纯 python3 读 markdown，不连 DB、不写业务数据）。
- **拒绝规则**：改造后 `bash scripts/verify-2363-settlement.sh selfcheck` 不能 exit 0，或 `docs/evidence/2363/R2-scenarios-verify.txt` 对账出现 `VERIFY_MISS>0` / `PROVENANCE_MISSING`，或守卫仍 `RUNNERS_NONCOMPLIANT>=1` → 不得 ready，回 Architect。
- **环境前提**：全部证据命令为纯 bash + git + python3（无 go / PG / node / npm），单条 < 30 秒；临时目录一律落仓库 `tmp/`。

### 变更清单（逐项可执行）

#### A. `scripts/verify-2363-settlement.sh` 机械改造（单文件）

1. **接线**：在 `REPO=...` / `DEFAULT_RECEIPT=...` 之后加入 `ISSUE=2363`、`CONTRACT="$REPO/docs/evidence/2363/R2-contract.md"`、`cd "$REPO"`，随后：
   ```bash
   # shellcheck source=scripts/verify-lib.sh
   . "$REPO/scripts/verify-lib.sh"
   ```
2. **新增 `selfcheck` 模式**（不读写业务数据、不写产物）：`verify_lib_provenance "$ISSUE" || exit 2` → `verify_lib_finish "$ISSUE" --plan "$CONTRACT"` → `exit $?`；用法注释同步追加一行。`selfcheck` 不依赖 `--receipt`。
3. **`scenarios` 模式首行 provenance**：进入该分支后先 `verify_lib_provenance "$ISSUE" || exit 2`（落盘产物首行），再走原有回执解析。回执不可读的早退路径必须补 `verify_lib_result fail` 后再 `exit 1`（产物末行仍可判定）。
4. **`scenarios` 模式末行对账**：把裸 `python3 ... <<'PY'` 改为捕获退出码——`0` → `verify_lib_finish "$ISSUE" --plan "$CONTRACT"; exit $?`；`1` → `verify_lib_result fail; exit 1`；其它（如 python3 缺失）→ stderr 报 `ERROR:` 后 `exit 2`。**断言失败路径不得被对账追加 `RESULT: PASS`**（#3212 D3 / #3125 教训）。
5. **`template` 模式**：保留 `TEMPLATE=<path>` 输出，末尾同样以 `verify_lib_finish "$ISSUE" --plan "$CONTRACT"` 收尾（模板模式不是业务回执，只用于 ops 现场生成空白回执）。
6. **头部注释**追加：`# #3046/#3423：source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账；selfcheck 只做接线自检。`

**保持不变（红线）**：回执解析规则（12 场景名、列集合、`YL########-###`、签名/日期/版本、`12/12 PASS` 摘要）、token 名称与取值语义（`R2_ROWS` / `R2_PASS` / `R2_FAIL` / `R2_MISSING` / `R2_RECEIPT_VERSION` / `R2_SIGNED` / `R2_RECEIPT_OK` / `R2_SCENARIOS_OK` / `R2_STATUS`）、`docs/evidence/2363/R2-owner-receipt.md` 与 `R2-scenarios.md`（零改动）、`scripts/tests/verify-runners-allowlist.txt` 与 `scripts/tests/test_verify_runners_use_lib.sh`（零改动）。

#### B. 新增 `docs/evidence/2363/R2-contract.md`（回执 token 合同，非计划）

- 首段说明：由 #3423 引入，是 `verify_lib_finish` 的对账输入（#2363 的 Accepted Plan 只在 GitHub 评论，未落 `plan.md`）；本文件只描述 R2 回执产物，**不是** #2363 的计划。
- `## Evidence Contract` 单行（7 列）：命令 `FIX_REF=<fix sha> bash scripts/verify-2363-settlement.sh scenarios > tmp/2363-scenarios.txt && cp tmp/2363-scenarios.txt docs/evidence/2363/R2-scenarios-verify.txt`；产物 `docs/evidence/2363/R2-scenarios-verify.txt`；断言 8 个 token（`R2_ROWS=12` / `R2_PASS=12` / `R2_FAIL=0` / `R2_MISSING=0` / `R2_RECEIPT_VERSION=1` / `R2_SIGNED=1` / `R2_RECEIPT_OK=1` / `R2_SCENARIOS_OK=1`）；负例「回执缺场景/订单号非法 → `R2_MISSING` 非 0 且 `R2_RECEIPT_OK=0`，产物末行 `RESULT: FAIL`」；责任人 `dev`。
- 必须 `bash scripts/contract-tokens.sh --plan docs/evidence/2363/R2-contract.md --lint-plan` → `LINT: PASS`。

#### C. 重新生成 `docs/evidence/2363/R2-scenarios-verify.txt`（8 个 R2 token 不变，新增首行 provenance + 末行 `RESULT:`）

在 **fix commit A 之后**、干净树上执行 `FIX_REF=<A 的 sha> bash scripts/verify-2363-settlement.sh scenarios > tmp/2363-scenarios.txt && cp tmp/2363-scenarios.txt docs/evidence/2363/R2-scenarios-verify.txt`，随后单独提交（commit B，`docs(evidence): regenerate #2363 R2 token artifact (#3423)`）。**禁止**把 stdout 直接重定向到该 tracked 文件（见 Rev 2 变更第 1 点）。

#### D. 新增 `scripts/verify-3423.sh`（本单证据执行器，4 个模式）

自身遵守 #3046 契约：`cd "$(git rev-parse --show-toplevel)"` + `. scripts/verify-lib.sh`；首行 `verify_lib_provenance 3423`；每个模式末尾 `verify_lib_finish 3423`（退出码取 lib 返回码）；临时目录全部落 `tmp/`；不跑 go / PG / node / npm。

- `r1` 守卫真实扫描：`bash scripts/tests/test_verify_runners_use_lib.sh` 原样收录，转出 `GUARD_EXIT` / `RUNNERS_NONCOMPLIANT` / `ALLOWLIST_BASELINE` / `ALLOWLIST_COUNT` / `ALLOWLIST_SHRINK_OK` / `UNLISTED_FAIL` / `SELFTEST_EXIT`。
- `r2` 改造形态 + 接线自检：静态断言 `scripts/verify-2363-settlement.sh` 含 `source|.` … `verify-lib.sh` 行、`verify_lib_provenance`、`verify_lib_finish`（`SOURCES_LIB` / `PROVENANCE_LIB` / `FINISH_LIB`）；真实执行 `bash scripts/verify-2363-settlement.sh selfcheck`（`SELFCHECK_EXIT=0`、首行 provenance → `WIRING_PROVENANCE=1`、末行 `RESULT: PASS` → `WIRING_RESULT=1`）；`bash scripts/contract-tokens.sh --plan docs/evidence/2363/R2-contract.md --lint-plan`（`CONTRACT2363_LINT=1`）；负例：`tmp/` 副本删掉 lib source 行后 `selfcheck` 必须非 0 → `NEG_SELFCHECK_NONZERO=1`。
- `r3` R2 回执产物**只校验不重写**：以 `FIX_REF` 重生成到 `tmp/2363-scenarios.txt`（不触碰 tracked 文件），与已提交产物逐字节 `diff` → `RECEIPT_REPRO=1`；对已提交产物断言首行 provenance（`RECEIPT_PROV`）与末行 `RESULT: `（`RECEIPT_RESULT`）；`bash scripts/contract-tokens.sh --plan docs/evidence/2363/R2-contract.md --verify` 取 `VERIFY_HIT`/`VERIFY_MISS`/`VERIFY_MISMATCH` 转出为 **`CONTRACT2363_HIT` / `CONTRACT2363_MISS` / `CONTRACT2363_MISMATCH`**（**禁止**在合同中直接使用 lib 保留名 `VERIFY_*`：`verify_lib_finish` 会把自身的 `VERIFY_*` 摘要写进同一产物）；负例 ①：`tmp/` 产物副本删掉一条 `R2_*` token → `--verify --dir <副本根>` 必须 `VERIFY_MISS>=1` → `DRIFT_DETECTED=1`；负例 ②：静态不变量 `RESERVED_TOKEN_CLASH=0`（扫描 `docs/evidence/3423/plan.md` 的 `### Evidence Contract` 段内 `VERIFY_(HIT|MISS|MISMATCH|MANUAL)=[0-9]+` 出现次数），并把 `tmp/` plan 副本注入一条保留名后同一扫描必须给出 `RESERVED_CLASH_INJECTED=1`（证明扫描非恒定 0）。
- `r4` 守卫负例（红→绿）：记录 `scripts/verify-2363-settlement.sh` 的 sha256 → `trap` 注册恢复（`git checkout -- <file>`）→ 删掉 lib source 行 → 跑守卫（必须 `NEG_GUARD_RC=1`、`NEG_NONCOMPLIANT=1`、`NEG_LISTED=1`）→ 恢复 → 再跑守卫（`CLEAN_GUARD_RC=0`、`CLEAN_NONCOMPLIANT=0`）→ `RESTORED=1`（`git diff --quiet -- <file>` 且 sha256 与备份一致）。

`FIX_REF` 解析：优先环境变量，其次 `git log --grep="^fix(issue-3423)" -1 --format=%H`，缺失回落 `HEAD`（同 #3125/#3212）；因此本单 fix commit 的提交信息必须以 `fix(issue-3423)` 开头。

**两遍口径**：`verify_lib_finish` 每次对账**全部 4 行**，首次通跑时后续产物尚未落盘 → 靠前的模式会 `RESULT: FAIL`（预期）。按 `r1→r2→r3→r4` 从零落盘一遍后再跑一遍，以**第二遍**（产物齐备、`r3` 不写 tracked 文件、树干净）的 `exit 0` / `RESULT: PASS` 作为验收值。

#### E. 执行顺序（/work）

1. 把本 Rev 2 计划逐字写入 `docs/evidence/3423/plan.md`，`bash scripts/plan-lint.sh --issue 3423 docs/evidence/3423/plan.md` 自检。
2. 实施 A/B 两个文件（runner 改造 + 回执合同），提交为 **fix commit A**（提交信息以 `fix(issue-3423)` 开头）。
3. 按 C 生成 `docs/evidence/2363/R2-scenarios-verify.txt`（`tmp/` staging + `cp`），单独提交为 **commit B**。
4. 在干净树上按 `r1→r2→r3→r4` **从零跑两遍**，以第二遍产物与 `RESULT: PASS` 为准；生成 `docs/evidence/3423/evidence.json`（`checks_applied` 含 baseline 模块：`light-heavy` / `verification-matrix` / `plan-completeness`），一并提交为 **commit C**。
5. 跑 `pre-ready-check.sh 3423` 产出 `docs/evidence/3423/pre-ready-3423.json` 并提交，确认 P12/P13 通过后置 `status:ready`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 trunk 守卫恢复绿色（唯一非合规 runner 已接 lib） | `scripts/verify-2363-settlement.sh`、`scripts/tests/test_verify_runners_use_lib.sh`（只读） | `bash scripts/verify-3423.sh r1` | issue-3423 干净树 + runner 已改造 | Linux host（纯 bash + git） | `GUARD_EXIT=0`、`RUNNERS_NONCOMPLIANT=0`、`ALLOWLIST_BASELINE=252`、`ALLOWLIST_COUNT=252`、`ALLOWLIST_SHRINK_OK=1`、`UNLISTED_FAIL=1`、`SELFTEST_EXIT=0`、末行 `RESULT: PASS` | R1 |
| R2 runner 改造形态 + 接线可执行（provenance/finish 真实生效） | `scripts/verify-2363-settlement.sh`、`docs/evidence/2363/R2-contract.md` | `bash scripts/verify-3423.sh r2` | 改造后（`selfcheck` 真实执行 + `tmp/` 无 lib 副本负例） | Linux host | `SOURCES_LIB=1`、`PROVENANCE_LIB=1`、`FINISH_LIB=1`、`CONTRACT2363_LINT=1`、`SELFCHECK_EXIT=0`、`WIRING_PROVENANCE=1`、`WIRING_RESULT=1`、`NEG_SELFCHECK_NONZERO=1` | R2 |
| R3 R2 回执 token 产物满足合同且可逐字节复现 | `docs/evidence/2363/R2-scenarios-verify.txt`、`docs/evidence/2363/R2-contract.md` | `bash scripts/verify-3423.sh r3` | 干净树上（`r3` 只读校验，不重写 tracked 文件） | Linux host | `CONTRACT2363_HIT=8`、`CONTRACT2363_MISS=0`、`CONTRACT2363_MISMATCH=0`、`RECEIPT_PROV=1`、`RECEIPT_RESULT=1`、`RECEIPT_REPRO=1`、`DRIFT_DETECTED=1`、`RESERVED_TOKEN_CLASH=0`、`RESERVED_CLASH_INJECTED=1` | R3 |
| R4 守卫负例：删 source 行必判红，恢复后回绿 | `scripts/verify-2363-settlement.sh`、`scripts/tests/test_verify_runners_use_lib.sh`（只读） | `bash scripts/verify-3423.sh r4` | 临时删掉 lib source 行 → `trap` 恢复 | Linux host | `NEG_GUARD_RC=1`、`NEG_NONCOMPLIANT=1`、`NEG_LISTED=1`、`CLEAN_GUARD_RC=0`、`CLEAN_NONCOMPLIANT=0`、`RESTORED=1` | R4 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 守卫真实扫描 | issue-3423 fix commit 干净树 + 374 个 tracked runner + allowlist 252 条（`# baseline_count: 252`） | `bash scripts/verify-3423.sh r1`（内部调 `bash scripts/tests/test_verify_runners_use_lib.sh`） | `docs/evidence/3423/R1-guard.txt`（文本 token） |
| R2 改造形态 | `scripts/verify-2363-settlement.sh` 实体 + `docs/evidence/2363/R2-contract.md` + `tmp/` 删 lib 行副本（负例） | `bash scripts/verify-3423.sh r2`（内部执行 runner `selfcheck` + `contract-tokens --lint-plan`） | `docs/evidence/3423/R2-2363-wiring.txt`（文本 token） |
| R3 回执对账 | `docs/evidence/2363/R2-owner-receipt.md`（12/12 PASS 已签署）+ 已提交 `R2-scenarios-verify.txt` + `R2-contract.md` + `tmp/` 删 token 副本（负例①）+ `tmp/` 注入保留名的 plan 副本（负例②） | `bash scripts/verify-3423.sh r3`（内部调 `contract-tokens --verify`，重生成只落 `tmp/`） | `docs/evidence/3423/R3-2363-receipt.txt`（文本 token） |
| R4 守卫负例 | 同一 fix commit 工作树，`scripts/verify-2363-settlement.sh` 临时去掉 lib source 行（`trap` + `git checkout --` 恢复） | `bash scripts/verify-3423.sh r4`（内部两次调守卫） | `docs/evidence/3423/R4-negative.txt`（文本 token） |

### Assertions

- headers：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`
- title/section order：本计划顺序为 Verification Matrix → G0 Golden Acceptance → Evidence Contract → Bug Reflection Matrix → Artifact Provenance → Input Truth → Decision Lock → Out of Scope → Files → Workload
- row count：矩阵 4 行、合同 4 行（1:1，R1–R4）
- ID set：合同行 ID 恰好 `R1`..`R4`，无重复、无缺失
- derived values：`RUNNERS_NONCOMPLIANT` / `CLEAN_NONCOMPLIANT` / `CONTRACT2363_MISS` / `CONTRACT2363_MISMATCH` / `RESERVED_TOKEN_CLASH` 必须为 0；`NEG_NONCOMPLIANT` / `NEG_GUARD_RC` / `NEG_LISTED` / `DRIFT_DETECTED` / `RESERVED_CLASH_INJECTED` / `RECEIPT_REPRO` 必须为 1；`CLEAN_GUARD_RC` 必须为 0；`CONTRACT2363_HIT` 必须为 8
- provenance：`commit` 为本单 fix commit，`dirty=false`（证据在 fix commit 之后、干净树（commit B 之后）上生成；2363 产物经 `tmp/` staging）
- negative：R4 必须同时出现 `NEG_GUARD_RC=1`（守卫仍能抓违规）与 `CLEAN_GUARD_RC=0`（恢复后回绿）；R3 必须出现 `DRIFT_DETECTED=1`（副本删一条 `R2_*` token 后对账转红）与 `RESERVED_CLASH_INJECTED=1`（注入保留名被抓）；任一缺失即判红

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3423.sh r1 > docs/evidence/3423/R1-guard.txt` | `docs/evidence/3423/R1-guard.txt` | exit 0 且含 `GUARD_EXIT=0` `RUNNERS_NONCOMPLIANT=0` `ALLOWLIST_BASELINE=252` `ALLOWLIST_COUNT=252` `ALLOWLIST_SHRINK_OK=1` `UNLISTED_FAIL=1` `SELFTEST_EXIT=0` | 7 个 token 全为期望值且末行 `RESULT: PASS` | 任一 runner 未 source lib → `RUNNERS_NONCOMPLIANT>=1` 且末行 `RESULT: FAIL`（R4 即该负例的真实执行）；把 runner 追加进 allowlist → `ALLOWLIST_COUNT>252`、`ALLOWLIST_SHRINK_OK=0` | dev |
| R2 | `bash scripts/verify-3423.sh r2 > docs/evidence/3423/R2-2363-wiring.txt` | `docs/evidence/3423/R2-2363-wiring.txt` | exit 0 且含 `SOURCES_LIB=1` `PROVENANCE_LIB=1` `FINISH_LIB=1` `CONTRACT2363_LINT=1` `SELFCHECK_EXIT=0` `WIRING_PROVENANCE=1` `WIRING_RESULT=1` `NEG_SELFCHECK_NONZERO=1` | 8 个 token 全为期望值 | `tmp/` 副本删掉 lib source 行后 `selfcheck` 非 0 → `NEG_SELFCHECK_NONZERO=1`；只 grep 调用而未真实执行 `selfcheck` → `SELFCHECK_EXIT` 缺失即判红 | dev |
| R3 | `bash scripts/verify-3423.sh r3 > docs/evidence/3423/R3-2363-receipt.txt` | `docs/evidence/3423/R3-2363-receipt.txt` | exit 0 且含 `CONTRACT2363_HIT=8` `CONTRACT2363_MISS=0` `CONTRACT2363_MISMATCH=0` `RECEIPT_PROV=1` `RECEIPT_RESULT=1` `RECEIPT_REPRO=1` `DRIFT_DETECTED=1` `RESERVED_TOKEN_CLASH=0` `RESERVED_CLASH_INJECTED=1` | 9 个 token 全为期望值 | `tmp/` 产物副本删掉一条 `R2_*` token → `VERIFY_MISS>=1`（`DRIFT_DETECTED=1`），证明对账非恒绿；回执被改坏（缺场景/非法订单号）→ 重生成与已提交产物 `diff` 非空 → `RECEIPT_REPRO=0`，且对账 `CONTRACT2363_MISS>0`；把 `tmp/` plan 副本合同段注入保留名 → `RESERVED_CLASH_INJECTED=1`（证明保留名扫描非恒定） | dev |
| R4 | `bash scripts/verify-3423.sh r4 > docs/evidence/3423/R4-negative.txt` | `docs/evidence/3423/R4-negative.txt` | exit 0 且含 `NEG_GUARD_RC=1` `NEG_NONCOMPLIANT=1` `NEG_LISTED=1` `CLEAN_GUARD_RC=0` `CLEAN_NONCOMPLIANT=0` `RESTORED=1` | 6 个 token 全为期望值 | 若守卫只靠「缩小扫描面」变绿（不点名该文件）→ `NEG_LISTED=0`；若恢复失败（文件仍缺 lib 行）→ `CLEAN_GUARD_RC!=0` / `RESTORED=0`，本行判红 | dev |

## Bug Reflection Matrix

| 项 | 结论 |
|----|------|
| symptom（症状） | 在 `origin/develop` 上执行 `bash scripts/tests/test_verify_runners_use_lib.sh` → `RESULT: FAIL`，点名 `scripts/verify-2363-settlement.sh`（`RUNNERS_NONCOMPLIANT=1`，exit 1） |
| trigger（触发条件） | 任何以 develop 为基线的分支/节点执行该守卫；与分支自身改动无关（trunk 不变量红）；把该守卫写进验收行的 Issue 在实现完成时仍会拿到 `RESULT: FAIL`（#3201 R5 / #3212 同类） |
| root cause（根因） | `scripts/verify-2363-settlement.sh`（`557f6214b`，2026-12 合入）沿用旧范式（自拼 token 输出、无 provenance、无 `verify_lib_finish` 对账），且未进 allowlist 冻结清单；#3046 规则「新增/修改 runner 必须 source lib」没有在合入时被强制 |
| test blind spot（测试盲点） | 守卫存在但不在 `pre-ready` / 批次 gate / watcher 的任何调用链上（#2271 起即如此），只在人工执行时暴露；`git ls-files 'scripts/verify-*.sh'` 的 374 个 runner 无新增核对 |
| contract-layer blind spot（合同层盲点） | ① `verify_lib_finish` 会把自身 `VERIFY_HIT`/`VERIFY_MISS`/`VERIFY_MISMATCH`/`VERIFY_MANUAL` 摘要写进同一产物（`scripts/verify-lib.sh:123-125`），而 `contract-tokens.sh` 对同名 token 取全部取值的并集判等（`scripts/contract-tokens.sh:337-349`）→ 合同里直接写 `VERIFY_*` 会结构性不可满足（#3212 Rev 2 实测）；② 把 runner stdout 重定向到 tracked 产物会让 `verify_lib_dirty` 读到 `dirty=true`（Rev 1 自身的缺陷）→ 本单用 `CONTRACT2363_*` 前缀 + `RESERVED_TOKEN_CLASH=0` 静态不变量 + `tmp/` staging 规避 |
| same-class paths（同类路径） | `git ls-files 'scripts/verify-*.sh'` 共 374 个；守卫实测仅此 1 个非合规（#3125/#3212 已收口 2949 / 2839 / 2849 / 2992 / 3042 / 3047）；allowlist 252 条冻结项按政策豁免，本单不动 |
| fix layer（修复层） | runner 层（`scripts/verify-2363-settlement.sh`）+ 回执合同（`docs/evidence/2363/R2-contract.md`）+ 本单证据执行器（`scripts/verify-3423.sh`）；不改守卫断言、不改 allowlist、不改产品代码 |
| red-green（红绿实证） | 修前：守卫红、`RUNNERS_NONCOMPLIANT=1`（本次 analyze 实测）；修后：`RUNNERS_NONCOMPLIANT=0` + `RESULT: PASS`（R1）；R4 再次删掉 source 行把守卫打红（`NEG_GUARD_RC=1`、`NEG_LISTED=1`），恢复后回绿（`CLEAN_GUARD_RC=0`、`RESTORED=1`） |
| prevention（防复发） | 新/改 runner 一律 source lib 并以 `verify_lib_finish` 收尾（守卫可判定）；`verify-2363-settlement.sh` 增加 `selfcheck` 模式，任何节点一条命令即可核对接线与合同对账；把守卫接入 pre-ready / 批次 gate 属全局工具链变更，见 Out of Scope |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3423/R1-guard.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3423/R2-2363-wiring.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3423/R3-2363-receipt.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3423/R4-negative.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/2363/R2-scenarios-verify.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：`scripts/tests/test_verify_runners_use_lib.sh`（唯一判定：`scan_runners` + `is_allowlisted` + `sources_lib` 正则 `^[[:space:]]*(\.[[:space:]]|source[[:space:]])[^#]*verify-lib\.sh`）、`scripts/tests/verify-runners-allowlist.txt`（252 条 + `# baseline_count: 252`，只减不增）、`scripts/verify-lib.sh`（provenance / finish 语义）、`scripts/contract-tokens.sh`（合同 token 的唯一判定）。
- **差异核对**：Issue 正文的复现输出与本次 analyze 实测逐项一致（1 个非合规 runner、252/252、`UNLISTED_FAIL=1`、`SELFTEST_EXIT=1`、exit 1）；`git ls-files 'scripts/verify-*.sh' | wc -l` = 374。
- **改造可行性预检**：见「根因与范围」中的三条 preflight（`LINT: PASS`；现有产物仅 `PROVENANCE_MISSING` + `VERIFY_HIT=8`；补 provenance 后 `VERIFY: PASS`、`verify_lib_finish` → `RESULT: PASS` exit 0）。
- **工具盲区**：守卫是静态 grep（不校验 `verify_lib_finish` 是否真被调用）→ R2 `selfcheck` + 负例补足；`git ls-files` 只覆盖 tracked 文件 → R4 改 tracked 文件并用 `trap`/`git checkout --` 恢复；`contract-tokens --verify` 只校验「token 存在且取值一致」，不校验业务语义 → R3 另断言首行 provenance、末行 `RESULT:` 与逐字节可复现。
- **损坏输入拒绝规则**：回执不可读 / 缺场景 / 订单号非法 / 结论非 PASS|FAIL → runner 打印 token 后以 `RESULT: FAIL` 退出（非 0），不得把坏回执写成 PASS 产物。
- **环境前提**：纯 bash + git + python3；单条命令 < 30 秒；`TMPDIR` 与临时目录一律落仓库 `tmp/`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 处置方式：改造 `scripts/verify-2363-settlement.sh`（Issue 首选方案），不删除 runner、不动 allowlist | architect | 已锁定：该 runner 是 `docs/evidence/2363/R2-scenarios-verify.txt` 的唯一可复现生成器；allowlist 政策只减不增 | 已锁定，无阻塞 |
| D2 `verify_lib_finish` 的合同来源 = 新增 `docs/evidence/2363/R2-contract.md`（显式声明「不是 #2363 的 Accepted Plan」），不新建 `docs/evidence/2363/plan.md` | architect | 已锁定：`docs/evidence/2363/plan.md` 不存在，伪造会与 #2363 后续 `/analyze` 写入冲突；`--plan <任意文件>` 是 lib 既有用法（守卫自身的合规 fixture 即如此） | 若 review 要求改用 2363 真实 plan → 回 Architect 增补（不得就地编造合同） |
| D3 断言失败路径只写 `RESULT: FAIL`，不得由 `verify_lib_finish` 追加 `RESULT: PASS` | architect | 已锁定：#3212 D3 / #3125 修复轮已确立 | 已锁定，无阻塞 |
| D4 不在本单重跑 #2363 的 R2 预生产业务场景，只重生成确定性 token 产物 | architect | 已锁定：回执是已签署的预生产人工证据；重跑需预生产 DB 与真实订单，会改写已关闭/停放 Issue 的证据链 | 若 review 要求业务重跑 → 回 Architect 增补 |
| D5 守卫脚本与 allowlist 一行不改（验收规则不自改） | architect | 已锁定：#3046 规则 8 + 本单验收前提（`ALLOWLIST_COUNT=252` 不变） | 已锁定，无阻塞 |
| D6 检查模块：selector 返回 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag`，并告警 `WARN:CHECK_UNKNOWN_TAG scripts` / `WARN:CHECK_UNKNOWN_TAG verification`（本仓无该两标签映射）；`frontend-diag`（前端 JS 运行时错误）判定不适用，执行内联最小步骤并记录 `SKIP:CHECK_NOT_APPLICABLE frontend-diag` | architect | 已锁定 | 已锁定，无阻塞 |
| D7 合同 token 名不得取用 lib 保留名 `VERIFY_HIT` / `VERIFY_MISS` / `VERIFY_MISMATCH` / `VERIFY_MANUAL`；跨 runner 的测量一律加 `CONTRACT2363_` 前缀，并写成静态不变量 `RESERVED_TOKEN_CLASH=0` | architect | 已锁定：#3212 Rev 2 已实测该冲突会让合同结构性不可满足 | 若实现无法稳定给出该 token → 回 Architect，不得静默删除断言 |
| D8 Workload：Size=M（2 个实现脚本 + 1 份回执合同 + 4 条证据行；无产品代码、无迁移、无 DB、无外部依赖） | architect | 已锁定 | 已锁定，无阻塞 |
| D9 `FIX_REF` 解析规则：环境变量 → `git log --grep="^fix(issue-3423)" -1 --format=%H` → `HEAD`；因此 fix commit 信息必须以 `fix(issue-3423):` 开头 | architect | 已锁定（同 #3125/#3212 惯例） | 缺失时 provenance 会以 `HEAD` 归属；若与 fix commit 不一致，R1–R4 的 provenance 断言判红 |
| D10 证据生成顺序与 staging：2363 产物一律 `tmp/` staging 后 `cp`（禁止直接重定向到 tracked 文件）；提交顺序 = fix commit A → 回执产物 commit B → 干净树跑 `r1..r4` 两遍 → 证据 commit C；`r3` 只校验不重写 tracked 文件 | architect | 已锁定：Rev 1 该处结构性冲突（directed redirect 使 `dirty=true`）已由 preflight 证明，`dirty=false` 是 G0 的核心断言 | 若执行中发现别的脏源（例如 `prepare.sh` 软链）→ 先清理再生成，禁止接受 `dirty=true` |

## Out of Scope

- **把守卫接入 `pre-ready-check.sh` / 批次 gate / watcher 调用链**：`~/.config/opencode` 全局工具链，跨项目口径变更需在 opencode 仓库另立 Issue，不在本单静默扩张。
- **新增/删除 allowlist 条目（含抬高 `# baseline_count:`）或修改 `scripts/tests/test_verify_runners_use_lib.sh` 的断言/扫描面**：验收规则不自改（D5）。
- **其余 373 个 runner**：守卫实测均合规或为 allowlist 冻结项，本单不动。
- **重跑 #2363 的 R2 预生产业务场景 / 修改 `R2-owner-receipt.md`、`R2-scenarios.md`**：回执是人工签署证据（D4）。
- **修改 `scripts/verify-lib.sh` 的摘要格式（如把 `VERIFY_*` 改名）或 `verify_lib_dirty` 语义**：全仓共享契约，属全局工具链变更；本单只在合同侧加限定前缀 + `tmp/` staging（D7/D10）。
- **仓级排查其它 `docs/evidence/*/plan.md` 是否占用 lib 保留名**：属仓级治理，另立 Issue。
- **AGENTS.md / README 文档更新**：规则（#3046 第 3/4/8 条）已存在且本单完全遵循，无需核心文档变更（因此不触发 `[Core Update Required]`）。

### Files（变更文件清单）

- `scripts/verify-2363-settlement.sh`
- `scripts/verify-3423.sh`
- `scripts/tests/test_verify_runners_use_lib.sh`（只读引用，本单不改）
- `docs/evidence/2363/R2-contract.md`
- `docs/evidence/2363/R2-scenarios-verify.txt`
- `docs/evidence/3423/plan.md`
- `docs/evidence/3423/evidence.json`
- `docs/evidence/3423/pre-ready-3423.json`
- `docs/evidence/3423/R1-guard.txt`
- `docs/evidence/3423/R2-2363-wiring.txt`
- `docs/evidence/3423/R3-2363-receipt.txt`
- `docs/evidence/3423/R4-negative.txt`

### Workload

- Size: M
- Basis: 实现脚本 2 个（改造 `scripts/verify-2363-settlement.sh` + 新增 `scripts/verify-3423.sh`）+ 回执合同 1 份 + 合同 4 行；无产品代码、无迁移、无 DB、无外部依赖；证据命令均为纯 bash + git + python3（单条 < 30 秒）。`plan.md` / `evidence.json` / `pre-ready` 与证据产物属交付物，不计入实现文件数（同 #3125/#3212 口径）
- Confidence: high

Model: DeepSeek V4.1 Flash 1017

