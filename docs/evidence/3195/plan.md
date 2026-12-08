## Accepted Plan (Rev 3)

Issue: #3195 — [Task] Stop tracking local prepare symlinks and ignore them
Checks-Index: v1
Tags: meta, tooling, doc

> **Rev 3 变更摘要（相对 Rev 2；只修正矩阵行键形态并新增一条不变量，实现范围 / 验收断言 / 证据产物全部不变）**
>
> | Δ | 来源 | 内容 | 理由 |
> |---|------|------|------|
> | **Δ7** | Investigation Packet（comment #5，`root_cause: fixture_mismatch`）| `## Verification Matrix` 的 7 个「变更点」单元格由 `**R1** …` 改为 `R1 …`（去掉 `**`）；矩阵其余文字、断言、Evidence Contract / G0 / Files / size 全部不变 | `scripts/matrix_parser.sh` 取第一列时**只剥反引号**（`trim()` 内仅 `gsub` 反引号），`scripts/render-report.sh:200` 取 row id 时同样只 `tr -d` 反引号（不剥 `**`）。加粗后 row id 变成 `**R1**`，与 `evidence.json` 的 `R1` 永不相等 → `row_status` 返回 `MISSING` → P2 报「row has no status cell」，**与实现无关、任何实现都不可能通过**。plain 形态与 Rev 1、以及本计划 Evidence Contract / G0 表的行 ID 一致 |
> | **Δ8** | Architect（与 Δ7 同根因，前移为不变量）| Decision Lock 新增 **D11**：矩阵「变更点」行键一律 plain `R<n>`（禁止 `**` 加粗），且 Evidence Contract / G0 的行 ID 必须与矩阵行键逐字相等 | 行键形态漂移已在 Δ1（行数 vs 条目）与 Δ7（加粗）两次触发返工；把「行键 = row id」写成不变量后，后续修订不再依赖事后发现 |
>
> Δ7/Δ8 不新增/不修改任何验收断言与产物：`/work` 只需把最新 Accepted Plan 刷新进 `docs/evidence/3195/plan.md` 快照 → 重跑 `render-report` 生成 Work Summary 的 `### Matrix n/n` → 重跑 gate（P13 仍依赖远端可送达）。

> **Rev 2 变更摘要（相对 Rev 1；只修补验收断言与前置检查，实现范围/决策不变）**
>
> | Δ | 来源 | 内容 | 理由 |
> |---|------|------|------|
> | **Δ1** | Investigation Packet（comment #3，`root_cause: fixture_mismatch`）| **D6 前置断言重写**：`grep -c … = 6`（行数语义）→「版本祖先 + 条目级覆盖」（`git ls-files`/`grep -qF` 逐项） | `grep -c` 统计**匹配行数**；prepare.sh 把多个脚本写在同一 `for` 列表里，已含全部 6 个脚本的版本只返回 **3**（更早版本返回 1）→ 期望值 `6` 在任何版本都不可达。Rev 1 因此把本单误判为 dependency_blocked |
> | **Δ2** | Architect（本轮新发现，同类缺陷）| **R7 断言收窄**：`DOC_RELATIVE_BOOTSTRAP_HITS=0` 的 grep 模式固定为「**引导命令**形态」（`bash|sh|source ./scripts/prepare.sh`），并新增 `DOC_PATTERN_SELFTEST=1` 自证 | 仓库现有 **4** 处 `prepare.sh` 文本命中，其中 `docs/README.md:113/167/172` 是**路径描述**（`scripts/opencode_gh.sh`、`scripts/prepare.sh` 维护 docs 根），`AGENTS.md:914` 是反例叙述——若按「全仓出现 `scripts/prepare.sh` 即判红」写，断言**永不可满足**（与 Δ1 同类） |
> | **Δ3** | Architect（本轮新发现，同类缺陷）| **R6 断言语义修正**：`MULTITODO_REF_HITS=0` 的 grep 排除 `scripts/verify-3195.sh` 自身，并新增 `MULTITODO_NEG_DETECT=1` 自证 | runner 必须写出待删路径名才能断言，若不排除自身，提交后 `git grep multitodo` 必然命中 runner → **永不可满足** |
> | **Δ4** | Architect（本轮新发现，同类缺陷）| **R4 计数范围收窄**：`READD_ALL_LISTED` 只统计 **29 条目标路径**在 `git add -A -n` 输出中的出现次数；显式 add 改为 `READD_EXPLICIT_FAILS=3`（3/3 都必须失败） | `git add -A -n` 的全量行数受 prepare 运行时产物（`tmp/`、host-local 文件）影响，用全量行数做断言会把「环境差异」误判为「ignore 失效」|
> | **Δ5** | Architect | Input Truth 全部读数**重新实测**并记录可复现命令（含全局仓 HEAD `39826ee`、`41af4e8` 祖先关系 `rc=0`、11/11 覆盖、14 个 tracked 软链、`.gitignore` 0 命中、6 条 `??`）| 让审查者在任意节点可复现本计划的输入 |
> | **Δ6** | Architect | 新增风险登记：`scripts/tests/test_worktree_post_create.sh:20` 以**相对路径** `scripts/worktree-create.sh` 作为被测对象 | 软链 untrack 后该测试同样依赖「本机跑过 prepare」；属既有形态，本单不新增依赖，但必须在风险中显式声明 |
>
> Δ1 的处置遵循 Investigation Packet 的意图（改度量对象，不改「硬前置不满足即 HOLD」的语义）；Δ2–Δ4 是同一根因（**断言度量对象错误**）在本计划其他行的复现，一并修正，避免下一轮再以 `fixture_mismatch` 打回。

> **Analyze 上下文（selector 是唯一权威）**
>
> 本轮 selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,needMore,size:S" --files ".gitignore,README.md,AGENTS.md,scripts/multitodo.py,scripts/verify-3195.sh,docs/evidence/3195/plan.md,docs/evidence/3195/R0-prepare-coverage.txt" --list`
> → 返回 `light-heavy`、`verification-matrix`、`plan-completeness`、`contract-check`、`external-api-check`；同时给出
> `WARN:CHECK_UNKNOWN_TAG status:accepted` / `needMore` / `size:S`（`status:*` / `size:*` 不是特征标签）与
> `WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`。
>
> - `WARN:CHECK_UNKNOWN_TAG`（3 条）与 `WARN:CHECK_CAP` 已登记于 `### Workload`（不静默忽略）。
> - 已读并应用：`light-heavy`（本轮 analyze **只**执行 `gh issue view/list`、`git show|ls-tree|ls-files|check-ignore|status|grep|log|merge-base`、`find`、临时 git 仓库 probe；**未**执行 `go build/test`、`npm build/test`、`make`、`pre-ready-check.sh`、**未**创建 worktree）、`verification-matrix`（下方四节 + 7 列合同 + 每行负例）、`plan-completeness`（正文 5 条决策锁定逐条落到 R1–R7）。
> - `contract-check`：内联最小步骤——本单不触碰数据流/表单/API/schema（改动仅为 `.gitignore`、两份文档、索引与一个证据 runner），Contract A/B/C/S 均无适用边界 → `SKIP:CHECK_NOT_APPLICABLE contract-check`。
> - `external-api-check`：内联最小步骤——`git diff` 不新增/不修改任何 handler 或外部调用（无 `.go` 改动），无响应体字段可校验 → `SKIP:CHECK_NOT_APPLICABLE external-api-check`。

