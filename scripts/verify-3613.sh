#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3613.sh — evidence runner for #3613
#   商户级技师维修工单可见性 / 报价门控 / 纯技师默认维修服务 Tab
#
# 用法：
#   bash scripts/verify-3613.sh r1   # Go 定向测试：v3 列表/报价列表/提交报价/复合角色/新服务回归
#   bash scripts/verify-3613.sh r2   # vitest RQ3613：维修工单详情报价/记录表单 render+fireEvent
#   bash scripts/verify-3613.sh r3   # vitest MYREPAIRS3613：纯技师默认维修服务 Tab/render+fireEvent
#   bash scripts/verify-3613.sh r4   # 回归：go build + ESLint + 定向 vitest + H5/weapp 构建 + wxml 探针
#   bash scripts/verify-3613.sh r5   # 核心文档静态断言（ui.md / api.md）
#   bash scripts/verify-3613.sh all  # 依次跑 r1..r5 两遍（第一遍落产物，第二遍对账）
#
# 约定（#3046）：
#   * source scripts/verify-lib.sh；首行 provenance（dirty 只统计产品代码，
#     排除 docs/evidence/3613 与 tmp），末行 RESULT: PASS|FAIL 由合同对账决定。
#   * 重命令逐条经 heavy-run.sh --scope host；不跑全量测试套件（P20）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|all) ;;
  -h|--help)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
    exit 0
    ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3613
OUT_DIR="docs/evidence/$ISSUE"

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计产品代码改动。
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

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; node -v 2>/dev/null; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    node -v 2>/dev/null
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3613}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3613}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
BODY="$WORK/body.txt"
: > "$BODY"
MODE_FAIL=0

info() { printf '# %s\n' "$*" >> "$BODY"; }

tok() { # tok <log> <TOKEN>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

emit_check() { # emit_check <TOKEN> <actual> <expected>
  local token="$1" actual="$2" expected="$3"
  verify_lib_emit "$token=$actual" >> "$BODY"
  printf '%s=%s\n' "$token" "$actual"
  if [ "$actual" != "$expected" ]; then
    echo "CHECK:$token=MISMATCH actual=$actual expected=$expected" >&2
    MODE_FAIL=1
  fi
}

want_from_log() { # want_from_log <TOKEN> <expected> <log>
  local token="$1" expected="$2" log="$3" actual
  actual="$(tok "$log" "$token")"
  emit_check "$token" "$actual" "$expected"
}

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL" prov
  mkdir -p "$(dirname "$artifact")"
  if ! prov="$(verify_lib_provenance "$ISSUE")"; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
    return 2
  fi
  {
    printf '%s\n' "$prov"
    cat "$BODY"
  } > "$artifact"
  if [ "$MODE_FAIL" = "0" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    result_line="$(printf '%s\n' "$verification" | tail -n 1)"
    case "$result_line" in
      "RESULT: PASS"|"RESULT: FAIL") ;;
      *) result_line="RESULT: FAIL" ;;
    esac
  fi
  printf '%s\n' "$result_line" >> "$artifact"
  printf '%s\n' "$verification" | grep -vE '^RESULT:' | tail -n 15 || true
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") return 0 ;;
    *) return 1 ;;
  esac
}

run_go_test() { # <label> <selector> <log>
  local label="$1" selector="$2" log="$3" rc=0
  ( cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$selector" -count=1 -v -timeout 15m
  ) > "$log" 2>&1 || rc=$?
  info "$label go_test_rc=$rc"
  return "$rc"
}

