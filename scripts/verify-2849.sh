#!/usr/bin/env bash
# verify-2849.sh — Evidence Contract 执行器（#2849 登录身份按组织域拆分 / 网点域技师下线）。
#
# 用法：bash scripts/verify-2849.sh <r1|r2|r3|r4|r5|r6|r7|r8|selfcheck>
#
#   r1 → docs/evidence/2849/R1-scope-predicate.txt     （技师域判定单点 8 例）
#   r2 → docs/evidence/2849/R2-permission-surface.txt  （商户级技师报价/接管/受理权限面）
#   r3 → docs/evidence/2849/R3-write-path.txt          （网点域写入 6 拒绝 + 2 商户正例）
#   r4 → docs/evidence/2849/R4-identity-render.txt     （身份选择页真实 render，DOM 断言）
#   r5 → docs/evidence/2849/R5-badge-owner.txt         （徽标文案单一 owner 6 例）
#   r6 → docs/evidence/2849/R6-doc-contract.txt        （api.md / ui.md 口径）
#   r7 → docs/evidence/2849/R7-visible-orgs.txt        （可见范围：商户技师子树 / 其余不变）
#   r8 → docs/evidence/2849/R8-invite-lifecycle.txt    （三条接受路径 + 混合批次 + 商户正例）
#
# 每份额产物首行：`# build=1.0.<fix 短码> # commit=<fix 完整 sha> # dirty=<true|false>`，第二行 `# tree=<HEAD sha>`
# 其余行为可 grep 的 TOKEN=VALUE 断言行 + `# RESULT=PASS`；dirty=true 判失败。
# #3046/#3125：source scripts/verify-lib.sh；产物首行 verify_lib_provenance、末行 verify_lib_finish 对账；
# selfcheck 只做接线自检（不触发工具链/重命令，不写产物）。
# #3125 R1（fixreview）：provenance 必须先算到变量再落盘（直接重定向进 tracked 产物会让
# lib 的 dirty 判定看到刚被截断的已跟踪文件 → 恒 dirty=true）。
# 重命令（go test / vitest）经 host 锁（scripts/heavy-run.sh，#2651）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="72cca8e61295dde75a61dd4f9b66b87947e32f04"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

ISSUE=2849
EDIR="docs/evidence/$ISSUE"
SCRATCH="$ROOT/tmp/evidence-$ISSUE"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|selfcheck) ;;
  *)
    echo "Usage: bash scripts/verify-2849.sh r1|r2|r3|r4|r5|r6|r7|r8|selfcheck" >&2
    exit 2
    ;;
esac

