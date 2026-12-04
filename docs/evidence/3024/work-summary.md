# Work Summary — #3024

## 修改内容

- `scripts/worktree-post-create.sh`（新增，普通可执行文件）
  - 由全局 `scripts/worktree-create.sh` 在建树后自动调用，只消费注入的两个变量
    `OPENCODE_REPO_ROOT` / `OPENCODE_WORKTREE_DIR`（无家目录、用户名或固定布局假设）。
  - 按 `scripts/worktree-deps.txt` 的条目，把主树的依赖目录软链到新 worktree：
    `find` 定位 frontend-mobile/package.json 与 frontend-pc/package.json（`-prune` 跳过依赖目录），逐个「包目录 × 依赖项」处理。
  - 判定顺序固定（D7）：主树缺失 `HINT:` → worktree 已是真实目录 `SKIP:` → 有效软链静默（幂等）
    → `git check-ignore` 不通过 `WARN:DEPS_NOT_IGNORED`（fail-closed，绝不弄脏树）→ 建链 `LINKED:`
    / 失败 `WARN:DEPS_LINK_FAILED:`；断链自动重建。
  - 任何分支都 `exit 0`（fail-soft，建树流程永不中断）；`bash 3.2` + POSIX `find` 语法（macOS 可用）。
- `scripts/worktree-deps.txt`（新增）：依赖目录清单（注释 + `node_modules` 一行）。
- `scripts/tests/test_worktree_post_create.sh`（新增，可执行）：`r1`（7 个 fixture 案例，走真实
  worktree-create.sh 真实链路）、`r2`（静态可移植性 + 接线 + 缺 env/缺清单/非法条目行为 + 文档契约）、
  `r3`（改动面/产品代码/tracked 依赖/真实工作树洁净度）。首行 provenance、token 行、尾行
  `RESULT: PASS|FAIL`，沿用 `scripts/tests/` 既有约定。
- `docs/ops/worktree-deps.md`（新增）：钩子契约（两个 env）、清单格式、8 类输出 token 与处置、
  **禁止在 worktree 内执行 `npm install`**（软链会写穿主树）、手工补跑（幂等）、
  Windows/Git-Bash 无软链权限回退。
- **未改**：全局 worktree-create.sh / worktree-guard.sh / cleanup-worktrees.sh / prepare.sh、
  任何 backend/、frontend-pc/、frontend-mobile/ 产品代码、package.json、`AGENTS.md` / `README.md` / `docs/spec/**`。

## 涉及文件

- `scripts/worktree-post-create.sh`
- `scripts/worktree-deps.txt`
- `scripts/tests/test_worktree_post_create.sh`
- `docs/ops/worktree-deps.md`
- `docs/evidence/3024/R1-fixtures.txt`
- `docs/evidence/3024/R2-static.txt`
- `docs/evidence/3024/R3-scope-guard.txt`
- `docs/evidence/3024/evidence.json`
- `docs/evidence/3024/work-summary.md`
- `docs/evidence/3024/changed-files.txt`
- `docs/evidence/3024/pre-ready-3024.json`

## Commit

- fix commit: `8cf6b8b23`
- evidence commit: `docs(evidence): issue-3024`（fix commit 之后生成三份 runner 产物）

## 验证层级（Issue #70）

- 本单**无产品代码**（1 个 shell 钩子 + 1 个清单 + 1 个 runner + 1 篇运维文档）：
  不跑 `go test ./...` / `npm run build` / `build:weapp`。
- 定向验证 = `r1`（7 fixture 案例）+ `r2`（静态/行为/文档）+ `r3`（范围守卫），全部 PASS；
  全量回归由批次波次 **#2450**（`type:batch`，OPEN）承担（`Gate Scope: local`）。

## Remote

- `remote: origin/issue-3024`；fix + evidence 均已 push（P13）。
- 分支校验：`OK:WORK_BRANCH:issue-3024`。

## 红绿实证

1. **忽略闸门（CASE7）**：先按真实规则写 fixture（`node_modules` 无斜杠 + worktree 新建的软链）时测得
   「目录型 ignore 规则 frontend-pc/node_modules/ 不匹配软链（git 把软链当文件）→ 建链后
   `?? frontend-pc/node_modules`（脏树）」；据此把闸门定为**只检查链接路径本身**并 fail-closed，
   CASE7 在无规则时输出 `WARN:DEPS_NOT_IGNORED:` 且 `CASE7_STATUS_EMPTY=1`（不建链 → 不脏树）。
2. **静态扫描自证**：`r2` 首次运行因钩子注释中出现 `-maxdepth` 字面量被判 `HOOK_BASH4_TOKENS=1`
   （行红）→ 改写注释后 `HOOK_BASH4_TOKENS=0`（扫描可证伪）。
3. **范围守卫（R3）**：fix commit 前运行 `r3` 得 `SCOPE_REAL_TREE_CLEAN=0`（新增文件未提交）；
   fix commit 后 `=1`，说明该守卫确实检查真实工作树而非空转。
