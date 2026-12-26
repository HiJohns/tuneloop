#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3748.sh — evidence runner for #3748
#   移动端支付 / 归还结算 / 消息页分账展示改版
#
# 用法：bash scripts/verify-3748.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]
#   r1  R1-payment-damage-appeal.txt     vitest H5+weapp damage/appeal 分账与方向互斥
#   r2  R2-payment-shortfall.txt         vitest H5+weapp 补缴构成与服务端补缴额
#   r3  R3-payment-refund.txt            vitest H5+weapp refund/deposit-refund/取消退款
#   r4  R4-return-settlement.txt         vitest ReturnSettlement 分账与预估/定稿
#   r5  R5-message-detail.txt            vitest MessageDetail 定损方向/确认框/状态/补缴通知
#   r6  R6-shared-contract-static.txt    四源共享模块消费与 deprecated/原生标签静态守卫
#   r7  R7-build-regression.txt          eslint + build:weapp/wxml 探针 + 定向回归
#   all 顺序生成 r1..r7 并统一对账回写 RESULT 行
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
    r1|r2|r3|r4|r5|r6|r7) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7); shift ;;
    *)
      echo "usage: bash scripts/verify-3748.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3748.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3748
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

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
    r1) printf '%s\n' "$OUT_DIR/R1-payment-damage-appeal.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-payment-shortfall.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-payment-refund.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-return-settlement.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-message-detail.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-shared-contract-static.txt" ;;
    r7) printf '%s\n' "$OUT_DIR/R7-build-regression.txt" ;;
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

run_vitest_row() { # run_vitest_row <row> <title-regex> <token-regex> <expected-token-list> <exit-token-name>
  local row="$1" test_re="$2" token_re="$3" expected_file="$4" exit_token="$5"
  ensure_frontend_deps "$MOBILE_DIR" || return 2
  node22_env >/dev/null || return 2
  local log="$WORK/${row}-vitest.log" rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/settlement-pages-3748.test.jsx -t "$test_re"
  ) > "$log" 2>&1 || rc=$?
  info "${row} vitest_exit=$rc"
  local clean="$WORK/${row}-clean.log"
  strip_ansi "$log" > "$clean"
  local tf="$WORK/${row}-tokens.txt"
  grep -oE "($token_re)=[0-9-]+" "$clean" > "$tf" || true
  local failed=0
  emit_tokens_expected "$tf" "$expected_file" || failed=1
  local exit_val=0
  [ "$rc" -eq 0 ] || exit_val=1
  emit "$exit_token" "$exit_val"
  expect "$exit_token" "$exit_val" 0 || failed=1
  [ "$rc" -eq 0 ] || failed=1
  if [ "$rc" -ne 0 ]; then strip_ansi "$log" | tail -n 100 >&2 || true; fi
  return "$failed"
}

run_row() {
  local row="$1"
  case "$row" in
    r1)
      local ef="$WORK/r1-expected.txt"
      cat > "$ef" <<'TOK'
R1_H5_DAMAGE_SPLIT 1
R1_WEAPP_DAMAGE_SPLIT 1
R1_H5_DIRECTION_MUTEX 1
R1_WEAPP_DIRECTION_MUTEX 1
R1_H5_APPEAL_SPLIT 1
R1_WEAPP_APPEAL_SPLIT 1
R1_NEGATIVE_COPY 1
TOK
      run_vitest_row r1 '^R1 ' 'R1_H5_DAMAGE_SPLIT|R1_WEAPP_DAMAGE_SPLIT|R1_H5_DIRECTION_MUTEX|R1_WEAPP_DIRECTION_MUTEX|R1_H5_APPEAL_SPLIT|R1_WEAPP_APPEAL_SPLIT|R1_NEGATIVE_COPY' "$ef" R1_TEST_EXIT
      ;;
    r2)
      local ef="$WORK/r2-expected.txt"
      cat > "$ef" <<'TOK'
R2_H5_SHORTFALL_ROWS 1
R2_WEAPP_SHORTFALL_ROWS 1
R2_SERVER_AMOUNT_ONLY 1
R2_NO_REFUND_PROGRESS 1
TOK
      run_vitest_row r2 '^R2 ' 'R2_H5_SHORTFALL_ROWS|R2_WEAPP_SHORTFALL_ROWS|R2_SERVER_AMOUNT_ONLY|R2_NO_REFUND_PROGRESS' "$ef" R2_TEST_EXIT
      ;;
    r3)
      local ef="$WORK/r3-expected.txt"
      cat > "$ef" <<'TOK'
