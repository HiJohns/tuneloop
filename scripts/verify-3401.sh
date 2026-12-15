#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3401.sh — evidence runner for #3401
#   H5/PC 支付页拿到 JSAPI prepay_id 时无可用支付方式（provider 选择按客户端能力）
#
# 用法：
#   bash scripts/verify-3401.sh r1   # backend：provider 判定 + rent 家族四组矩阵
#   bash scripts/verify-3401.sh r2   # backend：renewal 浏览器 Native + days 回填 + 小程序 JSAPI/拒绝
#   bash scripts/verify-3401.sh r3   # backend：membership 浏览器 Native + 小程序 JSAPI/拒绝 + #3400 套件回归
#   bash scripts/verify-3401.sh r4   # H5 支付页渲染：x-client-platform 头 + code_url 浮层/轮询 + prepay_id 显式失败
#   bash scripts/verify-3401.sh r5   # 既有 prepay 断言翻转后 12 用例回归
#   bash scripts/verify-3401.sh r6   # 文档口径：api.md / features.md / h5-weapp-differences.md
#   bash scripts/verify-3401.sh selfcheck  # 合同自检（lint-plan + 文件/清单存在性）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance 3401），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 重命令（go test / vitest）经 heavy-run.sh 走 host 锁，锁只包单条命令。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|selfcheck) ;;
  *)
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3401
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
PAY="frontend-mobile/src/pages/Payment.jsx"
GO_SRC="backend/handlers/wechatpay_prepay.go"
GO_TEST="backend/handlers/wechatpay_prepay_provider_3401_test.go"
SMOKE="frontend-mobile/scripts/page-smoke/payment-provider-3401.test.jsx"
DOCS_API="docs/spec/api/api.md"
DOCS_FEATURES="docs/spec/features.md"
DOCS_DIFF="docs/cases/h5-weapp-differences.md"

# 测试库连接（与 scripts/lib-2341-env.sh 同口径；调用方可用 env 覆盖）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty 只看产品代码改动：重新生成 docs/evidence/<N>/ 下的证据产物
# （以及 tmp/）不得把 dirty 翻成 true。
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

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
  bash "$HEAVY_RUN" --scope host --timeout "$tmo" -- "$@"
}

show_tokens() {
  printf '%s\n' "$1" | grep -E 'E3401_[A-Z0-9_]+=-?[0-9]+' || true
}

header() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'node=%s\npostgres=%s:%s\n' "$NODE_VERSION" "$POSTGRES_HOST" "$POSTGRES_PORT"
}

