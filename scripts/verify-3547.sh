#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3547.sh — evidence runner for #3547
#   实名审核驳回原因仅在「其他（见审核备注）」时必填；标准 4 类 reason 选填，
#   标准 4 类顾客可见文案不追加审核备注后缀（可选备注留审计快照 reject_note）。
#
# 用法：bash scripts/verify-3547.sh <r1|r2|r3|r4> [<row> ...]
#   r1 docs/evidence/3547/R1-backend-reason.txt   后端校验/文案/通知/审计（Go 定向用例 + 真实 PG）
#   r2 docs/evidence/3547/R2-reject-modal.txt     PC 驳回弹窗真实 DOM（标准类型空原因提交 / other 禁用+提示）
#   r3 docs/evidence/3547/R3-frontend-wiring.txt  前端纯函数 node --test + 注入负例 + 定向 ESLint + PC 构建
#   r4 docs/evidence/3547/R4-docs.txt             三份文档锚点静态计数
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL（verify_lib_finish
#     对账；token 的唯一源是 docs/evidence/3547/plan.md 的 ## Evidence Contract）。
#   * 重命令（go test / Chromium+esbuild / node --test / ESLint / vite build）经
#     ~/.config/opencode/scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * go 用例日志经 scripts/go-test-guard.sh 判定确实执行用例（零用例判红）。
#   * Chromium 缺失 → exit 2（基础设施错误，不得当 PASS）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-4]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3547.sh <r1|r2|r3|r4> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3547.sh <r1|r2|r3|r4> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3547
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# Go 测试环境（fresh worktree 无 backend/.env；测试库显式；临时目录在 home 盘避免 /tmp 配额）。
export PATH="/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3547}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3547}"
export GIN_MODE=release
BUILD_ROOT="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
mkdir -p "$BUILD_ROOT/tmp"
export TMPDIR="$BUILD_ROOT/tmp"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"

# 证据产物自身（docs/evidence/<issue>/）与 tmp 不计入 dirty。
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }

token_of() { # <file> <NAME> [default]
  local file="$1" name="$2" def="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$def}"
}

measure() { # <json> <TOKEN> → 整数值，缺失/非法一律 '-'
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

R1_TOKENS=(
  R1_STD_EMPTY_REASON_200 R1_STD_TEXT_NO_NOTE R1_STD_NOTIFY_NO_NOTE
  R1_STD_AUDIT_CODE R1_STD_NOTE_NOT_VISIBLE R1_STD_AUDIT_NOTE_KEPT
  R1_OTHER_EMPTY_REASON_400 R1_OTHER_BLANK_REASON_400 R1_OTHER_WITH_REASON_200
  R1_OTHER_TEXT_WITH_NOTE R1_OTHER_BATCH_PENDING_ON_400 R1_CODE_BEFORE_REASON
)

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3547 R1：标准 4 类空 reason 接受且文案/通知无审核备注后缀、备注留审计；other 缺/空白 reason 400；校验顺序 code 先于 other reason"
  local log="$WORK/go-r1.log" rc guard_rc=0 cases token
  ( cd "$REPO/backend" && heavy go test ./handlers -v -count=1 -timeout 15m -run '^(TestFaceReviewRejectReason_StandardNoReason_3547|TestFaceReviewRejectReason_StandardWithNote_3547|TestFaceReviewRejectReason_OtherRequired_3547|TestFaceReviewRejectReason_Order_3547|TestFaceReviewNameCheck_RejectCodeRequired_3298|TestFaceReviewNameCheck_RejectStructuredReason_3298|TestBindMigration2880_BusinessBranch|TestFaceReview_Reject|TestFaceReviewHistory_RejectAndActionFilter_2242)$' ) > "$log" 2>&1
  rc=$?
  if bash "$REPO/scripts/go-test-guard.sh" --log "$log" "verify-3547 r1" > "$WORK/guard.out" 2>&1; then
    cat "$WORK/guard.out"
  else
    cat "$WORK/guard.out"
    guard_rc=1
  fi
  grep -E '^(ok |FAIL|--- (PASS|FAIL): )' "$log" | tail -30 || true

  cases="$(grep -cE '^--- PASS: ' "$log" 2>/dev/null || true)"
  case "${cases:-}" in ''|*[!0-9]*) cases=0 ;; esac

  if [ "$rc" -ne 0 ] || [ "$guard_rc" -ne 0 ]; then
    tail -40 "$log" | sed 's/^/# go: /'
    for token in "${R1_TOKENS[@]}" R1_CASES_PASSED; do emit "$token" "-"; done
  else
    for token in "${R1_TOKENS[@]}"; do emit "$token" "$(token_of "$log" "$token" 0)"; done
    emit R1_CASES_PASSED "$cases"
  fi
  verify_lib_finish "$ISSUE"
}

