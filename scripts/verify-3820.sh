#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3820.sh — evidence runner for #3820
#   PC 库管工作台归还验收：统一弹窗 + 表单内选择 + 数字金额输入（拒绝汉字）
#
# 用法：bash scripts/verify-3820.sh <r1|r2|r3|r4|r5|all>
#   r1  docs/evidence/3820/R1-unified-modal-dom.txt
#       真实 DOM（esbuild + headless Chromium 渲染/驱动 OrderAcceptanceModal）：
#       统一弹窗/toggle 切换/InputNumber/汉字拒绝/两位小数/即时错误禁用/回调 payload/错误 Alert/负例
#   r2  docs/evidence/3820/R2-page-regression-dom.txt
#       真实 WarehouseManagement + fetch/upload/API stub 整页回归：双入口单弹窗、弹窗内切换后
#       return-inspect/delivery 载荷、成功文案、后端错误透传、负例
#   r3  docs/evidence/3820/R3-unit-static-tests.txt
#       `node --test` 6 个测试文件（新增 2 + 翻转 #3566 + 既有 #3267/#3567）+ 变异负例
#   r4  docs/evidence/3820/R4-build-lint.txt
#       PC `npm run build` + 定向 ESLint（no-undef=0）+ 植入未定义标识符负例
#   r5  docs/evidence/3820/R5-docs.txt
#       docs/spec/ui/ui.md 与 docs/cases/lease.md 同步口径静态断言 + 旧文档负例
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 重命令（esbuild/Chromium / node --test / npm build / eslint）经
#     ~/.config/opencode/scripts/heavy-run.sh --scope host。
#   * Chromium 缺失 → exit 2（基础设施错误），不得当 PASS；测量缺失一律 emit `-`。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|all) ;;
  *)
    sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3820
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# #3820：dirty 排除本单 evidence 与 tmp（它们由本 runner 产出/提交）。
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

if [ "$MODE" = "all" ]; then
  overall=0
  for mode in r1 r2 r3 r4 r5; do
    bash "$0" "$mode" || overall=1
  done
  exit "$overall"
fi

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-unified-modal-dom.txt" ;;
  r2) OUT="$OUT_DIR/R2-page-regression-dom.txt" ;;
  r3) OUT="$OUT_DIR/R3-unit-static-tests.txt" ;;
  r4) OUT="$OUT_DIR/R4-build-lint.txt" ;;
  r5) OUT="$OUT_DIR/R5-docs.txt" ;;
esac

export FIX_REF="${FIX_REF:-HEAD}"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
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

NODE="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
export PATH="$(dirname "$NODE"):$PATH"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
PLANT_UTIL="frontend-pc/src/utils/__plant_3820.js"
cleanup() {
  rm -rf "$WORK"
  rm -f "$REPO/$PLANT_UTIL" \
        "$REPO/frontend-pc/src/components/__plant_3820_modal.jsx" \
        "$REPO/frontend-pc/src/pages/__plant_3820_WarehouseManagement.jsx"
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
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$actual" "$actual" "$expected"
  return 1
}

tok() { # tok <file> <TOKEN>
  local value
  value="$(grep -hoE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--}"
}

