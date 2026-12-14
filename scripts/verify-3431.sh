#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3431.sh — evidence runner for #3431
#   `scripts/verify-3359.sh` 把工作目录当 heavy 锁目录（host 锁退化 + 产品目录残留锁文件）。
#
# 用法：
#   bash scripts/verify-3431.sh r1   # 静态：3359 heavy() 结构 + 静态守卫 + 默认锁目录
#   bash scripts/verify-3431.sh r2   # 复跑 3359 r1（jsdom render/fireEvent）+ 锁位/残留
#   bash scripts/verify-3431.sh r3   # 复跑 3359 r2（weapp 构建，唯一一次）+ 锁位/残留
#   bash scripts/verify-3431.sh r4   # 复跑 3359 r4（7 个 cart 冒烟）+ 锁位/残留
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 本脚本**不自己跑重命令**：复跑一律走 3359 自己的入口，否则测不到被修的那份
#     `heavy()`。锁目录由 heavy-run.sh → lock-dir.sh 解析，调用方不透传。
#   * 3359 的历史相对断言（`PRE_FIX_HAS_REMOVE_ANCHOR` / doc `26×28` /
#     `CART_UNCHANGED_FILES`）属 historical_baseline，归 #3433（DL-9）；本单只断言
#     重命令与产物层（`*_HEAVY_TOKENS_FAIL=0` 划界），3359 原始 FAIL 行保留可读。
# =============================================================================
set -uo pipefail

MODE="${1:-all}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3431
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
V3359="$REPO/scripts/verify-3359.sh"
GUARD="$REPO/scripts/tests/test_verify_heavy_lock_dir.sh"
LOCK_DIR_SH="$HOME/.config/opencode/scripts/lock-dir.sh"
DEFAULT_LOCK_DIR="$HOME/.local/state/opencode/locks"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

[ -r "$V3359" ] || { echo "ERROR: missing 3359 runner: $V3359" >&2; exit 2; }
[ -r "$GUARD" ] || { echo "ERROR: missing lock-dir guard: $GUARD" >&2; exit 2; }
[ -r "$LOCK_DIR_SH" ] || { echo "ERROR: missing lock-dir.sh: $LOCK_DIR_SH" >&2; exit 2; }

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

# want TOKEN EXPECTED ACTUAL — emit EXPECTED on match, else 0 + FAIL line.
want() {
  local token="$1" expected="$2" actual="${3:-0}"
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

# --- shared helpers ---------------------------------------------------------

RUN_OUT=""
RUN_RC=0

# run_3359 <mode> — run the fixed runner, keep rc, print its FAIL:/RESULT:/token lines.
run_3359() {
  local mode="$1"
  RUN_OUT="$(bash "$V3359" "$mode" 2>&1)"
  RUN_RC=$?
  printf '%s\n' "$RUN_OUT" | grep -E '^(FAIL:|RESULT:|[A-Za-z][A-Za-z0-9_]*=)' || true
  return 0
}

# tok <NAME> — last NAME=<integer> from the 3359 output (empty when absent).
tok() {
  printf '%s\n' "$RUN_OUT" \
    | grep -oE "(^|[^A-Za-z0-9_])$1=[0-9]+" \
    | tail -1 | sed -E "s/.*$1=//"
}

# heavy_fail_rows <token-regex> — count `FAIL:<token> ...` rows for the listed tokens.
heavy_fail_rows() {
  printf '%s\n' "$RUN_OUT" | grep -cE "^FAIL:($1)" 2>/dev/null || true
}

lockdir_of() { bash "$LOCK_DIR_SH" 2>/dev/null | head -1; }

events_lines() {
  local dir file n
  dir="$(lockdir_of)"
  file="$dir/events.jsonl"
  if [ -r "$file" ]; then
    n="$(wc -l < "$file" | tr -d ' ')"
  else
    n=0
  fi
  printf '%s\n' "${n:-0}"
}

# lock_growth <before> <after> — 1 when the host lock event log grew.
lock_growth() {
  local before="${1:-0}" after="${2:-0}"
  if [ "${after:-0}" -gt "${before:-0}" ] 2>/dev/null; then
    printf '1\n'
  else
    printf '0\n'
  fi
}

# residue_files — lock residue in the product package dir / repo root.
residue_files() {
  local n
  n="$(
    {
      find "$REPO" -maxdepth 1 \( -name 'host.*' -o -name 'events.jsonl' -o -name 'host.queue' \) 2>/dev/null || true
      find "$REPO/frontend-mobile" -maxdepth 1 \( -name 'host.*' -o -name 'events.jsonl' -o -name 'host.queue' \) 2>/dev/null || true
    } | wc -l | tr -d ' '
  )"
  printf '%s\n' "${n:-0}"
}

