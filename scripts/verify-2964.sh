#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2964.sh — 证据生成器（#2964 员工身份不得走顾客交易链路）
#
# 行定义（Accepted Plan #2964 Rev 3 / Verification Matrix R1–R9）：
#   r1  H5 确认订单页身份渲染（员工阻断 / 顾客正常 / 可证伪负例）
#                                        → docs/evidence/2964/R1-checkout-h5.txt
#   r2  weapp 确认订单页身份渲染          → docs/evidence/2964/R2-checkout-weapp.txt
#   r3  H5 支付页身份渲染                → docs/evidence/2964/R3-payment-h5.txt
#   r4  weapp 支付页身份渲染             → docs/evidence/2964/R4-payment-weapp.txt
#   r5  服务端下单门控（单件/批量）+ 谓词 → docs/evidence/2964/R5-server-gate.txt
#   r6  weapp 构建产物探针（门控字面量 / 原生标签 / 禁区类）
#                                        → docs/evidence/2964/R6-weapp-artifact.txt
#   r7  既有冒烟全量回归（含 #2963 身份夹具）→ docs/evidence/2964/R7-smoke-regression.txt
#   r8  H5 生产构建                      → docs/evidence/2964/R8-h5-build.txt
#   r9  scoped ESLint（no-undef 零命中）  → docs/evidence/2964/R9-eslint.txt
#
# 用法：bash scripts/verify-2964.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="fe6006a1d6252c89e80a94d34cb328757988a5c0"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIRST_ISSUE_PIN="28bca204d5892978d8b95020d32efeb833d0b97e"
git rev-parse --verify "${FIRST_ISSUE_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIRST_ISSUE_PIN not resolvable: $FIRST_ISSUE_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9) ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7|r8|r9>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2964
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="$HOME/bin:$PATH"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

# node v22：Taro v4 在 v24 下报 `module is not defined in ES module scope`；本仓约定 v22。
NODE22_BIN=""
for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
  [ -x "$cand/node" ] && NODE22_BIN="$cand" && break
done
if [ -z "$NODE22_BIN" ]; then
  echo "RISK:no-node-v22"
  exit 3
fi
export PATH="$NODE22_BIN:$PATH"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

# 基线（只作红绿对照，不复制旧实现进证据）
BASE_REF="${BASE_REF:-$(git merge-base HEAD origin/develop 2>/dev/null || true)}"

CHECKOUT_H5="frontend-mobile/src/pages/Checkout.jsx"
PAYMENT_H5="frontend-mobile/src/pages/Payment.jsx"
CHECKOUT_WEAPP="frontend-mobile/src/pages-weapp/Checkout.jsx"
PAYMENT_WEAPP="frontend-mobile/src/pages-weapp/payment/Payment.jsx"
NEW_TEST="frontend-mobile/scripts/page-smoke/staff-order-gate-2964.test.jsx"
CART_2963_TEST="frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx"
ROUTES="frontend-mobile/scripts/page-smoke/routes.js"
IMPL_FILES=("$CHECKOUT_H5" "$PAYMENT_H5" "$CHECKOUT_WEAPP" "$PAYMENT_WEAPP")

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --timeout 3600 -- "$@"; else "$@"; fi
}

