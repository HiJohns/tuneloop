#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3179.sh — evidence runner for #3179
#   成员与权限列表把 site_members.user_id 当 IAM sub join → 本地 id ≠ iam_sub 的
#   成员不被列出（配权入口不可达）
#
# 用法：bash scripts/verify-3179.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]
#   r1  docs/evidence/3179/R1-local-id-member.txt
#       users{id=localA, iam_sub=iamA} + site_members{user_id=localA} →
#       total=1 / list=1 / user_id=localA（不是 iamA）。
#   r2  docs/evidence/3179/R2-equal-id-regression.txt
#       users{id == iam_sub == sameC} 回归：仍被列出且只出现一次。
#   r3  docs/evidence/3179/R3-legacy-iamsub-row.txt
#       历史 iam_sub 形态（site_members.user_id 存 IAM sub）：不丢、不重，
#       返回本地 users.id；夹具用 SQL 自证 legacy_only=1。
#   r4  docs/evidence/3179/R4-collision-dedup.txt
#       user_id 同时等于 A.id 与 B.iam_sub：本地 id 胜出，不产生 2 行。
#   r5  docs/evidence/3179/R5-total-consistency.txt
#       total 与列表同口径（分页）+ 跨租户排除。
#   r6  docs/evidence/3179/R6-residual-scan.txt
#       源码静态扫描：错误 join 归零 / count+list 共用同一 FROM 片段 / 返回 u.id。
#   r7  docs/evidence/3179/R7-build-compile-smoke.txt
#       `go build ./...` + `go test ./handlers -run '^$'`（编译冒烟）。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。**兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：
#     生成证据时逐行跑一遍（r1→r7），再跑任意一行确认全绿；gate 内各 affected-cmd
#     在 artifact 已提交的状态下逐条执行，各自 exit 0。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例 + `-run '^$'` 编译冒烟。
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
    r[1-7]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3179.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3179.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3179
OUT_DIR="docs/evidence/$ISSUE"
SRC="backend/handlers/permission_manage.go"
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
FIX_COMMIT_PIN="d19c1d6d8ecfdb42470166282a32996e74ed8f25"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3136/#3139/#3152/#3156 同口径的 15433 实例），绝不连开发库。
test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export TUNELOOP_TEST_ALLOW_SKIP=0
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
# 改动（与 #3139/#3152/#3156 同口径），否则 P4 在 gate 内重跑上一个模式会把下一个
# 模式判成 dirty。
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3179 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3179 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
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
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -8
  return $rc
}

case_common_headers() { # <title>
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "$1"
}

