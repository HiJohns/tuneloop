#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2743.sh — Evidence Contract 执行器（#2743 / #2749）。
#
# 用法：bash scripts/verify-2743.sh [--issue N] <r1|r2|r3|r4|r5|r6|r7> [<row> ...]
#
#   --issue N  证据归属 Issue（默认 2743）。同时决定 EDIR / provenance commit /
#              GOCACHE+TMPDIR 目录，使产物落到 docs/evidence/<N>/ 且 commit 指向
#              该单的 `fix(issue-<N>)` 提交（P12/P14 口径）。
#   多行       依次执行，逐行打印 `<row>: PASS|FAIL`；任一行失败 → 整体 exit 1。
#
#   r1 → docs/evidence/<N>/R1-iam-delete-client.txt  （删除组织路径契约 + 可判别错误）
#   r2 → docs/evidence/<N>/R2-site-delete.txt        （删除网点生产入口：IAM 先行 / 失败显式化 / 锚点守卫）
#   r3 → docs/evidence/<N>/R3-wiring.txt             （删除入口唯一化结构不变量，分段自解释）
#   r4 → docs/evidence/<N>/R4-orphan-report.txt      （只读孤儿组织清单纯函数 + CLI 接线 + CLI 端到端）
#   r5 → docs/evidence/<N>/R5-build-docs.txt         （build / gofmt / 编译冒烟 / api.md 契约）
#   r6 → docs/evidence/<N>/R6-backfill-compensation.txt （#2552 回填补偿夹具随删除路径契约翻转）
#   r7 → docs/evidence/<N>/R7-create-orphan-compensation.txt （#2552 建站补偿夹具随删除路径契约翻转）
#
# 每份产物首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# 并在末尾追加可 grep 的 TOKEN=VALUE 断言行。
#
# 环境（可用环境变量覆盖）：POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
# POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_local
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="10d5bf541e7c49af749a156798ed96946b3da8db"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2743
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --issue) ISSUE="${2:-}"; shift 2 ;;
    --issue=*) ISSUE="${1#*=}"; shift ;;
    -h|--help) sed -n '2,25p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-7]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: $0 [--issue N] <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
      exit 2 ;;
  esac
done
[[ "$ISSUE" =~ ^[0-9]+$ ]] || { echo "ERROR: --issue must be numeric" >&2; exit 2; }
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 [--issue N] <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
# Provenance 锚定到本单 fix commit（与 pre-ready P12/P14 同口径）。
resolve_pinned_commit() { # <pin> <issue> <default_issue>
  local pin="$1" issue="$2" default_issue="$3" json commit
  if [ "$issue" = "$default_issue" ]; then
    printf '%s\n' "$pin"
    return 0
  fi
  json="docs/evidence/$issue/evidence.json"
  commit="$(sed -n 's/^[[:space:]]*"commit":[[:space:]]*"\([0-9a-f]\{40\}\)".*/\1/p' "$json" 2>/dev/null | head -1)"
  if [ -z "$commit" ]; then
    echo "ERROR: issue $issue has no pinned commit in $json; set COMMIT=<40-hex>" >&2
    return 2
  fi
  printf '%s\n' "$commit"
}
if [ -z "${COMMIT:-}" ]; then
  COMMIT="$(resolve_pinned_commit "$FIX_COMMIT_PIN" "$ISSUE" "2743")" || exit 2
fi
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
git rev-parse --verify "${COMMIT}^{commit}" >/dev/null 2>&1 || { echo "ERROR: COMMIT not resolvable: $COMMIT" >&2; exit 2; }
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

