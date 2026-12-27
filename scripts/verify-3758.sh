#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3758.sh — evidence runner for #3758
#   PC 订单管理列表/详情返回并展示业务订单号 order_no
#
# 用法：bash scripts/verify-3758.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3758/R1-backend-order-no.txt
#       Go build + 定向接口测试 + 包编译冒烟
#   r2  docs/evidence/3758/R2-pc-order-no-render.txt
#       esbuild + headless Chromium 真实 DOM：列表/详情业务号优先 + 历史回退
#   r3  docs/evidence/3758/R3-pc-wiring-regression.txt
#       PC 源码接线守卫（含变异负例）+ 既有 PC 回归
#   r4  docs/evidence/3758/R4-pc-lint-build.txt
#       PC ESLint(no-undef=0) + fresh npm run build
#   r5  docs/evidence/3758/R5-api-doc-order-no.txt
#       Core Update docs/spec/api/api.md 静态检查
#   all 顺序生成 r1..r5 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3758/plan.md）。
#   * 重命令（go/node/npm/eslint）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3758.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3758.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3758
BACKEND_DIR="$REPO/backend"
PC_DIR="$REPO/frontend-pc"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Go test environment (fresh worktree has no backend/.env; explicit test DB;
# temp/build files under home cache to avoid the small /tmp tmpfs).
export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3758}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3758}"
export GIN_MODE=release
unset TUNELOOP_TEST_ALLOW_SKIP
BUILD_ROOT="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
mkdir -p "$BUILD_ROOT/tmp"
export TMPDIR="$BUILD_ROOT/tmp"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"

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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-order-no.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-pc-order-no-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-pc-wiring-regression.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-pc-lint-build.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-api-doc-order-no.txt" ;;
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
      local build_log="$WORK/r1-go-build.log" build_rc=0
      ( cd "$BACKEND_DIR" || exit 2; heavy go build ./... ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r1 go_build_rc=$build_rc"
      emit BACKEND_BUILD_EXIT "$build_exit"
      expect BACKEND_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 100 "$build_log" >&2 || true
      fi

      local test_log="$WORK/r1-go-test.log" test_rc=0
      ( cd "$BACKEND_DIR" || exit 2; heavy go test ./handlers -run 'TestOrderNoDisplay3758' -count=1 ) > "$test_log" 2>&1 || test_rc=$?
      local test_exit=0
      [ "$test_rc" -eq 0 ] || test_exit=1
      info "r1 go_test_rc=$test_rc"
      emit BACKEND_TARGETED_TEST_EXIT "$test_exit"
      expect BACKEND_TARGETED_TEST_EXIT "$test_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        tail -n 120 "$test_log" >&2 || true
      fi
      cat "$test_log" | grep -E '^(=== RUN|--- PASS|--- FAIL|PASS|FAIL|ok)' >&2 || true

      local smoke_log="$WORK/r1-go-compile.log" smoke_rc=0
      ( cd "$BACKEND_DIR" || exit 2; heavy go test ./... -run '^$' -count=1 ) > "$smoke_log" 2>&1 || smoke_rc=$?
      local smoke_exit=0
      [ "$smoke_rc" -eq 0 ] || smoke_exit=1
      info "r1 go_compile_smoke_rc=$smoke_rc"
      emit BACKEND_COMPILE_SMOKE_EXIT "$smoke_exit"
      expect BACKEND_COMPILE_SMOKE_EXIT "$smoke_exit" 0 || failed=1
      if [ "$smoke_rc" -ne 0 ]; then
        echo "# go compile smoke failure tail:" >&2
        tail -n 120 "$smoke_log" >&2 || true
      fi

      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R1_BACKEND_EXIT "$cmd_exit"
      expect R1_BACKEND_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    r2)
      if ! node22_env >/dev/null; then return 2; fi
      local ui_log="$WORK/r2-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3758-ui.mjs" ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r2 ui_rc=$ui_rc"
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 160 "$ui_log" >&2 || true
      fi
      local tokens=(
        DETAIL_ORDER_NO_VISIBLE DETAIL_BUSINESS_UUID_ABSENT DETAIL_LEGACY_FALLBACK
        LIST_ORDER_NO_VISIBLE LIST_LEGACY_FALLBACK LIST_BUSINESS_UUID_ABSENT
        PC_UI_NO_JS_ERRORS
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$ui_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      emit PC_UI_RENDER_EXIT "$ui_exit"
      expect PC_UI_RENDER_EXIT "$ui_exit" 0 || failed=1
      return "$failed"
      ;;
    r3)
      if ! node22_env >/dev/null; then return 2; fi
      local new_log="$WORK/r3-new-test.log" new_rc=0
      ( cd "$PC_DIR" || exit 2; heavy node --test tests/orderNoDisplay-3758.test.mjs ) > "$new_log" 2>&1 || new_rc=$?
      local new_exit=0
      [ "$new_rc" -eq 0 ] || new_exit=1
      info "r3 new_test_rc=$new_rc"
      if [ "$new_rc" -ne 0 ]; then
        echo "# new test failure tail:" >&2
        tail -n 100 "$new_log" >&2 || true
      fi
      local token v
      for token in LIST_ORDER_NO_FALLBACK_OK DETAIL_ORDER_NO_FALLBACK_OK NEGATIVE_MUTATION_CAUGHT; do
        v="$(tok "$new_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      emit PC_WIRING_TEST_EXIT "$new_exit"
      expect PC_WIRING_TEST_EXIT "$new_exit" 0 || failed=1

      local existing_log="$WORK/r3-existing-tests.log" existing_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy node --test tests/orderDetail-3515.test.mjs tests/orderAmountEdit-3516.test.mjs tests/settlementPresentation-3746.test.mjs
      ) > "$existing_log" 2>&1 || existing_rc=$?
      local existing_exit=0
      [ "$existing_rc" -eq 0 ] || existing_exit=1
      info "r3 existing_tests_rc=$existing_rc"
      if [ "$existing_rc" -ne 0 ]; then
        echo "# existing test failure tail:" >&2
        tail -n 100 "$existing_log" >&2 || true
      fi
      emit PC_EXISTING_TESTS_EXIT "$existing_exit"
      expect PC_EXISTING_TESTS_EXIT "$existing_exit" 0 || failed=1

      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R3_PC_TESTS_EXIT "$cmd_exit"
      expect R3_PC_TESTS_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    r4)
      if ! node22_env >/dev/null; then return 2; fi
      local eslint_log="$WORK/r4-eslint.log" eslint_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint src/pages/OrderManagement.jsx src/pages/OrderDetail.jsx -f json
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      local no_undef
      no_undef="$(grep -o 'no-undef' "$eslint_log" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$no_undef" ] || no_undef=0
      info "r4 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit PC_ESLINT_EXIT "$eslint_exit"
      expect PC_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      emit PC_ESLINT_NO_UNDEF "$no_undef"
      expect PC_ESLINT_NO_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 60 "$eslint_log" >&2 || true
      fi

      rm -rf "$PC_DIR/dist"
      local build_log="$WORK/r4-build.log" build_rc=0
      ( cd "$PC_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r4 build_rc=$build_rc"
      emit PC_BUILD_EXIT "$build_exit"
      expect PC_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 80 "$build_log" >&2 || true
      fi

      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R4_LINT_BUILD_EXIT "$cmd_exit"
      expect R4_LINT_BUILD_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    r5)
      local doc="$REPO/docs/spec/api/api.md"
      local detail_ok=0 list_ok=0
      if [ -f "$doc" ]; then
        if awk '/^### 6\.5 订单详情/{f=1} /^### 6\.6 /{f=0} f && /"order_no"/{found=1} END{exit found?0:1}' "$doc"; then
          detail_ok=1
        fi
        if awk '/GET \/api\/merchant\/orders/ && /order_no/{found=1} END{exit found?0:1}' "$doc"; then
          list_ok=1
        fi
      fi
      emit API_DOC_DETAIL_ORDER_NO "$detail_ok"
      expect API_DOC_DETAIL_ORDER_NO "$detail_ok" 1 || failed=1
      emit API_DOC_LIST_ORDER_NO "$list_ok"
      expect API_DOC_LIST_ORDER_NO "$list_ok" 1 || failed=1
      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit API_DOC_CHECK_EXIT "$cmd_exit"
      expect API_DOC_CHECK_EXIT "$cmd_exit" 0 || failed=1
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
