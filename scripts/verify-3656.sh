#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3656.sh — evidence runner for #3656
#   PC 维修师后台维修工单列表为空（服务单 Tab 无权限/接口 403）
#   + repair_svc_quote 消息点击无响应
#
# 用法：
#   bash scripts/verify-3656.sh r1   # PC 维修师服务单列表真实 DOM（仅服务单/默认服务单/4A4100/详情/深链/403 显式错误）
#   bash scripts/verify-3656.sh r2   # PC 角色 Tab 分流与 warranty 403 显式错误真实 DOM
#   bash scripts/verify-3656.sh r3   # PC 消息中心维修通知点击直达 + 已读 POST + 缺 id 回退 + invite 保留真实 DOM
#   bash scripts/verify-3656.sh r4   # 纯函数/源码接线（node --test，含既有 menuPermissions 测试）
#   bash scripts/verify-3656.sh r5   # PC ESLint（no-undef=0）+ 既有 node tests + fresh build
#   bash scripts/verify-3656.sh r6   # 三篇文档同步静态断言
#
# 约定：
#   * source scripts/verify-lib.sh；首行 provenance；末行 RESULT 由 verify_lib_finish 对账决定。
#   * 重命令逐条经 heavy-run.sh --scope host；不跑全量测试套件。
#   * provenance 的 dirty 只统计产品代码（排除 docs/evidence/3656 与 tmp）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    sed -n '2,20p' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3656
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# 证据产物自身与 tmp 不计入 dirty。
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

PROVENANCE="$WORK/provenance.txt"
if ! verify_lib_provenance "$ISSUE" > "$PROVENANCE"; then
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

run_ui_row() {
  local scope="$1" artifact="$2" rc_token="$3"; shift 3
  local out="$WORK/$scope.out" log="$WORK/$scope.log" rc=0 tok
  : > "$BODY"; MODE_FAIL=0
  ( cd "$REPO" && heavy node "$REPO/scripts/verify-3656-ui.mjs" "$scope" ) > "$out" 2> "$log" || rc=$?
  for tok in "$@"; do
    want_from_log "$tok" 1 "$out"
  done
  want_rc "$rc_token" 0 "$rc"
  if [ "$rc" != "0" ]; then
    tail -40 "$log" | sed 's/^/# ui: /' >> "$BODY"
  fi
  finish_artifact "$OUT_DIR/$artifact"
}

run_r1() {
  run_ui_row tech R1-tech-repair-list-ui.txt R1_UI_EXIT \
    UI3656_TECH_SERVICE_TAB UI3656_TECH_NO_WARRANTY_TAB UI3656_TECH_DEFAULT_SERVICE \
    UI3656_TECH_ORDER_VISIBLE UI3656_TECH_NO_WARRANTY_CALL UI3656_TECH_NO_ADMIN_CALL \
    UI3656_TECH_DETAIL_OPENS UI3656_TECH_QUERY_ORDER_OPENS UI3656_TECH_ERROR_VISIBLE
}

run_r2() {
  run_ui_row roles R2-role-tabs-ui.txt R2_UI_EXIT \
    UI3656_ADMIN_WARRANTY_TAB UI3656_ADMIN_SERVICE_TAB UI3656_ADMIN_WARRANTY_DEFAULT \
    UI3656_ADMIN_SERVICE_LOADS UI3656_ADMIN_WARRANTY_ERROR_VISIBLE \
    UI3656_SITEADMIN_SERVICE_ONLY UI3656_MERCHANTSTAFF_SERVICE_ONLY
}

run_r3() {
  run_ui_row notif R3-notification-route-ui.txt R3_UI_EXIT \
    UI3656_NOTIF_NAVIGATE UI3656_NOTIF_ORDER_QUERY UI3656_NOTIF_READ_POST \
    UI3656_NOTIF_MISSING_ID_BASE UI3656_NOTIF_INVITE_STILL
}

