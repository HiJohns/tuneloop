#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3177.sh — evidence runner for #3177
#   中转网点移除成员 unbind 以本地 users.id 作 IAM 主体（注释声称同口径但未实现）
#
# 用法：bash scripts/verify-3177.sh <r1|r2|r3|r4|r5> [<row> ...]
#   r1  docs/evidence/3177/R1-unbind-iam-sub.txt
#       `DELETE /api/admin/transit-sites/:id/members/:user_id`（本地 id ≠ iam_sub）：
#       unbind 主体 = users.iam_sub（本地 id 0 次），本地 site_members 行删除，
#       日志带 local= 与 iam= 双 id
#       → REMOVE_STATUS / REMOVE_CODE / UNBIND_SUB_HITS / UNBIND_LOCAL_HITS
#         / LOCAL_ROWS_AFTER / LOG_LOCAL / LOG_IAM
#   r2  docs/evidence/3177/R2-best-effort.txt
#       fake IAM 对 action=unbind 返回 404 → 移除仍 200/20000（best-effort 保持），
#       本地行删除，失败日志带 UnbindUser failed + 双 id，unbind 恰好 1 次
#       → BESTEFFORT_STATUS / BESTEFFORT_CODE / BESTEFFORT_UNBIND_ATTEMPTS
#         / BESTEFFORT_ROWS_AFTER / BESTEFFORT_FAIL_LOGGED
#   r3  docs/evidence/3177/R3-regression.txt
#       既有中转用例族回归（改角色 / 移除 unbind org / 模板失败透出）
#       → REG_ROLE_EXIT / REG_ROLE_PASS
#   r4  docs/evidence/3177/R4-residual-scan.txt
#       静态扫描：移除路径不再直传本地 id，且调用 resolveIAMSub
#       → RESIDUAL_LOCAL_UNBIND / UNBIND_USE_SUBJECT / RESOLVER_CALL
#   r5  docs/evidence/3177/R5-build-compile-smoke.txt
#       `go build ./...` + `go test ./... -run '^$'` 编译冒烟
#       → BUILD_EXIT / COMPILE_SMOKE_EXIT
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。兄弟行 artifact 未落盘时对账必然 FAIL（预期）：
#     生成证据时按 r1→r5 顺序跑完，再跑一遍即可全绿。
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
    r[1-5]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3177.sh <r1|r2|r3|r4|r5> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3177.sh <r1|r2|r3|r4|r5> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3177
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
FIX_COMMIT_PIN="79da6508a919adb9a79e3e6aca884e5228bce0e5"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 平台钉定：backend/go.mod 要求 go 1.25.0（#3042 口径），取不到即 fail-closed。
export GOTOOLCHAIN="$TOOLCHAIN"
export PATH="/usr/local/go/bin:$PATH"
if ! go version 2>/dev/null | grep -q "go1\.25\.0"; then
  echo "INFRA:TOOLCHAIN_UNAVAILABLE (need $TOOLCHAIN)" >&2
  exit 2
fi

