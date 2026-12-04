#!/usr/bin/env bash
# verify-3005.sh — 40310 调用点证据生成器（#3005）
#
# 背景：`services/api.js`（#3004）不再把 40310 变成全局 redirect，而是抛结构化错误，
# 下单/支付调用点必须自己「先暂存 → 可关闭对话框 → 按 data.reasons 分流」。
#
# 行定义（Accepted Plan #3005 Rev 1）：
#   r1  H5 Checkout：暂存先于对话框 / 取消零导航 / reasons 分流 / 暂存失败文案诚实
#       → docs/evidence/3005/R1-h5-checkout.txt
#   r2  weapp Checkout：同一口径（Taro.navigateTo 到 /pages-weapp/*）
#       → docs/evidence/3005/R2-weapp-checkout.txt
#   r3  纯决策模块真值表（node --test）
#       → docs/evidence/3005/R3-identity-gate.txt
#   r4  Payment 源码守卫：不再引用核身页 + 会员成功落点走 postMembershipLanding
#       → docs/evidence/3005/R4-payment-landing.txt
#
# 用法：bash scripts/verify-3005.sh r1|r2|r3|r4
# 产物首行 provenance，末行 `# RESULT=PASS|FAIL`；dirty 判 FAIL。
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
MOBILE="$REPO/frontend-mobile"
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/3005}"; mkdir -p "$OUT_DIR"

HEAD_SHA="$(git rev-parse HEAD)"
BUILD="1.0.$(git rev-parse --short HEAD)"
DIRTY_LINES="$(git status --porcelain 2>/dev/null | grep -Ev '^(..|\?\?) (docs/evidence/3005/|tmp/)' || true)"
if [ -n "$DIRTY_LINES" ]; then DIRTY=true; else DIRTY=false; fi
PROV="# build=$BUILD # commit=$HEAD_SHA # dirty=$DIRTY"

case "$MODE" in
  r1) ARTIFACT="R1-h5-checkout.txt" ;;
  r2) ARTIFACT="R2-weapp-checkout.txt" ;;
  r3) ARTIFACT="R3-identity-gate.txt" ;;
  r4) ARTIFACT="R4-payment-landing.txt" ;;
esac

BODY="$(mktemp "$REPO/tmp/verify3005-${MODE}.XXXXXX")"
LOG="$(mktemp "$REPO/tmp/verify3005-${MODE}-log.XXXXXX")"
trap 'rm -f "$BODY" "$LOG"' EXIT

RC=0
{
  echo "$PROV"
  echo "# issue=3005 mode=$MODE head=$(git rev-parse --short HEAD)"
  echo

  case "$MODE" in
    r1|r2)
      if [ "$MODE" = "r1" ]; then FILTER='H5 下单 40310'; PREFIX='H5'; else FILTER='weapp 下单 40310'; PREFIX='WEAPP'; fi
      ( cd "$MOBILE" && ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/identity-gate-3005.test.jsx -t "$FILTER" ) > "$LOG" 2>&1
      VRC=$?
      grep -E "^(H5|WEAPP|R1|R2)_" "$LOG" || true
      if [ "$VRC" != "0" ]; then
        echo "VITEST_FAILED=$VRC"
        RC=1
      fi
      if [ "$MODE" = "r1" ]; then
        grep -qx "H5_CACHE_BEFORE_DIALOG=1" "$LOG" || RC=1
        grep -qx "H5_CANCEL_NO_NAV=1" "$LOG" || RC=1
        grep -qx "H5_TARGET_FACE=1" "$LOG" || RC=1
        grep -qx "H5_TARGET_IDPHOTO=1" "$LOG" || RC=1
        grep -qx "H5_CACHE_FAIL_MSG=1" "$LOG" || RC=1
        grep -qx "R1_OK=1" "$LOG" || RC=1
      else
        grep -qx "WEAPP_CACHE_BEFORE_DIALOG=1" "$LOG" || RC=1
        grep -qx "WEAPP_CANCEL_NO_NAV=1" "$LOG" || RC=1
        grep -qx "WEAPP_TARGET_FACE=1" "$LOG" || RC=1
        grep -qx "WEAPP_TARGET_IDPHOTO=1" "$LOG" || RC=1
        grep -qx "R2_OK=1" "$LOG" || RC=1
      fi
      ;;
    r3)
      ( cd "$MOBILE" && node --test src/utils/identityGate.test.mjs ) > "$LOG" 2>&1
      TRC=$?
      # node --test 在非 TTY 下会把子进程 stdout 前缀成 "# "，归一化后再断言。
      sed -i 's/^# //' "$LOG"
      grep -E "^(TARGET|MSG|LANDING|R3)_" "$LOG" || true
      if [ "$TRC" != "0" ]; then
        echo "NODE_TEST_FAILED=$TRC"
        RC=1
      fi
      grep -qx "TARGET_IDPHOTO=1" "$LOG" || RC=1
      grep -qx "TARGET_FACE=1" "$LOG" || RC=1
      grep -qx "TARGET_UNKNOWN_IDPHOTO=1" "$LOG" || RC=1
      grep -qx "MSG_CACHED_HONEST=1" "$LOG" || RC=1
      grep -qx "MSG_UNCACHED_NO_CLAIM=1" "$LOG" || RC=1
      grep -qx "LANDING_H5=1" "$LOG" || RC=1
      grep -qx "LANDING_WEAPP=1" "$LOG" || RC=1
      grep -qx "R3_OK=1" "$LOG" || RC=1
      ;;
    r4)
      H5_PAY="frontend-mobile/src/pages/Payment.jsx"
      WEAPP_PAY="frontend-mobile/src/pages-weapp/payment/Payment.jsx"
      HITS=$(grep -c "face-verify" "$H5_PAY" "$WEAPP_PAY" 2>/dev/null | awk -F: '{s+=$2} END{print s+0}')
      REFS=$(grep -l "postMembershipLanding" "$H5_PAY" "$WEAPP_PAY" 2>/dev/null | wc -l | tr -d ' ')
      echo "PAYMENT_FACE_VERIFY_HITS=$HITS"
      echo "PAYMENT_LANDING_REF_FILES=$REFS"
      echo "PAYMENT_LANDING_HOME=$([ "$REFS" = "2" ] && echo 1 || echo 0)"
      [ "$HITS" = "0" ] || RC=1
      [ "$REFS" = "2" ] || RC=1
      echo "R4_OK=$([ "$HITS" = "0" ] && [ "$REFS" = "2" ] && echo 1 || echo 0)"
      ;;
  esac
} > "$BODY" 2>&1

if [ "$RC" = "0" ] && [ "$DIRTY" = "false" ]; then
  echo "# RESULT=PASS" >> "$BODY"
else
  echo "# RESULT=FAIL" >> "$BODY"
  RC=1
fi

cp "$BODY" "$OUT_DIR/$ARTIFACT"
cat "$BODY"
exit "$RC"
