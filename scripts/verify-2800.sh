#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2800.sh — Evidence Contract executor for #2800.
#
# Usage: bash scripts/verify-2800.sh <r1|r2|r3|r4|r5> [<row> ...]
#
#   r1 → docs/evidence/2800/R1-invite-deferred.txt   POST /api/users 邀请分支（pending 账号）：
#        角色分配顺延（assign 0 / deferred_roles / 无 role_errors / 本地 pending）
#   r2 → docs/evidence/2800/R2-direct-and-regression.txt  直接激活对照（assign 1、不误顺延）
#        + 既有 4 个 CreateUser 用例回归（断言未改）
#   r3 → docs/evidence/2800/R3-redgreen.txt          base 树（git archive）跑 R1 用例必红 vs 修后必绿
#   r4 → docs/evidence/2800/R4-build.txt             go build ./... / go vet / gofmt / 编译冒烟
#   r5 → docs/evidence/2800/R5-docs.txt              api.md §10.18.1 契约（deferred_roles + pending 语义）
#
# Artifact first line (provenance):
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# Environment overrides: POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
#   POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_2800
#   TMPDIR (default: ${HOME}/.cache/gobuild-2800 — this host's /tmp is a small tmpfs with a
#   per-user quota, and worktrees may live under /tmp, so scratch must not land there)
#   RED_DIR (default: ${HOME}/.cache/red-2800 — base-tree checkout for r3, same reason)
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="685ba8ee199a2d7bafeee8eef0db13af9eac0c1e"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2800
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,22p' "${BASH_SOURCE[0]}"; exit 0 ;;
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
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-$ISSUE}"
export GOTMPDIR="${GOTMPDIR:-$TMPDIR}"
# r3 base-tree checkout lives outside the repo: the repo may sit on a quotad tmpfs.
RED_DIR="${RED_DIR:-$HOME/.cache/red-$ISSUE}"
mkdir -p "$EDIR" "$ROOT/tmp/evidence-$ISSUE" "$TMPDIR" "$RED_DIR" || exit 2

TEST_R1='^TestCreateUser2800_InviteDefersRoles$'
TEST_R2='^TestCreateUser2800_DirectActivationAssigns$'
TEST_REGRESSION='^(TestCreateUser2068_TechnicianMergedAndConflict|TestCreateUser2073_BioAllTypesAndDualWrite|TestCreateTechnician2679_UserAndProfileThenUsernameConflictNoHalfState|TestCreateUserOrphanMark_2364)$'
REGRESSION_CASES=4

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

# R1: invite branch (pending account) defers role assignment.
row_r1() {
  local artifact="$EDIR/R1-invite-deferred.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" CASE_INVITE_DEFERRED 1 || return 1
  token_is "$artifact" CASE_INVITE_REASON pending_activation || return 1
  token_is "$artifact" CASE_INVITE_TEMPLATE site_member || return 1
  token_is "$artifact" CASE_INVITE_USER_ID_MATCH 1 || return 1
  token_is "$artifact" CASE_INVITE_ASSIGN 0 || return 1
  token_is "$artifact" CASE_INVITE_ROLE_ERRORS 0 || return 1
  token_is "$artifact" CASE_INVITE_LOCAL_STATUS pending || return 1
  grep -q '^--- PASS: TestCreateUser2800_InviteDefersRoles ' "$log" || return 1
  return 0
}

