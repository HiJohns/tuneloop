#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3298.sh — evidence runner for #3298
#   实名认证人工审核：员工必须确认「姓名与身份证一致」（当前无显式核对步骤）
#
# 用法：bash scripts/verify-3298.sh <r1|r2|r3|r4|r5|r6|r7>
#   r1  docs/evidence/3298/R1-approve-confirm.txt
#       approve 确认门（已采录/未采录/缺/false/true）+ 审计结论/时间
#       + second_doc 不变（#3162 基线：类型已退役，该批次仍可在不带姓名确认下通过）
#   r2  docs/evidence/3298/R2-reject-code.txt
#       reject 结构化类型（缺/非法 → 400）+ 生成文案 + 通知 + 审计码
#   r3  docs/evidence/3298/R3-history.txt
#       历史字段（name_checked/name_checked_at/name_consistency/reject_code）+ 过滤 + 旧记录
#   r4  docs/evidence/3298/R4-approve-modal.txt
#       通过弹窗真实 DOM（证件照对照 / 默认未勾选 / 未勾选禁用 / 载荷确认字段
#       / second_doc 只复核证件照且无确认勾选）+ 植入负例
#   r5  docs/evidence/3298/R5-reject-modal.txt
#       驳回弹窗真实 DOM（5 类选项 / 缺类型或缺原因禁用 / 载荷）+ 植入负例
#   r6  docs/evidence/3298/R6-wiring.txt
#       页面接线 + 码表一致性 + 确认态唯一来源 + ESLint/构建（static，D4 豁免）
#   r7  docs/evidence/3298/R7-docs.txt
#       三份文档锚点（api 合同/400 语义、ui 交互、cases 审核用例）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 每个模式自己写 `docs/evidence/3298/...txt`，调用方不需要重定向。
#   * 重命令（go test / Chromium+esbuild / node --test / vite build / eslint）经
#     ~/.config/opencode/scripts/heavy-run.sh（host 锁只覆盖命令本身）。
#   * Chromium 缺失 → exit 2（基础设施错误），不得当 PASS；测量缺失一律 emit `-`
#     （fail-closed：合同对账只会判 MISS，不会把缺失当绿）。
#   * go 用例日志用 go-test-guard.sh 判定「真的跑过」（死选择器/全 skip 不得判绿）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="0c7e33f48c8c419521086228aa4f6e29f67368c1"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# #2918：零用例守卫
. "$SCRIPT_DIR/go-test-guard.sh"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7) ;;
  *)
    sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3298
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-approve-confirm.txt" ;;
  r2) OUT="$OUT_DIR/R2-reject-code.txt" ;;
  r3) OUT="$OUT_DIR/R3-history.txt" ;;
  r4) OUT="$OUT_DIR/R4-approve-modal.txt" ;;
  r5) OUT="$OUT_DIR/R5-reject-modal.txt" ;;
  r6) OUT="$OUT_DIR/R6-wiring.txt" ;;
  r7) OUT="$OUT_DIR/R7-docs.txt" ;;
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

# Node 22（AGENTS.md 口径）；缺失 → 基础设施错误。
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
PLANT_ABS="$REPO/frontend-pc/src/components/__plant_3298_modals.jsx"
cleanup() {
  rm -rf "$WORK"
  rm -f "$PLANT_ABS"
}
trap cleanup EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# 证据产物自身（docs/evidence/<issue>/）不计入 dirty：它们由本脚本生成/覆盖，
# 其余 tracked 改动才算「树不干净」（与 scripts/verify-3042.sh 同口径）。
dirty_flag() {
  if [ -z "$(git status --porcelain --untracked-files=no -- . ":(exclude)docs/evidence/$ISSUE" 2>/dev/null)" ]; then
    printf 'false\n'
  else
    printf 'true\n'
  fi
}

# prov — 首行 provenance（build/commit/dirty），commit 固定为 FIX_REF。
prov() {
  local sha short
  sha="$(git rev-parse "${FIX_REF:-HEAD}")" || return 2
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(dirty_flag)"
}

# token_of <log> <NAME> [default] — 从日志取 NAME=<int>（取最后一条）
token_of() {
  local log="$1" name="$2" def="${3:--}" val
  val="$(grep -hoE "(^|[^A-Za-z0-9_])$name=[0-9]+" "$log" 2>/dev/null | grep -oE "$name=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s' "${val:-$def}"
}

# measure <json> <TOKEN> — 从 harness JSON 取整数测量值；缺失/非法一律 `-`（fail-closed）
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

