#!/usr/bin/env bash
# batch-gate.sh — 批次级全量 gate：整批只跑一次全量测试，供各 Issue 计划引用。
#
# 背景（Owner 2026-11-26）：逐 Issue 跑全量 `go test ./...`（且 P5 还要跑
# baseline 第二遍）耗时 10–30 分钟/单，严重压吞吐。改为：
#   - 单 Issue gate：`go build ./...` + 定向测试 + 编译冒烟（≈3–4 分钟）
#   - 批次 gate：一批合并到集成分支后跑一次全量，产出本文件；计划用
#     `### Batch Gate Reference` 引用它，pre-ready 的 P5 直接采信（不再重跑）。
#
# Usage:
#   bash scripts/batch-gate.sh [--batch <id>] [--cmd <cmd>] [--timeout <dur>]
#                              [--baseline <ref>] [--dry-run]
#
# 产物：docs/evidence/batch/<id>/full-gate.txt（首行 provenance）
# 输出：PASS 时追加可直接粘贴进计划的 `### Batch Gate Reference` 块
#
# #3315：默认命令委托给 `scripts/gate.sh`（全量唯一入口，固定包串行 `-p 1`）。
# 并行度只在 gate.sh 里定义一次；此处不得再写 `-p`，否则又会出现两套口径
# （共享 run 库的 handlers 与 services/database 并行会 FORCE 断开对方连接）。
#
# #3345：委托必须带 `--stream`。不带时 gate.sh 把被测命令输出整体收进自己的
# `--log`，本脚本捕获的 `$LOG` 里没有任何 `--- FAIL:` / `FAIL <pkg>` 行，失败
# 统计与基线差分全部落空（`--baseline` 会恒判 GATE PASS）。判定改为 fail-closed：
# 「日志里没有可归因失败行」「套件被外层 timeout 裁断」与「baseline 差分没跑成」
# 都不再 PASS（三者都不可归因）；引用块只在 PASS 时打印，避免假绿穿到
# `### Batch Gate Reference`。
set -uo pipefail

BATCH=""
CMD='bash scripts/gate.sh --stream'
TIMEOUT="45m"
BASELINE=""
DRY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --batch) BATCH="${2:-}"; shift 2 ;;
    --cmd) CMD="${2:-}"; shift 2 ;;
    --timeout) TIMEOUT="${2:-}"; shift 2 ;;
    --baseline) BASELINE="${2:-}"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repo" >&2; exit 2; }
cd "$REPO_ROOT"

SHA="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=9 HEAD)"
[ -n "$BATCH" ] || BATCH="$(date -u +%Y%m%d-%H%M)-$SHORT"
OUT_DIR="docs/evidence/batch/$BATCH"
OUT_FILE="$OUT_DIR/full-gate.txt"

if [ "$DRY" = "1" ]; then
  echo "DRY_RUN=1"
  echo "COMMAND=$CMD"
  echo "HEAD=$SHA"
  echo "ARTIFACT=$OUT_FILE"
  exit 0
fi

DIRTY="$(git status --porcelain | grep -vE '^\?\?' | head -1 || true)"
if [ -n "$DIRTY" ]; then
  echo "working tree not clean: $DIRTY" >&2
  exit 2
fi

mkdir -p "$OUT_DIR"
LOG="$OUT_DIR/full-gate.log"
START=$(date +%s)
timeout "$TIMEOUT" bash -c "$CMD" >"$LOG" 2>&1
RC=$?
DUR=$(( $(date +%s) - START ))

