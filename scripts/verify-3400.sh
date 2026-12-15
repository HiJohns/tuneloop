#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3400.sh — evidence runner for #3400
#   H5 会员费支付页缺 membership 装载分支（/pay/calculate 不支持 membership
#   → 注册末跳落「支付数据不存在」）
#
# 用法：
#   bash scripts/verify-3400.sh r1   # backend：provider 判定 + Web Native 回退 + 服务端定价 + 小程序拒绝 + JSAPI 不回归
#   bash scripts/verify-3400.sh r2   # 前端纯函数：元→分 / URL 分解析（非法值 0）
#   bash scripts/verify-3400.sh r3   # H5 会员费页正向：装载明细 + 不请求 calculate + prepay + 二维码浮层
#   bash scripts/verify-3400.sh r4   # H5 会员费页终止态：缺/0/小数 amount
#   bash scripts/verify-3400.sh r5   # 红绿实证：剔除装载分支的副本必须判红
#   bash scripts/verify-3400.sh r6   # 文档收口：h5-weapp-differences + api.md §8.11.2
#   bash scripts/verify-3400.sh r7   # 翻转 #3394 membership 断言：渲染会员入会费 + 0 calculate/prepay
#   bash scripts/verify-3400.sh selfcheck  # 合同自检（lint-plan + 标记/文件存在性）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance 3400），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 重命令（go test / node --test / vitest）经 heavy-run.sh 走 host 锁，锁只包单条命令。
#   * r5 生成的 `PaymentAuditDefect.jsx` 与临时 vitest 配置在退出时清理（trap）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|selfcheck) ;;
  *)
    sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3400
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
PAY="frontend-mobile/src/pages/Payment.jsx"
REG="frontend-mobile/src/pages/Register.jsx"
FEE="frontend-mobile/src/utils/membershipFee.mjs"
FEE_TEST="frontend-mobile/src/utils/membershipFee3400.test.mjs"
GO_SRC="backend/handlers/wechatpay_prepay.go"
GO_TEST="backend/handlers/membership_prepay_3400_test.go"
SMOKE="frontend-mobile/scripts/page-smoke/payment-membership-3400.test.jsx"
DEFECT_SPEC="frontend-mobile/scripts/page-smoke/payment-membership-3400-defect.spec.jsx"
DEFECT_PAGE="frontend-mobile/src/pages/PaymentAuditDefect.jsx"
DEFECT_CFG="frontend-mobile/vitest.3400defect.config.mjs"
DOCS_DIFF="docs/cases/h5-weapp-differences.md"
DOCS_API="docs/spec/api/api.md"

# 测试库连接（与 scripts/lib-2341-env.sh 同口径；调用方可用 env 覆盖）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty 只看产品代码改动：重新生成 docs/evidence/<N>/ 下已跟踪的
# 证据产物（以及 tmp/）不得把 dirty 翻成 true（与 #3491 同口径）。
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

# want TOKEN EXPECTED ACTUAL — emit EXPECTED on match, else 0 + FAIL line.
want() {
  local token="$1" expected="$2" actual="${3:-0}"
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

# tok TOKEN <output> — last NAME=VALUE occurrence in the command output.
tok() {
  local name="$1" out="$2"
  printf '%s\n' "$out" | grep -oE "(^|[^A-Za-z0-9_])$name=[0-9]+" | tail -1 | sed -E "s/.*$name=//"
}

# 代码 fix 提交（不可变 pin，禁止从 git 历史反推 —— check-evidence-pins.sh #3434）。
FIX_COMMIT_PIN="b2dd6fe7575ed88b8287e85cbdf7555ed6f8be0c"
export FIX_REF="$FIX_COMMIT_PIN"
FIX_COMMIT="$FIX_COMMIT_PIN"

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

heavy() { # heavy <timeout> <cmd...> — host-level lock (lock-dir.sh default)
  local tmo="$1"
  shift
  bash "$HEAVY_RUN" --timeout "$tmo" -- "$@"
}

cleanup_generated() {
  rm -f "$REPO/$DEFECT_PAGE" "$REPO/$DEFECT_CFG"
}
trap cleanup_generated EXIT

show_tokens() { # 只回显与本单相关的 token 行（避免整段测试日志进 artifact）
  printf '%s\n' "$1" | grep -E 'M3400_[A-Z0-9_]+=[0-9]+|^(defect|fixed)_calculate_calls=[0-9]+' || true
}

header() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\npostgres=%s:%s\n' "$FIX_COMMIT" "$NODE_VERSION" "$POSTGRES_HOST" "$POSTGRES_PORT"
}

