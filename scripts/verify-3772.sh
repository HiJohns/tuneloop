#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3772.sh — evidence runner for #3772
#   checkout-post-order-3172 共享 render helper 等待默认地址摘要回填（#3727 异步自动选中）
#
# 用法：bash scripts/verify-3772.sh <r1|r2|r3|all> [row ...]
#   r1  docs/evidence/3772/R1-checkout-post-order.txt
#       Node 22 vitest run checkout-post-order-3172.test.jsx（11 用例）
#       采集 passed/failed 与既有 emit token（提交/批量路由）
#   r2  docs/evidence/3772/R2-smoke-full.txt
#       Node 22 npm run smoke（全量 page-smoke 回归，退出码 0）
#   r3  docs/evidence/3772/R3-eslint.txt
#       Node 22 ESLint JSON 统计修改测试文件的 no-undef
#   all 顺序生成 r1..r3 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3772/plan.md）。
#   * 重命令逐条经 heavy-run.sh --scope host。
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
      echo "usage: bash scripts/verify-3772.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3772.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3772
MOBILE_DIR="$REPO/frontend-mobile"
TEST_FILE="scripts/page-smoke/checkout-post-order-3172.test.jsx"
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
    r1) printf '%s\n' "$OUT_DIR/R1-checkout-post-order.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-smoke-full.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-eslint.txt" ;;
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

count_vitest_summary() { # count_vitest_summary <log> passed|failed
  local log="$1" kind="$2" line n
  line="$(strip_ansi "$log" | grep -E '^[[:space:]]*Tests[[:space:]]' | tail -n 1)"
  if [ "$kind" = "passed" ]; then
    n="$(printf '%s\n' "$line" | grep -oE '[0-9]+ passed' | tail -n 1 | grep -oE '[0-9]+')"
  else
    n="$(printf '%s\n' "$line" | grep -oE '[0-9]+ failed' | tail -n 1 | grep -oE '[0-9]+')"
  fi
  printf '%s\n' "${n:-0}"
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
        heavy ./node_modules/.bin/vitest run --config vitest.config.js "$TEST_FILE" --reporter=verbose
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$log.clean"
      info "r1 vitest_exit=$rc"
      local passed failed_n
      passed="$(count_vitest_summary "$log.clean" passed)"
      failed_n="$(count_vitest_summary "$log.clean" failed)"
      local tokens_file="$WORK/r1-tokens.txt"
      grep -oE '(^|[^A-Za-z0-9_])(WEAPP_SUBMIT_PAY|WEAPP_BATCH_PAY|H5_SUBMIT_PAY)=[0-9-]+' "$log.clean" \
        | grep -oE '(WEAPP_SUBMIT_PAY|WEAPP_BATCH_PAY|H5_SUBMIT_PAY)=[0-9-]+' > "$tokens_file" || true
      local vitest_exit=0
      [ "$rc" -eq 0 ] || vitest_exit=1
      emit R1_VITEST_EXIT "$vitest_exit"
      expect R1_VITEST_EXIT "$vitest_exit" 0 || failed=1
      emit R1_TESTS_PASSED "$passed"
      expect R1_TESTS_PASSED "$passed" 11 || failed=1
      emit R1_TESTS_FAILED "$failed_n"
      expect R1_TESTS_FAILED "$failed_n" 0 || failed=1
      local v name
      for name in WEAPP_SUBMIT_PAY H5_SUBMIT_PAY WEAPP_BATCH_PAY; do
        v="$(tok "$tokens_file" "$name")"
        emit "R1_$name" "$v"
        expect "R1_$name" "$v" 1 || failed=1
      done
      grep -E 'Test Files|Tests |^✓|^×|FAIL' "$log.clean" | tail -n 30 | sed 's/^/# vitest /' || true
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
      local log="$WORK/r2-smoke.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run smoke
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$log.clean"
      local smoke_exit=0
      [ "$rc" -eq 0 ] || smoke_exit=1
      local failed_n
      failed_n="$(count_vitest_summary "$log.clean" failed)"
      local post_order_pass=0
      if grep -E '^[[:space:]]*✓[[:space:]]+.*checkout-post-order-3172\.test\.jsx' "$log.clean" >/dev/null 2>&1 \
        || grep -E '^[[:space:]]*✓[[:space:]]+scripts/page-smoke/checkout-post-order-3172\.test\.jsx' "$log.clean" >/dev/null 2>&1; then
        post_order_pass=1
      fi
      info "r2 smoke_exit=$rc failed=$failed_n post_order_pass=$post_order_pass"
      emit R2_SMOKE_EXIT "$smoke_exit"
      expect R2_SMOKE_EXIT "$smoke_exit" 0 || failed=1
      emit R2_TESTS_FAILED "$failed_n"
      expect R2_TESTS_FAILED "$failed_n" 0 || failed=1
      emit R2_POST_ORDER_FILE_PASS "$post_order_pass"
      expect R2_POST_ORDER_FILE_PASS "$post_order_pass" 1 || failed=1
      grep -E 'checkout-post-order-3172\.test\.jsx|Test Files|Tests |FAIL' "$log.clean" | tail -n 40 | sed 's/^/# smoke /' || true
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# smoke failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local eslint_json="$WORK/r3-eslint.json" eslint_log="$WORK/r3-eslint.log" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json "$TEST_FILE"
      ) > "$eslint_json" 2> "$eslint_log" || eslint_rc=$?
      local no_undef=-1
      if command -v node >/dev/null 2>&1; then
        no_undef="$(node -e '
          const fs = require("fs");
          let n = 0;
          try {
            const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
            if (!Array.isArray(data)) { console.log(-1); process.exit(0); }
            for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
          } catch (e) { console.log(-1); process.exit(0); }
          console.log(n);
        ' "$eslint_json" 2>/dev/null || echo -1)"
      fi
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      if [ "$no_undef" = "-1" ]; then eslint_exit=1; fi
      info "r3 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit R3_ESLINT_EXIT "$eslint_exit"
      emit R3_ESLINT_UNDEF "$no_undef"
      expect R3_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect R3_ESLINT_UNDEF "$no_undef" 0 || failed=1
      tail -n 10 "$eslint_log" | sed 's/^/# eslint /' || true
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint output tail:" >&2
        tail -n 30 "$eslint_log" >&2 || true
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
