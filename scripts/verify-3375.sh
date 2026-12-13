#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3375.sh — Evidence Contract runner for #3375
#   [Sub-task of #3370] S3 乐器报损 3 页：固定 100vh 根层 + ScrollView 缺 overflowY
#
# 用法：bash scripts/verify-3375.sh <r1|r2|r3|r4|r5|r6|r7>
#
#   r1 → docs/evidence/3375/R1-loss-manage.txt   （列表页滚动容器三件套 + 末位记录行可点 + 页首容器外 + 两条负例）
#   r2 → docs/evidence/3375/R2-loss-detail.txt   （详情页同上 + 「恢复上架」末位可点）
#   r3 → docs/evidence/3375/R3-loss-register.txt （登记页同上 + 「提交丢失登记」末位可点 + 就地校验）
#   r4 → docs/evidence/3375/R4-weapp-shell.txt   （3 个 weapp 薄壳仍渲染同一共用页）
#   r5 → docs/evidence/3375/R5-neutral.txt       （weapp 副本零改动 + 既有夹具零改写 + 新用例/runner 已新增）
#   r6 → docs/evidence/3375/R6-smoke-2615.txt    （既有 #2615 渲染夹具单文件回归）
#   r7 → docs/evidence/3375/R7-eslint.txt        （3 个变更产品文件 ESLint no-undef=0）
#
# 约定：
#   * 产物写 stdout（合同命令 `bash scripts/verify-3375.sh rN > docs/evidence/3375/RN-*.txt`）。
#   * 首行 provenance（verify_lib_provenance 3375）、末行 RESULT: PASS|FAIL（verify_lib_finish 对账）。
#   * token 唯一来源 = Accepted Plan 的 `## Evidence Contract`；本脚本不复制期望值，只采集产物。
#   * 合同对账覆盖全部 R 行：首轮按 r6/r7/r5/r1/r2/r3/r4 顺序生成，第二轮复跑让 7 份产物都落到 PASS。
#   * 重命令（vitest / eslint）经 heavy-run.sh 取 host 锁，只覆盖单条命令（#2651）。
#   * jsdom 不做布局：几何观感由验收人力回执承接（Decision Lock D9），不以「构建通过」替代。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7) ;;
  *)
    sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3375
EDIR="$REPO/docs/evidence/$ISSUE"
FE="$REPO/frontend-mobile"
TEST_REL="scripts/page-smoke/h5-scroll-loss-3375.test.jsx"
SMOKE2615_REL="scripts/page-smoke/instrument-loss-2615.test.jsx"
BASE_REF="${BASE_REF:-origin/develop}"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

# node v22 (Taro/vitest toolchain); fall back to PATH when unavailable.
NODE_BIN=""
for cand in "$HOME/.nvm/versions/node/v22.23.5/bin" "$HOME/.nvm/versions/node/v22.22.3/bin" "$HOME/.nvm/versions/node/v22.21.1/bin"; do
  if [ -x "$cand/node" ]; then NODE_BIN="$cand"; break; fi
done
[ -n "$NODE_BIN" ] && export PATH="$NODE_BIN:$PATH"

mkdir -p "$EDIR"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

LOG="$WORK/artifact.log"
: > "$LOG"

note() { printf '%s\n' "$*" >> "$LOG"; }
infra() { echo "INFRA_MISSING:$*" >&2; exit 2; }
heavy() { if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-3600}" -- "$@"; else "$@"; fi; }

# collect_tokens <logfile> <PREFIX> — 采集 vitest 产物里出现的 PREFIX_* token 行
collect_tokens() {
  local log="$1" prefix="$2"
  grep -oE "${prefix}_[A-Z0-9_]+=[0-9]+" "$log" 2>/dev/null | sort -u >> "$LOG" || true
}

# run_vitest <test-name-filter> <outfile> — 单页定向执行（-t 只跑一行，产物一一对应）
run_vitest() {
  local name="$1" out="$2" rc=0
  ( cd "$FE" && heavy npx vitest run --config vitest.config.js "$TEST_REL" -t "$name" ) > "$out" 2>&1 || rc=$?
  return "$rc"
}

# ---------------------------------------------------------------------------
# r1/r2/r3 — 3 页滚动容器契约（jsdom render + fireEvent + screen）
# ---------------------------------------------------------------------------
row_page() { # PREFIX vitest-name log-prefix
  local prefix="$1" name="$2" log="$WORK/$1.log" rc=0
  run_vitest "$name" "$log" || rc=$?
  collect_tokens "$log" "$prefix"
  note "${prefix}_VITEST_EXIT=${rc}"
  if [ "$rc" != "0" ]; then
    note "ASSERT_FAIL: vitest exit=$rc"
    grep -E 'AssertionError|FAIL ' "$log" | head -5 >> "$LOG" 2>/dev/null || true
  fi
}

# ---------------------------------------------------------------------------
# r4 — weapp 薄壳（3 个 pages-weapp 薄壳渲染共用页）
# ---------------------------------------------------------------------------
row_r4() {
  local log="$WORK/r4.log" rc=0
  run_vitest 'h5-scroll-3375: weapp shells' "$log" || rc=$?
  collect_tokens "$log" 'WEAPP_SHELL'
  note "WEAPP_SHELL_VITEST_EXIT=${rc}"
  if [ "$rc" != "0" ]; then
    note "ASSERT_FAIL: vitest exit=$rc"
    grep -E 'AssertionError|FAIL ' "$log" | head -5 >> "$LOG" 2>/dev/null || true
  fi
}

