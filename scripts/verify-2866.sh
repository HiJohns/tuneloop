#!/usr/bin/env bash
# verify-2866.sh — Evidence Contract 执行器（#2866 类级闸补盲：`"message": <expr>.Error()`）
#
# 用法：bash scripts/verify-2866.sh [--issue N] <r1|r2|r3|r4|r5> [<row> ...]
#
#   --issue N  证据归属 Issue（默认 2866）。决定 EDIR / provenance commit。
#   多行       依次执行，逐行打印 `<row>: PASS|FAIL`；任一行失败 → 整体 exit 1。
#
#   r1 → docs/evidence/<N>/R1-expr-gate.txt         （表达式形态注入即判红；未注入放行）
#   r2 → docs/evidence/<N>/R2-selftest.txt          （--self-test 四夹具）
#   r3 → docs/evidence/<N>/R3-baseline-consistency.txt（--report/--check 与冻结基线一致）
#   r4 → docs/evidence/<N>/R4-docs-and-syntax.txt   （api.md 口径 + bash -n）
#   r5 → docs/evidence/<N>/R5-literal-regression.txt（既有字面量路径不回归）
#
# 每份产物：provenance 首行 + token 行 + 末行 `RESULT: PASS|FAIL`。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="a1bf1e7d5721ebc2a3e54c67b3ebe6d76a5674da"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2866
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --issue) ISSUE="${2:-}"; shift 2 ;;
    --issue=*) ISSUE="${1#*=}"; shift ;;
    -h|--help) sed -n '2,18p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 [--issue N] <r1|r2|r3|r4|r5> [<row> ...]" >&2; exit 2 ;;
  esac
done
[[ "$ISSUE" =~ ^[0-9]+$ ]] || { echo "ERROR: --issue must be numeric" >&2; exit 2; }
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 [--issue N] <r1|r2|r3|r4|r5> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
resolve_pinned_commit() { # <pin> <issue> <default_issue>
  local pin="$1" issue="$2" default_issue="$3" json commit
  if [ "$issue" = "$default_issue" ]; then
    printf '%s\n' "$pin"
    return 0
  fi
  json="docs/evidence/$issue/evidence.json"
  commit="$(sed -n 's/^[[:space:]]*"commit":[[:space:]]*"\([0-9a-f]\{40\}\)".*/\1/p' "$json" 2>/dev/null | head -1)"
  if [ -z "$commit" ]; then
    echo "ERROR: issue $issue has no pinned commit in $json; set COMMIT=<40-hex>" >&2
    return 2
  fi
  printf '%s\n' "$commit"
}
if [ -z "${COMMIT:-}" ]; then
  COMMIT="$(resolve_pinned_commit "$FIX_COMMIT_PIN" "$ISSUE" "2866")" || exit 2
fi
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
git rev-parse --verify "${COMMIT}^{commit}" >/dev/null 2>&1 || { echo "ERROR: COMMIT not resolvable: $COMMIT" >&2; exit 2; }
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
SCANNER="scripts/scan-ascii-messages.sh"
API_DOC="docs/spec/api/api.md"

mkdir -p "$EDIR"
WORK="$(mktemp -d "$ROOT/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

dirty_flag() {
  local changed
  changed="$(git status --porcelain --untracked-files=no -- . ":(exclude)docs/evidence" ":(exclude)tmp" 2>/dev/null)"
  if [ -n "$changed" ]; then echo true; else echo false; fi
}

provenance() {
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)"
  printf '# tree=%s generated_at=%s\n' "$(git rev-parse HEAD)" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}

finish() { # artifact-name content-file ok(0/1)
  local art="$EDIR/$1" body="$2" ok="$3" tmp="$EDIR/$1.tmp.$$"
  {
    provenance
    cat "$body"
    if [ "$ok" = "0" ]; then echo 'RESULT: PASS'; else echo 'RESULT: FAIL'; fi
  } > "$tmp"
  mv "$tmp" "$art"
  echo "artifact=$art"
  [ "$ok" = "0" ]
}

token_of() { # file key
  sed -n "s/^$2=//p" "$1" | tail -1
}

expect_tokens() { # file ok-var-name pairs...
  local f=$1 okvar=$2; shift 2
  local missing="" tok
  for tok in "$@"; do
    grep -Fxq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >> "$f"
    eval "$okvar=1"
    return 1
  fi
  return 0
}

# 造一份临时扫描根（结构 = backend/handlers + backend/middleware，取自本单 fix 提交）
make_root() { # dir
  local dir=$1
  rm -rf "$dir"; mkdir -p "$dir"
  git archive "$COMMIT" backend/handlers backend/middleware 2>/dev/null | tar -x -C "$dir"
  [ -d "$dir/backend/handlers" ] || return 2
  return 0
}

