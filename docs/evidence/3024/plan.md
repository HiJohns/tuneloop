## Accepted Plan — #3024 repo-local worktree post-create hook（JS 依赖软链）（Rev 2）

**Tags**: meta, tooling
**依赖**: 无

> **Rev 2 说明（响应两轮审计的 `root_cause: plan_gap`，2026-12-04）**
>
> Rev 1 的前提「`git check-ignore -q frontend-pc/node_modules` 命中即视为可建链」**不成立**：
> 本仓 `.gitignore:78` 是**目录型**规则（`frontend-pc/node_modules/`），而新建 worktree 内该路径**尚不存在**；
> `git check-ignore` 对不存在路径按「文件」判定 ⇒ 目录型规则不匹配 ⇒ `WARN:DEPS_NOT_IGNORED` ⇒ **`frontend-pc` 永不建链**
> （本单目标只完成一半）。实测（`/tmp` 内一次性 probe，未触碰仓库文件）：
>
> ```
> # A) 本仓真实规则（node_modules/ + frontend-pc/node_modules/），路径不存在（= 新建 worktree）
> frontend-mobile/node_modules  rc=0     # 规则 frontend-mobile/.gitignore:10 是非目录型
> frontend-pc/node_modules      rc=1     # 目录型规则 → 判未忽略 → 钩子跳过
> # B) 把 .gitignore:51/:78 改为非目录型（node_modules / frontend-pc/node_modules）
> frontend-mobile/node_modules  rc=0
> frontend-pc/node_modules      rc=0
> # C) 按 B 的规则建链（ln -s）后：git status 只有 probe 自身的 .gitignore 改动，无 ?? node_modules
> ```
>
> 另实测：**目录型规则也不匹配软链**（`ln -s` 后 `?? node_modules` 会脏树），所以「只改钩子探测方式（补尾斜杠）」不够——
> 必须把 `.gitignore` 的对应规则改为**非目录型**。Rev 2 的增量：
>
> | 反馈 | 处置 | 位置 |
> |---|---|---|
> | M1 前提不成立（目录型 vs 不存在路径） | Input Truth / 开工复核改为「规则必须能匹配软链（非目录型）」为唯一判定 | §1、D6 |
> | M2 `### Files` 需含 `.gitignore` | `### Files` 增补 `.gitignore`；C0 把 `node_modules/`→`node_modules`、`frontend-pc/node_modules/`→`frontend-pc/node_modules` | §2 C0、§12 |
> | M3 R1 未覆盖真实 rules | R1 增 **CASE8**：把本仓真实 `.gitignore` 复制进 fixture → 断言两个链接 + 干净树（`CASE8_PC_LINK=1`） | R1、G0 |
> | M4 文档处置无效 + 「every node」表述 | 文档增「目录型 vs 非目录型」小节 + 正确处置，并把「任意节点」限定为真实可达范围（R2 两个新 token） | R2、G0 |
> | M5 落盘 deferral | 本单的 `.gitignore` 修复**直接消除**该限制（不再需要 Follow-up）；文档保留「第三方仓库若用目录型规则」的处置说明 | D7 |

> **Architect 裁定摘要**
>
> 1. **钩子契约已存在，缺的是仓库侧实现**：`worktree-create.sh` 在 `git worktree add` 之后调用
>    `$ROOT/scripts/worktree-post-create.sh`，注入 `OPENCODE_REPO_ROOT` + `OPENCODE_WORKTREE_DIR`，失败只打
>    `WARN:WORKTREE_POST_CREATE_FAILED`。**本单不改全局脚本。**
> 2. **钩子必须是仓库内普通文件**（`scripts/worktree-create.sh` 是全局脚本软链；钩子路径由 `$ROOT` 推导；
>    `prepare.sh` 兜底软链清单不含 `worktree-post-create.sh`）。
> 3. **唯一合法判据**：`git -C "$WT" check-ignore -q "$rel"` exit 0 **且** 该规则是**非目录型**（否则建链会脏树 / 根本不建链）。
> 4. **本单不改钩子代码**：Rev 1 已交付的钩子逻辑在「非目录型规则」下行为正确（§0 #11）；Rev 2 只修 `.gitignore` +
>    补验收案例 + 补文档契约。
> 5. **落盘 deferral（D7）**：`.gitignore` 修正后「PC 依赖不建链」这一限制消失，无需另立 Issue；文档仍需说明第三方仓库的同类处置。
> 6. **不碰核心文档**：`AGENTS.md` / `README.md` / `docs/spec/**` 均不改；说明文档落在非核心的 `docs/ops/`。