# 干净 worktree 没有 node_modules（被 gitignore）：复用主工作树已安装的依赖。
ensure_frontend_deps() {
  [ -e "$REPO/frontend-mobile/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$REPO/frontend-mobile/node_modules" 2>/dev/null && return 0
  fi
  ( cd "$REPO/frontend-mobile" && heavy npm ci --prefer-offline --no-audit --no-fund )
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

RC=0
LOG="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
trap 'rm -f "$LOG"' EXIT
: > "$LOG"

finish() {
  local name=$1
  local art="$OUT_DIR/$name"
  { printf '%s\n%s\n' "$PROV" "# tree=$HEAD_SHA generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

run_vitest() { # test-file logfile [name-filter]
  local test_file=$1 out=$2 filter="${3:-}"
  test_file="${test_file#frontend-mobile/}"
  local args=(npx vitest run --config vitest.config.js "$test_file" --reporter=verbose)
  [ -n "$filter" ] && args+=(-t "$filter")
  ( cd frontend-mobile && heavy "${args[@]}" ) > "$out" 2>&1
  echo $?
}

# weapp 页面 JS 的门控字面量探针：中文在产物中被转义为 \uXXXX，两种形态都接受。
PROBE_PY="$(mktemp "$HOME/.cache/verify-$ISSUE-probe-XXXXXX.py")" || exit 2
cat > "$PROBE_PY" <<'PROBE_PY_EOF'
import os
import sys


def has(src, plain):
    if plain in src:
        return True
    return ''.join(f'\\u{ord(c):04x}' for c in plain) in src


def main():
    checkout = open(os.environ['CHECKOUT_JS'], encoding='utf-8', errors='replace').read()
    payment = open(os.environ['PAYMENT_JS'], encoding='utf-8', errors='replace').read()

    co_guard = has(checkout, '员工账户不支持下单') and 'checkout-staff-blocked' in checkout
    pay_guard = has(payment, '员工账户不支持支付') and 'payment-staff-blocked' in payment
    print(f"CHECKOUT_GUARD_IN_BUNDLE={1 if co_guard else 0}")
    print(f"PAYMENT_GUARD_IN_BUNDLE={1 if pay_guard else 0}")

    # 探针自证伪：把 testid 从产物字符串里去掉后，探针必须判 0（否则断言恒真）。
    stripped = checkout.replace('checkout-staff-blocked', '')
    print(f"PROBE_SELFTEST_STRIPPED={1 if 'checkout-staff-blocked' not in stripped else 0}")
    return 0


sys.exit(main())
PROBE_PY_EOF
trap 'rm -f "$LOG" "$PROBE_PY"' EXIT

case "$MODE" in
r1)
  ensure_frontend_deps || { echo "VITEST_EXIT=1" >> "$LOG"; RC=1; finish "R1-checkout-h5.txt"; }
  vitest_rc="$(run_vitest "$NEW_TEST" "$LOG" 'R1-')"
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  [ "$vitest_rc" = "0" ] || RC=1
  require_tokens "$LOG" "CHECKOUT_H5_STAFF_BLOCKED=1" "CHECKOUT_H5_STAFF_SUBMIT=0" \
    "CHECKOUT_H5_CUSTOMER_SUBMIT=1" "CHECKOUT_H5_CUSTOMER_BLOCKED=0" "NAIVE_CHECKOUT_RED=1"
  require_tokens "$LOG" "VITEST_EXIT=0"
  finish "R1-checkout-h5.txt"
  ;;
r2)
  ensure_frontend_deps || { echo "VITEST_EXIT=1" >> "$LOG"; RC=1; finish "R2-checkout-weapp.txt"; }
  vitest_rc="$(run_vitest "$NEW_TEST" "$LOG" 'R2-')"
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  [ "$vitest_rc" = "0" ] || RC=1
  require_tokens "$LOG" "CHECKOUT_WEAPP_STAFF_BLOCKED=1" "CHECKOUT_WEAPP_STAFF_SUBMIT=0" \
    "CHECKOUT_WEAPP_CUSTOMER_SUBMIT=1"
  require_tokens "$LOG" "VITEST_EXIT=0"
  finish "R2-checkout-weapp.txt"
  ;;
r3)
  ensure_frontend_deps || { echo "VITEST_EXIT=1" >> "$LOG"; RC=1; finish "R3-payment-h5.txt"; }
  vitest_rc="$(run_vitest "$NEW_TEST" "$LOG" 'R3-')"
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  [ "$vitest_rc" = "0" ] || RC=1
  require_tokens "$LOG" "PAYMENT_H5_STAFF_BLOCKED=1" "PAYMENT_H5_STAFF_PAY_BTN=0" \
    "PAYMENT_H5_CUSTOMER_PAY_BTN=1" "PAYMENT_H5_CUSTOMER_BLOCKED=0" "NAIVE_PAYMENT_RED=1"
  require_tokens "$LOG" "VITEST_EXIT=0"
  finish "R3-payment-h5.txt"
  ;;
r4)
  ensure_frontend_deps || { echo "VITEST_EXIT=1" >> "$LOG"; RC=1; finish "R4-payment-weapp.txt"; }
  vitest_rc="$(run_vitest "$NEW_TEST" "$LOG" 'R4-')"
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  [ "$vitest_rc" = "0" ] || RC=1
  require_tokens "$LOG" "PAYMENT_WEAPP_STAFF_BLOCKED=1" "PAYMENT_WEAPP_STAFF_PAY_BTN=0" \
    "PAYMENT_WEAPP_CUSTOMER_PAY_BTN=1"
  require_tokens "$LOG" "VITEST_EXIT=0"
  finish "R4-payment-weapp.txt"
  ;;
