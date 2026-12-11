#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3319.sh — evidence runner for #3319
#   PC 商户创建失败未核对实际结果（失败 ≠ 未创建，重试撞重名且无恢复路径）
#
# 用法：bash scripts/verify-3319.sh <r1|r2|r3> [r1 ...]
#   r1  docs/evidence/3319/R1-create-outcome.txt
#       结果核对纯函数（`node --test`，Node 22）：
#       UNIT_CASES / UNIT_NULL_SAFE / UNIT_CREATED_NOTICE / UNIT_UNKNOWN_NOTICE /
#       UNIT_CASE_INSENSITIVE / UNIT_TRIM_MATCH / UNIT_NOT_FOUND / UNIT_FALLBACK_TEXT /
#       UNIT_AMBIGUOUS_5XX
#   r2  docs/evidence/3319/R2-wiring.txt
#       页面接线（源码结构断言 = static，Decision Lock D6 豁免）+ 注入负例：
#       WIRING_RECONCILE_CALL / WIRING_REFRESH_ON_FOUND / WIRING_FOUND_PAGE_SYNC /
#       WIRING_NOTICE_TESTID / WIRING_RECOVERY_ACTION / WIRING_CONFLICT_RECONCILE /
#       WIRING_EDIT_PATH_UNCHANGED / WIRING_SUCCESS_PREDICATE / WIRING_OLD_FORM_RED
#       以及既有守卫回归（Rev 2 / D12）：
#       REGRESSION_2841_EXIT / REGRESSION_2700_EXIT / REGRESSION_2841_CONFLICT_KEPT /
#       REGRESSION_FLIP_NEGATIVE_RED
#   r3  docs/evidence/3319/R3-build-lint.txt
#       PC 构建 + 定向 ESLint：BUILD_EXIT / ESLINT_NO_UNDEF / ESLINT_FILES
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 每个模式自己写 `docs/evidence/3319/<artifact>`，调用方不需要重定向。
#   * 重命令（node --test / vite build / eslint）经
#     ~/.config/opencode/scripts/heavy-run.sh（host 锁只覆盖命令本身）。
#   * Node 22 缺失 → exit 2（基础设施错误）；测量缺失一律 emit `-`（fail-closed）。
# =============================================================================
set -uo pipefail

ISSUE=3319
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

MODES=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-3]) MODES+=("$1"); shift ;;
    -h|--help) sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "usage: $0 <r1|r2|r3> [r1 ...]" >&2; exit 2 ;;
  esac
done
[ "${#MODES[@]}" -gt 0 ] || { echo "usage: $0 <r1|r2|r3> [r1 ...]" >&2; exit 2; }

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() { # heavy <cmd...> — 单条重命令持 host 锁（不包住整批）
  if [ "${VERIFY_3319_NO_LOCK:-0}" = "1" ] || [ ! -x "$HEAVY_RUN" ]; then
    "$@"
  else
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  fi
}

# Node 22（AGENTS.md 口径）；缺失 → 基础设施错误。
pick_node() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME/.nvm/versions/node/v22.23.5/bin/node" \
                   "$HOME/.nvm/versions/node/v22.23.4/bin/node" \
                   "$HOME/.nvm/versions/node/v22.22.3/bin/node" "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

NODE="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
export PATH="$(dirname "$NODE"):$PATH"

WORK="$(mktemp -d "$REPO_ROOT/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# tok <file> <TOKEN> — 从 `NAME=<int>` 行取最后一次取值；缺失一律 `-`
tok() {
  local value
  value="$(grep -hoE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--}"
}

# expect <TOKEN> <value> <expected>
expect() {
  local actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$1" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$expected" "$actual" "$expected"
  return 1
}

