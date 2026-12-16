#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3072.sh — evidence runner for #3072
#   信用评测通过后不再显示「请在…前完成评测与支付，超时订单将自动取消」
#
# 用法：bash scripts/verify-3072.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3072/R1-hint-helper.txt
#       可见性判定纯函数表驱动（10 条 fixture + 旧条件红样例，零渲染）：
#       HINT_FIXTURES / HINT_SHOW_OK / HINT_HIDE_OK / HINT_OLD_CONDITION_RED / HINT_NODE_EXIT
#   r2  docs/evidence/3072/R2-render-pending.txt
#       jsdom 真实 `render(` 评测页 + `credit_state=pending`（正向不回归）：
#       HINT_PENDING_BANNER / HINT_PENDING_CANCEL_TEXT / HINT_PAGE_RAW_HTML_TAGS /
#       HINT_RENDER_PENDING_EXIT
#   r3  docs/evidence/3072/R3-render-settled.txt
#       同一测试文件的四个 settled fixture（approved / rejected / expired / no-assessment）：
#       HINT_APPROVED_BANNER / HINT_APPROVED_CANCEL_TEXT / HINT_APPROVED_PAY_CTA /
#       HINT_REJECTED_BANNER / HINT_EXPIRED_BANNER / HINT_NOASSESS_BANNER /
#       HINT_RENDER_SETTLED_EXIT
#   r4  docs/evidence/3072/R4-docs.txt
#       规格/用例口径静态断言：
#       DOC_UI_HINT_CONDITION / DOC_UI_HINT_NEGATIVE / DOC_CASES_HINT_STATE
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账）。
#   * token 的唯一源是计划 `## Evidence Contract`；本脚本只计算取值。
#   * 重命令（node --test / vitest）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...` / `build:weapp`（P20）：全量由 Gate-Board #2450 承担。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="f82576ca82462e4eff7ff715b0d5a7841bd9a4d1"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3072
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

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# log_token NAME LOG [DEFAULT] — 采集 `NAME=<int>`（node --test 可能给行加 `# ` 前缀）。
log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# node22_env — Taro v4 / 页面测试需要 Node 22；缺 node 显式判红（不得 skip 过绿）。
node22_env() {
  export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
  # shellcheck disable=SC1091
  [ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1
  command -v nvm >/dev/null 2>&1 && nvm use 22 >/dev/null 2>&1 || true
  node -v 2>/dev/null || echo unknown
}

# run_vitest <test-file> <name-pattern> <log> — 缺基础设施时显式判红。
run_vitest() {
  local test_file="$1" pattern="$2" log="$3"
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found — run npm ci in frontend-mobile" >&2
    return 2
  fi
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$test_file" -t "$pattern"
  ) > "$log" 2>&1
}

