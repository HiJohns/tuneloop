## Accepted Plan (Rev 1)

Issue: #3201 — [Task] Make two localized scripts portable to retire path localization tool
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "tooling,script-portability" --files "backend/scripts/setup_test_data.sh scripts/verify_auth_issue.py scripts/verify-3201.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness`（baseline 三项）。
> - `WARN:CHECK_UNKNOWN_TAG tooling`、`WARN:CHECK_UNKNOWN_TAG script-portability`：两个标签不在 `prompts/checks/index.tsv`，按 Decision Lock **D5** 登记，不静默忽略。
> - 其余模块未选中，按内联最小步骤执行并登记：`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：AGENTS.md `## Core Documents` 清单内的 `features.md` / `api.md` / `ui.md` / `permissions.md` / `account-lifecycle.md` / `iam.md` / weapp 与媒体文档均不涉及脚本家目录路径，本单无 `## Core Update`）、`SKIP:CHECK_NOT_SELECTED contract-check`（内联：无 API/模型/`.rpt` 结构性契约变更）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：无替代型迁移，不触碰 `database/migrations/`）、`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：无 UI 改动）、`SKIP:CHECK_NOT_SELECTED golden-acceptance`（内联：按 `verification-matrix.md` §2.2 模板写 G0）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表/执行链路任务）。
> - 本轮未执行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未创建 worktree（light 边界）。
> - **正文修正（元数据，非产品面）**：Issue 正文 `## 依赖` 原为散文行「无。与 `#3195` 无先后依赖（…）」，被 `work_deps.sh --lint-decl` 判为 `E_DEPENDENCY_PARSE`（依赖小节只允许列表项或单个 `无`/`none`/`N/A`）。本轮把该节收敛为 `无`，说明文字移入新增 `## 备注` 小节（内容不丢），随后 `plan-lint --issue 3201` 通过。

## 现状核对（只读）

| 对象 | 现状 | 位置 |
|---|---|---|
| `backend/scripts/setup_test_data.sh` 家目录字面量 | 2 处 `echo "   - /home/coder/tuneloop/backend/scripts/init_test_data.sql"` / `.go`（HEAD blob 与工作树在本节点一致） | `backend/scripts/setup_test_data.sh:118-119`（HEAD 同号行） |
| `scripts/verify_auth_issue.py` 家目录字面量 | 1 处报告输出路径 `report_file = "/home/coder/tuneloop/scripts/auth_debug_report.md"` | `scripts/verify_auth_issue.py:362`（HEAD 同号行） |
| 被引用文件是否存在 | `backend/scripts/init_test_data.sql`（3856B）、`backend/scripts/init_test_data.go`（2949B）均存在 | `backend/scripts/` |
| 现有无副作用入口 | 两者都**没有**参数解析：`setup_test_data.sh --help` 会直接跑主流程（含 `curl -X POST` 建站点）；`verify_auth_issue.py --help` 会落到 `run_basic_flow_test()` | `backend/scripts/setup_test_data.sh:11-22`、`scripts/verify_auth_issue.py:428-444` |
| 本机 filter/attributes | 本节点无 `filter.*` 配置、无 `.git/info/attributes`、无本地化 hooks（该工具只存在于维护者机器） | `git config --get-regexp '^filter\.'` 空、`.git/info/attributes` 不存在 |
| 调用方 | 仓库内无脚本/Makefile 目标调用这两个脚本；仅 `docs/archive/reports/*` 历史报告提及路径（纯文档） | grep 结果见 Input Truth |
| 既有缺陷（不在本单范围） | `verify_auth_issue.py` 引用未定义名：`BACKEND_URL`（:221/:225/:269/:297）、`FRONTEND_URL`（:393）、`test_unauthorized_access`（:329 调用，未定义） | 见 Decision Lock **D4** |

**本单要消除的三处字面量**：`backend/scripts/setup_test_data.sh:118,119`、`scripts/verify_auth_issue.py:362`——修后三者全部由「脚本自身位置」推导，工作树与 HEAD 同源，`filter.ken` 的 smudge 改写不再有任何作用对象。

