#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2995.sh — evidence runner for #2995
#   公共乐器列表 fields=summary 卡片投影 + publicGroup 透明 gzip + 首页双端投影参数
#
# 用法：bash scripts/verify-2995.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/2995/R1-summary-projection.txt
#       Go 真实 PG 契约：SUMMARY_KEYS / SUMMARY_SORT_ORDER_MATCH / SUMMARY_PRICE_MATCH /
#       SUMMARY_IMAGES_MAX1 / SUMMARY_FIELDS_ABSENT / SUMMARY_PAGINATION_SAME /
#       SUMMARY_UNKNOWN_FIELDS_FULL / SUMMARY_BAD_IMAGES_OK / SUMMARY_TEST_EXIT
#   r2  docs/evidence/2995/R2-gzip-public.txt
#       Go 中间件单测 + 真实 PG 50 条 summary 路由：GZIP_ENCODING / GZIP_VARY /
#       GZIP_ROUNDTRIP_MATCH / GZIP_NO_HEADER_PLAIN / GZIP_Q0_PLAIN / GZIP_RATIO_OK /
#       GZIP_TEST_EXIT
#   r3  docs/evidence/2995/R3-home-fields-summary.txt
#       vitest H5+weapp 渲染：FIELDS_SUMMARY_FIRST / FIELDS_SUMMARY_LOADMORE /
#       WEAPP_FIELDS_SUMMARY / R1_PRICE_REQUESTS / R1_SORT_PARAM / R1_PAGE_SIZE /
#       R2_ROLLBACK / WEAPP_PARITY / RENDER_TOKENS / VITEST_EXIT
#   r4  docs/evidence/2995/R4-doc-contract.txt
#       文档静态断言 + 端点注册表：API_DOC_FIELDS / API_DOC_SUMMARY / API_DOC_GZIP /
#       FRONTPAGE_DOC_SUMMARY / UI_DOC_SUMMARY / ENDPOINT_REGISTRY_OK / DOC_STALE
#   r5  docs/evidence/2995/R5-quality.txt
#       backend go build ./... + 前端定向 ESLint：GO_BUILD_EXIT / ESLINT_NO_UNDEF /
#       ESLINT_EXIT
#
# 约定（#3046）：首行 provenance，末行 RESULT: PASS|FAIL（verify_lib_finish）；
# token 的唯一源 = docs/evidence/2995/plan.md 的 Evidence Contract。
# Go 测试仅用一次性测试库（127.0.0.1:15433 / tuneloop_test_2995），不碰开发库。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="2f422cc2ce381065781d1820edf4cbab314beb5e"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=2995
OUT_DIR="docs/evidence/$ISSUE"
FM_DIR="frontend-mobile"
mkdir -p "$OUT_DIR" "$REPO/tmp"

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"
heavy() { # heavy <cmd...> — 单条重命令持 host 锁（不包住整批）
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --dir "$LOCK_DIR" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2995}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-2995}"
export TMPDIR="${TMPDIR:-$REPO/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE"

pick_node() {
  local cand version
  local candidates=()
  [ -n "${NODE_BIN:-}" ] && candidates+=("$NODE_BIN")
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin/node; do
    [ -x "$cand" ] && candidates+=("$cand")
  done
  candidates+=("$(command -v node 2>/dev/null || true)")
  for cand in "${candidates[@]}"; do
    [ -n "$cand" ] && [ -x "$cand" ] || continue
    version="$("$cand" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$cand"; return 0 ;;
    esac
  done
  return 1
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
LOG="$WORK/artifact.log"
: > "$LOG"

RC=0
note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; echo "ASSERT_FAIL: $*" >&2; RC=1; }
emit() {
  if verify_lib_emit "$1=$2" >> "$LOG"; then
    :
  else
    echo "EMIT_FAILED:$1=$2" >&2
    RC=1
  fi
}

expect_token() { # KEY EXPECTED
  local key=$1 want=$2 got
  got="$(grep -E "^${key}=" "$LOG" | tail -1 | cut -d= -f2-)"
  if [ "$got" != "$want" ]; then
    fail "${key}=${got:-<missing>} (want $want)"
  fi
}

tok() { # tok FILE NAME [DEFAULT]
  local file=$1 name=$2 def="${3:-0}" value
  value="$(grep -hoE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$def}"
}