run_r4() {
  local log="$WORK/r4.log" rc=0 tok
  : > "$BODY"; MODE_FAIL=0
  ( cd "$REPO/frontend-pc" && heavy node --test \
      tests/repairAccess-3656.test.mjs tests/notificationRoute-3656.test.mjs \
      src/config/menuPermissions.test.js ) > "$log" 2>&1 || rc=$?
  for tok in T3656_PERM_FUNCTIONAL_ROLE T3656_REPAIR_MENU_TECH_VISIBLE \
             T3656_REPAIR_MENU_SITE_MEMBER_HIDDEN T3656_ACCESS_TECH_MINE \
             T3656_ACCESS_ADMIN_SERVICE T3656_ACCESS_MERCHANT_ADMIN_BOTH \
             T3656_ACCESS_SITE_ADMIN_SERVICE_ONLY T3656_NOTIF_ROUTE_REPAIR \
             T3656_NOTIF_ROUTE_MISSING_ID T3656_NOTIF_ROUTE_INVITE T3656_NOTIF_ROUTE_UNKNOWN; do
    want_from_log "$tok" 1 "$log"
  done
  want_rc R4_NODE_TEST_EXIT 0 "$rc"
  if [ "$rc" != "0" ]; then
    tail -50 "$log" | sed 's/^/# node: /' >> "$BODY"
  fi
  finish_artifact "$OUT_DIR/R4-node-tests.txt"
}

run_r5() {
  local e_log="$WORK/r5-eslint.log" t_log="$WORK/r5-test.log" b_log="$WORK/r5-build.log"
  local e_rc=0 t_rc=0 b_rc=0 undef=0
  : > "$BODY"; MODE_FAIL=0
  ( cd "$REPO/frontend-pc" && heavy ./node_modules/.bin/eslint \
      src/config/menuPermissions.js src/App.jsx \
      src/pages/admin/repair/MerchantRepairList.jsx src/components/NotificationCenter.jsx \
      src/utils/repairAccess.js src/utils/notificationRoute.js ) > "$e_log" 2>&1 || e_rc=$?
  undef="$(grep -c 'no-undef' "$e_log" 2>/dev/null || true)"
  [ -n "$undef" ] || undef=0
  want_rc T3656_PC_ESLINT_EXIT 0 "$e_rc"
  want_rc T3656_PC_ESLINT_UNDEF 0 "$undef"
  ( cd "$REPO/frontend-pc" && heavy node --test \
      src/config/menuPermissions.test.js src/utils/businessRole.test.js ) > "$t_log" 2>&1 || t_rc=$?
  want_rc T3656_PC_EXISTING_TESTS_EXIT 0 "$t_rc"
  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$b_log" 2>&1 || b_rc=$?
  want_rc T3656_PC_BUILD_EXIT 0 "$b_rc"
  if [ "$e_rc" != "0" ]; then tail -30 "$e_log" | sed 's/^/# eslint: /' >> "$BODY"; fi
  if [ "$b_rc" != "0" ]; then tail -30 "$b_log" | sed 's/^/# build: /' >> "$BODY"; fi
  finish_artifact "$OUT_DIR/R5-pc-lint-build.txt"
}

doc_has_all() {
  local file="$1"; shift
  local phrase
  for phrase in "$@"; do
    grep -Fq "$phrase" "$file" || return 1
  done
  return 0
}

run_r6() {
  local ok=1 pass=0
  : > "$BODY"; MODE_FAIL=0
  if doc_has_all docs/spec/ui/ui.md \
      'REPAIR_LIST_PERMISSION' 'scope=mine' '?tab=service&order_id=' '不得静默显示空表'; then
    pass=1
  else
    pass=0; ok=0
  fi
  emit T3656_DOC_UI "$pass"
  if doc_has_all docs/spec/api/api.md \
      'PC 技师列表（#3656）' '403/40305' 'scope=mine'; then
    pass=1
  else
    pass=0; ok=0
  fi
  emit T3656_DOC_API "$pass"
  if doc_has_all docs/cases/repair-service.md \
      'PC 消息中心直达（#3656）' '维修师（PC 服务单 Tab，#3656）' '只读查看指派给本人的维修服务单'; then
    pass=1
  else
    pass=0; ok=0
  fi
  emit T3656_DOC_CASES "$pass"
  want_rc R6_CMD_EXIT 0 "$([ "$ok" = "1" ] && echo 0 || echo 1)"
  finish_artifact "$OUT_DIR/R6-docs-sync.txt"
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
  r6) run_r6 ;;
esac
