#!/usr/bin/env bash
# #2454：PC 选网点后空组织 token —— IAM 授权码绑定组织 + tuneloop 显式拒绝。
# 用法：bash scripts/verify-2454.sh <r1|r2|r3|r4|r5|r6|r7>
set -uo pipefail

# #2852：零用例守卫（`go test -run` 零匹配仍 exit 0，必须显式判失败）。
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/go-test-guard.sh
. "$SCRIPT_DIR/go-test-guard.sh"

MODE="${1:-}"
REPO_ROOT="$(git rev-parse --show-toplevel)"; cd "$REPO_ROOT" || exit 2
export PATH="/usr/local/go/bin:${PATH}"
OUT_DIR="${OUT_DIR:-$REPO_ROOT/docs/evidence/2454}"
TMPBASE="${TMPBASE:-/tmp/opencode}"
# /tmp 是 3.8G tmpfs：编译缓存放 HOME（大磁盘），避免 disk quota exceeded。
export TMPDIR="${TMPDIR:-$TMPBASE/2454-gobuild}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
mkdir -p "$TMPDIR" "$GOCACHE" "$OUT_DIR"

BEACONIAM_DIR="${BEACONIAM_DIR:-$HOME/beaconiam}"

if [ -f "$REPO_ROOT/backend/.env" ]; then
  set -a; . "$REPO_ROOT/backend/.env"; set +a
fi
# 本单的 handler 用例只使用 fake IAM（httptest），禁止误打真实 IAM 实例。
unset BEACONIAM_INTERNAL_URL BEACONIAM_EXTERNAL_URL IAM_URL
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

# #3436 B01: fix commit is an immutable pin（#3434 同口径）；禁止由历史反推。
FIX_COMMIT_PIN="4494a64ba90f5f7df06256b8f63ab5d08b65864c"
FIX_SHA="${FIX_SHA:-$FIX_COMMIT_PIN}"
git rev-parse --verify "${FIX_SHA}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: FIX_SHA not resolvable: $FIX_SHA" >&2; exit 2; }
HEAD_SHA="$(git rev-parse "$FIX_SHA")"
HEAD_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
# 只统计已被跟踪文件的修改，且排除本单证据目录本身（证据生成会重写这些文件）：
# 否则计划要求的 dirty=false 永远无法满足。
if [ -n "$(git status --porcelain --untracked-files=no -- . ':(exclude)docs/evidence/2454')" ]; then DIRTY=true; fi
PROVENANCE="# build=1.0.$HEAD_SHORT # commit=$HEAD_SHA # dirty=$DIRTY"

BEACONIAM_COMMIT=""
if [ -d "$BEACONIAM_DIR/.git" ]; then
  BEACONIAM_COMMIT="$(git -C "$BEACONIAM_DIR" rev-parse HEAD)"
fi

fail() { echo "FAIL: $*" >&2; exit 1; }

require_beaconiam() {
  [ -n "$BEACONIAM_COMMIT" ] || fail "beaconiam checkout missing (BEACONIAM_DIR=$BEACONIAM_DIR) — INFRA-BLOCKED"
}

# #2852 D3：beaconiam#500 的授权码用例只存在于功能分支 `origin/fix/500-code-org`，
# 尚未合入 upstream。执行器必须以 **upstream 权威 ref** 校验用例是否存在：缺失时
# 显式 INFRA-BLOCKED + ref 提示，绝不把 `[no tests to run]` 当成绿色（#2852 的原始
# 缺陷形态），也不重写历史产物。
BEACONIAM_TEST_REF="${BEACONIAM_TEST_REF:-origin/main}"
BEACONIAM_REF_HINT="${BEACONIAM_REF_HINT:-origin/fix/500-code-org}"
BEACONIAM_500_ANCHOR="${BEACONIAM_500_ANCHOR:-func TestAuthorizationCodeGrant_BoundOrgContext_500}"

