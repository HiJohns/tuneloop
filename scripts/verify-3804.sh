#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3804.sh — evidence runner for #3804
#   H5/weapp「我的」金刚区租赁入口文案「服务中」→「租赁中」（对齐 in_lease 筛选）
#
# 用法：bash scripts/verify-3804.sh <r1|r2|r3|all> [row ...]
#   r1  docs/evidence/3804/R1-lease-label-render.txt
#       Node 22 vitest jsdom 真实 render：双端顾客/访客文案、点击导航、
#       in_lease 筛选高亮、角标保持、源码旧词负例守卫
#   r2  docs/evidence/3804/R2-regression-build.txt
#       Node 22 ESLint（no-undef）+ 6 文件定向 page-smoke + fresh
#       build:h5/build:weapp + weapp wxml 原生 HTML 探针
#   r3  docs/evidence/3804/R3-doc-sync.txt
#       只读静态文档审计（ui.md 顾客入口/双端一致/访客灰态/角标口径 +
#       h5-weapp-differences §2.1 #3804 登记）
#   all 顺序生成 r1..r3 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3804/plan.md）。
#   * 重命令（vitest/eslint/build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3804.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3804.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3804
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
    r1) printf '%s\n' "$OUT_DIR/R1-lease-label-render.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-regression-build.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-doc-sync.txt" ;;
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
          scripts/page-smoke/profile-lease-label-3804.test.jsx -t "#3804"
      ) > "$log" 2>&1 || rc=$?
      info "r1 vitest_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '(R1_H5_CUSTOMER_LABEL|R1_H5_CLICK_NAV|R1_WEAPP_CUSTOMER_LABEL|R1_WEAPP_CLICK_NAV|R1_WEAPP_GUEST_LABEL|R1_BADGE_PRESERVED|R1_SOURCE_OLD_LABEL_ABSENT|R1_NEGATIVE_OLD_LABEL_GUARD_REJECTS)=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        R1_H5_CUSTOMER_LABEL
        R1_H5_CLICK_NAV
        R1_WEAPP_CUSTOMER_LABEL
        R1_WEAPP_CLICK_NAV
        R1_WEAPP_GUEST_LABEL
        R1_BADGE_PRESERVED
        R1_SOURCE_OLD_LABEL_ABSENT
        R1_NEGATIVE_OLD_LABEL_GUARD_REJECTS
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit R1_VITEST_EXIT "$test_exit"
      expect R1_VITEST_EXIT "$test_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 120 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local eslint_log="$WORK/r2-eslint.log" eslint_json="$WORK/r2-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/Profile.jsx src/pages-weapp/Profile.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local no_undef=0
      no_undef="$(node -e '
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
      info "r2 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit R2_ESLINT_EXIT "$eslint_exit"
      emit R2_ESLINT_UNDEF "$no_undef"
      expect R2_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect R2_ESLINT_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint output tail:" >&2
        tail -n 30 "$eslint_log" >&2 || true
      fi

      local smoke_log="$WORK/r2-smoke.log" smoke_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/profile-lease-label-3804.test.jsx \
          scripts/page-smoke/profile-nav-layout-3764.test.jsx \
          scripts/page-smoke/profile-identity-badge-2502.test.jsx \
          scripts/page-smoke/profile-repair-group-3679.test.jsx \
          scripts/page-smoke/profile-membership-gate-3791.test.jsx \
          scripts/page-smoke/cart-profile-scroll-3373.test.jsx
      ) > "$smoke_log" 2>&1 || smoke_rc=$?
      local smoke_exit=0
      [ "$smoke_rc" -eq 0 ] || smoke_exit=1
      local smoke_clean
      smoke_clean="$(strip_ansi "$smoke_log")"
      local smoke_passed=0
      if printf '%s\n' "$smoke_clean" | grep -qE '[1-9][0-9]* passed' && \
         ! printf '%s\n' "$smoke_clean" | grep -qE '[1-9][0-9]* failed'; then
        smoke_passed=1
      fi
      info "r2 smoke_rc=$smoke_rc smoke_passed=$smoke_passed"
      emit R2_TARGETED_SMOKE_EXIT "$smoke_exit"
      emit R2_TARGETED_SMOKE_PASSED "$smoke_passed"
      expect R2_TARGETED_SMOKE_EXIT "$smoke_exit" 0 || failed=1
      expect R2_TARGETED_SMOKE_PASSED "$smoke_passed" 1 || failed=1
      if [ "$smoke_rc" -ne 0 ]; then
        echo "# targeted smoke failure tail:" >&2
        printf '%s\n' "$smoke_clean" | tail -n 100 >&2 || true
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
      emit R2_H5_BUILD_EXIT "$h5_exit"
      expect R2_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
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
      emit R2_WEAPP_BUILD_EXIT "$weapp_exit"
      expect R2_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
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
      emit R2_WEAPP_RAW_HTML "$raw_html_count"
      expect R2_WEAPP_RAW_HTML "$raw_html_count" 0 || failed=1
      return "$failed"
      ;;
    r3)
      local failed=0
      local ui_spec="$REPO/docs/spec/ui/ui.md"
      local diffs="$REPO/docs/cases/h5-weapp-differences.md"
      local lease_label=0 badge_label=0 guest_label=0 registered=0

      if [ -r "$ui_spec" ]; then
        local lease_ok=1
        grep -Fq -- '`租赁中` → `/my-leases?status=in_lease`' "$ui_spec" || lease_ok=0
        grep -Fq -- '租赁记录 / 维修记录 / 待支付 / 租赁中' "$ui_spec" || lease_ok=0
        grep -Fq -- '#3804' "$ui_spec" || lease_ok=0
        if grep -Fq -- '`服务中` → `/my-leases?status=in_lease`' "$ui_spec"; then
          lease_ok=0
        fi
        lease_label="$lease_ok"

        if grep -Fq -- '（顾客）待支付 + 租赁中' "$ui_spec"; then
          badge_label=1
        fi
        if grep -Fq -- '待付款 / 租赁中 / 维修中' "$ui_spec"; then
          guest_label=1
        fi
      fi

      if [ -r "$diffs" ]; then
        local row
        row="$(grep -E '^\|.*#3804' "$diffs" | head -n 1 || true)"
        if [ -n "$row" ]; then
          registered=1
          for term in '我的金刚区租赁入口文案' '租赁中' 'in_lease' '两端一致'; do
            printf '%s\n' "$row" | grep -Fq -- "$term" || registered=0
          done
        fi
      fi

      local doc_exit=0
      [ "$lease_label" = "1" ] && [ "$badge_label" = "1" ] && [ "$guest_label" = "1" ] && [ "$registered" = "1" ] || doc_exit=1
      info "r3 lease_label=$lease_label badge_label=$badge_label guest_label=$guest_label registered=$registered doc_exit=$doc_exit"
      emit R3_UI_SPEC_LEASE_LABEL "$lease_label"
      emit R3_UI_SPEC_BADGE_LABEL "$badge_label"
      emit R3_UI_SPEC_GUEST_LABEL "$guest_label"
      emit R3_H5_WEAPP_DIFF_REGISTERED "$registered"
      emit R3_DOC_AUDIT_EXIT "$doc_exit"
      expect R3_UI_SPEC_LEASE_LABEL "$lease_label" 1 || failed=1
      expect R3_UI_SPEC_BADGE_LABEL "$badge_label" 1 || failed=1
      expect R3_UI_SPEC_GUEST_LABEL "$guest_label" 1 || failed=1
      expect R3_H5_WEAPP_DIFF_REGISTERED "$registered" 1 || failed=1
      expect R3_DOC_AUDIT_EXIT "$doc_exit" 0 || failed=1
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
