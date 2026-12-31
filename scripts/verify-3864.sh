#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3864.sh — evidence runner for #3864
#   Login page removes forced agreement; explicit consent flow retained for
#   first-time registration/profile completion; docs sync.
#
# 用法：bash scripts/verify-3864.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3864/R1-login-no-consent.txt
#       vitest jsdom render：登录页无勾选控件/游客入口/微信与账密登录无同意键可提交
#   r2  docs/evidence/3864/R2-consent-retained.txt
#       vitest jsdom render：Register 同意流 + ContentPage 15s 门控 + ProfileComplete 阻断
#   r3  docs/evidence/3864/R3-lint-regression-build-h5.txt
#       Node 22 ESLint (no-undef=0) + 6 文件定向回归 + fresh build:h5
#   r4  docs/evidence/3864/R4-build-weapp-probe.txt
#       fresh build:weapp + wxml 原生 HTML 交互/媒体标签探针
#   r5  docs/evidence/3864/R5-docs-sync.txt
#       4 份文档口径同步静态校验
#
# 约定（#3046）：首行 provenance、末行 RESULT，token 唯一源 = docs/evidence/3864/plan.md。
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
      echo "usage: bash scripts/verify-3864.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3864.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3864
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
    r1) printf '%s\n' "$OUT_DIR/R1-login-no-consent.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-consent-retained.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-lint-regression-build-h5.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-build-weapp-probe.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-docs-sync.txt" ;;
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

collect_tokens() {
  local clean_log="$1" tokens_file="$2" spec="$3"
  local patterns=""
  local pair name
  for pair in $spec; do
    name="${pair%%=*}"
    if [ -z "$patterns" ]; then patterns="$name"; else patterns="$patterns|$name"; fi
  done
  grep -oE "($patterns)=[0-9-]+" "$clean_log" > "$tokens_file" || true
}

