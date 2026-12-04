## Accepted Plan — #3024 repo-local worktree post-create hook（JS 依赖软链）（Rev 1）

**Tags**: meta, tooling
**依赖**: 无

> **Architect 裁定摘要（`origin/develop` @ `0e2c2e6da`）**
>
> 1. **钩子契约已存在，缺的是仓库侧实现**：`worktree-create.sh` 在 `git worktree add` 之后调用
>    `$ROOT/scripts/worktree-post-create.sh`（仅当 `-f` 成立），注入 `OPENCODE_REPO_ROOT` +
>    `OPENCODE_WORKTREE_DIR`，失败只打 `WARN:WORKTREE_POST_CREATE_FAILED`（第 173–185 行）。
>    tuneloop 仓库无该文件 → 建树后没有任何本地准备。**本单只新增仓库侧文件，不改全局脚本。**
> 2. **注意 `scripts/worktree-create.sh` 是软链**（→ `~/.config/opencode/scripts/worktree-create.sh`，
>    md5 一致 `a74895cf...`）：钩子路径由 `$ROOT`（= 被建树仓库根）推导，所以必须落在
>    **tuneloop 仓库内**的**普通文件**，不能是软链、不能是全局脚本副本。`prepare.sh` 的兜底软链清单
>    只含 `parent_children.sh`/`holdon.sh`/`work_deps.sh`/`node_id.sh` 等 12 个脚本，
>    **不含** `worktree-post-create.sh` → 真实文件不会被覆盖（已核对 `prepare.sh:112-133`）。
> 3. **依赖面实测**：`git ls-files` 只有 2 个 `package.json`（`frontend-mobile/`、`frontend-pc/`），
>    仓库根**没有** `package.json`（`AGENTS.md` 明令禁止根级 package.json）；主树上两个
>    `node_modules` **都存在**且被 ignore（`.gitignore:51`、`frontend-mobile/.gitignore:10`，
>    `git check-ignore -q` 均命中）。
> 4. **可行性已探测**（`tmp/` 内一次性 fixture，未触碰仓库文件）：fixture repo 的
>    `git worktree add` 成功；**linked worktree 内** `git check-ignore -q frontend-mobile/node_modules`
>    返回 0（ignore 规则生效）、去掉规则后返回 1；带空格路径的 `ln -s` + `-d` 解析成功；
>    建链后 `git -C <wt> status --porcelain` 为空；`PATH` 前置 stub `ln`（`exit 1`）可稳定模拟
>    链接失败；`find . -name node_modules -prune -o -name package.json -print` 精确命中。
> 5. **行 1 的布局做等价替换**（D4）：Issue 写的字面量 `~/git/tuneloop` + `/tmp/opencode/...` 会让测试
>    写真实家目录/真实 worktree 根（违反本仓 `tmp/` 临时目录规约且非 hermetic）。改为「同一形状」的
>    fixture 布局三连（单层根 / 深层根 / 含空格根），断言不变（只依赖注入变量 + 链接可解析 + 不脏树）。
> 6. **可移植性口径**（D5）：bash 3.2 / POSIX `find` 约束只适用于**钩子本体**（它会在 macOS 建树时被调用）；
>    测试脚本要驱动 `worktree-create.sh`，而后者本身用 `declare -A`（bash 4+），故 macOS bash 3.2
>    跑不了整条链 —— 属既有事实，不属本单范围；钩子本体的 bash 3.2 洁净性由 R2 静态断言把关。
> 7. **不碰核心文档**：`AGENTS.md` / `README.md` / `docs/spec/**` 均不改（task 与之无冲突，故不需
>    `## Core Update`）；说明文档落在非核心的 `docs/ops/`。

### 0. 现状判定（逐条实测）

