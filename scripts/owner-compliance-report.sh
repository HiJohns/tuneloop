#!/usr/bin/env bash
# =============================================================================
# scripts/owner-compliance-report.sh — 存量 OWNER 只读巡检（#3255 D6 / R4）
#
# 目的：一次性核对「每个商户 OWNER 关系都同时具备 admin 能力」（`owner ⇒ admin`）。
# 本脚本**只读**：没有 --apply，不执行任何写语句；DB 通道额外声明 READ ONLY。
#
# 用法（模式三选一，必填）：
#   owner-compliance-report.sh --fixture <tsv> [--report]
#   owner-compliance-report.sh --dsn "<conninfo>" [--report]
#   owner-compliance-report.sh --prerelease [--report]
#
#   --report 只是**明细输出修饰**（默认已开启）：控制是否打印
#   `NON_COMPLIANT_ROW=` 行。它本身不是模式；单独使用 → exit 2（Rev 2 D6，
#   修正 Round 1 Bug 3 的语义漂移）。
#
# 输入列（DB 同形 TSV，5 列；首行可为表头，以 # 开头的行为注释）：
#   org_name, org_level, user_id, relation_role, functional_roles
#   * org_level ∈ {namespace|platform, merchant|tenant, site|branch|franchise}
#   * relation_role ∈ {OWNER, ADMIN, STAFF, WORKER, member}
#   * functional_roles 可以是 jsonb 文本形态（["merchant_admin"]）或逗号列表
#
# 组织级别派生（禁止 organizations.type —— 真实库该列 17/18 为空，Rev 2 D6）：
#   is_primary = true → platform；parent_id IS NULL → merchant；否则 site。
#
# 输出 token（供 scripts/verify-3255.sh 对账）：
#   OWNER_ROWS            商户级 OWNER 关系数（平台/网点单列，不并入本桶）
#   ADMIN_COMPLIANT       其中 functional_roles 含 merchant_admin 的行数
#   ADMIN_NON_COMPLIANT   其中缺 merchant_admin 的行数
#   PLATFORM_OWNER_ROWS   平台组织 OWNER 行数
#   SITE_OWNER_ROWS       网点/加盟级 OWNER 行数
#   NON_COMPLIANT_ROWS    实际不合格行数（= ADMIN_NON_COMPLIANT）
#   NON_COMPLIANT_LISTED  1 = 不合格行全部逐行列出（行数与 NON_COMPLIANT_ROWS 相等）
#   ROWS_READ             读到的 OWNER 关系总数（三个桶之和）
#   READONLY=1            只读模式
#   DB_WRITES=0           本脚本不存在写路径
#
# 退出码：0 成功 / 2 用法或输入损坏（缺列、非法枚举、libpq/ssh 不可用）。
# =============================================================================
set -uo pipefail

MODE=""
FIXTURE=""
DSN=""

usage() {
    sed -n '3,50p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
}

while [ $# -gt 0 ]; do
    case "$1" in
        --fixture)
            [ -z "$MODE" ] || { echo "owner-compliance-report: only one mode allowed (--fixture/--dsn/--prerelease)" >&2; usage; }
            MODE="fixture"; FIXTURE="${2:-}"; shift 2 ;;
        --dsn)
            [ -z "$MODE" ] || { echo "owner-compliance-report: only one mode allowed (--fixture/--dsn/--prerelease)" >&2; usage; }
            MODE="dsn"; DSN="${2:-}"; shift 2 ;;
        --prerelease)
            [ -z "$MODE" ] || { echo "owner-compliance-report: only one mode allowed (--fixture/--dsn/--prerelease)" >&2; usage; }
            MODE="prerelease"; shift ;;
        --report) shift ;; # 明细默认开启（D6：修饰而非模式）
        -h|--help) usage ;;
        *) echo "owner-compliance-report: unknown argument: $1" >&2; usage ;;
    esac
done

[ -n "$MODE" ] || { echo "owner-compliance-report: one of --fixture | --dsn | --prerelease is required" >&2; usage; }

EXPECTED_COLUMNS="org_name,org_level,user_id,relation_role,functional_roles"

