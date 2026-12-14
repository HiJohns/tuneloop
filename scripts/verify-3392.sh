#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3392.sh — evidence runner for #3392
#   H5 缺参直达终止态：/return、/staff/receive、/return-settlement
#   （空 id 请求 / 空表单 / 空收据 → 终止文案 + 零业务请求）
#
# 用法：bash scripts/verify-3392.sh <r1..r9|finalize|selfcheck>
#   r1  docs/evidence/3392/R1-return-missing-param.txt
#       `/return` 三入口缺参 jsdom 真实渲染：零业务请求 + 「订单不存在」+ 无归还表单
#       （含修前形态负例 `NaiveReturnConfirm` 对照，证明判据可判红）
#   r2  docs/evidence/3392/R2-staff-receive-missing-param.txt
#       `/staff/receive` 同上（含 `NaiveStaffReceiveConfirm` 两个无条件请求负例）
#   r3  docs/evidence/3392/R3-return-settlement-missing-param.txt
#       `/return-settlement` 同上（含 `NaiveReturnSettlement` 空收据负例）
#   r4  docs/evidence/3392/R4-with-param-regression.txt
#       带参主链路三页回归 + `discoverH5Routes()` canonical 接线
#   r5  docs/evidence/3392/R5-staff-receive-instrument-fallback.txt
#       缺 `instrument` 时从订单推导（无空 id 乐器请求 + 乐器上下文渲染）
#   r6  docs/evidence/3392/R6-eslint.txt       三个改动源文件 ESLint
#   r7  docs/evidence/3392/R7-h5-build.txt     Vite H5 生产构建（`npm run build`）
#   r8  docs/evidence/3392/R8-smoke.txt        全量 `npm run smoke`
#   r9  docs/evidence/3392/R9-weapp-probe.txt  weapp 构建 + wxml 原生标签探针 + 三页 bundle
#   finalize  重写每份产物的合同对账块（九份产物齐备后执行一次；不重跑任何重命令）
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 首次顺序跑 r1→r9 时兄弟产物尚未落盘，对账必然缺行（预期）：此时产物尾部写
#     `LIB_CONTRACT=deferred(pending_artifacts)` + `RESULT: PASS`，九份齐备后执行
#     `finalize` 重写对账块（幂等，可重复执行）。
#   * 行内用例过滤用 `-t "^<R行> "`：用例是顶层 `it('R<n> …')`（无 describe 前缀），
#     锚点才能只命中本行。
#   * 重命令（vitest / npm build / npm run smoke / build:weapp / eslint）经
#     `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）；
#     Taro v4 / Vite 构建统一用 Node 22（Node 24 下 Taro 报
#     `module is not defined in ES module scope`）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r[1-9]|finalize|selfcheck) ;;
  *)
    sed -n '2,36p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3392
OUT_DIR="$REPO/docs/evidence/$ISSUE"
FM="frontend-mobile"
TEST_FILE="scripts/page-smoke/missing-param-terminal-3392.test.jsx"
PAGE_RETURN="$FM/src/pages/ReturnConfirm.jsx"
PAGE_RECEIVE="$FM/src/pages/StaffReceiveConfirm.jsx"
PAGE_SETTLEMENT="$FM/src/pages/ReturnSettlement.jsx"
mkdir -p "$OUT_DIR" "$REPO/tmp"

ARTIFACTS=(
  R1-return-missing-param.txt
  R2-staff-receive-missing-param.txt
  R3-return-settlement-missing-param.txt
  R4-with-param-regression.txt
  R5-staff-receive-instrument-fallback.txt
  R6-eslint.txt
  R7-h5-build.txt
  R8-smoke.txt
  R9-weapp-probe.txt
)

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# Taro v4 / Vite 构建统一 Node 22（Node 24 下 Taro 直接失败）。
NODE22_BIN="${NODE22_BIN:-}"
if [ -z "$NODE22_BIN" ]; then
  NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | sort -V | tail -1)"
fi
[ -n "$NODE22_BIN" ] || { echo "ERROR: Node 22 bin not found (set NODE22_BIN)" >&2; exit 2; }
export PATH="$NODE22_BIN:$PATH"

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="9bea07233610aa00f36e1ff023c81e7c0b38bc88"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

LOG="$WORK/artifact.log"
: > "$LOG"
RC=0
note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; echo "ASSERT_FAIL: $*" >&2; RC=1; }

prov() { verify_lib_provenance "$ISSUE"; }