# R2: direct activation still assigns exactly one template + the 4 legacy cases stay green.
row_r2() {
  local artifact="$EDIR/R2-direct-and-regression.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  local log_reg="$ROOT/tmp/evidence-$ISSUE/r2-regression.log"
  header "$artifact"

  ( cd backend && run_heavy go test ./handlers -run "$TEST_R2" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  ( cd backend && run_heavy go test ./handlers -run "$TEST_REGRESSION" -count=1 -v ) > "$log_reg" 2>&1
  local reg_rc=$?
  local reg_cases=0
  reg_cases="$(grep -cE '^--- PASS: (TestCreateUser2068_TechnicianMergedAndConflict|TestCreateUser2073_BioAllTypesAndDualWrite|TestCreateTechnician2679_UserAndProfileThenUsernameConflictNoHalfState|TestCreateUserOrphanMark_2364) ' "$log_reg" 2>/dev/null || echo 0)"
  # #2800 audit Finding 4: emit every matched case line so the artifact is
  # self-evident (a `tail -20` window hid 2 of the 4 `--- PASS` lines even though
  # REGRESSION_CASES is derived from the full log).
  { echo "--- legacy CreateUser regression (exit=$reg_rc)"
    grep -E '^--- (PASS|FAIL): (TestCreateUser2068_TechnicianMergedAndConflict|TestCreateUser2073_BioAllTypesAndDualWrite|TestCreateTechnician2679_UserAndProfileThenUsernameConflictNoHalfState|TestCreateUserOrphanMark_2364)( |$)' "$log_reg" 2>/dev/null || true
  } >> "$artifact"
  printf 'REGRESSION_EXIT=%d\nREGRESSION_CASES=%s\n' "$reg_rc" "$reg_cases" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  [ "$reg_rc" = "0" ] || return 1
  [ "$reg_cases" = "$REGRESSION_CASES" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" CASE_ACTIVE_ASSIGN 1 || return 1
  token_is "$artifact" CASE_ACTIVE_DEFERRED 0 || return 1
  token_is "$artifact" CASE_ACTIVE_ROLE_ERRORS 0 || return 1
  token_is "$artifact" CASE_ACTIVE_LOCAL_STATUS active || return 1
  token_is "$artifact" REGRESSION_CASES "$REGRESSION_CASES" || return 1
  token_is "$artifact" REGRESSION_EXIT 0 || return 1
  return 0
}

# R3: red-green — the R1 case must fail on the pre-fix tree.
row_r3() {
  local artifact="$EDIR/R3-redgreen.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r3.log"
  local red_dir="$RED_DIR"
  header "$artifact"
  local base_full
  base_full="$(git rev-parse "$BASE_REF")"
  printf 'BASE_REF=%s\n' "$base_full" >> "$artifact"
  [ "${#base_full}" = "40" ] || return 1

  rm -rf "$red_dir"; mkdir -p "$red_dir"
  git archive "$base_full" | tar -x -C "$red_dir" || return 1
  # The regression test file is the only thing taken from the fixed tree.
  cp backend/handlers/create_user_invite_deferred_2800_test.go "$red_dir/backend/handlers/" || return 1

  local red_rc green_rc
  ( cd "$red_dir/backend" && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log.red" 2>&1
  red_rc=$?
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log.green" 2>&1
  green_rc=$?

  local red_assign red_role
  red_assign="$(sed -n 's/.*CASE_INVITE_ASSIGN=\([0-9][0-9]*\).*/\1/p' "$log.red" | head -1)"
  red_role="$(sed -n 's/.*CASE_INVITE_ROLE_ERRORS=\([0-9][0-9]*\).*/\1/p' "$log.red" | head -1)"
  local green_assign green_deferred
  green_assign="$(sed -n 's/.*CASE_INVITE_ASSIGN=\([0-9][0-9]*\).*/\1/p' "$log.green" | head -1)"
  green_deferred="$(sed -n 's/.*CASE_INVITE_DEFERRED=\([0-9][0-9]*\).*/\1/p' "$log.green" | head -1)"

  { echo "--- pre-fix tree ($base_full) run (exit=$red_rc)"; tail -30 "$log.red";
    echo "--- fixed tree run (exit=$green_rc)"; tail -20 "$log.green"; } >> "$artifact"
  printf 'RED_EXIT=%d\nRED_INVITE_ASSIGN=%s\nRED_INVITE_ROLE_ERRORS=%s\nGREEN_EXIT=%d\nGREEN_INVITE_ASSIGN=%s\nGREEN_INVITE_DEFERRED=%s\n' \
    "$red_rc" "${red_assign:-none}" "${red_role:-none}" "$green_rc" "${green_assign:-none}" "${green_deferred:-none}" >> "$artifact"

  [ "$red_rc" != "0" ] || return 1
  [ "$green_rc" = "0" ] || return 1
  token_is "$artifact" RED_EXIT 1 || return 1
  token_is "$artifact" RED_INVITE_ASSIGN 1 || return 1
  token_is "$artifact" RED_INVITE_ROLE_ERRORS 1 || return 1
  token_is "$artifact" GREEN_EXIT 0 || return 1
  token_is "$artifact" GREEN_INVITE_ASSIGN 0 || return 1
  rm -rf "$red_dir"
  return 0
}

# R4: build / vet / gofmt / compile smoke.
row_r4() {
  local artifact="$EDIR/R4-build.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  header "$artifact"
  local build_rc vet_rc smoke_rc gofmt_diff
  ( cd backend && run_heavy go build ./... ) > "$log.build" 2>&1
  build_rc=$?
  ( cd backend && run_heavy go vet ./handlers ./services ) > "$log.vet" 2>&1
  vet_rc=$?
  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$log.smoke" 2>&1
  smoke_rc=$?
  gofmt_diff="$(gofmt -l backend/handlers backend/services 2>/dev/null | wc -l | tr -d ' ')"

  { echo "--- go build ./... (exit=$build_rc)"; tail -5 "$log.build";
    echo "--- go vet ./handlers ./services (exit=$vet_rc)"; tail -5 "$log.vet";
    echo "--- go test ./... -run '^$' (exit=$smoke_rc)"; tail -5 "$log.smoke";
    echo "--- gofmt -l (differing files=$gofmt_diff)"; } >> "$artifact"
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

# R5: api.md contract for the new response field + pending semantics.
row_r5() {
  local artifact="$EDIR/R5-docs.txt"
  local api_doc="docs/spec/api/api.md"
  header "$artifact"

  local deferred pending real_only endpoint
  deferred=0; pending=0; real_only=0; endpoint=0
  grep -Fq 'deferred_roles' "$api_doc" && deferred=1
  grep -Fq '邀请模式（无 `password`、无 `auto_generate`、有 `email`）创建的是 **pending** 账号' "$api_doc" && pending=1
  grep -Fq '`role_errors` **只保留真实失败**' "$api_doc" && real_only=1
  grep -Fq '**接口**: `POST /api/users`' "$api_doc" && endpoint=1

  local docs_exit=0
  [ "$deferred" = "1" ] && [ "$pending" = "1" ] && [ "$real_only" = "1" ] && [ "$endpoint" = "1" ] || docs_exit=1

  {
    printf 'DOCS_EXIT=%d\n' "$docs_exit"
    printf 'API_DEFERRED_ROLES=%d\n' "$deferred"
    printf 'API_PENDING_SEMANTICS=%d\n' "$pending"
    printf 'API_ROLE_ERRORS_REAL_ONLY=%d\n' "$real_only"
    printf 'API_ENDPOINT_POST_USERS=%d\n' "$endpoint"
  } >> "$artifact"

  [ "$docs_exit" = "0" ] || return 1
  token_is "$artifact" DOCS_EXIT 0 || return 1
  [ "$pending" = "1" ] || return 1
  [ "$real_only" = "1" ] || return 1
  [ "$endpoint" = "1" ] || return 1
  token_is "$artifact" API_DEFERRED_ROLES 1 || return 1
  token_is "$artifact" API_PENDING_SEMANTICS 1 || return 1
  token_is "$artifact" API_ROLE_ERRORS_REAL_ONLY 1 || return 1
  token_is "$artifact" API_ENDPOINT_POST_USERS 1 || return 1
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