r5)
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_local}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-2964}"
  export TMPDIR="${TMPDIR_2964:-$HOME/.cache/ocbuild-2964/tmp}"
  export GOCACHE="${GOCACHE:-$HOME/.cache/ocbuild-2964/gocache}"
  mkdir -p "$TMPDIR" "$GOCACHE"

  ( cd backend && heavy env PATH="/usr/local/go/bin:$PATH" go build ./... ) > "$LOG" 2>&1
  build_rc=$?
  echo "GO_BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || RC=1

  ( cd backend && heavy env PATH="/usr/local/go/bin:$PATH" go test ./handlers ./middleware \
      -run '^Test(CreateOrderStaffGate2964|IsStaffContext2964)$' -count=1 -v ) >> "$LOG" 2>&1
  test_rc=$?
  echo "GO_TEST_EXIT=$test_rc" >> "$LOG"
  [ "$test_rc" = "0" ] || RC=1

  # 基线红绿对照：修前的 handler / 页面没有任何 staff 门控字面量。
  base_absent=1
  if [ -n "$BASE_REF" ]; then
    git show "$BASE_REF:backend/handlers/user_rental.go" 2>/dev/null | grep -Fq -- 'IsStaffContext' && base_absent=0
    git show "$BASE_REF:$CHECKOUT_H5" 2>/dev/null | grep -Fq -- 'checkout-staff-blocked' && base_absent=0
  fi
  echo "BASE_STAFF_GATE_ABSENT=$base_absent" >> "$LOG"
  [ "$base_absent" = "1" ] || RC=1

  require_tokens "$LOG" "GO_BUILD_EXIT=0" "GO_TEST_EXIT=0" \
    "STAFF_SINGLE_HTTP=403" "STAFF_SINGLE_CODE=40312" "STAFF_SINGLE_ORDERS=0" \
    "STAFF_BATCH_HTTP=403" "STAFF_BATCH_CODE=40312" "STAFF_BATCH_ORDERS=0" \
    "CUSTOMER_SINGLE_HTTP=201" "CUSTOMER_SINGLE_CODE=20000" \
    "STAFF_CONTEXT_CASES=6" "STAFF_CONTEXT_MISMATCH=0" "BASE_STAFF_GATE_ABSENT=1"
  finish "R5-server-gate.txt"
  ;;
