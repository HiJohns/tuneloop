#!/usr/bin/env bash
# =============================================================================
# scripts/check-iam-relation-roles.sh — IAM 关系角色只读巡检（#3257）
#
# IAM 的 `user_org_relations.role` 只允许 4 个值：
#   OWNER / ADMIN / STAFF / member
# `repair_technician` / `staff` / `merchant_staff` / `site_member` 是**客户角色**
# （customer role，落 `functional_roles`），出现在关系角色列即为脏数据（#3054 存量 5 行）。
#
# 本脚本**只读**：
#   * fixture 模式零连接（`--iam-fixture`），用于离线复跑与 CI；
#   * 真实库模式连接后立即 `SET default_transaction_read_only = on`，源码无写入语句，
#     输出恒为 `DB_WRITES=0`。
#
# 用法：
#   bash scripts/check-iam-relation-roles.sh                      # 真实库（BEACONIAM_DB_*）
#   bash scripts/check-iam-relation-roles.sh --iam-fixture FILE    # 离线 TSV
#   bash scripts/check-iam-relation-roles.sh --expect-none        # 有非法行 → exit 1
#
# fixture 格式（TSV，`#` 注释行与空行忽略，必须 6 列）：
#   user_id  org_id  role  functional_roles(逗号分隔或空)  is_active(0|1)  org_parent_id(空=根)
#
# 输出 token（逐字，供 runbook / 证据解析）：
#   ACTIVE_RELATION_ROWS=<n>       is_active=1 的关系行数
#   ILLEGAL_RELATION_ROLES=<n>     其中 role 不属于 4 值集合的行数
#   ILLEGAL_ROLE_KINDS=<n>         非法取值的**种类数**
#   TECH_MEMBER_RELATIONS=<n>      role 逐字 `member` 且 functional_roles 含
#                                  repair_technician 的 active 行数（#3257 D-11：
#                                  技师关系角色必须是 STAFF；member 不产生登录上下文）
#   INACTIVE_IGNORED=<n>           is_active=0 的行数（永不计数为非法）
#   DB_WRITES=0
#   DETAIL role=<role> count=<n>   每个非法取值一行（按 role 升序）
#   RESULT: PASS                   巡检完成（判定是否通过看 ILLEGAL_RELATION_ROLES /
#                                  TECH_MEMBER_RELATIONS / 退出码）
#
# 退出码：0 正常；1 `--expect-none` 命中非法行或技师 member 关系；2 参数/env/连接错误；
#         3 fixture 损坏
# =============================================================================
set -uo pipefail

READONLY_GUARD="SET default_transaction_read_only = on;"

LEGAL_ROLES=("OWNER" "ADMIN" "STAFF" "member")

usage() {
  sed -n '3,40p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

IAM_FIXTURE=""
EXPECT_NONE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --iam-fixture)
      [ $# -ge 2 ] || usage
      IAM_FIXTURE="$2"
      shift 2
      ;;
    --iam-fixture=*)
      IAM_FIXTURE="${1#*=}"
      shift
      ;;
    --expect-none)
      EXPECT_NONE=1
      shift
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage
      ;;
  esac
done

iam_env_value() { # suffix
  local suffix="$1"
  case "$suffix" in
    NAME)
      printf '%s' "${BEACONIAM_DB_NAME:-${BEACONIAM_DB:-}}"
      ;;
    *)
      local upper="BEACONIAM_DB_$suffix"
      printf '%s' "${!upper:-}"
      ;;
  esac
}

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/check-iam-relation-roles.XXXXXX")" || exit 2
trap 'rm -rf "$WORK_DIR"' EXIT

ROWS_FILE="$WORK_DIR/rows.tsv"
: > "$ROWS_FILE"

if [ -n "$IAM_FIXTURE" ]; then
  [ -r "$IAM_FIXTURE" ] || { echo "ERROR: fixture not readable: $IAM_FIXTURE" >&2; exit 2; }
  SOURCE=fixture
  cat "$IAM_FIXTURE" > "$WORK_DIR/input.tsv" || exit 3
else
  SOURCE=live
  command -v psql >/dev/null 2>&1 || { echo "ERROR: psql not found (use --iam-fixture for offline mode)" >&2; exit 2; }
  HOST="$(iam_env_value HOST)"
  PORT="$(iam_env_value PORT)"
  USER_NAME="$(iam_env_value USER)"
  PASSWORD="$(iam_env_value PASSWORD)"
  DB_NAME="$(iam_env_value NAME)"
  for pair in "BEACONIAM_DB_HOST|$HOST" "BEACONIAM_DB_USER|$USER_NAME" "BEACONIAM_DB_NAME|$DB_NAME"; do
    if [ -z "${pair#*|}" ]; then
      echo "ERROR: missing env ${pair%%|*}" >&2
      exit 2
    fi
  done
  : "${PORT:=5432}"
  # 只读 SQL：functional_roles 展平成逗号串，org_parent_id 不在关系表 → 输出空列，
  # 保持与 fixture 完全相同的 6 列形态（同一判定函数）。
  SQL="SELECT user_id::text,
              org_id::text,
              role,
              COALESCE(array_to_string(ARRAY(
                SELECT jsonb_array_elements_text(COALESCE(functional_roles, '[]'::jsonb))
              ), ','), ''),
              CASE WHEN is_active THEN '1' ELSE '0' END,
              ''
         FROM user_org_relations
        ORDER BY role, user_id"
  PGOPTIONS="-c default_transaction_read_only=on" \
  PGPASSWORD="$PASSWORD" \
  psql -X -q -A -t -F $'\t' -v ON_ERROR_STOP=1 \
       -h "$HOST" -p "$PORT" -U "$USER_NAME" -d "$DB_NAME" \
       -c "$READONLY_GUARD" -c "$SQL" > "$WORK_DIR/input.tsv" 2> "$WORK_DIR/psql.err" || {
      echo "ERROR: iam connection or query failed (BEACONIAM_DB_HOST=$HOST DB=$DB_NAME)" >&2
      sed -n '1,5p' "$WORK_DIR/psql.err" >&2
      exit 2
    }
