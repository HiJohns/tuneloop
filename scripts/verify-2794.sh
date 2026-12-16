#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2794.sh — Evidence Contract executor for #2794.
#
# Usage: bash scripts/verify-2794.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]
#
#   r1 → docs/evidence/2794/R1-iam-relations-parse.txt   IAM details → relations
#        (functional_roles 三形态 / 嵌套位置 / 404 / 500 不降级空集合)
#   r2 → docs/evidence/2794/R2-grant-migrate.txt          IAM 授权 → 迁移 + roles 镜像
#   r3 → docs/evidence/2794/R3-no-grant-skip.txt          IAM 未授权 → 不迁移（本地不高于 IAM）
#   r4 → docs/evidence/2794/R4-site-variant.txt           网点变体（按 sites.org_id 判定 / 站点行缺失）
#   r5 → docs/evidence/2794/R5-audit-idempotency.txt      ACCOUNT_MERGE 顺序重放 + 并发双入口
#   r6 → docs/evidence/2794/R6-regression-build.txt       build / vet / 编译冒烟 / 既有 9 用例 / 扫描门禁
#   r7 → docs/evidence/2794/R7-role-write-sites.txt       镜像写点登记（复用 verify-2647.sh _gate）
#   r8 → docs/evidence/2794/R8-docs.txt                   三份文档口径
#
# Artifact first line (provenance):
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# Environment overrides: POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
#   POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_2794
#   FIX_REF=<sha> 覆盖 fix 锚点（默认取 `fix(issue-2794)` 提交）
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="78370e2200df6c95d5b561b1f19d1cf2d90b3539"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2794
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,24p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-8]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
FIX_REF="${FIX_REF:-}"
if [ -z "$FIX_REF" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
[ -n "$FIX_REF" ] || FIX_REF="$(git rev-parse HEAD)"
COMMIT="$(git rev-parse "$FIX_REF")"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
HEAD_SHA="$(git rev-parse HEAD)"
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
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild-$ISSUE}"
mkdir -p "$EDIR" "$ROOT/tmp/evidence-$ISSUE" "$TMPDIR"

TEST_R1='^TestGetUserRelationsParse2794$'
TEST_R2='^TestAccountMergeMirrorFollowsIAM_2794$/^grant_present$'
TEST_R3='^TestAccountMergeMirrorFollowsIAM_2794$/^grant_absent$'
TEST_R4='^TestAccountMergeSiteVariant_2794$'
TEST_R5='^TestAccountMergeAuditIdempotent(_2794|Concurrent_2794)$'
TEST_R6='TestAccountMerge(ReconcilesCache|SiteMemberReconcile|WritesAudit|AuditAttribution|ClosesLocalTodo)_2567|TestMigrateMergedAccountLocal_2445|TestBindMergeFlow_2445|TestListStaffHidesObsolete_2567|TestPersonnelMerchantViewHidesObsolete_2567'
EXPECTED_REGRESSION_CASES=9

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
  {
    printf '\nGENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
    printf 'FIX_REF=%s\n\n' "$COMMIT"
  } >> "$artifact"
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

# run_go_test <log> <pkg> <run-regex> — heavy-locked, verbose, exit code returned.
run_go_test() {
  local log="$1" pkg="$2" pattern="$3" rc
  ( cd backend && run_heavy go test "$pkg" -run "$pattern" -count=1 -v ) > "$log" 2>&1
  rc=$?
  return "$rc"
}

# row_r1: IAM detail → relations (three wire shapes + tolerated nesting + failures).
row_r1() {
  local artifact="$EDIR/R1-iam-relations-parse.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  local rc
  run_go_test "$log" ./services "$TEST_R1"
  rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" REL_PARSE_TEXT 1 || return 1
  token_is "$artifact" REL_PARSE_ARRAY 1 || return 1
  token_is "$artifact" REL_PARSE_EMPTY_OK 1 || return 1
  token_is "$artifact" REL_PARSE_NESTED 1 || return 1
  token_is "$artifact" REL_404_IS_NOT_FOUND 1 || return 1
  token_is "$artifact" REL_500_ERROR 1 || return 1
  token_is "$artifact" REL_EMPTY_ON_ERROR 0 || return 1
  grep -q '^--- PASS: TestGetUserRelationsParse2794 ' "$log" || return 1
  return 0
}

