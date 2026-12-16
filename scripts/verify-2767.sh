#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2767.sh — Evidence Contract executor for #2767.
#
# Usage: bash scripts/verify-2767.sh <r1|r2|r3|r4|r5|r6> [<row> ...]
#
#   r1 → docs/evidence/2767/R1-platform-sync.txt   平台身份同步：跨租户只读跳过、行不变
#   r2 → docs/evidence/2767/R2-merchant-sync.txt   商户身份同步：最深关系命中 + 租户不变
#   r3 → docs/evidence/2767/R3-shadow-user.txt     新建 shadow 用户按派生租户/组织
#   r4 → docs/evidence/2767/R4-static.txt          静态口径：调用者 tenant 不再写入
#   r5 → docs/evidence/2767/R5-build.txt           build / gofmt / 编译冒烟
#   r6 → docs/evidence/2767/R6-docs.txt            契约文档（派生 + 跳过原因 + 后代闭包）
#
# Artifact first line (provenance):
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# Environment overrides: FIX_REF=<sha>, POSTGRES_HOST/PORT/USER/PASSWORD,
#   TUNELOOP_TEST_DB (default tuneloop_test_2767), TMPDIR/GOCACHE.
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="70a7d27f6232b9450ecef30850369e5eb08176fb"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2767
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,18p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-6]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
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

TEST_R1='^TestIAMSyncPlatformScope_2767$'
TEST_R2='^TestIAMSyncMerchantScope_2767$'
TEST_R3='^TestIAMSyncShadowUser_2767$'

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
  printf '\nGENERATED_AT_HEAD=%s\nFIX_REF=%s\n\n' "$HEAD_SHA" "$COMMIT" >> "$artifact"
}

extract_tokens() {
  grep -E '[A-Z][A-Za-z0-9_]+=' "$1" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { grep -Eq "^$2=$3$" "$1"; }

run_go_test() { # <log> <pkg> <regex>
  local log="$1" pkg="$2" pattern="$3" rc
  ( cd backend && run_heavy go test "$pkg" -run "$pattern" -count=1 -v ) > "$log" 2>&1
  rc=$?
  return "$rc"
}

row_test() { # <row-id> <artifact-name> <test-regex> <test-name> <tokens...>
  local row="$1" name="$2" pattern="$3" test_name="$4"
  shift 4
  local artifact="$EDIR/$name" log="$ROOT/tmp/evidence-$ISSUE/$row.log"
  header "$artifact"
  local rc
  run_go_test "$log" ./handlers "$pattern"
  rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"
  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  local tok
  for tok in "$@"; do
    local key="${tok%%=*}" want="${tok#*=}"
    token_is "$artifact" "$key" "$want" || return 1
  done
  grep -q "^--- PASS: $test_name " "$log" || return 1
  return 0
}

row_r1() {
  row_test r1 "R1-platform-sync.txt" "$TEST_R1" TestIAMSyncPlatformScope_2767 \
    PLAT_MERCHANT_SKIPPED=3 PLAT_REASON_OUT_OF_TENANT=3 \
    PLAT_TENANT_UNCHANGED=1 PLAT_ORG_UNCHANGED=1 PLAT_OWN_UPDATED=1
}

row_r2() {
  row_test r2 "R2-merchant-sync.txt" "$TEST_R2" TestIAMSyncMerchantScope_2767 \
    MERCHANT_DEEPEST_ORG=siteA1 MERCHANT_TENANT_UNCHANGED=1 \
    MERCHANT_SIBLING_SKIPPED=1 MERCHANT_ROLE_DERIVED=site_admin
}

row_r3() {
  row_test r3 "R3-shadow-user.txt" "$TEST_R3" TestIAMSyncShadowUser_2767 \
    NEW_USER_TENANT=merchantA NEW_USER_ORG=siteA1 NEW_SITE_MEMBER_TENANT=merchantA
}

# row_r4: the caller's tenant must never be written into users.tenant_id again.
row_r4() {
  local artifact="$EDIR/R4-static.txt"
  local src="backend/handlers/iam_proxy.go"
  header "$artifact"

  local caller_write=0 derived_write=0 bfs=0 deepest=0
  if grep -Fq 'updates["tenant_id"] = tenantID' "$src"; then caller_write=1; fi
  if grep -Fq 'updates["tenant_id"] = derivedTenant' "$src"; then derived_write=1; fi
  if grep -Fq 'func buildOrgClosure(' "$src"; then bfs=1; fi
  if grep -Fq 'func deepestActiveOrg(' "$src"; then deepest=1; fi

  {
    printf 'CALLER_TENANT_WRITE=%d\n' "$caller_write"
    printf 'DERIVED_TENANT_WRITE=%d\n' "$derived_write"
    printf 'SCOPE_CLOSURE_BFS=%d\n' "$bfs"
    printf 'DEEPEST_MATCH=%d\n' "$deepest"
  } >> "$artifact"

  [ "$caller_write" = "0" ] || return 1
  [ "$derived_write" = "1" ] || return 1
  [ "$bfs" = "1" ] || return 1
  [ "$deepest" = "1" ] || return 1
  return 0
}

# row_r5: build / gofmt / compile smoke (heavy commands via the host lock).
row_r5() {
  local artifact="$EDIR/R5-build.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r5"
  header "$artifact"

  local build_rc gofmt_diff smoke_rc
  ( cd backend && run_heavy go build ./... ) > "$log.build" 2>&1
  build_rc=$?
  gofmt_diff="$(gofmt -l backend/handlers 2>/dev/null | wc -l | tr -d ' ')"
  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$log.smoke" 2>&1
  smoke_rc=$?

  {
    echo "--- go build ./... (exit=$build_rc)"; tail -5 "$log.build"
    echo "--- gofmt -l backend/handlers (differing files=$gofmt_diff)"
    gofmt -l backend/handlers 2>/dev/null
    echo "--- go test ./... -run '^\$' compile smoke (exit=$smoke_rc)"; tail -5 "$log.smoke"
  } >> "$artifact"
  printf 'BUILD_EXIT=%d\nGOFMT_DIFF=%s\nCOMPILE_SMOKE_EXIT=%d\n' "$build_rc" "$gofmt_diff" "$smoke_rc" >> "$artifact"

  [ "$build_rc" = "0" ] || return 1
  [ "$gofmt_diff" = "0" ] || return 1
  [ "$smoke_rc" = "0" ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" GOFMT_DIFF 0 || return 1
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || return 1
  return 0
}

# row_r6: the sync section states the derivation/skip/scope contract.
row_r6() {
  local artifact="$EDIR/R6-docs.txt"
  local doc="docs/spec/api/api.md"
  header "$artifact"

  local derived=0 skip=0 descendants=0 reasons=0
  grep -Fq '由用户自身最深 active 关系派生' "$doc" && derived=1
  grep -Fq 'skipped_out_of_tenant' "$doc" && skip=1
  grep -Fq '全部后代' "$doc" && descendants=1
  grep -Fq '取值集合（#2767 只' "$doc" && reasons=1

  {
    printf 'API_TENANT_DERIVED=%d\n' "$derived"
    printf 'API_OUT_OF_TENANT_SKIP=%d\n' "$skip"
    printf 'API_SCOPE_DESCENDANTS=%d\n' "$descendants"
    printf 'API_RESULT_REASONS=%d\n' "$reasons"
  } >> "$artifact"

  [ "$derived" = "1" ] || return 1
  [ "$skip" = "1" ] || return 1
  [ "$descendants" = "1" ] || return 1
  [ "$reasons" = "1" ] || return 1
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
