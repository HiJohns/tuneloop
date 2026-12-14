#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3176.sh — evidence runner for #3176
#   确认流 executeAction 的 IAM 主体：本地 users.id → users.iam_sub
#
# 用法：bash scripts/verify-3176.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]
#   r1  docs/evidence/3176/R1-confirm-bind-subject.txt
#       `POST /api/confirmation-sessions/:id/confirm`（本地 id ≠ iam_sub）：
#       bind / customer-permissions 主体 = iam_sub，本地 id 0 次，无 unbind，
#       会话 confirmed，users.status 仍按本地 id 置 active
#       → R1_STATUS / R1_CODE / R1_BIND_SUB / R1_BIND_LOCAL / R1_PERM_SUB /
#         R1_PERM_LOCAL / R1_UNBIND / R1_SESSION_CONFIRMED / R1_USER_ACTIVE
#   r2  docs/evidence/3176/R2-rollback-unbind-subject.txt
#       客户权限位失败 → 回滚 unbind 主体 = iam_sub（本地 id 0 次），不 purge，
#       会话 failed（500/50000）
#       → R2_STATUS / R2_CODE / R2_UNBIND_SUB / R2_UNBIND_LOCAL / R2_PURGE /
#         R2_SESSION_FAILED
#   r3  docs/evidence/3176/R3-iam-callback-subject.txt
#       IAM 回调入口（result=accept）走同一执行层：主体 = iam_sub，回执非 failed
#       → R3_REDIRECT_FAILED / R3_BIND_SUB / R3_PERM_SUB / R3_SESSION_CONFIRMED
#   r4  docs/evidence/3176/R4-equal-and-empty-fallback.txt
#       边界：iam_sub == 本地 id（主体不变）；iam_sub 为空（历史行回退本地 id）
#       → R4_EQUAL_STATUS / R4_EQUAL_SUBJECT_IS_EXPECTED / R4_EMPTY_STATUS /
#         R4_EMPTY_FALLBACK_LOCAL
#   r5  docs/evidence/3176/R5-regression-existing-suite.txt
#       既有确认流用例族回归（#2540 / #2542 / #2575 / #2576 / 基础 Confirm）
#       → R5_EXIT
#   r6  docs/evidence/3176/R6-residual-scan.txt
#       静态扫描：executeAction 内不再有「本地 id 作 IAM 主体」的调用式
#       → R6_BIND_HITS / R6_PERM_HITS / R6_UNBIND_HITS
#   r7  docs/evidence/3176/R7-build-compile-smoke.txt
#       `go build ./...` + `go test ./... -run '^$'` 编译冒烟
#       → R7_BUILD_EXIT / R7_SMOKE_EXIT
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。兄弟行 artifact 未落盘时对账必然 FAIL（预期）：
#     生成证据时按 r1→r7 顺序跑完，再跑一遍即可全绿。
#   * token 一律从 `go test -v` 的用例输出采集，不手抄。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例与 `-run '^$'` 编译冒烟。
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
      echo "usage: bash scripts/verify-3176.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3176.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3176
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
TOOLCHAIN="${TOOLCHAIN:-go1.25.0}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="00293d15a01d2d1f488015bd052457f89290e3a8"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 平台钉定：backend/go.mod 要求 go 1.25.0（#3042 口径），取不到即 fail-closed。
export GOTOOLCHAIN="$TOOLCHAIN"
if ! go version 2>/dev/null | grep -q "go1\.25\.0"; then
  echo "INFRA:TOOLCHAIN_UNAVAILABLE (need $TOOLCHAIN)" >&2
  exit 2
fi

# 一次性测试库（与 #3136/#3156/#3170 同口径的 15433 实例），绝不连开发库。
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
  # 本机 /tmp 可能是 tmpfs（<1GB），Go 链接会 ENOSPC；构建临时目录落到 $HOME。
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

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**改动。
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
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
GUARD_RC=0

