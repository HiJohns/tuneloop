#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3056.sh — evidence runner for #3056
#   双端排序口径收口：排序价 = 展示价（十进制 half-up）＋ 稳定序 (sn, id) 元组
#
# 用法：bash scripts/verify-3056.sh <r1|r2|r3>
#   r1  docs/evidence/3056/R1-sort-contract.txt
#       排序契约（真实 PG 播种共享夹具 → 生产 handler）+ 两次缺陷注入：
#       FIXTURE_ROWS / FIXTURE_INTEGRITY / ASC_MATCH / DESC_MATCH / CLASS_SPLIT /
#       STABLE_ORDER / PRICE_MATCH / BAD_PRICING_OK / EXCLUDED_OK /
#       DEFAULT_ORDER_SAME / UNKNOWN_SORT_DEFAULT / FIXTURE_CASES_OK /
#       PREFIX_TUPLE_OK / ROUND_HALF_UP_OK / NEG_CONCAT_RED / NEG_ROUND_RED / TEST_EXIT
#       （另含无 token 的前置门禁：`gofmt -l` 必须为空，否则直接判红）
#   r2  docs/evidence/3056/R2-js-rounding.txt
#       前端口径（`node --test frontend-mobile/src/utils/homeSort3056.test.mjs`）：
#       JS_PRICE_MISMATCH / JS_ROUND_HALF_UP / JS_TOFIX_DIFF / JS_ORDER_OK
#   r3  docs/evidence/3056/R3-api-doc.txt
#       API 文档口径（`docs/spec/api/api.md` §5.1.1.1）＋端点注册表：
#       API_DOC_ROUND / API_DOC_TIEBREAK / API_DOC_TOFIX_CALLS / ENDPOINT_REGISTRY_OK
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`（verify_lib_finish 对账）。
#   * token 的唯一源是计划 `## Evidence Contract`；本脚本只计算取值。
#   * r1 只用一次性测试库（127.0.0.1:15433 / tuneloop_test_3056），不碰开发库。
#   * 重命令（go test / node）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑本单定向用例 + 两次 -overlay 注入。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="26c80b34de07e467c9311feffeb64777d3514d6a"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *)
    sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3056
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

pick_node() {
  local cand version
  for cand in "${NODE_BIN:-}" "$HOME/.nvm/versions/node/v22.22.3/bin/node" "$(command -v node 2>/dev/null || true)"; do
    [ -n "$cand" ] && [ -x "$cand" ] || continue
    version="$("$cand" -v 2>/dev/null || true)"
    case "$version" in
      v22.*|v23.*|v24.*) printf '%s\n' "$cand"; return 0 ;;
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

if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

go_token() { # go_token NAME FILE [DEFAULT] — 从 `SORT3047_TOKEN NAME=value` 日志取最后一次
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "SORT3047_TOKEN ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | sed 's/.*=//')"
  printf '%s\n' "${value:-$fallback}"
}