# 只读 SQL：级别由 is_primary / parent_id 派生（不读 organizations.type）；
# functional_roles 用 jsonb_array_elements_text 展开（禁止 ::text + 逗号分词）。
SQL_TEXT="$(cat <<'SQL'
BEGIN TRANSACTION READ ONLY;
SELECT o.name,
       CASE
         WHEN o.is_primary THEN 'platform'
         WHEN o.parent_id IS NULL THEN 'merchant'
         ELSE 'site'
       END AS org_level,
       u.id,
       r.role,
       COALESCE(array_to_string(ARRAY(SELECT jsonb_array_elements_text(r.functional_roles)), ','), '') AS functional_roles
FROM user_org_relations r
JOIN organizations o ON o.id = r.org_id
JOIN users u ON u.id = r.user_id
WHERE r.is_active = true AND r.role = 'OWNER'
ORDER BY o.name;
COMMIT;
SQL
)"

# classify_tsv <file> — 逐行校验并分类，输出 `ROW|<bucket>|<0|1>|<org>|<user>`。
# 行解析用 awk -F'\t'（空中间列不塌缩；Rev 2 D6 禁止 IFS 折叠式读取）。
classify_tsv() {
    awk -F'\t' '
      function bad(msg) {
        printf "owner-compliance-report: %s:%d: %s (expected 5 tab-separated columns: %s; got %d column(s)): [%s]\n", \
          FILENAME, NR, msg, "org_name,org_level,user_id,relation_role,functional_roles", NF, $0 > "/dev/stderr"
        exit 2
      }
      /^[[:space:]]*$/ { next }
      /^#/ { next }
      {
        if (NF != 5) bad("wrong column count")
        level = $2
        if (!header_seen) {
          header_seen = 1
          if (tolower(level) ~ /^(org_)?level$/) next
        }
        if ($1 == "") bad("missing column org_name")
        if ($3 == "") bad("missing column user_id")
        role = toupper($4)
        gsub(/[[:space:]]/, "", role)
        if (role !~ /^(OWNER|ADMIN|STAFF|WORKER|MEMBER)$/) bad("invalid relation_role=" $4)
        if (role != "OWNER") next
        lv = tolower(level)
        gsub(/[[:space:]]/, "", lv)
        if (lv ~ /^(namespace|platform)$/) bucket = "platform"
        else if (lv ~ /^(merchant|tenant)$/) bucket = "merchant"
        else if (lv ~ /^(site|branch|franchise)$/) bucket = "site"
        else bad("invalid org_level=" level)
        fn = tolower($5)
        gsub(/\[/, "", fn)
        gsub(/\]/, "", fn)
        gsub(/"/, "", fn)
        gsub(/,/, " ", fn)
        n = split(fn, parts, /[[:space:]]+/)
        compliant = 0
        for (i = 1; i <= n; i++) if (parts[i] == "merchant_admin") compliant = 1
        printf "ROW|%s|%d|%s|%s\n", bucket, compliant, $1, $3
      }
    ' "$1"
}

# emit_tokens <classified-file> — 汇总 + 逐行明细。
emit_tokens() {
    local rows=0 merchant=0 compliant=0 non_compliant=0 platform=0 site=0 listed=0
    local detail_file detail_count kind bucket verdict org user
    detail_file="$(mktemp "${TMPDIR:-/tmp}/owner-compliance-detail.XXXXXX")" || exit 2
    while IFS='|' read -r kind bucket verdict org user; do
        [ "$kind" = "ROW" ] || continue
        rows=$((rows + 1))
        case "$bucket" in
            merchant)
                merchant=$((merchant + 1))
                if [ "$verdict" = "1" ]; then
                    compliant=$((compliant + 1))
                else
                    non_compliant=$((non_compliant + 1))
                    printf 'NON_COMPLIANT_ROW=%s/%s\n' "$org" "$user" >> "$detail_file"
                fi
                ;;
            platform) platform=$((platform + 1)) ;;
            site) site=$((site + 1)) ;;
        esac
    done < "$1"
    detail_count="$(wc -l < "$detail_file" | tr -d ' ')"
    if [ "$detail_count" = "$non_compliant" ]; then
        listed=1
    fi
    cat "$detail_file"
    rm -f "$detail_file"
    printf 'OWNER_ROWS=%d\n' "$merchant"
    printf 'ADMIN_COMPLIANT=%d\n' "$compliant"
    printf 'ADMIN_NON_COMPLIANT=%d\n' "$non_compliant"
    printf 'PLATFORM_OWNER_ROWS=%d\n' "$platform"
    printf 'SITE_OWNER_ROWS=%d\n' "$site"
    printf 'NON_COMPLIANT_ROWS=%d\n' "$non_compliant"
    printf 'NON_COMPLIANT_LISTED=%d\n' "$listed"
    printf 'ROWS_READ=%d\n' "$rows"
    printf 'READONLY=1\n'
    printf 'DB_WRITES=0\n'
}

