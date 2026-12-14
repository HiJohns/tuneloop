#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3233.sh — 证据生成器（#3233 跨商户身份禁止）
#
# 用法：bash scripts/verify-3233.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11>
#   r1 docs/evidence/3233/R1-predicate.txt           谓词（三表 UNION / 同商户多路径 / 非 active / 查询失败）
#   r2 docs/evidence/3233/R2-site-members.txt        网点成员添加跨商户 → 409
#   r3 docs/evidence/3233/R3-merchant-members.txt    商户直属成员添加跨商户 → 409
#   r4 docs/evidence/3233/R4-invite-accept.txt       邀请接受 + IAM 激活回调
#   r5 docs/evidence/3233/R5-technician-profile.txt  维修师档案创建跨商户 → 409
#   r6 docs/evidence/3233/R6-confirmation-session.txt 会话确认（site_staff / merchant_admin）
#   r7 docs/evidence/3233/R7-read-scope.txt          读侧 tenant 作用域（含平台豁免 / 空 tid）
#   r8 docs/evidence/3233/R8-inspection-report.txt   只读巡检脚本（fixture 复算）
#   r9 docs/evidence/3233/R9-build-smoke.txt         构建 + 编译冒烟
#   r10 docs/evidence/3233/R10-site-create.txt       建网点负责人绑定（W6，含同商户正例对照）
#   r11 docs/evidence/3233/R11-read-callers.txt      读侧调用方接线（W7，既有五个用例定向运行）
#
# token 唯一源 = docs/evidence/3233/plan.md 的 `## Evidence Contract`
# （用 `bash scripts/contract-tokens.sh --plan docs/evidence/3233/plan.md --checklist` 反查，
# 不手抄）。每个 artifact 首行 provenance、末行 RESULT（verify-lib 对账）。
# 重命令一律经 heavy-run.sh 取锁；测试库为一次性 PG（127.0.0.1:15433，#2341 口径）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11) ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3233
. "$REPO/scripts/verify-lib.sh"

OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"
mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

case "$MODE" in
  r1) SELECTOR='^TestCrossMerchant3233Predicate$'; ARTIFACT="$OUT_DIR/R1-predicate.txt" ;;
  r2) SELECTOR='^TestCrossMerchant3233SiteMembers$'; ARTIFACT="$OUT_DIR/R2-site-members.txt" ;;
  r3) SELECTOR='^TestCrossMerchant3233MerchantMembers$'; ARTIFACT="$OUT_DIR/R3-merchant-members.txt" ;;
  r4) SELECTOR='^TestCrossMerchant3233Invite$'; ARTIFACT="$OUT_DIR/R4-invite-accept.txt" ;;
  r5) SELECTOR='^TestCrossMerchant3233TechnicianProfile$'; ARTIFACT="$OUT_DIR/R5-technician-profile.txt" ;;
  r6) SELECTOR='^TestCrossMerchant3233Confirmation$'; ARTIFACT="$OUT_DIR/R6-confirmation-session.txt" ;;
  r7) SELECTOR='^TestMembershipTenantScope3233$'; ARTIFACT="$OUT_DIR/R7-read-scope.txt" ;;
  r8) SELECTOR=''; ARTIFACT="$OUT_DIR/R8-inspection-report.txt" ;;
  r9) SELECTOR=''; ARTIFACT="$OUT_DIR/R9-build-smoke.txt" ;;
  r10) SELECTOR='^TestCrossMerchant3233SiteCreate$'; ARTIFACT="$OUT_DIR/R10-site-create.txt" ;;
  r11) SELECTOR='^(TestResolveOperatorSiteID|TestInspectReturn_Damaged_SetsCurrentSiteID|TestAssessDamage_SetsCurrentSiteID|TestSubmitAssessment_Damaged_SetsCurrentSiteID|TestSubmitAssessment2532_.*)$'; ARTIFACT="$OUT_DIR/R11-read-callers.txt" ;;
esac

# 一次性测试库（#2341 口径：绝不使用 jobmaster-postgres / dev 库）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_local}"
export TUNELOOP_DB_SIMPLE_PROTOCOL="${TUNELOOP_DB_SIMPLE_PROTOCOL:-1}"
if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi
# 临时目录放在 $HOME（/tmp 是容量受限的 tmpfs，全包测试二进制约 200MB，容易 ENOSPC）。
TMPDIR="${TMPDIR:-$HOME/tmp}"
mkdir -p "$TMPDIR"
export TMPDIR

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap '[ -n "${KEEP_WORK:-}" ] || rm -rf "$WORK"' EXIT
BODY="$WORK/body.txt"
: >"$BODY"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" -- "$@"
  else
    "$@"
  fi
}

