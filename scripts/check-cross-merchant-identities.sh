#!/usr/bin/env bash
# =============================================================================
# scripts/check-cross-merchant-identities.sh — 跨商户身份只读巡检（#3233 D4）
#
# 只报告、不写库、不自动修复：输出「同一账号在多个商户持有 active 身份」的清单
# 与计数。存量清理需 Owner 授权 + 迁移 runbook，不属本脚本职责。
#
# 用法：
#   bash scripts/check-cross-merchant-identities.sh --fixture <csv>
#       用合成行复算（无数据库环境可复现）：
#         CSV 列：kind,user_id,tenant_id,status[,role]
#         kind ∈ merchant_member | site_member | technician_profile
#         status 空或 active = 在职；其它值 = 历史行（不参与判定）
#   bash scripts/check-cross-merchant-identities.sh
#       只读扫描数据库（psql，仅 SELECT）：
#         merchant_members   status = 'active'
#         site_members       status IS NULL / '' / 'active'（存量空值按在职）
#         technician_profiles status = 'active'
#
# 输出 token（固定口径，供 #3233 R8 证据 runner 抓取）：
#   XC_SCAN_ACCOUNTS=<n>        扫描到的账号总数
#   XC_SCAN_ROWS=<n>            属于**跨商户账号**的身份行数
#   XC_SCAN_MERCHANTS=<n>       跨商户身份涉及的商户 org 数
#   XC_SCAN_CROSS_ACCOUNTS=<n>  跨商户账号数（清单条数）
#   XC_SCAN_READONLY=1
#   XC_SCAN_DB_WRITES=0
#   READONLY=1
#   DB_WRITES=0
#
# 退出码：0 正常输出；2 用法/环境错误（不得当作通过）。
# =============================================================================
set -uo pipefail

MODE="db"
FIXTURE=""

usage() {
  sed -n '2,40p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --fixture)
      MODE="fixture"
      FIXTURE="${2:-}"
      shift 2
      ;;
    --fixture=*)
      MODE="fixture"
      FIXTURE="${1#--fixture=}"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

# summarize_rows <tsv: user_id<TAB>rows<TAB>tenant_list(comma)>
# 由逐行聚合统一计算 token（fixture 与 DB 两种模式共用同一段输出逻辑）。
summarize_rows() {
  local tsv="$1"
  printf '%s\n' "$tsv" | awk -F'\t' '
    { users++; user=$1; rows=$2; tenants=$3
      if (tenants ~ /,/) {
        cross_accounts++
        cross_rows += rows
        n = split(tenants, arr, ",")
        for (i = 1; i <= n; i++) { mset[arr[i]] = 1 }
        printf "CROSS:user=%s merchants=%s rows=%d\n", user, tenants, rows
      } else {
        printf "SKIP:user=%s merchants=%s rows=%d reason=single-merchant\n", user, tenants, rows
      }
    }
    END {
      merchants = 0
      for (k in mset) { merchants++ }
      printf "XC_SCAN_ACCOUNTS=%d\n", users + 0
      printf "XC_SCAN_ROWS=%d\n", cross_rows + 0
      printf "XC_SCAN_MERCHANTS=%d\n", merchants + 0
      printf "XC_SCAN_CROSS_ACCOUNTS=%d\n", cross_accounts + 0
    }'
}

scan_fixture() {
  local csv="$1"
  [ -r "$csv" ] || { echo "ERROR: fixture not readable: $csv" >&2; return 2; }

  local tsv
  tsv="$(awk -F',' '
    NR == 1 && $1 == "kind" { next }
    NF == 0 || $1 == "" { next }
    {
      user = $2; tenant = $3; status = $4
      if (user == "" || tenant == "") { bad = 1; next }
      if (status != "" && status != "active") { next }   # 历史行不参与判定
      key = user SUBSEP tenant
      if (!(key in seen)) {
        seen[key] = 1
        tcount[user]++
        tlist[user] = (tlist[user] == "" ? tenant : tlist[user] "," tenant)
      }
      rows[user]++
    }
    END {
      if (bad) { exit 3 }
      for (u in rows) { printf "%s\t%d\t%s\n", u, rows[u], tlist[u] }
    }' "$csv")"
  local rc=$?
  if [ "$rc" = "3" ]; then
    echo "ERROR: fixture has empty user_id/tenant_id" >&2
    return 2
  fi
  [ -n "$tsv" ] || { echo "ERROR: fixture produced no rows: $csv" >&2; return 2; }

  printf '%s\n' "$tsv" | sort >"$WORK_SUMMARY"
  summarize_rows "$(cat "$WORK_SUMMARY")"
  printf 'FIXTURE=%s\n' "$csv"
}

