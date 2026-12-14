#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3314.sh — evidence runner for #3314
#   （第二证件批次（kind=second_doc）不参与实名五态派生 + 核身页状态条逐行成块）
#
# Usage:
#   bash scripts/verify-3314.sh r1     # 单条派生排除 second_doc（R1-status-derive.txt）
#   bash scripts/verify-3314.sh r2     # 批量预加载单一谓词 + bulk/single parity（R2-bulk-preload.txt）
#   bash scripts/verify-3314.sh r3     # 下单门槛「审核中」文案只由人脸批次决定（R3-order-gate-message.txt）
#   bash scripts/verify-3314.sh r4     # 状态端点 latest_batch 只取人脸批次（R4-status-endpoint.txt）
#   bash scripts/verify-3314.sh r5     # 状态条多行逐行成块（R5-status-bar-blocks.txt）
#   bash scripts/verify-3314.sh r6     # uploaded 态采集入口可见可点（R6-uploaded-entry.txt）
#   bash scripts/verify-3314.sh r7     # 文档口径登记（R7-docs.txt）
#   bash scripts/verify-3314.sh r8     # go build + ESLint no-undef（R8-build-lint.txt）
#   bash scripts/verify-3314.sh r1 r2 r3 r4 r5 r6 r7 r8
#
# 产物写法（每条 stdout 只写一次，调用方负责重定向）：
#   bash scripts/verify-3314.sh r1 > docs/evidence/3314/R1-status-derive.txt 2>&1
#
# Token 的唯一来源是 plan 的 `## Evidence Contract`（#3046）：本脚本
# `. scripts/verify-lib.sh`，首行 `verify_lib_provenance`、末行 `verify_lib_finish`
# （自动对账整张合同）。首遍跑（同级产物尚未落盘）finish 报 FAIL 属预期，
# 同序重跑第二遍全部 PASS。
#
# 后端用例跑真实 PostgreSQL（默认 127.0.0.1:15433）；重命令经 host 锁
# （`OPENCODE_HEAVY_RUN`，默认 ~/.config/opencode/scripts/heavy-run.sh），
# 已被外层锁包裹时用 `VERIFY_3314_NO_LOCK=1`。
# =============================================================================
set -uo pipefail

ISSUE=3314
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

GO_TEST_FILE="backend/handlers/face_verify_second_doc_3314_test.go"
JS_TEST_FILE="scripts/page-smoke/face-verify-status-3314.test.jsx"
FACE_VERIFY_JSX="frontend-mobile/src/pages/FaceVerify.jsx"
API_DOC="docs/spec/api/api.md"
CASES_DOC="docs/cases/id-photos.md"

WORK_BASE="${WORK_BASE:-$REPO_ROOT/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# 本机 /tmp 是受限 tmpfs：Go 临时目录放 home 侧缓存。
GO_TMP="${GO_TMP:-$HOME/.cache/tuneloop-build-$ISSUE}"
mkdir -p "$GO_TMP" || exit 2
export TMPDIR="$GO_TMP"
export GOTMPDIR="$GO_TMP"

# 一次性测试库（与既有 handlers 测试同端口/凭据）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

HEAVY="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() { # 每条重命令一次 host 锁（#135 / AGENTS #2651）
  if [ "${VERIFY_3314_NO_LOCK:-0}" = "1" ] || [ ! -x "$HEAVY" ]; then
    "$@"
  else
    bash "$HEAVY" -- "$@"
  fi
}

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-8]) ROWS+=("$1"); shift ;;
    -h|--help) sed -n '2,26p' "$0"; exit 0 ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7|r8> ..." >&2; exit 2 ;;
  esac
done
[ "${#ROWS[@]}" -gt 0 ] || { echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7|r8> ..." >&2; exit 2; }

EMIT_FAILED=0
FAILED_ANY=0

# carry <log> <TOKEN>... — 从用例输出里原样搬运 NAME=<int>（同一名字只取第一条）
carry() {
  local log="$1"; shift
  local name value
  for name in "$@"; do
    value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9-]+" "$log" 2>/dev/null \
      | grep -oE "${name}=[0-9-]+" | head -n 1 | cut -d= -f2-)"
    if [ -z "$value" ]; then
      echo "MISSING_TOKEN:$name (see log)"
      EMIT_FAILED=1
      continue
    fi
    verify_lib_emit "$name=$value" || EMIT_FAILED=1
  done
}

require_go() {
  command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on this node" >&2; exit 1; }
  [ -f "$GO_TEST_FILE" ] || { echo "ERROR: missing $GO_TEST_FILE" >&2; exit 1; }
}

