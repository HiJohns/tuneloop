#!/usr/bin/env bash
# verify-2980.sh — Evidence Contract 执行器（#2980 零押金评测死路）。
#
# 用法：bash scripts/verify-2980.sh <r1|r2|r3|r4|r5|r6>
#
#   r1 → docs/evidence/2980/R1-predicates.txt      （唯一判定真值表：发起闸门 = 支付闸门）
#   r2 → docs/evidence/2980/R2-zero-assessment.txt （零押金生产入口发起评测 + 历史/零价负例）
#   r3 → docs/evidence/2980/R3-gate.txt            （creditGate 载荷回归 + creditFlow 单测）
#   r4 → docs/evidence/2980/R4-page.txt            （评测页 jsdom 真实渲染/点击）
#   r5 → docs/evidence/2980/R5-build.txt           （编译/定向测试/格式/lint/weapp 探针/端点登记）
#   r6 → docs/evidence/2980/R6-docs.txt            （三份核心文档口径）
#
# 每份产物首行：`# build=1.0.<fix 短码> # commit=<fix 完整 sha> # dirty=<true|false>`
# 其余行为可 grep 的 TOKEN=VALUE 断言行 + `# RESULT=PASS`。
#
# 重命令（go build/test、npm/vitest、weapp 构建）一律经 scripts/heavy-run.sh（host 锁，#2651）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="13d53926f28c9d1c9d80f2337522e70ea61b822b"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2980
EDIR="docs/evidence/$ISSUE"
SCRATCH="$ROOT/tmp/evidence-$ISSUE"
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

mkdir -p "$EDIR" "$SCRATCH" "$HOME/.cache/ocbuild-$ISSUE/tmp" "$HOME/.cache/ocbuild-$ISSUE/gocache"
export TMPDIR="${TMPDIR_2980:-$HOME/.cache/ocbuild-$ISSUE/tmp}"
export GOCACHE="${GOCACHE:-$HOME/.cache/ocbuild-$ISSUE/gocache}"
export PATH="/usr/local/go/bin:$HOME/.local/bin:$HOME/opt/pg/bin:${PATH}"

# 一次性测试库口径（不连 dev/prod 库）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_local}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-2980}"

# Node 22（Taro v4 要求；nvm 缺失时回退当前 node 并在产物里标注）。
NODE_NOTE="system"
if [ -s "$HOME/.nvm/nvm.sh" ]; then
  # shellcheck disable=SC1090
  . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1 || true
  if nvm use 22 >/dev/null 2>&1; then NODE_NOTE="nvm-22"; fi
fi
export NODE_NOTE

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-3600}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)" > "$artifact"
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Fxq "$2=$3" "$1"
}

finish() { # <artifact> <row-token>
  printf '%s_OK=1\n' "$2" >> "$1"
  printf '# RESULT=PASS\n' >> "$1"
}

ensure_db() {
  local psql
  psql="$(command -v psql || true)"
  [ -n "$psql" ] || return 0
  export PGPASSWORD="$POSTGRES_PASSWORD"
  if ! "$psql" -X -q -tA -h "$POSTGRES_HOST" -p "$POSTGRES_PORT" -U "$POSTGRES_USER" -d postgres \
      -c "SELECT 1 FROM pg_database WHERE datname='$TUNELOOP_DB'" 2>/dev/null | grep -qx 1; then
    "$psql" -X -q -h "$POSTGRES_HOST" -p "$POSTGRES_PORT" -U "$POSTGRES_USER" -d postgres \
      -c "CREATE DATABASE \"$TUNELOOP_DB\"" >/dev/null 2>&1 || true
  fi
}

