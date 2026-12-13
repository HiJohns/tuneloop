#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3345.sh — evidence runner for #3345
#   batch-gate.sh 委托 gate.sh 后未带 --stream → 被测命令输出全被 gate.sh 收进
#   自己的 --log，batch-gate 捕获的日志里没有 `--- FAIL:` / `FAIL <pkg>` 行 →
#   失败统计与基线差分全空 → `--baseline` 恒判 GATE PASS（假绿）。
#
# 用法：bash scripts/verify-3345.sh <r1|r2|r3>
#   r1  docs/evidence/3345/R1-wiring.txt
#       接线与耦合断言：默认命令带 --stream、并行度仍只在 gate.sh 定义、
#       verify-3315.sh 的精确匹配断言已同批改为 stream、语法检查、文档机器块。
#   r2  docs/evidence/3345/R2-stream.txt
#       默认命令端到端透传失败行：夹具仓里用真实 batch-gate.sh 跑桩 gate，
#       失败行进入自身日志并被统计；修前版本（claim-base 的 base_sha）统计为 0。
#   r3  docs/evidence/3345/R3-verdict.txt
#       判定 fail-closed：只打 token 的 gate + --baseline 不得 PASS、baseline
#       不可用不得 PASS、外层 timeout 裁断（套件没跑完）不得 PASS、两侧同败仍
#       PASS、新失败必须非 0、全绿 PASS + 引用块；以及修前版本在上述假绿场景
#       下的红证（同一夹具，修前 rc=0）。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 全部场景都是桩 + 夹具仓，零真实 go build/go test；桩 `go` 只做存在性兜底，
#     绝不输出 `--- PASS:`（否则 rerun_flaky 会把失败判成 flaky）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *)
    sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3345
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
DOC="docs/ops/gate-wave-budget.md"
BATCH="scripts/batch-gate.sh"
V3315="scripts/verify-3315.sh"
CLAIM_BASE="$OUT_DIR/claim-base.json"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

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

# ---------------------------------------------------------------------------
# 修前版本（不可变历史对象；禁止用当前文件反推）
#   claim-base.json 的 base_sha → BP_LEGACY_REF → merge-base HEAD origin/develop
# ---------------------------------------------------------------------------
legacy_ref() {
  local ref=""
  if [ -f "$CLAIM_BASE" ] && command -v jq >/dev/null 2>&1; then
    ref="$(jq -r '.base_sha // empty' "$CLAIM_BASE" 2>/dev/null)"
  fi
  [ -n "$ref" ] || ref="${BP_LEGACY_REF:-}"
  if [ -z "$ref" ]; then
    ref="$(git merge-base HEAD origin/develop 2>/dev/null || true)"
  fi
  [ -n "$ref" ] || return 2
  printf '%s\n' "$ref"
}

make_legacy() { # dest
  local dest="$1" ref
  ref="$(legacy_ref)" || { echo "ERROR: cannot resolve legacy ref for #$ISSUE" >&2; return 2; }
  git show "$ref:scripts/batch-gate.sh" >"$dest" 2>/dev/null \
    || { echo "ERROR: cannot read $ref:scripts/batch-gate.sh (no fabricated red evidence)" >&2; return 2; }
  chmod +x "$dest"
  printf 'LEGACY_REF=%s\n' "$ref"
}

# ---------------------------------------------------------------------------
# 夹具仓：git init + 一次 commit；桩脚本保持未跟踪（batch-gate 的 clean 检查
# 只过滤 `^??`，未跟踪桩不会触发 `working tree not clean`）。
# ---------------------------------------------------------------------------
GIT_ID=(-c user.name=verify-3345 -c user.email=verify-3345@example.invalid)

make_fixture() { # dir
  local d="$1"
  mkdir -p "$d/scripts"
  git -C "$d" init -q -b develop || return 2
  printf 'fixture\n' >"$d/README"
  git -C "$d" "${GIT_ID[@]}" add README || return 2
  git -C "$d" "${GIT_ID[@]}" commit -qm init || return 2
}

