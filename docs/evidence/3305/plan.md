## Accepted Plan (Rev 1)

Issue: #3305 — [Phase 1A] 静态门禁接入 make release/CI，生产拒绝 --warn-only
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "ops,shell,release" --files "Makefile,scripts/release-data-gate.sh,scripts/tests/test_release_data_gate.sh,scripts/verify-3305.sh,docs/ops/release-checklist.md,docs/ops/release-data-migration.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`。
> - selector 输出 `WARN:CHECK_UNKNOWN_TAG ops` / `shell` / `release`：`prompts/checks/index.tsv` 没有「ops 脚本 / 发布门禁」标签。本单按 **`golden-acceptance` 内容触发**手工执行，断言写入 `## G0 Golden Acceptance`；`contract-check` / `external-api-check` 由 selector 选中但**本单无 API 契约面**（只改 Makefile + shell 门禁 + 文档），按「已读、无适用行」处理（D6）。
> - light 边界：本轮只读 `gh` / `git show` / `grep` / `sed` / `ls`；未运行 `go build/test`、`npm`、`make release`、全量 pre-ready，未创建 worktree。仅对**已抽出的门禁脚本**在 `tmp/` fixture 仓库做了 dry-run（见 §Input Truth），不触发部署。

## 现状核对（只读，2026-12-11）

| 事实 | 位置 | 说明 |
|---|---|---|
| 门禁脚本与模板只在设计分支，未合入 `develop` | `git ls-remote origin refs/heads/feat/release-data-migration-check` = `6a0385cb8`；`ls scripts/release-data-migration-check.sh` → 不存在 | 本单 `Depends on: #3304`；`/work` 起手核对 #3304 为 `done\|ready`，否则 HOLD（D8） |
| `make release` 现状＝构建 + 真实部署 | `Makefile:189` `release: clean-prerelease`；`Makefile:228-234` `cp ~/test.zip` → Seafile → `ssh cadenza ~/download.sh` | 门禁必须是 `release` 的**第一个前置**（打包/部署前中止）；测试**禁止**调用 `make release`（会真实部署到预生产） |
| 生产提升在 cadenza 执行，无 git 仓库 | `scripts/cadenza/release.sh:1-58`（`/opt/flow/release.sh` 主机副本） | 基于 `git diff` 的静态门禁**无法**在 cadenza 上运行 → 生产拒绝必须落在仓库侧生产入口（D1） |
| 门禁脚本 CLI 已具备 `--repo`/`--base`/`--head`/`--manifest`/`--contract`/`--warn-only` | `git show 6a0385cb8:scripts/release-data-migration-check.sh`（436 行） | `--repo` 让测试可指向 fixture 仓库，无需真实发布历史 |
| 门禁三形态实测（本轮 fixture dry-run） | `tmp/3305-fixture`（详见 §Input Truth） | DML 缺合同 → `RESULT: FAIL` rc=1；`--warn-only` → `RESULT: WARN` rc=0；无变更 → `RESULT: PASS` rc=0 |
| 失败输出已含缺失文件与错误码 | 同上实测输出：`MANIFEST=missing`、`CONTRACT=missing`、`E_DATA_MIGRATION_MANIFEST_MISSING`、`E_DATA_CONTRACT_MISSING` | 入口只需补「修复命令」提示，不重复判定 |
| 设计文档自述两条缺口正是本单范围 | `git show 6a0385cb8:docs/ops/release-data-migration.md` §9.4 L416-417 | 「尚未接入 `make release`/CI」「生产 `--warn-only` 尚未机器拒绝」→ 本单关闭这两条 |
| 发布清单目前只有手工命令 | `git show 6a0385cb8:docs/ops/release-checklist.md`（§3.4 手工 `bash scripts/release-data-migration-check.sh` + §4.0 两条 bullet） | 需改为「发布入口已强制 + 生产机器拒绝」 |
| 仓库无 CI | `ls .github/workflows` → 不存在 | 「CI」不新建 workflow：`scripts/release-data-gate.sh` 为可直调入口（`--env production`），另立 Issue 才接 GitHub Actions |
| `RELEASE_ENV` / `WARN_ONLY` 无既有占用 | `grep -rn "RELEASE_ENV\|WARN_ONLY" --include=*.sh --include=Makefile .` → 仅 `tmp/` 下其它 Issue 计划命中 | 新变量无冲突 |

## 变更设计

### D-1 新增 `scripts/release-data-gate.sh`（发布入口，唯一判定点）

职责：解析 `--env`（`prerelease|production`）与 `--warn-only`（flag / `WARN_ONLY=1` 环境变量），**先做策略判定，再调用** `scripts/release-data-migration-check.sh`。

