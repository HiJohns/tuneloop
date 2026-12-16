#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2816.sh — Evidence Contract executor for #2816.
#
# Usage: bash scripts/verify-2816.sh <r1|r2|r3|r4|r5|r6|r7|red> [<row> ...]
#
#   r1 → docs/evidence/2816/R1-user-edit-pending.txt    PUT /api/users/:id pending 顺延
#   r2 → docs/evidence/2816/R2-set-role-pending.txt     PUT /api/admin/users/:id/roles pending 顺延
#   r3 → docs/evidence/2816/R3-active-regression.txt    active 回归（两入口 + fail-fast + 既有 19 用例）
#   r4 → docs/evidence/2816/R4-unknown-status.txt       不可判定 → 沿用既有路径
#   r5 → docs/evidence/2816/R5-redgreen.txt             base 树必红 / 修后必绿
#   r6 → docs/evidence/2816/R6-build.txt                go build ./... / go vet / gofmt / 编译冒烟
#   r7 → docs/evidence/2816/R7-docs.txt                 api.md 两端点 deferred_roles 语义
#   red → 内部模式（r5 使用）
#
# Artifact first line (provenance):
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# Environment overrides: POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
#   POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_2816
#   TMPDIR / RED_DIR default outside the repo (this host's /tmp is a small tmpfs with a per-user quota)
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="6c9a5e6ab4981e8d8c38ec99abdf34a239895efb"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2816
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-7]|red) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1..r7|red> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1..r7|red> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
BASE_REF="${BASE_REF:-$(git merge-base HEAD origin/issue-2815 2>/dev/null || git merge-base HEAD origin/develop 2>/dev/null || git rev-parse HEAD^)}"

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
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-$ISSUE}"
export GOTMPDIR="${GOTMPDIR:-$TMPDIR}"
RED_DIR="${RED_DIR:-$HOME/.cache/red-$ISSUE}"
mkdir -p "$EDIR" "$ROOT/tmp/evidence-$ISSUE" "$TMPDIR" "$RED_DIR" || exit 2

TEST_R1='^TestUpdateUserPendingDefersRole2816$'
TEST_R2='^TestSetUserRolePendingDefers2816$'
TEST_R3='^TestPendingRoleActivePaths2816$'
TEST_R4='^TestPendingRoleUnknownStatus2816$'
TEST_RED='^TestUpdateUserPendingDefersRole2816$'
TEST_EXISTING='^(TestUpdateUserRoleForbidden_2375|TestUpdateUserRoleIAMPayload_2375|TestUpdateUserRoleMirror_2647|TestUpdateUserRoleUsesDerivedOrg_2527|TestUpdateUserRole_2375|TestUpdateUserUnknownStatusKeepsRoleErrors_2375|TestUpdateUser_MultiSiteSameOrgSkipsIAM_2429|TestUpdateUser_RoleChangeKeepsOtherRoles_2482|TestUpdateUser_RoleChangeMultiSite_2482|TestUpdateUser_RoleSyncWritesJSONB_2475|TestUpdateUser_RoleUnchangedNoWrite_2482|TestUpdateUser_SameSiteSkipsIAM_2429|TestUpdateUser_SingleRoleNoResidue_2482|TestUpdateUser_SiteIDChange_UnbindFails_NoDbUpdate|TestUpdateUser_SiteIDChanged_SiteNotFound|TestUpdateUser_SiteIDClear|TestUpdateUser_SiteIDNoChange|TestUpdateUser_UserNotFound|TestPermissionManageSetUserRoleFailFast_2461)$'
EXISTING_CASES=19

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
  printf '\nGENERATED_AT_HEAD=%s\nFIX_REF=%s\n' "$(git rev-parse HEAD)" "$COMMIT" >> "$artifact"
}

extract_tokens() {
  grep -E '[A-Z][A-Za-z0-9_]+=' "$1" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Eq "^$2=$3$" "$1"
}

# R1: user edit pending defers.
row_r1() {
  local artifact="$EDIR/R1-user-edit-pending.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" USER_EDIT_HTTP 200 || return 1
  token_is "$artifact" USER_EDIT_DEFERRED 1 || return 1
  token_is "$artifact" USER_EDIT_REASON pending_activation || return 1
  token_is "$artifact" USER_EDIT_ROLE_ERRORS 0 || return 1
  token_is "$artifact" USER_EDIT_ROLE_CALLS 0 || return 1
  token_is "$artifact" USER_EDIT_TMPL_CALLS 0 || return 1
  token_is "$artifact" USER_EDIT_LOCAL_ROLE 1 || return 1
  return 0
}

# R2: set-role pending defers (no 500).
row_r2() {
  local artifact="$EDIR/R2-set-role-pending.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R2" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" SETROLE_HTTP 200 || return 1
  token_is "$artifact" SETROLE_DEFERRED 1 || return 1
  token_is "$artifact" SETROLE_ROLE_CALLS 0 || return 1
  token_is "$artifact" SETROLE_LOCAL_ROLE 1 || return 1
  return 0
}

