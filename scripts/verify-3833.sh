#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3833.sh — evidence runner for #3833
#   批量结算多单 → 批量支付汇总页 + 逐单支付入口 + return_path 回跳
#
# Usage: bash scripts/verify-3833.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]
#   r1  docs/evidence/3833/R1-batch-logic.txt
#       node --test 共享纯逻辑（批量路由/汇总/合计/混合评测/缺参负例）
#   r2  docs/evidence/3833/R2-h5-batch-payment.txt
#       vitest jsdom H5 真实 render：Checkout 4 单路由 + 汇总页 4 行/合计/动作/缺参
#   r3  docs/evidence/3833/R3-weapp-batch-payment.txt
#       vitest jsdom weapp 真实 render：Checkout redirectTo + 汇总页 Taro.navigateTo
#   r4  docs/evidence/3833/R4-payment-return.txt
#       vitest jsdom H5/weapp Payment return_path 回跳与默认成功页
#   r5  docs/evidence/3833/R5-backend-order-fields.txt
#       Go handler 回归：GET /api/orders/:id additive 字段（分口径/评测/截止）
#   r6  docs/evidence/3833/R6-build-probe.txt
#       Node 22 ESLint + fresh build:h5/build:weapp + wxml/禁区类/注册探针
#   r7  docs/evidence/3833/R7-docs-sync.txt
#       五份文档 #3833 口径静态审计
#   all 顺序生成 r1..r7 并统一对账回写 RESULT 行
#
# 约定（#3046）：首行 provenance，末行 RESULT；token 唯一源 = plan.md。
# 重命令（node/vitest/Go/eslint/npm）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6|r7) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7); shift ;;
    *)
      echo "usage: bash scripts/verify-3833.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3833.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3833
MOBILE_DIR="$REPO/frontend-mobile"
BACKEND_DIR="$REPO/backend"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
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
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }
mkdir -p "$WORK/tmp"

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() { # tok <tokens-file> <NAME>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-batch-logic.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-h5-batch-payment.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-weapp-batch-payment.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-payment-return.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-backend-order-fields.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-build-probe.txt" ;;
    r7) printf '%s\n' "$OUT_DIR/R7-docs-sync.txt" ;;
  esac
}

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

ensure_frontend_deps() {
  local dir="$1"
  [ -e "$dir/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/$(basename "$dir")/node_modules" ]; then
    ln -s "$main/$(basename "$dir")/node_modules" "$dir/node_modules" 2>/dev/null || true
  fi
  [ -e "$dir/node_modules" ]
}

expected_token_value() { # expected_token_value <TOKEN>
  case "$1" in
    BATCH_ROUTE_IDS|H5_BATCH_ROWS|WEAPP_BATCH_ROWS) printf '4\n' ;;
    BATCH_TOTAL_CENTS) printf '2196000\n' ;;
    BATCH_PAY_ACTION_COUNT|BATCH_ASSESS_ACTION_COUNT|H5_BATCH_PAY_ACTIONS|H5_BATCH_ASSESS_ACTIONS) printf '2\n' ;;
    BACKEND_PAYABLE_CENTS) printf '627000\n' ;;
    BACKEND_LEGACY_PAYABLE_CENTS) printf '600000\n' ;;
    *) printf '1\n' ;;
  esac
}