case "$MODE" in
  r1)
    export PATH="/usr/local/go/bin:$PATH"
    export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
    export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
    export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
    export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
    export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3056}"
    export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
    export IAM_SECRET="${IAM_SECRET:-test-secret-3056}"
    export TMPDIR="${TMPDIR:-$REPO/tmp/gobuild}"
    export GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
    mkdir -p "$TMPDIR" "$GOCACHE"

    TEST_PKG="./handlers"
    TEST_NAME='^TestPublicInstrumentsPriceSort3047$'

    # gofmt 必须是干净的：Go 侧改动（含测试文件）不允许留下未格式化的代码。
    # 无合同 token（计划 §Assertions 的 ID set 不变）；不干净直接判红且不产出 RESULT 行。
    GOFMT_BIN="$(command -v gofmt 2>/dev/null || true)"
    [ -n "$GOFMT_BIN" ] || GOFMT_BIN=/usr/local/go/bin/gofmt
    if [ ! -x "$GOFMT_BIN" ]; then
      echo "ERROR: gofmt not found (Go toolchain is required for r1)" >&2
      exit 2
    fi
    gofmt_dirty="$("$GOFMT_BIN" -l backend/handlers/public_instruments_sort_3047_test.go backend/handlers/public.go)"
    if [ -n "$gofmt_dirty" ]; then
      echo "GOFMT_DIRTY: $(printf '%s' "$gofmt_dirty" | tr '\n' ' ')" >&2
      exit 1
    fi
    echo "gofmt: clean"

    ( cd backend && heavy go test "$TEST_PKG" -run "$TEST_NAME" -count=1 -v ) > "$WORK/main.log" 2>&1
    TEST_EXIT=$?
    grep -E "SORT3047_TOKEN|^--- |^ok |^FAIL" "$WORK/main.log" | tail -30

    emit FIXTURE_ROWS "$(go_token FIXTURE_ROWS "$WORK/main.log" 0)"
    emit FIXTURE_INTEGRITY "$(go_token FIXTURE_INTEGRITY "$WORK/main.log" 0)"
    emit ASC_MATCH "$(go_token ASC_MATCH "$WORK/main.log" 0)"
    emit DESC_MATCH "$(go_token DESC_MATCH "$WORK/main.log" 0)"
    emit CLASS_SPLIT "$(go_token CLASS_SPLIT "$WORK/main.log" -1)"
    emit STABLE_ORDER "$(go_token STABLE_ORDER "$WORK/main.log" 0)"
    emit PRICE_MATCH "$(go_token PRICE_MATCH "$WORK/main.log" 0)"
    emit BAD_PRICING_OK "$(go_token BAD_PRICING_OK "$WORK/main.log" 0)"
    emit EXCLUDED_OK "$(go_token EXCLUDED_OK "$WORK/main.log" 0)"
    emit DEFAULT_ORDER_SAME "$(go_token DEFAULT_ORDER_SAME "$WORK/main.log" 0)"
    emit UNKNOWN_SORT_DEFAULT "$(go_token UNKNOWN_SORT_DEFAULT "$WORK/main.log" 0)"
    emit FIXTURE_CASES_OK "$(go_token FIXTURE_CASES_OK "$WORK/main.log" 0)"
    emit PREFIX_TUPLE_OK "$(go_token PREFIX_TUPLE_OK "$WORK/main.log" 0)"
    emit ROUND_HALF_UP_OK "$(go_token ROUND_HALF_UP_OK "$WORK/main.log" 0)"
    emit TEST_EXIT "$TEST_EXIT"

    # ── 负例注入 1：稳定键改回「sn|id」拼接 → 元组序断言必须转红 ──────────────
    cp backend/handlers/public.go "$WORK/public_concat.go"
    python3 - "$WORK/public_concat.go" <<'PY'
import sys
path = sys.argv[1]
src = open(path, encoding='utf-8').read()
old = "COALESCE(sn, '') ASC, id ASC"
new = "COALESCE(sn, '') || '|' || id ASC"
assert old in src, 'stable key snippet not found'
open(path, 'w', encoding='utf-8').write(src.replace(old, new, 1))
PY
    printf '{"Replace": {"%s": "%s"}}\n' "$REPO/backend/handlers/public.go" "$WORK/public_concat.go" > "$WORK/overlay_concat.json"
    ( cd backend && heavy go test "$TEST_PKG" -run "$TEST_NAME" -count=1 -v -overlay="$WORK/overlay_concat.json" ) > "$WORK/neg_concat.log" 2>&1
    CONCAT_EXIT=$?
    concat_red=0
    if [ "$CONCAT_EXIT" -ne 0 ] && \
       { [ "$(go_token PREFIX_TUPLE_OK "$WORK/neg_concat.log" 1)" = "0" ] || [ "$(go_token ASC_MATCH "$WORK/neg_concat.log" 1)" = "0" ]; }; then
      concat_red=1
    fi
    # 只打印失败摘要：负例日志里的 token 行会与主运行的期望值冲突（同一 token 两个取值），
    # 因此绝不回显被注入版本的 `SORT3047_TOKEN` 行。
    grep -E "^--- FAIL|^FAIL" "$WORK/neg_concat.log" | tail -3
    echo "NEG_CONCAT_EXIT=$CONCAT_EXIT"
    emit NEG_CONCAT_RED "$concat_red"

    # ── 负例注入 2：把 ROUND(x, 2) 从展示价表达式里摘掉 → half-up 断言必须转红 ──
    cp backend/handlers/public.go "$WORK/public_noround.go"
    python3 - "$WORK/public_noround.go" <<'PY'
