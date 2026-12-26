#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3728.sh — evidence runner for #3728
#   维修师可见返程地址与顾客手机号（列表回填 customer_phone / 详情/工作台/PC 展示）
#
# 用法：bash scripts/verify-3728.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3728/R1-backend-contact.txt
#   r2  docs/evidence/3728/R2-mobile-contact-render.txt
#   r3  docs/evidence/3728/R3-pc-detail-contact.txt
#   r4  docs/evidence/3728/R4-regression-build.txt
#   r5  docs/evidence/3728/R5-docs-sync.txt
#   all 顺序生成 r1..r5 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3728/plan.md）。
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
      echo "usage: bash scripts/verify-3728.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3728.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3728
MOBILE_DIR="$REPO/frontend-mobile"
PC_DIR="$REPO/frontend-pc"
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

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3728}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3728}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-contact.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-mobile-contact-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-pc-detail-contact.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-regression-build.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-docs-sync.txt" ;;
  esac
}

eslint_undef_count() { # eslint_undef_count <json-file>
  node -e '
    const fs = require("fs");
    let n = 0;
    try {
      const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
      for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
    } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
    console.log(n);
  ' "$1" 2>/dev/null || echo PARSE_ERROR
}

run_row() {
  local row="$1"
  case "$row" in
    r1)
      go_env
      local failed=0
      local build_log="$WORK/r1-build.log" build_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r1 go_build_exit=$build_rc"
      emit GO_BUILD_EXIT "$build_exit"
      expect GO_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 60 "$build_log" >&2 || true
      fi

      local log="$WORK/r1-contact.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run 'TestRepairService3728' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      info "r1 contact_test_exit=$rc"
      emit BE_CONTACT_TEST_EXIT "$test_exit"
      expect BE_CONTACT_TEST_EXIT "$test_exit" 0 || failed=1
      local tf="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '(TECH_DETAIL_ADDRESS|TECH_DETAIL_PHONE|MERCHANT_STAFF_DETAIL_PHONE|LIST_MINE_PHONE|LIST_MINE_ADDRESS|LIST_MINE_SCOPE_ONLY|NEGATIVE_UNRELATED_TECH_DENIED|NEGATIVE_UNRELATED_TECH_NO_PHONE|NEGATIVE_UNRELATED_LIST_ABSENT)=[0-9-]+' > "$tf" || true
      local t
      for t in TECH_DETAIL_ADDRESS TECH_DETAIL_PHONE MERCHANT_STAFF_DETAIL_PHONE LIST_MINE_PHONE \
        LIST_MINE_ADDRESS LIST_MINE_SCOPE_ONLY NEGATIVE_UNRELATED_TECH_DENIED \
        NEGATIVE_UNRELATED_TECH_NO_PHONE NEGATIVE_UNRELATED_LIST_ABSENT; do
        local v; v="$(tok "$tf" "$t")"
        emit "$t" "$v"
        expect "$t" "$v" 1 || failed=1
      done
      if [ "$rc" -ne 0 ]; then
        echo "# contact test failure tail:" >&2
        strip_ansi "$log" | tail -n 120 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local vlog="$WORK/r2-vitest.log" vrc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-contact-3728.test.jsx
      ) > "$vlog" 2>&1 || vrc=$?
      local vitest_exit=0
      [ "$vrc" -eq 0 ] || vitest_exit=1
      info "r2 vitest_exit=$vrc"
      emit MOBILE_CONTACT_TEST_EXIT "$vitest_exit"
      expect MOBILE_CONTACT_TEST_EXIT "$vitest_exit" 0 || failed=1
      local tf="$WORK/r2-tokens.txt"
      strip_ansi "$vlog" | grep -oE '(DETAIL_STAFF_ADDRESS|DETAIL_STAFF_PHONE|NEGATIVE_CUSTOMER_STAFF_CARD_HIDDEN|WORKBENCH_QUOTE_ADDRESS|WORKBENCH_QUOTE_PHONE|EMPTY_ADDRESS_FALLBACK|EMPTY_PHONE_FALLBACK)=[0-9-]+' > "$tf" || true
      local t
      for t in DETAIL_STAFF_ADDRESS DETAIL_STAFF_PHONE NEGATIVE_CUSTOMER_STAFF_CARD_HIDDEN \
        WORKBENCH_QUOTE_ADDRESS WORKBENCH_QUOTE_PHONE EMPTY_ADDRESS_FALLBACK EMPTY_PHONE_FALLBACK; do
        local v; v="$(tok "$tf" "$t")"
        emit "$t" "$v"
        expect "$t" "$v" 1 || failed=1
      done
      if [ "$vrc" -ne 0 ]; then
        echo "# mobile contact vitest failure tail:" >&2
        strip_ansi "$vlog" | tail -n 140 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local pclog="$WORK/r3-pc-render.log" pcrc=0
      heavy node scripts/verify-3728-pc.mjs > "$pclog" 2> "$WORK/r3-pc-render.err" || pcrc=$?
      info "r3 pc_render_exit=$pcrc"
      local tf="$WORK/r3-pc-tokens.txt"
      grep -oE '(PC_CONTACT_RENDER_EXIT|PC_DETAIL_ADDRESS|PC_DETAIL_PHONE|PC_RENDER_FATAL)=[0-9-]+' "$pclog" > "$tf" || true
      local t v
      for t in PC_DETAIL_ADDRESS PC_DETAIL_PHONE; do
        v="$(tok "$tf" "$t")"
        emit "$t" "$v"
        expect "$t" "$v" 1 || failed=1
      done
      v="$(tok "$tf" PC_CONTACT_RENDER_EXIT)"
      emit PC_CONTACT_RENDER_EXIT "$v"
      expect PC_CONTACT_RENDER_EXIT "$v" 0 || failed=1
      local fatal; fatal="$(tok "$tf" PC_RENDER_FATAL)"
      emit PC_RENDER_FATAL "$fatal"
      expect PC_RENDER_FATAL "$fatal" 0 || failed=1
      if [ "$pcrc" -ne 0 ]; then
        echo "# pc render failure:" >&2
        tail -n 80 "$WORK/r3-pc-render.err" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local eslint_log="$WORK/r4-eslint.log" eslint_json="$WORK/r4-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/components/TechRepairSections.jsx \
          src/pages/RepairServiceDetail.jsx \
          scripts/page-smoke/repair-service-contact-3728.test.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local undef; undef="$(eslint_undef_count "$eslint_json")"
      local eslint_exit=0; [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r4 mobile_eslint_rc=$eslint_rc no_undef=$undef"
      emit MOBILE_ESLINT_UNDEF "$undef"
      emit MOBILE_ESLINT_EXIT "$eslint_exit"
      expect MOBILE_ESLINT_UNDEF "$undef" 0 || failed=1
      expect MOBILE_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# mobile eslint failure tail:" >&2
        tail -n 40 "$eslint_log" >&2 || true
      fi

      local reg_log="$WORK/r4-regression.log" reg_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-contact-3728.test.jsx \
          scripts/page-smoke/repair-service-detail-3657.test.jsx \
          scripts/page-smoke/repair-service-detail-3661.test.jsx \
          scripts/page-smoke/repair-service-complete-photo-3673.test.jsx \
          scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx \
          scripts/page-smoke/repair-service-timeline-labels-3680.test.jsx \
          scripts/page-smoke/repair-service-return-entry-3689.test.jsx \
          scripts/page-smoke/repair-service-3727.test.jsx \
          scripts/page-smoke/repair-service-detail-refresh-h5-3697.test.jsx \
          scripts/page-smoke/repair-service-detail-refresh-weapp-3697.test.jsx \
          scripts/page-smoke/repair-service-adjust-3622.test.jsx \
          scripts/page-smoke/repair-service-adjust-split-3662.test.jsx \
          scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0; [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r4 mobile_regression_rc=$reg_rc"
      emit MOBILE_REGRESSION_EXIT "$reg_exit"
      expect MOBILE_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        echo "# mobile regression failure tail:" >&2
        strip_ansi "$reg_log" | tail -n 120 >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r4-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0; [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r4 build_h5_rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then tail -n 40 "$h5_log" >&2 || true; fi

      local wa_log="$WORK/r4-build-weapp.log" wa_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$wa_log" 2>&1 || wa_rc=$?
      local wa_exit=0; [ "$wa_rc" -eq 0 ] || wa_exit=1
      info "r4 build_weapp_rc=$wa_rc"
      emit MOBILE_WEAPP_BUILD_EXIT "$wa_exit"
      expect MOBILE_WEAPP_BUILD_EXIT "$wa_exit" 0 || failed=1
      if [ "$wa_rc" -ne 0 ]; then tail -n 40 "$wa_log" >&2 || true; fi

      local raw_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_count" ] || raw_count=0
      else
        raw_count=-1
      fi
      info "r4 weapp_raw_html_count=$raw_count"
      emit WEAPP_RAW_HTML_COUNT "$raw_count"
      expect WEAPP_RAW_HTML_COUNT "$raw_count" 0 || failed=1

      local pc_eslint_log="$WORK/r4-pc-eslint.log" pc_eslint_json="$WORK/r4-pc-eslint.json" pc_eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$pc_eslint_json" \
          src/pages/admin/repair/MerchantRepairList.jsx
      ) > "$pc_eslint_log" 2>&1 || pc_eslint_rc=$?
      local pc_undef; pc_undef="$(eslint_undef_count "$pc_eslint_json")"
      local pc_eslint_exit=0; [ "$pc_eslint_rc" -eq 0 ] || pc_eslint_exit=1
      info "r4 pc_eslint_rc=$pc_eslint_rc no_undef=$pc_undef"
      emit PC_ESLINT_UNDEF "$pc_undef"
      emit PC_ESLINT_EXIT "$pc_eslint_exit"
      expect PC_ESLINT_UNDEF "$pc_undef" 0 || failed=1
      expect PC_ESLINT_EXIT "$pc_eslint_exit" 0 || failed=1
      if [ "$pc_eslint_rc" -ne 0 ]; then tail -n 40 "$pc_eslint_log" >&2 || true; fi

      local pc_build_log="$WORK/r4-pc-build.log" pc_build_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy npm run build
      ) > "$pc_build_log" 2>&1 || pc_build_rc=$?
      local pc_build_exit=0; [ "$pc_build_rc" -eq 0 ] || pc_build_exit=1
      info "r4 pc_build_rc=$pc_build_rc"
      emit PC_BUILD_EXIT "$pc_build_exit"
      expect PC_BUILD_EXIT "$pc_build_exit" 0 || failed=1
      if [ "$pc_build_rc" -ne 0 ]; then tail -n 40 "$pc_build_log" >&2 || true; fi

      return "$failed"
      ;;
    r5)
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local api=docs/spec/api/api.md ui=docs/spec/ui/ui.md cases=docs/cases/repair-service.md zh=frontend-mobile/src/i18n/locales/zh-CN.json
      local v

      v=0
      grep -qF '#3728' "$api" && grep -qF 'customer_phone' "$api" && \
        grep -qF '批量回填' "$api" && v=1
      emit DOC_API_LIST_CUSTOMER_PHONE "$v"; expect DOC_API_LIST_CUSTOMER_PHONE "$v" 1 || failed=1

      v=0
      grep -qF 'allowsServiceOrder' "$api" && grep -qF 'customer.phone' "$api" && \
        grep -qF '#3728' "$api" && v=1
      emit DOC_API_DETAIL_CONTACT "$v"; expect DOC_API_DETAIL_CONTACT "$v" 1 || failed=1

      v=0
      grep -qF '#3728' "$ui" && grep -qF '顾客手机号' "$ui" && \
        grep -qF '顾客联系信息' "$ui" && grep -qF '未提供' "$ui" && v=1
      emit DOC_UI_TECH_CONTACT "$v"; expect DOC_UI_TECH_CONTACT "$v" 1 || failed=1

      v=0
      grep -qF '#3728' "$cases" && grep -qF '顾客联系信息' "$cases" && \
        grep -qF 'customer_phone' "$cases" && v=1
      emit DOC_CASE_REPAIR_CONTACT "$v"; expect DOC_CASE_REPAIR_CONTACT "$v" 1 || failed=1

      local inv_log="$WORK/r5-i18n-verify.log" inv_rc=0
      heavy node scripts/i18n-inventory-verify.mjs --parity --check-supplemental --check-md docs/ops/i18n-inventory.md > "$inv_log" 2>&1 || inv_rc=$?
      local inv_exit=0; [ "$inv_rc" -eq 0 ] || inv_exit=1
      info "r5 i18n_inventory_verify_exit=$inv_rc"
      emit I18N_INVENTORY_VERIFY_EXIT "$inv_exit"
      expect I18N_INVENTORY_VERIFY_EXIT "$inv_exit" 0 || failed=1
      if [ "$inv_rc" -ne 0 ]; then tail -n 40 "$inv_log" >&2 || true; fi

      local docs_ok=1
      local doc
      for doc in "$api" "$ui" "$cases"; do
        if grep -qF 'service_address' "$doc" || grep -qF '上门/发回地址' "$doc"; then docs_ok=0; fi
      done
      grep -qF '"顾客联系信息": "顾客联系信息"' "$zh" || docs_ok=0
      grep -qF '"顾客手机号": "顾客手机号"' "$zh" || docs_ok=0
      grep -qF '"未提供": "未提供"' "$zh" || docs_ok=0
      local docs_exit=0
      [ "$failed" -eq 0 ] && [ "$docs_ok" = "1" ] || docs_exit=1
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