# ---------------------------------------------------------------------------
# r1：结果核对纯函数（node --test）
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

  local token_file="$WORK/r1-tokens.txt" log="$WORK/r1.log"
  : > "$token_file"

  ( cd frontend-pc && VERIFY_TOKEN_FILE="$token_file" heavy "$NODE" --test tests/createOutcome-3319.test.mjs ) \
    > "$log" 2>&1
  local rc=$?
  printf '# --- node --test frontend-pc/tests/createOutcome-3319.test.mjs (exit=%s) ---\n' "$rc"
  cat "$log"

  # UNIT_CASES = 顶层用例数（TAP `ok N - ...` 行数）；缺失一律 `-`
  local cases failed=0
  cases="$(grep -cE '^ok [0-9]+ - ' "$log" 2>/dev/null || true)"
  [ -n "$cases" ] || cases="-"
  emit UNIT_CASES "$cases"

  local token
  for token in UNIT_NULL_SAFE UNIT_CREATED_NOTICE UNIT_UNKNOWN_NOTICE UNIT_CASE_INSENSITIVE \
               UNIT_TRIM_MATCH UNIT_NOT_FOUND UNIT_FALLBACK_TEXT UNIT_AMBIGUOUS_5XX; do
    emit "$token" "$(tok "$token_file" "$token")"
    expect "$token" "$(tok "$token_file" "$token")" 1 || failed=1
  done
  expect UNIT_CASES "$cases" 9 || failed=1

  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# r2：页面接线（static，D6 豁免）+ 既有守卫回归（Rev 2 / D12）
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

  local token_file="$WORK/r2-tokens.txt" log="$WORK/r2.log"
  local reg2841_log="$WORK/r2-2841.log" reg2700_log="$WORK/r2-2700.log"
  : > "$token_file"

  ( cd frontend-pc && VERIFY_TOKEN_FILE="$token_file" heavy "$NODE" --test tests/createOutcomeWiring-3319.test.mjs ) \
    > "$log" 2>&1
  local rc=$?
  printf '# --- node --test frontend-pc/tests/createOutcomeWiring-3319.test.mjs (exit=%s) ---\n' "$rc"
  cat "$log"

  # 既有守卫回归 1：同页 #2841 创建成功/冲突落点守卫（Rev 2 已按 A1/A2 翻转）。
  ( cd frontend-pc && heavy "$NODE" --test tests/merchantCreateSuccess-2841.test.mjs ) \
    > "$reg2841_log" 2>&1
  local rc2841=$?
  printf '# --- node --test frontend-pc/tests/merchantCreateSuccess-2841.test.mjs (exit=%s) ---\n' "$rc2841"
  cat "$reg2841_log"

  # 既有守卫回归 2：同页 #2700 catch 唯一出口守卫（只执行，不改内容）。
  ( cd frontend-pc && heavy "$NODE" --test tests/catchGuardWiring-2700.test.mjs ) \
    > "$reg2700_log" 2>&1
  local rc2700=$?
  printf '# --- node --test frontend-pc/tests/catchGuardWiring-2700.test.mjs (exit=%s) ---\n' "$rc2700"
  cat "$reg2700_log"

  local token failed=0
  for token in WIRING_RECONCILE_CALL WIRING_REFRESH_ON_FOUND WIRING_FOUND_PAGE_SYNC \
               WIRING_NOTICE_TESTID WIRING_RECOVERY_ACTION WIRING_CONFLICT_RECONCILE \
               WIRING_EDIT_PATH_UNCHANGED WIRING_SUCCESS_PREDICATE WIRING_OLD_FORM_RED; do
    emit "$token" "$(tok "$token_file" "$token")"
    expect "$token" "$(tok "$token_file" "$token")" 1 || failed=1
  done

  # 回归 token：两个既有守卫必须 exit 0；翻转后的冲突落点判据必须仍绿；
  # 翻转不能削弱可证伪性——旧形态与「委托但无表单内提示」两条负例都必须判红。
  local conflict_kept naive_red delegate_red flip_red
  conflict_kept="$(tok "$reg2841_log" WIRING_CONFLICT_KEPT)"
  naive_red="$(tok "$reg2841_log" WIRING_NAIVE_OLD_FORM_RED)"
  delegate_red="$(tok "$reg2841_log" WIRING_DELEGATE_NO_FORM_CONFLICT_RED)"
  if [ "$naive_red" = "1" ] && [ "$delegate_red" = "1" ]; then flip_red=1; else flip_red=0; fi

  emit REGRESSION_2841_EXIT "$rc2841"
  emit REGRESSION_2700_EXIT "$rc2700"
  emit REGRESSION_2841_CONFLICT_KEPT "$conflict_kept"
  emit REGRESSION_FLIP_NEGATIVE_RED "$flip_red"

  expect REGRESSION_2841_EXIT "$rc2841" 0 || failed=1
  expect REGRESSION_2700_EXIT "$rc2700" 0 || failed=1
  expect REGRESSION_2841_CONFLICT_KEPT "$conflict_kept" 1 || failed=1
  expect REGRESSION_FLIP_NEGATIVE_RED "$flip_red" 1 || failed=1

  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# r3：PC 构建 + 定向 ESLint
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

  local build_log="$WORK/build.log" eslint_json="$WORK/eslint.json"
  local lint_files=("src/utils/createOutcome.js" "src/pages/MerchantManagement.jsx")
  local build_rc eslint_rc failed=0

  ( cd frontend-pc && heavy "$NODE" node_modules/vite/bin/vite.js build ) > "$build_log" 2>&1
  build_rc=$?
  printf '# --- cd frontend-pc && npm run build (exit=%s) ---\n' "$build_rc"
  tail -n 15 "$build_log"
  emit BUILD_EXIT "$build_rc"

  ( cd frontend-pc && heavy "$NODE" node_modules/eslint/bin/eslint.js "${lint_files[@]}" --format json ) \
    > "$eslint_json" 2> "$WORK/eslint.err"
  eslint_rc=$?
  printf '# eslint exit=%s files=%s\n' "$eslint_rc" "$(printf '%s ' "${lint_files[@]}")"
  tail -n 20 "$WORK/eslint.err"

  local undef files
  read -r undef files < <(python3 - "$eslint_json" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('- -')
    raise SystemExit(0)

no_undef = sum(1 for entry in data for message in entry.get('messages', [])
               if message.get('ruleId') == 'no-undef')
print(no_undef, len(data))
PY
)
  emit ESLINT_NO_UNDEF "$undef"
  emit ESLINT_FILES "$files"

  expect BUILD_EXIT "$build_rc" 0 || failed=1
  expect ESLINT_NO_UNDEF "$undef" 0 || failed=1
  expect ESLINT_FILES "$files" 2 || failed=1

  [ "$eslint_rc" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# main：先落盘 artifact 本体（含 provenance），再按合同对账追加 RESULT 行。
# ---------------------------------------------------------------------------
artifact_for() {
  case "$1" in
    r1) printf 'docs/evidence/%s/R1-create-outcome.txt\n' "$ISSUE" ;;
    r2) printf 'docs/evidence/%s/R2-wiring.txt\n' "$ISSUE" ;;
    r3) printf 'docs/evidence/%s/R3-build-lint.txt\n' "$ISSUE" ;;
  esac
}

FAILED=0
for mode in "${MODES[@]}"; do
  OUT="$(artifact_for "$mode")"
  BODY="$WORK/body-$mode.txt"

  case "$mode" in
    r1) run_r1 > "$BODY" 2>&1 ;;
    r2) run_r2 > "$BODY" 2>&1 ;;
    r3) run_r3 > "$BODY" 2>&1 ;;
  esac
  BODY_RC=$?
  cat "$BODY" > "$OUT"

  if [ "$BODY_RC" != "0" ]; then
    echo "MODE_FAILED=$mode rc=$BODY_RC" >&2
    verify_lib_result fail >> "$OUT"
    FAILED=1
  else
    verify_lib_finish "$ISSUE" >> "$OUT" || FAILED=1
  fi
  echo "ARTIFACT:$OUT" >&2
done

exit "$FAILED"