# ---------------------------------------------------------------------------
# r1 / r2：真实 DOM
# ---------------------------------------------------------------------------
run_dom_row() { # <mode> <expected_rc_token> <token...>
  local harness_mode="$1" exit_token="$2"; shift 2
  local measure_file="$WORK/${harness_mode}.json"
  local log="$WORK/${harness_mode}.log"
  local rc token failed=0

  VERIFY_OUT="$measure_file" heavy "$NODE" scripts/verify-3820.mjs "$harness_mode" > "$log" 2>&1
  rc=$?
  printf '# --- node scripts/verify-3820.mjs %s (exit=%s) ---\n' "$harness_mode" "$rc"
  grep -E '^(HARNESS_OK|R[12]_[A-Z0-9_]+=|DETAILS=|HARNESS_FAILED|CHROMIUM_NOT_FOUND)' "$log" || true

  emit "$exit_token" "$rc"
  for token in "$@"; do
    emit "$token" "$(measure "$measure_file" "$token")"
  done

  if [ "$harness_mode" = "modal" ]; then
    expect R1_CHROME_EXIT "$rc" 0 || failed=1
    for token in R1_SINGLE_MODAL R1_UNIFIED_TITLE R1_TOGGLE_SWITCH R1_INPUT_NUMBER \
                 R1_CJK_REJECTED R1_DECIMALS_MAX2 R1_INLINE_ERROR_DISABLED \
                 R1_PASS_REJECT_PAYLOAD R1_PHOTO_GATE_ERROR_ALERT R1_NEG_OLD_COPY; do
      expect "$token" "$(measure "$measure_file" "$token")" 1 || failed=1
    done
  else
    expect R2_PAGE_RENDER_ERRORS "$(measure "$measure_file" R2_PAGE_RENDER_ERRORS)" 0 || failed=1
    for token in R2_SINGLE_MODAL_PER_ENTRY R2_PAYLOAD_PASS_ZERO R2_PAYLOAD_DAMAGE_500 \
                 R2_DELIVERY_PAYLOAD R2_SUCCESS_COPY R2_BACKEND_ERROR_MESSAGE R2_NEG_PAGE; do
      expect "$token" "$(measure "$measure_file" "$token")" 1 || failed=1
    done
  fi
  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# r3：单元/静态测试与回归
# ---------------------------------------------------------------------------
run_r3() {
  local token_file="$WORK/tokens.txt"
  local log="$WORK/tests.log"
  local rc failed=0 token

  : > "$token_file"
  ( cd frontend-pc && VERIFY_TOKEN_FILE="$token_file" heavy "$NODE" --test \
      tests/warehouseAcceptance-3820.test.mjs \
      tests/warehouseModalUnified-3820.test.mjs \
      tests/warehouseTerminology-3566.test.mjs \
      tests/warehouseAcceptance-3267.test.mjs \
      tests/warehouseAcceptanceWiring-3267.test.mjs \
      tests/warehouseInlineActions-3567.test.mjs ) > "$log" 2>&1
  rc=$?
  printf '# --- cd frontend-pc && node --test (6 files, exit=%s) ---\n' "$rc"
  grep -E '^(not ok|ok [0-9]+ -|# (tests|pass|fail))' "$log" | tail -24 || true

  for token in R3_UNIT_3820_EXIT R3_TERMINOLOGY_3566_EXIT R3_WIRING_3267_EXIT R3_INLINE_3567_EXIT; do
    emit "$token" "$rc"
    expect "$token" "$rc" 0 || failed=1
  done
  for token in R3_NEG_UNIFIED_TITLE R3_NEG_INPUT_NUMBER R3_NEG_TOGGLE R3_NEG_DECISION_ARG; do
    emit "$token" "$(tok "$token_file" "$token")"
    expect "$token" "$(tok "$token_file" "$token")" 1 || failed=1
  done
  return "$failed"
}

# ---------------------------------------------------------------------------
# r4：PC 构建 + 定向 ESLint + 负例
# ---------------------------------------------------------------------------
run_r4() {
  local build_log="$WORK/build.log"
  local eslint_json="$WORK/eslint.json"
  local plant_json="$WORK/eslint-plant.json"
  local lint_files=(src/components/OrderAcceptanceModal.jsx src/pages/WarehouseManagement.jsx \
    src/utils/warehouseAcceptance.js tests/warehouseAcceptance-3820.test.mjs \
    tests/warehouseModalUnified-3820.test.mjs tests/warehouseTerminology-3566.test.mjs)
  local build_rc eslint_rc plant_rc undef plant_undef failed=0

  ( cd frontend-pc && heavy npm run build ) > "$build_log" 2>&1
  build_rc=$?
  printf '# --- cd frontend-pc && npm run build (exit=%s) ---\n' "$build_rc"
  tail -n 15 "$build_log" || true
  emit R4_PC_BUILD_EXIT "$build_rc"
  expect R4_PC_BUILD_EXIT "$build_rc" 0 || failed=1

  ( cd frontend-pc && heavy "$NODE" node_modules/eslint/bin/eslint.js "${lint_files[@]}" --format json ) \
    > "$eslint_json" 2> "$WORK/eslint.err"
  eslint_rc=$?
  printf '# eslint exit=%s files=%s\n' "$eslint_rc" "$(printf '%s ' "${lint_files[@]}")"
  tail -n 20 "$WORK/eslint.err" || true
  undef="$(python3 - "$eslint_json" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)

no_undef = sum(1 for entry in data for message in entry.get('messages', [])
               if message.get('ruleId') == 'no-undef')
print(no_undef)
PY
)"
  emit R4_PC_ESLINT_EXIT "$eslint_rc"
  emit R4_PC_ESLINT_UNDEF "$undef"
  expect R4_PC_ESLINT_EXIT "$eslint_rc" 0 || failed=1
  expect R4_PC_ESLINT_UNDEF "$undef" 0 || failed=1

  printf 'export const plantProbe3820 = missingIdentifier3820;\n' > "$REPO/$PLANT_UTIL"
  ( cd frontend-pc && heavy "$NODE" node_modules/eslint/bin/eslint.js src/utils/__plant_3820.js --format json ) \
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
  emit R4_PLANT_UNDEF "$plant_undef"
  expect R4_PLANT_UNDEF "$plant_undef" 1 || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# r5：文档口径静态断言 + 旧文档负例
# ---------------------------------------------------------------------------
run_r5() {
  local ui="docs/spec/ui/ui.md"
  local lease="docs/cases/lease.md"
  local failed=0
  local ui_unified=0 ui_toggle=0 ui_numeric=0 old_removed=0 old_neg=0 lease_ok=0

  if grep -Fq '#3820' "$ui" && grep -Fq '归还验收 · 订单号' "$ui" && grep -Fq '统一验收弹窗' "$ui"; then
    ui_unified=1
  fi
  if grep -Fq 'acceptance-decision-toggle' "$ui" && grep -Fq '无损坏' "$ui" && grep -Fq '有损坏' "$ui"; then
    ui_toggle=1
  fi
  if grep -Fq 'InputNumber' "$ui" && grep -Fq '拒绝汉字' "$ui" && grep -Fq '最多两位小数' "$ui"; then
    ui_numeric=1
  fi
  if grep -Fq '归还验收（无损坏）' "$ui" || grep -Fq '归还验收（有损坏）' "$ui"; then
    old_removed=0
  else
    old_removed=1
  fi
  # 旧文档夹具负例：含旧分支标题的文本必须被"已移除"判据检出
  local fixture='旧文档：无损坏分支标题 归还验收（无损坏）、有损坏分支标题 归还验收（有损坏）'
  if printf '%s\n' "$fixture" | grep -Fq '归还验收（无损坏）'; then
    old_neg=1
  fi
  if grep -Fq '#3820' "$lease" && grep -Fq '数字输入' "$lease" && grep -Fq '拒绝汉字' "$lease" && grep -Fq '统一验收弹窗' "$lease"; then
    lease_ok=1
  fi

  emit R5_DOC_UI_UNIFIED "$ui_unified"
  emit R5_DOC_UI_TOGGLE "$ui_toggle"
  emit R5_DOC_UI_NUMERIC "$ui_numeric"
  emit R5_DOC_OLD_TITLE_REMOVED "$((old_removed == 1 && old_neg == 1 ? 1 : 0))"
  emit R5_DOC_CASES_LEASE "$lease_ok"
  expect R5_DOC_UI_UNIFIED "$ui_unified" 1 || failed=1
  expect R5_DOC_UI_TOGGLE "$ui_toggle" 1 || failed=1
  expect R5_DOC_UI_NUMERIC "$ui_numeric" 1 || failed=1
  expect R5_DOC_OLD_TITLE_REMOVED "$((old_removed == 1 && old_neg == 1 ? 1 : 0))" 1 || failed=1
  expect R5_DOC_CASES_LEASE "$lease_ok" 1 || failed=1
  emit R5_DOC_AUDIT_EXIT "$failed"
  expect R5_DOC_AUDIT_EXIT "$failed" 0 || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
run_body() {
  if ! verify_lib_provenance "$ISSUE"; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
    printf 'ERROR=provenance_failed\n'
    verify_lib_result fail
    return 2
  fi
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
  case "$MODE" in
    r1) run_dom_row modal R1_CHROME_EXIT R1_SINGLE_MODAL R1_UNIFIED_TITLE R1_TOGGLE_SWITCH \
          R1_INPUT_NUMBER R1_CJK_REJECTED R1_DECIMALS_MAX2 R1_INLINE_ERROR_DISABLED \
          R1_PASS_REJECT_PAYLOAD R1_PHOTO_GATE_ERROR_ALERT R1_NEG_OLD_COPY || return $? ;;
    r2) run_dom_row page R2_PAGE_RENDER_ERRORS R2_SINGLE_MODAL_PER_ENTRY R2_PAYLOAD_PASS_ZERO \
          R2_PAYLOAD_DAMAGE_500 R2_DELIVERY_PAYLOAD R2_SUCCESS_COPY R2_BACKEND_ERROR_MESSAGE \
          R2_NEG_PAGE || return $? ;;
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
