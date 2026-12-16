#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3402.sh — evidence runner for #3402
#   会员费支付页 VIP 权益提示卡：weapp 硬编码 99 赠点 + 请求不存在的
#   /user/points；H5 无该卡
#
# 用法：
#   bash scripts/verify-3402.sh r1   # H5 会员费页权益卡渲染（服务端 150/0.5，只请求 balance）
#   bash scripts/verify-3402.sh r2   # weapp 会员费页同一组件同一数值，错误路由 0
#   bash scripts/verify-3402.sh r3   # 回退口径：500/缺字段 → 数值行消失 + 显式 warn
#   bash scripts/verify-3402.sh r4   # 红绿实证：修前形态 99/裸路由 vs 修复版 150/0
#   bash scripts/verify-3402.sh r5   # 后端 balance 下发 membership_gift_points 三态 + policy 比例
#   bash scripts/verify-3402.sh r6   # 静态口径扫描 + 改动源文件 ESLint
#   bash scripts/verify-3402.sh r7   # weapp 构建 + wxml 原生标签探针 + 组件产物
#   bash scripts/verify-3402.sh r8   # npm run smoke 全量回归
#   bash scripts/verify-3402.sh selfcheck
#
# 约定（#3046）：首行 provenance（verify_lib_provenance 3402），末行 RESULT；
# token 唯一源 = docs/evidence/3402/plan.md 的 Evidence Contract。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|selfcheck) ;;
  *)
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3402
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
SMOKE="frontend-mobile/scripts/page-smoke/membership-benefits-3402.test.jsx"
CARD="frontend-mobile/src/components/MembershipBenefitsCard.jsx"
UTIL="frontend-mobile/src/utils/membershipBenefits.mjs"
UTIL_TEST="frontend-mobile/src/utils/membershipBenefits3402.test.mjs"
H5_PAY="frontend-mobile/src/pages/Payment.jsx"
WEAPP_PAY="frontend-mobile/src/pages-weapp/payment/Payment.jsx"
GO_TEST="backend/handlers/user_points_gift_3402_test.go"

# 测试库连接（与 scripts/lib-2341-env.sh 同口径；调用方可用 env 覆盖）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# 重新生成证据产物（docs/evidence/3402）与 tmp 不应把 provenance 翻成 dirty。
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

WORK="$REPO/tmp/verify-$ISSUE"
mkdir -p "$WORK" 2>/dev/null || true

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

