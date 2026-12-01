#!/usr/bin/env bash
# verify-2743.sh — Evidence Contract 执行器（#2743）。
#
# 用法：bash scripts/verify-2743.sh <r1|r2|r3|r4|r5|r6|r7>
#
#   r1 → docs/evidence/2743/R1-iam-delete-client.txt  （删除组织路径契约 + 可判别错误）
#   r2 → docs/evidence/2743/R2-site-delete.txt        （删除网点生产入口：IAM 先行 / 失败显式化 / 锚点守卫）
#   r3 → docs/evidence/2743/R3-wiring.txt             （删除入口唯一化结构不变量）
#   r4 → docs/evidence/2743/R4-orphan-report.txt      （只读孤儿组织清单纯函数 + CLI 接线）
#   r5 → docs/evidence/2743/R5-build-docs.txt         （build / gofmt / 编译冒烟 / api.md 契约）
#   r6 → docs/evidence/2743/R6-backfill-compensation.txt （#2552 回填补偿夹具随删除路径契约翻转）
#   r7 → docs/evidence/2743/R7-create-orphan-compensation.txt （#2552 建站补偿夹具随删除路径契约翻转）
#
# 每份产物首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# 并在末尾追加可 grep 的 TOKEN=VALUE 断言行。
#
# 环境（可用环境变量覆盖）：POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
# POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_DB=tuneloop_test_local
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2743
EDIR="docs/evidence/$ISSUE"
# Provenance 锚定到本单 fix commit（与 pre-ready P12/P14 同口径）。
COMMIT="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

export PATH="/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_local}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TMPDIR="${TMPDIR:-$HOME/.cache/ocbuild-$ISSUE/tmp}"
export GOCACHE="${GOCACHE:-$HOME/.cache/ocbuild-$ISSUE/gocache}"
mkdir -p "$EDIR" "$TMPDIR" "$GOCACHE" "$ROOT/tmp/evidence-$ISSUE"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

provenance() {
  printf '# build=%s # commit=%s # dirty=%s' "$BUILD" "$COMMIT" "$(dirty_flag)"
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  provenance > "$artifact"
  printf '\n' >> "$artifact"
}

# extract_tokens <log> — pull `TOKEN=VALUE` lines emitted by t.Logf/echo.
extract_tokens() {
  local log="$1"
  grep -E '[A-Z][A-Za-z0-9_]+=' "$log" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Eq "^$2=$3\$" "$1"
}

# R1：删除组织（停用）的路径契约 + 可判别错误。
row_r1() {
  local artifact="$EDIR/R1-iam-delete-client.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./services -run '^TestDeleteOrganization(Contract_)?2743' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" PATH_SERVICE_OK 1 || return 1
  token_is "$artifact" PATH_USER_OK 1 || return 1
  token_is "$artifact" NAMESPACED_DELETE_PATH 0 || return 1
  token_is "$artifact" FORBIDDEN_SENTINEL 1 || return 1
  token_is "$artifact" BIZ404_SENTINEL 1 || return 1
  token_is "$artifact" SVC404_ENDPOINT_MISSING 1 || return 1
  token_is "$artifact" SVC500_TYPED 1 || return 1
  token_is "$artifact" R1_CASES 5 || return 1
  token_is "$artifact" R1_FAIL 0 || return 1
  token_is "$artifact" R1_OK 1 || return 1
  return 0
}