## 现状核对（只读扫描，全部可在仓库内复现）

| # | 事实 | 复现命令 / 读数（Rev 2 实测） |
|---|---|---|
| 1 | HEAD 跟踪 **14** 个软链（模式 `120000`） | `git ls-tree -r HEAD \| awk '$1=="120000"'` → 14 行 |
| 2 | 其中 **12** 项是 `prepare.sh` 运行时软链；另 2 项按正文保留 | 1 的列表：`backend/uploads_prerelease`、`docs/topics/iam/iam.md` + 12 项 prepare 软链 |
| 3 | `.gitignore` 对这 29 条目标路径 **0 命中** | `grep -nE 'instructions\|task-profiles\|holdon\|work_deps\|find_issue\|opencode_gh' .gitignore` → 无输出 |
| 4 | 11 个脚本软链当前被 **host-local** `.git/info/exclude` 忽略（不随 clone 复制） | `git check-ignore -v scripts/holdon.sh` → `.git/info/exclude:10`；`scripts/need_more.sh` → `:19`；`start.sh` → `:16` |
| 5 | 6 个 `prompts/instructions.*.md` 软链**未跟踪且未忽略** → `git status` 的 `??` 噪声 | `git status --porcelain -uall` → 6 条 `?? prompts/instructions.{core,work,analyze,review,fixreview,probe}.md`（其余 15 条为历史 `docs/evidence/<N>/` 未跟踪目录） |
| 6 | `scripts/multitodo.py` 全仓零引用（唯一命中在 `tmp/` 草稿与其自身 usage） | `git grep -n multitodo -- ':!docs/evidence' ':!tmp'` → 0 |
| 7 | **committed** `prepare.sh` 已覆盖 D1 的 **11** 条 untrack 路径（条目级） | Rev 2 实测：逐项 `git -C ~/.config/opencode show HEAD:scripts/prepare.sh \| grep -qF <name>` → **11/11 OK** |
| 8 | 全局仓已含 `41af4e8`（`#398` 的 6 脚本修复），`grep -c` 形态在**同一版本**只返回 3 | `git -C ~/.config/opencode log --oneline -1` → `39826ee`；`git -C ~/.config/opencode merge-base --is-ancestor 41af4e8 HEAD` → `rc=0`；`grep -cE '…'` → `3`（**证明 Rev 1 D6 期望值 `6` 不可达**） |
| 9 | 非目录型 ignore 规则对**不存在路径**同样命中 → 新 clone 未跑 prepare 也不会产生 `??` | probe（`tmp/probe3195/r` 临时 git 仓库）：`.gitignore` 含 `scripts/find_issue.sh` 时 `git check-ignore -v scripts/find_issue.sh` → 命中，`rc=0` |
| 10 | 忽略生效后不可再入索引；`git add -A -n` 不列出被忽略路径 | 同上 probe：`git add -A -n` 仅列出 `.gitignore` 自身；`git add scripts/find_issue.sh` → `rc=1`（`The following paths are ignored`）|
| 11 | `prepare.sh` 在 clone 内只触碰**已跟踪**占位文件（`prompts/project.md`、`docs/en/blog.md` 均 tracked），不新增未跟踪文档 | `grep -nE 'touch\|mkdir' scripts/prepare.sh`；`git ls-files --error-unmatch prompts/project.md docs/en/blog.md` → tracked |
| 12 | 仓库存在 **4** 处 `prepare.sh` 文本命中，均非「引导命令」形态 | `grep -rn 'prepare\.sh' --include='*.md' . \| grep -vE '^\./(docs/evidence\|tmp)/'` → `AGENTS.md:914`、`docs/README.md:113/167/172`（Δ2 的依据）|
| 13 | 一个 tracked 脚本以**相对路径**消费 prepare 软链 | `git grep -n 'scripts/worktree-create\.sh' -- 'scripts/*.sh'` → `scripts/tests/test_worktree_post_create.sh:20`（Δ6）|
| 14 | 本单不触碰 `backend/**`、`frontend-*/**`，无迁移、无 API | 预期 `git diff --stat` 仅 `.gitignore` / `README.md` / `AGENTS.md` / 索引 / `scripts/verify-3195.sh` |

**结论**：正文 5 条决策锁定全部成立；Rev 1 的「18 条已写入 `.gitignore`」口径纠正仍然成立（实际 0 命中，11 条靠 host-local `.git/info/exclude`）。
根因不是「忘记把规则写进 `.gitignore`」，而是「把本机运行时状态当作仓库内容跟踪」——所以修复必须同时给出
(a) 索引清除、(b) 仓库级忽略（不依赖 host-local exclude）、(c) 新克隆引导、(d) 可复跑的漂移判据。
Rev 2 不改变这四项，只把**验收度量对象**修正为「条目/路径级」（Δ1–Δ4）。

## 变更设计（实现前锁定）

### D1 索引与忽略清单（唯一权威：本节的 29 + 1 条）

**untrack（`git rm --cached`，保留工作树软链）——11 项**

| # | 路径 | 保持方式 |
|---|---|---|
| 1 | `prompts/instructions.md` | `--cached`（工作树软链不动） |
| 2 | `prompts/task-profiles.md` | `--cached` |
| 3–11 | `scripts/cleanup-all-worktrees.sh`、`scripts/cleanup-worktrees.sh`、`scripts/escalation_causes.sh`、`scripts/escalation_router.sh`、`scripts/find_issue.sh`、`scripts/opencode_gh.sh`、`scripts/prepare.sh`、`scripts/worktree-create.sh`、`scripts/worktree-guard.sh` | `--cached` |

**彻底删除（`git rm`，不进 ignore、不由 prepare 重建）——1 项**

| 路径 | 理由 |
|---|---|
| `scripts/multitodo.py` | 全仓 + 全局 `commands/`/`prompts/`/`scripts/` 均无引用（仅其自身 usage）；committed `prepare.sh` 兜底清单不含它（现状核对 #6/#7）|

**`.gitignore` 新增统一段落 —— 29 条**（11 条上表 + 18 条 prepare 运行时软链），每行一条、全部为**非目录型**（无尾斜杠）：

