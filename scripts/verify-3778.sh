#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3778.sh — evidence runner for #3778
#   PC 人员管理列表展示名（display_name）后端返回 + 前端展示
#
# 用法：bash scripts/verify-3778.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3778/R1-backend-display-name.txt
#       Go build + 定向接口测试 + 包编译冒烟
#   r2  docs/evidence/3778/R2-pc-display-render.txt
#       esbuild + headless Chromium 真实 DOM：展示名列/个人姓名/回退
#   r3  docs/evidence/3778/R3-pc-lint-build.txt
#       PC 纯函数/列接线守卫（含变异负例）+ ESLint(no-undef=0) + fresh build
#   r4  docs/evidence/3778/R4-docs.txt
#       Core Update 文档静态检查 + 端点检查
#   all 顺序生成 r1..r4 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3778/plan.md）。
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
    r1|r2|r3|r4) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4); shift ;;
    *)
      echo "usage: bash scripts/verify-3778.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3778.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3778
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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3778}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3778}"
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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-display-name.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-pc-display-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-pc-lint-build.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-docs.txt" ;;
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
      emit R1_BUILD_EXIT "$build_exit"
      expect R1_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 100 "$build_log" >&2 || true
      fi

      local test_log="$WORK/r1-go-test.log" test_rc=0
      ( cd "$BACKEND_DIR" || exit 2; heavy go test ./handlers \
        -run 'TestStaffMembersDisplayName3778|TestStaffMembersDisplayNameTenantIsolation3778|TestListStaffDisplayName3778' \
        -count=1 -v ) > "$test_log" 2>&1 || test_rc=$?
      local test_exit=0
      [ "$test_rc" -eq 0 ] || test_exit=1
      info "r1 go_test_rc=$test_rc"
      emit R1_TARGETED_TEST_EXIT "$test_exit"
      expect R1_TARGETED_TEST_EXIT "$test_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        tail -n 160 "$test_log" >&2 || true
      fi
      grep -E '^(=== RUN|--- PASS|--- FAIL|PASS|FAIL|ok)' "$test_log" >&2 || true

      local tokens=(
        R1_MEMBERS_ORG_NICKNAME_SHOWN R1_MEMBERS_PERSONAL_NAME_KEPT
        R1_MEMBERS_FALLBACK_PERSONAL_NAME R1_MEMBERS_NOT_PERSONAL_NICKNAME
        R1_MEMBERS_CLEARED_FALLBACK R1_STAFF_LIST_ORG_NICKNAME_SHOWN
        R1_STAFF_LIST_PERSONAL_NAME_KEPT R1_TENANT_A_DISPLAY
        R1_TENANT_B_DISPLAY R1_TENANT_ISOLATION
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$test_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local cases
      cases="$(grep -cE '^--- PASS:' "$test_log" 2>/dev/null || true)"
      [ -n "$cases" ] || cases=0
      emit R1_CASES_PASSED "$cases"
      expect R1_CASES_PASSED "$cases" 3 || failed=1

      local smoke_log="$WORK/r1-go-compile.log" smoke_rc=0
      ( cd "$BACKEND_DIR" || exit 2; heavy go test ./... -run '^$' -count=1 ) > "$smoke_log" 2>&1 || smoke_rc=$?
      local smoke_exit=0
      [ "$smoke_rc" -eq 0 ] || smoke_exit=1
      info "r1 go_compile_smoke_rc=$smoke_rc"
      emit R1_COMPILE_SMOKE_EXIT "$smoke_exit"
      expect R1_COMPILE_SMOKE_EXIT "$smoke_exit" 0 || failed=1
      if [ "$smoke_rc" -ne 0 ]; then
        echo "# go compile smoke failure tail:" >&2
        tail -n 120 "$smoke_log" >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! node22_env >/dev/null; then return 2; fi
      local ui_log="$WORK/r2-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3778-ui.mjs" ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r2 ui_rc=$ui_rc"
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 160 "$ui_log" >&2 || true
      fi
      local tokens=(
        R2_PC_DISPLAY_COLUMN_VISIBLE R2_PC_DISPLAY_VALUE_VISIBLE
        R2_PC_PERSONAL_NAME_VISIBLE R2_PC_FALLBACK_NAME_VISIBLE R2_PC_NO_JS_ERRORS
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$ui_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      emit R2_PC_RENDER_EXIT "$ui_exit"
      expect R2_PC_RENDER_EXIT "$ui_exit" 0 || failed=1
      return "$failed"
      ;;
    r3)
      if ! node22_env >/dev/null; then return 2; fi
      local new_log="$WORK/r3-new-test.log" new_rc=0
      ( cd "$PC_DIR" || exit 2; heavy node --test tests/staffDisplayName-3778.test.mjs ) > "$new_log" 2>&1 || new_rc=$?
      local new_exit=0
      [ "$new_rc" -eq 0 ] || new_exit=1
      info "r3 new_test_rc=$new_rc"
      if [ "$new_rc" -ne 0 ]; then
        echo "# new test failure tail:" >&2
        tail -n 100 "$new_log" >&2 || true
      fi
      local token v
      for token in R3_PC_PURE_FN_PRESERVE R3_PC_COLUMN_WIRING R3_PC_MUTATION_CAUGHT; do
        v="$(tok "$new_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      emit R3_PC_TESTS_EXIT "$new_exit"
      expect R3_PC_TESTS_EXIT "$new_exit" 0 || failed=1

      local eslint_log="$WORK/r3-eslint.log" eslint_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint src/pages/StaffManagement.jsx src/utils/staffMembersView.js -f json
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      local no_undef
      no_undef="$(grep -o 'no-undef' "$eslint_log" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$no_undef" ] || no_undef=0
      info "r3 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit R3_PC_ESLINT_EXIT "$eslint_exit"
      expect R3_PC_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      emit R3_PC_ESLINT_NO_UNDEF "$no_undef"
      expect R3_PC_ESLINT_NO_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 60 "$eslint_log" >&2 || true
      fi

      rm -rf "$PC_DIR/dist"
      local build_log="$WORK/r3-build.log" build_rc=0
      ( cd "$PC_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r3 build_rc=$build_rc"
      emit R3_PC_BUILD_EXIT "$build_exit"
      expect R3_PC_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 80 "$build_log" >&2 || true
      fi
      return "$failed"
      ;;
    r4)
      local api_doc="$REPO/docs/spec/api/api.md"
      local ui_doc="$REPO/docs/spec/ui/ui.md"
      local api_display=0 api_liststaff=0 ui_display=0 endpoint_unknown=1
      if [ -f "$api_doc" ]; then
        if grep -q '"display_name"' "$api_doc" && grep -q '| `display_name` | 只读' "$api_doc"; then
          api_display=1
        fi
        if grep -qE 'GET /api/staff.*display_name|关联列表接口.*GET /api/staff' "$api_doc" && \
           awk '/GET \/api\/staff.*#3778/{f=1} /权限矩阵/{f=0} f && /display_name/{found=1} END{exit found?0:1}' "$api_doc"; then
          api_liststaff=1
        fi
      fi
      if [ -f "$ui_doc" ]; then
        if grep -q '展示名' "$ui_doc" && grep -q '个人姓名' "$ui_doc" && \
           grep -q '#3778 列表展示名（display_name）' "$ui_doc" && \
           grep -q 'GET /api/staff/members' "$ui_doc"; then
          ui_display=1
        fi
      fi
      local ep_log="$WORK/r4-endpoint.log" ep_rc=0
      bash "$REPO/scripts/api-endpoint-check.sh" --check "$REPO/docs/evidence/$ISSUE/plan.md" > "$ep_log" 2>&1 || ep_rc=$?
      local summary_line
      summary_line="$(grep -E '^OK=[0-9]+ UNKNOWN=[0-9]+ TOTAL=[0-9]+$' "$ep_log" | tail -n 1)"
      if [ -n "$summary_line" ]; then
        endpoint_unknown="$(printf '%s\n' "$summary_line" | sed -n 's/.*UNKNOWN=\([0-9][0-9]*\).*/\1/p')"
        local ep_total
        ep_total="$(printf '%s\n' "$summary_line" | sed -n 's/.*TOTAL=\([0-9][0-9]*\).*/\1/p')"
        if [ "$ep_rc" -ne 0 ] || [ -z "$endpoint_unknown" ] || [ "$endpoint_unknown" = "0" ] && [ "${ep_total:-0}" = "0" ]; then
          endpoint_unknown=1
        fi
      else
        endpoint_unknown=1
      fi
      [ -n "$endpoint_unknown" ] || endpoint_unknown=1

      emit R4_API_DOC_DISPLAY_NAME "$api_display"
      expect R4_API_DOC_DISPLAY_NAME "$api_display" 1 || failed=1
      emit R4_API_DOC_LISTSTAFF_DISPLAY_NAME "$api_liststaff"
      expect R4_API_DOC_LISTSTAFF_DISPLAY_NAME "$api_liststaff" 1 || failed=1
      emit R4_UI_DOC_DISPLAY_COLUMN "$ui_display"
      expect R4_UI_DOC_DISPLAY_COLUMN "$ui_display" 1 || failed=1
      emit R4_ENDPOINT_UNKNOWN "$endpoint_unknown"
      expect R4_ENDPOINT_UNKNOWN "$endpoint_unknown" 0 || failed=1
      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R4_DOC_CHECK_EXIT "$cmd_exit"
      expect R4_DOC_CHECK_EXIT "$cmd_exit" 0 || failed=1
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
