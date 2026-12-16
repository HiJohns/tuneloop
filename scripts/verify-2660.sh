#!/usr/bin/env bash
# verify-2660.sh — Evidence Contract 执行器（#2660，只读裁定文档）。
#
# 用法：bash scripts/verify-2660.sh <r1|r2|r3|r4>
#
#   r1  docs/evidence/2660/R1-matrix-reconcile.txt  矩阵完整性（41 行、表集合与 inventory 对账）
#   r2  docs/evidence/2660/R2-decision-values.txt   裁定值域 / 空单元 / anchor 覆盖 / 语义类别
#   r3  docs/evidence/2660/R3-owner-pending.txt     Owner 待决清单与 owner-decision 行一一对应
#   r4  docs/evidence/2660/R4-readonly.txt          只读边界（零 DDL、零代码改动）
#
# 设计约束：本脚本只做静态解析与集合对账，无 DB、无网络、无写入（除 docs/evidence/2660 产物与 tmp）。
# 唯一数据源：docs/ops/tenant-id-p4-tables.txt（live 53）、docs/ops/tenant-id-p4-inventory.md
# （§2/§3 class 与 identity_refs、§4.0 批 1 已处置 12、§5 anchor 24）、
# docs/ops/tenant-id-p4-adjudication.md（本单裁定矩阵，41 行）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="07ef7c0ba8f3ac06f9982e1b92e1c3a7be030fe7"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2660
EDIR="docs/evidence/$ISSUE"
WORK="$ROOT/tmp/evidence-$ISSUE"
UNIVERSE="docs/ops/tenant-id-p4-tables.txt"
INVENTORY="docs/ops/tenant-id-p4-inventory.md"
DOC="docs/ops/tenant-id-p4-adjudication.md"
mkdir -p "$EDIR" "$WORK"

COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
HEAD_SHA="$(git rev-parse HEAD)"

dirty_flag() {
  local d
  d="$(git status --porcelain -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  printf '# build=%s # commit=%s # dirty=%s\n# tree=%s\n' \
    "$BUILD" "$COMMIT" "$(dirty_flag)" "$HEAD_SHA" > "$artifact"
}

ROW="${1:-}"
case "$ROW" in
  r1|r2|r3|r4) ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4>" >&2
    exit 2
    ;;
esac

case "$ROW" in
  r1) ARTIFACT="$EDIR/R1-matrix-reconcile.txt" ;;
  r2) ARTIFACT="$EDIR/R2-decision-values.txt" ;;
  r3) ARTIFACT="$EDIR/R3-owner-pending.txt" ;;
  r4) ARTIFACT="$EDIR/R4-readonly.txt" ;;
esac

# 公共解析：live universe / 批 1 已处置 / inventory class / 文档矩阵。
# 输出 TSV 到 $WORK，供各模式复用（同一实现，避免各模式口径分叉）。
parse_inputs() {
  python3 - "$UNIVERSE" "$INVENTORY" "$DOC" "$WORK" <<'PY'
import json
import os
import re
import sys

universe_path, inventory_path, doc_path, work = sys.argv[1:5]

# ---- live universe：<table>|<source>|<env>（跳过注释/空行）----------------
universe = []
for line in open(universe_path, encoding='utf-8'):
    line = line.strip()
    if not line or line.startswith('#'):
        continue
    universe.append(line.split('|')[0].strip())

# ---- inventory：§2/§3 class、§4.0 批 1 已处置、§5 anchor ----------------
inv_class, batch1, anchor = {}, [], []
section = ''
for line in open(inventory_path, encoding='utf-8'):
    stripped = line.strip()
    if stripped.startswith('## '):
        section = stripped
        continue
    m = re.match(r'^\| `([a-z0-9_]+)` \| (model|backup-only|-)\s*\|', line)
    if m and section.startswith('## 2'):
        cells = [c.strip() for c in stripped.strip('|').split('|')]
        if len(cells) >= 15:
            inv_class[m.group(1)] = cells[14]
        continue
    if m and section.startswith('## 3'):
        cells = [c.strip() for c in stripped.strip('|').split('|')]
        if len(cells) >= 15:
            inv_class[m.group(1)] = cells[14]
        continue
    if section.startswith('## 4'):
        # 4.0 批 1 处置进度表：| table | 实际处置 | 迁移 | 证据 |
        cells = [c.strip() for c in stripped.strip('|').split('|')]
        if len(cells) == 4 and cells[0].startswith('`') and cells[2] == '20261128002':
            batch1.append(cells[0].strip('`'))
        continue
    if section.startswith('## 5'):
        cells = [c.strip() for c in stripped.strip('|').split('|')]
        if len(cells) >= 7 and cells[0].startswith('`'):
            anchor.append(cells[0].strip('`'))

expected = [t for t in universe if t not in set(batch1)]

# ---- 文档 §2 矩阵 ---------------------------------------------------------
rows, owner_rows = [], []
in_matrix = in_owner = False
for line in open(doc_path, encoding='utf-8'):
    stripped = line.strip()
    if stripped.startswith('## '):
        in_matrix = stripped.startswith('## 2')
        in_owner = stripped.startswith('## 4')
        continue
    if not stripped.startswith('|'):
        continue
    cells = [c.strip().strip('`') for c in stripped.strip('|').split('|')]
    if in_matrix:
        if len(cells) != 8 or cells[0] == 'table' or set(cells[0]) <= set('-: '):
            continue
        rows.append(cells)
    elif in_owner:
        if len(cells) != 5 or cells[0] == 'table' or set(cells[0]) <= set('-: '):
            continue
        owner_rows.append(cells)

out = {
    'universe': universe,
    'batch1': batch1,
    'expected': expected,
    'anchor_inventory': anchor,
    'inv_class': inv_class,
    'rows': rows,
    'owner_rows': owner_rows,
}
with open(os.path.join(work, 'parsed.json'), 'w', encoding='utf-8') as f:
    json.dump(out, f)
print('UNIVERSE=%d BATCH1=%d EXPECTED=%d ANCHOR_INV=%d DOC_ROWS=%d OWNER_ROWS_DOC=%d'
      % (len(universe), len(batch1), len(expected), len(anchor), len(rows), len(owner_rows)))
PY
}