```
# prepare.sh 生成的本地运行时软链（#3195）
# 这些路径是「每台机器跑 prepare.sh 后产生的本机状态」，目标指向本机 <家目录>/.config/opencode/**，
# 不得提交；新克隆第一步执行 bash ~/.config/opencode/scripts/prepare.sh 重建。
# 规则必须写成非目录型（#3024）：目录型规则既不匹配软链，也不匹配尚不存在的路径。
# 口径来源：commit 3aa928746（chore: stop tracking local prepare.sh symlinks）。
prompts/instructions.md
prompts/task-profiles.md
prompts/instructions.core.md
prompts/instructions.work.md
prompts/instructions.analyze.md
prompts/instructions.review.md
prompts/instructions.fixreview.md
prompts/instructions.probe.md
start.sh
scripts/opencode_gh.sh
scripts/prepare.sh
scripts/find_issue.sh
scripts/escalation_router.sh
scripts/escalation_causes.sh
scripts/worktree-create.sh
scripts/worktree-guard.sh
scripts/cleanup-worktrees.sh
scripts/cleanup-all-worktrees.sh
scripts/holdon.sh
scripts/work_deps.sh
scripts/node_id.sh
scripts/need_more.sh
scripts/dep_graph.sh
scripts/parent_children.sh
scripts/non_pipeline.sh
scripts/check_unlabeled.sh
scripts/check_agent_labels.sh
scripts/prune_agent_labels.sh
scripts/escalate_analysis.sh
```

**计数核对**：11（untrack 保留）+ 6（角色宪法）+ 1（`start.sh`）+ 11（prepare 兜底清单中当前未被跟踪的脚本）= 29。
`scripts/multitodo.py` **不**出现在此段（已删除）。

### D2 顺序约束（避免短暂「未跟踪且未忽略」窗口）

每条 untrack 必须与其 ignore 规则**同一提交**落地：先写 `.gitignore` → 再 `git rm --cached`（或同一 `git add -A` 之后的单次提交）。
提交后工作树不得出现任何 `??` / `M` 目标路径（由 R3 断言）。

### D3 前置失败即中止（防丢内容）

若 `git ls-tree HEAD <path>` 对 12 项中任一项报出**非 `120000`** 模式（即有人把软链换成了真实文件），
则 `git rm --cached` 会从仓库**拿走真实内容**——此时 runner 必须 `exit 1` 并打印 `PRECONDITION_NOT_SYMLINK:<path>`，
不得继续。当前仓库实测 14 项全为 `120000`（现状核对 #1）。

### D4 文档落点

| 文档 | 落点 | 内容 |
|---|---|---|
| `README.md` | `## 🚀 快速开始` → `### 环境要求` 之后新增 `### 环境初始化（新克隆第一步）` | 必须使用**全局绝对路径** `bash ~/.config/opencode/scripts/prepare.sh`；说明它重建 `scripts/*.sh`、`prompts/*.md`、`start.sh` 等本机软链；说明这些软链**不随仓库分发**、`git pull` 后若发现脚本缺失即为「未跑 prepare」；说明 `~/.config/opencode` 需已存在且含 `scripts/`、`prompts/` |
| `AGENTS.md` | 「严禁：提交平台专属 / 本机专属文件」块的「提交前自检」之后 | 新增一条：`prepare.sh` 生成的软链（`scripts/{find_issue,opencode_gh,prepare,worktree-*,cleanup-*,escalation_*,holdon,work_deps,node_id,need_more,dep_graph,parent_children,non_pipeline,check_unlabeled,check_agent_labels,prune_agent_labels,escalate_analysis}.sh`、`prompts/instructions*.md`、`prompts/task-profiles.md`、`start.sh`）属**本机运行时状态**，已在 `.gitignore` 中；**不得** `git add -f`，也不得用 `git add -A` 后再 `-f` 追回；新增 prepare 软链时须同步 `.gitignore` |

> `AGENTS.md` 与 `README.md` 均在 `## 核心文档` 列表内 → 见 `## Core Update`（`[Core Update Required]`）。

### D5 漂移判据（唯一不变量，写入 runner 与文档）

**不变量**：仓库内任何软链要么在 **tracked allowlist**（当前恰 2 项：`docs/topics/iam/iam.md`、`backend/uploads_prerelease`），
要么被 `.gitignore` 忽略。`DRIFT_UNIGNORED > 0` 即视为回归。

- 该判据机械覆盖「未来 prepare 新增软链忘记加 ignore」：新链一旦出现即为 `UNIGNORED` → R5 判红。
- **不**新增独立 CI 脚本、**不**改 `pre-ready-check.sh`（共享校验器变更需另单 + `run_affected_suites.sh` 合同行）——判据实现放在
  `scripts/verify-3195.sh r5`，并在 2 处文档中各写一句「新增 prepare 软链须同步 `.gitignore`」。

### D6 前置检查（Rev 2 重写；条目语义，非行数语义）

`/work` 开工前执行以下两条检查。**任一失败 → `bash ~/.config/opencode/scripts/escalation_router.sh 3195 <packet.md> --cause dependency_blocked --deps "external:HiJohns/opencode#398"`，`status:holdon`，不实现、不提交。**

```bash
# (a) 版本前置：全局仓必须已包含 #398 的 6 脚本修复（41af4e8）
git -C ~/.config/opencode merge-base --is-ancestor 41af4e8 HEAD   # 期望 rc=0

# (b) 覆盖前置：committed prepare.sh 必须**逐项**覆盖 D1 的 11 条 untrack 路径
missing=0
for path in prompts/instructions.md prompts/task-profiles.md \
            scripts/cleanup-all-worktrees.sh scripts/cleanup-worktrees.sh \
            scripts/escalation_causes.sh scripts/escalation_router.sh \
            scripts/find_issue.sh scripts/opencode_gh.sh scripts/prepare.sh \
            scripts/worktree-create.sh scripts/worktree-guard.sh; do
  git -C ~/.config/opencode show HEAD:scripts/prepare.sh | grep -qF "$(basename "$path")" || missing=$((missing+1))
done
echo "PREPARE_COVERAGE_MISSING=$missing"                            # 期望 0
```

**期望**：`rc=0` 且 `PREPARE_COVERAGE_MISSING=0`（Rev 2 实测：`rc=0`、`11/11`，现状核对 #7/#8）。

**负例（确认能判红）**：
- 把 `~/.config/opencode` 回退到 `2c6bfa1`（无 6 脚本）→ `merge-base --is-ancestor` 返回 `1`，且 `PREPARE_COVERAGE_MISSING>0` → 必须 HOLD；
- 删除本机任一软链（如 `scripts/worktree-create.sh`）→ 覆盖检查仍可能通过，但 R1 在全新 clone 内会判红（`CLONE_LINKS_OK<11`），即**能力真实性由 R1 机械覆盖**。