case "$MODE" in
  r1)
    if ! command -v node >/dev/null 2>&1; then
      echo "MISSING_INFRA: node not found — Node 22 is required for r1" >&2
      emit HINT_FIXTURES 0
      emit HINT_SHOW_OK 0
      emit HINT_HIDE_OK 0
      emit HINT_OLD_CONDITION_RED 0
      emit HINT_NODE_EXIT 2
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    (
      cd "$REPO" || exit 2
      node22_env
      heavy node --test frontend-mobile/src/utils/creditFlow.test.mjs
    ) > "$WORK/node.log" 2>&1
    NODE_EXIT=$?
    strip_ansi "$WORK/node.log" > "$WORK/node.clean.log"
    grep -E "^(# )?(HINT_|not ok|# (pass|fail))" "$WORK/node.clean.log" | tail -20

    emit HINT_FIXTURES "$(log_token HINT_FIXTURES "$WORK/node.clean.log" 0)"
    emit HINT_SHOW_OK "$(log_token HINT_SHOW_OK "$WORK/node.clean.log" 0)"
    emit HINT_HIDE_OK "$(log_token HINT_HIDE_OK "$WORK/node.clean.log" 0)"
    emit HINT_OLD_CONDITION_RED "$(log_token HINT_OLD_CONDITION_RED "$WORK/node.clean.log" 0)"
    emit HINT_NODE_EXIT "$NODE_EXIT"
    if [ "$NODE_EXIT" -ne 0 ]; then
      echo "--- node --test output (tail) ---" >&2
      tail -40 "$WORK/node.clean.log" >&2
    fi
    ;;

  r2)
    TEST_FILE="scripts/page-smoke/credit-assessment-deadline-3072.test.jsx"
    run_vitest "$TEST_FILE" 'pending/' "$WORK/vitest.log"
    VITEST_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(HINT_|not ok|FAIL)" "$WORK/vitest.clean.log" | tail -10

    # 提示条不得用原生 HTML 交互/媒体标签（AGENTS.md weapp 产物探针的源码侧兜底）。
    RAW_HTML="$(grep -cE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      frontend-mobile/src/pages/CreditAssessment.jsx 2>/dev/null || true)"
    case "${RAW_HTML:-}" in ''|*[!0-9]*) RAW_HTML=0 ;; esac
    echo "# frontend-mobile/src/pages/CreditAssessment.jsx raw-html lines=$RAW_HTML"

    emit HINT_PENDING_BANNER "$(log_token HINT_PENDING_BANNER "$WORK/vitest.clean.log" 0)"
    emit HINT_PENDING_CANCEL_TEXT "$(log_token HINT_PENDING_CANCEL_TEXT "$WORK/vitest.clean.log" 0)"
    emit HINT_PAGE_RAW_HTML_TAGS "$RAW_HTML"
    emit HINT_RENDER_PENDING_EXIT "$VITEST_EXIT"
    if [ "$VITEST_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      tail -40 "$WORK/vitest.clean.log" >&2
    fi
    ;;

  r3)
    TEST_FILE="scripts/page-smoke/credit-assessment-deadline-3072.test.jsx"
    run_vitest "$TEST_FILE" 'settled/' "$WORK/vitest.log"
    VITEST_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(HINT_|not ok|FAIL)" "$WORK/vitest.clean.log" | tail -12

    emit HINT_APPROVED_BANNER "$(log_token HINT_APPROVED_BANNER "$WORK/vitest.clean.log" 1)"
    emit HINT_APPROVED_CANCEL_TEXT "$(log_token HINT_APPROVED_CANCEL_TEXT "$WORK/vitest.clean.log" 1)"
    emit HINT_APPROVED_PAY_CTA "$(log_token HINT_APPROVED_PAY_CTA "$WORK/vitest.clean.log" 0)"
    emit HINT_REJECTED_BANNER "$(log_token HINT_REJECTED_BANNER "$WORK/vitest.clean.log" 1)"
    emit HINT_EXPIRED_BANNER "$(log_token HINT_EXPIRED_BANNER "$WORK/vitest.clean.log" 1)"
    emit HINT_NOASSESS_BANNER "$(log_token HINT_NOASSESS_BANNER "$WORK/vitest.clean.log" 1)"
    emit HINT_RENDER_SETTLED_EXIT "$VITEST_EXIT"
    if [ "$VITEST_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      tail -40 "$WORK/vitest.clean.log" >&2
    fi
    ;;

  r4)
    UI_DOC="docs/spec/ui/ui.md"
    CASES_DOC="docs/cases/lease.md"

    # 条件句：标题 + pending + order_status=reserved 三者同时出现才算写入。
    COND_HITS=0
    for needle in '支付截止提示的可见性（#3072）' 'pending' 'order_status=reserved'; do
      if grep -qF "$needle" "$UI_DOC"; then COND_HITS=$((COND_HITS + 1)); fi
    done
    DOC_UI_HINT_CONDITION=0
    [ "$COND_HITS" -eq 3 ] && DOC_UI_HINT_CONDITION=1
    echo "# $UI_DOC hint-condition markers: $COND_HITS/3"

    # 负向口径：三个终态与「不得」必须出现在同一段说明里（按行判定，避免跨段误命中）。
    NEG_LINE="$(grep -F '不得' "$UI_DOC" | grep -F '#3072' | grep -F 'approved' \
      | grep -F 'rejected' | grep -F 'expired' | head -1)"
    DOC_UI_HINT_NEGATIVE=0
    [ -n "$NEG_LINE" ] && DOC_UI_HINT_NEGATIVE=1
    if [ -n "$NEG_LINE" ]; then
      echo "# $UI_DOC negative-line hits: 1"
    else
      echo "# $UI_DOC negative-line hits: 0"
    fi

    # 用例文档：无条件版本已翻转为「不再显示该倒计时」+ #3072。
    CASES_HITS=0
    for needle in '不再显示该倒计时' '#3072'; do
      if grep -qF "$needle" "$CASES_DOC"; then CASES_HITS=$((CASES_HITS + 1)); fi
    done
    DOC_CASES_HINT_STATE=0
    [ "$CASES_HITS" -eq 2 ] && DOC_CASES_HINT_STATE=1
    echo "# $CASES_DOC hint-state markers: $CASES_HITS/2"

    emit DOC_UI_HINT_CONDITION "$DOC_UI_HINT_CONDITION"
    emit DOC_UI_HINT_NEGATIVE "$DOC_UI_HINT_NEGATIVE"
    emit DOC_CASES_HINT_STATE "$DOC_CASES_HINT_STATE"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
