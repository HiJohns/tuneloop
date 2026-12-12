## Accepted Plan (Rev 2)

Issue: #3304 — [Phase 1A] 冻结 Release Data Change Management 设计并合入 develop
Checks-Index: v1

> **Rev 2 变更范围（相对 Rev 1：只改 R6 口径，不动其余六行）**
>
> - **触发**：`/work` 第 1 轮 `plan_gap` Investigation Packet（2026-12-11）——R6 期望 `R6_TOTAL_COMMITS=7`，实跑 `8`，`VALUE_MISMATCH:R6:R6_TOTAL_COMMITS expected=7 actual=8`。
> - **根因是口径而非差一**：`origin/develop..HEAD` 是一个**会增长**的区间。除「6 个原始提交 + 1 个 merge commit」外，它必然还包含 (a) `scripts/verify-3304.sh`（本计划 `### Files` 强制交付物，1 个 fix 提交）与 (b) 每轮证据重生成提交（`docs/evidence/3304/*`，本计划 `### Files` 同样要求入库）。因此**任何精确总数 token 都会随证据轮次漂移**（本轮 8，提交证据后 9，再重生成 10…）：精确总数会让「证据重生成」这一常规动作必然判红，属结构性缺陷。
> - **处置**：R6 改为**结构性断言**——冻结 tip 的 merge 边（`R6_FREEZE_MERGE_COUNT`）、6 个原始 SHA 的祖先计数（`R6_ORIGIN_ANCESTOR`）、提交数下界（`R6_COUNT_GTE_MIN`）。精确总数只作**信息行**（`# info:`）打印，不进 `## Evidence Contract`。
> - **不采纳 Packet 的选项 A/B**，理由见 **D10**（A 改数字必然复发；B 把上界收到 merge commit 仍依赖「merge 前无其他提交」，且需新增兜底断言）。
> - R1–R5 / R7 语义与 token 全部不变；已产生 merge commit 的 worktree 可**原地续做**（只需改 runner 的 `r6` 并重跑 R1–R7，使 7 份产物的 provenance 对齐新 fix commit）。

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo" --files "docs/ops/release-data-migration.md,docs/ops/releases/_template/data-migration.md,docs/ops/releases/_template/data-migrations.yaml,scripts/release-data-migration-check.sh,scripts/tests/test_release_data_migration_check.sh,docs/ops/release-checklist.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`：状态标签不在 `prompts/checks/index.tsv`，按 **D8** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：未选中的模块按「未选中即禁止打开」执行内联最小步骤并登记 —— `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md §Core Documents` 不含 `docs/ops/release-checklist.md` 与 `docs/ops/release-data-migration.md`，本单零核心文档语义变更）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：合并内容零 `backend/database/migrations/*.up.sql` 变更，R4 断言 `MIGRATION_FILES=0`）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：无数据/报表/执行链路变更）、`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：合并内容为文档 + 静态只读脚本，脚本错误路径由 R3 红绿用例覆盖）。
> - 轻/重边界：本轮**未**运行 `go build`/`go test`/`npm`/`make`/pre-ready，**未**创建 worktree；只做只读静态检查（`git merge-tree --write-tree` 冲突预判、`scripts/check-doc-fences.sh`、分支自带脚本在 `tmp/` 副本上的 `bash` 运行），见 Input Truth。

## 现状核对（只读）

| 对象 | 现状 | 证据 |
|---|---|---|
| 设计分支 tip | `6a0385cb8284cdb93155f0efbd194841cd256187`（`origin/feat/release-data-migration-check`），与 Issue 冻结 SHA 一致 | `git ls-remote origin \| grep release-data` |
| 分支提交数 | **6** 个；Issue 正文「3 个提交」为过时描述（三轮评审追加），以冻结 SHA 为准（D1） | `git log --oneline origin/develop..origin/feat/release-data-migration-check` |
| 分支变更面 | 7 个文件：5 新增 + `.gitignore` + `docs/ops/release-checklist.md` | `git diff --stat origin/develop...origin/feat/release-data-migration-check` |
| 与 develop 关系 | merge-base `63141e2d5`；Rev 2 复核时 `develop` 领先 **98**、分支领先 6（Rev 1 时为 41） | `git rev-list --left-right --count origin/develop...origin/feat/...` → `98 6` |
| 冲突预判 | **无冲突**（write-tree rc=0，无 `CONFLICT` 行） | `git merge-tree --write-tree --name-only origin/develop origin/feat/...` |
| develop 是否已含目标文件 | **否**：5 个文件在 develop 全部缺失 → 任务未达成，需执行 | `ls docs/ops/release-data-migration.md docs/ops/releases/_template/data-migration.md ...` → No such file |
| 分支测试套件 | `tmp/rdm-run` 副本上 17 项全绿、末行 `RESULT: PASS`（pyyaml 6.0.1） | `bash tmp/rdm-run/scripts/tests/test_release_data_migration_check.sh` |
| 静态门禁（等值 diff） | `--base origin/develop --head origin/feat/...` → `MIGRATION_FILES=0` / `DML_FILES=0` / `VERSION=1.0.130` / `RESULT: PASS` | `bash tmp/rdm-run/scripts/release-data-migration-check.sh --repo <repo> --base origin/develop --head origin/feat/...` |
| 文档围栏结构 | 3 个 md 全部 `EVEN=1`、`HEADINGS_INSIDE=0`、`RESULT=PASS` | `bash scripts/check-doc-fences.sh --file ...` |
| YAML 模板 | 可解析为 mapping（6 个顶层键：`release`/`release_id`/`schema_version`/`required_data_migrations`/`data_changes`/`disaster_recovery`） | `python3 -c "import yaml; yaml.safe_load(...)"` |
| `.gitignore` 反排除 | 5 行 `!docs/ops/releases...`；`git check-ignore` 确认模板与实际清单可入库 | `git check-ignore -v docs/ops/releases/_template/data-migrations.yaml` → not ignored |
| 提交署名 | 6 个提交 footer 均含 `Model: deepseek/deepseek-flash` | `git log --format=%B origin/develop..origin/feat/...` |
| 父 tracker | #3303「子单（按依赖排序）」含 `- [ ] #3304 ...` | `gh issue view 3303 --json body` |

### Rev 2 复核（2026-12-11，只读重跑，用于确认「除 R6 口径外无新增缺口」）

| 复核项 | 本轮结果 | 证据 |
|---|---|---|
| 冻结 tip 未变 | `6a0385cb8284cdb93155f0efbd194841cd256187`，分支提交数仍 6 | `git ls-remote origin \| grep release-data` / `git rev-list --count origin/develop..origin/feat/...` → `6` |
| develop 是否已含目标文件 | 仍**全部缺失**（说明任务未被他单顺手完成） | `git cat-file -e origin/develop:<path>` × 5 → absent |
| 冲突预判（develop 已前进 98） | **仍无冲突**（write-tree rc=0，`CONFLICT` 行数 0） | `git merge-tree --write-tree --name-only origin/develop origin/feat/...` |
| 分支测试套件 | `PASS:`=17、`FAIL:`=0、末行 `RESULT: PASS`（`tmp/` 只读副本） | `bash scripts/tests/test_release_data_migration_check.sh` |
| 静态门禁（三点 diff） | `VERSION=1.0.130`、`MIGRATION_FILES=0`、`SCHEMA_FILES=0`、`DML_FILES=0`、`RESULT: PASS` | `bash scripts/release-data-migration-check.sh --repo <repo> --base origin/develop --head origin/feat/...` |
| 模板章节 / `.gitignore` 反排除 | 模板含计划指定的 7 个 `##` 标题各 1 次（文件另有 `兼容矩阵` / `启动校验` 两节，本行只断言指定 7 条，**不**改为 9，见 D5）；`.gitignore` 新增 5 行 `!docs/ops/releases...` | `git show <tip>:<path> \| grep -c '^## <标题>'`、`git diff origin/develop...origin/feat/... -- .gitignore` |
| 门禁 diff 口径 | 脚本用**三点** diff（`git diff --name-only {base}...{head}`，脚本第 167 行），因此 develop 前进 98 提交不会把他人迁移纳入本单 diff → R4 稳定，不随 develop 漂移 | `grep -n 'diff' scripts/release-data-migration-check.sh` |

## 变更设计（实现前锁定）

### D1 冻结点 = SHA，不改写分支历史
- 合并对象固定为 `origin/feat/release-data-migration-check` @ `6a0385cb8...`；合并前重新解析并比对（R1）。
- 正文「3 个提交」为过时描述，实际 6 个（三轮评审追加），**不**压缩/改写、**不**因数字不符而重开分支。
- 解析出的 tip ≠ 冻结 SHA（他人 push / force-push）→ **不得合并**，按 `root_cause: plan_gap` 升级回 Architect 重新冻结；禁止把未评审内容带进 develop。

### D2 落地通道 = issue 分支 + PR（`/work` 不直写 develop）
- 分支安全规则禁止在 `develop` 上提交/合并（`work_branch_guard.sh`、P13 默认 `origin/issue-3304`），因此合并落点是 `issue-3304`：
  `origin/develop` → `git merge --no-ff origin/feat/release-data-migration-check`（保留全部 6 个提交 + 1 个 merge commit）→ push `issue-3304` → `/review` 合并 PR 到 `develop`。
- 「develop 包含目标文件」的最终确认在 `/review` 合并后执行（`git fetch origin && git ls-tree -r --name-only origin/develop -- <5 路径>`），写入 review 报告；`/work` 侧证明「集成树 = develop + 冻结分支内容、无冲突、历史完整」（R1/R2/R6）。
- 禁止 squash / rebase：R6 断言 6 个原始 SHA 全部是 HEAD 祖先、且存在以冻结 tip 为第二父的 merge 边（D10）。
- **续做口径（host-local）**：若 worktree 已按上述方式产生 merge commit（第 1 轮即如此），**原地续做**：只改 runner 的 `r6`，提交为新 fix commit，重跑 R1–R7 覆盖 7 份产物（provenance 因此对齐新 fix commit）。若 worktree 不存在（换机/被清理），新建 `wt-3304`（base `origin/develop`）按同一命令重做合并；R1–R7 只断言结构与内容，**不**依赖合并发生的历史路径或具体提交时间。

### D3 合并提交信息（仓库强制署名）
- 主题：`Merge branch 'feat/release-data-migration-check' into develop`
- 正文：冻结 SHA、`Phase 1A 设计冻结`、`6 提交保留（no squash）`、`Refs #3304`；footer **必须**含 `Model: <OPENCODE_MODEL>`。
- 本单只产生这一个 merge commit；被合并文件内容一律不改（要改 → 回 Architect）。

### D4 tracker #3303：只补链接，不提前勾选
- `/work` 把子单行补为 `- [ ] #3304 Phase 1A：冻结设计并合入 develop（冻结 6a0385cb8，集成分支 issue-3304）`，**保持 `[ ]`**。
- `[x]` 代表「已合入 develop」，只能在合并之后（`/review` 合并 / `/confirm` 关闭子单）勾选 → 列入 Out of Scope。
- R7 断言：子单行存在 + 冻结 SHA 已写入 + **不存在** `- [x] #3304`（提前勾选即本行失败）。R7 产物是 work 时点快照，合并后勾选属预期，不回改历史产物。

### D5 只读合并，不做「顺手修复」
- 合并内容按评审口径原样入库；发现设计/脚本问题回 Architect 或另立单，不在本单改文档语义、脚本行为或清单条目（Out of Scope）。

### D6 证据 runner 行接口（`scripts/verify-3304.sh`）
- 与 `scripts/verify-3316.sh` 同构：`set -uo pipefail`、`source scripts/verify-lib.sh`、每行 `verify_lib_provenance 3304` 起、`verify_lib_emit TOKEN=<整数>` 输出、`verify_lib_finish 3304` 收尾（自动按计划合同对账 + 输出 `RESULT:` 行）。
- `r1` 解析 `origin/feat/release-data-migration-check` 与 6 个 SHA；`r2` 逐文件 `git cat-file -e HEAD:<path>` + 章节/反排除计数；`r3` 运行 `bash scripts/tests/test_release_data_migration_check.sh` 计数 `^PASS:` / `^FAIL:` / 末行；`r4` 运行 `bash scripts/release-data-migration-check.sh --base origin/develop --head HEAD` 解析 `MIGRATION_FILES=` / `DML_FILES=` / `RESULT:`；`r5` 文档特征串 + `git grep` 运行时缺口计数；`r6`（Rev 2 口径）`git rev-list --merges --parents origin/develop..HEAD` 里**第二父 == 冻结 tip** 的 merge 边计数 + 6 SHA 祖先计数 + 提交数**下界**（`>= 8`）；`r7` `gh issue view 3303 --json body` 三态计数。
- `r6` 实现约束（Rev 2）：精确提交总数**只能**以信息行 `# info: R6_TOTAL_COMMITS=<n> (informational, not a contract token)` 输出，**禁止**再用 `verify_lib_emit` 输出 `R6_TOTAL_COMMITS`（D10）。
- 失败必须显式（`verify_lib_emit` 只接受整数；非整数或异常一律判该行 `RESULT: FAIL`，不得静默）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 冻结点与提交祖先：合并对象 = `6a0385cb8...`，6 个原始提交全部进入 HEAD | `scripts/verify-3304.sh` | `bash scripts/verify-3304.sh r1` | 合并后的 `issue-3304` worktree（已 fetch） | Linux shell + git | `R1_FREEZE_SHA_MATCH=1`、`R1_BRANCH_COMMITS=6`、`R1_ANCESTOR_COMMITS=6` | `bash scripts/verify-3304.sh r1 > docs/evidence/3304/R1-freeze.txt` |
| R2 合并内容完整：5 个新增文件 + 模板 7 章节 + 清单 §3.4/§4.0/§5 + `.gitignore` 5 行反排除 | `docs/ops/release-data-migration.md`、`docs/ops/releases/_template/data-migration.md`、`docs/ops/releases/_template/data-migrations.yaml`、`scripts/release-data-migration-check.sh`、`scripts/tests/test_release_data_migration_check.sh`、`docs/ops/release-checklist.md`、`.gitignore` | `bash scripts/verify-3304.sh r2` | 合并后 worktree | Linux shell + git | `R2_NEW_FILES=5`、`R2_TEMPLATE_SECTIONS=7`、`R2_CHECKLIST_S34=1`、`R2_CHECKLIST_S40=1`、`R2_CHECKLIST_S5=1`、`R2_GITIGNORE_NEGATIONS=5` | `bash scripts/verify-3304.sh r2 > docs/evidence/3304/R2-content.txt` |
| R3 分支自带测试套件全绿（红绿覆盖：schema-only / strict / DML 缺清单 / 缺合同 / legacy 标志 / Required Set） | `scripts/tests/test_release_data_migration_check.sh`、`scripts/release-data-migration-check.sh` | `bash scripts/verify-3304.sh r3` | 合并后 worktree | Linux shell + python3 + pyyaml | `R3_TEST_EXIT=0`、`R3_TEST_PASS_COUNT=17`、`R3_TEST_FAIL_COUNT=0` | `bash scripts/verify-3304.sh r3 > docs/evidence/3304/R3-test.txt` |
| R4 静态门禁在集成分支上的实跑：无迁移变更 → PASS，且不是 WARN 冒充 | `scripts/release-data-migration-check.sh` | `bash scripts/verify-3304.sh r4` | 合并后 worktree，`--base origin/develop --head HEAD` | Linux shell + git + python3 | `R4_GATE_EXIT=0`、`R4_MIGRATION_FILES=0`、`R4_DML_FILES=0`、`R4_RESULT_PASS=1` | `bash scripts/verify-3304.sh r4 > docs/evidence/3304/R4-gate.txt` |
| R5 设计文档明确 Phase 1A 不含运行时能力（未接 `make release`、生产未机器拒绝 `--warn-only`、无 DDL/`migrate-data` 入口） | `docs/ops/release-data-migration.md` | `bash scripts/verify-3304.sh r5` | 合并后 worktree | Linux shell + git | `R5_MAKERELEASE_UNWIRED=1`、`R5_WARNONLY_UNREJECTED=1`、`R5_PHASE_TABLE_NOTE=1`、`R5_NONGOALS=1`、`R5_RUNTIME_DDL_FILES=0`、`R5_MIGRATE_DATA_ENTRY=0` | `bash scripts/verify-3304.sh r5 > docs/evidence/3304/R5-boundary.txt` |
| R6 历史保留（no squash）：存在「第二父 = 冻结 tip」的 merge 边，6 原始提交全为 HEAD 祖先，提交数只给下界（精确总数只作 info 行） | `scripts/verify-3304.sh` | `bash scripts/verify-3304.sh r6` | 合并后 worktree | Linux shell + git | `R6_FREEZE_MERGE_COUNT=1`、`R6_ORIGIN_ANCESTOR=6`、`R6_COUNT_GTE_MIN=1` | `bash scripts/verify-3304.sh r6 > docs/evidence/3304/R6-history.txt` |
| R7 tracker #3303 子单链接已更新（含冻结 SHA），且未提前勾选完成 | `scripts/verify-3304.sh` | `bash scripts/verify-3304.sh r7` | tracker 更新后（work 时点） | Linux shell + gh | `R7_SUBTASK_LINE=1`、`R7_FREEZE_SHA_LINKED=1`、`R7_PREMATURE_CHECKED=0` | `bash scripts/verify-3304.sh r7 > docs/evidence/3304/R7-tracker.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | 合并后 `issue-3304` HEAD + `origin/feat/release-data-migration-check`；冻结 SHA 常量 `6a0385cb8284cdb93155f0efbd194841cd256187`，6 个提交 SHA 常量列表 | `bash scripts/verify-3304.sh r1`（解析远端分支 + `git merge-base --is-ancestor`） | `docs/evidence/3304/R1-freeze.txt` | 见 Assertions R1 | 分支 tip 被改写（比对常量 → `R1_FREEZE_SHA_MATCH=0`）；少合一个提交 → `R1_ANCESTOR_COMMITS=5` |
| R2 | 合并后 HEAD 树（7 个被合并文件 + 5 行 `.gitignore` 反排除） | `bash scripts/verify-3304.sh r2`（`git cat-file -e HEAD:<path>` + 章节/行计数） | `docs/evidence/3304/R2-content.txt` | 见 Assertions R2 | 任一新增文件缺失 → `R2_NEW_FILES=4`；模板删一节 → `R2_TEMPLATE_SECTIONS=6`；清单缺 §4.0 → `R2_CHECKLIST_S40=0`；`.gitignore` 反排除被删 → `R2_GITIGNORE_NEGATIONS=4` |
| R3 | 合并后 HEAD 的 `scripts/tests/test_release_data_migration_check.sh`（17 条 `ok` 断言、自建 `tmp/` 夹具仓库） | `bash scripts/verify-3304.sh r3`（运行测试脚本并解析 `PASS:`/`FAIL:`/`RESULT:`） | `docs/evidence/3304/R3-test.txt` | 见 Assertions R3 | 任一用例回退 → `R3_TEST_FAIL_COUNT>0`；漏装 pyyaml → `R3_TEST_EXIT=2`；断言被删 → `R3_TEST_PASS_COUNT<17` |
| R4 | 合并后 HEAD；`--base origin/develop`（`VERSION=1.0.130`） | `bash scripts/verify-3304.sh r4`（`scripts/release-data-migration-check.sh --base origin/develop --head HEAD`） | `docs/evidence/3304/R4-gate.txt` | 见 Assertions R4 | 合并误带入 DML 迁移 → `R4_DML_FILES>0` 且 `RESULT` 非 PASS（合同要求 manifest）；门禁输出 WARN 冒充 PASS → `R4_RESULT_PASS=0` |
| R5 | 合并后 HEAD 的 `docs/ops/release-data-migration.md`（§9.4 / §10 / §14）+ `git grep` 运行时缺口面 | `bash scripts/verify-3304.sh r5`（特征串固定匹配 + `git grep -l` 计数） | `docs/evidence/3304/R5-boundary.txt` | 见 Assertions R5 | 删掉「尚未接入 `/CI`」声明 → `R5_MAKERELEASE_UNWIRED=0`；文档声称已具备运行时能力而落 DDL/入口 → `R5_RUNTIME_DDL_FILES>0` 或 `R5_MIGRATE_DATA_ENTRY>0` |
| R6 | 合并后 HEAD vs `origin/develop`；冻结 SHA 常量；`origin/develop..HEAD` 允许包含 runner/证据提交（不参与断言） | `bash scripts/verify-3304.sh r6`（`git rev-list --merges --parents` 取第二父 == 冻结 tip 的边 + 6 SHA 祖先逐条判断 + 提交数下界） | `docs/evidence/3304/R6-history.txt` | 见 Assertions R6 | 用 squash 落地 → `R6_FREEZE_MERGE_COUNT<1` 且 `R6_ORIGIN_ANCESTOR<6`；用 rebase 改写 → `R6_ORIGIN_ANCESTOR<6`；合并了别的 tip（如 `cd1233e2`）→ `R6_FREEZE_MERGE_COUNT<1`；漏合一个原始提交 → `R6_ORIGIN_ANCESTOR<6` |
| R7 | `gh issue view 3303 --json body`（work 时点快照） | `bash scripts/verify-3304.sh r7`（body 三态计数） | `docs/evidence/3304/R7-tracker.txt` | 见 Assertions R7 | 子单行被删 → `R7_SUBTASK_LINE=0`；未写冻结 SHA → `R7_FREEZE_SHA_LINKED=0`；提前勾选 → `R7_PREMATURE_CHECKED=1` |

### Assertions

- **R1**：`R1_FREEZE_SHA_MATCH=1`、`R1_BRANCH_COMMITS=6`、`R1_ANCESTOR_COMMITS=6`；判定对象是远端分支实解析值与冻结常量、以及 6 个提交在 HEAD 的祖先关系（不是正文文字）。
- **R2**：`R2_NEW_FILES=5`、`R2_TEMPLATE_SECTIONS=7`、`R2_CHECKLIST_S34=1`、`R2_CHECKLIST_S40=1`、`R2_CHECKLIST_S5=1`、`R2_GITIGNORE_NEGATIONS=5`；章节断言限定在模板文件内的 `## ` 标题（`变更清单` / `数据版本与步进` / `数据迁移` / `重算` / `预演` / `回滚` / `验证`）。
- **R3**：`R3_TEST_EXIT=0`、`R3_TEST_PASS_COUNT=17`、`R3_TEST_FAIL_COUNT=0`；`PASS:` 计数把「绿」固定为 17 条，防止用例被悄悄删除后仍 PASS。
- **R4**：`R4_GATE_EXIT=0`、`R4_MIGRATION_FILES=0`、`R4_DML_FILES=0`、`R4_RESULT_PASS=1`；只认 `RESULT: PASS`，`WARN`/`FAIL` 都不算通过。
- **R5**：`R5_MAKERELEASE_UNWIRED=1`（`尚未接入 \`make release\`/CI`）、`R5_WARNONLY_UNREJECTED=1`（`生产 \`--warn-only\` 尚未机器拒绝`）、`R5_PHASE_TABLE_NOTE=1`（`Phase 1A 完成 ≠ 运行时能力完成`）、`R5_NONGOALS=1`（`Phase 1A 不实现 \`definitions/runs\` DDL / \`migrate-data\` / PITR`）；反证用 `R5_RUNTIME_DDL_FILES=0`（`git grep -l data_migration_runs -- '*.sql'`）与 `R5_MIGRATE_DATA_ENTRY=0`（`git grep -l -- '--migrate-data' backend/`）。
- **R6**（Rev 2 口径）：`R6_FREEZE_MERGE_COUNT=1`（`origin/develop..HEAD` 中第二父 == `6a0385cb8284cdb93155f0efbd194841cd256187` 的 merge 提交恰好 1 个 → squash 会得 0，合并错误 tip 也得 0）、`R6_ORIGIN_ANCESTOR=6`（6 个原始 SHA 全部是 HEAD 祖先 → squash/rebase 都是 0）、`R6_COUNT_GTE_MIN=1`（`[ $(git rev-list --count origin/develop..HEAD) -ge 8 ]`，8 = 6 原始 + 1 merge + 1 runner；**只设下界**，runner/证据/复活提交都不得让本行判红）。**禁止**再出现精确总数 token（D10）。
- **R7**：`R7_SUBTASK_LINE=1`、`R7_FREEZE_SHA_LINKED=1`、`R7_PREMATURE_CHECKED=0`。
- **provenance**：7 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；对账由 `scripts/verify-lib.sh` 的 `verify_lib_finish` 完成，token 唯一源是本计划 `## Evidence Contract`。
- **全局负例**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`BAD_ARTIFACT:`、`EMIT_INVALID:`。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3304/R1-freeze.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3304/R2-content.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3304/R3-test.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3304/R4-gate.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3304/R5-boundary.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3304/R6-history.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3304/R7-tracker.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3304.sh r1 > docs/evidence/3304/R1-freeze.txt` | `docs/evidence/3304/R1-freeze.txt` | exit 0；首行 provenance；远端分支 tip 与冻结常量比对、分支提交数、6 个原始 SHA 的祖先计数；末行 `RESULT: PASS` | `R1_FREEZE_SHA_MATCH=1`、`R1_BRANCH_COMMITS=6`、`R1_ANCESTOR_COMMITS=6` | 冻结 SHA 被 push/force-push 改写 → `R1_FREEZE_SHA_MATCH=0`；少合提交 → `R1_ANCESTOR_COMMITS=5` 且 `R1_BRANCH_COMMITS` 偏离 6 | dev |
| R2 | `bash scripts/verify-3304.sh r2 > docs/evidence/3304/R2-content.txt` | `docs/evidence/3304/R2-content.txt` | exit 0；首行 provenance；5 个新增文件在 HEAD 树、模板 7 章节、清单三节、`.gitignore` 反排除行数；末行 `RESULT: PASS` | `R2_NEW_FILES=5`、`R2_TEMPLATE_SECTIONS=7`、`R2_CHECKLIST_S34=1`、`R2_CHECKLIST_S40=1`、`R2_CHECKLIST_S5=1`、`R2_GITIGNORE_NEGATIONS=5` | 文件缺失 → `R2_NEW_FILES=4`；模板缺章节 → `R2_TEMPLATE_SECTIONS=6`；清单缺 §4.0 → `R2_CHECKLIST_S40=0`；反排除被删 → `R2_GITIGNORE_NEGATIONS=4` | dev |
| R3 | `bash scripts/verify-3304.sh r3 > docs/evidence/3304/R3-test.txt` | `docs/evidence/3304/R3-test.txt` | exit 0；首行 provenance；测试脚本退出码、`PASS:` 行数、`FAIL:` 行数；末行 `RESULT: PASS` | `R3_TEST_EXIT=0`、`R3_TEST_PASS_COUNT=17`、`R3_TEST_FAIL_COUNT=0` | 用例回退 → `R3_TEST_FAIL_COUNT>0`；pyyaml 缺失 → `R3_TEST_EXIT=2`；删用例 → `R3_TEST_PASS_COUNT<17` | dev |
| R4 | `bash scripts/verify-3304.sh r4 > docs/evidence/3304/R4-gate.txt` | `docs/evidence/3304/R4-gate.txt` | exit 0；首行 provenance；门禁退出码、`MIGRATION_FILES`、`DML_FILES`、`RESULT:` 三态；末行 `RESULT: PASS` | `R4_GATE_EXIT=0`、`R4_MIGRATION_FILES=0`、`R4_DML_FILES=0`、`R4_RESULT_PASS=1` | 合并带入 DML → `R4_DML_FILES>0`；门禁 WARN 冒充通过 → `R4_RESULT_PASS=0`；`origin/develop` 未 fetch → `R4_GATE_EXIT=2` | dev |
| R5 | `bash scripts/verify-3304.sh r5 > docs/evidence/3304/R5-boundary.txt` | `docs/evidence/3304/R5-boundary.txt` | exit 0；首行 provenance；4 条边界声明特征串计数 + 运行时缺口文件计数；末行 `RESULT: PASS` | `R5_MAKERELEASE_UNWIRED=1`、`R5_WARNONLY_UNREJECTED=1`、`R5_PHASE_TABLE_NOTE=1`、`R5_NONGOALS=1`、`R5_RUNTIME_DDL_FILES=0`、`R5_MIGRATE_DATA_ENTRY=0` | 删边界声明 → 对应 token 变 0；合并带入 `data_migration_runs` DDL → `R5_RUNTIME_DDL_FILES>0`；带入 `--migrate-data` 入口 → `R5_MIGRATE_DATA_ENTRY>0` | dev |
| R6 | `bash scripts/verify-3304.sh r6 > docs/evidence/3304/R6-history.txt` | `docs/evidence/3304/R6-history.txt` | exit 0；首行 provenance；第二父 == 冻结 tip 的 merge 边计数、6 个原始 SHA 祖先计数、提交数下界（`>= 8`）；精确总数**只以 `# info:` 行**出现；末行 `RESULT: PASS` | `R6_FREEZE_MERGE_COUNT=1`、`R6_ORIGIN_ANCESTOR=6`、`R6_COUNT_GTE_MIN=1` | squash 落地 → `R6_FREEZE_MERGE_COUNT<1` 且 `R6_ORIGIN_ANCESTOR<6`；rebase 改写 → `R6_ORIGIN_ANCESTOR<6`；合并错误 tip → `R6_FREEZE_MERGE_COUNT<1`；漏合一个提交 → `R6_ORIGIN_ANCESTOR<6`；runner 未入库 → `R6_COUNT_GTE_MIN<1` | dev |
| R7 | `bash scripts/verify-3304.sh r7 > docs/evidence/3304/R7-tracker.txt` | `docs/evidence/3304/R7-tracker.txt` | exit 0；首行 provenance；#3303 body 的子单行、冻结 SHA、`[x]` 三态计数；末行 `RESULT: PASS` | `R7_SUBTASK_LINE=1`、`R7_FREEZE_SHA_LINKED=1`、`R7_PREMATURE_CHECKED=0` | 子单行被删 → `R7_SUBTASK_LINE=0`；未写冻结 SHA → `R7_FREEZE_SHA_LINKED=0`；提前勾选 → `R7_PREMATURE_CHECKED=1` | dev |

## Input Truth & Tool Preflight

**Source of truth**

- 冻结对象：`origin/feat/release-data-migration-check` @ `6a0385cb8284cdb93155f0efbd194841cd256187`（远端实际 ref，不是 Issue 正文的「3 个提交」）。
- 内容真值：远端分支树（`git show <sha>:<path>`），不是工作树的局部副本。
- 目标分支：`origin/develop` @ 分析时 `015fabada`（合并前需重新 fetch；R4 以合并时的 `origin/develop` 为准）。
- 设计口径真值：`docs/ops/release-data-migration.md` §0–§15（Phase 1A/1B 边界在 §9.4 / §10 / §14）。

**差异核对（已执行，只读）**

| 核对项 | 结果 |
|---|---|
| Issue 正文提交数 vs 实际 | 正文 3 / 实际 6 → 以冻结 SHA 为准（D1），不改写正文结论 |
| Issue 正文验收 vs 设计文档 | 4 条验收全部可在合并后机械校验（R2/R3/R4/R5）；正文未要求运行时能力 |
| `docs/ops/release-checklist.md` 变更范围 | §3.4（新增门禁命令）、§4.0（新增强制清单）、§5 回滚行（补数据迁移口径）——与 Issue 一致 |
| 分支是否含迁移 SQL | 否（`git diff --stat` 无 `backend/database/migrations/**`）→ 门禁 `MIGRATION_FILES=0` 合理，不是漏检 |

**损坏输入拒绝规则**

- 冻结 SHA 不可解析 / 分支已删 → R1 非 0 退出，升级 `plan_gap`（不合并）。
- `git merge-tree` 出现 `CONFLICT` → 立即停止，升级 `plan_gap`；禁止手工解冲突或改被合并文件（D5）。
- `scripts/tests/test_release_data_migration_check.sh` 非 0 或末行非 `RESULT: PASS` → 不推送、不 ready，升级 `plan_gap`（分支内容缺陷不得带进 develop）。
- `pyyaml` 缺失（门禁/测试 exit 2）→ 基础设施错误：安装依赖后重试，**不得**跳过该行或改断言。

**工具预检（light 边界）**

- 本轮只用 `gh`、`git log/diff/show/ls-remote/merge-tree/cat-file/check-ignore`、`grep`、`sed`、`awk`、`python3`、`bash`。
- 唯一运行过的新增脚本是分支自带测试（在 `tmp/rdm-run` 副本上，17 项全绿），以及门禁脚本以 `--base origin/develop --head <分支>` 的等值 diff 验证（`RESULT: PASS`）。
- `/work` 的行级命令都是 shell/git/gh 轻命令，不经 `heavy-run.sh`；本单零 `backend/**`/`frontend-*/**` 代码改动，无 Go/npm 构建行。
- Rev 2 新增的 `r6` 判据已在真实历史上做**只读逻辑预检**（不新建提交）：对 `origin/develop` 中真实 merge 提交 `c4c50afd6`（parents `b7b9c40a3` + `64becb83f`），`git rev-list --merges --parents <range> \| awk -v tip=<p2> 'NF>=3 && $3==tip'` → `1`，而 `tip=6a0385cb8`（冻结 SHA，不在该范围）→ `0`，即「第二父 == 冻结 tip」的计数既能命中、也不会误命中。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 冻结点 = `6a0385cb8...`，不因正文「3 提交」重开分支 | Architect | 远端 ref 实际指向该 SHA；6 个提交是三轮评审的连续结果 | 若 Owner 要求只取前 3 个提交：回 Architect 重新冻结，本计划作废 |
| **D2** 合并通道 = `issue-3304` + PR（不直接写 `develop`） | Architect | 仓库分支安全规则禁止 `/work` 在 `develop` 提交/合并；P13 默认 `origin/issue-3304` | 若 Owner 决定亲自在 develop 上合并：本单转为 verify-only，需 Architect 重写矩阵与合同 |
| **D3** merge commit 保留 6 提交（`--no-ff`，no squash/rebase） | Architect | Issue「保留提交历史，不用 squash」原文 | 若要求 squash：违反 Issue 范围，回 Architect |
| **D4** tracker `[x]` 不提前勾选，合并后由 review/confirm 勾选 | Architect | `[x]` 语义 = 已合入 develop；work 时点尚未合并 | 若要求 work 时点勾选：R7 的 `R7_PREMATURE_CHECKED` 需改为 1，构成本单过度声明，不采纳 |
| **D5** 合并只读：不改被合并文件内容 | Architect | 「不修改设计口径」为 Issue 非目标 | 若合并后发现缺陷：另立 Issue，不在本单改 |
| **D6** 本单无全量 gate 行 | Architect | 零 `backend/**`/`frontend-*/**` 变更；P20 仅要求证据不含全量痕迹（本单产物无 `go test`/`FULL_SUITE_EXIT`） | 若审计要求父/批次全量 gate：父 #3303 是跟踪单，无承载 gate；需先建批次单 |
| **D7** `Parent: #3303` → 本单被视为子任务，P5 全量 gate 由父/批次承担 | Architect | 与 D6 同源；无 Go/JS 源码改动，行级证据为 shell/doc 结构断言 | 同 D6 |
| **D8** `WARN:CHECK_UNKNOWN_TAG status:todo` | Architect | 状态标签只标状态，不派生检查模块 | 已登记（本行），不静默忽略 |
| **D9** 合并后 develop 侧确认由 `/review` 执行 | Architect | `/work` 无法在合并前读取合并后的 `origin/develop`；合同行必须 work 时可执行（P12 要求全行 pass） | 若要求 work 侧证明 develop：需 Owner 先合并再重开本单验收，流程倒置，不采纳 |
| **D10** R6 只做**结构性**断言（冻结 tip 的 merge 边 + 6 SHA 祖先 + 提交数下界），**禁止**对 `origin/develop..HEAD` 断言精确提交总数 | Architect | 该区间必然包含 `scripts/verify-3304.sh`（本计划交付物）与每轮 `docs/evidence/3304/*` 证据提交；实测 8，提交证据后 9，再重生成 10 —— 精确值随证据轮次单调增长，固定数字必然复发判红（Packet 选项 A 7→8 已排除）。选项 B（上界收到 merge commit）仍隐含「merge 前无其他提交」前提，且漏 merge 时会被误判 PASS，需再加兜底断言，成本更高 | 若审计坚持精确总数：须先证明「证据产物永不单独提交」或「runner 不计入区间」，二者都与本计划 `### Files` 冲突，不采纳；请回到结构性断言（本轮已采用） |

