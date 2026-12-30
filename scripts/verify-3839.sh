#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3839.sh — evidence runner for #3839
#   PC 首次登录强制修改密码页：H5 480 窄卡片 → PC 桌面双栏认证壳
#
# 用法：bash scripts/verify-3839.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3839/R1-first-login-desktop-dom.txt
#       esbuild + headless Chromium 真实 DOM：首次登录桌面双栏布局/品牌栏/
#       Alert/表单/提交 POST+跳转 `/`/无溢出/无 JS 错误 + 旧 480 负例判红
#   r2  docs/evidence/3839/R2-normal-mode-dom.txt
#       esbuild + headless Chromium 真实 DOM：普通模式 480 卡片/无 Alert/
#       按钮文案「修改密码」/取消回 `/profile`/无 JS 错误
#   r3  docs/evidence/3839/R3-wiring-and-docs.txt
#       Node 22 node --test 源码接线守卫 + 注入负例 + UI 规格文档同步
#   r4  docs/evidence/3839/R4-lint-build.txt
#       Node 22 ESLint（no-undef=0）+ 清空 dist 后 fresh `npm run build`
#   all 顺序生成 r1..r4 并统一对账
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3839/plan.md）。
#   * 重命令（node/npm/eslint）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3839.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3839.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3839
PC_DIR="$REPO/frontend-pc"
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
    r1) printf '%s\n' "$OUT_DIR/R1-first-login-desktop-dom.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-normal-mode-dom.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-wiring-and-docs.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-lint-build.txt" ;;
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

collect_tokens() { # collect_tokens <log> <tokens...> ; returns 1 on mismatch
  local log="$1"; shift
  local failed=0 token v
  for token in "$@"; do
    v="$(tok "$log" "$token")"
    emit "$token" "$v"
    expect "$token" "$v" 1 || failed=1
  done
  return "$failed"
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local ui_log="$WORK/r1-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3839-ui.mjs" first-login ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r1 ui_rc=$ui_rc"
      emit R1_UI_EXIT "$ui_exit"
      expect R1_UI_EXIT "$ui_exit" 0 || failed=1
      if [ "$ui_rc" -ne 0 ]; then
        echo "# r1 ui failure tail:" >&2
        strip_ansi "$ui_log" | tail -n 120 >&2 || true
      fi
      collect_tokens "$ui_log" \
        UI3839_FIRST_LOGIN_DESKTOP_SHELL UI3839_FIRST_LOGIN_BRAND_LEFT \
        UI3839_FIRST_LOGIN_FORM_VISIBLE UI3839_FIRST_LOGIN_SUBMIT_REDIRECT \
        UI3839_FIRST_LOGIN_NO_OVERFLOW UI3839_FIRST_LOGIN_NO_JS_ERRORS \
        UI3839_NEGATIVE_LEGACY_MOBILE_CARD_REJECTED || failed=1
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local ui_log="$WORK/r2-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3839-ui.mjs" normal ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r2 ui_rc=$ui_rc"
      emit R2_UI_EXIT "$ui_exit"
      expect R2_UI_EXIT "$ui_exit" 0 || failed=1
      if [ "$ui_rc" -ne 0 ]; then
        echo "# r2 ui failure tail:" >&2
        strip_ansi "$ui_log" | tail -n 120 >&2 || true
      fi
      collect_tokens "$ui_log" \
        UI3839_NORMAL_MODE_CARD_MAX480 UI3839_NORMAL_MODE_NO_FIRST_LOGIN_ALERT \
        UI3839_NORMAL_MODE_CANCEL_BACK UI3839_NORMAL_MODE_SUBMIT_COPY \
        UI3839_NORMAL_MODE_NO_JS_ERRORS || failed=1
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local test_log="$WORK/r3-node-test.log" test_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy node --test tests/changePasswordLayout-3839.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      local node_exit=0
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r3 node_test_rc=$test_rc"
      emit R3_NODE_TEST_EXIT "$node_exit"
      expect R3_NODE_TEST_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# r3 node test failure tail:" >&2
        strip_ansi "$test_log" | tail -n 120 >&2 || true
      fi
      collect_tokens "$test_log" \
        T3839_WIRING_GUARDS T3839_NORMAL_MODE_PRESERVED T3839_DOCS_SYNCED \
        T3839_NEGATIVE_OLD_MOBILE_ROOT_RED T3839_NEGATIVE_BRAND_COLOR_RED \
        T3839_NEGATIVE_DOC_STALE_RED || failed=1
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local eslint_log="$WORK/r4-eslint.json" eslint_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --format json src/pages/ChangePassword.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      local lint_undef
      lint_undef="$(grep -o '"ruleId": *"no-undef"' "$eslint_log" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$lint_undef" ] || lint_undef=0
      info "r4 eslint_rc=$eslint_rc no_undef=$lint_undef"
      emit R4_ESLINT_EXIT "$eslint_exit"
      emit R4_ESLINT_UNDEF "$lint_undef"
      expect R4_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect R4_ESLINT_UNDEF "$lint_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 60 "$eslint_log" >&2 || true
      fi

      rm -rf "$PC_DIR/dist"
      local build_log="$WORK/r4-build.log" build_rc=0
      ( cd "$PC_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r4 build_rc=$build_rc"
      emit R4_BUILD_EXIT "$build_exit"
      expect R4_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 60 "$build_log" >&2 || true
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
    if out="$(verify_lib_finish "$ISSUE" --dir "$OUT_DIR" 2>&1)"; then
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