4. **ln 失败（CASE4）**：`PATH` 前置 stub `ln` 恒 `exit 1` → `WARN:DEPS_LINK_FAILED:`、
   `CASE4_CREATE_RC=0`、`CREATED:` 仍在（fail-soft 生效）。

## Accepted Plan 对照（C1–C5 全完成）

| 计划项 | 状态 |
|---|---|
| C1 钩子实现（两 env、清单、判定顺序、fail-soft、bash 3.2/POSIX） | ✅ |
| C2 `scripts/worktree-deps.txt`（1 条 `node_modules`） | ✅ |
| C3 runner `r1`/`r2`/`r3`（7 案例 + 静态/接线/文档 + 范围守卫，provenance/token/RESULT） | ✅ |
| C4 `docs/ops/worktree-deps.md`（契约/清单/token/禁止 npm install/手工补跑/Windows 回退） | ✅ |
| C5 `docs/evidence/3024/`（3 份 runner 产物 + gate + evidence.json + plan/work-summary/changed-files） | ✅ |
| S1–S4 保持（全局脚本、干净树、`CREATED:`/退出码、既有 runner 未改）；S5 翻转（建树即自动软链） | ✅ |
| D1–D11 决策锁（仓库内普通文件、注入绝对路径、fixture 口径、fail-closed、exit 0 等） | ✅ |
| Out of scope（不改全局脚本 / 产品代码 / 其它依赖目录 / 全量套件） | ✅ |

### 语义变更（保持 / 翻转）

| # | 既有行为 | 结论 | 证据 |
|---|---|---|---|
| S1 | 全局 worktree-create.sh 钩子调用点与 fail-soft | 保持（未改一行） | `r2` 三个 `WIRING_*` token |
| S2 | 建树后 worktree `git status --porcelain` 为空 | 保持（新增软链不得破坏） | `CASE1/2/3/7_STATUS_EMPTY=1` |
| S3 | `CREATED:<target>` 与建树退出码 | 保持（钩子失败也不改） | `CASE4_CREATED=1`、`CASE4_CREATE_RC=0` |
| S4 | 既有 `scripts/tests/*` runner 与其证据 | 保持（未触碰） | `r3` `SCOPE_VIOLATIONS=0` |
| S5 | 「worktree 里没有 `node_modules`、只能手工 `ln -s`」 | **翻转**（建树即自动软链 + 审计 token） | `r1` 全部 CASE token |

## Evidence Contract

| 行 | 命令 | 结果 | 产物 |
|---|---|---|---|
| R1 | `bash scripts/tests/test_worktree_post_create.sh r1 > docs/evidence/3024/R1-fixtures.txt` | PASS（`R1_CASES=7`、`R1_FAIL=0`、`R1_OK=1`） | `docs/evidence/3024/R1-fixtures.txt` |
| R2 | `bash scripts/tests/test_worktree_post_create.sh r2 > docs/evidence/3024/R2-static.txt` | PASS（全部 18 项 token 为期望值、`R2_OK=1`） | `docs/evidence/3024/R2-static.txt` |
| R3 | `bash scripts/tests/test_worktree_post_create.sh r3 > docs/evidence/3024/R3-scope-guard.txt` | PASS（`SCOPE_VIOLATIONS=0`、`SCOPE_PRODUCT_CODE=0`、`SCOPE_TRACKED_NODE_MODULES=0`、`SCOPE_REAL_TREE_CLEAN=1`） | `docs/evidence/3024/R3-scope-guard.txt` |
| R4 | pre-ready 门禁（见下） | PASS（summary.result=PASS、summary.fail=0） | `docs/evidence/3024/pre-ready-3024.json` |

- 逐行记录见 `docs/evidence/3024/evidence.json`（4 行、每行恰好一条、`pass=true`、`exit=0`、`negative_result` 非空）。

## G0 Golden Acceptance

| 矩阵行 | artifact | assertions |
|---|---|---|
| R1 | `docs/evidence/3024/R1-fixtures.txt` | provenance 1 行 + 7 个 `CASE<N>_RESULT=PASS` + `CASE1_RERUN_SILENT=1`、`CASE1_BROKEN_REPAIRED=1`、`CASE4_WARN_LINK_FAILED=1`、`CASE5_HINT_MISSING=1`、`CASE6_SKIP_EXISTS=1`、`CASE7_WARN_NOT_IGNORED=1`、`R1_CASES=7`、`R1_FAIL=0`、`R1_OK=1`、`RESULT: PASS` |
| R2 | `docs/evidence/3024/R2-static.txt` | `HOOK_IS_REGULAR_FILE=1`、`HOOK_IS_NOT_SYMLINK=1`、`HOOK_EXECUTABLE=1`、`HOOK_BASH4_TOKENS=0`、`HOOK_ABS_PATH_TOKENS=0`、`DEPS_LIST_ENTRIES=1`、`WIRING_*=1`、`NO_ENV_SAFE=1`、`MISSING_LIST_WARN=1`、`DEPS_BAD_ENTRY_WARN=1`、4 个 `DOC_HAS_*=1`、`R2_OK=1` |
| R3 | `docs/evidence/3024/R3-scope-guard.txt` | `SCOPE_VIOLATIONS=0`、`SCOPE_PRODUCT_CODE=0`、`SCOPE_TRACKED_NODE_MODULES=0`、`SCOPE_REAL_TREE_CLEAN=1`、`R3_OK=1` |
| R4 | `docs/evidence/3024/pre-ready-3024.json` | summary.result=PASS、summary.fail=0、P4/P6/P12/P13/P14/P17 = PASS、P5 由 #2450 承担 |

