#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2677.sh — Evidence Contract 执行器（#2677：中转网点改名 3 条新增分支的定向复验）。
#
# 用法：bash scripts/verify-2677.sh <r10|r11>
#
#   r10 → docs/evidence/2677/R10-rename-branches.txt
#         锚点守卫 / 403 降级服务凭据 / 本地失败可重试出口（15 token）
#   r11 → docs/evidence/2677/R11-go-gate.txt
#         构建 + gofmt + handlers 定向回归（3 token）
#
# 每份产物首行为 provenance（scripts/evidence-artifacts.sh / pre-ready P14 消费）：
#   # build=1.0.<short> # commit=<full> # dirty=<true|false>
# commit 锚定本单最新 `fix(issue-2677)` 提交（证据提交后重跑仍指向同一源码），
# 因此重新生成证据不会因 HEAD 后移（docs(evidence) 提交）而失真。
#
# 重命令（go build/test）统一走 scripts/heavy-run.sh 的 host 锁；本脚本自身不持锁。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="6594e932bedc552f0470affc5ca3245c3a08d100"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROW="${1:-}"
case "$ROW" in
  r10|r11) ;;
  *) echo "usage: $0 r10|r11" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

export PATH="/usr/local/go/bin:$PATH"

# 后端集成测试用 backend/handlers/main_test.go 建立/复用的隔离测试库
# （见 docs/ops/test-db-lifecycle.md）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2677}"

# go 构建临时目录：项目 tmp/ 若空间不足则退回到同用户可写的大容量目录并显式告警。
free_mb() { df -Pm "$1" 2>/dev/null | awk 'NR==2 {print $4}'; }
mkdir -p "$ROOT/tmp" 2>/dev/null || true
if [ -n "${TMPDIR:-}" ] && [ "${TMPDIR}" != "/tmp" ]; then
  : # 调用方显式指定，尊重之
elif [ "$(free_mb "$ROOT/tmp")" -ge 5000 ] 2>/dev/null; then
  export TMPDIR="$ROOT/tmp/gobuild"
else
  export TMPDIR="${HOME}/buildtmp/tmp"
  echo "WARN:TMPDIR_FALLBACK=$TMPDIR（项目 tmp 可用空间 < 5GB，go link 会 ENOSPC；可用 TMPDIR=... 覆盖）" >&2
fi
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
mkdir -p "$TMPDIR" "$GOCACHE" 2>/dev/null || true

FIX_SHA="${FIX_SHA:-$FIX_COMMIT_PIN}"
ANCHOR_SHA="${FIX_COMMIT:-${FIX_SHA:-$(git rev-parse HEAD)}}"
SHORT_SHA="$(git rev-parse --short "$ANCHOR_SHA")"
BUILD="1.0.${SHORT_SHA}"
DIRTY=false
if [ -n "$(git status --porcelain --untracked-files=no -- . ':!docs/evidence' ':!tmp')" ]; then
  DIRTY=true
fi
echo "# build=${BUILD} # commit=${ANCHOR_SHA} # dirty=${DIRTY}"

fail() { echo "FAIL(${ROW}): $*" >&2; exit 1; }

HEAVY="$HOME/.config/opencode/scripts/heavy-run.sh"
heavy() {
  if [ -x "$HEAVY" ]; then
    bash "$HEAVY" -- "$@"
  else
    "$@"
  fi
}

# 期望 token 累计数（r10 = 15）：由实际断言条数累加，避免手写常量冒充通过。
TOKENS_TOTAL=0

