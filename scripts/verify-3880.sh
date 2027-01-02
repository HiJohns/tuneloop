#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3880.sh — evidence runner for #3880
#   批量支付页一键合并支付（微信支付 APIv3 合单支付）
#
# Usage: bash scripts/verify-3880.sh <r1|r2|r3|r4|r5|r6|all> [row ...]
#   r1  docs/evidence/3880/R1-batch-combine-logic.txt
#       node --test 共享纯逻辑（resolveBatchPayAction/旧路由回归）
#   r2  docs/evidence/3880/R2-h5-combine-pay.txt
#       vitest jsdom H5 真实 render：4 单按钮/金额/prepay/QR/轮询重载/混合评测 + 既有 QR 回归
#   r3  docs/evidence/3880/R3-weapp-combine-pay.txt
#       vitest jsdom weapp 真实 render：按钮/prepay/requestPayment/重载 + 既有 weapp 批量页回归
#   r4  docs/evidence/3880/R4-backend-combine.txt
#       Go handler/database 定向用例（Combine3880）+ 编译
#   r5  docs/evidence/3880/R5-build-probe.txt
#       Node 22 ESLint + fresh build:h5/build:weapp + wxml/禁区类/端点探针
#   r6  docs/evidence/3880/R6-docs-sync.txt
#       六份文档 #3880 口径静态审计
#   all 顺序生成 r1..r6 并统一对账回写 RESULT 行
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
    r1|r2|r3|r4|r5|r6) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6); shift ;;
    *)
      echo "usage: bash scripts/verify-3880.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3880.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3880
