#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3747.sh — evidence runner for #3747
#   移动端分账户展示基础 + 订单详情 H5/weapp 四段式改版
#
# 用法：bash scripts/verify-3747.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  R1-presentation-module.txt       node --test 共享展示模块
#   r2  R2-orderdetail-screenshot-render.txt  vitest H5+weapp 截图订单形状四段式
#   r3  R3-status-regression-render.txt        vitest H5+weapp 状态/补缴/组合回归
#   r4  R4-existing-tests-regression.txt       vitest 既有 5 个 page-smoke 回归
#   r5  R5-lint-build-probe.txt                eslint + build:h5/weapp + wxml 探针
#   all 顺序生成 r1..r5 并统一对账回写 RESULT 行
#
# 约定（#3046）：首行 provenance，末行 RESULT: PASS|FAIL；重命令经 heavy-run。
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
      echo "usage: bash scripts/verify-3747.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3747.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3747
MOBILE_DIR="$REPO/frontend-mobile"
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
    r1) printf '%s\n' "$OUT_DIR/R1-presentation-module.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-orderdetail-screenshot-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-status-regression-render.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-existing-tests-regression.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-lint-build-probe.txt" ;;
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

ensure_frontend_deps() {
  local dir="$1"
  [ -e "$dir/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/$(basename "$dir")/node_modules" ]; then
    ln -s "$main/$(basename "$dir")/node_modules" "$dir/node_modules" 2>/dev/null || true
  fi
  [ -e "$dir/node_modules" ]
}

emit_tokens_expected() { # emit_tokens_expected <tokens-file> <expected-file> <failed-var-name>
  local tf="$1" ef="$2" failed=0 token v expected
  while read -r token expected; do
    [ -n "$token" ] || continue
    v="$(tok "$tf" "$token")"
    emit "$token" "$v"
    expect "$token" "$v" "$expected" || failed=1
  done < "$ef"
  return "$failed"
}

run_row() {
  local row="$1"
  case "$row" in
    r1)
      ensure_frontend_deps "$MOBILE_DIR" || return 2
      node22_env >/dev/null || return 2
      local log="$WORK/r1-node-test.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy node --test src/utils/settlementPresentation.test.mjs
      ) > "$log" 2>&1 || rc=$?
      info "r1 node_test_exit=$rc"
      local tf="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '(PRESENTATION_LABELS_OK|PRESENTATION_COLORS_OK|PRESENTATION_FORMAT_OK|PRESENTATION_DIRECTION_OK|PRESENTATION_STATUS_OK|PRESENTATION_STAFF_NOTICE_OK|REFUND_CHANNEL_MAP_OK)=[0-9-]+' > "$tf" || true
      local ef="$WORK/r1-expected.txt"
      cat > "$ef" <<'TOK'
PRESENTATION_LABELS_OK 1
PRESENTATION_COLORS_OK 1
PRESENTATION_FORMAT_OK 1
PRESENTATION_DIRECTION_OK 1
PRESENTATION_STATUS_OK 1
PRESENTATION_STAFF_NOTICE_OK 1
REFUND_CHANNEL_MAP_OK 1
TOK
      local failed=0
      emit_tokens_expected "$tf" "$ef" || failed=1
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit PRESENTATION_TEST_EXIT "$exit_token"
      expect PRESENTATION_TEST_EXIT "$exit_token" 0 || failed=1
      [ "$rc" -eq 0 ] || failed=1
      if [ "$rc" -ne 0 ]; then tail -n 80 "$log" >&2 || true; fi
      return "$failed"
      ;;
    r2)
      ensure_frontend_deps "$MOBILE_DIR" || return 2
      node22_env >/dev/null || return 2
      local log="$WORK/r2-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/order-detail-settlement-3747.test.jsx -t "R2"
      ) > "$log" 2>&1 || rc=$?
      info "r2 vitest_exit=$rc"
      local tf="$WORK/r2-tokens.txt"
      strip_ansi "$log" | grep -oE '(H5_FOUR_SECTIONS|WEAPP_FOUR_SECTIONS|SCREENSHOT_PAID_COMPOSITION|SCREENSHOT_PAYABLE_COMPOSITION|SCREENSHOT_SPLIT_POINTS|SCREENSHOT_SPLIT_CASH|SCREENSHOT_NEGATIVES|COLOR_SEMANTICS|NO_CLIENT_SUM|SCREENSHOT_RENDER_EXIT)=[0-9-]+' > "$tf" || true
      local ef="$WORK/r2-expected.txt"
      cat > "$ef" <<'TOK'
