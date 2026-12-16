#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2257.sh — Evidence Contract 执行器（#2257 / P5 收尾）。
#
# 用法：bash scripts/verify-2257.sh <r1|r2|r3|r4|r5|r6|r7>
#
#   r1 → docs/evidence/2257/R1-report-closure.txt     （53 表矩阵闭合 / universe / 批 1）
#   r2 → docs/evidence/2257/R2-residual-registry.txt  （残留分桶现场重算 + 反掩盖）
#   r3 → docs/evidence/2257/R3-batch-consistency.txt  （41 行批次/裁定与 #2660 §2 一致）
#   r4 → docs/evidence/2257/R4-iso-coverage.txt       （A5 18 条 / 38 测试可解析）
#   r5 → docs/evidence/2257/R5-iso-tests.txt          （38 个具名测试本次实跑）
#   r6 → docs/evidence/2257/R6-migration-replay.txt   （一次性 PG scratch schema：up/down/up）
#   r7 → docs/evidence/2257/R7-readonly-boundary.txt  （零 DDL / 零 backend 改动 / Files 边界）
#
# 每份产物首两行：
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
#   # tree=<HEAD>
# 其余行为可 grep 的 TOKEN=VALUE 断言行。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2257
EDIR="docs/evidence/$ISSUE"
REPORT="docs/ops/tenant-id-migration-report.md"
UNIVERSE="docs/ops/tenant-id-p4-tables.txt"
ADJ="docs/ops/tenant-id-p4-adjudication.md"
AUDIT="docs/ops/tenant-id-audit.md"
MIGRATION="backend/database/migrations/20261128002_tenant_id_p4_batch1.up.sql"
BASE_REF="${BASE_REF:-origin/develop}"

# #3436 B01: fix commit is an immutable pin（#3434 同口径）；禁止由历史反推。
FIX_COMMIT_PIN="76c7d1a81acaf535130f27c02b71dee49caeee96"
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
git rev-parse --verify "${COMMIT}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: COMMIT not resolvable: $COMMIT" >&2; exit 2; }
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
HEAD_SHA="$(git rev-parse HEAD)"

export PATH="/usr/local/go/bin:$HOME/.local/bin:$HOME/opt/pg/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_local}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TMPDIR="${TMPDIR:-$HOME/.cache/ocbuild-$ISSUE/tmp}"
export GOCACHE="${GOCACHE:-$HOME/.cache/ocbuild-$ISSUE/gocache}"
mkdir -p "$EDIR" "$TMPDIR" "$GOCACHE" "$ROOT/tmp/evidence-$ISSUE"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)" > "$artifact"
  printf '# tree=%s\n' "$HEAD_SHA" >> "$artifact"
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Eq "^$2=$3\$" "$1"
}

# ------------------------------------------------------------------ r1
row_r1() {
  local artifact="$EDIR/R1-report-closure.txt"
  header "$artifact"
  python3 - "$REPORT" "$UNIVERSE" "$MIGRATION" >> "$artifact" 2>&1 <<'PY'
import re
import sys

report, universe_file, migration_file = sys.argv[1], sys.argv[2], sys.argv[3]

universe = [l.split("|")[0].strip() for l in open(universe_file, encoding="utf-8")
            if l.strip() and not l.startswith("#")]
sql = open(migration_file, encoding="utf-8").read()
batch1 = re.findall(r"'([^']+)'", re.search(r"batch1 text\[\] := ARRAY\[(.*?)\];", sql, re.S).group(1))

rows = []
in_section = False
for line in open(report, encoding="utf-8"):
    if line.startswith("## 1. "):
        in_section = True
        continue
    if in_section and line.startswith("## "):
        break
    if not in_section or not line.startswith("| `"):
        continue
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) != 8:
        continue
    rows.append({
        "table": cells[0].strip("`"),
        "class": cells[1].strip("`"),
        "decision": cells[2].strip("`"),
        "batch": cells[3].strip("`"),
        "owner": cells[4],
        "state": cells[5].strip("`"),
    })

