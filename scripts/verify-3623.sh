#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3623.sh — evidence runner for #3623
#   网点成员移除收敛为转出申请 → 商户管理员审批
#
# 用法：
#   bash scripts/verify-3623.sh r1   # 提交/去重/越权/直接移除收口（Go handler + PG + fake IAM）
#   bash scripts/verify-3623.sh r2   # 多身份批准仅解绑申请网点 + 拒绝无副作用
#   bash scripts/verify-3623.sh r3   # 单身份批准商户级开除 + 保留 users 为顾客
#   bash scripts/verify-3623.sh r4   # 审批时点重判/过期/自批/跨商户/IAM 失败/404 幂等
#   bash scripts/verify-3623.sh r5   # 商户直接移除级联 + go build + 既有定向回归
#   bash scripts/verify-3623.sh r6   # PC 网点成员管理真实 DOM（申请转出/状态/中转保留移除）
#   bash scripts/verify-3623.sh r7   # PC 商户管理员转出审批真实 DOM（Tab/详情/approve/reject）
#   bash scripts/verify-3623.sh r8   # PC ESLint + 既有 node tests + fresh build
#   bash scripts/verify-3623.sh r9   # 五篇文档同步静态断言
#   bash scripts/verify-3623.sh all  # 依次跑全部模式两遍（第二遍确保合同对账全绿）
#
# 约定：
#   * source scripts/verify-lib.sh；首行 provenance；末行 RESULT 由 verify_lib_finish 对账决定。
#   * 重命令逐条经 heavy-run.sh --scope host；不跑全量测试套件。
#   * provenance 的 dirty 只统计产品代码（排除 docs/evidence/3623 与 tmp）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|all) ;;
  *)
    sed -n '2,22p' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3623
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
if [ -x "$HEAVY_RUN" ]; then
  heavy() { "$HEAVY_RUN" --scope host -- "$@"; }
else
  heavy() { "$@"; }
fi

export FIX_REF="${FIX_REF:-HEAD}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

provenance_line() {
  local sha short
  sha="$(git rev-parse "${FIX_REF}^{commit}" 2>/dev/null)" || return 2
  if [ "$FIX_REF" != "HEAD" ] && ! git merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
    echo "ERROR: FIX_REF=$FIX_REF is not an ancestor of HEAD (stale artifact reference)" >&2
    return 2
  fi
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(repo_dirty)"
}

PROVENANCE="$WORK/provenance.txt"
if ! provenance_line > "$PROVENANCE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

BODY="$WORK/body.txt"
: > "$BODY"
MODE_FAIL=0

emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    MODE_FAIL=1
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
}

info() { printf '# %s\n' "$*" >> "$BODY"; }

pick_token() {
  local log="$1" token="$2"
  grep -oE "(^|[^A-Za-z0-9_])${token}=[0-9]+" "$log" 2>/dev/null | tail -n 1 | sed -E "s/.*${token}=//"
}

want_from_log() {
  local token="$1" expected="$2" log="$3" actual value
  actual="$(pick_token "$log" "$token")"
  value="${actual:-0}"
  emit "$token" "$value"
  if [ "$actual" != "$expected" ]; then
    info "CHECK_MISMATCH $token expected=$expected actual=${actual:-missing}"
    MODE_FAIL=1
  fi
}

want_rc() {
  local token="$1" expected="$2" actual="$3"
  emit "$token" "$actual"
  if [ "$actual" != "$expected" ]; then
    info "CHECK_MISMATCH $token expected=$expected actual=$actual"
    MODE_FAIL=1
  fi
}

finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL"
  mkdir -p "$(dirname "$artifact")"
  {
    cat "$PROVENANCE"
    cat "$BODY"
  } > "$artifact"
  if [ "$MODE_FAIL" = "0" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    result_line="$(printf '%s\n' "$verification" | tail -n 1)"
    case "$result_line" in
      "RESULT: PASS"|"RESULT: FAIL") ;;
      *) result_line="RESULT: FAIL" ;;
    esac
  fi
  printf '%s\n' "$result_line" >> "$artifact"
  printf '%s\n' "$verification" | grep -vE '^RESULT:' | tail -n 15 || true
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") return 0 ;;
    *) return 1 ;;
  esac
}

run_go_single() {
  local mode="$1" artifact="$2" test_name="$3" rc_token="$4"; shift 4
  local log="$WORK/$mode.log" rc=0 tok
  : > "$BODY"; MODE_FAIL=0
  ( cd "$REPO/backend" && heavy go test ./handlers -run "^${test_name}$" -count=1 -v ) > "$log" 2>&1 || rc=$?
  for tok in "$@"; do
    want_from_log "$tok" 1 "$log"
  done
  want_rc "$rc_token" 0 "$rc"
  finish_artifact "$OUT_DIR/$artifact"
}