R3_H5_CANCEL_SPLIT 1
R3_WEAPP_CANCEL_SPLIT 1
R3_H5_COMBOS 1
R3_WEAPP_COMBOS 1
R3_NO_DEPRECATED_MIX 1
TOK
      run_vitest_row r3 '^R3 ' 'R3_H5_CANCEL_SPLIT|R3_WEAPP_CANCEL_SPLIT|R3_H5_COMBOS|R3_WEAPP_COMBOS|R3_NO_DEPRECATED_MIX' "$ef" R3_TEST_EXIT
      ;;
    r4)
      local ef="$WORK/r4-expected.txt"
      cat > "$ef" <<'TOK'
R4_H5_LAYOUT 1
R4_WEAPP_LAYOUT 1
R4_ESTIMATE_FINAL 1
R4_DIRECTION_MUTEX 1
R4_NO_LEGACY_POINTS_LABEL 1
TOK
      run_vitest_row r4 '^R4 ' 'R4_H5_LAYOUT|R4_WEAPP_LAYOUT|R4_ESTIMATE_FINAL|R4_DIRECTION_MUTEX|R4_NO_LEGACY_POINTS_LABEL' "$ef" R4_TEST_EXIT
      ;;
    r5)
      local ef="$WORK/r5-expected.txt"
      cat > "$ef" <<'TOK'
