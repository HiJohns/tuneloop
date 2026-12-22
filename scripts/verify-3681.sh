#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3681.sh — evidence runner for #3681
#   维修服务加价表单全量（含原价）口径 + 新总价不低于原报价合计 + 已接受后禁止再次加价
#
# 用法：bash scripts/verify-3681.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3681/R1-backend-adjust-baseline.txt
#       Go handler tests: 下限 40002 / 等于基准放行 / 旧 payload 下限 / 单项低允许 / 已接受后 40900 / 可选拒绝重试 / 负例
#   r2  docs/evidence/3681/R2-adjust-baseline-ui.txt
#       vitest render: 全量文案/基准/本次增加/下限禁用/单项提示/已接受隐藏入口 + 既有 3622/3662 回归 + 负例
#   r3  docs/evidence/3681/R3-mobile-build-regression.txt
#       Node 22: ESLint（变更源文件）+ 定向 vitest 回归 + fresh build:h5/build:weapp + wxml 原生 HTML 探针
#   r4  docs/evidence/3681/R4-backend-regression.txt
#       go build ./... + handlers 定向回归（含 TestRepairService_DetailSite 对齐 #3656 Rev3）
#   r5  docs/evidence/3681/R5-docs-check.txt
#       三份核心文档新口径/旧标签移除静态断言
#   all 顺序生成 r1..r5 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3681/plan.md）。
#   * 重命令（go/vitest/eslint/build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3681.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3681.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3681
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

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

# Test DB defaults (same convention as other repo verify runners).
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"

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

