#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3230.sh — evidence runner for #3230
#   小程序跨环境（体验版 prewx ↔ 正式版 wx）身份漂移：storage 环境命名空间
#   + 冷启动静默会话只接纳 GUEST + 会话降级清 refresh_token。
#
# 用法：
#   bash scripts/verify-3230.sh r1   # 环境命名空间存储（假 Taro backend）
#   bash scripts/verify-3230.sh r2   # 遗留 11 个身份键一次性清理
#   bash scripts/verify-3230.sh r3   # 冷启动静默闸门（只接纳 GUEST）
#   bash scripts/verify-3230.sh r4   # degradeToGuest 清 refresh_token
#   bash scripts/verify-3230.sh r5   # 变更源文件 ESLint（no-undef=0）
#   bash scripts/verify-3230.sh r6   # H5 构建
#   bash scripts/verify-3230.sh r7   # weapp 构建 + 产物 app.js
#   bash scripts/verify-3230.sh r8   # 全量 page-smoke 回归
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源 = `## Evidence Contract`）。
#   * 重命令（vitest / eslint / npm build / smoke）经 heavy-run.sh 走 host 锁，
#     锁只包单条命令；构建与冒烟用 Node 22（Taro v4 在 Node 24 下报错）。
#   * artifact 由本脚本直接写入 docs/evidence/3230/<artifact>。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8) ;;
  *)
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3230
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
MOBILE="frontend-mobile"
TEST_FILE="scripts/page-smoke/session-isolation-3230.test.jsx"
SRC_FILES=(
  "src/platform/envStorage.js"
  "src/platform/guestSession.js"
  "src/platform/index.weapp.js"
  "src/platform/init.js"
  "src/services/api.js"
)

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY="$WORK/body.txt"
: > "$BODY"
FAILED=0

say() { printf '%s\n' "$1" >> "$BODY"; }
emit() { say "$1=$2"; }
log() { printf '%s\n' "$1" >&2; }
fail() { log "FAIL:$*"; FAILED=1; }

# want TOKEN EXPECTED ACTUAL — 一致则 emit EXPECTED，否则 emit '-' + FAIL 行
# （'-' 与任何数字期望都不同，contract-tokens 会报 VALUE_MISMATCH，不会假绿）
want() {
  local token="$1" expected="$2" actual="${3:-}"
  if [ "$actual" = "$expected" ]; then
    emit "$token" "$expected"
  else
    emit "$token" "-"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

# tok OUT NAME — 从命令输出里取最后一个 NAME=<digits>
tok() {
  printf '%s\n' "$1" | grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" | tail -1 | sed -E "s/.*$2=//"
}

# Node 22（Taro v4 构建在 Node 24 下 `module is not defined in ES module scope`）。
NODE_BIN="$(command -v node || true)"
if [ -z "$NODE_BIN" ] || ! "$NODE_BIN" -v 2>/dev/null | grep -q '^v22'; then
  for cand in "$HOME"/.nvm/versions/node/v22*/bin/node; do
    [ -x "$cand" ] && NODE_BIN="$cand"
  done
fi
[ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ] || { echo "ERROR: node not found" >&2; exit 2; }
export PATH="$(dirname "$NODE_BIN"):$PATH"

heavy() { # heavy <timeout> <dir> <cmd...>  (--dir 仅用于日志；锁目录由 lock-dir.sh 解析)
  local tmo="$1"
  shift 2
  bash "$HEAVY_RUN" --timeout "$tmo" -- "$@"
}

# 代码 fix 提交（不可变历史对象；不依赖 HEAD 是否已含 evidence 提交）。
# #3434: fix commit is an immutable pin；禁止由历史反推。
FIX_COMMIT_PIN="29c6db0842918ee0f076610724956c31ea1d4b3d"
FIX_COMMIT="$FIX_COMMIT_PIN"
git rev-parse --verify "${FIX_COMMIT}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: fix commit not resolvable: $FIX_COMMIT" >&2; exit 2; }
say "fix_commit=$FIX_COMMIT"
say "node=$("$NODE_BIN" -v)"

VITEST_LAST_OUT=""
VITEST_LAST_RC=1

