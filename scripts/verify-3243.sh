#!/usr/bin/env bash
# verify-3243.sh — Evidence Contract 执行器（#3243 登录点选择展示口径统一）。
#
# 用法：bash scripts/verify-3243.sh <r1|r2|r3|r4|r5|r6|r7|r8|selfcheck|gate>
#
#   r1 → docs/evidence/3243/R1-label.txt    （label 基名 / IAM 覆盖 / 冲突升级 / 第 4 级 + 兜底唯一 / legacy）
#   r2 → docs/evidence/3243/R2-order.txt    （rank 0/1 + 三级全序 + 幂等）
#   r3 → docs/evidence/3243/R3-badges.txt   （同组织多角色合并 + 徽标并集）
#   r4 → docs/evidence/3243/R4-payload.txt  （GET /api/auth/wx-accounts 契约）
#   r5 → docs/evidence/3243/R5-render.txt   （weapp 登录点页 / 合并成功页真实 render，DOM 断言）
#   r6 → docs/evidence/3243/R6-eslint.txt   （四个前端改动文件 ESLint，no-undef=0）
#   r7 → docs/evidence/3243/R7-build.txt    （backend 全包编译）
#   r8 → docs/evidence/3243/R8-docs.txt     （ui.md / api.md / cases / iam-notes 口径）
#   gate → 供 pre-ready `--affected-cmd` 复用：`go build ./...` + 定向回归
#          （自带测试库环境变量；不写 artifact、不污染工作树）
#
# #3046：source scripts/verify-lib.sh；产物首行 verify_lib_provenance、末行
# verify_lib_finish 对账（合同 token 只来自 docs/evidence/3243/plan.md）。
# provenance 必须先算到变量再落盘（#3125 R1），否则 tracked 产物被截断会让 dirty 恒 true。
# 重命令（go test / go build / vitest / eslint）经 scripts/heavy-run.sh（#2651）。
#
# 注意：`verify_lib_finish` 对账的是**整份合同**（R1–R8），因此首次落盘时若其他行
# 仍是旧产物会判红；按 r1..r8 顺序跑完一遍再跑第二遍即可全绿（header 每次截断重写）。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

ISSUE=3243
EDIR="docs/evidence/$ISSUE"
SCRATCH="$ROOT/tmp/evidence-$ISSUE"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|selfcheck|gate) ;;
  *)
    echo "Usage: bash scripts/verify-3243.sh r1|r2|r3|r4|r5|r6|r7|r8|selfcheck|gate" >&2
    exit 2
    ;;
esac

if [ "$MODE" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

# gate 模式：供 pre-ready 的 --affected-cmd 复用（不落盘任何 artifact、不污染工作树）。
# 定向测试需要测试库环境变量，脚本已在下方统一导出；把这条封装留在这里，
# 避免 gate 命令行内联 `POSTGRES_*`（那会把本机细节抄进报告）。
if [ "$MODE" = "gate" ]; then
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  rc=0
  ( cd backend && go build ./... ) || rc=1
  echo "GO_BUILD_EXIT=$rc"
  ( cd backend && go test ./handlers \
      -run 'TestWxIdentityLabel3243|TestWxIdentityOrder3243|TestWxIdentityMergeBadges3243|TestWxAccountsLoginPointsPayload3243|TestWxAccounts_ContextLabel' \
      -count=1 ) || rc=1
  echo "AFFECTED_EXIT=$rc"
  exit "$rc"
fi

FIX_REF="${FIX_REF:-}"
if [ -z "$FIX_REF" ]; then
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
[ -n "$FIX_REF" ] || FIX_REF="$(git rev-parse HEAD)"
COMMIT="$(git rev-parse "$FIX_REF")"

# 测试库：默认本机 15433（可用 POSTGRES_* 覆盖）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

mkdir -p "$EDIR" "$SCRATCH"

NODE_BIN=""
for cand in "$HOME/.nvm/versions/node/v22.22.3/bin" "$HOME/.nvm/versions/node/v22.23.5/bin"; do
  if [ -x "$cand/node" ]; then NODE_BIN="$cand"; break; fi
done
if [ -z "$NODE_BIN" ] && command -v node >/dev/null 2>&1; then
  # 回退：系统 node 若已是 v22 LTS（Taro 不支持 v24）同样可用。
  if [ "$(node -v 2>/dev/null | sed 's/^v//; s/\..*//')" = "22" ]; then
    NODE_BIN="$(dirname "$(command -v node)")"
  fi
fi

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
  local line
  mkdir -p "$(dirname "$1")"
  line="$(FIX_REF="$COMMIT" verify_lib_provenance "$ISSUE")" || return 2
  printf '%s\n' "$line" > "$1"
  printf '# tree=%s\n' "$(git rev-parse HEAD)" >> "$1"
}

