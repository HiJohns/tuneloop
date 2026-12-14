#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_verify_heavy_lock_dir.sh — static guard for #3431
#
# 背景：`heavy-run.sh` 的 `--dir` 是**锁目录**（不是工作目录）。把仓库路径
# （`$REPO/frontend-mobile`、`$PWD/...`）当锁目录传入，会让 host 单槽按包分裂，
# 并把 `host.*` / `events.jsonl` / `host.queue/` 写进产品目录。同类缺陷已在
# #3229 → #3359 复发过一次，因此用静态守卫把写法钉死。
#
# 判定口径：
#   * 扫描 `git ls-files 'scripts/verify-*.sh'`（剔除 verify-lib.sh 自身）；
#   * 只看「heavy 调用行」（含 HEAVY_RUN / heavy-run.sh / heavy-lock.sh），跳过注释行；
#   * `--dir` 取值只允许锁目录变量形态：$LOCK_DIR / $HEAVY_LOCK_DIR /
#     $OPENCODE_LOCK_DIR 及其 `${VAR:-默认}` 变体；其余一律违规；
#   * 守卫自证可证伪：坏形态夹具必须各报 1 条（合计 2），好形态夹具必须 0 条。
#
# 输出 token（整数）：RUNNERS_SCANNED / HEAVY_DIR_VIOLATIONS / NEGATIVE_FLAGGED /
# POSITIVE_FLAGGED / V3359_DIR_ARG / SELFTEST_EXIT
# 违规或自证失败 → exit 1（禁止「先告警后放行」）。
#
# 用法：bash scripts/tests/test_verify_heavy_lock_dir.sh
# =============================================================================
set -uo pipefail

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

LIB_REL="scripts/verify-lib.sh"
RUNNER_3359="scripts/verify-3359.sh"
FIXTURE_DIR="$REPO/tmp/selftest-3431-heavydir"

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }

# is_lock_dir_value <value> — 0 when the --dir argument is a lock-dir variable.
is_lock_dir_value() {
  local v="${1:-}"
  # strip one layer of surrounding quotes
  v="${v%\"}"; v="${v#\"}"
  v="${v%\'}"; v="${v#\'}"
  printf '%s\n' "$v" | grep -qE \
    '^\$\{?(LOCK_DIR|HEAVY_LOCK_DIR|OPENCODE_LOCK_DIR)(:-[^}]*)?\}?$'
}

# is_heavy_line <line>
is_heavy_line() {
  case "${1:-}" in
    *HEAVY_RUN*|*heavy-run.sh*|*heavy-lock.sh*) return 0 ;;
  esac
  return 1
}

is_comment_line() {
  local trimmed="${1#"${1%%[![:space:]]*}"}"
  case "$trimmed" in
    '#'*) return 0 ;;
  esac
  return 1
}

# dir_values <line> — every `--dir` argument found on the line, one per line.
dir_values() {
  printf '%s\n' "${1:-}" \
    | grep -oE -- '--dir([[:space:]]+|=)[^[:space:]]+' 2>/dev/null \
    | sed -E 's/^--dir([[:space:]]+|=)//' 2>/dev/null || true
}

# scan_file <path> — prints VIOLATION lines for bad --dir arguments.
scan_file() {
  local f="${1:-}" line n=0
  [ -r "$f" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    is_comment_line "$line" && continue
    is_heavy_line "$line" || continue
    case "$line" in
      *--dir*) ;;
      *) continue ;;
    esac
    local value
    while IFS= read -r value; do
      [ -n "$value" ] || continue
      is_lock_dir_value "$value" && continue
      printf 'VIOLATION:HEAVY_DIR_NOT_LOCK:%s:%s:%s\n' "$f" "$n" "$value"
    done <<< "$(dir_values "$line")"
  done < "$f"
}

# scan_many <path...> — scan each file and print every violation line.
scan_many() {
  local f
  for f in "$@"; do
    scan_file "$f"
  done
  return 0
}

# count_violations <text> — number of VIOLATION lines in the scanned text.
count_violations() {
  printf '%s\n' "${1:-}" | grep -c '^VIOLATION:' 2>/dev/null || true
}

