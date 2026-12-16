#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2674.sh — Evidence Contract 执行器（#2674 中转网点名称归一化 + IAM-first 改名）。
#
# 用法：bash scripts/verify-2674.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9>
#
#   r1 → docs/evidence/2674/R1-normalize.txt        归一化口径（含旧 TrimSpace 负例）
#   r2 → docs/evidence/2674/R2-create.txt           创建：IAM 组织名 = 本地 sites.name
#   r3 → docs/evidence/2674/R3-create-empty.txt     创建：空白名在 IAM 之前拒绝
#   r4 → docs/evidence/2674/R4-rename.txt           改名：IAM 先写、本地后写、两处同串
#   r5 → docs/evidence/2674/R5-guards.txt           改名守卫 + 空白变体幂等 + 未绑组织
#   r6 → docs/evidence/2674/R6-iam-failure.txt      IAM 409/403 → 本地不落笔
#   r7 → docs/evidence/2674/R7-go-gate.txt          构建 + gofmt + handlers 定向回归
#   r8 → docs/evidence/2674/R8-pc-wiring.txt        PC 提交接线守卫（node --test）
#   r9 → docs/evidence/2674/R9-pc-build.txt         PC eslint + vite build
#
# 每份产物首行为 provenance（scripts/evidence-artifacts.sh / pre-ready P14 消费）：
#   # build=1.0.<short> # commit=<full> # dirty=<true|false>
# commit 锚定本单最新 `fix(issue-2674)` 提交（证据提交后重跑仍指向同一源码），
# 因此重新生成证据不会因 HEAD 后移（docs(evidence) 提交）而失真。
#
# 重命令（go build/test、npm build）统一走 scripts/heavy-run.sh 的 host 锁；
# 本脚本自身不持锁。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="16e982ec744a70a0dfabfcd5eba1ba04f2e18d24"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROW="${1:-}"
case "$ROW" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9) ;;
  *) echo "usage: $0 r1|r2|r3|r4|r5|r6|r7|r8|r9" >&2; exit 2 ;;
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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2674}"

# go 构建临时目录：项目 tmp/ 若空间不足（本仓 worktree 常落在小容量 tmpfs 上，
# 链接步骤会 "No space left on device"），退回到同用户可写的大容量目录并显式告警。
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

# assert_tokens <log> <expected line>...：逐行精确匹配（避免 HTTP=200 命中 HTTP=2000 之类）
assert_tokens() {
  local log="$1"; shift
  local tok
  for tok in "$@"; do
    grep -qxF -- "$tok" "$log" || { echo "--- log tail ---"; tail -30 "$log"; fail "missing expected token '$tok'"; }
  done
  echo "TOKENS_OK=$#"
}

