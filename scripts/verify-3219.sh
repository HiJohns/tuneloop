#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3219.sh — evidence runner for #3219
#   handlers 包全量 go test 因 users.iam_sub 唯一约束冲突而红：reset_password 夹具
#   与 3180 R4 同时占用「空 iam_sub」唯一槽位（SQLSTATE 23505）。
#
# 用法：bash scripts/verify-3219.sh <r1|r2|r3> [<row> ...]
#   r1  docs/evidence/3219/R1-pair.txt
#       Issue 最小复现顺序：2527（先跑，SetupTestDB 清库后建夹具）→ 3180 R4
#       （GetTestDB 不清库，经 helper 取空 sub 槽）。
#       → R1_PAIR_PASS_COUNT / R1_23505_COUNT / R1_PAIR_OK
#   r2  docs/evidence/3219/R2-helper.txt
#       空 sub 槽协议：直接第二次写空 sub 必须冲突 → ClaimEmptyIAMSub 停放+取槽
#       → restore 归还；并断言 users_iam_sub_key 仍是全表唯一索引。
#       → R2_DIRECT_SECOND_BLANK_CONFLICTS / R2_SLOT_PARKED / R2_SLOT_RESTORED
#         / R2_UNIQUE_INDEX_INTACT / R2_HELPER_OK
#   r3  docs/evidence/3219/R3-window.txt
#       更宽顺序窗口：2527 R6 + 2527 R10 + 2540 角色映射（6 子用例）+ 3180 R4。
#       → R3_TOP_LEVEL_PASS / R3_23505_COUNT / R3_WINDOW_OK
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。**兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：
#     生成证据时按 r1→r3 顺序跑完，再跑一遍即可全绿。
#   * 重命令（go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）；全量由 pre-ready P5 承担。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`）；不可达时 `go test` 直接非 0（禁 skip）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-3]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3219.sh <r1|r2|r3> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3219.sh <r1|r2|r3> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3219
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="bc9ef530428a9aef5fc02e1270d773a584501f03"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3156/#3139 同口径的 15433 实例），绝不连开发库。
test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  # 本机 /tmp 是 tmpfs（<1GB），Go 链接会 ENOSPC；构建临时目录落到 $HOME。
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY=""

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**
# 改动（与 #3156 同口径），否则 P4 在 gate 内重跑上一个模式会把下一个模式判成 dirty。
repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

provenance_line() {
  local sha short
  sha="$(verify_lib_commit)" || return 2
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(repo_dirty)"
}

PROVENANCE="$WORK/provenance.txt"
if ! provenance_line > "$PROVENANCE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

# emit TOKEN VALUE — 合同 token（同时写 artifact body 与 stdout；值必须是整数）。
emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

