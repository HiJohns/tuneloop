#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3121.sh — evidence runner for #3121
#   [Bug] trunk 基线红：develop 的 scan-ascii-messages --check NEW=3
#         （#2849 引入 3 条 user_staff 文案未登记基线）
#
# 用法：bash scripts/verify-3121.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3121/R1-scan-check.txt
#       修后在工作树根跑类级闸 `bash scripts/scan-ascii-messages.sh --check`
#       → SCAN_EXIT / SCAN_NEW_KEYS / SCAN_NEW_ASCII / SCAN_NEW_EXPR
#         / SCAN_REMOVED_KEYS / SCAN_PARSE_ERR
#   r2  docs/evidence/3121/R2-baseline-diff.txt
#       相对 origin/develop 的字面量基线 diff（行数）+ 3 条键逐字命中
#       → BASELINE_ADDED_LINES / BASELINE_REMOVED_LINES
#         / BASELINE_KEY_DERIVE / BASELINE_KEY_RESOLVE_PLAIN
#         / BASELINE_KEY_RESOLVE_WITHERR
#   r3  docs/evidence/3121/R3-scope.txt
#       产品面变更范围（backend/frontend-pc/frontend-mobile/docs/{ops,spec,cases}）
#       与业务 handler / 扫描器零改动
#       → PRODUCT_FILES_CHANGED / BACKEND_FILES_CHANGED
#         / USER_STAFF_CHANGED_FILES / SCANNER_TOOL_CHANGED_FILES
#   r4  docs/evidence/3121/R4-idempotent.txt
#       `tmp/` 内重生成基线（ASCII_*_BASELINE 覆盖）与已提交基线对照 +
#       表达式基线保持在 origin/develop 版本 + 「重生成确实有 churn」负例对照
#       → UPDATE_RERUN_DIFF_LINES / EXPR_BASELINE_DIFF_FILES
#         / EXPR_RERUN_CHURN_POSITIVE
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance）、末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式自己写 `docs/evidence/3121/...txt`，调用方不需要重定向。
#   * `verify_lib_finish` 会按合同对账**全部** 4 行，因此首次运行（后续产物尚未落盘）
#     前几个模式会 `RESULT: FAIL`，属预期：r1→r2→r3→r4 落盘一遍后再跑一遍，
#     以第二遍的结果为准（见计划「执行顺序（关键）」）。
#   * 负例（可执行）：在 `backend/handlers/*.go` 新增一条未登记基线的纯 ASCII message
#     → r1 的 SCAN_NEW_ASCII/SCAN_EXIT 非 0；把基线既有行改写计数 → r2 的
#     BASELINE_REMOVED_LINES 非 0；改 `backend/handlers/user_staff.go` 或扫描器
#     → r3 对应 token 非 0；只跑生成器不回退表达式基线 → r4 的
#     EXPR_BASELINE_DIFF_FILES 非 0。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="80012ed05c8b029265e1725195c4ea125b331821"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,42p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3121
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

BASE_REF="${BASE_REF:-origin/develop}"
BASELINE="docs/ops/ascii-message-baseline.txt"
EXPR_BASELINE="docs/ops/ascii-message-expr-baseline.txt"
SCANNER="scripts/scan-ascii-messages.sh"
USER_STAFF="backend/handlers/user_staff.go"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-scan-check.txt" ;;
  r2) OUT="$OUT_DIR/R2-baseline-diff.txt" ;;
  r3) OUT="$OUT_DIR/R3-scope.txt" ;;
  r4) OUT="$OUT_DIR/R4-idempotent.txt" ;;