report_from() { # raw-file
    local raw="$1" rows_file rc
    rows_file="$(mktemp "${TMPDIR:-/tmp}/owner-compliance-rows.XXXXXX")" || exit 2
    classify_tsv "$raw" > "$rows_file"
    rc=$?
    if [ "$rc" != "0" ]; then
        rm -f "$rows_file"
        echo "owner-compliance-report: input rejected (exit $rc); no rows classified" >&2
        exit 2
    fi
    emit_tokens "$rows_file"
    rm -f "$rows_file"
}

read_fixture() {
    local file="$1"
    [ -n "$file" ] || { echo "owner-compliance-report: --fixture requires a file" >&2; exit 2; }
    [ -r "$file" ] || { echo "owner-compliance-report: fixture not readable: $file" >&2; exit 2; }
    report_from "$file"
}

# run_query <raw-out> <err-out> <command...> — stdin 传 SQL；失败 exit 2（不产出 PASS）。
run_query() {
    local raw="$1" err="$2"
    shift 2
    if ! printf '%s\n' "$SQL_TEXT" | "$@" > "$raw" 2> "$err"; then
        echo "owner-compliance-report: read-only query failed" >&2
        sed 's/^/  /' "$err" >&2
        exit 2
    fi
}

read_dsn() {
    local psql_bin raw err
    psql_bin="${PSQL_BIN:-$(command -v psql || echo /home/coder/opt/pg/bin/psql)}"
    [ -x "$psql_bin" ] || { echo "owner-compliance-report: psql not available for --dsn" >&2; exit 2; }
    [ -n "$DSN" ] || { echo "owner-compliance-report: --dsn requires a conninfo" >&2; exit 2; }
    raw="$(mktemp "${TMPDIR:-/tmp}/owner-compliance-db.XXXXXX")" || exit 2
    err="$(mktemp "${TMPDIR:-/tmp}/owner-compliance-db-err.XXXXXX")" || exit 2
    run_query "$raw" "$err" "$psql_bin" "$DSN" -X -q -A -F $'\t' -t
    rm -f "$err"
    report_from "$raw"
    rm -f "$raw"
}

read_prerelease() {
    local host="${OWNER_AUDIT_SSH_HOST:-cadenza}"
    local db container tab remote raw err
    if ! db="$(ssh "$host" "sed -n 's/^BEACONIAM_DB=//p' /opt/tuneloop-pre/apps/beaconiam/.env | tail -1" 2>/dev/null)"; then
        echo "owner-compliance-report: cannot read BEACONIAM_DB on $host" >&2
        exit 2
    fi
    [ -n "$db" ] || { echo "owner-compliance-report: BEACONIAM_DB empty on $host" >&2; exit 2; }
    if ! container="$(ssh "$host" "docker ps --format '{{.Names}}' | grep -i postgres | head -1" 2>/dev/null)"; then
        echo "owner-compliance-report: cannot list postgres containers on $host" >&2
        exit 2
    fi
    [ -n "$container" ] || { echo "owner-compliance-report: no postgres container on $host" >&2; exit 2; }
    raw="$(mktemp "${TMPDIR:-/tmp}/owner-compliance-pre.XXXXXX")" || exit 2
    err="$(mktemp "${TMPDIR:-/tmp}/owner-compliance-pre-err.XXXXXX")" || exit 2
    tab=$'\t'
    remote="docker exec -i ${container} psql -U beaconiam_user -d ${db} -X -q -A -F '${tab}' -t -f -"
    run_query "$raw" "$err" ssh "$host" "$remote"
    rm -f "$err"
    printf 'DB_SOURCE=prerelease:%s:%s\n' "$host" "$db" >&2
    report_from "$raw"
    rm -f "$raw"
}

case "$MODE" in
    fixture) read_fixture "$FIXTURE" ;;
    dsn) read_dsn ;;
    prerelease) read_prerelease ;;
esac