# go_test_row <test-name> <expected token>...
go_test_row() {
  local name="$1"; shift
  local log="$ROOT/tmp/verify-2674-${ROW}.log"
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
  r1)
    echo "== R1 归一化口径（中转样本 + 旧 TrimSpace 负例） =="
    # 负例：旧口径（仅 strings.TrimSpace）无法折叠内部全角空白 → 与本单口径必须不同串。
    go_test_row TestNormalizeTransitName2674 \
      "NORM_TRANSIT_TRIM=1" \
      "NORM_TRANSIT_FULLWIDTH=1" \
      "NORM_TRANSIT_TAB=1" \
      "NORM_EMPTY=1" \
      "SPACE_SIGNIFICANT=1" \
      "RED_OLD_TRIMSPACE_DISTINCT=1" \
      "GREEN_NORMALIZED_SAME=1"
    echo "R1_OK"
    ;;

  r2)
    echo "== R2 创建：归一化名同时写 IAM 组织名与本地 sites.name =="
    go_test_row TestCreateTransitName2674_NormalizedBothSides \
      "HTTP=200" \
      "IAM_CREATE_CALLS=1" \
      "IAM_NAME=中转 网点" \
      "LOCAL_NAME=中转 网点" \
      "NAMES_EQUAL=1"
    echo "R2_OK"
    ;;

  r3)
    echo "== R3 创建：归一化后为空在 IAM 之前拒绝 =="
    go_test_row TestCreateTransitName2674_EmptyRejected \
      "HTTP=400" \
      "CODE=40002" \
      "MSG_ZH=1" \
      "IAM_CREATE_CALLS=0" \
      "SITES=0"
    echo "R3_OK"
    ;;

  r4)
    echo "== R4 改名：IAM 先写、本地后写、两处同串 =="
    go_test_row TestUpdateTransitName2674_IAMFirst \
      "HTTP=200" \
      "IAM_PUT_CALLS=1" \
      "RENAME_IAM_NAME=新 站" \
      "RENAME_LOCAL_NAME=新 站" \
      "NAMES_EQUAL=1"
    echo "R4_OK"
    ;;

  r5)
    echo "== R5 改名守卫与幂等（空名 / 空白变体 / 未绑组织） =="
    go_test_row TestUpdateTransitName2674_Guards \
      "EMPTY_HTTP=400" \
      "EMPTY_CODE=40002" \
      "VARIANT_IAM_PUT_CALLS=0" \
      "VARIANT_LOCAL_UNCHANGED=1" \
      "NOORG_HTTP=400" \
      "NOORG_CODE=40002" \
      "NOORG_IAM_PUT_CALLS=0"
    echo "R5_OK"
    ;;

  r6)
    echo "== R6 改名失败门禁：IAM 409/403 → 本地不落笔 =="
    go_test_row TestUpdateTransitName2674_IAMFailureNoLocalWrite \
      "CONFLICT_HTTP=409" \
      "CONFLICT_CODE=40900" \
      "CONFLICT_LOCAL_UNCHANGED=1" \
      "FORBIDDEN_HTTP=403" \
      "FORBIDDEN_CODE=40301" \
      "FORBIDDEN_LOCAL_UNCHANGED=1"
    echo "R6_OK"
    ;;

  r7)
    echo "== R7 构建 + gofmt + handlers 定向回归 =="
    BUILD_RC=1
    ( cd backend && heavy go build ./... ) && BUILD_RC=0
    echo "GO_BUILD_OK=$( [ "$BUILD_RC" = 0 ] && echo 1 || echo 0 )"

    GOFMT_DIFF="$(gofmt -l backend/handlers/transit_site_admin.go backend/handlers/transit_site_name_2674_test.go | wc -l | tr -d ' ')"
    echo "GOFMT_DIFF=${GOFMT_DIFF}"

    REG_LOG="$ROOT/tmp/verify-2674-r7.log"
    REG_PATTERN='^(TestNormalizeTransitName2674|TestCreateTransitName2674_|TestUpdateTransitName2674_|TestTransit|TestCreateAdminTransitSiteValidation|TestUpdateAdminTransitSiteContactName|TestNormalizeSiteName2477|TestListControlledSitesExcludesTransit)'
    ( cd backend && heavy go test ./handlers -run "$REG_PATTERN" -count=1 ) > "$REG_LOG" 2>&1
    REG_RC=$?
    tail -5 "$REG_LOG"
    echo "GO_TEST_HANDLERS_OK=$( [ "$REG_RC" = 0 ] && echo 1 || echo 0 )"

    [ "$BUILD_RC" = 0 ] || fail "go build ./... 失败"
    [ "$GOFMT_DIFF" = "0" ] || fail "gofmt 有差异（$GOFMT_DIFF 个文件）"
    [ "$REG_RC" = 0 ] || fail "handlers 定向回归失败"
    echo "R7_OK"
    ;;

  r8)
    echo "== R8 PC 提交接线守卫（node --test） =="
    WIRE_LOG="$ROOT/tmp/verify-2674-r8.log"
    ( cd frontend-pc && node --test tests/transitSiteSubmitWiring.test.mjs ) > "$WIRE_LOG" 2>&1
    WIRE_RC=$?
    # node --test 的 TAP 输出把 console.log 前缀为 "# "
    grep -E '^# (EDIT_CHECKS_CODE|CREATE_CHECKS_CODE|CATCH_USES_USER_FACING|SUCCESS_ONLY_ON_20000)=' "$WIRE_LOG" || true
    tail -3 "$WIRE_LOG"
    [ "$WIRE_RC" = 0 ] || { tail -30 "$WIRE_LOG"; fail "node --test 接线守卫失败"; }
    assert_tokens "$WIRE_LOG" \
      "# EDIT_CHECKS_CODE=1" \
      "# CREATE_CHECKS_CODE=1" \
      "# CATCH_USES_USER_FACING=1" \
      "# SUCCESS_ONLY_ON_20000=1"
    echo "R8_OK"
    ;;

  r9)
    echo "== R9 PC eslint + vite build =="
    LINT_RC=1
    ( cd frontend-pc && npx eslint "src/pages/admin/transit/TransitCenter.jsx" ) 2>&1 | tail -8
    LINT_RC=${PIPESTATUS[0]}
    echo "PC_LINT_OK=$( [ "$LINT_RC" = 0 ] && echo 1 || echo 0 )"

    # 本 worktree 的 frontend-pc/node_modules 若未安装，可指向已有安装（gitignored，不入库）。
    PC_BUILD_RC=1
    ( cd frontend-pc && heavy npm run build ) 2>&1 | tail -8
    PC_BUILD_RC=${PIPESTATUS[0]}
    echo "PC_BUILD_OK=$( [ "$PC_BUILD_RC" = 0 ] && echo 1 || echo 0 )"

    [ "$LINT_RC" = 0 ] || fail "eslint 报错"
    [ "$PC_BUILD_RC" = 0 ] || fail "vite build 失败"
    echo "R9_OK"
    ;;
esac
