#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3521.sh — evidence runner for #3521
#   下单乐币支付假成功（前端 0 元短路）/ 回调覆盖 raw_response 导致乐币不扣
#
# 用法：bash scripts/verify-3521.sh <r1..r11|all|finalize>
#   r1  Go 定向测试 TestPrepayGiftZeroCash_3521   → R1-zero-cash-gift.txt
#   r2  Go 定向测试 TestGiftCallbackPersist_3521  → R2-callback-gift.txt
#   r3  Go 定向测试 TestPrepayGiftValidation_3521 → R3-gift-validation.txt
#   r4  Go 定向测试 TestPaymentGiftMigrationArtifact_3521 → R4-migration-artifact.txt
#   r5  H5 支付页 jsdom 渲染（vitest -t '^R5 '）   → R5-h5-zero-gift.txt
#   r6  weapp 支付页 jsdom 渲染（vitest -t '^R6 '）→ R6-weapp-zero-gift.txt
#   r7  改动源文件 ESLint no-undef 计数            → R7-eslint.txt
#   r8  全量 page-smoke 回归（npm run smoke）       → R8-smoke.txt
#   r9  H5 生产构建（npm run build）                → R9-h5-build.txt
#   r10 weapp 生产构建（npm run build:weapp）       → R10-weapp-build.txt
#   r11 核心 API 契约与用例文档静态断言              → R11-docs.txt
#   all       顺序跑 r1..r11，再统一对账并回写 RESULT 行
#   finalize  不重跑，仅重新对账并回写全部产物 RESULT 行
#
# 约定（#3046）：首行 provenance，末行 RESULT: PASS|FAIL（verify_lib_finish），
# token 唯一源 = docs/evidence/3521/plan.md 的 Evidence Contract。
# =============================================================================
set -uo pipefail

MODE="${1:-all}"
case "$MODE" in
  r[1-9]|r1[01]|all|finalize) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3521
OUT_DIR="docs/evidence/$ISSUE"
FM="frontend-mobile"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --dir "$LOCK_DIR" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

NODE22_BIN="${NODE22_BIN:-}"
if [ -z "$NODE22_BIN" ]; then
  NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | sort -V | tail -1 || true)"
fi
if [ -z "$NODE22_BIN" ]; then
  _sys_node="$(command -v node 2>/dev/null || true)"
  case "$("${_sys_node:-node}" -v 2>/dev/null || true)" in
    v22.*) NODE22_BIN="$(dirname "$_sys_node")" ;;
  esac
  unset _sys_node
fi
[ -n "$NODE22_BIN" ] || { echo "ERROR: Node 22 bin not found (set NODE22_BIN)" >&2; exit 2; }
export PATH="$NODE22_BIN:$PATH"

# Test DB (isolated one-shot instance, same convention as #3397/#3419 r1..r4)
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3521}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3521}"
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3521}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# Capture provenance once before writing tracked/untracked evidence artifacts.
PROVENANCE_LINE="$(verify_lib_provenance "$ISSUE")" || exit 2

emit() { verify_lib_emit "$1" || echo "EMIT_FAILED:$1" >&2; }

token_from_log() { # <log> <name>
  local file="$1" name="$2" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | cut -d= -f2 | tail -1 || true)"
  printf '%s\n' "${value:-0}"
}

artifact_for() {
  case "$1" in
    r1) printf 'docs/evidence/3521/R1-zero-cash-gift.txt\n' ;;
    r2) printf 'docs/evidence/3521/R2-callback-gift.txt\n' ;;
    r3) printf 'docs/evidence/3521/R3-gift-validation.txt\n' ;;
    r4) printf 'docs/evidence/3521/R4-migration-artifact.txt\n' ;;
    r5) printf 'docs/evidence/3521/R5-h5-zero-gift.txt\n' ;;
    r6) printf 'docs/evidence/3521/R6-weapp-zero-gift.txt\n' ;;
    r7) printf 'docs/evidence/3521/R7-eslint.txt\n' ;;
    r8) printf 'docs/evidence/3521/R8-smoke.txt\n' ;;
    r9) printf 'docs/evidence/3521/R9-h5-build.txt\n' ;;
    r10) printf 'docs/evidence/3521/R10-weapp-build.txt\n' ;;
    r11) printf 'docs/evidence/3521/R11-docs.txt\n' ;;
  esac
}

