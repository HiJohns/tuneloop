#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3835.sh — evidence runner for #3835
#   [UX][H5] 支付确认页「使用乐币」数字输入框缺少内边距/高度不足
#
# 用法：bash scripts/verify-3835.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3835/R1-h5-gift-input-render.txt
#       H5 jsdom render：乐币/优惠码输入框 inline style 契约 + 一致性 + 可输入 + 旧样式负例
#   r2  docs/evidence/3835/R2-weapp-gift-input-render.txt
#       weapp env jsdom render：乐币/优惠码输入框 inline style 契约 + 一致性 + 旧样式负例
#   r3  docs/evidence/3835/R3-regression.txt
#       Node 22 ESLint（no-undef=0）+ page-smoke 回归（按计划 D9 排除基线陈旧测试）
#   r4  docs/evidence/3835/R4-build.txt
#       fresh build:h5 (Taro) + build (vite) + build:weapp + 产物存在性 + weapp wxml 原生 HTML 探针
#
# 约定（#3046）：首行 provenance、末行 RESULT，token 唯一源 = docs/evidence/3835/plan.md。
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
      echo "usage: bash scripts/verify-3835.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3835.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3835
MOBILE_DIR="$REPO/frontend-mobile"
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

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() {
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  if [ -z "$v" ]; then
    printf 'MISSING\n'
  else
    printf '%s\n' "$v"
  fi
}