# 一次性测试库（与 #3136/#3156/#3170/#3176 同口径的 15433 实例），绝不连开发库。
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
  # 本机 /tmp 是 tmpfs（配额很小），Go 链接会 ENOSPC；构建临时目录落到 $HOME。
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
  ARTIFACT="$OUT_DIR/R1-unbind-iam-sub.txt"
  BODY="$WORK/r1.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3177 R1：移除成员（本地 id ≠ iam_sub）→ unbind 主体 = iam_sub，本地行删除"

  local rc
  run_go_test "R1" ./handlers '^TestRemoveTransitMemberUnbind3177UsesIAMSub$' "$WORK/r1.log"
  rc=$?

  local status code sub_hits local_hits rows_after log_local log_iam ok=1
  status="$(pick REMOVE_STATUS "$WORK/r1.log.clean")"
  code="$(pick REMOVE_CODE "$WORK/r1.log.clean")"
  sub_hits="$(pick UNBIND_SUB_HITS "$WORK/r1.log.clean")"
  local_hits="$(pick UNBIND_LOCAL_HITS "$WORK/r1.log.clean")"
  rows_after="$(pick LOCAL_ROWS_AFTER "$WORK/r1.log.clean")"
  log_local="$(pick LOG_LOCAL "$WORK/r1.log.clean")"
  log_iam="$(pick LOG_IAM "$WORK/r1.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check REMOVE_STATUS 200 "$status" || ok=0
  check REMOVE_CODE 20000 "$code" || ok=0
  check UNBIND_SUB_HITS 1 "$sub_hits" || ok=0
  check UNBIND_LOCAL_HITS 0 "$local_hits" || ok=0
  check LOCAL_ROWS_AFTER 0 "$rows_after" || ok=0
  check LOG_LOCAL 1 "$log_local" || ok=0
  check LOG_IAM 1 "$log_iam" || ok=0

  emit REMOVE_STATUS "$status" || ok=0
  emit REMOVE_CODE "$code" || ok=0
  emit UNBIND_SUB_HITS "$sub_hits" || ok=0
  emit UNBIND_LOCAL_HITS "$local_hits" || ok=0
  emit LOCAL_ROWS_AFTER "$rows_after" || ok=0
  emit LOG_LOCAL "$log_local" || ok=0
  emit LOG_IAM "$log_iam" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-best-effort.txt"
  BODY="$WORK/r2.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3177 R2：IAM unbind 404 → 移除仍 200/20000（best-effort），本地行删除，失败日志带双 id"

  local rc
  run_go_test "R2" ./handlers '^TestRemoveTransitMemberUnbind3177BestEffort$' "$WORK/r2.log"
  rc=$?

  local status code attempts rows_after fail_logged ok=1
  status="$(pick BESTEFFORT_STATUS "$WORK/r2.log.clean")"
  code="$(pick BESTEFFORT_CODE "$WORK/r2.log.clean")"
  attempts="$(pick BESTEFFORT_UNBIND_ATTEMPTS "$WORK/r2.log.clean")"
  rows_after="$(pick BESTEFFORT_ROWS_AFTER "$WORK/r2.log.clean")"
  fail_logged="$(pick BESTEFFORT_FAIL_LOGGED "$WORK/r2.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check BESTEFFORT_STATUS 200 "$status" || ok=0
  check BESTEFFORT_CODE 20000 "$code" || ok=0
  check BESTEFFORT_UNBIND_ATTEMPTS 1 "$attempts" || ok=0
  check BESTEFFORT_ROWS_AFTER 0 "$rows_after" || ok=0
  check BESTEFFORT_FAIL_LOGGED 1 "$fail_logged" || ok=0

  emit BESTEFFORT_STATUS "$status" || ok=0
  emit BESTEFFORT_CODE "$code" || ok=0
  emit BESTEFFORT_UNBIND_ATTEMPTS "$attempts" || ok=0
  emit BESTEFFORT_ROWS_AFTER "$rows_after" || ok=0
  emit BESTEFFORT_FAIL_LOGGED "$fail_logged" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r3() {
  ARTIFACT="$OUT_DIR/R3-regression.txt"
  BODY="$WORK/r3.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3177 R3：既有中转用例族回归（改角色 / 移除 unbind org / 模板失败透出）"

  local selector
  selector='^(TestTransitSiteMemberIAMSync|TestTransitMemberOrgPaths2552_RoleAndUnbind|TestTransitSiteMemberRoleTemplateErrorReported)$'

  local rc
  run_go_test "R3" ./handlers "$selector" "$WORK/r3.log"
  rc=$?

  local pass_count
  pass_count="$(grep -cE '^[[:space:]]*--- PASS: ' "$WORK/r3.log.clean" 2>/dev/null || true)"
  pass_count="${pass_count:-0}"

  local ok=1
  check REG_ROLE_EXIT 0 "$rc" || ok=0
  check REG_ROLE_PASS 3 "$pass_count" || ok=0

  emit REG_ROLE_EXIT "$rc" || ok=0
  emit REG_ROLE_PASS "$pass_count" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r4() {
  ARTIFACT="$OUT_DIR/R4-residual-scan.txt"
  BODY="$WORK/r4.body"
  : > "$BODY"
  case_common_headers "#3177 R4：静态残留扫描 — 移除路径不再以本地 users.id 作 unbind 主体"

  local target="backend/handlers/transit_site_admin.go"
  if [ ! -r "$target" ]; then
    info "MISSING:$target"
    MODE_FAIL=1
    return
  fi

  local residual subject resolver ok=1
  residual="$(grep -Fc 'UnbindUserFromOrganizationWithToken(memberToken, member.UserID' "$target" 2>/dev/null || true)"
  subject="$(grep -Fc 'UnbindUserFromOrganizationWithToken(memberToken, iamSubject' "$target" 2>/dev/null || true)"
  resolver="$(grep -Fc 'iamSubject := resolveIAMSub(db, member.UserID)' "$target" 2>/dev/null || true)"
  residual="${residual:-0}"
  subject="${subject:-0}"
  resolver="${resolver:-0}"

  info "scan: grep -Fc '<pattern>' $target"
  check RESIDUAL_LOCAL_UNBIND 0 "$residual" || ok=0
  check UNBIND_USE_SUBJECT 1 "$subject" || ok=0
  check RESOLVER_CALL 1 "$resolver" || ok=0

  emit RESIDUAL_LOCAL_UNBIND "$residual" || ok=0
  emit UNBIND_USE_SUBJECT "$subject" || ok=0
  emit RESOLVER_CALL "$resolver" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-build-compile-smoke.txt"
  BODY="$WORK/r5.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3177 R5：编译（go build ./...）+ 编译冒烟（go test ./... -run '^$'）"

  local build_log="$WORK/r5-build.log" smoke_log="$WORK/r5-smoke.log"
  ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1
  local build_exit=$?
  strip_ansi "$build_log" | sed 's/^/# build /' | tail -5 | tee -a "$BODY"

  ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 ) > "$smoke_log" 2>&1
  local smoke_exit=$?
  strip_ansi "$smoke_log" | grep -E '^(ok|FAIL|---)' | sed 's/^/# smoke /' | tail -5 | tee -a "$BODY"

  local ok=1
  check BUILD_EXIT 0 "$build_exit" || ok=0
  check COMPILE_SMOKE_EXIT 0 "$smoke_exit" || ok=0

  emit BUILD_EXIT "$build_exit" || ok=0
  emit COMPILE_SMOKE_EXIT "$smoke_exit" || ok=0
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
