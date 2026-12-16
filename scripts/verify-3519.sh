#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3519.sh — evidence runner for #3519
#   顾客上传身份证/人脸核验后，后台审核页面及用户详细信息页身份信息显示不全
#
# 用法：bash scripts/verify-3519.sh <r1|r2|r3|r4|r5|r6>
#   r1  docs/evidence/3519/R1-approve-complete.txt   （后端完整实名口径 + approve/快照）
#   r2  docs/evidence/3519/R2-history-fallback.txt   （历史详情快照缺字段回退）
#   r3  docs/evidence/3519/R3-approve-modal.txt      （审核弹窗真实 DOM）
#   r4  docs/evidence/3519/R4-userdetail-edit.txt    （用户详情补录真实 DOM）
#   r5  docs/evidence/3519/R5-docs.txt               （三份文档锚点）
#   r6  docs/evidence/3519/R6-wiring.txt             （node 测试 + ESLint + PC 构建）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 重命令（go test / Chromium+esbuild / node --test / vite build / eslint）经
#     ~/.config/opencode/scripts/heavy-run.sh（host 锁只覆盖命令本身）。
#   * Chromium 缺失 → exit 2（基础设施错误），不得当 PASS。
#   * go 用例日志用 go-test-guard.sh 判定「真的跑过」。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="aca8759e415a59b3fbb690ac8bae1b563962f05e"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# #2918：零用例守卫
. "$SCRIPT_DIR/go-test-guard.sh"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3519
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-approve-complete.txt" ;;
  r2) OUT="$OUT_DIR/R2-history-fallback.txt" ;;
  r3) OUT="$OUT_DIR/R3-approve-modal.txt" ;;
  r4) OUT="$OUT_DIR/R4-userdetail-edit.txt" ;;
  r5) OUT="$OUT_DIR/R5-docs.txt" ;;
  r6) OUT="$OUT_DIR/R6-wiring.txt" ;;
esac

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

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

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
PLANT_MODALS_ABS="$REPO/frontend-pc/src/components/__plant_3519_modals.jsx"
PLANT_PAGE_ABS="$REPO/frontend-pc/src/pages/System/__plant_3519_user.jsx"
cleanup() {
  rm -rf "$WORK"
  rm -f "$PLANT_MODALS_ABS" "$PLANT_PAGE_ABS"
}
trap cleanup EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

dirty_flag() {
  if [ -z "$(git status --porcelain --untracked-files=no -- . ":(exclude)docs/evidence/$ISSUE" 2>/dev/null)" ]; then
    printf 'false\n'
  else
    printf 'true\n'
  fi
}

prov() {
  local sha short
  sha="$(git rev-parse "${FIX_REF:-HEAD}")" || return 2
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(dirty_flag)"
}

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
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$actual" "$actual" "$expected"
  return 1
}

go_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3519}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3519}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

GO_TEST_RC=0
GO_TEST_PASSED=0

go_test_cases() {
  local log="$1" run_re="$2" label="$3" rc passed
  ( cd "$REPO/backend" && heavy go test ./handlers -run "$run_re" -v -count=1 -timeout 15m ) > "$log" 2>&1
  rc=$?
  if ! gtg_verify_log "$log" "$label" >> "$log" 2>&1; then
    rc=1
  fi
  passed="$(grep -cE '^--- PASS: ' "$log" 2>/dev/null || true)"
  case "${passed:-}" in ''|*[!0-9]*) passed=0 ;; esac
  printf 'GO_TEST_EXIT=%s\n' "$rc" >> "$log"
  printf 'GO_TEST_PASSED_TOPLEVEL=%s\n' "$passed" >> "$log"
  GO_TEST_RC="$rc"
  GO_TEST_PASSED="$passed"
}

run_backend_row() {
  local label="$1" run_re="$2" cases_token="$3" expected_cases="$4"
  shift 4
  local log="$WORK/$label.log" token failed=0

  go_test_cases "$log" "$run_re" "verify-3519 $label"
  grep -E '^(GO_TEST_EXIT|GO_TEST_PASSED_TOPLEVEL|TESTS_EXECUTED|TESTS_PASSED|TESTS_SKIPPED)=' "$log" || true
  if [ "$GO_TEST_RC" != "0" ]; then
    printf '# --- go test %s FAILED (exit=%s) ---\n' "$label" "$GO_TEST_RC"
    grep -E '^(--- FAIL|    --- FAIL|FAIL|ok )' "$log" | head -40 || true
    failed=1
  fi

  for token in "$@"; do
    emit "$token" "$(token_of "$log" "$token" 0)"
    expect "$token" "$(token_of "$log" "$token" 0)" 1 || failed=1
  done
  emit "$cases_token" "$GO_TEST_PASSED"
  expect "$cases_token" "$GO_TEST_PASSED" "$expected_cases" || failed=1
  return "$failed"
}