emit_and_check() {
  local tokens_file="$1" spec="$2"
  local pair name expected v rc=0
  for pair in $spec; do
    name="${pair%%=*}"
    expected="${pair#*=}"
    v="$(tok "$tokens_file" "$name")"
    emit "$name" "$v"
    if ! expect "$name" "$v" "$expected"; then
      rc=1
    fi
  done
  return "$rc"
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local rc=0 log="$WORK/r1-vitest.log"
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run \
          --config vitest.config.js \
          scripts/page-smoke/login-agreement-3864.test.jsx
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "${log%.log}.clean.log"
      info "r1 vitest_exit=$rc"
      local clean_log="${log%.log}.clean.log" tokens_file="$WORK/r1-tokens.txt"
      collect_tokens "$clean_log" "$tokens_file" \
        "LOGIN_NO_AGREEMENT_CHECKBOX LOGIN_NO_CONSENT_GATE_WX LOGIN_NO_CONSENT_GATE_PWD LOGIN_NO_BLOCK_TOAST LOGIN_NO_CONSENT_REDIRECT"
      emit_and_check "$tokens_file" \
        "LOGIN_NO_AGREEMENT_CHECKBOX=1 LOGIN_NO_CONSENT_GATE_WX=1 LOGIN_NO_CONSENT_GATE_PWD=1 LOGIN_NO_BLOCK_TOAST=1 LOGIN_NO_CONSENT_REDIRECT=1" \
        || failed=1
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit R1_VITEST_EXIT "$test_exit"
      expect R1_VITEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$clean_log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local rc=0 log="$WORK/r2-vitest.log"
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run \
          --config vitest.config.js \
          scripts/page-smoke/agreement-consent-retained-3864.test.jsx
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "${log%.log}.clean.log"
      info "r2 vitest_exit=$rc"
      local clean_log="${log%.log}.clean.log" tokens_file="$WORK/r2-tokens.txt"
      collect_tokens "$clean_log" "$tokens_file" \
        "REGISTER_CONSENT_CHECKBOX_PRESENT REGISTER_CONSENT_REQUIRED REGISTER_CONSENT_OPENS_FLOW PROFILE_COMPLETE_CONSENT_REQUIRED CONTENT_CONSENT_15S_GATE"
      emit_and_check "$tokens_file" \
        "REGISTER_CONSENT_CHECKBOX_PRESENT=1 REGISTER_CONSENT_REQUIRED=1 REGISTER_CONSENT_OPENS_FLOW=1 PROFILE_COMPLETE_CONSENT_REQUIRED=1 CONTENT_CONSENT_15S_GATE=1" \
        || failed=1
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit R2_VITEST_EXIT "$test_exit"
      expect R2_VITEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$clean_log" >&2 || true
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
          src/pages-weapp/login/Login.jsx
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
      emit R3_ESLINT_EXIT "$eslint_exit"
      emit R3_ESLINT_UNDEF "$eslint_no_undef"
      expect R3_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect R3_ESLINT_UNDEF "$eslint_no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        tail -n 60 "$eslint_log" >&2 || true
      fi

      local reg_files=(
        scripts/page-smoke/login-password-3565.test.jsx
        scripts/page-smoke/login-password-3601.test.jsx
        scripts/page-smoke/single-page-nav-3838.test.jsx
        scripts/page-smoke/agreement-consent-stacked-3838.test.jsx
        scripts/page-smoke/register-address-3313.test.jsx
        scripts/page-smoke/second-doc-type-3562.test.jsx
      )
      local reg_count=0 f
      for f in "${reg_files[@]}"; do
        [ -f "$MOBILE_DIR/$f" ] && reg_count=$((reg_count + 1))
      done
      local reg_log="$WORK/r3-regression.log" reg_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js "${reg_files[@]}"
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r3 regression_rc=$reg_rc files=$reg_count"
      emit R3_REGRESSION_TESTS "$reg_count"
      emit R3_REGRESSION_EXIT "$reg_exit"
      expect R3_REGRESSION_TESTS "$reg_count" 6 || failed=1
      expect R3_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        strip_ansi "$reg_log" > "$WORK/r3-regression.clean.log"
        tail -n 120 "$WORK/r3-regression.clean.log" >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5"
      local h5_log="$WORK/r3-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r3 build_h5_rc=$h5_rc"
      emit R3_BUILD_H5_EXIT "$h5_exit"
      expect R3_BUILD_H5_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        tail -n 60 "$h5_log" >&2 || true
      fi
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi

      rm -rf "$MOBILE_DIR/dist-weapp"
      local wapp_log="$WORK/r4-build-weapp.log" wapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$wapp_log" 2>&1 || wapp_rc=$?
      local wapp_exit=0
      [ "$wapp_rc" -eq 0 ] || wapp_exit=1
      info "r4 build_weapp_rc=$wapp_rc"
      emit R4_BUILD_WEAPP_EXIT "$wapp_exit"
      expect R4_BUILD_WEAPP_EXIT "$wapp_exit" 0 || failed=1
      if [ "$wapp_rc" -ne 0 ]; then
        tail -n 60 "$wapp_log" >&2 || true
      fi

      local native_tags=999
      if [ -f "$MOBILE_DIR/dist-weapp/app.json" ]; then
        native_tags="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
          "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null \
          | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
      else
        info "r4 missing_dist_app_json=1"
      fi
      info "r4 wxml_native_tags=$native_tags"
      emit R4_WXML_NATIVE_TAGS "$native_tags"
      expect R4_WXML_NATIVE_TAGS "$native_tags" 0 || failed=1
      return "$failed"
      ;;
    r5)
      local doc_account doc_ui doc_diff doc_wechat
      doc_account=1
      grep -qF '仅首次建立账号/服务关系的页面' docs/cases/account-select.md || doc_account=0
      grep -qF '登录页不适用（#3864）' docs/cases/account-select.md || doc_account=0
      if grep -qF 'H5 注册页 / weapp 登录页 / weapp 补全页的勾选框' docs/cases/account-select.md; then
        doc_account=0
      fi
      doc_ui=1
      grep -qF '**不适用** weapp 登录页' docs/spec/ui/ui.md || doc_ui=0
      grep -qF '**登录页（#3864）**' docs/spec/ui/ui.md || doc_ui=0
      doc_diff=1
      grep -qF '无强制协议勾选/无 15 秒同意流' docs/cases/h5-weapp-differences.md || doc_diff=0
      grep -qF '登录页两端均不得强制阅读协议或阻断登录' docs/cases/h5-weapp-differences.md || doc_diff=0
      doc_wechat=1
      grep -qF '登录页不要求协议同意（#3864）' docs/topics/wechat/wechat-login.md || doc_wechat=0
      grep -qF '仅保留在首次注册/补全场景' docs/topics/wechat/wechat-login.md || doc_wechat=0
      info "r5 doc_account=$doc_account doc_ui=$doc_ui doc_diff=$doc_diff doc_wechat=$doc_wechat"
      emit DOC_ACCOUNT_SELECT_UPDATED "$doc_account"
      emit DOC_UI_SECTION_UPDATED "$doc_ui"
      emit DOC_H5_WEAPP_A19_UPDATED "$doc_diff"
      emit DOC_WECHAT_LOGIN_UPDATED "$doc_wechat"
      expect DOC_ACCOUNT_SELECT_UPDATED "$doc_account" 1 || failed=1
      expect DOC_UI_SECTION_UPDATED "$doc_ui" 1 || failed=1
      expect DOC_H5_WEAPP_A19_UPDATED "$doc_diff" 1 || failed=1
      expect DOC_WECHAT_LOGIN_UPDATED "$doc_wechat" 1 || failed=1
      local sync_ok=1
      [ "$doc_account" = "1" ] && [ "$doc_ui" = "1" ] && [ "$doc_diff" = "1" ] && [ "$doc_wechat" = "1" ] || sync_ok=0
      emit R5_DOC_SYNC_OK "$sync_ok"
      expect R5_DOC_SYNC_OK "$sync_ok" 1 || failed=1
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