PARSE_OUT="$(parse_inputs 2>&1)"
PARSE_RC=$?
echo "$PARSE_OUT"
if [ "$PARSE_RC" != "0" ]; then
  echo "ASSERT_FAIL: PARSE_FAILED" | tee -a "$WORK/parse-fail.txt"
fi

# ---------------------------------------------------------------------- R1
row_r1() {
  local local_rc=0
  python3 - "$WORK/parsed.json" <<'PY' > "$WORK/r1.txt"
import json
import sys

data = json.load(open(sys.argv[1], encoding='utf-8'))
rows = data['rows']
tables = [r[0] for r in rows]
expected = data['expected']
batch1 = set(data['batch1'])
universe = set(data['universe'])
inv = data['inv_class']

print('MATRIX_ROWS=%d' % len(rows))
print('EXPECTED_ROWS=%d' % len(expected))
print('DUPLICATE_TABLES=%d' % (len(tables) - len(set(tables))))
print('TABLE_SET_MATCH=%d' % (1 if sorted(tables) == sorted(expected) else 0))
missing = sorted(set(expected) - set(tables))
extra = sorted(set(tables) - set(expected))
for t in missing:
    print('MISSING %s' % t)
for t in extra:
    print('EXTRA %s' % t)

by_class = {}
for r in rows:
    by_class[r[1]] = by_class.get(r[1], 0) + 1
print('GROUP_ANCHOR=%d' % by_class.get('anchor-candidate', 0))
print('GROUP_REDUNDANT=%d' % by_class.get('redundant', 0))
print('GROUP_METADATA=%d' % by_class.get('metadata', 0))
print('GROUP_OTHER=%d' % (len(rows) - sum(by_class.values())))

# class 与 inventory 逐行一致（class 列不是手写的）
class_mismatch = [r[0] for r in rows if inv.get(r[0]) != r[1]]
print('CLASS_MISMATCH=%d' % len(class_mismatch))
for t in class_mismatch:
    print('CLASS_MISMATCH_TABLE %s doc=%s inventory=%s'
          % (t, next(r[1] for r in rows if r[0] == t), inv.get(t)))

batch1_present = sorted(batch1 & set(tables))
print('BATCH1_REINTRODUCED=%d' % len(batch1_present))
for t in batch1_present:
    print('BATCH1_TABLE %s' % t)

anchor_n = by_class.get('anchor-candidate', 0)
redundant_n = by_class.get('redundant', 0)
metadata_n = by_class.get('metadata', 0)
print('CLASS_SUM_OK=%d' % (1 if (anchor_n + redundant_n + metadata_n == len(rows) == 41
                                 and 41 + len(batch1) == len(universe)) else 0))
print('INV_LIVE=%d' % len(universe))
print('BATCH1_COUNT=%d' % len(batch1))
PY
  cat "$WORK/r1.txt"
  grep -q '^TABLE_SET_MATCH=1$' "$WORK/r1.txt" || local_rc=1
  grep -q '^MATRIX_ROWS=41$' "$WORK/r1.txt" || local_rc=1
  grep -q '^GROUP_ANCHOR=24$' "$WORK/r1.txt" || local_rc=1
  grep -q '^GROUP_REDUNDANT=16$' "$WORK/r1.txt" || local_rc=1
  grep -q '^GROUP_METADATA=1$' "$WORK/r1.txt" || local_rc=1
  grep -q '^CLASS_SUM_OK=1$' "$WORK/r1.txt" || local_rc=1
  grep -q '^CLASS_MISMATCH=0$' "$WORK/r1.txt" || local_rc=1
  grep -q '^BATCH1_REINTRODUCED=0$' "$WORK/r1.txt" || local_rc=1
  grep -q '^DUPLICATE_TABLES=0$' "$WORK/r1.txt" || local_rc=1
  return "$local_rc"
}

