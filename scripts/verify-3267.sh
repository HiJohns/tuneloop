#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3267.sh — evidence runner for #3267
#   库管工作台「确认收货 / 归还验收」补齐照片链路（后端 photos 必填，缺字段 → 400）
#
# 用法：bash scripts/verify-3267.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3267/R1-dom-render.txt
#       真实 DOM 渲染（esbuild 打包真实 OrderAcceptanceModal + headless Chromium）：
#       R1_CHROME_EXIT / R1_TITLE / R1_PHOTO_INPUT / R1_PHOTO_HINT / R1_SUBMIT_DISABLED /
#       R1_DISABLED_REASON / R1_ERROR_ALERT / R1_GENERIC_FALLBACK / R1_PLANT_ALERT
#   r2  docs/evidence/3267/R2-dom-interaction.txt
#       同一 Chromium harness 驱动交互（无照片 / 选 1 张 / 拒绝缺金额 / 金额 500 / 取消）
#       + 校验门负例：R2_RENDER_ERRORS / R2_NOPHOTO_CALLS / R2_NOPHOTO_DISABLED /
#       R2_WITH_PHOTO_CALLS / R2_WITH_PHOTO_FILES / R2_DELIVERY_AMOUNT /
#       R2_REJECT_NOAMT_DISABLED / R2_REJECT_WITH_AMOUNT_CALLS / R2_REJECT_AMOUNT /
#       R2_CANCEL_CALLS / R2_PLANT_GATE
#   r3  docs/evidence/3267/R3-wiring.txt
#       页面接线与同类扫描（`node --test` 源码结构断言 + origin/main 前缀锚点 +
#       两条注入负例）：R3_PHOTOS_WIRED / R3_UPLOAD_ENTRY / R3_DEAD_MODAL /
#       R3_GENERIC_FALLBACK / R3_PROMPT_TOTAL（#3567 起期望 1，仅 startInspect 兜底） /
#       R3_PREFIX_PHOTOS / R3_NEG_PHOTOS / R3_NEG_FALLBACK
#       （static 证据：Decision Lock D7 豁免，运行时由 R1/R2 承担）
#   r4  docs/evidence/3267/R4-build-lint.txt
#       PC 构建 + 定向 ESLint + lint 判据负例：
#       R4_BUILD_EXIT / R4_ESLINT_UNDEF / R4_ESLINT_FILES / R4_PLANT_UNDEF
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 每个模式自己写 `docs/evidence/3267/...txt`，调用方不需要重定向。
#   * 重命令（Chromium/esbuild / node --test / vite build / eslint）经
#     ~/.config/opencode/scripts/heavy-run.sh（host 锁只覆盖命令本身）。
#   * Chromium 缺失 → exit 2（基础设施错误），不得当 PASS；测量缺失一律 emit `-`
#     （fail-closed：合同对账只会判 MISS，不会把缺失当绿）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="c45efa1a8cf72c63feaf0f9f4f30bcebda1180fd"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3267
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-dom-render.txt" ;;
  r2) OUT="$OUT_DIR/R2-dom-interaction.txt" ;;
  r3) OUT="$OUT_DIR/R3-wiring.txt" ;;
  r4) OUT="$OUT_DIR/R4-build-lint.txt" ;;
esac

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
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
PLANT_UTIL="frontend-pc/src/utils/__plant_3267.js"
cleanup() {
  rm -rf "$WORK"
  rm -f "$REPO/$PLANT_UTIL" "$REPO/frontend-pc/src/components/__plant_3267_modal.jsx"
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
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$actual" "$actual" "$expected"
  return 1
}