fi

# ---------------------------------------------------------------- 唯一判定函数
# 一次遍历：校验形态（6 列 / is_active ∈ {0,1}）→ 计数 → 逐行落 DETAIL 明细。
awk -F'\t' -v kinds_out="$WORK_DIR/kinds.tsv" '
function trim(s) { gsub(/^[ \r]+/, "", s); gsub(/[ \r]+$/, "", s); return s }
BEGIN {
  legal["OWNER"] = 1; legal["ADMIN"] = 1; legal["STAFF"] = 1; legal["member"] = 1
  active = 0; illegal = 0; inactive = 0; kinds = 0; tech_member = 0
}
# has_tech(froles)：functional_roles 是逗号分隔串，逐项逐字比较（大小写敏感，
# 与关系角色判定同口径）。
function has_tech(froles,   n, i, items, code, t) {
  t = trim(froles)
  if (t == "") return 0
  n = split(t, items, ",")
  for (i = 1; i <= n; i++) {
    code = trim(items[i])
    if (code == "repair_technician") return 1
  }
  return 0
}
/^[ \t]*#/ { next }
/^[ \t]*$/ { next }
{
  if (NF != 6) { invalid = 1; printf "line %d: expected 6 columns, got %d\n", NR, NF > "/dev/stderr"; exit 3 }
  act = trim($5)
  if (act != "0" && act != "1") { invalid = 1; printf "line %d: is_active must be 0|1, got %q\n", NR, act > "/dev/stderr"; exit 3 }
  role = trim($3)
  if (act == "0") { inactive++; next }
  active++
  if (!(role in legal)) {
    illegal++
    count[role]++
  }
  # #3257 D-11：技师关系角色必须是 STAFF（member 不产生登录上下文 → 技师失去商户子树）。
  if (role == "member" && has_tech($4)) tech_member++
}
END {
  if (invalid) exit 3
  printf "ACTIVE_RELATION_ROWS=%d\n", active + 0
  printf "ILLEGAL_RELATION_ROLES=%d\n", illegal + 0
  for (k in count) kinds++
  printf "ILLEGAL_ROLE_KINDS=%d\n", kinds + 0
  printf "TECH_MEMBER_RELATIONS=%d\n", tech_member + 0
  printf "INACTIVE_IGNORED=%d\n", inactive + 0
  for (k in count) printf "%s\t%d\n", k, count[k] > kinds_out
}' "$WORK_DIR/input.tsv" > "$WORK_DIR/tokens.txt"
SCAN_RC=$?
cat "$WORK_DIR/tokens.txt"
if [ "$SCAN_RC" = "3" ]; then
  echo "FIXTURE_INVALID=1"
  exit 3
elif [ "$SCAN_RC" != "0" ]; then
  echo "ERROR: scan failed (rc=$SCAN_RC)" >&2
  exit 2
fi

if [ -s "$WORK_DIR/kinds.tsv" ]; then
  while IFS=$'\t' read -r role n; do
    printf 'DETAIL role=%s count=%s\n' "$role" "$n"
  done < <(LC_ALL=C sort -t$'\t' -k1,1 "$WORK_DIR/kinds.tsv")
fi

printf 'SCAN_SOURCE=%s\n' "$SOURCE"
printf 'LEGAL_ROLES=%s\n' "$(printf '%s,' "${LEGAL_ROLES[@]}" | sed 's/,$//')"
printf 'DB_WRITES=0\n'

ILLEGAL_TOTAL="$(sed -n 's/^ILLEGAL_RELATION_ROLES=//p' "$WORK_DIR/tokens.txt")"
ILLEGAL_TOTAL="${ILLEGAL_TOTAL:-0}"
TECH_MEMBER_TOTAL="$(sed -n 's/^TECH_MEMBER_RELATIONS=//p' "$WORK_DIR/tokens.txt")"
TECH_MEMBER_TOTAL="${TECH_MEMBER_TOTAL:-0}"

# #3257 D-11：--expect-none 同时约束「非法关系角色」与「技师 member 关系」。
if [ "$EXPECT_NONE" = "1" ] && { [ "$ILLEGAL_TOTAL" != "0" ] || [ "$TECH_MEMBER_TOTAL" != "0" ]; }; then
  printf 'EXPECT_NONE=violated\n'
  echo "RESULT: PASS"
  exit 1
fi
if [ "$EXPECT_NONE" = "1" ]; then
  printf 'EXPECT_NONE=ok\n'
fi

echo "RESULT: PASS"
exit 0