require_beaconiam_500_tests() {
  require_beaconiam
  local ref_sha
  ref_sha="$(git -C "$BEACONIAM_DIR" rev-parse --verify --quiet "${BEACONIAM_TEST_REF}^{commit}" 2>/dev/null || true)"
  if [ -z "$ref_sha" ]; then
    echo "INFRA-BLOCKED: beaconiam ref $BEACONIAM_TEST_REF not found in $BEACONIAM_DIR (HEAD=$BEACONIAM_COMMIT)"
    echo "BEACONIAM_REF_HINT=$BEACONIAM_REF_HINT"
    echo "# RESULT: FAIL (infra-blocked: authoritative ref missing)"
    exit 3
  fi
  if ! git -C "$BEACONIAM_DIR" grep -q "$BEACONIAM_500_ANCHOR" "$BEACONIAM_TEST_REF" -- . 2>/dev/null; then
    echo "INFRA-BLOCKED: beaconiam#500 authorization-code tests absent at $BEACONIAM_TEST_REF (checkout HEAD=$BEACONIAM_COMMIT)"
    echo "BEACONIAM_REF_HINT=$BEACONIAM_REF_HINT"
    echo "BEACONIAM_TEST_REF=$BEACONIAM_TEST_REF"
    echo "BEACONIAM_TEST_REF_SHA=$ref_sha"
    echo "# RESULT: FAIL (infra-blocked: upstream tests missing)"
    exit 3
  fi
}

run_iam_test() { # artifact-name test-regex
  require_beaconiam_500_tests
  local art="$OUT_DIR/$1" regex="$2" rc
  {
    echo "$PROVENANCE"
    echo "BEACONIAM_COMMIT=$BEACONIAM_COMMIT"
    ( cd "$BEACONIAM_DIR" && go test ./internal/auth -run "$regex" -count=1 -v )
  } 2>&1 | tee "$art"
  rc="${PIPESTATUS[0]}"
  gtg_require_ran "$art" "2454-iam-$1" >> "$art" || return 1
  return "$rc"
}

run_handler_test() { # artifact-name test-regex
  local art="$OUT_DIR/$1" regex="$2" rc
  {
    echo "$PROVENANCE"
    ( cd "$REPO_ROOT/backend" && TUNELOOP_TEST_DB="tuneloop_test_2454_${MODE}" go test ./handlers -run "$regex" -count=1 -v )
  } 2>&1 | tee "$art"
  rc="${PIPESTATUS[0]}"
  gtg_require_ran "$art" "2454-handler-$1" >> "$art" || return 1
  return "$rc"
}