scan_db() {
  local psql_bin="${PSQL_BIN:-}"
  if [ -z "$psql_bin" ]; then
    psql_bin="$(command -v psql 2>/dev/null || true)"
  fi
  if [ -z "$psql_bin" ] || [ ! -x "$psql_bin" ]; then
    echo "ERROR: psql not found (set PSQL_BIN); fixture 模式可用 --fixture" >&2
    return 2
  fi

  export PGHOST="${PGHOST:-${POSTGRES_HOST:-127.0.0.1}}"
  export PGPORT="${PGPORT:-${POSTGRES_PORT:-5432}}"
  export PGUSER="${PGUSER:-${POSTGRES_USER:-tuneloop_user}}"
  export PGDATABASE="${PGDATABASE:-${TUNELOOP_DB:-tuneloop_debug}}"
  if [ -n "${POSTGRES_PASSWORD:-}" ] && [ -z "${PGPASSWORD:-}" ]; then
    export PGPASSWORD="$POSTGRES_PASSWORD"
  fi

  # 只读：单条 SELECT（无 INSERT/UPDATE/DELETE/DDL）。
  local query="
WITH active AS (
  SELECT 'merchant_member' AS kind, user_id::text AS user_id, tenant_id::text AS tenant_id
    FROM merchant_members WHERE status = 'active'
  UNION ALL
  SELECT 'site_member', user_id::text, tenant_id::text
    FROM site_members WHERE status IS NULL OR status = '' OR status = 'active'
  UNION ALL
  SELECT 'technician_profile', user_id::text, tenant_id::text
    FROM technician_profiles WHERE status = 'active'
), per_user AS (
  SELECT user_id, count(*) AS rows,
         string_agg(DISTINCT tenant_id, ',' ORDER BY tenant_id) AS tenants
    FROM active GROUP BY user_id
)
SELECT user_id || E'\t' || rows || E'\t' || tenants FROM per_user ORDER BY user_id;"

  local out rc
  out="$("$psql_bin" -X -v ON_ERROR_STOP=1 -At -F '|' -c "$query" 2>"$WORK_ERR")"
  rc=$?
  if [ "$rc" != "0" ]; then
    echo "ERROR: psql scan failed (rc=$rc)" >&2
    sed -n '1,5p' "$WORK_ERR" >&2
    return 2
  fi
  if [ -z "$out" ]; then
    printf '%s\n' "XC_SCAN_ACCOUNTS=0" "XC_SCAN_ROWS=0" "XC_SCAN_MERCHANTS=0" "XC_SCAN_CROSS_ACCOUNTS=0"
    printf 'DB=%s\n' "$PGDATABASE"
    return 0
  fi
  summarize_rows "$out"
  printf 'DB=%s\n' "$PGDATABASE"
}

# 临时目录落在项目 tmp/ 下（仓库约定：不使用系统级 /tmp）；仓库不可写时回落 TMPDIR。
SCAN_TMP_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)/tmp"
mkdir -p "$SCAN_TMP_ROOT" 2>/dev/null || SCAN_TMP_ROOT="${TMPDIR:-$(pwd)}"
WORK="$(mktemp -d "$SCAN_TMP_ROOT/xc-scan-3233-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
WORK_SUMMARY="$WORK/summary.tsv"
WORK_ERR="$WORK/err.txt"

echo "MODE=$MODE"
case "$MODE" in
  fixture) scan_fixture "$FIXTURE" || exit 2 ;;
  db) scan_db || exit 2 ;;
esac

printf 'XC_SCAN_READONLY=1\n'
printf 'XC_SCAN_DB_WRITES=0\n'
printf 'READONLY=1\n'
printf 'DB_WRITES=0\n'
exit 0