finish() { # artifact-name
  local art="$OUT_DIR/$1" provline lib_rc=0
  provline="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }
  { printf '%s\n' "$provline"; printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"; cat "$LOG"; } > "$art"
  if [ "$RC" = "0" ]; then
    verify_lib_finish "$ISSUE" | tee -a "$art"
    lib_rc=${PIPESTATUS[0]}
  else
    printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$RC" >> "$art"
    verify_lib_result fail | tee -a "$art"
    lib_rc=1
  fi
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ] || [ "$lib_rc" != "0" ]; then
    echo "RESULT: FAIL ($MODE rc=$RC lib=$lib_rc)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

case "$MODE" in
  r1)
    RAW="$WORK/r1.log"
    ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v \
        -run '^TestPublicInstrumentsSummary2995$' ) > "$RAW" 2>&1
    TEST_RC=$?
    note "SUMMARY_TEST_EXIT=$TEST_RC"
    if [ "$TEST_RC" != "0" ]; then
      fail "TestPublicInstrumentsSummary2995 未通过"
      tail -n 40 "$RAW" >> "$LOG"
    fi
    emit "SUMMARY_KEYS" "$(tok "$RAW" SUMMARY_KEYS 0)"
    emit "SUMMARY_SORT_ORDER_MATCH" "$(tok "$RAW" SUMMARY_SORT_ORDER_MATCH 0)"
    emit "SUMMARY_PRICE_MATCH" "$(tok "$RAW" SUMMARY_PRICE_MATCH 0)"
    emit "SUMMARY_IMAGES_MAX1" "$(tok "$RAW" SUMMARY_IMAGES_MAX1 0)"
    emit "SUMMARY_FIELDS_ABSENT" "$(tok "$RAW" SUMMARY_FIELDS_ABSENT 0)"
    emit "SUMMARY_PAGINATION_SAME" "$(tok "$RAW" SUMMARY_PAGINATION_SAME 0)"
    emit "SUMMARY_UNKNOWN_FIELDS_FULL" "$(tok "$RAW" SUMMARY_UNKNOWN_FIELDS_FULL 0)"
    emit "SUMMARY_BAD_IMAGES_OK" "$(tok "$RAW" SUMMARY_BAD_IMAGES_OK 0)"
    expect_token SUMMARY_KEYS 10
    expect_token SUMMARY_SORT_ORDER_MATCH 1
    expect_token SUMMARY_PRICE_MATCH 1
    expect_token SUMMARY_IMAGES_MAX1 1
    expect_token SUMMARY_FIELDS_ABSENT 1
    expect_token SUMMARY_PAGINATION_SAME 1
    expect_token SUMMARY_UNKNOWN_FIELDS_FULL 1
    expect_token SUMMARY_BAD_IMAGES_OK 1
    expect_token SUMMARY_TEST_EXIT 0
    finish "R1-summary-projection.txt"
    ;;

  r2)
    UNIT="$WORK/gzip-unit.log"
    ( cd "$REPO/backend" && heavy go test ./middleware -count=1 -v \
        -run '^TestGzip2995$' ) > "$UNIT" 2>&1
    UNIT_RC=$?
    RAW="$WORK/r2.log"
    ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v \
        -run '^TestPublicInstrumentsSummaryGzip2995$' ) > "$RAW" 2>&1
    HANDLER_RC=$?
    TEST_RC=0
    if [ "$UNIT_RC" != "0" ] || [ "$HANDLER_RC" != "0" ]; then TEST_RC=1; fi
    note "GZIP_UNIT_EXIT=$UNIT_RC"
    note "GZIP_HANDLER_EXIT=$HANDLER_RC"
    note "GZIP_TEST_EXIT=$TEST_RC"
    if [ "$TEST_RC" != "0" ]; then
      fail "gzip 用例未通过"
      tail -n 30 "$UNIT" >> "$LOG"
      tail -n 30 "$RAW" >> "$LOG"
    fi
    emit "GZIP_ENCODING" "$(tok "$RAW" GZIP_ENCODING 0)"
    emit "GZIP_VARY" "$(tok "$RAW" GZIP_VARY 0)"
    emit "GZIP_ROUNDTRIP_MATCH" "$(tok "$RAW" GZIP_ROUNDTRIP_MATCH 0)"
    emit "GZIP_NO_HEADER_PLAIN" "$(tok "$RAW" GZIP_NO_HEADER_PLAIN 0)"
    emit "GZIP_Q0_PLAIN" "$(tok "$RAW" GZIP_Q0_PLAIN 0)"
    emit "GZIP_RATIO_OK" "$(tok "$RAW" GZIP_RATIO_OK 0)"
    expect_token GZIP_ENCODING 1
    expect_token GZIP_VARY 1
    expect_token GZIP_ROUNDTRIP_MATCH 1
    expect_token GZIP_NO_HEADER_PLAIN 1
    expect_token GZIP_Q0_PLAIN 1
    expect_token GZIP_RATIO_OK 1
    expect_token GZIP_TEST_EXIT 0
    finish "R2-gzip-public.txt"
    ;;

  r3)
    NODE="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
    export PATH="$(dirname "$NODE"):$PATH"
    TEST_FILE="$FM_DIR/scripts/page-smoke/home-sort.test.jsx"
    TOKEN_FILE="$WORK/tokens.txt"
    : > "$TOKEN_FILE"
    ( cd "$REPO/$FM_DIR" && VERIFY_TOKEN_FILE="$TOKEN_FILE" heavy "$NODE" \
        node_modules/vitest/vitest.mjs run scripts/page-smoke/home-sort.test.jsx ) \
      > "$WORK/vitest.log" 2>&1
    VITEST_EXIT=$?
    cat "$TOKEN_FILE" > "$WORK/merged.txt"
    cat "$WORK/vitest.log" >> "$WORK/merged.txt"
    if [ "$VITEST_EXIT" != "0" ]; then
      fail "vitest home-sort 未通过"
      tail -n 40 "$WORK/vitest.log" >> "$LOG"
    fi

    render_calls="$(grep -cE 'captureRender\(|[^a-zA-Z]render\(' "$TEST_FILE" 2>/dev/null || true)"
    fire_calls="$(grep -c 'fireEvent\.' "$TEST_FILE" 2>/dev/null || true)"
    screen_hits="$(grep -c 'screen\.' "$TEST_FILE" 2>/dev/null || true)"
    if [ "${render_calls:-0}" -gt 0 ] && [ "${fire_calls:-0}" -gt 0 ] && [ "${screen_hits:-0}" -gt 0 ]; then
      RENDER_TOKENS=1
    else
      RENDER_TOKENS=0
    fi
    note "RENDER_CALLS=${render_calls:-0} FIRE_EVENT_CALLS=${fire_calls:-0} SCREEN_CALLS=${screen_hits:-0}"

    emit "FIELDS_SUMMARY_FIRST" "$(tok "$WORK/merged.txt" FIELDS_SUMMARY_FIRST 0)"
    emit "FIELDS_SUMMARY_LOADMORE" "$(tok "$WORK/merged.txt" FIELDS_SUMMARY_LOADMORE 0)"
    emit "WEAPP_FIELDS_SUMMARY" "$(tok "$WORK/merged.txt" WEAPP_FIELDS_SUMMARY 0)"
    emit "R1_PRICE_REQUESTS" "$(tok "$WORK/merged.txt" R1_PRICE_REQUESTS -1)"
    emit "R1_SORT_PARAM" "$(tok "$WORK/merged.txt" R1_SORT_PARAM 0)"
    emit "R1_PAGE_SIZE" "$(tok "$WORK/merged.txt" R1_PAGE_SIZE 0)"
    emit "R2_ROLLBACK" "$(tok "$WORK/merged.txt" R2_ROLLBACK 0)"
    emit "WEAPP_PARITY" "$(tok "$WORK/merged.txt" WEAPP_PARITY 0)"
    emit "RENDER_TOKENS" "$RENDER_TOKENS"
    emit "VITEST_EXIT" "$VITEST_EXIT"
    expect_token FIELDS_SUMMARY_FIRST 1
    expect_token FIELDS_SUMMARY_LOADMORE 1
    expect_token WEAPP_FIELDS_SUMMARY 1
    expect_token R1_PRICE_REQUESTS 1
    expect_token R1_SORT_PARAM 1
    expect_token R1_PAGE_SIZE 50
    expect_token R2_ROLLBACK 1
    expect_token WEAPP_PARITY 1
    expect_token RENDER_TOKENS 1
    expect_token VITEST_EXIT 0
    finish "R3-home-fields-summary.txt"
    ;;

  r4)
    API_DOC="docs/spec/api/api.md"
    FRONTPAGE="docs/topics/frontpage.md"
    UI_DOC="docs/spec/ui/ui.md"

    api_fields=0
    if grep -qF '| fields | string |' "$API_DOC" && grep -qF 'fields=summary' "$API_DOC"; then
      api_fields=1
    fi
    api_summary=1
    for key in id sn category_name level_name cover_image thumbnail images daily_rate_cents pricing stock_status; do
      grep -qF "\`$key\`" "$API_DOC" || api_summary=0
    done
    grep -qF '10 个响应键' "$API_DOC" || api_summary=0

    api_gzip=0
    if grep -qF 'Content-Encoding: gzip' "$API_DOC" \
       && grep -qF 'Vary: Accept-Encoding' "$API_DOC" \
       && grep -qF 'Accept-Encoding: gzip' "$API_DOC"; then
      api_gzip=1
    fi

    frontpage_summary=0
    if grep -qF 'fields=summary' "$FRONTPAGE" \
       && grep -qF '10 个卡片键' "$FRONTPAGE" \
       && grep -qF '透明压缩' "$FRONTPAGE"; then
      frontpage_summary=1
    fi

    ui_summary=0
    if grep -qF 'fields=summary' "$UI_DOC" && grep -qF '卡片投影' "$UI_DOC"; then
      ui_summary=1
    fi

    stale_hits="$(grep -nE '不改变传输体积|无投影|不压缩|无 gzip' "$API_DOC" "$FRONTPAGE" "$UI_DOC" 2>/dev/null | wc -l | tr -d ' ')"
    doc_stale=0
    if [ "${stale_hits:-0}" != "0" ]; then doc_stale=1; fi

    EP_FILE="$WORK/endpoints.txt"
    printf 'GET /api/public/instruments\n' > "$EP_FILE"
    EP_OUT="$(bash "$REPO/scripts/api-endpoint-check.sh" --check "$EP_FILE" --quiet 2>&1)"
    EP_RC=$?
    ep_unknown="$(printf '%s\n' "$EP_OUT" | sed -n 's/.*UNKNOWN=\([0-9]*\).*/\1/p' | tail -1)"
    ep_total="$(printf '%s\n' "$EP_OUT" | sed -n 's/.*TOTAL=\([0-9]*\).*/\1/p' | tail -1)"
    endpoint_ok=0
    if [ "$EP_RC" = "0" ] && [ "${ep_unknown:-1}" = "0" ] && [ "${ep_total:-0}" -gt 0 ]; then
      endpoint_ok=1
    fi
    note "ENDPOINT_CHECK=$EP_OUT"

    emit "API_DOC_FIELDS" "$api_fields"
    emit "API_DOC_SUMMARY" "$api_summary"
    emit "API_DOC_GZIP" "$api_gzip"
    emit "FRONTPAGE_DOC_SUMMARY" "$frontpage_summary"
    emit "UI_DOC_SUMMARY" "$ui_summary"
    emit "ENDPOINT_REGISTRY_OK" "$endpoint_ok"
    emit "DOC_STALE" "$doc_stale"
    expect_token API_DOC_FIELDS 1
    expect_token API_DOC_SUMMARY 1
    expect_token API_DOC_GZIP 1
    expect_token FRONTPAGE_DOC_SUMMARY 1
    expect_token UI_DOC_SUMMARY 1
    expect_token ENDPOINT_REGISTRY_OK 1
    expect_token DOC_STALE 0
    finish "R4-doc-contract.txt"
    ;;

  r5)
    ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
    GO_BUILD_EXIT=$?
    note "GO_BUILD_EXIT=$GO_BUILD_EXIT"
    if [ "$GO_BUILD_EXIT" != "0" ]; then
      fail "go build ./... 失败"
      tail -n 30 "$WORK/build.log" >> "$LOG"
    fi

    NODE="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
    export PATH="$(dirname "$NODE"):$PATH"
    LINT_FILES=(
      "src/utils/homeSort.js"
      "src/pages/Home.jsx"
      "src/pages-weapp/Home.jsx"
      "scripts/page-smoke/home-sort.test.jsx"
    )
    ( cd "$REPO/$FM_DIR" && heavy "$NODE" node_modules/eslint/bin/eslint.js "${LINT_FILES[@]}" --format json ) \
      > "$WORK/eslint.json" 2> "$WORK/eslint.err"
    ESLINT_EXIT=$?
    if [ -s "$WORK/eslint.json" ]; then
      NO_UNDEF="$(python3 - "$WORK/eslint.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
no_undef = 0
for entry in data:
    for message in entry.get("messages", []):
        if message.get("ruleId") == "no-undef":
            no_undef += 1
print(no_undef)
PY
      )"
    else
      NO_UNDEF=1
      tail -n 20 "$WORK/eslint.err" >> "$LOG"
    fi
    emit "GO_BUILD_EXIT" "$GO_BUILD_EXIT"
    emit "ESLINT_NO_UNDEF" "${NO_UNDEF:-1}"
    emit "ESLINT_EXIT" "$ESLINT_EXIT"
    expect_token GO_BUILD_EXIT 0
    expect_token ESLINT_NO_UNDEF 0
    expect_token ESLINT_EXIT 0
    finish "R5-quality.txt"
    ;;
esac