# ---------------------------------------------------------------- r1（纯函数真值表）
row_r1() {
  local artifact="$EDIR/R1-predicates.txt" log="$SCRATCH/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./services -run 'TestCreditPredicates2980' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  grep -oE 'R1_[A-Z0-9_]+=-?[0-9]+' "$log" | grep -v '^R1_OK=' | sort -u >> "$artifact"
  local passed
  passed="$(grep -cE '^--- PASS: TestCreditPredicates2980' "$log" || true)"

  token_is "$artifact" R1_FULL_REQUIRE 1 || return 1
  token_is "$artifact" R1_REDUCED_REQUIRE 1 || return 1
  token_is "$artifact" R1_ZERO_PAYSCORE_REQUIRE 1 || return 1
  token_is "$artifact" R1_ZERO_LEGACY_DEPOSIT0_REQUIRE 0 || return 1
  token_is "$artifact" R1_ZERO_LEGACY_DEPOSIT_POS_REQUIRE 1 || return 1
  token_is "$artifact" R1_UNKNOWN_REQUIRE 0 || return 1
  token_is "$artifact" R1_ZERO_PAYSCORE_PENDING_REJECT 1 || return 1
  token_is "$artifact" R1_ZERO_PAYSCORE_APPROVED_PASS 1 || return 1
  token_is "$artifact" R1_ENFORCE_OFF_PASS 1 || return 1
  [ "$rc" = "0" ] || return 1
  [ "${passed:-0}" -ge 1 ] || return 1
  finish "$artifact" R1
}

