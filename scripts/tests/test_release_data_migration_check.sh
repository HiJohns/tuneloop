#!/usr/bin/env bash
# test_release_data_migration_check.sh — red/green for the release data gate.
#
# Cases:
#   schema-only, no manifest        -> PASS + WARN
#   schema-only + --strict-schema   -> FAIL
#   DML, no manifest                -> FAIL
#   DML, manifest missing the file  -> FAIL
#   DML, complete manifest          -> PASS
#   contract structure boundaries   -> E1..E17 (duplicate name, applied evidence,
#                                      migration version, single-mode limits,
#                                      dependency unknown/cycle, structured
#                                      verification, required-set empty,
#                                      Go/Shell discovery boundary)
#
# Usage: bash scripts/tests/test_release_data_migration_check.sh
#        RDM_GATE_SCRIPT=<path> bash scripts/tests/test_release_data_migration_check.sh
#
# RDM_GATE_SCRIPT points the suite at an alternate gate binary. #3307 uses it to
# prove the assertions are not self-certifying: every mutated gate must turn the
# suite red (see scripts/verify-3307.sh r2). Default: the repo gate.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
CHECK="${RDM_GATE_SCRIPT:-$REPO_ROOT/scripts/release-data-migration-check.sh}"
[ -r "$CHECK" ] || { echo "ERROR: gate script not readable: $CHECK" >&2; exit 2; }
mkdir -p "$REPO_ROOT/tmp" 2>/dev/null || true
WORK="$(mktemp -d "$REPO_ROOT/tmp/rdm-test.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

RC=0
PASS_N=0
FAIL_N=0
ok() { echo "PASS: $*"; PASS_N=$((PASS_N + 1)); }
bad() { echo "FAIL: $*"; FAIL_N=$((FAIL_N + 1)); RC=1; }

# ---------------------------------------------------------------------------
# Fixtures: one repository, one manifest, one contract; every extra case is a
# derived variant (PyYAML is already a hard dependency of the gate itself), so
# the YAML document is written exactly once.
# ---------------------------------------------------------------------------
REPO="$WORK/repo"
mkdir -p "$REPO/backend/database/migrations"
cd "$REPO" || exit 2
git init -q
git config user.email test@example.com
git config user.name test

cat > backend/database/migrations/001_base.up.sql <<'SQL'
CREATE TABLE IF NOT EXISTS base (id uuid PRIMARY KEY);
SQL
git add . && git commit -qm base
BASE="$(git rev-parse HEAD)"

MANIFEST="$WORK/manifest.md"
MANIFEST_FULL="$WORK/manifest.full.md"
CONTRACT="$WORK/contract.yaml"
CONTRACT_BASE="$WORK/contract.base.yaml"

# write_manifest [full|partial] — the base manifest, written once; the partial
# variant only drops the DML row (never a second copy of the document).
write_manifest() {
  local mode="${1:-full}"
  if [ ! -f "$MANIFEST_FULL" ]; then
    cat > "$MANIFEST_FULL" <<'MD'
# Data migration

## 变更清单
| file | type |
|---|---|
| 002_schema.up.sql | schema |
| 003_data.up.sql | data |

## 数据版本与步进
目标数据版本：1；当前数据版本：0；按步进执行。

## 数据迁移
| 003_data.up.sql | 10 | 是（WHERE 幂等） | <1s | 备份快照 | SELECT count(*) ... |
影响行数 / 幂等 / 回滚 / 验证

## 重算
无

## 预演
生产快照副本：10 行，<1s

## 回滚
pg_dump before；updated_at 快照

## 验证
SELECT count(*) FROM base;
MD
  fi
  case "$mode" in
    full) cp "$MANIFEST_FULL" "$MANIFEST" ;;
    partial) grep -vF '003_data.up.sql' "$MANIFEST_FULL" > "$MANIFEST" ;;
    *) echo "ERROR: write_manifest mode=$mode" >&2; exit 2 ;;
  esac
}

