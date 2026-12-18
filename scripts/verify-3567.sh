#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3567.sh — evidence runner for #3567
#   PC 库管工作台行内操作序列号（行内 SN 自动填充、确认收货不 prompt、弹窗只读摘要）
#
# 用法：bash scripts/verify-3567.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3567/R1-inline-actions-dom.txt
#       真实页面 DOM（esbuild 打包真实 WarehouseManagement + headless Chromium +
#       fetch/prompt stub）：delivery 不 prompt / inspect 行内 SN / 缺 SN 兜底 /
#       弹窗只读摘要 / plant 负例（delivery 恢复 prompt 被检出）：
#       R1_RENDER_ERRORS / R1_DELIVERY_NO_PROMPT / R1_DELIVERY_SUMMARY_ORDER /
#       R1_DELIVERY_SUMMARY_SN / R1_DELIVERY_READONLY / R1_DELIVERY_PAYLOAD_OK /
#       R1_INSPECT_PASS_NO_PROMPT / R1_INSPECT_PASS_SN_USED /
#       R1_INSPECT_REJECT_SN_USED / R1_MISSING_SN_PROMPT_FALLBACK /
#       R1_MISSING_SN_PROMPT_CANCEL / R1_NEG_DELIVERY_PROMPT_DETECTED
#   r2  docs/evidence/3567/R2-wiring-unit.txt
#       `node --test` 3 个 PC 测试（纯函数 / 接线 / 变异负例 + 既有 #3267 翻转一致性）：
#       R2_RESOLVE_EXPLICIT / R2_RESOLVE_RECORD / R2_RESOLVE_EMPTY /
#       R2_DELIVERY_NO_PROMPT / R2_PROMPT_ONLY_INSPECT / R2_INLINE_CALLSITE_SN /
#       R2_INSPECT_FALLBACK_SN / R2_SCAN_PATH_UNCHANGED / R2_MODAL_READONLY /
#       R2_NEG_DELIVERY_PROMPT / R2_NEG_CALLSITE_DROP / R2_NEG_MODAL_SUMMARY_DROP /
#       R2_EXISTING_3267_PROMPT_TOTAL / R2_EXISTING_3267_RUNNER_EXPECT / R2_NODE_TEST_EXIT
#   r3  docs/evidence/3567/R3-pc-build-lint.txt
#       PC Vite build + 3 改动源文件 ESLint（no-undef=0）+ 植入未定义标识符负例：
#       R3_PC_BUILD_EXIT / R3_PC_ESLINT_UNDEF / R3_PC_ESLINT_FILES / R3_PLANT_UNDEF
#   r4  docs/evidence/3567/R4-docs.txt
#       docs/spec/ui/ui.md #3567 条目关键条款 + 删除条目负例：
#       R4_DOC_UI_INLINE_SN / R4_DOC_UI_DELIVERY_NO_SN /
#       R4_DOC_UI_READONLY_SUMMARY / R4_DOC_UI_API_REF
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 唯一源是计划 `## Evidence Contract`）。
#   * 每个模式自己写 docs/evidence/3567/...txt，调用方不需要重定向。
#   * 重命令（Chromium/esbuild / node --test / vite build / eslint）经
#     ~/.config/opencode/scripts/heavy-run.sh（host 锁只覆盖命令本身）。
#   * Chromium 缺失 → exit 2（基础设施错误），不得当 PASS；测量缺失一律 emit `-`
#     （fail-closed：合同对账只会判 MISS，不会把缺失当绿）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,36p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3567
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-inline-actions-dom.txt" ;;
  r2) OUT="$OUT_DIR/R2-wiring-unit.txt" ;;
  r3) OUT="$OUT_DIR/R3-pc-build-lint.txt" ;;
  r4) OUT="$OUT_DIR/R4-docs.txt" ;;
esac

