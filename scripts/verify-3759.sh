#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3759.sh — evidence runner for #3759
#   PC/H5/weapp 订单详情退款方式中文化
#
# 用法：bash scripts/verify-3759.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3759/R1-pc-refund-method-render.txt
#       esbuild + headless Chromium 真实 DOM：退款方式中文化/空值/未知/原值不泄露
#   r2  docs/evidence/3759/R2-mobile-h5-refund-method-render.txt
#       vitest jsdom 真实 render：H5 订单详情退款方式（-t "3759 H5"）
#   r3  docs/evidence/3759/R3-mobile-weapp-refund-method-render.txt
#       vitest jsdom + weapp platform mock 真实 render（-t "3759 WEAPP"）
#   r4  docs/evidence/3759/R4-regression-tests.txt
#       PC node --test 新增 + 既有回归 + 移动端纯函数 + 既有 page-smoke 回归
#   r5  docs/evidence/3759/R5-lint-build.txt
#       ESLint + PC build + 移动端 fresh build:h5/build:weapp + wxml 原生 HTML 探针
#   all 顺序生成 r1..r5 并统一对账回写 RESULT 行
#
# 约定（#3046）：首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
# （verify_lib_finish 对账；token 唯一源 = docs/evidence/3759/plan.md）；
# 重命令（node/npm/eslint）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3759.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3759.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3759
PC_DIR="$REPO/frontend-pc"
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
    r1) printf '%s\n' "$OUT_DIR/R1-pc-refund-method-render.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-mobile-h5-refund-method-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-mobile-weapp-refund-method-render.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-regression-tests.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-lint-build.txt" ;;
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

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      if ! node22_env >/dev/null; then return 2; fi
      local ui_log="$WORK/r1-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3759-ui.mjs" ) > "$ui_log" 2>&1 || ui_rc=$?
      info "r1 ui_rc=$ui_rc"
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 160 "$ui_log" >&2 || true
      fi
      local tokens=(
        PC_REFUND_METHOD_WECHAT PC_REFUND_METHOD_CASH PC_REFUND_METHOD_GIFT
        PC_REFUND_METHOD_EMPTY PC_REFUND_METHOD_UNKNOWN PC_RAW_METHOD_ABSENT
        PC_NO_JS_ERRORS
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$ui_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local exit_token=0
      [ "$ui_rc" -eq 0 ] || exit_token=1
      emit PC_RENDER_EXIT "$exit_token"
      expect PC_RENDER_EXIT "$exit_token" 0 || failed=1
      [ "$ui_rc" -eq 0 ] || failed=1
      return "$failed"
      ;;
    r2)
      ensure_frontend_deps "$MOBILE_DIR" || return 2
      node22_env >/dev/null || return 2
      local log="$WORK/r2-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/order-detail-refund-method-3759.test.jsx -t "3759 H5"
      ) > "$log" 2>&1 || rc=$?
      info "r2 vitest_exit=$rc"
      local clean="$WORK/r2-clean.log"
      strip_ansi "$log" > "$clean"
      if [ "$rc" -ne 0 ]; then tail -n 120 "$clean" >&2 || true; fi
      local tokens=(
        H5_REFUND_METHOD_WECHAT H5_REFUND_METHOD_CASH H5_REFUND_METHOD_GIFT
        H5_REFUND_METHOD_EMPTY H5_REFUND_METHOD_UNKNOWN H5_RAW_METHOD_ABSENT
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$clean" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit H5_RENDER_EXIT "$exit_token"
      expect H5_RENDER_EXIT "$exit_token" 0 || failed=1
      [ "$rc" -eq 0 ] || failed=1
      return "$failed"
      ;;
    r3)
      ensure_frontend_deps "$MOBILE_DIR" || return 2
      node22_env >/dev/null || return 2
      local log="$WORK/r3-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/order-detail-refund-method-3759.test.jsx -t "3759 WEAPP"
      ) > "$log" 2>&1 || rc=$?
      info "r3 vitest_exit=$rc"
      local clean="$WORK/r3-clean.log"
      strip_ansi "$log" > "$clean"
      if [ "$rc" -ne 0 ]; then tail -n 120 "$clean" >&2 || true; fi
      local tokens=(
        WEAPP_REFUND_METHOD_WECHAT WEAPP_REFUND_METHOD_CASH WEAPP_REFUND_METHOD_GIFT
        WEAPP_REFUND_METHOD_EMPTY WEAPP_REFUND_METHOD_UNKNOWN WEAPP_RAW_METHOD_ABSENT
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$clean" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit WEAPP_RENDER_EXIT "$exit_token"
      expect WEAPP_RENDER_EXIT "$exit_token" 0 || failed=1
      [ "$rc" -eq 0 ] || failed=1
      return "$failed"
      ;;
    r4)
      ensure_frontend_deps "$PC_DIR" || return 2
      ensure_frontend_deps "$MOBILE_DIR" || return 2
      node22_env >/dev/null || return 2

      local pc_unit_log="$WORK/r4-pc-unit.log" pc_unit_rc=0
      ( cd "$PC_DIR" || exit 2; heavy node --test tests/orderDetail-3759.test.mjs ) > "$pc_unit_log" 2>&1 || pc_unit_rc=$?
      info "r4 pc_unit_rc=$pc_unit_rc"
      if [ "$pc_unit_rc" -ne 0 ]; then tail -n 100 "$pc_unit_log" >&2 || true; fi
      local pc_unit_token=0
      [ "$pc_unit_rc" -eq 0 ] || pc_unit_token=1
      emit PC_UNIT_TEST_EXIT "$pc_unit_token"
      expect PC_UNIT_TEST_EXIT "$pc_unit_token" 0 || failed=1
      [ "$pc_unit_rc" -eq 0 ] || failed=1

      local pc_existing_log="$WORK/r4-pc-existing.log" pc_existing_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy node --test tests/settlementPresentation-3746.test.mjs tests/orderDetail-3515.test.mjs tests/orderAmountEdit-3516.test.mjs
      ) > "$pc_existing_log" 2>&1 || pc_existing_rc=$?
      info "r4 pc_existing_rc=$pc_existing_rc"
      if [ "$pc_existing_rc" -ne 0 ]; then tail -n 100 "$pc_existing_log" >&2 || true; fi
      local pc_existing_token=0
      [ "$pc_existing_rc" -eq 0 ] || pc_existing_token=1
      emit PC_EXISTING_TESTS_EXIT "$pc_existing_token"
      expect PC_EXISTING_TESTS_EXIT "$pc_existing_token" 0 || failed=1
      [ "$pc_existing_rc" -eq 0 ] || failed=1

      local mobile_unit_log="$WORK/r4-mobile-unit.log" mobile_unit_rc=0
      ( cd "$MOBILE_DIR" || exit 2; heavy node --test src/utils/settlementPresentation.test.mjs ) > "$mobile_unit_log" 2>&1 || mobile_unit_rc=$?
      info "r4 mobile_unit_rc=$mobile_unit_rc"
      if [ "$mobile_unit_rc" -ne 0 ]; then tail -n 100 "$mobile_unit_log" >&2 || true; fi
      local mobile_unit_token=0
      [ "$mobile_unit_rc" -eq 0 ] || mobile_unit_token=1
      emit MOBILE_UNIT_TEST_EXIT "$mobile_unit_token"
      expect MOBILE_UNIT_TEST_EXIT "$mobile_unit_token" 0 || failed=1
      [ "$mobile_unit_rc" -eq 0 ] || failed=1

      local mobile_existing_log="$WORK/r4-mobile-existing.log" mobile_existing_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/order-detail-settlement-3747.test.jsx \
          scripts/page-smoke/order-refund-split-3584.test.jsx \
          scripts/page-smoke/order-detail-settlement-status-3710.test.jsx \
          scripts/page-smoke/order-detail-refund-staff-3619.test.jsx
      ) > "$mobile_existing_log" 2>&1 || mobile_existing_rc=$?
      info "r4 mobile_existing_rc=$mobile_existing_rc"
      if [ "$mobile_existing_rc" -ne 0 ]; then strip_ansi "$mobile_existing_log" | tail -n 140 >&2 || true; fi
      local mobile_existing_token=0
      [ "$mobile_existing_rc" -eq 0 ] || mobile_existing_token=1
      emit MOBILE_EXISTING_TESTS_EXIT "$mobile_existing_token"
      expect MOBILE_EXISTING_TESTS_EXIT "$mobile_existing_token" 0 || failed=1
      [ "$mobile_existing_rc" -eq 0 ] || failed=1

      local regression_exit=0
      [ "$failed" -eq 0 ] || regression_exit=1
      emit R4_REGRESSION_EXIT "$regression_exit"
      expect R4_REGRESSION_EXIT "$regression_exit" 0 || failed=1
      return "$failed"
      ;;
    r5)
      ensure_frontend_deps "$PC_DIR" || return 2
      ensure_frontend_deps "$MOBILE_DIR" || return 2
      node22_env >/dev/null || return 2

      local pc_eslint_log="$WORK/r5-pc-eslint.log" pc_eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint src/pages/OrderDetail.jsx src/utils/settlementPresentation.js
      ) > "$pc_eslint_log" 2>&1 || pc_eslint_rc=$?
      info "r5 pc_eslint_rc=$pc_eslint_rc"
      if [ "$pc_eslint_rc" -ne 0 ]; then tail -n 80 "$pc_eslint_log" >&2 || true; fi
      local pc_eslint_exit=0
      [ "$pc_eslint_rc" -eq 0 ] || pc_eslint_exit=1
      emit PC_ESLINT_EXIT "$pc_eslint_exit"
      expect PC_ESLINT_EXIT "$pc_eslint_exit" 0 || failed=1

      rm -rf "$PC_DIR/dist"
      local pc_build_log="$WORK/r5-pc-build.log" pc_build_rc=0
      (
        cd "$PC_DIR" || exit 2
        TMPDIR="$WORK/tmp" heavy npm run build
      ) > "$pc_build_log" 2>&1 || pc_build_rc=$?
      info "r5 pc_build_rc=$pc_build_rc"
      if [ "$pc_build_rc" -ne 0 ]; then tail -n 80 "$pc_build_log" >&2 || true; fi
      local pc_build_exit=0
      [ "$pc_build_rc" -eq 0 ] || pc_build_exit=1
      emit PC_BUILD_EXIT "$pc_build_exit"
      expect PC_BUILD_EXIT "$pc_build_exit" 0 || failed=1

      local mobile_eslint_log="$WORK/r5-mobile-eslint.log" mobile_eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore \
          src/pages/OrderDetail.jsx \
          src/pages-weapp/order-detail/OrderDetail.jsx \
          src/utils/refundDisplay.js
      ) > "$mobile_eslint_log" 2>&1 || mobile_eslint_rc=$?
      info "r5 mobile_eslint_rc=$mobile_eslint_rc"
      if [ "$mobile_eslint_rc" -ne 0 ]; then tail -n 80 "$mobile_eslint_log" >&2 || true; fi
      local mobile_eslint_exit=0
      [ "$mobile_eslint_rc" -eq 0 ] || mobile_eslint_exit=1
      emit MOBILE_ESLINT_EXIT "$mobile_eslint_exit"
      expect MOBILE_ESLINT_EXIT "$mobile_eslint_exit" 0 || failed=1

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_build_log="$WORK/r5-build-h5.log" h5_build_rc=0
      ( cd "$MOBILE_DIR" || exit 2; heavy npm run build:h5 ) > "$h5_build_log" 2>&1 || h5_build_rc=$?
      info "r5 build:h5_rc=$h5_build_rc"
      if [ "$h5_build_rc" -ne 0 ]; then tail -n 80 "$h5_build_log" >&2 || true; fi
      local h5_build_exit=0
      [ "$h5_build_rc" -eq 0 ] || h5_build_exit=1
      emit MOBILE_H5_BUILD_EXIT "$h5_build_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_build_exit" 0 || failed=1

      local weapp_build_log="$WORK/r5-build-weapp.log" weapp_build_rc=0
      ( cd "$MOBILE_DIR" || exit 2; heavy npm run build:weapp ) > "$weapp_build_log" 2>&1 || weapp_build_rc=$?
      info "r5 build:weapp_rc=$weapp_build_rc"
      if [ "$weapp_build_rc" -ne 0 ]; then tail -n 80 "$weapp_build_log" >&2 || true; fi
      local weapp_build_exit=0
      [ "$weapp_build_rc" -eq 0 ] || weapp_build_exit=1
      emit MOBILE_WEAPP_BUILD_EXIT "$weapp_build_exit"
      expect MOBILE_WEAPP_BUILD_EXIT "$weapp_build_exit" 0 || failed=1

      local raw_html_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r5 weapp_raw_html_count=$raw_html_count"
      emit MOBILE_WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect MOBILE_WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1

      local lint_build_exit=0
      [ "$failed" -eq 0 ] || lint_build_exit=1
      emit R5_LINT_BUILD_EXIT "$lint_build_exit"
      expect R5_LINT_BUILD_EXIT "$lint_build_exit" 0 || failed=1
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
