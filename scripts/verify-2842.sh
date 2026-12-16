#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2842.sh — Evidence Contract executor for #2842.
#
# Usage: bash scripts/verify-2842.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]
#
#   r1 → docs/evidence/2842/R1-pending-deferred.txt   POST /api/merchant/sites 邀请分支（pending 负责人）：
#        角色分配顺延（assign 0 / template 0 / deferred_roles / 无 role_errors / 本地 pending）
#   r2 → docs/evidence/2842/R2-active-and-regression.txt  直接激活对照（assign 1、不误顺延）
#        + 既有 CreateSite/UpdateSite 用例回归（断言未改）
#   r3 → docs/evidence/2842/R3-redgreen.txt          base 树（git archive）跑 R1 用例必红 vs 修后必绿
#   r4 → docs/evidence/2842/R4-role-errors.txt       active + assign 连续 3 次 500 → role_errors 透出
#   r5 → docs/evidence/2842/R5-manager-id-pending.txt manager_id 路径 + pending → deferred.user_id = manager_id
#   r6 → docs/evidence/2842/R6-build.txt             go build ./... / go vet / gofmt / 编译冒烟
#   r7 → docs/evidence/2842/R7-docs.txt              api.md §4.5.1 契约（deferred_roles/role_errors + pending 语义）
#
# Artifact first line (provenance):
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# Environment overrides: POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
#   POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_DB=tuneloop_test_2842
#   TMPDIR (default: ${HOME}/.cache/gobuild-2842 — this host's /tmp is a small tmpfs with a
#   per-user quota, and worktrees may live under /tmp, so scratch must not land there)
#   RED_DIR (default: ${HOME}/.cache/red-2842 — base-tree checkout for r3, same reason)
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="b8fed8322b88f05e0d706e226d5981a8022f61c4"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2842
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,24p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-7]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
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

TEST_R1='^TestCreateSite2842_PendingAdminDefersRoleTemplate$'
TEST_R2='^TestCreateSite2842_ActiveAdminAssigns$'
TEST_R4='^TestCreateSite2842_ActiveAssignFailureSurfacesRoleErrors$'
TEST_R5='^TestCreateSite2842_ManagerIDPendingDefersWithLocalID$'
# Existing site-creation/update suites kept as regression guardrails (assertions untouched, D7).
TEST_REGRESSION='^(TestCreateSiteCross|TestCreateSiteDuplicate|TestCreateSiteEmpty|TestCreateSiteIAM|TestCreateSiteNormalized|TestCreateSiteStaff|TestCreateSite_|TestUpdateSite|TestNormalizeSiteName2477)'
REGRESSION_MIN=20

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
  printf '\n# tree=%s\nGENERATED_AT_HEAD=%s\nFIX_REF=%s\n' "$(git rev-parse HEAD)" "$(git rev-parse HEAD)" "$COMMIT" >> "$artifact"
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

# R1: invite branch (pending admin) defers role assignment.
row_r1() {
  local artifact="$EDIR/R1-pending-deferred.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" CASE_PENDING_STATUS 201 || return 1
  token_is "$artifact" CASE_PENDING_ASSIGN 0 || return 1
  token_is "$artifact" CASE_PENDING_TEMPLATE_CALLS 0 || return 1
  token_is "$artifact" CASE_PENDING_DEFERRED 1 || return 1
  token_is "$artifact" CASE_PENDING_DEFERRED_CODE site_admin || return 1
  token_is "$artifact" CASE_PENDING_DEFERRED_REASON pending_activation || return 1
  token_is "$artifact" CASE_PENDING_DEFERRED_USER local || return 1
  token_is "$artifact" CASE_PENDING_LOCAL_STATUS pending || return 1
  token_is "$artifact" CASE_PENDING_ROLE_ERRORS 0 || return 1
  token_is "$artifact" CASE_PENDING_WARN 1 || return 1
  token_is "$artifact" CASE_PENDING_RETRY_LOGS 0 || return 1
  grep -q '^--- PASS: TestCreateSite2842_PendingAdminDefersRoleTemplate ' "$log" || return 1
  return 0
}