H5_FOUR_SECTIONS 1
WEAPP_FOUR_SECTIONS 1
SCREENSHOT_PAID_COMPOSITION 1
SCREENSHOT_PAYABLE_COMPOSITION 1
SCREENSHOT_SPLIT_POINTS 1
SCREENSHOT_SPLIT_CASH 1
SCREENSHOT_NEGATIVES 1
COLOR_SEMANTICS 1
NO_CLIENT_SUM 1
SCREENSHOT_RENDER_EXIT 0
TOK
      local failed=0
      emit_tokens_expected "$tf" "$ef" || failed=1
      [ "$rc" -eq 0 ] || failed=1
      if [ "$rc" -ne 0 ]; then strip_ansi "$log" | tail -n 100 >&2 || true; fi
      return "$failed"
      ;;
    r3)
      ensure_frontend_deps "$MOBILE_DIR" || return 2
      node22_env >/dev/null || return 2
      local log="$WORK/r3-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/order-detail-settlement-3747.test.jsx -t "R3"
      ) > "$log" 2>&1 || rc=$?
      info "r3 vitest_exit=$rc"
      local tf="$WORK/r3-tokens.txt"
      strip_ansi "$log" | grep -oE '(STATUS_BADGE_MAP|REFUND_STATUS_CALLBACK|SHORTFALL_ANY_STATUS|STAFF_REFUND_NOT_DISABLED|STAFF_PAID_SHORTFALL_HINT|REFUND_CHANNEL_GROUPS|CASH_DIRECTION_EXCLUSIVE|H5_REGRESSION_COMBOS|WEAPP_REGRESSION_COMBOS)=[0-9-]+' > "$tf" || true
      local ef="$WORK/r3-expected.txt"
      cat > "$ef" <<'TOK'
