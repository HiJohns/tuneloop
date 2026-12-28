#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3790.sh — evidence runner for #3790
#   H5/weapp MyLeases filter interaction/options alignment (shared LeaseFilterBar)
#
# 用法：bash scripts/verify-3790.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3790/R1-filter-options-unit.txt
#       Node 22 `node --test src/utils/leaseFilters.test.mjs` (pure contract)
#   r2  docs/evidence/3790/R2-filter-ui-render.txt
#       Node 22 vitest jsdom 真实 render H5+weapp MyLeases（选项/交互/?status=）
#   r3  docs/evidence/3790/R3-existing-tests-regression.txt
#       Node 22 vitest 既有 3 个 page-smoke 文件回归
#   r4  docs/evidence/3790/R4-lint-build-docs.txt
#       Node 22 ESLint + fresh build:h5/build:weapp + wxml 探针 + 文档/端点检查
#   all 顺序生成 r1..r4 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3790/plan.md）。
#   * 重命令（node --test/vitest/eslint/build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3790.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3790.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3790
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
    r1) printf '%s\n' "$OUT_DIR/R1-filter-options-unit.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-filter-ui-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-existing-tests-regression.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-lint-build-docs.txt" ;;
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
      local log="$WORK/r1-node-test.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy node --test src/utils/leaseFilters.test.mjs
      ) > "$log" 2>&1 || rc=$?
      info "r1 node_test_rc=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '(FILTER_TABS_OK|FILTER_ACTIVE_OPTIONS_OK|FILTER_COMPLETED_OPTIONS_OK|FILTER_INIT_MAP_OK|FILTER_CLIENT_FILTER_OK|FILTER_LEGACY_LABEL_ABSENT)=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        FILTER_TABS_OK
        FILTER_ACTIVE_OPTIONS_OK
        FILTER_COMPLETED_OPTIONS_OK
        FILTER_INIT_MAP_OK
        FILTER_CLIENT_FILTER_OK
        FILTER_LEGACY_LABEL_ABSENT
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local unit_exit=0
      [ "$rc" -eq 0 ] || unit_exit=1
      emit FILTER_UNIT_EXIT "$unit_exit"
      expect FILTER_UNIT_EXIT "$unit_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# node --test failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r2-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/my-leases-filter-unify-3790.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r2 vitest_rc=$rc"
      local tokens_file="$WORK/r2-tokens.txt"
      strip_ansi "$log" | grep -oE '(H5_FILTER_LAYOUT_OK|WEAPP_FILTER_LAYOUT_OK|FILTER_OPTIONS_PARITY_OK|WEAPP_PICKER_REMOVED|H5_FILTER_INTERACTION_OK|WEAPP_FILTER_INTERACTION_OK|H5_ENTRY_STATUS_OK|WEAPP_ENTRY_STATUS_OK)=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        H5_FILTER_LAYOUT_OK
        WEAPP_FILTER_LAYOUT_OK
        FILTER_OPTIONS_PARITY_OK
        WEAPP_PICKER_REMOVED
        H5_FILTER_INTERACTION_OK
        WEAPP_FILTER_INTERACTION_OK
        H5_ENTRY_STATUS_OK
        WEAPP_ENTRY_STATUS_OK
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local render_exit=0
      [ "$rc" -eq 0 ] || render_exit=1
      emit FILTER_RENDER_EXIT "$render_exit"
      expect FILTER_RENDER_EXIT "$render_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 120 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local files=(
        scripts/page-smoke/h5-scroll-family-3376.test.jsx
        scripts/page-smoke/scroll-pagination-3372.test.jsx
        scripts/page-smoke/profile-nav-layout-3764.test.jsx
      )
      local file_count=0
      local f
      for f in "${files[@]}"; do
        [ -f "$MOBILE_DIR/$f" ] && file_count=$((file_count + 1))
      done
      local log="$WORK/r3-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js "${files[@]}"
      ) > "$log" 2>&1 || rc=$?
      info "r3 vitest_rc=$rc files=$file_count"
      local tokens_file="$WORK/r3-tokens.txt"
      strip_ansi "$log" | grep -oE '(MYLEASES_HEADER_OUTSIDE|MYLEASES_TABS_OUTSIDE|MYLEASES_LAST_ACTION_IN_SCROLL|LEASES_PAGE2|LEASES_EARLY|R2_CUSTOMER_BADGE_PRESERVED)=[0-9-]+' > "$tokens_file" || true

      emit EXISTING_REGRESSION_FILES "$file_count"
      expect EXISTING_REGRESSION_FILES "$file_count" 3 || failed=1
      local regression_exit=0
      [ "$rc" -eq 0 ] || regression_exit=1
      emit EXISTING_REGRESSION_EXIT "$regression_exit"
      expect EXISTING_REGRESSION_EXIT "$regression_exit" 0 || failed=1

      local header_outside tabs_outside last_action
      header_outside="$(tok "$tokens_file" MYLEASES_HEADER_OUTSIDE)"
      tabs_outside="$(tok "$tokens_file" MYLEASES_TABS_OUTSIDE)"
      last_action="$(tok "$tokens_file" MYLEASES_LAST_ACTION_IN_SCROLL)"
      local scroll_ok=1
      [ "$header_outside" = "1" ] && [ "$tabs_outside" = "1" ] && [ "$last_action" = "1" ] || scroll_ok=0
      emit MYLEASES_SCROLL_TOKENS_OK "$scroll_ok"
      expect MYLEASES_SCROLL_TOKENS_OK "$scroll_ok" 1 || failed=1

      local page2 early
      page2="$(tok "$tokens_file" LEASES_PAGE2)"
      early="$(tok "$tokens_file" LEASES_EARLY)"
      local pagination_ok=1
      [ "$page2" = "1" ] && [ "$early" = "0" ] || pagination_ok=0
      emit LEASES_PAGINATION_OK "$pagination_ok"
      expect LEASES_PAGINATION_OK "$pagination_ok" 1 || failed=1

      local profile_ok
      profile_ok="$(tok "$tokens_file" R2_CUSTOMER_BADGE_PRESERVED)"
      [ "$profile_ok" = "1" ] || profile_ok=0
      emit PROFILE_LEASES_ENTRY_OK "$profile_ok"
      expect PROFILE_LEASES_ENTRY_OK "$profile_ok" 1 || failed=1

      if [ "$rc" -ne 0 ]; then
        echo "# r3 vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 120 >&2 || true
      fi
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local eslint_log="$WORK/r4-eslint.log" eslint_json="$WORK/r4-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/utils/leaseFilters.mjs \
          src/components/LeaseFilterBar.jsx \
          src/pages/MyLeases.jsx \
          src/pages-weapp/MyLeases.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_no_undef=0
      eslint_no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
        console.log(n);
      ' "$eslint_json" 2>/dev/null || echo PARSE_ERROR)"
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r4 eslint_rc=$eslint_rc no_undef=$eslint_no_undef"
      emit MOBILE_ESLINT_EXIT "$eslint_exit"
      emit MOBILE_ESLINT_NO_UNDEF "$eslint_no_undef"
      expect MOBILE_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect MOBILE_ESLINT_NO_UNDEF "$eslint_no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint output tail:" >&2
        tail -n 30 "$eslint_log" >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r4-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r4 build:h5 rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        echo "# build:h5 failure tail:" >&2
        tail -n 40 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r4-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r4 build:weapp rc=$weapp_rc"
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
      info "r4 weapp_raw_html_count=$raw_html_count"
      emit WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1

      local doc_ok=1
      grep -Fq '#3790' docs/cases/h5-weapp-differences.md 2>/dev/null || doc_ok=0
      grep -Fq '我的租赁筛选交互/选项/文案（#3790）' docs/cases/h5-weapp-differences.md 2>/dev/null || doc_ok=0
      grep -Fq 'MyLeases 筛选交互已收敛（#3790）' docs/cases/h5-weapp-differences.md 2>/dev/null || doc_ok=0
      info "r4 doc_diff_3790=$doc_ok"
      emit DOC_DIFF_3790 "$doc_ok"
      expect DOC_DIFF_3790 "$doc_ok" 1 || failed=1

      local ep_out ep_rc=0
      ep_out="$(bash scripts/api-endpoint-check.sh --check docs/evidence/3790/plan.md 2>&1)" || ep_rc=$?
      local ep_unknown ep_total
      ep_unknown="$(printf '%s\n' "$ep_out" | grep -oE 'UNKNOWN=[0-9]+' | tail -n 1 | cut -d= -f2)"
      ep_total="$(printf '%s\n' "$ep_out" | grep -oE 'TOTAL=[0-9]+' | tail -n 1 | cut -d= -f2)"
      [ -n "$ep_unknown" ] || ep_unknown=-1
      [ -n "$ep_total" ] || ep_total=-1
      info "r4 endpoint_rc=$ep_rc unknown=$ep_unknown total=$ep_total"
      emit ENDPOINT_UNKNOWN "$ep_unknown"
      expect ENDPOINT_UNKNOWN "$ep_unknown" 0 || failed=1
      if [ "$ep_rc" -ne 0 ] || [ "$ep_total" -le 0 ] 2>/dev/null; then
        failed=1
        echo "# endpoint check output:" >&2
        printf '%s\n' "$ep_out" >&2 || true
      fi

      local overall_exit=0
      [ "$failed" -eq 0 ] || overall_exit=1
      emit LINT_BUILD_DOCS_EXIT "$overall_exit"
      expect LINT_BUILD_DOCS_EXIT "$overall_exit" 0 || failed=1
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
