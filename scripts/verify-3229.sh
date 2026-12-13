#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3229.sh — evidence runner for #3229
#   员工端「乐器详情」标题必须渲染 SN（原为裸 instrument.name → 空白）。
#
# 用法：
#   bash scripts/verify-3229.sh r1   # jsdom 真实 render：标题 = sn / '-' 兜底 / 修前形态为空
#   bash scripts/verify-3229.sh r2   # H5 构建（npm run build:h5，Node 22）
#   bash scripts/verify-3229.sh r3   # 全量页面冒烟（npm run smoke，含 R1 新用例）
#   bash scripts/verify-3229.sh r4   # weapp 构建 + 产物探针（无原生 HTML 标签、页面进产物）
#   bash scripts/verify-3229.sh r5   # 两个改动源文件 ESLint（无 no-undef）
#   bash scripts/verify-3229.sh r6   # 同类扫描：文案位裸用归零 + 快照 allowlist + 植入负例
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 重命令（vitest / npm run build:* / eslint）经 heavy-run.sh 走 host 锁，
#     锁只包单条命令。
#   * 每个 artifact 由本 runner 对应 mode 的 stdout 落盘
#     （`bash scripts/verify-3229.sh rN > docs/evidence/3229/RX-*.txt`）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3229
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
MOBILE="frontend-mobile"
DETAIL_SRC="$MOBILE/src/pages/StaffInstrumentDetail.jsx"
PC_SRC="frontend-pc/src/pages/InstrumentDetailUser.jsx"
NEW_TEST="$MOBILE/scripts/page-smoke/staff-instrument-detail-3229.test.jsx"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