# residue_untracked — lock residue visible to `git status` under frontend-mobile/.
residue_untracked() {
  local n
  n="$(git status --porcelain -uall 2>/dev/null | grep -cE '(^| )frontend-mobile/(host\.|events\.jsonl)' || true)"
  printf '%s\n' "${n:-0}"
}

# --- R1 — static: 3359 heavy() shape + lock-dir guard + default lock dir ------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2

  local bn=0
  bash -n "$V3359" || bn=1
  want V3359_BASH_N 0 "$bn"

  local dir_arg
  dir_arg="$(grep -c -- '--dir' "$V3359" 2>/dev/null || true)"
  [ -n "$dir_arg" ] || dir_arg=0
  want V3359_DIR_ARG 0 "$dir_arg"

  local callsite
  callsite="$(grep -cE 'heavy [0-9]+ "\$(REPO|PWD)/' "$V3359" 2>/dev/null || true)"
  [ -n "$callsite" ] || callsite=0
  want V3359_CALLSITE_DIR_ARG 0 "$callsite"

  local body
  body="$(awk '/^heavy\(\) *\{/{f=1} f{print} f && /^\}/{exit}' "$V3359")"
  if [ -z "$body" ]; then
    fail "heavy() body not found in $V3359"
  fi

  local no_dir_param=0
  if ! printf '%s\n' "$body" | grep -qE '(^|[[:space:]])dir='; then
    no_dir_param=1
  fi
  want V3359_HEAVY_NO_DIR_PARAM 1 "$no_dir_param"

  local timeout_only=0
  if printf '%s\n' "$body" | grep -qF 'local tmo="$1"'; then
    timeout_only=1
  fi
  want V3359_HEAVY_TIMEOUT_ONLY 1 "$timeout_only"

  local shift1=0
  if printf '%s\n' "$body" | grep -qE 'shift([[:space:]]|$)' \
    && ! printf '%s\n' "$body" | grep -qE 'shift[[:space:]]+2'; then
    shift1=1
  fi
  want V3359_HEAVY_SHIFT1 1 "$shift1"

  local guard_out guard_rc
  guard_out="$(bash "$GUARD" 2>&1)"
  guard_rc=$?
  printf '%s\n' "$guard_out"
  local gval
  gval() { printf '%s\n' "$guard_out" | sed -n "s/^$1=//p" | tail -1; }
  want GUARD_EXIT 0 "$guard_rc"
  want GUARD_VIOLATIONS 0 "$(gval HEAVY_DIR_VIOLATIONS)"
  want GUARD_NEGATIVE 2 "$(gval NEGATIVE_FLAGGED)"
  want GUARD_POSITIVE 0 "$(gval POSITIVE_FLAGGED)"
  local scanned scope_nonempty=0
  scanned="$(gval RUNNERS_SCANNED)"
  if [ -n "$scanned" ] && [ "$scanned" -gt 0 ] 2>/dev/null; then
    scope_nonempty=1
  fi
  want GUARD_SCOPE_NONEMPTY 1 "$scope_nonempty"

  local default_dir default_ok=0
  default_dir="$(env -u OPENCODE_LOCK_DIR -u HEAVY_LOCK_DIR bash "$LOCK_DIR_SH" 2>/dev/null | head -1)"
  if [ "$default_dir" = "$DEFAULT_LOCK_DIR" ]; then
    default_ok=1
  fi
  printf 'host_lock_dir_default=%s\n' "${default_dir:-<empty>}"
  want HOST_LOCK_DIR_DEFAULT 1 "$default_ok"

  return 0
}