run_vitest_row() { # run_vitest_row <Rk>
  local row="$1" out rc
  out="$(cd "$MOBILE" && heavy 1800 "$REPO/$MOBILE" \
    node_modules/.bin/vitest run --config vitest.config.js "$TEST_FILE" -t "$row " --reporter=verbose 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E "✓|×|Test Files|Tests " | sed 's/^/  /' >> "$BODY" || true
  VITEST_LAST_OUT="$out"
  VITEST_LAST_RC="$rc"
}

emit_vitest_exit() { # emit_vitest_exit <Rk>
  want "${1}_VITEST_EXIT" 0 "$VITEST_LAST_RC"
}

run_r1() {
  run_vitest_row R1
  local out="$VITEST_LAST_OUT"
  want R1_PRE_TOKEN_KEPT 1 "$(tok "$out" R1_PRE_TOKEN_KEPT)"
  want R1_PROD_TOKEN_KEPT 1 "$(tok "$out" R1_PROD_TOKEN_KEPT)"
  want R1_CROSS_ENV_OVERWRITE 1 "$(tok "$out" R1_CROSS_ENV_OVERWRITE)"
  want R1_UNPREFIXED_TOKEN_INVISIBLE 1 "$(tok "$out" R1_UNPREFIXED_TOKEN_INVISIBLE)"
  want R1_NS_PRE 1 "$(tok "$out" R1_NS_PRE)"
  want R1_NS_PROD 1 "$(tok "$out" R1_NS_PROD)"
  want R1_NS_UNKNOWN 1 "$(tok "$out" R1_NS_UNKNOWN)"
  want R1_WEAPP_SCOPED_WIRED 1 "$(tok "$out" R1_WEAPP_SCOPED_WIRED)"
  want R1_WEAPP_RAW_STORAGE_CALLS 0 "$(tok "$out" R1_WEAPP_RAW_STORAGE_CALLS)"
  emit_vitest_exit R1
}

run_r2() {
  run_vitest_row R2
  local out="$VITEST_LAST_OUT"
  want R2_LEGACY_KEYS_REMOVED 11 "$(tok "$out" R2_LEGACY_KEYS_REMOVED)"
  want R2_LEGACY_TOKEN_GONE 1 "$(tok "$out" R2_LEGACY_TOKEN_GONE)"
  want R2_NON_IDENTITY_KEY_KEPT 1 "$(tok "$out" R2_NON_IDENTITY_KEY_KEPT)"
  want R2_MARKER_SET 1 "$(tok "$out" R2_MARKER_SET)"
  want R2_SECOND_RUN_NOOP 1 "$(tok "$out" R2_SECOND_RUN_NOOP)"
  emit_vitest_exit R2
}

run_r3() {
  run_vitest_row R3
  local out="$VITEST_LAST_OUT"
  want R3_GUEST_ADOPTED 1 "$(tok "$out" R3_GUEST_ADOPTED)"
  want R3_STAFF_REJECTED 1 "$(tok "$out" R3_STAFF_REJECTED)"
  want R3_USER_REJECTED 1 "$(tok "$out" R3_USER_REJECTED)"
  want R3_NO_ROLE_REJECTED 1 "$(tok "$out" R3_NO_ROLE_REJECTED)"
  want R3_STAFF_TOKEN_STORED 0 "$(tok "$out" R3_STAFF_TOKEN_STORED)"
  want R3_REFRESH_CLEARED 1 "$(tok "$out" R3_REFRESH_CLEARED)"
  want R3_NETWORK_FAIL_SILENT 1 "$(tok "$out" R3_NETWORK_FAIL_SILENT)"
  want R3_LEGACY_ANY_TOKEN_ADOPTED 1 "$(tok "$out" R3_LEGACY_ANY_TOKEN_ADOPTED)"
  want R3_INIT_UNGATED_WRITE 0 "$(tok "$out" R3_INIT_UNGATED_WRITE)"
  emit_vitest_exit R3
}