tables = [r["table"] for r in rows]
done = [r for r in rows if r["batch"] == "done"]
pending = [r for r in rows if r["batch"] != "done"]
retired = [r for r in rows if r["state"] == "tenant_id_deprecated"]
ownerless = [r for r in rows if not r["owner"].strip()]

report_rows = len(rows)
universe_match = 1 if set(tables) == set(universe) and len(tables) == len(set(tables)) == 53 else 0
done_batch1 = len(done)
pending_count = len(pending)
sum_ok = 1 if done_batch1 == 12 and pending_count == 41 and done_batch1 + pending_count == 53 and \
    {r["table"] for r in done} == set(batch1) else 0
retired_match = len(retired) if len(retired) == 12 and {r["table"] for r in retired} == set(batch1) else 0

print(f"REPORT_ROWS={report_rows}")
print(f"UNIVERSE_MATCH={universe_match}")
print(f"DONE_BATCH1={done_batch1}")
print(f"PENDING_B2_B5={pending_count}")
print(f"SUM_OK={sum_ok}")
print(f"RETIRED_STATE_MATCH={retired_match}")
print(f"OWNERLESS={len(ownerless)}")
print(f"UNIVERSE_ROWS={len(universe)}")
print(f"BATCH1_ROWS={len(batch1)}")
fail = not (report_rows == 53 and universe_match == 1 and done_batch1 == 12 and pending_count == 41
            and sum_ok == 1 and retired_match == 12 and not ownerless)
if fail:
    print("R1_FAIL=1")
    sys.exit(1)
print("R1_OK=1")
PY
  local rc=$?
  [ "$rc" = "0" ] || return 1
  token_is "$artifact" REPORT_ROWS 53 || return 1
  token_is "$artifact" UNIVERSE_MATCH 1 || return 1
  token_is "$artifact" DONE_BATCH1 12 || return 1
  token_is "$artifact" PENDING_B2_B5 41 || return 1
  token_is "$artifact" SUM_OK 1 || return 1
  token_is "$artifact" RETIRED_STATE_MATCH 12 || return 1
  token_is "$artifact" OWNERLESS 0 || return 1
  token_is "$artifact" R1_OK 1 || return 1
  printf 'EXIT=0\n' >> "$artifact"
  return 0
}

# ------------------------------------------------------------------ r2
row_r2() {
  local artifact="$EDIR/R2-residual-registry.txt"
  header "$artifact"
  python3 - "$REPORT" >> "$artifact" 2>&1 <<'PY'
import re
import subprocess
import sys

report = sys.argv[1]

BUCKETS = {
    "backend-snake": 'grep -rn "tenant_id" backend --include="*.go" --exclude="*_test.go" | wc -l',
    "backend-camel": 'grep -rn "TenantID" backend --include="*.go" --exclude="*_test.go" | wc -l',
    "backend-model-tag": 'grep -rn \'json:"tenant_id"\' backend/models/*.go | wc -l',
    "docs-spec-api": 'grep -c "tenant_id" docs/spec/api/api.md',
    "docs-spec-database": 'grep -c "tenant_id" docs/spec/database/database.md',
    "docs-spec-ui": 'grep -c "tenant_id" docs/spec/ui/ui.md',
    "docs-cases": 'grep -rn "tenant_id" docs/cases | wc -l',
    "docs-topics": 'grep -rn "tenant_id" docs/topics | wc -l',
    "docs-ops-structural": "grep -rn \"tenant_id\" docs/ops/*.md | grep -vE 'tenant-id-p4-adjudication|tenant-id-p4-inventory|tenant-id-p4-tables|tenant-id-audit|tenant-id-backfill-p2|tenant-payload-audit-2262|tenant-id-migration-report' | wc -l",
    "docs-ops-authoritative": 'grep -rn "tenant_id" docs/ops/tenant-id-p4-adjudication.md docs/ops/tenant-id-p4-inventory.md docs/ops/tenant-id-p4-tables.txt docs/ops/tenant-id-audit.md docs/ops/tenant-id-backfill-p2.md docs/ops/tenant-payload-audit-2262.md | wc -l',
    "frontend-pc": 'grep -rn "tenant_id" frontend-pc/src | wc -l',
    "frontend-mobile": 'grep -rn "tenant_id" frontend-mobile/src | wc -l',
    "docs-other": 'grep -rn "tenant_id" docs/en docs/page_design docs/spec/permissions.md | wc -l',
    "docs-archive-evidence": 'grep -rn "tenant_id" docs/archive docs/evidence 2>/dev/null | grep -v "^docs/evidence/2257/" | wc -l',
}

registry = {}
in_section = False
for line in open(report, encoding="utf-8"):
    if line.startswith("## 3. "):
        in_section = True
        continue
    if in_section and line.startswith("## "):
        break
    if not in_section or not line.startswith("| `"):
        continue
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) < 5:
        continue
    registry[cells[0].strip("`")] = cells[2]

