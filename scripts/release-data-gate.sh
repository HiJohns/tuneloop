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
BASE="origin/main"
HEAD_REF="HEAD"
MANIFEST=""
CONTRACT=""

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
