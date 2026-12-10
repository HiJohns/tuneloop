#!/usr/bin/env bash
# =============================================================================
# scripts/owner-compliance-report.sh — 存量 OWNER 只读巡检（#3255 D6 / R4）
#
# 目的：一次性核对「每个 OWNER 关系都同时具备 admin 能力」（`owner ⇒ admin`）。
# 本脚本**只读**：没有 --apply，不执行任何写语句；DB 通道还额外声明 READ ONLY。
#
# 用法：
#   owner-compliance-report.sh --fixture <tsv> [--report]
#   owner-compliance-report.sh --dsn "host=... dbname=..." [--report]
#
# 输入列（TSV，首行可为表头，以 # 开头的行为注释）：
#   org_name, org_level, user_id, relation_role, functional_roles
#   * org_level ∈ {namespace|platform, merchant|tenant, site|branch|franchise}
#   * relation_role ∈ {OWNER, ADMIN, STAFF, WORKER, member}
#   * functional_roles 用逗号或空格分隔
#
# 输出 token（供 scripts/verify-3255.sh 对账）：
#   OWNER_ROWS            商户级 OWNER 关系数（平台/网点单列，不并入本桶）
#   ADMIN_COMPLIANT       其中 functional_roles 含 merchant_admin 的行数
#   ADMIN_NON_COMPLIANT   其中缺 merchant_admin 的行数
#   PLATFORM_OWNER_ROWS   平台组织 OWNER 行数
#   SITE_OWNER_ROWS       网点/加盟级 OWNER 行数
#   NON_COMPLIANT_LISTED  1 = 所有不合格行已逐行列出
#   READONLY=1            只读模式
#   DB_WRITES=0           本脚本不存在写路径
#
# 退出码：0 成功 / 2 用法或输入损坏（缺列、非法枚举、libpq 不可用）。
# =============================================================================
set -uo pipefail

MODE=""
FIXTURE=""
DSN=""
REPORT=0

usage() {
    sed -n '3,30p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
}

while [ $# -gt 0 ]; do
    case "$1" in
        --fixture) MODE="fixture"; FIXTURE="${2:-}"; shift 2 ;;
        --dsn) MODE="dsn"; DSN="${2:-}"; shift 2 ;;
        --report) REPORT=1; shift ;;
        -h|--help) usage ;;
        *) echo "owner-compliance-report: unknown argument: $1" >&2; usage ;;
    esac
done

[ -n "$MODE" ] || { echo "owner-compliance-report: --fixture or --dsn is required" >&2; usage; }

EXPECTED_COLUMNS="org_name,org_level,user_id,relation_role,functional_roles"

normalize_level() {
    case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" in
        namespace|platform) printf 'platform\n' ;;
        merchant|tenant)    printf 'merchant\n' ;;
        site|branch|franchise) printf 'site\n' ;;
        *) return 1 ;;
    esac
}

# 行 → 分类结果；打印 "bucket|compliant"
classify_row() { # level role functional_roles
    local bucket level role fn
    level="$1"; role="$2"; fn="$3"
    bucket="$(normalize_level "$level")" || return 2
    role="$(printf '%s' "$role" | tr '[:lower:]' '[:upper:]' | tr -d '[:space:]')"
    case "$role" in
        OWNER|ADMIN|STAFF|WORKER|MEMBER) ;;
        *) return 2 ;;
    esac
    [ "$role" = "OWNER" ] || { printf '%s|skip\n' "$bucket"; return 0; }
    if printf '%s' "$fn" | tr ',' ' ' | tr -s ' ' '\n' | grep -qx 'merchant_admin'; then
        printf '%s|yes\n' "$bucket"
    else
        printf '%s|no\n' "$bucket"
    fi
}

emit_tokens() { # 逐行已判定的 "bucket|compliant|detail"
    local owner_rows=0 compliant=0 non_compliant=0 platform=0 site=0 listed=1
    local bucket verdict detail
    while IFS='|' read -r bucket verdict detail; do
        [ -n "$bucket" ] || continue
        case "$bucket" in
            merchant)
                case "$verdict" in
                    yes) owner_rows=$((owner_rows + 1)); compliant=$((compliant + 1)) ;;
                    no)  owner_rows=$((owner_rows + 1)); non_compliant=$((non_compliant + 1))
                         printf 'NON_COMPLIANT_ROW=%s\n' "$detail" ;;
                esac
                ;;
            platform) [ "$verdict" = "yes" ] || [ "$verdict" = "no" ] && platform=$((platform + 1)) ;;
            site)     [ "$verdict" = "yes" ] || [ "$verdict" = "no" ] && site=$((site + 1)) ;;
        esac
    done
    printf 'OWNER_ROWS=%d\n' "$owner_rows"
    printf 'ADMIN_COMPLIANT=%d\n' "$compliant"
    printf 'ADMIN_NON_COMPLIANT=%d\n' "$non_compliant"
    printf 'PLATFORM_OWNER_ROWS=%d\n' "$platform"
    printf 'SITE_OWNER_ROWS=%d\n' "$site"
    printf 'NON_COMPLIANT_LISTED=%d\n' "$listed"
    printf 'READONLY=1\n'
    printf 'DB_WRITES=0\n'
}

