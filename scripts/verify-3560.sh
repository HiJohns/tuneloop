#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3560.sh — evidence runner for #3560
#   PC 实名审核队列：认证对象纯文本列、移除旧标签、清理空素材待审行
#
# 用法：bash scripts/verify-3560.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3560/R1-backend-filter-withdraw.txt  （后端过滤/清理/撤回）
#   r2  docs/evidence/3560/R2-pc-queue-target.txt          （PC 页面真实 DOM）
#   r3  docs/evidence/3560/R3-docs.txt                     （三份文档契约）
#   r4  docs/evidence/3560/R4-regression-build-lint.txt    （node 测试 + ESLint + build）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 重命令（go test / Chromium+esbuild / node --test / vite build / eslint）经
#     ~/.config/opencode/scripts/heavy-run.sh（host 锁只覆盖命令本身）。
#   * Chromium 缺失 → exit 2（基础设施错误），不得当 PASS；测量缺失一律 emit `-`。
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# #2918：零用例守卫
. "$SCRIPT_DIR/go-test-guard.sh"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3560
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-backend-filter-withdraw.txt" ;;
  r2) OUT="$OUT_DIR/R2-pc-queue-target.txt" ;;
  r3) OUT="$OUT_DIR/R3-docs.txt" ;;
  r4) OUT="$OUT_DIR/R4-regression-build-lint.txt" ;;
esac

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"
heavy() { # heavy <cmd...> — 单条重命令持 host 锁（不包住整批）
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

pick_node() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME/.nvm/versions/node/v22.23.5/bin/node" \
                   "$HOME/.nvm/versions/node/v22.22.3/bin/node" "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

ensure_pc_deps() {
  [ -e "$REPO/frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-pc/node_modules" ] && [ ! -e "$REPO/frontend-pc/node_modules" ]; then
    ln -s "$main/frontend-pc/node_modules" "$REPO/frontend-pc/node_modules" 2>/dev/null || true
  fi
  [ -e "$REPO/frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js" ]
}

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

token_of() {
  local log="$1" name="$2" def="${3:--}" val
  val="$(grep -hoE "(^|[^A-Za-z0-9_])$name=[0-9]+" "$log" 2>/dev/null | grep -oE "$name=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s' "${val:-$def}"
}

measure() {
  python3 - "$1" "$2" <<'PY'
import json
import sys

path, name = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
value = (data.get('measurements') or {}).get(name)
print(value if isinstance(value, int) and not isinstance(value, bool) else '-')
PY
}

expect() {
  local actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$1" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$actual" "$actual" "$expected" >&2
  return 1
}

go_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3560}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3560}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

run_r1() {
  local log="$WORK/r1.log" failed=0 rc passed token
  go_env
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestFaceReviewEmptyPending3560$' -v -count=1 -timeout 10m ) > "$log" 2>&1
  rc=$?
  if ! gtg_verify_log "$log" "verify-3560 r1" >> "$log" 2>&1; then
    rc=1
  fi
  passed="$(grep -cE '^--- PASS: ' "$log" 2>/dev/null || true)"
  case "${passed:-}" in ''|*[!0-9]*) passed=0 ;; esac
  printf 'GO_TEST_PASSED_TOPLEVEL=%s\n' "$passed"
  grep -E '^(GO_TEST_EXIT|GO_TEST_PASSED_TOPLEVEL|TESTS_EXECUTED|TESTS_PASSED|TESTS_SKIPPED)=' "$log" || true
  if [ "$rc" != "0" ]; then
    printf '# --- go test r1 FAILED (exit=%s) ---\n' "$rc"
    grep -E '^(--- FAIL|    --- FAIL|FAIL|ok )' "$log" | head -40 || true
    failed=1
  fi
  for pair in \
    R1_EMPTY_FILTERED:1 R1_VALID_KEPT:1 R1_CLEANUP_REJECTED:1 \
    R1_DELETE_FRONT_WITHDRAWN:1 R1_DELETE_OTHER_WITHDRAWN:1 R1_ADMIN_CLEAR_WITHDRAWN:1; do
    token="${pair%%:*}"
    local expected="${pair#*:}" actual
    actual="$(token_of "$log" "$token" 0)"
    emit "$token" "$actual"
    expect "$token" "$actual" "$expected" || failed=1
  done
  emit R1_GO_TEST_EXIT "$rc"
  expect R1_GO_TEST_EXIT "$rc" 0 || failed=1
  return "$failed"
}