## Out of Scope

- **不改被合并的任何文件内容**：设计文档、模板、门禁脚本、测试、`release-checklist.md`、`.gitignore` 原样入库（D5）。
- **不提前勾选 `#3303` 的 `[x]`**：勾选在 `/review` 合并 PR / `/confirm` 关闭子单时执行（D4）。
- **不接 `make release`/CI，不实现 Phase 1B 运行时**（DDL / `migrate-data` / Required Set 校验）：分别属 #3305 / #3308–#3312。
- **不补 main 历史基线清单（1.0.130 `site_type_enum_3256`）**：属 #3306。
- **不补静态门禁测试缺口**（checksum 冲突 / 循环依赖 / 生产 `--warn-only` 拒绝）：属 #3307。
- **不改 `docs/ops/release-data-migration.md` 的设计口径**：Issue 非目标第 3 条。
- **不跑全量 `go test ./...` / 前端构建**：零代码改动（D6/D7）。

## Files（变更文件清单）

- `.gitignore`
- `docs/ops/release-data-migration.md`
- `docs/ops/releases/_template/data-migration.md`
- `docs/ops/releases/_template/data-migrations.yaml`
- `docs/ops/release-checklist.md`
- `scripts/release-data-migration-check.sh`
- `scripts/tests/test_release_data_migration_check.sh`
- `scripts/verify-3304.sh`
- `docs/evidence/3304/plan.md`
- `docs/evidence/3304/evidence.json`
- `docs/evidence/3304/pre-ready-3304.json`
- `docs/evidence/3304/R1-freeze.txt`
- `docs/evidence/3304/R2-content.txt`
- `docs/evidence/3304/R3-test.txt`
- `docs/evidence/3304/R4-gate.txt`
- `docs/evidence/3304/R5-boundary.txt`
- `docs/evidence/3304/R6-history.txt`
- `docs/evidence/3304/R7-tracker.txt`

### Workload

- Size: L
- Basis: 7 个被合并文件（5 新增 + 2 修改）+ 1 个新增证据 runner（`scripts/verify-3304.sh`）+ 7 条证据行；零 Go/JS 源码、零迁移、零 API、零跨仓依赖；Rev 2 只把 R6 由「精确总数」改为「结构性断言 + 下界」（D10），不新增文件与行数；不确定性主要来自「合并通道」（D2）与「develop 侧确认在 review」（D9）
- Confidence: high

## Dependencies

无

*Model: deepseek/deepseek-flash*


