#!/usr/bin/env bash
# verify-3243.sh — Evidence Contract 执行器（#3243 登录身份选择展示口径统一）。
#
# 用法：bash scripts/verify-3243.sh <r1|r2|r3|r4|r5|r6|r7|selfcheck>
#
#   r1 → docs/evidence/3243/R1-label.txt    （label 基名 / 冲突消歧 / 回退）
#   r2 → docs/evidence/3243/R2-order.txt    （rank 0/1/2 + 组内字节序 + 幂等）
#   r3 → docs/evidence/3243/R3-payload.txt  （GET /api/auth/wx-accounts 契约）
#   r4 → docs/evidence/3243/R4-render.txt   （weapp 身份页真实 render，DOM 断言）
#   r5 → docs/evidence/3243/R5-eslint.txt   （两个前端源文件 ESLint，no-undef=0）
#   r6 → docs/evidence/3243/R6-build.txt    （backend 全包编译）
#   r7 → docs/evidence/3243/R7-docs.txt     （ui.md / api.md / cases 口径）
#
# #3046：source scripts/verify-lib.sh；产物首行 verify_lib_provenance、末行
# verify_lib_finish 对账（合同 token 只来自 docs/evidence/3243/plan.md）。
# provenance 必须先算到变量再落盘（#3125 R1），否则 tracked 产物被截断会让 dirty 恒 true。
# 重命令（go test / go build / vitest / eslint）经 scripts/heavy-run.sh（#2651）。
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
  r1|r2|r3|r4|r5|r6|r7|selfcheck) ;;
  *)
    echo "Usage: bash scripts/verify-3243.sh r1|r2|r3|r4|r5|r6|r7|selfcheck" >&2
    exit 2
    ;;
esac

if [ "$MODE" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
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
  printf 'BUILD_EXIT=%d\n' "$rc" >> "$artifact"
  echo "$rc"
}

row_r1() {
  local artifact="$EDIR/R1-label.txt" log="$SCRATCH/r1.log" fails=0 rc
  header "$artifact"
  rc="$(go_row "$artifact" "$log" ./handlers '^TestWxIdentityLabel3243$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  collect_log_tokens "$artifact" "$log" '(LABEL_[A-Z_0-9]+|RESPONSE_LABEL_UNIQUE|PER_ACCOUNT_DUPLICATE|GLOBAL_RANKS|GLOBAL_ACCOUNT_SEQ)=.*'
  fails="$(assert_token "$artifact" BUILD_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" 'LABEL_BASE' '海淀店' "$fails")"
  fails="$(assert_token "$artifact" 'LABEL_COLLIDE_A' 'cadenza · 卡丹萨乐器' "$fails")"
  fails="$(assert_token "$artifact" 'LABEL_COLLIDE_B' '卡丹萨 · 卡丹萨乐器' "$fails")"
  fails="$(assert_token "$artifact" 'LABEL_FALLBACK' 'org12345' "$fails")"
  fails="$(assert_token "$artifact" LABEL_UNIQUE 1 "$fails")"
  fails="$(assert_token "$artifact" PER_ACCOUNT_DUPLICATE 1 "$fails")"
  fails="$(assert_token "$artifact" RESPONSE_LABEL_UNIQUE 1 "$fails")"
  fails="$(assert_token "$artifact" GLOBAL_RANKS '0,0,1,2' "$fails")"
  finish "$artifact" R1 "$fails"
}

row_r2() {
  local artifact="$EDIR/R2-order.txt" log="$SCRATCH/r2.log" fails=0 rc
  header "$artifact"
  rc="$(go_row "$artifact" "$log" ./handlers '^TestWxIdentityOrder3243$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  collect_log_tokens "$artifact" "$log" '(ORDER_RANKS|CUSTOMER_LAST|TECH_AFTER_STAFF|ORDER_IDEMPOTENT)=.*'
  fails="$(assert_token "$artifact" BUILD_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" ORDER_RANKS '0,0,1,1,2' "$fails")"
  fails="$(assert_token "$artifact" CUSTOMER_LAST 1 "$fails")"
  fails="$(assert_token "$artifact" TECH_AFTER_STAFF 1 "$fails")"
  fails="$(assert_token "$artifact" ORDER_IDEMPOTENT 1 "$fails")"
  finish "$artifact" R2 "$fails"
}

row_r3() {
  local artifact="$EDIR/R3-payload.txt" log="$SCRATCH/r3.log" fails=0 rc
  header "$artifact"
  rc="$(go_row "$artifact" "$log" ./handlers '^TestWxAccountsIdentityPayload3243$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  collect_log_tokens "$artifact" "$log" '(CONTEXT_COUNT|CONTEXT_RANKS|GLOBAL_RANKS|RESPONSE_LABEL_UNIQUE|LABEL_FROM_ORG_NAME|FIELDS_KEPT)=.*'
  fails="$(assert_token "$artifact" BUILD_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" CONTEXT_COUNT 4 "$fails")"
  fails="$(assert_token "$artifact" CONTEXT_RANKS '0,0,1,2' "$fails")"
  fails="$(assert_token "$artifact" GLOBAL_RANKS '0,0,1,2' "$fails")"
  fails="$(assert_token "$artifact" RESPONSE_LABEL_UNIQUE 1 "$fails")"
  fails="$(assert_token "$artifact" LABEL_FROM_ORG_NAME 1 "$fails")"
  fails="$(assert_token "$artifact" FIELDS_KEPT 1 "$fails")"
  finish "$artifact" R3 "$fails"
}