run_r2() {
  local measure_file="$WORK/r2.json" log="$WORK/r2.log" failed=0 rc node_bin token actual expected
  local tokens=(
    R2_COLUMNS_OK R2_REG_TARGET_OK R2_SECOND_TARGET_OK R2_OLD_TAGS_ABSENT
    R2_REG_NO_SECOND R2_REG_ROW_PHOTOS R2_SECOND_ROW_PHOTOS R2_SECOND_SELFIE_NA
    R2_MODAL_TITLES_OK R2_MODAL_PHOTOS_OK R2_RENDER_ERRORS
  )
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  ensure_pc_deps || { echo "ERROR: frontend-pc deps missing" >&2; exit 2; }
  VERIFY_OUT="$measure_file" heavy "$node_bin" scripts/verify-3560.mjs page > "$log" 2>&1
  rc=$?
  printf '# --- node scripts/verify-3560.mjs page (exit=%s) ---\n' "$rc"
  grep -E '^(HARNESS_OK|HARNESS_ASSERT_OK|R2_[A-Z0-9_]+=|CHROMIUM_NOT_FOUND|HARNESS_FAILED)' "$log" || true
  if [ "$rc" = "2" ] || grep -q 'CHROMIUM_NOT_FOUND' "$log"; then
    echo "ERROR: Chromium unavailable (exit 2)" >&2
    exit 2
  fi
  if [ "$rc" != "0" ]; then
    tail -20 "$log" | sed 's/^/# node: /'
    failed=1
  fi
  for token in "${tokens[@]}"; do
    actual="$(measure "$measure_file" "$token")"
    emit "$token" "$actual"
    case "$token" in
      R2_REG_ROW_PHOTOS) expected=2 ;;
      R2_SECOND_ROW_PHOTOS) expected=1 ;;
      R2_RENDER_ERRORS) expected=0 ;;
      *) expected=1 ;;
    esac
    expect "$token" "$actual" "$expected" || failed=1
  done
  return "$failed"
}

run_r3() {
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md"
  local failed=0 api_filter=0 ui_target=0 cases_note=0 old_tags_absent=0 legacy_doc=0
  has() { grep -cF -- "$2" "$1" 2>/dev/null || true; }

  if [ "$(has "$api" '空素材待审过滤（#3560）')" -ge 1 ] && \
     [ "$(has "$api" '无有效素材或用户不存在的')" -ge 1 ] && \
     [ "$(has "$api" '仅空白')" -ge 1 ] && \
     [ "$(has "$api" 'WithdrawEmptyPendingReviewBatches')" -ge 1 ] && \
     [ "$(has "$api" '删除/清空对应证件照后')" -ge 1 ] && \
     [ "$(has "$api" '撤回')" -ge 1 ]; then
    api_filter=1
  fi
  emit R3_API_EMPTY_FILTER "$api_filter"
  expect R3_API_EMPTY_FILTER "$api_filter" 1 || failed=1

  if [ "$(has "$ui" '认证对象（#3560）')" -ge 1 ] && \
     [ "$(has "$ui" '纯文本列')" -ge 1 ] && \
     [ "$(has "$ui" 'queue-review-target')" -ge 1 ] && \
     [ "$(has "$ui" '「第二证件」')" -ge 1 ] && \
     [ "$(has "$ui" '「身份证」')" -ge 1 ] && \
     [ "$(has "$ui" '空待审行')" -ge 1 ]; then
    ui_target=1
  fi
  emit R3_UI_TARGET_COL "$ui_target"
  expect R3_UI_TARGET_COL "$ui_target" 1 || failed=1

  if [ "$(has "$cases" '审核队列认证对象与空素材清理（#3560）')" -ge 1 ] && \
     [ "$(has "$cases" '认证对象')" -ge 1 ] && \
     [ "$(has "$cases" '纯文本列')" -ge 1 ] && \
     [ "$(has "$cases" '空素材待审行不展示')" -ge 1 ] && \
     [ "$(has "$cases" '撤回')" -ge 1 ]; then
    cases_note=1
  fi
  emit R3_CASES_TARGET_NOTE "$cases_note"
  expect R3_CASES_TARGET_NOTE "$cases_note" 1 || failed=1

  if [ "$(has "$ui" '实名已采录')" -eq 0 ] && \
     [ "$(has "$cases" '实名已采录')" -eq 0 ] && \
     [ "$(has "$ui" '第二证件未认证')" -eq 0 ] && \
     [ "$(has "$cases" '第二证件未认证')" -eq 0 ]; then
    old_tags_absent=1
  fi
  emit R3_OLD_TAGS_ABSENT "$old_tags_absent"
  expect R3_OLD_TAGS_ABSENT "$old_tags_absent" 1 || failed=1

  if [ "$(has "$ui" '审核类型（#3548）')" -ge 1 ] && \
     [ "$(has "$ui" '实名核身审核（身份证+人脸）')" -ge 1 ] && \
     [ "$(has "$ui" '第二证件复审（仅第二证件照）')" -ge 1 ] && \
     [ "$(has "$ui" '身份证复审（身份证正反面）')" -ge 1 ] && \
     [ "$(has "$ui" '通过第二证件复审')" -ge 1 ] && \
     [ "$(has "$ui" '驳回第二证件复审')" -ge 1 ] && \
     [ "$(has "$ui" '通过实名核身审核')" -ge 1 ] && \
     [ "$(has "$ui" '驳回实名核身审核')" -ge 1 ] && \
     [ "$(has "$cases" '审核队列类型区分与照片分组（#3548）')" -ge 1 ] && \
     [ "$(has "$cases" '实名核身审核（身份证+人脸）')" -ge 1 ] && \
     [ "$(has "$cases" '第二证件复审（仅第二证件照）')" -ge 1 ] && \
     [ "$(has "$cases" '通过第二证件复审')" -ge 1 ] && \
     [ "$(has "$cases" '驳回第二证件复审')" -ge 1 ]; then
    legacy_doc=1
  fi
  emit R3_LEGACY_3548_DOC "$legacy_doc"
  expect R3_LEGACY_3548_DOC "$legacy_doc" 1 || failed=1

  return "$failed"
}

