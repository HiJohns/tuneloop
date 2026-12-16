#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3059.sh — evidence runner for #3059
#   `backend/handlers/public.go` 两处排序注释回到 #3056 D1/D2 口径（注释-only）
#
# 用法：bash scripts/verify-3059.sh all
#   产物：docs/evidence/3059/R1-verification.txt
#   静态段（注释口径）：TOFIX_REFS / STABLEKEY_REFS / CURLY_QUOTE_REFS /
#     HALFUP_AUTHORITY / TUPLE_AUTHORITY / COMMENT_LINES_CHANGED /
#     BASE_TOFIX_REFS / BASE_STABLEKEY_REFS / BASE_CURLY_QUOTE_REFS /
#     BASE_AUTHORITY_HITS
#   注：CURLY_QUOTE_REFS 守卫 gofmt 归一化残留（doc comment 内的 ASCII 空串
#     字面会被 gofmt >=1.19 改写成 U+201D，正是本单要消灭的缺陷形态，D9）。
#   结构段（零行为变化）：NONCOMMENT_IDENTICAL
#   编译段：BUILD_EXIT / HANDLERS_COMPILE_EXIT / GOFMT_CLEAN
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 与计划 `## Evidence Contract` 自动对账）。
#   * token 的唯一源是计划 `## Evidence Contract`；本脚本只计算取值。
#   * 基线 `BASE="${BASE_REF:-$(git merge-base origin/develop HEAD)}"`（D7），
#     不硬编码 origin/develop 本身，避免分支推进后基线漂移。
#   * 重命令（go build / go test）经 `scripts/heavy-run.sh` 单条取锁（host scope）。
#   * 不跑全量 `go test ./...`（D6/P20）：只跑 handlers 包编译冒烟 `-run '^$'`。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="dc4a0bb991424b55b26567904e4dcee33e7d6a7d"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  all) ;;
  *)
    sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3059
TARGET="backend/handlers/public.go"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

emit() { # emit NAME VALUE
  local name="$1" value="$2"
  case "$value" in
    ''|*[!0-9-]*) echo "ERROR: ${name} not an integer: '${value}'" >&2; exit 2 ;;
  esac
  verify_lib_emit "${name}=${value}" || exit 2
}

[ -f "$TARGET" ] || { echo "ERROR: missing $TARGET" >&2; exit 2; }

BASE="${BASE_REF:-$(git merge-base origin/develop HEAD 2>/dev/null)}"
if [ -z "$BASE" ] || ! git rev-parse --verify "${BASE}^{commit}" >/dev/null 2>&1; then
  echo "ERROR: cannot resolve BASE (set BASE_REF)" >&2
  exit 2
fi

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# Attribute the artifact to the fix commit (not the later evidence commit).
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
  export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi

# The contract requires the provenance line to be the FIRST line of the artifact.
if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance unavailable (FIX_REF=${FIX_REF:-HEAD})" >&2
  exit 2
fi

echo "\$ BASE=$BASE (BASE_REF=${BASE_REF:-<merge-base origin/develop HEAD>})"

# ---- baseline blob (read-only; the negative side of every static token) ------
if ! git show "$BASE:$TARGET" > "$WORK/base.go" 2>/dev/null; then
  echo "ERROR: cannot read $TARGET at BASE=$BASE" >&2
  exit 2
fi
cp "$TARGET" "$WORK/head.go"

count_refs() { # count_refs <file> <ERE>
  local n
  n="$(grep -cE "$2" "$1" 2>/dev/null || true)"
  case "$n" in
    ''|*[!0-9]*) n=0 ;;
  esac
  printf '%s\n' "$n"
}

# count_curly_quotes <file> — 含弯引号 U+201C/U+201D 的行数（D9 守卫）。
count_curly_quotes() {
  local n
  n="$(grep -cP '[\x{201C}\x{201D}]' "$1" 2>/dev/null || true)"
  case "$n" in
    ''|*[!0-9]*) n=0 ;;
  esac
  printf '%s\n' "$n"
}

# HALFUP_AUTHORITY: 单行同时引用 roundYuanHalfUpTwo 与 PG ROUND(numeric, 2)。
halfup_authority() { # <file>
  local n
  n="$(grep -E 'roundYuanHalfUpTwo' "$1" 2>/dev/null | grep -cE 'ROUND\(numeric, 2\)' || true)"
  case "$n" in
    ''|*[!0-9]*) n=0 ;;
  esac
  [ "$n" -ge 1 ] && printf '1\n' || printf '0\n'
}

# TUPLE_AUTHORITY: 单行同时引用 (sn, id) 元组与前端 stableTuple。
tuple_authority() { # <file>
  local n
  n="$(grep -F '(sn, id)' "$1" 2>/dev/null | grep -cE 'stableTuple' || true)"
  case "$n" in
    ''|*[!0-9]*) n=0 ;;
  esac
  [ "$n" -ge 1 ] && printf '1\n' || printf '0\n'
}