export PATH="/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_local}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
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
#
# #2749：产物自解释——每个分段的「打印内容」与「计分 token」一一对应，避免
# 「打印 1 行 + 计分 0」看起来自相矛盾：
#   HELPER_DEFS              → 定义行（计分 ORG_DELETE_HELPER_DEFS）
#   HELPER_USES              → 调用点，**排除定义行**（计分 SITE_DELETE_HELPER_USES）
#   ALLOWED_HELPER_CALLS     → helper 自身的唯一合法调用，标记 ALLOWED_HELPER=1，不计分
#   DIRECT_USER_TOKEN_DELETES→ helper 之外的直接调用（计分 USER_TOKEN_DIRECT_DELETES；空时 (none)）
row_r3() {
  local artifact="$EDIR/R3-wiring.txt"
  header "$artifact"

  local -a handlers
  mapfile -t handlers < <(find backend/handlers -maxdepth 1 -name '*.go' ! -name '*_test.go' | sort)

  local helper_def_lines helper_use_lines allowed_lines direct_lines
  helper_def_lines="$(grep -Hn 'func deleteIAMOrganization(' "${handlers[@]}" 2>/dev/null || true)"
  helper_use_lines="$(grep -Hn 'deleteIAMOrganization(' "${handlers[@]}" 2>/dev/null | grep -v 'func deleteIAMOrganization(' || true)"

  # helper 自身的唯一合法 user-token 删除调用（不参与计分，单独成段标注）。
  allowed_lines="$(grep -Hn 'DeleteOrganizationWithToken(' backend/handlers/iam_org_delete.go 2>/dev/null || true)"

  local -a other_handlers
  mapfile -t other_handlers < <(printf '%s\n' "${handlers[@]}" | grep -v '^backend/handlers/iam_org_delete.go$')
  direct_lines="$(grep -Hn 'DeleteOrganizationWithToken(' "${other_handlers[@]}" 2>/dev/null || true)"

  local namespaced helper_defs helper_uses includes_def allowed_count direct_user
  namespaced="$(grep -c 'namespaces/%s/organizations/%s' backend/services/iam_client.go 2>/dev/null || true)"
  helper_defs="$(printf '%s\n' "$helper_def_lines" | sed '/^[[:space:]]*$/d' | wc -l)"
  helper_uses="$(printf '%s\n' "$helper_use_lines" | sed '/^[[:space:]]*$/d' | wc -l)"
  includes_def="$(printf '%s\n' "$helper_use_lines" | grep -c 'func deleteIAMOrganization(' || true)"
  allowed_count="$(printf '%s\n' "$allowed_lines" | sed '/^[[:space:]]*$/d' | wc -l)"
  direct_user="$(printf '%s\n' "$direct_lines" | sed '/^[[:space:]]*$/d' | wc -l)"

  local allowed_token=0
  [ "${allowed_count:-0}" = "1" ] && allowed_token=1

  {
    printf 'SCANNED_FILES=%d\n' "${#handlers[@]}"
    printf '# 口径：HELPER_DEFS = 定义行；HELPER_USES = 调用点（不含定义行）；\n'
    printf '#       ALLOWED_HELPER_CALLS = helper 自身唯一合法调用（ALLOWED_HELPER=1，不计分）；\n'
    printf '#       DIRECT_USER_TOKEN_DELETES = helper 之外的直接调用（计分，空时 (none)）。\n'
    printf 'HELPER_DEFS (definition lines, expected 1):\n'
    if [ -n "$helper_def_lines" ]; then printf '%s\n' "$helper_def_lines"; else printf '(none)\n'; fi
    printf 'HELPER_USES (excludes definition line, expected 2):\n'
    if [ -n "$helper_use_lines" ]; then printf '%s\n' "$helper_use_lines"; else printf '(none)\n'; fi
    printf 'ALLOWED_HELPER_CALLS (ALLOWED_HELPER=1; not scored):\n'
    if [ -n "$allowed_lines" ]; then
      printf '%s\n' "$allowed_lines" | sed 's/$/  [ALLOWED_HELPER=1]/'
    else
      printf '(none)\n'
    fi
    printf 'DIRECT_USER_TOKEN_DELETES (excludes backend/handlers/iam_org_delete.go):\n'
    if [ -n "$direct_lines" ]; then printf '%s\n' "$direct_lines"; else printf '(none)\n'; fi
    printf 'NAMESPACED_DELETE_PATH=%s\n' "${namespaced:-0}"
    printf 'ORG_DELETE_HELPER_DEFS=%s\n' "${helper_defs:-0}"
    printf 'SITE_DELETE_HELPER_USES=%s\n' "${helper_uses:-0}"
    printf 'HELPER_USES_INCLUDES_DEF=%s\n' "${includes_def:-0}"
    printf 'ALLOWED_HELPER_DELETES=%s\n' "$allowed_token"
    printf 'USER_TOKEN_DIRECT_DELETES=%s\n' "${direct_user:-0}"
  } >> "$artifact"

  token_is "$artifact" NAMESPACED_DELETE_PATH 0 || return 1
  token_is "$artifact" ORG_DELETE_HELPER_DEFS 1 || return 1
  token_is "$artifact" SITE_DELETE_HELPER_USES 2 || return 1
  token_is "$artifact" HELPER_USES_INCLUDES_DEF 0 || return 1
  token_is "$artifact" ALLOWED_HELPER_DELETES 1 || return 1
  token_is "$artifact" USER_TOKEN_DIRECT_DELETES 0 || return 1
  grep -q '^DIRECT_USER_TOKEN_DELETES (excludes backend/handlers/iam_org_delete.go):$' "$artifact" || return 1
  printf 'R3_OK=1\n' >> "$artifact"
  return 0
}

