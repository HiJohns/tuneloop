#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2788.sh — Evidence Contract executor for #2788.
#
# Usage: bash scripts/verify-2788.sh <r1|r2|r3|r4|r5> [<row> ...]
#
#   r1 → docs/evidence/2788/R1-autogenerate.txt      auto_generate + 邮箱 ⇒ 直接激活 + 一次性密码
#        （10 个 AUTOGEN_* token；含 IAM 请求体与本地 users 行断言）
#   r2 → docs/evidence/2788/R2-pending-roles.txt     pending 账号（新用户邀请分支 / 已有 user_ids）
#        角色分配顺延：assign 调用计数 0、deferred_roles、无 role_errors
#   r3 → docs/evidence/2788/R3-build.txt             go build ./... / go vet / gofmt（3 token）
#   r4 → docs/evidence/2788/R4-redgreen.txt          base 树（git archive）跑 R1 用例必红 vs 修后必绿
#   r5 → docs/evidence/2788/R5-docs.txt              文档口径（api.md 契约 + ui.md 表单）
#
# Artifact first line (provenance):
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# Environment overrides: POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
#   POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_2788
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="7460253069037d87879e56b086e751edf55ac23f"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2788
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1|r2|r3|r4|r5> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
BASE_REF="${BASE_REF:-$(git merge-base HEAD origin/develop 2>/dev/null || git rev-parse HEAD^)}"

export PATH="/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_${ISSUE}}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_${ISSUE}}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
# /tmp is a small tmpfs with a per-user quota; go build/test scratch goes to the
# repo tmp (root filesystem).
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild-$ISSUE}"
mkdir -p "$EDIR" "$ROOT/tmp/evidence-$ISSUE" "$TMPDIR"

TEST_R1='^TestAddMember2788_AutoGenerateWithEmail$'
TEST_R2='^TestAddMember2788_(LegacyInviteDefersRoles|ExistingPendingUserDefersRoles)$'

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

provenance() { printf '# build=%s # commit=%s # dirty=%s' "$BUILD" "$COMMIT" "$(dirty_flag)"; }

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  provenance > "$artifact"
  printf '\n' >> "$artifact"
}

# extract_tokens <log> — pull `TOKEN=VALUE` lines emitted via t.Logf.
extract_tokens() {
  grep -E '[A-Z][A-Za-z0-9_]+=' "$1" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Eq "^$2=$3$" "$1"
}

token_ge() { # <artifact> <TOKEN> <min>
  local v
  v="$(sed -n "s/^$2=\([0-9][0-9]*\)$/\1/p" "$1" | head -1)"
  [ -n "$v" ] && [ "$v" -ge "$3" ]
}

# R1: auto_generate + email ⇒ direct activation + one-time password.
row_r1() {
  local artifact="$EDIR/R1-autogenerate.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'TESTS_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" TESTS_EXIT 0 || return 1
  token_is "$artifact" AUTOGEN_PASSWORD_RETURNED 1 || return 1
  token_is "$artifact" AUTOGEN_PASSWORD_LEN 12 || return 1
  token_is "$artifact" AUTOGEN_SKIP_ACTIVATION 1 || return 1
  token_is "$artifact" AUTOGEN_NO_CALLBACK 1 || return 1
  token_is "$artifact" AUTOGEN_NOTIFY_EMAIL 1 || return 1
  token_is "$artifact" AUTOGEN_LOCAL_STATUS active || return 1
  token_is "$artifact" AUTOGEN_LOCAL_USERNAME 1 || return 1
  token_is "$artifact" AUTOGEN_FORCE_CHANGE 1 || return 1
  token_is "$artifact" AUTOGEN_ROLE_ERRORS 0 || return 1
  grep -q '^--- PASS: TestAddMember2788_AutoGenerateWithEmail ' "$log" || return 1
  return 0
}

