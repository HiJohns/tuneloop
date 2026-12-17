#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3566.sh — evidence runner for #3566
#   PC 库管工作台归还验收按钮术语统一（无损坏 / 有损坏）+ 弹窗标题/成功提示 + 文档
#
# 用法：bash scripts/verify-3566.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3566/R1-list-scan-labels.txt
#       真实 DOM（esbuild 打包真实 WarehouseManagement + headless Chromium）：
#       列表行与扫码验收弹窗 returning 动作按钮 无损坏/有损坏、无动作文案 通过/拒绝；
#       旧标签夹具判红自证。
#   r2  docs/evidence/3566/R2-modal-copy.txt
#       真实 DOM（OrderAcceptanceModal mode=inspect 的 pass/reject 两支）：
#       分支标题 归还验收（无损坏）/（有损坏）、主按钮 确认验收通过/提交定损、
#       有损坏显示赔偿金额字段、两分支无「拒绝」、旧通用标题夹具判红。
#   r3  docs/evidence/3566/R3-success-payload.txt
#       真实 DOM 交互（WarehouseManagement）：无损坏/有短款/有损坏 提交的 PUT 载荷
#       （damage_amount=0 / 500、photos 长度 1）与成功提示文案；旧提示夹具判红。
#   r4  docs/evidence/3566/R4-docs-static.txt
#       三份文档静态断言 + 旧文案夹具负例。
#   r5  docs/evidence/3566/R5-build-lint-regression.txt
#       PC vite build + 定向 ESLint + 定向 node --test + Go 编译冒烟（含 ESLint 负例）。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 重命令（esbuild/Chromium / node --test / vite build / eslint / go build）经
#     ~/.config/opencode/scripts/heavy-run.sh --scope host。
#   * Chromium 缺失 → exit 2（基础设施错误），不得当 PASS；测量缺失一律 emit `-`。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3566
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-list-scan-labels.txt" ;;
  r2) OUT="$OUT_DIR/R2-modal-copy.txt" ;;
  r3) OUT="$OUT_DIR/R3-success-payload.txt" ;;
  r4) OUT="$OUT_DIR/R4-docs-static.txt" ;;
  r5) OUT="$OUT_DIR/R5-build-lint-regression.txt" ;;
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
                   "$HOME/.nvm/versions/node/v22.22.3/bin/node" \
                   "$(ls -d "$HOME"/.nvm/versions/node/v22.*/bin/node 2>/dev/null | tail -1 || true)" \
                   "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3566}"
  export GIN_MODE=release
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

export FIX_REF="${FIX_REF:-HEAD}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
PLANT_UTIL="frontend-pc/src/utils/__plant_3566.js"
cleanup() {
  rm -rf "$WORK"
  rm -f "$REPO/$PLANT_UTIL"
}
trap cleanup EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

