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
#   r6  核心文档 doc-guard：旧口径清零 + §2.6.2a-1 新语义小节块（Rev 2）
#       → docs/evidence/3005/R6-doc-guard.txt
#   r7  暂存动作单一 owner + 决策模块保持纯函数（Rev 2）
#       → docs/evidence/3005/R7-dedup-guard.txt
#
# 用法：bash scripts/verify-3005.sh r1|r2|r3|r4|r6|r7
# 产物首行 provenance，末行 `# RESULT=PASS|FAIL`；dirty 判 FAIL。
# Rev 2：R1/R2 产物只落本行 token（D12），跨行 token 视为缺陷。
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r6|r7) ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r6|r7>" >&2; exit 2 ;;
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
  r6) ARTIFACT="R6-doc-guard.txt" ;;
  r7) ARTIFACT="R7-dedup-guard.txt" ;;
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
      if [ "$MODE" = "r1" ]; then
        FILTER='H5 下单 40310'; TOKEN_RE='^(H5_|R1_)'
      else
        FILTER='weapp 下单 40310'; TOKEN_RE='^(WEAPP_|R2_)'
      fi
      ( cd "$MOBILE" && ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/identity-gate-3005.test.jsx -t "$FILTER" ) > "$LOG" 2>&1
      VRC=$?
      # Rev 2 D12：产物只收集本行 token（该用例文件的 afterAll 会同时打出两端 token）。
      grep -E "$TOKEN_RE" "$LOG" || true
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
    r6)
      FEATURES="docs/spec/features.md"
      UI="docs/spec/ui/ui.md"
      FEAT_OLD=$(grep -c "支付完成后进入核身页" "$FEATURES" 2>/dev/null || true)
      FEAT_NEW=$(grep -c "回首页并提示「可稍后完成实名认证」" "$FEATURES" 2>/dev/null || true)
      UI_LOOP=$(grep -c "强制闭环" "$UI" 2>/dev/null || true)
      UI_DANGLING=$(grep -c "注册后强制核身闭环" "$UI" 2>/dev/null || true)
      UI_OLD_ORDER=$(grep -c "订单已为您暂存，完成实名认证后可继续提交" "$UI" 2>/dev/null || true)
      UI_REF=$(grep -c "§2.6.2a-1" "$UI" 2>/dev/null || true)
      # 小节块：从 `##### 2.6.2a-1` 起到下一个 `####`/`#####` 之前（Rev 2 R6 口径）。
      BLOCK="$(awk '/^##### 2\.6\.2a-1/{f=1;next} f&&/^#{4,5} /{exit} f' "$UI")"
      GATE_CACHE=$(printf '%s' "$BLOCK" | grep -c "先暂存" || true)
      GATE_REASONS=$(printf '%s' "$BLOCK" | grep -c "data\.reasons" || true)
      GATE_CLOSABLE=$(printf '%s' "$BLOCK" | grep -c "可关闭对话框" || true)
      GATE_HONEST=$(printf '%s' "$BLOCK" | grep -c "不得声称「已为您暂存」" || true)
      GATE_PAYMENT=$(printf '%s' "$BLOCK" | grep -c "会员费支付成功后" || true)
      echo "FEATURES_OLD_PAY_FACE=$FEAT_OLD"
      echo "FEATURES_NEW_LANDING=$([ "$FEAT_NEW" -ge 1 ] && echo 1 || echo 0)"
      echo "UI_FORCED_LOOP=$UI_LOOP"
      echo "UI_DANGLING_REF=$UI_DANGLING"
      echo "UI_OLD_40310_ORDER=$UI_OLD_ORDER"
      echo "UI_GATE_REF=$([ "$UI_REF" -ge 1 ] && echo 1 || echo 0)"
      echo "UI_GATE_CACHE_FIRST=$([ "$GATE_CACHE" -ge 1 ] && echo 1 || echo 0)"
      echo "UI_GATE_REASONS=$([ "$GATE_REASONS" -ge 1 ] && echo 1 || echo 0)"
      echo "UI_GATE_CLOSABLE=$([ "$GATE_CLOSABLE" -ge 1 ] && echo 1 || echo 0)"
      echo "UI_GATE_HONEST=$([ "$GATE_HONEST" -ge 1 ] && echo 1 || echo 0)"
      echo "UI_PAYMENT_LANDING=$([ "$GATE_PAYMENT" -ge 1 ] && echo 1 || echo 0)"
      [ "$FEAT_OLD" = "0" ] || RC=1
      [ "$FEAT_NEW" -ge 1 ] || RC=1
      [ "$UI_LOOP" = "0" ] || RC=1
      [ "$UI_DANGLING" = "0" ] || RC=1
      [ "$UI_OLD_ORDER" = "0" ] || RC=1
      [ "$UI_REF" -ge 1 ] || RC=1
      [ "$GATE_CACHE" -ge 1 ] || RC=1
      [ "$GATE_REASONS" -ge 1 ] || RC=1
      [ "$GATE_CLOSABLE" -ge 1 ] || RC=1
      [ "$GATE_HONEST" -ge 1 ] || RC=1
      [ "$GATE_PAYMENT" -ge 1 ] || RC=1
      if [ "$FEAT_OLD" = "0" ] && [ "$FEAT_NEW" -ge 1 ] && [ "$UI_LOOP" = "0" ] && \
         [ "$UI_DANGLING" = "0" ] && [ "$UI_OLD_ORDER" = "0" ] && [ "$UI_REF" -ge 1 ] && \
         [ "$GATE_CACHE" -ge 1 ] && [ "$GATE_REASONS" -ge 1 ] && [ "$GATE_CLOSABLE" -ge 1 ] && \
         [ "$GATE_HONEST" -ge 1 ] && [ "$GATE_PAYMENT" -ge 1 ]; then
        echo "R6_OK=1"
      else
        echo "R6_OK=0"
      fi
      ;;
    r7)
      CHECKOUT_H5="frontend-mobile/src/pages/Checkout.jsx"
      CHECKOUT_WEAPP="frontend-mobile/src/pages-weapp/Checkout.jsx"
      GATE_MODULE="frontend-mobile/src/utils/identityGate.js"
      CACHE_MODULE="frontend-mobile/src/utils/pendingOrderCache.js"
      DEFS=$(grep -c "async function cachePendingOrder" "$CHECKOUT_H5" "$CHECKOUT_WEAPP" 2>/dev/null | awk -F: '{s+=$2} END{print s+0}')
      REFS=$(grep -l "utils/pendingOrderCache" "$CHECKOUT_H5" "$CHECKOUT_WEAPP" 2>/dev/null | wc -l | tr -d ' ')
      IMPURE=$(grep -cE "apiFetch|services/api|platform" "$GATE_MODULE" 2>/dev/null || true)
      echo "PENDING_CACHE_DEFS=$DEFS"
      echo "PENDING_CACHE_SHARED_REFS=$REFS"
      echo "PENDING_CACHE_OWNER=$([ -f "$CACHE_MODULE" ] && echo 1 || echo 0)"
      echo "IDENTITY_GATE_PURE=$([ "$IMPURE" = "0" ] && echo 1 || echo 0)"
      [ "$DEFS" = "0" ] || RC=1
      [ "$REFS" = "2" ] || RC=1
      [ -f "$CACHE_MODULE" ] || RC=1
      [ "$IMPURE" = "0" ] || RC=1
      if [ "$DEFS" = "0" ] && [ "$REFS" = "2" ] && [ -f "$CACHE_MODULE" ] && [ "$IMPURE" = "0" ]; then
        echo "R7_OK=1"
      else
        echo "R7_OK=0"
      fi
      ;;
  esac
} > "$BODY" 2>&1

# Rev 2 D12：产物只允许含本行 token；出现另一行 token 视为缺陷（负例可判定）。
if [ "$MODE" = "r1" ] && grep -qE '^(WEAPP_|R2_)' "$BODY"; then
  echo "TOKEN_LEAK=weapp-in-r1"
  RC=1
fi
if [ "$MODE" = "r2" ] && grep -qE '^(H5_|R1_)' "$BODY"; then
  echo "TOKEN_LEAK=h5-in-r2"
  RC=1
fi

if [ "$RC" = "0" ] && [ "$DIRTY" = "false" ]; then
  echo "# RESULT=PASS" >> "$BODY"
else
  echo "# RESULT=FAIL" >> "$BODY"
  RC=1
fi

cp "$BODY" "$OUT_DIR/$ARTIFACT"
cat "$BODY"
exit "$RC"