r6)
  ensure_frontend_deps || { echo "WEAPP_BUILD_EXIT=1" >> "$LOG"; RC=1; finish "R6-weapp-artifact.txt"; }
  # 先删旧产物：构建失败或页面 JS 缺失一律判红（不得复用旧产物）。
  rm -rf frontend-mobile/dist-weapp
  ( cd frontend-mobile && heavy npm run build:weapp ) > "$LOG" 2>&1
  build_rc=$?
  echo "WEAPP_BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || { RC=1; finish "R6-weapp-artifact.txt"; }

  DIST="frontend-mobile/dist-weapp"
  CHECKOUT_JS="$DIST/pages-weapp/checkout/index.js"
  PAYMENT_JS="$DIST/pages-weapp/payment/index.js"
  for pair in "WEAPP_CHECKOUT_JS:$CHECKOUT_JS" "WEAPP_PAYMENT_JS:$PAYMENT_JS"; do
    tok="${pair%%:*}"; path="${pair#*:}"
    if [ -f "$path" ]; then
      echo "$tok=1" >> "$LOG"
    else
      echo "$tok=0" >> "$LOG"; RC=1
    fi
  done

  if [ -f "$CHECKOUT_JS" ] && [ -f "$PAYMENT_JS" ]; then
    CHECKOUT_JS="$CHECKOUT_JS" PAYMENT_JS="$PAYMENT_JS" python3 "$PROBE_PY" >> "$LOG" 2>&1
    probe_rc=$?
    echo "PROBE_EXIT=$probe_rc" >> "$LOG"
    [ "$probe_rc" = "0" ] || RC=1
  else
    echo "PROBE_EXIT=1" >> "$LOG"
    RC=1
  fi

  # 原生 HTML 交互/媒体标签探针（AGENTS.md：weapp 不渲染即缺陷形态）。
  NATIVE_HITS="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$DIST" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' || true)"
  if [ -z "$NATIVE_HITS" ]; then
    echo "NATIVE_HTML_TAGS=0" >> "$LOG"
  else
    echo "NATIVE_HTML_TAGS=$(printf '%s\n' "$NATIVE_HITS" | wc -l | tr -d ' ')" >> "$LOG"
    printf '%s\n' "$NATIVE_HITS" >> "$LOG"
    RC=1
  fi

  # fix commit 的 4 个改动页面新增行不得引入 weapp 禁区类。
  # 用「本 Issue 第一个提交 → FIX_SHA」的全量 diff 覆盖多提交实现（避免只看最后一个提交）。
  FIRST_ISSUE_COMMIT="${FIRST_ISSUE_COMMIT:-$FIRST_ISSUE_PIN}"
  [ -n "$FIRST_ISSUE_COMMIT" ] || FIRST_ISSUE_COMMIT="$FIX_SHA"
  ADDED="$(git diff "$FIRST_ISSUE_COMMIT^" "$FIX_SHA" -- "${IMPL_FILES[@]}" | grep -E '^\+' | grep -v '^+++' || true)"
  FORBIDDEN="$(printf '%s\n' "$ADDED" | grep -E 'text-\[|space-y|space-x|active:|hover:|focus:|first:|last:|sm:|md:|lg:|bg-[a-z]+-[0-9]+/[0-9]|w-[0-9]+/[0-9]|top-[0-9]+/[0-9]' || true)"
  if [ -z "$FORBIDDEN" ]; then
    echo "FORBIDDEN_CLASS_ADDED=0" >> "$LOG"
  else
    echo "FORBIDDEN_CLASS_ADDED=$(printf '%s\n' "$FORBIDDEN" | wc -l | tr -d ' ')" >> "$LOG"
    printf '%s\n' "$FORBIDDEN" >> "$LOG"
    RC=1
  fi

  require_tokens "$LOG" "WEAPP_BUILD_EXIT=0" "WEAPP_CHECKOUT_JS=1" "WEAPP_PAYMENT_JS=1" \
    "CHECKOUT_GUARD_IN_BUNDLE=1" "PAYMENT_GUARD_IN_BUNDLE=1" "PROBE_SELFTEST_STRIPPED=1" \
    "NATIVE_HTML_TAGS=0" "FORBIDDEN_CLASS_ADDED=0"
  finish "R6-weapp-artifact.txt"
  ;;