> **D6 的失败模式说明（为什么不再用 `grep -c`）**：`grep -c` 数的是**匹配行数**。prepare.sh 的兜底清单把
> `need_more.sh escalate_analysis.sh` 写在同一条 `for` 续行里，`find_issue.sh … worktree-guard.sh` 写在另一条、
> `cleanup-worktrees.sh cleanup-all-worktrees.sh` 写在第三条——因此在**已包含全部 6 个脚本**的版本上 `grep -c` 只能得到 **3**。
> Rev 1 把期望值写成 `6` → 断言与实现语义矛盾 → `/work` 必然 HOLD（本单 Rev 1 实际结果即 1 次误 HOLD）。
> Rev 2 一律使用「逐项 `grep -qF` / `git ls-files` / 路径计数」这类**条目语义**。

### D7 host-local 遗留不清理

本机 `.git/info/exclude` 的条目与 `frontend-pc/node_modules`、`docs/evidence/2883/claim-base.json` 等是本机状态，不清理、不提交。
本单验收**不得**依赖它：R1/R2/R4 全部在**新 clone**（`git clone . tmp/clone-3195`，不复制 `info/exclude`）中判定。

### D8 不动保留项

不改 `docs/topics/iam/iam.md`（同仓相对链，跨仓文档权威）、`backend/uploads_prerelease`（业务上传目录软链）；R3 的 allowlist 恰为这 2 项。

### D9 语义权威

`target_semantics`：本单后「仓库不跟踪 prepare 软链，由 prepare 在每台机器重建」是唯一口径；`3aa928746` 只完成了一部分，本单收口。

### D10 runner 规范（#3046）