run_harness() {
  local harness_mode="$1"; shift
  local measure_file="$WORK/$harness_mode.json"
  local log="$WORK/$harness_mode.log"
  local rc token failed=0 node_bin

  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }

  VERIFY_OUT="$measure_file" heavy "$node_bin" scripts/verify-3519.mjs "$harness_mode" > "$log" 2>&1
  rc=$?
  printf '# --- node scripts/verify-3519.mjs %s (exit=%s) ---\n' "$harness_mode" "$rc"
  grep -E '^(HARNESS_OK|R[34]_[A-Z0-9_]+=|CHROMIUM_NOT_FOUND|HARNESS_FAILED)' "$log" || true
  if [ "$rc" = "2" ] || grep -q 'CHROMIUM_NOT_FOUND' "$log"; then
    echo "ERROR: Chromium unavailable (exit 2)" >&2
    exit 2
  fi

  for token in "$@"; do
    emit "$token" "$(measure "$measure_file" "$token")"
  done
  [ "$rc" = "0" ] || failed=1
  for token in "$@"; do
    case "$token" in
      R3_RENDER_ERRORS|R4_RENDER_ERRORS) expect "$token" "$(measure "$measure_file" "$token")" 0 || failed=1 ;;
      *) expect "$token" "$(measure "$measure_file" "$token")" 1 || failed=1 ;;
    esac
  done
  return "$failed"
}