## 变更设计（实现前锁定）

### D1 `backend/scripts/setup_test_data.sh`：由脚本位置推导仓库根 + 无副作用 `--help`

```bash
set -e

SCRIPT_PATH="${BASH_SOURCE[0]}"
SCRIPT_DIR="$(cd -- "$(dirname -- "$SCRIPT_PATH")" >/dev/null 2>&1 && pwd -P)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../.." >/dev/null 2>&1 && pwd -P)"

usage() {
  cat <<EOF
Usage: bash backend/scripts/setup_test_data.sh [--help]

Creates maintenance-workflow test data on the dev backend, then prints the
manual SQL alternative. Optional input: TEST_JWT_TOKEN (Bearer token used by
the site-creation call).

Referenced files (resolved from this script's own location, no hardcoded home):
  $REPO_ROOT/backend/scripts/init_test_data.sql
  $REPO_ROOT/backend/scripts/init_test_data.go
EOF
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  "") ;;
  *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
esac
```

- 结尾两行改为 `echo "   - $REPO_ROOT/backend/scripts/init_test_data.sql"` 与 `echo "   - $REPO_ROOT/backend/scripts/init_test_data.go"`；**逻辑路径不变**（仍是仓库内同一位置）。
- 只用 bash 内建 + `pwd -P`：不依赖 `$HOME`、不依赖 `git`（tarball 检出也能跑）、兼容 bash 3.2（无 `mapfile` / `${var,,}` / `realpath`）。
- `--help` 在任何网络调用之前 `exit 0`（主流程首条 `curl` 在 :12，help 分支在其上方）→ 证据可重复、无副作用。

### D2 `scripts/verify_auth_issue.py`：仓库根推导 + 无副作用 `--help`

```python
from pathlib import Path

# scripts/verify_auth_issue.py -> parents[0] == scripts/, parents[1] == repo root.
REPO_ROOT = Path(__file__).resolve().parents[1]
REPORT_PATH = REPO_ROOT / "scripts" / "auth_debug_report.md"
```

- `generate_debug_report()`：`report_file = str(REPORT_PATH)`（第 362 行唯一改动点；写出的仍是仓库内 `scripts/auth_debug_report.md`，语义不变）。
- `main()` 开头（先于 `--full` 判定）：

```python
    if len(sys.argv) > 1 and sys.argv[1] in ("-h", "--help"):
        print("Usage: python3 scripts/verify_auth_issue.py [--full]")
        print(f"Report path: {REPORT_PATH}")
        print(f"Repository root: {REPO_ROOT}")
        return
```

- 不引入新环境变量、不改 `--full` / 默认分支的判定顺序（`--full` 仍走 `generate_debug_report()`）。

### D3 为什么不选 `$HOME`

Issue 的负例要求在 `HOME=/tmp/probe-home` 下执行两个入口仍给出仓库内真实路径 —— `$HOME/tuneloop/...` 在该探针下会指向不存在的目录（`/tmp/probe-home/tuneloop`）。脚本位置推导在 HOME 被改写、在任意祖先目录、在 git worktree 下都成立，且不引入新的环境变量约定。

### D4 证据 runner（工作流基础设施，不改产品语义）

新增 `scripts/verify-3201.sh`（仓库既有范式：`scripts/verify-3193.sh` + `scripts/verify-lib.sh`，#3046）：