row_go_test() { # <row> <test> <token...>
  local row="$1" testname="$2" prefix="$3"; shift 3
  local log="$WORK/$row.log" clean="$WORK/$row.clean" rc=0
  ( cd "$REPO/backend" && heavy go test ./handlers -run "^${testname}$" -count=1 -v ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$clean"
  printf '%s\n' "$PROVENANCE_LINE"
  local name
  for name in "$@"; do
    emit "${name}=$(token_from_log "$clean" "$name")"
  done
  emit "P3521_${prefix}_EXIT=${rc}"
  if [ "$rc" != "0" ]; then
    echo "-- go test failure tail --" >&2
    tail -n 60 "$clean" >&2 || true
  fi
  return 0
}

row_r1() { row_go_test r1 TestPrepayGiftZeroCash_3521 R1 \
  P3521_ZERO_GIFT_OK P3521_ZERO_GIFT_POINTS_DEDUCTED P3521_ZERO_GIFT_ORDER_PAID; }
row_r2() { row_go_test r2 TestGiftCallbackPersist_3521 R2 \
  P3521_CALLBACK_GIFT_DEDUCTED P3521_CALLBACK_GIFT_ONCE P3521_CALLBACK_RED_PROOF; }
row_r3() { row_go_test r3 TestPrepayGiftValidation_3521 R3 \
  P3521_GIFT_VALIDATION_CASES P3521_GIFT_VALIDATION_NO_RECORD P3521_GIFT_VALIDATION_RED_PROOF; }
row_r4() { row_go_test r4 TestPaymentGiftMigrationArtifact_3521 R4 \
  P3521_MIGRATION_ARTIFACT P3521_MODEL_COLUMN P3521_MIGRATION_PAIR; }

row_vitest() { # <row> <tag> <exit-token> <token...>
  local row="$1" tag="$2" exit_token="$3"; shift 3
  local log="$WORK/$row.log" clean="$WORK/$row.clean" rc=0
  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/payment-gift-3521.test.jsx -t "^${tag} " ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$clean"
  printf '%s\n' "$PROVENANCE_LINE"
  local name
  for name in "$@"; do
    emit "${name}=$(token_from_log "$clean" "$name")"
  done
  emit "${exit_token}=${rc}"
  if [ "$rc" != "0" ]; then
    echo "-- vitest failure tail --" >&2
    tail -n 60 "$clean" >&2 || true
  fi
  return 0
}

row_r5() { row_vitest r5 R5 P3521_R5_EXIT \
  P3521_H5_PREPAY_GIFT_OK P3521_H5_NO_FALSE_SUCCESS P3521_H5_ERROR_BLOCKED P3521_H5_RED_PROOF; }
row_r6() { row_vitest r6 R6 P3521_R6_EXIT \
  P3521_WEAPP_PREPAY_GIFT_OK P3521_WEAPP_NO_FALSE_SUCCESS P3521_WEAPP_ERROR_BLOCKED P3521_WEAPP_RED_PROOF; }

row_r7() {
  local log="$WORK/r7.log" rc=0 no_undef=0 files=0 f
  local list=(
    "src/pages/Payment.jsx"
    "src/pages-weapp/payment/Payment.jsx"
    "src/utils/format.js"
    "scripts/page-smoke/payment-gift-3521.test.jsx"
  )
  for f in "${list[@]}"; do
    [ -f "$REPO/$FM/$f" ] && files=$((files + 1))
  done
  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/eslint "${list[@]}" ) > "$log" 2>&1
  rc=$?
  no_undef="$(grep -c 'no-undef' "$log" 2>/dev/null || true)"
  no_undef="${no_undef:-0}"
  printf '%s\n' "$PROVENANCE_LINE"
  emit "P3521_ESLINT_EXIT=${rc}"
  emit "P3521_ESLINT_NO_UNDEF=${no_undef}"
  emit "P3521_ESLINT_FILES=${files}"
  if [ "$rc" != "0" ]; then
    echo "-- eslint failure tail --" >&2
    tail -n 40 "$log" >&2 || true
  fi
  return 0
}

