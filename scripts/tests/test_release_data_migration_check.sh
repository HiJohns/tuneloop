#!/usr/bin/env bash
# test_release_data_migration_check.sh — red/green for the release data gate.
#
# Cases:
#   schema-only, no manifest        -> PASS + WARN
#   schema-only + --strict-schema   -> FAIL
#   DML, no manifest                -> FAIL
#   DML, manifest missing the file  -> FAIL
#   DML, complete manifest          -> PASS
#
# Usage: bash scripts/tests/test_release_data_migration_check.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
CHECK="$REPO_ROOT/scripts/release-data-migration-check.sh"
mkdir -p "$REPO_ROOT/tmp" 2>/dev/null || true
WORK="$(mktemp -d "$REPO_ROOT/tmp/rdm-test.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

RC=0
ok() { echo "PASS: $*"; }
bad() { echo "FAIL: $*"; RC=1; }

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

run_check() { # args...
  bash "$CHECK" --repo "$REPO" --base "$BASE" --head HEAD \
    --manifest "$WORK/manifest.md" --contract "$WORK/contract.yaml" "$@" 2>&1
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
cat > "$WORK/manifest.md" <<'MD'
# Data migration

## 变更清单
| file | type |
|---|---|
| 002_schema.up.sql | schema |

## 数据版本与步进
目标数据版本：1；当前数据版本：0；按步进执行。

## 数据迁移
影响行数 / 幂等 / 回滚 / 验证

## 重算
无

## 预演
snapshot

## 回滚
backup

## 验证
select 1
MD
cat > "$WORK/contract.yaml" <<'YAML'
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
out="$(run_check)"; rc=$?
[ "$rc" = "1" ] && ok "manifest missing DML file FAIL" || bad "manifest missing file rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'E_DATA_MIGRATION_FILE_UNLISTED' && ok "reports unlisted file" || bad "missing E_DATA_MIGRATION_FILE_UNLISTED: $out"

# --- DML + complete manifest -> PASS
cat > "$WORK/manifest.md" <<'MD'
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
rm -f "$WORK/contract.yaml"
out="$(run_check)"; rc=$?
[ "$rc" = "1" ] && ok "contract missing FAIL" || bad "contract missing rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'E_DATA_CONTRACT_MISSING' && ok "reports missing contract" || bad "missing E_DATA_CONTRACT_MISSING: $out"

cat > "$WORK/contract.yaml" <<'YAML'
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
out="$(run_check)"; rc=$?
[ "$rc" = "0" ] && ok "complete manifest PASS" || bad "complete manifest rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'RESULT: PASS' && ok "complete manifest RESULT PASS" || bad "complete manifest RESULT: $out"

cp "$WORK/contract.yaml" "$WORK/contract.good.yaml"
grep -v 'legacy_schema_dml: true' "$WORK/contract.good.yaml" > "$WORK/contract.yaml"
out="$(run_check)"; rc=$?
[ "$rc" = "1" ] && ok "legacy DML without flag FAIL" || bad "legacy flag rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'E_DATA_CONTRACT_LEGACY_FLAG_MISSING' && ok "reports legacy flag missing" || bad "missing LEGACY_FLAG: $out"

cp "$WORK/contract.good.yaml" "$WORK/contract.yaml"
sed -i 's/required_data_migrations: \["003_data"\]/required_data_migrations: ["003_data","missing_step"]/' "$WORK/contract.yaml"
out="$(run_check)"; rc=$?
[ "$rc" = "1" ] && ok "undefined required step FAIL" || bad "required undefined rc=$rc: $out"
printf '%s\n' "$out" | grep -q 'E_DATA_CONTRACT_REQUIRED_NOT_DEFINED:missing_step' && ok "reports undefined required" || bad "missing REQUIRED_NOT_DEFINED: $out"

cp "$WORK/contract.good.yaml" "$WORK/contract.yaml"

[ "$RC" = "0" ] && echo "RESULT: PASS" || echo "RESULT: FAIL"
exit "$RC"
