#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2363-settlement.sh — R2 12-scenario receipt verifier (#2363/#2458)
#
# The 12-scenario receipt is filled by Owner/ops on preprod
# (`docs/evidence/2363/R2-owner-receipt.md`). This script does NOT touch a
# database and does NOT create data: it validates the receipt structure and
# emits the contract tokens consumed by #2363/#2458.
#
# Usage:
#   bash scripts/verify-2363-settlement.sh scenarios [--receipt FILE]
#   bash scripts/verify-2363-settlement.sh template  [--out FILE]
#
# Receipt contract (markdown):
#   * a table with exactly the 12 scenario rows:
#       足额 / 历史少收 / 零押金 / 差额 / 续费 / 逾期 / 定损 /
#       券 / 乐币少用 / 乐币超用 / 争议 / 部分失败
#   * columns: 场景 | 订单号 | net_cash | 毛额 | 押金 | 券 | 赠点 | 实际退款 | 结论
#     (numeric columns in 元; 订单号 must look like YL########-### unless 结论=FAIL)
#   * 结论 ∈ {PASS, FAIL}
#   * a summary line `12/12 PASS` or `PASS=12 FAIL=0`
#   * signature: `执行人:` + `日期:` + `版本:` (preprod `/api/config` version)
#
# Output tokens (scenarios mode):
#   R2_ROWS=<n> R2_PASS=<n> R2_FAIL=<n> R2_MISSING=<n>
#   R2_RECEIPT_OK=0|1 R2_SCENARIOS_OK=0|1 R2_STATUS=PASS|FAIL
#
# Exit codes: 0 = receipt PASS, 1 = receipt FAIL, 2 = usage/IO error.
# =============================================================================
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
DEFAULT_RECEIPT="$REPO/docs/evidence/2363/R2-owner-receipt.md"

usage() {
  sed -n '2,34p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

MODE="${1:-}"
[ -n "$MODE" ] || usage
shift || true
RECEIPT="$DEFAULT_RECEIPT"
OUT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --receipt) RECEIPT="${2:-}"; shift 2 ;;
    --out) OUT="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage ;;
  esac
done

case "$MODE" in
  scenarios)
    if [ ! -r "$RECEIPT" ]; then
      echo "R2_RECEIPT_OK=0"
      echo "R2_SCENARIOS_OK=0"
      echo "R2_STATUS=FAIL"
      echo "ERROR: receipt not readable: $RECEIPT" >&2
      exit 1
    fi
    python3 - "$RECEIPT" <<'PY'
import re
import sys

path = sys.argv[1]
text = open(path, encoding='utf-8').read()

SCENARIOS = ["足额", "历史少收", "零押金", "差额", "续费", "逾期",
             "定损", "券", "乐币少用", "乐币超用", "争议", "部分失败"]
COLS = ["net_cash", "毛额", "押金", "券", "赠点", "实际退款"]


def norm(cell: str) -> str:
    cell = cell.strip()
    cell = re.sub(r'^[*`\s]+|[*`\s]+$', '', cell)
    return cell


def is_number(cell: str) -> bool:
    s = cell.replace(',', '').replace('¥', '').strip()
    if s in ('-', '—', ''):
        return False
    return re.fullmatch(r'-?\d+(?:\.\d+)?', s) is not None


rows = []
for line in text.splitlines():
    if not line.lstrip().startswith('|'):
        continue
    cells = [norm(c) for c in line.strip().strip('|').split('|')]
    if len(cells) < 9:
        continue
    if cells[0] in ('场景', '') or set(cells[0]) <= set('-: '):
        continue
    rows.append(cells)

by_scenario = {}
duplicates = []
for cells in rows:
    name = cells[0]
    if name in by_scenario:
        duplicates.append(name)
    else:
        by_scenario[name] = cells

missing = [s for s in SCENARIOS if s not in by_scenario]
extra = [s for s in by_scenario if s not in SCENARIOS]