run_r1() {
  run_go_single r1 R1-transfer-request.txt TestSiteTransfer3623_RequestValidation R1_GO_TEST_EXIT \
    T3623_CREATE_OK T3623_CREATE_NO_SIDE_EFFECT T3623_CREATE_DUPLICATE_409 \
    T3623_CREATE_CROSS_SITE_403 T3623_CREATE_NONMEMBER_404 T3623_CREATE_NON_SITE_ADMIN_403 \
    T3623_DIRECT_REMOVE_BLOCKED
}

run_r2() {
  run_go_single r2 R2-approve-multi-reject.txt TestSiteTransfer3623_ApproveMultiAndReject R2_GO_TEST_EXIT \
    T3623_MULTI_APPROVE_OK T3623_MULTI_ONLY_SITE_UNBOUND T3623_MULTI_OTHER_IDENTITIES_KEPT \
    T3623_MULTI_NO_TECH_REVOKE T3623_MULTI_AUDIT_COMPLETE T3623_MULTI_NOTIFY \
    T3623_REJECT_NO_SIDE_EFFECT T3623_REJECT_AUDIT_NOTIFY
}

run_r3() {
  run_go_single r3 R3-approve-single.txt TestSiteTransfer3623_ApproveSingle R3_GO_TEST_EXIT \
    T3623_SINGLE_APPROVE_OK T3623_SINGLE_UNBIND_SCOPE T3623_SINGLE_LOCAL_CLEANED \
    T3623_SINGLE_USER_PRESERVED T3623_SINGLE_AUDIT_COMPLETE T3623_SINGLE_REQUEST_APPROVED
}

run_r4() {
  run_go_single r4 R4-identity-race-failures.txt TestSiteTransfer3623_ApprovalGuardsAndFailures R4_GO_TEST_EXIT \
    T3623_REEVAL_TO_MULTI T3623_REEVAL_TO_SINGLE T3623_STALE_MEMBER_409 T3623_SELF_APPROVAL_403 \
    T3623_CROSS_MERCHANT_403 T3623_IAM_FAIL_500 T3623_IAM_FAIL_NO_HALF_STATE T3623_UNBIND_404_IDEMPOTENT
}

run_r5() {
  local log="$WORK/r5-cascade.log" build_log="$WORK/r5-build.log" reg_log="$WORK/r5-reg.log"
  local cascade_rc=0 build_rc=0 reg_rc=0 tok
  : > "$BODY"; MODE_FAIL=0
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestMerchantRemoveCascade3623$' -count=1 -v ) > "$log" 2>&1 || cascade_rc=$?
  for tok in T3623_MERCHANT_REMOVE_CASCADE T3623_MERCHANT_REMOVE_TECH T3623_MERCHANT_REMOVE_USER_PRESERVED; do
    want_from_log "$tok" 1 "$log"
  done
  if [ "$cascade_rc" != "0" ]; then
    info "CHECK_MISMATCH cascade_test_exit=$cascade_rc"
    MODE_FAIL=1
  fi
  ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1 || build_rc=$?
  want_rc T3623_GO_BUILD_EXIT 0 "$build_rc"
  local reg_regex='^(TestSitePlainMemberUnaffected3255|TestSiteOwnerGuard3255|TestTechCapability3275MemberRemove|TestTechCapability3275SiteRemoveNegative|TestRemoveMember_SharedTenant_OrgAnchorAndIAMUnbind_2250)$'
  ( cd "$REPO/backend" && heavy go test ./handlers -run "$reg_regex" -count=1 -v ) > "$reg_log" 2>&1 || reg_rc=$?
  want_rc T3623_REGRESSION_EXIT 0 "$reg_rc"
  finish_artifact "$OUT_DIR/R5-merchant-cascade-regression.txt"
}

run_r6() {
  local out="$WORK/r6.out" log="$WORK/r6.log" rc=0 tok
  : > "$BODY"; MODE_FAIL=0
  ( cd "$REPO" && heavy node "$REPO/scripts/verify-3623-ui.mjs" site_admin ) > "$out" 2> "$log" || rc=$?
  for tok in UI3623_SITE_ADMIN_TRANSFER_BTN UI3623_SITE_ADMIN_NO_DIRECT_DELETE UI3623_SITE_ADMIN_PENDING_TAG UI3623_SITE_ADMIN_REJECTED_TAG UI3623_TRANSIT_KEEPS_REMOVE; do
    want_from_log "$tok" 1 "$out"
  done
  want_rc R6_UI_EXIT 0 "$rc"
  finish_artifact "$OUT_DIR/R6-site-member-ui.txt"
}