```bash
#!/usr/bin/env bash
# =============================================================================
# scripts/release-data-gate.sh — release entry for the data-migration gate (#3305)
#
# 用法：
#   bash scripts/release-data-gate.sh [--env prerelease|production] [--warn-only]
#        [--base REF] [--head REF] [--manifest FILE] [--contract FILE] [--repo DIR]
#
# 规则：
#   * 非生产（prerelease）允许 --warn-only / WARN_ONLY=1（结果 WARN，exit 0）；
#   * 生产（production）传入 --warn-only / WARN_ONLY=1 → 机器拒绝，exit 2，且不执行门禁；
#   * 未识别 env、非 0/1 的 WARN_ONLY、门禁脚本缺失、base ref 缺失 → exit 2（fail-closed）。
#
# 输出：GATE_ENV / GATE_WARN_ONLY / （WARN_ONLY_ACTIVE|WARN_ONLY_REFUSED）
#       + 门禁原始输出（含 RESULT: PASS|WARN|FAIL）+ GATE_RESULT / GATE_EXIT
# Exit: 0 pass（非生产 WARN 也算通过），1 门禁 FAIL，2 usage/策略/基础设施错误。
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
CHECK="$SCRIPT_DIR/release-data-migration-check.sh"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd -P)"

ENV_NAME="${RELEASE_ENV:-prerelease}"
WARN_ONLY_FLAG="${WARN_ONLY:-0}"
BASE="origin/main"; HEAD_REF="HEAD"; MANIFEST=""; CONTRACT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --env) ENV_NAME="${2:-}"; shift 2 || exit 2 ;;
    --warn-only) WARN_ONLY_FLAG=1; shift ;;
    --base) BASE="${2:-}"; shift 2 || exit 2 ;;
    --head) HEAD_REF="${2:-}"; shift 2 || exit 2 ;;
    --manifest) MANIFEST="${2:-}"; shift 2 || exit 2 ;;
    --contract) CONTRACT="${2:-}"; shift 2 || exit 2 ;;
    --repo) REPO_DIR="${2:-}"; shift 2 || exit 2 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; exit 2 ;;
  esac
done

case "$ENV_NAME" in
  production|prod) ENV_NAME=production ;;
  prerelease|pre|staging|nonprod|dev|development) ENV_NAME=prerelease ;;
  *) echo "ERROR:E_RELEASE_ENV_INVALID:$ENV_NAME (expect prerelease|production)"
     echo "GATE_ENV=$ENV_NAME"; echo "GATE_RESULT=INVALID_ENV"; echo "GATE_EXIT=2"; exit 2 ;;
esac
case "$WARN_ONLY_FLAG" in
  1|true|TRUE|yes|YES) WARN_ONLY_FLAG=1 ;;
  0|false|FALSE|no|NO|"") WARN_ONLY_FLAG=0 ;;
  *) echo "ERROR:E_WARN_ONLY_INVALID:$WARN_ONLY_FLAG (expect 0|1)"
     echo "GATE_RESULT=INVALID_WARN_ONLY"; echo "GATE_EXIT=2"; exit 2 ;;
esac

echo "GATE_ENV=$ENV_NAME"
echo "GATE_WARN_ONLY=$WARN_ONLY_FLAG"

if [ "$ENV_NAME" = "production" ] && [ "$WARN_ONLY_FLAG" = "1" ]; then
  echo "ERROR:E_PRODUCTION_WARN_ONLY_REFUSED: production release entry must not use --warn-only or WARN_ONLY=1"
  echo "FIX: 生产发布必须补齐 data-migration.md + data-migrations.yaml（docs/ops/release-data-migration.md §9）"
  echo "WARN_ONLY_REFUSED=1"
  echo "GATE_RESULT=REFUSED"
  echo "GATE_EXIT=2"
  exit 2
fi
[ "$WARN_ONLY_FLAG" = "1" ] && echo "WARN_ONLY_ACTIVE=1"

if [ ! -f "$CHECK" ]; then
  echo "ERROR:E_GATE_SCRIPT_MISSING:scripts/release-data-migration-check.sh (depends on #3304)"
  echo "GATE_RESULT=INFRA"; echo "GATE_EXIT=2"; exit 2
fi

args=(--repo "$REPO_DIR" --base "$BASE" --head "$HEAD_REF")
[ -n "$MANIFEST" ] && args+=(--manifest "$MANIFEST")
[ -n "$CONTRACT" ] && args+=(--contract "$CONTRACT")
[ "$WARN_ONLY_FLAG" = "1" ] && args+=(--warn-only)

out="$(bash "$CHECK" "${args[@]}" 2>&1)"; rc=$?
printf '%s\n' "$out"
result="$(printf '%s\n' "$out" | sed -n 's/^RESULT: //p' | tail -1)"
echo "GATE_RESULT=${result:-UNKNOWN}"
echo "GATE_EXIT=$rc"

if [ "$rc" -ne 0 ]; then
  VERSION="$(tr -d '[:space:]' < "$REPO_DIR/VERSION" 2>/dev/null || true)"
  REL_DIR="docs/ops/releases/${VERSION:-<VERSION>}"
  printf '%s\n' \
    "==========================================" \
    "FIX: 发布数据变更静态门禁未通过（逐条修上面的 E_* 行）" \
    "  1) 缺清单/合同（MANIFEST=missing / CONTRACT=missing）：" \
    "     mkdir -p $REL_DIR" \
    "     cp docs/ops/releases/_template/data-migration.md $REL_DIR/data-migration.md" \
    "     cp docs/ops/releases/_template/data-migrations.yaml $REL_DIR/data-migrations.yaml" \
    "  2) base ref 不存在（ERROR: base ref not found）：git fetch origin --prune" \
    "  3) DML 未登记：legacy_schema_dml: true + migration_file / checksum / data_version / verification / recovery" \
    "  4) 复跑：make release-preflight    （生产提升前：make release-prod-preflight）" \
    "  规则：docs/ops/release-data-migration.md §9"
fi
exit "$rc"
```