token_is() { grep -Fxq "$2=$3" "$1"; }

assert_token() { # <artifact> <token> <expected> <fails>
  local artifact="$1" tok="$2" want="$3" fails="${4:-0}"
  if token_is "$artifact" "$tok" "$want"; then echo "$fails"; else echo $((fails + 1)); fi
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

require_go() {
  if ! command -v go >/dev/null 2>&1; then
    echo "INFRA_MISSING:go" >&2
    exit 2
  fi
}

collect_log_tokens() { # <artifact> <log> <ERE>
  grep -oE "$3" "$2" 2>/dev/null | sed 's/[[:space:]]*$//' | sort -u >> "$1" || true
}

# ---------------------------------------------------------------- Go rows
go_row() { # <artifact> <log> <pkg> <run-regex>
  local artifact="$1" log="$2" pkg="$3" pattern="$4"
  local rc
  ( cd backend && run_heavy go test "$pkg" -run "$pattern" -count=1 -v ) > "$log" 2>&1
  rc=$?
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"
  echo "$rc"
}

row_r1() {
  local artifact="$EDIR/R1-label.txt" log="$SCRATCH/r1.log" fails=0 rc
  header "$artifact"
  rc="$(go_row "$artifact" "$log" ./handlers '^TestWxIdentityLabel3243$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  collect_log_tokens "$artifact" "$log" '(LBL_[A-Z_0-9]+)=[0-9]+'
  fails="$(assert_token "$artifact" GO_TEST_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" LBL_ORG_BASE_OK 1 "$fails")"
  fails="$(assert_token "$artifact" LBL_PRIMARY_OVERRIDE 1 "$fails")"
  fails="$(assert_token "$artifact" LBL_COLLISION_PAIR 2 "$fails")"
  fails="$(assert_token "$artifact" LBL_FALLBACK_OK 1 "$fails")"
  fails="$(assert_token "$artifact" LBL_LEGACY_SITE 1 "$fails")"
  fails="$(assert_token "$artifact" LBL_LEGACY_MERCHANT 1 "$fails")"
  fails="$(assert_token "$artifact" LBL_LEGACY_NOT_CUSTOMER 1 "$fails")"
  fails="$(assert_token "$artifact" LBL_UNIQUE_OK 1 "$fails")"
  fails="$(assert_token "$artifact" LBL_SAME_ORG_UNIQUE 1 "$fails")"
  finish "$artifact" R1 "$fails"
}

row_r2() {
  local artifact="$EDIR/R2-order.txt" log="$SCRATCH/r2.log" fails=0 rc
  header "$artifact"
  rc="$(go_row "$artifact" "$log" ./handlers '^TestWxIdentityOrder3243$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  collect_log_tokens "$artifact" "$log" '(ORD_[A-Z_0-9]+)=[0-9]+'
  fails="$(assert_token "$artifact" GO_TEST_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" ORD_COUNT 5 "$fails")"
  fails="$(assert_token "$artifact" ORD_RANKS_OK 1 "$fails")"
  fails="$(assert_token "$artifact" ORD_CUSTOMER_LAST 1 "$fails")"
  fails="$(assert_token "$artifact" ORD_IDEMPOTENT 1 "$fails")"
  fails="$(assert_token "$artifact" ORD_TIE_USER 1 "$fails")"
  finish "$artifact" R2 "$fails"
}