| # | 事实 | 证据（可复现） |
|---|------|----------------|
| 1 | 钩子调用点存在，含 2 个注入变量与 fail-soft 语义 | `sed -n '173,185p' ~/.config/opencode/scripts/worktree-create.sh` → `POST_CREATE="$ROOT/scripts/worktree-post-create.sh"`；`OPENCODE_REPO_ROOT="$ROOT" OPENCODE_WORKTREE_DIR="$TARGET" bash "$POST_CREATE"`；失败 → `WARN:WORKTREE_POST_CREATE_FAILED` |
| 2 | tuneloop 侧无钩子实现 | `ls scripts/worktree-post-create.sh` → No such file；`ls scripts/worktree-deps.txt` → No such file |
| 3 | `scripts/worktree-create.sh` 是全局脚本软链 | `ls -la scripts/worktree-create.sh` → `-> /home/coder/.config/opencode/scripts/worktree-create.sh`；`md5sum` 两处均为 `a74895cf8254640363b2e3feec77fcb3` |
| 4 | 钩子不会被 `prepare.sh` 覆盖 | `grep -n 'worktree-post-create' ~/.config/opencode/scripts/prepare.sh` → 0 命中；兜底清单仅 12 个脚本名 |
| 5 | 需要软链的依赖目录恰好 2 个，且都在主树存在 | `git ls-files | grep -E '(^|/)package\.json$'` → `frontend-mobile/package.json`、`frontend-pc/package.json`；`ls -d frontend-mobile/node_modules frontend-pc/node_modules` → 两者存在 |
| 6 | 两处 `node_modules` 均被 ignore（可建链不脏树） | `git check-ignore -q frontend-mobile/node_modules` → 0（规则 `frontend-mobile/.gitignore:10`）；`git check-ignore -q frontend-pc/node_modules` → 0（规则 `.gitignore:78`） |
| 7 | 根目录无 `package.json`（禁止残留，AGENTS.md 明令） | `git ls-files | grep -E '^package\.json$'` → 0 命中 |
| 8 | linked worktree 内 ignore 判定可用 | 探测：`git -C ../wt-9001 check-ignore -q frontend-mobile/node_modules` → 0；去掉规则的同构 fixture → 1 |
| 9 | 建链不改变 `git status` | 探测：`ln -s <root>/frontend-mobile/node_modules <wt>/frontend-mobile/node_modules` 后 `git -C <wt> status --porcelain` → 空 |
| 10 | `scripts/tests/` 已有 `<mode>` 驱动 + `RESULT` 尾行的既有约定 | `scripts/tests/test_reconcile_user_cache_2623.sh`（`r1/r2/r3`、`# build=…# commit=…# dirty=…` 首行、`RESULT: PASS|FAIL` 尾行）+ 对应 `docs/ops/user-cache-reconcile.md` |

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. **钩子契约** = `~/.config/opencode/scripts/worktree-create.sh:173-185`（全局脚本是唯一权威，本单只消费）；
  2. **需要软链的目录** = `git ls-files`（tracked 文件，不用工作树 `ls` 猜）+ 每个 `package.json` 所在目录 ×
     `scripts/worktree-deps.txt` 条目；
  3. **「能否安全建链」的唯一判据** = `git -C "$WT" check-ignore -q "<rel>"`（exit 0 才建链）；
  4. **基线** = `origin/develop` @ `0e2c2e6da`（HEAD 与之一致）。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL` 回 Architect，不自行扩围）：
  1. `scripts/worktree-post-create.sh` 与 `scripts/worktree-deps.txt` 仍不存在（未被他人先做）；
  2. `git ls-files | grep -c 'package\.json$'` = **2**；`git ls-files 'package.json'` = 0；
  3. `git check-ignore -q frontend-mobile/node_modules` 与 `... frontend-pc/node_modules` 均 exit 0；
  4. `grep -c 'POST_CREATE="\$ROOT/scripts/worktree-post-create.sh"' ~/.config/opencode/scripts/worktree-create.sh` = 1。
- **损坏输入拒绝规则**：
  1. `OPENCODE_REPO_ROOT` / `OPENCODE_WORKTREE_DIR` 缺失或非目录 → 打印 `WARN:POST_CREATE_ENV:<name>` 并 **exit 0**（绝不中断建树）；
  2. `scripts/worktree-deps.txt` 缺失 → `WARN:DEPS_LIST_MISSING` 并 exit 0（不猜默认值、不建任何链）；
  3. 依赖项为空行/`#` 注释 → 忽略；依赖项含 `/` 前缀或 `..` → 视为非法条目并 `WARN:DEPS_BAD_ENTRY:<entry>`（不建链）；
  4. `git check-ignore` 因非 git 目录失败（rc≠0）→ 按「未被 ignore」处理 → `WARN:DEPS_NOT_IGNORED`（fail-closed，宁可少建链也不弄脏树）。
- **工具盲区（显式登记）**：
  1. `find` 会 `-prune` 掉 `node_modules` 内部 → 嵌套在依赖目录里的 `package.json` **不在**覆盖面（有意为之）；
  2. 主树依赖目录若本身是软链且已断（`-d` 为假）→ 判 `HINT:MAIN_TREE_DEPS_MISSING`（不追链、不只报错）；
  3. 本机无 macOS/bash 3.2 运行环境 → 可移植性只能**静态**断言（R2），属已知证据形态边界；
  4. 行 6「worktree 内已有真实 node_modules」在真实建树链路里不可能自然出现（新 worktree 只 checkout 提交内容）→
     用 fixture 里 **force-add 的 tracked `node_modules/keep.txt`** 构造（D3），仍是真实 `worktree-create.sh` 调用链；
  5. 行 4「`ln -s` 失败」用 `PATH` 前置 stub（只有 `ln` 被替换）模拟，未替换 `git`/`find`/`mkdir`；
  6. 静态扫描只认固定 token 列表（bash4/GNU 专有写法），**不能**证明所有隐藏的 GNU 依赖。

### 2. 变更点（逐文件）

