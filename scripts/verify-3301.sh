#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3301.sh — 证据执行器（#3301 人员管理编辑组织昵称，本商户生效）
#
# 用法：bash scripts/verify-3301.sh <r1|r2|r3|r4|selfcheck>   # 产物写到 stdout
#   bash scripts/verify-3301.sh r1 > docs/evidence/3301/R1-write-audit.txt 2>&1
#
#   r1  R1-write-audit.txt             设置/清空/审计/幂等/个人资料零污染/缺字段不清空（真实 PG）
#   r2  R2-validation.txt              超长/控制字符/纯空白拒绝 + 64 边界通过 + 拒绝零写入（真实 PG）
#   r3  R3-isolation-permission.txt    多租户隔离 + 详情回显 + 权限 403/200（真实 PG）
#   r4  R4-pc-docs.txt                 PC 纯函数 + Vite SSR 渲染 + 文档锚点 + 端点登记
#   selfcheck                          只验接线（provenance + 合同对账），不跑重命令
#
# #3046：验收 token 的唯一来源是 plan 的 `## Evidence Contract`；本脚本
# `. scripts/verify-lib.sh`，产物首行 `verify_lib_provenance`、末行 `verify_lib_finish`。
# 对账需两遍：首遍兄弟产物未齐时会先红，四模式各跑两遍后全部 `RESULT: PASS`。
#
# 重命令统一经 host 锁（AGENTS #2651）：`$HOME/.config/opencode/scripts/heavy-run.sh`。
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"
# shellcheck source=scripts/go-test-guard.sh
. "$ROOT/scripts/go-test-guard.sh"

ISSUE=3301
MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|selfcheck) ;;
  *)
    echo "usage: bash scripts/verify-3301.sh r1|r2|r3|r4|selfcheck" >&2
    exit 2
    ;;
esac

# 本机 /tmp 是受限 tmpfs（usrquota）：Go/Node 临时目录一律放 home 侧缓存。
GO_TMP="${TMPDIR_3301:-$HOME/.cache/tuneloop-build-$ISSUE}"
mkdir -p "$GO_TMP" || exit 2
export TMPDIR="$GO_TMP"
export GOTMPDIR="$GO_TMP"
NODE22_BIN="${NODE22_BIN:-$HOME/.nvm/versions/node/v22.23.5/bin}"
export PATH="$NODE22_BIN:/usr/local/go/bin:$PATH"

# 真实 PG 夹具（与 #2643 / #2949 / #3299 同口径）；缺库必须红，不得 SKIP。
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3301}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
unset TUNELOOP_TEST_ALLOW_SKIP

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

# run_heavy <dir> <cmd...> — 单条重命令经 host 锁；缺失 wrapper 时直跑。
run_heavy() {
  local dir="$1"
  shift
  if [ -x "$HEAVY_RUN" ]; then
    ( cd "$dir" && "$HEAVY_RUN" --scope host -- "$@" )
  else
    ( cd "$dir" && "$@" )
  fi
}

emit() { verify_lib_emit "$1"; }

# tok <log> <NAME> → 日志里最后一条 NAME=<整数> 的值；缺失输出 "-"。
tok() {
  local v
  v="$(grep -oE "$2=[0-9]+" "$1" 2>/dev/null | tail -1 | cut -d= -f2)"
  printf '%s\n' "${v:--}"
}

# to01 <int> → 计数归一为 0/1。
to01() {
  if [ "${1:-0}" = "0" ] || [ -z "${1:-}" ]; then printf '0\n'; else printf '1\n'; fi
}

# count_passed <log> → 顶层 `--- PASS:` 行数（子测试有缩进，不计）。
count_passed() {
  grep -cE '^--- PASS: ' "$1" 2>/dev/null || true
}

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }

if [ "$MODE" = "selfcheck" ]; then
  printf '%s\n' "$PROV"
  echo "SELFCHECK: wiring ok (r1/r2/r3/r4)"
  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3301:+--dir "$VERIFY_DIR_3301"}
  exit $?
fi

