#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3037.sh — 证据生成器（#3037 scan-bind-code.sh 终态快照再生成）
#
# 用法：bash scripts/verify-3037.sh <r1|r2|r3>
#   r1  docs/evidence/3037/R1-self-test.txt    --self-test 11 夹具：既有 10 token 不回归
#                                             + 终态写盘 / 漂移不写 / 显式重建 / 头注派生 / 用法
#   r2  docs/evidence/3037/R2-real-repo.txt    真实仓库（副本隔离）--write-baseline 终态再生成：
#                                             行集合不变 + 幂等 + 真实基线未被改动 + --check 绿
#   r3  docs/evidence/3037/R3-red-green.txt    红绿：把落盘条件回退为修前形态（tmp/ 副本）
#                                             → BASELINE_WRITTEN=0 且 --check 仍红；
#                                             原脚本 → BASELINE_WRITTEN=1 且 --check 绿
#
# 约定（Accepted Plan Rev.1）：
#   * 只改 scripts/scan-bind-code.sh；本脚本与证据产物是本单的执行器，不改闸门口径。
#   * 真实基线 docs/ops/bind-handwritten-baseline.txt 一律不写：r2/r3 全部用 tmp/ 副本。
#   * Provenance（P14）：产物首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=false`，
#     末行 `RESULT: PASS|FAIL`；任何断言失败 → 末行 RESULT: FAIL 且 exit 1。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *)
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3037
EVIDENCE_DIR="docs/evidence/$ISSUE"
SCAN="scripts/scan-bind-code.sh"
REAL_BASELINE="docs/ops/bind-handwritten-baseline.txt"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

FIX_REF="${FIX_REF:-$(git rev-parse HEAD)}"
FIX_SHA="$(git rev-parse "$FIX_REF")"
FIX_SHORT="$(git rev-parse --short "$FIX_REF")"
HEAD_SHA="$(git rev-parse HEAD)"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" 2>/dev/null)" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

if [ "$DIRTY" = "true" ]; then
  echo "EVIDENCE_DIRTY: 工作树有 $EVIDENCE_DIR 之外的未提交改动 —— 先提交 fix，再从该 commit 生成证据" >&2
  exit 1
fi

FAILED=0
provenance() {
  echo "$PROV"
  echo "GENERATED_AT_HEAD=$HEAD_SHA"
}
metric() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -1; }
report() { # <expected_token>... — 任一 token 缺失或取值不符 → FAILED=1
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$WORK/out.log" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >&2
    FAILED=1
  fi
}
finish() {
  if [ "$FAILED" = "0" ]; then
    echo "RESULT: PASS"
  else
    echo "RESULT: FAIL"
    exit 1
  fi
}

run_scan() { # <baseline-file> <scan-root> <args...>
  local baseline="$1" root="$2"; shift 2
  BIND_SCAN_ROOT="$root" \
  BIND_ANCHORS_FILE="$REPO/docs/ops/bind-exit-anchors.txt" \
  BIND_BASELINE_FILE="$baseline" \
    bash "$REPO/$SCAN" "$@"
}