要点（Review 期逐条核）：

1. 策略判定**先于**门禁执行：生产 + warn-only 的拒绝路径不得出现任何 `RESULT:` 行（`R2_NO_GATE_RUN=1`）。
2. flag 与 `WARN_ONLY=1` 环境变量走**同一**判定（不接受「环境变量绕过」）。
3. 未识别 env / 非法 `WARN_ONLY` / 缺门禁脚本 → exit 2，禁止降级为 PASS/WARN（fail-closed）。
4. 只做入口与提示，**不重写**门禁判定（D7）；失败码原样透传（1）。
5. 修复提示同时覆盖「缺文件」与「缺字段」，并给出可复制的 `cp` 与复跑命令（验收第 4 条）。

### D-2 `Makefile`：`release` 的第一个前置 = `release-preflight`

在 `TIMESTAMP/VERSION/...` 变量块之后新增（约 `Makefile:180` 附近）：

```make
# 发布数据变更静态门禁（#3305）：release 的第一个前置；失败即中止打包与部署。
RELEASE_ENV ?= prerelease
WARN_ONLY ?= 0
RELEASE_BASE ?= origin/main
RELEASE_HEAD ?= HEAD
RELEASE_GATE ?= $(CURDIR)/scripts/release-data-gate.sh

.PHONY: release-preflight release-prod-preflight
release-preflight:
	@echo "== 发布数据变更静态门禁（#3305）env=$(RELEASE_ENV) warn_only=$(WARN_ONLY) =="
	@bash "$(RELEASE_GATE)" --repo "$(CURDIR)" --env "$(RELEASE_ENV)" \
	  --base "$(RELEASE_BASE)" --head "$(RELEASE_HEAD)" \
	  $(if $(filter 1,$(WARN_ONLY)),--warn-only,)

# 生产提升前的入口：env 固定 production（WARN_ONLY 仍透传，由 wrapper 机器拒绝）
release-prod-preflight:
	@$(MAKE) --no-print-directory release-preflight RELEASE_ENV=production RELEASE_GATE="$(RELEASE_GATE)"
```

并把 `Makefile:189` 的 `release: clean-prerelease` 改为 `release: release-preflight clean-prerelease`，`Makefile:177` 的 `.PHONY` 列表补 `release-preflight release-prod-preflight`。

要点：

1. 门禁是 `release` 的**第一个**前置（`make -n release` 中门禁命令行早于首个构建命令行）。
2. Makefile 不重复写拒绝判定（D4）：只转发 `--env` / `--warn-only`，判定唯一在 wrapper。
3. `RELEASE_GATE` 可覆盖（测试用绝对路径指向真实 wrapper，fixture 仓库无需脚本副本）。
4. 默认 `RELEASE_ENV=prerelease`；生产前必须显式 `RELEASE_ENV=production` / `make release-prod-preflight`（D3）。

### D-3 新增 `scripts/tests/test_release_data_gate.sh`（red/green，四模式）

fixture（`$ROOT/tmp/` 下 `mktemp -d`，退出清理）：

- `repo`：`git init` → 提交 `backend/database/migrations/001_base.up.sql`（`CREATE TABLE`）记为 `BASE` → 提交 `002_data.up.sql`（`UPDATE base SET name='x' WHERE name IS NULL;`）；无 `VERSION`、无 `docs/ops/releases/*`（默认 manifest/contract 指向 `_template` → 必缺）。
- `clean`：同 base 提交，无后续提交（`BASE..HEAD` 空 diff）。
- 每个模式打印以 `NAME=<int>` 形式的 token（供 runner 采集），末行 `RESULT=PASS|FAIL`。

模式与断言：