run_r4() {
  local node_bin failed=0 rc undef wired eslint_json="$WORK/eslint.json" build_log="$WORK/build.log"
  local lint_file="src/pages/admin/face-review/index.jsx"
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  ensure_pc_deps || { echo "ERROR: frontend-pc deps missing" >&2; exit 2; }

  heavy "$node_bin" --test frontend-pc/tests/faceReviewKind.test.mjs > "$WORK/kind.log" 2>&1
  rc=$?
  printf '# --- node --test frontend-pc/tests/faceReviewKind.test.mjs (exit=%s) ---\n' "$rc"
  grep -E '^(not ok|# (tests|pass|fail)|KIND_)' "$WORK/kind.log" | tail -10 || true
  emit R4_KIND_NODE_TEST_EXIT "$rc"
  expect R4_KIND_NODE_TEST_EXIT "$rc" 0 || failed=1

  heavy "$node_bin" --test frontend-pc/tests/faceReviewCheck-3298.test.mjs > "$WORK/check.log" 2>&1
  rc=$?
  printf '# --- node --test frontend-pc/tests/faceReviewCheck-3298.test.mjs (exit=%s) ---\n' "$rc"
  grep -E '^(not ok|# (tests|pass|fail))' "$WORK/check.log" | tail -10 || true
  emit R4_CHECK_NODE_TEST_EXIT "$rc"
  expect R4_CHECK_NODE_TEST_EXIT "$rc" 0 || failed=1

  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/eslint/bin/eslint.js "$lint_file" --format json ) > "$eslint_json" 2> "$WORK/eslint.err"
  rc=$?
  undef="$(python3 - "$eslint_json" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
print(sum(1 for entry in data for message in entry.get('messages', []) if message.get('ruleId') == 'no-undef'))
PY
)"
  printf '# eslint file=%s no-undef=%s exit=%s\n' "$lint_file" "$undef" "$rc"
  tail -n 10 "$WORK/eslint.err" || true
  emit R4_ESLINT_UNDEF "$undef"
  expect R4_ESLINT_UNDEF "$undef" 0 || failed=1
  emit R4_ESLINT_EXIT "$rc"
  expect R4_ESLINT_EXIT "$rc" 0 || failed=1

  go_env
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/go-build.log" 2>&1
  rc=$?
  printf '# --- cd backend && go build ./... (exit=%s) ---\n' "$rc"
  tail -n 10 "$WORK/go-build.log" || true
  emit R4_GO_BUILD_EXIT "$rc"
  expect R4_GO_BUILD_EXIT "$rc" 0 || failed=1

  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/vite/bin/vite.js build ) > "$build_log" 2>&1
  rc=$?
  printf '# --- cd frontend-pc && vite build (exit=%s) ---\n' "$rc"
  tail -n 10 "$build_log" || true
  emit R4_PC_BUILD_EXIT "$rc"
  expect R4_PC_BUILD_EXIT "$rc" 0 || failed=1

  wired="$(grep -o 'faceReviewKindLabel(' "$REPO/frontend-pc/src/pages/admin/face-review/index.jsx" 2>/dev/null | wc -l | tr -d ' ')"
  emit R4_KIND_PAGE_WIRED "$wired"
  expect R4_KIND_PAGE_WIRED "$wired" 2 || failed=1

  return "$failed"
}

run_body() {
  if ! verify_lib_provenance "$ISSUE"; then
    echo "ERROR: provenance failed" >&2
    printf 'ERROR=provenance_failed\n'
    verify_lib_result fail
    return 2
  fi
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
  case "$MODE" in
    r1) run_r1 || return $? ;;
    r2) run_r2 || return $? ;;
    r3) run_r3 || return $? ;;
    r4) run_r4 || return $? ;;
  esac
}

BODY="$WORK/artifact-body.txt"
run_body > "$BODY" 2>&1
BODY_RC=$?
cat "$BODY" > "$OUT"

if [ "$BODY_RC" != "0" ]; then
  echo "MODE_FAILED=$MODE rc=$BODY_RC" >&2
  verify_lib_result fail >> "$OUT"
  echo "ARTIFACT:$OUT" >&2
  exit 1
fi

verify_lib_finish "$ISSUE" >> "$OUT"
LIB_RC=$?
echo "ARTIFACT:$OUT" >&2
sed -n '1,4p' "$OUT" >&2
tail -n 1 "$OUT" >&2
exit "$LIB_RC"