## 矩阵 n/n

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 fixture 链路 7 案例（1 单层根 / 2 深层根 / 3 含空格根 / 4 ln 失败 / 5 主树缺依赖 / 6 worktree 已有真实目录 / 7 未 gitignore） | PASS | `docs/evidence/3024/R1-fixtures.txt` |
| R2 静态可移植性 + 接线 + 文档契约（钩子为普通文件/可执行、无绝对路径与 bash4/GNU 专有写法、清单合法、worktree-create.sh 接线 token 未变、缺 env 安全退出、文档 4 条规则齐全） | PASS | `docs/evidence/3024/R2-static.txt` |
| R3 范围守卫（diff 仅限 4 个实现/文档文件 + 本单证据；无产品代码；无 node_modules 入库；真实工作树无残留） | PASS | `docs/evidence/3024/R3-scope-guard.txt` |
| R4 pre-ready 门禁（静态 + 证据 + 范围 + 门禁） | PASS | `docs/evidence/3024/pre-ready-3024.json` |

## Pre-ready gate

- 命令：`bash ~/.config/opencode/scripts/pre-ready-check.sh 3024 --summary-file docs/evidence/3024/work-summary.md --changed-files docs/evidence/3024/changed-files.txt --evidence-file docs/evidence/3024/evidence.json --report docs/evidence/3024/pre-ready-3024.json --affected-cmd "bash scripts/tests/test_worktree_post_create.sh r1"`
- 结果：**RESULT: PASS**（summary.result=PASS、summary.fail=0），报告 `docs/evidence/3024/pre-ready-3024.json`
- plan_sha256：`583c911620e05ed4a0ed2ac6eaef775b245967cb0dcde41865f2a4f5cec1d011`
- 逐项：P4（affected-cmd `r1`）/P6/P12/P13/P14/P17 = PASS；P5 由 `Gate Scope: local` + `Gate-Board: #2450`（OPEN, `type:batch`）承担；P7–P10、P15、P16 = N/A
- 说明：P13 在报告入库前会判 FAIL（artifact 未 push），入库后重跑即为 PASS；报告自身由 P14 `--exempt-path` 豁免。

## 证据真实性/持久化

- 三份 runner 产物均在仓库内（非 tmp/），首行 provenance = fix commit `8cf6b8b23`，`dirty=false`；
- 每行使用独立产物，无复用；`r3` 的干净树断言基于真实工作树（fix commit 前后红→绿实测）。

## 同类路径扫描（Check the Neighbors）

| 扫描面 | 命令 | 结果 |
|---|---|---|
| 其它仓库是否已有同名钩子实现 | `ls scripts/worktree-post-create.sh`（修前） | 无（本单新增） |
| 依赖目录清单使用方 | `grep -rn "worktree-deps.txt" .` | 仅钩子与本单 runner/文档 |
| 绝对路径字面量 | `grep -nE '\$HOME\|~\|/home/\|/tmp\|/opt/' scripts/worktree-post-create.sh` | 0 命中（`r2` 机器断言） |
| 全局脚本是否被改动 | `git status --short` / `r3` 范围守卫 | 未改（`SCOPE_VIOLATIONS=0`） |

## 已知边界（显式登记）

- 目录型 ignore 规则（frontend-pc/node_modules/）**不匹配软链**（git 把软链当文件），因此该端在不含
  等价非斜杠规则的节点上会输出 `WARN:DEPS_NOT_IGNORED:frontend-pc/node_modules` 且不建链
  （fail-closed，不脏树）。本机命中 .git/info/exclude 的非斜杠规则，故可用。若要在所有节点都建链，
  应把该规则改为非目录型（属仓库 ignore 规则调整，未纳入本单 Files）。
- `scripts/worktree-create.sh` 自身使用 `declare -A`（bash 4+），故整条 fixture 链路无法在 macOS
  bash 3.2 运行（D5 已登记）；钩子本体的 3.2 洁净性由 `r2` 静态断言把关。

## 人工/部署侧

- 无（纯仓库内钩子/文档/判据；不触达生产、无需回执）。

*Model: DeepSeek V4.1 Flash 1017 (deepseek/deepseek-flash)*