# want TOKEN EXPECTED ACTUAL — emit EXPECTED on match, else 0 + FAIL line.
want() {
  local token="$1" expected="$2" actual="${3:-0}"
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

# Node 22（Taro v4 在 Node 24 下报 `module is not defined in ES module scope`）。
NODE_BIN="$(command -v node || true)"
if [ -z "$NODE_BIN" ] || ! "$NODE_BIN" -v 2>/dev/null | grep -q '^v22'; then
  for cand in "$HOME"/.nvm/versions/node/v22*/bin/node; do
    [ -x "$cand" ] && NODE_BIN="$cand" && break
  done
fi
[ -n "${NODE_BIN:-}" ] && [ -x "$NODE_BIN" ] || { echo "ERROR: node 22 not found" >&2; exit 2; }
export PATH="$(dirname "$NODE_BIN"):$PATH"

# heavy <timeout> <cmd...> — 单条重命令经 host 锁。
# 注意：heavy-lock.sh / heavy-run.sh 的 `--dir` 是**锁目录**，不是工作目录；
# 调用方用子 shell `(cd <pkg> && heavy ...)` 切 cwd，这里绝不传 `--dir`
# （传了会把 host.* / events.jsonl 锁文件写进产品包目录，并让 host 锁退化为
# per-worktree 锁）。锁目录统一由 heavy-run.sh 经 lock-dir.sh 解析
# （OPENCODE_LOCK_DIR → HEAVY_LOCK_DIR → $HOME/.local/state/opencode/locks）。
heavy() { # heavy <timeout> <cmd...>
  local tmo="$1"
  shift
  bash "$HEAVY_RUN" --timeout "$tmo" -- "$@"
}

# tok TOKEN — last `TOKEN=<int>` occurrence in a captured output blob.
tok_of() { # <blob> <TOKEN>
  printf '%s\n' "$1" | grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" | tail -1 | sed -E "s/.*$2=//"
}

# ---------------------------------------------------------------------------
# R1 — jsdom 真实 render：标题 = sn / '-' 兜底 / 修前形态为空（可证伪）
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'test=%s\n' "$NEW_TEST"
  [ -f "$NEW_TEST" ] || { fail "missing test: $NEW_TEST"; emit R1_VITEST_EXIT=0; return 1; }

  local out rc
  out="$(cd "$MOBILE" && heavy 1800 \
    node_modules/.bin/vitest run --config vitest.config.js \
    scripts/page-smoke/staff-instrument-detail-3229.test.jsx --reporter=verbose 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E '✓|×|R1_|Test Files|Tests |AssertionError|Error:' | head -40 || true
  printf 'vitest_exit_raw=%s\n' "$rc"

  want R1_VITEST_EXIT 0 "$rc"
  want R1_TITLE_EQUALS_SN 1 "$(tok_of "$out" R1_TITLE_EQUALS_SN)"
  want R1_TITLE_DASH_FALLBACK 1 "$(tok_of "$out" R1_TITLE_DASH_FALLBACK)"
  want R1_NAIVE_TITLE_EMPTY 1 "$(tok_of "$out" R1_NAIVE_TITLE_EMPTY)"
  want R1_RENDER_ERRORS 0 "$(tok_of "$out" R1_RENDER_ERRORS)"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — H5 构建通过
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'command=npm run build:h5 (%s)\n' "$("$NODE_BIN" -v)"

  local out rc
  out="$(cd "$MOBILE" && heavy 2400 npm run build:h5 2>&1)"
  rc=$?
  printf '%s\n' "$out" | tail -25
  want R2_H5_BUILD_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — 全量页面冒烟（含 R1 新用例）
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'command=npm run smoke (%s)\n' "$("$NODE_BIN" -v)"

  local out rc
  out="$(cd "$MOBILE" && heavy 3000 npm run smoke 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E 'Test Files|Tests |failed|✓ scripts|× ' | tail -25 || true

  # Test Files 行："Test Files  62 passed (62)" / 失败时含 "1 failed"。
  local passed_files=0 failed_tokens=0
  passed_files="$(printf '%s\n' "$out" | grep -E '^\s*Test Files\s' | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | tail -1)"
  [ -n "$passed_files" ] || passed_files=0
  failed_tokens="$(printf '%s\n' "$out" | grep -E '^\s*(Test Files|Tests)\s' | grep -oE '[0-9]+ failed' | grep -oE '[0-9]+' | awk '{s+=$1} END{print s+0}')"
  [ -n "$failed_tokens" ] || failed_tokens=0

  local positive=0
  [ "$passed_files" -gt 0 ] && positive=1

  want R3_SMOKE_EXIT 0 "$rc"
  want R3_SMOKE_PASSED_FILES_POSITIVE 1 "$positive"
  want R3_SMOKE_FAILED_TOKENS 0 "$failed_tokens"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — weapp 构建 + 产物探针
# ---------------------------------------------------------------------------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'command=npm run build:weapp (%s)\n' "$("$NODE_BIN" -v)"

  local dist="$REPO/$MOBILE/dist-weapp"
  rm -rf "$dist"

  local out rc
  out="$(cd "$MOBILE" && heavy 2400 npm run build:weapp 2>&1)"
  rc=$?
  printf '%s\n' "$out" | tail -25
  want R4_WEAPP_BUILD_EXIT 0 "$rc"

  # weapp 可达 wxml 不得含原生 HTML 交互/媒体标签（base.wxml 除外）。
  local native=0
  if [ -d "$dist" ]; then
    native="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      --include='*.wxml' "$dist" 2>/dev/null | grep -v '/base\.wxml$' | wc -l | tr -d ' ')"
  fi
  [ -n "$native" ] || native=0
  want R4_WEAPP_NATIVE_TAGS 0 "$native"

  # 该页确实进入构建产物（薄壳 → 共享 jsx → 标题 testid 随产物下发）。
  local bundle=0
  if [ -f "$dist/pages-weapp/staff-instrument-detail/index.js" ]; then
    bundle=1
  fi
  want R4_WEAPP_PAGE_BUNDLE 1 "$bundle"

  local anchor=0
  if grep -rq 'staff-instrument-title' "$dist" 2>/dev/null; then
    anchor=1
  fi
  printf 'title_anchor_in_dist=%s\n' "$anchor"
  return 0
}