`scripts/verify-3195.sh` 必须：`source scripts/verify-lib.sh`；每个子命令首行 `verify_lib_provenance 3195`、末行 `verify_lib_finish 3195`；
`r1`→`r7` 可单独执行；全部只读（除 `tmp/clone-3195` 与 R5 的瞬时负例夹具，夹具用 `trap` 清理）；
**不得**加入 `scripts/tests/verify-runners-allowlist.txt`（该清单只减不增）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 全新 clone + `prepare.sh` 重建全部 11 项软链 | `.gitignore`、`scripts/verify-3195.sh` | `bash scripts/verify-3195.sh r1` | fixture：`git clone --no-hardlinks . tmp/clone-3195`（HEAD=fix commit，无 `info/exclude`）→ 在 clone 内执行 `bash ~/.config/opencode/scripts/prepare.sh` | 本机 Linux | 11 项路径全部为软链且目标落在 `$HOME/.config/opencode/` 下；clone 对这 11 项无 `M`、无 `??`；`~/.config/opencode` 相对基线无新增变更 | `bash scripts/verify-3195.sh r1` → `docs/evidence/3195/R1-fresh-clone-prepare.txt` |
| R2 全新 clone（**未跑** prepare）状态干净，且相对路径脚本确实缺失 | `.gitignore`、`scripts/verify-3195.sh` | `bash scripts/verify-3195.sh r2` | fixture：`git clone --no-hardlinks . tmp/clone-3195`，**不**执行 prepare | 本机 Linux | `git status --porcelain` 为 0 行；`scripts/find_issue.sh` 不存在；11 项在索引中 0 条 | `bash scripts/verify-3195.sh r2` → `docs/evidence/3195/R2-fresh-clone-pristine.txt` |
| R3 修复后主工作树：目标路径零噪声、索引只剩 2 个软链 | `.gitignore`、`scripts/verify-3195.sh` | `bash scripts/verify-3195.sh r3` | 修复 commit 后的工作树（证据文件为未跟踪产物） | 本机 Linux | 29 条目标路径中 `M`=0、`??`=0；`git ls-tree -r HEAD` 的 `120000` 恰 2 条且等于 allowlist | `bash scripts/verify-3195.sh r3` → `docs/evidence/3195/R3-worktree-status.txt` |
| R4 忽略生效：`git add -A` / 显式 `git add` 都不能把软链重新入索引（**计数只针对 29 条目标路径**）| `.gitignore`、`scripts/verify-3195.sh` | `bash scripts/verify-3195.sh r4` | fixture：R2 的 clone（已 untrack 且已 prepare） | 本机 Linux | `git add -A -n` 输出中 **29 条目标路径出现 0 次**；3 个样例路径显式 `git add` **全部 rc≠0**；29 条路径 `git check-ignore` 全命中（含尚不存在的路径）| `bash scripts/verify-3195.sh r4` → `docs/evidence/3195/R4-readd-resistance.txt` |
| R5 漂移不变量 + 负例夹具 | `.gitignore`、`AGENTS.md`、`scripts/verify-3195.sh` | `bash scripts/verify-3195.sh r5` | 主工作树全量软链扫描（排除 `tmp/`、`.git/`）；负例：瞬时创建 `scripts/zz-drift-probe-3195.sh` 软链后重扫（`trap` 删除）| 本机 Linux | `DRIFT_TRACKED=2`（且等于 allowlist）、`DRIFT_UNIGNORED=0`；负例夹具使 `DRIFT_UNIGNORED` 变 1（证明判据有效）| `bash scripts/verify-3195.sh r5` → `docs/evidence/3195/R5-symlink-drift.txt` |
| R6 `scripts/multitodo.py` 彻底移除且无残留引用 / 不由 prepare 重建（**grep 排除 runner 自身**）| `scripts/multitodo.py`、`scripts/verify-3195.sh` | `bash scripts/verify-3195.sh r6` | 修复 commit 后 | 本机 Linux | `git ls-files scripts/multitodo.py` 空；`git grep` 在仓库（排除 `docs/evidence`、`tmp`、`scripts/verify-3195.sh`）**0 命中**；committed `prepare.sh` 0 命中；合成夹具能被检出 | `bash scripts/verify-3195.sh r6` → `docs/evidence/3195/R6-multitodo-removed.txt` |
| R7 文档引导与提交纪律（README + AGENTS 核心文档同步；**引导命令模式**判定）| `README.md`、`AGENTS.md`、`scripts/verify-3195.sh` | `bash scripts/verify-3195.sh r7` | 修复 commit 后 | 文档 | `README.md` 的「新克隆第一步」节同时含 `prepare.sh` 与全局绝对路径 `~/.config/opencode/scripts/prepare.sh`；`AGENTS.md` 含「本机运行时软链不得提交 + 新增链须同步 `.gitignore`」；`README.md`/`AGENTS.md`/`docs/**/*.md`（排除 `docs/evidence`）中形如 `bash|sh|source ./scripts/prepare.sh` 的**引导命令** 0 命中；模式自检能命中合成样例 | `bash scripts/verify-3195.sh r7` → `docs/evidence/3195/R7-docs.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `git clone --no-hardlinks . tmp/clone-3195`（含 fix commit；**不含** `.git/info/exclude`）+ `bash ~/.config/opencode/scripts/prepare.sh` | 新克隆初始化路径（真实 README 引导路径） | `docs/evidence/3195/R1-fresh-clone-prepare.txt` |
| R2 | 同上 clone，**不跑** prepare | 新克隆「未初始化」状态 | `docs/evidence/3195/R2-fresh-clone-pristine.txt` |
| R3 | 主工作树 @ fix commit（证据产物未跟踪） | `git ls-tree -r HEAD` / `git status --porcelain` | `docs/evidence/3195/R3-worktree-status.txt` |
| R4 | R2 clone + 在 clone 内 `prepare.sh` | `git add -A -n` / `git add <ignored>` / `git check-ignore` | `docs/evidence/3195/R4-readd-resistance.txt` |
| R5 | 主工作树全部软链 + 负例 `scripts/zz-drift-probe-3195.sh` | 漂移判据（D5） | `docs/evidence/3195/R5-symlink-drift.txt` |
| R6 | fix commit 的索引 + `~/.config/opencode` committed `prepare.sh` + 合成 grep 夹具 | `git ls-files` / `git grep` | `docs/evidence/3195/R6-multitodo-removed.txt` |
| R7 | 修后 `README.md` / `AGENTS.md` 快照 + 全仓 `*.md` 扫描集 + 合成引导行夹具 | 文档（无运行时入口） | `docs/evidence/3195/R7-docs.txt` |

### Assertions

- R1：`CLONE_LINKS_OK=11`、`CLONE_LINKS_BAD=0`、`CLONE_TARGET_MODIFIED=0`、`CLONE_TARGET_UNTRACKED=0`。
  负例：（a）任一目标路径在 clone 内不存在或指向非 `$HOME/.config/opencode/` → `CLONE_LINKS_BAD>0` 判红；
  （b）committed `prepare.sh` 未覆盖 D1 的 11 项 → `CLONE_LINKS_OK` 小于 11 判红；
  （c）`~/.config/opencode` 在运行前后出现新增/改动文件 → runner 内部 guard 判红。
- R2：`CLONE2_STATUS_LINES=0`、`CLONE2_MISSING_SCRIPT=1`、`CLONE2_INDEXED_PATHS=0`。
  负例：clone 内出现 `?? scripts/…` 或 `?? prompts/instructions.*.md` → 状态行大于 0 判红（说明 ignore 规则对不存在路径失效）。
- R3：`WT_MODIFIED_TARGETS=0`、`WT_UNTRACKED_TARGETS=0`、`WT_TRACKED_SYMLINKS=2`、`WT_ALLOWLIST_MATCH=1`。
  负例：`git ls-tree -r HEAD` 仍含 12 个 prepare 软链（untrack 未生效）或多出第三个 tracked 软链 → 判红。
- R4：`READD_ALL_LISTED=0`、`READD_EXPLICIT_FAILS=3`、`IGNORE_HITS=29`。
  负例：`git add -A -n` 输出中出现任一目标路径（ignore 缺行）→ 判红；任一显式 `git add` 返回 0（未被忽略）→ 判红。
- R5：`DRIFT_UNIGNORED=0`、`DRIFT_TRACKED=2`、`DRIFT_NEG_DETECT=1`。
  负例：负例夹具（`scripts/zz-drift-probe-3195.sh`）未被判为 unignored（判据失效）→ `DRIFT_NEG_DETECT` 为 0 判红。
- R6：`MULTITODO_TRACKED=0`、`MULTITODO_REF_HITS=0`、`MULTITODO_PREPARE_HITS=0`、`MULTITODO_NEG_DETECT=1`。
  负例：`git ls-files` 仍列出该路径，或仓库内（排除 runner 自身与 `docs/evidence`/`tmp`）仍有命中 → 判红；
  合成夹具未被检出 → 判红（证明 0 命中不是模式失效）。
- R7：`DOC_README_PREPARE_FIRST=1`、`DOC_README_GLOBAL_PATH=1`、`DOC_AGENTS_RUNTIME_LINK_RULE=1`、`DOC_RELATIVE_BOOTSTRAP_HITS=0`、`DOC_PATTERN_SELFTEST=1`。
  负例：`README.md` 只写仓库相对路径 `bash scripts/prepare.sh`（新 clone 里不存在）→ `DOC_README_GLOBAL_PATH` 为 0 判红；
  引导命令模式无法命中合成样例 `bash scripts/prepare.sh` → `DOC_PATTERN_SELFTEST` 为 0 判红。
  **口径说明（Δ2）**：`DOC_RELATIVE_BOOTSTRAP_HITS` 的正则固定为 `(^|[^[:alnum:]/])(bash|sh|source)[[:space:]]+(\./)?scripts/prepare\.sh`，
  扫描集为 `README.md`、`AGENTS.md` 与 `git ls-files '*.md'` 去掉 `docs/evidence/`；**路径描述式**提及（`docs/README.md:113/167/172`、`AGENTS.md:914`）不计入。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative：artifact 内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=` / `go test ./...`（P20）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3195.sh r1` | `docs/evidence/3195/R1-fresh-clone-prepare.txt` | exit 0 + `verify_lib_finish` 对账（同名 token 值相等）：`CLONE_LINKS_OK=11`、`CLONE_LINKS_BAD=0`、`CLONE_TARGET_MODIFIED=0`、`CLONE_TARGET_UNTRACKED=0` | 11 / 0 / 0 / 0 | 任一目标软链缺失或指向非 `$HOME/.config/opencode/`，或 clone 内出现 `M`/`??` → FAIL | dev |
| R2 | `bash scripts/verify-3195.sh r2` | `docs/evidence/3195/R2-fresh-clone-pristine.txt` | exit 0 + token 值相等：`CLONE2_STATUS_LINES=0`、`CLONE2_MISSING_SCRIPT=1`、`CLONE2_INDEXED_PATHS=0` | 0 / 1 / 0 | 未跑 prepare 的 clone 出现 `??` 噪声，或脚本仍在索引中 → FAIL | dev |
| R3 | `bash scripts/verify-3195.sh r3` | `docs/evidence/3195/R3-worktree-status.txt` | exit 0 + token 值相等：`WT_MODIFIED_TARGETS=0`、`WT_UNTRACKED_TARGETS=0`、`WT_TRACKED_SYMLINKS=2`、`WT_ALLOWLIST_MATCH=1` | 0 / 0 / 2 / 1 | HEAD 仍跟踪 12 个 prepare 软链，或 allowlist 之外多出 tracked 软链 → FAIL | dev |
| R4 | `bash scripts/verify-3195.sh r4` | `docs/evidence/3195/R4-readd-resistance.txt` | exit 0 + token 值相等：`READD_ALL_LISTED=0`、`READD_EXPLICIT_FAILS=3`、`IGNORE_HITS=29` | 0 / 3 / 29 | `git add -A` 输出中列出目标路径，或任一显式 `git add` 返回 0 → FAIL | dev |
| R5 | `bash scripts/verify-3195.sh r5` | `docs/evidence/3195/R5-symlink-drift.txt` | exit 0 + token 值相等：`DRIFT_UNIGNORED=0`、`DRIFT_TRACKED=2`、`DRIFT_NEG_DETECT=1` | 0 / 2 / 1 | 出现未跟踪且未忽略的软链，或负例夹具未被检出（判据失效）→ FAIL | dev |
| R6 | `bash scripts/verify-3195.sh r6` | `docs/evidence/3195/R6-multitodo-removed.txt` | exit 0 + token 值相等：`MULTITODO_TRACKED=0`、`MULTITODO_REF_HITS=0`、`MULTITODO_PREPARE_HITS=0`、`MULTITODO_NEG_DETECT=1` | 0 / 0 / 0 / 1 | 索引仍含 `scripts/multitodo.py`，仓库内仍有引用，或合成夹具未被检出 → FAIL | dev |
| R7 | `bash scripts/verify-3195.sh r7` | `docs/evidence/3195/R7-docs.txt` | exit 0 + token 值相等：`DOC_README_PREPARE_FIRST=1`、`DOC_README_GLOBAL_PATH=1`、`DOC_AGENTS_RUNTIME_LINK_RULE=1`、`DOC_RELATIVE_BOOTSTRAP_HITS=0`、`DOC_PATTERN_SELFTEST=1` | 1 / 1 / 1 / 0 / 1 | 新克隆引导只给仓库相对路径，AGENTS 未登记运行时软链规则，或引导命令模式无法命中合成样例 → FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 真实 `git clone` + 真实 `prepare.sh` 执行后的文件系统断言（无编译/无测试库） |
| R2 | static | 真实 clone 的 `git status` / 文件存在性 |
| R3 | static | `git ls-tree` / `git status` / `git ls-files` 索引断言 |
| R4 | static | `git add -n` / `git add` 退出码 / `git check-ignore`（计数限定 29 条目标路径） |
| R5 | static | 全量软链分类 + 负例夹具（red-green：判据命中） |
| R6 | static | `git ls-files` / `git grep`（排除 runner 自身）/ committed `prepare.sh` grep / 合成夹具 |
| R7 | static | 文档 grep（两处核心文档 + 引导命令模式 + 模式自检） |

### Gate（由 /work 执行，非合同行）

```
bash ~/.config/opencode/scripts/pre-ready-check.sh 3195 \
  --summary-file docs/evidence/3195/work-summary.md \
  --changed-files docs/evidence/3195/changed-files.txt \
  --affected-cmd "bash scripts/verify-3195.sh r5" \
  --full-gate-cmd "cd backend && go build ./..." \
  --evidence-file docs/evidence/3195/evidence.json \
  --report docs/evidence/3195/pre-ready-3195.json