fail_artifact() {
  local msg="$1"
  printf '%s\n' "$msg" >>"$BODY"
  printf 'RESULT: FAIL\n' >>"$BODY"
  {
    verify_lib_provenance "$ISSUE" 2>/dev/null
    cat "$BODY"
  } >"$ARTIFACT"
  echo "VERIFY_FAIL: $msg" >&2
  exit 1
}

# run_go_test <selector> <test_name> — 运行单个定向用例并把 `#3233 NAME=VALUE`
# 转成合同 token。零匹配（用例没跑）/ 跳过 / 非 0 退出 → 直接判红（不放宽）。
run_go_test() {
  local selector="$1" test_name="$2" log="$WORK/go-test.log" rc tokens
  ( cd "$REPO/backend" && heavy go test ./handlers -run "$selector" -count=1 -v ) >"$log" 2>&1
  rc=$?

  tokens="$(grep -oE '#3233 [A-Z][A-Z0-9_]*=[0-9-]+' "$log" | sed 's/^#3233 //' || true)"
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    verify_lib_emit "$entry" >>"$BODY" 2>>"$WORK/emit.err" || true
  done <<<"$tokens"

  printf 'GO_TEST_RC=%d\n' "$rc" >>"$BODY"
  printf 'SELECTOR=%s\n' "$selector" >>"$BODY"
  if [ "$rc" != "0" ]; then
    sed -n '1,120p' "$log" >>"$BODY"
    fail_artifact "go test failed (rc=$rc) selector=$selector"
  fi
  if ! grep -q -- "--- PASS: $test_name" "$log"; then
    sed -n '1,120p' "$log" >>"$BODY"
    fail_artifact "test did not run/pass: $test_name (selector=$selector)"
  fi
  printf 'TEST_RAN=%s\n' "$test_name" >>"$BODY"
}

case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r10)
    case "$MODE" in
      r1) run_go_test "$SELECTOR" TestCrossMerchant3233Predicate ;;
      r2) run_go_test "$SELECTOR" TestCrossMerchant3233SiteMembers ;;
      r3) run_go_test "$SELECTOR" TestCrossMerchant3233MerchantMembers ;;
      r4) run_go_test "$SELECTOR" TestCrossMerchant3233Invite ;;
      r5) run_go_test "$SELECTOR" TestCrossMerchant3233TechnicianProfile ;;
      r6) run_go_test "$SELECTOR" TestCrossMerchant3233Confirmation ;;
      r7) run_go_test "$SELECTOR" TestMembershipTenantScope3233 ;;
      r10) run_go_test "$SELECTOR" TestCrossMerchant3233SiteCreate ;;
    esac
    ;;
  r8)
    FIXTURE="$WORK/fixture.csv"
    cat >"$FIXTURE" <<'CSV'