import sys
path = sys.argv[1]
src = open(path, encoding='utf-8').read()
old = "`) END, 2)`"
new = "`) END)`"
assert src.count(old) == 1, 'ROUND wrapper snippet not found exactly once'
open(path, 'w', encoding='utf-8').write(src.replace(old, new, 1))
PY
    printf '{"Replace": {"%s": "%s"}}\n' "$REPO/backend/handlers/public.go" "$WORK/public_noround.go" > "$WORK/overlay_noround.json"
    ( cd backend && heavy go test "$TEST_PKG" -run "$TEST_NAME" -count=1 -v -overlay="$WORK/overlay_noround.json" ) > "$WORK/neg_round.log" 2>&1
    ROUND_EXIT=$?
    round_red=0
    if [ "$ROUND_EXIT" -ne 0 ] && \
       { [ "$(go_token ROUND_HALF_UP_OK "$WORK/neg_round.log" 1)" = "0" ] || [ "$(go_token PRICE_MATCH "$WORK/neg_round.log" 1)" = "0" ] || [ "$(go_token ASC_MATCH "$WORK/neg_round.log" 1)" = "0" ]; }; then
      round_red=1
    fi
    grep -E "^--- FAIL|^FAIL" "$WORK/neg_round.log" | tail -3
    echo "NEG_ROUND_EXIT=$ROUND_EXIT"
    emit NEG_ROUND_RED "$round_red"
    ;;

  r2)
    NODE="$(pick_node)" || { echo "ERROR: node >= 22 not found (set NODE_BIN)" >&2; exit 2; }
    TEST_FILE="frontend-mobile/src/utils/homeSort3056.test.mjs"
    TOKEN_FILE="$WORK/tokens.txt"
    : > "$TOKEN_FILE"
    VERIFY_TOKEN_FILE="$TOKEN_FILE" heavy "$NODE" --test "$REPO/$TEST_FILE" > "$WORK/node.log" 2>&1
    NODE_EXIT=$?
    grep -E "^# (JS_|SORT_)|^ok|^not ok|^# (pass|fail)" "$WORK/node.log" | tail -20
    cat "$TOKEN_FILE" > "$WORK/merged.txt"
    cat "$WORK/node.log" >> "$WORK/merged.txt"
    read_token() { # read_token NAME [DEFAULT]
      local name="$1" fallback="${2:-0}" value
      value="$(grep -hoE "^(# )?${name}=[0-9]+$" "$WORK/merged.txt" 2>/dev/null | tail -n 1 | sed 's/^# //' | cut -d= -f2)"
      printf '%s\n' "${value:-$fallback}"
    }
    emit JS_PRICE_MISMATCH "$(read_token JS_PRICE_MISMATCH -1)"
    emit JS_ROUND_HALF_UP "$(read_token JS_ROUND_HALF_UP 0)"
    emit JS_TOFIX_DIFF "$(read_token JS_TOFIX_DIFF 0)"
    # 用例失败时不得判绿（fail-closed）。
    if [ "$NODE_EXIT" -ne 0 ]; then
      echo "NODE_TEST_EXIT=$NODE_EXIT"
      emit JS_ORDER_OK 0
    else
      emit JS_ORDER_OK "$(read_token JS_ORDER_OK 0)"
    fi
    ;;

  r3)
    API_DOC="docs/spec/api/api.md"
    # 只截取 §5.1.1.1 段落（到下一个同级/更高级标题为止）。
    awk '/^#### 5\.1\.1\.1 /{flag=1; next} flag && /^#{1,4} /{exit} flag' "$API_DOC" > "$WORK/section.md"
    wc -l "$WORK/section.md"

    api_round=0
    if grep -q '十进制 half-up' "$WORK/section.md" && grep -q 'roundYuanHalfUpTwo' "$WORK/section.md"; then
      api_round=1
    fi
    api_tiebreak=0
    if grep -q '元组' "$WORK/section.md" && grep -q 'SN-1' "$WORK/section.md" && grep -q '拼接' "$WORK/section.md"; then
      api_tiebreak=1
    fi
    # 「把 toFixed 当权威」的旧措辞检测（`对齐前端 ... toFixed`）；本单文档只在
    # 「不得用」的禁止语境出现 toFixed，故该计数应为 0。
    tofix_calls="$(grep -cE '对齐前端[^|]*toFixed' "$WORK/section.md" 2>/dev/null || true)"
    emit API_DOC_ROUND "$api_round"
    emit API_DOC_TIEBREAK "$api_tiebreak"
    emit API_DOC_TOFIX_CALLS "${tofix_calls:-0}"

    bash scripts/api-endpoint-check.sh --extract > "$WORK/endpoints.txt" 2>&1
    endpoint_ok=0
    if grep -qx 'GET /api/public/instruments' "$WORK/endpoints.txt" \
       && ! grep -qE '^(GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS) /api/public/instruments/sort' "$WORK/endpoints.txt"; then
      endpoint_ok=1
    fi
    echo "ENDPOINT_MATCHES=$(grep -c '^GET /api/public/instruments$' "$WORK/endpoints.txt")"
    emit ENDPOINT_REGISTRY_OK "$endpoint_ok"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