# run_go_row <row> <test-name> — 跑定向 Go 用例；诊断全部落进 log 文件，
# stdout 只回一行 log 路径（调用方重定向后，产物首行必须仍是 provenance）。
run_go_row() {
  local row="$1" name="$2" log="$WORK/go-$row.txt" list rc
  require_go
  list="$( ( cd "$REPO_ROOT/backend" && heavy go test ./handlers -list "3314" ) 2>&1 )"
  ( cd "$REPO_ROOT/backend" && heavy go test ./handlers -run "$name" -count=1 -v ) > "$log" 2>&1
  rc=$?
  if [ -z "$(printf '%s\n' "$list" | grep -E "Test.*3314")" ]; then
    printf 'GOTEST_LIST_EMPTY=1\n' >> "$log"
  else
    printf 'GOTEST_LIST_EMPTY=0\n' >> "$log"
  fi
  printf 'GO_TEST_EXIT=%s\n' "$rc" >> "$log"
  printf '%s\n' "$log"
}

# go_row_ok <log> — 定向用例真的通过（exit 0 且非零匹配）
go_row_ok() {
  grep -qx 'GO_TEST_EXIT=0' "$1" 2>/dev/null && grep -qx 'GOTEST_LIST_EMPTY=0' "$1" 2>/dev/null
}

# run_js_row — 跑 jsdom 渲染用例（R5/R6 共用同一测试文件）
run_js_row() {
  local log="$WORK/js.txt" vitest="$REPO_ROOT/frontend-mobile/node_modules/.bin/vitest" rc
  if [ ! -x "$vitest" ]; then
    echo "ERROR: $vitest missing — run 'cd frontend-mobile && npm install' first" >&2
    exit 1
  fi
  ( cd "$REPO_ROOT/frontend-mobile" && heavy "$vitest" run --config vitest.config.js "$JS_TEST_FILE" ) > "$log" 2>&1
  rc=$?
  printf 'VITEST_EXIT=%s\n' "$rc" >> "$log"
  printf '%s\n' "$log"
}

js_row_ok() {
  grep -qx 'VITEST_EXIT=0' "$1" 2>/dev/null
}

# ---------------------------------------------------------------------------
# R1 单条派生：second_doc 批次不参与实名五态
# ---------------------------------------------------------------------------
r1() {
  local log
  log="$(run_go_row r1 TestDeriveIdVerifyStatus_SecondDocKind_3314)"
  verify_lib_provenance "$ISSUE"
  go_row_ok "$log" || { echo "GO_ROW_FAILED:r1"; sed -n '1,40p' "$log"; EMIT_FAILED=1; }
  carry "$log" D1_SECOND_DOC_PENDING D2_SECOND_DOC_REJECTED D3_FACE_PENDING_WINS \
    D4_FACE_REJECTED_WINS D5_LEGACY_EMPTY_KIND
}

# ---------------------------------------------------------------------------
# R2 批量预加载：与单条派生同一谓词 + 逐人 parity
# ---------------------------------------------------------------------------
r2() {
  local log
  log="$(run_go_row r2 TestLatestFaceBatchStatuses_3314)"
  verify_lib_provenance "$ISSUE"
  go_row_ok "$log" || { echo "GO_ROW_FAILED:r2"; sed -n '1,40p' "$log"; EMIT_FAILED=1; }
  carry "$log" B1_EXCLUDE_SECOND_DOC B2_NEWEST_FACE_BATCH B3_LEGACY_EMPTY_INCLUDED B4_BULK_PARITY
}

# ---------------------------------------------------------------------------
# R3 下单门槛文案：只由人脸批次 pending 决定
# ---------------------------------------------------------------------------
r3() {
  local log
  log="$(run_go_row r3 TestCheckIdentityForOrder_SecondDocPending_3314)"
  verify_lib_provenance "$ISSUE"
  go_row_ok "$log" || { echo "GO_ROW_FAILED:r3"; sed -n '1,40p' "$log"; EMIT_FAILED=1; }
  carry "$log" G1_SECOND_DOC_ONLY_CODE G2_SECOND_DOC_ONLY_MSG_BASE G3_FACE_PENDING_MSG_REVIEW
}

# ---------------------------------------------------------------------------
# R4 状态端点：latest_batch 只取人脸批次
# ---------------------------------------------------------------------------
r4() {
  local log
  log="$(run_go_row r4 TestFaceCaptureStatus_SecondDocOnly_3314)"
  verify_lib_provenance "$ISSUE"
  go_row_ok "$log" || { echo "GO_ROW_FAILED:r4"; sed -n '1,40p' "$log"; EMIT_FAILED=1; }
  carry "$log" S1_SECOND_DOC_ONLY_STATUS S2_SECOND_DOC_ONLY_NO_BATCH \
    S3_FACE_PENDING_STATUS S4_FACE_PENDING_BATCH_PRESENT
}