run_r1() {
  : > "$BODY"
  MODE_FAIL=0
  go_env
  local log="$WORK/r1.log" rc=0
  run_go_test R1 '^TestMerchantTechLegacyRepairVisibility3613$' "$log" || rc=$?
  strip_ansi "$log" > "$WORK/r1.clean.log"
  if [ "$rc" != "0" ]; then
    tail -60 "$WORK/r1.clean.log" >&2
  fi
  want_from_log TECH_LIST_HAS_MERCHANT_SITE1 1 "$WORK/r1.clean.log"
  want_from_log TECH_LIST_HAS_MERCHANT_SITE2 1 "$WORK/r1.clean.log"
  want_from_log TECH_LIST_EXCLUDES_FOREIGN_SITE 1 "$WORK/r1.clean.log"
  want_from_log TECH_LIST_EXCLUDES_FOREIGN_TENANT 1 "$WORK/r1.clean.log"
  want_from_log TECH_LIST_MINE_ONLY_OWN 1 "$WORK/r1.clean.log"
  want_from_log SITE_STAFF_LIST_UNCHANGED 1 "$WORK/r1.clean.log"
  want_from_log NO_SITE_STAFF_SEES_MERCHANT_ALL 1 "$WORK/r1.clean.log"
  want_from_log TECH_QUOTE_SUBMIT_STATUS 200 "$WORK/r1.clean.log"
  want_from_log TECH_QUOTE_ATTRIBUTED_REQUEST_SITE 1 "$WORK/r1.clean.log"
  want_from_log TECH_QUOTES_LIST_HAS_OWN 1 "$WORK/r1.clean.log"
  want_from_log TECH_QUOTES_LIST_EXCLUDES_FOREIGN_SITE 1 "$WORK/r1.clean.log"
  want_from_log SITE_TECH_QUOTES_ISOLATED 1 "$WORK/r1.clean.log"
  want_from_log MULTI_ROLE_TECH_QUOTE_STATUS 200 "$WORK/r1.clean.log"
  want_from_log MULTI_ROLE_TECH_REQUOTE_STATUS 200 "$WORK/r1.clean.log"
  want_from_log MULTI_ROLE_REQUOTE_ATTRIBUTED_REQUEST_SITE 1 "$WORK/r1.clean.log"
  want_from_log SITE_TECH_REQUOTE_REGRESSION_STATUS 200 "$WORK/r1.clean.log"
  want_from_log MERCHANT_TECH_REQUOTE_STATUS 200 "$WORK/r1.clean.log"
  want_from_log NON_SITE_TECH_REQUOTE_STATUS 403 "$WORK/r1.clean.log"
  want_from_log SITE_MEMBER_REQUOTE_STATUS 403 "$WORK/r1.clean.log"
  want_from_log FOREIGN_TECH_REQUOTE_DENIED 1 "$WORK/r1.clean.log"
  want_from_log SERVICE_MINE_LIST_HAS_PENDING 1 "$WORK/r1.clean.log"
  want_from_log SERVICE_QUOTE_STATUS 200 "$WORK/r1.clean.log"
  emit_check R1_GO_TEST_EXIT "$rc" 0
  finish_artifact "$OUT_DIR/R1-backend-legacy-list-quotes.txt"
}

run_vitest() { # <log> <args...>
  local log="$1"
  shift
  local rc=0
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$@" --reporter=verbose
  ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$log.clean"
  return "$rc"
}

run_r2() {
  : > "$BODY"
  MODE_FAIL=0
  local log="$WORK/r2.log" rc=0
  run_vitest "$log" scripts/page-smoke/repair-merchant-tech-3613.test.jsx -t RQ3613 || rc=$?
  if [ "$rc" != "0" ]; then
    tail -60 "$log.clean" >&2
  fi
  local clean="$log.clean"
  want_from_log RQ_MERCHANT_TECH_ADD_QUOTE 1 "$clean"
  want_from_log RQ_MERCHANT_TECH_FORM_OPENS 1 "$clean"
  want_from_log RQ_MERCHANT_TECH_QUOTE_LIST 1 "$clean"
  want_from_log RQ_MERCHANT_TECH_RECORD_FORM 1 "$clean"
  want_from_log RQ_SITE_MEMBER_NO_QUOTE 1 "$clean"
  want_from_log RQ_NON_MERCHANT_FN_NO_QUOTE 1 "$clean"
  want_from_log RQ_CUSTOMER_NO_QUOTE 1 "$clean"
  emit_check R2_VITEST_EXIT "$rc" 0
  finish_artifact "$OUT_DIR/R2-repair-request-quote-ui.txt"
}

run_r3() {
  : > "$BODY"
  MODE_FAIL=0
  local log="$WORK/r3.log" rc=0
  run_vitest "$log" scripts/page-smoke/repair-merchant-tech-3613.test.jsx -t MYREPAIRS3613 || rc=$?
  if [ "$rc" != "0" ]; then
    tail -60 "$log.clean" >&2
  fi
  local clean="$log.clean"
  want_from_log MYREPAIRS_TECH_DEFAULT_SERVICE 1 "$clean"
  want_from_log MYREPAIRS_TECH_PENDING_CARD 1 "$clean"
  want_from_log MYREPAIRS_TECH_QUOTE_FORM_OPENS 1 "$clean"
  want_from_log MYREPAIRS_STAFF_DEFAULT_LEGACY 1 "$clean"
  want_from_log MYREPAIRS_EXPLICIT_TAB_RESPECTED 1 "$clean"
  emit_check R3_VITEST_EXIT "$rc" 0
  finish_artifact "$OUT_DIR/R3-my-repairs-tech-workbench.txt"
}

