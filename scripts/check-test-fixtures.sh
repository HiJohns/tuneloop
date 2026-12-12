#!/usr/bin/env bash
# check-test-fixtures.sh — 测试夹具契约守卫（#2271 局部 DDL / #3316 统一句柄与清表）
#
# 判据（默认扫描 <root>/handlers/*_test.go）：
#   ddl        Migrator().DropTable / CreateTable            （#2271 起）
#   conn       gorm.Open( / sql.Open(                        （#3316）
#   truncate   TRUNCATE [TABLE] <identifier>                 （#3316）
#
# 豁免：
#   * 文件内含 `fixture-guard:allow`（建议写成 allow-conn / allow-ddl / allow-truncate）
#   * 命中下方 grandfather 清单（契约生效前存量，禁止新增条目）
#
# Usage:
#   bash scripts/check-test-fixtures.sh [--root <dir>] [--list]
#     --root <dir>  扫描 <dir>/handlers/*_test.go（默认 <repo>/backend）
#     --list        打印扫描根与 grandfather 清单后退出
#
# Output（机器可判定）：
#   SCANNED=<n>  GRANDFATHER=<n>  CONN=<n>  DDL=<n>  TRUNCATE=<n>  VIOLATIONS=<n>
#   VIOLATION:<rule>:<file>（每个违规一行）
#   RESULT: PASS|FAIL
# Exit: 0 无违规 / 1 有违规 / 2 参数或环境错误（根不存在、无 handlers/、扫不到测试文件）
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

ROOT_DIR=""
LIST_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "ERROR:--root requires a value" >&2; exit 2; }; ROOT_DIR="$2"; shift 2 ;;
    --list) LIST_ONLY=1; shift ;;
    -h|--help) sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "ERROR:unknown argument: $1" >&2; exit 2 ;;
  esac
done

[ -n "$ROOT_DIR" ] || ROOT_DIR="$REPO_ROOT/backend"

# grandfather: 契约生效前存量（#3316）。禁止新增条目；新增会让 GRANDFATHER 偏离 7。
GRANDFATHER=(
  handlers/error_copy_2771_test.go          # conn
  handlers/instrument_import_test.go        # conn
  handlers/instrument_update_test.go        # conn
  handlers/user_staff_direct_2904_test.go   # conn
  handlers/iam_orphan_ledger_2773_test.go   # truncate
  handlers/promo_override_1863_test.go      # truncate
  handlers/pc_idle_2456_test.go             # ddl（#2271 判据在本单实现前即命中）
)

if [ "$LIST_ONLY" = "1" ]; then
  echo "ROOT=$ROOT_DIR"
  echo "GRANDFATHER=${#GRANDFATHER[@]}"
  printf 'GRANDFATHER_FILE:%s\n' "${GRANDFATHER[@]}"
  exit 0
fi

[ -d "$ROOT_DIR" ] || { echo "ERROR:root not found: $ROOT_DIR" >&2; exit 2; }
[ -d "$ROOT_DIR/handlers" ] || { echo "ERROR:no handlers/ directory under: $ROOT_DIR" >&2; exit 2; }
cd "$ROOT_DIR" || { echo "ERROR:cannot cd to: $ROOT_DIR" >&2; exit 2; }

mapfile -t FILES < <(find handlers -maxdepth 1 -type f -name '*_test.go' | LC_ALL=C sort)
if [ "${#FILES[@]}" -eq 0 ]; then
  echo "ERROR:no *_test.go found under $(pwd)/handlers (wrong --root?)" >&2
  exit 2
fi

is_grandfather() {
  local f="$1" g
  for g in "${GRANDFATHER[@]}"; do
    [ "$f" = "$g" ] && return 0
  done
  return 1
}

conn=0
ddl=0
trunc=0
viol=0

for f in "${FILES[@]}"; do
  is_grandfather "$f" && continue
  grep -q 'fixture-guard:allow' "$f" && continue

  if grep -qE '(gorm|sql)\.Open\(' "$f"; then
    echo "VIOLATION:conn:$f"
    conn=$((conn + 1))
    viol=$((viol + 1))
  fi
  if grep -qE 'Migrator\(\)\.(DropTable|CreateTable)' "$f"; then
    echo "VIOLATION:ddl:$f"
    ddl=$((ddl + 1))
    viol=$((viol + 1))
  fi
  if grep -qiE 'TRUNCATE[[:space:]]+(TABLE[[:space:]]+)?["`a-zA-Z_]' "$f"; then
    echo "VIOLATION:truncate:$f"
    trunc=$((trunc + 1))
    viol=$((viol + 1))
  fi
done

echo "SCANNED=${#FILES[@]}"
echo "GRANDFATHER=${#GRANDFATHER[@]}"
echo "CONN=$conn"
echo "DDL=$ddl"
echo "TRUNCATE=$trunc"
echo "VIOLATIONS=$viol"

if [ "$viol" -gt 0 ]; then
  echo "RESULT: FAIL"
  echo "ERROR: 发现测试夹具契约违规（改用 testfixtures.GetTestDB/SetupTestDB/ResetTestDB、testutil.SetDB；确实需要直连/局部 DDL 时加 fixture-guard:allow-<rule> 注释）：" >&2
  exit 1
fi
echo "RESULT: PASS"
exit 0