row_r1() {
  ARTIFACT="$OUT_DIR/R1-local-id-member.txt"
  BODY="$WORK/r1.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3179 R1：本地 id ≠ iam_sub 的成员出现在列表（user_id = 本地 users.id）"

  local rc
  run_go_test "LIST" '^TestPermissionListMembers3179$/^R1_local_id_member$' "$WORK/r1.log"
  rc=$?
  info "go test ./handlers -run 'TestPermissionListMembers3179/R1_local_id_member' exit=$rc"

  local status code total list_len is_local is_iamsub
  status="$(pick R1_STATUS "$WORK/r1.log.clean")"
  code="$(pick R1_CODE "$WORK/r1.log.clean")"
  total="$(pick R1_TOTAL "$WORK/r1.log.clean")"
  list_len="$(pick R1_LIST_LEN "$WORK/r1.log.clean")"
  is_local="$(pick R1_USER_ID_IS_LOCAL "$WORK/r1.log.clean")"
  is_iamsub="$(pick R1_USER_ID_IS_IAMSUB "$WORK/r1.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check R1_STATUS 200 "$status" || ok=0
  check R1_CODE 20000 "$code" || ok=0
  check R1_TOTAL 1 "$total" || ok=0
  check R1_LIST_LEN 1 "$list_len" || ok=0
  check R1_USER_ID_IS_LOCAL 1 "$is_local" || ok=0
  check R1_USER_ID_IS_IAMSUB 0 "$is_iamsub" || ok=0

  emit R1_STATUS "$status" || ok=0
  emit R1_CODE "$code" || ok=0
  emit R1_TOTAL "$total" || ok=0
  emit R1_LIST_LEN "$list_len" || ok=0
  emit R1_USER_ID_IS_LOCAL "$is_local" || ok=0
  emit R1_USER_ID_IS_IAMSUB "$is_iamsub" || ok=0
  emit R1_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-equal-id-regression.txt"
  BODY="$WORK/r2.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3179 R2：本地 id == iam_sub 的既有账号仍被列出且只出现一次（回归）"

  local rc
  run_go_test "LIST" '^TestPermissionListMembers3179$/^R2_equal_id_regression$' "$WORK/r2.log"
  rc=$?
  info "go test ./handlers -run 'TestPermissionListMembers3179/R2_equal_id_regression' exit=$rc"

  local status code total list_len matches
  status="$(pick R2_STATUS "$WORK/r2.log.clean")"
  code="$(pick R2_CODE "$WORK/r2.log.clean")"
  total="$(pick R2_TOTAL "$WORK/r2.log.clean")"
  list_len="$(pick R2_LIST_LEN "$WORK/r2.log.clean")"
  matches="$(pick R2_USER_ID_MATCHES "$WORK/r2.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check R2_STATUS 200 "$status" || ok=0
  check R2_CODE 20000 "$code" || ok=0
  check R2_TOTAL 1 "$total" || ok=0
  check R2_LIST_LEN 1 "$list_len" || ok=0
  check R2_USER_ID_MATCHES 1 "$matches" || ok=0

  emit R2_STATUS "$status" || ok=0
  emit R2_CODE "$code" || ok=0
  emit R2_TOTAL "$total" || ok=0
  emit R2_LIST_LEN "$list_len" || ok=0
  emit R2_USER_ID_MATCHES "$matches" || ok=0
  emit R2_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r3() {
  ARTIFACT="$OUT_DIR/R3-legacy-iamsub-row.txt"
  BODY="$WORK/r3.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3179 R3：历史 iam_sub 形态行不丢失、不重复（返回本地 users.id，夹具自证 legacy_only=1）"

  local rc
  run_go_test "LIST" '^TestPermissionListMembers3179$/^R3_legacy_iamsub_row$' "$WORK/r3.log"
  rc=$?
  info "go test ./handlers -run 'TestPermissionListMembers3179/R3_legacy_iamsub_row' exit=$rc"

  local status legacy total list_len is_local is_iamsub
  status="$(pick R3_STATUS "$WORK/r3.log.clean")"
  legacy="$(pick R3_LEGACY_ONLY_ROWS "$WORK/r3.log.clean")"
  total="$(pick R3_TOTAL "$WORK/r3.log.clean")"
  list_len="$(pick R3_LIST_LEN "$WORK/r3.log.clean")"
  is_local="$(pick R3_USER_ID_IS_LOCAL "$WORK/r3.log.clean")"
  is_iamsub="$(pick R3_USER_ID_IS_IAMSUB "$WORK/r3.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check R3_STATUS 200 "$status" || ok=0
  check R3_LEGACY_ONLY_ROWS 1 "$legacy" || ok=0
  check R3_TOTAL 1 "$total" || ok=0
  check R3_LIST_LEN 1 "$list_len" || ok=0
  check R3_USER_ID_IS_LOCAL 1 "$is_local" || ok=0
  check R3_USER_ID_IS_IAMSUB 0 "$is_iamsub" || ok=0

  emit R3_STATUS "$status" || ok=0
  emit R3_LEGACY_ONLY_ROWS "$legacy" || ok=0
  emit R3_TOTAL "$total" || ok=0
  emit R3_LIST_LEN "$list_len" || ok=0
  emit R3_USER_ID_IS_LOCAL "$is_local" || ok=0
  emit R3_USER_ID_IS_IAMSUB "$is_iamsub" || ok=0
  emit R3_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r4() {
  ARTIFACT="$OUT_DIR/R4-collision-dedup.txt"
  BODY="$WORK/r4.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3179 R4：user_id 同时命中 A.id 与 B.iam_sub 时本地 id 胜出、不重复"

  local rc
  run_go_test "LIST" '^TestPermissionListMembers3179$/^R4_collision_dedup$' "$WORK/r4.log"
  rc=$?
  info "go test ./handlers -run 'TestPermissionListMembers3179/R4_collision_dedup' exit=$rc"

  local status total list_len is_a is_b
  status="$(pick R4_STATUS "$WORK/r4.log.clean")"
  total="$(pick R4_TOTAL "$WORK/r4.log.clean")"
  list_len="$(pick R4_LIST_LEN "$WORK/r4.log.clean")"
  is_a="$(pick R4_USER_ID_IS_A "$WORK/r4.log.clean")"
  is_b="$(pick R4_USER_ID_IS_B "$WORK/r4.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check R4_STATUS 200 "$status" || ok=0
  check R4_TOTAL 1 "$total" || ok=0
  check R4_LIST_LEN 1 "$list_len" || ok=0
  check R4_USER_ID_IS_A 1 "$is_a" || ok=0
  check R4_USER_ID_IS_B 0 "$is_b" || ok=0

  emit R4_STATUS "$status" || ok=0
  emit R4_TOTAL "$total" || ok=0
  emit R4_LIST_LEN "$list_len" || ok=0
  emit R4_USER_ID_IS_A "$is_a" || ok=0
  emit R4_USER_ID_IS_B "$is_b" || ok=0
  emit R4_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-total-consistency.txt"
  BODY="$WORK/r5.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3179 R5：total 与列表同口径（分页）+ 跨租户排除"

  local rc
  run_go_test "LIST" '^TestPermissionListMembers3179$/^R5_total_consistency$' "$WORK/r5.log"
  rc=$?
  info "go test ./handlers -run 'TestPermissionListMembers3179/R5_total_consistency' exit=$rc"

  local total_p1 list_p1 total_p2 list_p2 other
  total_p1="$(pick R5_TOTAL_P1 "$WORK/r5.log.clean")"
  list_p1="$(pick R5_LIST_LEN_P1 "$WORK/r5.log.clean")"
  total_p2="$(pick R5_TOTAL_P2 "$WORK/r5.log.clean")"
  list_p2="$(pick R5_LIST_LEN_P2 "$WORK/r5.log.clean")"
  other="$(pick R5_OTHER_TENANT_ROWS "$WORK/r5.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check R5_TOTAL_P1 3 "$total_p1" || ok=0
  check R5_LIST_LEN_P1 3 "$list_p1" || ok=0
  check R5_TOTAL_P2 3 "$total_p2" || ok=0
  check R5_LIST_LEN_P2 1 "$list_p2" || ok=0
  check R5_OTHER_TENANT_ROWS 0 "$other" || ok=0

  emit R5_TOTAL_P1 "$total_p1" || ok=0
  emit R5_LIST_LEN_P1 "$list_p1" || ok=0
  emit R5_TOTAL_P2 "$total_p2" || ok=0
  emit R5_LIST_LEN_P2 "$list_p2" || ok=0
  emit R5_OTHER_TENANT_ROWS "$other" || ok=0
  emit R5_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r6() {
  ARTIFACT="$OUT_DIR/R6-residual-scan.txt"
  BODY="$WORK/r6.body"
  : > "$BODY"
  case_common_headers "#3179 R6：源码静态扫描（错误 join 归零 / count+list 共用片段 / 返回 u.id）"

  local bad fragment_lines fragment_uses userid_select
  # 1) 旧的错误 join（把本地 uuid 当 IAM sub 接到 users 上）必须彻底消失。
  #    注意：兜底子查询里的 `x.iam_sub = sm.user_id::text` 是**要求保留**的分支，
  #    故这里只认 `u.iam_sub = sm.user_id`（join 用的 u 别名）。
  bad="$(grep -Fc "u.iam_sub = sm.user_id" "$SRC" 2>/dev/null || true)"
  # 2) 共享 FROM 片段的**使用**次数：计数「以拼接形式出现的引用」
  #    （`+memberListFromSQL` / `memberListFromSQL+`），declaration 与注释不参与。
  fragment_lines="$(grep -Fc "memberListFromSQL" "$SRC" 2>/dev/null || true)"
  fragment_uses="$(grep -Ec '\+memberListFromSQL|memberListFromSQL\+' "$SRC" 2>/dev/null || true)"
  # 3) 返回解析后的本地 id，而不是回显 sm.user_id。
  userid_select="$(grep -Fc "u.id AS user_id" "$SRC" 2>/dev/null || true)"

  info "bad_join_hits=$bad (want 0) in $SRC"
  info "memberListFromSQL lines=$fragment_lines, concatenation uses=$fragment_uses (want 2: count + list)"
  info "u.id AS user_id hits=$userid_select (want 1)"

  local ok=1
  [ "$bad" = "0" ] || ok=0
  [ "$fragment_uses" = "2" ] || ok=0
  [ "$userid_select" = "1" ] || ok=0

  emit R6_BAD_JOIN_HITS "${bad:-0}" || ok=0
  emit R6_BASE_FRAGMENT_USES "$fragment_uses" || ok=0
  emit R6_USERID_SELECT "${userid_select:-0}" || ok=0
  emit R6_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r7() {
  ARTIFACT="$OUT_DIR/R7-build-compile-smoke.txt"
  BODY="$WORK/r7.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3179 R7：全包构建 + handlers 包级编译冒烟"

  local build_rc smoke_rc
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/r7.build.log" 2>&1
  build_rc=$?
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^$' -count=1 ) > "$WORK/r7.smoke.log" 2>&1
  smoke_rc=$?

  info "go build ./... exit=$build_rc"
  tail -3 "$WORK/r7.build.log" | sed 's/^/# build: /' | tee -a "$BODY"
  info "compile smoke (go test ./handlers -run '^\$') exit=$smoke_rc"
  tail -3 "$WORK/r7.smoke.log" | sed 's/^/# smoke: /' | tee -a "$BODY"

  local ok=1
  [ "$build_rc" = "0" ] || ok=0
  [ "$smoke_rc" = "0" ] || ok=0

  emit R7_BUILD_EXIT "$build_rc" || ok=0
  emit R7_SMOKE_EXIT "$smoke_rc" || ok=0
  emit R7_OK "$ok" || ok=0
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
