#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3260.sh — evidence runner for #3260
#   sites.type 枚举规范化（direct/franchise/transit）+ 直营建店口径 + 合作店拒绝
#
# 用法：bash scripts/verify-3260.sh <r1..r9|selfcheck> [<row> ...]
#   r1  docs/evidence/3260/R1-create.txt          POST /api/merchant/sites 白名单/拒绝
#   r2  docs/evidence/3260/R2-update.txt          PUT /api/merchant/sites/:id 保留原值/禁止降级
#   r3  docs/evidence/3260/R3-import.txt          批量导入归一/拒绝/模板 + dry-run 同结论
#   r4  docs/evidence/3260/R4-iam-sync.txt        IAM 端点同步新建站点 type=direct
#   r5  docs/evidence/3260/R5-migration.txt       迁移 20261209001 up/down/幂等/fail-fast
#   r6  docs/evidence/3260/R6-inventory.txt       只读清点脚本（fixture 模式，不触库）
#   r7  docs/evidence/3260/R7-docs.txt            docs/spec/api/api.md 临时口径
#   r8  docs/evidence/3260/R8-bootstrap-sync.txt  启动期 IAM 同步建站 type=direct（审计 Bug 1）
#   r9  docs/evidence/3260/R9-dev-seed.txt        dev 种子脚本（Go + SQL）写 direct
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 唯一源是计划 `## Evidence Contract`）。
#   * 重命令（go test）经 scripts/heavy-run.sh（host 锁只包单条命令）；
#     行级命令只用 `-run` 定向用例（P20：本单不跑全量套件）。
#   * 测试库必须可达（POSTGRES_* / TUNELOOP_TEST_DB）；不可达时 go test 直接非 0，
#     不 skip 出绿证。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="bdd6084a13d6372ca99cff764e7721233f983eee"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-9]|selfcheck) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3260.sh <r1..r9|selfcheck> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3260.sh <r1..r9|selfcheck> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3260
OUT_DIR="$REPO/docs/evidence/$ISSUE"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3260}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3260}"
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3260}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$OUT_DIR" "$REPO/tmp" "$TMPDIR" "$GOCACHE"

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

if printf '%s\n' "${ROWS[@]}" | grep -qx selfcheck; then
  verify_lib_provenance "$ISSUE" || exit 2
  verify_lib_finish "$ISSUE"
  exit $?
fi

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# emit_go_tokens <log> <prefix> — 只搬运契约 token（测试自己产出），不手写取值。
emit_go_tokens() {
  local log=$1 prefix=$2
  grep -oE "^${prefix}[A-Z0-9_]+=[0-9]+$" "$log" 2>/dev/null | sort -u | while IFS= read -r line; do
    verify_lib_emit "$line"
  done
}

# run_go_row <row-id> <dir> <test-name> <token-prefix>
run_go_row() {
  local row=$1 dir=$2 test_name=$3 prefix=$4
  local raw="$WORK/$row.log" rc
  ( cd "$REPO/backend/$dir" && heavy go test . -run "^${test_name}\$" -count=1 -v ) >"$raw" 2>&1
  rc=$?
  echo "--- $row: -run ^${test_name}\$ exit=$rc ---"
  emit_go_tokens "$raw" "$prefix"
  if [ "$rc" != "0" ]; then
    echo "--- last lines of the failing test (filtered) ---"
    tail -n 20 "$raw" | grep -vE 'go test' || true
  fi
  verify_lib_finish "$ISSUE"
}

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  run_go_row r1 handlers TestSiteTypeCreate_3260 CREATE_
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  run_go_row r2 handlers TestSiteTypeUpdate_3260 UPDATE_
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  local raw="$WORK/r3.log" rc
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestSiteTypeBulkImport_3260$' -count=1 -v ) >"$raw" 2>&1
  rc=$?
  echo "--- r3: -run ^TestSiteTypeBulkImport_3260$ exit=$rc ---"
  grep -oE '^(IMPORT_[A-Z0-9_]+|TEMPLATE_[A-Z0-9_]+)=[0-9]+$' "$raw" 2>/dev/null | sort -u | while IFS= read -r line; do
    verify_lib_emit "$line"
  done
  if [ "$rc" != "0" ]; then
    echo "--- last lines of the failing test (filtered) ---"
    tail -n 20 "$raw" | grep -vE 'go test' || true
  fi
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  run_go_row r4 handlers TestSyncOrganizations_SiteType_3260 SYNC_
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  local raw="$WORK/r5.log" rc
  ( cd "$REPO/backend/database" && SITE_TYPE_MIG_STRICT=1 heavy go test . -run '^TestMigrationSiteTypeEnum_3260$' -count=1 -v ) >"$raw" 2>&1
  rc=$?
  echo "--- r5: -run ^TestMigrationSiteTypeEnum_3260$ exit=$rc ---"
  emit_go_tokens "$raw" MIG_
  if [ "$rc" != "0" ]; then
    echo "--- last lines of the failing test (filtered) ---"
    tail -n 20 "$raw" | grep -vE 'go test' || true
  fi
  verify_lib_finish "$ISSUE"
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  local fixture="$WORK/site-type-3260.tsv" raw="$WORK/r6.log"
  cat >"$fixture" <<'TSV'