# R2: pending accounts (invite branch + existing user_ids) defer role assignment.
row_r2() {
  local artifact="$EDIR/R2-pending-roles.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R2" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'TESTS_EXIT=%d\n' "$rc" >> "$artifact"
  [ "$rc" = "0" ] || return 1

  # Derived values: aggregated from the two per-case token blocks (never hand-written).
  local a_deferred a_assign a_role a_no_pw a_reason a_status
  local b_deferred b_assign b_role b_reason b_status
  a_deferred="$(sed -n 's/^CASE_A_DEFERRED=\([0-9]*\)$/\1/p' "$artifact" | head -1)"
  a_assign="$(sed -n 's/^CASE_A_ASSIGN=\([0-9]*\)$/\1/p' "$artifact" | head -1)"
  a_role="$(sed -n 's/^CASE_A_ROLE_ERRORS=\([0-9]*\)$/\1/p' "$artifact" | head -1)"
  a_no_pw="$(sed -n 's/^CASE_A_NO_PASSWORD=\([0-9]*\)$/\1/p' "$artifact" | head -1)"
  a_reason="$(sed -n 's/^CASE_A_REASON=\(.*\)$/\1/p' "$artifact" | head -1)"
  a_status="$(sed -n 's/^CASE_A_LOCAL_STATUS=\(.*\)$/\1/p' "$artifact" | head -1)"
  b_deferred="$(sed -n 's/^CASE_B_DEFERRED=\([0-9]*\)$/\1/p' "$artifact" | head -1)"
  b_assign="$(sed -n 's/^CASE_B_ASSIGN=\([0-9]*\)$/\1/p' "$artifact" | head -1)"
  b_role="$(sed -n 's/^CASE_B_ROLE_ERRORS=\([0-9]*\)$/\1/p' "$artifact" | head -1)"
  b_reason="$(sed -n 's/^CASE_B_REASON=\(.*\)$/\1/p' "$artifact" | head -1)"
  b_status="$(sed -n 's/^CASE_B_LOCAL_STATUS=\(.*\)$/\1/p' "$artifact" | head -1)"

  local cases=0
  [ -n "$a_deferred" ] && cases=$((cases + 1))
  [ -n "$b_deferred" ] && cases=$((cases + 1))
  {
    printf 'PENDING_CASES=%d\n' "$cases"
    printf 'LEGACY_NO_PASSWORD=%s\n' "${a_no_pw:-0}"
    printf 'PENDING_ASSIGN_CALLS=%d\n' "$(( ${a_assign:-0} + ${b_assign:-0} ))"
    printf 'PENDING_ROLE_ERRORS=%d\n' "$(( ${a_role:-0} + ${b_role:-0} ))"
    printf 'PENDING_DEFERRED_ROLES=%d\n' "$(( ${a_deferred:-0} + ${b_deferred:-0} ))"
    printf 'PENDING_DEFERRED_REASON=%s\n' "${a_reason:-none}"
    printf 'PENDING_LOCAL_STATUS=%s\n' "${b_status:-none}"
  } >> "$artifact"

  token_is "$artifact" TESTS_EXIT 0 || return 1
  token_is "$artifact" PENDING_CASES 2 || return 1
  token_is "$artifact" LEGACY_NO_PASSWORD 1 || return 1
  token_is "$artifact" PENDING_ASSIGN_CALLS 0 || return 1
  token_is "$artifact" PENDING_ROLE_ERRORS 0 || return 1
  token_is "$artifact" PENDING_DEFERRED_ROLES 2 || return 1
  token_is "$artifact" PENDING_DEFERRED_REASON pending_activation || return 1
  token_is "$artifact" PENDING_LOCAL_STATUS pending || return 1
  # Both sub-cases must actually run (a skipped sub-case would fake the aggregate).
  grep -q '^--- PASS: TestAddMember2788_LegacyInviteDefersRoles ' "$log" || return 1
  grep -q '^--- PASS: TestAddMember2788_ExistingPendingUserDefersRoles ' "$log" || return 1
  [ "$b_reason" = "pending_activation" ] || return 1
  [ "$a_status" = "pending" ] || return 1
  return 0
}