# ---------------------------------------------------------------------------
# r1 / r2：真实 DOM（渲染 / 交互）
# ---------------------------------------------------------------------------
run_harness_row() { # <render|interact> <token...>
  local harness_mode="$1"; shift
  local measure_file="$WORK/$harness_mode.json"
  local log="$WORK/$harness_mode.log"
  local rc token failed=0

  VERIFY_OUT="$measure_file" heavy "$NODE" scripts/verify-3267.mjs "$harness_mode" > "$log" 2>&1
  rc=$?
  printf '# --- node scripts/verify-3267.mjs %s (exit=%s) ---\n' "$harness_mode" "$rc"
  grep -E '^(HARNESS_OK|R[12]_[A-Z0-9_]+=|DETAILS=|HARNESS_FAILED|CHROMIUM_NOT_FOUND)' "$log" || true

  if [ "$harness_mode" = "render" ]; then
    emit R1_CHROME_EXIT "$([ "$rc" = "0" ] && echo 0 || echo "$rc")"
  fi

  for token in "$@"; do
    emit "$token" "$(measure "$measure_file" "$token")"
  done

  if [ "$harness_mode" = "render" ]; then
    expect R1_TITLE "$(measure "$measure_file" R1_TITLE)" 1 || failed=1
    expect R1_PHOTO_INPUT "$(measure "$measure_file" R1_PHOTO_INPUT)" 1 || failed=1
    expect R1_PHOTO_HINT "$(measure "$measure_file" R1_PHOTO_HINT)" 1 || failed=1
    expect R1_SUBMIT_DISABLED "$(measure "$measure_file" R1_SUBMIT_DISABLED)" 1 || failed=1
    expect R1_DISABLED_REASON "$(measure "$measure_file" R1_DISABLED_REASON)" 1 || failed=1
    expect R1_ERROR_ALERT "$(measure "$measure_file" R1_ERROR_ALERT)" 1 || failed=1
    expect R1_GENERIC_FALLBACK "$(measure "$measure_file" R1_GENERIC_FALLBACK)" 0 || failed=1
    expect R1_PLANT_ALERT "$(measure "$measure_file" R1_PLANT_ALERT)" 1 || failed=1
  else
    expect R2_RENDER_ERRORS "$(measure "$measure_file" R2_RENDER_ERRORS)" 0 || failed=1
    expect R2_NOPHOTO_CALLS "$(measure "$measure_file" R2_NOPHOTO_CALLS)" 0 || failed=1
    expect R2_NOPHOTO_DISABLED "$(measure "$measure_file" R2_NOPHOTO_DISABLED)" 1 || failed=1
    expect R2_WITH_PHOTO_CALLS "$(measure "$measure_file" R2_WITH_PHOTO_CALLS)" 1 || failed=1
    expect R2_WITH_PHOTO_FILES "$(measure "$measure_file" R2_WITH_PHOTO_FILES)" 1 || failed=1
    expect R2_DELIVERY_AMOUNT "$(measure "$measure_file" R2_DELIVERY_AMOUNT)" 0 || failed=1
    expect R2_REJECT_NOAMT_DISABLED "$(measure "$measure_file" R2_REJECT_NOAMT_DISABLED)" 1 || failed=1
    expect R2_REJECT_WITH_AMOUNT_CALLS "$(measure "$measure_file" R2_REJECT_WITH_AMOUNT_CALLS)" 2 || failed=1
    expect R2_REJECT_AMOUNT "$(measure "$measure_file" R2_REJECT_AMOUNT)" 500 || failed=1
    expect R2_CANCEL_CALLS "$(measure "$measure_file" R2_CANCEL_CALLS)" 0 || failed=1
    expect R2_PLANT_GATE "$(measure "$measure_file" R2_PLANT_GATE)" 1 || failed=1
  fi

  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# r3：页面接线（static，D7 豁免）
# ---------------------------------------------------------------------------
run_r3() {
  local token_file="$WORK/tokens.txt"
  local log="$WORK/wiring.log"
  local rc token failed=0
  : > "$token_file"

  ( cd frontend-pc && VERIFY_TOKEN_FILE="$token_file" heavy "$NODE" --test \
      tests/warehouseAcceptanceWiring-3267.test.mjs tests/warehouseAcceptance-3267.test.mjs ) > "$log" 2>&1
  rc=$?
  printf '# --- node --test frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs (exit=%s) ---\n' "$rc"
  cat "$log"

  for token in R3_PHOTOS_WIRED R3_UPLOAD_ENTRY R3_DEAD_MODAL R3_GENERIC_FALLBACK \
               R3_PROMPT_TOTAL R3_PREFIX_PHOTOS R3_NEG_PHOTOS R3_NEG_FALLBACK; do
    emit "$token" "$(tok "$token_file" "$token")"
  done

  expect R3_PHOTOS_WIRED "$(tok "$token_file" R3_PHOTOS_WIRED)" 2 || failed=1
  expect R3_UPLOAD_ENTRY "$(tok "$token_file" R3_UPLOAD_ENTRY)" 1 || failed=1
  expect R3_DEAD_MODAL "$(tok "$token_file" R3_DEAD_MODAL)" 0 || failed=1
  expect R3_GENERIC_FALLBACK "$(tok "$token_file" R3_GENERIC_FALLBACK)" 0 || failed=1
  expect R3_PROMPT_TOTAL "$(tok "$token_file" R3_PROMPT_TOTAL)" 1 || failed=1
  expect R3_PREFIX_PHOTOS "$(tok "$token_file" R3_PREFIX_PHOTOS)" 0 || failed=1
  expect R3_NEG_PHOTOS "$(tok "$token_file" R3_NEG_PHOTOS)" 1 || failed=1
  expect R3_NEG_FALLBACK "$(tok "$token_file" R3_NEG_FALLBACK)" 1 || failed=1

  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# r4：PC 构建 + 定向 ESLint + lint 判据负例
# ---------------------------------------------------------------------------
run_r4() {
  local build_log="$WORK/build.log"
  local eslint_json="$WORK/eslint.json"
  local plant_json="$WORK/eslint-plant.json"
  local lint_files=("src/pages/WarehouseManagement.jsx" "src/components/OrderAcceptanceModal.jsx" "src/utils/warehouseAcceptance.js")
  local build_rc eslint_rc plant_rc undef files plant_undef failed=0

  ( cd frontend-pc && heavy "$NODE" node_modules/vite/bin/vite.js build ) > "$build_log" 2>&1
  build_rc=$?
  printf '# --- cd frontend-pc && npm run build (exit=%s) ---\n' "$build_rc"
  tail -n 15 "$build_log"
  emit R4_BUILD_EXIT "$build_rc"

  ( cd frontend-pc && heavy "$NODE" node_modules/eslint/bin/eslint.js "${lint_files[@]}" --format json ) \
    > "$eslint_json" 2> "$WORK/eslint.err"
  eslint_rc=$?
  printf '# eslint exit=%s files=%s\n' "$eslint_rc" "$(printf '%s ' "${lint_files[@]}")"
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
  emit R4_ESLINT_UNDEF "$undef"
  emit R4_ESLINT_FILES "$files"

  # 负例：植入一行未定义标识符，lint 必须报 no-undef（判据可假）
  printf 'export const plantProbe3267 = missingIdentifier3267;\n' > "$REPO/$PLANT_UTIL"
  ( cd frontend-pc && heavy "$NODE" node_modules/eslint/bin/eslint.js src/utils/__plant_3267.js --format json ) \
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

  expect R4_BUILD_EXIT "$build_rc" 0 || failed=1
  expect R4_ESLINT_UNDEF "$undef" 0 || failed=1
  expect R4_ESLINT_FILES "$files" 3 || failed=1
  expect R4_PLANT_UNDEF "$plant_undef" 1 || failed=1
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
    r1) run_harness_row render R1_TITLE R1_PHOTO_INPUT R1_PHOTO_HINT R1_SUBMIT_DISABLED \
                         R1_DISABLED_REASON R1_ERROR_ALERT R1_GENERIC_FALLBACK || return $? ;;
    r2) run_harness_row interact R2_RENDER_ERRORS R2_NOPHOTO_CALLS R2_NOPHOTO_DISABLED \
                         R2_WITH_PHOTO_CALLS R2_WITH_PHOTO_FILES R2_DELIVERY_AMOUNT \
                         R2_REJECT_NOAMT_DISABLED R2_REJECT_WITH_AMOUNT_CALLS R2_REJECT_AMOUNT \
                         R2_CANCEL_CALLS || return $? ;;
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
