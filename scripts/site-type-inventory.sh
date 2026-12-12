#!/usr/bin/env bash
# =============================================================================
# scripts/site-type-inventory.sh — sites.type 只读清点（#3260 / 父单 #3256）
#
# 迁移 `20261209001_site_type_enum_3256` 对非枚举值 fail-fast：上线前必须先用
# 本脚本列出存量非法值，由 Owner/运维逐行决定（改名、改类型或删除），迁移不做
# 静默归类。本脚本**只有只读模式**，不存在 --apply，也不会执行任何写语句。
#
# 用法：
#   bash scripts/site-type-inventory.sh --report                    # 连库只读清点
#   bash scripts/site-type-inventory.sh --report --dsn "host=... "  # 显式 DSN
#   bash scripts/site-type-inventory.sh --report --fixture rows.tsv # 离线 fixture（可测、不触库）
#
# fixture TSV 列：id <TAB> tenant_id <TAB> name <TAB> type（首行可为表头 id/tenant_id/name/type；
# type 空列视为空串，字面量 NULL 视为 NULL）。
#
# 输出（机器可判定 token）：
#   INV_ROWS_TOTAL=<n>       总行数
#   INV_ENUM_DIRECT=<n>      type='direct' 行数
#   INV_ENUM_FRANCHISE=<n>   type='franchise' 行数
#   INV_ENUM_TRANSIT=<n>     type='transit' 行数
#   INV_NON_ENUM_ROWS=<n>    非枚举行数（含空串 / NULL / 中文旧值 / partner / 未知）
#   INV_NON_ENUM_LISTED_ID=<0|1>  非枚举明细是否带 id 输出（1 = 已逐行列出）
#   INV_READONLY_MODE=1      恒为只读模式
#   INV_DB_WRITES=0          恒为 0 次写操作
#   INV_RESULT: OK
#
# 退出码：0 成功（无论是否命中非枚举值）；2 用法/连接错误。
# =============================================================================
set -uo pipefail

PROG="$(basename "$0")"

usage() {
  sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

MODE=""
FIXTURE=""
DSN=""
while [ $# -gt 0 ]; do
  case "$1" in
    --report) MODE=report; shift ;;
    --fixture) FIXTURE="${2:-}"; shift 2 ;;
    --dsn) DSN="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "ERROR: unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ "$MODE" = "report" ] || usage
[ -z "$FIXTURE" ] || [ -f "$FIXTURE" ] || { echo "ERROR: fixture not found: $FIXTURE" >&2; exit 2; }

PSQL_BIN="${PSQL_BIN:-$(command -v psql || echo /home/coder/opt/pg/bin/psql)}"

# 统一输出：一行一条记录（id, tenant_id, name, type），type 用 \N 表示 NULL。
load_fixture() {
  awk -F'\t' '
    NR == 1 && $1 == "id" { next }
    {
      type = $4
      if (type == "" ) type = "\\N_EMPTY"
      if (type == "NULL") type = "\\N"
      printf "%s\t%s\t%s\t%s\n", $1, $2, $3, type
    }
  ' "$FIXTURE"
}

load_db() {
  local conn_args=()
  if [ -n "$DSN" ]; then
    conn_args+=("$DSN")
  else
    conn_args+=(-h "${POSTGRES_HOST:-127.0.0.1}" -p "${POSTGRES_PORT:-5432}" -U "${POSTGRES_USER:-tuneloop}" -d "${TUNELOOP_DB:-tuneloop}")
  fi
  # 只读事务：任何写语句都会被数据库拒绝。
  PGPASSWORD="${POSTGRES_PASSWORD:-}" "$PSQL_BIN" "${conn_args[@]}" \
    -v ON_ERROR_STOP=1 -q -A -t -F $'\t' \
    -c "BEGIN READ ONLY; SELECT id, tenant_id, name, coalesce(type, '\\N') FROM sites ORDER BY id; COMMIT;" \
    || return 1
}

ROWS=""
if [ -n "$FIXTURE" ]; then
  ROWS="$(load_fixture)"
else
  ROWS="$(load_db)" || { echo "ERROR: read-only inventory query failed" >&2; exit 2; }
fi

total=0
direct=0
franchise=0
transit=0
non_enum=0
listed=0
while IFS=$'\t' read -r id tenant_id name typ; do
  [ -n "${id:-}" ] || continue
  total=$((total + 1))
  raw="$typ"
  case "$raw" in
    '\N_EMPTY') display="(empty)"; value="" ;;
    '\N') display="(null)"; value="" ;;
    *) display="$raw"; value="$raw" ;;
  esac
  case "$value" in
    direct) direct=$((direct + 1)) ;;
    franchise) franchise=$((franchise + 1)) ;;
    transit) transit=$((transit + 1)) ;;
    *)
      non_enum=$((non_enum + 1))
      printf 'NON_ENUM: id=%s tenant_id=%s name=%s type=%s\n' "$id" "$tenant_id" "$name" "$display"
      [ -n "$id" ] && listed=1
      ;;
  esac
done <<< "$ROWS"

echo "INV_ROWS_TOTAL=$total"
echo "INV_ENUM_DIRECT=$direct"
echo "INV_ENUM_FRANCHISE=$franchise"
echo "INV_ENUM_TRANSIT=$transit"
echo "INV_NON_ENUM_ROWS=$non_enum"
echo "INV_NON_ENUM_LISTED_ID=$listed"
echo "INV_READONLY_MODE=1"
echo "INV_DB_WRITES=0"
echo "INV_RESULT: OK"