| 模式 | 场景 | 断言 |
|---|---|---|
| `r1` | `gate --repo repo --base BASE --head HEAD` | rc=1；输出含 `RESULT: FAIL`、`MANIFEST=missing`、`CONTRACT=missing`、`FIX:` 与 `cp docs/ops/releases/_template/data-migration.md`；**对照** `gate --repo clean --base BASE --head HEAD` rc=0（证明失败由 DML 引起，不是恒红） |
| `r2` | `--env production --warn-only`、`WARN_ONLY=1 --env production`、`--env production`（无 warn）、`--env staging-typo` | 前两者 rc=2 + `E_PRODUCTION_WARN_ONLY_REFUSED` + 无 `RESULT:` 行；第三者 rc=1 + `RESULT: FAIL`（生产仍实际校验）；第四者 rc=2 + `E_RELEASE_ENV_INVALID` |
| `r3` | `--env prerelease --warn-only`、同 fixture 无 flag、`RELEASE_ENV=prerelease WARN_ONLY=1` | rc=0 + `RESULT: WARN` + `WARN_ONLY_ACTIVE=1` 且无 `WARN_ONLY_REFUSED`；无 flag rc=1；环境变量路径 rc=0 |
| `r4` | Makefile 接线 | `grep -qE '^release: release-preflight'`；`grep -q 'release-prod-preflight'`；`make -n release` 中 `release-data-gate.sh` 行号 < 首个 `npm run build` 行号；fixture `make -C repo -f $ROOT/Makefile release-preflight RELEASE_GATE=$ROOT/scripts/release-data-gate.sh RELEASE_BASE=BASE RELEASE_HEAD=HEAD` 非 0；`make -C $ROOT release-preflight RELEASE_ENV=production WARN_ONLY=1` 非 0 且输出含 `E_PRODUCTION_WARN_ONLY_REFUSED` |

约束：测试**不得**调用 `make release`（真实部署）；`r4` 只跑 `release-preflight` / `make -n`。

### D-4 新增 `scripts/verify-3305.sh`（证据 runner）

`source scripts/verify-lib.sh`、首行 `verify_lib_provenance 3305`、末行 `verify_lib_finish 3305`；模式 `r1|r2|r3|r4|r5`，各自只写自己的产物；token 唯一源 = 本计划 `## Evidence Contract`（`r1–r4` 从测试脚本输出采集，`r5` 由静态 `grep -c` 计算）。

### D-5 文档同步（发布清单 + 设计文档）

`docs/ops/release-checklist.md`（基于 #3304 合入后的版本）：

- §1 构建：新增一条「`make release` 已内置 `release-preflight` 静态门禁；失败即中止打包与部署（非生产过渡期可 `WARN_ONLY=1 make release`）」。
- §3.4 bash 块中手工门禁两行 → 改为 `make release-preflight`（手工复核入口）与 `make release-preflight RELEASE_ENV=production`（生产提升前）。
- §4.0 第 2 条 bullet → 「静态门禁由 `make release` 强制执行；生产提升前须 `make release-prod-preflight` PASS」。
- §4.0 `--warn-only` bullet → 「`WARN_ONLY=1` 仅限非生产；生产入口机器拒绝（`E_PRODUCTION_WARN_ONLY_REFUSED`，exit 2）」。

`docs/ops/release-data-migration.md`：