- `source scripts/verify-lib.sh`；每个模式先 `verify_lib_provenance 3201`、末尾 `verify_lib_finish 3201`（token 唯一源 = 本计划 `## Evidence Contract`），产物首行 `# build=… # commit=… # dirty=…`、末行 `RESULT: PASS|FAIL`。
- `r1` 用 `git grep`（工作树）与 `git show HEAD:<file>`（提交面）双面扫描；`r2`/`r3` 跑 `--help` 入口；`r4` 以 `HOME=/tmp/probe-home` 重跑两入口；`r5` 做整文件语法/编译冒烟 + runner 采纳守卫。
- 全部为秒级只读命令，无 `go`/`npm`/`make`，不占 host 重锁；`__pycache__` 不落盘（用 `compile()` 而非 `py_compile`）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 两个目标文件不再含家目录绝对路径（工作树与提交面同源），且指向的 SQL/Go 文件真实存在 | `backend/scripts/setup_test_data.sh`、`scripts/verify_auth_issue.py`、`scripts/verify-3201.sh` | `bash scripts/verify-3201.sh r1` | 修后工作树 + HEAD blob（`git grep` 与 `git show HEAD:` 双面） | portable | `SCAN_FILES=2`、`HOME_LITERAL_HITS=0`、`HEAD_BLOB_HITS=0`、`REPO_ROOT_PATH_REFS=2`、`SQL_FILE_EXISTS=1`、`GO_FILE_EXISTS=1` | `bash scripts/verify-3201.sh r1` → `docs/evidence/3201/R1-portability-scan.txt` |
| R2 `setup_test_data.sh --help` 成为无副作用入口，输出路径与本机仓库一致 | `backend/scripts/setup_test_data.sh`、`scripts/verify-3201.sh` | `bash scripts/verify-3201.sh r2`（内部执行 `bash backend/scripts/setup_test_data.sh --help`） | 新 `--help` 分支 | shell | `HELP_EXIT=0`、`HELP_SQL_PATH_IN_REPO=1`、`HELP_GO_PATH_IN_REPO=1`、`HELP_HARDCODED_HOME=0`、`HELP_NO_SIDE_EFFECT=1` | `bash scripts/verify-3201.sh r2` → `docs/evidence/3201/R2-setup-help.txt` |
| R3 `verify_auth_issue.py --help` 早退且报告目标路径落在仓库内 | `scripts/verify_auth_issue.py`、`scripts/verify-3201.sh` | `bash scripts/verify-3201.sh r3`（内部执行 `python3 scripts/verify_auth_issue.py --help`） | 新 `--help` 分支 | python3 | `PY_HELP_EXIT=0`、`PY_REPORT_PATH_IN_REPO=1`、`PY_REPORT_PATH_SUFFIX=1`、`PY_HELP_HARDCODED_HOME=0` | `bash scripts/verify-3201.sh r3` → `docs/evidence/3201/R3-verify-auth-help.txt` |
| R4 家目录被改写时两入口仍给出仓库内路径（不读 `$HOME`） | `backend/scripts/setup_test_data.sh`、`scripts/verify_auth_issue.py`、`scripts/verify-3201.sh` | `bash scripts/verify-3201.sh r4`（内部以 `HOME=/tmp/probe-home` 重跑两入口） | `HOME=/tmp/probe-home` 探针 | portable | `PROBE_BASH_IN_REPO=1`、`PROBE_PY_IN_REPO=1`、`PROBE_HOME_LEAK=0` | `bash scripts/verify-3201.sh r4` → `docs/evidence/3201/R4-home-probe.txt` |
| R5 整文件语法/编译冒烟与 runner 采纳守卫（改动不破坏未被 `--help` 覆盖的既有代码体） | `backend/scripts/setup_test_data.sh`、`scripts/verify_auth_issue.py`、`scripts/verify-3201.sh` | `bash scripts/verify-3201.sh r5`（内部 `bash -n` + `python3 -c compile` + `bash scripts/tests/test_verify_runners_use_lib.sh`） | 整文件解析 | shell + python3 | `BASH_SYNTAX_EXIT=0`、`PY_COMPILE_EXIT=0`、`RUNNER_ADOPTION_EXIT=0` | `bash scripts/verify-3201.sh r5` → `docs/evidence/3201/R5-syntax-smoke.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 修后 commit 的工作树与 `HEAD` blob：`backend/scripts/setup_test_data.sh`、`scripts/verify_auth_issue.py`；被引用文件 `backend/scripts/init_test_data.sql`、`backend/scripts/init_test_data.go` | `git grep`（工作树）+ `git show HEAD:<file>`（提交面） | `docs/evidence/3201/R1-portability-scan.txt` |
| R2 | 无参数依赖；`TEST_JWT_TOKEN` 未设置 | `bash backend/scripts/setup_test_data.sh --help` | `docs/evidence/3201/R2-setup-help.txt` |
| R3 | 无参数依赖 | `python3 scripts/verify_auth_issue.py --help` | `docs/evidence/3201/R3-verify-auth-help.txt` |
| R4 | 环境 `HOME=/tmp/probe-home`（该目录不需要存在） | 上述两个入口先后重跑 | `docs/evidence/3201/R4-home-probe.txt` |
| R5 | 修后整文件；`scripts/tests/verify-runners-allowlist.txt`（baseline_count: 252，只减不增） | `bash -n`、`python3 -c "compile(...)"`、`bash scripts/tests/test_verify_runners_use_lib.sh` | `docs/evidence/3201/R5-syntax-smoke.txt` |

### Assertions

- R1：`SCAN_FILES=2`、`HOME_LITERAL_HITS=0`、`HEAD_BLOB_HITS=0`、`REPO_ROOT_PATH_REFS=2`、`SQL_FILE_EXISTS=1`、`GO_FILE_EXISTS=1`。
  负例：任一目标文件（工作树或 HEAD blob）仍含 `/home/` 前缀（含 `/home/ken`、`/home/coder`）→ `HOME_LITERAL_HITS` 或 `HEAD_BLOB_HITS` 非 0 → 判红；`init_test_data.sql` / `.go` 任一不存在 → 判红（help 指向真实位置的前提被破坏）。
  红绿：修前 `HOME_LITERAL_HITS` 为 3（2 + 1）、`REPO_ROOT_PATH_REFS` 为 0；修后分别为 0 与 2。
- R2：`HELP_EXIT=0`、`HELP_SQL_PATH_IN_REPO=1`、`HELP_GO_PATH_IN_REPO=1`、`HELP_HARDCODED_HOME=0`、`HELP_NO_SIDE_EFFECT=1`。
  负例：`--help` 输出出现 `/home/` 字面量、或输出出现主流程标记 `Step 1: Creating service site`（证明 help 没早退、仍会 `curl -X POST`）→ 判红。
  红绿：修前该脚本无 help 分支，`HELP_NO_SIDE_EFFECT` 为 0 且输出 `Step 1`。
- R3：`PY_HELP_EXIT=0`、`PY_REPORT_PATH_IN_REPO=1`、`PY_REPORT_PATH_SUFFIX=1`、`PY_HELP_HARDCODED_HOME=0`。
  负例：`--help` 退出码非 0（如 `--help` 落回 `run_basic_flow_test()` 触发既有 `NameError`）、或报告路径不在仓库根之下、或不以 `scripts/auth_debug_report.md` 结尾 → 判红。
  红绿：修前 `python3 scripts/verify_auth_issue.py --help` 落回默认分支并在 `FRONTEND_URL`（:393）抛 `NameError` → `PY_HELP_EXIT` 非 0。
- R4：`PROBE_BASH_IN_REPO=1`、`PROBE_PY_IN_REPO=1`、`PROBE_HOME_LEAK=0`。
  负例：两个入口任一在探针下输出以 `/tmp/probe-home` 开头的路径（说明实现改读了 `$HOME`）→ `PROBE_HOME_LEAK` 非 0 → 判红。
  红绿：修前 bash 入口在探针下走主流程（无 help 分支），`PROBE_BASH_IN_REPO` 为 0。
- R5：`BASH_SYNTAX_EXIT=0`、`PY_COMPILE_EXIT=0`、`RUNNER_ADOPTION_EXIT=0`。
  负例：`bash -n` 或整文件 `compile()` 非 0（改动引入语法错误）、或 `test_verify_runners_use_lib.sh` 非 0（新 runner 未 `source scripts/verify-lib.sh`）→ 判红。
- provenance：每条产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative：产物内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` 等全量套件痕迹（P20 口径）；产物内不得出现 `/home/` 字面量。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3201.sh r1` | `docs/evidence/3201/R1-portability-scan.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等）+ 工作树与 HEAD 双面扫描计数为 0 | `SCAN_FILES=2`、`HOME_LITERAL_HITS=0`、`HEAD_BLOB_HITS=0`、`REPO_ROOT_PATH_REFS=2`、`SQL_FILE_EXISTS=1`、`GO_FILE_EXISTS=1` | 任一目标文件工作树或 HEAD blob 仍含 `/home/` 前缀，或被引用 SQL/Go 文件缺失 → FAIL | dev |
| R2 | `bash scripts/verify-3201.sh r2` | `docs/evidence/3201/R2-setup-help.txt` | exit 0 + token 值相等 + help 输出路径等于 `git rev-parse --show-toplevel` 下的真实文件 | `HELP_EXIT=0`、`HELP_SQL_PATH_IN_REPO=1`、`HELP_GO_PATH_IN_REPO=1`、`HELP_HARDCODED_HOME=0`、`HELP_NO_SIDE_EFFECT=1` | help 输出含家目录字面量，或 help 仍执行主流程（输出 `Step 1: Creating service site`）→ FAIL | dev |
| R3 | `bash scripts/verify-3201.sh r3` | `docs/evidence/3201/R3-verify-auth-help.txt` | exit 0 + token 值相等 + 报告路径以仓库根开头、以 `scripts/auth_debug_report.md` 结尾 | `PY_HELP_EXIT=0`、`PY_REPORT_PATH_IN_REPO=1`、`PY_REPORT_PATH_SUFFIX=1`、`PY_HELP_HARDCODED_HOME=0` | `--help` 非 0（落回默认分支抛既有 NameError），或报告路径落在仓库外 → FAIL | dev |
| R4 | `bash scripts/verify-3201.sh r4` | `docs/evidence/3201/R4-home-probe.txt` | exit 0 + token 值相等 + `HOME=/tmp/probe-home` 下两入口路径仍在仓库内 | `PROBE_BASH_IN_REPO=1`、`PROBE_PY_IN_REPO=1`、`PROBE_HOME_LEAK=0` | 探针下输出以 `/tmp/probe-home` 开头的路径（实现改读 `$HOME`）→ FAIL | dev |
| R5 | `bash scripts/verify-3201.sh r5` | `docs/evidence/3201/R5-syntax-smoke.txt` | exit 0 + token 值相等 + 整文件解析与 runner 采纳守卫为 0 | `BASH_SYNTAX_EXIT=0`、`PY_COMPILE_EXIT=0`、`RUNNER_ADOPTION_EXIT=0` | `bash -n` 或整文件 `compile()` 失败，或新 runner 未 source `verify-lib.sh` → FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3201/R1-portability-scan.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3201/R2-setup-help.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3201/R3-verify-auth-help.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3201/R4-home-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3201/R5-syntax-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|---|---|---|
| 目标文件提交面 | `git show HEAD:backend/scripts/setup_test_data.sh`、`git show HEAD:scripts/verify_auth_issue.py` | 家目录字面量分别在 HEAD :118/:119 与 :362（本节点 HEAD 与工作树一致） |
| 目标文件工作树 | 同路径工作树文件 | 同上三行；维护者节点因 `filter.ken` smudge 显示 `/home/ken`，提交面仍是 `/home/coder` |
| 被引用文件 | `backend/scripts/init_test_data.sql`（3856B）、`backend/scripts/init_test_data.go`（2949B） | 均存在；`--help` 必须指向这两个真实文件 |
| 调用方 | `grep -rn "setup_test_data|verify_auth_issue"`（排除 `.git/`） | 无脚本/Makefile 调用；`docs/archive/reports/*` 仅文本提及（纯文档，不消费运行时路径） |
| 本机本地化工具 | `git config --get-regexp '^filter\.'`、`.git/info/attributes`、`.git/hooks` | 本节点三者均为空/不存在 → 本单的「退役」条件只能由**提交面不含字面量**证明，不能依赖本机状态 |
| runner 范式 | `scripts/verify-lib.sh`、`scripts/verify-3193.sh`、`scripts/tests/verify-runners-allowlist.txt`（baseline_count: 252） | 新 runner 必须 `source scripts/verify-lib.sh` 且不进 allowlist；`verify-3193.sh` 同类新 runner 不在 allowlist 中，范式一致 |