want() {
  local token="$1" expected="$2" actual="${3:-0}"
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

tok() {
  local name="$1" out="$2"
  printf '%s\n' "$out" | grep -oE "(^|[^A-Za-z0-9_])$name=[0-9]+" | tail -1 | sed -E "s/.*$name=//"
}

# Node 22（Taro v4 / Vite / vitest 工具链在 Node 22 下验证过）。
NODE_BIN="$(command -v node || true)"
if [ -z "$NODE_BIN" ] || ! "$NODE_BIN" -v 2>/dev/null | grep -q '^v22'; then
  for cand in "$HOME"/.nvm/versions/node/v22*/bin/node; do
    [ -x "$cand" ] && NODE_BIN="$cand" && break
  done
fi
[ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ] || { echo "ERROR: node 22 not found" >&2; exit 2; }
export PATH="$(dirname "$NODE_BIN"):$PATH"
NODE_VERSION="$("$NODE_BIN" -v)"

heavy() {
  local tmo="$1"
  shift
  bash "$HEAVY_RUN" --timeout "$tmo" -- "$@"
}

show_tokens() {
  printf '%s\n' "$1" | grep -E 'M3402_[A-Z0-9_]+=[0-9]+' || true
}

header() {
  verify_lib_provenance "$ISSUE" || return 2
  local sha
  sha="$(git rev-parse HEAD)"
  printf 'fix_commit=%s\nnode=%s\npostgres=%s:%s\n' "$sha" "$NODE_VERSION" "$POSTGRES_HOST" "$POSTGRES_PORT"
}

run_vitest() {
  local tmo="$1" filter="$2"
  ( cd frontend-mobile && heavy "$tmo" node_modules/.bin/vitest run \
      --config vitest.config.js "${SMOKE#frontend-mobile/}" -t "$filter" --reporter=verbose 2>&1 )
}

exit_token() {
  local token="$1" rc="$2"
  if [ "${rc:-1}" = "0" ]; then
    emit "$token=0"
  else
    emit "$token=1"
  fi
}

# ---------------------------------------------------------------------------
# R1 — H5 会员费页权益卡（服务端 150 / 0.5）
# ---------------------------------------------------------------------------
run_r1() {
  header || return 2
  local out rc
  out="$(run_vitest 7200 'R1')"
  rc=$?
  show_tokens "$out"
  want M3402_H5_CARD_TITLE 1 "$(tok M3402_H5_CARD_TITLE "$out")"
  want M3402_H5_GIFT_POINTS 150 "$(tok M3402_H5_GIFT_POINTS "$out")"
  want M3402_H5_RATIO_PERCENT 50 "$(tok M3402_H5_RATIO_PERCENT "$out")"
  want M3402_H5_BALANCE_CALLS 1 "$(tok M3402_H5_BALANCE_CALLS "$out")"
  want M3402_H5_WRONG_ROUTE_CALLS 0 "$(tok M3402_H5_WRONG_ROUTE_CALLS "$out")"
  exit_token M3402_R1_EXIT "$rc"
  [ "$rc" = "0" ] || fail "vitest R1 exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — weapp 会员费页同一组件同一数值
# ---------------------------------------------------------------------------
run_r2() {
  header || return 2
  local out rc
  out="$(run_vitest 7200 'R2')"
  rc=$?
  show_tokens "$out"
  want M3402_WEAPP_CARD_TITLE 1 "$(tok M3402_WEAPP_CARD_TITLE "$out")"
  want M3402_WEAPP_GIFT_POINTS 150 "$(tok M3402_WEAPP_GIFT_POINTS "$out")"
  want M3402_WEAPP_RATIO_PERCENT 50 "$(tok M3402_WEAPP_RATIO_PERCENT "$out")"
  want M3402_WEAPP_BALANCE_CALLS 1 "$(tok M3402_WEAPP_BALANCE_CALLS "$out")"
  want M3402_WEAPP_WRONG_ROUTE_CALLS 0 "$(tok M3402_WEAPP_WRONG_ROUTE_CALLS "$out")"
  exit_token M3402_R2_EXIT "$rc"
  [ "$rc" = "0" ] || fail "vitest R2 exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — 回退口径（500 + 缺字段）
# ---------------------------------------------------------------------------
run_r3() {
  header || return 2
  local out rc
  out="$(run_vitest 7200 'R3')"
  rc=$?
  show_tokens "$out"
  want M3402_FALLBACK_CARD_TITLE 1 "$(tok M3402_FALLBACK_CARD_TITLE "$out")"
  want M3402_FALLBACK_GIFT_LINE 0 "$(tok M3402_FALLBACK_GIFT_LINE "$out")"
  want M3402_FALLBACK_RATIO_LINE 0 "$(tok M3402_FALLBACK_RATIO_LINE "$out")"
  want M3402_FALLBACK_WARN 1 "$(tok M3402_FALLBACK_WARN "$out")"
  exit_token M3402_R3_EXIT "$rc"
  [ "$rc" = "0" ] || fail "vitest R3 exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — 红绿实证
# ---------------------------------------------------------------------------
run_r4() {
  header || return 2
  local out rc
  out="$(run_vitest 7200 'R4')"
  rc=$?
  show_tokens "$out"
  want M3402_RG_LEGACY_GIFT_TEXT 99 "$(tok M3402_RG_LEGACY_GIFT_TEXT "$out")"
  want M3402_RG_LEGACY_WRONG_ROUTE 1 "$(tok M3402_RG_LEGACY_WRONG_ROUTE "$out")"
  want M3402_RG_FIXED_GIFT_TEXT 150 "$(tok M3402_RG_FIXED_GIFT_TEXT "$out")"
  want M3402_RG_FIXED_WRONG_ROUTE 0 "$(tok M3402_RG_FIXED_WRONG_ROUTE "$out")"
  exit_token M3402_R4_EXIT "$rc"
  [ "$rc" = "0" ] || fail "vitest R4 exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R5 — 后端 balance 字段三态 + policy 比例
# ---------------------------------------------------------------------------
run_r5() {
  header || return 2
  local out rc
  out="$(cd backend && heavy 7200 go test ./handlers \
      -run 'TestUserPointsBalanceGift3402' -count=1 -v 2>&1)"
  rc=$?
  show_tokens "$out"
  want M3402_GIFT_DEFAULT 99 "$(tok M3402_GIFT_DEFAULT "$out")"
  want M3402_GIFT_CONFIGURED 150 "$(tok M3402_GIFT_CONFIGURED "$out")"
  want M3402_GIFT_INVALID 99 "$(tok M3402_GIFT_INVALID "$out")"
  want M3402_RATIO_FROM_POLICY_PCT 50 "$(tok M3402_RATIO_FROM_POLICY_PCT "$out")"
  exit_token M3402_GO_TEST_EXIT "$rc"
  [ "$rc" = "0" ] || fail "go test ./handlers -run TestUserPointsBalanceGift3402 exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R6 — 静态口径扫描 + ESLint（5 个改动源文件）
# ---------------------------------------------------------------------------
run_r6() {
  header || return 2

  local lit_hits wrong_hits ratio_hits backend_dupes
  lit_hits="$(grep -roE '获赠 99' frontend-mobile/src/ backend/handlers/ 2>/dev/null | wc -l | tr -d ' ')"
  wrong_hits="$(grep -rnE '/user/points([^/]|$)' frontend-mobile/src/ 2>/dev/null | wc -l | tr -d ' ')"
  ratio_hits="$(grep -rnE 'maxPayRatio|max_pay_ratio[^;]*\?\? *0\.3' frontend-mobile/src/ 2>/dev/null | wc -l | tr -d ' ')"
  backend_dupes="$(grep -hE 'giftPoints := 99\.0' backend/handlers/*.go 2>/dev/null | wc -l | tr -d ' ')"

  want M3402_LITERAL_GIFT_HITS 0 "${lit_hits:-0}"
  want M3402_WRONG_ROUTE_LITERAL_HITS 0 "${wrong_hits:-0}"
  want M3402_RATIO_FALLBACK_LITERAL_HITS 0 "${ratio_hits:-0}"
  want M3402_BACKEND_DEFAULT_DUPES 0 "${backend_dupes:-0}"

  # 纯函数单测（node --test）必须通过。
  local util_out util_rc
  util_out="$(cd frontend-mobile && heavy 7200 node --test src/utils/membershipBenefits3402.test.mjs 2>&1)"
  util_rc=$?
  [ "$util_rc" = "0" ] || { fail "node --test membershipBenefits3402 exit=$util_rc"; printf '%s\n' "$util_out" | tail -20; }

  # ESLint 5 个改动源文件（no-undef 必须 0）。
  local lint_out lint_rc no_undef
  lint_out="$(cd frontend-mobile && heavy 7200 node_modules/.bin/eslint \
      src/pages-weapp/payment/Payment.jsx \
      src/pages/Payment.jsx \
      src/components/MembershipBenefitsCard.jsx \
      src/utils/membershipBenefits.mjs \
      src/utils/membershipBenefits3402.test.mjs 2>&1)"
  lint_rc=$?
  no_undef="$(printf '%s\n' "$lint_out" | grep -c 'no-undef' || true)"

  want M3402_ESLINT_EXIT 0 "$([ "${lint_rc:-1}" = "0" ] && echo 0 || echo 1)"
  want M3402_ESLINT_NO_UNDEF 0 "${no_undef:-0}"
  want M3402_ESLINT_FILES 5 5
  local r6_rc=0
  [ "${util_rc:-1}" = "0" ] || r6_rc=1
  [ "${lint_rc:-1}" = "0" ] || r6_rc=1
  exit_token M3402_R6_EXIT "$r6_rc"
  [ "${lint_rc:-1}" = "0" ] || fail "eslint exit=$lint_rc"
  return 0
}

# ---------------------------------------------------------------------------
# R7 — weapp 构建 + 原生标签探针 + 组件产物
# ---------------------------------------------------------------------------
run_r7() {
  header || return 2
  local build_out build_rc native_tags card_bundle
  build_out="$(cd frontend-mobile && heavy 7200 npm run build:weapp 2>&1)"
  build_rc=$?

  native_tags="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' frontend-mobile/dist-weapp --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  card_bundle="$(grep -rlF '[membership-benefits]' frontend-mobile/dist-weapp --include='*.js' 2>/dev/null | wc -l | tr -d ' ')"

  want M3402_WEAPP_BUILD_EXIT 0 "$([ "${build_rc:-1}" = "0" ] && echo 0 || echo 1)"
  want M3402_WEAPP_NATIVE_TAGS 0 "${native_tags:-0}"
  want M3402_WEAPP_CARD_BUNDLE 1 "$([ "${card_bundle:-0}" -gt 0 ] 2>/dev/null && echo 1 || echo 0)"
  exit_token M3402_R7_EXIT "${build_rc:-1}"
  [ "${build_rc:-1}" = "0" ] || { fail "npm run build:weapp exit=$build_rc"; printf '%s\n' "$build_out" | tail -30; }
  return 0
}

# ---------------------------------------------------------------------------
# R8 — smoke 全量回归
# ---------------------------------------------------------------------------
run_r8() {
  header || return 2
  local smoke_out smoke_rc passed_positive failed_tokens
  smoke_out="$(cd frontend-mobile && heavy 7200 npm run smoke 2>&1)"
  smoke_rc=$?

  if printf '%s\n' "$smoke_out" | grep -q 'membership-benefits-3402.test.jsx'; then
    passed_positive=1
  elif printf '%s\n' "$smoke_out" | grep -qE 'Test Files +[1-9][0-9]* passed'; then
    passed_positive=1
  else
    passed_positive=0
  fi
  failed_tokens="$(printf '%s\n' "$smoke_out" | grep -cE '[0-9]+ failed|^[[:space:]]*FAIL[[:space:]]' || true)"

  want M3402_SMOKE_EXIT 0 "$([ "${smoke_rc:-1}" = "0" ] && echo 0 || echo 1)"
  want M3402_SMOKE_PASSED_FILES_POSITIVE 1 "${passed_positive:-0}"
  want M3402_SMOKE_FAILED_TOKENS 0 "${failed_tokens:-0}"
  exit_token M3402_R8_EXIT "${smoke_rc:-1}"
  [ "${smoke_rc:-1}" = "0" ] || { fail "npm run smoke exit=$smoke_rc"; printf '%s\n' "$smoke_out" | tail -30; }
  return 0
}

run_selfcheck() {
  verify_lib_provenance "$ISSUE" || return 2
  local rc=0
  bash scripts/contract-tokens.sh --plan "$PLAN" --lint-plan || rc=1
  for f in "$SMOKE" "$CARD" "$UTIL" "$UTIL_TEST" "$H5_PAY" "$WEAPP_PAY" "$GO_TEST" scripts/verify-3402.sh; do
    [ -f "$f" ] || { echo "MISSING:$f"; rc=1; }
  done
  bash scripts/contract-tokens.sh --plan "$PLAN" --checklist || rc=1
  if [ "$rc" != "0" ]; then
    verify_lib_result fail
    return 1
  fi
  verify_lib_result pass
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
  selfcheck) run_selfcheck; exit $? ;;
esac
MODE_RC=$?

if [ "$MODE_RC" != "0" ] || [ "$FAILED" != "0" ]; then
  bash "$REPO/scripts/contract-tokens.sh" --plan "$PLAN" --issue "$ISSUE" --verify || true
  verify_lib_result fail
  exit 1
fi

verify_lib_finish "$ISSUE"
exit $?