# ---------------------------------------------------------------- frontend rows
row_r4() {
  require_node
  local artifact="$EDIR/R4-render.txt" log="$SCRATCH/r4.log" fails=0 rc
  header "$artifact"
  ( cd frontend-mobile && PATH="$NODE_BIN:$PATH" run_heavy ./node_modules/.bin/vitest run \
      --config vitest.config.js scripts/page-smoke/account-select-3243.test.jsx ) > "$log" 2>&1
  rc=$?
  [ "$rc" = "0" ] || fails=$((fails + 1))
  collect_log_tokens "$artifact" "$log" '(ITEMS|CURRENT_BADGE|CURRENT_ROW_LABEL|CURRENT_BUTTON|TECH_ITEM|MERGED_ITEM|RENDER_ORDER|NO_LOGIN_CURRENT_BADGE|NO_LOGIN_ITEMS)=.*'
  fails="$(assert_token "$artifact" ITEMS 4 "$fails")"
  fails="$(assert_token "$artifact" CURRENT_BADGE 1 "$fails")"
  fails="$(assert_token "$artifact" 'CURRENT_ROW_LABEL' '卡丹萨西铁营' "$fails")"
  fails="$(assert_token "$artifact" 'CURRENT_BUTTON' '当前' "$fails")"
  fails="$(assert_token "$artifact" TECH_ITEM 1 "$fails")"
  fails="$(assert_token "$artifact" MERGED_ITEM 0 "$fails")"
  fails="$(assert_token "$artifact" 'RENDER_ORDER' '顾客>卡丹萨>海淀店>卡丹萨西铁营' "$fails")"
  fails="$(assert_token "$artifact" NO_LOGIN_CURRENT_BADGE 0 "$fails")"
  finish "$artifact" R4 "$fails"
}

row_r5() {
  require_node
  local artifact="$EDIR/R5-eslint.txt" log="$SCRATCH/r5.log" fails=0 rc=0
  header "$artifact"
  local files=(src/pages-weapp/account-select/AccountSelect.jsx src/utils/accountSelect.mjs)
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
  printf 'ESLINT_EXIT=%d\n' "$rc" >> "$artifact"
  printf 'ESLINT_NO_UNDEF=%s\n' "$no_undef" >> "$artifact"
  printf 'ESLINT_FILES=%d\n' "${#files[@]}" >> "$artifact"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  fails="$(assert_token "$artifact" ESLINT_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" ESLINT_NO_UNDEF 0 "$fails")"
  fails="$(assert_token "$artifact" ESLINT_FILES 2 "$fails")"
  finish "$artifact" R5 "$fails"
}

row_r6() {
  require_go
  local artifact="$EDIR/R6-build.txt" log="$SCRATCH/r6.log" fails=0 rc
  header "$artifact"
  ( cd backend && run_heavy go build ./... ) > "$log" 2>&1
  rc=$?
  printf 'GO_BUILD_EXIT=%d\n' "$rc" >> "$artifact"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  fails="$(assert_token "$artifact" GO_BUILD_EXIT 0 "$fails")"
  finish "$artifact" R6 "$fails"
}

# ---------------------------------------------------------------- doc row
row_r7() {
  local artifact="$EDIR/R7-docs.txt" fails=0
  local apidoc="$ROOT/docs/spec/api/api.md"
  local uidoc="$ROOT/docs/spec/ui/ui.md"
  local casedoc="$ROOT/docs/cases/account-select.md"
  header "$artifact"

  local ui_label=0 ui_order=0 ui_current=0 api_label=0 api_order=0 case_doc=0 pc_followup=0
  local ui_scope=0 api_scope=0
  grep -q '基名 = IAM 组织名' "$uidoc" && ui_label=1
  grep -q '员工 → 维修师 → 顾客' "$uidoc" && ui_order=1
  grep -q '当前身份' "$uidoc" && ui_current=1
  grep -q '基名 = `org_name`' "$apidoc" && api_label=1
  grep -q '员工 0 / 维修师 1 / 顾客 2' "$apidoc" && api_order=1
  grep -q '当前身份' "$casedoc" && grep -q '员工 → 维修师 → 顾客' "$casedoc" && case_doc=1
  grep -q 'beaconiam#534' "$uidoc" && pc_followup=1
  grep -q '消歧与排序的作用域是整次响应' "$uidoc" && ui_scope=1
  grep -q '消歧与排序的作用域是整次响应' "$apidoc" && api_scope=1

  printf 'DOC_UI_LABEL_RULE=%s\n' "$ui_label" >> "$artifact"
  printf 'DOC_UI_ORDER_RULE=%s\n' "$ui_order" >> "$artifact"
  printf 'DOC_UI_CURRENT_BADGE=%s\n' "$ui_current" >> "$artifact"
  printf 'DOC_API_LABEL_RULE=%s\n' "$api_label" >> "$artifact"
  printf 'DOC_API_ORDER_RULE=%s\n' "$api_order" >> "$artifact"
  printf 'DOC_CASE_UPDATED=%s\n' "$case_doc" >> "$artifact"
  printf 'DOC_PC_FOLLOWUP=%s\n' "$pc_followup" >> "$artifact"
  printf 'DOC_UI_SCOPE_RULE=%s\n' "$ui_scope" >> "$artifact"
  printf 'DOC_API_SCOPE_RULE=%s\n' "$api_scope" >> "$artifact"

  for pair in DOC_UI_LABEL_RULE=1 DOC_UI_ORDER_RULE=1 DOC_UI_CURRENT_BADGE=1 \
              DOC_API_LABEL_RULE=1 DOC_API_ORDER_RULE=1 DOC_CASE_UPDATED=1 DOC_PC_FOLLOWUP=1 \
              DOC_UI_SCOPE_RULE=1 DOC_API_SCOPE_RULE=1; do
    fails="$(assert_token "$artifact" "${pair%%=*}" "${pair#*=}" "$fails")"
  done
  finish "$artifact" R7 "$fails"
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
  r7) row_r7 ;;
esac