# row_r2: IAM grant → rows follow the merge and users.roles mirrors IAM.
row_r2() {
  local artifact="$EDIR/R2-grant-migrate.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"
  local rc
  run_go_test "$log" ./handlers "$TEST_R2"
  rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" MIGRATED_ROWS 1 || return 1
  token_is "$artifact" Y_MERCHANT_ROWS 1 || return 1
  token_is "$artifact" Y_ROLE merchant_staff || return 1
  token_is "$artifact" Y_ROLES_HAS_MERCHANT_STAFF 1 || return 1
  token_is "$artifact" Y_TENANT_MATCH 1 || return 1
  token_is "$artifact" X_STATUS obsolete || return 1
  token_is "$artifact" AUDIT_ROWS 1 || return 1
  token_is "$artifact" AUDIT_STAFF_TRANSFER migrated || return 1
  grep -q '^    --- PASS: TestAccountMergeMirrorFollowsIAM_2794/grant_present ' "$log" || return 1
  return 0
}

# row_r3: IAM grants nothing → no migration, local cache never above IAM.
row_r3() {
  local artifact="$EDIR/R3-no-grant-skip.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r3.log"
  header "$artifact"
  local rc
  run_go_test "$log" ./handlers "$TEST_R3"
  rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" Y_MERCHANT_ROWS_ZERO 1 || return 1
  token_is "$artifact" X_MERCHANT_ROWS_KEPT 1 || return 1
  token_is "$artifact" Y_ROLE USER || return 1
  token_is "$artifact" Y_ROLES_EMPTY 1 || return 1
  token_is "$artifact" Y_TENANT_ZERO 1 || return 1
  token_is "$artifact" AUDIT_ROWS 1 || return 1
  token_is "$artifact" AUDIT_STAFF_TRANSFER skipped_no_iam_grant || return 1
  token_is "$artifact" AUDIT_STAFF_ROWS_SKIPPED 1 || return 1
  grep -q '^    --- PASS: TestAccountMergeMirrorFollowsIAM_2794/grant_absent ' "$log" || return 1
  return 0
}

# row_r4: site variant judged on sites.org_id (+ missing site row fails closed).
row_r4() {
  local artifact="$EDIR/R4-site-variant.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  header "$artifact"
  local rc
  run_go_test "$log" ./handlers "$TEST_R4"
  rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" GRANTED_MIGRATED 1 || return 1
  token_is "$artifact" GRANTED_Y_ROLE site_member || return 1
  token_is "$artifact" GRANTED_ROLES_HAS_REPAIR_TECH 1 || return 1
  token_is "$artifact" UNGRANTED_MIGRATED 0 || return 1
  token_is "$artifact" UNGRANTED_Y_SITE_ROWS 0 || return 1
  token_is "$artifact" MISSING_SITE_MIGRATED 0 || return 1
  for sub in granted ungranted missing_site_row; do
    grep -q "^    --- PASS: TestAccountMergeSiteVariant_2794/$sub " "$log" || return 1
  done
  return 0
}

# row_r5: ACCOUNT_MERGE is single-writer under replay and concurrency.
row_r5() {
  local artifact="$EDIR/R5-audit-idempotency.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r5.log"
  header "$artifact"
  local rc
  run_go_test "$log" ./handlers "$TEST_R5"
  rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" SEQ_AUDIT_ROWS 1 || return 1
  token_is "$artifact" SEQ_MEMBERSHIP_ROWS 1 || return 1
  token_is "$artifact" CONC_AUDIT_ROWS 1 || return 1
  token_is "$artifact" CONC_MEMBERSHIP_ROWS 1 || return 1
  token_is "$artifact" CONC_CALLS_OK 2 || return 1
  token_is "$artifact" REPLAY_NO_ERROR 1 || return 1
  grep -q '^--- PASS: TestAccountMergeAuditIdempotent_2794 ' "$log" || return 1
  grep -q '^--- PASS: TestAccountMergeAuditIdempotentConcurrent_2794 ' "$log" || return 1
  return 0
}