# #3125：接线自检 —— 不执行重命令，只验证 verify-lib 接线（provenance + 合同对账）。
if [ "${MODE:-}" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

# 工具缺失 = INFRA_MISSING（不得打印 PASS）。
if ! command -v go >/dev/null 2>&1; then
  echo "INFRA_MISSING:go" >&2
  exit 2
fi

FIX_REF="${FIX_REF:-}"
if [ -z "$FIX_REF" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
[ -n "$FIX_REF" ] || FIX_REF="$(git rev-parse HEAD)"
COMMIT="$(git rev-parse "$FIX_REF")"
BASE_REF="${BASE_REF:-origin/develop}"

# 测试库：默认本机 15433（可用 POSTGRES_* 覆盖）；TUNELOOP_TEST_DB 仅用于无 TestMain 的包。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
if [ -n "${TUNELOOP_TEST_DB:-}" ]; then
  export TUNELOOP_DB="$TUNELOOP_TEST_DB"
fi

mkdir -p "$EDIR" "$SCRATCH"

NODE_BIN=""
for cand in "$HOME/.nvm/versions/node/v22.22.3/bin" "$HOME/.nvm/versions/node/v22.23.5/bin"; do
  if [ -x "$cand/node" ]; then NODE_BIN="$cand"; break; fi
done

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-3600}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' ':!frontend-mobile/node_modules' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

header() {
  # #3125 R1：先算 provenance（干净树口径），再截断/写入 tracked 产物。
  local line
  mkdir -p "$(dirname "$1")"
  # Plan §7：首行 provenance（#3046 lib），随后 `# tree=<HEAD sha>`（生成时刻的实际树）。
  line="$(FIX_REF="$COMMIT" verify_lib_provenance "$ISSUE")" || return 2
  printf '%s\n' "$line" > "$1"
  printf '# tree=%s\n' "$(git rev-parse HEAD)" >> "$1"
}

token_is() { grep -Fxq "$2=$3" "$1"; }

assert_token() { # <artifact> <token> <expected> <fails>
  local artifact="$1" tok="$2" want="$3" fails="${4:-0}"
  if token_is "$artifact" "$tok" "$want"; then echo "$fails"; else echo $((fails + 1)); fi
}

collect_tokens() { # <artifact> <log> <prefix>
  grep -oE "${3}_[A-Z0-9_]+=[^[:space:]]+" "$2" 2>/dev/null | sort -u >> "$1" || true
}

finish() {
  local artifact="$1" row="$2" fails="$3" rc
  if [ "$fails" = "0" ] && [ "$(dirty_flag)" = "false" ]; then
    printf '%s_OK=1\n' "$row" >> "$artifact"
    verify_lib_finish "$ISSUE" | tee -a "$artifact"
    rc=${PIPESTATUS[0]}
    echo "ARTIFACT:$artifact"
    sed -n '2,$p' "$artifact" | sed 's/^/  /'
    if [ "$rc" = "0" ]; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; fi
    return "$rc"
  fi
  printf '# FAIL=%s dirty=%s\n' "$fails" "$(dirty_flag)" >> "$artifact"
  verify_lib_result fail | tee -a "$artifact"
  echo "ARTIFACT:$artifact"
  sed -n '2,$p' "$artifact" | sed 's/^/  /'
  echo "RESULT: FAIL"
  return 1
}

require_node() {
  if [ -z "$NODE_BIN" ]; then
    echo "INFRA_MISSING:node-v22" >&2
    exit 2
  fi
}

# ---------------------------------------------------------------- Go rows
go_row() { # <artifact> <log> <pkg> <run-regex>
  local artifact="$1" log="$2" pkg="$3" pattern="$4"
  local rc
  ( cd backend && run_heavy go test "$pkg" -run "$pattern" -count=1 -v ) > "$log" 2>&1
  rc=$?
  grep -E '^[A-Z][A-Z0-9_]+=[^[:space:]]+$' "$log" >> "$artifact" || true
  printf 'BUILD_EXIT=%d\n' "$rc" >> "$artifact"
  echo "$rc"
}

row_r1() {
  local artifact="$EDIR/R1-scope-predicate.txt" log="$SCRATCH/r1.log" fails=0
  header "$artifact"
  local rc
  rc="$(go_row "$artifact" "$log" ./services '^TestTechnicianScope2849$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  fails="$(assert_token "$artifact" BUILD_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" SCOPE_CASES 8 "$fails")"
  fails="$(assert_token "$artifact" SCOPE_MISMATCH 0 "$fails")"
  finish "$artifact" R1 "$fails"
}

row_r2() {
  local artifact="$EDIR/R2-permission-surface.txt" log="$SCRATCH/r2.log" fails=0
  header "$artifact"
  local rc
  rc="$(go_row "$artifact" "$log" ./handlers '^TestTechnicianScope2849Handlers$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for tok in QUOTE_SAME_MERCHANT_ALLOW QUOTE_CROSS_MERCHANT_DENY TAKEOVER_SAME_MERCHANT_ALLOW \
             TAKEOVER_CROSS_MERCHANT_DENY REQ_ACCEPT_SAME_MERCHANT_ALLOW ACCEPT_REPAIR_SAME_MERCHANT_ALLOW \
             ACCEPT_REPAIR_CROSS_MERCHANT_DENY LEGACY_SITE_TECH_ALLOW; do
    fails="$(assert_token "$artifact" "$tok" 1 "$fails")"
  done
  fails="$(assert_token "$artifact" R2_MISMATCH 0 "$fails")"
  # 红样：base 的 quote.go 没有商户技师分支（旧实现只认 site_members 技师行）→ 判 1。
  if git show "${BASE_REF}:backend/handlers/quote.go" 2>/dev/null | grep -q 'merchantTechnicianCoversSite'; then
    printf 'BASE_SITE_TECH_ALLOWED=0\n' >> "$artifact"
    fails=$((fails + 1))
  else
    printf 'BASE_SITE_TECH_ALLOWED=1\n' >> "$artifact"
  fi
  finish "$artifact" R2 "$fails"
}

row_r3() {
  local artifact="$EDIR/R3-write-path.txt" log="$SCRATCH/r3.log" fails=0
  header "$artifact"
  local rc
  rc="$(go_row "$artifact" "$log" ./handlers '^TestTechnicianWritePath2849$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for tok in SITE_STAFF_TECH_DENY SITE_ADD_MEMBER_TECH_DENY SITE_ADD_MEMBER_ROLESET_TECH_DENY \
             SITE_ROLE_PUT_TECH_DENY SITE_APPLY_TECH_DENY SITE_INVITE_SEND_TECH_DENY \
             SITE_USER_PUT_TECH_DENY SITE_USER_TRANSFER_TECH_DENY \
             MERCHANT_TECH_CREATE_ALLOW MERCHANT_INVITE_TECH_ALLOW; do
    fails="$(assert_token "$artifact" "$tok" 1 "$fails")"
  done
  fails="$(assert_token "$artifact" R3_MISMATCH 0 "$fails")"
  finish "$artifact" R3 "$fails"
}

row_r7() {
  local artifact="$EDIR/R7-visible-orgs.txt" log="$SCRATCH/r7.log" fails=0
  header "$artifact"
  local rc
  rc="$(go_row "$artifact" "$log" ./middleware '^TestVisibleOrgIDs2849$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for pair in VIS_MERCHANT_TECH_ORGS=4 VIS_MERCHANT_TECH_CROSS_MERCHANT=0 VIS_SITE_TECH_ORGS=1 \
              VIS_SITE_STAFF_ORGS=1 VIS_MERCHANT_ADMIN_ORGS=4 VIS_CUSTOMER_ORGS=0 \
              TECH_BUSINESS_ROLE=site_member VIS_MISMATCH=0; do
    fails="$(assert_token "$artifact" "${pair%%=*}" "${pair#*=}" "$fails")"
  done
  # 红样：base 的 SiteMember 分支一律返回 [orgID]（无商户技师扩展）→ 判 1。
  if git show "${BASE_REF}:backend/middleware/iam.go" 2>/dev/null | grep -q 'IsMerchantLevelTechnician'; then
    printf 'BASE_MERCHANT_TECH_ORGS=4\n' >> "$artifact"
    fails=$((fails + 1))
  else
    printf 'BASE_MERCHANT_TECH_ORGS=1\n' >> "$artifact"
  fi
  finish "$artifact" R7 "$fails"
}

row_r8() {
  local artifact="$EDIR/R8-invite-lifecycle.txt" log="$SCRATCH/r8.log" fails=0
  header "$artifact"
  local rc
  rc="$(go_row "$artifact" "$log" ./handlers '^(TestTechnicianInviteAcceptance2849|TestTechnicianInviteCallbackMixed2849|TestIAMCallback_SiteTechnicianInviteRejected_2849)$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for tok in ACCEPT_INVITE_CODE_TECH_DENY ACCEPT_INVITATION_CODE_TECH_DENY ACCEPT_IAM_CALLBACK_TECH_DENY \
             ACCEPT_TECH_NO_SITE_MEMBER ACCEPT_TECH_INVITE_PENDING ACCEPT_TECH_NO_IAM_BIND \
             ACCEPT_MIXED_BOUND ACCEPT_MERCHANT_TECH_ALLOW ACCEPT_CALLBACK_FAULT_KEEPS_500; do
    fails="$(assert_token "$artifact" "$tok" 1 "$fails")"
  done
  fails="$(assert_token "$artifact" R8_MISMATCH 0 "$fails")"
  # 红样：base 的 bindInvitee 没有网点域技师哨兵 → 判 1。
  if git show "${BASE_REF}:backend/handlers/staff_invite.go" 2>/dev/null | grep -q 'ErrSiteScopeTechnician'; then
    printf 'BASE_SITE_INVITE_ACCEPT_TECH_ALLOWED=0\n' >> "$artifact"
    fails=$((fails + 1))
  else
    printf 'BASE_SITE_INVITE_ACCEPT_TECH_ALLOWED=1\n' >> "$artifact"
  fi
  finish "$artifact" R8 "$fails"
}

# ---------------------------------------------------------------- frontend rows
row_r4() {
  require_node
  local artifact="$EDIR/R4-identity-render.txt" log="$SCRATCH/r4.log" fails=0
  header "$artifact"
  local rc
  ( cd frontend-mobile && PATH="$NODE_BIN:$PATH" run_heavy ./node_modules/.bin/vitest run \
      --config vitest.config.js scripts/page-smoke/account-select-2849.test.jsx ) > "$log" 2>&1
  rc=$?
  [ "$rc" = "0" ] || fails=$((fails + 1))
  grep -E '^(ITEMS|ITEM_[A-Z_]+|MERGED_ITEM|CUSTOMER_ROLE)=' "$log" | sort -u >> "$artifact" || true
  fails="$(assert_token "$artifact" ITEMS 3 "$fails")"
  fails="$(assert_token "$artifact" MERGED_ITEM 0 "$fails")"
  fails="$(assert_token "$artifact" 'ITEM_SITE_LABEL' '卡丹萨 · 卡丹萨西铁营' "$fails")"
  fails="$(assert_token "$artifact" 'ITEM_MERCHANT_LABEL' '卡丹萨' "$fails")"
  fails="$(assert_token "$artifact" 'ITEM_MERCHANT_ROLE' '维修师傅' "$fails")"
  fails="$(assert_token "$artifact" 'ITEM_SITE_ROLE' '网点管理员' "$fails")"
  fails="$(assert_token "$artifact" 'CUSTOMER_ROLE' '顾客身份' "$fails")"
  # 红样：base 的副标题只吃 functional_roles（商户技师会回退「员工身份」）→ 判 1。
  if git show "${BASE_REF}:frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx" 2>/dev/null \
      | grep -q 'identityRoleText'; then
    printf 'BASE_SUBTITLE_FN_ONLY=0\n' >> "$artifact"
    fails=$((fails + 1))
  else
    printf 'BASE_SUBTITLE_FN_ONLY=1\n' >> "$artifact"
  fi
  finish "$artifact" R4 "$fails"
}

row_r5() {
  require_node
  local artifact="$EDIR/R5-badge-owner.txt" log="$SCRATCH/r5.log" fails=0
  header "$artifact"
  # vitest include 只匹配 *.test.jsx；R5 的纯函数表驱动用例是 .test.js（计划口径），
  # 因此用 tmp/ 下的临时 config 复用同一套 setup 并只收本用例（不提交）。
  local cfg="$ROOT/frontend-mobile/tmp/vitest-2849-r5.config.mjs"
  mkdir -p "$(dirname "$cfg")"
  cat > "$cfg" <<'CFG'
import { defineConfig } from 'vitest/config'
import react from '@vitejs/plugin-react'
import path from 'path'

const root = process.cwd()

export default defineConfig({
  plugins: [react()],
  resolve: {
    alias: {
      '@tarojs/components': path.resolve(root, 'src/taro-shim.js'),
      '@tarojs/taro': path.resolve(root, 'scripts/page-smoke/taro-stub.js'),
    },
  },
  test: {
    environment: 'jsdom',
    globals: true,
    setupFiles: ['scripts/page-smoke/setup.js'],
    include: ['scripts/page-smoke/identity-2849.test.js'],
    css: false,
  },
})
CFG
  local rc
  ( cd frontend-mobile && PATH="$NODE_BIN:$PATH" run_heavy ./node_modules/.bin/vitest run \
      --config "$cfg" ) > "$log" 2>&1
  rc=$?
  [ "$rc" = "0" ] || fails=$((fails + 1))
  grep -E '^BADGE_[A-Z_]+=' "$log" | sort -u >> "$artifact" || true
  fails="$(assert_token "$artifact" BADGE_CASES 6 "$fails")"
  fails="$(assert_token "$artifact" BADGE_MISMATCH 0 "$fails")"
  # 页面级（Round 1 Audit Bug 1）：weapp「我的」徽标必须消费 JWT `role`。
  # 报障输入 = 商户级技师（fn_roles 为空、无 site_members 行）→ 徽标「卡丹萨 · 维修师傅」，
  # 旧实现回退「卡丹萨 · 员工」。
  local log_page="$SCRATCH/r5-page.log"
  local rc_page=0
  ( cd frontend-mobile && PATH="$NODE_BIN:$PATH" run_heavy ./node_modules/.bin/vitest run \
      --config vitest.config.js scripts/page-smoke/profile-badge-2849.test.jsx ) > "$log_page" 2>&1
  rc_page=$?
  [ "$rc_page" = "0" ] || fails=$((fails + 1))
  grep -E '^WEAPP_BADGE_[A-Z_]+=' "$log_page" | sort -u >> "$artifact" || true
  fails="$(assert_token "$artifact" WEAPP_BADGE_TECH 1 "$fails")"
  fails="$(assert_token "$artifact" WEAPP_BADGE_FALLBACK_EMPLOYEE 0 "$fails")"
  finish "$artifact" R5 "$fails"
}

# ---------------------------------------------------------------- doc row
row_r6() {
  local artifact="$EDIR/R6-doc-contract.txt" fails=0
  local apidoc="$ROOT/docs/spec/api/api.md" uidoc="$ROOT/docs/spec/ui/ui.md"
  header "$artifact"

  local merchant_tech=0 site_role_tech=0 ui_dropdown_tech=0 ui_badge_tech=0
  grep -q '技师为\*\*商户级\*\*角色' "$apidoc" && merchant_tech=1
  if grep -q '角色：site_member / site_admin / repair_technician' "$apidoc"; then site_role_tech=1; fi
  if grep -q 'site_admin`/`site_member`/`repair_technician`（#2849\|过滤 `site_admin`/`site_member`/`repair_technician`' "$uidoc"; then
    ui_dropdown_tech=1
  fi
  grep -q '商户级技师' "$uidoc" && ui_badge_tech=1

  printf 'DOC_API_MERCHANT_TECH=%s\n' "$merchant_tech" >> "$artifact"
  printf 'DOC_API_SITE_ROLE_TECH=%s\n' "$site_role_tech" >> "$artifact"
  printf 'DOC_UI_SITE_DROPDOWN_TECH=%s\n' "$ui_dropdown_tech" >> "$artifact"
  printf 'DOC_UI_BADGE_TECH=%s\n' "$ui_badge_tech" >> "$artifact"

  [ "$merchant_tech" = "1" ] || fails=$((fails + 1))
  [ "$site_role_tech" = "0" ] || fails=$((fails + 1))
  [ "$ui_dropdown_tech" = "0" ] || fails=$((fails + 1))
  [ "$ui_badge_tech" = "1" ] || fails=$((fails + 1))
  finish "$artifact" R6 "$fails"
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
  r7) row_r7 ;;
  r8) row_r8 ;;
esac