id	tenant_id	name	type
st-direct-1	tenant-3260	直营一	direct
st-direct-2	tenant-3260	直营二	direct
st-zh-direct	tenant-3260	中文直营	直营店
st-empty	tenant-3260	空类型	
st-partner	tenant-3260	合作店	partner
st-store	tenant-3260	历史值	store
TSV
  bash "$REPO/scripts/site-type-inventory.sh" --report --fixture "$fixture" >"$raw" 2>&1
  local rc=$?
  echo "--- r6: read-only inventory (fixture mode) exit=$rc ---"
  grep -vE '^NON_ENUM:' "$raw" | grep -E '^INV_' || true
  grep -E '^NON_ENUM:' "$raw" | head -5 || true
  grep -oE '^INV_[A-Z0-9_]+=[0-9]+$' "$raw" 2>/dev/null | sort -u | while IFS= read -r line; do
    verify_lib_emit "$line"
  done
  verify_lib_finish "$ISSUE"
}

row_r7() {
  verify_lib_provenance "$ISSUE" || return 2
  local doc="$REPO/docs/spec/api/api.md"
  local whitelist=0 franchise_closed=0 unsupported=0 refs_parent=0 refs_beaconiam=0
  grep -qF 'type` 白名单 = `direct' "$doc" && whitelist=1
  grep -qF '加盟店建店暂未开放' "$doc" && franchise_closed=1
  grep -qF '`transit`/`partner`' "$doc" && unsupported=1
  grep -qF '#3256' "$doc" && refs_parent=1
  grep -qF 'HiJohns/beaconiam#509' "$doc" && refs_beaconiam=1
  echo "--- r7: docs/spec/api/api.md whitelist=$whitelist franchise_closed=$franchise_closed ---"
  verify_lib_emit "DOC_WHITELIST_DIRECT=$whitelist"
  verify_lib_emit "DOC_FRANCHISE_CLOSED=$franchise_closed"
  verify_lib_emit "DOC_UNSUPPORTED_VALUES=$unsupported"
  verify_lib_emit "DOC_REFS_PARENT=$refs_parent"
  verify_lib_emit "DOC_REFS_BEACONIAM=$refs_beaconiam"
  verify_lib_finish "$ISSUE"
}

row_r8() {
  verify_lib_provenance "$ISSUE" || return 2
  run_go_row r8 services TestSyncIAMOrganizations_SiteType_3260 BOOTSTRAP_
}

row_r9() {
  verify_lib_provenance "$ISSUE" || return 2
  local gofile="$REPO/backend/scripts/init_test_data.go"
  local sqlfile="$REPO/backend/scripts/init_test_data.sql"
  local raw="$WORK/r9.log" rc compiles=0 go_direct=0 sql_direct=0
  # 显式列文件时 //go:build ignore 被忽略，因此这条命令真的编译该脚本。
  ( cd "$REPO/backend" && heavy go build -o /dev/null ./scripts/init_test_data.go ) >"$raw" 2>&1
  rc=$?
  echo "--- r9: go build -o /dev/null ./scripts/init_test_data.go exit=$rc ---"
  [ "$rc" = "0" ] && compiles=1
  grep -q 'SiteTypeDirect' "$gofile" && go_direct=1
  local block
  block="$(sed -n '/INSERT INTO sites/,/^)/p' "$sqlfile")"
  if printf '%s\n' "$block" | head -1 | grep -q 'type' && printf '%s\n' "$block" | grep -q "'direct'"; then
    sql_direct=1
  fi
  echo "--- r9: seed go_direct=$go_direct sql_direct=$sql_direct ---"
  if [ "$rc" != "0" ]; then
    tail -n 20 "$raw" | grep -vE 'go build' || true
  fi
  verify_lib_emit "SEED_GO_COMPILES=$compiles"
  verify_lib_emit "SEED_GO_TYPE_DIRECT=$go_direct"
  verify_lib_emit "SEED_SQL_TYPE_DIRECT=$sql_direct"
  verify_lib_finish "$ISSUE"
}

FAILED=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 || FAILED=1 ;;
    r2) row_r2 || FAILED=1 ;;
    r3) row_r3 || FAILED=1 ;;
    r4) row_r4 || FAILED=1 ;;
    r5) row_r5 || FAILED=1 ;;
    r6) row_r6 || FAILED=1 ;;
    r7) row_r7 || FAILED=1 ;;
    r8) row_r8 || FAILED=1 ;;
    r9) row_r9 || FAILED=1 ;;
    selfcheck) ;;
  esac
done
exit "$FAILED"