mismatch = []
for name, cmd in BUCKETS.items():
    actual = subprocess.run(["bash", "-c", cmd], capture_output=True, text=True).stdout.strip()
    expected = registry.get(name)
    print(f"BUCKET {name} report={expected} actual={actual}")
    if expected != actual:
        mismatch.append(name)

# Unmapped files: every file carrying a tenant_id reference must fall in a known bucket scope.
files = subprocess.run(
    ["bash", "-c", 'grep -rl "tenant_id" backend --include="*.go" --exclude="*_test.go"; '
     'grep -rl "tenant_id" docs 2>/dev/null; '
     'grep -rl "tenant_id" frontend-pc/src frontend-mobile/src 2>/dev/null'],
    capture_output=True, text=True).stdout.split()

def bucket_for(path):
    if path.startswith("backend/"):
        if path.startswith("backend/models/"):
            return "backend-model-tag"
        return "backend-snake"
    if path.startswith("docs/spec/api/"):
        return "docs-spec-api"
    if path.startswith("docs/spec/database/"):
        return "docs-spec-database"
    if path.startswith("docs/spec/ui/"):
        return "docs-spec-ui"
    if path.startswith("docs/cases/"):
        return "docs-cases"
    if path.startswith("docs/topics/"):
        return "docs-topics"
    if path.startswith("docs/archive/") or path.startswith("docs/evidence/"):
        return "docs-archive-evidence"
    if path.startswith("docs/ops/"):
        if any(x in path for x in ("tenant-id-p4-adjudication", "tenant-id-p4-inventory", "tenant-id-p4-tables",
                                   "tenant-id-audit", "tenant-id-backfill-p2", "tenant-payload-audit-2262")):
            return "docs-ops-authoritative"
        return "docs-ops-structural"
    if path.startswith("docs/en/") or path.startswith("docs/page_design/") or path == "docs/spec/permissions.md":
        return "docs-other"
    if path.startswith("frontend-pc/"):
        return "frontend-pc"
    if path.startswith("frontend-mobile/"):
        return "frontend-mobile"
    return None

unmapped = sorted({p for p in files if bucket_for(p) is None})

# Anti-masking: with backend residues present, the delete-column goal must not be "met".
snake = subprocess.run(["bash", "-c", BUCKETS["backend-snake"]], capture_output=True, text=True).stdout.strip()
goal_state = ""
in_epic = False
for line in open(report, encoding="utf-8"):
    if line.startswith("## 5. "):
        in_epic = True
        continue
    if in_epic and line.startswith("## "):
        break
    if in_epic and line.startswith("| G3 "):
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        goal_state = cells[2].strip("`")
false_met = 1 if int(snake or 0) > 0 and goal_state == "met" else 0

print(f"BACKEND_SNAKE_LINES={snake or 0}")
print(f"REGISTRY_BUCKETS={len(registry)}")
print(f"REGISTRY_MISMATCH={len(mismatch)}")
print(f"REGISTRY_MATCH={1 if not mismatch and len(registry) >= 12 else 0}")
print(f"UNMAPPED_FILES={len(unmapped)}")
for p in unmapped[:10]:
    print(f"UNMAPPED {p}")