# ---------------------------------------------------------------- r2（生产入口发起评测）
row_r2() {
  local artifact="$EDIR/R2-zero-assessment.txt" log="$SCRATCH/r2.log"
  header "$artifact"
  ensure_db
  ( cd backend && run_heavy go test ./handlers -run 'TestZeroDeposit' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  grep -oE 'R2_[A-Z0-9_]+=-?[0-9a-zA-Z]+' "$log" | grep -v '^R2_OK=' | sort -u >> "$artifact"
  local passed
  passed="$(grep -cE '^--- PASS: TestZeroDeposit' "$log" || true)"

  token_is "$artifact" R2_ZERO_HTTP 200 || return 1
  token_is "$artifact" R2_ZERO_CODE 20000 || return 1
  token_is "$artifact" R2_ZERO_STATE pending || return 1
  token_is "$artifact" R2_ZERO_RISK 100000 || return 1
  token_is "$artifact" R2_ZERO_SERVICE_NO 1 || return 1
  token_is "$artifact" R2_ZERO_REQUIRES 1 || return 1
  token_is "$artifact" R2_LEGACY_HTTP 400 || return 1
  token_is "$artifact" R2_LEGACY_CODE 40002 || return 1
  token_is "$artifact" R2_PRICE0_HTTP 400 || return 1
  token_is "$artifact" R2_PRICE0_CODE 40002 || return 1
  token_is "$artifact" R2_PAYGATE_REJECT 1 || return 1
  [ "$rc" = "0" ] || return 1
  [ "${passed:-0}" -ge 4 ] || return 1
  finish "$artifact" R2
}

# ---------------------------------------------------------------- r3（前端闸门载荷）
row_r3() {
  local artifact="$EDIR/R3-gate.txt" script="$SCRATCH/r3.mjs" testlog="$SCRATCH/r3-node-test.log"
  header "$artifact"
  local flow="$ROOT/frontend-mobile/src/utils/creditFlow.mjs"
  cat > "$script" <<EOF
import { creditGate } from '$flow'

const emit = (k, v) => process.stdout.write(k + '=' + v + '\n')
const zeroPending = creditGate({ requires_assessment: true, credit_state: 'pending' })
const zeroApproved = creditGate({ requires_assessment: true, credit_state: 'approved' })
const zeroRejected = creditGate({ requires_assessment: true, credit_state: 'rejected' })
const legacy = creditGate({ requires_assessment: false, credit_state: '' })

emit('R3_ZERO_PENDING_CANPAY', zeroPending.canPay ? 1 : 0)
emit('R3_ZERO_PENDING_ENTRY', zeroPending.showEntry ? 1 : 0)
emit('R3_ZERO_APPROVED_CANPAY', zeroApproved.canPay ? 1 : 0)
emit('R3_ZERO_REJECTED_ACTION', zeroRejected.action)
emit('R3_LEGACY_NOTREQ_CANPAY', legacy.canPay ? 1 : 0)
emit('R3_LEGACY_NOTREQ_ENTRY', legacy.showEntry ? 1 : 0)
EOF
  node "$script" >> "$artifact" 2>&1
  local rc=$?
  [ "$rc" = "0" ] || return 1

  ( cd frontend-mobile && node --test src/utils/creditFlow.test.mjs ) > "$testlog" 2>&1
  local test_rc=$?
  local test_fail=0
  [ "$test_rc" = "0" ] || test_fail=1
  printf 'R3_NODE_TEST_FAIL=%d\n' "$test_fail" >> "$artifact"

  token_is "$artifact" R3_ZERO_PENDING_CANPAY 0 || return 1
  token_is "$artifact" R3_ZERO_PENDING_ENTRY 1 || return 1
  token_is "$artifact" R3_ZERO_APPROVED_CANPAY 1 || return 1
  token_is "$artifact" R3_ZERO_REJECTED_ACTION blocked || return 1
  token_is "$artifact" R3_LEGACY_NOTREQ_CANPAY 1 || return 1
  token_is "$artifact" R3_LEGACY_NOTREQ_ENTRY 0 || return 1
  token_is "$artifact" R3_NODE_TEST_FAIL 0 || return 1
  finish "$artifact" R3
}

# ---------------------------------------------------------------- r4（评测页真实渲染）
row_r4() {
  local artifact="$EDIR/R4-page.txt" tokens="$SCRATCH/r4-tokens.txt" log="$SCRATCH/r4.log"
  header "$artifact"
  rm -f "$tokens"
  ( cd frontend-mobile && R4_TOKEN_FILE="$tokens" run_heavy ./node_modules/.bin/vitest run \
      --config vitest.config.js scripts/page-smoke/credit-assessment-zero-deposit-2980.test.jsx ) > "$log" 2>&1
  local rc=$?
  [ -f "$tokens" ] || return 1
  grep -oE 'R4_[A-Z0-9_]+=.*$' "$tokens" | sed 's/[[:space:]]*$//' >> "$artifact"

  token_is "$artifact" R4_AMOUNT '¥1000.00' || return 1
  token_is "$artifact" R4_DASH 0 || return 1
  token_is "$artifact" R4_ZERO_PENDING_RETURNPAY 0 || return 1
  token_is "$artifact" R4_ZERO_PENDING_LAUNCH 1 || return 1
  token_is "$artifact" R4_LEGACY_NOASSESS_TEXT 1 || return 1
  token_is "$artifact" R4_LEGACY_RETURNPAY 1 || return 1
  token_is "$artifact" R4_LEGACY_RETURN_CLICK 1 || return 1
  token_is "$artifact" R4_ERROR_RETURN_ORDER 1 || return 1
  token_is "$artifact" R4_FULL_PENDING_RETURNPAY 0 || return 1
  token_is "$artifact" R4_RENDER_ERRORS 0 || return 1
  [ "$rc" = "0" ] || return 1
  # R4_OK 由测试文件输出；此处补 RESULT（不重复写 OK token）。
  printf '# RESULT=PASS\n' >> "$artifact"
  return 0
}

# ---------------------------------------------------------------- r5（构建与静态门禁）
row_r5() {
  local artifact="$EDIR/R5-build.txt" log="$SCRATCH/r5.log"
  header "$artifact"
  ensure_db
  : > "$log"

  ( cd backend && run_heavy go build ./... ) >> "$log" 2>&1
  local go_build=$?
  printf 'R5_GO_BUILD_EXIT=%d\n' "$go_build" >> "$artifact"

  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) >> "$log" 2>&1
  local compile_smoke=$?
  printf 'R5_COMPILE_SMOKE_EXIT=%d\n' "$compile_smoke" >> "$artifact"

  ( cd backend && run_heavy go test ./services ./handlers \
      -run 'TestCreditPredicates2980|TestPayGate|TestCreditPayloadPackage|TestZeroDeposit' -count=1 ) >> "$log" 2>&1
  local targeted=$?
  printf 'R5_TARGETED_TEST_EXIT=%d\n' "$targeted" >> "$artifact"

  local fmt_diff
  fmt_diff="$(gofmt -l backend/services/payscore_gate.go backend/services/payscore_gate_test.go \
      backend/handlers/payscore_handler.go backend/handlers/payscore_gate_2332_test.go \
      backend/handlers/payscore_zero_assessment_2980_test.go 2>&1 | wc -l)"
  printf 'R5_GOFMT_DIFF=%s\n' "$fmt_diff" >> "$artifact"

  ( cd frontend-mobile && run_heavy ./node_modules/.bin/eslint \
      src/pages/CreditAssessment.jsx scripts/page-smoke/credit-assessment-zero-deposit-2980.test.jsx ) >> "$log" 2>&1
  local eslint_rc=$?
  printf 'R5_ESLINT_EXIT=%d\n' "$eslint_rc" >> "$artifact"

  # 定向组件冒烟（受影响页面/闸门；#2651 子任务口径）。全量 `npm run smoke` 在本基线上已有
  # 无关失败文件 cart-item-nav-2963.test.jsx（origin/develop 同源同测同样 11 failed）。
  ( cd frontend-mobile && run_heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/credit-assessment-zero-deposit-2980.test.jsx \
      scripts/page-smoke/credit-assessment-2333.test.jsx \
      scripts/page-smoke/credit-assessment-polling-2407.test.jsx \
      scripts/page-smoke/credit-flow-tiers.test.jsx \
      scripts/page-smoke/credit-return-path-2411.test.jsx ) >> "$log" 2>&1
  local vitest_rc=$?
  printf 'R5_VITEST_EXIT=%d\n' "$vitest_rc" >> "$artifact"
  printf '# NOTE: R5_VITEST_EXIT 覆盖受影响评测页/闸门冒烟（非全量）；全量 smoke 的既有失败见 evidence.json R5.actual\n' >> "$artifact"

  ( cd frontend-mobile && run_heavy npm run build:weapp ) >> "$log" 2>&1
  local weapp_rc=$?
  printf 'R5_WEAPP_BUILD_EXIT=%d\n' "$weapp_rc" >> "$artifact"

  local raw_html=0
  if [ -d frontend-mobile/dist-weapp ]; then
    raw_html="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' frontend-mobile/dist-weapp \
      --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l)"
  fi
  printf 'R5_WXML_RAW_HTML_FILES=%s\n' "$raw_html" >> "$artifact"

  local ep="$SCRATCH/ep-2980.txt"
  printf 'POST /api/orders/:id/credit-assessment\nGET /api/orders/:id/credit-status\n' > "$ep"
  local ep_out ep_line ep_total ep_unknown
  ep_out="$(bash scripts/api-endpoint-check.sh --check "$ep" 2>&1)"
  ep_line="$(printf '%s\n' "$ep_out" | tail -1)"
  ep_total="$(printf '%s\n' "$ep_line" | sed -n 's/.*TOTAL=\([0-9]*\).*/\1/p')"
  ep_unknown="$(printf '%s\n' "$ep_line" | sed -n 's/.*UNKNOWN=\([0-9]*\).*/\1/p')"
  printf 'R5_ENDPOINT_TOTAL=%s\n' "${ep_total:-0}" >> "$artifact"
  printf 'R5_ENDPOINT_UNKNOWN=%s\n' "${ep_unknown:-1}" >> "$artifact"

  token_is "$artifact" R5_GO_BUILD_EXIT 0 || return 1
  token_is "$artifact" R5_COMPILE_SMOKE_EXIT 0 || return 1
  token_is "$artifact" R5_TARGETED_TEST_EXIT 0 || return 1
  token_is "$artifact" R5_GOFMT_DIFF 0 || return 1
  token_is "$artifact" R5_ESLINT_EXIT 0 || return 1
  token_is "$artifact" R5_VITEST_EXIT 0 || return 1
  token_is "$artifact" R5_WEAPP_BUILD_EXIT 0 || return 1
  token_is "$artifact" R5_WXML_RAW_HTML_FILES 0 || return 1
  token_is "$artifact" R5_ENDPOINT_TOTAL 2 || return 1
  token_is "$artifact" R5_ENDPOINT_UNKNOWN 0 || return 1
  finish "$artifact" R5
}