# row_r6: build / vet / compile smoke / existing 9 cases / gofmt / write-site gate.
row_r6() {
  local artifact="$EDIR/R6-regression-build.txt"
  local work="$ROOT/tmp/evidence-$ISSUE"
  local log="$work/r6.log"
  header "$artifact"

  local build_rc vet_rc smoke_rc regression_rc gate_rc
  ( cd backend && run_heavy go build ./... ) > "$log.build" 2>&1
  build_rc=$?
  ( cd backend && run_heavy go vet ./handlers ) > "$log.vet" 2>&1
  vet_rc=$?
  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$log.smoke" 2>&1
  smoke_rc=$?
  run_go_test "$log.regression" ./handlers "$TEST_R6"
  regression_rc=$?

  local regression_cases gofmt_diff gate_log
  regression_cases="$(grep -c '^--- PASS: Test' "$log.regression" || true)"
  gofmt_diff="$(gofmt -l backend/handlers backend/services 2>/dev/null | wc -l | tr -d ' ')"
  gate_log="$work/r6-gate.txt"
  bash scripts/verify-2647.sh _gate "$ROOT" backend/handlers > "$gate_log" 2>&1
  gate_rc=$?

  local gofmt_clean=0
  [ "$gofmt_diff" = "0" ] && gofmt_clean=1

  {
    echo "--- go build ./... (exit=$build_rc)"; tail -5 "$log.build"
    echo "--- go vet ./handlers (exit=$vet_rc)"; tail -5 "$log.vet"
    echo "--- go test ./... -run '^\$' compile smoke (exit=$smoke_rc)"; tail -5 "$log.smoke"
    echo "--- regression (exit=$regression_rc, cases=$regression_cases)"
    grep -E '^--- (PASS|FAIL): Test' "$log.regression"
    echo "--- gofmt -l backend/handlers backend/services (differing files=$gofmt_diff)"
    gofmt -l backend/handlers backend/services 2>/dev/null
    echo "--- role/write-site gate (exit=$gate_rc)"
    grep -E '^(WRITE_SITES_|ROLE_SITES_|ROLE_SITE_SAME_SOURCE=|NO_MIRROR_REGISTRY_|UNRESOLVED_TARGET=|ASSERT_FAIL)' "$gate_log"
  } >> "$artifact"

  {
    printf 'BUILD_EXIT=%d\n' "$build_rc"
    printf 'VET_EXIT=%d\n' "$vet_rc"
    printf 'COMPILE_SMOKE_EXIT=%d\n' "$smoke_rc"
    printf 'REGRESSION_EXIT=%d\n' "$regression_rc"
    printf 'REGRESSION_CASES=%s\n' "$regression_cases"
    printf 'GOFMT_CLEAN=%d\n' "$gofmt_clean"
    printf 'ROLE_REGISTRY_GATE_EXIT=%d\n' "$gate_rc"
  } >> "$artifact"

  [ "$build_rc" = "0" ] || return 1
  [ "$vet_rc" = "0" ] || return 1
  [ "$smoke_rc" = "0" ] || return 1
  [ "$regression_rc" = "0" ] || return 1
  [ "$regression_cases" = "$EXPECTED_REGRESSION_CASES" ] || return 1
  [ "$gofmt_clean" = "1" ] || return 1
  [ "$gate_rc" = "0" ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" VET_EXIT 0 || return 1
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || return 1
  token_is "$artifact" REGRESSION_EXIT 0 || return 1
  token_is "$artifact" REGRESSION_CASES "$EXPECTED_REGRESSION_CASES" || return 1
  token_is "$artifact" GOFMT_CLEAN 1 || return 1
  token_is "$artifact" ROLE_REGISTRY_GATE_EXIT 0 || return 1
  return 0
}

# row_r7: the users.roles mirror write site is registered; nothing else moved.
# Judgment is owned by verify-2647.sh _gate — this row never re-implements it.
row_r7() {
  local artifact="$EDIR/R7-role-write-sites.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r7.log"
  header "$artifact"
  local rc
  bash scripts/verify-2647.sh _gate "$ROOT" backend/handlers "$artifact" > "$log" 2>&1
  rc=$?
  cat "$log" >> "$artifact"
  printf 'GATE_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GATE_EXIT 0 || return 1
  token_is "$artifact" WRITE_SITES_ENUM 9 || return 1
  token_is "$artifact" WRITE_SITES_UNREGISTERED 0 || return 1
  token_is "$artifact" WRITE_SITES_STALE 0 || return 1
  token_is "$artifact" ROLE_SITES_ENUM 9 || return 1
  token_is "$artifact" ROLE_SITES_UNREGISTERED 0 || return 1
  token_is "$artifact" ROLE_SITES_STALE 0 || return 1
  token_is "$artifact" ROLE_SITE_SAME_SOURCE 8 || return 1
  token_is "$artifact" NO_MIRROR_REGISTRY_CONFLICT 0 || return 1
  token_is "$artifact" NO_MIRROR_REGISTRY_NO_REASON 0 || return 1
  token_is "$artifact" UNRESOLVED_TARGET 0 || return 1
  grep -q '^SITE backend/handlers/account_merge.go:' "$log" || return 1
  return 0
}

# row_r8: the three documents state the new contract.
row_r8() {
  local artifact="$EDIR/R8-docs.txt"
  local api_doc="docs/spec/api/api.md"
  local notes_doc="docs/topics/iam/iam-notes.md"
  local org_doc="docs/cases/organization.md"
  header "$artifact"

  local api_authority=0 api_audit=0 api_mirror=0 notes_conflict=0 org_rule=0 no_local_above=0 cross_ref=0

  grep -Fq 'IAMClient.GetUserRelations' "$api_doc" && api_authority=1
  grep -Fq '状态 CAS' "$api_doc" && api_audit=1
  if grep -Fq 'users.roles' "$api_doc" && grep -Fq 'services.DeriveRoles' "$api_doc"; then
    api_mirror=1
  fi
  grep -Fq '同 org 冲突合并（#2794 口径）' "$notes_doc" && notes_conflict=1
  grep -Fq '角色规则（#2794，跨仓）' "$org_doc" && org_rule=1
  if grep -Fq '本地不得高于 IAM' "$api_doc" \
     && grep -Fq '本地不得高于 IAM' "$notes_doc" \
     && grep -Fq '不得高于 IAM' "$org_doc"; then
    no_local_above=1
  fi
  if grep -Fq 'beaconiam#522' "$api_doc" \
     && grep -Fq 'beaconiam#522' "$notes_doc" \
     && grep -Fq 'beaconiam#522' "$org_doc"; then
    cross_ref=1
  fi

  {
    printf 'API_MERGE_IAM_AUTHORITY=%d\n' "$api_authority"
    printf 'API_AUDIT_IDEMPOTENT=%d\n' "$api_audit"
    printf 'API_ROLES_MIRROR_SOURCE=%d\n' "$api_mirror"
    printf 'IAM_NOTES_CONFLICT_RULE=%d\n' "$notes_conflict"
    printf 'ORG_MERGE_ROLE_RULE=%d\n' "$org_rule"
    printf 'NO_LOCAL_ABOVE_IAM=%d\n' "$no_local_above"
    printf 'CROSS_REPO_REF=%d\n' "$cross_ref"
  } >> "$artifact"

  local docs_rc=0
  [ "$api_authority$api_audit$api_mirror$notes_conflict$org_rule$no_local_above$cross_ref" = "1111111" ] || docs_rc=1
  printf 'DOCS_EXIT=%d\n' "$docs_rc" >> "$artifact"

  [ "$docs_rc" = "0" ] || return 1
  token_is "$artifact" DOCS_EXIT 0 || return 1
  token_is "$artifact" API_MERGE_IAM_AUTHORITY 1 || return 1
  token_is "$artifact" API_AUDIT_IDEMPOTENT 1 || return 1
  token_is "$artifact" API_ROLES_MIRROR_SOURCE 1 || return 1
  token_is "$artifact" IAM_NOTES_CONFLICT_RULE 1 || return 1
  token_is "$artifact" ORG_MERGE_ROLE_RULE 1 || return 1
  token_is "$artifact" NO_LOCAL_ABOVE_IAM 1 || return 1
  token_is "$artifact" CROSS_REPO_REF 1 || return 1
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