run_r4() {
  run_vitest_row R4
  local out="$VITEST_LAST_OUT"
  want R4_REFRESH_REMOVED 1 "$(tok "$out" R4_REFRESH_REMOVED)"
  want R4_TOKEN_REMOVED 1 "$(tok "$out" R4_TOKEN_REMOVED)"
  want R4_HOME_RESET 1 "$(tok "$out" R4_HOME_RESET)"
  emit_vitest_exit R4
}

run_r5() {
  local out rc undef
  out="$(cd "$MOBILE" && heavy 900 "$REPO/$MOBILE" node_modules/.bin/eslint "${SRC_FILES[@]}" 2>&1)"
  rc=$?
  printf '%s\n' "$out" | sed -n '1,20p' | sed 's/^/  /' >> "$BODY"
  undef="$(printf '%s\n' "$out" | grep -c 'no-undef')"
  want R5_ESLINT_EXIT 0 "$rc"
  want R5_ESLINT_NO_UNDEF 0 "$undef"
  want R5_ESLINT_FILES 5 "${#SRC_FILES[@]}"
}

run_r6() {
  local out rc
  out="$(cd "$MOBILE" && heavy 2400 "$REPO/$MOBILE" npm run build:h5 2>&1)"
  rc=$?
  printf '%s\n' "$out" | tail -12 | sed 's/^/  /' >> "$BODY"
  want R6_H5_BUILD_EXIT 0 "$rc"
}

run_r7() {
  local out rc app=0
  rm -rf "$REPO/$MOBILE/dist-weapp"
  out="$(cd "$MOBILE" && heavy 2400 "$REPO/$MOBILE" npm run build:weapp 2>&1)"
  rc=$?
  printf '%s\n' "$out" | tail -12 | sed 's/^/  /' >> "$BODY"
  [ -f "$REPO/$MOBILE/dist-weapp/app.js" ] && app=1
  want R7_WEAPP_BUILD_EXIT 0 "$rc"
  want R7_WEAPP_APP_BUNDLE 1 "$app"
}

run_r8() {
  local out rc failed=0 count
  out="$(cd "$MOBILE" && heavy 2400 "$REPO/$MOBILE" npm run smoke 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E 'Test Files|Tests |FAIL ' | tail -20 | sed 's/^/  /' >> "$BODY" || true
  count="$(printf '%s\n' "$out" | grep -oE 'Tests +[0-9]+ failed' | head -1 | grep -oE '[0-9]+' || true)"
  [ -n "$count" ] && failed="$count"
  want R8_SMOKE_EXIT 0 "$rc"
  want R8_SMOKE_FAILED 0 "$failed"
}

case "$MODE" in
  r1) ART="$OUT_DIR/R1-env-storage.txt" ;;
  r2) ART="$OUT_DIR/R2-legacy-purge.txt" ;;
  r3) ART="$OUT_DIR/R3-silent-guest.txt" ;;
  r4) ART="$OUT_DIR/R4-degrade-refresh.txt" ;;
  r5) ART="$OUT_DIR/R5-eslint.txt" ;;
  r6) ART="$OUT_DIR/R6-h5-build.txt" ;;
  r7) ART="$OUT_DIR/R7-weapp-build.txt" ;;
  r8) ART="$OUT_DIR/R8-smoke.txt" ;;
esac

mkdir -p "$OUT_DIR"
verify_lib_provenance "$ISSUE" > "$WORK/provenance.txt" || { echo "ERROR: provenance failed" >&2; exit 2; }

MODE_RC=0
"run_$MODE" || MODE_RC=$?

# 先落 provenance + body（reconcile 需要读到本行 artifact 才能核对该行 token）
{ cat "$WORK/provenance.txt"; cat "$BODY"; } > "$ART"

FINISH_OUT="$(verify_lib_finish "$ISSUE" 2>&1)"
FINISH_RC=$?
printf '%s\n' "$FINISH_OUT" | grep -v '^RESULT: ' >> "$ART"

if [ "$MODE_RC" = "0" ] && [ "$FINISH_RC" = "0" ] && [ "$FAILED" = "0" ]; then
  verify_lib_result pass >> "$ART"
  cat "$ART"
  exit 0
fi

verify_lib_result fail >> "$ART" || true
cat "$ART"
exit 1