# assert_tokens <log> <expected line>...：逐行精确匹配（避免 HTTP=200 命中 HTTP=2000 之类）。
assert_tokens() {
  local log="$1"; shift
  local tok
  for tok in "$@"; do
    grep -qxF -- "$tok" "$log" || { echo "--- log tail ---"; tail -30 "$log"; fail "missing expected token '$tok'"; }
  done
  TOKENS_TOTAL=$((TOKENS_TOTAL + $#))
}

# go_test_row <test-name> <expected token>...
go_test_row() {
  local name="$1"; shift
  local log="$ROOT/tmp/verify-2677-${ROW}-${name}.log"
  ( cd backend && heavy go test ./handlers -run "^${name}$" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  # 只回放本单的 TOKEN=VALUE 行（fmt.Printf 输出在行首，不受 -v 缩进影响）
  grep -E '^[A-Z0-9_]+=' "$log" || true
  if [ "$rc" -ne 0 ]; then
    echo "--- go test tail ---"
    tail -40 "$log"
    fail "go test ./handlers -run ^${name}$ exit=${rc}"
  fi
  assert_tokens "$log" "$@"
}

case "$ROW" in
  r10)
    echo "== R10(a) 平台锚点守卫（含空白绕过变体） =="
    go_test_row TestUpdateTransitName2677_AnchorGuard \
      "ANCHOR_HTTP=400" \
      "ANCHOR_CODE=40002" \
      "ANCHOR_IAM_PUT_CALLS=0" \
      "ANCHOR_LOCAL_UNCHANGED=1" \
      "ANCHOR_BYPASS_HTTP=400" \
      "ANCHOR_BYPASS_IAM_PUT_CALLS=0"

    echo "== R10(b) 用户令牌 403 → 服务凭据重试一次 =="
    go_test_row TestUpdateTransitName2677_ForbiddenEscalatesToServiceCredentials \
      "ESCALATED_HTTP=200" \
      "ESCALATED_IAM_PUT_CALLS=2" \
      "ESCALATED_SERVICE_CREDENTIAL=1" \
      "ESCALATED_NAMES_EQUAL=1"

    echo "== R10(c) IAM 已改名 + 本地写失败 → 500/50000 可重试 =="
    go_test_row TestUpdateTransitName2677_LocalWriteFailureAfterIAMRename \
      "LOCALFAIL_HTTP=500" \
      "LOCALFAIL_CODE=50000" \
      "LOCALFAIL_MSG_RETRY=1" \
      "LOCALFAIL_IAM_RENAMED=1" \
      "LOCALFAIL_LOCAL_UNCHANGED=1"

    echo "TOKENS_OK=${TOKENS_TOTAL}"
    [ "$TOKENS_TOTAL" = "15" ] || fail "expected 15 tokens, got ${TOKENS_TOTAL}"
    echo "R10_OK"
    ;;

  r11)
    echo "== R11 构建 + gofmt + handlers 定向回归 =="
    R11_LOG="$ROOT/tmp/verify-2677-r11-tokens.log"
    : > "$R11_LOG"

    BUILD_RC=1
    ( cd backend && heavy go build ./... ) && BUILD_RC=0
    echo "GO_BUILD_OK=$( [ "$BUILD_RC" = 0 ] && echo 1 || echo 0 )" | tee -a "$R11_LOG"

    GOFMT_DIFF="$(gofmt -l backend/handlers/transit_site_admin.go \
      backend/handlers/transit_site_name_2674_test.go \
      backend/handlers/transit_site_name_2677_test.go | wc -l | tr -d ' ')"
    echo "GOFMT_DIFF=${GOFMT_DIFF}" | tee -a "$R11_LOG"

    REG_LOG="$ROOT/tmp/verify-2677-r11.log"
    REG_PATTERN='^(TestNormalizeTransitName2674|TestCreateTransitName2674_|TestUpdateTransitName2674_|TestUpdateTransitName2677_|TestTransit|TestCreateAdminTransitSiteValidation|TestUpdateAdminTransitSiteContactName|TestNormalizeSiteName2477|TestListControlledSitesExcludesTransit)'
    ( cd backend && heavy go test ./handlers -run "$REG_PATTERN" -count=1 ) > "$REG_LOG" 2>&1
    REG_RC=$?
    tail -5 "$REG_LOG"
    echo "GO_TEST_REGRESSION_OK=$( [ "$REG_RC" = 0 ] && echo 1 || echo 0 )" | tee -a "$R11_LOG"

    assert_tokens "$R11_LOG" \
      "GO_BUILD_OK=1" \
      "GOFMT_DIFF=0" \
      "GO_TEST_REGRESSION_OK=1"

    [ "$BUILD_RC" = 0 ] || fail "go build ./... 失败"
    [ "$GOFMT_DIFF" = "0" ] || fail "gofmt 有差异（$GOFMT_DIFF 个文件）"
    [ "$REG_RC" = 0 ] || fail "handlers 定向回归失败"
    echo "R11_OK"
    ;;
esac