print(f"FALSE_MET={false_met}")
print(f"GOAL_DELETE_STATE={goal_state}")
fail = bool(mismatch) or len(registry) < 12 or unmapped or false_met or int(snake or 0) < 1
if fail:
    print("R2_FAIL=1")
    sys.exit(1)
print("R2_OK=1")
PY
  local rc=$?
  [ "$rc" = "0" ] || return 1
  token_is "$artifact" REGISTRY_MATCH 1 || return 1
  token_is "$artifact" REGISTRY_MISMATCH 0 || return 1
  token_is "$artifact" UNMAPPED_FILES 0 || return 1
  token_is "$artifact" FALSE_MET 0 || return 1
  grep -Eq '^BACKEND_SNAKE_LINES=[1-9][0-9]*$' "$artifact" || return 1
  token_is "$artifact" R2_OK 1 || return 1
  printf 'EXIT=0\n' >> "$artifact"
  return 0
}

# ------------------------------------------------------------------ r3
row_r3() {
  local artifact="$EDIR/R3-batch-consistency.txt"
  header "$artifact"
  python3 - "$REPORT" "$ADJ" >> "$artifact" 2>&1 <<'PY'
import sys

report, adj_file = sys.argv[1], sys.argv[2]

adj = {}
for line in open(adj_file, encoding="utf-8"):
    if not line.startswith("| `"):
        continue
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) < 8 or not cells[4].startswith("`"):
        continue
    adj[cells[0].strip("`")] = {"decision": cells[4].strip("`"), "batch": cells[6].strip("`")}

report_rows = {}
in_section = False
for line in open(report, encoding="utf-8"):
    if line.startswith("## 1. "):
        in_section = True
        continue
    if in_section and line.startswith("## "):
        break
    if not in_section or not line.startswith("| `"):
        continue
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) != 8:
        continue
    report_rows[cells[0].strip("`")] = {
        "decision": cells[2].strip("`"),
        "batch": cells[3].strip("`"),
    }

mismatch = []
match = 0
for table, row in adj.items():
    rep = report_rows.get(table)
    if rep and rep["decision"] == row["decision"] and rep["batch"] == row["batch"]:
        match += 1
    else:
        mismatch.append(table)

owner_decision = len([1 for row in adj.values() if row["decision"] == "owner-decision"])

print(f"ADJ_ROWS={len(adj)}")
print(f"BATCH_MATCH={match}")
print(f"BATCH_MISMATCH={len(mismatch)}")
print(f"OWNER_DECISION_ROWS={owner_decision}")
for table in mismatch[:10]:
    print(f"MISMATCH {table} adjudication={adj[table]} report={report_rows.get(table)}")
fail = len(adj) != 41 or mismatch or owner_decision != 4
if fail:
    print("R3_FAIL=1")
    sys.exit(1)
print("R3_OK=1")
PY
  local rc=$?
  [ "$rc" = "0" ] || return 1
  token_is "$artifact" ADJ_ROWS 41 || return 1
  token_is "$artifact" BATCH_MATCH 41 || return 1
  token_is "$artifact" BATCH_MISMATCH 0 || return 1
  token_is "$artifact" OWNER_DECISION_ROWS 4 || return 1
  token_is "$artifact" R3_OK 1 || return 1
  printf 'EXIT=0\n' >> "$artifact"
  return 0
}

# ------------------------------------------------------------------ r4
row_r4() {
  local artifact="$EDIR/R4-iso-coverage.txt"
  header "$artifact"
  python3 - "$REPORT" "$AUDIT" >> "$artifact" 2>&1 <<'PY'
import re
import subprocess
import sys

report, audit_file = sys.argv[1], sys.argv[2]

audit = open(audit_file, encoding="utf-8").read()
a5 = audit.split("## A5")[1].split("## A6")[0]
iso = {}
for line in a5.splitlines():
    if not line.startswith("| ISO-"):
        continue
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) < 5:
        continue
    iso[cells[0]] = re.findall(r"`(Test[A-Za-z0-9_]+)`", cells[4])