# write_contract — the base contract fixture (legacy schema_embedded).
write_contract() {
  if [ ! -f "$CONTRACT_BASE" ]; then
    cat > "$CONTRACT_BASE" <<'YAML'
release: "test"
release_id: "release-test"
schema_version: 2
required_data_migrations: ["003_data"]
data_changes:
  - name: "003_data"
    data_version: 1
    type: data
    legacy_schema_dml: true
    applied_evidence: schema_embedded
    migration_version: 2
    migration_file: backend/database/migrations/003_data.up.sql
    artifact:
      path: backend/database/migrations/003_data.up.sql
      sha256: "abc123"
    executor:
      version: "test"
      digest: "test-digest"
    checksum: "abc123"
    depends_on: []
    execution:
      mode: schema_embedded
      consistency_strategy: maintenance_window
    verification:
      - id: "count"
        description: "count matching"
        severity: blocking
        assertion:
          type: sql_scalar
          query: "SELECT 1"
          expected: 1
    recovery:
      data_change_strategy: forward_fix
      compensation_required: false
disaster_recovery:
  required: true
  method: pitr
  rpo: "15m"
  rto: "1h"
YAML
  fi
  cp "$CONTRACT_BASE" "$CONTRACT"
}

# variant <name> — derive contract-<name>.yaml from the base fixture and echo
# its path. Mutations live in exactly one place (the python table below).
variant() {
  local name="$1"
  local out="$WORK/contract-$name.yaml"
  python3 - "$CONTRACT_BASE" "$out" "$name" <<'PY' || exit 2
import copy
import sys

import yaml

src, dst, name = sys.argv[1], sys.argv[2], sys.argv[3]
doc = yaml.safe_load(open(src, encoding="utf-8"))
changes = doc["data_changes"]
legacy = changes[0]

LIMITS = {
    "max_expected_rows": 10,
    "max_duration_seconds": 30,
    "lock_timeout_seconds": 5,
    "statement_timeout_seconds": 60,
}


def data_change(step, execution=None, deps=None):
    """A non-legacy contract entry (executed outside the schema directory)."""
    c = copy.deepcopy(legacy)
    c["name"] = step
    c["legacy_schema_dml"] = False
    c.pop("migration_version", None)
    c["applied_evidence"] = "data_migration_runs"
    c["data_version"] = 2
    c["checksum"] = "abc123"
    c["artifact"] = {"path": "docs/ops/releases/test/%s.sql" % step, "sha256": "abc123"}
    c["depends_on"] = deps or []
    c["execution"] = execution if execution is not None else dict(
        mode="single", consistency_strategy="maintenance_window", **LIMITS)
    return c


if name == "dup-name-identical":
    changes.append(copy.deepcopy(legacy))
elif name == "dup-name-different-checksum":
    dup = copy.deepcopy(legacy)
    dup["checksum"] = "def456"
    dup["artifact"] = dict(legacy["artifact"], sha256="def456")
    changes.append(dup)
elif name == "dup-name-positive":
    changes.append(data_change("004_a"))
    changes.append(data_change("005_b"))
elif name == "applied-evidence-missing":
    legacy.pop("applied_evidence")
elif name == "applied-evidence-wrong":
    legacy["applied_evidence"] = "data_migration_runs"
elif name == "migration-version-missing":
    legacy.pop("migration_version")
elif name == "single-limits":
    changes.append(data_change(
        "004_single",
        execution={"mode": "single", "consistency_strategy": "maintenance_window"}))
elif name == "single-positive":
    changes.append(data_change("004_single"))
elif name == "dep-unknown":
    legacy["depends_on"] = ["missing_step"]
elif name == "dep-cycle-mutual":
    changes.append(data_change("004_single", deps=["003_data"]))
    legacy["depends_on"] = ["004_single"]
elif name == "dep-cycle-self":
    legacy["depends_on"] = ["003_data"]
elif name == "verification-scalar":
    legacy["verification"] = "do it"
elif name == "verification-item-not-mapping":
    legacy["verification"] = ["just a string"]
elif name == "verification-fields":
    legacy["verification"] = [{
        "id": "count",
        "description": "count matching",
        "assertion": {"type": "sql_scalar", "query": "SELECT 1", "expected": 1},
    }]
elif name == "verification-assertion":
    legacy["verification"] = [{
        "id": "count",
        "description": "count matching",
        "severity": "blocking",
        "assertion": {"query": "SELECT 1"},
    }]
elif name == "required-set-empty":
    doc["required_data_migrations"] = []
elif name == "legacy-flag-missing":
    legacy.pop("legacy_schema_dml")
elif name == "required-undefined":
    doc["required_data_migrations"] = ["003_data", "missing_step"]
else:
    sys.stderr.write("ERROR: unknown variant: %s\n" % name)
    sys.exit(2)

with open(dst, "w", encoding="utf-8") as fh:
    yaml.safe_dump(doc, fh, allow_unicode=True, sort_keys=False)
PY
  printf '%s\n' "$out"
}