# #3434: fix commit 是不可变 pin，禁止由历史反推（值取自 docs/evidence/3567/ provenance）。
FIX_COMMIT_PIN="0327bc637865e86b5d34661a8a516d77f2e727c6"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || {
  echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2
  exit 2
}
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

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
                   "$HOME/.nvm/versions/node/v22.22.3/bin/node" "$(command -v node 2>/dev/null || true)"; do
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
PLANT_PAGE="frontend-pc/src/pages/__plant_3567_warehouse.jsx"
PLANT_UTIL="frontend-pc/src/utils/__plant_3567_undef.js"
cleanup() {
  rm -rf "$WORK"
  rm -f "$REPO/$PLANT_PAGE" "$REPO/$PLANT_UTIL"
}
trap cleanup EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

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

# tok <file> <TOKEN> — 从 `NAME=<int>` 行取最后一次取值；缺失一律 `-`
tok() {
  local value
  value="$(grep -hoE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--}"
}

# expect <TOKEN> <value> <expected> — 逐行比对，输出可比对的判定行
expect() {
  local actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$1" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$expected" "$actual" "$expected"
  return 1
}

# ---------------------------------------------------------------------------
# r1：真实页面 DOM（dom 主流程 + plant 负例）
# ---------------------------------------------------------------------------
run_r1() {
  local dom_json="$WORK/dom.json"
  local dom_log="$WORK/dom.log"
  local plant_json="$WORK/plant.json"
  local plant_log="$WORK/plant.log"
  local dom_rc plant_rc token failed=0

  VERIFY_OUT="$dom_json" heavy "$NODE" scripts/verify-3567.mjs dom > "$dom_log" 2>&1
  dom_rc=$?
  printf '# --- node scripts/verify-3567.mjs dom (exit=%s) ---\n' "$dom_rc"
  grep -E '^(HARNESS_OK|R1_[A-Z0-9_]+=|HARNESS_FAILED|CHROMIUM_NOT_FOUND)' "$dom_log" || true
  if [ "$dom_rc" = "2" ]; then
    echo "ERROR: Chromium infrastructure failure (exit 2)" >&2
    return 2
  fi

  VERIFY_OUT="$plant_json" heavy "$NODE" scripts/verify-3567.mjs plant > "$plant_log" 2>&1
  plant_rc=$?
  printf '# --- node scripts/verify-3567.mjs plant (exit=%s) ---\n' "$plant_rc"
  grep -E '^(HARNESS_OK|R1_[A-Z0-9_]+=|HARNESS_FAILED|CHROMIUM_NOT_FOUND)' "$plant_log" || true
  if [ "$plant_rc" = "2" ]; then
    echo "ERROR: Chromium infrastructure failure (exit 2)" >&2
    return 2
  fi

  for token in R1_RENDER_ERRORS R1_DELIVERY_NO_PROMPT R1_DELIVERY_SUMMARY_ORDER \
               R1_DELIVERY_SUMMARY_SN R1_DELIVERY_READONLY R1_DELIVERY_PAYLOAD_OK \
               R1_INSPECT_PASS_NO_PROMPT R1_INSPECT_PASS_SN_USED R1_INSPECT_REJECT_SN_USED \
               R1_MISSING_SN_PROMPT_FALLBACK R1_MISSING_SN_PROMPT_CANCEL; do
    emit "$token" "$(measure "$dom_json" "$token")"
  done
  emit R1_NEG_DELIVERY_PROMPT_DETECTED "$(measure "$plant_json" R1_NEG_DELIVERY_PROMPT_DETECTED)"

  expect R1_RENDER_ERRORS "$(measure "$dom_json" R1_RENDER_ERRORS)" 0 || failed=1
  expect R1_DELIVERY_NO_PROMPT "$(measure "$dom_json" R1_DELIVERY_NO_PROMPT)" 1 || failed=1
  expect R1_DELIVERY_SUMMARY_ORDER "$(measure "$dom_json" R1_DELIVERY_SUMMARY_ORDER)" 1 || failed=1
  expect R1_DELIVERY_SUMMARY_SN "$(measure "$dom_json" R1_DELIVERY_SUMMARY_SN)" 1 || failed=1
  expect R1_DELIVERY_READONLY "$(measure "$dom_json" R1_DELIVERY_READONLY)" 1 || failed=1
  expect R1_DELIVERY_PAYLOAD_OK "$(measure "$dom_json" R1_DELIVERY_PAYLOAD_OK)" 1 || failed=1
  expect R1_INSPECT_PASS_NO_PROMPT "$(measure "$dom_json" R1_INSPECT_PASS_NO_PROMPT)" 1 || failed=1
  expect R1_INSPECT_PASS_SN_USED "$(measure "$dom_json" R1_INSPECT_PASS_SN_USED)" 1 || failed=1
  expect R1_INSPECT_REJECT_SN_USED "$(measure "$dom_json" R1_INSPECT_REJECT_SN_USED)" 1 || failed=1
  expect R1_MISSING_SN_PROMPT_FALLBACK "$(measure "$dom_json" R1_MISSING_SN_PROMPT_FALLBACK)" 1 || failed=1
  expect R1_MISSING_SN_PROMPT_CANCEL "$(measure "$dom_json" R1_MISSING_SN_PROMPT_CANCEL)" 1 || failed=1
  expect R1_NEG_DELIVERY_PROMPT_DETECTED "$(measure "$plant_json" R1_NEG_DELIVERY_PROMPT_DETECTED)" 1 || failed=1

  [ "$dom_rc" = "0" ] || failed=1
  [ "$plant_rc" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# r2：node --test 3 个 PC 测试 + #3267 断言翻转一致性
# ---------------------------------------------------------------------------
run_r2() {
  local token_file="$WORK/tokens.txt"
  local log="$WORK/unit.log"
  local rc token failed=0 r3_total runner_expect
  : > "$token_file"

  ( cd frontend-pc && VERIFY_TOKEN_FILE="$token_file" heavy "$NODE" --test \
      tests/warehouseAcceptance-3267.test.mjs \
      tests/warehouseAcceptanceWiring-3267.test.mjs \
      tests/warehouseInlineActions-3567.test.mjs ) > "$log" 2>&1
  rc=$?
  printf '# --- node --test frontend-pc/tests (3 files, exit=%s) ---\n' "$rc"
  cat "$log"

  for token in R2_RESOLVE_EXPLICIT R2_RESOLVE_RECORD R2_RESOLVE_EMPTY \
               R2_DELIVERY_NO_PROMPT R2_PROMPT_ONLY_INSPECT R2_INLINE_CALLSITE_SN \
               R2_INSPECT_FALLBACK_SN R2_SCAN_PATH_UNCHANGED R2_MODAL_READONLY \
               R2_NEG_DELIVERY_PROMPT R2_NEG_CALLSITE_DROP R2_NEG_MODAL_SUMMARY_DROP; do
    emit "$token" "$(tok "$token_file" "$token")"
  done

  r3_total="$(tok "$token_file" R3_PROMPT_TOTAL)"
  emit R2_EXISTING_3267_PROMPT_TOTAL "$([ "$r3_total" = "1" ] && echo 1 || echo 0)"

  runner_expect=0
  if grep -qE '^[[:space:]]*expect R3_PROMPT_TOTAL .* 1 \|\| failed=1' scripts/verify-3267.sh \
     && ! grep -qE '^[[:space:]]*expect R3_PROMPT_TOTAL .* 2 \|\| failed=1' scripts/verify-3267.sh; then
    runner_expect=1
  fi
  emit R2_EXISTING_3267_RUNNER_EXPECT "$runner_expect"

  emit R2_NODE_TEST_EXIT "$([ "$rc" = "0" ] && echo 0 || echo "$rc")"

  expect R2_RESOLVE_EXPLICIT "$(tok "$token_file" R2_RESOLVE_EXPLICIT)" 1 || failed=1
  expect R2_RESOLVE_RECORD "$(tok "$token_file" R2_RESOLVE_RECORD)" 1 || failed=1
  expect R2_RESOLVE_EMPTY "$(tok "$token_file" R2_RESOLVE_EMPTY)" 1 || failed=1
  expect R2_DELIVERY_NO_PROMPT "$(tok "$token_file" R2_DELIVERY_NO_PROMPT)" 1 || failed=1
  expect R2_PROMPT_ONLY_INSPECT "$(tok "$token_file" R2_PROMPT_ONLY_INSPECT)" 1 || failed=1
  expect R2_INLINE_CALLSITE_SN "$(tok "$token_file" R2_INLINE_CALLSITE_SN)" 1 || failed=1
  expect R2_INSPECT_FALLBACK_SN "$(tok "$token_file" R2_INSPECT_FALLBACK_SN)" 1 || failed=1
  expect R2_SCAN_PATH_UNCHANGED "$(tok "$token_file" R2_SCAN_PATH_UNCHANGED)" 1 || failed=1
  expect R2_MODAL_READONLY "$(tok "$token_file" R2_MODAL_READONLY)" 1 || failed=1
  expect R2_NEG_DELIVERY_PROMPT "$(tok "$token_file" R2_NEG_DELIVERY_PROMPT)" 1 || failed=1
  expect R2_NEG_CALLSITE_DROP "$(tok "$token_file" R2_NEG_CALLSITE_DROP)" 1 || failed=1
  expect R2_NEG_MODAL_SUMMARY_DROP "$(tok "$token_file" R2_NEG_MODAL_SUMMARY_DROP)" 1 || failed=1
  expect R2_EXISTING_3267_PROMPT_TOTAL "$([ "$r3_total" = "1" ] && echo 1 || echo 0)" 1 || failed=1
  expect R2_EXISTING_3267_RUNNER_EXPECT "$runner_expect" 1 || failed=1
  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# r3：PC 构建 + 定向 ESLint + lint 判据负例
# ---------------------------------------------------------------------------
run_r3() {
  local build_log="$WORK/build.log"
  local eslint_json="$WORK/eslint.json"
  local plant_json="$WORK/eslint-plant.json"
  local lint_files=("src/pages/WarehouseManagement.jsx" "src/components/OrderAcceptanceModal.jsx" "src/utils/warehouseAcceptance.js")
  local build_rc undef files plant_rc plant_undef failed=0

  ( cd frontend-pc && heavy "$NODE" node_modules/vite/bin/vite.js build ) > "$build_log" 2>&1
  build_rc=$?
  printf '# --- cd frontend-pc && vite build (exit=%s) ---\n' "$build_rc"
  tail -n 15 "$build_log"
  emit R3_PC_BUILD_EXIT "$build_rc"

  ( cd frontend-pc && heavy "$NODE" node_modules/eslint/bin/eslint.js "${lint_files[@]}" --format json ) \
    > "$eslint_json" 2> "$WORK/eslint.err"
  printf '# eslint files=%s\n' "$(printf '%s ' "${lint_files[@]}")"
  tail -n 20 "$WORK/eslint.err"

  read -r undef files < <(python3 - "$eslint_json" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('- -')
    raise SystemExit(0)

no_undef = sum(1 for entry in data for message in entry.get('messages', [])
               if message.get('ruleId') == 'no-undef')
print(no_undef, len(data))
PY
)
  emit R3_PC_ESLINT_UNDEF "$undef"
  emit R3_PC_ESLINT_FILES "$files"

  # 负例：植入一行未定义标识符，lint 必须报 no-undef（判据可假）
  printf 'export const plantProbe3567 = missingIdentifier3567;\n' > "$REPO/$PLANT_UTIL"
  ( cd frontend-pc && heavy "$NODE" node_modules/eslint/bin/eslint.js src/utils/__plant_3567_undef.js --format json ) \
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
  emit R3_PLANT_UNDEF "$plant_undef"

  expect R3_PC_BUILD_EXIT "$build_rc" 0 || failed=1
  expect R3_PC_ESLINT_UNDEF "$undef" 0 || failed=1
  expect R3_PC_ESLINT_FILES "$files" 3 || failed=1
  expect R3_PLANT_UNDEF "$plant_undef" 1 || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# r4：核心文档 ui.md #3567 条目 + 删除条目负例
# ---------------------------------------------------------------------------
run_r4() {
  local doc="docs/spec/ui/ui.md"
  local result failed=0
  result="$(python3 - "$doc" <<'PY'
import re
import sys

path = sys.argv[1]
try:
    text = open(path, encoding='utf-8').read()
except Exception:
    print('INLINE=0 DELIVERY=0 READONLY=0 API=0 NEG=0')
    raise SystemExit(0)

def judge(doc):
    inline = (
        '行内操作序列号（#3567）' in doc
        and '优先使用行内 `instrument_sn`' in doc
        and '仅当行内缺少序列号' in doc
        and "prompt('请输入乐器序列号:')" in doc
    )
    delivery = (
        '不要求也不发送乐器序列号' in doc
        and '`delivered_at` + `photos`' in doc
        and '确认收货' in doc
    )
    readonly = (
        '只读展示「订单号」与「乐器序列号」' in doc
        and '不提供可编辑 SN 控件' in doc
    )
    api_ref = '§6.15' in doc and 'docs/spec/api/api.md' in doc
    return inline, delivery, readonly, api_ref

inline, delivery, readonly, api_ref = judge(text)

# 负例：删除 #3567 条目整块（标题行及其后缩进子项）
neg_text = re.sub(
    r'(?m)^- \*\*行内操作序列号（#3567）\*\*：\n(?:  - [^\n]*\n?)+',
    '',
    text,
)
neg_inline, neg_delivery, neg_readonly, neg_api = judge(neg_text)
neg_detected = (not neg_inline) and (not neg_delivery) and (not neg_readonly) and (not neg_api)

print(
    'INLINE=%d DELIVERY=%d READONLY=%d API=%d NEG=%d'
    % (1 if inline else 0, 1 if delivery else 0, 1 if readonly else 0,
       1 if api_ref else 0, 1 if neg_detected else 0)
)
PY
)"
  printf '# docs/spec/ui/ui.md #3567 clause check: %s\n' "$result"
  local inline delivery readonly api_ref neg
  inline="$(printf '%s\n' "$result" | sed -n 's/.*INLINE=\([0-9-]*\).*/\1/p')"
  delivery="$(printf '%s\n' "$result" | sed -n 's/.*DELIVERY=\([0-9-]*\).*/\1/p')"
  readonly="$(printf '%s\n' "$result" | sed -n 's/.*READONLY=\([0-9-]*\).*/\1/p')"
  api_ref="$(printf '%s\n' "$result" | sed -n 's/.*API=\([0-9-]*\).*/\1/p')"
  neg="$(printf '%s\n' "$result" | sed -n 's/.*NEG=\([0-9-]*\).*/\1/p')"

  emit R4_DOC_UI_INLINE_SN "${inline:--}"
  emit R4_DOC_UI_DELIVERY_NO_SN "${delivery:--}"
  emit R4_DOC_UI_READONLY_SUMMARY "${readonly:--}"
  emit R4_DOC_UI_API_REF "${api_ref:--}"

  expect R4_DOC_UI_INLINE_SN "${inline:--}" 1 || failed=1
  expect R4_DOC_UI_DELIVERY_NO_SN "${delivery:--}" 1 || failed=1
  expect R4_DOC_UI_READONLY_SUMMARY "${readonly:--}" 1 || failed=1
  expect R4_DOC_UI_API_REF "${api_ref:--}" 1 || failed=1
  expect R4_DOC_NEG_REMOVED "${neg:--}" 1 || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# main：先落盘 artifact 本体（含 provenance），再按合同对账追加 RESULT 行。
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
    r1) run_r1 || return $? ;;
    r2) run_r2 || return $? ;;
    r3) run_r3 || return $? ;;
    r4) run_r4 || return $? ;;
  esac
}

BODY="$WORK/artifact-body.txt"
run_body > "$BODY" 2>&1
BODY_RC=$?

if [ "$BODY_RC" = "2" ]; then
  echo "INFRA_FAILED=$MODE rc=2 (artifact not written)" >&2
  exit 2
fi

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