reported = {}
in_section = False
for line in open(report, encoding="utf-8"):
    if line.startswith("## 2. "):
        in_section = True
        continue
    if in_section and line.startswith("## "):
        break
    if not in_section or not line.startswith("| ISO-"):
        continue
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) < 5:
        continue
    reported[cells[0]] = re.findall(r"`?(Test[A-Za-z0-9_]+)`?", cells[3])

tests = [t for row in iso.values() for t in row]
missing = []
for test in tests:
    out = subprocess.run(["bash", "-c", f"grep -rl --include=*.go 'func {test}(' backend"], capture_output=True, text=True).stdout.strip()
    if not out:
        missing.append(test)

iso_missing = sorted(set(iso) - set(reported))
print(f"ISO_ROWS={len(iso)}")
print(f"ISO_TESTS={len(tests)}")
print(f"ISO_TESTS_RESOLVED={len(tests) - len(missing)}")
print(f"ISO_REPORTED={len(reported)}")
print(f"ISO_MISSING={len(iso_missing)}")
for test in missing[:10]:
    print(f"UNRESOLVED {test}")
fail = len(iso) != 18 or len(tests) != 38 or missing or iso_missing or len(reported) != 18
if fail:
    print("R4_FAIL=1")
    sys.exit(1)
print("R4_OK=1")
PY
  local rc=$?
  [ "$rc" = "0" ] || return 1
  token_is "$artifact" ISO_ROWS 18 || return 1
  token_is "$artifact" ISO_TESTS 38 || return 1
  token_is "$artifact" ISO_TESTS_RESOLVED 38 || return 1
  token_is "$artifact" ISO_REPORTED 18 || return 1
  token_is "$artifact" ISO_MISSING 0 || return 1
  token_is "$artifact" R4_OK 1 || return 1
  printf 'EXIT=0\n' >> "$artifact"
  return 0
}