STATUS_BADGE_MAP 1
REFUND_STATUS_CALLBACK 1
SHORTFALL_ANY_STATUS 1
STAFF_REFUND_NOT_DISABLED 1
STAFF_PAID_SHORTFALL_HINT 1
REFUND_CHANNEL_GROUPS 1
CASH_DIRECTION_EXCLUSIVE 1
H5_REGRESSION_COMBOS 1
WEAPP_REGRESSION_COMBOS 1
TOK
      local failed=0
      emit_tokens_expected "$tf" "$ef" || failed=1
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit STATUS_REGRESSION_EXIT "$exit_token"
      expect STATUS_REGRESSION_EXIT "$exit_token" 0 || failed=1
      [ "$rc" -eq 0 ] || failed=1
      if [ "$rc" -ne 0 ]; then strip_ansi "$log" | tail -n 120 >&2 || true; fi
      return "$failed"
      ;;
    r4)
      ensure_frontend_deps "$MOBILE_DIR" || return 2
      node22_env >/dev/null || return 2
      local log="$WORK/r4-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/order-refund-split-3584.test.jsx \
          scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx \
          scripts/page-smoke/order-detail-refund-staff-3619.test.jsx \
          scripts/page-smoke/order-detail-settlement-status-3710.test.jsx \
          scripts/page-smoke/damage-receipt-3602.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r4 vitest_exit=$rc"
      local clean="$WORK/r4-clean.log"
      strip_ansi "$log" > "$clean"
      local tf="$WORK/r4-tokens.txt"
      grep -oE '(H5_REFUND_SPLIT_OK|WEAPP_REFUND_SPLIT_OK|H5_NO_MIXED_TOTAL|WEAPP_NO_MIXED_TOTAL|H5_STAFF_HINT|WEAPP_STAFF_HINT|H5_STAFF_NO_CTA|WEAPP_STAFF_NO_CTA|H5_TOAST|WEAPP_TOAST|H5_CALLBACK_COMPLETED|WEAPP_CALLBACK_COMPLETED|STATUS_LABEL_SETTLING|REFUND_STATUS_PROCESSING|REFUND_STATUS_FAILED|SHORTFALL_VISIBLE_COMPLETED|C3602_ORDER_H5_CONFIRM_110|C3602_ORDER_W_CONFIRM_110|H3602_H5_ROWS_OK|W3602_W_ROWS_OK)=[0-9-]+' "$clean" > "$tf" || true

      local legacy_3584=0
      if [ "$(tok "$tf" H5_REFUND_SPLIT_OK)" = "1" ] && [ "$(tok "$tf" WEAPP_REFUND_SPLIT_OK)" = "1" ] \
        && [ "$(tok "$tf" H5_NO_MIXED_TOTAL)" = "1" ] && [ "$(tok "$tf" WEAPP_NO_MIXED_TOTAL)" = "1" ]; then
        legacy_3584=1
      fi
      local legacy_fee=0
      if [ "$(tok "$tf" C3602_ORDER_H5_CONFIRM_110)" = "1" ] && [ "$(tok "$tf" C3602_ORDER_W_CONFIRM_110)" = "1" ] \
        && [ "$(tok "$tf" H3602_H5_ROWS_OK)" = "1" ] && [ "$(tok "$tf" W3602_W_ROWS_OK)" = "1" ]; then
        legacy_fee=1
      fi
      local existing=0
      if [ "$rc" -eq 0 ] && [ "$legacy_3584" = "1" ] && [ "$legacy_fee" = "1" ] \
        && [ "$(tok "$tf" H5_STAFF_HINT)" = "1" ] && [ "$(tok "$tf" WEAPP_STAFF_HINT)" = "1" ] \
        && [ "$(tok "$tf" H5_TOAST)" = "1" ] && [ "$(tok "$tf" WEAPP_TOAST)" = "1" ] \
        && [ "$(tok "$tf" H5_CALLBACK_COMPLETED)" = "1" ] && [ "$(tok "$tf" WEAPP_CALLBACK_COMPLETED)" = "1" ] \
        && [ "$(tok "$tf" STATUS_LABEL_SETTLING)" = "1" ] && [ "$(tok "$tf" REFUND_STATUS_PROCESSING)" = "1" ] \
        && [ "$(tok "$tf" REFUND_STATUS_FAILED)" = "1" ] && [ "$(tok "$tf" SHORTFALL_VISIBLE_COMPLETED)" = "1" ]; then
        existing=1
      fi
      local failed=0
      emit LEGACY_3584_FLIPPED "$legacy_3584"
      expect LEGACY_3584_FLIPPED "$legacy_3584" 1 || failed=1
      emit EXISTING_DETAIL_TESTS "$existing"
      expect EXISTING_DETAIL_TESTS "$existing" 1 || failed=1
      emit LEGACY_FEE_DETAIL_DEGRADES "$legacy_fee"
      expect LEGACY_FEE_DETAIL_DEGRADES "$legacy_fee" 1 || failed=1
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit EXISTING_TEST_EXIT "$exit_token"
      expect EXISTING_TEST_EXIT "$exit_token" 0 || failed=1
      [ "$rc" -eq 0 ] || failed=1
      if [ "$rc" -ne 0 ]; then tail -n 120 "$clean" >&2 || true; fi
      return "$failed"
      ;;
    r5)
      ensure_frontend_deps "$MOBILE_DIR" || return 2
      node22_env >/dev/null || return 2
      local failed=0
      local eslint_log="$WORK/r5-eslint.log" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore \
          src/utils/settlementPresentation.mjs \
          src/utils/refundDisplay.js \
          src/pages/OrderDetail.jsx \
          src/pages-weapp/order-detail/OrderDetail.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r5 eslint_rc=$eslint_rc"
      emit MOBILE_ESLINT_EXIT "$eslint_exit"
      expect MOBILE_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then tail -n 80 "$eslint_log" >&2 || true; fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r5-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r5 build:h5 rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then tail -n 80 "$h5_log" >&2 || true; fi

      local weapp_log="$WORK/r5-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r5 build:weapp rc=$weapp_rc"
      emit MOBILE_WEAPP_BUILD_EXIT "$weapp_exit"
      expect MOBILE_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then tail -n 80 "$weapp_log" >&2 || true; fi

      local raw_html_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r5 weapp_raw_html_count=$raw_html_count"
      emit WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1

      local lint_build_exit=0
      if [ "$eslint_exit" = "0" ] && [ "$h5_exit" = "0" ] && [ "$weapp_exit" = "0" ] && [ "$raw_html_count" = "0" ]; then
        lint_build_exit=0
      else
        lint_build_exit=1
      fi
      emit LINT_BUILD_EXIT "$lint_build_exit"
      expect LINT_BUILD_EXIT "$lint_build_exit" 0 || failed=1
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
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