write_stubs() { # dir
  local d="$1"
  cat >"$d/scripts/gate.sh" <<'STUB'
#!/usr/bin/env bash
# 桩 gate.sh：只有收到 --stream 才把失败行打到 stdout（模拟 #3338 的真实语义）。
stream=0
for a in "$@"; do
  [ "$a" = "--stream" ] && stream=1
done
[ "$stream" = "1" ] || exit 1
printf '%s\n' '--- FAIL: TestProbe (0.00s)'
printf 'FAIL\ttuneloop-backend/handlers\t12.5s\n'
exit 1
STUB
  cat >"$d/gate-fail.sh" <<'STUB'
#!/usr/bin/env bash
# 桩 gate：HEAD 有 .stub-newfail 标记时换一个「新失败」，baseline 树没有该标记。
if [ -f .stub-newfail ]; then
  printf '%s\n' '--- FAIL: TestBrandNew (0.00s)'
else
  printf '%s\n' '--- FAIL: TestProbe (0.00s)'
fi
printf 'FAIL\ttuneloop-backend/handlers\t12.5s\n'
exit 1
STUB
  cat >"$d/gate-token.sh" <<'STUB'
#!/usr/bin/env bash
# 桩 gate：只打 token、不打失败行（复现被 gate.sh 自吞输出后的形态）。
printf '%s\n' 'FULL_SUITE_EXIT=1' 'RESULT: FAIL'
exit 1
STUB
  cat >"$d/gate-green.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' 'FULL_SUITE_EXIT=0' 'RESULT: PASS'
exit 0
STUB
  cat >"$d/gate-slow.sh" <<'STUB'
#!/usr/bin/env bash
# 桩 gate：先打一条与基线相同的失败行，再挂起 —— 复现「外层 timeout 裁断」
# （rc=124）时日志里已含可归因失败行、但套件并未跑完的形态。
printf '%s\n' '--- FAIL: TestProbe (0.00s)'
printf 'FAIL\ttuneloop-backend/handlers\t12.5s\n'
sleep 10
exit 1
STUB
  # batch-gate 用 `bash -c "$CMD"` 执行命令字符串：桩必须可执行，否则会因
  # `Permission denied` 产生「空日志」，把场景偷换成 rc=127 而不是被测语义。
  chmod +x "$d/scripts/gate.sh" "$d/gate-fail.sh" "$d/gate-token.sh" "$d/gate-green.sh" "$d/gate-slow.sh"
}

make_stub_go() { # dir
  local d="$1"
  mkdir -p "$d"
  cat >"$d/go" <<'STUB'
#!/usr/bin/env bash
# 确定性 stub go：永不执行真实构建/测试，永不输出 `--- PASS:`。
exit 1
STUB
  chmod +x "$d/go"
}

run_batch() { # label script id cmd baseline [timeout]
  local label="$1" script="$2" id="$3" cmd="$4" base="${5:-}" tmo="${6:-}"
  local args=(--batch "$id")
  [ -n "$cmd" ] && args+=(--cmd "$cmd")
  [ -n "$base" ] && args+=(--baseline "$base")
  [ -n "$tmo" ] && args+=(--timeout "$tmo")
  ( cd "$FIX" && PATH="$STUB_BIN:$PATH" bash "$script" "${args[@]}" ) \
    >"$WORK/$label.out" 2>"$WORK/$label.err"
  printf '%s' "$?" >"$WORK/$label.rc"
}

rc_of() { cat "$WORK/$1.rc" 2>/dev/null || printf '255'; }
has_ref_block() { grep -qF '### Batch Gate Reference' "$WORK/$1.out" 2>/dev/null && printf '1' || printf '0'; }
has_pass_marker() { grep -qF 'GATE PASS' "$WORK/$1.err" 2>/dev/null && printf '1' || printf '0'; }
artifact_of() { printf '%s' "$FIX/docs/evidence/batch/$1/full-gate.txt"; }
artifact_value() { # id key
  local f
  f="$(artifact_of "$1")"
  sed -n "s/^$2=//p" "$f" 2>/dev/null | head -1
}
count_fail_lines() { # file
  local n
  n="$(grep -cE '^(--- FAIL:|FAIL[[:space:]])' "$1" 2>/dev/null || true)"
  [ -n "$n" ] || n=0
  printf '%s' "$n"
}