- §9.2 增一条规则：发布入口机器拒绝（`make release-preflight` 默认执行；`RELEASE_ENV=production` 下 `--warn-only` / `WARN_ONLY=1` → exit 2）。
- §9.4 删除两条过期缺口（「尚未接入 `make release`/CI」「生产 `--warn-only` 尚未机器拒绝」），替换为「**已接入发布入口（#3305）**」与「**生产 `--warn-only` 已机器拒绝（#3305）**」；保留 main 历史债（#3306）与测试缺口（#3307）。
- §9.4 测试缺口条目中删去「生产 `--warn-only` 拒绝」（已由本单覆盖），其余保留。
- 新增 §9.5「发布入口（#3305）」：入口表（target / env / 允许 warn-only / 失败语义）+ 退出码表 + CI 直调示例。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 DML 缺合同在发布入口被阻断（含对照自证） | `scripts/release-data-gate.sh`、`scripts/tests/test_release_data_gate.sh` | `bash scripts/verify-3305.sh r1` | fixture `repo`：`BASE..HEAD` 新增 `UPDATE` DML，无 `data-migration.md`/`data-migrations.yaml`；对照 fixture `clean`：无迁移变更 | linux/bash（fixture 仓库，无 DB/无网络） | 主例 exit 1、`RESULT: FAIL`、`MANIFEST=missing`、`CONTRACT=missing`、`FIX:` 含 `cp docs/ops/releases/_template/data-migration.md`；对照 exit 0（`RESULT: PASS`） | `docs/evidence/3305/R1-gate-blocks.txt` |
| R2 生产入口机器拒绝 `--warn-only`（flag 与环境变量同判、且不执行门禁） | `scripts/release-data-gate.sh` | `bash scripts/verify-3305.sh r2` | `--env production --warn-only`；`WARN_ONLY=1 --env production`；`--env production`（无 warn）；`--env staging-typo` | linux/bash | 前两者 exit 2 + `E_PRODUCTION_WARN_ONLY_REFUSED` + 输出无 `RESULT:`；第三者 exit 1 + `RESULT: FAIL`；第四者 exit 2 + `E_RELEASE_ENV_INVALID` | `docs/evidence/3305/R2-production-refusal.txt` |
| R3 非生产 `WARN_ONLY=1` 按预期通过（无 flag 仍 FAIL，证明是 warn-only 翻转） | `scripts/release-data-gate.sh` | `bash scripts/verify-3305.sh r3` | 同一 DML fixture：`--env prerelease --warn-only`；同 fixture 无 flag；`RELEASE_ENV=prerelease WARN_ONLY=1` | linux/bash | warn-only 两路径 exit 0 + `RESULT: WARN` + `WARN_ONLY_ACTIVE=1` 且无 `WARN_ONLY_REFUSED`；无 flag exit 1 | `docs/evidence/3305/R3-nonprod-warn-only.txt` |
| R4 `make release` 接线：门禁先于构建；生产 target 拒绝 | `Makefile` | `bash scripts/verify-3305.sh r4` | `release: release-preflight` + `make -n release` + fixture `make … release-preflight` + `make release-preflight RELEASE_ENV=production WARN_ONLY=1` | linux/bash | 门禁命令行早于首个 `npm run build`；fixture 走 make 时 DML 缺合同 → make 非 0；生产 + `WARN_ONLY=1` → make 非 0 且含 `E_PRODUCTION_WARN_ONLY_REFUSED` | `docs/evidence/3305/R4-make-wiring.txt` |
| R5 发布清单与设计文档口径同步（旧缺口清零） | `docs/ops/release-checklist.md`、`docs/ops/release-data-migration.md` | `bash scripts/verify-3305.sh r5` | 修后文档（#3304 合入后的 §1/§3.4/§4.0 与 §9.2/§9.4/§9.5） | 文档静态断言 | 清单含 `make release-preflight`、`RELEASE_ENV=production`、`WARN_ONLY=1`、`E_PRODUCTION_WARN_ONLY_REFUSED`；设计文档含 `scripts/release-data-gate.sh` 与 `已接入`，且 `尚未接入`/`尚未机器拒绝` 计数为 0 | `docs/evidence/3305/R5-docs.txt` |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3305.sh r1 > docs/evidence/3305/R1-gate-blocks.txt` | `docs/evidence/3305/R1-gate-blocks.txt` | exit 0；首行 provenance；含 `R1_EXIT=1`、`R1_RESULT_FAIL=1`、`R1_MANIFEST_MISSING=1`、`R1_CONTRACT_MISSING=1`、`R1_FIX_HINT=1`、`R1_CONTROL_PASS=1`；末行 `RESULT: PASS` | 6 个 token 全为 1 | wrapper 未以门禁 rc 退出（恒 0）→ `R1_EXIT` 变 0；门禁未执行（只打提示）→ `R1_RESULT_FAIL` 变 0；修复提示缺 `cp …/_template/data-migration.md` → `R1_FIX_HINT` 变 0；对照 fixture 也失败（门禁恒红）→ `R1_CONTROL_PASS` 变 0 | dev |
| R2 | `bash scripts/verify-3305.sh r2 > docs/evidence/3305/R2-production-refusal.txt` | `docs/evidence/3305/R2-production-refusal.txt` | exit 0；首行 provenance；含 `R2_FLAG_RC=2`、`R2_ENV_RC=2`、`R2_REFUSAL_TOKEN=1`、`R2_NO_GATE_RUN=1`、`R2_PROD_STILL_ENFORCES=1`、`R2_BAD_ENV_RC=2`；末行 `RESULT: PASS` | `R2_FLAG_RC=2`、`R2_ENV_RC=2`、`R2_REFUSAL_TOKEN=1`、`R2_NO_GATE_RUN=1`、`R2_PROD_STILL_ENFORCES=1`、`R2_BAD_ENV_RC=2` | 只检查 flag、环境变量被放行 → `R2_ENV_RC` 变 0；拒绝路径仍调用门禁（输出出现 `RESULT:`）→ `R2_NO_GATE_RUN` 变 0；生产无 warn 时也拒绝执行门禁 → `R2_PROD_STILL_ENFORCES` 变 0；未识别 env 被默认成 prerelease → `R2_BAD_ENV_RC` 变 0 | dev |
| R3 | `bash scripts/verify-3305.sh r3 > docs/evidence/3305/R3-nonprod-warn-only.txt` | `docs/evidence/3305/R3-nonprod-warn-only.txt` | exit 0；首行 provenance；含 `R3_RC=0`、`R3_RESULT_WARN=1`、`R3_WARN_ONLY_ACTIVE=1`、`R3_NO_WARN_RC=1`、`R3_ENV_PATH_RC=0`；末行 `RESULT: PASS` | `R3_RC=0`、`R3_RESULT_WARN=1`、`R3_WARN_ONLY_ACTIVE=1`、`R3_NO_WARN_RC=1`、`R3_ENV_PATH_RC=0` | warn-only 路径仍 exit 1 → `R3_RC` 变 1；未打印 `WARN_ONLY_ACTIVE`（静默吞掉）→ 该 token 变 0；无 flag 也 exit 0（warn-only 未被真正区分）→ `R3_NO_WARN_RC` 变 0；`WARN_ONLY=1` 环境变量路径被忽略 → `R3_ENV_PATH_RC` 变 1 | dev |
| R4 | `bash scripts/verify-3305.sh r4 > docs/evidence/3305/R4-make-wiring.txt` | `docs/evidence/3305/R4-make-wiring.txt` | exit 0；首行 provenance；含 `R4_WIRING=1`、`R4_PROD_TARGET=1`、`R4_ORDER=1`、`R4_FIXTURE_MAKE_NONZERO=1`、`R4_PROD_MAKE_NONZERO=1`、`R4_PROD_REFUSAL_TOKEN=1`；末行 `RESULT: PASS` | 6 个 token 全为 1 | `release` 未依赖 `release-preflight` → `R4_WIRING` 变 0；无 `release-prod-preflight` → `R4_PROD_TARGET` 变 0；门禁排在构建之后 → `R4_ORDER` 变 0；fixture 走 make 仍成功（门禁未接线）→ `R4_FIXTURE_MAKE_NONZERO` 变 0；生产 + `WARN_ONLY=1` 被 make 放行 → `R4_PROD_MAKE_NONZERO`/`R4_PROD_REFUSAL_TOKEN` 变 0 | dev |
| R5 | `bash scripts/verify-3305.sh r5 > docs/evidence/3305/R5-docs.txt` | `docs/evidence/3305/R5-docs.txt` | exit 0；首行 provenance；含 `R5_CHECKLIST_TARGET=1`、`R5_CHECKLIST_PROD=1`、`R5_CHECKLIST_WARN_ONLY=1`、`R5_DESIGN_ENTRY=1`、`R5_DESIGN_BOUNDARY=1`；末行 `RESULT: PASS` | 5 个 token 全为 1 | 清单未写 `make release-preflight` → `R5_CHECKLIST_TARGET` 变 0；未写 `RELEASE_ENV=production` → `R5_CHECKLIST_PROD` 变 0；未写 `WARN_ONLY=1`/`E_PRODUCTION_WARN_ONLY_REFUSED` → `R5_CHECKLIST_WARN_ONLY` 变 0；设计文档未写入口脚本 → `R5_DESIGN_ENTRY` 变 0；旧口径 `尚未接入`/`尚未机器拒绝` 仍在 → `R5_DESIGN_BOUNDARY` 变 0 | dev |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `tmp/` 下 `repo`：`001_base.up.sql`（`CREATE TABLE IF NOT EXISTS base (id uuid PRIMARY KEY);`）→ `BASE`；`002_data.up.sql`（`UPDATE base SET name = 'x' WHERE name IS NULL;`）→ `HEAD`；无 `VERSION`、无 `docs/ops/releases/*`。`clean`：同 `BASE`，`HEAD=BASE` | `bash scripts/release-data-gate.sh --repo <fixture> --base <BASE> --head HEAD`（包装于 `scripts/verify-3305.sh r1`） | `docs/evidence/3305/R1-gate-blocks.txt` |
| R2 | 同一 `repo` fixture；四组参数（flag / 环境变量 / 无 warn / 非法 env） | `bash scripts/release-data-gate.sh --env production --warn-only`（及 `WARN_ONLY=1` 环境变量路径） | `docs/evidence/3305/R2-production-refusal.txt` |
| R3 | 同一 `repo` fixture；`--env prerelease --warn-only` / 无 flag / `WARN_ONLY=1` 环境变量 | `bash scripts/release-data-gate.sh --env prerelease --warn-only` | `docs/evidence/3305/R3-nonprod-warn-only.txt` |
| R4 | 真实 `Makefile` @ fix commit；fixture `repo` 作为 `make -C` 目标（`RELEASE_GATE` 指向真实 wrapper） | `make release-preflight`（`RELEASE_ENV=production WARN_ONLY=1` 为拒绝样例） | `docs/evidence/3305/R4-make-wiring.txt` |
| R5 | fix commit 的 `docs/ops/release-checklist.md` 与 `docs/ops/release-data-migration.md`（基于 #3304 合入后版本） | `bash scripts/verify-3305.sh r5`（纯 `grep -c`，无 DB/网络） | `docs/evidence/3305/R5-docs.txt` |