collect_tokens() { # collect_tokens <log> <tokens...>
  local log="$1"; shift
  local failed=0 token v want
  for token in "$@"; do
    v="$(tok "$log" "$token")"
    want="$(expected_token_value "$token")"
    emit "$token" "$v"
    expect "$token" "$v" "$want" || failed=1
  done
  return "$failed"
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r1-node-test.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy node --test src/utils/creditFlow.test.mjs src/utils/batchPayment.test.mjs
      ) > "$log" 2>&1 || rc=$?
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      info "r1 node_test_rc=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '(BATCH_ROUTE_KIND_BATCH|BATCH_ROUTE_IDS|BATCH_ROUTE_SINGLE_PAY|BATCH_ROUTE_SINGLE_ASSESS|BATCH_TOTAL_CENTS|BATCH_PAY_ACTION_COUNT|BATCH_ASSESS_ACTION_COUNT|BATCH_RETURN_PATH_PRESERVED|BATCH_NEG_FIRST_ONLY_DIFF)=[0-9-]+' > "$tokens_file" || true
      collect_tokens "$tokens_file" \
        BATCH_ROUTE_KIND_BATCH BATCH_ROUTE_IDS BATCH_ROUTE_SINGLE_PAY BATCH_ROUTE_SINGLE_ASSESS \
        BATCH_TOTAL_CENTS BATCH_PAY_ACTION_COUNT BATCH_ASSESS_ACTION_COUNT \
        BATCH_RETURN_PATH_PRESERVED BATCH_NEG_FIRST_ONLY_DIFF || failed=1
      emit R1_NODE_TEST_EXIT "$test_exit"
      expect R1_NODE_TEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        strip_ansi "$log" | tail -n 80 >&2 || true
      fi
      return "$failed"
      ;;
    r2|r3|r4)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local test_file tokens_var exit_token
      case "$row" in
        r2)
          test_file="scripts/page-smoke/batch-payment-h5-3833.test.jsx"
          exit_token="H5_VITEST_EXIT"
          ;;
        r3)
          test_file="scripts/page-smoke/batch-payment-weapp-3833.test.jsx"
          exit_token="WEAPP_VITEST_EXIT"
          ;;
        r4)
          test_file="scripts/page-smoke/batch-payment-return-3833.test.jsx"
          exit_token="R4_VITEST_EXIT"
          ;;
      esac
      local log="$WORK/$row-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js "$test_file"
      ) > "$log" 2>&1 || rc=$?
      local vitest_exit=0
      [ "$rc" -eq 0 ] || vitest_exit=1
      info "$row vitest_rc=$rc"
      local tokens_file="$WORK/$row-tokens.txt"
      strip_ansi "$log" | grep -oE '[A-Z][A-Z0-9_]*=[0-9-]+' > "$tokens_file" || true
      local token_list=()
      case "$row" in
        r2) token_list=(H5_CHECKOUT_BATCH_ROUTE H5_CHECKOUT_NOT_FIRST_ONLY H5_BATCH_ROWS H5_BATCH_TOTAL_OK H5_BATCH_PAY_ACTIONS H5_BATCH_ASSESS_ACTIONS H5_BATCH_PAY_RETURN_PATH H5_BATCH_PAID_ROW H5_BATCH_MISSING_IDS) ;;
        r3) token_list=(WEAPP_CHECKOUT_BATCH_ROUTE WEAPP_CHECKOUT_NOT_FIRST_ONLY WEAPP_BATCH_ROWS WEAPP_BATCH_TOTAL_OK WEAPP_BATCH_PAY_NAV WEAPP_BATCH_ASSESS_NAV WEAPP_BATCH_PAID_ROW) ;;
        r4) token_list=(H5_PAYMENT_RETURN_BATCH H5_PAYMENT_DEFAULT_SUCCESS WEAPP_PAYMENT_RETURN_BATCH WEAPP_PAYMENT_DEFAULT_SUCCESS) ;;
      esac
      collect_tokens "$tokens_file" "${token_list[@]}" || failed=1
      emit "$exit_token" "$vitest_exit"
      expect "$exit_token" "$vitest_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 120 >&2 || true
      fi
      return "$failed"
      ;;
    r5)
      local log="$WORK/r5-go-test.log" rc=0
      (
        cd "$BACKEND_DIR" || exit 2
        heavy go test ./handlers -run 'TestGetOrder_PayableAssessment_3833' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      local go_exit=0
      [ "$rc" -eq 0 ] || go_exit=1
      info "r5 go_test_rc=$rc"
      local tokens_file="$WORK/r5-tokens.txt"
      strip_ansi "$log" | grep -oE '(BACKEND_REQUIRES_ASSESS_TRUE|BACKEND_REQUIRES_ASSESS_FALSE|BACKEND_PAYABLE_CENTS|BACKEND_LEGACY_PAYABLE_CENTS|BACKEND_DEADLINE_EMITTED)=[0-9-]+' > "$tokens_file" || true
      collect_tokens "$tokens_file" \
        BACKEND_REQUIRES_ASSESS_TRUE BACKEND_REQUIRES_ASSESS_FALSE BACKEND_PAYABLE_CENTS \
        BACKEND_LEGACY_PAYABLE_CENTS BACKEND_DEADLINE_EMITTED || failed=1
      emit BACKEND_GO_TEST_EXIT "$go_exit"
      expect BACKEND_GO_TEST_EXIT "$go_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r6)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local eslint_json="$WORK/r6-eslint.json" eslint_log="$WORK/r6-eslint.log" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/utils/creditFlow.mjs src/utils/batchPayment.mjs \
          src/pages/BatchPayment.jsx src/pages/Checkout.jsx \
          src/pages-weapp/Checkout.jsx src/pages/Payment.jsx \
          src/pages-weapp/payment/Payment.jsx src/platform/navigation.js \
          src/App-H5.jsx src/app.config.ts \
          src/pages/batch-payment/index.tsx src/pages/batch-payment/index.config.ts \
          src/pages-weapp/batch-payment/index.tsx src/pages-weapp/batch-payment/index.config.ts
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local no_undef=0
      no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("0"); process.exit(0); }
        console.log(n);
      ' "$eslint_json" 2>/dev/null || echo 0)"
      local lint_exit=0
      [ "$eslint_rc" -eq 0 ] || lint_exit=1
      info "r6 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit LINT_EXIT "$lint_exit"
      emit LINT_NO_UNDEF "$no_undef"
      expect LINT_EXIT "$lint_exit" 0 || failed=1
      expect LINT_NO_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 40 "$eslint_log" >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r6-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r6 build:h5 rc=$h5_rc"
      emit BUILD_H5_EXIT "$h5_exit"
      expect BUILD_H5_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        echo "# build:h5 failure tail:" >&2
        tail -n 60 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r6-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r6 build:weapp rc=$weapp_rc"
      emit BUILD_WEAPP_EXIT "$weapp_exit"
      expect BUILD_WEAPP_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        echo "# build:weapp failure tail:" >&2
        tail -n 60 "$weapp_log" >&2 || true
      fi

      local raw_html_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      emit WXML_NATIVE_TAGS "$raw_html_count"
      expect WXML_NATIVE_TAGS "$raw_html_count" 0 || failed=1

      local forbidden_count=0
      forbidden_count="$(grep -oE 'className="[^"]*(space-[xy]-|w-1/2|top-1/2|active:|hover:|focus:|first:|last:|sm:|md:|lg:|[a-z-]+-[a-z0-9-]+/[0-9]+|\[[^]]+\])[^"]*"' \
        "$MOBILE_DIR/src/pages/BatchPayment.jsx" \
        "$MOBILE_DIR/src/pages/batch-payment/index.tsx" \
        "$MOBILE_DIR/src/pages-weapp/batch-payment/index.tsx" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$forbidden_count" ] || forbidden_count=0
      emit WEAPP_FORBIDDEN_CLASSES "$forbidden_count"
      expect WEAPP_FORBIDDEN_CLASSES "$forbidden_count" 0 || failed=1

      local pages_ok=1
      grep -Fq "pages-weapp/batch-payment/index" "$MOBILE_DIR/src/app.config.ts" || pages_ok=0
      grep -Fq "pages/batch-payment/index" "$MOBILE_DIR/src/app.config.ts" || pages_ok=0
      grep -Fq "/batch-payment" "$MOBILE_DIR/src/App-H5.jsx" || pages_ok=0
      grep -Fq "'/batch-payment'" "$MOBILE_DIR/src/platform/navigation.js" || pages_ok=0
      [ -f "$MOBILE_DIR/src/pages/batch-payment/index.tsx" ] || pages_ok=0
      [ -f "$MOBILE_DIR/src/pages/batch-payment/index.config.ts" ] || pages_ok=0
      [ -f "$MOBILE_DIR/src/pages-weapp/batch-payment/index.tsx" ] || pages_ok=0
      [ -f "$MOBILE_DIR/src/pages-weapp/batch-payment/index.config.ts" ] || pages_ok=0
      emit APP_CONFIG_PAGES_OK "$pages_ok"
      expect APP_CONFIG_PAGES_OK "$pages_ok" 1 || failed=1
      return "$failed"
      ;;
    r7)
      local cart_doc="$REPO/docs/cases/cart.md"
      local cases_doc="$REPO/docs/cases/cases.md"
      local ui_doc="$REPO/docs/spec/ui/ui.md"
      local api_doc="$REPO/docs/spec/api/api.md"
      local features_doc="$REPO/docs/spec/features.md"
      local cart_ok=0 batch_ok=0 ui_ok=0 api_ok=0 features_ok=0
      if grep -Fq '批量结算支付（#3833）' "$cart_doc" \
        && grep -Fq '禁止只取 `orders[0]` 跳首单支付' "$cart_doc" \
        && grep -Fq '`return_path` 回汇总页' "$cart_doc" \
        && grep -Fq 'resolveOrdersPostOrderRoute' "$cart_doc"; then
        cart_ok=1
      fi
      if grep -Fq '多单落点（#3833）' "$cases_doc" \
        && grep -Fq '/batch-payment?order_ids=' "$cases_doc" \
        && grep -Fq 'return_path 回跳（#3833）' "$cases_doc" \
        && grep -Fq '缺少订单信息' "$cases_doc"; then
        batch_ok=1
      fi
      if grep -Fq '批量支付汇总页（#3833）' "$ui_doc" \
        && grep -Fq '/batch-payment?order_ids=id1,id2,...' "$ui_doc" \
        && grep -Fq '去评测' "$ui_doc" \
        && grep -Fq 'return_path' "$ui_doc"; then
        ui_ok=1
      fi
      if grep -Fq '批量支付 additive 字段（#3833 D3）' "$api_doc" \
        && grep -Fq '`payable_amount`' "$api_doc" \
        && grep -Fq '`requires_assessment`' "$api_doc" \
        && grep -Fq '`payment_deadline`' "$api_doc"; then
        api_ok=1
      fi
      if grep -Fq '批量支付汇总（#3833）' "$features_doc" \
        && grep -Fq '不得只跳首单支付页' "$features_doc" \
        && grep -Fq '`return_path`' "$features_doc"; then
        features_ok=1
      fi
      emit DOCS_CASES_CART "$cart_ok"
      emit DOCS_CASES_BATCH "$batch_ok"
      emit DOCS_UI_SPEC "$ui_ok"
      emit DOCS_API_SPEC "$api_ok"
      emit DOCS_FEATURES "$features_ok"
      expect DOCS_CASES_CART "$cart_ok" 1 || failed=1
      expect DOCS_CASES_BATCH "$batch_ok" 1 || failed=1
      expect DOCS_UI_SPEC "$ui_ok" 1 || failed=1
      expect DOCS_API_SPEC "$api_ok" 1 || failed=1
      expect DOCS_FEATURES "$features_ok" 1 || failed=1
      local docs_exit=0
      [ "$failed" -eq 0 ] || docs_exit=1
      emit DOCS_SYNC_EXIT "$docs_exit"
      expect DOCS_SYNC_EXIT "$docs_exit" 0 || failed=1
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: |CHECK:)' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4 r5 r6 r7; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5 r6 r7; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
    else
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
      rc=1
    fi
  done
  return "$rc"
}

overall=0
for row in "${ROWS[@]}"; do
  body="$WORK/body-$row.txt"
  errfile="$WORK/err-$row.txt"
  {
    printf '%s\n' "$PROV"
    run_row "$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^(CHECK:.*MISMATCH)' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  strip_finish_lines "$body" > "$target"
done

if all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
