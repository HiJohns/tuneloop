#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3756.sh — evidence runner for #3756
#   历史订单详情 buildFeeDetail 回填 accounts 失败只读降级 + 前端 404/非 404 错误态
#
# 用法：bash scripts/verify-3756.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3756/R1-historical-fallback.txt
#       Go build + 定向历史回填测试 + 既有定向回归 + 包编译冒烟
#   r2  docs/evidence/3756/R2-mobile-detail-error-render.txt
#       Node 22 vitest jsdom 真实 render：H5 + weapp 500/404/历史无账户 + 既有回归
#   r3  docs/evidence/3756/R3-pc-detail-error-render.txt
#       Node 22 esbuild + headless Chromium 真实 DOM：PC 500/404/历史无账户
#   r4  docs/evidence/3756/R4-frontend-lint-build.txt
#       Node 22 两端 ESLint(no-undef=0) + fresh build:h5/weapp/PC + wxml 探针
#   r5  docs/evidence/3756/R5-docs-static.txt
#       Core Update 文档静态断言（api.md §6.5 / ui.md §2.11 §3.33）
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
      echo "usage: bash scripts/verify-3756.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3756.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3756
BACKEND_DIR="$REPO/backend"
MOBILE_DIR="$REPO/frontend-mobile"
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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3756}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3756}"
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
    r1) printf '%s\n' "$OUT_DIR/R1-historical-fallback.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-mobile-detail-error-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-pc-detail-error-render.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-frontend-lint-build.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-docs-static.txt" ;;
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
      ( cd "$BACKEND_DIR" || exit 2; heavy go test ./handlers -run '^TestHistoricalBreakdownFallback3756$' -count=1 -v ) > "$test_log" 2>&1 || test_rc=$?
      info "r1 go_test_rc=$test_rc"
      if [ "$test_rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        tail -n 120 "$test_log" >&2 || true
      fi
      grep -E '^(=== RUN|--- PASS|--- FAIL|PASS|FAIL|ok)' "$test_log" >&2 || true
      local test_token v
      for test_token in HIST_LEGACY_HTTP_200 HIST_LEGACY_BLOCKS_KEPT HIST_LEGACY_ACCOUNTS_OMITTED HIST_LEGACY_CONSERVATION_FAIL_CLOSED HIST_UNSETTLED_FAIL_CLOSED HIST_LEGACY_BACKFILL_OK; do
        v="$(tok "$test_log" "$test_token")"
        emit "$test_token" "$v"
        expect "$test_token" "$v" 1 || failed=1
      done

      local reg_log="$WORK/r1-go-regression.log" reg_rc=0
      ( cd "$BACKEND_DIR" || exit 2; heavy go test ./handlers -run '^(TestFeeDetail_SettledReconstruction|TestSettlementFailClosed3583|TestGetOrder_FeeDetail_Settled|TestGetOrder_FeeDetail_Unsettled)$' -count=1 -v ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r1 go_regression_rc=$reg_rc"
      emit BACKEND_REGRESSION_TEST_EXIT "$reg_exit"
      expect BACKEND_REGRESSION_TEST_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        echo "# go regression failure tail:" >&2
        tail -n 120 "$reg_log" >&2 || true
      fi
      grep -E '^(=== RUN|--- PASS|--- FAIL|PASS|FAIL|ok)' "$reg_log" >&2 || true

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
      if ! ensure_frontend_deps "$MOBILE_DIR"; then
        echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
        return 2
      fi
      if ! node22_env >/dev/null; then return 2; fi
      local new_log="$WORK/r2-new.log" new_rc=0
      ( cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/order-detail-error-3756.test.jsx
      ) > "$new_log" 2>&1 || new_rc=$?
      strip_ansi "$new_log" > "$WORK/r2-new.clean.log"
      info "r2 new_test_rc=$new_rc"
      if [ "$new_rc" -ne 0 ]; then
        echo "# new test failure tail:" >&2
        tail -n 120 "$WORK/r2-new.clean.log" >&2 || true
      fi
      local token v
      for token in H5_500_ERROR_VISIBLE H5_500_NOT_NOT_FOUND H5_500_RETRY_VISIBLE H5_404_NOT_FOUND H5_LEGACY_NO_ACCOUNTS_OK WEAPP_500_ERROR_VISIBLE WEAPP_500_NOT_NOT_FOUND WEAPP_500_RETRY_VISIBLE WEAPP_404_NOT_FOUND WEAPP_LEGACY_NO_ACCOUNTS_OK; do
        v="$(tok "$WORK/r2-new.clean.log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done

      local reg_log="$WORK/r2-regression.log" reg_rc=0
      ( cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/order-refund-split-3584.test.jsx \
          scripts/page-smoke/order-detail-settlement-3747.test.jsx
      ) > "$reg_log" 2>&1 || reg_rc=$?
      info "r2 existing_regression_rc=$reg_rc"
      local existing=0
      if [ "$reg_rc" -eq 0 ] && [ "$new_rc" -eq 0 ]; then existing=1; fi
      emit MOBILE_EXISTING_REGRESSION "$existing"
      expect MOBILE_EXISTING_REGRESSION "$existing" 1 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        echo "# existing regression failure tail:" >&2
        strip_ansi "$reg_log" | tail -n 120 >&2 || true
      fi

      local render_exit=0
      if [ "$new_rc" -ne 0 ] || [ "$reg_rc" -ne 0 ]; then render_exit=1; fi
      emit R2_MOBILE_RENDER_EXIT "$render_exit"
      expect R2_MOBILE_RENDER_EXIT "$render_exit" 0 || failed=1
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$PC_DIR"; then
        echo "MISSING_INFRA: frontend-pc/node_modules missing" >&2
        return 2
      fi
      if ! node22_env >/dev/null; then return 2; fi
      local ui_log="$WORK/r3-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3756-ui.mjs" ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r3 ui_rc=$ui_rc"
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 160 "$ui_log" >&2 || true
      fi
      local token v
      for token in PC_500_ERROR_VISIBLE PC_500_NOT_NOT_FOUND PC_500_RETRY_VISIBLE PC_404_NOT_FOUND PC_LEGACY_NO_ACCOUNTS_OK PC_UI_NO_JS_ERRORS; do
        v="$(tok "$ui_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      emit R3_PC_RENDER_EXIT "$ui_exit"
      expect R3_PC_RENDER_EXIT "$ui_exit" 0 || failed=1
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then
        echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
        return 2
      fi
      if ! ensure_frontend_deps "$PC_DIR"; then
        echo "MISSING_INFRA: frontend-pc/node_modules missing" >&2
        return 2
      fi
      if ! node22_env >/dev/null; then return 2; fi

      local mobile_eslint_log="$WORK/r4-mobile-eslint.log" mobile_eslint_rc=0
      ( cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore \
          src/pages/OrderDetail.jsx \
          src/pages-weapp/order-detail/OrderDetail.jsx -f json
      ) > "$mobile_eslint_log" 2>&1 || mobile_eslint_rc=$?
      local mobile_eslint_exit=0
      [ "$mobile_eslint_rc" -eq 0 ] || mobile_eslint_exit=1
      local mobile_no_undef=0
      mobile_no_undef="$(grep -o '"ruleId":"no-undef"' "$mobile_eslint_log" 2>/dev/null | wc -l | tr -d ' ')"
      info "r4 mobile_eslint_rc=$mobile_eslint_rc no_undef=$mobile_no_undef"
      emit MOBILE_ESLINT_EXIT "$mobile_eslint_exit"
      expect MOBILE_ESLINT_EXIT "$mobile_eslint_exit" 0 || failed=1
      emit MOBILE_ESLINT_NO_UNDEF "$mobile_no_undef"
      expect MOBILE_ESLINT_NO_UNDEF "$mobile_no_undef" 0 || failed=1
      if [ "$mobile_eslint_rc" -ne 0 ]; then
        echo "# mobile eslint failure tail:" >&2
        tail -n 80 "$mobile_eslint_log" >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r4-build-h5.log" h5_rc=0
      ( cd "$MOBILE_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build:h5 ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r4 build:h5 rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then tail -n 80 "$h5_log" >&2 || true; fi

      local weapp_log="$WORK/r4-build-weapp.log" weapp_rc=0
      ( cd "$MOBILE_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build:weapp ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r4 build:weapp rc=$weapp_rc"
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
      info "r4 weapp_raw_html_count=$raw_html_count"
      emit WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1

      local pc_eslint_log="$WORK/r4-pc-eslint.log" pc_eslint_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint src/pages/OrderDetail.jsx -f json
      ) > "$pc_eslint_log" 2>&1 || pc_eslint_rc=$?
      local pc_eslint_exit=0
      [ "$pc_eslint_rc" -eq 0 ] || pc_eslint_exit=1
      local pc_no_undef=0
      pc_no_undef="$(grep -o '"ruleId":"no-undef"' "$pc_eslint_log" 2>/dev/null | wc -l | tr -d ' ')"
      info "r4 pc_eslint_rc=$pc_eslint_rc no_undef=$pc_no_undef"
      emit PC_ESLINT_EXIT "$pc_eslint_exit"
      expect PC_ESLINT_EXIT "$pc_eslint_exit" 0 || failed=1
      emit PC_ESLINT_NO_UNDEF "$pc_no_undef"
      expect PC_ESLINT_NO_UNDEF "$pc_no_undef" 0 || failed=1
      if [ "$pc_eslint_rc" -ne 0 ]; then
        echo "# pc eslint failure tail:" >&2
        tail -n 80 "$pc_eslint_log" >&2 || true
      fi

      rm -rf "$PC_DIR/dist"
      local pc_build_log="$WORK/r4-pc-build.log" pc_build_rc=0
      ( cd "$PC_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build ) > "$pc_build_log" 2>&1 || pc_build_rc=$?
      local pc_build_exit=0
      [ "$pc_build_rc" -eq 0 ] || pc_build_exit=1
      info "r4 pc_build_rc=$pc_build_rc"
      emit PC_BUILD_EXIT "$pc_build_exit"
      expect PC_BUILD_EXIT "$pc_build_exit" 0 || failed=1
      if [ "$pc_build_rc" -ne 0 ]; then tail -n 80 "$pc_build_log" >&2 || true; fi

      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R4_LINT_BUILD_EXIT "$cmd_exit"
      expect R4_LINT_BUILD_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    r5)
      local api_doc="$REPO/docs/spec/api/api.md"
      local ui_doc="$REPO/docs/spec/ui/ui.md"
      local api_fallback=0 api_failclosed=0 ui_mobile=0 ui_pc=0
      if [ -f "$api_doc" ]; then
        if awk '/^### 6\.5 订单详情/{f=1;next} /^### 6\.5\.1/{f=0} f && /历史结算分账户只读降级（#3756）/{found=1} END{exit found?0:1}' "$api_doc"; then
          api_fallback=1
        fi
        if awk '/^### 6\.5 订单详情/{f=1;next} /^### 6\.5\.1/{f=0} f && /fail-closed 守恒校验不放宽/{found=1} END{exit found?0:1}' "$api_doc"; then
          api_failclosed=1
        fi
      fi
      if [ -f "$ui_doc" ]; then
        if awk '/^### 2\.11 用户订单详情/{f=1;next} /^### 2\.12 /{f=0} f && /错误态（#3756）/ && /不得误报「订单不存在」/{found=1} END{exit found?0:1}' "$ui_doc"; then
          ui_mobile=1
        fi
        if awk '/^### 3\.33 PC 订单详情/{f=1;next} /^### 3\.33\.1 /{f=0} f && /仅 404\/.*40400.*显示「订单不存在或无权查看」/ && /重试/ && /#3756/{found=1} END{exit found?0:1}' "$ui_doc"; then
          ui_pc=1
        fi
      fi
      emit DOC_API_HISTORICAL_FALLBACK "$api_fallback"
      expect DOC_API_HISTORICAL_FALLBACK "$api_fallback" 1 || failed=1
      emit DOC_API_FAIL_CLOSED "$api_failclosed"
      expect DOC_API_FAIL_CLOSED "$api_failclosed" 1 || failed=1
      emit DOC_UI_MOBILE_ERROR_STATE "$ui_mobile"
      expect DOC_UI_MOBILE_ERROR_STATE "$ui_mobile" 1 || failed=1
      emit DOC_UI_PC_ERROR_STATE "$ui_pc"
      expect DOC_UI_PC_ERROR_STATE "$ui_pc" 1 || failed=1
      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R5_DOCS_EXIT "$cmd_exit"
      expect R5_DOCS_EXIT "$cmd_exit" 0 || failed=1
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