MOBILE_DIR="$REPO/frontend-mobile"
BACKEND_DIR="$REPO/backend"
OUT_DIR="docs/evidence/$ISSUE"
# 测试库归属（本地 PG 角色 tuneloop_user 拥有测试库/模板；与仓库既有 verify 脚本同口径）。
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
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
    r1) printf '%s\n' "$OUT_DIR/R1-batch-combine-logic.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-h5-combine-pay.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-weapp-combine-pay.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-backend-combine.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-build-probe.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-docs-sync.txt" ;;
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
    BATCH_COMBINE_IDS|H5_COMBINE_PREPAY_IDS|WEAPP_COMBINE_PREPAY_IDS) printf '4\n' ;;
    BATCH_COMBINE_AMOUNT_CENTS|COMBINE_TOTAL_CENTS) printf '2196000\n' ;;
    COMBINE_SUBORDERS|COMBINE_RECORDS|COMBINE_CALLBACK_ORDERS_PAID|COMBINE_CALLBACK_LOGS) printf '4\n' ;;
    R1_NODE_TEST_EXIT|H5_COMBINE_VITEST_EXIT|WEAPP_COMBINE_VITEST_EXIT|COMBINE_GO_BUILD_EXIT|COMBINE_GO_TEST_EXIT|LINT_EXIT|LINT_NO_UNDEF|BUILD_H5_EXIT|BUILD_WEAPP_EXIT|WXML_NATIVE_TAGS|WEAPP_FORBIDDEN_CLASSES|DOCS_SYNC_EXIT) printf '0\n' ;;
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
      strip_ansi "$log" | grep -oE '(BATCH_COMBINE_KIND_OK|BATCH_COMBINE_IDS|BATCH_COMBINE_AMOUNT_CENTS|BATCH_COMBINE_BLOCKED_ASSESS|BATCH_COMBINE_TOO_MANY|BATCH_COMBINE_SINGLE|BATCH_COMBINE_ERROR_BLOCK|BATCH_COMBINE_ROUTE_UNCHANGED)=[0-9-]+' > "$tokens_file" || true
      collect_tokens "$tokens_file" \
        BATCH_COMBINE_KIND_OK BATCH_COMBINE_IDS BATCH_COMBINE_AMOUNT_CENTS \
        BATCH_COMBINE_BLOCKED_ASSESS BATCH_COMBINE_TOO_MANY BATCH_COMBINE_SINGLE \
        BATCH_COMBINE_ERROR_BLOCK BATCH_COMBINE_ROUTE_UNCHANGED || failed=1
      emit R1_NODE_TEST_EXIT "$test_exit"
      expect R1_NODE_TEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        strip_ansi "$log" | tail -n 80 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r2-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/batch-pay-combine-h5-3880.test.jsx \
          scripts/page-smoke/payment-membership-3400.test.jsx
      ) > "$log" 2>&1 || rc=$?
      local vitest_exit=0
      [ "$rc" -eq 0 ] || vitest_exit=1
      info "r2 vitest_rc=$rc"
      local tokens_file="$WORK/r2-tokens.txt"
      strip_ansi "$log" | grep -oE '[A-Z][A-Z0-9_]*=[0-9-]+' > "$tokens_file" || true
      collect_tokens "$tokens_file" \
        H5_COMBINE_BUTTON H5_COMBINE_AMOUNT_OK H5_COMBINE_PREPAY_IDS \
        H5_COMBINE_PREPAY_BODY_OK H5_COMBINE_HEADER_H5 H5_COMBINE_QR_OVERLAY \
        H5_COMBINE_PAID_RELOAD H5_COMBINE_ALL_PAID H5_COMBINE_NO_DOUBLE_SUBMIT \
        H5_COMBINE_ASSESS_HINT H5_COMBINE_PER_ROW_OK || failed=1
      local qr_reg=0
      if [ "$rc" -eq 0 ] && grep -q 'M3400_PREPAY_QR_OVERLAY=1' "$tokens_file"; then qr_reg=1; fi
      emit H5_PAYMENT_QR_REGRESSION "$qr_reg"
      expect H5_PAYMENT_QR_REGRESSION "$qr_reg" 1 || failed=1
      emit H5_COMBINE_VITEST_EXIT "$vitest_exit"
      expect H5_COMBINE_VITEST_EXIT "$vitest_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 120 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r3-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/batch-pay-combine-weapp-3880.test.jsx \
          scripts/page-smoke/batch-payment-weapp-3833.test.jsx
      ) > "$log" 2>&1 || rc=$?
      local vitest_exit=0
      [ "$rc" -eq 0 ] || vitest_exit=1
      info "r3 vitest_rc=$rc"
      local tokens_file="$WORK/r3-tokens.txt"
      strip_ansi "$log" | grep -oE '[A-Z][A-Z0-9_]*=[0-9-]+' > "$tokens_file" || true
      collect_tokens "$tokens_file" \
        WEAPP_COMBINE_BUTTON WEAPP_COMBINE_AMOUNT_OK WEAPP_COMBINE_PREPAY_IDS \
        WEAPP_COMBINE_HEADER_WEAPP WEAPP_COMBINE_REQUEST_PAYMENT \
        WEAPP_COMBINE_REQUEST_PARAMS_OK WEAPP_COMBINE_PAID_RELOAD \
        WEAPP_COMBINE_ALL_PAID WEAPP_COMBINE_NO_DOUBLE_SUBMIT || failed=1
      emit WEAPP_COMBINE_VITEST_EXIT "$vitest_exit"
      expect WEAPP_COMBINE_VITEST_EXIT "$vitest_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 120 >&2 || true
      fi
      return "$failed"
      ;;
    r4)
      local test_log="$WORK/r4-go-test.log" test_rc=0
      (
        cd "$BACKEND_DIR" || exit 2
        heavy go test ./handlers ./database -run Combine3880 -count=1 -v
      ) > "$test_log" 2>&1 || test_rc=$?
      local test_exit=0
      [ "$test_rc" -eq 0 ] || test_exit=1
      info "r4 go_test_rc=$test_rc"

      local build_log="$WORK/r4-go-build.log" build_rc=0
      (
        cd "$BACKEND_DIR" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r4 go_build_rc=$build_rc"

      local tokens_file="$WORK/r4-tokens.txt"
      strip_ansi "$test_log" | grep -oE 'COMBINE_[A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      collect_tokens "$tokens_file" \
        COMBINE_TOTAL_CENTS COMBINE_SUBORDERS COMBINE_RECORDS \
        COMBINE_PROVIDER_NATIVE COMBINE_PROVIDER_JSAPI COMBINE_WEAPP_NO_OPENID_REJECT \
        COMBINE_VALIDATION_NEG COMBINE_CALLBACK_ORDERS_PAID COMBINE_CALLBACK_LOGS \
        COMBINE_CALLBACK_IDEMPOTENT COMBINE_STALE_REJECT COMBINE_QUERY_COMBINE_API \
        COMBINE_SCHEDULER_QUERY COMBINE_SCHEDULER_CLOSE COMBINE_MIGRATION_ARTIFACT || failed=1
      emit COMBINE_GO_BUILD_EXIT "$build_exit"
      expect COMBINE_GO_BUILD_EXIT "$build_exit" 0 || failed=1
      emit COMBINE_GO_TEST_EXIT "$test_exit"
      expect COMBINE_GO_TEST_EXIT "$test_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        strip_ansi "$test_log" | tail -n 120 >&2 || true
      fi
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        strip_ansi "$build_log" | tail -n 60 >&2 || true
      fi
      return "$failed"
      ;;
    r5)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local eslint_json="$WORK/r5-eslint.json" eslint_log="$WORK/r5-eslint.log" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/utils/batchPayment.mjs src/pages/BatchPayment.jsx \
          src/components/PayQrOverlay.jsx src/pages/Payment.jsx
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
      info "r5 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit LINT_EXIT "$lint_exit"
      expect LINT_EXIT "$lint_exit" 0 || failed=1
      emit LINT_NO_UNDEF "$no_undef"
      expect LINT_NO_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 60 "$eslint_log" >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r5-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r5 build:h5 rc=$h5_rc"
      emit BUILD_H5_EXIT "$h5_exit"
      expect BUILD_H5_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        echo "# build:h5 failure tail:" >&2
        tail -n 80 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r5-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r5 build:weapp rc=$weapp_rc"
      emit BUILD_WEAPP_EXIT "$weapp_exit"
      expect BUILD_WEAPP_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        echo "# build:weapp failure tail:" >&2
        tail -n 80 "$weapp_log" >&2 || true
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
        "$MOBILE_DIR/src/components/PayQrOverlay.jsx" \
        "$MOBILE_DIR/src/utils/batchPayment.mjs" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$forbidden_count" ] || forbidden_count=0
      emit WEAPP_FORBIDDEN_CLASSES "$forbidden_count"
      expect WEAPP_FORBIDDEN_CLASSES "$forbidden_count" 0 || failed=1

      local endpoint_ok=1 endpoint_out=""
      endpoint_out="$(bash "$REPO/scripts/api-endpoint-check.sh" --extract 2>/dev/null || true)"
      case "$endpoint_out" in
        *"POST /api/pay/prepay"*) ;;
        *) endpoint_ok=0 ;;
      esac
      case "$endpoint_out" in
        *"POST /api/pay/query"*) ;;
        *) endpoint_ok=0 ;;
      esac
      if grep -qE 'api\.mch\.weixin\.qq\.com|pay\.weixin\.qq\.com' \
        "$MOBILE_DIR/src/pages/BatchPayment.jsx" \
        "$MOBILE_DIR/src/components/PayQrOverlay.jsx" \
        "$MOBILE_DIR/src/utils/batchPayment.mjs" 2>/dev/null; then
        endpoint_ok=0
      fi
      emit ENDPOINT_REGISTRY_OK "$endpoint_ok"
      expect ENDPOINT_REGISTRY_OK "$endpoint_ok" 1 || failed=1
      return "$failed"
      ;;
    r6)
      local files=(
        "docs/cases/cart.md:DOCS_CASES_CART"
        "docs/cases/cases.md:DOCS_CASES_BATCH"
        "docs/spec/ui/ui.md:DOCS_UI_SPEC"
        "docs/spec/api/api.md:DOCS_API_SPEC"
        "docs/spec/features.md:DOCS_FEATURES"
        "docs/topics/wechat/wechat-pay-integration.md:DOCS_WECHAT_TOPIC"
      )
      local entry doc tokname ok
      for entry in "${files[@]}"; do
        doc="${entry%%:*}"; tokname="${entry##*:}"
        ok=1
        for phrase in '一键合并支付' '合单支付' '2–10 单' 'order_ids' '金额=待支付合计' '逐单入口保留' '合单回调' '查询' '失败显式提示'; do
          grep -Fq "$phrase" "$REPO/$doc" || ok=0
        done
        emit "$tokname" "$ok"
        expect "$tokname" "$ok" 1 || failed=1
      done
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
  for m in r1 r2 r3 r4 r5 r6; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5 r6; do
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