# R2：删除网点的生产入口（七轮：成功 / 瞬时失败 / 403 升级 / 端点缺失 / 业务 404 / 锚点 / 未绑定组织）。
row_r2() {
  local artifact="$EDIR/R2-site-delete.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^TestDeleteSiteIAMFirst_2743$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" DEL_HTTP 200 || return 1
  token_is "$artifact" DEL_IAM_CALLS 1 || return 1
  token_is "$artifact" DEL_PATH_OK 1 || return 1
  token_is "$artifact" DEL_LOCAL_STATUS closed || return 1
  token_is "$artifact" DEL_FAIL_HTTP 502 || return 1
  token_is "$artifact" DEL_FAIL_CODE 50200 || return 1
  token_is "$artifact" DEL_FAIL_LOCAL_STATUS active || return 1
  token_is "$artifact" DEL_ESC_USER_CALLS 1 || return 1
  token_is "$artifact" DEL_ESC_SVC_CALLS 1 || return 1
  token_is "$artifact" DEL_EM_HTTP 500 || return 1
  token_is "$artifact" DEL_EM_CODE 50015 || return 1
  token_is "$artifact" DEL_EM_LOCAL_STATUS active || return 1
  token_is "$artifact" DEL_BIZ404_HTTP 200 || return 1
  token_is "$artifact" DEL_ANCHOR_HTTP 400 || return 1
  token_is "$artifact" DEL_ANCHOR_CODE 40002 || return 1
  token_is "$artifact" DEL_ANCHOR_IAM_CALLS 0 || return 1
  token_is "$artifact" DEL_NOORG_IAM_CALLS 0 || return 1
  token_is "$artifact" DEL_CASES 7 || return 1
  token_is "$artifact" DEL_CASES_FAIL 0 || return 1
  token_is "$artifact" R2_OK 1 || return 1
  return 0
}

# R3：删除入口唯一化 + 坏路径清零（静态结构不变量）。
row_r3() {
  local artifact="$EDIR/R3-wiring.txt"
  header "$artifact"
  local -a handlers
  mapfile -t handlers < <(find backend/handlers -maxdepth 1 -name '*.go' ! -name '*_test.go' | sort)
  {
    printf 'SCANNED_FILES=%d\n' "${#handlers[@]}"
    printf 'HELPER_DEFS:\n'
    grep -n 'func deleteIAMOrganization(' "${handlers[@]}" || true
    printf 'HELPER_USES:\n'
    grep -n 'deleteIAMOrganization(' "${handlers[@]}" || true
    printf 'DIRECT_USER_TOKEN_DELETES:\n'
    grep -n 'DeleteOrganizationWithToken(' "${handlers[@]}" || true
  } >> "$artifact"

  local namespaced helper_defs helper_uses direct_user
  namespaced="$(grep -c 'namespaces/%s/organizations/%s' backend/services/iam_client.go 2>/dev/null || true)"
  helper_defs="$(grep -h 'func deleteIAMOrganization(' "${handlers[@]}" 2>/dev/null | wc -l)"
  helper_uses="$(grep -h 'deleteIAMOrganization(' "${handlers[@]}" 2>/dev/null | grep -vc 'func deleteIAMOrganization' || true)"
  local -a other_handlers
  mapfile -t other_handlers < <(printf '%s\n' "${handlers[@]}" | grep -v '^backend/handlers/iam_org_delete.go$')
  direct_user="$(grep -h 'DeleteOrganizationWithToken(' "${other_handlers[@]}" 2>/dev/null | wc -l)"

  {
    printf 'NAMESPACED_DELETE_PATH=%s\n' "${namespaced:-0}"
    printf 'ORG_DELETE_HELPER_DEFS=%s\n' "${helper_defs:-0}"
    printf 'SITE_DELETE_HELPER_USES=%s\n' "${helper_uses:-0}"
    printf 'USER_TOKEN_DIRECT_DELETES=%s\n' "${direct_user:-0}"
  } >> "$artifact"

  token_is "$artifact" NAMESPACED_DELETE_PATH 0 || return 1
  token_is "$artifact" ORG_DELETE_HELPER_DEFS 1 || return 1
  token_is "$artifact" SITE_DELETE_HELPER_USES 2 || return 1
  token_is "$artifact" USER_TOKEN_DIRECT_DELETES 0 || return 1
  printf 'R3_OK=1\n' >> "$artifact"
  return 0
}