R2_TOKENS=(
  R2_DOM_STD_SUBMIT_NO_REASON R2_DOM_STD_PAYLOAD_EMPTY_REASON
  R2_DOM_OTHER_DISABLED_NO_REASON R2_DOM_OTHER_HINT_VISIBLE
  R2_DOM_OTHER_ENABLED_WITH_REASON R2_DOM_OTHER_PAYLOAD
  R2_DOM_RENDER_ERRORS R2_DOM_PLANT_OTHER_GATE_RED
)

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3547 R2：PC 驳回弹窗真实 DOM——标准类型选中后无原因可提交（payload reason=''）；other 未填原因禁用+可见提示，填入后提交；植入副本负例可检出"
  local node_bin log="$WORK/r2.log" measure_file="$WORK/r2.json" rc token
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  VERIFY_OUT="$measure_file" heavy "$node_bin" scripts/verify-3547.mjs reject > "$log" 2>&1
  rc=$?
  printf '# --- node scripts/verify-3547.mjs reject (exit=%s) ---\n' "$rc"
  grep -E '^(HARNESS_OK|R2_[A-Z0-9_]+=|CHROMIUM_NOT_FOUND|HARNESS_FAILED)' "$log" || true
  if [ "$rc" = "2" ]; then
    echo "CHROMIUM_NOT_FOUND: chromium missing (infrastructure error, not PASS)"
    return 2
  fi
  if [ "$rc" -ne 0 ]; then
    tail -40 "$log" | sed 's/^/# dom: /'
    for token in "${R2_TOKENS[@]}"; do emit "$token" "-"; done
  else
    for token in "${R2_TOKENS[@]}"; do emit "$token" "$(measure "$measure_file" "$token")"; done
  fi
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3547 R3：前端纯函数真值表（标准 4 类空原因 ok / other 空原因拒绝）+ 旧 #3298 断言翻转 + 2 条注入负例 + 定向 ESLint + PC 构建"
  local node_bin token_file="$WORK/tokens.txt" log="$WORK/r3.log" failed=0 rc token
  local test_file undef build_rc
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  : > "$token_file"

  for test_file in tests/faceReviewCheck-3547.test.mjs tests/faceReviewCheck-3298.test.mjs; do
    ( cd "$REPO/frontend-pc" && VERIFY_TOKEN_FILE="$token_file" heavy "$node_bin" --test "$test_file" ) >> "$log" 2>&1
    rc=$?
    printf '# --- node --test frontend-pc/%s (exit=%s) ---\n' "$test_file" "$rc"
    grep -E '^(not ok|# (tests|pass|fail))\b' "$log" | tail -6 || true
    [ "$rc" = "0" ] || failed=1
  done

  if [ "$failed" -ne 0 ]; then
    tail -40 "$log" | sed 's/^/# node: /'
    for token in R3_STD_EMPTY_OK R3_OTHER_REQUIRED R3_LEGACY_3298_FLIP \
                 R3_NEG_STD_REQUIRED_RED R3_NEG_OTHER_OPTIONAL_RED; do
      emit "$token" "-"
    done
  else
    for token in R3_STD_EMPTY_OK R3_OTHER_REQUIRED R3_LEGACY_3298_FLIP \
                 R3_NEG_STD_REQUIRED_RED R3_NEG_OTHER_OPTIONAL_RED; do
      emit "$token" "$(token_of "$token_file" "$token" 0)"
    done
  fi

  local eslint_json="$WORK/eslint.json"
  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/eslint/bin/eslint.js \
      src/pages/admin/face-review/index.jsx src/components/FaceReviewModals.jsx src/utils/faceReviewCheck.js \
      --format json ) > "$eslint_json" 2> "$WORK/eslint.err"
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
  printf '# eslint files=3 no-undef=%s\n' "$undef"
  emit R3_ESLINT_NO_UNDEF "$undef"

  local build_log="$WORK/build.log"
  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/vite/bin/vite.js build ) > "$build_log" 2>&1
  build_rc=$?
  printf '# --- cd frontend-pc && vite build (exit=%s) ---\n' "$build_rc"
  tail -n 8 "$build_log" | sed 's/^/# build: /'
  emit R3_PC_BUILD_EXIT "$build_rc"
  verify_lib_finish "$ISSUE"
}