R5_H5_DAMAGE_SPLIT 1
R5_WEAPP_DAMAGE_SPLIT 1
R5_CONFIRM_ITEMS_ONLY 1
R5_NO_PAY_ON_REFUND 1
R5_STATUS_COPY 1
R5_SHORTFALL_OBLIGATION_ONLY 1
R5_NO_JIN_TEXT 1
TOK
      run_vitest_row r5 '^R5 ' 'R5_H5_DAMAGE_SPLIT|R5_WEAPP_DAMAGE_SPLIT|R5_CONFIRM_ITEMS_ONLY|R5_NO_PAY_ON_REFUND|R5_STATUS_COPY|R5_SHORTFALL_OBLIGATION_ONLY|R5_NO_JIN_TEXT' "$ef" R5_TEST_EXIT
      ;;
    r6)
      local failed=0
      local files=(
        "frontend-mobile/src/pages/Payment.jsx"
        "frontend-mobile/src/pages-weapp/payment/Payment.jsx"
        "frontend-mobile/src/pages/ReturnSettlement.jsx"
        "frontend-mobile/src/pages/MessageDetail.jsx"
      )
      local consumed=1
      for f in "${files[@]}"; do
        if ! grep -q "settlementPresentation.mjs" "$REPO/$f"; then consumed=0; fi
      done
      emit R6_SHARED_MODULE_CONSUMED "$consumed"
      expect R6_SHARED_MODULE_CONSUMED "$consumed" 1 || failed=1

      local no_local=1
      if grep -nE '(const|let|var)[[:space:]]+SETTLEMENT_(TEXT|COLORS)[[:space:]]*=' "${files[@]/#/$REPO/}" >/dev/null 2>&1; then
        no_local=0
      fi
      if grep -nE "乐币明细|现金明细|损坏赔偿|应退现金|应补缴现金|无需现金退补" "${files[@]/#/$REPO/}" | grep -vE '(^|:)[0-9]+:[[:space:]]*(//|\*|/\*)' >/dev/null 2>&1; then
        no_local=0
      fi
      emit R6_NO_LOCAL_MAP "$no_local"
      expect R6_NO_LOCAL_MAP "$no_local" 1 || failed=1

      local no_deprecated=1
      if grep -nE '\b(total_paid|total_refund|net_block)\b' "${files[@]/#/$REPO/}" >/dev/null 2>&1; then
        no_deprecated=0
      fi
      emit R6_NO_DEPRECATED_FIELDS "$no_deprecated"
      expect R6_NO_DEPRECATED_FIELDS "$no_deprecated" 1 || failed=1

      local no_weapp_html=1
      if grep -nE '<(div|span|img|button|input|textarea|p|select|a)\b' "$REPO/frontend-mobile/src/pages-weapp/payment/Payment.jsx" | grep -vE '(^|:)[0-9]+:[[:space:]]*(//|\*|/\*)' >/dev/null 2>&1; then
        no_weapp_html=0
      fi
      emit R6_NO_WEAPP_RAW_HTML_SRC "$no_weapp_html"
      expect R6_NO_WEAPP_RAW_HTML_SRC "$no_weapp_html" 1 || failed=1

      local exit_val=0
      [ "$consumed" = "1" ] && [ "$no_local" = "1" ] && [ "$no_deprecated" = "1" ] && [ "$no_weapp_html" = "1" ] || exit_val=1
      emit R6_TEST_EXIT "$exit_val"
      expect R6_TEST_EXIT "$exit_val" 0 || failed=1
      return "$failed"
      ;;
    r7)
      ensure_frontend_deps "$MOBILE_DIR" || return 2
      node22_env >/dev/null || return 2
      local failed=0
      local eslint_log="$WORK/r7-eslint.log" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore \
          src/pages/Payment.jsx \
          src/pages-weapp/payment/Payment.jsx \
          src/pages/ReturnSettlement.jsx \
          src/pages/MessageDetail.jsx \
          scripts/page-smoke/settlement-pages-3748.test.jsx \
          scripts/page-smoke/damage-receipt-3602.test.jsx \
          scripts/page-smoke/shortfall-payment-param-3399.test.jsx \
          scripts/page-smoke/payment-repair-success-3405.test.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      info "r7 eslint_rc=$eslint_rc"
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      local eslint_undef
      eslint_undef="$(strip_ansi "$eslint_log" > "$WORK/r7-eslint-clean.log" 2>/dev/null; grep -c 'no-undef' "$eslint_log" 2>/dev/null || true)"
      [ -n "$eslint_undef" ] || eslint_undef=0
      local eslint_undef_exit=0
      [ "$eslint_undef" -eq 0 ] || eslint_undef_exit=1
      emit R7_ESLINT_EXIT "$eslint_exit"
      emit R7_ESLINT_UNDEF "$eslint_undef_exit"
      expect R7_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect R7_ESLINT_UNDEF "$eslint_undef_exit" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then tail -n 80 "$eslint_log" >&2 || true; fi

      rm -rf "$MOBILE_DIR/dist-weapp"
      local weapp_log="$WORK/r7-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      info "r7 build:weapp rc=$weapp_rc"
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      if [ "$weapp_rc" -ne 0 ]; then tail -n 80 "$weapp_log" >&2 || true; fi

      local raw_html_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r7 weapp_raw_html_count=$raw_html_count"
      local raw_html_exit=0
      [ "$raw_html_count" = "0" ] || raw_html_exit=1
      emit R7_WEAPP_BUILD_EXIT "$weapp_exit"
      emit R7_WEAPP_RAW_HTML "$raw_html_exit"
      expect R7_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      expect R7_WEAPP_RAW_HTML "$raw_html_exit" 0 || failed=1

      local regression_log="$WORK/r7-regression.log" regression_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/damage-receipt-3602.test.jsx \
          scripts/page-smoke/shortfall-payment-param-3399.test.jsx \
          scripts/page-smoke/payment-repair-success-3405.test.jsx \
          scripts/page-smoke/missing-param-terminal-3392.test.jsx \
          scripts/page-smoke/fetch-failure-terminal-3414.test.jsx \
          scripts/page-smoke/terminal-state-3514.test.jsx
      ) > "$regression_log" 2>&1 || regression_rc=$?
      info "r7 regression_rc=$regression_rc"
      local regression_exit=0
      [ "$regression_rc" -eq 0 ] || regression_exit=1
      emit R7_REGRESSION_EXIT "$regression_exit"
      expect R7_REGRESSION_EXIT "$regression_exit" 0 || failed=1
      if [ "$regression_rc" -ne 0 ]; then strip_ansi "$regression_log" | tail -n 120 >&2 || true; fi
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
  for m in r1 r2 r3 r4 r5 r6 r7; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5 r6 r7; do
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