# R2: already-active admin keeps the normal assign path + legacy suites stay green.
row_r2() {
  local artifact="$EDIR/R2-active-and-regression.txt"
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
  local reg_cases reg_fails
  reg_cases="$(grep -cE '^--- PASS: ' "$log_reg" 2>/dev/null || true)"
  reg_fails="$(grep -cE '^--- FAIL: ' "$log_reg" 2>/dev/null || true)"
  reg_cases="${reg_cases:-0}"; reg_fails="${reg_fails:-0}"
  { echo "--- legacy CreateSite/UpdateSite regression (exit=$reg_rc)"
    grep -E '^--- (PASS|FAIL): ' "$log_reg" 2>/dev/null || true
  } >> "$artifact"
  local reg_ok=0
  if [ "$reg_rc" = "0" ] && [ "$reg_fails" = "0" ] && [ "$reg_cases" -ge "$REGRESSION_MIN" ]; then
    reg_ok=1
  fi
  printf 'REGRESSION_EXIT=%d\nREGRESSION_CASES=%s\nREGRESSION_FAILS=%s\nREGRESSION_OK=%s\n' \
    "$reg_rc" "$reg_cases" "$reg_fails" "$reg_ok" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  [ "$reg_rc" = "0" ] || return 1
  token_is "$artifact" CASE_ACTIVE_STATUS 201 || return 1
  token_is "$artifact" CASE_ACTIVE_ASSIGN 1 || return 1
  token_is "$artifact" CASE_ACTIVE_TEMPLATE_CODE site_admin || return 1
  token_is "$artifact" CASE_ACTIVE_DEFERRED 0 || return 1
  token_is "$artifact" CASE_ACTIVE_LOCAL_STATUS active || return 1
  token_is "$artifact" CASE_ACTIVE_ROLE_ERRORS 0 || return 1
  token_is "$artifact" REGRESSION_EXIT 0 || return 1
  token_is "$artifact" REGRESSION_OK 1 || return 1
  token_is "$artifact" REGRESSION_FAILS 0 || return 1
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
  cp backend/handlers/site_create_deferred_roles_2842_test.go "$red_dir/backend/handlers/" || return 1

  local red_rc green_rc
  ( cd "$red_dir/backend" && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log.red" 2>&1
  red_rc=$?
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log.green" 2>&1
  green_rc=$?

  local red_deferred green_deferred
  red_deferred="$(sed -n 's/.*CASE_PENDING_DEFERRED=\([0-9][0-9]*\).*/\1/p' "$log.red" | head -1)"
  green_deferred="$(sed -n 's/.*CASE_PENDING_DEFERRED=\([0-9][0-9]*\).*/\1/p' "$log.green" | head -1)"

  { echo "--- pre-fix tree ($base_full) run (exit=$red_rc)"; tail -40 "$log.red";
    echo "--- fixed tree run (exit=$green_rc)"; tail -20 "$log.green"; } >> "$artifact"
  printf 'RED_EXIT=%d\nRED_CASE_PENDING_DEFERRED=%s\nGREEN_EXIT=%d\nGREEN_CASE_PENDING_DEFERRED=%s\n' \
    "$red_rc" "${red_deferred:-none}" "$green_rc" "${green_deferred:-none}" >> "$artifact"

  [ "$red_rc" != "0" ] || return 1
  [ "$green_rc" = "0" ] || return 1
  token_is "$artifact" RED_CASE_PENDING_DEFERRED 0 || return 1
  token_is "$artifact" GREEN_EXIT 0 || return 1
  token_is "$artifact" GREEN_CASE_PENDING_DEFERRED 1 || return 1
  rm -rf "$red_dir"
  return 0
}

# R4: real assign failure (non-pending) surfaces role_errors instead of a log.
row_r4() {
  local artifact="$EDIR/R4-role-errors.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R4" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" CASE_FAIL_STATUS 201 || return 1
  token_is "$artifact" CASE_FAIL_ASSIGN 3 || return 1
  token_is "$artifact" CASE_FAIL_ROLE_ERRORS 1 || return 1
  token_is "$artifact" CASE_FAIL_ROLE_ERROR_CODE site_admin || return 1
  token_is "$artifact" CASE_FAIL_ROLE_ERROR_NONEMPTY 1 || return 1
  token_is "$artifact" CASE_FAIL_DEFERRED 0 || return 1
  return 0
}

# R5: manager_id path — deferred user_id must be the local users.id.
row_r5() {
  local artifact="$EDIR/R5-manager-id-pending.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r5.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R5" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" CASE_MID_STATUS 201 || return 1
  token_is "$artifact" CASE_MID_ASSIGN 0 || return 1
  token_is "$artifact" CASE_MID_DEFERRED_USER manager_id || return 1
  token_is "$artifact" CASE_MID_LOCAL_STATUS pending || return 1
  token_is "$artifact" CASE_MID_ROLE_ERRORS 0 || return 1
  return 0
}

# R6: build / vet / gofmt / compile smoke.
row_r6() {
  local artifact="$EDIR/R6-build.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r6.log"
  header "$artifact"
  local build_rc vet_rc smoke_rc gofmt_dirty
  ( cd backend && run_heavy go build ./... ) > "$log.build" 2>&1
  build_rc=$?
  ( cd backend && run_heavy go vet ./handlers ) > "$log.vet" 2>&1
  vet_rc=$?
  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$log.smoke" 2>&1
  smoke_rc=$?
  gofmt_dirty="$(gofmt -l backend/handlers 2>/dev/null | wc -l | tr -d ' ')"

  { echo "--- go build ./... (exit=$build_rc)"; tail -5 "$log.build";
    echo "--- go vet ./handlers (exit=$vet_rc)"; tail -5 "$log.vet";
    echo "--- go test ./... -run '^$' (exit=$smoke_rc)"; tail -5 "$log.smoke";
    echo "--- gofmt -l backend/handlers (differing files=$gofmt_dirty)"; } >> "$artifact"
  printf 'GO_BUILD_EXIT=%d\nGO_VET_EXIT=%d\nGOFMT_DIRTY=%s\nCOMPILE_SMOKE_EXIT=%d\n' \
    "$build_rc" "$vet_rc" "$gofmt_dirty" "$smoke_rc" >> "$artifact"

  [ "$build_rc" = "0" ] || return 1
  [ "$vet_rc" = "0" ] || return 1
  [ "$smoke_rc" = "0" ] || return 1
  [ "$gofmt_dirty" = "0" ] || return 1
  token_is "$artifact" GO_BUILD_EXIT 0 || return 1
  token_is "$artifact" GO_VET_EXIT 0 || return 1
  token_is "$artifact" GOFMT_DIRTY 0 || return 1
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || return 1
  return 0
}

# R7: api.md §4.5.1 contract for the new response fields + pending semantics.
row_r7() {
  local artifact="$EDIR/R7-docs.txt"
  local api_doc="docs/spec/api/api.md"
  local section="$ROOT/tmp/evidence-$ISSUE/api-md-4.5.1.txt"
  header "$artifact"

  awk '/^#### 4\.5\.1 创建网点/{f=1} /^#### 4\.5\.2/{f=0} f' "$api_doc" > "$section" 2>/dev/null || true

  local deferred role_errors pending_local response_shape pending_not_errors
  deferred=0; role_errors=0; pending_local=0; response_shape=0; pending_not_errors=0
  grep -Fq 'deferred_roles[]' "$section" && deferred=1
  grep -Fq 'role_errors[]' "$section" && role_errors=1
  grep -Fq '本地 `users.status` 取 IAM 真值（邀请 ⇒ pending）' "$section" && pending_local=1
  if grep -Fq '"iam_org_id"' "$section" && grep -Fq '"iam_admin_id"' "$section" \
     && ! grep -Fq '"site_id"' "$section"; then
    response_shape=1
  fi
  grep -Fq '**pending 不入 `role_errors`**' "$section" && pending_not_errors=1

  local docs_exit=0
  [ "$deferred" = "1" ] && [ "$role_errors" = "1" ] && [ "$pending_local" = "1" ] \
    && [ "$response_shape" = "1" ] && [ "$pending_not_errors" = "1" ] || docs_exit=1

  {
    printf 'DOCS_EXIT=%d\n' "$docs_exit"
    printf 'API_SITE_DEFERRED_ROLES=%d\n' "$deferred"
    printf 'API_SITE_ROLE_ERRORS=%d\n' "$role_errors"
    printf 'API_SITE_PENDING_LOCAL_STATUS=%d\n' "$pending_local"
    printf 'API_SITE_RESPONSE_SHAPE=%d\n' "$response_shape"
    printf 'API_SITE_PENDING_NOT_IN_ROLE_ERRORS=%d\n' "$pending_not_errors"
    echo "--- §4.5.1 excerpt (matched section)"
    cat "$section"
  } >> "$artifact"

  [ "$docs_exit" = "0" ] || return 1
  token_is "$artifact" DOCS_EXIT 0 || return 1
  token_is "$artifact" API_SITE_DEFERRED_ROLES 1 || return 1
  token_is "$artifact" API_SITE_ROLE_ERRORS 1 || return 1
  token_is "$artifact" API_SITE_PENDING_LOCAL_STATUS 1 || return 1
  token_is "$artifact" API_SITE_RESPONSE_SHAPE 1 || return 1
  token_is "$artifact" API_SITE_PENDING_NOT_IN_ROLE_ERRORS 1 || return 1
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