run_go_test() { # <label> <pkg> <run-regex> <logfile>
  local label="$1" pkg="$2" selector="$3" log="$4"
  (
    cd "$REPO/backend" || exit 2
    heavy go test "$pkg" -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -8
  # 零用例守卫：选择器零匹配时 go test 仍可能 exit 0（#2852 / #2918）。
  if [ -x "$REPO/scripts/go-test-guard.sh" ]; then
    bash "$REPO/scripts/go-test-guard.sh" --log "$log.clean" "$label" \
      | sed "s/^/# $label guard: /" | tee -a "$BODY" | tail -3
    GUARD_RC=${PIPESTATUS[0]}
    if [ "$rc" = "0" ] && [ "$GUARD_RC" != "0" ]; then
      rc=1
    fi
  fi
  return $rc
}

case_common_headers() { # <title>
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "GOTOOLCHAIN=$GOTOOLCHAIN"
  info "$1"
}

row_r1() {
  ARTIFACT="$OUT_DIR/R1-confirm-bind-subject.txt"
  BODY="$WORK/r1.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3176 R1：Confirm（本地 id ≠ iam_sub）→ bind / 权限位主体 = iam_sub，无 unbind，会话 confirmed"

  local rc
  run_go_test "R1" ./handlers '^TestConfirm3176MerchantAdminBindsIAMSub$' "$WORK/r1.log"
  rc=$?

  local status code bind_sub bind_local perm_sub perm_local unbind session_confirmed user_active ok=1
  status="$(pick R1_STATUS "$WORK/r1.log.clean")"
  code="$(pick R1_CODE "$WORK/r1.log.clean")"
  bind_sub="$(pick R1_BIND_SUB "$WORK/r1.log.clean")"
  bind_local="$(pick R1_BIND_LOCAL "$WORK/r1.log.clean")"
  perm_sub="$(pick R1_PERM_SUB "$WORK/r1.log.clean")"
  perm_local="$(pick R1_PERM_LOCAL "$WORK/r1.log.clean")"
  unbind="$(pick R1_UNBIND "$WORK/r1.log.clean")"
  session_confirmed="$(pick R1_SESSION_CONFIRMED "$WORK/r1.log.clean")"
  user_active="$(pick R1_USER_ACTIVE "$WORK/r1.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check R1_STATUS 200 "$status" || ok=0
  check R1_CODE 20000 "$code" || ok=0
  check R1_BIND_SUB 1 "$bind_sub" || ok=0
  check R1_BIND_LOCAL 0 "$bind_local" || ok=0
  check R1_PERM_SUB 1 "$perm_sub" || ok=0
  check R1_PERM_LOCAL 0 "$perm_local" || ok=0
  check R1_UNBIND 0 "$unbind" || ok=0
  check R1_SESSION_CONFIRMED 1 "$session_confirmed" || ok=0
  check R1_USER_ACTIVE 1 "$user_active" || ok=0

  emit R1_STATUS "$status" || ok=0
  emit R1_CODE "$code" || ok=0
  emit R1_BIND_SUB "$bind_sub" || ok=0
  emit R1_BIND_LOCAL "$bind_local" || ok=0
  emit R1_PERM_SUB "$perm_sub" || ok=0
  emit R1_PERM_LOCAL "$perm_local" || ok=0
  emit R1_UNBIND "$unbind" || ok=0
  emit R1_SESSION_CONFIRMED "$session_confirmed" || ok=0
  emit R1_USER_ACTIVE "$user_active" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-rollback-unbind-subject.txt"
  BODY="$WORK/r2.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3176 R2：权限位失败 → 回滚 unbind 主体 = iam_sub（本地 id 0 次），不 purge，会话 failed"

  local rc
  run_go_test "R2" ./handlers '^TestConfirm3176RollbackUnbindUsesIAMSub$' "$WORK/r2.log"
  rc=$?

  local status code unbind_sub unbind_local purge session_failed ok=1
  status="$(pick R2_STATUS "$WORK/r2.log.clean")"
  code="$(pick R2_CODE "$WORK/r2.log.clean")"
  unbind_sub="$(pick R2_UNBIND_SUB "$WORK/r2.log.clean")"
  unbind_local="$(pick R2_UNBIND_LOCAL "$WORK/r2.log.clean")"
  purge="$(pick R2_PURGE "$WORK/r2.log.clean")"
  session_failed="$(pick R2_SESSION_FAILED "$WORK/r2.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check R2_STATUS 500 "$status" || ok=0
  check R2_CODE 50000 "$code" || ok=0
  check R2_UNBIND_SUB 1 "$unbind_sub" || ok=0
  check R2_UNBIND_LOCAL 0 "$unbind_local" || ok=0
  check R2_PURGE 0 "$purge" || ok=0
  check R2_SESSION_FAILED 1 "$session_failed" || ok=0

  emit R2_STATUS "$status" || ok=0
  emit R2_CODE "$code" || ok=0
  emit R2_UNBIND_SUB "$unbind_sub" || ok=0
  emit R2_UNBIND_LOCAL "$unbind_local" || ok=0
  emit R2_PURGE "$purge" || ok=0
  emit R2_SESSION_FAILED "$session_failed" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r3() {
  ARTIFACT="$OUT_DIR/R3-iam-callback-subject.txt"
  BODY="$WORK/r3.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3176 R3：IAM 回调入口（result=accept）共用执行层 → 主体 = iam_sub，回执非 failed"

  local rc
  run_go_test "R3" ./handlers '^TestIAMCallback3176BindsIAMSub$' "$WORK/r3.log"
  rc=$?

  local redirect_failed bind_sub perm_sub session_confirmed ok=1
  redirect_failed="$(pick R3_REDIRECT_FAILED "$WORK/r3.log.clean")"
  bind_sub="$(pick R3_BIND_SUB "$WORK/r3.log.clean")"
  perm_sub="$(pick R3_PERM_SUB "$WORK/r3.log.clean")"
  session_confirmed="$(pick R3_SESSION_CONFIRMED "$WORK/r3.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check R3_REDIRECT_FAILED 0 "$redirect_failed" || ok=0
  check R3_BIND_SUB 1 "$bind_sub" || ok=0
  check R3_PERM_SUB 1 "$perm_sub" || ok=0
  check R3_SESSION_CONFIRMED 1 "$session_confirmed" || ok=0

  emit R3_REDIRECT_FAILED "$redirect_failed" || ok=0
  emit R3_BIND_SUB "$bind_sub" || ok=0
  emit R3_PERM_SUB "$perm_sub" || ok=0
  emit R3_SESSION_CONFIRMED "$session_confirmed" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r4() {
  ARTIFACT="$OUT_DIR/R4-equal-and-empty-fallback.txt"
  BODY="$WORK/r4.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3176 R4：边界（iam_sub == 本地 id / iam_sub 为空回退本地 id）"

  local rc
  run_go_test "R4" ./handlers '^TestConfirm3176SubjectFallback$' "$WORK/r4.log"
  rc=$?

  local equal_status equal_expected empty_status empty_fallback ok=1
  equal_status="$(pick R4_EQUAL_STATUS "$WORK/r4.log.clean")"
  equal_expected="$(pick R4_EQUAL_SUBJECT_IS_EXPECTED "$WORK/r4.log.clean")"
  empty_status="$(pick R4_EMPTY_STATUS "$WORK/r4.log.clean")"
  empty_fallback="$(pick R4_EMPTY_FALLBACK_LOCAL "$WORK/r4.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check R4_EQUAL_STATUS 200 "$equal_status" || ok=0
  check R4_EQUAL_SUBJECT_IS_EXPECTED 1 "$equal_expected" || ok=0
  check R4_EMPTY_STATUS 200 "$empty_status" || ok=0
  check R4_EMPTY_FALLBACK_LOCAL 1 "$empty_fallback" || ok=0

  emit R4_EQUAL_STATUS "$equal_status" || ok=0
  emit R4_EQUAL_SUBJECT_IS_EXPECTED "$equal_expected" || ok=0
  emit R4_EMPTY_STATUS "$empty_status" || ok=0
  emit R4_EMPTY_FALLBACK_LOCAL "$empty_fallback" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-regression-existing-suite.txt"
  BODY="$WORK/r5.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3176 R5：既有确认流用例族回归（#2540 / #2542 / #2575 / #2576 / 基础 Confirm）"

  local selector
  selector='^(TestMerchantAdminConfirmBindsOwner2540|TestConfirmationSession2542_.*|TestConfirmSessionStatusGuard2576|TestConfirmSessionCallback2576|TestConfirmationSessionHandler_Confirm|TestRejectConfirmationSession_2575|TestIAMCallbackReject_2575)$'

  local rc
  run_go_test "R5" ./handlers "$selector" "$WORK/r5.log"
  rc=$?

  local exit_code="$rc" ok=1
  check R5_EXIT 0 "$exit_code" || ok=0
  emit R5_EXIT "$exit_code" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r6() {
  ARTIFACT="$OUT_DIR/R6-residual-scan.txt"
  BODY="$WORK/r6.body"
  : > "$BODY"
  case_common_headers "#3176 R6：静态残留扫描 — executeAction 内不再把本地 users.id 传给 IAM"

  local target="backend/handlers/confirmation_session.go"
  if [ ! -r "$target" ]; then
    info "MISSING:$target"
    MODE_FAIL=1
    return
  fi

  local bind_hits perm_hits unbind_hits ok=1
  bind_hits="$(grep -Fc 'BindUserToOrganization(session.UserID' "$target" 2>/dev/null || true)"
  perm_hits="$(grep -Fc 'SetUserCustomerPermissions(merchant.OrgID, session.UserID' "$target" 2>/dev/null || true)"
  unbind_hits="$(grep -Fc 'UnbindUserFromOrganization(session.UserID' "$target" 2>/dev/null || true)"
  bind_hits="${bind_hits:-0}"
  perm_hits="${perm_hits:-0}"
  unbind_hits="${unbind_hits:-0}"

  info "scan: grep -Fc '<call>(session.UserID' $target"
  check R6_BIND_HITS 0 "$bind_hits" || ok=0
  check R6_PERM_HITS 0 "$perm_hits" || ok=0
  check R6_UNBIND_HITS 0 "$unbind_hits" || ok=0

  emit R6_BIND_HITS "$bind_hits" || ok=0
  emit R6_PERM_HITS "$perm_hits" || ok=0
  emit R6_UNBIND_HITS "$unbind_hits" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r7() {
  ARTIFACT="$OUT_DIR/R7-build-compile-smoke.txt"
  BODY="$WORK/r7.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3176 R7：编译（go build ./...）+ 编译冒烟（go test ./... -run '^$'）"

  local build_log="$WORK/r7-build.log" smoke_log="$WORK/r7-smoke.log"
  ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1
  local build_exit=$?
  strip_ansi "$build_log" | sed 's/^/# build /' | tail -5 | tee -a "$BODY"

  ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 ) > "$smoke_log" 2>&1
  local smoke_exit=$?
  strip_ansi "$smoke_log" | grep -E '^(ok|FAIL|---)' | sed 's/^/# smoke /' | tail -5 | tee -a "$BODY"

  local ok=1
  check R7_BUILD_EXIT 0 "$build_exit" || ok=0
  check R7_SMOKE_EXIT 0 "$smoke_exit" || ok=0

  emit R7_BUILD_EXIT "$build_exit" || ok=0
  emit R7_SMOKE_EXIT "$smoke_exit" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

# --- 逐行执行 -----------------------------------------------------------------
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
  GUARD_RC=0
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