run_check() { # args...
  bash "$CHECK" --repo "$REPO" --base "$BASE" --head HEAD \
    --manifest "$MANIFEST" --contract "$CONTRACT" "$@" 2>&1
}

CASE_OUT=""
CASE_RC=0
run_case() { # [gate args...] — run the gate with the active contract fixture
  CASE_OUT="$(run_check "$@")"
  CASE_RC=$?
}

# assert_case <case-id> <expected-rc> [token...] — red case: exit code + tokens.
assert_case() {
  local id="$1" want_rc="$2" token
  shift 2
  if [ "$CASE_RC" = "$want_rc" ]; then
    ok "$id rc=$want_rc"
  else
    bad "$id rc=$CASE_RC want=$want_rc: $CASE_OUT"
  fi
  for token in "$@"; do
    if printf '%s\n' "$CASE_OUT" | grep -qF -- "$token"; then
      ok "$id $token"
    else
      bad "$id missing $token: $CASE_OUT"
    fi
  done
}

# assert_pass_case <case-id> [--absent TOKEN] — green case: exit 0 + RESULT PASS
# (and no false positive on the token named by --absent).
assert_pass_case() {
  local id="$1" absent=""
  shift
  if [ "${1:-}" = "--absent" ]; then absent="${2:-}"; shift 2; fi
  if [ "$CASE_RC" != "0" ]; then
    bad "$id rc=$CASE_RC: $CASE_OUT"
  elif [ -n "$absent" ] && printf '%s\n' "$CASE_OUT" | grep -qF -- "$absent"; then
    bad "$id unexpected $absent: $CASE_OUT"
  else
    ok "$id rc=0${absent:+ without $absent}"
  fi
  if printf '%s\n' "$CASE_OUT" | grep -q 'RESULT: PASS'; then
    ok "$id RESULT PASS"
  else
    bad "$id RESULT: $CASE_OUT"
  fi
}

# --- schema-only, no manifest -> PASS + WARN
cat > backend/database/migrations/002_schema.up.sql <<'SQL'
ALTER TABLE base ADD COLUMN IF NOT EXISTS name text;
SQL
git add . && git commit -qm schema
out="$(run_check)"; rc=$?
[ "$rc" = "0" ] && ok "schema-only PASS" || bad "schema-only rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'WARN:SCHEMA_ONLY_NO_MANIFEST' && ok "schema-only warns" || bad "missing schema WARN: $out"
printf '%s\n' "$out" | grep -q 'RESULT: PASS' && ok "schema-only RESULT PASS" || bad "schema-only RESULT: $out"

# --- schema-only + strict -> FAIL
out="$(run_check --strict-schema)"; rc=$?
[ "$rc" = "1" ] && ok "strict-schema FAIL" || bad "strict-schema rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'RESULT: FAIL' && ok "strict-schema RESULT FAIL" || bad "strict-schema RESULT: $out"