# R4：只读孤儿组织清单（纯函数判据 + CLI 接线）。
row_r4() {
  local artifact="$EDIR/R4-orphan-report.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./services -run '^(TestComputeOrphanOrgs_2743|TestComputeOrphanOrgsEmpty_2743|TestOrphanOrgCLIFlagWired_2743)$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" ORPHAN_ACTIVE_LISTED 1 || return 1
  token_is "$artifact" ORPHAN_REFERENCED_EXCLUDED 1 || return 1
  token_is "$artifact" ORPHAN_INACTIVE_EXCLUDED 1 || return 1
  token_is "$artifact" ORPHAN_PRIMARY_EXCLUDED 1 || return 1
  token_is "$artifact" ORPHAN_ORDER_STABLE 1 || return 1
  token_is "$artifact" ORPHAN_CASES 5 || return 1
  token_is "$artifact" ORPHAN_FAIL 0 || return 1
  token_is "$artifact" CLI_FLAG_WIRED 1 || return 1
  token_is "$artifact" R4_OK 1 || return 1
  return 0
}

# R5：构建 / gofmt / 编译冒烟 / api.md 契约三段。
row_r5() {
  local artifact="$EDIR/R5-build-docs.txt"
  local build_log="$ROOT/tmp/evidence-$ISSUE/r5-build.log"
  local smoke_log="$ROOT/tmp/evidence-$ISSUE/r5-compile-smoke.log"
  header "$artifact"

  ( cd backend && run_heavy go build ./... ) > "$build_log" 2>&1
  local build_rc=$?
  cat "$build_log" >> "$artifact"

  local gofmt_diff
  gofmt_diff="$(gofmt -l \
    backend/services/iam_client.go \
    backend/services/iam_orphan_orgs.go \
    backend/handlers/iam_org_delete.go \
    backend/handlers/site.go \
    backend/main.go \
    backend/services/iam_client_delete_org_2743_test.go \
    backend/services/iam_orphan_orgs_2743_test.go \
    backend/handlers/site_delete_iam_2743_test.go \
    backend/handlers/site_name_unique_2455_test.go 2>&1 | sed '/^$/d' | wc -l)"
  printf 'GOFMT_OUTPUT:\n' >> "$artifact"
  gofmt -l \
    backend/services/iam_client.go \
    backend/services/iam_orphan_orgs.go \
    backend/handlers/iam_org_delete.go \
    backend/handlers/site.go \
    backend/main.go \
    backend/services/iam_client_delete_org_2743_test.go \
    backend/services/iam_orphan_orgs_2743_test.go \
    backend/handlers/site_delete_iam_2743_test.go \
    backend/handlers/site_name_unique_2455_test.go >> "$artifact" 2>&1 || true

  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$smoke_log" 2>&1
  local smoke_rc=$?
  cat "$smoke_log" >> "$artifact"

  local api_iam_first api_error_map api_anchor
  api_iam_first="$(grep -c 'IAM 权威先行' docs/spec/api/api.md || true)"
  api_error_map="$(grep -c '端点缺失 → 500/50015' docs/spec/api/api.md || true)"
  api_anchor="$(grep -c '该网点是商户/命名空间锚点网点，禁止删除' docs/spec/api/api.md || true)"

  local api_iam_first_ok=0 api_error_map_ok=0 api_anchor_ok=0
  [ "${api_iam_first:-0}" -ge 1 ] && api_iam_first_ok=1
  [ "${api_error_map:-0}" -ge 1 ] && api_error_map_ok=1
  [ "${api_anchor:-0}" -ge 1 ] && api_anchor_ok=1

  {
    printf 'BUILD_EXIT=%d\n' "$build_rc"
    printf 'GOFMT_DIFF=%s\n' "${gofmt_diff:-0}"
    printf 'COMPILE_SMOKE_EXIT=%d\n' "$smoke_rc"
    printf 'API_DELETE_IAM_FIRST=%d\n' "$api_iam_first_ok"
    printf 'API_DELETE_ERROR_MAP=%d\n' "$api_error_map_ok"
    printf 'API_DELETE_ANCHOR_GUARD=%d\n' "$api_anchor_ok"
  } >> "$artifact"

  [ "$build_rc" = "0" ] || return 1
  [ "${gofmt_diff:-0}" = "0" ] || return 1
  [ "$smoke_rc" = "0" ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" GOFMT_DIFF 0 || return 1
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || return 1
  token_is "$artifact" API_DELETE_IAM_FIRST 1 || return 1
  token_is "$artifact" API_DELETE_ERROR_MAP 1 || return 1
  token_is "$artifact" API_DELETE_ANCHOR_GUARD 1 || return 1
  printf 'R5_OK=1\n' >> "$artifact"
  return 0
}

# R6（Rev 2）：#2552 回填补偿夹具随删除路径契约翻转。
# 夹具必须建模上游真实存在的路由 `DELETE /api/v1/organizations/{id}`；
# 补偿语义不变（建 1 删 1），只把删除计数改为按真实契约统计。
row_r6() {
  local artifact="$EDIR/R6-backfill-compensation.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r6.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./services -run '^TestTransitBackfill2552_' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  local fixture_gofmt
  fixture_gofmt="$(gofmt -l backend/services/transit_site_org_backfill_2552_test.go 2>&1 | sed '/^$/d' | wc -l)"
  printf 'FIXTURE_GOFMT_OUTPUT:\n' >> "$artifact"
  gofmt -l backend/services/transit_site_org_backfill_2552_test.go >> "$artifact" 2>&1 || true
  printf 'FIXTURE_GOFMT=%s\n' "${fixture_gofmt:-0}" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  [ "${fixture_gofmt:-0}" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" UPDATE_FAILURE_COMPENSATED 1 || return 1
  token_is "$artifact" UPDATE_FAILURE_UNTOUCHED 1 || return 1
  token_is "$artifact" UPDATE_FAILURE_EXPLICIT 1 || return 1
  token_is "$artifact" DRYRUN_IAM_CREATES 0 || return 1
  token_is "$artifact" FIXTURE_GOFMT 0 || return 1
  printf 'R6_OK=1\n' >> "$artifact"
  return 0
}

# R7（Rev 3）：#2552 建站补偿夹具随删除路径契约翻转。
# 与 R6 同构：fake IAM 必须建模上游真实存在的 `DELETE /api/v1/organizations/{id}`
# 并在该分支计数；补偿语义（建 1 删 1、对外 500、本地无残留）逐字不变。
row_r7() {
  local artifact="$EDIR/R7-create-orphan-compensation.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r7.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^TestTransitSiteCreate2552_OrphanCompensated$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  local fixture_gofmt
  fixture_gofmt="$(gofmt -l backend/handlers/transit_site_admin_2552_test.go 2>&1 | sed '/^$/d' | wc -l)"
  printf 'FIXTURE_GOFMT_OUTPUT:\n' >> "$artifact"
  gofmt -l backend/handlers/transit_site_admin_2552_test.go >> "$artifact" 2>&1 || true
  printf 'FIXTURE_GOFMT=%s\n' "${fixture_gofmt:-0}" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  [ "${fixture_gofmt:-0}" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" ORPHAN_ORG_COMPENSATED 1 || return 1
  token_is "$artifact" SITE_ROWS_ON_FAILURE 0 || return 1
  token_is "$artifact" CREATE_STATUS 500 || return 1
  token_is "$artifact" FIXTURE_GOFMT 0 || return 1
  printf 'R7_OK=1\n' >> "$artifact"
  return 0
}

ROW="${1:-}"
case "$ROW" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
  r7) row_r7 ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7>" >&2
    exit 2 ;;
esac

rc=$?
if [ "$rc" = "0" ]; then
  echo "$ROW: PASS"
else
  echo "$ROW: FAIL"
fi
exit "$rc"