# ------------------------------------------------------------------ r5
row_r5() {
  local artifact="$EDIR/R5-iso-tests.txt"
  local regex_file="$ROOT/tmp/evidence-$ISSUE/r5-regex.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r5.log"
  header "$artifact"
  python3 - "$AUDIT" "$regex_file" >> "$artifact" 2>&1 <<'PY'
import re
import sys

audit_file, out = sys.argv[1], sys.argv[2]
audit = open(audit_file, encoding="utf-8").read()
a5 = audit.split("## A5")[1].split("## A6")[0]
tests = []
for line in a5.splitlines():
    if line.startswith("| ISO-"):
        tests += re.findall(r"`(Test[A-Za-z0-9_]+)`", line)
tests = list(dict.fromkeys(tests))
open(out, "w", encoding="utf-8").write("^(" + "|".join(tests) + ")$\n")
print(f"REGEX_TESTS={len(tests)}")
sys.exit(0 if len(tests) == 38 else 1)
PY
  local rc=$?
  [ "$rc" = "0" ] || return 1
  local regex
  regex="$(cat "$regex_file")"
  # R5 固定使用测试库 tuneloop_test_local（fixture 口径）；测试库是本地一次性 PG 的
  # 共享用例库，缺失时建库（不触碰共享 dev/prod 库），避免整包 SKIP 冒充通过。
  local psql_bin
  psql_bin="$(command -v psql || true)"
  [ -n "$psql_bin" ] || psql_bin="$HOME/opt/pg/bin/psql"
  if [ -x "$psql_bin" ]; then
    export PGPASSWORD="$POSTGRES_PASSWORD"
    if ! "$psql_bin" -X -q -tA -h "$POSTGRES_HOST" -p "$POSTGRES_PORT" -U "$POSTGRES_USER" -d postgres \
        -c "SELECT 1 FROM pg_database WHERE datname='$TUNELOOP_DB'" | grep -qx 1; then
      printf 'ISO_DB_CREATED=1\n' >> "$artifact"
      "$psql_bin" -X -q -h "$POSTGRES_HOST" -p "$POSTGRES_PORT" -U "$POSTGRES_USER" -d postgres \
        -c "CREATE DATABASE \"$TUNELOOP_DB\"" >> "$artifact" 2>&1 || return 1
    else
      printf 'ISO_DB_CREATED=0\n' >> "$artifact"
    fi
  fi
  ( cd backend && run_heavy go test ./handlers ./database -run "$regex" -count=1 -v ) > "$log" 2>&1
  local test_rc=$?
  cat "$log" >> "$artifact"

  local run_count pass_count fail_count
  run_count="$(grep -cE '^=== RUN[[:space:]]+Test[A-Za-z0-9_]+$' "$log" || true)"
  pass_count="$(grep -E '^--- PASS: Test' "$log" | sed -E 's/^--- PASS: (Test[A-Za-z0-9_]+).*/\1/' | sort -u | wc -l)"
  fail_count="$(grep -cE '^--- FAIL: Test' "$log" || true)"
  {
    printf 'GO_TEST_EXIT=%d\n' "$test_rc"
    printf 'ISO_TEST_RUN=%s\n' "${run_count:-0}"
    printf 'ISO_TEST_PASS=%s\n' "${pass_count:-0}"
    printf 'ISO_TEST_FAIL=%s\n' "${fail_count:-0}"
  } >> "$artifact"

  [ "$test_rc" = "0" ] || return 1
  token_is "$artifact" ISO_TEST_RUN 38 || return 1
  token_is "$artifact" ISO_TEST_PASS 38 || return 1
  token_is "$artifact" ISO_TEST_FAIL 0 || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  printf 'R5_OK=1\n' >> "$artifact"
  printf 'EXIT=0\n' >> "$artifact"
  return 0
}