measure() { # measure <json> <TOKEN>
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

run_harness_row() { # <node-mode> <CHROME_TOKEN> <TOKEN:EXPECTED>...
  local node_mode="$1" chrome_token="$2"; shift 2
  local measure_file="$WORK/$node_mode.json"
  local log="$WORK/$node_mode.log"
  local rc pair token expected actual failed=0 node_bin

  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  VERIFY_OUT="$measure_file" heavy "$node_bin" scripts/verify-3566.mjs "$node_mode" > "$log" 2>&1
  rc=$?
  printf '# --- node scripts/verify-3566.mjs %s (exit=%s) ---\n' "$node_mode" "$rc"
  grep -E '^(HARNESS_OK|R[123]_[A-Z0-9_]+=|HARNESS_FAILED|CHROMIUM_NOT_FOUND)' "$log" || true

  if [ "$rc" = "2" ] || grep -q 'CHROMIUM_NOT_FOUND' "$log"; then
    echo "ERROR: Chromium unavailable (exit 2)" >&2
    exit 2
  fi

  emit "$chrome_token" "$([ "$rc" = "0" ] && echo 0 || echo "$rc")"
  expect "$chrome_token" "$([ "$rc" = "0" ] && echo 0 || echo "$rc")" 0 || failed=1

  for pair in "$@"; do
    token="${pair%%:*}"
    expected="${pair#*:}"
    actual="$(measure "$measure_file" "$token")"
    emit "$token" "$actual"
    expect "$token" "$actual" "$expected" || failed=1
  done

  return "$failed"
}

run_r1() {
  run_harness_row list-scan R1_CHROME_EXIT \
    R1_RENDER_ERRORS:0 R1_LIST_NODAMAGE:1 R1_LIST_DAMAGE:1 \
    R1_LIST_OLD_PASS:0 R1_LIST_OLD_REJECT:0 \
    R1_SCAN_NODAMAGE:1 R1_SCAN_DAMAGE:1 \
    R1_SCAN_OLD_PASS:0 R1_SCAN_OLD_REJECT:0 R1_NEG_OLD_LABEL:1
}

run_r2() {
  run_harness_row modal R2_CHROME_EXIT \
    R2_RENDER_ERRORS:0 R2_PASS_TITLE:1 R2_PASS_OKTEXT:1 R2_PASS_NO_DAMAGE_FIELD:1 \
    R2_REJECT_TITLE:1 R2_REJECT_OKTEXT:1 R2_REJECT_DAMAGE_FIELD:1 \
    R2_OLD_REJECT_LABEL:0 R2_NEG_GENERIC_TITLE:1
}

run_r3() {
  run_harness_row interact R3_CHROME_EXIT \
    R3_RENDER_ERRORS:0 R3_NODAMAGE_PAYLOAD_ZERO:1 R3_DAMAGE_PAYLOAD_AMOUNT:1 \
    R3_NODAMAGE_SUCCESS_COPY:1 R3_SHORTFALL_SUCCESS_COPY:1 \
    R3_DAMAGE_SUCCESS_COPY:1 R3_NEG_OLD_SUCCESS:1
}

run_r4() {
  local tokens_file="$WORK/r4-tokens.txt" failed=0 pair token expected actual
  python3 - "$REPO/docs/spec/ui/ui.md" "$REPO/docs/cases/lease.md" "$REPO/docs/cases/cases.md" > "$tokens_file" <<'PY'
import sys


def ui_section(text):
    idx = text.find('#### PC 库管工作台')
    if idx < 0:
        return ''
    end = text.find('\n---', idx)
    if end < 0:
        end = len(text)
    return text[idx:end]


def ui_terms(text):
    section = ui_section(text)
    return '无损坏' in section and '有损坏' in section


def ui_modal(text):
    section = ui_section(text)
    return all(term in section for term in [
        '归还验收（无损坏）', '归还验收（有损坏）', '确认验收通过', '提交定损',
    ])


def ui_success(text):
    section = ui_section(text)
    return all(term in section for term in [
        '验收通过，结算退款已自动发起', '已发起结算，待顾客补缴', '已提交定损，等待顾客确认',
    ])


def ui_old_removed(text):
    return '归还验收-拒绝' not in text


def lease_terms(text):
    return (
        'controls: [扫码输入, 拍照, 无损坏/有损坏, 提交按钮]' in text
        and 'controls: [扫码输入, 拍照, 无损坏/有损坏, 定损金额输入, 评论输入]' in text
        and '条件选择(good/damaged)' not in text
    )


def cases_terms(text):
    marker = 'PC 库管工作台（/warehouse）'
    idx = text.find(marker)
    if idx < 0:
        return False
    region = text[idx:idx + 220]
    return '无损坏' in region and '有损坏' in region


with open(sys.argv[1], encoding='utf-8') as handle:
    ui = handle.read()
with open(sys.argv[2], encoding='utf-8') as handle:
    lease = handle.read()
with open(sys.argv[3], encoding='utf-8') as handle:
    cases = handle.read()

old_ui = "#### PC 库管工作台（`/warehouse`）\n- 归还验收-拒绝\n- 条件选择(good/damaged)\n"
old_lease = "controls: [扫码输入, 拍照, 条件选择(good/damaged), 提交按钮]\n"
old_cases = "网点员工接收（returning）\n→ InspectReturn"

neg_old = (
    not ui_terms(old_ui)
    and not ui_modal(old_ui)
    and not ui_success(old_ui)
    and not ui_old_removed(old_ui)
    and not lease_terms(old_lease)
    and not cases_terms(old_cases)
)

tokens = {
    'R4_UI_SPEC_TERMS': 1 if ui_terms(ui) else 0,
    'R4_UI_SPEC_MODAL': 1 if ui_modal(ui) else 0,
    'R4_UI_SPEC_SUCCESS': 1 if ui_success(ui) else 0,
    'R4_UI_SPEC_OLD_REMOVED': 1 if ui_old_removed(ui) else 0,
    'R4_LEASE_CASE_TERMS': 1 if lease_terms(lease) else 0,
    'R4_CASES_TERMS': 1 if cases_terms(cases) else 0,
    'R4_NEG_OLD_TERM': 1 if neg_old else 0,
}
for key in [
    'R4_UI_SPEC_TERMS', 'R4_UI_SPEC_MODAL', 'R4_UI_SPEC_SUCCESS',
    'R4_UI_SPEC_OLD_REMOVED', 'R4_LEASE_CASE_TERMS', 'R4_CASES_TERMS',
    'R4_NEG_OLD_TERM',
]:
    print(f'{key}={tokens[key]}')
PY

  for pair in \
    R4_UI_SPEC_TERMS:1 R4_UI_SPEC_MODAL:1 R4_UI_SPEC_SUCCESS:1 \
    R4_UI_SPEC_OLD_REMOVED:1 R4_LEASE_CASE_TERMS:1 R4_CASES_TERMS:1 \
    R4_NEG_OLD_TERM:1; do
    token="${pair%%:*}"
    expected="${pair#*:}"
    actual="$(grep -hoE "^${token}=[0-9]+" "$tokens_file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
    actual="${actual:--}"
    emit "$token" "$actual"
    expect "$token" "$actual" "$expected" || failed=1
  done
  return "$failed"
}

run_r5() {
  local node_bin failed=0 rc undef eslint_rc plant_rc plant_undef
  local eslint_json="$WORK/eslint.json" plant_json="$WORK/eslint-plant.json"
  local build_log="$WORK/pc-build.log" test_log="$WORK/node-test.log" go_log="$WORK/go-build.log"
  local lint_files=(src/pages/WarehouseManagement.jsx src/components/OrderAcceptanceModal.jsx)

  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }

  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/vite/bin/vite.js build ) > "$build_log" 2>&1
  rc=$?
  printf '# --- cd frontend-pc && vite build (exit=%s) ---\n' "$rc"
  tail -n 10 "$build_log" || true
  emit R5_PC_BUILD_EXIT "$rc"
  expect R5_PC_BUILD_EXIT "$rc" 0 || failed=1

  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/eslint/bin/eslint.js "${lint_files[@]}" --format json ) \
    > "$eslint_json" 2> "$WORK/eslint.err"
  eslint_rc=$?
  printf '# eslint exit=%s files=%s\n' "$eslint_rc" "$(printf '%s ' "${lint_files[@]}")"
  tail -n 10 "$WORK/eslint.err" || true
  undef="$(python3 - "$eslint_json" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