# expect <TOKEN> <value> <expected> — 逐行比对，输出可比对的判定行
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
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3298}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3298}"
  export GIN_MODE=release
  # /tmp 是 tmpfs（可用 <1GB），ld 链接会 ENOSPC → 构建临时目录与缓存放 $HOME/.cache。
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

GO_TEST_RC=0
GO_TEST_PASSED=0

# go_test_cases <log> <run-regex> <label> — 跑定向用例 + 零用例守卫（结果写入 log 与全局变量）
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

# run_backend_row <label> <run-regex> <cases-token> <token...>
# 每个 token 的合同期望都是 1（取值必须为 1 才算通过）。
run_backend_row() {
  local label="$1" run_re="$2" cases_token="$3"
  shift 3
  local log="$WORK/$label.log" token failed=0

  go_test_cases "$log" "$run_re" "verify-3298 $label"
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
  expect "$cases_token" "$GO_TEST_PASSED" 2 || failed=1
  return "$failed"
}

# run_harness <approve|reject> <token...>
run_harness() {
  local harness_mode="$1"; shift
  local measure_file="$WORK/$harness_mode.json"
  local log="$WORK/$harness_mode.log"
  local rc token failed=0 node_bin expected

  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }

  VERIFY_OUT="$measure_file" heavy "$node_bin" scripts/verify-3298.mjs "$harness_mode" > "$log" 2>&1
  rc=$?
  printf '# --- node scripts/verify-3298.mjs %s (exit=%s) ---\n' "$harness_mode" "$rc"
  grep -E '^(HARNESS_OK|R[45]_[A-Z0-9_]+=|CHROMIUM_NOT_FOUND|HARNESS_FAILED)' "$log" || true

  for token in "$@"; do
    emit "$token" "$(measure "$measure_file" "$token")"
  done

  [ "$rc" = "0" ] || failed=1
  for token in "$@"; do
    expected=1
    case "$token" in
      R4_PHOTO_IMAGES) expected=2 ;;
      R4_RENDER_ERRORS|R5_RENDER_ERRORS) expected=0 ;;
      R5_CODE_OPTIONS) expected=5 ;;
    esac
    expect "$token" "$(measure "$measure_file" "$token")" "$expected" || failed=1
  done
  return "$failed"
}