```

- 本单无 `.go` / `.js` 改动；`--full-gate-cmd` 只做编译冒烟（`go build ./...`），不跑全量测试（#2651 口径，P20）。
- `--affected-cmd` 用漂移判据 R5（唯一与实现同质的机械检查）。
- 证据按 **r1→r7 顺序**采集后，`verify_lib_finish` 才可能全绿（兄弟行 artifact 未落盘时会判 `BAD_ARTIFACT`，属预期）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3195/R1-fresh-clone-prepare.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3195/R2-fresh-clone-pristine.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3195/R3-worktree-status.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3195/R4-readd-resistance.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3195/R5-symlink-drift.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3195/R6-multitodo-removed.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3195/R7-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth（唯一权威）**

| 输入 | 位置 | 本轮核对（Rev 2） |
|---|---|---|
| 已跟踪软链集合 | `git ls-tree -r HEAD`（模式 `120000`） | 14 项 = 12 prepare 软链 + 2 保留项（现状核对 #1/#2）|
| 每个软链的目标 | `git cat-file -p HEAD:<path>` | 12 项均指向 `$HOME/.config/opencode/**` 绝对路径（跨机器不同 `$HOME` 即 `M`）|
| prepare 会重建什么 | `git -C ~/.config/opencode show HEAD:scripts/prepare.sh` | 兜底循环 13 项 + 显式块（`opencode_gh`/`find_issue`/`prepare`）+ `prompts/instructions.md` + 6 个角色宪法 + `task-profiles` + `start.sh`；**11/11 覆盖 D1 的 untrack 路径**（现状核对 #7）|
| 全局仓版本 | `git -C ~/.config/opencode log --oneline -1` / `merge-base --is-ancestor 41af4e8 HEAD` | `39826ee`；`rc=0`（含 `#398` 修复，现状核对 #8）|
| ignore 语义 | `git check-ignore -v` | 非目录型规则对「不存在路径」与「软链」均命中（现状核对 #9）|
| ignore 后的再入索引 | `git add -A -n` / `git add <path>` | 前者不列出被忽略路径；后者 `rc=1`（现状核对 #10）|
| prepare 在 clone 内的写入面 | `grep -nE 'touch\|mkdir\|git ' scripts/prepare.sh` | 仅触碰 tracked 占位（`prompts/project.md`、`docs/en/blog.md`）与 `tmp/`（已忽略）；**不会**在 clone 内 commit/push（`tmp/` 已在 `.gitignore`）|
| 文档现状 | `grep -rn 'prepare\.sh' --include='*.md' .`（排除 `docs/evidence`、`tmp`）| 4 处，全部为路径描述/反例叙述，**无引导命令**（现状核对 #12，Δ2 依据）|
| 矩阵行键 → row id 的转换 | `scripts/matrix_parser.sh`（`trim()` 只剥反引号）+ `scripts/render-report.sh:200` | Rev 3 实测：Rev 2 计划文本上 `matrix_parser.sh --mode rows` 输出首列 `**R1**`；去掉 `**` 后输出 `R1`（Δ7 依据）|
| P2 的 row id 来源 | `scripts/pre-ready-check.sh:487-496`（`MATRIX_PARSER` 输出作为 row key）+ `:493` 起的 `p2_status_for_row` | P2 用**计划原文行键**在 Work Summary 中定位状态单元格；Summary 由 `render-report.sh` 用同一 row key 查 `evidence.json`，故两侧必须逐字相等（D11 依据）|

**差异核对**

- 正文「18 条已写入 `.gitignore`（未提交）」→ 实测不成立（0 命中 + host-local `.git/info/exclude`）。处置：D1 明确写入 29 条，**不删** `.git/info/exclude`（D7）。
- 正文「multitodo.py 仅其自身 usage 提到自己」→ 复核成立（`git grep` 排除 `docs/evidence`/`tmp` 后 0 命中）。
- Rev 1 D6「`grep -c` 必须 = 6」→ 实测同版本返回 3（现状核对 #8），已按 Δ1 重写为条目语义。
- Rev 1 R6/R7/R4 断言 → 实测存在自指/过宽/环境相关计数问题，已按 Δ3/Δ2/Δ4 收窄。

**损坏 / 异常输入拒绝规则**

- 12 项中任一项在 HEAD 为**非软链** → runner `exit 1` + `PRECONDITION_NOT_SYMLINK:<path>`（D3）；只有全部为 `120000` 才允许 `git rm --cached`。
- `~/.config/opencode/scripts/prepare.sh` 不可读 → R1 `exit 2`（基础设施错误，不得当通过）。
- `git clone` 失败（磁盘/权限）→ `exit 2`；clone 目录固定 `tmp/clone-3195`，`/tmp` 一律不用。

**工具盲区（写入计划，避免「静态通过」幻觉）**

- `verify-3195.sh` 只做 git/文件系统/文本断言，**不**校验「其他机器是否真的 pull 过」；跨节点行为由现状核对 #9 的 probe 与 README 引导共同承担。
- 漂移判据按**当前工作树**扫描：`tmp/` 与 `.git/` 排除；`node_modules` 内软链命中的是 `.gitignore` 的 `node_modules` 规则（不是 host-local exclude），因此不影响 `DRIFT_UNIGNORED=0` 判定的可移植性。
- 负例夹具会在 `scripts/` 下瞬时创建并删除 `zz-drift-probe-3195.sh`；runner 用 `trap` 清理，并在 R5 结束前断言该路径不存在。
- R7 的模式自检与 R6 的合成夹具都在 `tmp/` 内生成临时文件，不修改仓库文件。
- 已知形态（Δ6）：`scripts/tests/test_worktree_post_create.sh:20` 以相对路径消费 `scripts/worktree-create.sh`，该测试与实现无关地依赖「本机跑过 prepare」；本单不改变该依赖，也不负责重构它。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** ignore 清单 = 29 条（D1 段逐条列出），全部非目录型 | Architect（Issue 决策锁定 1/3） | `prepare.sh` 当前会创建的全部路径 = 兜底循环 13 + 显式 4 + 角色宪法 6 + `task-profiles` + `instructions.md`；与 29 条一一对应 | 已锁定：R4 `IGNORE_HITS` 机械核对 29；若后续 prepare 新增脚本 → 另立 Follow-up（本单不允许悄悄扩表） |
| **D2** 每条 untrack 与 ignore 同提交 | Architect | 现状核对 #4/#5：分开提交会产生 `??` 窗口，且 `git add -A` 会误带 | 已锁定：R3 断言提交后零噪声 |
| **D3** 非软链即中止 | Architect | `git rm --cached` 对真实文件会拿走内容（不可逆风险） | 已锁定：runner 前置断言，失败即 `exit 1` |
| **D4** 文档落点 README + AGENTS（均有 `## Core Update`） | Architect（Issue 决策锁定 4） | README 的「新克隆第一步」必须用全局绝对路径（仓库内 `scripts/prepare.sh` 在跑 prepare 前不存在） | 已锁定：R7 `DOC_README_GLOBAL_PATH` + `DOC_RELATIVE_BOOTSTRAP_HITS` |
| **D5** 漂移判据 = 「软链 ∈ allowlist(2) 或已忽略」，实现落在 `scripts/verify-3195.sh`，不改共享校验器 | Architect | 改 `pre-ready-check.sh` 属共享校验器变更（需另单 + `run_affected_suites.sh` 合同行），成本远高于收益 | 已锁定：R5 正例 + 负例夹具（判据红绿可证） |
| **D6** 前置检查用**条目语义**（版本祖先 + 11 项逐项覆盖），失败即 HOLD | Architect（Rev 2 按 Packet Δ1 重写） | `grep -c` 行数语义在当前 prepare.sh 形态下上限为 3（现状核对 #8）→ 行数断言永不可达 | 已锁定：D6 两条命令可复现；能力真实性由 R1 机械覆盖 |
| **D7** 不清理 `.git/info/exclude`，且验收不依赖它（全部在新 clone 判定） | Architect | 该文件 host-local、不入库；清理属本机卫生，与仓库正确性无关 | 已锁定：R1/R2/R4 用 `git clone`（不复制 `info/exclude`） |
| **D8** 不动 `docs/topics/iam/iam.md`、`backend/uploads_prerelease` | Architect（Issue 决策锁定 5） | 前者是同仓相对链（跨仓文档权威），后者是业务上传目录软链 | 已锁定：`## Out of Scope` 逐条排除；R3 的 allowlist 恰为这 2 项 |
| **D9** 语义权威 = `target_semantics`：本单后「仓库不跟踪 prepare 软链，由 prepare 在每台机器重建」是唯一口径 | Architect | Issue 目标 + 现状核对 #1–#5 | 已锁定：R1/R2 同时验「新 clone 干净」与「跑完 prepare 可用」 |
| **D10** 断言度量对象一律为**条目/路径**，禁止「行数」与「全仓文本出现」形态 | Architect（Rev 2 新增，来源于 D6 事故） | Rev 1 的 3 个不可满足断言（D6/R6/R7）全部源于度量对象错误 | 已锁定：D6 条目计数、R6 排除自指、R7 收窄为引导命令模式；每条均带自检负例 |
| **D11** 矩阵「变更点」行键一律 plain `R<n>`（禁止 `**` 加粗），且与 Evidence Contract / G0 的行 ID 逐字相等 | Architect（Rev 3 新增，来源 comment #5） | `matrix_parser.sh` + `render-report.sh:200` 只剥反引号、不剥 `**` → 加粗行键与 `evidence.json` 的 `R1` 永不相等，P2 必判 MISSING | 已锁定：本 Rev 3 的 7 行行键已为 plain；`## Verification Matrix` 首列即为 row id（可 `matrix_parser.sh --mode rows` 直接核对）|

> `WARN:CHECK_UNKNOWN_TAG status:accepted` / `needMore` / `size:S` 与 `WARN:CHECK_CAP` 已登记于 `### Workload`（不静默忽略）。

## Out of Scope

- `docs/topics/iam/iam.md`（跨仓相对软链，保留跟踪）——另议；
- `backend/uploads_prerelease`（业务上传目录软链）——正文明确「另议」；
- `prepare.sh` 自身行为（兜底清单补齐 6 脚本）——由 `external:HiJohns/opencode#398` 承担，本单**不改**全局脚本；
- 本机 `.git/info/exclude` 清理、`frontend-pc/node_modules` 等 host-local 条目——D7；
- 工作树中 15 个历史 `docs/evidence/<N>/` 未跟踪目录（`2664/2746/3122/3161/…`）——与软链无关，不纳入本单；
- `scripts/tests/test_worktree_post_create.sh` 的相对路径消费形态（Δ6，既有形态）——重构另立 Issue；
- `docs/blog.md` 与 `docs/en/blog.md` 条目数不一致（zh/en parity）——正文「延后」项，另立 Issue；
- 新增 CI / pre-commit 钩子拦截 tracked 软链——D5 选择「判据 + 文档」而非新钩子；
- 修改 `pre-ready-check.sh` / 其他共享校验器（需独立 Issue + affected suites 合同）；
- `render-report.sh` / `matrix_parser.sh` 的行键归一化（本单只在计划侧改用 plain 行键；工具侧修复已另立 `HiJohns/opencode#402`，本单不改全局脚本）；
- 其它仓库（beaconiam 等）的同类软链治理。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `README.md` | `## 🚀 快速开始` 直接从 `### 环境要求` 进入后端/前端启动流程，**全文无** `prepare.sh` 说明（`grep -n 'prepare' README.md` 0 命中） | 在 `### 环境要求` 之后新增 `### 环境初始化（新克隆第一步）`：给出命令 `bash ~/.config/opencode/scripts/prepare.sh`（**全局绝对路径**，明确说明仓库内 `scripts/prepare.sh` 在首次 prepare 前不存在）；列出它会重建的三类本机软链（`scripts/*.sh` 工作流脚本、`prompts/instructions*.md` + `prompts/task-profiles.md`、`start.sh`）；说明这些软链**不随仓库分发**、`git pull` 后若发现工作流脚本「消失」即为未跑 prepare；说明前置条件（`~/.config/opencode` 存在且含 `scripts/`、`prompts/`） | 本单把软链移出仓库后，「新克隆可用」完全依赖 prepare 第一步；缺此引导会让新节点在 `/work`、worktree 创建等环节直接失败 |
| `AGENTS.md` | 「严禁：提交平台专属 / 本机专属文件」块列出 `node_modules`、二进制、本机脚本/密钥、`.env.local`，**未提** prepare 运行时软链 | 在同一块的「提交前自检」之后增加一条：prepare 生成的软链（`scripts/{find_issue,opencode_gh,prepare,worktree-create,worktree-guard,cleanup-worktrees,cleanup-all-worktrees,escalation_router,escalation_causes,holdon,work_deps,node_id,need_more,dep_graph,parent_children,non_pipeline,check_unlabeled,check_agent_labels,prune_agent_labels,escalate_analysis}.sh`、`prompts/instructions{,.core,.work,.analyze,.review,.fixreview,.probe}.md`、`prompts/task-profiles.md`、`start.sh`）是本机运行时状态，已在 `.gitignore`；禁止 `git add -f`，禁止事后追回；prepare 新增软链时必须同步 `.gitignore`（并说明 `git ls-tree -r HEAD \| awk '$1=="120000"'` 应恰为 2 个软链） | 提交纪律是复发防线：本单根因就是「本机状态被当成仓库内容」（三次误带来源 `1942e924a`/`1dc703ddf`/`22dd91089`），不写进强制块则仍会复发 |

## Files（变更文件清单）

- `.gitignore`
- `README.md`
- `AGENTS.md`
- `scripts/multitodo.py`
- `scripts/verify-3195.sh`
- `docs/evidence/3195/plan.md`
- `docs/evidence/3195/work-summary.md`
- `docs/evidence/3195/changed-files.txt`
- `docs/evidence/3195/evidence.json`
- `docs/evidence/3195/pre-ready-3195.json`
- `docs/evidence/3195/R1-fresh-clone-prepare.txt`
- `docs/evidence/3195/R2-fresh-clone-pristine.txt`
- `docs/evidence/3195/R3-worktree-status.txt`
- `docs/evidence/3195/R4-readd-resistance.txt`
- `docs/evidence/3195/R5-symlink-drift.txt`
- `docs/evidence/3195/R6-multitodo-removed.txt`
- `docs/evidence/3195/R7-docs.txt`

> 索引操作（`git rm --cached` 11 项 + `git rm` 1 项）不产生文件内容变更；`scripts/multitodo.py` 为删除项，故保留在清单中。

### Workload

- Size: S
- Basis: 3 个仓库文件内容变更（`.gitignore`、`README.md`、`AGENTS.md`）+ 1 个新增证据 runner（`scripts/verify-3195.sh`，7 个子命令）+ 1 项删除（`scripts/multitodo.py`）+ 12 项索引操作；7 条证据行；无 migration、无 API、无业务代码、无前端构建。
- Confidence: high
- 未识别标签：`WARN:CHECK_UNKNOWN_TAG status:accepted`、`needMore`、`size:S`（`status:*` / `size:*` 不是特征标签）；已按 `meta + tooling` 手工补足检查项（light-heavy / verification-matrix / plan-completeness），`SKIP:CHECK_NOT_APPLICABLE contract-check`、`SKIP:CHECK_NOT_APPLICABLE external-api-check`；`WARN:CHECK_CAP` 的 dropped 列表（12 个模块）本轮不适用（本单无迁移/无 API/无前端/无 replay）。

## Dependencies

无同仓前置（跨仓硬前置见下节）。

### 跨仓前置（不计入机器依赖，`## Dependencies` 只接受同仓纯数字形式）

`external:HiJohns/opencode#398` —— **硬前置**：committed `prepare.sh` 的兜底清单补齐 6 个脚本
（`need_more.sh`、`escalate_analysis.sh`、`worktree-create.sh`、`worktree-guard.sh`、`cleanup-worktrees.sh`、`cleanup-all-worktrees.sh`）。
**Rev 2 状态：已满足** —— `41af4e8` 在 `~/.config/opencode` 的祖先链上（`rc=0`），committed `prepare.sh` 对 D1 的 11 项覆盖 11/11（现状核对 #7/#8）。
`/work` 开工前仍须执行 D6 的两条检查（条目语义）；不满足则
`root_cause: dependency_blocked` → `holdon.sh hold 3195 --deps "external:HiJohns/opencode#398"`，**不实现、不提交**。
外部依赖永不自动恢复，若再次失败由人工 `opencode_gh.sh unhold 3195` 放行。

> **Issue 正文依赖声明格式（Rev 1 时 Architect 已修正，语义不变）**
>
> 正文 `## 依赖` 原写法为 ``- `external:HiJohns/opencode#398`（…）``，`work_deps.sh --lint-decl` 判为
> `E_DEPENDENCY_PARSE: prose dependency line (issue body)`（`## 依赖` 只接受 `#N` / `#N, #M` / `**依赖**: #N` 等形式）。
> 现为「无同仓前置（外部硬前置见下节与 `## 关联`）」+ `### 跨仓前置` 小节，`work_deps.sh 3195` → `PROCEED`（Rev 2 复核）。

*Model: DeepSeek V4.1 Flash 1017*