case "$MODE" in
  r1)
    ART="$OUT_DIR/R1-iam-code-org.txt"
    run_iam_test "R1-iam-code-org.txt" '^TestAuthorizationCodeGrant_BoundOrgContext_500$'
    rc=$?
    grep -q -- '--- PASS' "$ART" || fail "r1 missing PASS"
    grep -qF 'OID=76d46658-0000-4000-8000-000000000001' "$ART" || fail "r1 oid not bound to selected org"
    grep -qF 'TID=bfce6c6d-0000-4000-8000-000000000001' "$ART" || fail "r1 tenant id wrong"
    grep -qF 'ROLE=STAFF' "$ART" || fail "r1 role must be STAFF"
    grep -qF 'FN_ROLES_NONEMPTY=1' "$ART" || fail "r1 fn_roles missing"
    grep -qF 'REFRESH_CTX=ok' "$ART" || fail "r1 refresh token missing"
    exit "$rc"
    ;;
  r2)
    ART="$OUT_DIR/R2-iam-legacy.txt"
    run_iam_test "R2-iam-legacy.txt" '^TestAuthorizationCodeGrant_LegacyCodeMultiOrg_OrgNotSelected_500$'
    rc=$?
    grep -q -- '--- PASS' "$ART" || fail "r2 missing PASS"
    grep -qF 'HTTP=400' "$ART" || fail "r2 legacy multi-org code must be rejected with 400"
    grep -qF 'ERROR=org_not_selected' "$ART" || fail "r2 missing org_not_selected"
    grep -qF 'ACCESS_TOKEN_EMPTY=1' "$ART" || fail "r2 must not issue empty-context token"
    grep -qF 'HTTP=200' "$ART" && fail "r2 negative: legacy code must not succeed"
    exit "$rc"
    ;;
  r3)
    ART="$OUT_DIR/R3-iam-select-org.txt"
    run_iam_test "R3-iam-select-org.txt" '^(TestSelectOrg_BindsCodeAndIsExchangeable_500|TestSelectOrg_RejectsForeignCode_500)$'
    rc=$?
    grep -q -- '--- PASS' "$ART" || fail "r3 missing PASS"
    grep -qF 'RESP_CODE_PRESENT=1' "$ART" || fail "r3 select-org must return code"
    grep -qF 'CODE_EXCHANGE_OID=76d46658-0000-4000-8000-000000000001' "$ART" || fail "r3 bound code exchange wrong org"
    grep -qF 'REUSE_HTTP=400' "$ART" || fail "r3 used code must not be reused"
    exit "$rc"
    ;;
  r4)
    ART="$OUT_DIR/R4-pc-callback-guard.txt"
    run_handler_test "R4-pc-callback-guard.txt" '^Test(PCCallbackRejectsEmptyOrgContext_2454|H5CallbackKeepsEmptyContextToken_2454)$'
    rc=$?
    grep -q -- '--- PASS' "$ART" || fail "r4 missing PASS"
    grep -qF 'PC_HTTP=502' "$ART" || fail "r4 PC branch must reject with 502"
    grep -qF 'CODE=50202' "$ART" || fail "r4 must use code 50202"
    grep -qF 'COOKIE_SET=0' "$ART" || fail "r4 must not set auth cookie"
    grep -qF 'H5_HTTP=200' "$ART" || fail "r4 H5 branch must stay 200"
    grep -qF 'PC_HTTP=200' "$ART" && fail "r4 negative: PC branch must not accept empty context"
    exit "$rc"
    ;;
  r5)
    ART="$OUT_DIR/R5-pc-callback-ui.txt"
    FILE="$REPO_ROOT/frontend-pc/src/pages/AuthCallback/index.tsx"
    {
      echo "$PROVENANCE"
      fail_br="0"
      if grep -qF "data.code !== 20000" "$FILE"; then fail_br="1"; fi
      msg="0"
      if grep -qF "message.error(data.message" "$FILE"; then msg="1"; fi
      echo "FAILURE_BRANCH_NO_TOKEN=$fail_br"
      echo "SHOWS_SERVER_MESSAGE=$msg"
      echo "EVIDENCE_TYPE=static"
    } 2>&1 | tee "$ART"
    grep -qx 'FAILURE_BRANCH_NO_TOKEN=1' "$ART" || fail "r5 failure branch guard missing"
    grep -qx 'SHOWS_SERVER_MESSAGE=1' "$ART" || fail "r5 must surface backend message"
    exit 0
    ;;
  r6)
    ART="$OUT_DIR/R6-auth-error-copy.txt"
    API="$REPO_ROOT/frontend-pc/src/services/api.js"
    LOGOUT="$REPO_ROOT/frontend-pc/src/pages/LogoutPage.jsx"
    {
      echo "$PROVENANCE"
      reason="0"
      if grep -qF "body.code === 40104" "$API" && grep -qF "localStorage.setItem('logout_reason', 'org_context_missing')" "$API"; then
        reason="1"
      fi
      copy="0"
      if grep -qF "'org_context_missing': '登录上下文缺失，请重新登录并选择组织'" "$LOGOUT"; then
        copy="1"
      fi
      echo "ORG_CTX_REASON=$reason"
      echo "LOGOUT_COPY=$copy"
      echo "EVIDENCE_TYPE=static"
    } 2>&1 | tee "$ART"
    grep -qx 'ORG_CTX_REASON=1' "$ART" || fail "r6 40104 → org_context_missing missing"
    grep -qx 'LOGOUT_COPY=1' "$ART" || fail "r6 logout copy missing"
    exit 0
    ;;
  r7)
    ART="$OUT_DIR/R7-build.txt"
    require_beaconiam
    {
      echo "$PROVENANCE"
      echo "BEACONIAM_COMMIT=$BEACONIAM_COMMIT"
      ( cd "$REPO_ROOT/backend" && go build ./... )
      echo "TUNELOOP_BUILD=$?"
      ( cd "$BEACONIAM_DIR" && go build ./... )
      echo "BEACONIAM_BUILD=$?"
      ( cd "$REPO_ROOT/frontend-pc" && npm run build >/dev/null 2>&1 )
      echo "PC_BUILD=$?"
    } 2>&1 | tee "$ART"
    grep -qE '^TUNELOOP_BUILD=0$' "$ART" || fail "r7 tuneloop build failed"
    grep -qE '^BEACONIAM_BUILD=0$' "$ART" || fail "r7 beaconiam build failed"
    grep -qE '^PC_BUILD=0$' "$ART" || fail "r7 PC build failed"
    exit 0
    ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7>" >&2
    exit 2
    ;;
esac