# ---------------------------------------------------------------------------
# R1 — backend：payProviderFor 单一判定 + membership 浏览器 Native + 服务端定价
# ---------------------------------------------------------------------------
run_r1() {
  header || return 2
  local out rc
  out="$(cd backend && heavy 1800 go test ./handlers \
      -run 'TestMembershipPrepay3400|TestPayProvider3400' -count=1 -v 2>&1)"
  rc=$?
  show_tokens "$out"

  want M3400_H5_CODEURL 1 "$(tok M3400_H5_CODEURL "$out")"
  want M3400_H5_METHOD_NATIVE 1 "$(tok M3400_H5_METHOD_NATIVE "$out")"
  want M3400_H5_RECORD_AMOUNT_CENTS 9900 "$(tok M3400_H5_RECORD_AMOUNT_CENTS "$out")"
  want M3400_H5_CLIENT_AMOUNT_CENTS 1 "$(tok M3400_H5_CLIENT_AMOUNT_CENTS "$out")"
  want M3400_SETTING_PRICE_CENTS 19900 "$(tok M3400_SETTING_PRICE_CENTS "$out")"
  want M3400_WEAPP_REJECT_CODE 40002 "$(tok M3400_WEAPP_REJECT_CODE "$out")"
  want M3400_WEAPP_RECORDS 0 "$(tok M3400_WEAPP_RECORDS "$out")"
  want M3400_JSAPI_PREPAYID_PRESENT 1 "$(tok M3400_JSAPI_PREPAYID_PRESENT "$out")"
  want M3400_PROVIDER_ROWS 4 "$(tok M3400_PROVIDER_ROWS "$out")"
  want M3400_RG_LEGACY_REJECT 1 "$(tok M3400_RG_LEGACY_REJECT "$out")"

  [ "$rc" = "0" ] || fail "go test ./handlers exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — 前端纯函数：元→分 / URL 分解析（非法值 0，不发明金额）
# ---------------------------------------------------------------------------
run_r2() {
  header || return 2
  local out rc
  out="$(cd frontend-mobile && heavy 600 node --test src/utils/membershipFee3400.test.mjs 2>&1)"
  rc=$?
  show_tokens "$out"

  want M3400_FEE_YUAN_99 9900 "$(tok M3400_FEE_YUAN_99 "$out")"
  want M3400_FEE_YUAN_STRING 19950 "$(tok M3400_FEE_YUAN_STRING "$out")"
  want M3400_FEE_INVALID 0 "$(tok M3400_FEE_INVALID "$out")"
  want M3400_PARAM_CENTS_9900 9900 "$(tok M3400_PARAM_CENTS_9900 "$out")"
  want M3400_PARAM_FRACTION 0 "$(tok M3400_PARAM_FRACTION "$out")"
  want M3400_PARAM_NEGATIVE 0 "$(tok M3400_PARAM_NEGATIVE "$out")"

  [ "$rc" = "0" ] || fail "node --test exit=$rc"
  return 0
}

# run_vitest <timeout> <name filter> — 单文件 vitest（H5 page-smoke）。
run_vitest() {
  local tmo="$1" filter="$2"
  ( cd frontend-mobile && heavy "$tmo" node_modules/.bin/vitest run \
      --config vitest.config.js "${SMOKE#frontend-mobile/}" -t "$filter" --reporter=verbose 2>&1 )
}

# ---------------------------------------------------------------------------
# R3 — H5 会员费页正向（render + fireEvent，不请求 /pay/calculate）
# ---------------------------------------------------------------------------
run_r3() {
  header || return 2
  local out rc
  out="$(run_vitest 1200 'M3400P')"
  rc=$?
  show_tokens "$out"

  want M3400_RENDER_TITLE 1 "$(tok M3400_RENDER_TITLE "$out")"
  want M3400_RENDER_ITEM 1 "$(tok M3400_RENDER_ITEM "$out")"
  want M3400_RENDER_TOTAL_CENTS 9900 "$(tok M3400_RENDER_TOTAL_CENTS "$out")"
  want M3400_CALCULATE_CALLS 0 "$(tok M3400_CALCULATE_CALLS "$out")"
  want M3400_PREPAY_ORDER_TYPE_MEMBERSHIP 1 "$(tok M3400_PREPAY_ORDER_TYPE_MEMBERSHIP "$out")"
  want M3400_PREPAY_ORDER_ID_EMPTY 1 "$(tok M3400_PREPAY_ORDER_ID_EMPTY "$out")"
  want M3400_PREPAY_AMOUNT_YUAN 99 "$(tok M3400_PREPAY_AMOUNT_YUAN "$out")"
  want M3400_PREPAY_QR_OVERLAY 1 "$(tok M3400_PREPAY_QR_OVERLAY "$out")"

  [ "$rc" = "0" ] || fail "vitest M3400P exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — H5 会员费页终止态（缺 / 0 / 小数 amount）
# ---------------------------------------------------------------------------
run_r4() {
  header || return 2
  local out rc
  out="$(run_vitest 1200 'M3400N')"
  rc=$?
  show_tokens "$out"

  want M3400_TERMINAL_MISSING 1 "$(tok M3400_TERMINAL_MISSING "$out")"
  want M3400_TERMINAL_ZERO 1 "$(tok M3400_TERMINAL_ZERO "$out")"
  want M3400_TERMINAL_FRACTION 1 "$(tok M3400_TERMINAL_FRACTION "$out")"
  want M3400_CALCULATE_CALLS_NEG 0 "$(tok M3400_CALCULATE_CALLS_NEG "$out")"

  [ "$rc" = "0" ] || fail "vitest M3400N exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R5 — 红绿实证：剔除 #3400-BEGIN/END 区间的副本必须判红
# ---------------------------------------------------------------------------
run_r5() {
  header || return 2

  local markers
  markers="$(grep -c '^ *// #3400-BEGIN membership$' "$PAY" 2>/dev/null || true)"
  local end_markers
  end_markers="$(grep -c '^ *// #3400-END membership$' "$PAY" 2>/dev/null || true)"
  if [ "${markers:-0}" != "1" ] || [ "${end_markers:-0}" != "1" ]; then
    fail "membership markers BEGIN=${markers:-0} END=${end_markers:-0} (expected 1/1)"
    return 0
  fi

  awk '
    /^ *\/\/ #3400-BEGIN membership$/ { skip = 1 }
    skip && /^ *\/\/ #3400-END membership$/ { skip = 0; next }
    !skip { print }
  ' "$PAY" > "$DEFECT_PAGE" || { fail "generate defect copy"; return 0; }

  if grep -q 'membershipAmountCentsFromParam(searchParams' "$DEFECT_PAGE"; then
    fail "defect copy still contains the membership loader"
    return 0
  fi

  cat > "$DEFECT_CFG" <<'CFG'
import base from './vitest.config.js'

export default {
  ...base,
  test: {
    ...base.test,
    include: ['scripts/page-smoke/payment-membership-3400-defect.spec.jsx'],
  },
}
CFG

  local defect_out defect_rc fixed_out fixed_rc
  defect_out="$( cd frontend-mobile && M3400_DEFECT_MODE=defect heavy 900 \
    node_modules/.bin/vitest run --config vitest.3400defect.config.mjs 2>&1 )"
  defect_rc=$?
  fixed_out="$( cd frontend-mobile && M3400_DEFECT_MODE=fixed heavy 900 \
    node_modules/.bin/vitest run --config vitest.3400defect.config.mjs 2>&1 )"
  fixed_rc=$?

  show_tokens "$defect_out"
  show_tokens "$fixed_out"

  local defect_calls fixed_calls
  defect_calls="$(tok defect_calculate_calls "$defect_out")"
  fixed_calls="$(tok fixed_calculate_calls "$fixed_out")"

  want M3400_RG_DEFECT_RC 1 "$([ "${defect_rc:-1}" != "0" ] && echo 1 || echo 0)"
  want M3400_RG_DEFECT_CALCULATE_CALLS 1 "$([ "${defect_calls:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want M3400_RG_FIXED_CALCULATE_CALLS 0 "${fixed_calls:-missing}"

  [ "${fixed_rc:-1}" = "0" ] || fail "fixed-mode vitest exit=$fixed_rc"
  return 0
}

# ---------------------------------------------------------------------------
# R6 — 文档收口（静态 grep；段内断言，避免别处命中冒充）
# ---------------------------------------------------------------------------
run_r6() {
  header || return 2

  local c6 c7 c8 a2 a29 a30 a31 a32 api_section api_price api_native
  c6="$(grep -cE '^\| C6 \|.*#3381' "$DOCS_DIFF" 2>/dev/null || true)"
  c7="$(grep -cE '^\| C7 \|.*#3400' "$DOCS_DIFF" 2>/dev/null || true)"
  c8="$(grep -cE '^\| C8 \|.*#3402' "$DOCS_DIFF" 2>/dev/null || true)"
  a2="$(grep -cE '^\| A2 \|.*#3401' "$DOCS_DIFF" 2>/dev/null || true)"
  a29="$(grep -cE '^\| A29 \|.*#3372' "$DOCS_DIFF" 2>/dev/null || true)"
  a30="$(grep -cE '^\| A30 \|.*#3381' "$DOCS_DIFF" 2>/dev/null || true)"
  a31="$(grep -cE '^\| A31 \|.*#3491' "$DOCS_DIFF" 2>/dev/null || true)"
  a32="$(grep -cE '^\| A32 \|.*#3400' "$DOCS_DIFF" 2>/dev/null || true)"
  api_section="$(awk '/^### 8\.11\.2 创建预付支付/{flag=1} flag{print} flag && /^---$/{exit}' "$DOCS_API")"
  api_price="$(printf '%s\n' "$api_section" | grep -cF 'system_settings.membership_fee' || true)"
  api_native="$(printf '%s\n' "$api_section" | grep -cF 'code_url' || true)"

  printf 'C6=%s C7=%s C8=%s A2_NOTE=%s A29=%s A30=%s A31=%s A32=%s API_SECTION_LINES=%s API_PRICE=%s API_NATIVE=%s\n' \
    "${c6:-0}" "${c7:-0}" "${c8:-0}" "${a2:-0}" "${a29:-0}" "${a30:-0}" "${a31:-0}" "${a32:-0}" \
    "$(printf '%s\n' "$api_section" | grep -c . || true)" "${api_price:-0}" "${api_native:-0}"

  # 损坏输入拒绝：段必须存在（空段不得当作「通过」）。
  if [ "$(printf '%s\n' "$api_section" | grep -c . || true)" -lt 5 ] 2>/dev/null; then
    fail "api.md §8.11.2 section not found or truncated"
  fi
  # C6/A29/A30/A31 必须原样保留（各 ≥1），不能被本单覆盖。
  [ "${a29:-0}" -ge 1 ] 2>/dev/null || fail "A29 (#3372) row lost"
  [ "${a30:-0}" -ge 1 ] 2>/dev/null || fail "A30 (#3381) row lost"
  [ "${a31:-0}" -ge 1 ] 2>/dev/null || fail "A31 (#3491) row lost"
  [ "${c6:-0}" -ge 1 ] 2>/dev/null || fail "C6 (#3381) row lost"

  want M3400_DOC_C7 1 "$([ "${c7:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want M3400_DOC_C8 1 "$([ "${c8:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want M3400_DOC_C6_PRESERVED 1 "$([ "${c6:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want M3400_DOC_A2_NOTE 1 "$([ "${a2:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want M3400_DOC_A32_ROW 1 "$([ "${a32:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want M3400_DOC_A31_PRESERVED 1 "$([ "${a31:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want M3400_DOC_API_PRICE 1 "$([ "${api_price:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want M3400_DOC_API_NATIVE 1 "$([ "${api_native:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  return 0
}

# ---------------------------------------------------------------------------
# R7 — 翻转既有 #3394 membership 断言（渲染会员入会费 + 0 calculate/prepay）
# ---------------------------------------------------------------------------
run_r7() {
  header || return 2
  local out rc
  out="$( cd frontend-mobile && heavy 1200 node_modules/.bin/vitest run \
      --config vitest.config.js scripts/page-smoke/missing-param-terminal-3394.test.jsx \
      --reporter=verbose 2>&1 )"
  rc=$?
  printf '%s\n' "$out" | grep -E '^R3_(MEMBERSHIP_WITHOUT_ID|MEMBERSHIP_NO_CALCULATE|PAYMENT_WITH_PARAM|REPAIR_QUOTE_WITH_PARAM|CANONICAL_ROUTES_WIRED)=[0-9]+' || true

  want M3400_FLIPPED_3394_PASS 1 "$([ "${rc:-1}" = "0" ] && echo 1 || echo 0)"
  want M3400_FLIPPED_3394_MEMBERSHIP_WITHOUT_ID 1 "$(tok R3_MEMBERSHIP_WITHOUT_ID "$out")"
  want M3400_FLIPPED_3394_NO_CALCULATE 1 "$(tok R3_MEMBERSHIP_NO_CALCULATE "$out")"

  [ "${rc:-1}" = "0" ] || fail "vitest missing-param-terminal-3394 exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# selfcheck — 合同自检（不是证据行）
# ---------------------------------------------------------------------------
run_selfcheck() {
  verify_lib_provenance "$ISSUE" || return 2
  local rc=0
  bash scripts/contract-tokens.sh --plan "$PLAN" --lint-plan || rc=1
  for f in "$PAY" "$REG" "$FEE" "$FEE_TEST" "$GO_SRC" "$GO_TEST" "$SMOKE" "$DEFECT_SPEC" "$DOCS_DIFF" "$DOCS_API"; do
    [ -f "$f" ] || { echo "MISSING:$f"; rc=1; }
  done
  grep -qE '^ *// #3400-BEGIN membership$' "$PAY" || { echo 'MISSING:marker BEGIN'; rc=1; }
  grep -qE '^ *// #3400-END membership$' "$PAY" || { echo 'MISSING:marker END'; rc=1; }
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