# R3: build / vet / gofmt.
row_r3() {
  local artifact="$EDIR/R3-build.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r3.log"
  header "$artifact"
  local build_rc vet_rc gofmt_diff
  ( cd backend && run_heavy go build ./... ) > "$log.build" 2>&1
  build_rc=$?
  ( cd backend && run_heavy go vet ./handlers ./services ) > "$log.vet" 2>&1
  vet_rc=$?
  gofmt_diff="$(gofmt -l backend/handlers backend/services 2>/dev/null | wc -l | tr -d ' ')"

  { echo "--- go build ./... (exit=$build_rc)"; cat "$log.build";
    echo "--- go vet ./handlers ./services (exit=$vet_rc)"; cat "$log.vet";
    echo "--- gofmt -l (differing files=$gofmt_diff)"; } >> "$artifact"
  printf 'BUILD_EXIT=%d\nVET_EXIT=%d\nGOFMT_DIFF=%s\n' "$build_rc" "$vet_rc" "$gofmt_diff" >> "$artifact"

  [ "$build_rc" = "0" ] || return 1
  [ "$vet_rc" = "0" ] || return 1
  [ "$gofmt_diff" = "0" ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" VET_EXIT 0 || return 1
  token_is "$artifact" GOFMT_DIFF 0 || return 1
  return 0
}

# R4: red-green — the same R1 case must fail on the pre-fix tree.
row_r4() {
  local artifact="$EDIR/R4-redgreen.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  local red_dir="$ROOT/tmp/red-$ISSUE"
  header "$artifact"
  local base_full
  base_full="$(git rev-parse "$BASE_REF")"
  printf 'BASE_REF=%s\n' "$base_full" >> "$artifact"
  [ "${#base_full}" = "40" ] || return 1

  rm -rf "$red_dir"; mkdir -p "$red_dir"
  git archive "$base_full" | tar -x -C "$red_dir" || return 1
  # The regression test file is the only thing taken from the fixed tree.
  cp backend/handlers/member_password_modes_2788_test.go "$red_dir/backend/handlers/" || return 1

  local red_rc green_rc
  ( cd "$red_dir/backend" && run_heavy go test ./handlers -run "$TEST_R1" -count=1 ) > "$log.red" 2>&1
  red_rc=$?
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 ) > "$log.green" 2>&1
  green_rc=$?

  local red_cases=0
  grep -q -- '--- FAIL: TestAddMember2788_AutoGenerateWithEmail' "$log.red" && red_cases=1

  { echo "--- pre-fix tree ($base_full) run (exit=$red_rc)"; tail -25 "$log.red";
    echo "--- fixed tree run (exit=$green_rc)"; tail -10 "$log.green"; } >> "$artifact"
  printf 'RED_TEST_CASES=%d\nRED_EXIT=%d\nGREEN_EXIT=%d\n' "$red_cases" "$red_rc" "$green_rc" >> "$artifact"

  [ "$red_cases" = "1" ] || return 1
  [ "$red_rc" != "0" ] || return 1
  [ "$green_rc" = "0" ] || return 1
  token_is "$artifact" RED_TEST_CASES 1 || return 1
  token_is "$artifact" RED_EXIT 1 || return 1
  token_is "$artifact" GREEN_EXIT 0 || return 1
  rm -rf "$red_dir"
  return 0
}

# R5: documentation semantics (api.md contract + ui.md form).
row_r5() {
  local artifact="$EDIR/R5-docs.txt"
  local api_doc="docs/spec/api/api.md" ui_doc="docs/spec/ui/ui.md"
  header "$artifact"

  local autogen=0 deferred=0 endpoints=0 ui_modes=0 ui_stale_removed=0
  grep -Fq 'auto_generate=true` 无论是否填写邮箱都直接激活' "$api_doc" && autogen=1
  grep -Fq 'deferred_roles' "$api_doc" && deferred=1
  local n=0 p
  for p in 'POST /api/sites/:id/members' 'POST /api/admin/transit-sites/:id/members' 'POST /api/admin/merchants/:id/members'; do
    grep -Fq "$p" "$api_doc" && n=$((n + 1))
  done
  endpoints=$n

  # The member-creation modal block (ui.md) must describe the password modes and
  # must not keep the retired "skip email verification" checkbox wording.
  local block
  block="$(awk '/添加成员 Modal（宽 520）/{f=1} f&&/^[*][*]权限\/角色[*][*]/{exit} f' "$ui_doc")"
  printf '%s\n' "$block" | grep -Fq '密码设置' && ui_modes=1
  if printf '%s\n' "$block" | grep -Fq '跳过邮箱验证'; then ui_stale_removed=0; else ui_stale_removed=1; fi

  {
    printf 'API_AUTOGEN_SEMANTICS=%d\n' "$autogen"
    printf 'API_DEFERRED_ROLES=%d\n' "$deferred"
    printf 'API_ENDPOINTS=%d\n' "$endpoints"
    printf 'UI_PASSWORD_MODES=%d\n' "$ui_modes"
    printf 'UI_STALE_SKIP_ACTIVATION_REMOVED=%d\n' "$ui_stale_removed"
  } >> "$artifact"

  [ "$autogen" = "1" ] || return 1
  [ "$deferred" = "1" ] || return 1
  [ "$endpoints" = "3" ] || return 1
  [ "$ui_modes" = "1" ] || return 1
  [ "$ui_stale_removed" = "1" ] || return 1
  token_is "$artifact" API_AUTOGEN_SEMANTICS 1 || return 1
  token_is "$artifact" API_DEFERRED_ROLES 1 || return 1
  token_is "$artifact" API_ENDPOINTS 3 || return 1
  token_is "$artifact" UI_PASSWORD_MODES 1 || return 1
  token_is "$artifact" UI_STALE_SKIP_ACTIVATION_REMOVED 1 || return 1
  return 0
}

RC=0
for row in "${ROWS[@]}"; do
  if "row_$row"; then
    echo "RESULT: PASS ($row)"
  else
    echo "RESULT: FAIL ($row)" >&2
    RC=1
  fi
done
exit "$RC"