# ------------------------------------------------------------------ r6
row_r6() {
  local artifact="$EDIR/R6-migration-replay.txt"
  local up="$ROOT/$MIGRATION"
  local down="$ROOT/${MIGRATION%.up.sql}.down.sql"
  local schema="scratch_2257_$$_${RANDOM}"
  header "$artifact"

  local psql
  psql="$(command -v psql || true)"
  if [ -z "$psql" ] && [ -x "$HOME/opt/pg/bin/psql" ]; then
    psql="$HOME/opt/pg/bin/psql"
  fi
  if [ -z "$psql" ]; then
    printf 'PSQL_FOUND=0\n' >> "$artifact"
    return 1
  fi
  printf 'PSQL_FOUND=1\n' >> "$artifact"

  export PGPASSWORD="$POSTGRES_PASSWORD"
  # 测试库选择：优先 tuneloop_test_local，其次 template/其它本地测试库（不连共享 dev 库语义靠 scratch schema 隔离）。
  local db=""
  for candidate in "${TUNELOOP_DB:-}" tuneloop_test_local tuneloop_test_template tuneloop_test; do
    [ -n "$candidate" ] || continue
    if "$psql" -X -q -tA -h "$POSTGRES_HOST" -p "$POSTGRES_PORT" -U "$POSTGRES_USER" -d "$candidate" -c 'SELECT 1' >/dev/null 2>&1; then
      db="$candidate"
      break
    fi
  done
  if [ -z "$db" ]; then
    printf 'REPLAY_DB=none\n' >> "$artifact"
    return 1
  fi
  printf 'REPLAY_DB=%s\n' "$db" >> "$artifact"
  TUNELOOP_DB="$db"
  psql_run() { "$psql" -X -q -v ON_ERROR_STOP=1 -h "$POSTGRES_HOST" -p "$POSTGRES_PORT" -U "$POSTGRES_USER" -d "$TUNELOOP_DB" "$@"; }
  cleanup() { psql_run -c "DROP SCHEMA IF EXISTS $schema CASCADE" >/dev/null 2>&1 || true; }
  trap cleanup RETURN

  migration_tables() { sed -n '/batch1 text\[\] := ARRAY\[/,/\];/p' "$up" | grep -oE "'[a-z0-9_]+'" | tr -d "'" | awk '!seen[$0]++'; }
  psql_run -c "CREATE SCHEMA $schema" >> "$artifact" 2>&1 || return 1
  {
    echo "SET search_path TO $schema;"
    while IFS= read -r table; do
      echo "CREATE TABLE IF NOT EXISTS \"$table\" (id integer, tenant_id uuid);"
    done < <(migration_tables)
  } > "$ROOT/tmp/evidence-$ISSUE/r6-seed.sql"
  psql_run -v ON_ERROR_STOP=1 -f "$ROOT/tmp/evidence-$ISSUE/r6-seed.sql" >> "$artifact" 2>&1 || return 1

  check_state() { # tag expected-column
    local tag="$1" expected="$2" count=0
    while IFS= read -r table; do
      local has
      has="$(psql_run -tA -c "SELECT count(*) FROM information_schema.columns WHERE table_schema='$schema' AND table_name='$table' AND column_name='$expected'")"
      [ "$has" = "1" ] && count=$((count + 1))
      printf '%s|%s|%s\n' "$table" "$expected" "$has" >> "$artifact"
    done < <(migration_tables)
    printf '%s=%d\n' "$tag" "$count"
  }

  # up #1
  psql_run -c "SET search_path TO $schema" -f "$up" >> "$artifact" 2>&1 || return 1
  local renamed
  renamed="$(check_state REPLAY_TABLES_RENAMED tenant_id_deprecated)"
  printf '%s\n' "$renamed" >> "$artifact"

  # down (restores tenant_id)
  psql_run -c "SET search_path TO $schema" -f "$down" >> "$artifact" 2>&1 || return 1
  local restored
  restored="$(check_state REPLAY_DOWN_RESTORED tenant_id)"
  printf '%s\n' "$restored" >> "$artifact"

  # up #2 (idempotent re-rename)
  psql_run -c "SET search_path TO $schema" -f "$up" >> "$artifact" 2>&1 || return 1
  local renamed2
  renamed2="$(check_state REPLAY_UP2_RENAMED tenant_id_deprecated)"
  printf '%s\n' "$renamed2" >> "$artifact"

  local up_down_up contradictions
  up_down_up=0
  if [ "$(printf '%s\n' "$renamed" | sed -n 's/^REPLAY_TABLES_RENAMED=//p')" = "12" ] && \
     [ "$(printf '%s\n' "$restored" | sed -n 's/^REPLAY_DOWN_RESTORED=//p')" = "12" ] && \
     [ "$(printf '%s\n' "$renamed2" | sed -n 's/^REPLAY_UP2_RENAMED=//p')" = "12" ]; then
    up_down_up=1
  fi
  contradictions=0
  while IFS= read -r table; do
    state="$(awk -F'|' -v t="$table" '$1==t && $2=="tenant_id_deprecated" && $3=="1" {print "renamed"}' "$artifact" | head -1)"
    report_state="$(grep -F "| \`$table\` |" "$REPORT" | head -1 | awk -F'|' '{print $7}' | tr -d ' `')"
    if [ "$report_state" = "tenant_id_deprecated" ] && [ -z "$state" ]; then
      contradictions=$((contradictions + 1))
    fi
  done < <(migration_tables)

  {
    printf 'REPLAY_UP_DOWN_UP_OK=%d\n' "$up_down_up"
    printf 'REPLAY_CONTRADICTIONS=%d\n' "$contradictions"
  } >> "$artifact"

  [ "$up_down_up" = "1" ] || return 1
  [ "$contradictions" = "0" ] || return 1
  token_is "$artifact" REPLAY_TABLES_RENAMED 12 || return 1
  printf 'R6_OK=1\n' >> "$artifact"
  printf 'EXIT=0\n' >> "$artifact"
  return 0
}