kind,user_id,tenant_id,status,role
merchant_member,3332ac1f-0000-4000-8000-000000003332,bd6bfa4b-0000-4000-8000-000000000001,active,merchant_staff
site_member,3332ac1f-0000-4000-8000-000000003332,bfce6c6d-0000-4000-8000-000000000002,active,site_member
technician_profile,3332ac1f-0000-4000-8000-000000003332,bd6bfa4b-0000-4000-8000-000000000001,active,
merchant_member,aaaa0000-0000-4000-8000-00000000aaaa,bfce6c6d-0000-4000-8000-000000000002,active,merchant_staff
site_member,bbbb0000-0000-4000-8000-00000000bbbb,bd6bfa4b-0000-4000-8000-000000000001,inactive,site_member
CSV
    scan_log="$WORK/scan.log"
    bash "$REPO/scripts/check-cross-merchant-identities.sh" --fixture "$FIXTURE" >"$scan_log" 2>&1
    scan_rc=$?

    # 独立校验「脚本只读」：非注释源码不得含写语句（INSERT/UPDATE/DELETE/ALTER/DROP/TRUNCATE）。
    writes="$(grep -vE '^[[:space:]]*#' "$REPO/scripts/check-cross-merchant-identities.sh" \
      | grep -Ec '(^|[^A-Za-z_])(INSERT|UPDATE|DELETE|ALTER|DROP|TRUNCATE)([^A-Za-z_]|$)' || true)"

    sed -n '1,40p' "$scan_log" >>"$BODY"
    for token in XC_SCAN_ACCOUNTS XC_SCAN_ROWS XC_SCAN_MERCHANTS XC_SCAN_READONLY XC_SCAN_DB_WRITES; do
      value="$(grep -E "^${token}=[0-9]+$" "$scan_log" | head -1 | cut -d= -f2)"
      if [ -z "$value" ]; then
        fail_artifact "missing scan token: $token"
      fi
      verify_lib_emit "${token}=${value}" >>"$BODY"
    done
    verify_lib_emit "XC_SCAN_EXIT=$scan_rc" >>"$BODY"
    printf 'SCAN_SOURCE_WRITE_KEYWORDS=%d\n' "$writes" >>"$BODY"
    if [ "$scan_rc" != "0" ]; then
      fail_artifact "inspection script failed (rc=$scan_rc)"
    fi
    if [ "$writes" != "0" ]; then
      fail_artifact "inspection script contains write statements (count=$writes)"
    fi
    ;;
  r11)
    r11_log="$WORK/go-test-r11.log"
    ( cd "$REPO/backend" && heavy go test ./handlers -run "$SELECTOR" -count=1 -v ) >"$r11_log" 2>&1
    r11_rc=$?

    # XC_SITE_SCOPE_CALLERS is derived from the go test exit code (0 → 1, non-0 → 0),
    # never hardcoded.
    if [ "$r11_rc" = "0" ]; then
      verify_lib_emit "XC_SITE_SCOPE_CALLERS=1" >>"$BODY"
    else
      verify_lib_emit "XC_SITE_SCOPE_CALLERS=0" >>"$BODY"
    fi
    # Pass through tokens printed by the existing tests (computed, not hardcoded).
    # On failure the relevant test may abort before printing its token, so the
    # token is absent (MISS:) and the artifact still fails below.
    for token in RED_CONFIRMED PRIMARY_EQUALS_OPERATOR_SITE; do
      value="$(grep -E "^${token}=[0-9]+$" "$r11_log" | tail -1 | cut -d= -f2)"
      if [ -n "$value" ]; then
        verify_lib_emit "${token}=${value}" >>"$BODY"
      fi
    done
    printf 'GO_TEST_RC=%d\n' "$r11_rc" >>"$BODY"
    printf 'SELECTOR=%s\n' "$SELECTOR" >>"$BODY"
    if [ "$r11_rc" != "0" ]; then
      sed -n '1,160p' "$r11_log" >>"$BODY"
      fail_artifact "go test failed (rc=$r11_rc) selector=$SELECTOR"
    fi
    for expected in TestResolveOperatorSiteID TestInspectReturn_Damaged_SetsCurrentSiteID TestAssessDamage_SetsCurrentSiteID TestSubmitAssessment_Damaged_SetsCurrentSiteID TestSubmitAssessment2532_FallbackWritesSiteNotOrg TestSubmitAssessment2532_UnresolvableKeepsValue TestSubmitAssessment2532_PrimaryBranchUnchanged; do
      if ! grep -q -- "--- PASS: $expected" "$r11_log"; then
        sed -n '1,160p' "$r11_log" >>"$BODY"
        fail_artifact "test did not run/pass: $expected (selector=$SELECTOR)"
      fi
      printf 'TEST_RAN=%s\n' "$expected" >>"$BODY"
    done
    ;;
  r9)
    build_log="$WORK/build.log"
    ( cd "$REPO/backend" && heavy go build ./... ) >"$build_log" 2>&1
    build_rc=$?
    smoke_log="$WORK/smoke.log"
    ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 ) >"$smoke_log" 2>&1
    smoke_rc=$?
    printf 'BUILD_RC=%d\n' "$build_rc" >>"$BODY"
    printf 'COMPILE_SMOKE_RC=%d\n' "$smoke_rc" >>"$BODY"
    verify_lib_emit "R9_BUILD_EXIT=$build_rc" >>"$BODY"
    verify_lib_emit "R9_COMPILE_SMOKE_EXIT=$smoke_rc" >>"$BODY"
    if [ "$build_rc" != "0" ]; then
      sed -n '1,80p' "$build_log" >>"$BODY"
      fail_artifact "go build failed (rc=$build_rc)"
    fi
    if [ "$smoke_rc" != "0" ]; then
      sed -n '1,80p' "$smoke_log" >>"$BODY"
      fail_artifact "compile smoke failed (rc=$smoke_rc)"
    fi
    ;;
esac

verify_lib_provenance "$ISSUE" >"$ARTIFACT" 2>>"$WORK/emit.err" || fail_artifact "provenance failed"
cat "$BODY" >>"$ARTIFACT"

finish_out="$(verify_lib_finish "$ISSUE" 2>&1)"
finish_rc=$?
printf '%s\n' "$finish_out" >>"$ARTIFACT"
echo "ARTIFACT=$ARTIFACT"
if [ "$finish_rc" != "0" ]; then
  echo "VERIFY_FAIL: contract reconciliation failed (rc=$finish_rc)" >&2
  exit 1
fi
exit 0
