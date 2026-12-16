#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2680.sh — Evidence Contract 执行器（#2680 导出/导入 handler 取连接兜底）。
#
# 用法：bash scripts/verify-2680.sh <r1|r2|r3|r4|r5>
#
#   r1 → docs/evidence/2680/R1-export-no-inject.txt     未注入 db 时导出 7 列 200（含旧门红样本）
#   r2 → docs/evidence/2680/R2-import-no-inject.txt     未注入 db 时导入跑通并真实写库
#   r3 → docs/evidence/2680/R3-injected-regression.txt  既有「注入 db」用例不回归
#   r4 → docs/evidence/2680/R4-db-unavailable.txt       连接不可用 → 500/50001 且有日志
#   r5 → docs/evidence/2680/R5-go-gate.txt              构建 + gofmt + vet + 全包编译冒烟
#
# 每份产物首行为 provenance（pre-ready P14 消费）：
#   # build=1.0.<short> # commit=<full> # dirty=<true|false>
# commit 锚定本单最新 `fix(issue-2680)` 提交，因此证据提交（docs(evidence)）后重跑仍指向同一源码。
#
# 重命令（go build/test/vet）统一走 ~/.config/opencode/scripts/heavy-run.sh 的 host 锁；
# 本脚本自身不持锁。测试库为一次性 PostgreSQL（127.0.0.1:15433，见 scripts/lib-2341-env.sh），
# **不使用** dev 的 jobmaster-postgres。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="9c07e72e39f26fe896926b944cd2994f45bd1b38"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROW="${1:-}"
case "$ROW" in
  r1|r2|r3|r4|r5) ;;
  *) echo "usage: $0 r1|r2|r3|r4|r5" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

export PATH="/usr/local/go/bin:$PATH"

# 一次性测试库口径（#2341）：与 dev 库隔离，禁止指向 jobmaster-postgres。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2680}"

# go 构建临时目录：项目 tmp/ 可能落在小容量 tmpfs 上（link 会 ENOSPC）。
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

# assert_tokens <log> <expected line>...：逐行精确匹配（避免 EXPORT_HTTP=200 命中 2000）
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
  local log="$ROOT/tmp/verify-2680-${ROW}.log"
  ( cd backend && heavy go test ./handlers -run "^${name}$" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  # 只回放本单的 KEY=VALUE 行（tok2680 打在行首）
  grep -E '^[A-Z0-9_]+=' "$log" || true
  if [ "$rc" -ne 0 ]; then
    echo "--- go test tail ---"
    tail -40 "$log"
    fail "go test ./handlers -run ^${name}$ exit=${rc}"
  fi
  if grep -qE '^--- SKIP' "$log"; then
    fail "用例被 SKIP（不允许跳过交付）"
  fi
  assert_tokens "$log" "$@"
}

