#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3822.sh — evidence runner for #3822
#   [PC] 待支付订单金额修改：金额数字输入（InputNumber）+ 预填当前原值
#
# 用法：bash scripts/verify-3822.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3822/R1-pc-amount-input-dom.txt
#       esbuild + headless Chromium 真实 DOM：数字输入/预填/非法输入即时提示与阻断/
#       两位小数/预览与应付/仅变化字段 PUT/成功后刷新重开预填/未改金额阻止/清空不发送
#   r2  docs/evidence/3822/R2-unit-regression.txt
#       Node 22 node --test 纯函数 + 页面接线守卫 + 4 个变异负例 + 既有回归
#   r3  docs/evidence/3822/R3-lint-build.txt
#       Node 22 ESLint（error/no-undef=0）+ fresh vite build
#   r4  docs/evidence/3822/R4-docs.txt
#       核心文档 docs/spec/ui/ui.md §3.33.1 静态契约审计
#   all 顺序生成 r1..r4 并统一对账
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3822/plan.md）。
#   * 重命令（Chromium/ESLint/build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3822.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3822.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3822
PC_DIR="$REPO/frontend-pc"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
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

pick_node() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME"/.nvm/versions/node/v22.*/bin/node "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

NODE="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
export PATH="$(dirname "$NODE"):$PATH"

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