TOFIX_REFS="$(count_refs "$WORK/head.go" 'toFixed')"
STABLEKEY_REFS="$(count_refs "$WORK/head.go" 'stableKey')"
CURLY_QUOTE_REFS="$(count_curly_quotes "$WORK/head.go")"
HALFUP_AUTHORITY="$(halfup_authority "$WORK/head.go")"
TUPLE_AUTHORITY="$(tuple_authority "$WORK/head.go")"

BASE_TOFIX_REFS="$(count_refs "$WORK/base.go" 'toFixed')"
BASE_STABLEKEY_REFS="$(count_refs "$WORK/base.go" 'stableKey')"
BASE_CURLY_QUOTE_REFS="$(count_curly_quotes "$WORK/base.go")"
BASE_AUTHORITY_HITS=$(( $(halfup_authority "$WORK/base.go") + $(tuple_authority "$WORK/base.go") ))

# COMMENT_LINES_CHANGED: 只统计新增的注释行，越界扩张相邻注释块即判红。
COMMENT_LINES_CHANGED="$(git diff -U0 "$BASE" -- "$TARGET" 2>/dev/null | grep -cE '^\+[[:space:]]*//' || true)"
case "$COMMENT_LINES_CHANGED" in
  ''|*[!0-9]*) COMMENT_LINES_CHANGED=0 ;;
esac

echo "\$ grep -cE 'toFixed' $TARGET -> $TOFIX_REFS"
echo "\$ grep -cE 'stableKey' $TARGET -> $STABLEKEY_REFS"
echo "\$ grep -cP '[\\x{201C}\\x{201D}]' $TARGET -> $CURLY_QUOTE_REFS"
echo "\$ git diff -U0 $BASE -- $TARGET | grep -cE '^\\+[[:space:]]*//' -> $COMMENT_LINES_CHANGED"

emit TOFIX_REFS "$TOFIX_REFS"
emit STABLEKEY_REFS "$STABLEKEY_REFS"
emit CURLY_QUOTE_REFS "$CURLY_QUOTE_REFS"
emit HALFUP_AUTHORITY "$HALFUP_AUTHORITY"
emit TUPLE_AUTHORITY "$TUPLE_AUTHORITY"
emit COMMENT_LINES_CHANGED "$COMMENT_LINES_CHANGED"
emit BASE_TOFIX_REFS "$BASE_TOFIX_REFS"
emit BASE_STABLEKEY_REFS "$BASE_STABLEKEY_REFS"
emit BASE_CURLY_QUOTE_REFS "$BASE_CURLY_QUOTE_REFS"
emit BASE_AUTHORITY_HITS "$BASE_AUTHORITY_HITS"

# ---- structural: non-comment lines must be byte-identical --------------------
noncomment_sha() { # <file>
  grep -vE '^[[:space:]]*//' "$1" | sha256sum | awk '{print $1}'
}
BASE_NONCOMMENT_SHA="$(noncomment_sha "$WORK/base.go")"
HEAD_NONCOMMENT_SHA="$(noncomment_sha "$WORK/head.go")"
if [ "$BASE_NONCOMMENT_SHA" = "$HEAD_NONCOMMENT_SHA" ]; then
  NONCOMMENT_IDENTICAL=1
else
  NONCOMMENT_IDENTICAL=0
fi
echo "\$ non-comment sha256 base=$BASE_NONCOMMENT_SHA head=$HEAD_NONCOMMENT_SHA -> NONCOMMENT_IDENTICAL=$NONCOMMENT_IDENTICAL"
emit NONCOMMENT_IDENTICAL "$NONCOMMENT_IDENTICAL"

# ---- compile segment (zero behaviour change must still build) ---------------
echo "\$ cd backend && go build ./..."
( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
BUILD_EXIT=$?
tail -20 "$WORK/build.log" 2>/dev/null || true
emit BUILD_EXIT "$BUILD_EXIT"

echo "\$ cd backend && go test ./handlers -run '^\$' -count=1"
( cd "$REPO/backend" && heavy go test ./handlers -run '^$' -count=1 ) > "$WORK/handlers.log" 2>&1
HANDLERS_COMPILE_EXIT=$?
tail -10 "$WORK/handlers.log" 2>/dev/null || true
emit HANDLERS_COMPILE_EXIT "$HANDLERS_COMPILE_EXIT"

echo "\$ gofmt -l $TARGET"
GOFMT_OUT="$(gofmt -l "$TARGET" 2>/dev/null || true)"
if [ -z "$GOFMT_OUT" ]; then
  GOFMT_CLEAN=1
else
  echo "GOFMT_DIRTY:$GOFMT_OUT"
  GOFMT_CLEAN=0
fi
emit GOFMT_CLEAN "$GOFMT_CLEAN"

verify_lib_finish "$ISSUE"
exit $?