row_r1() {
  local out="$WORK/r1.out" art_ok=0
  : > "$out"
  local A="$WORK/rootA" B="$WORK/rootB"
  make_root "$A" || { echo "ROOT_A_FAILED=1" >> "$out"; finish "R1-expr-gate.txt" "$out" 1; return 1; }
  make_root "$B" || { echo "ROOT_B_FAILED=1" >> "$out"; finish "R1-expr-gate.txt" "$out" 1; return 1; }

  # 注入一处 `"message": err.Error()`（同文件已有 1 处 → 计数增加，D3 的计数感知路径）
  printf '\nfunc _probe2866() { _ = gin.H{"code": 50000, "message": err.Error()} }\n' \
    >> "$B/backend/handlers/credit_gate.go"
  echo "INJECTED_FILE=backend/handlers/credit_gate.go" >> "$out"

  ASCII_SCAN_ROOT="$A" bash "$SCANNER" --check > "$WORK/r1.clean" 2>&1
  local clean_rc=$?
  ASCII_SCAN_ROOT="$B" bash "$SCANNER" --check > "$WORK/r1.injected" 2>&1
  local injected_rc=$?

  echo "CLEAN_EXIT=$clean_rc" >> "$out"
  echo "INJECTED_EXIT=$injected_rc" >> "$out"
  echo "CLEAN_NEW_EXPR=$(token_of "$WORK/r1.clean" NEW_EXPR)" >> "$out"
  echo "INJECTED_NEW_EXPR=$(token_of "$WORK/r1.injected" NEW_EXPR)" >> "$out"
  echo "INJECTED_NEW_ASCII=$(token_of "$WORK/r1.injected" NEW_ASCII)" >> "$out"

  # 明细行必须逐字指向注入文件（不允许“别处新键”冒充）
  if grep -Fxq -- 'NEW_EXPR: backend/handlers/credit_gate.go|err.Error()' "$WORK/r1.injected"; then
    echo "INJECTED_DETAIL_OK=1" >> "$out"
  else
    echo "INJECTED_DETAIL_OK=0" >> "$out"
    echo "--- injected detail ---" >> "$out"
    grep -E '^NEW_EXPR: ' "$WORK/r1.injected" >> "$out" || true
  fi

  {
    echo '--- clean root (tail) ---'
    tail -12 "$WORK/r1.clean"
    echo '--- injected root (tail) ---'
    tail -14 "$WORK/r1.injected"
  } >> "$out"

  if [ "$clean_rc" = "0" ] && [ "$injected_rc" = "1" ] &&
     [ "$(token_of "$WORK/r1.injected" NEW_EXPR)" = "1" ] &&
     [ "$(token_of "$WORK/r1.injected" NEW_ASCII)" = "0" ] &&
     grep -Fxq -- 'NEW_EXPR: backend/handlers/credit_gate.go|err.Error()' "$WORK/r1.injected"; then
    art_ok=0
  else
    art_ok=1
  fi
  finish "R1-expr-gate.txt" "$out" "$art_ok"
}

row_r2() {
  local out="$WORK/r2.out"
  : > "$out"
  bash "$SCANNER" --self-test > "$WORK/r2.selftest" 2>&1
  local rc=$?
  cat "$WORK/r2.selftest" >> "$out"
  echo "SELFTEST_EXIT=$rc" >> "$out"
  local ok=0
  [ "$rc" = "0" ] || ok=1
  expect_tokens "$out" ok "SELF_TEST_DETECTED=1" "SELF_TEST_CLEAN=0" \
    "SELF_TEST_EXPR_DETECTED=1" "SELF_TEST_EXPR_CLEAN=0" || true
  finish "R2-selftest.txt" "$out" "$ok"
}

row_r3() {
  local out="$WORK/r3.out" ok=0
  : > "$out"
  bash "$SCANNER" --report > "$WORK/r3.report" 2>&1
  local report_rc=$?
  bash "$SCANNER" --check > "$WORK/r3.check" 2>&1
  local check_rc=$?
  cat "$WORK/r3.report" >> "$out"
  echo "CHECK_EXIT=$check_rc" >> "$out"
  echo "REPORT_EXIT=$report_rc" >> "$out"
  [ "$report_rc" = "0" ] || ok=1

  local base_check
  base_check="$(grep -v '^#' docs/ops/ascii-message-expr-baseline.txt | wc -l | tr -d ' ')"
  echo "BASELINE_FILE_ROWS=$base_check" >> "$out"
  [ "$base_check" = "25" ] || ok=1

  local total keys brows new_expr new_ascii
  total="$(token_of "$WORK/r3.report" EXPR_TOTAL)"
  keys="$(token_of "$WORK/r3.report" EXPR_KEYS)"
  brows="$(token_of "$WORK/r3.report" EXPR_BASELINE_ROWS)"
  new_expr="$(token_of "$WORK/r3.report" NEW_EXPR)"
  new_ascii="$(token_of "$WORK/r3.report" NEW_ASCII)"
  if [ "$total" != "49" ] || [ "$keys" != "25" ] || [ "$brows" != "25" ] ||
     [ "$new_expr" != "0" ] || [ "$new_ascii" != "0" ] || [ "$check_rc" != "0" ] || [ "$report_rc" != "0" ]; then
    ok=1
  fi
  finish "R3-baseline-consistency.txt" "$out" "$ok"
}