# ---------------------------------------------------------------------------
# R5 — 两个改动源文件 ESLint（no-undef = 0）
# ---------------------------------------------------------------------------
run_r5() {
  verify_lib_provenance "$ISSUE" || return 2

  local files=("$MOBILE/src/pages/StaffInstrumentDetail.jsx" "frontend-pc/src/pages/InstrumentDetailUser.jsx")
  local existing=0 f
  for f in "${files[@]}"; do
    [ -f "$REPO/$f" ] && existing=$((existing + 1))
  done
  want R5_ESLINT_FILES 2 "$existing"

  local rc=0 out combined="" undef=0
  out="$(cd "$MOBILE" && heavy 1200 npx eslint src/pages/StaffInstrumentDetail.jsx 2>&1)"
  rc=$?
  printf 'eslint[%s] exit=%s\n' "${files[0]}" "$rc"
  printf '%s\n' "$out" | tail -10
  combined="$out"
  local mobile_rc=$rc

  out="$(cd frontend-pc && heavy 1200 npx eslint src/pages/InstrumentDetailUser.jsx 2>&1)"
  rc=$?
  printf 'eslint[%s] exit=%s\n' "${files[1]}" "$rc"
  printf '%s\n' "$out" | tail -10
  combined="$combined
$out"

  [ "$mobile_rc" = "0" ] || rc=$mobile_rc
  undef="$(printf '%s\n' "$combined" | grep -c 'no-undef' || true)"
  [ -n "$undef" ] || undef=0

  want R5_ESLINT_EXIT 0 "$rc"
  want R5_ESLINT_NO_UNDEF 0 "$undef"
  return 0
}

# ---------------------------------------------------------------------------
# R6 — 同类扫描（源码结构断言）：文案位裸用归零 + 快照 allowlist + 植入负例
# ---------------------------------------------------------------------------
# scan_naked <root> → "NAKED SNAPSHOT"
#   命中行 = `instrument.name` / `instrument?.name` 且**不带** `||` 兜底；
#   其中形如 `name: instrument?.name` 的加购快照赋值归入 SNAPSHOT（精确 allowlist），
#   其余一律视为文案位裸用（NAKED）。
scan_naked() {
  local root="$1" naked=0 snap=0 line
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      *"name: instrument"*|*"name:instrument"*) snap=$((snap + 1)) ;;
      *) naked=$((naked + 1)) ;;
    esac
  done < <(grep -rnE 'instrument\??\.name' "$root" \
    --include='*.js' --include='*.jsx' 2>/dev/null | grep -vE '\|\|' || true)
  printf '%s %s\n' "$naked" "$snap"
}

run_r6() {
  verify_lib_provenance "$ISSUE" || return 2

  local naked_all=0 snap_all=0 roots r
  roots=("$REPO/$MOBILE/src" "$REPO/frontend-pc/src")
  for r in "${roots[@]}"; do
    local res
    res="$(scan_naked "$r")"
    printf 'scan[%s] naked_snapshot=%s\n' "${r#$REPO/}" "$res"
    naked_all=$((naked_all + $(printf '%s' "$res" | awk '{print $1}')))
    snap_all=$((snap_all + $(printf '%s' "$res" | awk '{print $2}')))
  done

  printf 'allowlist_rows:\n'
  grep -rnE 'instrument\??\.name' "${roots[@]}" \
    --include='*.js' --include='*.jsx' 2>/dev/null | grep -vE '\|\|' \
    | sed -E "s#^$REPO/##" || true

  # 植入负例：复制一份含裸展示位的假源码，同一判据必须命中 1 行（证明扫描不是恒 0）。
  local plant_root="$REPO/tmp/plant-$ISSUE"
  rm -rf "$plant_root"
  mkdir -p "$plant_root/$MOBILE/src" || { fail "cannot create $plant_root"; return 1; }
  cat > "$plant_root/$MOBILE/src/__plant.js" <<'PLANT'
export default function Plant({ instrument }) {
  return <Text>{instrument.name}</Text>
}
PLANT
  local plant_naked=0
  plant_naked="$(scan_naked "$plant_root" | awk '{print $1}')"
  printf 'plant[tmp/plant-%s] naked=%s\n' "$ISSUE" "$plant_naked"
  rm -rf "$plant_root"

  want R6_NAKED_DISPLAY_USES 0 "$naked_all"
  want R6_SNAPSHOT_ALLOWLIST 2 "$snap_all"
  want R6_PLANT_NEGATIVE 1 "$plant_naked"
  return 0
}

run_mode() {
  case "$1" in
    r1) run_r1 ;;
    r2) run_r2 ;;
    r3) run_r3 ;;
    r4) run_r4 ;;
    r5) run_r5 ;;
    r6) run_r6 ;;
  esac
}

run_mode "$MODE"
MODE_RC=$?

if [ "$MODE_RC" != "0" ] || [ "$FAILED" != "0" ]; then
  verify_lib_result fail
  exit 1
fi
# 合同对账（token 唯一源 = 计划 `## Evidence Contract`；多行产物须全部就位后判绿）。
verify_lib_finish "$ISSUE" --plan "$PLAN" || exit 1
exit 0