# 读 TSV → 逐行 classify_row；坏行立即 exit 2（不默认归类）。
read_fixture() {
    local file="$1" line_no=0 header_seen=0
    local org_name level user_id role fn extra
    [ -r "$file" ] || { echo "owner-compliance-report: fixture not readable: $file" >&2; exit 2; }
    local -a classified=()
    while IFS= read -r line || [ -n "$line" ]; do
        line_no=$((line_no + 1))
        case "$line" in ''|'#'*) continue ;; esac
        IFS=$'\t' read -r org_name level user_id role fn extra <<< "$line"
        if [ -n "${extra:-}" ]; then
            echo "owner-compliance-report: $file:$line_no: expected 5 columns ($EXPECTED_COLUMNS), got more" >&2
            exit 2
        fi
        # 表头：第一行且第二列形如 org_level / level。
        if [ "$header_seen" = "0" ] && printf '%s' "$level" | grep -qiE '^(org_)?level$'; then
            header_seen=1
            continue
        fi
        header_seen=1
        # functional_roles 允许为空（空 = 缺 admin 能力 = 不合格，必须列出，不得当作缺列）。
        for field in org_name level user_id role; do
            if [ -z "${!field:-}" ]; then
                echo "owner-compliance-report: $file:$line_no: missing column '$field' (expected $EXPECTED_COLUMNS)" >&2
                exit 2
            fi
        done
        local out
        if ! out="$(classify_row "$level" "$role" "$fn")"; then
            echo "owner-compliance-report: $file:$line_no: invalid org_level='$level' or relation_role='$role' (expected $EXPECTED_COLUMNS)" >&2
            exit 2
        fi
        case "$out" in
            *'|skip') continue ;;
            *) classified+=("${out}|${org_name}/${user_id}") ;;
        esac
    done < "$file"
    if [ "${#classified[@]}" -gt 0 ]; then
        printf '%s\n' "${classified[@]}" | emit_tokens
    else
        printf 'OWNER_ROWS=0\nADMIN_COMPLIANT=0\nADMIN_NON_COMPLIANT=0\nPLATFORM_OWNER_ROWS=0\nSITE_OWNER_ROWS=0\nNON_COMPLIANT_LISTED=1\nREADONLY=1\nDB_WRITES=0\n'
    fi
}

read_dsn() {
    local psql_bin
    psql_bin="${PSQL_BIN:-$(command -v psql || echo /home/coder/opt/pg/bin/psql)}"
    [ -x "$psql_bin" ] || { echo "owner-compliance-report: psql not available for --dsn" >&2; exit 2; }

    # 只读事务 + 只读 SQL：本脚本没有写路径，READONLY=1 / DB_WRITES=0 由构造保证。
    local sql
    sql="$(cat <<'SQL'
BEGIN TRANSACTION READ ONLY;
SELECT o.name, o.type, u.id, r.role, COALESCE(r.functional_roles::text, '')
FROM user_org_relations r
JOIN organizations o ON o.id = r.org_id
JOIN users u ON u.id = r.user_id
WHERE r.is_active = true AND r.role = 'OWNER'
ORDER BY o.name;
COMMIT;
SQL
)"
    local raw
    if ! raw="$(printf '%s\n' "$sql" | "$psql_bin" "$DSN" -X -q -A -F $'\t' -t 2>&1)"; then
        echo "owner-compliance-report: read-only query failed" >&2
        printf '%s\n' "$raw" >&2
        exit 2
    fi
    local tmp
    tmp="$(mktemp "${TMPDIR:-/tmp}/owner-compliance.XXXXXX")" || exit 2
    trap 'rm -f "$tmp"' RETURN
    printf '%s\n' "$raw" | sed '/^$/d' > "$tmp"
    read_fixture "$tmp"
}

case "$MODE" in
    fixture) read_fixture "$FIXTURE" ;;
    dsn) read_dsn ;;
esac
