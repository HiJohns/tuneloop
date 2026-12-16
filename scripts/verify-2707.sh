#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2707.sh — Evidence Contract 执行器（#2707）。
#
# 用法：bash scripts/verify-2707.sh <r1|r2|r3|r4>
#
#   r1 → docs/evidence/2707/R1-update-org-split.txt            （改名服务 404 二分）
#   r2 → docs/evidence/2707/R2-site-rename-endpoint-missing.txt（PUT 网点改名：端点缺失 500/50015，业务 404 保持）
#   r3 → docs/evidence/2707/R3-rename-wiring.txt              （三处改名点接线结构不变量）
#   r4 → docs/evidence/2707/R4-build-docs.txt                 （build / gofmt / 编译冒烟 / api.md 口径）
#
# 每份产物首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# 并在末尾追加可 grep 的 TOKEN=VALUE 断言行。
#
# 环境（可用环境变量覆盖）：POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
# POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_DB=tuneloop_test_local
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="5103df773cbc76962dcce639a2831778894b605f"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2707
EDIR="docs/evidence/$ISSUE"
# Provenance 锚定到本单 fix commit（与 pre-ready P12/P14 同口径）。
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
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

# R1：改名服务 404 二分（端点缺失 vs 业务 404）。
row_r1() {
  local artifact="$EDIR/R1-update-org-split.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./services -run '^TestUpdateOrgEndpointMissing_2707$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" UPD404_CASES 2 || return 1
  token_is "$artifact" UPD404_FAIL 0 || return 1
  token_is "$artifact" UPD404_TYPED 1 || return 1
  token_is "$artifact" UPD404_ENDPOINT_MISSING 1 || return 1
  token_is "$artifact" UPD404_ORG_NOT_FOUND 0 || return 1
  token_is "$artifact" BIZ404_ORG_NOT_FOUND 1 || return 1
  token_is "$artifact" BIZ404_TYPED 0 || return 1
  token_is "$artifact" R1_OK 1 || return 1
  return 0
}

# R2：PUT 网点改名的生产入口（端点缺失 500/50015；业务 404 保持 404/40400）。
row_r2() {
  local artifact="$EDIR/R2-site-rename-endpoint-missing.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^TestSiteRenameEndpointMissing_2707$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" RENAME_EM_HTTP 500 || return 1
  token_is "$artifact" RENAME_EM_CODE 50015 || return 1
  token_is "$artifact" RENAME_EM_MSG_CANONICAL 1 || return 1
  token_is "$artifact" RENAME_EM_UPSTREAM_LEAK 0 || return 1
  token_is "$artifact" RENAME_EM_LOCAL_NAME_UNCHANGED 1 || return 1
  token_is "$artifact" RENAME_EM_IAM_CALLS 1 || return 1
  token_is "$artifact" RENAME_BIZ_HTTP 404 || return 1
  token_is "$artifact" RENAME_BIZ_CODE 40400 || return 1
  token_is "$artifact" RENAME_BIZ_MSG_ORG_NOT_FOUND 1 || return 1
  token_is "$artifact" R2_OK 1 || return 1
  return 0
}

# R3：三处改名点全部接线 + 判据唯一（静态结构不变量）。
row_r3() {
  local artifact="$EDIR/R3-rename-wiring.txt"
  header "$artifact"
  local -a handlers
  mapfile -t handlers < <(find backend/handlers -maxdepth 1 -name '*.go' ! -name '*_test.go' | sort)
  {
    printf 'SCANNED_FILES=%d\n' "${#handlers[@]}"
    printf 'CALL_SITES:\n'
    grep -l 'services\.ErrIAMOrgNotFound' "${handlers[@]}" || true
    printf 'HELPER_USES:\n'
    grep -n 'iamEndpointMissingFailure(' "${handlers[@]}" || true
  } >> "$artifact"

  local call_sites helper_defs helper_uses raw_endpoint
  call_sites="$(grep -l 'services\.ErrIAMOrgNotFound' "${handlers[@]}" 2>/dev/null | wc -l)"
  helper_defs="$(grep -h 'func iamEndpointMissingFailure(' "${handlers[@]}" 2>/dev/null | wc -l)"
  helper_uses="$(grep -h 'iamEndpointMissingFailure(' "${handlers[@]}" 2>/dev/null | grep -vc 'func iamEndpointMissingFailure' || true)"
  raw_endpoint="$(grep -h 'IAMEndpointMissing(' "${handlers[@]}" 2>/dev/null | wc -l)"

  {
    printf 'RENAME_CALL_SITES=%s\n' "${call_sites:-0}"
    printf 'HELPER_DEFINITIONS=%s\n' "${helper_defs:-0}"
    printf 'HELPER_USES=%s\n' "${helper_uses:-0}"
    printf 'RAW_ENDPOINT_CHECK=%s\n' "${raw_endpoint:-0}"
  } >> "$artifact"

  token_is "$artifact" RENAME_CALL_SITES 3 || return 1
  token_is "$artifact" HELPER_DEFINITIONS 1 || return 1
  token_is "$artifact" HELPER_USES 3 || return 1
  token_is "$artifact" RAW_ENDPOINT_CHECK 0 || return 1
  printf 'R3_OK=1\n' >> "$artifact"
  return 0
}