run_r5() {
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md"
  local failed=0
  local queue_ep hist_ep post_ep queue_sem hist_fb approve_sem
  local sec_review sec_user module2 review_sem user_row user_complete_row
  local flow_start flow_end flow_rule detail_rule api_complete=0 api_hist=0 ui_review=0 ui_user=0 cases_rule=0

  find_line() { # file from literal
    awk -v from="${2:-1}" -v lit="$3" 'NR>=from && index($0, lit){print NR; exit}' "$1"
  }
  has() { grep -cF -- "$2" "$1" 2>/dev/null || true; }

  queue_ep="$(find_line "$api" 1 '**接口**: `GET /api/admin/face-review/queue`')"
  hist_ep="$(find_line "$api" 1 '**接口**: `GET /api/admin/face-review/history`')"
  post_ep="$(find_line "$api" 1 '**接口**: `POST /api/admin/face-review/:batchId`')"
  queue_sem="$(find_line "$api" 1 '**字段口径（#3519）**')"
  hist_fb="$(find_line "$api" 1 '> 快照缺字段回退（#3519）')"
  approve_sem="$(find_line "$api" 1 '- **完整实名口径（#3519）**')"

  if [ -n "$queue_ep" ] && [ -n "$hist_ep" ] && [ -n "$post_ep" ] && \
     [ -n "$queue_sem" ] && [ -n "$hist_fb" ] && [ -n "$approve_sem" ] && \
     [ "$queue_sem" -gt "$queue_ep" ] && [ "$queue_sem" -lt "$hist_ep" ] && \
     [ "$approve_sem" -gt "$post_ep" ] && \
     [ "$(has "$api" '`id_info_collected=true` 当且仅当该用户 5 项实名信息')" -ge 1 ] && \
     [ "$(has "$api" 'id_info_collected=false')" -ge 1 ] && \
     [ "$(has "$api" '未采录（含仅姓名+证号半采录）必须携带 5 项并落库')" -ge 1 ]; then
    api_complete=1
  fi
  printf '# api.md complete semantics: queue_ep=%s queue_sem=%s hist_ep=%s post_ep=%s approve_sem=%s\n' \
    "${queue_ep:--}" "${queue_sem:--}" "${hist_ep:--}" "${post_ep:--}" "${approve_sem:--}"
  emit R5_API_COMPLETE_SEMANTICS "$api_complete"
  expect R5_API_COMPLETE_SEMANTICS "$api_complete" 1 || failed=1

  if [ -n "$hist_ep" ] && [ -n "$post_ep" ] && [ -n "$hist_fb" ] && \
     [ "$hist_fb" -gt "$hist_ep" ] && [ "$hist_fb" -lt "$post_ep" ] && \
     [ "$(has "$api" '快照为空时回退 `users` 当前值')" -ge 1 ] && \
     [ "$(has "$api" '快照已有值永远优先')" -ge 1 ] && \
     [ "$(has "$api" '仅展示不回写 `audit_logs`')" -ge 1 ]; then
    api_hist=1
  fi
  printf '# api.md history fallback: hist_ep=%s fallback=%s post_ep=%s\n' \
    "${hist_ep:--}" "${hist_fb:--}" "${post_ep:--}"
  emit R5_API_HISTORY_FALLBACK "$api_hist"
  expect R5_API_HISTORY_FALLBACK "$api_hist" 1 || failed=1

  sec_review="$(find_line "$ui" 1 '#### 2.6.2c PC 实名审核队列页')"
  sec_user="$(find_line "$ui" 1 '#### 2.6.2c1 PC 用户详情对话框实名核身区块')"
  module2="$(find_line "$ui" 1 '##### 模块 2：人脸信息采集')"
  review_sem="$(find_line "$ui" 1 '**待确认姓名（#3519）**')"
  if [ -n "$sec_review" ] && [ -n "$sec_user" ] && [ -n "$review_sem" ] && \
     [ "$review_sem" -gt "$sec_review" ] && [ "$review_sem" -lt "$sec_user" ] && \
     [ "$(has "$ui" '已采录 = 库内 5 项实名完整时走只读摘要')" -ge 1 ] && \
     [ "$(has "$ui" '未采录/半采录（仅姓名+证号或任一缺项）')" -ge 1 ] && \
     [ "$(has "$ui" '录入完整 5 项实名')" -ge 1 ]; then
    ui_review=1
  fi
  printf '# ui.md review modal complete: section=%s sem=%s next=%s\n' \
    "${sec_review:--}" "${review_sem:--}" "${sec_user:--}"
  emit R5_UI_REVIEW_MODAL_COMPLETE "$ui_review"
  expect R5_UI_REVIEW_MODAL_COMPLETE "$ui_review" 1 || failed=1

  user_row="$(find_line "$ui" 1 '| 已核身·待补全 |')"
  user_complete_row="$(find_line "$ui" 1 '| 已核身·完整 |')"
  if [ -n "$sec_user" ] && [ -n "$module2" ] && [ -n "$user_row" ] && [ -n "$user_complete_row" ] && \
     [ "$user_row" -gt "$sec_user" ] && [ "$user_row" -lt "$module2" ] && \
     [ "$user_complete_row" -gt "$sec_user" ] && [ "$user_complete_row" -lt "$module2" ] && \
     [ "$(has "$ui" '姓名/证号锁定只读')" -ge 1 ] && \
     [ "$(has "$ui" '有效期/签发机关/住址可编辑')" -ge 1 ] && \
     [ "$(has "$ui" '「保存」补录 3 项')" -ge 1 ] && \
     [ "$(has "$ui" '无保存按钮')" -ge 1 ]; then
    ui_user=1
  fi
  printf '# ui.md userdetail editable: section=%s row=%s complete_row=%s module2=%s\n' \
    "${sec_user:--}" "${user_row:--}" "${user_complete_row:--}" "${module2:--}"
  emit R5_UI_USERDETAIL_EDITABLE "$ui_user"
  expect R5_UI_USERDETAIL_EDITABLE "$ui_user" 1 || failed=1

  flow_start="$(find_line "$cases" 1 '**人工审核流程**')"
  flow_end="$(find_line "$cases" "$((flow_start + 1))" '**客户（商户）需完成的外部配置**')"
  flow_rule="$(find_line "$cases" "${flow_start:-1}" '仅姓名+身份证号视为未采录')"
  detail_rule="$(find_line "$cases" 1 '已核身缺字段可补录 3 项')"
  if [ -n "$flow_start" ] && [ -n "$flow_end" ] && [ -n "$flow_rule" ] && [ -n "$detail_rule" ] && \
     [ "$flow_rule" -gt "$flow_start" ] && [ "$flow_rule" -lt "$flow_end" ] && \
     [ "$(has "$cases" '补齐后历史快照展示回退补齐')" -ge 1 ]; then
    cases_rule=1
  fi
  printf '# cases/id-photos.md partial reentry: flow=%s rule=%s end=%s detail_rule=%s\n' \
    "${flow_start:--}" "${flow_rule:--}" "${flow_end:--}" "${detail_rule:--}"
  emit R5_CASES_PARTIAL_REENTRY "$cases_rule"
  expect R5_CASES_PARTIAL_REENTRY "$cases_rule" 1 || failed=1

  return "$failed"
}

