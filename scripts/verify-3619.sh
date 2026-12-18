#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3619.sh — evidence runner for #3619
#   员工订单详情退款成功后不跳顾客支付页、提示退款成功并刷新为已完成（H5 + weapp）
#
# 用法：bash scripts/verify-3619.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3619/R1-h5-staff-refund.txt
#       vitest render: H5 OrderDetail 员工退款成功落点 + 可证伪负例
#   r2  docs/evidence/3619/R2-weapp-staff-refund.txt
#       vitest render: weapp OrderDetail 员工退款成功落点 + 可证伪负例
#   r3  docs/evidence/3619/R3-regression-build.txt
#       Node 22: ESLint（变更源文件）+ 定向 vitest 回归 + fresh build:h5/build:weapp + wxml 探针
#   r4  docs/evidence/3619/R4-docs.txt
#       docs/spec/ui/ui.md §3.12 员工退款成功落点口径静态断言
#   all 顺序生成 r1..r4 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3619/plan.md）。
#   * 重命令（vitest / eslint / build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3619.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3619.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3619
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

tok() { # tok <log> <NAME>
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
    r1) printf '%s\n' "$OUT_DIR/R1-h5-staff-refund.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-weapp-staff-refund.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-regression-build.txt" ;;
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
    r1|r2)
      if ! ensure_frontend_deps; then return 2; fi
      local pattern prefix tokens
      if [ "$row" = "r1" ]; then
        pattern="OD3619-H5"; prefix="H5"
        tokens=(H5_REFUND_POST H5_TOAST H5_NO_PAYMENT_NAV H5_RELOADED_COMPLETED H5_NO_BLOCKED_TEXT H5_NEGATIVE_RED)
      else
        pattern="OD3619-WEAPP"; prefix="WEAPP"
        tokens=(WEAPP_REFUND_POST WEAPP_TOAST WEAPP_NO_PAYMENT_REDIRECT WEAPP_RELOADED_COMPLETED WEAPP_NO_BLOCKED_TEXT WEAPP_NEGATIVE_RED)
      fi
      local log="$WORK/$row-vitest.log" rc=0 failed=0 i token
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/order-detail-refund-staff-3619.test.jsx -t "$pattern"
      ) > "$log" 2>&1 || rc=$?
      sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" \
        | grep -E '^(H5|WEAPP)_[A-Z0-9_]+=' > "$WORK/$row-tokens.txt" || true
      info "$row vitest_exit=$rc"
      for ((i = 0; i < ${#tokens[@]}; i++)); do
        token="${tokens[$i]}"
        local v
        v="$(tok "$WORK/$row-tokens.txt" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local vitest_exit=0
      if [ "$rc" -eq 0 ]; then vitest_exit=0; else vitest_exit=1; fi
      emit "${prefix}_VITEST_EXIT" "$vitest_exit"
      expect "${prefix}_VITEST_EXIT" "$vitest_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | tail -n 60 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps; then return 2; fi
      local failed=0
      local eslint_log="$WORK/r3-eslint.log" eslint_json="$WORK/r3-eslint.json"
      local eslint_rc=0
      local files=(
        src/pages/OrderDetail.jsx
        src/pages-weapp/order-detail/OrderDetail.jsx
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
      if [ "$eslint_rc" -eq 0 ]; then eslint_exit=0; else eslint_exit=1; fi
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
          scripts/page-smoke/order-detail-refund-staff-3619.test.jsx \
          scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx \
          scripts/page-smoke/agreement-download-3427.test.jsx \
          scripts/page-smoke/agreement-download-weapp-3427.test.jsx \
          scripts/page-smoke/agreement-sign-3428.test.jsx \
          scripts/page-smoke/verify-warning-bar-pending-3105.test.jsx \
          scripts/page-smoke/damage-receipt-3602.test.jsx \
          scripts/page-smoke/shortfall-payment-param-3399.test.jsx
      ) > "$vitest_log" 2>&1 || vitest_rc=$?
      local vitest_exit=0
      if [ "$vitest_rc" -eq 0 ]; then vitest_exit=0; else vitest_exit=1; fi
      info "r3 vitest_rc=$vitest_rc"
      emit MOBILE_VITEST_EXIT "$vitest_exit"
      expect MOBILE_VITEST_EXIT "$vitest_exit" 0 || failed=1
      if [ "$vitest_rc" -ne 0 ]; then
        echo "# regression vitest failure tail:" >&2
        sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$vitest_log" | tail -n 80 >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r3-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      if [ "$h5_rc" -eq 0 ]; then h5_exit=0; else h5_exit=1; fi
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
      if [ "$weapp_rc" -eq 0 ]; then weapp_exit=0; else weapp_exit=1; fi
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
      local ui_doc="docs/spec/ui/ui.md"
      local has_staff_refund=0 has_refresh=0 has_no_jump=0 has_blocked=0
      if grep -Fq '员工退款成功' "$ui_doc"; then has_staff_refund=1; fi
      if grep -Fq '刷新订单详情' "$ui_doc"; then has_refresh=1; fi
      if grep -Fq '不跳转顾客支付页' "$ui_doc"; then has_no_jump=1; fi
      if grep -Fq '员工账户不支持支付' "$ui_doc"; then has_blocked=1; fi
      local doc_ok=0
      if [ "$has_staff_refund" = "1" ] && [ "$has_refresh" = "1" ] && [ "$has_no_jump" = "1" ] && [ "$has_blocked" = "1" ]; then doc_ok=1; fi
      info "r4 has_staff_refund=$has_staff_refund has_refresh=$has_refresh has_no_jump=$has_no_jump has_blocked=$has_blocked"
      emit DOC_UI_3619 "$doc_ok"
      local failed=0
      expect DOC_UI_3619 "$doc_ok" 1 || failed=1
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