# R4：构建 / gofmt / 编译冒烟 / api.md 口径。
row_r4() {
  local artifact="$EDIR/R4-build-docs.txt"
  local build_log="$ROOT/tmp/evidence-$ISSUE/r4-build.log"
  local smoke_log="$ROOT/tmp/evidence-$ISSUE/r4-compile-smoke.log"
  header "$artifact"

  ( cd backend && run_heavy go build ./... ) > "$build_log" 2>&1
  local build_rc=$?
  cat "$build_log" >> "$artifact"

  local gofmt_diff
  gofmt_diff="$(gofmt -l \
    backend/services/iam_client.go \
    backend/services/iam_client_update_org_2707_test.go \
    backend/handlers/iam_failure.go \
    backend/handlers/site.go \
    backend/handlers/merchant.go \
    backend/handlers/transit_site_admin.go \
    backend/handlers/site_name_unique_2455_test.go \
    backend/handlers/site_rename_endpoint_missing_2707_test.go 2>&1 | sed '/^$/d' | wc -l)"
  printf 'GOFMT_OUTPUT:\n' >> "$artifact"
  gofmt -l \
    backend/services/iam_client.go \
    backend/services/iam_client_update_org_2707_test.go \
    backend/handlers/iam_failure.go \
    backend/handlers/site.go \
    backend/handlers/merchant.go \
    backend/handlers/transit_site_admin.go \
    backend/handlers/site_name_unique_2455_test.go \
    backend/handlers/site_rename_endpoint_missing_2707_test.go >> "$artifact" 2>&1 || true

  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$smoke_log" 2>&1
  local smoke_rc=$?
  cat "$smoke_log" >> "$artifact"

  local api_split api_rule
  api_split="$(grep -c '端点缺失 → 500/50015' docs/spec/api/api.md || true)"
  api_rule="$(grep -c '上游端点缺失（#2706）' docs/spec/api/api.md || true)"

  {
    printf 'BUILD_EXIT=%d\n' "$build_rc"
    printf 'GOFMT_DIFF=%s\n' "${gofmt_diff:-0}"
    printf 'COMPILE_SMOKE_EXIT=%d\n' "$smoke_rc"
    printf 'API_RENAME_404_SPLIT=%s\n' "${api_split:-0}"
    printf 'API_ENDPOINT_MISSING_RULE=%s\n' "${api_rule:-0}"
  } >> "$artifact"

  [ "$build_rc" = "0" ] || return 1
  [ "${gofmt_diff:-0}" = "0" ] || return 1
  [ "$smoke_rc" = "0" ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" GOFMT_DIFF 0 || return 1
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || return 1
  token_is "$artifact" API_RENAME_404_SPLIT 3 || return 1
  token_is "$artifact" API_ENDPOINT_MISSING_RULE 1 || return 1
  printf 'R4_OK=1\n' >> "$artifact"
  return 0
}

ROW="${1:-}"
case "$ROW" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4>" >&2
    exit 2 ;;
esac

rc=$?
if [ "$rc" = "0" ]; then
  echo "$ROW: PASS"
else
  echo "$ROW: FAIL"
fi
exit "$rc"