# Flaky guard: rerun failing packages once in isolation; tests that pass there are
# recorded as FLAKY_TESTS and excluded from NEW failures (never silently ignored).
# #3315: 定义必须出现在调用之前 —— 调用写在定义之前时 bash 报
# `rerun_flaky: command not found`，FLAKY 恒为空，守卫会静默失效。
rerun_flaky() { # logfile -> echoes "TEST:name" tokens that pass on rerun
  local log="$1"
  local pkgs
  pkgs=$(grep -E '^FAIL[[:space:]]+tuneloop-backend/' "$log" | awk '{print $2}' | sed 's#tuneloop-backend/\(.*\)#./\1#' | sort -u)
  local tests
  tests=$(grep -E '^--- FAIL:' "$log" | sed -E 's/^--- FAIL: ([^ ]+).*/\1/' | sort -u)
  [ -n "$pkgs" ] || return 0
  for pk in $pkgs; do
    ( cd backend && go test "$pk" -count=1 -timeout 15m ) >"$OUT_DIR/rerun-$(basename "$pk").log" 2>&1
    for t in $tests; do
      grep -qE "^--- PASS: $t([[:space:]]|$)" "$OUT_DIR/rerun-$(basename "$pk").log" && echo "TEST:$t"
    done
  done
}

FLAKY=""
if [ "$RC" != "0" ]; then
  FLAKY=$(rerun_flaky "$LOG" | sort -u)
fi

fail_set() {
  {
    grep -E '^--- FAIL:' "$1" 2>/dev/null | sed -E 's/^--- FAIL: ([^ ]+).*/TEST:\1/'
    grep -E '^FAIL[[:space:]]' "$1" 2>/dev/null | sed -E 's/^FAIL[[:space:]]+([^[:space:]]+).*/PKG:\1/'
    grep -E '^panic:' "$1" 2>/dev/null | sed 's/^/PANIC:/'
  } | sort -u
}

BASE_FAILS=0
NEW_FAILS=""
# #3345: 差分是否「真的跑过」必须显式记录 —— worktree 建不出来时
# BASE_FAILS=0 + NEW_FAILS 为空与「两侧完全一致」不可区分，不能当作 PASS。
BASELINE_OK=0
if [ -n "$BASELINE" ]; then
  BASE_WT="$(mktemp -d)"
  if git worktree add --detach "$BASE_WT" "$BASELINE" >/dev/null 2>&1; then
    BASELINE_OK=1
    ( cd "$BASE_WT" && timeout "$TIMEOUT" bash -c "$CMD" ) >"$OUT_DIR/full-gate-baseline.log" 2>&1
    BASE_FAILS=$(fail_set "$OUT_DIR/full-gate-baseline.log" | wc -l | tr -d ' ')
    NEW_FAILS=$(comm -23 <(fail_set "$LOG") <(fail_set "$OUT_DIR/full-gate-baseline.log") || true)
    if [ -n "$FLAKY" ]; then
      NEW_FAILS=$(printf '%s\n' "$NEW_FAILS" | grep -vxF -f <(printf '%s\n' "$FLAKY") || true)
    fi
    git worktree remove --force "$BASE_WT" >/dev/null 2>&1 || rm -rf "$BASE_WT"
  else
    rm -rf "$BASE_WT"
    echo "WARN: cannot create baseline worktree for $BASELINE; baseline diff skipped" >&2
  fi
fi

FAILS=$(grep -cE '^(--- FAIL|FAIL[[:space:]])' "$LOG" 2>/dev/null || true)
PANICS=$(grep -c '^panic:' "$LOG" 2>/dev/null || true)
[ -n "$FAILS" ] || FAILS=0
[ -n "$PANICS" ] || PANICS=0
# #3345: 可归因失败行的存在性（不是计数）决定「失败能否被解释」。
LOG_FAIL_LINES=$(fail_set "$LOG" | wc -l | tr -d ' ')
[ -n "$LOG_FAIL_LINES" ] || LOG_FAIL_LINES=0

