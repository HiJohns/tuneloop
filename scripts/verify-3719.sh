#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3719.sh — evidence runner for #3719
#   维修服务加价表单首开即预填原报价 / 首屏无红字 / H5 数字输入约束 / 低于基准仍禁用
#
# 用法：bash scripts/verify-3719.sh <r1|r2|r3|all> [row ...]
#   r1  docs/evidence/3719/R1-prefill-form-render.txt
#       Node 22 vitest jsdom 真实 render：预填/首屏无错/数字约束/实时总价/下限禁用/零值兼容 + 两入口
#   r2  docs/evidence/3719/R2-regression-build-docs.txt
#       Node 22: ESLint（no-undef）+ 8 文件定向 vitest render 回归 + fresh build:h5/build:weapp +
#       weapp wxml 原生 HTML 探针 + 文档静态契约断言
#   r3  docs/evidence/3719/R3-backend-baseline-authority.txt
#       backend handlers 既有 TestRepairService3681_ 定向回归（40002 下限权威未放松）
#   all 顺序生成 r1..r3 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3719/plan.md）。
#   * 重命令（vitest/eslint/build/go test）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3); shift ;;
    *)
      echo "usage: bash scripts/verify-3719.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3719.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3719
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
    r1) printf '%s\n' "$OUT_DIR/R1-prefill-form-render.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-regression-build-docs.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-backend-baseline-authority.txt" ;;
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

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r1-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-adjust-prefill-3719.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r1 vitest_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '(UI_[A-Z0-9_]+)=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        UI_PREFILL_VALUES UI_NO_FIRST_OPEN_ERROR UI_NUMERIC_CONSTRAINTS
        UI_PREFILL_DELTA_UPDATE UI_BELOW_STILL_BLOCKED UI_ZERO_MATERIAL_PREFILL
        UI_ZERO_BASE_NO_PREFILL UI_WORKBENCH_PREFILL_NO_ERROR UI_DETAIL_PREFILL_NO_ERROR
        UI_PREFILL_NEGATIVE_RED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit PREFILL_FORM_TEST_EXIT "$test_exit"
      expect PREFILL_FORM_TEST_EXIT "$test_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local mobile_eslint_log="$WORK/r2-mobile-eslint.log" mobile_eslint_json="$WORK/r2-mobile-eslint.json" mobile_eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$mobile_eslint_json" \
          src/components/RepairServiceAdjustForm.jsx
      ) > "$mobile_eslint_log" 2>&1 || mobile_eslint_rc=$?
      local mobile_no_undef=0
      mobile_no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
        console.log(n);
      ' "$mobile_eslint_json" 2>/dev/null || echo PARSE_ERROR)"
      local mobile_eslint_exit=0
      [ "$mobile_eslint_rc" -eq 0 ] || mobile_eslint_exit=1
      info "r2 mobile_eslint_rc=$mobile_eslint_rc no_undef=$mobile_no_undef"
      emit MOBILE_ESLINT_EXIT "$mobile_eslint_exit"
      emit MOBILE_ESLINT_UNDEF "$mobile_no_undef"
      expect MOBILE_ESLINT_EXIT "$mobile_eslint_exit" 0 || failed=1
      expect MOBILE_ESLINT_UNDEF "$mobile_no_undef" 0 || failed=1
      if [ "$mobile_eslint_rc" -ne 0 ]; then
        echo "# mobile eslint output tail:" >&2
        tail -n 30 "$mobile_eslint_log" >&2 || true
      fi

      local reg_log="$WORK/r2-regression.log" reg_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-adjust-prefill-3719.test.jsx \
          scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx \
          scripts/page-smoke/repair-service-adjust-3622.test.jsx \
          scripts/page-smoke/repair-service-adjust-split-3662.test.jsx \
          scripts/page-smoke/repair-service-detail-3657.test.jsx \
          scripts/page-smoke/repair-service-detail-3661.test.jsx \
          scripts/page-smoke/repair-service-detail-resume-preserve-h5-3721.test.jsx \
          scripts/page-smoke/repair-service-detail-resume-preserve-weapp-3721.test.jsx
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r2 regression_rc=$reg_rc"
      emit MOBILE_REGRESSION_EXIT "$reg_exit"
      expect MOBILE_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      local reg_tokens="$WORK/r2-regression-tokens.txt"
      strip_ansi "$reg_log" | grep -oE '(UI_[A-Z0-9_]+)=[0-9-]+' > "$reg_tokens" || true
      local included=0
      if [ "$(tok "$reg_tokens" UI_PREFILL_VALUES)" = "1" ] && \
         [ "$(tok "$reg_tokens" UI_FULL_VALUE_COPY_VISIBLE)" = "1" ] && \
         [ "$(tok "$reg_tokens" UI_ACCEPTED_ENTRY_HIDDEN)" = "1" ]; then
        included=1
      fi
      info "r2 prefill_regression_included=$included"
      emit PREFILL_REGRESSION_INCLUDED "$included"
      expect PREFILL_REGRESSION_INCLUDED "$included" 1 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        echo "# regression failure tail:" >&2
        strip_ansi "$reg_log" | tail -n 80 >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r2-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r2 build:h5 rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        echo "# build:h5 failure tail:" >&2
        tail -n 40 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r2-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r2 build:weapp rc=$weapp_rc"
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
      info "r2 weapp_raw_html_count=$raw_html_count"
      emit WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1

      local ui_ok=1 cases_ok=1 docs_exit=0
      for term in '#3719' '预填' '首屏' '数字输入' 'min' 'step' '新工时费（全量，含原价）' '新总价（全量）' '新总价不能低于原报价合计' '已接受过加价'; do
        grep -Fq -- "$term" "$REPO/docs/spec/ui/ui.md" || ui_ok=0
      done
      for term in '#3719' '预填' '首屏' '数字输入' 'min' 'step' '原报价：工时费' '新总价（全量）'; do
        grep -Fq -- "$term" "$REPO/docs/cases/repair-service.md" || cases_ok=0
      done
      [ "$ui_ok" = "1" ] && [ "$cases_ok" = "1" ] || docs_exit=1
      info "r2 ui_ok=$ui_ok cases_ok=$cases_ok docs_exit=$docs_exit"
      emit DOC_UI_PREFILL "$ui_ok"
      emit DOC_CASE_PREFILL "$cases_ok"
      emit DOCS_CHECK_EXIT "$docs_exit"
      expect DOC_UI_PREFILL "$ui_ok" 1 || failed=1
      expect DOC_CASE_PREFILL "$cases_ok" 1 || failed=1
      expect DOCS_CHECK_EXIT "$docs_exit" 0 || failed=1
      return "$failed"
      ;;
    r3)
      local log="$WORK/r3-go.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^TestRepairService3681_' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      info "r3 go_test_exit=$rc"
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit BACKEND_LOWER_BOUND_REGRESSION_EXIT "$test_exit"
      local failed=0
      expect BACKEND_LOWER_BOUND_REGRESSION_EXIT "$test_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        strip_ansi "$log" | tail -n 80 >&2 || true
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
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3; do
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