# ---------------------------------------------------------------------------
# R5 状态条多行逐行成块（weapp 5 形态 + H5 pending_review + inline 负例）
# ---------------------------------------------------------------------------
r5() {
  local log
  log="$(run_js_row)"
  verify_lib_provenance "$ISSUE"
  js_row_ok "$log" || { echo "JS_ROW_FAILED:r5"; sed -n '1,40p' "$log"; EMIT_FAILED=1; }
  carry "$log" L1_BLOCK_ALL_STATES L2_STATES_COVERED L3_INLINE_NEGATIVE
}

# ---------------------------------------------------------------------------
# R6 uploaded 态采集入口可见可点（对照 pending_review 不得放行）
# ---------------------------------------------------------------------------
r6() {
  local log
  log="$(run_js_row)"
  verify_lib_provenance "$ISSUE"
  js_row_ok "$log" || { echo "JS_ROW_FAILED:r6"; sed -n '1,40p' "$log"; EMIT_FAILED=1; }
  carry "$log" E1_UPLOADED_SHUTTER E2_UPLOADED_NO_STATUS_BAR E3_PENDING_NO_SHUTTER
}

# ---------------------------------------------------------------------------
# R7 文档口径（Core Update / 用例文档）
# ---------------------------------------------------------------------------
r7() {
  local api_3314 api_second cases_3314 cases_phrase
  [ -f "$API_DOC" ] || { echo "ERROR: missing $API_DOC" >&2; return 2; }
  [ -f "$CASES_DOC" ] || { echo "ERROR: missing $CASES_DOC" >&2; return 2; }

  api_3314="$(grep -c '3314' "$API_DOC" 2>/dev/null || true)"
  api_second="$(grep -c 'second_doc' "$API_DOC" 2>/dev/null || true)"
  cases_3314="$(grep -c '3314' "$CASES_DOC" 2>/dev/null || true)"
  cases_phrase="$(grep -c '不参与本表派生' "$CASES_DOC" 2>/dev/null || true)"

  verify_lib_provenance "$ISSUE"
  echo "api_3314=${api_3314:-0} api_second_doc=${api_second:-0} cases_3314=${cases_3314:-0} cases_phrase=${cases_phrase:-0}"
  verify_lib_emit "DOC_API_3314=$([ "${api_3314:-0}" -gt 0 ] && [ "${api_second:-0}" -gt 0 ] && echo 1 || echo 0)"
  verify_lib_emit "DOC_CASES_3314=$([ "${cases_3314:-0}" -gt 0 ] && echo 1 || echo 0)"
  verify_lib_emit "DOC_SECOND_DOC_EXCLUSION=$([ "${cases_phrase:-0}" -gt 0 ] && echo 1 || echo 0)"
}

# ---------------------------------------------------------------------------
# R8 编译 + 前端 lint（no-undef 必须为 0）
# ---------------------------------------------------------------------------
r8() {
  local build_log="$WORK/build.txt" lint_log="$WORK/lint.txt" eslint rc lrc undef
  require_go
  verify_lib_provenance "$ISSUE"

  ( cd "$REPO_ROOT/backend" && heavy go build ./... ) > "$build_log" 2>&1
  rc=$?

  eslint="$REPO_ROOT/frontend-mobile/node_modules/.bin/eslint"
  if [ -x "$eslint" ]; then
    ( cd "$REPO_ROOT/frontend-mobile" && heavy "$eslint" "src/pages/FaceVerify.jsx" ) > "$lint_log" 2>&1
    lrc=$?
  else
    echo "ERROR: $eslint missing — run 'cd frontend-mobile && npm install' first" >&2
    exit 1
  fi

  undef="$(grep -c 'no-undef' "$lint_log" 2>/dev/null || true)"
  # eslint exit 0=clean / 1=lint findings；>1 = 工具链/配置错误（不得当 0 通过）
  if [ "$lrc" -gt 1 ]; then
    echo "ESLINT_INFRA_FAILED:rc=$lrc"
    sed -n '1,20p' "$lint_log"
    undef="-1"
  fi

  echo "build_exit=$rc eslint_exit=$lrc eslint_no_undef=${undef:-0}"
  verify_lib_emit "BUILD_EXIT=$rc"
  verify_lib_emit "ESLINT_UNDEF=${undef:-0}"
}

for row in "${ROWS[@]}"; do
  case "$row" in
    r1) r1 ;;
    r2) r2 ;;
    r3) r3 ;;
    r4) r4 ;;
    r5) r5 ;;
    r6) r6 ;;
    r7) r7 ;;
    r8) r8 ;;
  esac
  rc=$?
  [ "$rc" = "0" ] || EMIT_FAILED=1
  # 每条 row 独立对账（整张合同）：缺产物/缺 token 时该行即判红（#3046）。
  if [ "$EMIT_FAILED" != "0" ]; then
    verify_lib_result fail
    FAILED_ANY=1
    continue
  fi
  verify_lib_finish "$ISSUE" || FAILED_ANY=1
done

# 退出码必须与产物里的 RESULT 行一致（首遍 FAIL 不得返回 0）。
exit "${FAILED_ANY:-0}"