# ---------------------------------------------------------------------------
# R1 — backend：provider 矩阵 + rent 家族四组请求
# ---------------------------------------------------------------------------
run_r1() {
  header || return 2
  local out rc
  out="$(cd backend && heavy 1800 go test ./handlers \
      -run 'TestPayProvider3401|TestPrepay3401Rent' -count=1 -v 2>&1)"
  rc=$?
  show_tokens "$out"

  want E3401_PROVIDER_ROWS 4 "$(tok E3401_PROVIDER_ROWS "$out")"
  want E3401_PROVIDER_BROWSER_OPENID_JSAPI 0 "$(tok E3401_PROVIDER_BROWSER_OPENID_JSAPI "$out")"
  want E3401_PROVIDER_BROWSER_OPENID_NATIVE 1 "$(tok E3401_PROVIDER_BROWSER_OPENID_NATIVE "$out")"
  want E3401_PROVIDER_BROWSER_NOOPENID_NATIVE 1 "$(tok E3401_PROVIDER_BROWSER_NOOPENID_NATIVE "$out")"
  want E3401_PROVIDER_WEAPP_OPENID_JSAPI 1 "$(tok E3401_PROVIDER_WEAPP_OPENID_JSAPI "$out")"
  want E3401_PROVIDER_WEAPP_NOOPENID_REJECT 1 "$(tok E3401_PROVIDER_WEAPP_NOOPENID_REJECT "$out")"
  want E3401_RENT_BROWSER_CODEURL 1 "$(tok E3401_RENT_BROWSER_CODEURL "$out")"
  want E3401_RENT_BROWSER_PREPAYID_EMPTY 1 "$(tok E3401_RENT_BROWSER_PREPAYID_EMPTY "$out")"
  want E3401_RENT_BROWSER_JSAPI_CALLS 0 "$(tok E3401_RENT_BROWSER_JSAPI_CALLS "$out")"
  want E3401_RENT_BROWSER_METHOD_NATIVE 1 "$(tok E3401_RENT_BROWSER_METHOD_NATIVE "$out")"
  want E3401_RENT_BROWSER_IAM_CALLS 0 "$(tok E3401_RENT_BROWSER_IAM_CALLS "$out")"
  want E3401_RENT_WEAPP_PREPAYID 1 "$(tok E3401_RENT_WEAPP_PREPAYID "$out")"
  want E3401_RENT_WEAPP_NATIVE_CALLS 0 "$(tok E3401_RENT_WEAPP_NATIVE_CALLS "$out")"
  want E3401_RENT_WEAPP_METHOD_JSAPI 1 "$(tok E3401_RENT_WEAPP_METHOD_JSAPI "$out")"
  want E3401_RENT_WEAPP_NOOPENID_CODE 40002 "$(tok E3401_RENT_WEAPP_NOOPENID_CODE "$out")"
  want E3401_RENT_WEAPP_NOOPENID_RECORDS 0 "$(tok E3401_RENT_WEAPP_NOOPENID_RECORDS "$out")"
  want E3401_RG_LEGACY_BROWSER_OPENID_JSAPI 1 "$(tok E3401_RG_LEGACY_BROWSER_OPENID_JSAPI "$out")"
  want E3401_RG_NEW_BROWSER_OPENID_NATIVE 1 "$(tok E3401_RG_NEW_BROWSER_OPENID_NATIVE "$out")"
  want E3401_RG_DIFF 1 "$(tok E3401_RG_DIFF "$out")"

  [ "$rc" = "0" ] || fail "go test R1 exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — backend：renewal 分支
# ---------------------------------------------------------------------------
run_r2() {
  header || return 2
  local out rc
  out="$(cd backend && heavy 1800 go test ./handlers \
      -run 'TestPrepay3401Renewal' -count=1 -v 2>&1)"
  rc=$?
  show_tokens "$out"

  want E3401_RENEWAL_BROWSER_CODEURL 1 "$(tok E3401_RENEWAL_BROWSER_CODEURL "$out")"
  want E3401_RENEWAL_BROWSER_METHOD_NATIVE 1 "$(tok E3401_RENEWAL_BROWSER_METHOD_NATIVE "$out")"
  want E3401_RENEWAL_BROWSER_JSAPI_CALLS 0 "$(tok E3401_RENEWAL_BROWSER_JSAPI_CALLS "$out")"
  want E3401_RENEWAL_DAYS 1 "$(tok E3401_RENEWAL_DAYS "$out")"
  want E3401_RENEWAL_AMOUNT_CENTS 3600 "$(tok E3401_RENEWAL_AMOUNT_CENTS "$out")"
  want E3401_RENEWAL_WEAPP_PREPAYID 1 "$(tok E3401_RENEWAL_WEAPP_PREPAYID "$out")"
  want E3401_RENEWAL_WEAPP_METHOD_JSAPI 1 "$(tok E3401_RENEWAL_WEAPP_METHOD_JSAPI "$out")"
  want E3401_RENEWAL_WEAPP_NOOPENID_CODE 40002 "$(tok E3401_RENEWAL_WEAPP_NOOPENID_CODE "$out")"
  want E3401_RENEWAL_WEAPP_NOOPENID_RECORDS 0 "$(tok E3401_RENEWAL_WEAPP_NOOPENID_RECORDS "$out")"

  [ "$rc" = "0" ] || fail "go test R2 exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — backend：membership 分支 + #3400 套件回归
# ---------------------------------------------------------------------------
run_r3() {
  header || return 2
  local out rc out_a rc_a out_b rc_b
  out="$(cd backend && heavy 1800 go test ./handlers \
      -run 'TestPrepay3401Membership' -count=1 -v 2>&1)"
  rc=$?
  out_a="$(cd backend && heavy 1800 go test ./handlers \
      -run 'TestMembershipPrepay3400' -count=1 2>&1)"
  rc_a=$?
  out_b="$(cd backend && heavy 1800 go test ./handlers \
      -run 'TestPayProvider3400' -count=1 2>&1)"
  rc_b=$?
  show_tokens "$out"

  want E3401_MEMBERSHIP_BROWSER_CODEURL 1 "$(tok E3401_MEMBERSHIP_BROWSER_CODEURL "$out")"
  want E3401_MEMBERSHIP_BROWSER_PREPAYID_EMPTY 1 "$(tok E3401_MEMBERSHIP_BROWSER_PREPAYID_EMPTY "$out")"
  want E3401_MEMBERSHIP_BROWSER_METHOD_NATIVE 1 "$(tok E3401_MEMBERSHIP_BROWSER_METHOD_NATIVE "$out")"
  want E3401_MEMBERSHIP_BROWSER_JSAPI_CALLS 0 "$(tok E3401_MEMBERSHIP_BROWSER_JSAPI_CALLS "$out")"
  want E3401_MEMBERSHIP_WEAPP_PREPAYID 1 "$(tok E3401_MEMBERSHIP_WEAPP_PREPAYID "$out")"
  want E3401_MEMBERSHIP_WEAPP_METHOD_JSAPI 1 "$(tok E3401_MEMBERSHIP_WEAPP_METHOD_JSAPI "$out")"
  want E3401_MEMBERSHIP_WEAPP_NOOPENID_CODE 40002 "$(tok E3401_MEMBERSHIP_WEAPP_NOOPENID_CODE "$out")"
  local suite_exit=0
  if [ "$rc_a" != "0" ] || [ "$rc_b" != "0" ]; then
    suite_exit=1
    fail "m3400 suite rc_a=$rc_a rc_b=$rc_b"
  fi
  want E3401_M3400_SUITE_EXIT 0 "$suite_exit"

  [ "$rc" = "0" ] || fail "go test R3 exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — H5 支付页渲染（vitest + @testing-library）
# ---------------------------------------------------------------------------
run_r4() {
  header || return 2
  local out rc
  out="$(cd frontend-mobile && heavy 1200 node_modules/.bin/vitest run \
      --config vitest.config.js scripts/page-smoke/payment-provider-3401.test.jsx \
      -t 'R4' --reporter=verbose 2>&1)"
  rc=$?
  show_tokens "$out"

  want E3401_H5_PREPAY_HEADER_H5 1 "$(tok E3401_H5_PREPAY_HEADER_H5 "$out")"
  want E3401_H5_PREPAY_ORDER_TYPE_RENEWAL 1 "$(tok E3401_H5_PREPAY_ORDER_TYPE_RENEWAL "$out")"
  want E3401_H5_QR_OVERLAY 1 "$(tok E3401_H5_QR_OVERLAY "$out")"
  want E3401_H5_QR_TITLE 1 "$(tok E3401_H5_QR_TITLE "$out")"
  want E3401_H5_QUERY_CALLS 1 "$(tok E3401_H5_QUERY_CALLS "$out")"
  want E3401_H5_PREPAYID_OVERLAY 0 "$(tok E3401_H5_PREPAYID_OVERLAY "$out")"
  want E3401_H5_PREPAYID_ALERT 1 "$(tok E3401_H5_PREPAYID_ALERT "$out")"
  want E3401_H5_PREPAYID_QUERY_CALLS 0 "$(tok E3401_H5_PREPAYID_QUERY_CALLS "$out")"
  want E3401_H5_PREPAYID_SUCCESS 0 "$(tok E3401_H5_PREPAYID_SUCCESS "$out")"

  [ "$rc" = "0" ] || fail "vitest R4 exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R5 — 既有 prepay 断言翻转后 12 用例回归
# ---------------------------------------------------------------------------
run_r5() {
  header || return 2
  local names out rc pass fail_count sites
  names='TestMembershipFlow|TestPrepayMembership_NonMock|TestPrepayRent_OpenIDResolvedFromBindings|TestPrepayMembership_SessionOpenIDBackfill|TestPrepayRentWithCoupon_ENO|TestPrepayRent_WeappNoOpenID_Rejects|TestPrepayRent_NoOpenID_PCNativeFallback|TestPrepayMembership_NotPaid_Proceeds|TestPrepayMembershipWithCoupon_ENO|TestPrepayRenewal_BackfillsDaysFromConfirmRecord|TestPrepayCoupon_Consistency_2291|TestPrepayCoupon_ENO_Permille10'
  out="$(cd backend && heavy 1800 go test ./handlers \
      -run "^($names)$" -count=1 -v 2>&1)"
  rc=$?
  pass="$(printf '%s\n' "$out" | grep -cE "^--- PASS: ($names) " || true)"
  fail_count="$(printf '%s\n' "$out" | grep -cE "^--- FAIL: ($names) " || true)"
  sites="$(grep -c 'X-Client-Platform' backend/handlers/membership_flow_test.go || true)"
  printf '%s\n' "$out" | grep -E '^--- (PASS|FAIL): ' | head -20 || true

  want E3401_REGRESSION_EXIT 0 "$rc"
  want E3401_REGRESSION_PASS 12 "$pass"
  want E3401_REGRESSION_FAIL 0 "$fail_count"
  want E3401_WEAPP_HEADER_SITES 6 "$sites"

  [ "$rc" = "0" ] || fail "go test R5 exit=$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R6 — 文档口径（静态 grep / 段内断言）
# ---------------------------------------------------------------------------
run_r6() {
  header || return 2

  local api_section api_contract api_header api_browser api_weapp
  local feat_native feat_mweb a2_line a2_ok h21 c9 c7a c7b c8a c8b c7ok c8ok
  api_section="$(awk '/^### 8\.11\.2 创建预付支付/{flag=1} flag{print} flag && /^---$/{exit}' "$DOCS_API")"
  api_contract="$(printf '%s\n' "$api_section" | grep -cF '客户端能力与支付 provider（#3401）' || true)"
  api_header="$(printf '%s\n' "$api_section" | grep -cF 'X-Client-Platform' || true)"
  api_browser="$(printf '%s\n' "$api_section" | grep -cF 'H5/PC 浏览器' || true)"
  api_weapp="$(printf '%s\n' "$api_section" | grep -cF '小程序恒 **JSAPI**' || true)"
  feat_native="$(grep -cF 'Native 扫码（H5 与 PC 浏览器）' "$DOCS_FEATURES" || true)"
  feat_mweb="$(grep -cF 'H5 移动端' "$DOCS_FEATURES" || true)"
  a2_line="$(grep -E '^\| A2 \|' "$DOCS_DIFF" | head -1 || true)"
  a2_ok=0
  case "$a2_line" in
    *"见 #3401"*"服务端按客户端能力选 provider（weapp=JSAPI；H5/PC=Native，与 openid 无关，#3401）"*) a2_ok=1 ;;
  esac
  h21="$(grep -cE '^\| 支付 provider 选择（#3401） \|.*payProviderFor' "$DOCS_DIFF" || true)"
  c9="$(grep -cE '^\| C9 \|.*#3401' "$DOCS_DIFF" || true)"
  c7a="$(grep -cE '^\| C7 \|.*#3400' "$DOCS_DIFF" || true)"
  c7b="$(grep -cE '^\| C7 \|.*#3401' "$DOCS_DIFF" || true)"
  c8a="$(grep -cE '^\| C8 \|.*#3402' "$DOCS_DIFF" || true)"
  c8b="$(grep -cE '^\| C8 \|.*#3401' "$DOCS_DIFF" || true)"
  c7ok=0; [ "$c7a" = "1" ] && [ "$c7b" = "0" ] && c7ok=1
  c8ok=0; [ "$c8a" = "1" ] && [ "$c8b" = "0" ] && c8ok=1

  printf 'api_section_lines=%s features_native=%s features_mweb=%s h21=%s c9=%s c7=%s/%s c8=%s/%s\n' \
    "$(printf '%s\n' "$api_section" | grep -c . || true)" "${feat_native:-0}" "${feat_mweb:-0}" \
    "${h21:-0}" "${c9:-0}" "${c7a:-0}" "${c7b:-0}" "${c8a:-0}" "${c8b:-0}"

  if [ "$(printf '%s\n' "$api_section" | grep -c . || true)" -lt 5 ] 2>/dev/null; then
    fail "api.md §8.11.2 section not found or truncated"
  fi

  want E3401_DOC_API_CONTRACT 1 "$([ "${api_contract:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want E3401_DOC_API_HEADER 1 "$([ "${api_header:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want E3401_DOC_API_BROWSER_NATIVE 1 "$([ "${api_browser:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want E3401_DOC_API_WEAPP_JSAPI 1 "$([ "${api_weapp:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want E3401_DOC_FEATURES_NATIVE 1 "$([ "${feat_native:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want E3401_DOC_FEATURES_MWEB 0 "${feat_mweb:-0}"
  want E3401_DOC_H5WEAPP_A2 1 "$a2_ok"
  want E3401_DOC_H5WEAPP_21 1 "$([ "${h21:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want E3401_DOC_H5WEAPP_C9 1 "$([ "${c9:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0)"
  want E3401_DOC_H5WEAPP_C7_PRESERVED 1 "$c7ok"
  want E3401_DOC_H5WEAPP_C8_PRESERVED 1 "$c8ok"
  return 0
}

run_selfcheck() {
  verify_lib_provenance "$ISSUE" || return 2
  local rc=0
  bash scripts/contract-tokens.sh --plan "$PLAN" --lint-plan || rc=1
  for f in "$PAY" "$GO_SRC" "$GO_TEST" "$SMOKE" "$DOCS_API" "$DOCS_FEATURES" "$DOCS_DIFF"; do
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