**差异核对与损坏输入拒绝**

- `HOME` 语义：本单**不读** `$HOME`；`HOME=/tmp/probe-home` 探针（R4）是拒绝「用 `$HOME` 冒充可移植」的判据，该目录不需要存在。
- `/home/` 前缀是唯一判据（同时覆盖 `/home/coder`、`/home/ken`，也覆盖未来其他家目录名）：R1 对工作树与 HEAD 双面扫描，任一命中即红，禁止「本机看起来正常」放行。
- 被引用文件缺失（`init_test_data.sql` / `.go`）→ R1 判红：help 指向不存在路径与本单目标冲突，不允许以「路径写法正确」通过。
- 语法/编译失败 → R5 判红：`--help` 早退不得以 `return` 之前的语法错误或未闭合分支换取绿灯。

**工具预检（light 边界）**

- 本轮只用 `git show` / `git grep` / `grep` / `git config` / `ls` 等只读命令；未运行 `go build/test`、`npm`、`make`、pre-ready，未创建 worktree。
- 运行期入口只读且秒级（`--help`、`bash -n`、`python3 -c compile(...)`、`git grep`），不经 `heavy-run.sh`；不写 `__pycache__`（用 `compile()` 而非 `py_compile`）。
- 环境前提（本节点已核实）：`bash`、`python3` 3.12.3、`requests` 2.31.0 可导入（`verify_auth_issue.py` 顶层 `import requests`）；若某节点缺 `requests`，R3 属基础设施失败（exit 2），不得判 PASS。
- 盲区与手工步骤：脚本被符号链接调用时 `pwd -P` 解析目标目录（非目标文件），本仓库两者均非软链，故不覆盖该形态；`git grep` 只看被跟踪文件，未跟踪副本不在扫描面（本单只改被跟踪文件）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 仓库根推导口径 = **脚本自身位置**（bash `${BASH_SOURCE[0]}` + `pwd -P`，python `Path(__file__).resolve().parents[1]`），**不使用** `$HOME`、**不依赖** `git` | Architect（本计划） | Issue 负例要求 `HOME=/tmp/probe-home` 下仍指向真实仓库；`git` 依赖会让 tarball 检出不可用 | 已锁定：R4 探针守护；若 Owner 要求改按 `$HOME`，R4 期望值作废，需重出计划 |
| **D2** 新增 `scripts/verify-3201.sh` 属**工作流基础设施**（#3046 证据 runner 范式），非产品面扩面 | Architect + Owner | Issue 的「只处理 2 个文件」限定的是被本地化的产品/辅助脚本；证据 runner 与 `docs/evidence/3201/` 是审计链路的既有形态（`verify-3193.sh` 同款） | 已锁定：runner 不改两个脚本的语义，只读执行既有入口 |
| **D3** `--help` 为**新增**无副作用入口；未知参数改为 `usage + exit 2` | Architect | Issue 明确允许「等价无副作用入口」，且证据必须可确定性 exit 0 且无副作用；仓库内无调用方（Input Truth），未知参数行为变化无消费方 | 已锁定：R2 断言 help 早退（不出现 `Step 1`）；若 Owner 反对未知参数 exit 2，改为忽略但仍需保留 help 早退 |
| **D4** `verify_auth_issue.py` 既有 `NameError`（`BACKEND_URL` :221/:225/:269/:297、`FRONTEND_URL` :393、`test_unauthorized_access` :329 未定义）**不在本单修复** | Architect | 与本单「家目录可移植」无因果关系；`--help` 早退路径不经过这些分支（R3 只断言 help 与报告路径） | 记录为发现清单（见 Out of Scope）：需要时按 Issue 正文既有约定另立 sweep/缺陷单，本单不加行、不改矩阵 |
| **D5** `WARN:CHECK_UNKNOWN_TAG tooling` / `script-portability` | Architect | 两标签只标注任务域，不派生检查模块；selector 已显式告警 | 已登记（本行），不静默忽略 |
| **D6** 合并后本机 `filter.ken` / `.git/info/attributes` / 本地化 hooks / manifest 的清理由**维护者在本机执行**，不入库 | Owner（维护者） | 本节点无这些本机状态（Input Truth）；仓库侧可移植化是本单唯一可交付面 | 未执行则维护者工作树与 HEAD 仍会出现 `ken`/`coder` 差异（脏树），但不影响本单验收行 |
| **D7** 不引入新环境变量：仅保留既有可选 `TEST_JWT_TOKEN`；报告路径不新增开关 | Architect | Issue「不引入新的环境变量依赖时优先」 | 已锁定：R2/R3 不使用额外 env（除 R4 的探针 `HOME`） |