# ---------------------------------------------------------------------- R2
row_r2() {
  local local_rc=0
  python3 - "$WORK/parsed.json" <<'PY' > "$WORK/r2.txt"
import json
import sys

data = json.load(open(sys.argv[1], encoding='utf-8'))
rows = data['rows']
ALLOWED = ['rename-org-anchor', 'keep-with-reason', 'drop-candidate', 'owner-decision']
KINDS = ['平台租户', '商户 org 锚', '本地租户作用域', '创建者元数据']

bad = [r[0] for r in rows if r[4] not in ALLOWED]
print('DECISION_VALUES_OK=%d' % (1 if not bad else 0))
for t in bad:
    print('BAD_DECISION %s=%s' % (t, next(r[4] for r in rows if r[0] == t)))

empty = [r[0] for r in rows if any(not c for c in r)]
print('EMPTY_CELLS=%d' % len(empty))
for t in empty:
    print('EMPTY_ROW %s' % t)

bad_kind = [r[0] for r in rows if r[7] not in KINDS]
print('BAD_SEMANTIC=%d' % len(bad_kind))
for t in bad_kind:
    print('BAD_SEMANTIC_ROW %s=%s' % (t, next(r[7] for r in rows if r[0] == t)))

kinds = sorted(set(r[7] for r in rows))
print('SEMANTIC_KINDS=%d' % len(kinds))
for k in kinds:
    print('SEMANTIC_KIND %s' % k)

anchor_tables = set(t for t in data['anchor_inventory'])
doc_anchor = set(r[0] for r in rows if r[1] == 'anchor-candidate')
covered = anchor_tables & doc_anchor
print('ANCHOR_INVENTORY=%d' % len(anchor_tables))
print('ANCHOR_COVERED=%d' % len(covered))
for t in sorted(anchor_tables - doc_anchor):
    print('ANCHOR_MISSING %s' % t)

bad_base = [r[0] for r in rows if len(r[5].strip()) < 10]
print('BASIS_TOO_SHORT=%d' % len(bad_base))
for t in bad_base:
    print('BASIS_SHORT %s' % t)

counts = {}
for r in rows:
    counts[r[4]] = counts.get(r[4], 0) + 1
print('DECISION_ANCHOR=%d' % counts.get('rename-org-anchor', 0))
print('DECISION_KEEP=%d' % counts.get('keep-with-reason', 0))
print('DECISION_DROP=%d' % counts.get('drop-candidate', 0))
print('DECISION_OWNER=%d' % counts.get('owner-decision', 0))
PY
  cat "$WORK/r2.txt"
  grep -q '^DECISION_VALUES_OK=1$' "$WORK/r2.txt" || local_rc=1
  grep -q '^EMPTY_CELLS=0$' "$WORK/r2.txt" || local_rc=1
  grep -q '^ANCHOR_COVERED=24$' "$WORK/r2.txt" || local_rc=1
  grep -q '^SEMANTIC_KINDS=4$' "$WORK/r2.txt" || local_rc=1
  grep -q '^BAD_SEMANTIC=0$' "$WORK/r2.txt" || local_rc=1
  grep -q '^BASIS_TOO_SHORT=0$' "$WORK/r2.txt" || local_rc=1
  return "$local_rc"
}