tok() { # tok <tokens-file> <NAME> — last value; missing => 0
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-pc-amount-input-dom.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-unit-regression.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-lint-build.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-docs.txt" ;;
  esac
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      local ui_log="$WORK/r1-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy "$NODE" "$REPO/scripts/verify-3822-ui.mjs" ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r1 ui_rc=$ui_rc"
      emit PC_UI_EXIT "$ui_exit"
      expect PC_UI_EXIT "$ui_exit" 0 || failed=1
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 120 "$ui_log" >&2 || true
      fi
      local token v
      for token in PC_AMOUNT_INPUTS_NUMERIC PC_PREFILL_VALUES PC_REJECTS_NON_NUMERIC \
                   PC_REJECTS_NEGATIVE PC_INVALID_SUBMIT_BLOCKED PC_TWO_DECIMALS \
                   PC_PREVIEW_AND_PAYABLE PC_CHANGED_ONLY_PAYLOAD PC_SAVE_SUCCESS_REFRESH \
                   PC_PREFILL_REFRESHED PC_UNCHANGED_NO_MODIFY PC_CLEAR_KEEPS_UNMODIFIED \
                   PC_NO_JS_ERRORS; do
        v="$(tok "$ui_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r2)
      local token_file="$WORK/r2-tokens.txt" test_log="$WORK/r2-node-test.log" test_rc=0
      : > "$token_file"
      ( cd "$PC_DIR" || exit 2
        VERIFY_TOKEN_FILE="$token_file" heavy "$NODE" --test \
          tests/orderAmountEdit-3822.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      local node_exit=0
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r2 node_test_rc=$test_rc"
      emit PC_UNIT_TEST_EXIT "$node_exit"
      expect PC_UNIT_TEST_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        tail -n 100 "$test_log" >&2 || true
      fi
      local token v
      for token in PC_UNIT_PREFILL PC_UNIT_VALIDATE PC_UNIT_BODY PC_UNIT_WIRING PC_UNIT_NEGATIVE_RED; do
        v="$(tok "$token_file" "$token")"
        if [ "$v" = "0" ] && grep -qE "^${token}=" "$test_log" 2>/dev/null; then
          v="$(tok "$test_log" "$token")"
        fi
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done

      local reg_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy "$NODE" --test tests/orderAmountEdit-3516.test.mjs \
          tests/orderDetail-3515.test.mjs tests/orderDetail-3759.test.mjs \
          tests/settlementPresentation-3746.test.mjs
      ) > "$WORK/r2-regression.log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r2 regression_rc=$reg_rc"
      emit PC_REGRESSION_TESTS_EXIT "$reg_exit"
      expect PC_REGRESSION_TESTS_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        echo "# regression failure tail:" >&2
        tail -n 100 "$WORK/r2-regression.log" >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      local eslint_log="$WORK/r3-eslint.log" eslint_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy "$NODE" ./node_modules/.bin/eslint src/pages/OrderDetail.jsx src/utils/orderAmountEdit.js
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_exit=0 errors=0 noundef=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      errors="$(grep -oE '[0-9]+ error' "$eslint_log" 2>/dev/null | tail -n 1 | grep -oE '[0-9]+' || true)"
      [ -n "$errors" ] || errors=0
      noundef="$(grep -c 'no-undef' "$eslint_log" 2>/dev/null || true)"
      [ -n "$noundef" ] || noundef=0
      info "r3 eslint_rc=$eslint_rc errors=$errors noundef=$noundef"
      emit R3_ESLINT_ERRORS "$errors"
      emit R3_ESLINT_NOUNDEF "$noundef"
      emit R3_ESLINT_EXIT "$eslint_exit"
      expect R3_ESLINT_ERRORS "$errors" 0 || failed=1
      expect R3_ESLINT_NOUNDEF "$noundef" 0 || failed=1
      expect R3_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 60 "$eslint_log" >&2 || true
      fi

      local build_log="$WORK/r3-build.log" build_rc=0
      ( cd "$PC_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0 build_index=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      [ -f "$PC_DIR/dist/index.html" ] && build_index=1
      info "r3 build_rc=$build_rc build_index=$build_index"
      emit R3_BUILD_EXIT "$build_exit"
      emit R3_BUILD_INDEX "$build_index"
      expect R3_BUILD_EXIT "$build_exit" 0 || failed=1
      expect R3_BUILD_INDEX "$build_index" 1 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 60 "$build_log" >&2 || true
      fi
      local lint_build_exit=0
      [ "$failed" -eq 0 ] || lint_build_exit=1
      emit R3_LINT_BUILD_EXIT "$lint_build_exit"
      expect R3_LINT_BUILD_EXIT "$lint_build_exit" 0 || failed=1
      return "$failed"
      ;;
    r4)
      local ui_doc="$REPO/docs/spec/ui/ui.md"
      local numeric_input=0 prefill=0 invalid_message=0 unchanged=0
      if grep -qF '#3822' "$ui_doc" && grep -qF 'InputNumber' "$ui_doc" \
         && grep -qF '数字输入' "$ui_doc" && grep -qF 'min=0' "$ui_doc" \
         && grep -qF 'precision=2' "$ui_doc"; then
        numeric_input=1
      fi
      if grep -qF '预填当前订单原值' "$ui_doc"; then
        prefill=1
      fi
      if grep -qF '请输入不小于 0 的金额（最多两位小数）' "$ui_doc"; then
        invalid_message=1
      fi
      if grep -qF '视为「不修改」' "$ui_doc" \
         && grep -qF '仅携带实际发生变化的金额字段' "$ui_doc"; then
        unchanged=1
      fi
      emit DOC_UI_NUMERIC_INPUT "$numeric_input"
      emit DOC_UI_PREFILL "$prefill"
      emit DOC_UI_INVALID_MESSAGE "$invalid_message"
      emit DOC_UI_UNCHANGED_SEMANTICS "$unchanged"
      expect DOC_UI_NUMERIC_INPUT "$numeric_input" 1 || failed=1
      expect DOC_UI_PREFILL "$prefill" 1 || failed=1
      expect DOC_UI_INVALID_MESSAGE "$invalid_message" 1 || failed=1
      expect DOC_UI_UNCHANGED_SEMANTICS "$unchanged" 1 || failed=1
      local doc_exit=0
      [ "$failed" -eq 0 ] || doc_exit=1
      emit R4_DOC_AUDIT_EXIT "$doc_exit"
      expect R4_DOC_AUDIT_EXIT "$doc_exit" 0 || failed=1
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