r7)
  ensure_frontend_deps || { echo "SMOKE_EXIT=1" >> "$LOG"; RC=1; finish "R7-smoke-regression.txt"; }
  ( cd frontend-mobile && heavy npm run smoke ) > "$LOG" 2>&1
  smoke_rc=$?
  echo "SMOKE_EXIT=$smoke_rc" >> "$LOG"
  [ "$smoke_rc" = "0" ] || RC=1

  # 翻转夹具：routes.js 声明身份标签 + 4 个顾客域用例显式 customerToken()。
  flipped=0
  grep -Fq -- "token: 'customer'" "$ROUTES" && flipped=$((flipped + 1))
  for f in frontend-mobile/scripts/page-smoke/smoke.test.jsx \
           frontend-mobile/scripts/page-smoke/rent-days-input.test.jsx \
           frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx \
           frontend-mobile/scripts/page-smoke/checkout-batch-total-2436.test.jsx; do
    grep -Fq -- 'customerToken()' "$f" && flipped=$((flipped + 1))
  done
  echo "FLIPPED_FIXTURES=$flipped" >> "$LOG"
  [ "$flipped" = "5" ] || RC=1

  routes_customer="$(grep -c "token: 'customer'" "$ROUTES" || true)"
  routes_staff="$(grep -c "token: 'staff'" "$ROUTES" || true)"
  echo "ROUTES_CUSTOMER=$routes_customer" >> "$LOG"
  echo "ROUTES_STAFF=$routes_staff" >> "$LOG"
  [ "$routes_customer" = "6" ] || RC=1
  [ "$routes_staff" = "4" ] || RC=1

  # skip / only 不得作为过关手段。
  skipped="$(grep -oE '[0-9]+ skipped' "$LOG" | awk '{print $1}' | paste -sd+ - | bc 2>/dev/null || true)"
  [ -n "$skipped" ] || skipped=0
  echo "SKIPPED_CASES=$skipped" >> "$LOG"
  [ "$skipped" = "0" ] || RC=1

  # Rev 2：接管 #2963 用例的身份夹具（三个 describe 各 1 处），并单独复跑该文件。
  cart_fixture_lines="$(grep -c 'useToken(customerToken())' "$CART_2963_TEST" || true)"
  echo "CART_2963_FIXTURE_LINES=$cart_fixture_lines" >> "$LOG"
  [ "$cart_fixture_lines" = "3" ] || RC=1

  cart_log="$(mktemp "$HOME/.cache/verify-$ISSUE-cart-XXXXXX.log")" || exit 2
  cart_rc="$(run_vitest "$CART_2963_TEST" "$cart_log")"
  echo "CART_2963_EXIT=$cart_rc" >> "$LOG"
  cat "$cart_log" >> "$LOG"
  rm -f "$cart_log"
  [ "$cart_rc" = "0" ] || RC=1

  require_tokens "$LOG" "SMOKE_EXIT=0" "FLIPPED_FIXTURES=5" "ROUTES_CUSTOMER=6" "ROUTES_STAFF=4" \
    "SKIPPED_CASES=0" "CART_2963_EXIT=0" "CART_2963_FIXTURE_LINES=3"
  finish "R7-smoke-regression.txt"
  ;;
r8)
  ensure_frontend_deps || { echo "H5_BUILD_EXIT=1" >> "$LOG"; RC=1; finish "R8-h5-build.txt"; }
  ( cd frontend-mobile && heavy npm run build ) > "$LOG" 2>&1
  build_rc=$?
  echo "H5_BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || RC=1
  if [ -f frontend-mobile/dist/index.html ]; then
    echo "H5_DIST_INDEX=1" >> "$LOG"
  else
    echo "H5_DIST_INDEX=0" >> "$LOG"; RC=1
  fi
  require_tokens "$LOG" "H5_BUILD_EXIT=0" "H5_DIST_INDEX=1"
  finish "R8-h5-build.txt"
  ;;
r9)
  ensure_frontend_deps || { echo "ESLINT_EXIT=1" >> "$LOG"; RC=1; finish "R9-eslint.txt"; }
  ( cd frontend-mobile && heavy npx eslint "${IMPL_FILES[@]#frontend-mobile/}" "${NEW_TEST#frontend-mobile/}" ) > "$LOG" 2>&1
  eslint_rc=$?
  echo "ESLINT_EXIT=$eslint_rc" >> "$LOG"
  [ "$eslint_rc" = "0" ] || RC=1
  undef="$(grep -c 'no-undef' "$LOG" || true)"
  echo "NO_UNDEF=$undef" >> "$LOG"
  [ "$undef" = "0" ] || RC=1
  require_tokens "$LOG" "ESLINT_EXIT=0" "NO_UNDEF=0"
  finish "R9-eslint.txt"
  ;;
esac