case "$ROW" in
  r1)
    echo "== R1 未注入 db 时导出 7 列（生产同形 router，无 c.Set(\"db\")） =="
    go_test_row TestExportInstrumentsWithoutDBInjection2680 \
      "EXPORT_HTTP=200" \
      "HEADER_COLS=7" \
      "ROWS_GE_1=1" \
      "BODY_BYTES_GT_0=1" \
      "NO_50001=1" \
      "RED_LEGACY_GATE_500=1"
    echo "R1_OK"
    ;;

  r2)
    echo "== R2 未注入 db 时导入跑通并真实写库 =="
    go_test_row TestImportInstrumentsWithoutDBInjection2680 \
      "IMPORT_HTTP=200" \
      "IMPORT_CODE=20000" \
      "IMPORT_SUCCESS=1" \
      "IMPORT_FAILED=0" \
      "DB_ROW_SN=1" \
      "NO_50001=1"
    echo "R2_OK"
    ;;

  r3)
    echo "== R3 既有「注入 db」用例不回归（0 处断言翻转） =="
    REG_LOG="$ROOT/tmp/verify-2680-r3.log"
    REG_PATTERN='^(TestExportInstruments|TestImportInstruments|TestExportFieldValues2579|TestExportUnknownFields2579|TestExportRoleFields2579|TestExportScope2578|TestExportPerm2586|TestImportFamilyPerm2586|TestDownloadImportTemplate|TestExecuteBatchImport_)'
    ( cd backend && heavy go test ./handlers -run "$REG_PATTERN" -count=1 -v ) > "$REG_LOG" 2>&1
    REG_RC=$?
    grep -E '^--- (PASS|FAIL|SKIP)' "$REG_LOG" | tail -20 || true
    REG_SKIP="$(grep -c '^--- SKIP' "$REG_LOG" || true)"
    REG_FAIL="$(grep -c '^--- FAIL' "$REG_LOG" || true)"
    REG_PASS="$(grep -c '^--- PASS' "$REG_LOG" || true)"
    echo "EXISTING_PASS=${REG_PASS}"
    echo "EXISTING_FAIL=${REG_FAIL}"
    echo "EXISTING_SKIP=${REG_SKIP}"
    [ "$REG_RC" = "0" ] || { echo "--- log tail ---"; tail -20 "$REG_LOG"; fail "既有注入用例回归（rc=$REG_RC）"; }
    [ "$REG_FAIL" = "0" ] || fail "既有注入用例 FAIL"
    [ "$REG_SKIP" = "0" ] || fail "既有注入用例被 SKIP"
    [ "$REG_PASS" -ge 10 ] || fail "既有注入用例数量异常（PASS=$REG_PASS）"
    echo "EXISTING_INJECTED_OK=1"
    echo "R3_OK"
    ;;

  r4)
    echo "== R4 连接真不可用 → 500/50001 + 有日志 =="
    go_test_row TestHandlerDBUnavailable500WithLog2680 \
      "EXPORT_500=1" \
      "EXPORT_CODE_50001=1" \
      "IMPORT_500=1" \
      "IMPORT_CODE_50001=1" \
      "LOG_HIT=1" \
      "LOG_LINES_GE_2=1"
    echo "R4_OK"
    ;;

  r5)
    echo "== R5 构建 + gofmt + vet + 全包编译冒烟 =="
    BUILD_RC=1
    ( cd backend && heavy go build ./... ) && BUILD_RC=0
    echo "GO_BUILD_OK=$( [ "$BUILD_RC" = 0 ] && echo 1 || echo 0 )"

    GOFMT_DIFF="$(gofmt -l \
      backend/database/db.go \
      backend/handlers/handler_db.go \
      backend/handlers/instrument_import.go \
      backend/handlers/instrument_import_db_fallback_2680_test.go | wc -l | tr -d ' ')"
    echo "GOFMT_DIFF=${GOFMT_DIFF}"

    VET_RC=1
    ( cd backend && heavy go vet ./handlers ./database ) && VET_RC=0
    echo "GO_VET_OK=$( [ "$VET_RC" = 0 ] && echo 1 || echo 0 )"

    COMPILE_LOG="$ROOT/tmp/verify-2680-r5-compile.log"
    ( cd backend && heavy go test ./... -run '^$' -count=1 ) > "$COMPILE_LOG" 2>&1
    COMPILE_RC=$?
    tail -5 "$COMPILE_LOG"
    echo "GO_TEST_COMPILE_OK=$( [ "$COMPILE_RC" = 0 ] && echo 1 || echo 0 )"

    [ "$BUILD_RC" = 0 ] || fail "go build ./... 失败"
    [ "$GOFMT_DIFF" = "0" ] || fail "gofmt 有差异（${GOFMT_DIFF} 个文件）"
    [ "$VET_RC" = 0 ] || fail "go vet 失败"
    [ "$COMPILE_RC" = 0 ] || fail "全包编译冒烟失败"
    echo "R5_OK"
    ;;
esac
