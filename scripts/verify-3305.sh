#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3305.sh — evidence runner for #3305
#   静态门禁接入 make release/CI，生产拒绝 --warn-only
#
# 用法：bash scripts/verify-3305.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3305/R1-gate-blocks.txt
#       DML 缺合同在发布入口被阻断（含 clean fixture 对照）
#   r2  docs/evidence/3305/R2-production-refusal.txt
#       生产入口机器拒绝 --warn-only（flag 与环境变量同判、且不执行门禁）
#   r3  docs/evidence/3305/R3-nonprod-warn-only.txt
#       非生产 WARN_ONLY=1 通过；同 fixture 无 flag 仍 FAIL
#   r4  docs/evidence/3305/R4-make-wiring.txt
#       make release 接线：门禁先于构建；生产 target 拒绝
#   r5  docs/evidence/3305/R5-docs.txt
#       发布清单与设计文档口径同步（旧缺口清零）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 每个模式自己写 `docs/evidence/3305/...txt`，调用方不需要重定向。
#   * 场景实现只在 `scripts/tests/test_release_data_gate.sh`（单一实现）；
#     本 runner 只采集事实并对账，不另写一套判定。
#   * `make release` 会真实部署到预生产，本 runner 只允许
#     `release-preflight` / `make -n release`。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="7604e8ba3ad730050ffe6be0620ea20aeecabaee"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3305
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-gate-blocks.txt" ;;
  r2) OUT="$OUT_DIR/R2-production-refusal.txt" ;;
  r3) OUT="$OUT_DIR/R3-nonprod-warn-only.txt" ;;
  r4) OUT="$OUT_DIR/R4-make-wiring.txt" ;;
  r5) OUT="$OUT_DIR/R5-docs.txt" ;;
esac

# 归属本轮 fix commit（可被 FIX_REF 覆盖；必须是 HEAD 祖先，见 verify-lib）
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

TEST="$REPO/scripts/tests/test_release_data_gate.sh"
CHECKLIST="$REPO/docs/ops/release-checklist.md"
DESIGN="$REPO/docs/ops/release-data-migration.md"

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# 证据产物自身（docs/evidence/<issue>/）不计入 dirty：它们由本脚本生成/覆盖。
dirty_flag() {
  if [ -z "$(git status --porcelain --untracked-files=no -- . ":(exclude)docs/evidence/$ISSUE" 2>/dev/null)" ]; then
    printf 'false\n'
  else
    printf 'true\n'
  fi
}

# prov — 首行 provenance（build/commit/dirty），commit 固定为 FIX_REF。
prov() {
  local sha short
  sha="$(git rev-parse "${FIX_REF:-HEAD}")" || return 2
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(dirty_flag)"
}

# flag <cond-command...> — 1 when the condition holds, else 0.
flag() { if "$@"; then printf '1\n'; else printf '0\n'; fi; }
has() { grep -qF -- "$2" "$1"; }

run_test_mode() { # <mode> — 采集测试脚本输出中的事实 token，并回显失败原因
  local out rc
  out="$(bash "$TEST" "$MODE" 2>&1)"; rc=$?
  printf '%s\n' "$out" | grep -E '^[A-Z][A-Z0-9_]*=[0-9]+$' || true
  printf '%s\n' "$out" | grep -E '^(FAIL|RESULT=|# )' || true
  if [ "$rc" != "0" ]; then
    echo "TEST_RC=$rc"
    return 1
  fi
  return 0
}

run_r5() {
  local legacy
  emit R5_CHECKLIST_TARGET "$(flag has "$CHECKLIST" 'make release-preflight')"
  emit R5_CHECKLIST_PROD "$(flag has "$CHECKLIST" 'RELEASE_ENV=production')"
  emit R5_CHECKLIST_WARN_ONLY \
    "$(if has "$CHECKLIST" 'WARN_ONLY=1' && has "$CHECKLIST" 'E_PRODUCTION_WARN_ONLY_REFUSED'; then echo 1; else echo 0; fi)"
  emit R5_DESIGN_ENTRY \
    "$(if has "$DESIGN" 'scripts/release-data-gate.sh' && has "$DESIGN" 'make release-preflight'; then echo 1; else echo 0; fi)"
  legacy="$(grep -cE '尚未接入|尚未机器拒绝' "$DESIGN" 2>/dev/null || true)"
  if [ "${legacy:-0}" = "0" ] && has "$DESIGN" '已接入'; then
    emit R5_DESIGN_BOUNDARY 1
  else
    emit R5_DESIGN_BOUNDARY 0
    echo "STALE_GAP_LINES=${legacy:-unknown}"
  fi
}

run_body() {
  case "$MODE" in
    r1|r2|r3|r4) run_test_mode "$MODE" || return $? ;;
    r5) run_r5 || return $? ;;
  esac
}

BODY="$REPO/tmp/verify-$ISSUE-$MODE-body.txt"
mkdir -p "$REPO/tmp"
{
  prov
  run_body
} > "$BODY" 2>&1
BODY_RC=$?
cat "$BODY" > "$OUT"

if [ "$BODY_RC" != "0" ]; then
  echo "MODE_FAILED=$MODE rc=$BODY_RC" >&2
  verify_lib_result fail >> "$OUT"
  echo "ARTIFACT:$OUT" >&2
  exit 1
fi

verify_lib_finish "$ISSUE" >> "$OUT"
LIB_RC=$?
echo "ARTIFACT:$OUT" >&2
sed -n '1,4p' "$OUT" >&2
tail -n 1 "$OUT" >&2
exit "$LIB_RC"
