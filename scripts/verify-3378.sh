#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3378.sh — evidence runner for #3378
#   批量删除 `failed[].reason` = `access denied` 在 PC 前端无 L1 映射
#
# 用法：bash scripts/verify-3378.sh <r1|r2|r3|r4|all>
#   r1  docs/evidence/3378/R1-reason-labels.txt
#       批量删除 reason → 中文（域内映射 + 中文兜底）+ §1 fixture 推演表 + 负例
#   r2  docs/evidence/3378/R2-wiring.txt
#       List.jsx 接线：弹窗内容唯一来源（static，Decision Lock D2）+ 注入负例
#   r3  docs/evidence/3378/R3-regression.txt
#       既有错误解析语义不回归（#2504 40303 护栏）+ 双端 parity
#   r4  docs/evidence/3378/R4-lint-build.txt
#       改动文件 ESLint（no-undef/error=0）+ PC 生产构建产物
#   all 依次 r1→r4，再重跑 r1→r3 补齐合同对账（每份产物末行都必须是 RESULT: PASS）
#
# 约定（#3046）：
#   * 首行 provenance（build/commit/dirty），末行 `RESULT: PASS|FAIL`；
#     token 的唯一源是计划 `## Evidence Contract`（本文件不手写期望值以外的 token）。
#   * 每个模式只写自己的 artifact；调用方不需要重定向。
#   * 重命令（node --test / eslint / vite build / parity）经
#     ~/.config/opencode/scripts/heavy-run.sh（host 锁只覆盖命令本身）。
#   * node 必须 v22（AGENTS.md）；缺失 → exit 2（基础设施错误，不得当 PASS）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="eae770a97576f54d4051f2b4eade9b1feac6440c"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|all) ;;
  *)
    sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3378
OUT_DIR="docs/evidence/$ISSUE"
TEST_FILE="tests/instrumentDeleteReasons-3378.test.mjs"
UTIL_REL="src/utils/instrumentDeleteReasons.js"
PAGE_REL="src/pages/admin/instrument/List.jsx"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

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

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# 证据产物自身（docs/evidence/<issue>/）不计入 dirty：它们由本脚本生成/覆盖。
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

# expect <TOKEN> <actual> <expected> — 逐行输出可比对的判定
expect() {
  local name="$1" actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$name" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$name" "$expected" "$actual" "$expected"
  return 1
}

# run_node_test <node> <token-file> <log> <test-file...> → 退出码；日志写 log
run_node_test() {
  local node_bin="$1" token_file="$2" log="$3" rc
  shift 3
  ( cd frontend-pc && VERIFY_TOKEN_FILE="$token_file" heavy "$node_bin" --test "$@" ) > "$log" 2>&1
  rc=$?
  printf '# --- node --test frontend-pc/%s (exit=%s) ---\n' "$*" "$rc"
  grep -E '^(not ok|# (tests|pass|fail))' "$log" | tail -8 || true
  return "$rc"
}