# ---------------------------------------------------------------------------
# r5 — weapp 中性 / 既有夹具零改写 / 新用例与 runner 已新增（static）
# ---------------------------------------------------------------------------
row_r5() {
  local base weapp_changed smoke_modified test_added runner_added
  base="$(git merge-base "$BASE_REF" HEAD 2>/dev/null || echo HEAD)"
  note "R5_BASE=$(git rev-parse --short=12 "$base" 2>/dev/null || echo unknown)"

  weapp_changed="$(git diff --name-only "$base"..HEAD -- frontend-mobile/src/pages-weapp | wc -l | tr -d ' ')"
  smoke_modified="$(git diff --name-only "$base"..HEAD -- "frontend-mobile/$SMOKE2615_REL" | wc -l | tr -d ' ')"
  test_added=0
  runner_added=0
  if git diff --name-status "$base"..HEAD | grep -qE "^A[[:space:]]+frontend-mobile/$TEST_REL$"; then test_added=1; fi
  if git diff --name-status "$base"..HEAD | grep -qE "^A[[:space:]]+scripts/verify-$ISSUE\.sh$"; then runner_added=1; fi

  note "WEAPP_FILES_CHANGED=$weapp_changed"
  note "SMOKE_2615_MODIFIED=$smoke_modified"
  note "SMOKE_3375_ADDED=$test_added"
  note "VERIFY_SCRIPT_ADDED=$runner_added"

  [ "$weapp_changed" = "0" ] || note "ASSERT_FAIL: pages-weapp/** touched ($weapp_changed files)"
  [ "$smoke_modified" = "0" ] || note "ASSERT_FAIL: $SMOKE2615_REL modified"
  [ "$test_added" = "1" ] || note "ASSERT_FAIL: new case file not added"
  [ "$runner_added" = "1" ] || note "ASSERT_FAIL: runner not added"
}

# ---------------------------------------------------------------------------
# r6 — 既有 #2615 渲染夹具回归（原文件未改）
# ---------------------------------------------------------------------------
row_r6() {
  local log="$WORK/r6.log" rc=0
  ( cd "$FE" && heavy npx vitest run --config vitest.config.js "$SMOKE2615_REL" ) > "$log" 2>&1 || rc=$?
  note "SMOKE2615_VITEST_EXIT=${rc}"
  if [ "$rc" != "0" ]; then
    note "ASSERT_FAIL: existing fixture failed (exit=$rc)"
    grep -E 'AssertionError|FAIL ' "$log" | head -5 >> "$LOG" 2>/dev/null || true
  fi
}

# ---------------------------------------------------------------------------
# r7 — 变更产品文件 ESLint（no-undef 必须为 0）
# ---------------------------------------------------------------------------
row_r7() {
  local log="$WORK/r7.log" rc=0 files
  files=(src/pages/InstrumentLossManage.jsx src/pages/InstrumentLossDetail.jsx src/pages/InstrumentLossRegister.jsx)
  ( cd "$FE" && heavy npx eslint "${files[@]}" ) > "$log" 2>&1 || rc=$?
  local noundef
  noundef="$(grep -cE 'no-undef' "$log" 2>/dev/null || true)"
  note "ESLINT_EXIT=${rc}"
  note "ESLINT_NOUNDEF=${noundef:-0}"
  note "ESLINT_FILES=${#files[@]}"
  if [ "$rc" != "0" ] || [ "${noundef:-0}" != "0" ]; then
    note "ASSERT_FAIL: eslint exit=$rc no-undef=$noundef"
    head -20 "$log" >> "$LOG" 2>/dev/null || true
  fi
}

case "$MODE" in
  r1) row_page LOSS_MANAGE 'h5-scroll-3375: LossManage' ;;
  r2) row_page LOSS_DETAIL 'h5-scroll-3375: LossDetail' ;;
  r3) row_page LOSS_REGISTER 'h5-scroll-3375: LossRegister' ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
  r7) row_r7 ;;
esac

# ---------------------------------------------------------------------------
# artifact = provenance + tokens + 合同对账 + RESULT
#
# 产物同时写到仓库可见路径（合同路径）与 stdout：
#   * 合同命令是 `... r1 > docs/evidence/3375/R1-loss-manage.txt`，外层重定向会在
#     进程启动时把该文件截断；若对账时读取空文件会误判 `BAD_ARTIFACT:empty`。
#   * 因此在**对账之后**才原子写入文件，使下一轮对账读到上一轮的完整内容。
# ---------------------------------------------------------------------------
case "$MODE" in
  r1) ART_REL="R1-loss-manage.txt" ;;
  r2) ART_REL="R2-loss-detail.txt" ;;
  r3) ART_REL="R3-loss-register.txt" ;;
  r4) ART_REL="R4-weapp-shell.txt" ;;
  r5) ART_REL="R5-neutral.txt" ;;
  r6) ART_REL="R6-smoke-2615.txt" ;;
  r7) ART_REL="R7-eslint.txt" ;;
esac

ART="$WORK/artifact.txt"
{ verify_lib_provenance "$ISSUE" || { echo "INFRA: provenance failed" >&2; exit 2; }; cat "$LOG"; } > "$ART"

lib_rc=0
verify_lib_finish "$ISSUE" > "$WORK/lib.txt" 2>&1 || lib_rc=$?
cat "$WORK/lib.txt" >> "$ART"

cat "$ART" > "$EDIR/$ART_REL"
cat "$ART"

rc=0
grep -q '^ASSERT_FAIL' "$LOG" && rc=1
[ "$lib_rc" = "0" ] || rc=1
exit "$rc"