# R3: active regression (both endpoints + fail-fast) + 19 pre-existing cases.
row_r3() {
  local artifact="$EDIR/R3-active-regression.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r3.log"
  local log_ex="$ROOT/tmp/evidence-$ISSUE/r3-existing.log"
  header "$artifact"

  ( cd backend && run_heavy go test ./handlers -run "$TEST_R3" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  ( cd backend && run_heavy go test ./handlers -run "$TEST_EXISTING" -count=1 -v ) > "$log_ex" 2>&1
  local ex_rc=$?
  local ex_cases ex_pass
  ex_cases="$(grep -cE '^--- (PASS|SKIP): ' "$log_ex" 2>/dev/null || echo 0)"
  ex_pass="$(grep -cE '^--- PASS: ' "$log_ex" 2>/dev/null || echo 0)"
  { echo "--- pre-existing role/role-assign cases (exit=$ex_rc)"; tail -20 "$log_ex"; } >> "$artifact"
  printf 'EXISTING_ROLE_TESTS_EXIT=%d\nEXISTING_ROLE_TESTS_CASES=%s\nEXISTING_ROLE_TESTS_PASS=%s\n' \
    "$ex_rc" "$ex_cases" "$ex_pass" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  [ "$ex_rc" = "0" ] || return 1
  [ "$ex_cases" = "$EXISTING_CASES" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" ACTIVE_USER_EDIT_DEFERRED 0 || return 1
  token_is "$artifact" ACTIVE_USER_EDIT_ROLE_CALLS 1 || return 1
  token_is "$artifact" ACTIVE_USER_EDIT_ROLE_ERRORS 0 || return 1
  token_is "$artifact" ACTIVE_SETROLE_ROLE_CALLS 1 || return 1
  token_is "$artifact" ACTIVE_SETROLE_FAILFAST_HTTP 500 || return 1
  token_is "$artifact" EXISTING_ROLE_TESTS_EXIT 0 || return 1
  token_is "$artifact" EXISTING_ROLE_TESTS_CASES "$EXISTING_CASES" || return 1
  return 0
}

# R4: unknown status keeps the legacy path.
row_r4() {
  local artifact="$EDIR/R4-unknown-status.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R4" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" UNKNOWN_USER_EDIT_HTTP 200 || return 1
  token_is "$artifact" UNKNOWN_USER_EDIT_ROLE_ERRORS 1 || return 1
  token_is "$artifact" UNKNOWN_USER_EDIT_DEFERRED 0 || return 1
  token_is "$artifact" UNKNOWN_SETROLE_HTTP 500 || return 1
  token_is "$artifact" UNKNOWN_SETROLE_DEFERRED 0 || return 1
  return 0
}

# red: run the R1 pending case against the pre-fix tree.
run_red() {
  local log="$ROOT/tmp/evidence-$ISSUE/r5.log.red"
  local base_full
  base_full="$(git rev-parse "$BASE_REF")"
  rm -rf "$RED_DIR"; mkdir -p "$RED_DIR"
  git archive "$base_full" | tar -x -C "$RED_DIR" || return 1
  cp backend/handlers/pending_role_change_2816_test.go "$RED_DIR/backend/handlers/" || return 1
  ( cd "$RED_DIR/backend" && run_heavy go test ./handlers -run "$TEST_RED" -count=1 -v ) > "$log" 2>&1
  return $?
}

# R5: red-green.
row_r5() {
  local artifact="$EDIR/R5-redgreen.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r5.log"
  local base_full
  base_full="$(git rev-parse "$BASE_REF")"
  header "$artifact"
  printf 'BASE_REF=%s\n' "$base_full" >> "$artifact"
  [ "${#base_full}" = "40" ] || return 1

  local red_rc=0 green_rc=0
  run_red || red_rc=$?
  ( cd backend && run_heavy go test ./handlers -run "$TEST_RED" -count=1 -v ) > "$log.green" 2>&1
  green_rc=$?

  local red_deferred red_role green_deferred
  red_deferred="$(sed -n 's/.*USER_EDIT_DEFERRED=\([0-9][0-9]*\).*/\1/p' "$ROOT/tmp/evidence-$ISSUE/r5.log.red" | head -1)"
  red_role="$(sed -n 's/.*USER_EDIT_ROLE_ERRORS=\([0-9][0-9]*\).*/\1/p' "$ROOT/tmp/evidence-$ISSUE/r5.log.red" | head -1)"
  green_deferred="$(sed -n 's/.*USER_EDIT_DEFERRED=\([0-9][0-9]*\).*/\1/p' "$log.green" | head -1)"

  { echo "--- pre-fix tree ($base_full) run (exit=$red_rc)"; tail -25 "$ROOT/tmp/evidence-$ISSUE/r5.log.red";
    echo "--- fixed tree run (exit=$green_rc)"; tail -15 "$log.green"; } >> "$artifact"
  printf 'RED_EXIT=%d\nRED_USER_EDIT_DEFERRED=%s\nRED_USER_EDIT_ROLE_ERRORS=%s\nGREEN_EXIT=%d\nGREEN_USER_EDIT_DEFERRED=%s\n' \
    "$red_rc" "${red_deferred:-none}" "${red_role:-none}" "$green_rc" "${green_deferred:-none}" >> "$artifact"

  [ "$red_rc" != "0" ] || return 1
  [ "$green_rc" = "0" ] || return 1
  token_is "$artifact" RED_EXIT 1 || return 1
  token_is "$artifact" RED_USER_EDIT_DEFERRED 0 || return 1
  token_is "$artifact" RED_USER_EDIT_ROLE_ERRORS 1 || return 1
  token_is "$artifact" GREEN_EXIT 0 || return 1
  token_is "$artifact" GREEN_USER_EDIT_DEFERRED 1 || return 1
  rm -rf "$RED_DIR"
  return 0
}

# R6: build / vet / gofmt / compile smoke.
row_r6() {
  local artifact="$EDIR/R6-build.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r6.log"
  header "$artifact"
  local build_rc vet_rc smoke_rc gofmt_diff
  ( cd backend && run_heavy go build ./... ) > "$log.build" 2>&1
  build_rc=$?
  ( cd backend && run_heavy go vet ./handlers ) > "$log.vet" 2>&1
  vet_rc=$?
  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$log.smoke" 2>&1
  smoke_rc=$?
  gofmt_diff="$(gofmt -l backend/handlers 2>/dev/null | wc -l | tr -d ' ')"

  { echo "--- go build ./... (exit=$build_rc)"; tail -5 "$log.build";
    echo "--- go vet ./handlers (exit=$vet_rc)"; tail -5 "$log.vet";
    echo "--- go test ./... -run '^$' (exit=$smoke_rc)"; tail -5 "$log.smoke";
    echo "--- gofmt -l backend/handlers (differing files=$gofmt_diff)"; } >> "$artifact"
  printf 'BUILD_EXIT=%d\nVET_EXIT=%d\nGOFMT_DIFF=%s\nCOMPILE_SMOKE_EXIT=%d\n' \
    "$build_rc" "$vet_rc" "$gofmt_diff" "$smoke_rc" >> "$artifact"

  [ "$build_rc" = "0" ] || return 1
  [ "$vet_rc" = "0" ] || return 1
  [ "$smoke_rc" = "0" ] || return 1
  [ "$gofmt_diff" = "0" ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" VET_EXIT 0 || return 1
  token_is "$artifact" GOFMT_DIFF 0 || return 1
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || return 1
  return 0
}

# R7: api.md — both endpoints + shared pending_activation semantics.
row_r7() {
  local artifact="$EDIR/R7-docs.txt"
  local api_doc="docs/spec/api/api.md"
  header "$artifact"

  local user_edit=0 set_role=0 shared=0 fields=0
  awk '/pending 账号的角色顺延（`roleChanged` 分支，#2816）/,/^### 10.19/' "$api_doc" | grep -Fq 'data.deferred_roles[{user_id(本地 users.id), template_code, reason=pending_activation}]' && user_edit=1
  awk '/^### 10.5.1 权限管理 — 设置成员角色/,/^### 10.5.2/' "$api_doc" | grep -Fq 'deferred_roles[{user_id, template_code, reason=pending_activation}]' && set_role=1
  a=$(grep -Fc '`PUT /api/users/:id` 的角色变更分支与 `PUT /api/admin/users/:id/roles`（`data.deferred_roles`，#2816）' "$api_doc" 2>/dev/null || echo 0)
  [ "${a:-0}" -ge 1 ] && shared=1
  grep -Fq '`deferred_roles[{user_id, template_code, reason=pending_activation}]`' "$api_doc" && fields=1

  local docs_exit=0
  [ "$user_edit" = "1" ] && [ "$set_role" = "1" ] && [ "$shared" = "1" ] && [ "$fields" = "1" ] || docs_exit=1

  {
    printf 'DOCS_EXIT=%d\n' "$docs_exit"
    printf 'API_USER_EDIT_DEFERRED=%d\n' "$user_edit"
    printf 'API_SET_ROLE_DEFERRED=%d\n' "$set_role"
    printf 'API_PENDING_ACTIVATION_SHARED=%d\n' "$shared"
    printf 'API_DEFERRED_FIELDS=%d\n' "$fields"
  } >> "$artifact"

  [ "$docs_exit" = "0" ] || return 1
  token_is "$artifact" DOCS_EXIT 0 || return 1
  token_is "$artifact" API_USER_EDIT_DEFERRED 1 || return 1
  token_is "$artifact" API_SET_ROLE_DEFERRED 1 || return 1
  token_is "$artifact" API_PENDING_ACTIVATION_SHARED 1 || return 1
  token_is "$artifact" API_DEFERRED_FIELDS 1 || return 1
  return 0
}

RC=0
for row in "${ROWS[@]}"; do
  if [ "$row" = "red" ]; then
    if run_red; then echo "RESULT: PASS (red)"; else echo "RESULT: FAIL (red)" >&2; RC=1; fi
    continue
  fi
  if "row_$row"; then
    echo "RESULT: PASS ($row)"
  else
    echo "RESULT: FAIL ($row)" >&2
    RC=1
  fi
done
exit "$RC"