### 0. 现状判定（逐条实测）

| # | 事实 | 证据（可复现） |
|---|------|----------------|
| 1 | 钩子调用点存在，含 2 个注入变量与 fail-soft 语义 | `sed -n '173,185p' ~/.config/opencode/scripts/worktree-create.sh` |
| 2 | `scripts/worktree-create.sh` 是全局脚本软链 | `ls -la scripts/worktree-create.sh` → `-> ~/.config/opencode/scripts/worktree-create.sh` |
| 3 | 需要软链的依赖目录恰好 2 个 | `git ls-files | grep -E '(^|/)package\.json$'` → `frontend-mobile/`、`frontend-pc/`；根无 `package.json` |
| 4 | 本仓 ignore 规则现状：**一处目录型、一处非目录型** | `.gitignore:51` `node_modules/`、`.gitignore:78` `frontend-pc/node_modules/`（目录型）；`frontend-mobile/.gitignore:10` `node_modules`（非目录型） |
| 5 | 目录型规则 + 不存在路径 ⇒ 判未忽略 | probe（§Rev 2 说明 A）：`git check-ignore -q frontend-pc/node_modules` → **rc=1**；`frontend-mobile/node_modules` → rc=0 |
| 6 | 目录型规则 + 已建软链 ⇒ 脏树 | probe：`ln -s <target> frontend-pc/node_modules` 后 `git status --porcelain` → `?? frontend-pc/node_modules` |
| 7 | 改为非目录型后两处都命中且不脏树 | probe B/C：两条 `rc=0`；建链后 `git status` 无 `?? node_modules` |
| 8 | 仓库无任何已跟踪的 `node_modules` 文件 | `git ls-files | grep -cE '(^|/)node_modules/'` = **0** |
| 9 | 主树两个 `node_modules` 均为真实目录（改规则不影响其可见性） | `ls -d frontend-mobile/node_modules frontend-pc/node_modules` 均存在 |
| 10 | 钩子在「非目录型规则」下行为正确（真实链路已验证） | 审计轮 §Independent-A/B/C：`LINKED:DEPS:frontend-pc/node_modules` + `git status` 空（规则为本地 exclude 时）；本单只是把该能力**入库** |
| 11 | `scripts/tests/` 已有 `<mode>` 驱动 + `RESULT` 尾行约定 | `scripts/tests/test_reconcile_user_cache_2623.sh` + `docs/ops/user-cache-reconcile.md` |

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. **钩子契约** = `~/.config/opencode/scripts/worktree-create.sh:173-185`（全局脚本是权威，本单只消费）；
  2. **需要软链的目录** = `git ls-files` 的 `package.json` 所在目录 × `scripts/worktree-deps.txt` 条目；
  3. **「能否安全建链」的唯一判据** = `git -C "$WT" check-ignore -q "<rel>"` exit 0，**且**匹配规则必须是**非目录型**
     （目录型规则既不匹配不存在路径、也不匹配软链 → 见 §0 #5/#6）；
  4. **仓库 ignore 规则** = `.gitignore`（本单变更对象）+ `frontend-mobile/.gitignore`（已是非目录型，不改）；
  5. **基线** = `origin/develop` @ `574cdc641`。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL` 回 Architect，不自行扩围）：
  1. `grep -cE '(^|/)node_modules/$' .gitignore` = **2**（`node_modules/` 与 `frontend-pc/node_modules/` 仍在，未被他人先改）；
  2. `git ls-files | grep -cE '(^|/)node_modules/'` = **0**；
  3. `git ls-files | grep -c 'package\.json$'` = **2**，根级 `package.json` = 0；
  4. 钩子/清单/测试/文档四个文件已存在（Rev 1 已交付）；
  5. `grep -c 'POST_CREATE="\$ROOT/scripts/worktree-post-create.sh"' ~/.config/opencode/scripts/worktree-create.sh` = 1。
- **损坏输入拒绝规则**：
  1. `OPENCODE_REPO_ROOT` / `OPENCODE_WORKTREE_DIR` 缺失或非目录 → `WARN:POST_CREATE_ENV:<name>` 并 **exit 0**；
  2. 清单缺失 → `WARN:DEPS_LIST_MISSING` exit 0；非法条目 → `WARN:DEPS_BAD_ENTRY:<entry>`；
  3. `check-ignore` 不通过（规则仍是目录型或缺失）→ `WARN:DEPS_NOT_IGNORED` 且**不建链**（fail-closed，宁可少建链也不脏树）。
- **工具盲区**：
  1. `find` 会 `-prune` 掉 `node_modules` 内部（嵌套 `package.json` 不在覆盖面，有意为之）；
  2. 主树依赖目录若是断链（`-d` 假）→ `HINT:MAIN_TREE_DEPS_MISSING`（不追链）；
  3. 本机无 macOS/bash 3.2 → 可移植性只能**静态**断言（R2）；
  4. CASE6 的「worktree 内已有真实 node_modules」用 fixture 里 force-add 的 tracked `node_modules/keep.txt` 构造；
  5. CASE4 的 `ln` 失败用 `PATH` 前置 stub 模拟（只替换 `ln`）；
  6. `.gitignore` 改为非目录型后，**同名普通文件**也会被忽略（本仓不存在该情况：`git ls-files | grep -c node_modules` = 0）；
  7. 本单不修复第三方仓库的 ignore 规则（文档给处置，见 D7）。

### 2. 变更点（逐文件）

| # | 文件 | 变更 |
|---|------|------|
| **C0** | `.gitignore`（**Rev 2 新增**） | `node_modules/` → `node_modules`；`frontend-pc/node_modules/` → `frontend-pc/node_modules`。**只改这两行**，其余规则不动；`node_modules` 规则后追加一行注释说明「必须为非目录型，否则新建 worktree 内不存在该路径 / 软链不匹配」 |
| C1 | `scripts/worktree-post-create.sh`（Rev 1 已交付，Rev 2 不改行为） | 钩子实现：校验两个注入变量；读 `$OPENCODE_REPO_ROOT/scripts/worktree-deps.txt`；`find "<wt>" -name node_modules -prune -o -name package.json -print`；对每「包目录 × 依赖项」按「主树缺失 HINT → worktree 真实目录 SKIP → 有效软链静默 → `check-ignore` 不通过 WARN → `ln -s` 失败 WARN」处理；**任何分支 exit 0**；只用 bash 3.2 + POSIX `find` |
| C2 | `scripts/worktree-deps.txt`（Rev 1 已交付） | 依赖目录清单：注释 + `node_modules` 一行 |
| C3 | `scripts/tests/test_worktree_post_create.sh`（**Rev 2 扩展**） | 新增 **CASE8（本仓真实 `.gitignore` 规则）**：fixture 复制 `<repo>/.gitignore`（fix 后的非目录型版本）→ 新建 worktree → 断言两链 + 干净树；`R1_CASES=8`。`r2` 增 2 个文档 token + `GITIGNORE_NONDIR_OK`；`r3` 允许集合加 `.gitignore` |
| C4 | `docs/ops/worktree-deps.md`（**Rev 2 扩展**） | 新增「目录型 vs 非目录型 ignore 规则」小节（为什么目录型不匹配不存在路径/软链 + 处置步骤 + 本仓已改为非目录型），并把「works on every node」限定为「在 ignore 规则为**非目录型**的仓库上」（含第三方仓库处置） |
| C5 | `docs/evidence/3024/` | `R1-fixtures.txt`、`R2-static.txt`、`R3-scope-guard.txt`、`pre-ready-3024.json`、`evidence.json`、`plan.md`、`work-summary.md`、`changed-files.txt`（全部在**新** fix commit 之后重新生成） |

**钩子输出 token 全集（机器可判定，R1/R2 断言词表）**：

| token | 触发条件 | 语义 |
|---|---|---|
| `LINKED:DEPS:<rel>` | 成功建链（含断链重建） | 已把 `<wt>/<rel>` 指向 `<root>/<rel>` |
| `SKIP:DEPS_EXISTS:<rel>` | worktree 内已是真实目录 | 不覆盖、不动 |
| `HINT:MAIN_TREE_DEPS_MISSING:<rel>` | 主树无该目录 | 提示回主树 `npm ci`，不建链 |
| `WARN:DEPS_NOT_IGNORED:<rel>` | `check-ignore` 不通过 | 不建链（防脏树） |
| `WARN:DEPS_LINK_FAILED:<rel>` | `ln -s` 失败 | 建树流程继续 |
| `WARN:DEPS_LIST_MISSING` | 清单缺失 | 不建链 |
| `WARN:DEPS_BAD_ENTRY:<entry>` | 清单条目非法 | 跳过该条目 |
| `WARN:POST_CREATE_ENV:<name>` | 注入变量缺失/非目录 | 直接退出 0 |

### 3. 语义变更：保持 / 翻转

| # | 既有断言 / 行为 | 结论 | 依据 |
|---|---|---|---|
| S1 | 全局 `worktree-create.sh` 的钩子调用点与 fail-soft 语义 | **保持**（不改一行） | §0 #1 |
| S2 | 建树后 `git status --porcelain` 为空 | **保持** | R1 全案例 |
| S3 | `CREATED:<target>` 输出与退出码 | **保持** | CASE4 |
| S4 | 现有 `scripts/tests/*` 既有 runner | **保持** | R3 范围守卫 |
| S5 | 「worktree 里没有 `node_modules`、只能手工 `ln -s`」 | **翻转**（建树即软链） | 本单目标 |
| **S6** | `.gitignore:51` `node_modules/` / `.gitignore:78` `frontend-pc/node_modules/`（目录型） | **翻转 → 非目录型** | §0 #5/#6/#7；D6 |
| **S7** | Rev 1 隐含断言「`check-ignore -q <rel>` 命中即足够」 | **翻转**：命中**且规则非目录型**才足够；`frontend-pc` 在旧规则下永不建链 | §0 #5；D6 |
| **S8** | 文档「works on every node」（无前提） | **翻转**：限定为「ignore 规则为非目录型的仓库」 | D4 |
| **S9** | 审计 Bug 4「已知限制无 Issue 编号」 | **消除**：`.gitignore` 修正后限制不再存在（无需 Follow-up） | D7 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 fixture 链路 **8** 案例（1 单层根 / 2 深层根 / 3 含空格根 / 4 `ln` 失败 / 5 主树缺依赖 / 6 worktree 已有真实目录 / 7 未 gitignore / **8 本仓真实 ignore 规则**） | `scripts/worktree-post-create.sh`、`scripts/worktree-deps.txt`、`scripts/tests/test_worktree_post_create.sh`、`.gitignore` | `bash scripts/tests/test_worktree_post_create.sh r1` | fixture registry + 真实 `worktree-create.sh`（`--base develop --no-fetch --min-free-gb 0`） | Linux + git 2.43 + bash 5（heavy 节点） | `CASE1..CASE8_RESULT=PASS`、`R1_CASES=8`、`R1_FAIL=0`、`CASE1/2/3_LINK_COUNT=2`、`CASE1/2/3_STATUS_EMPTY=1`、`CASE1_RERUN_SILENT=1`、`CASE1_BROKEN_REPAIRED=1`、`CASE4_WARN_LINK_FAILED=1`、`CASE4_CREATED=1`、`CASE4_CREATE_RC=0`、`CASE5_HINT_MISSING=1`、`CASE5_LINK_COUNT=0`、`CASE6_SKIP_EXISTS=1`、`CASE6_LINK_COUNT=1`、`CASE6_PRESERVED=1`、`CASE7_WARN_NOT_IGNORED=1`、`CASE7_LINK_COUNT=0`、`CASE7_STATUS_EMPTY=1`、**`CASE8_REAL_RULES=1`、`CASE8_LINK_COUNT=2`、`CASE8_MOBILE_LINK=1`、`CASE8_PC_LINK=1`、`CASE8_STATUS_EMPTY=1`**、`R1_OK=1`、尾行 `RESULT: PASS` | R1 |
| R2 静态可移植性 + 接线 + 文档契约 + **仓库 ignore 规则形态** | `scripts/worktree-post-create.sh`、`scripts/worktree-deps.txt`、`docs/ops/worktree-deps.md`、`.gitignore`、`scripts/tests/test_worktree_post_create.sh` | `bash scripts/tests/test_worktree_post_create.sh r2` | 修后 HEAD（只读静态断言 + 缺 env 行为） | 仓库 | `HOOK_IS_REGULAR_FILE=1`、`HOOK_IS_NOT_SYMLINK=1`、`HOOK_EXECUTABLE=1`、`HOOK_BASH4_TOKENS=0`、`HOOK_ABS_PATH_TOKENS=0`、`DEPS_LIST_ENTRIES=1`、`DEPS_LIST_HAS_NODE_MODULES=1`、`WIRING_POST_CREATE_PATH=1`、`WIRING_ENV_REPO_ROOT=1`、`WIRING_ENV_WORKTREE_DIR=1`、`NO_ENV_SAFE=1`、`MISSING_LIST_WARN=1`、`DEPS_BAD_ENTRY_WARN=1`、**`GITIGNORE_NONDIR_OK=1`**、`DOC_HAS_ENV_CONTRACT=1`、`DOC_HAS_TOKEN_LIST=1`、`DOC_HAS_NO_INSTALL_RULE=1`、`DOC_HAS_MANUAL_RERUN=1`、**`DOC_HAS_IGNORE_RULE_TYPES=1`、`DOC_HAS_NODE_SCOPE_LIMIT=1`**、`R2_OK=1`、尾行 `RESULT: PASS` | R2 |
| R3 范围守卫（diff 仅限 5 个实现/配置/文档文件 + 本单证据；无产品代码；无 `node_modules` 入库；真实工作树无残留） | `scripts/tests/test_worktree_post_create.sh` | `bash scripts/tests/test_worktree_post_create.sh r3` | `git diff --name-only origin/develop...HEAD` | 仓库 | `SCOPE_VIOLATIONS=0`、`SCOPE_PRODUCT_CODE=0`、`SCOPE_TRACKED_NODE_MODULES=0`、`SCOPE_REAL_TREE_CLEAN=1`、`R3_OK=1`、尾行 `RESULT: PASS` | R3 |
| R4 pre-ready 门禁 | `docs/evidence/3024/pre-ready-3024.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3024 --summary-file docs/evidence/3024/work-summary.md --changed-files docs/evidence/3024/changed-files.txt --evidence-file docs/evidence/3024/evidence.json --report docs/evidence/3024/pre-ready-3024.json --affected-cmd "bash scripts/tests/test_worktree_post_create.sh r1"` | 修后 HEAD 干净树 + 已 push `origin/issue-3024` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P4/P6/P12/P13/P14/P17 PASS、P5 走批次看板 #2450 | R4 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/test_worktree_post_create.sh r1 > docs/evidence/3024/R1-fixtures.txt` | `docs/evidence/3024/R1-fixtures.txt` | exit 0；首行 provenance；含 `CASE1..CASE8_RESULT=PASS`、`R1_CASES=8`、`R1_FAIL=0`、`CASE1/2/3_LINK_COUNT=2`、`CASE1/2/3_STATUS_EMPTY=1`、`CASE1_RERUN_SILENT=1`、`CASE1_BROKEN_REPAIRED=1`、`CASE4_WARN_LINK_FAILED=1`、`CASE4_CREATED=1`、`CASE4_CREATE_RC=0`、`CASE5_HINT_MISSING=1`、`CASE5_LINK_COUNT=0`、`CASE6_SKIP_EXISTS=1`、`CASE6_LINK_COUNT=1`、`CASE6_PRESERVED=1`、`CASE7_WARN_NOT_IGNORED=1`、`CASE7_LINK_COUNT=0`、`CASE7_STATUS_EMPTY=1`、`CASE8_REAL_RULES=1`、`CASE8_LINK_COUNT=2`、`CASE8_MOBILE_LINK=1`、`CASE8_PC_LINK=1`、`CASE8_STATUS_EMPTY=1`、`R1_OK=1`；末行 `RESULT: PASS` | 35 个 token 全为期望值 | (a) 把 `.gitignore` 两行改回目录型 → CASE8 出现 `WARN:DEPS_NOT_IGNORED:frontend-pc/node_modules`、`CASE8_PC_LINK=0`、`CASE8_LINK_COUNT=1` → 行红；(b) 去掉 `check-ignore` 闸 → CASE7 无 WARN 且 `CASE7_STATUS_EMPTY=0` → 行红；(c) 去掉软链静默/断链重建 → `CASE1_RERUN_SILENT=0` / `CASE1_BROKEN_REPAIRED=0` → 行红；(d) `ln` 失败当致命 → `CASE4_CREATE_RC≠0` → 行红 | dev |
| R2 | `bash scripts/tests/test_worktree_post_create.sh r2 > docs/evidence/3024/R2-static.txt` | `docs/evidence/3024/R2-static.txt` | exit 0；首行 provenance；含 `HOOK_IS_REGULAR_FILE=1`、`HOOK_IS_NOT_SYMLINK=1`、`HOOK_EXECUTABLE=1`、`HOOK_BASH4_TOKENS=0`、`HOOK_ABS_PATH_TOKENS=0`、`DEPS_LIST_ENTRIES=1`、`DEPS_LIST_HAS_NODE_MODULES=1`、`WIRING_POST_CREATE_PATH=1`、`WIRING_ENV_REPO_ROOT=1`、`WIRING_ENV_WORKTREE_DIR=1`、`NO_ENV_SAFE=1`、`MISSING_LIST_WARN=1`、`DEPS_BAD_ENTRY_WARN=1`、`GITIGNORE_NONDIR_OK=1`、`DOC_HAS_ENV_CONTRACT=1`、`DOC_HAS_TOKEN_LIST=1`、`DOC_HAS_NO_INSTALL_RULE=1`、`DOC_HAS_MANUAL_RERUN=1`、`DOC_HAS_IGNORE_RULE_TYPES=1`、`DOC_HAS_NODE_SCOPE_LIMIT=1`、`R2_OK=1`；末行 `RESULT: PASS` | 21 个 token 全为期望值 | (a) `.gitignore` 仍留任一 `node_modules/` 目录型行 → `GITIGNORE_NONDIR_OK=0` → 行红；(b) 钩子里写死 `~`/`$HOME`/`/tmp` → `HOOK_ABS_PATH_TOKENS>0` → 行红；(c) 用 `mapfile`/`declare -A`/`readlink -f`/`-maxdepth` → `HOOK_BASH4_TOKENS>0` → 行红；(d) 钩子被替换成软链 → `HOOK_IS_NOT_SYMLINK=0` → 行红；(e) 删掉文档「目录型 vs 非目录型」小节 → `DOC_HAS_IGNORE_RULE_TYPES=0` → 行红；(f) 恢复「works on every node」无限定表述 → `DOC_HAS_NODE_SCOPE_LIMIT=0` → 行红 | dev |
| R3 | `bash scripts/tests/test_worktree_post_create.sh r3 > docs/evidence/3024/R3-scope-guard.txt` | `docs/evidence/3024/R3-scope-guard.txt` | exit 0；首行 provenance；含 `SCOPE_VIOLATIONS=0`、`SCOPE_PRODUCT_CODE=0`、`SCOPE_TRACKED_NODE_MODULES=0`、`SCOPE_REAL_TREE_CLEAN=1`、`R3_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | (a) diff 出现 `backend/**`、`frontend-pc/**`、`frontend-mobile/**` → `SCOPE_PRODUCT_CODE>0` → 行红；(b) `git add -f` 任何 `node_modules/**` → `SCOPE_TRACKED_NODE_MODULES>0` → 行红；(c) 改动 `scripts/worktree-create.sh`/`prepare.sh`/其它 runner → `SCOPE_VIOLATIONS>0` → 行红 | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3024 --summary-file docs/evidence/3024/work-summary.md --changed-files docs/evidence/3024/changed-files.txt --evidence-file docs/evidence/3024/evidence.json --report docs/evidence/3024/pre-ready-3024.json --affected-cmd "bash scripts/tests/test_worktree_post_create.sh r1"` | `docs/evidence/3024/pre-ready-3024.json` | `jq` 断言 `.summary.result=="PASS"`、`.summary.fail==0`、P4/P6/P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺合同行 / P13 未 push / P14 provenance 失配 / P6 改动超出 `### Files`）→ 行红 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 8 个独立 fixture git repo（`develop` 分支、`frontend-mobile/package.json` + `frontend-pc/package.json`；主树 `node_modules` 有无、worktree 内 tracked `node_modules/keep.txt`、ignore 规则按案例设定；**CASE8 复制本仓真实 `.gitignore`**）+ fixture registry | 真实 `scripts/worktree-create.sh`（`--no-fetch --min-free-gb 0 --registry <fixture>`）触发仓库内钩子 | `docs/evidence/3024/R1-fixtures.txt` |
| R2 | 修后 HEAD 的 5 个文件（`.gitignore`/钩子/清单/runner/文档）+ 全局 `worktree-create.sh` 接线行 | `bash scripts/tests/test_worktree_post_create.sh r2` | `docs/evidence/3024/R2-static.txt` |
| R3 | `git diff --name-only origin/develop...HEAD`；`git ls-files` 的 `node_modules` 计数；真实工作树 `git status --porcelain` | `bash scripts/tests/test_worktree_post_create.sh r3` | `docs/evidence/3024/R3-scope-guard.txt` |
| R4 | 修后 HEAD（干净树、已 push、evidence.json 生成） | `pre-ready-check.sh 3024` | `docs/evidence/3024/pre-ready-3024.json` |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 逐字一致（P14）；**必须在新 fix commit 之后重新生成**。
- **CASE8（Rev 2 新增，本单核心回归）**：fixture 的 `.gitignore` = 从 `<repo>/.gitignore` 复制（fix 后版本）→ 新建 worktree（两个 `node_modules` 路径均不存在）→ `CASE8_WARN_NOT_IGNORED` 不得出现、`CASE8_LINK_COUNT=2`、`CASE8_MOBILE_LINK=1`、`CASE8_PC_LINK=1`、两条链 `-L` 且 `-d` 为真、`CASE8_STATUS_EMPTY=1`。
- **R2/`GITIGNORE_NONDIR_OK`**：`.gitignore` 中去掉注释后，`grep -cE '(^|/)node_modules/$'` = **0**，且 `grep -cE '^node_modules$'` ≥ 1、`grep -cE '^frontend-pc/node_modules$'` = 1。
- **R2 文档契约**：`docs/ops/worktree-deps.md` 含「目录型 vs 非目录型」小节（`DOC_HAS_IGNORE_RULE_TYPES=1`）与限定语（`DOC_HAS_NODE_SCOPE_LIMIT=1`，如「规则须为非目录型」），并保留 Rev 1 的 4 条契约。
- **R3**：`SCOPE_VIOLATIONS=0`（diff 集合 ⊆ `{.gitignore, scripts/worktree-post-create.sh, scripts/worktree-deps.txt, scripts/tests/test_worktree_post_create.sh, docs/ops/worktree-deps.md, docs/evidence/3024/*}`）。
- **semantic rubric（文档，评审角色 = Auditor）**：通过 = 读者仅读文档即可判断「为什么 PC 依赖曾经不建链」「如何判断规则是目录型」「如何改」「限制的真实范围」；不通过 = 只写「加一条 ignore 规则」而无目录型/非目录型区分。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 go 测试行 → 判红（本单不跑全量套件）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3024/R1-fixtures.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3024/R2-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3024/R3-scope-guard.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3024/pre-ready-3024.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3024/evidence.json`：`schema_version=1`、`issue=3024`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致。
- 自由产物：`docs/evidence/3024/plan.md`、`docs/evidence/3024/work-summary.md`、`docs/evidence/3024/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | integration | 真实 `worktree-create.sh` + fixture registry，8 案例 |
| R2 | static | 只读静态断言 + 缺 env 行为 |
| R3 | scope-guard | diff/跟踪文件/真实工作树 |
| R4 | gate | `pre-ready-check.sh` JSON |

### Workload

- Size: S
- Basis: Rev 2 增量 = 1 行级配置（`.gitignore` 两行）+ 1 个测试案例 + 2 个文档小节 + 3 份产物重生成；实现文件总计 5 个（Rev 1 的 4 个 + `.gitignore`）、4 条证据行
- Confidence: high（目录型/非目录型差异已用 `/tmp` probe 实证；CASE8 把真实规则纳入验收）

### Decision Lock

| # | 决策 | 责任人 | 锁定条件 / 未锁定处理 |
|---|------|--------|------------------------|
| D1 | 全局 `worktree-create.sh` 的接线与 fail-soft 语义不改 | Architect | 已锁定 |
| D2 | 钩子必须是仓库内普通可执行文件（非软链） | Architect | 已锁定 |
| D3 | CASE6 用 force-add 的 tracked `node_modules/keep.txt` 构造「真实目录已存在」 | Architect | 已锁定 |
| D4 | 文档把「任意节点可用」限定为「ignore 规则为非目录型的仓库」，并给第三方仓库处置 | Architect | 已锁定（S8） |
| D5 | 可移植性只静态断言（无 macOS 环境） | Architect | 已锁定 |
| **D6** | 建链合法性的**唯一判定** = `check-ignore` 命中 **且** 规则为非目录型；本仓 `.gitignore:51/:78` 改为非目录型 | Architect | 已锁定（§0 #5–#7 实证）。任何「只改钩子探测方式」的方案被否：目录型规则**也不匹配软链**，仍会脏树 |
| **D7** | 审计 Bug 4 的「已知限制」由本次 `.gitignore` 修复**直接消除**，不另立 Follow-up；文档保留第三方仓库处置说明 | Architect | 已锁定：修复后 `frontend-pc` 与 `frontend-mobile` 均建链（CASE8 断言），限制不再存在 |

### Out of Scope

- **不改全局脚本** `~/.config/opencode/scripts/worktree-create.sh`（接线已存在）。
- **不改钩子算法**（Rev 1 交付的逻辑在非目录型规则下正确；Rev 2 只改 `.gitignore` + 验收 + 文档）。
- **不引入新依赖/新工具**（复用 `git`/`ln`/`find`）。
- **不为第三方仓库改 ignore 规则**（文档给处置清单，不自作主张改外部仓库）。
- **不处理 Windows/Git-Bash 软链权限**（文档给回退做法）。
- **不改核心文档**（`AGENTS.md`/`README.md`/`docs/spec/**`）。

### Files（变更文件清单）

- `.gitignore`
- `scripts/worktree-post-create.sh`
- `scripts/worktree-deps.txt`
- `scripts/tests/test_worktree_post_create.sh`
- `docs/ops/worktree-deps.md`
- `docs/evidence/3024/R1-fixtures.txt`
- `docs/evidence/3024/R2-static.txt`
- `docs/evidence/3024/R3-scope-guard.txt`
- `docs/evidence/3024/evidence.json`
- `docs/evidence/3024/plan.md`
- `docs/evidence/3024/work-summary.md`
- `docs/evidence/3024/changed-files.txt`
- `docs/evidence/3024/pre-ready-3024.json`

*Model: DeepSeek V4.1 Flash 1017*