case "$MODE" in
  r1)
    provenance
    bash "$SCAN" --self-test > "$WORK/out.log" 2>&1
    self_rc=$?
    cat "$WORK/out.log"
    echo "SELFTEST_RC=$self_rc"
    [ "$self_rc" = "0" ] || FAILED=1
    report \
      'SELFTEST_EXIT=0' \
      'SELF_TEST_HANDWRITTEN_RED=1' \
      'SELF_TEST_MIXED_RED=1' \
      'SELF_TEST_UNHANDLED_RED=2' \
      'SELF_TEST_FALSE_ATTACH=0' \
      'SELF_TEST_EXIT_VIOLATION=1' \
      'SELF_TEST_BINDMSG_OK=1' \
      'SELF_TEST_CLEAN_FIXTURE_EXIT=0' \
      'SELF_TEST_TERMINAL_WRITE=1' \
      'SELF_TEST_TERMINAL_CHECK=0' \
      'SELF_TEST_DRIFT_NO_WRITE=1' \
      'SELF_TEST_DRIFT_RED=1' \
      'SELF_TEST_REBUILD=1' \
      'SELF_TEST_HEADER_NO_HARDCODE=1' \
      'USAGE_FLAG=1'
    finish
    ;;

  r2)
    provenance
    # ── 前置条件（损坏输入拒绝）────────────────────────────────────────────
    precondition_fail=0
    [ -r "$SCAN" ] || precondition_fail=1
    bash "$SCAN" --self-test > "$WORK/pretest.log" 2>&1 || precondition_fail=1
    for tok in 'SELF_TEST_DETECTED=1' 'SELF_TEST_CLEAN=0' 'SELF_TEST_HANDWRITTEN_RED=1' \
               'SELF_TEST_MIXED_RED=1' 'SELF_TEST_UNHANDLED_RED=2' 'SELF_TEST_FALSE_ATTACH=0' \
               'SELF_TEST_EXIT_VIOLATION=1' 'SELF_TEST_BINDMSG_OK=1' \
               'SELF_TEST_CLEAN_FIXTURE_EXIT=0' 'SELFTEST_EXIT=0'; do
      grep -Fq -- "$tok" "$WORK/pretest.log" || precondition_fail=1
    done
    real_check_rc=0
    run_scan "$REPO/$REAL_BASELINE" "$REPO" --check > "$WORK/real-check.log" 2>&1 || real_check_rc=$?
    [ "$real_check_rc" = "0" ] || precondition_fail=1
    echo "PRECONDITION_FAIL=$precondition_fail"
    [ "$precondition_fail" = "0" ] || FAILED=1

    # ── 真实仓库终态再生成（副本隔离）──────────────────────────────────────
    baseline_copy="$WORK/baseline.txt"
    cp "$REPO/$REAL_BASELINE" "$baseline_copy" || FAILED=1
    real_sha_before="$(sha256sum "$REPO/$REAL_BASELINE" | awk '{print $1}')"
    pre_anchors="$(awk -F'\t' '!/^#/ && NF {print $1}' "$baseline_copy" | sort)"

    run_scan "$baseline_copy" "$REPO" --write-baseline > "$WORK/write1.log" 2>&1
    write_exit=$?
    echo "WRITE_EXIT=$write_exit"
    written="$(metric "$(cat "$WORK/write1.log")" BASELINE_WRITTEN)"
    echo "BASELINE_WRITTEN=${written:-}"
    [ "$write_exit" = "0" ] && [ "$written" = "1" ] || FAILED=1

    baseline_rows="$(awk -F'\t' '!/^#/ && NF' "$baseline_copy" | wc -l | tr -d ' ')"
    post_anchors="$(awk -F'\t' '!/^#/ && NF {print $1}' "$baseline_copy" | sort)"
    rows_equal=0
    [ "$pre_anchors" = "$post_anchors" ] && rows_equal=1
    echo "BASELINE_ROWS=$baseline_rows"
    echo "ROWS_EQUAL=$rows_equal"
    [ "$rows_equal" = "1" ] || FAILED=1

    run_scan "$baseline_copy" "$REPO" --check > "$WORK/check.log" 2>&1
    check_exit=$?
    echo "CHECK_EXIT=$check_exit"
    check_diff="$(metric "$(cat "$WORK/check.log")" BASELINE_DIFF)"
    echo "BASELINE_DIFF=${check_diff:-}"
    [ "$check_exit" = "0" ] && [ "$check_diff" = "0" ] || FAILED=1

    cp "$baseline_copy" "$WORK/baseline.first.txt"
    run_scan "$baseline_copy" "$REPO" --write-baseline > "$WORK/write2.log" 2>&1
    idempotent=0
    cmp -s "$WORK/baseline.first.txt" "$baseline_copy" && idempotent=1
    echo "REGEN_IDEMPOTENT=$idempotent"
    [ "$idempotent" = "1" ] || FAILED=1

    real_sha_after="$(sha256sum "$REPO/$REAL_BASELINE" | awk '{print $1}')"
    untouched=0
    [ "$real_sha_before" = "$real_sha_after" ] && untouched=1
    if [ -n "$(git status --porcelain -- "$REAL_BASELINE" 2>/dev/null)" ]; then
      untouched=0
    fi
    echo "REAL_BASELINE_UNTOUCHED=$untouched"
    [ "$untouched" = "1" ] || FAILED=1
    finish
    ;;

  r3)
    provenance
    # ── 夹具：drift + terminal（基线含已消失锚点，实时站点全部 COMPLIANT）────
    fixture="$WORK/fixture"
    mkdir -p "$fixture/backend/handlers" "$fixture/red" "$fixture/green"
    cat > "$fixture/backend/handlers/sample.go" <<'GO'
