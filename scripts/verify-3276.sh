#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3276.sh — evidence runner for #3276
#   PC 邀请入口接线 kind=repair_technician（Owner 裁定 A）
#
# 用法：bash scripts/verify-3276.sh <r1|r2|r3|r4|r5|r6|r7|r8|all>
#   r1  docs/evidence/3276/R1-invite-kind-unit.txt
#       kind 白名单 / 载荷组装纯函数（node --test，14 例）
#   r2  docs/evidence/3276/R2-direct-invite-wiring.txt
#       直属成员管理邀请弹窗接线（static，D7 豁免）
#   r3  docs/evidence/3276/R3-tech-collision-hint.txt
#       创建维修师撞库指引（static）
#   r4  docs/evidence/3276/R4-staff-collision-invite.txt
#       人员管理创建员工撞库确认框接线（static）
#   r5  docs/evidence/3276/R5-merchant-cross-tenant-invite.txt
#       商户详情「添加管理员」跨租户分支接线（static）
#   r6  docs/evidence/3276/R6-kind-consistency.txt
#       前端白名单 ↔ 后端 switch kind 一致性（static）
#   r7  docs/evidence/3276/R7-lint-build.txt
#       改动文件 ESLint（0 error）+ Vite 生产构建（static）
#   r8  docs/evidence/3276/R8-docs.txt
#       核心文档锚点（ui.md §3.28.3 / 创建维修师 / 添加管理员、api.md 邀请窗口）
#   all 依次跑 r1–r8 两遍（第一遍补齐缺失产物，第二遍让每份产物拿到 RESULT: PASS）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact；token 一律从测试输出的 `NAME=VALUE` 提取，
#     禁止在 runner 里手抄期望值。
#   * 重命令（node --test / eslint / vite build）经 heavy-run.sh（host 锁只覆盖命令本身）。
#   * node 22 缺失 → exit 2（基础设施错误），不得当 PASS。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="a88b4bc6cff5b2cb1dc0858661806eee52dcdb41"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8) ;;
  all)
    rc=0
    for pass in 1 2; do
      for m in r1 r2 r3 r4 r5 r6 r7 r8; do
        bash "$0" "$m" >/dev/null 2>&1 || {
          [ "$pass" = "2" ] && { echo "MODE_FAILED:$m" >&2; rc=1; }
        }
      done
    done
    exit "$rc"
    ;;
  *)
    sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3276
OUT_DIR="docs/evidence/$ISSUE"
PC="frontend-pc"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-invite-kind-unit.txt" ;;
  r2) OUT="$OUT_DIR/R2-direct-invite-wiring.txt" ;;
  r3) OUT="$OUT_DIR/R3-tech-collision-hint.txt" ;;
  r4) OUT="$OUT_DIR/R4-staff-collision-invite.txt" ;;
  r5) OUT="$OUT_DIR/R5-merchant-cross-tenant-invite.txt" ;;
  r6) OUT="$OUT_DIR/R6-kind-consistency.txt" ;;
  r7) OUT="$OUT_DIR/R7-lint-build.txt" ;;
  r8) OUT="$OUT_DIR/R8-docs.txt" ;;
esac

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"
heavy() { # heavy <cmd...> — 单条重命令持 host 锁（不包住整批）
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# node 22（AGENTS.md：frontend-mobile/PC 构建口径）；缺失 → 基础设施错误。
pick_node() {
  local candidate
  for candidate in "${NODE_BIN:-}" "$HOME/.nvm/versions/node/v22.23.5/bin/node" \
                   "$HOME/.nvm/versions/node/v22.22.3/bin/node" "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    case "$("$candidate" -v 2>/dev/null || true)" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

NODE_BIN_PATH="$(pick_node)" || { echo "ERROR: node 22 not found (infrastructure)" >&2; exit 2; }
NODE_DIR="$(dirname "$NODE_BIN_PATH")"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

TTOKENS="$WORK/tokens.txt"
: >"$TTOKENS"

# emit NAME VALUE — 记录一条 token 行（形态与 verify_lib_emit 一致：整数或 `-`）。
emit() {
  local name="${1:-}" value="${2:-}"
  case "$name" in
    [A-Z]*)
      case "$value" in
        ''|*[!0-9-]*) echo "EMIT_INVALID:$name=$value" >&2; return 1 ;;
        -) ;;
        *-*) echo "EMIT_INVALID:$name=$value" >&2; return 1 ;;
      esac
      printf '%s=%s\n' "$name" "$value" >>"$TTOKENS"
      true
      ;;
    *) echo "EMIT_INVALID:$name" >&2; return 1 ;;
  esac
}