# ---------------------------------------------------------------------------
# r1 — reason → 中文（域内映射 + 中文兜底）
# ---------------------------------------------------------------------------
run_r1() {
  local node_bin token_file="$WORK/tokens-r1.txt" log="$WORK/node-r1.log" rc failed=0
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  : > "$token_file"

  echo '## fixture 推演表（真实调用 formatBatchDeleteReasons）'
  ( cd frontend-pc && "$node_bin" --input-type=module -e "
import { formatBatchDeleteReasons as f } from './$UTIL_REL'
const rows = [
  ['access denied', '域内映射'],
  ['instrument not found', '全局 L1'],
  ['instrument in use', '全局 L1'],
  ['instrument has linked orders', '全局 L1'],
  ['delete instrument failed', '全局 L1'],
  ['brand_new_code', '中文兜底'],
  ['无权删除该乐器', 'CJK 透传'],
]
for (const [reason, source] of rows) {
  const out = f([{ id: 'a', reason }])
  console.log('FIXTURE reason=' + reason + ' source=' + source + ' -> ' + out + ' [echoes_reason=' + (out.includes(reason) ? 1 : 0) + ']')
}
console.log('FIXTURE reason=<missing> -> ' + f([{ id: 'a' }]))
console.log('FIXTURE <empty[]> -> \"' + f([]) + '\"')
console.log('FIXTURE <multi> -> ' + f([{ id: 'a', reason: 'access denied' }, { id: 'b', reason: 'instrument not found' }]))
" ) 2>&1 || failed=1

  run_node_test "$node_bin" "$token_file" "$log" "$TEST_FILE" || failed=1

  for spec in BDR_ACCESS_DENIED_TEXT:1 BDR_ACCESS_DENIED_ASCII:0 BDR_LEGACY_REASONS_CN:4 \
              BDR_UNKNOWN_ASCII_CN:1 BDR_CJK_PASSTHROUGH:1 BDR_MISSING_REASON:1 BDR_JOIN_COUNT:1 \
              BDR_NEG_RED_OLD_PATH:1 BDR_NEG_LABELS_INJECT:1 BDR_NEG_GLOBAL_KEY:1; do
    local name="${spec%%:*}" want="${spec##*:}" actual
    actual="$(token_of "$token_file" "$name" -)"
    emit "$name" "$actual"
    expect "$name" "$actual" "$want" || failed=1
  done
  emit BDR_TEST_EXIT "$failed"
  expect BDR_TEST_EXIT "$failed" 0 || true
  return "$failed"
}

# ---------------------------------------------------------------------------
# r2 — List.jsx 接线（static，UI static exemption D2）
# ---------------------------------------------------------------------------
run_r2() {
  local node_bin token_file="$WORK/tokens-r2.txt" log="$WORK/node-r2.log" failed=0
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  : > "$token_file"

  echo '## 源码锚点（frontend-pc/src/pages/admin/instrument/List.jsx）'
  grep -n "instrumentDeleteReasons" "frontend-pc/$PAGE_REL" || failed=1
  grep -n "formatBatchDeleteReasons(failedItems)" "frontend-pc/$PAGE_REL" || failed=1
  grep -n "Modal.warning" -A3 "frontend-pc/$PAGE_REL" | head -8
  echo '## 旧直出表达式命中数（必须为 0）'
  grep -c "resolveErrorMessage({ message: f.reason }, f.reason)" "frontend-pc/$PAGE_REL" || true

  local rc=0
  run_node_test "$node_bin" "$token_file" "$log" "$TEST_FILE" || rc=1

  local spec name want actual
  for spec in WIRING_IMPORT:1 WIRING_CALL_SITES:1 WIRING_LEGACY_PATTERN:0 \
              WIRING_MODAL_CONTENT:1 WIRING_NEG_PLANT_RED:1; do
    name="${spec%%:*}"; want="${spec##*:}"
    actual="$(token_of "$token_file" "$name" -)"
    emit "$name" "$actual"
    expect "$name" "$actual" "$want" || failed=1
  done
  [ "$rc" = "0" ] || failed=1
  emit WIRING_TEST_EXIT "$failed"
  expect WIRING_TEST_EXIT "$failed" 0 || true
  return "$failed"
}

# ---------------------------------------------------------------------------
# r3 — 既有解析器语义 + 双端 parity（零改动回归）
# ---------------------------------------------------------------------------
run_r3() {
  local failed=0 node_bin
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  local log="$WORK/node-r3.log" probe="$WORK/probe-r3.log" parity_log="$WORK/parity.log"

  run_node_test "$node_bin" "" "$log" \
    tests/errorMessages.test.mjs \
    tests/errorMessages-5xx-2497.test.mjs \
    tests/errorText-2598.test.mjs \
    tests/apiError.test.mjs || failed=1
  emit REG_TEST_EXIT "$failed"
  expect REG_TEST_EXIT "$failed" 0 || true

  echo '## #2504 护栏：40303 + access denied'
  ( cd frontend-pc && "$node_bin" --input-type=module -e "
import { ERROR_MESSAGE_MAP, resolveErrorCore } from './src/services/errorMessages.js'
const core = resolveErrorCore({ code: 40303, message: 'access denied' })
console.log('PROBE_40303_TEXT=' + core.text)
console.log('PROBE_40303_LAYER=' + core.layer)
console.log('PROBE_40303_CJK=' + (/[\u4e00-\u9fff]/.test(core.text) ? 1 : 0))
console.log('PROBE_40303_INSTRUMENT_WORD=' + (core.text.includes('乐器') ? 1 : 0))
console.log('PROBE_GLOBAL_MAP_ACCESS_DENIED=' + (Object.prototype.hasOwnProperty.call(ERROR_MESSAGE_MAP, 'access denied') ? 1 : 0))
" ) > "$probe" 2>&1 || failed=1
  cat "$probe"

  local cjk instrument layer global_key
  cjk="$(token_of "$probe" PROBE_40303_CJK 0)"
  instrument="$(token_of "$probe" PROBE_40303_INSTRUMENT_WORD 1)"
  layer="$(sed -n 's/^PROBE_40303_LAYER=//p' "$probe" | head -n 1)"
  global_key="$(token_of "$probe" PROBE_GLOBAL_MAP_ACCESS_DENIED -)"

  local p40303_cn=0 p40303_layer=0
  [ "$cjk" = "1" ] && [ "$instrument" = "0" ] && p40303_cn=1
  [ "$layer" = "code_map" ] && p40303_layer=1
  emit P40303_CN "$p40303_cn"; expect P40303_CN "$p40303_cn" 1 || failed=1
  emit P40303_LAYER_CODE_MAP "$p40303_layer"; expect P40303_LAYER_CODE_MAP "$p40303_layer" 1 || failed=1
  emit GLOBAL_MAP_ACCESS_DENIED "${global_key:--}"
  expect GLOBAL_MAP_ACCESS_DENIED "${global_key:--}" 0 || failed=1

  echo '## 双端 parity（PC ↔ mobile，#2480）'
  heavy "$node_bin" scripts/check-error-message-parity-2480.mjs > "$parity_log" 2>&1
  local parity_rc=$?
  grep -E '^(PARITY=|CASES=|DIFFS=|LAYER_DIFFS=)' "$parity_log" | tail -4 || true
  local parity_diffs
  parity_diffs="$(sed -n 's/^DIFFS=\([0-9]*\).*/\1/p' "$parity_log" | tail -n 1)"
  emit PARITY_EXIT "$parity_rc"; expect PARITY_EXIT "$parity_rc" 0 || failed=1
  emit PARITY_DIFFS "${parity_diffs:--}"; expect PARITY_DIFFS "${parity_diffs:--}" 0 || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# r4 — ESLint（no-undef/error=0）+ PC 生产构建
# ---------------------------------------------------------------------------
run_r4() {
  local node_bin failed=0
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  local lint_files=("$UTIL_REL" "$PAGE_REL" "tests/instrumentDeleteReasons-3378.test.mjs")
  local eslint_json="$WORK/eslint.json" build_log="$WORK/build.log"

  ( cd frontend-pc && heavy "$node_bin" node_modules/eslint/bin/eslint.js "${lint_files[@]}" --format json ) \
    > "$eslint_json" 2> "$WORK/eslint.err"
  local errors
  errors="$(python3 - "$eslint_json" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
total = sum(1 for entry in data for message in entry.get('messages', []) if message.get('severity') == 2)
print(total)
PY
)"
  printf '# eslint files=%s errors=%s\n' "${#lint_files[@]}" "$errors"
  [ -s "$WORK/eslint.err" ] && sed -n '1,10p' "$WORK/eslint.err"
  emit ESLINT_FILES "${#lint_files[@]}"; expect ESLINT_FILES "${#lint_files[@]}" 3 || failed=1
  emit ESLINT_ERRORS "${errors:--}"; expect ESLINT_ERRORS "${errors:--}" 0 || failed=1

  echo '## PC 生产构建（vite build）'
  ( cd frontend-pc && heavy "$node_bin" node_modules/vite/bin/vite.js build ) > "$build_log" 2>&1
  local build_rc=$?
  tail -n 6 "$build_log" || true
  local index=0
  [ -f frontend-pc/dist/index.html ] && index=1
  emit BUILD_EXIT "$build_rc"; expect BUILD_EXIT "$build_rc" 0 || failed=1
  emit BUILD_INDEX "$index"; expect BUILD_INDEX "$index" 1 || failed=1
  [ "$build_rc" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# 单模式入口
# ---------------------------------------------------------------------------
run_mode() {
  local mode="$1" out
  case "$mode" in
    r1) out="$OUT_DIR/R1-reason-labels.txt" ;;
    r2) out="$OUT_DIR/R2-wiring.txt" ;;
    r3) out="$OUT_DIR/R3-regression.txt" ;;
    r4) out="$OUT_DIR/R4-lint-build.txt" ;;
    *) echo "ERROR: unknown mode $mode" >&2; return 2 ;;
  esac

  local body="$WORK/body-$mode.txt"
  {
    prov
    echo "# issue=$ISSUE mode=$mode head=$(git rev-parse --short=12 HEAD)"
    echo
    case "$mode" in
      r1) run_r1 ;;
      r2) run_r2 ;;
      r3) run_r3 ;;
      r4) run_r4 ;;
    esac
  } > "$body" 2>&1
  local rc=$?

  cat "$body" > "$out"
  if [ "$rc" != "0" ]; then
    echo "MODE_FAILED=$mode rc=$rc" >&2
    verify_lib_result fail >> "$out"
    echo "ARTIFACT:$out" >&2
    return 1
  fi

  verify_lib_finish "$ISSUE" >> "$out"
  local lib_rc=$?
  echo "ARTIFACT:$out" >&2
  sed -n '1,2p' "$out" >&2
  tail -n 1 "$out" >&2
  return "$lib_rc"
}

if [ "$MODE" = "all" ]; then
  rc_all=0
  # 第一遍：生成四份产物（合同对账需要同批产物齐全）
  for mode in r1 r2 r3 r4; do
    run_mode "$mode" || rc_all=1
  done
  # 第二遍：r1→r3 重新盖章（r4 首遍即已对齐全批合同）
  for mode in r1 r2 r3; do
    run_mode "$mode" || rc_all=1
  done
  exit "$rc_all"
fi

run_mode "$MODE"
exit $?