package handlers

func TerminalBind(c *gin.Context) {
	var req struct{ Name string `json:"name"` }
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
}
GO
    printf '# fixture baseline\nsample.go:GoneHandler\tVIOLATION_PURE\tcode=40001\tline=1\n' \
      > "$fixture/red/baseline.txt"
    cp "$fixture/red/baseline.txt" "$fixture/green/baseline.txt"

    # ── 回退副本：把落盘条件退回修前形态（仅 freeze）───────────────────────
    reverted="$WORK/scan-bind-code-reverted.sh"
    cp "$SCAN" "$reverted" || exit 2
    python3 - "$reverted" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
src = path.read_text()
old = """if mode != 'check' and bootstrap:
    if not baseline_rows and live_handwritten:
        write_kind = 'freeze'
    elif mode == 'write' and baseline_rows and not live_handwritten and not baseline_missing:
        write_kind = 'terminal'
    elif mode == 'write' and rebuild_anchors and (baseline_missing or handwritten_new):
        write_kind = 'rebuild'"""
new = """if mode != 'check' and bootstrap and not baseline_rows and live_handwritten:
    write_kind = 'freeze'"""
if old not in src:
    print('REVERT_PATTERN_NOT_FOUND', file=sys.stderr)
    sys.exit(3)
path.write_text(src.replace(old, new, 1))
print('REVERT_APPLIED=1')
PY
    revert_rc=$?
    [ "$revert_rc" = "0" ] || FAILED=1

    run_reverted() { # <baseline> <args...>
      local baseline="$1"; shift
      BIND_SCAN_ROOT="$fixture" \
      BIND_ANCHORS_FILE="$WORK/no-anchors.txt" \
      BIND_BASELINE_FILE="$baseline" \
        bash "$reverted" "$@"
    }

    run_reverted "$fixture/red/baseline.txt" --write-baseline --rebuild-anchors > "$WORK/red-write.log" 2>&1
    red_written="$(metric "$(cat "$WORK/red-write.log")" BASELINE_WRITTEN)"
    echo "RED_BASELINE_WRITTEN=${red_written:-}"
    [ "$red_written" = "0" ] || FAILED=1

    red_check_rc=0
    run_reverted "$fixture/red/baseline.txt" --check > "$WORK/red-check.log" 2>&1 || red_check_rc=$?
    echo "RED_CHECK_EXIT=$red_check_rc"
    [ "$red_check_rc" = "1" ] || FAILED=1

    BIND_SCAN_ROOT="$fixture" \
    BIND_ANCHORS_FILE="$WORK/no-anchors.txt" \
    BIND_BASELINE_FILE="$fixture/green/baseline.txt" \
      bash "$SCAN" --write-baseline --rebuild-anchors > "$WORK/green-write.log" 2>&1
    green_written="$(metric "$(cat "$WORK/green-write.log")" BASELINE_WRITTEN)"
    echo "GREEN_BASELINE_WRITTEN=${green_written:-}"
    [ "$green_written" = "1" ] || FAILED=1

    green_check_rc=0
    BIND_SCAN_ROOT="$fixture" \
    BIND_ANCHORS_FILE="$WORK/no-anchors.txt" \
    BIND_BASELINE_FILE="$fixture/green/baseline.txt" \
      bash "$SCAN" --check > "$WORK/green-check.log" 2>&1 || green_check_rc=$?
    echo "GREEN_CHECK_EXIT=$green_check_rc"
    [ "$green_check_rc" = "0" ] || FAILED=1
    finish
    ;;
esac