# --- DML, no manifest -> FAIL
cat > backend/database/migrations/003_data.up.sql <<'SQL'
UPDATE base SET name = 'x' WHERE name IS NULL;
SQL
git add . && git commit -qm data
out="$(run_check)"; rc=$?
[ "$rc" = "1" ] && ok "DML no manifest FAIL" || bad "DML no manifest rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'E_DATA_MIGRATION_MANIFEST_MISSING' && ok "DML reports missing manifest" || bad "missing E_DATA_MIGRATION_MANIFEST_MISSING: $out"

# --- DML + manifest missing the file -> FAIL
write_manifest partial
write_contract
out="$(run_check)"; rc=$?
[ "$rc" = "1" ] && ok "manifest missing DML file FAIL" || bad "manifest missing file rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'E_DATA_MIGRATION_FILE_UNLISTED' && ok "reports unlisted file" || bad "missing E_DATA_MIGRATION_FILE_UNLISTED: $out"

# --- DML + complete manifest, contract missing -> FAIL
write_manifest full
rm -f "$CONTRACT"
out="$(run_check)"; rc=$?
[ "$rc" = "1" ] && ok "contract missing FAIL" || bad "contract missing rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'E_DATA_CONTRACT_MISSING' && ok "reports missing contract" || bad "missing E_DATA_CONTRACT_MISSING: $out"

# --- DML + complete manifest + contract -> PASS
write_contract
out="$(run_check)"; rc=$?
[ "$rc" = "0" ] && ok "complete manifest PASS" || bad "complete manifest rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'RESULT: PASS' && ok "complete manifest RESULT PASS" || bad "complete manifest RESULT: $out"

# --- legacy DML without the legacy flag -> FAIL
CONTRACT="$(variant legacy-flag-missing)"
out="$(run_check)"; rc=$?
[ "$rc" = "1" ] && ok "legacy DML without flag FAIL" || bad "legacy flag rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'E_DATA_CONTRACT_LEGACY_FLAG_MISSING' && ok "reports legacy flag missing" || bad "missing LEGACY_FLAG: $out"

# --- required step without a definition -> FAIL
CONTRACT="$(variant required-undefined)"
out="$(run_check)"; rc=$?
[ "$rc" = "1" ] && ok "undefined required step FAIL" || bad "required undefined rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'E_DATA_CONTRACT_REQUIRED_NOT_DEFINED:missing_step' && ok "reports undefined required" || bad "missing REQUIRED_NOT_DEFINED: $out"

write_contract

# --- E1/E2 duplicate definition (identical content, differing checksum)
CONTRACT="$(variant dup-name-identical)"
run_case
assert_case dup-name-identical 1 'E_DATA_CONTRACT_DUPLICATE_NAME:003_data'

CONTRACT="$(variant dup-name-different-checksum)"
run_case
assert_case dup-name-different-checksum 1 'E_DATA_CONTRACT_DUPLICATE_NAME:003_data'

# --- E3 distinct names must stay green (no false positive)
CONTRACT="$(variant dup-name-positive)"
run_case
assert_pass_case dup-name-positive --absent 'E_DATA_CONTRACT_DUPLICATE_NAME'

# --- E4/E5 schema_embedded applied evidence
CONTRACT="$(variant applied-evidence-missing)"
run_case
assert_case applied-evidence-missing 1 'E_DATA_CONTRACT_APPLIED_EVIDENCE_INVALID:003_data'

CONTRACT="$(variant applied-evidence-wrong)"
run_case
assert_case applied-evidence-wrong 1 'E_DATA_CONTRACT_APPLIED_EVIDENCE_INVALID:003_data'

# --- E6 schema_embedded migration version
CONTRACT="$(variant migration-version-missing)"
run_case
assert_case migration-version-missing 1 'E_DATA_CONTRACT_MIGRATION_VERSION_MISSING:003_data'