# finish <mode> <artifact-name> — write the repo-visible artifact and reconcile.
finish() { # mode artifact
  local mode=$1 name=$2 art="$OUT_DIR/$2" provline out lib_rc
  [ -n "$name" ] || { echo "ERROR: finish needs an artifact name" >&2; exit 2; }
  provline="$(prov)" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }
  { printf '%s\n' "$provline"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$RC" >> "$art"
    verify_lib_result fail >> "$art"
    echo "RESULT: FAIL ($mode)" >&2
    exit 1
  fi
  out="$(verify_lib_finish "$ISSUE" 2>&1)"
  lib_rc=$?
  if [ "$lib_rc" = "0" ]; then
    printf '%s\n' "$out" >> "$art"
  else
    # 兄弟产物尚未落盘：保留本行结果，九份齐备后由 `finalize` 重写对账块。
    printf 'LIB_CONTRACT=deferred(pending_artifacts)\n' >> "$art"
    printf 'RESULT: PASS\n' >> "$art"
  fi
  echo "RESULT: PASS ($mode)"
}

# run_vitest_row <row-id> [artifact] — 单文件定向用例（用例自身 emit 行 token）。
run_vitest_row() { # row [artifact]
  local row=$1 artifact=${2:-}
  local log="$WORK/$row.log" rc
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t "^$row" ) >"$log" 2>&1
  rc=$?
  echo "--- vitest -t '^$row ' (tail) ---"
  tail -n 25 "$log" || true
  # 用例 token（`R<n>_TOKEN=<int>`，由测试 process.stdout 输出）
  grep -E "^${row}_[A-Z0-9_]+=[0-9]+$" "$log" | sort -u >> "$LOG" || true
  verify_lib_emit "${row}_VITEST_EXIT=$rc" >> "$LOG" || RC=1
  if [ "$rc" != "0" ]; then
    fail "vitest -t '^$row ' 未通过（见 ${row}_VITEST_EXIT）"
    tail -n 60 "$log" >> "$LOG" || true
  fi
  if [ -z "$artifact" ]; then return 0; fi
  finish "${row,,}" "$artifact"
}

row_r1() { run_vitest_row R1 R1-return-missing-param.txt; }
row_r2() { run_vitest_row R2 R2-staff-receive-missing-param.txt; }
row_r3() { run_vitest_row R3 R3-return-settlement-missing-param.txt; }
row_r4() { run_vitest_row R4 R4-with-param-regression.txt; }
row_r5() { run_vitest_row R5 R5-staff-receive-instrument-fallback.txt; }

row_r6() {
  local log="$WORK/r6.log" rc files=0 no_undef
  for f in "$PAGE_RETURN" "$PAGE_RECEIVE" "$PAGE_SETTLEMENT"; do
    [ -f "$f" ] && files=$((files + 1))
  done
  ( cd "$FM" && heavy npx eslint src/pages/ReturnConfirm.jsx src/pages/StaffReceiveConfirm.jsx src/pages/ReturnSettlement.jsx ) >"$log" 2>&1
  rc=$?
  echo "--- eslint (tail) ---"
  tail -n 20 "$log" || true
  no_undef="$(grep -c 'no-undef' "$log" || true)"
  [ -n "$no_undef" ] || no_undef=0
  verify_lib_emit "R6_ESLINT_EXIT=$rc" >> "$LOG" || RC=1
  verify_lib_emit "R6_ESLINT_NO_UNDEF=$no_undef" >> "$LOG" || RC=1
  verify_lib_emit "R6_ESLINT_FILES=$files" >> "$LOG" || RC=1
  [ "$rc" = "0" ] || fail "ESLint 未通过（exit=$rc）"
  [ "$no_undef" = "0" ] || fail "ESLint 出现 no-undef（${no_undef} 处）"
  [ "$files" = "3" ] || fail "参与 lint 的改动文件数应为 3，实际 $files"
  finish r6 R6-eslint.txt
}

row_r7() {
  local log="$WORK/r7.log" rc
  ( cd "$FM" && heavy npm run build ) >"$log" 2>&1
  rc=$?
  echo "--- npm run build (tail) ---"
  tail -n 20 "$log" || true
  verify_lib_emit "R7_H5_BUILD_EXIT=$rc" >> "$LOG" || RC=1
  [ "$rc" = "0" ] || fail "Vite H5 构建失败（exit=$rc）"
  finish r7 R7-h5-build.txt
}