| # | 文件 | 变更 |
|---|------|------|
| C1 | `scripts/worktree-post-create.sh`（新增，可执行，普通文件） | 钩子实现：`set -u`；校验两个注入变量；读 `$OPENCODE_REPO_ROOT/scripts/worktree-deps.txt`；`find "<wt>" -name node_modules -prune -o -name package.json -print` 定位包目录；对每「包目录 × 依赖项」按「主树缺失 HINT → worktree 真实目录 SKIP → 有效软链静默 → `git check-ignore` 不通过 WARN → `ln -s "<root>/<rel>" "<wt>/<rel>"`，失败 WARN」处理；**任何分支都 exit 0**。实现只允许 bash 3.2 + POSIX `find` 语法 |
| C2 | `scripts/worktree-deps.txt`（新增） | 依赖目录清单（每行一个仓库相对目录）：首部注释 + `node_modules` 一行。本单只登记 JS 依赖；跨语言条目后续增量 |
| C3 | `scripts/tests/test_worktree_post_create.sh`（新增，可执行） | 证据/回归 runner，`r1`（7 案例动态链路）/`r2`（静态可移植性 + 接线 + 文档契约）/`r3`（范围守卫）；沿用 `scripts/tests/test_reconcile_user_cache_2623.sh` 约定：首行 provenance `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`、machine-readable token、尾行 `RESULT: PASS|FAIL`、非 0 退出 |
| C4 | `docs/ops/worktree-deps.md`（新增） | 运维说明：钩子契约（2 个 env）、依赖清单格式、6 类输出 token 的含义与处置、**「禁止在 worktree 内 `npm install`」**（软链会写穿主树）、已有 worktree 的手工补跑命令（幂等）、Windows/Git-Bash 无软链权限时的回退（主树执行或 `npm ci --prefix`） |
| C5 | `docs/evidence/3024/` 证据目录 | `R1-fixtures.txt`、`R2-static.txt`、`R3-scope-guard.txt`、`pre-ready-3024.json`、`evidence.json`、`plan.md`、`work-summary.md`、`changed-files.txt` |

**钩子输出 token 全集（机器可判定，R1/R2 断言词表）**：

| token | 触发条件 | 语义 |
|---|---|---|
| `LINKED:DEPS:<rel>` | 成功建链（含断链重建） | 已把 `<wt>/<rel>` 指向 `<root>/<rel>` |
| `SKIP:DEPS_EXISTS:<rel>` | worktree 内已是真实目录 | 不覆盖、不动 |
| `HINT:MAIN_TREE_DEPS_MISSING:<rel>` | 主树无该目录 | 提示回主树 `npm ci`，不建链 |
| `WARN:DEPS_NOT_IGNORED:<rel>` | `git check-ignore` 不通过 | 不建链（防脏树） |
| `WARN:DEPS_LINK_FAILED:<rel>` | `ln -s` 失败 | 建树流程继续 |
| `WARN:DEPS_LIST_MISSING` | 清单文件缺失 | 不建链 |
| `WARN:DEPS_BAD_ENTRY:<entry>` | 清单条目非法（`..`/绝对/空白） | 跳过该条目 |
| `WARN:POST_CREATE_ENV:<name>` | 注入变量缺失/非目录 | 直接退出 0 |

### 3. 语义变更：保持 / 翻转

| # | 既有断言 / 行为 | 结论 | 依据 |
|---|---|---|---|
| S1 | 全局 `worktree-create.sh` 的钩子调用点与 fail-soft 语义 | **保持**（不改一行） | §0 #1；D1 |
| S2 | 建树后 `git status --porcelain` 为空 | **保持**（新增软链不得破坏） | R1 全部案例断言 |
| S3 | `worktree-create.sh` 的 `CREATED:<target>` 末尾输出与退出码 | **保持**（钩子失败也不改） | R1 CASE4 断言 `CASE4_CREATE_RC=0` + `CASE4_CREATED=1` |
| S4 | 现有 `scripts/tests/*` 既有 runner 与其证据 | **保持**（不触碰） | R3 范围守卫 |
| S5 | 「worktree 里没有 `node_modules`、只能手工 `ln -s`」 | **翻转**（新行为：建树即自动软链，且有审计 token） | 本单目标 1–5 |