expect() {
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  info "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-h5-gift-input-render.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-weapp-gift-input-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-regression.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-build.txt" ;;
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
  [ -e "$MOBILE_DIR/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -e "$MOBILE_DIR/node_modules" ]
}

run_vitest_filtered() {
  local row="$1" pattern="$2" log="$3"
  local rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/payment-gift-input-3835.test.jsx -t "$pattern"
  ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$WORK/${row}-clean.log"
  return "$rc"
}

collect_tokens() {
  local row="$1" log="$WORK/$1-clean.log" tokens_file="$WORK/$1-tokens.txt"
  shift
  grep -oE "($(IFS='|'; printf '%s' "$*"))=[0-9-]+" "$log" > "$tokens_file" 2>/dev/null || true
  local token v failed=0
  for token in "$@"; do
    v="$(tok "$tokens_file" "$token")"
    emit "$token" "$v"
    expect "$token" "$v" 1 || failed=1
  done
  return "$failed"
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local rc=0
      run_vitest_filtered r1 '#3835 H5' "$WORK/r1-vitest.log" || rc=$?
      info "r1 vitest_exit=$rc"
      collect_tokens r1 \
        R1_H5_GIFT_INPUT_STYLE_CONTRACT R1_H5_GIFT_COUPON_CONSISTENT \
        R1_H5_GIFT_INPUT_ACCEPTS_VALUE R1_H5_NEGATIVE_OLD_STYLE_RED || failed=1
      local render_exit=0
      [ "$rc" -eq 0 ] || render_exit=1
      emit R1_RENDER_EXIT "$render_exit"
      expect R1_RENDER_EXIT "$render_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$WORK/r1-clean.log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local rc=0
      run_vitest_filtered r2 '#3835 WEAPP' "$WORK/r2-vitest.log" || rc=$?
      info "r2 vitest_exit=$rc"
      collect_tokens r2 \
        R2_WEAPP_GIFT_INPUT_STYLE_CONTRACT R2_WEAPP_GIFT_COUPON_CONSISTENT \
        R2_WEAPP_NEGATIVE_OLD_STYLE_RED || failed=1
      local render_exit=0
      [ "$rc" -eq 0 ] || render_exit=1
      emit R2_RENDER_EXIT "$render_exit"
      expect R2_RENDER_EXIT "$render_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$WORK/r2-clean.log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi

      local eslint_log="$WORK/r3-eslint.log" eslint_json="$WORK/r3-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/Payment.jsx \
          src/pages-weapp/payment/Payment.jsx \
          scripts/page-smoke/payment-gift-input-3835.test.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_no_undef
      eslint_no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("999"); process.exit(0); }
        console.log(n);
      ' "$eslint_json" 2>/dev/null || echo 999)"
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r3 eslint_rc=$eslint_rc no_undef=$eslint_no_undef"
      emit R3_ESLINT_UNDEF "$eslint_no_undef"
      emit R3_ESLINT_EXIT "$eslint_exit"
      expect R3_ESLINT_UNDEF "$eslint_no_undef" 0 || failed=1
      expect R3_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        tail -n 40 "$eslint_log" >&2 || true
      fi

      local smoke_log="$WORK/r3-smoke.log" smoke_rc=0
      local smoke_cmd="npm run smoke -- --retry=2 --exclude scripts/page-smoke/h5-page-header-pages-3765.test.jsx"
      info "r3 smoke_cmd=$smoke_cmd (D9: exclude baseline-stale h5-page-header-pages-3765.test.jsx; owned by #3817 Rev 2 D13)"
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run smoke -- --retry=2 --exclude scripts/page-smoke/h5-page-header-pages-3765.test.jsx
      ) > "$smoke_log" 2>&1 || smoke_rc=$?
      strip_ansi "$smoke_log" > "$WORK/r3-smoke.clean.log"
      local smoke_exit=0
      [ "$smoke_rc" -eq 0 ] || smoke_exit=1
      local smoke_pass=0
      if [ "$smoke_rc" -eq 0 ] \
        && grep -qE '[0-9]+ passed' "$WORK/r3-smoke.clean.log" \
        && ! grep -qE '[0-9]+ failed' "$WORK/r3-smoke.clean.log"; then
        smoke_pass=1
      fi
      info "r3 smoke_rc=$smoke_rc smoke_pass=$smoke_pass"
      emit R3_SMOKE_EXIT "$smoke_exit"
      emit R3_SMOKE_TESTS_PASS "$smoke_pass"
      expect R3_SMOKE_EXIT "$smoke_exit" 0 || failed=1
      expect R3_SMOKE_TESTS_PASS "$smoke_pass" 1 || failed=1
      if [ "$smoke_rc" -ne 0 ]; then
        tail -n 100 "$WORK/r3-smoke.clean.log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi

      rm -rf "$MOBILE_DIR/dist" "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r4-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r4 build_h5_rc=$h5_rc"
      emit R4_H5_BUILD_EXIT "$h5_exit"
      expect R4_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        tail -n 40 "$h5_log" >&2 || true
      fi

      local vite_log="$WORK/r4-build-vite.log" vite_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build
      ) > "$vite_log" 2>&1 || vite_rc=$?
      local vite_exit=0
      [ "$vite_rc" -eq 0 ] || vite_exit=1
      info "r4 build_vite_rc=$vite_rc"
      emit R4_H5_VITE_BUILD_EXIT "$vite_exit"
      expect R4_H5_VITE_BUILD_EXIT "$vite_exit" 0 || failed=1
      if [ "$vite_rc" -ne 0 ]; then
        tail -n 40 "$vite_log" >&2 || true
      fi

      local weapp_log="$WORK/r4-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r4 build_weapp_rc=$weapp_rc"
      emit R4_WEAPP_BUILD_EXIT "$weapp_exit"
      expect R4_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        tail -n 40 "$weapp_log" >&2 || true
      fi

      local taro_app_js=0 h5_index=0 page_js=0 raw_html_count=0
      if [ -s "$MOBILE_DIR/dist-h5/js/app.js" ]; then taro_app_js=1; fi
      if [ -s "$MOBILE_DIR/dist/index.html" ]; then h5_index=1; fi
      if [ -f "$MOBILE_DIR/dist-weapp/pages-weapp/payment/index.js" ]; then page_js=1; fi
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r4 taro_app_js=$taro_app_js h5_index=$h5_index page_js=$page_js raw_html_count=$raw_html_count"
      emit R4_H5_TARO_APP_JS "$taro_app_js"
      emit R4_H5_INDEX "$h5_index"
      emit R4_WEAPP_PAGE_JS "$page_js"
      emit R4_WEAPP_RAW_HTML "$raw_html_count"
      expect R4_H5_TARO_APP_JS "$taro_app_js" 1 || failed=1
      expect R4_H5_INDEX "$h5_index" 1 || failed=1
      expect R4_WEAPP_PAGE_JS "$page_js" 1 || failed=1
      expect R4_WEAPP_RAW_HTML "$raw_html_count" 0 || failed=1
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
    grep -E '^# CHECK:.*MISMATCH' "$body" >&2 || true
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