### Assertions

- **headers**：每份产物首行严格为 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3305`）。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3305` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**：先 `r5 → r4 → r3 → r2 → r1`，再按任意顺序重跑一遍即全绿；中间态 `RESULT: FAIL` 属预期（兄弟产物尚未落盘）。
- **归属**：阻断语义只由 R1（含对照）；生产拒绝只由 R2；非生产放行只由 R3；make 接线只由 R4；文档口径只由 R5。禁止用「脚本能跑」「文档写了」替代 R1/R2 的行为断言。
- **退出码边界**：`make` 在 recipe 失败时返回 2（非 recipe 的 exit code）→ R4 只断言「非 0」(`_NONZERO=1`) 并额外断言拒绝 token 出现，不断言具体码。
- **negative（全局）**：产物不得出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 `go test` 行（本单零 Go 面；全量 gate 归父/批次）。R2 产物必须**不含** `RESULT:` 行（拒绝发生在门禁执行前）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3305/R1-gate-blocks.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3305/R2-production-refusal.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3305/R3-nonprod-warn-only.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3305/R4-make-wiring.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3305/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3305/pre-ready-3305.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：设计口径 `docs/ops/release-data-migration.md` §9/§9.4（#3304 合入后）；门禁 CLI = `scripts/release-data-migration-check.sh`（#3304）；发布入口 = `Makefile` 的 `release` 目标（`Makefile:189`）与 `scripts/cadenza/release.sh`；发布清单 = `docs/ops/release-checklist.md`。
- **差异核对**：
  1. 设计分支（`6a0385cb8`）有脚本/模板/文档，`develop` 没有 → 本单 `Depends on: #3304`（D8）。
  2. 设计 §9.4 自述的两条缺口 = 本单两条验收（接入 `make release`、生产机器拒绝 `--warn-only`）。
  3. 设计 §9.4「测试缺口」中「生产 `--warn-only` 拒绝」由本单关闭；其余（checksum/重名/依赖环等）仍属 #3307，不在本单扩面。
  4. 发布清单（#3304 版本）只有手工 `bash scripts/release-data-migration-check.sh …` 命令 → 需改为入口级描述。