# ---------------------------------------------------------------------------
# r3：历史取值行（HITS=1 / MISS=0）在「必为 1」的 token 之外单独断言
# ---------------------------------------------------------------------------
run_r3() {
  local failed=0 hits miss
  run_backend_row r3 \
    '^(TestFaceReviewNameCheck_HistoryFields_3298|TestFaceReviewNameCheck_HistoryRejectCodeFilter_3298)$' \
    R3_CASES_PASSED \
    R3_HISTORY_NAME_CHECKED_TRUE R3_HISTORY_NAME_CHECKED_AT_SET R3_HISTORY_CONSISTENCY_MATCHED \
    R3_HISTORY_REJECT_CODE_MATCH R3_LEGACY_NO_NAME_CHECK || failed=1

  hits="$(token_of "$WORK/r3.log" R3_HISTORY_FILTER_HITS -)"
  miss="$(token_of "$WORK/r3.log" R3_HISTORY_FILTER_MISS -)"
  emit R3_HISTORY_FILTER_HITS "$hits"
  emit R3_HISTORY_FILTER_MISS "$miss"
  printf 'EXPECT:R3_HISTORY_FILTER_HITS=1 actual=%s\n' "$hits"
  printf 'EXPECT:R3_HISTORY_FILTER_MISS=0 actual=%s\n' "$miss"
  [ "$hits" = "1" ] || failed=1
  [ "$miss" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# r6：页面接线 + 码表一致性 + 确认态唯一来源 + ESLint/构建（static，D4 豁免）
# ---------------------------------------------------------------------------
run_r6() {
  local node_bin token_file="$WORK/tokens.txt" log="$WORK/check.log" failed=0
  local pass_cases=0 rc token undef build_rc
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  : > "$token_file"

  # 两个用例文件分别执行 → R6_CASES_PASSED = 通过文件数（=2）
  for test_file in tests/faceReviewCheck-3298.test.mjs tests/faceReviewWiring-3298.test.mjs; do
    ( cd frontend-pc && VERIFY_TOKEN_FILE="$token_file" heavy "$node_bin" --test "$test_file" ) >> "$log" 2>&1
    rc=$?
    printf '# --- node --test frontend-pc/%s (exit=%s) ---\n' "$test_file" "$rc"
    grep -E '^(not ok|# (tests|pass|fail))\b' "$log" | tail -6 || true
    if [ "$rc" = "0" ]; then
      pass_cases=$((pass_cases + 1))
    else
      failed=1
    fi
  done

  for token in R6_PAGE_USES_UTIL R6_CONFIRM_ONLY_FROM_CHECKBOX R6_CODES_MATCH_BACKEND \
               R6_NEG_CONFIRM_GATE_RED R6_NEG_CODE_PARITY_RED; do
    emit "$token" "$(token_of "$token_file" "$token" 0)"
    expect "$token" "$(token_of "$token_file" "$token" 0)" 1 || failed=1
  done
  emit R6_CASES_PASSED "$pass_cases"
  expect R6_CASES_PASSED "$pass_cases" 2 || failed=1

  # 定向 ESLint（三文件）→ no-undef 计数
  local lint_files=(src/pages/admin/face-review/index.jsx src/components/FaceReviewModals.jsx src/utils/faceReviewCheck.js)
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

  # PC 构建（vite build）
  local build_log="$WORK/build.log"
  ( cd frontend-pc && heavy "$node_bin" node_modules/vite/bin/vite.js build ) > "$build_log" 2>&1
  build_rc=$?
  printf '# --- cd frontend-pc && npm run build (exit=%s) ---\n' "$build_rc"
  tail -n 12 "$build_log"
  emit R6_PC_BUILD_EXIT "$build_rc"
  expect R6_PC_BUILD_EXIT "$build_rc" 0 || failed=1

  return "$failed"
}

# ---------------------------------------------------------------------------
# r7：三份文档锚点（静态计数 + api.md 段落顺序）
# ---------------------------------------------------------------------------
anchor() { # <file> <literal> → 命中行数（缺失为 0）
  local n
  n="$(grep -cF -- "$2" "$1" 2>/dev/null || true)"
  case "${n:-}" in ''|*[!0-9]*) n=0 ;; esac
  printf '%s' "$n"
}

run_r7() {
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md"
  local failed=0 approve_row confirm_line history_line ordering=0 codes_hit=0 ui_codes=0
  local api_confirm api_code api_history ui_confirm ui_code cases_control code

  # api.md：字段行 + 400 文案 + 段落顺序（approve 请求表 → 确认段 → 历史段）
  approve_row="$(grep -nF -- '| `action` | string | ✅ | `approve` / `reject` |' "$api" | head -1 | cut -d: -f1)"
  confirm_line="$(grep -nF -- '**姓名一致性确认（#3298，强制）**' "$api" | head -1 | cut -d: -f1)"
  history_line="$(grep -nF -- '**历史字段（#3298，可追溯）**' "$api" | head -1 | cut -d: -f1)"
  if [ -n "$approve_row" ] && [ -n "$confirm_line" ] && [ -n "$history_line" ] \
     && [ "$approve_row" -lt "$confirm_line" ] && [ "$confirm_line" -lt "$history_line" ]; then
    ordering=1
  fi
  printf '# api.md lines: approve_row=%s confirm=%s history=%s ordering=%s\n' \
    "${approve_row:--}" "${confirm_line:--}" "${history_line:--}" "$ordering"

  api_confirm=0
  if [ "$(anchor "$api" '| `name_matches_id_card` |')" -ge 1 ] \
     && [ "$(anchor "$api" 'name_matches_id_card must be true')" -ge 1 ] \
     && [ "$ordering" = "1" ]; then
    api_confirm=1
  fi
  emit R7_API_CONFIRM_FIELD "$api_confirm"
  expect R7_API_CONFIRM_FIELD "$api_confirm" 1 || failed=1

  for code in name_mismatch id_photo_unclear selfie_mismatch id_expired other; do
    if [ "$(anchor "$api" "\`$code\`")" -ge 1 ]; then codes_hit=$((codes_hit + 1)); fi
  done
  api_code=0
  if [ "$(anchor "$api" '| `reject_code` | string |')" -ge 1 ] && [ "$codes_hit" -ge 5 ] \
     && [ "$(anchor "$api" 'reject_code is required for reject')" -ge 1 ]; then
    api_code=1
  fi
  printf '# api.md reject_code anchors=%s/5\n' "$codes_hit"
  emit R7_API_REJECT_CODE "$api_code"
  expect R7_API_REJECT_CODE "$api_code" 1 || failed=1

  api_history=0
  if [ "$(anchor "$api" '| `name_checked` |')" -ge 1 ] \
     && [ "$(anchor "$api" '| `name_checked_at` |')" -ge 1 ] \
     && [ "$(anchor "$api" '| `name_consistency` |')" -ge 1 ] \
     && [ "$(anchor "$api" '?reject_code=')" -ge 1 ]; then
    api_history=1
  fi
  emit R7_API_HISTORY_FIELDS "$api_history"
  expect R7_API_HISTORY_FIELDS "$api_history" 1 || failed=1

  ui_confirm=0
  if [ "$(anchor "$ui" '我已核对：身份证上的姓名与上方姓名一致')" -ge 1 ] \
     && [ "$(anchor "$ui" '默认不勾选')" -ge 1 ] \
     && [ "$(anchor "$ui" '证件照对照')" -ge 1 ] \
     && [ "$(anchor "$ui" '禁用')" -ge 1 ]; then
    ui_confirm=1
  fi
  emit R7_UI_CONFIRM_STEP "$ui_confirm"
  expect R7_UI_CONFIRM_STEP "$ui_confirm" 1 || failed=1

  for code in '姓名与身份证不一致' '身份证照片不清晰或不完整' '自拍与本人或证件照不符' '身份证已过期'; do
    if [ "$(anchor "$ui" "$code")" -ge 1 ]; then ui_codes=$((ui_codes + 1)); fi
  done
  ui_code=0
  if [ "$(anchor "$ui" '驳回类型')" -ge 1 ] && [ "$ui_codes" -ge 4 ]; then
    ui_code=1
  fi
  printf '# ui.md reject-code labels=%s/4\n' "$ui_codes"
  emit R7_UI_REJECT_CODE "$ui_code"
  expect R7_UI_REJECT_CODE "$ui_code" 1 || failed=1

  cases_control=0
  if [ "$(anchor "$cases" '姓名一致确认勾选框')" -ge 1 ] \
     && [ "$(anchor "$cases" 'name_matches_id_card')" -ge 1 ] \
     && [ "$(anchor "$cases" 'reject_code')" -ge 1 ]; then
    cases_control=1
  fi
  emit R7_CASES_CONFIRM_CONTROL "$cases_control"
  expect R7_CASES_CONFIRM_CONTROL "$cases_control" 1 || failed=1

  return "$failed"
}

# ---------------------------------------------------------------------------
# main：先落盘 artifact 本体（含 provenance），再按合同对账追加 RESULT 行。
# ---------------------------------------------------------------------------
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
        '^(TestFaceReviewNameCheck_ApproveRequiresConfirm_3298|TestFaceReviewNameCheck_SecondDocNoConfirm_3298)$' \
        R1_CASES_PASSED \
        R1_MISSING_CONFIRM_COLLECTED_400 R1_MISSING_CONFIRM_UNCOLLECTED_400 R1_FALSE_CONFIRM_400 \
        R1_CONFIRMED_APPROVED R1_AUDIT_NAME_CONSISTENCY_MATCHED R1_AUDIT_NAME_CHECKED_AT_SET \
        R1_BATCH_REVIEWED_BY_SET R1_SECOND_DOC_UNCHANGED || return $? ;;
    r2)
      go_env
      run_backend_row r2 \
        '^(TestFaceReviewNameCheck_RejectCodeRequired_3298|TestFaceReviewNameCheck_RejectStructuredReason_3298)$' \
        R2_CASES_PASSED \
        R2_MISSING_CODE_400 R2_INVALID_CODE_400 R2_NAME_MISMATCH_REJECTED R2_REASON_HAS_LABEL \
        R2_REASON_HAS_GUIDANCE R2_NOTIFY_HAS_GUIDANCE R2_AUDIT_REJECT_CODE R2_NOTIFY_TITLE_KEPT || return $? ;;
    r3)
      go_env
      run_r3 || return $? ;;
    r4)
      run_harness approve R4_PHOTO_IMAGES R4_NAME_SHOWN R4_CHECKBOX_DEFAULT_UNCHECKED \
        R4_OK_DISABLED_UNCHECKED R4_OK_ENABLED_AFTER_CHECK R4_PAYLOAD_NAME_MATCHES_TRUE \
        R4_COLLECTED_BRANCH_CONFIRM R4_SECOND_DOC_NO_CONFIRM R4_RENDER_ERRORS R4_PLANT_DISABLE_RED || return $? ;;
    r5)
      run_harness reject R5_CODE_OPTIONS R5_OK_DISABLED_WITHOUT_CODE R5_OK_DISABLED_WITHOUT_REASON \
        R5_PAYLOAD_CODE_IS_NAME_MISMATCH R5_RENDER_ERRORS R5_PLANT_CODE_GATE_RED || return $? ;;
    r6) run_r6 || return $? ;;
    r7) run_r7 || return $? ;;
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
