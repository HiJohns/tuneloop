#!/usr/bin/env bash
# #3656 Rev3：网点成员绑定 repair_technician 的只读巡检脚本。
#   --fixture FILE    从 TSV 读取（site_id<TAB>site_org_id<TAB>user_id<TAB>roles，逗号分隔）
#   （无 --fixture）  只读数据库查询：SET default_transaction_read_only = on + SELECT
#   --expect-clean    命中异常行时 exit 1；干净时 exit 0
# 输出：SITE_TECH_ROWS=<n> / DETAIL site_id=... user_id=... / DB_WRITES=0 / RESULT: PASS|FAIL
set -uo pipefail

FIXTURE=""
EXPECT_CLEAN=0
while [ $# -gt 0 ]; do
  case "$1" in
    --fixture) FIXTURE="${2:-}"; shift 2 ;;
    --fixture=*) FIXTURE="${1#--fixture=}"; shift ;;
    --expect-clean) EXPECT_CLEAN=1; shift ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "ERROR: unknown argument $1" >&2; exit 2 ;;
  esac
done

rows_file="$(mktemp "${TMPDIR:-/tmp}/audit-site-tech-3656.XXXXXX")" || exit 2
trap 'rm -f "$rows_file"' EXIT

if [ -n "$FIXTURE" ]; then
  [ -f "$FIXTURE" ] || { echo "ERROR: fixture not found: $FIXTURE" >&2; exit 2; }
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    printf '%s\n' "$line" >> "$rows_file"
  done < "$FIXTURE"
else
  command -v psql >/dev/null 2>&1 || { echo "ERROR: psql not found (use --fixture for offline audit)" >&2; exit 2; }
  # 只读会话：default_transaction_read_only=on；仅 SELECT，无任何写入。
  psql "${DATABASE_URL:-}" -X -q -A -t -F $'\t' -v ON_ERROR_STOP=1 \
    -c "SET default_transaction_read_only = on; SELECT sm.site_id, COALESCE(s.org_id, ''), sm.user_id, COALESCE(sm.roles::text, '') || ',' || COALESCE(sm.role, '') FROM site_members sm LEFT JOIN sites s ON s.id = sm.site_id WHERE sm.status = 'active';" \
    > "$rows_file" || { echo "ERROR: read-only query failed" >&2; exit 2; }
fi

count=0
while IFS=$'\t' read -r site_id site_org user_id roles || [ -n "${site_id:-}" ]; do
  [ -n "${site_id:-}" ] || continue
  case "$site_id" in '#'*) continue ;; esac
  hit=0
  normalized="$(printf '%s' "${roles:-}" | tr -d '[]"' | tr ',' '\n')"
  while IFS= read -r role; do
    role="$(printf '%s' "$role" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
    if [ "$role" = "repair_technician" ]; then
      hit=1
      break
    fi
  done <<< "$normalized"
  if [ "$hit" = "1" ]; then
    count=$((count + 1))
    printf 'DETAIL site_id=%s site_org_id=%s user_id=%s roles=%s\n' "$site_id" "${site_org:-}" "$user_id" "${roles:-}"
  fi
done < "$rows_file"

printf 'SITE_TECH_ROWS=%s\n' "$count"
printf 'DB_WRITES=0\n'
if [ "$EXPECT_CLEAN" = "1" ] && [ "$count" -gt 0 ]; then
  printf 'RESULT: FAIL\n'
  exit 1
fi
printf 'RESULT: PASS\n'
exit 0
