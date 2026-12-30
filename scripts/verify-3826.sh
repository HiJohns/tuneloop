#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3826.sh — evidence runner for #3826
#   PC 实名核身审核队列：行内单一「开始审核」按钮，审核对话框内通过/拒绝
#   （拒绝再弹既有驳回对话框）
#
# 用法：bash scripts/verify-3826.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3826/R1-frontend-unit.txt   （node 标题/接线/负例 + 6 既有 faceReview 回归）
#   r2  docs/evidence/3826/R2-review-flow-dom.txt （真实 DOM 审核队列交互 + 旧双按钮负例）
#   r3  docs/evidence/3826/R3-pc-build.txt        （ESLint no-undef=0 + fresh vite build）
#   r4  docs/evidence/3826/R4-docs.txt            （文档先行锚点 + 不变量范围守卫）
#
# 约定（#3046）：
#   * 首行 verify_lib_provenance；末行 verify_lib_finish 对账（RESULT: PASS|FAIL）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh --scope host 单条持锁。
#   * Chromium 缺失 → exit 2（基础设施错误），不得当 PASS。
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3826
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-frontend-unit.txt" ;;
  r2) OUT="$OUT_DIR/R2-review-flow-dom.txt" ;;
  r3) OUT="$OUT_DIR/R3-pc-build.txt" ;;
  r4) OUT="$OUT_DIR/R4-docs.txt" ;;
esac

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"
heavy() { # heavy <cmd...> — 单条重命令持 host 锁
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
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$expected" "$actual" >&2
  return 1
}

run_r1() {
  local node_bin log="$WORK/r1.log" failed=0 rc passed file_count
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  (
    cd "$REPO/frontend-pc" && heavy "$node_bin" --test \
      tests/faceReviewStart-3826.test.mjs \
      tests/faceReviewKind.test.mjs \
      tests/faceReviewCheck-3298.test.mjs \
      tests/faceReviewCheck-3547.test.mjs \
      tests/faceReviewSecondDoc-3604.test.mjs \
      tests/faceReviewTarget-3603.test.mjs \
      tests/faceReviewWiring-3298.test.mjs
  ) > "$log" 2>&1
  rc=$?
  printf '# --- node --test (7 faceReview files, exit=%s) ---\n' "$rc"
  grep -E '^(# (tests|pass|fail)|not ok|FR3826_[A-Z0-9_]+=|# FR3826_[A-Z0-9_]+=)' "$log" | tail -40 || true
  file_count=0
  if [ "$rc" = "0" ]; then file_count=7; fi
  emit FR3826_REGRESSION_FILES_PASSED "$file_count"
  expect FR3826_REGRESSION_FILES_PASSED "$file_count" 7 || failed=1
  for token in \
    FR3826_TITLE_REGISTRATION FR3826_TITLE_IDENTITY FR3826_TITLE_SECOND_DOC \
    FR3826_TITLE_NULL_FALLBACK FR3826_WIRING_START_BUTTON FR3826_WIRING_REVIEW_BUTTONS \
    FR3826_WIRING_REJECT_CALLBACK FR3826_WIRING_CANCEL_KEEPS_REVIEW \
    FR3826_NEG_ROW_TWO_BUTTONS_RED FR3826_NEG_REJECT_BUTTON_MISSING_RED; do
    local actual
    actual="$(token_of "$log" "$token" 0)"
    emit "$token" "$actual"
    expect "$token" "$actual" 1 || failed=1
  done
  emit R1_EXIT "$rc"
  expect R1_EXIT "$rc" 0 || failed=1
  return "$failed"
}

run_r2() {
  local measure_file="$WORK/r2.json" log="$WORK/r2.log" failed=0 rc node_bin token
  local tokens=(
    FR3826_DOM_ROW_ONLY_START_REVIEW
    FR3826_DOM_REVIEW_MODAL_TITLE_REG FR3826_DOM_REVIEW_MODAL_TITLE_IDENTITY
    FR3826_DOM_REVIEW_MODAL_TITLE_SECOND FR3826_DOM_REVIEW_SHOWS_MATERIALS
    FR3826_DOM_CHECKBOX_DEFAULT_UNCHECKED FR3826_DOM_APPROVE_DISABLED_WITHOUT_CONFIRM
    FR3826_DOM_APPROVE_ENABLED_AFTER_CONFIRM FR3826_DOM_APPROVE_PAYLOAD_OK
    FR3826_DOM_UNCOLLECTED_PAYLOAD_OK FR3826_DOM_SECOND_DOC_NO_CONFIRM
    FR3826_DOM_REJECT_OPENS_FROM_REVIEW FR3826_DOM_REJECT_CANCEL_RETURNS_TO_REVIEW
    FR3826_DOM_REJECT_OPTIONS_SECOND_DOC FR3826_DOM_REJECT_OPTIONS_REG
    FR3826_DOM_REJECT_PAYLOAD_OK FR3826_DOM_MODALS_CLOSE_AFTER_ACTION
    FR3826_DOM_QUEUE_REFRESHED FR3826_DOM_NO_JS_ERRORS
    FR3826_DOM_NEG_OLD_ROW_BUTTONS_DETECTED
  )
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  VERIFY_OUT="$measure_file" heavy "$node_bin" scripts/verify-3826-ui.mjs flow > "$log" 2>&1
  rc=$?
  printf '# --- node scripts/verify-3826-ui.mjs flow (exit=%s) ---\n' "$rc"
  grep -E '^(HARNESS_OK|HARNESS_ASSERT_OK|FR3826_DOM_[A-Z0-9_]+=|CHROMIUM_NOT_FOUND|HARNESS_FAILED)' "$log" || true
  if [ "$rc" = "2" ] || grep -q 'CHROMIUM_NOT_FOUND' "$log"; then
    echo "ERROR: Chromium unavailable (exit 2)" >&2
    exit 2
  fi
  local actual
  actual="$(measure "$measure_file" FR3826_DOM_ROWS_RENDERED)"
  emit FR3826_DOM_ROWS_RENDERED "$actual"
  expect FR3826_DOM_ROWS_RENDERED "$actual" 4 || failed=1
  for token in "${tokens[@]}"; do
    actual="$(measure "$measure_file" "$token")"
    emit "$token" "$actual"
    case "$token" in
      FR3826_DOM_REJECT_OPTIONS_SECOND_DOC) expect "$token" "$actual" 2 || failed=1 ;;
      FR3826_DOM_REJECT_OPTIONS_REG) expect "$token" "$actual" 5 || failed=1 ;;
      *) expect "$token" "$actual" 1 || failed=1 ;;
    esac
  done
  emit R2_EXIT "$rc"
  expect R2_EXIT "$rc" 0 || failed=1
  return "$failed"
}