esac

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# tok <NAME> <file> — value of a `NAME=<int>` line; `-` when absent (never 0,
# so a missing measurement can not masquerade as a green zero).
tok() {
  local name="$1" file="$2" value
  value="$(grep -oE "^${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  if [ -z "$value" ]; then
    echo "MISSING_TOKEN:$name" >&2
    printf '%s\n' "-"
    return 0
  fi
  printf '%s\n' "$value"
}

# count_lines <file> — 0 when the file is empty or absent.
count_lines() {
  local n
  n="$(grep -c . "$1" 2>/dev/null || true)"
  printf '%s\n' "${n:-0}"
}

# ---------------------------------------------------------------------------
# r1: 类级闸在修后基线上转绿（exit 0 且 NEW/NEW_ASCII/NEW_EXPR/PARSE_ERROR 全 0）
# ---------------------------------------------------------------------------
run_r1() {
  local rc=0
  bash "$SCANNER" --check > "$WORK/scan.txt" 2>&1 || rc=$?
  printf '# --- bash %s --check (exit=%s) ---\n' "$SCANNER" "$rc"
  cat "$WORK/scan.txt"
  emit SCAN_EXIT "$rc"
  emit SCAN_NEW_KEYS "$(tok NEW "$WORK/scan.txt")"
  emit SCAN_NEW_ASCII "$(tok NEW_ASCII "$WORK/scan.txt")"
  emit SCAN_NEW_EXPR "$(tok NEW_EXPR "$WORK/scan.txt")"
  emit SCAN_REMOVED_KEYS "$(tok REMOVED "$WORK/scan.txt")"
  emit SCAN_PARSE_ERR "$(tok PARSE_ERROR "$WORK/scan.txt")"
  return 0
}

# ---------------------------------------------------------------------------
# r2: 基线 diff 恰好 +3/−0，且三条键逐字命中（制表符与键尾空格都是词条本身）
# ---------------------------------------------------------------------------
run_r2() {
  local numstat added removed
  numstat="$(git diff --numstat "$BASE_REF" -- "$BASELINE")"
  printf '# --- git diff --numstat %s -- %s ---\n' "$BASE_REF" "$BASELINE"
  printf '%s\n' "${numstat:-<empty>}"
  added="$(printf '%s\n' "$numstat" | awk -F'\t' '{s+=$1} END{print s+0}')"
  removed="$(printf '%s\n' "$numstat" | awk -F'\t' '{s+=$2} END{print s+0}')"
  printf 'RAW_ADDED_LINES=%s\nRAW_REMOVED_LINES=%s\n' "$added" "$removed"

  git diff "$BASE_REF" -- "$BASELINE" > "$WORK/baseline.diff"
  grep '^+[^+]' "$WORK/baseline.diff" | sed 's/^+//' > "$WORK/added.txt" || true
  printf '# --- added rows (git diff %s -- %s) ---\n' "$BASE_REF" "$BASELINE"
  cat -A "$WORK/added.txt" 2>/dev/null || true

  # key_hits <message> — 1 表示恰好命中一次（0 或 >1 都是红）
  key_hits() {
    local pat hits
    pat="$(printf '%s\t%s\t1' "$USER_STAFF" "$1")"
    hits="$(grep -cF -e "$pat" "$WORK/added.txt" 2>/dev/null || true)"
    printf '%s\n' "${hits:-0}"
  }

  emit BASELINE_ADDED_LINES "$added"
  emit BASELINE_REMOVED_LINES "$removed"
  emit BASELINE_KEY_DERIVE "$(key_hits 'failed to derive target organization: ')"
  emit BASELINE_KEY_RESOLVE_PLAIN "$(key_hits 'failed to resolve target organization domain')"
  emit BASELINE_KEY_RESOLVE_WITHERR "$(key_hits 'failed to resolve target organization domain: ')"
  return 0
}

# ---------------------------------------------------------------------------
# r3: 产品面只有 1 个文件（字面量基线）；业务 handler 与扫描器零改动
# ---------------------------------------------------------------------------
run_r3() {
  git diff --name-only "$BASE_REF" > "$WORK/tracked.txt"
  git ls-files --others --exclude-standard > "$WORK/untracked.txt"
  sort -u "$WORK/tracked.txt" "$WORK/untracked.txt" > "$WORK/all.txt"

  grep -E '^(backend/|frontend-pc/|frontend-mobile/|docs/ops/|docs/spec/|docs/cases/)' \
    "$WORK/all.txt" > "$WORK/product.txt" || true
  grep -E '^backend/' "$WORK/all.txt" > "$WORK/backend.txt" || true
  grep -xF -- "$USER_STAFF" "$WORK/all.txt" > "$WORK/user_staff.txt" || true
  grep -xF -- "$SCANNER" "$WORK/all.txt" > "$WORK/scanner.txt" || true

  printf '# --- changed paths vs %s (tracked + untracked, tmp/ 由 .gitignore 排除) ---\n' "$BASE_REF"
  cat "$WORK/all.txt"
  printf '# --- 产品面变更（backend/ frontend-pc/ frontend-mobile/ docs/{ops,spec,cases}）---\n'
  cat "$WORK/product.txt"
  printf '# --- backend/ 变更 ---\n'
  cat "$WORK/backend.txt"
  printf '# --- 禁止触达文件命中（%s / %s）---\n' "$USER_STAFF" "$SCANNER"
  cat "$WORK/user_staff.txt" "$WORK/scanner.txt"

  emit PRODUCT_FILES_CHANGED "$(count_lines "$WORK/product.txt")"
  emit BACKEND_FILES_CHANGED "$(count_lines "$WORK/backend.txt")"
  emit USER_STAFF_CHANGED_FILES "$(count_lines "$WORK/user_staff.txt")"
  emit SCANNER_TOOL_CHANGED_FILES "$(count_lines "$WORK/scanner.txt")"
  return 0
}

# ---------------------------------------------------------------------------
# r4: 基线重生成幂等；表达式基线仍是 origin/develop 版本；churn 负例对照成立
# ---------------------------------------------------------------------------
run_r4() {
  local regen="$WORK/regen" rerun_rc=0 expr_diff_files
  mkdir -p "$regen"
  ASCII_BASELINE="$regen/ascii-message-baseline.txt" \
  ASCII_EXPR_BASELINE="$regen/ascii-message-expr-baseline.txt" \
    bash "$SCANNER" --update-baseline > "$WORK/regen.log" 2>&1 || rerun_rc=$?
  printf '# --- bash %s --update-baseline (ASCII_*_BASELINE -> tmp/, exit=%s) ---\n' "$SCANNER" "$rerun_rc"
  cat "$WORK/regen.log"

  if [ ! -s "$regen/ascii-message-baseline.txt" ]; then
    echo "MISSING_ARTIFACT: regenerated literal baseline" >&2
    emit UPDATE_RERUN_DIFF_LINES "-"
  else
    diff -u "$BASELINE" "$regen/ascii-message-baseline.txt" > "$WORK/literal.diff" 2>&1 || true
    printf '# --- diff -u %s <regenerated>（空 = 幂等）---\n' "$BASELINE"
    cat "$WORK/literal.diff"
    emit UPDATE_RERUN_DIFF_LINES "$(count_lines "$WORK/literal.diff")"
  fi

  expr_diff_files="$(count_lines <(git diff --name-only "$BASE_REF" -- "$EXPR_BASELINE"))"
  printf '# --- git diff --name-only %s -- %s ---\n' "$BASE_REF" "$EXPR_BASELINE"
  git diff --name-only "$BASE_REF" -- "$EXPR_BASELINE" || true
  emit EXPR_BASELINE_DIFF_FILES "$expr_diff_files"

  if [ ! -s "$regen/ascii-message-expr-baseline.txt" ]; then
    echo "MISSING_ARTIFACT: regenerated expression baseline" >&2
    emit EXPR_RERUN_CHURN_POSITIVE 0
    return 0
  fi
  # 负例对照：重生成确实与已提交（origin/develop）表达式基线有差异，说明
  # 「回退表达式基线」不是空操作，而是真实拦下了工具带入的无关 churn。
  diff -u "$EXPR_BASELINE" "$regen/ascii-message-expr-baseline.txt" > "$WORK/expr.diff" 2>&1 || true
  printf '# --- diff -u %s <regenerated>（负例对照：应非空）---\n' "$EXPR_BASELINE"
  cat "$WORK/expr.diff"
  if [ -s "$WORK/expr.diff" ]; then
    emit EXPR_RERUN_CHURN_POSITIVE 1
  else
    emit EXPR_RERUN_CHURN_POSITIVE 0
  fi
  return 0
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
run_mode() {
  local rc=0
  if ! verify_lib_provenance "$ISSUE"; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
    verify_lib_result fail
    return 2
  fi
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
  case "$MODE" in
    r1) run_r1 || rc=$? ;;
    r2) run_r2 || rc=$? ;;
    r3) run_r3 || rc=$? ;;
    r4) run_r4 || rc=$? ;;
  esac
  if [ "$rc" -ne 0 ]; then
    echo "MODE_FAILED=$MODE rc=$rc" >&2
    verify_lib_result fail
    return 1
  fi
  verify_lib_finish "$ISSUE"
}

run_mode 2>&1 | tee "$OUT"
exit "${PIPESTATUS[0]}"