tok() { # tok <tokens-file> <NAME>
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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-adjust-baseline.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-adjust-baseline-ui.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-mobile-build-regression.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-backend-regression.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-docs-check.txt" ;;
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
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ]
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      local log="$WORK/r1-go.log" rc=0 failed=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^TestRepairService3681_' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      info "r1 go_test_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '(ADJ_BASELINE_[A-Z0-9_]+|ADJ_INITIAL_ACCEPTED_QUOTE_ALLOWED|ADJ_LEGACY_BELOW_BASELINE_REJECTED|ADJ_ITEM_BELOW_TOTAL_ALLOWED|ADJ_RETRY_AFTER_OPTIONAL_DECLINE_ALLOWED|ADJ_SECOND_AFTER_ACCEPT_REJECTED)=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        ADJ_BASELINE_BELOW_REJECTED ADJ_BASELINE_EQUAL_ALLOWED ADJ_INITIAL_ACCEPTED_QUOTE_ALLOWED
        ADJ_LEGACY_BELOW_BASELINE_REJECTED ADJ_ITEM_BELOW_TOTAL_ALLOWED
        ADJ_RETRY_AFTER_OPTIONAL_DECLINE_ALLOWED ADJ_SECOND_AFTER_ACCEPT_REJECTED
        ADJ_BASELINE_NEGATIVE_RED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit BACKEND_BASELINE_TEST_EXIT "$exit_token"
      expect BACKEND_BASELINE_TEST_EXIT "$exit_token" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        strip_ansi "$log" | tail -n 80 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps; then return 2; fi
      local failed=0
      local log="$WORK/r2-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx \
          scripts/page-smoke/repair-service-adjust-3622.test.jsx \
          scripts/page-smoke/repair-service-adjust-split-3662.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r2 vitest_exit=$rc"
      local tokens_file="$WORK/r2-tokens.txt"
      strip_ansi "$log" | grep -oE '(UI_[A-Z0-9_]+)=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        UI_FULL_VALUE_COPY_VISIBLE UI_BASELINE_BELOW_BLOCKED UI_DELTA_DISPLAY
        UI_ADJUST_PAYLOAD_OK UI_ITEM_BELOW_BASE_HINT UI_ACCEPTED_ENTRY_HIDDEN
        UI_DETAIL_ACCEPTED_ENTRY_HIDDEN UI_BASELINE_NEGATIVE_RED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local vitest_exit=0
      [ "$rc" -eq 0 ] || vitest_exit=1
      emit BASELINE_UI_TEST_EXIT "$vitest_exit"
      expect BASELINE_UI_TEST_EXIT "$vitest_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 80 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps; then return 2; fi
      local failed=0
      local eslint_log="$WORK/r3-eslint.log" eslint_json="$WORK/r3-eslint.json" eslint_rc=0
      local files=(
        src/components/RepairServiceAdjustForm.jsx
        src/components/TechRepairSections.jsx
        src/pages/RepairServiceDetail.jsx
        src/utils/repairService.js
      )
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" "${files[@]}"
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local no_undef=0
      if node22_env >/dev/null 2>&1; then
        no_undef="$(node -e '
          const fs = require("fs");
          let n = 0;
          try {
            const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
            for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
          } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
          console.log(n);
        ' "$eslint_json" 2>/dev/null || echo PARSE_ERROR)"
      fi
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r3 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit MOBILE_ESLINT_EXIT "$eslint_exit"
      emit MOBILE_ESLINT_UNDEF "$no_undef"
      expect MOBILE_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect MOBILE_ESLINT_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint output tail:" >&2
        tail -n 30 "$eslint_log" >&2 || true
      fi

      local vitest_log="$WORK/r3-vitest.log" vitest_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx \
          scripts/page-smoke/repair-service-adjust-3622.test.jsx \
          scripts/page-smoke/repair-service-adjust-split-3662.test.jsx \
          scripts/page-smoke/repair-service-detail-3657.test.jsx \
          scripts/page-smoke/repair-service-detail-3661.test.jsx \
          scripts/page-smoke/repair-merchant-tech-3613.test.jsx
      ) > "$vitest_log" 2>&1 || vitest_rc=$?
      local vitest_exit=0
      [ "$vitest_rc" -eq 0 ] || vitest_exit=1
      info "r3 vitest_rc=$vitest_rc"
      emit MOBILE_REGRESSION_EXIT "$vitest_exit"
      expect MOBILE_REGRESSION_EXIT "$vitest_exit" 0 || failed=1
      local regression_included=0
      if grep -qE 'UI_FULL_VALUE_COPY_VISIBLE=1' "$vitest_log" && \
         grep -qE 'UI_ACCEPTED_ENTRY_HIDDEN=1' "$vitest_log"; then
        regression_included=1
      fi
      emit BASELINE_REGRESSION_INCLUDED "$regression_included"
      expect BASELINE_REGRESSION_INCLUDED "$regression_included" 1 || failed=1
      if [ "$vitest_rc" -ne 0 ]; then
        echo "# regression vitest failure tail:" >&2
        strip_ansi "$vitest_log" | tail -n 80 >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r3-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r3 build:h5 rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        echo "# build:h5 failure tail:" >&2
        tail -n 40 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r3-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r3 build:weapp rc=$weapp_rc"
      emit MOBILE_WEAPP_BUILD_EXIT "$weapp_exit"
      expect MOBILE_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        echo "# build:weapp failure tail:" >&2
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
      local failed=0
      local build_log="$WORK/r4-build.log" build_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r4 go_build_exit=$build_rc"
      emit BACKEND_BUILD_EXIT "$build_exit"
      expect BACKEND_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 40 "$build_log" >&2 || true
      fi

      local handler_log="$WORK/r4-handler.log" handler_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -count=1 \
          -run '^(TestRepairService_|TestRepairService3622|TestRepairService3662|TestRepairService3681|TestAdjust2116_|TestReceive2116_|TestStart2116_|TestComplete2116_|TestBindLabels3028|TestBindMigration2881_)'
      ) > "$handler_log" 2>&1 || handler_rc=$?
      local handler_exit=0
      [ "$handler_rc" -eq 0 ] || handler_exit=1
      info "r4 handler_regression_exit=$handler_rc"
      emit BACKEND_REGRESSION_EXIT "$handler_exit"
      expect BACKEND_REGRESSION_EXIT "$handler_exit" 0 || failed=1
      if [ "$handler_rc" -ne 0 ]; then
        echo "# handler regression failure tail:" >&2
        strip_ansi "$handler_log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r5)
      local failed=0
      local cases="docs/cases/repair-service.md"
      local api="docs/spec/api/api.md"
      local ui="docs/spec/ui/ui.md"

      local cases_ok=0
      if grep -Fq '新工时费（全量，含原价）' "$cases" && \
         grep -Fq '新物料费（全量，含原价，可空）' "$cases" && \
         grep -Fq '新总价不能低于原报价合计' "$cases" && \
         grep -Fq '已接受过加价' "$cases"; then
        cases_ok=1
      fi
      local api_ok=0
      if grep -Fq '全量（含原价）' "$api" && \
         grep -Fq '新总价不能低于原报价合计' "$api" && \
         grep -Fq '已接受过加价' "$api"; then
        api_ok=1
      fi
      local ui_ok=0
      if grep -Fq '新工时费（全量，含原价）' "$ui" && \
         grep -Fq '新物料费（全量，含原价，可空）' "$ui" && \
         grep -Fq '原报价：工时费' "$ui" && \
         grep -Fq '本次增加' "$ui" && \
         grep -Fq '已接受过加价' "$ui"; then
        ui_ok=1
      fi
      local old_removed=0
      if ! grep -Fq '工时费（元）' "$ui" && \
         ! grep -Fq '物料费（元；材料/配件费，可空）' "$ui" && \
         ! grep -Fq '新总价（工时费+物料费）' "$ui"; then
        old_removed=1
      fi
      emit DOCS_CASES_FULL_VALUE_BASELINE "$cases_ok"
      emit DOCS_API_BASELINE_ERROR "$api_ok"
      emit DOCS_UI_FULL_VALUE_FORM "$ui_ok"
      emit DOCS_OLD_LABELS_REMOVED "$old_removed"
      expect DOCS_CASES_FULL_VALUE_BASELINE "$cases_ok" 1 || failed=1
      expect DOCS_API_BASELINE_ERROR "$api_ok" 1 || failed=1
      expect DOCS_UI_FULL_VALUE_FORM "$ui_ok" 1 || failed=1
      expect DOCS_OLD_LABELS_REMOVED "$old_removed" 1 || failed=1
      local docs_exit=0
      [ "$failed" -eq 0 ] || docs_exit=1
      emit DOCS_CHECK_EXIT "$docs_exit"
      expect DOCS_CHECK_EXIT "$docs_exit" 0 || failed=1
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
