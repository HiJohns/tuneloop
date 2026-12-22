#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3702.sh — evidence runner for #3702
#   小程序端订单管理搜索框无法输入内容（跨端 Taro Input + 搜索按钮/键盘确认）
#
# 用法：bash scripts/verify-3702.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3702/R1-h5-search.txt
#       H5 jsdom render：受控输入、搜索按钮/Enter 跳转、空白不跳转
#   r2  docs/evidence/3702/R2-weapp-search.txt
#       weapp 分支 render：受控输入、搜索按钮调用 Taro.navigateTo、空白不跳转
#   r3  docs/evidence/3702/R3-regression-build.txt
#       Node 22 ESLint + 定向 vitest 回归 + fresh build:h5/build:weapp + wxml 探针
#   r4  docs/evidence/3702/R4-static-docs.txt
#       源码静态断言 + 基线红样 + ui.md 搜索栏口径
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3702/plan.md）。
#   * 重命令（vitest/eslint/build）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4); shift ;;
    *)
      echo "usage: bash scripts/verify-3702.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3702.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3702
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

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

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
  info "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-h5-search.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-weapp-search.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-regression-build.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-static-docs.txt" ;;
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
  [ -e "$MOBILE_DIR/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -e "$MOBILE_DIR/node_modules" ]
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r1-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/staff-orders-search-3702.test.jsx -t "#3702 H5"
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$WORK/r1-vitest.clean.log"
      info "r1 vitest_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      grep -oE '(H5_INPUT_ACCEPTS_TEXT|H5_BUTTON_SEARCH_NAV|H5_ENTER_SEARCH_NAV|H5_BLANK_NO_NAV)=[0-9-]+' \
        "$WORK/r1-vitest.clean.log" > "$tokens_file" || true
      local token
      for token in H5_INPUT_ACCEPTS_TEXT H5_BUTTON_SEARCH_NAV H5_ENTER_SEARCH_NAV H5_BLANK_NO_NAV; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit H5_VITEST_EXIT "$test_exit"
      expect H5_VITEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        info "vitest failure tail:"
        tail -n 60 "$WORK/r1-vitest.clean.log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r2-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/staff-orders-search-3702.test.jsx -t "#3702 WEAPP"
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$WORK/r2-vitest.clean.log"
      info "r2 vitest_exit=$rc"
      local tokens_file="$WORK/r2-tokens.txt"
      grep -oE '(WEAPP_INPUT_ACCEPTS_TEXT|WEAPP_BUTTON_SEARCH_NAV|WEAPP_BLANK_NO_NAV)=[0-9-]+' \
        "$WORK/r2-vitest.clean.log" > "$tokens_file" || true
      local token
      for token in WEAPP_INPUT_ACCEPTS_TEXT WEAPP_BUTTON_SEARCH_NAV WEAPP_BLANK_NO_NAV; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit WEAPP_VITEST_EXIT "$test_exit"
      expect WEAPP_VITEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        info "vitest failure tail:"
        tail -n 60 "$WORK/r2-vitest.clean.log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi

      local eslint_log="$WORK/r3-eslint.log" eslint_json="$WORK/r3-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/StaffOrders.jsx \
          scripts/page-smoke/staff-orders-search-3702.test.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_no_undef
      eslint_no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("999"); process.exit(0); }
        console.log(n);
      ' "$eslint_json" 2>/dev/null || echo 999)"
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r3 eslint_rc=$eslint_rc no_undef=$eslint_no_undef"
      emit MOBILE_ESLINT_EXIT "$eslint_exit"
      emit MOBILE_ESLINT_UNDEF "$eslint_no_undef"
      expect MOBILE_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect MOBILE_ESLINT_UNDEF "$eslint_no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        info "eslint failure tail:"
        tail -n 40 "$eslint_log" >&2 || true
      fi

      local reg_log="$WORK/r3-regression.log" reg_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/staff-orders-search-3702.test.jsx \
          scripts/page-smoke/staff-orders-scrollx-3476.test.jsx \
          scripts/page-smoke/scroll-pagination-3372.test.jsx
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r3 vitest_rc=$reg_rc"
      emit MOBILE_VITEST_EXIT "$reg_exit"
      expect MOBILE_VITEST_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        strip_ansi "$reg_log" > "$WORK/r3-regression.clean.log"
        info "regression failure tail:"
        tail -n 80 "$WORK/r3-regression.clean.log" >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r3-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r3 build:h5 rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        info "build:h5 failure tail:"
        tail -n 40 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r3-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r3 build:weapp rc=$weapp_rc"
      emit MOBILE_WEAPP_BUILD_EXIT "$weapp_exit"
      expect MOBILE_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        info "build:weapp failure tail:"
        tail -n 40 "$weapp_log" >&2 || true
      fi

      local raw_html_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r3 weapp_raw_html_count=$raw_html_count"
      emit WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1
      return "$failed"
      ;;
    r4)
      local src="$REPO/frontend-mobile/src/pages/StaffOrders.jsx"
      local ui="$REPO/docs/spec/ui/ui.md"
      local raw_input=0 taro_input=0 get_input=0 on_confirm=0 baseline_raw=0 doc_ok=1
      raw_input="$(grep -c '<input' "$src" 2>/dev/null || true)"
      raw_input="${raw_input:-0}"
      if grep -Eq "^import .*\\bInput\\b.*from '@tarojs/components'" "$src" 2>/dev/null; then taro_input=1; fi
      if grep -Fq 'getInputValue' "$src" 2>/dev/null; then get_input=1; fi
      if grep -Fq 'onConfirm' "$src" 2>/dev/null; then on_confirm=1; fi
      local base
      base="$(git merge-base origin/develop HEAD 2>/dev/null || git rev-parse origin/develop 2>/dev/null || true)"
      if [ -n "$base" ]; then
        baseline_raw="$(git show "$base:frontend-mobile/src/pages/StaffOrders.jsx" 2>/dev/null | grep -c '<input' || true)"
        baseline_raw="${baseline_raw:-0}"
      fi
      for term in 'Taro Input' '搜索按钮' '空值不跳转'; do
        if ! grep -Fq -- "$term" "$ui" 2>/dev/null; then doc_ok=0; fi
      done
      info "r4 raw_input=$raw_input taro_input=$taro_input get_input=$get_input on_confirm=$on_confirm baseline_raw=$baseline_raw doc_ok=$doc_ok"

      emit STAFF_ORDERS_RAW_INPUT_TAGS "$raw_input"
      emit STAFF_ORDERS_TARO_INPUT_IMPORT "$taro_input"
      emit STAFF_ORDERS_GET_INPUT_VALUE "$get_input"
      emit STAFF_ORDERS_ON_CONFIRM "$on_confirm"
      emit BASELINE_RAW_INPUT_TAGS "$baseline_raw"
      emit DOC_UI_3702 "$doc_ok"
      expect STAFF_ORDERS_RAW_INPUT_TAGS "$raw_input" 0 || failed=1
      expect STAFF_ORDERS_TARO_INPUT_IMPORT "$taro_input" 1 || failed=1
      expect STAFF_ORDERS_GET_INPUT_VALUE "$get_input" 1 || failed=1
      expect STAFF_ORDERS_ON_CONFIRM "$on_confirm" 1 || failed=1
      expect BASELINE_RAW_INPUT_TAGS "$baseline_raw" 1 || failed=1
      expect DOC_UI_3702 "$doc_ok" 1 || failed=1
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
  for m in r1 r2 r3 r4; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4; do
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
    grep -E '^# CHECK:.*MISMATCH' "$body" >&2 || true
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