> 本单**不翻转任何产品侧测试断言**（无产品代码改动）；S1–S4 为保持项，回归即判红。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 fixture 链路 7 案例（1 单层根 / 2 深层根 / 3 含空格根 / 4 `ln` 失败 / 5 主树缺依赖 / 6 worktree 已有真实目录 / 7 未 gitignore） | `scripts/worktree-post-create.sh`、`scripts/worktree-deps.txt`、`scripts/tests/test_worktree_post_create.sh` | `bash scripts/tests/test_worktree_post_create.sh r1` | fixture registry + 真实 `worktree-create.sh`（`--base develop --no-fetch --min-free-gb 0`）新建 worktree | Linux + git 2.43 + bash 5（heavy 节点本地） | `CASE1..CASE7_RESULT=PASS`；`R1_CASES=7`、`R1_FAIL=0`、`CASE1_LINK_COUNT=2`、`CASE2_LINK_COUNT=2`、`CASE3_LINK_COUNT=2`、`CASE1_STATUS_EMPTY=1`、`CASE2_STATUS_EMPTY=1`、`CASE3_STATUS_EMPTY=1`、`CASE1_RERUN_SILENT=1`、`CASE1_BROKEN_REPAIRED=1`、`CASE4_WARN_LINK_FAILED=1`、`CASE4_CREATED=1`、`CASE4_CREATE_RC=0`、`CASE5_HINT_MISSING=1`、`CASE5_LINK_COUNT=0`、`CASE6_SKIP_EXISTS=1`、`CASE6_LINK_COUNT=1`、`CASE6_PRESERVED=1`、`CASE7_WARN_NOT_IGNORED=1`、`CASE7_LINK_COUNT=0`、`CASE7_STATUS_EMPTY=1`、`R1_OK=1`、尾行 `RESULT: PASS` | R1 |
| R2 静态可移植性 + 接线 + 文档契约（钩子为普通文件/可执行、无绝对路径与 bash4/GNU 专有写法、清单合法、`worktree-create.sh` 接线 token 未变、缺 env 安全退出、文档 4 条规则齐全） | `scripts/worktree-post-create.sh`、`scripts/worktree-deps.txt`、`docs/ops/worktree-deps.md`、`scripts/tests/test_worktree_post_create.sh` | `bash scripts/tests/test_worktree_post_create.sh r2` | 修后 HEAD（只读静态断言 + 缺 env 行为） | 仓库 | `HOOK_IS_REGULAR_FILE=1`、`HOOK_IS_NOT_SYMLINK=1`、`HOOK_EXECUTABLE=1`、`HOOK_BASH4_TOKENS=0`、`HOOK_ABS_PATH_TOKENS=0`、`DEPS_LIST_ENTRIES=1`、`DEPS_LIST_HAS_NODE_MODULES=1`、`WIRING_POST_CREATE_PATH=1`、`WIRING_ENV_REPO_ROOT=1`、`WIRING_ENV_WORKTREE_DIR=1`、`NO_ENV_SAFE=1`、`MISSING_LIST_WARN=1`、`DEPS_BAD_ENTRY_WARN=1`、`DOC_HAS_ENV_CONTRACT=1`、`DOC_HAS_TOKEN_LIST=1`、`DOC_HAS_NO_INSTALL_RULE=1`、`DOC_HAS_MANUAL_RERUN=1`、`R2_OK=1`、尾行 `RESULT: PASS` | R2 |
| R3 范围守卫（diff 仅限 4 个实现/文档文件 + 本单证据；无产品代码；无 `node_modules` 入库；真实工作树无残留） | `scripts/tests/test_worktree_post_create.sh` | `bash scripts/tests/test_worktree_post_create.sh r3` | `git diff --name-only origin/develop...HEAD` | 仓库 | `SCOPE_VIOLATIONS=0`、`SCOPE_PRODUCT_CODE=0`、`SCOPE_TRACKED_NODE_MODULES=0`、`SCOPE_REAL_TREE_CLEAN=1`、`R3_OK=1`、尾行 `RESULT: PASS` | R3 |
| R4 pre-ready 门禁（静态 + 证据 + 范围 + 门禁） | `docs/evidence/3024/pre-ready-3024.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3024 --summary-file docs/evidence/3024/work-summary.md --changed-files docs/evidence/3024/changed-files.txt --evidence-file docs/evidence/3024/evidence.json --report docs/evidence/3024/pre-ready-3024.json --affected-cmd "bash scripts/tests/test_worktree_post_create.sh r1"` | 修后 HEAD 干净树 + 已 push `origin/issue-3024` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P4/P6/P12/P13/P14/P17 PASS、P5 走批次看板 #2450 | R4 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/test_worktree_post_create.sh r1 > docs/evidence/3024/R1-fixtures.txt` | `docs/evidence/3024/R1-fixtures.txt` | exit 0；首行为 provenance；含 `CASE1_RESULT=PASS`、`CASE2_RESULT=PASS`、`CASE3_RESULT=PASS`、`CASE4_RESULT=PASS`、`CASE5_RESULT=PASS`、`CASE6_RESULT=PASS`、`CASE7_RESULT=PASS`、`R1_CASES=7`、`R1_FAIL=0`、`CASE1_LINK_COUNT=2`、`CASE2_LINK_COUNT=2`、`CASE3_LINK_COUNT=2`、`CASE1_STATUS_EMPTY=1`、`CASE2_STATUS_EMPTY=1`、`CASE3_STATUS_EMPTY=1`、`CASE1_RERUN_SILENT=1`、`CASE1_BROKEN_REPAIRED=1`、`CASE4_WARN_LINK_FAILED=1`、`CASE4_CREATED=1`、`CASE4_CREATE_RC=0`、`CASE5_HINT_MISSING=1`、`CASE5_LINK_COUNT=0`、`CASE6_SKIP_EXISTS=1`、`CASE6_LINK_COUNT=1`、`CASE6_PRESERVED=1`、`CASE7_WARN_NOT_IGNORED=1`、`CASE7_LINK_COUNT=0`、`CASE7_STATUS_EMPTY=1`、`R1_OK=1`；末行 `RESULT: PASS` | 29 个 token 全为期望值 | (a) 去掉 `git check-ignore` 那道闸后重跑 → CASE7 无 `WARN:DEPS_NOT_IGNORED` 且 `CASE7_STATUS_EMPTY=0`（worktree 出现 `?? frontend-mobile/node_modules`）→ 行红；(b) 去掉「有效软链静默跳过」/断链重建分支 → `CASE1_RERUN_SILENT=0` 或 `CASE1_BROKEN_REPAIRED=0` → 行红；(c) 把 `ln` 失败当致命（`exit 1`）→ `CASE4_CREATE_RC≠0` 或 `CASE4_CREATED=0` → 行红 | dev |
| R2 | `bash scripts/tests/test_worktree_post_create.sh r2 > docs/evidence/3024/R2-static.txt` | `docs/evidence/3024/R2-static.txt` | exit 0；首行为 provenance；含 `HOOK_IS_REGULAR_FILE=1`、`HOOK_IS_NOT_SYMLINK=1`、`HOOK_EXECUTABLE=1`、`HOOK_BASH4_TOKENS=0`、`HOOK_ABS_PATH_TOKENS=0`、`DEPS_LIST_ENTRIES=1`、`DEPS_LIST_HAS_NODE_MODULES=1`、`WIRING_POST_CREATE_PATH=1`、`WIRING_ENV_REPO_ROOT=1`、`WIRING_ENV_WORKTREE_DIR=1`、`NO_ENV_SAFE=1`、`MISSING_LIST_WARN=1`、`DEPS_BAD_ENTRY_WARN=1`、`DOC_HAS_ENV_CONTRACT=1`、`DOC_HAS_TOKEN_LIST=1`、`DOC_HAS_NO_INSTALL_RULE=1`、`DOC_HAS_MANUAL_RERUN=1`、`R2_OK=1`；末行 `RESULT: PASS` | 18 个 token 全为期望值 | (a) 在钩子里写死 `~`/`$HOME`/`/tmp` 任一字面量 → `HOOK_ABS_PATH_TOKENS>0` → 行红；(b) 用 `mapfile`/`declare -A`/`readlink -f`/`-maxdepth` 之一 → `HOOK_BASH4_TOKENS>0` → 行红；(c) 把钩子替换为指向全局脚本的软链 → `HOOK_IS_NOT_SYMLINK=0` → 行红；(d) 删掉文档里「禁止 worktree 内 npm install」一节 → `DOC_HAS_NO_INSTALL_RULE=0` → 行红 | dev |
| R3 | `bash scripts/tests/test_worktree_post_create.sh r3 > docs/evidence/3024/R3-scope-guard.txt` | `docs/evidence/3024/R3-scope-guard.txt` | exit 0；首行为 provenance；含 `SCOPE_VIOLATIONS=0`、`SCOPE_PRODUCT_CODE=0`、`SCOPE_TRACKED_NODE_MODULES=0`、`SCOPE_REAL_TREE_CLEAN=1`、`R3_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | (a) diff 出现 `backend/**`、`frontend-pc/**`、`frontend-mobile/**` 任一产品路径 → `SCOPE_PRODUCT_CODE>0` → 行红；(b) `git add -f` 了任何 `node_modules/**` 文件 → `SCOPE_TRACKED_NODE_MODULES>0` → 行红；(c) 改动 `scripts/worktree-create.sh`/`prepare.sh` 或其它既有 runner → `SCOPE_VIOLATIONS>0` → 行红 | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3024 --summary-file docs/evidence/3024/work-summary.md --changed-files docs/evidence/3024/changed-files.txt --evidence-file docs/evidence/3024/evidence.json --report docs/evidence/3024/pre-ready-3024.json --affected-cmd "bash scripts/tests/test_worktree_post_create.sh r1"` | `docs/evidence/3024/pre-ready-3024.json` | `jq` 断言 `.summary.result=="PASS"`、`.summary.fail==0`、P4/P6/P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺合同行 / P13 未 push `origin/issue-3024` / P14 provenance 失配 / P6 改动超出 `### Files`）→ 行红 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 7 个独立 fixture git repo（`develop` 分支、`frontend-mobile/package.json` + `frontend-pc/package.json`；主树 `node_modules` 有无、worktree 内 tracked `node_modules/keep.txt`、ignore 规则有无按案例设定）+ fixture registry（`project,root` 两列） | 真实 `scripts/worktree-create.sh`（`--no-fetch --min-free-gb 0 --registry <fixture>`，`OPENCODE_WORKTREE_ROOT` 指向 fixture 树）触发仓库内钩子 | `docs/evidence/3024/R1-fixtures.txt`（文本：每案例 `CASE<N>_*` token + 汇总） |
| R2 | 修后 HEAD 的 4 个文件（钩子/清单/runner/文档）+ 全局 `worktree-create.sh` 接线行 | `bash scripts/tests/test_worktree_post_create.sh r2` | `docs/evidence/3024/R2-static.txt` |
| R3 | `git diff --name-only origin/develop...HEAD`；`git ls-files` 的 `node_modules` 计数；真实工作树 `git status --porcelain` | `bash scripts/tests/test_worktree_post_create.sh r3` | `docs/evidence/3024/R3-scope-guard.txt` |
| R4 | 修后 HEAD（干净树、已 push `origin/issue-3024`、evidence.json 已生成） | `pre-ready-check.sh 3024` | `docs/evidence/3024/pre-ready-3024.json`（gate JSON） |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）；产物必须在 fix commit **之后**生成。
- **自检结论**：每份文本产物末行必须为 `RESULT: PASS`，且同文件存在对应 `<RN>_OK=1`。
- **R1（逐条可复核）**：
  - CASE1（单层根 `/repo` + `<root>/<project>/wt-<N>`）：`CASE1_LINK_COUNT=2`（`frontend-mobile` + `frontend-pc` 两个目录均建链）、两链 `-L` 且 `-d` 为真、`CASE1_STATUS_EMPTY=1`；**幂等**：直接二次调用钩子（同一 env）输出为空 → `CASE1_RERUN_SILENT=1`；**断链重建**：把一链改成指向不存在路径后三次调用 → 恢复可解析且出现 `LINKED:DEPS:` → `CASE1_BROKEN_REPAIRED=1`。
  - CASE2（深层根 `.../layout-b/repo`、worktree 根 `.../layout-b/wtroot`）：同 CASE1 的两链 + 状态断言（证明只依赖注入变量）。
  - CASE3（根路径与 worktree 根路径均含空格 `my projects` / `path with space`）：同 CASE1（证明引号完整）。
  - CASE4（`PATH` 前置 stub `ln` 恒 `exit 1`）：`CASE4_WARN_LINK_FAILED=1`（出现 `WARN:DEPS_LINK_FAILED:frontend-mobile/node_modules`）、`CASE4_CREATED=1`（`CREATED:` 仍在）、`CASE4_CREATE_RC=0`（建树 exit 0、worktree 目录存在）。
  - CASE5（主树不建 `node_modules`）：`CASE5_HINT_MISSING=1`（`HINT:MAIN_TREE_DEPS_MISSING:`）、`CASE5_LINK_COUNT=0`、目标路径 `-e`/`-L` 均为假。
  - CASE6（fixture 内 `git add -f frontend-mobile/node_modules/keep.txt`，新 worktree checkout 出**真实目录**）：`CASE6_SKIP_EXISTS=1`、`CASE6_PRESERVED=1`（该路径仍非软链且 `keep.txt` 存在）、`CASE6_LINK_COUNT=1`（另一个包目录正常建链）。
  - CASE7（fixture 无 ignore 规则）：`CASE7_WARN_NOT_IGNORED=1`、`CASE7_LINK_COUNT=0`、`CASE7_STATUS_EMPTY=1`（未建链 → 无 `??` 行）。
- **R2**：
  - `HOOK_IS_REGULAR_FILE=1` + `HOOK_IS_NOT_SYMLINK=1` + `HOOK_EXECUTABLE=1`（钩子必须是仓库内普通可执行文件，否则 `prepare.sh`/软链场景会错位）。
  - `HOOK_BASH4_TOKENS=0`：钩子内 `mapfile`、`declare -A`、`readlink -f`、`realpath -m`、`-maxdepth`、`stat -c`、`grep -P`、`sed -i`、`xargs -r`、`date -d` 命中数为 0。
  - `HOOK_ABS_PATH_TOKENS=0`：钩子内 `$HOME`、`~`、`/home/`、`/tmp`、`/opt/` 字面量命中数为 0（只用 `$OPENCODE_REPO_ROOT`/`$OPENCODE_WORKTREE_DIR` 与相对路径）。
  - `DEPS_LIST_ENTRIES=1` + `DEPS_LIST_HAS_NODE_MODULES=1`：清单去掉注释/空行后恰好 1 条且为 `node_modules`。
  - 接线未变：全局 `worktree-create.sh` 内 `POST_CREATE="$ROOT/scripts/worktree-post-create.sh"`、`OPENCODE_REPO_ROOT=`、`OPENCODE_WORKTREE_DIR=` 三个字面量各命中 1 次。
  - 缺 env 安全：`env -u OPENCODE_REPO_ROOT -u OPENCODE_WORKTREE_DIR bash scripts/worktree-post-create.sh` → exit 0 且输出 `WARN:POST_CREATE_ENV:`（`NO_ENV_SAFE=1`）。
  - 缺清单安全：把清单临时移走（fixture 副本内操作，不动仓库文件）→ `WARN:DEPS_LIST_MISSING` 且 exit 0（`MISSING_LIST_WARN=1`）。
  - 非法条目安全：fixture 副本的清单追加一行 `../escape` → 输出 `WARN:DEPS_BAD_ENTRY:../escape`、exit 0、且 worktree 内未产生任何 `escape` 路径（`DEPS_BAD_ENTRY_WARN=1`）。
  - 文档契约：`docs/ops/worktree-deps.md` 同时含两个注入变量名（`DOC_HAS_ENV_CONTRACT=1`）、6 类 token 表（`DOC_HAS_TOKEN_LIST=1`）、`npm install` 禁止条款（`DOC_HAS_NO_INSTALL_RULE=1`）、已有 worktree 手工补跑命令（`DOC_HAS_MANUAL_RERUN=1`）。
  - **semantic rubric**（文档可读性，评审角色 = Auditor）：通过 = 一个从未见过该钩子的节点仅读该文档即可（a）判断 worktree 为什么会缺 `node_modules`、（b）按 token 定位问题、（c）知道不能在工作树内装依赖；不通过 = 只罗列命令而缺少 token 含义或禁止条款。
- **R3**：`SCOPE_VIOLATIONS=0`（`git diff --name-only origin/develop...HEAD` 的文件集合 ⊆ `{scripts/worktree-post-create.sh, scripts/worktree-deps.txt, scripts/tests/test_worktree_post_create.sh, docs/ops/worktree-deps.md, docs/evidence/3024/*}`）；`SCOPE_PRODUCT_CODE=0`（上述集合不含 `backend/`、`frontend-pc/`、`frontend-mobile/` 前缀）；`SCOPE_TRACKED_NODE_MODULES=0`（`git ls-files | grep -cE "(^|/)node_modules/"` = 0）；`SCOPE_REAL_TREE_CLEAN=1`（`git status --porcelain --untracked-files=all` 去掉 `tmp/` 与 `docs/evidence/3024/` 行后为空）。
- **R4**：`jq -r .summary.result` = `PASS` 且 `.summary.fail` = `0`。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 go 测试行 → P20 判红（本单不跑全量套件）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3024/R1-fixtures.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3024/R2-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3024/R3-scope-guard.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3024/pre-ready-3024.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3024/evidence.json`：`schema_version=1`、`issue=3024`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致，且带 `exit=0`、`pass=true`、`negative_result`。
- 自由产物（非合同产物）：`docs/evidence/3024/plan.md`、`docs/evidence/3024/work-summary.md`、`docs/evidence/3024/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | dynamic | 临时 fixture repo × 真实 `worktree-create.sh` 调用链，断言链接形态、token、`git status`、退出码 |
| R2 | static | 钩子/清单/接线的静态 token 扫描 + 缺 env/缺清单的安全退出行为 |
| R3 | static | 改动面、tracked 依赖目录、真实工作树洁净度 |
| R4 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 钩子落在 **tuneloop 仓库内** `scripts/worktree-post-create.sh`（普通文件）；**不改**全局 `~/.config/opencode/scripts/worktree-create.sh`（契约已存在，改它会影响所有项目） | §0 #1/#3/#4；Issue「明确不做」 |
| D2 | 软链目标 = `<OPENCODE_REPO_ROOT>/<rel>` **绝对路径**（由注入变量拼出），不用 `../../..` 相对爬升：worktree 根深度在不同节点不同（`/tmp/opencode/<p>/wt-N` vs `~/git/.../wt-N`），相对路径会算错。Issue 的「不出现绝对路径」按「脚本源码不得含字面量绝对路径」执行，由 R2 `HOOK_ABS_PATH_TOKENS=0` 机器判定 | 本计划锁定 |
| D3 | 测试构造口径：行 6 用 fixture 内 `git add -f frontend-mobile/node_modules/keep.txt` 让新 worktree checkout 出**真实目录**（真实链路里唯一可行构造）；行 4 用 `PATH` 前置 stub `ln`；行 1/2/3 一律走真实 `worktree-create.sh`；幂等/断链重建在同一 fixture 上直接二次调用钩子（env 与建树时一致） | 本计划锁定；§1 工具盲区 4/5 |
| D4 | fixture 布局用仓库内 `tmp/`（`mktemp -d "$REPO/tmp/..."`）而非字面 `~/git/tuneloop` 与 `/tmp/opencode`：测试必须 hermetic 且遵守本仓「临时文件只用项目 `tmp/`」规约。三种布局（单层根 / 深层根 / 含空格根）保持与 Issue 行 1/2/3 相同的**形状**与断言 | 本计划锁定；Issue 行 1 的字面路径视为布局示例 |
| D5 | 可移植性口径：**钩子本体**必须 bash 3.2 + POSIX `find` 可用（`while IFS= read -r`、`-prune`，禁 `mapfile`/`declare -A`/`readlink -f`/`realpath -m`/`-maxdepth`）；**runner** 要驱动 `worktree-create.sh`，后者自身使用 `declare -A`（bash 4+），故 macOS bash 3.2 无法跑整条链 —— 属既有约束，登记为已知边界，不阻塞本单 | §0 #3；本计划锁定 |
| D6 | 建链前必须 `git -C "$WT" check-ignore -q "<rel>"` 通过；不通过只 `WARN` 不建链（fail-closed），绝不把 worktree 弄脏（P5/P6 依赖干净树） | Issue 目标 3；R1 CASE7 |
| D7 | 判定顺序固定：`HINT`（主树缺）→ `SKIP`（worktree 真实目录）→ 有效软链静默 → `WARN:DEPS_NOT_IGNORED` → 建链/`WARN:DEPS_LINK_FAILED`。既有有效软链**静默**（幂等），断链才重建 | R1 CASE1/CASE6 |
| D8 | 任何分支 exit 0；钩子失败只产生 `WARN:`，绝不中断建树（`worktree-create.sh` 的 fail-soft 契约） | §0 #1；R1 CASE4 |
| D9 | 不新增产品代码、不改 `docs/spec/**`、不改 AGENTS.md/README.md（无冲突 → 无需 `## Core Update`）；说明文档落 `docs/ops/worktree-deps.md` | R3；`docs/README.md` 落位规则（运维/交付 → `ops/`） |
| D10 | 单一 Issue 不拆分：4 个实现/文档文件属同一内聚能力（钩子 + 清单 + runner + 说明），拆开会产生「钩子无 runner」「runner 无清单」的不可验收中间态 | Workload；Issue「Files（预估）」 |
| D11 | 不允许在 worktree 内 `npm install`：软链会写穿主树 `node_modules`（污染所有节点共享依赖）。文档显式禁止并给出替代（回主树装 / `npm ci --prefix` 到本地副本） | Issue 风险与边界；R2 `DOC_HAS_NO_INSTALL_RULE` |

### 10. Out of Scope

- 不改全局 `~/.config/opencode/scripts/worktree-create.sh` / `worktree-guard.sh` / `cleanup-worktrees.sh` / `prepare.sh`。
- 不在 worktree 内执行 `npm install` / `npm ci`；不代管依赖安装。
- 不处理「主树 12 项 tracked 软链长期 `M`」问题（需全局维护者参与）。
- 不改 `dialogs` 相关逻辑（tuneloop 无 `dialogs` 目录）。
- 不新增 `backend/**`、`frontend-pc/**`、`frontend-mobile/**` 任何产品代码改动；不改任何 `package.json`。
- 不登记 `node_modules` 之外的依赖目录（`.venv`、`vendor`、`target`）——清单支持增量，但本单只落 `node_modules` 一条。
- 不改 `AGENTS.md` / `README.md` / `docs/spec/**` / `docs/blog.md`（blog 由批次收尾统一写）。
- 不跑全量 `go test ./...` / `npm run build` / `build:weapp`（Gate Scope local → 批次看板 #2450 承担）。
- 不为 macOS bash 3.2 提供整链路支持（D5）：只保证钩子本体语法兼容，不做 mac 运行时验收。

### 11. Bug Reflection Matrix

（不适用：本单 Tags 不含 `bug`，是新增能力而非缺陷修复。）

### 12. Files（变更文件清单）

- `scripts/worktree-post-create.sh`
- `scripts/worktree-deps.txt`
- `scripts/tests/test_worktree_post_create.sh`
- `docs/ops/worktree-deps.md`
- `docs/evidence/3024/R1-fixtures.txt`
- `docs/evidence/3024/R2-static.txt`
- `docs/evidence/3024/R3-scope-guard.txt`
- `docs/evidence/3024/pre-ready-3024.json`
- `docs/evidence/3024/evidence.json`
- `docs/evidence/3024/plan.md`
- `docs/evidence/3024/work-summary.md`
- `docs/evidence/3024/changed-files.txt`

### 13. Dependencies

- 无前置 Issue。问题来源背景（一个 worktree 缺 `node_modules` 导致 `npx` 联网挂死的事故）只作动机说明，不构成执行前置：本单在任何节点的 worktree 内均可独立验收（契约事实见 §0 的逐条实测表）。

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

> 本单只新增 1 个 shell 钩子 + 1 个清单 + 1 个 shell runner + 1 篇运维文档，**无 Go / 无前端产品代码**：
> 行级证据全部由 R1–R3 的 shell runner 承担；全量回归由批次波次（#2450，`type:batch`）承担，
> 不跑 `go test ./...` / `npm run build`。若 #2450 在 `/work` 前关闭 → 显式记录理由或改跑全量 gate，不静默跳过。

### Workload

- Size: S
- Basis: 3 个新脚本文件（1 钩子 + 1 清单 + 1 runner）+ 1 篇运维文档；0 产品代码、0 migration、0 外部依赖、0 新 API；证据 3 行 runner + 1 行 gate；单文件最大约 150 行
- Confidence: high

---

*Model: deepseek/deepseek-flash*

