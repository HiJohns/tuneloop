#!/usr/bin/env bash
# verify-2904.sh — evidence executor for #2904
# (GET /admin/staff/:id 的 is_direct_staff 收敛到 services.IsDirectMerchantRole).
#
# Usage: bash scripts/verify-2904.sh r1|r2|r3|r4
#
# Every mode writes one artifact under docs/evidence/2904/ whose first line is
#   # build=1.0.<fix-short> # commit=<fix-sha> # dirty=<true|false>
# and whose last line is `# RESULT=PASS|FAIL`. Only tokens (`NAME=VALUE`) are
# emitted — no raw test logs, no local full-suite traces (pre-ready P20).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

OUT_DIR="$ROOT/docs/evidence/2904"
mkdir -p "$OUT_DIR"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    echo "Usage: bash scripts/verify-2904.sh r1|r2|r3|r4" >&2
    exit 2
    ;;
esac

HEAVY="$HOME/.config/opencode/scripts/heavy-run.sh"
FIX_SHA="$(git rev-parse HEAD)"
FIX_SHORT="$(git rev-parse --short=10 HEAD)"
BUILD_TAG="1.0.${FIX_SHORT}"

# dirty = tracked modifications only (evidence artifacts are new untracked files).
DIRTY="false"
if [ -n "$(git status --porcelain --untracked-files=no -- backend scripts docs 2>/dev/null)" ]; then
  DIRTY="true"
fi

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export GOCACHE="${GOCACHE:-$HOME/.cache/ocbuild-2904}"
export GOTMPDIR="${GOTMPDIR:-$HOME/.cache/ocbuild-2904/gotmp}"
export TMPDIR="${TMPDIR:-$HOME/.cache/ocbuild-2904/tmp}"
mkdir -p "$GOCACHE" "$GOTMPDIR" "$TMPDIR"

WORK="$(mktemp -d "$TMPDIR/verify-2904-XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

FAILS=0
TOKEN_COUNT=0

token() {
  printf '%s=%s\n' "$1" "$2"
  TOKEN_COUNT=$((TOKEN_COUNT + 1))
}

token_from() { # NAME EXPECTED FILE
  local name="$1" want="$2" file="$3" got
  got="$(sed -n "s/^${name}=//p" "$file" | tail -1)"
  if [ "$got" = "$want" ]; then token "$name" "$got"; else
    printf '%s=%s\n' "$name" "${got:-MISSING}"
    TOKEN_COUNT=$((TOKEN_COUNT + 1))
    FAILS=$((FAILS + 1))
  fi
}

token_min() { # NAME MIN FILE — integer >= MIN
  local name="$1" min="$2" file="$3" got
  got="$(sed -n "s/^${name}=//p" "$file" | tail -1)"
  if [ -n "$got" ] && [ "$got" -ge "$min" ] 2>/dev/null; then token "$name" "$got"; else
    printf '%s=%s\n' "$name" "${got:-MISSING}"
    TOKEN_COUNT=$((TOKEN_COUNT + 1))
    FAILS=$((FAILS + 1))
  fi
}

token_want() { # NAME ACTUAL EXPECTED
  local name="$1" got="$2" want="$3"
  printf '%s=%s\n' "$name" "$got"
  TOKEN_COUNT=$((TOKEN_COUNT + 1))
  [ "$got" = "$want" ] || FAILS=$((FAILS + 1))
}

heavy() {
  if [ -x "$HEAVY" ]; then bash "$HEAVY" -- "$@"; else "$@"; fi
}