# R4：只读孤儿组织清单（纯函数判据 + CLI 接线 + #2749 CLI 端到端）。
row_r4() {
  local artifact="$EDIR/R4-orphan-report.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./services \
      -run '^(TestComputeOrphanOrgs_2743|TestComputeOrphanOrgsEmpty_2743|TestOrphanOrgCLIFlagWired_2743|TestOrphanOrgCLI2749_.*)$' \
      -count=1 -v ) > "$log" 2>&1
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
  # #2749：CLI 端到端（正常 / 分页 / 空 / 上游 5xx / 传输失败）。
  token_is "$artifact" E2E_NORMAL_EXIT 0 || return 1
  token_is "$artifact" E2E_NORMAL_ROWS 2 || return 1
  token_is "$artifact" E2E_NORMAL_ORDER 1 || return 1
  token_is "$artifact" E2E_NORMAL_EXCLUDED 1 || return 1
  token_is "$artifact" E2E_PAGE_REQUESTS 2 || return 1
  token_is "$artifact" E2E_PAGE_TOTAL 1001 || return 1
  token_is "$artifact" E2E_PAGE_EXIT 0 || return 1
  token_is "$artifact" E2E_EMPTY_EXIT 0 || return 1
  token_is "$artifact" E2E_EMPTY_COUNT_LINES 1 || return 1
  token_is "$artifact" E2E_ERR_EXIT 1 || return 1
  token_is "$artifact" E2E_ERR_5XX_EXPLICIT 1 || return 1
  token_is "$artifact" E2E_ERR_TRANSPORT_EXPLICIT 1 || return 1
  token_is "$artifact" E2E_ERR_NO_SILENT_SUCCESS 1 || return 1
  token_is "$artifact" E2E_CASES 5 || return 1
  token_is "$artifact" E2E_FAIL 0 || return 1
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

  local -a gofmt_files=(
    backend/services/iam_client.go
    backend/services/iam_orphan_orgs.go
    backend/services/iam_orphan_orgs_cli_2749_test.go
    backend/handlers/iam_org_delete.go
    backend/handlers/site.go
    backend/main.go
    backend/services/iam_client_delete_org_2743_test.go
    backend/services/iam_orphan_orgs_2743_test.go
    backend/handlers/site_delete_iam_2743_test.go
    backend/handlers/site_name_unique_2455_test.go
  )
  local gofmt_diff
  gofmt_diff="$(gofmt -l "${gofmt_files[@]}" 2>&1 | sed '/^$/d' | wc -l)"
  printf 'GOFMT_OUTPUT:\n' >> "$artifact"
  gofmt -l "${gofmt_files[@]}" >> "$artifact" 2>&1 || true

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

overall=0
for ROW in "${ROWS[@]}"; do
  case "$ROW" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
    r6) row_r6 ;;
    r7) row_r7 ;;
  esac
  rc=$?
  if [ "$rc" = "0" ]; then
    echo "$ROW: PASS"
  else
    echo "$ROW: FAIL"
    overall=1
  fi
done
exit "$overall"