print(sum(1 for entry in data for message in entry.get('messages', [])
          if message.get('ruleId') == 'no-undef'))
PY
)"
  emit R5_ESLINT_UNDEF "$undef"
  expect R5_ESLINT_UNDEF "$undef" 0 || failed=1
  emit R5_ESLINT_EXIT "$eslint_rc"
  expect R5_ESLINT_EXIT "$eslint_rc" 0 || failed=1

  printf 'export const plantProbe3566 = missingIdentifier3566;\n' > "$REPO/$PLANT_UTIL"
  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/eslint/bin/eslint.js src/utils/__plant_3566.js --format json ) \
    > "$plant_json" 2> "$WORK/eslint-plant.err"
  plant_rc=$?
  plant_undef="$(python3 - "$plant_json" "$plant_rc" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    data = []
no_undef = sum(1 for entry in data for message in entry.get('messages', [])
               if message.get('ruleId') == 'no-undef')
print(1 if no_undef >= 1 and sys.argv[2] != '0' else 0)
PY
)"
  rm -f "$REPO/$PLANT_UTIL"
  printf '# plant lint exit=%s no_undef=%s\n' "$plant_rc" "$plant_undef"
  emit R5_PLANT_UNDEF "$plant_undef"
  expect R5_PLANT_UNDEF "$plant_undef" 1 || failed=1

  ( cd "$REPO/frontend-pc" && heavy "$node_bin" --test \
      tests/warehouseTerminology-3566.test.mjs \
      tests/warehouseAcceptance-3267.test.mjs \
      tests/warehouseAcceptanceWiring-3267.test.mjs ) > "$test_log" 2>&1
  rc=$?
  printf '# --- cd frontend-pc && node --test (3 files, exit=%s) ---\n' "$rc"
  grep -E '^(not ok|ok [0-9]+ -|# (tests|pass|fail))' "$test_log" | tail -16 || true
  emit R5_NODE_TEST_EXIT "$rc"
  expect R5_NODE_TEST_EXIT "$rc" 0 || failed=1

  go_env
  ( cd "$REPO/backend" && heavy go build ./... ) > "$go_log" 2>&1
  rc=$?
  printf '# --- cd backend && go build ./... (exit=%s) ---\n' "$rc"
  tail -n 10 "$go_log" || true
  emit R5_GO_BUILD_EXIT "$rc"
  expect R5_GO_BUILD_EXIT "$rc" 0 || failed=1

  return "$failed"
}

run_body() {
  if ! verify_lib_provenance "$ISSUE"; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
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
    r5) run_r5 || return $? ;;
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