run_r4() {
  : > "$BODY"
  MODE_FAIL=0
  go_env

  local build_rc=0
  ( cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$WORK/r4-build.log" 2>&1 || build_rc=$?
  if [ "$build_rc" != "0" ]; then tail -40 "$WORK/r4-build.log" >&2; fi
  local build_exit=0
  [ "$build_rc" = "0" ] || build_exit=1
  info "backend_build_rc=$build_rc"
  emit_check BACKEND_BUILD_EXIT "$build_exit" 0

  local lint_rc=0 no_undef=999
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/eslint \
      src/utils/role.js src/pages/RepairRequestDetail.jsx src/pages/MyRepairs.jsx -f json
  ) > "$WORK/r4-eslint.json" 2> "$WORK/r4-eslint.err" || lint_rc=$?
  local lint_exit=0
  [ "$lint_rc" = "0" ] || lint_exit=1
  if [ -s "$WORK/r4-eslint.json" ]; then
    no_undef="$(node -e 'const fs=require("fs"); const raw=fs.readFileSync(process.argv[1],"utf8"); try { const r=JSON.parse(raw); let n=0; for (const f of r) for (const m of (f.messages||[])) if (m.ruleId==="no-undef") n++; process.stdout.write(String(n)); } catch(e) { process.stdout.write("999"); }' "$WORK/r4-eslint.json")"
  else
    cat "$WORK/r4-eslint.err" >&2
  fi
  [ -n "$no_undef" ] || no_undef=999
  info "eslint_rc=$lint_rc no_undef=$no_undef"
  emit_check MOBILE_ESLINT_EXIT "$lint_exit" 0
  emit_check MOBILE_ESLINT_UNDEF "$no_undef" 0

  local vitest_rc=0
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/repair-merchant-tech-3613.test.jsx \
      scripts/page-smoke/h5-scroll-family-3376.test.jsx \
      scripts/page-smoke/scroll-pagination-3372.test.jsx \
      scripts/page-smoke/scroll-prefix-3372.test.jsx \
      --reporter=dot
  ) > "$WORK/r4-vitest.log" 2>&1 || vitest_rc=$?
  local vitest_exit=0
  [ "$vitest_rc" = "0" ] || vitest_exit=1
  if [ "$vitest_rc" != "0" ]; then tail -60 "$WORK/r4-vitest.log" >&2; fi
  info "vitest_rc=$vitest_rc"
  emit_check MOBILE_VITEST_EXIT "$vitest_exit" 0

  local h5_rc=0
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run build:h5
  ) > "$WORK/r4-h5.log" 2>&1 || h5_rc=$?
  local h5_exit=0
  [ "$h5_rc" = "0" ] || h5_exit=1
  if [ "$h5_rc" != "0" ]; then tail -40 "$WORK/r4-h5.log" >&2; fi
  info "h5_build_rc=$h5_rc"
  emit_check MOBILE_H5_BUILD_EXIT "$h5_exit" 0

  local weapp_rc=0
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run build:weapp
  ) > "$WORK/r4-weapp.log" 2>&1 || weapp_rc=$?
  local weapp_exit=0
  [ "$weapp_rc" = "0" ] || weapp_exit=1
  if [ "$weapp_rc" != "0" ]; then tail -40 "$WORK/r4-weapp.log" >&2; fi
  info "weapp_build_rc=$weapp_rc"
  emit_check MOBILE_WEAPP_BUILD_EXIT "$weapp_exit" 0

  local raw_count=999
  if [ -d "$REPO/frontend-mobile/dist-weapp" ]; then
    raw_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null \
      | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
    [ -n "$raw_count" ] || raw_count=999
  fi
  info "weapp_raw_html_count=$raw_count"
  emit_check WEAPP_RAW_HTML_COUNT "$raw_count" 0

  finish_artifact "$OUT_DIR/R4-regression-build.txt"
}

run_r5() {
  : > "$BODY"
  MODE_FAIL=0
  local ui_ok=0 api_ok=0
  if grep -qF '覆盖该站点的商户级技师' "$REPO/docs/spec/ui/ui.md" 2>/dev/null \
     && grep -qF '默认展示「维修服务」Tab' "$REPO/docs/spec/ui/ui.md" 2>/dev/null; then
    ui_ok=1
  fi
  if grep -qF 'sites.tenant_id = tid' "$REPO/docs/spec/api/api.md" 2>/dev/null \
     && grep -qF '商户级技师' "$REPO/docs/spec/api/api.md" 2>/dev/null; then
    api_ok=1
  fi
  info "ui_doc_ok=$ui_ok api_doc_ok=$api_ok"
  emit_check DOC_UI_3613 "$ui_ok" 1
  emit_check DOC_API_3613 "$api_ok" 1
  finish_artifact "$OUT_DIR/R5-docs.txt"
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
  all)
    final_rc=0
    pass=1
    while [ "$pass" -le 2 ]; do
      echo "=== pass $pass ==="
      for row in r1 r2 r3 r4 r5; do
        if ! "run_$row"; then
          [ "$pass" = "2" ] && final_rc=1
        fi
      done
      pass=$((pass + 1))
    done
    exit "$final_rc"
    ;;
esac