# --- E7/E8 single-mode execution limits (red + green)
CONTRACT="$(variant single-limits)"
run_case
assert_case single-limits 1 \
  'E_DATA_CONTRACT_EXECUTION_LIMIT_MISSING:004_single:max_expected_rows' \
  'E_DATA_CONTRACT_EXECUTION_LIMIT_MISSING:004_single:max_duration_seconds' \
  'E_DATA_CONTRACT_EXECUTION_LIMIT_MISSING:004_single:lock_timeout_seconds' \
  'E_DATA_CONTRACT_EXECUTION_LIMIT_MISSING:004_single:statement_timeout_seconds'

CONTRACT="$(variant single-positive)"
run_case
assert_pass_case single-positive

# --- E9/E10/E11 dependency integrity
CONTRACT="$(variant dep-unknown)"
run_case
assert_case dep-unknown 1 'E_DATA_CONTRACT_DEPENDENCY_UNKNOWN:003_data:missing_step'

CONTRACT="$(variant dep-cycle-mutual)"
run_case
assert_case dep-cycle-mutual 1 'E_DATA_CONTRACT_DEPENDENCY_CYCLE'

CONTRACT="$(variant dep-cycle-self)"
run_case
assert_case dep-cycle-self 1 'E_DATA_CONTRACT_DEPENDENCY_CYCLE:003_data'

# --- E12..E15 structured verification
CONTRACT="$(variant verification-scalar)"
run_case
assert_case verification-scalar 1 'E_DATA_CONTRACT_VERIFICATION_MISSING:003_data'

CONTRACT="$(variant verification-item-not-mapping)"
run_case
assert_case verification-item-not-mapping 1 'E_DATA_CONTRACT_VERIFICATION_NOT_STRUCTURED:003_data'

CONTRACT="$(variant verification-fields)"
run_case
assert_case verification-fields 1 'E_DATA_CONTRACT_VERIFICATION_FIELDS_MISSING:003_data'

CONTRACT="$(variant verification-assertion)"
run_case
assert_case verification-assertion 1 'E_DATA_CONTRACT_VERIFICATION_ASSERTION_MISSING:003_data'

# --- E17 required set declared but empty
CONTRACT="$(variant required-set-empty)"
run_case
assert_case required-set-empty 1 'E_DATA_CONTRACT_REQUIRED_SET_EMPTY'

write_contract

# --- E16 Go/Shell discovery boundary: non-SQL entries never enter DML_FILES.
REPO2="$WORK/repo-go-shell"
mkdir -p "$REPO2/backend/tools"
cd "$REPO2" || exit 2
git init -q
git config user.email test@example.com
git config user.name test
printf '%s\n' '# fixture' > README.md
git add . && git commit -qm base
BASE2="$(git rev-parse HEAD)"
cat > backend/tools/backfill.go <<'GO'
package tools

// UPDATE base SET name = 'x' WHERE name IS NULL;
const backfill = "UPDATE base SET name = 'x' WHERE name IS NULL"
GO
mkdir -p scripts
cat > scripts/backfill.sh <<'SH'
#!/usr/bin/env bash
# psql -c "DELETE FROM base WHERE name IS NULL"
echo "DELETE FROM base WHERE name IS NULL"
SH
git add . && git commit -qm go-shell
CASE_OUT="$(bash "$CHECK" --repo "$REPO2" --base "$BASE2" --head HEAD \
  --manifest "$WORK/absent-manifest.md" --contract "$WORK/absent-contract.yaml" 2>&1)"
CASE_RC=$?
assert_pass_case go-shell-boundary
printf '%s\n' "$CASE_OUT" | grep -q '^DML_FILES=0$' \
  && ok "go-shell-boundary DML_FILES=0" \
  || bad "go-shell-boundary DML_FILES: $CASE_OUT"

cd "$REPO" || exit 2

echo "ASSERTIONS: pass=$PASS_N fail=$FAIL_N"
[ "$RC" = "0" ] && echo "RESULT: PASS" || echo "RESULT: FAIL"
exit "$RC"
