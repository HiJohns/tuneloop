#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3617.sh — evidence runner for #3617
#   损坏订单定损确认照片仅本次上传 + 员工端活动日志按订单显示照片记录
#
# 用法：
#   bash scripts/verify-3617.sh r1   # 顾客定损面板按订单过滤 + legacy 窗口 + report nil
#   bash scripts/verify-3617.sh r2   # 员工端活动日志按订单隔离 + 迁移映射 + URL 归一
#   bash scripts/verify-3617.sh r3   # go build ./... + 既有定向回归
#   bash scripts/verify-3617.sh r4   # 媒体/API/用例文档静态规则断言
#   bash scripts/verify-3617.sh all  # 依次跑 r1..r4 两遍（第一遍落产物，第二遍对账）
#
# 约定（#3046）：
#   * source scripts/verify-lib.sh；首行 provenance（dirty 只统计产品代码，
#     排除 docs/evidence/3617 与 tmp），末行 RESULT: PASS|FAIL 由合同对账决定。
#   * 重命令逐条经 heavy-run.sh --scope host；不跑全量测试套件（P20）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|all) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3617
OUT_DIR="docs/evidence/$ISSUE"

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计产品代码改动。
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3617}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3617}"
TMP_ROOT="${TMPDIR:-$HOME/.cache/tuneloop-build/issue-$ISSUE/tmp}"
mkdir -p "$TMP_ROOT" "${GOCACHE:-$HOME/.cache/go-build}"
export TMPDIR="$TMP_ROOT"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
unset TUNELOOP_TEST_ALLOW_SKIP

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
BODY="$WORK/body.txt"
: > "$BODY"
MODE_FAIL=0

info() { printf '# %s\n' "$*" >> "$BODY"; }

tok() { # tok <log> <TOKEN>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

emit_check() { # emit_check <TOKEN> <actual> <expected>
  local token="$1" actual="$2" expected="$3"
  verify_lib_emit "$token=$actual" >> "$BODY"
  printf '%s=%s\n' "$token" "$actual"
  if [ "$actual" != "$expected" ]; then
    echo "CHECK:$token=MISMATCH actual=$actual expected=$expected" >&2
    MODE_FAIL=1
  fi
}

want_from_log() { # want_from_log <TOKEN> <expected> <log>
  local token="$1" expected="$2" log="$3" actual
  actual="$(tok "$log" "$token")"
  emit_check "$token" "$actual" "$expected"
}

run_go_test() { # <label> <selector> <log>
  local label="$1" selector="$2" log="$3" rc=0
  ( cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$selector" -count=1 -v
  ) > "$log" 2>&1 || rc=$?
  info "$label go_test_rc=$rc"
  return "$rc"
}

finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL" prov
  mkdir -p "$(dirname "$artifact")"
  if ! prov="$(verify_lib_provenance "$ISSUE")"; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
    return 2
  fi
  {
    printf '%s\n' "$prov"
    cat "$BODY"
  } > "$artifact"
  if [ "$MODE_FAIL" = "0" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    result_line="$(printf '%s\n' "$verification" | tail -n 1)"
    case "$result_line" in
      "RESULT: PASS"|"RESULT: FAIL") ;;
      *) result_line="RESULT: FAIL" ;;
    esac
  fi
  printf '%s\n' "$result_line" >> "$artifact"
  printf '%s\n' "$verification" | grep -vE '^RESULT:' | tail -n 15 || true
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") return 0 ;;
    *) return 1 ;;
  esac
}

run_r1() {
  local log="$WORK/r1.log" rc=0
  run_go_test R1 '^TestDamagePhotos3617_CustomerPanelScopedToOrder$' "$log" || rc=$?
  want_from_log D3617_ORDER_LINK_OK 1 "$log"
  want_from_log D3617_CURRENT_ONLY 1 "$log"
  want_from_log D3617_HISTORY_EXCLUDED 1 "$log"
  want_from_log D3617_OTHER_ORDER_EXCLUDED 1 "$log"
  want_from_log D3617_LEGACY_WINDOW_OK 1 "$log"
  emit_check R1_GO_TEST_EXIT "$rc" 0
  finish_artifact "$OUT_DIR/R1-damage-photos.txt"
}