run_r3() {
  local node_bin log_build="$WORK/build.log" eslint_json="$WORK/eslint.json" failed=0 rc undef
  local lint_files=(src/pages/admin/face-review/index.jsx src/components/FaceReviewModals.jsx src/utils/faceReviewKind.js tests/faceReviewStart-3826.test.mjs)
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/eslint/bin/eslint.js "${lint_files[@]}" --format json ) > "$eslint_json" 2> "$WORK/eslint.err"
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
  printf '# eslint files=%s no-undef=%s exit=%s\n' "${#lint_files[@]}" "$undef" "$rc"
  emit FR3826_ESLINT_EXIT "$rc"
  expect FR3826_ESLINT_EXIT "$rc" 0 || failed=1
  emit FR3826_ESLINT_NO_UNDEF "$undef"
  expect FR3826_ESLINT_NO_UNDEF "$undef" 0 || failed=1
  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/vite/bin/vite.js build ) > "$log_build" 2>&1
  rc=$?
  printf '# --- cd frontend-pc && vite build (exit=%s) ---\n' "$rc"
  tail -n 8 "$log_build" || true
  emit FR3826_PC_BUILD_EXIT "$rc"
  expect FR3826_PC_BUILD_EXIT "$rc" 0 || failed=1
  emit R3_EXIT "$failed"
  expect R3_EXIT "$failed" 0 || true
  return "$failed"
}

run_r4() {
  local ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md" failed=0
  local ui_flow=0 cases_flow=0 scope_kept=0
  has() { grep -cF -- "$2" "$1" 2>/dev/null || true; }

  if [ "$(has "$ui" '#3826')" -ge 1 ] && [ "$(has "$ui" '开始审核')" -ge 1 ] && \
     [ "$(has "$ui" '审核对话框')" -ge 1 ] && [ "$(has "$ui" '拒绝')" -ge 1 ] && \
     [ "$(has "$ui" '通过')" -ge 1 ] && [ "$(has "$ui" '驳回')" -ge 1 ] && \
     [ "$(has "$ui" 'queue-start-review')" -ge 1 ] && [ "$(has "$ui" 'review-reject')" -ge 1 ] && \
     [ "$(has "$ui" 'approve-submit')" -ge 1 ] && \
     [ "$(has "$ui" '审核实名核身')" -ge 1 ] && [ "$(has "$ui" '审核身份证复审')" -ge 1 ] && \
     [ "$(has "$ui" '审核第二证件复审')" -ge 1 ]; then
    ui_flow=1
  fi
  emit FR3826_DOC_UI_FLOW "$ui_flow"
  expect FR3826_DOC_UI_FLOW "$ui_flow" 1 || failed=1

  if [ "$(has "$cases" '#3826')" -ge 1 ] && [ "$(has "$cases" '开始审核')" -ge 1 ] && \
     [ "$(has "$cases" '审核对话框')" -ge 1 ] && [ "$(has "$cases" '拒绝')" -ge 1 ] && \
     [ "$(has "$cases" '通过')" -ge 1 ] && [ "$(has "$cases" '驳回')" -ge 1 ] && \
     [ "$(has "$cases" '确认驳回')" -ge 1 ] && [ "$(has "$cases" '取消只关闭驳回框')" -ge 1 ]; then
    cases_flow=1
  fi
  emit FR3826_DOC_CASES_FLOW "$cases_flow"
  expect FR3826_DOC_CASES_FLOW "$cases_flow" 1 || failed=1

  if [ "$(has "$ui" 'SysPermUserUpdate')" -ge 1 ] && [ "$(has "$ui" '审核历史')" -ge 1 ] && \
     [ "$(has "$ui" '审计留痕不变')" -ge 1 ] && \
     [ "$(has "$cases" 'SysPermUserUpdate')" -ge 1 ] && [ "$(has "$cases" '审核历史')" -ge 1 ] && \
     [ "$(has "$cases" '审计留痕不变')" -ge 1 ]; then
    scope_kept=1
  fi
  emit FR3826_DOC_SCOPE_KEPT "$scope_kept"
  expect FR3826_DOC_SCOPE_KEPT "$scope_kept" 1 || failed=1

  emit R4_EXIT "$failed"
  expect R4_EXIT "$failed" 0 || true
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