{
  printf '# build=1.0.%s # commit=%s # dirty=false\n' "$SHORT" "$SHA"
  printf 'GENERATED_AT_HEAD=%s\n' "$SHA"
  printf 'BATCH=%s\n' "$BATCH"
  printf 'COMMAND=%s\n' "$CMD"
  printf 'FULL_SUITE_EXIT=%s\n' "$RC"
  printf 'FAIL_COUNT=%s\n' "$FAILS"
  printf 'PANIC_COUNT=%s\n' "$PANICS"
  printf 'DURATION_SEC=%s\n' "$DUR"
  printf 'TIMEOUT=%s\n' "$TIMEOUT"
  if [ -n "$BASELINE" ]; then
    printf 'BASELINE=%s\n' "$BASELINE"
    printf 'BASELINE_FAIL_COUNT=%s\n' "$BASE_FAILS"
    printf 'FULL_GATE_NEW_FAILURES=%s\n' "$(printf '%s' "$NEW_FAILS" | grep -c . || true)"
    printf 'NEW_PANIC_COUNT=%s\n' "$(printf '%s' "$NEW_FAILS" | grep -c '^PANIC:' || true)"
    printf 'FLAKY_TESTS=%s\n' "$(printf '%s' "$FLAKY" | tr '\n' ',' )"
    printf 'NEW_FAILURES=%s\n' "$(printf '%s' "$NEW_FAILS" | tr '\n' ',' )"
  fi
} > "$OUT_FILE"

cat "$OUT_FILE"
echo

# #3345（Round 1 审计 Bug 1）：外层 `timeout` 裁断（124=SIGTERM 超时，
# 137=SIGKILL/KILL）说明套件没跑完，此时日志里的失败行只覆盖被裁断前的片段，
# 不能代表全套件结果 —— 与「日志无可归因失败行」同层 fail-closed，不得进入
# baseline 放行分支（裁断前打印的既有失败会让「未跑完」被判成「无新失败」，
# 并产出可被计划引用的 `### Batch Gate Reference`）。
if [ "$RC" = "124" ] || [ "$RC" = "137" ]; then
  echo "GATE FAILED (rc=$RC): full suite was truncated by --timeout $TIMEOUT (incomplete run is not attributable; baseline diff cannot excuse it)" >&2
  exit "$RC"
fi

# #3345 判定（顺序即优先级，全部 fail-closed）：
#   RC == 0                              -> PASS
#   被外层 timeout 裁断（124/137）         -> FAIL（不可归因，见上方守卫）
#   日志无可归因失败行                    -> FAIL（构建失败 / 超时 / 输出去向又变了）
#   --baseline 但 baseline 差分没跑成      -> FAIL（不可归因不得当「无新失败」）
#   --baseline 且无新失败                  -> PASS（既有失败放行）
#   其余                                  -> FAIL
VERDICT_PASS=0
if [ "$RC" = "0" ]; then
  VERDICT_PASS=1
  echo "GATE PASS (rc=0)" >&2
elif [ "$LOG_FAIL_LINES" = "0" ]; then
  echo "GATE FAILED (rc=$RC): no attributable failure lines in $LOG (build failure, timeout, or swallowed output)" >&2
  exit "$RC"
elif [ -n "$BASELINE" ] && [ "$BASELINE_OK" != "1" ]; then
  echo "GATE FAILED (rc=$RC): baseline diff unavailable for $BASELINE (baseline worktree could not be created)" >&2
  exit "$RC"
elif [ -n "$BASELINE" ] && [ -z "$(printf '%s' "$NEW_FAILS" | grep . || true)" ]; then
  VERDICT_PASS=1
  echo "GATE PASS (baseline-diff: no new failures; rc=$RC is pre-existing)" >&2
else
  echo "GATE FAILED (rc=$RC): see $LOG" >&2
  exit "$RC"
fi

# #3345：引用块是 P15 的唯一证据形态，只在 PASS 时打印。失败时 full-gate.txt
# 仍然写出（诊断不丢），但不得产出可被计划引用的「无新失败」块。
if [ "$VERDICT_PASS" = "1" ]; then
  echo '--- paste into the plan ---'
  cat <<EOF
### Batch Gate Reference

- batch: $BATCH
- source: $OUT_FILE
- source_tree: $SHA
- result: FULL_SUITE_EXIT=$RC FAIL_COUNT=$FAILS PANIC_COUNT=$PANICS${BASELINE:+ FULL_GATE_NEW_FAILURES=$(printf '%s' "$NEW_FAILS" | grep -c . || true) NEW_PANIC_COUNT=$(printf '%s' "$NEW_FAILS" | grep -c '^PANIC:' || true) BASELINE_FAIL_COUNT=$BASE_FAILS}
- timeout: $TIMEOUT
- marker: BATCH_GATE_REF_OK
EOF
fi
exit 0
