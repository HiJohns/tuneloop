#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3781.sh — evidence runner for #3781
#   PC 商户分账配置：比例数字输入（0–100）/启用开关语义/后端范围校验
#
# 用法：bash scripts/verify-3781.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3781/R1-backend-ratio-switch.txt
#       Go 定向真实 handler 测试：0/100 接受、-0.01/100.01 拒绝 400/40002 不落库、
#       is_enabled=false 保存后 GET 保留配置且返回 false
#   r2  docs/evidence/3781/R2-pc-dom.txt
#       esbuild + headless Chromium 真实 DOM：数字输入/%后缀/150 校验阻断/30 保存/
#       开关说明/关闭保存重读一致/无 JS 错误
#   r3  docs/evidence/3781/R3-frontend-unit.txt
#       Node 22 node --test 纯函数 + 页面接线守卫 + 既有 #3330/#3636 回归
#   r4  docs/evidence/3781/R4-docs.txt
#       核心文档静态审计（docs/spec/ui/ui.md + docs/spec/api/api.md）
#   r5  docs/evidence/3781/R5-lint-build.txt
#       Node 22 ESLint（errorCount=0）+ vite build
#   all 顺序生成 r1..r5 并统一对账
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3781/plan.md）。
#   * 重命令（go test/Chromium/ESLint/build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3781.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3781.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3781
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

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3781}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3781}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-ratio-switch.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-pc-dom.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-frontend-unit.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-docs.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-lint-build.txt" ;;
  esac
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      go_env
      local log="$WORK/r1.log" rc=0 guard_out guard_rc tests_ran=0
      ( cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run 'TestSettlementConfig_RatioRangeAndSwitch_3781' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      printf '# --- cd backend && go test ./handlers -run TestSettlementConfig_RatioRangeAndSwitch_3781 -count=1 -v (exit=%s) ---\n' "$rc"
      cat "$log"
      guard_out="$(bash "$REPO/scripts/go-test-guard.sh" --log "$log" "r1" 2>&1)"
      guard_rc=$?
      printf '# go-test-guard exit=%s\n%s\n' "$guard_rc" "$guard_out"
      if [ "$guard_rc" = "0" ] && printf '%s\n' "$guard_out" | grep -qE '^TESTS_EXECUTED=[1-9]'; then
        tests_ran=1
      fi
      local go_exit=0
      [ "$rc" -eq 0 ] || go_exit=1
      emit R1_GO_TEST_EXIT "$go_exit"
      emit R1_TESTS_RAN "$tests_ran"
      expect R1_GO_TEST_EXIT "$go_exit" 0 || failed=1
      expect R1_TESTS_RAN "$tests_ran" 1 || failed=1
      local token v
      for token in R1_RATIO_ZERO_OK R1_RATIO_HUNDRED_OK R1_RATIO_NEGATIVE_REJECTED \
                   R1_RATIO_OVER_REJECTED R1_RATIO_OVER_CODE R1_RATIO_REJECT_NOT_PERSISTED \
                   R1_SWITCH_OFF_SAVED R1_SWITCH_OFF_RELOADED R1_CONFIG_RETAINED_ON_DISABLE; do
        v="$(tok "$log" "$token")"
        emit "$token" "$v"
        case "$token" in
          R1_RATIO_ZERO_OK|R1_RATIO_HUNDRED_OK|R1_SWITCH_OFF_SAVED) expect "$token" "$v" 200 || failed=1 ;;
          R1_RATIO_NEGATIVE_REJECTED|R1_RATIO_OVER_REJECTED) expect "$token" "$v" 400 || failed=1 ;;
          R1_RATIO_OVER_CODE) expect "$token" "$v" 40002 || failed=1 ;;
          R1_RATIO_REJECT_NOT_PERSISTED|R1_CONFIG_RETAINED_ON_DISABLE) expect "$token" "$v" 1 || failed=1 ;;
          R1_SWITCH_OFF_RELOADED) expect "$token" "$v" 0 || failed=1 ;;
        esac
      done
      return "$failed"
      ;;
    r2)
      local ui_log="$WORK/r2-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy "$NODE" "$REPO/scripts/verify-3781-ui.mjs" ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r2 ui_rc=$ui_rc"
      emit R2_UI_EXIT "$ui_exit"
      expect R2_UI_EXIT "$ui_exit" 0 || failed=1
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 120 "$ui_log" >&2 || true
      fi
      local pair token src
      for pair in \
        "R2_NUMBER_INPUT_PRESENT:UI3781_NUMBER_INPUT_PRESENT" \
        "R2_INPUT_PERCENT_SUFFIX:UI3781_INPUT_PERCENT_SUFFIX" \
        "R2_INVALID_OVER_SHOWS_ERROR:UI3781_INVALID_OVER_SHOWS_ERROR" \
        "R2_INVALID_SUBMIT_BLOCKED:UI3781_INVALID_SUBMIT_BLOCKED" \
        "R2_VALID_RATIO_SAVED:UI3781_VALID_RATIO_SAVED" \
        "R2_SWITCH_HINT_TEXT:UI3781_SWITCH_HINT_TEXT" \
        "R2_SWITCH_OFF_SAVED:UI3781_SWITCH_OFF_SAVED" \
        "R2_SWITCH_OFF_RELOADED:UI3781_SWITCH_OFF_RELOADED" \
        "R2_NO_JS_ERRORS:UI3781_NO_JS_ERRORS"; do
        token="${pair%%:*}"
        src="${pair##*:}"
        local v
        v="$(tok "$ui_log" "$src")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r3)
      local token_file="$WORK/r3-tokens.txt" test_log="$WORK/r3-node-test.log" test_rc=0
      : > "$token_file"
      ( cd "$PC_DIR" || exit 2
        VERIFY_TOKEN_FILE="$token_file" heavy "$NODE" --test \
          tests/settlementForm-3781.test.mjs tests/settlementWiring-3781.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      local node_exit=0
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r3 node_test_rc=$test_rc"
      emit R3_NODE_TEST_EXIT "$node_exit"
      expect R3_NODE_TEST_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        tail -n 100 "$test_log" >&2 || true
      fi
      local token v
      for token in R3_RATIO_ZERO_VALID R3_RATIO_HUNDRED_VALID R3_RATIO_NEGATIVE_INVALID \
                   R3_RATIO_OVER_INVALID R3_RATIO_NON_NUMBER_INVALID R3_HINT_SINGLE_SOURCE \
                   R3_PAGE_USES_INPUT_NUMBER R3_PAGE_USES_VALIDATOR R3_PAGE_HINT_WIRED; do
        v="$(tok "$token_file" "$token")"
        if [ "$v" = "0" ] && grep -qE "^${token}=" "$test_log" 2>/dev/null; then
          v="$(tok "$test_log" "$token")"
        fi
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done

      local reg3330_rc=0 reg3636_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy "$NODE" --test tests/operationOutcomeWiring-3330.test.mjs
      ) > "$WORK/r3-reg-3330.log" 2>&1 || reg3330_rc=$?
      local reg3330_exit=0
      [ "$reg3330_rc" -eq 0 ] || reg3330_exit=1
      info "r3 regression_3330_rc=$reg3330_rc"
      emit R3_REGRESSION_3330_EXIT "$reg3330_exit"
      expect R3_REGRESSION_3330_EXIT "$reg3330_exit" 0 || failed=1
      ( cd "$PC_DIR" || exit 2
        heavy "$NODE" --test tests/merchantDeleteFailure-3636.test.mjs
      ) > "$WORK/r3-reg-3636.log" 2>&1 || reg3636_rc=$?
      local reg3636_exit=0
      [ "$reg3636_rc" -eq 0 ] || reg3636_exit=1
      info "r3 regression_3636_rc=$reg3636_rc"
      emit R3_REGRESSION_3636_EXIT "$reg3636_exit"
      expect R3_REGRESSION_3636_EXIT "$reg3636_exit" 0 || failed=1
      return "$failed"
      ;;
    r4)
      local ui_doc="$REPO/docs/spec/ui/ui.md" api_doc="$REPO/docs/spec/api/api.md"
      local ratio_range=0 switch_hint=0 backend_enforce=0 api_range=0
      if grep -qF '#3781' "$ui_doc" && grep -qF '0–100' "$ui_doc" \
         && grep -qF 'InputNumber' "$ui_doc" && grep -qF '数字输入' "$ui_doc"; then
        ratio_range=1
      fi
      if grep -qF '仅启用后参与分账；关闭保留配置但暂不生效' "$ui_doc" \
         && grep -qF '启用分账配置' "$ui_doc"; then
        switch_hint=1
      fi
      if grep -qF '400/40002' "$ui_doc" && grep -qF '分账比例必须在 0–100 之间' "$ui_doc" \
         && grep -qF '同口径强校验' "$ui_doc"; then
        backend_enforce=1
      fi
      if grep -qF 'GET /api/admin/merchant/:id/settlement' "$api_doc" \
         && grep -qF 'PUT /api/admin/merchant/:id/settlement' "$api_doc" \
         && grep -qF '40002' "$api_doc" \
         && grep -qF '分账比例必须在 0–100 之间' "$api_doc" \
         && grep -qF 'is_enabled=false' "$api_doc" \
         && grep -qF '保留' "$api_doc" && grep -qF '不生效' "$api_doc"; then
        api_range=1
      fi
      emit R4_UI_SPEC_RATIO_RANGE "$ratio_range"
      emit R4_UI_SPEC_SWITCH_HINT "$switch_hint"
      emit R4_UI_SPEC_BACKEND_ENFORCE "$backend_enforce"
      emit R4_API_SPEC_RANGE_40002 "$api_range"
      expect R4_UI_SPEC_RATIO_RANGE "$ratio_range" 1 || failed=1
      expect R4_UI_SPEC_SWITCH_HINT "$switch_hint" 1 || failed=1
      expect R4_UI_SPEC_BACKEND_ENFORCE "$backend_enforce" 1 || failed=1
      expect R4_API_SPEC_RANGE_40002 "$api_range" 1 || failed=1
      local doc_exit=0
      [ "$failed" -eq 0 ] || doc_exit=1
      emit R4_DOC_AUDIT_EXIT "$doc_exit"
      expect R4_DOC_AUDIT_EXIT "$doc_exit" 0 || failed=1
      return "$failed"
      ;;
    r5)
      local eslint_log="$WORK/r5-eslint.log" eslint_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy "$NODE" ./node_modules/.bin/eslint src/pages/MerchantManagement.jsx src/utils/settlementForm.js
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_exit=0 errors=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      errors="$(grep -oE '[0-9]+ error' "$eslint_log" 2>/dev/null | tail -n 1 | grep -oE '[0-9]+' || true)"
      [ -n "$errors" ] || errors=0
      info "r5 eslint_rc=$eslint_rc errors=$errors"
      emit R5_ESLINT_ERRORS "$errors"
      emit R5_ESLINT_EXIT "$eslint_exit"
      expect R5_ESLINT_ERRORS "$errors" 0 || failed=1
      expect R5_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 60 "$eslint_log" >&2 || true
      fi

      local build_log="$WORK/r5-build.log" build_rc=0
      ( cd "$PC_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0 build_index=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      [ -f "$PC_DIR/dist/index.html" ] && build_index=1
      info "r5 build_rc=$build_rc build_index=$build_index"
      emit R5_BUILD_EXIT "$build_exit"
      emit R5_BUILD_INDEX "$build_index"
      expect R5_BUILD_EXIT "$build_exit" 0 || failed=1
      expect R5_BUILD_INDEX "$build_index" 1 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 60 "$build_log" >&2 || true
      fi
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