row_r8() {
  local log="$WORK/r8.log" rc passed_files failed_tokens
  ( cd "$FM" && heavy npm run smoke ) >"$log" 2>&1
  rc=$?
  echo "--- npm run smoke (tail) ---"
  tail -n 30 "$log" || true
  # vitest 汇总行：` Test Files  67 passed (67)`
  passed_files="$(grep -oE 'Test Files[[:space:]]+.*' "$log" | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | head -1 || true)"
  [ -n "$passed_files" ] || passed_files=0
  if [ "$passed_files" -gt 0 ]; then passed_files=1; else passed_files=0; fi
  failed_tokens="$(grep -cE '^[[:space:]]*Test Files[[:space:]]+.*[0-9]+ failed' "$log" || true)"
  [ -n "$failed_tokens" ] || failed_tokens=0
  verify_lib_emit "R8_SMOKE_EXIT=$rc" >> "$LOG" || RC=1
  verify_lib_emit "R8_SMOKE_PASSED_FILES_POSITIVE=$passed_files" >> "$LOG" || RC=1
  verify_lib_emit "R8_SMOKE_FAILED_TOKENS=$failed_tokens" >> "$LOG" || RC=1
  [ "$rc" = "0" ] || fail "全量冒烟失败（exit=$rc）"
  [ "$passed_files" = "1" ] || fail "冒烟汇总未出现通过文件数（新用例可能未被 include 收录）"
  [ "$failed_tokens" = "0" ] || fail "冒烟汇总出现 failed（${failed_tokens} 行）"
  finish r8 R8-smoke.txt
}

row_r9() {
  local log="$WORK/r9.log" rc native_tags bundles=0 page
  ( cd "$FM" && heavy npm run build:weapp ) >"$log" 2>&1
  rc=$?
  echo "--- npm run build:weapp (tail) ---"
  tail -n 20 "$log" || true

  native_tags="$( { grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FM/dist-weapp" --include='*.wxml' 2>/dev/null || true; } | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  native_tags="${native_tags:-0}"
  for page in return-confirm staff-receive-confirm return-settlement; do
    if [ -f "$FM/dist-weapp/pages-weapp/$page/index.js" ]; then bundles=$((bundles + 1)); fi
  done

  echo "--- wxml native-tag probe ---"
  if [ "$native_tags" = "0" ]; then
    echo "PROBE: no native HTML tags in dist-weapp/*.wxml (base.wxml excluded)"
  else
    { grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FM/dist-weapp" --include='*.wxml' 2>/dev/null || true; } | grep -v '/base.wxml$' || true
  fi
  echo "--- page bundle probe ---"
  for page in return-confirm staff-receive-confirm return-settlement; do
    if [ -f "$FM/dist-weapp/pages-weapp/$page/index.js" ]; then
      echo "PROBE: pages-weapp/$page/index.js present"
    else
      echo "PROBE: pages-weapp/$page/index.js MISSING"
    fi
  done

  verify_lib_emit "R9_WEAPP_BUILD_EXIT=$rc" >> "$LOG" || RC=1
  verify_lib_emit "R9_WEAPP_NATIVE_TAGS=$native_tags" >> "$LOG" || RC=1
  verify_lib_emit "R9_WEAPP_PAGE_BUNDLE=$bundles" >> "$LOG" || RC=1
  [ "$rc" = "0" ] || fail "weapp 构建失败（exit=$rc）"
  [ "$native_tags" = "0" ] || fail "weapp 产物出现原生 HTML 交互标签（${native_tags} 个 wxml）"
  [ "$bundles" = "3" ] || fail "三页 weapp bundle 应齐全，实际 $bundles"
  finish r9 R9-weapp-probe.txt
}

finalize() {
  local art tmp name out rc=0
  tmp="$WORK/finalize.tmp"
  for name in "${ARTIFACTS[@]}"; do
    art="$OUT_DIR/$name"
    if [ ! -s "$art" ]; then
      echo "MISSING:$name (run its row first)" >&2
      rc=1
      continue
    fi
    # 去掉上一轮的对账块（从第一行 LIB_CONTRACT 起），保留 provenance + 证据。
    awk '/^LIB_CONTRACT=/{exit} {print}' "$art" > "$tmp"
    cat "$tmp" > "$art"
    out="$(verify_lib_finish "$ISSUE" 2>&1)"
    printf '%s\n' "$out" >> "$art"
    if ! printf '%s\n' "$out" | grep -q '^RESULT: PASS$'; then
      echo "CONTRACT_FAIL:$name" >&2
      rc=1
    fi
  done
  if [ "$rc" = "0" ]; then
    echo "FINALIZE: PASS (${#ARTIFACTS[@]} artifacts reconciled)"
    exit 0
  fi
  echo "FINALIZE: FAIL" >&2
  exit 1
}

case "$MODE" in
  selfcheck)
    prov || exit 2
    verify_lib_finish "$ISSUE"
    exit $?
    ;;
  finalize) finalize ;;
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
  r7) row_r7 ;;
  r8) row_r8 ;;
  r9) row_r9 ;;
esac

exit $RC
