#!/usr/bin/env bash
# #2461 证据生成器 —— IAM 组织角色更新改 JSON body + 调用点失败语义收口。
#
# 用法：bash scripts/verify-2461.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9|r10>
#
# 每行证据：
#   r1  R1-client-service.txt      服务凭据通路 JSON body（method/path/body/无 query）
#   r2  R2-client-token.txt        用户令牌通路 JSON body
#   r3  R3-client-400.txt          IAM 400 不被吞（错误串含状态码与原文）
#   r4  R4-site-failfast.txt       网点改角色主角色失败 → 502 + 本地不变
#   r5  R5-template-errors.txt     模板分配失败 → 200 + role_errors
#   r6  R6-merchant-compensate.txt 换所有人 = IAM 单事务转让（#2546 语义）：200 + 本地指针切换
#   r7  R7-merchant-bind-pending.txt 转让失败 → 502/50200 + 本地指针不变（无半态）
#   r8  R8-staff-role-errors.txt   直属员工改角色 IAM 失败 → 200 + role_errors + role 已更新
#   r9  R9-failfast-regression.txt 既有 fail-fast 三入口回归（502/500/500）
#   r10 R10-build.txt              go build ./... + 定向测试（含 2375 翻转断言回归）
#
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`
# 必须在 fix commit 之后、干净树（无未提交的已跟踪改动）上执行。
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|r10) ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7|r8|r9|r10>" >&2
    exit 2
    ;;
esac

ROOT="$(git rev-parse --show-toplevel)"
HEAD_FULL="$(git rev-parse HEAD)"
HEAD_SHORT="$(git rev-parse --short HEAD)"
# #2852：证据产物的落盘目录可覆盖（回归行不得改写其它 Issue 的已提交产物）。
EVID="${VERIFY_2461_EVID_DIR:-$ROOT/docs/evidence/2461}"
mkdir -p "$EVID"

# #2852：零用例守卫（选择器零匹配时 go test 仍 exit 0 → 必须显式判失败）。
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/go-test-guard.sh
. "$SCRIPT_DIR/go-test-guard.sh"

DIRTY=false
# #2852 Rev.2 / D10：只排除本次产物目录（可被 VERIFY_2461_EVID_DIR 覆盖）与 tmp/，
# 不排除整棵 docs/evidence —— 否则跨 Issue 改写历史产物在 provenance 上不可见。
EVID_REL="$(realpath --relative-to="$ROOT" "$EVID" 2>/dev/null || printf '%s' "$EVID")"
# 调用方（如 verify-2852.sh）可用 EVID_EXTRA_EXCLUDE=<a:b> 声明「同一次证据运行的其它产物目录」，
# 仍然只排除产物目录（不排除整棵 docs/evidence），跨 Issue 改写照样可见。
EXCL=(":(exclude)$EVID_REL" ":(exclude)tmp")
if [ -n "${EVID_EXTRA_EXCLUDE:-}" ]; then
  IFS=':' read -r -a _extra <<< "$EVID_EXTRA_EXCLUDE"
  for _e in "${_extra[@]}"; do [ -n "$_e" ] && EXCL+=(":(exclude)$_e"); done
fi
if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no -- . "${EXCL[@]}")" ]; then
  DIRTY=true
fi

export PATH="/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-25432}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-tune_secret_2026}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2461}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$ROOT/tmp/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"

provenance() {
  echo "# build=1.0.${HEAD_SHORT} # commit=${HEAD_FULL} # dirty=${DIRTY}"
}

run_pkg_test() { # package, regex, timeout(default 15m)
  local pkg="$1" regex="$2" to="${3:-15m}"
  ( cd "$ROOT/backend" && go test "./$pkg" -run "$regex" -count=1 -v -timeout "$to" )
}

emit() { # artifact_basename, log_file
  local artifact="$1" log="$2" ran
  # #2852 Rev.2：守卫失败时也必须留痕（provenance + TESTS_EXECUTED=0 + RESULT: FAIL），
  # 否则会留下「旧绿产物 + 执行器红」的半态，后续审计无法从产物本身看出失败。
  if ! ran="$(gtg_require_ran "$log" "$MODE")"; then
    {
      provenance
      cat "$log"
      printf '%s\n' "$ran"
      printf '# RESULT: FAIL (%s: zero executed or zero passed test cases — see TESTS_* counters)\n' "$MODE"
    } > "$EVID/$artifact"
    echo "ARTIFACT=$EVID/$artifact"
    echo "ASSERT_FAIL: guard rejected the run ($MODE) — no executed/passing test case" >&2
    exit 1
  fi
  provenance > "$EVID/$artifact"
  cat "$log" >> "$EVID/$artifact"
  echo "$ran" >> "$EVID/$artifact"
  echo "ARTIFACT=$EVID/$artifact"
}

require_tokens() { # log, token...
  local log="$1"; shift
  local missing=""
  local tok
  for tok in "$@"; do
    if ! grep -Fq -- "$tok" "$log"; then
      missing="$missing [$tok]"
    fi
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >&2
    return 1
  fi
  return 0
}

LOG="$(mktemp "$ROOT/tmp/verify-2461-${MODE}.XXXXXX.log")" || exit 1
trap 'rm -f "$LOG"' EXIT

case "$MODE" in
  r1)
    run_pkg_test services '^TestUpdateUserRoleInOrgJSONBody_2461$' >"$LOG" 2>&1 || { cat "$LOG"; exit 1; }
    require_tokens "$LOG" 'METHOD=PUT' 'PATH=/api/v1/organizations/ORG1/users/USER1/role' 'HAS_QUERY=0' 'BODY={"role":"STAFF"}' 'AUTH=service' || { cat "$LOG"; exit 1; }
    emit 'R1-client-service.txt' "$LOG"
    ;;
  r2)
    run_pkg_test services '^TestUpdateUserRoleInOrgWithTokenJSONBody_2461$' >"$LOG" 2>&1 || { cat "$LOG"; exit 1; }
    require_tokens "$LOG" 'METHOD=PUT' 'HAS_QUERY=0' 'BODY={"role":"ADMIN"}' 'AUTH=user-token' || { cat "$LOG"; exit 1; }
    emit 'R2-client-token.txt' "$LOG"
    ;;
  r3)
    run_pkg_test services '^TestUpdateUserRoleInOrg400NotSwallowed_2461$' >"$LOG" 2>&1 || { cat "$LOG"; exit 1; }
    require_tokens "$LOG" 'ERR_CONTAINS_400=1' 'ERR_CONTAINS_ROLE_REQUIRED=1' || { cat "$LOG"; exit 1; }
    emit 'R3-client-400.txt' "$LOG"
    ;;
  r4)
    run_pkg_test handlers '^TestUpdateMemberRoleIAMFailFast_2461$' >"$LOG" 2>&1 || { cat "$LOG"; exit 1; }
    require_tokens "$LOG" 'STATUS=502' 'LOCAL_UNCHANGED=1' 'IAM_ROLE_CALLS=1' || { cat "$LOG"; exit 1; }
    emit 'R4-site-failfast.txt' "$LOG"
    ;;
  r5)
    run_pkg_test handlers '^TestUpdateMemberRoleTemplateErrorsVisible_2461$' >"$LOG" 2>&1 || { cat "$LOG"; exit 1; }
    require_tokens "$LOG" 'STATUS=200' 'ROLE_ERRORS=1' 'LOCAL_ROLE=site_admin' || { cat "$LOG"; exit 1; }
    emit 'R5-template-errors.txt' "$LOG"
    ;;
  r6)
    # #2852 / #2546：用例已从「bind 新 OWNER + demote 旧 OWNER（失败补偿）」翻转为
    # 「IAM 单事务转让」，旧选择器与旧 token 口径同时失效（historical_baseline → target_semantics）。
    run_pkg_test handlers '^TestUpdateMerchantAdminTransferReplacesBindDemote_2461$' >"$LOG" 2>&1 || { cat "$LOG"; exit 1; }
    require_tokens "$LOG" 'STATUS=200' 'ADMIN_UID_SWITCHED=1' 'IAM_TRANSFER_CALLS=1' 'IAM_BIND_CALLS=0' || { cat "$LOG"; exit 1; }
    emit 'R6-merchant-compensate.txt' "$LOG"
    ;;
  r7)
    # 转让失败 → 502 + CODE=50200，本地 admin_uid 不变；不存在 admin_pending 半态。
    run_pkg_test handlers '^TestUpdateMerchantAdminTransferFailureVisible_2461$' >"$LOG" 2>&1 || { cat "$LOG"; exit 1; }
    require_tokens "$LOG" 'STATUS=502' 'CODE=50200' 'ADMIN_UID_UNCHANGED=1' || { cat "$LOG"; exit 1; }
    emit 'R7-merchant-bind-pending.txt' "$LOG"
    ;;
  r8)
    run_pkg_test handlers '^TestUpdateStaffRoleIAMFailRoleErrors_2461$' >"$LOG" 2>&1 || { cat "$LOG"; exit 1; }
    require_tokens "$LOG" 'STATUS=200' 'ROLE_ERRORS=1' 'USERS_ROLE_UPDATED=1' || { cat "$LOG"; exit 1; }
    emit 'R8-staff-role-errors.txt' "$LOG"
    ;;
  r9)
    run_pkg_test handlers '^(TestTransitSiteMemberRoleFailFast_2461|TestPermissionManageSetUserRoleFailFast_2461|TestMerchantMemberRoleFailFast_2461)$' >"$LOG" 2>&1 || { cat "$LOG"; exit 1; }
    require_tokens "$LOG" 'TRANSIT=502' 'PERMISSION=500' 'MERCHANT_MEMBER=500' || { cat "$LOG"; exit 1; }
    emit 'R9-failfast-regression.txt' "$LOG"
    ;;
  r10)
    BUILD_EXIT=0
    {
      echo "BUILD_CMD=cd backend && go build ./..."
      ( cd "$ROOT/backend" && go build ./... ) || BUILD_EXIT=$?
      echo "BUILD_EXIT=$BUILD_EXIT"
      TESTS_FAIL=0
      # -v 是必需的：#2852 的零用例守卫只能从 === RUN / --- PASS: 行计数，
      # 去掉 -v 后本行的测试日志对「是否真的跑了用例」不可判定。
      echo "TESTS_CMD=go test ./handlers -run '2461' -v ; go test ./handlers -run '2375' -v ; go test ./services -run '2461' -v"
      ( cd "$ROOT/backend" && go test ./handlers -run '2461' -count=1 -timeout 15m -v ) || TESTS_FAIL=$((TESTS_FAIL + 1))
      ( cd "$ROOT/backend" && go test ./handlers -run '2375' -count=1 -timeout 15m -v ) || TESTS_FAIL=$((TESTS_FAIL + 1))
      ( cd "$ROOT/backend" && go test ./services -run '2461' -count=1 -timeout 15m -v ) || TESTS_FAIL=$((TESTS_FAIL + 1))
      echo "TESTS_FAIL=$TESTS_FAIL"
    } >"$LOG" 2>&1
    require_tokens "$LOG" 'BUILD_EXIT=0' 'TESTS_FAIL=0' || { cat "$LOG"; exit 1; }
    emit 'R10-build.txt' "$LOG"
    ;;
esac

echo "RESULT: PASS ($MODE)"