run_r6() {
  local node_bin token_file="$WORK/tokens.txt" log="$WORK/r6.log" failed=0
  local rc token undef build_rc passed
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  : > "$token_file"

  VERIFY_TOKEN_FILE="$token_file" heavy "$node_bin" --test --test-reporter=tap \
    frontend-pc/tests/idCardInfo-3519.test.mjs > "$log" 2>&1
  rc=$?
  printf '# --- node --test frontend-pc/tests/idCardInfo-3519.test.mjs (exit=%s) ---\n' "$rc"
  grep -E '^(not ok|# (tests|pass|fail))' "$log" | tail -6 || true
  passed="$(sed -n 's/^# pass \([0-9][0-9]*\)$/\1/p' "$log" | tail -n 1)"
  passed="${passed:-0}"
  [ "$rc" = "0" ] || failed=1
  emit R6_NODE_TESTS_PASSED "$passed"
  expect R6_NODE_TESTS_PASSED "$passed" 6 || failed=1

  for token in R6_NEG_PARTIAL_NOT_COMPLETE R6_NEG_VERIFIED_INCOMPLETE_NOT_READONLY R6_SOURCE_HELPER_WIRED; do
    emit "$token" "$(token_of "$token_file" "$token" 0)"
    expect "$token" "$(token_of "$token_file" "$token" 0)" 1 || failed=1
  done

  local lint_files=(src/utils/idCardInfo.js src/pages/System/UserManagement.jsx)
  local eslint_json="$WORK/eslint.json"
  ( cd frontend-pc && heavy "$node_bin" node_modules/eslint/bin/eslint.js "${lint_files[@]}" --format json ) \
    > "$eslint_json" 2> "$WORK/eslint.err"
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
  printf '# eslint files=%s no-undef=%s\n' "${#lint_files[@]}" "$undef"
  tail -n 10 "$WORK/eslint.err" || true
  emit R6_ESLINT_NO_UNDEF "$undef"
  expect R6_ESLINT_NO_UNDEF "$undef" 0 || failed=1

  local build_log="$WORK/build.log"
  ( cd frontend-pc && heavy "$node_bin" node_modules/vite/bin/vite.js build ) > "$build_log" 2>&1
  build_rc=$?
  printf '# --- cd frontend-pc && npm run build (exit=%s) ---\n' "$build_rc"
  tail -n 12 "$build_log"
  emit R6_PC_BUILD_EXIT "$build_rc"
  expect R6_PC_BUILD_EXIT "$build_rc" 0 || failed=1

  return "$failed"
}

run_body() {
  if ! prov; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
    printf 'ERROR=provenance_failed\n'
    verify_lib_result fail
    return 2
  fi
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
  case "$MODE" in
    r1)
      go_env
      run_backend_row r1 \
        '^(TestFaceReview_3519_QueuePartialNotCollected|TestFaceReview_3519_PartialApproveRequiresFiveFields|TestFaceReview_3519_PartialApproveWritesAllFiveAndSnapshot|TestFaceReview_3519_CompleteStillProtected)$' \
        R1_CASES_PASSED 4 \
        R1_QUEUE_PARTIAL_NOT_COLLECTED R1_QUEUE_COMPLETE_COLLECTED \
        R1_APPROVE_PARTIAL_MISSING_FIELDS_400 R1_APPROVE_PARTIAL_WRITES_ALL5 \
        R1_SNAPSHOT_HAS_ALL5 R1_COMPLETE_NO_OVERWRITE || return $? ;;
    r2)
      go_env
      run_backend_row r2 \
        '^(TestFaceReviewHistory_3519_FallbackMissingSnapshotFields|TestFaceReviewHistory_3519_SnapshotWinsOverCurrent)$' \
        R2_CASES_PASSED 2 \
        R2_FALLBACK_EXPIRE R2_FALLBACK_AUTHORITY R2_FALLBACK_ADDRESS \
        R2_FALLBACK_MASKED R2_SNAPSHOT_WINS || return $? ;;
    r3)
      run_harness approve R3_PARTIAL_FIVE_INPUTS R3_PARTIAL_SUBMIT_DISABLED \
        R3_PARTIAL_PAYLOAD_ALL5 R3_COMPLETE_SUMMARY_ALL5 R3_RENDER_ERRORS \
        R3_PLANT_FORCE_COLLECTED_RED || return $? ;;
    r4)
      run_harness userdetail R4_PARTIAL_FIELDS_EDITABLE R4_PARTIAL_IDENTITY_LOCKED \
        R4_PARTIAL_SAVE_VISIBLE R4_PARTIAL_TAG_SHOWN R4_SAVE_PUT_HAS_METADATA \
        R4_COMPLETE_READONLY R4_RENDER_ERRORS R4_PLANT_OLD_READONLY_RED || return $? ;;
    r5) run_r5 || return $? ;;
    r6) run_r6 || return $? ;;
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