errors = []
if missing:
    errors.append('missing scenario(s): ' + ', '.join(missing))
if extra:
    errors.append('unknown scenario(s): ' + ', '.join(extra))
if duplicates:
    errors.append('duplicate scenario(s): ' + ', '.join(sorted(set(duplicates))))

passed = failed = 0
for s in SCENARIOS:
    cells = by_scenario.get(s)
    if not cells:
        continue
    order, verdict = cells[1], cells[-1].upper()
    numbers = cells[2:8]
    if verdict == 'PASS':
        passed += 1
        if not re.fullmatch(r'YL\d{8}-\d{3,}', order):
            errors.append(f'{s}: PASS requires a YL########-### order number, got {order!r}')
    elif verdict == 'FAIL':
        failed += 1
    else:
        errors.append(f'{s}: verdict must be PASS/FAIL, got {verdict!r}')
    bad = [f'{COLS[i]}={v!r}' for i, v in enumerate(numbers) if not is_number(v)]
    if bad:
        errors.append(f'{s}: non-numeric column(s): ' + ', '.join(bad))

summary_ok = bool(re.search(r'12\s*/\s*12\s*PASS', text, re.I) or
                  re.search(r'PASS\s*=\s*12\s+FAIL\s*=\s*0', text, re.I) or
                  (passed == 12 and failed == 0))
signed_ok = bool(re.search(r'执行人\s*[:：]\s*\S+', text))
dated_ok = bool(re.search(r'日期\s*[:：]\s*\S+', text))
version_ok = bool(re.search(r'版本\s*[:：]\s*\S+', text))

if not signed_ok:
    errors.append('missing signature (执行人:)')
if not dated_ok:
    errors.append('missing date (日期:)')
if not version_ok:
    errors.append('missing preprod version (版本:)')
if not summary_ok:
    errors.append('missing summary `12/12 PASS` (or PASS=12 FAIL=0)')

ok = not errors and passed == 12 and failed == 0 and not missing

print(f'R2_ROWS={passed + failed}')
print(f'R2_PASS={passed}')
print(f'R2_FAIL={failed}')
print(f'R2_MISSING={len(missing)}')
print(f'R2_RECEIPT_VERSION={"1" if version_ok else "0"}')
print(f'R2_SIGNED={"1" if signed_ok and dated_ok else "0"}')
print(f'R2_RECEIPT_OK={1 if ok else 0}')
print(f'R2_SCENARIOS_OK={1 if ok else 0}')
print(f'R2_STATUS={"PASS" if ok else "FAIL"}')
if errors:
    print('R2_ERRORS=' + '; '.join(errors))
sys.exit(0 if ok else 1)
PY
    ;;

  template)
    OUT="${OUT:-$REPO/docs/evidence/2363/R2-receipt-template.md}"
    mkdir -p "$(dirname "$OUT")" || { echo "ERROR: cannot create $OUT" >&2; exit 2; }
    cat > "$OUT" <<'EOF'
# R2 预生产 12 场景结算回执（模板）

- 执行人：
- 日期：
- 版本：            <!-- 预生产 GET /api/config 的 version -->
- 环境：cadenza / tuneloop-pre（tuneloop_pre_snapshot）

| 场景 | 订单号 | net_cash | 毛额 | 押金 | 券 | 赠点 | 实际退款 | 结论 |
|---|---|---|---|---|---|---|---|---|
| 足额 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |
| 历史少收 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |
| 零押金 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |
| 差额 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |
| 续费 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |
| 逾期 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |
| 定损 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |
| 券 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |
| 乐币少用 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |
| 乐币超用 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |
| 争议 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |
| 部分失败 | YL________-___ |  |  |  |  |  |  | PASS/FAIL |

12/12 PASS（或列出 FAIL 明细）
EOF
    echo "TEMPLATE=$OUT"
    ;;

  *) usage ;;
esac