# ---------------------------------------------------------------------------
# R1：设置/清空组织昵称、审计 from→to、个人资料零污染、缺字段不清空
# ---------------------------------------------------------------------------
row_r1() {
  local log="$ROOT/tmp/verify-$ISSUE-r1.log"
  mkdir -p "$ROOT/tmp" || return 2

  run_heavy "$ROOT/backend" go test ./handlers \
    -run '^TestUpdateOrgNickname(SetClearAudit|OmittedUnchanged)3301$' \
    -count=1 -v > "$log" 2>&1
  local test_rc=$?
  local total
  total="$(count_passed "$log")"

  printf '%s\n' "$PROV"
  echo "# 设置/清空/审计/幂等/个人资料零污染/缺字段不清空（真实 PG：setupPersonnel2065 世界；rc test=$test_rc）"
  echo "# 断言：只写 tenant_user_profiles；users.name/nickname 不变；审计 from→to；缺字段不清空"
  emit "R1_ORG_NICKNAME_SET=$(tok "$log" R1_ORG_NICKNAME_SET)"
  emit "R1_ORG_NICKNAME_CLEARED=$(tok "$log" R1_ORG_NICKNAME_CLEARED)"
  emit "R1_AUDIT_FROM_TO=$(tok "$log" R1_AUDIT_FROM_TO)"
  emit "R1_AUDIT_IDEMPOTENT=$(tok "$log" R1_AUDIT_IDEMPOTENT)"
  emit "R1_USERS_NAME_UNCHANGED=$(tok "$log" R1_USERS_NAME_UNCHANGED)"
  emit "R1_USERS_NICKNAME_UNCHANGED=$(tok "$log" R1_USERS_NICKNAME_UNCHANGED)"
  emit "R1_OMITTED_KEEPS_ORG_NICKNAME=$(tok "$log" R1_OMITTED_KEEPS_ORG_NICKNAME)"
  emit "R1_CASES_PASSED=${total:-0}"

  if ! gtg_verify_log "$log" "r1-handlers"; then
    echo "# go-test-guard: r1 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r1.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3301:+--dir "$VERIFY_DIR_3301"}
}

# ---------------------------------------------------------------------------
# R2：校验（超长/64 边界/控制字符/纯空白）+ 拒绝零写入
# ---------------------------------------------------------------------------
row_r2() {
  local log="$ROOT/tmp/verify-$ISSUE-r2.log"
  mkdir -p "$ROOT/tmp" || return 2

  run_heavy "$ROOT/backend" go test ./handlers \
    -run '^TestUpdateOrgNicknameValidation3301$' \
    -count=1 -v > "$log" 2>&1
  local test_rc=$?
  local total
  total="$(count_passed "$log")"

  printf '%s\n' "$PROV"
  echo "# 组织昵称校验（真实 PG；rc test=$test_rc）"
  echo "# 断言：65 rune 拒绝、64 rune 通过、控制字符/纯空白拒绝、拒绝时零写入"
  emit "R2_TOO_LONG_REJECTED=$(tok "$log" R2_TOO_LONG_REJECTED)"
  emit "R2_BOUNDARY_64_ACCEPTED=$(tok "$log" R2_BOUNDARY_64_ACCEPTED)"
  emit "R2_CONTROL_CHAR_REJECTED=$(tok "$log" R2_CONTROL_CHAR_REJECTED)"
  emit "R2_WHITESPACE_ONLY_REJECTED=$(tok "$log" R2_WHITESPACE_ONLY_REJECTED)"
  emit "R2_NOTHING_WRITTEN_ON_REJECT=$(tok "$log" R2_NOTHING_WRITTEN_ON_REJECT)"
  emit "R2_CASES_PASSED=${total:-0}"

  if ! gtg_verify_log "$log" "r2-handlers"; then
    echo "# go-test-guard: r2 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r2.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3301:+--dir "$VERIFY_DIR_3301"}
}

# ---------------------------------------------------------------------------
# R3：多租户隔离 + 详情回显 + 权限 403/200
# ---------------------------------------------------------------------------
row_r3() {
  local log="$ROOT/tmp/verify-$ISSUE-r3.log"
  mkdir -p "$ROOT/tmp" || return 2

  run_heavy "$ROOT/backend" go test ./handlers \
    -run '^TestUpdateOrgNickname(TenantIsolation|Permission)3301$' \
    -count=1 -v > "$log" 2>&1
  local test_rc=$?
  local total
  total="$(count_passed "$log")"

  printf '%s\n' "$PROV"
  echo "# 多租户隔离 + 详情回显 + 权限（真实 PG；rc test=$test_rc）"
  echo "# 断言：A/B 商户各自昵称行互不覆盖、详情各回显自己租户、未设空串、无 bit18 → 403/40303"
  emit "R3_TENANT_A_PREFILL=$(tok "$log" R3_TENANT_A_PREFILL)"
  emit "R3_TENANT_B_PREFILL=$(tok "$log" R3_TENANT_B_PREFILL)"
  emit "R3_TENANT_A_ROW_UNCHANGED=$(tok "$log" R3_TENANT_A_ROW_UNCHANGED)"
  emit "R3_TENANT_B_ROW_SEPARATE=$(tok "$log" R3_TENANT_B_ROW_SEPARATE)"
  emit "R3_DETAIL_EMPTY_WHEN_UNSET=$(tok "$log" R3_DETAIL_EMPTY_WHEN_UNSET)"
  emit "R3_NO_USER_UPDATE_PERM_403=$(tok "$log" R3_NO_USER_UPDATE_PERM_403)"
  emit "R3_WITH_USER_UPDATE_PERM_OK=$(tok "$log" R3_WITH_USER_UPDATE_PERM_OK)"
  emit "R3_CASES_PASSED=${total:-0}"

  if ! gtg_verify_log "$log" "r3-handlers"; then
    echo "# go-test-guard: r3 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r3.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3301:+--dir "$VERIFY_DIR_3301"}
}