emit_header() { printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD_TAG" "$FIX_SHA" "$DIRTY"; }

emit_footer() { # artifact
  {
    printf '# TOKEN_ROWS=%d FAIL=%d\n' "$TOKEN_COUNT" "$FAILS"
    if [ "$FAILS" = "0" ] && [ "$DIRTY" = "false" ]; then
      printf '# RESULT=PASS\n'
    else
      printf '# RESULT=FAIL\n'
    fi
  } >>"$1"
}

run_mode() { # mode artifact body
  local mode="$1" artifact="$2" body="$3"
  local body_out="$WORK/$mode.out"
  $body >"$body_out" 2>&1
  {
    emit_header
    grep -E '^[A-Z][A-Z0-9_]*=' "$body_out" 2>/dev/null || true
  } >"$artifact.raw"
  emit_footer "$artifact.raw"
  mv "$artifact.raw" "$artifact"
  echo "ARTIFACT:$artifact"
  sed -n '2,$p' "$artifact" | sed 's/^/  /'
  if [ "$FAILS" = "0" ] && [ "$DIRTY" = "false" ]; then
    echo "RESULT: PASS"
    return 0
  fi
  echo "RESULT: FAIL (FAIL=$FAILS dirty=$DIRTY)"
  return 1
}

count_marker() { # marker file — count matching lines
  grep -c -- "$1" "$2" 2>/dev/null || true
}

# ------------------------------------------------------------------ r1: red/green
RED_TARGET="backend/handlers/user_staff.go"
RED_TEST="backend/handlers/user_staff_direct_2904_test.go"

restore_red_target() {
  git checkout -- "$RED_TARGET" 2>/dev/null || true
  git checkout -- "$RED_TEST" 2>/dev/null || true
}

# narrow_red_test 去掉「直接调用新 helper」的用例（Scan 错误路径），否则基线实现下
# 整个包编译失败、行为用例无法产出 `--- FAIL:`。红段只保留行为对照（同一夹具、不同实现）。
narrow_red_test() {
  python3 - "$RED_TEST" <<'NARROW'
import sys

path = sys.argv[1]
src = open(path, encoding='utf-8').read()
marker = '// TestLoadStaffMerchantMembershipScanError_2904'
idx = src.find(marker)
if idx < 0:
    sys.exit('RED_TEST_MARKER_MISSING')
src = src[:idx].rstrip() + '\n'
for line in ('\n\tgormPostgres "gorm.io/driver/postgres"', '\n\t"gorm.io/gorm"', '\n\t"strings"'):
    src = src.replace(line, '')
open(path, 'w', encoding='utf-8').write(src)
NARROW
}

r1() {
  local base red_log="$WORK/r1-red.log" green_log="$WORK/r1-green.log"
  base="${BASE:-$(git merge-base HEAD origin/develop)}"
  if ! git rev-parse --verify "${base}^{commit}" >/dev/null 2>&1; then
    echo "RED_BASE_MISSING=1"
    return 2
  fi

  # 红段：用基线版本覆盖实现文件（新增测试文件保留），同一夹具、不同实现。
  trap 'restore_red_target' EXIT
  if ! git show "${base}:${RED_TARGET}" > "$RED_TARGET"; then
    echo "RED_OVERWRITE_FAILED=1"
    restore_red_target
    trap - EXIT
    return 2
  fi
  if ! narrow_red_test; then
    echo "RED_TEST_NARROW_FAILED=1"
    restore_red_target
    trap - EXIT
    return 2
  fi
  ( cd "$ROOT/backend" && heavy go test ./handlers \
      -run '^(TestGetStaffUserShadowMerchantNotDirect_2904|TestGetStaffUserDirectRowWinsOverShadow_2904)$' \
      -count=1 -v >"$red_log" 2>&1 )
  local red_exit=$?
  restore_red_target
  trap - EXIT
  if [ -n "$(git status --porcelain --untracked-files=no -- "$RED_TARGET")" ]; then
    RESTORE_OK=0
  else
    RESTORE_OK=1
  fi

  # 绿段：恢复后的工作树。
  ( cd "$ROOT/backend" && heavy go test ./handlers \
      -run '^(TestGetStaffUserShadowMerchantNotDirect_2904|TestGetStaffUserDirectRowWinsOverShadow_2904)$' \
      -count=1 -v >"$green_log" 2>&1 )
  local green_exit=$?

  local red_fail green_pass
  red_fail="$(count_marker '^--- FAIL:' "$red_log")"
  green_pass="$(count_marker '^--- PASS:' "$green_log")"

  printf 'RED_EXIT=%s\n' "$red_exit" >"$WORK/r1-red-count.txt"
  printf 'RED_FAIL_CASES=%s\n' "${red_fail:-0}" >>"$WORK/r1-red-count.txt"
  printf 'GREEN_EXIT=%s\n' "$green_exit" >"$WORK/r1-green-count.txt"
  printf 'GREEN_PASS_CASES=%s\n' "${green_pass:-0}" >>"$WORK/r1-green-count.txt"

  token_min RED_EXIT 1 "$WORK/r1-red-count.txt"
  token_min RED_FAIL_CASES 2 "$WORK/r1-red-count.txt"
  token_from GREEN_EXIT 0 "$WORK/r1-green-count.txt"
  token_min GREEN_PASS_CASES 2 "$WORK/r1-green-count.txt"
  token_want RESTORE_OK "${RESTORE_OK:-0}" 1
  token_want R1_OK "$([ "$FAILS" = "0" ] && echo 1 || echo 0)" 1
  return 0
}

# ------------------------------------------------------------------ r2: regression
r2() {
  local log="$WORK/r2.log"
  ( cd "$ROOT/backend" && heavy go test ./handlers \
      -run '^(TestGetStaffUser|TestUpdateUser_SameSiteSkipsIAM_2429|TestUpdateUser_MultiSiteSameOrgSkipsIAM_2429|TestLoadStaffMerchantMembershipScanError_2904)' \
      -count=1 -v >"$log" 2>&1 )
  local go_exit=$?

  local run pass fail
  run="$(count_marker '^=== RUN   Test' "$log")"
  pass="$(count_marker '^--- PASS:' "$log")"
  fail="$(count_marker '^--- FAIL:' "$log")"

  printf 'TESTS_RUN=%s\n' "$run" >"$WORK/r2-tokens.txt"
  printf 'TESTS_PASS=%s\n' "$pass" >>"$WORK/r2-tokens.txt"
  printf 'TESTS_FAIL=%s\n' "$fail" >>"$WORK/r2-tokens.txt"

  token_min TESTS_RUN 5 "$WORK/r2-tokens.txt"
  token_min TESTS_PASS 5 "$WORK/r2-tokens.txt"
  token_from TESTS_FAIL 0 "$WORK/r2-tokens.txt"
  token_want GO_TEST_EXIT "$([ "$go_exit" = "0" ] && echo 0 || echo "$go_exit")" 0
  token_want R2_OK "$([ "$FAILS" = "0" ] && echo 1 || echo 0)" 1
  return 0
}

# ------------------------------------------------------------------ r3: build
r3() {
  local build_log="$WORK/r3-build.log" smoke_log="$WORK/r3-smoke.log"
  ( cd "$ROOT/backend" && heavy go build ./... >"$build_log" 2>&1 )
  local build_exit=$?
  ( cd "$ROOT/backend" && heavy go test ./... -run '^$' -count=1 >"$smoke_log" 2>&1 )
  local smoke_exit=$?

  token_want BUILD_EXIT "$([ "$build_exit" = "0" ] && echo 0 || echo "$build_exit")" 0
  token_want COMPILE_SMOKE_EXIT "$([ "$smoke_exit" = "0" ] && echo 0 || echo "$smoke_exit")" 0
  token_want R3_OK "$([ "$FAILS" = "0" ] && echo 1 || echo 0)" 1
  return 0
}

# ------------------------------------------------------------------ r4: static
r4() {
  local impl="$ROOT/backend/handlers/user_staff.go"
  local predicate old_pattern inline_compare ordered scan_error

  predicate="$(grep -c 'services\.IsDirectMerchantRole' "$impl" 2>/dev/null || true)"
  old_pattern="$(grep -c 'mm\.MerchantID != ""' "$impl" 2>/dev/null || true)"
  # 内联白名单：handler 内直接比较直属角色码（注释/403 文案里的 merchant_admin 不算，
  # 这里只匹配 `role == "<码>"` 形式的比较）。
  inline_compare="$(grep -Ec 'role[[:space:]]*==[[:space:]]*"(merchant_admin|merchant_staff|repair_technician)"' "$impl" 2>/dev/null || true)"
  ordered="$(grep -c 'Order("created_at ASC, merchant_id ASC")' "$impl" 2>/dev/null || true)"
  scan_error="$(grep -c 'query merchant memberships' "$impl" 2>/dev/null || true)"

  printf 'PREDICATE_USES=%s\n' "${predicate:-0}" >"$WORK/r4-tokens.txt"
  printf 'OLD_PATTERN=%s\n' "${old_pattern:-0}" >>"$WORK/r4-tokens.txt"
  printf 'INLINE_ROLE_COMPARE=%s\n' "${inline_compare:-0}" >>"$WORK/r4-tokens.txt"
  printf 'INLINE_ROLE_LITERALS=%s\n' "${inline_compare:-0}" >>"$WORK/r4-tokens.txt"
  printf 'MULTIROW_ORDERED=%s\n' "$([ "${ordered:-0}" -ge 1 ] && echo 1 || echo 0)" >>"$WORK/r4-tokens.txt"
  printf 'SCAN_ERROR_HANDLED=%s\n' "$([ "${scan_error:-0}" -ge 1 ] && echo 1 || echo 0)" >>"$WORK/r4-tokens.txt"

  token_min PREDICATE_USES 1 "$WORK/r4-tokens.txt"
  token_from OLD_PATTERN 0 "$WORK/r4-tokens.txt"
  token_from INLINE_ROLE_COMPARE 0 "$WORK/r4-tokens.txt"
  token_from MULTIROW_ORDERED 1 "$WORK/r4-tokens.txt"
  token_from SCAN_ERROR_HANDLED 1 "$WORK/r4-tokens.txt"
  token_want R4_OK "$([ "$FAILS" = "0" ] && echo 1 || echo 0)" 1
  return 0
}

case "$MODE" in
  r1) ARTIFACT="$OUT_DIR/R1-redgreen.txt"; run_mode r1 "$ARTIFACT" r1 ;;
  r2) ARTIFACT="$OUT_DIR/R2-tests.txt"; run_mode r2 "$ARTIFACT" r2 ;;
  r3) ARTIFACT="$OUT_DIR/R3-build.txt"; run_mode r3 "$ARTIFACT" r3 ;;
  r4) ARTIFACT="$OUT_DIR/R4-static.txt"; run_mode r4 "$ARTIFACT" r4 ;;
esac