run_r2() {
  local log="$WORK/r2.log" rc=0
  run_go_test R2 '^TestDamagePhotos3617_ActivityLogPerOrder$' "$log" || rc=$?
  want_from_log A3617_RETURN_PHOTOS 1 "$log"
  want_from_log A3617_INSPECT_PHOTOS 1 "$log"
  want_from_log A3617_GOOD_INSPECT_PHOTOS 1 "$log"
  want_from_log A3617_CROSS_ORDER_EXCLUDED 1 "$log"
  want_from_log A3617_CLOSURE_NO_RECEIVING 1 "$log"
  want_from_log A3617_LEGACY_FALLBACK_OK 1 "$log"
  want_from_log A3617_URL_NORMALIZED 1 "$log"
  emit_check R2_GO_TEST_EXIT "$rc" 0
  finish_artifact "$OUT_DIR/R2-activity-log.txt"
}

run_r3() {
  local build_log="$WORK/r3-build.log"
  local build_rc=0 reg_rc=0 build_exit=0 reg_exit=0 idx=0 selector
  ( cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$build_log" 2>&1 || build_rc=$?
  [ "$build_rc" = "0" ] || build_exit=1
  info "r3 build_rc=$build_rc"

  local selectors=(
    '^TestGetOrder_DamagePanel'
    '^TestGetOrder_DamagePanel_FromDamageReport$'
    '^TestInspectReturn_'
    '^TestInstrumentMisc_ExplicitScope_2276$'
    '^TestGetNotificationDetail_DamageRef_'
  )
  for selector in "${selectors[@]}"; do
    idx=$((idx + 1))
    ( cd "$REPO/backend" || exit 2
      heavy go test ./handlers -run "$selector" -count=1
    ) > "$WORK/r3-reg-$idx.log" 2>&1 || reg_rc=$?
  done
  [ "$reg_rc" = "0" ] || reg_exit=1
  info "r3 regression_rc=$reg_rc"

  emit_check D3617_GO_BUILD_EXIT "$build_exit" 0
  emit_check D3617_REGRESSION_EXIT "$reg_exit" 0
  finish_artifact "$OUT_DIR/R3-build-regression.txt"
}

run_r4() {
  local media_doc="docs/topics/media/media_directory.md"
  local api_doc="docs/spec/api/api.md"
  local cases_doc="docs/cases/lease.md"
  local media_ok=0 api_ok=0 cases_ok=0

  if grep -Fq "object_type='order'" "$media_doc" \
    && grep -Fq 'object_id=orders.id' "$media_doc" \
    && grep -Fq 'pending_damage_response' "$media_doc" \
    && grep -Fq '→ completed' "$media_doc" \
    && grep -Fq '按订单关联优先' "$media_doc" \
    && grep -Fq 'legacy 无关联' "$media_doc"; then
    media_ok=1
  fi
  if grep -Fq '按订单隔离' "$api_doc" \
    && grep -Fq 'ChangedAt ±1h' "$api_doc" \
    && grep -Fq 'URL 归一' "$api_doc" \
    && grep -Fq 'returning → pending_damage_response' "$api_doc" \
    && grep -Fq '仅当前订单本次验收' "$api_doc"; then
    api_ok=1
  fi
  if grep -Fq '仅本次验收照片（订单关联优先 + legacy 窗口）' "$cases_doc" \
    && grep -Fq 'returning → pending_damage_response' "$cases_doc" \
    && grep -Fq '员工端活动日志照片回溯' "$cases_doc"; then
    cases_ok=1
  fi
  info "r4 media_ok=$media_ok api_ok=$api_ok cases_ok=$cases_ok"

  emit_check DOC3617_MEDIA_LINKING_RULE "$media_ok" 1
  emit_check DOC3617_ACTIVITY_RULE "$api_ok" 1
  emit_check DOC3617_CASES_RULE "$cases_ok" 1
  finish_artifact "$OUT_DIR/R4-docs.txt"
}

run_mode() {
  MODE_FAIL=0
  : > "$BODY"
  case "$MODE" in
    r1) run_r1 ;;
    r2) run_r2 ;;
    r3) run_r3 ;;
    r4) run_r4 ;;
  esac
}

if [ "$MODE" = "all" ]; then
  overall=0
  for pass in 1 2; do
    for mode in r1 r2 r3 r4; do
      printf '=== pass %s mode %s ===\n' "$pass" "$mode"
      MODE="$mode"
      run_mode || [ "$pass" = "1" ] || overall=1
    done
  done
  if [ "$overall" = "0" ]; then
    echo "ALL_MODES: PASS"
    exit 0
  fi
  echo "ALL_MODES: FAIL"
  exit 1
fi

run_mode
exit $?