row_r8() {
  local log="$WORK/r8.log" clean="$WORK/r8.clean" rc=0 failed=0 passed_positive=0 passed
  ( cd "$REPO/$FM" && heavy npm run smoke ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$clean"
  failed="$(grep -oE 'Tests[[:space:]]+[0-9]+ failed' "$clean" 2>/dev/null | grep -oE '[0-9]+' | head -1 || true)"
  failed="${failed:-0}"
  passed="$(grep -oE 'Tests[[:space:]]+[0-9]+ passed' "$clean" 2>/dev/null | grep -oE '[0-9]+' | head -1 || true)"
  passed="${passed:-0}"
  if [ "$rc" = "0" ] && [ "$passed" -gt 0 ]; then passed_positive=1; fi
  printf '%s\n' "$PROVENANCE_LINE"
  emit "P3521_SMOKE_EXIT=${rc}"
  emit "P3521_SMOKE_FAILED=${failed}"
  emit "P3521_SMOKE_PASSED_POSITIVE=${passed_positive}"
  if [ "$rc" != "0" ]; then
    echo "-- smoke failure tail --" >&2
    tail -n 60 "$clean" >&2 || true
  fi
  return 0
}

row_r9() {
  local log="$WORK/r9.log" rc=0 bundle=0
  ( cd "$REPO/$FM" && heavy npm run build ) > "$log" 2>&1
  rc=$?
  if [ -f "$REPO/$FM/dist/index.html" ] && find "$REPO/$FM/dist/assets" -maxdepth 1 -type f -name '*.js' 2>/dev/null | grep -q .; then
    bundle=1
  fi
  printf '%s\n' "$PROVENANCE_LINE"
  emit "P3521_H5_BUILD_EXIT=${rc}"
  emit "P3521_H5_BUILD_BUNDLE=${bundle}"
  if [ "$rc" != "0" ]; then
    echo "-- h5 build failure tail --" >&2
    tail -n 60 "$log" >&2 || true
  fi
  return 0
}

row_r10() {
  local log="$WORK/r10.log" rc=0 dist=0
  ( cd "$REPO/$FM" && heavy npm run build:weapp ) > "$log" 2>&1
  rc=$?
  if [ -f "$REPO/$FM/dist-weapp/app.js" ]; then dist=1; fi
  printf '%s\n' "$PROVENANCE_LINE"
  emit "P3521_WEAPP_BUILD_EXIT=${rc}"
  emit "P3521_WEAPP_BUILD_DIST=${dist}"
  if [ "$rc" != "0" ]; then
    echo "-- weapp build failure tail --" >&2
    tail -n 60 "$log" >&2 || true
  fi
  return 0
}

row_r11() {
  local api_doc="docs/spec/api/api.md" cases_doc="docs/cases/cases.md"
  local api_zero=0 api_col=0 cases_prepay=0 method_points=0
  if grep -Fq 'amount=0' "$api_doc" && grep -Fq 'gift_used>0' "$api_doc" && grep -Fq '#3521' "$api_doc"; then
    api_zero=1
  fi
  if grep -Fq 'order_payment_records.gift_points_used' "$api_doc"; then
    api_col=1
  fi
  if grep -Fq 'POST /api/pay/prepay' "$cases_doc" && grep -Fq '纯乐币' "$cases_doc"; then
    cases_prepay=1
  fi
  if grep -Fq 'method=points' "$api_doc"; then
    method_points=1
  fi
  printf '%s\n' "$PROVENANCE_LINE"
  emit "P3521_DOC_API_ZERO_GIFT=${api_zero}"
  emit "P3521_DOC_API_GIFT_COLUMN=${api_col}"
  emit "P3521_DOC_CASES_PREPAY=${cases_prepay}"
  emit "P3521_DOC_METHOD_POINTS=${method_points}"
  return 0
}

ALL_ARTIFACTS=(
  "docs/evidence/3521/R1-zero-cash-gift.txt"
  "docs/evidence/3521/R2-callback-gift.txt"
  "docs/evidence/3521/R3-gift-validation.txt"
  "docs/evidence/3521/R4-migration-artifact.txt"
  "docs/evidence/3521/R5-h5-zero-gift.txt"
  "docs/evidence/3521/R6-weapp-zero-gift.txt"
  "docs/evidence/3521/R7-eslint.txt"
  "docs/evidence/3521/R8-smoke.txt"
  "docs/evidence/3521/R9-h5-build.txt"
  "docs/evidence/3521/R10-weapp-build.txt"
  "docs/evidence/3521/R11-docs.txt"
)

run_row() { # <row>
  local row="$1" artifact tmp_out rrc=0
  artifact="$(artifact_for "$row")"
  tmp_out="$WORK/row-$row.out"
  if [ "${DEFER_FINISH:-0}" = "1" ]; then
    { "row_$row"; } > "$tmp_out" 2>&1
    rrc=$?
  else
    {
      "row_$row"
      rrc=$?
      if [ "$rrc" != "2" ]; then
        verify_lib_finish "$ISSUE"
        rrc=$?
      fi
    } > "$tmp_out" 2>&1
  fi
  cat "$tmp_out" > "$artifact"
  return "$rrc"
}

finalize() {
  local out rc line f
  out="$(verify_lib_finish "$ISSUE")"
  rc=$?
  printf '%s\n' "$out"
  line="$(printf '%s\n' "$out" | tail -n 1)"
  for f in "${ALL_ARTIFACTS[@]}"; do
    [ -f "$f" ] || continue
    awk '/^RESULT: / { next } { print }' "$f" > "$WORK/finalize.tmp"
    printf '%s\n' "$line" >> "$WORK/finalize.tmp"
    mv "$WORK/finalize.tmp" "$f"
  done
  return "$rc"
}

if [ "$MODE" = "finalize" ]; then
  finalize
  exit $?
fi

if [ "$MODE" = "all" ]; then
  DEFER_FINISH=1
  for row in r1 r2 r3 r4 r5 r6 r7 r8 r9 r10 r11; do
    run_row "$row"
  done
  unset DEFER_FINISH
  finalize
  exit $?
fi

run_row "$MODE"
exit $?