# ---------------------------------------------------------------- r6（核心文档口径）
token_grep() { # <file> <fixed-string> → 1/0
  if grep -Fq -- "$2" "$1" 2>/dev/null; then echo 1; else echo 0; fi
}

token_grep_absent() { # <file> <fixed-string> → 1/0（不存在 = 1）
  if grep -Fq -- "$2" "$1" 2>/dev/null; then echo 0; else echo 1; fi
}

row_r6() {
  local artifact="$EDIR/R6-docs.txt"
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" lease="docs/cases/lease.md"
  header "$artifact"

  printf 'R6_API_PATH_ASSESS=%s\n' "$(token_grep "$api" 'POST /api/orders/:id/credit-assessment')" >> "$artifact"
  printf 'R6_API_PATH_STATUS=%s\n' "$(token_grep "$api" 'GET /api/orders/:id/credit-status')" >> "$artifact"
  printf 'R6_API_NO_USER_PATH=%s\n' "$(token_grep_absent "$api" '/api/user/orders/:id/credit')" >> "$artifact"
  printf 'R6_API_FIELD_REQUIRES=%s\n' "$(token_grep "$api" 'requires_assessment')" >> "$artifact"
  printf 'R6_API_GATE_ZERO=%s\n' "$(token_grep "$api" '零押金 payscore 新单不豁免评测')" >> "$artifact"
  printf 'R6_UI_TIERS=%s\n' "$(token_grep "$ui" '三档一致')" >> "$artifact"

  local ui_no_dash=0
  if grep -Fq -- '不得显示「—」' "$ui" && grep -Fq -- '待微信返回' "$ui"; then ui_no_dash=1; fi
  printf 'R6_UI_NO_DASH=%d\n' "$ui_no_dash" >> "$artifact"

  local ui_legacy=0
  if grep -Fq -- '本单无需信用评测' "$ui" && grep -Fq -- '返回继续支付' "$ui"; then ui_legacy=1; fi
  printf 'R6_UI_LEGACY_EXIT=%d\n' "$ui_legacy" >> "$artifact"

  local lease_zero=0
  if grep -Fq -- 'payscore 新单（含 zero）' "$lease" \
     && [ "$(token_grep_absent "$lease" '唯一例外是「乐器本身零押金」')" = "1" ]; then
    lease_zero=1
  fi
  printf 'R6_LEASE_ZERO_PAYSCORE=%d\n' "$lease_zero" >> "$artifact"
  printf 'R6_LEASE_LEGACY_EMPTY=%s\n' "$(token_grep "$lease" '历史非 payscore 零押金单')" >> "$artifact"

  token_is "$artifact" R6_API_PATH_ASSESS 1 || return 1
  token_is "$artifact" R6_API_PATH_STATUS 1 || return 1
  token_is "$artifact" R6_API_NO_USER_PATH 1 || return 1
  token_is "$artifact" R6_API_FIELD_REQUIRES 1 || return 1
  token_is "$artifact" R6_API_GATE_ZERO 1 || return 1
  token_is "$artifact" R6_UI_TIERS 1 || return 1
  token_is "$artifact" R6_UI_NO_DASH 1 || return 1
  token_is "$artifact" R6_UI_LEGACY_EXIT 1 || return 1
  token_is "$artifact" R6_LEASE_ZERO_PAYSCORE 1 || return 1
  token_is "$artifact" R6_LEASE_LEGACY_EMPTY 1 || return 1
  finish "$artifact" R6
}

ROW="${1:-}"
case "$ROW" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|r5|r6>" >&2
    exit 2 ;;
esac

rc=$?
if [ "$rc" = "0" ]; then
  echo "$ROW: PASS"
else
  echo "$ROW: FAIL"
fi
exit "$rc"