# --- R2 — rerun 3359 r1 (jsdom render/fireEvent) + residue + lock position ---
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'lock_dir=%s\n' "$(lockdir_of)"

  local before after
  before="$(events_lines)"
  run_3359 r1
  after="$(events_lines)"
  printf 'R3359_R1_EXIT_RAW=%s\n' "$RUN_RC"
  printf 'host_lock_events_before=%s\nafter=%s\n' "$before" "$after"

  want R3359_R1_EXIT 0 "$RUN_RC"
  want R3359_R1_VITEST_EXIT 0 "$(tok VITEST_EXIT)"
  want R3359_R1_CART_REMOVE_TOP_RIGHT 1 "$(tok CART_REMOVE_TOP_RIGHT)"
  want R3359_R1_CART_DAYS_BELOW_COVER 1 "$(tok CART_DAYS_BELOW_COVER)"
  want RESIDUE_PRODUCT_FILES 0 "$(residue_files)"
  want RESIDUE_GIT_UNTRACKED 0 "$(residue_untracked)"
  want HOST_LOCK_EVENTS_GROWTH 1 "$(lock_growth "$before" "$after")"
  return 0
}

# --- R3 — rerun 3359 r2 (weapp build probe) + residue + lock position --------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'lock_dir=%s\n' "$(lockdir_of)"

  local before after
  before="$(events_lines)"
  run_3359 r2
  after="$(events_lines)"
  printf 'R3359_R2_EXIT_RAW=%s\n' "$RUN_RC"
  printf 'host_lock_events_before=%s\nafter=%s\n' "$before" "$after"

  want R3359_R2_WEAPP_BUILD_EXIT 0 "$(tok WEAPP_BUILD_EXIT)"
  want R3359_R2_PRODUCT_REMOVE_ANCHOR 1 "$(tok PRODUCT_REMOVE_ANCHOR)"
  want R3359_R2_PRODUCT_DAYS_ANCHOR 1 "$(tok PRODUCT_DAYS_ANCHOR)"
  want R3359_R2_PRODUCT_REMOVE_GLYPH 1 "$(tok PRODUCT_REMOVE_GLYPH)"
  want R3359_R2_NATIVE_HTML_TAGS 0 "$(tok NATIVE_HTML_TAGS)"
  want R3359_R2_HEAVY_TOKENS_FAIL 0 \
    "$(heavy_fail_rows 'WEAPP_BUILD_EXIT|PRODUCT_ANCHOR_FILES|PRODUCT_REMOVE_ANCHOR|PRODUCT_DAYS_ANCHOR|PRODUCT_REMOVE_GLYPH|NATIVE_HTML_TAGS')"
  want RESIDUE_PRODUCT_FILES 0 "$(residue_files)"
  want HOST_LOCK_EVENTS_GROWTH 1 "$(lock_growth "$before" "$after")"
  return 0
}

# --- R4 — rerun 3359 r4 (7 cart smoke cases) + residue + lock position -------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'lock_dir=%s\n' "$(lockdir_of)"

  local before after
  before="$(events_lines)"
  run_3359 r4
  after="$(events_lines)"
  printf 'R3359_R4_EXIT_RAW=%s\n' "$RUN_RC"
  printf 'host_lock_events_before=%s\nafter=%s\n' "$before" "$after"

  want R3359_R4_CART_REGRESSION_FILES 7 "$(tok CART_REGRESSION_FILES)"
  want R3359_R4_CART_REGRESSION_EXIT 0 "$(tok CART_REGRESSION_EXIT)"
  want R3359_R4_HEAVY_TOKENS_FAIL 0 "$(heavy_fail_rows 'CART_REGRESSION_FILES|CART_REGRESSION_EXIT')"
  want RESIDUE_PRODUCT_FILES 0 "$(residue_files)"
  want HOST_LOCK_EVENTS_GROWTH 1 "$(lock_growth "$before" "$after")"
  return 0
}

run_mode() {
  case "$1" in
    r1) run_r1 ;;
    r2) run_r2 ;;
    r3) run_r3 ;;
    r4) run_r4 ;;
  esac
}

run_mode "$MODE"
MODE_RC=$?

if [ "$MODE_RC" != "0" ]; then
  fail "mode $MODE returned rc=$MODE_RC"
fi

if [ "$FAILED" != "0" ]; then
  # 失败时仍打印合同对账明细（但过滤掉它自己的 RESULT 行，避免与本 runner 的
  # 末行 `RESULT: FAIL` 冲突）。
  bash "$REPO/scripts/contract-tokens.sh" --plan "$PLAN" --issue "$ISSUE" --verify 2>&1 \
    | grep -v '^RESULT:' || true
  verify_lib_result fail
  exit 1
fi

verify_lib_finish "$ISSUE" --plan "$PLAN"
exit $?