row_r3() {
  local artifact="$EDIR/R3-badges.txt" log="$SCRATCH/r3.log" fails=0 rc
  header "$artifact"
  rc="$(go_row "$artifact" "$log" ./handlers '^TestWxIdentityMergeBadges3243$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  collect_log_tokens "$artifact" "$log" '(MRG_[A-Z_0-9]+)=[0-9]+'
  fails="$(assert_token "$artifact" GO_TEST_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" MRG_POINTS 1 "$fails")"
  fails="$(assert_token "$artifact" MRG_BADGE_COUNT 2 "$fails")"
  fails="$(assert_token "$artifact" MRG_ADMIN_IMPLIES 1 "$fails")"
  fails="$(assert_token "$artifact" MRG_CUSTOMER_BADGE 1 "$fails")"
  finish "$artifact" R3 "$fails"
}

row_r4() {
  local artifact="$EDIR/R4-payload.txt" log="$SCRATCH/r4.log" fails=0 rc
  header "$artifact"
  rc="$(go_row "$artifact" "$log" ./handlers '^TestWxAccountsLoginPointsPayload3243$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  collect_log_tokens "$artifact" "$log" '(PAY_[A-Z_0-9]+)=[0-9]+'
  fails="$(assert_token "$artifact" GO_TEST_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" PAY_CONTEXTS 4 "$fails")"
  fails="$(assert_token "$artifact" PAY_RANKS_OK 1 "$fails")"
  fails="$(assert_token "$artifact" PAY_BADGES 1 "$fails")"
  fails="$(assert_token "$artifact" PAY_LABEL_ORG 1 "$fails")"
  fails="$(assert_token "$artifact" PAY_FIELDS_KEPT 1 "$fails")"
  fails="$(assert_token "$artifact" PAY_LEGACY_NOT_CUSTOMER 1 "$fails")"
  fails="$(assert_token "$artifact" PAY_CONTEXT_KEYS_KEPT 1 "$fails")"
  finish "$artifact" R4 "$fails"
}

# ---------------------------------------------------------------- frontend rows
row_r5() {
  require_node
  local artifact="$EDIR/R5-render.txt" log="$SCRATCH/r5.log" fails=0 rc
  header "$artifact"
  ( cd frontend-mobile && PATH="$NODE_BIN:$PATH" run_heavy ./node_modules/.bin/vitest run \
      --config vitest.config.js \
      scripts/page-smoke/account-select-3243.test.jsx \
      scripts/page-smoke/account-select-2849.test.jsx \
      scripts/page-smoke/bind-needs-merge.test.jsx ) > "$log" 2>&1
  rc=$?
  printf 'VITEST_EXIT=%d\n' "$rc" >> "$artifact"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  collect_log_tokens "$artifact" "$log" '(UI_[A-Z_0-9]+)=[0-9]+'
  fails="$(assert_token "$artifact" VITEST_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" UI_ITEMS 4 "$fails")"
  fails="$(assert_token "$artifact" UI_CUSTOMER_LAST 1 "$fails")"
  fails="$(assert_token "$artifact" UI_CURRENT_BADGE 1 "$fails")"
  fails="$(assert_token "$artifact" UI_CURRENT_BUTTON 1 "$fails")"
  fails="$(assert_token "$artifact" UI_CURRENT_NOOP 1 "$fails")"
  fails="$(assert_token "$artifact" UI_BADGE_TEXT 1 "$fails")"
  fails="$(assert_token "$artifact" UI_BADGE_FALLBACK 1 "$fails")"
  fails="$(assert_token "$artifact" UI_COMPARATOR_IDEMPOTENT 1 "$fails")"
  fails="$(assert_token "$artifact" UI_REGRESSION 1 "$fails")"
  fails="$(assert_token "$artifact" UI_CROSS_ACCOUNT_ORDER 1 "$fails")"
  fails="$(assert_token "$artifact" UI_RANK_NULL_FALLBACK 1 "$fails")"
  fails="$(assert_token "$artifact" UI_BIND_COPY 1 "$fails")"
  finish "$artifact" R5 "$fails"
}

