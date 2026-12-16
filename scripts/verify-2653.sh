#!/usr/bin/env bash
# verify-2653.sh — Evidence Contract 执行器（#2653，薄封装 / D7）。
#
# 用法：bash scripts/verify-2653.sh <r1|r2>
#
#   r1  docs/evidence/2653/R1-clean-gate.txt   清洁树门禁等值（既有 21 项 + #2657 新增 5 项）
#   r2  docs/evidence/2653/R2-inject-forms.txt 七形态注入负例（既有 4 + 新增 3）+ 归因
#
# ISSUE_OVERRIDE（#2657 D5）：follow-up Issue 复用同一执行器时只改 provenance/产物目录，
# 判定逻辑与断言仍是这里唯一一份；未设置时行为与 #2653 完全一致（默认 2653）。
#   ISSUE_OVERRIDE=2657 bash scripts/verify-2653.sh r1   → docs/evidence/2657/R1-clean-gate.txt
#
# 设计约束（计划 D7）：扫描/判定逻辑的唯一来源是 scripts/verify-2647.sh 的
# scan_sites / gate_run / run_form_injections。本脚本只做三件事：
#   1) ISSUE_OVERRIDE=2653 的 provenance（build/commit/dirty/tree）；
#   2) 模式分派（r1 -> _gate，r2 -> _inject）；
#   3) 按 Accepted Plan 的 Evidence Contract 逐 token 断言。
# 禁止在此复制任何形态识别或门禁判定逻辑（否则判定会分叉）。
#
# 每个 artifact 首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix 完整哈希> # dirty=<bool>
# 次行为 # tree=<HEAD>，随后是可 grep 的 TOKEN=VALUE 断言行。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="a7f8e84ad5561217c77ae14a4a65772d7deac525"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE="${ISSUE_OVERRIDE:-2653}"
EDIR="docs/evidence/$ISSUE"
WORK="$ROOT/tmp/evidence-$ISSUE"
BASE="$ROOT/scripts/verify-2647.sh"
mkdir -p "$EDIR" "$WORK"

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
  COMMIT="$(resolve_pinned_commit "$FIX_COMMIT_PIN" "$ISSUE" "2653")" || exit 2
fi
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
git rev-parse --verify "${COMMIT}^{commit}" >/dev/null 2>&1 || { echo "ERROR: COMMIT not resolvable: $COMMIT" >&2; exit 2; }
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
HEAD_SHA="$(git rev-parse HEAD)"

dirty_flag() {
  local d
  d="$(git status --porcelain -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  printf '# build=%s # commit=%s # dirty=%s\n# tree=%s\n' \
    "$BUILD" "$COMMIT" "$(dirty_flag)" "$HEAD_SHA" > "$artifact"
}

# assert_tokens <src> <fails-file> <TOKEN=expected>...
# 逐条断言 src 中的 TOKEN=VALUE；失败写入 fails-file（不直接写 src，避免读污染）。
assert_tokens() {
  local src="$1" fails="$2"
  shift 2
  local rc=0 want key got
  for want in "$@"; do
    key="${want%%=*}"
    got="$(sed -n "s/^$key=//p" "$src" 2>/dev/null | tail -1)"
    if [ "$got" != "${want#*=}" ]; then
      printf 'ASSERT_FAIL: %s=%s expected=%s\n' "$key" "${got:-missing}" "${want#*=}" >> "$fails"
      rc=1
    fi
  done
  return "$rc"
}

ROW="${1:-}"
case "$ROW" in
  r1|r2) ;;
  *)
    echo "usage: $0 <r1|r2>" >&2
    exit 2
    ;;
esac

rc=0
fails="$WORK/$ROW-assert-fails.txt"
tokens="$WORK/$ROW-tokens.txt"
: > "$fails"

if [ "$ROW" = "r1" ]; then
  artifact="$EDIR/R1-clean-gate.txt"
  header "$artifact"
  ISSUE_OVERRIDE="$ISSUE" bash "$BASE" _gate "$ROOT" backend/handlers "$artifact" \
    > "$tokens" 2>&1 || rc=$?
  if grep -q 'ASSERT_FAIL' "$tokens"; then rc=1; fi
  assert_tokens "$tokens" "$fails" \
    WRITE_SITES_ENUM=9 \
    WRITE_SITES_UNREGISTERED=0 \
    WRITE_SITES_STALE=0 \
    WRITE_INLINE_LITERAL=0 \
    ROLE_SITES_ENUM=9 \
    ROLE_SITES_UNREGISTERED=0 \
    ROLE_SITES_STALE=0 \
    ROLE_SITE_SAME_SOURCE=8 \
    ROLE_ASSIGN_WITHOUT_MIRROR=0 \
    DELTA_ONLY_REGISTERED=1 \
    UNRESOLVED_DERIVED=0 \
    ALLOWLIST_ENTRIES=3 \
    ALLOWLIST_UNLINKED=0 \
    INIT_IAM_ROLE_ENTRIES=11 \
    INIT_IAM_ROLE_UNLINKED=0 \
    LITERAL_ROLE_UNACCOUNTED=0 \
    COLUMN_UPDATE_EXCLUDED=4 \
    MAP_ANY_LITERAL=0 \
    UNRESOLVED_TARGET=0 \
    UNRESOLVED_REGISTRY_UNLINKED=0 \
    UNRESOLVED_REGISTRY_STALE=0 \
    NO_MIRROR_REGISTRY_EXEMPT=1 \
    NO_MIRROR_REGISTRY_UNLINKED=0 \
    NO_MIRROR_REGISTRY_STALE=0 \
    NO_MIRROR_REGISTRY_NO_REASON=0 \
    NO_MIRROR_REGISTRY_CONFLICT=0 || rc=1
else
  artifact="$EDIR/R2-inject-forms.txt"
  header "$artifact"
  ISSUE_OVERRIDE="$ISSUE" bash "$BASE" _inject "$artifact" > "$tokens" 2>&1 || rc=$?
  if grep -q 'ASSERT_FAIL' "$artifact"; then rc=1; fi
  assert_tokens "$artifact" "$fails" \
    R2_INJECT_injC_EXIT=1 \
    R2_INJECT_injD_EXIT=1 \
    R2_INJECT_injH_EXIT=1 \
    R2_INJECT_injI_EXIT=1 \
    R2_INJECT_injF1_EXIT=1 \
    R2_INJECT_injF2_EXIT=1 \
    R2_INJECT_injF3_EXIT=1 \
    R2_INJECT_injF1_ATTRIBUTION=ROLE_ASSIGN_WITHOUT_MIRROR=1 \
    R2_INJECT_injF2_ATTRIBUTION=ROLE_SITES_UNREGISTERED=1 \
    R2_INJECT_injF3_ATTRIBUTION=UNRESOLVED_TARGET=1 \
    R2_FORMS_COVERED=7 \
    R2_INJECT_RED_ALL=1 || rc=1
fi

[ -s "$fails" ] && cat "$fails" >> "$artifact"
echo "EXIT=$rc" >> "$artifact"

if [ "$rc" = "0" ]; then echo "$ROW: PASS"; else echo "$ROW: FAIL"; fi
exit "$rc"