- **工具 dry-run（本轮实测，read-only；未触部署）**：
  - `git show 6a0385cb8:scripts/release-data-migration-check.sh` → 436 行；支持 `--repo/--base/--head/--manifest/--contract/--warn-only/--json`；默认 manifest/contract = `docs/ops/releases/$(cat VERSION)/…`。
  - 抽出脚本到 `tmp/rdm-check.sh`，在 `tmp/3305-fixture`（`git init` + `001_base.up.sql` + `002_data.up.sql`）实测：
    - DML 缺合同 → `MANIFEST=missing` / `CONTRACT=missing` / `E_DATA_MIGRATION_MANIFEST_MISSING` / `E_DATA_CONTRACT_MISSING` / `RESULT: FAIL`，rc=1；
    - 同 fixture `--warn-only` → `RESULT: WARN`，rc=0；
    - `BASE=HEAD` → `MIGRATION_FILES=0` / `RESULT: PASS`，rc=0。
  - `python3 -c "import yaml"` → `6.0.1`（缺 PyYAML 时门禁 exit 2；wrapper 视为 infra 错误，fail-closed，不降级）。
- **盲区与替代**：
  1. 静态门禁只扫 `backend/database/migrations/*.up.sql` 的 DML 关键字；Go/Shell 内 DML、`--migrate-*` 链外入口不在覆盖内（设计 §9.1 明示）→ 本单不扩面（#3307）。
  2. `make release` 会真实部署 → 测试只用 `release-preflight` / `make -n release`，`make release` 在 `## Out of Scope` 显式禁止。
  3. cadenza 上无 git 仓库 → `scripts/cadenza/release.sh` 不能跑静态门禁；生产拒绝落在仓库侧 target（D1），cadenza 侧只留 SOP 要求。
  4. 仓库无 CI → 不新建 workflow；`scripts/release-data-gate.sh --env production` 即 CI 可直调入口。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 **生产入口定义** = `make release-prod-preflight` / `scripts/release-data-gate.sh --env production`（仓库侧唯一可执行 git 门禁的入口）；cadenza 的 `release.sh` 不承载 | architect | Owner 未反对 | 若要求 cadenza 侧硬拒绝 → 需另立 Issue（需发布包携带门禁结论），本单不静默扩张 |