run_r7() {
  local out="$WORK/r7.out" log="$WORK/r7.log" rc=0 tok
  : > "$BODY"; MODE_FAIL=0
  ( cd "$REPO" && heavy node "$REPO/scripts/verify-3623-ui.mjs" merchant_admin ) > "$out" 2> "$log" || rc=$?
  for tok in UI3623_TRANSFER_TAB UI3623_TRANSFER_DETAIL_IDENTITIES UI3623_TRANSFER_PREDICTED_MULTI UI3623_TRANSFER_PREDICTED_SINGLE UI3623_TRANSFER_APPROVE_CALL UI3623_TRANSFER_REJECT_CALL UI3623_INVITE_DEFAULT_PENDING; do
    want_from_log "$tok" 1 "$out"
  done
  want_rc R7_UI_EXIT 0 "$rc"
  finish_artifact "$OUT_DIR/R7-merchant-approval-ui.txt"
}

run_r8() {
  local e_log="$WORK/r8-eslint.log" t_log="$WORK/r8-test.log" b_log="$WORK/r8-build.log"
  local e_rc=0 t_rc=0 b_rc=0 undef=0
  : > "$BODY"; MODE_FAIL=0
  ( cd "$REPO/frontend-pc" && heavy ./node_modules/.bin/eslint \
      src/services/api.js src/components/SiteMemberManagement.jsx src/components/MemberTransferApproval.jsx \
      src/pages/InviteManagement.jsx src/pages/StaffManagement.jsx src/components/NotificationCenter.jsx ) > "$e_log" 2>&1 || e_rc=$?
  undef="$(grep -c 'no-undef' "$e_log" 2>/dev/null || true)"
  [ -n "$undef" ] || undef=0
  want_rc T3623_PC_ESLINT_EXIT 0 "$e_rc"
  want_rc T3623_PC_ESLINT_UNDEF 0 "$undef"
  ( cd "$REPO/frontend-pc" && heavy node --test \
      tests/siteMemberIA-3492.test.mjs tests/siteMemberEntry.test.mjs \
      tests/deferredRolesWiring-2801.test.mjs tests/siteMemberApplyWiring-2939.test.mjs ) > "$t_log" 2>&1 || t_rc=$?
  want_rc T3623_PC_NODE_TEST_EXIT 0 "$t_rc"
  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$b_log" 2>&1 || b_rc=$?
  want_rc T3623_PC_BUILD_EXIT 0 "$b_rc"
  finish_artifact "$OUT_DIR/R8-frontend-lint-build.txt"
}

doc_has_all() {
  local file="$1"; shift
  local phrase
  for phrase in "$@"; do
    grep -Fq "$phrase" "$file" || return 1
  done
  return 0
}

run_r9() {
  local ok=1 pass=1
  : > "$BODY"; MODE_FAIL=0
  doc_has_all docs/cases/organization.md \
    '网点管理员只有「申请转出」一个动作' '商户级开除' '仅解绑申请网点' 'SITE_MEMBER_TRANSFER_APPROVED' && pass=1 || { pass=0; ok=0; }
  emit DOC3623_ORG "$pass"
  doc_has_all docs/cases/user-management.md \
    '网点管理员不能直接移除' '商户级开除' '保留 `users` 记录' 'SITE_MEMBER_TRANSFER_REJECTED' && pass=1 || { pass=0; ok=0; }
  emit DOC3623_USER_MGMT "$pass"
  doc_has_all docs/spec/api/api.md \
    'POST /api/sites/:id/members/:uid/transfer-requests' \
    'POST /api/admin/member-transfer-requests/:id/approve' \
    'DELETE /api/sites/:id/members/:uid' '403/40301' 'member:invite' && pass=1 || { pass=0; ok=0; }
  emit DOC3623_API "$pass"
  doc_has_all docs/spec/ui/ui.md \
    '申请转出' '转出审批中' '转出被拒绝' '转出申请' '当前全部关联身份列表' '转出通过' && pass=1 || { pass=0; ok=0; }
  emit DOC3623_UI "$pass"
  doc_has_all docs/spec/permissions.md \
    '不新增 cus_perm 位' 'member:invite' '403/40301' '禁止自批' 'SITE_MEMBER_TRANSFER_APPROVED' && pass=1 || { pass=0; ok=0; }
  emit DOC3623_PERM "$pass"
  want_rc R9_CMD_EXIT 0 "$([ "$ok" = "1" ] && echo 0 || echo 1)"
  finish_artifact "$OUT_DIR/R9-docs-sync.txt"
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
  r6) run_r6 ;;
  r7) run_r7 ;;
  r8) run_r8 ;;
  r9) run_r9 ;;
  all)
    ALL_FAIL=0
    for _pass in 1 2; do
      for _m in r1 r2 r3 r4 r5 r6 r7 r8 r9; do
        if ! "run_$_m"; then ALL_FAIL=1; fi
      done
    done
    exit "$ALL_FAIL"
    ;;
esac