# ---------------------------------------------------------------------------
# R4：PC 纯函数 + Vite SSR render + 文档锚点 + 端点登记
# ---------------------------------------------------------------------------
row_r4() {
  local log="$ROOT/tmp/verify-$ISSUE-r4-node.log"
  local tokens="$ROOT/tmp/verify-$ISSUE-r4.tokens"
  mkdir -p "$ROOT/tmp" || return 2
  : > "$tokens"

  export VERIFY_TOKEN_FILE="$tokens"
  run_heavy "$ROOT/frontend-pc" node --test --test-reporter=tap \
    tests/staffOrgNickname-3301.test.mjs > "$log" 2>&1
  local node_rc=$?
  unset VERIFY_TOKEN_FILE
  local cases_passed
  cases_passed="$(grep -E '^# pass [0-9]+' "$log" 2>/dev/null | tail -1 | awk '{print $3}')"

  local api_anchor=0 ui_anchor=0
  if grep -qF '#### 10.18.6.1' docs/spec/api/api.md &&
     grep -qF 'org_nickname' docs/spec/api/api.md &&
     grep -qF 'tenant_user_profiles' docs/spec/api/api.md &&
     grep -qF 'user.org_nickname_update' docs/spec/api/api.md; then
    api_anchor=1
  fi
  if grep -qF '组织昵称（本商户）' docs/spec/ui/ui.md &&
     grep -qF '只影响本商户；留空则显示个人姓名' docs/spec/ui/ui.md; then
    ui_anchor=1
  fi

  local ep_out ep_unknown
  ep_out="$(bash scripts/api-endpoint-check.sh --check docs/evidence/3301/plan.md 2>&1)"
  ep_unknown="$(printf '%s\n' "$ep_out" | sed -n 's/.*UNKNOWN=\([0-9][0-9]*\).*/\1/p' | tail -1)"
  ep_unknown="${ep_unknown:-1}"

  printf '%s\n' "$PROV"
  echo "# PC 组织昵称纯函数 + Vite SSR render + 文档锚点 + 端点登记（Node 22；rc node=$node_rc）"
  echo "# 断言：payload 仅变化提交、回显初值、渲染可见组织昵称字段与个人姓名字段、文档锚点存在、UNKNOWN=0"
  emit "R4_PAYLOAD_OMITS_UNCHANGED=$(tok "$tokens" R4_PAYLOAD_OMITS_UNCHANGED)"
  emit "R4_PAYLOAD_SENDS_CHANGED=$(tok "$tokens" R4_PAYLOAD_SENDS_CHANGED)"
  emit "R4_PAYLOAD_SENDS_CLEAR=$(tok "$tokens" R4_PAYLOAD_SENDS_CLEAR)"
  emit "R4_PREFILL_INITIAL_VALUE=$(tok "$tokens" R4_PREFILL_INITIAL_VALUE)"
  emit "R4_RENDER_ORG_FIELD_VISIBLE=$(tok "$tokens" R4_RENDER_ORG_FIELD_VISIBLE)"
  emit "R4_RENDER_PERSONAL_NAME_VISIBLE=$(tok "$tokens" R4_RENDER_PERSONAL_NAME_VISIBLE)"
  emit "R4_API_DOC_ANCHOR=$api_anchor"
  emit "R4_UI_DOC_ANCHOR=$ui_anchor"
  emit "R4_ENDPOINT_UNKNOWN=$ep_unknown"
  emit "R4_CASES_PASSED=${cases_passed:-0}"

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3301:+--dir "$VERIFY_DIR_3301"}
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
esac