has_lit() { grep -Fq -- "$2" "$1" 2>/dev/null; }
line_of() { grep -nF -- "$2" "$1" 2>/dev/null | head -1 | cut -d: -f1; }

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3547 R4：三份文档锚点（api reason 选填/校验顺序/标准码无后缀 + reject_note；ui 仅 other 必填+提示；cases controls/gate/rule 同步）"
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md"
  local v=0

  local api_reason_line api_confirm_line api_logic_line api_history_line api_val_line
  api_reason_line="$(line_of "$api" '| `reason` | string | ❌ | 驳回原因（仅 `reject_code=other` 时必填；标准 4 类选填，空串接受） |')"
  api_confirm_line="$(line_of "$api" '**姓名一致性确认（#3298，强制）**:')"
  api_logic_line="$(line_of "$api" '标准 4 类文案恒为')"
  api_history_line="$(line_of "$api" '**历史字段（#3298，可追溯）**:')"
  api_val_line="$(line_of "$api" '**校验顺序（锁定，`#3547` 起）**：`reject_code`（reject）→ `other` 的 `reason`（reject）→ 批次存在性（404）')"

  v=0
  if [ -n "$api_reason_line" ] && ! has_lit "$api" '驳回原因（reject 时必填）'; then v=1; fi
  emit R4_API_REASON_OPTIONAL "$v"

  v=0
  if [ -n "$api_val_line" ] && [ -n "$api_confirm_line" ] && [ -n "$api_logic_line" ] \
     && [ "$api_val_line" -gt "$api_confirm_line" ] && [ "$api_val_line" -lt "$api_logic_line" ]; then v=1; fi
  emit R4_API_VALIDATION_ORDER "$v"

  v=0
  if has_lit "$api" '仅 `reject_code=other` 时追加 `（审核备注：<reason>）`（`#3547`：标准 4 类不展示「审核备注」后缀' \
     && has_lit "$api" 'audit_logs.details.reject_note' \
     && has_lit "$api" 'reject 快照新增可选 `reject_note`' \
     && [ -n "$api_logic_line" ] && [ -n "$api_history_line" ] \
     && [ "$api_logic_line" -lt "$api_history_line" ]; then v=1; fi
  emit R4_API_STD_NO_SUFFIX "$v"

  local ui_sec_line ui_other_line ui_next_line
  ui_sec_line="$(line_of "$ui" '#### 2.6.2c PC 实名审核队列页')"
  ui_other_line="$(line_of "$ui" '**仅选择「其他（见审核备注）」时驳回原因/审核备注必填**')"
  ui_next_line="$(line_of "$ui" '#### 2.6.2c1')"
  v=0
  if has_lit "$ui" '**仅选择「其他（见审核备注）」时驳回原因/审核备注必填**' \
     && has_lit "$ui" '选择「其他」时请填写驳回原因' \
     && has_lit "$ui" '标准 4 类不展示审核备注后缀，仅「其他」追加「（审核备注：<原因>）」' \
     && [ -n "$ui_sec_line" ] && [ -n "$ui_other_line" ] && [ -n "$ui_next_line" ] \
     && [ "$ui_other_line" -gt "$ui_sec_line" ] && [ "$ui_other_line" -lt "$ui_next_line" ]; then v=1; fi
  emit R4_UI_OTHER_REQUIRED "$v"

  local cases_action_line cases_gate_line cases_p04_line
  cases_action_line="$(line_of "$cases" 'action: 平台员工审核队列 — 根据身份证照填写实名信息（5 项）并通过/驳回（#1807 扩充）')"
  cases_gate_line="$(line_of "$cases" '仅 reject_code=other 时必填 reason（缺失/空白 → 40002）；标准 4 类 reason 选填（空串接受）')"
  cases_p04_line="$(line_of "$cases" '# P-04 身份证照片全流程管理')"
  v=0
  if has_lit "$cases" '驳回按钮（必选类型；仅「其他（见审核备注）」时必填原因）' \
     && has_lit "$cases" '仅 reject_code=other 时必填 reason（缺失/空白 → 40002）；标准 4 类 reason 选填（空串接受）' \
     && has_lit "$cases" '标准 4 类顾客文案不带「（审核备注：…）」后缀' \
     && [ -n "$cases_action_line" ] && [ -n "$cases_gate_line" ] && [ -n "$cases_p04_line" ] \
     && [ "$cases_gate_line" -gt "$cases_action_line" ] && [ "$cases_gate_line" -lt "$cases_p04_line" ]; then v=1; fi
  emit R4_CASES_GATE_UPDATED "$v"

  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-backend-reason.txt" ;;
    r2) artifact="$OUT_DIR/R2-reject-modal.txt" ;;
    r3) artifact="$OUT_DIR/R3-frontend-wiring.txt" ;;
    r4) artifact="$OUT_DIR/R4-docs.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  if [ "$rc" = "2" ]; then
    rc_all=2
  elif [ "$rc" != "0" ] && [ "$rc_all" = "0" ]; then
    rc_all=1
  fi
done

exit "$rc_all"