# ------------------------------------------------------------------ r7
row_r7() {
  local artifact="$EDIR/R7-readonly-boundary.txt"
  header "$artifact"

  # 基线：优先 claim-time base（docs/evidence/2257/claim-base.json 的 base_sha），
  # 否则 origin/develop。用移动的上游分支会把别人的提交算成本单改动。
  local base="$BASE_REF"
  if [ -f "$EDIR/claim-base.json" ]; then
    base="$(python3 - "$EDIR/claim-base.json" <<'PYEOF'
import json
import sys
print(json.load(open(sys.argv[1], encoding="utf-8")).get("base_sha") or "")
PYEOF
)"
    [ -n "$base" ] || base="$BASE_REF"
  fi
  local changed
  changed="$( { git diff --name-only "$base" -- . 2>/dev/null; git ls-files --others --exclude-standard; } | sed '/^$/d' | sort -u)"

  local allowed="docs/ops/tenant-id-migration-report.md
scripts/verify-2257.sh
docs/evidence/2257/plan.md
docs/evidence/2257/R1-report-closure.txt
docs/evidence/2257/R2-residual-registry.txt
docs/evidence/2257/R3-batch-consistency.txt
docs/evidence/2257/R4-iso-coverage.txt
docs/evidence/2257/R5-iso-tests.txt
docs/evidence/2257/R6-migration-replay.txt
docs/evidence/2257/R7-readonly-boundary.txt
docs/evidence/2257/evidence.json
docs/evidence/2257/pre-ready-2257.json
docs/evidence/2257/claim-base.json"

  local out_of_scope=""
  while IFS= read -r path; do
    [ -z "$path" ] && continue
    case "$path" in tmp/*) continue ;; esac
    printf '%s\n' "$allowed" | grep -Fxq -- "$path" || out_of_scope="$out_of_scope $path"
  done <<< "$changed"

  local ddl_hits backend_lines
  ddl_hits="$(printf '%s\n' "$changed" | grep -cE '^backend/database/migrations/.*\.sql$' || true)"
  backend_lines="$(git diff --numstat "$base" -- backend 2>/dev/null | awk '{a+=$1; d+=$2} END {print a+d+0}')"
  if [ -n "$(git ls-files --others --exclude-standard -- backend)" ]; then
    backend_lines="$((backend_lines + $(git ls-files --others --exclude-standard -- backend | wc -l)))"
  fi

  {
    printf 'BASE_REF=%s\n' "$base"
    printf 'CHANGED_FILES=%d\n' "$(printf '%s\n' "$changed" | sed '/^$/d' | wc -l)"
    printf '%s\n' "$changed"
    printf 'CHANGED_FILES_ALLOWED=%d\n' "$( [ -z "$out_of_scope" ] && echo 1 || echo 0 )"
    printf 'OUT_OF_SCOPE=%s\n' "${out_of_scope:-none}"
    printf 'DDL_HITS=%s\n' "${ddl_hits:-0}"
    printf 'BACKEND_DIFF_LINES=%s\n' "${backend_lines:-0}"
  } >> "$artifact"

  [ -z "$out_of_scope" ] || return 1
  [ "${ddl_hits:-0}" = "0" ] || return 1
  [ "${backend_lines:-0}" = "0" ] || return 1
  token_is "$artifact" CHANGED_FILES_ALLOWED 1 || return 1
  token_is "$artifact" DDL_HITS 0 || return 1
  token_is "$artifact" BACKEND_DIFF_LINES 0 || return 1
  printf 'R7_OK=1\n' >> "$artifact"
  printf 'EXIT=0\n' >> "$artifact"
  return 0
}

ROW="${1:-}"
case "$ROW" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
  r7) row_r7 ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7>" >&2
    exit 2 ;;
esac

rc=$?
if [ "$rc" = "0" ]; then
  echo "$ROW: PASS"
else
  echo "$ROW: FAIL"
fi
exit "$rc"