# ---------------------------------------------------------------------- R3
row_r3() {
  local local_rc=0
  python3 - "$WORK/parsed.json" <<'PY' > "$WORK/r3.txt"
import json
import sys

data = json.load(open(sys.argv[1], encoding='utf-8'))
rows = data['rows']
owner_rows = data['owner_rows']

owner_tables = [r[0] for r in rows if r[4] == 'owner-decision']
listed = [r[0] for r in owner_rows]
print('OWNER_ROWS=%d' % len(owner_tables))
print('OWNER_PENDING_ENTRIES=%d' % len(listed))
print('OWNER_SET_MATCH=%d' % (1 if sorted(owner_tables) == sorted(listed) else 0))
for t in sorted(set(owner_tables) - set(listed)):
    print('OWNER_NOT_LISTED %s' % t)
for t in sorted(set(listed) - set(owner_tables)):
    print('OWNER_LISTED_WITHOUT_ROW %s' % t)

fields_ok = 1
for r in owner_rows:
    table, owner, cond, batch, conflict = r[0], r[1], r[2], r[3], r[4]
    if not owner.strip() or not cond.strip() or not batch.strip() or not conflict.strip():
        fields_ok = 0
        print('OWNER_FIELD_EMPTY %s' % table)
    if not batch.startswith('B5'):
        fields_ok = 0
        print('OWNER_BATCH_NOT_B5 %s=%s' % (table, batch))
print('OWNER_FIELDS_OK=%d' % fields_ok)
print('OWNER_TABLES=%s' % ','.join(owner_tables))
PY
  cat "$WORK/r3.txt"
  grep -q '^OWNER_SET_MATCH=1$' "$WORK/r3.txt" || local_rc=1
  grep -q '^OWNER_FIELDS_OK=1$' "$WORK/r3.txt" || local_rc=1
  local a b
  a="$(sed -n 's/^OWNER_ROWS=//p' "$WORK/r3.txt")"
  b="$(sed -n 's/^OWNER_PENDING_ENTRIES=//p' "$WORK/r3.txt")"
  [ "$a" = "$b" ] || local_rc=1
  [ "$a" = "4" ] || local_rc=1
  return "$local_rc"
}

# ---------------------------------------------------------------------- R4
# 只读边界：相对集成分支的全部改动必须落在允许清单内，且 backend/** 与迁移目录零改动。
row_r4() {
  local local_rc=0 base changed
  base="origin/develop"
  if ! git rev-parse --verify "$base" >/dev/null 2>&1; then
    base="develop"
  fi
  changed="$WORK/r4-changed.txt"
  git diff --name-only "$base...HEAD" > "$changed" 2>/dev/null
  local total allowed code_lines ddl_hits migration_files
  total="$(grep -c . "$changed" || true)"
  allowed=1
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
      docs/ops/tenant-id-p4-adjudication.md) ;;
      scripts/verify-2660.sh) ;;
      docs/evidence/2660/*) ;;
      *) allowed=0; echo "OUT_OF_ALLOWED $f" ;;
    esac
  done < "$changed"

  code_lines="$(git diff --numstat "$base...HEAD" -- backend database 2>/dev/null | awk '{a+=$1+$2} END {print a+0}')"
  migration_files="$(grep -cE '^(database/migrations|backend/database/migrations)/' "$changed" || true)"
  ddl_hits="$(git diff "$base...HEAD" -- database backend/database 2>/dev/null \
      | grep -cE '^\+[^+].*(ALTER TABLE|DROP COLUMN|CREATE INDEX|CREATE TABLE)' || true)"
  ddl_hits=$(( ddl_hits + migration_files ))

  {
    echo "BASE_REF=$base"
    echo "CHANGED_FILES=$total"
    echo "CHANGED_FILES_ALLOWED=$allowed"
    echo "CODE_DIFF_LINES=$code_lines"
    echo "DDL_HITS=$ddl_hits"
    echo "MIGRATION_FILES=$migration_files"
    echo "DDL_SCAN_UNIVERSE=$total"
    echo "## CHANGED"
    sed 's/^/CHANGED /' "$changed"
  } > "$WORK/r4.txt"
  cat "$WORK/r4.txt"
  grep -q '^CHANGED_FILES_ALLOWED=1$' "$WORK/r4.txt" || local_rc=1
  grep -q '^CODE_DIFF_LINES=0$' "$WORK/r4.txt" || local_rc=1
  grep -q '^DDL_HITS=0$' "$WORK/r4.txt" || local_rc=1
  [ "$total" -ge 2 ] || local_rc=1   # 扫描面非空（文档 + 脚本）
  return "$local_rc"
}

header "$ARTIFACT"
echo "## $ROW detail" >> "$ARTIFACT"
rc=0
"row_$ROW" >> "$ARTIFACT" 2>&1 || rc=$?
echo "EXIT=$rc" >> "$ARTIFACT"

if [ "$rc" = "0" ]; then echo "$ROW: PASS"; else echo "$ROW: FAIL"; fi
exit "$rc"
