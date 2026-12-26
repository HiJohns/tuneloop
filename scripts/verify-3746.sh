#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3746.sh — evidence runner for #3746
#   PC 订单详情四段式分账展示与收支分列改版
#
# 用法：bash scripts/verify-3746.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3746/R1-presentation-unit.txt
#       node --test 展示契约纯函数/视图模型 + 源码静态守卫 + 翻转标记
#   r2  docs/evidence/3746/R2-screenshot-dom.txt
#       esbuild + headless Chromium 真实 DOM：四段式/截图形状/颜色/负例/无合计/legacy
#   r3  docs/evidence/3746/R3-status-regression-dom.txt
#       esbuild + headless Chromium 真实 DOM：状态/退款/补缴/收支分组/7 组组合
#   r4  docs/evidence/3746/R4-existing-tests.txt
#       node --test 3515 翻转 + 3516 兼容 + 纯函数单测 + 变异负例
#   r5  docs/evidence/3746/R5-eslint-build.txt
#       PC ESLint(no-undef=0) + fresh npm run build
#   all 顺序生成 r1..r5 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3746/plan.md）。
#   * 重命令（node/npm/eslint）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5); shift ;;
    *)
      echo "usage: bash scripts/verify-3746.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3746.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3746
PC_DIR="$REPO/frontend-pc"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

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

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }
mkdir -p "$WORK/tmp"

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() {
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() {
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-presentation-unit.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-screenshot-dom.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-status-regression-dom.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-existing-tests.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-eslint-build.txt" ;;
  esac
}

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      if ! node22_env >/dev/null; then return 2; fi
      local test_log="$WORK/r1-node-test.log" test_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy node --test tests/settlementPresentation-3746.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      local node_exit=0
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r1 node_test_rc=$test_rc"
      emit R1_PRESENTATION_EXIT "$node_exit"
      expect R1_PRESENTATION_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        tail -n 100 "$test_log" >&2 || true
      fi
      local tokens=(
        R1_LABELS_OK R1_COLORS_OK R1_FORMAT_OK R1_READERS_RAW
        R1_DIRECTION_OK R1_STATUS_MAP_OK R1_STAFF_NOTICE_OK
        R1_REFUND_CHANNEL_MAP_OK R1_SOURCE_GUARD_OK R1_FLIP_MARKER_OK
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$test_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r2)
      if ! node22_env >/dev/null; then return 2; fi
      local ui_log="$WORK/r2-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3746-ui.mjs" screenshot ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r2 ui_rc=$ui_rc"
      emit R2_UI_EXIT "$ui_exit"
      expect R2_UI_EXIT "$ui_exit" 0 || failed=1
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 160 "$ui_log" >&2 || true
      fi
      local tokens=(
        R2_FOUR_SECTIONS R2_SCREENSHOT_PAID R2_SCREENSHOT_PAYABLE
        R2_SCREENSHOT_SPLIT_POINTS R2_SCREENSHOT_SPLIT_CASH R2_NEGATIVES
        R2_COLOR_SEMANTICS R2_NO_CLIENT_SUM R2_LEGACY_DEGRADE R2_NO_JS_ERRORS
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$ui_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r3)
      if ! node22_env >/dev/null; then return 2; fi
      local ui_log="$WORK/r3-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3746-ui.mjs" status ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r3 ui_rc=$ui_rc"
      emit R3_UI_EXIT "$ui_exit"
      expect R3_UI_EXIT "$ui_exit" 0 || failed=1
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 160 "$ui_log" >&2 || true
      fi
      local tokens=(
        R3_STATUS_BADGE_MAP R3_REFUND_STATUS_CALLBACK R3_SHORTFALL_ANY_STATUS
        R3_STAFF_SHORTFALL_NOTICE R3_REFUND_CHANNEL_GROUPS
        R3_CASH_DIRECTION_EXCLUSIVE R3_REGRESSION_COMBOS R3_NO_JS_ERRORS
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$ui_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r4)
      if ! node22_env >/dev/null; then return 2; fi
      local test_log="$WORK/r4-node-test.log" test_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy node --test tests/orderDetail-3515.test.mjs tests/orderAmountEdit-3516.test.mjs tests/settlementPresentation-3746.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      local node_exit=0
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r4 node_test_rc=$test_rc"
      emit R4_NODE_TEST_EXIT "$node_exit"
      expect R4_NODE_TEST_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        tail -n 100 "$test_log" >&2 || true
      fi
      local flipped compat mutation readok norecompute
      flipped="$(tok "$test_log" R4_LEGACY_3515_FLIPPED)"
      compat="$(tok "$test_log" PC_OK)"
      mutation="$(tok "$test_log" PC_MUTATION_RED)"
      readok="$(tok "$test_log" PC_READONLY)"
      norecompute="$(tok "$test_log" PC_NO_AMOUNT_RECOMPUTE)"
      emit R4_LEGACY_3515_FLIPPED "$flipped"
      expect R4_LEGACY_3515_FLIPPED "$flipped" 1 || failed=1
      emit R4_EXISTING_3516_COMPAT "$compat"
      expect R4_EXISTING_3516_COMPAT "$compat" 1 || failed=1
      emit R4_MUTATION_RED "$mutation"
      expect R4_MUTATION_RED "$mutation" 1 || failed=1
      emit R4_READONLY_OK "$readok"
      expect R4_READONLY_OK "$readok" 1 || failed=1
      emit R4_NO_RECOMPUTE_OK "$norecompute"
      expect R4_NO_RECOMPUTE_OK "$norecompute" 1 || failed=1
      return "$failed"
      ;;
    r5)
      if ! node22_env >/dev/null; then return 2; fi
      local eslint_log="$WORK/r5-eslint.log" eslint_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint src/utils/settlementPresentation.js src/pages/OrderDetail.jsx \
          tests/settlementPresentation-3746.test.mjs tests/orderDetail-3515.test.mjs -f json
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      local no_undef
      no_undef="$(grep -o 'no-undef' "$eslint_log" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$no_undef" ] || no_undef=0
      info "r5 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit R5_PC_ESLINT_EXIT "$eslint_exit"
      emit R5_PC_ESLINT_NOUNDEF "$no_undef"
      expect R5_PC_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect R5_PC_ESLINT_NOUNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 60 "$eslint_log" >&2 || true
      fi

      rm -rf "$PC_DIR/dist"
      local build_log="$WORK/r5-build.log" build_rc=0
      ( cd "$PC_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r5 build_rc=$build_rc"
      emit R5_PC_BUILD_EXIT "$build_exit"
      expect R5_PC_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 80 "$build_log" >&2 || true
      fi

      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R5_LINT_BUILD_EXIT "$cmd_exit"
      expect R5_LINT_BUILD_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: |CHECK:)' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4 r5; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
    else
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
      rc=1
    fi
  done
  return "$rc"
}

overall=0
for row in "${ROWS[@]}"; do
  body="$WORK/body-$row.txt"
  errfile="$WORK/err-$row.txt"
  {
    printf '%s\n' "$PROV"
    run_row "$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^(CHECK:.*MISMATCH)' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  strip_finish_lines "$body" > "$target"
done

if all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