# token_from <log> <NAME> — 从测试/命令输出中取最后一个 `NAME=<int>` 的值。
token_from() {
  local log="$1" name="$2" value=""
  [ -f "$log" ] || return 1
  value="$(grep -oE "${name}=(-|[0-9]+)" "$log" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  [ -n "$value" ] || return 1
  printf '%s\n' "$value"
}

# run_node_test <test-file> <log> — node --test，返回其 exit code。
run_node_test() {
  local file="$1" log="$2"
  ( cd "$PC" && PATH="$NODE_DIR:$PATH" heavy "$NODE_BIN_PATH" --test "$file" ) >"$log" 2>&1
  return $?
}

# emit_tokens <log> <NAME...> — 逐个提取并 emit；缺失即不写（合同对账判 MISS）。
emit_tokens() {
  local log="$1"; shift
  local name value
  for name in "$@"; do
    if value="$(token_from "$log" "$name")"; then emit "$name" "$value"; else echo "TOKEN_MISSING:$name" >&2; fi
  done
}

BODY="$WORK/body.txt"
: >"$BODY"
RC=0

case "$MODE" in
  r1|r2|r3|r4|r5|r6)
    case "$MODE" in
      r1) TEST="tests/inviteKind-3276.test.mjs"; TOKENS="KIND_DEFAULT_STAFF KIND_UNKNOWN_FALLBACK KIND_TECH_KEPT KIND_OPTIONS_COUNT IDENTIFIER_TRIMMED HINT_ANCHORS" ;;
      r2) TEST="tests/inviteDirectWiring-3276.test.mjs"; TOKENS="DIRECT_KIND_SELECT DIRECT_DEFAULT_KIND DIRECT_PAYLOAD_UTIL DIRECT_HARDCODED_KIND DIRECT_PLATFORM_NO_KIND DIRECT_NAIVE_OLD_FORM_RED" ;;
      r3) TEST="tests/inviteTechHint-3276.test.mjs"; TOKENS="HINT_IMPORTED HINT_RENDERED_IN_CONFLICT HINT_NO_NEW_API HINT_NAIVE_OLD_FORM_RED" ;;
      r4) TEST="tests/inviteStaffCollision-3276.test.mjs"; TOKENS="STAFF_KIND_SELECT STAFF_PAYLOAD_UTIL STAFF_HARDCODED_KIND STAFF_NAIVE_OLD_FORM_RED" ;;
      r5) TEST="tests/inviteMerchantCrossTenant-3276.test.mjs"; TOKENS="MEMBER_KIND_SELECT MEMBER_PAYLOAD_UTIL MEMBER_HARDCODED_KIND MEMBER_SAME_TENANT_UNCHANGED MEMBER_NAIVE_OLD_FORM_RED" ;;
      r6) TEST="tests/inviteKindConsistency-3276.test.mjs"; TOKENS="PC_HARDCODED_MERCHANT_KIND PC_PAYLOAD_UTIL_CALLS KIND_SET_MATCH BACKEND_STAFF_CASE BACKEND_TECH_CASE BACKEND_DEFAULT_MEMBER" ;;
    esac
    LOG="$WORK/node-test.log"
    run_node_test "$TEST" "$LOG"; NODE_RC=$?
    emit NODE_TEST_EXIT "$NODE_RC"
    emit_tokens "$LOG" $TOKENS
    if [ "$MODE" = "r1" ]; then
      emit UNIT_CASES "$(grep -oE '^# tests [0-9]+' "$LOG" | tail -n 1 | awk '{print $3}')"
      emit UNIT_PASS "$(grep -oE '^# pass [0-9]+' "$LOG" | tail -n 1 | awk '{print $3}')"
      emit UNIT_FAIL "$(grep -oE '^# fail [0-9]+' "$LOG" | tail -n 1 | awk '{print $3}')"
    fi
    sed -n '1,200p' "$LOG" >>"$BODY"
    [ "$NODE_RC" = "0" ] || RC=1
    ;;
  r7)
    FILES="src/utils/inviteKind.js src/components/InviteKindSelect.jsx src/pages/DirectMemberManagement.jsx src/pages/StaffManagement.jsx src/components/MerchantMemberManagement.jsx src/components/CreateTechnicianModal.jsx"
    ESLINT_LOG="$WORK/eslint.log"
    ( cd "$PC" && PATH="$NODE_DIR:$PATH" heavy "$NODE_DIR/npx" eslint $FILES ) >"$ESLINT_LOG" 2>&1
    ESLINT_RC=$?
    ESLINT_ERRORS="$(grep -cE '^\s*[0-9]+:[0-9]+\s+error' "$ESLINT_LOG")"
    emit ESLINT_EXIT "$ESLINT_RC"
    emit ESLINT_ERRORS "$ESLINT_ERRORS"
    BUILD_LOG="$WORK/build.log"
    ( cd "$PC" && PATH="$NODE_DIR:$PATH" heavy "$NODE_DIR/npm" run build ) >"$BUILD_LOG" 2>&1
    BUILD_RC=$?
    emit BUILD_EXIT "$BUILD_RC"
    {
      echo "## eslint ($FILES)"
      sed -n '1,80p' "$ESLINT_LOG"
      echo "## npm run build"
      tail -n 20 "$BUILD_LOG"
    } >>"$BODY"
    { [ "$ESLINT_RC" = "0" ] && [ "$ESLINT_ERRORS" = "0" ] && [ "$BUILD_RC" = "0" ]; } || RC=1
    ;;
  r8)
    UI="docs/spec/ui/ui.md"
    API="docs/spec/api/api.md"
    DOCS_RC=0

    # §3.28.3 窗口（到下一个四级标题为止）
    awk '/^#### 3\.28\.3 /{f=1} f&&/^#### /&&!/^#### 3\.28\.3 /{exit} f' "$UI" >"$WORK/ui-3283.txt"
    UI_INVITE_KIND_ROW=0
    if grep -q "邀请身份" "$WORK/ui-3283.txt" \
       && grep -q "merchant_staff" "$WORK/ui-3283.txt" \
       && grep -q "repair_technician" "$WORK/ui-3283.txt"; then
      UI_INVITE_KIND_ROW=1
    fi

    # 真值断言（Round 2 修正）：技师行的「接受邀请后落库」必须只写 technician_profiles，
    # 不得写成 merchant_members(role=merchant_staff)（#3258 D-3：技师不写 merchant_members）。
    # 只查锚点存在会放过与实现相反的文档（Round 1 Bug 1 的绿灯根因）。
    TECH_KIND_ROW="$(grep -F '`repair_technician`' "$WORK/ui-3283.txt" | grep -F 'technician_profiles' | head -n 1)"
    TECH_ROW_TRUTH=0
    case "$TECH_KIND_ROW" in
      *"technician_profiles"*)
        case "$TECH_KIND_ROW" in
          *"merchant_members(role=merchant_staff)"*) TECH_ROW_TRUTH=0 ;;
          *"不写"*"merchant_members"*|*"merchant_members"*"不写"*) TECH_ROW_TRUTH=1 ;;
        esac
        ;;
    esac
    [ "$TECH_ROW_TRUTH" = "1" ] || UI_INVITE_KIND_ROW=0

    # 创建维修师小节窗口
    awk '/^\*\*创建维修师（#2679）\*\*/{f=1} f&&/^#### /{exit} f' "$UI" >"$WORK/ui-tech.txt"
    UI_TECH_COLLISION_HINT=0
    if grep -q "直属成员管理" "$WORK/ui-tech.txt" \
       && grep -q "维修师傅" "$WORK/ui-tech.txt" \
       && grep -q "TECH_INVITE_HINT" "$WORK/ui-tech.txt"; then
      UI_TECH_COLLISION_HINT=1
    fi
    # 旧口径（自动发送加入邀请）不得残留
    if grep -q "自动发送「加入邀请通知」" "$UI"; then UI_TECH_COLLISION_HINT=0; fi

    UI_SITE_ROLE_BOUNDARY=0
    if grep -q "网点角色边界" "$WORK/ui-3283.txt" \
       && grep -q "SiteMemberManagement" "$WORK/ui-3283.txt" \
       && ! grep -q "网点管理员.*邀请身份" "$WORK/ui-3283.txt"; then
      UI_SITE_ROLE_BOUNDARY=1
    fi

    API_ROW="$(grep -F '`POST /api/admin/merchants/:id/invites`' "$API" | head -n 1)"
    API_PC_ENTRY_LINE=0
    case "$API_ROW" in *"PC 入口"*) API_PC_ENTRY_LINE=1 ;; esac
    API_KIND_WHITELIST=0
    case "$API_ROW" in
      *"白名单"*merchant_staff*repair_technician*) API_KIND_WHITELIST=1 ;;
    esac

    # 真值断言（Round 2 修正）：#2849 技师口径行必须按 kind 分写落库；
    # 技师只能落 technician_profiles(active)，不得写成 merchant_members + technician_profiles。
    API_TECH_GAP_LINE="$(grep -F '#2849 网点域禁止技师' "$API" | head -n 1)"
    API_ACCEPT_SPLIT=0
    case "$API_TECH_GAP_LINE" in
      *'`repair_technician` → `technician_profiles(active)`'*)
        case "$API_TECH_GAP_LINE" in
          *'落 `merchant_members` + `technician_profiles(active)`'*) API_ACCEPT_SPLIT=0 ;;
          *) case "$API_TECH_GAP_LINE" in
               *"不写"*"merchant_members"*) API_ACCEPT_SPLIT=1 ;;
             esac ;;
        esac
        ;;
    esac
    [ "$API_ACCEPT_SPLIT" = "1" ] || API_KIND_WHITELIST=0

    emit DOCS_EXIT "$DOCS_RC"
    emit UI_INVITE_KIND_ROW "$UI_INVITE_KIND_ROW"
    emit UI_TECH_COLLISION_HINT "$UI_TECH_COLLISION_HINT"
    emit UI_SITE_ROLE_BOUNDARY "$UI_SITE_ROLE_BOUNDARY"
    emit API_PC_ENTRY_LINE "$API_PC_ENTRY_LINE"
    emit API_KIND_WHITELIST "$API_KIND_WHITELIST"
    {
      echo "## ui.md §3.28.3 window"
      cat "$WORK/ui-3283.txt"
      echo "## ui.md 创建维修师 window"
      cat "$WORK/ui-tech.txt"
      echo "## api.md invites row"
      printf '%s\n' "$API_ROW"
      echo "## api.md #2849 技师口径行"
      printf '%s\n' "$API_TECH_GAP_LINE"
    } >>"$BODY"
    [ "$UI_INVITE_KIND_ROW" = "1" ] && [ "$UI_TECH_COLLISION_HINT" = "1" ] \
      && [ "$UI_SITE_ROLE_BOUNDARY" = "1" ] && [ "$API_PC_ENTRY_LINE" = "1" ] \
      && [ "$API_KIND_WHITELIST" = "1" ] || RC=1
    ;;
esac

# ---- 组装 artifact：provenance → 合同 token 行 → 原始日志 → RESULT
if ! verify_lib_provenance "$ISSUE" >"$OUT"; then
  echo "ERROR: provenance failed" >&2
  exit 2
fi

cat "$TTOKENS" >>"$OUT"
cat "$BODY" >>"$OUT"
echo "---" >>"$OUT"

if [ "$RC" != "0" ]; then
  verify_lib_result fail >>"$OUT"
  echo "ARTIFACT:$OUT" >&2
  exit 1
fi

verify_lib_finish "$ISSUE" >>"$OUT"
LIB_RC=$?
echo "ARTIFACT:$OUT" >&2
sed -n '1,3p' "$OUT" >&2
tail -n 1 "$OUT" >&2
exit "$LIB_RC"