row_r6() {
  require_node
  local artifact="$EDIR/R6-eslint.txt" log="$SCRATCH/r6.log" fails=0 rc=0
  header "$artifact"
  local files=(
    src/pages-weapp/account-select/AccountSelect.jsx
    src/utils/accountSelect.mjs
    src/pages-weapp/Profile.jsx
    src/pages-weapp/bind/Bind.jsx
  )
  local json
  json="$( cd frontend-mobile && PATH="$NODE_BIN:$PATH" run_heavy ./node_modules/.bin/eslint "${files[@]}" -f json 2>"$log" )" || rc=$?
  local no_undef=-1
  no_undef="$(printf '%s' "$json" | "$NODE_BIN/node" -e '
    let s="";
    process.stdin.on("data", (d) => { s += d; });
    process.stdin.on("end", () => {
      try {
        const report = JSON.parse(s);
        let n = 0;
        for (const file of report) for (const m of (file.messages || [])) if (m.ruleId === "no-undef") n++;
        process.stdout.write(String(n));
      } catch { process.stdout.write("-1"); }
    });
  ')"
  printf 'LINT_EXIT=%d\n' "$rc" >> "$artifact"
  printf 'LINT_NO_UNDEF=%s\n' "$no_undef" >> "$artifact"
  printf 'LINT_FILE_COUNT=%d\n' "${#files[@]}" >> "$artifact"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  fails="$(assert_token "$artifact" LINT_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" LINT_NO_UNDEF 0 "$fails")"
  fails="$(assert_token "$artifact" LINT_FILE_COUNT 4 "$fails")"
  finish "$artifact" R6 "$fails"
}

row_r7() {
  require_go
  local artifact="$EDIR/R7-build.txt" log="$SCRATCH/r7.log" fails=0 rc
  header "$artifact"
  ( cd backend && run_heavy go build ./... ) > "$log" 2>&1
  rc=$?
  printf 'BUILD_EXIT=%d\n' "$rc" >> "$artifact"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  fails="$(assert_token "$artifact" BUILD_EXIT 0 "$fails")"
  finish "$artifact" R7 "$fails"
}