# info TEXT — artifact 内的解释行（`#` 注释，不参与 token 判定）。
info() { printf '# %s\n' "$*" | tee -a "$BODY"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3219 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3219 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# count_top_level_pass LOGFILE — 顶层 `--- PASS:` 行数（缩进的子用例不计入）。
count_top_level_pass() {
  grep -cE '^--- PASS: ' "$1" 2>/dev/null || true
}

# count_23505 LOGFILE — users_iam_sub_key 冲突出现次数。
count_23505() {
  grep -c 'users_iam_sub_key' "$1" 2>/dev/null || true
}

# check NAME WANT ACTUAL — 记录一行可读的比对结论（不产生 token）。
check() {
  local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then
    info "OK $name=$got"
    return 0
  fi
  info "MISMATCH $name want=$want got=$got"
  return 1
}

MODE_FAIL=0
ARTIFACT=""

run_go_test() { # <label> <run-regex> <logfile>
  local label="$1" selector="$2" log="$3"
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  # 计时/耗时是非确定性的：去掉 ` (0.90s)` 与 `\t2.010s` 后缀，让重跑产物逐字一致
  # （否则 pre-ready P4 重跑 affected-cmd 后工作树必然 dirty，P5 无法通过）。
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL|#3219 ' "$log.clean" \
    | sed -E 's/ \([0-9]+\.[0-9]+s\)$//; s/[[:space:]]+[0-9]+\.[0-9]+s$//' \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -20
  return $rc
}

case_common_headers() { # <title>
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "$1"
}

SELECTOR_R1='TestSiteTransferUsesDerivedOrg_2527|TestSiteTransferAttribution3180R4'
SELECTOR_R2='TestEmptyIAMSubSlot3219'
SELECTOR_R3='TestSiteTransferUsesDerivedOrg_2527|TestNeighborPathsNoNilUUID_2527|TestActivateUser2540_RoleMapping|TestSiteTransferAttribution3180R4'

row_r1() {
  ARTIFACT="$OUT_DIR/R1-pair.txt"
  BODY="$WORK/r1.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3219 R1：Issue 最小复现顺序（2527 先 → 3180 R4 后）不再出现 23505"

  local rc
  run_go_test "PAIR" "$SELECTOR_R1" "$WORK/r1.log"
  rc=$?
  info "go test ./handlers -run '$SELECTOR_R1' exit=$rc"

  local pass_count conflicts ok
  pass_count="$(count_top_level_pass "$WORK/r1.log.clean")"
  conflicts="$(count_23505 "$WORK/r1.log.clean")"
  ok=0
  if [ "$rc" = "0" ] && [ "$pass_count" = "2" ] && [ "$conflicts" = "0" ]; then
    ok=1
  fi

  check R1_PAIR_PASS_COUNT 2 "$pass_count" || true
  check R1_23505_COUNT 0 "$conflicts" || true

  emit R1_PAIR_PASS_COUNT "$pass_count" || MODE_FAIL=1
  emit R1_23505_COUNT "$conflicts" || MODE_FAIL=1
  emit R1_PAIR_OK "$ok" || MODE_FAIL=1
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-helper.txt"
  BODY="$WORK/r2.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3219 R2：空 sub 槽协议（约束真实 / 停放取槽 / 归还 / 索引未弱化）"

  local rc
  run_go_test "HELPER" "$SELECTOR_R2" "$WORK/r2.log"
  rc=$?

  local blank_conflicts parked restored intact
  blank_conflicts="$(pick R2_DIRECT_SECOND_BLANK_CONFLICTS "$WORK/r2.log.clean")"
  parked="$(pick R2_SLOT_PARKED "$WORK/r2.log.clean")"
  restored="$(pick R2_SLOT_RESTORED "$WORK/r2.log.clean")"
  intact="$(pick R2_UNIQUE_INDEX_INTACT "$WORK/r2.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check R2_DIRECT_SECOND_BLANK_CONFLICTS 1 "$blank_conflicts" || ok=0
  check R2_SLOT_PARKED 1 "$parked" || ok=0
  check R2_SLOT_RESTORED 1 "$restored" || ok=0
  check R2_UNIQUE_INDEX_INTACT 1 "$intact" || ok=0

  emit R2_DIRECT_SECOND_BLANK_CONFLICTS "$blank_conflicts" || ok=0
  emit R2_SLOT_PARKED "$parked" || ok=0
  emit R2_SLOT_RESTORED "$restored" || ok=0
  emit R2_UNIQUE_INDEX_INTACT "$intact" || ok=0
  emit R2_HELPER_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r3() {
  ARTIFACT="$OUT_DIR/R3-window.txt"
  BODY="$WORK/r3.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3219 R3：更宽顺序窗口（2527 R6/R10 → 2540 六子用例 → 3180 R4）空槽不跨用例泄漏"

  local rc
  run_go_test "WINDOW" "$SELECTOR_R3" "$WORK/r3.log"
  rc=$?
  info "go test ./handlers -run '$SELECTOR_R3' exit=$rc"

  local pass_count conflicts ok
  pass_count="$(count_top_level_pass "$WORK/r3.log.clean")"
  conflicts="$(count_23505 "$WORK/r3.log.clean")"
  ok=0
  if [ "$rc" = "0" ] && [ "$pass_count" = "4" ] && [ "$conflicts" = "0" ]; then
    ok=1
  fi

  check R3_TOP_LEVEL_PASS 4 "$pass_count" || true
  check R3_23505_COUNT 0 "$conflicts" || true

  emit R3_TOP_LEVEL_PASS "$pass_count" || MODE_FAIL=1
  emit R3_23505_COUNT "$conflicts" || MODE_FAIL=1
  emit R3_WINDOW_OK "$ok" || MODE_FAIL=1
  [ "$ok" = "1" ] || MODE_FAIL=1
}

# --- 逐行执行 -----------------------------------------------------------------
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
  "row_$row"
  if [ -z "$ARTIFACT" ]; then
    echo "ERROR: row $row produced no artifact" >&2
    exit 2
  fi

  if [ "$MODE_FAIL" = "1" ]; then
    {
      cat "$PROVENANCE"
      cat "$BODY"
      printf 'RESULT: FAIL\n'
    } > "$ARTIFACT"
    echo "ERROR: $row 的机器断言未通过（见上方 MISMATCH 行）" >&2
    printf 'ARTIFACT:%s\n' "$ARTIFACT"
    exit 1
  fi

  {
    cat "$PROVENANCE"
    cat "$BODY"
  } > "$ARTIFACT"

  FINISH_OUT="$(verify_lib_finish "$ISSUE" 2>&1)"
  FINISH_RC=$?

  RESULT_LINE="$(printf '%s\n' "$FINISH_OUT" | grep -E '^RESULT: (PASS|FAIL)$' | tail -1)"
  [ -n "$RESULT_LINE" ] || RESULT_LINE="RESULT: FAIL"
  printf '%s\n' "$RESULT_LINE" >> "$ARTIFACT"
  printf '%s\n' "$FINISH_OUT"
  printf 'ARTIFACT:%s\n' "$ARTIFACT"
  [ "$FINISH_RC" = "0" ] || exit "$FINISH_RC"
done

exit 0