## Out of Scope

- **其他 `/home/coder` 硬编码**（沿用 Issue 正文发现清单，不扩面）：`Makefile:242` `DEBUG_DIR`、`scripts/lib-2341-env.sh`、`scripts/run-2342-migration-tests.sh`、`scripts/run-2342-replay.sh`、`scripts/run-2345-profile.sh`、`scripts/verify-2338-legacy-audit.sh`、`scripts/verify-2342-cleanup.sh`、`scripts/verify-2342-gate.sh`、`scripts/verify-2334.sh`、`docs/**` 历史报告；需要时另立 sweep 单。
- **`verify_auth_issue.py` 的既有 NameError 缺陷**（`BACKEND_URL` / `FRONTEND_URL` / `test_unauthorized_access`，见 **D4**）：本单不修、不加矩阵行；按 Issue 正文「发现清单 → 需要时另立单」处理。
- **本机本地化工具本体**：`~/.local/bin/ken-localize`、manifest、`filter.ken`、`.git/info/attributes`、hooks 的删除/改造属本机状态（**D6**），不入库。
- **`backend/uploads_prerelease` 悬空软链**：该工具不管理它，处置需单独决定。
- **`scripts/verify_auth_issue_quick.py`**：扫描未命中家目录字面量，本单不触碰。
- **无 UI / API / DB / migration / 前端 / 后端 Go 改动**：不改 `docs/spec/**` 与核心文档（无 `[Core Update Required]`）。
- **不翻转任何既有断言**：本单不新增/修改测试用例；仓库内无针对这两个脚本的既有用例（`bash -n` / `compile()` 整文件冒烟由 R5 承担）。

## Files（变更文件清单）

- `backend/scripts/setup_test_data.sh`
- `scripts/verify_auth_issue.py`
- `scripts/verify-3201.sh`
- `docs/evidence/3201/plan.md`
- `docs/evidence/3201/evidence.json`
- `docs/evidence/3201/pre-ready-3201.json`
- `docs/evidence/3201/R1-portability-scan.txt`
- `docs/evidence/3201/R2-setup-help.txt`
- `docs/evidence/3201/R3-verify-auth-help.txt`
- `docs/evidence/3201/R4-home-probe.txt`
- `docs/evidence/3201/R5-syntax-smoke.txt`

### Workload

- Size: S
- Basis: 2 个目标脚本的字面量替换 + 1 个 `--help` 分支（各 1 处）+ 1 个证据 runner（工作流基础设施，5 行模式）+ 5 条证据行；无 migration / 无 schema / 无路由 / 无前端 / 无后端起服改动；无既有断言翻转
- Confidence: high

## Dependencies

无

*Model: deepseek-flash*