FIX=""
STUB_BIN=""

# ---------------------------------------------------------------------------
# R1 — 接线与耦合断言（静态；不跑真实套件）
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || exit 2

  local dry_cmd
  dry_cmd="$(bash "$BATCH" --dry-run 2>&1 | sed -n 's/^COMMAND=//p' | head -1)"
  want R1_DRYRUN_CMD_STREAM 1 "$([ "$dry_cmd" = "bash scripts/gate.sh --stream" ] && echo 1 || echo 0)"

  local nonunit
  nonunit="$(grep -ohE -- '-p[[:space:]]+[0-9]+' "$BATCH" 2>/dev/null \
    | awk '{print $2}' | grep -vx '1' | wc -l | tr -d ' ')"
  [ -n "$nonunit" ] || nonunit=0
  want R1_NO_NONUNIT_PARALLEL 1 "$([ "$nonunit" = "0" ] && echo 1 || echo 0)"
  printf 'batch_gate_nonunit_parallel=%s\n' "$nonunit"

  local gate_cmd own_p1=0
  gate_cmd="$(bash scripts/gate.sh --print 2>&1 | sed -n 's/^FULL_GATE_CMD=//p' | head -1)"
  case "$gate_cmd" in *"-p 1"*) own_p1=1 ;; esac
  want R1_GATE_OWN_P1 1 "$own_p1"

  local total_pins stream_pins legacy_pins
  total_pins="$(grep -cF "CMD='bash scripts/gate.sh" "$V3315" 2>/dev/null || true)"
  stream_pins="$(grep -cF "CMD='bash scripts/gate.sh --stream'" "$V3315" 2>/dev/null || true)"
  [ -n "$total_pins" ] || total_pins=0
  [ -n "$stream_pins" ] || stream_pins=0
  legacy_pins=$(( total_pins - stream_pins ))
  printf 'verify3315_pins_total=%s stream=%s\n' "$total_pins" "$stream_pins"
  want R1_VERIFY3315_PIN_STREAM 1 "$([ "$stream_pins" -ge 1 ] && [ "$legacy_pins" -eq 0 ] && echo 1 || echo 0)"

  local r3315_rc=0
  if [ -f "docs/evidence/3315/plan.md" ]; then
    bash "$V3315" r1 >"$WORK/verify-3315-r1.log" 2>&1 || r3315_rc=$?
    printf 'verify3315_r1_exit=%s\n' "$r3315_rc"
    want R1_VERIFY3315_R1_EXIT 0 "$r3315_rc"
  else
    emit R1_VERIFY3315_R1_EXIT=-
    printf 'verify3315_r1_exit=missing-evidence\n'
  fi

  local f syntax_errors=0
  for f in "$BATCH" "$V3315" scripts/verify-3345.sh; do
    bash -n "$f" 2>"$WORK/syntax.err" || { syntax_errors=$((syntax_errors + 1)); fail "syntax: $f"; }
  done
  want R1_BASH_SYNTAX 0 "$syntax_errors"

  want R1_DOC_MACHINE_KEY 1 "$(grep -qF 'batch_gate_command: bash scripts/gate.sh --stream' "$DOC" 2>/dev/null && echo 1 || echo 0)"

  # 文档不得继续教「默认命令不带 --stream」的旧口径（非 token 断言）。
  if grep -qF 'batch-gate.sh` 的默认命令仍是' "$DOC" 2>/dev/null; then
    fail "doc still claims batch-gate.sh default command is the non-stream form"
  fi
  if grep -qF '"bash scripts/gate.sh" ]' "$V3315" 2>/dev/null; then
    fail "verify-3315.sh still compares dry-run command against the non-stream form"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# R2 — 默认命令端到端透传失败行（修后 2 行 vs 修前 0 行）
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || exit 2
  FIX="$WORK/fixture-r2"
  STUB_BIN="$WORK/bin"
  make_fixture "$FIX" || exit 2
  write_stubs "$FIX"
  make_stub_go "$STUB_BIN"

  # 修后：默认命令（不传 --cmd），桩 gate 只在收到 --stream 时输出失败行。
  run_batch r2-new "$REPO/scripts/batch-gate.sh" r2-new "" ""
  local new_rc new_lines new_count new_log
  new_rc="$(rc_of r2-new)"
  new_log="$FIX/docs/evidence/batch/r2-new/full-gate.log"
  new_lines="$(count_fail_lines "$new_log")"
  new_count="$(artifact_value r2-new FAIL_COUNT)"
  printf 'new_default_rc=%s new_artifact_fail_count=%s\n' "$new_rc" "${new_count:-<empty>}"
  want R2_NEW_LOG_FAIL_LINES 2 "$new_lines"
  want R2_NEW_FAIL_COUNT 2 "${new_count:-0}"

  # 修前：同一夹具、同一默认语义（旧默认命令不带 --stream）→ 日志里 0 行。
  local legacy="$WORK/batch-gate-legacy-r2.sh"
  make_legacy "$legacy" | sed -n 's/^/legacy_/p'
  run_batch r2-legacy "$legacy" r2-legacy "" ""
  local legacy_rc legacy_lines legacy_count legacy_log
  legacy_rc="$(rc_of r2-legacy)"
  legacy_log="$FIX/docs/evidence/batch/r2-legacy/full-gate.log"
  legacy_lines="$(count_fail_lines "$legacy_log")"
  legacy_count="$(artifact_value r2-legacy FAIL_COUNT)"
  printf 'legacy_default_rc=%s legacy_artifact_fail_count=%s\n' "$legacy_rc" "${legacy_count:-<empty>}"
  want R2_LEGACY_LOG_FAIL_LINES 0 "$legacy_lines"
  want R2_LEGACY_FAIL_COUNT 0 "${legacy_count:-0}"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — 判定 fail-closed 与基线差分（5 个修后场景 + 2 个修前对照）
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || exit 2
  FIX="$WORK/fixture-r3"
  STUB_BIN="$WORK/bin"
  make_fixture "$FIX" || exit 2
  write_stubs "$FIX"
  make_stub_go "$STUB_BIN"

  local legacy="$WORK/batch-gate-legacy-r3.sh"
  make_legacy "$legacy" | sed -n 's/^/legacy_/p'

  # (1) 只打 token 的 gate + --baseline HEAD：日志无失败行 → 不得 PASS。
  run_batch r3-tokenonly "$REPO/scripts/batch-gate.sh" r3-tokenonly "$FIX/gate-token.sh" HEAD
  want R3_TOKENONLY_EXIT_NONZERO 1 "$([ "$(rc_of r3-tokenonly)" != "0" ] && echo 1 || echo 0)"
  want R3_TOKENONLY_PASS_MARKER 0 "$(has_pass_marker r3-tokenonly)"
  want R3_TOKENONLY_REF_BLOCK 0 "$(has_ref_block r3-tokenonly)"
  want R3_TOKENONLY_NEW_FAILURES 0 "$(artifact_value r3-tokenonly FULL_GATE_NEW_FAILURES)"

  # (2) 修前对照：同一夹具仍判 PASS（假绿红证）。
  run_batch r3-legacy-tokenonly "$legacy" r3-legacy-tokenonly "$FIX/gate-token.sh" HEAD
  want R3_LEGACY_TOKENONLY_PASS 1 "$([ "$(rc_of r3-legacy-tokenonly)" = "0" ] && echo 1 || echo 0)"

  # (3) baseline 不可用（ref 不存在）：失败行存在但差分没跑成 → 不得 PASS。
  run_batch r3-nobase "$REPO/scripts/batch-gate.sh" r3-nobase "$FIX/gate-fail.sh" "refs/heads/verify-3345-missing"
  want R3_BASELINE_UNAVAIL_EXIT_NONZERO 1 "$([ "$(rc_of r3-nobase)" != "0" ] && echo 1 || echo 0)"

  # (4) 修前对照：baseline 不可用仍判 PASS（假绿红证）。
  run_batch r3-legacy-nobase "$legacy" r3-legacy-nobase "$FIX/gate-fail.sh" "refs/heads/verify-3345-missing"
  want R3_LEGACY_BASELINE_UNAVAIL_PASS 1 "$([ "$(rc_of r3-legacy-nobase)" = "0" ] && echo 1 || echo 0)"

  # (5) 两侧失败一致：既有失败放行（PASS + 引用块）。
  run_batch r3-same "$REPO/scripts/batch-gate.sh" r3-same "$FIX/gate-fail.sh" HEAD
  want R3_IDENTICAL_PASS 1 "$([ "$(rc_of r3-same)" = "0" ] && echo 1 || echo 0)"
  want R3_IDENTICAL_REF_BLOCK 1 "$(has_ref_block r3-same)"
  want R3_IDENTICAL_BASELINE_FAILS 2 "$(artifact_value r3-same BASELINE_FAIL_COUNT)"

  # (6) 全绿：PASS + 引用块。
  run_batch r3-green "$REPO/scripts/batch-gate.sh" r3-green "$FIX/gate-green.sh" HEAD
  want R3_GREEN_PASS 1 "$([ "$(rc_of r3-green)" = "0" ] && echo 1 || echo 0)"
  want R3_GREEN_REF_BLOCK 1 "$(has_ref_block r3-green)"

  # (7) HEAD 出现新失败（baseline 仍是 TestProbe）：必须非 0 且新失败计数 1。
  : >"$FIX/.stub-newfail"
  run_batch r3-newfail "$REPO/scripts/batch-gate.sh" r3-newfail "$FIX/gate-fail.sh" HEAD
  rm -f "$FIX/.stub-newfail"
  want R3_NEWFAIL_EXIT_NONZERO 1 "$([ "$(rc_of r3-newfail)" != "0" ] && echo 1 || echo 0)"
  want R3_NEWFAIL_COUNT 1 "$(artifact_value r3-newfail FULL_GATE_NEW_FAILURES)"

  # (8) 外层 timeout 裁断（Round 1 审计 Bug 1）：裁断前已打印与基线相同的失败行，
  #     但套件没跑完 —— 不得被判成「无新失败」，也不得产出引用块。
  run_batch r3-trunc "$REPO/scripts/batch-gate.sh" r3-trunc "$FIX/gate-slow.sh" HEAD 2s
  printf 'trunc_rc=%s trunc_full_suite_exit=%s\n' "$(rc_of r3-trunc)" "$(artifact_value r3-trunc FULL_SUITE_EXIT)"
  want R3_TRUNC_EXIT_NONZERO 1 "$([ "$(rc_of r3-trunc)" != "0" ] && echo 1 || echo 0)"
  want R3_TRUNC_PASS_MARKER 0 "$(has_pass_marker r3-trunc)"
  want R3_TRUNC_REF_BLOCK 0 "$(has_ref_block r3-trunc)"

  # (9) 修前对照：同一裁断场景仍判 PASS（假绿红证）。
  run_batch r3-legacy-trunc "$legacy" r3-legacy-trunc "$FIX/gate-slow.sh" HEAD 2s
  printf 'legacy_trunc_rc=%s\n' "$(rc_of r3-legacy-trunc)"
  want R3_LEGACY_TRUNC_PASS 1 "$([ "$(rc_of r3-legacy-trunc)" = "0" ] && echo 1 || echo 0)"
  return 0
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
esac

# 断言失败绝不能被对账结论覆盖成绿产出（先判 FAILED，再走合同对账）。
if [ "$FAILED" != "0" ]; then
  printf 'RESULT: FAIL\n'
  exit 1
fi

verify_lib_finish "$ISSUE" --plan "$PLAN"
exit $?