# --- fixtures: 2 bad shapes must be flagged, 2 good shapes must not ---------
make_fixtures() {
  mkdir -p "$FIXTURE_DIR" || return 1
  cat > "$FIXTURE_DIR/bad-repo-path.sh" <<'EOF'
heavy() {
  bash "$HEAVY_RUN" --dir "$REPO/frontend-mobile" -- "$@"
}
EOF
  cat > "$FIXTURE_DIR/bad-dir-param.sh" <<'EOF'
heavy() {
  bash "$HEAVY_RUN" --dir "$dir" -- "$@"
}
EOF
  cat > "$FIXTURE_DIR/good-lock-var.sh" <<'EOF'
heavy() {
  bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 1800 -- "$@"
}
EOF
  cat > "$FIXTURE_DIR/good-no-dir.sh" <<'EOF'
heavy() {
  bash "$HEAVY_RUN" --timeout 1800 -- "$@"
}
EOF
}

# fixture_flags <file...> — per-fixture flagged count, printed as a summary line
# (the raw violation text stays internal: only the repo scan may print VIOLATION).
fixture_flags() {
  local f out total=0
  for f in "$@"; do
    out="$(scan_file "$f")"
    local flagged
    flagged="$(count_violations "$out")"
    printf 'SELFTEST_FIXTURE: %s flagged=%s\n' "$(basename "$f")" "$flagged"
    total=$((total + flagged))
  done
  printf '%s\n' "$total"
}

emit() { printf '%s\n' "$1"; }

make_fixtures || { echo "ERROR: cannot create fixtures in $FIXTURE_DIR" >&2; exit 2; }

NEGATIVE_FILES=("$FIXTURE_DIR/bad-repo-path.sh" "$FIXTURE_DIR/bad-dir-param.sh")
POSITIVE_FILES=("$FIXTURE_DIR/good-lock-var.sh" "$FIXTURE_DIR/good-no-dir.sh")

NEGATIVE_SUMMARY="$(fixture_flags "${NEGATIVE_FILES[@]}")"
printf '%s\n' "$NEGATIVE_SUMMARY"
NEGATIVE_FLAGGED="$(printf '%s\n' "$NEGATIVE_SUMMARY" | tail -1)"
POSITIVE_SUMMARY="$(fixture_flags "${POSITIVE_FILES[@]}")"
printf '%s\n' "$POSITIVE_SUMMARY"
POSITIVE_FLAGGED="$(printf '%s\n' "$POSITIVE_SUMMARY" | tail -1)"

# Self-proof: each bad fixture must be flagged exactly once (2 total); good
# fixtures must stay silent.
if [ "$NEGATIVE_FLAGGED" != "2" ]; then
  fail "selftest negative fixtures expected 2 flagged, got ${NEGATIVE_FLAGGED:-0}"
fi
if [ "$POSITIVE_FLAGGED" != "0" ]; then
  fail "selftest positive fixtures expected 0 flagged, got ${POSITIVE_FLAGGED:-0}"
fi
SELFTEST_EXIT=0
[ "$NEGATIVE_FLAGGED" = "2" ] && [ "$POSITIVE_FLAGGED" = "0" ] || SELFTEST_EXIT=1

# --- real scan --------------------------------------------------------------
mapfile -t RUNNERS < <(git ls-files 'scripts/verify-*.sh' | grep -vx -- "$LIB_REL" || true)
RUNNERS_SCANNED="${#RUNNERS[@]}"

HEAVY_DIR_OUT="$(scan_many "${RUNNERS[@]+"${RUNNERS[@]}"}")"
[ -n "$HEAVY_DIR_OUT" ] && printf '%s\n' "$HEAVY_DIR_OUT"
HEAVY_DIR_VIOLATIONS="$(count_violations "$HEAVY_DIR_OUT")"
[ -n "$HEAVY_DIR_VIOLATIONS" ] || HEAVY_DIR_VIOLATIONS=0

V3359_DIR_ARG="$(grep -c -- '--dir' "$RUNNER_3359" 2>/dev/null || true)"
[ -n "$V3359_DIR_ARG" ] || V3359_DIR_ARG=0

if [ "$RUNNERS_SCANNED" -eq 0 ]; then
  fail "no evidence runners found to scan"
fi
if [ "$HEAVY_DIR_VIOLATIONS" != "0" ]; then
  fail "heavy --dir not a lock dir: ${HEAVY_DIR_VIOLATIONS} violation(s)"
fi

emit "RUNNERS_SCANNED=$RUNNERS_SCANNED"
emit "HEAVY_DIR_VIOLATIONS=$HEAVY_DIR_VIOLATIONS"
emit "NEGATIVE_FLAGGED=$NEGATIVE_FLAGGED"
emit "POSITIVE_FLAGGED=$POSITIVE_FLAGGED"
emit "V3359_DIR_ARG=$V3359_DIR_ARG"
emit "SELFTEST_EXIT=$SELFTEST_EXIT"

if [ "$FAILED" != "0" ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
exit 0