| D2 **fail-closed**：缺 PyYAML / base ref 缺失 / 未识别 env / 非法 `WARN_ONLY` 一律 exit 2，禁止降级 WARN/PASS | architect | — | 阻塞实现（失败语义必须唯一） |
| D3 `make release` 默认 `RELEASE_ENV=prerelease`；生产前必须显式 `RELEASE_ENV=production` 或 `make release-prod-preflight` | architect | — | 阻塞实现（默认值不得把生产放行） |
| D4 拒绝判定唯一在 wrapper；Makefile 只转发，不写第二份判断 | architect | — | 阻塞实现（双层判定会漂移） |
| D5 **与 #3306 的时序**：#3306 落地前，含历史 DML 的发布链路会被门禁 FAIL；过渡期只能 `WARN_ONLY=1 make release`（非生产），生产提升前必须先完成 #3306 历史基线清单 | owner/architect | #3306 完成 | 记录 RISK：发布节奏由 Owner 控制，不得为此放宽门禁 |
| D6 `WARN:CHECK_UNKNOWN_TAG ops,shell,release`：`prompts/checks/index.tsv` 无对应标签；本单无 UI/API/Go 面 → 不新增标签，按 `golden-acceptance` + `verification-matrix` 内容触发执行 | architect | — | 记录在 `### Workload`，不静默忽略 |
| D7 不修改 `scripts/release-data-migration-check.sh` 的判定规则（归 #3304/#3307）；本单只做入口、拒绝与文档 | architect | — | 发现规则缺陷 → `root_cause: plan_gap` 升级，不就地改规则 |
| D8 `Depends on: #3304`：`/work` 起手核对 #3304 为 `done\|ready` 且 `scripts/release-data-migration-check.sh` 存在；否则 `holdon.sh hold 3305 --self-block --deps 3304` | dev | #3304 合入 develop | HOLD（禁止先写入口再等脚本） |

## Out of Scope

- 不实现 Phase 1B 运行时能力（`definitions/runs/batches` DDL、`migrate-data` 执行器、Required Set 运行时校验）→ #3308–#3312。
- 不补 `1.0.130` main 历史基线清单 → #3306（D5 已锁定时序）。
- 不扩充门禁规则/边界测试（checksum 不一致、重名、依赖环、`schema_embedded` 交叉校验）→ #3307。
- 不修改 `scripts/cadenza/release.sh` / `deploy.sh`（cadenza 主机副本 + 无 git 仓库；生产拒绝由仓库侧 target 承担）。
- 不新增 GitHub Actions workflow（仓库当前无 CI；接 CI 需另立 Issue）。
- 不修改 `scripts/release-data-migration-check.sh` 的判定规则（D7）。
- 不新增/修改任何 DDL、迁移或 Go/前端代码。

## 依赖

- #3304

## Gate Scope

- 本单是子任务（`Parent: #3303`），且零 Go/前端改动：`pre-ready` 的 P5 由 `IS_SUBTASK` 判为 N/A（全量 gate 归父/批次），因此**不**声明 `Gate Scope: local`、**不**引用未生成的批次产物。
- 本单自测只跑 `bash -n scripts/release-data-gate.sh`、`bash scripts/tests/test_release_data_gate.sh r1..r4`、`bash scripts/verify-3305.sh r1..r5` 与 `pre-ready-check.sh 3305`。

### Workload

- Size: M
- Basis: 6 个实现/文档文件（`Makefile` 两个 target + 新增 gate wrapper + 新增 red/green 测试 + 新增 evidence runner + 2 处文档）+ 5 条证据行；零 Go/前端/DDL/API；依赖 #3304 的脚本与模板。
- Confidence: high（门禁三形态已在本轮 fixture 实测；make 接线在 /work 用 `make -n` + `release-preflight` 验证，不触发部署）
- 备注：`WARN:CHECK_UNKNOWN_TAG ops,shell,release`（D6）；`light-heavy` 已遵守（本单无重命令）。

### Files（变更文件清单）

实现：

- `Makefile`（新增 `release-preflight` / `release-prod-preflight` + `release` 前置改接线 + `.PHONY`）
- `scripts/release-data-gate.sh`（新增：发布入口与生产拒绝）
- `scripts/tests/test_release_data_gate.sh`（新增：r1–r4 red/green）
- `scripts/verify-3305.sh`（新增：证据 runner）

文档：

- `docs/ops/release-checklist.md`（§1 / §3.4 / §4.0 口径：入口已强制 + 生产机器拒绝）
- `docs/ops/release-data-migration.md`（§9.2 规则、§9.4 缺口关闭、新增 §9.5 发布入口）

证据：

- `docs/evidence/3305/plan.md`
- `docs/evidence/3305/evidence.json`
- `docs/evidence/3305/pre-ready-3305.json`
- `docs/evidence/3305/R1-gate-blocks.txt`
- `docs/evidence/3305/R2-production-refusal.txt`
- `docs/evidence/3305/R3-nonprod-warn-only.txt`
- `docs/evidence/3305/R4-make-wiring.txt`
- `docs/evidence/3305/R5-docs.txt`

*Model: deepseek/deepseek-flash*