# ---------------------------------------------------------------- doc row
row_r8() {
  local artifact="$EDIR/R8-docs.txt" fails=0
  local apidoc="$ROOT/docs/spec/api/api.md"
  local uidoc="$ROOT/docs/spec/ui/ui.md"
  local casedoc="$ROOT/docs/cases/account-select.md"
  local iamdoc="$ROOT/docs/topics/iam/iam-notes.md"
  header "$artifact"

  local ui_point=0 ui_label=0 ui_order=0 ui_badge=0 ui_current=0
  local api_label=0 api_rank=0 api_badge=0 api_collision=0
  local case_doc=0 iam_doc=0 pc_doc=0
  local doc_fallback=0 doc_same_org=0 doc_entry_cases=0 doc_entry_spec=0 doc_entry_pc=0

  grep -q '登录点模型（D1）' "$uidoc" && ui_point=1
  grep -q 'D2 label 规则' "$uidoc" && ui_label=1
  grep -q 'D3 排序契约' "$uidoc" && ui_order=1
  grep -q 'D4 角色徽标' "$uidoc" && ui_badge=1
  grep -q 'D5 当前登录点' "$uidoc" && ui_current=1

  grep -q 'label 规则（D2' "$apidoc" && api_label=1
  grep -q 'rank（D3 机器可读排序键）' "$apidoc" && api_rank=1
  grep -q 'role_badges（D4 角色徽标）' "$apidoc" && api_badge=1
  grep -q '冲突消解' "$apidoc" && api_collision=1

  grep -q '登录点模型' "$casedoc" && grep -q 'rank 0/1' "$casedoc" && case_doc=1
  grep -q '维修师由 `functional_roles`（`repair_technician`）承载' "$iamdoc" && iam_doc=1
  grep -q 'beaconiam#534' "$uidoc" && grep -q 'beaconiam#534' "$apidoc" && pc_doc=1

  # Rev 3：末级 `#` 格式把「文档口径 ↔ 实现」绑在同一行（漏改任一侧即判 0）。
  local impl="$ROOT/backend/handlers/wx_identity_display.go"
  if grep -q '#<org_id 前 8 位>' "$uidoc" \
    && grep -q '#<org_id 前 8 位>' "$apidoc" \
    && grep -q 'wxIdentityShortOrgID(orgID, 8)' "$impl" \
    && grep -q 'return "#" + short' "$impl"; then
    doc_fallback=1
  fi
  # Rev 3：第 4 级 `基名 · #<user_id 前 4 位>` 必须在 ui.md 与 api.md 同文。
  if grep -q 'user_id 前 4 位' "$uidoc" && grep -q 'user_id 前 4 位' "$apidoc"; then
    doc_same_org=1
  fi
  # Rev 3：6 份在用用例文档无「切换身份」残留，且入口名统一为「切换登录点」。
  local entry_residual=0 c
  for c in "$ROOT/docs/cases/cases.md" "$ROOT/docs/cases/navigation.md" \
           "$ROOT/docs/cases/organization.md" "$ROOT/docs/cases/profile.md" \
           "$ROOT/docs/cases/h5-weapp-differences.md" "$casedoc"; do
    grep -q '切换身份' "$c" && entry_residual=$((entry_residual + 1))
  done
  if [ "$entry_residual" = "0" ] && grep -q '切换登录点' "$casedoc"; then
    doc_entry_cases=1
  fi
  # Rev 3：规格/主题文档仅 ui.md 的「已废弃」历史行保留旧名，其余零残留。
  local spec_residual=0 s
  for s in "$apidoc" "$iamdoc" "$ROOT/docs/topics/wechat/wechat-login.md" \
           "$ROOT/docs/delete_user.md" "$ROOT/docs/ops/account-lifecycle.md"; do
    grep -q '切换身份' "$s" && spec_residual=$((spec_residual + 1))
  done
  local ui_residual
  ui_residual="$(grep -c '切换身份' "$uidoc" || true)"
  if [ "$spec_residual" = "0" ] && [ "$ui_residual" = "1" ] \
    && grep -q '原名「切换账户」/「切换身份」已废弃' "$uidoc"; then
    doc_entry_spec=1
  fi
  # Rev 3：PC 合并提示（用户可见落点）已改「切换登录点」。
  local pccopy="$ROOT/frontend-pc/src/components/WechatBinding.jsx"
  if grep -q '切换登录点' "$pccopy" && ! grep -q '切换身份' "$pccopy"; then
    doc_entry_pc=1
  fi

  printf 'DOC_UI_POINT=%s\n' "$ui_point" >> "$artifact"
  printf 'DOC_UI_LABEL=%s\n' "$ui_label" >> "$artifact"
  printf 'DOC_UI_ORDER=%s\n' "$ui_order" >> "$artifact"
  printf 'DOC_UI_BADGE=%s\n' "$ui_badge" >> "$artifact"
  printf 'DOC_UI_CURRENT=%s\n' "$ui_current" >> "$artifact"
  printf 'DOC_API_LABEL=%s\n' "$api_label" >> "$artifact"
  printf 'DOC_API_RANK=%s\n' "$api_rank" >> "$artifact"
  printf 'DOC_API_BADGE=%s\n' "$api_badge" >> "$artifact"
  printf 'DOC_API_COLLISION=%s\n' "$api_collision" >> "$artifact"
  printf 'DOC_CASE=%s\n' "$case_doc" >> "$artifact"
  printf 'DOC_IAM=%s\n' "$iam_doc" >> "$artifact"
  printf 'DOC_PC=%s\n' "$pc_doc" >> "$artifact"
  printf 'DOC_FALLBACK=%s\n' "$doc_fallback" >> "$artifact"
  printf 'DOC_SAME_ORG=%s\n' "$doc_same_org" >> "$artifact"
  printf 'DOC_ENTRY_CASES=%s\n' "$doc_entry_cases" >> "$artifact"
  printf 'DOC_ENTRY_SPEC=%s\n' "$doc_entry_spec" >> "$artifact"
  printf 'DOC_ENTRY_PC=%s\n' "$doc_entry_pc" >> "$artifact"

  for pair in DOC_UI_POINT=1 DOC_UI_LABEL=1 DOC_UI_ORDER=1 DOC_UI_BADGE=1 DOC_UI_CURRENT=1 \
              DOC_API_LABEL=1 DOC_API_RANK=1 DOC_API_BADGE=1 DOC_API_COLLISION=1 \
              DOC_CASE=1 DOC_IAM=1 DOC_PC=1 \
              DOC_FALLBACK=1 DOC_SAME_ORG=1 DOC_ENTRY_CASES=1 DOC_ENTRY_SPEC=1 DOC_ENTRY_PC=1; do
    fails="$(assert_token "$artifact" "${pair%%=*}" "${pair#*=}" "$fails")"
  done
  finish "$artifact" R8 "$fails"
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