row_r4() {
  local out="$WORK/r4.out" ok=0
  : > "$out"
  local section
  section="$WORK/r4.api.section"
  # 只截取包含类级闸说明的那一段（api.md §1.3 段），避免整份文档当证据
  grep -F '类级闸' "$API_DOC" | head -3 > "$section" 2>/dev/null || true
  cat "$section" >> "$out"

  if grep -Fq -- '"message": <expr>.Error()' "$section" || \
     { grep -Fq -- '<expr>' "$section" && grep -Fq -- '.Error()' "$section"; }; then
    echo "DOC_EXPR_COVERED=1" >> "$out"
  else
    echo "DOC_EXPR_COVERED=0" >> "$out"; ok=1
  fi
  if grep -Fq -- 'docs/ops/ascii-message-expr-baseline.txt' "$section"; then
    echo "DOC_BASELINE_NAMED=1" >> "$out"
  else
    echo "DOC_BASELINE_NAMED=0" >> "$out"; ok=1
  fi
  if grep -Fq -- 'string(' "$section"; then
    echo "DOC_STRING_FORM_COVERED=1" >> "$out"
  else
    echo "DOC_STRING_FORM_COVERED=0" >> "$out"; ok=1
  fi

  bash -n "$SCANNER" > "$WORK/r4.bashn1" 2>&1
  local n1=$?
  bash -n "scripts/verify-$ISSUE.sh" > "$WORK/r4.bashn2" 2>&1
  local n2=$?
  if [ "$n1" = "0" ] && [ "$n2" = "0" ]; then
    echo "BASH_N_EXIT=0" >> "$out"
  else
    echo "BASH_N_EXIT=1" >> "$out"
    cat "$WORK/r4.bashn1" "$WORK/r4.bashn2" >> "$out"
    ok=1
  fi
  finish "R4-docs-and-syntax.txt" "$out" "$ok"
}

row_r5() {
  local out="$WORK/r5.out" ok=0
  : > "$out"
  local C="$WORK/rootC" D="$WORK/rootD"
  make_root "$C" || { echo "ROOT_C_FAILED=1" >> "$out"; finish "R5-literal-regression.txt" "$out" 1; return 1; }
  make_root "$D" || { echo "ROOT_D_FAILED=1" >> "$out"; finish "R5-literal-regression.txt" "$out" 1; return 1; }

  cat > "$D/backend/handlers/zz_probe_2866.go" <<'GO'
package handlers

var _ = gin.H{"code": 40000, "message": "legacy english copy"}
GO

  ASCII_SCAN_ROOT="$C" bash "$SCANNER" --check > "$WORK/r5.clean" 2>&1
  local clean_rc=$?
  ASCII_SCAN_ROOT="$D" bash "$SCANNER" --check > "$WORK/r5.injected" 2>&1
  local injected_rc=$?

  echo "LITERAL_CLEAN_EXIT=$clean_rc" >> "$out"
  echo "LITERAL_INJECTED_EXIT=$injected_rc" >> "$out"
  echo "LITERAL_NEW_ASCII=$(token_of "$WORK/r5.injected" NEW_ASCII)" >> "$out"
  echo "LITERAL_NEW_EXPR=$(token_of "$WORK/r5.injected" NEW_EXPR)" >> "$out"
  {
    echo '--- clean literal root (tail) ---'
    tail -10 "$WORK/r5.clean"
    echo '--- injected literal root (tail) ---'
    tail -12 "$WORK/r5.injected"
  } >> "$out"

  if [ "$clean_rc" = "0" ] && [ "$injected_rc" = "1" ] &&
     [ "$(token_of "$WORK/r5.injected" NEW_ASCII)" = "1" ]; then
    ok=0
  else
    ok=1
  fi
  finish "R5-literal-regression.txt" "$out" "$ok"
}

overall=0
for ROW in "${ROWS[@]}"; do
  case "$ROW" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
  esac
  rc=$?
  if [ "$rc" = "0" ]; then
    echo "$ROW: PASS"
  else
    echo "$ROW: FAIL"
    overall=1
  fi
done
exit "$overall"
